#!/bin/bash
# Mechanical validation of a campaign spec, for skill `autonomous-campaign`.
#
# The compiler writes the spec with a language model. This program checks it
# without one. That split is the point: a spec that runs unattended for three
# days gets exactly one chance to be wrong, and the failures that matter here are
# all mechanically detectable — a predicate that does not parse, a submit script
# that does not exist, a branch set with a hole in it.
#
# Every check below exists because its absence produced a real failure, either in
# this skill's own testing or in the design it inherited.
#
# Usage:
#   bash campaign_validate.sh <spec.json> <campaign_root>
#
# Exits 0 if the spec is safe to arm, 1 otherwise. Prints one line per problem.

set -uo pipefail

SPEC=${1:?spec.json required}
CAMPAIGN_ROOT=${2:?campaign root required - the same path you will pass to campaign.sh init}

# Where a run's `submit` path is resolved from. The controller runs
# "$CAMPAIGN_ROOT/../<submit>" (campaign.sh, submit_ready_runs), so deriving the
# same parent here is what makes this program check the file that will actually
# be submitted. Both arguments are required on purpose: this used to default to
# the current directory, which meant running the validator from the wrong place
# could check a different file than the controller submits and still report PASS.
# `readlink -m` rather than `cd`, because validation legitimately runs before the
# campaign root has been created.
CAMPAIGN_HOME=$(readlink -m "$CAMPAIGN_ROOT/..")

problem_count=0

report_problem() {
    echo "  FAIL  $1"
    problem_count=$((problem_count + 1))
}

# ------------------------------------------------------------------ the basics

if ! jq -e . "$SPEC" > /dev/null 2>&1; then
    echo "  FAIL  spec is not valid JSON"
    exit 1
fi

echo "validating $SPEC"

for required_field in .campaign .budget.gpu_hours_total .budget.max_submissions \
                      .budget.api_usd_total .budget.deadline; do
    if ! jq -e "$required_field != null" "$SPEC" > /dev/null 2>&1; then
        report_problem "missing required field $required_field"
    fi
done

if ! jq -e '.stages | length > 0' "$SPEC" > /dev/null 2>&1; then
    report_problem "spec declares no stages"
fi

# Every cap is arithmetic that runs unattended for days. `budget_allows` compares
# these with shell integer arithmetic, where a string, a null or a negative
# number does not fail — it quietly permits everything or refuses everything,
# depending on which cap it lands in.
validate_budget_numbers() {
    local field value
    for field in .budget.gpu_hours_total .budget.max_submissions .budget.api_usd_total; do
        value=$(jq -r "$field // \"null\"" "$SPEC")
        if ! jq -e "($field | type) == \"number\"" "$SPEC" > /dev/null 2>&1; then
            report_problem "$field must be a number, not '$value'"
            continue
        fi
        if ! jq -e "$field > 0" "$SPEC" > /dev/null 2>&1; then
            report_problem "$field must be greater than zero (got $value)"
        fi
    done
}

validate_budget_numbers

# The G1 adjudication is the record that says this plan was reviewed before any
# of it was armed. A path to a file nobody wrote is worse than no path at all,
# because it reads as evidence.
g1_record=$(jq -r '.g1_adjudication // empty' "$SPEC")
if [ -n "$g1_record" ] && [ ! -s "$CAMPAIGN_HOME/$g1_record" ] && [ ! -s "$g1_record" ]; then
    report_problem "g1_adjudication '$g1_record' does not exist or is empty"
fi

# The deadline must be readable as a date, because `budget_allows` compares
# against it on every submission and a garbled one silently never expires.
deadline_text=$(jq -r '.budget.deadline // empty' "$SPEC")
if [ -n "$deadline_text" ] && ! date -d "$deadline_text" +%s > /dev/null 2>&1; then
    report_problem "budget.deadline '$deadline_text' is not a parseable date"
