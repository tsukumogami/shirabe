#!/usr/bin/env bash
# check-macos-suites_test.sh -- scripts/check-macos-suites.sh (shirabe#914).
#
# Most cases build a small git work tree and check it with --root. Its
# scripts/check-macos-floor-setup.sh is a stand-in printing the lists macOS
# runs, so a case decides that itself and needs no workflow. Covers: each route
# (a list macOS runs, the skill gate, a script case) lets a suite through, and
# what looks like a route but isn't doesn't (a list no macOS job runs, a
# comment, a deeper directory, a case no eval runs); a suite with no route
# fails, naming the file and its likely list; every way an exemption row can be
# wrong fails; and what can't be read exits 2, never 0.
#
# The last cases copy this repository's own files: they pass as committed, fail
# once an unlisted suite is added, and accept a new floor list whose workflow
# has a macOS job with no edit to the check.
#
# Usage: bash scripts/check-macos-suites_test.sh
#
# Requires git, python3 and mikefarah yq v4.
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) || exit 1
REPO=$(cd "$HERE/.." && pwd) || exit 1
CHECK="$HERE/check-macos-suites.sh"
BASH_BIN=$(command -v "${BASH:-bash}")
for tool in git python3 yq; do
    command -v "$tool" >/dev/null 2>&1 || { echo "check-macos-suites_test: $tool is required" >&2; exit 1; }
done
T=$(mktemp -d "${TMPDIR:-/tmp}/check-macos-suites-test.XXXXXX") || exit 1
trap 'rm -rf "${T:?}"' EXIT
N=0
R=""
TABLE=scripts/ci/macos-exemptions.tsv
PASS=0 FAIL=0
ok() { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }

# new_root: an empty git work tree at $R, a fresh directory each time.
new_root() {
    N=$((N + 1))
    R="$T/root-$N"
    mkdir "$R" && git -C "$R" init -q || exit 1
}
# put <path> [<line>...]: a file of the tree, one line per argument.
put() {
    local path=$1
    shift
    mkdir -p "$R/$(dirname "$path")" || exit 1
    : > "$R/$path"
    [ $# -eq 0 ] || printf '%s\n' "$@" > "$R/$path"
}
# drop <path>: remove one file of the tree.
drop() { rm -f "${R:?}/${1:?}"; }
# live <list>...: the lists a macOS job runs.
live() {
    local json="" name
    for name in "$@"; do json="$json${json:+,}\"$name\""; done
    put scripts/check-macos-floor-setup.sh "echo '[$json]'"
}
# tree: a fresh tree that passes. macOS runs demo.list and the skill gate; the
# suites are one listed, one the gate runs, and one exempt.
tree() {
    new_root
    live demo skill-gate
    put scripts/bash-floor/demo.list '# demo' 'workflow: demo.yml' scripts/alpha.sh scripts/alpha_test.sh scripts/check-alpha.sh
    put scripts/bash-floor/skill-gate.list scripts/skill-gate.sh
    put scripts/alpha_test.sh
    put skills/web/scripts/fetch_test.sh
    put scripts/quiet_test.sh
    put "$TABLE" '# a comment' '' "$(printf 'scripts/quiet_test.sh\twaits for a list')"
}
row() { printf '%s\t%s\n' "$1" "$2" >> "$R/$TABLE"; }
# evals <skill> <grader> <run>: a skill's evals.json with one case.
evals() {
    put "skills/$1/evals/evals.json" "{\"evals\": [{\"id\": 1, \"grader\": \"$2\", \"run\": \"$3\"}]}"
}
# expect <label> <rc> <text>...: the check's exit code, and each text in what
# it printed. A text starting with ! must not be there.
expect() {
    local label=$1 want=$2 out rc text
    shift 2
    out=$("$BASH_BIN" "$CHECK" --root "$R" 2>&1)
    rc=$?
    [ "$rc" = "$want" ] || { bad "$label" "rc=$rc, want $want: $out"; return; }
    for text in "$@"; do
        case "$text" in
            !*) case "$out" in *"${text#!}"*) bad "$label" "unwanted '${text#!}' in: $out"; return ;; esac ;;
            *) case "$out" in *"$text"*) ;; *) bad "$label" "no '$text' in: $out"; return ;; esac ;;
        esac
    done
    ok "$label"
}

