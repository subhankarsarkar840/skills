#!/usr/bin/env bash

# Shared reads of a unit's task.json for check_unit.sh, units.sh and the
# frozen-copy scripts.
#
# These scripts must agree on four questions, so the answers live here once:
#   - has every run of a unit ended? (check 4, and the STALE mark of units.sh)
#   - which profile track does a unit belong to? (the thread root of check 6)
#   - has a unit released its lane at RUNNING? (units.sh)
#   - how is a frozen copy removed safely? (freeze_and_submit.sh and
#     release_frozen_copies.sh)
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

# Succeeds when a unit has released its lane before reaching a terminal state: it is
# RUNNING, HARVESTING or NEEDS_DECISION, and every run executes from a frozen copy
# (runs[].code_copy, written by freeze_and_submit.sh), so no queued job reads the
# live files. A re-implementation must claim the lane again with units.sh.
unit_lane_is_released() {
  local task_json_path="$1"
  local unit_state
  local run_count
  local frozen_run_count

  unit_state="$(lane_task_field "$task_json_path" state)"
  case "$unit_state" in
    RUNNING | HARVESTING | NEEDS_DECISION) ;;
    *) return 1 ;;
  esac
  run_count="$(jq '(.runs // []) | length' "$task_json_path")"
  frozen_run_count="$(jq '[(.runs // [])[] | select((.code_copy // "") != "")] | length' "$task_json_path")"
  [[ "$run_count" -gt 0 && "$run_count" == "$frozen_run_count" ]]
}

# Removes one frozen copy made by freeze_and_submit.sh. The symbolic links to the
# original data/ and processed_data/ are deleted first, as links, so that nothing
# below can reach the original folders. Refuses a path outside the frozen root or a
# folder that is not a worktree of the repository.
unit_remove_frozen_copy() {
  local repository_root="$1"
  local code_copy="$2"
  local frozen_root="$3"

  if [[ "$code_copy" == "$frozen_root" || "$code_copy" != "$frozen_root"/* ]]; then
    printf 'not removed: %s is not inside %s\n' "$code_copy" "$frozen_root" >&2
    return 1
  fi
  if ! git -C "$repository_root" worktree list --porcelain | grep -qxF "worktree $code_copy"; then
    printf 'not removed: %s is not a worktree of %s\n' "$code_copy" "$repository_root" >&2
    return 1
  fi
  # The folders are read-only, so they are made writable before a link inside
  # them can be deleted. find does not follow links, so the originals are untouched.
  find "$code_copy" -type d -exec chmod u+w {} +
  find "$code_copy" -type l -exec rm -f -- {} +
  if [[ -n "$(find "$code_copy" -type l -print -quit)" ]]; then
    printf 'not removed: a link inside %s could not be deleted\n' "$code_copy" >&2
    return 1
  fi
  find "$code_copy" -exec chmod u+w {} +
  git -C "$repository_root" worktree remove --force "$code_copy"
}
