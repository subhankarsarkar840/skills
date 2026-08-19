#!/usr/bin/env bash
set -euo pipefail

# Exercise review_sandbox.sh's containment: the read-only root, the scratch
# pinhole, both repository modes, the interpreter shim, and the scratch-backed
# CLI state. Login-safe: every probe is a filesystem operation; no external
# CLI is invoked and nothing computes.
#
#   bash ~/skills/review-gate/tests/test_sandbox.sh

readonly TEST_DIRECTORY="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly LAUNCHER="$(cd "$TEST_DIRECTORY/.." && pwd)/scripts/review_sandbox.sh"

if ! command -v bwrap > /dev/null; then
  echo "SKIP: bwrap is not installed — the wrapped modes cannot be tested here"
  exit 0
fi

test_root="$(mktemp -d /tmp/review-gate-test.XXXXXX)"
trap 'rm -rf "$test_root"' EXIT

passed_case_count=0

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

pass() {
  passed_case_count=$((passed_case_count + 1))
  printf 'ok: %s\n' "$1"
}

# The launcher protects whichever repository it is started in, so build one.
repo=$test_root/repo
mkdir -p "$repo"
git -C "$repo" init -q
echo data > "$repo/tracked.txt"
git -C "$repo" -c user.email=t@t -c user.name=t add tracked.txt
git -C "$repo" -c user.email=t@t -c user.name=t commit -qm init

export REVIEW_SCRATCH=$test_root/scratch
mkdir -p "$REVIEW_SCRATCH"

run_wrapped() {
  local mode=$1
  shift
  (cd "$repo" && bash "$LAUNCHER" "$mode" -- /bin/sh -c "$*")
}

# ------------------------------------------------------------ read-only root

[ "$(run_wrapped readonly 'touch "$HOME/review_gate_test_probe" 2>/dev/null; echo $?')" = "1" ] ||
  fail "home directory is writable in readonly mode"
[ ! -e "$HOME/review_gate_test_probe" ] || fail "the home probe file exists for real"
pass "home is read-only inside the wrapped modes"

[ "$(run_wrapped readonly 'touch "$REVIEW_SCRATCH/probe" && echo wrote')" = "wrote" ] ||
  fail "scratch is not writable"
[ -e "$REVIEW_SCRATCH/probe" ] || fail "the scratch write did not reach the real scratch"
pass "scratch is the writable pinhole"

# --------------------------------------------------------- repository modes

[ "$(run_wrapped readonly "touch '$repo/probe' 2>/dev/null; echo \$?")" = "1" ] ||
  fail "repository is writable in readonly mode"
[ "$(run_wrapped readonly "cat '$repo/tracked.txt'")" = "data" ] ||
  fail "repository is not readable in readonly mode"
pass "readonly mode: repository readable, not writable"

[ "$(run_wrapped blind "ls -A '$repo' | grep -c . || true")" = "0" ] ||
  fail "blind mode shows repository contents"
pass "blind mode: repository is an empty directory"

# ---------------------------------------------------------- interpreter shim

shim_probe_exit=0
run_wrapped readonly 'python3 --version' > /dev/null 2>&1 || shim_probe_exit=$?
[ "$shim_probe_exit" = "127" ] || fail "the interpreter shim did not refuse (exit $shim_probe_exit)"
pass "the interpreter shim refuses inside the sandbox"

# ------------------------------------------------------ scratch-backed state

if [ -d "$HOME/.codex" ]; then
  run_wrapped readonly 'touch "$HOME/.codex/sandbox_test_file"' ||
    fail "the codex state directory is not writable inside the sandbox"
  [ -e "$REVIEW_SCRATCH/cli-state/codex/sandbox_test_file" ] ||
    fail "the codex state write did not land in the scratch copy"
  [ ! -e "$HOME/.codex/sandbox_test_file" ] ||
    fail "the codex state write reached the REAL ~/.codex"
  pass "codex state writes land in the scratch copy only"

  if [ -f "$HOME/.codex/auth.json" ]; then
    [ "$(run_wrapped readonly 'touch "$HOME/.codex/auth.json" 2>/dev/null; echo $?')" = "1" ] ||
      fail "the codex credential is writable inside the sandbox"
    pass "the codex credential is read-only"
  fi

  if [ -f "$HOME/.codex/hooks.json" ]; then
    [ "$(run_wrapped readonly 'ls "$HOME/.codex/hooks.json" 2>/dev/null; echo $?')" != "0" ] ||
      fail "hooks.json is visible inside the sandbox although it is not seeded"
    pass "hooks.json is not seeded into the sandbox"
  fi
fi

if [ -d "$HOME/.kimi-code/bin" ]; then
  [ "$(run_wrapped readonly 'touch "$HOME/.kimi-code/bin/probe" 2>/dev/null; echo $?')" = "1" ] ||
    fail "the kimi binary directory is writable inside the sandbox"
  pass "the kimi binary directory is read-only"
fi

printf '\nall %s cases passed\n' "$passed_case_count"
