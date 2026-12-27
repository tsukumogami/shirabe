#!/usr/bin/env bash
# scope-handoff.sh -- the script case for what /scope passes to a child it
# starts, checked against what the child reads.
#
# Usage: scripts/cases/scope-handoff.sh <brief|prd|design|plan>
#
# The commands, paths and flags are read from both skills' own files, so a
# change to one side alone fails, and the same change made to both sides
# passes. Three checks hold words of their own instead: check_hop_argument and
# check_invocations, as said below, and parse_brief, which knows the
# placeholders /scope writes for the ROADMAP's path.
#
#   dispatch key  /scope gives its `dispatch write` and `dispatch clear` in two
#                 places, the Phase 2 file and the child's own hop in the
#                 template, and an agent reads both. Each place runs on its
#                 own in a scratch repository with a real koto: after its
#                 write the child's own `dispatch read` must name scope-<topic>
#                 as the parent, and after its clear it must find nothing.
#   arguments     brief        the slug and the flag for the ROADMAP, by the
#                              rules /brief's Phase 0 states
#                 prd, design, the path in Phase 2's table: the one the hop
#                 plan         before it leaves its document at, and one the
#                              child takes as a document
#                 plan         also the flags both places forward, and those in
#                              each invocation line of the template's hop,
#                              against the ones /plan reads
#                 all four     what the template's own hop says it passes
#
# The template names no path: its hops say in words that they pass the topic
# slug, or the upstream artifact's path. So that one check looks for those
# words in the hop's "Invoke" sentence (check_hop_argument). Rewording them
# there fails the case even if the meaning stays; the failure says which words
# it looked for and where.
#
# check_invocations reads the lines under "The whole invocation depends on this
# run's intent" in hop_plan. It holds that sentence and three rules:
#   - The intent `none` has two lines, one with no flag and one with the flags of
#     the "Invoke" paragraph. Every other intent has one line, with every flag
#     /plan reads. hop_plan gives no /plan line outside that list.
#   - A placeholder `<X flag>` in a line stands for the flags of the one forwarded
#     bullet below the list that says "X flag". Those words are what ties the two
#     together, so a placeholder with no such bullet, or with two, fails.
#   - Any other placeholder that isn't a flag's value counts as an argument, and a
#     line has to leave /plan exactly one, its document.
# It reads which flags a line has, not what is in them. The values, which path is
# the document, the `--` and the order of the flags are for
# skills/scope/scripts/scope-template_test.sh, which compares the lines whole.
#
# scripts/lib/script-cases.py runs it from the repository root in a closed
# environment. It calls no model. A missing tool is a failure, never a skip.
#
# Exit codes: 0 pass; 1 a hand-off is broken, a command or rule it reads is
# gone from the skill files, or a tool is missing; 2 usage.

set -uo pipefail

case "${1:-}" in
    brief|prd|design|plan) ;;
    *) echo "usage: scope-handoff.sh <brief|prd|design|plan>"; exit 2 ;;
esac
[ "$#" -eq 1 ] || { echo "usage: scope-handoff.sh <brief|prd|design|plan>"; exit 2; }
CHILD=$1
HANDOFF="hand-off /scope -> /$CHILD"
TOPIC=payment-retries

# shellcheck source=../lib/koto-test-guard.sh
. "$(dirname "$0")/../lib/koto-test-guard.sh" || exit 1
# shellcheck source=../lib/handoff-case.sh
. "$(dirname "$0")/../lib/handoff-case.sh" || exit 1

PHASE2="skills/scope/references/phases/phase-2-chain-orchestration.md"
TEMPLATE="skills/scope/koto-templates/scope.md"
CHILD_SKILL="skills/$CHILD/SKILL.md"

HOP=$(section "$TEMPLATE" "^## hop_$CHILD\$" '^## ')
[ -n "$HOP" ] || die "$TEMPLATE has no hop_$CHILD"
CHILD_ARGS=$(section "$PHASE2" '^## Child Invocation$' '^## ')
[ -n "$CHILD_ARGS" ] || die "$PHASE2 has no Child Invocation section"

