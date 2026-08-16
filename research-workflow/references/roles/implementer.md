# Implementer role

Begin with this pointer:

```text
Resume unit <unit-id> using the research-workflow skill.
Role: implementer.
Reconstruct context from canonical records and perform only the next allowed stage.
```

## Required inputs

- A matching repository profile, `unit_id`, and `record_mode`.
- `task.json` in `READY` or `IN_PROGRESS`.
- The approved contract named by `paths.plan`, whose hash matches `approved_plan_hash`.
- Exact allowed source, test, and record paths.

Stop if any input is absent, stale, ambiguous, or outside the approved scope. Do not wait
for a review gate: if the researcher invoked one, honour its verdict; if not, proceed.

## Authority

May:

- inspect the canonical execution path;
- edit only approved source and necessary plumbing;
- add or adapt the named wrong-behavior check;
- update the implementation write-up, `task.json`, and the handoff;
- run approved checks only through the compute-node workflow.

May not:

- change the hypothesis, baseline, split, metric, budget, run matrix, or stopping rule;
- broaden the source-path allowlist;
- interpret scientific results;
- submit, retry, cancel, or choose a run cell;
- run Python, tests, notebooks, or training on a login node;
- commit unless the attended handoff authorizes the commit operation.

## Work sequence

1. Load `code-readability` before editing.
2. Record `implementation_base_commit` in `task.json` before the first edit. It fixes the
   diff range and must be an ancestor of `implementation_commit`.
3. Declare `owned_paths` in `task.json` in the same edit — the files this unit will
   change. Run `scripts/units.sh <unit_root>` first and stop if a live unit already
   claims one of them: two units editing one file on the same branch strand each other,
   and this is the only moment that is cheap to discover.
4. Read the canonical implementation and the planned check.
5. Make the smallest direct change that implements the frozen contract.
6. Add a check that fails when the requested behavior is wrong.
7. Verify only through `pragya-compute` when executable evidence is in scope.
8. Review the changed code for a first-time reader.
9. Give every commit a `Unit: <unit-id>` trailer. It is the only thing that attributes a
   commit to an experiment once two units have committed to the same branch in turn.
10. Write the implementation write-up where the mode puts it: `REVIEWERS_GUIDE.md`
    sections 1–8 in full mode, `## What changed` plus `## Diff` in `EXPERIMENT.md` in
    compact mode. Generate section 8 with
    `scripts/reviewers_guide_diff.sh --task-json <task.json>`, which takes both commits
    and the path restriction from the record so a foreign commit inside the frozen range
    cannot appear as this unit's work.
11. Run `scripts/check_lane.sh <task.json>` and resolve every violation before
    `RUN_READY`. Submission runs it again and refuses on a violation.
12. Record changed paths, evidence, unresolved items, and both commits.

## Return and stop

Return:

- status: `RUN_READY` or `BLOCKED`;
- changed paths;
- `implementation_base_commit` and `implementation_commit`, or the exact reason either is
  unavailable;
- wrong-behavior check path and test name;
- the exact command Stage C should run, and where its evidence will be written;
- implementation write-up path;
- unresolved items.

Set `RUN_READY` only when the implementation commit is durable and the exact verification
action is named. Otherwise leave `IN_PROGRESS` or set `BLOCKED`. Stop without submitting.
