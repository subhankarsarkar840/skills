#!/bin/bash
# Plain-English campaign status for skill `autonomous-campaign`.
#
# `campaign.sh status` prints a field table for someone sitting at a terminal.
# This prints a few sentences for someone reading a phone notification, and it is
# what gets pushed back when the user texts the topic asking how things are
# going.
#
# It is deterministic and free — no model is involved — which is the whole point:
# "what's the status?" is the most common question and it should cost nothing and
# arrive in the same second it was asked. Only genuinely open-ended questions are
# worth waking an agent for.
#
# It reads `state.json` rather than rebuilding the snapshot, so it takes no lock
# and is safe to call from inside a tick. The cost is that the numbers are as of
# the last tick, which is why the last line says when that was.
#
# Usage:
#   CAMPAIGN_ROOT=/path/to/campaign bash campaign_summary.sh

set -uo pipefail

: "${CAMPAIGN_ROOT:?CAMPAIGN_ROOT must be set}"

state_file="$CAMPAIGN_ROOT/state.json"
spec_file="$CAMPAIGN_ROOT/campaign.json"

if [ ! -f "$state_file" ] || [ ! -f "$spec_file" ]; then
    echo "No campaign state on disk yet — it has been armed but has not ticked."
    exit 0
fi

# "6 min", "3 h", "2 days" — enough precision for a phone, no more.
human_duration() {
    local total_seconds=$1
    local total_minutes=$(( total_seconds / 60 ))

    if [ "$total_minutes" -lt 1 ]; then
        echo "less than a minute"
        return
    fi
    if [ "$total_minutes" -lt 90 ]; then
        echo "$total_minutes min"
        return
    fi

    local total_hours=$(( total_minutes / 60 ))
    if [ "$total_hours" -lt 48 ]; then
        echo "$total_hours h"
        return
    fi
    echo "$(( total_hours / 24 )) days"
}

campaign_name=$(jq -r '.campaign // "campaign"' "$spec_file")
total_stages=$(jq -r '.stages | length' "$spec_file")
gpu_hours_total=$(jq -r '.budget.gpu_hours_total // 0' "$spec_file")
deadline=$(jq -r '.budget.deadline // empty' "$spec_file")

phase=$(jq -r '.phase' "$state_file")
current_stage=$(jq -r '.stage // empty' "$state_file")
current_stage_phase=$(jq -r '.stages[.stage // ""].phase // empty' "$state_file")

# Position in the stage list, so "stage 3 of 7" means something to someone who
# has forgotten the stage ids. `index` returns null for an unknown stage.
stage_position=$(jq -r --arg stage "$current_stage" \
    '([.stages[].id] | index($stage) // -1) + 1' "$spec_file")

# ------------------------------------------------------------------ line 1
if [ -n "$current_stage" ] && [ "$stage_position" -gt 0 ]; then
    echo "$campaign_name is $phase, on stage $current_stage ($stage_position of $total_stages, $current_stage_phase)."
else
    echo "$campaign_name is $phase."
fi

# ------------------------------------------------------------------ line 2
# Grouping by whatever status values are actually present avoids hard-coding a
# vocabulary here that the controller could later extend.
run_tally=$(jq -r '
    if (.runs | length) == 0 then
        "No runs submitted yet."
    else
        "Runs: " + ([.runs[].status] | group_by(.) | map("\(length) \(.[0] | ascii_downcase)") | join(", ")) + "."
    end' "$state_file")
echo "$run_tally"

# ------------------------------------------------------------------ line 3
gpu_minutes_spent=$(jq -r '.budget.gpu_minutes_spent // 0' "$state_file")
submissions=$(jq -r '.budget.submissions // 0' "$state_file")
echo "Budget: $(( gpu_minutes_spent / 60 )) of $gpu_hours_total GPU-hours used, $submissions submissions."

# ------------------------------------------------------------------ line 4
# Parked questions are the reason someone is asking, so they are quoted in full
# rather than summarised down to an id.
if jq -e '(.parked | length) > 0' "$state_file" > /dev/null; then
    jq -r '.parked[] | "PARKED on \(.question_id) (\(.class // "unclassified")): \(.question)"' "$state_file"
else
    echo "Nothing is parked."
fi

judgment_count=$(jq -r '.judgments | length' "$state_file")
if [ "$judgment_count" -gt 0 ]; then
    echo "$judgment_count decision(s) taken by the agent so far — see DECISIONS_TAKEN.md."
fi

# ------------------------------------------------------------------ line 5
last_event_ts=$(jq -r '.last_event_ts // empty' "$state_file")
if [ -n "$last_event_ts" ]; then
    last_event_epoch=$(date -d "$last_event_ts" +%s 2>/dev/null || echo 0)
    if [ "$last_event_epoch" -gt 0 ]; then
        echo "Last activity $(human_duration $(( $(date +%s) - last_event_epoch ))) ago."
    fi
fi

if [ -n "$deadline" ]; then
    deadline_epoch=$(date -d "$deadline" +%s 2>/dev/null || echo 0)
    seconds_left=$(( deadline_epoch - $(date +%s) ))
    if [ "$deadline_epoch" -gt 0 ] && [ "$seconds_left" -gt 0 ]; then
        echo "Deadline in $(human_duration "$seconds_left")."
    elif [ "$deadline_epoch" -gt 0 ]; then
        echo "Deadline has passed."
    fi
fi
