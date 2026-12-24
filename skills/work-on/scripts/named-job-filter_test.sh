#!/usr/bin/env bash
# named-job-filter_test.sh -- when a verification map row names a hosted job
# whose workflow has a path filter, does run-verification.sh --plan leave the
# check to that job only for a change that starts it, and run the check here
# for one the filter leaves out?
# Part of the work-on skill
#
# Builds one throwaway repository under $TMPDIR, pushed to a bare origin, with
# a koto stand-in that keeps context keys as files and a gh stand-in that
# answers nothing. Nothing here reaches the network, and --plan starts nothing.
#
# Cases:
#   - a change the filter admits is left to the named job;
#   - a change it leaves out runs the check here, the recorded reason naming
#     the workflow and its paths filter;
#   - a `**/` filter admits a file at the root, as GitHub's does, for a job
#     the map names and for one the plan finds;
#   - a named job no workflow has still holds the run.
#
# Usage: named-job-filter_test.sh
# Exit codes: 0 all pass, 1 any failed, 2 the harness could not run.

set -u
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
RV="$SCRIPT_DIR/run-verification.sh"

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }
eq() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1: want [$2], got [$3]"; fi; }
has() { case "$3" in *"$2"*) pass "$1" ;; *) fail "$1: [$2] not in [$3]" ;; esac; }

for tool in git jq; do
    command -v "$tool" >/dev/null 2>&1 || { echo "$tool is required to run this suite" >&2; exit 2; }
done
case "$(yq --version 2>&1)" in
    *mikefarah/yq*' version v4.'* | *mikefarah/yq*' version 4.'*) ;;
    *) suite_skip "mikefarah yq v4 not on PATH -- the workflows can't be read, so no named job can be checked" ;;
esac

WORKDIR=$(mktemp -d "${TMPDIR:-/tmp}/named-job-filter-test.XXXXXX") || exit 2
WORKDIR=$(cd "$WORKDIR" && pwd -P) || exit 2
cleanup() { cd / && [ -n "${WORKDIR:-}" ] && rm -rf "$WORKDIR"; return 0; }
ktg_on_exit cleanup

export HOME="$WORKDIR/home"
export XDG_STATE_HOME="$WORKDIR/state"
unset SHIRABE_VERIFY_FULL SHIRABE_VERIFY_BASE CI_WAIT
mkdir -p "$HOME" "$WORKDIR/bin"
export GIT_CONFIG_NOSYSTEM=1
git config --global user.email t@example.com
git config --global user.name t
git config --global init.defaultBranch main

cat > "$WORKDIR/bin/koto" <<'EOF'
#!/bin/sh
case "$1 ${2-}" in
    "context add")
        mkdir -p "$KOTO_STUB_STORE/$3"
        if [ "${5-}" = --from-file ]; then cp "$6" "$KOTO_STUB_STORE/$3/$4"; else cat > "$KOTO_STUB_STORE/$3/$4"; fi ;;
    "context exists") [ -f "$KOTO_STUB_STORE/$3/$4" ] ;;
    "context get") [ -f "$KOTO_STUB_STORE/$3/$4" ] || exit 1; cat "$KOTO_STUB_STORE/$3/$4" ;;
    "context remove") rm -f "$KOTO_STUB_STORE/$3/$4" ;;
    *) exit 9 ;;
esac
EOF
printf '#!/bin/sh\nexit 9\n' > "$WORKDIR/bin/gh"
chmod +x "$WORKDIR/bin/koto" "$WORKDIR/bin/gh"
export KOTO_STUB_STORE="$WORKDIR/kotostore"
mkdir -p "$KOTO_STUB_STORE"
export PATH="$WORKDIR/bin:$PATH"

