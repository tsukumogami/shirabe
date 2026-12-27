#!/usr/bin/env bash
# after-a-stop_test.sh -- does a /work-on session get the text on how to go on
# after a stop when its run ends at done_blocked? (#3465)
#
# koto's answer at a terminal state carries no directive, so the text can't
# come from the template. The session reads SKILL.md, which names one page for
# a run that ends there. This suite ends the shipped work-on.md at
# done_blocked through real `koto next` calls, once from each state with a
# direct edge there, and follows SKILL.md from what koto answered to the page:
#
#   context_injection, take_issue, result_check: status blocked
#   release_issue: passes in the tick that enters it, with nothing to submit
#
# Each case checks both pointers, each on its own: the execution loop's
# `action: "done"` step, for the session that saw the run end, and Resume, for
# a later session that only reads `koto status`. It also checks that:
#   - no other state has a direct edge to done_blocked, so a new way in has to
#     be added here
#   - the text stands on the page alone, not in the template or SKILL.md too
#   - the loop's step names no other ending, so those keep their steps
#
# The engine cases skip, loudly, when koto is absent.
#
# Usage: after-a-stop_test.sh
# Exit codes: 0 all pass, 1 any failed, 2 the harness could not run, 87 the
#             engine cases skipped (scripts/lib/suite-skip.sh).

set -u
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
SKILL_DIR=$(cd "$SCRIPT_DIR/.." && pwd)
REPO_ROOT=$(cd "$SKILL_DIR/../.." && pwd)
TEMPLATE="$SKILL_DIR/koto-templates/work-on.md"
SKILL_MD="$SKILL_DIR/SKILL.md"
WAYS_IN="context_injection release_issue result_check take_issue"

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }
eq() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1: want [$2], got [$3]"; fi; }
finish() {
    echo
    echo "after-a-stop_test: $PASS_COUNT passed, $FAIL_COUNT failed"
    [ "$FAIL_COUNT" -eq 0 ]
    exit $?
}

for f in "$TEMPLATE" "$SKILL_MD"; do
    [ -f "$f" ] || { echo "not found: $f" >&2; exit 2; }
done
command -v jq >/dev/null 2>&1 || { echo "jq is required to run this suite" >&2; exit 2; }

# flat: stdin on one line, runs of whitespace as one space, so a phrase
# matches wherever its lines break.
flat() { tr -s '[:space:]' ' '; }
# section <heading>: SKILL.md from `### <heading>` to the next heading.
section() { awk -v h="### $1" '$0 == h { on = 1; next } on && /^##+ / { exit } on { print }' "$SKILL_MD"; }
# loop_rule: the execution loop's numbered step for action "done".
loop_rule() {
    section "Execution Loop" | awk '
        /^[0-9]+\. / { on = index($0, "`action: \"done\"`") > 0 }
        /^$/ { on = 0 }
        on { print }' | flat
}
# resume_rule: Resume's numbered step for a run that was found.
resume_rule() {
    section Resume | awk '
        /^[0-9]+\. / { on = index($0, "**If found") > 0 }
        on { print }' | flat
}
# page_for <rule text> <state>: the page the sentence naming <state> sends the
# session to, as a path in this checkout. Prints nothing when there is none.
page_for() {
    local pages
    # shellcheck disable=SC2016 # the backticks and ${...} are SKILL.md's text
    pages=$(printf '%s\n' "$1" | sed 's/\. /.\
/g' | grep -F "\`$2\`" | grep -oE '`\$\{CLAUDE_PLUGIN_ROOT\}/[^`]+\.md`')
    # The first one, taken from the value: a reader that stops early would cut
    # the pipe off (scripts/check-pipe-readers.sh).
    sed -e 's/`//g' -e "s|^\${CLAUDE_PLUGIN_ROOT}|$REPO_ROOT|" <<<"${pages%%$'\n'*}"
}

# One phrase from each part of the text.
PHRASES="can't take such a run back to where it was blocked
start a new run on the same branch
Take what is this work's into the new run's plan
Leave a file whose owner you don't know
Name those checks when you report why this run ended
make sure each of them runs in the new run
A blocked fix round is followed by another round
goes back to that state"

# has_text <label> <page>: the page exists and holds every part of the text.
has_text() {
    local label="$1" page="$2" text phrase missing=""
    if [ -z "$page" ] || [ ! -f "$page" ]; then
        fail "$label: SKILL.md names no page in one sentence with the state, or the page is gone (page: [$page])"
        return
    fi
    text=$(flat < "$page")
    while IFS= read -r phrase; do
        case "$text" in *"$phrase"*) ;; *) missing="$missing [$phrase]" ;; esac
    done <<EOF
$PHRASES
EOF
    if [ -z "$missing" ]; then
        pass "$label: the session is told how to go on after a stop"
    else
        fail "$label: $page says how to go on after a stop without$missing"
    fi
}

