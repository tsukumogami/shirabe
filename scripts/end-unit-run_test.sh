#!/usr/bin/env bash
# end-unit-run_test.sh -- scripts/end-unit-run.sh against made-up runs.
#
# Every run here is made up, in the guard's own HOME, on the shipped templates.
# The tree most cases use has one run of each kind the script meets:
#
#   manager               a run above, which must stay as it is
#   `- deliver-t1         the run it's given
#      |- scope-t1        on deliver's request leg
#      |  `- brief-t1     a skill's own session, adopted by the scope run
#      `- deliver-t1.step-1-2   a lineage child whose name has a suffix
#   beside                a run in the same checkout, joined to none of them
#
# Cases: the tree ends deepest first; each run holds the decision before it's
# moved; a run cut off after each write it makes ends what is left on a second
# go; a grader left behind is cancelled; a skill's session on a request leg is
# ended too, and its leg answered; finished and cancelled runs stay as they
# are; exit 3 for a template with no ending and for a session that isn't a
# worker's run; exit 1 for a result that doesn't reach its leg, for koto's
# refusal of a move or of the decision before it, for a session koto can't read, for a
# checkout that is gone or not recorded, and for a run outside the instance,
# finished or not, each with nothing changed; usage.
#
# Needs koto, git and jq; skips itself (exit 87, scripts/lib/suite-skip.sh)
# without them.
# Usage: bash scripts/end-unit-run_test.sh
# Exit codes: 0 all pass; 1 a failure; 87 skipped.
set -uo pipefail
. "$(dirname "$0")/lib/koto-test-guard.sh" || exit 1

for bin in koto git jq; do
    command -v "$bin" >/dev/null 2>&1 || suite_skip "$bin is not on PATH; the engine cases did not run"
done

REPO=$(cd "$(dirname "$0")/.." && pwd -P) || exit 1
S="$REPO/scripts/end-unit-run.sh"
SKILL_SESSION="$REPO/scripts/skill-session.sh"
DELIVER="$REPO/skills/deliver/koto-templates/deliver.md"
SCOPE="$REPO/skills/scope/koto-templates/scope.md"
WORK_ON="$REPO/skills/work-on/koto-templates/work-on.md"

T=$(mktemp -d "${TMPDIR:-/tmp}/end-unit-run-test.XXXXXX") || exit 1
T=$(cd -P "$T" && pwd -P) || exit 1
ktg_on_exit 'case "$T" in */end-unit-run-test.*) rm -rf "$T" ;; esac'
git config --file "$HOME/.gitconfig" user.email t@example.invalid
git config --file "$HOME/.gitconfig" user.name t
REAL_KOTO=$(command -v koto)

# koto checks a --var value against an allowlist, and a checkout path can hold
# a character outside it. This link names the checkout with a path koto admits.
ln -s "$REPO" "$T/plugin" || exit 1

