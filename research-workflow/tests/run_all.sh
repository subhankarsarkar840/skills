#!/usr/bin/env bash
# Run the research-workflow regression suite.
#
# These are the behavioural counterpart to doctor. Doctor checks that a pinned
# file still has the bytes it had; these check that the file still does the right
# thing. Run them after editing anything under scripts/ -- refreshing a hash
# records that you changed something, it does not say the change was correct.
#
# Shell, jq and git only. Nothing here computes, trains, or submits: the PBS
# tests shim qstat/qselect rather than talking to a scheduler.
#
#   bash ~/skills/research-workflow/tests/run_all.sh

set -uo pipefail

TEST_DIRECTORY="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOG_DIRECTORY="${TMPDIR:-/tmp}/research-workflow-tests.$$"
mkdir -p "$LOG_DIRECTORY"

# Two suites execute run_with_terminal_marker.sh, and the wrapper refuses to
# run any command on a real login host — that refusal is a safety property, not
# a bug, so on a login node those suites are reported as skipped rather than
# failed. A red check that legitimate work cannot make green trains people to
# stop running the check. Run the full suite from a compute node after editing
# anything under scripts/.
current_hostname="$(hostname)"
on_login_node=0
case "${current_hostname,,}" in
  *login*) on_login_node=1 ;;
esac

suite_needs_compute_node() {
  [ "$1" = "test_terminal_marker.sh" ] || [ "$1" = "test_submit_run.sh" ]
}

failed_suite_count=0
skipped_suite_count=0

for test_name in \
  test_workflow_helpers.sh \
  test_doctor.sh \
  test_terminal_marker.sh \
  test_lane.sh \
  test_gpu_block.sh \
  test_submit_run.sh; do

  printf '%-32s ' "$test_name"
  if [ "$on_login_node" -eq 1 ] && suite_needs_compute_node "$test_name"; then
    echo "SKIPPED (executes the terminal-marker wrapper — run on a compute node)"
    skipped_suite_count=$((skipped_suite_count + 1))
    continue
  fi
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
  if [ "$skipped_suite_count" -eq 0 ]; then
    echo "all suites passed"
  else
    echo "all runnable suites passed; $skipped_suite_count skipped on this login node"
  fi
  rm -rf "$LOG_DIRECTORY"
else
  echo "failed suites: $failed_suite_count   logs in $LOG_DIRECTORY"
fi
exit "$failed_suite_count"
