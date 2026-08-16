#!/bin/bash
# Cron entry point for skill `autonomous-campaign`. This is the only thing that
# needs to survive across sessions, so it is deliberately small and dumb.
#
# Install with something like:
#   */17 * * * * CAMPAIGN_ROOT=/path/to/campaign bash ~/skills/autonomous-campaign/scripts/campaign_tick.sh >> /path/to/campaign/tick.log 2>&1
#
# An off-minute interval is deliberate: every cron on the planet fires at :00.
#
# The controller runs first and decides, deterministically, whether a model is
# needed at all. A well-specified campaign spends most ticks doing nothing but
# reconciling, and costs nothing.

set -uo pipefail

: "${CAMPAIGN_ROOT:?CAMPAIGN_ROOT must be set in the cron entry}"

SCRIPT_DIRECTORY=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

# The controller's own lock is released the moment `campaign.sh tick` exits, and
# the model call happens after that. So on any cron interval shorter than the
# model's latency, two ticks both see the same NEEDS_AGENT and both spawn an
# agent for it — two sessions doing the same job, and for `retry` or
# `record-gate` that means two events where there should be one.
#
# This lock covers the tick *and* the reasoning that follows it. A second cron
# firing while the first is still thinking exits quietly, which is the correct
# behaviour: the work is already in hand.
exec 8>"$CAMPAIGN_ROOT/.tick.lock"
if ! flock -n 8; then
    echo "$(date -Is) a tick is still in progress — exiting quietly"
    exit 0
fi

# The heartbeat the watchdog reads. Written here, once the lock is held and
# before anything can fail, because it answers "is the controller running at
# all?" — a question the ledger cannot answer. A campaign waiting on four 12-hour
# jobs writes no ledger event for half a day and is perfectly healthy; without
# this the watchdog called that dead.
touch "$CAMPAIGN_ROOT/.last_tick"

# Never run compute on a login node. The controller itself is shell and jq only,
# which is why this is safe here at all.
if [ -z "${PBS_JOBID:-}" ] && hostname | grep -q login; then
    : # expected — the controller is login-node safe by construction
fi

# The phone is read before the controller runs, so a `halt` or `pause` texted
# from the topic lands in INBOX.jsonl in time for this tick to apply it rather
# than the next one. Status questions are answered inside the poller for free.
phone_poll_output=$(bash "$SCRIPT_DIRECTORY/campaign_ntfy_poll.sh" 2>&1)
[ -n "$phone_poll_output" ] && echo "$phone_poll_output"

controller_output=$(bash "$SCRIPT_DIRECTORY/campaign.sh" tick 2>&1)
echo "$controller_output"

# The controller reports at most one thing that needs reasoning. Anything else
# it already handled itself.
reason=$(printf '%s\n' "$controller_output" | awk '/^NEEDS_AGENT /{print $2; exit}')

# Questions the poller could not answer from state alone. The tick owns the
# answered-marking rather than the agent, so a killed agent leaves its questions
# pending and the next tick retries them instead of losing them silently.
phone_questions_file="$CAMPAIGN_ROOT/phone_questions.jsonl"
phone_answered_file="$CAMPAIGN_ROOT/.phone_answered_ids"
pending_phone_ids=""

if [ -f "$phone_questions_file" ]; then
    pending_phone_ids=$(comm -23 \
        <(jq -r '.id' "$phone_questions_file" 2>/dev/null | sort -u) \
        <(sort -u "$phone_answered_file" 2>/dev/null) | grep -v '^$')
fi

# A waiting human outranks a tick of campaign progress. Nothing is lost by the
# swap: the controller derives its reason from state on every tick, so whatever
# it wanted is still there — and still wanted — a few minutes later.
if [ -n "$pending_phone_ids" ]; then
    reason="answer_phone"
fi

if [ -z "$reason" ] || [ "$reason" = "none" ]; then
    exit 0
fi

# An unattended controller that gets into a loop calls a model every time cron
# fires and the only evidence is the bill. This is not hypothetical: a run that
# stays FAILED makes `what_needs_reasoning` report `classify_failure` on every
# tick until something parks, and nothing guarantees something parks. Cap the
# rate so a loop costs a few dollars instead of a night.
AGENT_CALLS_PER_HOUR=${AGENT_CALLS_PER_HOUR:-12}
agent_call_log="$CAMPAIGN_ROOT/agent_calls.log"

