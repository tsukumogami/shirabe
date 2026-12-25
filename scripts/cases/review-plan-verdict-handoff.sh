#!/usr/bin/env bash
# review-plan-verdict-handoff.sh -- the script case for /review-plan's hand-off
# back to /plan: the verdict keys it writes, against what /plan reads.
#
# Usage: scripts/cases/review-plan-verdict-handoff.sh
#
# The keys and field names compared are read from the two skills' own files. The
# two verdicts and the headings they are written and read under are named here,
# so renaming one means editing this script too. For each verdict, proceed and
# loop-back, it opens /plan's session in a throwaway koto store and
# runs the add command from /review-plan's Phase 5 with the template beside it
# as the content. Then it reads the session as /plan does:
#
#   verdict  Phase 6's Read Verdict rows find one key, and the verdict they
#            give it is the one written in it, with an "On" section to act on.
#   fields   the verdict's block holds each field Phase 6 logs and, for a
#            loop-back, each one the loop-back phase Phase 6 executes and
#            Phases 1, 3, 4 and 5 take from it.
#   keys     the resume rows, the loop-back phase, the phases it re-enters and
#            Phase 7 all look for the key that was written.
#   targets  each loop_target the verdict may name has a removal sequence and
#            a row for that phase in /plan's Resume Logic, and each key a
#            removal sequence names is in /plan's own table of keys.
#   counter  every place that compares the verdict's round with the review
#            counter names the round field, the counter Phase 1 writes and the
#            two keys they are in, and so does the loop-back that updates it.
#
# A command, table or block that can't be found is a failure, never a skip.
# No model runs. scripts/lib/script-cases.py runs it from the repository root
# in a closed environment.
#
# Exit codes: 0 all pass, 1 any failed, 2 usage or a missing tool.

set -u
[ "$#" -eq 0 ] || { echo "usage: review-plan-verdict-handoff.sh"; exit 2; }
. "$(dirname "$0")/../lib/koto-test-guard.sh" || exit 1

ROOT_DIR=$(cd "$(dirname "$0")/../.." && pwd -P) || exit 2
for tool in git koto; do
    command -v "$tool" >/dev/null 2>&1 || { echo "$tool is required to run this case"; exit 2; }
done
for f in skills/plan/SKILL.md skills/review-plan/SKILL.md; do
    [ -f "$ROOT_DIR/$f" ] || { echo "missing $f"; exit 2; }
done

PLAN="$ROOT_DIR/skills/plan"
PLAN_PHASES="$PLAN/references/phases"
PLAN_REVIEW="$PLAN_PHASES/phase-6-review.md"
VERDICT="$ROOT_DIR/skills/review-plan/references/phases/phase-5-verdict.md"
SESSION_SH="$ROOT_DIR/scripts/skill-session.sh"

WORKDIR=$(mktemp -d "${TMPDIR:-/tmp}/review-plan-verdict-handoff.XXXXXX") || exit 2
cleanup() { cd /; case "${WORKDIR:-}" in */review-plan-verdict-handoff.*) rm -rf "$WORKDIR" ;; esac; return 0; }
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

REPO="$WORKDIR/repo"
mkdir "$REPO" && git -C "$REPO" init -q && git -C "$REPO" -c user.name=t -c user.email=t@example.com \
    commit -q --allow-empty -m init || { echo "could not make the fixture repository"; exit 2; }
cd "$REPO" || exit 2

TOPIC=""
fill() { sed "s/<topic>/$TOPIC/g"; }
# has <key>: /plan's presence test for a key in its own session.
has() { koto context exists "plan-$TOPIC" "$1" > /dev/null 2>&1; }

# ------------------------------------------------------- what /plan reads

open_cmd=$(section "$PLAN/SKILL.md" '### Session and Keys' \
    | sed -n 's|^ *"${CLAUDE_PLUGIN_ROOT}/scripts/skill-session.sh" \(open .*\)$|\1|p')
