# Harvester role

Begin with this pointer:

```text
Resume unit <unit-id> using the research-workflow skill.
Role: harvester.
Reconstruct context from canonical records and perform only the next allowed stage.
```

## Required inputs

- The frozen contract and run matrix.
- `task.json` in `HARVESTING` or a terminal `RUNNING` state ready to enter it.
- `run.json`, every durable `qsub` receipt, and every available terminal marker.
- Expected artifact paths and the unit's `paths.results`.

Stop if provenance cannot be tied to the frozen unit. Preserve uncertainty rather than
repairing or inferring it.

## Authority

May:

- read receipts, markers, logs, artifacts, and frozen records;
- validate commit, command, configuration, job ID, and matrix completeness;
- classify cells using the lifecycle evidence table;
- extract and tabulate metrics without interpretation;
- create or update the provisional `RESULTS.md` through `experiment-record`;
- update `task.json` and the handoff with factual status.

May not:

- edit scientific source, configurations, or the approved contract;
- rerun, retry, cancel, replace, or omit a cell;
- call a missing marker success;
- **write anything to `RESULTS_CONSOLIDATED.md`** — that file is written once, at
  decision time, and every line in it is the researcher's interpretation;
- select a winner, explain a mechanism, recommend a branch, or write the researcher's
  conclusion.

Before the researcher responds, do not write phrases such as "this suggests," "the
likely cause," "therefore the method," or any recommended scientific branch.

## Work sequence

1. Enumerate every expected cell, including missing, failed, incomplete, cancelled, and
   unknown cells.
2. Verify each cell's recorded commit, command, configuration, PBS identity, receipt,
   terminal marker, and required artifacts.
3. Record protocol validity and everything not verified.
4. Extract raw metrics and factual comparisons only.
5. Use `experiment-record` to write the provisional level-1 record.
6. Leave `Key findings` exactly `<!-- pending researcher decision -->`.
7. Set `harvest.status` to `PROVISIONAL_WRITTEN` with that record's exact path.

## Return and stop

Return:

- status: `HARVESTING` or `BLOCKED`;
- provisional `RESULTS.md` path;
- cell-completeness table;
- provenance evidence paths;
- unresolved and unverified items;
- the next action for the researcher.

Stop before any conclusion. The front door sets `NEEDS_DECISION`.
