#!/usr/bin/env bash
# twin-jobs_test.sh -- does twin-jobs.sh say a hosted job passed only when
# every leg a run relied on reported at the pull request's head and succeeded,
# say it is still to come while anything at the head can report it, and say it
# is out of reach only when nothing can?
# Part of the work-on skill
#
# gh is the stand-in of scripts/lib/twin-gh-testlib.sh, so no case reaches
# GitHub, and neither koto nor a repository is used.
#
# Cases:
#   - a job that passed, failed, was cancelled, was skipped or ended neutral;
#   - no run at the head, a queued run, a run in progress that doesn't list
#     the job yet (it needs another), and a completed run without it;
#   - a matrix: a leg missing while the run goes on, one that failed, one
#     skipped, all of them passed; one leg named with its values;
#   - checks another job of the workflow can report too: those the job's
#     written-out names rule out are set aside; any other has to have passed
#     and never shows by itself that the job ran, nor that it failed;
#   - fewer checks than the job has legs, counted in one run;
#   - a draft marked ready: a second run at the same head decides, its skipped
#     or missing job isn't covered by the draft's, and an open older run still
#     counts as one that may report;
#   - a re-run: the current attempt's jobs decide, and a job an earlier
#     attempt skipped under its bare name is not read as a leg;
#   - a run of another event, pull_request_target among them whatever state
#     it's in, or of another workflow, reports nothing, unless
#     --any-event asks for the newest run of every event; how each run read
#     ended is printed;
#   - a cancelled leg ci-cancel-after-merge.sh accepted counts as passed;
#   - a read that fails, a listing shorter than its count, and a head that
#     isn't a sha exit 2 and print no state.
#
# Usage: twin-jobs_test.sh
# Exit codes: 0 all pass, 1 any failed, 2 the harness could not run.
#
# Bash 3.2: no associative arrays, no mapfile.

set -u
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
TJ="$SCRIPT_DIR/twin-jobs.sh"
# shellcheck source=../../../scripts/lib/twin-gh-testlib.sh
. "$SCRIPT_DIR/../../../scripts/lib/twin-gh-testlib.sh"

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }
eq() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1: want [$2], got [$3]"; fi; }

command -v jq >/dev/null 2>&1 || { echo "jq is required to run this suite" >&2; exit 2; }

WORKDIR=$(mktemp -d "${TMPDIR:-/tmp}/twin-jobs-test.XXXXXX") || exit 2
cleanup() { [ -n "${WORKDIR:-}" ] && rm -rf "$WORKDIR"; return 0; }
ktg_on_exit cleanup
twin_gh_init "$WORKDIR" || exit 2
export PATH="$WORKDIR/bin:$PATH"
export GH_RETRY_DELAYS=0

HEAD=1111111111111111111111111111111111111111
CI=.github/workflows/ci.yml
fresh() { twin_gh_reset "$HEAD"; }

# state <job> <checks> [<option>...]: twin-jobs.sh on one twin of ci.yml, whose
# `many` is MANY, by default true for LEGS alone, with the fields of MORE, an
# object, added. Sets RC and GOT, its state.
MANY=
MORE='{}'
state() {
    local j=$1 c=$2 m=$MANY
    shift 2
    [ -n "$m" ] || { m=false; [ "$c" != "$LEGS" ] || m=true; }
    jq -cn --arg w "$CI" --arg j "$j" --arg c "$c" --argjson m "$m" --argjson more "$MORE" \
        '[{key: "k", workflow: $w, job: $j, checks: $c, many: $m} + $more]' > "$WORKDIR/twins.json"
    OUT=$("$TJ" ${1+"$@"} "$WORKDIR/twins.json" 2>"$WORKDIR/err")
    RC=$?
    GOT=$(jq -r '.twins[0].state' <<<"$OUT" 2>/dev/null)
}
T='^(t)$'
LEGS='^(legs( \(.*\))?)$'
is() { state "$2" "$3"; eq "$1" "$4" "$GOT"; }

