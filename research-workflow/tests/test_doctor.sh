#!/usr/bin/env bash
set -euo pipefail

readonly TEST_DIRECTORY="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly PACKAGE_ROOT="$(cd "$TEST_DIRECTORY/.." && pwd)"
readonly DOCTOR="$PACKAGE_ROOT/scripts/doctor.sh"
readonly GLOBAL_BOOT_RULE="For research work, invoke the global research-workflow skill before acting."
readonly REPOSITORY_BOOT_RULE_ONE="For research work, invoke the research-workflow skill first."
readonly REPOSITORY_BOOT_RULE_TWO="Reconstruct state from repository records; never from chat memory."
readonly REPOSITORY_BOOT_RULE_THREE="Lead with Status / Need from you / Next before taking an action."
readonly READABILITY_BOOT_RULE="Load response-readability before writing the first response of a session."

test_root="$(mktemp -d /tmp/research-workflow-doctor.XXXXXX)"
trap 'rm -rf "$test_root"' EXIT

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

assert_contains() {
  local file_path="$1"
  local expected_text="$2"

  grep -F -- "$expected_text" "$file_path" >/dev/null ||
    fail "expected output to contain: $expected_text"
}

write_repository_instruction() {
  local instruction_path="$1"

  printf '%s\n' \
    "$REPOSITORY_BOOT_RULE_ONE" \
    "$REPOSITORY_BOOT_RULE_TWO" \
    "$REPOSITORY_BOOT_RULE_THREE" \
    "$READABILITY_BOOT_RULE" > "$instruction_path"
}

write_global_instruction() {
  local instruction_path="$1"

  printf '%s\n' "$GLOBAL_BOOT_RULE" "$READABILITY_BOOT_RULE" > "$instruction_path"
}

write_profile() {
  local profile_path="$1"
  local repository_root="$2"
  local instruction_path="$3"
  local canonical_skills_root="$4"

  jq -n \
    --arg repository_root "$repository_root" \
    --arg instruction_path "$instruction_path" \
    --arg canonical_skills_root "$canonical_skills_root" '
    {
      schema_version: 3,
      profile_id: "fixture",
      repository_root: $repository_root,
      agent_instruction_path: $instruction_path,
      tracks: [{
        track_id: "fixture-track",
        display_name: "Fixture track",
        source_paths: [$repository_root + "/src"],
        unit_root: ($repository_root + "/records"),
        consolidated_results_path: ($repository_root + "/records/RESULTS_CONSOLIDATED.md")
      }],
      results_policy: "unit_local_RESULTS_md",
      paper_critical_path: ($repository_root + "/PAPER_CRITICAL_PATH.md"),
      queue_health_command: ["bash", $repository_root + "/status.sh"],
      terminal_marker_wrapper_path:
        ($canonical_skills_root + "/research-workflow/scripts/run_with_terminal_marker.sh"),
      review_gate_policy_source: ($canonical_skills_root + "/supporting-one/SKILL.md"),
      conditional_skill_routes: [{match: "fixture condition", skill: "supporting-one"}],
      submission_approval: "pending_fixture_review"
    }
  ' > "$profile_path"
}

