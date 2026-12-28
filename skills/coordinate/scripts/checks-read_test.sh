#!/usr/bin/env bash
# checks-read_test.sh -- checks-read.sh's cr_read when GitHub refuses the
# check runs: the workflow runs, their jobs and the statuses answer instead.
#
# Covers: each result both ways, from check runs and from the runs (green, a
# failed job, a run cancelled and replaced, a red job in a green run, a red
# status, an unfinished run or status, nothing listed yet); the runs only this
# read has to judge (a startup failure, a job a passing re-run never ran); the
# required set (classic, ruleset, pinned to an app, a rule naming no check, a
# plan without rulesets, a refused read); a required check nothing readable
# answers is `unreadable` and never passed, and a failure comes before it; a
# finished run with no job and a finished job with no conclusion, read again at
# first and `unreadable` in the end; a job list behind a re-run; a head with no
# run and no status, open at first and `unreadable` in the end when a check is
# required; when a head finished; a run whose jobs were all skipped; the
# requests of each visit, and the kept file: a finish isn't read twice, a
# re-run that changes the result at one head is, an old or broken file is
# ignored; which refusals take the fallback (a 403 that is no rate limit) and
# which don't; both reads refused; and check runs readable, where no request
# is added and nothing is kept.
#
# wait-watch_test.sh and checks-route_engine_test.sh have the watcher and
# checks_facts over this read. No koto: a stand-in gh answers each route from a
# file.
#
# Usage: bash skills/coordinate/scripts/checks-read_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/suite-skip.sh" || exit 1
command -v jq > /dev/null 2>&1 || suite_skip "jq not on PATH"

HERE=$(cd "$(dirname "$0")" && pwd)
T=$(mktemp -d "${TMPDIR:-/tmp}/checks-read-test.XXXXXX") || exit 1
trap 'case "$T" in */checks-read-test.*) rm -rf "$T" ;; esac' EXIT
PASS=0 FAIL=0
eq() {
    if [ "$2" = "$3" ]; then PASS=$((PASS + 1)); echo "ok   $1"
    else FAIL=$((FAIL + 1)); printf 'FAIL %s\n     want [%s]\n     got  [%s]\n' "$1" "$2" "$3"; fi
}

