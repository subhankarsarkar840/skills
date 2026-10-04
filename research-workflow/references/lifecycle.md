# Manual lifecycle

Use one state for the scientific unit. Keep run-cell detail in `run.json` and omit it
from the normal status view unless it requires action.

## States

```text
DRAFT → READY → IN_PROGRESS → RUN_READY → RUNNING
      → HARVESTING → NEEDS_DECISION → DONE
```

Use `BLOCKED`, `SUPERSEDED`, or `CANCELLED` only when their literal meaning applies.
Never use `DONE` to mean positive; a valid negative, inconclusive, or invalid outcome
can be `DONE` after the researcher decides and the record is finalized.

## Review gates are the researcher's to invoke

> Review gates are invoked by the researcher only. Never invoke `review-gate` on your own
> initiative and never wait for one. If a gate ran, honour its verdict and remedy. If it
> did not run, proceed — a gate that was never requested is not a blocker. A `BLOCKED`
> verdict pauses only until its `resolution_status` becomes `REMEDIED` (the named remedy is
> complete, with evidence) or `ACCEPTED` (the researcher read it and chose to proceed).

`task.json.reviews` is an array that starts empty and gains one entry each time a gate is
actually invoked. An empty array means no gate ever ran, unambiguously. A gate's `status`
is its verdict and is never edited afterwards; `resolution_status` records what happened
next and is the field the submission helper reads.

## Two record modes

`record_mode` is `full` or `compact`. **The task's complexity and volume decide it, never
its origin.** A small unit derived from a master plan is compact; a substantial unit that
came from a single prompt is full. `origin` is provenance and never selects the mode.

Choose **full** when any of these hold, and **compact** otherwise:

- the change introduces a new physics term, loss, model component, or solver path, rather
  than exposing, varying, or plotting something that already exists;
- the diff will outgrow one reviewable page, so the unit needs a `REVIEWERS_GUIDE.md`
  rather than an `EXPERIMENT.md` `## Diff` section;
- the run matrix spans more than one arm or track, or the budget is large enough that the
  researcher would plausibly want G2 before `qsub`;
- the unit is meant to establish a claim the researcher would cite on its own — a paper
  row, a track verdict — rather than produce evidence feeding a parent unit's claim.

That last trigger is deliberately not phrased as "gets its own row in
`RESULTS_CONSOLIDATED.md`". Every unit gets a `<!-- unit:<id>:start -->` block there at
decision time, so that phrasing would be true of everything and would make every unit
full. The question is whether the *claim* stands alone, not whether the record does.

The agent proposes the mode and the researcher may override it at any point before
approval. Ask when the draft sits on the boundary; do not ask when it clearly does not.
State the mode in the first response of a session, marked provisional until the plan is
drafted, because the mode is chosen from the finished draft (Stage A).

| | `full` | `compact` |
| --- | --- | --- |
| Records | `TICKET.md`, `PLAN.md`, `task.json`, `notes.md`, `REVIEWERS_GUIDE.md`, `RESULTS.md`, `DECISION.md` | `EXPERIMENT.md`, `task.json`, `RESULTS.md` |
| Contract | `PLAN.md` | `EXPERIMENT.md` |
| Diff lives in | `REVIEWERS_GUIDE.md` §8 | `EXPERIMENT.md` `## Diff` |
| Handoff | `notes.md`, replaced each time | `task.json.next_action` + `blocker` |
| Decision | `DECISION.md` | `EXPERIMENT.md` `## Outcome` |
| Generated when submitting | `launch_manifest.json`, `run.json` | same |

`paths.plan` names the contract in **both** modes — `PLAN.md` in full, `EXPERIMENT.md` in
compact. Full mode does not mean "`PLAN.md` is authoritative"; it means there is also a
ticket, a handoff file, and a decision record.

**What `approved_plan_hash` covers.** Always the output of
`scripts/contract_digest.sh <contract>`, never a hash computed by hand. Full mode's
`PLAN.md` has no `<!-- contract:end -->` marker, so the whole file is frozen. Compact
mode's `EXPERIMENT.md` **must** carry that marker, because everything below it —
`## What changed`, `## Diff`, `## Handoff`, `## Outcome` — is written after approval by
design. Freeze the bytes above the marker at approval and never edit them again.

**The mode freezes with the contract.** It is chosen while the unit is `DRAFT` and is
never changed after approval, in either direction.

