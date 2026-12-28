#!/usr/bin/env bash
# panel-scope-findings_test.sh -- what a re-verifier says is kept
# Part of the work-on skill
#
# panel-scope.sh --record used to refuse a whole round when the re-verifier
# returned a finding and the scope had planned no fix-diff review, or judged a
# test or an observation pair its decision hadn't listed as due (shirabe#2400).
# The defect it had seen was then lost, or reworded until the round fit. This
# suite pins that a re-verifier's findings and judgments are recorded in any
# round, and that a round which is still refused says so and names what to do.
#
# Script cases only: panel-scope.sh against git fixtures, writing through a
# koto stand-in on PATH that stores each key as a file. They need git and jq
# and no engine. panel-scope_test.sh covers the rest of the script.
#
# Usage: panel-scope-findings_test.sh
#
# Exit codes:
#   0 -- all cases pass
#   1 -- one or more cases failed

set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
SCRIPT="$SCRIPT_DIR/panel-scope.sh"

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL: $*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

command -v git >/dev/null 2>&1 || suite_skip "git not on PATH -- no case ran"
command -v jq  >/dev/null 2>&1 || suite_skip "jq not on PATH -- no case ran"
[ -x "$SCRIPT" ] || { echo "FAIL: $SCRIPT is missing or not executable" >&2; exit 1; }

WORKDIR=$(mktemp -d) || exit 1
cleanup() { [ -n "${WORKDIR:-}" ] && rm -rf "$WORKDIR"; return 0; }
ktg_on_exit cleanup

# shellcheck source=../../../scripts/lib/panel-round-testlib.sh
. "$SCRIPT_DIR/../../../scripts/lib/panel-round-testlib.sh"

export HOME="$WORKDIR/home"
mkdir -p "$HOME"
export GIT_CONFIG_NOSYSTEM=1
git config --global user.email t@example.com
git config --global user.name t
git config --global init.defaultBranch main

# --- the koto stand-in ---------------------------------------------------------
#
# `koto context add|get|exists|remove <session> <key>` against
# $SHIM_STORE/<session>/<key>. `get` and `exists` exit 1 for an absent key, as
# koto does.

SHIM_BIN="$WORKDIR/shim-bin"
export SHIM_STORE="$WORKDIR/shim-store"
mkdir -p "$SHIM_BIN" "$SHIM_STORE"
cat > "$SHIM_BIN/koto" <<'SHIM'
#!/usr/bin/env bash
if [ "$1" = session ] && [ "$2" = dir ]; then echo "$SHIM_STORE/$3/sessiondir"; exit 0; fi
if [ "$1" = overrides ] && [ "$2" = list ]; then echo '{}'; exit 0; fi
[ "$1" = context ] || { echo "koto shim: unsupported: $*" >&2; exit 2; }
f="$SHIM_STORE/$3/$4"
case "$2" in
    add)    mkdir -p "$SHIM_STORE/$3"; cat > "$f" ;;
    get)    [ -f "$f" ] || { echo "koto shim: no key $4" >&2; exit 1; }; cat "$f" ;;
    exists) [ -f "$f" ] ;;
    remove) rm -f "$f" ;;
    *) echo "koto shim: unsupported: $*" >&2; exit 2 ;;
esac
SHIM
chmod +x "$SHIM_BIN/koto"

# --- fixtures -----------------------------------------------------------------
#
# fixture <name> [tests-only]: a repository whose impl_base holds src/a.sh
# (lines 1-40), tests/t_test.sh (1-10) and tests/u_test.sh (1-3), with one
# implementation commit on top. It drops line 2 of t_test.sh, which makes it
# an edited test, and, unless tests-only, appends to src/a.sh and u_test.sh:
# u_test.sh then has added lines and no edited ones. The session is the
# fixture's name.

REPO=""
SESSION=""
KEYS=""
LEDGER=""
fixture() {
    SESSION="$1"
    REPO="$WORKDIR/fx-$1"
    KEYS="$SHIM_STORE/$1"
    LEDGER="$KEYS/verdict_ledger.json"
    mkdir -p "$REPO" "$KEYS"
    (
        cd "$REPO" || exit 1
        git init -q -b main .
        mkdir -p src tests
        seq 1 40 > src/a.sh
        seq 1 10 > tests/t_test.sh
        seq 1 3 > tests/u_test.sh
        git add -A && git commit -q -m init
        git checkout -q -b "impl/$1"
        { echo 1; seq 3 10; } > tests/t_test.sh
        if [ "${2:-}" != tests-only ]; then
            seq 1 50 > src/a.sh
            seq 1 4 > tests/u_test.sh
        fi
        git commit -q -am "feat: impl"
    ) >/dev/null 2>&1
    head_of main > "$KEYS/impl_base"
    printf 'AC: the issue body\n' > "$KEYS/context.md"
}
head_of() { (cd "$REPO" && git rev-parse "${1:-HEAD}"); }

# edit <path> <line> <text>: replaces one line of a file and commits.
edit() {
    (cd "$REPO" && awk -v n="$2" -v t="$3" 'NR == n { print t; next } { print }' "$1" > "$1.new" \
        && mv "$1.new" "$1" && git commit -q -am "fix: $1:$2") >/dev/null 2>&1
}

RC=0
OUT=""
ERR=""
run() {
    OUT=$(cd "$REPO" && PATH="$SHIM_BIN:$PATH" "$SCRIPT" "$@" 2>"$WORKDIR/stderr")
    RC=$?
    ERR=$(cat "$WORKDIR/stderr")
}
# record <panel> <json>: --record, each entry naming the run its decision minted.
record() {
    printf '%s\n' "$2" > "$WORKDIR/round.json"
    PATH="$SHIM_BIN:$PATH" panel_round_runs "$SESSION" "$1" "$WORKDIR/round.json"
    run --record "$1" "$SESSION" "$WORKDIR/round.json"
}
plan() {
    run --plan "$1" "$SESSION"
    [ "$RC" -eq 0 ] || fail "setup: --plan $1 exit $RC: $ERR"
}
# seats_round <panel> <json>: a planned round of the panel's seats, recorded.
seats_round() {
    plan "$1"
    record "$1" "$2"
    [ "$RC" -eq 0 ] || fail "setup: --record $1 exit $RC: $ERR"
}

