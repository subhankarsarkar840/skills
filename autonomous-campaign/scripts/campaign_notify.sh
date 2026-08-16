#!/bin/bash
# Push notification for skill `autonomous-campaign`, over ntfy.sh.
#
# The campaign runs for days with nobody watching it, so the only way a parked
# question or a dead controller reaches the user is a push to their phone.
#
# Two rules govern everything here:
#
#   1. A notification that fails must never break the campaign. Every exit is 0,
#      every curl failure is logged and swallowed. Losing an alert is bad;
#      wedging a three-day run because a webhook was down is worse.
#   2. Notifications carry information, never permission. Nothing in the
#      controller waits for a reply. In `--parks=agent` mode the agent decides
#      and the push tells the user what was decided; in `--parks=wait` mode the
#      push tells them the campaign has stopped for them.
#
# The topic is two-way — `campaign_ntfy_poll.sh` reads the user's replies off it.
# That is why every send records the id ntfy assigns it: the poller subtracts
# those ids so the campaign never reads its own pushes back as incoming
# questions. Matching on "has no title" would nearly work and would break the
# first time anyone forwarded a message.
#
# Usage:
#   bash campaign_notify.sh <priority> <title> <message>
#   bash campaign_notify.sh --print-topic
#     priority: low | default | high | urgent
#
# The topic is read from $CAMPAIGN_ROOT/notify.conf (a single line holding the
# topic name) or from $NTFY_TOPIC. With neither set, notification is silently
# disabled — a campaign with no phone is a legitimate configuration, not a fault.

set -uo pipefail

NTFY_SERVER=${NTFY_SERVER:-https://ntfy.sh}
NOTIFY_TIMEOUT_SECONDS=10

# The topic doubles as the secret. An ntfy.sh topic is a public URL, so anyone
# who guesses the name reads every alert this campaign sends — and, now that the
# channel is two-way, can also type into it. That is why the compiler generates a
# random one rather than something like "esdm-campaign".
#
# Resolved before the argument check so `--print-topic` works: this is the one
# authoritative place the topic is looked up, and the poller asks here for it
# rather than keeping a second copy of these rules.
topic=${NTFY_TOPIC:-}
if [ -z "$topic" ] && [ -n "${CAMPAIGN_ROOT:-}" ] && [ -f "$CAMPAIGN_ROOT/notify.conf" ]; then
    topic=$(head -1 "$CAMPAIGN_ROOT/notify.conf" | tr -d '[:space:]')
fi

if [ "${1:-}" = "--print-topic" ]; then
    echo "$topic"
    exit 0
fi

if [ "$#" -lt 3 ]; then
    echo "usage: campaign_notify.sh <low|default|high|urgent> <title> <message>" >&2
    exit 0
fi

priority=$1
title=$2
message=$3

if [ -z "$topic" ]; then
    exit 0
fi

# The campaign name orients the user when several campaigns share one topic.
campaign_name="campaign"
if [ -n "${CAMPAIGN_ROOT:-}" ] && [ -f "$CAMPAIGN_ROOT/campaign.json" ]; then
    campaign_name=$(jq -r '.campaign // "campaign"' "$CAMPAIGN_ROOT/campaign.json" 2>/dev/null)
fi

# --max-time bounds the whole request. Without it a hung proxy holds the tick
# lock for as long as the connection stays open, and every later tick exits
# quietly having done nothing.
#
# The response body is kept rather than discarded because ntfy returns the id it
# assigned the message, and that id is what stops the poller reading this push
# back as if the user had sent it.
response_body=$(mktemp)

http_status=$(curl --silent --show-error \
    --max-time "$NOTIFY_TIMEOUT_SECONDS" \
    --write-out '%{http_code}' \
    --output "$response_body" \
    --header "Title: [$campaign_name] $title" \
    --header "Priority: $priority" \
    --header "Tags: microscope" \
    --data "$message" \
    "$NTFY_SERVER/$topic" 2>&1)
curl_status=$?

notify_log="${CAMPAIGN_ROOT:-.}/notify.log"
if [ "$curl_status" -eq 0 ] && [ "$http_status" = "200" ]; then
    sent_message_id=$(jq -r '.id // empty' "$response_body" 2>/dev/null)
    if [ -n "$sent_message_id" ] && [ -n "${CAMPAIGN_ROOT:-}" ]; then
        echo "$sent_message_id" >> "$CAMPAIGN_ROOT/.ntfy_sent_ids"
    fi
    printf '%s  sent [%s] %s\n' "$(date -Is)" "$priority" "$title" >> "$notify_log"
else
    printf '%s  FAILED (curl %s, http %s) [%s] %s\n' \
        "$(date -Is)" "$curl_status" "$http_status" "$priority" "$title" >> "$notify_log"
fi

rm -f "$response_body"

exit 0
