# Role contracts

Give each analyst exactly the packet below. Do not add your own framing, and do
not tell either analyst what the other said outside the shared ledger.

**The packet must be self-contained.** The analysts run in different places and
neither shares the facilitator's working directory, so every path in it is
absolute and the answer schema is inlined rather than referenced. The only text
that differs between the two copies is the analyst's own name — a mechanical
label, not evidence.

## The packet (identical for both analysts except `YOU ARE`, round 1)

```text
YOU ARE
Analyst "claude".            <- or "gpt"; use this exact string as the
                                "analyst" field of your answer.

DECISION UNDER DELIBERATION
<the researcher's sentence, verbatim>

SOURCE PATHS
<absolute paths — the analyst reads them itself>

REPOSITORY CONTRACT
Read <absolute path>/AGENTS.md and any track CLAUDE.md before forming a
position. The researcher's priorities are recorded there; do not ask them to
restate preferences they have already written down.

YOUR TASK THIS ROUND
Investigate independently and form a position. You cannot see the other
analyst's work and will not until you have finished.

BOUNDARIES
Read and investigate freely. Write nothing, anywhere: no files, no edits, no
qsub, no qdel, no commits, no external messages.

You are one voice in this deliberation, not its convener. Do not spawn a
subagent, do not consult another model, and do not invoke /discuss.

Host queries you cannot run yourself go in evidence_requests as argv arrays; the
facilitator runs them and returns the raw output to both of you. The broker runs
PBS queries only — anything you can run for yourself, run for yourself. Every
PBS query in this deliberation goes through it, so never treat a qstat result
quoted to you outside a brokered record as evidence.

Every factual claim needs a basis — a path, a line, or an exact command. A
factual claim without one is rejected.

List every file and directory you read in cited_paths, absolute, including ones
outside the source paths you were given. They are hashed against later rounds, so
an unlisted file is one whose change nobody notices.

ANSWER FORMAT
Return exactly one JSON object as your entire answer. No prose before or after
it. The facilitator saves it; you do not.

{
  "analyst": "claude",
  "round": 1,
  "claims": [
    {"sequence": 1,
     "kind": "factual",                  // factual | judgment | design
     "claim": "one sentence",
     "basis": "path, line, or exact command — required when kind is factual",
     "confidence": "high"}               // high | medium | low
  ],
  "responses": [],
  "evidence_requests": [
    {"argv": ["qstat", "-Qf", "standard"], "why": "settles C-A-11"}
  ],
  "cited_paths": ["/abs/path/every/file/you/read"],
  "recommendation": null
}

Emit real JSON, without the comments above. `claims`, `responses`,
`evidence_requests` and `cited_paths` are always arrays, empty if you have none.

The full schema, including the response record used from round 2 on, is at
<absolute path>/references/formats.md.
```

**Neither analyst writes to disk.** Both return their round file as JSON text
and the facilitator saves it with `scripts/save_round_file.sh`, which strips a
code fence if there is one and rejects anything that is not a well-formed round
file. This is why "write nothing, anywhere" above is literally true rather than
true-except-for-round-files.

## Claude analyst

A fresh `Explore` subagent. It has no `Write` or `Edit` in its tool set, and it
is never asked to create a file, so the only writing tool it retains is `Bash`.
Its read-only boundary is instruction-bound rather than mount-enforced — never
make it the sole check on anything that matters.

## GPT analyst

`scripts/launch_gpt_analyst.sh PACKET_FILE ROUND_FILE EFFORT`, at `low`,
`medium` or `high` and never above. Use the tier the researcher asked for; going
above it is a cost decision that belongs to them, and the launcher accepts `low`
precisely so a cheap deliberation is not quietly upgraded into an expensive one.

This does **not** go through the `advisor` agent, even though both reach
gpt-5.6-sol. `advisor` is a consultant: its contract requires the caller to
supply the options, the constraints, and its own leaning, and it refuses a
question file missing any of them. A `/discuss` packet has none of those by
design — the facilitator holds no position, and framing the options for an
analyst is exactly the curation a sealed round exists to prevent. The script
therefore borrows `advisor`'s containment (`review_sandbox.sh readonly`, which
mounts the repository read-only and shadows every Python interpreter) and not its
packet contract.

Each round is a fresh `codex exec`, so there is no conversational memory to leak
round 1 into itself. That suits sealed rounds, and it means every round's packet
must carry the shared ledger explicitly.

## Later rounds

Round 2 packet adds the merged ledger and this instruction:

```text
Attack the ledger. For each claim you engage, record a response: agree, dispute,
concede, or duplicate_of. A concede must name the argument you conceded to, and
it must be the other analyst's — you cannot concede to your own claim.
Look for unsupported assertions, missed evidence, and tradeoffs the other
analyst ignored. Do not restate your position where nothing new bears on it.
```

Round 3 packet adds:

```text
Final revision. State what you changed your mind about and to which argument,
what you still dispute, and your final recommendation in one sentence. If
nothing moved you this round, say so plainly rather than restating.
```

## Facilitator

Holds no position. Its whole job is mechanical: snapshot, spawn, save round
files, merge, extend the snapshot, broker, write the digest map, the digest and
the brief.

It must not:

- argue, or answer the decision itself;
- summarise an analyst's reasoning in place of quoting it;
- say which side was more persuasive;
- choose between the analysts' recommendations — where they disagreed, both
  recommendations are shown by name and the fork goes to the researcher
  unresolved. The only `Recommended` line it may print is one it did not
  choose: both analysts agreeing, or a safety rule written before this
  deliberation;
- deduplicate claims at merge;
- run a PBS query outside the broker, or pass an analyst a qstat result that has
  no brokered record;
- end its turn between round 1 and the digest, or ask the researcher whether to
  continue the protocol;
- spend above the effort tier the researcher named without asking first;
- treat silence from the researcher as approval;
- start implementation on the strength of the ruling alone.

Each analyst's final statement survives verbatim in the ledger's `rounds` array,
which holds every round file exactly as returned. The digest is a view over the
ledger, never a replacement for it.
