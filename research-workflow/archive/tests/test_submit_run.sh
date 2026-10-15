#!/usr/bin/env bash
set -euo pipefail

readonly TEST_DIRECTORY="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly PACKAGE_ROOT="$(cd "$TEST_DIRECTORY/.." && pwd)"
readonly SOURCE_SKILL_ROOT="$PACKAGE_ROOT"

readonly GLOBAL_BOOT_RULE="For research work, invoke the global research-workflow skill before acting."
readonly REPOSITORY_BOOT_RULE_ONE="For research work, invoke the research-workflow skill first."
readonly REPOSITORY_BOOT_RULE_TWO="Reconstruct state from repository records; never from chat memory."
readonly REPOSITORY_BOOT_RULE_THREE="Lead with Status / Need from you / Next before taking an action."
readonly READABILITY_BOOT_RULE="Load response-readability before writing the first response of a session."

test_root="$(mktemp -d /tmp/research-workflow-submit.XXXXXX)"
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

assert_file_contains() {
  local file_path="$1"
  local expected_text="$2"

  grep -F -- "$expected_text" "$file_path" >/dev/null ||
    fail "expected $file_path to contain: $expected_text"
}

write_fake_pbs_commands() {
  mkdir -p "$fixture_mock_directory"
  cat > "$fixture_qstat_binary" <<'SCRIPT'
#!/usr/bin/env bash
set -euo pipefail
# `-Qf <queue>` asks for queue policy, which the resource check reads before
# validating GPU and walltime ceilings. Every other invocation is queue state.
#
# The reported limits are configurable so the suite can hand back numbers that
# differ from the real cluster's. A check that only ever sees 1 and 48:00:00
# cannot distinguish reading the policy from hardcoding those two values.
if [[ "${1:-}" == "-Qf" ]]; then
  if [[ "${FAKE_QSTAT_POLICY_MODE:-complete}" == "unreadable" ]]; then
    exit 153
  fi
  printf 'Queue: %s\n' "${2:-standard}"
  if [[ "${FAKE_QSTAT_POLICY_MODE:-complete}" == "complete" ]]; then
    printf '    resources_min.ngpus = %s\n' "${FAKE_QSTAT_MIN_GPUS:-1}"
    printf '    resources_max.walltime = %s\n' "${FAKE_QSTAT_MAX_WALLTIME:-48:00:00}"
  fi
  exit 0
fi
printf 'fixture.pbshpc workflow-test standard fixture Q\n'
if [[ -n "${FAKE_QSTAT_REPOSITORY_TO_MUTATE:-}" ]]; then
  repository="$FAKE_QSTAT_REPOSITORY_TO_MUTATE"
  printf 'head changed during qstat\n' > "$repository/qstat-record.txt"
  git -C "$repository" add qstat-record.txt
  git -C "$repository" commit -q -m 'qstat race fixture'
fi
SCRIPT

  cat > "$fixture_qsub_binary" <<'SCRIPT'
#!/usr/bin/env bash
set -euo pipefail
: "${FAKE_QSUB_CALL_LOG:?}"
[[ $# -eq 3 ]] || exit 91
[[ "$1" == "-v" ]] || exit 92
[[ "$2" == RESEARCH_WORKFLOW_SUBMISSION_HEAD=* ]] || exit 93
script_path="$3"
script_hash="sha256:$(sha256sum "$script_path" | awk '{print $1}')"
printf '%s|%s|%s|%s\n' "$PWD" "$2" "$script_path" "$script_hash" >> "$FAKE_QSUB_CALL_LOG"
case "${FAKE_QSUB_MODE:-success}" in
  success) printf '77123.pbshpc\n' ;;
  failure) printf 'queue capacity denied\n' >&2; exit 17 ;;
  invalid) printf 'not-a-job-id\n' ;;
  *) exit 94 ;;
esac
SCRIPT
  chmod 700 "$fixture_qstat_binary" "$fixture_qsub_binary"
}

write_fixture_profile_and_compatibility() {
  jq -n \
    --arg repository_root "$fixture_repository" \
    --arg skill_root "$fixture_skill_root" '
    {
      schema_version: 3,
      profile_id: "fixture",
      repository_root: $repository_root,
      agent_instruction_path: ($repository_root + "/AGENTS.md"),
      tracks: [{
        track_id: "fixture-track",
        display_name: "Fixture track",
        source_paths: [$repository_root + "/src"],
        unit_root: ($repository_root + "/units"),
        consolidated_results_path: ($repository_root + "/units/RESULTS_CONSOLIDATED.md")
      }],
      results_policy: "unit_local_RESULTS_md",
      paper_critical_path: null,
      queue_health_command: ["qstat", "-u", "workflow-test"],
      terminal_marker_wrapper_path: ($skill_root + "/scripts/run_with_terminal_marker.sh"),
      review_gate_policy_source: ($skill_root + "/SKILL.md"),
      conditional_skill_routes: [],
      submission_approval: "approved"
    }
  ' > "$fixture_profile"
  refresh_compatibility_profile_hash
}

# Write the fixture's compatibility manifest from scratch rather than editing
# the shipped one. Deriving it from the payload would let a defect in the real
# manifest hide behind a passing test, which is exactly how the v1.3/v1.4 schema
# drift went unnoticed. The shipped manifest is covered by test_payload_structure.
refresh_compatibility_profile_hash() {
  local profile_hash
  local managed_file_hash
  local temporary_compatibility

  profile_hash="$(sha256sum "$fixture_profile" | awk '{print $1}')"
  managed_file_hash="$(sha256sum "$fixture_skill_root/references/lifecycle.md" | awk '{print $1}')"
  temporary_compatibility="$fixture_compatibility.tmp"
  jq -n \
    --arg canonical_skills_root "$fixture_fake_skills_root" \
    --arg profile_hash "$profile_hash" \
    --arg managed_file_hash "$managed_file_hash" \
    --arg instruction_path "$fixture_repository/AGENTS.md" \
    --arg global_instruction_path "$fixture_root/codex-AGENTS.md" \
    --arg global_boot_rule "$GLOBAL_BOOT_RULE" \
    --arg repository_rule_one "$REPOSITORY_BOOT_RULE_ONE" \
    --arg repository_rule_two "$REPOSITORY_BOOT_RULE_TWO" \
    --arg repository_rule_three "$REPOSITORY_BOOT_RULE_THREE" \
    --arg readability_rule "$READABILITY_BOOT_RULE" '
    {
      schema_version: 1,
      workflow_version: "2.0",
      canonical_skills_root: $canonical_skills_root,
      discovery_roots: [
        {id: "fixture-discovery", path: ($canonical_skills_root + "/discovery"), required: true}
      ],
      supporting_skills: [
        {
          name: "research-workflow-lifecycle",
          skill_file: "research-workflow/references/lifecycle.md",
          sha256: $managed_file_hash,
          required: false
        }
      ],
      profiles: [
        {
          id: "fixture",
          path: "research-workflow/references/profiles/fixture.json",
          sha256: $profile_hash,
          required: true
        }
      ],
      managed_files: [
        {
          id: "fixture-lifecycle",
          path: "research-workflow/references/lifecycle.md",
          sha256: $managed_file_hash,
          required: true
        }
      ],
      instruction_files: [
        {
          id: "codex-global",
          path: $global_instruction_path,
          rule_set: "global_codex",
          required_lines: [$global_boot_rule, $readability_rule],
          required: true
        },
        {
          id: "claude-global",
          path: ($global_instruction_path + ".claude"),
          rule_set: "global_claude",
          required_lines: [$global_boot_rule, $readability_rule],
          required: true
        },
        {
          id: "fixture-root",
          path: $instruction_path,
          rule_set: "repository",
          required_lines: [
            $repository_rule_one,
            $repository_rule_two,
            $repository_rule_three,
            $readability_rule
          ],
          required: true
        }
      ]
    }
  ' > "$temporary_compatibility"
  mv "$temporary_compatibility" "$fixture_compatibility"
}

