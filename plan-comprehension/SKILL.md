---
name: plan-comprehension
description: Teach one plan — why the unit exists, its arms and how they will be judged, its approval and plan amendments, its run matrix, and its preregistered branches — then optionally grill on it. Works against a unit PLAN.md or a master plan document. Use when the researcher asks to be walked through a plan or says they cannot hold its shape.
allowed-tools: [Read, Glob, Grep]
---

# Plan comprehension

Read-only. This route explains a plan; it never approves one.

## Required inputs

- The exact plan: a unit `PLAN.md`, or a master plan document.
- The unit's `task.json` when one exists, for the state, the thread and the recorded
  plan digest.

Stop if two documents both claim to be the plan of record. Ask which one governs.

## Phase 1 — teach the plan

One screen per question, in this order. After each screen, stop and wait. When the
researcher types `c` or `continue`, show the next screen without asking anything else.

1. **Why this unit exists** (section 1). The problem, the parent unit and what it showed,
   the scout finding it responds to, and the baseline to beat.
2. **Arms and how they will be judged** (section 2). Each arm, what it changes, the
   expected visible effect (which plot or metric, and which direction), and the arm it
   is compared with.
3. **Approval and plan amendments** (sections 3 and 4). When the plan was approved, and,
   for each plan amendment, the ruling in the researcher's words, the sections it
   changed, and whether it needed a re-implementation. Say which version of each
   section is in force now.
4. **Run matrix and optional pilot** (section 5). Every cell, what distinguishes it, and
   what it costs. If there is a pilot, state its cells, its plots and its stop rule.

   Render the run matrix as a **worked table in the shape the real output will take**,
   not as prose. Take the column headings from the artifact the run actually writes.
   Mark real values plain and invented ones in `[square brackets]`, with a legend line
   above the table. Full rules: `response-readability`, "Illustrative tables".
5. **Preregistered branches** (section 5). What each outcome licenses next, and which
   outcomes the plan did not anticipate.
6. **Scope, open defects and what is not verified** (section 5). What the
   implementation may touch, which open defects the unit lives with, and what the plan
   itself says is not verified.

For a master plan document that does not use these sections, teach the same six
questions from the document's own headings, and say which ones it does not answer.

Quote the plan's own words for each. Where the plan is silent, say it is silent rather
than filling the gap from the surrounding documents.

## Phase 2 — grill, only on an explicit yes

Offer active recall once at the end of phase 1 and hand over to `grill` only on an
explicit yes in that turn.

## Boundaries

May not:

- edit the plan, `task.json`, or any record;
- approve, amend, or hash a plan;
- supply a missing expected effect, comparison arm, or stop rule — report the gap to the
  researcher, who owns it;
- act as G1 or any other review gate.

## Return and stop

Return the six answers, every place the plan is silent, and whether phase 2 was offered
and answered. Stop there.

## Style

Follow `response-readability` for every response in this session.
