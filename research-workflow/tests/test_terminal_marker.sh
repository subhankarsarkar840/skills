#!/usr/bin/env bash
set -euo pipefail

readonly TEST_DIRECTORY="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly PACKAGE_ROOT="$(cd "$TEST_DIRECTORY/.." && pwd)"
readonly TERMINAL_WRAPPER="$PACKAGE_ROOT/scripts/run_with_terminal_marker.sh"

test_root="$(mktemp -d /tmp/research-workflow-marker.XXXXXX)"
trap 'rm -rf "$test_root"' EXIT

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

assert_json() {
  local json_path="$1"
  local jq_expression="$2"

  jq -e "$jq_expression" "$json_path" >/dev/null ||
    fail "JSON assertion failed: $jq_expression"
}

create_marker_fixture() {
  local fixture_name="$1"

  fixture_root="$test_root/$fixture_name"
  fixture_repository="$fixture_root/repository"
  fixture_working_directory="$fixture_repository/work"
  fixture_marker_directory="$fixture_repository/unit/markers"
  fixture_runner="$fixture_repository/src/runner.sh"
  fixture_source="$fixture_repository/src/source.txt"
  mkdir -p "$fixture_working_directory" "$fixture_marker_directory" "$fixture_repository/src"
  printf '%s\n' 'frozen execution bytes' > "$fixture_source"
  printf '%s\n' 'working directory anchor' > "$fixture_working_directory/.keep"
  cat > "$fixture_runner" <<'SCRIPT'
#!/usr/bin/env bash
set -euo pipefail
mode="$1"
output_path="$2"
payload="$3"
marker_path="$4"
printf '%s|%s' "$PWD" "$payload" > "$output_path"
if [[ "$mode" == "failure" ]]; then
  exit 7
fi
if [[ "$mode" == "marker-race" ]]; then
  printf 'attacker marker\n' > "$marker_path"
fi
SCRIPT
  chmod 700 "$fixture_runner"

  git -C "$fixture_repository" init -q
  git -C "$fixture_repository" config user.name 'Workflow Test'
  git -C "$fixture_repository" config user.email 'workflow-test@example.invalid'
  git -C "$fixture_repository" add src work/.keep
  git -C "$fixture_repository" commit -q -m 'freeze execution paths'
  fixture_implementation_commit="$(git -C "$fixture_repository" rev-parse HEAD)"
  printf '%s\n' 'record-only descendant' > "$fixture_repository/unit/record.txt"
  git -C "$fixture_repository" add unit/record.txt
  git -C "$fixture_repository" commit -q -m 'add workflow record'
  fixture_submission_head="$(git -C "$fixture_repository" rev-parse HEAD)"
}

invoke_wrapper() {
  local marker_path="$1"
  local test_hostname="$2"
  local pbs_job_id="$3"
  local expected_submission_head="$4"
  local command_mode="$5"
  local command_output="$6"
  local command_payload="$7"
  local execution_path="${8:-$fixture_source}"
  local submission_environment_head="${9-__MATCH_ARGUMENT__}"

  if [[ "$submission_environment_head" == "__MATCH_ARGUMENT__" ]]; then
    submission_environment_head="$expected_submission_head"
  fi

  set +e
  RESEARCH_WORKFLOW_TEST_MODE=1 \
    RESEARCH_WORKFLOW_TEST_HOSTNAME="$test_hostname" \
    RESEARCH_WORKFLOW_SUBMISSION_HEAD="$submission_environment_head" \
    PBS_JOBID="$pbs_job_id" \
    "$TERMINAL_WRAPPER" \
      --marker "$marker_path" \
      --repository-root "$fixture_repository" \
      --commit "$fixture_implementation_commit" \
      --submission-head "$expected_submission_head" \
      --unit-id fixture-unit \
      --cell-id fixture-cell \
      --working-directory "$fixture_working_directory" \
      --execution-path "$execution_path" \
      --execution-path "$fixture_runner" \
      -- \
      "$fixture_runner" "$command_mode" "$command_output" "$command_payload" "$marker_path"
  wrapper_status=$?
  set -e
}

