#!/usr/bin/env bash
set -euo pipefail

# Replace one unit's block inside a track's RESULTS_CONSOLIDATED.md, atomically.
#
# The consolidated file is a router that many units append to over months, so the
# marker surgery has to be exactly right on the tenth run, not just the first.
# Doing it here rather than in a skill's prose means the tests exercise the real
# algorithm instead of re-implementing it.
#
# Usage:
#   update_consolidated_results.sh CONSOLIDATED_PATH PHASE_ID UNIT_ID BLOCK_FILE
#
# The block file holds the replacement body only. This script owns both markers.

readonly WORKFLOW_PROGRAM_NAME="update-consolidated-results"
readonly SCRIPT_DIRECTORY="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"

# shellcheck source=lib/workflow_common.sh
source "$SCRIPT_DIRECTORY/lib/workflow_common.sh"

usage() {
  printf '%s\n' \
    "Usage: update_consolidated_results.sh CONSOLIDATED_PATH PHASE_ID UNIT_ID BLOCK_FILE" \
    "" \
    "Replaces everything between <!-- unit:UNIT_ID:start --> and its :end marker." \
    "Creates the phase section when <!-- phase:PHASE_ID --> is absent." \
    "Writes nothing and exits non-zero on any marker anomaly."
}

parse_arguments() {
  [[ $# -eq 4 ]] || {
    usage >&2
    exit 2
  }

  consolidated_path="$1"
  phase_id="$2"
  unit_id="$3"
  block_file="$4"

  [[ "$phase_id" =~ ^[A-Za-z0-9._-]+$ ]] ||
    workflow_fail "phase ID may use only letters, numbers, dot, underscore, and hyphen"
  [[ "$unit_id" =~ ^[A-Za-z0-9._-]+$ ]] ||
    workflow_fail "unit ID may use only letters, numbers, dot, underscore, and hyphen"
  workflow_require_canonical_existing_path "$consolidated_path" "consolidated results file"
  workflow_require_canonical_existing_path "$block_file" "block file"
  [[ -f "$consolidated_path" ]] ||
    workflow_fail "consolidated results path is not a regular file"
  [[ -f "$block_file" ]] || workflow_fail "block file is not a regular file"

  phase_marker="<!-- phase:$phase_id -->"
  unit_start_marker="<!-- unit:$unit_id:start -->"
  unit_end_marker="<!-- unit:$unit_id:end -->"
}

count_exact_lines() {
  local wanted_line="$1"

  grep -c -x -F -- "$wanted_line" "$consolidated_path" || true
}

# Every anomaly below means a human edited the file by hand and left it in a shape
# where "replace the block" has more than one answer. Guessing a boundary here
# would silently eat the next unit's entry, so refuse instead.
require_balanced_markers() {
  local phase_marker_count
  local start_marker_count
  local end_marker_count

  phase_marker_count="$(count_exact_lines "$phase_marker")"
  start_marker_count="$(count_exact_lines "$unit_start_marker")"
  end_marker_count="$(count_exact_lines "$unit_end_marker")"

  [[ "$phase_marker_count" -le 1 ]] ||
    workflow_fail "phase marker appears $phase_marker_count times: $phase_id"
  [[ "$start_marker_count" -le 1 ]] ||
    workflow_fail "unit start marker appears $start_marker_count times: $unit_id"
  [[ "$end_marker_count" -le 1 ]] ||
    workflow_fail "unit end marker appears $end_marker_count times: $unit_id"
  [[ "$start_marker_count" -eq "$end_marker_count" ]] ||
    workflow_fail "unit markers are unbalanced: $unit_id"

  unit_block_exists="false"
  if [[ "$start_marker_count" -eq 1 ]]; then
    unit_block_exists="true"
    require_start_precedes_end
  fi
  phase_section_exists="false"
  if [[ "$phase_marker_count" -eq 1 ]]; then
    phase_section_exists="true"
  fi
}

require_start_precedes_end() {
  local start_line_number
  local end_line_number

  start_line_number="$(grep -n -x -F -- "$unit_start_marker" "$consolidated_path" | cut -d: -f1)"
  end_line_number="$(grep -n -x -F -- "$unit_end_marker" "$consolidated_path" | cut -d: -f1)"
  [[ "$start_line_number" -lt "$end_line_number" ]] ||
    workflow_fail "unit end marker precedes its start marker: $unit_id"
}

# The block already exists: copy the file through, swapping the lines strictly
# between the two markers for the new body. The markers themselves survive.
replace_existing_block() {
  local destination="$1"

  awk \
    -v start_marker="$unit_start_marker" \
    -v end_marker="$unit_end_marker" \
    -v block_file="$block_file" '
    $0 == start_marker {
      print
      while ((getline block_line < block_file) > 0) {
        print block_line
      }
      close(block_file)
      inside_block = 1
      next
    }
    $0 == end_marker {
      inside_block = 0
      print
      next
    }
    !inside_block { print }
  ' "$consolidated_path" > "$destination"
}

# The phase section exists but this unit does not: append the new block at the end
# of that section, which is the line before the next phase marker or end of file.
append_block_to_existing_phase() {
  local destination="$1"

  awk \
    -v phase_marker="$phase_marker" \
    -v start_marker="$unit_start_marker" \
    -v end_marker="$unit_end_marker" \
    -v block_file="$block_file" '
    function emit_block() {
      print ""
      print start_marker
      while ((getline block_line < block_file) > 0) {
        print block_line
      }
      close(block_file)
      print end_marker
      block_written = 1
    }
    $0 == phase_marker {
      inside_phase = 1
      print
      next
    }
    inside_phase && /^<!-- phase:/ {
      emit_block()
      inside_phase = 0
      print
      next
    }
    { print }
    END {
      if (!block_written) {
        emit_block()
      }
    }
  ' "$consolidated_path" > "$destination"
}

# Neither the phase nor the unit exists: start a new section at the end of the
# file. No title is invented, because nothing in task.json holds one; lookup is by
# marker, so the heading may be renamed afterwards without breaking anything.
append_new_phase_section() {
  local destination="$1"

  cp "$consolidated_path" "$destination"
  {
    printf '\n%s\n' "$phase_marker"
    printf '## Phase %s\n\n' "$phase_id"
    printf '%s\n' "$unit_start_marker"
    cat "$block_file"
    printf '%s\n' "$unit_end_marker"
  } >> "$destination"
}

write_updated_file() {
  local candidate_file

  # Same directory, so the rename that publishes it stays atomic.
  candidate_file="$(mktemp "${consolidated_path}.tmp.XXXXXX")"
  if [[ "$unit_block_exists" == "true" ]]; then
    replace_existing_block "$candidate_file"
  elif [[ "$phase_section_exists" == "true" ]]; then
    append_block_to_existing_phase "$candidate_file"
  else
    append_new_phase_section "$candidate_file"
  fi
  workflow_atomic_replace_from_file "$consolidated_path" "$candidate_file"
  rm -f "$candidate_file"
}

parse_arguments "$@"
require_balanced_markers
write_updated_file

printf 'Updated %s: phase %s, unit %s\n' "$consolidated_path" "$phase_id" "$unit_id"
