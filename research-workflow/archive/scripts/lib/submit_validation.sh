#!/usr/bin/env bash

# Validation for one registered launch-manifest cell. This file is sourced by submit_run.sh.

validate_launch_manifest_shape() {
  jq -e '
    def safe_text:
      type == "string"
      and length > 0
      and (explode | all(. >= 32 and . != 127));
    def safe_path:
      safe_text and startswith("/");
    def hash:
      type == "string" and test("^sha256:[0-9a-f]{64}$");
    (keys | sort) == ([
      "approved_plan_hash", "approved_plan_path", "bookkeeping_paths", "cells",
      "experiment_directory", "implementation_commit", "receipt_directory",
      "repository_profile_path", "repository_root", "run_record_path",
      "schema_version", "task_json_path", "unit_id"
    ] | sort)
    and .schema_version == 3
    # The unit and cell IDs become part of the generated PBS job name, so they must
    # start with an alphanumeric rather than a dash or a dot.
    and (.unit_id | type == "string" and test("^[A-Za-z0-9][A-Za-z0-9._-]*$"))
    and (.repository_root | safe_path)
    and (.repository_profile_path | safe_path)
    and (.experiment_directory | safe_path)
    and (.task_json_path | safe_path)
    and (.approved_plan_path | safe_path)
    and (.approved_plan_hash | hash)
    and (.implementation_commit | type == "string" and test("^[0-9a-f]{40,64}$"))
    and (.run_record_path | safe_path)
    and (.receipt_directory | safe_path)
    and (.bookkeeping_paths | type == "array" and length == 2)
    and all(.bookkeeping_paths[]; safe_path)
    and (.bookkeeping_paths | length == (unique | length))
    and (.cells | type == "array" and length > 0)
    and all(.cells[];
      (keys | sort) == ([
        "artifact_path", "cell_id", "command", "configuration_hash",
        "configuration_path", "environment", "execution_paths", "modules",
        "resources", "terminal_marker_path", "working_directory"
      ] | sort)
      and (.cell_id | type == "string" and test("^[A-Za-z0-9][A-Za-z0-9._-]*$"))
      and (.command | type == "array" and length > 0)
      # No control characters in an argument. submit_records.sh renders argv with a
      # line-oriented read, so an embedded newline would silently split one argument
      # into two and the job would run a command nobody wrote.
      and all(.command[]; safe_text)
      # Environment names and module names are the only setup this workflow renders.
      # They are emitted as data, never evaluated, and there is deliberately no way to
      # express a sourced file, a pipeline, a loop, or any other program that would run
      # before the recorded command.
      and (.environment | type == "object")
      and all(.environment | keys[]; test("^[A-Za-z_][A-Za-z0-9_]*$"))
      and all(.environment[]; type == "string" and (explode | all(. >= 32 and . != 127)))
      and (.modules | type == "array")
      and all(.modules[]; type == "string" and test("^[A-Za-z0-9][A-Za-z0-9._/+-]*$"))
      and (.modules | length == (unique | length))
      and (.configuration_path | safe_path)
      and (.configuration_hash | hash)
      and (.working_directory | safe_path)
      and (.resources | type == "object")
      # min_free_gpu_mib is the one optional resource: the per-cell GPU headroom
      # requirement in MiB. When present, the generated script refuses to start
      # until every picked device has that much memory free.
      and ((.resources | keys | sort) == ["project", "queue", "select", "walltime"]
        or (.resources | keys | sort) == ["min_free_gpu_mib", "project", "queue", "select", "walltime"])
      and all(.resources | del(.min_free_gpu_mib) | .[]; type == "string" and length > 0)
      and ((.resources | has("min_free_gpu_mib") | not)
        or (.resources.min_free_gpu_mib | type == "number" and . == floor and . >= 1))
      # The artifact path is emitted into #PBS -o and -e, and a PBS directive cannot
      # quote its argument, so whitespace there would silently truncate the path.
      and (.artifact_path | safe_path and (test("[[:space:]]") | not))
      and (.terminal_marker_path | safe_path)
      and (.execution_paths | type == "array" and length > 0)
      and all(.execution_paths[]; safe_path)
      and (.execution_paths | length == (unique | length)))
    and ([.cells[].cell_id] | length == (unique | length))
  ' "$launch_manifest_path" >/dev/null ||
    workflow_fail "launch manifest has an invalid or unexpected schema"
}

