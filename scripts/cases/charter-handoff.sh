#!/usr/bin/env bash
# charter-handoff.sh -- the script case for what /charter passes to the
# skills it starts, checked against what each of them reads.
#
# Usage: scripts/cases/charter-handoff.sh <roadmap|strategy|vision>
#
# Nothing here restates the hand-off. The commands, the context key, the flag
# and the field names are lifted from both skills' own files, so a change to
# one side alone fails, and the same change made to both sides passes.
#
#   both      /charter's `dispatch write` runs in a scratch repository with a
#             real koto, the receiver's own `dispatch read` must name
#             charter-<topic> as its parent, and /charter's `dispatch clear`
#             must leave the receiver nothing to match.
#   roadmap   /charter's `koto context add` writes the scope; each
#             `koto context get` /roadmap's files give must return it; the
#             fields /charter lists must be the headings of /roadmap's scope;
#             /charter's `koto context remove` must take the scope away; and
#             the flag /charter passes the STRATEGY in must be the one
#             /roadmap looks for.
#   strategy  each `/strategy ...` line /charter gives for a VISION is parsed
#             by the rules /strategy's Phase 0 states: its upstream flag comes
#             out first with its value, what is left must be the topic slug,
#             and the value must be a VISION path.
#   vision    the note is written once per rationale /charter offers, and
#             /vision must read each back under the field names it reads, with
#             its re-entry prompt suppressed as /charter says; /vision's own
#             `open` and `adopt` must record charter-<topic> as its parent,
#             and nothing after the clear. What /charter passes must be what
#             /vision takes as given, with no argument /vision doesn't name.
#             Both must keep the VISION at one path, and /charter's `has-work`
#             must find the work /vision's own scope write leaves. Three of
#             these are stated in a sentence, not a command, so the sentence is
#             matched: reword one and its pattern here changes with it.
#
# Only the text that states the command is read, never every mention of a key
# or flag, so prose that names one doesn't stand in for the command.
#
# scripts/lib/script-cases.py runs it from the repository root in a closed
# environment. It calls no model. A missing tool is a failure, never a skip.
#
# Exit codes: 0 pass; 1 a hand-off is broken, a command or rule it reads is
# gone from the skill files, or a tool is missing; 2 usage.

set -uo pipefail

case "${1:-}" in
    roadmap|strategy|vision) ;;
    *) echo "usage: charter-handoff.sh <roadmap|strategy|vision>"; exit 2 ;;
esac
[ "$#" -eq 1 ] || { echo "usage: charter-handoff.sh <roadmap|strategy|vision>"; exit 2; }
CHILD=$1
HANDOFF="hand-off /charter -> /$CHILD"

# shellcheck source=../lib/koto-test-guard.sh
. "$(dirname "$0")/../lib/koto-test-guard.sh" || exit 1

FAILED=0
ok() { printf 'ok   %s\n' "$*"; }
bad() { printf 'FAIL %s: %s\n' "$HANDOFF" "$*"; FAILED=1; }
# die: for what leaves nothing to check after it.
die() { bad "$*"; exit 1; }

for tool in koto git jq awk grep sed mktemp; do
    command -v "$tool" >/dev/null 2>&1 || die "$tool is not on PATH, so nothing was checked"
done

ROOT=$(cd "$(dirname "$0")/../.." && pwd -P) || exit 1
SESSION_SH="$ROOT/scripts/skill-session.sh"
CHAIN="skills/charter/references/phases/phase-2-chain-orchestration.md"
CHARTER_SKILL="skills/charter/SKILL.md"
CHARTER_RESUME="skills/charter/references/phases/phase-resume.md"
CHILD_SKILL="skills/$CHILD/SKILL.md"

# The topic and the VISION's name differ on purpose: a slug taken from the
# wrong argument comes out as "platform".
TOPIC=payment-retries
VISION=docs/visions/VISION-platform.md

# ------------------------------------------------------- reading the files

