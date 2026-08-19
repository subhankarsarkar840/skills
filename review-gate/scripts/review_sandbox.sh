#!/bin/bash
# Launch one review process with the containment its phase needs, for skill
# `review-gate`.
#
# Usage:
#   bash ~/skills/review-gate/scripts/review_sandbox.sh <blind|readonly|open> -- <command> [args ...]
#
# Every mode shadows the Python interpreters with refusing stubs placed first on
# PATH, because nothing in a review may execute on a login node. The modes
# differ only in what they do to the repository:
#
#   blind     bubblewrap, repository replaced by an empty directory, and the
#             rest of the filesystem read-only except scratch and the CLI state
#             directories. Used for the G1 blind pass: a reviewer told to answer
#             from the plan alone then cannot do otherwise, because there is no
#             tree to read. The boundary is a mount, not an instruction.
#
#   readonly  bubblewrap, repository and the rest of the filesystem read-only,
#             with only scratch and the CLI state directories writable. Used by
#             the advisor, which reads and argues but never needs to run
#             anything.
#
#   open      no bubblewrap; the PATH shim only. Used for the exploration pass.
#             PBS authenticates with a setuid helper and setuid is ignored
#             inside an unprivileged user namespace, so a sandboxed reviewer
#             cannot submit its own diagnostics. Exploration is where
#             diagnostics matter, so it trades containment for `qsub`.
#
# What `open` gives up is real: the repository is protected only by the caller's
# integrity bracket, and kimi has no sandbox flag of its own. The PATH shim
# still stops a careless `python`, and `qsub` is deliberately not shimmed.

set -euo pipefail

# This skill is global, so the repository to protect is whichever one the caller
# is standing in rather than a fixed path.
REPO=$(git rev-parse --show-toplevel 2>/dev/null) || {
    echo "not inside a git repository — there is nothing for the sandbox to protect" >&2
    exit 1
}

# Shadowed by refusing stubs placed first on PATH inside the sandbox.
INTERPRETER_NAMES="python python3 pytest ipython jupyter torchrun accelerate conda"

# ------------------------------------------------------------------ arguments

if [ "$#" -lt 3 ]; then
    echo "usage: ~/skills/review-gate/scripts/review_sandbox.sh <blind|readonly|open> -- <command> [args ...]" >&2
    exit 1
fi

MODE=$1
shift

case "$MODE" in
    blind|readonly|open) : ;;
    *) echo "unknown mode '$MODE' — expected blind, readonly, or open" >&2 ; exit 1 ;;
esac

if [ "$1" != "--" ]; then
    echo "expected '--' between the mode and the command" >&2
    exit 1
fi
shift

# ---------------------------------------------------------------- preconditions

if [ -z "${REVIEW_SCRATCH:-}" ]; then
    echo "REVIEW_SCRATCH is not set — create it with mktemp -d /tmp/review-gate.XXXXXX" >&2
    exit 1
fi

# Canonicalize before checking, so "/tmp/../home/..." cannot slip past a textual
# test and make the repository writable.
scratch_resolved=$(readlink -m "$REVIEW_SCRATCH")

