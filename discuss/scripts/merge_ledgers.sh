#!/usr/bin/env bash
set -euo pipefail

# Concatenate the analysts' round files into one shared ledger with stable IDs.
#
# This step is mechanical on purpose. Deciding that two differently-worded claims
# are the same claim is a judgment, and a facilitator making it can quietly erase
# a distinction that mattered — so this script never deduplicates. If two claims
# are the same, an analyst says so in the next round with a `duplicate_of`
# response, on the record and attributable.
#
# The ledger keeps both views of the deliberation. `rounds` holds every round
# file verbatim, so nothing an analyst wrote can be lost by a flattening bug.
# `claims` and `responses` are the ID-assigned index over those rounds, which is
# what the digest and the analysts cite. IDs are assigned by
# (analyst, round, sequence) and therefore never renumber when a round is added.
#
# Usage:
#   merge_ledgers.sh DELIBERATION_DIRECTORY DECISION_TEXT SNAPSHOT_JSON OUTPUT_LEDGER

readonly PROGRAM_NAME="discuss-merge"

fail() {
  printf '%s: %s\n' "$PROGRAM_NAME" "$1" >&2
  exit 2
}

usage() {
  printf '%s\n' \
    "Usage: merge_ledgers.sh DELIBERATION_DIRECTORY DECISION_TEXT SNAPSHOT_JSON OUTPUT_LEDGER" \
    "" \
    "Reads every round<N>_<analyst>.json in the directory. Never deduplicates."
}

# The deliberation directory is the only place this protocol writes, and it must
# sit outside every repository: inside one, its files show up as untracked and
# evidence_snapshot.sh then reports drift caused by the deliberation itself.
reject_deliberation_directory_inside_repository() {
  if git -C "$deliberation_directory" rev-parse --is-inside-work-tree > /dev/null 2>&1; then
    fail "deliberation directory is inside a git work tree: $deliberation_directory"
  fi
}

