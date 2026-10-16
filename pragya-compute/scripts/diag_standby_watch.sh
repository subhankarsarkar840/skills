#!/bin/bash
# Hold a "diag_standby" interactive job (32 CPUs, 2 GPUs) only while some
# research-workflow unit is being implemented (state IN_PROGRESS), so agents can
# verify their code without waiting in the queue. Release it otherwise, so the
# GPUs are not billed during planning and review.
#
# Runs hourly from cron on login01, and by hand right after a unit enters or
# leaves IN_PROGRESS. Uses only jq, qstat, qsub, qdel and tmux, so it is allowed
# on a login node. On each run it does at most one of these:
#   - two or more running jobs                      -> qdel all but the one with most time left
#   - no unit IN_PROGRESS, a job exists             -> qdel it (release)
#   - a unit IN_PROGRESS, no job exists             -> submit one
#   - a unit IN_PROGRESS, running job <= 2 h left   -> submit the next one (overlap)
#
# Rules this implements: skill pragya-compute, "Standby allocation for implementation".

set -uo pipefail

JOB_NAME=diag_standby
RENEW_WHEN_SECONDS_LEFT=$(( 2 * 3600 ))
STALE_UNIT_SECONDS=$(( 24 * 3600 ))
DAILY_STATUS_HOUR=09

# Every research-workflow profile names its projects' unit roots.
PROFILE_DIR=$HOME/skills/research-workflow/references/profiles

# Absolute paths: cron and an already-running tmux server may not have PBS on PATH.
QSTAT=/opt/pbs/2026.0.0/bin/qstat
QSUB=/opt/pbs/2026.0.0/bin/qsub
QDEL=/opt/pbs/2026.0.0/bin/qdel
TMUX_BIN=$HOME/bin/tmux

LOG_FILE=$HOME/logs/diag_standby_watch.log
LOCK_FILE=$HOME/logs/diag_standby_watch.lock

QSUB_COMMAND="$QSUB -I -N $JOB_NAME -lselect=1:ncpus=32:ngpus=2 -lwalltime=24:00:00 -P neural-operator.spons -q standard_ext -m bea"


log() {
  echo "$(date '+%F %T') $*" >> "$LOG_FILE"
}