export F="$T/gh" SHIRABE_STATE_DIR="$T/state"
KEPT="$T/state/checks-read/acme#widgets#12.json"
H=0123456789abcdef0123456789abcdef01234567
H2=89abcdef0123456789abcdef0123456789abcdef
mkdir -p "$T/bin" "$T/d"
# $F/<name>.json answers the route <name> stands for; $F/<name>.err, when there
# is one, is gh's message for a failed call. $F/calls lists the routes asked.
cat > "$T/bin/gh" << 'EOF'
#!/usr/bin/env bash
for a in "$@"; do case "$a" in repos/*) route=$a ;; esac; done
case "$route" in
    repos/acme/widgets/pulls/12) f=pr ;;
    */check-runs\?per_page=100) f=checks ;;
    */status\?per_page=100) f=status ;;
    repos/acme/widgets/actions/runs\?head_sha=*) f=runs ;;
    repos/acme/widgets/actions/runs/*/jobs\?filter=all\&per_page=100) f=${route#*/actions/runs/}; f=jobs-${f%%/*} ;;
    repos/acme/widgets/branches/main) f=branch ;;
    repos/acme/widgets/branches/next) f=branch-next ;;
    repos/acme/widgets/rules/branches/main | repos/acme/widgets/rules/branches/next) f=rules ;;
    *) echo "gh stand-in: no such route $route" >&2; exit 9 ;;
esac
echo "$f" >> "$F/calls"
[ -e "$F/$f.err" ] && { cat "$F/$f.err" >&2; exit 1; }
[ -e "$F/$f.json" ] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
cat "$F/$f.json"
EOF
chmod +x "$T/bin/gh"
PATH="$T/bin:$PATH"
. "$HERE/checks-read.sh"

DENIED='gh: Resource not accessible by personal access token (HTTP 403)'
fail() { echo "$2" > "$F/$1.err"; }
# pr <head>
pr() { jq -nc --arg h "$1" '{state: "open", merged_at: null, head: {sha: $h}, base: {ref: "main"}}' > "$F/pr.json"; }
# run <id> <workflow id> <status> <conclusion|-> <minute created> [<attempt>]
run() {
    jq -nc --argjson i "$1" --argjson w "$2" --arg s "$3" --arg c "$4" --arg m "$5" --argjson a "${6:-1}" --arg h "$H" \
        '{id: $i, workflow_id: $w, name: "wf\($w)", event: "pull_request", status: $s, conclusion: (if $c == "-" then null else $c end),
          head_sha: $h, run_attempt: $a, created_at: "2026-12-01T09:\($m):00Z", updated_at: "2026-12-01T10:0\($a):30Z",
          check_suite_id: (900 + $i), html_url: "https://github.com/acme/widgets/actions/runs/\($i)"}'
}
runs() { printf '%s\n' "$@" | jq -sc '{total_count: length, workflow_runs: .}' > "$F/runs.json"; }
# jobs <run id> <name=conclusion[@attempt][!]>...: ! is a job with no steps.
jobs() {
    local i=$1; shift
    printf '%s\n' "$@" | jq -Rnc --argjson i "$i" '[inputs | capture("^(?<n>[^=]+)=(?<c>[a-z_]+)(@(?<a>[0-9]+))?(?<x>!)?$")]
        | to_entries | map(.key as $k | .value | {id: ($i * 100 + $k), run_id: $i, name: .n, status: "completed", conclusion: .c,
              completed_at: "2026-12-01T10:00:00Z", run_attempt: ((.a // "1") | tonumber),
              steps: (if .x == "!" then [] else [{name: "s", conclusion: .c}] end),
              html_url: "https://github.com/acme/widgets/actions/runs/\($i)/job/\($i * 100 + $k)"})
        | {total_count: length, jobs: .}' > "$F/jobs-$i.json"
}
# none <run id>: a whole answer that lists no job.
none() { echo '{"total_count": 0, "jobs": []}' > "$F/jobs-$1.json"; }
# statuses <context=state>...
statuses() {
    if [ $# -eq 0 ]; then echo '{"total_count": 0, "statuses": []}' > "$F/status.json"; return; fi
    printf '%s\n' "$@" | jq -Rnc '[inputs | split("=") | {context: .[0], state: .[1], created_at: "2026-12-01T09:59:00Z",
        target_url: "https://ci.example/\(.[0])"}] | {total_count: length, statuses: .}' > "$F/status.json"
}
# required <name[@app]>...: the base branch's classic protection.
required() {
    if [ $# -eq 0 ]; then echo '{"protected": false}' > "$F/branch.json"; return; fi
    printf '%s\n' "$@" | jq -Rnc '[inputs | split("@") | {context: .[0], app_id: (if .[1] then .[1] | tonumber else null end)}]
        | {protected: true, protection: {enabled: true, required_status_checks: {contexts: [], checks: .}}}' > "$F/branch.json"
}
# as_checks: the check runs GitHub lists for the runs and jobs in the fixture.
as_checks() {
    local f
    for f in "$F"/jobs-*.json; do [ -e "$f" ] && cat "$f"; done | jq -sc --slurpfile r "$F/runs.json" '
        [.[].jobs[] | . as $j | {id, name, status, conclusion, completed_at, details_url: .html_url, app: {slug: "github-actions"},
            check_suite: {id: ($r[0].workflow_runs[] | select(.id == $j.run_id) | .check_suite_id)}}] | {total_count: length, check_runs: .}' > "$F/checks.json"
}
# fresh: a head with no run, status or required check, whose check runs GitHub
# refuses, and nothing kept.
fresh() {
    rm -rf "$F" "$T/state"; mkdir -p "$F"
    pr "$H"; statuses; required; echo '[]' > "$F/rules.json"
    echo '{"total_count": 0, "workflow_runs": []}' > "$F/runs.json"
    fail checks "$DENIED"
}
# rd: read it, and say how it went: <return> <final|open> <result> [<failed>]
# or <return> <detail>.
rd() {
    local rc
    : > "$F/calls"
    cr_read acme/widgets 12 "$T/d"; rc=$?
    if [ "$rc" -eq 0 ]; then
        echo "0 $(cut -f3,4 "$T/d/cr.row" | tr '\t' ' ')$(jq -r 'map(" " + .name) | join("")' "$T/d/cr.failed.json")"
    else
        echo "$rc $CR_DETAIL"
    fi
}
calls() { tr '\n' ' ' < "$F/calls" | sed 's/ $//'; }
unread() { jq -r 'join(",")' "$T/d/cr.unreadable.json"; }
# both <label> <want>: the read without check runs, then with them.
both() {
    eq "$1" "$2" "$(rd)"
    rm -rf "$T/state" "$F/checks.err"; as_checks
    eq "  ... as check runs say" "$2" "$(rd)"
}

echo "== the result check runs give =="
fresh; runs "$(run 1 7 completed success 00)" "$(run 2 8 completed success 00)"; jobs 1 build=success; jobs 2 lint=success docs=skipped
both "every run green is a final pass" "0 final passed"
fresh; runs "$(run 1 7 completed failure 00)" "$(run 2 8 completed success 00)"; jobs 1 build=failure test=success; jobs 2 lint=success
both "a failed job is a final failure, named" "0 final failed build"
fresh; runs "$(run 1 7 completed cancelled 00)" "$(run 2 7 completed success 05)"; jobs 1 build=cancelled gate=failure; jobs 2 build=success gate=success
both "a cancelled run a later run of its workflow replaced is no failure" "0 final passed"
fresh; runs "$(run 1 7 completed cancelled 00)"; jobs 1 build=cancelled
both "a cancelled run nothing replaced is a failure" "0 final failed build"
fresh; runs "$(run 1 7 completed cancelled 00)" "$(run 2 7 completed failure 05)"; jobs 1 build=cancelled; jobs 2 build=success gate=failure
both "a replacement that failed is a failure, of its own job" "0 final failed gate"
fresh; runs "$(run 1 7 completed success 00)"; jobs 1 build=success flaky=failure
both "a red job in a green run (continue-on-error) is a failure" "0 final failed flaky"
fresh; runs "$(run 1 7 completed success 00)"; jobs 1 build=success; statuses ext/ci=failure
both "a red status is a failure" "0 final failed ext/ci"
fresh; runs "$(run 1 7 completed success 00)"; jobs 1 build=success; statuses ext/ci=pending
both "a pending status keeps the head open" "0 open passed"
fresh
both "a head that lists nothing yet is open" "0 open passed"
fresh; statuses ext/ci=success
both "a head with statuses alone can pass" "0 final passed"

echo "== what only the runs say =="
fresh; runs "$(run 1 7 in_progress - 00)" "$(run 2 8 completed failure 00)"
eq "a run still going keeps the head open, whatever the rest say" "0 open passed" "$(rd)"
eq "  ... with no job read" "pr checks runs status" "$(calls)"
fresh; runs "$(run 1 7 completed startup_failure 00)" "$(run 2 8 completed success 00)"; jobs 2 lint=success
eq "a run that never started is a failure under its own name" "0 final failed wf7" "$(rd)"
fresh; runs "$(run 1 7 completed success 00 2)"; jobs 1 build=failure@1 build=success@2 late=cancelled@1!
eq "a passing re-run settles the job it repeats and one that never ran" "0 final passed" "$(rd)"
fresh; runs "$(run 1 7 completed failure 00 2)"; jobs 1 build=failure@1 test=failure@1 build=success@2
eq "a red job the re-run didn't repeat still counts" "0 final failed test" "$(rd)"
fresh; runs "$(run 1 7 completed success 00)" "$(run 2 8 completed failure 00 | jq -c --arg h "$H2" '.head_sha = $h')"; jobs 1 build=success
eq "a run of another head is no part of this one" "0 final passed" "$(rd)"

echo "== required checks =="
green() { fresh; runs "$(run 1 7 completed success 00)" "$(run 2 8 completed skipped 00)"; jobs 1 build=success; jobs 2 deploy=skipped; }
green; required build@15368
eq "one an Actions job answers passes" "0 final passed" "$(rd)"
green; required ext/ci; statuses ext/ci=success
eq "one a status answers passes" "0 final passed" "$(rd)"
green; required build deploy
eq "one a skipped run's job answers passes" "0 final passed" "$(rd)"
green; required build cla/external
eq "one only a check run could answer is unreadable, never passed" "2 unreadable cla/external" "$(rd) $(unread)"
eq "  ... and no row says otherwise" "none" "$([ -e "$T/d/cr.row" ] && echo row || echo none)"
eq "  ... nor does the next read" "2 unreadable cla/external" "$(rd) $(unread)"
[[ unreadable =~ $RE_CHECKS_DETAIL ]]; eq "  ... in a detail the watcher's line may carry" 0 $?
green; required build@999
eq "one pinned to another app is unreadable, though a job has its name" "2 unreadable build" "$(rd) $(unread)"
green; required ext/ci@15368; statuses ext/ci=success
eq "one pinned to Actions isn't answered by a status" "2 unreadable ext/ci" "$(rd) $(unread)"
green; echo '[{"type": "required_status_checks", "parameters": {"required_status_checks": [{"context": "sec/scan"}]}}]' > "$F/rules.json"
eq "a ruleset's counts as well" "2 unreadable sec/scan" "$(rd) $(unread)"
green; echo '[{"type": "code_scanning"}]' > "$F/rules.json"
eq "a rule that names no check is unreadable" "2 unreadable the ruleset rule code_scanning" "$(rd) $(unread)"
green; fail rules 'gh: Upgrade to GitHub Pro or make this repository public to enable this feature. (HTTP 403)'
eq "a plan without rulesets has none" "0 final passed" "$(rd)"
green; fail rules "$DENIED"
eq "refused rules are unreadable" "2 unreadable the required checks of main" "$(rd) $(unread)"
green; fail branch "$DENIED"
eq "a refused branch is too" "2 unreadable the required checks of main" "$(rd) $(unread)"
green; fail branch 'gh: Bad Gateway (HTTP 502)'
eq "a server error on the branch is a failed read" "1 gh-exit-1,http-502" "$(rd)"
green; required cla/external; jobs 1 build=failure
eq "a failure comes before an unreadable check" "0 final failed build" "$(rd)"

green; jq -c '.base.ref = "release+1"' "$F/pr.json" > "$T/k" && cp "$T/k" "$F/pr.json"
eq "a base branch no route can name leaves the set unreadable" "2 unreadable the required checks of release+1" "$(rd) $(unread)"
jobs 1 build=failure
eq "  ... and a failure is still one" "0 final failed build" "$(rm -rf "$T/state"; rd)"

green; jq -c 'del(.base)' "$F/pr.json" > "$T/k" && cp "$T/k" "$F/pr.json"
eq "  ... and so does a pull request that names none" "2 unreadable the required checks of the base branch" "$(rd) $(unread)"
fail runs "$DENIED"
eq "  ... whose refused runs are still a refusal" "2 gh-exit-1,http-403" "$(rm -rf "$T/state"; rd)"

echo "== when it finished =="
latest() { rd > /dev/null; cut -f5 "$T/d/cr.row"; }
green; eq "a finish is dated by its latest job" "2026-12-01T10:00:00Z" "$(latest)"
fresh; runs "$(run 1 7 completed failure 00)" "$(run 2 8 completed failure 00)"; jobs 1 build=failure; none 2
eq "a red run with no job by its own last change" "2026-12-01T10:01:30Z" "$(latest)"

echo "== jobs GitHub leaves incomplete =="
# unended <run id> <job>: that job has finished with no conclusion.
unended() { jq -c --arg n "$2" '(.jobs[] | select(.name == $n)).conclusion = null' "$F/jobs-$1.json" > "$T/k" && cp "$T/k" "$F/jobs-$1.json"; }
# just_now: the runs changed just now.
just_now() { changed 0; }
# changed <seconds>: the runs changed that long ago.
changed() { jq -c --argjson s "$1" '.workflow_runs[].updated_at = (now - $s | floor | todate)' "$F/runs.json" > "$T/k" && cp "$T/k" "$F/runs.json"; }
kept_answer() { jq -c 'has("joined")' "$KEPT"; }
green; none 1
eq "a green run that lists no job is unreadable, never passed" "2 unreadable the jobs of wf7" "$(rd) $(unread)"
eq "  ... and not kept" "false" "$(kept_answer)"
just_now
eq "  ... and read again while the run has just finished" "1 shape" "$(rd)"
changed 540
eq "  ... nine minutes after its last change still" "1 shape" "$(rd)"
changed 660
eq "  ... but not after eleven" "2 unreadable" "$(rd)"
jobs 1 build=success
eq "  ... until the job is there" "0 final passed" "$(rd)"
green; required build; unended 1 build
eq "a finished job with no conclusion is unreadable, though a required check has its name" \
    "2 unreadable the result of build" "$(rd) $(unread)"
eq "  ... and not kept" "false" "$(kept_answer)"
just_now
eq "  ... and read again while its run has just finished" "1 shape" "$(rd)"
jobs 1 build=success
eq "  ... until the conclusion is there" "0 final passed" "$(rd)"
green; required deploy; unended 2 deploy
eq "  ... in a skipped run that is asked for a required check too" "2 unreadable the result of deploy" "$(rd) $(unread)"
fresh; runs "$(run 1 7 completed success 00)" "$(run 2 8 completed failure 00)"; none 1; jobs 2 lint=failure
eq "a failure comes before either" "0 final failed lint" "$(rd)"
fresh; runs "$(run 1 7 completed failure 00)"; none 1; just_now
eq "a red run that lists no job fails at once" "0 final failed wf7" "$(rd)"
fresh; runs "$(run 1 7 completed success 00)" "$(run 2 8 completed success 00)"; none 1; none 2; just_now
jq -c '.workflow_runs[0].updated_at = "2026-12-01T10:01:30Z"' "$F/runs.json" > "$T/k" && cp "$T/k" "$F/runs.json"
eq "one incomplete run that just finished keeps the read going, an old one beside it" "1 shape" "$(rd)"
fresh; runs "$(run 1 7 completed success 00)"; jobs 1 build=skipped docs=skipped
both "a run whose jobs were all skipped is a finish" "0 final passed"
fresh; runs "$(run 1 7 completed skipped 00)"; jobs 1 build=skipped docs=skipped
both "  ... and so is one GitHub calls skipped as a whole" "0 final passed"

green; runs "$(run 1 7 completed success 00 2)"; jobs 1 build=failure; just_now
eq "a job list behind a re-run is read again, never a failure" "1 shape" "$(rd)"
jobs 1 build=failure build=success@2
eq "  ... until the re-run's jobs are there" "0 final passed" "$(rd)"
jobs 1 build=failure; rm -rf "$T/state"; changed 660
eq "  ... and judged as it stands after ten minutes" "0 final failed build" "$(rd)"

echo "== a head with no run and no status =="
# quiet <seconds>: the pull request last changed that long ago.
quiet() { jq -c --argjson s "$1" '.updated_at = (now - $s | floor | todate)' "$F/pr.json" > "$T/k" && cp "$T/k" "$F/pr.json"; }
fresh; required cla/external; quiet 540
eq "it is open at first, though another app's check is required" "0 open passed" "$(rd)"
eq "  ... with no rule asked for" "pr checks runs status" "$(calls)"
quiet 660
eq "  ... and unreadable once nothing changed for ten minutes" "2 unreadable cla/external" "$(rd) $(unread)"
rd > /dev/null; eq "  ... which is kept" "pr runs status" "$(calls)"
runs "$(run 1 7 in_progress - 00)"
eq "  ... until a run starts" "0 open passed" "$(rd)"
fresh; required cla/external; quiet 660; rd > /dev/null; pr "$H2"; quiet 0
eq "  ... and not for the next head" "0 open passed" "$(rd)"
fresh; required cla/external; quiet 660; runs "$(run 1 7 completed success 00)"; jobs 1 build=success
jq -c '.jobs[0] += {status: "in_progress", conclusion: null}' "$F/jobs-1.json" > "$T/k" && cp "$T/k" "$F/jobs-1.json"
eq "a head with a run is open while a job of it is listed as going, however quiet" "0 open passed" "$(rd)"
fresh; quiet 660
eq "with no check required it stays open" "0 open passed" "$(rd)"
rd > /dev/null; eq "  ... at three requests" "pr runs status" "$(calls)"

echo "== the requests, and what is kept =="
green
rd > /dev/null
eq "the first read of a finish" "pr checks runs status jobs-1 branch rules" "$(calls)"
rd > /dev/null
eq "the next asks for no check runs, job or rule again" "pr runs status" "$(calls)"
eq "  ... and answers the same" "0 final passed" "$(rd)"
runs "$(run 1 7 completed failure 00 2)" "$(run 2 8 completed skipped 00)"; jobs 1 build=failure@2
eq "a re-run that failed at the same head is read afresh" "0 final failed build" "$(rd)"
eq "  ... from its jobs" "pr runs status jobs-1" "$(calls)"
runs "$(run 1 7 in_progress - 00 3)" "$(run 2 8 completed skipped 00)"
eq "a re-run still going opens the head" "0 open passed" "$(rd)"
eq "  ... at three requests" "pr runs status" "$(calls)"
runs "$(run 1 7 completed success 00 3)" "$(run 2 8 completed skipped 00)"; jobs 1 build=failure@2 build=success@3
eq "  ... and one that passed turns it green again" "0 final passed" "$(rd)"
statuses ext/ci=error
eq "a new status is read afresh" "0 final failed ext/ci" "$(rd)"
green; required other; mv "$F/branch.json" "$F/branch-next.json"; required; rd > /dev/null
jq -c '.base.ref = "next"' "$F/pr.json" > "$T/k" && cp "$T/k" "$F/pr.json"
eq "a new base branch is read afresh, with its own required checks" "2 unreadable other" "$(rd) $(unread)"
green; rd > /dev/null
jq -c '.at -= 3601' "$KEPT" > "$T/k" && cp "$T/k" "$KEPT"; rd > /dev/null
eq "a result over an hour old is read again" "pr runs status jobs-1 branch rules" "$(calls)"
jq -c '.refused_at -= 3601' "$KEPT" > "$T/k" && cp "$T/k" "$KEPT"; rd > /dev/null
eq "a refusal over an hour old is asked about again" "pr checks runs status jobs-1 branch rules" "$(calls)"
echo '{"pr": ' > "$KEPT"
eq "a broken file is ignored" "0 final passed" "$(rd)"
jq -c 'del(.joined)' "$KEPT" > "$T/k" && cp "$T/k" "$KEPT"
eq "  ... and one with no result in it" "0 final passed" "$(rd)"
cat "$KEPT" "$KEPT" > "$T/k" && cp "$T/k" "$KEPT"
eq "  ... and one that holds two" "0 final passed" "$(rd)"
rm -rf "$T/state"; : > "$T/state"
eq "a file that can't be written costs requests, not the answer" "0 final passed" "$(rd 2> /dev/null)"
green; fail jobs-1 'gh: Bad Gateway (HTTP 502)'
eq "a server error on the jobs is a failed read" "1 gh-exit-1,http-502" "$(rd)"
eq "  ... asked twice" "pr checks runs status jobs-1 jobs-1" "$(calls)"
rm "$F/jobs-1.err"
eq "  ... and not kept as a result" "0 final passed" "$(rd)"
green; jq -c '.total_count = 5' "$F/jobs-1.json" > "$T/k" && cp "$T/k" "$F/jobs-1.json"
eq "a cut-short list of jobs is a failed read, never a pass" "1 shape" "$(rd)"

echo "== which refusals fall back =="
for m in 'gh: API rate limit exceeded for user (HTTP 403)' 'gh: Too Many Requests (HTTP 429)' 'gh: Bad Gateway (HTTP 502)' 'gh: error connecting to api.github.com'; do
    green; fail checks "$m"
    eq "not: $m" "1 pr checks" "$(rd | cut -d' ' -f1) $(calls)"
done
green; fail checks 'gh: API rate limit exceeded for user (HTTP 403)'; rd > /dev/null
eq "  ... a rate limit is still read as one" "1" "$CR_QUOTA"
for m in 'gh: Bad credentials (HTTP 401)' 'gh: Not Found (HTTP 404)'; do
    green; fail checks "$m"
    eq "not: $m" "2 pr checks" "$(rd | cut -d' ' -f1) $(calls)"
done
green; fail runs 'gh: Not Found (HTTP 404)'
eq "the runs refused too is a refusal, with the check runs' detail" "2 gh-exit-1,http-403" "$(rd)"
eq "  ... and nothing is kept" "none" "$([ -e "$KEPT" ] && echo kept || echo none)"
green; fail runs 'gh: API rate limit exceeded for user (HTTP 403)'; rd > /dev/null
eq "a rate limit on the runs is one" "1" "$CR_QUOTA"
green; fail status "$DENIED"
eq "statuses refused beside readable runs is a refusal" "2 gh-exit-1,http-403" "$(rd)"
green; fail jobs-1 "$DENIED"
eq "  ... and so are the jobs" "2 gh-exit-1,http-403" "$(rd)"
green; fail pr "$DENIED"
eq "a refused pull request is a refusal" "2 gh-exit-1,http-403" "$(rd)"

echo "== check runs readable =="
green; rm "$F/checks.err"; as_checks; required cla/external
eq "a pass reads what it always did" "0 final passed" "$(rd)"
eq "  ... three requests" "pr checks status" "$(calls)"
jobs 1 build=failure; as_checks
eq "a failure too" "0 final failed build" "$(rd)"
eq "  ... with the runs for a replaced one" "pr checks status runs" "$(calls)"
eq "  ... and nothing is kept" "none" "$([ -e "$KEPT" ] && echo kept || echo none)"

echo
echo "checks-read: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