echo "--- one job of one completed run"
fresh; twin_gh_run 1 $CI; twin_gh_job 1 t
is "it succeeded: passed" t "$T" passed
eq "the head is printed" "$HEAD" "$(jq -r .head <<<"$OUT")"
for c in failure timed_out cancelled action_required; do
    fresh; twin_gh_run 1 $CI completed failure; twin_gh_job 1 t completed $c
    is "it ended $c: failed" t "$T" failed
done
for c in skipped neutral; do
    fresh; twin_gh_run 1 $CI; twin_gh_job 1 t completed $c
    is "it ended $c: absent, not a pass" t "$T" absent
done
fresh; twin_gh_run 1 $CI; twin_gh_job 1 other
is "the run completed without it: absent" t "$T" absent

echo "--- a job still to come"
fresh
is "no run at the head: absent" t "$T" absent
fresh; twin_gh_run 1 $CI queued
is "its run is queued: waiting" t "$T" waiting
fresh; twin_gh_run 1 $CI in_progress; twin_gh_job 1 first in_progress
is "it needs a job that is still running, so it isn't listed: waiting" t "$T" waiting
fresh; twin_gh_run 1 $CI in_progress; twin_gh_job 1 t queued
is "it is queued: waiting" t "$T" waiting
fresh; twin_gh_run 1 $CI in_progress; twin_gh_job 1 t; twin_gh_job 1 later in_progress
is "it passed while another job of the run goes on: passed" t "$T" passed
MANY=null
is "the same, when nothing says its name covers one check: waiting" t "$T" waiting
MANY=
fresh; twin_gh_run 1 $CI in_progress; twin_gh_job 1 t completed skipped
is "it was skipped while the run goes on: waiting" t "$T" waiting

echo "--- a matrix"
fresh; twin_gh_run 1 $CI in_progress; twin_gh_job 1 "legs (a)"
is "one leg passed and the run goes on: waiting for the others" legs "$LEGS" waiting
fresh; twin_gh_run 1 $CI; twin_gh_job 1 "legs (a)"; twin_gh_job 1 "legs (b)"
is "every leg passed: passed" legs "$LEGS" passed
fresh; twin_gh_run 1 $CI completed failure; twin_gh_job 1 "legs (a)"; twin_gh_job 1 "legs (b)" completed failure
is "one leg failed: failed" legs "$LEGS" failed
is "the leg that passed, named with its values: passed" "legs (a)" '^(legs \(a\))$' passed
fresh; twin_gh_run 1 $CI; twin_gh_job 1 "legs (a)"; twin_gh_job 1 "legs (b)" completed skipped
is "one leg was skipped: absent" legs "$LEGS" absent
fresh; twin_gh_run 1 $CI; twin_gh_job 1 "legs (a)"
is "a leg named with its values that never reported: absent" "legs (b)" '^(legs \(b\))$' absent

echo "--- checks another job can report too"
# A matrix job named Test, beside one whose name starts with `Test (macOS`.
TEST='^(Test( \(.*\))?)$'
MAC='^(Test \(macOS .*\)( \(.*\))?)$'
MANY=true
more() { MORE=$(jq -cn --argjson n "$1" --argjson l "$2" --arg o "$3" '{names: $n, legs: $l, others: $o}'); }
more '["Test", "Test (ubuntu-latest)"]' 1 "$MAC"
for c in success skipped failure cancelled; do
    fresh; twin_gh_run 1 $CI; twin_gh_job 1 "Test (ubuntu-latest)"; twin_gh_job 1 "Test (macOS unit)" completed $c
    is "its own check passed and the other job's ended $c: passed" test "$TEST" passed
