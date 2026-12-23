#!/usr/bin/env bash
# verified-once_test.sh -- does scripts/verified-once.sh give each verdict
# and cause the design names, with the right exit code, read GitHub with GET
# only, print no path on this machine, and work out --report's figures?
#
# Everything runs under one scratch directory: HOME and XDG_STATE_HOME point
# into it, and `gh` is a stand-in on PATH that serves recorded responses from
# a fixture file, logs every call and refuses any call that is not
# `gh api --method GET <path>`. No real GitHub repository, koto store or
# state directory is read or written.
#
# Cases:
#   - every case in verified-once/fixtures/cases.json: the stand-in serves its
#     responses (and the pull request, built from its body), its records,
#     plan log lines and suite-run lines are written under the scratch state
#     directory, and --pr must print its verdict and exit with its code;
#   - the text form says the same verdict, exit code and missing sources;
#   - a fresh repository: a new checkout with a github.com origin and no
#     state on the machine, --pr with no --repo, gives `once: hosted`, exit 0;
#   - --json redacts a path a record carries;
#   - --report over two repositories: verdict counts, busy-day and all-days
#     medians, and hosted jobs and minutes by platform, against figures
#     worked by hand (fixtures/report.json says how);
#   - GET only: every call the stand-in saw was a GET; a scan of the script
#     finds one `gh` call, the GET wrapper, and no write flag; the scan fails
#     on a copy with a POST added or the wrapper's method removed, and the
#     stand-in refuses that copy's calls at run time;
#   - usage errors exit 2.
#
# Usage: verified-once_test.sh
# Exit codes: 0 all pass, 1 any failed, 2 the harness could not run.

set -u

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
VO="$SCRIPT_DIR/verified-once.sh"
FIX="$SCRIPT_DIR/verified-once/fixtures"

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }
eq() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1: want [$2], got [$3]"; fi; }

for tool in git jq; do
    command -v "$tool" >/dev/null 2>&1 || { echo "$tool is required to run this suite" >&2; exit 2; }
done
[ -x "$VO" ] || { echo "$VO is not executable" >&2; exit 2; }

WORKDIR=$(mktemp -d "${TMPDIR:-/tmp}/verified-once-test.XXXXXX") || exit 2
WORKDIR=$(cd "$WORKDIR" && pwd -P) || exit 2
trap 'rm -rf "$WORKDIR"' EXIT

export HOME="$WORKDIR/home"
export XDG_STATE_HOME="$WORKDIR/state"
export GIT_CONFIG_NOSYSTEM=1
mkdir -p "$HOME" "$WORKDIR/bin"
export GH_STUB_LOG="$WORKDIR/gh.log"
export GH_STUB_FIXTURE="$WORKDIR/fixture.json"
: > "$GH_STUB_LOG"