PASS=0
FAIL=0
pass() { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }
eq()   { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1" "want [$2], got [$3]"; fi; }

# must <command>...: a step of a fixture. A fixture that isn't what it claims
# to be proves nothing, so the suite stops there.
must() {
    "$@" >"$T/must.out" 2>&1 && return 0
    echo "FAIL: fixture step failed: $*"
    head -c 600 "$T/must.out"
    exit 1
}

# instance <dir>: a made-up niwa instance with one checkout, <dir>/repo, on a
# named branch.
instance() {
    mkdir -p "$1/.niwa" "$1/repo" || exit 1
    echo '{}' >"$1/.niwa/instance.json"
    must git -C "$1/repo" init --quiet
    must git -C "$1/repo" commit --quiet --allow-empty -m fixture
    must git -C "$1/repo" checkout --quiet -b fixture
}

deliver_run() { must koto init "$1" --template "${2:-$DELIVER}" --var TOPIC=t1 --var PLUGIN_ROOT="$T/plugin"; }
worker_run() {
    local s="$1"
    shift
    must koto init "$s" --template "$WORK_ON" --var ARTIFACT_PREFIX=t1 --var PLUGIN_ROOT="$T/plugin" "$@"
}

# tree: the tree in this file's header, from the current checkout. $SCOPE_FROM
# is the template its scope run starts on.
SCOPE_FROM=$SCOPE
tree() {
    local req
    worker_run manager
    deliver_run deliver-t1
    must koto session link deliver-t1 --dispatched-by manager
    req=$(koto request create --with-data '{"legs":[{"name":"scope","role":"scope","template":"scope.md","inputs":{}}]}' \
        --requested-by deliver-t1 --coordinator-of-record deliver-t1 2>/dev/null | jq -r '.request_id // empty')
    [ -n "$req" ] || { echo "FAIL: fixture: no request"; exit 1; }
    REQ=$req
    must koto init scope-t1 --template "$SCOPE_FROM" --var TOPIC=t1 --var PLUGIN_ROOT="$T/plugin" \
        --var PLUGIN_ROOT_PLACEMENT=outside --koto-leg "$req:scope"
    must bash "$SKILL_SESSION" dispatch write scope t1 brief fresh-chain
    must bash "$SKILL_SESSION" open brief t1
    must bash "$SKILL_SESSION" adopt brief t1
    grep -q '^adopted=scope-t1$' "$T/must.out" || { echo "FAIL: fixture: the brief session wasn't adopted"; exit 1; }
    worker_run deliver-t1.step-1-2 --parent deliver-t1
    worker_run beside
}

# fresh <name>: a new store and a new instance, and into its checkout.
fresh() {
    export KOTO_SESSIONS_BASE="$T/$1/store"
    mkdir -p "$KOTO_SESSIONS_BASE" || exit 1
    instance "$T/$1/instance"
    cd "$T/$1/instance/repo" || exit 1
}

# states: every session as `name=state`, `name=(cancelled)` for a cancelled one.
states() {
    koto session list --state 2>/dev/null | jq -r '
        [.[] | "\(.id)=\(if .status == "cancelled" then "(cancelled)" else .state end)"] | sort | join(" ")'
}

# end <argument>...: the script, its output in OUT, its last line in LAST, its
# exit status in RC.
end() {
    OUT=$(bash "$S" "$@" 2>"$T/err")
    RC=$?
    LAST=$(printf '%s\n' "$OUT" | tail -n 1)
}

# log <run>: koto's own record of it.
log() { cat "$KOTO_SESSIONS_BASE/$1/koto-$1.state.jsonl"; }

# decided <run>: the choices recorded in it, and `moved` where it entered
# unit_ended, in the order they happened.
decided() {
    log "$1" | jq -r '
        if .type == "decision_recorded" then (.payload.decision.choice // .payload.choice // "?")
        elif ((.type // "") | test("transition")) and .payload.to == "unit_ended" then "moved"
        else empty end' | tr '\n' ' '
}

# own_keys <run>: the context keys in it, without the ones koto writes for
# itself (koto/...): ending a run with children adds one of those.
own_keys() { koto context list "$1" 2>/dev/null | jq -c '[.[] | select(startswith("koto/") | not)]'; }

ALL_ENDED="beside=entry brief-t1=abandoned deliver-t1.step-1-2=unit_ended deliver-t1=unit_ended manager=entry scope-t1=unit_ended"

echo "== a run and everything below it =="
fresh whole
tree
before=$(states)
eq "the fixture's six runs are all going" \
    "beside=entry brief-t1=open deliver-t1.step-1-2=entry deliver-t1=open_request manager=entry scope-t1=intake" "$before"
keys=$(own_keys deliver-t1)
end --session deliver-t1
eq "exits 0" 0 "$RC"
eq "ends the runs deepest first, the given one last" \
    "closed brief-t1;ended deliver-t1.step-1-2;ended scope-t1;ended deliver-t1;unit-ended deliver-t1;" \
    "$(printf '%s\n' "$OUT" | tr '\n' ';')"
eq "every run below is at an end, the one above and the one beside it aren't touched, and none is gone" \
    "$ALL_ENDED" "$(states)"
for s in deliver-t1 scope-t1 deliver-t1.step-1-2; do
    eq "$s holds the decision that names unit_ended before it moves" "unit_ended moved " "$(decided "$s")"
done
eq "the scope run's leg says unit-ended, as a failure" '["promoted","failure","unit-ended"]' \
    "$(koto request get "$REQ" 2>/dev/null | jq -c '(.request // .).legs.scope | [.result_source, .result.status, .result.payload.outcome]')"
eq "it writes nothing else into the run, a question included" "$keys" "$(own_keys deliver-t1)"

end --session deliver-t1
eq "a second go exits 0 and has nothing to do" "0 unit-ended deliver-t1" "$RC $OUT"
eq "and changes nothing" "$ALL_ENDED" "$(states)"
eq "and records no second decision" "unit_ended moved " "$(decided deliver-t1)"

echo "== a scope run with a live brief session =="
fresh scope-only
tree
end --session scope-t1
eq "the brief session is closed, not refused" "0 closed brief-t1;ended scope-t1;unit-ended scope-t1;" \
    "$RC $(printf '%s\n' "$OUT" | tr '\n' ';')"
eq "the run above it is still going" "open_request" "$(koto status deliver-t1 2>/dev/null | jq -r .current_state)"

echo "== a criteria grader left behind =="
# scripts/doc-criteria.sh stopped partway leaves the child it opened going.
fresh grader
tree
must koto init brief-t1-crit-rs-011-1 --template "$REPO/koto-templates/doc-criteria/brief-rs-011.md" --parent brief-t1 \
    --var DOC=docs/briefs/BRIEF-t1.md --var COMMIT="$(git rev-parse HEAD)" --var PLUGIN_ROOT="$T/plugin"
end --session scope-t1
eq "it's cancelled, not refused" "0 cancelled brief-t1-crit-rs-011-1;closed brief-t1;ended scope-t1;unit-ended scope-t1;" \
    "$RC $(printf '%s\n' "$OUT" | tr '\n' ';')"
eq "and kept" "(cancelled)" "$(states | tr ' ' '\n' | sed -n 's/^brief-t1-crit-rs-011-1=//p')"

echo "== a skill's session that answers a request leg =="
fresh skill-leg
deliver_run deliver-t1
legs='{"legs":[{"name":"decision","role":"decision","template":"skill-session.md","inputs":{}},{"name":"explore","role":"explore","template":"skill-session.md","inputs":{}}]}'
REQ=$(koto request create --with-data "$legs" --requested-by deliver-t1 --coordinator-of-record deliver-t1 2>/dev/null \
    | jq -r '.request_id // empty')
[ -n "$REQ" ] || { echo "FAIL: fixture: no request"; exit 1; }
for skill in decision explore; do
    must bash "$SKILL_SESSION" open "$skill" t1 --koto-leg="$REQ:$skill"
    must koto session link "$skill-t1" --dispatched-by deliver-t1
done
eq "the fixture's sessions answer their legs" "$REQ:decision $REQ:explore" \
    "$(koto context get decision-t1 session/leg) $(koto context get explore-t1 session/leg)"
end --session deliver-t1
eq "one is closed with the outcome its skill has for it, the other cancelled" \
    "0 closed decision-t1;cancelled explore-t1;ended deliver-t1;unit-ended deliver-t1;" \
    "$RC $(printf '%s\n' "$OUT" | tr '\n' ';')"
eq "each is at an end" "decision-t1=abandoned deliver-t1=unit_ended explore-t1=(cancelled)" "$(states)"
eq "the closed one's leg says abandoned, the cancelled one's says failure" '["abandoned","failure"]' \
    "$(koto request get "$REQ" 2>/dev/null \
        | jq -c '(.request // .).legs | [.decision.result.payload.outcome, .explore.result.status]')"

echo "== runs already over =="
fresh over
tree
must koto cancel deliver-t1.step-1-2
must bash "$SKILL_SESSION" close brief-t1 "done"
end --session deliver-t1
eq "exits 0" "0 unit-ended deliver-t1" "$RC $LAST"
eq "a cancelled run stays cancelled and a finished one stays where it finished" \
    "beside=entry brief-t1=done deliver-t1.step-1-2=(cancelled) deliver-t1=unit_ended manager=entry scope-t1=unit_ended" "$(states)"

echo "== cut off partway =="
# Each cut has a store of its own, so the cases run side by side.
#
# cut_koto: a stand-in koto that passes every call on, and after the CUT_AT-th
# one that writes (a decision, a tick) kills the script that made it, as a
# stopped worker would. It kills only the process id cut_case wrote down.
mkdir "$T/bin" || exit 1
cat >"$T/bin/cut_koto" <<'CUT'
#!/usr/bin/env bash
"$REAL_KOTO" "$@"
rc=$?
case "$1 $2" in
    "decisions record" | next\ *)
        n=$(($(cat "$CUT_DIR/count") + 1))
        echo "$n" >"$CUT_DIR/count"
        if [ "$n" -eq "$CUT_AT" ]; then
            while [ ! -s "$CUT_DIR/pid" ]; do sleep 0.05; done
            kill -9 "$(cat "$CUT_DIR/pid")"
        fi
        ;;
esac
exit "$rc"
CUT
chmod +x "$T/bin/cut_koto"

# cut_case <n>: the tree, the script killed after its <n>th write, and a second
# go. Run in a subshell whose T is a directory of its own.
cut_case() {
    local at="$1" stand_in="$2" pid rc
    ln -s "$REPO" "$T/plugin" || exit 1
    fresh cut
    tree
    echo 0 >"$T/count"
    REAL_KOTO="$REAL_KOTO" CUT_DIR="$T" CUT_AT="$at" KOTO_BIN="$stand_in" \
        bash "$S" --session deliver-t1 >"$T/first" 2>&1 &
    pid=$!
    echo "$pid" >"$T/pid"
    wait "$pid" 2>/dev/null
    rc=$?
    if [ "$at" -gt "$WRITES" ]; then
        eq "it makes $WRITES writes in all, so every point is covered" "0 $WRITES" "$rc $(cat "$T/count")"
        return
    fi
    eq "cut after write $at: the script was killed there" "137 $at" "$rc $(cat "$T/count")"
    end --session deliver-t1
    eq "cut after write $at: a second go exits 0" "0 unit-ended deliver-t1" "$RC $LAST"
    eq "cut after write $at: and ends what was left" "$ALL_ENDED" "$(states)"
    eq "cut after write $at: with one decision in each run" "unit_ended moved unit_ended moved unit_ended moved " \
        "$(decided scope-t1)$(decided deliver-t1.step-1-2)$(decided deliver-t1)"
}

# One close, then a decision and a transition for each of three runs.
WRITES=7
CUTS="1 2 3 4 5 6 7 8"
pids=""
for at in $CUTS; do
    mkdir "$T/cut-$at" || exit 1
    # The subshell drops the suite's exit cleanup, which is the suite's alone.
    (
        trap - EXIT
        stand_in="$T/bin/cut_koto"
        T="$T/cut-$at"
        cut_case "$at" "$stand_in"
    ) >"$T/cut-$at.report" 2>"$T/cut-$at.err" &
    pids="$pids $!"
done
for pid in $pids; do wait "$pid"; done
for at in $CUTS; do
    cat "$T/cut-$at.report"
    good=$(grep -c '^ok ' "$T/cut-$at.report")
    bad=$(grep -c '^FAIL' "$T/cut-$at.report")
    if [ "$((good + bad))" -eq 0 ]; then
        echo "FAIL cut after write $at: the case reported nothing: $(head -c 300 "$T/cut-$at.err")"
        bad=1
    fi
    PASS=$((PASS + good))
    FAIL=$((FAIL + bad))
done

echo "== a template with no ending =="
fresh old
# scope.md as an earlier release had it: no variable, no terminal, no edge.
awk '
    /^  UNIT_ENDED:$/ || /^  unit_ended:$/ { drop = 1; next }
    drop && (/^    / || /^$/) { next }
    { drop = 0 }
    /^      - target: unit_ended$/ { edge = 1; next }
    edge && /^        / { next }
    { edge = 0 }
    /^          vars\.UNIT_ENDED:$/ { cond = 1; next }
    cond { cond = 0; next }
    { print }' "$SCOPE" | awk '
    # A when: left with nothing under it goes too.
    held != "" { if ($0 ~ /^          /) print held; held = "" }
    $0 == "        when:" { held = $0; next }
    { print }' >"$T/old/scope.md"
if grep -qE 'UNIT_ENDED:|unit_ended:$|target: unit_ended$' "$T/old/scope.md"; then echo "FAIL: fixture: the old template still has the ending"; exit 1; fi
SCOPE_FROM="$T/old/scope.md"
tree
SCOPE_FROM=$SCOPE
before=$(states)
end --session deliver-t1
eq "exits 3" 3 "$RC"
case "$LAST" in
    "cannot-end scope-t1: its template has no unit_ended ending at intake"*) pass "the last line names the run and why" ;;
    *) fail "the last line names the run and why" "$LAST" ;;
esac
eq "nothing was changed, above it or below" "$before" "$(states)"
end --session scope-t1
eq "the same when it's the given run" "3 cannot-end scope-t1" "$RC ${LAST%%:*}"

echo "== koto refuses =="
fresh refused
tree
mkdir "$T/refused/bin"
cat >"$T/refused/bin/koto" <<EOF
#!/usr/bin/env bash
if [ "\$1 \$2" = "next scope-t1" ]; then
    echo '{"error":{"code":"integration_unavailable","details":[],"message":"the store is\\nlocked by another tick"}}'
    exit 1
fi
exec "$REAL_KOTO" "\$@"
EOF
chmod +x "$T/refused/bin/koto"
OUT=$(KOTO_BIN="$T/refused/bin/koto" bash "$S" --session deliver-t1 2>"$T/err")
RC=$?
eq "exits 1 with koto's message on the last line" \
    "1 cannot-end scope-t1: the store is locked by another tick" "$RC $(printf '%s\n' "$OUT" | tail -n 1)"
eq "the run above the refused one isn't ended" "open_request" "$(koto status deliver-t1 2>/dev/null | jq -r .current_state)"
end --session deliver-t1
eq "once koto takes it, a second go ends what's left" "0 $ALL_ENDED" "$RC $(states)"

# stand_in <name> <case arm>: a koto that answers as the arm says and passes
# every other call on, in $STAND_IN.
stand_in() {
    mkdir -p "$T/$1/bin" || exit 1
    STAND_IN="$T/$1/bin/koto"
    printf '#!/usr/bin/env bash\ncase "$*" in\n%s\nesac\nexec "%s" "$@"\n' "$2" "$REAL_KOTO" >"$STAND_IN"
    chmod +x "$STAND_IN"
}
fresh undecided
worker_run work-t1
stand_in undecided '    "decisions record work-t1 "*) echo "{\"error\":\"no decision today\"}"; exit 1 ;;'
OUT=$(KOTO_BIN="$STAND_IN" bash "$S" --session work-t1 2>"$T/err")
eq "a run whose decision koto refuses isn't moved" "1 cannot-end work-t1: no decision today work-t1=entry" "$? $OUT $(states)"
fresh unclosed
tree
stand_in unclosed '    "next brief-t1 "*) echo "{\"error\":{\"message\":\"no closing today\"}}"; exit 1 ;;'
OUT=$(KOTO_BIN="$STAND_IN" bash "$S" --session deliver-t1 2>"$T/err")
eq "a skill's session koto won't close stops it in koto's words" "1 cannot-end brief-t1: no closing today" \
    "$? $(printf '%s\n' "$OUT" | tail -n 1)"
fresh unwritten
deliver_run deliver-t1
REQ=$(koto request create --with-data '{"legs":[{"name":"decision","role":"decision","template":"skill-session.md","inputs":{}}]}' \
    --requested-by deliver-t1 --coordinator-of-record deliver-t1 2>/dev/null | jq -r '.request_id // empty')
must bash "$SKILL_SESSION" open decision t1 --koto-leg="$REQ:decision"
must koto session link decision-t1 --dispatched-by deliver-t1
stand_in unwritten '    "context add decision-t1 result/outcome") exit 1 ;;'
OUT=$(KOTO_BIN="$STAND_IN" bash "$S" --session deliver-t1 2>"$T/err")
eq "so does one whose outcome can't be written, saying so" \
    "1 cannot-end decision-t1: skill-session: could not write result/outcome into decision-t1" \
    "$? $(printf '%s\n' "$OUT" | tail -n 1)"
end --session no-such-run
eq "a run koto doesn't know" "1 cannot-end no-such-run: session 'no-such-run' does not exist" "$RC $LAST"

echo "== a result that doesn't reach its leg =="
# koto ends the run all the same, and says so only on stderr. The request's log
# is made unreadable once the script has read the hierarchy.
fresh unanswered
tree
request_log=$(find "$HOME/.koto/requests/$REQ" -type f -name '*.jsonl' | head -n 1)
[ -f "$request_log" ] || { echo "FAIL: fixture: no log for request $REQ"; exit 1; }
cp "$request_log" "$T/unanswered/kept" || exit 1
stand_in unanswered '    "next scope-t1 "*) echo "not a log" >"'"$request_log"'" ;;'
OUT=$(KOTO_BIN="$STAND_IN" bash "$S" --session deliver-t1 2>"$T/err")
RC=$?
LAST=$(printf '%s\n' "$OUT" | tail -n 1)
eq "exits 1, and the last line names the run" "1 cannot-end scope-t1" "$RC ${LAST%%:*}"
case "$LAST" in
    *"it ended, but its result didn't reach the request leg it answers: "*"leg result promotion skipped: "*) pass "and says what didn't happen, in koto's words" ;;
    *) fail "and says what didn't happen, in koto's words" "$LAST" ;;
