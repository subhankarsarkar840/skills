#!/usr/bin/env bash
set -euo pipefail

# List every research unit under one or more unit roots, report lanes that two
# live units both claim, and draw the graph of units from parent_unit_id.
#
# Everything printed here is derived from the per-unit task.json records -- there
# is no second source of truth. The graph is drawn from task.json.parent_unit_id
# only, so a wrong edge is corrected in task.json and never in a drawing.
#
# The overlap report is the cheap version of the collision that would otherwise
# surface days later at qsub, with no indication of which unit caused it. Only
# live units (not DONE, SUPERSEDED or CANCELLED) enter it, and a live unit leaves
# it once it is RUNNING with every run on a frozen copy (freeze_and_submit.sh).
#
# Usage:
#   units.sh UNIT_ROOT [UNIT_ROOT...]
#       list the units; a live unit whose runs have all ended while it is still
#       RUNNING is marked STALE
#   units.sh UNIT_ROOT [UNIT_ROOT...] --tree [--thread THREAD_ID]
#       print the parent graph with states, optionally only for one thread
#   units.sh UNIT_ROOT [UNIT_ROOT...] --tree --thread THREAD_ID --write-thread THREAD_FILE
#       replace the text between <!-- graph:start ... --> and <!-- graph:end -->
#       of THREAD_FILE atomically; refuse if the markers are missing, duplicated
#       or out of order
#
# Relative unit roots are accepted. Only --write-thread writes anything.
#
# Exit status: 0 success, 1 overlap found (list mode), 2 the script failed.

readonly WORKFLOW_PROGRAM_NAME="units"
readonly SCRIPT_DIRECTORY="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
readonly GRAPH_START_PREFIX="<!-- graph:start"
readonly GRAPH_END_LINE="<!-- graph:end -->"
readonly TREE_STATE_COLUMN=52

# shellcheck source=lib/workflow_common.sh
source "$SCRIPT_DIRECTORY/lib/workflow_common.sh"
# shellcheck source=lib/lane_common.sh
source "$SCRIPT_DIRECTORY/lib/lane_common.sh"
# shellcheck source=lib/unit_common.sh
source "$SCRIPT_DIRECTORY/lib/unit_common.sh"

usage() {
  printf '%s\n' \
    "Usage: units.sh UNIT_ROOT [UNIT_ROOT...]" \
    "       units.sh UNIT_ROOT [UNIT_ROOT...] --tree [--thread THREAD_ID]" \
    "       units.sh UNIT_ROOT [UNIT_ROOT...] --tree --thread THREAD_ID --write-thread THREAD_FILE" \
    "" \
    "Lists units, reports paths claimed by two live units, and draws the parent graph." \
    "Exit 0 success, 1 overlap found, 2 the script failed."
}

