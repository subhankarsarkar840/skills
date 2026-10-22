#!/usr/bin/env bash
set -euo pipefail

# Run one analyst for one round and save its round file.
#
# Both analysts start through the launcher that skill `review-gate` uses, in its
# `explore` pass: full read and write access, and their own PBS jobs. So the
# facilitator may be any main agent, Claude, codex or kimi, and both analysts
# have the same access.
#
# This does not go through the `advisor` agent, although `advisor` reaches the
# same GPT model. `advisor` is a consultant: its contract requires the caller to
# supply the options, the constraints and its own leaning. A /discuss packet has
# none of those by design, because the facilitator holds no position.
#
# Usage:
#   launch_analyst.sh ANALYST PACKET_FILE ROUND_FILE EFFORT
#
#   ANALYST  claude | gpt
#   EFFORT   low | medium | high

readonly PROGRAM_NAME="discuss-analyst"
readonly SCRIPTS_DIRECTORY="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly REVIEWER_LAUNCHER="$HOME/skills/review-gate/scripts/run_reviewer.sh"

fail() {
  printf '%s: %s\n' "$PROGRAM_NAME" "$1" >&2
  exit 2
}

[[ $# -eq 4 ]] || {
  printf '%s\n' "Usage: launch_analyst.sh <claude|gpt> PACKET_FILE ROUND_FILE <low|medium|high>" >&2
  exit 2
}

analyst="$1"
packet_file="$2"
round_file="$3"
effort="$4"

# The launcher checks the effort and the family too; these checks repeat the
# two that must fail before anything is created.
case "$analyst" in
  claude | gpt) : ;;
  *) fail "analyst must be claude or gpt, got '$analyst'" ;;
esac
[[ -f "$packet_file" ]] || fail "packet file does not exist: $packet_file"
[[ -x "$REVIEWER_LAUNCHER" ]] || fail "reviewer launcher is missing: $REVIEWER_LAUNCHER"

# Each analyst gets its own scratch, so two analysts running in parallel never
# share a raw answer file.
REVIEW_SCRATCH="$(mktemp -d "/tmp/discuss-$analyst.XXXXXX")"
export REVIEW_SCRATCH
raw_answer_file="$REVIEW_SCRATCH/answer.md"

bash "$REVIEWER_LAUNCHER" "$analyst" explore "$packet_file" "$raw_answer_file" "$effort"
bash "$SCRIPTS_DIRECTORY/save_round_file.sh" "$raw_answer_file" "$round_file"
