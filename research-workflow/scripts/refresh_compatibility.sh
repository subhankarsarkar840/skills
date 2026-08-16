#!/usr/bin/env bash
# Re-derive the hashes in compatibility.json after a deliberate skill edit.
#
# Why this exists: build_compatibility.sh is a pre-install tool. It calls
# verify_patch_preimages(), which demands the live supporting skills still match
# their PRE-patch hashes, so it refuses to run once the payload patches are
# applied. Without this script a legitimate skill improvement leaves doctor red
# with no sanctioned way back, and a check that cannot be made green after
# intended work stops being run at all.
#
# What it does NOT do: it never edits a skill, never touches the profiles' own
# contents, and never decides that a change was correct. It only records the
# bytes that are on disk right now. Read the diff it prints before saying yes --
# that prompt is the whole safety mechanism, because a refresh that blesses an
# edit you did not make is exactly the failure the hashes exist to catch.
#
# Usage:
#   refresh_compatibility.sh            # show what changed, then ask
#   refresh_compatibility.sh --dry-run  # show what changed, change nothing
#   refresh_compatibility.sh --yes      # skip the prompt (scripts, CI)

set -euo pipefail

SKILLS_ROOT="/home/scai/phd/aiz228171/skills"
COMPATIBILITY="$SKILLS_ROOT/research-workflow/references/compatibility.json"
PAYLOAD_COMPATIBILITY="/home/scai/phd/aiz228171/scratch/ESDM/research-workflow/pre-iclr-manual-workflow/payload/skills/research-workflow/references/compatibility.json"

dry_run=0
assume_yes=0
for argument in "$@"; do
  case "$argument" in
    --dry-run) dry_run=1 ;;
    --yes) assume_yes=1 ;;
    --help) sed -n '2,22p' "$0"; exit 0 ;;
    *) echo "unknown option: $argument" >&2; exit 2 ;;
  esac
done

[ -f "$COMPATIBILITY" ] || { echo "no compatibility manifest at $COMPATIBILITY" >&2; exit 1; }

# Print "id<TAB>expected<TAB>actual" for every pinned entry whose file has moved.
collect_drift() {
  jq -r '
    (.supporting_skills[] | [.name, .skill_file, .sha256] | @tsv),
    (.managed_files[]     | [.id,   .path,       .sha256] | @tsv),
    (.profiles[]          | [.id,   .path,       .sha256] | @tsv)
  ' "$COMPATIBILITY" \
  | while IFS=$'\t' read -r entry_id relative_path expected_hash; do
      absolute_path="$SKILLS_ROOT/$relative_path"
      [ -f "$absolute_path" ] || { printf '%s\tMISSING\t%s\n' "$entry_id" "$absolute_path"; continue; }
      actual_hash="$(sha256sum "$absolute_path" | cut -d' ' -f1)"
      [ "$actual_hash" = "$expected_hash" ] || printf '%s\t%s\t%s\n' "$entry_id" "$expected_hash" "$actual_hash"
    done
}

drift="$(collect_drift)"

if [ -z "$drift" ]; then
  echo "compatibility.json already matches every pinned file; nothing to refresh."
  exit 0
fi

echo "These pinned files differ from the manifest:"
echo
printf '%s\n' "$drift" | while IFS=$'\t' read -r entry_id expected_hash actual_hash; do
  if [ "$expected_hash" = "MISSING" ]; then
    printf '  %-52s FILE MISSING (%s)\n' "$entry_id" "$actual_hash"
  else
    printf '  %-52s %s -> %s\n' "$entry_id" "${expected_hash:0:12}" "${actual_hash:0:12}"
  fi
done
echo

if printf '%s\n' "$drift" | grep -q $'\tMISSING\t'; then
  echo "refusing to refresh while a pinned file is missing -- restore it first." >&2
  exit 1
fi

if [ "$dry_run" = 1 ]; then
  echo "(dry run -- nothing written)"
  exit 0
fi

if [ "$assume_yes" = 0 ]; then
  printf 'Record these as the new expected hashes? [y/N] '
  read -r reply
  case "$reply" in [yY]|[yY][eE][sS]) ;; *) echo "aborted."; exit 1 ;; esac
fi

# Rewrite each drifted hash from the bytes on disk. jq cannot read files itself,
# so the hash is computed in the shell and passed in as a string.
temporary_file="$(mktemp)"
cp "$COMPATIBILITY" "$temporary_file"
printf '%s\n' "$drift" | while IFS=$'\t' read -r entry_id _ actual_hash; do
  inner="$(mktemp)"
  jq --arg id "$entry_id" --arg hash "$actual_hash" '
    (.supporting_skills[] | select(.name == $id) | .sha256) = $hash
    | (.managed_files[]   | select(.id   == $id) | .sha256) = $hash
    | (.profiles[]        | select(.id   == $id) | .sha256) = $hash
  ' "$temporary_file" > "$inner" && mv "$inner" "$temporary_file"
done

mv "$temporary_file" "$COMPATIBILITY"
echo "updated $COMPATIBILITY"

# The payload is the rollback source. Letting it drift from the installed copy
# is how the old in-repo skill mirror went stale, so keep the two identical.
if [ -f "$PAYLOAD_COMPATIBILITY" ]; then
  cp "$COMPATIBILITY" "$PAYLOAD_COMPATIBILITY"
  echo "synced   $PAYLOAD_COMPATIBILITY"
fi

echo
echo "Now run doctor to confirm:"
echo "  bash $SKILLS_ROOT/research-workflow/scripts/doctor.sh --mode global \\"
echo "    --skills-root $SKILLS_ROOT \\"
echo "    --compatibility $COMPATIBILITY"