# The gh stand-in: `api --method GET <path>` only. The response is the
# fixture's value under the path without its query, with `@<sha>` added when
# the query names a head_sha; a path with no value is GitHub's 404.
cat > "$WORKDIR/bin/gh" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$GH_STUB_LOG"
if [ "${1-}" != api ] || [ "${2-}" != --method ] || [ "${3-}" != GET ] || [ $# -ne 4 ]; then
    echo "NONGET $*" >> "$GH_STUB_LOG"
    echo "gh stand-in: refused a call that is not a plain GET: $*" >&2
    exit 97
fi
p=$4
base=${p%%\?*}
key=$base
case "$p" in
    *head_sha=*) sha=${p#*head_sha=}; key="$base@${sha%%&*}" ;;
esac
jq -e --arg k "$key" 'has($k)' "$GH_STUB_FIXTURE" >/dev/null 2>&1 || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
jq --arg k "$key" '.[$k]' "$GH_STUB_FIXTURE"
EOF
chmod +x "$WORKDIR/bin/gh"
export PATH="$WORKDIR/bin:$PATH"

HEAD_SHA=1f0e2d3c4b5a69788796a5b4c3d2e1f00f1e2d3c
CASES="$FIX/cases.json"

# setup_case <name>: the stand-in's fixture and the scratch state for a case.
setup_case() {
    local c=$1 n=0 line
    rm -rf "$XDG_STATE_HOME"
    mkdir -p "$XDG_STATE_HOME"
    jq --arg c "$c" --arg h "$HEAD_SHA" \
        '.[$c] as $x | $x.gh + {("repos/acme/app/pulls/7"): {number: 7, head: {sha: $h}, body: $x.body, merged_at: null, state: "open"}}' \
        "$CASES" > "$GH_STUB_FIXTURE"
    if [ "$(jq --arg c "$c" '.[$c].records // [] | length' "$CASES")" -gt 0 ]; then
        mkdir -p "$XDG_STATE_HOME/shirabe/local-ci/records"
        jq -c --arg c "$c" '.[$c].records[]' "$CASES" > "$WORKDIR/records.jsonl"
        while read -r line; do
            n=$((n + 1))
            printf '%s\n' "$line" > "$XDG_STATE_HOME/shirabe/local-ci/records/20261130T09500${n}Z-1f0e2d3c4b5a-${n}.json"
        done < "$WORKDIR/records.jsonl"
    fi
    if [ "$(jq --arg c "$c" '.[$c].plan_log // [] | length' "$CASES")" -gt 0 ]; then
        mkdir -p "$XDG_STATE_HOME/shirabe/verification-plans"
        jq -c --arg c "$c" '.[$c].plan_log[]' "$CASES" > "$XDG_STATE_HOME/shirabe/verification-plans/2026-11-30.jsonl"
    fi
    if [ "$(jq --arg c "$c" '.[$c].suite_runs // [] | length' "$CASES")" -gt 0 ]; then
        mkdir -p "$XDG_STATE_HOME/shirabe/suite-runs"
        jq -c --arg c "$c" '.[$c].suite_runs[]' "$CASES" > "$XDG_STATE_HOME/shirabe/suite-runs/2026-11-30.jsonl"
    fi
}

echo "--- every verdict and cause, against fixtures"
for c in $(jq -r 'keys[]' "$CASES"); do
    setup_case "$c"
    OUT=$("$VO" --pr 7 --repo acme/app --json < /dev/null 2>"$WORKDIR/err")
    RC=$?
    eq "$c: verdict" "$(jq -r --arg c "$c" '.[$c].expect.verdict' "$CASES")" "$(printf '%s' "$OUT" | jq -r .verdict 2>/dev/null)"
    eq "$c: exit code" "$(jq -r --arg c "$c" '.[$c].expect.exit' "$CASES")" "$RC"
    TXT=$("$VO" --pr 7 --repo acme/app < /dev/null 2>/dev/null)
    eq "$c: the text form exits the same" "$RC" "$?"
    case "$TXT" in
        "acme/app#7 at 1f0e2d3c4b5a: $(jq -r --arg c "$c" '.[$c].expect.verdict' "$CASES")"*) pass "$c: the text form's first line" ;;
        *) fail "$c: the text form printed [$TXT]" ;;
    esac
done

echo "--- what the verdicts carry"
setup_case hosted-once
OUT=$("$VO" --pr 7 --repo acme/app --json < /dev/null)
eq "hosted-once: jobs by the platform each ran on, the skipped one not counted" '{"linux":1,"macos":1}' \
    "$(printf '%s' "$OUT" | jq -c .hosted.jobs)"
eq "hosted-once: macOS seconds" 1200 "$(printf '%s' "$OUT" | jq .hosted.secs.macos)"
eq "hosted-once: the missing sources are named" \
    '["signoff statuses: none posted at the head","run-once ledger: not read (no signoff at the head)","local-ci records: no record store on this machine","plan log: none on this machine","suite-run lines: no suite-run log on this machine"]' \
    "$(printf '%s' "$OUT" | jq -c .sources)"
setup_case hosted-retry
OUT=$("$VO" --pr 7 --repo acme/app --json < /dev/null)
eq "hosted-retry: the failed job's retry counts as a second execution of one check" 2 \
    "$(printf '%s' "$OUT" | jq '.checks[] | select(.check == ".github/workflows/ci.yml/test") | .hosted')"
eq "hosted-retry: the carried job counts once" 1 \
    "$(printf '%s' "$OUT" | jq '.checks[] | select(.check == ".github/workflows/ci.yml/lint") | .hosted')"