load_selected_manifest_cell() {
  local selected_cell_count

  selected_cell_count="$(
    jq --arg cell_id "$cell_id" '[.cells[] | select(.cell_id == $cell_id)] | length' "$launch_manifest_path"
  )"
  [[ "$selected_cell_count" -eq 1 ]] ||
    workflow_fail "cell is not registered exactly once: $cell_id"
  selected_cell_json="$(
    jq -c --arg cell_id "$cell_id" '.cells[] | select(.cell_id == $cell_id)' "$launch_manifest_path"
  )"

  unit_id="$(jq -r '.unit_id' "$launch_manifest_path")"
  repository_root="$(jq -r '.repository_root' "$launch_manifest_path")"
  repository_profile_path="$(jq -r '.repository_profile_path' "$launch_manifest_path")"
  experiment_directory="$(jq -r '.experiment_directory' "$launch_manifest_path")"
  task_json_path="$(jq -r '.task_json_path' "$launch_manifest_path")"
  approved_plan_path="$(jq -r '.approved_plan_path' "$launch_manifest_path")"
  approved_plan_hash="$(jq -r '.approved_plan_hash' "$launch_manifest_path")"
  implementation_commit="$(jq -r '.implementation_commit' "$launch_manifest_path")"
  run_record_path="$(jq -r '.run_record_path' "$launch_manifest_path")"
  receipt_directory="$(jq -r '.receipt_directory' "$launch_manifest_path")"
  configuration_path="$(jq -r '.configuration_path' <<<"$selected_cell_json")"
  expected_configuration_hash="$(jq -r '.configuration_hash' <<<"$selected_cell_json")"
  working_directory="$(jq -r '.working_directory' <<<"$selected_cell_json")"
  artifact_path="$(jq -r '.artifact_path' <<<"$selected_cell_json")"
  terminal_marker_path="$(jq -r '.terminal_marker_path' <<<"$selected_cell_json")"
  selected_command_json="$(jq -c '.command' <<<"$selected_cell_json")"
  environment_json="$(jq -c '.environment' <<<"$selected_cell_json")"
  modules_json="$(jq -c '.modules' <<<"$selected_cell_json")"
  resources_json="$(jq -c '.resources' <<<"$selected_cell_json")"
  execution_paths_json="$(jq -c '.execution_paths' <<<"$selected_cell_json")"
  mapfile -t bookkeeping_paths < <(jq -r '.bookkeeping_paths[]' "$launch_manifest_path")
  mapfile -t execution_paths < <(jq -r '.execution_paths[]' <<<"$selected_cell_json")
}

resolve_compatibility_profile_path() {
  local declared_profile_path="$1"
  local canonical_skills_root="$2"
  local candidate_path

  if workflow_is_absolute_path "$declared_profile_path"; then
    candidate_path="$declared_profile_path"
  else
    if workflow_path_has_control_character "$declared_profile_path"; then
      workflow_fail "compatibility profile path contains a control character or DEL"
    fi
    [[ "$declared_profile_path" != ../* && "$declared_profile_path" != */../* ]] ||
      workflow_fail "compatibility profile path traverses a parent directory"
    candidate_path="${canonical_skills_root%/}/$declared_profile_path"
  fi

  workflow_require_canonical_existing_path "$candidate_path" "compatibility profile"
  printf '%s\n' "$candidate_path"
}

validate_compatibility_manifest_shape() {
  jq -e '
    def safe_path_text:
      type == "string"
      and length > 0
      and (explode | all(. >= 32 and . != 127))
      and (split("/") | all(. != ".."));
    def safe_absolute_path:
      safe_path_text and startswith("/");
    (keys | sort) == ([
      "canonical_skills_root", "discovery_roots", "instruction_files", "managed_files",
      "profiles", "schema_version", "supporting_skills", "workflow_version"
    ] | sort)
    and .schema_version == 1
    and .workflow_version == "2.0"
    and (.canonical_skills_root | safe_absolute_path)
    and (.discovery_roots | type == "array")
    and (.supporting_skills | type == "array")
    and (.managed_files | type == "array" and length > 0)
    and (.instruction_files | type == "array" and length > 0)
    and (.profiles | type == "array" and length > 0)
    and all(.profiles[];
      type == "object"
      and (keys | sort) == ["id", "path", "required", "sha256"]
      and (.id | type == "string" and test("^[A-Za-z0-9._-]+$"))
      and (.path | safe_path_text)
      and (.path | startswith("research-workflow/references/profiles/"))
      and (.sha256 | type == "string" and test("^[0-9a-f]{64}$"))
      and (.required | type == "boolean"))
    and ([.profiles[].id] | length == (unique | length))
    and ([.profiles[].path] | length == (unique | length))
  ' "$compatibility_path" >/dev/null ||
    workflow_fail "installed compatibility manifest is invalid"
}

validate_workflow_installation_and_profile() {
  local expected_workflow_root
  local profile_entry
  local declared_profile_path
  local resolved_profile_path
  local matching_profile_count=0

  compatibility_path="$workflow_skill_root/references/compatibility.json"
  workflow_require_canonical_existing_path "$compatibility_path" "installed compatibility manifest"
  validate_compatibility_manifest_shape
  canonical_skills_root="$(jq -r '.canonical_skills_root' "$compatibility_path")"
  workflow_require_canonical_existing_path "$canonical_skills_root" "canonical skills root"
  expected_workflow_root="${canonical_skills_root%/}/research-workflow"
  [[ "$workflow_skill_root" == "$expected_workflow_root" ]] ||
    workflow_fail "submit helper is not running from compatibility.json's canonical skill root"

  if [[ "${RESEARCH_WORKFLOW_TEST_MODE:-0}" == "1" ]]; then
    [[ "$workflow_skill_root" == /tmp/*/research-workflow ]] ||
      workflow_fail "test mode requires a complete workflow skill copy under /tmp"
  else
    [[ "$canonical_skills_root" == "/home/scai/phd/aiz228171/skills" ]] ||
      workflow_fail "production submission requires /home/scai/phd/aiz228171/skills"
  fi

  while IFS= read -r profile_entry; do
    declared_profile_path="$(jq -r '.path' <<<"$profile_entry")"
    resolved_profile_path="$(
      resolve_compatibility_profile_path "$declared_profile_path" "$canonical_skills_root"
    )"
    if [[ "$resolved_profile_path" == "$repository_profile_path" ]]; then
      matching_profile_count=$((matching_profile_count + 1))
      selected_profile_entry="$profile_entry"
    fi
  done < <(jq -c '.profiles[]' "$compatibility_path")

  [[ "$matching_profile_count" -eq 1 ]] ||
    workflow_fail "repository_profile_path is not one exact compatibility profile entry"
  workflow_path_is_inside \
    "$repository_profile_path" "$workflow_skill_root/references/profiles" ||
    workflow_fail "repository profile is outside the installed workflow profile directory"
  [[ -f "$repository_profile_path" ]] ||
    workflow_fail "repository profile is not a regular file"
  [[ "$(jq -r '.required' <<<"$selected_profile_entry")" == "true" ]] ||
    workflow_fail "selected repository profile is not a required compatibility entry"
  validate_selected_repository_profile
}

