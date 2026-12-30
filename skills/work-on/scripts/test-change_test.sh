#!/usr/bin/env bash
# test-change_test.sh -- test-change.sh against a git fixture and a koto
# stand-in.
#
# The fixture is the design's walkthrough repository: greet.sh prints
# `Hello, <name>!` and tests/greet_test.sh asserts it for `World`. Each case
# branches off main, records impl_base and the rules copy as analysis and
# fix_determination's review-level.sh init would, and runs `init`. A panel's
# judgment is written into the session's verdict_ledger.json as panel-scope.sh
# --record leaves it (judge, below), and status reads it back through
# panel-scope.sh --due-items.
#
# Covers:
#   classify   a new test and one that only gained lines are `added`; a removed
#              line, a deleted test and a rename with a changed line are
#              `edited`; a fix's reproducing test changed after its red is
#              `edited` even when it only gained lines
#   init       writes the header once: a second init exits 1, --entry exits 0
#              and writes nothing; an impl_base that isn't where the unit
#              started is refused; a ledger with lines but no header is refused
#   status     exits 0 for added-only tests, and a pass stores HEAD as
#              counted_head while a hold leaves it as it was; with no panel recorded, exits 1
#              holding every edited test as due (`<path> due: no panel has
#              judged it`) with finding test-change/held and no word of a
#              seat; a panel's judgment at the test's content counts it; a
#              later commit to the test holds it as due for that panel until
#              a judgment at the new content; an open weakens finding holds
#              it; uncommitted changes hold; exit 3 when an item is held, the
#              panel retry budget is spent and no late round can be used, exit 1
#              while a retry or a late round is left, exit 2 when the retry
#              record can't be read
#   legacy lines
#              hand-written seat, accept, decline, refuse and overrule lines
#              leave status's exit code and output unchanged, held or
#              counted; record lists them as legacy history
#   the retired person-acceptance header
#              a repository whose CLAUDE.md still declares the header that
#              once required a person to accept (`## $DECL: person`) gets
#              the same status output as one without it
#   removed subcommands
#              seat, accept, decline and overrule exit 64 as unknown
#   observations  due until a panel judges the pair; `covered` and
#              red-first.sh check-green then pass
#   the lock   a live owner makes a writer exit 75; a dead owner's lock is
#              broken
#   record     the kind, the test files, the legacy lines and the state; for
#              a fix, the fix source, the red with its marker, the green and
#              the reproducing test as added
#   a refused read
#              a context read koto refuses fails status and init with 66, the
#              ledger untouched, never reading as an absent key
#   nothing reaches a pull request
#              gh is a stand-in that logs every call, and the log stays
#              empty; the script holds no gh pr edit or comment and has no
#              render subcommand
#   a moved work tree
#              the header's work tree gone: from a clone of the same
#              repository whose HEAD holds impl_base, status gates as it did
#              at the old path and appends one relocate line naming both
#              paths, a second status none, and a judgment made in the
#              relocated tree counts; from a clone whose origin is another
#              repository, or one whose HEAD lacks impl_base, status still
#              exits 2 with the gone work tree's message and writes nothing;
#              covered and record write nothing, record never re-roots from
#              the directory it runs in, and once the move is recorded it
#              shows the relocation and reads the relocated tree from
#              anywhere
#   a rebound session
#              the session listed in another checkout of the same work while
#              the header's work tree still exists: status from it appends
#              one relocate line carrying its HEAD, classify holds its digest,
#              a judgment at the old tree's content leaves it held and one at
#              the bound tree's counts it, status counts from an unrelated
#              directory, and record prints the relocate head; a bound
#              checkout of another repository, or a failed listing, exits 2
#              and writes nothing
#   unusual names and changes
#              a renamed, a deleted and a binary test and one with a space,
#              quotes, glob characters and a non-ASCII letter in its name:
#              status holds each by name, and judgments of them count
#   the programs status starts
#              as many for 228 edited tests as for 20, with three panels
#              recorded, when every test is judged and when every one is due
#   a failing git call
#              each git call of classify and status failing in turn leaves the
#              answer whole or undecided; a judgment at a commit off HEAD's
#              history, or at one that doesn't exist, leaves its test due
#
# Usage: bash skills/work-on/scripts/test-change_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
PLUGIN=$(cd "$HERE/../../.." && pwd)
SCRIPT="$HERE/test-change.sh"
RULES="$HERE/../references/review-level-rules.tsv"
command -v jq  >/dev/null 2>&1 || suite_skip "jq not on PATH"
command -v git >/dev/null 2>&1 || suite_skip "git not on PATH"

PASS=0 FAIL=0
ok()  { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }
eq() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "want [$2], got [$3]"; fi; }
has() { case "$3" in *"$2"*) ok "$1" ;; *) bad "$1" "[$3] lacks [$2]" ;; esac; }
hasnt() { case "$3" in *"$2"*) bad "$1" "[$3] holds [$2]" ;; *) ok "$1" ;; esac; }

W=$(mktemp -d) || { echo "FAIL: could not create a temporary directory"; exit 1; }
ktg_on_exit 'rm -rf "$W"'
export HOME="$W/home"
mkdir -p "$HOME"
export GIT_CONFIG_NOSYSTEM=1
git config --global user.email t@example.com
git config --global user.name t
export SHIRABE_STATE_DIR="$W/state"
export TEST_CHANGE_LOCK_WAIT=1

