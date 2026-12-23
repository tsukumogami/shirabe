#!/usr/bin/env bash
# verification-plan-log_test.sh -- the dated plan log run-verification.sh
# keeps beside the koto session: does --plan append its record, does
# --deferral append the undecided record it writes, does each result written
# for a head append its command outcomes, and does a log that can't be
# written leave every exit as it was?
# Part of the work-on skill
#
# Builds throwaway repositories with a verification map (one command with a
# hosted twin, one without) and a bare origin on a github.com-shaped URL
# rewritten to a local path, so the log's `repository` reads owner/name.
# koto is a stand-in on PATH that keeps context keys as files. Everything
# lives under one scratch directory; HOME and XDG_STATE_HOME point into it.
#
# Cases:
#   - --plan appends one `plan` line to today's UTC file, with the record as
#     koto got it, the session and the repository; the directory is 0700 and
#     the file 0600;
#   - a second --plan appends a second line, never rewriting the first;
#   - --deferral's undecided record is logged as a plan line;
#   - a --start that settles at once (a dirty tree) logs a `result` line;
#   - a supervisor's result, from a detached run, logs a `result` line with
#     each command's id, check and exit status, in the same file;
#   - with the result line's append slowed by seconds, a reader that waits
#     for result.json and then reads the log at once still finds the line;
#   - a checkout with no github.com origin logs `repository: null`;
#   - a plan log directory that is a file: --plan exits as before, says so on
#     stderr, and the record still reaches koto.
#
# Usage: verification-plan-log_test.sh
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

for tool in git jq; do
    command -v "$tool" >/dev/null 2>&1 || { echo "$tool is required to run this suite" >&2; exit 2; }
done
[ -x "$RV" ] || { echo "$RV is not executable" >&2; exit 2; }

WORKDIR=$(mktemp -d "${TMPDIR:-/tmp}/verification-plan-log-test.XXXXXX") || exit 2
WORKDIR=$(cd "$WORKDIR" && pwd -P) || exit 2
cleanup() { [ -n "${WORKDIR:-}" ] && rm -rf "$WORKDIR"; return 0; }
ktg_on_exit cleanup

export HOME="$WORKDIR/home"
export XDG_STATE_HOME="$WORKDIR/state"
unset SHIRABE_VERIFY_FULL SHIRABE_VERIFY_BASE
mkdir -p "$HOME" "$WORKDIR/bin"
export GIT_CONFIG_NOSYSTEM=1
git config --global user.email t@example.com
git config --global user.name t
git config --global init.defaultBranch main
# The origin URL reads as github.com, and git fetches it from a local path.
git config --global url."$WORKDIR/origins/".insteadOf "https://github.com/"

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
chmod +x "$WORKDIR/bin/koto"
export KOTO_STUB_STORE="$WORKDIR/kotostore"
mkdir -p "$KOTO_STUB_STORE"
export PATH="$WORKDIR/bin:$PATH"

TWIN='{"workflow": ".github/workflows/ci.yml", "job": "gate", "runs": "chk"}'
MAP=$(jq -cn --argjson t "$TWIN" '{
    schema: "shirabe-verification-map/v1",
    commands: {
        chk: {run: ["bin/ok.sh", "chk"], hosted: [$t]},
        plain: {run: ["bin/ok.sh", "plain"]}},
    entries: [{paths: ["skills/**"], commands: ["chk"]},
              {paths: ["top.txt"], commands: ["plain"]}]}')

