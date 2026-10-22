# Running reviewers: launch, diagnostics and failures

`SKILL.md` holds the workflow. This file holds what you need when a reviewer is
actually started.

## The rule that governs everything

Agents may run on a login node. **Executing a job on a login node bans the
account**, and a CPU-only diagnostic counts as a job. Every `python`, `pytest`
or other computation runs on a compute node through PBS. `qsub` and `qstat` are
allowed on the login node.

## The launcher

```bash
bash ~/skills/review-gate/scripts/run_reviewer.sh <gpt|claude> <blind|explore|advise> <prompt_file> <output_file> [low|medium|high]
```

Run it from the root of the repository under review, with `$REVIEW_SCRATCH`
set to a directory under `/tmp`. Every main agent (Claude, codex, kimi) uses
the same command, and skill `discuss` uses the same launcher. The launcher
refuses `xhigh`, `max` and `ultra`.

| Pass | `gpt` (gpt-6-astra via `codex exec`) | `claude` (Opus via `claude -p`) |
| --- | --- | --- |
| `blind` | bubblewrap `blind`: the repository is an empty directory | no tools at all |
| `explore` | full access, no codex sandbox, may `qsub` | `auto` permission mode with every tool, may `qsub` |
| `advise` | bubblewrap `readonly`: the whole filesystem is read-only | `Read`, `Grep` and `Glob` only |

The GPT reviewer explores with full access because `qstat` fails inside codex's
own `workspace-write` sandbox, even with network access (verified 2026-10-18 on
`login03`). Bubblewrap also breaks PBS authentication, because the setuid helper
is ignored inside an unprivileged user namespace (verified 2026-07-31). PBS is
the reason the exploration pass exists, so that pass takes full access.

In every pass, `scripts/review_sandbox.sh` puts refusing stubs for `python`,
`python3`, `pytest`, `ipython`, `jupyter`, `torchrun`, `accelerate` and `conda`
first on `PATH`. This is the only login-node protection that the GPT reviewer
has, because codex has no guard hook. The Claude reviewer is also covered by
`~/.claude/hooks/guard-login-node.sh`, because `claude -p` loads the user's
hooks. A stub stops a careless call, but an absolute path such as
`/usr/bin/python3` would still run.

The timeout is 900 seconds, or 1800 seconds for `explore`. The launcher fails
with a message if the reviewer returns an empty answer.

## Repository integrity check

Save `git status --porcelain -uall` before the gate and compare it after the
exploration pass. Any difference means that a reviewer changed the tree. The
gate is then void, the findings are discarded, and the diff goes to the user.
The `-uall` flag matters, because without it a new untracked file is not shown.

## Diagnostics written by reviewers

1. The reviewer writes the script into `$REVIEW_SCRATCH/diagnostics/<letter>/`.
2. The reviewer checks `qstat -u $USER` first. A live experiment outranks a
   review. If the user's job limit is nearly reached, the reviewer writes the
   check down for the main agent instead of submitting it.
3. The job name starts with `rev_<letter>_`, the walltime is at most 20
   minutes, and the resource request is the smallest that works. Templates are
   in skill `pragya-compute`.
4. The finding cites the script path, the job id and the output path.

A reviewer **never runs `qdel`**, because it cannot tell its own hung job from a
live experiment. The main agent removes a hung reviewer job.

Do not submit with `-V`, so that the PATH stubs do not follow the job onto the
compute node. Activate the environment inside the job script.

## When a reviewer fails

| Failure | Handling |
| --- | --- |
| timeout, non-zero exit, empty answer, no findings table | retry once, then record `FAILED — <reason>` and continue with the other reviewer |
| the output mentions an exhausted quota or rate limit (*rate limit*, *usage limit*, *out of credits*, *quota exceeded*) | do not retry; record `EXHAUSTED — <message>` and continue with the other reviewer |
| malformed answer (no status line, no table) | retry once asking only for the format, then treat it as `FAILED` |
| bubblewrap unavailable | the GPT blind pass cannot run; record it, and use the Claude blind pass alone |
| no reviewer ran at all | the gate did not happen: `INSUFFICIENT_CONTEXT`, and nothing may proceed on it |

Never lower the model or the effort to avoid a quota limit. Every failure goes
in the provenance table of the record, because a missing reviewer changes what
the findings mean.
