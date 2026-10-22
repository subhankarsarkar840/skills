---
name: research-workflow
description: Reconstruct and route manual research work from durable repository records while preserving researcher ownership, PBS safety, provenance, and facts-only harvest. Use for requests to continue, resume, plan, implement, debug, test, run, submit, monitor, harvest, interpret, decide, summarize, report status, identify what happened or what is next, run doctor, or work on an active ESDM or pipe-project research track.
---

# Research Workflow

Use the repository as memory and one chat as a bounded worker. Never reconstruct a
research unit from chat memory when durable records exist.

## Scope and skill coordination

This skill owns research-unit routing and lifecycle records. It does not turn skill
maintenance, a standalone document conversion, a machine repair, or a general teaching
question into an experiment. For those requests, use the relevant supporting skill
without creating a unit, changing research state, or harvesting unrelated runs.
Installation checks may run globally without a repository profile or active unit.

Read [skill coordination](references/skill-coordination.md) when a request crosses skill
boundaries. That reference identifies the owner of each decision and record.

## Names used in this skill

| Name | Meaning | Where it is recorded |
| --- | --- | --- |
| **Plan amendment** | A change to the approved `PLAN.md`, made only on the researcher's ruling. It can happen in any non-terminal state and does not change `state`. | `## 4. Plan amendments` of `PLAN.md`, plus one `LOG.md` line |
| **Re-implementation** | A return to implementation after the first implementation. The unit moves back to `IN_PROGRESS`. It happens because a plan amendment needs new code, or because the code must change while the plan stays the same. | `reimpl/NN_<slug>.md`, a new `implementation_commit` with new verification, a rewritten `REVIEWERS_GUIDE.md`, and a `LOG.md` line that starts with "Re-implementation NN:" |
| **Thread** | One research problem or defect, followed through all the units that worked on it | `<track>/track_info/threads/<thread_id>.md` |

A plan amendment and a re-implementation are independent. A plan amendment may need no
new code, and a re-implementation may happen without any plan amendment.

## Start every request

1. Resolve the repository root without changing it.
2. Select exactly one matching profile:
   - [ESDM profile](references/profiles/esdm.json)
   - [pipe profile](references/profiles/pipe.json)
3. Stop if no profile matches, more than one profile matches, or a profile value the
   requested action requires is `null`. `paper_critical_path` and each track's
   `research_map_path`, `thread_root` and `best_arm_ledger` are optional; `null` there blocks only the step
   that needs that file.
4. Read the repository `AGENTS.md` and applicable policy files.
5. **Route 0, first for research-unit work.** Run `scripts/check_unit.sh <task.json>` on the named or
   active unit, and `scripts/check_unit.sh <task.json> --live-sweep <unit_root> ...` so
   that check 4 runs on every live unit. Make each correction that has evidence behind
   it without asking (the correction table in [routing.md](references/routing.md)),
   and report the others. Then harvest every unit whose jobs have ended but that has no
   harvest (fallback B of the automatic harvest). When no unit exists yet, omit the
   named-unit check. Read-only teaching and installation checks do not apply corrections
   or start a harvest; report relevant inconsistencies without changing records.
6. Reconstruct only enough state to determine the next allowed action. Follow
   [routing.md](references/routing.md).
7. Lead with exactly this decision surface:

```text
Status: <one sentence>
Need from you: <none or one scientific decision>
Next: <one bounded action>
```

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

## Steps that happen without an instruction

These steps need no scientific judgement, so the agent performs them as soon as their
evidence exists:

- **Harvest.** At submission, the agent submits `harvest.pbs` to the `debug` queue with
  `depend=afterany` on every cell job. Every new session also harvests each unit whose
  jobs have ended but that has no harvest.
- **The reviewer's guide.** It is written at the end of the implementation and rewritten
  at the end of every re-implementation.
- **Closing a superseded parent.** When a child unit is approved, its parent becomes
  `SUPERSEDED` with `superseded_by` set. The parent's harvest still runs.
- **Thread graphs.** `units.sh --tree --write-thread` regenerates the graph block of a
  thread file at every approval, supersession and change of state in that thread.
- **Stale records.** A correction of `check_unit.sh` that has evidence behind it is made
  without asking. A correction without evidence is reported and never made.

## Preserve human boundaries

- Let the researcher choose priority, hypothesis, scope, approval, every plan amendment,
  and the scientific conclusion.
- The best arm, the meaning of a result, and the closing of a defect are the
  researcher's rulings. The researcher's ruling may be one line.
- Never select the next experiment, branch on observed metrics, or reinterpret a
  review verdict.
- **Never invoke `review-gate` on your own initiative and never wait for one.** Gates are
  the researcher's to request. A gate that never ran is not a blocker; a `BLOCKED` gate
  that did run pauses work until it is remedied or accepted.
