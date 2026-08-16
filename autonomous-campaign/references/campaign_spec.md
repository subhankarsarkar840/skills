# The campaign spec

One JSON file. **JSON, not YAML** — no YAML parser exists on this cluster
without Python, and Python cannot run on a login node, so the controller reads
its spec with `jq` and nothing else.

The spec is a plan of record. It enters at G1 like any other, no agent may edit
it, and changing it mid-campaign means re-entering G1.

## Top level

```json
{
  "campaign": "gm_finalize_phase1",
  "plan_of_record": "plan_docs/plan_gm_finalize/plan_phase1_cross_arch_rev4_2026_07_27.md",
  "g1_adjudication": "plan_docs/plan_gm_finalize/reviews/g1_phase1_cross_arch_2026_07_31.md",

  "budget": {
    "gpu_hours_total": 400,
    "max_submissions": 60,
    "api_usd_total": 120,
    "deadline": "2026-08-08T00:00+05:30"
  },

  "blocking_findings": [
    {"id": "F-B-02",
     "summary": "health gate may exclude every architecture on reference noise alone",
     "until_resolved": "campaign_cannot_start"}
  ],

  "stages": [ ... ]
}
```

`campaign.sh init` **refuses to start** while any blocking finding is not marked
`"until_resolved": "resolved"`. That is the mechanism preventing a wave being
spent on a plan whose accepted BLOCKERs were never checked — which is the exact
state the 2026-07-31 G1 left Phase 1 in.

Budget caps are hard. Reaching any one stops new submissions; none of them
cancels work already running.

## A stage

```json
{
  "id": "P1.0",
  "depends_on": [],
  "gates": ["G2", "G3"],
  "budget": {"gpu_hours": 20, "max_submissions": 8},
  "expected_cells": "manifests/p1_0_cells.json",
  "runs": [
    {"id": "p1_0_timing",
     "submit": "scripts/pbs_p1_0_timing.sh",
     "produces": "artifacts/p1_0/timing.json",
     "gpu_minutes": 180}
  ],
  "decisions": [ ... ]
}
```

## What a submit script owes the controller

Every run's script must leave a terminal marker at

```
$CAMPAIGN_ROOT/runs/$CAMPAIGN_RUN_ID/attempt_$CAMPAIGN_ATTEMPT/.terminal.json
```

holding at least `{"exit_status": N, "gpu_minutes_used": M}`. `campaign_submit.sh`
passes those three variables in through `qsub -v`.

This is not bookkeeping. The queue forgets a job the moment it ends and forgets a
success exactly as thoroughly as a crash, so the marker is the only evidence that
survives. The controller's rule is that a run which left no marker **FAILED** —
however well it actually went — and the retry lane will resubmit it.
`campaign_validate.sh` refuses a spec whose submit scripts never write one.

The easy way is to source the helper, which installs the marker on normal exit,
on an error, and on the TERM that PBS sends before walltime:

```bash
source "$HOME/skills/autonomous-campaign/scripts/campaign_marker.sh"
# CAMPAIGN_GPU_COUNT=4   # set before sourcing if the job asks for more than one
```

The walltime case is why the helper exists: a killed job spends its full
GPU-hours and used to report zero, which hid the spend from the budget guard.

## A decision — the part that matters

```json
{
  "id": "G-P1.0d",
  "authority": "may_decide",
  "source": "artifacts/p1_0/timing.json",
  "requires": [".hours_per_stream"],
  "branches": [
    {"if": ".hours_per_stream <= 8",
     "then": {"next": "P1.1"}},
    {"if": ".hours_per_stream > 8 and .hours_per_stream <= 14",
     "then": {"next": "P1.1", "set": {"v3_launch": "same_wave_as_elasticity"}}},
    {"if": ".hours_per_stream > 14",
     "then": {"park": {"question": "4 days, or 3 streams per method with the exploratory label?"}}}
  ]
}
```

**`if` is a jq filter** evaluated against `source`. jq selects the branch, so no
model can talk itself into the outcome it prefers.

**`requires` is mandatory and is not boilerplate.** In jq, `null <= 8` is
`true`. Without this list a truncated or wrong-shaped artifact silently
satisfies the first numeric branch and advances the campaign — observed in
testing before the check existed. Every field a predicate reads must be listed;
a decision with no `requires` is treated as unsafe and parks.

**There is no fallthrough.** If no branch matches, the decision parks. A
predicate that errors parks. A missing required field parks.

**A branch's `set` map lands in `.settings` in `state.json`.** That is where a
later stage's submit script reads it:

```bash
v3_launch=$(jq -r '.settings.v3_launch // "default"' "$CAMPAIGN_ROOT/state.json")
```

**A decision is only evaluated once its stage has been harvested and its gates
have passed.** The ordering is submit → harvest → G3 → decide, and the controller
enforces it rather than assuming it: evaluating earlier let an artifact left
behind by an earlier attempt choose a branch permanently, before anyone had
reviewed the number it read.

**`authority`** is `may_decide` or `must_park`. Use `must_park` when the plan
does not name a number — for example "calibrate before committing PBS jobs" with
no threshold at which the matrix is too expensive. Say so in `reason`; supplying
the number later converts it to `may_decide`.

## Authority

```json
"authority": {
  "may_decide": [
    "one identical retry after a confirmed node or infrastructure failure",
    "wait when the queue is at the 10-running / 20-queued cap",
    "fix code and re-enter G2 after a Python exception or argument mismatch",
    "take any branch with a computable predicate"
  ],
  "must_park": [
    "any change to hypothesis, metric, split, baselines, thresholds, seed count, or checkpoint rule",
    "any arm not registered in the plan of record",
    "any G3 verdict of INTERPRETATION",
    "any budget increase",
    "anything reaching a park"
  ]
}
```

This mirrors `review-gate`: file existence, argument mismatches, missing cells
and arithmetic are adjudicable; what a result *means* is not.

## Total branch sets — required under `--parks=agent`

`campaign_validate.sh` refuses a branch that neither advances (`next`) nor parks
(`park`). Under `--parks=agent` it also warns on a decision with a single branch.

The reason is worth stating plainly, because it is the difference between
autonomy that is trustworthy and autonomy that is not. A threshold chosen
*before* the run is a rule the campaign applies. A threshold chosen at 3am by an
agent that has already seen the number is a threshold chosen to fit the data —
and rerunning the arm does not repair it, because on the rerun you already know
what the number was.

So: give every decision a branch for the failure case too.

```json
{"if": ".coupling >= -0.02", "then": {"next": "S2_pretrained"}},
{"if": ".coupling <  -0.02", "then": {"next": "S3_abandon"}}
```

That campaign never parks and never improvises. The alternative — one branch plus
an agent judgment — still works and is fully recorded, but the judgment lands in
`DECISIONS_TAKEN.md` flagged `scientific`, which is where you should look first
when deciding what to rerun.

**Any threshold you had to invent while writing the spec goes in
`ASSUMPTIONS.md`.** It costs a line and it is the only record that a number came
from the compiler rather than from the plan.

## Writing one

Write **one stage** first and see how it feels. If specifying a stage is
comfortable the rest are mechanical; if it is not, that is the honest answer
about month-long autonomy, and it costs one file to learn rather than a
controller.