read_verdict=$(section "$PLAN_REVIEW" '## Read Verdict')
# "<key> <verdict>" per Read Verdict row.
rows=$(printf '%s\n' "$read_verdict" | sed -n 's/^if key \([^ ]*\) *exists *→ verdict is "\([^"]*\)".*/\1 \2/p')
# The fields it logs: the names in the log block, whose "advisory" line prints
# the entries the prose above it calls `advisory_findings`.
logged=$(printf '%s\n' "$read_verdict" | block '^Phase 6 review complete' | sed -n 's/^ *\([a-z_]*\): .*/\1/p' | grep -vx advisory)
logged="$logged $(printf '%s\n' "$read_verdict" | flat | grep -oE 'every entry of `[a-z_]+`' | sed 's/^[^`]*`\(.*\)`$/\1/')"
wrapper=$(printf '%s\n' "$read_verdict" | flat | grep -oE 'Read the `[a-z_]+` YAML block' | sed 's/^[^`]*`\(.*\)`.*/\1/')
# Five fields are logged today: fewer means the log block or the prose changed
# shape, or a field was dropped on purpose, and then the 5 changes with it.
[ -n "$open_cmd" ] && [ -n "$rows" ] && [ -n "$wrapper" ] && [ "$(printf '%s' "$logged" | wc -w)" -ge 5 ] \
    || fail "/plan no longer states how it reads the verdict the way this case looks for it, or logs fewer than the 5 fields it expects (open [$open_cmd], rows [$(printf '%s' "$rows" | flat)], block [$wrapper], fields [$(printf '%s' "$logged" | flat)])"

# has_fields <label> <block text> <names>
has_fields() {
    local name missing=""
    for name in $3; do
        grep -qE "^ +(- )?$name:" <<< "$2" || missing="$missing $name"
    done
    [ -n "$(printf '%s' "$3" | tr -d ' \n')" ] && [ -z "$missing" ] \
        && pass "$1 ($(printf '%s' "$3" | flat))" \
        || fail "$1: missing from the verdict /review-plan writes:${missing:- (no field names found in /plan)}"
}
# looks_for <label> <key as /plan names it>: that key is in the session.
looks_for() {
    if [ -z "$2" ]; then
        fail "$1: no key found in /plan's text"
    elif has "$2"; then
        pass "$1 looks for the key that was written ($2)"
    else
        fail "$1 looks for $2, which /review-plan didn't write (it wrote: $(koto context list "plan-$TOPIC" --prefix work/ 2>/dev/null | flat))"
    fi
}
# resume_key <file> <heading> <outcome regex>: the review key of the resume row
# with that outcome. A row that wraps is joined to its first line.
resume_key() {
    section "$1" "$2" | awk '/^(if|else)/ { if (row != "") print row; row = $0; next } /^ / && row != "" { row = row " " $0; next } { if (row != "") print row; row = "" }' \
        | grep -E -e "$3" | sed -n 1p | sed 's/^if keys\{0,1\} \([^ ]*\) .*/\1/'
}

# ------------------------------------------------------------- one verdict

