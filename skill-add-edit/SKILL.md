---
name: skill-add-edit
description: How to edit an existing global agent skill, add a new one, or delete one, and how those changes reach all eight agents. Covers the ~/skills layout, the symlink mirror and sync_skill_links.sh, which files are hash-pinned and therefore need refresh_compatibility.sh plus the regression suite, and the one skill that is deliberately repo-local instead of global. Load when the researcher asks to change, add, or remove a skill, or types /skill-add-edit.
allowed-tools: [Read, Write, Edit, Glob, Grep, Bash]
---

# Adding and editing global skills

Every skill is a directory `~/skills/<name>/` holding `SKILL.md`, plus whatever
`scripts/`, `references/` or `tests/` it needs. `~/skills` is a git repository —
that is where a skill's history lives.

Each agent sees the same directories through symlinks in its own skills
directory. There are eight, and they must all agree:

```
~/.agents/skills          ~/.claude/skills          ~/.codex/skills
~/.kimi/skills            ~/.kimi-code/skills       ~/.config/opencode/skills
~/.claude-acc-sonu/skills ~/.claude-2nd-alternative-account/skills
```

The last two are the rotation profiles an autonomous campaign fails over to. A
skill missing there breaks a campaign mid-run, so never treat them as optional.

## Editing an existing skill

Edit the file in `~/skills/<name>/` and nothing else. **No sync step.** The
links point at the directory, so every agent reads the new bytes on its next
load. Editing a copy under `~/.claude/skills/` edits the same file through the
link; editing anything else means you have made a second copy that will drift.

Then commit in `~/skills`, because that is the only record of why it changed.

## Adding a new skill

```bash
mkdir -p ~/skills/<name>
$EDITOR ~/skills/<name>/SKILL.md          # frontmatter first, see below
bash ~/skills/sync_skill_links.sh          # creates the eight links
```

The frontmatter is `name`, `description`, and optionally
`allowed-tools: [Read, Bash, ...]`. Write the `description` for the agent that
must decide whether to load it: say what it does **and when to invoke it**. A
skill that should never load on the agent's own initiative must say so in the
description, in capitals — that is the only place the rule is seen before the
skill is opened.

## Deleting a skill

```bash
git -C ~/skills rm -r <name>
bash ~/skills/sync_skill_links.sh          # prunes the now-dangling links
```

Do not delete the eight links by hand. The sync prunes them, and only when they
point into `~/skills` and no longer resolve — a dangling link to anywhere else
belongs to whoever made it.

## What sync_skill_links.sh actually does

It derives both lists from the filesystem: skills from `~/skills`, agents from
whichever `~/.*/skills` and `~/.config/*/skills` directories exist. So a new
agent is picked up the first time it creates its own skills directory, and
nothing has to be added to a hardcoded list.

It runs from a `SessionStart` hook in `~/.claude/settings.json` and prints
nothing when everything is in order. **That hook fires on Claude Code startup
only.** One Claude session repairs all eight directories, but if you add a skill
and then work solely in codex or kimi, run the script by hand.

Two things it refuses to do, both on purpose:

- It never replaces a **real directory** of the same name — that is somebody's
  own copy, and overwriting it would delete files the script did not create. It
  reports the collision on stderr and moves on.
- It never **creates** an agent skills directory. A directory invented for an
  uninstalled tool is litter.

## When a change needs more than a sync

Most of a skill is prose and is not pinned — edit freely. But
`research-workflow` hash-pins two classes of file, and a stale hash makes
`doctor` fail and, for a profile, makes `submit_validation.sh` refuse to submit:

| Changed | Do this |
| --- | --- |
| Anything under `*/scripts/` or `*/git-hooks/` | `refresh_compatibility.sh`, then `tests/run_all.sh` |
| `references/profiles/*.json` | same, and re-read the profile — it names real repository paths |
| SKILL.md, references, templates | `refresh_compatibility.sh` when convenient. Doctor does not enforce these hashes, so nothing breaks — but a stale pin is listed as drift by every later refresh until someone records it |

```bash
bash ~/skills/research-workflow/scripts/refresh_compatibility.sh --dry-run
bash ~/skills/research-workflow/scripts/refresh_compatibility.sh
bash ~/skills/research-workflow/tests/run_all.sh
```

Refreshing the hash records **that** you changed something. Only the suite says
the change was correct — run both, in that order.

Verify the whole installation any time:

```bash
bash ~/skills/research-workflow/scripts/doctor.sh --mode global \
  --skills-root ~/skills \
  --compatibility ~/skills/research-workflow/references/compatibility.json
```

Doctor and the suites are bash, jq and git only, so the login-node rule does
not apply to them — unlike anything that runs `python3`. Two suites still
cannot pass on a login node: `test_terminal_marker.sh` and `test_submit_run.sh`
execute the terminal-marker wrapper, and the wrapper refuses to run any command
on a real login host by design. `run_all.sh` reports those two as SKIPPED
there. After changing anything under `scripts/`, run the full suite once from a
compute node.

Doctor asserts only the skills named in its own manifest, so a skill outside
that list can go missing from an agent directory without doctor noticing. The
sync script is what keeps those honest.

## The one skill that is not global

`krr-cmmd-math` lives in the ESDM repository at
`ESDM/.claude/skills/krr-cmmd-math/`, not in `~/skills`, because it is that
repo's own kernel notation and means nothing in another project. Edit it there.
It is reached inside ESDM through `.codex/`, `.kimi/` and `.kimi-code/` symlinks
in the repo itself, and `sync_skill_links.sh` neither sees nor touches it.

Before adding a skill globally, ask whether it is like this one. A skill that
only makes sense in one repository belongs in that repository.