esac
eq "koto's warning is on stderr too" 1 "$(grep -c '^end-unit-run: scope-t1: .*leg result promotion skipped: ' "$T/err")"
eq "the runs left are ended first" "$ALL_ENDED" "$(states)"
end --session deliver-t1
eq "a second go has nothing to end, and exits 0" "0 unit-ended deliver-t1" "$RC $OUT"
cp "$T/unanswered/kept" "$request_log" || exit 1
koto next scope-t1 --no-cleanup >/dev/null 2>&1
eq "once the request can be read, one more tick of the run answers the leg" '"unit-ended"' \
    "$(koto request get "$REQ" 2>/dev/null | jq -c '(.request // .).legs.scope.result.payload.outcome')"

# koto warns about a leg of an abandoned request too, but nobody waits on it.
fresh abandoned-leg
tree
must koto request abandon-request "$REQ" --rationale "not needed any more"
OUT=$(bash "$S" --session deliver-t1 2>"$T/err")
eq "an abandoned request leaves nobody waiting: exit 0" "0 unit-ended deliver-t1" \
    "$? $(printf '%s\n' "$OUT" | tail -n 1)"
eq "with every run ended" "$ALL_ENDED" "$(states)"

# koto can't say which leg a run that is over answers.
fresh unreadable-status
tree
stand_in unreadable-status '    "next scope-t1 "*) : >"'"$T/unreadable-status/ended"'" ;;
    "status scope-t1") [ ! -e "'"$T/unreadable-status/ended"'" ] || { echo "{\"error\":\"no such luck\"}"; exit 1; } ;;'