validate_selected_repository_profile() {
  local expected_profile_id
  local expected_profile_hash
  local actual_profile_hash

  expected_profile_id="$(jq -r '.id' <<<"$selected_profile_entry")"
  expected_profile_hash="$(jq -r '.sha256' <<<"$selected_profile_entry")"
  actual_profile_hash="$(workflow_sha256_raw "$repository_profile_path")"
  [[ "$actual_profile_hash" == "$expected_profile_hash" ]] ||
    workflow_fail "repository profile hash differs from compatibility.json"

  jq -e \
    --arg expected_profile_id "$expected_profile_id" \
    --arg repository_root "$repository_root" '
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
      and
      .schema_version == 3
      and .profile_id == $expected_profile_id
      and .repository_root == $repository_root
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
      and .submission_approval == "approved"
    ' "$repository_profile_path" >/dev/null ||
    workflow_fail "repository profile is unapproved, incomplete, or belongs to another repository"
  terminal_marker_wrapper_path="$(
    jq -r '.terminal_marker_wrapper_path' "$repository_profile_path"
  )"
}

validate_authority_and_output_paths() {
  local authority_path

  workflow_require_canonical_existing_path "$repository_root" "repository root"
  workflow_require_canonical_existing_path "$launch_manifest_path" "launch manifest"
  workflow_require_canonical_existing_path "$approved_plan_path" "approved contract"
  workflow_require_canonical_existing_path "$experiment_directory" "experiment directory"
  # The task record is read by the identity and record-mode checks, both of which run
  # before validate_task_state_permits_submission, so it has to be known-good here.
  workflow_require_canonical_existing_path "$task_json_path" "task record"
  workflow_require_canonical_future_path "$run_record_path" "run record"
  workflow_require_canonical_future_path "$receipt_directory" "receipt directory"
  workflow_require_canonical_future_path "$artifact_path" "artifact path"
  workflow_require_canonical_future_path "$terminal_marker_path" "terminal marker path"
  workflow_require_canonical_existing_path "$working_directory" "working directory"

  # Disjointness is a property of the manifest, not of what exists on disk yet,
  # so check it before the filesystem-state checks below. A run record declared
  # inside its own receipt directory would otherwise be reported as a missing
  # parent directory, which hides the real defect.
  if workflow_paths_overlap "$run_record_path" "$receipt_directory"; then
    workflow_fail "run record and receipt directory must be disjoint"
  fi
  if workflow_paths_overlap "$artifact_path" "$terminal_marker_path"; then
    workflow_fail "artifact and terminal marker paths must be disjoint"
  fi

  [[ -d "$working_directory" ]] || workflow_fail "working_directory is not a directory"
  [[ -d "$experiment_directory" ]] ||
    workflow_fail "experiment_directory is not a directory"
  [[ -d "$(dirname "$run_record_path")" ]] ||
    workflow_fail "run record parent directory does not exist"
  [[ ! -e "$run_record_path" || -f "$run_record_path" ]] ||
    workflow_fail "run record path exists but is not a regular file"
  [[ ! -e "$receipt_directory" || -d "$receipt_directory" ]] ||
    workflow_fail "receipt directory path exists but is not a directory"

  for authority_path in "$launch_manifest_path" "$approved_plan_path" "$task_json_path"; do
    workflow_path_is_inside "$authority_path" "$repository_root" ||
      workflow_fail "authority path is outside the repository: $authority_path"
  done
  for authority_path in "$run_record_path" "$receipt_directory" "$artifact_path" "$terminal_marker_path" "$working_directory"; do
    workflow_path_is_inside "$authority_path" "$repository_root" ||
      workflow_fail "workflow path is outside the repository: $authority_path"
  done

  validate_experiment_directory_identity
  validate_bookkeeping_paths
  validate_authority_bookkeeping_separation
}