write_fixture_launch_manifest() {
  local configuration_hash

  configuration_hash="sha256:$(sha256sum "$fixture_configuration" | awk '{print $1}')"
  # The contract digest, not a plain file hash — they differ once a contract carries
  # a <!-- contract:end --> marker, which is the whole point of the compact-mode case.
  fixture_plan_hash="$("$fixture_skill_root/scripts/contract_digest.sh" "$fixture_plan")"
  jq -n \
    --arg repository_root "$fixture_repository" \
    --arg profile_path "$fixture_profile" \
    --arg experiment_directory "$fixture_experiment_directory" \
    --arg task_json_path "$fixture_task_json" \
    --arg plan_path "$fixture_plan" \
    --arg plan_hash "$fixture_plan_hash" \
    --arg implementation_commit "$fixture_implementation_commit" \
    --arg run_record_path "$fixture_run_record" \
    --arg receipt_directory "$fixture_receipt_directory" \
    --arg command_path "$fixture_registered_command" \
    --arg configuration_path "$fixture_configuration" \
    --arg configuration_hash "$configuration_hash" \
    --arg working_directory "$fixture_working_directory" '
    {
      schema_version: 3,
      unit_id: "fixture-unit",
      repository_root: $repository_root,
      repository_profile_path: $profile_path,
      experiment_directory: $experiment_directory,
      task_json_path: $task_json_path,
      approved_plan_path: $plan_path,
      approved_plan_hash: $plan_hash,
      implementation_commit: $implementation_commit,
      run_record_path: $run_record_path,
      receipt_directory: $receipt_directory,
      bookkeeping_paths: [$run_record_path, $receipt_directory],
      cells: ["success", "qsub-failure", "invalid-job-id", "rejected", "second"] | map({
        cell_id: .,
        command: [$command_path, .],
        configuration_path: $configuration_path,
        configuration_hash: $configuration_hash,
        working_directory: $working_directory,
        environment: {FIXTURE_SETUP: "environment ready"},
        modules: [],
        resources: {
          project: "neural-operator.spons",
          queue: "standard",
          select: "1:ncpus=1:ngpus=1",
          walltime: "00:10:00"
        },
        artifact_path: ($experiment_directory + "/logs/artifacts/" + .),
        terminal_marker_path: ($experiment_directory + "/logs/markers/" + . + ".json"),
        execution_paths: [
          $repository_root + "/src/source.txt",
          $repository_root + "/src/literal[abc].txt",
          $configuration_path
        ]
      })
    }
  ' > "$fixture_manifest"
}

# task.json is the third submission authority. It is written after the manifest so
# its identity fields can bind to the manifest's own repository-relative path.
write_fixture_task_json() {
  local manifest_relative_path="${fixture_manifest#"$fixture_repository"/}"
  local plan_relative_path="${fixture_plan#"$fixture_repository"/}"

  jq -n \
    --arg plan_relative "$plan_relative_path" \
    --arg manifest_relative "$manifest_relative_path" \
    --arg implementation_commit "$fixture_implementation_commit" \
    --arg base_commit "$fixture_base_commit" \
    --arg plan_hash "$fixture_plan_hash" '
    {
      schema_version: 2,
      unit_id: "fixture-unit",
      track_id: "fixture-track",
      phase_id: "phase1",
      record_mode: "full",
      state: "RUN_READY",
      origin: {kind: "prompt", source_path: null, source_reference: null},
      paths: {
        plan: $plan_relative,
        ticket: null,
        notes: null,
        reviewer_guide: null,
        launch_manifest: $manifest_relative,
        run_record: "units/fixture-unit/run.json",
        results: "units/fixture-unit/RESULTS.md",
        consolidated_results: "units/RESULTS_CONSOLIDATED.md",
        decision: null
      },
      reviews: [],
      harvest: {status: "NOT_STARTED", record_path: null},
      verification: {
        status: "PASS",
        command: "bash units/fixture-unit/check.sh",
        hostname: "amilan004",
        pbs_job_id: "46685.pbshpc",
        evidence_path: "units/fixture-unit/logs/checks/parity.log"
      },
      approved_plan_hash: $plan_hash,
      implementation_base_commit: $base_commit,
      implementation_commit: $implementation_commit,
      owned_paths: [
        "configuration.json",
        "src/source.txt",
        "src/literal[abc].txt"
      ],
      parent_unit_id: null,
      next_action: "Submit the frozen matrix.",
      blocker: null,
      blocked_from: null,
      updated_at: "2026-08-16T00:00:00+05:30"
    }
  ' > "$fixture_task_json"
}

# A full-mode contract the completeness check accepts: every required heading exactly
# once, and no unfilled __PLACEHOLDER__ left behind. Cases that test something else all
# start from this, so a rejection in them is never just a missing section.
write_complete_full_contract() {
  printf '%s\n' \
    '# Approved fixture plan' \
    '## Researcher ownership checksum' \
    'Claim: the fixture submits.' \
    '## Frozen scientific contract' \
    'Baseline: the incumbent fixture.' \
    '## Approval' \
    'Researcher approval: granted.' \
    '## Smallest valid unit' \
    'Run the registered command once.' \
    '## Run matrix' \
    'One cell, one seed.' \
    '## Checks before submission' \
    'The parity check, on a compute node.' \
    '## Preregistered branches' \
    'Supported or refuted, nothing else.' \
    '## Budget and deadline rule' \
    'One job, stop after the first cell.' \
    '## Implementation scope' \
    'Only src/source.txt.' \
    > "$fixture_plan"
}

# The compact equivalent: the required headings sit above the marker, and everything
# below it is what implementation and decision write later.
write_complete_compact_contract() {
  local frozen_question="$1"

  printf '%s\n' \
    '# Fixture experiment' \
    '## Question' \
    "$frozen_question" \
    '## What changes' \
    'One argument, nothing else.' \
    '## Run matrix' \
    'One cell, one seed.' \
    '## Decision rule' \
    'Supported above zero, refuted below.' \
    '## Budget and stopping' \
    'One job, stop after the first cell.' \
    '## Reading the code' \
    'src/source.txt, top to bottom.' \
    '<!-- contract:end -->' \
    > "$fixture_plan"
}

# Rewrite task.json in place and commit it, so it stays a tracked clean authority.
mutate_and_commit_task_json() {
  local jq_expression="$1"
  local commit_message="$2"

  jq "$jq_expression" "$fixture_task_json" > "$fixture_task_json.tmp"
  mv "$fixture_task_json.tmp" "$fixture_task_json"
  git -C "$fixture_repository" add units/fixture-unit/task.json
  git -C "$fixture_repository" commit -q -m "$commit_message"
}

