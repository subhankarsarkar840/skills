#!/usr/bin/env bash
set -euo pipefail

# Exercise unit-lane attribution: check_lane.sh, units.sh, the commit-msg hook,
# and reviewers_guide_diff.sh --task-json.
#
# Every case builds a real Git repository in /tmp with two units committing in
# turn, because interleaving is the whole point and a fixture that commits one
# unit at a time would pass no matter what the code did.

readonly TEST_DIRECTORY="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly PACKAGE_ROOT="$(cd "$TEST_DIRECTORY/.." && pwd)"
readonly SKILL_ROOT="$PACKAGE_ROOT"
readonly CHECK_LANE="$SKILL_ROOT/scripts/check_lane.sh"
readonly UNITS="$SKILL_ROOT/scripts/units.sh"
readonly REVIEWERS_GUIDE_DIFF="$SKILL_ROOT/scripts/reviewers_guide_diff.sh"
readonly COMMIT_MSG_HOOK="$SKILL_ROOT/assets/git-hooks/commit-msg"

test_root="$(realpath -e "$(mktemp -d /tmp/research-workflow-lane.XXXXXX)")"
trap 'rm -rf "$test_root"' EXIT

passed_case_count=0

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

pass() {
  passed_case_count=$((passed_case_count + 1))
  printf 'ok  %s\n' "$1"
}

# A repository with one committed file, so every later commit has a parent.
make_repository() {
  local repository_root="$1"

  mkdir -p "$repository_root"
  git -C "$repository_root" init --quiet --initial-branch=main
  git -C "$repository_root" config user.email "test@example.invalid"
  git -C "$repository_root" config user.name "Lane Test"
  printf 'seed\n' > "$repository_root/README.md"
  git -C "$repository_root" add README.md
  git -C "$repository_root" commit --quiet -m "seed"
}

# Commits one file's new content, tagging the commit for a unit unless the unit
# name is the literal string "untagged".
commit_file_for_unit() {
  local repository_root="$1"
  local relative_path="$2"
  local file_content="$3"
  local unit_id="$4"
  local commit_message="touch $relative_path"

  mkdir -p "$(dirname "$repository_root/$relative_path")"
  printf '%s\n' "$file_content" > "$repository_root/$relative_path"
  git -C "$repository_root" add "$relative_path"
  if [[ "$unit_id" != "untagged" ]]; then
    commit_message="$commit_message"$'\n\n'"Unit: $unit_id"
  fi
  git -C "$repository_root" commit --quiet -m "$commit_message"
}

write_task_record() {
  local task_json_path="$1"
  local unit_id="$2"
  local unit_state="$3"
  local base_commit="$4"
  local implementation_commit="$5"
  shift 5

  mkdir -p "$(dirname "$task_json_path")"
  jq -n \
    --arg unit_id "$unit_id" \
    --arg state "$unit_state" \
    --arg base "$base_commit" \
    --arg implementation "$implementation_commit" \
    --args '
    {
      unit_id: $unit_id,
      state: $state,
      record_mode: "compact",
      next_action: "continue",
      implementation_base_commit: (if $base == "" then null else $base end),
      implementation_commit: (if $implementation == "" then null else $implementation end),
      owned_paths: $ARGS.positional
    }' "$@" > "$task_json_path"
}

# --- check_lane.sh ----------------------------------------------------------

test_a_clean_lane_passes() {
  local repository_root="$test_root/clean/repo"
  local base_commit

  make_repository "$repository_root"
  base_commit="$(git -C "$repository_root" rev-parse HEAD)"
  commit_file_for_unit "$repository_root" "src/a.py" "a" "unit-a"
  commit_file_for_unit "$repository_root" "src/b.py" "b" "unit-b"

  write_task_record "$repository_root/units/unit-a/task.json" \
    unit-a IN_PROGRESS "$base_commit" "" "src/a.py"

  "$CHECK_LANE" "$repository_root/units/unit-a/task.json" >/dev/null ||
    fail "a clean lane should pass while another unit commits alongside it"
  pass "clean lane passes with an interleaved foreign commit"
}

