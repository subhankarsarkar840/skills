#!/usr/bin/env bash
set -euo pipefail

# Print the digest that `task.json.approved_plan_hash` must equal for one PLAN.md.
#
# The digest is the SHA-256 of the whole file. The front door calls this at
# approval and after every plan amendment, and check 1 of check_unit.sh calls
# the same function, so the two can never disagree about which bytes were
# approved. Do not compute this hash by hand.
#
# Usage:
#   contract_digest.sh ABSOLUTE_PLAN_PATH

readonly WORKFLOW_PROGRAM_NAME="contract-digest"
readonly SCRIPT_DIRECTORY="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"

# shellcheck source=lib/workflow_common.sh
source "$SCRIPT_DIRECTORY/lib/workflow_common.sh"

usage() {
  printf '%s\n' \
    "Usage: contract_digest.sh ABSOLUTE_PLAN_PATH" \
    "" \
    "Prints sha256:<hex> over the whole file."
}

[[ $# -eq 1 ]] || {
  usage >&2
  exit 2
}

contract_path="$1"
workflow_require_canonical_existing_path "$contract_path" "plan"
[[ -f "$contract_path" ]] || workflow_fail "plan is not a regular file"

workflow_contract_digest "$contract_path"