Changing it later cannot work. A `compact` contract carries the `<!-- contract:end -->`
marker, and `validate_contract_marker_matches_record_mode` in the submission helper fails
any `full`-mode contract that carries one. So a unit switched to `full` after approval —
keeping `paths.plan` and its hash, as the only cheap way to switch — can never submit, and
the failure surfaces at `qsub` rather than at the switch. Rewriting the contract into
`PLAN.md` and stripping the marker instead invalidates `approved_plan_hash`, which means
re-approval, which is just Stage A again.

A unit that turns out to need more than its mode provides has two supported moves and no
third: a running compact unit gains a `## Handoff` section in `EXPERIMENT.md`, never an
edit to the frozen sections, or the researcher opens a child unit.

## Two levels of results

**Level 1 — `<unit>/RESULTS.md`.** The detailed authority for one unit. Written
provisional at harvest, finalized at decision. `experiment-record` owns its format.

**Level 2 — `RESULTS_CONSOLIDATED.md`, one per track.** A phase-sectioned index, written
**once per unit, at decision time only**. Never write it during harvest: every line in it
is the researcher's interpretation, and harvest is facts-only. In-flight units are visible
through the `status` route, which is what that route is for.

`scripts/update_consolidated_results.sh` performs the level-2 edit. Never edit that file
by hand.

## Stage A — create and approve

Start when the record and result paths are known, and — when the profile configures a
`paper_critical_path` — when the unit serves a row in it.

Draft the plan first, choose the mode from the finished draft, then materialize the
records. Steps 1–3 gather the science, which both modes need; the mode decides which
template that science is written into and how much more the template demands.

1. Preserve the source prompt or master-plan pointer as `origin`.
2. Obtain the researcher's claim, mechanism or explicit exploratory status,
   directional or numerical prediction, and falsifier.
3. Freeze the baseline, split, metric, checks, run matrix, budget, stopping rule,
   latest useful completion, and cut rule.
4. Propose `record_mode` from the drafted plan's volume against the criteria above.
   Ask the researcher only when the draft is genuinely borderline.
5. Materialize into the mode's own templates (below), plus `task.json`.
6. Obtain explicit approval, freeze the complete contract, and store
   `scripts/contract_digest.sh <contract>`'s output in `task.json.approved_plan_hash`.

### Drafting and materialization

Draft into a real file, never into chat alone — a lost chat must not cost a plan. Draft
steps 1–3 into `DRAFT.md` in the unit directory. It is a mode-neutral scratch record, is
never named by `task.json.paths`, is never hashed, and is deleted at step 5 once its
content has been transferred.

Materialization is a **transfer into the mode's template, never a rename**. The two
templates are structurally different, so copying one into the other's filename produces an
invalid contract:

- **compact** → `EXPERIMENT.md`, which must carry `<!-- contract:end -->`.
- **full** → `PLAN.md`, which must **not** carry that marker, plus `TICKET.md`,
  `notes.md`, and the satellites the mode requires.

`PLAN.md` requires fields `EXPERIMENT.md` has no slot for. Complete every one of them
before approval; a full contract missing them is not approvable:

| `PLAN.md` field | Where it comes from |
| --- | --- |
| Source authority | `origin` (step 1) |
| Mechanism or explicit exploratory status | step 2 — compact records only the question |
| Known confounds | obtain at materialization |
| Checks before submission (command + evidence) | step 3's checks, with the exact compute-node command |
| Preregistered branches | obtain at materialization; compact has only a decision rule |
| Budget and deadline rule: resources, latest useful completion, stopping rule, cut rule | step 3 |
| Implementation scope: execution path, allowed paths, exclusions | obtain at materialization |
| Approval block | step 6 |

Never carry `**Record mode:** compact` or `EXPERIMENT.md`'s "there is no separate plan"
preamble into a `PLAN.md`. Those lines are compact-mode statements about the file they
appear in, and they are false in a full unit.

Materialization is legal only in `DRAFT`, where nothing is hashed yet. It is not the
post-approval switch the "Two record modes" section forbids.

Set `READY` after approval alone. Stop for the researcher whenever science, scope,
baseline, split, metric, or claim remains ambiguous.

If the researcher asks for G1, route it through `review-gate` against the frozen contract,
append the verdict to `reviews[]` unchanged, and stop. Do not offer it.

## Stage B — implement

Use a fresh chat with the implementer role and load `code-readability` before editing.
Change only the approved mechanism and required plumbing. Add or adapt a check that
fails on the wrong behavior.

Record `implementation_base_commit` in `task.json` when the work starts. It must be an
ancestor of `implementation_commit`, and it is what fixes "this experiment's diff" to a
frozen range instead of whatever else landed on the branch.

