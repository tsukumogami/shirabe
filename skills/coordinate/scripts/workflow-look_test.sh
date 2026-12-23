#!/usr/bin/env bash
# workflow-look_test.sh -- a recorded second look on a workflow change:
# workflow-look.sh's own answers, then merge-verdict.sh and merge-exec.sh, the
# real ones, given a landing session.
#
# Refused, each with a case: the author's own word; a review seat the author
# started (it stamps the author's identity); a session that holds neither run;
# text in the pull request; a record at another head, for another pull request,
# withdrawn, or one that can't be tied to a session; a manager's look where a
# director's decision is needed.
#
# Runs offline: the koto stand-in, a gh stub and a localized plugin tree. A
# merge call reaches only the stub, which logs it.
# Usage: bash skills/coordinate/scripts/workflow-look_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/suite-skip.sh" || exit 1
HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH"
command -v git >/dev/null 2>&1 || suite_skip "git not on PATH"
T=$(mktemp -d "${TMPDIR:-/tmp}/workflow-look-test.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT
. "$HERE/testdata/board/helpers.sh"
bt_setup
LOOK="$PS/workflow-look.sh"
D=coordinate-discipline-demo-20260926T090000Z
N=0

# landing: a manager's run <S>, held by `mgr`, dispatched by the director's
# run <D>, held by `dir`; pull request #12 is `author`'s, in issue_12.
landing() {
    N=$((N + 1))
    S="coordinate-demo-20260926T1200$(printf '%02d' "$N")Z"
    rm -rf "$KOTO_BOARD_DIR/sessions" "$KOTO_BOARD_DIR/requests"; mkdir -p "$KOTO_BOARD_DIR/sessions"
    bt_session "$S"; bt_held "$S" mgr; bt_dispatched "$S" "$D"
    bt_session "$D"; bt_held "$D" dir
    bt_authored issue_12 author
    bt_role "$S" manager; bt_role "$D" director
}
# bt_role <S> <role>: the run's Run role row.
bt_role() {
    jq -nc --arg r "$2" '{scope: {kind: "roadmap", name: "demo"}, holdings: [], deferrals: [], side_effects: [], reversals: [], holds: [],
        run: [{key: "role", value: $r, set_by: "alice", set: "2026-09-26T08:00Z"}]}' > "$T/rec.json"
    bt_session_record "$1"
}
# look <level> <want-rc> <want-first-word> <label>
look() {
    local out rc
    out=$(bash "$LOOK" check --session "$S" --repo acme/widgets --pr 12 --head "$H" --level "$1" 2> "$T/err"); rc=$?
    WHY=$out
    if [ "$rc" = "$2" ] && [ "${out%% *}" = "$3" ]; then ok "$4"; else bad "$4" "want $2 $3, got $rc [$out] $(head -2 "$T/err")"; fi
}
says() { case "$WHY" in *"$1"*) ok "  ... saying [$1]" ;; *) bad "  ... saying [$1]" "$WHY" ;; esac; }

echo "== an ordinary change =="
landing; look ordinary 1 look "with nothing recorded, the look is missing"
says "workflow-look.sh record"
landing; bt_decided "$S" mgr pass; look ordinary 0 cleared "the landing session's look clears it"
landing; bt_decided "$S" mgr pass; bt_decided "$S" mgr fail; look ordinary 1 look "a later refusal wins"
landing; bt_decided "$S" mgr fail; bt_decided "$S" mgr pass; look ordinary 0 cleared "a later pass wins"
landing; bt_decided "$S" author pass; look ordinary 1 look "the author's own word, in the landing run"
landing; bt_decided "$S" author pass; bt_held "$S" author; look ordinary 1 look "the author's own word, when the author ticked the landing run"
says "wrote the change"
landing; bt_decided "$S" author pass '.decider.agent = {source: "declared", value: "reviewer"}'; bt_held "$S" author
look ordinary 1 look "a review seat the author started, which stamps the author's session"
landing; bt_decided issue_12 author pass; look ordinary 1 look "a look recorded in the author's own run is never read"
landing; bt_decided issue_12 mgr pass; look ordinary 1 look "  ... whoever it names"
landing; bt_decided "$S" other pass; look ordinary 1 look "a session that doesn't hold the landing run"
for f in '.subject.commit = "1111111111111111111111111111111111111111"' '.subject.what = "workflow change, pull request #13"' \
    '.subject.repository = "acme/gadgets"' '.kind = "judgment"' '.outcome = "inconclusive"' '.decider.kind = "check"' '.decider.kind = "person"' \
    '.decider.anchor.source = "declared"' '.decider.harness.source = "declared"' '.decider.anchor.value = null' '.decider.harness.value = ""' \
    '.written_by = "anchor-h-author"' '.written_by = null' 'del(.decider)'; do
    landing; bt_decided "$S" mgr pass "$f"; look ordinary 1 look "a record with [$f]"
