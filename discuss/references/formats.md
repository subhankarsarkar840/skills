# Formats

Four artifacts: the round file each analyst returns, the merged ledger the
facilitator builds from them, the digest map that survives the chat, and the
two-stage output.

Everything lives in one deliberation directory made with
`scripts/deliberation_dir.sh new`, under `~/scratch/discuss/`. The directory must
be outside every repository — inside one, its files are untracked changes and
`evidence_snapshot.sh compare` reports drift the deliberation caused itself.
`merge_ledgers.sh` refuses a directory inside a git work tree. The script also
writes the directory's path into a pointer file kept per repository under
`~/scratch/discuss/pointers/`, which is how `deliberation_dir.sh current` finds a
deliberation again after an interrupted turn, a new session, or a move to
another login node.

```text
~/scratch/discuss/<repository>_<YYYYMMDD_HHMMSS>_<random>/
  snapshot.json            evidence_snapshot.sh capture, extend
  packet_r<N>_<analyst>.md the packet each analyst received
  round<N>_<analyst>.json  saved by launch_analyst.sh
  ledger.json              merge_ledgers.sh
  digest.md, digest_map.json
  work/claude/, work/gpt/  each analyst's diagnostics and saved outputs
```

## Round file

One JSON object per analyst per round. The analyst **returns** it as its whole
answer; `launch_analyst.sh` saves it with `save_round_file.sh` as
`round<N>_<analyst>.json`, where `<analyst>` is `claude` or `gpt`. The filename
and the `analyst` and `round` fields must agree, and the merge rejects a file
where they do not.

```json
{
  "analyst": "claude",
  "round": 1,
  "claims": [
    {
      "sequence": 1,
      "kind": "factual",
      "claim": "submit_run.sh never writes task.json.",
      "basis": "grep -n task_json_path scripts/lib/submit_validation.sh — reads only",
      "confidence": "high"
    }
  ],
  "responses": [],
  "checks_not_run": [],
  "cited_paths": ["/abs/path/scripts/lib/submit_validation.sh"],
  "recommendation": "one sentence, or null in round 1"
}
```

- `kind` is `factual`, `judgment`, or `design`. Factual claims are settleable by
  evidence; judgment claims are not, and must never be reported as if they were.
- `basis` is a file path, a line reference, an exact command, or a saved output
  file. A factual claim with no basis is rejected at merge. A basis that starts
  with a PBS command (`qstat`, `qselect`, `qmgr`, `pbsnodes`, `tracejob`) is
  rejected unless it also names a file in the claiming analyst's own
  `work/<analyst>/` directory, because a PBS answer cannot be re-run later.
- `checks_not_run` lists checks the analyst wanted and could not run, each as
  `{"check": "...", "why": "..."}` — for example, a diagnostic not submitted
  because the account was near its job limit. These feed the digest's
  NEITHER CHECKED line.
- `cited_paths` lists every file or directory this round actually read, absolute.
  The facilitator feeds them to `evidence_snapshot.sh extend`, so a file outside
  the researcher's source paths is still watched for drift. The merge also
  harvests path-shaped tokens out of `basis`, so an omission is recoverable — but
  it is the analyst's job to fill this in.
- `sequence` is the analyst's own counter, unique within the file. It does
  **not** assign the public ID — the merge does that.

From round 2 on, `responses` carries one record per claim the analyst engages:

```json
{
  "id": "C-G-03",
  "position": "agree",
  "note": "one sentence",
  "conceded_to": "C-A-07",
  "new_basis": "qstat -Qf standard, saved at <deliberation>/work/claude/qstat_Qf_standard.txt"
}
```

`id` is the claim this response **engages**. `conceded_to` is the claim whose
argument **won**. They are usually the same ID — "you are right, C-G-03 stands" —
and differ when a claim falls to a different argument than the one it answered.

`position` is `agree`, `dispute`, `concede`, or `duplicate_of`. A `concede`
**must** name `conceded_to`, and it must be a claim by the *other* analyst:
conceding to your own claim is a restatement, not movement. Silent absorption is
not a concession. The merge rejects a `concede` with no `conceded_to`, a
`conceded_to` naming the conceder's own claim, and any `id` or `conceded_to`
that no claim in the ledger carries.

## Merged ledger