expect_recorded() { # <label>: the last record was accepted, or what it said
    if [ "$RC" -eq 0 ]; then pass "$1: the round is recorded"; else fail "$1: --record exit $RC, expected 0: $ERR"; fi
}
expect_verdict() { # <label> <expected exit> [<text the output holds>]
    run --verdict scrutiny "$SESSION"
    if [ "$RC" -ne "$2" ]; then
        fail "$1: --verdict exit $RC, expected $2, printed [$OUT] ($ERR)"
    elif [ -n "${3:-}" ] && ! grep -qF -- "$3" <<<"$OUT"; then
        fail "$1: --verdict exit $RC, but [$3] is not in [$OUT]"
    else
        pass "$1: --verdict exits $2${3:+ and prints the finding}"
    fi
}
expect_due() { # <label> <expected exit> <expected output>
    run --due-items "$SESSION"
    if [ "$RC" -eq "$2" ] && [ "$OUT" = "$3" ]; then
        pass "$1: --due-items exits $2, printing [$3]"
    else
        fail "$1: --due-items exit $RC [$OUT], expected $2 [$3] ($ERR)"
    fi
}
expect_eq() { # <label> <got> <expected>
    if [ "$2" = "$3" ]; then pass "$1"; else fail "$1: got [$2], expected [$3]"; fi
}
# expect_shape <label> <fix_review> <findings> <due items>: the round planned
# one run, the re-verifier's, with these.
expect_shape() {
    local got
    got=$(jq -r '[.decisions[] | select(.decision != "keep")
        | "\(.seat) \(.fix_review) \(.findings | length) \([.due_items[]?.item] | join(","))"] | join(";")' "$KEYS/scrutiny_scope.json")
    expect_eq "$1: the plan is one re-verifier (fix review $2, $3 finding(s), due [$4])" "$got" "reverifier $2 $3 $4"
}

# finding <summary> <jq filter>: the filter on the ledger's finding with it.
finding() { jq -r --arg s "$1" "[.findings[] | select(.summary == \$s)][0] | $2" "$LEDGER"; }
WHO='"\(.panel)|\(.severity)|\(.round)|\(.run)|\(.raiser.kind)/\(.raiser.name)|\(.location.path)|\(.rule_id)"'
# last_run <filter>: the filter on the run entry of the panel's last re-verifier.
last_run() { jq -c ".runs[.reverified.scrutiny.run // \"none\"] | $1" "$LEDGER"; }

T_OK='{"path":"tests/t_test.sh","judgment":"corrects"}'
seats3() { # <fields every seat has> [<fields only completeness has>]
    printf '[{"seat":"completeness",%s%s},{"seat":"justification",%s},{"seat":"intent",%s}]' "$1" "${2:+,$2}" "$1" "$1"
}
SCRUTINY_OK=$(seats3 "\"test_edits\":[$T_OK]")
REVIEW_OK="[{\"seat\":\"architect\",\"test_edits\":[$T_OK]},{\"seat\":\"maintainer\",\"test_edits\":[$T_OK]}]"
# reverifier <fields>: a round of the re-verifier alone. Fields that need a
# variable's value are built in FIELDS first: bash 3.2 splits a brace list
# written inside "$(...)" (scripts/check-bash32-quotes.sh).
reverifier() { printf '[{"seat":"reverifier"%s}]' "${1:+,$1}"; }

echo "--- 1: back to scrutiny at the same head, only to have an edited test judged"

fixture same-head
seats_round scrutiny "$(seats3 "\"test_edits\":[$T_OK]" '"findings":[{"severity":"advisory","summary":"a seat advisory","path":"src/a.sh","lines":"41-42"}]')"
edit tests/t_test.sh 3 three
seats_round review "$REVIEW_OK"
HEAD_BEFORE=$(head_of)
plan scrutiny
expect_shape "same head" false 0 tests/t_test.sh
FIELDS="\"test_edits\":[$T_OK],\"findings\":[{\"severity\":\"advisory\",\"summary\":\"a late advisory\",\"path\":\"src/a.sh\",\"lines\":\"44-45\"}]"
record scrutiny "$(reverifier "$FIELDS")"
expect_recorded "an advisory finding in a round that only judges a test"
expect_eq "the advisory names its round, run and raiser" "$(finding "a late advisory" "$WHO")" \
    "scrutiny|advisory|2|scrutiny-r2-reverifier|reviewer/fix-review|src/a.sh|null"
SHAPE='[keys, (.raiser | keys), (.location | keys), [.records[] | [.kind, keys, (.writer | keys)]]] | tojson'
expect_eq "it is in .findings in the shape a seat's advisory has" \
    "$(finding "a late advisory" "$SHAPE")" "$(finding "a seat advisory" "$SHAPE")"
expect_verdict "an advisory never blocks" 0
expect_eq "no new commit was needed" "$(head_of)" "$HEAD_BEFORE"
expect_due "the edited test was judged" 0 ""

echo "--- 2: a round that only answers due findings"

