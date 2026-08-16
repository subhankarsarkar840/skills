#!/bin/bash
# Shared state handling for skill `autonomous-campaign`. Sourced, never run.
#
# The campaign's memory is an append-only ledger of events. `state.json` is a
# snapshot derived from it and is always disposable — if it is missing, torn, or
# disagrees with the ledger, it is rebuilt. Nothing is ever edited in place.
#
# All money and time arithmetic is in integers (gpu-minutes, wall minutes, US
# cents) because bash cannot do floating point and a rounding bug in a budget
# check is a bug that spends real GPU-hours.

set -uo pipefail

campaign_dir()   { echo "$CAMPAIGN_ROOT"; }
ledger_file()    { echo "$CAMPAIGN_ROOT/ledger.jsonl"; }
snapshot_file()  { echo "$CAMPAIGN_ROOT/state.json"; }
spec_file()      { echo "$CAMPAIGN_ROOT/campaign.json"; }
journal_file()   { echo "$CAMPAIGN_ROOT/JOURNAL.md"; }
inbox_file()     { echo "$CAMPAIGN_ROOT/INBOX.jsonl"; }
lock_file()      { echo "$CAMPAIGN_ROOT/.lock"; }

now_iso() { date -Is; }

# ------------------------------------------------------------------- locking

# Every mutation runs under this lock. Two ticks that overlap could submit the
# same wave twice, which is the most expensive mistake available here.
#
# **Every child must be spawned with `9>&-`.** A child inherits this descriptor
# and keeps the lock alive after the controller exits — a hung `qsub` did
# exactly that in testing and silently blocked every later tick, which on a long
# campaign is indistinguishable from a healthy but idle system. Closing the fd
# in children is the fix; the holder report below is how it gets diagnosed if it
# ever happens again.
with_campaign_lock() {
    exec 9>"$(lock_file)"
    if ! flock -n 9; then
        echo "another campaign process holds the lock — exiting quietly" >&2
        if command -v fuser > /dev/null; then
            echo "  holder(s): $(fuser "$(lock_file)" 2>&1 | tr '\n' ' ')" >&2
        fi
        exit 0
    fi
}

# --------------------------------------------------------------------- ledger

# Append one event. The event id is the line count, so it is monotonic by
# construction and needs no counter that could drift from the file.
#
# **This function exits the whole process if the event does not reach disk.**
# That is deliberate and it is the transaction guarantee the campaign rests on:
# the caller directly below this is `campaign_submit.sh`, which appends
# SUBMIT_INTENT and then runs `qsub`. A silently failed append there — disk full,
# quota exceeded, a read-only mount — produces a real GPU job that the ledger has
# no record of, which is the one state recovery cannot repair. There is no case
# where continuing after a failed ledger write is correct, so no caller is given
# the chance to ignore it.
ledger_append() {
    local event_type="$1"
    local event_data="$2"
    local ledger next_id event_line
    ledger=$(ledger_file)

    touch "$ledger" || { echo "ledger_append: cannot write $ledger" >&2; exit 1; }
    next_id=$(( $(wc -l < "$ledger") + 1 ))

    # Built with jq rather than string concatenation so a quote inside the data
    # can never produce a malformed line that breaks every later rebuild. Built
    # into a variable first so a malformed payload is caught before anything is
    # written, rather than leaving half a line behind.
    event_line=$(jq -c -n \
        --argjson id "$next_id" \
        --arg ts "$(now_iso)" \
        --arg type "$event_type" \
        --argjson data "$event_data" \
        '{event_id:$id, ts:$ts, type:$type, data:$data}')
    if [ -z "$event_line" ]; then
        echo "ledger_append: could not build the $event_type event — refusing to continue" >&2
        exit 1
    fi

    printf '%s\n' "$event_line" >> "$ledger"

    # A failed write can still leave the shell's exit status at 0 on some
    # filesystems, so the line count is checked rather than trusted.
    if [ "$(wc -l < "$ledger")" -ne "$next_id" ]; then
        echo "ledger_append: the $event_type event did not reach disk — refusing to continue" >&2
        exit 1
    fi

    echo "$next_id"
}

