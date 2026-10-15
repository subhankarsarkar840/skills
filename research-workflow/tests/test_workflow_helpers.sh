#!/usr/bin/env bash
set -euo pipefail

# Exercise reviewers_guide_diff.sh: the frozen diff range, and the --links
# option that writes a link to the new-file lines above every hunk.

readonly TEST_DIRECTORY="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly PACKAGE_ROOT="$(cd "$TEST_DIRECTORY/.." && pwd)"
readonly SCRIPTS_ROOT="$PACKAGE_ROOT/scripts"
readonly REVIEWERS_GUIDE_DIFF="$SCRIPTS_ROOT/reviewers_guide_diff.sh"

test_root="$(realpath -e "$(mktemp -d /tmp/research-workflow-helpers.XXXXXX)")"
trap 'rm -rf "$test_root"' EXIT

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

test_diff_helper_requires_a_real_ancestor_base() {
  local case_root="$test_root/diff-range"
  local repository="$case_root/repository"
  local base_commit
  local unrelated_commit
  local diff_status

  mkdir -p "$repository"
  git -C "$repository" init -q
  git -C "$repository" config user.name 'Workflow Test'
  git -C "$repository" config user.email 'workflow-test@example.invalid'
  printf '%s\n' 'first' > "$repository/source.txt"
  git -C "$repository" add source.txt
  git -C "$repository" commit -q -m 'first'
  base_commit="$(git -C "$repository" rev-parse HEAD)"

  printf '%s\n' 'second' > "$repository/source.txt"
  git -C "$repository" add source.txt
  git -C "$repository" commit -q -m 'second'

  ( cd "$repository" &&
    "$REVIEWERS_GUIDE_DIFF" "$base_commit" "$(git rev-parse HEAD)" > "$case_root/diff.md" ) ||
    fail 'the helper rejected a valid frozen range'
  grep -q '^## 8. Diff$' "$case_root/diff.md" || fail 'the diff section heading is missing'
  grep -q '^-first$' "$case_root/diff.md" || fail 'the diff body is missing'

  # A commit on an unrelated root is not an ancestor, so the range is not frozen.
  git -C "$repository" checkout -q --orphan unrelated
  printf '%s\n' 'unrelated' > "$repository/other.txt"
  git -C "$repository" add other.txt
  git -C "$repository" commit -q -m 'unrelated root'
  unrelated_commit="$(git -C "$repository" rev-parse HEAD)"

  set +e
  ( cd "$repository" && "$REVIEWERS_GUIDE_DIFF" "$unrelated_commit" "$base_commit" ) \
    > /dev/null 2>"$case_root/diff.err"
  diff_status=$?
  set -e
  [[ "$diff_status" -ne 0 ]] || fail 'a non-ancestor base was accepted'
  grep -q 'not an ancestor' "$case_root/diff.err" ||
    fail 'the non-ancestor rejection was not reported'
}

# A unit whose guide lives two folders below the repository root, so every link
# must climb two levels: units/unit-a/REVIEWERS_GUIDE.md -> ../../src/model.py.
make_linked_unit() {
  local repository="$1"
  local line_number

  mkdir -p "$repository/src" "$repository/units/unit-a"
  git -C "$repository" init -q
  git -C "$repository" config user.name 'Workflow Test'
  git -C "$repository" config user.email 'workflow-test@example.invalid'
  for line_number in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    printf 'line %s\n' "$line_number" >> "$repository/src/model.py"
  done
  printf 'keep\n' > "$repository/src/removed.py"
  git -C "$repository" add src
  git -C "$repository" commit -q -m 'base'
  linked_base_commit="$(git -C "$repository" rev-parse HEAD)"

  # Hunk 1 replaces line 3 with two lines; hunk 2 deletes lines 17 and 18.
  # With three lines of context, hunk 1 spans new lines 1-7 and hunk 2 new lines 15-19.
  sed -i 's/^line 3$/line 3a\nline 3b/; /^line 17$/d; /^line 18$/d' "$repository/src/model.py"
  git -C "$repository" rm -q src/removed.py
  git -C "$repository" add src
  git -C "$repository" commit -q -m 'change'
  linked_head_commit="$(git -C "$repository" rev-parse HEAD)"

  jq -n --arg base "$linked_base_commit" --arg head "$linked_head_commit" '{
    implementation_base_commit: $base,
    implementation_commit: $head,
    owned_paths: ["src/model.py", "src/removed.py"],
    paths: {reviewer_guide: "units/unit-a/REVIEWERS_GUIDE.md"}
  }' > "$repository/units/unit-a/task.json"
}

test_links_name_the_new_file_range_of_every_hunk() {
  local repository="$test_root/links/repository"
  local output_path="$test_root/links/diff.md"

  make_linked_unit "$repository"
  ( cd "$repository" &&
    "$REVIEWERS_GUIDE_DIFF" --task-json "$repository/units/unit-a/task.json" --links ) \
    > "$output_path" || fail 'the --links rendering failed'

  grep -q -F '[model.py:L1-L7](../../src/model.py#L1-L7)' "$output_path" ||
    fail 'the first hunk link is missing or has the wrong range'
  grep -q -F '[model.py:L15-L19](../../src/model.py#L15-L19)' "$output_path" ||
    fail 'the second hunk link, which carries three lines of context, is wrong'
  grep -q -F 'File deleted in this range.' "$output_path" ||
    fail 'a deleted file should be named instead of linked'
  [[ "$(grep -c '^```diff$' "$output_path")" -eq 3 ]] ||
    fail 'each hunk should have its own diff block'
  [[ "$(grep -c '^```diff$' "$output_path")" -eq "$(grep -c '^```$' "$output_path")" ]] ||
    fail 'every diff block must be closed'
}

test_without_links_the_diff_stays_one_block() {
  local repository="$test_root/no-links/repository"
  local output_path="$test_root/no-links/diff.md"

  make_linked_unit "$repository"
  ( cd "$repository" &&
    "$REVIEWERS_GUIDE_DIFF" --task-json "$repository/units/unit-a/task.json" ) \
    > "$output_path" || fail 'the plain rendering failed'
  [[ "$(grep -c '^```diff$' "$output_path")" -eq 1 ]] ||
    fail 'without --links the diff must stay one block'
  if grep -q '#L' "$output_path"; then
    fail 'without --links no link may be written'
  fi
}

test_diff_helper_requires_a_real_ancestor_base
test_links_name_the_new_file_range_of_every_hunk
test_without_links_the_diff_stays_one_block
printf 'PASS: frozen diff ranges and hunk links\n'