- Never create a controller, event ledger, automatic retry of a training run, or
  automatic authoring-worker dispatch in this profile. The automatic steps above are the
  complete list.
- `deep-debug` and `autonomous-campaign` are disabled and absent. Do not route work to
  them or restore them automatically. Explicit unattended authorization uses the
  available skills and the global operating-mode rules.
- Stop at a researcher's decision boundary. If the user has already authorized several
  stages, reconstruct between stages and continue through those authorized stages.
  Authorization to continue never supplies a missing scientific ruling.

## Bounded supporting skills

Use these when the researcher requests the activity described by their trigger, then
stop at their output. `discuss` still requires its explicit name. None changes task state, and none is a
submission gate: `scout`, `teach`, `grill`, `code-comprehension`, `plan-comprehension`,
`discuss`. A scout report may later seed a child unit (route 9).

## Use durable records

Every unit has the same files; a small unit simply has a short `PLAN.md`.

| File | Template | Written |
| --- | --- | --- |
| `task.json` | [task state](assets/templates/task.json) | At creation, and at every stop |
| `PLAN.md` | [plan](assets/templates/PLAN.md) | Stage A; plan amendments only on a ruling |
| `LOG.md` | [log](assets/templates/LOG.md) | After every event, newest first |
| `reimpl/NN_<slug>.md` | [re-implementation](assets/templates/reimpl.md) | Before each re-implementation |
| `REVIEWERS_GUIDE.md` | [reviewer's guide](assets/templates/REVIEWERS_GUIDE.md) | End of every implementation and re-implementation |
| `RESULTS.md` | [results](assets/templates/RESULTS.md) | By the harvest; the ruling later |
| `scout/SCOUT_<slug>.md` | `scout` skill | When the researcher asks for a scout |
| `logs/<cell>/` | provenance files of `pragya-compute` | By the PBS script of each cell |

Above the unit level there are exactly three ledgers, each the only authority for its
facts. All three live in the track's own `<track>/track_info/` folder, beside `units/`:

| Ledger | Template | Authority for |
| --- | --- | --- |
| `research_map_path` of the track (one per track, `track_info/RESEARCH_MAP.md`) | [research map](assets/templates/RESEARCH_MAP.md) | Which problems and defects exist, open or closed |
| `<thread_root>/<thread_id>.md` (one per problem, per track) | [thread](assets/templates/THREAD.md) | Which units worked on the problem, in which order, and why |
| `best_arm_ledger` of the track (one per track) | [best-arm ledger](assets/templates/BEST_ARM_LEDGER.md) | Which arm is best, with its numbers and arguments |

ESDM also keeps its [critical path](assets/templates/PAPER_CRITICAL_PATH.md).

The first line under the title of every supporting file (`reimpl/*.md`, `scout/*.md`)
states its status: `current`, `done on DD-MM-YYYY (commit <sha>)`, or
`superseded by <file>`. Every plan-like file (`PLAN.md`, `reimpl/*.md`, scout reports,
thread files) starts with a `dd-mm-yyyy hh:mm:ss` timestamp.

## Use the bounded scripts

| Script | Use |
| --- | --- |
| `scripts/check_unit.sh <task.json> [--live-sweep <unit_root> ...]` | The six record checks; route 0, and before every change of `state` |
| `scripts/units.sh <unit_root> ... [--tree [--thread <id>] [--write-thread <file>]]` | List units, report overlap between live units, draw or write the thread graph |
| `scripts/contract_digest.sh <PLAN.md>` | The digest for `approved_plan_hash`; never compute it by hand |
| `scripts/reviewers_guide_diff.sh --task-json <task.json> [--links]` | Section 8 of the reviewer's guide, restricted to `owned_paths` |
| `scripts/check_lane.sh <task.json>` | Before `RUN_READY`; it names a unit that entered another unit's lane |
| `scripts/freeze_and_submit.sh --task-json <task.json> --pbs <script> --cell <cell> ...` | Stage D: every cell job is submitted through it, from a frozen copy of `implementation_commit` |
| `scripts/release_frozen_copies.sh <task.json>` | Removes the frozen copies whose runs have all ended; the harvest job calls it |
| `scripts/doctor.sh` | Installation health, read-only; never repair drift automatically |

Every cell job is submitted by `scripts/freeze_and_submit.sh`. It refuses uncommitted or
unverified code, creates a read-only git worktree of `implementation_commit` (the frozen
copy), and runs `qsub` on a hand-written PBS script that executes the trainer from that
copy and writes the three provenance files of each cell into the original repository
(`pragya-compute` holds the template). The retired submission helper is in `archive/`
and is not used.

Never run Python, pytest, training, or another compute command on a Pragya login node.
The scripts above are bash, `jq`, `git` and `qstat` only. They provide mechanics only,
and they never choose scientific work.

## Style

Load `response-readability` before writing the first response of a session.