# ------------------------------------------------------------- the arguments

# parse_brief <file> <invocation>: read it as /brief's Phase 0 does, the flag
# and the token after it first, then what is left as the topic. The accepted
# values are the placeholders /scope's files write today, <roadmap-path> and
# <that path>. If one is renamed there, change it here too.
parse_brief() {
    local file="$1" line="$2" word left="" values="" want=0
    set -f
    for word in $(sed 's/<that path>/<that-path>/' <<<"${line#/brief }"); do
        if [ "$want" -eq 1 ]; then
            values="$values$word "; want=0
        elif [ "$word" = "$FLAG" ]; then
            want=1
        else
            left="$left${left:+ }$word"
        fi
    done
    set +f
    if [ "$left" != "<topic-slug>" ]; then
        bad "$file: [$line] leaves /brief [$left] as its topic, not the slug; it reads the ROADMAP from $FLAG"
    elif [ "$want" -eq 1 ]; then
        bad "$file: [$line] gives $FLAG no value"
    else
        case "$values" in
            ""|"<roadmap-path> "|"<that-path> ") ok "$file: [$line] gives /brief the slug and ${values:-no ROADMAP}" ;;
            *) bad "$file: [$line] puts [$values] in $FLAG" ;;
        esac
    fi
}

# check_hop_argument <words>: the words by which the child's hop in the template
# says what it passes. Only its first sentence counts.
check_hop_argument() {
    local invoke
    invoke=$(awk -v start="Invoke \`/$CHILD\` inline" '
        index($0, start) == 1 { on = 1 }
        on && /^$/ { exit }
        on { print }' <<<"$HOP" | flat)
    [ -n "$invoke" ] || die "$TEMPLATE: hop_$CHILD has no paragraph that starts \"Invoke \`/$CHILD\` inline\""
    invoke=${invoke%%. *}
    case "$invoke" in
        *"$1"*) ok "$TEMPLATE: hop_$CHILD passes \"$1\"" ;;
        *) bad "$TEMPLATE: hop_$CHILD no longer says it passes \"$1\" to /$CHILD; it says [$invoke]. If only the wording changed, change the words in scripts/cases/scope-handoff.sh" ;;
    esac
}

check_brief_arguments() {
    local setup=skills/brief/references/phases/phase-0-setup.md lines line
    only "the flag it reads the ROADMAP from" "$setup" \
        "$(section "$setup" '^### Parse .* First$' '^### ' | spans | grep -E '^--[a-z-]+ <path>$')"
    FLAG=${ONLY%% *}
    only "the flag it reads the ROADMAP from" "$CHILD_SKILL" \
        "$(section "$CHILD_SKILL" '^Any of the modes above may carry' '^$' | spans | grep -E '^--[a-z-]+ <path>$')"
    [ "${ONLY%% *}" = "$FLAG" ] || bad "$setup reads the ROADMAP from $FLAG, $CHILD_SKILL from ${ONLY%% *}"

    lines=$(section "$PHASE2" '^- \*\*`/brief`\*\*' '^- ' | spans | grep '^/brief ' | sort -u)
    [ "$(grep -c . <<<"$lines")" -eq 2 ] \
        || bad "$PHASE2 no longer gives /brief two invocations, with a ROADMAP and without: [$(flat <<<"$lines")]"
    while IFS= read -r line; do
        [ -z "$line" ] || parse_brief "$PHASE2" "$line"
    done <<<"$lines"

    only "the flag that carries the ROADMAP in the loop's step 3" "$PHASE2" \
        "$(section "$PHASE2" '^3\. \*\*Child invocation\.\*\*' '^4\. ' | spans | grep -E '^--[a-z-]+ <')"
    parse_brief "$PHASE2" "/brief <topic-slug> $ONLY"
    only "the flag that carries the ROADMAP to /brief" "$TEMPLATE" "$(spans <<<"$HOP" | grep -E '^--[a-z-]+ <')"
    parse_brief "$TEMPLATE" "/brief <topic-slug> $ONLY"
    check_hop_argument "with the topic slug"
}