```json
{
  "schema_version": 3,
  "decision": "one sentence",
  "snapshot": { "...": "output of evidence_snapshot.sh capture" },
  "claims": [ { "id": "C-A-01", "analyst": "claude", "round": 1, "...": "..." } ],
  "responses": [ { "...": "..." } ],
  "rounds": [ { "...": "every round file, verbatim" } ],
  "cited_paths": ["/abs/path/scripts/lib/submit_validation.sh"]
}
```

Two views of the same deliberation, and both are required:

- `rounds` holds every round file **exactly as the analyst returned it**. It is
  the durable record — recommendations, checks not run, and final statements
  survive here even if a flattening bug loses them elsewhere.
- `claims` and `responses` are the ID-assigned index over `rounds`, and are what
  the digest and the analysts cite.

IDs are `C-A-<n>` for Claude and `C-G-<n>` for GPT, assigned by
(analyst, round, sequence) and **never renumbered**. Later rounds append;
nothing is rewritten.

`cited_paths` is the union of what the analysts declared and the path-shaped
tokens in their `basis` strings. It is what the snapshot is extended with, not a
decorative list.

## Digest map

`<deliberation>/digest_map.json`, written before the digest is shown. `[D1]` and
`[A1]` are chat labels and the chat does not survive; this file is what makes
`discuss continue D1` mean something in a later session.

```json
{
  "A1": ["C-A-03", "C-G-02"],
  "D1": ["C-A-07", "C-G-11"],
  "D2": ["C-G-05"]
}
```

Every label used in the digest is a key here, and every ID is one the ledger
carries. `scripts/check_digest.sh` refuses a digest that breaks either.

## Stage 1 — the human digest

One screen, **250 words maximum including any postscript**. This is an
accessibility requirement, not a style preference, and
`scripts/check_digest.sh DIGEST MAP LEDGER` enforces it before the digest is
shown.

```text
DECIDING
<one sentence>

BOTH AGREE
• <plain sentence>                                    [A1]
• <plain sentence>                                    [A2]

YOU NEED TO CHOOSE
1. <the fork, one sentence>                           [D1]
   A: <short option>
   B: <short option>
   Claude: A — <half a sentence>
   GPT: B — <half a sentence>
   Cost if wrong: <one sentence>

NEITHER CHECKED
• <important unknown, or "Nothing important">

REPOSITORY DRIFT
• <"None", or the drifted paths and the claims marked INVALIDATED>

<N further forks recorded, lower stakes — say "more">

REPLY WITH
• "use defaults"   • "1B"   • "explain D1"   • "discuss D1 more"   • "stop"
```

Rules:

- 250 words maximum, plain language, no preamble, no restating the question.
- At most **three** surfaced questions, ordered by **cost of being wrong**, and
  only ones whose cost is material. A low-stakes fork belongs in the overflow
  line even when there is room for it.
- Every question answerable without opening the ledger.
- Short references (`[D1]`, `[A2]`) in the digest; full claim IDs stay in the
  ledger and in the digest map.
- Limiting what is surfaced never limits what is recorded — if forks were held
  back, the overflow line is mandatory.
- The REPOSITORY DRIFT block is mandatory, because the analysts have write
  access. "None" is a valid entry only when every `compare` reported no drift.
- **Nothing after the `REPLY WITH` options.** No postscript, no caveat, no note
  on how the deliberation went. That space is where a facilitator's own view
  reappears, and the check refuses it.
- Each fork shows **both analysts' recommendations by name**. The facilitator
  prints a `Recommended` line only when it is not choosing:
  `Recommended (both agree): A`, or `Recommended (safety rule <name>): A` for a
  rule written before this deliberation. Where the analysts disagreed, the digest
  shows the disagreement and stops — choosing a side is the researcher's job.
- A recommendation never becomes a default that applies by silence. No reply
  means no decision and no implementation.

## Stage 2 — decision-bound implementation brief

Written only after the researcher rules. Optimised for the implementing agent,
complete, not padded.

```markdown
# <decision> — implementation brief

## Objective
## Researcher's decisions (hard constraints, not suggestions)
## Evidence snapshot (HEAD, source paths, hashes)
## In scope
## Out of scope
## Ordered steps
## Acceptance tests
## Safety and authorisation boundaries
## Drift checks
## Remaining assumptions
## Rollback
```

The out-of-scope section is not optional. It is what stops an implementer
quietly widening the work into the parts the researcher deliberately paused.