test_a_leak_outside_the_lane_is_reported() {
  local repository_root="$test_root/leak/repo"
  local base_commit
  local lane_report

  make_repository "$repository_root"
  base_commit="$(git -C "$repository_root" rev-parse HEAD)"
  commit_file_for_unit "$repository_root" "src/a.py" "a" "unit-a"
  commit_file_for_unit "$repository_root" "src/shared.py" "leaked" "unit-a"

  write_task_record "$repository_root/units/unit-a/task.json" \
    unit-a IN_PROGRESS "$base_commit" "" "src/a.py"

  lane_report="$("$CHECK_LANE" "$repository_root/units/unit-a/task.json" 2>&1)" &&
    fail "a commit outside the declared lane must fail the check"
  grep -q "LEAK" <<<"$lane_report" || fail "the report should name the LEAK class"
  grep -q "src/shared.py" <<<"$lane_report" || fail "the report should name the leaked path"
  pass "own commit outside the lane is reported as a LEAK"
}

test_a_foreign_commit_in_the_lane_is_reported() {
  local repository_root="$test_root/intrusion/repo"
  local base_commit
  local implementation_commit
  local lane_report

  make_repository "$repository_root"
  base_commit="$(git -C "$repository_root" rev-parse HEAD)"
  commit_file_for_unit "$repository_root" "src/trainer.py" "a" "unit-a"
  implementation_commit="$(git -C "$repository_root" rev-parse HEAD)"
  # unit-b edits unit-a's frozen file after unit-a froze: the stranded-submission case.
  commit_file_for_unit "$repository_root" "src/trainer.py" "b edited it" "unit-b"

  write_task_record "$repository_root/units/unit-a/task.json" \
    unit-a RUN_READY "$base_commit" "$implementation_commit" "src/trainer.py"

  lane_report="$("$CHECK_LANE" "$repository_root/units/unit-a/task.json" 2>&1)" &&
    fail "a foreign commit inside the lane must fail the check"
  grep -q "INTRUSION" <<<"$lane_report" || fail "the report should name the INTRUSION class"
  grep -q "unit-b" <<<"$lane_report" ||
    fail "the report must name the unit responsible, which is the whole point"
  pass "foreign commit inside the lane is reported, naming the culprit"
}

test_an_untagged_commit_in_the_lane_is_reported() {
  local repository_root="$test_root/untagged/repo"
  local base_commit
  local lane_report

  make_repository "$repository_root"
  base_commit="$(git -C "$repository_root" rev-parse HEAD)"
  commit_file_for_unit "$repository_root" "src/a.py" "a" "unit-a"
  commit_file_for_unit "$repository_root" "src/a.py" "someone else" "untagged"

  write_task_record "$repository_root/units/unit-a/task.json" \
    unit-a IN_PROGRESS "$base_commit" "" "src/a.py"

  lane_report="$("$CHECK_LANE" "$repository_root/units/unit-a/task.json" 2>&1)" &&
    fail "an untagged commit inside the lane must fail the check"
  grep -q "UNATTRIBUTED" <<<"$lane_report" ||
    fail "an unattributable commit needs its own class, not a blame on another unit"
  grep -q "INTRUSION" <<<"$lane_report" &&
    fail "an untagged commit must not be reported as another unit's intrusion"
  pass "untagged commit inside the lane is reported as UNATTRIBUTED"
}