tree
expect "a listed, a gated and an exempt suite pass" 0 "3 suites: 2 run on macOS, 1 are exempt"

# --- a suite with no route ---------------------------------------------------
tree
put scripts/beta_test.sh
expect "an unlisted, unexempted suite fails, naming it and the table" 1 \
    "scripts/beta_test.sh: never runs on macOS" "$TABLE" "1 problem(s)"
git -C "$R" add -A
expect "a tracked one fails too" 1 "scripts/beta_test.sh: never runs on macOS"
drop scripts/beta_test.sh
expect "one deleted from the work tree but still in the index doesn't" 0
put .gitignore 'scratch/'
put scratch/x_test.sh
expect "an ignored file is not a suite of the tree" 0 "3 suites"
put .claude/hooks/deep_test.sh
expect "a suite in a dot-directory counts" 1 ".claude/hooks/deep_test.sh: never runs"

tree
row scripts/beta_test.sh 'waits for a list'
put scripts/beta_test.sh
expect "a row lets it through" 0 "2 are exempt"

# --- a list macos-floor.yml leaves out ---------------------------------------
# The guard's --suites hasn't got it and --all-suites has, while a job runs it.
tree
put scripts/bash-floor/left.list scripts/left_test.sh
put scripts/left_test.sh
expect "a left-out list that no job runs is no route" 1 \
    "scripts/bash-floor/left.list names it, but no macOS job runs that list"
put scripts/check-macos-floor-setup.sh 'case "$1" in' \
    "    --all-suites) echo '[\"demo\",\"left\",\"skill-gate\"]' ;;" \
    "    *) echo '[\"demo\",\"skill-gate\"]' ;;" 'esac'
expect "one that a job runs is a route" 0 "4 suites: 3 run on macOS"

# --- the likely list ---------------------------------------------------------
# near <suite> <label> <text>...: a tree with three lists and that one suite
# unrouted, whose failure holds each text.
near() {
    local suite=$1 label=$2
    shift 2
    tree
    live demo other web skill-gate
    put scripts/bash-floor/other.list scripts/ship-it.sh scripts/ship-it_test.sh scripts/x_test.sh scripts/y_test.sh
    put scripts/ship-it_test.sh
    put scripts/bash-floor/web.list skills/web/scripts/fetch_test.sh
    put "$suite"
    expect "$label" 1 "$suite: never runs" "$@" "1 problem(s)"
}
near scripts/alpha-extra_test.sh "the list naming a script that starts the same is suggested" \
    "most likely scripts/bash-floor/demo.list"
near scripts/check-zeta_test.sh "but not on a leading check- alone" \
    "most likely scripts/bash-floor/other.list"
near scripts/zeta_test.sh "else the list with most of the directory's suites" \
    "most likely scripts/bash-floor/other.list"
near scripts/sub/zeta_test.sh "else the nearest directory's above it" \
    "most likely scripts/bash-floor/other.list"
near skills/web/scripts/held/deep_test.sh "a skill's own list comes first, and the gate runs no deeper directory" \
    "most likely scripts/bash-floor/web.list"
near tools/z_test.sh "no list is made up when none is near" "!most likely"

# --- what is and isn't a route -----------------------------------------------
tree
put scripts/bash-floor/idle.list scripts/beta_test.sh
put scripts/beta_test.sh
expect "a list no macOS job runs is no route, and is named" 1 \
    "scripts/bash-floor/idle.list names it, but no macOS job runs that list" "give scripts/bash-floor/idle.list a macOS job"
live demo idle skill-gate
expect "the same list is one once a macOS job runs it" 0

tree
put scripts/beta_test.sh
printf '# scripts/beta_test.sh\n' >> "$R/scripts/bash-floor/demo.list"
expect "a commented-out list line is no route" 1 "scripts/beta_test.sh: never runs"

