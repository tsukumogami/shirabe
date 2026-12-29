#!/usr/bin/env bash
# macos-floor-verdict_test.sh -- test harness for
# scripts/macos-floor-verdict.sh and scripts/macos-floor-report.sh.
#
# Usage: bash scripts/macos-floor-verdict_test.sh
#
# Each case runs a script against a stub gh, first on PATH, that serves a
# run's job list and attempt number from the files a case writes, and records
# every call and every issue write. Two job lists are recorded from real runs
# and kept under scripts/macos-floor-verdict/fixtures/, trimmed to the fields
# the rule reads: run 41874534268, in which three jobs never got a runner in
# two attempts, and run 46325385606, which was green. A third,
# unacquired-failure, is written by hand in the same shape: two jobs GitHub
# ended as failure without ever giving them a runner. The other cases build
# their job list a job at a time, so each reads as the record it tests.
# The last cases read the two workflows back: the floor job's timeout, which
# the rule's 90 minutes mirrors, the report job's step and permissions, and
# the path filter and step that run this harness on a pull request.
# Requires jq, like the scripts.
#
# Exit codes:
#   0 -- all cases pass
#   1 -- one or more cases failed

set -uo pipefail

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
VERDICT="$SCRIPT_DIR/macos-floor-verdict.sh"
REPORT="$SCRIPT_DIR/macos-floor-report.sh"
FIXTURES="$SCRIPT_DIR/macos-floor-verdict/fixtures"
WORKFLOWS="$SCRIPT_DIR/../.github/workflows"
TITLE="CI: the macOS floor run is red"

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

T=$(mktemp -d "${TMPDIR:-/tmp}/macos-floor-verdict-test.XXXXXX") || exit 1
cleanup() { [ -n "${T:-}" ] && rm -rf "$T"; return 0; }
trap cleanup EXIT

# The scripts wait 2, 5 and 10 seconds between retries of a 5xx; not here.
export GH_RETRY_DELAYS="0 0 0"

mkdir "$T/bin" || exit 1
cat >"$T/bin/gh" <<'EOF'
#!/usr/bin/env bash
# The stub gh: answers the calls the verdict and report scripts make from the
# files under $STUB_DIR, and records each call and each issue write. --jq is
# applied with the real jq. Anything else, a write through `gh api` included,
# is unhandled and fails.
printf '%s\n' "$*" >>"$STUB_DIR/calls"
jqf=""
filter=""
bodyfile=""
path=""
method=GET
prev=""
for a in "$@"; do
    [ "$prev" = "--jq" ] && jqf=$a
    [ "$prev" = "--body-file" ] && bodyfile=$a
    [ "$prev" = "-X" ] && method=$a
    [ "$prev" = "-f" ] && case "$a" in filter=*) filter=${a#filter=} ;; esac
    case "$a" in repos/*) path=$a ;; esac
    prev=$a
done
out() { if [ -n "$jqf" ]; then jq -r "$jqf"; else cat; fi; }
fails() { # fails <key>: refuse the call when the case asked for it
    if [ -f "$STUB_DIR/fail-$1" ]; then echo "gh: stub refusal (HTTP 500)" >&2; exit 1; fi
}
case "$1 $method $path" in
    "api GET repos/"*"/actions/runs/"*"/jobs")
        fails jobs
        # GitHub's latest-attempt view of some runs answers 502 every time;
        # the stored jobs are the filter=all view, every attempt's.
        if [ "$filter" = latest ] && [ -f "$STUB_DIR/fail-latest" ]; then
            echo "gh: Server Error (HTTP 502)" >&2; exit 1
        fi
        # jobs-502 holds how many more reads answer 502 before one answers.
        if [ -f "$STUB_DIR/jobs-502" ] && [ "$(cat "$STUB_DIR/jobs-502")" -gt 0 ]; then
            echo $(( $(cat "$STUB_DIR/jobs-502") - 1 )) >"$STUB_DIR/jobs-502"
            echo "gh: Server Error (HTTP 502)" >&2; exit 1
        fi
        id=${path%/jobs}; id=${id##*/}
        [ -f "$STUB_DIR/runs/$id/jobs" ] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
        jq -s '{total_count: length, jobs: .}' "$STUB_DIR/runs/$id/jobs" | out ;;
    "api GET repos/"*"/check-runs/"*"/annotations")
        fails annotations
        id=${path%/annotations}; id=${id##*/}
        if [ -f "$STUB_DIR/annotations/$id" ]; then
            jq -s '.' "$STUB_DIR/annotations/$id" | out
        else
            echo '[]' | out
        fi ;;
    "api GET repos/"*"/actions/runs/"*)
        fails run
        id=${path##*/}
        [ -f "$STUB_DIR/runs/$id/attempt" ] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
        jq -n --argjson a "$(cat "$STUB_DIR/runs/$id/attempt")" '{run_attempt: $a}' | out ;;
    "issue GET ")
        case "$2" in
            list)
                fails issues
                jq -s '.' "$STUB_DIR/issues" ;;
            comment)
                fails comment
                echo "$3" >>"$STUB_DIR/commented-on"
                cat "$bodyfile" >>"$STUB_DIR/commented" ;;
            create)
                fails create
                echo "$*" >>"$STUB_DIR/created-args"
                cat "$bodyfile" >>"$STUB_DIR/created"
                echo "https://github.com/owner/repo/issues/50" ;;
            *) echo "gh stub: unhandled: $*" >&2; exit 1 ;;
        esac ;;
    *) echo "gh stub: unhandled: $*" >&2; exit 1 ;;
esac
exit 0
EOF
chmod +x "$T/bin/gh" || exit 1

N=0
CASE=""
fresh() { # a new stub directory in $CASE, with no runs and no open issues
    N=$((N + 1))
    CASE="$T/case$N"
    mkdir -p "$CASE/runs" && : >"$CASE/issues"
}

load() { # load <fixture> <run id>: a recorded run, served under its own id
    mkdir "$CASE/runs/$2" || return 1
    jq -c '.jobs[]' "$FIXTURES/$1/jobs.json" >"$CASE/runs/$2/jobs" || return 1
    jq -r '.run_attempt' "$FIXTURES/$1/run.json" >"$CASE/runs/$2/attempt"
}

