---
name: research-workflow
description: Reconstruct and route manual research work from durable repository records while preserving researcher ownership, PBS safety, provenance, and facts-only harvest. Use for requests to continue, resume, plan, implement, debug, test, run, submit, monitor, harvest, interpret, decide, summarize, report status, identify what happened or what is next, run doctor, or work on an active ESDM or pipe-project research track.
---

# Research Workflow

Use the repository as memory and one chat as a bounded worker. Never reconstruct a
research unit from chat memory when durable records exist.

## Start every request

1. Resolve the repository root without changing it.
2. Select exactly one matching profile:
   - [ESDM profile](references/profiles/esdm.json)
   - [pipe profile](references/profiles/pipe.json)
3. Stop if no profile matches, more than one profile matches, or a profile value the
   requested action requires is `null` or pending. `paper_critical_path` is optional;
   `null` there never blocks an action.
4. Read the repository `AGENTS.md` and applicable policy files.
5. Reconstruct only enough state to determine the next allowed action. Follow
   [routing.md](references/routing.md).
6. Lead with exactly this decision surface:

```text
Status: <one sentence>
Need from you: <none or one scientific decision>
Next: <one bounded action>
```

State the unit's `record_mode` in that first response. For a unit that does not exist yet,
state the mode you expect and mark it provisional — the mode is chosen from the finished
plan draft, by complexity and volume rather than by origin, and it freezes at approval.
Add at most five short bullets unless the researcher asks for more detail.

## Choose one immediate route

Treat [routing.md](references/routing.md) as the only immediate routing authority. Check
its ordered guards, announce the first exact match in one short line, load only that
route, and preserve its stop condition. A missing or contradictory record is a blocker,
never an implied pass. Reconstruct after the route returns before selecting another.

When the selected route names a portable role, load exactly one matching contract:
[implementer](references/roles/implementer.md) or
[harvester](references/roles/harvester.md). Load the supporting global skill named by the
route; do not copy its policy into this front door.

Read [lifecycle.md](references/lifecycle.md) before changing unit state. Read
[schemas.md](references/schemas.md) before creating or changing a workflow record.

## Preserve human boundaries

- Let the researcher choose priority, hypothesis, scope, approval, and scientific
  conclusion.
- Never select the next experiment, branch on observed metrics, or reinterpret a
  review verdict.
- **Never invoke `review-gate` on your own initiative and never wait for one.** Gates are
  the researcher's to request. A gate that never ran is not a blocker; a `BLOCKED` gate
  that did run pauses work until it is remedied or accepted.
- Never create a controller, event ledger, automatic retry, reconciliation loop, or
  automatic authoring-worker dispatch in this profile.
- Never invoke `deep-debug` unless the researcher explicitly names it.
- Never invoke `autonomous-campaign` before ICLR or without an explicit post-ICLR
  request that satisfies that skill's prerequisites.
- Use a manually opened fresh chat for implementer or harvester work. Do not embed a
  stale task summary in the handoff.
- Stop when the selected route reaches its stated boundary.

## Skills the researcher invokes by name

Hand these over and stop at their output. None of them changes task state, and none is a
submission gate: `scout`, `teach`, `grill`, `code-comprehension`, `plan-comprehension`,
`discuss`.

## Use durable records

Copy only the templates the current stage and record mode need:

- compact mode: [experiment](assets/templates/EXPERIMENT.md),
  [task state](assets/templates/task.json), [results](assets/templates/RESULTS.md)
- full mode: [ticket](assets/templates/TICKET.md), [plan](assets/templates/PLAN.md),
  [task state](assets/templates/task.json), [current handoff](assets/templates/notes.md),
  [reviewer's guide](assets/templates/REVIEWERS_GUIDE.md),
  [results](assets/templates/RESULTS.md), [decision](assets/templates/DECISION.md)
- when submitting: [launch manifest](assets/templates/launch_manifest.json) only.
  `submit_run.sh` creates and owns `run.json`; never pre-create it, because the
  helper's identity check requires a submission `HEAD` that is unknown until it runs.
  [The run record's shape](references/schemas.md) is documentation, not a template.
- per track, once: [consolidated results](assets/templates/RESULTS_CONSOLIDATED.md)
- as needed: [critical path](assets/templates/PAPER_CRITICAL_PATH.md),
  [gate index](assets/templates/GATE_REPORT.md), and
  [journal entry](assets/templates/JOURNAL_ENTRY.md)

Create optional records only when they contain information. Keep exactly one level-1
results record at `task.json.paths.results` and one level-2 index per track at
`paths.consolidated_results`; let `experiment-record` own the level-1 format.

For the proposed GM P1.3 pilot, adapt
[test_incumbent_configuration_parity.py](assets/checks/test_incumbent_configuration_parity.py)
inside the pilot's canonical test directory. Do not execute or treat the global template
as a repository test. Record its compute-node evidence with the implementation.

## Use the bounded scripts

- Run `scripts/doctor.sh` against the
  [compatibility manifest](references/compatibility.json) only for read-only discovery
  and schema checks. Never repair drift automatically.
- Run `scripts/submit_run.sh` only after `pragya-compute` confirms the launch manifest,
  clean execution tree, and allowed PBS path.
- The submission helper authenticates the profile through this installed skill's
  compatibility manifest, rechecks declared hashes, reads `task.json` as a submission
  authority, binds every output to the unit's experiment directory, snapshots the PBS
  script into the receipt directory, and submits that snapshot from the cell's working
  directory.
- Run `scripts/contract_digest.sh` to obtain `approved_plan_hash` at approval. Never
  compute that hash by hand: in compact mode only the bytes above `<!-- contract:end -->`
  are frozen, and a plain file hash would break every compact submission.
- Run `scripts/reviewers_guide_diff.sh --task-json <task.json>` to render the
  implementation diff. It reads the frozen `implementation_base_commit` →
  `implementation_commit` range *and* restricts the diff to the unit's `owned_paths`, so a
  foreign commit that landed inside the range cannot appear as this unit's work.
- Run `scripts/units.sh <unit_root>` to identify the active unit when more than one is
  live, and to see a path two live units both claim. Read-only.
- Run `scripts/check_lane.sh <task.json>` before `RUN_READY`. Submission runs it again and
  refuses on a violation.
- Run `scripts/update_consolidated_results.sh` for every edit to a track's
  `RESULTS_CONSOLIDATED.md`. Never edit that file by hand.
- Use the configured terminal-marker wrapper inside the PBS job, passing the exported
  submission `HEAD`, recorded working directory, and exact execution paths. A missing
  marker is `UNKNOWN`, never success.
- Never run Python, pytest, training, or another compute command on a Pragya login node.

The scripts provide mechanics only. They do not choose scientific work or advance a
unit without the required evidence.

## Style

Load `response-readability` before writing the first response of a session.
