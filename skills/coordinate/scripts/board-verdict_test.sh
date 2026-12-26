#!/usr/bin/env bash
# board-verdict_test.sh -- board-verdict.sh against a stand-in gh, one fixture
# per board criterion (testdata/board/cases/*.jq, each a change to the one
# passing board in base.jq).
#
# Each case's header says what it expects: `# expect: <verdict> [codes...]`
# (every code listed must appear among the reasons, and a verified board must
# have none), optional `# args:` (--repo acme/widgets always, and --pr 12
# unless the case names --pr or --sha),
# `# env:` and `# check:` (a jq expression the output must satisfy). Every
# output is also held to the contract: one JSON line, a verdict from the
# closed list, codes from the closed set, and verified only with no reasons
# and a 40-hex head. Beyond the cases: usage errors read nothing, the stand-in
# refuses a search form or a non-GET call, the jobs reads run at most six
# at once, the jobs listing (filter=all) is retried on a 5xx but never on a
# 4xx, each run's listing has its own bound (BOARD_RUN_SECS) and a run past it
# is named unread, and a green job GitHub lists no steps for is noted, its
# log never read. checks-read.sh, the manager's own read, is held to the
# board's answer on the later-run-* and cancelled-run-* fixtures, but for the
# one known to differ (#3392). Retry and timing tests write per-call stand-in files
# (<key>.rc.N, .err.N, .out.N, .sleep) into $GH_BOARD_DIR after bt_board, and
# run with GH_RETRY_DELAYS="0 0 0" so a retry waits for nothing.
#
# Needs bash and jq. Usage: bash skills/coordinate/scripts/board-verdict_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/suite-skip.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH"
T=$(mktemp -d "${TMPDIR:-/tmp}/board-verdict-test.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT
. "$HERE/testdata/board/helpers.sh"
bt_setup
BV="$PS/board-verdict.sh"

VERDICTS=" verified pending not-run unverified error:board-read error:pr-state error:deadline head error:head-moved "
CODES=" board-empty run-pending run-startup-failure run-conclusion job-pending job-conclusion job-no-runner job-no-succeeded-step job-not-run required-not-run required-missing required-pending required-conclusion merge-state-dirty merge-state-unknown head-moved read-failed required-set-unreadable required-unreadable deadline jobs-unread "

contract() { # contract <label> <output file>
    local f=$2 v c
    [ "$(wc -l < "$f" | tr -d ' ')" = 1 ] || { bad "$1: one line" "$(cat "$f")"; return 1; }
    v=$(jq -r .verdict "$f" 2>/dev/null) || { bad "$1: JSON" "$(cat "$f")"; return 1; }
    case "$VERDICTS" in *" $v "*) ;; *) bad "$1: verdict in the closed list" "$v"; return 1 ;; esac
    for c in $(jq -r '.reasons[]?.code' "$f"); do
        case "$CODES" in *" $c "*) ;; *) bad "$1: code in the closed set" "$c"; return 1 ;; esac
    done
    if [ "$v" = verified ]; then
        jq -e '.reasons == [] and (.head | test("^[0-9a-f]{40}$"))' "$f" >/dev/null || { bad "$1: verified has no reasons and a head" "$(cat "$f")"; return 1; }
    fi
    if [ "$v" != head ] && [ "$v" != error:head-moved ]; then
        jq -e 'has("reasons") and has("skipped") and has("superseded") and has("required") and has("counts") and has("notes") and has("merge_state")' "$f" >/dev/null \
            || { bad "$1: every contract field" "$(cat "$f")"; return 1; }
    fi
    return 0
}

