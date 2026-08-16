#!/bin/bash
# Arm a campaign from a spec an agent has written, for skill
# `autonomous-campaign`.
#
# The division of labour here is the same one the whole skill is built on. An
# agent reads the plan and writes `campaign.json` — that needs judgment, and
# SKILL.md tells it how. This program then decides everything that must not be
# left to judgment:
#
#   * the review roster for each stage, read off the GPU-hours that stage risks;
#   * the cron tick interval, read off the shortest job in the campaign;
#   * whether the credentials outlive the campaign at all;
#   * whether the spec is mechanically sound enough to arm.
#
# A model that picks its own review roster picks a cheap one on a bad day. A
# model that picks its own tick interval has no way to know that a 17-minute
# poll wastes a quarter of a six-hour campaign. Both are arithmetic, so both
# belong here.
#
# Usage:
#   bash campaign_compile.sh <spec.json> <campaign_root> [wait|agent]
#
# Writes the annotated spec in place, then prints the two cron lines to install.

set -uo pipefail

SCRIPT_DIRECTORY=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

SPEC=${1:?spec.json required}
CAMPAIGN_ROOT_TARGET=${2:?campaign_root required}
PARK_MODE=${3:-wait}

NTFY_TOPIC_FILE=$HOME/.config/campaign-ntfy-topic

case "$PARK_MODE" in
    wait|agent) : ;;
    *) echo "park mode must be 'wait' or 'agent', got '$PARK_MODE'" >&2; exit 1 ;;
esac

# ------------------------------------------------------------- the gate roster

# How much review a stage gets, as a function of the compute it puts at risk.
#
# Three reviewers on a run costing a GPU-hour is theatre; one reviewer on a
# 500-GPU-hour wave is negligence. Attendance — whether the user happens to be
# awake — was always the wrong axis to scale this on.
#
# G3 is absent from the ladder on purpose: it always writes the record and always
# parks. What a result *means* is the user's to settle at every scale.
gate_roster_for_gpu_hours() {
    local gpu_hours=$1

    if [ "$gpu_hours" -lt 10 ]; then
        echo '{"G1":"skip","G2":"validate_and_self_review","G3":"record_and_park"}'
    elif [ "$gpu_hours" -lt 100 ]; then
        echo '{"G1":"skip_if_plan_reviewed","G2":"one_external","G3":"record_and_park"}'
    elif [ "$gpu_hours" -lt 500 ]; then
        echo '{"G1":"one_external","G2":"two_families","G3":"record_and_park"}'
    else
        echo '{"G1":"full_roster_and_advisor","G2":"full_roster_and_advisor","G3":"record_and_park"}'
    fi
}

annotate_gate_rosters() {
    local stage_id stage_gpu_minutes stage_gpu_hours roster temporary_spec
    temporary_spec="${SPEC}.tmp.$$"

    for stage_id in $(jq -r '.stages[].id' "$SPEC"); do
        # A stage risks the sum of its runs' reservations.
        stage_gpu_minutes=$(jq -r --arg s "$stage_id" \
            '[.stages[] | select(.id==$s) | (.runs // [])[].gpu_minutes // 0] | add // 0' "$SPEC")
        stage_gpu_hours=$(( stage_gpu_minutes / 60 ))
        roster=$(gate_roster_for_gpu_hours "$stage_gpu_hours")

        jq --arg s "$stage_id" --argjson r "$roster" --argjson h "$stage_gpu_hours" \
            '(.stages[] | select(.id==$s)) += {gpu_hours_at_risk:$h, gate_roster:$r}' \
            "$SPEC" > "$temporary_spec" || return 1
        mv "$temporary_spec" "$SPEC"

        echo "  $stage_id: ${stage_gpu_hours}h at risk -> $(jq -c . <<< "$roster")"
    done
}

# ---------------------------------------------------------- the tick interval

# How often cron should run the controller.
#
# This scales with the shortest job, not with the campaign's length. A campaign
# of 20-minute jobs polled every 17 minutes wastes most of its wall clock
# waiting; a campaign of 18-hour jobs polled every 3 minutes just burns cron
# entries. Idle ticks cost nothing, so err short.
derive_tick_minutes() {
    local shortest_gpu_minutes tick_minutes

    shortest_gpu_minutes=$(jq -r '[.stages[] | (.runs // [])[].gpu_minutes // empty] | min // 60' "$SPEC")
    tick_minutes=$(( shortest_gpu_minutes / 10 ))

    [ "$tick_minutes" -lt 3 ]  && tick_minutes=3
    [ "$tick_minutes" -gt 30 ] && tick_minutes=30
    echo "$tick_minutes"
}

