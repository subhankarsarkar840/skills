#!/usr/bin/env bash
set -euo pipefail

# Create the deliberation directory, or find the one already in progress.
#
# The directory name is random, so a facilitator that loses its context loses the
# deliberation with it: `/discuss continue D1` would have nothing but chat memory
# to work from. This records the path in one fixed place, so a later session — or
# a later turn after a compaction — can pick the deliberation back up.
#
# Usage:
#   deliberation_dir.sh new
#   deliberation_dir.sh current

readonly PROGRAM_NAME="discuss-directory"
readonly POINTER_FILE="$HOME/.cache/discuss/current"

fail() {
  printf '%s: %s\n' "$PROGRAM_NAME" "$1" >&2
  exit 2
}

create_deliberation_directory() {
  local deliberation_directory

  # Outside every repository on purpose: inside one, these files are untracked
  # changes and the snapshot reports drift the deliberation caused itself.
  deliberation_directory="$(mktemp -d /tmp/discuss.XXXXXX)"
  mkdir -p "$deliberation_directory/brokered"
  mkdir -p "$(dirname "$POINTER_FILE")"
  printf '%s\n' "$deliberation_directory" > "$POINTER_FILE"
  printf '%s\n' "$deliberation_directory"
}

print_current_deliberation_directory() {
  local deliberation_directory

  [[ -f "$POINTER_FILE" ]] || fail "no deliberation has been started on this machine"
  deliberation_directory="$(cat "$POINTER_FILE")"
  [[ -d "$deliberation_directory" ]] ||
    fail "the recorded deliberation directory is gone: $deliberation_directory"
  printf '%s\n' "$deliberation_directory"
}

[[ $# -eq 1 ]] || {
  printf '%s\n' "Usage: deliberation_dir.sh new|current" >&2
  exit 2
}

case "$1" in
  new) create_deliberation_directory ;;
  current) print_current_deliberation_directory ;;
  *)
    printf '%s\n' "Usage: deliberation_dir.sh new|current" >&2
    exit 2
    ;;
esac
