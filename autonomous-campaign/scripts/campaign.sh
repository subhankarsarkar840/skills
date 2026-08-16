#!/bin/bash
# The deterministic controller for skill `autonomous-campaign`.
#
# This program decides what happens. A language model only ever *proposes*, and
# only when this program says reasoning is required — implementing a stage,
# running a gate, harvesting, classifying a failure. Budget arithmetic, state
# recovery, job deduplication, branch selection and stage advancement are all
# decided here, because a non-deterministic component in any of those paths can
# spend real GPU-hours twice or lose track of what already ran.
#
# Usage:
#   bash campaign.sh init <spec.json> <campaign_dir>
#   bash campaign.sh tick                      one step; safe to run repeatedly
#   bash campaign.sh status
#   bash campaign.sh verify                    full rebuild from event 1
#   bash campaign.sh implemented <stage> <commit>
#   bash campaign.sh record-gate <stage> <G2|G3> <status> <remedy> <record_path>
#   bash campaign.sh harvested <stage> <record_path>
#   bash campaign.sh retry <run_id> "<reason>"
#   bash campaign.sh answer <question_id> <choice>
#   bash campaign.sh pause | resume | halt
#
# CAMPAIGN_ROOT must be set, except for `init` which creates it.

set -uo pipefail

SCRIPT_DIRECTORY=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

