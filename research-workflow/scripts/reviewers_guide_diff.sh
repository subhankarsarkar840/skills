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
# With --links, every hunk gets its own ```diff block, preceded by a Markdown link
# to the hunk's lines in the new file. A link cannot render inside a code block,
# so the block is closed before each link. The link path is relative to the
# folder of the guide (task.json.paths.reviewer_guide), and the fragment is
# #L<first>-L<last>, read from the hunk header "@@ -a,b +c,d @@".
#
# Usage:
#   reviewers_guide_diff.sh BASE_COMMIT HEAD_COMMIT [PATH...]
#   reviewers_guide_diff.sh --task-json ABSOLUTE_TASK_JSON_PATH [--links]

readonly WORKFLOW_PROGRAM_NAME="reviewers-guide-diff"
readonly SCRIPT_DIRECTORY="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"

# shellcheck source=lib/workflow_common.sh
source "$SCRIPT_DIRECTORY/lib/workflow_common.sh"
# shellcheck source=lib/lane_common.sh
source "$SCRIPT_DIRECTORY/lib/lane_common.sh"

usage() {
  printf '%s\n' \
    "Usage: reviewers_guide_diff.sh BASE_COMMIT HEAD_COMMIT [PATH...]" \
    "       reviewers_guide_diff.sh --task-json ABSOLUTE_TASK_JSON_PATH [--links]" \
    "" \
    "Prints the '## 8. Diff' section for the frozen implementation range." \
    "BASE_COMMIT must be an ancestor of HEAD_COMMIT." \
    "Paths, when given, are repository-relative and matched literally." \
    "--task-json takes both commits and the path list from the unit's record." \
    "--links writes a link to the new-file lines above every hunk."
}

parse_arguments() {
  write_links=0
  task_json_path=""
  if [[ "${1:-}" == "--task-json" ]]; then
    [[ $# -eq 2 || ( $# -eq 3 && "${3:-}" == "--links" ) ]] || {
      usage >&2
      exit 2
    }
    if [[ $# -eq 3 ]]; then
      write_links=1
    fi
    task_json_path="$2"
    load_arguments_from_task_record "$task_json_path"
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

# The folder the links are written relative to: the folder of the guide named by
# task.json.paths.reviewer_guide, or the unit folder when that path is null.
resolve_guide_directory() {
  local guide_path

  guide_directory=""
  if [[ "$write_links" -eq 0 ]]; then
    return 0
  fi
  guide_path="$(jq -r '.paths.reviewer_guide // ""' "$task_json_path")"
  if [[ -z "$guide_path" ]]; then
    guide_directory="$(dirname "$task_json_path")"
    return 0
  fi
  guide_directory="$(dirname "$repository_root/$guide_path")"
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

print_raw_diff() {
  if [[ ${#literal_pathspecs[@]} -gt 0 ]]; then
    git -C "$repository_root" diff "$base_commit" "$head_commit" -- "${literal_pathspecs[@]}"
  else
    git -C "$repository_root" diff "$base_commit" "$head_commit"
  fi
}

# Prints the Markdown link for one hunk of new file new_file_path, whose header
# says the hunk starts at new-file line first_line and spans line_count lines.
print_hunk_link() {
  local new_file_path="$1"
  local first_line="$2"
  local line_count="$3"
  local relative_target
  local last_line
  local file_name

  relative_target="$(realpath -m --relative-to="$guide_directory" "$repository_root/$new_file_path")"
  file_name="$(basename "$new_file_path")"

  # A hunk that only deletes lines has no new lines; link to the line after which
  # the deletion happened.
  if [[ "$line_count" -eq 0 ]]; then
    printf '[%s:L%s (lines deleted after this line)](%s#L%s)\n' \
      "$file_name" "$first_line" "$relative_target" "$first_line"
    return 0
  fi
  last_line=$((first_line + line_count - 1))
  printf '[%s:L%s-L%s](%s#L%s-L%s)\n' \
    "$file_name" "$first_line" "$last_line" "$relative_target" "$first_line" "$last_line"
}

# Splits the raw diff into one ```diff block per hunk, each preceded by its link.
# The file header lines (diff --git, index, ---, +++) open a "File:" line instead.
print_linked_diff() {
  local diff_line
  local new_file_path=""
  local block_is_open=0
  local hunk_pattern='^@@ -[0-9]+(,[0-9]+)? \+([0-9]+)(,([0-9]+))? @@'
  local first_line
  local line_count

  while IFS= read -r diff_line; do
    if [[ "$diff_line" == "diff --git "* ]]; then
      if [[ "$block_is_open" -eq 1 ]]; then
        printf '```\n\n'
        block_is_open=0
      fi
      continue
    fi
    if [[ "$diff_line" == "+++ "* ]]; then
      new_file_path="${diff_line#+++ b/}"
      if [[ "$diff_line" == "+++ /dev/null" ]]; then
        new_file_path=""
      fi
      continue
    fi
    if [[ "$diff_line" == "--- "* || "$diff_line" == "index "* ]]; then
      continue
    fi
    if [[ "$diff_line" =~ $hunk_pattern ]]; then
      first_line="${BASH_REMATCH[2]}"
      line_count="${BASH_REMATCH[4]:-1}"
      if [[ "$block_is_open" -eq 1 ]]; then
        printf '```\n\n'
      fi
      if [[ -n "$new_file_path" ]]; then
        print_hunk_link "$new_file_path" "$first_line" "$line_count"
      else
        printf 'File deleted in this range.\n'
      fi
      printf '\n```diff\n'
      block_is_open=1
    fi
    if [[ "$block_is_open" -eq 1 ]]; then
      printf '%s\n' "$diff_line"
    fi
  done < <(print_raw_diff)

  if [[ "$block_is_open" -eq 1 ]]; then
    printf '```\n'
  fi
}

print_diff_section() {
  printf '## 8. Diff\n\n'
  printf 'Range: `%s` → `%s`. One "why" line per hunk group.\n\n' \
    "$base_commit" "$head_commit"
  if [[ "$write_links" -eq 1 ]]; then
    print_linked_diff
    return 0
  fi
  printf '```diff\n'
  print_raw_diff
  printf '```\n'
}

parse_arguments "$@"
resolve_repository_root
resolve_guide_directory
require_frozen_ancestor_range
build_literal_pathspecs
print_diff_section
