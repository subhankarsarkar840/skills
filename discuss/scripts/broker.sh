#!/usr/bin/env bash
set -euo pipefail

# Run one host-only PBS query on an analyst's behalf and record it.
#
# Both analysts read the repository themselves inside their own containment, so
# the only thing neither can do is talk to PBS: `qstat` authenticates through a
# setuid helper, and setuid is ignored inside an unprivileged user namespace.
# That single gap is this script's entire reason to exist.
#
# The allowlist is therefore one command long. Adding anything an analyst could
# already run for itself — git, cat, grep, jq — would not add a capability; it
# would open a door onto the raw host that the analyst's own containment was
# meant to close, and it would do so through the one path nobody is sandboxing.
#
# The command is executed as argv with no shell, so a pipe, a redirect, or a `;`
# in an argument is data and cannot start a second program.
#
# Usage:
#   broker.sh RECORD_DIRECTORY -- qstat [ARG...]

readonly PROGRAM_NAME="discuss-broker"

# One entry, on purpose. See the header before widening it.
readonly ALLOWED_COMMANDS=(qstat)

fail() {
  printf '%s: %s\n' "$PROGRAM_NAME" "$1" >&2
  exit 2
}

usage() {
  printf '%s\n' \
    "Usage: broker.sh RECORD_DIRECTORY -- COMMAND [ARG...]" \
    "" \
    "Runs one allowlisted host query, records it as JSON, and prints the record." \
    "Allowed: ${ALLOWED_COMMANDS[*]}"
}

list_contains() {
  local wanted="$1"
  shift
  local candidate

  for candidate in "$@"; do
    if [[ "$candidate" == "$wanted" ]]; then
      return 0
    fi
  done
  return 1
}

parse_arguments() {
  [[ $# -ge 3 ]] || {
    usage >&2
    exit 2
  }
  record_directory="$1"
  shift
  [[ "$1" == "--" ]] || fail "expected -- between the record directory and the command"
  shift
  requested_argv=("$@")

  [[ -d "$record_directory" ]] ||
    fail "record directory does not exist: $record_directory"
}

validate_requested_command() {
  local argument

  list_contains "${requested_argv[0]}" "${ALLOWED_COMMANDS[@]}" ||
    fail "command is not on the read-only allowlist: ${requested_argv[0]}"

  # PBS clients take short flags only, so a long option is either a typo or
  # something newer than this allowlist has been checked against. `-o` is named
  # separately because it is the one short flag on any PBS client that writes.
  for argument in "${requested_argv[@]}"; do
    if [[ "$argument" == "-o" ]]; then
      fail "output flags are not permitted: $argument"
    fi
    if [[ "$argument" == --* ]]; then
      fail "long options are not permitted: $argument"
    fi
  done
}

# Records are numbered so the ledger shows the order the analysts asked in.
next_record_path() {
  local existing_count

  existing_count="$(
    find "$record_directory" -maxdepth 1 -type f -name '*.json' | wc -l
  )"
  printf '%s/%03d_%s.json\n' \
    "$record_directory" "$((existing_count + 1))" "${requested_argv[0]}"
}

# Built one element at a time through --arg. jq's own --args would re-parse an
# argument such as `-Qf` as a jq option and abort.
build_requested_argv_json() {
  local argument

  requested_argv_json='[]'
  for argument in "${requested_argv[@]}"; do
    requested_argv_json="$(
      jq -c --arg argument "$argument" '. + [$argument]' <<<"$requested_argv_json"
    )"
  done
}

run_and_record_command() {
  local stdout_file
  local stderr_file
  local command_exit_status
  local record_path

  build_requested_argv_json
  record_path="$(next_record_path)"
  stdout_file="$(mktemp)"
  stderr_file="$(mktemp)"

  # A query that fails is evidence — "the queue does not exist" answers a
  # question. Only this one command may fail without stopping the script, which
  # is why it is caught here rather than by turning `set -e` off for the file:
  # a broken mktemp or jq must still abort instead of writing a garbage record.
  if "${requested_argv[@]}" > "$stdout_file" 2> "$stderr_file"; then
    command_exit_status=0
  else
    command_exit_status=$?
  fi

  jq -n \
    --argjson argv "$requested_argv_json" \
    --argjson exit_status "$command_exit_status" \
    --rawfile stdout "$stdout_file" \
    --rawfile stderr "$stderr_file" \
    '{argv: $argv, exit_status: $exit_status, stdout: $stdout, stderr: $stderr}' \
    > "$record_path"

  rm -f "$stdout_file" "$stderr_file"
  cat "$record_path"
}

parse_arguments "$@"
validate_requested_command
run_and_record_command