RUN_ID=""
build() { # build <run id> [attempt] [suites conclusion]: a run with its
    # suites job and no floor job yet
    RUN_ID=$1
    mkdir "$CASE/runs/$1" || return 1
    echo "${2:-1}" >"$CASE/runs/$1/attempt"
    : >"$CASE/runs/$1/jobs"
    record suites "${3:-success}" "GitHub Actions 1" 1
}

JOB_N=0
record() { # record <job name> <conclusion> <runner> <minutes> [attempt]: one
    # job as the API lists it, with the next job id, in attempt 1 unless
    # given. A conclusion of null is a job that hasn't finished.
    JOB_N=$((JOB_N + 1))
    jq -n -c --arg name "$1" --arg conclusion "$2" --arg runner "$3" --argjson minutes "$4" \
        --argjson id "$JOB_N" --argjson attempt "${5:-1}" '
        1793786400 as $start
        | {id: $id, name: $name, runner_name: $runner, run_attempt: $attempt,
           started_at: ($start | todate)}
        + (if $conclusion == "null"
           then {status: "in_progress", conclusion: null, completed_at: null}
           else {status: "completed", conclusion: $conclusion,
                 completed_at: ($start + $minutes * 60 | todate)} end)' >>"$CASE/runs/$RUN_ID/jobs"
}

suite() { # suite <name> <conclusion> [runner] [minutes]: one floor job of
    # the run being built, by default one that got a runner and ran 5 minutes
    local runner="GitHub Actions 2"
    [ "$#" -ge 3 ] && runner=$3
    record "macOS floor: $1" "$2" "$runner" "${4:-5}"
}

folded() { # folded <conclusion> [runner] [minutes]: the run's folded job
    local runner="GitHub Actions 3"
    [ "$#" -ge 2 ] && runner=$2
    record "macOS floor (folded)" "$1" "$runner" "${3:-5}"
}

annotate() { # annotate <job name> <level> <title> [message]: an annotation
    # on the last job of the run being built with that name
    local id
    id=$(jq -r -s --arg n "$1" '[.[] | select(.name == $n)] | last | .id' "$CASE/runs/$RUN_ID/jobs")
    mkdir -p "$CASE/annotations"
    jq -n -c --arg l "$2" --arg t "$3" --arg m "${4:-}" \
        '{annotation_level: $l, title: $t, message: $m}' >>"$CASE/annotations/$id"
}

fold_list() { # fold_list <suites>: the suites job's notice naming the folded suites
    annotate suites notice "macOS floor: folded" "$1"
}

issue() { # issue <number> [title]: an open issue the listing returns
    jq -n -c --argjson n "$1" --arg t "${2:-$TITLE}" '{number: $n, title: $t}' >>"$CASE/issues"
}

RC=0
OUT=""
ERR=""
verdict() { # verdict <run id> [VAR=value...]: the verdict script over $CASE
    local id=$1; shift
    RC=0
    OUT=$(env PATH="$T/bin:$PATH" STUB_DIR="$CASE" GITHUB_REPOSITORY=owner/repo \
        "$@" bash "$VERDICT" "$id" 2>"$CASE/stderr") || RC=$?
    ERR=$(cat "$CASE/stderr")
}
report() { # report <run id> [VAR=value...]: the report script over $CASE
    local id=$1; shift
    RC=0
    OUT=$(env PATH="$T/bin:$PATH" STUB_DIR="$CASE" GITHUB_REPOSITORY=owner/repo \
        GITHUB_RUN_ID="$id" GITHUB_SERVER_URL=https://github.com GITHUB_EVENT_NAME=schedule \
        TRACKING_TITLE="$TITLE" SUITES_RESULT=success RUN_REF=main RUN_SHA=abc123 \
        "$@" bash "$REPORT" 2>&1) || RC=$?
}
is() { # is <four lines>: the verdict script printed exactly these
    [ "$OUT" = "$1" ]
}
none() { # none <file...>: none of the writes happened
    local f
    for f in "$@"; do [ -f "$CASE/$f" ] && return 1; done
    return 0
}
count() { # count <file>: how many lines the write recorded
    if [ -f "$CASE/$1" ]; then wc -l <"$CASE/$1" | tr -d ' '; else echo 0; fi
}
before() { # before <file> <first> <second>: the line holding <first> comes
    # before the line holding <second>, and both are there
    local a b
    a=$(grep -m1 -nF -- "$2" "$1" | cut -d: -f1)
    b=$(grep -m1 -nF -- "$3" "$1" | cut -d: -f1)
    [ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ]
}
show() { # show <label>: print what the script printed, indented
    printf '  %s\n' "$1"
    printf '%s\n' "$OUT" | sed 's/^/    /'
}

LOST=41874534268
GREEN=46325385606

# --- The verdict script ---

fresh
load "lost-runners-$LOST" "$LOST"
verdict "$LOST"
show "run $LOST, verdict:"
if [ "$RC" -eq 0 ] && is "verdict=none
failed=
not_run=coordinate-reconcile plan review-packet
attempt=2"; then
    pass "run $LOST, jobs lost in two attempts: verdict=none, failed= empty, the lost suites under not_run=, attempt=2"
else
    fail "run $LOST (rc=$RC): $OUT $ERR"
fi

if grep -q -- "api --paginate -X GET repos/owner/repo/actions/runs/$LOST/jobs -f filter=all" "$CASE/calls" \
    && ! grep -q -- "filter=latest" "$CASE/calls" \
    && ! grep -qE -- "-X (POST|PATCH|PUT|DELETE)|^issue " "$CASE/calls"; then
    pass "the job list is read with filter=all, every page, and nothing is written"
else
    fail "calls: $(cat "$CASE/calls")"
fi