fixture answers
seats_round scrutiny "$(seats3 "\"test_edits\":[$T_OK]" '"findings":[{"severity":"blocking","summary":"defect one","path":"src/a.sh","lines":"41"},{"severity":"blocking","summary":"defect two","path":"src/a.sh","lines":"45"}]')"
ONE=$(finding "defect one" .id)
TWO=$(finding "defect two" .id)
run --mark-fixed scrutiny "$SESSION" "$ONE" "$TWO"
[ "$RC" -eq 0 ] || fail "setup: --mark-fixed exit $RC: $ERR"
plan scrutiny
expect_shape "answers only" false 2 ""
FIELDS="\"answers\":[{\"id\":\"$ONE\",\"record\":\"reverified\",\"reason\":\"line 41 is right now\"},{\"id\":\"$TWO\",\"record\":\"holds\"}],\"findings\":[{\"severity\":\"advisory\",\"summary\":\"seen while answering\",\"path\":\"src/a.sh\"}]"
record scrutiny "$(reverifier "$FIELDS")"
expect_recorded "an advisory finding beside answers"
expect_eq "the advisory names its round, run and raiser" "$(finding "seen while answering" "$WHO")" \
    "scrutiny|advisory|2|scrutiny-r2-reverifier|reviewer/fix-review|src/a.sh|null"
expect_eq "both answers are applied" "$(finding "defect one" '.records[-1].kind') $(finding "defect two" '.records[-1].kind')" "reverified holds"
run --open-ids scrutiny "$SESSION"
expect_eq "only the finding that holds is open" "$OUT" "$TWO"

echo "--- 3: a change that only touches tests"

fixture tests-only tests-only
seats_round scrutiny "$SCRUTINY_OK"
edit tests/t_test.sh 3 three
plan scrutiny
expect_shape "tests only" false 0 tests/t_test.sh
FIELDS="\"test_edits\":[$T_OK],\"findings\":[{\"severity\":\"blocking\",\"summary\":\"the test never runs its check\",\"path\":\"tests/t_test.sh\",\"lines\":\"3\"}]"
record scrutiny "$(reverifier "$FIELDS")"
expect_recorded "a blocking finding in a round with no fix-diff review"
expect_verdict "the blocking finding blocks" 1 "the test never runs its check"
BLOCK=$(finding "the test never runs its check" '.id // empty')
edit tests/t_test.sh 3 checked
plan scrutiny
expect_shape "after the fix" false 1 tests/t_test.sh
expect_eq "the plan lists the finding as due" \
    "$(jq -r '[.decisions[] | select(.seat == "reverifier") | .findings[].id] | join(" ")' "$KEYS/scrutiny_scope.json")" "${BLOCK:-the id of the recorded finding}"
FIELDS="\"test_edits\":[$T_OK],\"answers\":[{\"id\":\"$BLOCK\",\"record\":\"reverified\",\"reason\":\"line 3 runs the check\"}]"
record scrutiny "$(reverifier "$FIELDS")"
expect_recorded "the round that answers it"
expect_eq "reverified is the finding's last record" "$(finding "the test never runs its check" '.records[-1].kind')" reverified
expect_verdict "the answered finding is closed" 0

echo "--- 4: a round with no findings"

fixture no-findings
seats_round scrutiny "$SCRUTINY_OK"
edit tests/t_test.sh 3 three
seats_round review "$REVIEW_OK"
plan scrutiny
FIELDS="\"test_edits\":[$T_OK],\"findings\":[],\"answers\":[]"
record scrutiny "$(reverifier "$FIELDS")"
expect_recorded "a re-verifier with nothing to report"
expect_eq "the ledger holds no finding" "$(jq '.findings | length' "$LEDGER")" 0
expect_eq "the run's entry is what it was" "$(last_run '[.panel, .recorded, (keys | length)]')" '["scrutiny",true,3]'
expect_verdict "nothing to report" 0
expect_due "nothing to report" 0 ""

echo "--- 5: a judgment the decision didn't list as due"

WEAK_SUM="the edit to tests/t_test.sh weakens the test: drops the check on line 3"
fixture weakens
seats_round scrutiny "$SCRUTINY_OK"
edit src/a.sh 41 fixed
plan scrutiny
expect_shape "a not-due weakens" true 0 ""
record scrutiny "$(reverifier '"test_edits":[{"path":"tests/t_test.sh","judgment":"weakens","reason":"drops the check on line 3"}]')"
expect_recorded "weakens on a test three seats judged corrects"
expect_eq "it is a blocking finding with the test's path" "$(finding "$WEAK_SUM" "$WHO")" \
    "scrutiny|blocking|2|scrutiny-r2-reverifier|reviewer/fix-review|tests/t_test.sh|review/test-edit-weakens"
expect_verdict "a not-due weakens blocks" 1 "$WEAK_SUM"
expect_due "a not-due weakens" 1 "$(printf 'tests/t_test.sh\tweakens\tscrutiny')"
WEAK=$(finding "$WEAK_SUM" '.id // empty')
edit tests/t_test.sh 3 restored
plan scrutiny
expect_shape "after the test is put right" false 1 tests/t_test.sh
FIELDS="\"test_edits\":[$T_OK],\"answers\":[{\"id\":\"$WEAK\",\"record\":\"reverified\",\"reason\":\"the check is back\"}]"
record scrutiny "$(reverifier "$FIELDS")"
expect_recorded "the round that clears it"
expect_due "the test put right" 0 ""
expect_verdict "the test put right" 0

# A corrects changes nothing that is due: review still owes its own judgment
# of the test, before and after.
fixture corrects
seats_round scrutiny "$SCRUTINY_OK"
seats_round review "$REVIEW_OK"
edit tests/t_test.sh 3 three
plan scrutiny
FIELDS="\"test_edits\":[$T_OK]"
record scrutiny "$(reverifier "$FIELDS")"
[ "$RC" -eq 0 ] || fail "setup: the due test's judgment: exit $RC: $ERR"
edit src/a.sh 41 fixed
plan scrutiny
expect_shape "a not-due corrects" true 0 ""
JUDGMENTS=$(jq -cS .judgments "$LEDGER")
expect_due "before a not-due corrects" 1 "$(printf 'tests/t_test.sh\tdue\treview')"
FIELDS="\"test_edits\":[{\"path\":\"tests/t_test.sh\",\"judgment\":\"corrects\",\"reason\":\"read again\"},{\"path\":\"tests/u_test.sh\",\"judgment\":\"corrects\"}]"
record scrutiny "$(reverifier "$FIELDS")"
expect_recorded "corrects on tests that aren't due"
expect_eq "both judgments are kept on the run" "$(last_run '.not_due_judgments' | jq -cS 'sort_by(.path)?')" \
    '[{"judgment":"corrects","path":"tests/t_test.sh","reason":"read again"},{"judgment":"corrects","path":"tests/u_test.sh"}]'