tree
live demo
expect "without a macOS skill gate, a skill's suite has no route" 1 "skills/web/scripts/fetch_test.sh: never runs"

tree
put skills/web/scripts/.hidden_test.sh
expect "the gate's glob skips a dot-file, so it has no route" 1 "skills/web/scripts/.hidden_test.sh: never runs"

# script_case <line>: a tree with an unrouted suite, and a case script whose
# one command line is <line>.
script_case() {
    tree
    put scripts/beta_test.sh
    put scripts/cases/run-it.sh '#!/usr/bin/env bash' '# a comment' "$1"
}
script_case 'bash scripts/beta_test.sh'
expect "a case script no eval case runs is no route" 1 "scripts/beta_test.sh: never runs"
evals web description 'scripts/cases/run-it.sh'
expect "a description is not a run" 1 "scripts/beta_test.sh: never runs"
evals web script 'scripts/cases/run-it.sh'
expect "a script-graded case is a route" 0
live demo
expect "but not without a macOS skill gate" 1 "scripts/beta_test.sh: never runs"
script_case '# bash scripts/beta_test.sh'
evals web script 'scripts/cases/run-it.sh'
expect "a comment in the case script is no route" 1 "scripts/beta_test.sh: never runs"
script_case '    take) bash "$ROOT/scripts/beta_test.sh" ;;'
evals web script 'scripts/cases/run-it.sh retake'
expect "an arm no eval case passes is no route" 1 "scripts/beta_test.sh: never runs"
evals web script 'scripts/cases/run-it.sh take'
expect "an arm one passes is" 0
script_case '    keep | take) bash "$ROOT/scripts/beta_test.sh" ;;'
evals web script 'scripts/cases/run-it.sh take'
expect "so is an arm with two words, one of them passed" 0
evals web script 'scripts/cases/run-it.sh drop'
expect "but not when neither is" 1 "scripts/beta_test.sh: never runs"
evals web script 'scripts/cases/gone.sh'
expect "an eval case whose script isn't there is no route" 1 "scripts/beta_test.sh: never runs"
# not_run <line> <label>: an eval case runs the script, and <line> still starts
# nothing.
not_run() {
    script_case "$1"
    evals web script 'scripts/cases/run-it.sh'
    expect "$2" 1 "scripts/beta_test.sh: never runs"
}
not_run 'bash scripts/beta_test.sh.bak' "a longer path starting with the suite's is no route"
not_run 'bash "$ROOT/skills/web/scripts/beta_test.sh"' "a longer path ending with the suite's is no route"
not_run 'echo "FAIL: scripts/beta_test.sh"' "a message naming the suite is no route"
not_run 'echo "rerun: bash scripts/beta_test.sh"' "a message saying how to run it is no route"
not_run 'true # bash scripts/beta_test.sh' "a trailing comment is no route"
script_case 'exec bash "$(dirname "$0")/../../scripts/beta_test.sh"'
evals web script 'scripts/cases/run-it.sh'
expect "a path climbing to the root from the case script is a route" 0
# is_run <line>: an eval case runs the script, and <line> starts the suite.
is_run() {
    script_case "$1"
    evals web script 'scripts/cases/run-it.sh'
    expect "a route: $1" 0
}
is_run 'bash ./scripts/beta_test.sh'
is_run 'bash "${ROOT}/scripts/beta_test.sh"'
is_run 'if bash scripts/beta_test.sh; then'
is_run 'if ! bash scripts/beta_test.sh; then'
is_run 'cd "$ROOT" && bash scripts/beta_test.sh'