# A run whose latest-attempt view answers 502 every time, re-run once: the
# filter=all read lists both attempts, and each job counts by its latest.
fresh
build 610 2
record "macOS floor: alpha" failure "GitHub Actions 2" 5 1
record "macOS floor: beta" success "GitHub Actions 3" 5 1
record "macOS floor: alpha" success "GitHub Actions 4" 5 2
record "macOS floor: beta" success "GitHub Actions 3" 5 2
: >"$CASE/fail-latest"
verdict 610
show "run 610, two attempts, latest view 502s:"
if [ "$RC" -eq 0 ] && is "verdict=green
failed=
not_run=
attempt=2"; then
    pass "two attempts read through filter=all: a suite that failed in attempt 1 and passed in attempt 2 counts as passed"
else
    fail "run 610 (rc=$RC): $OUT $ERR"
fi

# GitHub's jobs listings answer 502 now and then: two 502s and then an
# answer is a read; a 502 on every try is a failed read.
fresh
build 611
suite alpha success
echo 2 >"$CASE/jobs-502"
verdict 611
if [ "$RC" -eq 0 ] && is "verdict=green
failed=
not_run=
attempt=1" && [ "$(grep -c 'actions/runs/611/jobs' "$CASE/calls")" = 3 ]; then
    pass "a jobs read that answers 502 twice and then answers is read on the third try"
else
    fail "run 611 (rc=$RC): $OUT $ERR"
fi

fresh
build 612
suite alpha success
echo 99 >"$CASE/jobs-502"
verdict 612
if [ "$RC" -eq 2 ] && grep -qF "could not list the jobs of run 612" <<<"$ERR" \
    && [ "$(grep -c 'actions/runs/612/jobs' "$CASE/calls")" = 4 ]; then
    pass "a jobs read that answers 502 on every try fails after three retries"
else
    fail "run 612 (rc=$RC): $OUT $ERR"
fi

fresh
build 613
suite alpha success
rm -rf "$CASE/runs/613/jobs"
verdict 613
if [ "$RC" -eq 2 ] && [ "$(grep -c 'actions/runs/613/jobs' "$CASE/calls")" = 1 ]; then
    pass "a jobs read that answers 404 is not retried"
else
    fail "run 613 (rc=$RC): $OUT $ERR"
fi

fresh
load "green-$GREEN" "$GREEN"
verdict "$GREEN"
if [ "$RC" -eq 0 ] && is "verdict=green
failed=
not_run=
attempt=1"; then
    pass "the recorded green run: verdict=green, failed= and not_run= empty"
else
    fail "green run (rc=$RC): $OUT $ERR"
fi

fresh
load unacquired-failure 9
verdict 9
if [ "$RC" -eq 0 ] && is "verdict=none
failed=
not_run=plan scope
attempt=1"; then
    pass "a job ended as failure with no runner (null or empty runner_name) never ran: it is under not_run=, never failed="
else
    fail "unacquired failure (rc=$RC): $OUT $ERR"
fi

fresh
build 10
suite comp success
suite plan failure
suite scope success
verdict 10
show "a failed suite, verdict:"
if [ "$RC" -eq 0 ] && is "verdict=red
failed=plan
not_run=
attempt=1"; then
    pass "one failed suite and none not run: verdict=red with the suite under failed="
else
    fail "failed suite (rc=$RC): $OUT $ERR"
fi

fresh
build 11
suite comp success
suite plan failure
suite scope cancelled ""
verdict 11
if [ "$RC" -eq 0 ] && is "verdict=none
failed=plan
not_run=scope
attempt=1"; then
    pass "a failed suite beside a lost one: verdict=none, the failed suite still under failed=, the lost one under not_run="
else
    fail "failed beside lost (rc=$RC): $OUT $ERR"
fi

fresh
build 12
suite comp success
suite plan timed_out "GitHub Actions 2" 90
verdict 12
if [ "$RC" -eq 0 ] && is "verdict=red
failed=plan
not_run=
attempt=1"; then
    pass "a job that ended timed_out is failed, and alone it makes the run red"
else
    fail "timed_out (rc=$RC): $OUT $ERR"
fi

fresh
build 13
suite comp success
suite plan cancelled "GitHub Actions 2" 90
verdict 13
if [ "$RC" -eq 0 ] && is "verdict=red
failed=plan
not_run=
attempt=1"; then
    pass "a job cancelled on a runner after 90 minutes is failed, and alone it makes the run red"
else
    fail "cancelled at 90 minutes (rc=$RC): $OUT $ERR"
fi

fresh
build 14
suite comp success
suite plan cancelled "GitHub Actions 2" 89
verdict 14
if [ "$RC" -eq 0 ] && is "verdict=none
failed=
not_run=plan
attempt=1"; then
    pass "the same job cancelled at 89 minutes is not run"
else
    fail "cancelled at 89 minutes (rc=$RC): $OUT $ERR"
fi

fresh
build 15
suite comp success
suite plan cancelled "" 90
verdict 15
if [ "$RC" -eq 0 ] && is "verdict=none
failed=
not_run=plan
attempt=1"; then
    pass "the same job cancelled at 90 minutes with no runner is not run"
else
    fail "cancelled, no runner (rc=$RC): $OUT $ERR"
fi

fresh
build 16
suite comp success
suite plan skipped ""
suite scope null
verdict 16
if [ "$RC" -eq 0 ] && is "verdict=none
failed=
not_run=plan scope
attempt=1"; then
    pass "a skipped job and an unfinished one are not run"
else
    fail "skipped and unfinished (rc=$RC): $OUT $ERR"
fi

fresh
build 17 3
suite comp success
suite plan success
verdict 17
if [ "$RC" -eq 0 ] && is "verdict=green
failed=
not_run=
attempt=3"; then
    pass "attempt= is the run's own attempt number"
else
    fail "attempt (rc=$RC): $OUT $ERR"
fi

fresh
build 18 1 failure
verdict 18
if [ "$RC" -eq 0 ] && is "verdict=none
failed=
not_run=
attempt=1"; then
    pass "a run whose suites job failed, with no suite listed, is not green"
else
    fail "suites job failed (rc=$RC): $OUT $ERR"
fi

fresh
build 19
verdict 19
if [ "$RC" -eq 0 ] && is "verdict=none
failed=
not_run=
attempt=1"; then
    pass "a run with no suite job at all is not green"