done
landing; bt_decided "$S" mgr pass
jq -c '.[0].status = "reversed"' "$KOTO_BOARD_DIR/sessions/$S/decisions.json" > "$T/x" && mv "$T/x" "$KOTO_BOARD_DIR/sessions/$S/decisions.json"
look ordinary 1 look "a withdrawn record"
landing; bt_decided "$S" mgr pass; touch "$KOTO_BOARD_DIR/sessions/$S/decisions.fail"
bash "$LOOK" check --session "$S" --repo acme/widgets --pr 12 --head "$H" --level ordinary > "$T/out" 2>/dev/null; rc=$?
eq "decisions that can't be read: exit 2, no answer" "2|" "$rc|$(cat "$T/out")"

echo "== who wrote it isn't known: the director's =="
landing; bt_decided "$S" mgr pass; bt_authored issue_12 author "$MOVED"
look ordinary 1 director "a head the worker's own round doesn't name (a commit pushed after it)"
landing; bt_decided "$S" mgr pass; bt_holdings "[#12](https://github.com/acme/widgets/pull/12)"
look ordinary 1 director "a holding with no leg"
landing; bt_decided "$S" mgr pass; echo '[]' > "$BT_STATE/holdings"; look ordinary 1 director "no holding"
landing; bt_decided "$S" mgr pass; touch "$KOTO_BOARD_DIR/requests/req-1.gone"; look ordinary 1 director "a request this machine doesn't hold"
landing; bt_decided "$S" mgr pass; rm -f "$KOTO_BOARD_DIR/sessions/issue_12/ctx/"koto__links__*; look ordinary 1 director "a worker's run nothing holds"
bt_decided "$D" dir pass; look ordinary 0 cleared "  ... and the director's decision clears it"

echo "== a change that needs a director =="
landing; bt_decided "$S" mgr pass; look director 1 director "a manager's look isn't enough"
says "director"
landing; bt_decided "$D" dir pass; look director 0 cleared "the director's decision clears it"
landing; bt_decided "$D" dir pass; bt_decided "$D" dir fail; look director 1 director "a director's later refusal"
landing; bt_decided "$D" dir pass; bt_decided "$S" mgr fail; look director 1 director "the landing session's own refusal stands"
landing; bt_decided "$D" dir pass '.subject.commit = "1111111111111111111111111111111111111111"'; look director 1 director "a decision at another head"
landing; bt_decided "$D" mgr pass; bt_held "$D" mgr; look director 1 director "the manager writing in the director's run"
landing; bt_decided "$D" author pass; bt_held "$D" author; look director 1 director "the author writing in the director's run"
landing; bt_decided "$D" other pass; look director 1 director "a session that doesn't hold the director's run"
landing; bt_decided "$S" dir pass; look director 1 director "the director's word in the manager's run, which it doesn't hold"
landing; D2=coordinate-discipline-demo-20260927T090000Z; bt_session "$D2"; bt_held "$D2" dir2; bt_role "$D2" director; bt_append "$D" session_superseded "{\"by\":\"$D2\"}"
bt_decided "$D2" dir2 pass; look director 0 cleared "a run that took the director's over decides"
landing; rm -rf "${KOTO_BOARD_DIR:?}/sessions/$D"; look director 1 director "a director's run this machine doesn't hold"
says "land it from its own run"
case "$WHY" in *approv*|*person*|*human*) bad "  ... and asks no person" "$WHY" ;; *) ok "  ... and asks no person" ;; esac
landing; rm -f "$KOTO_BOARD_DIR/sessions/$S/origin.json"; look director 1 author "no director at all: back to the author"
bt_decided "$S" mgr fail; look director 1 author "  ... and so when the landing session refused it"
landing; bt_dispatched "$S" issue_12; bt_decided issue_12 author pass; look director 1 author "a run dispatched by something that isn't a coordinator has no director"
# Only a run whose recorded role is director decides as one: a manager that
# dispatched another manager is passed over for the director above it.
MID=coordinate-lane-20260926T100000Z
between() { landing; bt_session "$MID"; bt_held "$MID" mid; bt_role "$MID" manager; bt_dispatched "$S" "$MID"; }
between; bt_decided "$MID" mid pass; look director 1 author "a manager that dispatched the landing run is no director"
between; bt_dispatched "$MID" "$D"; bt_decided "$MID" mid pass; look director 1 director "  ... nor with a director above it"
bt_decided "$D" dir pass; look director 0 cleared "  ... whose own decision clears it"
between; bt_dispatched "$MID" "$D"; bt_decided "$S" mgr pass; bt_decided "$D" dir fail; look ordinary 1 director "  ... and whose refusal holds an ordinary change too"
between; bt_dispatched "$MID" "$MID"; look director 1 director "a chain of dispatchers that never ends is refused"
landing; rm -f "$KOTO_BOARD_DIR/sessions/$D/ctx/record__"*; bt_decided "$D" dir pass; look director 1 director "a dispatcher with no recorded role decides nothing"
landing; echo '{' > "$KOTO_BOARD_DIR/sessions/$D/ctx/record__run"; bt_decided "$S" mgr pass; bt_decided "$D" dir fail
bash "$LOOK" check --session "$S" --repo acme/widgets --pr 12 --head "$H" --level ordinary > "$T/out" 2>/dev/null; rc=$?
eq "a dispatcher's role read that fails: exit 2, no answer" "2|" "$rc|$(cat "$T/out")"
landing; bt_role "$D" observer; bt_decided "$D" dir pass; look director 1 director "  ... nor one whose role is neither"
landing; rm -rf "${KOTO_BOARD_DIR:?}/sessions/$D"; bt_decided "$S" mgr pass; look ordinary 0 cleared "an ordinary look needs no director's run"

