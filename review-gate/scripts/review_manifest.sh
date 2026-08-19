#!/bin/bash
# Assemble a review manifest for one gate of skill `review-gate`.
#
# Usage:
#   bash ~/skills/review-gate/scripts/review_manifest.sh <g1|g2|g3>:<blind|explore> <out.md> <input ...>
#
# This replaces the old curated evidence packet. The 2026-07-31 G1 pilot is why:
# its packet held the plan and the source prompt only, while the G1 checklist
# asks reviewers which recorded failure predicts a failure the plan does not
# guard against. All three reviewers inferred a confound the record refutes.
# Push-based curation fails when the curator is the author under review.
#
# So the manifest carries pointers and an index of what exists, and the reviewer
# pulls what it wants — except in the blind pass, where it has no repository at
# all and the material must therefore be inlined.
#
# Each input is either
#   a file path             — a pointer, or inlined verbatim in the blind pass
#   diff:<git_ref>          — recorded as `git diff <git_ref>`
#   "diff:<git_ref> -- <path>" — the same, narrowed to a pathspec

set -euo pipefail
umask 077

# This skill is global, so both roots are discovered rather than hardcoded: the
# repository from git, and the gate prompts from wherever this script lives.
REPO=$(git rev-parse --show-toplevel 2>/dev/null) || {
    echo "not inside a git repository — review-gate needs one to review" >&2
    exit 1
}

SCRIPT_DIRECTORY=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REFERENCES=$SCRIPT_DIRECTORY/../references

# Each repository describes its own research domain here. A reviewer handed
# another project's context is worse off than one handed none, so this is a
# per-repo file with no shared default.
PROJECT_CONTEXT=$REPO/.claude/review_context.md

# Only the blind pass inlines anything, and a plan that long is not reviewable
# in one sitting regardless.
MAX_INLINE_LINES=5000

cd "$REPO"

# ------------------------------------------------------------------ arguments

if [ "$#" -lt 3 ]; then
    echo "usage: ~/skills/review-gate/scripts/review_manifest.sh <g1|g2|g3>:<blind|explore> <out.md> <input ...>" >&2
    exit 1
fi

GATE_ARGUMENT=$1
OUT=$2
shift 2

GATE=${GATE_ARGUMENT%%:*}
PASS=${GATE_ARGUMENT#*:}
if [ "$PASS" = "$GATE_ARGUMENT" ]; then
    PASS=explore
fi

case "$GATE" in
    g1) gate_prompt=$REFERENCES/g1_plan.md ;;
    g2) gate_prompt=$REFERENCES/g2_code.md ;;
    g3) gate_prompt=$REFERENCES/g3_results.md ;;
    *)  echo "unknown gate '$GATE' — expected g1, g2, or g3" >&2 ; exit 1 ;;
esac

case "$PASS" in
    blind|explore) : ;;
    *) echo "unknown pass '$PASS' — expected blind or explore" >&2 ; exit 1 ;;
esac

# G2 has no blind pass: reviewing a diff without its surrounding code produces
# speculation that the exploration pass then has to delete.
if [ "$GATE" = "g2" ] && [ "$PASS" = "blind" ]; then
    echo "g2 has no blind pass — build it as g2:explore" >&2
    exit 1
fi

# ------------------------------------------------- validate the output target

# The manifest goes to external CLIs, so a stray output path must not be able to
# overwrite research material. Canonicalize first: a textual test on the raw
# string is bypassable.
out_resolved=$(readlink -m "$OUT")

