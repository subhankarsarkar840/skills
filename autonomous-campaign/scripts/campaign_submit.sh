#!/bin/bash
# Transactional PBS submission for skill `autonomous-campaign`.
#
# The failure this exists to prevent: the controller dies between `qsub`
# returning and the job id reaching the ledger. A naive retry then submits the
# same wave twice and spends the GPU-hours twice, silently.
#
# The fix is that PBS itself holds the record. Every submission carries a job
# name derived from campaign + run + attempt, so "did this already happen" is
# answered by looking at the queue rather than by trusting our own bookkeeping.
#
#   SUBMIT_INTENT  →  qsub  →  reconcile against the queue  →  SUBMIT_COMMITTED
#
# If reconciliation cannot tell whether the job exists, the run is PARKED. It is
# never resubmitted on a guess.
#
# Usage:
#   bash campaign_submit.sh <run_id> <attempt> <gpu_minutes> <submit_script> [args...]

set -uo pipefail

# Drop every lock descriptor inherited from the caller before anything is
# spawned. `qsub` on this cluster reliably outlives the shell that ran it —
# orphaned to PPID 1 and still alive half a minute after printing its job id —
# and any lock descriptor it inherits stays held for as long as it lives. That
# silently blocked later ticks twice: once on the controller's fd 9, and again
# on the tick script's fd 8 the first time it was used.
#
# Closing them here rather than at each call site means a caller that adds a new
# lock cannot reintroduce the bug by forgetting to close it.
exec 8>&- 9>&-

SCRIPT_DIRECTORY=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
source "$SCRIPT_DIRECTORY/campaign_lib.sh"

if [ "$#" -lt 4 ]; then
    echo "usage: campaign_submit.sh <run_id> <attempt> <gpu_minutes> <submit_script> [args...]" >&2
    exit 2
fi

RUN_ID=$1
ATTEMPT=$2
GPU_MINUTES=$3
SUBMIT_SCRIPT=$4
shift 4

CAMPAIGN_NAME=$(jq -r '.campaign' "$(spec_file)")
IDEMPOTENCY_KEY="${CAMPAIGN_NAME}:${RUN_ID}:${ATTEMPT}"

# PBS job names are short in classic PBS Pro, so the key is carried as a hash.
# The full key stays in the ledger; the hash is only how we recognise the job.
JOB_NAME="c$(printf '%s' "$IDEMPOTENCY_KEY" | sha256sum | cut -c1-12)"

# ------------------------------------------------- is this job already out there?

# Returns the job id on stdout if a job with our name exists, empty otherwise.
# Exits 2 if the server cannot be reached at all, which is a different fact from
# "no job" and must never be collapsed into it.
#
# `qselect -N` is the only reliable lookup here. An earlier version parsed
# `qstat -f -u "$USER"`, which returns nothing at all on this PBS Pro build —
# so a job that plainly existed was reported absent, and the deduplication that
# this whole transaction depends on silently did nothing. Verified against a
# live job before and after the change.
find_existing_job() {
    # Reachability first: qselect exits 0 whether or not it matches, so on its
    # own it reports a server that cannot be reached as "no such job".
    pbs_server_is_reachable || return 2

    pbs_job_id_named "$JOB_NAME"
}

# A run that already finished has left the queue entirely, so the queue alone
# cannot answer "did this happen". Campaign jobs write a terminal marker as
# their last act, and that marker is the other half of the answer.
terminal_marker="$CAMPAIGN_ROOT/runs/$RUN_ID/attempt_$ATTEMPT/.terminal.json"

# ------------------------------------------------------------------ preflight

if [ -f "$terminal_marker" ]; then
    echo "run $RUN_ID attempt $ATTEMPT already terminal — nothing to submit"
    exit 0
fi

existing_job=$(find_existing_job)
queue_status=$?

if [ "$queue_status" -eq 2 ]; then
    ledger_append PARKED "$(jq -c -n --arg r "$RUN_ID" \
        '{question_id:("Q-queue-" + $r), question:"qstat unreadable before submission — cannot tell whether this run is already queued", run_id:$r}')" > /dev/null
    journal_note "PARKED $RUN_ID — queue unreadable, refusing to submit blind"
    echo "queue state unknown — parked rather than risk a duplicate submission" >&2
    exit 1
fi

if [ -n "$existing_job" ]; then
    echo "run $RUN_ID attempt $ATTEMPT is already queued as $existing_job — committing, not resubmitting"
    ledger_append SUBMIT_COMMITTED "$(jq -c -n --arg r "$RUN_ID" --arg j "$existing_job" \
        '{run_id:$r, job_id:$j, recovered:true}')" > /dev/null
    exit 0
fi

if ! budget_allows "$GPU_MINUTES" "${CAMPAIGN_STAGE:-}"; then
    journal_note "REFUSED $RUN_ID — budget cap"
    exit 1
fi

# ------------------------------------------------------------- intent, then act

