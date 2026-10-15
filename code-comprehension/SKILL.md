---
name: code-comprehension
description: Teach one experiment's implemented diff in execution order when the reviewer's guide was not enough, then optionally grill on it. Phase 1 explains the change one screen at a time; phase 2 hands over to active recall only on the researcher's explicit yes. Use when the researcher says they do not understand a unit's implementation or asks to be walked through a diff.
allowed-tools: [Read, Glob, Grep, Bash]
---

# Code comprehension

Invoked only when the reviewer's guide was not enough. If the guide has not been read
yet, say so and stop — reading it is cheaper than this route.

## Required inputs

- `unit_id` and its repository profile.
- The unit's `PLAN.md`, which is always the contract, including its plan amendments.
- `implementation_base_commit` and `implementation_commit` from `task.json`, which fix
  the exact diff under discussion. The reviewer's guide is cumulative: the range runs
  from the fixed base to the newest implementation commit, so it covers the first
  implementation and every re-implementation (`reimpl/*.md`) together.

Stop if the two commits are missing or the base is not an ancestor of the
implementation commit. Without a frozen range there is no single diff to teach.

## Phase 1 — teach the diff

Walk the change in execution order, not in file order.

1. Open with the one sentence the diff exists to make true.
2. Then one screen per stop along the execution path: what enters, what the changed code
   does to it, what leaves. Immediately before every inline code snippet, provide a
   clickable Markdown link to the corresponding source file and starting line. Show the
   code inline; never describe code the researcher cannot see in the same response.
3. Label each stop `[idea]` or `[plumbing]`. Plumbing gets one line, never a screen.
4. State every tensor shape at the boundary where it changes.
5. Stop after each screen and wait.

**A chunk that cannot be taught in one screen is a simplification candidate, not a
harder explanation.** Report it as such — name the file, the lines, and what makes it
resist a single-screen account — and move on. Do not split it into four screens to force
it through.

## Phase 2 — grill, only on an explicit yes

At the end of phase 1, offer active recall once. Hand over to `grill` only if the
researcher answers yes in that turn. Silence, "ok", or a follow-up question is not a yes.

## Boundaries

May:

- read the diff, the frozen contract, and any source the diff touches;
- run a read-only inspection command that does not compute.

May not:

- edit source, tests, records, or task state;
- act as a submission gate, a review gate, or a substitute for one;
- record a verdict anywhere in `task.json`;
- run Python, tests, or training on a login node.

## Return and stop

Return the screens delivered, the simplification candidates found, and whether phase 2
was offered and answered. Stop there.

## Style

Follow `response-readability` for every response in this session.
