#!/usr/bin/env bash
set -euo pipefail

readonly WORKFLOW_PROGRAM_NAME="submit-run"
readonly SCRIPT_DIRECTORY="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
readonly workflow_skill_root="$(cd "$SCRIPT_DIRECTORY/.." && pwd -P)"

# shellcheck source=lib/workflow_common.sh
source "$SCRIPT_DIRECTORY/lib/workflow_common.sh"
# shellcheck source=lib/submit_validation.sh
source "$SCRIPT_DIRECTORY/lib/submit_validation.sh"
# shellcheck source=lib/submit_records.sh
source "$SCRIPT_DIRECTORY/lib/submit_records.sh"

usage() {
  printf '%s\n' \
    "Usage: submit_run.sh ABSOLUTE_LAUNCH_MANIFEST_PATH CELL_ID" \
    "" \
    "The installed compatibility manifest owns the allowed repository profile." \
    "The launch manifest owns command argv, hashes, resources, environment, and" \
    "working directory; the whole PBS file is generated from it." \
    "This helper executes only qstat and qsub; the PBS job executes command argv."
}

require_submission_commands() {
  local required_command

  for required_command in awk flock git jq mktemp realpath sha256sum; do
    command -v "$required_command" >/dev/null 2>&1 ||
      workflow_fail "required command is unavailable: $required_command"
  done
}

parse_submission_arguments() {
  [[ $# -eq 2 ]] || {
    usage >&2
    exit 2
  }

  launch_manifest_path="$1"
  cell_id="$2"
  workflow_require_canonical_existing_path "$launch_manifest_path" "launch manifest"
  [[ "$cell_id" =~ ^[A-Za-z0-9._-]+$ ]] ||
    workflow_fail "cell ID may use only letters, numbers, dot, underscore, and hyphen"
}

prepare_validated_submission() {
  # Resolving qstat first: the resource check reads the queue's own limits from it.
  select_pbs_binaries
  validate_launch_manifest_shape
  load_selected_manifest_cell
  validate_all_submission_inputs
  prepare_submission_receipt_paths
  capture_queue_state
}

freeze_and_register_submission() {
  # Recheck every mutable authority immediately before generating the PBS bytes.
  recheck_frozen_inputs_before_snapshot
  write_generated_pbs_script
  build_submit_intent_cell_record
  write_submit_intent_under_lock
}

submit_registered_script() {
  submit_generated_pbs_script
  parse_and_record_qsub_result
}

require_submission_commands
parse_submission_arguments "$@"
prepare_validated_submission
freeze_and_register_submission
submit_registered_script
