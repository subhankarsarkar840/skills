#!/bin/bash
# Deadman for skill `autonomous-campaign`. Runs from cron on its own schedule,
# independent of the controller, because a watchdog that shares a process with
# the thing it watches is decoration.
#
#   47 */2 * * * CAMPAIGN_ROOT=/path/to/campaign bash ~/skills/autonomous-campaign/scripts/campaign_watchdog.sh
#
# It answers one question: has this campaign stopped advancing without saying so?
#
# It writes an alert file rather than relying on a model to notify. Claude's push
# notifications are best-effort and model-decided, which is fine for convenience
# and unfit for a deadman.

set -uo pipefail

: "${CAMPAIGN_ROOT:?CAMPAIGN_ROOT must be set}"

SCRIPT_DIRECTORY=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

# Sourced for the PBS helpers and the full-replay integrity check. Nothing here
# writes to state.json or the ledger, so this is safe to run alongside a
# controller that holds the campaign lock.
source "$SCRIPT_DIRECTORY/campaign_lib.sh"

ALERT_FILE="$CAMPAIGN_ROOT/ALERT.md"
LEDGER="$CAMPAIGN_ROOT/ledger.jsonl"
SNAPSHOT="$CAMPAIGN_ROOT/state.json"
SPEC="$CAMPAIGN_ROOT/campaign.json"

# How long a RUNNING campaign may go without writing an event before that counts
# as a fault.
#
# A fixed six hours is right for a two-week campaign and useless for a six-hour
# one, where it means learning the controller died after half the campaign is
# already gone. Scale it: roughly an eighth of the campaign's own length, floored
# at 30 minutes so a very short campaign does not alert on ordinary queue waits,
# capped at 6 hours so a very long one still gets noticed the same day.
derive_stale_minutes() {
    local deadline_epoch start_epoch campaign_minutes stale_minutes

    deadline_epoch=$(date -d "$(jq -r '.budget.deadline // empty' "$SPEC" 2>/dev/null)" +%s 2>/dev/null || echo 0)
    start_epoch=$(date -d "$(head -1 "$LEDGER" 2>/dev/null | jq -r '.ts // empty' 2>/dev/null)" +%s 2>/dev/null || echo 0)

    if [ "$deadline_epoch" -le 0 ] || [ "$start_epoch" -le 0 ]; then
        echo 360                                  # no usable dates — fall back to 6h
        return
    fi

    campaign_minutes=$(( (deadline_epoch - start_epoch) / 60 ))
    stale_minutes=$(( campaign_minutes / 8 ))

    [ "$stale_minutes" -lt 30 ]  && stale_minutes=30
    [ "$stale_minutes" -gt 360 ] && stale_minutes=360
    echo "$stale_minutes"
}

STALE_MINUTES=${STALE_MINUTES:-$(derive_stale_minutes)}

# How long the controller itself may go without running before that is a fault.
#
# This is a different question from ledger staleness and it needed its own
# answer. A campaign whose stage is four 12-hour jobs writes no ledger event for
# half a day and is perfectly healthy; the old check called that dead and pushed
# an urgent alert every two hours. The heartbeat is what a live controller
# updates whether or not it had anything to do, so a stale one means the cron
# entry is gone, the lock is stuck, or the machine is down.
TICK_STALE_MINUTES=${TICK_STALE_MINUTES:-90}
HEARTBEAT_FILE="$CAMPAIGN_ROOT/.last_tick"

