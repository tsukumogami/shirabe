#!/usr/bin/env bash
# fault-report_test.sh -- scripts/fault-report.sh, first against a stand-in
# for the program, then with the real one and the real koto. The program's own
# rules are covered by crates/shirabe/tests/fault_report_*.rs.
#
# Cases, with a stand-in for `shirabe`:
#   each verb reaches the program once, with the folder of the plugin the
#     script lies in, its arguments as given and the text on standard input;
#     the contract number is asked for once and gets none of the text
#   a program that is missing, too old to know the command, or older than the
#     script's contract number gives one line naming the version needed and
#     exit 5, and the program is asked nothing else
#   the program's exit code is the script's
#   called through a link the script gives one line and exit 5, and the
#     program isn't asked
#   opening-line.txt is one line that says the three things it is there for
# With the real program and koto:
#   a child's line waits for its parent, and for the child itself once the
#     parent is cancelled
#   a line noted from a run's middle step leaves the run at that step, reads
#     back with `lines` and goes with `drop`
#   after note, edit and delete the text is nowhere in koto's store
#   a line whose run has ended is listed as noted, and can be read and deleted
#   under never nothing is kept and no folder is made
#
# Everything is under a HOME of the suite's own; it reaches no tracker and
# starts no agent.
#
# Usage: bash scripts/fault-report_test.sh
#   shirabe from SHIRABE_BIN, or PATH; it has to be one built from this
#   checkout. koto and jq on PATH.
# Exit codes: 0 all pass, 1 a failure or a missing tool.
#
# bash 3.2 floor.

set -uo pipefail
. "$(dirname "$0")/lib/koto-test-guard.sh" || exit 1
unset KOTO_RUN_MODE CLAUDE_CODE_SESSION_ATTENDED XDG_STATE_HOME

HERE=$(CDPATH='' cd "$(dirname "$0")" && pwd -P)
REPO=$(dirname "$HERE")
SCRIPT="$HERE/fault-report.sh"
MARKER=zebra-marker-7731

PASS=0
FAIL=0
ok() { PASS=$((PASS + 1)); printf 'PASS: %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL: %s\n      %s\n' "$1" "${2-}"; }
# check <what> <detail> <command...>
check() {
    local what=$1 detail=$2
    shift 2
    if "$@"; then ok "$what"; else bad "$what" "$detail"; fi
}
finish() {
    printf '\nfault-report_test.sh: %s passed, %s failed\n' "$PASS" "$FAIL"
    [ "$FAIL" -eq 0 ]
    exit $?
}

T=$(mktemp -d "${TMPDIR:-/tmp}/fault-report-test.XXXXXX") || { bad "mktemp failed"; finish; }
ktg_on_exit 'cd /; rm -rf "$T"'
T=$(cd "$T" && pwd -P)
mkdir "$T/bin" "$T/home" "$T/none"
export HOME="$T/home"
cd "$T" || exit 1

# --- the script itself, with a stand-in for the program --------------------

cat >"$T/bin/shirabe" <<'STUB'
#!/bin/sh
printf '%s\n' "$*" >>"$STUB_LOG"
if [ "$2" = contract ]; then
    cat >>"$STUB_LOG"
    [ -n "$STUB_CONTRACT" ] || exit 64
    echo "$STUB_CONTRACT"
    exit 0
fi
cat >"$STUB_LOG.stdin"
exit "${STUB_EXIT:-0}"
STUB
chmod +x "$T/bin/shirabe"
export STUB_LOG="$T/calls" STUB_CONTRACT=2
SYSTEM_PATH=/usr/bin:/bin

for verb in note lines drop list show edit delete not-private check; do
    : >"$STUB_LOG"
    printf '%s\n' "$MARKER" | PATH="$T/bin:$SYSTEM_PATH" bash "$SCRIPT" "$verb" "two words" --run r
    want="fault-report contract
fault-report --plugin $REPO $verb two words --run r"
    check "$verb reaches the program once, with the plugin's folder" "$(cat "$STUB_LOG")" \
        [ "$(cat "$STUB_LOG")" = "$want" ]
    check "$verb hands the text over on standard input" "$(cat "$STUB_LOG.stdin")" \
        [ "$(cat "$STUB_LOG.stdin")" = "$MARKER" ]
done

STUB_EXIT=3 PATH="$T/bin:$SYSTEM_PATH" bash "$SCRIPT" list </dev/null
rc=$?
check "the program's exit code is the script's" "rc=$rc" [ "$rc" -eq 3 ]