# section <file> <start regex> <end regex>: the first line matching start and
# those after it, up to the next line matching end. An end match inside a
# fenced block doesn't count. The regexes go in by the environment, since
# awk's -v would eat their backslashes.
section() {
    [ -f "$ROOT/$1" ] || return 0
    CASE_START="$2" CASE_STOP="$3" awk '
        BEGIN { start = ENVIRON["CASE_START"]; stop = ENVIRON["CASE_STOP"] }
        on && !fence && $0 ~ stop { exit }
        !on && $0 ~ start { on = 1; print; next }
        on { print }
        on && /^[ \t]*```/ { fence = !fence }
    ' "$ROOT/$1"
}

# spans: the inline code spans of the text on stdin, one per line. A span may
# wrap over a line end; fenced blocks are dropped.
spans() {
    awk '
        /^[ \t]*```/ { fence = !fence; next }
        !fence { text = text " " $0 }
        END {
            n = split(text, part, "`")
            for (i = 2; i <= n; i += 2) {
                gsub(/[ \t]+/, " ", part[i])
                sub(/^ /, "", part[i]); sub(/ $/, "", part[i])
                print part[i]
            }
        }'
}

# only <what> <where> <lines>: the lines, when there is exactly one distinct
# line; otherwise the case ends. Called in the main shell; sets ONLY.
ONLY=""
only() {
    ONLY=$(printf '%s\n' "$3" | sort -u | sed '/^$/d')
    [ -n "$ONLY" ] || die "$2 no longer gives $1"
    [ "$(printf '%s\n' "$ONLY" | wc -l)" -eq 1 ] \
        || die "$2 gives $1 more than one way: $(printf '%s' "$ONLY" | tr '\n' ';')"
}

# ------------------------------------------------------ running what they say

# run <command text>: fill in the placeholders and run it in the scratch
# repository, stdin passed on. Only koto and skill-session.sh run, split on
# spaces and never through a shell. OUT and RC hold the result.
# RATIONALES is /charter's placeholder for the note's rationale, and RATIONALE
# the value it is filled in with; the vision case takes both from the text.
OUT=""; RC=0
RATIONALES="fresh-chain|revise"; RATIONALE=fresh-chain
run() {
    local text="$1" word filled=() prefix='"${CLAUDE_PLUGIN_ROOT}/scripts/skill-session.sh" '
    case "$text" in
        "$prefix"*) filled=("$SESSION_SH"); text=${text#"$prefix"} ;;
        "koto "*) filled=(koto); text=${text#koto } ;;
        *) die "not a command this case runs: $text" ;;
    esac
    set -f
    for word in $text; do
        case "$word" in
            "<$RATIONALES>") word=$RATIONALE ;;
            "<"*"|"*">")
                # A list of children: this case's child must be one of them.
                case "|${word//[<>]/}|" in
                    *"|$CHILD|"*) word=$CHILD ;;
                    *) die "$word offers neither $CHILD nor $RATIONALES, in: $1" ;;
                esac
                ;;
            *"<topic>"*) word=${word//<topic>/$TOPIC} ;;
        esac
        case "$word" in
            *[!A-Za-z0-9._/-]*) die "can't fill in [$word] of: $1" ;;
        esac
        filled+=("$word")
    done
    set +f
    RC=0
    OUT=$(cd "$REPO" && "${filled[@]}" 2>"$WORK/err") || RC=$?
}
why() { printf 'exit %s%s' "$RC" "$(sed 's/^/; /' "$WORK/err" | tr '\n' ' ')"; }

# ------------------------------------------------------------ the dispatch note