OUT=$(KOTO_BIN="$STAND_IN" bash "$S" --session deliver-t1 2>"$T/err")
eq "a run whose leg koto can't name is reported in koto's words" \
    "1 cannot-end scope-t1: it ended, but its result didn't reach the request leg it answers: koto cannot say which leg it answers: no such luck" \
    "$? $(printf '%s\n' "$OUT" | tail -n 1)"

# koto answers, but without the leg, or with nothing: neither is an answered leg.
fresh missing-leg
tree
stand_in missing-leg '    "request get "*) echo "{}"; exit 0 ;;'
OUT=$(KOTO_BIN="$STAND_IN" bash "$S" --session deliver-t1 2>"$T/err")
eq "a request koto shows without the leg isn't an answered leg" \
    "1 cannot-end scope-t1: it ended, but its result didn't reach the request leg it answers: leg $REQ:scope is still open, or koto does not show it" \
    "$? $(printf '%s\n' "$OUT" | tail -n 1)"
fresh empty-status
tree
stand_in empty-status '    "next scope-t1 "*) : >"'"$T/empty-status/ended"'" ;;
    "status scope-t1") [ ! -e "'"$T/empty-status/ended"'" ] || exit 0 ;;'
OUT=$(KOTO_BIN="$STAND_IN" bash "$S" --session deliver-t1 2>"$T/err")
eq "nor is one of a run whose status is empty" "1 cannot-end scope-t1" \
    "$? $(printf '%s\n' "$OUT" | tail -n 1 | cut -d: -f1)"

