#!/usr/bin/env bash
# workflow-look_engine_test.sh -- workflow-look.sh against the real koto: the
# decision it records and every koto answer its check reads (held-by links, a
# request's leg, a session's origin, the decisions list), which
# workflow-look_test.sh serves from a stand-in.
#
# A director's run and the manager's run it dispatched are opened by
# coordinate-open.sh, and a worker's work-on run answers the manager's leg and
# records its review round, each as its own harness session. Then:
#   nothing recorded         the look is missing;
#   the author's own look    recorded, and not counted;
#   the manager's look       clears an ordinary change, at that head only, and
#                            not a change that needs the director;
#   the manager's look, written in the director's run   not counted;
#   the director's look      clears that one, and a later refusal takes it back.
#
# The koto store is asserted under the suite's scratch directory before any
# case runs: koto-test-guard.sh clears every KOTO_SESSION_* variable,
# KOTO_SESSIONS_BASE and KOTO_HOME and makes HOME scratch, and KOTO_HOME is set
# to the store under it.
#
# Needs koto, jq and git; skips itself (exit 87) without koto, which
# run-tests.sh --engine turns into a failure.
# Usage: bash skills/coordinate/scripts/workflow-look_engine_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/testdata/coordinate-engine-lib.sh"
export KOTO_HOME="$HOME/.koto"
LOOK="$PS/workflow-look.sh"
MGR=$CLAUDE_CODE_SESSION_ID
DIR=d1d2d3d4e5f60718
AUTHOR=e1e2e3e4e5f60718

# as <harness-id> <command...>: from $WD, as that harness session, with its
# anchor named the way a session's start hook names it: koto writes a held-by
# link, and stamps a decision's writer, from KOTO_ANCHOR.
as() {
    local id=$1
    shift
    (cd "$WD" && CLAUDE_CODE_SESSION_ID=$id KOTO_ANCHOR=anchor-$id "$@")
}
stop() { bad "$1" "${2-}"; done_tests workflow-look_engine; exit 1; }
# look <level> <want-rc> <want-first-word> <label> [head]
look() {
    local out rc
    out=$(as "$MGR" bash "$LOOK" check --session "$M" --repo acme/widgets --pr 12 --head "${5:-$H}" --level "$1" 2> "$T/look.err")
    rc=$?
    if [ "$rc" = "$2" ] && [ "${out%% *}" = "$3" ]; then ok "$4"
    else bad "$4" "want $2 $3, got $rc [$out] $(grep -v '^warning' "$T/look.err" | head -3)"; fi
}
# record <harness-id> <run> <pass|fail> <label>
record() {
    local out
    out=$(as "$1" bash "$LOOK" record --session "$2" --repo acme/widgets --pr 12 --head "$H" --outcome "$3" \
        --wrote-none --reason "Read the whole diff." 2> "$T/look.err") && [ -n "$out" ] && ok "$4" \
        || bad "$4" "[$out] $(grep -v '^warning' "$T/look.err" | head -3)"
}

echo "== the runs =="
# The director works from a checkout of its own.
cp -R "$T/work" "$T/dir-work"
for id in "$MGR" "$DIR" "$AUTHOR"; do
    WD="$T/work"
    [ "$id" != "$DIR" ] || WD="$T/dir-work"
    as "$id" koto session anchor open --harness-session "$id" --source startup > "$T/anchor.out" 2>&1 \
        || stop "the anchor of $id opens" "$(tail -3 "$T/anchor.out")"
done
db '.prs = [{repo: "acme/widgets", number: 12, title: "ci: run the new suite", body: "", state: "OPEN", isDraft: false,
    isCrossRepository: false, baseRefName: "main", headRefName: "feat/x", headRefOid: $h, author: "alice",
    mergeStateStatus: "CLEAN"}]' --arg h "$H"