write_compatibility() {
  local compatibility_path="$1"
  local canonical_skills_root="$2"
  local discovery_root="$3"
  local profile_hash="$4"
  local supporting_skill_hash="$5"
  local managed_file_hash="$6"
  local global_instruction_path="$7"
  local repository_instruction_path="$8"
  local repository_copy_path="$9"
  local claude_instruction_path="${10}"

  jq -n \
    --arg canonical_skills_root "$canonical_skills_root" \
    --arg claude_instruction_path "$claude_instruction_path" \
    --arg readability_rule "$READABILITY_BOOT_RULE" \
    --arg discovery_root "$discovery_root" \
    --arg profile_hash "$profile_hash" \
    --arg supporting_skill_hash "$supporting_skill_hash" \
    --arg managed_file_hash "$managed_file_hash" \
    --arg global_instruction_path "$global_instruction_path" \
    --arg repository_instruction_path "$repository_instruction_path" \
    --arg repository_copy_path "$repository_copy_path" \
    --arg global_boot_rule "$GLOBAL_BOOT_RULE" \
    --arg repository_rule_one "$REPOSITORY_BOOT_RULE_ONE" \
    --arg repository_rule_two "$REPOSITORY_BOOT_RULE_TWO" \
    --arg repository_rule_three "$REPOSITORY_BOOT_RULE_THREE" '
    {
      schema_version: 1,
      workflow_version: "2.0",
      canonical_skills_root: $canonical_skills_root,
      discovery_roots: [{id: "fixture-discovery", path: $discovery_root, required: true}],
      supporting_skills: [{
        name: "supporting-one",
        skill_file: "supporting-one/SKILL.md",
        sha256: $supporting_skill_hash,
        required: true
      }],
      profiles: [{
        id: "fixture",
        path: "research-workflow/references/profiles/fixture.json",
        sha256: $profile_hash,
        required: true
      }],
      managed_files: [{
        id: "workflow-pinned",
        path: "research-workflow/scripts/pinned_probe.sh",
        sha256: $managed_file_hash,
        required: true
      }, {
        # Deliberately the wrong hash. Prose is not byte-enforced, so doctor must
        # still report zero failures -- that is what proves the split works.
        id: "workflow-lifecycle",
        path: "research-workflow/references/lifecycle.md",
        sha256: "0000000000000000000000000000000000000000000000000000000000000000",
        required: true
      }],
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
          path: $claude_instruction_path,
          rule_set: "global_claude",
          required_lines: [$global_boot_rule, $readability_rule],
          required: true
        },
        {
          id: "fixture-root",
          path: $repository_instruction_path,
          rule_set: "repository",
          required_lines: [
            $repository_rule_one,
            $repository_rule_two,
            $repository_rule_three,
            $readability_rule
          ],
          required: true
        },
        {
          id: "fixture-copy",
          path: $repository_copy_path,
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
  ' > "$compatibility_path"
}

prepare_workflow_and_support_files() {
  local workflow_root="$1"
  local support_root="$2"

  mkdir -p \
    "$workflow_root/references/profiles" \
    "$workflow_root/references" \
    "$workflow_root/scripts" \
    "$support_root"
  printf '%s\n' '# fixture lifecycle' > "$workflow_root/references/lifecycle.md"
  printf '%s\n' '#!/usr/bin/env bash' > "$workflow_root/scripts/run_with_terminal_marker.sh"
  # Doctor pins bytes only under scripts/, so the managed-file hash cases need a
  # script to act on. lifecycle.md stays in the manifest as the prose case: it
  # must be reported present without its contents being enforced.
  printf '%s\n' '#!/usr/bin/env bash' > "$workflow_root/scripts/pinned_probe.sh"
  printf '%s\n' 'name: supporting-one' > "$support_root/SKILL.md"
}

prepare_live_repository() {
  local repository_root="$1"
  local primary_instruction="$2"
  local copy_instruction="$3"

  mkdir -p "$repository_root/records" "$repository_root/src" "$(dirname "$copy_instruction")"
  printf '%s\n' '# fixture critical path' > "$repository_root/PAPER_CRITICAL_PATH.md"
  printf '%s\n' '#!/usr/bin/env bash' > "$repository_root/status.sh"
  write_repository_instruction "$primary_instruction"
  write_repository_instruction "$copy_instruction"
}

refresh_profile_hash() {
  local compatibility_path="$1"
  local profile_path="$2"
  local profile_hash
  local temporary_path

  profile_hash="$(sha256sum "$profile_path" | awk '{print $1}')"
  temporary_path="$compatibility_path.tmp"
  jq --arg profile_hash "$profile_hash" \
    '.profiles[0].sha256 = $profile_hash' "$compatibility_path" > "$temporary_path"
  mv "$temporary_path" "$compatibility_path"
}

run_global_success_and_aggregate_drift_case() {
  local case_root="$test_root/global-success"
  local skills_root="$case_root/skills"
  local workflow_root="$skills_root/research-workflow"
  local support_root="$skills_root/supporting-one"
  local discovery_root="$case_root/discovery"
  local repository_root="$case_root/repository"
  local repository_instruction="$repository_root/AGENTS.md"
  local repository_copy="$repository_root/.agent-copy/AGENTS.md"
  local global_instruction="$case_root/global-AGENTS.md"
  local claude_instruction="$case_root/claude-AGENTS.md"
  local profile_path="$workflow_root/references/profiles/fixture.json"
  local compatibility_path="$workflow_root/references/compatibility.json"
  local managed_path="$workflow_root/scripts/pinned_probe.sh"
  local output_path="$case_root/doctor.out"

  mkdir -p "$discovery_root"
  prepare_workflow_and_support_files "$workflow_root" "$support_root"
  prepare_live_repository "$repository_root" "$repository_instruction" "$repository_copy"
  write_global_instruction "$global_instruction"
  write_global_instruction "$claude_instruction"
  write_profile "$profile_path" "$repository_root" "$repository_instruction" "$skills_root"
  write_compatibility \
    "$compatibility_path" \
    "$skills_root" \
    "$discovery_root" \
    "$(sha256sum "$profile_path" | awk '{print $1}')" \
    "$(sha256sum "$support_root/SKILL.md" | awk '{print $1}')" \
    "$(sha256sum "$managed_path" | awk '{print $1}')" \
    "$global_instruction" \
    "$repository_instruction" \
    "$repository_copy" \
    "$claude_instruction"
  ln -s "$workflow_root" "$discovery_root/research-workflow"
  ln -s "$support_root" "$discovery_root/supporting-one"

  "$DOCTOR" --mode global --skills-root "$skills_root" > "$output_path"
  assert_contains "$output_path" 'profile has the exact required schema: fixture'
  assert_contains "$output_path" 'managed file workflow-pinned hash matches'
  # The prose entry carries a deliberately wrong hash and must still pass.
  assert_contains "$output_path" 'managed file present (contents not pinned): workflow-lifecycle'
  assert_contains "$output_path" '0 failures'

  printf '%s\n' 'support drift' >> "$support_root/SKILL.md"
  printf '%s\n' 'managed drift' >> "$managed_path"
  rm "$discovery_root/research-workflow"
  printf '%s\n' "$REPOSITORY_BOOT_RULE_ONE" > "$repository_copy"
  set +e
  "$DOCTOR" --mode global --skills-root "$skills_root" > "$output_path"
  doctor_status=$?
  set -e

  [[ "$doctor_status" -ne 0 ]] || fail "global doctor accepted drift"
  # Editing a supporting skill's prose is ordinary authoring, not drift, so it
  # must be reported present rather than failed -- even though it was just
  # modified. The failures below are what doctor still has to catch.
  assert_contains "$output_path" 'supporting skill supporting-one exists'
  assert_contains "$output_path" 'managed file workflow-pinned hash mismatch'
  assert_contains "$output_path" 'discovery entry is not a symlink'
  assert_contains "$output_path" 'instruction boot rule is missing: fixture-copy'
}

run_staged_success_case() {
  local case_root="$test_root/staged-success"
  local staged_root="$case_root/payload/skills"
  local workflow_root="$staged_root/research-workflow"
  local support_root="$staged_root/supporting-one"
  local profile_path="$workflow_root/references/profiles/fixture.json"
  local compatibility_path="$workflow_root/references/compatibility.json"
  local managed_path="$workflow_root/scripts/pinned_probe.sh"
  local canonical_root="/future/shared/skills"
  local output_path="$case_root/doctor.out"

  prepare_workflow_and_support_files "$workflow_root" "$support_root"
  write_profile \
    "$profile_path" \
    "/future/repository" \
    "/future/repository/AGENTS.md" \
    "$canonical_root"
  write_compatibility \
    "$compatibility_path" \
    "$canonical_root" \
    "/future/discovery" \
    "$(sha256sum "$profile_path" | awk '{print $1}')" \
    "$(sha256sum "$support_root/SKILL.md" | awk '{print $1}')" \
    "$(sha256sum "$managed_path" | awk '{print $1}')" \
    "/future/global-AGENTS.md" \
    "/future/repository/AGENTS.md" \
    "/future/repository/.agent-copy/AGENTS.md" \
    "/future/claude-AGENTS.md"

  "$DOCTOR" --mode staged --skills-root "$staged_root" > "$output_path"
  assert_contains "$output_path" 'profile fixture hash matches'
  assert_contains "$output_path" 'managed file workflow-pinned hash matches'
  assert_contains "$output_path" 'NOT CHECKED  live discovery root in staged mode'
  assert_contains "$output_path" 'NOT CHECKED  live instruction in staged mode'
  assert_contains "$output_path" '0 failures'
}

run_invalid_profile_shape_case() {
  local case_root="$test_root/invalid-profile"
  local skills_root="$case_root/skills"
  local workflow_root="$skills_root/research-workflow"
  local support_root="$skills_root/supporting-one"
  local discovery_root="$case_root/discovery"
  local repository_root="$case_root/repository"
  local repository_instruction="$repository_root/AGENTS.md"
  local repository_copy="$repository_root/.agent-copy/AGENTS.md"
  local global_instruction="$case_root/global-AGENTS.md"
  local claude_instruction="$case_root/claude-AGENTS.md"
  local profile_path="$workflow_root/references/profiles/fixture.json"
  local compatibility_path="$workflow_root/references/compatibility.json"
  local managed_path="$workflow_root/scripts/pinned_probe.sh"
  local output_path="$case_root/doctor.out"

  mkdir -p "$discovery_root"
  prepare_workflow_and_support_files "$workflow_root" "$support_root"
  prepare_live_repository "$repository_root" "$repository_instruction" "$repository_copy"
  write_global_instruction "$global_instruction"
  write_global_instruction "$claude_instruction"
  write_profile "$profile_path" "$repository_root" "$repository_instruction" "$skills_root"
  write_compatibility \
    "$compatibility_path" \
    "$skills_root" \
    "$discovery_root" \
    "$(sha256sum "$profile_path" | awk '{print $1}')" \
    "$(sha256sum "$support_root/SKILL.md" | awk '{print $1}')" \
    "$(sha256sum "$managed_path" | awk '{print $1}')" \
    "$global_instruction" \
    "$repository_instruction" \
    "$repository_copy" \
    "$claude_instruction"
  jq '.tracks = "wrong type"' "$profile_path" > "$profile_path.tmp"
  mv "$profile_path.tmp" "$profile_path"
  refresh_profile_hash "$compatibility_path" "$profile_path"

  set +e
  "$DOCTOR" --mode global --skills-root "$skills_root" > "$output_path"
  doctor_status=$?
  set -e
  [[ "$doctor_status" -ne 0 ]] || fail "doctor accepted a wrong profile field type"
  assert_contains "$output_path" 'profile is invalid or incomplete: fixture'
}

run_global_success_and_aggregate_drift_case
run_staged_success_case
run_invalid_profile_shape_case
printf 'PASS: doctor schemas, hashes, discovery, and instruction copies\n'
