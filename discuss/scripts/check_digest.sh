#!/usr/bin/env bash
set -euo pipefail

# Check the Stage 1 digest against the rules a facilitator drifts off first.
#
# All four of these were prose rules that a facilitator broke in the first pilot
# while believing it had followed them: the digest ran past one screen, carried a
# postscript after the reply options, adjudicated a fork the analysts disagreed
# on, and used [D1]/[A1] labels that existed nowhere but the chat. Prose did not
# hold them, so they are checked here instead.
#
# The neutrality rule is the important one. A facilitator holds no position, so
# it may print a recommendation only when it is not making a choice: when both
# analysts recommended the same option, or when a pre-written safety rule settles
# it. Anything else is the facilitator deciding which analyst won.
#
# Usage:
#   check_digest.sh DIGEST_FILE DIGEST_MAP_JSON LEDGER_JSON

readonly PROGRAM_NAME="discuss-digest"
readonly MAXIMUM_WORDS=250
readonly MAXIMUM_SURFACED_FORKS=3

fail() {
  printf '%s: %s\n' "$PROGRAM_NAME" "$1" >&2
  exit 2
}

check_word_count() {
  local word_count

  word_count="$(wc -w < "$digest_file")"
  [[ "$word_count" -le "$MAXIMUM_WORDS" ]] ||
    fail "digest is $word_count words; the cap is $MAXIMUM_WORDS, postscript included"
}

check_surfaced_fork_count() {
  local fork_count

  fork_count="$(grep -c -E '^[0-9]+\. ' "$digest_file" || true)"
  [[ "$fork_count" -le "$MAXIMUM_SURFACED_FORKS" ]] ||
    fail "digest surfaces $fork_count forks; at most $MAXIMUM_SURFACED_FORKS, rest go in the overflow line"
}

# The reply options are the last thing the researcher should read. A postscript
# after them is where a facilitator's own view tends to reappear.
check_nothing_follows_the_reply_options() {
  local trailing_lines

  grep -q '^REPLY WITH' "$digest_file" || fail "digest has no REPLY WITH block"

  trailing_lines="$(
    awk '
      /^REPLY WITH/ { inside_reply_block = 1; next }
      inside_reply_block && $0 !~ /^[[:space:]]*$/ && $0 !~ /^•/ { print }
    ' "$digest_file"
  )"
  [[ -z "$trailing_lines" ]] ||
    fail "text after the REPLY WITH options: $trailing_lines"
}

# Allowed: "Recommended (both agree): A" and "Recommended (safety rule <name>): A".
# Refused: a bare "Recommended: A", which is the facilitator picking a winner.
check_recommendations_are_not_the_facilitator_s() {
  local adjudicated_lines

  adjudicated_lines="$(
    grep -E '^[[:space:]]*Recommended' "$digest_file" |
      grep -v -E '^[[:space:]]*Recommended \((both agree|safety rule[^)]*)\):' || true
  )"
  [[ -z "$adjudicated_lines" ]] ||
    fail "facilitator adjudicated a fork: $adjudicated_lines"
}

# Both analysts' recommendations are shown per fork, so the researcher sees the
# disagreement rather than its resolution.
check_every_fork_shows_both_analysts() {
  local forks_missing_an_analyst

  forks_missing_an_analyst="$(
    awk '
      /^[0-9]+\. / {
        if (current_fork != "" && (!seen_claude || !seen_gpt)) print current_fork
        current_fork = $1
        seen_claude = 0
        seen_gpt = 0
        next
      }
      /^[[:space:]]*Claude:/ { seen_claude = 1 }
      /^[[:space:]]*GPT:/    { seen_gpt = 1 }
      /^[A-Z][A-Z ]+$/ {
        if (current_fork != "" && (!seen_claude || !seen_gpt)) print current_fork
        current_fork = ""
      }
      END {
        if (current_fork != "" && (!seen_claude || !seen_gpt)) print current_fork
      }
    ' "$digest_file"
  )"
  [[ -z "$forks_missing_an_analyst" ]] ||
    fail "forks not showing both analysts' recommendations: $forks_missing_an_analyst"
}

# [D1] and [A1] are chat labels. Without a stored map they mean nothing in a
# later session, and `/discuss continue D1` becomes a memory exercise.
check_every_label_maps_to_real_claims() {
  local label
  local unknown_claims

  # `$label` is reserved in jq's grammar, so the binding is named around it.
  while read -r label; do
    jq -e --arg digest_label "$label" 'has($digest_label)' "$digest_map_file" > /dev/null ||
      fail "digest label $label is in no digest map entry"
  done < <(grep -o -E '\[[AD][0-9]+\]' "$digest_file" | tr -d '[]' | sort -u)

  unknown_claims="$(
    jq -r \
      --slurpfile ledger "$ledger_file" \
      '
        ($ledger[0].claims | map(.id)) as $known
        | [ .[][] | select(. as $id | $known | index($id) | not) ]
        | unique
        | .[]
      ' "$digest_map_file"
  )"
  [[ -z "$unknown_claims" ]] ||
    fail "digest map cites claims the ledger does not carry: $unknown_claims"
}

[[ $# -eq 3 ]] || {
  printf '%s\n' "Usage: check_digest.sh DIGEST_FILE DIGEST_MAP_JSON LEDGER_JSON" >&2
  exit 2
}

digest_file="$1"
digest_map_file="$2"
ledger_file="$3"

[[ -f "$digest_file" ]] || fail "digest is not a file: $digest_file"
[[ -f "$digest_map_file" ]] || fail "digest map is not a file: $digest_map_file"
[[ -f "$ledger_file" ]] || fail "ledger is not a file: $ledger_file"

check_word_count
check_surfaced_fork_count
check_nothing_follows_the_reply_options
check_recommendations_are_not_the_facilitator_s
check_every_fork_shows_both_analysts
check_every_label_maps_to_real_claims

printf 'digest passes: %s words, %s labels mapped\n' \
  "$(wc -w < "$digest_file")" \
  "$(jq 'keys | length' "$digest_map_file")"