Declare `owned_paths` in the same edit — the files this unit will change — and run
`scripts/units.sh <unit_root>` first to confirm no live unit already claims one of them.
A frozen range alone cannot survive two units committing to one branch in turn: a foreign
commit inside the range joins this unit's diff, and a foreign edit to a frozen execution
path strands this unit at `qsub` days later, naming no culprit. The lane is what makes
those two visible, and Stage B start is the only cheap moment to find the collision.

Give every commit a `Unit: <unit-id>` trailer. Nothing else in the workflow reads a commit
message; this trailer is what lets `check_lane.sh` name the unit responsible for an
intrusion rather than only reporting that a file changed.

Write the implementer's output where the mode puts it: `REVIEWERS_GUIDE.md` sections 1–8
in full mode, the `## What changed` and `## Diff` sections of `EXPERIMENT.md` in compact
mode. Generate the diff with `scripts/reviewers_guide_diff.sh --task-json <task.json>`,
which reads both commits and the lane from the record, so the rendered diff cannot contain
a foreign commit that landed inside the frozen range.

Run `scripts/check_lane.sh <task.json>` before `RUN_READY` and resolve every violation.

Set `IN_PROGRESS` while implementation is incomplete. Set `RUN_READY` when the approved
scope is complete, changed paths and both commits are recorded, and the handoff names the
exact next action. A later record-only commit may store that implementation SHA.

Right after setting `IN_PROGRESS`, and again right after leaving it, run
`~/skills/pragya-compute/scripts/diag_standby_watch.sh`. It holds a 2-GPU standby job
for verifying the implementation only while some unit is `IN_PROGRESS`, and releases it
otherwise. Rules for using it: skill `pragya-compute`, "Standby allocation for
implementation".

`verification` is still `null` at that moment, and that is correct: Stage C runs **after**
this transition, and routing row 11 is what reaches it. Do not submit from this stage —
submission requires the passing evidence Stage C records, which is a different bar from
the state itself.

## Stage C — verify

Run the unit's wrong-behavior check through `pragya-compute` on a PBS compute node, after
both the hostname and `PBS_JOBID` preflight. **This is not a gate** — it is the unit's own
executable check, and it happens whether or not any review was invoked.

Record the result in `task.json.verification`: `status`, `command`, `hostname`,
`pbs_job_id`, and a repository-relative `evidence_path`. Leave it `null` while the check
has not run or did not pass. The submission helper requires a complete `PASS` record,
because `RUN_READY` is a state and not evidence — a unit reaches it with the check
un-run just as easily as with it passing.

If the researcher asks for G2, route it through `review-gate` against the implemented
diff, append the verdict to `reviews[]` unchanged, and stop at that verdict. Keep the unit
`RUN_READY` after a pass.

## Leaving and re-entering `BLOCKED`

Set `BLOCKED` only for an unresolved blocking finding or a real blocker. When you do, set
`blocked_from` to the state the unit is leaving and write `blocker` in one line.

To recover: complete the named remedy, set the blocking review's `resolution_status` to
`REMEDIED` or `ACCEPTED`, clear `blocker`, restore `state` from `blocked_from`, and set
`blocked_from` back to `null`. Do this as one bookkeeping step and stop.

Without that transition a remedied unit is stranded: `BLOCKED` matches no stage row in
`routing.md`, so every later turn would fall through to `status` while submission kept
demanding `RUN_READY`.

## Stage D — submit safely

Accept only a launch manifest whose contract hash, implementation commit, paths, commands,
resources, artifacts, and terminal markers are explicit. Route PBS policy to
`pragya-compute`. The submission helper may register cells, capture receipts, call `qsub`,
and record exact output; it may not choose or modify a cell.

The manifest names `experiment_directory` and `task_json_path`. The helper requires the
experiment directory to be the contract's own folder, named for the unit, directly under
the track's configured `unit_root`, and requires every output to resolve inside it — the
artifact and terminal marker inside `<experiment_directory>/logs/`. It also reads
`task.json` as a submission authority: the unit must be `RUN_READY`, `blocker` must be
`null`, `verification` must be a complete `PASS` record, and no invoked review may still
be `BLOCKED` with `resolution_status: OPEN`. An empty `reviews[]` passes; that is the
common case.

It also requires a non-empty `owned_paths` and runs `check_lane.sh` as a blocking check.
A violated lane means the frozen review diff and the code about to run disagree about
whose work this is, and that disagreement is exactly what a reviewer cannot see. The lane
report runs after the per-path byte check, so a plain mismatch is still reported as
itself and the lane report is reserved for naming the other unit that caused one.