DISPATCH=$(section "$CHAIN" '^## The Dispatch Key Around Each Child' '^## ')
only "the dispatch write command" "$CHAIN" "$(grep '^"\${CLAUDE_PLUGIN_ROOT}/scripts/skill-session\.sh" dispatch write charter ' <<<"$DISPATCH")"
NOTE_WRITE=$ONLY
only "the dispatch clear command" "$CHAIN" "$(grep '^"\${CLAUDE_PLUGIN_ROOT}/scripts/skill-session\.sh" dispatch clear charter ' <<<"$DISPATCH")"
NOTE_CLEAR=$ONLY
only "its dispatch read command" "$CHILD_SKILL" "$(spans < "$ROOT/$CHILD_SKILL" | grep '^"\${CLAUDE_PLUGIN_ROOT}/scripts/skill-session\.sh" dispatch read ')"
NOTE_READ=$ONLY

WORK=$(mktemp -d "$KOTO_TEST_GUARD_DIR/charter-handoff.XXXXXX") || die "no scratch directory"
REPO="$WORK/repo"
{
    git init -q "$REPO" \
        && git -C "$REPO" checkout -q -b "docs/$TOPIC" \
        && git -C "$REPO" -c user.name=case -c user.email=case@example.invalid \
            commit -q --allow-empty -m "scratch"
} >"$WORK/err" 2>&1 || die "no scratch repository: $(cat "$WORK/err")"
run "\"\${CLAUDE_PLUGIN_ROOT}/scripts/skill-session.sh\" open charter <topic>"
[ "$RC" -eq 0 ] || die "charter-$TOPIC did not open: $(why)"

# -------------------------------------------------------------- the arguments

# upstream_flag <file> <start regex> <end regex>: the flag the receiver takes
# its upstream from there, as `--flag <path>`.
upstream_flag() {
    only "the flag it reads its upstream from" "$1" "$(section "$1" "$2" "$3" | spans | grep -E '^--[a-z-]+ <path>$')"
}

check_roadmap_arguments() {
    local given file reads
    only "the flag that carries the STRATEGY" "$CHAIN" \
        "$(section "$CHAIN" '^### Handoff Pre-Population' '^##+ ' | spans | grep -E '^--[a-z-]+ <strategy-path>$')"
    given=${ONLY%% *}
    only "the flag a resumed /roadmap gets" "$CHARTER_RESUME" \
        "$(spans < "$ROOT/$CHARTER_RESUME" | grep -E '^--[a-z-]+ docs/strategies/STRATEGY-<topic>\.md$')"
    [ "${ONLY%% *}" = "$given" ] && ok "/charter passes the STRATEGY in $given on a first run and on a resume" \
        || bad "$CHAIN passes the STRATEGY in $given, $CHARTER_RESUME in ${ONLY%% *}"
    for file in "$CHILD_SKILL" skills/roadmap/references/phases/phase-3-draft.md; do
        if [ "$file" = "$CHILD_SKILL" ]; then
            upstream_flag "$file" '^\*\*Upstream:\*\*' '^$'
        else
            upstream_flag "$file" '^\*\*Detect upstream:\*\*' '^$'
        fi
        reads=${ONLY%% *}
        [ "$reads" = "$given" ] && ok "$file reads the STRATEGY from $given" \
            || bad "/charter passes the STRATEGY in $given ($CHAIN), and /roadmap reads $reads ($file)"
    done
}

# parse_strategy <file> <invocation>: read it as /strategy's Phase 0 does.
parse_strategy() {
    local file="$1" line="$2" word left="" value="" flags=0 want=0 slug
    set -f
    for word in ${line#/strategy }; do
        case "$word" in
            "<topic-slug>"|"<topic>") word=$TOPIC ;;
            "<vision-path>"|"<path>") word=$VISION ;;
            "<"*) bad "$file: unknown argument $word in: $line"; set +f; return ;;
        esac
        if [ "$want" -eq 1 ]; then
            value=$word; want=0
        elif [ "$word" = "$FLAG" ]; then
            flags=$((flags + 1)); want=1
        else
            left="$left${left:+ }$word"
        fi
    done
    set +f
    # A path in the positional slot names the strategy after the file.
    slug=${left##*/}; slug=${slug%.md}; slug=${slug#VISION-}
    if [ "$flags" -ne 1 ] || [ -z "$value" ]; then
        bad "$file: [$line] gives /strategy no VISION in $FLAG, the flag it reads"
    elif [ "$slug" != "$TOPIC" ]; then
        bad "$file: [$line] leaves /strategy [$left] as its topic, not the topic slug"
    elif ! grep -qE -- "$SLUG_RE" <<<"$left"; then
        bad "$file: [$line] leaves /strategy [$left], which its slug rule $SLUG_RE refuses"
    elif [[ "${value##*/}" != "$PREFIX"* ]]; then
        bad "$file: [$line] puts $value in $FLAG, and /strategy takes only $PREFIX files there"
    else
        ok "$file: [$line] gives /strategy the topic slug, and the VISION in $FLAG"
    fi
}

