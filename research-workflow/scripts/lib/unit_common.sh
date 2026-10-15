#!/usr/bin/env bash

# Shared reads of a unit's task.json for check_unit.sh and units.sh.
#
# Both scripts must agree on two questions, so the answers live here once:
#   - has every run of a unit ended? (check 4, and the STALE mark of units.sh)
#   - which profile track does a unit belong to? (the thread root of check 6)
#
# Requires lane_common.sh (lane_task_field, lane_state_is_terminal) to be sourced
# first.

# Prints the repository root that contains a task record.
unit_repository_root() {
  local task_json_path="$1"

  git -C "$(dirname "$task_json_path")" rev-parse --show-toplevel 2>/dev/null || true
}

# Prints one line per run: cell_id, job_id and log_folder, separated by tabs.
unit_runs() {
  local task_json_path="$1"

  jq -r '(.runs // [])[] | [.cell_id, .job_id, .log_folder] | @tsv' "$task_json_path"
}

# Succeeds when one job is no longer known to the scheduler. `qstat <job>` fails
# for a job that has finished or was never known. When qstat itself is missing,
# nothing can be said, so the job counts as not ended.
unit_job_has_left_queue() {
  local job_id="$1"

  if ! command -v qstat >/dev/null 2>&1; then
    return 1
  fi
  if qstat "$job_id" >/dev/null 2>&1; then
    return 1
  fi
  return 0
}

# Succeeds when every run of the unit has a terminal_status.txt or has left the
# queue. A unit with no runs has not ended, because there is nothing to harvest.
unit_runs_have_ended() {
  local task_json_path="$1"
  local repository_root
  local cell_id
  local job_id
  local log_folder
  local run_count=0

  repository_root="$(unit_repository_root "$task_json_path")"
  while IFS=$'\t' read -r cell_id job_id log_folder; do
    [[ -n "$cell_id" ]] || continue
    run_count=$((run_count + 1))
    if [[ -f "$repository_root/$log_folder/terminal_status.txt" ]]; then
      continue
    fi
    if unit_job_has_left_queue "$job_id"; then
      continue
    fi
    return 1
  done < <(unit_runs "$task_json_path")

  [[ "$run_count" -gt 0 ]]
}

# Succeeds when a live version 3 unit is still RUNNING although every run has
# ended. This is check 4 of check_unit.sh and the STALE mark of units.sh.
unit_is_stale() {
  local task_json_path="$1"
  local schema_version
  local unit_state

  schema_version="$(lane_task_field "$task_json_path" schema_version)"
  unit_state="$(lane_task_field "$task_json_path" state)"
  if [[ "$schema_version" != "3" || "$unit_state" != "RUNNING" ]]; then
    return 1
  fi
  unit_runs_have_ended "$task_json_path"
}

# Prints the track object (compact JSON) whose unit_root is the parent folder of
# the unit, searching the given profile files. Prints nothing when none matches.
unit_track_from_profiles() {
  local task_json_path="$1"
  shift
  local unit_root
  local profile_path
  local track_json

  unit_root="$(dirname "$(dirname "$task_json_path")")"
  for profile_path in "$@"; do
    [[ -f "$profile_path" ]] || continue
    track_json="$(jq -c --arg unit_root "$unit_root" \
      '.tracks[] | select(.unit_root == $unit_root)' "$profile_path")"
    if [[ -n "$track_json" ]]; then
      printf '%s\n' "$track_json"
      return 0
    fi
  done
}
