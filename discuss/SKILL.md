---
name: discuss
description: Run a bounded, auditable deliberation between a Claude Opus analyst and a gpt-6-astra analyst over one decision the researcher owns, then hand the researcher a one-screen digest and, after they rule, a decision-bound implementation brief. Works from any main agent (Claude, codex, kimi), because both analysts start through one shell launcher. INVOKE ONLY WHEN THE RESEARCHER TYPES /discuss OR NAMES THIS SKILL. Never load it on your own initiative, never because a decision looks hard or expensive, and never as a substitute for going and checking the repository. Analysts may not invoke it recursively.
allowed-tools: [Read, Glob, Grep, Bash]
---

# discuss

Two models from different families analyse one decision independently, criticise
each other's claims against evidence, and hand the researcher the disagreements.
**They deliberate. The researcher decides.** Nothing here chooses, implements, or
authorises anything.

The value comes from evidence, not from argument. A round in which neither
analyst checked anything new is a round that should not have happened.

**This file is written for any main agent.** Every step is a shell command, so a
Claude, codex or kimi session follows the same text. Run every command from the
root of the repository under deliberation. Write `D=~/skills/discuss/scripts`
for the script directory.

## Suitability pre-check — run this before starting anything

Answer all five. Any "no" means do not run the protocol.

1. Are there **two or more defensible options** still standing?
2. Has the **readily available evidence already been checked**? If a `grep`, a
   `git log`, or one command would settle it, run that instead. It is faster
   and it actually settles the matter.
3. Is the decision **expensive or impossible to reverse**?
4. Is this a **decision**, not a factual question, a bounded uncertainty, or an
   artifact checkpoint?
5. Is the decision **still open in the source material**? If a source path the
   analysts will read already prescribes the answer — a rule in the same
   `SKILL.md`, a resolved section of the plan doc, an `AGENTS.md` prohibition —
then the deliberation only repeats an existing decision. Keep all applicable rules
   in the packet and choose a decision the sources genuinely leave open.

Route the "no" cases: a factual question → check the repository yourself; one
bounded uncertainty → a single `advisor` consultation; a plan, diff, or results
checkpoint → report that this is outside deliberation. Invoke `review-gate` only if
the researcher separately requested that gate; do not offer or start it automatically.

State the pre-check result in one line before proceeding.

**A calibration run is held to (5) more strictly, not less.** A pilot whose
answer is already written in the packet tests the plumbing and tells you nothing
about decision quality. Choose a decision whose sources contain the evidence and
not the verdict, and say in the pre-check line which source was checked for
prescription.

## Roles

| Role | Who | May |
| --- | --- | --- |
| Facilitator | the main agent, of any family | make the deliberation directory, snapshot and extend evidence, start the analysts, merge ledgers, write the digest map, the digest and the brief |
| Claude analyst | `launch_analyst.sh claude`, Claude Opus | read the whole repository, write inside its own work directory, submit its own PBS diagnostics, return a round file as JSON |
| GPT analyst | `launch_analyst.sh gpt`, gpt-6-astra | the same as the Claude analyst |
| Decision owner | the researcher | rule |

Kimi is not an analyst. The roster is exactly these two families.

**The facilitator is never an analyst.** It does not hold a position, argue for
one, or say which side was more persuasive. If the digest ever explains *why* one
side was more convincing, the separation has failed. Nor does it adjudicate: when
the analysts recommend different options, both recommendations go to the
researcher under their own names and the fork stays open. This holds even when
the facilitator belongs to the same family as one analyst.

**Neither analyst writes its own round file.** Each returns its round file as
JSON text, and `launch_analyst.sh` saves it. That way the ledger never holds a
file an analyst could still change after its round ended.

## Access and containment

Both analysts start through `~/skills/review-gate/scripts/run_reviewer.sh` in its
`explore` pass, the same access a review-gate reviewer has during exploration.