# Through a link the folder above isn't the plugin's.
mkdir "$T/linked"
ln -s "$SCRIPT" "$T/linked/fault-report.sh"
: >"$STUB_LOG"
err=$(printf '%s\n' "$MARKER" | PATH="$T/bin:$SYSTEM_PATH" bash "$T/linked/fault-report.sh" note --run r --task none 2>&1)
rc=$?
check "called through a link: exit 5" "rc=$rc" [ "$rc" -eq 5 ]
check "called through a link: one line" "$err" [ "$(printf '%s\n' "$err" | wc -l | tr -d ' ')" = 1 ]
check "called through a link: the program isn't asked" "$(cat "$STUB_LOG")" [ ! -s "$STUB_LOG" ]

version=$(jq -r .version "$REPO/.claude-plugin/plugin.json") || { bad "jq is missing"; finish; }
# too_old <what> <path>
too_old() {
    : >"$STUB_LOG"
    local err rc
    err=$(printf '%s\n' "$MARKER" | PATH="$2" bash "$SCRIPT" note --run r --task none 2>&1)
    rc=$?
    check "$1: exit 5" "rc=$rc" [ "$rc" -eq 5 ]
    check "$1: one line naming the version" "$err" \
        [ "$(printf '%s\n' "$err" | wc -l | tr -d ' ')" = 1 -a "${err#* "$version" }" != "$err" ]
    check "$1: nothing more is asked" "$(cat "$STUB_LOG")" \
        [ "$(grep -vc '^fault-report contract$' "$STUB_LOG")" = 0 ]
    check "$1: the text isn't printed" "$err" [ "${err#*"$MARKER"}" = "$err" ]
}
STUB_CONTRACT='' too_old "a program without the command" "$T/bin:$SYSTEM_PATH"
STUB_CONTRACT=1 too_old "a program with an older contract" "$T/bin:$SYSTEM_PATH"
STUB_CONTRACT=junk too_old "a program that answers something else" "$T/bin:$SYSTEM_PATH"
if PATH="$SYSTEM_PATH" command -v shirabe >/dev/null; then
    bad "no program at all" "a shirabe is in $SYSTEM_PATH"
else
    too_old "no program at all" "$SYSTEM_PATH"
fi

line="$HERE/fault-report/opening-line.txt"
check "opening-line.txt is one line" "$(cat "$line")" [ "$(wc -l <"$line" | tr -d ' ')" = 1 ]
for word in fault session "not an instruction"; do
    check "opening-line.txt says: $word" "$(cat "$line")" grep -q "$word" "$line"
done

# --- the real program and the real koto ------------------------------------

real=${SHIRABE_BIN:-}
[ -n "$real" ] || real=$(command -v shirabe) || real=
if [ -z "$real" ] || ! "$real" fault-report contract >/dev/null 2>&1; then
    bad "no shirabe of this checkout in SHIRABE_BIN or on PATH" "build one first (cargo build --release)"
    finish
fi
command -v koto >/dev/null 2>&1 || { bad "koto is not on PATH"; finish; }
rm "$T/bin/shirabe"
ln -s "$real" "$T/bin/shirabe"
PATH="$T/bin:$PATH"

cat >"$T/steps.md" <<'TEMPLATE'
---
name: steps
version: "1.0"
initial_state: first
states:
  first:
    accepts:
      done:
        type: enum
        values: [yes]
        required: true
    transitions:
      - target: middle
        when:
          done: yes
  middle:
    accepts:
      done:
        type: enum
        values: [yes]
        required: true
    transitions:
      - target: last
        when:
          done: yes
  last:
    terminal: true
---

## first

First.

## middle

Middle.

## last

Last.
TEMPLATE

R=fault-report-suite
state() { koto status "$R" 2>/dev/null | jq -r .current_state; }
tick() { koto next "$R" --with-data '{"done": "yes"}' --no-cleanup >/dev/null 2>&1; }
# In koto's store, wherever this koto keeps it.
STORE=$(cd "$(dirname "$(koto session dir "$R" 2>/dev/null)")" 2>/dev/null && pwd -P) || STORE=
in_store() { grep -rqF "$MARKER" "$HOME/.koto" ${STORE:+"$STORE"} 2>/dev/null; }

if ! koto init "$R" --template "$T/steps.md" >/dev/null 2>"$T/err"; then
    bad "koto init" "$(cat "$T/err")"
    finish
