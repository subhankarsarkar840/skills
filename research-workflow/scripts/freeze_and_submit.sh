#!/usr/bin/env bash
set -euo pipefail

# Submit one PBS job of a research unit from a frozen copy of its code.
#
# The job runs the trainer from a git worktree of the unit's implementation_commit,
# never from the live working tree. Edits made while the job waits in the queue
# therefore cannot reach it, and the unit releases its lane once it is RUNNING.
#
# Nothing is submitted when any of these refusals applies:
#   1. the unit is not RUN_READY or RUNNING, has no implementation_commit, or its
#      verification.status is not PASS;
#   2. only in RUN_READY, while the unit still holds its lane: the code files of
#      owned_paths have uncommitted or untracked changes, the code at HEAD differs
#      from implementation_commit, or check_lane.sh reports a violation;
#   3. the PBS script does not use CODE_COPY and FROZEN_COMMIT, names a literal path
#      inside FROZEN_ROOT, names a literal path of tracked content in the original
#      repository (code must come from the copy), or names a literal absolute path
#      that does not exist (for #PBS -o and -e, the folder must exist).
#
# Otherwise it creates, or reuses, the copy <FROZEN_ROOT>/<unit_id>_<12-character
# commit>; links the copy's data/ and processed_data/ to the original repository;
# makes the copy's own files read-only; creates <unit>/logs/<cell> for every cell;
# runs
#   qsub -v CODE_COPY=<copy>,FROZEN_COMMIT=<sha>[,VARIABLES] [QSUB_ARGUMENT ...] PBS_SCRIPT
# and appends one task.json.runs entry per cell, with code_copy set.
#
# Usage:
#   freeze_and_submit.sh --task-json TASK_JSON --pbs PBS_SCRIPT --cell CELL [--cell CELL ...]
#                        [--variables NAME=VALUE,...] [-- QSUB_ARGUMENT ...]
#
# FROZEN_ROOT defaults to $HOME/scratch/frozen. release_frozen_copies.sh removes a
# copy after every run that uses it has ended.
#
# Exit status: 0 submitted, 1 refused (nothing submitted), 2 the script failed.

readonly WORKFLOW_PROGRAM_NAME="freeze-and-submit"
readonly SCRIPT_DIRECTORY="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
readonly LINKED_FOLDERS="data processed_data"

# shellcheck source=lib/workflow_common.sh
source "$SCRIPT_DIRECTORY/lib/workflow_common.sh"
# shellcheck source=lib/lane_common.sh
source "$SCRIPT_DIRECTORY/lib/lane_common.sh"
# shellcheck source=lib/unit_common.sh
source "$SCRIPT_DIRECTORY/lib/unit_common.sh"

usage() {
  printf '%s\n' \
    "Usage: freeze_and_submit.sh --task-json TASK_JSON --pbs PBS_SCRIPT --cell CELL [--cell CELL ...]" \
    "                            [--variables NAME=VALUE,...] [-- QSUB_ARGUMENT ...]" \
    "" \
    "Submits one PBS job that runs implementation_commit from a frozen git worktree." \
    "Exit 0 submitted, 1 refused (nothing submitted), 2 the script failed."
}

