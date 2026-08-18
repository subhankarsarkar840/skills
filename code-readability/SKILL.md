---
name: code-readability
description: The maintainer's mandatory readability contract for any code you write or change, in any language — hard rules on naming, statement density, function size, tensor shape comments, return shapes, and the required plain-English comprehension report at the end of a coding task. Use before writing, editing, refactoring, or reviewing code, and before reporting a finished coding task.
allowed-tools: [Read, Grep, Glob]
---

# Code readability contract (mandatory)

The maintainer reads code slowly. Every line is optimized for a first-time
reader. Cleverness and compactness are defects, not skills. When a clearer
version needs 3x more lines, write the 3x version. Fewer lines never beats
clearer lines.

Scope: new and modified code. Trainers and scripts belonging to completed,
documented experiments are historical snapshots — apply requested fixes
surgically, do not refactor them to this standard unasked. PBS, tmux, and sweep
scripts may stay linear and are exempt from the function-length, entry-point,
and dataclass requirements only — naming, one-command-per-line, comments,
safety, and no-duplication still apply.

## Before coding

1. Inspect the existing execution path and identify the canonical implementation.
2. Choose the smallest direct design that solves the request.
3. Do not copy an existing trainer, model, or pipeline to make a variant. Reuse
   the shared behavior and isolate only the true difference.
4. State assumptions. If several interpretations exist, present them rather than
   picking silently. If a simpler approach exists, say so, and push back when
   warranted.
5. If something is unclear, stop and explain exactly what is unclear — do not
   guess and do not paper over it.
6. Present the recommended implementation **and how it will be verified** before
   starting. In autonomous mode, state both and continue rather than waiting.

## Simplicity first

Minimize conceptual complexity, not line count. Nothing speculative.

- No features beyond what was asked.
- No abstractions for single-use code.
- No "flexibility" or "configurability" that wasn't requested.
- No error handling for impossible scenarios.
- When two versions are equally readable, choose the shorter one. Otherwise
  choose the clearer, more explicit version.

The test question: would a senior engineer call this overcomplicated? If yes,
simplify before finishing.

## Hard rules

1. One statement per line. Never `a(); b(); c()`.
2. No ternary inside another expression. No nested ternaries. Use if/else blocks.
3. No comprehension with more than one `for` or with an `if/else` inside — write
   an explicit loop. This never means de-vectorizing numerical or tensor
   operations; keep those vectorized, with named intermediates and shape comments.
4. Descriptive names only: `global_outer_step` not `gol`, `checkpoint` not `ck`,
   `flip_statistics` not `fs`. Never abbreviated orchestration names like `ol`,
   `lv`, `rr`, `dat`, `gavg`. Single letters only for loop indices and standard
   math symbols, declared in a comment. Standard math names (`X_s`, `Y_s`,
   `theta`, `K`) are fine when meaning and shape are documented.
5. Max nesting depth 2 inside a function. Use early returns and guard clauses.
6. One function, one job, normally under 40 lines. Break long orchestration into
   helpers whose names narrate the steps in order.
7. No tricks: no bool-to-numeric coercion, no walrus, no clever chained indexing
   or broadcasting without a shape comment, no hidden mutation of caller-owned
   data. Explicit mutation of stateful objects (models, optimizers, schedulers,
   buffers, accumulators) is fine when the name or docstring makes it clear.
8. Return a small dict or dataclass, not a positional tuple of 3+ items, and
   never None-as-a-mode-switch.
9. Every non-obvious block gets a one-line plain-English comment. Explanatory
   comments are always welcome.
10. Comment the shape of every tensor you create: `# (M, n, 2)`.

## Structure

- Top-level entry points orchestrate only, and read like a short story:

  ```python
  configuration = parse_configuration()
  datasets = load_datasets(configuration)
  training_state = initialize_training(configuration, datasets)
  training_results = run_training(configuration, datasets, training_state)
  evaluation_results = evaluate_model(configuration, training_results)
  save_results(configuration, evaluation_results)
  ```

- Do not put algorithms, scheduling branches, checkpoint logic, evaluation, and
  serialization in one `main()`.
- Do not add logic to an already oversized function — extract it.
- Keep one authoritative implementation of each concept. No duplicate classes
  with the same name, no nearly identical trainers.
- Isolate experimental-mode decisions in named scheduling or strategy functions.
  Do not interleave mode branches inside the core training loop.
- Configuration and multi-field results are dataclasses or dicts, never long
  positional tuples or mutable argument namespaces.
- Comments explain current intent, invariants, shapes, or non-obvious reasoning.
  Plain English first, experiment IDs after. No speculative comments
  ("maybe change this threshold").

## Surgical changes

Every changed line traces directly to the request. Do not improve adjacent code,
comments, or formatting. Do not refactor what is not broken. Mention unrelated
dead code rather than deleting it. Remove only the imports and variables that
*your* change orphaned.

Where legacy style conflicts with this contract, the contract wins for the lines
you changed — and only those.

## Goal-driven execution

Turn the task into something verifiable, and state the plan before starting:

- "Add validation" → write tests for invalid inputs, then make them pass.
- "Fix the bug" → write a test that reproduces it, then make it pass.
- "Refactor X" → ensure tests pass before and after.

## Before finishing

1. Re-read your own diff against the hard rules and rewrite violations.
2. Run the smallest relevant tests. Run full training only when asked or when
   required to establish acceptance criteria. Obey the compute-node rules —
   see skill `pragya-compute`.
3. Delegate a read-only beginner-readability review to a subagent when available,
   and run a trusted code-simplifier on the changed files only.
4. Do not finish while the changed execution path cannot be explained linearly.

## Final chat response

In chat, never as a file in the repository. Do not create walkthrough,
readability-report, or implementation-summary files unless explicitly asked.

This report is prose, so skill `response-readability` governs how it is written —
including the tired-ADHD-reader target and the plain-Indian-English rule. Provide:

1. the outcome;
2. the code-reading order with file and line links;
3. one plain-English sentence per materially changed function;
4. the execution flow in plain English;
5. important inputs, outputs, and tensor shapes;
6. verification results;
7. anything that was not verified.