# Is any of this campaign's work still on the queue? Ledger silence is only a
# fault when nothing is running to explain it.
#
# An unreachable server answers "yes": a watchdog that cannot see the queue must
# not conclude the campaign is idle, or a scheduler outage turns into an alert
# storm on top of an outage.
campaign_has_live_jobs() {
    local run_id job_id

    pbs_server_is_reachable || return 0

    for run_id in $(jq -r '.runs | to_entries[]
                           | select(.value.status == "SUBMITTED" or .value.status == "INTENT")
                           | .key' "$SNAPSHOT" 2>/dev/null); do
        job_id=$(jq -r --arg r "$run_id" '.runs[$r].job_id // empty' "$SNAPSHOT" 2>/dev/null)
        [ -z "$job_id" ] && return 0          # an open intent is live work too
        pbs_job_still_known "$job_id" && return 0
    done

    return 1
}

raise_alert() {
    {
        echo "# CAMPAIGN ALERT — $(date -Is)"
        echo
        echo "$1"
        echo
        echo "Campaign: $CAMPAIGN_ROOT"
        echo "Last ledger event: $(tail -1 "$LEDGER" 2>/dev/null | jq -r '.ts // "none"' 2>/dev/null)"
    } > "$ALERT_FILE"
    echo "ALERT RAISED: $1" >&2

    # The alert file is the durable record; the push is what actually reaches
    # someone. A watchdog nobody reads is not a watchdog.
    bash "$SCRIPT_DIRECTORY/campaign_notify.sh" urgent "campaign alert" "$1" || true
}

if [ ! -f "$LEDGER" ]; then
    raise_alert "No ledger at all. The campaign was never initialised, or its directory was deleted."
    exit 1
fi

# The campaign can only think for as long as its credentials last. When the
# refresh token expires, `claude -p` stops working and the controller keeps
# ticking and reconciling while never advancing — which looks healthy by every
# other measure here. This is the check that catches that.
CREDENTIAL_WARN_DAYS=${CREDENTIAL_WARN_DAYS:-5}
credentials=$HOME/.claude/.credentials.json

if [ -f "$credentials" ]; then
    refresh_expiry_ms=$(jq -r '.claudeAiOauth.refreshTokenExpiresAt // empty' "$credentials" 2>/dev/null)
    if [ -n "$refresh_expiry_ms" ]; then
        days_left=$(( (refresh_expiry_ms / 1000 - $(date +%s)) / 86400 ))
        if [ "$days_left" -le 0 ]; then
            raise_alert "Claude refresh token EXPIRED. Every reasoning step will fail from now on; the controller will keep ticking without progressing. Re-authenticate."
            exit 1
        fi
        if [ "$days_left" -le "$CREDENTIAL_WARN_DAYS" ]; then
            raise_alert "Claude refresh token expires in ${days_left} day(s). Re-authenticate before it does, or the campaign will silently stop advancing."
            exit 1
        fi
    fi
fi

phase=$(jq -r '.phase // "UNKNOWN"' "$SNAPSHOT" 2>/dev/null || echo UNKNOWN)

# A campaign that is parked, halted or complete is *supposed* to be still. Only
# a RUNNING campaign that has stopped moving is a fault.
case "$phase" in
    PARKED|HALTED|COMPLETE)
        rm -f "$ALERT_FILE"
        echo "phase $phase — stillness expected, no alert"
        exit 0 ;;
esac

last_event_epoch=$(date -d "$(tail -1 "$LEDGER" | jq -r '.ts')" +%s 2>/dev/null || echo 0)
if [ "$last_event_epoch" -eq 0 ]; then
    raise_alert "The last ledger line has no readable timestamp. The ledger may be corrupt."
    exit 1
fi

# Is the controller running at all? Asked before anything about progress,
# because a dead controller explains every other symptom below it.
if [ -f "$HEARTBEAT_FILE" ]; then
    heartbeat_age_minutes=$(( ( $(date +%s) - $(stat -c %Y "$HEARTBEAT_FILE") ) / 60 ))
    if [ "$heartbeat_age_minutes" -ge "$TICK_STALE_MINUTES" ]; then
        raise_alert "The controller has not ticked in ${heartbeat_age_minutes} min (threshold ${TICK_STALE_MINUTES} min). Its cron entry may be gone, its lock stuck, or the machine down."
        exit 1
    fi
fi

idle_minutes=$(( ( $(date +%s) - last_event_epoch ) / 60 ))

if [ "$idle_minutes" -ge "$STALE_MINUTES" ] && ! campaign_has_live_jobs; then
    raise_alert "Campaign is RUNNING, has not written an event in ${idle_minutes} min (threshold ${STALE_MINUTES} min, derived from the campaign's own length), and has nothing on the queue to explain the silence."
    exit 1
fi

# A snapshot that disagrees with the ledger means someone edited state by hand,
# or a write was torn. Either way it must not be trusted silently.
ledger_events=$(wc -l < "$LEDGER")
snapshot_rev=$(jq -r '.rev // 0' "$SNAPSHOT" 2>/dev/null || echo 0)
if [ "$snapshot_rev" -ne "$ledger_events" ]; then
    raise_alert "Snapshot rev ($snapshot_rev) disagrees with the ledger ($ledger_events events). Rebuild with 'campaign.sh verify' and find out why."
    exit 1
fi

# The rev test above only catches a snapshot with the wrong *number* of events
# folded into it. A phase, a budget figure or a run status edited in place keeps
# the rev it had, and the incremental fold trusts any snapshot that is not ahead
# of the ledger — so a semantic edit survived every later tick and nothing ever
# looked. Replaying the whole ledger and comparing is the only check that sees
# it, and once every two hours is cheap enough to do it properly.
snapshot_matches_ledger
integrity_status=$?
if [ "$integrity_status" -eq 1 ]; then
    raise_alert "state.json does not match a full replay of the ledger. Something edited the snapshot in place, or the fold has a bug. Run 'campaign.sh verify' and compare before trusting anything it says."
    exit 1
fi
if [ "$integrity_status" -eq 2 ]; then
    raise_alert "The ledger could not be folded at all. It may be truncated or have a malformed line."
    exit 1
fi

rm -f "$ALERT_FILE"
echo "healthy — phase $phase, last event ${idle_minutes} min ago, rev $snapshot_rev (stale threshold ${STALE_MINUTES} min)"