check_strategy_arguments() {
    local setup=skills/strategy/references/phases/phase-0-setup.md lines line
    upstream_flag "$setup" '^### Parse .* First' '^### '
    FLAG=${ONLY%% *}
    upstream_flag "$CHILD_SKILL" '^\*\*Upstream:\*\*' '^$'
    [ "${ONLY%% *}" = "$FLAG" ] && ok "/strategy reads its upstream from $FLAG in both its files" \
        || bad "$setup reads the upstream from $FLAG, $CHILD_SKILL from ${ONLY%% *}"
    only "its slug rule" "$setup" "$(section "$setup" '^\*\*Rule:\*\* the slug MUST match' '^$' | spans)"
    SLUG_RE=$ONLY
    only "the upstream's file prefix" "$setup" \
        "$(section "$setup" '^A `--[a-z-]+` value runs the same' '^$' | tr '\n' ' ' | sed -n 's/.*basename MUST start with `\([^`]*\)`.*/\1/p')"
    PREFIX=$ONLY

    lines=$(section "$CHAIN" '^2\. \*\*VISION path\.\*\*' '^3\. ' | spans | grep '^/strategy ')
    [ -n "$lines" ] || bad "$CHAIN no longer gives the /strategy line for a VISION"
    while IFS= read -r line; do
        [ -z "$line" ] || parse_strategy "$CHAIN" "$line"
    done <<<"$lines"
    lines=$(spans < "$ROOT/$CHARTER_SKILL" | grep '^/strategy <' | sort -u)
    [ -n "$lines" ] || bad "$CHARTER_SKILL no longer gives the /strategy line for a VISION"
    while IFS= read -r line; do
        [ -z "$line" ] || parse_strategy "$CHARTER_SKILL" "$line"
    done <<<"$lines"
}

# ------------------------------------------------------------------- /vision

DISPATCH_SHAPES=references/fixes/sub-agent-dispatch.md
VISION_SCOPE=skills/vision/references/phases/phase-1-scope.md
VISION_DRAFT=skills/vision/references/phases/phase-3-draft.md

# phrase <file> <start regex> <end regex> <sed regex>: the one group of the
# regex in that section's prose, whose lines are joined first.
phrase() {
    section "$1" "$2" "$3" | tr '\n' ' ' | tr -s ' ' | sed -n "s/.*$4.*/\\1/p"
}

# read_rationales: the values /charter's note offers, which must be the ones
# /vision's dispatch reference routes on.
read_rationales() {
    only "the rationales the note can carry" "$CHAIN" "$(sed -n 's/.* <\([^<>]*\)>\( --[a-z-]*\)*$/\1/p' <<<"$NOTE_WRITE")"
    RATIONALES=$ONLY
    only "the rationales a child reads" "$DISPATCH_SHAPES" \
        "$(sed -n 's/^rationale: <\([^<>]*\)>.*/\1/p' "$ROOT/$DISPATCH_SHAPES")"
    [ "$ONLY" = "$RATIONALES" ] && ok "/charter's rationales are the ones /vision routes on: $ONLY" \
        || bad "/charter offers the rationales $RATIONALES ($CHAIN), and /vision routes on $ONLY ($DISPATCH_SHAPES)"
    RATIONALE=${RATIONALES%%|*}
}