path_is_strictly_inside() {
  local candidate_path="$1"
  local container_path="$2"

  [[ "$candidate_path" == "$container_path"/* ]]
}

# Bind the experiment directory to this one unit. Containment alone is not enough:
# a manifest that declared the repository root as its experiment directory would
# pass a containment check while writing anywhere in the tree.
validate_experiment_directory_identity() {
  local declared_track_id
  local configured_unit_root

  [[ "$experiment_directory" == "$(dirname "$approved_plan_path")" ]] ||
    workflow_fail "experiment_directory is not the approved contract's own directory"
  [[ "$(basename "$experiment_directory")" == "$unit_id" ]] ||
    workflow_fail "experiment_directory basename is not the unit ID: $unit_id"

  declared_track_id="$(jq -r '.track_id // empty' "$task_json_path")"
  [[ -n "$declared_track_id" ]] ||
    workflow_fail "task.json does not name a track_id"
  configured_unit_root="$(
    jq -r --arg track_id "$declared_track_id" \
      '.tracks[] | select(.track_id == $track_id) | .unit_root // empty' \
      "$repository_profile_path"
  )"
  [[ -n "$configured_unit_root" ]] ||
    workflow_fail "profile has no approved unit_root for track: $declared_track_id"
  [[ "$experiment_directory" == "$configured_unit_root/$unit_id" ]] ||
    workflow_fail "experiment_directory is not directly under the track's unit_root"

  validate_outputs_stay_in_experiment_directory
}

# Every declared output belongs to the unit's own folder, and the two the compute
# job writes belong under its logs/ subdirectory, which the ignore rules cover.
validate_outputs_stay_in_experiment_directory() {
  local experiment_log_directory="$experiment_directory/logs"

  path_is_strictly_inside "$run_record_path" "$experiment_directory" ||
    workflow_fail "run record is outside the experiment directory"
  path_is_strictly_inside "$receipt_directory" "$experiment_directory" ||
    workflow_fail "receipt directory is outside the experiment directory"
  path_is_strictly_inside "$artifact_path" "$experiment_log_directory" ||
    workflow_fail "artifact path is outside the experiment logs directory"
  path_is_strictly_inside "$terminal_marker_path" "$experiment_log_directory" ||
    workflow_fail "terminal marker path is outside the experiment logs directory"
}

validate_bookkeeping_paths() {
  local bookkeeping_path
  local saw_run_record="false"
  local saw_receipt_directory="false"

  [[ ${#bookkeeping_paths[@]} -eq 2 ]] ||
    workflow_fail "bookkeeping_paths must contain exactly the run record and receipt directory"
  for bookkeeping_path in "${bookkeeping_paths[@]}"; do
    workflow_require_canonical_future_path "$bookkeeping_path" "bookkeeping path"
    if [[ "$bookkeeping_path" == "$run_record_path" ]]; then
      saw_run_record="true"
    elif [[ "$bookkeeping_path" == "$receipt_directory" ]]; then
      saw_receipt_directory="true"
    else
      workflow_fail "unexpected bookkeeping path: $bookkeeping_path"
    fi
  done
  [[ "$saw_run_record" == "true" && "$saw_receipt_directory" == "true" ]] ||
    workflow_fail "bookkeeping_paths contains a duplicate or missing authority"
}

validate_authority_bookkeeping_separation() {
  local authority_path
  local bookkeeping_path
  local execution_path

  for authority_path in "$launch_manifest_path" "$approved_plan_path" "$task_json_path"; do
    for bookkeeping_path in "$run_record_path" "$receipt_directory"; do
      if workflow_paths_overlap "$authority_path" "$bookkeeping_path"; then
        workflow_fail "authority and bookkeeping paths overlap: $authority_path, $bookkeeping_path"
      fi
    done
  done

  for execution_path in "${execution_paths[@]}"; do
    for bookkeeping_path in "$run_record_path" "$receipt_directory"; do
      if workflow_paths_overlap "$execution_path" "$bookkeeping_path"; then
        workflow_fail "execution and bookkeeping paths overlap: $execution_path, $bookkeeping_path"
      fi
    done
  done
}

validate_execution_paths_and_wrapper() {
  local execution_path

  workflow_require_canonical_existing_path "$configuration_path" "configuration"
  [[ -f "$configuration_path" ]] || workflow_fail "configuration_path is not a regular file"
  workflow_require_canonical_existing_path \
    "$terminal_marker_wrapper_path" "terminal-marker wrapper"
  [[ -x "$terminal_marker_wrapper_path" ]] ||
    workflow_fail "terminal-marker wrapper is not executable"
  for execution_path in "${execution_paths[@]}"; do
    workflow_require_canonical_existing_path "$execution_path" "execution path"
    workflow_path_is_inside "$execution_path" "$repository_root" ||
      workflow_fail "execution path is outside the repository: $execution_path"
    [[ "$execution_path" != "$repository_root" ]] ||
      workflow_fail "repository root is too broad to be an execution path"
    if workflow_paths_overlap "$execution_path" "$artifact_path"; then
      workflow_fail "execution path overlaps artifact path: $execution_path"
    fi
    if workflow_paths_overlap "$execution_path" "$terminal_marker_path"; then
      workflow_fail "execution path overlaps terminal marker path: $execution_path"
    fi
  done
  path_is_covered_by_execution "$configuration_path" ||
    workflow_fail "configuration_path is not covered by execution_paths"
}

path_is_covered_by_execution() {
  local candidate_path="$1"
  local execution_path

  for execution_path in "${execution_paths[@]}"; do
    if workflow_path_is_inside "$candidate_path" "$execution_path"; then
      return 0
    fi
  done
  return 1
}

# How many GPUs one Pragya node physically has. This is the one resource limit that
# is not queue policy, so it cannot be read from PBS and stays a constant here.
readonly MAXIMUM_GPUS_PER_NODE=8

validate_resource_request() {
  local project
  local select_value
  local cpu_count
  local minimum_free_gpu_mib

  project="$(jq -r '.project' <<<"$resources_json")"
  requested_queue="$(jq -r '.queue' <<<"$resources_json")"
  select_value="$(jq -r '.select' <<<"$resources_json")"
  requested_walltime="$(jq -r '.walltime' <<<"$resources_json")"

  [[ "$project" == "neural-operator.spons" ]] ||
    workflow_fail "resources.project is not the approved Pragya project"
  [[ "$requested_queue" == "standard" ]] || workflow_fail "resources.queue is not standard"
  [[ "$select_value" =~ ^1:ncpus=([0-9]+):ngpus=([0-9]+)$ ]] ||
    workflow_fail "resources.select must use 1:ncpus=N:ngpus=N"
  cpu_count="${BASH_REMATCH[1]}"
  requested_gpu_count="${BASH_REMATCH[2]}"
  ((10#$cpu_count >= 1)) || workflow_fail "resources.select must request at least one CPU"
  # The headroom gate is only emitted for a 1-7 GPU request, so a manifest that
  # declares it anywhere else would be silently ignored — reject that instead.
  minimum_free_gpu_mib="$(jq -r '.min_free_gpu_mib // empty' <<<"$resources_json")"
  if [[ -n "$minimum_free_gpu_mib" ]]; then
    ((10#$requested_gpu_count >= 1 && 10#$requested_gpu_count <= 7)) ||
      workflow_fail "resources.min_free_gpu_mib requires a 1-7 GPU request"
  fi
  [[ "$requested_walltime" =~ ^[0-9]{2}:[0-9]{2}:[0-9]{2}$ ]] ||
    workflow_fail "resources.walltime must use HH:MM:SS"
  ((10#${requested_walltime:3:2} < 60)) ||
    workflow_fail "resources.walltime has invalid minutes"
  ((10#${requested_walltime:6:2} < 60)) ||
    workflow_fail "resources.walltime has invalid seconds"
  # Called from here rather than from the orchestrator because it reads the three
  # request fields parsed just above; separating them would let a reorder break it.
  validate_resources_against_queue_policy
}

# Read the queue's own limits instead of duplicating numbers the cluster can change.
# `qsub` would reject a violation anyway, but it does so after the run record already
# carries a SUBMIT_INTENT, so catching it here keeps the record clean.
#
# This check fails closed. An unreadable policy means the ceilings below went
# unchecked, and silently skipping a ceiling is worse than refusing to submit.
validate_resources_against_queue_policy() {
  local minimum_gpus
  local maximum_walltime
  local requested_seconds
  local maximum_seconds

  capture_queue_policy
  minimum_gpus="$(read_queue_policy_field resources_min.ngpus)"
  maximum_walltime="$(read_queue_policy_field resources_max.walltime)"
  [[ "$minimum_gpus" =~ ^[0-9]+$ ]] ||
    workflow_fail "queue policy does not report resources_min.ngpus: $requested_queue"
  [[ "$maximum_walltime" =~ ^[0-9]+:[0-9]{2}:[0-9]{2}$ ]] ||
    workflow_fail "queue policy does not report resources_max.walltime: $requested_queue"

  ((10#$requested_gpu_count >= 10#$minimum_gpus)) ||
    workflow_fail "resources.select requests fewer than the queue minimum of $minimum_gpus GPUs"
  ((10#$requested_gpu_count <= MAXIMUM_GPUS_PER_NODE)) ||
    workflow_fail "resources.select requests more than $MAXIMUM_GPUS_PER_NODE GPUs, the node maximum"

  requested_seconds="$(convert_walltime_to_seconds "$requested_walltime")"
  maximum_seconds="$(convert_walltime_to_seconds "$maximum_walltime")"
  ((requested_seconds <= maximum_seconds)) ||
    workflow_fail "resources.walltime exceeds the queue maximum of $maximum_walltime"
}

capture_queue_policy() {
  queue_policy_text="$("$qstat_binary" -Qf "$requested_queue" 2>/dev/null)" ||
    workflow_fail "could not read queue policy: $requested_queue"
}

# One policy line looks like `    resources_max.walltime = 48:00:00`, so the value
# is the third field. Prints nothing when the queue does not report the field.
read_queue_policy_field() {
  local field_name="$1"

  awk -v field_name="$field_name" '
    $1 == field_name && $2 == "=" {
      print $3
      exit
    }
  ' <<<"$queue_policy_text"
}

# Hours are not fixed-width here: the request is HH:MM:SS, but a queue may report
# a ceiling such as 100:00:00, so both are split on the colon rather than sliced.
convert_walltime_to_seconds() {
  local walltime="$1"
  local hours
  local minutes
  local seconds

  IFS=':' read -r hours minutes seconds <<<"$walltime"
  printf '%s\n' "$((10#$hours * 3600 + 10#$minutes * 60 + 10#$seconds))"
}

validate_expected_hashes() {
  local actual_configuration_hash
  local actual_contract_digest

  actual_configuration_hash="$(workflow_sha256_prefixed "$configuration_path")"
  actual_contract_digest="$(workflow_contract_digest "$approved_plan_path")"
  [[ "$actual_configuration_hash" == "$expected_configuration_hash" ]] ||
    workflow_fail "configuration_hash does not match configuration_path"
  [[ "$actual_contract_digest" == "$approved_plan_hash" ]] ||
    workflow_fail "approved_plan_hash does not match the frozen contract bytes"
}

# Compact mode writes its implementation, diff, handoff, and outcome into the same
# file it froze, so that file must say where the frozen part ends. Without the
# marker the digest would cover the mutable sections too and no implemented compact
# unit could ever submit.
#
# The mode and the marker must agree exactly, in both directions. workflow_contract_digest
# honours a marker in whatever file it is given, so a full-mode contract that carries one
# would silently freeze only the bytes above it — less than the researcher approved. An
# unrecognised record_mode must not reach that state by defaulting to either behaviour.
validate_contract_marker_matches_record_mode() {
  local declared_record_mode

  declared_record_mode="$(jq -r '.record_mode // empty' "$task_json_path")"
  case "$declared_record_mode" in
    full)
      if workflow_contract_has_end_marker "$approved_plan_path"; then
        workflow_fail "full-mode contract carries a $WORKFLOW_CONTRACT_END_MARKER marker"
      fi
      ;;
    compact)
      workflow_contract_has_end_marker "$approved_plan_path" ||
        workflow_fail "compact-mode contract has no $WORKFLOW_CONTRACT_END_MARKER marker"
      ;;
    *)
      workflow_fail "task.json record_mode must be exactly full or compact"
      ;;
  esac
}

# The headings each mode's contract template must still carry at submission. They are
# the sections whose absence means a required field was never filled in — the structural
# half of "the contract is complete". Section headings that only introduce other sections
# are deliberately absent, because requiring them adds brittleness and proves nothing.
readonly FULL_CONTRACT_REQUIRED_HEADINGS=(
  '## Researcher ownership checksum'
  '## Frozen scientific contract'
  '## Approval'
  '## Smallest valid unit'
  '## Run matrix'
  '## Checks before submission'
  '## Preregistered branches'
  '## Budget and deadline rule'
  '## Implementation scope'
)

readonly COMPACT_CONTRACT_REQUIRED_HEADINGS=(
  '## Question'
  '## What changes'
  '## Run matrix'
  '## Decision rule'
  '## Budget and stopping'
  '## Reading the code'
)

# Template placeholders look like __UPPER_SNAKE__ and never survive a completed
# contract. Two underscores on both sides keeps this off ordinary prose and off
# lowercase identifiers such as __init__.
readonly CONTRACT_PLACEHOLDER_PATTERN='__[A-Z][A-Z0-9_]*__'

# A materialized contract can be structurally incomplete in two ways a hash cannot
# see: a required section was dropped when the plan was transferred into the mode's
# template, or a placeholder was left unfilled. Both are checkable; whether the
# science is any good is not, and stays the researcher's approval to give.
#
# Only the frozen bytes are checked. Compact mode's sections below the marker are
# written later by design, and its Outcome placeholders are still unfilled at
# submission time — reading them here would reject every compact unit.
validate_frozen_contract_is_complete() {
  local declared_record_mode
  local frozen_contract_text
  local required_headings
  local required_heading
  local heading_count
  local leftover_placeholder

  declared_record_mode="$(jq -r '.record_mode // empty' "$task_json_path")"
  if [[ "$declared_record_mode" == "full" ]]; then
    required_headings=("${FULL_CONTRACT_REQUIRED_HEADINGS[@]}")
  else
    required_headings=("${COMPACT_CONTRACT_REQUIRED_HEADINGS[@]}")
  fi
  frozen_contract_text="$(workflow_frozen_contract_lines "$approved_plan_path")"

  # Exactly one, not at least one: a duplicated heading means two sections disagree
  # about which one the approval covers.
  for required_heading in "${required_headings[@]}"; do
    heading_count="$(grep -c -x -F -- "$required_heading" <<<"$frozen_contract_text" || true)"
    [[ "$heading_count" -eq 1 ]] ||
      workflow_fail "frozen contract needs exactly one '$required_heading' heading, found $heading_count"
  done

  leftover_placeholder="$(
    grep -o -m 1 -E -- "$CONTRACT_PLACEHOLDER_PATTERN" <<<"$frozen_contract_text" || true
  )"
  [[ -z "$leftover_placeholder" ]] ||
    workflow_fail "frozen contract still has the unfilled template placeholder $leftover_placeholder"
}

validate_git_identity() {
  local resolved_git_root

  resolved_git_root="$(git -C "$repository_root" rev-parse --show-toplevel 2>/dev/null || true)"
  [[ "$resolved_git_root" == "$repository_root" ]] ||
    workflow_fail "repository_root is not the Git worktree root"
  git -C "$repository_root" cat-file -e "${implementation_commit}^{commit}" 2>/dev/null ||
    workflow_fail "implementation_commit does not identify a repository commit"
  submission_head="$(git -C "$repository_root" rev-parse HEAD 2>/dev/null || true)"
  git -C "$repository_root" merge-base --is-ancestor "$implementation_commit" "$submission_head" ||
    workflow_fail "implementation_commit is not an ancestor of submission HEAD"
}

validate_authority_files_are_tracked_and_clean() {
  local authority_path
  local relative_path
  local literal_pathspec
  local dirty_status

  for authority_path in "$launch_manifest_path" "$approved_plan_path" "$task_json_path"; do
    [[ -f "$authority_path" ]] || workflow_fail "authority path is not a file: $authority_path"
    relative_path="$(workflow_repository_relative_path "$authority_path" "$repository_root")"
    literal_pathspec="$(workflow_literal_pathspec "$relative_path")"
    git -C "$repository_root" ls-files --error-unmatch -- "$literal_pathspec" >/dev/null 2>&1 ||
      workflow_fail "authority path is not tracked: $authority_path"
    dirty_status="$(
      git -C "$repository_root" status --porcelain=v1 --untracked-files=all -- "$literal_pathspec"
    )"
    [[ -z "$dirty_status" ]] || workflow_fail "authority path is not clean: $authority_path"
  done
}

validate_execution_paths_against_commit() {
  local execution_path
  local relative_path
  local literal_pathspec
  local dirty_status

  for execution_path in "${execution_paths[@]}"; do
    relative_path="$(workflow_repository_relative_path "$execution_path" "$repository_root")"
    literal_pathspec="$(workflow_literal_pathspec "$relative_path")"
    git -C "$repository_root" cat-file -e "${implementation_commit}:${relative_path}" 2>/dev/null ||
      workflow_fail "execution path does not exist in implementation_commit: $execution_path"
    git -C "$repository_root" diff --quiet \
      "$implementation_commit" "$submission_head" -- "$literal_pathspec" ||
      workflow_fail "execution path differs from implementation_commit: $execution_path"
    dirty_status="$(
      git -C "$repository_root" status --porcelain=v1 --untracked-files=all \
        --ignored=matching -- "$literal_pathspec"
    )"
    [[ -z "$dirty_status" ]] ||
      workflow_fail "execution path is modified, staged, untracked, or ignored: $execution_path"
  done
}

# task.json is a submission authority: it is the only record that knows whether a
# review the researcher invoked is still blocking. It never requires a review to
# exist — an empty reviews[] is the common case and passes.
#
# Every review field is required explicitly. A missing resolution_status must not
# pass: null != "OPEN" is true in jq, so a shape-free check would wave through the
# exact case this validator exists for.
validate_task_state_permits_submission() {
  local plan_relative_path
  local manifest_relative_path

  # The task record must be the unit's own, not a copy parked somewhere convenient.
  # Its existence was established in validate_authority_and_output_paths.
  [[ -f "$task_json_path" ]] || workflow_fail "task_json_path is not a regular file"
  [[ "$task_json_path" == "$experiment_directory/task.json" ]] ||
    workflow_fail "task_json_path must be <experiment_directory>/task.json"

  plan_relative_path="$(workflow_repository_relative_path "$approved_plan_path" "$repository_root")"
  manifest_relative_path="$(workflow_repository_relative_path "$launch_manifest_path" "$repository_root")"

  jq -e \
    --arg unit_id "$unit_id" \
    --arg plan_relative "$plan_relative_path" \
    --arg manifest_relative "$manifest_relative_path" \
    --arg implementation_commit "$implementation_commit" \
    --arg approved_plan_hash "$approved_plan_hash" '
    def safe_text:
      type == "string"
      and length > 0
      and (explode | all(. >= 32 and . != 127));
    .schema_version == 2
    and .state == "RUN_READY"
    and .unit_id == $unit_id
    and .paths.plan == $plan_relative
    and .paths.launch_manifest == $manifest_relative
    and .implementation_commit == $implementation_commit
    and .approved_plan_hash == $approved_plan_hash
    # RUN_READY alone never proves the unit is submittable. An open blocker and a
    # never-run wrong-behavior check both leave the state at RUN_READY, so both are
    # required explicitly here rather than assumed from it.
    and .blocker == null
    and (.verification | type == "object")
    and (.verification | keys | sort)
      == ["command", "evidence_path", "hostname", "pbs_job_id", "status"]
    and .verification.status == "PASS"
    and (.verification.command | safe_text)
    # A hostname and a PBS job ID have shapes. Accepting any non-empty string here
    # lets "ran it on my laptop" satisfy the compute-node requirement, and the
    # login check is only as good as the field it reads.
    and (.verification.hostname | safe_text and test("^[A-Za-z0-9][A-Za-z0-9._-]*$"))
    and (.verification.hostname | test("login") | not)
    and (.verification.pbs_job_id | safe_text and test("^[0-9]+([.][A-Za-z0-9._-]+)?$"))
    # Repository-relative, no traversal, no empty or "." segment. The file itself is
    # required to exist by validate_verification_evidence_file below.
    and (.verification.evidence_path
      | safe_text
      and startswith("/") == false
      and (split("/") | all(. != ".." and . != "." and . != "")))
    # The unit must declare the lane it implemented in. An empty list would make
    # the path-restricted review diff empty and the lane check vacuous, so a unit
    # that reached RUN_READY without declaring one is rejected rather than waved
    # through as "owns nothing".
    and (.owned_paths | type == "array" and length > 0)
    and all(.owned_paths[];
      safe_text
      and startswith("/") == false
      and (split("/") | all(. != ".." and . != "." and . != "")))
    and (.reviews | type == "array")
    and all(.reviews[];
      (keys | sort) == ["gate", "invoked_at", "record_path", "resolution_record_path",
                        "resolution_status", "resolved_at", "status"]
      and (.gate | type == "string" and test("^G[123]$"))
      and (.status | type == "string" and test("^(PASS|PASS_WITH_FINDINGS|BLOCKED)$"))
      and (.resolution_status
        | type == "string" and test("^(OPEN|REMEDIED|ACCEPTED)$"))
      and (.record_path | type == "string" and startswith("/") == false)
      and (.invoked_at | type == "string")
      # A resolution that claims to be settled must say when, and point at the evidence.
      and (if .resolution_status == "OPEN"
           then .resolved_at == null and .resolution_record_path == null
           else (.resolved_at | type == "string")
                and (.resolution_record_path | type == "string")
           end)
      and (.status != "BLOCKED" or .resolution_status != "OPEN"))
  ' "$task_json_path" >/dev/null ||
    workflow_fail "task.json does not permit submission: identity, state, blocker, verification evidence, or an unresolved blocked review"
  validate_verification_evidence_file
}

# A verification record that names a file nobody can open is not evidence. The jq
# predicate above proves the path is repository-relative and traversal-free; this
# proves the file is really there, inside the repository, and readable.
validate_verification_evidence_file() {
  local declared_evidence_path
  local resolved_evidence_path

  declared_evidence_path="$(jq -r '.verification.evidence_path' "$task_json_path")"
  resolved_evidence_path="$repository_root/$declared_evidence_path"
  workflow_require_canonical_existing_path "$resolved_evidence_path" "verification evidence"
  workflow_path_is_inside "$resolved_evidence_path" "$repository_root" ||
    workflow_fail "verification evidence is outside the repository: $declared_evidence_path"
  [[ -f "$resolved_evidence_path" ]] ||
    workflow_fail "verification evidence is not a regular file: $declared_evidence_path"
}

# Turns "execution path differs from implementation_commit" into a report that
# names the unit responsible.
#
# This blocks rather than warns: a violated lane means the frozen review diff and
# the code about to run disagree about whose work this is, and that disagreement
# is exactly what a reviewer cannot see. check_lane.sh exits 1 on a violation and
# 2 when it cannot run; both stop the submission.
validate_unit_lane() {
  local lane_report

  lane_report="$("$SCRIPT_DIRECTORY/check_lane.sh" "$task_json_path" 2>&1)" ||
    workflow_fail "lane check refused this submission:
$lane_report"
}

validate_all_submission_inputs() {
  validate_workflow_installation_and_profile
  validate_authority_and_output_paths
  validate_execution_paths_and_wrapper
  validate_resource_request
  validate_contract_marker_matches_record_mode
  validate_expected_hashes
  # Runs after the digest so an edited contract is reported as a changed hash rather
  # than as whatever section the edit happened to disturb.
  validate_frozen_contract_is_complete
  validate_git_identity
  validate_authority_files_are_tracked_and_clean
  # Runs after the tracked-and-clean check so a task record that is missing,
  # untracked, or dirty is reported as exactly that rather than as bad content.
  validate_task_state_permits_submission
  validate_execution_paths_against_commit
  # Runs last so a plain byte mismatch on an execution path is reported as itself,
  # and the lane report is reserved for saying which other unit caused one.
  validate_unit_lane
}

recheck_frozen_inputs_before_snapshot() {
  local current_head

  current_head="$(git -C "$repository_root" rev-parse HEAD 2>/dev/null || true)"
  [[ "$current_head" == "$submission_head" ]] ||
    workflow_fail "submission HEAD changed before PBS snapshot"
  validate_workflow_installation_and_profile
  validate_contract_marker_matches_record_mode
  validate_expected_hashes
  validate_frozen_contract_is_complete
  validate_authority_files_are_tracked_and_clean
  validate_execution_paths_against_commit
}

select_pbs_binaries() {
  if [[ "${RESEARCH_WORKFLOW_TEST_MODE:-0}" == "1" ]]; then
    qsub_binary="${RESEARCH_WORKFLOW_QSUB_BIN:-}"
    qstat_binary="${RESEARCH_WORKFLOW_QSTAT_BIN:-}"
    workflow_require_canonical_existing_path "$qsub_binary" "test qsub binary"
    workflow_require_canonical_existing_path "$qstat_binary" "test qstat binary"
    [[ "$qsub_binary" == /tmp/* && "$qstat_binary" == /tmp/* ]] ||
      workflow_fail "test qsub and qstat realpaths must be under /tmp"
    [[ -x "$qsub_binary" && -x "$qstat_binary" ]] ||
      workflow_fail "test qsub and qstat binaries must be executable"
    return
  fi

  if [[ -n "${RESEARCH_WORKFLOW_QSUB_BIN:-}" || -n "${RESEARCH_WORKFLOW_QSTAT_BIN:-}" ]]; then
    workflow_fail "PBS binary overrides require RESEARCH_WORKFLOW_TEST_MODE=1"
  fi
  qsub_binary="$(command -v qsub 2>/dev/null || true)"
  qstat_binary="$(command -v qstat 2>/dev/null || true)"
  [[ -n "$qsub_binary" && -x "$qsub_binary" ]] || workflow_fail "qsub is unavailable"
  [[ -n "$qstat_binary" && -x "$qstat_binary" ]] || workflow_fail "qstat is unavailable"
}