# row: the Argument cell of the child's row in Phase 2's table.
row() { sed -n "s/^ *| *\`\/$CHILD\` *| *\(.*\) *|\$/\1/p" <<<"$CHILD_ARGS"; }

# left_at <child>: where Phase 2 looks for the document a child leaves.
left_at() {
    section "$PHASE2" '^## R20 Structural File-Existence Check$' '^## ' | items \
        | sed -n "s/^- \`\([^\`]*\)\` for \`\/$1\`.*/\1/p"
}

# check_path: the path the child gets. Sets ARGUMENT_TOPIC, the topic the
# child reads out of the file's name.
ARGUMENT_TOPIC=$TOPIC
check_path() {
    local given pattern before="" name patterns match=""
    only "the /$CHILD row's path" "$PHASE2" "$(row | spans | sed -n 1p)"
    given=$ONLY
    # CHILDREN is in the chain's order, so the one before $CHILD is the child
    # whose document it gets.
    for name in $CHILDREN; do
        [ "$name" != "$CHILD" ] || break
        before=$name
    done
    only "where /$before leaves its document" "$PHASE2" "$(left_at "$before")"
    [ "$given" = "$ONLY" ] && ok "/$CHILD gets the document /$before leaves, $given" \
        || bad "$PHASE2 passes /$CHILD $given, and /$before leaves its document at $ONLY"

    patterns=$(section "$CHILD_SKILL" '^### Input (Modes|Detection)$' '^### ' | spans | grep -E '^docs/[^ ]*\*\.md$' | sort -u)
    [ -n "$patterns" ] || die "$CHILD_SKILL no longer names the documents it takes"
    given=${given//<topic>/$TOPIC}
    while IFS= read -r pattern; do
        # shellcheck disable=SC2254 # the pattern is a glob on purpose
        case "$given" in
            $pattern) match=$pattern ;;
        esac
    done <<<"$patterns"
    if [ -z "$match" ]; then
        bad "$PHASE2 passes $given, and /$CHILD takes only [$(flat <<<"$patterns")] as a document ($CHILD_SKILL)"
        return
    fi
    ARGUMENT_TOPIC=${given#"${match%%\**}"}
    ARGUMENT_TOPIC=${ARGUMENT_TOPIC%"${match#*\*}"}
    ok "/$CHILD takes $given as a document ($match), topic $ARGUMENT_TOPIC"
}

check_upstream() {
    check_path
    check_hop_argument "upstream artifact's path"
}
check_prd_arguments() { check_upstream; }
check_design_arguments() { check_upstream; }

# flags: the flags among the spans on stdin, each value written as V, so
# `--upstream <roadmap-path>` and `--upstream <path>` are the same flag taken
# the same way, and `--intent=<value>` isn't `--intent <value>`.
flags() { grep -E '^--[a-z]' | sed -e 's/ <[^>]*>$/ V/' -e 's/=.*$/=V/' | sort -u; }
# intents: the run intents the text on stdin forwards.
intents() { flat | grep -oE 'is `[a-z]+` or `[a-z]+`' | sed -n 1p | grep -oE '`[a-z]+`' | tr -d '`' | sort; }

# same <file> <what> <given> <want>: /scope's list is the one /plan reads.
same() {
    [ "$3" = "$4" ] && ok "$1 forwards the $2 /plan reads: $(flat <<<"$3")" \
        || bad "$1 forwards the $2 [$(flat <<<"$3")], and /plan reads [$(flat <<<"$4")] ($CHILD_SKILL)"
}

# parse_plan <line> <reads> <forward>: read an invocation line as /plan does,
# with the flags /plan reads and the bullets the template forwards. Sets
# CARRIED to the line's flags, sorted, one a line; returns 1 once it has
# reported what is wrong: a word it can't place, a flag with no value, or not
# exactly one document.
CARRIED=""
parse_plan() {
    local line="$1" reads="$2" forward="$3" word words name named open="" rest=0 left="" count=0
    CARRIED=""
    # A placeholder is one word: <that path> is read as <that_path>.
    words=$(sed -e ':a' -e 's/\(<[^<> ]*\) \([^<>]*>\)/\1_\2/' -e 'ta' <<<"${line#/plan }")
    set -f
    for word in $words; do
        if [ -n "$open" ]; then
            case "$word" in --*) break ;; esac
            open=""
            continue
        fi
        name=""
        if [ "$rest" -eq 0 ]; then
            case "$word" in
                --) rest=1; continue ;;
                --*=*) name="${word%%=*}=V" ;;
                --*)
                    name=$word
                    if grep -qxF -- "$word V" <<<"$reads"; then name="$word V"; open=$word; fi
                    ;;
                "<"*_flag">")
                    name=${word#<}; name=${name%>}; name=${name//_/ }
                    named=$(grep -F -- " $name" <<<"$forward")
                    if [ "$(grep -c . <<<"$named")" -ne 1 ]; then
                        set +f
                        bad "$TEMPLATE: [$line] has the placeholder <$name>, and not exactly one bullet of the forwarded flags says \"$name\": [$(flat <<<"$named")]. Use the same words in the bullet and the placeholder"
                        return 1
                    fi
                    CARRIED="$CARRIED$(spans <<<"$named" | flags)"$'\n'
                    continue
                    ;;
            esac
        fi
        if [ -z "$name" ]; then
            left="$left${left:+ }$word"; count=$((count + 1))
        elif grep -qxF -- "$name" <<<"$reads"; then
            CARRIED="$CARRIED$name"$'\n'
        else
            set +f
            bad "$TEMPLATE: [$line] passes ${word%%=*}, and [$name] isn't among the flags /plan reads from /scope [$(flat <<<"$reads")] ($CHILD_SKILL)"
            return 1
        fi
    done
    set +f
    if [ -n "$open" ]; then
        bad "$TEMPLATE: [$line] gives $open no value"
        return 1
    fi
    if [ "$count" -ne 1 ]; then
        bad "$TEMPLATE: [$line] leaves /plan [${left//_/ }] as its document, not one argument"
        return 1
    fi
    CARRIED=$(sed '/^$/d' <<<"$CARRIED" | sort)
}