# mkrepo <name> <origin url>: a repository whose main carries the map and the
# workflow the twin names, pushed to a bare origin; HEAD is a `work` branch.
mkrepo() {
    local dir="$WORKDIR/r-$1"
    mkdir -p "$WORKDIR/origins/acme"
    git init -q --bare "$WORKDIR/origins/acme/$1.git" || exit 2
    mkdir -p "$dir/bin" "$dir/skills/a" "$dir/.claude/shirabe-extensions" "$dir/.github/workflows"
    cd "$dir" || exit 2
    git init -q -b main .
    printf '#!/bin/sh\nexit 0\n' > bin/ok.sh
    chmod +x bin/ok.sh
    echo base > top.txt
    echo base > skills/a/f.txt
    printf 'on:\n  pull_request:\njobs:\n  gate:\n    runs-on: ubuntu-latest\n    steps:\n      - run: bin/ok.sh chk\n' > .github/workflows/ci.yml
    printf '%s\n' "$MAP" > .claude/shirabe-extensions/verification-map.json
    git add -A && git commit -q -m init
    git remote add origin "$2"
    git push -q origin main || exit 2
    git fetch -q origin || exit 2
    git checkout -q -b work
}

change() {
    local p
    for p in "$@"; do
        mkdir -p "$(dirname "$p")"
        echo "change $RANDOM" >> "$p"
    done
    git add -A && git commit -q -m "change $*"
}

LOGDIR="$XDG_STATE_HOME/shirabe/verification-plans"
log_file() { printf '%s/%s.jsonl' "$LOGDIR" "$(date -u +%Y-%m-%d)"; }
# line <n> <jq>: field of the n-th line of today's log.
line() { sed -n "$1p" "$(log_file)" 2>/dev/null | jq -r "$2" 2>/dev/null; }
lines() { if [ -f "$(log_file)" ]; then wc -l < "$(log_file)" | tr -d ' '; else echo 0; fi; }
mode_of() { ls -ld "$1" 2>/dev/null | cut -c1-10; }

echo "--- --plan appends its record"
mkrepo log https://github.com/acme/log.git
change skills/a/f.txt
"$RV" --plan --session s-plan >/dev/null 2>"$WORKDIR/err"
eq "plan: --plan exits 0 (hosted)" 0 "$?"
eq "plan: one line in today's file" 1 "$(lines)"
eq "plan: the line is a plan line" plan "$(line 1 .kind)"
eq "plan: the session" s-plan "$(line 1 .session)"
eq "plan: the repository from the origin URL" acme/log "$(line 1 .repository)"
eq "plan: the record as koto got it" "$(jq -c . "$KOTO_STUB_STORE/s-plan/verification_plan")" "$(line 1 '.record | tojson')"
eq "plan: the record's head" "$(git rev-parse HEAD)" "$(line 1 .record.head)"
eq "plan: the directory is private" drwx------ "$(mode_of "$LOGDIR")"
eq "plan: the file is private" -rw------- "$(mode_of "$(log_file)")"
[ -s "$WORKDIR/err" ] && fail "plan: stderr [$(cat "$WORKDIR/err")]" || pass "plan: nothing on stderr"

echo "--- a second plan appends"
change top.txt
"$RV" --plan --session s-plan2 >/dev/null 2>&1
eq "second plan: --plan exits 1 (plain runs here)" 1 "$?"
eq "second plan: two lines" 2 "$(lines)"
eq "second plan: the first line kept" s-plan "$(line 1 .session)"
eq "second plan: the new line's placements" '["hosted","local_only"]' "$(line 2 '[.record.placements[].place] | tojson')"

echo "--- --deferral's undecided record"
"$RV" --deferral --session s-undecided >/dev/null 2>&1
eq "deferral: --deferral exits 1 (written as undecided)" 1 "$?"
eq "deferral: a third line" 3 "$(lines)"
eq "deferral: logged as a plan line" plan "$(line 3 .kind)"
eq "deferral: the undecided record" true "$(line 3 .record.undecided)"

echo "--- a result written at once"
echo dirty >> top.txt
"$RV" --start --session s-dirty >/dev/null 2>&1
git checkout -q -- top.txt
eq "dirty: a fourth line" 4 "$(lines)"
eq "dirty: a result line" result "$(line 4 .kind)"
eq "dirty: its status" dirty-tree "$(line 4 .status)"
eq "dirty: its head" "$(git rev-parse HEAD)" "$(line 4 .head)"
eq "dirty: its session" s-dirty "$(line 4 .session)"