fresh unanswered-skill
deliver_run deliver-t1
REQ=$(koto request create --with-data '{"legs":[{"name":"decision","role":"decision","template":"skill-session.md","inputs":{}}]}' \
    --requested-by deliver-t1 --coordinator-of-record deliver-t1 2>/dev/null | jq -r '.request_id // empty')
must bash "$SKILL_SESSION" open decision t1 --koto-leg="$REQ:decision"
must koto session link decision-t1 --dispatched-by deliver-t1
request_log=$(find "$HOME/.koto/requests/$REQ" -type f -name '*.jsonl' | head -n 1)
[ -f "$request_log" ] || { echo "FAIL: fixture: no log for request $REQ"; exit 1; }
stand_in unanswered-skill '    "next decision-t1 "*) echo "not a log" >"'"$request_log"'" ;;'
OUT=$(KOTO_BIN="$STAND_IN" bash "$S" --session deliver-t1 2>"$T/err")
RC=$?
LAST=$(printf '%s\n' "$OUT" | tail -n 1)
case "$RC $LAST" in
    "1 cannot-end decision-t1: it ended, but its result didn't reach the request leg it answers: "*) pass "the same for a skill's session, whose close drops koto's warning" ;;
    *) fail "the same for a skill's session, whose close drops koto's warning" "$RC $LAST" ;;