# The empty state every fold starts from.
#
# `park_counts` and `judgments` exist for `--parks=agent` mode. The first caps
# how many times one question may be auto-resolved before the campaign gives up
# and halts — without it a park the agent "resolves" into an immediate re-park
# loops for the rest of the campaign. The second is the audit trail: every
# decision an agent made on the user's behalf, kept so a wrong call can be found
# and its arm rerun.
# `settings` collects the `set` maps that taken decisions carry. A branch that
# says {"next":"P1.1","set":{"v3_launch":"same_wave"}} is choosing a stage *and*
# recording a knob for it; without this the knob was stored inside the decision
# and nothing could read it. Submit scripts read `.settings` out of state.json.
#
# `controller_digest` is the version of the scripts that ran, so a controller
# patched under a live campaign is visible in the record rather than invisible.
initial_state() {
    jq -n '{rev:0, phase:"IDLE", stage:null, stages:{}, runs:{}, decisions:{},
            parked:[], inbox_acked:[], park_counts:{}, judgments:[], settings:{},
            controller_digest:null,
            budget:{gpu_minutes_reserved:0, gpu_minutes_spent:0,
                    submissions:0, api_cents:0},
            last_event_ts:null}'
}

# One event applied to one state. This is the whole state machine, and it is the
# only place that decides what an event means.
#
# Kept as a jq program in a shell function so both the full and the incremental
# rebuild use exactly the same logic — two folds that could drift would defeat
# the point of having a ledger at all.
fold_program() {
    cat <<'JQ'
    reduce .[] as $e ($seed;
        .rev = $e.event_id
      | .last_event_ts = $e.ts
      | if   $e.type == "CAMPAIGN_START"    then
                .phase = "RUNNING"
              | .controller_digest = ($e.data.controller_sha256 // null)

        # The scripts were patched while this campaign was live. Recorded rather
        # than refused, because fixing a controller bug mid-campaign is a
        # legitimate thing to do — but a wave decided by one version of the code
        # and harvested by another has to be visible in the ledger afterwards.
        elif $e.type == "CONTROLLER_CHANGED" then
                .controller_digest = $e.data.digest

        elif $e.type == "STAGE_ENTER"       then
                .stage = $e.data.stage
              | .stages[$e.data.stage] = ((.stages[$e.data.stage] // {}) +
                    {phase:"READY", gates:{}, gpu_minutes:0})

        elif $e.type == "STAGE_IMPLEMENTED" then
                .stages[$e.data.stage].phase = "IMPLEMENTED"
              | .stages[$e.data.stage].commit = $e.data.commit

        # Only a gate that actually passed advances the stage. Testing for
        # "not BLOCKED" also let INSUFFICIENT_CONTEXT through, so a G2 the
        # reviewers could not even evaluate froze the code and released the wave —
        # the exact outcome the gate exists to prevent.
        elif $e.type == "GATE_RECORDED"     then
                .stages[$e.data.stage].gates[$e.data.gate] =
                    {status:$e.data.status, remedy:$e.data.remedy, record:$e.data.record}
              | ($e.data.status == "PASS" or $e.data.status == "PASS_WITH_FINDINGS") as $passed
              | (if $e.data.gate == "G2" and $passed
                 then .stages[$e.data.stage].phase = "CODE_FROZEN" else . end)
              | (if $e.data.gate == "G3" and $passed
                 then .stages[$e.data.stage].phase = "GATED" else . end)

        # `intent_ts` is what lets the next tick tell a fresh intent from one PBS
        # never registered. Without it an intent whose job never appeared stayed
        # open forever and the run was invisible to every later check.
        elif $e.type == "SUBMIT_INTENT"     then
                .runs[$e.data.run_id] = {status:"INTENT",
                                         attempt:$e.data.attempt,
                                         stage:$e.data.stage,
                                         intent_ts:$e.ts,
                                         idempotency_key:$e.data.idempotency_key,
                                         job_name:$e.data.job_name,
                                         gpu_minutes:$e.data.gpu_minutes}
              | .budget.gpu_minutes_reserved += $e.data.gpu_minutes
              | (if $e.data.stage != null
                 then .stages[$e.data.stage].gpu_minutes += $e.data.gpu_minutes
                 else . end)

        # Submissions are counted per stage as well as per campaign, because a
        # stage may cap itself more tightly and that cap was declarable in the
        # spec long before anything counted against it.
        elif $e.type == "SUBMIT_COMMITTED"  then
                .runs[$e.data.run_id].status = "SUBMITTED"
              | .runs[$e.data.run_id].job_id = $e.data.job_id
              | .budget.submissions += 1
              | (.runs[$e.data.run_id].stage as $stage
                 | if $stage == null then .
                   else .stages[$stage].submissions =
                            ((.stages[$stage].submissions // 0) + 1) end)

        # Without this case a rejected submission left the run at INTENT
        # forever and was re-reconciled on every tick.
        elif $e.type == "SUBMIT_FAILED"     then
                .runs[$e.data.run_id].status = "FAILED"
              | .runs[$e.data.run_id].error = $e.data.qsub_output

        elif $e.type == "RUN_TERMINAL"      then
                .runs[$e.data.run_id].status = $e.data.outcome
              | .budget.gpu_minutes_spent += $e.data.gpu_minutes_used

        # A retry resets the run so the submitter treats it as a new attempt.
        elif $e.type == "RUN_RETRY"         then
                .runs[$e.data.run_id].status = "RETRY"
              | .runs[$e.data.run_id].attempt = $e.data.attempt
              | .runs[$e.data.run_id].retry_reason = $e.data.reason

        elif $e.type == "HARVEST_DONE"      then
                .stages[$e.data.stage].phase = "HARVESTED"
              | .stages[$e.data.stage].record = $e.data.record

        # A branch's `set` map is applied here rather than left inside the
        # decision, so the knob it chose is somewhere a submit script can read it.
        elif $e.type == "DECISION_TAKEN"    then
                .decisions[$e.data.decision_id] = $e.data.branch
              | .settings = ((.settings // {}) + ($e.data.branch.set // {}))

        elif $e.type == "STAGE_COMPLETE"    then
                .stages[$e.data.stage].phase = "COMPLETE"

        # The counter keys off question_id and survives unparking, so a question
        # that keeps coming back is visible even though `parked` was cleared in
        # between. `campaign.sh` halts once it passes the cap.
        elif $e.type == "PARKED"            then
                .phase = "PARKED"
              | .parked += [$e.data]
              | .park_counts[$e.data.question_id] =
                    ((.park_counts[$e.data.question_id] // 0) + 1)

        # An agent resolution is recorded in `judgments` as well as clearing the
        # park, because the park itself disappears from state and the user needs
        # to see afterwards what was decided for them, and on what evidence.
        # Clearing the last park resumes a PARKED campaign and nothing else. The
        # unguarded version resurrected a HALTED or COMPLETE campaign into
        # RUNNING, so a late inbox `resume` could restart one that had already
        # been stopped on purpose.
        elif $e.type == "UNPARKED"          then
                .parked = [.parked[] | select(.question_id != $e.data.question_id)]
              | (if (.parked | length) == 0 and .phase == "PARKED"
                 then .phase = "RUNNING" else . end)
              | (if $e.data.by == "agent" then .judgments += [$e.data] else . end)

        elif $e.type == "HALTED"            then .phase = "HALTED"
        elif $e.type == "CAMPAIGN_COMPLETE" then .phase = "COMPLETE"
        elif $e.type == "API_SPEND"         then .budget.api_cents += $e.data.cents
        elif $e.type == "INBOX_ACK"         then .inbox_acked += [$e.data.command_id]
        else . end
    )
JQ
}

# Fold the ledger into a snapshot, writing through a temporary file so a crash
# mid-write cannot leave a half snapshot that a later tick would trust.
#
#   rebuild_snapshot         incremental — folds only events after the snapshot
#   rebuild_snapshot --full  from event 1, ignoring whatever is on disk
#
# Incremental matters over a long campaign: a full fold re-reads every event on
# every tick, which was measured at 6 s for 20k events and gets worse.
rebuild_snapshot() {
    local mode="${1:-incremental}"
    local ledger snapshot temp seed from_rev
    ledger=$(ledger_file)
    snapshot=$(snapshot_file)
    temp="${snapshot}.tmp.$$"

    touch "$ledger"

    seed=$(initial_state)
    from_rev=0

    # Only trust an existing snapshot if it parses and its rev is not ahead of
    # the ledger. Anything else falls back to a full rebuild rather than
    # propagating a corrupt state.
    if [ "$mode" != "--full" ] && [ -f "$snapshot" ]; then
        local existing_rev
        existing_rev=$(jq -r '.rev // -1' "$snapshot" 2>/dev/null || echo -1)
        if [ "$existing_rev" -ge 0 ] && [ "$existing_rev" -le "$(wc -l < "$ledger")" ]; then
            seed=$(cat "$snapshot")
            from_rev=$existing_rev
        fi
    fi

    jq -s --argjson seed "$seed" --argjson from "$from_rev" \
        "[ .[] | select(.event_id > \$from) ] | $(fold_program)" \
        "$ledger" > "$temp" || { rm -f "$temp"; return 1; }

    mv "$temp" "$snapshot"
}

snapshot_get() {
    rebuild_snapshot || return 1
    jq -r "$1" "$(snapshot_file)"
}

# Does the snapshot on disk actually say what the ledger says?
#
#   0  it matches      1  it does not      2  the ledger could not be folded
#
# The incremental rebuild trusts any snapshot whose rev is not ahead of the
# ledger, which means a hand-edited phase, budget or run status survives every
# later tick — the rev never changes, so nothing ever notices. This is the check
# that notices: fold from event 1 into a scratch file and compare. It is too
# expensive for every tick and cheap enough for the watchdog, which is where it
# is called from. Nothing here writes to state.json, so it is safe to run
# alongside a controller that holds the lock.
snapshot_matches_ledger() {
    local rebuilt verdict
    rebuilt=$(mktemp)

    jq -s --argjson seed "$(initial_state)" \
        "$(fold_program)" "$(ledger_file)" > "$rebuilt" 2>/dev/null || {
        rm -f "$rebuilt"
        return 2
    }

    verdict=0
    jq -S . "$rebuilt" > "$rebuilt.sorted" 2>/dev/null
    jq -S . "$(snapshot_file)" 2>/dev/null | diff -q - "$rebuilt.sorted" > /dev/null 2>&1 || verdict=1

    rm -f "$rebuilt" "$rebuilt.sorted"
    return "$verdict"
}

# ------------------------------------------------------------------------- PBS
#
# Every scheduler call goes through these three, for two reasons.
#
# First, a timeout. `qstat` on a wedged PBS server blocks indefinitely, and the
# caller holds the campaign lock while it does, so one hung scheduler call stops
# every later tick for as long as it lasts.
#
# Second, and more important: "PBS says no such job" and "PBS could not be asked"
# are different facts and must never be collapsed. Collapsing them is how a
# scheduler outage becomes a wave of duplicate GPU jobs — every running job looks
# finished, every finished job looks absent, and the controller retries all of
# them.
PBS_COMMAND_TIMEOUT_SECONDS=${PBS_COMMAND_TIMEOUT_SECONDS:-30}

# How long a submitted job may stay invisible to `qselect` before its open intent
# counts as a fault rather than as scheduler lag. Shared by the submitter, which
# leaves the intent open, and the controller, which is what eventually expires it.
INTENT_GRACE_SECONDS=${INTENT_GRACE_SECONDS:-300}

pbs_server_is_reachable() {
    timeout "$PBS_COMMAND_TIMEOUT_SECONDS" qstat -B > /dev/null 2>&1
}

# The job id of a queued or running job with this name, or nothing. Only
# meaningful once `pbs_server_is_reachable` has said yes: `qselect` exits 0
# whether or not it matched, so on its own it reports an unreachable server as
# "no such job".
pbs_job_id_named() {
    timeout "$PBS_COMMAND_TIMEOUT_SECONDS" qselect -N "$1" -u "$USER" 2>/dev/null | head -1
}

# Is this job still known to PBS?
#
#   0  yes, still queued or running      1  no      2  PBS could not be asked
pbs_job_still_known() {
    pbs_server_is_reachable || return 2
    timeout "$PBS_COMMAND_TIMEOUT_SECONDS" qstat "$1" > /dev/null 2>&1
}

# --------------------------------------------------------------------- budget

# Returns 0 if the reservation fits every cap, 1 otherwise. Called before a
# submission is even intended, so a refusal costs nothing.
#
#   budget_allows <gpu_minutes> [stage_id]
budget_allows() {
    local wanted_gpu_minutes="$1"
    local stage_id="${2:-}"
    local spec snapshot
    spec=$(spec_file)
    snapshot=$(snapshot_file)

    # Refold before reading. A wave submits its runs one process at a time, and
    # each one appends its own SUBMIT_INTENT to the ledger without refreshing the
    # snapshot — so without this every run in the wave checked the same figures
    # the first one saw, and four individually-affordable jobs could pass a cap
    # they collectively broke. The fold is incremental, so this costs one jq pass
    # over the events added since the last rebuild.
    rebuild_snapshot || { echo "budget: snapshot rebuild failed — refusing" >&2; return 1; }

    local cap_gpu_minutes cap_submissions cap_api_cents
    cap_gpu_minutes=$(jq -r '.budget.gpu_hours_total * 60 | floor' "$spec")
    cap_submissions=$(jq -r '.budget.max_submissions' "$spec")
    cap_api_cents=$(jq -r '.budget.api_usd_total * 100 | floor' "$spec")

    local used_gpu_minutes used_submissions used_api_cents
    used_gpu_minutes=$(jq -r '.budget.gpu_minutes_reserved' "$snapshot")
    used_submissions=$(jq -r '.budget.submissions' "$snapshot")
    used_api_cents=$(jq -r '.budget.api_cents' "$snapshot")

    if [ $((used_gpu_minutes + wanted_gpu_minutes)) -gt "$cap_gpu_minutes" ]; then
        echo "budget: campaign gpu-minute cap reached ($used_gpu_minutes + $wanted_gpu_minutes > $cap_gpu_minutes)" >&2
        return 1
    fi
    if [ "$used_submissions" -ge "$cap_submissions" ]; then
        echo "budget: submission cap reached ($used_submissions >= $cap_submissions)" >&2
        return 1
    fi
    if [ "$used_api_cents" -ge "$cap_api_cents" ]; then
        echo "budget: API spend cap reached" >&2
        return 1
    fi

    # A stage may cap itself more tightly than the campaign.
    if [ -n "$stage_id" ] && ! stage_budget_allows "$wanted_gpu_minutes" "$stage_id"; then
        return 1
    fi

    local deadline_epoch
    deadline_epoch=$(date -d "$(jq -r '.budget.deadline' "$spec")" +%s 2>/dev/null || echo 0)
    if [ "$deadline_epoch" -gt 0 ] && [ "$(date +%s)" -gt "$deadline_epoch" ]; then
        echo "budget: campaign deadline passed" >&2
        return 1
    fi

    return 0
}

# The caps one stage may declare for itself: gpu-hours and submissions. Both are
# optional; a stage that declares neither is bounded only by the campaign.
#
# The submission cap was declarable in the spec and counted by nobody, so a stage
# that kept retrying its runs could submit any number of jobs as long as the
# campaign-wide cap held.
#
#   stage_budget_allows <gpu_minutes> <stage_id>
stage_budget_allows() {
    local wanted_gpu_minutes="$1"
    local stage_id="$2"
    local spec snapshot gpu_minute_cap gpu_minutes_used submission_cap submissions_used
    spec=$(spec_file)
    snapshot=$(snapshot_file)

    gpu_minute_cap=$(jq -r --arg s "$stage_id" \
        '(.stages[] | select(.id==$s) | .budget.gpu_hours // empty) * 60 | floor' "$spec" 2>/dev/null)
    if [ -n "$gpu_minute_cap" ] && [ "$gpu_minute_cap" != "null" ]; then
        gpu_minutes_used=$(jq -r --arg s "$stage_id" '.stages[$s].gpu_minutes // 0' "$snapshot")
        if [ $((gpu_minutes_used + wanted_gpu_minutes)) -gt "$gpu_minute_cap" ]; then
            echo "budget: stage $stage_id gpu-minute cap reached ($gpu_minutes_used + $wanted_gpu_minutes > $gpu_minute_cap)" >&2
            return 1
        fi
    fi

    submission_cap=$(jq -r --arg s "$stage_id" \
        '.stages[] | select(.id==$s) | .budget.max_submissions // empty' "$spec" 2>/dev/null)
    if [ -n "$submission_cap" ] && [ "$submission_cap" != "null" ]; then
        submissions_used=$(jq -r --arg s "$stage_id" '.stages[$s].submissions // 0' "$snapshot")
        if [ "$submissions_used" -ge "$submission_cap" ]; then
            echo "budget: stage $stage_id submission cap reached ($submissions_used >= $submission_cap)" >&2
            return 1
        fi
    fi

    return 0
}

# Every model invocation costs money and the cap is meaningless unless someone
# records it. The controller calls this after each agent turn.
record_api_spend() {
    ledger_append API_SPEND "$(jq -c -n --argjson c "$1" '{cents:$c}')" > /dev/null
}

# -------------------------------------------------------------------- journal

journal_note() {
    printf '%s  %s\n' "$(now_iso)" "$1" >> "$(journal_file)"
}