echo "== one fixture per criterion =="
for cf in "$TD"/board/cases/*.jq; do
    name=$(basename "$cf" .jq)
    expect=$(sed -n 's/^# expect: //p' "$cf")
    args=$(sed -n 's/^# args: //p' "$cf")
    envs=$(sed -n 's/^# env: //p' "$cf")
    check=$(sed -n 's/^# check: //p' "$cf")
    case " $args " in *" --pr "*|*" --sha "*) ;; *) args="--pr 12 $args" ;; esac
    bt_board "$name" || { bad "$name: fixture builds"; continue; }
    rm -f "$GH_BOARD_DIR/calls"
    # shellcheck disable=SC2086
    env $envs bash "$BV" --repo acme/widgets $args > "$T/out" 2> "$T/err"
    rc=$?
    [ $rc -eq 0 ] || { bad "$name: exit 0" "rc=$rc $(cat "$T/err")"; continue; }
    contract "$name" "$T/out" || continue
    set -- $expect
    want=$1; shift
    got=$(jq -r .verdict "$T/out")
    [ "$got" = "$want" ] || { bad "$name: verdict" "want $want, got $got: $(cat "$T/out") $(cat "$T/err")"; continue; }
    missing=
    for c in "$@"; do
        jq -e --arg c "$c" 'any(.reasons[]; .code == $c)' "$T/out" >/dev/null || missing="$missing $c"
    done
    [ -z "$missing" ] || { bad "$name: reason codes" "missing$missing in $(cat "$T/out")"; continue; }
    if [ -n "$check" ]; then
        jq -e -L "$TD/board" "include \"lib\"; $check" "$T/out" >/dev/null || { bad "$name: check" "$check on $(cat "$T/out")"; continue; }
    fi
    if grep -Ev '^(api --method GET |api graphql |pr view )' "$GH_BOARD_DIR/calls" | grep -q .; then
        bad "$name: every read is GET or GraphQL" "$(cat "$GH_BOARD_DIR/calls")"; continue
    fi
    ok "$name: $got${1:+ ($*)}"
done

echo "== the manager's checks read agrees with the board on a head with later runs =="
# checks-read.sh over the same boards: the runs as GitHub lists them, and each
# job as the check run it reports (an unfinished run has one still going).
# verified is passed, unverified failed, pending open. One of these is known to
# differ and has both answers asserted: when the board's changes (#3392), its
# line here goes back to one answer.
board_gh() { # board_gh <out> <gh args>...: checks-read.sh's runner over $T/case.json
    local out=$1 route=${*: -1}
    case "$route" in
        */pulls/12) jq -n -L "$TD/board" 'include "lib"; {state: "open", merged_at: null, head: {sha: H}}' ;;
        */status\?*) echo '{"total_count": 0, "statuses": []}' ;;
        */check-runs\?*) jq '. as $b | [.runs.workflow_runs[] | .id as $r | .status as $s
            | (if $s == "completed" then ($b["jobs-\($r)"].jobs // [])[] else {id: ($r * 1000), name: "going", status: $s, conclusion: null} end)
            | {id, name, status, conclusion, completed_at: "2026-10-21T07:05:00Z", app: {slug: "github-actions"}, check_suite: {id: (5000 + $r)}, details_url: "https://github.com/acme/widgets/actions/runs/\($r)/job/\(.id)"}]
            | {total_count: length, check_runs: .}' "$T/case.json" ;;
        */actions/runs\?head_sha=*) jq '.runs | .workflow_runs |= map(.check_suite_id = 5000 + .id | .html_url = "x")' "$T/case.json" ;;
        *) echo "unexpected route: $route" >&2; return 1 ;;
    esac > "$out" 2> "$out.err"
}
. "$HERE/checks-read.sh"
CR_GH=board_gh
mkdir -p "$T/cr"
for cf in "$TD"/board/cases/later-run-*.jq "$TD"/board/cases/cancelled-run-*.jq; do
    name=$(basename "$cf" .jq)
    bt_board "$name" || { bad "$name: fixture builds"; continue; }
    case "$(bash "$BV" --repo acme/widgets --pr 12 2>/dev/null | jq -r .verdict)" in
        verified) want=passed ;; unverified) want=failed ;; pending) want=open ;; *) want="a verdict this read has" ;;
    esac
    if cr_read acme/widgets 12 "$T/cr"; then
        got=$(awk -F '\t' '{ print ($3 == "open" ? "open" : $4) }' "$T/cr/cr.row")
    else
        got="no read: $CR_DETAIL"
    fi
    if [ "$name" = later-run-cancelled-midway-then-skipped ]; then
        eq "$name: a known difference, #3392: the board says passed, the read failed" "passed failed" "$want $got"
        continue
    fi
    eq "$name: both say $want" "$want" "$got"
