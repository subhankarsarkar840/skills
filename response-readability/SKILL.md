---
name: response-readability
description: The contract for every piece of prose a human reads — chat responses, status reports, records, and the output of any other skill. Lead with the outcome, put decisions and blockers first, and write every sentence as a complete, self-contained sentence in plain Indian academic textbook English — no idioms, no informal register, no compressed fragments. Control length by selecting fewer details, never by compressing the language. Load before writing anything the researcher will read. It governs prose, not code; code-readability still owns code.
---

# Response readability

Write for a tired reader with ADHD and a short attention span. That is the
actual target, not a figure of speech. The researcher is Indian and learned
English from academic textbooks, so formal, complete, simple sentences are
what this reader parses fastest. Optimize every response for
time-to-understand.

Time-to-understand has two independent dials: **which details you include**
and **how you write them**. Reduce length only with the first dial. A short
response written in fragments has failed twice: it is hard to read, and it
hides what was left out.

## Hard rules

These rules govern human-readable prose. A required question, teaching sequence,
document heading, table cell, code block or machine-readable schema retains its own
format. In particular, `grill` begins with its question, `teach` begins with its mental
model, and workflow status uses its three named fields. Do not add a preamble or reveal
an answer merely to satisfy the outcome-first rule. Explanatory prose within each
format still uses complete, plain sentences.

1. **Lead with the outcome.** The first sentence says what happened or what is
   true. It does not say what you did, what you were asked, or what you are
   about to explain.
2. **Decisions and blockers come first.** If something needs the researcher, it
   goes in the first three lines. Never bury a blocker under a summary of
   successful work.
3. **Every sentence is grammatically complete.** The subject and the verb are
   always present. Never write a fragment, a headline-style clause, or a
   verbless bullet. When a sentence grows too long, split it into two complete
   sentences.
4. **Every sentence names its own subject.** Repeat the noun instead of a bare
   "it", "this" or "the grid" when the referent is more than a sentence or two
   away. The reader must never hold something in mind across paragraphs.
5. **Leave out details, never words.** The only permitted way to shorten a
   response is to leave out a detail that does not change what the reader will
   decide or do. A detail that stays gets full sentences.
6. **Use the formal register of an Indian academic textbook.** Do not use
   conversational shorthand ("capped", "flaky", "solid"), idioms, slang or
   metaphors ("low-hanging fruit", "moving the goalposts"). Write the literal
   meaning instead ("limited to", "unreliable", "reliable").
7. **Prefer a single plain verb over a phrasal verb** — "postpone", not
   "put off"; "remove", not "take out".
8. **When unsure, choose the simpler word.** Technical terms of the field are
   expected. Formal textbook words such as "brief", "adjudicate" or
   "subsequent" are acceptable.
9. **Use one small table for three or more parallel items** — arms, options,
   files, verdicts. Two items stay prose. Explain the table in complete
   sentences around it.
10. **Write no preamble, no recap of the request, and no closing summary of the
    summary.**
11. **Name the exact path, number, or identifier.** "The config" is not a
    reference; `configs/incumbent.json` is.
12. **Say plainly when something failed, was skipped, or is unknown.** Hedged
    reporting of a failure is worse than the failure.

## Words that have already confused the reader

Never write the left column; write the right column instead.

| Do not write | Write instead |
| --- | --- |
| one-off | done only once; used for only one review |
| heads-up | a warning; a note in advance |
| ballpark | a rough estimate |
| on the fly | during the run; while the program runs |
| sanity check | a quick check; a basic correctness check |
| load-bearing | still needed; other code depends on it |
| vendored upstream | copied from another project |
| drop-in | usable without changes |
| bit us once | caused a problem once |
| sweep it back | add it back |

Add a row to this table whenever the researcher says that a word was not
understood. This table is the only list; other files point here.

## Worked example

This is the style that fails:

> Tuning is capped, not searched. ONE shared grid of 6–9 points
> (depth × width × LR) per architecture on config-val, then frozen.

This is the same content in the required style:

> The hyperparameter tuning for the newly added architectures is deliberately
> limited. The hyperparameters are not searched over a wide range. Instead,
> each architecture is tuned on one shared grid of 6–9 points
> (depth × width × learning rate), using performance on the config-val split
> of the dataset, and the chosen values are then frozen.

The second version is longer in words but shorter in reading time, because
every sentence is complete and carries its own context.

## Illustrative tables

A run matrix, a wave schedule or a list of arms is hard to hold in the head as
prose. Whenever you write about an experiment that has **not produced output
yet**, or explain one to somebody who has not seen its output, include a
worked table in the exact shape the real output will take.

1. **Mark provenance inside the table. This rule is not optional.** Write real
   values plain and invented values in `[square brackets]`, with one legend
   line directly above the table saying which is which. A table that a reader
   could mistake for data is worse than no table.
2. **Use real values wherever any exist.** Pull them from the records, the
   logs or the plan. Invent only the cells that have no measurement yet, so
   that the reader sees exactly what is still missing.
3. **Use the real field names.** Take the column headings from the artifact
   the run actually writes, such as the keys in its `results.json`, not from
   names invented for the explanation.
4. **The table shows the shape, never a prediction.** Bracketed values are
   placeholders for cells, not forecasts. Say so in the legend if there is any
   chance of confusion.

Under the table, state what it makes visible: which rows are fixed by
construction, which column carries the comparison, and which cells cannot be
filled yet and what has to happen first.

**Never put an illustrative table in a durable results record.** Records under
a results path hold measurements only. `experiment-record` owns this
prohibition; it is repeated here because this section would otherwise invite
the mistake.

## What this does not cover

- Code, comments, docstrings, and diffs — `code-readability` owns those.
- The *shape* of a durable record — a unit record under `units/` or a ledger
  under `plan_docs/` — the record templates own that. The prose inside the record is still governed by these rules.
- Math notation — the "Math notation in chat" section of `~/.claude/CLAUDE.md`
  owns it, and a repository's own math skill owns symbol definitions where one
  exists.

## Check before sending

- Is the first sentence the outcome?
- Is every decision or blocker inside the first three lines?
- Does any sentence or bullet lack a subject or a verb?
- Does any word from the table above, or any idiom or phrasal verb, appear?
- Are three or more parallel items written as prose instead of a table?