done
eq "only its own check is named" "Test (ubuntu-latest) success" "$(jq -r '.twins[0].why' <<<"$OUT")"
fresh; twin_gh_run 1 $CI; twin_gh_job 1 "Test (ubuntu-latest)" completed failure; twin_gh_job 1 "Test (macOS unit)"
is "its own check failed and the other job's passed: failed" test "$TEST" failed
fresh; twin_gh_run 1 $CI; twin_gh_job 1 "Test (macOS unit)"; twin_gh_job 1 "Test (macOS functional)"
is "only the other job's checks are listed, and passed: absent" test "$TEST" absent
fresh; twin_gh_run 1 $CI; twin_gh_job 1 Test completed skipped; twin_gh_job 1 "Test (macOS unit)"
is "it was skipped under its bare name and the other job's passed: absent" test "$TEST" absent
fresh; twin_gh_run 1 $CI in_progress; twin_gh_job 1 "Test (ubuntu-latest)"; twin_gh_job 1 "Test (macOS unit)" completed skipped
is "its own check passed and the run goes on: waiting" test "$TEST" waiting

for c in success skipped failure; do
    fresh; twin_gh_run 1 $CI; twin_gh_job 1 "Test (ubuntu-latest)"; twin_gh_job 1 "Test (windows)" completed $c
    [ $c = success ] && want=passed || want=absent
    is "its own check passed beside one neither job is known to report, $c: $want" test "$TEST" $want
done
fresh; twin_gh_run 1 $CI; twin_gh_job 1 "Test (windows)"
is "only a check neither job is known to report is listed, and passed: absent" test "$TEST" absent

more null 1 "$MAC"
fresh; twin_gh_run 1 $CI; twin_gh_job 1 "Test (ubuntu-latest)"; twin_gh_job 1 "Test (macOS unit)"
is "its names aren't known, and every check passed: passed" test "$TEST" passed
for c in skipped neutral failure cancelled; do
    fresh; twin_gh_run 1 $CI; twin_gh_job 1 "Test (ubuntu-latest)"; twin_gh_job 1 "Test (macOS unit)" completed $c
    is "its names aren't known, and a check that may be another job's ended $c: absent" test "$TEST" absent
done
fresh; twin_gh_run 1 $CI in_progress; twin_gh_job 1 "Test (ubuntu-latest)"; twin_gh_job 1 "Test (macOS unit)" completed failure
is "the same while the run goes on: waiting" test "$TEST" waiting
fresh; twin_gh_run 1 $CI; twin_gh_job 1 "Test (ubuntu-latest)" completed failure; twin_gh_job 1 "Test (macOS unit)" completed failure
is "its own check failed, and one that may be another job's too: failed" test "$TEST" failed
fresh; twin_gh_run 1 $CI; twin_gh_job 1 "Test (macOS unit)"
is "only a check that may be another job's is listed, and passed: absent" test "$TEST" absent

more '["Test", "Test (macOS a)", "Test (b)"]' 2 "$MAC"
fresh; twin_gh_run 1 $CI; twin_gh_job 1 "Test (macOS a)" completed skipped; twin_gh_job 1 "Test (b)"
is "a name that fits both jobs was skipped: absent" test "$TEST" absent
fresh; twin_gh_run 1 $CI; twin_gh_job 1 "Test (macOS a)"; twin_gh_job 1 "Test (b)"
is "a name that fits both jobs passed, beside a check of its own: passed" test "$TEST" passed

MANY=false
more '["t"]' 1 '^(t)$'
fresh; twin_gh_run 1 $CI in_progress; twin_gh_job 1 t
is "another job can report the same name, and the run goes on: waiting" t "$T" waiting
fresh; twin_gh_run 1 $CI; twin_gh_job 1 t
is "another job can report the same name: absent" t "$T" absent
MANY=true
more null 1 '^(called / x)$'
fresh; twin_gh_run 1 $CI; twin_gh_job 1 called completed skipped; twin_gh_job 1 "called / x"
is "a call was skipped and another job is named like one of its checks: absent" called '^(called / .*)$' absent
fresh; twin_gh_run 1 $CI; twin_gh_job 1 called
is "a call listed under its own name alone: absent" called '^(called / .*)$' absent

