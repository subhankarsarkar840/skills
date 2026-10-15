# Best-arm ledger — __TRACK_DISPLAY_NAME__

This ledger names the arm that every new experiment of this track must improve
on. A new entry is added only when the researcher declares a new best arm. The
agent proposes the edit and makes it only after the researcher confirms it.
Earlier entries are kept and marked as superseded, never deleted.

## Current best arm: __ARM_NAME__ (declared __DD-MM-YYYY__)

__THE_RULING_IN_ONE_OR_TWO_SENTENCES__

| Trainer | Source cell | Unit | PBS job | Commit | Arguments file |
| --- | --- | --- | --- | --- | --- |
| `__TRAINER__` | `__CELL_ID__` | `__UNIT_ID__` | __JOB_ID__ | `__COMMIT__` | [__FILE__.json](__FILE__.json) |

### What the arm is

__THE_ARM_IN_COMPLETE_SENTENCES__

### Results of the source runs

All numbers come from the final evaluation recorded in each source `log.txt`.

| Cell | Best epoch | __METRIC_COLUMNS__ |
| --- | --- | --- |
| `__CELL_ID__` | __N__ | __VALUES__ |

## Superseded best arms

| Until | Arm | Source unit |
| --- | --- | --- |
| __DD-MM-YYYY__ | __ARM__ | `__UNIT_ID__` |
