#!/bin/bash
# Reads the user's replies off the ntfy topic, for skill `autonomous-campaign`.
#
# The campaign already pushes to the phone. This is the return path, so the user
# can text the topic from anywhere and get an answer without an SSH session.
#
# The user texts in ordinary English and the campaign does what they asked. Four
# kinds of message, handled four different ways, cheapest first:
#
#   a confirmation   -> "yes" or "no" to an action the agent proposed last tick.
#                       Commits the command it already composed. No model.
#   a control verb   -> the literal words `pause`, `resume`, `halt`, `retry`,
#                       `answer`. Parsed deterministically into INBOX.jsonl and
#                       applied by the controller in the same tick. No model.
#   a status question -> answered on the spot from state.json by
#                       `campaign_summary.sh`. Free, instant, no model.
#   anything else    -> handed to an agent, which reads the campaign, replies in
#                       plain English, and may act (see below).
#
# WHAT THE AGENT MAY DO WITH FREE TEXT
#
# It may steer the campaign: pause, resume, retry a run, resolve a park, halt.
# The two that are expensive to undo — resolving a park and halting — are
# proposed and committed only after the user says yes, because the risk being
# managed there is misreading a sentence, not a hostile sender. The rest happen
# immediately.
#
# It may NOT change what is being measured: no editing campaign.json, the
# ledger, a threshold, a metric or a split, and no submitting or cancelling PBS
# jobs by hand. That boundary is about scientific integrity rather than access —
# the G2 freeze is what makes the results mean anything, and a campaign that can
# rewrite its own plan mid-flight has no frozen anything.
#
# SECURITY POSTURE — read this before widening anything
#
# An ntfy topic has no authentication: the topic name is the only secret. The
# owner of this campaign has accepted that trade knowingly, on the basis that
# only they hold the topic. So the topic name IS the credential, and anyone
# holding it can now steer the campaign, not merely read it. Treat it like a
# password: never paste it into a shared document, a screenshot or a commit.
#
# Usage:
#   CAMPAIGN_ROOT=/path/to/campaign bash campaign_ntfy_poll.sh

set -uo pipefail

: "${CAMPAIGN_ROOT:?CAMPAIGN_ROOT must be set}"

