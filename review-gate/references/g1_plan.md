# Gate G1 — plan review

The material below is a research plan for the project described in the context
above, plus the prior results it builds on. It has not been implemented yet.
Compute is a shared PBS cluster with a hard cap of 10 running and 20 queued
jobs; a wave typically costs tens to hundreds of GPU-hours and takes a day or
more.

Review it against the questions below. Every finding you raise must map to one
of them, or to something worse that you found on your own.

## Required before the findings table — objective traceability

| objective requirement | plan mechanism | measurement | decision rule | status |

One row per stated requirement of the objective, `status` in `covered` /
`partial` / `missing`. A requirement with no mechanism, or a mechanism with no
decision rule attached, is a finding in its own right. Build this table first:
it is what turns "the plan seems reasonable" into a checkable claim.

## 1. Falsifiability

**What result would falsify this plan's hypothesis?** Write it down. If no
outcome in the plan's own design would count as the hypothesis being wrong,
that is a `BLOCKER` — the plan cannot fail, so it cannot inform anything.

Check specifically: is there any branch where a negative result gets
reinterpreted as a positive one, or where the conclusion is the same either
way?

## 2. The decision rule

- Is it stated **before** the data, with fixed thresholds?
- How many researcher degrees of freedom does it leave — choice of metric,
  choice of checkpoint, choice of seed count, choice of which comparison is
  "the" headline?
- Can the same data support the opposite verdict under a defensible reading of
  the rule as written?
- If the rule can return "tie", does the plan still produce a deliverable?

## 3. Confounds

What difference between the compared conditions, other than the one the plan
names, could produce the expected effect? Look hard at: initialization, the
number of gradient steps, data seen, evaluation protocol, checkpoint selection,
and anything held fixed in one arm but varied in the other.

State the confound and the arm that would disambiguate it.

## 4. Gates and thresholds

For each numeric gate in the plan: is it reachable at all, and is it
trivially passable? A threshold no arm can hit wastes the wave; a threshold
every arm hits measures nothing. If the plan quotes a noise floor or a
reference variance, check the gate is outside it.

## 5. Statistics

- Are the seeds independent, and are they enough for the effect size claimed?
- Is variance reported across the thing that actually varies?
- Is any comparison made against a reference measured under a different
  protocol?
- Is there multiple-comparison exposure — many arms, one winner declared?

## 6. Compute realism

Does the stated wave schedule fit 10 running / 20 queued jobs and the quoted
walltimes? Flag any step that implicitly needs thousands of separate
submissions, or any sequential dependency the schedule treats as parallel.

## 7. History

The packet includes prior results from this project, many of them negative.
**Which recorded failure predicts a failure this plan does not guard against?**
Name the prior result and the mechanism.

## 8. Add and omit

Separately from the findings table, state what the plan should **add** and what
it should **omit**:

| proposed action | reason | effect on the decision |

An arm that cannot change the verdict is cost, not evidence. A missing arm that
would separate two live explanations is the most valuable thing you can find
here.

## Exploration pass only — mandatory traversal

If the packet says this is the exploration pass, walk this route and record
every hop, including the ones you could not reach:

the plan's cited prior results → whether each claimed artifact, baseline,
dataset, and runner actually exists → whether a recorded result already closes
this hypothesis or already supplies a control the plan proposes to add.

---

Now read the response schema, then the plan.