# Convert "HH:MM:SS" to a number of seconds. 10# stops "08" being read as octal.
hhmmss_to_seconds() {
  local hours minutes seconds
  IFS=: read -r hours minutes seconds <<< "$1"
  echo $(( 10#$hours * 3600 + 10#$minutes * 60 + 10#$seconds ))
}


# Print one tab-separated line per unit in state IN_PROGRESS, across all profiles:
#   <task.json path>  <updated_at>
list_in_progress_units() {
  local unit_root task_file
  jq -r '.. | .unit_root? // empty' "$PROFILE_DIR"/*.json | sort -u | while read -r unit_root; do
    for task_file in "$unit_root"/*/task.json; do
      if [ ! -f "$task_file" ]; then
        continue
      fi
      jq -r --arg path "$task_file" \
        'select(.state == "IN_PROGRESS") | [$path, (.updated_at // "")] | @tsv' "$task_file"
    done
  done
}


# Print one tab-separated line per diag_standby job of ours:
#   <job_id>  <state>  <requested walltime>  <used walltime>
# Fails (non-zero) if qstat itself fails, so the caller never mistakes
# "server unreachable" for "no job exists" and submits a duplicate.
read_standby_jobs() {
  local qstat_json
  qstat_json=$("$QSTAT" -f -F json) || return 1
  echo "$qstat_json" | jq -r --arg user "$USER" --arg name "$JOB_NAME" '
    (.Jobs // {}) | to_entries[]
    | select(.value.Job_Name == $name)
    | select(.value.Job_Owner | startswith($user + "@"))
    | [ .key,
        .value.job_state,
        .value.Resource_List.walltime,
        (.value.resources_used.walltime // "00:00:00") ]
    | @tsv'
}


# Start "qsub -I" inside a detached tmux session, because the allocation lives
# only as long as that interactive shell stays open.
submit_standby_job() {
  local reason=$1
  local session_name
  session_name="${JOB_NAME}_$(date +%Y%m%d_%H%M%S)"

  # 9>&- closes the lock file for tmux. Otherwise the tmux server inherits it and
  # holds the lock for the whole life of the job, so every later run of this
  # script exits at flock and cannot release the job (seen on 2026-10-16).
  "$TMUX_BIN" new-session -d -s "$session_name" "$QSUB_COMMAND" 9>&-
  log "SUBMIT ($reason): started qsub -I in tmux session $session_name"

  # qsub -I needs a few seconds to register the job; check that it did.
  sleep 30
  if read_standby_jobs | grep -q .; then
    log "SUBMIT ok: $(read_standby_jobs | cut -f1,2 | tr '\t\n' ' ')"
  else
    log "SUBMIT FAILED: no $JOB_NAME job visible after 30 s. Run by hand to see the error: $QSUB_COMMAND"
  fi
}


# No unit is being implemented: qdel every standby job, running or waiting.
release_all_jobs() {
  local job_id state requested used
  while IFS=$'\t' read -r job_id state requested used; do
    if [ -z "$job_id" ]; then
      continue
    fi
    "$QDEL" "$job_id"
    log "RELEASE $job_id (state $state): no unit is IN_PROGRESS"
  done <<< "$1"
}


# The replacement is running: keep the job with the most time left, qdel the rest.
# Reads running_ids and running_seconds_left from main().
delete_all_but_longest_job() {
  local longest_index=0
  local i
  for i in "${!running_ids[@]}"; do
    if [ "${running_seconds_left[$i]}" -gt "${running_seconds_left[$longest_index]}" ]; then
      longest_index=$i
    fi
  done

  for i in "${!running_ids[@]}"; do
    if [ "$i" -eq "$longest_index" ]; then
      continue
    fi
    "$QDEL" "${running_ids[$i]}"
    log "QDEL ${running_ids[$i]} ($(( running_seconds_left[$i] / 3600 )) h left); keeping ${running_ids[$longest_index]}"
  done
}


# Once a day: log each running job's time left, and warn about any unit that has
# sat in IN_PROGRESS for over 24 h, because it keeps the GPUs billed.
log_daily_status() {
  local units_text=$1
  local i task_file updated_at updated_epoch
  for i in "${!running_ids[@]}"; do
    log "STATUS ${running_ids[$i]} has $(( running_seconds_left[$i] / 3600 )) h left"
  done
  while IFS=$'\t' read -r task_file updated_at; do
    if [ -z "$task_file" ]; then
      continue
    fi
    # An empty or unreadable timestamp counts as stale. (date -d "" means today.)
    updated_epoch=0
    if [ -n "$updated_at" ]; then
      updated_epoch=$(date -d "$updated_at" +%s 2>/dev/null || echo 0)
    fi
    if [ $(( $(date +%s) - updated_epoch )) -gt "$STALE_UNIT_SECONDS" ]; then
      log "WARNING unit IN_PROGRESS, not updated for over 24 h, holding the GPUs: $task_file"
    fi
  done <<< "$units_text"
}


main() {
  # Never let two copies of this script act at once.
  exec 9> "$LOCK_FILE"
  if ! flock -n 9; then
    exit 0
  fi

  local units_text jobs_text
  units_text=$(list_in_progress_units)
  if ! jobs_text=$(read_standby_jobs); then
    log "qstat failed; doing nothing this run"
    exit 1
  fi

  # Split the jobs into running ones (with seconds left) and waiting ones.
  running_ids=()
  running_seconds_left=()
  local waiting_count=0
  local job_id state requested used
  while IFS=$'\t' read -r job_id state requested used; do
    if [ -z "$job_id" ]; then
      continue
    fi
    if [ "$state" != "R" ]; then
      waiting_count=$(( waiting_count + 1 ))
      continue
    fi
    running_ids+=("$job_id")
    running_seconds_left+=( $(( $(hhmmss_to_seconds "$requested") - $(hhmmss_to_seconds "$used") )) )
  done <<< "$jobs_text"

  local running_count=${#running_ids[@]}

  if [ "$(date +%H)" = "$DAILY_STATUS_HOUR" ]; then
    log_daily_status "$units_text"
  fi

  if [ "$running_count" -ge 2 ]; then
    delete_all_but_longest_job
    return
  fi

  if [ -z "$units_text" ]; then
    release_all_jobs "$jobs_text"
    return
  fi

  local first_unit
  first_unit=$(echo "$units_text" | head -1 | cut -f1)

  if [ "$running_count" -eq 0 ] && [ "$waiting_count" -eq 0 ]; then
    submit_standby_job "unit IN_PROGRESS: $first_unit"
    return
  fi

  if [ "$running_count" -eq 1 ] && [ "$waiting_count" -eq 0 ] \
     && [ "${running_seconds_left[0]}" -le "$RENEW_WHEN_SECONDS_LEFT" ]; then
    submit_standby_job "${running_ids[0]} has $(( running_seconds_left[0] / 60 )) min left"
    return
  fi
}


main
