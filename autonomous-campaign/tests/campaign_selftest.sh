#!/bin/bash
# Regression suite for the controller's state machine, budget guard, decision
# engine and spec validator.
#
#   bash tests/campaign_selftest.sh
#
# Shell and jq only. Nothing here submits a PBS job or runs any compute, so it is
# safe on a login node — the controller is login-node safe by construction and
# these tests stay inside that. The scheduler-facing half of the suite lives in
# `campaign_selftest_pbs.sh`, which shims `qstat` and `qselect` to produce the
# outage cases on demand.
#
# Every test below stands for a defect that reached a real campaign or a real
# review. Each builds its own campaign under $CAMPAIGN_HOME, so they cannot leak
# state into each other.

set -uo pipefail

SCRIPTS=$(cd "$(dirname "${BASH_SOURCE[0]}")/../scripts" && pwd)
CAMPAIGN_HOME="$HOME/.cache/autonomous-campaign-selftest"
export CAMPAIGN_ROOT="$CAMPAIGN_HOME/campaign"

passed=0
failed=0

check() {
    local description="$1"
    local expected="$2"
    local actual="$3"
    if [ "$expected" = "$actual" ]; then
        echo "  PASS  $description"
        passed=$((passed + 1))
    else
        echo "  FAIL  $description"
        echo "          expected: $expected"
        echo "          actual  : $actual"
        failed=$((failed + 1))
    fi
}

# A campaign root with the given spec, initialised and ready to tick.
fresh_campaign() {
    rm -rf "$CAMPAIGN_HOME"
    mkdir -p "$CAMPAIGN_HOME"
    cat > "$CAMPAIGN_HOME/spec.json"
    bash "$SCRIPTS/campaign.sh" init "$CAMPAIGN_HOME/spec.json" "$CAMPAIGN_ROOT" > /dev/null
}

# The library, for tests that drive the fold directly.
source "$SCRIPTS/campaign_lib.sh"

minimal_spec() {
    cat <<'JSON'
{"campaign":"selftest",
 "budget":{"gpu_hours_total":10,"max_submissions":10,"api_usd_total":10,
           "deadline":"2099-01-01T00:00+05:30"},
 "stages":[{"id":"S1","gates":[],"runs":[],"decisions":[]}]}
JSON
}

echo "=== fold: a gate that could not be evaluated must not freeze the code ==="
minimal_spec | fresh_campaign
ledger_append GATE_RECORDED '{"stage":"S1","gate":"G2","status":"INSUFFICIENT_CONTEXT","remedy":"NONE","record":""}' > /dev/null
ledger_append STAGE_ENTER '{"stage":"S1"}' > /dev/null
ledger_append GATE_RECORDED '{"stage":"S1","gate":"G2","status":"INSUFFICIENT_CONTEXT","remedy":"NONE","record":""}' > /dev/null
rebuild_snapshot --full
check "INSUFFICIENT_CONTEXT leaves the stage unfrozen" \
      "READY" "$(jq -r '.stages.S1.phase' "$CAMPAIGN_ROOT/state.json")"
ledger_append GATE_RECORDED '{"stage":"S1","gate":"G2","status":"PASS","remedy":"NONE","record":"r.md"}' > /dev/null
rebuild_snapshot --full
check "PASS freezes the stage" \
      "CODE_FROZEN" "$(jq -r '.stages.S1.phase' "$CAMPAIGN_ROOT/state.json")"

echo "=== fold: unparking must not resurrect a halted campaign ==="
minimal_spec | fresh_campaign
ledger_append PARKED '{"question_id":"Q1","question":"?"}' > /dev/null
ledger_append HALTED '{"reason":"user"}' > /dev/null
ledger_append UNPARKED '{"question_id":"Q1","choice":"go"}' > /dev/null
rebuild_snapshot --full
check "a halted campaign stays halted" \
      "HALTED" "$(jq -r '.phase' "$CAMPAIGN_ROOT/state.json")"

minimal_spec | fresh_campaign
ledger_append PARKED '{"question_id":"Q1","question":"?"}' > /dev/null
ledger_append UNPARKED '{"question_id":"Q1","choice":"go"}' > /dev/null
rebuild_snapshot --full
check "a parked campaign still resumes" \
      "RUNNING" "$(jq -r '.phase' "$CAMPAIGN_ROOT/state.json")"

