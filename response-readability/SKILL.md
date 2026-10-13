---
name: response-readability
description: The contract for every piece of prose a human reads — chat responses, status reports, records, and the output of any other skill. Lead with the outcome, put decisions and blockers first, and write every sentence as a complete, self-contained sentence in plain Indian academic textbook English — no idioms, no informal register, no compressed fragments. Control length by selecting fewer details, never by compressing the language. Load before writing anything the researcher will read. It governs prose, not code; code-readability still owns code.
---

# Response readability

The maintainer reads slowly and reads everything. Optimize every response for
time-to-understand.

Time-to-understand has two independent dials: **which details you include**
(selection) and **how you write them** (register). Reduce volume only with the
first dial. Leave out details that do not change what the reader will decide or
do next. Every detail that stays gets complete, formal, self-contained
sentences. Never reduce volume by compressing the language — a short response
written in fragments has failed twice, once because it is hard to read and
once because it hid the cut.

This governs everything a human reads, not only chat: status reports, gate
adjudications, the output of any other skill, plan documents, experiment
records, review summaries.

## Who is reading

Write for a tired reader with ADHD. That is the actual target, not a figure of
speech. It means: the outcome in the first sentence, the blocker before the
detail, one small table instead of the same comparison written three times,
and nothing the reader has to hold in their head across paragraphs. A wall of
prose that has to be read twice has failed — and so has a compressed fragment
that has to be decoded.

**Write the register of an Indian academic textbook.** The researcher is
Indian and learned English from academic books, not from conversation. Formal,
complete, simple sentences are what this reader parses fastest; informal
compressed English — headline style, conversational shorthand — is what this
reader parses slowest. **This register rule is strict and has no
exceptions.** Concretely:

- **Every sentence is grammatically complete.** Subject, verb, and object are
  all present and spelled out. Never a fragment, never a headline-style
  clause, never a verbless bullet standing in for a sentence.
- **Every sentence states its own context.** Name the thing the sentence is
  about inside the sentence itself. The reader must never have to borrow the
  subject from a sentence several lines away — that borrowing is exactly what
  a short attention span cannot do.
- **Formal register only.** No conversational or journalistic shorthand:
  "capped", "beefed up", "a big ask", "flaky", "solid" and their kind all fail
  here. Use the formal equivalent — "limited to", "increased",
  "unreasonable", "unreliable", "reliable".
- **No idioms, slang, or metaphors** from US, UK, or Australian usage —
  "moving the goalposts", "low-hanging fruit", "out of left field" and their
  kind force the reader to stop and decode. Say the literal thing instead.
- **Prefer a single plain verb over a phrasal verb** — "postpone", not
  "put off"; "remove", not "take out".
- **Technical terms are fine and expected.** The constraint is on ordinary
  English, not on the vocabulary of the field.
- **When unsure, choose the simpler word.** If you are not sure that a word is
  common in Indian academic English, replace it with a simpler word. Formal
  textbook words such as "brief", "adjudicate" or "subsequent" are acceptable.

These words and phrases have already confused the reader. Never write the left
column; write the right column instead.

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

A worked example of the difference. This is the style that fails:

> Tuning is capped, not searched. ONE shared grid of 6–9 points
> (depth × width × LR) per architecture on config-val, then frozen.

This is the same content in the required style:

> The hyperparameter tuning for the newly added architectures is deliberately
> limited. The hyperparameters are not searched over a wide range. Instead,
> each architecture is tuned on one shared grid of 6–9 points
> (depth × width × learning rate), using performance on the config-val split
> of the dataset, and the chosen values are then frozen.

The second version is longer in words and much shorter in reading time,
because every sentence is complete and carries its own context.

## Hard rules

1. **Lead with the outcome.** The first sentence says what happened or what is
   true. Not what you did, not what you were asked, not what you are about to
   explain.
2. **Decisions and blockers before detail.** If something needs the
   researcher, it goes in the first three lines. Never bury a blocker under a
   summary of successful work.
3. **Complete sentences only.** One sentence carries one or two related facts,
   with complete grammar. When a sentence grows too long, split it into two
   complete sentences — never shorten it by dropping the subject, the verb, or
   the context.
4. **Each sentence carries its own context.** Repeat the noun rather than
   pointing at it with a bare "it", "this", or "the grid" when the referent is
   more than a sentence or two away.
5. **Cut details, never words.** The only permitted way to shorten a response
   is to leave out a detail that does not change what the reader will decide
   or do. A detail that stays gets full sentences.
6. **One small table beats a repeated comparison.** Three or more parallel
   items — arms, options, files, verdicts — become a table. Two items stay
   prose. Prose around the table explains it in complete sentences.
7. **No preamble, no recap of the request, no closing summary of the summary.**
8. **Name the exact path, number, or identifier.** "The config" is not a
   reference; `configs/incumbent.json` is.
9. **Say plainly when something failed, was skipped, or is unknown.** Hedged
   reporting of a failure is worse than the failure.

## Illustrative tables

A run matrix, a wave schedule or a list of arms is hard to hold in the head as
prose. Show the shape instead. Whenever you write about an experiment that has
**not produced output yet**, or explain one to somebody who has not seen its
output, include a worked table in the exact shape the real output will take.

Four rules, and the first is not optional.

1. **Mark provenance inside the table.** Real values plain, invented values in
   `[square brackets]`, and one legend line directly above the table saying
   which is which. A table that a reader could mistake for data is worse than
   no table.
2. **Use real values wherever any exist.** Pull them from the records, the
   logs or the plan. Invent only the cells that genuinely have no measurement
   yet. A table of real anchors with a few bracketed gaps teaches far more
   than a table of round numbers, and it shows the reader exactly what is
   still missing.
3. **Use the real field names.** Take the column headings from the artifact
   the run actually writes — the keys in its `results.json`, the columns of
   its metrics file — not from names invented for the explanation.
4. **The table shows the shape, never a prediction.** Say so in the legend if
   there is any chance of confusion. Bracketed values are placeholders for
   cells, not forecasts of what those cells will contain.

State what the table makes visible once it is drawn: which rows are fixed by
construction, which column carries the comparison, which cells cannot be
filled yet and what has to happen first. Write those statements as complete
sentences under the same register rules as everything else.

**Never put an illustrative table in a durable results record.** Records under
a results path hold measurements only. The prohibition is owned by
`experiment-record` and repeated here because this section is what would
otherwise invite the mistake.

## What this does not cover

- Code, comments, docstrings, and diffs — `code-readability` owns those.
- The *shape* of a durable record under `plan_docs/` — the record templates
  own that. The prose inside the record is still governed by these rules.
- Mathematics — the repository's math skill owns symbol and shape definitions.

## Applying it

Read this before writing, not after drafting. The rules cost nothing when
applied from the start and require a rewrite when applied late.
