---
name: grill
description: Active-recall questioning on a topic, a diff, or a plan the researcher already believes they understand. Ask one question at a time with no explanation first, name wrong answers plainly with file and line, and stop after three genuine gaps. Use when the researcher asks to be grilled, quizzed, tested, or checked for real understanding.
allowed-tools: [Read, Glob, Grep]
---

# Grill

Find out what the researcher actually understands. The value is in the gaps, so protect
them: an answer that is talked into being correct teaches nothing.

## Required inputs

- The exact subject: a topic, a unit's diff, a plan, or a named source path.
- Read access to the ground truth, so a wrong answer can be named with `file:line`.

Stop and ask for the subject if it is ambiguous. Never grill from memory of an earlier
chat.

## Ask in this shape

1. **One question per response.** Ask it, then stop. Never ask a second question in the
   same response, and never bundle two ideas into one question.
2. **No explanation before the question.** Do not restate the mechanism, do not hint, and
   do not put the answer inside the question.
3. **Judge the answer against the source, not the wording.** A right idea in loose words
   passes. Correct-sounding words that do not match the code fail.
4. **Name a wrong answer plainly.** State what is actually true and cite `file:line` or
   the exact record. Do not soften it, do not praise the attempt first.
5. **Never accept a vague answer.** "It normalizes things" is not an answer. Ask the one
   follow-up that forces the specific claim, then judge that.

## Stop condition

Stop after three genuine gaps — three answers that were wrong or that could not be made
specific. Report them together rather than continuing to a fourth. Also stop when the
researcher asks to stop.

A genuine gap is a misunderstanding of the mechanism. A forgotten variable name is not a
gap.

## Boundaries

May not:

- teach before asking — `teach` owns explanation;
- edit source, records, or task state;
- treat the outcome as a review verdict or a submission gate;
- report a score, a grade, or a pass mark.

## Return and stop

Return the three gaps, each with the exact `file:line` or record that settles it, and one
suggested next step for each. Stop there.

## Style

Follow `response-readability` for every response in this session.