esac
eq "with the run above it ended" "decision-t1=abandoned deliver-t1=unit_ended" "$(states)"

# skill_leg <fixture> <skill>: a deliver run with one session of <skill> below
# it that answers a leg. The request's log is in $request_log, a copy in $kept.
skill_leg() {
    fresh "$1"
    deliver_run deliver-t1
    REQ=$(koto request create \
        --with-data '{"legs":[{"name":"'"$2"'","role":"'"$2"'","template":"skill-session.md","inputs":{}}]}' \
        --requested-by deliver-t1 --coordinator-of-record deliver-t1 2>/dev/null | jq -r '.request_id // empty')
    must bash "$SKILL_SESSION" open "$2" t1 --koto-leg="$REQ:$2"
    must koto session link "$2-t1" --dispatched-by deliver-t1
    request_log=$(find "$HOME/.koto/requests/$REQ" -type f -name '*.jsonl' | head -n 1)
    [ -f "$request_log" ] || { echo "FAIL: fixture: no log for request $REQ"; exit 1; }
    kept="$T/$1/kept"
    cp "$request_log" "$kept" || exit 1
}
# leg_state <leg>: its disposition in the request.
leg_state() { koto request get "$REQ" 2>/dev/null | jq -r --arg l "$1" '(.request // .).legs[$l].disposition'; }

