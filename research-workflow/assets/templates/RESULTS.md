# Results — __UNIT_ID__

- **Record status:** PROVISIONAL
- **Unit:** `__UNIT_ID__` · **Track:** `__TRACK_ID__` · **Thread:** `__THREAD_ID__`
- **Plan:** `__PLAN_PATH__`
- **Implementation commit:** `__IMPLEMENTATION_COMMIT__`

The harvest job, or the first session after the runs end, writes everything
between the two `facts` markers. It may rewrite that block, and it never touches
anything outside it. `experiment-record` owns the content contract of every
section below.

<!-- facts:start -->

**Harvested at:** __DD-MM-YYYY HH:MM:SS__ · **Harvest job:** `__JOB_ID_OR_SESSION__`

## Cells

| Cell | Job | Commit | Status | Best epoch | Test L2 (physical) | Test L2 (normalised) | Per-field relative L2 | Plots |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| __CELL_ID__ | __JOB_ID__ | `__COMMIT__` | __SUCCEEDED_FAILED_RUN_FAILED_UNKNOWN_NOT_REACHED_OR_FORMAT_NOT_RECOGNISED__ | __N__ | __VALUE__ | __VALUE__ | __FIELD=VALUE__ | __N__ files |

## Provenance

| Cell | `submission_provenance.txt` | Uncommitted changes at start | `terminal_status.txt` |
| --- | --- | --- | --- |
| __CELL_ID__ | __PRESENT_OR_MISSING__ | __NONE_OR_FILES__ | `training_exit=__N__` |

## Plots

| Cell | Plot files |
| --- | --- |
| __CELL_ID__ | __LINKS__ |

## Not verified

- __CELLS_NOT_REACHED_FORMAT_NOT_RECOGNISED_OR_MISSING_EVIDENCE__

<!-- facts:end -->

## Researcher ruling

<!-- pending researcher decision -->