case "$scratch_resolved" in
    /tmp/*) : ;;
    *) echo "REVIEW_SCRATCH must resolve under /tmp — got '$scratch_resolved'" >&2 ; exit 1 ;;
esac

if [ ! -d "$scratch_resolved" ]; then
    echo "REVIEW_SCRATCH '$scratch_resolved' does not exist" >&2
    exit 1
fi

# The two bubblewrap modes cannot run without it. `open` does not use it.
if [ "$MODE" != "open" ] && ! command -v bwrap > /dev/null; then
    echo "bwrap is not installed — blind and readonly modes cannot be enforced" >&2
    exit 1
fi

# Note on codex hooks: under bubblewrap they run inside the sandbox, because
# codex is launched inside it, so a hook that shells out to python3 fails the
# same way any other interpreter call does. The MathRender Stop hook is the live
# example — LaTeX simply does not render during a blind pass.

# Interpreters are shadowed by refusing stubs placed first on PATH. This is the
# one protection every mode shares.
#
# Mounting /dev/null over each real interpreter would be stronger, and was tried
# first, but a bind of the host's /usr/bin keeps that directory's permissions,
# so an unprivileged user cannot lay anything over it. Making it writable would
# need an overlay mount, which is far more machinery than this is worth.
#
# So this stops the careless call, not a deliberate one: an absolute path to the
# real interpreter still works. That residual is documented in
# references/safety.md and it is why the guard hook, which does cover Claude
# agents properly, stays in place.
shim_directory=$scratch_resolved/no-compute-shim
mkdir -p "$shim_directory"

for interpreter_name in $INTERPRETER_NAMES; do
    cat > "$shim_directory/$interpreter_name" <<'STUB'
#!/bin/sh
echo "review-gate: '$(basename "$0")' does not run on a login node." >&2
echo "Write the script, then submit it as a PBS job — see skill pragya-compute." >&2
exit 127
STUB
    chmod +x "$shim_directory/$interpreter_name"
done

# ------------------------------------------------------------------------- run

# Temporary files land in scratch rather than anywhere durable.
export TMPDIR=$scratch_resolved
export PATH=$shim_directory:$PATH

# The exploration pass runs unwrapped so that PBS still authenticates. The shim
# above is the only containment it gets, which is why the caller must bracket it
# with the repository integrity check.
if [ "$MODE" = "open" ]; then
    exec "$@"
fi

# ------------------------------------------------------ bubblewrap modes only

# The root is mounted read-only. File permissions already protect /usr, /etc
# and other users' data, but they do not protect this user's own home — and the
# integrity bracket only watches the repository, so a writable root would let a
# wrapped reviewer modify ~/skills, other repositories, or dotfiles without
# detection. The only writable pinhole into the real filesystem is the scratch
# directory (already TMPDIR). Later mounts stack over the read-only root —
# verified 2026-08-18 on login01: a home write is refused with "Read-only file
# system" while the pinholes work.
#
# --dev is required: without it git cannot open /dev/null and fails immediately.
# --proc is deliberately absent; nothing here unshares the PID namespace, so the
# host /proc coming through the root bind is correct.
sandbox_arguments=(
    --ro-bind / /
    --dev /dev
    --die-with-parent
    --setenv PATH "$shim_directory:$PATH"
    --bind "$scratch_resolved" "$scratch_resolved"
)

# The external CLIs cannot run with a read-only home state: codex writes its
# sessions under ~/.codex and kimi under ~/.kimi-code. Binding the real
# directories writable was tried first and rejected — a wrapped reviewer could
# edit hooks.json, config.toml, or AGENTS.md there, and a later unsandboxed
# session would execute what it wrote. Each CLI instead sees a scratch-backed
# copy of its home: configuration is seeded by copy and dies with the scratch,
# the pieces that must stay real are re-bound read-only (codex's auth.json,
# kimi's own binary and skills mirror), and everything the reviewer writes is
# discarded after the gate. hooks.json is deliberately not seeded, so codex
# hooks do not run inside the sandbox at all.
codex_state_directory=$scratch_resolved/cli-state/codex
if [ -d "$HOME/.codex" ]; then
    mkdir -p "$codex_state_directory"
    for codex_seed_name in config.toml AGENTS.md installation_id; do
        if [ -f "$HOME/.codex/$codex_seed_name" ] && [ ! -e "$codex_state_directory/$codex_seed_name" ]; then
            cp "$HOME/.codex/$codex_seed_name" "$codex_state_directory/$codex_seed_name"
        fi
    done
    sandbox_arguments+=(--bind "$codex_state_directory" "$HOME/.codex")
    if [ -f "$HOME/.codex/auth.json" ]; then
        sandbox_arguments+=(--ro-bind "$HOME/.codex/auth.json" "$HOME/.codex/auth.json")
    fi
    # The standalone codex binary itself lives under ~/.codex/packages, so the
    # real packages tree is re-bound read-only — hidden, codex cannot launch;
    # writable, a reviewer could replace the binary a later session runs.
    if [ -d "$HOME/.codex/packages" ]; then
        sandbox_arguments+=(--ro-bind "$HOME/.codex/packages" "$HOME/.codex/packages")
    fi
fi

kimi_state_directory=$scratch_resolved/cli-state/kimi-code
if [ -d "$HOME/.kimi-code" ]; then
    mkdir -p "$kimi_state_directory"
    for kimi_seed_name in config.toml tui.toml device_id AGENTS.md; do
        if [ -f "$HOME/.kimi-code/$kimi_seed_name" ] && [ ! -e "$kimi_state_directory/$kimi_seed_name" ]; then
            cp "$HOME/.kimi-code/$kimi_seed_name" "$kimi_state_directory/$kimi_seed_name"
        fi
    done
    sandbox_arguments+=(--bind "$kimi_state_directory" "$HOME/.kimi-code")
    for kimi_read_only_name in bin skills; do
        if [ -d "$HOME/.kimi-code/$kimi_read_only_name" ]; then
            sandbox_arguments+=(--ro-bind "$HOME/.kimi-code/$kimi_read_only_name" "$HOME/.kimi-code/$kimi_read_only_name")
        fi
    done
fi

# The blind pass replaces the repository with an empty directory; `readonly`
# mounts it read-only. The repository mount comes last so it wins over every
# other mount above it.
if [ "$MODE" = "blind" ]; then
    sandbox_arguments+=(--tmpfs "$REPO")
else
    sandbox_arguments+=(--ro-bind "$REPO" "$REPO")
fi

exec bwrap "${sandbox_arguments[@]}" "$@"
