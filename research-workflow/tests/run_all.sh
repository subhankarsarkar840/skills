#!/usr/bin/env bash
# Run the research-workflow regression suite.
#
# These are the behavioural counterpart to doctor. Doctor checks that a pinned
# file still has the bytes it had; these check that the file still does the right
# thing. Run them after editing anything under scripts/ -- refreshing a hash
# records that you changed something, it does not say the change was correct.
#
# Shell, jq and git only. Nothing here computes, trains, or submits: the tests
# that need qstat put a small stand-in on PATH instead of talking to a scheduler.
#
#   bash ~/skills/research-workflow/tests/run_all.sh

set -uo pipefail

TEST_DIRECTORY="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOG_DIRECTORY="${TMPDIR:-/tmp}/research-workflow-tests.$$"
mkdir -p "$LOG_DIRECTORY"

failed_suite_count=0

for test_name in \
  test_workflow_helpers.sh \
  test_doctor.sh \
  test_lane.sh \
  test_units_tree.sh \
  test_check_unit.sh \
  test_freeze_and_submit.sh; do

  printf '%-32s ' "$test_name"
  if bash "$TEST_DIRECTORY/$test_name" > "$LOG_DIRECTORY/$test_name.log" 2>&1; then
    echo PASS
  else
    echo "FAIL (exit $?)"
    failed_suite_count=$((failed_suite_count + 1))
    tail -5 "$LOG_DIRECTORY/$test_name.log" | sed 's/^/    /'
  fi
done

echo
if [ "$failed_suite_count" -eq 0 ]; then
  echo "all suites passed"
  rm -rf "$LOG_DIRECTORY"
else
  echo "failed suites: $failed_suite_count   logs in $LOG_DIRECTORY"
fi
exit "$failed_suite_count"