echo "== a director landing a pull request itself =="
# lane: <S> is the director's run, and #12 came up from a manager's run, whose
# own worker wrote it. The holdings stand-in answers every session with one
# list, so both runs' rows are on it, and each leg is read by its request.
lane() {
    landing
    S=$D; bt_role "$S" "${1:-director}"
    M=coordinate-lane-20260926T093000Z
    bt_session "$M"; bt_held "$M" mgr
    cp "$HERE/testdata/board/stand-in-state-holding.sh" "$PS/state-holding.sh"
    cat > "$PS/state-holding.sh" <<'STUB'
#!/usr/bin/env bash
cat "$BT_STATE/holdings.$2" 2>/dev/null || echo '[]'
STUB
    cp "$BT_STATE/holdings" "$BT_STATE/holdings.$M"
    jq -c '.[0].return_path = "leg req-2:coordinate"' "$BT_STATE/holdings" > "$BT_STATE/holdings.$S"
    jq -nc --arg c "$M" '{request_id: "req-2", legs: {coordinate: {name: "coordinate", bound_child: $c, bound_by: {harness_id: "h-mgr", anchor: "anchor-h-mgr"}}}}' > "$KOTO_BOARD_DIR/requests/req-2.json"
}
lane; look director 1 look "with nothing recorded, the look is its own to give"
says "the director landing it"
lane; bt_decided "$S" dir fail; look director 1 look "its own refusal"
says "goes back to its author"
lane; bt_decided "$S" dir pass; look director 0 cleared "its own decision counts for a change that needs a director"
look ordinary 0 cleared "  ... and for an ordinary one"
lane manager; bt_decided "$S" dir pass; look director 1 author "a run whose role is manager never counts as its own director"
lane; bt_decided "$S" author pass; bt_held "$S" author; look director 1 look "the worker two runs down is still the author"
lane; bt_decided "$S" mgr pass; bt_held "$S" mgr; look director 1 look "and so is the manager between them"
lane; echo '[]' > "$BT_STATE/holdings.$M"; bt_decided "$S" dir pass; look director 1 author "a lane whose author isn't known"
cp "$HERE/testdata/board/stand-in-state-holding.sh" "$PS/state-holding.sh"

