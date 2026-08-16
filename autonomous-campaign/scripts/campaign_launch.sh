#!/bin/bash
# One-command launch for skill `autonomous-campaign`.
#
# This is the last thing the invoking agent runs. By the time it is called the
# agent has already done the part that needs judgment — read the plan, written
# `campaign.json`, written the PBS scripts, written `ASSUMPTIONS.md`. This
# program does everything after that, so the user's involvement ends at "here is
# the plan, go".
#
#   compile  ->  validate  ->  init  ->  install cron  ->  confirm by push
#
# Any step failing stops the rest. A half-armed campaign — a ledger with no cron,
# or cron with no ledger — is worse than an unarmed one, because it looks started
# and never advances.
#
# Usage:
#   bash campaign_launch.sh <spec.json> <campaign_root> <wait|agent>

set -uo pipefail

SCRIPT_DIRECTORY=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

SPEC=${1:?spec.json required}
CAMPAIGN_ROOT_TARGET=$(readlink -m "${2:?campaign_root required}")
PARK_MODE=${3:?park mode required: wait or agent}

# ------------------------------------------------------------- compile and arm

echo "### 1/4  compiling"
bash "$SCRIPT_DIRECTORY/campaign_compile.sh" "$SPEC" "$CAMPAIGN_ROOT_TARGET" "$PARK_MODE" \
    || { echo "compile refused — campaign NOT armed" >&2; exit 1; }

echo
echo "### 2/4  initialising the ledger"
bash "$SCRIPT_DIRECTORY/campaign.sh" init "$SPEC" "$CAMPAIGN_ROOT_TARGET" \
    || { echo "init failed — campaign NOT armed" >&2; exit 1; }

# ------------------------------------------------------------------- cron entry

# The tick interval was derived by the compiler and written into the spec, so it
# is read back rather than recomputed — two places deriving the same number is
# how they drift.
tick_minutes=$(jq -r '.tick_minutes // 17' "$CAMPAIGN_ROOT_TARGET/campaign.json")

tick_line="*/$tick_minutes * * * * CAMPAIGN_ROOT=$CAMPAIGN_ROOT_TARGET bash $SCRIPT_DIRECTORY/campaign_tick.sh >> $CAMPAIGN_ROOT_TARGET/tick.log 2>&1"
watchdog_line="47 * * * * CAMPAIGN_ROOT=$CAMPAIGN_ROOT_TARGET bash $SCRIPT_DIRECTORY/campaign_watchdog.sh >> $CAMPAIGN_ROOT_TARGET/watchdog.log 2>&1"

echo
echo "### 3/4  installing cron"

# `crontab -e` is interactive and cannot be scripted. Reading the current table,
# appending, and piping it back is the only safe way — and it must be the whole
# table, because anything dropped here silently kills someone else's campaign.
existing_crontab=$(crontab -l 2>/dev/null)

if printf '%s\n' "$existing_crontab" | grep -qF "CAMPAIGN_ROOT=$CAMPAIGN_ROOT_TARGET "; then
    echo "  cron entries for this campaign already exist — leaving them alone"
else
    # The proxy and PATH blocks at the top of the crontab are not optional: cron
    # inherits no environment, so without them qsub is missing and `claude -p`
    # hangs on every tick. Refuse rather than install a campaign that cannot work.
    if ! printf '%s\n' "$existing_crontab" | grep -q '^PATH='; then
        echo "  FAIL  crontab has no PATH= line; cron would run without qsub." >&2
        echo "        Add PATH and the proxy variables at the top of 'crontab -e' first." >&2
        exit 1
    fi
    if ! printf '%s\n' "$existing_crontab" | grep -qi '^https_proxy='; then
        echo "  FAIL  crontab has no https_proxy= line; 'claude -p' would hang every tick." >&2
        exit 1
    fi

    # Named from the spec, not the directory — campaign roots are usually just
    # called "campaign", which makes for a useless comment in a shared crontab.
    crontab_comment=$(jq -r '.campaign' "$CAMPAIGN_ROOT_TARGET/campaign.json")

    printf '%s\n\n# campaign: %s (armed %s)\n%s\n%s\n' \
        "$existing_crontab" "$crontab_comment" "$(date -I)" "$tick_line" "$watchdog_line" \
        | crontab - || { echo "  FAIL  could not write crontab" >&2; exit 1; }

    echo "  installed: tick every ${tick_minutes} min, watchdog hourly"
fi

# ------------------------------------------------------------------- confirm

echo
echo "### 4/4  confirming"

campaign_name=$(jq -r '.campaign' "$CAMPAIGN_ROOT_TARGET/campaign.json")
stage_count=$(jq -r '.stages | length' "$CAMPAIGN_ROOT_TARGET/campaign.json")
run_count=$(jq -r '[.stages[] | (.runs // []) | length] | add // 0' "$CAMPAIGN_ROOT_TARGET/campaign.json")
deadline=$(jq -r '.budget.deadline' "$CAMPAIGN_ROOT_TARGET/campaign.json")

CAMPAIGN_ROOT="$CAMPAIGN_ROOT_TARGET" bash "$SCRIPT_DIRECTORY/campaign_notify.sh" default \
    "campaign armed: $campaign_name" \
    "$stage_count stages, $run_count runs, park mode '$PARK_MODE', deadline $deadline. Ticking every ${tick_minutes} min." || true

echo
echo "==================================================================="
echo "ARMED — $campaign_name"
echo "  $stage_count stages, $run_count runs, park mode: $PARK_MODE"
echo "  deadline: $deadline"
echo "  tick: every $tick_minutes min      watchdog: hourly at :47"
echo
echo "  watch:   cat $CAMPAIGN_ROOT_TARGET/JOURNAL.md"
echo "  status:  CAMPAIGN_ROOT=$CAMPAIGN_ROOT_TARGET bash $SCRIPT_DIRECTORY/campaign.sh status"
echo "  stop:    CAMPAIGN_ROOT=$CAMPAIGN_ROOT_TARGET bash $SCRIPT_DIRECTORY/campaign.sh halt 'reason'"
echo
echo "  From your phone, just text the ntfy topic in plain English:"
echo "    'status'                     -> where it is, answered immediately"
echo "    'pause' / 'retry <run_id>'   -> done on the next tick"
echo "    'how is S3 looking?'         -> read and answered in words"
echo "    'go with the wider one'      -> it works out what you meant, then"
echo "                                    asks you to confirm with 'yes'"
echo
echo "  Resolving a park and halting are always confirmed before they happen."
echo "  Nothing you text can change the plan, the metrics or the thresholds."
echo
echo "  Nothing further is required from you. Results and DECISIONS_TAKEN.md"
echo "  will be in $CAMPAIGN_ROOT_TARGET when it finishes."
echo "==================================================================="
