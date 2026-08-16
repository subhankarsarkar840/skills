#!/usr/bin/env bash
set -euo pipefail

# Exercise the two helper scripts that do text and history surgery:
# update_consolidated_results.sh (marker-delimited block replacement) and
# reviewers_guide_diff.sh (frozen diff range).

readonly TEST_DIRECTORY="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly PACKAGE_ROOT="$(cd "$TEST_DIRECTORY/.." && pwd)"
readonly SCRIPTS_ROOT="$PACKAGE_ROOT/scripts"
readonly UPDATE_CONSOLIDATED="$SCRIPTS_ROOT/update_consolidated_results.sh"
readonly REVIEWERS_GUIDE_DIFF="$SCRIPTS_ROOT/reviewers_guide_diff.sh"

test_root="$(realpath -e "$(mktemp -d /tmp/research-workflow-helpers.XXXXXX)")"
trap 'rm -rf "$test_root"' EXIT

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

write_block_file() {
  local block_path="$1"
  local body="$2"

  printf '%s\n' "$body" > "$block_path"
}

# One phase section holding three adjacent unit blocks. Two blocks have no middle,
# so only three can catch a boundary that eats the following entry.
write_three_block_index() {
  local index_path="$1"

  cat > "$index_path" <<'INDEX'
# Fixture track — consolidated results

<!-- phase:phase1 -->
## Phase phase1

<!-- unit:unit-a:start -->
### 2026-08-01 · unit-a · SUPPORTED
Headline: original A
<!-- unit:unit-a:end -->

<!-- unit:unit-b:start -->
### 2026-08-02 · unit-b · REFUTED
Headline: original B
<!-- unit:unit-b:end -->

<!-- unit:unit-c:start -->
### 2026-08-03 · unit-c · INCONCLUSIVE
Headline: original C
<!-- unit:unit-c:end -->
INDEX
}

test_replacing_the_middle_block_leaves_its_neighbours_alone() {
  local case_root="$test_root/middle-block"
  local index_path="$case_root/RESULTS_CONSOLIDATED.md"
  local block_path="$case_root/block.md"
  local start_marker_count
  local end_marker_count

  mkdir -p "$case_root"
  write_three_block_index "$index_path"
  write_block_file "$block_path" '### 2026-08-16 · unit-b · SUPPORTED
Headline: rewritten B'

  "$UPDATE_CONSOLIDATED" "$index_path" phase1 unit-b "$block_path" >/dev/null

  grep -q 'Headline: original A' "$index_path" || fail 'the preceding block was damaged'
  grep -q 'Headline: original C' "$index_path" || fail 'the following block was eaten'
  grep -q 'Headline: rewritten B' "$index_path" || fail 'the middle block was not replaced'
  if grep -q 'Headline: original B' "$index_path"; then
    fail 'the old middle block survived'
  fi

  start_marker_count="$(grep -c '^<!-- unit:[a-z-]*:start -->$' "$index_path")"
  end_marker_count="$(grep -c '^<!-- unit:[a-z-]*:end -->$' "$index_path")"
  [[ "$start_marker_count" -eq 3 ]] || fail "expected three start markers, found $start_marker_count"
  [[ "$end_marker_count" -eq 3 ]] || fail "expected three end markers, found $end_marker_count"

  # Re-running must replace in place rather than append a second block.
  "$UPDATE_CONSOLIDATED" "$index_path" phase1 unit-b "$block_path" >/dev/null
  start_marker_count="$(grep -c '^<!-- unit:[a-z-]*:start -->$' "$index_path")"
  [[ "$start_marker_count" -eq 3 ]] || fail 'finalization is not idempotent'
}

test_unknown_phase_creates_a_new_section_at_the_end() {
  local case_root="$test_root/new-phase"
  local index_path="$case_root/RESULTS_CONSOLIDATED.md"
  local block_path="$case_root/block.md"
  local last_phase_line

  mkdir -p "$case_root"
  write_three_block_index "$index_path"
  write_block_file "$block_path" '### 2026-08-16 · unit-d · SUPPORTED
Headline: first unit of phase 2'

  "$UPDATE_CONSOLIDATED" "$index_path" phase2 unit-d "$block_path" >/dev/null

  grep -q '^<!-- phase:phase2 -->$' "$index_path" || fail 'the new phase marker is missing'
  grep -q '^## Phase phase2$' "$index_path" || fail 'the new phase heading is missing'
  grep -q 'Headline: first unit of phase 2' "$index_path" || fail 'the new block is missing'
  grep -q 'Headline: original C' "$index_path" || fail 'the existing phase was damaged'

  last_phase_line="$(grep -n '^<!-- phase:' "$index_path" | tail -1 | cut -d: -f1)"
  [[ "$(grep -n '^<!-- phase:phase2 -->$' "$index_path" | cut -d: -f1)" == "$last_phase_line" ]] ||
    fail 'the new phase section was not appended at the end'
}

test_a_duplicated_marker_stops_without_writing() {
  local case_root="$test_root/duplicate-marker"
  local index_path="$case_root/RESULTS_CONSOLIDATED.md"
  local block_path="$case_root/block.md"
  local hash_before
  local hash_after
  local update_status

  mkdir -p "$case_root"
  write_three_block_index "$index_path"
  printf '%s\n' '<!-- unit:unit-b:start -->' >> "$index_path"
  write_block_file "$block_path" '### rewritten'

  hash_before="$(sha256sum "$index_path" | awk '{print $1}')"
  set +e
  "$UPDATE_CONSOLIDATED" "$index_path" phase1 unit-b "$block_path" >/dev/null 2>&1
  update_status=$?
  set -e
  hash_after="$(sha256sum "$index_path" | awk '{print $1}')"

  [[ "$update_status" -ne 0 ]] || fail 'a duplicated marker was accepted'
  [[ "$hash_before" == "$hash_after" ]] || fail 'the file was modified despite the anomaly'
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

test_replacing_the_middle_block_leaves_its_neighbours_alone
test_unknown_phase_creates_a_new_section_at_the_end
test_a_duplicated_marker_stops_without_writing
test_diff_helper_requires_a_real_ancestor_base
printf 'PASS: consolidated-index surgery and frozen diff ranges\n'
