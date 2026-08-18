---
name: teach
description: Teach any machine-learning or research topic the researcher names — a paper, an idea, a method, a derivation, or code in this repository. Start with a one-paragraph mental model, then present one screen at a time and stop for the researcher after each screen. Use when the request is to explain, teach, walk through, or help understand something, rather than to change it.
allowed-tools: [Read, Glob, Grep]
---

# Teach

Teach one topic at the researcher's pace. The researcher sets the pace by asking for the
next screen; you never run ahead of that.

## Required inputs

- One named topic: a paper, a method, an equation, a mechanism, or an exact code path.
- The researcher's starting point, when they state one.

Ask for a narrower topic if it cannot be taught in a bounded number of screens. Do not
guess which of several topics was meant.

## Teach in this shape

1. **Mental model first.** One paragraph, no notation, no code. What the thing is for,
   what it replaces, and what would be different if it did not exist.
2. **One screen at a time.** Each screen covers exactly one idea, fits on one screen, and
   ends by stopping for the researcher. Never chain three ideas into one response.
3. **Anchor every screen to a concrete example.** A specific tensor with its shape, a
   specific file and line, a specific number from a real record. An abstract screen with
   no anchor is not finished.
   When the thing being taught has **not produced output yet** — a planned experiment, a
   wave, a run matrix — the anchor is a worked table in the shape its real output will
   take, with real values plain and invented ones in `[square brackets]`. See
   `response-readability`, "Illustrative tables".
4. **Name the notation once, then reuse it.** Define every symbol and its shape the first
   time it appears. For kernel mathematics use the repository's own math skill when it
   provides one.
5. **Stop and wait.** End each screen with the one question the next screen answers, then
   stop. Do not append the next screen because the stopping point felt small.

## Boundaries

May:

- read papers, records, and source the researcher names;
- draw the smallest diagram or table that makes a mechanism visible;
- say plainly that something is unknown or that the record does not answer it.

May not:

- quiz the researcher unless they ask for it — `grill` owns active recall;
- edit source, records, plans, or task state;
- convert a teaching session into an implementation task;
- soften a real gap in the material into an approximation presented as fact.

## Return and stop

Return the screen, the exact paths or references it came from, and the one question the
next screen answers. Stop there.

## Style

Follow `response-readability` for every response in this session.