setup_case local-unsigned
OUT=$("$VO" --pr 7 --repo acme/app --json < /dev/null)
eq "local-unsigned: the record fields #2348 will add are named absent" \
    "record pr and caller fields: absent (the records predate them)" \
    "$(printf '%s' "$OUT" | jq -r '.sources[] | select(startswith("record pr"))')"
eq "local-unsigned: the plan log is read" "plan log: local at the head" \
    "$(printf '%s' "$OUT" | jq -r '.sources[] | select(startswith("plan log"))')"

echo "--- redaction"
setup_case local-rerun
OUT=$("$VO" --pr 7 --repo acme/app --json < /dev/null)
case "$OUT" in
    *"/Users/"*|*"$WORKDIR"*|*"$HOME"*) fail "redaction: a path on this machine was printed" ;;
    *) pass "redaction: no path on this machine is printed" ;;
esac
eq "redaction: the record's path is rewritten" '["pinned tool found at <path>"]' \
    "$(printf '%s' "$OUT" | jq -c '.checks[] | select(.check == "local:u2") | .reasons')"
eq "redaction: records are named by base name" true \
    "$(printf '%s' "$OUT" | jq '[.checks[] | .records[]?] | all(contains("/") | not)')"

echo "--- a fresh repository"
setup_case hosted-once
rm -rf "$XDG_STATE_HOME"
FRESH="$WORKDIR/fresh"
mkdir -p "$FRESH"
git -C "$FRESH" init -q
git -C "$FRESH" remote add origin https://github.com/acme/app.git
FRESH_OUT=$(cd "$FRESH" && "$VO" --pr 7 < /dev/null 2>&1)
RC=$?
eq "fresh repository: --pr with no --repo exits 0" 0 "$RC"
eq "fresh repository: once: hosted" "acme/app#7 at 1f0e2d3c4b5a: once: hosted" "$(printf '%s\n' "$FRESH_OUT" | sed -n 1p)"
printf '%s\n' "$FRESH_OUT" | sed 's/^/    | /'

echo "--- the report"
rm -rf "$XDG_STATE_HOME"
jq '.gh' "$FIX/report.json" > "$GH_STUB_FIXTURE"
REP=$("$VO" --report --since 2026-11-25 --until 2026-11-30 --repo acme/app --repo acme/lib --json < /dev/null 2>"$WORKDIR/err")
eq "report: exits 0" 0 "$?"
rq() { printf '%s' "$REP" | jq -c "$1" 2>/dev/null; }
eq "report: acme/app's heads (the one updated before the window left out)" 3 "$(rq '.repositories["acme/app"].heads')"
eq "report: acme/app's verdicts" '{"once":3}' "$(rq '.repositories["acme/app"].verdicts')"
eq "report: acme/app's busy days" '[1,2]' "$(rq '[.repositories["acme/app"].busy_days, .repositories["acme/app"].days]')"
eq "report: acme/app's busy-day median wait" 40.5 "$(rq '.repositories["acme/app"].busy_day_median_wait_min')"
eq "report: acme/app's busy-day median wait over the longest job" 10.5 "$(rq '.repositories["acme/app"].busy_day_median_excess_min')"
eq "report: acme/app's all-days medians" '[40,2]' \
    "$(rq '[.repositories["acme/app"].all_days_median_wait_min, .repositories["acme/app"].all_days_median_excess_min]')"
eq "report: acme/app's hosted jobs by platform" '{"linux":3,"macos":2}' "$(rq '.repositories["acme/app"].hosted_jobs')"
eq "report: acme/app's hosted minutes by platform" '{"linux":80,"macos":40}' "$(rq '.repositories["acme/app"].hosted_minutes')"
eq "report: a head with no pull request on its run is matched by its head" 3 \
    "$(rq '.heads[] | select(.head == "c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3") | .pr')"
eq "report: a retried head waits from its run's creation, not its re-run" '[1,36,21]' \
    "$(rq '[.repositories["acme/lib"].heads, .repositories["acme/lib"].busy_day_median_wait_min, .repositories["acme/lib"].busy_day_median_excess_min]')"
eq "report: the retried head is once, its failed job and retry two Linux jobs" '[{"once":1},{"linux":2}]' \
    "$(rq '[.repositories["acme/lib"].verdicts, .repositories["acme/lib"].hosted_jobs]')"
