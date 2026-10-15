#!/usr/bin/env bash
set -euo pipefail

# Exercise freeze_and_submit.sh, release_frozen_copies.sh and the early lane
# release of units.sh.
#
# Every case starts from build_unit, which makes a real Git repository with an
# untracked data/ and processed_data/, a unit in RUN_READY whose verification
# passed, and a PBS script written in the frozen-copy form. A stand-in qsub on
# PATH records its arguments and prints a job ID; a stand-in qstat knows only the
# jobs listed in $test_root/queued_jobs.

readonly TEST_DIRECTORY="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly PACKAGE_ROOT="$(cd "$TEST_DIRECTORY/.." && pwd)"
readonly FREEZE="$PACKAGE_ROOT/scripts/freeze_and_submit.sh"
readonly RELEASE="$PACKAGE_ROOT/scripts/release_frozen_copies.sh"
readonly UNITS="$PACKAGE_ROOT/scripts/units.sh"

test_root="$(realpath -e "$(mktemp -d /tmp/research-workflow-freeze.XXXXXX)")"
# The copies are read-only, so every folder is made writable before the removal;
# find does not follow the links to the fixture data.
trap 'find "$test_root" -type d -exec chmod u+w {} + 2>/dev/null; rm -rf "$test_root"' EXIT

mkdir -p "$test_root/bin"
printf '%s\n' \
  '#!/usr/bin/env bash' \
  'if [[ -f "$QSUB_FAILS" ]]; then echo "qsub: Job rejected" >&2; exit 32; fi' \
  'job_number=100' \
  'if [[ -f "$QSUB_LOG" ]]; then job_number=$(( $(wc -l < "$QSUB_LOG") + 100 )); fi' \
  'printf "%s\n" "$*" >> "$QSUB_LOG"' \
  'printf "%s.pragya\n" "$job_number"' > "$test_root/bin/qsub"
printf '%s\n' \
  '#!/usr/bin/env bash' \
  'grep -qxF "$1" "$QUEUED_JOBS" 2>/dev/null' > "$test_root/bin/qstat"
chmod +x "$test_root/bin/qsub" "$test_root/bin/qstat"
export PATH="$test_root/bin:$PATH"
export QSUB_LOG="$test_root/qsub.log"
export QSUB_FAILS="$test_root/qsub_fails"
export QUEUED_JOBS="$test_root/queued_jobs"
export FROZEN_ROOT="$test_root/frozen"

passed_case_count=0

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

pass() {
  passed_case_count=$((passed_case_count + 1))
  printf 'ok  %s\n' "$1"
}

edit_task() {
  local jq_filter="$1"

  jq "$jq_filter" "$task_json_path" > "$task_json_path.tmp"
  mv "$task_json_path.tmp" "$task_json_path"
}

qsub_call_count() {
  if [[ ! -f "$QSUB_LOG" ]]; then
    echo 0
    return
  fi
  wc -l < "$QSUB_LOG"
}

# Writes a PBS script in the frozen-copy form, with one literal data path.
write_pbs_script() {
  local pbs_path="$1"

  printf '%s\n' \
    '#!/bin/bash' \
    "#PBS -o $unit_folder/logs/c1/c1.pbs.out" \
    'cd "$CODE_COPY"' \
    '[[ "$(git rev-parse HEAD)" == "$FROZEN_COMMIT" ]] || exit 1' \
    "data_directory=$repository_root/data/cases" \
    'python3 src/train.py --data-directory "$data_directory"' > "$pbs_path"
}