parse_arguments() {
  local unit_root

  unit_roots=()
  tree_mode=0
  thread_filter=""
  thread_file=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --tree)
        tree_mode=1
        shift
        ;;
      --thread)
        [[ $# -ge 2 ]] || workflow_fail "--thread needs a thread ID"
        thread_filter="$2"
        shift 2
        ;;
      --write-thread)
        [[ $# -ge 2 ]] || workflow_fail "--write-thread needs a file"
        thread_file="$2"
        shift 2
        ;;
      --help)
        usage
        exit 0
        ;;
      *)
        unit_root="$(realpath -e "$1" 2>/dev/null || true)"
        [[ -n "$unit_root" && -d "$unit_root" ]] ||
          workflow_fail "unit root is not a directory: $1"
        unit_roots+=("$unit_root")
        shift
        ;;
    esac
  done

  if [[ ${#unit_roots[@]} -eq 0 ]]; then
    usage >&2
    exit 2
  fi
  if [[ -n "$thread_file" && ( "$tree_mode" -eq 0 || -z "$thread_filter" ) ]]; then
    workflow_fail "--write-thread needs --tree and --thread"
  fi
}

# Reads every task.json once. Live units also register their owned paths, so the
# overlap pass can find two claimants without re-reading anything.
scan_all_unit_roots() {
  local unit_root
  local task_json_path

  unit_ids=()
  declare -gA state_of_unit=()
  declare -gA parent_of_unit=()
  declare -gA thread_of_unit=()
  declare -gA row_of_unit=()
  declare -gA claimant_of_path=()
  overlap_reports=()

  for unit_root in "${unit_roots[@]}"; do
    for task_json_path in "$unit_root"/*/task.json; do
      [[ -f "$task_json_path" ]] || continue
      scan_one_unit "$task_json_path"
    done
  done
}

scan_one_unit() {
  local task_json_path="$1"
  local unit_id
  local unit_state
  local shown_state
  local thread_id
  local next_action

  unit_id="$(lane_task_field "$task_json_path" unit_id)"
  unit_state="$(lane_task_field "$task_json_path" state)"
  thread_id="$(lane_task_field "$task_json_path" thread_id)"
  next_action="$(lane_task_field "$task_json_path" next_action)"

  unit_ids+=("$unit_id")
  state_of_unit["$unit_id"]="$unit_state"
  parent_of_unit["$unit_id"]="$(lane_task_field "$task_json_path" parent_unit_id)"
  thread_of_unit["$unit_id"]="$thread_id"

  shown_state="$unit_state"
  if unit_is_stale "$task_json_path"; then
    shown_state="$unit_state STALE"
  fi
  row_of_unit["$unit_id"]="$(printf '%-44s %-16s %-28s %s' \
    "$unit_id" "$shown_state" "${thread_id:--}" "$next_action")"

  # A terminal unit has released its lane, so its paths are free to reclaim.
  if lane_state_is_terminal "$unit_state"; then
    return 0
  fi
  # A unit whose runs all execute from frozen copies has released its lane at
  # RUNNING, because no queued job reads the live files.
  if unit_lane_is_released "$task_json_path"; then
    return 0
  fi
  register_lane_claims "$task_json_path" "$unit_id"
}

register_lane_claims() {
  local task_json_path="$1"
  local unit_id="$2"
  local owned_path
  local existing_claimant

  while IFS= read -r owned_path; do
    [[ -n "$owned_path" ]] || continue
    existing_claimant="${claimant_of_path[$owned_path]:-}"
    if [[ -n "$existing_claimant" ]]; then
      overlap_reports+=("$owned_path  claimed by $existing_claimant and $unit_id")
      continue
    fi
    claimant_of_path["$owned_path"]="$unit_id"
  done < <(lane_owned_paths "$task_json_path")
}

report_list_and_exit() {
  local unit_id
  local overlap_report

  printf '%-44s %-16s %-28s %s\n' unit state thread next
  for unit_id in ${unit_ids+"${unit_ids[@]}"}; do
    printf '%s\n' "${row_of_unit[$unit_id]}"
  done

  if [[ ${#overlap_reports[@]} -eq 0 ]]; then
    return 0
  fi

  printf '\nOVERLAP: two live units claim the same path\n'
  for overlap_report in "${overlap_reports[@]}"; do
    printf '  %s\n' "$overlap_report"
  done
  exit 1
}

# --- the tree ----------------------------------------------------------------

# Succeeds when a unit belongs in the drawing: every unit without --thread, and
# only the thread's units with it.
unit_is_selected() {
  local unit_id="$1"

  if [[ -z "$thread_filter" ]]; then
    return 0
  fi
  [[ "${thread_of_unit[$unit_id]}" == "$thread_filter" ]]
}

# Prints the selected children of one unit, sorted by unit ID, one per line.
selected_children_of() {
  local parent_id="$1"
  local unit_id

  for unit_id in ${unit_ids+"${unit_ids[@]}"}; do
    if [[ "${parent_of_unit[$unit_id]}" == "$parent_id" ]] && unit_is_selected "$unit_id"; then
      printf '%s\n' "$unit_id"
    fi
  done | sort
}

# A root is a selected unit whose parent is absent, unknown, or not selected.
selected_roots() {
  local unit_id
  local parent_id

  for unit_id in ${unit_ids+"${unit_ids[@]}"}; do
    unit_is_selected "$unit_id" || continue
    parent_id="${parent_of_unit[$unit_id]}"
    if [[ -z "$parent_id" || -z "${state_of_unit[$parent_id]+set}" ]]; then
      printf '%s\n' "$unit_id"
      continue
    fi
    if ! unit_is_selected "$parent_id"; then
      printf '%s\n' "$unit_id"
    fi
  done | sort
}

# Prints one tree line with the state aligned in one column. The width is counted
# in characters, so the UTF-8 locale is set for the length of the label.
print_tree_line() {
  local label="$1"
  local unit_state="$2"
  local LC_ALL=C.UTF-8
  local padding_width

  padding_width=$((TREE_STATE_COLUMN - ${#label}))
  if [[ "$padding_width" -lt 1 ]]; then
    padding_width=1
  fi
  printf '%s%*s%s\n' "$label" "$padding_width" "" "$unit_state"
}

# Prints one unit and, below it, its whole subtree. line_prefix is the drawing
# inherited from the ancestors; connector is "├── ", "└── " or "" for a root.
print_subtree() {
  local unit_id="$1"
  local line_prefix="$2"
  local connector="$3"
  local child_prefix
  local children=()
  local child_id
  local child_index=0

  print_tree_line "$line_prefix$connector$unit_id" "${state_of_unit[$unit_id]}"

  child_prefix="$line_prefix"
  if [[ "$connector" == "├── " ]]; then
    child_prefix="$line_prefix│   "
  fi
  if [[ "$connector" == "└── " ]]; then
    child_prefix="$line_prefix    "
  fi

  while IFS= read -r child_id; do
    if [[ -n "$child_id" ]]; then
      children+=("$child_id")
    fi
  done < <(selected_children_of "$unit_id")

  for child_id in ${children+"${children[@]}"}; do
    child_index=$((child_index + 1))
    if [[ "$child_index" -eq ${#children[@]} ]]; then
      print_subtree "$child_id" "$child_prefix" "└── "
    else
      print_subtree "$child_id" "$child_prefix" "├── "
    fi
  done
}

print_tree() {
  local root_id

  while IFS= read -r root_id; do
    [[ -n "$root_id" ]] || continue
    print_subtree "$root_id" "" ""
  done < <(selected_roots)
}

# --- writing the graph block of a thread file --------------------------------

require_one_graph_block() {
  local start_count
  local end_count
  local start_line_number
  local end_line_number

  [[ -f "$thread_file" ]] || workflow_fail "thread file does not exist: $thread_file"
  start_count="$(grep -c -- "^$GRAPH_START_PREFIX" "$thread_file" || true)"
  end_count="$(grep -c -x -F -- "$GRAPH_END_LINE" "$thread_file" || true)"
  [[ "$start_count" -eq 1 && "$end_count" -eq 1 ]] ||
    workflow_fail "thread file must hold exactly one graph:start and one graph:end marker: $thread_file"

  start_line_number="$(grep -n -- "^$GRAPH_START_PREFIX" "$thread_file" | cut -d: -f1)"
  end_line_number="$(grep -n -x -F -- "$GRAPH_END_LINE" "$thread_file" | cut -d: -f1)"
  [[ "$start_line_number" -lt "$end_line_number" ]] ||
    workflow_fail "graph:end comes before graph:start: $thread_file"

  graph_start_line="$start_line_number"
  graph_end_line="$end_line_number"
}

# The block is fenced as text, so Markdown keeps the drawing's line breaks.
# check_unit.sh check 6 compares a thread file's block with this exact output.
print_graph_block_body() {
  printf '```text\n'
  print_tree
  printf '```\n'
}

write_thread_file() {
  local rewritten_path

  require_one_graph_block
  rewritten_path="$(mktemp)"
  {
    head -n "$graph_start_line" "$thread_file"
    print_graph_block_body
    tail -n "+$graph_end_line" "$thread_file"
  } > "$rewritten_path"
  workflow_atomic_replace_from_file "$thread_file" "$rewritten_path"
  rm -f "$rewritten_path"
}

parse_arguments "$@"
scan_all_unit_roots
if [[ -n "$thread_file" ]]; then
  write_thread_file
  exit 0
fi
if [[ "$tree_mode" -eq 1 ]]; then
  print_tree
  exit 0
fi
report_list_and_exit