# ------------------------------------------------------- the credential ceiling

# `claude -p` stops working the moment the refresh token expires, and when it
# does the controller keeps ticking and reconciling while never advancing — which
# looks healthy by every other measure the watchdog has. A campaign whose
# deadline outlives its credentials is not a campaign, it is a slow failure.
check_token_horizon() {
    local credentials=$HOME/.claude/.credentials.json
    local expiry_milliseconds expiry_epoch deadline_epoch

    [ -f "$credentials" ] || { echo "  WARN  no credentials file — cannot check the token horizon"; return 0; }

    expiry_milliseconds=$(jq -r '.claudeAiOauth.refreshTokenExpiresAt // empty' "$credentials" 2>/dev/null)
    [ -z "$expiry_milliseconds" ] && { echo "  WARN  no refresh-token expiry recorded"; return 0; }

    expiry_epoch=$(( expiry_milliseconds / 1000 ))
    deadline_epoch=$(date -d "$(jq -r '.budget.deadline' "$SPEC")" +%s 2>/dev/null || echo 0)

    # Two days of margin, so a campaign does not end on the same day the token
    # does and leave nobody sure which one killed it.
    if [ "$deadline_epoch" -gt $(( expiry_epoch - 172800 )) ]; then
        echo "  FAIL  campaign deadline $(date -d @"$deadline_epoch" -I) outlives the Claude token" >&2
        echo "        (expires $(date -d @"$expiry_epoch" -I); need 2 days of margin)" >&2
        echo "        Re-authenticate first, or shorten the deadline." >&2
        return 1
    fi

    echo "  token horizon OK — expires $(date -d @"$expiry_epoch" -I), campaign ends $(date -d @"$deadline_epoch" -I)"
}

# ------------------------------------------------------------------ the script

echo "arming campaign from $SPEC"
echo

echo "park mode: $PARK_MODE"
temporary_spec="${SPEC}.tmp.$$"
jq --arg m "$PARK_MODE" '.park_mode = $m' "$SPEC" > "$temporary_spec" && mv "$temporary_spec" "$SPEC"

echo
echo "gate rosters, by compute at risk:"
annotate_gate_rosters || { echo "failed to annotate rosters" >&2; exit 1; }

tick_minutes=$(derive_tick_minutes)
temporary_spec="${SPEC}.tmp.$$"
jq --argjson t "$tick_minutes" '.tick_minutes = $t' "$SPEC" > "$temporary_spec" && mv "$temporary_spec" "$SPEC"
echo
echo "tick interval: every ${tick_minutes} min (from the shortest job in the campaign)"

echo
check_token_horizon || exit 1

echo
bash "$SCRIPT_DIRECTORY/campaign_validate.sh" "$SPEC" "$CAMPAIGN_ROOT_TARGET" || exit 1

# The topic doubles as the password for the notification channel, so it is
# copied per-campaign rather than hardcoded anywhere in the skill.
if [ -f "$NTFY_TOPIC_FILE" ]; then
    mkdir -p "$CAMPAIGN_ROOT_TARGET"
    cp "$NTFY_TOPIC_FILE" "$CAMPAIGN_ROOT_TARGET/notify.conf"
    echo
    echo "  notifications -> ntfy topic from $NTFY_TOPIC_FILE"
fi

# ---------------------------------------------------------------- what to install

# An off-minute offset on purpose: every cron on the planet fires at :00, and the
# watchdog must not run in the same second as the tick it is judging.
echo
echo "-------------------------------------------------------------------"
echo "Install these two cron lines (crontab -e). PATH and proxy variables"
echo "must already be set at the top of the crontab — cron inherits none."
echo
echo "*/${tick_minutes} * * * * CAMPAIGN_ROOT=$CAMPAIGN_ROOT_TARGET bash $SCRIPT_DIRECTORY/campaign_tick.sh >> $CAMPAIGN_ROOT_TARGET/tick.log 2>&1"
echo "47 * * * * CAMPAIGN_ROOT=$CAMPAIGN_ROOT_TARGET bash $SCRIPT_DIRECTORY/campaign_watchdog.sh >> $CAMPAIGN_ROOT_TARGET/watchdog.log 2>&1"
echo "-------------------------------------------------------------------"
echo
echo "Then:  bash $SCRIPT_DIRECTORY/campaign.sh init $SPEC $CAMPAIGN_ROOT_TARGET"
