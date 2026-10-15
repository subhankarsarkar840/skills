#!/usr/bin/env bash
set -euo pipefail

# Check that one unit's records describe its real state, and that no live unit
# is stuck in RUNNING after its jobs have ended.
#
# The six checks, each printed as "CHECK<n> <LEVEL> <unit_id>: <message>":
#
#   1 BLOCKER             PLAN.md differs from approved_plan_hash
#   2 BLOCKS-HARVEST      a run executed code that differs from its reference
#                         implementation, or had uncommitted source changes
#   3 BLOCKS-NEW-HARVEST  RESULTS.md and task.json.harvest disagree
#   4 BLOCKER             every job in runs has ended, but state is still RUNNING
#   5 BLOCKS-RUN-READY    REVIEWERS_GUIDE.md is missing or names other commits;
#     WARNING             a linked line range has moved since implementation_commit
#   6 WARNING             the thread file lacks this unit's row, names a unit that
#                         does not exist, or holds a stale graph block
#
# Each message says which correction applies. The agent makes a correction that
# has evidence behind it and reports the others (routing.md, route 0). This
# script itself never writes anything.
#
# A schema version 2 record prints only "LEGACY <unit_id>".
#
# Usage:
#   check_unit.sh [TASK_JSON] [--live-sweep UNIT_ROOT ...] [--profile PROFILE_JSON ...]
#
#   TASK_JSON      run all six checks on this unit
#   --live-sweep   run check 4 on every live unit under these unit roots
#   --profile      the profiles that give each track's thread_root (default: the
#                  profiles of this skill)
#
# Tools: bash, jq, git and qstat only, so it is safe on a login node.
# Exit status: 0 no blocker, 1 at least one blocker, 2 the script itself failed.

readonly WORKFLOW_PROGRAM_NAME="check-unit"
readonly SCRIPT_DIRECTORY="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
readonly GRAPH_START_PREFIX="<!-- graph:start"
readonly GRAPH_END_LINE="<!-- graph:end -->"
readonly LINKED_STATES="IN_PROGRESS RUN_READY RUNNING HARVESTING NEEDS_DECISION"

# shellcheck source=lib/workflow_common.sh
source "$SCRIPT_DIRECTORY/lib/workflow_common.sh"
# shellcheck source=lib/lane_common.sh
source "$SCRIPT_DIRECTORY/lib/lane_common.sh"
# shellcheck source=lib/unit_common.sh
source "$SCRIPT_DIRECTORY/lib/unit_common.sh"

usage() {
  printf '%s\n' \
    "Usage: check_unit.sh [TASK_JSON] [--live-sweep UNIT_ROOT ...] [--profile PROFILE_JSON ...]" \
    "" \
    "Prints one line per finding: CHECK<n> <LEVEL> <unit_id>: <message>." \
    "Exit 0 no blocker, 1 at least one blocker, 2 the script failed."
}

