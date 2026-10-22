#!/usr/bin/env bash
set -euo pipefail

# Turn an analyst's answer into a validated round file.
#
# No analyst writes its own round file. Each returns one JSON object as its whole
# answer and the facilitator saves it here, so the ledger never holds a file that
# an analyst could still change after the round ended.
#
# The answer is staged and checked under /tmp and only moved into place once it
# is a complete round file. A rejected answer therefore never leaves anything at
# the round-file path for a later merge to pick up as real.
#
# Usage:
#   save_round_file.sh RAW_ANSWER_FILE ROUND_FILE

readonly PROGRAM_NAME="discuss-round-file"

fail() {
  printf '%s: %s\n' "$PROGRAM_NAME" "$1" >&2
  exit 2
}

# A model asked for bare JSON usually wraps it in a fence anyway. This takes the
# text between the first fence and the next one. A `sed` range cannot: ranges
# restart, so a second fenced block later in the answer would be concatenated
# onto the first.
extract_json_object() {
  if ! grep -q '^```' "$raw_answer_file"; then
    cp "$raw_answer_file" "$staged_round_file"
    return
  fi
  awk '
    /^```/ { if (inside_block) exit; inside_block = 1; next }
    inside_block { print }
  ' "$raw_answer_file" > "$staged_round_file"
}

require() {
  local jq_expression="$1"
  local message="$2"

  jq -e "$jq_expression" "$staged_round_file" > /dev/null 2>&1 ||
    fail "$message; raw text kept at $raw_answer_file"
}

# The whole advertised schema, not just the fields the merge happens to read.
# Checked here, while the raw text is still at hand and the round can simply be
# asked for again; by merge time the context that produced it is gone.
validate_round_file() {
  require 'type == "object"' 'answer is not a JSON object'
  require '.analyst == "claude" or .analyst == "gpt"' 'analyst must be "claude" or "gpt"'
  require '(.round | type) == "number" and .round >= 1' 'round must be a positive number'
  require '(.claims | type) == "array"' 'claims must be an array'
  require '(.responses | type) == "array"' 'responses must be an array'
  require '(.checks_not_run | type) == "array"' 'checks_not_run must be an array'
  require '(.recommendation | type) as $kind | $kind == "string" or $kind == "null"' \
    'recommendation must be a string or null'

  require '.claims | all((.sequence | type) == "number")' \
    'every claim needs a numeric sequence'
  require '.claims | all(.kind == "factual" or .kind == "judgment" or .kind == "design")' \
    'every claim needs kind factual, judgment, or design'
  require '.claims | all((.claim | type) == "string" and (.claim | length) > 0)' \
    'every claim needs non-empty claim text'

  require '.responses | all((.id | type) == "string")' \
    'every response must name the claim id it engages'
  require '.responses | all(.position == "agree" or .position == "dispute"
                            or .position == "concede" or .position == "duplicate_of")' \
    'every response needs position agree, dispute, concede, or duplicate_of'

  # Analysts run their own checks now, so this list holds only the checks an
  # analyst wanted and could not run. They reach the digest's NEITHER CHECKED line.
  require '.checks_not_run | all((.check | type) == "string" and (.why | type) == "string")' \
    'every entry of checks_not_run needs a check and a why, both strings'

  # The snapshot is extended with these after every round, so a malformed list
  # would silently leave files unwatched. Absent is tolerated — the merge also
  # harvests paths out of `basis` — but a wrongly typed one is not.
  require '(.cited_paths // []) | type == "array" and all(type == "string")' \
    'cited_paths must be an array of path strings'
}

[[ $# -eq 2 ]] || {
  printf '%s\n' "Usage: save_round_file.sh RAW_ANSWER_FILE ROUND_FILE" >&2
  exit 2
}

raw_answer_file="$1"
round_file="$2"

[[ -f "$raw_answer_file" ]] || fail "raw answer file does not exist: $raw_answer_file"

staging_directory="$(mktemp -d /tmp/discuss-round.XXXXXX)"
staged_round_file="$staging_directory/round.json"
trap 'rm -rf "$staging_directory"' EXIT

extract_json_object
validate_round_file
mv "$staged_round_file" "$round_file"

printf 'saved %s (analyst %s, round %s, %s claims)\n' \
  "$round_file" \
  "$(jq -r '.analyst' "$round_file")" \
  "$(jq -r '.round' "$round_file")" \
  "$(jq '.claims | length' "$round_file")"