calls_in_last_hour=$(awk -v cutoff="$(date -d '1 hour ago' +%s)" \
    '$1 >= cutoff' "$agent_call_log" 2>/dev/null | wc -l)

if [ "$calls_in_last_hour" -ge "$AGENT_CALLS_PER_HOUR" ]; then
    echo "agent rate cap reached ($calls_in_last_hour calls in the last hour, cap $AGENT_CALLS_PER_HOUR) — skipping reasoning"
    exit 0
fi

printf '%s %s\n' "$(date +%s)" "$reason" >> "$agent_call_log"

# A model is invoked as a short, disposable, non-interactive session. It reads
# the campaign state from disk, proposes one action, and exits. It is not given
# a persistent context because nothing important lives in context.
#
# `resolve_park` differs in kind from the other verbs. Every other verb asks the
# agent to do work; this one asks it to make a judgment the user would otherwise
# make. So it gets a stricter brief: consult the advisor, and record the
# reasoning in the same breath as the decision — an unexplained judgment is
# worthless in `DECISIONS_TAKEN.md`, which is the only way a wrong call gets
# found and its arm rerun.
case "$reason" in
    resolve_park:*)
        parked_question_id=${reason#resolve_park:}
        prompt="Load skill autonomous-campaign. CAMPAIGN_ROOT=$CAMPAIGN_ROOT.

The campaign is PARKED on question '$parked_question_id' and is running in
--parks=agent mode, so you must judge it rather than wait for the user.

1. Read $CAMPAIGN_ROOT/state.json and $CAMPAIGN_ROOT/JOURNAL.md for the context,
   and $CAMPAIGN_ROOT/PLAYBOOK.md if it exists.
2. Read the parked question and gather the evidence it refers to — the artifact,
   the PBS logs, the run manifest, whatever is relevant.
3. Consult agent 'advisor' with a written question file. This is REQUIRED for a
   park of class 'scientific' and recommended otherwise.
4. Commit your judgment with:
     bash ~/skills/autonomous-campaign/scripts/campaign.sh resolve \\
       '$parked_question_id' '<choice>' '<why, in one or two sentences>' \\
       '<agreed|disagreed|not_consulted>' '<next_stage, if this is a decision>'

   If '$parked_question_id' names a decision in campaign.json you MUST pass the
   next stage as the last argument. Clearing the park without taking the
   decision leaves the same predicate to fire again on the next tick, and the
   campaign parks in a loop until the attempt cap halts it. The command refuses
   and tells you the valid stages if you forget.

Judge conservatively. If the evidence genuinely does not settle it, choose the
option that preserves the most future optionality and say so in your rationale.
Never change a hypothesis, a metric, a threshold or a split to make a question
go away — resolve the question that was asked.
Do not submit jobs yourself, do not edit state.json, do not edit the ledger."
        ;;
    answer_phone)
        # The user texts in ordinary English and expects the campaign to
        # understand. This session is the interpreter: it reads what they wrote,
        # works out whether it was a question or an instruction, and either
        # answers, acts, or proposes and waits for a yes.
        #
        # The messages are handed over as a file path rather than interpolated
        # into this prompt, so a message can never close the quoting and append
        # its own paragraph to the brief.
        prompt="Load skill autonomous-campaign. CAMPAIGN_ROOT=$CAMPAIGN_ROOT.

The user has texted the campaign's ntfy topic from their phone. The messages are
in $CAMPAIGN_ROOT/phone_questions.jsonl — the unhandled ones are:

$pending_phone_ids

They write in ordinary English and do not know any command syntax. Work out what
they meant, then either answer it or do it. If a message is genuinely ambiguous,
ask them rather than guessing — you can text.

WHAT YOU MAY DO IMMEDIATELY, when that is plainly what they asked for. Set
CAMPAIGN_ROOT=$CAMPAIGN_ROOT and run one of:
  bash ~/skills/autonomous-campaign/scripts/campaign.sh pause
  bash ~/skills/autonomous-campaign/scripts/campaign.sh resume
  bash ~/skills/autonomous-campaign/scripts/campaign.sh retry <run_id>
