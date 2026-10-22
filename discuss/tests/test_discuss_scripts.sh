#!/usr/bin/env bash
set -euo pipefail

# Exercise the deliberation helpers. The protocol itself is prose and cannot be
# tested; these are the parts that carry a security or reproducibility boundary,
# so they are the parts that get checked.

readonly TEST_DIRECTORY="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly SCRIPTS_DIRECTORY="$(cd "$TEST_DIRECTORY/../scripts" && pwd)"
readonly SNAPSHOT="$SCRIPTS_DIRECTORY/evidence_snapshot.sh"
readonly MERGE="$SCRIPTS_DIRECTORY/merge_ledgers.sh"
readonly SAVE_ROUND_FILE="$SCRIPTS_DIRECTORY/save_round_file.sh"
readonly LAUNCH_ANALYST="$SCRIPTS_DIRECTORY/launch_analyst.sh"
readonly RUN_REVIEWER="$HOME/skills/review-gate/scripts/run_reviewer.sh"
readonly CHECK_DIGEST="$SCRIPTS_DIRECTORY/check_digest.sh"
readonly DELIBERATION_DIRECTORY_SCRIPT="$SCRIPTS_DIRECTORY/deliberation_dir.sh"

test_root="$(mktemp -d /tmp/discuss-tests.XXXXXX)"
trap 'rm -rf "$test_root"' EXIT

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

assert_merge_refuses() {
  local description="$1"
  local expected_message="$2"
  shift 2

  if bash "$MERGE" "$@" > "$test_root/merge.out" 2> "$test_root/merge.err"; then
    fail "merge accepted input it should refuse: $description"
  fi
  grep -q "$expected_message" "$test_root/merge.err" ||
    fail "merge refused for the wrong reason: $description"
}

build_fixture_repository() {
  fixture_repository="$test_root/repository"
  mkdir -p "$fixture_repository/src"
  printf '%s\n' 'original source' > "$fixture_repository/src/module.txt"
  printf '%s\n' 'notes' > "$fixture_repository/README.md"
  git -C "$fixture_repository" init -q
  git -C "$fixture_repository" config user.name 'Discuss Test'
  git -C "$fixture_repository" config user.email 'discuss-test@example.invalid'
  git -C "$fixture_repository" add .
  git -C "$fixture_repository" commit -q -m 'fixture'
}