# --- the exemption table -----------------------------------------------------
tree
row scripts/alpha_test.sh 'waits for a list'
expect "a row for a listed suite fails" 1 "$TABLE:4: scripts/alpha_test.sh now runs on macOS (scripts/bash-floor/demo.list)"
tree
row skills/web/scripts/fetch_test.sh 'waits for a list'
expect "a row for a gated suite fails" 1 "$TABLE:4: skills/web/scripts/fetch_test.sh now runs on macOS (skill gate)"
tree
row scripts/gone_test.sh 'waits for a list'
expect "a row for a suite that isn't there fails" 1 "$TABLE:4: scripts/gone_test.sh is not a suite in this tree"
tree
row scripts/quiet_test.sh 'again'
expect "a repeated row fails" 1 "$TABLE:4: scripts/quiet_test.sh already has a row, on line 3"
tree
put scripts/beta_test.sh
row scripts/beta_test.sh ' '
expect "an empty reason fails, and exempts nothing" 1 "$TABLE:4: a row is" "scripts/beta_test.sh: never runs"
tree
put "$TABLE" 'scripts/quiet_test.sh waits'
expect "a row with no tab fails" 1 "$TABLE:1: a row is"
drop "$TABLE"
expect "no table is no exemptions" 1 "scripts/quiet_test.sh: never runs"

# --- what can't be read ------------------------------------------------------
tree
put scripts/check-macos-floor-setup.sh 'exit 2'
expect "an unknown set of macOS lists exits 2" 2 "the lists macOS runs are unknown"
tree
put skills/web/evals/evals.json '{'
expect "an unreadable evals.json exits 2" 2 "cannot parse skills/web/evals/evals.json"
new_root
live demo
expect "a tree with no suite exits 2" 2 "no *_test.sh"
R="$T/no-git"
live demo
put scripts/alpha_test.sh
export GIT_CEILING_DIRECTORIES="$T"
expect "a directory that isn't a git tree exits 2" 2 "git could not list the suites"
unset GIT_CEILING_DIRECTORIES
"$BASH_BIN" "$CHECK" --nope >/dev/null 2>&1
rc=$?
if [ "$rc" = 2 ]; then ok "an unknown option exits 2"; else bad "an unknown option exits 2" "rc=$rc"; fi
tree
out=$(cd "$T" && CDPATH=. "$BASH_BIN" "$CHECK" --root "root-$N" 2>&1)
rc=$?
if [ "$rc" = 0 ]; then ok "a CDPATH in the environment changes nothing"; else bad "a CDPATH in the environment changes nothing" "rc=$rc: $out"; fi

# --- --routes ----------------------------------------------------------------
tree
put scripts/beta_test.sh
want=$(printf '%s\t%s\n' scripts/alpha_test.sh scripts/bash-floor/demo.list scripts/beta_test.sh none \
    scripts/quiet_test.sh exempt skills/web/scripts/fetch_test.sh 'skill gate')
got=$("$BASH_BIN" "$CHECK" --root "$R" --routes 2>&1)
if [ "$got" = "$want" ]; then ok "--routes prints each suite's route"; else bad "--routes prints each suite's route" "$got"; fi

# --- this repository ---------------------------------------------------------
new_root
if git -C "$REPO" ls-files -z --cached --others --exclude-standard > "$T/files" \
    && python3 - "$REPO" "$R" "$T/files" <<'PY'
import os, shutil, sys
src, dst, names = sys.argv[1:]
for name in open(names, encoding="utf-8").read().split("\0"):
    if name and os.path.isfile(os.path.join(src, name)):
        os.makedirs(os.path.dirname(os.path.join(dst, name)), exist_ok=True)
        shutil.copy(os.path.join(src, name), os.path.join(dst, name))
PY
then
    expect "this repository passes" 0 "are exempt"
    put scripts/brand-new_test.sh
    expect "and fails once an unlisted suite is added" 1 "scripts/brand-new_test.sh: never runs on macOS" "1 problem(s)"
    put scripts/bash-floor/brand-new.list scripts/brand-new_test.sh
    expect "a list with no job is not enough" 1 "scripts/bash-floor/brand-new.list names it, but no macOS job runs that list"
    put .github/workflows/brand-new.yml 'on: pull_request' 'jobs:' '  t:' '    runs-on: macos-latest' '    steps:' \
        '      - run: scripts/check-bash-floor.sh --backend system brand-new'
    expect "a new list with a macOS job needs no edit here" 0
    drop .github/workflows/check-slow-guards.yml
    expect "a left-out list stops counting once its job is gone" 1 \
        "scripts/check-template-directives_test.sh: never runs on macOS"
else
    bad "this repository could be copied"
fi

printf '%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
