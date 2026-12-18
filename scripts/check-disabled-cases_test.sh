#!/usr/bin/env bash
# check-disabled-cases_test.sh -- scripts/check-disabled-cases.sh, offline.
#
# gh is the stand-in from scripts/lib/gh-issue-testlib.sh, so no token and no
# network are needed. Each case builds a scratch git checkout with
# GITHUB_REPOSITORY=acme/widgets (or an origin remote) and runs the check
# with --root.
#
# Passes: no calls (no gh call at all); an open issue (no warning, the gh
# call is `issue view --repo acme/widgets --json state,url -- 12`, each part
# its own argument); a closed issue (exit 0, a warning naming the case id,
# the issue and the file and line); a call continued over two lines; one
# lookup for two calls naming the same issue; the owner read from an https
# or ssh origin remote when GITHUB_REPOSITORY is unset; a call in a comment,
# a heredoc, an excluded fixture file or an untracked file is not read.
#
# Fails, naming the ref and the file and line: a lookup failure (the issue
# doesn't exist), a rate limit, a transferred issue, a non-literal ref ($VAR,
# $(...), a backquote), an unquoted #<n>, a call with no ref, each grammar
# violation (a leading zero, an option-looking owner or repo such as --repo or
# -x, an owner with no repo, a bare number), a foreign owner, and an owner
# that can't be found. None of the refused refs reaches gh. Text echoed into
# an annotation is cleaned: a leading `::` dropped, cut at 200 characters.
#
# Usage: bash scripts/check-disabled-cases_test.sh
set -uo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
CHECK="$HERE/check-disabled-cases.sh"
. "$HERE/lib/gh-issue-testlib.sh" || exit 1
T=$(mktemp -d "${TMPDIR:-/tmp}/check-disabled-cases-test.XXXXXX") || exit 1
T=$(cd -P "$T" && pwd -P) || exit 1
trap 'case "$T" in */check-disabled-cases-test.*) rm -rf "$T" ;; esac' EXIT
PASS=0 FAIL=0
ok() { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }

G="$T/gh"
gh_issue_stand_in "$G" || exit 1
NL=$'\n'
CD='. "$(dirname "$0")/../scripts/lib/case-disabled.sh" || exit 1'
N=0
# root [<origin url>]: a fresh checkout in R, the stand-in's answers and log
# cleared.
root() {
    N=$((N + 1)); R="$T/r$N"
    mkdir -p "$R" || exit 1
    git -C "$R" init -q || exit 1
    [ -z "${1:-}" ] || git -C "$R" remote add origin "$1"
    case "$G" in */check-disabled-cases-test.*/gh) rm -rf "$G/issue-state"; rm -f "$G/calls.log" ;; esac
}
# put <path under R> <text>: a tracked file holding the text, each <NL> a newline.
put() {
    mkdir -p "$(dirname "$R/$1")"
    printf '%s\n' "${2//<NL>/$NL}" > "$R/$1"
    git -C "$R" add -- "$1"
}
# run [<GITHUB_REPOSITORY>]: the check on R; OUT and RC.
run() {
    # The check's job-summary line goes to a file of the test's own, never to
    # the summary of the CI job running this test.
    : > "$T/summary"
    OUT=$(GITHUB_REPOSITORY="${1-acme/widgets}" GITHUB_STEP_SUMMARY="$T/summary" \
        bash "$CHECK" --root "$R" 2>&1); RC=$?
    SUMMARY=$(cat "$T/summary")
}
calls() { [ -f "$G/calls.log" ] && cat "$G/calls.log"; return 0; }
has() { case "$OUT" in *"$1"*) return 0 ;; esac; return 1; }

# refused <name> <needle>: the check exits 1, its output holds the needle, and
# gh was never asked.
refused() {
    if [ "$RC" -eq 1 ] && has "$2" && [ -z "$(calls)" ]; then ok "$1"
    else bad "$1" "rc=$RC calls=[$(calls)] wanted 1 and \"$2\": $OUT"; fi
}

echo "== what passes =="
root; put a/x_test.sh 'echo ok'
run
if [ "$RC" -eq 0 ] && has "0 disabled case(s)" && [ ! -f "$G/calls.log" ]; then ok "no calls: passes with no gh call"
else bad "no calls: passes with no gh call" "rc=$RC: $OUT"; fi

root; put a/x_test.sh "$CD<NL>case_disabled 3 '#12' \"flaky on loaded runners\""
gh_issue_state "$G" acme/widgets 12 OPEN
run
if [ "$RC" -eq 0 ] && ! has "::warning" && ! has "::error" \
    && [ "$(calls)" = "issue view --repo acme/widgets --json state,url -- 12" ]; then
    ok "an open issue: passes, no warning, one gh call with each part its own argument"