# The repository: `named` is on the job its row names, in a workflow filtered
# to src/**; `rooted` is on a named job filtered to **/*.txt, and `found` on
# one the plan finds by its command under the same filter; `gone` names a job
# no workflow has.
REPO="$WORKDIR/repo"
mkdir -p "$REPO/scripts" "$REPO/.claude/shirabe-extensions" "$REPO/.github/workflows"
cd "$REPO" || exit 2
git init -q -b main .
git init -q --bare "$WORKDIR/origin.git" || exit 2
printf '#!/bin/sh\nexit 0\n' > scripts/found.sh
chmod +x scripts/found.sh
workflow() { # <name> <paths filter> <job> <command>
    printf 'name: %s\non:\n  pull_request:\n    paths: ["%s"]\njobs:\n  %s:\n    runs-on: ubuntu-latest\n    steps:\n      - run: %s\n' \
        "$1" "$2" "$3" "$4" > ".github/workflows/$1.yml"
}
workflow tests 'src/**' suite 'echo suite'
workflow rooted '**/*.txt' rooted 'echo rooted'
workflow found '**/*.txt' found 'scripts/found.sh'
jq -n '{schema: "shirabe-verification-map/v1",
    commands: {
        named: {run: ["true"], hosted: [{workflow: ".github/workflows/tests.yml", job: "suite", runs: "named"}]},
        rooted: {run: ["true"], hosted: [{workflow: ".github/workflows/rooted.yml", job: "rooted", runs: "rooted"}]},
        found: {run: ["scripts/found.sh"]},
        gone: {run: ["true"], hosted: [{workflow: ".github/workflows/tests.yml", job: "no-such-job", runs: "gone"}]}},
    entries: [{paths: ["*.txt"], commands: ["rooted", "found"]},
              {paths: ["gone/**"], commands: ["gone"]}],
    default: ["named"]}' > .claude/shirabe-extensions/verification-map.json
git add -A && git commit -q -m init
git remote add origin "$WORKDIR/origin.git"
git push -q origin main || exit 2
git fetch -q origin || exit 2

# plan <session> <path>: a branch from main changing <path>, then --plan.
# Sets RC, OUT and REC_JSON (the record).
plan() {
    git checkout -q -B "$1" origin/main
    mkdir -p "$(dirname "$2")"
    echo change >> "$2"
    git add -A && git commit -q -m "change $2" || exit 2
    OUT=$("$RV" --plan --session "$1" 2>"$WORKDIR/err")
    RC=$?
    REC_JSON=$(cat "$KOTO_STUB_STORE/$1/verification_plan" 2>/dev/null)
}
placed() { printf '%s' "$REC_JSON" | jq -c '[.placements[] | [.check, .place, .job]]' 2>/dev/null; }

echo "--- a named job whose workflow has a path filter"
plan admitted src/a.c
eq "a change the filter admits is left to the job" \
    '0 [["named","hosted",".github/workflows/tests.yml/suite"]]' "$RC $(placed)"

plan left-out lib/a.c
eq "a change it leaves out runs the check here" '1 [["named","local_only",null]]' "$RC $(placed)"
REASON=$(printf '%s' "$REC_JSON" | jq -r '.placements[0].reason' 2>/dev/null)
has "a change it leaves out: the recorded reason names the workflow" ".github/workflows/tests.yml" "$REASON"
has "a change it leaves out: the recorded reason names the filter" "\`paths\` filter" "$REASON"
has "a change it leaves out: the plan's own reason names the workflow" ".github/workflows/tests.yml" \
    "$(printf '%s' "$REC_JSON" | jq -r '.reason' 2>/dev/null)"

echo "--- a filter that starts with **/ and a file at the root"
plan root notes.txt
eq "a root file starts the named job and the found one" \
    '0 [["rooted","hosted",".github/workflows/rooted.yml/rooted"],["found","hosted",".github/workflows/found.yml/found"]]' "$RC $(placed)"

echo "--- a named job no workflow has"
plan gone gone/x.c
eq "it still holds the run" "5 held" "$RC $(printf '%s' "$REC_JSON" | jq -r .resolution 2>/dev/null)"

echo
echo "named-job-filter_test: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