else
    fail "no suite (rc=$RC): $OUT $ERR"
fi

# --- The folded job ---
# The suites that take under two minutes run in one job. The suites job's
# notice lists them; the folded job's one failed-suites error annotation
# names the ones that failed.

fresh
build 40
suite plan success
folded success
fold_list "comp explore"
verdict 40
if [ "$RC" -eq 0 ] && is "verdict=green
failed=
not_run=
attempt=1" && [ "$(grep -c '/annotations' "$CASE/calls")" -eq 1 ]; then
    pass "a passed folded job passes every suite the suites job's notice lists, reading no annotation of its own"
else
    fail "folded passed (rc=$RC): $OUT $ERR $(cat "$CASE/calls")"
fi

fresh
build 41
suite plan success
folded failure
fold_list "comp explore release skill-session"
annotate "macOS floor (folded)" failure "bash 3.2 floor: failed suites" "explore skill-session"
annotate "macOS floor (folded)" warning "bash 3.2 floor: failed suites" "comp"
annotate "macOS floor (folded)" failure "Process completed with exit code 1." "release"
verdict 41
show "a folded job with two failed suites, verdict:"
if [ "$RC" -eq 0 ] && is "verdict=red
failed=explore skill-session
not_run=
attempt=1"; then
    pass "a failed folded job fails the suites its failed-suites error annotation names, and passes the others"
else
    fail "folded, two failed (rc=$RC): $OUT $ERR"
fi

fresh
build 42
suite plan success
folded failure
fold_list "comp explore"
annotate "macOS floor (folded)" failure "some other error"
verdict 42
if [ "$RC" -eq 0 ] && is "verdict=red
failed=comp explore
not_run=
attempt=1"; then
    pass "a failed folded job with no annotation naming one of its suites (its setup failed) fails them all"
else
    fail "folded, setup failed (rc=$RC): $OUT $ERR"
fi

fresh
build 43
suite plan success
folded timed_out "GitHub Actions 3" 90
fold_list "comp explore"
verdict 43
if [ "$RC" -eq 0 ] && is "verdict=red
failed=comp explore
not_run=
attempt=1"; then
    pass "a folded job that timed out fails all its suites"
else
    fail "folded, timed out (rc=$RC): $OUT $ERR"
fi

fresh
build 44
suite plan failure
folded cancelled ""
fold_list "comp explore"
verdict 44
if [ "$RC" -eq 0 ] && is "verdict=none
failed=plan
not_run=comp explore
attempt=1"; then
    pass "a folded job that never got a runner leaves all its suites not run"
else
    fail "folded, no runner (rc=$RC): $OUT $ERR"
fi

fresh
build 45
suite plan success
folded success
verdict 45
if [ "$RC" -eq 0 ] && is "verdict=green
failed=
not_run=
attempt=1"; then
    pass "with no list from the suites job, a passed folded job counts as one passed suite"
else
    fail "folded, no list (rc=$RC): $OUT $ERR"
fi

fresh
build 46
suite plan success
folded failure
verdict 46
if [ "$RC" -eq 0 ] && is "verdict=red
failed=folded
not_run=
attempt=1"; then
    pass "  ... and a failed one as one failed suite named folded"
else
    fail "folded failed, no list (rc=$RC): $OUT $ERR"
fi

fresh
build 47
suite plan success
folded skipped ""
verdict 47
if [ "$RC" -eq 0 ] && is "verdict=green
failed=
not_run=
attempt=1"; then
    pass "a folded job skipped with no list folds nothing and doesn't hold the verdict"
else
    fail "folded skipped (rc=$RC): $OUT $ERR"
fi

fresh
build 48
suite plan success
folded failure
fold_list "comp"
: >"$CASE/fail-annotations"
verdict 48
if [ "$RC" -eq 2 ] && [ -z "$OUT" ] && grep -qF "could not read the annotations" <<<"$ERR"; then
    pass "a refused annotations read exits 2 and prints no verdict"
else
    fail "refused annotations (rc=$RC): $OUT $ERR"
fi

fresh
build 49
suite plan success
folded failure
fold_list "comp explore"
annotate "macOS floor (folded)" failure "bash 3.2 floor: failed suites" "comp"
issue 7
report 49
if [ "$RC" -eq 0 ] && [ "$(count commented-on)" -eq 1 ] \
    && grep -qF -- '- `comp`' "$CASE/commented" && ! grep -qF -- '- `explore`' "$CASE/commented"; then
    pass "the report names a failed folded suite, and not the folded suites that passed"
else
    fail "report, folded failed (rc=$RC): $OUT $(cat "$CASE/commented" 2>/dev/null)"
fi

# --- A sliced suite ---
# coordinate runs in four slices, each a job of its own; the suites job's
# notice names it.

slices() { # slices <conclusion of slice 3> [runner] [minutes]: four slices,
    # the third as given; "absent" leaves it out of the list
    local i runner="GitHub Actions 2"
    [ "$#" -ge 2 ] && runner=$2
    annotate suites notice "macOS floor: sliced" "coordinate"
    for i in 1 2 4; do suite "coordinate ($i/4)" success; done
    [ "$1" = absent ] || suite "coordinate (3/4)" "$1" "$runner" "${3:-5}"
}
slice_case() { # slice_case <label> <verdict> <failed> <not run>: the run just
    # built, read by the verdict script
    verdict "$RUN_ID"
    if [ "$RC" -eq 0 ] && is "verdict=$2
failed=$3
not_run=$4
attempt=1"; then
        pass "$1"
    else
        fail "$1 (rc=$RC): $OUT $ERR"
    fi
}