test_an_owned_but_untouched_path_is_a_note_not_a_failure() {
  local repository_root="$test_root/untouched/repo"
  local base_commit
  local lane_report

  make_repository "$repository_root"
  base_commit="$(git -C "$repository_root" rev-parse HEAD)"
  commit_file_for_unit "$repository_root" "src/a.py" "a" "unit-a"

  write_task_record "$repository_root/units/unit-a/task.json" \
    unit-a IN_PROGRESS "$base_commit" "" "src/a.py" "src/planned_but_unused.py"

  lane_report="$("$CHECK_LANE" "$repository_root/units/unit-a/task.json")" ||
    fail "an owned but untouched path must not fail the check"
  grep -q "src/planned_but_unused.py" <<<"$lane_report" ||
    fail "an owned but untouched path should still be reported as a note"
  pass "owned but untouched path is a note, not a failure"
}

# --- merge commits ----------------------------------------------------------

# Builds an "evil merge": a merge commit carrying content present in neither
# parent, which is what a conflict resolution looks like to Git. The ordinary
# diff of a merge shows nothing, so a merge is the one commit shape that can
# change a file without any single-parent diff reporting it.
commit_evil_merge_for_unit() {
  local repository_root="$1"
  local relative_path="$2"
  local file_content="$3"
  local unit_id="$4"

  git -C "$repository_root" checkout --quiet -b side-branch
  commit_file_for_unit "$repository_root" "src/side.py" "side work" "unit-side"
  git -C "$repository_root" checkout --quiet main
  git -C "$repository_root" merge --quiet --no-ff --no-commit side-branch >/dev/null 2>&1 || true

  mkdir -p "$(dirname "$repository_root/$relative_path")"
  printf '%s\n' "$file_content" > "$repository_root/$relative_path"
  git -C "$repository_root" add "$relative_path"
  git -C "$repository_root" commit --quiet -m "merge side-branch" -m "Unit: $unit_id"
}

test_an_evil_merge_leaking_outside_the_lane_is_reported() {
  local repository_root="$test_root/merge-leak/repo"
  local base_commit
  local lane_report

  make_repository "$repository_root"
  base_commit="$(git -C "$repository_root" rev-parse HEAD)"
  commit_file_for_unit "$repository_root" "src/a.py" "a" "unit-a"
  commit_evil_merge_for_unit "$repository_root" "src/smuggled.py" "not in either parent" "unit-a"

  write_task_record "$repository_root/units/unit-a/task.json" \
    unit-a IN_PROGRESS "$base_commit" "" "src/a.py"

  lane_report="$("$CHECK_LANE" "$repository_root/units/unit-a/task.json" 2>&1)" &&
    fail "a merge carrying content outside the lane must not pass unseen"
  grep -q "src/smuggled.py" <<<"$lane_report" ||
    fail "the merge's own content must be attributed to the merge commit"
  pass "evil merge leaking outside the lane is reported"
}

test_an_evil_merge_entering_another_lane_is_reported() {
  local repository_root="$test_root/merge-intrusion/repo"
  local base_commit
  local lane_report

  make_repository "$repository_root"
  base_commit="$(git -C "$repository_root" rev-parse HEAD)"
  commit_file_for_unit "$repository_root" "src/trainer.py" "a" "unit-a"
  # unit-b's merge quietly rewrites a file that belongs to unit-a.
  commit_evil_merge_for_unit "$repository_root" "src/trainer.py" "b rewrote it" "unit-b"

  write_task_record "$repository_root/units/unit-a/task.json" \
    unit-a IN_PROGRESS "$base_commit" "" "src/trainer.py"

  lane_report="$("$CHECK_LANE" "$repository_root/units/unit-a/task.json" 2>&1)" &&
    fail "a merge editing another unit's lane must be reported"
  grep -q "INTRUSION" <<<"$lane_report" ||
    fail "a foreign merge inside the lane is an INTRUSION like any other commit"
  grep -q "unit-b" <<<"$lane_report" || fail "the report must name the merging unit"
  pass "evil merge entering another lane is reported as an INTRUSION"
}