else bad "an open issue: passes, no warning, one gh call with each part its own argument" "rc=$RC calls=[$(calls)]: $OUT"; fi
# The argument shape, read one argument at a time from a stand-in of our own.
mkdir -p "$T/argv" && printf '#!/bin/sh\nfor a in "$@"; do printf "[%%s]" "$a"; done > "%s/argv/args"\necho "{\\"state\\":\\"OPEN\\",\\"url\\":\\"https://github.com/acme/widgets/issues/12\\"}"\n' "$T" > "$T/argv/gh"
chmod +x "$T/argv/gh"
OUT=$(PATH="$T/argv:$PATH" GITHUB_REPOSITORY=acme/widgets bash "$CHECK" --root "$R" 2>&1); RC=$?
if [ "$RC" -eq 0 ] && [ "$(cat "$T/argv/args")" = "[issue][view][--repo][acme/widgets][--json][state,url][--][12]" ]; then
    ok "the lookup's arguments are issue view --repo <owner>/<repo> --json state,url -- <n>"
else bad "the lookup's arguments are issue view --repo <owner>/<repo> --json state,url -- <n>" "rc=$RC args=$(cat "$T/argv/args" 2>/dev/null): $OUT"; fi

root; put a/x_test.sh "$CD<NL>if case_disabled 15 acme/widgets#7 \"races on loaded runners\"; then<NL>    :<NL>fi"
gh_issue_state "$G" acme/widgets 7 CLOSED
run
if [ "$RC" -eq 0 ] && has "::warning::a/x_test.sh:2: case 15 is disabled against acme/widgets#7, which is closed; re-enable the case" \
    && ! has "::error"; then
    ok "a closed issue: passes with a warning naming the case, the issue and the file and line"
else bad "a closed issue: passes with a warning naming the case, the issue and the file and line" "rc=$RC: $OUT"; fi

root; put a/x_test.sh "$CD<NL>x=1; case_disabled 3 \\<NL>    '#12' flaky<NL>case_disabled 4 acme/widgets#12 slow"
gh_issue_state "$G" acme/widgets 12 CLOSED
run
if [ "$RC" -eq 0 ] && has "::warning::a/x_test.sh:2: case 3 is disabled against #12" \
    && has "::warning::a/x_test.sh:4: case 4 is disabled against acme/widgets#12" \
    && [ "$(calls | grep -c 'issue view')" -eq 1 ] && has "2 disabled case(s), 2 against a closed issue"; then
    ok "a call after ; and continued over two lines is read, and one issue is looked up once"
else bad "a call after ; and continued over two lines is read, and one issue is looked up once" "rc=$RC calls=[$(calls)]: $OUT"; fi

for origin in https://github.com/acme/widgets.git git@github.com:acme/widgets.git; do
    root "$origin"; put a/x_test.sh "$CD<NL>case_disabled 3 '#12' flaky"
    gh_issue_state "$G" acme/widgets 12 OPEN
    run ""
    if [ "$RC" -eq 0 ] && [ "$(calls)" = "issue view --repo acme/widgets --json state,url -- 12" ]; then
        ok "with no GITHUB_REPOSITORY, the owner comes from the origin remote ($origin)"
    else bad "with no GITHUB_REPOSITORY, the owner comes from the origin remote ($origin)" "rc=$RC calls=[$(calls)]: $OUT"; fi
done

root
put a/x_test.sh "# case_disabled 3 '#99' flaky<NL>cat > \"\$T/s.sh\" <<'EOF'<NL>case_disabled 3 '#99' flaky<NL>EOF<NL>echo \"case_disabled 3 '#99' flaky\""
put scripts/lib/case-disabled.sh "case_disabled() { :; }<NL>case_disabled 1 '#99' fixture"
put scripts/check-disabled-cases_test.sh "case_disabled 1 '\$X' fixture"
printf '%s\n' "case_disabled 1 '#99' untracked" > "$R/a/untracked_test.sh"
run
if [ "$RC" -eq 0 ] && has "0 disabled case(s)" && [ -z "$(calls)" ]; then
    ok "a call in a comment, a heredoc, quoted text, an excluded fixture file or an untracked file is not read"
else bad "a call in a comment, a heredoc, quoted text, an excluded fixture file or an untracked file is not read" "rc=$RC calls=[$(calls)]: $OUT"; fi

echo "== lookups that fail =="
root; put a/x_test.sh "$CD<NL>case_disabled 3 '#12' flaky"
run
if [ "$RC" -eq 1 ] && has "::error::a/x_test.sh:2: case 3: #12: the lookup failed: GraphQL: Could not resolve"; then
    ok "a missing or deleted issue fails, naming the ref and the file and line"
else bad "a missing or deleted issue fails, naming the ref and the file and line" "rc=$RC: $OUT"; fi

root; put a/x_test.sh "$CD<NL>case_disabled 3 '#12' flaky"
gh_issue_state_fail "$G" acme/widgets 12 "GraphQL: API rate limit exceeded for user ID 1."
run
if [ "$RC" -eq 1 ] && has "::error::a/x_test.sh:2: case 3: #12: the lookup was rate limited"; then
    ok "a rate limit fails, naming the ref and the file and line"