create_fixture() {
  local fixture_name="$1"

  fixture_root="$test_root/$fixture_name"
  fixture_fake_skills_root="$fixture_root/fake-skills"
  fixture_skill_root="$fixture_fake_skills_root/research-workflow"
  fixture_submit_script="$fixture_skill_root/scripts/submit_run.sh"
  fixture_compatibility="$fixture_skill_root/references/compatibility.json"
  fixture_profile="$fixture_skill_root/references/profiles/fixture.json"
  fixture_repository="$fixture_root/repository"
  fixture_unit_root="$fixture_repository/units"
  fixture_experiment_directory="$fixture_unit_root/fixture-unit"
  fixture_working_directory="$fixture_repository/work"
  fixture_configuration="$fixture_repository/configuration.json"
  fixture_plan="$fixture_experiment_directory/PLAN.md"
  fixture_task_json="$fixture_experiment_directory/task.json"
  fixture_manifest="$fixture_experiment_directory/launch.json"
  fixture_run_record="$fixture_experiment_directory/run.json"
  fixture_receipt_directory="$fixture_experiment_directory/receipts"
  fixture_registered_command="$fixture_root/registered-command"
  fixture_command_sentinel="$fixture_root/command-was-executed"
  fixture_mock_directory="$fixture_root/mocks"
  fixture_qsub_binary="$fixture_mock_directory/qsub"
  fixture_qstat_binary="$fixture_mock_directory/qstat"
  fixture_qsub_call_log="$fixture_root/qsub-calls.log"

  mkdir -p "$fixture_fake_skills_root" "$fixture_experiment_directory" "$fixture_working_directory" "$fixture_repository/src"
  cp -a "$SOURCE_SKILL_ROOT" "$fixture_skill_root"
  write_fake_pbs_commands
  printf '%s\n' '{"batch_size": 1}' > "$fixture_configuration"
  printf '%s\n' 'frozen source bytes' > "$fixture_repository/src/source.txt"
  printf '%s\n' 'literal pathspec bytes' > "$fixture_repository/src/literal[abc].txt"
  printf '%s\n' 'working directory anchor' > "$fixture_working_directory/.keep"
  write_complete_full_contract
  printf '%s\n' '# Fixture repository instructions' > "$fixture_repository/AGENTS.md"
  printf '#!/usr/bin/env bash\nprintf invoked > %q\n' \
    "$fixture_command_sentinel" > "$fixture_registered_command"
  chmod 700 "$fixture_registered_command"

  # Evidence for task.json.verification, which submission now requires to exist.
  # Production ignores units/*/logs/, so the fixture does too: the file has to be
  # present without leaving the repository dirty.
  mkdir -p "$fixture_experiment_directory/logs/checks"
  printf '%s\n' 'wrong-behavior check passed' \
    > "$fixture_experiment_directory/logs/checks/parity.log"
  printf '%s\n' 'units/*/logs/' > "$fixture_repository/.gitignore"

  git -C "$fixture_repository" init -q
  git -C "$fixture_repository" config user.name 'Workflow Test'
  git -C "$fixture_repository" config user.email 'workflow-test@example.invalid'
  # Scaffolding and records land before the lane starts, so the implementation
  # commit contains only what the unit actually owns. That also gives the lane
  # check the parent commit it needs for a real range.
  git -C "$fixture_repository" add .gitignore AGENTS.md work/.keep units/fixture-unit/PLAN.md
  git -C "$fixture_repository" commit -q -m 'scaffold the fixture repository'
  fixture_base_commit="$(git -C "$fixture_repository" rev-parse HEAD)"

  git -C "$fixture_repository" add src configuration.json
  # Trailer included: this is the commit the fixture unit owns, and an untagged
  # commit touching an owned path is a lane violation by design.
  git -C "$fixture_repository" commit -q \
    -m 'freeze implementation' -m 'Unit: fixture-unit'
  fixture_implementation_commit="$(git -C "$fixture_repository" rev-parse HEAD)"

  write_fixture_profile_and_compatibility
  write_fixture_launch_manifest
  write_fixture_task_json
  git -C "$fixture_repository" add units/fixture-unit/launch.json units/fixture-unit/task.json
  git -C "$fixture_repository" commit -q -m 'register launch authority'
  fixture_submission_head="$(git -C "$fixture_repository" rev-parse HEAD)"
  : > "$fixture_qsub_call_log"
}

invoke_fixture_submit() {
  local qsub_mode="$1"
  local cell_to_submit="$2"
  local stdout_path="$3"
  local stderr_path="$4"

  set +e
  RESEARCH_WORKFLOW_TEST_MODE=1 \
    RESEARCH_WORKFLOW_QSUB_BIN="$fixture_qsub_binary" \
    RESEARCH_WORKFLOW_QSTAT_BIN="$fixture_qstat_binary" \
    FAKE_QSUB_MODE="$qsub_mode" \
    FAKE_QSUB_CALL_LOG="$fixture_qsub_call_log" \
    USER=workflow-test \
    "$fixture_submit_script" "$fixture_manifest" "$cell_to_submit" \
      > "$stdout_path" 2> "$stderr_path"
  fixture_submit_status=$?
  set -e
}

# The submitted bytes are generated in full from the manifest cell: the resource header,
# the declared environment, and an exec of the wrapper carrying this cell's identity.
# Nothing is copied from a hand-written script, so nothing unrecorded can precede it.
assert_generated_script_matches_the_manifest_cell() {
  local generated_path="$1"
  local expected_cell_id="$2"
  local wrapper_path="$fixture_skill_root/scripts/run_with_terminal_marker.sh"

  assert_file_contains "$generated_path" '#PBS -N fixture-unit_'"$expected_cell_id"
  assert_file_contains "$generated_path" '#PBS -P neural-operator.spons'
  assert_file_contains "$generated_path" '#PBS -q standard'
  assert_file_contains "$generated_path" '#PBS -l select=1:ncpus=1:ngpus=1'
  assert_file_contains "$generated_path" '#PBS -l walltime=00:10:00'
  assert_file_contains "$generated_path" 'export FIXTURE_SETUP=environment\ ready'
  assert_file_contains "$generated_path" "$wrapper_path"
  assert_file_contains "$generated_path" "--cell-id $expected_cell_id"
  assert_file_contains "$generated_path" "--unit-id fixture-unit"
  assert_file_contains "$generated_path" "--commit $fixture_implementation_commit"
  assert_file_contains "$generated_path" "--submission-head $fixture_submission_head"
  assert_file_contains "$generated_path" \
    "--marker $fixture_experiment_directory/logs/markers/$expected_cell_id.json"
  assert_file_contains "$generated_path" "--working-directory $fixture_working_directory"
  assert_file_contains "$generated_path" "$fixture_registered_command $expected_cell_id"

  # The exec must be the last command, so nothing can follow the science.
  [[ "$(grep -c -E '^exec ' "$generated_path")" -eq 1 ]] ||
    fail "generated script does not exec the wrapper exactly once"
}

assert_rejected_without_qsub() {
  local expected_diagnostic="$1"

  [[ "$fixture_submit_status" -ne 0 ]] || fail "submission unexpectedly succeeded"
  assert_file_contains "$fixture_root/rejected.err" "$expected_diagnostic"
  [[ ! -s "$fixture_qsub_call_log" ]] || fail "rejected submission reached fake qsub"
}

commit_manifest_change() {
  local commit_message="$1"

  git -C "$fixture_repository" add units/fixture-unit/launch.json
  git -C "$fixture_repository" commit -q -m "$commit_message"
}

test_success_failure_and_generated_script_provenance() {
  create_fixture primary
  invoke_fixture_submit success success "$fixture_root/success.out" "$fixture_root/success.err"
  [[ "$fixture_submit_status" -eq 0 ]] || fail "valid submission failed"
  [[ ! -e "$fixture_command_sentinel" ]] || fail "submit helper executed registered command argv"
  assert_json "$fixture_run_record" '.cells.success.state == "SUBMITTED"'
  assert_json "$fixture_run_record" '.cells.success.working_directory != null'
  assert_json "$fixture_run_record" '.cells.success.environment.FIXTURE_SETUP == "environment ready"'
  generated_path="$(jq -r '.cells.success.generated_pbs_script.path' "$fixture_run_record")"
  [[ -f "$generated_path" ]] || fail "generated PBS receipt is missing"
  # The recorded hash must be of the exact bytes qsub received.
  generated_hash="sha256:$(sha256sum "$generated_path" | awk '{print $1}')"
  assert_json "$fixture_run_record" \
    ".cells.success.generated_pbs_script.sha256 == \"$generated_hash\""
  assert_generated_script_matches_the_manifest_cell "$generated_path" success
  assert_file_contains "$fixture_qsub_call_log" "$fixture_working_directory|RESEARCH_WORKFLOW_SUBMISSION_HEAD=$fixture_submission_head|$generated_path"

  invoke_fixture_submit failure qsub-failure "$fixture_root/failure.out" "$fixture_root/failure.err"
  [[ "$fixture_submit_status" -eq 17 ]] || fail "qsub failure status was not preserved"
  assert_json "$fixture_run_record" '.cells["qsub-failure"].state == "SUBMISSION_FAILED"'
  assert_json "$fixture_run_record" '.cells["qsub-failure"].qsub.job_id == null'

  invoke_fixture_submit invalid invalid-job-id "$fixture_root/invalid.out" "$fixture_root/invalid.err"
  [[ "$fixture_submit_status" -eq 2 ]] || fail "invalid qsub job ID did not fail closed"
  assert_json "$fixture_run_record" '.cells["invalid-job-id"].qsub.job_id == null'
}