test_success_failure_and_working_directory() {
  create_marker_fixture ordinary
  success_marker="$fixture_marker_directory/success.json"
  success_output="$fixture_root/success.out"
  malicious_sentinel="$fixture_root/eval-sentinel"
  literal_payload="literal;\$(touch $malicious_sentinel)"
  invoke_wrapper \
    "$success_marker" amdepyc-test 77123.pbshpc "$fixture_submission_head" \
    success "$success_output" "$literal_payload"
  [[ "$wrapper_status" -eq 0 ]] || fail "valid terminal wrapper invocation failed"
  [[ "$(cat "$success_output")" == "$fixture_working_directory|$literal_payload" ]] ||
    fail "wrapper did not preserve working directory and argv"
  [[ ! -e "$malicious_sentinel" ]] || fail "wrapper evaluated command text"
  assert_json "$success_marker" '.status == "SUCCEEDED" and .exit_status == 0'
  assert_json "$success_marker" ".submission_head == \"$fixture_submission_head\""
  assert_json "$success_marker" ".working_directory == \"$fixture_working_directory\""

  failure_marker="$fixture_marker_directory/failure.json"
  failure_output="$fixture_root/failure.out"
  invoke_wrapper \
    "$failure_marker" amdepyc-test 77124.pbshpc "$fixture_submission_head" \
    failure "$failure_output" payload
  [[ "$wrapper_status" -eq 7 ]] || fail "command failure status was not preserved"
  assert_json "$failure_marker" '.status == "FAILED" and .exit_status == 7'
}

test_host_pbs_and_submission_head_guards() {
  create_marker_fixture identity-guards
  login_marker="$fixture_marker_directory/login.json"
  login_output="$fixture_root/login.out"
  invoke_wrapper \
    "$login_marker" login-test 77125.pbshpc "$fixture_submission_head" \
    success "$login_output" payload
  [[ "$wrapper_status" -eq 125 ]] || fail "test login hostname did not fail closed"
  [[ ! -e "$login_output" ]] || fail "command ran after hostname rejection"
  assert_json "$login_marker" '.failure_reason | contains("login node")'

  no_pbs_marker="$fixture_marker_directory/no-pbs.json"
  no_pbs_output="$fixture_root/no-pbs.out"
  invoke_wrapper \
    "$no_pbs_marker" amdepyc-test '' "$fixture_submission_head" \
    success "$no_pbs_output" payload
  [[ "$wrapper_status" -eq 125 ]] || fail "empty PBS_JOBID did not fail closed"
  assert_json "$no_pbs_marker" '.failure_reason | contains("PBSJOBID") or contains("PBS_JOBID")'

  missing_environment_marker="$fixture_marker_directory/missing-environment-head.json"
  invoke_wrapper \
    "$missing_environment_marker" amdepyc-test 77126.pbshpc "$fixture_submission_head" \
    success "$fixture_root/missing-environment-head.out" payload "$fixture_source" ''
  [[ "$wrapper_status" -eq 125 ]] || fail "empty submission-head environment did not fail closed"
  assert_json "$missing_environment_marker" \
    '.failure_reason | contains("RESEARCH_WORKFLOW_SUBMISSION_HEAD is empty")'

  printf '%s\n' 'later record-only head' > "$fixture_repository/unit/later.txt"
  git -C "$fixture_repository" add unit/later.txt
  git -C "$fixture_repository" commit -q -m 'advance job head'
  stale_head_marker="$fixture_marker_directory/stale-head.json"
  stale_head_output="$fixture_root/stale-head.out"
  invoke_wrapper \
    "$stale_head_marker" amdepyc-test 77126.pbshpc "$fixture_submission_head" \
    success "$stale_head_output" payload
  [[ "$wrapper_status" -eq 125 ]] || fail "stale submission HEAD did not fail closed"
  assert_json "$stale_head_marker" '.failure_reason | contains("job Git HEAD differs")'
}