# check_invocations <reads> <values> <forward> <hands>: the invocation lines of
# hop_plan, one list item per intent, by the rules in the header. <hands> is the
# flags of the "Invoke" paragraph.
check_invocations() {
    local reads="$1" values="$2" forward="$3" hands="$4" start="The whole invocation depends on this run's intent"
    local list item intents lines line name given want stray broken seen="" call='`/plan '
    list=$(section "$TEMPLATE" "^$start" '^(\*\*|## )' | items)
    [ -n "$list" ] || die "$TEMPLATE no longer lists the invocations of /plan under \"$start\". If only the wording changed, change the words in scripts/cases/scope-handoff.sh"
    [ "$(spans <<<"$HOP" | grep -c '^/plan ')" -eq "$(spans <<<"$list" | grep -c '^/plan ')" ] \
        || bad "$TEMPLATE: hop_plan gives an invocation of /plan outside the list under \"$start\", where nothing checks its flags: [$(spans <<<"$HOP" | grep '^/plan ' | flat)]"
    while IFS= read -r item; do
        intents=${item%%"$call"*}
        intents=$(spans <<<"$intents" | sort | flat)
        if [ -z "$intents" ]; then
            bad "$TEMPLATE: an item of the list under \"$start\" names no intent before its invocation: [$item]"
            continue
        fi
        lines=$(spans <<<"$item" | grep '^/plan ')
        given=""; broken=0
        while IFS= read -r line; do
            [ -n "$line" ] || continue
            if parse_plan "$line" "$reads" "$forward"; then
                ok "$TEMPLATE: [$line] passes only flags /plan reads"
                given="$given[$(flat <<<"$CARRIED")]"$'\n'
            else
                broken=1
            fi
        done <<<"$lines"
        # The text beside a line names flags too, such as the one to leave out.
        stray=""
        while IFS= read -r name; do
            [ -z "$name" ] || grep -qxF -- "$name" <<<"$reads" || stray="$stray$name"$'\n'
        done <<<"$(spans <<<"$item" | flags)"
        [ -z "$stray" ] || bad "$TEMPLATE: the text beside the invocations for the intent [$intents] names [$(flat <<<"$stray")], and /plan reads [$(flat <<<"$reads")], where V is a value ($CHILD_SKILL)"
        want="[$(flat <<<"$reads")]"
        [ "$intents" != "none " ] || want="[$(flat <<<"")]"$'\n'"[$(flat <<<"$hands")]"
        given=$(sed '/^$/d' <<<"$given" | sort); want=$(sort <<<"$want")
        [ "$broken" -eq 1 ] || [ "$given" = "$want" ] \
            || bad "$TEMPLATE: the invocations for the intent [$intents] carry the flags $(flat <<<"$given"), not $(flat <<<"$want") (one [] per line of the template, V a value)"
        seen="$seen$intents"$'\n'
    done <<<"$list"
    seen=$(sed '/^$/d' <<<"$seen" | sort)
    want=$(printf 'none \n%s\n' "$(flat <<<"$values")" | sort)
    [ "$seen" = "$want" ] && ok "$TEMPLATE gives an invocation for each intent: $(flat <<<"$seen")" \
        || bad "$TEMPLATE gives invocations for the intents [$(flat <<<"$seen")], not for [$(flat <<<"$want")]"
}