expect_eq ".judgments is untouched" "$(jq -cS .judgments "$LEDGER")" "$JUDGMENTS"
expect_due "after a not-due corrects" 1 "$(printf 'tests/t_test.sh\tdue\treview')"
expect_verdict "a not-due corrects" 0
# u_test.sh only gained lines, so it is no edited test, and is never due.
edit src/a.sh 42 fixed
plan scrutiny
record scrutiny "$(reverifier '"test_edits":[{"path":"tests/u_test.sh","judgment":"weakens","reason":"line 4 hides a failure"}]')"
expect_recorded "weakens on a test with only added lines"
expect_verdict "weakens on a test with only added lines" 1 "the edit to tests/u_test.sh weakens the test: line 4 hides a failure"
AGAIN=$(finding "the edit to tests/u_test.sh weakens the test: line 4 hides a failure" '.id // empty')
edit tests/u_test.sh 4 four
plan scrutiny
FIELDS="\"answers\":[{\"id\":\"$AGAIN\",\"record\":\"reverified\",\"reason\":\"changed\"}],\"test_edits\":[$T_OK,{\"path\":\"tests/u_test.sh\",\"judgment\":\"weakens\",\"reason\":\"line 4 hides a failure\"}]"
record scrutiny "$(reverifier "$FIELDS")"
expect_recorded "one entry that answers a finding reverified and raises it again"
expect_verdict "a finding answered and raised again stays open" 1 "line 4 hides a failure"

# A seat's own weakens counts on any test too, and its reason is kept whole.
fixture seat-weakens
REASON=$(head -c 1000 /dev/zero | tr '\0' 'r')
FIELDS="\"test_edits\":[$T_OK,{\"path\":\"tests/u_test.sh\",\"judgment\":\"weakens\",\"reason\":\"$REASON\"}]"
seats_round scrutiny "$(seats3 "$FIELDS")"
expect_verdict "a seat's weakens on a test with only added lines" 1 "the edit to tests/u_test.sh weakens the test: $REASON"

# The observation pair, the same two ways.
fixture pair
printf '%s\n' '{"schema":"shirabe-red-first/v1","red":null,"green":null,"observations":{"before":{"digest":"b1b1b1","text":"b"},"after":{"digest":"a2a2a2","text":"a"}}}' > "$KEYS/red_first.json"
seats_round scrutiny "$(seats3 "\"test_edits\":[$T_OK],\"observations\":{\"judgment\":\"shown\"}")"
edit src/a.sh 41 fixed
plan scrutiny
expect_shape "a not-due pair" true 0 ""
JUDGMENTS=$(jq -cS .judgments "$LEDGER")
record scrutiny "$(reverifier '"observations":{"judgment":"shown","reason":"same command"}')"
expect_recorded "shown on a pair that isn't due"
expect_eq "the judgment is kept on the run" "$(last_run '.not_due_judgments' | jq -cS .)" \
    '[{"item":"observation","judgment":"shown","reason":"same command"}]'
expect_eq ".judgments is untouched by shown" "$(jq -cS .judgments "$LEDGER")" "$JUDGMENTS"
edit src/a.sh 42 fixed
plan scrutiny
record scrutiny "$(reverifier '"observations":{"judgment":"not_shown","reason":"another command ran"}')"
expect_recorded "not_shown on a pair that isn't due"
PAIR_SUM="the observation pair does not show the fix: another command ran"
expect_eq "it is a blocking finding" "$(finding "$PAIR_SUM" '"\(.severity)|\(.raiser.name)|\(.rule_id)"')" \
    "blocking|fix-review|review/observation-not-shown"
expect_verdict "a not-due not_shown blocks" 1 "$PAIR_SUM"
expect_due "a not-due not_shown" 1 "$(printf 'observation\tnot shown\tscrutiny')"
# The fix observes the pair again, so the next round judges it and answers.
PAIR=$(finding "$PAIR_SUM" '.id // empty')
printf '%s\n' '{"schema":"shirabe-red-first/v1","red":null,"green":null,"observations":{"before":{"digest":"b1b1b1","text":"b"},"after":{"digest":"a3a3a3","text":"a"}}}' > "$KEYS/red_first.json"
edit src/a.sh 43 fixed
plan scrutiny
expect_shape "after the pair is observed again" true 1 observation
FIELDS="\"observations\":{\"judgment\":\"shown\"},\"answers\":[{\"id\":\"$PAIR\",\"record\":\"reverified\",\"reason\":\"the same command ran twice\"}]"
record scrutiny "$(reverifier "$FIELDS")"
expect_recorded "the round that clears a not-due not_shown"
expect_verdict "a not-due not_shown answered reverified" 0
expect_due "a not-due not_shown answered reverified" 0 ""

echo "--- 6: a scope written before findings were accepted in any round"