test_profile_binding_and_approval() {
  create_fixture unlisted-profile
  alternate_profile="$fixture_skill_root/references/profiles/alternate.json"
  cp "$fixture_profile" "$alternate_profile"
  jq --arg alternate_profile "$alternate_profile" \
    '.repository_profile_path = $alternate_profile' "$fixture_manifest" > "$fixture_manifest.tmp"
  mv "$fixture_manifest.tmp" "$fixture_manifest"
  commit_manifest_change 'point at unlisted profile'
  invoke_fixture_submit success rejected "$fixture_root/rejected.out" "$fixture_root/rejected.err"
  assert_rejected_without_qsub 'repository_profile_path is not one exact compatibility profile entry'

  create_fixture pending-profile
  jq '.submission_approval = "pending"' "$fixture_profile" > "$fixture_profile.tmp"
  mv "$fixture_profile.tmp" "$fixture_profile"
  refresh_compatibility_profile_hash
  invoke_fixture_submit success rejected "$fixture_root/rejected.out" "$fixture_root/rejected.err"
  assert_rejected_without_qsub 'repository profile is unapproved'
}

test_authority_and_bookkeeping_boundaries() {
  create_fixture untracked-authority
  untracked_manifest="$fixture_experiment_directory/untracked-launch.json"
  cp "$fixture_manifest" "$untracked_manifest"
  fixture_manifest="$untracked_manifest"
  invoke_fixture_submit success rejected "$fixture_root/rejected.out" "$fixture_root/rejected.err"
  assert_rejected_without_qsub 'authority path is not tracked'

  create_fixture overlapping-bookkeeping
  jq \
    --arg run_record "$fixture_experiment_directory/receipts/run.json" \
    --arg receipt_directory "$fixture_experiment_directory/receipts" '
      .run_record_path = $run_record
      | .receipt_directory = $receipt_directory
      | .bookkeeping_paths = [$run_record, $receipt_directory]
    ' "$fixture_manifest" > "$fixture_manifest.tmp"
  mv "$fixture_manifest.tmp" "$fixture_manifest"
  commit_manifest_change 'overlap run and receipt paths'
  invoke_fixture_submit success rejected "$fixture_root/rejected.out" "$fixture_root/rejected.err"
  assert_rejected_without_qsub 'run record and receipt directory must be disjoint'

  create_fixture broad-bookkeeping
  jq --arg broad_path "$fixture_experiment_directory" '
      .bookkeeping_paths = [$broad_path, .receipt_directory]
    ' "$fixture_manifest" > "$fixture_manifest.tmp"
  mv "$fixture_manifest.tmp" "$fixture_manifest"
  commit_manifest_change 'register broad bookkeeping path'
  invoke_fixture_submit success rejected "$fixture_root/rejected.out" "$fixture_root/rejected.err"
  assert_rejected_without_qsub 'unexpected bookkeeping path'

  create_fixture outside-authority
  outside_manifest="$fixture_root/outside-launch.json"
  cp "$fixture_manifest" "$outside_manifest"
  fixture_manifest="$outside_manifest"
  invoke_fixture_submit success rejected "$fixture_root/rejected.out" "$fixture_root/rejected.err"
  assert_rejected_without_qsub 'authority path is outside the repository'

  # Edited after its commit, but still shaped like a task record, so the failure
  # under test is the dirty working tree rather than unreadable content.
  create_fixture dirty-task-record
  jq '.next_action = "tampered after the commit"' "$fixture_task_json" > "$fixture_task_json.tmp"
  mv "$fixture_task_json.tmp" "$fixture_task_json"
  invoke_fixture_submit success rejected "$fixture_root/rejected.out" "$fixture_root/rejected.err"
  assert_rejected_without_qsub 'authority path is not clean'

  create_fixture unreadable-task-record
  printf '%s\n' '{"tampered": true}' > "$fixture_task_json"
  git -C "$fixture_repository" add units/fixture-unit/task.json
  git -C "$fixture_repository" commit -q -m 'replace the task record with an unrelated object'
  invoke_fixture_submit success rejected "$fixture_root/rejected.out" "$fixture_root/rejected.err"
  assert_rejected_without_qsub 'task.json does not name a track_id'
}

test_path_hash_header_and_execution_rejections() {
  create_fixture outside-working-directory
  mkdir -p "$fixture_root/outside-work"
  jq --arg outside_work "$fixture_root/outside-work" \
    '.cells[].working_directory = $outside_work' "$fixture_manifest" > "$fixture_manifest.tmp"
  mv "$fixture_manifest.tmp" "$fixture_manifest"
  commit_manifest_change 'set outside working directory'
  invoke_fixture_submit success rejected "$fixture_root/rejected.out" "$fixture_root/rejected.err"
  assert_rejected_without_qsub 'workflow path is outside the repository'

  create_fixture wrong-configuration-hash
  jq '.cells[].configuration_hash = "sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"' \
    "$fixture_manifest" > "$fixture_manifest.tmp"
  mv "$fixture_manifest.tmp" "$fixture_manifest"
  commit_manifest_change 'set wrong configuration hash'
  invoke_fixture_submit success rejected "$fixture_root/rejected.out" "$fixture_root/rejected.err"
  assert_rejected_without_qsub 'configuration_hash does not match configuration_path'

  create_fixture ignored-execution-content
  # Append: create_fixture already ignores the unit's logs directory.
  printf '%s\n' 'src/generated.tmp' >> "$fixture_repository/.gitignore"
  git -C "$fixture_repository" add .gitignore
  git -C "$fixture_repository" commit -q -m 'ignore generated execution content'
  printf '%s\n' 'ignored bytes' > "$fixture_repository/src/generated.tmp"
  jq --arg source_directory "$fixture_repository/src" \
    --arg configuration "$fixture_configuration" '
      .cells[].execution_paths = [$source_directory, $configuration]
    ' "$fixture_manifest" > "$fixture_manifest.tmp"
  mv "$fixture_manifest.tmp" "$fixture_manifest"
  commit_manifest_change 'register execution directory'
  invoke_fixture_submit success rejected "$fixture_root/rejected.out" "$fixture_root/rejected.err"
  assert_rejected_without_qsub 'modified, staged, untracked, or ignored'
}

