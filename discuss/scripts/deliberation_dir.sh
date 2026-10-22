#!/usr/bin/env bash
set -euo pipefail

# Create the deliberation directory, or find the one already in progress.
#
# The directory lives under ~/scratch/discuss/, not under /tmp. /tmp belongs to
# one login node, so a later session on another login node could not find a
# deliberation started in /tmp. The home file system is shared by every login
# node and every compute node, so an analyst's PBS diagnostic can also write its
# output there.
#
# Each repository has its own pointer file, so two deliberations in two
# repositories do not overwrite each other's pointer.
#
# Usage (run from inside the repository under deliberation):
#   deliberation_dir.sh new
#   deliberation_dir.sh current
#   deliberation_dir.sh list

readonly PROGRAM_NAME="discuss-directory"
readonly DELIBERATION_ROOT="$HOME/scratch/discuss"
readonly POINTER_DIRECTORY="$DELIBERATION_ROOT/pointers"

fail() {
  printf '%s: %s\n' "$PROGRAM_NAME" "$1" >&2
  exit 2
}

usage() {
  printf '%s\n' "Usage: deliberation_dir.sh new|current|list   (run inside the repository)" >&2
  exit 2
}

# The pointer is named after the repository's absolute path, with every "/"
# replaced by "_", so it is unique per repository.
find_pointer_file() {
  local repository_root

  repository_root="$(git rev-parse --show-toplevel 2> /dev/null)" ||
    fail "not inside a git repository; run this from the repository under deliberation"
  repository_name="$(basename "$repository_root")"
  pointer_file="$POINTER_DIRECTORY/${repository_root//\//_}"
}

create_deliberation_directory() {
  local deliberation_directory

  mkdir -p "$DELIBERATION_ROOT" "$POINTER_DIRECTORY"
  deliberation_directory="$(
    mktemp -d "$DELIBERATION_ROOT/${repository_name}_$(date +%Y%m%d_%H%M%S)_XXXX"
  )"

  # Each analyst writes its diagnostic scripts, job outputs and saved command
  # outputs only inside its own work directory.
  mkdir -p "$deliberation_directory/work/claude" "$deliberation_directory/work/gpt"

  printf '%s\n' "$deliberation_directory" > "$pointer_file"
  printf '%s\n' "$deliberation_directory"
}

print_current_deliberation_directory() {
  local deliberation_directory

  [[ -f "$pointer_file" ]] || fail "no deliberation has been started for this repository"
  deliberation_directory="$(cat "$pointer_file")"
  [[ -d "$deliberation_directory" ]] ||
    fail "the recorded deliberation directory is gone: $deliberation_directory"
  printf '%s\n' "$deliberation_directory"
}

# Newest first, so the deliberation a researcher means is usually the first line.
list_deliberation_directories() {
  [[ -d "$DELIBERATION_ROOT" ]] || fail "no deliberation has been started on this account"
  find "$DELIBERATION_ROOT" -mindepth 1 -maxdepth 1 -type d \
    -name "${repository_name}_*" -printf '%T@ %p\n' |
    sort -rn |
    cut -d ' ' -f 2-
}

[[ $# -eq 1 ]] || usage
find_pointer_file

case "$1" in
  new) create_deliberation_directory ;;
  current) print_current_deliberation_directory ;;
  list) list_deliberation_directories ;;
  *) usage ;;
esac