echo "== recording it =="
landing
rec() { bash "$LOOK" record --session "$S" --repo acme/widgets --pr 12 --head "$H" "$@" > "$T/out" 2> "$T/err"; }
rm -f "$KOTO_BOARD_DIR/record.args"
rec --outcome pass --reason "read the diff"; rc=$?
eq "without the declaration, nothing is recorded" "1|no" "$rc|$([ -f "$KOTO_BOARD_DIR/record.args" ] && echo yes || echo no)"
rec --outcome pass --wrote-none --reason "read the diff"; rc=$?
eq "with it, exit 0" 0 "$rc"
eq "  ... and koto gets the pull request, the head and the outcome" \
    "$S --kind verdict --outcome pass --subject what=workflow change, pull request #12 --subject repository=acme/widgets --subject commit=$H --evidence https://github.com/acme/widgets/pull/12/files --reason I wrote none of this change. read the diff" \
    "$(tr '\n' ' ' < "$KOTO_BOARD_DIR/record.args" 2>/dev/null | sed 's/ $//')"
for a in "--outcome maybe --wrote-none --reason x" "--outcome pass --wrote-none" "--wrote-none --reason x"; do
    # shellcheck disable=SC2086
    rec $a; eq "usage: [$a]" 64 $?
done
bash "$LOOK" record --session "$S" --repo acme/widgets --pr 12 --head abc --outcome pass --wrote-none --reason x >/dev/null 2>&1; eq "usage: a short head" 64 $?

