# Running a review safely on this cluster

Everything operational lives here. `SKILL.md` keeps the workflow and the
invariants; this file is what you follow when you actually launch something.

## The rule that governs all of it

Agents on a login node are fine — the main session runs on one. **What bans the
account is executing a job on the login node instead of requesting a compute
node**, and that covers CPU work exactly as much as GPU work. A CPU-only
diagnostic is still a job.

`qsub` is not the risk. `qsub` is the sanctioned path, and skipping it is the
risk.

| Login node | Compute node, via PBS |
| --- | --- |
| agents, `git`, `rg`, `grep`, `ls`, `find`, file reads | **every execution** — `python`, `pytest`, anything that computes |
| writing diagnostic scripts | running those scripts, CPU or GPU |
| `qsub`, `qstat` | the work itself |

## The launcher and its three modes

`~/skills/review-gate/scripts/review_sandbox.sh` launches every external process. It is a launcher,
not an environment to source — an environment variable can be unset, a mount
cannot.

```bash
export REVIEW_SCRATCH=$(mktemp -d /tmp/review-gate.XXXXXX)
bash ~/skills/review-gate/scripts/review_sandbox.sh <blind|readonly|open> -- <command> ...
```

| Mode | Repository | Rest of the filesystem | bubblewrap | PBS | Used by |
| --- | --- | --- | --- | --- | --- |
| `blind` | replaced by an empty directory | read-only; only scratch writable, CLI state scratch-backed | yes | no | the G1 blind pass |
| `readonly` | mounted read-only | read-only; only scratch writable, CLI state scratch-backed | yes | no | the advisor |
| `open` | ordinary | ordinary | no | **yes** | the exploration pass |

The wrapped modes give each external CLI a scratch-backed copy of its home
directory (`~/.codex`, `~/.kimi-code`): configuration is seeded by copy, the
codex credential is re-bound read-only, and everything the reviewer writes is
discarded with the scratch. This exists because a writable real state directory
would let a reviewer plant `hooks.json` or `config.toml` content that a later,
unsandboxed session executes.

**Every mode shadows the Python interpreters** with refusing stubs placed first
on `PATH`. That is the one protection all three share, and `qsub` is
deliberately not shimmed.

### Why the split

Containment and PBS access are mutually exclusive here, so each phase takes the
one it actually needs.

The **blind pass** needs isolation and runs no diagnostics, so it pays nothing
for the sandbox. With the repository replaced by an empty directory, a reviewer
told to answer from the plan alone physically cannot do otherwise — the boundary
is a mount, not a request. Instruction-blind was already tried: the 2026-07-31
pilot's own record notes its blind reviewers were "instruction-blind, not
tool-blind", and they produced a unanimous finding the record refutes.

The **exploration pass** is where diagnostics matter, so it runs `open` and
keeps `qsub`.

### What `open` gives up, plainly

- The repository is not mounted read-only. Protection is the integrity bracket
  below — detection after the fact, not prevention.
- **Kimi has no sandbox flag of its own**, so during exploration nothing but its
  instructions stops it writing outside scratch.
- The interpreter shim still applies, so a careless `python` still refuses, but
  an absolute path to the real interpreter would work.

Record `sandbox: blind | readonly | open` per reviewer, so a future reader knows
which containment was in force.

### Verified 2026-07-31 on `login01`, re-verified 2026-08-18

bubblewrap 0.4.1, non-setuid, `max_user_namespaces` 2060915. Namespace creation
succeeds; a write to a `--ro-bind` path is refused with `Read-only file system`;
`blind` yields an empty repository listing; `open` reaches PBS and keeps the
shim first on `PATH`. Since 2026-08-18 the two bubblewrap modes mount the whole
root read-only, not just the repository: a write to the home directory is
refused too, and the scratch directory is the only writable pinhole into the
real filesystem. Since 2026-08-19 the CLI state is scratch-backed: a live
`codex exec` inside the `readonly` mode completed normally with every write
(sessions, sqlite state, caches) landing in the scratch copy, the credential
refused writes, `hooks.json` was invisible, kimi launched from its read-only
binary, and the real `config.toml` / `AGENTS.md` / `hooks.json` hashes were
unchanged afterwards. Re-verify with `review-gate/tests/test_sandbox.sh` after
any change to the launcher, bubblewrap, or the kernel.

Re-verify after a kernel or bubblewrap upgrade. If the namespace cannot be
created, **the blind pass cannot run as designed** — either drop to Claude
reviewers for it, or record that it was instruction-blind only.

## What the sandbox does not cover

`repo-reviewer` is a Claude subagent in this harness, so it cannot be wrapped in
bubblewrap. For it the protections are different and weaker:

- **No compute** — the `PreToolUse` guard hook fires on every `Bash` call
  including a subagent's. This is enforcement.
