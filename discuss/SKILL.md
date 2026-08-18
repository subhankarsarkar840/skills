---
name: discuss
description: Run a bounded, auditable deliberation between a Claude analyst and a GPT-5.6-sol analyst over one decision the researcher owns, then hand the researcher a one-screen digest and, after they rule, a decision-bound implementation brief. INVOKE ONLY WHEN THE RESEARCHER TYPES /discuss OR NAMES THIS SKILL. Never load it on your own initiative, never because a decision looks hard or expensive, and never as a substitute for going and checking the repository. Analysts may not invoke it recursively.
allowed-tools: [Read, Glob, Grep, Bash, Agent]
---

# /discuss

Two models from different families analyse one decision independently, criticise
each other's claims against evidence, and hand the researcher the disagreements.
**They deliberate. The researcher decides.** Nothing here chooses, implements, or
authorises anything.

The value comes from evidence, not from argument. A round in which neither
analyst checked anything new is a round that should not have happened.

## Suitability pre-check — run this before spawning anything

Answer all five. Any "no" means do not run the protocol.

1. Are there **two or more defensible options** still standing?
2. Has the **readily available evidence already been checked**? If a `grep`, a
   `git log`, or one command would settle it, go and run that instead. It is
   faster and it actually settles the matter.
3. Is the decision **expensive or impossible to reverse**?
4. Is this a **decision**, not a factual question, a bounded uncertainty, or an
   artifact checkpoint?
5. Is the decision **still open in the source material**? If a source path the
   analysts will read already prescribes the answer — a rule in the same
   `SKILL.md`, a resolved section of the plan doc, an `AGENTS.md` prohibition —
   then the deliberation only rediscovers it. Either remove the prescriptive
   path from the packet or pick a decision the sources genuinely leave open.

Route the "no" cases: a factual question → check the repository yourself; one
bounded uncertainty → a single `advisor` call; a plan, diff, or results
checkpoint → `review-gate`.

State the pre-check result in one line before proceeding.

**A calibration run is held to (5) harder, not more loosely.** A pilot whose
answer is already written in the packet tests the plumbing and tells you nothing
about decision quality — which is exactly what a pilot is for. Choose a decision
whose sources contain the evidence and not the verdict, and say in the pre-check
line which source was checked for prescription.

## Roles

| Role | Who | May |
| --- | --- | --- |
| Facilitator | the main agent | snapshot and extend evidence, spawn analysts, save round files, merge ledgers, broker PBS queries, write the digest map, the digest and the brief |
| Claude analyst | a fresh `Explore` subagent | read and investigate, return a round file as JSON |
| GPT analyst | `scripts/launch_gpt_analyst.sh` | read and investigate inside `review_sandbox.sh readonly`, return a round file as JSON |
| Decision owner | the researcher | rule |

**The facilitator is never an analyst.** It does not hold a position, argue for
one, or say which side was more persuasive. If the digest ever explains *why* one
side was more convincing, the separation has failed. Nor does it adjudicate: when
the analysts recommend different options, both recommendations go to the
researcher under their own names and the fork stays open.

**The facilitator is the only writer.** Neither analyst writes anything, and the
facilitator writes only inside a deliberation directory made with
`scripts/deliberation_dir.sh new`. Never place it inside the repository: its files
would be untracked changes and the snapshot would report drift the deliberation
caused itself.

This skill is **Claude-only in function**: it spawns an `Explore` subagent and
declares `allowed-tools`, neither of which exists outside Claude Code. The
symlink mirror still lists the directory in every agent's skills directory, so
Codex or Kimi may see the name — an agent that cannot spawn the analysts must
not attempt the protocol.

## The protocol

```text
/discuss <decision> <source paths>
  → suitability pre-check
  → deliberation directory + evidence snapshot
  → R1  two sealed independent assessments
  → merge into one shared ledger (concatenate, never deduplicate)
  → extend the snapshot with every newly cited path
  → R2  cross-critique and evidence requests
  → R3  final revisions and explicit concessions
  → optional targeted R4, only if the researcher asks
  → mechanical minutes + one-screen digest + digest map
  → the researcher rules
  → /discuss record
  → implementation brief
  → implementation only after separate explicit authorisation
```