check_plan_arguments() {
    local reads values cell forward hands pairs pair
    check_upstream
    # What /plan reads: the flags it documents for a mode, for the ROADMAP and
    # for a parent's intent and coordination.
    reads=$({
        section "$CHILD_SKILL" '^\*\*Execution mode flags:\*\*' '^$'
        section "$CHILD_SKILL" '^\*\*Upstream flag:\*\*' '^$'
        section "$CHILD_SKILL" '^\*\*Intent and coordination flags\*\*' '^$'
    } | sed -n 's/^- \(`--[^`]*`\).*/\1/p')
    # The values of the one flag documented with a list of them, the intent.
    values=$(tr -d '`' <<<"$reads" | sed -n 's/^--[a-z-]*=//p' | tr '|' '\n' | sort)
    reads=$(spans <<<"$reads" | flags)
    [ -n "$reads" ] && [ -n "$values" ] || die "$CHILD_SKILL no longer lists its flags"

    cell=$(row)
    same "$PHASE2" "flags" "$(spans <<<"$cell" | flags)" "$reads"
    same "$PHASE2" "intents" "$(intents <<<"$cell")" "$values"

    # A bullet's first sentence states what the template forwards; what follows
    # it says what is never forwarded.
    forward=$(section "$TEMPLATE" '^\*\*Forward the run.s intent' '^When the intent is `none`' | items | sed 's/\. .*$//')
    hands=$(section "$TEMPLATE" '^Invoke `/plan` inline' '^$')
    same "$TEMPLATE" "flags" "$(printf '%s\n' "$hands" "$forward" | spans | flags)" "$reads"
    same "$TEMPLATE" "intents" "$(section "$TEMPLATE" '^\*\*Forward the run.s intent' '^$' | intents)" "$values"
    # Each flag the template ties to a value of the run is the flag of that name.
    pairs=$(grep -oE '`--[a-z-]+` when [^`]* is `[a-z-]+`' <<<"$forward" | sed -e 's/^`--//' -e 's/` when .* is `/ /' -e 's/`$//')
    [ -n "$pairs" ] || bad "$TEMPLATE no longer says when each flag is forwarded"
    while IFS= read -r pair; do
        [ "${pair% *}" = "${pair#* }" ] || bad "$TEMPLATE forwards --${pair% *} when the value is ${pair#* }"
    done <<<"$pairs"
    check_invocations "$reads" "$values" "$forward" "$(spans <<<"$hands" | flags)"
}