test_test_binary_and_final_head_guards() {
  # /bin is a symlink to /usr/bin here, so /bin/true would be rejected as
  # non-canonical before the under-/tmp rule is ever reached. Resolve it first
  # so this case tests the rule it names.
  local non_tmp_binary
  non_tmp_binary="$(realpath -e /usr/bin/true)"

  create_fixture non_tmp_qsub
  fixture_qsub_binary="$non_tmp_binary"
  invoke_fixture_submit success rejected "$fixture_root/rejected.out" "$fixture_root/rejected.err"
  assert_rejected_without_qsub 'test qsub and qstat realpaths must be under /tmp'

  create_fixture non_tmp_qstat
  fixture_qstat_binary="$non_tmp_binary"
  invoke_fixture_submit success rejected "$fixture_root/rejected.out" "$fixture_root/rejected.err"
  assert_rejected_without_qsub 'test qsub and qstat realpaths must be under /tmp'

  create_fixture changed_head_after_qstat
  set +e
  RESEARCH_WORKFLOW_TEST_MODE=1 \
    RESEARCH_WORKFLOW_QSUB_BIN="$fixture_qsub_binary" \
    RESEARCH_WORKFLOW_QSTAT_BIN="$fixture_qstat_binary" \
    FAKE_QSUB_MODE=success \
    FAKE_QSUB_CALL_LOG="$fixture_qsub_call_log" \
    FAKE_QSTAT_REPOSITORY_TO_MUTATE="$fixture_repository" \
    USER=workflow-test \
    "$fixture_submit_script" "$fixture_manifest" rejected \
      > "$fixture_root/rejected.out" 2> "$fixture_root/rejected.err"
  fixture_submit_status=$?
  set -e
  assert_rejected_without_qsub 'submission HEAD changed before PBS snapshot'
  # The generated script must never be produced when a recheck fails.
  [[ ! -d "$fixture_receipt_directory" ]] ||
    [[ -z "$(find "$fixture_receipt_directory" -name '*.pbs' -print -quit)" ]] ||
    fail "a PBS script was generated despite a failed pre-submission recheck"
}

# Setup is data, not shell. Anything that could name a program to run before the
# recorded command has to be unrepresentable, not merely discouraged.
test_setup_fields_cannot_express_a_program() {
  reject_with_manifest_change environment-name-is-not-a-name \
    '.cells |= map(.environment = {"BAD NAME": "1"})' \
    'launch manifest has an invalid or unexpected schema'
  reject_with_manifest_change environment-name-is-a-command \
    '.cells |= map(.environment = {"X; python old_train.py": "1"})' \
    'launch manifest has an invalid or unexpected schema'
  reject_with_manifest_change module-name-is-a-command \
    '.cells |= map(.modules = ["cuda; python old_train.py"])' \
    'launch manifest has an invalid or unexpected schema'
  reject_with_manifest_change environment-value-is-not-a-string \
    '.cells |= map(.environment = {"COUNT": 4})' \
    'launch manifest has an invalid or unexpected schema'
  # A cell may not smuggle back the fields the old copied-script model used.
  reject_with_manifest_change reintroduced-pbs-script \
    '.cells |= map(.pbs_script_path = "/tmp/job.pbs")' \
    'launch manifest has an invalid or unexpected schema'
  # #PBS -o cannot quote its argument, so a space in the artifact path would truncate it.
  reject_with_manifest_change artifact-path-with-a-space \
    '.cells |= map(.artifact_path += " copy")' \
    'launch manifest has an invalid or unexpected schema'

  # An environment value that is shell syntax is fine, because it is emitted as data.
  create_fixture environment-value-is-quoted-not-evaluated
  jq '.cells |= map(.environment = {"PROMPT": "$(python old_train.py)"})' \
    "$fixture_manifest" > "$fixture_manifest.tmp"
  mv "$fixture_manifest.tmp" "$fixture_manifest"
  commit_manifest_change 'register a value that looks like shell'
  invoke_fixture_submit success success "$fixture_root/quoted.out" "$fixture_root/quoted.err"
  [[ "$fixture_submit_status" -eq 0 ]] || fail "a quoted environment value was rejected"
  generated_path="$(jq -r '.cells.success.generated_pbs_script.path' "$fixture_run_record")"
  assert_file_contains "$generated_path" 'export PROMPT=\$\(python\ old_train.py\)'
}

# One review entry, parameterised so each case changes exactly one field.
fixture_review_json() {
  local status="$1"
  local resolution_status="$2"
  local resolved_at="$3"
  local resolution_record_path="$4"

  jq -n \
    --arg status "$status" \
    --arg resolution_status "$resolution_status" \
    --arg resolved_at "$resolved_at" \
    --arg resolution_record_path "$resolution_record_path" '
    {
      gate: "G2",
      status: $status,
      record_path: "units/fixture-unit/G2.md",
      invoked_at: "2026-08-16T09:00:00+05:30",
      resolution_status: $resolution_status,
      resolved_at: (if $resolved_at == "" then null else $resolved_at end),
      resolution_record_path:
        (if $resolution_record_path == "" then null else $resolution_record_path end)
    }'
}

reject_with_task_json_change() {
  local fixture_name="$1"
  local jq_expression="$2"
  local expected_diagnostic="$3"

  create_fixture "$fixture_name"
  mutate_and_commit_task_json "$jq_expression" "adjust task record for $fixture_name"
  invoke_fixture_submit success rejected "$fixture_root/rejected.out" "$fixture_root/rejected.err"
  assert_rejected_without_qsub "$expected_diagnostic"
}

test_task_record_is_a_submission_authority() {
  local blocked_open
  local blocked_remedied
  local task_json_permits='task.json does not permit submission'

  blocked_open="$(fixture_review_json BLOCKED OPEN '' '')"
  blocked_remedied="$(
    fixture_review_json BLOCKED REMEDIED '2026-08-16T11:00:00+05:30' 'units/fixture-unit/REMEDY.md'
  )"

  # An invoked gate that came back BLOCKED and was never resolved still stops the run.
  reject_with_task_json_change blocked-open \
    ".reviews = [$blocked_open]" "$task_json_permits"

  # The T1 hole: a BLOCKED review with no resolution_status at all must not pass,
  # because null != "OPEN" is true.
  reject_with_task_json_change blocked-without-resolution \
    ".reviews = [$blocked_open | del(.resolution_status)]" "$task_json_permits"

  # The U1 hole: REMEDIED is only a claim until it names when and where.
  reject_with_task_json_change remedied-without-timestamp \
    ".reviews = [$blocked_remedied | .resolved_at = null]" "$task_json_permits"
  reject_with_task_json_change accepted-without-evidence \
    ".reviews = [$blocked_remedied | .resolution_status = \"ACCEPTED\" | .resolution_record_path = null]" \
    "$task_json_permits"
  reject_with_task_json_change review-missing-a-key \
    ".reviews = [$blocked_remedied | del(.invoked_at)]" "$task_json_permits"

  # Each of the five identity bindings, one at a time.
  reject_with_task_json_change wrong-unit-id \
    '.unit_id = "other-unit"' "$task_json_permits"
  reject_with_task_json_change wrong-plan-pointer \
    '.paths.plan = "units/fixture-unit/OTHER.md"' "$task_json_permits"
  reject_with_task_json_change wrong-manifest-pointer \
    '.paths.launch_manifest = "units/fixture-unit/other.json"' "$task_json_permits"
  reject_with_task_json_change wrong-implementation-commit \
    '.implementation_commit = "0000000000000000000000000000000000000000"' "$task_json_permits"
  reject_with_task_json_change wrong-plan-hash \
    '.approved_plan_hash = "sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"' \
    "$task_json_permits"

  reject_with_task_json_change not-run-ready \
    '.state = "IN_PROGRESS"' "$task_json_permits"

  # A remedied blocking finding no longer stops the submission.
  create_fixture blocked-remedied
  mutate_and_commit_task_json ".reviews = [$blocked_remedied]" 'remedy the blocked review'
  invoke_fixture_submit success success "$fixture_root/remedied.out" "$fixture_root/remedied.err"
  [[ "$fixture_submit_status" -eq 0 ]] || fail "remedied blocked review did not permit submission"

  # A task record parked outside the unit's own directory is not this unit's record.
  create_fixture task-record-outside-unit
  cp "$fixture_task_json" "$fixture_repository/task.json"
  jq --arg outside_task_json "$fixture_repository/task.json" \
    '.task_json_path = $outside_task_json' "$fixture_manifest" > "$fixture_manifest.tmp"
  mv "$fixture_manifest.tmp" "$fixture_manifest"
  git -C "$fixture_repository" add task.json units/fixture-unit/launch.json
  git -C "$fixture_repository" commit -q -m 'park a copied task record at the repository root'
  invoke_fixture_submit success rejected "$fixture_root/rejected.out" "$fixture_root/rejected.err"
  assert_rejected_without_qsub 'task_json_path must be <experiment_directory>/task.json'
}

