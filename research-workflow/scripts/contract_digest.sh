#!/usr/bin/env bash
set -euo pipefail

# Print the digest that `task.json.approved_plan_hash` must equal for one contract.
#
# The front door calls this at approval and the submission helper calls the same
# function again before qsub, so the two can never disagree about which bytes were
# frozen. Do not compute this hash by hand.
#
# Usage:
#   contract_digest.sh ABSOLUTE_CONTRACT_PATH

readonly WORKFLOW_PROGRAM_NAME="contract-digest"
readonly SCRIPT_DIRECTORY="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"

# shellcheck source=lib/workflow_common.sh
source "$SCRIPT_DIRECTORY/lib/workflow_common.sh"

usage() {
  printf '%s\n' \
    "Usage: contract_digest.sh ABSOLUTE_CONTRACT_PATH" \
    "" \
    "Prints sha256:<hex> over the frozen contract bytes." \
    "With a <!-- contract:end --> marker, only the bytes above it are frozen." \
    "Without one, the whole file is frozen."
}

[[ $# -eq 1 ]] || {
  usage >&2
  exit 2
}

contract_path="$1"
workflow_require_canonical_existing_path "$contract_path" "contract"
[[ -f "$contract_path" ]] || workflow_fail "contract is not a regular file"

workflow_contract_digest "$contract_path"