test_an_ordinary_merge_blames_nobody() {
  local repository_root="$test_root/merge-clean/repo"
  local base_commit

  make_repository "$repository_root"
  base_commit="$(git -C "$repository_root" rev-parse HEAD)"
  commit_file_for_unit "$repository_root" "src/a.py" "a" "unit-a"
  # A merge that resolves nothing carries no content of its own, so the side
  # branch's work stays attributed to the side branch's own commits.
  git -C "$repository_root" checkout --quiet -b side-branch
  commit_file_for_unit "$repository_root" "src/side.py" "side" "unit-side"
  git -C "$repository_root" checkout --quiet main
  git -C "$repository_root" merge --quiet --no-ff -m "merge side-branch" side-branch

  write_task_record "$repository_root/units/unit-a/task.json" \
    unit-a IN_PROGRESS "$base_commit" "" "src/a.py"

  "$CHECK_LANE" "$repository_root/units/unit-a/task.json" >/dev/null ||
    fail "a content-free merge must not be blamed for the work it merged"
  pass "ordinary merge is attributed to the commits that did the work"
}

# --- reviewers_guide_diff.sh --task-json ------------------------------------

test_the_task_json_diff_excludes_foreign_work() {
  local repository_root="$test_root/diff/repo"
  local base_commit
  local implementation_commit
  local diff_output

  make_repository "$repository_root"
  base_commit="$(git -C "$repository_root" rev-parse HEAD)"
  commit_file_for_unit "$repository_root" "src/a.py" "unit a work" "unit-a"
  # unit-b commits *inside* unit-a's frozen range: the polluted-diff case.
  commit_file_for_unit "$repository_root" "src/b.py" "unit b work" "unit-b"
  commit_file_for_unit "$repository_root" "src/a.py" "unit a more work" "unit-a"
  implementation_commit="$(git -C "$repository_root" rev-parse HEAD)"

  write_task_record "$repository_root/units/unit-a/task.json" \
    unit-a RUN_READY "$base_commit" "$implementation_commit" "src/a.py"

  diff_output="$(
    cd "$repository_root"
    "$REVIEWERS_GUIDE_DIFF" --task-json "$repository_root/units/unit-a/task.json"
  )"
  grep -q "src/a.py" <<<"$diff_output" || fail "the unit's own file must appear in its diff"
  grep -q "src/b.py" <<<"$diff_output" &&
    fail "a foreign commit inside the frozen range must not appear in the unit's diff"
  pass "--task-json diff excludes a foreign commit inside the frozen range"
}

test_the_task_json_diff_refuses_an_undeclared_lane() {
  local repository_root="$test_root/nolane/repo"
  local base_commit

  make_repository "$repository_root"
  base_commit="$(git -C "$repository_root" rev-parse HEAD)"
  commit_file_for_unit "$repository_root" "src/a.py" "a" "unit-a"

  write_task_record "$repository_root/units/unit-a/task.json" \
    unit-a IN_PROGRESS "$base_commit" "$(git -C "$repository_root" rev-parse HEAD)"

  (
    cd "$repository_root"
    "$REVIEWERS_GUIDE_DIFF" --task-json "$repository_root/units/unit-a/task.json"
  ) >/dev/null 2>&1 &&
    fail "an empty owned_paths must refuse rather than render an unrestricted diff"
  pass "--task-json refuses when the unit declares no lane"
}

# --- units.sh ---------------------------------------------------------------

test_units_reports_two_live_claimants() {
  local repository_root="$test_root/overlap/repo"
  local units_report

  make_repository "$repository_root"
  write_task_record "$repository_root/units/unit-a/task.json" \
    unit-a RUNNING "" "" "src/trainer.py"
  write_task_record "$repository_root/units/unit-b/task.json" \
    unit-b IN_PROGRESS "" "" "src/trainer.py"

  units_report="$("$UNITS" "$repository_root/units" 2>&1)" &&
    fail "two live units claiming one path must exit non-zero"
  grep -q "OVERLAP" <<<"$units_report" || fail "the report should name the OVERLAP section"
  grep -q "unit-a" <<<"$units_report" || fail "the overlap should name the first claimant"
  grep -q "unit-b" <<<"$units_report" || fail "the overlap should name the second claimant"
  pass "units.sh reports a path claimed by two live units"
}