reject_with_manifest_change() {
  local fixture_name="$1"
  local jq_expression="$2"
  local expected_diagnostic="$3"

  create_fixture "$fixture_name"
  jq "$jq_expression" "$fixture_manifest" > "$fixture_manifest.tmp"
  mv "$fixture_manifest.tmp" "$fixture_manifest"
  commit_manifest_change "adjust manifest for $fixture_name"
  invoke_fixture_submit success rejected "$fixture_root/rejected.out" "$fixture_root/rejected.err"
  assert_rejected_without_qsub "$expected_diagnostic"
}

test_experiment_directory_is_bound_to_the_unit() {
  # The bypass S2 named: declare the repository root and write anywhere.
  reject_with_manifest_change experiment-directory-is-repository-root \
    '.experiment_directory = .repository_root' \
    'experiment_directory is not the approved contract'

  create_fixture experiment-directory-basename
  mkdir -p "$fixture_unit_root/other-name"
  cp "$fixture_plan" "$fixture_unit_root/other-name/PLAN.md"
  cp "$fixture_task_json" "$fixture_unit_root/other-name/task.json"
  jq \
    --arg other_directory "$fixture_unit_root/other-name" '
      .experiment_directory = $other_directory
      | .approved_plan_path = ($other_directory + "/PLAN.md")
      | .task_json_path = ($other_directory + "/task.json")
    ' "$fixture_manifest" > "$fixture_manifest.tmp"
  mv "$fixture_manifest.tmp" "$fixture_manifest"
  git -C "$fixture_repository" add units/other-name units/fixture-unit/launch.json
  git -C "$fixture_repository" commit -q -m 'move the contract to a differently named directory'
  invoke_fixture_submit success rejected "$fixture_root/rejected.out" "$fixture_root/rejected.err"
  assert_rejected_without_qsub 'experiment_directory basename is not the unit ID'

  create_fixture experiment-directory-outside-unit-root
  outside_unit_root="$fixture_repository/elsewhere/fixture-unit"
  mkdir -p "$outside_unit_root"
  cp "$fixture_plan" "$outside_unit_root/PLAN.md"
  cp "$fixture_task_json" "$outside_unit_root/task.json"
  jq \
    --arg other_directory "$outside_unit_root" '
      .experiment_directory = $other_directory
      | .approved_plan_path = ($other_directory + "/PLAN.md")
      | .task_json_path = ($other_directory + "/task.json")
    ' "$fixture_manifest" > "$fixture_manifest.tmp"
  mv "$fixture_manifest.tmp" "$fixture_manifest"
  git -C "$fixture_repository" add elsewhere units/fixture-unit/launch.json
  git -C "$fixture_repository" commit -q -m 'move the unit outside the track unit root'
  invoke_fixture_submit success rejected "$fixture_root/rejected.out" "$fixture_root/rejected.err"
  assert_rejected_without_qsub "experiment_directory is not directly under the track's unit_root"

  reject_with_manifest_change artifact-outside-experiment-logs \
    '.cells[].artifact_path = (.repository_root + "/stray-results.json")' \
    'artifact path is outside the experiment logs directory'
  reject_with_manifest_change marker-outside-experiment-logs \
    '.cells[].terminal_marker_path = (.experiment_directory + "/terminal.json")' \
    'terminal marker path is outside the experiment logs directory'
}

# submit_run.sh takes one cell per invocation, so a frozen matrix calls it N times.
# The helper never writes task.json; the workflow flips the state once, after the
# last cell. Both calls therefore see, and require, RUN_READY.
test_multi_cell_submission_keeps_run_ready() {
  create_fixture multi-cell
  invoke_fixture_submit success success "$fixture_root/cell-one.out" "$fixture_root/cell-one.err"
  [[ "$fixture_submit_status" -eq 0 ]] || fail "first cell of the matrix was rejected"
  assert_json "$fixture_task_json" '.state == "RUN_READY"'

  invoke_fixture_submit success second "$fixture_root/cell-two.out" "$fixture_root/cell-two.err"
  [[ "$fixture_submit_status" -eq 0 ]] || fail "second cell of the matrix was rejected"
  assert_json "$fixture_task_json" '.state == "RUN_READY"'
  assert_json "$fixture_run_record" '.cells.success.state == "SUBMITTED"'
  assert_json "$fixture_run_record" '.cells.second.state == "SUBMITTED"'
}

test_run_ready_is_not_evidence() {
  local task_json_permits='task.json does not permit submission'

  # RUN_READY is reachable with the wrong-behavior check never run.
  reject_with_task_json_change verification-missing \
    '.verification = null' "$task_json_permits"
  reject_with_task_json_change verification-not-pass \
    '.verification.status = "FAIL"' "$task_json_permits"
  reject_with_task_json_change verification-missing-a-key \
    'del(.verification.pbs_job_id)' "$task_json_permits"
  # Evidence produced on a login node is the one thing this project cannot accept.
  reject_with_task_json_change verification-on-login-node \
    '.verification.hostname = "login01"' "$task_json_permits"
  # RUN_READY is also reachable with an open blocker.
  reject_with_task_json_change open-blocker \
    '.blocker = "waiting on the researcher to confirm the baseline"' "$task_json_permits"
}

# Rewrite the fixture as a compact-mode unit: a contract carrying the end marker,
# an approved_plan_hash taken from contract_digest.sh, and record_mode compact.
# The frozen text is written first and hashed, then $post_approval_text is appended
# below the marker to stand for what implementation writes afterwards.
setup_compact_fixture() {
  local frozen_question="$1"
  local post_approval_text="$2"

  write_complete_compact_contract "$frozen_question"
  fixture_plan_hash="$("$fixture_skill_root/scripts/contract_digest.sh" "$fixture_plan")"
  if [[ -n "$post_approval_text" ]]; then
    printf '%s\n' '## What changed' "$post_approval_text" >> "$fixture_plan"
  fi

  jq --arg plan_hash "$fixture_plan_hash" \
    '.approved_plan_hash = $plan_hash' "$fixture_manifest" > "$fixture_manifest.tmp"
  mv "$fixture_manifest.tmp" "$fixture_manifest"
  jq --arg plan_hash "$fixture_plan_hash" \
    '.record_mode = "compact" | .approved_plan_hash = $plan_hash' \
    "$fixture_task_json" > "$fixture_task_json.tmp"
  mv "$fixture_task_json.tmp" "$fixture_task_json"
  git -C "$fixture_repository" add units/fixture-unit
  git -C "$fixture_repository" commit -q -m 'set up a compact-mode unit'
}