done

echo "== read order and scope =="
bt_board complete-board
rm -f "$GH_BOARD_DIR/calls"
bash "$BV" --repo acme/widgets --pr 12 > "$T/out" 2>/dev/null
eq "the ref is read last" "api --method GET repos/acme/widgets/git/ref/heads/feat/x" "$(tail -1 "$GH_BOARD_DIR/calls")"
grep -q 'actions/runs?head_sha=0123456789abcdef0123456789abcdef01234567&per_page=100 --paginate' "$GH_BOARD_DIR/calls" && ok "runs are read by head_sha with --paginate" || bad "runs are read by head_sha with --paginate" "$(cat "$GH_BOARD_DIR/calls")"
if grep 'actions/runs/101/jobs' "$GH_BOARD_DIR/calls" | grep -q 'filter=all'; then ok "shirabe#2524: jobs are listed with filter=all, every attempt"
else bad "shirabe#2524: jobs are listed with filter=all, every attempt" "$(cat "$GH_BOARD_DIR/calls")"; fi
grep 'api graphql' "$GH_BOARD_DIR/calls" | grep -q 'mutation' && bad "the snapshot is a query" || ok "the snapshot is a query"

bt_board queued-run
rm -f "$GH_BOARD_DIR/calls"
bash "$BV" --repo acme/widgets --pr 12 > /dev/null 2>&1
grep -q 'runs/102/jobs' "$GH_BOARD_DIR/calls" && bad "a pending run's jobs aren't read" || ok "a pending run's jobs aren't read"

bt_board checks-refused
rm -f "$GH_BOARD_DIR/calls"
bash "$BV" --repo acme/widgets --pr 12 > /dev/null 2>&1
eq "a refused rollup is read once, not retried" 1 "$(grep -c 'statusCheckRollup' "$GH_BOARD_DIR/calls")"
eq "then the pull request is read without the rollup" 1 "$(grep 'api graphql' "$GH_BOARD_DIR/calls" | grep -vc 'statusCheckRollup')"

echo "== at most six job reads at once =="
jq -n -L "$TD/board" 'include "lib";
    [range(201; 214)] as $ids
    | {snapshot: snapshot("CLEAN"; []), runs: runs([$ids[] | run(.; "completed"; "success"; 1)]),
       branch: {protected: false}, rules: [], files: [], ref: {object: {sha: H}},
       __sleep: ([$ids[] | {key: "jobs-\(.)", value: 1}] | from_entries)}
    + ([$ids[] | {key: "jobs-\(.)", value: jobs([job(. * 10; "j\(.)"; "success"; "r"; [step("success")])])}] | from_entries)' > "$T/par.json"
bt_materialize "$T/par.json" "$GH_BOARD_DIR"
: > "$GH_BOARD_DIR/conc"
bash "$BV" --repo acme/widgets --pr 12 > "$T/out" 2>"$T/err"
eq "thirteen runs verify" verified "$(jq -r .verdict "$T/out")"
MAX=$(awk '/^\+/ { n++; if (n > m) m = n } /^-/ { n-- } END { print m + 0 }' "$GH_BOARD_DIR/conc")
if [ "$MAX" -le 6 ] && [ "$MAX" -ge 2 ]; then ok "job reads ran in parallel, at most six at once ($MAX)"; else bad "job reads ran in parallel, at most six at once" "max $MAX"; fi

