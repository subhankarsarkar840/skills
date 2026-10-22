#!/bin/bash
# Keep every agent's skills directory a faithful mirror of ~/skills.
#
# Every skill lives in ~/skills/<name>/ and each agent sees it through a symlink
# in its own skills directory — ~/.claude/skills, ~/.codex/skills, ~/.kimi/skills,
# ~/.kimi-code/skills, ~/.agents/skills, ~/.jcode/skills, ~/.config/opencode/skills,
# and the two alternative Claude account profiles.
#
# Those links came from a hardcoded SKILLS=(...) array in
# setup_global_agent_skills.sh, so a skill added to ~/skills stayed invisible
# until somebody remembered to edit that array — and remembered it once per agent.
# `discuss` was missing from six directories that way, and one rotation profile
# was missing nine skills, which meant a campaign that failed over to that
# account could not load half its own workflow.
#
# This derives both lists from the filesystem: the skills from ~/skills, and the
# agents from whichever ~/.*/skills directories exist. A new agent is picked up
# the first time it creates its own skills directory; nothing here ever creates
# one, because a directory invented for an uninstalled tool is just litter.
#
# It runs from the SessionStart hook in ~/.claude/settings.json and prints
# nothing at all when everything is already in order.
#
#   bash ~/skills/sync_skill_links.sh

set -uo pipefail

SKILLS_SOURCE=$(readlink -f "$HOME/skills")

# One agent skills directory per line.
#
# The guard against the source itself is not paranoia: `.*` matches `.`, so the
# glob below expands to include $HOME/./skills — which is ~/skills. Without the
# check this would try to mirror the source into itself and replace every real
# skill directory with a link to itself.
# Not every agent keeps its skills one level down. OpenCode uses
# ~/.config/opencode/skills, which ~/.*/skills does not match, so it silently
# stayed a level behind — it was the one directory still missing `discuss` after
# the first sync. It is also a required discovery root for the research-workflow
# doctor, and doctor does not catch the gap: it asserts only the skills named in
# its own manifest, so a skill outside that list can go missing unnoticed.
agent_skill_directories() {
    local candidate_directory

    for candidate_directory in "$HOME"/.*/skills "$HOME"/.config/*/skills; do
        [ -d "$candidate_directory" ] || continue
        [ "$(readlink -f "$candidate_directory")" = "$SKILLS_SOURCE" ] && continue
        printf '%s\n' "$candidate_directory"
    done
}

# Link every skill this agent cannot already see.
link_missing_skills() {
    local target_directory="$1"
    local skill_directory skill_name link_path resolved_skill

    for skill_directory in "$SKILLS_SOURCE"/*/; do
        [ -d "$skill_directory" ] || continue

        skill_name=$(basename "$skill_directory")
        link_path="$target_directory/$skill_name"
        resolved_skill=$(readlink -f "$skill_directory")

        # Already pointing at the right place. A correct link is never touched,
        # so a session start costs nothing in the normal case.
        if [ "$(readlink -f "$link_path" 2>/dev/null)" = "$resolved_skill" ]; then
            continue
        fi

        # A real directory of the same name is somebody's own copy, not a link
        # this script made. Report it and leave it alone — silently replacing it
        # would delete files nothing here created.
        if [ -d "$link_path" ] && [ ! -L "$link_path" ]; then
            echo "skills sync: $link_path is a real directory, not a link — left alone" >&2
            continue
        fi

        ln -sfnT "$resolved_skill" "$link_path" || continue
        echo "skills sync: linked $skill_name into ${target_directory#$HOME/}"
    done
}

# Remove links to skills that no longer exist.
#
# Only links into ~/skills are pruned. A dangling link pointing somewhere else
# belongs to whoever made it — it may be on a mount that is merely absent today,
# and deleting it would be this script overstepping.
prune_dangling_links() {
    local target_directory="$1"
    local link_path link_target

    for link_path in "$target_directory"/*; do
        [ -L "$link_path" ] || continue
        [ -e "$link_path" ] && continue                  # target still there

        link_target=$(readlink "$link_path")
        case "$link_target" in
            "$SKILLS_SOURCE"/*) : ;;
            *) continue ;;
        esac

        rm -f "$link_path"
        echo "skills sync: removed dangling $(basename "$link_path") from ${target_directory#$HOME/}"
    done
}

[ -d "$SKILLS_SOURCE" ] || exit 0

while read -r agent_directory; do
    link_missing_skills "$agent_directory"
    prune_dangling_links "$agent_directory"
done < <(agent_skill_directories)

exit 0