# ----------------------------------------------------------- the dispatch key

# commands <write|read|clear>: the dispatch commands among the lines on stdin.
commands() { grep -E "^\"[^\"]*/scripts/skill-session\.sh\" dispatch $1 "; }

# dispatch_round <file> <write> <clear> <rationale>: the key as one place gives
# it, from the write to the clear.
dispatch_round() {
    local file="$1" write="$2" clear="$3" rationale="$4"
    run "$write" "<child>=$CHILD" "$RATIONALES=$rationale"
    [ "$RC" -eq 0 ] || bad "/scope's [$write] ($file) failed: $(why)"
    run "$READ" "<topic>=$ARGUMENT_TOPIC" </dev/null
    if [ "$RC" -eq 0 ] && grep -qxF "parent=scope-$TOPIC" <<<"$OUT" \
        && grep -qxF "child=$CHILD" <<<"$OUT" && grep -qxF "rationale=$rationale" <<<"$OUT"; then
        ok "$file: [$READ] finds scope-$TOPIC through the key, $rationale"
    else
        bad "/$CHILD's [$READ] does not find the key /scope writes with [$write] ($file): $(why) [$(flat <<<"$OUT")]"
    fi
    run "$clear"
    [ "$RC" -eq 0 ] || bad "/scope's [$clear] ($file) failed: $(why)"
    run "$READ" "<topic>=$ARGUMENT_TOPIC" </dev/null
    [ "$RC" -eq 0 ] && [ -z "$OUT" ] && ok "$file: [$clear] leaves no key to match" \
        || bad "/scope's [$clear] ($file) leaves a key /$CHILD still matches: $(why) [$(flat <<<"$OUT")]"
}

# Phase 2 gives one command for every child, and the sentence under it that
# starts "`<child>` is" lists the children, in the chain's order. The cut drops
# the rest of the sentence. check_path relies on the order.
CHILDREN=$(section "$PHASE2" '^`<child>` is ' '^$' | flat | sed 's/, the child .*//' | spans | grep -E '^[a-z]+$')
grep -qxF -- "$CHILD" <<<"$CHILDREN" \
    || die "$PHASE2 doesn't list $CHILD among the children the dispatch key names: [$(flat <<<"$CHILDREN")]"
only "the dispatch write command" "$PHASE2" \
    "$(section "$PHASE2" '^## Dispatch Key Write$' '^## ' | fenced | commands write)"
PHASE2_WRITE=$ONLY
only "the dispatch clear command" "$PHASE2" \
    "$(section "$PHASE2" '^## Dispatch Key Clear$' '^## ' | fenced | commands clear)"
PHASE2_CLEAR=$ONLY
only "the dispatch write command of hop_$CHILD" "$TEMPLATE" "$(spans <<<"$HOP" | commands write)"
HOP_WRITE=$ONLY
only "the dispatch clear command of hop_$CHILD" "$TEMPLATE" "$(spans <<<"$HOP" | commands clear)"
HOP_CLEAR=$ONLY
only "its dispatch read command" "$CHILD_SKILL" "$(spans < "$ROOT/$CHILD_SKILL" | commands read)"
READ=$ONLY

"check_${CHILD}_arguments"

scratch_repo
run '"${CLAUDE_PLUGIN_ROOT}/scripts/skill-session.sh" open scope <topic>'
[ "$RC" -eq 0 ] || die "scope-$TOPIC did not open: $(why)"
for place in "$PHASE2|$PHASE2_WRITE" "$TEMPLATE|$HOP_WRITE"; do
    file=${place%%|*}; write=${place#*|}
    clear=$HOP_CLEAR
    [ "$file" != "$PHASE2" ] || clear=$PHASE2_CLEAR
    # The write ends in the rationales it offers, <a|b>: each one runs.
    RATIONALES=${write##* }
    while IFS= read -r rationale; do
        dispatch_round "$file" "$write" "$clear" "$rationale"
    done <<<"$(tr -d '<>' <<<"$RATIONALES" | tr '|' '\n')"
done

exit "$FAILED"