echo "--- as many checks as the job has legs"
MORE='{"names": ["legs", "legs (a)", "legs (b)"], "legs": 2, "others": null}'
fresh; twin_gh_run 1 $CI; twin_gh_job 1 "legs (a)"
is "one of two is listed: absent" legs "$LEGS" absent
eq "and how many is said" "1 of its 2 checks are listed: legs (a) success" "$(jq -r '.twins[0].why' <<<"$OUT")"
twin_gh_job 1 "legs (b)"
is "both are listed: passed" legs "$LEGS" passed
fresh; twin_gh_run 1 $CI; twin_gh_job 1 "legs (a)"; twin_gh_job 1 "legs (c)"
is "one of two is listed, and a name not in its list passed: absent" legs "$LEGS" absent
eq "only the one in its list is counted" "1 of its 2 checks are listed: legs (a) success, legs (c) success" "$(jq -r '.twins[0].why' <<<"$OUT")"
for c in success failure; do
    fresh; twin_gh_run 1 $CI; twin_gh_job 1 "legs (a)"; twin_gh_job 1 "legs (b)"; twin_gh_job 1 "legs (c)" completed $c
    [ $c = success ] && want=passed || want=absent
    is "both passed beside a name not in its list, $c: $want" legs "$LEGS" $want
done
fresh; twin_gh_run 1 $CI; twin_gh_job 1 "legs (a)"; twin_gh_run 2 $CI completed success "" push; twin_gh_job 2 "legs (b)"
state legs "$LEGS" --any-event
eq "one is listed in each of two runs: absent" absent "$GOT"
MORE='{"names": ["Test"], "legs": 2, "others": null}'
fresh; twin_gh_run 1 $CI; twin_gh_job 1 Test
is "two jobs have its name and one check is listed: absent" Test '^(Test|Test)$' absent
twin_gh_job 1 Test
is "two jobs have its name and both checks passed: passed" Test '^(Test|Test)$' passed
MANY=
MORE='{}'

echo "--- a draft marked ready"
fresh; twin_gh_run 1 $CI; twin_gh_job 1 "legs (a)"; twin_gh_run 2 $CI queued
is "the ready run is queued: waiting, whatever the draft's says" legs "$LEGS" waiting
fresh; twin_gh_run 1 $CI; twin_gh_job 1 "legs (a)"
twin_gh_run 2 $CI completed failure; twin_gh_job 2 "legs (a)"; twin_gh_job 2 "legs (b)" completed failure
is "a leg only the ready run has failed: failed" legs "$LEGS" failed
fresh; twin_gh_run 1 $CI; twin_gh_job 1 "legs (a)" completed skipped
twin_gh_run 2 $CI; twin_gh_job 2 "legs (a)"; twin_gh_job 2 "legs (b)"
is "the ready run passed what the draft skipped: passed" legs "$LEGS" passed
fresh; twin_gh_run 1 $CI; twin_gh_job 1 t; twin_gh_run 2 $CI; twin_gh_job 2 other
is "the ready run completed without the job: absent, though the draft's passed" t "$T" absent
fresh; twin_gh_run 1 $CI in_progress; twin_gh_run 2 $CI; twin_gh_job 2 other
is "an older run is still going: waiting" t "$T" waiting

echo "--- a re-run"
fresh; twin_gh_run 1 $CI completed success "" pull_request 2
twin_gh_job 1 legs completed skipped 1; twin_gh_job 1 "legs (a)" completed success 2; twin_gh_job 1 "legs (b)" completed success 2
is "attempt 1 skipped the bare job, attempt 2 ran every leg: passed" legs "$LEGS" passed
fresh; twin_gh_run 1 $CI completed failure "" pull_request 2
twin_gh_job 1 t completed success 1; twin_gh_job 1 t completed failure 2
is "it passed in attempt 1 and failed in attempt 2: failed" t "$T" failed
fresh; twin_gh_run 1 $CI; twin_gh_job 1 t completed success 1; twin_gh_job 1 t queued success 2
is "an attempt newer than the run listing: waiting" t "$T" waiting

