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

**A question that fits on one screen gets one screen.** If the answer fits within the
screen limits of rule 3, give it in one response: the mental model in a short paragraph,
then the anchored answer. Show no route, no screen number, and no closing question. Use
the multi-screen shape below only when the answer cannot fit on one screen.

1. **Mental model first.** One paragraph, no notation, no tables, no code. What the thing
   is for, what it replaces, and what would be different if it did not exist. If the
   researcher stated a starting point, begin from it. If the topic concerns this
   repository, begin from what the repository already does. Otherwise begin from a
   familiar concrete example. Any example in the mental model is written in ordinary
   words; a worked table or code excerpt appears only on a later screen.
2. **Show the route once, then show the position on every screen.** After the mental
   model, list the screens as a numbered route of one-line titles. A larger topic should
   take 3 to 7 screens; a small question may take fewer. Begin every later screen with
   one line such as `Screen 3 of 5 — how the mask is built`. If the topic needs more
   than 7 screens, ask the researcher to narrow it.
3. **One screen at a time.** Each screen covers exactly one idea, and its first sentence
   states that idea. A screen holds about 25 lines of text at most, at most one table or
   diagram, and at most one code excerpt of 15 lines or fewer. The 25-line limit is a
   guide, because line wrapping differs between devices. Never chain two ideas into one
   response.
4. **Anchor every screen to a concrete example, and show the example before the rule.**
   A specific tensor with its shape, a specific file and line, a specific number from a
   real record. After the first sentence names the idea, show the example, then state
   the general rule that it illustrates. Carry **one running example** through the whole
   lesson; change it only when the new idea cannot be seen in it, and say so. When the
   topic concerns this repository, prefer an example from the repository over a
   textbook example. An abstract screen with no anchor is not finished.
   When the thing being taught has **not produced output yet** — a planned experiment, a
   wave, a run matrix — the anchor is a worked table in the shape its real output will
   take, with real values plain and invented ones in `[square brackets]`. See
   `response-readability`, "Illustrative tables".
5. **Name the notation once, then reuse it, and restate it in words.** Define every
   symbol and its shape the first time it appears. On every later screen that uses a
   symbol, restate its meaning in a few words at its first use on that screen, for
   example "`u` (the axial velocity, shape `[N]`)". Follow the "Math notation in chat"
   rule of the global contract. For kernel mathematics use the repository's own math
   skill when it provides one.
6. **Mark where each claim comes from.** A claim about code cites `path:line` from a file
   read in this session. A claim from a paper names the paper and section. A claim that
   is your own inference says "I infer" in the sentence. Never present an inference as
   something the code or the paper states.
7. **Stop and wait.** End each intermediate screen with the one question the next screen
   answers, then stop. Do not append the next screen because the stopping point felt
   small. End the final screen without inventing another question.
   A reply of only `c` means "continue": show the next screen on the route, with no
   comment on the reply.
   When the researcher asks a side question, answer that question before continuing.
   Keep the route at the same position, and resume the route only when the researcher
   asks to continue. If the side question reveals a missing prerequisite, revise the
   remaining route and explain the change.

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

Return the screen, the exact paths or references it came from, and, on an intermediate
screen, the one question the next screen answers. Stop there.

## Style

Follow `response-readability` for every response in this session.