# The scope of an items-due round, every field as --plan wrote it then. Only
# the ids git and the fixture decide are filled in.
OLD_SCOPE='{
  "panel": "scrutiny",
  "head": "@HEAD@",
  "rev": 1,
  "ac_sha": "@AC@",
  "round": 2,
  "full": false,
  "reason": "a retry: nothing re-runs but what is due",
  "decisions": [
    {"seat": "completeness", "decision": "keep", "judged_at": "@FIRST@",
     "reason": "passed at @FIRST12@; outside a full round a passed seat is not re-run, and the fix-diff review sees new defects"},
    {"seat": "justification", "decision": "keep", "judged_at": "@FIRST@",
     "reason": "passed at @FIRST12@; outside a full round a passed seat is not re-run, and the fix-diff review sees new defects"},
    {"seat": "intent", "decision": "keep", "judged_at": "@FIRST@",
     "reason": "passed at @FIRST12@; outside a full round a passed seat is not re-run, and the fix-diff review sees new defects"},
    {"seat": "reverifier", "decision": "recheck", "run": "scrutiny-r2-reverifier",
     "reason": "items-due: judge 1 edited test(s) changed since the panel judged them",
     "findings": [], "fix_diff_from": "@FIRST@", "fix_review": false,
     "due_items": [{"item": "tests/t_test.sh", "content": "@BLOB@"}]}
  ]
}'
fixture old-scope
seats_round scrutiny "$SCRUTINY_OK"
FIRST=$(head_of)
edit tests/t_test.sh 3 three
plan scrutiny
printf '%s\n' "$OLD_SCOPE" | sed -e "s/@HEAD@/$(head_of)/" -e "s/@FIRST@/$FIRST/" \
    -e "s/@FIRST12@/$(printf '%.12s' "$FIRST")/" -e "s/@BLOB@/$(head_of HEAD:tests/t_test.sh)/" \
    -e "s/@AC@/$(jq -r .ac_sha "$KEYS/scrutiny_scope.json")/" > "$WORKDIR/old-scope.json"
cp "$WORKDIR/old-scope.json" "$KEYS/scrutiny_scope.json"
FIELDS="\"test_edits\":[$T_OK],\"findings\":[{\"severity\":\"blocking\",\"summary\":\"seen under an old scope\",\"path\":\"src/a.sh\",\"lines\":\"43\"}]"
record scrutiny "$(reverifier "$FIELDS")"
expect_recorded "a finding under a scope the old script wrote"
expect_eq "the finding names its round, run and raiser" "$(finding "seen under an old scope" "$WHO")" \
    "scrutiny|blocking|2|scrutiny-r2-reverifier|reviewer/fix-review|src/a.sh|null"
expect_verdict "a finding under an old scope" 1 "seen under an old scope"

echo "--- 7: a round that is still refused says what keeps its findings"

# refused <label> <json> <text>...: exit $WANT_RC, the ledger byte-identical, and a
# message that names the round file, says nothing was recorded and holds each
# text, in any case.
WANT_RC=65
refused() {
    local label="$1" want missing=""
    cp "$LEDGER" "$WORKDIR/ledger.before"
    record scrutiny "$2"
    shift 2
    if [ "$RC" -eq "$WANT_RC" ]; then pass "$label: exit $WANT_RC"; else fail "$label: exit $RC, expected $WANT_RC ($ERR)"; fi
    if cmp -s "$WORKDIR/ledger.before" "$LEDGER"; then pass "$label: the ledger is byte-identical"; else fail "$label: the ledger changed"; fi
    for want in "[$WORKDIR/round.json]" "nothing was recorded" "$@"; do
        grep -qiF -- "$want" <<<"$ERR" || missing="$missing [$want]"
    done
    if [ -z "$missing" ]; then pass "$label: the message names the next step"; else fail "$label: the message lacks$missing: $ERR"; fi
}

# lacks <label> <text>: the last refusal doesn't say it.
lacks() {
    if grep -qiF -- "$2" <<<"$ERR"; then fail "$1: the message says [$2]: $ERR"; else pass "$1: the message doesn't say [$2]"; fi
}

fixture refusals
plan scrutiny
LONG=$(head -c 1001 /dev/zero | tr '\0' 'a')
refused "two findings with one id" \
    "$(seats3 "\"test_edits\":[$T_OK]" '"findings":[{"severity":"blocking","summary":"twin","path":"src/a.sh","lines":"3-5"},{"severity":"blocking","summary":"twin","path":"src/a.sh","lines":"9-12"}]')" \
    "word their summaries apart" "drop no finding and cut none short" "--record"
FIELDS="\"test_edits\":[{\"path\":\"tests/t_test.sh\",\"judgment\":\"weakens\",\"reason\":\"$LONG\"}]"
refused "a weakens reason over 1000 bytes" "$(seats3 "$FIELDS")" "1000 bytes" "put the rest in a finding"
FIELDS="\"test_edits\":[{\"path\":\"tests/t_test.sh\",\"judgment\":\"corrects\",\"reason\":\"$LONG\"}]"
refused "a corrects reason over 1000 bytes" "$(seats3 "$FIELDS")" "1000 bytes" "give a shorter reason"
lacks "a corrects reason over 1000 bytes" "in a finding"
lacks "a corrects reason over 1000 bytes" "nothing cut"
DECIDER='{"decider":{"state":"scrutiny","visit_seq":1,"gate":"scrutiny_decider","rule_id":"review/test-edit-weakens","declaration_hash":"0123abcd","outcome":"fail"}}'
ROUND=$(seats3 "\"test_edits\":[$T_OK]")
refused "a decider entry with no session log to read" "${ROUND%]},$DECIDER]" \
    "can't be read" "keep the file" "--record again once the log reads"
lacks "a decider entry with no session log to read" "correct the form"
run --record scrutiny "$SESSION" "$WORKDIR/no-such-round.json"
expect_eq "a round file that isn't there: exit" "$RC" 65
if grep -qF "[$WORKDIR/no-such-round.json] not found" <<<"$ERR" && grep -qi "nothing was recorded: check the path" <<<"$ERR"; then
    pass "a round file that isn't there: the message says to check the path"
else
    fail "a round file that isn't there: $ERR"
