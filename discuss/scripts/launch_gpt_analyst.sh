#!/usr/bin/env bash
set -euo pipefail

# Run the GPT analyst for one round and save its round file.
#
# This deliberately does not use the `advisor` agent, even though both reach the
# same model. `advisor` is a consultant: its contract requires the caller to
# supply the options, the constraints, and its own leaning, and it refuses a
# question file missing any of them. A /discuss round-1 packet has none of those
# by design — the facilitator holds no position, and framing the options for an
# analyst is exactly the curation a sealed round exists to prevent. So this
# borrows `advisor`'s containment, which is the reusable part, and not its
# packet contract.
#
# Usage:
#   launch_gpt_analyst.sh PACKET_FILE ROUND_FILE EFFORT

readonly PROGRAM_NAME="discuss-gpt-analyst"
readonly SANDBOX_LAUNCHER="$HOME/skills/review-gate/scripts/review_sandbox.sh"
readonly SCRIPTS_DIRECTORY="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly RESPONSE_TIMEOUT_SECONDS=900

fail() {
  printf '%s: %s\n' "$PROGRAM_NAME" "$1" >&2
  exit 2
}

# The effort ceiling lives in code rather than prose because it is a cost rule,
# and a facilitator improvising one round at `xhigh` is expensive and silent.
# `low` is accepted because a researcher who asks for a cheap deliberation must
# get one: silently upgrading them to `medium` spends their money on a tier they
# declined.
validate_arguments() {
  [[ -f "$packet_file" ]] || fail "packet file does not exist: $packet_file"

  case "$effort" in
    low | medium | high) : ;;
    *) fail "effort must be low, medium or high; xhigh, max and ultra are never permitted" ;;
  esac

  [[ -x "$SANDBOX_LAUNCHER" ]] || fail "sandbox launcher is missing: $SANDBOX_LAUNCHER"
  command -v bwrap > /dev/null ||
    fail "bwrap is missing, so the analyst cannot be contained; do not run it uncontained"
  command -v codex > /dev/null || fail "codex is not on PATH"
}

# `readonly` mode mounts the repository read-only and shadows every Python
# interpreter, so the analyst can read the tree, cannot change it, and cannot
# start compute on a login node.
run_analyst_in_sandbox() {
  REVIEW_SCRATCH="$(mktemp -d /tmp/discuss-gpt.XXXXXX)"
  export REVIEW_SCRATCH
  raw_answer_file="$REVIEW_SCRATCH/answer.md"

  bash "$SANDBOX_LAUNCHER" readonly -- \
    timeout "$RESPONSE_TIMEOUT_SECONDS" \
    codex exec -s read-only -m gpt-5.6-sol \
    -c model_reasoning_effort="$effort" \
    -o "$raw_answer_file" - < "$packet_file"

  [[ -s "$raw_answer_file" ]] ||
    fail "the analyst returned nothing; scratch kept at $REVIEW_SCRATCH"
}

[[ $# -eq 3 ]] || {
  printf '%s\n' "Usage: launch_gpt_analyst.sh PACKET_FILE ROUND_FILE EFFORT" >&2
  exit 2
}

packet_file="$1"
round_file="$2"
effort="$3"

validate_arguments
run_analyst_in_sandbox
bash "$SCRIPTS_DIRECTORY/save_round_file.sh" "$raw_answer_file" "$round_file"
