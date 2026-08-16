# Routing and reconstruction

Select one route per turn. This workflow coordinates bounded records and handoffs; it is
not a controller and does not dispatch an authoring agent.

## Select the repository profile

1. Resolve the current repository's physical root.
2. Compare it with each profile's exact `repository_root`.
3. Select one profile only.
4. Stop on an unknown or ambiguous root.
5. Stop only when a field **the requested action requires** is `null`, or when
   `submission_approval` is still pending. `paper_critical_path` is optional: `null` there
   never blocks any action.

`paper_critical_path: null` is a settled configuration, not a missing value — it declares
that the repository has no paper deadline record. The pipe profile is configured that way
on purpose, and both `doctor.sh` and the submission helper accept it explicitly. Contrast
`submission_approval`, which is `pending_first_manual_pilot` on both profiles today and
does stop submission.

Treat a track's stable `track_id` as its record identifier. Treat `display_name` as
human-facing text and `source_paths` as literal filesystem paths. Never correct a
historical spelling by silently changing the literal path. Each track also carries its
`unit_root` and its `consolidated_results_path`; those two live in `tracks[]` and nowhere
else.

## Identify the active unit before reconstructing

With one live unit this is obvious. With several it is not, and guessing wrong reconstructs
the wrong experiment, so derive it rather than assuming:

1. If the researcher named a `unit_id`, that is the active unit. Stop here.
2. Otherwise run `scripts/units.sh <unit_root>` for the profile's tracks. It prints one
   row per unit from the per-unit `task.json` records — no second source of truth, and it
   writes nothing.
3. Exactly one non-terminal unit: that is the active unit.
4. More than one: ask which, and name the choice back. Never pick the most recently
   updated one silently.

`units.sh` also reports a path claimed by two live units, which is the collision that
would otherwise surface at `qsub` as an anonymous byte mismatch. Announce it when it
appears, whatever route was selected.

## Reconstruct in order

Read in this order and stop as soon as the next action is determined. The order depends on
`record_mode`:

**Full mode**

1. repository `AGENTS.md` and applicable policy files;
2. the configured `PAPER_CRITICAL_PATH.md`, or skip this step when the profile's
   `paper_critical_path` is `null`;
3. active unit `task.json`;
4. `TICKET.md`;
5. the first screen of `PLAN.md`;
6. current `notes.md`.

**Compact mode**

1. repository `AGENTS.md` and applicable policy files;
2. active unit `task.json`;
3. `EXPERIMENT.md` in full — it is one page, and it is the ticket, plan, and handoff.

Then read exactly one stage-specific record:

- `REVIEWERS_GUIDE.md` (full) or `EXPERIMENT.md` `## What changed` (compact) for
  implementation review;
- `launch_manifest.json` and `run.json` for submission;
- `run.json` for waiting or harvest;
- `RESULTS.md` for decision;

and only then code, appendices, logs, or older records linked by those files.

Do not load every old note, all of `plan_docs/`, the full journal, the consolidated
results index, or raw logs merely to get bearings.

## Reviews and harvest

`task.json.reviews` is the compact index of gates that were actually invoked. It starts
empty and stays empty when the researcher never asks for one — that is the common case and
it blocks nothing.

Each entry records the gate, its unchanged verdict `status`, the canonical record path,
when it was invoked, and its `resolution_status`:

| `resolution_status` | Meaning | Blocks submission? |
| --- | --- | --- |
| `OPEN` | Findings exist and nothing has been done | Only when `status` is `BLOCKED` |
| `REMEDIED` | The record's named remedy is complete; `resolution_record_path` names the evidence | No |
| `ACCEPTED` | The researcher read it and chose to proceed; `resolved_at` records when | No |

A `PASS` entry may stay `OPEN` forever — there is nothing to resolve. Only `BLOCKED` plus
`OPEN` pauses work, and only because the researcher asked for that gate in the first place.
Any non-`OPEN` resolution must carry both `resolved_at` and `resolution_record_path`.

`harvest` records `NOT_STARTED`, `PROVISIONAL_WRITTEN`, or `BLOCKED` and the exact record
path. Treat a missing record, a stale status, or a conflict between the index and its
linked record as a blocker; report it and never infer a pass. Only the front door updates
the index, after reading the downstream record.

## Ordered route decision

Evaluate these rows in order and take the first exact match. Reconstruct again after
the route returns; never continue into a second row in the same turn.