# check_note_fields: OUT holds /vision's read of the note. Every field
# /vision's text reads must be in it, and the ones /charter sets must be among
# those, with /charter's values.
check_note_fields() {
    local note=$OUT reads field suppress
    reads=$(section "$CHILD_SKILL" '^\*\*Running under a parent' '^$' | spans | sed -n 's/^\([a-z_][a-z_]*\)=.*/\1/p' | sort -u)
    [ -n "$reads" ] || die "$CHILD_SKILL no longer names the fields it reads from the note"
    while IFS= read -r field; do
        grep -q "^$field=" <<<"$note" && ok "the note gives /vision its $field" \
            || bad "/vision reads $field from the note ($CHILD_SKILL), and the note has none: [$note]"
    done <<<"$reads"
    only "the prompt suppression the note records" "$CHARTER_RESUME" \
        "$(section "$CHARTER_RESUME" '^## Status-Aware Re-Entry Suppression' '^## ' | spans | grep -E '^[a-z_]+: (true|false)$')"
    suppress=$ONLY
    only "the prompt suppression a child reads" "$DISPATCH_SHAPES" \
        "$(sed -n 's/^\([a-z_]*: [a-z]*\) *# skip the re-entry prompt$/\1/p' "$ROOT/$DISPATCH_SHAPES")"
    [ "$ONLY" = "$suppress" ] && ok "/charter and /vision's dispatch reference agree on $suppress" \
        || bad "/charter sets $suppress ($CHARTER_RESUME), and /vision's dispatch reference reads $ONLY ($DISPATCH_SHAPES)"
    for field in "${suppress%%:*}=${suppress##*: }" "rationale=$RATIONALE"; do
        grep -qxF "$field" <<<"$note" && grep -qxF "${field%%=*}" <<<"$reads" \
            && ok "/vision reads $field, as /charter sets it" \
            || bad "/charter sets $field, and /vision reads [$(tr '\n' ',' <<<"$reads")] from [$note]"
    done
}

# check_resume_row: /vision looks for the note before any row that could ask
# about an existing VISION, with the command NOTE_READ holds.
check_resume_row() {
    only "the first row of its Resume Logic" "$CHILD_SKILL" \
        "$(section "$CHILD_SKILL" '^### Resume Logic' '^### ' | awk '/^```/ { fence = !fence; next } fence { print; exit }')"
    [ "${ONLY%% prints *}" = "${NOTE_READ#*\" }" ] && ok "/vision's Resume Logic starts with [${ONLY%% prints *}]" \
        || bad "/vision's Resume Logic ($CHILD_SKILL) should start with [${NOTE_READ#*\" }], and starts with [$ONLY]"
}