# One digest over every script in this directory.
#
# G-E-13: the controller that reads a wave's decisions is itself an input to
# them, so the ledger has to say which one ran. Hashing `campaign.sh` alone was
# not enough — the fold lives in `campaign_lib.sh`, the submission transaction in
# `campaign_submit.sh`, and either can be patched without `campaign.sh` changing
# by a byte. This directory was edited under a live campaign during the audit
# that found the bug, so it is not a hypothetical.
controller_digest() {
    sha256sum "$SCRIPT_DIRECTORY"/*.sh | sha256sum | cut -d' ' -f1
}

# ------------------------------------------------------------------------ init

campaign_init() {
    local spec_source="$1"
    local root="$2"

    [ -f "$spec_source" ] || { echo "spec '$spec_source' not found" >&2; exit 1; }
    jq -e . "$spec_source" > /dev/null 2>&1 || { echo "spec is not valid JSON" >&2; exit 1; }
    [ -e "$root/ledger.jsonl" ] && { echo "campaign already exists at $root" >&2; exit 1; }

    # A campaign whose blocking findings are unresolved must not be startable.
    local unresolved
    unresolved=$(jq -r '[.blocking_findings // [] | .[]
                         | select(.until_resolved != "resolved") | .id] | join(", ")' "$spec_source")
    if [ -n "$unresolved" ]; then
        echo "spec has unresolved blocking findings: $unresolved" >&2
        exit 1
    fi

    # /tmp is node-local on this cluster, so a campaign there is invisible to
    # every compute node and no run could ever write its terminal marker.
    case "$(readlink -m "$root")" in
        /tmp/*) echo "campaign root must be on shared storage, not /tmp" >&2 ; exit 1 ;;
    esac

    mkdir -p "$root/runs" "$root/artifacts"
    cp "$spec_source" "$root/campaign.json"

    CAMPAIGN_ROOT="$root"
    source "$SCRIPT_DIRECTORY/campaign_lib.sh"

    controller_sha256=$(controller_digest)
    ledger_append CAMPAIGN_START "$(jq -c --arg controller "$controller_sha256" \
        '{campaign:.campaign, plan_of_record:.plan_of_record, controller_sha256:$controller}' \
        "$spec_source")" > /dev/null
    rebuild_snapshot --full
    journal_note "campaign initialised from $spec_source"
    echo "campaign initialised at $root"
}

if [ "${1:-}" = "init" ]; then
    campaign_init "${2:?spec.json required}" "${3:?campaign_dir required}"
    exit 0
fi

: "${CAMPAIGN_ROOT:?CAMPAIGN_ROOT must be set}"
source "$SCRIPT_DIRECTORY/campaign_lib.sh"

spec()  { jq -r "$1" "$(spec_file)"; }
state() { jq -r "$1" "$(snapshot_file)"; }

current_stage() { state '.stage // empty'; }
stage_phase()   { state ".stages[\"$1\"].phase // \"READY\""; }

# True when this question id names a decision in the spec rather than an
# operational problem. Resolving the two takes different work: a decision must
# also be *taken*, an operational park only needs clearing.
spec_declares_decision() {
    jq -e --arg d "$1" '[.stages[] | (.decisions // [])[] | .id] | index($d)' \
        "$(spec_file)" > /dev/null 2>&1
}

# A park raised by a decision is NOT settled by clearing it. The decision stays
# untaken, so the next tick re-evaluates the same predicate against the same
# artifact and parks again — a loop that ends only when the attempt cap halts the
# campaign, three model calls later. Found in testing exactly that way. The
# resolution has to take the decision too, which means it has to name a branch.
#
# Three ways of resolving a park need this, so it lives here rather than in each:
# `resolve` is the agent judging under --parks=agent, `answer` is the user ruling
# at the CLI, and the inbox is the user ruling from their phone. They differ only
# in who gets recorded as having chosen — and in what a refusal should do, which
# is why this returns non-zero instead of exiting. An exit here would abort the
# whole tick when one malformed inbox line arrived.
#
#   take_decision_if_declared <question_id> <next_stage> <verb, for the error> <by>
take_decision_if_declared() {
    local question_id=$1
    local next_stage=$2
    local calling_verb=$3
    local decided_by=$4

    spec_declares_decision "$question_id" || return 0

    if [ -z "$next_stage" ]; then
        echo "'$question_id' is a decision, so resolving it must name the stage to go to:" >&2
        echo "  campaign.sh $calling_verb $question_id <choice> ... <next_stage>" >&2
        echo "valid stages: $(spec '[.stages[].id] | join(", ")')" >&2
        return 1
    fi

    jq -e --arg n "$next_stage" '[.stages[].id] | index($n)' "$(spec_file)" > /dev/null 2>&1 || {
        echo "next stage '$next_stage' is not in the spec" >&2
        return 1
    }

    ledger_append DECISION_TAKEN "$(jq -c -n \
        --arg d "$question_id" --arg n "$next_stage" --arg by "$decided_by" \
        '{decision_id:$d, branch:{next:$n, by:$by}}')" > /dev/null
}

# ------------------------------------------------------------------- the inbox

# Answering a park from the inbox. Returns non-zero when the command cannot be
# applied, so the caller acks it without pretending it worked — the user is on a
# phone and cannot see a shell error, so a refusal has to be pushed to them.
apply_inbox_answer() {
    local question_id=$1
    local choice=$2
    local next_stage=$3

    if ! take_decision_if_declared "$question_id" "$next_stage" answer user; then
        notify_user high "could not answer $question_id" \
            "That question also chooses which stage runs next, so the answer has to name one. Ask me and I will list the options."
        return 1
    fi

    ledger_append UNPARKED "$(jq -c -n \
        --arg q "$question_id" --arg c "$choice" --arg n "$next_stage" \
        '{question_id:$q, choice:$c, next:$n, by:"user"}')" > /dev/null
}

# Retrying a run from the inbox. The attempt cap is the user's own retry budget,
# so asking from the phone does not get to exceed what the CLI verb allows.
apply_inbox_retry() {
    local run_id=$1
    local max_attempts current_attempt

    max_attempts=$(spec '.retry.max_attempts // 2')
    current_attempt=$(state ".runs[\"$run_id\"].attempt // 1")

    if [ "$current_attempt" -ge "$max_attempts" ]; then
        notify_user high "could not retry $run_id" \
            "It has already used $current_attempt of $max_attempts attempts. Retrying again needs the budget raised first."
        return 1
    fi

    # `current_attempt` unchanged, not incremented — `submit_ready_runs` owns the
    # increment. See the `retry` verb for what both ways of getting this wrong do.
    ledger_append RUN_RETRY "$(jq -c -n --arg r "$run_id" --argjson a "$current_attempt" \
        '{run_id:$r, attempt:$a, reason:"asked for from the phone"}')" > /dev/null
}

# Commands arrive as one JSON object per line with an id. Acknowledging by id is
# what stops a command being replayed every tick, and the structure is what keeps
# a phrase the agent interpreted separate from the command it turned into.
process_inbox() {
    [ -f "$(inbox_file)" ] || return 0

    # The snapshot is not refolded inside this loop, so an id acked by the line
    # above is not yet in `.inbox_acked` when the next line is read. Two lines
    # carrying the same id therefore both executed — twice halting, twice
    # retrying, twice answering. This is the second half of the same guard.
    local applied_in_this_pass=""

    local line command_id command_verb command_arg command_outcome
    while IFS= read -r line; do
        jq -e . <<< "$line" > /dev/null 2>&1 || continue
        command_id=$(jq -r '.id // empty' <<< "$line")
        [ -z "$command_id" ] && continue

        # Already acted on — never twice, in this pass or any earlier one.
        if state '.inbox_acked | join(" ")' | grep -qw "$command_id"; then
            continue
        fi
        if printf '%s\n' "$applied_in_this_pass" | grep -qw "$command_id"; then
            continue
        fi
        applied_in_this_pass="$applied_in_this_pass $command_id"

        command_verb=$(jq -r '.command // empty' <<< "$line")
        command_arg=$(jq -r '.arg // empty' <<< "$line")
        command_outcome="applied"

        case "$command_verb" in
            pause)  ledger_append PARKED '{"question_id":"Q-user-pause","question":"paused from the inbox"}' > /dev/null ;;
            resume) ledger_append UNPARKED '{"question_id":"Q-user-pause","choice":"resume"}' > /dev/null ;;
            halt)   ledger_append HALTED "$(jq -c -n --arg r "$command_arg" '{reason:$r}')" > /dev/null ;;
            answer)
                apply_inbox_answer "$command_arg" \
                    "$(jq -r '.choice // "acknowledged"' <<< "$line")" \
                    "$(jq -r '.next // empty' <<< "$line")" \
                    || command_outcome="refused" ;;
            retry)
                apply_inbox_retry "$command_arg" || command_outcome="refused" ;;
            *)  command_outcome="ignored as an unknown command" ;;
        esac

        # Acked either way. A command that cannot be applied now will not become
        # applicable later, and leaving it unacked replays the same refusal —
        # and the same phone push — on every tick from here on.
        ledger_append INBOX_ACK "$(jq -c -n --arg c "$command_id" '{command_id:$c}')" > /dev/null
        journal_note "inbox: $command_verb $command_outcome ($command_id)"
    done < "$(inbox_file)"
}

# ----------------------------------------------------------------- reconciling

# Where a run's terminal marker lives. Its submit script is required to write it
# as its last act, and it is the only evidence that survives the job leaving the
# queue.
terminal_marker_path() {
    local run_id="$1"
    local attempt
    attempt=$(state ".runs[\"$run_id\"].attempt // 1")
    echo "$CAMPAIGN_ROOT/runs/$run_id/attempt_$attempt/.terminal.json"
}

# Turn a run's terminal marker into its RUN_TERMINAL event.
#
# Both reconciliation paths need this — the job that left the queue, and the job
# that started and finished between two ticks — and two copies of "what counts as
# success" could disagree.
#
# G-A-01: a walltime kill burns GPU-hours just as a success does, and the submit
# script's TERM trap records them. Hardcoding 0 for a failure hid that spend from
# the budget guard entirely: four killed 12-hour arms could pass the cap
# invisibly. An absent marker still means 0, because then nothing ran.
record_run_terminal_from_marker() {
    local run_id="$1"
    local marker="$2"
    local outcome="FAILED"
    local gpu_minutes_used=0

    if [ -f "$marker" ]; then
        # Forced to an integer here: every budget figure in this system is an
        # integer, and a float arriving from a marker breaks the shell arithmetic
        # that spends it.
        gpu_minutes_used=$(jq -r '(.gpu_minutes_used // 0)
                                  | if type == "number" then floor else 0 end' "$marker" 2>/dev/null)
        [ -z "$gpu_minutes_used" ] && gpu_minutes_used=0
        if jq -e '.exit_status == 0' "$marker" > /dev/null 2>&1; then
            outcome="SUCCEEDED"
        fi
    fi

    ledger_append RUN_TERMINAL "$(jq -c -n --arg r "$run_id" --arg o "$outcome" \
        --argjson g "$gpu_minutes_used" \
        '{run_id:$r, outcome:$o, gpu_minutes_used:$g}')" > /dev/null

    if [ "$outcome" = "SUCCEEDED" ]; then
        journal_note "run $run_id succeeded"
    else
        journal_note "run $run_id left the queue without a successful terminal marker"
    fi
}

# True when an open intent is older than the grace period.
#
# An intent written before `intent_ts` was recorded has no timestamp. Those are
# left open rather than parked on a guess — the campaign that produced them is
# the one being upgraded, and parking every one of its runs is worse than waiting.
intent_expired() {
    local run_id="$1"
    local intent_ts intent_epoch
    intent_ts=$(state ".runs[\"$run_id\"].intent_ts // empty")
    [ -z "$intent_ts" ] && return 1

    intent_epoch=$(date -d "$intent_ts" +%s 2>/dev/null) || return 1
    [ -n "$intent_epoch" ] || return 1
    [ $(( $(date +%s) - intent_epoch )) -ge "$INTENT_GRACE_SECONDS" ]
}

# Close one open SUBMIT_INTENT by consulting the world, not our memory. An intent
# closes exactly three ways and no other: its job is in the queue, its run left a
# terminal marker behind, or the grace period ran out with neither.
close_one_intent() {
    local run_id="$1"
    local job_name job_id marker

    job_name=$(state ".runs[\"$run_id\"].job_name // empty")
    [ -z "$job_name" ] && return 0

    job_id=$(pbs_job_id_named "$job_name")
    if [ -n "$job_id" ]; then
        ledger_append SUBMIT_COMMITTED "$(jq -c -n --arg r "$run_id" --arg j "$job_id" \
            '{run_id:$r, job_id:$j, recovered:true}')" > /dev/null
        echo "  recovered $run_id -> $job_id"
        return 0
    fi

    # Not in the queue. A short job that started and finished between two ticks is
    # gone from the queue and has left its marker, so the marker is consulted
    # before this is called a fault. Without this the run stayed at INTENT
    # forever and was invisible to every later check.
    marker=$(terminal_marker_path "$run_id")
    if [ -f "$marker" ]; then
        ledger_append SUBMIT_COMMITTED "$(jq -c -n --arg r "$run_id" \
            --arg j "$(jq -r '.job_id // "finished-before-reconcile"' "$marker" 2>/dev/null)" \
            '{run_id:$r, job_id:$j, recovered:true}')" > /dev/null
        record_run_terminal_from_marker "$run_id" "$marker"
        echo "  $run_id finished between ticks — closed from its terminal marker"
        return 0
    fi

    intent_expired "$run_id" || return 0

    park_question "intent-$run_id" \
        "run $run_id has been at SUBMIT_INTENT for over $((INTENT_GRACE_SECONDS / 60)) min with no job in the queue and no terminal marker — check qstat and the PBS logs; it will not be resubmitted on a guess" \
        operational
}

reconcile_open_intents() {
    local run_id

    # Asked once for the whole pass. Every intent below is resolved against the
    # queue, and an unreachable server must stop the pass rather than be read as
    # "no such job" for every run in turn.
    if ! pbs_server_is_reachable; then
        echo "  PBS unreachable — leaving every open intent alone, not guessing"
        return 0
    fi

    for run_id in $(state '.runs | to_entries[] | select(.value.status == "INTENT") | .key'); do
        close_one_intent "$run_id"
    done
}

# A run is terminal when its job has left the queue AND it wrote the marker its
# submit script is required to write. Job absent plus marker absent is a
# failure, not a success.
#
# "PBS says this job is gone" and "PBS could not be asked" were the same answer
# here, and that was the most expensive bug in the file: during a scheduler
# outage or an authentication failure every running job read as finished, every
# one was recorded FAILED, and the retry lane then submitted a second copy of
# work that was still running on the GPUs.
reconcile_running_jobs() {
    local run_id job_id job_known_status

    if ! pbs_server_is_reachable; then
        echo "  PBS unreachable — leaving every running job alone, not guessing"
        return 0
    fi

    for run_id in $(state '.runs | to_entries[] | select(.value.status == "SUBMITTED") | .key'); do
        job_id=$(state ".runs[\"$run_id\"].job_id")

        pbs_job_still_known "$job_id"
        job_known_status=$?

        if [ "$job_known_status" -eq 0 ]; then
            continue                              # still queued or running
        fi
        if [ "$job_known_status" -eq 2 ]; then
            echo "  PBS stopped answering mid-pass — leaving $run_id alone"
            continue
        fi

        record_run_terminal_from_marker "$run_id" "$(terminal_marker_path "$run_id")"
    done
}

# ------------------------------------------------------------------ submitting

# Is the code still the code G2 passed?
#
# "Frozen at G2" was a claim in the documentation and nothing checked it, so a
# stage could pass its review, have its trainer edited an hour later, and submit
# the wave against code no reviewer ever saw. `implemented` already records the
# commit; this compares it with what is actually checked out.
#
# A campaign whose home is not a git repository, or whose stage recorded no
# commit, cannot be checked this way and is reported rather than blocked — the
# gate is not the only thing holding the wave, and refusing every non-git
# campaign would be a new failure rather than a fixed one.
stage_code_matches_frozen_commit() {
    local stage="$1"
    local frozen_commit current_commit

    frozen_commit=$(state ".stages[\"$stage\"].commit // empty")
    if [ -z "$frozen_commit" ] || [ "$frozen_commit" = "unknown" ]; then
        echo "  note: stage $stage recorded no commit at G2, so the freeze cannot be checked" >&2
        return 0
    fi

    current_commit=$(git -C "$CAMPAIGN_ROOT/.." rev-parse HEAD 2>/dev/null)
    if [ -z "$current_commit" ]; then
        echo "  note: $CAMPAIGN_ROOT/.. is not a git repository, so the freeze cannot be checked" >&2
        return 0
    fi

    [ "$current_commit" = "$frozen_commit" ]
}

# Submit every run of the current stage that has not been submitted yet. Only
# once the stage's code is frozen by a passing G2 — that ordering is the reason
# the gate exists.
submit_ready_runs() {
    local stage
    stage=$(current_stage)
    [ -z "$stage" ] && return 0
    [ "$(stage_phase "$stage")" = "CODE_FROZEN" ] || return 0

    if ! stage_code_matches_frozen_commit "$stage"; then
        park_question "freeze-$stage" \
            "the working tree has moved since G2 froze stage $stage — nothing will be submitted until this is settled, because the wave would not be running the reviewed code" \
            operational
        return 0
    fi

    local run_id submit_script gpu_minutes status attempt
    for run_id in $(spec ".stages[] | select(.id==\"$stage\") | (.runs // [])[].id"); do
        status=$(state ".runs[\"$run_id\"].status // \"NEW\"")
        case "$status" in
            NEW|RETRY) : ;;
            *) continue ;;
        esac

        submit_script=$(spec ".stages[] | select(.id==\"$stage\") | .runs[] | select(.id==\"$run_id\") | .submit")
        gpu_minutes=$(spec ".stages[] | select(.id==\"$stage\") | .runs[] | select(.id==\"$run_id\") | .gpu_minutes // 60")
        attempt=$(state ".runs[\"$run_id\"].attempt // 0")
        attempt=$((attempt + 1))

        echo "  submitting $run_id attempt $attempt"
        # 9>&- closes the inherited lock descriptor. Without it a hung qsub keeps
        # the campaign lock held after this controller exits, and every later
        # tick exits quietly having done nothing.
        CAMPAIGN_STAGE="$stage" bash "$SCRIPT_DIRECTORY/campaign_submit.sh" \
            "$run_id" "$attempt" "$gpu_minutes" "$CAMPAIGN_ROOT/../$submit_script" 9>&- 2>&1 | sed 's/^/    /'
    done
}

# ------------------------------------------------------------------ completeness

# G-E-25, first test: a stage with a failed run has no complete result, whatever
# its artifact directory looks like. `stage_runs_terminal` below deliberately
# accepts FAILED, because a failed run still has to be classified; completeness is
# the stricter question and must not reuse that answer. Kept separate for exactly
# that reason — the two look alike and mean opposite things.
stage_runs_all_succeeded() {
    local stage="$1"
    local run_id status
    for run_id in $(spec ".stages[] | select(.id==\"$stage\") | (.runs // [])[].id"); do
        status=$(state ".runs[\"$run_id\"].status // \"NEW\"")
        if [ "$status" != "SUCCEEDED" ]; then
            echo "  run $run_id is $status, not SUCCEEDED — this stage's cells cannot be trusted" >&2
            return 1
        fi
    done
    return 0
}

# G-E-25, second test: the artifact records which run and attempt produced it, and
# that claim is checked against the controller's own state rather than believed.
# An artifact carrying no provenance cannot be checked this way — it is reported
# and allowed, because the run-status test above is what actually guards the stage
# and not every campaign's arms write provenance.
cell_matches_its_run() {
    local cell="$1"
    local cell_path="$CAMPAIGN_ROOT/../$cell"
    local claimed_run claimed_attempt current_attempt

    claimed_run=$(jq -r '.provenance.run_id // empty' "$cell_path" 2>/dev/null)
    if [ -z "$claimed_run" ]; then
        echo "  note: $cell carries no provenance, so its owning run was not verified" >&2
        return 0
    fi

    claimed_attempt=$(jq -r '.provenance.attempt // empty' "$cell_path" 2>/dev/null)
    current_attempt=$(state ".runs[\"$claimed_run\"].attempt // empty")

    if [ "$claimed_attempt" != "$current_attempt" ]; then
        echo "  $cell came from $claimed_run attempt $claimed_attempt," \
             "but that run is now at attempt $current_attempt" >&2
        return 1
    fi
    return 0
}

# Every cell the manifest expects must be present, and must have come from a run
# that actually succeeded, before a stage may be harvested. A missing cell that
# nobody notices is indistinguishable from one dropped because it looked bad.
#
# G-E-25: existence alone was not enough. An arm wrapper that published its
# artifact before knowing the trainer's exit status left a complete-looking cell
# behind when the trainer then failed, and since FAILED counts as terminal, the
# ranking decision was taken over a number nothing had validated. Existence is now
# the first of three tests. Campaigns that declare no `expected_cells` are
# unaffected — the whole check still returns early for them.
stage_cells_complete() {
    local stage="$1"
    local manifest
    manifest=$(spec ".stages[] | select(.id==\"$stage\") | .expected_cells // empty")

    [ -z "$manifest" ] && return 0                       # nothing declared
    local manifest_path="$CAMPAIGN_ROOT/../$manifest"
    [ -f "$manifest_path" ] || { echo "  expected_cells manifest missing: $manifest" >&2; return 1; }

    stage_runs_all_succeeded "$stage" || return 1

    # A manifest that does not parse, or that declares no cells, used to read as
    # "nothing expected, so nothing missing" — the loop below simply had nothing
    # to iterate and the stage passed. A broken manifest is now a failure, which
    # is what it always meant.
    local declared_cells
    declared_cells=$(jq -r '.cells[]' "$manifest_path" 2>/dev/null)
    if [ -z "$declared_cells" ]; then
        echo "  expected_cells manifest $manifest declares no readable .cells list" >&2
        return 1
    fi

    local cell missing=0
    for cell in $declared_cells; do
        if [ ! -e "$CAMPAIGN_ROOT/../$cell" ]; then
            echo "  missing expected cell: $cell" >&2
            missing=$((missing + 1))
            continue
        fi
        cell_matches_its_run "$cell" || missing=$((missing + 1))
    done
    [ "$missing" -eq 0 ]
}

# ------------------------------------------------------------------- decisions

# Whether every run the stage declares has finished, either way.
stage_runs_terminal() {
    local stage="$1"
    local run_id status
    for run_id in $(spec ".stages[] | select(.id==\"$stage\") | (.runs // [])[].id"); do
        status=$(state ".runs[\"$run_id\"].status // \"NEW\"")
        case "$status" in SUCCEEDED|FAILED) : ;; *) return 1 ;; esac
    done
    return 0
}

# Park a must_park decision *with its evidence in hand*.
#
# The earlier version parked the moment the stage was entered, in the same tick
# that submitted its runs. That asked the user "which two arms proceed?" with no
# artifact to read, ignored the decision's own source/requires/branches, and —
# because parking stops the ticks — left nothing to harvest the runs afterwards.
# A must_park decision is a deliberate stop, not an immediate one.
park_must_park_decision() {
    local decision_id="$1" decision="$2" source_path="$3"
    local resolved

    # The legacy shape: no branches, one fixed reason.
    if [ "$(jq '.branches // [] | length' <<< "$decision")" -eq 0 ]; then
        park_question "$decision_id" \
            "$(jq -r '.reason // "decision reserved for the user"' <<< "$decision")" scientific
        return
    fi

    # Branches present: ask the question that fits the evidence. Every branch of a
    # must_park decision must park; one that advances is a spec error, not a route.
    if ! jq -e '[.branches[].then | has("park")] | all' <<< "$decision" > /dev/null 2>&1; then
        park_question "$decision_id" \
            "must_park decision has a branch that advances rather than parks" operational
        return
    fi

    resolved="$CAMPAIGN_ROOT/../$source_path"
    if [ -z "$source_path" ] || [ ! -f "$resolved" ]; then
        park_question "$decision_id" \
            "runs finished but $source_path, which this decision reads, does not exist" operational
        return
    fi
    if ! cell_matches_its_run "$source_path"; then
        park_question "$decision_id" \
            "artifact $source_path came from a different attempt than the run that produced this stage's results" \
            operational
        return
    fi
    if ! required_fields_present "$decision" "$resolved"; then
        park_question "$decision_id" \
            "artifact $source_path is missing a field this decision requires" operational
        return
    fi
    take_first_matching_branch "$decision_id" "$decision" "$resolved"
}

# Are this stage's results finished being results?
#
# A decision reads an artifact and picks a branch, permanently. Evaluating one
# before the stage has been harvested and its gates have passed means the branch
# can be chosen from a file left behind by an earlier attempt, or from a number
# that G3 was about to reject — and the decision is taken before anyone looks.
# The ordering the plan describes is submit → harvest → G3 → decide, and this is
# the check that enforces it rather than assuming it.
stage_results_are_gated() {
    local stage="$1"
    local declared_runs gate gate_status

    declared_runs=$(spec ".stages[] | select(.id==\"$stage\") | (.runs // []) | length")
    if [ "$declared_runs" -gt 0 ]; then
        case "$(stage_phase "$stage")" in
            HARVESTED|GATED|COMPLETE) : ;;
            *) return 1 ;;
        esac
    fi

    for gate in $(spec ".stages[] | select(.id==\"$stage\") | (.gates // [])[]"); do
        gate_status=$(state ".stages[\"$stage\"].gates[\"$gate\"].status // \"NONE\"")
        case "$gate_status" in
            PASS|PASS_WITH_FINDINGS) : ;;
            *) return 1 ;;
        esac
    done

    return 0
}

evaluate_ready_decisions() {
    local stage
    stage=$(current_stage)
    [ -z "$stage" ] && return 0
    stage_results_are_gated "$stage" || return 0

    local decision_id decision authority source_path
    for decision_id in $(spec ".stages[] | select(.id==\"$stage\") | .decisions[]?.id"); do
        jq -e --arg d "$decision_id" '.decisions[$d] // empty' "$(snapshot_file)" > /dev/null 2>&1 && continue

        decision=$(jq -c --arg s "$stage" --arg d "$decision_id" \
            '.stages[] | select(.id==$s) | .decisions[] | select(.id==$d)' "$(spec_file)")
        authority=$(jq -r '.authority' <<< "$decision")
        source_path=$(jq -r '.source // empty' <<< "$decision")

        if [ "$authority" = "must_park" ]; then
            stage_runs_terminal "$stage" || continue

            # G-E-08: terminal is not the same as complete. FAILED counts as
            # terminal, and retry is manual, so a crashed arm would otherwise have
            # the decision written over the top of it before anyone could resubmit.
            # Park the incompleteness instead: it names the missing cells and keeps
            # the retry lane open, where taking the decision would close it.
            if ! stage_cells_complete "$stage"; then
                park_question "cells-$stage" \
                    "stage $stage has terminal runs but missing expected cells — retry the failed arm before this decision is taken" \
                    operational
                continue
            fi

            park_must_park_decision "$decision_id" "$decision" "$source_path"
            continue
        fi

        [ -z "$source_path" ] && continue
        local resolved="$CAMPAIGN_ROOT/../$source_path"
        [ -f "$resolved" ] || continue

        # The artifact must belong to the attempt that actually ran. A file left
        # behind by an earlier attempt reads perfectly well and would choose a
        # branch on evidence that has since been replaced.
        if ! cell_matches_its_run "$source_path"; then
            park_question "$decision_id" \
                "artifact $source_path came from a different attempt than the run that produced this stage's results" \
                operational
            continue
        fi

        if ! required_fields_present "$decision" "$resolved"; then
            park_question "$decision_id" \
                "artifact $source_path is missing a field this decision requires" operational
            continue
        fi
        take_first_matching_branch "$decision_id" "$decision" "$resolved"
    done
}

# Every field a predicate reads must be present before any branch is evaluated.
# In jq `null <= 8` is true, so without this a truncated artifact quietly
# satisfies the first numeric branch — observed in testing.
required_fields_present() {
    local decision="$1" source_path="$2" required field
    required=$(jq -r '.requires // [] | .[]' <<< "$decision")
    [ -z "$required" ] && { echo "  decision declares no 'requires' list" >&2; return 1; }

    for field in $required; do
        if ! jq -e "$field != null" "$source_path" > /dev/null 2>&1; then
            echo "  missing required field $field" >&2
            return 1
        fi
        # G-E-17: jq reads the bare literals NaN and Infinity back as ordinary
        # numbers, so `!= null` happily passes a score nothing ever measured.
        # Trainers now map non-finite to null on the way out; this is the consumer
        # half of that contract, for any producer that does not.
        if jq -e "($field | type) == \"number\" and ($field | isinfinite or isnan)" \
                "$source_path" > /dev/null 2>&1; then
            echo "  required field $field is not a finite number" >&2
            return 1
        fi
    done
    return 0
}

take_first_matching_branch() {
    local decision_id="$1" decision="$2" source_path="$3"
    local branch_count index=0 predicate result predicate_status branch
    branch_count=$(jq '.branches | length' <<< "$decision")

    while [ "$index" -lt "$branch_count" ]; do
        predicate=$(jq -r --argjson i "$index" '.branches[$i].if' <<< "$decision")

        # jq -e exits 0 for a true result, 1 for false or null, and above 1 for
        # an error. The status has to be captured on its own line: read inside an
        # `if ! ...` block it is the status of the negation, which is always 0, so
        # a predicate that could not be evaluated at all read as a plain false and
        # the next branch was taken over a broken artifact.
        result=$(jq -e "$predicate" "$source_path" 2>/dev/null)
        predicate_status=$?

        if [ "$predicate_status" -gt 1 ]; then
            park_question "$decision_id" "predicate failed to evaluate: $predicate" operational
            return
        fi
        if [ "$predicate_status" -eq 1 ]; then
            result=false
        fi

        if [ "$result" = "true" ]; then
            branch=$(jq -c --argjson i "$index" '.branches[$i].then' <<< "$decision")
            if jq -e '.park' <<< "$branch" > /dev/null 2>&1; then
                park_question "$decision_id" "$(jq -r '.park.question' <<< "$branch")" scientific
            else
                ledger_append DECISION_TAKEN "$(jq -c -n --arg d "$decision_id" --argjson b "$branch" \
                    '{decision_id:$d, branch:$b}')" > /dev/null
                journal_note "decision $decision_id -> $(jq -c . <<< "$branch")"
            fi
            return
        fi
        index=$((index + 1))
    done

    park_question "$decision_id" "no branch matched — evidence fits no registered outcome" scientific
}

# Park a question, tagged with what kind of question it is.
#
#   operational — infrastructure, spec bugs, dead nodes, truncated artifacts.
#                 An agent plus the advisor can adjudicate these from evidence.
#   scientific  — what a result means, or a threshold the plan never named.
#
# Both classes are auto-resolved under `--parks=agent`, so the class does not
# gate anything. It is carried into the ledger so `DECISIONS_TAKEN.md` can show
# the user which judgments were mere plumbing and which ones actually chose
# something about the science — that is the difference between an arm worth
# rerunning and one worth ignoring.
#
#   park_question <question_id> <question> [operational|scientific]
park_question() {
    local question_id="$1"
    local question="$2"
    local question_class="${3:-scientific}"

    # Idempotent: a question already open is not parked again, so the tick loop
    # cannot append a duplicate every few minutes.
    jq -e --arg q "$question_id" '[.parked[].question_id] | index($q)' "$(snapshot_file)" > /dev/null 2>&1 && return 0

    ledger_append PARKED "$(jq -c -n --arg q "$question_id" --arg t "$question" --arg c "$question_class" \
        '{question_id:$q, question:$t, class:$c}')" > /dev/null
    journal_note "PARKED [$question_class] $question_id — $question"

    notify_user high "parked: $question_id" "$question"
}

# Fire-and-forget push to the user's phone. The notifier already swallows its own
# failures; the guard here is only so a partially installed skill cannot break a
# tick. `9>&-` keeps curl from inheriting the campaign lock.
notify_user() {
    [ -x "$SCRIPT_DIRECTORY/campaign_notify.sh" ] || return 0
    bash "$SCRIPT_DIRECTORY/campaign_notify.sh" "$1" "$2" "$3" 9>&- || true
}

# `wait`  — stop at every park until the user answers. The original behaviour,
#           and the default, because it is the one that cannot surprise anyone.
# `agent` — a disposable agent session judges every park and the campaign
#           carries on. Every such judgment is recorded for later audit.
park_mode() {
    spec '.park_mode // "wait"'
}

# ----------------------------------------------------------- stage advancement

# A stage completes only when its runs are terminal, its cells are complete, its
# gates have passed and its decisions are taken. Then the campaign moves to the
# stage the decision named, or finishes.
advance_stage_if_done() {
    local stage
    stage=$(current_stage)
    [ -z "$stage" ] && return 0

    # An already-complete stage skips the completion checks and goes straight to
    # advancement. Returning here instead — as an earlier version did — meant a
    # stage that completed and then parked could never move again, because the
    # advancement code lives below the checks.
    if [ "$(stage_phase "$stage")" = "COMPLETE" ]; then
        advance_to_next_stage "$stage"
        return 0
    fi

    local run_id status
    for run_id in $(spec ".stages[] | select(.id==\"$stage\") | (.runs // [])[].id"); do
        status=$(state ".runs[\"$run_id\"].status // \"NEW\"")
        case "$status" in SUCCEEDED|FAILED) : ;; *) return 0 ;; esac
    done

    # Gates that the stage declares must all be recorded and not BLOCKED.
    local gate gate_status
    for gate in $(spec ".stages[] | select(.id==\"$stage\") | (.gates // [])[]"); do
        gate_status=$(state ".stages[\"$stage\"].gates[\"$gate\"].status // \"NONE\"")
        case "$gate_status" in
            PASS|PASS_WITH_FINDINGS) : ;;
            *) return 0 ;;
        esac
    done

    # Every decision the stage declares must be taken.
    local decision_id
    for decision_id in $(spec ".stages[] | select(.id==\"$stage\") | .decisions[]?.id"); do
        jq -e --arg d "$decision_id" '.decisions[$d] // empty' "$(snapshot_file)" > /dev/null 2>&1 || return 0
    done

    # And every cell the manifest expects must exist. Checking this only when
    # deciding whether to harvest was not enough: a stage with no runs and no
    # decisions completed immediately with a declared cell missing.
    if ! stage_cells_complete "$stage"; then
        park_question "cells-$stage" \
            "stage $stage cannot complete — expected cells are missing" operational
        return 0
    fi

    ledger_append STAGE_COMPLETE "$(jq -c -n --arg s "$stage" '{stage:$s}')" > /dev/null
    journal_note "stage $stage complete"

    # The dependency check reads this stage's phase. Without rebuilding first it
    # still reads the pre-append value, and a stage parks on its own dependency
    # — every `depends_on` boundary deadlocked in testing.
    rebuild_snapshot
    advance_to_next_stage "$stage"
}

# Move off a completed stage: to the stage a decision named, or to completion.
advance_to_next_stage() {
    local stage="$1"
    local decision_id next_stage dependency

    next_stage=$(for decision_id in $(spec ".stages[] | select(.id==\"$stage\") | .decisions[]?.id"); do
                     state ".decisions[\"$decision_id\"].next // empty"
                 done | head -1)

    if [ -z "$next_stage" ]; then
        ledger_append CAMPAIGN_COMPLETE "$(jq -c -n --arg s "$stage" '{final_stage:$s}')" > /dev/null
        journal_note "CAMPAIGN COMPLETE after $stage"
        echo "  campaign complete"
        return 0
    fi

    jq -e --arg n "$next_stage" '[.stages[].id] | index($n)' "$(spec_file)" > /dev/null 2>&1 || {
        park_question "advance-$stage" "next stage '$next_stage' is not in the spec" operational; return 0; }

    # A stage may not start before the stages it depends on are complete.
    local dependency
    for dependency in $(spec ".stages[] | select(.id==\"$next_stage\") | (.depends_on // [])[]"); do
        if [ "$(stage_phase "$dependency")" != "COMPLETE" ]; then
            park_question "depends-$next_stage" \
                "stage $next_stage depends on $dependency, which is not complete" operational
            return 0
        fi
    done

    ledger_append STAGE_ENTER "$(jq -c -n --arg s "$next_stage" '{stage:$s}')" > /dev/null
    journal_note "advanced $stage -> $next_stage"
    echo "  advanced $stage -> $next_stage"
}

# -------------------------------------------------------------- park resolution

# How many times one question may be re-parked before the campaign gives up.
#
# This is the loop breaker, and it is not optional. An agent that "resolves" a
# question into a state which immediately re-parks it would otherwise burn a
# model call every tick for the rest of the campaign, and the only evidence
# would be the bill. The tick script's hourly rate cap slows that down; only
# this stops it.
PARK_RESOLUTION_ATTEMPT_CAP=${PARK_RESOLUTION_ATTEMPT_CAP:-3}

# Name the open question an agent should judge, or halt if it has already been
# judged too many times. Only called in `--parks=agent` mode.
report_open_park_for_resolution() {
    local question_id park_count

    question_id=$(state '.parked[0].question_id // empty')
    if [ -z "$question_id" ]; then
        echo "phase is PARKED but no question is open — run 'verify'"
        return 0
    fi

    # `park_counts` counts how many times this question has ever been raised, and
    # survives unparking — so a question the agent keeps failing to settle is
    # visible even though `parked` was cleared between attempts.
    park_count=$(state ".park_counts[\"$question_id\"] // 0")

    if [ "$park_count" -gt "$PARK_RESOLUTION_ATTEMPT_CAP" ]; then
        ledger_append HALTED "$(jq -c -n --arg q "$question_id" --argjson n "$park_count" \
            '{reason:("question " + $q + " was re-parked " + ($n|tostring) + " times")}')" > /dev/null
        journal_note "HALTED — $question_id re-parked $park_count times, past the cap"
        notify_user urgent "campaign HALTED" \
            "$question_id re-parked $park_count times; the agent could not settle it. Needs you."
        rebuild_snapshot
        echo "HALTED — $question_id exceeded the resolution cap"
        return 0
    fi

    echo "NEEDS_AGENT resolve_park:$question_id"
}

# ------------------------------------------------------------------------ tick

# Record it when the controller's own code changes under a running campaign.
#
# Patching a controller mid-campaign is legitimate — fixing a bug in it is how
# this function came to exist — but a wave submitted by one version and harvested
# by another has to be visible in the ledger afterwards, or the record says the
# whole campaign ran on code that never existed.
note_controller_drift() {
    local recorded_digest current_digest
    recorded_digest=$(state '.controller_digest // empty')
    current_digest=$(controller_digest)

    [ -z "$recorded_digest" ] && return 0
    [ "$recorded_digest" = "$current_digest" ] && return 0

    ledger_append CONTROLLER_CHANGED "$(jq -c -n --arg d "$current_digest" --arg was "$recorded_digest" \
        '{digest:$d, previous:$was}')" > /dev/null
    journal_note "controller scripts changed mid-campaign: $recorded_digest -> $current_digest"
    notify_user high "controller changed mid-campaign" \
        "The campaign scripts were edited while this campaign was running. Recorded in the ledger."
    rebuild_snapshot
}

campaign_tick() {
    with_campaign_lock
    rebuild_snapshot || { echo "snapshot rebuild failed — run 'verify'" >&2; exit 1; }

    note_controller_drift

    process_inbox
    rebuild_snapshot

    local phase
    phase=$(state '.phase')

    # A parked campaign under `--parks=agent` is not idle — it needs exactly one
    # thing, an agent to judge the open question. Everything else stays frozen
    # meanwhile: no run is submitted and no stage advances on a question nobody
    # has answered yet.
    if [ "$phase" = "PARKED" ] && [ "$(park_mode)" = "agent" ]; then
        report_open_park_for_resolution
        exit 0
    fi

    if [ "$phase" != "RUNNING" ]; then
        echo "phase is $phase — no transitions taken"
        exit 0
    fi

    # Enter the first stage if the campaign has not started one.
    if [ -z "$(current_stage)" ]; then
        local first_stage
        first_stage=$(spec '.stages[0].id')
        ledger_append STAGE_ENTER "$(jq -c -n --arg s "$first_stage" '{stage:$s}')" > /dev/null
        journal_note "entered first stage $first_stage"
        rebuild_snapshot
    fi

    # Refolded between the two passes, not only after them: an intent closed
    # above becomes a SUBMITTED run, and the job pass reads the run list out of
    # the snapshot. Without this the run it just recovered is invisible to it for
    # a whole tick.
    echo "reconciling intents";    reconcile_open_intents
    rebuild_snapshot
    echo "reconciling jobs";       reconcile_running_jobs
    rebuild_snapshot
    echo "submitting ready runs";  submit_ready_runs
    rebuild_snapshot
    echo "evaluating decisions";   evaluate_ready_decisions
    rebuild_snapshot
    echo "advancing";              advance_stage_if_done
    rebuild_snapshot

    # A park raised during this very tick is handed over now rather than waiting
    # for the next one. On a 30-minute tick interval that delay is dead time for
    # no reason, and it compounds over a campaign with several parks.
    if [ "$(state '.phase')" = "PARKED" ] && [ "$(park_mode)" = "agent" ]; then
        report_open_park_for_resolution
        exit 0
    fi

    local reason
    if reason=$(what_needs_reasoning); then
        echo "NEEDS_AGENT $reason"
    else
        echo "NEEDS_AGENT none"
    fi
}

# The single next thing a model must do, or exit 1 if nothing does. Order
# matters: this is the stage machine's view of what is blocking progress.
what_needs_reasoning() {
    [ "$(state '.phase')" = "RUNNING" ] || return 1

    local stage
    stage=$(current_stage)
    [ -z "$stage" ] && return 1

    if jq -e '[.runs[] | select(.status=="FAILED")] | length > 0' "$(snapshot_file)" > /dev/null; then
        echo "classify_failure"; return 0
    fi

    case "$(stage_phase "$stage")" in
        READY)       echo "implement:$stage"; return 0 ;;
        IMPLEMENTED) echo "gate_g2:$stage";   return 0 ;;
    esac

    # All runs terminal and cells complete, but nothing harvested yet.
    local run_id status all_terminal=1
    for run_id in $(spec ".stages[] | select(.id==\"$stage\") | (.runs // [])[].id"); do
        status=$(state ".runs[\"$run_id\"].status // \"NEW\"")
        case "$status" in SUCCEEDED|FAILED) : ;; *) all_terminal=0 ;; esac
    done

    if [ "$all_terminal" -eq 1 ] && [ "$(stage_phase "$stage")" = "CODE_FROZEN" ]; then
        if stage_cells_complete "$stage"; then
            echo "harvest:$stage"; return 0
        fi
        return 1                       # incomplete cells; nothing to reason about yet
    fi

    if [ "$(stage_phase "$stage")" = "HARVESTED" ]; then
        echo "gate_g3:$stage"; return 0
    fi

    return 1
}

# ---------------------------------------------------------------------- status

campaign_status() {
    rebuild_snapshot
    jq -r '
      "phase        : \(.phase)",
      "stage        : \(.stage // "-")  (\(.stages[.stage // ""].phase // "-"))",
      "ledger rev   : \(.rev)",
      "runs         : \([.runs | to_entries[] | "\(.key)=\(.value.status)"] | join(", ") // "none")",
      "gpu-minutes  : \(.budget.gpu_minutes_spent) spent / \(.budget.gpu_minutes_reserved) reserved",
      "submissions  : \(.budget.submissions)",
      "api spend    : \(.budget.api_cents / 100) USD",
      "parked       : \(if (.parked|length)==0 then "none" else ([.parked[].question_id]|join(", ")) end)"
    ' "$(snapshot_file)"

    if jq -e '(.parked|length) > 0' "$(snapshot_file)" > /dev/null; then
        echo
        echo "OPEN QUESTIONS"
        jq -r '.parked[] | "  \(.question_id): \(.question)"' "$(snapshot_file)"
    fi
}

# ---------------------------------------------------------------- user actions

# Does the record a verb was handed actually exist and hold something?
#
# `record-gate` and `harvested` wrote whatever path they were given straight into
# the ledger, so a mistyped path — or a session that recorded a PASS without
# writing the review up — left an audit trail pointing at nothing, and nothing
# noticed until someone went looking months later. Absolute and campaign-relative
# paths are both accepted because both are natural to type.
record_file_exists() {
    local record_path="$1"
    [ -z "$record_path" ] && return 1
    [ -s "$record_path" ] && return 0
    [ -s "$CAMPAIGN_ROOT/../$record_path" ]
}

case "${1:-}" in
    tick)    campaign_tick ;;
    status)  campaign_status ;;
    verify)  rebuild_snapshot --full && echo "rebuilt from $(wc -l < "$(ledger_file)") events" ;;

    implemented)
        with_campaign_lock
        ledger_append STAGE_IMPLEMENTED "$(jq -c -n --arg s "${2:?stage}" --arg c "${3:-unknown}" \
            '{stage:$s, commit:$c}')" > /dev/null
        journal_note "stage ${2} implemented at ${3:-unknown}"
        rebuild_snapshot ;;

    record-gate)
        with_campaign_lock
        gate_status="${4:?status}"
        case "$gate_status" in
            PASS|PASS_WITH_FINDINGS|BLOCKED|INSUFFICIENT_CONTEXT) : ;;
            *) echo "invalid gate status '$gate_status'" >&2; exit 1 ;;
        esac
        # A gate that passed released a wave of GPU jobs, so it has to name the
        # record it wrote. A blocked or unevaluable gate may legitimately have
        # produced nothing yet, and refusing it would leave the campaign unable to
        # record that it was blocked at all.
        case "$gate_status" in
            PASS|PASS_WITH_FINDINGS)
                if ! record_file_exists "${6:-}"; then
                    echo "gate ${3} on ${2} reports $gate_status but its record '${6:-<none given>}' does not exist or is empty" >&2
                    echo "a passing gate must name the file it wrote" >&2
                    exit 1
                fi ;;
        esac
        ledger_append GATE_RECORDED "$(jq -c -n --arg s "${2:?stage}" --arg g "${3:?gate}" \
            --arg st "$gate_status" --arg r "${5:-NONE}" --arg rec "${6:-}" \
            '{stage:$s, gate:$g, status:$st, remedy:$r, record:$rec}')" > /dev/null
        journal_note "gate ${3} on ${2}: $gate_status (${5:-NONE})"
        # A blocked gate stops the campaign; it is never worked around.
        #
        # G2 is classed operational because the legitimate response to blocked
        # code is to fix the code and re-gate, which the authority matrix already
        # allows. G3 is scientific: a blocked results gate is a dispute about
        # what the numbers mean, and that is the user's to settle.
        if [ "$gate_status" = "BLOCKED" ] || [ "$gate_status" = "INSUFFICIENT_CONTEXT" ]; then
            gate_park_class=scientific
            [ "${3}" = "G2" ] && gate_park_class=operational
            rebuild_snapshot
            park_question "gate-${3}-${2}" \
                "gate ${3} on stage ${2} returned $gate_status" "$gate_park_class"
        fi
        rebuild_snapshot
        campaign_status ;;

    harvested)
        with_campaign_lock
        # The harvest record is what G3 reviews and what the decision below it
        # reads about. Accepting a path to a file nobody wrote let a stage march
        # on from a harvest that never happened.
        if ! record_file_exists "${3:?record path}"; then
            echo "harvest record '${3}' does not exist or is empty" >&2
            exit 1
        fi
        ledger_append HARVEST_DONE "$(jq -c -n --arg s "${2:?stage}" --arg r "${3:?record path}" \
            '{stage:$s, record:$r}')" > /dev/null
        journal_note "harvested ${2} -> ${3}"
        rebuild_snapshot ;;

    retry)
        with_campaign_lock
        run_id="${2:?run_id}"
        max_attempts=$(spec '.retry.max_attempts // 2')
        current_attempt=$(state ".runs[\"$run_id\"].attempt // 1")
        if [ "$current_attempt" -ge "$max_attempts" ]; then
            echo "run $run_id has used $current_attempt of $max_attempts attempts — parking instead" >&2
            park_question "retries-$run_id" \
                "run $run_id exhausted its retry budget after $current_attempt attempts" operational
        else
            # Carry the counter forward unchanged. `submit_ready_runs` owns the
            # increment and adds one when it submits, so recording
            # `current_attempt` here makes the next submission current + 1.
            #
            # Both ways of getting this wrong have now been seen in a live
            # campaign. Recording `current_attempt + 1` made the sequence run
            # 1, 3, 5, because the submitter's own increment landed on top of
            # it. Omitting the field was worse: the fold assigns
            # `.attempt = $e.data.attempt` unconditionally, so a missing field
            # writes null, the submitter reads it back as 0 and re-requests
            # attempt 1 forever against a directory that already holds a
            # terminal marker. The campaign sits at RUNNING doing nothing and
            # only the staleness watchdog notices.
            ledger_append RUN_RETRY "$(jq -c -n --arg r "$run_id" --argjson a "$current_attempt" \
                --arg why "${3:-unspecified}" '{run_id:$r, attempt:$a, reason:$why}')" > /dev/null
            journal_note "retry $run_id after attempt $current_attempt — ${3:-unspecified}"
        fi
        rebuild_snapshot ;;

    spend)
        with_campaign_lock
        record_api_spend "${2:?cents}"
        rebuild_snapshot ;;

    # How the user rules on a park. The fourth argument is only needed when the
    # question names a decision, and the command says so and refuses if it is
    # missing rather than clearing the park into a re-park loop.
    #
    #   campaign.sh answer <question_id> <choice> [next_stage]
    answer)
        with_campaign_lock
        question_id="${2:?question_id}"
        next_stage="${4:-}"

        take_decision_if_declared "$question_id" "$next_stage" answer user || exit 1

        ledger_append UNPARKED "$(jq -c -n \
            --arg q "$question_id" --arg c "${3:?choice}" --arg n "$next_stage" \
            '{question_id:$q, choice:$c, next:$n, by:"user"}')" > /dev/null
        journal_note "user answered ${question_id} -> ${3}"
        rebuild_snapshot
        campaign_status ;;

    # How an agent commits a judgment in `--parks=agent` mode. Separate from
    # `answer` because `by:"agent"` is what puts the decision into the audit
    # trail — the user must be able to tell, months later, which calls were
    # theirs and which were made for them at 3am.
    #
    #   campaign.sh resolve <question_id> <choice> <rationale> [advisor] [next_stage]
    resolve)
        with_campaign_lock
        question_id="${2:?question_id}"
        next_stage="${6:-}"

        take_decision_if_declared "$question_id" "$next_stage" resolve agent || exit 1

        ledger_append UNPARKED "$(jq -c -n \
            --arg q "$question_id" --arg c "${3:?choice}" \
            --arg r "${4:?rationale — say why, this is the audit trail}" \
            --arg a "${5:-not_consulted}" --arg n "$next_stage" \
            '{question_id:$q, choice:$c, rationale:$r, advisor:$a, next:$n, by:"agent"}')" > /dev/null

        journal_note "agent resolved ${question_id} -> ${3} (advisor: ${5:-not_consulted}) — ${4}"
        notify_user default "agent decided: ${question_id}" "${3} — ${4}"
        rebuild_snapshot ;;

    pause)
        with_campaign_lock
        ledger_append PARKED '{"question_id":"Q-user-pause","question":"paused by the user"}' > /dev/null
        journal_note "paused by user"; rebuild_snapshot; campaign_status ;;
    resume)
        with_campaign_lock
        ledger_append UNPARKED '{"question_id":"Q-user-pause","choice":"resume"}' > /dev/null
        journal_note "resumed by user"; rebuild_snapshot; campaign_status ;;
    halt)
        with_campaign_lock
        ledger_append HALTED "$(jq -c -n --arg r "${2:-user requested}" '{reason:$r}')" > /dev/null
        journal_note "HALTED — ${2:-user requested}"; rebuild_snapshot; campaign_status ;;
    *)
        echo "usage: campaign.sh init|tick|status|verify|implemented|record-gate|harvested|retry|spend|answer|pause|resume|halt" >&2
        exit 2 ;;
esac