- **No repository mutation** — instruction plus the integrity bracket below.
  This is *detection*, not prevention. State it plainly in any record; it is the
  one place where a Claude reviewer is less contained than an external.

## Pre-flight, every gate

1. `hostname` — recorded in the provenance table either way.
2. Nothing to do about codex hooks. The scratch-backed state does not seed
   `~/.codex/hooks.json`, so codex hooks do not load inside the wrapped modes
   at all; the practical effect is that **LaTeX rendering does not work during
   a review**, which is expected and harmless. In the `open` mode codex sees
   its real home, and a hook that shells out to `python3` still fails on the
   interpreter shim.
3. `qstat -u $USER` — record the queue depth, so a gate that skipped diagnostics
   because the cluster was full says so rather than looking thorough.
4. `git status --porcelain -uall > "$REVIEW_SCRATCH/tree_before.txt"`.

## Repository integrity bracket

Run the same command after the gate and compare:

```bash
git status --porcelain -uall > "$REVIEW_SCRATCH/tree_after.txt"
diff "$REVIEW_SCRATCH/tree_before.txt" "$REVIEW_SCRATCH/tree_after.txt"
```

Any difference means a reviewer mutated the tree. **The gate is void, the
findings are discarded, and the diff goes to the user** — a reviewer that edits
the work under review has contaminated its own evidence. `-uall` matters: without
it, untracked files a reviewer created would not appear.

## Why bubblewrap and PBS cannot coexist

**Verified 2026-07-31.** Inside bubblewrap, `qstat` fails with
`auth: Unable to authenticate connection (pragya:15001)`. PBS authenticates with
a setuid helper, and setuid bits are ignored inside an unprivileged user
namespace. No mount option fixes it.

This is the whole reason for the mode split above: the blind pass takes
containment because it needs no jobs, and the exploration pass takes `qsub`
because that is where diagnostics live. In the exploration pass **every reviewer
submits its own jobs**, external or not.

## Running a diagnostic

1. Write the script into `$REVIEW_SCRATCH/diagnostics/<reviewer>/`.
2. `qstat -u $USER` first. The per-user cap is **10 running / 20 queued** for the
   whole account, and a live experiment wave outranks a review. Near cap, do not
   submit — hand the check to the main agent as a falsifiable check and move on.
3. Wrap it in a PBS job and submit. **Templates, resource syntax, walltime, and
   GPU selection are in skill `pragya-compute`** — load it rather than
   improvising; none of it is duplicated here.
4. Poll `qstat`, then read the output.
5. Cite the script path, the job id, and the output path in the finding.

**Bounds on reviewer jobs:** name prefixed `rev_<reviewer>_` so it is
identifiable and killable, at most 2 concurrent per reviewer, walltime ceiling
20 minutes, smallest resource request that runs the check. A reviewer diagnostic
is a two-minute question, not an experiment.

**Never `qdel`.** A reviewer must not kill a job — it cannot tell its own hung
diagnostic from a live experiment. If a reviewer job hangs, the main agent kills
it.

**The sandbox must not follow the job onto the compute node.** Do not submit
with `-V`, and do not inherit the masked interpreters — a job that inherits them
fails in a way that looks exactly like a code defect and costs a debugging
session. Activate the conda environment inside the job script, which is this
repo's standing rule for every PBS script anyway.

## When a reviewer fails

Retry once, then record the failure and continue. A gate that ran with fewer
reviewers is still a gate; one that hides the shortfall is not.

| Failure | Handling |
| --- | --- |
| timeout, non-zero exit, no findings table | retry once, then record `FAILED — <reason>` and proceed with the rest |
| CLI missing or model unavailable | record `UNAVAILABLE`, drop that reviewer, note the reduced family coverage |
| **quota or rate limit exhausted** | record `EXHAUSTED — <verbatim message>`, **skip that reviewer without retrying**, proceed with whoever is left |
| **both the GPT external and kimi exhausted** | run the gate with a fresh cold-context `repo-reviewer` alone; record the single-family limitation |
| malformed response (no status line, no table) | retry once asking only for the format; then treat as `FAILED` |
| sandbox cannot be created | **no external runs at all** — Claude reviewers only, recorded as a limitation |
| the gate ends with no reviewer at all | `INSUFFICIENT_CONTEXT`; the gate did not happen and nothing may proceed on it |

Exhaustion is the one row with no retry: *rate limit exhausted*, *out of usage
credits*, *usage limits exhausted*, *quota exceeded* and their near variants are
facts about billing, and a second attempt cannot change them. Skipping is
automatic — never stop to ask, and never downgrade the model or effort to slip
under a limit.

Every one of these goes in the record's provenance table. A missing reviewer
changes what the findings mean.