parse_arguments() {
  local argument_mode="unit"
  local resolved_path

  task_json_path=""
  sweep_roots=()
  profile_paths=()
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --live-sweep)
        argument_mode="sweep"
        ;;
      --profile)
        argument_mode="profile"
        ;;
      --help)
        usage
        exit 0
        ;;
      *)
        resolved_path="$(realpath -e "$1" 2>/dev/null || true)"
        [[ -n "$resolved_path" ]] || workflow_fail "path does not exist: $1"
        if [[ "$argument_mode" == "sweep" ]]; then
          sweep_roots+=("$resolved_path")
        elif [[ "$argument_mode" == "profile" ]]; then
          profile_paths+=("$resolved_path")
        else
          [[ -z "$task_json_path" ]] || workflow_fail "only one task record may be named"
          task_json_path="$resolved_path"
        fi
        ;;
    esac
    shift
  done

  if [[ -z "$task_json_path" && ${#sweep_roots[@]} -eq 0 ]]; then
    usage >&2
    exit 2
  fi
  if [[ ${#profile_paths[@]} -eq 0 ]]; then
    for resolved_path in "$SCRIPT_DIRECTORY"/../references/profiles/*.json; do
      profile_paths+=("$(realpath -e "$resolved_path")")
    done
  fi
}

blocker_count=0

# Prints one finding. Every level except WARNING counts as a blocker.
report_finding() {
  local check_number="$1"
  local level="$2"
  local message="$3"

  printf 'CHECK%s %s %s: %s\n' "$check_number" "$level" "$unit_id" "$message"
  if [[ "$level" != "WARNING" ]]; then
    blocker_count=$((blocker_count + 1))
  fi
}

# Prints the full SHA of a commit-ish, or nothing when it does not resolve.
full_commit() {
  local commit_name="$1"

  [[ -n "$commit_name" ]] || return 0
  git -C "$repository_root" rev-parse --verify --quiet "${commit_name}^{commit}" 2>/dev/null || true
}

# Converts "dd-mm-yyyy hh:mm:ss" to seconds since the epoch, in local time.
markdown_time_to_epoch() {
  local markdown_time="$1"
  local day="${markdown_time:0:2}"
  local month="${markdown_time:3:2}"
  local year="${markdown_time:6:4}"
  local clock="${markdown_time:11:8}"

  date -d "$year-$month-$day $clock" +%s
}

# --- check 1 ------------------------------------------------------------------

check_plan_digest() {
  local approved_hash
  local plan_path
  local current_hash
  local newest_heading
  local amendment_time
  local hash_time
  local amendment_epoch
  local hash_epoch

  approved_hash="$(lane_task_field "$task_json_path" approved_plan_hash)"
  [[ -n "$approved_hash" ]] || return 0
  plan_path="$repository_root/$(jq -r '.paths.plan // ""' "$task_json_path")"
  if [[ ! -f "$plan_path" ]]; then
    report_finding 1 BLOCKER "PLAN.md is missing: $plan_path"
    return 0
  fi
  current_hash="$(workflow_contract_digest "$plan_path")"
  [[ "$current_hash" != "$approved_hash" ]] || return 0

  newest_heading="$(grep -E '^### Plan amendment [0-9]+ — [0-9]{2}-[0-9]{2}-[0-9]{4} [0-9]{2}:[0-9]{2}:[0-9]{2}' \
    "$plan_path" | tail -n 1 || true)"
  hash_time="$(lane_task_field "$task_json_path" approved_plan_hash_at)"
  if [[ -z "$newest_heading" || -z "$hash_time" ]]; then
    report_finding 1 BLOCKER "PLAN.md differs from approved_plan_hash and no dated plan amendment explains it: report the edit to the researcher"
    return 0
  fi

  amendment_time="${newest_heading##* — }"
  amendment_epoch="$(markdown_time_to_epoch "$amendment_time")"
  hash_epoch="$(date -d "$hash_time" +%s)"
  if [[ "$amendment_epoch" -gt "$hash_epoch" ]] && plan_amendment_has_ruling "$plan_path" "$newest_heading"; then
    report_finding 1 BLOCKER "PLAN.md differs from approved_plan_hash; '${newest_heading#\#\#\# }' is dated after approved_plan_hash_at and carries a ruling: rehash with contract_digest.sh and log it"
    return 0
  fi
  report_finding 1 BLOCKER "PLAN.md differs from approved_plan_hash and the newest plan amendment is not a ruled entry dated after approved_plan_hash_at: report the edit to the researcher"
}

# Succeeds when the plan amendment under the given heading records a ruling.
plan_amendment_has_ruling() {
  local plan_path="$1"
  local heading="$2"

  awk -v heading="$heading" '
    $0 == heading { inside = 1; next }
    inside && /^##/ { inside = 0 }
    inside && /Ruling/ && /"/ { found = 1 }
    END { exit found ? 0 : 1 }
  ' "$plan_path"
}

# --- check 2 ------------------------------------------------------------------

# Prints "<commit>\t<yes|no>" for one cell folder: the commit the run executed,
# and whether it had uncommitted source changes. Prints nothing without evidence.
run_commit_and_dirty_flag() {
  local cell_folder="$1"
  local header_json
  local run_commit
  local uncommitted_changes

  if [[ -f "$cell_folder/metrics.jsonl" ]]; then
    header_json="$(head -n 1 "$cell_folder/metrics.jsonl")"
    run_commit="$(jq -r 'select(.record == "header") | .environment.git_commit // ""' <<<"$header_json" 2>/dev/null || true)"
    uncommitted_changes="$(jq -r 'select(.record == "header") | .environment.source_files_uncommitted_changes // ""' <<<"$header_json" 2>/dev/null || true)"
    if [[ -n "$run_commit" ]]; then
      if [[ -n "$uncommitted_changes" ]]; then
        printf '%s\tyes\n' "$run_commit"
      else
        printf '%s\tno\n' "$run_commit"
      fi
      return 0
    fi
  fi

  [[ -f "$cell_folder/submission_provenance.txt" ]] || return 0
  run_commit="$(grep -m 1 '^commit=' "$cell_folder/submission_provenance.txt" | cut -d= -f2 || true)"
  [[ -n "$run_commit" ]] || return 0
  if [[ -s "$cell_folder/executed_working_tree.diff" ]]; then
    printf '%s\tyes\n' "$run_commit"
  else
    printf '%s\tno\n' "$run_commit"
  fi
}

# Prints the literal pathspecs of the unit's code: owned_paths without the
# unit's own records (task.json and every .md file), so that a commit that only
# records an event never counts as a code change.
owned_code_pathspecs() {
  local unit_relative_folder
  local owned_path

  unit_relative_folder="${task_json_path#"$repository_root"/}"
  unit_relative_folder="$(dirname "$unit_relative_folder")"
  while IFS= read -r owned_path; do
    [[ -n "$owned_path" ]] || continue
    if [[ "$owned_path" == *.md || "$owned_path" == "$unit_relative_folder/task.json" ]]; then
      continue
    fi
    workflow_literal_pathspec "$owned_path"
  done < <(lane_owned_paths "$task_json_path")
}

# Each run is compared with its own reference implementation: the
# implementation_commit of its runs entry, which records the implementation in
# force when the cell was submitted, or else the unit's implementation_commit.
# The comparison covers only the code files of owned_paths.
check_run_commits() {
  local unit_implementation_commit
  local code_pathspecs=()
  local pathspec
  local cell_id
  local job_id
  local log_folder
  local run_reference
  local reference_commit
  local evidence
  local run_commit
  local dirty_flag

  unit_implementation_commit="$(lane_task_field "$task_json_path" implementation_commit)"
  while IFS= read -r pathspec; do
    code_pathspecs+=("$pathspec")
  done < <(owned_code_pathspecs)

  while IFS=$'\t' read -r cell_id job_id log_folder run_reference; do
    [[ -n "$cell_id" ]] || continue
    evidence="$(run_commit_and_dirty_flag "$repository_root/$log_folder")"
    [[ -n "$evidence" ]] || continue
    run_commit="$(full_commit "$(cut -f1 <<<"$evidence")")"
    dirty_flag="$(cut -f2 <<<"$evidence")"
    reference_commit="$(full_commit "${run_reference:-$unit_implementation_commit}")"

    # A unit that declares no code files has no code to compare.
    if [[ ${#code_pathspecs[@]} -eq 0 ]]; then
      :
    elif [[ -z "$run_commit" || -z "$reference_commit" ]]; then
      report_finding 2 BLOCKS-HARVEST "run $cell_id ($job_id): its executed commit or its reference implementation_commit does not resolve to a commit: report it to the researcher"
    elif ! git -C "$repository_root" diff --quiet "$reference_commit" "$run_commit" -- ${code_pathspecs+"${code_pathspecs[@]}"}; then
      report_finding 2 BLOCKS-HARVEST "run $cell_id ($job_id) executed code at ${run_commit:0:7} that differs from its reference implementation ${reference_commit:0:7}: record the run's implementation_commit only if verification evidence exists at that commit"
    fi
    if [[ "$dirty_flag" == "yes" ]]; then
      report_finding 2 BLOCKS-HARVEST "run $cell_id ($job_id) had uncommitted source changes at start: report it to the researcher"
    fi
  done < <(jq -r '(.runs // [])[] | [.cell_id, .job_id, .log_folder, (.implementation_commit // "")] | @tsv' "$task_json_path")
}

# --- check 3 ------------------------------------------------------------------

check_harvest_record() {
  local results_relative
  local results_path
  local harvest_status
  local harvested_cells
  local run_cells

  results_relative="$(jq -r '.paths.results // ""' "$task_json_path")"
  [[ -n "$results_relative" ]] || return 0
  results_path="$repository_root/$results_relative"
  harvest_status="$(jq -r '.harvest.status // "NOT_STARTED"' "$task_json_path")"

  if [[ -f "$results_path" && "$harvest_status" == "NOT_STARTED" ]]; then
    report_finding 3 BLOCKS-NEW-HARVEST "RESULTS.md exists but harvest.status is NOT_STARTED: complete the existing file, then update the status"
    return 0
  fi
  if [[ ! -f "$results_path" && ( "$harvest_status" == "PARTIAL" || "$harvest_status" == "PROVISIONAL_WRITTEN" ) ]]; then
    report_finding 3 BLOCKS-NEW-HARVEST "harvest.status is $harvest_status but RESULTS.md is missing: harvest again"
    return 0
  fi
  [[ "$harvest_status" == "PROVISIONAL_WRITTEN" ]] || return 0

  harvested_cells="$(jq -r '(.harvest.cells_harvested // [])[]' "$task_json_path" | sort -u | tr '\n' ' ')"
  run_cells="$(jq -r '(.runs // [])[].cell_id' "$task_json_path" | sort -u | tr '\n' ' ')"
  if [[ "$harvested_cells" != "$run_cells" ]]; then
    report_finding 3 BLOCKS-NEW-HARVEST "harvested cells [${harvested_cells% }] differ from runs [${run_cells% }]: complete the existing file, then update the status"
  fi
}

# --- check 4 ------------------------------------------------------------------

check_runs_ended() {
  if unit_is_stale "$task_json_path"; then
    report_finding 4 BLOCKER "every job in runs has ended, but state is still RUNNING: start the harvest"
  fi
}

# --- check 5 ------------------------------------------------------------------

state_needs_reviewer_guide() {
  local unit_state="$1"
  local linked_state

  for linked_state in $LINKED_STATES; do
    if [[ "$unit_state" == "$linked_state" ]]; then
      return 0
    fi
  done
  return 1
}

check_reviewer_guide() {
  local unit_state
  local implementation_commit
  local base_commit
  local guide_path
  local header_line
  local guide_base
  local guide_implementation

  unit_state="$(lane_task_field "$task_json_path" state)"
  implementation_commit="$(lane_task_field "$task_json_path" implementation_commit)"
  state_needs_reviewer_guide "$unit_state" || return 0
  [[ -n "$implementation_commit" ]] || return 0
  base_commit="$(lane_task_field "$task_json_path" implementation_base_commit)"

  guide_path="$repository_root/$(jq -r '.paths.reviewer_guide // ""' "$task_json_path")"
  if [[ ! -f "$guide_path" ]]; then
    report_finding 5 BLOCKS-RUN-READY "REVIEWERS_GUIDE.md is missing: write the guide"
    return 0
  fi

  header_line="$(grep -m 1 -F '**Base:**' "$guide_path" || true)"
  guide_base="$(sed -n 's/.*\*\*Base:\*\* `\([0-9a-f]*\)`.*/\1/p' <<<"$header_line")"
  guide_implementation="$(sed -n 's/.*\*\*Implementation:\*\* `\([0-9a-f]*\)`.*/\1/p' <<<"$header_line")"
  if [[ -z "$(full_commit "$guide_base")" || "$(full_commit "$guide_base")" != "$(full_commit "$base_commit")" ||
        "$(full_commit "$guide_implementation")" != "$(full_commit "$implementation_commit")" ]]; then
    report_finding 5 BLOCKS-RUN-READY "REVIEWERS_GUIDE.md header names base '${guide_base}' and implementation '${guide_implementation}', task.json names '${base_commit}' and '${implementation_commit}': rewrite the guide"
    return 0
  fi
  check_linked_ranges "$guide_path" "$implementation_commit"
}

# Warns for each "(path#Lc-Le)" link whose lines in the working tree differ from
# the same lines at implementation_commit.
check_linked_ranges() {
  local guide_path="$1"
  local implementation_commit="$2"
  local guide_directory
  local link_target
  local linked_file
  local line_fragment
  local first_line
  local last_line
  local absolute_file
  local relative_file

  guide_directory="$(dirname "$guide_path")"
  while IFS= read -r link_target; do
    linked_file="${link_target%%#*}"
    line_fragment="${link_target#*#L}"
    first_line="${line_fragment%%-*}"
    last_line="${line_fragment##*-L}"
    if [[ "$line_fragment" != *-L* ]]; then
      last_line="$first_line"
    fi
    absolute_file="$(realpath -m "$guide_directory/$linked_file")"
    relative_file="${absolute_file#"$repository_root"/}"
    if [[ ! -f "$absolute_file" ]]; then
      report_finding 5 WARNING "linked file is missing from the working tree: $relative_file"
      continue
    fi
    if [[ "$(sed -n "${first_line},${last_line}p" "$absolute_file")" != \
          "$(git -C "$repository_root" show "$implementation_commit:$relative_file" 2>/dev/null | sed -n "${first_line},${last_line}p")" ]]; then
      report_finding 5 WARNING "linked range $relative_file:L$first_line-L$last_line differs from implementation_commit: rewrite the link"
    fi
  done < <(grep -oE '\]\([^)#[:space:]]+#L[0-9]+(-L[0-9]+)?\)' "$guide_path" | sed 's/^](//; s/)$//' | sort -u)
}

# --- check 6 ------------------------------------------------------------------

check_thread_file() {
  local thread_id
  local track_json
  local thread_root
  local unit_root
  local thread_file
  local row_unit
  local current_block
  local fresh_block

  thread_id="$(lane_task_field "$task_json_path" thread_id)"
  [[ -n "$thread_id" ]] || return 0
  track_json="$(unit_track_from_profiles "$task_json_path" "${profile_paths[@]}")"
  [[ -n "$track_json" ]] || return 0
  thread_root="$(jq -r '.thread_root // ""' <<<"$track_json")"
  [[ -n "$thread_root" ]] || return 0
  unit_root="$(jq -r '.unit_root' <<<"$track_json")"
  thread_file="$thread_root/$thread_id.md"

  if [[ ! -f "$thread_file" ]]; then
    report_finding 6 WARNING "thread file is missing: $thread_file"
    return 0
  fi
  if ! grep -q -F -- "| \`$unit_id\` |" "$thread_file"; then
    report_finding 6 WARNING "the thread file has no row for this unit: add the row"
  fi
  while IFS= read -r row_unit; do
    if [[ ! -d "$unit_root/$row_unit" ]]; then
      report_finding 6 WARNING "the thread file names a unit that does not exist: $row_unit"
    fi
  done < <(grep -oE '^\| `[^`]+` \|' "$thread_file" | sed 's/^| `//; s/` |$//' | sort -u)

  current_block="$(awk -v start="$GRAPH_START_PREFIX" -v end="$GRAPH_END_LINE" '
    index($0, start) == 1 { inside = 1; next }
    $0 == end { inside = 0 }
    inside { print }
  ' "$thread_file")"
  fresh_block="$(printf '```text\n'; "$SCRIPT_DIRECTORY/units.sh" "$unit_root" --tree --thread "$thread_id"; printf '```\n')"
  if [[ "$current_block" != "$fresh_block" ]]; then
    report_finding 6 WARNING "the graph block differs from a fresh units.sh --tree: regenerate it with --write-thread"
  fi
}

# --- the named unit and the sweep ----------------------------------------------

check_named_unit() {
  local schema_version

  repository_root="$(unit_repository_root "$task_json_path")"
  [[ -n "$repository_root" ]] || workflow_fail "task record is not inside a Git worktree: $task_json_path"
  unit_id="$(lane_task_field "$task_json_path" unit_id)"
  schema_version="$(lane_task_field "$task_json_path" schema_version)"
  if [[ "$schema_version" != "3" ]]; then
    printf 'LEGACY %s\n' "$unit_id"
    return 0
  fi

  check_plan_digest
  check_run_commits
  check_harvest_record
  check_runs_ended
  check_reviewer_guide
  check_thread_file
}

# Runs check 4 on every live version 3 unit under the sweep roots, except the
# named unit, which check_named_unit has already covered.
sweep_live_units() {
  local sweep_root
  local swept_task_path

  for sweep_root in ${sweep_roots+"${sweep_roots[@]}"}; do
    for swept_task_path in "$sweep_root"/*/task.json; do
      [[ -f "$swept_task_path" ]] || continue
      [[ "$swept_task_path" != "$task_json_path" ]] || continue
      unit_id="$(lane_task_field "$swept_task_path" unit_id)"
      if unit_is_stale "$swept_task_path"; then
        report_finding 4 BLOCKER "every job in runs has ended, but state is still RUNNING: start the harvest"
      fi
    done
  done
}

parse_arguments "$@"
if [[ -n "$task_json_path" ]]; then
  check_named_unit
fi
sweep_live_units
if [[ "$blocker_count" -gt 0 ]]; then
  exit 1
fi
exit 0