fresh; build 60; suite plan success; slices success
slice_case "four passed slices are one passed suite" green "" ""
fresh; build 61; suite plan success; slices failure
slice_case "one failed slice beside three passed ones fails the suite" red coordinate ""
fresh; build 62; suite plan success; slices cancelled "GitHub Actions 2" 30
slice_case "one slice cancelled before its time limit leaves the suite not run" none "" coordinate
fresh; build 63; suite plan success; slices cancelled "GitHub Actions 2" 90
slice_case "one slice stopped at the time limit, which GitHub ends as cancelled, fails the suite" red coordinate ""
fresh; build 64; suite plan success; slices skipped ""
slice_case "one skipped slice leaves the suite not run" none "" coordinate
fresh; build 65; suite plan success; slices cancelled ""
slice_case "one slice that never got a runner leaves the suite not run" none "" coordinate
fresh; build 66; suite plan success; slices null ""
slice_case "one slice that never started, still unfinished, leaves the suite not run" none "" coordinate
fresh; build 67; suite plan success; slices absent
slice_case "one slice missing from the run's job list leaves the suite not run" none "" coordinate

fresh; build 68; suite plan success
annotate suites notice "macOS floor: sliced" "coordinate"
slice_case "with no slice in the job list at all, the suite is not run" none "" coordinate
for concl in skipped cancelled; do
    fresh; build 69; suite plan success
    annotate suites notice "macOS floor: sliced" "coordinate"
    suite 'coordinate (${{ matrix.slice }}/4)' "$concl" ""
    slice_case "the one unexpanded entry of a slice matrix GitHub $concl leaves the suite not run" none "" coordinate
done

# --- A matrix job's unexpanded entry, left by an attempt that ended early ---
# When the suites job fails or is cancelled, GitHub lists each matrix job once,
# under its unexpanded name. A re-run lists the real jobs under other names, so
# the entry stays in the filter=all listing. It counts for nothing only once a
# later attempt set the same matrix up, so that its jobs are listed by name. A
# job set up there and then skipped still counts, as not run under its own name.

RAW_FLOOR='macOS floor: ${{ matrix.suite }}'
RAW_SLICES='macOS floor: coordinate (${{ matrix.slice }}/4)'

ran() { # ran <attempt> <conclusion> <suite>...: jobs of the run being built
    # that got a runner in that attempt, for <attempt> * 5 minutes
    local attempt=$1 concl=$2 s; shift 2
    for s in "$@"; do record "macOS floor: $s" "$concl" "GitHub Actions 2" $((attempt * 5)) "$attempt"; done
}
ran_slices() { # ran_slices <attempt> [conclusion of slice 3]
    ran "$1" success "coordinate (1/4)" "coordinate (2/4)"
    ran "$1" "${2:-success}" "coordinate (3/4)"
    ran "$1" success "coordinate (4/4)"
}
leftover_case() { # leftover_case <label> <verdict> <failed> <not run>
    # <attempt>: the run just built, read by the verdict script
    verdict "$RUN_ID"
    if [ "$RC" -eq 0 ] && is "verdict=$2
failed=$3
not_run=$4
attempt=$5"; then
        pass "$1"
    else
        fail "$1 (rc=$RC): $OUT $ERR"
    fi
}

for concl in skipped cancelled; do
    fresh; build 700 2 failure; record "$RAW_FLOOR" "$concl" "" 0
    record suites success "GitHub Actions 1" 1 2; ran 2 success plan scope
    leftover_case "the floor matrix's unexpanded entry, $concl in attempt 1, counts for nothing once attempt 2 ran its suites" green "" "" 2
    fresh; build 701 2 failure; record "$RAW_SLICES" "$concl" "" 0
    record suites success "GitHub Actions 1" 1 2; ran 2 success plan; ran_slices 2
    leftover_case "the slices' unexpanded entry, $concl in attempt 1, counts for nothing once attempt 2 ran four slices" green "" "" 2
    fresh; build 702 2 failure; record "$RAW_FLOOR" "$concl" "" 0; record "$RAW_SLICES" "$concl" "" 0
    record "macOS floor (folded)" "$concl" "" 0
    record suites success "GitHub Actions 1" 1 2
    annotate suites notice "macOS floor: folded" "comp release"
    annotate suites notice "macOS floor: sliced" "coordinate"
    ran 2 success plan; ran_slices 2; record "macOS floor (folded)" success "GitHub Actions 3" 5 2
    leftover_case "both unexpanded entries and the folded job, $concl in attempt 1: the re-run's results are the run's" green "" "" 2
done

# Never set up in any attempt.
fresh; build 703 2; record "$RAW_FLOOR" cancelled "" 0; record "$RAW_FLOOR" cancelled "" 0 2; ran 2 success "coordinate-reconcile (1/1)"
leftover_case "a floor matrix no attempt expanded is not run" none "" '${{ matrix.suite }}' 2
fresh; build 704 2; ran 1 success plan; record "$RAW_SLICES" cancelled "" 0; record "$RAW_SLICES" cancelled "" 0 2
leftover_case "a slice matrix no attempt expanded leaves its suite not run" none "" coordinate 2
fresh; build 705 2 failure; record "$RAW_FLOOR" skipped "" 0; record "$RAW_SLICES" skipped "" 0
record suites failure "GitHub Actions 1" 1 2; record "$RAW_FLOOR" skipped "" 0 2; record "$RAW_SLICES" skipped "" 0 2
leftover_case "a run whose suites job failed in both attempts ran nothing" none "" '${{ matrix.suite }} coordinate' 2

# The leftover hides no failure.
fresh; build 706 3 failure; record "$RAW_FLOOR" skipped "" 0; record "$RAW_SLICES" skipped "" 0
record suites success "GitHub Actions 1" 1 2; ran 2 failure plan; ran 2 success scope; ran_slices 2 failure
record suites success "GitHub Actions 1" 1 3; ran 3 failure plan; ran 3 success scope; ran_slices 3 failure
leftover_case "a suite and a slice that failed in both attempts that ran them are failed, leftovers or not" red "coordinate plan" "" 3
fresh; build 707 2; ran 1 success plan; ran_slices 1 failure
record suites success "GitHub Actions 1" 1 2; ran 2 success plan; record "$RAW_SLICES" cancelled "" 0 2
leftover_case "a slice that failed in attempt 1 stays failed when attempt 2 ended before the slices were set up" red coordinate "" 2