# jobs_calls <run>: how many times that run's jobs were listed.
jobs_calls() { grep -c "actions/runs/$1/jobs" "$GH_BOARD_DIR/calls"; }
# has <label> <jq expression>: the board's output satisfies it.
has() {
    if jq -e "$2" "$T/out" >/dev/null 2>&1; then ok "$1"; else bad "$1" "$2 on $(cat "$T/out") $(tail -5 "$T/err")"; fi
}

echo "== shirabe#2524: the jobs listing is retried on a 5xx, never on a 4xx =="
# The first two listings of run 101 fail with HTTP 502, the third answers.
bt_board complete-board
for i in 1 2; do
    : > "$GH_BOARD_DIR/jobs-101.out.$i"
    echo 1 > "$GH_BOARD_DIR/jobs-101.rc.$i"
    echo 'gh: Server Error (HTTP 502)' > "$GH_BOARD_DIR/jobs-101.err.$i"
done
GH_RETRY_DELAYS="0 0 0" bash "$BV" --repo acme/widgets --pr 12 > "$T/out" 2> "$T/err"
eq "shirabe#2524: a listing that fails twice with HTTP 502 is read a third time" 3 "$(jobs_calls 101)"
eq "shirabe#2524: and the third answer is read: the board verifies" verified "$(jq -r .verdict "$T/out" 2>/dev/null)"
eq "shirabe#2524: with both runs' jobs counted" 2 "$(jq -r .counts.jobs "$T/out" 2>/dev/null)"

# Every listing of run 101 fails with HTTP 502: four tries, then unread.
bt_board complete-board
rm -f "$GH_BOARD_DIR/jobs-101.out"
echo 1 > "$GH_BOARD_DIR/jobs-101.rc"
echo 'gh: Server Error (HTTP 502)' > "$GH_BOARD_DIR/jobs-101.err"
GH_RETRY_DELAYS="0 0 0" bash "$BV" --repo acme/widgets --pr 12 > "$T/out" 2> "$T/err"
eq "shirabe#2524: a listing that fails with HTTP 502 on every try is read four times" 4 "$(jobs_calls 101)"
contract "shirabe#2524: a listing that fails on every try" "$T/out" && ok "shirabe#2524: a listing that fails on every try keeps the contract"
eq "shirabe#2524: a listing that fails on every try reads error:board-read" error:board-read "$(jq -r .verdict "$T/out" 2>/dev/null)"
has "shirabe#2524: and names run 101 unread (jobs-unread)" 'any(.reasons[]; .code == "jobs-unread" and .run == 101 and .name == "wf-101")'
has "shirabe#2526: an unread run is no read-failed and ends nothing: run 102's job is still judged" \
    'all(.reasons[]; .code != "read-failed") and .counts.jobs == 1 and .counts.runs == 2'
eq "shirabe#2526: an unread run doesn't end the read: the ref is still read last" \
    "api --method GET repos/acme/widgets/git/ref/heads/feat/x" "$(tail -1 "$GH_BOARD_DIR/calls")"

# A 4xx is an answer, not a fault to wait out.
bt_board complete-board
rm -f "$GH_BOARD_DIR/jobs-101.out"
echo 1 > "$GH_BOARD_DIR/jobs-101.rc"
echo 'gh: Not Found (HTTP 404)' > "$GH_BOARD_DIR/jobs-101.err"
GH_RETRY_DELAYS="0 0 0" bash "$BV" --repo acme/widgets --pr 12 > "$T/out" 2> "$T/err"
eq "shirabe#2524: a listing that answers HTTP 404 is never retried" 1 "$(jobs_calls 101)"
has "shirabe#2524: a 404 leaves the run unread (jobs-unread), error:board-read" \
    '.verdict == "error:board-read" and any(.reasons[]; .code == "jobs-unread" and .run == 101)'

