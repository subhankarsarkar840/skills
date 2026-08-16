#!/usr/bin/env bash

# Attribute commits to research units, so that "this experiment's code" survives
# two units committing to the same branch in turn.
#
# The workflow identifies an implementation by the commit range
# implementation_base_commit..implementation_commit. A range is not stable under
# interleaving: a foreign commit landing inside it silently joins the unit's
# review diff, and a foreign edit to a frozen execution path strands the unit at
# qsub with no hint of which unit caused it.
#
# Paths do not interleave the way commits do. So the unit's lane -- the
# owned_paths list in its task.json -- is the stable identity, and the
# "Unit: <unit-id>" commit trailer is what makes attribution auditable after the
# fact. Nothing else in the workflow reads commit messages; this file is the
# only place that does.

readonly LANE_TRAILER_KEY="Unit"
readonly LANE_UNTAGGED_UNIT="(untagged)"

# States after which a unit can no longer claim paths, so its lane is released.
readonly LANE_TERMINAL_STATES="DONE SUPERSEDED CANCELLED"

# Prints the unit ID named by a commit's "Unit:" trailer, or LANE_UNTAGGED_UNIT
# when the commit carries none.
#
# The message is read with `git show` rather than the %(trailers:key=...) format
# atom, because that atom needs a recent Git and this has to work wherever the
# researcher's shell happens to be.
lane_unit_of_commit() {
  local repository_root="$1"
  local commit_sha="$2"
  local trailer_line

  trailer_line="$(
    git -C "$repository_root" show -s --format=%B "$commit_sha" |
      grep -m 1 -E "^${LANE_TRAILER_KEY}:[[:space:]]*[A-Za-z0-9._-]+[[:space:]]*$" || true
  )"
  if [[ -z "$trailer_line" ]]; then
    printf '%s\n' "$LANE_UNTAGGED_UNIT"
    return
  fi
  printf '%s\n' "${trailer_line#*:}" | tr -d '[:space:]'
}

# Prints every repository-relative path one commit changed, one per line.
#
# Merges are handled correctly by `git show` without extra flags, but only
# because of a default worth stating: for a merge it prints the *dense combined
# diff*, which lists exactly the paths that differ from every parent. So a plain
# merge reports nothing -- right, because each path it carries belongs to the
# commit that really changed it, and rev-list walks that commit separately --
# while a conflict resolution or an "evil merge" carrying content present in
# neither parent reports that content, which genuinely belongs to the merge.
#
# Verified on git 2.51.0: for an evil merge this prints the smuggled path, the
# same list as `diff-tree --cc -r --name-only`. Do not "fix" this into a plain
# `diff-tree -r`, which would both miss the merge case and, without --root,
# report nothing at all for an initial commit.
lane_paths_changed_by_commit() {
  local repository_root="$1"
  local commit_sha="$2"

  git -C "$repository_root" show --name-only --format= --no-renames "$commit_sha"
}

# Prints the commits reachable from head_commit but not from base_commit, oldest
# first, one SHA per line.
lane_commits_in_range() {
  local repository_root="$1"
  local base_commit="$2"
  local head_commit="$3"

  git -C "$repository_root" rev-list --reverse "${base_commit}..${head_commit}"
}

# Reads one scalar field from a task record, printing an empty string for null.
lane_task_field() {
  local task_json_path="$1"
  local field_name="$2"

  jq -r --arg field "$field_name" '.[$field] // "" | tostring' "$task_json_path"
}

# Prints a unit's owned_paths, one repository-relative path per line. A unit that
# has not declared a lane yet prints nothing.
lane_owned_paths() {
  local task_json_path="$1"

  jq -r '(.owned_paths // [])[]' "$task_json_path"
}

lane_state_is_terminal() {
  local unit_state="$1"
  local terminal_state

  for terminal_state in $LANE_TERMINAL_STATES; do
    if [[ "$unit_state" == "$terminal_state" ]]; then
      return 0
    fi
  done
  return 1
}