test_units_releases_the_lane_of_a_terminal_unit() {
  local repository_root="$test_root/released/repo"

  make_repository "$repository_root"
  write_task_record "$repository_root/units/unit-a/task.json" \
    unit-a DONE "" "" "src/trainer.py"
  write_task_record "$repository_root/units/unit-b/task.json" \
    unit-b IN_PROGRESS "" "" "src/trainer.py"

  "$UNITS" "$repository_root/units" >/dev/null ||
    fail "a DONE unit still holding its lane would block every later unit"
  pass "units.sh releases the lane of a terminal unit"
}

# --- commit-msg hook --------------------------------------------------------

# Stages one file and runs the hook against a candidate message, without
# committing: the hook only ever reads the index and the message file.
run_hook_against_staged_file() {
  local repository_root="$1"
  local relative_path="$2"
  local commit_message="$3"
  local message_file="$repository_root/.git/COMMIT_EDITMSG_TEST"

  mkdir -p "$(dirname "$repository_root/$relative_path")"
  printf 'content\n' > "$repository_root/$relative_path"
  git -C "$repository_root" add "$relative_path"
  printf '%s\n' "$commit_message" > "$message_file"
  (
    cd "$repository_root"
    "$COMMIT_MSG_HOOK" "$message_file"
  )
}

test_hook_rejects_a_source_commit_without_a_trailer() {
  local repository_root="$test_root/hook-reject/repo"

  make_repository "$repository_root"
  run_hook_against_staged_file "$repository_root" "src/a.py" "add a trainer" 2>/dev/null &&
    fail "a source commit without a Unit trailer must be rejected"
  pass "hook rejects a source commit with no Unit trailer"
}

test_hook_accepts_a_source_commit_with_a_trailer() {
  local repository_root="$test_root/hook-accept/repo"

  make_repository "$repository_root"
  run_hook_against_staged_file "$repository_root" "src/a.py" \
    "add a trainer

Unit: gm-p13-schedule-screen" ||
    fail "a source commit carrying a Unit trailer must be accepted"
  pass "hook accepts a source commit with a Unit trailer"
}

test_hook_exempts_a_record_only_commit() {
  local repository_root="$test_root/hook-records/repo"

  make_repository "$repository_root"
  run_hook_against_staged_file "$repository_root" \
    "plan_docs/plan_gm_finalize/RESULTS_CONSOLIDATED.md" "record the P1.3 harvest" ||
    fail "a plan_docs-only commit must not need a trailer"
  pass "hook exempts a plan_docs-only commit"
}

test_hook_accepts_the_explicit_opt_out() {
  local repository_root="$test_root/hook-none/repo"

  make_repository "$repository_root"
  run_hook_against_staged_file "$repository_root" "src/a.py" \
    "unrelated cleanup

Unit: none" ||
    fail "the explicit Unit: none opt-out must be accepted"
  pass "hook accepts the explicit Unit: none opt-out"
}

test_a_clean_lane_passes
test_a_leak_outside_the_lane_is_reported
test_a_foreign_commit_in_the_lane_is_reported
test_an_untagged_commit_in_the_lane_is_reported
test_an_owned_but_untouched_path_is_a_note_not_a_failure
test_an_evil_merge_leaking_outside_the_lane_is_reported
test_an_evil_merge_entering_another_lane_is_reported
test_an_ordinary_merge_blames_nobody
test_the_task_json_diff_excludes_foreign_work
test_the_task_json_diff_refuses_an_undeclared_lane
test_units_reports_two_live_claimants
test_units_releases_the_lane_of_a_terminal_unit
test_hook_rejects_a_source_commit_without_a_trailer
test_hook_accepts_a_source_commit_with_a_trailer
test_hook_exempts_a_record_only_commit
test_hook_accepts_the_explicit_opt_out

printf '\n%s lane cases passed\n' "$passed_case_count"