seed_roadmap look-dir
CLAUDE_CODE_SESSION_ID=$DIR KOTO_ANCHOR=anchor-$DIR OPEN_ROLE=director open_run look-dir "$T/dir-work" || stop "the director's run opens" "$(tail -3 "$T/open.err")"
D=$S
# Its start writes its role to its record, which the check reads from the
# manager's checkout.
AT=$(KOTO_ANCHOR=anchor-$DIR CLAUDE_CODE_SESSION_ID=$DIR at)
as "$DIR" bash "$PS/state-open.sh" --session "$D" --role director > "$T/open.out" 2>&1
[ "$(cd "$WD" && bash "$PS/state-read.sh" --session "$D" --run 2> /dev/null | jq -r '.[] | select(.key == "role") | .value')" = director ] \
    || stop "the director's run records its role" "at $AT: $(tail -3 "$T/open.out")"
WD="$T/work"
case "$(as "$DIR" koto session dir "$D")" in
    "$T"/*) ok "the koto store is under the suite's scratch directory" ;;
    *) stop "the koto store is under the suite's scratch directory" "$(as "$DIR" koto session dir "$D")" ;;
esac

REQ=$(as "$MGR" koto request create --role work-on --template work-on.md --inputs '{}' \
    --requested-by look-mgr --coordinator-of-record look-mgr 2> "$T/req.err" | jq -r '.request_id // empty')
[ -n "$REQ" ] || stop "the manager's request is made" "$(tail -3 "$T/req.err")"

seed_roadmap look-mgr
jq -nc '["docs/roadmaps/ROADMAP-look-mgr.md", "--role", "manager"]' > "$T/args.json"
OPEN_OUT=$(as "$MGR" bash "$PS/coordinate-open.sh" --plugin-root "$PR" --dispatched-by "$D" "$T/args.json" 2> "$T/open.err")
M=$(printf '%s\n' "$OPEN_OUT" | sed -n 's/^session=//p')
[ -n "$M" ] || stop "the manager's run opens, dispatched by the director's" "$(tail -3 "$T/open.err")"
S=$M
ROW=$(land_row "$H" | jq -c --arg r "leg $REQ:work-on" '.return_path = $r')
(cd "$WD" && session_seed "$M" "$(record_json roadmap look-mgr | jq -c --argjson h "$ROW" '.holdings = [$h]
    | .run = ((.run // []) | map(select(.key != "role"))) + [{key: "role", value: "manager", set_by: "alice", set: "2026-09-26T08:00Z"}]')") \
    || stop "the manager's record is written"
# The start's own step finds the record, as every run has done by its land step.
[ "$(KOTO_ANCHOR=anchor-$MGR at)" = reconcile ] || stop "the manager's run reaches reconcile" "$(tail -3 "$T/tick.err")"

as "$AUTHOR" koto init issue_12 --template "$REPO_ROOT/skills/work-on/koto-templates/work-on.md" --var ARTIFACT_PREFIX=issue_12 \
    --var PLUGIN_ROOT="$REPO_ROOT" --koto-leg "$REQ:work-on" > "$T/init.out" 2>&1 \
    || stop "the worker's run answers the leg" "$(grep -v '^warning' "$T/init.out" | head -3)"
bt_round > "$T/round.json"
as "$AUTHOR" bash "$PS/review-round.sh" record --session issue_12 "$T/round.json" > "$T/round.out" 2>&1 \
    || stop "the worker records its review round" "$(grep -v '^warning' "$T/round.out" | head -3)"

echo "== the look =="
look ordinary 1 look "with nothing recorded, the look is missing"
look director 1 director "  ... and so is the director's decision"
record "$AUTHOR" "$M" pass "the author records a look in the landing run"
look ordinary 1 look "  ... and it isn't counted"
record "$MGR" "$M" pass "the manager records its look"
look ordinary 0 cleared "  ... and it clears an ordinary change"
look ordinary 1 director "  ... at no other head, where the author isn't known either" 3333333333333333333333333333333333333333
look director 1 director "  ... and not one that needs the director"
record "$MGR" "$D" pass "the manager records a look in the director's run"
look director 1 director "  ... and it isn't the director's"
record "$DIR" "$D" pass "the director records its decision in its own run"
look director 0 cleared "  ... and it clears the change"
record "$DIR" "$D" fail "the director refuses it afterwards"
look director 1 director "  ... and that is the decision that stands"

done_tests workflow-look_engine