# ---------------------------------------------------------------------------
echo "== the merge step =="
P="$T/plugin"
mkdir -p "$P/skills/work-on/scripts" "$T/gh2"
cp "$HERE/../../execute/scripts/merge-verdict.sh" "$HERE/../../execute/scripts/merge-exec.sh" "$P/skills/execute/scripts/"
cp "$HERE"/../../work-on/scripts/pr-checks.sh "$HERE"/../../work-on/scripts/checks-superseded.jq "$P/skills/work-on/scripts/"
cat > "$T/gh2/gh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$GH2/calls"
case "$1 ${2-}" in
    "pr view") cat "$GH2/view" ;;
    "pr checks") echo '[{"name":"build","bucket":"pass"}]' ;;
    "pr merge") exit 0 ;;
    *) case "$*" in
        */rules/branches/*) echo '[{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"build"}]}}]' ;;
        */branches/*) echo '{"protected":false}' ;;
        */files*) cat "$GH2/files" ;;
        */contents/*) [ ! -f "$GH2/contents.fail" ] || exit 1; cat "$GH2/contents" ;;
        *) echo '{"allow_squash_merge":true}' ;;
    esac ;;
esac
STUB
chmod +x "$T/gh2/gh"
export GH2="$T/gh2"
# change <ordinary|removal|none>: what #12 does to .github/workflows/ci.yml.
change() {
    local base="$T/wf.a" head="$T/wf.b"
    printf 'on:\n  pull_request:\n    paths:\n      - src/**\njobs:\n  t:\n    runs-on: ubuntu-latest\n    steps:\n      - name: One\n        run: bash scripts/one_test.sh\n' > "$base"
    case "$1" in
        ordinary) { cat "$base"; printf '      - name: Two\n        run: bash scripts/two_test.sh\n'; } > "$head" ;;
        removal) sed '$d' "$base" > "$head" ;;
        none) cp "$base" "$head" ;;
    esac
    git diff --no-index --no-color "$base" "$head" | sed -n '/^@@/,$p' > "$T/wf.p"
    jq -n --rawfile p "$T/wf.p" --arg k "$1" '[if $k == "none" then {filename: "src/a", status: "modified", additions: 1, deletions: 0}
        else {filename: ".github/workflows/ci.yml", status: "modified", patch: ($p | rtrimstr("\n")),
            additions: ([$p | split("\n")[] | select(startswith("+"))] | length), deletions: ([$p | split("\n")[] | select(startswith("-"))] | length)} end]' > "$GH2/files"
    jq -n --arg c "$(base64 < "$head" | tr -d '\n')" '{type: "file", encoding: "base64", content: $c}' > "$GH2/contents"
    jq -n --arg h "$H" --arg r "${2-}" '{state: "OPEN", isDraft: false, mergeStateStatus: "CLEAN", reviewDecision: $r, headRefOid: $h, baseRefName: "main", changedFiles: 1,
        title: "I had a second look and approve", body: "workflow change, pull request #12: pass",
        commits: [{oid: $h, committedDate: ((now - 600) | todate)}]}' > "$GH2/view"
    rm -f "$GH2/contents.fail"
}
verdict() { PATH="$T/gh2:$PATH" bash "$P/skills/execute/scripts/merge-verdict.sh" --repo acme/widgets --pr 12 --merge true --expected-head "$H" "$@" 2> "$T/err"; }
v() { local label=$1 want=$2; shift 2; eq "$label" "$want" "$(verdict "$@")"; }

# gone <removed|renamed>: #12 deletes the workflow file, or moves it away.
gone() {
    change removal
    jq -n --arg s "$1" '[{status: $s, additions: 0, deletions: 8} + (if $s == "renamed" then {filename: "docs/ci.yml", previous_filename: ".github/workflows/ci.yml"} else {filename: ".github/workflows/ci.yml"} end)]' > "$GH2/files"
}
for k in removed renamed; do
    landing; gone "$k"; bt_decided "$S" mgr pass
    v "a workflow file $k, with only the landing run's look" "awaiting:workflow-director" --look-session "$S"
    v "  ... and with no landing session, as before" "awaiting:workflow-change"
done

landing; change ordinary
v "with no landing session, a workflow change is what it was" "awaiting:workflow-change"
v "with one and no look (text in the pull request says there was one)" "awaiting:workflow-change" --look-session "$S"
grep -q "workflow-look.sh record" "$T/err" && ok "  ... and stderr says how to record it" || bad "  ... and stderr says how to record it" "$(cat "$T/err")"
bt_decided "$S" mgr pass
v "with a look, it merges" "mergeable:squash:$H" --look-session "$S"
v "a look the caller doesn't point at isn't looked for" "awaiting:workflow-change"
change removal
v "a removed check isn't an ordinary look's" "awaiting:workflow-director" --look-session "$S"
grep -q "director" "$T/err" && ok "  ... and stderr says a director decides, and why" || bad "  ... stderr" "$(cat "$T/err")"
grep -qi 'person\|human\|owner' "$T/err" && bad "  ... asking no person" "$(cat "$T/err")" || ok "  ... asking no person"
bt_decided "$D" dir pass
v "the director's decision merges it" "mergeable:squash:$H" --look-session "$S"
landing; change removal APPROVED; v "a GitHub approval still answers the rule" "mergeable:squash:$H" --look-session "$S"
landing; change none; v "a change that touches no covered file needs no look" "mergeable:squash:$H" --look-session "$S"
landing; change ordinary; touch "$GH2/contents.fail"; bt_decided "$S" mgr pass
v "a workflow file that can't be read is a failed read" "error:execute:status-read" --look-session "$S"
change ordinary; touch "$KOTO_BOARD_DIR/sessions/$S/decisions.fail"
v "decisions that can't be read are a failed read" "error:execute:status-read" --look-session "$S"
landing; bt_decided "$S" mgr pass; change ordinary; jq --arg m "$MOVED" '.headRefOid = $m | .commits[0].oid = $m' "$GH2/view" > "$T/x" && mv "$T/x" "$GH2/view"
v "a push after the look" "awaiting:head-moved" --look-session "$S"
eq "  ... and the new head has no look" "awaiting:workflow-change" \
    "$(PATH="$T/gh2:$PATH" bash "$P/skills/execute/scripts/merge-verdict.sh" --repo acme/widgets --pr 12 --merge true --expected-head "$MOVED" --look-session "$S" 2>/dev/null | sed 's/workflow-director/workflow-change/')"
for a in "--look-session" "--look-session ../x" "--look-session -x" "--look-session $S --look-session $S"; do
    # shellcheck disable=SC2086
    verdict $a > "$T/out"; eq "usage: [$a]" "2|" "$?|$(cat "$T/out")"
done

exec_() { PATH="$T/gh2:$PATH" bash "$P/skills/execute/scripts/merge-exec.sh" acme/widgets 12 "$H" "$T/msg" "$@" 2> "$T/err"; }
printf 'subject\n\nbody\n' > "$T/msg"
landing; change ordinary; : > "$GH2/calls"
eq "merge-exec.sh without a look refuses" "merge-refused:awaiting:workflow-change" "$(exec_ "look-session=$S")"
eq "  ... and makes no merge call" 0 "$(grep -c '^pr merge' "$GH2/calls")"
bt_decided "$S" mgr pass
eq "with one it merges at the head" "merge-called:squash:$H" "$(exec_ "look-session=$S")"
eq "  ... in one call pinned to it" 1 "$(grep -c "^pr merge 12 .*--match-head-commit $H" "$GH2/calls")"
exec_ "look-session=" > /dev/null; eq "an empty landing session is usage" 2 $?

echo
echo "workflow-look: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