| # | Guard | Route |
| --- | --- | --- |
| 1 | Researcher asks for installation health | `doctor`, read-only |
| 2 | Researcher asks for status / history / next | `status` |
| 3 | Researcher names `/scout /teach /grill /code-comprehension /plan-comprehension /discuss` | Hand to that skill; stop at its output |
| 4 | Researcher explicitly asks for a gate | `review-gate` at the named gate, if its artifact exists (G1: frozen contract; G2: implemented diff; G3: provisional record). Record the verdict unchanged; stop |
| 5 | An invoked review is `BLOCKED` with `resolution_status: OPEN`, or `task.json.blocker` is set | Follow only that record's named remedy; stop if it changes science |
| 6 | `BLOCKED`, no unresolved blocked review, and `blocker` is null | Restore `state` from `blocked_from`, clear `blocked_from`; stop |
| 7 | No unit exists, or scope/claim unresolved | Stage A attended; stop at one decision |
| 8 | `DRAFT`, contract unapproved | Stage A; draft the plan, propose `record_mode` from its volume, materialize the records, freeze the contract and store its `contract_digest.sh` output; stop at approval |
| 9 | `DRAFT`, contract approved | Set `READY`; stop |
| 10 | `READY` or `IN_PROGRESS` | `code-readability` plus implementer; record `implementation_base_commit`; stop at `RUN_READY` |
| 11 | `RUN_READY`, `verification` is null | Stage C through `pragya-compute`; run the wrong-behavior check; record the evidence; stop |
| 12 | `RUN_READY`, `verification` is `PASS` | Stage D through `pragya-compute`; stop at job ID plus resume command |
| 13 | `RUNNING` | Stage E marker inspection; never infer success from queue disappearance |
| 14 | `HARVESTING`, harvest not written | Harvester plus `experiment-record`; facts only; stop |
| 15 | `HARVESTING`, harvest written | Set `NEEDS_DECISION`; replace the handoff; stop |
| 16 | `NEEDS_DECISION` | `decide`; the researcher interprets first, then finalize both result levels |
| — | Terminal, superseded, cancelled, or unmatched | `status`; report the blocker or the absence of an allowed transition |

Rows 1–4 run at any state — being blocked is exactly when the researcher wants `/scout` or
a gate — but every route announces an open blocker before doing its work. Rows 7 and below
are gated by row 5.

Row 4 checks only that the gate's artifact exists. It never requires a gate, and no other
row ever waits for one.

Row 6 is the only way out of `BLOCKED`. `BLOCKED` matches no stage row, so without it a
remedied unit would fall through to `status` on every later turn while submission kept
demanding `RUN_READY`.

Note what 10 → 11 → 12 means: **implementation goes to submission without a review gate,
but not without evidence.** Between code and `qsub` stand the frozen contract, the unit's
own compute-node check recorded in `task.json.verification`, a null `blocker`, and the
helper's clean-tree and hash validation. Row 11 is not a gate — nobody reviews it — but it
is mandatory, because `RUN_READY` is a state and not proof that the check ever ran.

For ordinary debugging, route by state: `scout` for diagnosis without production edits,
Stage B for an approved fix, and the unit's own executable check for verification. Invoke
`deep-debug` only when the researcher explicitly names it.

## Handoff contract

Pass only:

- `unit_id`, `record_mode`, and repository profile path;
- current unit state and the one allowed next transition;
- exact contract input paths and hashes;
- allowed paths and actions;
- route stop condition;
- required returned status, evidence path, and unresolved items.

Use this fresh-chat pointer rather than a context dump:

```text
Resume unit <unit-id> using the research-workflow skill.
Role: <implementer | harvester>.
Reconstruct context from canonical records and perform only the next allowed stage.
```

Never include old chat transcripts in any handoff.

## Mode boundaries

- `status` reconstructs; it does not advance state.
- `doctor` reports drift; it does not install, link, or repair.
- `decide` waits for the researcher's interpretation before writing a conclusion.
- `scout`, `teach`, `grill`, `code-comprehension`, `plan-comprehension`, and `discuss` are
  separate skills the researcher invokes by name. None of them changes task state, and none
  is a submission gate. `discuss` is commonly used mid-`DRAFT`, between plan revisions; it
  returns the researcher's ruling and Stage A continues from there.
- `deep-debug` remains explicit-only.
- `autonomous-campaign` remains post-ICLR and explicit-only.

Do not split these modes into additional skills or create parallel lifecycle policy.
