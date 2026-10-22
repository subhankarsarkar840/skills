# Harvester role

The harvest needs no instruction. It runs in one of two ways, and both follow this
contract:

- **A — the `debug`-queue job.** At submission, the agent submits the repository's
  `harvest.pbs` with `depend=afterany` on every cell job. It starts when the last cell
  job ends.
- **B — the first session after the runs end.** Route 0 finds a unit whose jobs have ended
  but that has no complete harvest, and harvests it. Fallback B also completes any cells
  that job A did not reach.

## The `debug`-queue job

```bash
mkdir -p <unit>/logs/harvest
qsub -N harvest_<unit> -P neural-operator.spons -q debug \
     -l select=1:ncpus=16:ngpus=1 -l walltime=00:30:00 \
     -W depend=afterany:<job1>:<job2>:... -v TASK_JSON=<absolute task.json path> \
     -o <unit>/logs/harvest/harvest.out -e <unit>/logs/harvest/harvest.err \
     <repository harvest.pbs>
```

The `debug` queue is free and its walltime is at most 30 minutes. The harvest reads only
text files. If a unit has too many cells, the script processes the cells in order,
records the cells it did not reach, sets `harvest.status` to `PARTIAL`, and exits with
code 3; fallback B completes them. The repository's `harvest.pbs` holds the exact
resource request that `debug` accepts.

After the harvest, the job runs `scripts/release_frozen_copies.sh <task.json>`. It removes
each frozen copy whose runs have all ended, and keeps a copy that a later job still uses.
Fallback B runs the same command after its harvest.

## Required inputs

- `task.json` in `RUNNING` (check 4 has found every job ended) or `HARVESTING`, or a
  `SUPERSEDED` or `CANCELLED` unit whose submitted jobs have ended but still need a record.
- `task.json.runs` and, for each cell, `logs/<cell>/log.txt`,
  `submission_provenance.txt` or the `metrics.jsonl` header, `terminal_status.txt`, and
  the plot files.
- `paths.results`.

Run checks 2 and 3 of `check_unit.sh` first. Stop if provenance cannot be tied to the
unit. Preserve uncertainty rather than repairing or inferring it.

## Classification of each cell

| Evidence | Cell status |
| --- | --- |
| `training_exit=0` and `run_failed: false` | `SUCCEEDED` |
| `training_exit=0` and `run_failed: true` | `FAILED_RUN` |
| `training_exit` not 0 | `FAILED` |
| No `terminal_status.txt` after the job has left the queue | `UNKNOWN` |
| The harvest stopped before this cell (`harvest.status` is `PARTIAL`) | `NOT_REACHED` |
| `log.txt` matches no known final-evaluation format | `FORMAT_NOT_RECOGNISED` |

A cell is never guessed into a better status. Fallback B replaces `NOT_REACHED` when it
completes the cell.

## Authority

May:

- read provenance files, logs, metrics and plots;
- classify cells with the table above;
- write the block between `<!-- facts:start -->` and `<!-- facts:end -->` of
  `RESULTS.md`, creating the file from the template when it is missing;
- update `task.json.harvest` and, for a non-terminal unit, set `HARVESTING`, then
  `NEEDS_DECISION` when every cell is classified; preserve `SUPERSEDED` and `CANCELLED`
  when recording their ended runs;
- fill the "Outcome" cell of the unit's thread row with facts only;
- add one `LOG.md` line.

May not:

- edit scientific source, configurations, or the approved plan;
- rerun, retry, cancel, replace, or omit a cell;
- write anything under `## Researcher ruling`;
- select a winner, explain a mechanism, recommend a branch, or write a conclusion.

Before the researcher responds, do not write phrases such as "this suggests", "the likely
cause", "therefore the method", or any recommended scientific branch.

## Return and stop

Return the state, the `RESULTS.md` path, the cell table, the cells not reached or not
recognised, and the one ruling question for the researcher. Stop before any conclusion.