eq "report: the week's read is not met with four heads" '[4,false]' "$(rq '[.week.heads, .week.pass]')"
TXT=$("$VO" --report --since 2026-11-25 --until 2026-11-30 --repo acme/app --repo acme/lib < /dev/null 2>/dev/null)
case "$TXT" in
    *"acme/app: 3 heads; once 3"*"busy days (1 of 2, at least 1.5 heads): median wait 40.5 min, over the longest job 10.5 min"*"hosted jobs: linux 3 (80 min), macos 2 (40 min)"*) pass "report: the text form" ;;
    *) fail "report: the text form printed [$TXT]" ;;
esac

echo "--- GET only"
CALLS=$(wc -l < "$GH_STUB_LOG" | tr -d ' ')
[ "$CALLS" -gt 0 ] && pass "GET only: the stand-in saw $CALLS calls" || fail "GET only: the stand-in saw no call"
eq "GET only: every call was a GET" 0 "$(grep -c '^NONGET' "$GH_STUB_LOG")"
eq "GET only: every call is api --method GET" "$CALLS" "$(grep -c '^api --method GET ' "$GH_STUB_LOG")"

# get_only <file>: the script's one `gh` call is the GET wrapper, and nothing
# passes a method or a request body through it.
get_only() {
    local f=$1 calls wrapper writes
    calls=$(grep -nE '(^|[^A-Za-z0-9_./-])gh[[:space:]]' "$f" | grep -vE '^[0-9]+:[[:space:]]*#' | grep -vE 'for tool in gh jq')
    wrapper=$(printf '%s\n' "$calls" | grep -cE '^[0-9]+:[[:space:]]*gh api --method GET "\$@"$')
    writes=$(grep -nE 'gh_get .*(-X|--method|--input|--field|--raw-field|[[:space:]]-f[[:space:]]|[[:space:]]-F[[:space:]])' "$f" | grep -vE '^[0-9]+:[[:space:]]*#')
    [ "$(printf '%s\n' "$calls" | grep -c .)" = 1 ] && [ "$wrapper" = 1 ] && [ -z "$writes" ]
}
get_only "$VO" && pass "GET only: the script's one gh call is the GET wrapper" || fail "GET only: the scan found another gh call"
cp "$VO" "$WORKDIR/post.sh"
printf 'gh api -X POST repos/acme/app/statuses/%s -f state=success\n' "$HEAD_SHA" >> "$WORKDIR/post.sh"
get_only "$WORKDIR/post.sh" && fail "GET only: the scan missed an added POST" || pass "GET only: the scan fails on an added POST"
sed 's/gh api --method GET "\$@"/gh api "$@"/' "$VO" > "$WORKDIR/nomethod.sh"
chmod +x "$WORKDIR/nomethod.sh"
get_only "$WORKDIR/nomethod.sh" && fail "GET only: the scan missed a wrapper with no method" || pass "GET only: the scan fails on a wrapper with no method"
setup_case hosted-once
: > "$GH_STUB_LOG"
OUT=$("$WORKDIR/nomethod.sh" --pr 7 --repo acme/app --json < /dev/null 2>/dev/null)
eq "GET only: the stand-in refuses that copy's calls" 1 "$(grep -c '^NONGET' "$GH_STUB_LOG" | tr -d ' ' | sed 's/^[1-9][0-9]*$/1/')"
eq "GET only: and the copy reports the head unclassifiable" unclassifiable "$(printf '%s' "$OUT" | jq -r '.verdict | split(":")[0]')"

echo "--- usage"
"$VO" --pr seven --repo acme/app >/dev/null 2>&1
eq "usage: a pull request that is not a number exits 2" 2 "$?"
"$VO" --report --repo acme/app >/dev/null 2>&1
eq "usage: --report with no --since exits 2" 2 "$?"
"$VO" --pr 7 --repo 'acme/app;x' >/dev/null 2>&1
eq "usage: a repository that is not owner/name exits 2" 2 "$?"
(cd "$WORKDIR" && "$VO" --pr 7 >/dev/null 2>&1)
eq "usage: no --repo outside a github.com checkout exits 2" 2 "$?"

echo
echo "$PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