echo "=== fold: a branch's set map reaches somewhere readable ==="
minimal_spec | fresh_campaign
ledger_append DECISION_TAKEN '{"decision_id":"D1","branch":{"next":"S2","set":{"v3_launch":"same_wave"}}}' > /dev/null
rebuild_snapshot --full
check "set values land in .settings" \
      "same_wave" "$(jq -r '.settings.v3_launch' "$CAMPAIGN_ROOT/state.json")"

echo "=== fold: intent timestamp and per-stage submission counter ==="
minimal_spec | fresh_campaign
ledger_append STAGE_ENTER '{"stage":"S1"}' > /dev/null
ledger_append SUBMIT_INTENT '{"run_id":"r1","attempt":1,"stage":"S1","idempotency_key":"k","job_name":"cabc","gpu_minutes":60}' > /dev/null
ledger_append SUBMIT_COMMITTED '{"run_id":"r1","job_id":"1.pbs","recovered":false}' > /dev/null
rebuild_snapshot --full
check "the intent carries a timestamp" \
      "true" "$(jq -r '.runs.r1.intent_ts != null' "$CAMPAIGN_ROOT/state.json")"
check "the stage counts its own submissions" \
      "1" "$(jq -r '.stages.S1.submissions' "$CAMPAIGN_ROOT/state.json")"

echo "=== integrity: a hand-edited snapshot is detected ==="
snapshot_matches_ledger
check "an honest snapshot matches its ledger" "0" "$?"
jq '.phase = "COMPLETE"' "$CAMPAIGN_ROOT/state.json" > "$CAMPAIGN_ROOT/state.tampered"
mv "$CAMPAIGN_ROOT/state.tampered" "$CAMPAIGN_ROOT/state.json"
snapshot_matches_ledger
check "a tampered snapshot does not" "1" "$?"

echo "=== ledger: an append that cannot reach disk stops the process ==="
minimal_spec | fresh_campaign
rm -f "$CAMPAIGN_ROOT/ledger.jsonl"
mkdir -p "$CAMPAIGN_ROOT/ledger.jsonl"          # a directory cannot be appended to
( ledger_append STAGE_ENTER '{"stage":"S1"}' > /dev/null 2>&1 )
check "ledger_append exits non-zero when the write fails" "1" "$?"
rmdir "$CAMPAIGN_ROOT/ledger.jsonl"

echo "=== budget: a wave cannot spend the same headroom twice ==="
minimal_spec | fresh_campaign
jq '.budget.gpu_hours_total = 1.5' "$CAMPAIGN_HOME/spec.json" > "$CAMPAIGN_ROOT/campaign.json"
budget_allows 60 > /dev/null 2>&1
check "the first 60 gpu-minutes of a 90-minute budget are allowed" "0" "$?"
ledger_append SUBMIT_INTENT '{"run_id":"r1","attempt":1,"stage":null,"idempotency_key":"k","job_name":"c1","gpu_minutes":60}' > /dev/null
budget_allows 60 > /dev/null 2>&1
check "the second 60 is refused against the refolded reservation" "1" "$?"

echo "=== budget: a stage's own submission cap is enforced ==="
minimal_spec | fresh_campaign
jq '.stages[0].budget = {"max_submissions": 1}' "$CAMPAIGN_HOME/spec.json" > "$CAMPAIGN_ROOT/campaign.json"
ledger_append STAGE_ENTER '{"stage":"S1"}' > /dev/null
ledger_append SUBMIT_INTENT '{"run_id":"r1","attempt":1,"stage":"S1","idempotency_key":"k","job_name":"c1","gpu_minutes":10}' > /dev/null
ledger_append SUBMIT_COMMITTED '{"run_id":"r1","job_id":"1.pbs"}' > /dev/null
budget_allows 10 S1 > /dev/null 2>&1
check "a stage capped at one submission refuses the second" "1" "$?"