else bad "a rate limit fails, naming the ref and the file and line" "rc=$RC: $OUT"; fi

root; put a/x_test.sh "$CD<NL>case_disabled 3 '#12' flaky"
gh_issue_state "$G" acme/widgets 12 OPEN https://github.com/acme/other/issues/40
run
if [ "$RC" -eq 1 ] && has "::error::a/x_test.sh:2: case 3: #12: GitHub answers for it at https://github.com/acme/other/issues/40, so it was transferred"; then
    ok "a transferred issue fails, naming the ref and the file and line"
else bad "a transferred issue fails, naming the ref and the file and line" "rc=$RC: $OUT"; fi

root; put a/x_test.sh "$CD<NL>case_disabled 3 '#12' flaky"
gh_issue_state "$G" acme/widgets 12 MERGED
run
if [ "$RC" -eq 1 ] && has "case 3: #12: its state is MERGED"; then ok "a state other than OPEN or CLOSED fails"
else bad "a state other than OPEN or CLOSED fails" "rc=$RC: $OUT"; fi

echo "== the job summary =="
root; put a/x_test.sh "$CD<NL>case_disabled 3 '#12' flaky"
gh_issue_state_fail "$G" acme/widgets 12 "GraphQL: API rate limit exceeded for user ID 1."
run
case "$SUMMARY" in
    "check-disabled-cases: 1 disabled case(s), 0 against a closed issue; failed: "*)
        ok "a failed check says failed in the job summary" ;;
    *) bad "a failed check says failed in the job summary" "rc=$RC summary=[$SUMMARY]" ;;
esac

root; put a/x_test.sh "$CD<NL>case_disabled 3 '#12' flaky"
gh_issue_state "$G" acme/widgets 12 CLOSED
run
if [ "$RC" -eq 0 ] && [ "$SUMMARY" = "check-disabled-cases: 1 disabled case(s), 1 against a closed issue" ]; then
    ok "a passing check writes its count to the job summary, with no failure"
else bad "a passing check writes its count to the job summary, with no failure" "rc=$RC summary=[$SUMMARY]"; fi

echo "== refs that never reach gh =="
root; put a/x_test.sh "$CD<NL>case_disabled 3 \"\$REF\" flaky"; run
refused "a \$VAR ref fails as not a literal" "::error::a/x_test.sh:2: case 3: the issue ref \$REF is not a literal"
root; put a/x_test.sh "$CD<NL>case_disabled 3 \"\$(cat ref)\" flaky"; run
refused "a \$(...) ref fails as not a literal" "a/x_test.sh:2: case 3: the issue ref"
root; put a/x_test.sh "$CD<NL>case_disabled 3 \`cat ref\` flaky"; run
refused "a backquoted ref fails as not a literal" "is not a literal"
root; put a/x_test.sh "$CD<NL>case_disabled 3 #12 flaky"; run
refused "an unquoted #<n> fails as a comment" "::error::a/x_test.sh:2: case 3: the issue ref is an unquoted #<n>"
root; put a/x_test.sh "$CD<NL>case_disabled 3"; run
refused "a call with no ref fails" "a/x_test.sh:2: case 3: case_disabled has no issue ref"
for ref in '#012' '--repo/widgets#1' 'acme/-x#1' '-x#1' 'acme#1' '12' 'acme/widgets#' 'acme/wid gets#1'; do
    root; put a/x_test.sh "$CD<NL>case_disabled 3 '$ref' flaky"; run
    refused "the ref '$ref' breaks the grammar" "::error::a/x_test.sh:2: case 3: the issue ref $ref is not #<n> or <owner>/<repo>#<n>"
done
root; put a/x_test.sh "$CD<NL>case_disabled 3 other/widgets#1 flaky"; run
refused "a foreign owner fails" "::error::a/x_test.sh:2: case 3: the issue ref other/widgets#1 names the owner other, not this repository's owner acme"
root; put a/x_test.sh "$CD<NL>case_disabled 3 '#12' flaky"; run ""
refused "with no GITHUB_REPOSITORY and no origin, the owner is unknown" "a/x_test.sh:2: case 3: this repository's owner is unknown"

echo "== annotation text =="
long=$(printf 'a%.0s' $(seq 1 300))
root; put a/x_test.sh "$CD<NL>case_disabled '::warning::evil' '${long}#1' flaky"; run
if [ "$RC" -eq 1 ] && has "case warning::evil: the issue ref aaaa" && ! has "$(printf 'a%.0s' $(seq 1 201))"; then
    ok "a leading :: is dropped and the echoed ref is cut at 200 characters"
else bad "a leading :: is dropped and the echoed ref is cut at 200 characters" "rc=$RC: $OUT"; fi

echo "== usage =="
OUT=$(bash "$CHECK" --root "$T/nowhere" 2>&1); RC=$?
if [ "$RC" -eq 2 ]; then ok "a missing root is 2"; else bad "a missing root is 2" "rc=$RC: $OUT"; fi

echo
echo "Results: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