| Analyst | How it runs | What stops a login-node job |
| --- | --- | --- |
| Claude | `claude -p` in auto permission mode, all tools | the login-node guard hook, and the Python stubs first on `PATH` |
| GPT | `codex exec --dangerously-bypass-approvals-and-sandbox` | the Python stubs only |

Full access is needed for one reason: PBS. `qstat` and `qsub` fail inside
bubblewrap and inside the codex `workspace-write` sandbox (verified 2026-10-18 on
`login03`), so an analyst that must run a diagnostic cannot be sandboxed.

What the analysts may write, and what they may not:

- **May write** only inside `<deliberation>/work/<analyst>/`: diagnostic scripts,
  PBS job scripts and their output, and saved command output.
- **May not** edit the repository, `~/skills`, any dotfile, or the other
  analyst's work directory; may not `qdel`, commit, push, or send any message.
- **Diagnostics** follow "Running a diagnostic" in
  `~/skills/review-gate/references/safety.md`, with the job name prefix
  `dis_<analyst>_` instead of `rev_<reviewer>_`, and skill `pragya-compute` for
  the queue and the job script.

What this containment really is, stated plainly:

- **The repository is protected by detection, not prevention.** The evidence
  snapshot below is the detection. A change to the repository during a round
  invalidates every claim resting on the changed path.
- **A write outside the repository is not detected at all.** Only the analyst's
  instructions prevent it.
- **The Python stubs stop a careless `python3`, not `/usr/bin/python3`.** The GPT
  analyst has no other protection against the login-node rule.
- **Round 1 is sealed by instruction only.** Both analysts can read the whole
  filesystem, so nothing physically stops one from reading the other's work
  directory while both run.

## The protocol

```text
discuss start <decision> <source paths>
  → suitability pre-check
  → deliberation directory + evidence snapshot
  → R1  two sealed independent assessments, run in parallel
  → merge into one shared ledger (concatenate, never deduplicate)
  → extend the snapshot with every newly cited path, then compare
  → R2  cross-critique, with new diagnostics where they settle a claim
  → R3  final revisions and explicit concessions
  → optional targeted R4, only if the researcher asks
  → mechanical minutes + one-screen digest + digest map
  → the researcher rules
  → discuss record
  → implementation brief
  → implementation only after separate explicit authorisation
```

**Rounds 1 to the digest are one unbroken turn.** The facilitator does not end
its turn to announce that a round is starting, and never asks the researcher
whether to continue: a protocol that needs the researcher's attention to reach
round 2 is not automatic. Report once, at the digest. If the turn is interrupted
anyway, `$D/deliberation_dir.sh current` gives the deliberation directory back
and the round files in it say where the protocol stopped — resume from there
rather than restarting.

### Commands, round by round

```bash
DIR=$(bash $D/deliberation_dir.sh new)
bash $D/evidence_snapshot.sh capture "$PWD" "$DIR/snapshot.json" <source paths...>

# Round N: write the packet (references/roles.md), then start both analysts.
bash $D/launch_analyst.sh claude "$DIR/packet_rN_claude.md" "$DIR/roundN_claude.json" <effort> &
bash $D/launch_analyst.sh gpt    "$DIR/packet_rN_gpt.md"    "$DIR/roundN_gpt.json"    <effort> &
wait

bash $D/merge_ledgers.sh "$DIR" "<decision sentence>" "$DIR/snapshot.json" "$DIR/ledger.json"
bash $D/evidence_snapshot.sh extend "$PWD" "$DIR/snapshot.json" $(jq -r '.cited_paths[]' "$DIR/ledger.json")
bash $D/evidence_snapshot.sh compare "$PWD" "$DIR/snapshot.json"
```

Both analysts of one round run in parallel and the facilitator waits for both.
An analyst's run may take up to 30 minutes, because it may wait for its own
diagnostic job.

If an analyst fails, retry it once. If it fails again, or reports a quota or
rate-limit message, continue with the other analyst and say so in the digest:
a one-analyst deliberation is weaker and must be marked as such. The failure
table in `~/skills/review-gate/references/safety.md` applies unchanged.

### Evidence snapshot

