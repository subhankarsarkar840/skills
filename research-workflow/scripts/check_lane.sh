#!/usr/bin/env bash
set -euo pipefail

# Check that one unit stayed inside its declared lane, and that nobody else
# stepped into it.
#
# Three violations matter, and they are the ways parallel units on one branch
# corrupt each other:
#
#   LEAK         this unit's own commits changed a path it does not own, so its
#                path-restricted review diff would omit real work;
#   INTRUSION    a commit belonging to another unit changed a path this unit
#                owns, so this unit's review diff contains foreign work and its
#                frozen execution paths may no longer match implementation_commit;
#   UNATTRIBUTED a commit with no "Unit:" trailer changed a path this unit owns.
#                Nobody can say whose work it is, which is the same problem;
#                the fix is a trailer rather than a revert, so it is reported
#                separately instead of being blamed on another unit.
#
# An owned path this unit never touched is reported but is not a violation: it is
# usually a lane declared slightly wider than it turned out to need.
#
# Usage:
#   check_lane.sh ABSOLUTE_TASK_JSON_PATH
#
# Exit status: 0 clean, 1 violations found, 2 the check could not be performed.

readonly WORKFLOW_PROGRAM_NAME="check-lane"
readonly SCRIPT_DIRECTORY="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"

# shellcheck source=lib/workflow_common.sh
source "$SCRIPT_DIRECTORY/lib/workflow_common.sh"
# shellcheck source=lib/lane_common.sh
source "$SCRIPT_DIRECTORY/lib/lane_common.sh"

usage() {
  printf '%s\n' \
    "Usage: check_lane.sh ABSOLUTE_TASK_JSON_PATH" \
    "" \
    "Reports commits that left this unit's lane and foreign commits that entered it." \
    "Exit 0 clean, 1 violations found, 2 the check could not run."
}

parse_arguments() {
  [[ $# -eq 1 ]] || {
    usage >&2
    exit 2
  }

  task_json_path="$1"
  workflow_require_canonical_existing_path "$task_json_path" "task record"
}

resolve_repository_root() {
  local task_directory

  task_directory="$(dirname "$task_json_path")"
  repository_root="$(git -C "$task_directory" rev-parse --show-toplevel 2>/dev/null || true)"
  [[ -n "$repository_root" ]] ||
    workflow_fail "task record is not inside a Git worktree: $task_json_path"
}

# The lane is checked over base..HEAD rather than base..implementation_commit,
# because the intrusion this exists to catch usually happens *after* the unit
# froze: another unit edits a shared file while this one still has cells to
# submit.
load_unit_range() {
  unit_id="$(lane_task_field "$task_json_path" unit_id)"
  base_commit="$(lane_task_field "$task_json_path" implementation_base_commit)"

  [[ -n "$unit_id" ]] || workflow_fail "task record has no unit_id"
  [[ -n "$base_commit" ]] ||
    workflow_fail "unit has no implementation_base_commit, so it has no lane to check yet"

  git -C "$repository_root" cat-file -e "${base_commit}^{commit}" 2>/dev/null ||
    workflow_fail "implementation_base_commit is not a repository commit: $base_commit"

  current_head="$(git -C "$repository_root" rev-parse HEAD)"
  git -C "$repository_root" merge-base --is-ancestor "$base_commit" "$current_head" ||
    workflow_fail "implementation_base_commit is not an ancestor of HEAD"
}

load_owned_paths() {
  local owned_path

  declare -gA path_is_owned=()
  owned_path_count=0
  while IFS= read -r owned_path; do
    [[ -n "$owned_path" ]] || continue
    path_is_owned["$owned_path"]=1
    owned_path_count=$((owned_path_count + 1))
  done < <(lane_owned_paths "$task_json_path")
}

# Walks every commit once, sorting each changed path into one of the two
# violation buckets by comparing the commit's Unit: trailer with this unit.
collect_lane_violations() {
  local commit_sha
  local commit_unit
  local changed_path

  leak_reports=()
  intrusion_reports=()
  unattributed_reports=()
  declare -gA path_was_touched=()

  while IFS= read -r commit_sha; do
    commit_unit="$(lane_unit_of_commit "$repository_root" "$commit_sha")"
    while IFS= read -r changed_path; do
      [[ -n "$changed_path" ]] || continue
      record_path_against_lane "$commit_sha" "$commit_unit" "$changed_path"
    done < <(lane_paths_changed_by_commit "$repository_root" "$commit_sha")
  done < <(lane_commits_in_range "$repository_root" "$base_commit" "$current_head")
}

# One changed path from one commit. Kept separate so collect_lane_violations
# stays a plain walk and the classification rule is readable on its own.
record_path_against_lane() {
  local commit_sha="$1"
  local commit_unit="$2"
  local changed_path="$3"
  local short_sha="${1:0:9}"

  if [[ "$commit_unit" == "$unit_id" ]]; then
    path_was_touched["$changed_path"]=1
    # Own commit, path outside the declared lane.
    if [[ -z "${path_is_owned[$changed_path]:-}" ]]; then
      leak_reports+=("$changed_path  (commit $short_sha)")
    fi
    return 0
  fi

  # Foreign or untagged commit. Only its overlap with this lane matters; a
  # commit that stays in its own lane is exactly what parallel work should do.
  if [[ -z "${path_is_owned[$changed_path]:-}" ]]; then
    return 0
  fi
  if [[ "$commit_unit" == "$LANE_UNTAGGED_UNIT" ]]; then
    unattributed_reports+=("$changed_path  (commit $short_sha, no Unit: trailer)")
    return 0
  fi
  intrusion_reports+=("$changed_path  (commit $short_sha, Unit: $commit_unit)")
}

collect_untouched_owned_paths() {
  local owned_path

  untouched_reports=()
  for owned_path in "${!path_is_owned[@]}"; do
    if [[ -z "${path_was_touched[$owned_path]:-}" ]]; then
      untouched_reports+=("$owned_path")
    fi
  done
}

print_report_section() {
  local heading="$1"
  shift
  local report_line

  [[ $# -gt 0 ]] || return 0
  printf '%s\n' "$heading"
  for report_line in "$@"; do
    printf '  %s\n' "$report_line"
  done
}

report_and_exit() {
  printf 'unit %s: %s owned path(s), range %s..%s\n' \
    "$unit_id" "$owned_path_count" "${base_commit:0:9}" "${current_head:0:9}"

  print_report_section \
    "LEAK: this unit's commits changed paths it does not own" \
    ${leak_reports+"${leak_reports[@]}"}
  print_report_section \
    "INTRUSION: another unit's commits changed paths this unit owns" \
    ${intrusion_reports+"${intrusion_reports[@]}"}
  print_report_section \
    "UNATTRIBUTED: commits with no Unit: trailer changed paths this unit owns" \
    ${unattributed_reports+"${unattributed_reports[@]}"}
  print_report_section \
    "note: owned but never touched by this unit" \
    ${untouched_reports+"${untouched_reports[@]}"}

  if [[ ${#leak_reports[@]} -gt 0 ||
        ${#intrusion_reports[@]} -gt 0 ||
        ${#unattributed_reports[@]} -gt 0 ]]; then
    printf 'lane check FAILED for %s\n' "$unit_id"
    exit 1
  fi
  printf 'lane check passed for %s\n' "$unit_id"
}

parse_arguments "$@"
resolve_repository_root
load_unit_range
load_owned_paths
collect_lane_violations
collect_untouched_owned_paths
report_and_exit
