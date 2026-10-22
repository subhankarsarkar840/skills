#!/usr/bin/env bash
set -euo pipefail

# Start one reviewer or analyst from another model family, for any main agent.
#
# This is the only launcher that skill `review-gate` and skill `discuss` use, so
# the containment rules live in one place. A Claude, codex or kimi main agent
# runs the same command; nothing here needs the tools of a particular agent.
#
# Usage:
#   run_reviewer.sh FAMILY PASS PROMPT_FILE OUTPUT_FILE [EFFORT]
#
#   FAMILY  gpt     gpt-6-astra through `codex exec`
#           claude  Claude Opus through `claude -p`
#   PASS    blind   answer from the prompt alone; no repository, no tools
#           explore full read and write access, may submit its own PBS jobs
#           advise  read the repository, write nothing, run nothing
#   EFFORT  low | medium | high, default medium. xhigh, max and ultra are refused.
#
# REVIEW_SCRATCH must be set to a directory under /tmp; review_sandbox.sh needs it.
#
# How each pass is contained:
#
#   gpt blind     bubblewrap `blind`: the repository is an empty directory.
#   gpt advise    bubblewrap `readonly`: the whole filesystem is read-only.
#   gpt explore   no bubblewrap and no codex sandbox. Verified 2026-10-18 on
#                 login03: `qstat` fails inside codex `workspace-write`, even
#                 with network access, and works only with full access. PBS is
#                 the reason the pass exists, so it takes full access.
#   claude *      no bubblewrap, because `claude` cannot start with a read-only
#                 home directory. The tool list is the containment instead:
#                 blind has no tools, advise has Read, Grep and Glob only, and
#                 explore runs in auto permission mode with every tool.
#
# Every pass puts the refusing Python stubs of review_sandbox.sh first on PATH.
# The Claude reviewer is also covered by the login-node guard hook, because
# `claude -p` loads the user's hooks. The GPT reviewer has the stubs only.

readonly PROGRAM_NAME="run-reviewer"
readonly SCRIPTS_DIRECTORY="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly SANDBOX_LAUNCHER="$SCRIPTS_DIRECTORY/review_sandbox.sh"
readonly GPT_MODEL="gpt-6-astra"
readonly CLAUDE_MODEL="opus"

fail() {
  printf '%s: %s\n' "$PROGRAM_NAME" "$1" >&2
  exit 2
}

usage() {
  printf '%s\n' \
    "Usage: run_reviewer.sh <gpt|claude> <blind|explore|advise> PROMPT_FILE OUTPUT_FILE [low|medium|high]"
}

parse_arguments() {
  [[ $# -eq 4 || $# -eq 5 ]] || {
    usage >&2
    exit 2
  }
  family="$1"
  pass="$2"
  prompt_file="$3"
  output_file="$4"
  effort="${5:-medium}"
}

# The effort ceiling is a cost rule, so it is enforced here and not left to the
# caller's prose: one improvised `xhigh` round is expensive and nobody sees it.
validate_arguments() {
  case "$family" in
    gpt | claude) : ;;
    *) fail "family must be gpt or claude, got '$family'" ;;
  esac
  case "$pass" in
    blind | explore | advise) : ;;
    *) fail "pass must be blind, explore or advise, got '$pass'" ;;
  esac
  case "$effort" in
    low | medium | high) : ;;
    *) fail "effort must be low, medium or high; xhigh, max and ultra are never permitted" ;;
  esac

  [[ -f "$prompt_file" ]] || fail "prompt file does not exist: $prompt_file"
  [[ -n "${REVIEW_SCRATCH:-}" ]] ||
    fail "REVIEW_SCRATCH is not set; create it with mktemp -d /tmp/review-gate.XXXXXX"
  [[ -x "$SANDBOX_LAUNCHER" ]] || fail "sandbox launcher is missing: $SANDBOX_LAUNCHER"
}

# An exploring reviewer may wait for its own PBS diagnostic, so it gets longer.
choose_timeout() {
  if [[ "$pass" == "explore" ]]; then
    timeout_seconds=1800
  else
    timeout_seconds=900
  fi
}

run_gpt_reviewer() {
  command -v codex > /dev/null || fail "codex is not on PATH"

  if [[ "$pass" == "explore" ]]; then
    bash "$SANDBOX_LAUNCHER" open -- \
      timeout "$timeout_seconds" \
      codex exec --dangerously-bypass-approvals-and-sandbox -m "$GPT_MODEL" \
      -c model_reasoning_effort="$effort" \
      -o "$output_file" - < "$prompt_file"
    return
  fi

  # blind and advise both need bubblewrap, so bwrap must exist; never fall back
  # to running them uncontained.
  command -v bwrap > /dev/null || fail "bwrap is missing; the $pass pass cannot be contained"
  if [[ "$pass" == "blind" ]]; then
    sandbox_mode="blind"
  else
    sandbox_mode="readonly"
  fi
  bash "$SANDBOX_LAUNCHER" "$sandbox_mode" -- \
    timeout "$timeout_seconds" \
    codex exec -s read-only -m "$GPT_MODEL" \
    -c model_reasoning_effort="$effort" \
    -o "$output_file" - < "$prompt_file"
}

run_claude_reviewer() {
  local claude_tool_arguments

  command -v claude > /dev/null || fail "claude is not on PATH"

  if [[ "$pass" == "blind" ]]; then
    claude_tool_arguments=(--tools "")
  elif [[ "$pass" == "advise" ]]; then
    claude_tool_arguments=(--tools "Read,Grep,Glob" --permission-mode dontAsk)
  else
    claude_tool_arguments=(--permission-mode auto --permission-prompts none)
  fi

  bash "$SANDBOX_LAUNCHER" open -- \
    timeout "$timeout_seconds" \
    claude -p --model "$CLAUDE_MODEL" --effort "$effort" \
    --no-session-persistence --output-format text \
    "${claude_tool_arguments[@]}" \
    < "$prompt_file" > "$output_file"
}

parse_arguments "$@"
validate_arguments
choose_timeout

if [[ "$family" == "gpt" ]]; then
  run_gpt_reviewer
else
  run_claude_reviewer
fi

[[ -s "$output_file" ]] || fail "the $family reviewer returned nothing; scratch kept at $REVIEW_SCRATCH"
printf 'reviewer %s, pass %s, effort %s: answer at %s\n' \
  "$family" "$pass" "$effort" "$output_file"