# invocations: every /vision command line in /charter's files, in a code span
# or a fenced block. A bare `/vision` is only the skill's name.
invocations() {
    local file
    for file in "$ROOT"/skills/charter/SKILL.md "$ROOT"/skills/charter/references/phases/*.md; do
        spans <"$file" | grep '^/vision '
        awk '/^[ \t]*```/ { fence = !fence; next } fence && $1 == "/vision" { $1 = $1; print }' "$file"
    done
}

# check_topic_argument: the topic is the whole of what /charter passes.
check_topic_argument() {
    local takes given args arg called call
    only "the topic it takes as given (\"the author's topic: a ... used as given\")" "$CHILD_SKILL" \
        "$(phrase "$CHILD_SKILL" '^### Input Modes' '^### ' "the author's topic: a \([a-z]*\) used as given")"
    takes=$ONLY
    only "what the /vision invocation passes (\"The invocation passes ONLY the ...\")" "$CHAIN" \
        "$(phrase "$CHAIN" '^## /vision Invocation Rule' '^## ' 'The invocation passes ONLY the \([a-z -]*\)\.')"
    given=$ONLY
    only "what a resumed /vision gets (\"passing the ... and letting\")" "$CHARTER_RESUME" \
        "$(phrase "$CHARTER_RESUME" '^## Row [0-9.]* .*/vision' '^## ' 'passing the \([a-z -]*\) and letting')"
    [ "$ONLY" = "$given" ] && [ "${given##* }" = "$takes" ] \
        && ok "/charter passes /vision the $given alone, and /vision takes a $takes as given" \
        || bad "/charter passes the $given ($CHAIN) or the $ONLY ($CHARTER_RESUME), and /vision takes a $takes as given ($CHILD_SKILL)"
    # A command line anywhere in /charter's files passes the topic alone too.
    called=$(invocations | sort -u)
    while IFS= read -r call; do
        case "$(sed -E 's/ --[a-z-]+([ =]<[^>]*>)?//g' <<<"$call")" in
            ""|"/vision <topic>") ;;
            *) bad "/charter's [$call] passes /vision more or other than <topic>" ;;
        esac
    done <<<"$called"
    # An argument added beside the sentence above, as a flag or in a /vision
    # line, has to be one /vision's own file names.
    args=$({ section "$CHAIN" '^## /vision Invocation Rule' '^## '
             section "$CHARTER_RESUME" '^## Row [0-9.]* .*/vision' '^## '; } \
        | spans | grep '^--' | cat - <(printf '%s\n' "$called") | grep -oE -- '--[a-z-]+' | sort -u)
    for arg in $args; do
        spans <"$ROOT/$CHILD_SKILL" | grep -E -- "(^| )$arg([ =]|\$)" >/dev/null \
            || bad "/charter passes /vision $arg, which $CHILD_SKILL doesn't name"
    done
}

# check_vision_path: /charter looks for the VISION where /vision writes it.
# /charter passes only the topic, so the path is how both skills turn that
# topic into the same document: if it moves on one side, /charter starts
# /vision again for a VISION that is already Accepted.
check_vision_path() {
    local looks
    only "the path it inspects for a VISION" "$CHAIN" \
        "$(section "$CHAIN" '^## /vision Invocation Rule' '^## ' | spans | grep -E '^docs/.*<topic>\.md$')"
    looks=$ONLY
    only "the path of a VISION" "$CHILD_SKILL with $VISION_DRAFT" \
        "$({ section "$CHILD_SKILL" '^## File Location' '^## '; cat "$ROOT/$VISION_DRAFT"; } | spans | grep -E '^docs/.*<topic>\.md$')"
    [ "$ONLY" = "$looks" ] && ok "both skills keep the VISION at $looks" \
        || bad "/charter looks for the VISION at $looks ($CHAIN), and /vision writes it to $ONLY ($CHILD_SKILL)"
}

# check_has_work: the resume row that sends /charter back into /vision fires
# on what /vision's Phase 1 stores, and not before. It is part of the hand-off
# because it decides whether an interrupted /vision is handed its topic again.
check_has_work() {
    local has write key
    only "the has-work check of its /vision row" "$CHARTER_RESUME" \
        "$(sed -n 's/^[0-9.]* *skill-session\.sh \(has-work .*\) exits 0 .*-> Resume into \/vision$/\1/p' "$ROOT/$CHARTER_RESUME")"
    has="\"\${CLAUDE_PLUGIN_ROOT}/scripts/skill-session.sh\" $ONLY"
    only "the key its Phase 1 writes" "$CHILD_SKILL" \
        "$(section "$CHILD_SKILL" '^### Session and Keys' '^### ' | sed -n 's/^| `\([^`]*\)` | Phase 1 |.*/\1/p')"
    key=$ONLY
    only "the command that writes a key" "$CHILD_SKILL" \
        "$(spans <"$ROOT/$CHILD_SKILL" | grep '^koto context add .* <key>$')"
    write=${ONLY/<key>/$key}
    only "the command that writes its key" "$VISION_SCOPE" \
        "$(spans <"$ROOT/$VISION_SCOPE" | grep '^koto context add ')"
    [ "$ONLY" = "$write" ] && ok "/vision's Phase 1 runs [$write]" \
        || bad "/vision's Phase 1 runs [$ONLY] ($VISION_SCOPE), and its key table gives [$write] ($CHILD_SKILL)"
    run "$has"
    [ "$RC" -eq 1 ] || bad "/charter's [$has] ($CHARTER_RESUME) should exit 1 before /vision has work: $(why)"
    run "$write" <<<"written by the case"
    [ "$RC" -eq 0 ] || bad "/vision's [$write] failed: $(why)"
    run "$has"
    [ "$RC" -eq 0 ] && ok "[$has] finds the work [$write] leaves" \
        || bad "/charter's [$has] ($CHARTER_RESUME) does not find what /vision's [$write] ($CHILD_SKILL) leaves: $(why)"
}