echo "--- a supervisor's result"
"$RV" --plan --session s-run >/dev/null 2>&1
"$RV" --start --session s-run >/dev/null 2>&1
RES=$("$RV" --locate --session s-run | sed -n 3p)
k=0
while [ -n "$RES" ] && [ ! -f "$RES" ] && [ "$k" -lt 150 ]; do
    sleep 0.2
    k=$((k + 1))
done
[ -f "$RES" ] && pass "supervisor: the run finished" || fail "supervisor: no result at [$RES]"
LAST=$(lines)
eq "supervisor: the last line is a result" result "$(line "$LAST" .kind)"
eq "supervisor: its session, from the head directory" s-run "$(line "$LAST" .session)"
eq "supervisor: its repository" acme/log "$(line "$LAST" .repository)"
eq "supervisor: the commands it ran" '[{"id":"plain","exit_status":0}]' \
    "$(line "$LAST" '[.commands[] | {id, exit_status}] | tojson')"
eq "supervisor: the log matches result.json" "$(jq -r .status "$RES")" "$(line "$LAST" .status)"

echo "--- a slow append still lands before result.json"
# A jq on PATH that sleeps before it builds a result line, so the append takes
# seconds. A reader that waits for result.json and then reads the log at once
# must still find the result line: write_result appends before it moves the
# file into place.
REAL_JQ=$(command -v jq)
mkdir -p "$WORKDIR/slowbin"
cat > "$WORKDIR/slowbin/jq" <<EOF
#!/bin/sh
prev=
for a in "\$@"; do
    if [ "\$prev" = kind ] && [ "\$a" = result ]; then sleep 2; break; fi
    prev=\$a
done
exec "$REAL_JQ" "\$@"
EOF
chmod +x "$WORKDIR/slowbin/jq"
change top.txt
PATH="$WORKDIR/slowbin:$PATH" "$RV" --plan --session s-slow >/dev/null 2>&1
PATH="$WORKDIR/slowbin:$PATH" "$RV" --start --session s-slow >/dev/null 2>&1
RES=$("$RV" --locate --session s-slow | sed -n 3p)
k=0
while [ -n "$RES" ] && [ ! -f "$RES" ] && [ "$k" -lt 150 ]; do
    sleep 0.2
    k=$((k + 1))
done
[ -f "$RES" ] && pass "slow append: the run finished" || fail "slow append: no result at [$RES]"
LAST=$(lines)
eq "slow append: the last line is a result" result "$(line "$LAST" .kind)"
eq "slow append: it is this session's" s-slow "$(line "$LAST" .session)"
eq "slow append: the log matches result.json" "$(jq -r .status "$RES")" "$(line "$LAST" .status)"

echo "--- no github.com origin"
mkdir -p "$WORKDIR/elsewhere"
git init -q --bare "$WORKDIR/elsewhere/x.git"
mkrepo other "$WORKDIR/elsewhere/x.git"
change skills/a/f.txt
"$RV" --plan --session s-other >/dev/null 2>&1
eq "no github origin: repository is null" null "$(line "$(lines)" .repository)"

echo "--- a log that can't be written"
mv "$LOGDIR" "$WORKDIR/log-saved"
printf 'not a directory\n' > "$LOGDIR"
"$RV" --plan --session s-nolog >/dev/null 2>"$WORKDIR/err"
eq "no log: --plan still exits 0" 0 "$?"
grep -q 'plan log' "$WORKDIR/err" && pass "no log: stderr says so" || fail "no log: stderr [$(cat "$WORKDIR/err")]"
eq "no log: the record still reached koto" hosted-ci "$(jq -r .resolution "$KOTO_STUB_STORE/s-nolog/verification_plan" 2>/dev/null)"

echo
echo "$PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
