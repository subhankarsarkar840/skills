#!/usr/bin/env bash
set -uo pipefail

readonly GLOBAL_BOOT_RULE="For research work, invoke the global research-workflow skill before acting."
readonly REPOSITORY_BOOT_RULE_ONE="For research work, invoke the research-workflow skill first."
readonly REPOSITORY_BOOT_RULE_TWO="Reconstruct state from repository records; never from chat memory."
readonly REPOSITORY_BOOT_RULE_THREE="Lead with Status / Need from you / Next before taking an action."
readonly READABILITY_BOOT_RULE="Load response-readability before writing the first response of a session."

failure_count=0
check_count=0
mode=""
skills_root=""
compatibility_path=""
canonical_skills_root=""
extra_instruction_files=()

usage() {
  printf '%s\n' \
    "Usage:" \
    "  doctor.sh --mode staged --skills-root ABSOLUTE_PATH [options]" \
    "  doctor.sh --mode global --skills-root ABSOLUTE_PATH [options]" \
    "" \
    "Options:" \
    "  --compatibility ABSOLUTE_PATH   Override compatibility.json." \
    "  --instruction-file ABSOLUTE_PATH" \
    "                                  Check an additional global boot-rule file." \
    "  --help                          Show this help."
}

report_ok() {
  check_count=$((check_count + 1))
  printf 'OK           %s\n' "$1"
}

report_failure() {
  check_count=$((check_count + 1))
  failure_count=$((failure_count + 1))
  printf 'FAIL         %s\n' "$1"
}

report_not_checked() {
  check_count=$((check_count + 1))
  printf 'NOT CHECKED  %s\n' "$1"
}

require_command() {
  local command_name="$1"

  if command -v "$command_name" >/dev/null 2>&1; then
    report_ok "command is available: $command_name"
    return
  fi
  report_failure "required command is unavailable: $command_name"
}

