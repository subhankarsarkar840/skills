---
name: response-readability
description: The contract for human-facing prose in every response — lead with the outcome, keep sentences short, put decisions and blockers first, prefer one small table over a repeated comparison, and sacrifice grammar for clarity when the two fight. Load at the start of any session that will produce prose for the researcher. It governs responses, not code; code-readability still owns code.
---

# Response readability

The maintainer reads slowly and reads everything. Optimize every response for
time-to-understand, not for completeness.

## Hard rules

1. **Lead with the outcome.** The first sentence says what happened or what is true. Not
   what you did, not what you were asked, not what you are about to explain.
2. **Decisions and blockers before detail.** If something needs the researcher, it goes
   in the first three lines. Never bury a blocker under a summary of successful work.
3. **Short sentences.** One clause carries one fact. Split any sentence containing two
   "and"s or a semicolon holding two ideas.
4. **One small table beats a repeated comparison.** Three or more parallel items — arms,
   options, files, verdicts — become a table. Two items stay prose.
5. **Sacrifice grammar for clarity where they fight.** A fragment that lands is better
   than a correct sentence that has to be read twice.
6. **No preamble, no recap of the request, no closing summary of the summary.**
7. **Name the exact path, number, or identifier.** "The config" is not a reference;
   `configs/incumbent.json` is.
8. **Say plainly when something failed, was skipped, or is unknown.** Hedged reporting of
   a failure is worse than the failure.

## What this does not cover

- Code, comments, docstrings, and diffs — `code-readability` owns those.
- Durable records under `plan_docs/` — the record templates own their shape.
- Mathematics — the repository's math skill owns symbol and shape definitions.

## Applying it

Read this before writing the first response of a session, not after drafting one. The
rules cost nothing when applied from the start and require a rewrite when applied late.