# hand_back <topic> <Phase 5 heading>: write that verdict as Phase 5 says, then
# read it as /plan's Phase 6 does. Leaves the block text in $written.
written=""
hand_back() {
    local text cmd key said found="" gave=""
    TOPIC=$1
    written=""
    # shellcheck disable=SC2046,SC2091 # run the command lifted, word by word
    "$SESSION_SH" $(printf '%s\n' "$open_cmd" | fill) > "$OUT" 2>&1 < /dev/null \
        || { fail "$1: skill-session.sh $open_cmd: $(flat < "$OUT")"; return 1; }
    text=$(section "$VERDICT" "$2")
    cmd=$(printf '%s\n' "$text" | flat | grep -oE 'koto context add plan-<topic> [A-Za-z0-9_./-]+' | sort -u)
    printf '%s\n' "$text" | block '^---' > "$WORKDIR/verdict.md"
    written=$(awk -v w="$wrapper:" '$0 == "---" { n++; next } n == 1 && $0 == w { on = 1; next } n == 1 && on' "$WORKDIR/verdict.md")
    [ -n "$cmd" ] && [ "$(printf '%s\n' "$cmd" | wc -l)" -eq 1 ] || { fail "$1: expected one add command under '$2', found [$(printf '%s' "$cmd" | flat)]"; return 1; }
    [ -n "$written" ] || { fail "$1: the content under '$2' has no $wrapper block"; return 1; }
    # shellcheck disable=SC2046,SC2091 # run the command lifted, word by word
    $(printf '%s\n' "$cmd" | fill) < "$WORKDIR/verdict.md" > "$OUT" 2>&1 || { fail "$1: $cmd: $(flat < "$OUT")"; return 1; }

    said=$(printf '%s\n' "$written" | sed -n 's/^ *verdict: "\([^"]*\)".*/\1/p')
    while read -r key gave; do
        [ -n "$key" ] && has "$key" && found="$found$gave "
    done <<< "$rows"
    [ -n "$said" ] && [ "$found" = "$said " ] \
        && pass "$1: Phase 6 finds the key and reads it as the verdict written in it ($said)" \
        || fail "$1: /review-plan wrote verdict [$said] with '$cmd'; Phase 6's rows read [${found% }]"
    [ -n "$said" ] && [ -n "$(section "$PLAN_REVIEW" "## On \"$said\"")" ] \
        && pass "$1: Phase 6 says what to do on \"$said\"" || fail "$1: Phase 6 has no section for \"$said\""
    has_fields "$1: the verdict holds each field Phase 6 logs" "$written" "$logged"
}

# names_in: the backticked field names on stdin.
names_in() { grep -oE '`[a-z]+(_[a-z]+)*`' | tr -d '`' | sort -u; }
# reads_round <label> <text>: its "R is `<field>` in ... key `<key>`" names the
# round field, the loopback key and, where it names one, the block as they were
# written.
reads_round() {
    local r in_block
    r=$(printf '%s\n' "$2" | flat | grep -oE 'R is `[a-z_]+` in (the `[a-z_]+` block of )?key `[^`]*`' | sed -n 1p)
    has_fields "$1: the verdict holds the round it compares" "$written" "$(printf '%s\n' "$r" | sed 's/^R is `\([a-z_]*\)`.*/\1/')"
    in_block=$(printf '%s\n' "$r" | sed -n 's/.* the `\([a-z_]*\)` block of .*/\1/p')
    [ -z "$in_block" ] || [ "$in_block" = "$wrapper" ] || fail "$1: reads its round from block $in_block; the verdict's is $wrapper"
    looks_for "$1: its round" "$(printf '%s\n' "$r" | sed 's/.*key `\(.*\)`$/\1/')"
}
# uses_counter <label> <text>: every sentence that reads or sets the counter
# names the one Phase 1 writes, in the key Phase 1 writes it to.
uses_counter() {
    local used bad
    used=$(printf '%s\n' "$2" | flat \
        | grep -oE '(N is `[a-z_]+`|N the stored `[a-z_]+`|(Sets?|raises|[Rr]ead|If|writes|last write,) `[a-z]+(_[a-z]+)+`)( (in|from) key `[^`]*`)?' \
        | sed -e 's/^[^`]*`\([^`]*\)`/\1/' -e 's/ in key / from key /' | sort -u)
    bad=$(printf '%s\n' "$used" | grep -vxF -e "$counter" -e "$counter from key \`$counter_key\`" | flat)
    [ -n "$counter" ] && [ -n "$counter_key" ] && [ -n "$used" ] && [ -z "$bad" ] \
        && pass "$1 uses the counter Phase 1 writes ($counter in $counter_key)" \
        || fail "$1: Phase 1 writes the counter [$counter] to [$counter_key]; it names ${bad:-no counter}"
}

if hand_back proceed '## Output: Proceed'; then
    looks_for "proceed: Phase 6's Resume Check" "$(resume_key "$PLAN_REVIEW" '## Resume Check' 'skip to Phase 7')"
    looks_for "proceed: /plan's Resume Logic" "$(resume_key "$PLAN/SKILL.md" '### Resume Logic' '^if key .*Resume at Phase 7')"
    looks_for "proceed: Phase 7's prerequisites" \
        "$(section "$PLAN_PHASES/phase-7-creation.md" '## Prerequisites' | sed -n 's/^- `\([^`]*\)` -- review approval.*/\1/p')"
fi

if hand_back loop-back '## Output: Loop-back'; then
    looks_for "loop-back: Phase 6's Resume Check" "$(resume_key "$PLAN_REVIEW" '## Resume Check' 'R == N \+ 1')"
    looks_for "loop-back: /plan's Resume Logic" "$(resume_key "$PLAN/SKILL.md" '### Resume Logic' 'R == N \+ 1')"

    # The round and the counter, wherever the two are compared or updated.
    p1=$(section "$PLAN_PHASES/phase-1-analysis.md" '### 1.4 Write Artifact')
    counter=$(printf '%s\n' "$p1" | flat | grep -oE '`[a-z_]+: <round>`' | sed 's/^`\(.*\): .*/\1/')
    counter_key=$(printf '%s\n' "$p1" | sed -n 's/^Write key `\([^`]*\)`.*/\1/p')
    for where in "$PLAN_REVIEW:## Resume Check" "$PLAN/SKILL.md:### Resume Logic" "$ROOT_DIR/skills/review-plan/SKILL.md:## Resume Logic"; do
        text=$(section "${where%%:*}" "${where#*:}")
        label="loop-back: ${where#"$ROOT_DIR/"}"
        reads_round "$label" "$text"
        uses_counter "$label" "$text"
    done
    uses_counter "loop-back: Phase 6's Infinite-Loop Guard" "$(section "$PLAN_REVIEW" '## Infinite-Loop Guard')"

    # What Phase 6 does on a loop-back: its own summary, and the phase file it
    # hands over to, whose Steps read the key.
    on_loop=$(section "$PLAN_REVIEW" '## On "loop-back"')
    loop_file=$(printf '%s\n' "$on_loop" | grep -oE 'skills/review-plan/[A-Za-z0-9_./-]+\.md' | sort -u)
    uses_counter "loop-back: Phase 6's own summary of it" "$on_loop"
    has_fields "loop-back: the verdict holds each field Phase 6 says the loop-back reads" "$written" \
        "$(printf '%s\n' "$on_loop" | flat | grep -oE 'Reads [^.]* from the loopback key|the verdict.s `[a-z_]+`|Re-enters `/plan` at `[a-z_]+`' | names_in)"
    if [ -n "$loop_file" ] && [ -f "$ROOT_DIR/$loop_file" ]; then
        steps=$(awk '/^\*\*Steps:\*\*/ { on = 1; next } on && /^\*\*/ { exit } on' "$ROOT_DIR/$loop_file")
        step1=$(printf '%s\n' "$steps" | awk '/^1\. / { on = 1 } /^2\. / { exit } on')
        looks_for "loop-back: the loop-back phase" \
            "$(printf '%s\n' "$step1" | flat | grep -oE 'Read key `[^`]*`' | sed 's/^[^`]*`\(.*\)`/\1/')"
        has_fields "loop-back: the verdict holds each field the loop-back phase takes" "$written" \
            "$(printf '%s\n' "$step1" | names_in) $(printf '%s\n' "$steps" | flat | grep -oE 'loopback key.s `[a-z_]+`' | names_in)"
        uses_counter "loop-back: the loop-back phase" "$(cat "$ROOT_DIR/$loop_file")"
        has_fields "loop-back: the verdict holds each field the hint injection takes" "$written" \
            "$(section "$ROOT_DIR/$loop_file" '## Correction Hints and Phase 4 Injection' | names_in)"
        plan_keys=$(section "$PLAN/SKILL.md" '### Session and Keys' | sed -n 's/^| `\(work\/[^`]*\)` |.*/\1/p')
        removed=$(sed -n 's/^\(work\/[^ `]*\.[a-z]*\).*/\1/p' "$ROOT_DIR/$loop_file" | sort -u)
        missing=$(printf '%s\n' "$removed" | grep -vxF -e "$plan_keys" | flat)
        [ -n "$plan_keys" ] && [ -n "$removed" ] && [ -z "$missing" ] \
            && pass "loop-back: each key a removal sequence names is one of /plan's ($(printf '%s' "$removed" | flat))" \
            || fail "loop-back: the removal sequences name keys /plan's table doesn't have: ${missing:-(no keys found)}"
        targets=$(printf '%s\n' "$written" | sed -n 's/^ *loop_target: <\(.*\)>.*/\1/p' | tr -d '|')
        missing=""
        for n in $targets; do
            grep -q "^### loop_target: $n " "$ROOT_DIR/$loop_file" || missing="$missing $n"
        done
        [ -n "$targets" ] && [ -z "$missing" ] \
            && pass "loop-back: each loop_target has a removal sequence ($(printf '%s' "$targets" | flat))" \
            || fail "loop-back: no removal sequence for loop_target:${missing:- (the verdict names no targets)}"
        text=$(section "$PLAN/SKILL.md" '### Resume Logic' | grep -E '^(if|else) .*-> ')
        missing=""
        for n in $targets; do
            grep -qE -e "-> (Resume|Start) at Phase $n( |\$)" <<< "$text" || missing="$missing $n"
        done
        [ -n "$targets" ] && [ -z "$missing" ] \
            && pass "loop-back: /plan's Resume Logic has a row for each phase loop_target may name ($(printf '%s' "$targets" | flat))" \
            || fail "loop-back: /plan's Resume Logic has no row for loop_target:${missing:- (the verdict names no targets)}"
    else
        fail "loop-back: Phase 6 names no loop-back phase file that exists [$loop_file]"
    fi

    # The phases a loop-back re-enters. Each says "key `<key>` exists" and then
    # names what it takes from it in backticks.
    p3=$(section "$PLAN_PHASES/phase-3-decomposition.md" '### Review Hints on a Loop-back')
    p4=$(awk '/^\*\*Loop-back round\*\*/ { on = 1 } on && /^#/ { exit } on' "$PLAN_PHASES/phase-4-agent-generation.md")
    p5=$(section "$PLAN_PHASES/phase-5-dependencies.md" "### 5.1a Answer the Review's Findings (every input type)")
    key_in() { printf '%s\n' "$1" | flat | grep -oE 'key `[^`]*` exists' | sed -n 1p | sed 's/^[^`]*`\(.*\)`.*/\1/'; }
    looks_for "loop-back: Phase 1" "$(key_in "$p1")"
    looks_for "loop-back: Phase 3" "$(key_in "$p3")"
    looks_for "loop-back: Phase 4" "$(key_in "$p4")"
    looks_for "loop-back: Phase 5" "$(key_in "$p5")"
    has_fields "loop-back: the verdict holds the round Phase 1 carries over" "$written" \
        "$(printf '%s\n' "$p1" | flat | grep -oE 'Read `[a-z_]+` from the loopback key' | sed 's/^[^`]*`\(.*\)`.*/\1/')"
    has_fields "loop-back: the verdict holds each field Phase 3 takes" "$written" "$(printf '%s\n' "$p3" | names_in)"
    has_fields "loop-back: the verdict holds each field Phase 4 takes" "$written" "$(printf '%s\n' "$p4" | names_in)"
    has_fields "loop-back: the verdict holds each field Phase 5 takes" "$written" "$(printf '%s\n' "$p5" | names_in)"
fi

echo ""
echo "review-plan-verdict-handoff: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
