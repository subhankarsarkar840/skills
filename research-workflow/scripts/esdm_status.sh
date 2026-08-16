#!/bin/bash
# Operational status of everything currently on the PBS queue.
#
# Read-only and login-node safe: it runs qstat, reads files under logs/, and
# does nothing else. It answers "are the runs alive and progressing", not "what
# did they score" — metric extraction is per-track and belongs in the
# experiment record under plan_docs/, not in a status script.
#
# Usage:  bash scripts/status.sh [active_hours]
#           active_hours — how far back a log directory counts as active (default 24)

set -uo pipefail

cd /home/scai/phd/aiz228171/scratch/ESDM

ACTIVE_HOURS=${1:-24}
ACTIVE_MINUTES=$((ACTIVE_HOURS * 60))
STALL_MINUTES=30
RUNNING_CAP=10
QUEUED_CAP=20
NOW=$(date +%s)

# ---------------------------------------------------------------- queue state

echo "=== QUEUE ==="
qstat -u "$USER" 2>/dev/null || echo "qstat produced no output"

# Counts come from the 'job_state' field of qstat -f rather than a column of
# plain qstat, because the column layout of plain qstat is not stable.

# A failed qstat must never be reported as an empty queue: "0 running, 10 slots
# free" is the most dangerous wrong answer this script could give.
if ! job_states=$(qstat -f -u "$USER" 2>/dev/null | grep 'job_state =' | awk '{print $3}'); then
    if ! qstat -f -u "$USER" >/dev/null 2>&1; then
        echo
        echo "QUEUE STATE UNKNOWN — qstat failed. Do not infer headroom from this."
        job_states=""
        queue_known=0
    fi
fi
queue_known=${queue_known:-1}

running_jobs=$(printf '%s\n' "$job_states" | grep -c '^R$')
queued_jobs=$(printf '%s\n' "$job_states" | grep -c '^Q$')
held_jobs=$(printf '%s\n' "$job_states" | grep -c '^H$')

if [ "$queue_known" -eq 1 ]; then
    echo
    echo "running $running_jobs/$RUNNING_CAP    queued $queued_jobs/$QUEUED_CAP    held $held_jobs"
    echo "submit headroom: $((RUNNING_CAP - running_jobs)) running slots, $((QUEUED_CAP - queued_jobs)) queue slots"
fi

if [ "$held_jobs" -gt 0 ]; then
    echo "WARNING: $held_jobs job(s) held — a held job never starts and never reports"
fi

# ------------------------------------------------------------- active log dirs

# A directory's own mtime does not change while a file inside it grows, so the
# active set is derived from recently written FILES and then reduced to their
# parent directories. This covers both naming conventions in logs/ at once:
# the per-job logs/pbs_<tag>/ dirs and the per-run logs/<timestamp>_<label>/ dirs.
active_dirs=$(find logs -mindepth 2 -maxdepth 2 -type f -mmin "-$ACTIVE_MINUTES" -printf '%h\n' 2>/dev/null | sort -u)

# Files written straight into logs/ rather than into a run directory. About 155
# live there, including the tmux_<job>.out captures the babysitting loop reads.
# A -mindepth 2 search never sees them, so they were previously invisible.
active_root_files=$(find logs -maxdepth 1 -type f -mmin "-$ACTIVE_MINUTES" 2>/dev/null | sort)

# Both scans below walk the combined set. find accepts plain files as starting
# points, so a single list works for directories and loose files alike.
scan_targets="$active_dirs $active_root_files"

if [ -z "$active_dirs$active_root_files" ]; then
    echo
    echo "=== NOTHING IN logs/ WRITTEN IN THE LAST ${ACTIVE_HOURS}h ==="
    exit 0
fi

# Log directory names in this repo never contain spaces, so the unquoted
# expansions below are safe and keep the loops readable.

echo
echo "=== ACTIVE LOG DIRECTORIES (written in the last ${ACTIVE_HOURS}h) ==="