# Compact mode writes its diff and outcome into the file it froze, so the digest has
# to stop at <!-- contract:end -->. Hashing the whole file would make every compact
# unit unsubmittable the moment it was implemented.
#
# Each case gets its own fixture. Committing between two submissions inside one
# fixture would move submission HEAD and trip the run-record guard, which would look
# like a digest failure and prove nothing.
test_compact_mode_contract_digest() {
  create_fixture compact-mode
  setup_compact_fixture 'Does the fixture submit?' ''
  invoke_fixture_submit success success "$fixture_root/compact.out" "$fixture_root/compact.err"
  [[ "$fixture_submit_status" -eq 0 ]] || fail "compact-mode unit could not submit"

  # Text below the marker is exactly what implementation adds, and it must not
  # invalidate the approval. This is the case that fails outright if the digest
  # covers the whole file.
  create_fixture compact-mode-written-below-marker
  setup_compact_fixture 'Does the fixture submit?' 'a diff written after approval'
  invoke_fixture_submit success success "$fixture_root/compact-two.out" "$fixture_root/compact-two.err"
  [[ "$fixture_submit_status" -eq 0 ]] ||
    fail "writing below the contract marker invalidated the approval hash"

  # Editing above the marker is a contract change and must be rejected.
  create_fixture compact-mode-edited-contract
  setup_compact_fixture 'Does the fixture submit?' 'a diff written after approval'
  write_complete_compact_contract 'A DIFFERENT frozen question.'
  printf '%s\n' '## What changed' >> "$fixture_plan"
  git -C "$fixture_repository" add units/fixture-unit/PLAN.md
  git -C "$fixture_repository" commit -q -m 'edit above the contract marker'
  invoke_fixture_submit success rejected "$fixture_root/rejected.out" "$fixture_root/rejected.err"
  assert_rejected_without_qsub 'approved_plan_hash does not match the frozen contract bytes'

  # A compact unit whose contract never got the marker cannot submit at all.
  create_fixture compact-mode-without-marker
  mutate_and_commit_task_json '.record_mode = "compact"' 'declare compact mode with no marker'
  invoke_fixture_submit success rejected "$fixture_root/rejected.out" "$fixture_root/rejected.err"
  assert_rejected_without_qsub 'compact-mode contract has no <!-- contract:end --> marker'
}

# The bytes qsub receives must carry the manifest's argv exactly. This case runs the
# generated script for real, with a recorder standing in for the science command, so the
# comparison is against what the command actually received rather than against the
# script's text — re-parsing the text with the same quoting that wrote it would prove
# nothing.
test_manifest_argv_survives_into_the_job() {
  local argv_record
  local generated_script_path

  create_fixture argv-round-trip
  argv_record="$fixture_root/received-argv.json"
  printf '%s\n' \
    '#!/usr/bin/env bash' \
    "jq -n '\$ARGS.positional' --args \"\$@\" > $(printf '%q' "$argv_record")" \
    > "$fixture_registered_command"
  chmod 700 "$fixture_registered_command"
  jq --arg recorder "$fixture_registered_command" '
      .cells |= map(.command = [
        $recorder, "a b", "quote\"and'\''apostrophe", "glob[abc]*", "dollar$HOME",
        "back\\slash", "trailing space "
      ])
    ' "$fixture_manifest" > "$fixture_manifest.tmp"
  mv "$fixture_manifest.tmp" "$fixture_manifest"
  commit_manifest_change 'register awkward but legal argv'
  fixture_submission_head="$(git -C "$fixture_repository" rev-parse HEAD)"
  invoke_fixture_submit success success "$fixture_root/argv.out" "$fixture_root/argv.err"
  [[ "$fixture_submit_status" -eq 0 ]] || fail "awkward but legal argv was rejected"

  generated_script_path="$(jq -r '.cells.success.generated_pbs_script.path' "$fixture_run_record")"
  RESEARCH_WORKFLOW_TEST_MODE=1 \
    RESEARCH_WORKFLOW_TEST_HOSTNAME=amilan004 \
    RESEARCH_WORKFLOW_SUBMISSION_HEAD="$fixture_submission_head" \
    PBS_JOBID=46685.pbshpc \
    bash "$generated_script_path" > "$fixture_root/job.out" 2> "$fixture_root/job.err" ||
    fail "generated script did not run to completion: $(cat "$fixture_root/job.err")"
  [[ -f "$argv_record" ]] || fail "generated script never reached the registered command"
  jq -e --slurpfile received "$argv_record" '
      (.cells[] | select(.cell_id == "success").command[1:]) == $received[0]
    ' "$fixture_manifest" >/dev/null ||
    fail "argv the command received differs from the manifest cell"

  # A newline in an argument would become two argv entries under the helper's
  # line-oriented read, so the schema refuses it rather than mangling it.
  reject_with_manifest_change argv-with-a-newline \
    '.cells |= map(.command += ["two\nlines"])' \
    'launch manifest has an invalid or unexpected schema'
}

# The digest honours a marker in whatever file it is given, so the declared mode and
# the marker have to agree in both directions.
test_record_mode_and_marker_must_agree() {
  create_fixture full-mode-with-marker
  printf '%s\n' '<!-- contract:end -->' '## Written after approval' >> "$fixture_plan"
  # Refresh both hashes from the digest, so the marker check is the only thing left
  # that can reject this fixture.
  fixture_plan_hash="$("$fixture_skill_root/scripts/contract_digest.sh" "$fixture_plan")"
  jq --arg plan_hash "$fixture_plan_hash" '.approved_plan_hash = $plan_hash' \
    "$fixture_manifest" > "$fixture_manifest.tmp"
  mv "$fixture_manifest.tmp" "$fixture_manifest"
  jq --arg plan_hash "$fixture_plan_hash" '.approved_plan_hash = $plan_hash' \
    "$fixture_task_json" > "$fixture_task_json.tmp"
  mv "$fixture_task_json.tmp" "$fixture_task_json"
  git -C "$fixture_repository" add units/fixture-unit
  git -C "$fixture_repository" commit -q -m 'full-mode contract carrying an end marker'
  invoke_fixture_submit success rejected "$fixture_root/rejected.out" "$fixture_root/rejected.err"
  assert_rejected_without_qsub 'full-mode contract carries a <!-- contract:end --> marker'

  # An unrecognised mode must not fall through to either behaviour.
  reject_with_task_json_change record-mode-misspelled \
    '.record_mode = "Compact"' 'record_mode must be exactly full or compact'
  reject_with_task_json_change record-mode-absent \
    'del(.record_mode)' 'record_mode must be exactly full or compact'
}

# Commit the contract as it now stands and refresh both approval hashes from the
# digest, so the completeness check is the only thing left that can reject it.
commit_contract_and_refresh_hashes() {
  local commit_message="$1"

  fixture_plan_hash="$("$fixture_skill_root/scripts/contract_digest.sh" "$fixture_plan")"
  jq --arg plan_hash "$fixture_plan_hash" '.approved_plan_hash = $plan_hash' \
    "$fixture_manifest" > "$fixture_manifest.tmp"
  mv "$fixture_manifest.tmp" "$fixture_manifest"
  jq --arg plan_hash "$fixture_plan_hash" '.approved_plan_hash = $plan_hash' \
    "$fixture_task_json" > "$fixture_task_json.tmp"
  mv "$fixture_task_json.tmp" "$fixture_task_json"
  git -C "$fixture_repository" add units/fixture-unit
  git -C "$fixture_repository" commit -q -m "$commit_message"
}