SCRIPT_DIRECTORY=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
NTFY_SERVER=${NTFY_SERVER:-https://ntfy.sh}
POLL_TIMEOUT_SECONDS=15

topic=$(bash "$SCRIPT_DIRECTORY/campaign_notify.sh" --print-topic)
if [ -z "$topic" ]; then
    exit 0
fi

seen_ids_file="$CAMPAIGN_ROOT/.ntfy_seen_ids"
sent_ids_file="$CAMPAIGN_ROOT/.ntfy_sent_ids"
poll_since_file="$CAMPAIGN_ROOT/.ntfy_since"
questions_file="$CAMPAIGN_ROOT/phone_questions.jsonl"
inbox_file="$CAMPAIGN_ROOT/INBOX.jsonl"
pending_action_file="$CAMPAIGN_ROOT/pending_action.json"

# How long a proposal waits for a yes. Long enough to survive a meeting, short
# enough that a "yes" tomorrow morning is never read as agreeing to something
# proposed last night against state that has since moved on.
PROPOSAL_TTL_SECONDS=${PROPOSAL_TTL_SECONDS:-3600}

# First poll starts from now. A topic that has been in use for a while holds a
# backlog, and replaying it would apply days-old messages as fresh commands.
if [ ! -f "$poll_since_file" ]; then
    date +%s > "$poll_since_file"
fi
poll_since=$(cat "$poll_since_file")

send_reply() {
    local reply_title=$1
    local reply_body=$2

    bash "$SCRIPT_DIRECTORY/campaign_notify.sh" default "$reply_title" "$reply_body" 8>&- 9>&- || true
}

# "Where are we?" in its many spellings. Generous on purpose: this is the most
# common message by far and answering it costs nothing, so it should never wait
# for a tick. Asked in both the confirmation lane and the status lane, because
# checking the state before saying yes must not cancel the offer.
is_status_question() {
    grep -qE '(^|[^a-z])(status|progress|update|summary|alive|how is|how.s|what.s (happening|going)|where are we|any news)([^a-z]|$)' <<< "$1"
}

# `poll=1` makes this a one-shot fetch rather than a streaming subscription: the
# tick must not block. Any failure is silent — an unreachable ntfy is not a
# reason to disturb a campaign that is otherwise running fine.
poll_response=$(curl --silent --max-time "$POLL_TIMEOUT_SECONDS" \
    "$NTFY_SERVER/$topic/json?poll=1&since=$poll_since" 2>/dev/null)

if [ -z "$poll_response" ]; then
    date +%s > "$poll_since_file"
    exit 0
fi

new_question_count=0

while IFS= read -r poll_line; do
    jq -e . <<< "$poll_line" > /dev/null 2>&1 || continue

    message_event=$(jq -r '.event // empty' <<< "$poll_line")
    [ "$message_event" = "message" ] || continue

    message_id=$(jq -r '.id // empty' <<< "$poll_line")
    message_body=$(jq -r '.message // empty' <<< "$poll_line")
    message_title=$(jq -r '.title // empty' <<< "$poll_line")
    [ -n "$message_id" ] && [ -n "$message_body" ] || continue

    # Our own pushes come back on the same topic, and reading them back as user
    # questions makes the campaign interview itself. Two independent guards,
    # because the first one has a gap.
    #
    # By id is exact — but only for pushes sent since the id was being recorded.
    # Lose or reset `.ntfy_sent_ids` and every earlier push looks incoming.
    if grep -qxF "$message_id" "$sent_ids_file" 2>/dev/null; then
        continue
    fi

    # By title covers that gap and needs no state at all: every campaign push
    # carries "Title: [<campaign>] ...", and a message typed into the ntfy app
    # has none. Observed for real — a topic reused across a reset replayed three
    # old "campaign armed" pushes into the question queue.
    #
    # Any bracketed title is skipped, not just this campaign's own, because two
    # campaigns sharing a topic would otherwise answer each other's pushes.
    case "$message_title" in
        \[*\]*) continue ;;
    esac
    if grep -qxF "$message_id" "$seen_ids_file" 2>/dev/null; then
        continue
    fi
    echo "$message_id" >> "$seen_ids_file"

    # Lower-cased and whitespace-collapsed, only for matching. Everything that is
    # stored or shown to a human keeps the original text.
    normalized_body=$(printf '%s' "$message_body" \
        | tr '[:upper:]' '[:lower:]' \
        | tr -s '[:space:]' ' ' \
        | sed 's/^ //; s/ $//')
    first_word=${normalized_body%% *}

    # --------------------------------------------------- confirmation lane
    # The agent proposes the two actions that are expensive to undo — resolving
    # a park, and halting — rather than doing them, and leaves the exact command
    # here. This lane commits it. No model is involved: the command was already
    # composed and shown to the user, so all that is read here is the yes.
    if [ -f "$pending_action_file" ]; then
        proposal_age=$(( $(date +%s) - $(jq -r '.proposed_at // 0' "$pending_action_file") ))
        proposal_summary=$(jq -r '.summary // "that action"' "$pending_action_file")

        if [ "$proposal_age" -ge "$PROPOSAL_TTL_SECONDS" ]; then
            rm -f "$pending_action_file"
            send_reply "that offer expired" \
                "I had asked about $proposal_summary, but that was over an hour ago and the campaign has moved since. Tell me again if you still want it."

        elif grep -qxE '(yes|y|yep|yeah|yup|ok|okay|sure|do it|go ahead|please do|confirm|confirmed|approved|go)( please)?[.!]?' <<< "$normalized_body"; then
            # The id comes from the confirming message, not the proposal, so the
            # ledger entry points at the message that actually authorised it.
            jq -c --arg id "phone-$message_id" \
                '{id:$id, command, arg, choice, next, via:"ntfy"}' "$pending_action_file" >> "$inbox_file"
            rm -f "$pending_action_file"
            send_reply "doing it" \
                "Confirmed — $proposal_summary. It goes in on this tick; text me in a few minutes to see it landed."
            continue

        # The two sides are deliberately not symmetric. A yes must be the whole
        # message, because "yes but use seed 3 instead" is not agreement to what
        # was proposed. A no only has to start the message, since the cost of
        # reading one as a refusal by mistake is that nothing happens.
        # "stop" is deliberately absent: here it far more often means "halt the
        # campaign" than "drop that proposal", so it goes to the agent to read.
        elif grep -qE '^(no|nope|nah|cancel|dont|don.t|do not|forget it|leave it|never mind|nevermind)\b' <<< "$normalized_body"; then
            rm -f "$pending_action_file"
            send_reply "dropped it" \
                "Fine — I have not touched it. The campaign carries on as it was."
            continue

        elif ! is_status_question "$normalized_body"; then
            # Anything else means they have moved on, or answered with a
            # condition attached. Either way the offer lapses rather than lying
            # in wait for a "yes" that meant something else entirely — and they
            # are told, so a conditional yes is not mistaken for a done deal.
            #
            # Checking the status is the exception: someone asking where things
            # stand is usually deciding whether to say yes, and cancelling the
            # offer underneath them would be the opposite of helpful.
            rm -f "$pending_action_file"
            send_reply "that one is off the table" \
                "I did not do $proposal_summary — that needed a plain yes. Reading what you just sent now."
        fi
    fi

    # ------------------------------------------------------------- control lane
    case "$first_word" in
        pause|resume|halt|answer|retry)
            command_argument=""
            command_choice=""

            if [ "$first_word" = "answer" ]; then
                # `answer` is the only verb with a fixed shape: a question id and
                # a choice, both single tokens. Case matters — question ids are
                # written like "G-P1.0d" — so these come off the original text.
                command_argument=$(awk '{print $2}' <<< "$message_body")
                command_choice=$(awk '{print $3}' <<< "$message_body")
            elif [ "$first_word" = "retry" ]; then
                # Run ids are case-sensitive too, and there is nothing after one.
                command_argument=$(awk '{print $2}' <<< "$message_body")
            else
                # `halt`, `pause` and `resume` take an optional free-text reason,
                # which is the whole rest of the line and goes into the ledger
                # exactly as it was typed.
                command_argument=$(cut -s -d' ' -f2- <<< "$message_body")
            fi

            # Typing the bare verb is a common slip, and the fix is to say what
            # was missing rather than to guess. Anyone who would rather not
            # remember the shape at all can just write a sentence instead.
            if [ "$first_word" = "answer" ] && { [ -z "$command_argument" ] || [ -z "$command_choice" ]; }; then
                send_reply "could not act on that" \
                    "That needs a question and a choice: answer <question_id> <choice>. Or just tell me in words which way you want it and I will work it out."
                continue
            fi
            if [ "$first_word" = "retry" ] && [ -z "$command_argument" ]; then
                send_reply "could not act on that" \
                    "That needs a run to retry: retry <run_id>. Send 'status' to see which runs failed."
                continue
            fi

            jq -c -n \
                --arg id "phone-$message_id" \
                --arg command "$first_word" \
                --arg arg "$command_argument" \
                --arg choice "$command_choice" \
                '{id:$id, command:$command, arg:$arg, choice:$choice, next:"", via:"ntfy"}' \
                >> "$inbox_file"

            send_reply "queued: $first_word" \
                "Understood. '$first_word' goes into the campaign inbox and the controller applies it on this tick. Send 'status' in a few minutes to confirm it took effect."
            continue
            ;;
    esac

    # -------------------------------------------------------------- status lane
    if is_status_question "$normalized_body"; then
        campaign_summary=$(bash "$SCRIPT_DIRECTORY/campaign_summary.sh" 2>&1)
        send_reply "status" "$campaign_summary"
        continue
    fi

    # ---------------------------------------------------------- free-text lane
    # Everything else is stored verbatim and handed to an agent on this tick. It
    # works out whether the message was a question to answer or something to do,
    # and the text is never pattern-matched into a command here.
    jq -c -n \
        --arg id "$message_id" \
        --arg text "$message_body" \
        --arg received "$(date -Is)" \
        '{id:$id, text:$text, received:$received}' \
        >> "$questions_file"

    new_question_count=$(( new_question_count + 1 ))

    send_reply "on it" \
        "Reading the campaign now — I will come back to you shortly. (For an instant answer, send 'status'.)"
done <<< "$poll_response"

date +%s > "$poll_since_file"

# These two files grow forever otherwise, and only the recent tail is ever
# consulted — a message id from last week cannot arrive again.
for id_file in "$seen_ids_file" "$sent_ids_file"; do
    if [ -f "$id_file" ] && [ "$(wc -l < "$id_file")" -gt 1000 ]; then
        tail -500 "$id_file" > "$id_file.trimmed"
        mv "$id_file.trimmed" "$id_file"
    fi
done

if [ "$new_question_count" -gt 0 ]; then
    echo "phone: $new_question_count new question(s) queued"
fi
