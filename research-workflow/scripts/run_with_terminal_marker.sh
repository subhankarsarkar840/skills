#!/usr/bin/env bash
set -euo pipefail

readonly WORKFLOW_PROGRAM_NAME="terminal-marker"
readonly SCRIPT_DIRECTORY="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"

# shellcheck source=lib/workflow_common.sh
source "$SCRIPT_DIRECTORY/lib/workflow_common.sh"

usage() {
  printf '%s\n' \
    "Usage:" \
    "  run_with_terminal_marker.sh --marker ABSOLUTE_PATH \\" \
    "    --repository-root ABSOLUTE_PATH --commit SHA --submission-head SHA \\" \
    "    --unit-id ID --cell-id ID --working-directory ABSOLUTE_PATH \\" \
    "    --execution-path ABSOLUTE_PATH [--execution-path ABSOLUTE_PATH ...] \\" \
    "    -- command [args ...]"
}

parse_marker_arguments() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --marker|--repository-root|--commit|--submission-head|--unit-id|--cell-id|--working-directory)
        [[ $# -ge 2 ]] || workflow_fail "$1 requires a value"
        assign_marker_option "$1" "$2"
        shift 2
        ;;
      --execution-path)
        [[ $# -ge 2 ]] || workflow_fail "--execution-path requires a value"
        execution_paths+=("$2")
        shift 2
        ;;
      --)
        shift
        command_argv=("$@")
        break
        ;;
      --help)
        usage
        exit 0
        ;;
      *)
        workflow_fail "unknown argument: $1"
        ;;
    esac
  done
}

assign_marker_option() {
  local option_name="$1"
  local option_value="$2"

  case "$option_name" in
    --marker) marker_path="$option_value" ;;
    --repository-root) repository_root="$option_value" ;;
    --commit) implementation_commit="$option_value" ;;
    --submission-head) expected_submission_head="$option_value" ;;
    --unit-id) unit_id="$option_value" ;;
    --cell-id) cell_id="$option_value" ;;
    --working-directory) working_directory="$option_value" ;;
  esac
}