**There is no hand-written PBS script.** The helper generates the whole file from the
manifest cell: the `#PBS` directives from `resources`, the setup from `environment` and
`modules` as quoted data, and then an `exec` of the terminal-marker wrapper carrying this
cell's exact marker, commit, submission head, unit and cell IDs, working directory,
execution paths, and command argv. Everything ahead of that `exec` is generator-emitted —
the quoted setup data and, for a cell requesting 1–7 GPUs, a fixed device-selection block
for the sub-node hazard — so nothing unrecorded can precede the command and no leftover
`exit` can prevent it. `generated_pbs_script.sha256` pins the exact bytes submitted.

Setup is deliberately limited to environment variables and module names. Naming a file to
source would put unrestricted shell back in front of the recorded command. Name the
interpreter absolutely instead — `/home/scai/phd/aiz228171/GraphWNO/bin/python` — which is
what this repository's own PBS scripts already do.

Resource limits come from the queue itself: the helper reads `resources_min.ngpus` and
`resources_max.walltime` from `qstat -Qf`, and refuses to submit when that policy cannot
be read rather than skipping the ceilings. The 8-GPU maximum is a node property rather
than queue policy, so it is the one limit held as a constant in the helper.

The installed compatibility manifest must authenticate the exact approved repository
profile, whose `submission_approval` must be `approved`. Before `qsub`, the helper
rechecks tracked authority records, frozen execution paths, source hashes, current
submission `HEAD`, and the cell working directory. It does **not** require the rest of
the working tree to be clean — unrelated edits elsewhere are not a submission blocker. It writes the generated script under
the receipt directory with a no-clobber link and submits it with the submission `HEAD`
exported to the compute job. The terminal wrapper requires the same `HEAD` and working
directory before it executes command argv.

**A unit stays `RUN_READY` while its frozen matrix is being submitted.** `submit_run.sh`
takes one cell per invocation, so a five-cell matrix calls it five times. Set `RUNNING`
once, after every intended cell has a durable submission outcome — a validated job ID or a
recorded `SUBMISSION_FAILED`. Never flip the state between cells. A failed `qsub` remains
`SUBMISSION_FAILED` with a null job ID. Stop after printing the exact resume command.

## Stage E — wait and resume

Use the profile's queue-health command. Never infer success because a job disappeared
from `qstat`.

Classify each terminal cell conservatively:

| Evidence | Cell status |
| --- | --- |
| Trustworthy exit-zero marker and every required artifact | `SUCCEEDED` |
| Trustworthy nonzero marker | `FAILED` |
| Exit-zero marker with a required artifact missing | `INCOMPLETE` |
| Queue disappearance without a trustworthy marker | `UNKNOWN` |
| Explicit scheduler or researcher cancellation | `CANCELLED` |

Set `HARVESTING` only when the frozen matrix is terminal or the researcher explicitly
cuts remaining cells. Preserve failed, incomplete, unknown, and cancelled cells.

## Stage F — harvest facts

Use a fresh chat with the harvester role. Validate commit, command, configuration, PBS
job ID, receipt, marker, artifacts, and expected matrix cells. Route durable record
creation through `experiment-record`.

Write a provisional `RESULTS.md` containing facts and exactly this `Key findings` marker:

```text
<!-- pending researcher decision -->
```

Set `harvest.status` to `PROVISIONAL_WRITTEN` and record that file's exact path. Write
nothing to the consolidated index at this stage. Return the frozen contract, provenance,
raw facts, and provisional record, then stop without a scientific conclusion.

Set `NEEDS_DECISION` once the provisional record is written and the handoff is replaced.
If the researcher asked for G3, route it first and append its verdict to `reviews[]`.

## Stage G — decide and close

Present provenance, preregistered branches, and facts without a conclusion. Require the
researcher to state the outcome, strongest rival explanation, and next question or stop.
Only then challenge overclaiming and write the decision — `DECISION.md` in full mode, the
`## Outcome` section of `EXPERIMENT.md` in compact mode.

Then, in this order:

1. Use `experiment-record` to replace the pending marker in `RESULTS.md` from the
   confirmed decision and mark that record final.
2. Run `scripts/update_consolidated_results.sh` to write this unit's one marked block in
   the track's `RESULTS_CONSOLIDATED.md`. In compact mode the block's `Decision:` line
   points at `EXPERIMENT.md#outcome`.
3. Add one four-line `JOURNAL.md` entry, set `DONE`, and stop.

Put changed science in a new child unit; never rewrite the parent contract.

## State-update rule

At every meaningful stop, update `task.json` and replace the handoff — `notes.md` in full
mode, `next_action` and `blocker` in compact mode. Preserve history in Git, `run.json`,
`RESULTS.md`, gate records, and `JOURNAL.md`. Do not create a hand-maintained event
ledger.