echo "--- runs that report nothing for it"
fresh; twin_gh_run 1 $CI completed success "" push; twin_gh_job 1 t
is "a push run at the same commit: absent" t "$T" absent
eq "and it isn't how the workflow ended" '[]' "$(jq -c '.twins[0].ended' <<<"$OUT")"
state t "$T" --any-event
eq "with --any-event the push run counts" passed "$GOT"
fresh; twin_gh_run 1 $CI completed failure; twin_gh_job 1 t completed skipped
is "skipped in a run that failed: absent" t "$T" absent
eq "and how that run ended is printed" '["failure"]' "$(jq -c '.twins[0].ended' <<<"$OUT")"
fresh; twin_gh_run 1 $CI completed failure; twin_gh_job 1 t completed failure
twin_gh_run 2 $CI completed success "" push; twin_gh_job 2 t completed skipped
state t "$T" --any-event
eq "it failed on the pull request and a newer push run skipped it: failed" failed "$GOT"
eq "and how each event's run ended is printed" '["failure","success"]' "$(jq -c '.twins[0].ended | sort' <<<"$OUT")"
fresh; twin_gh_run 1 $CI completed failure; twin_gh_job 1 t completed failure
twin_gh_run 2 $CI completed success "" push; twin_gh_job 2 t
is "it failed on pull_request and a newer push run passed it: failed" t "$T" failed
fresh; twin_gh_run 1 $CI completed failure; twin_gh_job 1 t completed failure
twin_gh_run 2 $CI completed success "" pull_request_target; twin_gh_job 2 t
is "it failed on pull_request and a newer pull_request_target run passed it: failed" t "$T" failed
fresh; twin_gh_run 1 $CI queued; twin_gh_run 2 $CI completed success "" pull_request_target; twin_gh_job 2 t
is "its pull_request run is queued and a pull_request_target run passed it: waiting" t "$T" waiting
fresh; twin_gh_run 1 $CI completed success "" pull_request_target; twin_gh_job 1 t
is "only pull_request_target started it, and it passed: absent, not a pass" t "$T" absent
fresh; twin_gh_run 1 $CI queued "" "" pull_request_target
is "only a pull_request_target run is queued: absent, since it would say nothing" t "$T" absent
fresh; twin_gh_run 1 .github/workflows/other.yml; twin_gh_job 1 t
is "a job of the same name in another workflow: absent" t "$T" absent

echo "--- a leg cancelled when the pull request merged"
fresh; twin_gh_run 1 $CI completed cancelled; twin_gh_job 1 "legs (a)"; twin_gh_job 1 "legs (b)" completed cancelled
printf 'legs (b)\tCI\thttps://github.com/acme/widgets/job/2\n' > "$WORKDIR/cancelled"
state legs "$LEGS" --cancelled "$WORKDIR/cancelled"
eq "it is in the accepted list: passed" passed "$GOT"
printf 'legs (b)\tCI\thttps://github.com/acme/widgets/job/9\n' > "$WORKDIR/cancelled"
state legs "$LEGS" --cancelled "$WORKDIR/cancelled"
eq "another job is in the list: failed" failed "$GOT"

echo "--- what can't be read is never a state"
unread() { state t "$T"; eq "$1: exit 2" 2 "$RC"; eq "$1: no state is printed" "" "$OUT"; }
fresh; twin_gh_run 1 $CI; twin_gh_job 1 t; echo "head_sha=" > "$TWIN_GH/fail"
unread "the runs answer HTTP 502"
fresh; twin_gh_run 1 $CI; twin_gh_job 1 t; echo "/jobs?" > "$TWIN_GH/fail"
unread "the jobs answer HTTP 502"
fresh; twin_gh_run 1 $CI; twin_gh_job 1 t; echo "pr view" > "$TWIN_GH/fail"
unread "the pull request can't be read"
fresh; twin_gh_run 1 $CI; twin_gh_job 1 t; : > "$TWIN_GH/short"
unread "a listing shorter than its own count"
fresh; echo main > "$TWIN_GH/head"
unread "a head that isn't a sha"

echo
echo "twin-jobs_test: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