fi
lacks "a round file that isn't there" "correct the form"
refused "a re-verifier the round didn't plan" \
    "$(reverifier '"findings":[{"severity":"blocking","summary":"from nobody"}]')" "--record"
FIELDS="\"test_edits\":[$T_OK,{\"path\":\"../t_test.sh\",\"judgment\":\"weakens\"}]"
refused "weakens on an unsafe path" "$(seats3 "$FIELDS")" "a test_edits entry has an unsafe path: write it as the packet lists it" "take the whole entry out" \
    "a finding that names the file in its summary" "--record"
refused "a finding on an unsafe path" \
    "$(seats3 "\"test_edits\":[$T_OK]" '"findings":[{"severity":"blocking","summary":"outside","path":"../a.sh","lines":"3"}]')" \
    "a finding has an unsafe path: path is only for a file in the repository" "written from its root" \
    "leave path and lines out, and name the file in the summary" "--record"
refused "a planned seat with no valid run id" "$(jq -c 'map(if .seat == "intent" then .run = "r1" else . end)' <<<"$ROUND")" \
    "seat [intent] has no valid run id" "scrutiny_scope.json" "[scrutiny-r1-intent]"
refused "one test judged weakens twice" "$(seats3 '"test_edits":[{"path":"tests/t_test.sh","judgment":"weakens"},{"path":"tests/t_test.sh","judgment":"weakens"}]')" \
    "word their summaries apart" "take one of the entries out"
refused "an answer for an id the ledger doesn't hold" \
    "$(seats3 "\"test_edits\":[$T_OK]" '"answers":[{"id":"0000000000000000","record":"holds"}]')" \
    "does not hold: take the answer out" "goes in findings"
refused "a decider entry that is malformed" "${ROUND%]},{\"decider\":{}}]" "a decider entry has no state" "correct it or take the entry out" "--record imports"
refused "a decider entry on an inactive rule" "$(jq -c --argjson d "$DECIDER" '. + [$d | .decider.rule_id = "panel/no-such-rule"]' <<<"$ROUND")" \
    "not an active registry entry" "correct the decider entry or take it out"
lacks "a decider entry on an inactive rule" "leave rule_id out"
record scrutiny "$ROUND"
[ "$RC" -eq 0 ] || fail "setup: the seats' round: exit $RC: $ERR"

edit tests/t_test.sh 3 three
plan scrutiny
refused "a seat the round kept" \
    '[{"seat":"intent","run":"scrutiny-r2-intent","findings":[{"severity":"blocking","summary":"from a kept seat"}]}]' "[scrutiny-r2-reverifier]" "--record"
refused "a kept seat with no valid run id" '[{"seat":"intent","run":"r2"}]' "was kept" "adverse judgments, as findings," "[scrutiny-r2-reverifier]"
lacks "a kept seat with no valid run id" "no valid run id"
FIELDS="\"test_edits\":[$T_OK,{\"path\":\"tests/t_test.sh\",\"judgment\":\"weakens\"}]"
refused "a due test judged twice" "$(reverifier "$FIELDS")" "judged [tests/t_test.sh] twice: keep one, a weakens if there is one" "another weakens says as a finding"
refused "an observation judgment with no pair" \
    "$(reverifier "\"test_edits\":[$T_OK],\"observations\":{\"judgment\":\"not_shown\"}")" "no complete pair" "--record"

record scrutiny "$(reverifier "\"test_edits\":[$T_OK]")"
[ "$RC" -eq 0 ] || fail "setup: the re-verifier's round: exit $RC: $ERR"
LATE1="the next reviewer that runs in this panel or a later one"
LATE2="so a panel reviews the commit"
refused "a run already recorded" \
    '[{"seat":"reverifier","run":"scrutiny-r2-reverifier","findings":[{"severity":"blocking","summary":"came late"}]}]' \
    "is already recorded" "$LATE1" "$LATE2"
lacks "a run already recorded" "correct the form"
refused "a late entry that holds only a weakens" \
    '[{"seat":"reverifier","run":"scrutiny-r2-reverifier","test_edits":[{"path":"tests/t_test.sh","judgment":"weakens"}]}]' \
    "is already recorded" "any finding or adverse judgment not yet recorded" "$LATE1"
refused "two late entries" \
    '[{"seat":"reverifier","run":"scrutiny-r2-reverifier"},{"seat":"intent","run":"scrutiny-r2-intent"}]' \
    "run [scrutiny-r2-reverifier] is already recorded" "seat [intent] was kept" "take these entries out"
expect_eq "two late entries: the advice is given once" "$(grep -oF -- "$LATE1" <<<"$ERR" | grep -c .)" 1
refused "a late entry beside a problem of another kind" \
    '[{"seat":"reverifier","run":"scrutiny-r2-reverifier"},{"seat":"nosuch","run":"scrutiny-r2-nosuch"}]' \
    "run [scrutiny-r2-reverifier] is already recorded" "take the entry out" "seat [nosuch] is not a scrutiny seat (completeness justification intent)" "correct the form"
refused "a kept seat once the planned run is recorded" \
    '[{"seat":"intent","run":"scrutiny-r2-intent","findings":[{"severity":"blocking","summary":"came late"}]}]' "was kept" "$LATE1" "$LATE2"
lacks "a kept seat once the planned run is recorded" "[scrutiny-r2-reverifier]"

fixture nobody
seats_round scrutiny "$SCRUTINY_OK"
edit src/a.sh 41 fixed
seats_round review "$REVIEW_OK"
plan scrutiny
expect_eq "nobody: the plan runs no one" "$(jq '[.decisions[] | select(.decision != "keep")] | length' "$KEYS/scrutiny_scope.json")" 0
refused "a kept seat in a round that planned no run" \
    '[{"seat":"intent","run":"scrutiny-r2-intent","findings":[{"severity":"blocking","summary":"came late"}]}]' "was kept" "$LATE1" "$LATE2"
