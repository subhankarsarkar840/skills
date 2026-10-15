#!/usr/bin/env bash
set -euo pipefail

# Remove the frozen copies of one unit whose runs have all ended.
#
# freeze_and_submit.sh records the copy that each run executes in
# task.json.runs[].code_copy. A copy is removed only when every run that names it
# has a terminal_status.txt or has left the queue, so a copy shared by a later job
# of the same commit stays until that job ends too. The links to the original data/
# and processed_data/ are deleted as links before anything else is removed.
#
# The harvest job calls this after the harvest; an agent may call it at any time,
# because it never removes a copy that a live job may still read.
#
# Usage:
#   release_frozen_copies.sh TASK_JSON
#
# FROZEN_ROOT defaults to $HOME/scratch/frozen.
# Exit status: 0 done (some copies may be kept), 2 the script failed.

readonly WORKFLOW_PROGRAM_NAME="release-frozen-copies"
readonly SCRIPT_DIRECTORY="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"

# shellcheck source=lib/workflow_common.sh
source "$SCRIPT_DIRECTORY/lib/workflow_common.sh"
# shellcheck source=lib/lane_common.sh
source "$SCRIPT_DIRECTORY/lib/lane_common.sh"
# shellcheck source=lib/unit_common.sh
source "$SCRIPT_DIRECTORY/lib/unit_common.sh"

[[ $# -eq 1 && "$1" != "--help" ]] || {
  printf '%s\n' "Usage: release_frozen_copies.sh TASK_JSON" >&2
  exit 2
}
task_json_path="$(realpath -e "$1" 2>/dev/null || true)"
[[ -n "$task_json_path" ]] || workflow_fail "the task record does not exist: $1"
repository_root="$(unit_repository_root "$task_json_path")"
[[ -n "$repository_root" ]] || workflow_fail "task record is not inside a Git worktree: $task_json_path"
frozen_root="${FROZEN_ROOT:-$HOME/scratch/frozen}"

# Succeeds when every run that names this copy has ended.
copy_runs_have_ended() {
  local code_copy="$1"
  local job_id
  local log_folder

  while IFS=$'\t' read -r job_id log_folder; do
    [[ -n "$job_id" ]] || continue
    if [[ -f "$repository_root/$log_folder/terminal_status.txt" ]]; then
      continue
    fi
    if unit_job_has_left_queue "$job_id"; then
      continue
    fi
    return 1
  done < <(jq -r --arg copy "$code_copy" \
    '(.runs // [])[] | select(.code_copy == $copy) | [.job_id, .log_folder] | @tsv' "$task_json_path")
  return 0
}

while IFS= read -r code_copy; do
  [[ -n "$code_copy" ]] || continue
  if [[ ! -e "$code_copy" ]]; then
    printf 'already removed: %s\n' "$code_copy"
    continue
  fi
  if ! copy_runs_have_ended "$code_copy"; then
    printf 'kept, a run still uses it: %s\n' "$code_copy"
    continue
  fi
  if unit_remove_frozen_copy "$repository_root" "$code_copy" "$frozen_root"; then
    printf 'removed: %s\n' "$code_copy"
  fi
done < <(jq -r '[(.runs // [])[] | .code_copy // empty] | unique | .[]' "$task_json_path")
