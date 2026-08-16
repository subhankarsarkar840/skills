#!/bin/bash
# Fault-injection suite for reconciliation, against a fake scheduler.
#
#   bash tests/campaign_selftest_pbs.sh
#
# `qstat` and `qselect` are shimmed on PATH so a server outage, a vanished job
# and a job that finished between two ticks can all be produced on demand.
# Nothing here touches the real PBS server and nothing is ever submitted.
#
# The case that matters most is the first one: "PBS says this job is gone" and
# "PBS could not be asked" were once the same answer, and during an outage that
# turned every running job into a FAILED run whose work was then submitted again.

set -uo pipefail

SCRIPTS=$(cd "$(dirname "${BASH_SOURCE[0]}")/../scripts" && pwd)
CAMPAIGN_HOME="$HOME/.cache/autonomous-campaign-pbstest"
export CAMPAIGN_ROOT="$CAMPAIGN_HOME/campaign"
SHIM_DIRECTORY="$CAMPAIGN_HOME/fakebin"

passed=0
failed=0

check() {
    local description="$1" expected="$2" actual="$3"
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

# The shims read their behaviour out of files, so a test can change the fake
# scheduler's mood without rewriting them.
install_shims() {
    mkdir -p "$SHIM_DIRECTORY"
    cat > "$SHIM_DIRECTORY/qstat" <<'SHIM'
#!/bin/bash
if [ "${1:-}" = "-B" ]; then
    exit "$(cat "$FAKE_PBS_DIRECTORY/server_status")"
fi
exit "$(cat "$FAKE_PBS_DIRECTORY/job_status")"
SHIM
    cat > "$SHIM_DIRECTORY/qselect" <<'SHIM'
#!/bin/bash
cat "$FAKE_PBS_DIRECTORY/qselect_output"
exit 0
SHIM
    chmod +x "$SHIM_DIRECTORY/qstat" "$SHIM_DIRECTORY/qselect"
}

# server_status 0 = reachable; job_status 0 = the job is still known.
set_fake_pbs() {
    echo "$1" > "$CAMPAIGN_HOME/fakepbs/server_status"
    echo "$2" > "$CAMPAIGN_HOME/fakepbs/job_status"
    printf '%s' "$3" > "$CAMPAIGN_HOME/fakepbs/qselect_output"
}

fresh_campaign() {
    rm -rf "$CAMPAIGN_HOME"
    mkdir -p "$CAMPAIGN_HOME/fakepbs"
    install_shims
    cat > "$CAMPAIGN_HOME/spec.json" <<'JSON'
{"campaign":"pbstest",
 "budget":{"gpu_hours_total":10,"max_submissions":10,"api_usd_total":10,
           "deadline":"2099-01-01T00:00+05:30"},
 "stages":[{"id":"S1","gates":[],"runs":[],"decisions":[]}]}
JSON
    bash "$SCRIPTS/campaign.sh" init "$CAMPAIGN_HOME/spec.json" "$CAMPAIGN_ROOT" > /dev/null
}

export FAKE_PBS_DIRECTORY="$CAMPAIGN_HOME/fakepbs"
export PATH="$SHIM_DIRECTORY:$PATH"

source "$SCRIPTS/campaign_lib.sh"

write_marker() {
    local run_id="$1" attempt="$2" exit_status="$3" gpu_minutes="$4"
    mkdir -p "$CAMPAIGN_ROOT/runs/$run_id/attempt_$attempt"
    jq -c -n --argjson e "$exit_status" --argjson g "$gpu_minutes" \
        '{exit_status:$e, gpu_minutes_used:$g, job_id:"7.pbs"}' \
        > "$CAMPAIGN_ROOT/runs/$run_id/attempt_$attempt/.terminal.json"
}

# A run sitting at SUBMITTED, ready to be reconciled.
stage_a_submitted_run() {
    ledger_append STAGE_ENTER '{"stage":"S1"}' > /dev/null
    ledger_append SUBMIT_INTENT '{"run_id":"r1","attempt":1,"stage":"S1","idempotency_key":"k","job_name":"cfake","gpu_minutes":60}' > /dev/null
    ledger_append SUBMIT_COMMITTED '{"run_id":"r1","job_id":"7.pbs"}' > /dev/null
    rebuild_snapshot --full
}

run_status() { jq -r '.runs.r1.status // "none"' "$CAMPAIGN_ROOT/state.json"; }

echo "=== a scheduler outage must not look like a wave of finished jobs ==="
fresh_campaign
stage_a_submitted_run
set_fake_pbs 1 1 ""                       # server unreachable
bash "$SCRIPTS/campaign.sh" tick > /dev/null 2>&1
check "an unreachable server leaves the run SUBMITTED" "SUBMITTED" "$(run_status)"
check "and writes no terminal event" \
      "0" "$(grep -c '"type":"RUN_TERMINAL"' "$CAMPAIGN_ROOT/ledger.jsonl")"

echo "=== a job that really left the queue is classified from its marker ==="
fresh_campaign
stage_a_submitted_run
write_marker r1 1 0 45
set_fake_pbs 0 1 ""                       # reachable, job gone
bash "$SCRIPTS/campaign.sh" tick > /dev/null 2>&1
check "a successful marker makes the run SUCCEEDED" "SUCCEEDED" "$(run_status)"
check "and its gpu-minutes are charged to the budget" \
      "45" "$(jq -r '.budget.gpu_minutes_spent' "$CAMPAIGN_ROOT/state.json")"

fresh_campaign
stage_a_submitted_run
set_fake_pbs 0 1 ""                       # reachable, job gone, no marker
bash "$SCRIPTS/campaign.sh" tick > /dev/null 2>&1
check "no marker at all makes the run FAILED" "FAILED" "$(run_status)"

echo "=== an open intent closes three ways and no other ==="
open_an_intent() {
    local intent_ts="$1"
    ledger_append STAGE_ENTER '{"stage":"S1"}' > /dev/null
    ledger_append SUBMIT_INTENT '{"run_id":"r1","attempt":1,"stage":"S1","idempotency_key":"k","job_name":"cfake","gpu_minutes":60}' > /dev/null
    # Rewrite the intent's timestamp to age it, then refold from scratch.
    jq -c --arg ts "$intent_ts" 'if .type == "SUBMIT_INTENT" then .ts = $ts else . end' \
        "$CAMPAIGN_ROOT/ledger.jsonl" > "$CAMPAIGN_ROOT/ledger.aged"
    mv "$CAMPAIGN_ROOT/ledger.aged" "$CAMPAIGN_ROOT/ledger.jsonl"
    rebuild_snapshot --full
}

fresh_campaign
open_an_intent "$(date -Is)"
set_fake_pbs 0 0 "9.pbs"                  # the job is in the queue after all
bash "$SCRIPTS/campaign.sh" tick > /dev/null 2>&1
check "an intent whose job is queued commits" "SUBMITTED" "$(run_status)"
check "with the job id the queue reported" \
      "9.pbs" "$(jq -r '.runs.r1.job_id' "$CAMPAIGN_ROOT/state.json")"

fresh_campaign
open_an_intent "$(date -Is)"
write_marker r1 1 0 30
set_fake_pbs 0 1 ""                       # no job, but the run finished
bash "$SCRIPTS/campaign.sh" tick > /dev/null 2>&1
check "an intent whose run finished between ticks is closed" "SUCCEEDED" "$(run_status)"

fresh_campaign
open_an_intent "$(date -Is -d '2 hours ago')"
set_fake_pbs 0 1 ""                       # no job, no marker, long past the grace
bash "$SCRIPTS/campaign.sh" tick > /dev/null 2>&1
check "an expired intent parks rather than hanging forever" \
      "true" "$(jq -r '[.parked[].question_id] | index("intent-r1") != null' "$CAMPAIGN_ROOT/state.json")"
check "and is never silently resubmitted" "INTENT" "$(run_status)"

fresh_campaign
open_an_intent "$(date -Is)"
set_fake_pbs 0 1 ""                       # no job, no marker, but only seconds old
bash "$SCRIPTS/campaign.sh" tick > /dev/null 2>&1
check "a fresh intent is left alone" "INTENT" "$(run_status)"
check "and parks nothing" "0" "$(jq -r '.parked | length' "$CAMPAIGN_ROOT/state.json")"

echo
echo "$passed passed, $failed failed"
rm -rf "$CAMPAIGN_HOME"
[ "$failed" -eq 0 ]