# The other direction: the unexpanded entry is the newest word on its matrix.
fresh; build 708 2; ran 1 success plan scope; ran_slices 1
record suites success "GitHub Actions 1" 1 2; record "$RAW_FLOOR" cancelled "" 0 2; ran_slices 2
leftover_case "suites that passed in attempt 1 don't stand in for a floor matrix attempt 2 never expanded" none "" '${{ matrix.suite }}' 2
fresh; build 709 2; ran 1 success plan; ran_slices 1
record suites success "GitHub Actions 1" 1 2; ran 2 success plan; record "$RAW_SLICES" cancelled "" 0 2
leftover_case "slices that passed in attempt 1 don't stand in for a slice matrix attempt 2 never expanded" none "" coordinate 2

# Each matrix by itself.
fresh; build 710 2; record "$RAW_FLOOR" cancelled "" 0; record "$RAW_SLICES" cancelled "" 0; ran_slices 2
leftover_case "slices run in attempt 2 say nothing of the floor matrix's unexpanded entry" none "" '${{ matrix.suite }}' 2
fresh; build 711 2; record "$RAW_FLOOR" cancelled "" 0; record "$RAW_SLICES" cancelled "" 0; ran 2 success plan
leftover_case "suites run in attempt 2 say nothing of the slices' unexpanded entry" none "" coordinate 2
fresh; build 716 2; record "$RAW_SLICES" cancelled "" 0; record 'macOS floor: other (${{ matrix.slice }}/2)' cancelled "" 0
ran_slices 2
leftover_case "one suite's slices run in attempt 2 say nothing of another suite's unexpanded entry" none "" other 2

# Only a later attempt counts, by the attempt a job really ran in: GitHub lists
# a job a re-run left alone again, under the new attempt, with its old times.
fresh; build 712; record "$RAW_SLICES" cancelled "" 0; ran_slices 1
leftover_case "slices of the same attempt don't clear the unexpanded entry" none "" coordinate 1
fresh; build 713 3; ran_slices 1; record "$RAW_SLICES" cancelled "" 0 2
for i in 1 2 3 4; do record "macOS floor: coordinate ($i/4)" success "GitHub Actions 2" 5 3; done
leftover_case "slices of attempt 1 listed again under attempt 3 don't clear attempt 2's unexpanded entry" none "" coordinate 3
fresh; build 714 2; record "$RAW_FLOOR" cancelled "" 0; ran 2 cancelled plan; ran 2 success scope
leftover_case "a suite cancelled in the attempt that set its matrix up is not run, under its own name" none "" plan 2
fresh; build 715 2; record "$RAW_FLOOR" cancelled "" 0; record "macOS floor: plan" skipped "" 0 2
leftover_case "a set-up job that never got a runner is not run, under its own name" none "" plan 2

# --- --jobs: the names of the floor jobs the verdict counts ---

jobs_of() { # jobs_of <run id>: the verdict script's --jobs over $CASE
    RC=0
    OUT=$(env PATH="$T/bin:$PATH" STUB_DIR="$CASE" GITHUB_REPOSITORY=owner/repo \
        bash "$VERDICT" --jobs "$1" 2>"$CASE/stderr") || RC=$?
    ERR=$(cat "$CASE/stderr")
}
fresh; build 720 2 failure; record "$RAW_FLOOR" skipped "" 0; record "$RAW_SLICES" skipped "" 0
record "macOS floor (folded)" skipped "" 0
record suites success "GitHub Actions 1" 1 2; ran 2 success plan; ran_slices 2
record "macOS floor (folded)" success "GitHub Actions 3" 5 2
record report success "GitHub Actions 1" 1 2
jobs_of 720
if [ "$RC" -eq 0 ] && is "macOS floor: plan
macOS floor: coordinate (1/4)
macOS floor: coordinate (2/4)
macOS floor: coordinate (3/4)
macOS floor: coordinate (4/4)
macOS floor (folded)"; then
    pass "--jobs names each floor job once, without the leftovers or the run's other jobs"
else
    fail "--jobs after a re-run (rc=$RC): $OUT $ERR"
fi
fresh; build 721 2; ran_slices 1; record "$RAW_SLICES" cancelled "" 0 2; record "$RAW_FLOOR" cancelled "" 0 2
jobs_of 721
if [ "$RC" -eq 0 ] && grep -qxF "$RAW_SLICES" <<<"$OUT" && grep -qxF "$RAW_FLOOR" <<<"$OUT"; then
    pass "--jobs keeps an unexpanded name that is the newest word on its matrix"
else
    fail "--jobs, newest unexpanded (rc=$RC): $OUT $ERR"
fi
fresh; build 722; : >"$CASE/fail-jobs"
jobs_of 722
if [ "$RC" -eq 2 ] && [ -z "$OUT" ]; then
    pass "--jobs exits 2 and prints nothing when the jobs can't be listed"
else
    fail "--jobs, refused listing (rc=$RC): $OUT $ERR"
fi
for args in "--jobs" "--names 1" "1 2" "--jobs 1 2" "--jobs x"; do
    RC=0
    # shellcheck disable=SC2086 # split on purpose: one argument a word
    OUT=$(env PATH="$T/bin:$PATH" STUB_DIR="$CASE" GITHUB_REPOSITORY=owner/repo bash "$VERDICT" $args 2>/dev/null) || RC=$?
    if [ "$RC" -eq 2 ] && [ -z "$OUT" ]; then
        pass "the arguments \"$args\" are refused with exit 2"
    else
        fail "the arguments \"$args\" (rc=$RC): $OUT"
    fi
done

fresh; build 71; suite plan success; suite coordinate success
slice_case "a run from before the slices, one coordinate job and no notice, reads as before" green "" ""
fresh; build 72; suite plan success; suite coordinate failure
slice_case "  ... and its failed coordinate job is a failed suite" red coordinate ""
fresh; build 73; suite coordinate-reconcile failure; slices success
slice_case "coordinate's slices say nothing of coordinate-reconcile" red coordinate-reconcile ""

fresh
load "lost-runners-$LOST" "$LOST"
: >"$CASE/fail-jobs"
verdict "$LOST"
if [ "$RC" -eq 2 ] && [ -z "$OUT" ] && grep -qF "could not list the jobs" <<<"$ERR"; then
    pass "a refused job-list call exits 2 and prints no verdict"
