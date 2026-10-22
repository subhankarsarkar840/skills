# Routing and reconstruction

Select one immediate route at a time. This workflow coordinates bounded records; it is not a
controller and does not dispatch an authoring agent.

Apply the scope rules in [skill-coordination.md](skill-coordination.md) first. Global
installation checks and standalone utilities need no active research unit. Teaching and
comprehension requests inspect the relevant records without automatic corrections or
harvest. If no unit exists, omit checks requiring its `task.json` and use Stage A only
when the user requested research planning.

## Select the repository profile

1. Resolve the current repository's physical root.
2. Compare it with each profile's exact `repository_root`.
3. Select one profile only.
4. Stop on an unknown or ambiguous root.
5. Stop only when a field **the requested action requires** is `null`.
   `paper_critical_path`, and each track's `research_map_path`, `thread_root` and
   `best_arm_ledger` are optional: `null` there blocks only the step that writes that
   file. Since 23-10-2026 every track of both profiles (ESDM and pipe) keeps its three
   ledgers in `<track>/track_info/`.

Treat a track's stable `track_id` as its record identifier. Treat `display_name` as
human-facing text and `source_paths` as literal filesystem paths. Never correct a
historical spelling by silently changing the literal path. Each track carries its
`unit_root`, `research_map_path`, `thread_root` and `best_arm_ledger`; those live in
`tracks[]` and nowhere else.

## Identify the active unit

1. If the researcher named a `unit_id`, that is the active unit.
2. Otherwise run `scripts/units.sh <unit_root> ...` for the profile's tracks. It prints
   one row per unit from the per-unit `task.json` records and writes nothing.
3. Exactly one live unit (not `DONE`, `SUPERSEDED` or `CANCELLED`): that is the active
   unit.
4. More than one: ask which, and name the choice back. Never pick the most recently
   updated one silently.

`units.sh` also reports a path claimed by two live units, and marks `STALE` a live unit
whose runs have ended while its state is still `RUNNING`. Announce both whenever they
appear.

## Reconstruct in order

Read in this order, and stop as soon as the next action is determined:

1. the repository `AGENTS.md` and applicable policy files;
2. the output of `scripts/check_unit.sh` on the active unit (route 0);
3. the unit's `task.json`;
4. sections 1–4 of `PLAN.md` (why, arms, approval, plan amendments);
5. exactly one stage record: `REVIEWERS_GUIDE.md` for implementation review,
   `task.json.runs` and the cell folders for waiting or harvest, `RESULTS.md` for the
   decision.

Read `LOG.md` only when the reason for an event is needed, and the thread file only when
the history of the problem is needed. Do not load every old record, all of `plan_docs/`,
or raw logs merely to get bearings.

## Route 0 — `check_unit.sh` and its corrections

For research-unit work, `check_unit.sh` runs at the start of the session (all checks on the named unit, and
check 4 on every live unit through `--live-sweep`), before every change of `state`, and
inside the harvest job (checks 2 and 3). A schema version 2 record prints only
`LEGACY <unit_id>`; such a unit is migrated before any other work on it.