is_absolute_path() {
  [[ "$1" == /* ]]
}

path_has_control_character() {
  local candidate_path="$1"

  LC_ALL=C grep -q '[[:cntrl:]]' < <(printf '%s' "$candidate_path")
}

manifest_path_is_packaged() {
  local declared_path="$1"
  local canonical_root="$2"

  if ! is_absolute_path "$declared_path"; then
    return 0
  fi
  [[ "$declared_path" == "$canonical_root" || "$declared_path" == "$canonical_root"/* ]]
}

resolve_manifest_path() {
  local declared_path="$1"
  local canonical_root="$2"
  local relative_suffix

  if ! is_absolute_path "$declared_path"; then
    printf '%s/%s\n' "${skills_root%/}" "$declared_path"
    return
  fi
  if [[ "$mode" != "staged" ]]; then
    printf '%s\n' "$declared_path"
    return
  fi
  if [[ "$declared_path" == "$canonical_root" ]]; then
    printf '%s\n' "$skills_root"
    return
  fi
  if [[ "$declared_path" == "$canonical_root"/* ]]; then
    relative_suffix="${declared_path#"$canonical_root"/}"
    printf '%s/%s\n' "${skills_root%/}" "$relative_suffix"
    return
  fi
  printf '%s\n' "$declared_path"
}

check_file_hash() {
  local file_path="$1"
  local expected_hash="$2"
  local description="$3"
  local actual_hash

  if [[ ! "$expected_hash" =~ ^[0-9a-f]{64}$ ]]; then
    report_failure "$description has an invalid SHA-256 value"
    return
  fi
  actual_hash="$(sha256sum "$file_path" | awk '{print $1}')"
  if [[ "$actual_hash" == "$expected_hash" ]]; then
    report_ok "$description hash matches"
    return
  fi
  report_failure "$description hash mismatch"
}

check_regular_file() {
  local file_path="$1"
  local required="$2"
  local description="$3"
  local resolved_path

  if [[ ! -f "$file_path" ]]; then
    if [[ "$required" == "true" ]]; then
      report_failure "$description is missing: $file_path"
    else
      report_not_checked "$description is absent: $file_path"
    fi
    return 1
  fi
  resolved_path="$(realpath -e "$file_path" 2>/dev/null || true)"
  if [[ "$resolved_path" != "$file_path" ]]; then
    report_failure "$description is non-canonical or traverses a symlink: $file_path"
    return 1
  fi
  report_ok "$description exists: $file_path"
  return 0
}

check_profile_shape() {
  local profile_path="$1"
  local profile_id="$2"

  if jq -e --arg profile_id "$profile_id" '
    def safe_text:
      type == "string"
      and length > 0
      and (explode | all(. >= 32 and . != 127));
    def safe_absolute_path:
      safe_text
      and startswith("/")
      and (split("/") | all(. != ".."));
    (keys | sort) == ([
      "agent_instruction_path", "conditional_skill_routes", "paper_critical_path",
      "profile_id", "queue_health_command", "repository_root", "results_policy",
      "review_gate_policy_source", "schema_version", "submission_approval",
      "terminal_marker_wrapper_path", "tracks"
    ] | sort)
    and .schema_version == 3
    and .profile_id == $profile_id
    and (.repository_root | safe_absolute_path)
    and (.agent_instruction_path | safe_absolute_path)
    and (.tracks | type == "array" and length > 0)
    and all(.tracks[];
      (keys | sort) == ([
        "consolidated_results_path", "display_name", "source_paths", "track_id",
        "unit_root"
      ] | sort)
      and (.track_id | type == "string" and test("^[A-Za-z0-9._-]+$"))
      and (.display_name | safe_text)
      and (.source_paths | type == "array" and length > 0)
      and all(.source_paths[]; safe_absolute_path)
      and (.source_paths | length == (unique | length))
      and (.unit_root == null or (.unit_root | safe_absolute_path))
      and (.consolidated_results_path == null
        or (.consolidated_results_path | safe_absolute_path)))
    and ([.tracks[].track_id] | length == (unique | length))
    and (.results_policy | safe_text)
    and (.paper_critical_path == null or (.paper_critical_path | safe_absolute_path))
    and (.queue_health_command | type == "array" and length > 0)
    and all(.queue_health_command[]; safe_text)
    and (.terminal_marker_wrapper_path | safe_absolute_path)
    and (.review_gate_policy_source | safe_absolute_path)
    and (.conditional_skill_routes | type == "array")
    and all(.conditional_skill_routes[];
      (keys | sort) == ["match", "skill"]
      and (.match | safe_text)
      and (.skill | type == "string" and test("^[A-Za-z0-9._-]+$")))
    and ([.conditional_skill_routes[] | [.match, .skill]] | length == (unique | length))
    and (.submission_approval | type == "string"
      and test("^(approved|pending([._-][A-Za-z0-9._-]+)?)$"))
  ' "$profile_path" >/dev/null 2>&1; then
    report_ok "profile has the exact required schema: $profile_id"
    return 0
  fi
  report_failure "profile is invalid or incomplete: $profile_id"
  return 1
}

check_profile_control_path() {
  local declared_path="$1"
  local expected_kind="$2"
  local description="$3"
  local resolved_path
  local actual_path

  if [[ "$mode" == "staged" ]] &&
     ! manifest_path_is_packaged "$declared_path" "$canonical_skills_root"; then
    report_not_checked "live profile path in staged mode: $description ($declared_path)"
    return
  fi
  resolved_path="$(resolve_manifest_path "$declared_path" "$canonical_skills_root")"
  if [[ ! -e "$resolved_path" ]]; then
    if [[ "$mode" == "staged" ]]; then
      report_not_checked "profile dependency is not packaged: $description ($resolved_path)"
    else
      report_failure "profile path is missing: $description ($resolved_path)"
    fi
    return
  fi
  actual_path="$(realpath -e "$resolved_path" 2>/dev/null || true)"
  if [[ "$actual_path" != "$resolved_path" ]]; then
    report_failure "profile path is non-canonical or traverses a symlink: $description"
    return
  fi
  if [[ "$expected_kind" == "directory" && ! -d "$resolved_path" ]]; then
    report_failure "profile path is not a directory: $description ($resolved_path)"
    return
  fi
  if [[ "$expected_kind" == "file" && ! -f "$resolved_path" ]]; then
    report_failure "profile path is not a file: $description ($resolved_path)"
    return
  fi
  report_ok "profile control path exists: $description"
}

check_profile_future_path() {
  local declared_path="$1"
  local description="$2"
  local resolved_path

  if [[ "$mode" == "staged" ]] &&
     ! manifest_path_is_packaged "$declared_path" "$canonical_skills_root"; then
    report_not_checked "live future path in staged mode: $description ($declared_path)"
    return
  fi
  resolved_path="$(resolve_manifest_path "$declared_path" "$canonical_skills_root")"
  if [[ "$(realpath -m "$resolved_path")" == "$resolved_path" ]]; then
    report_ok "profile future path is canonical: $description"
  else
    report_failure "profile future path is non-canonical: $description ($resolved_path)"
  fi
}

check_profile_routes() {
  local profile_path="$1"
  local profile_id="$2"
  local route_skill
  local matching_skill_count

  while IFS= read -r route_skill; do
    matching_skill_count="$(
      jq --arg skill "$route_skill" '[.supporting_skills[] | select(.name == $skill)] | length' \
        "$compatibility_path"
    )"
    if [[ "$matching_skill_count" -eq 1 ]]; then
      report_ok "profile route names one supporting skill: $profile_id -> $route_skill"
    else
      report_failure "profile route names an unknown or ambiguous skill: $profile_id -> $route_skill"
    fi
  done < <(jq -r '.conditional_skill_routes[].skill' "$profile_path")
}

check_profile_control_paths() {
  local profile_path="$1"
  local profile_id="$2"
  local control_path
  local submit_approval

  check_profile_control_path "$(jq -r '.repository_root' "$profile_path")" \
    "directory" "$profile_id repository root"
  while IFS= read -r control_path; do
    check_profile_control_path "$control_path" "directory" "$profile_id unit root"
  done < <(jq -r '.tracks[].unit_root // empty' "$profile_path")
  while IFS= read -r control_path; do
    check_profile_control_path "$control_path" "directory" "$profile_id source path"
  done < <(jq -r '.tracks[].source_paths[]' "$profile_path")
  control_path="$(jq -r '.paper_critical_path // empty' "$profile_path")"
  if [[ -n "$control_path" ]]; then
    check_profile_control_path "$control_path" "file" "$profile_id paper critical path"
  fi
  # The consolidated index is created at the first decision, so it may not exist yet.
  while IFS= read -r control_path; do
    check_profile_future_path "$control_path" "$profile_id consolidated results path"
  done < <(jq -r '.tracks[].consolidated_results_path // empty' "$profile_path")
  check_profile_control_path "$(jq -r '.terminal_marker_wrapper_path' "$profile_path")" \
    "file" "$profile_id terminal-marker wrapper"
  check_profile_control_path "$(jq -r '.review_gate_policy_source' "$profile_path")" \
    "file" "$profile_id review-gate policy"
  while IFS= read -r control_path; do
    check_profile_control_path "$control_path" "file" "$profile_id queue-health executable"
  done < <(jq -r '.queue_health_command[] | select(startswith("/"))' "$profile_path")

  # There is no approved-script allowlist to walk: the PBS file is generated from the
  # launch manifest. This flag is the researcher's standing consent to submit at all.
  submit_approval="$(jq -r '.submission_approval' "$profile_path")"
  if [[ "$submit_approval" != "approved" ]]; then
    report_not_checked "submission awaits approval: $profile_id ($submit_approval)"
  fi
}

check_profiles() {
  local profile_entry
  local profile_path
  local profile_id
  local expected_hash
  local required

  while IFS= read -r profile_entry; do
    profile_path="$(jq -r '.path' <<<"$profile_entry")"
    profile_id="$(jq -r '.id' <<<"$profile_entry")"
    expected_hash="$(jq -r '.sha256' <<<"$profile_entry")"
    required="$(jq -r '.required' <<<"$profile_entry")"
    profile_path="$(resolve_manifest_path "$profile_path" "$canonical_skills_root")"
    if ! check_regular_file "$profile_path" "$required" "profile $profile_id"; then
      continue
    fi
    if check_profile_shape "$profile_path" "$profile_id"; then
      check_profile_control_paths "$profile_path" "$profile_id"
      check_profile_routes "$profile_path" "$profile_id"
    fi
    check_file_hash "$profile_path" "$expected_hash" "profile $profile_id"
  done < <(jq -c '.profiles[]' "$compatibility_path")
}

check_supporting_skills() {
  local skill_entry
  local skill_name
  local skill_file
  local required

  while IFS= read -r skill_entry; do
    skill_name="$(jq -r '.name' <<<"$skill_entry")"
    skill_file="$(jq -r '.skill_file' <<<"$skill_entry")"
    required="$(jq -r '.required' <<<"$skill_entry")"
    skill_file="$(resolve_manifest_path "$skill_file" "$canonical_skills_root")"
    if [[ "$mode" == "staged" && ! -f "$skill_file" ]]; then
      report_not_checked "supporting skill is not packaged: $skill_name ($skill_file)"
      continue
    fi
    # Existence only, deliberately. A SKILL.md is prose meant to improve as the
    # workflow gets used, and pinning its bytes made every intended edit look
    # like corruption -- which trains people to stop running doctor at all.
    # Git owns the history of these files now. The sha256 stays in the manifest
    # so the schema is unchanged and refresh_compatibility.sh still has a slot
    # to write, but it is not enforced here.
    check_regular_file "$skill_file" "$required" "supporting skill $skill_name"
  done < <(jq -c '.supporting_skills[]' "$compatibility_path")
}

check_managed_files() {
  local managed_entry
  local managed_id
  local managed_path
  local declared_path
  local expected_hash
  local required

  while IFS= read -r managed_entry; do
    managed_id="$(jq -r '.id' <<<"$managed_entry")"
    managed_path="$(jq -r '.path' <<<"$managed_entry")"
    expected_hash="$(jq -r '.sha256' <<<"$managed_entry")"
    required="$(jq -r '.required' <<<"$managed_entry")"
    declared_path="$managed_path"
    managed_path="$(resolve_manifest_path "$managed_path" "$canonical_skills_root")"
    if ! check_regular_file "$managed_path" "$required" "managed file $managed_id"; then
      continue
    fi
    # Pin bytes only for things that run. A modified submit_run.sh or lib/ file
    # builds and fires a qsub, so silent drift there is a real hazard; a modified
    # template or reference page is ordinary authoring. Templates and prose keep
    # their existence check -- a missing one still breaks the workflow -- but
    # their contents are git's business, not doctor's.
    case "$declared_path" in
      */scripts/*|*/git-hooks/*)
        check_file_hash "$managed_path" "$expected_hash" "managed file $managed_id" ;;
      *)
        report_ok "managed file present (contents not pinned): $managed_id" ;;
    esac
  done < <(jq -c '.managed_files[]' "$compatibility_path")
}

check_discovery_link() {
  local discovery_root="$1"
  local skill_name="$2"
  local expected_target="$3"
  local link_path="${discovery_root%/}/$skill_name"
  local resolved_target

  if [[ ! -L "$link_path" ]]; then
    report_failure "discovery entry is not a symlink: $link_path"
    return
  fi
  resolved_target="$(realpath -e "$link_path" 2>/dev/null || true)"
  if [[ "$resolved_target" == "$expected_target" ]]; then
    report_ok "discovery symlink resolves correctly: $link_path"
    return
  fi
  report_failure "discovery symlink has the wrong target: $link_path -> ${resolved_target:-unresolved}"
}

check_one_discovery_root() {
  local discovery_entry="$1"
  local discovery_id
  local discovery_root
  local required
  local skill_name
  local expected_target

  discovery_id="$(jq -r '.id' <<<"$discovery_entry")"
  discovery_root="$(jq -r '.path' <<<"$discovery_entry")"
  required="$(jq -r '.required' <<<"$discovery_entry")"
  if [[ "$mode" == "staged" ]]; then
    report_not_checked "live discovery root in staged mode: $discovery_id ($discovery_root)"
    return
  fi
  if [[ ! -d "$discovery_root" ]]; then
    if [[ "$required" == "true" ]]; then
      report_failure "required discovery root is missing: $discovery_id ($discovery_root)"
    else
      report_not_checked "optional discovery root is absent: $discovery_id ($discovery_root)"
    fi
    return
  fi
  if [[ "$(realpath -e "$discovery_root" 2>/dev/null || true)" != "$discovery_root" ]]; then
    report_failure "discovery root is non-canonical or traverses a symlink: $discovery_id"
    return
  fi
  report_ok "discovery root exists: $discovery_id"
  while IFS= read -r skill_name; do
    expected_target="$(realpath -e "${skills_root%/}/$skill_name" 2>/dev/null || true)"
    if [[ -z "$expected_target" ]]; then
      report_failure "canonical skill target is unresolved: $skill_name"
      continue
    fi
    check_discovery_link "$discovery_root" "$skill_name" "$expected_target"
  done < <(
    jq -r '["research-workflow"]
      + [.supporting_skills[] | select(.required) | .name]
      | unique[]' "$compatibility_path"
  )
}

check_discovery_roots() {
  local discovery_entry

  while IFS= read -r discovery_entry; do
    check_one_discovery_root "$discovery_entry"
  done < <(jq -c '.discovery_roots[]' "$compatibility_path")
}

check_profile_instruction_registration() {
  local profile_entry
  local profile_path
  local instruction_path
  local registration_count

  while IFS= read -r profile_entry; do
    profile_path="$(jq -r '.path' <<<"$profile_entry")"
    profile_path="$(resolve_manifest_path "$profile_path" "$canonical_skills_root")"
    if [[ ! -f "$profile_path" ]]; then
      continue
    fi
    instruction_path="$(jq -r '.agent_instruction_path // empty' "$profile_path")"
    registration_count="$(
      jq --arg instruction_path "$instruction_path" '
        [.instruction_files[]
          | select(.rule_set == "repository" and .path == $instruction_path)]
        | length
      ' "$compatibility_path"
    )"
    if [[ "$registration_count" -eq 1 ]]; then
      report_ok "profile instruction is explicitly registered: $instruction_path"
    else
      report_failure "profile instruction is not one repository instruction entry: $instruction_path"
    fi
  done < <(jq -c '.profiles[]' "$compatibility_path")
}

check_instruction_entry() {
  local instruction_entry="$1"
  local instruction_id
  local instruction_path
  local required
  local required_line
  local resolved_path

  instruction_id="$(jq -r '.id' <<<"$instruction_entry")"
  instruction_path="$(jq -r '.path' <<<"$instruction_entry")"
  required="$(jq -r '.required' <<<"$instruction_entry")"
  if [[ "$mode" == "staged" ]]; then
    report_not_checked "live instruction in staged mode: $instruction_id ($instruction_path)"
    return
  fi
  if [[ ! -f "$instruction_path" ]]; then
    if [[ "$required" == "true" ]]; then
      report_failure "instruction file is missing: $instruction_id ($instruction_path)"
    else
      report_not_checked "optional instruction file is absent: $instruction_id ($instruction_path)"
    fi
    return
  fi
  resolved_path="$(realpath -e "$instruction_path" 2>/dev/null || true)"
  if [[ "$resolved_path" != "$instruction_path" ]]; then
    report_failure "instruction file is non-canonical or traverses a symlink: $instruction_id"
    return
  fi
  while IFS= read -r required_line; do
    if grep -F -x -- "$required_line" "$instruction_path" >/dev/null 2>&1; then
      report_ok "instruction boot rule is present: $instruction_id: $required_line"
    else
      report_failure "instruction boot rule is missing: $instruction_id: $required_line"
    fi
  done < <(jq -r '.required_lines[]' <<<"$instruction_entry")
}

check_instructions() {
  local instruction_entry
  local instruction_path

  check_profile_instruction_registration
  while IFS= read -r instruction_entry; do
    check_instruction_entry "$instruction_entry"
  done < <(jq -c '.instruction_files[]' "$compatibility_path")

  for instruction_path in "${extra_instruction_files[@]}"; do
    if [[ "$mode" == "staged" ]]; then
      report_not_checked "explicit live instruction in staged mode: $instruction_path"
    elif [[ ! -f "$instruction_path" ]]; then
      report_failure "explicit instruction file is missing: $instruction_path"
    elif grep -F -x -- "$GLOBAL_BOOT_RULE" "$instruction_path" >/dev/null 2>&1; then
      report_ok "global boot rule is present in explicit instruction: $instruction_path"
    else
      report_failure "global boot rule is missing from explicit instruction: $instruction_path"
    fi
  done
}

parse_arguments() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --mode)
        [[ $# -ge 2 ]] || return 2
        mode="$2"
        shift 2
        ;;
      --skills-root)
        [[ $# -ge 2 ]] || return 2
        skills_root="$2"
        shift 2
        ;;
      --compatibility)
        [[ $# -ge 2 ]] || return 2
        compatibility_path="$2"
        shift 2
        ;;
      --instruction-file)
        [[ $# -ge 2 ]] || return 2
        extra_instruction_files+=("$2")
        shift 2
        ;;
      --help)
        usage
        exit 0
        ;;
      *)
        printf 'doctor: unknown argument: %s\n' "$1" >&2
        return 2
        ;;
    esac
  done
}

validate_cli_paths() {
  if [[ "$mode" != "staged" && "$mode" != "global" ]]; then
    printf 'doctor: --mode must be staged or global\n' >&2
    return 2
  fi
  if ! is_absolute_path "$skills_root" || path_has_control_character "$skills_root" ||
     [[ ! -d "$skills_root" ]]; then
    printf 'doctor: --skills-root must be a safe existing absolute directory\n' >&2
    return 2
  fi
  skills_root="$(realpath -e "$skills_root")"
  if [[ -z "$compatibility_path" ]]; then
    compatibility_path="$skills_root/research-workflow/references/compatibility.json"
  fi
  if ! is_absolute_path "$compatibility_path" || path_has_control_character "$compatibility_path"; then
    printf 'doctor: compatibility path must be a safe absolute path\n' >&2
    return 2
  fi
}

validate_compatibility_manifest() {
  jq -e \
    --arg global_boot_rule "$GLOBAL_BOOT_RULE" \
    --arg repository_rule_one "$REPOSITORY_BOOT_RULE_ONE" \
    --arg repository_rule_two "$REPOSITORY_BOOT_RULE_TWO" \
    --arg repository_rule_three "$REPOSITORY_BOOT_RULE_THREE" \
    --arg readability_rule "$READABILITY_BOOT_RULE" '
    def safe_text:
      type == "string"
      and length > 0
      and (explode | all(. >= 32 and . != 127))
      and (split("/") | all(. != ".."));
    def safe_absolute_path:
      safe_text and startswith("/");
    def hash:
      type == "string" and test("^[0-9a-f]{64}$");
    (keys | sort) == ([
      "canonical_skills_root", "discovery_roots", "instruction_files", "managed_files",
      "profiles", "schema_version", "supporting_skills", "workflow_version"
    ] | sort)
    and .schema_version == 1
    and .workflow_version == "2.0"
    and (.canonical_skills_root | safe_absolute_path)
    and (.discovery_roots | type == "array" and length > 0)
    and all(.discovery_roots[];
      (keys | sort) == ["id", "path", "required"]
      and (.id | type == "string" and test("^[A-Za-z0-9._-]+$"))
      and (.path | safe_absolute_path)
      and (.required | type == "boolean"))
    and ([.discovery_roots[].id] | length == (unique | length))
    and ([.discovery_roots[].path] | length == (unique | length))
    and (.supporting_skills | type == "array" and length > 0)
    and all(.supporting_skills[];
      (keys | sort) == ["name", "required", "sha256", "skill_file"]
      and (.name | type == "string" and test("^[A-Za-z0-9._-]+$"))
      and (.skill_file | safe_text)
      and (.sha256 | hash)
      and (.required | type == "boolean"))
    and ([.supporting_skills[].name] | length == (unique | length))
    and ([.supporting_skills[].skill_file] | length == (unique | length))
    and (.profiles | type == "array" and length > 0)
    and all(.profiles[];
      (keys | sort) == ["id", "path", "required", "sha256"]
      and (.id | type == "string" and test("^[A-Za-z0-9._-]+$"))
      and (.path | safe_text)
      and (.sha256 | hash)
      and (.required | type == "boolean"))
    and ([.profiles[].id] | length == (unique | length))
    and ([.profiles[].path] | length == (unique | length))
    and (.managed_files | type == "array" and length > 0)
    and all(.managed_files[];
      (keys | sort) == ["id", "path", "required", "sha256"]
      and (.id | type == "string" and test("^[A-Za-z0-9._-]+$"))
      and (.path | safe_text)
      and (.path | endswith("/references/compatibility.json") | not)
      and (.sha256 | hash)
      and (.required | type == "boolean"))
    and ([.managed_files[].id] | length == (unique | length))
    and ([.managed_files[].path] | length == (unique | length))
    and (.instruction_files | type == "array" and length > 0)
    and all(.instruction_files[];
      (keys | sort) == ["id", "path", "required", "required_lines", "rule_set"]
      and (.id | type == "string" and test("^[A-Za-z0-9._-]+$"))
      and (.path | safe_absolute_path)
      and (.required | type == "boolean")
      and (.rule_set == "global_codex" or .rule_set == "global_claude"
        or .rule_set == "repository")
      and (.required_lines | type == "array" and length > 0)
      and all(.required_lines[]; safe_text))
    and ([.instruction_files[].id] | length == (unique | length))
    and ([.instruction_files[].path] | length == (unique | length))
    and ([.instruction_files[] | select(.rule_set == "global_codex")] | length == 1)
    and ([.instruction_files[] | select(.rule_set == "global_claude")] | length == 1)
    and all(.instruction_files[]
        | select(.rule_set == "global_codex" or .rule_set == "global_claude");
      .required_lines == [$global_boot_rule, $readability_rule])
    and all(.instruction_files[] | select(.rule_set == "repository");
      .required_lines == [
        $repository_rule_one,
        $repository_rule_two,
        $repository_rule_three,
        $readability_rule
      ])
  ' "$compatibility_path" >/dev/null 2>&1
}

check_global_root_binding() {
  local resolved_canonical_root

  if [[ "$mode" == "staged" ]]; then
    report_not_checked "canonical global root in staged mode: $canonical_skills_root"
    return
  fi
  resolved_canonical_root="$(realpath -e "$canonical_skills_root" 2>/dev/null || true)"
  if [[ "$resolved_canonical_root" == "$skills_root" ]]; then
    report_ok "global skills root matches compatibility manifest"
  else
    report_failure "global skills root differs from manifest: $canonical_skills_root"
  fi
}

print_summary_and_exit() {
  printf 'Summary: %d checks, %d failures\n' "$check_count" "$failure_count"
  if [[ "$failure_count" -gt 0 ]]; then
    exit 1
  fi
  exit 0
}

if ! parse_arguments "$@"; then
  usage >&2
  exit 2
fi
if ! validate_cli_paths; then
  usage >&2
  exit 2
fi

printf 'Research workflow doctor (%s)\n' "$mode"
printf 'Skills root: %s\n' "$skills_root"
require_command jq
require_command sha256sum
require_command realpath
if [[ "$failure_count" -gt 0 ]]; then
  print_summary_and_exit
fi

if [[ ! -f "$compatibility_path" ]]; then
  report_failure "compatibility manifest is missing: $compatibility_path"
  print_summary_and_exit
fi
resolved_compatibility_path="$(realpath -e "$compatibility_path" 2>/dev/null || true)"
if [[ "$resolved_compatibility_path" != "$compatibility_path" ]]; then
  report_failure "compatibility manifest is non-canonical or traverses a symlink"
  print_summary_and_exit
fi
if ! validate_compatibility_manifest; then
  report_failure "compatibility manifest is invalid or incomplete: $compatibility_path"
  print_summary_and_exit
fi

report_ok "compatibility manifest is valid: $compatibility_path"
canonical_skills_root="$(jq -r '.canonical_skills_root' "$compatibility_path")"
check_global_root_binding
check_profiles
check_supporting_skills
check_managed_files
check_discovery_roots
check_instructions
print_summary_and_exit