# --- koto stand-in: context add|get|exists under $SHIM_STORE/<s>/<key>, a
# version at the floor, and status for a session whose directory exists. The
# version is read from assert-koto-floor.sh, so raising the floor doesn't
# leave the stand-in below it.
BIN="$W/bin"
STORE="$W/store"
mkdir -p "$BIN" "$STORE"
SHIM_FLOOR=$(env -u KOTO_FLOOR bash "$PLUGIN/scripts/assert-koto-floor.sh" --print-floor 2>"$W/floor.err")
[ -n "$SHIM_FLOOR" ] || { echo "FAIL: assert-koto-floor.sh --print-floor printed no floor: $(head -c 400 "$W/floor.err")"; exit 1; }
# SHIM_REFUSE=<s> refuses every context call on <s>, and SHIM_REFUSE_KEY=<key>
# every `context exists` of <key>, the way koto refuses a session bound to
# another workspace: the refusal on stdout, exit 2 (or SHIM_REFUSE_RC).
cat > "$BIN/koto" <<'SHIM'
#!/usr/bin/env bash
case "$1" in
    version) echo "koto $SHIM_FLOOR (shim)"; exit 0 ;;
    status) [ -d "$SHIM_STORE/$2" ] || { echo "workflow not found" >&2; exit 2; }; echo '{}'; exit 0 ;;
    context) ;;
    session)
        # `session list`: one {id, execution_dir} per session under
        # $SHIM_STORE, the directory read from its execution_dir file and left
        # out when there is none. SHIM_LIST_FAIL makes the listing fail.
        # `session dir <s>`: the session's directory, where its koto log
        # (koto-<s>.state.jsonl) is kept.
        if [ "$2" = dir ]; then
            [ -d "$SHIM_STORE/$3" ] || { echo "shim: no session $3" >&2; exit 2; }
            printf '%s\n' "$SHIM_STORE/$3"
            exit 0
        fi
        [ "$2" = list ] || { echo "shim: unsupported $*" >&2; exit 2; }
        [ -z "${SHIM_LIST_FAIL:-}" ] || { echo "shim: session list failed" >&2; exit 1; }
        for d in "$SHIM_STORE"/*/; do
            [ -d "$d" ] || continue
            id=$(basename "$d")
            if [ -f "$d/execution_dir" ]; then
                jq -nc --arg id "$id" --arg dir "$(cat "$d/execution_dir")" '{id: $id, execution_dir: $dir}'
            else
                jq -nc --arg id "$id" '{id: $id}'
            fi
        done | jq -s .
        exit 0 ;;
    *) echo "shim: unsupported $*" >&2; exit 2 ;;
esac
if [ "${SHIM_REFUSE:-}" = "$3" ] || { [ "$2" = exists ] && [ "${SHIM_REFUSE_KEY:-}" = "$4" ]; }; then
    printf '{"error":{"code":"session_bound_elsewhere","message":"session %s is bound to another workspace"}}\n' "$3"
    exit "${SHIM_REFUSE_RC:-2}"
fi
f="$SHIM_STORE/$3/$4"
case "$2" in
    add) mkdir -p "$SHIM_STORE/$3"; cat > "$f" ;;
    get) [ -f "$f" ] || exit 1; cat "$f" ;;
    exists) [ -f "$f" ] ;;
    remove) rm -f "$f" ;;
esac
SHIM
chmod +x "$BIN/koto"
export SHIM_STORE="$STORE" SHIM_FLOOR

# --- gh stand-in: logs every call and fails. Nothing test-change.sh does may
# reach GitHub, so the log must stay empty to the end.
export GH_LOG="$W/gh.calls"
: > "$GH_LOG"
cat > "$BIN/gh" <<'SHIM'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$GH_LOG"
exit 1
SHIM
chmod +x "$BIN/gh"

# --- the fixture repository --------------------------------------------------------
R="$W/repo"
mkdir -p "$R/tests"
cd "$R" || exit 1
git init -q -b main .
cat > greet.sh <<'EOF'
#!/bin/sh
echo "Hello, $1!"
EOF
# Long enough that a rename with one changed line is still paired as a rename.
cat > tests/greet_test.sh <<'EOF'
#!/bin/sh
# The greeting for a name.
# It runs greet.sh with World and compares the whole line.
# Nothing else is checked here.
out=$(./greet.sh World)
[ "$out" = "Hello, World!" ] || { echo "expected Hello, World! got $out"; exit 1; }
EOF
cat > tests/other_test.sh <<'EOF'
#!/bin/sh
# A second test with its own content, so its deletion can't pass for a rename.
for word in alpha beta gamma delta; do
    [ -n "$word" ] || exit 1
done
EOF
chmod +x greet.sh tests/*.sh
git add -A
git commit -q -m base
BASE=$(git rev-parse HEAD)

OUT="" RC=0
run() {
    OUT=$(cd "$R" && PATH="$BIN:$PATH" bash "$SCRIPT" "$@" 2>"$W/err")
    RC=$?
}
ledger() { cat "$STORE/$1/test_change_ledger.jsonl" 2>/dev/null; }

# start <session>: a branch off main and a session at fix_determination.
start() {
    git checkout -q main
    git checkout -q -B "b-$1"
    rm -rf "${STORE:?}/$1"
    mkdir -p "$STORE/$1"
    printf '%s\n' "$BASE" > "$STORE/$1/impl_base"
    cp "$RULES" "$STORE/$1/review_level_rules.tsv"
    printf '### Step 2: greet\n\n**Acceptance Criteria**:\n\n- [ ] greet prints without the exclamation mark\n\n**Check**: run it\n' > "$STORE/$1/context.md"
    run init "$1"
    [ "$RC" = 0 ] || bad "$1: init" "exit $RC: $OUT $(cat "$W/err")"
}


# judge <session> <dir> <item> [<content> [<judgment> [<panel>]]]: one
# recorded round of <panel> (scrutiny by default) whose seat judged <item> at
# <content> (a test's blob at <dir>'s HEAD by default) as <judgment> (corrects
# by default), at <dir>'s HEAD, in verdict_ledger.json as panel-scope.sh
# --record leaves it.
judge() {
    local s="$1" d="$2" item="$3" content="${4:-}" verdict="${5:-corrects}" panel="${6:-scrutiny}" head f run
    head=$(git -C "$d" rev-parse HEAD)
    [ -n "$content" ] || content=$(git -C "$d" rev-parse "HEAD:$item")
    f="$STORE/$s/verdict_ledger.json"
    [ -s "$f" ] || printf '{}\n' > "$f"
    run="run-$(jq '(.history // []) | length' "$f")-$panel"
    jq --arg p "$panel" --arg run "$run" --arg item "$item" --arg c "$content" --arg j "$verdict" --arg h "$head" '
        .seats["\($p)/seat"] = {verdict: "pass", run: $run}
        | .history = ((.history // []) + [{panel: $p, decisions: [{seat: "seat", run: $run, decision: "full"}]}])
        | .runs[$run] = {recorded: true, panel: $p}
        | .judgments[$p] = ((.judgments[$p] // []) + [{item: $item, content: $c, judgment: $j, by: "seat", run: $run, judged_at: $h}])' \
        "$f" > "$f.next" && mv "$f.next" "$f"
}
# spend <session>: the panel retry budget used up, as panel-retry-budget.sh
# records three granted retries.
spend() { printf 'scrutiny 3\nscrutiny 2\nscrutiny 1\n' > "$STORE/$1/panel_retries"; }

# --- classify ------------------------------------------------------------------------
echo "--- classify"
S=cls
start "$S"
printf '#!/bin/sh\n[ 1 -eq 1 ]\n' > tests/new_test.sh
printf 'echo extra\n' >> tests/other_test.sh
git add -A && git commit -q -m "test: add"
run classify "$S"
has "a new test is added" "added	tests/new_test.sh	" "$OUT"
has "a test that only gained lines is added" "added	tests/other_test.sh	" "$OUT"
run status "$S"
eq "added-only: status exits 0" 0 "$RC"
has "added-only: counted" "counted: no edited test or observation needs a panel's judgment" "$OUT"
eq "added-only: a pass records counted_head at HEAD" "$(git rev-parse HEAD)" "$(cat "$STORE/$S/counted_head" 2>/dev/null)"
CLS_COUNTED=$(git rev-parse HEAD)
eq "added-only: no acceptance recorded" 0 "$(ledger "$S" | jq -r 'select(.event == "accept")' | wc -l | tr -d ' ')"

sed -i.bak 's/Hello, World!/Hello, World/' tests/greet_test.sh && rm -f tests/greet_test.sh.bak
git rm -q tests/other_test.sh
git commit -q -am "test: edit and delete"
run classify "$S"
has "a removed line is edited" "edited	tests/greet_test.sh	$(git rev-parse HEAD:tests/greet_test.sh)" "$OUT"
has "a deleted test is edited" "edited	tests/other_test.sh	deleted" "$OUT"
run status "$S"
eq "an edit: status exits 1" 1 "$RC"
has "an edit: held as due" "held: tests/greet_test.sh due: no panel has judged it" "$OUT"
has "a deletion: held as due" "held: tests/other_test.sh due: no panel has judged it" "$OUT"
has "the hold prints finding test-change/held" '"rule_id":"test-change/held"' "$OUT"
eq "a hold leaves counted_head where the last pass put it" "$CLS_COUNTED" "$(cat "$STORE/$S/counted_head" 2>/dev/null)"

# A test the run itself added, changed after a panel recorded: `added` against
# the base whatever happens to it, so it is compared with what was judged.
S=own
start "$S"
printf '#!/bin/sh\n[ 1 -eq 1 ]\n[ 2 -eq 2 ]\n' > tests/own_test.sh
printf '#!/bin/sh\n[ 3 -eq 3 ]\n' > tests/gone_test.sh
git add tests/own_test.sh tests/gone_test.sh && git commit -q -m "test: add two"
jq -n --arg h "$(git rev-parse HEAD)" '{seats: {"scrutiny/completeness": {judged_at: $h}}}' > "$STORE/$S/verdict_ledger.json"
run classify "$S"
has "an own test as it was judged is added" "added	tests/own_test.sh	" "$OUT"
printf '[ 4 -eq 4 ]\n' >> tests/own_test.sh
git commit -q -am "test: only gains a line"
run classify "$S"
has "an own test that only gained a line since is added" "added	tests/own_test.sh	" "$OUT"
printf '#!/bin/sh\n[ 1 -eq 1 ]\n' > tests/own_test.sh
git rm -q tests/gone_test.sh
git commit -q -am "test: lose lines"
run classify "$S"
has "an own test that lost a line since is edited" "edited	tests/own_test.sh	$(git rev-parse HEAD:tests/own_test.sh)" "$OUT"
has "an own test deleted since is edited" "edited	tests/gone_test.sh	deleted" "$OUT"
run status "$S"
eq "an own test that lost a line: status exits 1" 1 "$RC"
has "an own test that lost a line: held as due" "held: tests/own_test.sh due for scrutiny" "$OUT"
jq -n --arg h "$(git rev-parse HEAD)" '{seats: {"scrutiny/completeness": {judged_at: $h}}}' > "$STORE/$S/verdict_ledger.json"
run classify "$S"
has "judged as it is now, it is added again" "added	tests/own_test.sh	" "$OUT"

S=ren
start "$S"
git mv tests/greet_test.sh tests/hello_test.sh
sed -i.bak 's/Hello, World!/Hello, World/' tests/hello_test.sh && rm -f tests/hello_test.sh.bak
git commit -q -am "test: rename with a change"
run classify "$S"
has "a rename with a changed line is edited" "edited	tests/hello_test.sh	" "$OUT"
run status "$S"
has "a rename with a change: held" "held: tests/hello_test.sh due: no panel has judged it" "$OUT"

# --- init ------------------------------------------------------------------------------
echo "--- init"
S=ini
start "$S"
eq "the header is the first line" header "$(ledger "$S" | head -n 1 | jq -r .event)"
eq "the header names the author" "agent:$S" "$(ledger "$S" | head -n 1 | jq -r .author)"
eq "the header records impl_base" "$BASE" "$(ledger "$S" | head -n 1 | jq -r .impl_base)"
run init "$S"
eq "a second init exits 1" 1 "$RC"
has "a second init is refused" "refused: the ledger's header is already written" "$OUT"
run init "$S" --entry
eq "init --entry on a header exits 0" 0 "$RC"
eq "init --entry wrote nothing" 1 "$(ledger "$S" | wc -l | tr -d ' ')"

S=nohdr
start "$S"
sed -i.bak 's/Hello, World!/Hello, World/' tests/greet_test.sh && rm -f tests/greet_test.sh.bak
git commit -q -am "test: edit"
ledger "$S" | tail -n +2 > "$W/nohdr"
printf '{"ts":"t","event":"note","file":"x","reason":"y"}\n' >> "$W/nohdr"
cp "$W/nohdr" "$STORE/$S/test_change_ledger.jsonl"
run status "$S"
eq "no header: status exits 1" 1 "$RC"
has "no header: held" "held: no header" "$OUT"
run init "$S"
eq "lines without a header: init exits 1" 1 "$RC"

S=oldbase
git checkout -q main
git checkout -q -B b-oldbase
printf 'x\n' > NOTE.md && git add NOTE.md && git commit -q -m "chore: a commit on the branch"
printf 'y\n' >> NOTE.md && git commit -q -am "chore: another"
rm -rf "${STORE:?}/$S"; mkdir -p "$STORE/$S"
git rev-parse HEAD~1 > "$STORE/$S/impl_base"
cp "$RULES" "$STORE/$S/review_level_rules.tsv"
run init "$S"
eq "an impl_base that isn't where the unit started: exit 1" 1 "$RC"
has "the refusal says why" "is not where this unit started" "$OUT"


# --- the panels judge ------------------------------------------------------------------
echo "--- the panels judge"
S=acc
start "$S"
sed -i.bak 's/Hello, World!/Hello, World/' tests/greet_test.sh && rm -f tests/greet_test.sh.bak
git commit -q -am "test: drop the exclamation mark"
run note "$S" --file tests/greet_test.sh --reason "the issue drops the exclamation mark"
eq "note exits 0" 0 "$RC"
run status "$S"
eq "no panel recorded: an edited test holds (exit 1)" 1 "$RC"
has "no panel recorded: the test is named as due" "held: tests/greet_test.sh due: no panel has judged it" "$OUT"
has "no panel recorded: the hold prints finding test-change/held" '"rule_id":"test-change/held"' "$OUT"
hasnt "no panel recorded: nothing says to mint a seat" "mint" "$OUT"
hasnt "no panel recorded: nothing says to commission a seat" "commission" "$OUT"
hasnt "no panel recorded: no seat is named" "seat" "$OUT"
[ ! -e "$STORE/$S/counted_head" ] && ok "a hold before any pass records no counted_head" \
    || bad "a hold before any pass records no counted_head" "counted_head is [$(cat "$STORE/$S/counted_head")]"
eq "status wrote no line" 2 "$(ledger "$S" | wc -l | tr -d ' ')"

judge "$S" "$R" tests/greet_test.sh
run status "$S"
eq "a panel's corrects at the test's content: status exits 0" 0 "$RC"
has "the panels' judgment counts it" "counted: the panels judged every edited test" "$OUT"
eq "a counted edit records counted_head at HEAD, 40 hex" "$(git rev-parse HEAD)" "$(cat "$STORE/$S/counted_head" 2>/dev/null)"

printf '# changed again\n' >> tests/greet_test.sh
git commit -q -am "test: touch the judged test"
run status "$S"
eq "a later commit to a judged test: exit 1" 1 "$RC"
has "a later commit: due for the panel that judged it" "held: tests/greet_test.sh due for scrutiny" "$OUT"
judge "$S" "$R" tests/greet_test.sh
run status "$S"
eq "a judgment at the new content: status exits 0" 0 "$RC"

printf 'dirty\n' >> greet.sh
run status "$S"
eq "uncommitted changes: exit 1" 1 "$RC"
has "uncommitted changes: held" "held: uncommitted changes" "$OUT"
git checkout -q -- greet.sh

# An open weakens finding holds the test though a judgment matches its content.
S=weak
start "$S"
sed -i.bak 's/Hello, World!/Hello, World/' tests/greet_test.sh && rm -f tests/greet_test.sh.bak
git commit -q -am "test: loosen"
judge "$S" "$R" tests/greet_test.sh "" weakens
jq '.findings = {f1: {panel: "scrutiny", severity: "blocking", rule_id: "review/test-edit-weakens",
                      summary: "the edit drops the check", location: {path: "tests/greet_test.sh"},
                      raiser: {kind: "seat", name: "seat"}, round: 1, records: []}}' \
    "$STORE/$S/verdict_ledger.json" > "$W/weak.json" && mv "$W/weak.json" "$STORE/$S/verdict_ledger.json"
run status "$S"
eq "an open weakens: exit 1" 1 "$RC"
has "an open weakens: held naming it" "held: tests/greet_test.sh weakens: an open finding of scrutiny" "$OUT"

# The retry budget: a held item with no retry left ends the run (exit 3) when no
# panel has judged the test. Otherwise it goes back in a late round, or is
# undecided (exit 2) while koto's log can't be read; late-test-rounds_test.sh
# holds the rest of that question.
S=spent
start "$S"
sed -i.bak 's/Hello, World!/Hello, World/' tests/greet_test.sh && rm -f tests/greet_test.sh.bak
git commit -q -am "test: loosen"
printf 'scrutiny 3\nscrutiny 2\n' > "$STORE/$S/panel_retries"
run status "$S"
eq "a held test with a retry left: exit 1" 1 "$RC"
hasnt "a retry left: no budget line" "budget spent" "$OUT"
spend "$S"
run status "$S"
eq "a held test with the budget spent: exit 3" 3 "$RC"
has "the budget spent: held says so" "held: budget spent: panel-retry-budget.sh --remaining reports no retry left" "$OUT"
judge "$S" "$R" tests/greet_test.sh
run status "$S"
eq "the budget spent but nothing held: exit 0" 0 "$RC"
printf 'dirty\n' >> greet.sh
run status "$S"
eq "the budget spent, held only by uncommitted changes: exit 1" 1 "$RC"
git checkout -q -- greet.sh
printf '# again\n' >> tests/greet_test.sh && git commit -q -am "test: again"
run status "$S"
eq "a judged test edited again, no koto log: exit 2" 2 "$RC"
printf '%s\n' '{"type":"workflow_initialized","payload":{}}' '{"type":"transitioned","payload":{"from":"verification","to":"pass_counting"}}' \
    > "$STORE/$S/koto-$S.state.jsonl"
run status "$S"
eq "the same with koto's log there: exit 1" 1 "$RC"
has "the same with koto's log there: the first line names the late round" "late round: counts, 0 of 2 used" "${OUT%%$'\n'*}"
printf 'not a record line\n' > "$STORE/$S/panel_retries"
run status "$S"
eq "a retry record that can't be read: exit 2" 2 "$RC"

# A unit no panel has judged, sent back once already (a docs or task route
# that never reaches a panel): a second hold ends the run (exit 3) instead of
# looping.
S=nopanel
start "$S"
sed -i.bak 's/Hello, World!/Hello, World/' tests/greet_test.sh && rm -f tests/greet_test.sh.bak
git commit -q -am "test: loosen"
run status "$S"
eq "no panel, never sent back: exit 1" 1 "$RC"
jq -nc '{type: "evidence_submitted", payload: {state: "pass_counting", fields: {counting_status: "declined"}}}' \
    > "$STORE/$S/koto-$S.state.jsonl"
run status "$S"
eq "a declined submission still being evaluated doesn't count against itself: exit 1" 1 "$RC"
jq -nc '{type: "transitioned", payload: {from: "pass_counting", to: "implementation"}}' >> "$STORE/$S/koto-$S.state.jsonl"
run status "$S"
eq "no panel, sent back once already: exit 3" 3 "$RC"
has "no panel, sent back once: held says no panel was reached" "held: no panel reached: the run already went back once" "$OUT"
judge "$S" "$R" tests/greet_test.sh
printf '# again\n' >> tests/greet_test.sh && git commit -q -am "test: again"
run status "$S"
eq "a panel on record, the same declined lap behind it: exit 1, the panels re-judge" 1 "$RC"
has "a panel on record: held as due for it" "held: tests/greet_test.sh due for scrutiny" "$OUT"

# --- legacy lines ----------------------------------------------------------------------
# Seat, accept, decline, refuse and overrule lines a run wrote before the
# panels took over: nothing counts them, held or counted.
echo "--- legacy lines"
S=legacy
start "$S"
sed -i.bak 's/Hello, World!/Hello, World/' tests/greet_test.sh && rm -f tests/greet_test.sh.bak
git commit -q -am "test: loosen"
LEG_DIGEST=$(git rev-parse HEAD:tests/greet_test.sh)
legacy_lines() {
    jq -nc --arg s "$1" --arg d "$LEG_DIGEST" '
        {ts: "2026-01-01T00:00:00Z", event: "seat", identity: "agent:\($s)/accept-1", nonce: "n", source: "session", rule: "interim"},
        {ts: "2026-01-01T00:00:01Z", event: "accept", id: "accept-3", identity: "agent:\($s)/accept-1", kind: "agent", authority: "reviewer",
         files: [{path: "tests/greet_test.sh", digest: $d}], reason: "hand-written acceptance", outcome: "allow", session_exists: false, source: "session", rule: "interim"},
        {ts: "2026-01-01T00:00:02Z", event: "decline", id: "decline-4", identity: "agent:\($s)/accept-2", kind: "agent", authority: "reviewer",
         files: [{path: "tests/greet_test.sh", digest: $d}], reason: "hand-written decline", outcome: "allow", session_exists: false, source: "session", rule: "interim"},
        {ts: "2026-01-01T00:00:03Z", event: "refuse", action: "accept", identity: "agent:other", kind: "agent", authority: "reviewer",
         files: [], reason: "x", outcome: "refuse", rule_id: "unminted-seat", detail: "d", source: "session", rule: "interim"},
        {ts: "2026-01-01T00:00:04Z", event: "overrule", id: "overrule-5", identity: "agent:coord", kind: "agent", authority: "coordinator",
         target: "accept-3", target_authority: "reviewer", files: [{path: "tests/greet_test.sh", digest: $d}], reason: "hand-written overrule",
         outcome: "allow", session_exists: true, source: "session", rule: "interim"}'
}
run status "$S"
HELD_RC=$RC HELD_OUT=$OUT
cp "$STORE/$S/test_change_ledger.jsonl" "$W/legacy.clean"
legacy_lines "$S" >> "$STORE/$S/test_change_ledger.jsonl"
run status "$S"
eq "legacy lines, held: the same exit code" "$HELD_RC" "$RC"
eq "legacy lines, held: the same output" "$HELD_OUT" "$OUT"
judge "$S" "$R" tests/greet_test.sh
cp "$W/legacy.clean" "$STORE/$S/test_change_ledger.jsonl"
run status "$S"
CNT_RC=$RC CNT_OUT=$OUT
legacy_lines "$S" >> "$STORE/$S/test_change_ledger.jsonl"
run status "$S"
eq "legacy lines, counted: the same exit code" "$CNT_RC" "$RC"
eq "legacy lines, counted: the same output" "$CNT_OUT" "$OUT"
eq "legacy lines, counted: exit 0" 0 "$RC"
run record "$S"
eq "record with legacy lines exits 0" 0 "$RC"
has "record lists a seat line as legacy" "legacy, ignored: seat agent:$S/accept-1 minted" "$OUT"
has "record lists an accept line as legacy" "legacy, ignored: accept accept-3 by agent:$S/accept-1" "$OUT"
has "record lists a decline line as legacy" "legacy, ignored: decline decline-4" "$OUT"
has "record lists a refuse line as legacy" "legacy, ignored: refuse: accept refused, rule unminted-seat" "$OUT"
has "record lists an overrule line as legacy" "legacy, ignored: overrule overrule-5" "$OUT"
has "record prints the state from the panels" "state: counted" "$OUT"
has "record prints the unit's kind" "unit: not determined" "$OUT"
has "record prints each test file as edited" "edited tests/greet_test.sh" "$OUT"

# --- observations ----------------------------------------------------------------------
echo "--- observations"
S=obs
start "$S"
printf '{"ts":"t","event":"determine","kind":"fix","source":"label:bug"}\n' > "$STORE/$S/fix_kind.jsonl"
jq -n '{schema: "shirabe-red-first/v1", red: null, green: null,
        observations: {before: {digest: "b1b1", text: "before text", head: "x", recorded_at: "t"},
                       after: {digest: "a2a2", text: "after text", head: "x", recorded_at: "t"}}}' > "$STORE/$S/red_first.json"
printf 'fixed\n' > FIXED.md && git add FIXED.md && git commit -q -m "fix: it"
run status "$S"
eq "an observation pair: status exits 1" 1 "$RC"
has "the pair is due" "held: observation due: no panel has judged it" "$OUT"
run covered "$S" observation:before observation:after
eq "covered before a panel judged the pair: exit 1" 1 "$RC"
OUT=$(cd "$R" && PATH="$BIN:$PATH" bash "$HERE/red-first.sh" check-green "$S" 2>/dev/null); RC=$?
eq "check-green before a panel judged the pair: exit 1" 1 "$RC"
has "check-green before a panel judged the pair: the pair is not counted" "refused: the observation pair is not counted at its current digests" "$OUT"
judge "$S" "$R" observation b1b1/a2a2 shown
run covered "$S" observation:before observation:after
eq "covered after a panel judged the pair shown: exit 0" 0 "$RC"
OUT=$(cd "$R" && PATH="$BIN:$PATH" bash "$HERE/red-first.sh" check-green "$S" 2>/dev/null); RC=$?
eq "check-green after a panel judged the pair shown: exit 0" 0 "$RC"
run status "$S"
eq "status after a panel judged the pair shown: exit 0" 0 "$RC"

# A fix's reproducing test changed after the red, only gaining lines.
S=redt
start "$S"
printf '#!/bin/sh\nfalse\n' > tests/empty_test.sh && git add -A && git commit -q -m "test: reproduce"
printf '{"ts":"t","event":"determine","kind":"fix","source":"label:bug"}\n' > "$STORE/$S/fix_kind.jsonl"
jq -n --arg b "$(git rev-parse HEAD:tests/empty_test.sh)" '{schema: "shirabe-red-first/v1",
    red: {command: ["sh", "tests/empty_test.sh"], tests: [{path: "tests/empty_test.sh", blob: $b}], harness: []},
    observations: {}, green: null}' > "$STORE/$S/red_first.json"
run status "$S"
eq "a reproducing test as the red ran it: counted" 0 "$RC"
printf '# more\n' >> tests/empty_test.sh && git commit -q -am "test: grow the reproducing test"
run classify "$S"
has "a reproducing test changed since the red is edited" "edited	tests/empty_test.sh	" "$OUT"
run status "$S"
has "and held" "held: tests/empty_test.sh due: no panel has judged it" "$OUT"

# --- removed subcommands ----------------------------------------------------------------
echo "--- removed subcommands"
for sub in seat accept decline overrule; do
    run "$sub" acc
    eq "$sub: exit 64" 64 "$RC"
    has "$sub: named as an unknown subcommand" "unknown subcommand [$sub]" "$(cat "$W/err")"
done

# --- the lock -----------------------------------------------------------------------------
echo "--- the lock"
S=lck
start "$S"
LOCKDIR="$SHIRABE_STATE_DIR/locks/test-change.$S.lock"
sleep 30 &
LIVE=$!
mkdir -p "$LOCKDIR"
printf '%s\t%s\n' "$LIVE" "$(ps -o lstart= -p "$LIVE" | tr -s ' ' | sed 's/^ //; s/ $//')" > "$LOCKDIR/owner"
run note "$S" --file tests/greet_test.sh --reason "x"
eq "a live owner: exit 75" 75 "$RC"
kill "$LIVE" 2>/dev/null
wait "$LIVE" 2>/dev/null
run note "$S" --file tests/greet_test.sh --reason "x"
eq "a dead owner's lock is broken" 0 "$RC"
sleep 30 &
LIVE=$!
printf '%s\t%s\n' "$LIVE" "$(ps -o lstart= -p "$LIVE" | tr -s ' ' | sed 's/^ //; s/ $//')" > "$LOCKDIR"
run note "$S" --file tests/greet_test.sh --reason "x"
eq "a lock file with a live owner: exit 75" 75 "$RC"
kill "$LIVE" 2>/dev/null
wait "$LIVE" 2>/dev/null
run note "$S" --file tests/greet_test.sh --reason "x"
eq "a lock file whose owner is gone is broken" 0 "$RC"
[ -e "$LOCKDIR" ] && bad "the lock is released after the write" "[$LOCKDIR] is there" || ok "the lock is released after the write"

# Five writers race for one session's lock, under a mkdir that reports success
# for a directory that already exists, the way uutils mkdir (Ubuntu 26.04) did
# when it lost the race to create one. The writer that gets the lock is held at
# its first ledger read until the others have given up.
rm -rf "$LOCKDIR"
RACE="$W/race"
rm -rf "$RACE"
mkdir -p "$RACE/bin"
printf '#!/bin/sh\nexec %s -p "$@"\n' "$(command -v mkdir)" > "$RACE/bin/mkdir"
cat > "$RACE/bin/koto" <<EOF
#!/usr/bin/env bash
if [ "\${1-}" = context ] && [ "\${2-}" = exists ]; then
    : > "$RACE/in.\$\$"
    n=0
    until [ -e "$RACE/release" ] || [ "\$n" -ge 150 ]; do sleep 0.1; n=\$((n + 1)); done
fi
exec "$BIN/koto" "\$@"
EOF
chmod +x "$RACE/bin/mkdir" "$RACE/bin/koto"
PIDS=""
for i in 1 2 3 4 5; do
    (cd "$R" && PATH="$RACE/bin:$BIN:$PATH" bash "$SCRIPT" note "$S" --file tests/greet_test.sh --reason "race $i" >/dev/null 2>&1
     echo "$?" > "$RACE/rc.$i") &
    PIDS="$PIDS $!"
done
n=0
until [ "$(ls "$RACE" | grep -c '^rc\.')" -ge 4 ] || [ "$n" -ge 150 ]; do sleep 0.1; n=$((n + 1)); done
eq "five writers racing for one session's lock: exactly one wins" 1 "$(ls "$RACE" | grep -c '^in\.')"
: > "$RACE/release"
# shellcheck disable=SC2086
wait $PIDS
eq "  ... and the other four exit 75" 4 "$(cat "$RACE"/rc.* | grep -c '^75$')"

# --- the retired person-acceptance header ----------------------------------------------
# The declaration is no longer read: a repository that still carries it gets
# the same status output as one without it.
# The header's name is built from two parts, so a search for it finds no
# reader anywhere in the plugin.
DECL="Test Change"
DECL="$DECL Acceptance"
echo "--- the retired person-acceptance header"

# start_here <session> [<init args>...]: a session whose impl_base is HEAD.
start_here() {
    local s="$1"
    shift
    rm -rf "${STORE:?}/$s"
    mkdir -p "$STORE/$s"
    git rev-parse HEAD > "$STORE/$s/impl_base"
    cp "$RULES" "$STORE/$s/review_level_rules.tsv"
    printf '## Acceptance Criteria\n\n- [ ] the greeting\n' > "$STORE/$s/context.md"
    run init "$s" "$@"
    [ "$RC" = 0 ] || bad "$s: init" "exit $RC: $OUT $(cat "$W/err")"
}
hdr_of() { ledger "$1" | head -n 1 | jq -r "$2"; }

git checkout -q main
git checkout -q -B b-undeclared
start_here und
sed -i.bak 's/Hello, World!/Hello, World/' tests/greet_test.sh && rm -f tests/greet_test.sh.bak
git commit -q -am "test: drop the mark"
run status und
UND_RC=$RC UND_OUT=$OUT
hasnt "the header records no person requirement" "person_required" "$(hdr_of und .)"

git checkout -q -B b-person main
printf '# greet\n\n## %s: person\n' "$DECL" > CLAUDE.md
git add CLAUDE.md && git commit -q -m "docs: require a person"
start_here dp
sed -i.bak 's/Hello, World!/Hello, World/' tests/greet_test.sh && rm -f tests/greet_test.sh.bak
git commit -q -am "test: drop the mark"
printf '## %s: person\n' "$DECL" > CLAUDE.local.md
run status dp
rm -f CLAUDE.local.md
eq "a person header: the same exit code as none" "$UND_RC" "$RC"
eq "a person header: the same status output as none" "$UND_OUT" "$OUT"
hasnt "a person header: the header records no person requirement" "person_required" "$(hdr_of dp .)"


# --- a merge of main onto a branch-only base (#1603) ----------------------------------------
# impl_base is a commit only on the branch, so it isn't an ancestor of the
# merge-base with main. The default branch here is b-1603-main, read through
# origin/main, so main itself stays where the other sections expect it.
echo "--- a merge of main onto a branch-only base"
git checkout -q -B b-1603-main "$BASE"
git checkout -q -B b-1603 "$BASE"
printf '#!/bin/sh\n[ 2 -eq 2 ]\n' > tests/shared_test.sh
git add -A && git commit -q -m "test: shared work before the unit"
S=mob
start_here "$S"
printf '#!/bin/sh\n' > tests/other_test.sh
git commit -q -am "test: the unit's own edit"
git checkout -q b-1603-main
sed -i.bak 's/Hello, World!/Hello, World/' tests/greet_test.sh && rm -f tests/greet_test.sh.bak
git commit -q -am "test: main edits a test"
git update-ref refs/remotes/origin/main "$(git rev-parse HEAD)"
git checkout -q b-1603
git merge -q --no-edit b-1603-main >/dev/null
run status "$S"
eq "a merge of main onto a branch-only base: status holds on the unit's own edit" 1 "$RC"
has "a merge of main onto a branch-only base: the unit's own edit is held" "held: tests/other_test.sh due: no panel has judged it" "$OUT"
case "$OUT" in
    *"held: tests/greet_test.sh"*) bad "a merge of main onto a branch-only base: main's test edit isn't held as the unit's own" "[$OUT]" ;;
    *) ok "a merge of main onto a branch-only base: main's test edit isn't held as the unit's own" ;;
esac
git update-ref -d refs/remotes/origin/main


# --- record of a fix ---------------------------------------------------------------------------
echo "--- record of a fix"
S=rec
start "$S"
printf '{"ts":"t","event":"determine","kind":"fix","source":"label:bug","report_source":"issue"}\n' > "$STORE/$S/fix_kind.jsonl"
printf '#!/bin/sh\nfalse\n' > tests/empty_test.sh && git add -A && git commit -q -m "test: reproduce"
jq -n --arg b "$(git rev-parse HEAD:tests/empty_test.sh)" --arg base "$BASE" --arg head "$(git rev-parse HEAD)" '{schema: "shirabe-red-first/v1",
    red: {command: ["sh", "tests/run.sh"], base: $base, head: $base, tests: [{path: "tests/empty_test.sh", blob: $b}], harness: [], exit: 1,
          marker_context: "running\nerror: name required\ndone", passage: "prints Hello, ! instead of error: name required",
          marker: "error: name required", report_source: "issue", ran_at: "t1"},
    observations: {}, green: {command: ["sh", "tests/run.sh"], head: $head, exit: 0, ran_at: "t2"}}' > "$STORE/$S/red_first.json"
run record "$S"
eq "record of a fix: exit 0" 0 "$RC"
has "record prints the fix source" "unit: fix (source label:bug)" "$OUT"
has "record prints the red" "red: sh tests/run.sh on base $BASE exited 1" "$OUT"
has "record prints the marker" "marker: error: name required" "$OUT"
has "record prints the green" "green: sh tests/run.sh at $(git rev-parse HEAD) exited 0" "$OUT"
has "record prints the reproducing test as added" "added tests/empty_test.sh" "$OUT"
has "record prints the state" "state: counted" "$OUT"

# --- a refused read ------------------------------------------------------------------------
# koto refuses a read of a session bound to another workspace, printing the
# refusal on stdout and exiting 2. That is a failed read, which fails the
# command rather than reading as an absent key.
echo "--- a refused read"
S=refu
start "$S"
LEDGER_REFU=$(ledger "$S")
SHIM_REFUSE=$S run status "$S"
eq "status on a refused session: exit 66 rather than reading as an absent key" 66 "$RC"
hasnt "status on a refused session: koto's refusal kept off stdout" "session_bound_elsewhere" "$OUT"
has "status on a refused session: koto's refusal on stderr" "session_bound_elsewhere" "$(cat "$W/err")"
SHIM_REFUSE_KEY=test_change_ledger.jsonl run init "$S"
eq "init with the ledger read refused: exit 66 rather than reading as an absent key" 66 "$RC"
eq "init with the ledger read refused: the ledger is untouched" "$LEDGER_REFU" "$(ledger "$S")"
SHIM_REFUSE_KEY=test_change_ledger.jsonl SHIM_REFUSE_RC=1 run init "$S" --entry
eq "init --entry with the ledger read refused at exit 1 with the refusal: exit 66 rather than reading as an absent key" 66 "$RC"
SHIM_REFUSE_KEY=red_first.json run status "$S"
eq "status with the red-first record read refused: exit 66 rather than reading as an absent key" 66 "$RC"
has "status with the red-first record read refused: names the failed read" "could not read red_first.json" "$(cat "$W/err")"
run status "$S"
eq "status with nothing refused: counted as before" 0 "$RC"

# --- a moved work tree ---------------------------------------------------------------------
# The run's checkout moves: its work tree is cloned somewhere else and the old
# one removed, as a handover to a new checkout does. The fixture repository
# gets an origin named acme/greet so the header records a repository.
echo "--- a moved work tree"
run_in() {
    local d="$1"
    shift
    OUT=$(cd "$d" && PATH="$BIN:$PATH" bash "$SCRIPT" "$@" 2>"$W/err")
    RC=$?
}
# exit_is <label> <want>: like eq on RC, with the command's stderr on a failure.
exit_is() {
    if [ "$RC" = "$2" ]; then ok "$1"; else bad "$1" "want exit $2, got $RC: $OUT $(cat "$W/err")"; fi
}
ORIGIN="$W/remote/acme/greet.git"
mkdir -p "$W/remote/acme"
git clone -q --bare "$R" "$ORIGIN"
MA="$W/moved-a"
git clone -q "$ORIGIN" "$MA"
git -C "$MA" checkout -q -b b-mv
S=mv
rm -rf "${STORE:?}/$S"
mkdir -p "$STORE/$S"
git -C "$MA" rev-parse HEAD > "$STORE/$S/impl_base"
cp "$RULES" "$STORE/$S/review_level_rules.tsv"
run_in "$MA" init "$S"
exit_is "moved: init in the first work tree" 0
eq "moved: the header records the repository" acme/greet "$(ledger "$S" | head -n 1 | jq -r .repo)"
sed -i.bak 's/Hello, World!/Hello, World/' "$MA/tests/greet_test.sh"
rm -f "$MA/tests/greet_test.sh.bak"
git -C "$MA" commit -q -am "test: drop the exclamation mark"
run_in "$MA" status "$S"
exit_is "moved: before the move status holds the edit" 1
STATUS_BEFORE=$OUT
MA_TOP=$(git -C "$MA" rev-parse --show-toplevel)
MB="$W/moved-b"
git clone -q "$MA" "$MB"
git -C "$MB" remote set-url origin "$ORIGIN"
MB_TOP=$(git -C "$MB" rev-parse --show-toplevel)
MC="$W/moved-c"
git clone -q "$MA" "$MC"
git -C "$MC" remote set-url origin "$W/remote/acme/other.git"
MD="$W/moved-d"
git clone -q "$ORIGIN" "$MD"
git -C "$MD" checkout -q --orphan lone
git -C "$MD" commit -q -m "an unrelated history"
rm -rf "$MA"

run_in "$MC" status "$S"
exit_is "moved: from a work tree of another repository status exits 2" 2
has "moved: another repository keeps the gone work tree's message" "the run's work tree [$MA_TOP] is gone" "$(cat "$W/err")"
run_in "$MD" status "$S"
exit_is "moved: from a work tree whose HEAD lacks impl_base status exits 2" 2
has "moved: no impl_base keeps the gone work tree's message" "the run's work tree [$MA_TOP] is gone" "$(cat "$W/err")"
eq "moved: neither wrote a line" 1 "$(ledger "$S" | wc -l | tr -d ' ')"
run_in "$MB" record "$S"
exit_is "moved: record before the move is recorded exits 0" 0
has "moved: record doesn't re-root from the directory it runs in" "state: undecided" "$OUT"
run_in "$MB" covered "$S" tests/greet_test.sh
exit_is "moved: covered reads the moved tree and holds the edit" 1
has "moved: covered names the due edit" "held: tests/greet_test.sh due: no panel has judged it" "$OUT"
eq "moved: record and covered wrote nothing" 1 "$(ledger "$S" | wc -l | tr -d ' ')"

run_in "$MB" status "$S"
exit_is "moved: from a clone of the same repository status gates as before" 1
eq "moved: the same output as at the old path" "$STATUS_BEFORE" "$OUT"
has "moved: stderr names the move" "[$MA_TOP] is gone; following it to [$MB_TOP]" "$(cat "$W/err")"
eq "moved: one relocate line from the old tree to the new one" "relocate|$MA_TOP|$MB_TOP" \
    "$(ledger "$S" | sed -n 2p | jq -r '"\(.event)|\(.from)|\(.to)"')"
has "moved: the relocate line has a time" '"ts":"20' "$(ledger "$S" | sed -n 2p)"
run_in "$MB" status "$S"
exit_is "moved: a second status gates the same" 1
eq "moved: a second status writes no line" 2 "$(ledger "$S" | wc -l | tr -d ' ')"
hasnt "moved: a second status names no move" "following it" "$(cat "$W/err")"
run_in "$R" status "$S"
exit_is "moved: from an unrelated directory status reads the relocated tree" 1
judge "$S" "$MB" tests/greet_test.sh
run_in "$MB" status "$S"
exit_is "moved: after a panel's judgment in the relocated tree status counts" 0
LINES_NOW=$(ledger "$S" | wc -l | tr -d ' ')
run_in "$R" record "$S"
exit_is "moved: record from anywhere exits 0" 0
has "moved: record shows the relocation" "relocate: the work tree [$MA_TOP] moved to [$MB_TOP]" "$OUT"
has "moved: record reads the relocated tree" "state: counted" "$OUT"
eq "moved: record wrote nothing" "$LINES_NOW" "$(ledger "$S" | wc -l | tr -d ' ')"

# --- a rebound session ---------------------------------------------------------------------
# The run's session is rebound to a new checkout while the old one stays on
# disk. Checkout A holds an edited test and is where init ran; checkout B is a
# clone of it, a commit further on the same test, and is the directory koto
# lists for the session. Every call that reads the work tree follows B.
echo "--- a rebound session"
RA="$W/rebound-a"
git clone -q "$ORIGIN" "$RA"
git -C "$RA" checkout -q -b b-rb
# rebound_session <session>: impl_base and the rules copy, then init in A.
rebound_session() {
    rm -rf "${STORE:?}/$1"
    mkdir -p "$STORE/$1"
    git -C "$RA" rev-parse HEAD > "$STORE/$1/impl_base"
    cp "$RULES" "$STORE/$1/review_level_rules.tsv"
    run_in "$RA" init "$1"
    exit_is "rebound: init $1 in the first work tree" 0
}
rebound_session rb
rebound_session rbx
rebound_session rbf
sed -i.bak 's/Hello, World!/Hello, World/' "$RA/tests/greet_test.sh"
rm -f "$RA/tests/greet_test.sh.bak"
git -C "$RA" commit -q -am "test: drop the exclamation mark"
RA_TOP=$(git -C "$RA" rev-parse --show-toplevel)
RB="$W/rebound-b"
git clone -q "$RA" "$RB"
git -C "$RB" remote set-url origin "$ORIGIN"
sed -i.bak 's/Hello, World/Hello there, World/' "$RB/tests/greet_test.sh"
rm -f "$RB/tests/greet_test.sh.bak"
git -C "$RB" commit -q -am "test: greet by a longer phrase"
RB_TOP=$(git -C "$RB" rev-parse --show-toplevel)
RB_HEAD=$(git -C "$RB" rev-parse HEAD)
RB_DIGEST=$(git -C "$RB" rev-parse HEAD:tests/greet_test.sh)
RX="$W/rebound-x"
git clone -q "$RA" "$RX"
git -C "$RX" remote set-url origin "$W/remote/acme/other.git"
RX_TOP=$(git -C "$RX" rev-parse --show-toplevel)
S=rb
printf '%s\n' "$RB_TOP" > "$STORE/$S/execution_dir"
[ -d "$RA_TOP" ] || bad "rebound: the old work tree is still on disk" "[$RA_TOP] is gone"

run_in "$RB" status "$S"
exit_is "rebound: status from the bound tree holds the edit" 1
eq "rebound: status follows the bound tree with one relocate line from the old tree, whether or not the old tree still exists" \
    "relocate|$RA_TOP|$RB_TOP|$RB_HEAD" \
    "$(ledger "$S" | jq -r 'select(.event == "relocate") | "\(.event)|\(.from)|\(.to)|\(.head)"')"
run_in "$RB" classify "$S"
has "rebound: the held digest is the bound tree's" "edited	tests/greet_test.sh	$RB_DIGEST" "$OUT"
judge "$S" "$RA" tests/greet_test.sh
run_in "$RB" status "$S"
exit_is "rebound: a judgment at the old tree's content leaves it held" 1
has "rebound: held as due at the bound tree's content" "held: tests/greet_test.sh due for scrutiny" "$OUT"
judge "$S" "$RB" tests/greet_test.sh
run_in "$RB" status "$S"
exit_is "rebound: after a judgment at the bound tree's content status counts" 0
run_in "$R" status "$S"
exit_is "rebound: from an unrelated directory status reads the bound tree and counts" 0
eq "rebound: still one relocate line" 1 "$(ledger "$S" | jq -r 'select(.event == "relocate") | .to' | wc -l | tr -d ' ')"
run_in "$R" record "$S"
exit_is "rebound: record exits 0" 0
has "rebound: record prints the relocate head" "moved to [$RB_TOP] at $RB_HEAD" "$OUT"

S=rbx
printf '%s\n' "$RX_TOP" > "$STORE/$S/execution_dir"
run_in "$RX" status "$S"
exit_is "rebound: a bound tree of another repository, the old tree present: status exits 2" 2
has "rebound: another repository names the old tree" "$RA_TOP" "$(cat "$W/err")"
has "rebound: another repository names the bound tree" "$RX_TOP" "$(cat "$W/err")"
eq "rebound: another repository writes no line" 1 "$(ledger "$S" | wc -l | tr -d ' ')"

S=rbf
printf '%s\n' "$RB_TOP" > "$STORE/$S/execution_dir"
SHIM_LIST_FAIL=1 run_in "$RB" status "$S"
exit_is "rebound: a failed session listing: status exits 2" 2
eq "rebound: a failed session listing writes no line" 1 "$(ledger "$S" | wc -l | tr -d ' ')"

# --- nothing reaches a pull request --------------------------------------------------------
echo "--- nothing reaches a pull request"
eq "no subcommand called gh" "" "$(cat "$GH_LOG")"
eq "test-change.sh has no gh pr edit or gh pr comment" 0 "$(grep -cE 'gh pr (edit|comment)' "$SCRIPT")"
run render rec
eq "there is no render subcommand" 64 "$RC"

# --- reason length -------------------------------------------------------------------
# A note's reason is the record of why a test changed. One over the cap is
# refused before anything is written, never clipped.
echo "--- reason length"
S=rlen
start "$S"
LONG=$(head -c 909 /dev/zero | tr '\0' r)
run note "$S" --file tests/greet_test.sh --reason "$LONG"
eq "Over the cap, refuse with a usage error: note exits 64" 64 "$RC"
has "the note refusal names the limit" "300-byte limit" "$(cat "$W/err")"
has "the note refusal names the reason's length" "909 bytes" "$(cat "$W/err")"
eq "an over-cap note records nothing" 0 "$(ledger "$S" | jq -s '[.[] | select(.event == "note")] | length')"
# The cap counts bytes, as the stored copy did: 150 two-byte characters fit,
# 151 don't, and neither is cut through a character.
AT_CAP=$(head -c 300 /dev/zero | tr '\0' r)
run note "$S" --file tests/greet_test.sh --reason "$AT_CAP"
eq "a reason at the cap is recorded" 0 "$RC"
eq "a reason at the cap is stored whole" "$AT_CAP" "$(ledger "$S" | jq -r 'select(.event == "note") | .reason' | tail -n 1)"
WIDE=$(printf 'é%.0s' $(seq 1 150))
run note "$S" --file tests/greet_test.sh --reason "$WIDE"
eq "150 two-byte characters (300 bytes) are recorded" 0 "$RC"
eq "the multi-byte reason is stored whole" "$WIDE" "$(ledger "$S" | jq -r 'select(.event == "note") | .reason' | tail -n 1)"
run note "$S" --file tests/greet_test.sh --reason "${WIDE}é"
eq "151 two-byte characters (302 bytes) are refused" 64 "$RC"
has "the multi-byte refusal counts bytes" "302 bytes" "$(cat "$W/err")"
eq "only the two reasons that fit were recorded" 2 "$(ledger "$S" | jq -s '[.[] | select(.event == "note")] | length')"
run note "$S" --file tests/greet_test.sh
has "the usage text names the limit" "note's --reason is at most 300 bytes" "$(cat "$W/err")"

# --- a read-back that can't run (#2034) ------------------------------------------------
# A ledger write is an add, then a get of what was added, then a cmp. A get that
# fails after an add that landed is "written, not confirmed", not "not written":
# the write is never repeated (the ledger is append-only), the get alone is
# retried, and nothing exits 0 without a get that ran and matched.
# FLAKY_ADD: land (the add writes, then exits 1, as a failed cloud push does),
# refuse (the add writes nothing and exits 1) or garble (the add writes
# something else). FLAKY_GET_FAILS: how many ledger gets fail once an add ran.
echo "--- a read-back that can't run"
FLAKY="$W/flaky"
mkdir -p "$FLAKY/bin"
cat > "$FLAKY/bin/koto" <<EOF
#!/usr/bin/env bash
if [ "\${1-}" = context ] && [ "\${4-}" = test_change_ledger.jsonl ]; then
    case "\$2" in
        add)
            echo add >> "$FLAKY/adds"
            : > "$FLAKY/added"
            case "\${FLAKY_ADD-}" in
                refuse) cat > /dev/null; echo "flaky: add failed" >&2; exit 1 ;;
                land) "$BIN/koto" "\$@"; echo "flaky: cloud push failed" >&2; exit 1 ;;
                garble) printf 'garbled\n' | "$BIN/koto" "\$@"; exit \$? ;;
                stale) cat > /dev/null; exit 0 ;;
            esac ;;
        get)
            if [ -e "$FLAKY/added" ]; then
                n=\$(cat "$FLAKY/gets" 2>/dev/null || echo 0)
                echo \$((n + 1)) > "$FLAKY/gets"
                if [ "\$n" -lt "\${FLAKY_GET_FAILS:-0}" ]; then
                    echo "flaky: listing failed: Got HTTP 500" >&2
                    exit 1
                fi
            fi ;;
    esac
fi
exec "$BIN/koto" "\$@"
EOF
chmod +x "$FLAKY/bin/koto"
# flaky <add> <get-fails> <subcommand> <arg>...: run under the flaky koto.
flaky() {
    rm -f "$FLAKY/adds" "$FLAKY/added" "$FLAKY/gets"
    fa=$1 fg=$2
    shift 2
    OUT=$(cd "$R" && PATH="$FLAKY/bin:$BIN:$PATH" FLAKY_ADD="$fa" FLAKY_GET_FAILS="$fg" \
        TEST_CHANGE_READBACK_DELAY=0 bash "$SCRIPT" "$@" 2>"$W/err")
    RC=$?
}
adds() { wc -l < "$FLAKY/adds" 2>/dev/null | tr -d ' '; }
notes() { ledger "$1" | jq -s --arg r "$2" '[.[] | select(.event == "note" and .reason == $r)] | length'; }

S=rback
start "$S"
flaky "" 1 note "$S" --file tests/greet_test.sh --reason "get fails once"
eq "a read-back that fails once and then runs records the note: exit 0" 0 "$RC"
eq "the note is in the ledger once" 1 "$(notes "$S" "get fails once")"
eq "the write ran once" 1 "$(adds)"

flaky "" 99 note "$S" --file tests/greet_test.sh --reason "get never runs"
eq "a landed write whose read-back never runs is not reported as not written: exit 67" 67 "$RC"
has "a landed write whose read-back never runs says written, not confirmed" "written, not confirmed" "$(cat "$W/err")"
hasnt "a landed write whose read-back never runs doesn't say could not write" "could not write" "$(cat "$W/err")"
has "the message says not to repeat the write" "do not run it again" "$(cat "$W/err")"
eq "the write was not repeated" 1 "$(adds)"
eq "the landed note is in the ledger once" 1 "$(notes "$S" "get never runs")"

flaky refuse 0 note "$S" --file tests/greet_test.sh --reason "add refused"
eq "a write that didn't land and read back unchanged exits 66" 66 "$RC"
has "a write that didn't land says could not write" "could not write" "$(cat "$W/err")"
eq "the refused note is not in the ledger" 0 "$(notes "$S" "add refused")"

flaky land 0 note "$S" --file tests/greet_test.sh --reason "add failed but landed"
eq "an add that failed after landing, read back as written, records the note: exit 0" 0 "$RC"
has "it warns that the add reported a failure" "reported a failure" "$(cat "$W/err")"
eq "that note is in the ledger once" 1 "$(notes "$S" "add failed but landed")"

flaky refuse 99 note "$S" --file tests/greet_test.sh --reason "add failed, get never runs"
eq "a failed add whose read-back never runs is unknown, not not written: exit 67" 67 "$RC"
has "it says the write may have landed" "may have been written" "$(cat "$W/err")"

# stale: the add exits 0 but every read-back still serves the prior ledger, as
# a copy older than the write would. That's not confirmed, not "not written".
flaky stale 0 note "$S" --file tests/greet_test.sh --reason "stale read"
eq "an add that exited 0 but reads back as the prior ledger is not reported as not written: exit 67" 67 "$RC"
has "it says the write is not confirmed" "not confirmed" "$(cat "$W/err")"
hasnt "it doesn't say could not write" "could not write" "$(cat "$W/err")"
eq "the write was not repeated after the stale read" 1 "$(adds)"

flaky garble 0 note "$S" --file tests/greet_test.sh --reason "garbled"
eq "a read-back that runs and differs exits 66" 66 "$RC"
has "it says the ledger didn't read back as written" "didn't read back as written" "$(cat "$W/err")"

# --- unusual names and changes, through status ---------------------------------------------
# A renamed, a deleted and a binary test, and one whose name holds a space,
# quotes, glob characters and a letter outside ASCII: status holds each under
# its own name, and a judgment of each counts it.
echo "--- unusual names and changes, through status"
S=odd
ODD="tests/it's \"odd\" [a*]é_test.sh"
git checkout -q main
git checkout -q -B b-odd
printf 'one\ntwo\nthree\nfour\n' > "$ODD"
printf 'one\ntwo\nthree\nfour\nfive\n' > "tests/old name_test.sh"
printf 'gone\n' > "tests/gone name_test.sh"
printf 'b\000one' > "tests/bin name_test.sh"
git add -A && git commit -q -m "test: unusual names"
rm -rf "${STORE:?}/$S"
mkdir -p "$STORE/$S"
git rev-parse HEAD > "$STORE/$S/impl_base"
cp "$RULES" "$STORE/$S/review_level_rules.tsv"
run init "$S"
eq "unusual names: init" 0 "$RC"
printf 'one\ntwo\nthree\nFOUR\n' > "$ODD"
git mv "tests/old name_test.sh" "tests/new name_test.sh"
printf 'one\ntwo\nthree\nfour\nFIVE\n' > "tests/new name_test.sh"
git rm -q "tests/gone name_test.sh"
printf 'b\000two' > "tests/bin name_test.sh"
git add -A && git commit -q -m "test: change each"
run status "$S"
eq "unusual names: status holds them" 1 "$RC"
for t in "$ODD" "tests/new name_test.sh" "tests/gone name_test.sh" "tests/bin name_test.sh"; do
    has "unusual names: [$t] is held under its own name" "held: $t due: no panel has judged it" "$OUT"
done
eq "unusual names: nothing else is held" 4 "$(printf '%s\n' "$OUT" | grep -c '^held: ')"
judge "$S" "$R" "$ODD"
judge "$S" "$R" "tests/new name_test.sh"
judge "$S" "$R" "tests/gone name_test.sh" deleted
run status "$S"
eq "unusual names: with one left unjudged status holds" 1 "$RC"
eq "unusual names: one is held" 1 "$(printf '%s\n' "$OUT" | grep '^held: ' | grep -vc "^held: can't be judged in place: ")"
has "unusual names: it is the unjudged one" "held: tests/bin name_test.sh due for scrutiny" "$OUT"
judge "$S" "$R" "tests/bin name_test.sh"
run status "$S"
eq "unusual names: every one judged, status counts" 0 "$RC"

# --- the programs status starts ----------------------------------------------------------
echo "--- the programs status starts don't grow with the tests edited"
# One stand-in per program the scripts could run, each logging its name and
# running the real one. The count is of programs, never of seconds, so a busy
# host can't change it. A stand-in uses the shell's own echo and the real
# program's full path, never a bare name, which could be a stand-in again. The
# koto one drops the stand-ins from PATH: what the suite's own koto runs (some
# programs per session it lists) isn't status's doing.
COUNT_BIN="$W/countbin"
mkdir -p "$COUNT_BIN"
export PROGRAMS_LOG="$W/programs" PLAIN_PATH="$PATH"
for prog in awk basename bash cat chmod cksum cmp comm cp cut date diff dirname env expr find git grep \
    head hostname id join jq koto ln ls mkdir mktemp mv nl od paste printf ps readlink rm rmdir sed seq \
    sh sha256sum shasum sleep sort stat tail tee test touch tr uname uniq wc xargs; do
    real=$(PATH="$BIN:$PATH" type -P "$prog") || continue
    plain=""
    [ "$prog" != koto ] || plain='PATH="$PLAIN_PATH" '
    printf '#!/bin/sh\necho %s >> "$PROGRAMS_LOG"\n%sexec "%s" "$@"\n' "$prog" "$plain" "$real" > "$COUNT_BIN/$prog"
    chmod +x "$COUNT_BIN/$prog"
done
# counted_run <args>: run test-change.sh with every program it starts logged;
# STARTED is how many there were.
STARTED=0
counted_run() {
    : > "$PROGRAMS_LOG"
    OUT=$(cd "$R" && PATH="$COUNT_BIN:$BIN:$PATH" bash "$SCRIPT" "$@" 2>"$W/err")
    RC=$?
    STARTED=$(wc -l < "$PROGRAMS_LOG" | tr -d ' ')
}
# many <session> <n>: a unit that edits <n> tests in a first commit, all of
# them also in its red's record at another blob, with three panels that each
# judged every test at that commit.
many() {
    local s="$1" n="$2" i
    git checkout -q main
    git checkout -q -B "b-$s"
    mkdir -p tests/many
    i=0
    while [ "$i" -lt "$n" ]; do
        i=$((i + 1))
        printf 'case %s\nsecond\n' "$i" > "tests/many/t${i}_test.sh"
    done
    git add -A && git commit -q -m "test: $n tests"
    rm -rf "${STORE:?}/$s"
    mkdir -p "$STORE/$s"
    git rev-parse HEAD > "$STORE/$s/impl_base"
    cp "$RULES" "$STORE/$s/review_level_rules.tsv"
    run init "$s"
    [ "$RC" = 0 ] || bad "$s: init" "exit $RC: $OUT $(cat "$W/err")"
    edit_many "$n" once
    git ls-tree -r HEAD tests/many | tr '\t' ' ' | jq -R 'split(" ") | {item: .[3], content: .[2]}' \
        | jq -s --arg h "$(git rev-parse HEAD)" '
            . as $t
            | reduce ("scrutiny", "review", "qa") as $p ({};
                .seats["\($p)/seat"] = {verdict: "pass", run: "run-\($p)"}
                | .history = ((.history // []) + [{panel: $p, decisions: [{seat: "seat", run: "run-\($p)", decision: "full"}]}])
                | .runs["run-\($p)"] = {recorded: true, panel: $p}
                | .judgments[$p] = [$t[] | . + {judgment: "corrects", by: "seat", run: "run-\($p)", judged_at: $h}])' \
        > "$STORE/$s/verdict_ledger.json"
    git ls-tree -r HEAD tests/many | tr '\t' ' ' \
        | jq -R 'split(" ") | {path: .[3], blob: "0000000000000000000000000000000000000000"}' \
        | jq -s '{red: {tests: ., harness: []}}' > "$STORE/$s/red_first.json"
}
# edit_many <n> <word>: every test's second line replaced, committed.
edit_many() {
    local i=0
    while [ "$i" -lt "$1" ]; do
        i=$((i + 1))
        printf 'case %s\n%s\n' "$i" "$2" > "tests/many/t${i}_test.sh"
    done
    git commit -q -am "test: edit $1 tests $2"
}
for n in 20 228; do
    many "many$n" "$n"
    counted_run status "many$n"
    eq "$n edited tests, three panels judged each: status exits 0" 0 "$RC"
    eval "JUDGED_$n=$STARTED"
    edit_many "$n" twice
    counted_run status "many$n"
    eq "$n tests edited again: status exits 1" 1 "$RC"
    eq "$n tests edited again: each is held for the three panels" "$((n * 3))" "$(printf '%s\n' "$OUT" | grep -c '^held: tests/many/.* due for ')"
    eval "DUE_$n=$STARTED"
done
[ "$JUDGED_20" -gt 0 ] && ok "the programs were counted ($JUDGED_20 with every test judged, $DUE_20 with every test due)" \
    || bad "the programs were counted" "none logged"
eq "every test judged: 228 edited tests start as many programs as 20" "$JUDGED_20" "$JUDGED_228"
eq "every test due: 228 edited tests start as many programs as 20" "$DUE_20" "$DUE_228"
# The same after a merge that drops what main changed in one of the tests: only that
# one is compared, however many were judged.
MAIN_WAS=$(git rev-parse main)
for n in 20 228; do
    many "merged$n" "$n"
    git checkout -q -B main "$(cat "$STORE/merged$n/impl_base")"
    printf 'case 1\nsecond\na line of main\n' > tests/many/t1_test.sh
    git commit -q -am "test: main changes one"
    git checkout -q "b-merged$n"
    git merge -q -s ours --no-edit main
    counted_run status "merged$n"
    eq "$n judged tests, one of main's changes dropped: that test alone is held" \
        "$(printf 'held: tests/many/t1_test.sh due for %s\n' qa review scrutiny)" "$(printf '%s\n' "$OUT" | grep '^held: tests/many/')"
    eval "MERGED_$n=$STARTED"
    git branch -q -f main "$MAIN_WAS"
done
eq "after a merge: 228 judged tests start as many programs as 20" "$MERGED_20" "$MERGED_228"

# --- a git call that fails ---------------------------------------------------------------
echo "--- a git call that fails never counts, drops or relabels a test"
# A git stand-in that fails its GIT_FAIL_AT-th call, for each call in turn.
# Whichever call it is, the answer is the full one, one that holds at least as
# much, or no answer (exit 2 or 66). The line saying why one judgment in place
# isn't open names the first reason met, so a failure may change its words.
# The stand-in counts the log's lines with the shell's own read, so it starts
# nothing but the real git.
FAIL_BIN="$W/failbin"
mkdir -p "$FAIL_BIN"
export GIT_CALLS="$W/gitcalls"
REAL_GIT=$(type -P git)
cat > "$FAIL_BIN/git" <<SHIM
#!/bin/sh
echo "\$*" >> "\$GIT_CALLS"
n=0
while read -r _; do n=\$((n + 1)); done < "\$GIT_CALLS"
[ "\$n" != "\$GIT_FAIL_AT" ] || exit 128
exec "$REAL_GIT" "\$@"
SHIM
chmod +x "$FAIL_BIN/git"
# failing_run <k> <args>: run test-change.sh with its k-th git call failing.
failing_run() {
    local k="$1"
    shift
    : > "$GIT_CALLS"
    OUT=$(cd "$R" && GIT_FAIL_AT="$k" PATH="$FAIL_BIN:$BIN:$PATH" bash "$SCRIPT" "$@" 2>"$W/err")
    RC=$?
}
# every_git_call <name> <args>: the sweep, against the answer with no failure.
every_git_call() {
    local name="$1" k=0 total good good_rc line wrong="" undecided=0
    shift
    failing_run 0 "$@"
    good=$OUT good_rc=$RC
    total=$(wc -l < "$GIT_CALLS" | tr -d ' ')
    while [ "$k" -lt "$total" ]; do
        k=$((k + 1))
        failing_run "$k" "$@"
        case "$RC" in
            2|66) undecided=$((undecided + 1)); continue ;;
            "$good_rc") ;;
            *) wrong="$wrong; call $k ($(sed -n "${k}p" "$GIT_CALLS")) exits $RC"; continue ;;
        esac
        while IFS= read -r line; do
            grep -qxF -- "$line" <<< "$OUT" \
                || wrong="$wrong; call $k ($(sed -n "${k}p" "$GIT_CALLS")) lost [$line]"
        done <<< "$(printf '%s\n' "$good" | grep -v -e '^::koto-finding::' -e "^held: can't be judged in place: ")"
    done
    [ "$total" -gt 0 ] && [ "$undecided" -gt 0 ] || wrong="$wrong; $total calls, $undecided undecided"
    [ -z "$wrong" ] && ok "$name: none of its $total git calls, failing, changes the answer" \
        || bad "$name: a failing git call" "${wrong#; }"
}
S=gitfail
start "$S"
git checkout -q -B gitfail-side
git commit -q --allow-empty -m "chore: a commit off the branch"
SIDE=$(git rev-parse HEAD)
git checkout -q "b-$S"
sed -i.bak 's/Hello, World!/Hello, World/' tests/greet_test.sh && rm -f tests/greet_test.sh.bak
git rm -q tests/other_test.sh
printf '#!/bin/sh\n[ 1 -eq 1 ]\n' > tests/new_test.sh
git add -A && git commit -q -m "test: edit, delete and add"
every_git_call "classify" classify "$S"
judge "$S" "$R" tests/greet_test.sh
judge "$S" "$R" tests/other_test.sh deleted
every_git_call "status, every test judged" status "$S"
jq --arg s "$SIDE" '.judgments.scrutiny[0].judged_at = $s | .judgments.scrutiny[1].judged_at = "0123456789012345678901234567890123456789"' \
    "$STORE/$S/verdict_ledger.json" > "$W/side.ledger" && mv "$W/side.ledger" "$STORE/$S/verdict_ledger.json"
run status "$S"
eq "judged at a commit off HEAD's history, and at one that doesn't exist: status exits 1" 1 "$RC"
has "a judgment off HEAD's history leaves the test due" "held: tests/greet_test.sh due for scrutiny" "$OUT"
has "a judgment at a commit that doesn't exist leaves the test due" "held: tests/other_test.sh due for scrutiny" "$OUT"
every_git_call "status, two tests due" status "$S"

echo
echo "test-change: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