# The docs invoke these by path. A non-executable script fails at the first real
# use with "Permission denied", and nothing else in this suite would notice
# because every test here runs them through `bash`.
test_every_script_is_executable() {
  local script

  for script in "$SCRIPTS_DIRECTORY"/*.sh; do
    [[ -x "$script" ]] || fail "script is not executable: $script"
  done
}

# A rejected answer must leave nothing behind: a half-written file at the round
# path is one a later merge would pick up and treat as real.
assert_round_file_refused() {
  local description="$1"
  local answer_text="$2"

  printf '%s\n' "$answer_text" > "$raw_answer"
  rm -f "$round_file"
  if bash "$SAVE_ROUND_FILE" "$raw_answer" "$round_file" > /dev/null 2>&1; then
    fail "save_round_file accepted a malformed answer: $description"
  fi
  [[ ! -e "$round_file" ]] ||
    fail "save_round_file left a file behind after rejecting: $description"
}

# Analysts return JSON as their answer and never touch the disk, so this is the
# one place a malformed answer can be caught while the raw text is still at hand.
test_round_files_are_extracted_and_validated() {
  local valid_answer='{"analyst":"claude","round":1,
    "claims":[{"sequence":1,"kind":"factual","claim":"x","basis":"y","confidence":"high"}],
    "responses":[],"checks_not_run":[],"recommendation":null}'

  round_file="$test_root/round1_claude.json"
  raw_answer="$test_root/raw-answer.md"

  # A second fenced block after the answer is the case a `sed` range gets wrong:
  # ranges restart, so both blocks come back concatenated.
  printf '%s\n' \
    'Here is my assessment.' \
    '```json' "$valid_answer" '```' \
    'And an aside:' \
    '```' 'not json at all' '```' > "$raw_answer"
  bash "$SAVE_ROUND_FILE" "$raw_answer" "$round_file" > /dev/null ||
    fail "save_round_file rejected a fenced answer followed by a second block"
  [[ "$(jq -r '.analyst' "$round_file")" == "claude" ]] ||
    fail "save_round_file did not extract only the first fenced block"

  printf '%s\n' "$valid_answer" > "$raw_answer"
  bash "$SAVE_ROUND_FILE" "$raw_answer" "$round_file" > /dev/null ||
    fail "save_round_file rejected a bare JSON answer"

  assert_round_file_refused 'prose instead of a round file' \
    'I think we should keep the attestation chain.'
  assert_round_file_refused 'an unknown analyst name' \
    '{"analyst":"codex","round":1,"claims":[],"responses":[],"checks_not_run":[]}'
  assert_round_file_refused 'claims that are not an array' \
    '{"analyst":"gpt","round":1,"claims":"none","responses":[],"checks_not_run":[]}'
  assert_round_file_refused 'a claim kind outside the schema' \
    '{"analyst":"gpt","round":1,"responses":[],"checks_not_run":[],
      "claims":[{"sequence":1,"kind":"hunch","claim":"x","basis":"y","confidence":"high"}]}'
  assert_round_file_refused 'a response position outside the schema' \
    '{"analyst":"gpt","round":2,"claims":[],"checks_not_run":[],
      "responses":[{"id":"C-A-01","position":"maybe","note":"n"}]}'
  assert_round_file_refused 'a check not run that has no why' \
    '{"analyst":"gpt","round":1,"claims":[],"responses":[],
      "checks_not_run":[{"check":"qstat -Qf standard"}]}'
}

# A launch costs money and needs the network, so only the guards that stop an
# expensive or wrongly contained run are checked here. Every call below must be
# refused before any model starts, and for the stated reason: a refusal for some
# other reason, such as a launcher that is not executable, hides a broken path.
assert_launch_refused() {
  local description="$1"
  local expected_message="$2"
  shift 2

  if "$@" > /dev/null 2> "$test_root/launch.err"; then
    fail "launch accepted what it should refuse: $description"
  fi
  grep -q "$expected_message" "$test_root/launch.err" ||
    fail "launch refused for the wrong reason: $description: $(cat "$test_root/launch.err")"
}

test_launch_guards_refuse_before_spending_anything() {
  local packet="$test_root/packet.txt"

  printf '%s\n' 'DECISION UNDER DELIBERATION' > "$packet"

  # This refusal comes from run_reviewer.sh, so it also proves that
  # launch_analyst.sh reaches the shared launcher.
  assert_launch_refused 'an analyst launched above high effort' 'effort must be' \
    bash "$LAUNCH_ANALYST" gpt "$packet" "$test_root/out.json" xhigh
  assert_launch_refused 'an analyst packet that does not exist' 'packet file does not exist' \
    bash "$LAUNCH_ANALYST" gpt "$test_root/no-such-packet" "$test_root/out.json" high
  # Kimi was removed from the roster; only claude and gpt are analysts.
  assert_launch_refused 'an analyst outside the roster' 'analyst must be claude or gpt' \
    bash "$LAUNCH_ANALYST" kimi "$packet" "$test_root/out.json" low

  export REVIEW_SCRATCH="$test_root"
  assert_launch_refused 'a reviewer family outside the roster' 'family must be gpt or claude' \
    bash "$RUN_REVIEWER" kimi explore "$packet" "$test_root/out.md" low
  assert_launch_refused 'a reviewer pass that does not exist' 'pass must be' \
    bash "$RUN_REVIEWER" gpt open "$packet" "$test_root/out.md" low
  assert_launch_refused 'a reviewer at max effort' 'effort must be' \
    bash "$RUN_REVIEWER" claude explore "$packet" "$test_root/out.md" max
  unset REVIEW_SCRATCH
  assert_launch_refused 'a reviewer with no REVIEW_SCRATCH' 'REVIEW_SCRATCH is not set' \
    bash "$RUN_REVIEWER" gpt advise "$packet" "$test_root/out.md" low
}

test_snapshot_detects_every_kind_of_drift() {
  local snapshot_path="$test_root/snapshot.json"

  bash "$SNAPSHOT" capture "$fixture_repository" "$snapshot_path" \
    "$fixture_repository/src" "$fixture_repository/README.md" > /dev/null
  bash "$SNAPSHOT" compare "$fixture_repository" "$snapshot_path" > /dev/null ||
    fail "compare reported drift on an unchanged tree"

  # A tracked file edited underneath the analysts.
  printf '%s\n' 'edited mid-deliberation' > "$fixture_repository/README.md"
  if bash "$SNAPSHOT" compare "$fixture_repository" "$snapshot_path" \
      > "$test_root/drift.out" 2>&1; then
    fail "compare missed an edited source path"
  fi
  grep -q 'DRIFT path' "$test_root/drift.out" ||
    fail "compare did not name the drifted path"
  git -C "$fixture_repository" checkout -- README.md

  # A new file inside a watched directory, which a per-file hash would miss.
  printf '%s\n' 'new' > "$fixture_repository/src/added.txt"
  if bash "$SNAPSHOT" compare "$fixture_repository" "$snapshot_path" > /dev/null 2>&1; then
    fail "compare missed a file added inside a watched directory"
  fi
  rm -f "$fixture_repository/src/added.txt"

  # A commit landing mid-deliberation moves HEAD without touching the paths.
  printf '%s\n' 'unrelated' > "$fixture_repository/unrelated.txt"
  git -C "$fixture_repository" add unrelated.txt
  git -C "$fixture_repository" commit -q -m 'unrelated commit'
  if bash "$SNAPSHOT" compare "$fixture_repository" "$snapshot_path" \
      > "$test_root/head-drift.out" 2>&1; then
    fail "compare missed a HEAD change"
  fi
  grep -q 'DRIFT head' "$test_root/head-drift.out" ||
    fail "compare did not report the HEAD change"
}

# Analysts cite files the researcher never listed. Before `extend`, a change to
# one of those moved neither HEAD nor a watched digest in an untracked tree, so
# the compare reported "no drift" over evidence that had shifted.
test_snapshot_extends_to_newly_cited_paths() {
  local snapshot_path="$test_root/extend-snapshot.json"
  local cited_file="$fixture_repository/src/cited_later.txt"

  printf '%s\n' 'cited by an analyst in round 1' > "$cited_file"
  bash "$SNAPSHOT" capture "$fixture_repository" "$snapshot_path" \
    "$fixture_repository/README.md" > /dev/null
  bash "$SNAPSHOT" extend "$fixture_repository" "$snapshot_path" "$cited_file" > /dev/null

  [[ "$(jq '.source_paths | length' "$snapshot_path")" -eq 2 ]] ||
    fail "extend did not add the newly cited path"

  # Extending twice is the normal case — once per round — and must not re-digest
  # a path already watched, which would erase drift the compare exists to find.
  printf '%s\n' 'edited after being cited' > "$cited_file"
  bash "$SNAPSHOT" extend "$fixture_repository" "$snapshot_path" "$cited_file" > /dev/null
  [[ "$(jq '.source_paths | length' "$snapshot_path")" -eq 2 ]] ||
    fail "extend added a path it was already watching"
  if bash "$SNAPSHOT" compare "$fixture_repository" "$snapshot_path" \
      > "$test_root/extend-drift.out" 2>&1; then
    fail "compare missed drift in a path added by extend"
  fi
  grep -q 'cited_later.txt' "$test_root/extend-drift.out" ||
    fail "compare did not name the drifted cited path"

  rm -f "$cited_file"
}

test_deliberation_directory_is_outside_the_repository_and_findable() {
  local created_directory
  local recalled_directory
  local other_repository="$test_root/other-repository"
  local other_directory
  local listed_directory

  created_directory="$(
    cd "$fixture_repository" && HOME="$test_root/home" bash "$DELIBERATION_DIRECTORY_SCRIPT" new
  )"
  [[ "$created_directory" == "$test_root/home/scratch/discuss/"* ]] ||
    fail "deliberation directory is not under ~/scratch/discuss: $created_directory"
  [[ -d "$created_directory/work/claude" && -d "$created_directory/work/gpt" ]] ||
    fail "deliberation directory has no work directory for each analyst"
  if git -C "$created_directory" rev-parse --is-inside-work-tree > /dev/null 2>&1; then
    fail "deliberation directory was created inside a git work tree"
  fi

  # A deliberation started in another repository must not replace this one's
  # pointer: each repository keeps its own.
  mkdir -p "$other_repository"
  git -C "$other_repository" init -q
  other_directory="$(
    cd "$other_repository" && HOME="$test_root/home" bash "$DELIBERATION_DIRECTORY_SCRIPT" new
  )"

  # The point of the pointer file: a facilitator that lost its context can still
  # find the deliberation instead of restarting it.
  recalled_directory="$(
    cd "$fixture_repository" && HOME="$test_root/home" bash "$DELIBERATION_DIRECTORY_SCRIPT" current
  )"
  [[ "$recalled_directory" == "$created_directory" ]] ||
    fail "current did not recall this repository's deliberation directory"

  listed_directory="$(
    cd "$fixture_repository" && HOME="$test_root/home" bash "$DELIBERATION_DIRECTORY_SCRIPT" list
  )"
  [[ "$listed_directory" == "$created_directory" ]] ||
    fail "list did not show exactly this repository's deliberation"

  if (cd "$test_root" && HOME="$test_root/home" bash "$DELIBERATION_DIRECTORY_SCRIPT" new) \
      > /dev/null 2>&1; then
    fail "deliberation_dir.sh new ran outside a git repository"
  fi
  rm -rf "$created_directory" "$other_directory"
}

write_round_file() {
  local path="$1"
  local analyst="$2"
  local round="$3"
  local claims="$4"
  local responses="$5"

  jq -n \
    --arg analyst "$analyst" \
    --argjson round "$round" \
    --argjson claims "$claims" \
    --argjson responses "$responses" \
    '{analyst: $analyst, round: $round, claims: $claims, responses: $responses,
      checks_not_run: [], recommendation: null}' > "$path"
}

# Two analysts asserting the same thing in different words must survive as two
# claims. Collapsing them is the failure this script exists to prevent.
# Every merge test embeds the same snapshot, so it is captured once here rather
# than inside whichever test happens to run first.
capture_merge_snapshot() {
  merge_snapshot="$test_root/merge-snapshot.json"
  bash "$SNAPSHOT" capture "$fixture_repository" "$merge_snapshot" \
    "$fixture_repository/README.md" > /dev/null
}

test_merge_assigns_stable_ids_and_never_deduplicates() {
  local ledger="$test_root/ledger.json"
  local deliberation="$test_root/deliberation"

  mkdir -p "$deliberation"

  write_round_file "$deliberation/round1_claude.json" claude 1 \
    '[{"sequence":1,"kind":"factual","claim":"The helper never writes task.json.","basis":"grep","confidence":"high"},
      {"sequence":2,"kind":"judgment","claim":"Attestation should stay.","basis":"","confidence":"medium"}]' \
    '[]'
  write_round_file "$deliberation/round1_gpt.json" gpt 1 \
    '[{"sequence":1,"kind":"factual","claim":"task.json is read-only to submit_run.sh.","basis":"read of the source","confidence":"high"}]' \
    '[]'

  bash "$MERGE" "$deliberation" "Should we simplify submit_run.sh?" \
    "$merge_snapshot" "$ledger" > /dev/null

  [[ "$(jq '.claims | length' "$ledger")" -eq 3 ]] ||
    fail "merge did not preserve every claim"
  [[ "$(jq -r '.claims[] | select(.analyst=="claude") | .id' "$ledger" | head -1)" == "C-A-01" ]] ||
    fail "merge did not assign the Claude namespace"
  [[ "$(jq -r '.claims[] | select(.analyst=="gpt") | .id' "$ledger" | head -1)" == "C-G-01" ]] ||
    fail "merge did not assign the GPT namespace"

  # The two factual claims say the same thing in different words and must both
  # survive; only an analyst may link them.
  [[ "$(jq '[.claims[] | select(.kind=="factual")] | length' "$ledger")" -eq 2 ]] ||
    fail "merge deduplicated two equivalent claims"

  # Appending round 2 must not renumber round 1.
  write_round_file "$deliberation/round2_claude.json" claude 2 \
    '[{"sequence":1,"kind":"design","claim":"Broker needs an allowlist.","basis":"safety.md","confidence":"high"}]' \
    '[{"id":"C-G-01","position":"concede","note":"same finding","conceded_to":"C-G-01"}]'
  bash "$MERGE" "$deliberation" "Should we simplify submit_run.sh?" \
    "$merge_snapshot" "$ledger" > /dev/null
  [[ "$(jq -r '.claims[] | select(.round==1 and .analyst=="claude" and .sequence==1) | .id' "$ledger")" == "C-A-01" ]] ||
    fail "appending a round renumbered an earlier claim"
  [[ "$(jq '.responses | length' "$ledger")" -eq 1 ]] ||
    fail "merge dropped the response records"
}

# A recommendation is an analyst's final statement and a check not run is the
# record of what it could not check. Neither is in the flattened index, so both
# would vanish if `rounds` did not hold the files verbatim.
test_merge_preserves_whole_round_files() {
  local preservation="$test_root/preservation"
  local ledger="$test_root/preservation-ledger.json"

  mkdir -p "$preservation"
  printf '%s\n' \
    '{"analyst":"gpt","round":3,"claims":[],"responses":[],' \
    ' "checks_not_run":[{"check":"qstat -Qf standard","why":"the queue was full"}],' \
    ' "recommendation":"Keep the attestation chain and delete the cleanliness check."}' \
    > "$preservation/round3_gpt.json"

  bash "$MERGE" "$preservation" "d" "$merge_snapshot" "$ledger" > /dev/null

  [[ "$(jq -r '.rounds[0].recommendation' "$ledger")" != "null" ]] ||
    fail "merge dropped an analyst's final recommendation"
  [[ "$(jq '.rounds[0].checks_not_run | length' "$ledger")" -eq 1 ]] ||
    fail "merge dropped a check the analyst could not run"
}

# The snapshot can only watch paths somebody names, so the merge harvests them
# from both places an analyst can name one: the declared list and the basis text.
test_merge_collects_every_cited_path() {
  local citing="$test_root/citing"
  local ledger="$test_root/citing-ledger.json"

  mkdir -p "$citing"
  printf '%s\n' \
    '{"analyst":"claude","round":1,"responses":[],"checks_not_run":[],' \
    ' "cited_paths":["/repo/declared/file.py"],' \
    ' "claims":[{"sequence":1,"kind":"factual","claim":"x",' \
    '   "basis":"grep -n handler /repo/only/in/basis.sh:41","confidence":"high"}],' \
    ' "recommendation":null}' > "$citing/round1_claude.json"

  bash "$MERGE" "$citing" "d" "$merge_snapshot" "$ledger" > /dev/null

  jq -e '.cited_paths | index("/repo/declared/file.py")' "$ledger" > /dev/null ||
    fail "merge dropped a declared cited path"
  # The line suffix has to go: `path.sh:41` is not a file the snapshot can hash.
  jq -e '.cited_paths | index("/repo/only/in/basis.sh")' "$ledger" > /dev/null ||
    fail "merge did not harvest a path cited only in a basis string"
  jq -e '.cited_paths | index("grep") | not' "$ledger" > /dev/null ||
    fail "merge treated a bare command word as a path"
}

# A PBS answer cannot be re-run later, so a claim resting on one must name the
# saved output in the claiming analyst's own work directory.
test_merge_rejects_pbs_claims_with_no_saved_output() {
  local pbs="$test_root/pbs"
  local ledger="$test_root/pbs-ledger.json"
  local saved_output="$pbs/work/gpt/qstat_Qf_standard.txt"

  mkdir -p "$pbs/work/gpt" "$pbs/work/claude"
  write_round_file "$pbs/round1_gpt.json" gpt 1 \
    '[{"sequence":1,"kind":"factual","claim":"The queue caps ngpus at 2.",
       "basis":"qstat -Qf standard","confidence":"high"}]' \
    '[]'
  assert_merge_refuses 'a PBS claim with no saved output' 'no saved output' \
    "$pbs" "d" "$merge_snapshot" "$ledger"

  # Output saved by the other analyst does not count: each analyst cites its own.
  write_round_file "$pbs/round1_gpt.json" gpt 1 \
    "[{\"sequence\":1,\"kind\":\"factual\",\"claim\":\"The queue caps ngpus at 2.\",
       \"basis\":\"qstat -Qf standard, saved at $pbs/work/claude/q.txt\",\"confidence\":\"high\"}]" \
    '[]'
  assert_merge_refuses 'a PBS claim citing the other analyst'"'"'s output' 'no saved output' \
    "$pbs" "d" "$merge_snapshot" "$ledger"

  printf '%s\n' 'Queue: standard' > "$saved_output"
  write_round_file "$pbs/round1_gpt.json" gpt 1 \
    "[{\"sequence\":1,\"kind\":\"factual\",\"claim\":\"The queue caps ngpus at 2.\",
       \"basis\":\"qstat -Qf standard, saved at $saved_output\",\"confidence\":\"high\"}]" \
    '[]'
  bash "$MERGE" "$pbs" "d" "$merge_snapshot" "$ledger" > /dev/null ||
    fail "merge refused a PBS claim that names its saved output"
}

test_merge_rejects_unsupported_claims_and_silent_concessions() {
  local malformed="$test_root/malformed"

  mkdir -p "$malformed"
  write_round_file "$malformed/round1_claude.json" claude 1 \
    '[{"sequence":1,"kind":"factual","claim":"Asserted with no evidence.","basis":"","confidence":"high"}]' \
    '[]'
  assert_merge_refuses 'a factual claim with no basis' 'without a basis' \
    "$malformed" "d" "$merge_snapshot" "$test_root/bad.json"

  write_round_file "$malformed/round1_claude.json" claude 1 \
    '[{"sequence":1,"kind":"factual","claim":"Fine.","basis":"a path","confidence":"high"}]' \
    '[{"id":"C-G-01","position":"concede","note":"absorbed silently"}]'
  assert_merge_refuses 'a concession naming no argument' 'naming no argument' \
    "$malformed" "d" "$merge_snapshot" "$test_root/bad.json"
}

# Every check below guards a way the ledger could look well-formed while saying
# something no analyst said.
test_merge_rejects_inconsistent_and_dangling_records() {
  local inconsistent="$test_root/inconsistent"
  local in_repository="$fixture_repository/deliberation"

  mkdir -p "$inconsistent"
  mkdir -p "$in_repository"
  write_round_file "$in_repository/round1_claude.json" claude 1 '[]' '[]'
  assert_merge_refuses 'a deliberation directory inside the repository' 'git work tree' \
    "$in_repository" "d" "$merge_snapshot" "$test_root/bad.json"
  rm -rf "$in_repository"

  write_round_file "$inconsistent/round1_gpt.json" claude 1 '[]' '[]'
  assert_merge_refuses 'an analyst field disagreeing with the filename' \
    'does not match the filename' \
    "$inconsistent" "d" "$merge_snapshot" "$test_root/bad.json"
  rm -f "$inconsistent/round1_gpt.json"

  write_round_file "$inconsistent/round1_claude.json" claude 1 \
    '[{"sequence":1,"kind":"design","claim":"First.","basis":"x","confidence":"high"},
      {"sequence":1,"kind":"design","claim":"Second, same sequence.","basis":"x","confidence":"high"}]' \
    '[]'
  assert_merge_refuses 'two claims sharing one sequence' 'repeated claim sequences' \
    "$inconsistent" "d" "$merge_snapshot" "$test_root/bad.json"

  write_round_file "$inconsistent/round1_claude.json" claude 1 \
    '[{"sequence":1,"kind":"design","claim":"Only claim.","basis":"x","confidence":"high"}]' \
    '[{"id":"C-G-99","position":"dispute","note":"argues with a claim nobody made"}]'
  assert_merge_refuses 'a response citing a claim that does not exist' 'do not exist' \
    "$inconsistent" "d" "$merge_snapshot" "$test_root/bad.json"

  write_round_file "$inconsistent/round1_claude.json" claude 1 \
    '[{"sequence":1,"kind":"design","claim":"Only claim.","basis":"x","confidence":"high"}]' \
    '[{"id":"C-A-01","position":"concede","note":"agreeing with myself","conceded_to":"C-A-01"}]'
  assert_merge_refuses 'an analyst conceding to its own claim' 'own claim' \
    "$inconsistent" "d" "$merge_snapshot" "$test_root/bad.json"
}

write_digest() {
  printf '%s\n' "$@" > "$digest_file"
}

assert_digest_refused() {
  local description="$1"

  if bash "$CHECK_DIGEST" "$digest_file" "$digest_map" "$digest_ledger" \
      > /dev/null 2> "$test_root/digest.err"; then
    fail "check_digest accepted a digest it should refuse: $description"
  fi
  grep -q 'discuss-digest' "$test_root/digest.err" ||
    fail "check_digest refused without a diagnostic: $description"
}

# Every rule here is one a facilitator broke in the first pilot while believing
# it had followed the prose version.
test_digest_check_enforces_size_neutrality_and_the_label_map() {
  digest_file="$test_root/digest.txt"
  digest_map="$test_root/digest_map.json"
  digest_ledger="$test_root/digest-ledger.json"

  printf '%s\n' '{"A1":["C-A-01"],"D1":["C-A-01","C-G-01"]}' > "$digest_map"
  jq -n '{claims: [{id: "C-A-01"}, {id: "C-G-01"}]}' > "$digest_ledger"

  write_digest \
    'DECIDING' 'Whether to keep the attestation chain.' '' \
    'BOTH AGREE' '• The chain is never read back.                [A1]' '' \
    'YOU NEED TO CHOOSE' \
    '1. Keep the chain or delete it.                [D1]' \
    '   A: keep' '   B: delete' \
    '   Claude: A — cheap insurance' \
    '   GPT: B — dead code' \
    '   Cost if wrong: one wasted refactor.' '' \
    'NEITHER CHECKED' '• Nothing important' '' \
    'REPLY WITH' '• "use defaults"   • "1B"   • "stop"'
  bash "$CHECK_DIGEST" "$digest_file" "$digest_map" "$digest_ledger" > /dev/null ||
    fail "check_digest refused a well-formed digest"

  printf '%s\n' 'and my own view is that B is clearly better' >> "$digest_file"
  assert_digest_refused 'a postscript after the reply options'

  write_digest \
    'YOU NEED TO CHOOSE' '1. Keep or delete.                     [D1]' \
    '   Claude: A' '   GPT: B' '   Recommended: A' '' \
    'REPLY WITH' '• "stop"'
  assert_digest_refused 'the facilitator picking between disagreeing analysts'

  write_digest \
    'YOU NEED TO CHOOSE' '1. Keep or delete.                     [D1]' \
    '   Claude: A' '   GPT: A' '   Recommended (both agree): A' '' \
    'REPLY WITH' '• "stop"'
  bash "$CHECK_DIGEST" "$digest_file" "$digest_map" "$digest_ledger" > /dev/null ||
    fail "check_digest refused a recommendation both analysts made"

  write_digest \
    'YOU NEED TO CHOOSE' '1. Keep or delete.                     [D1]' \
    '   Claude: A' '' 'REPLY WITH' '• "stop"'
  assert_digest_refused 'a fork showing only one analyst'

  write_digest \
    'YOU NEED TO CHOOSE' '1. Keep or delete.                     [D9]' \
    '   Claude: A' '   GPT: B' '' 'REPLY WITH' '• "stop"'
  assert_digest_refused 'a label that is in no digest map entry'

  printf '%s\n' '{"D1":["C-A-77"]}' > "$digest_map"
  write_digest \
    'YOU NEED TO CHOOSE' '1. Keep or delete.                     [D1]' \
    '   Claude: A' '   GPT: B' '' 'REPLY WITH' '• "stop"'
  assert_digest_refused 'a map citing a claim the ledger does not carry'

  printf '%s\n' '{"D1":["C-A-01"]}' > "$digest_map"
  {
    printf 'YOU NEED TO CHOOSE\n1. Keep or delete. [D1]\n   Claude: A\n   GPT: B\n'
    for _ in $(seq 1 260); do printf 'word '; done
    printf '\nREPLY WITH\n• "stop"\n'
  } > "$digest_file"
  assert_digest_refused 'a digest past the 250-word cap'
}

build_fixture_repository
test_every_script_is_executable
test_round_files_are_extracted_and_validated
test_launch_guards_refuse_before_spending_anything
test_snapshot_detects_every_kind_of_drift
test_snapshot_extends_to_newly_cited_paths
test_deliberation_directory_is_outside_the_repository_and_findable
capture_merge_snapshot
test_merge_assigns_stable_ids_and_never_deduplicates
test_merge_preserves_whole_round_files
test_merge_collects_every_cited_path
test_merge_rejects_pbs_claims_with_no_saved_output
test_merge_rejects_unsupported_claims_and_silent_concessions
test_merge_rejects_inconsistent_and_dangling_records
test_digest_check_enforces_size_neutrality_and_the_label_map
printf 'PASS: discuss deliberation helpers\n'
