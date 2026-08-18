---
name: plan-comprehension
description: Teach one plan in the six things a plan has to answer — claim, mechanism, invariants, run matrix, decision rule, and preregistered branches — then optionally grill on it. Works against a unit PLAN.md, an EXPERIMENT.md, or a master plan document. Use when the researcher asks to be walked through a plan or says they cannot hold its shape.
allowed-tools: [Read, Glob, Grep]
---

# Plan comprehension

Read-only. This route explains a plan; it never approves one.

## Required inputs

- The exact plan: a unit `PLAN.md`, an `EXPERIMENT.md`, or a master plan document.
- The unit's `task.json` when one exists, for the record mode and the frozen hash.

Stop if two documents both claim to be the plan of record. Ask which one governs.

## Phase 1 — teach the plan

One screen per question, in this order. Stop after each.

1. **Claim.** What this plan asserts, in one falsifiable sentence, and what observation
   would refute it.
2. **Mechanism.** Why the claim would be true if it is — or the explicit statement that
   the unit is exploratory and has no mechanism yet.
3. **Invariants.** What is held constant: baseline, split, metric, seeds, budget. Name
   what is *not* held constant and why that is safe.
4. **Run matrix.** Every cell, what distinguishes it, and what it costs.

   Render the run matrix as a **worked table in the shape the real output will take**,
   not as prose. Take the column headings from the artifact the run actually writes.
   Mark real values plain and invented ones in `[square brackets]`, with a legend line
   above the table. Full rules: `response-readability`, "Illustrative tables".
5. **Decision rule.** The threshold, the comparison, and the exact number that separates
   supported from refuted. If the plan does not contain one, say so — that is the finding.
6. **Preregistered branches.** What each outcome licenses next, and which outcomes the
   plan did not anticipate.

Quote the plan's own words for each. Where the plan is silent, say it is silent rather
than filling the gap from the surrounding documents.

## Phase 2 — grill, only on an explicit yes

Offer active recall once at the end of phase 1 and hand over to `grill` only on an
explicit yes in that turn.

## Boundaries

May not:

- edit the plan, `task.json`, or any record;
- approve, freeze, or hash a plan;
- supply the missing decision rule, claim, or falsifier — report the gap to the
  researcher, who owns it;
- act as G1 or any other review gate.

## Return and stop

Return the six answers, every place the plan is silent, and whether phase 2 was offered
and answered. Stop there.

## Style

Follow `response-readability` for every response in this session.