# Builds a unit in RUN_READY and sets these globals: repository_root,
# unit_folder, task_json_path, pbs_path, implementation_commit.
build_unit() {
  local case_name="$1"
  local base_commit

  repository_root="$test_root/$case_name/repo"
  unit_folder="$repository_root/units/unit-a"
  task_json_path="$unit_folder/task.json"
  pbs_path="$unit_folder/run_cell.pbs"
  rm -f "$QSUB_LOG" "$QSUB_FAILS" "$QUEUED_JOBS"

  mkdir -p "$repository_root/src" "$repository_root/data/cases" "$repository_root/processed_data" "$unit_folder"
  git -C "$repository_root" init --quiet
  git -C "$repository_root" config user.email "test@example.invalid"
  git -C "$repository_root" config user.name "Freeze Test"
  printf 'data/\nprocessed_data/\nlogs/\n' > "$repository_root/.gitignore"
  printf 'case one\n' > "$repository_root/data/cases/case_1.txt"
  printf 'print("base")\n' > "$repository_root/src/train.py"
  # The case name makes every fixture commit unique; two identical repositories
  # built in the same second would otherwise share commit IDs, and so one copy.
  printf '%s\n' "$case_name" > "$repository_root/src/case_name.txt"
  git -C "$repository_root" add .gitignore src
  git -C "$repository_root" commit --quiet -m "base"
  base_commit="$(git -C "$repository_root" rev-parse HEAD)"
  printf 'print("implementation")\n' > "$repository_root/src/train.py"
  write_pbs_script "$pbs_path"
  git -C "$repository_root" add src "$pbs_path"
  git -C "$repository_root" commit --quiet -m "implementation" -m "Unit: unit-a"
  implementation_commit="$(git -C "$repository_root" rev-parse HEAD)"

  jq -n --arg base "$base_commit" --arg implementation "$implementation_commit" '{
    schema_version: 3,
    unit_id: "unit-a",
    state: "RUN_READY",
    implementation_base_commit: $base,
    implementation_commit: $implementation,
    owned_paths: ["src/train.py", "units/unit-a/run_cell.pbs"],
    verification: {status: "PASS"},
    runs: []
  }' > "$task_json_path"
}

# Runs freeze_and_submit.sh for cell c1 and stores its exit status and output.
submit_cell() {
  local status=0

  submit_output="$(bash "$FREEZE" --task-json "$task_json_path" --pbs "$pbs_path" \
    --cell c1 --variables CELL=c1 -- -N unit-a_c1 2>&1)" || status=$?
  submit_status="$status"
}

expected_copy() {
  printf '%s\n' "$FROZEN_ROOT/unit-a_${implementation_commit:0:12}"
}

# --- cases ----------------------------------------------------------------------

case_clean_submission() {
  local code_copy

  build_unit clean
  submit_cell
  [[ "$submit_status" == "0" ]] || fail "clean submission exited $submit_status: $submit_output"
  code_copy="$(expected_copy)"
  [[ "$(git -C "$code_copy" rev-parse HEAD)" == "$implementation_commit" ]] ||
    fail "the copy does not hold implementation_commit"
  [[ -L "$code_copy/data" && "$(readlink "$code_copy/data")" == "$repository_root/data" ]] ||
    fail "data/ of the copy is not a link to the original"
  [[ -L "$code_copy/processed_data" ]] || fail "processed_data/ of the copy is not a link"
  [[ ! -w "$code_copy/src/train.py" ]] || fail "the copy's code is writable"
  [[ -w "$repository_root/data/cases/case_1.txt" ]] || fail "the original data lost its write permission"
  grep -q -- "-v CODE_COPY=$code_copy,FROZEN_COMMIT=$implementation_commit,CELL=c1 -N unit-a_c1 $pbs_path" "$QSUB_LOG" ||
    fail "qsub did not receive the copy, the commit and the extra variables: $(cat "$QSUB_LOG")"
  [[ "$(jq -r '.runs[0].code_copy' "$task_json_path")" == "$code_copy" ]] || fail "runs entry has no code_copy"
  [[ "$(jq -r '.runs[0].implementation_commit' "$task_json_path")" == "$implementation_commit" ]] ||
    fail "runs entry has the wrong implementation_commit"
  [[ "$(jq -r '.runs[0].log_folder' "$task_json_path")" == "units/unit-a/logs/c1" ]] || fail "wrong log_folder"
  [[ -d "$unit_folder/logs/c1" ]] || fail "the cell log folder was not created"
  pass "a clean unit is submitted from a read-only copy with links to data and processed_data"
}