collect_round_files() {
  mapfile -t round_files < <(
    find "$deliberation_directory" -maxdepth 1 -type f \
      \( -name 'round*_claude.json' -o -name 'round*_gpt.json' \) |
      sort
  )
  [[ ${#round_files[@]} -gt 0 ]] ||
    fail "no round files found in $deliberation_directory"
}

# The filename decides ordering and authorship for everything downstream, so a
# file whose contents disagree with its name would be filed under the wrong
# analyst or the wrong round with nothing noticing.
reject_files_disagreeing_with_their_name() {
  local round_file
  local file_name
  local expected_round
  local expected_analyst

  for round_file in "${round_files[@]}"; do
    file_name="$(basename "$round_file")"
    [[ "$file_name" =~ ^round([0-9]+)_(claude|gpt)\.json$ ]] ||
      fail "round file is not named round<N>_<claude|gpt>.json: $file_name"
    expected_round="${BASH_REMATCH[1]}"
    expected_analyst="${BASH_REMATCH[2]}"

    [[ "$(jq -r '.analyst' "$round_file")" == "$expected_analyst" ]] ||
      fail "analyst field does not match the filename: $file_name"
    [[ "$(jq -r '.round' "$round_file")" == "$expected_round" ]] ||
      fail "round field does not match the filename: $file_name"
  done
}

# Sequence is what the ID is built from, so a repeat inside one file would give
# two different claims the same public identity.
reject_duplicate_sequences() {
  local round_file
  local duplicate_sequences

  for round_file in "${round_files[@]}"; do
    duplicate_sequences="$(
      jq -r '
        [.claims[]?.sequence]
        | group_by(.)
        | map(select(length > 1) | .[0])
        | .[]
      ' "$round_file"
    )"
    [[ -z "$duplicate_sequences" ]] ||
      fail "repeated claim sequences in $(basename "$round_file"): $duplicate_sequences"
  done
}

# A factual claim with no basis is an opinion wearing a lab coat, and a concession
# with no argument attached is silent absorption. Both are rejected here rather
# than in prose that an analyst may not follow.
reject_malformed_records() {
  local offending_claims
  local offending_responses

  offending_claims="$(
    jq -s -r '
      [.[] | .analyst as $a | .claims[]?
        | select(.kind == "factual")
        | select((.basis // "") | length == 0)
        | "\($a) sequence \(.sequence)"]
      | .[]
    ' "${round_files[@]}"
  )"
  [[ -z "$offending_claims" ]] ||
    fail "factual claims without a basis: $offending_claims"

  offending_responses="$(
    jq -s -r '
      [.[] | .analyst as $a | .responses[]?
        | select(.position == "concede")
        | select((.conceded_to // "") | length == 0)
        | "\($a) response to \(.id)"]
      | .[]
    ' "${round_files[@]}"
  )"
  [[ -z "$offending_responses" ]] ||
    fail "concessions naming no argument: $offending_responses"
}

# Every file the analysts actually leaned on, not just the ones the researcher
# listed. Two sources, because an analyst can name a file in either: the
# `cited_paths` field it is asked to fill, and a `basis` string such as
# "grep -n task_json scripts/lib/submit.sh:41". The facilitator feeds this list
# to `evidence_snapshot.sh extend`, so a file cited only in passing is still
# watched for drift.
collect_cited_paths() {
  jq -s -c '
    def strip_decoration: gsub("[`,;()\\[\\]\"'"'"']"; "");
    def strip_line_suffix: sub(":[0-9]+$"; "");

    [ .[]
      | (.cited_paths[]?), (.claims[]?.basis // "" | split(" ")[])
    ]
    | map(select(type == "string") | strip_decoration | strip_line_suffix)
    | map(select(test("/")))
    | map(select(test("://") | not))
    | map(select(startswith("-") | not))
    | unique
  ' "${round_files[@]}"
}

# A PBS query is the one thing an analyst cannot run for itself, so a claim
# resting on one must rest on a brokered record. Without this check a facilitator
# can run `qstat` in its own shell, hand the output to an analyst, and produce a
# ledger that reports zero brokered commands beside a claim that came from one.
reject_pbs_claims_without_a_brokered_record() {
  local unbrokered_bases

  unbrokered_bases="$(
    jq -s -r \
      --slurpfile brokered "$staging_directory/brokered.json" \
      '
        ($brokered[0] | map(.argv[0])) as $brokered_programs
        | [ .[] | .claims[]? | .basis // ""
            | (split(" ")[0] // "") as $program
            | select($program | test("^(qstat|qselect|qmgr|pbsnodes|tracejob)$"))
            | select($brokered_programs | index($program) | not) ]
        | unique
        | .[]
      ' "${round_files[@]}"
  )"
  [[ -z "$unbrokered_bases" ]] ||
    fail "PBS claims with no brokered record; route the query through broker.sh: $unbrokered_bases"
}

# The broker writes one JSON record per host query. Nothing may have been asked,
# so an absent directory is an empty list rather than an error.
collect_brokered_commands() {
  local brokered_directory="$deliberation_directory/brokered"
  local brokered_files

  mapfile -t brokered_files < <(
    find "$brokered_directory" -maxdepth 1 -type f -name '*.json' 2>/dev/null | sort
  )
  if [[ ${#brokered_files[@]} -eq 0 ]]; then
    printf '[]\n'
    return
  fi
  jq -s '.' "${brokered_files[@]}"
}

flatten_claims_with_stable_ids() {
  jq -s '
    def id_prefix: if .analyst == "claude" then "C-A-" else "C-G-" end;
    def padded(n): if n < 10 then "0\(n)" else "\(n)" end;

    # Tag every claim with who said it and when, then order it so the numbering
    # is a pure function of the inputs and adding a round appends rather than
    # renumbers.
    [ .[] | . as $file | $file.claims[]? | . + {analyst: $file.analyst, round: $file.round} ]
    | sort_by(.analyst, .round, .sequence)
    | group_by(.analyst)
    | map(to_entries | map(.value + {id: ((.value | id_prefix) + padded(.key + 1))}))
    | add
    # `add` on an empty list yields null rather than [], and a round with no
    # claims is ordinary — a final revision that concedes and adds nothing new
    # is exactly that.
    // []
  ' "${round_files[@]}"
}

# Responses carry the IDs the claims were already given, so they are appended
# verbatim rather than renumbered.
flatten_responses() {
  jq -s '
    [ .[] | . as $file | $file.responses[]? | . + {analyst: $file.analyst, round: $file.round} ]
  ' "${round_files[@]}"
}

build_merged_ledger() {
  flatten_claims_with_stable_ids > "$staging_directory/claims.json"
  flatten_responses > "$staging_directory/responses.json"
  jq -s '.' "${round_files[@]}" > "$staging_directory/rounds.json"
  collect_brokered_commands > "$staging_directory/brokered.json"
  collect_cited_paths > "$staging_directory/cited_paths.json"
  reject_pbs_claims_without_a_brokered_record

  jq -n \
    --arg decision "$decision_text" \
    --slurpfile snapshot "$snapshot_path" \
    --slurpfile claims "$staging_directory/claims.json" \
    --slurpfile responses "$staging_directory/responses.json" \
    --slurpfile rounds "$staging_directory/rounds.json" \
    --slurpfile brokered "$staging_directory/brokered.json" \
    --slurpfile cited_paths "$staging_directory/cited_paths.json" \
    '{
      schema_version: 2,
      decision: $decision,
      snapshot: $snapshot[0],
      claims: $claims[0],
      responses: $responses[0],
      rounds: $rounds[0],
      brokered_commands: $brokered[0],
      cited_paths: $cited_paths[0]
    }' > "$staging_ledger"
}

# Responses point at IDs this script assigns, so they can only be checked once
# the IDs exist. A dangling reference means the digest would cite a claim nobody
# made; a self-concession means an analyst "conceded" to itself, which is a
# restatement dressed up as movement.
reject_dangling_references() {
  local dangling_ids
  local self_concessions

  dangling_ids="$(
    jq -r '
      [.claims[].id] as $known
      | [ .responses[]
          | (.id, (.conceded_to // empty))
          # Bound to a name first: inside `$known | index(...)` a bare `.` would
          # mean the array being searched, not the reference being looked up.
          | . as $reference
          | select(($known | index($reference)) | not) ]
      | unique
      | .[]
    ' "$staging_ledger"
  )"
  [[ -z "$dangling_ids" ]] ||
    fail "responses reference claims that do not exist: $dangling_ids"

  self_concessions="$(
    jq -r '
      [.claims[] | {id, analyst}] as $claims
      | [ .responses[]
          | select(.position == "concede")
          | . as $response
          | $claims[]
          | select(.id == $response.conceded_to)
          | select(.analyst == $response.analyst)
          | .id ]
      | .[]
    ' "$staging_ledger"
  )"
  [[ -z "$self_concessions" ]] ||
    fail "an analyst conceded to its own claim: $self_concessions"
}

[[ $# -eq 4 ]] || {
  usage >&2
  exit 2
}

deliberation_directory="$1"
decision_text="$2"
snapshot_path="$3"
output_ledger="$4"

[[ -d "$deliberation_directory" ]] ||
  fail "deliberation directory does not exist: $deliberation_directory"
[[ -f "$snapshot_path" ]] || fail "snapshot is not a file: $snapshot_path"

staging_directory="$(mktemp -d /tmp/discuss-merge.XXXXXX)"
staging_ledger="$staging_directory/ledger.json"
trap 'rm -rf "$staging_directory"' EXIT

reject_deliberation_directory_inside_repository
collect_round_files
reject_files_disagreeing_with_their_name
reject_duplicate_sequences
reject_malformed_records
build_merged_ledger
reject_dangling_references
mv "$staging_ledger" "$output_ledger"

printf 'merged %s round files into %s (%s claims, %s responses, %s brokered, %s cited paths)\n' \
  "${#round_files[@]}" \
  "$output_ledger" \
  "$(jq '.claims | length' "$output_ledger")" \
  "$(jq '.responses | length' "$output_ledger")" \
  "$(jq '.brokered_commands | length' "$output_ledger")" \
  "$(jq '.cited_paths | length' "$output_ledger")"
printf 'extend the snapshot with them before comparing:\n'
printf '  evidence_snapshot.sh extend REPOSITORY_ROOT SNAPSHOT_JSON $(jq -r ".cited_paths[]" %s)\n' \
  "$output_ledger"
