#!/usr/bin/env bash
# plan-review-handoff.sh -- the script case for /plan's hand-off to
# /review-plan: what /plan passes, against what /review-plan reads.
#
# Usage: scripts/cases/plan-review-handoff.sh
#
# What is compared is read from the two skills' own files, so an argument, key
# or field renamed on one side shows up as a mismatch:
#
#   arguments  the args block in /plan's Phase 6 names exactly the args
#              /review-plan reads, with a mode it tests for and the round it
#              would work out itself. /review-plan's own invocation block
#              has to name the same args.
#   keys       /plan's own open, add and ingest commands are run against koto
#              in a throwaway store, once for each kind of decomposition Phase
#              3 writes. Then /review-plan's Phase 0 commands are run against
#              the same session: every key it requires or a category phase
#              reads has to be there, and so does each issue body the manifest
#              names.
#   fields     each field Phase 0 extracts from a key is one /plan writes there.
#              Two it describes without naming a field aren't compared: the
#              upstream design doc path and the complexity breakdown.
#
# A command, table or block that can't be found is a failure, never a skip.
# No model runs. scripts/lib/script-cases.py runs it from the repository root
# in a closed environment.
#
# Exit codes: 0 all pass, 1 any failed, 2 usage or a missing tool.

set -u
[ "$#" -eq 0 ] || { echo "usage: plan-review-handoff.sh"; exit 2; }
. "$(dirname "$0")/../lib/koto-test-guard.sh" || exit 1

ROOT_DIR=$(cd "$(dirname "$0")/../.." && pwd -P) || exit 2
for tool in git jq koto; do
    command -v "$tool" >/dev/null 2>&1 || { echo "$tool is required to run this case"; exit 2; }
done
for f in skills/plan/SKILL.md skills/review-plan/SKILL.md; do
    [ -f "$ROOT_DIR/$f" ] || { echo "missing $f"; exit 2; }
done

PLAN="$ROOT_DIR/skills/plan"
PLAN_PHASES="$PLAN/references/phases"
REVIEW="$ROOT_DIR/skills/review-plan"
SETUP="$REVIEW/references/phases/phase-0-setup.md"
SESSION_SH="$ROOT_DIR/scripts/skill-session.sh"

WORKDIR=$(mktemp -d "${TMPDIR:-/tmp}/plan-review-handoff.XXXXXX") || exit 2
cleanup() { cd /; case "${WORKDIR:-}" in */plan-review-handoff.*) rm -rf "$WORKDIR" ;; esac; return 0; }
ktg_on_exit cleanup
OUT="$WORKDIR/out"

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

# section <file> <heading>: the heading line and what follows it, up to the
# next heading of its level or above. A '#' line in a code fence is no heading.
section() {
    awk -v h="$2" '
        /^[ \t]*```/ { fence = !fence }
        !fence && /^#+ / {
            n = index($0, " ") - 1
            if (on && n <= level) exit
            if ($0 == h) { on = 1; level = n }
        }
        on { print }' "$1"
}
flat() { tr '\n' ' ' | tr -s ' '; }
# block <first line regex>: the inside of the first code fence on stdin whose
# first line matches.
block() {
    awk -v re="$1" '
        /^[ \t]*```/ { if (on) exit; fence = !fence; first = fence; next }
        fence && first { first = 0; if ($0 ~ re) on = 1 }
        on { print }'
}
# arg_names: the names in the args: block on stdin.
arg_names() { sed -n '/^ *args:/,$p' | sed -n 's/^ *\([a-z_][a-z_]*\): *[^ ].*$/\1/p' | sort -u; }
# only_in <a> <b>: the lines of list <a> that aren't in list <b>.
only_in() { printf '%s\n' "$1" | grep -vxF -e "$2" | flat; }

# ------------------------------------------------------------------ arguments