validate_marker_arguments() {
  [[ -n "$marker_path" && -n "$repository_root" && -n "$implementation_commit" ]] ||
    workflow_fail "marker, repository root, and implementation commit are required"
  [[ -n "$expected_submission_head" && -n "$unit_id" && -n "$cell_id" ]] ||
    workflow_fail "submission HEAD, unit ID, and cell ID are required"
  [[ -n "$working_directory" && ${#execution_paths[@]} -gt 0 && ${#command_argv[@]} -gt 0 ]] ||
    workflow_fail "working directory, execution path, and command argv are required"
  [[ "$unit_id" =~ ^[A-Za-z0-9._-]+$ && "$cell_id" =~ ^[A-Za-z0-9._-]+$ ]] ||
    workflow_fail "unit and cell IDs contain an unsafe character"
  [[ "$implementation_commit" =~ ^[0-9a-f]{40,64}$ ]] ||
    workflow_fail "implementation commit is not a full hexadecimal commit ID"
  [[ "$expected_submission_head" =~ ^[0-9a-f]{40,64}$ ]] ||
    workflow_fail "submission HEAD is not a full hexadecimal commit ID"
}

validate_marker_paths() {
  local execution_path

  workflow_require_canonical_existing_path "$repository_root" "repository root"
  workflow_require_canonical_future_path "$marker_path" "terminal marker"
  workflow_require_canonical_existing_path "$working_directory" "working directory"
  [[ -d "$working_directory" ]] || workflow_fail "working directory is not a directory"
  workflow_path_is_inside "$marker_path" "$repository_root" ||
    workflow_fail "terminal marker is outside the repository"
  workflow_path_is_inside "$working_directory" "$repository_root" ||
    workflow_fail "working directory is outside the repository"

  for execution_path in "${execution_paths[@]}"; do
    workflow_require_canonical_existing_path "$execution_path" "execution path"
    workflow_path_is_inside "$execution_path" "$repository_root" ||
      workflow_fail "execution path is outside the repository: $execution_path"
    [[ "$execution_path" != "$repository_root" ]] ||
      workflow_fail "repository root is too broad to be an execution path"
    if workflow_paths_overlap "$marker_path" "$execution_path"; then
      workflow_fail "terminal marker overlaps an execution path"
    fi
  done
}

cleanup_marker_temporary_file() {
  if [[ -n "${marker_temporary_path:-}" && -e "$marker_temporary_path" ]]; then
    rm -f "$marker_temporary_path"
  fi
}

handle_marker_signal() {
  cleanup_marker_temporary_file
  exit 125
}

initialize_marker_temporary_file() {
  local marker_directory

  [[ ! -e "$marker_path" ]] || workflow_fail "terminal marker already exists; refusing to overwrite it"
  marker_directory="$(dirname "$marker_path")"
  mkdir -p "$marker_directory"
  marker_temporary_path="$(mktemp "${marker_path}.tmp.XXXXXX")"
  printf '{"preflight":true}\n' > "$marker_temporary_path"
  workflow_sync_path_if_supported "$marker_temporary_path"
  trap cleanup_marker_temporary_file EXIT
  trap handle_marker_signal INT TERM
}

build_execution_paths_json() {
  local execution_path

  execution_paths_json='[]'
  for execution_path in "${execution_paths[@]}"; do
    execution_paths_json="$(
      jq -c --arg execution_path "$execution_path" '. + [$execution_path]' <<<"$execution_paths_json"
    )"
  done
}

write_and_publish_terminal_marker() {
  local status="$1"
  local exit_status="$2"
  local failure_reason="$3"
  local finished_at

  finished_at="$(workflow_utc_timestamp)"
  build_execution_paths_json
  jq -n \
    --arg unit_id "$unit_id" \
    --arg cell_id "$cell_id" \
    --arg status "$status" \
    --argjson exit_status "$exit_status" \
    --arg started_at "$started_at" \
    --arg finished_at "$finished_at" \
    --arg hostname "$node_hostname" \
    --arg pbs_job_id "$pbs_job_id" \
    --arg implementation_commit "$implementation_commit" \
    --arg submission_head "$expected_submission_head" \
    --arg working_directory "$working_directory" \
    --argjson execution_paths "$execution_paths_json" \
    --arg failure_reason "$failure_reason" '
    {
      schema_version: 1,
      unit_id: $unit_id,
      cell_id: $cell_id,
      status: $status,
      exit_status: $exit_status,
      started_at: $started_at,
      finished_at: $finished_at,
      hostname: $hostname,
      pbs_job_id: $pbs_job_id,
      implementation_commit: $implementation_commit,
      submission_head: $submission_head,
      working_directory: $working_directory,
      execution_paths: $execution_paths,
      failure_reason: (if $failure_reason == "" then null else $failure_reason end)
    }
  ' > "$marker_temporary_path"
  workflow_sync_path_if_supported "$marker_temporary_path"

  if ! ln "$marker_temporary_path" "$marker_path"; then
    printf 'terminal-marker: marker appeared before no-clobber publication: %s\n' "$marker_path" >&2
    return 1
  fi
  rm -f "$marker_temporary_path"
  marker_temporary_path=""
  workflow_sync_path_if_supported "$(dirname "$marker_path")"
}

fail_with_terminal_marker() {
  local failure_reason="$1"

  printf 'terminal-marker: %s\n' "$failure_reason" >&2
  write_and_publish_terminal_marker "FAILED" 125 "$failure_reason" || true
  exit 125
}

validate_real_and_test_hostname() {
  real_node_hostname="$(/bin/hostname)"
  node_hostname="$real_node_hostname"
  if [[ "${real_node_hostname,,}" == *login* ]]; then
    fail_with_terminal_marker "refusing to execute on real login node: $real_node_hostname"
  fi

  if [[ "${RESEARCH_WORKFLOW_TEST_MODE:-0}" == "1" ]]; then
    [[ "$repository_root" == /tmp/* && "$marker_path" == /tmp/* ]] ||
      fail_with_terminal_marker "test mode is restricted to temporary repositories and markers"
    node_hostname="${RESEARCH_WORKFLOW_TEST_HOSTNAME:-}"
    [[ -n "$node_hostname" ]] ||
      fail_with_terminal_marker "test mode requires RESEARCH_WORKFLOW_TEST_HOSTNAME"
    if [[ "${node_hostname,,}" == *login* ]]; then
      fail_with_terminal_marker "test hostname represents a login node: $node_hostname"
    fi
  elif [[ -n "${RESEARCH_WORKFLOW_TEST_HOSTNAME:-}" ]]; then
    fail_with_terminal_marker "test hostname override requires RESEARCH_WORKFLOW_TEST_MODE=1"
  fi
}

validate_job_git_identity() {
  local resolved_git_root
  local current_head

  pbs_job_id="${PBS_JOBID:-}"
  [[ -n "$pbs_job_id" ]] ||
    fail_with_terminal_marker "PBS_JOBID is empty; this is not a verified PBS allocation"
  [[ "$pbs_job_id" =~ ^[0-9]+([.][A-Za-z0-9._-]+)?$ ]] ||
    fail_with_terminal_marker "PBS_JOBID is not one valid PBS job ID"
  [[ -n "${RESEARCH_WORKFLOW_SUBMISSION_HEAD:-}" ]] ||
    fail_with_terminal_marker "RESEARCH_WORKFLOW_SUBMISSION_HEAD is empty"
  if [[ "${RESEARCH_WORKFLOW_SUBMISSION_HEAD}" != "$expected_submission_head" ]]; then
    fail_with_terminal_marker "PBS submission-head environment differs from wrapper argument"
  fi

  resolved_git_root="$(git -C "$repository_root" rev-parse --show-toplevel 2>/dev/null || true)"
  [[ "$resolved_git_root" == "$repository_root" ]] ||
    fail_with_terminal_marker "repository root does not match the Git worktree root"
  git -C "$repository_root" cat-file -e "${implementation_commit}^{commit}" 2>/dev/null ||
    fail_with_terminal_marker "implementation commit does not exist in this repository"
  current_head="$(git -C "$repository_root" rev-parse HEAD 2>/dev/null || true)"
  [[ "$current_head" == "$expected_submission_head" ]] ||
    fail_with_terminal_marker "job Git HEAD differs from the recorded submission HEAD"
  git -C "$repository_root" merge-base --is-ancestor \
    "$implementation_commit" "$expected_submission_head" ||
    fail_with_terminal_marker "implementation commit is not an ancestor of submission HEAD"
}

validate_job_execution_paths() {
  local execution_path
  local relative_path
  local literal_pathspec
  local dirty_status

  for execution_path in "${execution_paths[@]}"; do
    relative_path="$(workflow_repository_relative_path "$execution_path" "$repository_root")"
    literal_pathspec="$(workflow_literal_pathspec "$relative_path")"
    git -C "$repository_root" cat-file -e \
      "${implementation_commit}:${relative_path}" 2>/dev/null ||
      fail_with_terminal_marker "execution path is absent from implementation commit: $execution_path"
    git -C "$repository_root" diff --quiet \
      "$implementation_commit" "$expected_submission_head" -- "$literal_pathspec" ||
      fail_with_terminal_marker "execution path differs from implementation commit: $execution_path"
    dirty_status="$(
      git -C "$repository_root" status --porcelain=v1 --untracked-files=all \
        --ignored=matching -- "$literal_pathspec"
    )"
    [[ -z "$dirty_status" ]] ||
      fail_with_terminal_marker "execution path is modified, staged, untracked, or ignored: $execution_path"
  done
}

execute_registered_command() {
  if ! cd "$working_directory"; then
    fail_with_terminal_marker "working directory disappeared before command execution"
  fi
  set +e
  "${command_argv[@]}"
  command_exit_status=$?
  set -e

  if [[ "$command_exit_status" -eq 0 ]]; then
    write_and_publish_terminal_marker "SUCCEEDED" "$command_exit_status" "" || exit 125
  else
    write_and_publish_terminal_marker \
      "FAILED" "$command_exit_status" "command exited nonzero" || exit 125
  fi
  exit "$command_exit_status"
}

marker_path=""
repository_root=""
implementation_commit=""
expected_submission_head=""
unit_id=""
cell_id=""
working_directory=""
execution_paths=()
command_argv=()
marker_temporary_path=""
node_hostname="unknown"
pbs_job_id="${PBS_JOBID:-}"
started_at="$(workflow_utc_timestamp)"

for required_command in git jq mktemp realpath sha256sum; do
  command -v "$required_command" >/dev/null 2>&1 ||
    workflow_fail "required command is unavailable: $required_command"
done

parse_marker_arguments "$@"
validate_marker_arguments
validate_marker_paths
initialize_marker_temporary_file
validate_real_and_test_hostname
validate_job_git_identity
validate_job_execution_paths
execute_registered_command