case_copy_is_reused() {
  build_unit reuse
  submit_cell
  submit_cell
  [[ "$submit_status" == "0" ]] || fail "second submission exited $submit_status: $submit_output"
  grep -q "reusing the frozen copy" <<<"$submit_output" || fail "the second submission did not reuse the copy"
  [[ "$(jq '.runs | length' "$task_json_path")" == "2" ]] || fail "two submissions did not record two runs"
  pass "a second job of the same commit reuses the copy"
}

case_uncommitted_change_is_refused() {
  build_unit dirty
  printf 'print("not committed")\n' > "$repository_root/src/train.py"
  submit_cell
  [[ "$submit_status" == "1" ]] || fail "uncommitted code was not refused: $submit_output"
  grep -q "uncommitted or untracked" <<<"$submit_output" || fail "wrong refusal: $submit_output"
  [[ "$(qsub_call_count)" == "0" ]] || fail "qsub was called"
  [[ ! -e "$(expected_copy)" ]] || fail "a copy was created for a refused submission"
  pass "uncommitted owned code is refused"
}

case_head_drift_is_refused_in_run_ready() {
  build_unit drift
  printf 'print("newer")\n' > "$repository_root/src/train.py"
  git -C "$repository_root" commit --quiet -am "newer code" -m "Unit: unit-a"
  submit_cell
  [[ "$submit_status" == "1" ]] || fail "HEAD drift was not refused: $submit_output"
  grep -q "differs from implementation_commit" <<<"$submit_output" || fail "wrong refusal: $submit_output"
  pass "owned code at HEAD that differs from implementation_commit is refused in RUN_READY"
}

case_running_unit_freezes_implementation_commit() {
  build_unit running
  edit_task '.state = "RUNNING"'
  printf 'print("another unit edits this file")\n' > "$repository_root/src/train.py"
  submit_cell
  [[ "$submit_status" == "0" ]] || fail "a RUNNING unit was refused: $submit_output"
  grep -q 'print("implementation")' "$(expected_copy)/src/train.py" ||
    fail "the copy does not hold the code of implementation_commit"
  pass "a RUNNING unit, whose lane is released, is frozen at implementation_commit"
}

case_failed_verification_is_refused() {
  build_unit verification
  edit_task '.verification.status = "FAIL"'
  submit_cell
  [[ "$submit_status" == "1" ]] || fail "failed verification was not refused"
  grep -q "verification.status is 'FAIL'" <<<"$submit_output" || fail "wrong refusal: $submit_output"
  pass "a unit whose verification did not pass is refused"
}

case_script_without_copy_is_refused() {
  build_unit no-copy
  printf '%s\n' '#!/bin/bash' "cd $repository_root/data" 'python3 train.py' > "$pbs_path.live"
  pbs_path="$pbs_path.live"
  submit_cell
  [[ "$submit_status" == "1" ]] || fail "a script without CODE_COPY was not refused"
  grep -q "does not use CODE_COPY" <<<"$submit_output" || fail "wrong refusal: $submit_output"
  pass "a PBS script that does not use CODE_COPY is refused"
}

case_tracked_live_path_is_refused() {
  build_unit tracked
  printf '%s\n' "python3 $repository_root/src/train.py # CODE_COPY FROZEN_COMMIT" >> "$pbs_path"
  submit_cell
  [[ "$submit_status" == "1" ]] || fail "a tracked live path was not refused"
  grep -q "tracked content of the live repository: $repository_root/src/train.py" <<<"$submit_output" ||
    fail "wrong refusal: $submit_output"
  pass "a literal path to tracked code in the live repository is refused"
}

case_missing_path_is_refused() {
  build_unit missing
  printf '%s\n' "cache_directory=$repository_root/processed_data/no_such_cache" >> "$pbs_path"
  submit_cell
  [[ "$submit_status" == "1" ]] || fail "a missing path was not refused"
  grep -q "does not exist: $repository_root/processed_data/no_such_cache" <<<"$submit_output" ||
    fail "wrong refusal: $submit_output"
  pass "a literal path that does not exist is refused"
}