echo "== the ways into done_blocked =="
GOT=$(awk '
    /^---$/ { if (++n == 2) exit }
    /^  [a-z_]+:$/ { s = $1; sub(/:$/, "", s) }
    /^ +- target: done_blocked$/ { print s }' "$TEMPLATE" | sort -u | tr '\n' ' ')
eq "WAYS_IN lists every state with a direct edge there (a new one also needs its evidence in the loop below)" \
    "$WAYS_IN " "$GOT"

echo "== one copy of the text =="
PAGE=$(page_for "$(loop_rule)" done_blocked)
eq "the loop and Resume name the same page" "${PAGE:-the loop names none}" "$(page_for "$(resume_rule)" done_blocked)"
for f in "$TEMPLATE" "$SKILL_MD"; do
    text=$(flat < "$f")
    while IFS= read -r phrase; do
        case "$text" in
            *"$phrase"*) fail "${f##*/} holds its own copy of [$phrase]" ;;
            *) pass "${f##*/} holds no copy of [$phrase]" ;;
        esac
    done <<EOF
$PHRASES
EOF
done

echo "== the other endings =="
# shellcheck disable=SC2016 # the backticks are SKILL.md's text
OTHERS=$(loop_rule | grep -oE '`(done|done_already_complete|done_waiting|validation_exit|skipped_due_to_dep_failure|unit_ended)`')
eq "the loop's step for done names no other ending" "" "$OTHERS"
case "$(loop_rule)" in
    *"report the outcome and stop"*) pass "  ... and still says to report the outcome and stop" ;;
    *) fail "  ... the step no longer says to report the outcome and stop" ;;
esac

if ! command -v koto >/dev/null 2>&1; then
    # A failure above still counts: only a clean static part may skip the rest.
    [ "$FAIL_COUNT" -eq 0 ] || finish
    suite_skip "koto is not on PATH; the engine cases did not run"
fi

T=$(mktemp -d "${TMPDIR:-/tmp}/after-a-stop.XXXXXX") || exit 2
T=$(cd -P "$T" && pwd -P) || exit 2
cleanup() { cd / && rm -rf "$T"; return 0; }
ktg_on_exit cleanup
export KOTO_SESSIONS_BASE="$T/sessions"
mkdir -p "$KOTO_SESSIONS_BASE" "$T/root/skills/work-on" "$T/root/scripts" "$T/repo" "$T/bin"

# The plugin root is a copy, since koto refuses a variable value with a
# character outside its allowlist, which a checkout path may hold.
cp -R "$SCRIPT_DIR" "$T/root/skills/work-on/scripts"
cp "$REPO_ROOT/scripts/unit-claim.sh" "$T/root/scripts/"
cp -R "$REPO_ROOT/scripts/lib" "$T/root/scripts/lib"
# GitHub can't be read: take_issue then waits for a status instead of routing.
printf '#!/usr/bin/env bash\nexit 1\n' > "$T/bin/gh"
chmod +x "$T/bin/gh"
export PATH="$T/bin:$PATH"
git -C "$T/repo" init -q || exit 2
cd "$T/repo" || exit 2

for st in $WAYS_IN; do
    echo "== a run stopped at $st =="
    mkdir "$T/$st"
    # The shipped template, opened at the state under test.
    awk -v s="$st" '/^initial_state:/ { print "initial_state: " s; next } { print }' "$TEMPLATE" > "$T/$st/work-on.md"
    koto init "stop-$st" --template "$T/$st/work-on.md" --var ARTIFACT_PREFIX=issue_42 --var ISSUE_NUMBER=42 \
        --var ISSUE_REPO=acme/widgets --var PLUGIN_ROOT="$T/root" > "$T/$st/init" 2>&1 \
        || { fail "$st: koto init: $(head -c 400 "$T/$st/init")"; continue; }
    RESP=$(koto next "stop-$st" --no-cleanup 2>"$T/$st/err")
    if [ "$st" != release_issue ]; then
        eq "$st: the run waits there" "$st" "$(jq -r '.state' <<<"$RESP")"
        case "$st" in
            result_check) printf '{"result_status":"blocked","failure_reason":"no pull request"}' > "$T/$st/ev" ;;
            *) printf '{"status":"blocked","detail":"cannot go on"}' > "$T/$st/ev" ;;
        esac
        RESP=$(koto next "stop-$st" --no-cleanup --with-data "@$T/$st/ev" 2>"$T/$st/err")
    fi
    eq "$st: koto answers done at done_blocked" "done done_blocked" "$(jq -r '"\(.action) \(.state)"' <<<"$RESP")"
    ENDED=$(jq -r '.state' <<<"$RESP")
    [ "$ENDED" = done_blocked ] || echo "  koto's stderr: $(head -c 400 "$T/$st/err")"
    has_text "$st, the run's own session" "$(page_for "$(loop_rule)" "$ENDED")"
    FOUND=$(koto status "stop-$st" | jq -r 'select(.is_terminal) | .current_state')
    has_text "$st, a later session" "$(page_for "$(resume_rule)" "$FOUND")"
done

finish