lacks "a kept seat in a round that planned no run" "correct the form"
# The last step the message names holds: a commit made at the panel is reviewed.
edit src/a.sh 42 fixed
plan scrutiny
expect_shape "a commit made while the run is at a panel" true 0 ""

fixture moved-head
seats_round scrutiny "$SCRUTINY_OK"
edit src/a.sh 41 fixed
plan scrutiny
edit src/a.sh 42 fixed
FIELDS='"findings":[{"severity":"blocking","summary":"seen before HEAD moved","path":"src/a.sh","lines":"41"}]'
WANT_RC=68
refused "HEAD moved since the plan" "$(reverifier "$FIELDS")" "HEAD moved since" "keep the file" \
    "tick koto without evidence to re-plan" "give every finding and adverse judgment" "to return again if it still holds" \
    "then record that round" "$LATE1" "$LATE2"
WANT_RC=65
run --record scrutiny "$SESSION"
expect_eq "no round file named, after HEAD moved: exit" "$RC" 67
plan scrutiny
expect_shape "the re-planned round" true 0 ""
record scrutiny "$(reverifier "$FIELDS")"
expect_recorded "the re-planned round that carries the finding"
expect_verdict "the finding carried over the moved HEAD blocks" 1 "seen before HEAD moved"

# Refusals no reviewer can put right: the log's, and the scope's.
fixture log
plan scrutiny
mkdir -p "$KEYS/sessiondir"
LOG="$KEYS/sessiondir/koto-$SESSION.state.jsonl"
# event <rule id>: a decider_checked event of the panel's state, a fail.
event() {
    jq -nc --arg r "$1" '{type: "decider_checked", payload: {state: "scrutiny", visit_seq: 1, gate: "scrutiny_decider",
        rule_id: $r, declaration_hash: "0123abcd", outcome: "fail", mode: "veto"}}'
}
: > "$LOG"
DECIDER_STEP="correct the decider entry or take it out"
refused "a decider entry with no event" "${ROUND%]},$DECIDER]" \
    "holds no decider_checked event" "$DECIDER_STEP" "--record imports" "keep everything else" "run --record again"
lacks "a decider entry with no event" "the reviewer who wrote it"
event review/test-edit-weakens > "$LOG"
refused "one event backing two entries" "${ROUND%]},$DECIDER,$DECIDER]" "backs two entries" "$DECIDER_STEP"
event panel/blocking-finding > "$LOG"
refused "a logged verdict on an inactive rule" "$ROUND" "not an active registry entry" "keep the file" \
    "the plugin version" "scrutiny_outcome: blocking_escalate"
lacks "a logged verdict on an inactive rule" "correct the form"
event review/test-edit-weakens > "$LOG"
cp "$KEYS/scrutiny_scope.json" "$WORKDIR/scope.good"
echo 'not json' > "$KEYS/scrutiny_scope.json"
refused "an unreadable scope" "$ROUND" "scrutiny_scope.json is unreadable" "keep the file" \
    "tick koto without evidence to re-plan" "run ids"
lacks "an unreadable scope" "correct the form"
# Both steps work: --plan writes the scope again, and with the entry taken out
# the log's event is imported.
plan scrutiny
expect_eq "the scope is planned again, with the same run ids" "$(jq -c '[.decisions[].run]' "$KEYS/scrutiny_scope.json")" \
    "$(jq -c '[.decisions[].run]' "$WORKDIR/scope.good")"
record scrutiny "$ROUND"
expect_recorded "the round without its decider entry"
expect_eq "the log's event is imported" "$(jq -c '[.findings[] | [.raiser.kind, .rule_id]]' "$LEDGER")" '[["decider","review/test-edit-weakens"]]'
refused "an event an earlier entry used" "[$DECIDER]" "already backed an earlier entry" "$DECIDER_STEP" \
    "run --record again if any entries are left"

# The step a refusal names works when it is taken: each chain starts from the
# refused round and changes, in the file that was refused, only what the
# message says. change <jq filter>: the filter on completeness's findings.
change() { jq -c "map(if .seat == \"completeness\" then .findings |= ($1) else . end)" "$WORKDIR/round.json"; }
in_ledger() { jq -r "[.findings[] | $1] | sort | join(\"; \")" "$LEDGER"; }

fixture two-ranges
plan scrutiny
refused "two ranges in one lines field" \
    "$(seats3 "\"test_edits\":[$T_OK]" '"findings":[{"severity":"blocking","summary":"both loops skip the last row","path":"src/a.sh","lines":"3-5, 9-12"}]')" \
    "split" "one range per finding" "nothing cut" "summaries worded apart"
NEXT=$(change '[.[0] + {lines: ("3-5", "9-12")}]')
refused "two ranges, split under one summary" "$NEXT" "two findings of one run share id" "word their summaries apart"
NEXT=$(change '[.[0] + {summary: "the first loop skips the last row"}, .[1] + {summary: "the second loop skips the last row"}]')
record scrutiny "$NEXT"
expect_recorded "two ranges, split and worded apart"
expect_eq "both halves are kept, each with its range" "$(in_ledger '"\(.location.path):\(.location.lines) \(.severity) \(.summary)"')" \
    "src/a.sh:3-5 blocking the first loop skips the last row; src/a.sh:9-12 blocking the second loop skips the last row"

fixture long-summary
plan scrutiny
TEXT=$(jq -nr '[range(150) | "fault-\(.)"] | join(" ")')
FIELDS="\"findings\":[{\"severity\":\"blocking\",\"summary\":\"$TEXT\",\"path\":\"src/a.sh\",\"lines\":\"3-5\"}]"
refused "a summary over 1000 bytes" "$(seats3 "\"test_edits\":[$T_OK]" "$FIELDS")" \
    "1000 bytes" "split" "nothing cut" "summaries worded apart"