case "$out_resolved" in
    /tmp/*) : ;;
    *) echo "output must resolve under /tmp — '$OUT' resolves to '$out_resolved'" >&2 ; exit 1 ;;
esac

if [ -d "$out_resolved" ]; then
    echo "output '$OUT' is a directory" >&2
    exit 1
fi

OUT=$out_resolved
mkdir -p "$(dirname "$OUT")"

# ------------------------------------------- validate every input, no writing

# Nothing is written until every input has passed, so a bad argument cannot
# leave a half-built manifest behind.
for input in "$@"; do

    if [ "${input#diff:}" != "$input" ]; then
        diff_arguments=${input#diff:}

        # A ref never starts with '-', and a pathspec is only legal after '--',
        # so anything else that looks like a flag is an attempt to smuggle a
        # git option.
        for word in $diff_arguments; do
            if [ "$word" != "--" ] && [ "${word#-}" != "$word" ]; then
                echo "diff argument '$word' looks like a git option — refused" >&2
                exit 1
            fi
        done
        continue
    fi

    if [ ! -f "$input" ]; then
        echo "input '$input' is not a file — pass files, not directories" >&2
        exit 1
    fi

    input_resolved=$(readlink -f "$input")

    if [ "$input_resolved" = "$out_resolved" ]; then
        echo "input '$input' and output '$OUT' are the same file — refused" >&2
        exit 1
    fi

    # Inputs must live inside the repo, so a symlink cannot pull a credential
    # file or an unrelated tree into something sent to an external service.
    if [ "${input_resolved#$REPO/}" = "$input_resolved" ]; then
        echo "input '$input' resolves outside the repo ($input_resolved) — refused" >&2
        exit 1
    fi

    case "$input_resolved" in
        */.git/*|*/.credentials*|*auth.json|*/.env)
            echo "input '$input' looks like repository metadata or a credential — refused" >&2
            exit 1 ;;
    esac

    if ! grep -Iq . "$input" 2>/dev/null; then
        echo "input '$input' is binary — refused" >&2
        exit 1
    fi
done

# ------------------------------------ G2 must see the untracked implementation

# `git diff` never shows untracked files, so a G2 manifest built from a diff
# alone would point the reviewer at none of the new implementation. Every
# untracked, non-ignored file counts — configurations, JSON, C++ and data files
# are implementation too, and an extension filter here once let them slip past
# a review silently.
if [ "$GATE" = "g2" ]; then
    while IFS= read -r candidate; do
        [ -n "$candidate" ] || continue
        if ! printf '%s\n' "$@" | grep -qxF "$candidate"; then
            echo "untracked file not named in a G2 manifest: $candidate" >&2
            echo "Add it as an input, commit it, or gitignore it if it is not" >&2
            echo "part of the work. A diff cannot see it." >&2
            exit 1
        fi
    done <<EOF_UNTRACKED
$(git ls-files --others --exclude-standard)
EOF_UNTRACKED
fi

# ------------------------------------------------------ build into a tempfile

# Built under a temporary name and renamed at the end, so a failure part-way
# through cannot leave a manifest that looks complete.
TEMP_MANIFEST=$(mktemp "$(dirname "$OUT")/.manifest.XXXXXX")
trap 'rm -f "$TEMP_MANIFEST"' EXIT

{
    echo "# Review manifest — gate ${GATE^^}, ${PASS} pass"
    echo
    if [ "$PASS" = "blind" ]; then
        echo "**THIS IS THE BLIND PASS.** The material below is everything you have."
        echo "You are running without a repository — it is not mounted, so there is"
        echo "nothing to look up. Answer from this document alone, and return"
        echo "\`INSUFFICIENT_CONTEXT\` naming the missing input if you cannot."
    else
        echo "**THIS IS THE EXPLORATION PASS.** The repository is at \`$REPO\`."
        echo "**Never modify it** — you are reviewing it, and a reviewer that edits"
        echo "the work under review has contaminated its own evidence. Any blind"
        echo "findings you were given are frozen and cannot be edited. Complete the"
        echo "mandatory traversal, verify each frozen finding, and add new ones with"
        echo "an \`E\` phase ID."
        echo
        echo "You may write diagnostic scripts into \`\$REVIEW_SCRATCH\` and run them"
        echo "**as PBS jobs on a compute node**. Nothing executes on the login node:"
        echo "the Python interpreters are shadowed there, which is deliberate, not a"
        echo "fault. Never \`qdel\`."
    fi
    echo
    echo "Generated $(date '+%Y-%m-%d %H:%M') at commit $(git rev-parse --short HEAD)."
    if [ -n "$(git status --porcelain)" ]; then
        echo
        echo "**The working tree is dirty.** The commit above does not fully describe"
        echo "the code under review."
    fi
    echo
    echo "---"
    echo
    if [ -f "$PROJECT_CONTEXT" ]; then
        cat "$PROJECT_CONTEXT"
    else
        # Say so rather than leaving a silent hole. A reviewer that knows it is
        # missing the domain can flag INSUFFICIENT_CONTEXT; one that does not
        # will quietly invent a domain instead.
        echo "# Project context — NOT SUPPLIED"
        echo
        echo "This repository has no \`.claude/review_context.md\`, so you have no"
        echo "description of the research domain, the metric, the datasets, or what"
        echo "counts as a meaningful effect. Judge only what you can judge without"
        echo "it, and return \`INSUFFICIENT_CONTEXT\` for anything that turns on"
        echo "domain knowledge you were not given."
    fi
    echo
    echo "---"
    echo
    cat "$gate_prompt"
    echo
    echo "---"
    echo
    cat "$REFERENCES/response_schema.md"
    echo
    echo "---"
    echo
} > "$TEMP_MANIFEST"

