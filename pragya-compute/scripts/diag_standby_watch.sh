#!/bin/bash
# Keep one 4-GPU interactive job named "diag_standby" alive for diagnostic scripts.
#
# Runs hourly from cron on login01. Uses only qstat, qsub, qdel and tmux, so it
# is allowed on a login node. On each run it does at most one of these:
#   - no diag_standby job at all            -> submit one
#   - one running job with <= 24 h left     -> submit the next one (overlap)
#   - two or more running jobs              -> qdel all but the one with most time left
# Once a day it also logs how many hours each job has left.
#
# Rules this implements: skill pragya-compute, "Standing diagnostic allocation".

set -uo pipefail

JOB_NAME=diag_standby
RENEW_WHEN_SECONDS_LEFT=$(( 24 * 3600 ))
DAILY_STATUS_HOUR=09

# Absolute paths: cron and an already-running tmux server may not have PBS on PATH.
QSTAT=/opt/pbs/2026.0.0/bin/qstat
QSUB=/opt/pbs/2026.0.0/bin/qsub
QDEL=/opt/pbs/2026.0.0/bin/qdel
TMUX_BIN=$HOME/bin/tmux

LOG_FILE=$HOME/logs/diag_standby_watch.log
LOCK_FILE=$HOME/logs/diag_standby_watch.lock

QSUB_COMMAND="$QSUB -I -N $JOB_NAME -lselect=1:ncpus=4:ngpus=4 -lwalltime=96:00:00 -P neural-operator.spons -q standard -m bea"


log() {
  echo "$(date '+%F %T') $*" >> "$LOG_FILE"
}


# Convert "HH:MM:SS" to a number of seconds. 10# stops "08" being read as octal.
hhmmss_to_seconds() {
  local hours minutes seconds
  IFS=: read -r hours minutes seconds <<< "$1"
  echo $(( 10#$hours * 3600 + 10#$minutes * 60 + 10#$seconds ))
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

  "$TMUX_BIN" new-session -d -s "$session_name" "$QSUB_COMMAND"
  log "SUBMIT ($reason): started qsub -I in tmux session $session_name"

  # qsub -I needs a few seconds to register the job; check that it did.
  sleep 30
  if read_standby_jobs | grep -q .; then
    log "SUBMIT ok: $(read_standby_jobs | cut -f1,2 | tr '\t\n' ' ')"
  else
    log "SUBMIT FAILED: no $JOB_NAME job visible after 30 s. Run by hand to see the error: $QSUB_COMMAND"
  fi
}


main() {
  # Never let two copies of this script act at once.
  exec 9> "$LOCK_FILE"
  if ! flock -n 9; then
    exit 0
  fi

  local jobs_text
  if ! jobs_text=$(read_standby_jobs); then
    log "qstat failed; doing nothing this run"
    exit 1
  fi

  # Split the jobs into running ones (with seconds left) and waiting ones.
  local running_ids=()
  local running_seconds_left=()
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

  # Once a day, record how much time every running job has left.
  if [ "$(date +%H)" = "$DAILY_STATUS_HOUR" ]; then
    local i
    for i in "${!running_ids[@]}"; do
      log "STATUS ${running_ids[$i]} has $(( running_seconds_left[$i] / 3600 )) h left"
    done
    log "STATUS running=$running_count waiting=$waiting_count"
  fi

  if [ "$running_count" -ge 2 ]; then
    delete_all_but_longest_job
    return
  fi

  if [ "$running_count" -eq 0 ] && [ "$waiting_count" -eq 0 ]; then
    submit_standby_job "no $JOB_NAME job exists"
    return
  fi

  if [ "$running_count" -eq 1 ] && [ "$waiting_count" -eq 0 ] \
     && [ "${running_seconds_left[0]}" -le "$RENEW_WHEN_SECONDS_LEFT" ]; then
    submit_standby_job "${running_ids[0]} has $(( running_seconds_left[0] / 3600 )) h left"
    return
  fi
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


main