for dir in $active_dirs; do
    newest_epoch=$(find "$dir" -maxdepth 1 -type f -printf '%T@\n' | sort -rn | head -1 | cut -d. -f1)
    idle_minutes=$(( (NOW - newest_epoch) / 60 ))
    sentinel_count=$(find "$dir" -maxdepth 1 -name '*.done' | wc -l)
    lane_count=$(find "$dir" -maxdepth 1 -name '*.out' | wc -l)

    # A `.done` file is NOT success evidence. Existing runners touch it
    # unconditionally after `wait` (see scripts/pbs_gm_w5.sh:63), so it means
    # "the script reached its last line" — lanes inside it may have died. It
    # also says nothing about the other lanes in a multi-lane directory.
    if [ "$sentinel_count" -gt 0 ]; then
        finish_state="terminated, outcome unknown ($sentinel_count sentinel(s), $lane_count lane(s))"
    else
        finish_state="no sentinel — still running or killed"
    fi

    echo "$dir"
    echo "    last write ${idle_minutes}m ago — $finish_state"

    # A run that is still queued-or-running but has written nothing for half an
    # hour is the signature of a hang, a deadlocked dataloader, or a GPU that
    # was taken by another process.
    if [ "$sentinel_count" -eq 0 ] && [ "$idle_minutes" -ge "$STALL_MINUTES" ] && [ "$running_jobs" -gt 0 ]; then
        echo "    IDLE CANDIDATE — no output for ${idle_minutes}m while $running_jobs job(s) run."
        echo "      Job correlation unavailable: nothing maps a PBS job to this directory."
    fi
done

if [ -n "$active_root_files" ]; then
    echo
    echo "=== ACTIVE FILES DIRECTLY IN logs/ (tmux captures and loose logs) ==="
    for root_file in $active_root_files; do
        newest_epoch=$(stat -c %Y "$root_file")
        idle_minutes=$(( (NOW - newest_epoch) / 60 ))
        echo "$root_file — last write ${idle_minutes}m ago"
    done
fi

# --------------------------------------------------------------- health scan

# Only text outputs are scanned; checkpoints and cached tensors in the same
# directories are large and would dominate the runtime.
TEXT_FILES=(--include=*.out --include=*.log --include=*.e[0-9]* --include=*.o[0-9]*)

echo
echo "=== HEALTH SCAN ==="

# Matching lines are printed, not just filenames, because most of these
# patterns have benign forms — "mmd pre nan" at step 0 is initialization, a
# "walltime" mention may be an echoed PBS header — and showing the line lets
# the reader rule that out without a second grep.
scan_for() {
    local label="$1"
    local pattern="$2"
    local extra_flag="$3"

    local hits
    local grep_status
    hits=$(grep -rinF "${TEXT_FILES[@]}" $extra_flag -e "$pattern" $scan_targets 2>/dev/null) && grep_status=0 || grep_status=$?

    # grep exits 1 for "no match" and above 1 for a real error. Reporting an
    # error as "clean" would be a monitor claiming health it never measured.
    if [ "$grep_status" -gt 1 ]; then
        echo "$label: SCAN FAILED (grep exit $grep_status) — health UNKNOWN, not clean"
        return
    fi

    if [ -z "$hits" ]; then
        echo "$label: clean"
        return
    fi

    local line_count
    local file_count
    line_count=$(printf '%s\n' "$hits" | wc -l)
    file_count=$(printf '%s\n' "$hits" | cut -d: -f1 | sort -u | wc -l)

    # Both ends, not the first three. Benign hits cluster at initialization —
    # "mmd pre nan" at step 0 — while a real failure usually appears late, so
    # showing only the head hides exactly the hit that matters.
    echo "$label: $line_count line(s) in $file_count file(s)"
    printf '%s\n' "$hits" | head -2 | cut -c1-150 | sed 's/^/    first: /'

    if [ "$line_count" -gt 4 ]; then
        printf '%s\n' "$hits" | tail -2 | cut -c1-150 | sed 's/^/    last:  /'
    fi
}

# -w keeps "nan" from matching "nanoseconds" and similar ordinary words.
scan_for "nan            " "nan" "-w"
scan_for "traceback      " "Traceback" ""
scan_for "cuda OOM       " "out of memory" ""
scan_for "cuda error     " "CUDA error" ""
scan_for "walltime kill  " "walltime" ""

# --------------------------------------------------- non-empty PBS error files

echo
echo "=== NON-EMPTY PBS ERROR FILES ==="

error_files=$(find $scan_targets -maxdepth 1 -type f -name '*.e[0-9]*' -size +0 2>/dev/null)

if [ -z "$error_files" ]; then
    echo "none"
    exit 0
fi

for error_file in $error_files; do
    echo "--- $error_file"
    tail -5 "$error_file"
done
