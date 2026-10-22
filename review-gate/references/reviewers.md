# Starting a reviewer

Every reviewer, advisor and `discuss` analyst starts through one launcher, so the
same command works from a Claude, codex or kimi main agent:

```bash
export REVIEW_SCRATCH=$(mktemp -d /tmp/review-gate.XXXXXX)
bash ~/skills/review-gate/scripts/run_reviewer.sh <gpt|claude> <blind|explore|advise> PROMPT_FILE OUTPUT_FILE [low|medium|high]
```

Run it from the root of the repository under review. The effort defaults to
`medium`; the launcher refuses `xhigh`, `max` and `ultra`. The answer is the
whole content of `OUTPUT_FILE`.

## What each pass gets

| Family | Pass | Runs as | Repository | PBS |
| --- | --- | --- | --- | --- |
| `gpt` | `blind` | `codex exec -s read-only` in bubblewrap `blind` | empty directory | no |
| `gpt` | `advise` | `codex exec -s read-only` in bubblewrap `readonly` | read-only | no |
| `gpt` | `explore` | `codex exec --dangerously-bypass-approvals-and-sandbox`, sandbox `open` | full access | yes |
| `claude` | `blind` | `claude -p --tools ""` | no tools, so no access | no |
| `claude` | `advise` | `claude -p --tools Read,Grep,Glob` | read-only, by tool list | no |
| `claude` | `explore` | `claude -p --permission-mode auto`, all tools | full access | yes |

The models are gpt-6-astra and Claude Opus. Kimi is not a reviewer.

Two facts decide this table:

- **PBS works only without a sandbox.** `qstat` fails inside bubblewrap and
  inside the codex `workspace-write` sandbox, even with network access, and
  works with codex full access (verified 2026-10-18 on `login03`). The
  `explore` pass exists to run diagnostics, so it takes full access.
- **`claude` cannot start inside bubblewrap**, because it needs a writable home
  directory. The Claude reviewer is contained by its tool list instead, which
  the CLI enforces.

Every pass puts the refusing Python stubs first on `PATH`. The Claude reviewer
is also covered by the login-node guard hook, because `claude -p` loads the
user's hooks. The GPT reviewer in `explore` has the stubs only, which stop
`python3` but not `/usr/bin/python3`.

An `explore` pass may take up to 30 minutes, because the reviewer may wait for
its own diagnostic job. The other passes stop after 15 minutes.

## Diagnostics and failures

The diagnostic rules — where scripts go, job naming, the per-user job limit,
the 20-minute walltime ceiling, and never `qdel` — are in "Running a
diagnostic" in `safety.md`. The failure table, including quota exhaustion,
is in "When a reviewer fails" in the same file. The repository integrity
bracket that voids a gate after an `explore` pass changed the tree is in
"Repository integrity bracket".
