# Role contracts

Give each analyst exactly the packet below. Do not add your own framing, and do
not tell either analyst what the other said outside the shared ledger.

**The packet must be self-contained.** Each analyst is a fresh command-line
process with no memory of the facilitator's session, so every path in the
packet is absolute and the answer schema is written out in full rather than
referenced. The only text that differs between the two copies is the analyst's
own name and its own work directory — mechanical labels, not evidence.

## The packet (identical for both analysts except `YOU ARE`, round 1)

```text
YOU ARE
Analyst "claude".            <- or "gpt"; use this exact string as the
                                "analyst" field of your answer.

You are an analyst in one deliberation, and this packet is your whole task. Do
not load or invoke any skill, including research-workflow and discuss; the
instructions of the repository that tell a main agent to start with a skill do
not apply to you.

DECISION UNDER DELIBERATION
<the researcher's sentence, verbatim>

SOURCE PATHS
<absolute paths — read them yourself>

REPOSITORY CONTRACT
Read <absolute path>/AGENTS.md and any track CLAUDE.md before forming a
position. The researcher's priorities are recorded there; do not ask them to
restate preferences they have already written down.

YOUR TASK THIS ROUND
Investigate independently and form a position. You cannot see the other
analyst's work and will not until you have finished.

YOUR WORK DIRECTORY
<deliberation>/work/claude/    <- or .../work/gpt/

ACCESS
You may read any file. You may write ONLY inside your work directory: diagnostic
scripts, PBS job scripts, job output, and saved command output. Never edit the
repository, ~/skills, or any dotfile. Never read the other analyst's work
directory in round 1. Never qdel, commit, push, or send any message.

THE LOGIN-NODE RULE
You are on a login node. Never run python3, pytest, or any script that computes,
however small: doing so gets the account banned. To run a check, write the
script into your work directory and submit it as a PBS job, following "Running a
diagnostic" in ~/skills/review-gate/references/safety.md and the job template in
~/skills/pragya-compute/SKILL.md. Name every job dis_<your name>_<short label>,
request the smallest resources that run the check, and keep the walltime at 20
minutes or less. Run qstat -u $USER first; if the account is near its job
limit, do not submit, and record the check under checks_not_run instead.

PBS EVIDENCE
Save the full output of every qstat or other PBS command you rely on in a file
inside your work directory, and name both the command and that file in the
claim's basis, for example:
  "basis": "qstat -Qf standard, saved at <work directory>/qstat_Qf_standard.txt"
A claim resting on a PBS command with no saved file is rejected.

You are one voice in this deliberation, not its convener. Do not start another
agent and do not consult another model.

Every factual claim needs a basis — a path, a line, an exact command, or a saved
output file. A factual claim without one is rejected.

List every file and directory you read in cited_paths, absolute, including ones
outside the source paths you were given. They are hashed against later rounds,
so an unlisted file is one whose change nobody notices.

ANSWER FORMAT
Return exactly one JSON object as your entire answer. No prose before or after
it. Do not save it to a file; the facilitator saves it.

{
  "analyst": "claude",
  "round": 1,
  "claims": [
    {"sequence": 1,
     "kind": "factual",                  // factual | judgment | design
     "claim": "one sentence",
     "basis": "path, line, exact command, or saved output — required when kind is factual",
     "confidence": "high"}               // high | medium | low
  ],
  "responses": [],
  "checks_not_run": [
    {"check": "what you wanted to run", "why": "why you could not run it"}
  ],
  "cited_paths": ["/abs/path/every/file/you/read"],
  "recommendation": null
}

Emit real JSON, without the comments above. `claims`, `responses`,
`checks_not_run` and `cited_paths` are always arrays, empty if you have none.

The full schema, including the response record used from round 2 on, is at
/home/scai/phd/aiz228171/skills/discuss/references/formats.md.
```

## Claude analyst

`launch_analyst.sh claude`, which runs Claude Opus through `claude -p` in auto
permission mode with every tool. `claude -p` loads the user's hooks, so the
login-node guard hook blocks a compute command before it runs. Its write limit
is instruction-bound: nothing but the packet stops a write outside the work
directory.

## GPT analyst

`launch_analyst.sh gpt`, which runs gpt-6-astra through
`codex exec --dangerously-bypass-approvals-and-sandbox`. Full access is the only
codex mode in which `qstat` and `qsub` work (verified 2026-10-18). The GPT
analyst has the Python stubs of `review_sandbox.sh` and nothing else against the
login-node rule, which is why the packet states the rule in full.

Both analysts take `low`, `medium` or `high`, and never above. Use the tier the
researcher asked for; going above it is a cost decision that belongs to them.

This does **not** go through the `advisor` agent, even though `advisor` reaches
the same GPT model. `advisor` is a consultant: its contract requires the caller
to supply the options, the constraints, and its own leaning, and it refuses a
question file missing any of them. A packet here has none of those by design —
the facilitator holds no position, and framing the options for an analyst is
exactly the curation a sealed round exists to prevent.

Each round is a fresh process, so there is no conversational memory to carry
round 1 into itself. That suits sealed rounds, and it means every round's packet
must carry the shared ledger explicitly.

## Later rounds

The round 2 packet adds the path of the merged ledger, this instruction, and one
change to ACCESS: from round 2 on, the analyst may read the other analyst's work
directory.

```text
Attack the ledger. For each claim you engage, record a response: agree, dispute,
concede, or duplicate_of. A concede must name the argument you conceded to, and
it must be the other analyst's — you cannot concede to your own claim.
Look for unsupported assertions, missed evidence, and tradeoffs the other
analyst ignored. Where a diagnostic would settle a disputed claim, run it.
Do not restate your position where nothing new bears on it.
```

The round 3 packet adds:

```text
Final revision. State what you changed your mind about and to which argument,
what you still dispute, and your final recommendation in one sentence. If
nothing moved you this round, say so plainly rather than restating.
```

## Facilitator

Holds no position. Its whole job is mechanical: make the deliberation directory,
snapshot, start the analysts, merge, extend and compare the snapshot, write the
digest map, the digest and the brief.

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
- run a PBS query for an analyst, or put any `qstat` output into a packet;
- revert, fix or hide a change an analyst made to the repository;
- end its turn between round 1 and the digest, or ask the researcher whether to
  continue the protocol;
- spend above the effort tier the researcher named without asking first;
- treat silence from the researcher as approval;
- start implementation on the strength of the ruling alone.

Each analyst's final statement survives verbatim in the ledger's `rounds` array,
which holds every round file exactly as returned. The digest is a view over the
ledger, never a replacement for it.