echo "=== decisions: a predicate that errors parks instead of falling through ==="
rm -rf "$CAMPAIGN_HOME"
mkdir -p "$CAMPAIGN_HOME/artifacts"
echo '{"value":"not a number"}' > "$CAMPAIGN_HOME/artifacts/result.json"
cat <<'JSON' | fresh_campaign
{"campaign":"selftest",
 "budget":{"gpu_hours_total":10,"max_submissions":10,"api_usd_total":10,
           "deadline":"2099-01-01T00:00+05:30"},
 "stages":[{"id":"S1","gates":[],"runs":[],
            "decisions":[{"id":"D1","authority":"may_decide",
                          "source":"artifacts/result.json",
                          "requires":[".value"],
                          "branches":[{"if":".value | tonumber > 3","then":{"next":"S1"}},
                                      {"if":"true","then":{"next":"S1"}}]}]}]}
JSON
mkdir -p "$CAMPAIGN_HOME/artifacts"
echo '{"value":"not a number"}' > "$CAMPAIGN_HOME/artifacts/result.json"
bash "$SCRIPTS/campaign.sh" tick > /dev/null 2>&1
check "a broken predicate parks the decision" \
      "true" "$(jq -r '[.parked[].question_id] | index("D1") != null' "$CAMPAIGN_ROOT/state.json")"
check "no branch was taken over the broken predicate" \
      "null" "$(jq -r '.decisions.D1 // "null"' "$CAMPAIGN_ROOT/state.json")"

echo "=== decisions: results must be harvested and gated before a branch is taken ==="
rm -rf "$CAMPAIGN_HOME"
mkdir -p "$CAMPAIGN_HOME/artifacts"
cat <<'JSON' | fresh_campaign
{"campaign":"selftest",
 "budget":{"gpu_hours_total":10,"max_submissions":10,"api_usd_total":10,
           "deadline":"2099-01-01T00:00+05:30"},
 "stages":[{"id":"S1","gates":["G2","G3"],
            "runs":[{"id":"r1","submit":"scripts/x.sh","gpu_minutes":10}],
            "decisions":[{"id":"D1","authority":"may_decide",
                          "source":"artifacts/result.json",
                          "requires":[".score"],
                          "branches":[{"if":".score > 0","then":{"next":"S1"}}]}]}]}
JSON
mkdir -p "$CAMPAIGN_HOME/artifacts"
echo '{"score": 5}' > "$CAMPAIGN_HOME/artifacts/result.json"
ledger_append STAGE_ENTER '{"stage":"S1"}' > /dev/null
ledger_append SUBMIT_INTENT '{"run_id":"r1","attempt":1,"stage":"S1","idempotency_key":"k","job_name":"c1","gpu_minutes":10}' > /dev/null
ledger_append SUBMIT_COMMITTED '{"run_id":"r1","job_id":"1.pbs"}' > /dev/null
ledger_append RUN_TERMINAL '{"run_id":"r1","outcome":"SUCCEEDED","gpu_minutes_used":10}' > /dev/null
rebuild_snapshot --full
bash "$SCRIPTS/campaign.sh" tick > /dev/null 2>&1
check "an ungated stage does not take its decision" \
      "null" "$(jq -r '.decisions.D1 // "null"' "$CAMPAIGN_ROOT/state.json")"

ledger_append GATE_RECORDED '{"stage":"S1","gate":"G2","status":"PASS","remedy":"NONE","record":"r.md"}' > /dev/null
ledger_append HARVEST_DONE '{"stage":"S1","record":"h.md"}' > /dev/null
ledger_append GATE_RECORDED '{"stage":"S1","gate":"G3","status":"PASS","remedy":"NONE","record":"r.md"}' > /dev/null
rebuild_snapshot --full
bash "$SCRIPTS/campaign.sh" tick > /dev/null 2>&1
check "a harvested and gated stage does take it" \
      "S1" "$(jq -r '.decisions.D1.next // "null"' "$CAMPAIGN_ROOT/state.json")"

echo "=== cells: a manifest that does not parse is a failure, not an empty list ==="
rm -rf "$CAMPAIGN_HOME"
mkdir -p "$CAMPAIGN_HOME/manifests"
printf 'this is not json\n' > "$CAMPAIGN_HOME/manifests/cells.json"
cat <<'JSON' | fresh_campaign
{"campaign":"selftest",
 "budget":{"gpu_hours_total":10,"max_submissions":10,"api_usd_total":10,
           "deadline":"2099-01-01T00:00+05:30"},
 "stages":[{"id":"S1","gates":[],"runs":[],"decisions":[],
            "expected_cells":"manifests/cells.json"}]}
