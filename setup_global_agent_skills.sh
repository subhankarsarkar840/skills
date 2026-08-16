#!/usr/bin/env bash
set -euo pipefail

CANONICAL_INSTALL_HOME="/home/scai/phd/aiz228171"
CANONICAL_SKILLS_DIR="$CANONICAL_INSTALL_HOME/skills"
SKILLS=(
  docx
  pdf
  pptx
  kindle-epub
  deep-debug
  nodejs-glibc-old-linux
  vscode-remote-ssh-old-linux
  kimi-code-GLIBC-version-incompatibility-fix
  pragya-compute
  code-readability
  review-gate
  autonomous-campaign
  research-workflow
  experiment-record
  scout
  teach
  grill
  code-comprehension
  plan-comprehension
  response-readability
)

if (( $# != 0 )); then
  echo "Positional source overrides are not supported." >&2
  exit 1
fi

require_command() {
  local command_name="$1"

  if ! command -v "$command_name" >/dev/null 2>&1; then
    echo "Required command is unavailable: $command_name" >&2
    exit 1
  fi
}

require_command node
require_command realpath
require_command basename
require_command chmod
require_command cmp
require_command cp
require_command dirname
require_command id
require_command ln
require_command mkdir
require_command mktemp
require_command readlink
require_command rm
require_command rmdir
require_command stat

TEST_MODE="${SETUP_GLOBAL_AGENT_SKILLS_TEST_MODE:-0}"
TEST_HOME="${SETUP_GLOBAL_AGENT_SKILLS_TEST_HOME:-}"
TEST_SOURCE="${SETUP_GLOBAL_AGENT_SKILLS_TEST_SOURCE:-}"
TEST_FAILURE_POINT="${SETUP_GLOBAL_AGENT_SKILLS_TEST_FAILURE_POINT:-none}"
TEST_CONFIGURATION_DRIFT="${SETUP_GLOBAL_AGENT_SKILLS_TEST_CONFIGURATION_DRIFT:-none}"

require_canonical_test_directory() {
  local directory_path="$1"
  local directory_label="$2"
  local resolved_path

  if [[ ! -d "$directory_path" || -L "$directory_path" ]]; then
    echo "$directory_label must be an existing real directory: $directory_path" >&2
    exit 1
  fi

  resolved_path="$(realpath -e -- "$directory_path")"

  if [[ "$resolved_path" != "$directory_path" || "$directory_path" != /tmp/* ]]; then
    echo "$directory_label must be a canonical path below /tmp: $directory_path" >&2
    exit 1
  fi
}

reject_overlapping_test_paths() {
  local first_path="$1"
  local second_path="$2"

  if [[ "$first_path" == "$second_path" || "$first_path" == "$second_path"/* ]]; then
    echo "Test home and source must not overlap." >&2
    exit 1
  fi

  if [[ "$second_path" == "$first_path"/* ]]; then
    echo "Test home and source must not overlap." >&2
    exit 1
  fi
}

if [[ "$TEST_MODE" == "1" ]]; then
  if [[ -z "$TEST_HOME" || -z "$TEST_SOURCE" ]]; then
    echo "Test mode requires test home and source paths." >&2
    exit 1
  fi

  require_canonical_test_directory "$TEST_HOME" "Test home"
  require_canonical_test_directory "$TEST_SOURCE" "Test source"
  reject_overlapping_test_paths "$TEST_HOME" "$TEST_SOURCE"

  case "$TEST_FAILURE_POINT" in
    none|after_mutation|rollback_blocked)
      ;;
    *)
      echo "Unsupported installer test failure point: $TEST_FAILURE_POINT" >&2
      exit 1
      ;;
  esac

  case "$TEST_CONFIGURATION_DRIFT" in
    none|opencode|copilot|gemini)
      ;;
    *)
      echo "Unsupported installer test configuration drift: $TEST_CONFIGURATION_DRIFT" >&2
      exit 1
      ;;
  esac

  INSTALL_HOME="$TEST_HOME"
  GLOBAL_SKILLS_DIR="$TEST_SOURCE"
elif [[ "$TEST_MODE" == "0" ]]; then
  if [[ -n "$TEST_HOME" || -n "$TEST_SOURCE" ]]; then
    echo "Test paths require SETUP_GLOBAL_AGENT_SKILLS_TEST_MODE=1." >&2
    exit 1
  fi

  if [[ "$TEST_FAILURE_POINT" != "none" ]]; then
    echo "Failure injection requires SETUP_GLOBAL_AGENT_SKILLS_TEST_MODE=1." >&2
    exit 1
  fi

  if [[ "$TEST_CONFIGURATION_DRIFT" != "none" ]]; then
    echo "Drift injection requires SETUP_GLOBAL_AGENT_SKILLS_TEST_MODE=1." >&2
    exit 1
  fi

  INSTALL_HOME="$CANONICAL_INSTALL_HOME"
  GLOBAL_SKILLS_DIR="$CANONICAL_SKILLS_DIR"
else
  echo "SETUP_GLOBAL_AGENT_SKILLS_TEST_MODE must be 0 or 1." >&2
  exit 1
fi

if [[ ! -d "$INSTALL_HOME" || -L "$INSTALL_HOME" ]]; then
  echo "Installation home must be a real directory: $INSTALL_HOME" >&2
  exit 1
fi

if [[ "$(realpath -e -- "$INSTALL_HOME")" != "$INSTALL_HOME" ]]; then
  echo "Installation home is not canonical: $INSTALL_HOME" >&2
  exit 1
fi

if [[ ! -d "$GLOBAL_SKILLS_DIR" || -L "$GLOBAL_SKILLS_DIR" ]]; then
  echo "Skills root must be a real directory: $GLOBAL_SKILLS_DIR" >&2
  exit 1
fi

if [[ "$(realpath -e -- "$GLOBAL_SKILLS_DIR")" != "$GLOBAL_SKILLS_DIR" ]]; then
  echo "Skills root is not canonical: $GLOBAL_SKILLS_DIR" >&2
  exit 1
fi

SKILL_DISCOVERY_ROOTS=(
  "$INSTALL_HOME/.agents/skills"
  "$INSTALL_HOME/.codex/skills"
  "$INSTALL_HOME/.claude/skills"
  "$INSTALL_HOME/.claude-acc-sonu/skills"
  "$INSTALL_HOME/.kimi-code/skills"
  "$INSTALL_HOME/.kimi/skills"
  "$INSTALL_HOME/.config/opencode/skills"
)

OPENCODE_CONFIG="$INSTALL_HOME/.config/opencode/opencode.jsonc"
LEGACY_OPENCODE_CONFIG="$INSTALL_HOME/.config/opencode/opencode.json"

if [[ "$(uname)" == "Darwin" ]]; then
  COPILOT_SETTINGS="$INSTALL_HOME/Library/Application Support/Code/User/settings_copilot_global.json"
else
  COPILOT_SETTINGS="$INSTALL_HOME/.config/Code/User/settings_copilot_global.json"
fi

GEMINI_EXTENSIONS_DIR="$INSTALL_HOME/.gemini/extensions"
GEMINI_ENABLEMENT="$GEMINI_EXTENSIONS_DIR/extension-enablement.json"
CONFIGURATION_PATHS=(
  "$OPENCODE_CONFIG"
  "$COPILOT_SETTINGS"
  "$GEMINI_ENABLEMENT"
)

printf -v INSTALLER_SKILL_NAMES '%s\n' "${SKILLS[@]}"
export COPILOT_SETTINGS
export GEMINI_ENABLEMENT
export GLOBAL_SKILLS_DIR
export INSTALLER_SKILL_NAMES
export INSTALL_HOME
export OPENCODE_CONFIG

INSTALLER_USER_ID="$(id -u)"

assert_location_under_install_home() {
  local requested_path="$1"
  local parent_directory
  local resolved_parent
  local resolved_location

  parent_directory="$(dirname -- "$requested_path")"
  resolved_parent="$(realpath -m -- "$parent_directory")"
  resolved_location="$resolved_parent/$(basename -- "$requested_path")"

  if [[ "$resolved_location" != "$INSTALL_HOME"/* ]]; then
    echo "Destination escapes the installation home: $requested_path" >&2
    exit 1
  fi
}

existing_destination_component_is_safe() {
  local current_path="$1"
  local directory_mode
  local directory_owner
  local permission_bits

  if [[ -L "$current_path" ]]; then
    echo "Destination path contains a symbolic link: $current_path" >&2
    return 1
  fi

  if [[ ! -e "$current_path" ]]; then
    return 0
  fi

  if [[ ! -d "$current_path" ]]; then
    echo "Destination component is not a directory: $current_path" >&2
    return 1
  fi

  directory_owner="$(stat -c '%u' -- "$current_path")"

  if [[ "$directory_owner" != "$INSTALLER_USER_ID" ]]; then
    echo "Destination directory is not owned by the installer user: $current_path" >&2
    return 1
  fi

  directory_mode="$(stat -c '%a' -- "$current_path")"
  permission_bits=$((8#$directory_mode))

  if (( (permission_bits & 0022) != 0 )); then
    echo "Destination directory is writable by another user: $current_path" >&2
    return 1
  fi
}

destination_components_are_safe() {
  local requested_path="$1"
  local relative_path
  local current_path="$INSTALL_HOME"
  local path_components=()

  if [[ "$requested_path" == "$INSTALL_HOME" ]]; then
    relative_path=""
  elif [[ "$requested_path" == "$INSTALL_HOME"/* ]]; then
    relative_path="${requested_path#"$INSTALL_HOME"/}"
  else
    echo "Destination is outside the installation home: $requested_path" >&2
    return 1
  fi

  if [[ -n "$relative_path" ]]; then
    IFS='/' read -r -a path_components <<< "$relative_path"
  fi

  for path_component in "" "${path_components[@]}"; do
    if [[ -n "$path_component" ]]; then
      current_path="$current_path/$path_component"
    fi

    if ! existing_destination_component_is_safe "$current_path"; then
      return 1
    fi
  done
}

reject_unsafe_destination_components() {
  local requested_path="$1"

  if ! destination_components_are_safe "$requested_path"; then
    exit 1
  fi
}

require_creatable_directory() {
  local requested_directory="$1"
  local existing_ancestor="$requested_directory"

  assert_location_under_install_home "$requested_directory"
  reject_unsafe_destination_components "$requested_directory"

  while [[ ! -e "$existing_ancestor" && ! -L "$existing_ancestor" ]]; do
    existing_ancestor="$(dirname -- "$existing_ancestor")"
  done

  if [[ ! -d "$existing_ancestor" ]]; then
    echo "Destination ancestor is not a directory: $existing_ancestor" >&2
    exit 1
  fi

  if [[ ! -w "$existing_ancestor" ]]; then
    echo "Destination ancestor is not writable: $existing_ancestor" >&2
    exit 1
  fi
}

preflight_skill_target() {
  local target_path="$1"

  assert_location_under_install_home "$target_path"

  if [[ -e "$target_path" && ! -L "$target_path" ]]; then
    echo "Refusing to replace a real skill path: $target_path" >&2
    exit 1
  fi
}

assert_not_writable_by_others() {
  local checked_path="$1"
  local description="$2"
  local path_mode

  path_mode="$(stat -c '%a' -- "$checked_path")"

  if (( (8#$path_mode & 0022) != 0 )); then
    echo "$description is writable by another user: $checked_path" >&2
    exit 1
  fi
}

for skill in "${SKILLS[@]}"; do
  skill_directory="$GLOBAL_SKILLS_DIR/$skill"

  if [[ ! -d "$skill_directory" || -L "$skill_directory" ]]; then
    echo "Skill folder must be a real directory: $skill_directory" >&2
    exit 1
  fi

  if [[ ! -f "$skill_directory/SKILL.md" || -L "$skill_directory/SKILL.md" ]]; then
    echo "Skill entry point must be a real file: $skill_directory/SKILL.md" >&2
    exit 1
  fi

  # Every discovery root links straight at this folder, so a source another user
  # can write would let them change what every agent loads.
  assert_not_writable_by_others "$skill_directory" "Skill folder"
  assert_not_writable_by_others "$skill_directory/SKILL.md" "Skill entry point"
done

for skills_root in "${SKILL_DISCOVERY_ROOTS[@]}"; do
  if [[ -L "$skills_root" && ! -d "$skills_root" ]]; then
    echo "Skill root is a broken link: $skills_root" >&2
    exit 1
  fi

  if [[ -e "$skills_root" && ! -d "$skills_root" ]]; then
    echo "Skill root is not a directory: $skills_root" >&2
    exit 1
  fi

  require_creatable_directory "$skills_root"

  for skill in "${SKILLS[@]}"; do
    preflight_skill_target "$skills_root/$skill"
  done
done

require_creatable_directory "$GEMINI_EXTENSIONS_DIR"

for skill in "${SKILLS[@]}"; do
  gemini_source="$GLOBAL_SKILLS_DIR/$skill/gemini"

  if [[ -L "$gemini_source" || ( -e "$gemini_source" && ! -d "$gemini_source" ) ]]; then
    echo "Gemini adapter must be a real directory: $gemini_source" >&2
    exit 1
  fi

  if [[ -d "$gemini_source" ]]; then
    preflight_skill_target "$GEMINI_EXTENSIONS_DIR/$skill"
  fi
done

for configuration_path in "${CONFIGURATION_PATHS[@]}"; do
  assert_location_under_install_home "$configuration_path"

  if [[ -L "$configuration_path" ]]; then
    echo "Refusing to replace a configuration symlink: $configuration_path" >&2
    exit 1
  fi

  if [[ -e "$configuration_path" && ! -f "$configuration_path" ]]; then
    echo "Configuration path is not a regular file: $configuration_path" >&2
    exit 1
  fi

  if [[ -f "$configuration_path" && ! -w "$configuration_path" ]]; then
    echo "Configuration file is not writable: $configuration_path" >&2
    exit 1
  fi

  # A configuration another user can write cannot be trusted between this
  # preflight and the rewrite below, so refuse it the same way we refuse a
  # group- or world-writable destination directory.
  if [[ -f "$configuration_path" ]]; then
    assert_not_writable_by_others "$configuration_path" "Configuration file"
  fi

  if [[ -f "$configuration_path" && "$(stat -c '%h' "$configuration_path")" != "1" ]]; then
    echo "Configuration with multiple hard links is unsupported: $configuration_path" >&2
    exit 1
  fi

  require_creatable_directory "$(dirname -- "$configuration_path")"
done

assert_location_under_install_home "$LEGACY_OPENCODE_CONFIG"

if [[ -e "$LEGACY_OPENCODE_CONFIG" || -L "$LEGACY_OPENCODE_CONFIG" ]]; then
  echo "Legacy OpenCode configuration requires manual reconciliation: $LEGACY_OPENCODE_CONFIG" >&2
  exit 1
fi

# OpenCode's observed .jsonc is strict JSON. Comments or trailing commas fail closed.
node <<'NODE'
const fs = require("fs");

if (fs.constants.O_NOFOLLOW === undefined) {
  throw new Error("Node does not expose O_NOFOLLOW for safe configuration writes.");
}

function readExistingObject(filePath) {
  if (!fs.existsSync(filePath)) {
    return {};
  }

  const fileDetails = fs.lstatSync(filePath);
  if (!fileDetails.isFile() || fileDetails.isSymbolicLink()) {
    throw new Error(`Configuration is not a real file: ${filePath}`);
  }

  const raw = fs.readFileSync(filePath, "utf8").trim();
  if (!raw) {
    return {};
  }

  const parsed = JSON.parse(raw);
  if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
    throw new Error(`Configuration root must be a JSON object: ${filePath}`);
  }

  return parsed;
}

function validateOpenCodeConfiguration() {
  const config = readExistingObject(process.env.OPENCODE_CONFIG);

  if (config.skills !== undefined) {
    if (!config.skills || typeof config.skills !== "object" || Array.isArray(config.skills)) {
      throw new Error("OpenCode skills must be an object.");
    }
  }

  if (config.skills && config.skills.paths !== undefined) {
    if (!Array.isArray(config.skills.paths)) {
      throw new Error("OpenCode skills.paths must be an array.");
    }

    for (const configuredPath of config.skills.paths) {
      if (typeof configuredPath !== "string" || configuredPath.length === 0) {
        throw new Error("Every OpenCode skills.paths entry must be a non-empty string.");
      }
    }
  }
}

function validateCopilotConfiguration() {
  const settings = readExistingObject(process.env.COPILOT_SETTINGS);
  const instructionKey = "github.copilot.chat.codeGeneration.instructions";

  if (settings[instructionKey] !== undefined && !Array.isArray(settings[instructionKey])) {
    throw new Error("Copilot code-generation instructions must be an array.");
  }
}

function validateGeminiConfiguration() {
  const data = readExistingObject(process.env.GEMINI_ENABLEMENT);
  const skillNames = process.env.INSTALLER_SKILL_NAMES.split("\n");

  for (const skillName of skillNames) {
    if (!skillName || data[skillName] === undefined) {
      continue;
    }

    const entry = data[skillName];
    if (!entry || typeof entry !== "object" || Array.isArray(entry)) {
      throw new Error(`Gemini enablement entry must be an object: ${skillName}`);
    }

    if (entry.overrides !== undefined && !Array.isArray(entry.overrides)) {
      throw new Error(`Gemini overrides must be an array: ${skillName}`);
    }

    if (Array.isArray(entry.overrides)) {
      for (const overridePath of entry.overrides) {
        if (typeof overridePath !== "string" || overridePath.length === 0) {
          throw new Error(`Every Gemini override must be a non-empty string: ${skillName}`);
        }
      }
    }
  }
}

validateOpenCodeConfiguration();
validateCopilotConfiguration();
validateGeminiConfiguration();
NODE

ALL_LINK_PATHS=()
declare -A LINK_EXISTED
declare -A ORIGINAL_LINK_TARGET
declare -A ORIGINAL_LINK_MTIME

record_original_link_state() {
  local link_path="$1"

  reject_unsafe_destination_components "$(dirname -- "$link_path")"
  ALL_LINK_PATHS+=("$link_path")

  if [[ -L "$link_path" ]]; then
    LINK_EXISTED["$link_path"]=1
    ORIGINAL_LINK_TARGET["$link_path"]="$(readlink -- "$link_path")"
    # A rollback has to hand back the link exactly as it was found, timestamp
    # included, so record the mtime alongside the target.
    ORIGINAL_LINK_MTIME["$link_path"]="$(stat -c '%y' -- "$link_path")"
    return
  fi

  if [[ -e "$link_path" ]]; then
    echo "Skill target changed before backup: $link_path" >&2
    exit 1
  fi

  LINK_EXISTED["$link_path"]=0
}

for skills_root in "${SKILL_DISCOVERY_ROOTS[@]}"; do
  for skill in "${SKILLS[@]}"; do
    link_path="$skills_root/$skill"
    record_original_link_state "$link_path"
  done
done

for skill in "${SKILLS[@]}"; do
  gemini_source="$GLOBAL_SKILLS_DIR/$skill/gemini"

  if [[ ! -e "$gemini_source" && ! -L "$gemini_source" ]]; then
    continue
  fi

  if [[ ! -d "$gemini_source" || -L "$gemini_source" ]]; then
    echo "Gemini adapter changed before backup: $gemini_source" >&2
    exit 1
  fi

  link_path="$GEMINI_EXTENSIONS_DIR/$skill"
  record_original_link_state "$link_path"
done

DIRECTORIES_REQUIRED=(
  "${SKILL_DISCOVERY_ROOTS[@]}"
  "$GEMINI_EXTENSIONS_DIR"
  "$(dirname -- "$OPENCODE_CONFIG")"
  "$(dirname -- "$COPILOT_SETTINGS")"
)
CREATED_DIRECTORIES=()

retain_unfinished_backup() {
  local exit_status=$?
  trap - EXIT
  echo "Installer stopped before mutation; retained backup directory: $BACKUP_DIRECTORY" >&2
  exit "$exit_status"
}

BACKUP_DIRECTORY="$(mktemp -d /tmp/global-skill-install.XXXXXX)"
trap retain_unfinished_backup EXIT

if [[ -L "$BACKUP_DIRECTORY" || "$BACKUP_DIRECTORY" != /tmp/global-skill-install.* ]]; then
  echo "Unsafe backup directory: $BACKUP_DIRECTORY" >&2
  exit 1
fi

# Announce the backup location before any mutation, so the operator can find the
# rollback material whether this run succeeds, stops early, or rolls back.
echo "Backup directory for this run: $BACKUP_DIRECTORY" >&2

declare -A CONFIGURATION_EXISTED
declare -A CONFIGURATION_BACKUP
backup_index=0
BACKUP_MANIFEST="$BACKUP_DIRECTORY/path-manifest.txt"

{
  printf 'install_home\t%q\n' "$INSTALL_HOME"
  printf 'skills_source\t%q\n' "$GLOBAL_SKILLS_DIR"

  for link_path in "${ALL_LINK_PATHS[@]}"; do
    if [[ "${LINK_EXISTED[$link_path]}" == "1" ]]; then
      printf 'link\t%q\tpresent\t%q\n' "$link_path" "${ORIGINAL_LINK_TARGET[$link_path]}"
    else
      printf 'link\t%q\tabsent\n' "$link_path"
    fi
  done

  for configuration_path in "${CONFIGURATION_PATHS[@]}"; do
    printf 'configuration\t%q\n' "$configuration_path"
  done
} > "$BACKUP_MANIFEST"

chmod 600 "$BACKUP_MANIFEST"

for configuration_path in "${CONFIGURATION_PATHS[@]}"; do
  reject_unsafe_destination_components "$(dirname -- "$configuration_path")"

  if [[ -L "$configuration_path" || ( -e "$configuration_path" && ! -f "$configuration_path" ) ]]; then
    echo "Configuration changed before backup: $configuration_path" >&2
    exit 1
  fi

  if [[ -f "$configuration_path" ]]; then
    backup_path="$BACKUP_DIRECTORY/configuration-$backup_index"

    if [[ "$(stat -c '%h' -- "$configuration_path")" != "1" ]]; then
      echo "Configuration gained another hard link before backup: $configuration_path" >&2
      exit 1
    fi

    if ! cp -a -- "$configuration_path" "$backup_path"; then
      echo "Configuration backup failed; retained backup directory: $BACKUP_DIRECTORY" >&2
      exit 1
    fi

    CONFIGURATION_EXISTED["$configuration_path"]=1
    CONFIGURATION_BACKUP["$configuration_path"]="$backup_path"
    printf 'backup\t%q\t%q\n' "$configuration_path" "$backup_path" >> "$BACKUP_MANIFEST"
    backup_index=$((backup_index + 1))
  else
    CONFIGURATION_EXISTED["$configuration_path"]=0
  fi
done

ensure_directory_tree() {
  local requested_directory="$1"
  local relative_path="${requested_directory#"$INSTALL_HOME"/}"
  local current_path="$INSTALL_HOME"
  local path_components=()

  assert_location_under_install_home "$requested_directory"
  reject_unsafe_destination_components "$requested_directory"
  IFS='/' read -r -a path_components <<< "$relative_path"

  for path_component in "${path_components[@]}"; do
    current_path="$current_path/$path_component"

    if [[ -d "$current_path" && ! -L "$current_path" ]]; then
      continue
    fi

    if [[ -e "$current_path" || -L "$current_path" ]]; then
      echo "Directory component is unsafe: $current_path" >&2
      return 1
    fi

    # Record intent before mkdir so an interrupted mutation remains recoverable.
    CREATED_DIRECTORIES+=("$current_path")
    printf 'created_directory\t%q\n' "$current_path" >> "$BACKUP_MANIFEST"
    reject_unsafe_destination_components "$(dirname -- "$current_path")"
    mkdir -m 700 -- "$current_path"
    reject_unsafe_destination_components "$current_path"
  done
}

configuration_metadata_matches() {
  local backup_path="$1"
  local configuration_path="$2"
  local backup_metadata
  local restored_metadata

  backup_metadata="$(stat -c '%a:%u:%g:%Y' "$backup_path")"
  restored_metadata="$(stat -c '%a:%u:%g:%Y' "$configuration_path")"
  [[ "$restored_metadata" == "$backup_metadata" ]]
}

configuration_restore_matches() {
  local backup_path="$1"
  local configuration_path="$2"

  if ! cmp -s -- "$backup_path" "$configuration_path"; then
    return 1
  fi

  configuration_metadata_matches "$backup_path" "$configuration_path"
}

restore_original_link() {
  local link_path="$1"
  local original_target="${ORIGINAL_LINK_TARGET[$link_path]}"

  destination_components_are_safe "$(dirname -- "$link_path")" || return 1

  if [[ -e "$link_path" && ! -L "$link_path" ]]; then
    echo "Unexpected non-link blocks link restore: $link_path" >&2
    return 1
  fi

  ln -sfnT -- "$original_target" "$link_path" || return 1
  touch -h -d "${ORIGINAL_LINK_MTIME[$link_path]}" -- "$link_path" || return 1

  if [[ ! -L "$link_path" || "$(readlink -- "$link_path")" != "$original_target" ]]; then
    echo "Restored link did not verify: $link_path" >&2
    return 1
  fi
}

remove_installed_link() {
  local link_path="$1"

  if [[ ! -e "$link_path" && ! -L "$link_path" ]]; then
    return 0
  fi

  destination_components_are_safe "$(dirname -- "$link_path")" || return 1

  if [[ ! -L "$link_path" ]]; then
    echo "Unexpected non-link blocks link rollback: $link_path" >&2
    return 1
  fi

  rm -f -- "$link_path" || return 1

  if [[ -e "$link_path" || -L "$link_path" ]]; then
    echo "Removed link still exists: $link_path" >&2
    return 1
  fi
}

rollback_link() {
  local link_path="$1"
  local restore_status

  if [[ "${LINK_EXISTED[$link_path]}" == "1" ]]; then
    restore_original_link "$link_path"
    # Capture and return the status explicitly. A bare `return` here did not
    # propagate the restore result, so every rollback reported failure.
    restore_status=$?
    return "$restore_status"
  fi

  remove_installed_link "$link_path"
}

restore_configuration() {
  local configuration_path="$1"
  local backup_path="${CONFIGURATION_BACKUP[$configuration_path]}"

  destination_components_are_safe "$(dirname -- "$configuration_path")" || return 1

  if [[ -L "$configuration_path" || ( -e "$configuration_path" && ! -f "$configuration_path" ) ]]; then
    echo "Unsafe path blocks configuration restore: $configuration_path" >&2
    return 1
  fi

  cp -a -- "$backup_path" "$configuration_path" || return 1

  if ! configuration_restore_matches "$backup_path" "$configuration_path"; then
    echo "Restored configuration did not verify: $configuration_path" >&2
    return 1
  fi
}

remove_installed_configuration() {
  local configuration_path="$1"

  if [[ ! -e "$configuration_path" && ! -L "$configuration_path" ]]; then
    return 0
  fi

  destination_components_are_safe "$(dirname -- "$configuration_path")" || return 1

  if [[ ! -f "$configuration_path" || -L "$configuration_path" ]]; then
    echo "Unexpected path blocks configuration rollback: $configuration_path" >&2
    return 1
  fi

  rm -f -- "$configuration_path" || return 1

  if [[ -e "$configuration_path" || -L "$configuration_path" ]]; then
    echo "Removed configuration still exists: $configuration_path" >&2
    return 1
  fi
}

rollback_configuration() {
  local configuration_path="$1"
  local restore_status

  if [[ "${CONFIGURATION_EXISTED[$configuration_path]}" == "1" ]]; then
    restore_configuration "$configuration_path"
    # Same explicit-status rule as rollback_link above.
    restore_status=$?
    return "$restore_status"
  fi

  remove_installed_configuration "$configuration_path"
}

remove_created_directory() {
  local directory_path="$1"

  if [[ ! -e "$directory_path" && ! -L "$directory_path" ]]; then
    return 0
  fi

  destination_components_are_safe "$directory_path" || return 1
  rmdir -- "$directory_path" || return 1

  if [[ -e "$directory_path" || -L "$directory_path" ]]; then
    echo "Removed directory still exists: $directory_path" >&2
    return 1
  fi
}

rollback_installation() {
  local rollback_failed=0

  for link_path in "${ALL_LINK_PATHS[@]}"; do
    if ! rollback_link "$link_path"; then
      echo "Could not roll back link: $link_path" >&2
      rollback_failed=1
    fi
  done

  for configuration_path in "${CONFIGURATION_PATHS[@]}"; do
    if ! rollback_configuration "$configuration_path"; then
      echo "Could not roll back configuration: $configuration_path" >&2
      rollback_failed=1
    fi
  done

  for (( directory_index=${#CREATED_DIRECTORIES[@]} - 1; directory_index >= 0; directory_index-- )); do
    directory_path="${CREATED_DIRECTORIES[$directory_index]}"

    if ! remove_created_directory "$directory_path"; then
      echo "Could not remove created directory: $directory_path" >&2
      rollback_failed=1
    fi
  done

  (( rollback_failed == 0 ))
}

delete_backup_directory() {
  if [[ ! -d "$BACKUP_DIRECTORY" || -L "$BACKUP_DIRECTORY" ]]; then
    echo "Refusing to delete missing or linked backup path: $BACKUP_DIRECTORY" >&2
    return 1
  fi

  if [[ "$BACKUP_DIRECTORY" != /tmp/global-skill-install.* ]]; then
    echo "Refusing to delete unsafe backup path: $BACKUP_DIRECTORY" >&2
    return 1
  fi

  if [[ "$(realpath -e -- "$BACKUP_DIRECTORY")" != "$BACKUP_DIRECTORY" ]]; then
    echo "Refusing to delete non-canonical backup path: $BACKUP_DIRECTORY" >&2
    return 1
  fi

  if [[ "$(stat -c '%u' -- "$BACKUP_DIRECTORY")" != "$INSTALLER_USER_ID" ]]; then
    echo "Refusing to delete a backup owned by another user: $BACKUP_DIRECTORY" >&2
    return 1
  fi

  if ! rm -rf -- "$BACKUP_DIRECTORY"; then
    echo "Could not delete backup directory: $BACKUP_DIRECTORY" >&2
    return 1
  fi

  if [[ -e "$BACKUP_DIRECTORY" || -L "$BACKUP_DIRECTORY" ]]; then
    echo "Backup directory still exists: $BACKUP_DIRECTORY" >&2
    return 1
  fi
}

INSTALLATION_SUCCEEDED=0

finish_or_rollback() {
  local exit_status=$?
  trap - EXIT

  if [[ "$INSTALLATION_SUCCEEDED" == "1" && "$exit_status" == "0" ]]; then
    if ! delete_backup_directory; then
      echo "Installation succeeded, but backup cleanup failed: $BACKUP_DIRECTORY" >&2
      exit 1
    fi

    exit "$exit_status"
  fi

  echo "Installation failed; restoring previous links and configuration." >&2

  if ! rollback_installation; then
    echo "Rollback incomplete; retained backup directory: $BACKUP_DIRECTORY" >&2
    exit 1
  fi

  if ! delete_backup_directory; then
    echo "Rollback succeeded, but backup cleanup failed: $BACKUP_DIRECTORY" >&2
    exit 1
  fi

  if (( exit_status == 0 )); then
    exit_status=1
  fi

  exit "$exit_status"
}

trap finish_or_rollback EXIT

ensure_skill_links() {
  local skills_root="$1"
  local target_path

  for skill in "${SKILLS[@]}"; do
    target_path="$skills_root/$skill"
    reject_unsafe_destination_components "$skills_root"
    preflight_skill_target "$target_path"
    ln -sfnT -- "$GLOBAL_SKILLS_DIR/$skill" "$target_path"
  done
}

for directory_path in "${DIRECTORIES_REQUIRED[@]}"; do
  ensure_directory_tree "$directory_path"
done

for skills_root in "${SKILL_DISCOVERY_ROOTS[@]}"; do
  ensure_skill_links "$skills_root"
done

# Simulate another process rewriting one configuration after it was backed up. The
# check below is what this exercises; nothing here runs outside test mode.
inject_test_configuration_drift() {
  local drift_path

  case "$TEST_CONFIGURATION_DRIFT" in
    none)
      return 0
      ;;
    opencode)
      drift_path="$OPENCODE_CONFIG"
      ;;
    copilot)
      drift_path="$COPILOT_SETTINGS"
      ;;
    gemini)
      drift_path="$GEMINI_ENABLEMENT"
      ;;
  esac

  printf '%s\n' '{"driftedAfterBackup":true}' > "$drift_path"
}

# Another process can rewrite a configuration between the backup taken above and the
# atomic replacement below. Rewriting it then would destroy that change, and the
# stale backup would restore the wrong bytes during rollback. Confirm every
# configuration still matches what was backed up before touching any of them.
configurations_still_match_backup() {
  local configuration_path

  for configuration_path in "${CONFIGURATION_PATHS[@]}"; do
    if [[ "${CONFIGURATION_EXISTED[$configuration_path]}" == "1" ]]; then
      if [[ ! -f "$configuration_path" || -L "$configuration_path" ]]; then
        echo "Configuration changed type after backup: $configuration_path" >&2
        return 1
      fi

      if ! cmp -s -- "${CONFIGURATION_BACKUP[$configuration_path]}" "$configuration_path"; then
        echo "Configuration changed after backup: $configuration_path" >&2
        return 1
      fi
    elif [[ -e "$configuration_path" || -L "$configuration_path" ]]; then
      echo "Configuration appeared after backup: $configuration_path" >&2
      return 1
    fi
  done

  return 0
}

inject_test_configuration_drift

if ! configurations_still_match_backup; then
  exit 1
fi

# A pathname can still be swapped between checks and writes on a hostile filesystem.
# Revalidate in Node immediately before each atomic configuration replacement.

# Update every JSON configuration through one validated, atomic Node path.
node <<'NODE'
const fs = require("fs");
const path = require("path");

const globalSkillsDir = process.env.GLOBAL_SKILLS_DIR;
const installHome = process.env.INSTALL_HOME;

function assertPathUnderInstallHome(filePath) {
  const relativePath = path.relative(installHome, filePath);
  const escapesHome = relativePath === ".." || relativePath.startsWith(`..${path.sep}`);

  if (!relativePath || path.isAbsolute(relativePath) || escapesHome) {
    throw new Error(`Destination escapes the installation home: ${filePath}`);
  }
}

function assertSafeDirectory(directoryPath) {
  const directoryDetails = fs.lstatSync(directoryPath);

  if (!directoryDetails.isDirectory() || directoryDetails.isSymbolicLink()) {
    throw new Error(`Destination ancestor is not a real directory: ${directoryPath}`);
  }

  if (directoryDetails.uid !== process.getuid()) {
    throw new Error(`Destination ancestor has the wrong owner: ${directoryPath}`);
  }

  if ((directoryDetails.mode & 0o022) !== 0) {
    throw new Error(`Destination ancestor is writable by another user: ${directoryPath}`);
  }
}

function assertSafeDestinationParent(filePath) {
  const parentPath = path.dirname(filePath);
  const relativeParent = path.relative(installHome, parentPath);
  let currentPath = installHome;

  assertPathUnderInstallHome(filePath);
  assertSafeDirectory(currentPath);

  if (!relativeParent) {
    return;
  }

  for (const pathComponent of relativeParent.split(path.sep)) {
    currentPath = path.join(currentPath, pathComponent);
    assertSafeDirectory(currentPath);
  }
}

function assertTemporaryFileIdentity(filePath, expectedIdentity) {
  const fileDetails = fs.lstatSync(filePath);
  const identityMatches = fileDetails.dev === expectedIdentity.dev && fileDetails.ino === expectedIdentity.ino;

  if (!fileDetails.isFile() || fileDetails.isSymbolicLink() || !identityMatches) {
    throw new Error(`Temporary configuration changed unexpectedly: ${filePath}`);
  }
}

function readJsonObject(filePath) {
  if (!fs.existsSync(filePath)) {
    return {};
  }

  const fileDetails = fs.lstatSync(filePath);
  if (!fileDetails.isFile() || fileDetails.isSymbolicLink()) {
    throw new Error(`Configuration is not a real file: ${filePath}`);
  }

  const raw = fs.readFileSync(filePath, "utf8").trim();
  if (!raw) {
    return {};
  }

  const parsed = JSON.parse(raw);
  if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
    throw new Error(`Configuration root must be a JSON object: ${filePath}`);
  }

  return parsed;
}

function writeJsonAtomically(filePath, value) {
  const temporaryPath = `${filePath}.setup-global-skills-${process.pid}.tmp`;
  const serialized = `${JSON.stringify(value, null, 2)}\n`;
  const creationFlags = fs.constants.O_WRONLY | fs.constants.O_CREAT | fs.constants.O_EXCL | fs.constants.O_NOFOLLOW;
  let outputMode = 0o600;
  let temporaryFileDescriptor;
  let temporaryFileCreated = false;
  let temporaryFileIdentity;

  if (fs.existsSync(filePath)) {
    const existingFile = fs.lstatSync(filePath);

    if (!existingFile.isFile() || existingFile.isSymbolicLink()) {
      throw new Error(`Configuration is not a real file: ${filePath}`);
    }

    if (existingFile.nlink !== 1) {
      throw new Error(`Configuration has multiple hard links: ${filePath}`);
    }

    outputMode = existingFile.mode & 0o7777;
  }

  try {
    assertSafeDestinationParent(filePath);
    temporaryFileDescriptor = fs.openSync(temporaryPath, creationFlags, outputMode);
    temporaryFileCreated = true;
    const temporaryDetails = fs.fstatSync(temporaryFileDescriptor);
    temporaryFileIdentity = { dev: temporaryDetails.dev, ino: temporaryDetails.ino };
    fs.writeFileSync(temporaryFileDescriptor, serialized);
    fs.fchmodSync(temporaryFileDescriptor, outputMode);
    fs.closeSync(temporaryFileDescriptor);
    temporaryFileDescriptor = undefined;
    assertSafeDestinationParent(filePath);
    assertTemporaryFileIdentity(temporaryPath, temporaryFileIdentity);
    fs.renameSync(temporaryPath, filePath);
    temporaryFileCreated = false;
  } finally {
    if (temporaryFileDescriptor !== undefined) {
      fs.closeSync(temporaryFileDescriptor);
    }

    if (temporaryFileCreated && fs.existsSync(temporaryPath)) {
      assertSafeDestinationParent(filePath);
      assertTemporaryFileIdentity(temporaryPath, temporaryFileIdentity);
      fs.unlinkSync(temporaryPath);
    }
  }
}

function updateOpenCodeConfiguration() {
  const filePath = process.env.OPENCODE_CONFIG;
  const config = readJsonObject(filePath);

  if (config.skills === undefined) {
    config.skills = {};
  }

  let configuredPaths = [];

  if (Array.isArray(config.skills.paths)) {
    configuredPaths = config.skills.paths;
  }

  const preservedPaths = [];
  for (const configuredPath of configuredPaths) {
    if (configuredPath !== globalSkillsDir) {
      preservedPaths.push(configuredPath);
    }
  }

  config.skills.paths = [globalSkillsDir, ...preservedPaths];
  writeJsonAtomically(filePath, config);
}

const copilotInstructionMarker = "[global-skills-installer:pptx-office-math-v1]";

function buildTargetCopilotInstruction() {
  return [
    copilotInstructionMarker,
    "For .pptx generation in JavaScript (PptxGenJS), if editable equations are requested, do not use equation images.",
    "Generate placeholder equation text, then post-process slide XML to replace matching runs with Office Math (a14:m + m:oMathPara),",
    "preserving font size and validating by checking <a14:m> tags.",
    `Use global skills under ${globalSkillsDir} (especially ${globalSkillsDir}/pptx/pptxgenjs.md).`,
  ].join(" ");
}

const targetCopilotInstruction = buildTargetCopilotInstruction();

function isManagedCopilotInstruction(instructionText) {
  const isBareMarker = instructionText === copilotInstructionMarker;
  const hasManagedPrefix = instructionText.startsWith(`${copilotInstructionMarker} `);
  return isBareMarker || hasManagedPrefix;
}

function normalizeCopilotItems(originalItems) {
  const normalizedItems = [];
  let foundManagedInstruction = false;

  for (const item of originalItems) {
    if (!item || typeof item !== "object" || Array.isArray(item)) {
      normalizedItems.push(item);
      continue;
    }

    if (typeof item.text !== "string") {
      normalizedItems.push(item);
      continue;
    }

    if (!isManagedCopilotInstruction(item.text)) {
      normalizedItems.push(item);
      continue;
    }

    if (foundManagedInstruction) {
      continue;
    }

    foundManagedInstruction = true;
    normalizedItems.push({ ...item, text: targetCopilotInstruction });
  }

  if (!foundManagedInstruction) {
    normalizedItems.push({ text: targetCopilotInstruction });
  }

  return normalizedItems;
}

function updateCopilotConfiguration() {
  const filePath = process.env.COPILOT_SETTINGS;
  const instructionKey = "github.copilot.chat.codeGeneration.instructions";
  const settings = readJsonObject(filePath);
  let originalItems = [];

  if (Array.isArray(settings[instructionKey])) {
    originalItems = settings[instructionKey];
  }

  const normalizedItems = normalizeCopilotItems(originalItems);
  settings[instructionKey] = normalizedItems;
  writeJsonAtomically(filePath, settings);
}

function readInstallerSkillNames() {
  const skillNames = [];

  for (const skillName of process.env.INSTALLER_SKILL_NAMES.split("\n")) {
    if (skillName.length > 0) {
      skillNames.push(skillName);
    }
  }

  return skillNames;
}

function updateGeminiConfiguration(skillNames) {
  const enablementPath = process.env.GEMINI_ENABLEMENT;
  const data = readJsonObject(enablementPath);

  for (const skillName of skillNames) {
    const geminiDirectory = path.join(globalSkillsDir, skillName, "gemini");

    if (!fs.existsSync(geminiDirectory)) {
      continue;
    }

    const geminiDetails = fs.lstatSync(geminiDirectory);
    if (!geminiDetails.isDirectory() || geminiDetails.isSymbolicLink()) {
      throw new Error(`Gemini adapter is not a real directory: ${geminiDirectory}`);
    }

    if (!(skillName in data)) {
      data[skillName] = { overrides: [path.join(installHome, "*")] };
    }
  }

  writeJsonAtomically(enablementPath, data);
  console.log(`  gemini-cli: updated ${enablementPath}`);
}

function verifyConfigurationEntries(skillNames) {
  const openCodeConfig = readJsonObject(process.env.OPENCODE_CONFIG);
  if (!openCodeConfig.skills.paths.includes(globalSkillsDir)) {
    throw new Error("OpenCode configuration is missing the canonical skills root.");
  }

  const copilotSettings = readJsonObject(process.env.COPILOT_SETTINGS);
  const instructionKey = "github.copilot.chat.codeGeneration.instructions";
  let canonicalInstructionCount = 0;
  let managedInstructionCount = 0;

  for (const item of copilotSettings[instructionKey]) {
    if (!item || typeof item !== "object" || typeof item.text !== "string") {
      continue;
    }

    if (isManagedCopilotInstruction(item.text)) {
      managedInstructionCount += 1;
    }

    if (item.text === targetCopilotInstruction) {
      canonicalInstructionCount += 1;
    }
  }

  if (canonicalInstructionCount !== 1 || managedInstructionCount !== 1) {
    throw new Error("Copilot must contain exactly one canonical equation instruction.");
  }

  const enablement = readJsonObject(process.env.GEMINI_ENABLEMENT);
  for (const skillName of skillNames) {
    const geminiDirectory = path.join(globalSkillsDir, skillName, "gemini");

    if (!fs.existsSync(geminiDirectory)) {
      continue;
    }

    const geminiDetails = fs.lstatSync(geminiDirectory);
    if (!geminiDetails.isDirectory() || geminiDetails.isSymbolicLink()) {
      throw new Error(`Gemini adapter is not a real directory: ${skillName}`);
    }

    if (!(skillName in enablement)) {
      throw new Error(`Gemini adapter is not enabled: ${skillName}`);
    }
  }
}

const skillNames = readInstallerSkillNames();
updateOpenCodeConfiguration();
updateCopilotConfiguration();
updateGeminiConfiguration(skillNames);
verifyConfigurationEntries(skillNames);
NODE

# Reapply feasible metadata that atomic replacement cannot carry forward itself.
for configuration_path in "${CONFIGURATION_PATHS[@]}"; do
  if [[ "${CONFIGURATION_EXISTED[$configuration_path]}" != "1" ]]; then
    continue
  fi

  backup_path="${CONFIGURATION_BACKUP[$configuration_path]}"
  reject_unsafe_destination_components "$(dirname -- "$configuration_path")"

  if [[ -L "$configuration_path" || ! -f "$configuration_path" ]]; then
    echo "Configuration changed before metadata restore: $configuration_path" >&2
    exit 1
  fi

  if ! cp --attributes-only --preserve=all -- "$backup_path" "$configuration_path"; then
    echo "Could not preserve configuration metadata: $configuration_path" >&2
    exit 1
  fi

  if ! configuration_metadata_matches "$backup_path" "$configuration_path"; then
    echo "Configuration metadata did not verify: $configuration_path" >&2
    exit 1
  fi
done

# Link only Gemini adapters belonging to the installer skill roster.
for skill in "${SKILLS[@]}"; do
  gemini_source="$GLOBAL_SKILLS_DIR/$skill/gemini"

  if [[ -e "$gemini_source" || -L "$gemini_source" ]]; then
    if [[ ! -d "$gemini_source" || -L "$gemini_source" ]]; then
      echo "Gemini adapter changed before linking: $gemini_source" >&2
      exit 1
    fi

    gemini_target="$GEMINI_EXTENSIONS_DIR/$skill"
    reject_unsafe_destination_components "$GEMINI_EXTENSIONS_DIR"
    preflight_skill_target "$gemini_target"
    ln -sfnT -- "$gemini_source" "$gemini_target"
    echo "  gemini-cli: linked $skill extension"
  fi
done

if [[ "$TEST_FAILURE_POINT" == "after_mutation" ]]; then
  echo "Injected installer failure after mutation; backup directory: $BACKUP_DIRECTORY" >&2
  exit 42
fi

create_test_rollback_blocker() {
  local blocker_path="$INSTALL_HOME/.agents/rollback-blocker"

  reject_unsafe_destination_components "$(dirname -- "$blocker_path")"

  if [[ -e "$blocker_path" || -L "$blocker_path" ]]; then
    echo "Test rollback blocker already exists: $blocker_path" >&2
    exit 1
  fi

  set -C

  if ! printf '%s\n' "Intentional rollback blocker." > "$blocker_path"; then
    set +C
    echo "Could not create test rollback blocker: $blocker_path" >&2
    exit 1
  fi

  set +C
}

if [[ "$TEST_FAILURE_POINT" == "rollback_blocked" ]]; then
  create_test_rollback_blocker
  echo "Injected installer failure with a rollback blocker; backup directory: $BACKUP_DIRECTORY" >&2
  exit 43
fi

verify_skill_link() {
  local source_path="$1"
  local link_path="$2"
  local expected_realpath
  local actual_realpath

  if [[ ! -L "$link_path" ]]; then
    echo "Expected a symbolic link: $link_path" >&2
    return 1
  fi

  expected_realpath="$(realpath -- "$source_path")"
  actual_realpath="$(realpath -- "$link_path")"

  if [[ "$actual_realpath" != "$expected_realpath" ]]; then
    echo "Skill link resolves incorrectly: $link_path" >&2
    return 1
  fi
}

# Re-check destination containment and ancestors after every mutation.
for skills_root in "${SKILL_DISCOVERY_ROOTS[@]}"; do
  assert_location_under_install_home "$skills_root"
  reject_unsafe_destination_components "$skills_root"

  for skill in "${SKILLS[@]}"; do
    assert_location_under_install_home "$skills_root/$skill"
  done
done

for configuration_path in "${CONFIGURATION_PATHS[@]}"; do
  assert_location_under_install_home "$configuration_path"
  reject_unsafe_destination_components "$(dirname -- "$configuration_path")"

  if [[ -L "$configuration_path" ]]; then
    echo "Configuration became a symbolic link: $configuration_path" >&2
    exit 1
  fi
done

assert_location_under_install_home "$GEMINI_EXTENSIONS_DIR"
reject_unsafe_destination_components "$GEMINI_EXTENSIONS_DIR"

for skills_root in "${SKILL_DISCOVERY_ROOTS[@]}"; do
  for skill in "${SKILLS[@]}"; do
    verify_skill_link "$GLOBAL_SKILLS_DIR/$skill" "$skills_root/$skill"
  done
done

for skill in "${SKILLS[@]}"; do
  gemini_source="$GLOBAL_SKILLS_DIR/$skill/gemini"

  if [[ -d "$gemini_source" && ! -L "$gemini_source" ]]; then
    assert_location_under_install_home "$GEMINI_EXTENSIONS_DIR/$skill"
    verify_skill_link "$gemini_source" "$GEMINI_EXTENSIONS_DIR/$skill"
  fi
done

echo "Global agent skill pointers restored using: $GLOBAL_SKILLS_DIR"
INSTALLATION_SUCCEEDED=1