test_execution_path_and_control_character_guards() {
  create_marker_fixture execution-guards
  printf '%s\n' 'dirty bytes' >> "$fixture_source"
  dirty_marker="$fixture_marker_directory/dirty.json"
  invoke_wrapper \
    "$dirty_marker" amdepyc-test 77127.pbshpc "$fixture_submission_head" \
    success "$fixture_root/dirty.out" payload
  [[ "$wrapper_status" -eq 125 ]] || fail "dirty execution path did not fail closed"
  assert_json "$dirty_marker" '.failure_reason | contains("modified, staged, untracked, or ignored")'

  create_marker_fixture committed-drift
  printf '%s\n' 'committed drift' > "$fixture_source"
  git -C "$fixture_repository" add src/source.txt
  git -C "$fixture_repository" commit -q -m 'change frozen source bytes'
  fixture_submission_head="$(git -C "$fixture_repository" rev-parse HEAD)"
  drift_marker="$fixture_marker_directory/drift.json"
  invoke_wrapper \
    "$drift_marker" amdepyc-test 77128.pbshpc "$fixture_submission_head" \
    success "$fixture_root/drift.out" payload
  [[ "$wrapper_status" -eq 125 ]] || fail "committed execution drift did not fail closed"
  assert_json "$drift_marker" '.failure_reason | contains("differs from implementation commit")'

  create_marker_fixture absent-from-implementation
  new_execution_path="$fixture_repository/src/new-after-implementation.txt"
  printf '%s\n' 'new tracked path' > "$new_execution_path"
  git -C "$fixture_repository" add src/new-after-implementation.txt
  git -C "$fixture_repository" commit -q -m 'add later execution path'
  fixture_submission_head="$(git -C "$fixture_repository" rev-parse HEAD)"
  absent_marker="$fixture_marker_directory/absent.json"
  invoke_wrapper \
    "$absent_marker" amdepyc-test 77129.pbshpc "$fixture_submission_head" \
    success "$fixture_root/absent.out" payload "$new_execution_path"
  [[ "$wrapper_status" -eq 125 ]] || fail "execution path absent from implementation commit was accepted"
  assert_json "$absent_marker" '.failure_reason | contains("absent from implementation commit")'

  create_marker_fixture ignored-execution
  printf '%s\n' 'src/generated.tmp' > "$fixture_repository/.gitignore"
  git -C "$fixture_repository" add .gitignore
  git -C "$fixture_repository" commit -q -m 'record ignore policy'
  fixture_submission_head="$(git -C "$fixture_repository" rev-parse HEAD)"
  printf '%s\n' 'ignored bytes' > "$fixture_repository/src/generated.tmp"
  ignored_marker="$fixture_marker_directory/ignored.json"
  invoke_wrapper \
    "$ignored_marker" amdepyc-test 77130.pbshpc "$fixture_submission_head" \
    success "$fixture_root/ignored.out" payload "$fixture_repository/src"
  [[ "$wrapper_status" -eq 125 ]] || fail "ignored execution content did not fail closed"
  assert_json "$ignored_marker" '.failure_reason | contains("modified, staged, untracked, or ignored")'

  create_marker_fixture control-character
  control_marker="${fixture_marker_directory}/bad"$'\t'"marker.json"
  invoke_wrapper \
    "$control_marker" amdepyc-test 77131.pbshpc "$fixture_submission_head" \
    success "$fixture_root/control.out" payload
  [[ "$wrapper_status" -eq 2 ]] || fail "control character in marker path was accepted"
}

test_marker_no_clobber_and_temporary_cleanup() {
  create_marker_fixture no-clobber
  existing_marker="$fixture_marker_directory/existing.json"
  printf '%s\n' 'existing authority' > "$existing_marker"
  invoke_wrapper \
    "$existing_marker" amdepyc-test 77130.pbshpc "$fixture_submission_head" \
    success "$fixture_root/existing.out" payload
  [[ "$wrapper_status" -eq 2 ]] || fail "existing marker was not rejected"
  [[ "$(cat "$existing_marker")" == 'existing authority' ]] || fail "existing marker was overwritten"

  race_marker="$fixture_marker_directory/race.json"
  invoke_wrapper \
    "$race_marker" amdepyc-test 77131.pbshpc "$fixture_submission_head" \
    marker-race "$fixture_root/race.out" payload
  [[ "$wrapper_status" -eq 125 ]] || fail "marker publication race did not fail closed"
  [[ "$(cat "$race_marker")" == 'attacker marker' ]] || fail "no-clobber publication replaced race marker"

  temporary_marker_count="$(find "$fixture_marker_directory" -maxdepth 1 -name '*.tmp.*' -print | wc -l)"
  [[ "$temporary_marker_count" -eq 0 ]] || fail "marker temporary file was not cleaned"
}

test_success_failure_and_working_directory
test_host_pbs_and_submission_head_guards
test_execution_path_and_control_character_guards
test_marker_no_clobber_and_temporary_cleanup
printf 'PASS: compute identity, working-directory, and no-clobber marker checks\n'
