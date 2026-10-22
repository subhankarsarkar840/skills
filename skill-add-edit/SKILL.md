---
name: skill-add-edit
description: Edit, add, remove or audit global agent skills and their consistency across every agent's discovery root. Covers the canonical ~/skills repository, sync_skill_links.sh, manifest-pinned files, regression suites and research-workflow handoffs. Load when the researcher asks to change or check skills, or types /skill-add-edit.
allowed-tools: [Read, Write, Edit, Glob, Grep, Bash]
---

# Adding and editing global skills

Every skill is a directory `~/skills/<name>/` holding `SKILL.md`, plus whatever
`scripts/`, `references/` or `tests/` it needs. `~/skills` is a git repository —
that is where a skill's history lives.

Each agent sees the same directories through symlinks in its own skills
directory. On 22-10-2026 there were nine, and they must all agree:

```
~/.agents/skills          ~/.claude/skills          ~/.codex/skills
~/.kimi/skills            ~/.kimi-code/skills       ~/.config/opencode/skills
~/.jcode/skills           ~/.claude-acc-sonu/skills ~/.claude-2nd-alternative-account/skills
```

The last two are the alternative Claude account profiles. A skill missing there
is invisible whenever that account is in use, so never treat them as optional.
The sync script finds every such directory by itself, so this list is only a
map; a new agent directory needs no edit here.

## Editing an existing skill

Edit the file in `~/skills/<name>/` and nothing else. **No sync step.** The
links point at the directory, so every agent reads the new bytes on its next
load. Editing a copy under `~/.claude/skills/` edits the same file through the
link; editing anything else means you have made a second copy that will drift.

Inspect and verify the changes in `~/skills`, because that repository owns their
history. Commit when the user authorizes the commit. A request for checks before a
commit leaves the verified changes uncommitted.

## Adding a new skill

```bash
mkdir -p ~/skills/<name>
$EDITOR ~/skills/<name>/SKILL.md          # frontmatter first, see below
bash ~/skills/sync_skill_links.sh          # creates one link per agent directory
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

Do not delete the agents' links by hand. The sync prunes them, and only when they
point into `~/skills` and no longer resolve — a dangling link to anywhere else
belongs to whoever made it.

## What sync_skill_links.sh actually does

It derives both lists from the filesystem: skills from `~/skills`, agents from
whichever `~/.*/skills` and `~/.config/*/skills` directories exist. So a new
agent is picked up the first time it creates its own skills directory, and
nothing has to be added to a hardcoded list.

It runs from a `SessionStart` hook in `~/.claude/settings.json` and prints
nothing when everything is in order. **That hook fires on Claude Code startup
only.** One Claude session repairs every agent directory, but if you add a skill
and then work solely in codex or kimi, run the script by hand.

Two things it refuses to do, both on purpose:

- It never replaces a **real directory** of the same name — that is somebody's
  own copy, and overwriting it would delete files the script did not create. It
  reports the collision on stderr and moves on.
- It never **creates** an agent skills directory. A directory invented for an
  uninstalled tool is litter.

## When a change needs more than a sync

The exact pinned files are the `managed_files` and `profiles` entries in
`research-workflow/references/compatibility.json`. A stale pin makes `doctor` fail.
The current submission path is `freeze_and_submit.sh`; `submit_validation.sh` is archived.

| Changed | Do this |
| --- | --- |
| A file listed in `managed_files` or `profiles` | Inspect the diff, refresh its hash, and run the relevant behavioural checks. Re-read changed profiles because they name real repository paths. |
| Another executable or test | Run its relevant checks. It is not automatically covered by the compatibility manifest. |
| An unpinned skill, reference or template | Check its links and cross-skill contracts. Hash refresh does not add or verify unlisted files. |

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

Doctor is a read-only shell check. Run the complete verification collection on a PBS
compute node through `pragya-compute`; the document suite executes Python. The active
workflow runner has six suites, including `test_freeze_and_submit.sh`. The terminal
marker and old submission suites are archived and are not part of that runner.

For a whole-collection check, run these existing suites:

```bash
bash ~/skills/research-workflow/tests/run_all.sh
bash ~/skills/discuss/tests/test_discuss_scripts.sh
bash ~/skills/review-gate/tests/test_sandbox.sh
~/GraphWNO/bin/python ~/skills/tests/test_document_scripts.py
```

Also validate every top-level `SKILL.md`, inspect all active cross-skill references,
and check every skill's symlink in every agent's discovery root. Report a real
directory in place of a link; do not move it. Compare it with `~/skills/<name>`
(`diff -rq`). If it differs, show the difference and ask which copy is
authoritative. Move it to `~/skills_disabled/` only after the researcher agrees,
and then run the sync. Record skipped checks
separately from passed checks. A clean doctor result does not prove semantic agreement
or validate external services. Use
`research-workflow/references/skill-coordination.md` for ownership boundaries.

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