| # | Finding | Level | Correction by the agent |
| --- | --- | --- | --- |
| 1 | The current digest of `PLAN.md` differs from `approved_plan_hash` | Blocks all work on the unit | If the newest plan amendment is dated after `approved_plan_hash_at` and carries a ruling, rehash and log it. Otherwise, report the edit to the researcher. |
| 2 | A run executed code (the code files of `owned_paths`, without the unit's `task.json` and `.md` records) that differs from its reference implementation — the `implementation_commit` of its `runs` entry, or else the unit's — or the run had uncommitted changes | Blocks harvest | If verification evidence exists at the run's commit, record that commit as the run's `implementation_commit`. Otherwise, report the mismatch. |
| 3 | `RESULTS.md` exists but `harvest.status` disagrees, or the harvested cells differ from `runs` | Blocks a new harvest | Complete the existing file, then update the status. |
| 4 | Every job in `runs` has left the queue or has a `terminal_status.txt`, but `state` is still `RUNNING` | Blocks other work on the unit | Start the harvest. |
| 5 | `REVIEWERS_GUIDE.md` is missing, names different commits from `task.json`, or has a linked range that has moved | Blocks leaving implementation; a moved range is a warning | Write or rewrite the guide. |
| 6 | The unit has no row in its thread file, the thread file names a unit that does not exist, or the graph block differs from a fresh `units.sh --tree` | Warning | Add the row, or regenerate the graph block. |

**Rule for corrections:** a correction backed by evidence is made without asking. A
correction without evidence is reported to the researcher and is never made
automatically. Every correction adds one `LOG.md` line.

## Reviews and harvest

`task.json.reviews` is the index of gates that were actually invoked. It starts empty and
stays empty when the researcher never asks for one; that is the common case and it blocks
nothing.

`INSUFFICIENT_CONTEXT` is preserved in the gate record, but the current `reviews[]`
schema does not accept that status. Record the missing evidence as the workflow
blocker instead of changing the verdict to `BLOCKED` or inserting an invalid entry.
The gate record remains the authority for the incomplete review.

| `resolution_status` | Meaning | Blocks work? |
| --- | --- | --- |
| `OPEN` | Findings exist and nothing has been done | Only when `status` is `BLOCKED` |
| `REMEDIED` | The record's named remedy is complete; `resolution_record_path` names the evidence | No |
| `ACCEPTED` | The researcher read it and chose to proceed; `resolved_at` records when | No |

`harvest.status` is `NOT_STARTED`, `PARTIAL`, `PROVISIONAL_WRITTEN` or `BLOCKED`, with
the exact record path. Check 3 treats a conflict between the status and the record as a
finding.

## Ordered route decision

Evaluate these rows in order and take the first exact match. Reconstruct again after the
route returns. Continue into another route only when the user's existing authorization
covers that stage and no researcher decision is missing.

| # | Guard | Route |
| --- | --- | --- |
| 0 | Always, first | Run `check_unit.sh` on the named unit, and check 4 on every live unit. Apply the corrections that have evidence, and report the others. |
| 1 | The researcher asks for installation health | `doctor`, read-only |
| 2 | The researcher asks for status, history or the next step | `status`, which includes `units.sh --tree` for the thread in question |
| 3 | The researcher requests diagnosis, teaching, active recall or comprehension, or explicitly names `discuss` | Use the matching skill's trigger and stop at its output |
| 4 | The researcher asks for a gate | `review-gate`; record the verdict unchanged |
| 5 | The researcher gives a plan-amendment ruling | Record the plan amendment, rehash, and log it. If the plan amendment needs new code, start a re-implementation. |
| 6 | A unit has ended runs and no harvest | Harvest (harvester role) |
| 7 | `BLOCKED` with an open blocking review, or `blocker` set | Follow only the named remedy |
| 8 | `BLOCKED`, with nothing still blocking | Restore the state from `blocked_from` |
| 9 | No unit exists, or a scout report is to become a child unit | Stage A. If there is a scout report, seed "Why this unit exists" from its "Seed for the child unit" paragraph, and set `source_scout`. |
| 10 | `DRAFT` | Draft the plan, and stop at approval |
| 11 | `READY` or `IN_PROGRESS` | Implement or re-implement, then write the guide, and stop at `RUN_READY` |
| 12 | `RUN_READY`, `verification` is `null` | Stage C |
| 13 | `RUN_READY`, `verification` passed | Stage D, together with the `debug`-queue `harvest.pbs` |
| 14 | `RUNNING` | Report the progress of the cells |
| 15 | `NEEDS_DECISION` | Ask the one ruling question |
| — | Terminal, or no row matches | `status` |

Rows 1–5 run at any state, but every route announces an open blocker before doing its
work. Rows 9 and below are gated by row 7.

Row 4 checks only that the gate's artifact exists. It never requires a gate, and no other
row ever waits for one.

Row 8 is the only way out of `BLOCKED`. `BLOCKED` matches no stage row, so without it a
remedied unit would fall through to `status` on every later turn.

Row 11 cannot set `RUN_READY` until check 5 passes, so the reviewer's guide is always
written. Rows 11 → 12 → 13 mean that **implementation goes to submission without a review
gate, but not without evidence**: the approved plan, the guide, the unit's own
compute-node check recorded in `task.json.verification`, and a null `blocker`.

For ordinary debugging, route by state: `scout` for diagnosis without production edits,
a re-implementation for an approved fix, and the unit's own executable check for
verification. `deep-debug` is disabled; report its absence if explicitly requested.

## Handoff

A fresh chat needs only this pointer:

```text
Resume unit <unit-id> using the research-workflow skill.
Role: <implementer | harvester>.
Reconstruct context from canonical records and perform only the next allowed stage.
```

Never include old chat transcripts in any handoff. `task.json.next_action` holds the one
next sentence; `LOG.md` holds the history.

## Mode boundaries

- `status` reconstructs; it does not advance state, but route 0 still applies its
  evidence-backed corrections.
- `doctor` reports drift; it does not install, link, repair, correct units, or harvest.
- `decide` (route 15) waits for the researcher's ruling before writing a conclusion.
- `scout`, `teach`, `grill`, `code-comprehension`, `plan-comprehension`, and `discuss` are
  separate skills selected by their request triggers. `discuss` requires its explicit
  name. None of them changes task state, and none
  is a submission gate.
- `deep-debug` and `autonomous-campaign` are disabled and are not available routes.