NEXT=$(change '[.[0] + {summary: (.[0].summary | .[:900], .[900:])}]')
record scrutiny "$NEXT"
expect_recorded "a long summary split in two"
expect_eq "the long summary became two findings" "$(jq '.findings | length' "$LEDGER")" 2
expect_eq "the two parts together hold the whole text" \
    "$(jq -r '[.findings[].summary] | sort_by(startswith("fault-0 ") | not) | add' "$LEDGER")" "$TEXT"

fixture many-findings
plan scrutiny
FIELDS="\"findings\":$(jq -nc '[range(51) | {severity: (if . == 30 then "blocking" else "advisory" end), summary: "fault \(.).", path: "src/f\(.).sh", lines: "\(. + 1)"}]')"
refused "51 findings on 51 files" "$(seats3 "\"test_edits\":[$T_OK]" "$FIELDS")" \
    "more than 50 findings" "combine" "same file first" "1000 bytes" "every fault still named" \
    "several files leaves path and lines out and names the files in its summary" \
    "several ranges of one file leaves lines out" "holds a blocking finding is blocking"
NEXT=$(change '[range(0; 51; 17) as $i | .[$i:$i + 17] | {severity: (if any(.[]; .severity == "blocking") then "blocking" else "advisory" end),
    summary: (map("\(.path):\(.lines) \(.summary)") | join(" "))}]')
record scrutiny "$NEXT"
expect_recorded "51 findings combined into three"
expect_eq "every fault is in the ledger, with its file" \
    "$(jq '[.findings[].summary] as $s | [range(51) | "src/f\(.).sh:\(. + 1) fault \(.)." | select(. as $f | any($s[]; contains($f)))] | length' "$LEDGER")" 51
expect_eq "only the combination that holds the blocking finding blocks" \
    "$(in_ledger '"\(.severity) \(.location.kind) \(.summary | contains("fault 30."))"')" "advisory none false; advisory none false; blocking none true"
expect_verdict "the combined blocking finding" 1 "fault 30."

fixture many-answers
FIELDS=$(jq -nc '[range(51) | {severity: "blocking", summary: "fault \(.)", path: "src/a.sh"}]')
ROUND=$(jq -c --argjson f "$FIELDS" '.[0].findings = $f[:26] | .[1].findings = $f[26:]' <<<"$SCRUTINY_OK")
seats_round scrutiny "$ROUND"
edit src/a.sh 41 fixed
plan scrutiny
NEXT=$(jq -c '[{seat: "reverifier", answers: [.decisions[] | select(.seat == "reverifier") | .findings[] | {id, record: "reverified", reason: "the fix"}]}]' "$KEYS/scrutiny_scope.json")
refused "51 answers" "$NEXT" "more than 50 answers: send 50" "stays open" "--mark-fixed scrutiny"
NEXT=$(jq -c '.[0].answers |= .[:50]' "$WORKDIR/round.json")
record scrutiny "$NEXT"
expect_recorded "50 of the 51 answers"
run --mark-fixed scrutiny "$SESSION" "$(finding "fault 50" .id)"
expect_eq "the finding left unanswered is marked fixed: exit" "$RC" 0
plan scrutiny
expect_eq "only the finding left unanswered is due again" \
    "$(jq '[.decisions[] | select(.decision != "keep") | .findings[]] | length' "$KEYS/scrutiny_scope.json")" 1

echo "--- 8: the re-verifier is asked for every fault it notices"

# says <label> <file> <phrase it holds> <phrase it doesn't>: line breaks and
# runs of spaces read as one space.
says() {
    local text
    text=$(tr -s '[:space:]' ' ' < "$2")
    if grep -qF -- "$3" <<<"$text" && ! grep -qF -- "$4" <<<"$text"; then
        pass "$1"
    else
        fail "$1: $2 lacks [$3] or still holds [$4]"
    fi
}
PLUGIN="$SCRIPT_DIR/../../.."
says "the phase text takes findings in any round" "$PLUGIN/skills/work-on/references/phases/phase-4a-scrutiny.md" \
    'It may carry `findings` in any round' 'may carry `findings` only when'
says "the phase text says how a finding is split" "$PLUGIN/skills/work-on/references/phases/phase-4a-scrutiny.md" \
    "becomes several, each with a summary worded differently" "becomes several."
says "the phase text says what path is for" "$PLUGIN/skills/work-on/references/phases/phase-4a-scrutiny.md" \
    '`path` is only for a file in the repository' "becomes several."
says "the seat preamble says how a finding is split" "$PLUGIN/references/review-seat-commissioning.md" \
    "return several findings, each with a summary worded differently, and shorten nothing" "return several findings, and"
says "the seat preamble says what path is for" "$PLUGIN/references/review-seat-commissioning.md" \
    '`path` is only for a file in the repository, written from its root: for anything outside it leave `path` and `lines` out and name the place in the summary' "return several findings, and"
says "the seat prompt asks for any fault noticed" "$PLUGIN/references/review-seat-commissioning.md" \
    "never hold back a fault you noticed" "and no other test"
fixture packet
seats_round scrutiny "$SCRUTINY_OK"
edit tests/t_test.sh 3 three
plan scrutiny
expect_shape "the packet's round" false 0 tests/t_test.sh
mkdir -m 700 "$WORKDIR/scratch"
PACKET=$(cd "$REPO" && PATH="$SHIM_BIN:$PATH" "$PLUGIN/scripts/review-packet.sh" recheck --session "$SESSION" \
    --panel scrutiny --seat reverifier --scratch "$WORKDIR/scratch" 2>"$WORKDIR/stderr")
if [ -f "$PACKET" ]; then
    says "the packet of a round with no fix review asks for any fault noticed" "$PACKET" \
        "return any fault you notice" "and no other test"
else
    fail "the recheck packet was not built: $(cat "$WORKDIR/stderr")"
fi

echo
echo "Results: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