# `attempt` and `stage` are carried on the event because the fold keys per-stage
# budget and the terminal-marker path off them.
ledger_append SUBMIT_INTENT "$(jq -c -n \
    --arg r "$RUN_ID" --arg k "$IDEMPOTENCY_KEY" --arg n "$JOB_NAME" \
    --argjson a "$ATTEMPT" --arg s "${CAMPAIGN_STAGE:-}" \
    --argjson g "$GPU_MINUTES" \
    '{run_id:$r, attempt:$a, stage:(if $s == "" then null else $s end),
      idempotency_key:$k, job_name:$n, gpu_minutes:$g}')" > /dev/null

# The job has to know which run and attempt it is. The controller reconciles
# against `runs/<run_id>/attempt_<n>/.terminal.json`, and nothing else tells the
# script which path that is. PBS Pro forwards neither the submitting environment
# nor positional arguments to a job script, so `-v` is the only channel there
# is; without it every submit script has to hardcode its own identity.
attempt_directory="$CAMPAIGN_ROOT/runs/$RUN_ID/attempt_$ATTEMPT"
mkdir -p "$attempt_directory"

# Bounded like every other scheduler call: a `qsub` that never returns would
# otherwise hold the campaign lock for as long as it hangs. A timeout here is not
# a failed submission — the job may well exist — which is exactly why the queue is
# consulted below rather than the exit status believed.
submit_output=$(timeout "$PBS_COMMAND_TIMEOUT_SECONDS" qsub -N "$JOB_NAME" \
    -v CAMPAIGN_ROOT="$CAMPAIGN_ROOT",CAMPAIGN_RUN_ID="$RUN_ID",CAMPAIGN_ATTEMPT="$ATTEMPT",CAMPAIGN_STAGE="${CAMPAIGN_STAGE:-}" \
    -o "$attempt_directory/pbs.out" -e "$attempt_directory/pbs.err" \
    "$SUBMIT_SCRIPT" "$@" 2>&1)
submit_status=$?

# -------------------------------------------------------------- reconciliation

# The qsub exit status is a hint, not the truth. Whatever it said, the queue is
# consulted before anything is committed.
existing_job=$(find_existing_job)
queue_status=$?

if [ "$queue_status" -eq 2 ]; then
    # We may or may not have submitted, and we cannot look. This is exactly the
    # case that must never be guessed.
    ledger_append PARKED "$(jq -c -n --arg r "$RUN_ID" --arg o "$submit_output" \
        '{question_id:("Q-ambiguous-" + $r), question:"qsub result ambiguous and queue unreadable — a job may or may not exist", run_id:$r, qsub_output:$o}')" > /dev/null
    journal_note "PARKED $RUN_ID — ambiguous submission, human must check qstat"
    exit 1
fi

if [ -n "$existing_job" ]; then
    ledger_append SUBMIT_COMMITTED "$(jq -c -n --arg r "$RUN_ID" --arg j "$existing_job" \
        '{run_id:$r, job_id:$j, recovered:false}')" > /dev/null
    journal_note "SUBMITTED $RUN_ID as $existing_job"
    echo "$existing_job"
    exit 0
fi

# No job, and the queue is readable.

# A qsub that ran out of its own timeout is the ambiguous case again: the request
# may have reached the server after we stopped listening. Recording it as a
# rejection would leave a real job running against a run marked FAILED, so it
# parks like every other thing we cannot see.
if [ "$submit_status" -eq 124 ]; then
    ledger_append PARKED "$(jq -c -n --arg r "$RUN_ID" \
        '{question_id:("Q-qsub-timeout-" + $r), question:"qsub did not return within its timeout — check qstat before resubmitting, a job may exist", run_id:$r}')" > /dev/null
    journal_note "PARKED $RUN_ID — qsub timed out, human must check qstat"
    exit 1
fi

# Any other non-zero qsub is a rejection, not scheduler lag: PBS refuses
# immediately when a resource request is invalid or a cap is exceeded, and the
# job is never queued. Waiting out a grace period on one hides the reason for
# five minutes and then reports it as a timeout. Observed in testing against a
# real cluster that rejects CPU-only jobs.
if [ "$submit_status" -ne 0 ]; then
    ledger_append SUBMIT_FAILED "$(jq -c -n --arg r "$RUN_ID" --arg o "$submit_output" --argjson s "$submit_status" \
        '{run_id:$r, qsub_status:$s, qsub_output:$o}')" > /dev/null
    journal_note "SUBMIT REJECTED $RUN_ID — $submit_output"
    echo "qsub rejected the job: $submit_output" >&2
    exit 1
fi

# qsub succeeded but the job is not visible yet. That is normal for a moment, so
# the intent is left open. `reconcile_open_intents` in campaign.sh is what closes
# it — by finding the job, by finding the run's terminal marker, or by parking
# once INTENT_GRACE_SECONDS have passed and neither has appeared. Expiring it
# here instead could only ever be a no-op, since this process is seconds old.
echo "qsub returned 0 but no job visible yet — intent left open for the next tick" >&2
echo "  qsub said: $submit_output" >&2
exit 0