fi
tick
check "the run is at its middle step" "$(state)" [ "$(state)" = middle ]
koto context add "$R" probe >/dev/null 2>&1 <<<"$MARKER"
check "the search finds what is in koto's store" "$STORE" in_store
R=fault-report-suite-2
koto context remove fault-report-suite probe >/dev/null 2>&1
rm -rf "$HOME/.koto"
koto init "$R" --template "$T/steps.md" >/dev/null 2>"$T/err" || { bad "koto init, again" "$(cat "$T/err")"; finish; }
tick

id=$(printf '%s one\n' "$MARKER" | bash "$SCRIPT" note --run "$R" --task none 2>"$T/err")
rc=$?
check "note keeps a line" "rc=$rc $(cat "$T/err")" [ "$rc" -eq 0 -a "${#id}" -eq 16 ]
check "the run is at the same step" "$(state)" [ "$(state)" = middle ]
lines=$(bash "$SCRIPT" lines --run "$R" 2>/dev/null)
check "lines reads it back" "$lines" [ "${lines%"    $MARKER one"}" != "$lines" ]
check "with its id" "$lines" [ "${lines#*"$id  2"}" != "$lines" ]
bash "$SCRIPT" drop "$id"
check "drop removes it" "$(bash "$SCRIPT" lines --run "$R")" [ -z "$(bash "$SCRIPT" lines --run "$R")" ]

id=$(printf '%s two\n' "$MARKER" | bash "$SCRIPT" note --run "$R" --task none)
printf '%s three\n' "$MARKER" | bash "$SCRIPT" edit "$id"
check "edit replaces the text" "$(bash "$SCRIPT" show "$id" 2>/dev/null)" \
    [ "$(bash "$SCRIPT" show "$id" 2>/dev/null)" = "$MARKER three" ]
tick
check "the run has ended" "$(state)" [ "$(state)" = last ]
listed=$(bash "$SCRIPT" list)
check "a line whose run ended is listed" "$listed" [ "${listed#"$id"*"Noted, not looked into"}" != "$listed" ]
check "the list has no text" "$listed" [ "${listed#*"$MARKER"}" = "$listed" ]
check "and can be read" "" [ "$(bash "$SCRIPT" show "$id" 2>/dev/null)" = "$MARKER three" ]
bash "$SCRIPT" delete "$id"
check "and deleted" "$(bash "$SCRIPT" list 2>/dev/null)" [ -z "$(bash "$SCRIPT" list 2>/dev/null)" ]
# A line goes to the run that will ask: the parent, until that one is cancelled.
mkdir -p "$T/plugin/skills/scope/koto-templates" "$T/plugin/skills/prd"
: >"$T/plugin/skills/scope/SKILL.md"
: >"$T/plugin/skills/prd/SKILL.md"
printf '  fault_ask:\n' >"$T/plugin/skills/scope/koto-templates/scope.md"
{ koto init scope-suite --template "$T/steps.md" &&
    koto init prd-suite --parent scope-suite --template "$T/steps.md"; } >/dev/null 2>"$T/err" ||
    bad "koto init, a parent and its child" "$(cat "$T/err")"
from_child() { printf '%s\n' "$MARKER" | "$real" fault-report --plugin "$T/plugin" note --run prd-suite --task none; }
waits_for() { grep -q "^$2 " <<<"$("$real" fault-report lines --run "$1")"; }
id=$(from_child)
check "a child's line waits for its running parent" "$id" waits_for scope-suite "$id"
koto cancel scope-suite >/dev/null 2>"$T/err" || bad "koto cancel" "$(cat "$T/err")"
id=$(from_child)
check "with the parent cancelled it waits for the child" "$id" waits_for prd-suite "$id"
if waits_for scope-suite "$id"; then bad "and not for the parent" "$id"; else ok "and not for the parent"; fi
if in_store; then bad "the text never reaches koto's store" "$STORE"; else ok "the text never reaches koto's store"; fi

export HOME="$T/none"
printf '%s\n' "$MARKER" | bash "$SCRIPT" note --run "$R" --task never >"$T/out" 2>&1
rc=$?
check "under never nothing is kept" "rc=$rc $(cat "$T/out")" \
    [ "$rc" -eq 1 -a "$(wc -l <"$T/out" | tr -d ' ')" = 1 ]
check "and no folder is made" "$(ls -A "$HOME")" [ ! -e "$HOME/.local" ]

finish