elif [ -n "$deadline_text" ]; then
    # A deadline already in the past validates fine and then refuses every
    # submission (campaign_lib.sh, budget_allows), so the campaign arms, ticks,
    # and silently never runs anything. Spotted on a spec authored a week before
    # it was armed.
    deadline_epoch=$(date -d "$deadline_text" +%s)
    if [ "$(date +%s)" -gt "$deadline_epoch" ]; then
        report_problem "budget.deadline '$deadline_text' has already passed — every submission would be refused"
    fi
fi

park_mode=$(jq -r '.park_mode // "wait"' "$SPEC")
case "$park_mode" in
    wait|agent) : ;;
    *) report_problem "park_mode '$park_mode' must be 'wait' or 'agent'" ;;
esac

# ------------------------------------------------------------------- the stages

# Collected once so cross-references can be checked without re-reading the file.
all_stage_ids=$(jq -r '.stages[].id' "$SPEC" 2>/dev/null)

stage_exists() {
    printf '%s\n' "$all_stage_ids" | grep -qx "$1"
}

# Every path in the spec is joined onto the campaign's parent directory and then
# handed to the shell, and the controller iterates over some of them unquoted.
# So a path that starts at the root or climbs out with `..` reaches somewhere the
# campaign does not own, and one carrying a space or a glob character silently
# becomes two paths or matches files nobody named.
path_is_confined() {
    local path="$1"
    case "$path" in
        /*|*..*) return 1 ;;
    esac
    if printf '%s' "$path" | grep -q '[^A-Za-z0-9._/-]'; then
        return 1
    fi
    return 0
}

validate_paths_are_confined() {
    local declared_path
    for declared_path in $(jq -r '[ .stages[]
                                    | (.expected_cells // empty),
                                      ((.runs // [])[] | (.submit // empty), (.produces // empty)),
                                      ((.decisions // [])[] | (.source // empty)) ] | .[]' "$SPEC"); do
        if ! path_is_confined "$declared_path"; then
            report_problem "path '$declared_path' must be relative to the campaign's parent, without '..', spaces or glob characters"
        fi
    done
}

# Run ids and decision ids are keys in the controller's own state — `.runs` and
# `.decisions` are objects, not lists — so two runs sharing an id are one run as
# far as every later check is concerned, and the second silently overwrites the
# first's status, attempt and job id.
validate_ids_are_unique() {
    local kind duplicate_ids
    for kind in stages runs decisions; do
        case "$kind" in
            stages)    duplicate_ids=$(jq -r '[.stages[].id]' "$SPEC") ;;
            runs)      duplicate_ids=$(jq -r '[.stages[] | (.runs // [])[].id]' "$SPEC") ;;
            decisions) duplicate_ids=$(jq -r '[.stages[] | (.decisions // [])[].id]' "$SPEC") ;;
        esac
        duplicate_ids=$(jq -r 'group_by(.) | map(select(length > 1) | .[0]) | join(", ")' <<< "$duplicate_ids")
        if [ -n "$duplicate_ids" ]; then
            report_problem "duplicate $kind ids: $duplicate_ids"
        fi
    done
}

# A `depends_on` cycle is a campaign that arms, ticks, and never advances: every
# stage in the cycle parks on a dependency that will never complete. Found by
# repeatedly removing the stages whose dependencies are all satisfied — whatever
# is left over is in a cycle.
validate_stage_graph_is_acyclic() {
    local stuck_stages
    stuck_stages=$(jq -r '
        def unresolved($remaining):
            ($remaining | map(select(all(.deps[];
                . as $dependency | ($remaining | map(.id) | index($dependency)) == null)))) as $ready
            | if ($ready | length) == 0 then $remaining
              else unresolved($remaining - $ready) end;
        [.stages[] | {id: .id, deps: (.depends_on // [])}]
        | unresolved(.) | map(.id) | join(", ")' "$SPEC")

    if [ -n "$stuck_stages" ]; then
        report_problem "depends_on has a cycle through: $stuck_stages — these stages can never start"
    fi
}

# The gpu-minutes a run declares is what the budget actually spends. If the PBS
# script may use more than that — walltime times GPUs — every cap in the campaign
# is wrong by the difference, and the error compounds across a wave.
#
# Prints the script's own ceiling, or nothing when the script does not state both
# numbers in a form this can read. Unreadable is not a problem to report: plenty
# of legitimate scripts compute their resources elsewhere.
script_gpu_minute_ceiling() {
    local script="$1"
    local walltime gpu_count hours minutes

    walltime=$(grep -oE 'walltime=[0-9]+:[0-9]{2}:[0-9]{2}' "$script" | head -1 | cut -d= -f2)
    gpu_count=$(grep -oE 'ngpus=[0-9]+' "$script" | head -1 | cut -d= -f2)
    [ -z "$walltime" ] && return 1
    [ -z "$gpu_count" ] && return 1

    hours=$(cut -d: -f1 <<< "$walltime")
    minutes=$(cut -d: -f2 <<< "$walltime")

    # 10# forces base ten: a zero-padded "08" is an invalid octal literal and
    # aborts the arithmetic rather than evaluating to eight.
    echo $(( (10#$hours * 60 + 10#$minutes) * 10#$gpu_count ))
}

validate_stage_runs() {
    local stage_id="$1"
    local run_id submit_script gpu_minutes resolved_script script_ceiling

    for run_id in $(jq -r --arg s "$stage_id" \
            '.stages[] | select(.id==$s) | (.runs // [])[].id' "$SPEC"); do

        submit_script=$(jq -r --arg s "$stage_id" --arg r "$run_id" \
            '.stages[] | select(.id==$s) | .runs[] | select(.id==$r) | .submit // empty' "$SPEC")

        if [ -z "$submit_script" ]; then
            report_problem "$stage_id/$run_id has no 'submit' script"
            continue
        fi

        resolved_script="$CAMPAIGN_HOME/$submit_script"
        if [ ! -f "$resolved_script" ]; then
            report_problem "$stage_id/$run_id submit script not found: $submit_script"
        elif [ ! -x "$resolved_script" ] && ! head -1 "$resolved_script" | grep -q '^#!'; then
            report_problem "$stage_id/$run_id submit script is neither executable nor has a shebang: $submit_script"
        fi

        # PBS on this cluster rejects CPU-only jobs outright, and the rejection
        # arrives after the campaign is already armed.
        if [ -f "$resolved_script" ] && ! grep -q 'ngpus=[1-9]' "$resolved_script"; then
            report_problem "$stage_id/$run_id submit script requests no GPU (needs ngpus>=1, PBS rejects CPU-only jobs here)"
        fi

        # A run that leaves no terminal marker is indistinguishable from one that
        # died: the queue forgets both. Reconciliation records it as FAILED and
        # the retry lane resubmits work that already succeeded.
        if [ -f "$resolved_script" ] \
           && ! grep -q 'terminal\.json\|campaign_marker\.sh' "$resolved_script"; then
            report_problem "$stage_id/$run_id submit script never writes .terminal.json — source scripts/campaign_marker.sh, or write the marker yourself"
        fi

        gpu_minutes=$(jq -r --arg s "$stage_id" --arg r "$run_id" \
            '.stages[] | select(.id==$s) | .runs[] | select(.id==$r) | .gpu_minutes // empty' "$SPEC")
        if [ -z "$gpu_minutes" ]; then
            report_problem "$stage_id/$run_id has no gpu_minutes — the budget cap cannot be enforced without it"
            continue
        fi

        script_ceiling=$(script_gpu_minute_ceiling "$resolved_script" 2>/dev/null) || script_ceiling=""
        if [ -n "$script_ceiling" ] && [ "$gpu_minutes" -lt "$script_ceiling" ]; then
            report_problem "$stage_id/$run_id declares $gpu_minutes gpu-minutes but its script may use $script_ceiling (walltime x ngpus) — the budget would under-count every attempt by $((script_ceiling - gpu_minutes))"
        fi
    done
}

# A decision is where an unattended campaign can go wrong silently, so this is
# the strictest check in the file.
validate_stage_decisions() {
    local stage_id="$1"
    local decision_id decision authority source_path required_fields
    local branch_count branch_index predicate next_stage

    for decision_id in $(jq -r --arg s "$stage_id" \
            '.stages[] | select(.id==$s) | (.decisions // [])[].id' "$SPEC"); do

        decision=$(jq -c --arg s "$stage_id" --arg d "$decision_id" \
            '.stages[] | select(.id==$s) | .decisions[] | select(.id==$d)' "$SPEC")

        authority=$(jq -r '.authority // empty' <<< "$decision")
        case "$authority" in
            may_decide|must_park) : ;;
            *) report_problem "$stage_id/$decision_id authority must be 'may_decide' or 'must_park'" ;;
        esac

        # A must_park decision is a deliberate stop and carries no predicates.
        if [ "$authority" = "must_park" ]; then
            continue
        fi

        source_path=$(jq -r '.source // empty' <<< "$decision")
        if [ -z "$source_path" ]; then
            report_problem "$stage_id/$decision_id is may_decide but names no 'source' artifact"
            continue
        fi

        # In jq, `null <= 8` is true. Without a requires list a truncated artifact
        # silently satisfies the first numeric branch and advances the campaign.
        required_fields=$(jq -r '.requires // [] | join(" ")' <<< "$decision")
        if [ -z "$required_fields" ]; then
            report_problem "$stage_id/$decision_id has no 'requires' list (a truncated artifact would satisfy the first numeric branch)"
        fi

        branch_count=$(jq '.branches // [] | length' <<< "$decision")
        if [ "$branch_count" -eq 0 ]; then
            report_problem "$stage_id/$decision_id declares no branches"
            continue
        fi

        branch_index=0
        while [ "$branch_index" -lt "$branch_count" ]; do
            predicate=$(jq -r --argjson i "$branch_index" '.branches[$i].if // empty' <<< "$decision")

            if [ -z "$predicate" ]; then
                report_problem "$stage_id/$decision_id branch $branch_index has no 'if'"
            elif ! jq -n "null | try ($predicate) catch true" > /dev/null 2>&1; then
                report_problem "$stage_id/$decision_id branch $branch_index predicate does not parse as jq: $predicate"
            fi

            # A branch either advances or parks. Anything else is a hole the
            # controller would fall through into a park at 3am.
            next_stage=$(jq -r --argjson i "$branch_index" '.branches[$i].then.next // empty' <<< "$decision")
            if [ -n "$next_stage" ] && ! stage_exists "$next_stage"; then
                report_problem "$stage_id/$decision_id branch $branch_index points at unknown stage '$next_stage'"
            fi
            if [ -z "$next_stage" ] && ! jq -e --argjson i "$branch_index" '.branches[$i].then.park' <<< "$decision" > /dev/null 2>&1; then
                report_problem "$stage_id/$decision_id branch $branch_index neither advances ('next') nor parks ('park')"
            fi

            branch_index=$((branch_index + 1))
        done

        # Under --parks=agent a hole is not fatal, but it is still a judgment the
        # agent will have to improvise at 3am rather than one the plan made.
        if [ "$park_mode" = "agent" ] && [ "$branch_count" -lt 2 ]; then
            echo "  WARN  $stage_id/$decision_id has one branch; anything else parks and the agent must improvise"
        fi
    done
}

validate_paths_are_confined
validate_ids_are_unique
validate_stage_graph_is_acyclic

for stage_id in $all_stage_ids; do
    validate_stage_runs "$stage_id"
    validate_stage_decisions "$stage_id"

    for dependency in $(jq -r --arg s "$stage_id" \
            '.stages[] | select(.id==$s) | (.depends_on // [])[]' "$SPEC"); do
        stage_exists "$dependency" || report_problem "$stage_id depends on unknown stage '$dependency'"
    done
done

# ---------------------------------------------------------------- the verdict

if [ "$problem_count" -eq 0 ]; then
    echo "  PASS  spec is safe to arm"
    exit 0
fi

echo
echo "$problem_count problem(s) — refusing to arm this campaign"
exit 1