echo "== shirabe#2526: each run's listing has its own bound =="
# slow_board <out> <sleep-jq>: fourteen runs (201..214), each one job that
# passed, with the given __sleep map ($ids is the run ids).
slow_board() {
    jq -n -L "$TD/board" "include \"lib\";
        [range(201; 215)] as \$ids
        | {snapshot: snapshot(\"CLEAN\"; []), runs: runs([\$ids[] | run(.; \"completed\"; \"success\"; 1)]),
           branch: {protected: false}, rules: [], files: [], ref: {object: {sha: H}},
           __sleep: ($2)}
        + ([\$ids[] | {key: \"jobs-\\(.)\", value: jobs([job(. * 10; \"j\\(.)\"; \"success\"; \"r\"; [step(\"success\")])])}] | from_entries)" > "$1"
}
# One listing (run 207) sleeps past BOARD_RUN_SECS=2.
slow_board "$T/slow1.json" '{"jobs-207": 5}'
bt_materialize "$T/slow1.json" "$GH_BOARD_DIR"
BOARD_RUN_SECS=2 GH_RETRY_DELAYS="0 0 0" bash "$BV" --repo acme/widgets --pr 12 > "$T/out" 2> "$T/err"
contract "shirabe#2526: one listing past its bound" "$T/out" && ok "shirabe#2526: one listing past its bound keeps the contract"
eq "shirabe#2526: one listing past BOARD_RUN_SECS reads error:board-read" error:board-read "$(jq -r .verdict "$T/out" 2>/dev/null)"
has "shirabe#2526: and names that run, and only it, unread (jobs-unread)" '[.reasons[] | select(.code == "jobs-unread") | .run] == [207]'
eq "shirabe#2526: the other thirteen runs' jobs are read" 13 "$(jq -r .counts.jobs "$T/out" 2>/dev/null)"
has "shirabe#2526: one listing past its bound is no board-empty and no deadline" \
    'all(.reasons[]; .code != "board-empty" and .code != "deadline")'

# Every listing slow, inside a 12-second board: the jobs phase stops in time
# for the later reads, and every run is named unread.
slow_board "$T/slow14.json" '[$ids[] | {key: "jobs-\(.)", value: 5}] | from_entries'
bt_materialize "$T/slow14.json" "$GH_BOARD_DIR"
BOARD_DEADLINE_SECS=12 BOARD_RUN_SECS=2 GH_RETRY_DELAYS="0 0 0" bash "$BV" --repo acme/widgets --pr 12 > "$T/out" 2> "$T/err"
eq "shirabe#2526: every listing slow in a 12-second board reads error:board-read, not the deadline" error:board-read "$(jq -r .verdict "$T/out" 2>/dev/null)"
has "shirabe#2526: every run is named unread" '[.reasons[] | select(.code == "jobs-unread") | .run] | sort == [range(201; 215)]'
has "shirabe#2526: every listing slow is never board-empty" 'all(.reasons[]; .code != "board-empty" and .code != "deadline")'

echo "== shirabe#2526: fourteen runs, every listing read =="
jq -n -L "$TD/board" 'include "lib";
    [range(201; 215)] as $ids
    | {snapshot: snapshot("CLEAN"; []), runs: runs([$ids[] | run(.; "completed"; "success"; 1)]),
       branch: {protected: false}, rules: [], files: [], ref: {object: {sha: H}}}
    + ([$ids[] | {key: "jobs-\(.)", value: jobs([job(. * 10; "j\(.)"; "success"; "r"; [step("success")]),
                                               skipped_job(. * 10 + 1; "s\(.)")])}] | from_entries)' > "$T/many.json"
bt_materialize "$T/many.json" "$GH_BOARD_DIR"
GH_RETRY_DELAYS="0 0 0" bash "$BV" --repo acme/widgets --pr 12 > "$T/out" 2> "$T/err"
eq "shirabe#2526: fourteen runs of green and skipped jobs, every listing read, verify" verified "$(jq -r .verdict "$T/out" 2>/dev/null)"
has "shirabe#2526: and every job of the fourteen is read" '.counts.jobs == 28 and .counts.jobs_ran == 14 and .counts.runs == 14'

echo "== shirabe#2528: a green job with no steps listed =="
bt_board job-steps-unlisted
GH_RETRY_DELAYS="0 0 0" bash "$BV" --repo acme/widgets --pr 12 > "$T/out" 2> "$T/err"
eq "shirabe#2528: a green job GitHub lists no steps for verifies" verified "$(jq -r .verdict "$T/out" 2>/dev/null)"
has "shirabe#2528: with a steps-unlisted note naming the job" 'any(.notes[]; .code == "steps-unlisted" and .run == 101 and .job == 1001 and .name == "Unit Tests")'
if grep -q '/logs' "$GH_BOARD_DIR/calls"; then bad "shirabe#2528: its log is never read" "$(cat "$GH_BOARD_DIR/calls")"
else ok "shirabe#2528: its log is never read"; fi
bt_board job-steps-all-skipped
bash "$BV" --repo acme/widgets --pr 12 > "$T/out" 2> "$T/err"
has "shirabe#2528: a job whose listed steps were all skipped is still job-no-succeeded-step" \
    '.verdict == "unverified" and any(.reasons[]; .code == "job-no-succeeded-step")'

echo "== usage reads nothing =="
rm -f "$GH_BOARD_DIR/calls"
for a in "--repo acme/widgets" "--repo acme --pr 12" "--repo acme/widgets --pr 0" "--repo acme/widgets --pr 12 --sha $H --base main" \
         "--repo acme/widgets --sha abc --base main" "--repo acme/widgets --sha $H" "--repo acme/widgets --sha $H --base main --head-only" \
         "--repo ../x --pr 1" "--repo acme/widgets --pr 12 --bogus" "--repo acme/widgets --sha $H --base ../main"; do
    bash "$BV" $a > "$T/out" 2>/dev/null
    rc=$?
    if [ $rc -eq 2 ] && [ ! -s "$T/out" ]; then ok "usage: $a"; else bad "usage: $a" "rc=$rc out=$(cat "$T/out")"; fi
done
[ ! -s "$GH_BOARD_DIR/calls" ] && ok "no usage error reached gh" || bad "no usage error reached gh" "$(cat "$GH_BOARD_DIR/calls")"

echo "== the stand-in refuses what a check must never do =="
GH_BOARD_DIR="$GH_BOARD_DIR" gh search prs x >/dev/null 2>&1; eq "a search command exits 9" 9 $?
GH_BOARD_DIR="$GH_BOARD_DIR" gh api repos/acme/widgets/pulls/12/merge >/dev/null 2>&1; eq "a REST call without --method GET exits 9" 9 $?
GH_BOARD_DIR="$GH_BOARD_DIR" gh api graphql -f 'query=mutation { x }' >/dev/null 2>&1; eq "a GraphQL mutation exits 9" 9 $?

echo "== the scripts' own reads =="
for f in board-verdict.sh board-lib.sh state-common.sh dispatch-common.sh state-read.sh board-record.sh land-check.sh merge-confirm.sh merged-facts.sh land-merge.sh; do
    gh_calls=$(grep -n 'gh api' "$HERE/$f" | grep -v '^[0-9]*:#' | grep -v -- '--method GET' | grep -v 'api graphql')
    if grep -q . <<<"$gh_calls"; then
        bad "$f: every gh api call is --method GET or GraphQL" "$(grep -n 'gh api' "$HERE/$f" | grep -v -- '--method GET')"
    else ok "$f: every gh api call is --method GET or GraphQL"; fi
    f_code=$(grep -v '^ *#' "$HERE/$f")
    if grep -Eq 'gh pr merge|--method (POST|PATCH|PUT|DELETE)|mutation' <<<"$f_code"; then
        bad "$f: no write and no mutation"
    else ok "$f: no write and no mutation"; fi
done

echo
echo "board-verdict: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