skill_leg unanswered-cancel explore
stand_in unanswered-cancel '    "cancel explore-t1") echo "not a log" >"'"$request_log"'" ;;'
OUT=$(KOTO_BIN="$STAND_IN" bash "$S" --session deliver-t1 2>"$T/err")
RC=$?
LAST=$(printf '%s\n' "$OUT" | tail -n 1)
case "$RC $LAST" in
    "1 cannot-end explore-t1: it ended, but its result didn't reach the request leg it answers: leg result promotion skipped: "*) pass "the same for a session that is cancelled, in koto's words" ;;
    *) fail "the same for a session that is cancelled, in koto's words" "$RC $LAST" ;;
esac
eq "it is cancelled, and the run above it ended" "deliver-t1=unit_ended explore-t1=(cancelled)" "$(states)"

# The call that ends the session fails although the session is over, and the
# result never reached the leg: the request can be read again by then.
ends_but_fails() {
    printf '    "%s"*) echo "not a log" >"%s"; "%s" "$@" >/dev/null 2>&1; cat "%s" >"%s"; echo "{\\"error\\":\\"cut off\\"}"; exit 1 ;;' \
        "$1" "$request_log" "$REAL_KOTO" "$kept" "$request_log"
}
skill_leg over-unclosed decision
stand_in over-unclosed "$(ends_but_fails 'next decision-t1 ')"
OUT=$(KOTO_BIN="$STAND_IN" bash "$S" --session deliver-t1 2>"$T/err")
eq "a close that fails on a session that is over still has its leg read" \
    "1 cannot-end decision-t1: it ended, but its result didn't reach the request leg it answers: leg $REQ:decision is still open, or koto does not show it" \
    "$? $(printf '%s\n' "$OUT" | tail -n 1)"
eq "the leg is open, the session over" "open decision-t1=abandoned deliver-t1=unit_ended" "$(leg_state decision) $(states)"

skill_leg over-uncancelled explore
stand_in over-uncancelled "$(ends_but_fails 'cancel explore-t1')"
OUT=$(KOTO_BIN="$STAND_IN" bash "$S" --session deliver-t1 2>"$T/err")
eq "and so does a cancel" \
    "1 cannot-end explore-t1: it ended, but its result didn't reach the request leg it answers: leg $REQ:explore is still open, or koto does not show it" \
    "$? $(printf '%s\n' "$OUT" | tail -n 1)"
eq "with the same left behind" "open deliver-t1=unit_ended explore-t1=(cancelled)" "$(leg_state explore) $(states)"

# The same for a workflow run: its leg is the one koto has it bound to, not a
# key in its context.
run_leg() {
    fresh "$1"
    tree
    request_log=$(find "$HOME/.koto/requests/$REQ" -type f -name '*.jsonl' | head -n 1)
    [ -f "$request_log" ] || { echo "FAIL: fixture: no log for request $REQ"; exit 1; }
    kept="$T/$1/kept"
    cp "$request_log" "$kept" || exit 1
}
run_leg over-unended
stand_in over-unended "$(ends_but_fails 'next scope-t1 ')"
OUT=$(KOTO_BIN="$STAND_IN" bash "$S" --session deliver-t1 2>"$T/err")
eq "and so does the directed transition of a run" \
    "1 cannot-end scope-t1: it ended, but its result didn't reach the request leg it answers: leg $REQ:scope is still open, or koto does not show it" \
    "$? $(printf '%s\n' "$OUT" | tail -n 1)"
eq "with every run ended and that leg open" "open $ALL_ENDED" "$(leg_state scope) $(states)"

# Someone else ends the run just before its decision is recorded, and that
# ending never reached the leg.
run_leg over-undecided
stand_in over-undecided "$(printf '    "decisions record scope-t1 "*) echo "not a log" >"%s"; "%s" next scope-t1 --no-cleanup --to unit_ended >/dev/null 2>&1; cat "%s" >"%s"; echo "{\\"error\\":\\"it is over\\"}"; exit 1 ;;' \
    "$request_log" "$REAL_KOTO" "$kept" "$request_log")"
OUT=$(KOTO_BIN="$STAND_IN" bash "$S" --session deliver-t1 2>"$T/err")
eq "and one that was over before its decision could be recorded" \
    "1 cannot-end scope-t1: it ended, but its result didn't reach the request leg it answers: leg $REQ:scope is still open, or koto does not show it" \
    "$? $(printf '%s\n' "$OUT" | tail -n 1)"
eq "with the same open" "open $ALL_ENDED" "$(leg_state scope) $(states)"