JSON
mkdir -p "$CAMPAIGN_HOME/manifests"
printf 'this is not json\n' > "$CAMPAIGN_HOME/manifests/cells.json"
bash "$SCRIPTS/campaign.sh" tick > /dev/null 2>&1
check "a broken manifest stops the stage completing" \
      "true" "$(jq -r '[.parked[].question_id] | index("cells-S1") != null' "$CAMPAIGN_ROOT/state.json")"

echo "=== inbox: the same command id is never applied twice ==="
minimal_spec | fresh_campaign
printf '%s\n' '{"id":"c1","command":"halt","arg":"first"}' \
              '{"id":"c1","command":"halt","arg":"second"}' > "$CAMPAIGN_ROOT/INBOX.jsonl"
bash "$SCRIPTS/campaign.sh" tick > /dev/null 2>&1
check "a duplicated inbox id halts once" \
      "1" "$(grep -c '"type":"HALTED"' "$CAMPAIGN_ROOT/ledger.jsonl")"

echo "=== records: a gate or harvest must point at a file that exists ==="
minimal_spec | fresh_campaign
bash "$SCRIPTS/campaign.sh" record-gate S1 G2 PASS NONE "nowhere/missing.md" > /dev/null 2>&1
check "a passing gate with no record is refused" "1" "$?"
bash "$SCRIPTS/campaign.sh" harvested S1 "nowhere/missing.md" > /dev/null 2>&1
check "a harvest with no record is refused" "1" "$?"
echo "the review" > "$CAMPAIGN_HOME/review.md"
bash "$SCRIPTS/campaign.sh" record-gate S1 G2 PASS NONE "review.md" > /dev/null 2>&1
check "a passing gate with a real record is accepted" "0" "$?"
bash "$SCRIPTS/campaign.sh" record-gate S1 G3 BLOCKED "fix it" "" > /dev/null 2>&1
check "a blocked gate may still be recorded without one" "0" "$?"

echo "=== controller: a mid-campaign edit to the scripts is recorded ==="
minimal_spec | fresh_campaign
jq '.controller_digest = "0000"' "$CAMPAIGN_ROOT/state.json" > "$CAMPAIGN_ROOT/s.tmp"
mv "$CAMPAIGN_ROOT/s.tmp" "$CAMPAIGN_ROOT/state.json"
bash "$SCRIPTS/campaign.sh" tick > /dev/null 2>&1
check "a changed controller writes CONTROLLER_CHANGED" \
      "1" "$(grep -c '"type":"CONTROLLER_CHANGED"' "$CAMPAIGN_ROOT/ledger.jsonl")"

echo "=== validator: the new mechanical checks fire ==="
rm -rf "$CAMPAIGN_HOME"
mkdir -p "$CAMPAIGN_HOME"
cat > "$CAMPAIGN_HOME/bad_spec.json" <<'JSON'
{"campaign":"bad",
 "g1_adjudication":"reviews/never_written.md",
 "budget":{"gpu_hours_total":-5,"max_submissions":"lots","api_usd_total":10,
           "deadline":"2099-01-01T00:00+05:30"},
 "stages":[{"id":"A","depends_on":["C"],"runs":[{"id":"r1","submit":"../outside/x.sh","gpu_minutes":10}]},
           {"id":"B","depends_on":["A"],"runs":[{"id":"r1","submit":"scripts/y.sh","gpu_minutes":10}]},
           {"id":"C","depends_on":["B"]}]}
JSON
validator_output=$(bash "$SCRIPTS/campaign_validate.sh" "$CAMPAIGN_HOME/bad_spec.json" "$CAMPAIGN_ROOT" 2>&1)
for expected_problem in "gpu_hours_total must be greater than zero" \
                        "max_submissions must be a number" \
                        "g1_adjudication" \
                        "duplicate runs ids: r1" \
                        "cycle through" \
                        "must be relative to the campaign's parent"; do
    if grep -q "$expected_problem" <<< "$validator_output"; then
        echo "  PASS  validator reports: $expected_problem"
        passed=$((passed + 1))
    else
        echo "  FAIL  validator missed: $expected_problem"
        failed=$((failed + 1))
    fi
done

echo
echo "$passed passed, $failed failed"
rm -rf "$CAMPAIGN_HOME"
[ "$failed" -eq 0 ]