# expect_adopted <parent session|none>: run /vision's adopt and compare.
VISION_ADOPT=""
expect_adopted() {
    run "$VISION_ADOPT"
    [ "$RC" -eq 0 ] && grep -qxF "adopted=$1" <<<"$OUT" && ok "[$VISION_ADOPT] records the parent: $1" \
        || bad "/vision's [$VISION_ADOPT] ($CHILD_SKILL) should record the parent $1: $(why) [$OUT]"
}

check_vision_arguments() {
    local open
    check_note_fields
    check_resume_row
    # Every other rationale /charter offers has to come through too.
    while [ "$RATIONALE" != "${RATIONALES##*|}" ]; do
        RATIONALE=${RATIONALES#*"$RATIONALE|"}; RATIONALE=${RATIONALE%%|*}
        run "$NOTE_WRITE"
        [ "$RC" -eq 0 ] || bad "/charter's [$NOTE_WRITE] failed for $RATIONALE: $(why)"
        run "$NOTE_READ"
        check_note_fields
    done

    only "the command that opens its session" "$CHILD_SKILL" "$(grep '^"\${CLAUDE_PLUGIN_ROOT}/scripts/skill-session\.sh" open ' "$ROOT/$CHILD_SKILL")"
    open=$ONLY
    only "its adopt command" "$CHILD_SKILL" "$(grep '^"\${CLAUDE_PLUGIN_ROOT}/scripts/skill-session\.sh" adopt ' "$ROOT/$CHILD_SKILL")"
    VISION_ADOPT=$ONLY
    run "$open"
    [ "$RC" -eq 0 ] || bad "/vision's [$open] failed: $(why)"
    expect_adopted "charter-$TOPIC"
    check_topic_argument
    check_vision_path
    check_has_work
}

# ------------------------------------------------------------ /roadmap's scope

# fields_given: the fields /charter says it fills in, the bullets that open
# with a bold name. How many there are is the two skills' business.
fields_given() {
    section "$CHAIN" '^### Handoff Pre-Population' '^##+ ' | sed -n 's/^- \*\*\([^*]*\)\*\*.*/\1/p'
}
# fields_read: the headings of the scope /roadmap's Phase 1 persists.
fields_read() {
    section skills/roadmap/references/phases/phase-1-scope.md '^## 1\.2 Persist Scope' '^## ' | sed -n 's/^## \([A-Z].*\)$/\1/p'
}

SCOPE_READS=""
write_scope() {
    local file start given want
    given=$(fields_given)
    want=$(fields_read)
    [ -n "$given" ] || die "$CHAIN no longer lists the scope's fields"
    [ -n "$want" ] || die "skills/roadmap/references/phases/phase-1-scope.md no longer shows its scope"
    # The fields are read by name, so their order isn't part of the hand-off.
    [ "$(sort <<<"$given")" = "$(sort <<<"$want")" ] && ok "/charter fills in the fields of /roadmap's scope" \
        || bad "the scope's fields differ: /charter gives [$(printf '%s' "$given" | tr '\n' ',')], /roadmap reads [$(printf '%s' "$want" | tr '\n' ',')]"
    {
        printf '# /roadmap Scope: %s\n' "$TOPIC"
        printf '%s\n' "$given" | while IFS= read -r field; do printf '\n## %s\nwritten by the case\n' "$field"; done
    } >"$WORK/scope.md"

    only "the command that writes the scope" "$CHAIN" \
        "$(section "$CHAIN" '^### Handoff Pre-Population' '^##+ ' | spans | grep '^koto context add ')"
    SCOPE_WRITE=$ONLY
    only "the command that removes the scope" "$CHAIN" "$(grep '^koto context remove charter-<topic> ' <<<"$DISPATCH")"
    SCOPE_REMOVE=$ONLY
    for file in "$CHILD_SKILL" skills/roadmap/references/phases/phase-1-scope.md; do
        start='^## Resume Check'
        [ "$file" != "$CHILD_SKILL" ] || start='^### Standalone Entry and Handoff Detection'
        only "the command that reads /charter's scope" "$file" "$(section "$file" "$start" '^##+ ' | spans | grep '^koto context get ')"
        SCOPE_READS="$SCOPE_READS$file|$ONLY
"
    done
    run "$SCOPE_WRITE" <"$WORK/scope.md"
    [ "$RC" -eq 0 ] || bad "/charter's scope write [$SCOPE_WRITE] failed: $(why)"
}

# each_read <present|gone>: run every read of the scope /roadmap's files give.
each_read() {
    local file line
    while IFS='|' read -r file line; do
        [ -n "$file" ] || continue
        run "$line" </dev/null
        if [ "$1" = present ]; then
            [ "$RC" -eq 0 ] && [ "$OUT" = "$(cat "$WORK/scope.md")" ] \
                && ok "[$line] ($file) returns what [$SCOPE_WRITE] wrote" \
                || bad "/charter writes the scope with [$SCOPE_WRITE] ($CHAIN), and /roadmap's [$line] ($file) does not return it: $(why)"
        else
            [ "$RC" -ne 0 ] && ok "[$SCOPE_REMOVE] takes away the scope [$line] ($file) read" \
                || bad "/charter's [$SCOPE_REMOVE] ($CHAIN) leaves the scope at [$line] ($file)"
        fi
    done <<<"$SCOPE_READS"
}

# ---------------------------------------------------------------- the hand-off

# In /charter's order: the scope, the note, the child's reads, then both gone.
[ "$CHILD" != roadmap ] || write_scope
[ "$CHILD" != vision ] || read_rationales
run "$NOTE_WRITE"
[ "$RC" -eq 0 ] || bad "/charter's [$NOTE_WRITE] failed: $(why)"
run "$NOTE_READ"
if [ "$RC" -eq 0 ] && grep -qxF "parent=charter-$TOPIC" <<<"$OUT" && grep -qxF "child=$CHILD" <<<"$OUT"; then
    ok "[$NOTE_READ] finds charter-$TOPIC through the note"
else
    bad "/$CHILD's [$NOTE_READ] does not find /charter's note: $(why) [$OUT]"
fi
[ "$CHILD" != roadmap ] || each_read present
"check_${CHILD}_arguments"
run "$NOTE_CLEAR"
[ "$RC" -eq 0 ] || bad "/charter's [$NOTE_CLEAR] failed: $(why)"
run "$NOTE_READ"
[ "$RC" -eq 0 ] && [ -z "$OUT" ] && ok "[$NOTE_CLEAR] leaves no note to match" \
    || bad "/charter's [$NOTE_CLEAR] leaves a note /$CHILD still matches: $(why) [$OUT]"
[ "$CHILD" != vision ] || expect_adopted none
if [ "$CHILD" = roadmap ]; then
    run "$SCOPE_REMOVE"
    [ "$RC" -eq 0 ] || bad "/charter's [$SCOPE_REMOVE] failed: $(why)"
    each_read gone
fi

exit "$FAILED"