else
    fail "refused job list (rc=$RC): $OUT $ERR"
fi

fresh
load "lost-runners-$LOST" "$LOST"
: >"$CASE/fail-run"
verdict "$LOST"
if [ "$RC" -eq 2 ] && [ -z "$OUT" ] && grep -qF "could not read run" <<<"$ERR"; then
    pass "a refused read of the run exits 2 and prints no verdict"
else
    fail "refused run read (rc=$RC): $OUT $ERR"
fi

fresh
verdict "abc"
if [ "$RC" -eq 2 ] && [ -z "$OUT" ] && [ ! -f "$CASE/calls" ]; then
    pass "a run id that isn't a number exits 2 before any call"
else
    fail "bad run id (rc=$RC): $OUT $ERR"
fi

fresh
verdict 10 GITHUB_REPOSITORY=
if [ "$RC" -eq 2 ] && [ -z "$OUT" ] && [ ! -f "$CASE/calls" ]; then
    pass "an incomplete environment exits 2 before any call"
else
    fail "missing env (rc=$RC): $OUT $ERR"
fi

# --- The report script ---

fresh
load "lost-runners-$LOST" "$LOST"
issue 7
report "$LOST"
show "run $LOST, report:"
if [ "$RC" -eq 0 ] && none commented created && ! grep -q "^issue " "$CASE/calls"; then
    pass "run $LOST, report: no comment and no new issue, with the tracking issue open"
else
    fail "report on lost runners (rc=$RC): $OUT"
fi

fresh
load "lost-runners-$LOST" "$LOST"
report "$LOST"
if [ "$RC" -eq 0 ] && none commented created; then
    pass "run $LOST, report: no issue filed when none is open either"
else
    fail "report on lost runners, no issue (rc=$RC): $OUT"
fi

fresh
build 20
suite comp success
suite plan failure
suite scope cancelled ""
issue 7
report 20
if [ "$RC" -eq 0 ] && none created && [ "$(cat "$CASE/commented-on" 2>/dev/null)" = 7 ] \
    && before "$CASE/commented" "Suites that failed" '- `plan`' \
    && before "$CASE/commented" '- `plan`' "Suites not run" \
    && before "$CASE/commented" "Suites not run" '- `scope`' \
    && [ "$(grep -c -- '- `scope`' "$CASE/commented")" -eq 1 ] \
    && ! grep -qF -- '- `comp`' "$CASE/commented" \
    && grep -qF "actions/runs/20" "$CASE/commented"; then
    pass "a failed suite beside a lost one: one comment that names the failed suite and lists the lost one apart, as not run"
    printf '  the comment:\n'
    sed 's/^/    /' "$CASE/commented"
else
    fail "report, failed beside lost (rc=$RC): $OUT $(cat "$CASE/commented" 2>/dev/null)"
fi

fresh
build 21
suite comp success
suite plan failure
issue 7
report 21
if [ "$RC" -eq 0 ] && [ "$(count commented-on)" -eq 1 ] && none created \
    && grep -qF -- '- `plan`' "$CASE/commented" && ! grep -qF "Suites not run" "$CASE/commented"; then
    pass "a failed suite and none not run: one comment naming it, with no not-run list"
else
    fail "report, failed only (rc=$RC): $OUT"
fi

fresh
build 22
suite plan failure
report 22
if [ "$RC" -eq 0 ] && none commented && [ "$(count created-args)" -eq 1 ] \
    && grep -qF -- "--title $TITLE" "$CASE/created-args" \
    && grep -qF -- '- `plan`' "$CASE/created" && grep -qF "Later red runs comment here" "$CASE/created"; then
    pass "with no tracking issue open, a failed suite files it under the same title"
else
    fail "report, file the issue (rc=$RC): $OUT"
fi

fresh
build 23
suite plan failure
issue 8 "$TITLE again"
report 23
if [ "$RC" -eq 0 ] && none commented && [ "$(count created-args)" -eq 1 ]; then
    pass "an open issue with a longer title is not the tracking issue"
else
    fail "report, title match (rc=$RC): $OUT"
fi

fresh
build 24 1 failure
issue 7
report 24 SUITES_RESULT=failure
if [ "$RC" -eq 0 ] && [ "$(count commented-on)" -eq 1 ] && none created \
    && grep -qF "No suite ran: listing the suites ended failure" "$CASE/commented"; then
    pass "when listing the suites failed and no suite ran, the comment is still written"
else
    fail "report, suites job failed (rc=$RC): $OUT"
fi

fresh
load "green-$GREEN" "$GREEN"
issue 7
report "$GREEN"
if [ "$RC" -eq 0 ] && none commented created; then
    pass "a green run writes nothing"
else
    fail "report, green (rc=$RC): $OUT"
fi

fresh
build 25
suite plan failure
issue 7
: >"$CASE/fail-jobs"
report 25
if [ "$RC" -ne 0 ] && none commented created && ! grep -q "^issue " "$CASE/calls"; then
    pass "a refused job-list call: no comment, no issue, and a non-zero exit"
else
    fail "report, refused job list (rc=$RC): $OUT"
fi

fresh
build 26
suite plan failure
: >"$CASE/fail-issues"
report 26
if [ "$RC" -eq 1 ] && none commented created; then
    pass "a refused issue listing exits 1 and writes nothing"
else
    fail "report, refused issue listing (rc=$RC): $OUT"
fi

fresh
build 27
suite plan failure
issue 7
: >"$CASE/fail-comment"
report 27
if [ "$RC" -eq 1 ] && none created; then
    pass "a refused comment exits 1"
else
    fail "report, refused comment (rc=$RC): $OUT"
fi

fresh
build 28
suite plan failure
report 28 SUITES_RESULT=
if [ "$RC" -eq 2 ] && [ ! -f "$CASE/calls" ]; then
    pass "the report script exits 2 on an incomplete environment before any call"
else
    fail "report, missing env (rc=$RC): $OUT"
fi

# --- The workflows ---