case_failed_qsub_leaves_nothing() {
  build_unit qsub-fails
  touch "$QSUB_FAILS"
  submit_cell
  [[ "$submit_status" == "2" ]] || fail "a failed qsub did not exit 2: $submit_output"
  [[ ! -e "$(expected_copy)" ]] || fail "the new copy was not removed after a failed qsub"
  [[ "$(jq '.runs | length' "$task_json_path")" == "0" ]] || fail "a failed qsub was recorded"
  [[ -f "$repository_root/data/cases/case_1.txt" ]] || fail "the original data was removed"
  pass "a failed qsub removes the new copy and records nothing"
}

case_release_keeps_live_and_removes_ended_copies() {
  local code_copy
  local release_output

  build_unit release
  submit_cell
  code_copy="$(expected_copy)"
  printf '100.pragya\n' > "$QUEUED_JOBS"
  release_output="$(bash "$RELEASE" "$task_json_path")"
  grep -q "kept, a run still uses it" <<<"$release_output" || fail "a copy of a queued job was not kept"
  [[ -d "$code_copy" ]] || fail "a copy of a queued job was removed"

  printf 'training_exit=0\n' > "$unit_folder/logs/c1/terminal_status.txt"
  release_output="$(bash "$RELEASE" "$task_json_path" 2>&1)"
  grep -q "removed: $code_copy" <<<"$release_output" || fail "an ended copy was not removed: $release_output"
  [[ "$(grep -c -v "removed: $code_copy" <<<"$release_output")" == "0" ]] ||
    fail "the removal printed more than its one line: $release_output"
  [[ ! -e "$code_copy" ]] || fail "the copy folder still exists"
  [[ -f "$repository_root/data/cases/case_1.txt" ]] || fail "removing the copy removed the original data"
  ! git -C "$repository_root" worktree list --porcelain | grep -qxF "worktree $code_copy" ||
    fail "the worktree is still registered"
  pass "release keeps the copy of a queued job and removes it, links first, after the job ends"
}

case_lane_is_released_at_running() {
  local second_unit="$test_root/lane/repo/units/unit-b"
  local units_status=0

  build_unit lane
  submit_cell
  mkdir -p "$second_unit"
  jq -n '{schema_version: 3, unit_id: "unit-b", state: "IN_PROGRESS",
          owned_paths: ["src/train.py"], runs: []}' > "$second_unit/task.json"

  bash "$UNITS" "$repository_root/units" > /dev/null || units_status=$?
  [[ "$units_status" == "1" ]] || fail "a RUN_READY unit did not hold its lane (exit $units_status)"

  edit_task '.state = "RUNNING"'
  units_status=0
  bash "$UNITS" "$repository_root/units" > /dev/null || units_status=$?
  [[ "$units_status" == "0" ]] || fail "a RUNNING unit with frozen runs still holds its lane"

  edit_task '.runs += [{cell_id: "old", job_id: "1.pragya", log_folder: "units/unit-a/logs/old"}]'
  units_status=0
  bash "$UNITS" "$repository_root/units" > /dev/null || units_status=$?
  [[ "$units_status" == "1" ]] || fail "a RUNNING unit with a run outside a frozen copy released its lane"
  pass "units.sh releases the lane at RUNNING only when every run is on a frozen copy"
}

case_clean_submission
case_copy_is_reused
case_uncommitted_change_is_refused
case_head_drift_is_refused_in_run_ready
case_running_unit_freezes_implementation_commit
case_failed_verification_is_refused
case_script_without_copy_is_refused
case_tracked_live_path_is_refused
case_missing_path_is_refused
case_failed_qsub_leaves_nothing
case_release_keeps_live_and_removes_ended_copies
case_lane_is_released_at_running

printf 'all %s freeze-and-submit cases passed\n' "$passed_case_count"
