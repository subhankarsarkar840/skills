# Implementer role

Begin with this pointer:

```text
Resume unit <unit-id> using the research-workflow skill.
Role: implementer.
Reconstruct context from canonical records and perform only the next allowed stage.
```

## Required inputs

- A matching repository profile and `unit_id`.
- `task.json` in `READY` or `IN_PROGRESS`.
- `PLAN.md` whose digest matches `approved_plan_hash` (check 1 of `check_unit.sh`).
- For a re-implementation, the current `reimpl/NN_<slug>.md`.
- Exact allowed source, test, and record paths.

Stop if any input is absent, stale, ambiguous, or outside the approved scope. Do not wait
for a review gate: if the researcher invoked one, honour its verdict; if not, proceed.

## Authority

May:

- inspect the canonical execution path;
- edit only approved source and necessary plumbing;
- add or adapt the named wrong-behaviour check;
- write `REVIEWERS_GUIDE.md`, `reimpl/` plans, `task.json` and `LOG.md`;
- run approved checks only through the compute-node workflow.

May not:

- change the hypothesis, baseline, split, metric, budget, run matrix, or stopping rule
  without a plan amendment ruled by the researcher;
- broaden the source-path allowlist;
- interpret scientific results;
- run Python, tests, notebooks, or training on a login node.

## Work sequence — first implementation

1. Load `code-readability` before editing.
2. Set `implementation_base_commit` in `task.json` before the first edit. It is set once
   and never overwritten.
3. Declare `owned_paths` in the same edit. Run `scripts/units.sh <unit_root>` first and
   stop if a live unit already claims one of them.
4. Make the smallest direct change that implements the approved plan; the first
   implementation follows `PLAN.md` directly and has no `reimpl/` file.
5. Add a check that fails when the requested behaviour is wrong.
6. Give every commit a `Unit: <unit-id>` trailer.
7. Set `implementation_commit`.
8. Write `REVIEWERS_GUIDE.md` from the template. Generate section 8 with
   `scripts/reviewers_guide_diff.sh --task-json <task.json> --links`. Every snippet in
   sections 1–2 carries a link to its full line range.
9. Run `scripts/check_lane.sh <task.json>` and resolve every violation.
10. Run `scripts/check_unit.sh <task.json>`. Set `RUN_READY` only when check 5 passes.
11. Add one `LOG.md` line and set `next_action`.

## Work sequence — re-implementation

1. Write `reimpl/NN_<slug>.md` with the status line `current`, add a `LOG.md` line that
   starts with "Re-implementation NN:", and set `IN_PROGRESS`.
2. Implement, add or adapt the check, and commit with the `Unit:` trailer.
3. Run the check on a compute node, then move `implementation_commit` forward together
   with the new `verification` record. Never change `implementation_base_commit`.
4. Rewrite `REVIEWERS_GUIDE.md` sections 1–7 for the whole change since
   `implementation_base_commit`, and regenerate section 8.
5. Set the plan file's status line to `done on DD-MM-YYYY (commit <sha>)`.
6. Run `check_lane.sh` and `check_unit.sh`, and set `RUN_READY` when check 5 passes.

## Before any submission

Run `mkdir -p <unit>/logs/<cell>` for every cell just before its `qsub`. PBS opens the
`#PBS -o` and `#PBS -e` paths outside the script, so a missing folder holds the job.

## Return and stop

Return the state (`RUN_READY` or `BLOCKED`), the changed paths, both commits, the check
path and test name, the exact Stage C command and its evidence path, the guide path, and
the unresolved items. Stop without submitting.