parse_arguments() {
  task_json_path=""
  pbs_script_path=""
  extra_variables=""
  cell_ids=()
  qsub_arguments=()
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --task-json)
        [[ $# -ge 2 ]] || workflow_fail "--task-json needs a path"
        task_json_path="$2"
        shift 2
        ;;
      --pbs)
        [[ $# -ge 2 ]] || workflow_fail "--pbs needs a path"
        pbs_script_path="$2"
        shift 2
        ;;
      --cell)
        [[ $# -ge 2 ]] || workflow_fail "--cell needs a cell ID"
        cell_ids+=("$2")
        shift 2
        ;;
      --variables)
        [[ $# -ge 2 ]] || workflow_fail "--variables needs NAME=VALUE,..."
        extra_variables="$2"
        shift 2
        ;;
      --help)
        usage
        exit 0
        ;;
      --)
        shift
        qsub_arguments=("$@")
        break
        ;;
      *)
        usage >&2
        exit 2
        ;;
    esac
  done

  [[ -n "$task_json_path" && -n "$pbs_script_path" && ${#cell_ids[@]} -gt 0 ]] || {
    usage >&2
    exit 2
  }
  task_json_path="$(realpath -e "$task_json_path" 2>/dev/null || true)"
  pbs_script_path="$(realpath -e "$pbs_script_path" 2>/dev/null || true)"
  [[ -n "$task_json_path" ]] || workflow_fail "the task record does not exist"
  [[ -n "$pbs_script_path" ]] || workflow_fail "the PBS script does not exist"
}

load_unit() {
  repository_root="$(unit_repository_root "$task_json_path")"
  [[ -n "$repository_root" ]] || workflow_fail "task record is not inside a Git worktree: $task_json_path"
  unit_folder="$(dirname "$task_json_path")"
  unit_id="$(lane_task_field "$task_json_path" unit_id)"
  unit_state="$(lane_task_field "$task_json_path" state)"
  verification_status="$(jq -r '.verification.status // ""' "$task_json_path")"
  frozen_commit="$(lane_task_field "$task_json_path" implementation_commit)"
  if [[ -n "$frozen_commit" ]]; then
    frozen_commit="$(git -C "$repository_root" rev-parse --verify --quiet "${frozen_commit}^{commit}" || true)"
  fi
  frozen_root="${FROZEN_ROOT:-$HOME/scratch/frozen}"
  code_copy="$frozen_root/${unit_id}_${frozen_commit:0:12}"
}

refusal_count=0

# Prints one refusal. Every refusal is collected before the script stops, so one
# attempt shows everything that must be fixed.
refuse() {
  printf 'REFUSED: %s\n' "$1"
  refusal_count=$((refusal_count + 1))
}

# --- refusal 1: the unit ------------------------------------------------------

check_unit_is_submittable() {
  if [[ "$unit_state" != "RUN_READY" && "$unit_state" != "RUNNING" ]]; then
    refuse "unit $unit_id is $unit_state; only a RUN_READY or RUNNING unit is submitted"
  fi
  if [[ -z "$frozen_commit" ]]; then
    refuse "implementation_commit is empty or is not a commit of this repository"
  fi
  if [[ "$verification_status" != "PASS" ]]; then
    refuse "verification.status is '${verification_status:-empty}', not PASS: run the unit's check at implementation_commit first"
  fi
}

# --- refusal 2: the live code, while the unit holds its lane ------------------

# Prints the literal pathspecs of the unit's code files (owned_paths without the
# unit's task.json and .md records), the same set that check 2 of check_unit.sh uses.
owned_code_pathspecs() {
  local unit_relative_folder
  local owned_path

  unit_relative_folder="$(workflow_repository_relative_path "$unit_folder" "$repository_root")"
  while IFS= read -r owned_path; do
    [[ -n "$owned_path" ]] || continue
    if [[ "$owned_path" == *.md || "$owned_path" == "$unit_relative_folder/task.json" ]]; then
      continue
    fi
    workflow_literal_pathspec "$owned_path"
  done < <(lane_owned_paths "$task_json_path")
}

# In RUNNING the lane is already released, so another unit may be editing these
# files; the copy is made from implementation_commit whatever the live tree holds.
check_live_code_matches_commit() {
  local code_pathspecs=()
  local pathspec
  local uncommitted_changes

  [[ "$unit_state" == "RUN_READY" && -n "$frozen_commit" ]] || return 0
  while IFS= read -r pathspec; do
    code_pathspecs+=("$pathspec")
  done < <(owned_code_pathspecs)
  [[ ${#code_pathspecs[@]} -gt 0 ]] || return 0

  uncommitted_changes="$(git -C "$repository_root" status --porcelain --untracked-files=all -- "${code_pathspecs[@]}")"
  if [[ -n "$uncommitted_changes" ]]; then
    refuse "the unit's code has uncommitted or untracked changes, which the frozen copy would leave out: commit them or remove them"
    printf '%s\n' "$uncommitted_changes" | sed 's/^/    /'
  fi
  if ! git -C "$repository_root" diff --quiet "$frozen_commit" HEAD -- "${code_pathspecs[@]}"; then
    refuse "the unit's code at HEAD differs from implementation_commit ${frozen_commit:0:7}: a newer commit needs its own verification and a new implementation_commit"
  fi
  if ! bash "$SCRIPT_DIRECTORY/check_lane.sh" "$task_json_path" > /dev/null 2>&1; then
    refuse "check_lane.sh reports a lane violation: run scripts/check_lane.sh $task_json_path"
  fi
}

# --- refusal 3: the PBS script ------------------------------------------------

# PBS opens the #PBS -o and -e paths before the script starts, so every cell's
# log folder must exist before qsub, and before the path check below.
create_log_folders() {
  local cell_id

  for cell_id in "${cell_ids[@]}"; do
    mkdir -p "$unit_folder/logs/$cell_id"
  done
}

# Prints every literal absolute path of the PBS script, one per line, with the
# kind of line it came from: "output" for a #PBS -o or -e path, "path" otherwise.
# Comment lines other than #PBS lines are skipped. A path counts as literal when it
# starts a word, so "$HOME/x" and "a/b" are not taken for absolute paths.
literal_paths_of_script() {
  local script_line
  local path_kind
  local candidate_path

  while IFS= read -r script_line; do
    path_kind="path"
    if [[ "$script_line" =~ ^[[:space:]]*#PBS[[:space:]]+-[oe][[:space:]] ]]; then
      path_kind="output"
    elif [[ "$script_line" =~ ^[[:space:]]*# ]]; then
      continue
    fi
    while IFS= read -r candidate_path; do
      [[ -n "$candidate_path" ]] || continue
      # Drop the character before the first slash, when the match carries one.
      candidate_path="/${candidate_path#*/}"
      printf '%s\t%s\n' "$path_kind" "${candidate_path%/}"
    done < <(grep -oE "(^|[[:space:]=\"'(])/[A-Za-z0-9._+/-]+" <<<"$script_line" || true)
  done < "$pbs_script_path"
}

check_pbs_script() {
  local path_kind
  local literal_path
  local relative_path

  if ! grep -q 'CODE_COPY' "$pbs_script_path" || ! grep -q 'FROZEN_COMMIT' "$pbs_script_path"; then
    refuse "the PBS script does not use CODE_COPY and FROZEN_COMMIT: write it from the frozen-copy template of pragya-compute"
  fi

  while IFS=$'\t' read -r path_kind literal_path; do
    [[ -n "$literal_path" ]] || continue
    if workflow_path_is_inside "$literal_path" "$frozen_root"; then
      refuse "the PBS script names a path inside the frozen copies: $literal_path; use \$CODE_COPY"
      continue
    fi
    if workflow_path_is_inside "$literal_path" "$repository_root"; then
      relative_path="$(workflow_repository_relative_path "$literal_path" "$repository_root")"
      if [[ -n "$(git -C "$repository_root" ls-files -- "$(workflow_literal_pathspec "$relative_path")" | head -n 1)" ]]; then
        refuse "the PBS script names tracked content of the live repository: $literal_path; run code from \$CODE_COPY"
        continue
      fi
    fi
    if [[ "$path_kind" == "output" ]]; then
      literal_path="$(dirname "$literal_path")"
    fi
    if [[ ! -e "$literal_path" ]]; then
      refuse "the PBS script names a path that does not exist: $literal_path"
    fi
  done < <(literal_paths_of_script)
}

# --- the copy -----------------------------------------------------------------

# Reuses a copy that already holds the same commit; another job of this unit may
# be running from it.
create_or_reuse_code_copy() {
  local copy_commit
  local folder_name

  copy_was_created=0
  if [[ -e "$code_copy" ]]; then
    copy_commit="$(git -C "$code_copy" rev-parse HEAD 2>/dev/null || true)"
    [[ "$copy_commit" == "$frozen_commit" ]] ||
      workflow_fail "$code_copy exists but does not hold ${frozen_commit:0:12}; remove it with release_frozen_copies.sh"
    printf 'reusing the frozen copy %s\n' "$code_copy"
    return 0
  fi

  mkdir -p "$frozen_root"
  git -C "$repository_root" worktree add --detach --quiet "$code_copy" "$frozen_commit"
  copy_was_created=1

  # The copy has no untracked folders, so the trainers' default data and cache
  # paths, which are built from the trainer's own location, would point into the
  # copy. Each link sends them to the original folder instead.
  for folder_name in $LINKED_FOLDERS; do
    if [[ -e "$repository_root/$folder_name" && ! -e "$code_copy/$folder_name" ]]; then
      ln -s "$repository_root/$folder_name" "$code_copy/$folder_name"
    fi
  done

  # Read-only, so that a run which writes into the copy fails at once instead of
  # losing its output when the copy is removed. find does not follow the links.
  find "$code_copy" -not -type l -exec chmod a-w {} +
  printf 'created the frozen copy %s at %s\n' "$code_copy" "${frozen_commit:0:12}"
}

# Called when qsub fails, so that a refused submission leaves nothing behind.
remove_new_code_copy() {
  [[ "$copy_was_created" == "1" ]] || return 0
  unit_remove_frozen_copy "$repository_root" "$code_copy" "$frozen_root" || true
}

# --- submission ---------------------------------------------------------------

submit_job() {
  local qsub_variables
  local qsub_output

  qsub_variables="CODE_COPY=$code_copy,FROZEN_COMMIT=$frozen_commit"
  if [[ -n "$extra_variables" ]]; then
    qsub_variables="$qsub_variables,$extra_variables"
  fi

  if ! qsub_output="$(qsub -v "$qsub_variables" ${qsub_arguments+"${qsub_arguments[@]}"} "$pbs_script_path" 2>&1)"; then
    printf 'qsub failed; nothing was recorded:\n%s\n' "$qsub_output" >&2
    remove_new_code_copy
    exit 2
  fi
  job_id="$(tail -n 1 <<<"$qsub_output" | tr -d '[:space:]')"
  [[ -n "$job_id" ]] || workflow_fail "qsub printed no job ID: $qsub_output"
  printf 'submitted %s for cell(s) %s\n' "$job_id" "${cell_ids[*]}"
}

# One runs entry per cell; the cells of a packed job share the job ID and the copy.
record_runs() {
  local cell_id
  local submitted_at
  local log_folder
  local updated_task

  submitted_at="$(date -Is)"
  updated_task="$(mktemp)"
  cp "$task_json_path" "$updated_task"
  for cell_id in "${cell_ids[@]}"; do
    log_folder="$(workflow_repository_relative_path "$unit_folder/logs/$cell_id" "$repository_root")"
    jq --arg cell "$cell_id" --arg job "$job_id" --arg folder "$log_folder" \
       --arg at "$submitted_at" --arg commit "$frozen_commit" --arg copy "$code_copy" \
       '.runs = ((.runs // []) + [{cell_id: $cell, job_id: $job, log_folder: $folder,
          submitted_at: $at, implementation_commit: $commit, code_copy: $copy}])' \
       "$updated_task" > "$updated_task.next"
    mv "$updated_task.next" "$updated_task"
  done
  workflow_atomic_replace_from_file "$task_json_path" "$updated_task"
  rm -f "$updated_task"
  printf 'recorded %s run(s) in %s\n' "${#cell_ids[@]}" "$task_json_path"
}

parse_arguments "$@"
load_unit
check_unit_is_submittable
check_live_code_matches_commit
create_log_folders
check_pbs_script
if [[ "$refusal_count" -gt 0 ]]; then
  printf 'nothing was submitted: %s refusal(s)\n' "$refusal_count"
  exit 1
fi
create_or_reuse_code_copy
submit_job
record_runs