`deliberation_dir.sh new` makes the directory under `~/scratch/discuss/`,
outside every repository and readable from every login node and compute node,
and records it in a pointer file kept per repository.

Run `evidence_snapshot.sh capture` before round 1, and `compare` after **every**
round, not only before the digest. The analysts have write access, so a change
to the repository during a round may be theirs. When `compare` reports drift:

- mark every claim resting on a drifted path `INVALIDATED`;
- show the drift in the digest, with `git status` and `git diff --stat`, and say
  that an analyst may have caused it;
- never revert the change yourself, and never quietly re-run the round.

**The snapshot must cover what the analysts actually read, not what the
researcher listed.** After every merge, feed the ledger's `cited_paths` to
`evidence_snapshot.sh extend`. Prefer the enclosing directory when the analysts
are working through a package: a directory digest catches a file appearing or
vanishing, a file digest cannot. A path added by `extend` is watched from that
round on and not retroactively; say so in the digest if a late-cited path
carries a decisive claim.

### Round 1 — sealed

Both analysts receive the **same packet**: the decision sentence and the source
paths. Not a summary — whoever writes a summary has already framed the argument.
Each returns a round file with no knowledge of the other's.

### The merge

`merge_ledgers.sh` concatenates the round files and assigns stable IDs in
per-analyst namespaces (`C-A-*` Claude, `C-G-*` GPT). It **does not
deduplicate**: deciding that two differently worded claims are the same claim is
a judgment, and judgments belong to analysts, on the record. If two claims are
the same, an analyst says so in round 2 by linking the IDs.

The ledger keeps every round file verbatim under `rounds` alongside the
ID-assigned index. It rejects a file whose contents disagree with its name, a
repeated sequence, a reference to a claim nobody made, a concession to the
conceder's own claim, and a claim resting on a PBS command whose output is not
saved in that analyst's own work directory.

IDs never renumber. New claims in later rounds get appended IDs.

### Round 2 — cross-critique

Each analyst receives the shared ledger and attacks it: unsupported assertions,
missed evidence, tradeoffs the other ignored. An analyst may write and submit a
diagnostic when the diagnostic settles a disputed claim, and may read the other
analyst's saved outputs from this round on.

### Round 3 — final revision

Each analyst states, for each claim it moved on, **what it conceded and to which
argument**. Silent absorption is not a concession. Then it gives its final
recommendation, and what it still disputes.

### Stopping

Stop at the **earlier** of:

- a round that adds no decision-relevant evidence and moves no position;
- the end of round 3.

Round 4 happens only when the researcher asks for it by name, and is targeted
evidence resolution on named claim IDs — never another general argument.

## PBS evidence

Each analyst runs its own PBS commands. A PBS answer changes from minute to
minute and cannot be re-run later, so **every PBS output an analyst relies on
is saved** in `<deliberation>/work/<analyst>/` and the claim's `basis` names
both the command and that file. The merge refuses a claim whose `basis` starts
with `qstat`, `qselect`, `qmgr`, `pbsnodes` or `tracejob` and names no file in
the claiming analyst's own work directory.

The facilitator runs no PBS query on an analyst's behalf and passes no `qstat`
output into a packet. A packet that carries the facilitator's own query creates
evidence that no analyst saved and nobody can check.

**Analyst jobs compete with experiments** for the per-user job limit. Each
analyst checks `qstat -u $USER` before it submits, and near the limit it records
the check under `checks_not_run` instead of submitting.

## Effort

`low`, `medium`, or `high`. **`xhigh`, `max`, and `ultra` are never permitted**;
`run_reviewer.sh` refuses them. A question that seems to need more depth needs
narrowing instead.

**The researcher's tier is a ceiling, not a suggestion.** If they said "low
effort", every round runs at `low`; a facilitator that quietly spends `medium`
because the decision looks hard has overridden a cost decision that was not its
own. Spending above the stated tier needs the researcher's approval first — say
in one line what the extra tier buys, and wait. With no tier stated, run
`medium` and say so.

## Output — two stages