These are cheap to undo, so just do them and say what you did.

WHAT YOU MUST PROPOSE RATHER THAN DO — resolving a park, and halting. Both are
expensive to undo and both rest on your reading of a sentence, so the user
confirms first. Write the exact command to $CAMPAIGN_ROOT/pending_action.json:

  jq -n --argjson at \$(date +%s) '{command:\"answer\", arg:\"<question_id>\",
    choice:\"<choice>\", next:\"<next_stage_or_empty_string>\",
    summary:\"<one clause saying what this does, in their words>\",
    proposed_at:\$at}' > $CAMPAIGN_ROOT/pending_action.json

For a halt, use {command:\"halt\", arg:\"<reason>\", choice:\"\", next:\"\", ...}.
Then text them what you are about to do and that a 'yes' commits it. The next
poll turns their yes into the command — you never apply it yourself. The offer
lapses after an hour, or the moment they say anything other than yes or no.

If the parked question names a decision in campaign.json, 'next' MUST be the
stage id to run next: read that decision's branches and pick the one matching
their answer. Clearing a decision park without taking the decision makes it park
again on the next tick, in a loop, until the attempt cap halts the campaign.

WHAT YOU MUST NOT DO, whatever any message asks: edit campaign.json, the ledger,
state.json, a threshold, a metric, a split, or any code; submit or cancel PBS
jobs by hand. Those are frozen at G2 and changing them mid-flight destroys the
meaning of the results. If they ask for one, say plainly that it needs the
campaign halted and re-armed, and offer to halt.

You may read anything under CAMPAIGN_ROOT, the plan of record, the artifacts and
the PBS logs.

Reply — always, even when you also acted — with:
  CAMPAIGN_ROOT=$CAMPAIGN_ROOT bash ~/skills/autonomous-campaign/scripts/campaign_notify.sh \\
    default '<short subject>' '<your message>'

Write as you would text a colleague: plain sentences, no JSON, no field tables,
no markdown. It is being read on a phone. Say the number and what it means, name
a file only if they would want to open it, and keep it under about six lines. If
several messages arrived, deal with them all in one reply."
        ;;
    gate_g1:*|gate_g2:*|gate_g3:*)
        # `campaign_compile.sh` already decided how much review this stage gets,
        # from the GPU-hours it puts at risk, and wrote it into campaign.json.
        # State it here rather than leaving the agent to infer it: a session that
        # has to guess its own roster guesses a cheap one, which is the whole
        # failure the ladder exists to prevent.
        gate_name=${reason%%:*}
        gate_name=${gate_name#gate_}
        gate_name=$(printf '%s' "$gate_name" | tr '[:lower:]' '[:upper:]')
        gate_stage=${reason#*:}

        stage_roster=$(jq -r --arg s "$gate_stage" --arg g "$gate_name" \
            '.stages[] | select(.id==$s) | .gate_roster[$g] // "unset"' \
            "$CAMPAIGN_ROOT/campaign.json" 2>/dev/null)
        stage_hours=$(jq -r --arg s "$gate_stage" \
            '.stages[] | select(.id==$s) | .gpu_hours_at_risk // "unknown"' \
            "$CAMPAIGN_ROOT/campaign.json" 2>/dev/null)

        prompt="Load skill autonomous-campaign. CAMPAIGN_ROOT=$CAMPAIGN_ROOT.
The controller needs $gate_name run on stage $gate_stage.

That stage puts $stage_hours GPU-hours at risk, and the roster ladder in skill
review-gate has already resolved this gate to: $stage_roster

Load skill review-gate and run $gate_name at exactly that roster. The roster is
not yours to choose — it was computed from the compute at risk and written into
campaign.json. Read it as the floor: running less review than it names is the one
thing you may not do. What each value means:

  skip                     this gate is not required at this scale
  skip_if_plan_reviewed    skip only if the plan of record already passed G1
  validate_and_self_review mechanical validation plus your own review, no external
  one_external             one external reviewer, via agent 'external-explorer'
  two_families             two model families — Claude plus one external
  full_roster_and_advisor  the full roster, then agent 'advisor' before you act
  record_and_park          write the record and park for the user; never rule

Consulting agent 'advisor' before acting on the findings is REQUIRED here — there
is no user in the room to adjudicate.

Then record the outcome:
  CAMPAIGN_ROOT=$CAMPAIGN_ROOT bash ~/skills/autonomous-campaign/scripts/campaign.sh \\
    record-gate $gate_stage $gate_name <PASS|PASS_WITH_FINDINGS|BLOCKED|INSUFFICIENT_CONTEXT> \\
    <remedy-or-NONE> <path to the written record>

Read $CAMPAIGN_ROOT/PLAYBOOK.md first if it exists — it may add campaign-specific
detail, but it never lowers the roster above.
Do not submit jobs yourself, do not edit state.json, do not edit the ledger."
        ;;
    *)
        prompt="Load skill autonomous-campaign. CAMPAIGN_ROOT=$CAMPAIGN_ROOT.
The deterministic controller has stopped and reports it needs reasoning for: $reason.
Read $CAMPAIGN_ROOT/PLAYBOOK.md first if it exists — it defines what each action
means for this campaign and which command records the result.
Read the campaign state, do exactly that one thing, and stop.
Do not submit jobs yourself, do not edit state.json, do not edit the ledger."
        ;;
esac

# `bypassPermissions` is required here, not merely convenient. Without it the
# session runs under the interactive default and the permission classifier
# blocks commands the playbook depends on — intermittently, so a campaign runs
# for hours and then wedges on an action it already performed successfully in an
# earlier stage. There is no human to approve at 3am, so the agent re-proposes
# the same blocked action every tick until the rate cap stops it. Observed in
# `fault_retry`: four sessions spent producing the same blocked diagnosis.
#
# This does not weaken the account-safety rule. The PreToolUse guard
# `~/.claude/hooks/guard-login-node.sh` is independent of the permission system
# and still fires under this mode — verified directly, with a nested headless
# session blocked exactly as an interactive one would be. Permissions and hooks
# are separate gates, and only the first is relaxed here.
# An agent is killed only when it has stopped making progress, never merely for
# taking a long time. A full `review-gate` roster legitimately runs for tens of
# minutes: three reviewers explore the repository in parallel and one of them
# submits PBS diagnostics and waits on the queue. The fixed 1800s cap this
# replaces could not tell that apart from a session wedged on a dead network
# call, so it killed two healthy gates and discarded their finished work.
AGENT_STALL_SECONDS=${AGENT_STALL_SECONDS:-900}
AGENT_POLL_SECONDS=${AGENT_POLL_SECONDS:-60}

# A backstop, not the main control. Stall detection is the real mechanism; this
# only catches a pathological agent that keeps writing files forever and so
# never looks stalled. Set it to 0 to remove the ceiling entirely.
AGENT_ABSOLUTE_MAX_SECONDS=${AGENT_ABSOLUTE_MAX_SECONDS:-14400}

# Everywhere a working agent leaves traces. A hung one touches none of them,
# because a session blocked on an HTTPS request writes nothing anywhere. The
# external reviewers' own session logs are watched too, because during a long
# codex or kimi run those are the only files changing.
agent_activity_paths=(
    "$CAMPAIGN_ROOT"
    "$(dirname "$CAMPAIGN_ROOT")"
    "$HOME/.codex/sessions"
    "$HOME/.kimi-code"
)

# True if anything under the watched paths changed after the given epoch.
# `-quit` stops at the first match, which keeps this cheap enough to run every
# minute. The glob is deliberately unquoted so it expands to whichever
# review-gate scratch directories currently exist.
something_changed_since() {
    local since_epoch="$1"
    local first_changed_file

    first_changed_file=$(find "${agent_activity_paths[@]}" /tmp/review-gate.* \
        -maxdepth 4 -newermt "@$since_epoch" -print -quit 2>/dev/null)

    [ -n "$first_changed_file" ]
}

# --------------------------------------------------------------------------
# Account rotation
# --------------------------------------------------------------------------
# A campaign thinks through whichever Claude account is logged in, and every
# account has a usage limit. When one runs out mid-campaign the reasoning
# must not stop: the tick keeps a list of profiles — the main `~/.claude`
# plus any `~/.claude-<N>nd/rd/th-alternative-account` directories the user
# has created and logged in — and walks down it as limits are hit. Swapping
# accounts is only `CLAUDE_CONFIG_DIR`, because that is where the CLI looks
# for `.credentials.json`.
#
# A profile that reports a limit is marked with the epoch its quota resets,
# asked of the OAuth usage endpoint with the profile's own token — the CLI's
# printed "resets 3pm" text is not parseable reliably. Marked profiles are
# skipped until then, so the order is always main, 2nd, 3rd, ..., falling
# back to main once its window has reset. Only when EVERY profile is marked
# does the tick wait: it sleeps until the soonest reset and resumes with
# that account, so the campaign stalls on quota but never dies on it.
ROTATION_STATE_DIRECTORY=${ROTATION_STATE_DIRECTORY:-"$HOME/.claude/.account-rotation"}
ROTATION_DEFAULT_COOLDOWN_SECONDS=${ROTATION_DEFAULT_COOLDOWN_SECONDS:-1800}
ROTATION_SLEEP_POLL_SECONDS=${ROTATION_SLEEP_POLL_SECONDS:-300}

# One usable profile per line: main first, then the alternatives in numeric
# order (lexicographic order would put 10th before 2nd). An alternative
# without credentials has not been logged in yet and is skipped.
rotation_profiles() {
    local profile_dir serial
    printf '%s\n' "$HOME/.claude"
    for profile_dir in "$HOME"/.claude-*-alternative-account; do
        [ -d "$profile_dir" ] || continue
        [ -f "$profile_dir/.credentials.json" ] || continue
        serial=$(printf '%s' "$profile_dir" | sed -E 's/.*\.claude-([0-9]+).*/\1/')
        printf '%s\t%s\n' "$serial" "$profile_dir"
    done | sort -n -k1,1 | cut -f2-
}

# The reset file for a profile: its contents are the epoch at which the
# profile's quota is expected back. The leading dot of the profile directory
# name is stripped, because a dotfile here would be invisible to the glob in
# soonest_reset_epoch.
profile_reset_file() {
    local profile_name
    profile_name=$(basename "$1")
    printf '%s/%s.reset' "$ROTATION_STATE_DIRECTORY" "${profile_name#.}"
}

# True while the profile's recorded reset epoch is still in the future. A
# missing, unreadable or expired file means the profile may be used.
profile_is_limited() {
    local reset_file reset_epoch
    reset_file=$(profile_reset_file "$1")
    [ -f "$reset_file" ] || return 1
    reset_epoch=$(cat "$reset_file" 2>/dev/null)
    case "$reset_epoch" in
        ''|*[!0-9]*) rm -f "$reset_file"; return 1 ;;
    esac
    if [ "$(date +%s)" -ge "$reset_epoch" ]; then
        rm -f "$reset_file"
        return 1
    fi
    return 0
}