call=$(section "$PLAN_PHASES/phase-6-review.md" '## Invoke /review-plan' | block '^/review-plan ')
sent=$(printf '%s\n' "$call" | arg_names)
arg() { printf '%s\n' "$call" | sed -n "s/^ *$1: *//p"; }

readers=$(cat "$REVIEW/SKILL.md" "$REVIEW"/references/phases/*.md "$REVIEW"/references/templates/*.md | flat)
read_names=$(printf '%s' "$readers" \
    | grep -oE '`[a-z_]+`( value)? from args|`[a-z_]+` in (the|its) args|args\.[a-z_]+' \
    | sed -e 's/^args\.//' -e 's/^`//' -e 's/`.*$//' | sort -u)

if [ -z "$sent" ] || [ -z "$read_names" ]; then
    fail "arguments: no args found (sent: [$sent], read: [$read_names])"
else
    extra=$(only_in "$sent" "$read_names")
    missing=$(only_in "$read_names" "$sent")
    [ -z "$missing" ] && pass "arguments: /plan passes every arg /review-plan reads" \
        || fail "arguments: /review-plan reads args /plan doesn't pass: $missing"
    [ -z "$extra" ] && pass "arguments: /review-plan reads every arg /plan passes" \
        || fail "arguments: /plan passes args /review-plan doesn't read: $extra"
fi

declared=$(section "$REVIEW/SKILL.md" '### Fast-path (default)' | block '^skill: review-plan' | arg_names)
[ -n "$declared" ] && [ "$declared" = "$sent" ] \
    && pass "arguments: /review-plan's own invocation block lists the args /plan passes" \
    || fail "arguments: /review-plan's invocation block lists [$(printf '%s' "$declared" | flat)], /plan passes [$(printf '%s' "$sent" | flat)]"

mode=$(arg mode)
modes=$(printf '%s' "$readers" | grep -oE 'args\.mode == "[^"]*"' | sed 's/^[^"]*"\(.*\)"$/\1/' | sort -u)
[ -n "$mode" ] && grep -qxF -e "$mode" <<< "$modes" \
    && pass "arguments: /review-plan tests for the mode /plan passes ($mode)" \
    || fail "arguments: /plan passes mode [$mode]; /review-plan tests for [$(printf '%s' "$modes" | flat)]"

# /plan passes the topic its session is named for, by position and by name, and the round /review-plan
# works out for itself when nobody passes one.
positional=$(printf '%s\n' "$call" | sed -n 's|^/review-plan *||p')
[ "$(arg plan_topic)" = "<topic>" ] && [ "$positional" = "<topic>" ] \
    && pass "arguments: both topics are the one that names the session" \
    || fail "arguments: /plan passes topic [$positional] and plan_topic [$(arg plan_topic)], not <topic>"
round=$(arg round)
round=${round#<}
round=${round%>}
derives=$(awk '/^- / { on = (index($0, "- `round`") == 1) } /^$/ { on = 0 } on' "$REVIEW/references/phases/phase-5-verdict.md")
[ -n "$round" ] && grep -qF -e "\`$round\`" <<< "$derives" \
    && pass "arguments: the round /plan passes is the one /review-plan would derive ($round)" \
    || fail "arguments: /plan passes round [$round], which isn't the round Phase 5 derives"

# ------------------------------------------------------------- keys and fields

REPO="$WORKDIR/repo"
mkdir "$REPO" && git -C "$REPO" init -q && git -C "$REPO" -c user.name=t -c user.email=t@example.com \
    commit -q --allow-empty -m init || { echo "could not make the fixture repository"; exit 2; }
cd "$REPO" || exit 2

TOPIC=""
SCRATCH=""
# fill: a command's placeholders, filled for this run; a trailing comment goes.
fill() { sed -e "s/<topic>/$TOPIC/g" -e "s|<bodies-dir>|$SCRATCH|g" -e "s|<inputs-dir>|$SCRATCH|g" -e 's/<id>/1/g' -e 's/ *#.*$//'; }
new_scratch() { SCRATCH=$("$SESSION_SH" scratch) && [ -d "$SCRATCH" ]; }

# run_session <label> <commands>: skill-session.sh subcommands, one per line.
run_session() {
    local line
    [ -n "$2" ] || { fail "$1: no skill-session.sh command found"; return 1; }
    while IFS= read -r line; do
        # shellcheck disable=SC2046,SC2091 # run the command lifted, word by word
        "$SESSION_SH" $(printf '%s\n' "$line" | fill) > "$OUT" 2>&1 < /dev/null \
            || { fail "$1: skill-session.sh $line: $(flat < "$OUT")"; return 1; }
    done <<< "$2"
}
# session_cmds <subcommand>: those commands in the text on stdin, a line each.
session_cmds() { sed -n "s|^ *\"\${CLAUDE_PLUGIN_ROOT}/scripts/skill-session.sh\" \($1 .*\)\$|\1|p"; }

# add <label> <section text> <content file>: run the section's one add command.
add() {
    local cmd
    cmd=$(printf '%s\n' "$2" | flat | grep -oE 'koto context add plan-<topic> [A-Za-z0-9_./<>-]+' | sort -u)
    case "$cmd" in
        "") fail "$1: no 'koto context add plan-<topic> <key>' found"; return 1 ;;
        *$'\n'*) fail "$1: more than one add command: $(printf '%s' "$cmd" | flat)"; return 1 ;;
    esac
    # shellcheck disable=SC2046,SC2091 # run the command lifted, word by word
    $(printf '%s\n' "$cmd" | fill) < "$3" > "$OUT" 2>&1 || { fail "$1: $cmd: $(flat < "$OUT")"; return 1; }
}
# add_text <label> <file> <heading>: store the section itself, whose templates
# hold every field the phase writes.
add_text() {
    local text
    text=$(section "$PLAN_PHASES/$2" "$3")
    printf '%s\n' "$text" > "$WORKDIR/content"
    add "$1 ($2, $3)" "$text" "$WORKDIR/content"
}

need=$(section "$SETUP" '### 0.2 Validate Required Artifacts Exist')
exists_cmd=$(printf '%s\n' "$need" | flat | grep -oE 'koto context exists plan-<topic> <key>' | sed -n 1p)
required=$(printf '%s\n' "$need" | sed -n 's/^| `\([^`]*\)` |.*/\1/p')
# The keys the category phases read, the verdict keys left out.
category_keys=$(grep -ohE '`work/[a-z_]+\.(md|json)`' "$REVIEW"/references/phases/phase-[1-4]*.md | tr -d '`' | grep -v '^work/review' | sort -u)
body_key=$(section "$SETUP" '### 0.4 Read Issue Bodies' | flat | grep -oE 'manifest lists \(`[^`]*<file>`\)' | sed 's/^[^`]*`\([^`]*\)`.*/\1/')
get_cmds=$(section "$SETUP" '### 0.4 Read Issue Bodies' | session_cmds get)
extracts=$(section "$SETUP" '### 0.3 Read Plan Artifacts')
[ -n "$exists_cmd" ] && [ -n "$required" ] && [ -n "$body_key" ] && [ -n "$get_cmds" ] && [ -n "$extracts" ] && [ -n "$category_keys" ] \
    || fail "keys: /review-plan's Phase 0 or category phases no longer state what they read the way this case looks for it (exists [$exists_cmd], required [$(printf '%s' "$required" | flat)], category keys [$(printf '%s' "$category_keys" | flat)], body key [$body_key], get [$(printf '%s' "$get_cmds" | flat)], 0.3 $([ -n "$extracts" ] && echo found || echo missing))"

# has <key>: /review-plan's own presence test for a key.
has() {
    # shellcheck disable=SC2046,SC2091 # run the command lifted, word by word
    [ -n "$exists_cmd" ] && $(printf '%s\n' "$exists_cmd" | sed "s|<key>|$1|" | fill) > /dev/null 2>&1
}

compiled=$(section "$PLAN_PHASES/phase-4-agent-generation.md" '### 4.10 Compile Final Manifest')
body_name=$(flat < "$PLAN_PHASES/phase-4-agent-generation.md" | grep -oE '<bodies-dir>/issue_<id>[A-Za-z0-9_.-]*' | sort -u | sed -n 1p)
body_name=${body_name##*/}
[ -n "$body_name" ] || fail "keys: Phase 4 no longer names the body files as <bodies-dir>/issue_<id>..."

# hand_off <topic> <Phase 3 heading>: one /plan run's writes, then the reads.
hand_off() {
    local key file files missing=""
    TOPIC=$1
    run_session "$1 open" "$(section "$PLAN/SKILL.md" '### Session and Keys' | session_cmds open)" || return
    add_text "$1 Phase 1" phase-1-analysis.md '### 1.4 Write Artifact'
    add_text "$1 Phase 3" phase-3-decomposition.md "$2"
    new_scratch || { fail "$1: no scratch directory"; return; }
    printf '%s\n' "$compiled" | block '^[[]' > "$WORKDIR/manifest.json"
    jq -r '.[].issue_id' "$WORKDIR/manifest.json" 2>/dev/null | while IFS= read -r file; do
        echo "body" > "$SCRATCH/$(printf '%s' "$body_name" | sed "s/<id>/$file/")"
    done
    run_session "$1 Phase 4 bodies" "$(printf '%s\n' "$compiled" | session_cmds ingest)"
    add "$1 Phase 4 manifest" "$compiled" "$WORKDIR/manifest.json"
    add_text "$1 Phase 5" phase-5-dependencies.md '### 5.6 Write Artifact'

    for key in $required $category_keys; do has "$key" || missing="$missing $key"; done
    [ -z "$missing" ] && pass "$1: every key /review-plan requires is one /plan wrote" \
        || fail "$1: /review-plan requires keys /plan didn't write:$missing"

    missing=""
    files=$(jq -r '.[].file' "$WORKDIR/manifest.json" 2>/dev/null)
    for file in $files; do
        key=$(printf '%s' "$body_key" | sed "s/<file>/$file/")
        has "$key" || missing="$missing $key"
    done
    [ -n "$files" ] && [ -z "$missing" ] && pass "$1: every issue body the manifest names is there to read" \
        || fail "$1: the manifest names bodies /review-plan can't read:${missing:- (the manifest block in Phase 4 names no file)}"

    new_scratch || { fail "$1: no scratch directory"; return; }
    run_session "$1 seat inputs" "$get_cmds" && pass "$1: /review-plan's get commands copy out every key they name"
    rm -rf -- "$SCRATCH"
}
hand_off design '#### 3.5 Write Artifact'
hand_off roadmap '### 3.R4 Write Artifact'
hand_off steps '### 3.S5 Write Artifact'

# Fields: Phase 0's "From `<key>`" lists, against the text of the phases that
# write each key. Markdown fields are `name:` or `Name:` at a line's start or in
# backticks, or a heading; manifest fields are JSON members.
fields_from() { printf '%s\n' "$extracts" | awk -v k="**From \`$1\`:**" 'index($0, "**From ") == 1 { on = (index($0, k) == 1); next } on'; }
fields() { # <key> <where in /plan's phases> <the text there> <names>
    local name re missing=""
    [ -n "$(printf '%s' "$4" | tr -d ' \n')" ] || { fail "fields: Phase 0 extracts nothing by name from $1"; return; }
    for name in $4; do
        case "$1" in
            *.json) re="\"$name\":" ;;
            *) re=$(printf '%s' "$name" | sed 's/_/[_ ]/g'); re="(^|\`)$re:|^#+ $re\$" ;;
        esac
        grep -qiE "$re" <<< "$3" || missing="$missing $name"
    done
    [ -z "$missing" ] && pass "fields: $2 writes what Phase 0 takes from $1 ($(printf '%s' "$4" | flat))" \
        || fail "fields: Phase 0 takes fields from $1 that $2 doesn't write:$missing"
}
# snake: the field names Phase 0 puts in backticks: one that opens a list item or
# follows `plan/v2`, whatever its form, and elsewhere one with an underscore,
# since a single backticked word there is a value (`design`).
snake() { grep -oE '^- `[a-z_]+`|`plan/v2`, `[a-z_]+`|`[a-z]+_[a-z_]+[`:]' | sed 's/.*`\([a-z_]*\)[`:]$/\1/' | sort -u; }
# Phase 1 writes one of two templates, so each has to hold the fields itself: a
# search over both would pass on the other one. review_rounds is in neither, since
# Phase 1's prose adds it on a loop-back.
names=$( (fields_from work/analysis.md; printf '%s\n' "$need" | grep '^| `work/analysis.md`') | snake)
text=$(section "$PLAN_PHASES/phase-1-analysis.md" '### 1.4 Write Artifact')
fields work/analysis.md "phase-1-analysis.md (1.4)" "$text" "$names"
for h in doc-name roadmap-name; do
    fields work/analysis.md "phase-1-analysis.md (1.4, the <$h> template)" \
        "$(printf '%s\n' "$text" | block "^# Plan Analysis: <$h>")" "$(printf '%s\n' "$names" | grep -vx review_rounds)"