**Rounds 1 to the digest are one unbroken turn.** The facilitator does not end
its turn to announce that a round is starting, and never asks the researcher
whether to keep going: a protocol that needs "are you watching?" to reach round 2
is not automatic. Report once, at the digest. If the turn is interrupted anyway,
`scripts/deliberation_dir.sh current` gives the deliberation directory back and
the round files in it say where the protocol stopped — resume from there rather
than restarting.

### Evidence snapshot

Make the deliberation directory with `scripts/deliberation_dir.sh new`, which
places it outside every repository and records its path so a later turn can find
it again.

Run `scripts/evidence_snapshot.sh capture` before round 1 and `compare` before
writing the digest. If a source path changed mid-deliberation, mark every claim
resting on it `INVALIDATED` and say so in the digest. Do not quietly re-run.

**The snapshot must cover what the analysts actually read, not what the
researcher listed.** Analysts cite files well outside the source paths, and in an
untracked or ignored tree a change to one of those moves neither HEAD nor the
git-status digest, so the compare would report "no drift" over a claim whose
evidence had shifted. After every merge, feed the ledger's `cited_paths` to
`scripts/evidence_snapshot.sh extend`. Prefer extending with the enclosing
directory when the analysts are working through a package: a directory digest
catches a file appearing or vanishing, a file digest cannot.

A path added by `extend` is digested when it is added, so it is watched from that
round on and not retroactively. Say so in the digest if a late-cited path carries
a decisive claim.

### Round 1 — sealed

Both analysts receive the **same packet**: the decision sentence and the source
paths. Not a summary — whoever curates a summary has already framed the argument.
Each returns a round file as JSON with no knowledge of the other's, whichever
finishes first, and the facilitator saves it with `scripts/save_round_file.sh`.

### The merge

`scripts/merge_ledgers.sh` concatenates the round files and assigns stable IDs in
per-analyst namespaces (`C-A-*` Claude, `C-G-*` GPT). It **does not
deduplicate**: deciding two differently-worded claims are the same claim is a
judgment, and judgments belong to analysts, on the record. If two claims are the
same, an analyst says so in R2 by linking the IDs.

The ledger keeps every round file verbatim under `rounds` alongside the
ID-assigned index, so a recommendation, an evidence request, or a final statement
cannot be lost by a flattening bug. It also rejects a file whose contents
disagree with its name, a repeated sequence, a reference to a claim nobody made,
and a concession to the conceder's own claim.

IDs never renumber. New claims in later rounds get appended IDs.

### Round 2 — cross-critique

Each analyst receives the shared ledger and attacks it: unsupported assertions,
missed evidence, tradeoffs the other ignored. Evidence requests go through the
broker (below).

### Round 3 — final revision

Each analyst states, per claim it moved on, **what it conceded and to which
argument**. Silent absorption is not a concession. Then: final recommendation,
and what it still disputes.

### Stopping

Stop at the **earlier** of:

- a round that adds no decision-relevant evidence and moves no position;
- the end of round 3.

Round 4 happens only when the researcher asks for it by name, and is targeted
evidence resolution on named claim IDs — never another general argument.

## The broker

The GPT analyst runs inside bubblewrap `readonly`, and `qstat` authenticates
through a setuid helper that an unprivileged user namespace ignores. **PBS is the
only thing an analyst genuinely cannot reach**, so it is the only thing
`scripts/broker.sh` will run — the allowlist is one command long.

Nothing else belongs there. Both analysts read the repository inside their own
containment; routing a `git`, `cat`, or `grep` through the broker would add no
capability and would open a door onto the raw host through the one path nobody
is sandboxing. If an analyst asks for a non-PBS command, refuse it and say so in
the digest rather than widening the allowlist.

Each brokered query is recorded as JSON in `<deliberation>/brokered/` and folded
into the ledger. Both analysts see the command and its unedited output.

**Every PBS query in the deliberation goes through the broker, the facilitator's
own included.** A `qstat` the facilitator runs in its own shell and passes to an
analyst produces a claim resting on evidence the ledger does not contain: the
researcher reads "0 brokered commands" beside a claim that came from one, and
nobody can re-run the query later. The merge refuses a claim whose `basis` names
`qstat`, `qselect`, `qmgr`, `pbsnodes`, or `tracejob` with no matching brokered
record, so this fails loudly rather than quietly.