**Stage 1 is for the researcher.** One screen, plain language, at most three
surfaced questions ordered by cost of being wrong, every question answerable
without opening the ledger. The full ledger is preserved but stays hidden unless
asked for. Format and rules: [formats.md](references/formats.md).

**250 words is a hard limit**, postscript included, and `check_digest.sh`
enforces it along with the fork limit, the ban on text after `REPLY WITH`, and
the label map. Run it before showing the digest. A digest that fails the check
is shortened, not explained. A fork whose cost of being wrong is small does not
get surfaced at all — it goes in the overflow line, where the researcher can
still ask for it.

**The facilitator does not adjudicate.** Each surfaced fork shows what each
analyst recommended, under its own name. A `Recommended:` line may appear only
when the facilitator is not choosing: `Recommended (both agree): A` when the
analysts reached the same place, or `Recommended (safety rule <name>): A` when a
rule written before this deliberation settles it. Where they disagreed, the
digest shows the disagreement and stops.

**Silence is not consent.** No reply means no decision and no implementation.
`use defaults` is an explicit approval the researcher types.

Limiting what is *surfaced* must never limit what is *recorded*. If more than
three forks exist, the digest carries the overflow line.

**Every `[D1]` and `[A1]` label is written to `<deliberation>/digest_map.json`**
before the digest is shown, mapping each label to the ledger claim IDs behind it.
Without that file the labels live only in the chat, and `discuss continue D1` in
a later session is guesswork. `check_digest.sh` refuses a digest with a label the
map does not carry, or a map citing a claim the ledger does not.

**Stage 2 is for the implementer**, written only after the researcher rules:
their decisions as hard constraints, in-scope and out-of-scope work, ordered
steps, acceptance tests, drift checks, rollback. Complete, not padded — extra
length creates ambiguity and wastes context.

## Commands

The researcher starts these by typing `/discuss <command>` in Claude Code, or by
naming the skill and the command in any other agent.

| Command | Does |
| --- | --- |
| `start <decision> <paths>` | the three-round protocol above |
| `continue <digest labels, claim IDs, or question>` | targeted reopening; find the directory with `deliberation_dir.sh current` (or `list`) and the labels through its `digest_map.json` — never from chat memory |
| `record <ruling and rationale>` | writes the ruling into the repository's decision ledger (below), including when the researcher rejects the analysts' consensus |

**Where `record` writes.** Use the ledger the repository's `AGENTS.md` names for
decisions on a problem. In `pipe_project` that is the thread file of the problem
in `<track>/track_info/threads/`. If the repository names no such ledger, write
`plan_docs/discussions/<topic>_YYYY_MM_DD.md`. The record carries the decision
sentence, the ruling and its rationale, both final recommendations verbatim, the
snapshot `HEAD`, any drift reported, and the deliberation directory path. The
deliberation directory stays in `~/scratch/discuss/` as the raw record.

**How a ruling reaches a research unit.** The ruling and the brief change no unit
record by themselves. Inside `research-workflow`, the brief enters by one of two
routes, and the researcher chooses which: a plan amendment of the live unit
(route 5), or Stage A of a new unit (route 9) whose `origin` names the discussion
record.

## Hard rules

- Explicit invocation only. Never automatic, never offered.
- The decision must not already be answered by the material in the packet.
- Same packet to both analysts; round 1 sealed.
- Evidence citations required for every factual claim.
- Every PBS output a claim relies on is saved in the analyst's own work directory.
- Analysts write only inside their own work directory.
- The snapshot covers every cited path and is compared after every round.
- Rounds through the digest run in one turn; the researcher is not asked to
  keep the protocol moving.
- The facilitator never picks between the analysts' recommendations.
- The researcher's effort tier is a ceiling; going above it needs their approval.
- No forced consensus. A minority position is never erased by agreement.
- Consensus is weak evidence — both analysts share training data and can be
  wrong the same way. The digest's "neither checked" line is the safety net.
- The researcher authorises implementation separately from the ruling.
- Analysts may not invoke this skill, start further analysts, or recurse.
