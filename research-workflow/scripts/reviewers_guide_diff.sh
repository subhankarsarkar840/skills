#!/usr/bin/env bash
set -euo pipefail

# Emit section 8 of REVIEWERS_GUIDE.md — the full diff of one unit's implementation.
#
# The point is the frozen range. "This experiment's diff" computed against whatever
# is currently on the branch silently includes every unrelated commit that landed in
# between, which is exactly the failure this section exists to prevent. So the base
# is read from task.json.implementation_base_commit, and this script refuses to run
# unless it is a real ancestor of the head commit.
#
# Freezing the endpoints is not enough once two units commit to the same branch.
# A foreign commit landing *inside* the frozen range is a valid ancestor range,
# so it passes every guard here and its hunks are rendered as this unit's work.
# Restricting the diff to the unit's owned_paths removes it, because paths do not
# interleave the way commits do. --task-json reads that list from the record so
# the caller cannot forget to pass it.
#
# Usage:
#   reviewers_guide_diff.sh BASE_COMMIT HEAD_COMMIT [PATH...]
#   reviewers_guide_diff.sh --task-json ABSOLUTE_TASK_JSON_PATH

readonly WORKFLOW_PROGRAM_NAME="reviewers-guide-diff"
readonly SCRIPT_DIRECTORY="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"

# shellcheck source=lib/workflow_common.sh
source "$SCRIPT_DIRECTORY/lib/workflow_common.sh"
# shellcheck source=lib/lane_common.sh
source "$SCRIPT_DIRECTORY/lib/lane_common.sh"

usage() {
  printf '%s\n' \
    "Usage: reviewers_guide_diff.sh BASE_COMMIT HEAD_COMMIT [PATH...]" \
    "       reviewers_guide_diff.sh --task-json ABSOLUTE_TASK_JSON_PATH" \
    "" \
    "Prints the '## 8. Diff' section for the frozen implementation range." \
    "BASE_COMMIT must be an ancestor of HEAD_COMMIT." \
    "Paths, when given, are repository-relative and matched literally." \
    "--task-json takes both commits and the path list from the unit's record."
}

parse_arguments() {
  if [[ "${1:-}" == "--task-json" ]]; then
    [[ $# -eq 2 ]] || {
      usage >&2
      exit 2
    }
    load_arguments_from_task_record "$2"
  else
    [[ $# -ge 2 ]] || {
      usage >&2
      exit 2
    }
    base_commit="$1"
    head_commit="$2"
    shift 2
    requested_paths=("$@")
  fi

  [[ "$base_commit" =~ ^[0-9a-f]{7,64}$ ]] ||
    workflow_fail "base commit must be a hexadecimal object name"
  [[ "$head_commit" =~ ^[0-9a-f]{7,64}$ ]] ||
    workflow_fail "head commit must be a hexadecimal object name"
}

# The record's own view of this unit: where the work started, where it froze, and
# which paths belong to it.
load_arguments_from_task_record() {
  local task_json_path="$1"
  local owned_path

  workflow_require_canonical_existing_path "$task_json_path" "task record"
  base_commit="$(lane_task_field "$task_json_path" implementation_base_commit)"
  head_commit="$(lane_task_field "$task_json_path" implementation_commit)"

  requested_paths=()
  while IFS= read -r owned_path; do
    [[ -n "$owned_path" ]] || continue
    requested_paths+=("$owned_path")
  done < <(lane_owned_paths "$task_json_path")

  [[ ${#requested_paths[@]} -gt 0 ]] ||
    workflow_fail "task record declares no owned_paths, so the diff cannot be restricted"
}

resolve_repository_root() {
  repository_root="$(git rev-parse --show-toplevel 2>/dev/null || true)"
  [[ -n "$repository_root" ]] ||
    workflow_fail "not inside a Git worktree"
}

require_frozen_ancestor_range() {
  git -C "$repository_root" cat-file -e "${base_commit}^{commit}" 2>/dev/null ||
    workflow_fail "base commit does not identify a repository commit: $base_commit"
  git -C "$repository_root" cat-file -e "${head_commit}^{commit}" 2>/dev/null ||
    workflow_fail "head commit does not identify a repository commit: $head_commit"
  git -C "$repository_root" merge-base --is-ancestor "$base_commit" "$head_commit" ||
    workflow_fail "base commit is not an ancestor of the head commit"
}

build_literal_pathspecs() {
  local requested_path

  literal_pathspecs=()
  for requested_path in ${requested_paths+"${requested_paths[@]}"}; do
    literal_pathspecs+=("$(workflow_literal_pathspec "$requested_path")")
  done
}

print_diff_section() {
  printf '## 8. Diff\n\n'
  printf 'Range: `%s` → `%s`. One "why" line per hunk group.\n\n' \
    "$base_commit" "$head_commit"
  printf '```diff\n'
  if [[ ${#literal_pathspecs[@]} -gt 0 ]]; then
    git -C "$repository_root" diff "$base_commit" "$head_commit" -- "${literal_pathspecs[@]}"
  else
    git -C "$repository_root" diff "$base_commit" "$head_commit"
  fi
  printf '```\n'
}

parse_arguments "$@"
resolve_repository_root
require_frozen_ancestor_range
build_literal_pathspecs
print_diff_section