echo "== a session that isn't a worker's run =="
fresh not-a-worker
tree
must koto init brief-t1-crit-rs-011-1 --template "$REPO/koto-templates/doc-criteria/brief-rs-011.md" --parent brief-t1 \
    --var DOC=docs/briefs/BRIEF-t1.md --var COMMIT="$(git rev-parse HEAD)" --var PLUGIN_ROOT="$T/plugin"
before=$(states)
end --session brief-t1
eq "a skill's own session is refused when it's the one named" \
    "3 cannot-end brief-t1: it's a skill's own session, not a worker's run" "$RC $OUT"
end --session brief-t1-crit-rs-011-1
eq "so is a criteria grader" "3 cannot-end brief-t1-crit-rs-011-1: it's a criteria grader, not a worker's run" "$RC $OUT"
eq "nothing was changed, below it or in it" "$before" "$(states)"

echo "== what can't be read =="
fresh unread
tree
before=$(states)
header="$KOTO_SESSIONS_BASE/deliver-t1.step-1-2/koto-deliver-t1.step-1-2.state.jsonl"
cp "$header" "$T/unread/kept" || exit 1
echo 'not a header' >"$header"
end --session deliver-t1
eq "a session koto can't read stops it" "1 cannot-end deliver-t1: koto can't read deliver-t1.step-1-2" "$RC ${LAST%% (*}"
cp "$T/unread/kept" "$header" || exit 1
eq "with nothing changed" "$before" "$(states)"
stand_in unread '    "session list") "'"$REAL_KOTO"'" session list | jq "map(del(.execution_dir))"; exit ;;'
OUT=$(KOTO_BIN="$STAND_IN" bash "$S" --session deliver-t1 2>"$T/err")
eq "so does a run with no recorded checkout" "1 cannot-end deliver-t1: koto records no checkout for it" "$? $OUT"
eq "with nothing changed" "$before" "$(states)"
mv "$T/unread/instance/repo" "$T/unread/instance/moved" || exit 1
cd "$T/unread/instance" || exit 1
end --session deliver-t1
eq "and a checkout that is gone" "1 cannot-end brief-t1: its checkout $T/unread/instance/repo is gone, and koto moves a run only from there" "$RC $LAST"
eq "with nothing changed" "$before" "$(states)"
mv "$T/unread/instance/moved" "$T/unread/instance/repo" || exit 1
cd "$T/unread/instance/repo" || exit 1
worker_run some-old-run
echo 'not a header' >"$KOTO_SESSIONS_BASE/some-old-run/koto-some-old-run.state.jsonl"
end --session deliver-t1
eq "one that isn't this run's is named, and the run ends" "0 unit-ended deliver-t1 1" \
    "$RC $LAST $(grep -c "koto can't read this session.*: some-old-run (" "$T/err")"

echo "== outside the instance =="
fresh outside
tree
before=$(states)
instance "$T/outside/other"
cd "$T/outside/other/repo" || exit 1
end --session deliver-t1
eq "a run of another instance is refused" "1 cannot-end" "$RC ${LAST%% *}"
case "$LAST" in
    *"is outside the instance this was started in, $T/outside/other") pass "and the last line says which instance this is" ;;
    *) fail "and the last line says which instance this is" "$LAST" ;;
esac
eq "nothing was changed" "$before" "$(states)"
cd "$T/outside" || exit 1
end --session deliver-t1
eq "so is a start outside every instance" "1 cannot-end deliver-t1: not started inside a niwa instance" "$RC ${LAST%%: no .niwa*}"
eq "nothing was changed there either" "$before" "$(states)"
# A finished run is another instance's all the same.
cd "$T/outside/other/repo" || exit 1
worker_run over-there
must koto cancel over-there
cd "$T/outside/instance/repo" || exit 1
end --session over-there
eq "a finished run of another instance is refused too" "1 cannot-end over-there" "$RC ${LAST%%:*}"
# One run below lives in the other instance: all or nothing. It's joined by a
# link, since koto gives a lineage child its parent's checkout.
cd "$T/outside/other/repo" || exit 1
worker_run elsewhere
must koto session link elsewhere --dispatched-by deliver-t1
cd "$T/outside/instance/repo" || exit 1
before=$(states)
end --session deliver-t1
eq "a run below in another instance stops it" "1 cannot-end elsewhere" "$RC ${LAST%%:*}"
eq "with nothing changed" "$before" "$(states)"

echo "== usage =="
for args in "" "--session" "--session a --session b" "--run deliver-t1" "--session ../x"; do
    # shellcheck disable=SC2086
    end $args
    eq "[$args] exits 64" 64 "$RC"
done

# Out of the scratch checkout before the exit cleanup removes it.
cd "$REPO" || exit 1
echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