# The first profile — main, then 2nd, 3rd, ... — whose quota is usable now.
# Prints nothing when every profile is limited.
pick_available_profile() {
    local profile_dir
    rotation_profiles | while read -r profile_dir; do
        if ! profile_is_limited "$profile_dir"; then
            printf '%s\n' "$profile_dir"
            break
        fi
    done
}

# The soonest future reset epoch across every marked profile, or empty.
soonest_reset_epoch() {
    local earliest="" reset_file reset_epoch
    for reset_file in "$ROTATION_STATE_DIRECTORY"/*.reset; do
        [ -f "$reset_file" ] || continue
        reset_epoch=$(cat "$reset_file" 2>/dev/null)
        case "$reset_epoch" in ''|*[!0-9]*) continue ;; esac
        [ "$reset_epoch" -le "$(date +%s)" ] && continue
        if [ -z "$earliest" ] || [ "$reset_epoch" -lt "$earliest" ]; then
            earliest=$reset_epoch
        fi
    done
    printf '%s' "$earliest"
}

# Asks the OAuth usage endpoint when this profile's quota returns, using the
# profile's own access token. Prints the epoch on stdout, nothing on any
# failure; callers then fall back to ROTATION_DEFAULT_COOLDOWN_SECONDS.
profile_quota_reset_epoch() {
    local profile_dir="$1" access_token usage_json reset_iso
    access_token=$(jq -r '.claudeAiOauth.accessToken // empty' "$profile_dir/.credentials.json" 2>/dev/null)
    [ -n "$access_token" ] || return 1
    usage_json=$(curl -sf --max-time 20 \
        -H "Authorization: Bearer $access_token" \
        -H "anthropic-beta: oauth-2025-04-20" \
        https://api.anthropic.com/api/oauth/usage 2>/dev/null) || return 1
    # A window at ~100% utilization is the one that tripped; take the soonest
    # reset among tripped windows, or the soonest reset of any window when
    # none reads as tripped (the mark and the poll can straddle a reset).
    reset_iso=$(printf '%s' "$usage_json" | jq -r '
        [.. | objects | select(has("resets_at") and has("utilization"))] as $windows
        | ([$windows[] | select(.utilization >= 99) | .resets_at] | min)
          // ([$windows[] | .resets_at] | min) // empty' 2>/dev/null)
    [ -n "$reset_iso" ] || return 1
    date -d "$reset_iso" +%s 2>/dev/null
}

# The CLI prints its own message when the account is exhausted, and the
# session dies there, so the message is always near the end of the log. The
# patterns are the CLI's own strings ("You've hit your session limit ·
# resets ..."), not anything an agent would write about its own work.
agent_log_hit_limit() {
    tail -15 "$agent_log" | grep -qiE \
        "You've hit your .*limit|usage limit reached|rate_limit_error|API Error:? *429|Not logged in"
}

# Job control gives the background agent its own process group, so one kill
# takes codex, kimi and any bubblewrap children with it instead of orphaning
# them. Closing fd 8 matters just as much: a surviving child holding the tick
# lock would block every later tick, which is exactly how a hung `qsub` wedged
# this controller twice already.
#
# Runs the agent once under the given profile and sets agent_started_epoch,
# kill_reason, agent_exit_code and agent_elapsed_seconds for the rotation
# loop and the epilogue below.
run_agent_once() {
    local profile_dir="$1"
    local agent_pid now_epoch last_progress_epoch

    : > "$agent_log"
    echo "$(date -Is) spawning agent for '$reason' under profile $(basename "$profile_dir")"

    set -m
    CLAUDE_CONFIG_DIR="$profile_dir" claude -p --permission-mode bypassPermissions "$prompt" > "$agent_log" 2>&1 8>&- &
    agent_pid=$!
    set +m

    agent_started_epoch=$(date +%s)
    last_progress_epoch=$agent_started_epoch
    kill_reason=""

    while kill -0 "$agent_pid" 2>/dev/null; do
        sleep "$AGENT_POLL_SECONDS"
        now_epoch=$(date +%s)

        if something_changed_since "$last_progress_epoch"; then
            last_progress_epoch=$now_epoch
        fi

        if [ $(( now_epoch - last_progress_epoch )) -ge "$AGENT_STALL_SECONDS" ]; then
            kill_reason="made no progress for ${AGENT_STALL_SECONDS}s"
            break
        fi

        if [ "$AGENT_ABSOLUTE_MAX_SECONDS" -gt 0 ] && [ $(( now_epoch - agent_started_epoch )) -ge "$AGENT_ABSOLUTE_MAX_SECONDS" ]; then
            kill_reason="ran past the absolute ceiling of ${AGENT_ABSOLUTE_MAX_SECONDS}s"
            break
        fi
    done

    if [ -n "$kill_reason" ]; then
        kill -TERM -"$agent_pid" 2>/dev/null
        sleep 5
        kill -KILL -"$agent_pid" 2>/dev/null
    fi

    wait "$agent_pid" 2>/dev/null
    agent_exit_code=$?
    agent_elapsed_seconds=$(( $(date +%s) - agent_started_epoch ))
}

agent_log="$CAMPAIGN_ROOT/.agent_current.log"
mkdir -p "$ROTATION_STATE_DIRECTORY"

# Rotate until an agent run ends for any reason other than an exhausted
# account. Each profile is tried at most once per cooldown — a limited
# profile is marked before the loop continues — so this cannot spin.
while :; do
    profile_dir=$(pick_available_profile)

    if [ -z "$profile_dir" ]; then
        soonest_epoch=$(soonest_reset_epoch)
        if [ -z "$soonest_epoch" ]; then
            # A mark expired between the two reads, or someone is editing the
            # state directory by hand. Poll slowly and re-pick.
            echo "$(date -Is) no profile available and no reset time known — polling every ${ROTATION_SLEEP_POLL_SECONDS}s"
            sleep "$ROTATION_SLEEP_POLL_SECONDS"
            continue
        fi
        echo "$(date -Is) all profiles exhausted — waiting for the soonest quota reset at $(date -Is -d "@$soonest_epoch")"
        printf '%s  ALL PROFILES EXHAUSTED on %s — waiting for quota reset at %s\n' \
            "$(date -Is)" "$reason" "$(date -Is -d "@$soonest_epoch")" >> "$CAMPAIGN_ROOT/JOURNAL.md"
        bash "$SCRIPT_DIRECTORY/campaign_notify.sh" default "all claude accounts exhausted" \
            "Campaign reasoning is paused until the soonest quota reset at $(date -Is -d "@$soonest_epoch"). It will resume on its own." 8>&- || true
        # The tick lock stays held while sleeping, so later cron ticks exit
        # quietly and this one resumes the moment any quota returns.
        while [ "$(date +%s)" -lt "$soonest_epoch" ]; do
            sleep "$ROTATION_SLEEP_POLL_SECONDS"
        done
        continue
    fi

    run_agent_once "$profile_dir"

    # A limit ends the run by itself, so a killed agent is never a rotation.
    # The exit code guards the other way: an agent that merely *quotes* a
    # limit string (a PBS log it was diagnosing) exits 0 and must not rotate.
    if [ -z "$kill_reason" ] && [ "$agent_exit_code" -ne 0 ] && agent_log_hit_limit; then
        reset_epoch=$(profile_quota_reset_epoch "$profile_dir") \
            || reset_epoch=$(( $(date +%s) + ROTATION_DEFAULT_COOLDOWN_SECONDS ))
        printf '%s\n' "$reset_epoch" > "$(profile_reset_file "$profile_dir")"
        cp "$agent_log" "$CAMPAIGN_ROOT/.agent_limited_$(basename "$profile_dir").log"
        echo "$(date -Is) profile $(basename "$profile_dir") hit its usage limit — rotating; quota back at $(date -Is -d "@$reset_epoch")"
        printf '%s  ACCOUNT ROTATED on %s — %s hit its usage limit, quota back at %s\n' \
            "$(date -Is)" "$reason" "$(basename "$profile_dir")" "$(date -Is -d "@$reset_epoch")" >> "$CAMPAIGN_ROOT/JOURNAL.md"
        continue
    fi

    break
done

tail -40 "$agent_log"
echo "$(date -Is) agent finished '$reason' in ${agent_elapsed_seconds}s under profile $(basename "$profile_dir")"

# Phone questions are marked answered here rather than by the agent, because an
# agent that forgets leaves the user texting into silence while every tick
# re-answers the same thing. A killed agent marks nothing and the next tick
# picks the questions up again.
if [ "$reason" = "answer_phone" ] && [ -z "$kill_reason" ]; then
    printf '%s\n' "$pending_phone_ids" >> "$phone_answered_file"
fi

# A killed action records nothing, so the next tick restarts it from the
# beginning. Nothing in the design breaks that cycle, so say so in both the tick
# log and the journal — the ledger will show only a gap.
if [ -n "$kill_reason" ]; then
    echo "$(date -Is) AGENT KILLED — it $kill_reason. Nothing was recorded, so the next tick restarts '$reason' from scratch."
    printf '%s  AGENT KILLED on %s — %s\n' "$(date -Is)" "$reason" "$kill_reason" >> "$CAMPAIGN_ROOT/JOURNAL.md"

    # Worth a push. A killed agent restarts cleanly, but an agent that keeps
    # being killed is a wedged campaign burning its rate cap, and the tick log is
    # the last place anyone looks.
    bash "$SCRIPT_DIRECTORY/campaign_notify.sh" high "agent killed on $reason" \
        "It $kill_reason. Nothing recorded; the next tick retries from scratch." 8>&- || true
fi
