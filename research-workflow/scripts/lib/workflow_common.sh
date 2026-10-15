#!/usr/bin/env bash

# Shared primitives for the workflow's shell-only safety helpers.

workflow_fail() {
  printf '%s: %s\n' "${WORKFLOW_PROGRAM_NAME:-research-workflow}" "$1" >&2
  exit 2
}

workflow_utc_timestamp() {
  date -u +%Y-%m-%dT%H:%M:%SZ
}

workflow_is_absolute_path() {
  [[ "$1" == /* ]]
}

workflow_path_has_control_character() {
  local candidate_path="$1"

  LC_ALL=C grep -q '[[:cntrl:]]' < <(printf '%s' "$candidate_path")
}

workflow_require_safe_path_text() {
  local candidate_path="$1"
  local description="$2"

  workflow_is_absolute_path "$candidate_path" ||
    workflow_fail "$description is not absolute: $candidate_path"
  if workflow_path_has_control_character "$candidate_path"; then
    workflow_fail "$description contains a control character or DEL"
  fi
}

workflow_require_canonical_existing_path() {
  local declared_path="$1"
  local description="$2"
  local resolved_path

  workflow_require_safe_path_text "$declared_path" "$description"
  resolved_path="$(realpath -e "$declared_path" 2>/dev/null || true)"
  [[ -n "$resolved_path" && "$resolved_path" == "$declared_path" ]] ||
    workflow_fail "$description is missing, non-canonical, or traverses a symlink: $declared_path"
}

workflow_require_canonical_future_path() {
  local declared_path="$1"
  local description="$2"
  local resolved_path

  workflow_require_safe_path_text "$declared_path" "$description"
  resolved_path="$(realpath -m "$declared_path")"
  [[ "$resolved_path" == "$declared_path" ]] ||
    workflow_fail "$description is non-canonical or traverses a symlink: $declared_path"
}

workflow_path_is_inside() {
  local candidate_path="$1"
  local container_path="$2"

  [[ "$candidate_path" == "$container_path" || "$candidate_path" == "$container_path"/* ]]
}

workflow_paths_overlap() {
  local first_path="$1"
  local second_path="$2"

  workflow_path_is_inside "$first_path" "$second_path" ||
    workflow_path_is_inside "$second_path" "$first_path"
}

workflow_repository_relative_path() {
  local absolute_path="$1"
  local repository_root="$2"

  if [[ "$absolute_path" == "$repository_root" ]]; then
    printf '.\n'
    return
  fi

  printf '%s\n' "${absolute_path#"$repository_root"/}"
}

workflow_literal_pathspec() {
  local repository_relative_path="$1"

  printf ':(top,literal)%s\n' "$repository_relative_path"
}

workflow_sha256_raw() {
  sha256sum "$1" | awk '{print $1}'
}

workflow_sha256_prefixed() {
  printf 'sha256:%s\n' "$(workflow_sha256_raw "$1")"
}

# The digest stored in task.json.approved_plan_hash: the SHA-256 of the whole
# PLAN.md. Plan amendments live inside PLAN.md, so every amendment changes the
# digest, and the agent records the new digest at the same time.
workflow_contract_digest() {
  local contract_path="$1"

  workflow_sha256_prefixed "$contract_path"
}

workflow_sync_path_if_supported() {
  local path_to_sync="$1"

  if command -v sync >/dev/null 2>&1; then
    sync -f "$path_to_sync" 2>/dev/null || true
  fi
}

workflow_atomic_replace_from_file() {
  local destination_path="$1"
  local source_path="$2"
  local temporary_path

  temporary_path="$(mktemp "${destination_path}.tmp.XXXXXX")"
  cp "$source_path" "$temporary_path"
  workflow_sync_path_if_supported "$temporary_path"
  mv -f "$temporary_path" "$destination_path"
  workflow_sync_path_if_supported "$(dirname "$destination_path")"
}