**Nothing mutates during deliberation** — no edits, no `qsub`, no `qdel`, no
external messages, no commits.

One honest asymmetry: the GPT analyst's containment is enforced by the sandbox,
the Claude analyst's by its tool set and these instructions. The `Explore`
subagent has no `Write` or `Edit` and is never asked to create a file, but `Bash`
could still write one. Treat the Claude analyst as instruction-bound, not
sandbox-bound, and never let it run the protocol's only check on anything that
matters.

## Effort

`low`, `medium`, or `high`. **`xhigh`, `max`, and `ultra` are never permitted** —
`advisor` refuses to launch there and this skill inherits that ban outright. A
question that seems to need more depth needs narrowing instead.

**The researcher's tier is a ceiling, not a suggestion.** If they said "low
effort", every round runs at `low`; a facilitator that quietly spends `medium`
because the decision looks hard has overridden a cost decision that was not its
own. Spending above the stated tier needs the researcher to approve it first —
say what the extra tier buys, in one line, and wait. With no tier stated, run
`medium` and say so.

## Output — two stages

**Stage 1 is for the researcher.** One screen, plain language, at most three
surfaced questions ordered by cost of being wrong, every question answerable
without opening the ledger. The full ledger is preserved but stays hidden unless
asked for. Format and rules: [formats.md](references/formats.md).

**250 words is a hard cap**, postscript included, and
`scripts/check_digest.sh` enforces it along with the fork cap, the ban on text
after `REPLY WITH`, and the label map. Run it before showing the digest. A digest
that fails the check gets cut, not explained. A fork whose cost of being wrong is
small does not get surfaced at all — it goes in the overflow line, where the
researcher can still call for it.

**The facilitator does not adjudicate.** Each surfaced fork shows what each
analyst recommended, under its own name. A `Recommended:` line may appear only
when the facilitator is not choosing: `Recommended (both agree): A` when the
analysts landed in the same place, or `Recommended (safety rule <name>): A` when
a rule written before this deliberation settles it. Where they disagreed, the
digest shows the disagreement and stops. If a digest ever says which analyst was
more persuasive, the separation has failed.

**Silence is not consent.** No reply means no decision and no implementation.
`use defaults` is an explicit approval the researcher types.

Capping what is *surfaced* must never cap what is *recorded*. If more than three
forks exist, the digest carries the overflow line.

**Every `[D1]` and `[A1]` label is written to `<deliberation>/digest_map.json`**
before the digest is shown, mapping each label to the ledger claim IDs behind it.
Without that file the labels live only in the chat, and `/discuss continue D1`
in a later session is guesswork. `check_digest.sh` refuses a digest with a label
the map does not carry, or a map citing a claim the ledger does not.

**Stage 2 is for the implementer**, written only after the researcher rules:
their decisions as hard constraints, in-scope and out-of-scope work, ordered
steps, acceptance tests, drift checks, rollback. Complete, not padded — extra
length creates ambiguity and wastes context.

## Commands

| Command | Does |
| --- | --- |
| `/discuss start <decision> <paths>` | the three-round protocol above |
| `/discuss continue <digest labels, claim IDs, or question>` | targeted reopening; resolve the directory with `deliberation_dir.sh current` and the labels through its `digest_map.json` — never from chat memory |
| `/discuss record <ruling and rationale>` | writes the ruling under `plan_docs/`, including when the researcher rejects the analysts' consensus |

## Hard rules

- Explicit invocation only. Never automatic, never offered.
- The decision must not already be answered by the material in the packet.
- Same packet to both analysts; round 1 sealed.
- Evidence citations required for every factual claim.
- Every PBS query goes through the broker, including the facilitator's own.
- The snapshot covers every cited path, not only the listed ones.
- Rounds through the digest run in one turn; the researcher is not asked to
  keep the protocol moving.
- The facilitator never picks between analysts' recommendations.
- The researcher's effort tier is a ceiling; going above it needs their approval.
- No forced consensus. A minority position is never erased by agreement.
- Consensus is weak evidence — both analysts share training data and can be
  wrong the same way. The digest's "neither checked" line is the safety net.
- The researcher authorises implementation separately from the ruling.
- Analysts may not invoke `/discuss`, spawn further analysts, or recurse.