# The exploration pass gets an index of the durable record instead of a
# selection from it. The author picks nothing, so the author cannot omit
# anything either.
if [ "$PASS" = "explore" ]; then
    {
        echo "# The record index"
        echo
        echo "Every experiment record in the project. Read whichever bear on this"
        echo "gate — nobody has pre-selected them for you."
        echo
        echo '```'
        # Records live in plan_docs/ and, since 2026-08-17, per unit under the
        # track unit roots named by the repository profile. Index both: an
        # index that misses the current unit's records looks complete and is
        # not. Falls back to plan_docs alone when no profile names this repo.
        {
            find plan_docs -name '*.md' -type f 2>/dev/null || true
            for profile_path in "$HOME"/skills/research-workflow/references/profiles/*.json; do
                [ -f "$profile_path" ] || continue
                [ "$(jq -r '.repository_root' "$profile_path" 2>/dev/null)" = "$REPO" ] || continue
                for unit_root in $(jq -r '.tracks[].unit_root' "$profile_path" 2>/dev/null); do
                    [ -d "$unit_root" ] || continue
                    find "$unit_root" -name '*.md' -type f
                done
            done
        } | sed "s|^$REPO/||" | sort -u
        echo '```'
        echo
        echo "---"
        echo
    } >> "$TEMP_MANIFEST"
fi

echo "# Material under review" >> "$TEMP_MANIFEST"

for input in "$@"; do

    if [ "${input#diff:}" != "$input" ]; then
        diff_arguments=${input#diff:}
        {
            echo
            echo "## git diff $diff_arguments"
            echo
            echo "Run it yourself: \`git diff $diff_arguments\`"
        } >> "$TEMP_MANIFEST"
        continue
    fi

    line_count=$(wc -l < "$input")

    # The blind pass has no repository, so its material has to travel with it.
    # The exploration pass has the file itself and only needs the pointer.
    if [ "$PASS" = "blind" ]; then

        if [ "$line_count" -gt "$MAX_INLINE_LINES" ]; then
            echo "'$input' is $line_count lines and cannot be inlined — narrow it." >&2
            exit 1
        fi

        {
            echo
            echo "## $input ($line_count lines)"
            echo
        } >> "$TEMP_MANIFEST"

        # Markdown goes in unfenced so plans keep their own headings and tables.
        if [ "${input##*.}" = "md" ]; then
            cat "$input" >> "$TEMP_MANIFEST"
        else
            { echo '```' ; cat "$input" ; echo '```' ; } >> "$TEMP_MANIFEST"
        fi
        continue
    fi

    {
        echo
        echo "## $input ($line_count lines) — read it from the repository"
    } >> "$TEMP_MANIFEST"
done

{
    echo
    echo "---"
    echo
    echo "Answer now, in the format the response schema specifies."
} >> "$TEMP_MANIFEST"

# ------------------------------------------------------------ publish and log

mv "$TEMP_MANIFEST" "$OUT"
trap - EXIT

echo "manifest written: $OUT"
echo "  $(wc -l < "$OUT") lines, sha256:$(sha256sum "$OUT" | cut -c1-16)"

if [ ! -f "$PROJECT_CONTEXT" ]; then
    echo "WARNING: no $PROJECT_CONTEXT — reviewers get no domain context." >&2
    echo "         Write one before relying on this gate's verdict." >&2
fi
echo
echo "every reviewer receives exactly this manifest:"
for input in "$@"; do
    if [ "${input#diff:}" != "$input" ]; then
        echo "  [diff] ${input#diff:}"
    else
        echo "  [file] $input ($(wc -l < "$input") lines)"
    fi
done