# A hash proves the contract has not changed since approval; it cannot prove the
# contract was ever finished. Materializing a plan into the other mode's template can
# silently drop a required section or leave a placeholder unfilled, and both produce a
# perfectly valid hash over an incomplete contract.
test_incomplete_contract_cannot_submit() {
  create_fixture contract-missing-a-section
  grep -v -x -F -- '## Preregistered branches' "$fixture_plan" > "$fixture_plan.tmp"
  mv "$fixture_plan.tmp" "$fixture_plan"
  commit_contract_and_refresh_hashes 'drop a required contract section'
  invoke_fixture_submit success rejected "$fixture_root/rejected.out" "$fixture_root/rejected.err"
  assert_rejected_without_qsub \
    "frozen contract needs exactly one '## Preregistered branches' heading, found 0"

  # Two copies of a section mean two answers to the same question, and the approval
  # covers only one of them.
  create_fixture contract-with-a-duplicated-section
  printf '%s\n' '## Run matrix' 'A second, contradictory matrix.' >> "$fixture_plan"
  commit_contract_and_refresh_hashes 'duplicate a required contract section'
  invoke_fixture_submit success rejected "$fixture_root/rejected.out" "$fixture_root/rejected.err"
  assert_rejected_without_qsub \
    "frozen contract needs exactly one '## Run matrix' heading, found 2"

  # An unfilled placeholder is a section that was copied but never completed.
  create_fixture contract-with-an-unfilled-placeholder
  printf '%s\n' 'Cut or fallback rule: __CUT_RULE__' >> "$fixture_plan"
  commit_contract_and_refresh_hashes 'leave a template placeholder unfilled'
  invoke_fixture_submit success rejected "$fixture_root/rejected.out" "$fixture_root/rejected.err"
  assert_rejected_without_qsub \
    'frozen contract still has the unfilled template placeholder __CUT_RULE__'

  # Compact mode's Outcome placeholders are still unfilled at submission time by
  # design. Reading below the marker would reject every compact unit.
  create_fixture placeholders-below-the-marker-are-allowed
  setup_compact_fixture 'Does the fixture submit?' '__SUPPORTED_REFUTED_INVALID_OR_INCONCLUSIVE__'
  invoke_fixture_submit success success "$fixture_root/below.out" "$fixture_root/below.err"
  [[ "$fixture_submit_status" -eq 0 ]] ||
    fail "an unfilled placeholder below the contract marker blocked submission"
}

# A verification record that names a file nobody can open is not evidence, and a
# hostname or job ID with no shape cannot support the compute-node claim.
test_verification_evidence_must_be_real() {
  local task_json_permits='task.json does not permit submission'

  reject_with_task_json_change evidence-traverses-upward \
    '.verification.evidence_path = "../outside.log"' "$task_json_permits"
  reject_with_task_json_change evidence-names-a-missing-file \
    '.verification.evidence_path = "units/fixture-unit/logs/checks/absent.log"' \
    'verification evidence is missing'
  reject_with_task_json_change evidence-names-a-directory \
    '.verification.evidence_path = "units/fixture-unit/logs/checks"' \
    'verification evidence is not a regular file'
  reject_with_task_json_change verification-hostname-is-not-a-host \
    '.verification.hostname = "my laptop"' "$task_json_permits"
  reject_with_task_json_change verification-job-id-is-not-a-job \
    '.verification.pbs_job_id = "probably 46685"' "$task_json_permits"
}

# Submission no longer requires the whole repository to be clean. Unrelated edits
# are none of its business; the authority and execution-path checks are what prove
# the job runs the approved bytes, and those still apply.
test_unrelated_dirty_files_do_not_block_submission() {
  create_fixture unrelated-dirty
  printf '%s\n' 'scratch notes for another unit' > "$fixture_repository/unrelated-scratch.txt"
  printf '%s\n' 'edited long after the freeze' >> "$fixture_repository/AGENTS.md"
  invoke_fixture_submit success success "$fixture_root/success.out" "$fixture_root/success.err"
  [[ "$fixture_submit_status" -eq 0 ]] ||
    fail "an unrelated dirty working tree blocked a valid submission"
  assert_json "$fixture_run_record" '.cells.success.state == "SUBMITTED"'
}

# The queue reports the GPU minimum and the walltime ceiling, so those are read from
# it rather than pinned here. The node's 8-GPU maximum is not queue policy and stays
# a constant. A policy that cannot be read refuses the submission rather than
# skipping the ceilings it was supposed to enforce.
test_resource_ceilings_come_from_queue_policy() {
  create_fixture too-many-gpus
  jq '.cells |= map(.resources.select = "1:ncpus=1:ngpus=9")' \
    "$fixture_manifest" > "$fixture_manifest.tmp"
  mv "$fixture_manifest.tmp" "$fixture_manifest"
  commit_manifest_change 'request more GPUs than a node has'
  invoke_fixture_submit success rejected "$fixture_root/rejected.out" "$fixture_root/rejected.err"
  assert_rejected_without_qsub 'more than 8 GPUs, the node maximum'

  create_fixture walltime-over-ceiling
  jq '.cells |= map(.resources.walltime = "49:00:00")' \
    "$fixture_manifest" > "$fixture_manifest.tmp"
  mv "$fixture_manifest.tmp" "$fixture_manifest"
  commit_manifest_change 'request more walltime than the queue allows'
  invoke_fixture_submit success rejected "$fixture_root/rejected.out" "$fixture_root/rejected.err"
  assert_rejected_without_qsub 'exceeds the queue maximum of 48:00:00'

  create_fixture unreadable-queue-policy
  export FAKE_QSTAT_POLICY_MODE=empty
  invoke_fixture_submit success rejected "$fixture_root/rejected.out" "$fixture_root/rejected.err"
  unset FAKE_QSTAT_POLICY_MODE
  assert_rejected_without_qsub 'queue policy does not report resources_min.ngpus'
}

# The cases above all use limits that match the real cluster, so an implementation
# that ignored the queue and hardcoded 1 and 48:00:00 would pass every one of them.
# These three hand back limits the cluster does not have, so only a check that
# actually reads the policy can produce the expected refusal.
test_resource_limits_are_read_from_the_live_queue() {
  create_fixture walltime-under-a-lower-live-ceiling
  jq '.cells |= map(.resources.walltime = "25:00:00")' \
    "$fixture_manifest" > "$fixture_manifest.tmp"
  mv "$fixture_manifest.tmp" "$fixture_manifest"
  commit_manifest_change 'request 25 hours against a 24-hour live ceiling'
  # The real queue would accept 25 hours; this queue reports 24, so it must not.
  export FAKE_QSTAT_MAX_WALLTIME=24:00:00
  invoke_fixture_submit success rejected "$fixture_root/rejected.out" "$fixture_root/rejected.err"
  unset FAKE_QSTAT_MAX_WALLTIME
  assert_rejected_without_qsub 'exceeds the queue maximum of 24:00:00'

  # The fixture requests one GPU, which the real minimum of 1 allows. Only a
  # policy-driven minimum can refuse it.
  create_fixture gpus-under-a-raised-live-minimum
  export FAKE_QSTAT_MIN_GPUS=2
  invoke_fixture_submit success rejected "$fixture_root/rejected.out" "$fixture_root/rejected.err"
  unset FAKE_QSTAT_MIN_GPUS
  assert_rejected_without_qsub 'fewer than the queue minimum of 2 GPUs'

  # A qstat that exits nonzero is an unknown policy, never an absent one.
  create_fixture queue-policy-command-fails
  export FAKE_QSTAT_POLICY_MODE=unreadable
  invoke_fixture_submit success rejected "$fixture_root/rejected.out" "$fixture_root/rejected.err"
  unset FAKE_QSTAT_POLICY_MODE
  assert_rejected_without_qsub 'could not read queue policy'
}

test_success_failure_and_generated_script_provenance
test_profile_binding_and_approval
test_authority_and_bookkeeping_boundaries
test_path_hash_header_and_execution_rejections
test_test_binary_and_final_head_guards
test_setup_fields_cannot_express_a_program
test_task_record_is_a_submission_authority
test_experiment_directory_is_bound_to_the_unit
test_multi_cell_submission_keeps_run_ready
test_run_ready_is_not_evidence
test_compact_mode_contract_digest
test_manifest_argv_survives_into_the_job
test_record_mode_and_marker_must_agree
test_incomplete_contract_cannot_submit
test_verification_evidence_must_be_real
test_unrelated_dirty_files_do_not_block_submission
test_resource_ceilings_come_from_queue_policy
test_resource_limits_are_read_from_the_live_queue
printf 'PASS: authenticated and generated PBS submission checks\n'
