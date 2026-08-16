#!/usr/bin/env bash
set -euo pipefail

# List every research unit under one or more unit roots, and report lanes that
# two live units both claim.
#
# This exists because routing.md says to read "the active unit's task.json" and
# never says how to find it. With one unit that is obvious; with three in flight
# a cold chat has no derivation path at all and has to guess. Everything printed
# here is derived from the per-unit task.json records -- there is no second
# source of truth and nothing is written.
#
# The overlap report is the cheap version of the collision that would otherwise
# surface days later as "execution path differs from implementation_commit" at
# qsub, with no indication of which unit caused it.
#
# Usage:
#   units.sh ABSOLUTE_UNIT_ROOT [ABSOLUTE_UNIT_ROOT...]
#
# Exit status: 0 no overlap, 1 two live units claim a path, 2 the scan failed.

readonly WORKFLOW_PROGRAM_NAME="units"
readonly SCRIPT_DIRECTORY="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"

# shellcheck source=lib/workflow_common.sh
source "$SCRIPT_DIRECTORY/lib/workflow_common.sh"
# shellcheck source=lib/lane_common.sh
source "$SCRIPT_DIRECTORY/lib/lane_common.sh"

usage() {
  printf '%s\n' \
    "Usage: units.sh ABSOLUTE_UNIT_ROOT [ABSOLUTE_UNIT_ROOT...]" \
    "" \
    "Prints one line per unit and reports paths claimed by two live units." \
    "Read-only. Exit 0 no overlap, 1 overlap found, 2 the scan failed."
}

parse_arguments() {
  [[ $# -ge 1 ]] || {
    usage >&2
    exit 2
  }

  unit_roots=("$@")
  local unit_root

  for unit_root in "${unit_roots[@]}"; do
    workflow_require_canonical_existing_path "$unit_root" "unit root"
    [[ -d "$unit_root" ]] || workflow_fail "unit root is not a directory: $unit_root"
  done
}

# Collects one row per unit. Live units additionally register their owned paths
# so the overlap pass can find two claimants without re-reading anything.
scan_all_unit_roots() {
  local unit_root
  local task_json_path

  unit_rows=()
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
  local record_mode
  local next_action

  unit_id="$(lane_task_field "$task_json_path" unit_id)"
  unit_state="$(lane_task_field "$task_json_path" state)"
  record_mode="$(lane_task_field "$task_json_path" record_mode)"
  next_action="$(lane_task_field "$task_json_path" next_action)"

  unit_rows+=("$(printf '%-32s %-14s %-8s %s' \
    "$unit_id" "$unit_state" "$record_mode" "$next_action")")

  # A terminal unit has released its lane, so its paths are free to reclaim.
  if lane_state_is_terminal "$unit_state"; then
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

report_and_exit() {
  local unit_row
  local overlap_report

  printf '%-32s %-14s %-8s %s\n' unit state mode next
  for unit_row in ${unit_rows+"${unit_rows[@]}"}; do
    printf '%s\n' "$unit_row"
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

parse_arguments "$@"
scan_all_unit_roots
report_and_exit