job_block() { # job_block <workflow> <job>: the job's lines, up to the next job
    awk -v start="  $2:" '
        $0 == start { on = 1; print; next }
        on && /^  [^ #]/ { exit }
        on { print }' "$1"
}

FLOOR_YML="$WORKFLOWS/macos-floor.yml"
LEGS_LIST="$SCRIPT_DIR/ci/static-checks.list"

# Each block is captured before it's matched: piped into grep -q, the job_block
# writer can take SIGPIPE once grep has its match, and pipefail would read a
# match as no match (shirabe#2459).
floor_block=$(job_block "$FLOOR_YML" floor)
folded_block=$(job_block "$FLOOR_YML" folded)
slice_block=$(job_block "$FLOOR_YML" coordinate)
work_on_block=$(job_block "$FLOOR_YML" work-on)
if grep -qx "    timeout-minutes: 90" <<<"$floor_block" \
    && grep -qx "    timeout-minutes: 90" <<<"$folded_block" \
    && grep -qx "    timeout-minutes: 90" <<<"$slice_block" \
    && grep -qx "    timeout-minutes: 90" <<<"$work_on_block"; then
    pass "macos-floor.yml's floor, folded, coordinate and work-on jobs declare timeout-minutes: 90 at job level, the rule's 90 minutes"
else
    fail "macos-floor.yml's floor, folded, coordinate or work-on job has no job-level timeout-minutes: 90"
fi

# The names the rule reads: the folded job's, the suites job's notices and
# check-bash-floor.sh's annotation title.
if grep -qxF "    name: 'macOS floor (folded)'" <<<"$folded_block" \
    && grep -qF 'echo "::notice title=macOS floor: folded::$folded"' "$FLOOR_YML" \
    && grep -qF 'echo "::notice title=macOS floor: sliced::$sliced"' "$FLOOR_YML" \
    && grep -qxF "    name: 'macOS floor: coordinate (\${{ matrix.slice }}/4)'" <<<"$slice_block" \
    && grep -qxF "    name: 'macOS floor: work-on (\${{ matrix.slice }}/5)'" <<<"$work_on_block" \
    && grep -qF '::error title=bash 3.2 floor: failed suites::' "$SCRIPT_DIR/check-bash-floor.sh"; then
    pass "the folded and sliced jobs' names, the suites job's notices and the failed-suite annotation are the ones the rule reads"
else
    fail "macos-floor.yml's folded or sliced job name, its notices, or check-bash-floor.sh's annotation title changed without the rule"
fi

report_block=$(job_block "$FLOOR_YML" report)
if grep -qxF "    needs: [suites, floor, coordinate, work-on, folded]" <<<"$report_block" \
    && grep -qF "needs.coordinate.result != 'success'" <<<"$report_block" \
    && grep -qF "needs.work-on.result != 'success'" <<<"$report_block"; then
    pass "the report job waits for the coordinate and work-on slices and runs when one didn't pass"
else
    fail "macos-floor.yml's report job doesn't wait for the coordinate and work-on slices, or doesn't run on them"
fi
report_perms=$(awk '
    /^    permissions:/ { on = 1; next }
    on && /^      [^ ]/ { sub(/^ +/, ""); print; next }
    on { exit }' <<<"$report_block")
if grep -qx "        run: scripts/macos-floor-report.sh" <<<"$report_block" \
    && grep -qx "          persist-credentials: false" <<<"$report_block" \
    && [ "$report_perms" = "actions: read
checks: read
issues: write" ] \
    && [ "$(grep -c "^        run:" <<<"$report_block")" -eq 1 ]; then
    pass "the report job's one run step is scripts/macos-floor-report.sh, with actions: read, checks: read (the folded job's annotations) and issues: write"
else
    fail "macos-floor.yml's report job: $report_block"
fi

legs_entry=$(grep -E '^check-macos-floor-legs \|' "$LEGS_LIST")
legs_paths=$(printf '%s\n' "$legs_entry" | awk -F' [|] ' '{ print $3 }')
missing=""
for p in scripts/macos-floor-verdict.sh scripts/macos-floor-report.sh scripts/macos-floor-verdict_test.sh; do
    grep -qxF "$p" <<<"$(tr ',' '\n' <<<"$legs_paths")" || missing="$missing $p"
done
if [ -n "$legs_entry" ] && [ -z "$missing" ] \
    && grep -qE '&& bash scripts/macos-floor-verdict_test\.sh( |$)' <<<"$legs_entry"; then
    pass "the check-macos-floor-legs entry of static-checks.list starts on a change to either script or this harness, and runs it"
else
    fail "static-checks.list's check-macos-floor-legs entry: missing path$missing, or it doesn't run this harness"
fi

# The run's title and the suites job's name are read outside the workflow:
# the watchdog and scripts/release-floor-check.sh find a run by its title, and
# the rule finds the job that lists the suites by its name.
RELEASE_CHECK="$SCRIPT_DIR/release-floor-check.sh"
WATCHDOG="$SCRIPT_DIR/macos-floor-watchdog.sh"
if grep -qxF 'run-name: macOS floor on ${{ inputs.ref || github.ref_name }}' "$FLOOR_YML" \
    && { [ ! -f "$RELEASE_CHECK" ] || grep -qxF 'TITLE_PREFIX="macOS floor on "' "$RELEASE_CHECK"; } \
    && grep -qxF 'FLOOR_TITLE="macOS floor on main"' "$WATCHDOG"; then
    pass "macos-floor.yml titles a run \"macOS floor on <ref>\", the title the watchdog and the release check find it by"
else
    fail "macos-floor.yml's run-name, the watchdog's title or the release check's TITLE_PREFIX changed without the others"
fi

# The name check is a pattern match rather than a grep: behind the !, any
# grep failure, not only a lost match, would turn into a pass.
suites_block=$(job_block "$FLOOR_YML" suites)
if [ -n "$suites_block" ] \
    && [[ $'\n'$suites_block != *$'\n    name:'* ]]; then
    pass "macos-floor.yml's suites job keeps its id as its name, the name the rule reads"
else
    fail "macos-floor.yml has no suites job, or it has a name: of its own"
fi

echo ""
echo "Results: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
