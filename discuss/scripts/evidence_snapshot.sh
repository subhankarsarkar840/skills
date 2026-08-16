#!/usr/bin/env bash
set -euo pipefail

# Freeze what the analysts are reasoning about, so a mid-deliberation edit cannot
# silently invalidate their conclusions.
#
# Two sessions sharing one working tree is the normal case here, not the
# pathological one, so `capture` runs before round 1 and `compare` runs before
# the digest is written. Any path that moved between them invalidates every
# claim resting on it.
#
# Analysts routinely cite files the researcher never listed as a source path. A
# snapshot covering only the listed paths reports "no drift" while a cited file
# moves underneath a claim, so `extend` adds every newly cited path after each
# round. A path added by `extend` is digested when it is added, not before round
# 1, so it is watched from that moment on and not retroactively.
#
# Usage:
#   evidence_snapshot.sh capture REPOSITORY_ROOT OUTPUT_JSON SOURCE_PATH...
#   evidence_snapshot.sh extend  REPOSITORY_ROOT SNAPSHOT_JSON SOURCE_PATH...
#   evidence_snapshot.sh compare REPOSITORY_ROOT SNAPSHOT_JSON

readonly PROGRAM_NAME="discuss-snapshot"

fail() {
  printf '%s: %s\n' "$PROGRAM_NAME" "$1" >&2
  exit 2
}

usage() {
  printf '%s\n' \
    "Usage:" \
    "  evidence_snapshot.sh capture REPOSITORY_ROOT OUTPUT_JSON SOURCE_PATH..." \
    "  evidence_snapshot.sh extend  REPOSITORY_ROOT SNAPSHOT_JSON SOURCE_PATH..." \
    "  evidence_snapshot.sh compare REPOSITORY_ROOT SNAPSHOT_JSON"
}

# A source path may be a file or a directory, and either may be absent. A
# directory digests as the hash of its files' hashes in sorted order, so a new
# or deleted file inside it counts as drift.
digest_of_path() {
  local target_path="$1"

  if [[ -f "$target_path" ]]; then
    sha256sum "$target_path" | awk '{print $1}'
    return
  fi
  if [[ -d "$target_path" ]]; then
    find "$target_path" -type f -print0 |
      sort -z |
      xargs -0 --no-run-if-empty sha256sum |
      sha256sum |
      awk '{print $1}'
    return
  fi
  printf 'absent\n'
}

# The working tree's own dirtiness is part of the evidence: a claim read off a
# clean tree does not survive someone staging an edit underneath it.
digest_of_worktree_state() {
  git -C "$repository_root" status --porcelain=v1 --untracked-files=all |
    sha256sum |
    awk '{print $1}'
}

capture_snapshot() {
  local source_path
  local paths_json='[]'

  for source_path in "${source_paths[@]}"; do
    paths_json="$(
      jq -c \
        --arg path "$source_path" \
        --arg digest "$(digest_of_path "$source_path")" \
        '. + [{path: $path, digest: $digest}]' <<<"$paths_json"
    )"
  done

  jq -n \
    --arg repository_root "$repository_root" \
    --arg head "$(git -C "$repository_root" rev-parse HEAD)" \
    --arg worktree_digest "$(digest_of_worktree_state)" \
    --arg captured_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --argjson source_paths "$paths_json" \
    '{
      repository_root: $repository_root,
      head: $head,
      worktree_digest: $worktree_digest,
      captured_at: $captured_at,
      source_paths: $source_paths
    }' > "$output_path"

  printf 'captured %s paths at HEAD %s\n' \
    "${#source_paths[@]}" "$(jq -r '.head' "$output_path")"
}

# Adds paths the analysts cited but the researcher never listed. A path already
# in the snapshot keeps its original digest: re-digesting it here would erase the
# drift the compare exists to find.
extend_snapshot() {
  local source_path
  local extended_snapshot
  local added_count=0

  extended_snapshot="$(cat "$snapshot_path")"

  for source_path in "${source_paths[@]}"; do
    if jq -e --arg path "$source_path" \
        'any(.source_paths[]; .path == $path)' <<<"$extended_snapshot" > /dev/null; then
      continue
    fi
    extended_snapshot="$(
      jq -c \
        --arg path "$source_path" \
        --arg digest "$(digest_of_path "$source_path")" \
        --arg digested_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
        '.source_paths += [{path: $path, digest: $digest, digested_at: $digested_at}]' \
        <<<"$extended_snapshot"
    )"
    added_count=$((added_count + 1))
  done

  # Staged and moved, so an interrupted extend cannot leave a truncated snapshot
  # where the compare expects a complete one.
  printf '%s\n' "$extended_snapshot" > "$snapshot_path.staged"
  mv "$snapshot_path.staged" "$snapshot_path"

  printf 'extended with %s newly cited paths (%s watched in total)\n' \
    "$added_count" "$(jq '.source_paths | length' "$snapshot_path")"
}

# Prints one DRIFT line per change and exits 3 when anything moved, so a caller
# can branch on the exit status instead of parsing the report.
compare_snapshot() {
  local recorded_head
  local recorded_worktree_digest
  local recorded_path
  local recorded_digest
  local current_digest
  local drift_count=0

  recorded_head="$(jq -r '.head' "$snapshot_path")"
  recorded_worktree_digest="$(jq -r '.worktree_digest' "$snapshot_path")"

  if [[ "$(git -C "$repository_root" rev-parse HEAD)" != "$recorded_head" ]]; then
    printf 'DRIFT head: was %s\n' "$recorded_head"
    drift_count=$((drift_count + 1))
  fi
  if [[ "$(digest_of_worktree_state)" != "$recorded_worktree_digest" ]]; then
    printf 'DRIFT worktree: staged, unstaged, or untracked files changed\n'
    drift_count=$((drift_count + 1))
  fi

  while IFS=$'\t' read -r recorded_path recorded_digest; do
    current_digest="$(digest_of_path "$recorded_path")"
    if [[ "$current_digest" != "$recorded_digest" ]]; then
      printf 'DRIFT path: %s\n' "$recorded_path"
      drift_count=$((drift_count + 1))
    fi
  done < <(jq -r '.source_paths[] | [.path, .digest] | @tsv' "$snapshot_path")

  if [[ "$drift_count" -eq 0 ]]; then
    printf 'no drift since %s\n' "$(jq -r '.captured_at' "$snapshot_path")"
    return 0
  fi
  printf '%s drifted; invalidate every claim resting on them\n' "$drift_count"
  return 3
}

[[ $# -ge 3 ]] || {
  usage >&2
  exit 2
}

mode="$1"
repository_root="$2"
[[ -d "$repository_root" ]] || fail "repository root is not a directory: $repository_root"

case "$mode" in
  capture)
    [[ $# -ge 4 ]] || fail "capture needs at least one source path"
    output_path="$3"
    shift 3
    source_paths=("$@")
    capture_snapshot
    ;;
  extend)
    [[ $# -ge 4 ]] || fail "extend needs at least one newly cited path"
    snapshot_path="$3"
    [[ -f "$snapshot_path" ]] || fail "snapshot is not a file: $snapshot_path"
    shift 3
    source_paths=("$@")
    extend_snapshot
    ;;
  compare)
    [[ $# -eq 3 ]] || fail "compare takes exactly a repository root and a snapshot"
    snapshot_path="$3"
    [[ -f "$snapshot_path" ]] || fail "snapshot is not a file: $snapshot_path"
    compare_snapshot
    ;;
  *)
    usage >&2
    exit 2
    ;;
esac