done
# phrase: the list items Phase 0 words as a phrase, as field names. "Full
# dependency graph" and "Critical path length" lose the word that isn't in the
# heading /plan writes.
phrase() { sed -n 's/^- \([A-Z][a-z]*\( [a-z][a-z]*\)*\).*/\1/p' | sed -e 's/^Full //' -e 's/ length$//' | tr 'A-Z ' 'a-z_'; }
# What each kind of decomposition has to hold. Phase 0 asks a step plan for
# plan_version and step_count, and any other plan for the issue count: there,
# having no plan_version is what says plan/v1. The complexity breakdown has no
# field of its own to compare.
decomp=$(fields_from work/decomposition.md)
for h in '#### 3.5 Write Artifact' '### 3.R4 Write Artifact' '### 3.S5 Write Artifact'; do
    names=$(printf '%s\n' "$decomp" | phrase | grep -vxE 'plan_version|complexity_breakdown')
    case "$h" in
        *3.S5*) names="$(printf '%s\n' "$names" | grep -vx issue_count) $(printf '%s\n' "$decomp" | snake)" ;;
    esac
    fields work/decomposition.md "phase-3-decomposition.md ($h)" "$(section "$PLAN_PHASES/phase-3-decomposition.md" "$h")" "$names"
done
fields work/dependencies.md "phase-5-dependencies.md (5.6)" "$(section "$PLAN_PHASES/phase-5-dependencies.md" '### 5.6 Write Artifact')" \
    "$(fields_from work/dependencies.md | phrase)"
# The same for the manifest: 4.10 shows a list of entries and a roadmap's entry,
# and each entry has to hold the fields. `detail` is in none, since Phase 4's prose
# adds it for a step plan.
names=$(fields_from work/manifest.json | flat | grep -oE "entry's \`[a-z_]+\`" | sed 's/^[^`]*`\(.*\)`$/\1/' | sort -u)
fields work/manifest.json phase-4-agent-generation.md "$(cat "$PLAN_PHASES/phase-4-agent-generation.md")" "$names"
for h in '^[[]' '^[{]'; do
    case "$h" in *'{'*) label="the roadmap entry" ;; *) label="an entry of the list" ;; esac
    text=$(printf '%s\n' "$compiled" | block "$h" | jq -c 'if type == "array" then .[] else . end' 2>/dev/null)
    while IFS= read -r entry; do
        fields work/manifest.json "phase-4-agent-generation.md (4.10, $label)" "$entry" "$(printf '%s\n' "$names" | grep -vx detail)"
    done <<< "$text"
done

echo ""
echo "plan-review-handoff: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
