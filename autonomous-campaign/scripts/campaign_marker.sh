#!/bin/bash
# The terminal marker a campaign job must leave behind, for skill
# `autonomous-campaign`. Sourced by a submit script, near the top:
#
#   source "$HOME/skills/autonomous-campaign/scripts/campaign_marker.sh"
#
# Why every campaign job needs one: the queue forgets a job the moment it ends,
# and it forgets a success exactly as thoroughly as a crash. The marker is the
# only evidence that survives, so the controller's rule is that a run which left
# no marker FAILED — however well it actually went. A wave whose scripts do not
# write markers is a wave that will be recorded as four failures and retried.
#
# Sourcing this installs the marker on every way out: normal exit, an error under
# `set -e`, and the TERM that PBS sends shortly before walltime. That last one is
# the case worth having a helper for, because a walltime kill spends the full
# GPU-hours and used to report zero.
#
# Set CAMPAIGN_GPU_COUNT before sourcing if the job asks for more than one GPU;
# the minutes recorded are wall minutes times that count, which is what the
# budget spends.

# `campaign_submit.sh` passes these three through `qsub -v`. Without them the
# marker would be written somewhere nothing reads, which is the same as not
# writing one — so this fails loudly rather than quietly.
: "${CAMPAIGN_ROOT:?campaign_marker.sh: CAMPAIGN_ROOT is not set — this job was not started by a campaign}"
: "${CAMPAIGN_RUN_ID:?campaign_marker.sh: CAMPAIGN_RUN_ID is not set}"
: "${CAMPAIGN_ATTEMPT:?campaign_marker.sh: CAMPAIGN_ATTEMPT is not set}"

campaign_marker_start_epoch=$(date +%s)
campaign_marker_file="$CAMPAIGN_ROOT/runs/$CAMPAIGN_RUN_ID/attempt_$CAMPAIGN_ATTEMPT/.terminal.json"

# Written through a temporary file and moved into place, so a job killed halfway
# through writing its own marker cannot leave a half-parsed one behind — the
# controller reads this file to decide whether the run succeeded.
campaign_write_marker() {
    local exit_status="$1"
    local elapsed_minutes gpu_minutes_used

    elapsed_minutes=$(( ( $(date +%s) - campaign_marker_start_epoch ) / 60 ))
    gpu_minutes_used=$(( elapsed_minutes * ${CAMPAIGN_GPU_COUNT:-1} ))

    mkdir -p "$(dirname "$campaign_marker_file")"
    jq -c -n \
        --argjson exit_status "$exit_status" \
        --argjson gpu_minutes_used "$gpu_minutes_used" \
        --arg job_id "${PBS_JOBID:-unknown}" \
        --arg finished_at "$(date -Is)" \
        '{exit_status:$exit_status, gpu_minutes_used:$gpu_minutes_used,
          job_id:$job_id, finished_at:$finished_at}' > "$campaign_marker_file.tmp"
    mv "$campaign_marker_file.tmp" "$campaign_marker_file"
}

# `$?` is read first in each trap because the trap body's own commands overwrite
# it. The TERM handler exits rather than returning, so the walltime kill really
# does end the job after the marker is safely on disk.
trap 'campaign_write_marker $?' EXIT
trap 'campaign_write_marker 143; exit 143' TERM
