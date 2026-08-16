#!/bin/bash
# Write DECISIONS_TAKEN.md, for skill `autonomous-campaign`.
#
# In `--parks=agent` mode the campaign makes calls the user would otherwise make.
# The user's stated strategy for that is "if the agent got one wrong, I rerun
# that arm" — which only works if a wrong call can actually be *found*. A
# judgment buried in a 400-line ledger has not been recorded in any useful sense.
#
# So this is the deliverable that sits next to the results: every decision the
# campaign made without the user, what it saw, and why it went that way. Two
# kinds, deliberately separated:
#
#   branch taken   — jq evaluated a pre-registered predicate. Nothing was
#                    improvised; the plan already contained this outcome.
#   agent judgment — a park an agent resolved. This is where a rerun-worthy
#                    mistake can live, and scientific ones are flagged loudest.
#
# Usage:
#   CAMPAIGN_ROOT=... bash campaign_decisions.sh [output_path]

set -uo pipefail

SCRIPT_DIRECTORY=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
source "$SCRIPT_DIRECTORY/campaign_lib.sh"

: "${CAMPAIGN_ROOT:?CAMPAIGN_ROOT must be set}"

OUTPUT_PATH=${1:-$CAMPAIGN_ROOT/DECISIONS_TAKEN.md}
LEDGER=$(ledger_file)

[ -f "$LEDGER" ] || { echo "no ledger at $LEDGER" >&2; exit 1; }

campaign_name=$(jq -r '.campaign // "campaign"' "$(spec_file)" 2>/dev/null)

# Parks carry their class on the PARKED event, and the resolution arrives later
# on a separate UNPARKED event. Joining them is what lets the report say whether
# a judgment was mere plumbing or an actual choice about the science.
park_class_for() {
    jq -r --arg q "$1" \
        'select(.type=="PARKED" and .data.question_id==$q) | .data.class // "unclassified"' \
        "$LEDGER" | tail -1
}

{
    echo "# Decisions taken — $campaign_name"
    echo
    echo "Generated $(date -Is) from \`ledger.jsonl\` at rev $(wc -l < "$LEDGER")."
    echo
    echo "Park mode: \`$(jq -r '.park_mode // "wait"' "$(spec_file)" 2>/dev/null)\`"
    echo

    # ------------------------------------------------------------ agent judgments
    echo "## Judgments the agent made for you"
    echo

    agent_judgment_count=$(jq -s '[.[] | select(.type=="UNPARKED" and .data.by=="agent")] | length' "$LEDGER")

    if [ "$agent_judgment_count" -eq 0 ]; then
        echo "None. Every park was answered by you, or none was raised."
    else
        echo "**$agent_judgment_count judgment(s).** Anything marked \`scientific\` chose"
        echo "something about the experiment rather than about plumbing — check those first."
        echo

        # Read as a stream so the timestamps come from the events themselves.
        jq -c 'select(.type=="UNPARKED" and .data.by=="agent")' "$LEDGER" | while IFS= read -r event; do
            question_id=$(jq -r '.data.question_id' <<< "$event")
            question_class=$(park_class_for "$question_id")

            echo "### \`$question_id\` — $question_class"
            echo
            echo "- **When:** $(jq -r '.ts' <<< "$event")"
            echo "- **Chose:** $(jq -r '.data.choice' <<< "$event")"
            echo "- **Because:** $(jq -r '.data.rationale // "(no rationale recorded)"' <<< "$event")"
            echo "- **Advisor:** $(jq -r '.data.advisor // "not_consulted"' <<< "$event")"
            echo "- **Question was:** $(jq -r --arg q "$question_id" \
                    'select(.type=="PARKED" and .data.question_id==$q) | .data.question' "$LEDGER" | tail -1)"
            echo
        done
    fi

    # ------------------------------------------------------- pre-registered branches
    echo "## Branches taken from the plan"
    echo
    echo "These were decided by jq against a predicate the plan registered in advance."
    echo "No judgment was involved; they are listed so the path through the DAG is legible."
    echo

    branch_count=$(jq -s '[.[] | select(.type=="DECISION_TAKEN")] | length' "$LEDGER")
    if [ "$branch_count" -eq 0 ]; then
        echo "None taken."
    else
        echo "| when | decision | branch |"
        echo "| --- | --- | --- |"
        jq -r 'select(.type=="DECISION_TAKEN")
               | "| \(.ts) | `\(.data.decision_id)` | `\(.data.branch | tostring)` |"' "$LEDGER"
    fi
    echo

    # -------------------------------------------------------------- what stopped
    echo "## Still open"
    echo

    open_park_count=$(jq -r '.parked | length' "$(snapshot_file)" 2>/dev/null || echo 0)
    if [ "$open_park_count" -eq 0 ]; then
        echo "Nothing. Campaign phase: \`$(jq -r '.phase' "$(snapshot_file)" 2>/dev/null)\`."
    else
        jq -r '.parked[] | "- **\(.question_id)** [\(.class // "unclassified")] — \(.question)"' "$(snapshot_file)"
    fi
} > "$OUTPUT_PATH"

echo "wrote $OUTPUT_PATH"
