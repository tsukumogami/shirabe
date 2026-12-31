#!/usr/bin/env bash
# skill-gate_test.sh -- scripts/skill-gate.sh, the pull request gate's
# selection of what to run.
#
# Builds a fixture repository with a copy of skill-gate.sh, a stand-in
# scripts/check-skill.sh and a stand-in scripts/lib/script-cases.py, and the
# skills alpha, beta and gamma. Each stand-in appends `check-skill <args>` or
# `script-cases <args>` to the file STUB_RECORD names and exits with the code
# STUB_FAIL gives its first argument (`alpha=1 --all=1`), 0 otherwise; the
# check-skill.sh stand-in adds ` part=<value>` when SKILL_GATE_PART reaches
# it. The script-cases.py stand-in adds ` SHIRABE_BIN=tree` when SHIRABE_BIN
# names an executable .../target/release/shirabe, and ` SHIRABE_BIN=<value>`
# for any other value, then ` (stale)` when that file is one stale() left.
# Each case is one commit on top of a shared base, and the copied gate runs
# with SKILL_GATE_BASE set to that base.
#
# Covers: the skills a change selects, each once and in full; each shared
# path, alone and with a skill; the paths that select nothing; a deleted and
# a renamed skill; the failure list; each refused base; the empty base; and
# --list; and SKILL_GATE_PART's parts and its refusal; that the closing
# part's list is exactly the two other parts' plans on this tree's own skills,
# over the slices check-skill-gate.yml runs; and the tree's
# shirabe that script-cases --all gets (shirabe#2264), built by a fake cargo
# that records its call; and how many cases script-cases --all runs at once on
# macOS and elsewhere, through a stand-in uname, with the real script-cases.py
# on small cases of its own. Nothing here runs a real check or a real build,
# so it needs git and python3, and no koto, cargo, yq or network.
#
# Usage: bash scripts/skill-gate_test.sh
#        /bin/bash scripts/skill-gate_test.sh   (macOS: the bash 3.2 floor)
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -uo pipefail
. "$(dirname "$0")/../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
GATE="$HERE/skill-gate.sh"
# The gate runs under the bash running this harness, so a /bin/bash run
# exercises it on 3.2.
BASH_BIN=${BASH:-bash}

command -v git >/dev/null 2>&1 || { echo "skill-gate_test: git is required" >&2; exit 1; }
command -v python3 >/dev/null 2>&1 || { echo "skill-gate_test: python3 is required" >&2; exit 1; }

# The fixture is its own repository, whatever repository runs this.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_COMMON_DIR

T=$(mktemp -d "${TMPDIR:-/tmp}/skill-gate-test.XXXXXX") || exit 1
ktg_on_exit 'rm -rf "$T"'
REPO="$T/repo"
RECORD="$T/record"

PASSED=0
FAILED=0
pass() { PASSED=$((PASSED + 1)); printf 'PASS: %s\n' "$1"; }
fail() { FAILED=$((FAILED + 1)); printf 'FAIL: %s\n      %s\n' "$1" "${2-}"; }

g() { git -C "$REPO" -c user.name=skill-gate-test -c user.email=test@example.invalid -c commit.gpgsign=false "$@"; }

# -- the fixture --------------------------------------------------------------

mkdir -p "$REPO/scripts/lib" || exit 1
git init -q "$REPO" || exit 1
cp "$GATE" "$REPO/scripts/skill-gate.sh" || exit 1
cp "$HERE/lib/tree-shirabe.sh" "$REPO/scripts/lib/" || exit 1

cat >"$REPO/scripts/check-skill.sh" <<'STUB'
#!/usr/bin/env bash
printf 'check-skill %s%s\n' "$*" "${SKILL_GATE_PART:+ part=$SKILL_GATE_PART}" >>"$STUB_RECORD"
if [ -n "${STUB_PATH_LOG:-}" ]; then
    { command -v shirabe || echo none; printf '%s\n' "$PATH"; } >"$STUB_PATH_LOG"
fi
if [ "${1-}" = --list ]; then
    # The suites the real script would list: the file STUB_SUITES/<skill>.
    [ -n "${STUB_SUITES:-}" ] && [ -f "$STUB_SUITES/$2" ] && cat "$STUB_SUITES/$2"
    for want in ${STUB_FAIL:-}; do
        [ "${want%%=*}" = "--list:$2" ] && exit "${want#*=}"
    done
    exit 0
fi
for want in ${STUB_FAIL:-}; do
    if [ "${want%%=*}" = "${1-}" ]; then
        exit "${want#*=}"
    fi
done
exit 0
STUB

cat >"$REPO/scripts/lib/script-cases.py" <<'STUB'
import os, sys
args = sys.argv[1:]
line = "script-cases " + " ".join(args)
shirabe_bin = os.environ.get("SHIRABE_BIN", "")
if shirabe_bin:
    if shirabe_bin.endswith("/target/release/shirabe") and os.access(shirabe_bin, os.X_OK):
        line += " SHIRABE_BIN=tree"
    else:
        line += " SHIRABE_BIN=" + shirabe_bin
    with open(shirabe_bin) as fh:
        if "echo stale" in fh.read():
            line += " (stale)"
with open(os.environ["STUB_RECORD"], "a") as fh:
    fh.write(line + "\n")
for want in os.environ.get("STUB_FAIL", "").split():
    key, _, code = want.partition("=")
    if args and key == args[0]:
        sys.exit(int(code))
sys.exit(0)
STUB

for s in alpha beta gamma; do
    mkdir -p "$REPO/skills/$s"
    printf '# %s\n' "$s" >"$REPO/skills/$s/SKILL.md"
done
mkdir -p "$REPO/skills/alpha/scripts" "$REPO/skills/beta/evals" "$REPO/docs" "$REPO/references" \
    "$REPO/koto-templates" "$REPO/.github/workflows"
printf 'echo x\n' >"$REPO/skills/alpha/scripts/x.sh"
printf '{}\n' >"$REPO/skills/beta/evals/evals.json"
printf 'echo handoff\n' >"$REPO/scripts/check-handoff.sh"
printf '# readme\n' >"$REPO/README.md"
g add -A || exit 1
g commit -q -m base || exit 1
BASE=$(g rev-parse HEAD) || exit 1

# commit_case <change>...: a fresh commit on top of the base. Each change is
# `edit:<path>` (append a line, creating the file and its directory),
# `rm:<path>` (remove a path, recursively) or `mv:<from>:<to>`.
commit_case() {
    local c p
    g checkout -q --detach "$BASE" || return 1
    g reset -q --hard "$BASE" || return 1
    g clean -qfdx || return 1
    for c in "$@"; do
        case "$c" in
            edit:*)
                p=${c#edit:}
                mkdir -p "$REPO/$(dirname "$p")"
                printf 'changed\n' >>"$REPO/$p"
                ;;
            rm:*)
                g rm -rq "${c#rm:}" || return 1
                ;;
            mv:*)
                p=${c#mv:}
                g mv "${p%%:*}" "${p#*:}" || return 1
                ;;
        esac
    done
    g add -A || return 1
    g commit -q -m case || return 1
}

# run_gate [args...]: runs the copied gate from the fixture's root with
# SKILL_GATE_BASE and STUB_FAIL as the caller set them; sets OUT and RC.
# A shirabe is on its PATH, as on the workflow's Linux legs, so the suites part
# has none to build; the cases without one are under "shirabe on PATH", below.
INSTALLED="$T/installed"
mkdir -p "$INSTALLED"
printf '#!/bin/sh\nexit 0\n' >"$INSTALLED/shirabe"
chmod +x "$INSTALLED/shirabe"
# The gate asks uname how many cases to run at once. This one says Linux, so
# the records below are the same on every host; FAKE_UNAME changes its answer.
printf '#!/bin/sh\necho "${FAKE_UNAME:-Linux}"\n' >"$INSTALLED/uname"
chmod +x "$INSTALLED/uname"
OUT=""
RC=0
run_gate() {
    : >"$RECORD"
    OUT=$(cd "$REPO" && STUB_RECORD="$RECORD" PATH="$INSTALLED:$PATH" "$BASH_BIN" scripts/skill-gate.sh "$@" 2>&1)
    RC=$?
}

record() { cat "$RECORD"; }

# expect <label> <rc> <record> [<text>...]: the run exited <rc>, recorded
# exactly <record> (lines joined by `|`), and printed each <text>.
expect() {
    local label=$1 want_rc=$2 want_rec=$3 got_rec t
    shift 3
    got_rec=$(record | tr '\n' '|')
    got_rec=${got_rec%|}
    if [ "$RC" != "$want_rc" ]; then
        fail "$label" "exit $RC, want $want_rc; output: $OUT"
        return
    fi
    if [ "$got_rec" != "$want_rec" ]; then
        fail "$label" "recorded [$got_rec], want [$want_rec]; output: $OUT"
        return
    fi
    for t in "$@"; do
        case "$OUT" in
            *"$t"*) ;;
            *) fail "$label" "output lacks [$t]: $OUT"; return ;;
        esac
    done
    pass "$label"
}

# not_in <label> <text>: the last run's output does not hold <text>.
not_in() {
    case "$OUT" in
        *"$2"*) fail "$1" "output holds [$2]: $OUT" ;;
        *) pass "$1" ;;
    esac
}

export SKILL_GATE_BASE STUB_FAIL
# A part from the caller's environment would change every record below, and
# so would a SHIRABE_BIN, which check-skill.sh exports to the suites it runs.
unset SKILL_GATE_PART SUITE_SLICE SUITE_SLICE_COSTS SHIRABE_BIN
# And a step summary: with one, the suites part lists the skipped suites.
unset GITHUB_STEP_SUMMARY

# -- skill selection ----------------------------------------------------------

commit_case edit:skills/alpha/SKILL.md edit:skills/alpha/scripts/x.sh edit:skills/beta/evals/evals.json
SKILL_GATE_BASE=$BASE STUB_FAIL=""
run_gate
expect "each changed skill is checked once, in name order, in full; a skill's own scripts/ is not shared" \
    0 "check-skill alpha|check-skill beta" \
    "== check-skill alpha" "== check-skill beta" "skill-gate: 2 of 2 checks passed"
not_in "  ... and no check runs with --changed" "--changed"

# -- shared paths -------------------------------------------------------------

for p in scripts/check-handoff.sh scripts/lib/new.py references/x.md koto-templates/x.md \
    .github/workflows/check-skill-gate.yml; do
    commit_case "edit:$p"
    run_gate
    expect "a change to $p alone runs every script case and no skill" 0 "script-cases --all" \
        "== script-cases --all" "skill-gate: 1 of 1 checks passed"
    commit_case "edit:$p" edit:skills/beta/x.md
    run_gate
    expect "a change to $p with skills/beta/x.md checks beta, then every script case" 0 \
        "check-skill beta|script-cases --all" "skill-gate: 2 of 2 checks passed"
done

for p in docs/x.md README.md .tsuku.toml .github/workflows/other.yml; do
    commit_case "edit:$p"
    run_gate
    expect "a change to $p alone checks nothing" 0 "" "skill-gate: nothing to check"
done

# -- a skill that is gone -----------------------------------------------------

commit_case rm:skills/gamma
run_gate
expect "a deleted skill is not checked" 0 "" "skill-gate: nothing to check"

commit_case mv:skills/gamma:skills/delta
run_gate
expect "a renamed skill is checked under its new name only" 0 "check-skill delta" \
    "== check-skill delta" "skill-gate: 1 of 1 checks passed"

# -- failures -----------------------------------------------------------------

commit_case edit:skills/alpha/SKILL.md edit:skills/beta/x.md edit:scripts/check-handoff.sh
STUB_FAIL="alpha=1"
run_gate
expect "a failing check-skill doesn't stop the checks after it" 1 \
    "check-skill alpha|check-skill beta|script-cases --all"
last=$(printf '%s\n' "$OUT" | tail -n 1)
if [ "$last" = "skill-gate: failed: check-skill alpha" ]; then
    pass "  ... and the closing line names it"
else
    fail "  ... and the closing line names it" "last line [$last]; output: $OUT"
fi
not_in "  ... with no ok line" "checks passed"

STUB_FAIL="alpha=1 beta=2 --all=1"
run_gate
expect "every failure is listed, an exit other than 1 with its code" 1 \
    "check-skill alpha|check-skill beta|script-cases --all" \
    "skill-gate: failed: check-skill alpha, check-skill beta (exit 2), script-cases --all"
not_in "  ... with no ok line" "checks passed"

STUB_FAIL="beta=2"
run_gate
expect "a check-skill that exits 2 is a failure named with its code" 1 \
    "check-skill alpha|check-skill beta|script-cases --all" \
    "skill-gate: failed: check-skill beta (exit 2)"

STUB_FAIL="--all=1"
run_gate
expect "a runner that exits 1 is listed" 1 \
    "check-skill alpha|check-skill beta|script-cases --all" \
    "skill-gate: failed: script-cases --all"
STUB_FAIL=""

# -- the base -----------------------------------------------------------------

commit_case edit:skills/alpha/SKILL.md
unset SKILL_GATE_BASE
run_gate
expect "an unset base runs every script case only" 0 "script-cases --all" \
    "skill-gate: no base commit; running every skill's script cases" "skill-gate: 1 of 1 checks passed"
SKILL_GATE_BASE=""
export SKILL_GATE_BASE
run_gate
expect "an empty base runs every script case only" 0 "script-cases --all" \
    "skill-gate: no base commit; running every skill's script cases"
STUB_FAIL="--all=1"
run_gate
expect "  ... and fails when the runner fails" 1 "script-cases --all" \
    "skill-gate: failed: script-cases --all"
STUB_FAIL=""

upper=$(printf '%s' "$BASE" | tr 'abcdef' 'ABCDEF')
case "$upper" in
    *[ABCDEF]*) ;;
    # An id of digits only has no upper case; any upper-case letter will do.
    *) upper="A${BASE#?}" ;;
esac
short=${BASE%?}
for bad in "HEAD~1" "main" "--output=x" "$short" "$upper"; do
    SKILL_GATE_BASE=$bad
    run_gate
    expect "SKILL_GATE_BASE [$bad] is refused before anything runs" 2 "" \
        "skill-gate: SKILL_GATE_BASE must be a 40-character lower-case hex commit id"
done
if [ -e "$REPO/x" ] || [ -e "$REPO/scripts/x" ]; then
    fail "  ... and --output=x leaves no file named x" "$(ls -a "$REPO")"
else
    pass "  ... and --output=x leaves no file named x"
fi

SKILL_GATE_BASE=0000000000000000000000000000000000000000
run_gate
expect "a well-formed id that is no commit here is refused, naming it" 2 "" \
    "0000000000000000000000000000000000000000"
SKILL_GATE_BASE=$BASE

# -- --list -------------------------------------------------------------------

commit_case edit:skills/alpha/SKILL.md edit:skills/alpha/scripts/x.sh edit:skills/beta/evals/evals.json \
    edit:scripts/check-handoff.sh
run_gate --list
want=$(printf 'check-skill alpha\ncheck-skill beta\nscript-cases --all')
if [ "$RC" = 0 ] && [ "$OUT" = "$want" ] && [ ! -s "$RECORD" ]; then
    pass "--list prints the checks in run order and runs nothing"
else
    fail "--list prints the checks in run order and runs nothing" "rc=$RC record=$(record) output: $OUT"
fi

mv "$REPO/scripts/lib/tree-shirabe.sh" "$T/tree-shirabe.held" || exit 1
run_gate --list
if [ "$RC" = 0 ] && [ "$OUT" = "$want" ]; then
    pass "--list builds nothing, so it works without scripts/lib/tree-shirabe.sh"
else
    fail "--list builds nothing, so it works without scripts/lib/tree-shirabe.sh" "rc=$RC output: $OUT"
fi
mv "$T/tree-shirabe.held" "$REPO/scripts/lib/tree-shirabe.sh" || exit 1

for args in "--bogus" "--list --list" "alpha"; do
    # Word splitting is the point: each entry is an argument list.
    # shellcheck disable=SC2086
    run_gate $args
    expect "the argument list [$args] is a usage error" 2 "" "usage: scripts/skill-gate.sh [--list]"
done

# -- SKILL_GATE_PART ----------------------------------------------------------

commit_case edit:skills/alpha/SKILL.md edit:skills/beta/x.md edit:scripts/check-handoff.sh
SKILL_GATE_PART=suites
export SKILL_GATE_PART
run_gate
expect "the suites part checks each skill with the part passed through, and no script cases" 0 \
    "check-skill alpha part=suites|check-skill beta part=suites" "skill-gate: 2 of 2 checks passed"
run_gate --list
expect "  ... and --list leaves script-cases --all out, asking each skill for its suites and running none" 0 \
    "check-skill --list alpha part=suites|check-skill --list beta part=suites" "check-skill beta"
not_in "  ... in the listing too" "script-cases"

SKILL_GATE_PART=checks
run_gate
expect "the checks part checks each skill with the part passed through, then every script case" 0 \
    "check-skill alpha part=checks|check-skill beta part=checks|script-cases --all" "skill-gate: 3 of 3 checks passed"

unset SKILL_GATE_BASE
SKILL_GATE_PART=suites
run_gate
expect "with no base, the suites part has nothing to check" 0 "" "skill-gate: nothing to check"
SKILL_GATE_PART=checks
run_gate
expect "with no base, the checks part runs every script case" 0 "script-cases --all"
SKILL_GATE_BASE=$BASE
export SKILL_GATE_BASE

for bad in all SUITES " suites" "suites,checks" results "result "; do
    SKILL_GATE_PART=$bad
    run_gate
    expect "SKILL_GATE_PART [$bad] is refused before anything runs" 2 "" \
        "skill-gate: SKILL_GATE_PART must be suites, checks or result (or unset)"
done
unset SKILL_GATE_PART

# -- the suites part's path table (scripts/ci/skill-paths.tsv) ----------------

# The suites part is the one Linux runner of a skill's suites, so it also
# selects a skill when a changed path matches the skill's row: the path
# filter of the workflow that used to run those suites. These cases run on a
# second base that holds a table, two suites and the summary table's writer.
# alpha and beta have rows, gamma has none, and `gone` is a row for a skill
# the tree doesn't have.
OLD_BASE=$BASE
g checkout -q --detach "$BASE" || exit 1
mkdir -p "$REPO/scripts/ci" "$REPO/skills/gamma/scripts"
printf '# skill\trunner\tjobs\tpaths\nalpha\t-\tw/a\tskills/alpha/**,scripts/lib/**,Cargo.lock\nbeta\tscripts/wrap.sh --suite\tw/b\tscripts/lib/**,docs/guide.md\ngone\t-\tw/g\tscripts/lib/**\n' \
    >"$REPO/scripts/ci/skill-paths.tsv"
printf 'true\n' >"$REPO/skills/alpha/scripts/a_test.sh"
printf 'true\n' >"$REPO/skills/gamma/scripts/g_test.sh"
cp "$HERE/lib/suite-run.sh" "$HERE/lib/suite-skip.sh" "$REPO/scripts/lib/" || exit 1
g add -A || exit 1
g commit -q -m "base with a path table" || exit 1
BASE=$(g rev-parse HEAD) || exit 1
SKILL_GATE_BASE=$BASE
SUITES_DIR="$T/stub-suites"
mkdir -p "$SUITES_DIR"
printf 'check-skill: a line that is not a suite\nskills/alpha/scripts/a_test.sh\n' >"$SUITES_DIR/alpha"
printf 'skills/gamma/scripts/g_test.sh\n' >"$SUITES_DIR/gamma"
export STUB_SUITES="$SUITES_DIR"

SKILL_GATE_PART=suites
export SKILL_GATE_PART
commit_case edit:scripts/lib/new.py
run_gate
expect "suites part: a change under scripts/lib/ selects every skill whose row has scripts/lib/** and that the tree has" 0 \
    "check-skill alpha part=suites|check-skill beta part=suites" "skill-gate: 2 of 2 checks passed"
run_gate --list
want=$(printf 'check-skill alpha\nskills/alpha/scripts/a_test.sh\ncheck-skill beta')
if [ "$RC" = 0 ] && [ "$OUT" = "$want" ]; then
    pass "  ... and --list prints each selected skill's suites under its line, and only suites"
else
    fail "  ... and --list prints each selected skill's suites under its line, and only suites" "rc=$RC output: $OUT"
fi
SKILL_GATE_PART=checks
run_gate
expect "checks part: the same change selects no skill by the table, and runs every script case" 0 \
    "script-cases --all" "skill-gate: 1 of 1 checks passed"
run_gate --list
if [ "$RC" = 0 ] && [ "$OUT" = "script-cases --all" ] && [ ! -s "$RECORD" ]; then
    pass "  ... and its --list names no skill and asks none for its suites"
else
    fail "  ... and its --list names no skill and asks none for its suites" "rc=$RC record=$(record) output: $OUT"
fi
unset SKILL_GATE_PART
run_gate
expect "no part: the table is not read either" 0 "script-cases --all"
SKILL_GATE_PART=suites
export SKILL_GATE_PART

# The closing part: it asks for the suites part's suites, all slices, and runs
# nothing.
SKILL_GATE_PART=result
commit_case edit:scripts/lib/new.py edit:skills/gamma/x.md
run_gate --list
want=$(printf 'check-skill gamma\nscript-cases --all\nskills/alpha/scripts/a_test.sh\nskills/gamma/scripts/g_test.sh')
if [ "$RC" = 0 ] && [ "$OUT" = "$want" ]; then
    pass "closing part: --list is the checks part's lines, then the suites part's suites"
else
    fail "closing part: --list is the checks part's lines, then the suites part's suites" "rc=$RC output: $OUT"
fi
run_gate
expect "closing part: it runs no check, says so, and names the two jobs that did and what they covered" 0 \
    "check-skill --list alpha part=suites|check-skill --list beta part=suites|check-skill --list gamma part=suites" \
    "skill-gate: this job ran no check itself. The checks are two other jobs' work, skill-gate-checks and skill-gate-suites," \
    "  check-skill gamma" "  script-cases --all" "  skills/alpha/scripts/a_test.sh"
not_in "  ... and claims no pass of its own" "checks passed"
STUB_FAIL="--list:alpha=3"
run_gate
if [ "$RC" = 2 ]; then
    pass "closing part: suites it can't list end it with exit 2"
else
    fail "closing part: suites it can't list end it with exit 2" "rc=$RC output: $OUT"
fi
STUB_FAIL=""
commit_case edit:docs/other.md
run_gate
expect "closing part: a change that selects nothing is said to" 0 "" \
    "this job ran no check itself" "the change selected nothing for them to check"
SKILL_GATE_PART=suites

commit_case edit:Cargo.lock
run_gate
expect "suites part: a path outside skills/ and scripts/ on one row selects that skill alone" 0 \
    "check-skill alpha part=suites"
commit_case edit:docs/guide.md edit:skills/gamma/x.md
run_gate
expect "suites part: a row's path and a skill with no row are both selected, each once" 0 \
    "check-skill beta part=suites|check-skill gamma part=suites"
commit_case edit:skills/alpha/SKILL.md
run_gate
expect "suites part: a path both rules select runs the skill once" 0 "check-skill alpha part=suites"
commit_case edit:docs/other.md
run_gate
expect "suites part: a path on no row and under no skill selects nothing" 0 "" "skill-gate: nothing to check"

# The table itself changed: every row's skill, whatever else changed.
commit_case edit:docs/other.md
printf '# a comment more\n' >>"$REPO/scripts/ci/skill-paths.tsv"
g add -A && g commit -q --amend -m case || exit 1
run_gate
expect "suites part: a change to the table selects every row's skill" 0 \
    "check-skill alpha part=suites|check-skill beta part=suites"

# A last row with no newline after it is still read.
commit_case edit:docs/other.md
printf '# skill\trunner\tjobs\tpaths\nalpha\t-\tw/a\tskills/alpha/**\ngone\t-\tw/g\tscripts/lib/**\nbeta\t-\tw/b\tdocs/guide.md' \
    >"$REPO/scripts/ci/skill-paths.tsv"
g add -A && g commit -q --amend -m case || exit 1
run_gate
if [ "$(tail -c 1 "$REPO/scripts/ci/skill-paths.tsv")" = "d" ]; then
    expect "suites part: a last row with no newline after it is read like any other" 0 \
        "check-skill alpha part=suites|check-skill beta part=suites"
else
    fail "suites part: a last row with no newline after it" "the fixture's table ends with a newline"
fi

# A row that can't be read ends the run rather than dropping a skill.
commit_case edit:scripts/ci/skill-paths.tsv
run_gate
expect "suites part: a malformed row is refused, naming its line" 2 "" \
    "scripts/ci/skill-paths.tsv:5 is not a row of skill, runner, jobs and paths"

# The step summary: this job's share of every unselected skill's suites, as
# skipped. beta has no suite and alpha is selected, so gamma's is the one row.
SUMMARY="$T/step-summary.md"
commit_case edit:skills/alpha/SKILL.md
: >"$SUMMARY"
export GITHUB_STEP_SUMMARY="$SUMMARY"
run_gate
expect "suites part, with a step summary: the unselected skills are asked for their suites" 0 \
    "check-skill alpha part=suites|check-skill --list gamma part=suites" \
    "1 suites of skills the change does not reach are listed as skipped"
if grep -qxF '| skills/gamma/scripts/g_test.sh | skipped | - | - |' "$SUMMARY" \
    && grep -qxF '| suite | result | seconds | disabled |' "$SUMMARY" && ! grep -q 'a_test.sh' "$SUMMARY"; then
    pass "  ... and the summary lists them as skipped, the selected skill's suites left to its own table"
else
    fail "  ... and the summary lists them as skipped, the selected skill's suites left to its own table" "$(cat "$SUMMARY")"
fi
commit_case edit:docs/other.md
: >"$SUMMARY"
run_gate
expect "suites part, nothing selected: every skill's suites are listed as skipped" 0 \
    "check-skill --list alpha part=suites|check-skill --list gamma part=suites" "skill-gate: nothing to check"
if [ "$(grep -c '| skipped |' "$SUMMARY")" = 2 ]; then
    pass "  ... both of them"
else
    fail "  ... both of them" "$(cat "$SUMMARY")"
fi
STUB_FAIL="--list:gamma=3"
run_gate
expect "suites part: a skill whose suites can't be listed ends the run" 2 \
    "check-skill --list alpha part=suites|check-skill --list gamma part=suites" \
    "check-skill.sh --list gamma exited 3"
STUB_FAIL=""
SKILL_GATE_PART=checks
: >"$SUMMARY"
commit_case edit:skills/alpha/SKILL.md
run_gate
expect "checks part, with a step summary: no suite is listed" 0 "check-skill alpha part=checks"
[ ! -s "$SUMMARY" ] || fail "  ... but the summary was written" "$(cat "$SUMMARY")"
unset GITHUB_STEP_SUMMARY SKILL_GATE_PART STUB_SUITES
BASE=$OLD_BASE
SKILL_GATE_BASE=$BASE

# -- the closing part's list against the two parts' own plans -----------------

# On this tree's own scripts/ and skills/, with nothing stubbed: the lines the
# checks part plans, and the suites every slice of the workflow's
# skill-gate-suites job plans, are together exactly what the closing part
# lists, each once. The change edits two skills, one of them coordinate, which
# has suites for every slice, and a shared path that selects /work-on by the
# table alone. The slices are the ones check-skill-gate.yml names, so one taken
# out of its matrix is a difference here.
TREE="$T/tree"
mkdir -p "$TREE/references" || exit 1
cp -R "$HERE" "$TREE/scripts" || exit 1
cp -R "$HERE/../skills" "$TREE/skills" || exit 1
t() { git -C "$TREE" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false -c core.hooksPath=/dev/null "$@"; }
t init -q || exit 1
t add -f scripts skills || exit 1
t commit -q -m base || exit 1
TREE_BASE=$(t rev-parse HEAD) || exit 1
for f in skills/coordinate/SKILL.md skills/brief/SKILL.md references/worktree-discipline.md; do
    printf 'changed\n' >>"$TREE/$f"
done
t add -f skills references || exit 1
t commit -q -m change || exit 1

# The slices of the skill-gate-suites job: `1/8 2/8 ...`.
slices_of() {
    awk '
        /^  [A-Za-z0-9_-]+:$/ { job = $1 }
        job != "skill-gate-suites:" { next }
        /^        slice: \[/ { list = $0; sub(/.*\[/, "", list); sub(/\].*/, "", list) }
        /^      SUITE_SLICE: / { n = $0; sub(/.*\//, "", n) }
        END { k = split(list, i, /, */); for (j = 1; j <= k; j++) print i[j] "/" n }' "$1"
}

# tree_plan <part> [<slice>]: that part's plan on the tree, from $TREE_GATE.
tree_plan() {
    (cd "$TREE" && SKILL_GATE_BASE=$TREE_BASE SKILL_GATE_PART=$1 SUITE_SLICE=${2-} \
        "$BASH_BIN" "$TREE_GATE" --list 2>>"$T/tree.err")
}

# plans_differ <slices>: the lines the two parts and the closing part don't
# share, `<` for one only the parts have and `>` for one only the closing part
# lists. A slice is planned once and its list kept. Returns 2 when a part can't
# be listed.
plans_differ() {
    local slice
    tree_plan checks >"$T/parts" || return 2
    for slice in $1; do
        [ -f "$T/slice-${slice%/*}" ] || tree_plan suites "$slice" >"$T/slice-${slice%/*}" || return 2
        grep -v '^check-skill ' "$T/slice-${slice%/*}" >>"$T/parts"
    done
    # A slice in its environment changes nothing: it lists every slice.
    tree_plan result 2/8 >"$T/closing" || return 2
    LC_ALL=C sort "$T/parts" >"$T/parts.sorted"
    LC_ALL=C sort "$T/closing" >"$T/closing.sorted"
    diff "$T/parts.sorted" "$T/closing.sorted" | grep '^[<>]'
    return 0
}

GATE_YML="$HERE/../.github/workflows/check-skill-gate.yml"
TREE_GATE=scripts/skill-gate.sh
SLICES=$(slices_of "$GATE_YML")
got=$(plans_differ "$SLICES")
rc=$?
if [ "$rc" = 0 ] && [ -z "$got" ] && [ "$(printf '%s\n' "$SLICES" | grep -c /)" -ge 2 ] \
    && grep -qx 'check-skill coordinate' "$T/closing" && grep -qx 'script-cases --all' "$T/closing" \
    && ! grep -qx 'check-skill work-on' "$T/closing" && grep -q '^skills/work-on/scripts/' "$T/closing" \
    && grep -q '^skills/coordinate/scripts/' "$T/closing"; then
    pass "the closing part lists exactly what the checks part and every slice of the suites part plan"
else
    fail "the closing part lists exactly what the checks part and every slice of the suites part plan" \
        "rc=$rc slices=[$SLICES] difference: $got; $(grep -v '^suite-slice: ' "$T/tree.err")"
fi

# The closing job installs nothing, so its part has to run with no koto, no
# shirabe and no cargo on PATH. This one runs the part itself, not --list.
BARE="$T/bare-bin"
mkdir -p "$BARE" || exit 1
IFS=: read -r -a DIRS <<<"$PATH"
for ((i = ${#DIRS[@]} - 1; i >= 0; i--)); do
    [ -d "${DIRS[$i]}" ] || continue
    find "${DIRS[$i]}/" -maxdepth 1 ! -type d -exec ln -sf {} "$BARE/" \; 2>/dev/null
done
rm -f "$BARE/koto" "$BARE/shirabe" "$BARE/cargo"
got=$(cd "$TREE" && PATH=$BARE SKILL_GATE_BASE=$TREE_BASE SKILL_GATE_PART=result "$BASH_BIN" scripts/skill-gate.sh 2>&1)
rc=$?
if ! PATH=$BARE command -v koto >/dev/null && [ "$rc" = 0 ] \
    && grep -qx '  check-skill coordinate' <<<"$got" && grep -q '^  skills/coordinate/scripts/' <<<"$got"; then
    pass "  ... on a machine with no koto, shirabe or cargo too"
else
    fail "  ... on a machine with no koto, shirabe or cargo too" "rc=$rc $got"
fi

# A slice taken out of the workflow's matrix leaves suites only the closing
# part lists.
SLICE_LINE=$(awk '/^  [A-Za-z0-9_-]+:$/ { job = $1 } job == "skill-gate-suites:" && /^        slice: \[/' "$GATE_YML")
sed 's/^        slice: \[1, 2, 3, /        slice: [1, 2, /' "$GATE_YML" >"$T/less.yml"
less=$(slices_of "$T/less.yml")
got=$(plans_differ "$less")
if [ "$less" != "$SLICES" ] && grep -q '^> skills/coordinate/scripts/' <<<"$got" && ! grep -q '^<' <<<"$got"; then
    pass "  ... and a slice taken out of the workflow's matrix is a difference"
else
    fail "  ... and a slice taken out of the workflow's matrix is a difference" "matrix [$SLICE_LINE] difference: $got"
fi

# A copy of the gate whose checks part loses one line of its plan.
for lost in "check-skill coordinate" "script-cases --all"; do
    awk -v lost="$lost" '
        /^# Drop a trailing newline so the plan/ {
            print "[ \"${SKILL_GATE_PART:-}\" != checks ] || PLAN=$(printf \"%s\\n\" \"$PLAN\" | grep -vxF \"" lost "\")"
        }
        { print }' "$TREE/scripts/skill-gate.sh" >"$TREE/scripts/gate-less.sh"
    TREE_GATE=scripts/gate-less.sh
    got=$(plans_differ "$SLICES")
    if [ "$got" = "> $lost" ]; then
        pass "  ... and so is a checks part that leaves out [$lost]"
    else
        fail "  ... and so is a checks part that leaves out [$lost]" "difference: $got"
    fi
done

TREE_GATE=scripts/skill-gate.sh

# Every kind of shared path plans the same checks in the checks part and in the
# closing part: a path only one of them knew would put `script-cases --all` on
# the closing part's list with no job having run it.
for f in scripts/shared.sh references/shared.md koto-templates/shared.md .github/workflows/check-skill-gate.yml; do
    TREE_BASE=$(t rev-parse HEAD) || exit 1
    mkdir -p "$TREE/${f%/*}" || exit 1
    printf 'changed\n' >>"$TREE/$f"
    t add -f "$f" || exit 1
    t commit -q -m "shared $f" || exit 1
    checks=$(tree_plan checks) || checks="checks part failed"
    got=$(tree_plan result | grep -v '^skills/')
    if [ "$got" = "$checks" ] && [ "$got" = "script-cases --all" ]; then
        pass "  ... and a change to $f plans the same checks in both"
    else
        fail "  ... and a change to $f plans the same checks in both" "checks part [$checks] closing part [$got]"
    fi
done
TREE_BASE=""
if [ "$(tree_plan checks)" = "script-cases --all" ] && [ "$(tree_plan result)" = "script-cases --all" ]; then
    pass "  ... and so does a run with no base commit"
else
    fail "  ... and so does a run with no base commit" "checks part [$(tree_plan checks)] closing part [$(tree_plan result)]"
fi

# -- the tree's shirabe for script-cases --all (shirabe#2264) -----------------

# The cases that run `shirabe question` look for SHIRABE_BIN, then
# target/release/shirabe, then PATH. Before the fix only check-skill.sh built
# the tree's binary, so a change that selected no skill ran every case
# against whatever shirabe was on PATH. A tree is shirabe's source when it
# has crates/shirabe/Cargo.toml; the fake cargo records its call, leaves an
# executable release/shirabe in CARGO_TARGET_DIR, or in target/ of the directory
# it runs in, and names it in the message real cargo prints for it. With
# CARGO_FAIL=1 it exits 1 and leaves nothing; with CARGO_SILENT=1 it exits 0,
# leaves nothing and names nothing.
CARGO_BIN="$T/cargo-bin"
mkdir -p "$CARGO_BIN"
cat >"$CARGO_BIN/cargo" <<'STUB'
#!/bin/sh
printf 'cargo %s\n' "$*" >>"$STUB_RECORD"
if [ "${CARGO_FAIL:-}" = 1 ]; then
    exit 1
fi
[ "${CARGO_SILENT:-}" = 1 ] && exit 0
dir=${CARGO_TARGET_DIR:-$PWD/target}/release
mkdir -p "$dir"
printf '#!/bin/sh\nexit 0\n' >"$dir/shirabe"
chmod +x "$dir/shirabe"
echo '{"reason":"compiler-artifact","target":{"name":"serde","kind":["lib"]},"fresh":true,"executable":null}'
printf '{"reason":"compiler-artifact","target":{"name":"shirabe","kind":["bin"]},"fresh":false,"executable":"%s"}\n' "$dir/shirabe"
STUB
chmod +x "$CARGO_BIN/cargo"
cp "$INSTALLED/uname" "$CARGO_BIN/uname" || exit 1

# run_gate_cargo [args...]: run_gate with the fake cargo first on PATH.
run_gate_cargo() {
    : >"$RECORD"
    OUT=$(cd "$REPO" && STUB_RECORD="$RECORD" PATH="$CARGO_BIN:$INSTALLED:$PATH" "$BASH_BIN" scripts/skill-gate.sh "$@" 2>&1)
    RC=$?
}

# stale: leave a file from another build in the tree's target/release. The
# script-cases.py stand-in records ` (stale)` when it is handed that file.
stale() {
    mkdir -p "$REPO/target/release"
    printf '#!/bin/sh\necho stale\n' >"$REPO/target/release/shirabe"
    chmod +x "$REPO/target/release/shirabe"
}

BUILD="cargo build --release --locked -p shirabe --message-format=json-render-diagnostics"
SKILL_GATE_BASE=$BASE STUB_FAIL=""
unset CARGO_TARGET_DIR CARGO_BUILD_TARGET_DIR CARGO_BUILD_TARGET
MOVED="$T/moved-target"

commit_case edit:crates/shirabe/Cargo.toml edit:scripts/check-handoff.sh
run_gate_cargo
expect "a scripts-only change builds the tree's shirabe once and hands script cases SHIRABE_BIN" 0 \
    "$BUILD|script-cases --all SHIRABE_BIN=tree" "skill-gate: 1 of 1 checks passed"

commit_case edit:crates/shirabe/Cargo.toml edit:scripts/check-handoff.sh
SKILL_GATE_BASE=""
run_gate_cargo
expect "an empty base builds the tree's shirabe and hands script cases SHIRABE_BIN" 0 \
    "$BUILD|script-cases --all SHIRABE_BIN=tree"
SKILL_GATE_BASE=$BASE

commit_case edit:crates/shirabe/Cargo.toml edit:scripts/check-handoff.sh edit:skills/beta/x.md
run_gate_cargo
expect "a skill and a script change checks the skill, builds once, then hands script cases SHIRABE_BIN" 0 \
    "check-skill beta|$BUILD|script-cases --all SHIRABE_BIN=tree" "skill-gate: 2 of 2 checks passed"

commit_case edit:crates/shirabe/Cargo.toml edit:scripts/check-handoff.sh
stale
touch -t 200001010000 "$REPO/crates/shirabe/Cargo.toml"
run_gate_cargo
expect "with cargo, a file in the tree newer than the crates is still cargo's to renew, and script cases get the new build" 0 \
    "$BUILD|script-cases --all SHIRABE_BIN=tree"
stale
touch -t 200001010000 "$REPO/target/release/shirabe"
touch "$REPO/crates/shirabe/Cargo.toml"
run_gate_cargo
expect "a tree build older than the crates is replaced before script cases get SHIRABE_BIN" 0 \
    "$BUILD|script-cases --all SHIRABE_BIN=tree"
# The build folder is elsewhere, and target/release holds an old build: the
# script cases get the new one (shirabe#3058).
stale
touch -t 200001010000 "$REPO/target/release/shirabe"
export CARGO_TARGET_DIR="$MOVED"
run_gate_cargo
unset CARGO_TARGET_DIR
expect "with cargo's build folder elsewhere, script cases get the new build, not the old file in the tree" 0 \
    "$BUILD|script-cases --all SHIRABE_BIN=$MOVED/release/shirabe"

commit_case edit:crates/shirabe/Cargo.toml edit:scripts/check-handoff.sh
mkdir -p "$T/preset"
printf '#!/bin/sh\nexit 0\n' >"$T/preset/shirabe"
chmod +x "$T/preset/shirabe"
: >"$RECORD"
OUT=$(cd "$REPO" && STUB_RECORD="$RECORD" SHIRABE_BIN="$T/preset/shirabe" PATH="$CARGO_BIN:$PATH" \
    "$BASH_BIN" scripts/skill-gate.sh 2>&1)
RC=$?
expect "a preset executable SHIRABE_BIN reaches script cases as it is, with no build" 0 \
    "script-cases --all SHIRABE_BIN=$T/preset/shirabe"

: >"$RECORD"
OUT=$(cd "$REPO" && STUB_RECORD="$RECORD" CARGO_FAIL=1 PATH="$CARGO_BIN:$PATH" \
    "$BASH_BIN" scripts/skill-gate.sh 2>&1)
RC=$?
expect "a failed build fails the script cases without running them, and says the build failed" 1 \
    "$BUILD" "skill-gate: no shirabe from this tree: the build failed" \
    "skill-gate: failed: script-cases --all (exit 2)"
: >"$RECORD"
OUT=$(cd "$REPO" && STUB_RECORD="$RECORD" CARGO_SILENT=1 PATH="$CARGO_BIN:$PATH" \
    "$BASH_BIN" scripts/skill-gate.sh 2>&1)
RC=$?
expect "so does a build that names no binary" 1 \
    "$BUILD" "skill-gate: no shirabe from this tree: cargo built it but named no shirabe binary" \
    "skill-gate: failed: script-cases --all (exit 2)"

commit_case edit:scripts/check-handoff.sh
run_gate_cargo
expect "a tree with no crates/shirabe/Cargo.toml builds nothing and sets no SHIRABE_BIN" 0 \
    "script-cases --all"

commit_case edit:crates/shirabe/Cargo.toml edit:scripts/check-handoff.sh edit:skills/beta/x.md
SKILL_GATE_PART=suites
export SKILL_GATE_PART
run_gate_cargo
expect "the suites part, with no script cases, builds nothing" 0 "check-skill beta part=suites"
unset SKILL_GATE_PART
run_gate_cargo --list
expect "--list builds nothing" 0 "" "script-cases --all"

# -- shirabe on PATH for the suites part --------------------------------------

# Suites that look for shirabe on PATH skip without it. In the suites part,
# with none there, the gate builds the tree's and adds it; anywhere else it
# leaves PATH alone and builds nothing. BARE is the caller's PATH with neither
# shirabe nor cargo on it: a directory that holds one is replaced by a
# directory of links to everything else in it.
BARE=""
n=0
while IFS= read -r d; do
    [ -n "$d" ] && [ -d "$d" ] || continue
    if [ -e "$d/shirabe" ] || [ -e "$d/cargo" ]; then
        n=$((n + 1))
        mkdir -p "$T/bare-$n"
        for f in "$d"/*; do
            case "${f##*/}" in shirabe|cargo) ;; *) ln -s "$f" "$T/bare-$n/" ;; esac
        done
        d="$T/bare-$n"
    fi
    BARE="$BARE${BARE:+:}$d"
done <<EOF
$(printf '%s\n' "$PATH" | tr ':' '\n')
EOF
PATH_LOG="$T/path.log"
# run_gate_on <PATH> [args...]: run_gate with exactly that PATH. FOUND is the
# shirabe the last check-skill.sh found there, and SEEN the PATH it had.
run_gate_on() {
    local path=$1
    shift
    : >"$RECORD"
    printf 'not run\nnot run\n' >"$PATH_LOG"
    OUT=$(cd "$REPO" && STUB_RECORD="$RECORD" STUB_PATH_LOG="$PATH_LOG" PATH="$path" \
        "$BASH_BIN" scripts/skill-gate.sh "$@" 2>&1)
    RC=$?
    { IFS= read -r FOUND; IFS= read -r SEEN; } <"$PATH_LOG"
}
# same <label> <got> <want>
same() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1" "got [$2], want [$3]"; fi; }
TREE_BIN="$(cd "$REPO" && pwd)/target/release/shirabe"

# Not the suites part yet, but it needs BARE too: without cargo the gate judges
# a build in the tree by its time before script cases get it. The installed
# shirabe on PATH is never used in its place.
commit_case edit:crates/shirabe/Cargo.toml edit:scripts/check-handoff.sh
touch -t 200001010000 "$REPO/crates/shirabe/Cargo.toml"
mkdir -p "$REPO/target/release"
printf '#!/bin/sh\nexit 0\n' >"$REPO/target/release/shirabe"
chmod +x "$REPO/target/release/shirabe"
run_gate_on "$INSTALLED:$BARE"
expect "without cargo, script cases get a build in the tree no source is newer than" 0 \
    "script-cases --all SHIRABE_BIN=tree" "skill-gate: 1 of 1 checks passed"
touch -t 200001010000 "$REPO/target/release/shirabe"
touch "$REPO/crates/shirabe/Cargo.toml"
run_gate_on "$INSTALLED:$BARE"
expect "without cargo, a build older than the crates fails the script cases without running them" 1 "" \
    "skill-gate: no shirabe from this tree: the build at $TREE_BIN is older than the sources" \
    "skill-gate: failed: script-cases --all (exit 2)"

commit_case edit:crates/shirabe/Cargo.toml edit:skills/alpha/x.md edit:skills/beta/x.md
SKILL_GATE_PART=suites
export SKILL_GATE_PART
run_gate_on "$CARGO_BIN:$BARE"
expect "suites part, no shirabe on PATH: the tree's is built once, before the first check" 0 \
    "$BUILD|check-skill alpha part=suites|check-skill beta part=suites"
same "  ... the suites find that build on PATH" "$FOUND" "$TREE_BIN"
same "  ... and its full path is printed once" \
    "$(grep -cF "skill-gate: the suites find shirabe at $TREE_BIN" <<<"$OUT")" 1

# A file left from another build, newer than every source, is not taken for
# this one, whether the build replaces it or not.
stale
run_gate_on "$CARGO_BIN:$BARE"
expect "suites part: a build already in the tree is not taken on trust" 0 \
    "$BUILD|check-skill alpha part=suites|check-skill beta part=suites"
if grep -q stale "$REPO/target/release/shirabe"; then
    fail "  ... and is replaced" "the old file is still there"
else
    pass "  ... and is replaced"
fi
stale
export CARGO_FAIL=1
run_gate_on "$CARGO_BIN:$BARE"
unset CARGO_FAIL
expect "suites part: a failed build ends the run before any suite" 2 "$BUILD" \
    "skill-gate: no build of shirabe (the build failed)"
for old in an no; do
    # Set before each run, so neither rests on what the other left there.
    if [ "$old" = an ]; then stale; else rm -f "$REPO/target/release/shirabe"; fi
    export CARGO_SILENT=1
    run_gate_on "$CARGO_BIN:$BARE"
    unset CARGO_SILENT
    expect "suites part: a build that names no binary ends the run too, with $old old file there" 2 "$BUILD" \
        "skill-gate: no build of shirabe (cargo built it but named no shirabe binary)"
    if [ "$old" = an ]; then stale; else rm -f "$REPO/target/release/shirabe"; fi
    run_gate_on "$BARE"
    expect "suites part: so does having no cargo, with $old old file there" 2 "" \
        "skill-gate: no build of shirabe (cargo is not on PATH)"
done
stale
export CARGO_TARGET_DIR="$MOVED"
run_gate_on "$CARGO_BIN:$BARE"
unset CARGO_TARGET_DIR
expect "suites part: with cargo's build folder elsewhere the suites run" 0 \
    "$BUILD|check-skill alpha part=suites|check-skill beta part=suites" \
    "skill-gate: the suites find shirabe at $MOVED/release/shirabe"
same "  ... and find the new build, not the old file in the tree" "$FOUND" "$MOVED/release/shirabe"

run_gate_on "$CARGO_BIN:$INSTALLED:$BARE"
expect "suites part, a shirabe on PATH (the Linux legs): nothing is built" 0 \
    "check-skill alpha part=suites|check-skill beta part=suites"
same "  ... that shirabe is the one found" "$FOUND" "$INSTALLED/shirabe"
same "  ... and PATH is unchanged" "$SEEN" "$CARGO_BIN:$INSTALLED:$BARE"
run_gate_on "$CARGO_BIN:$BARE" --list
expect "suites part: --list builds nothing" 0 \
    "check-skill --list alpha part=suites|check-skill --list beta part=suites"

SKILL_GATE_PART=checks
run_gate_on "$CARGO_BIN:$BARE"
expect "checks part, no shirabe on PATH: nothing is built" 0 \
    "check-skill alpha part=checks|check-skill beta part=checks"
same "  ... and PATH is unchanged" "$SEEN" "$CARGO_BIN:$BARE"
unset SKILL_GATE_PART
run_gate_on "$CARGO_BIN:$BARE"
expect "no part, no shirabe on PATH: nothing is built" 0 "check-skill alpha|check-skill beta"
same "  ... and PATH is unchanged" "$SEEN" "$CARGO_BIN:$BARE"

# -- a temporary directory lost mid-run (shirabe#2229) ------------------------

# Unchecked, the change list was written into a directory that was gone, the
# loop over it read nothing, the plan came back empty, and the gate said it
# had nothing to check and exited 0 on a change that touches a skill. The
# seam: a mktemp that hands out a known directory, and a git that removes it
# on the `diff --name-only` call -- the first write into it -- and then runs
# the real git. Every other git call goes straight to the real one.
REAL_GIT=$(command -v git)
VANISH="$T/vanish-scratch"
VANISH_BIN="$T/vanish-bin"
mkdir -p "$VANISH_BIN"
printf '#!/bin/sh\nmkdir -p "%s" || exit 1\necho "%s"\n' "$VANISH" "$VANISH" >"$VANISH_BIN/mktemp"
printf '#!/bin/sh\ncase " $* " in\n    *" diff --name-only "*) rm -rf "%s" ;;\nesac\nexec "%s" "$@"\n' "$VANISH" "$REAL_GIT" >"$VANISH_BIN/git"
chmod +x "$VANISH_BIN/mktemp" "$VANISH_BIN/git"
commit_case edit:skills/alpha/SKILL.md
SKILL_GATE_BASE=$BASE STUB_FAIL=""
: >"$RECORD"
OUT=$(cd "$REPO" && STUB_RECORD="$RECORD" PATH="$VANISH_BIN:$PATH" "$BASH_BIN" scripts/skill-gate.sh 2>&1)
RC=$?
if [ "$RC" = 2 ]; then
    pass "a temporary directory lost mid-run is an environment error (2)"
else
    fail "a temporary directory lost mid-run exited $RC, expected 2" "output: $OUT"
fi
case "$OUT" in
    *"is gone or unreadable"*) pass "  ... that names the cause" ;;
    *) fail "  ... that names the cause" "output: $OUT" ;;
esac
not_in "  ... and never prints skill-gate: nothing to check" "skill-gate: nothing to check"

# -- how many cases run at once (shirabe#3394) --------------------------------

commit_case edit:scripts/check-handoff.sh
SKILL_GATE_BASE=$BASE STUB_FAIL=""
FAKE_UNAME=Darwin run_gate
expect "on macOS every script case runs two at once" 0 "script-cases --all --jobs 2"
FAKE_UNAME=Linux run_gate
expect "elsewhere they run one at a time" 0 "script-cases --all"
FAKE_UNAME=Darwin run_gate_cargo
expect "on macOS without a build they still run two at once" 0 "script-cases --all --jobs 2"
commit_case edit:crates/shirabe/Cargo.toml edit:scripts/check-handoff.sh
FAKE_UNAME=Darwin run_gate_cargo
expect "on macOS the tree's shirabe goes to the two at once too" 0 \
    "$BUILD|script-cases --all --jobs 2 SHIRABE_BIN=tree"

# The same gate with the real script-cases.py. meet.sh passes only when its
# partner runs beside it, so the two sides show what really ran.
REAL="$T/real"
mkdir -p "$REAL/scripts/lib" "$REAL/scripts/cases" "$REAL/skills/early/evals" "$REAL/skills/late/evals"
cp "$GATE" "$REAL/scripts/skill-gate.sh" || exit 1
cp "$HERE/lib/tree-shirabe.sh" "$HERE/lib/script-cases.py" "$REAL/scripts/lib/" || exit 1
printf '# early\n' >"$REAL/skills/early/SKILL.md"
printf '# late\n' >"$REAL/skills/late/SKILL.md"
cat >"$REAL/scripts/cases/meet.sh" <<'STUB'
#!/bin/sh
: >"met.$1"
n=0
while [ ! -f "met.$2" ]; do
    n=$((n + 1))
    [ "$n" -lt 100 ] || { echo "$1 ran alone"; exit 1; }
    sleep 0.1
done
STUB
printf '#!/bin/sh\nexit 0\n' >"$REAL/scripts/cases/ok.sh"
printf '#!/bin/sh\necho broken-one\nsleep 1\necho broken-two\nexit 1\n' >"$REAL/scripts/cases/broken.sh"
printf '#!/bin/sh\necho stuck-here\nsleep 300\n' >"$REAL/scripts/cases/stuck.sh"
chmod +x "$REAL"/scripts/cases/*.sh

# real_cases <run of case 2> <run of case 3>: early has 1 and 2, late 3 and 4.
real_cases() {
    printf '{"evals": [%s, %s]}\n' \
        '{"id": 1, "name": "first", "grader": "script", "handoff": "late", "run": "scripts/cases/ok.sh"}' \
        '{"id": 2, "name": "second", "grader": "script", "handoff": "late", "timeout": 20, "run": "scripts/cases/'"$1"'"}' \
        >"$REAL/skills/early/evals/evals.json"
    printf '{"evals": [%s, %s]}\n' \
        '{"id": 3, "name": "third", "grader": "script", "handoff": "early", "timeout": 20, "run": "scripts/cases/'"$2"'"}' \
        '{"id": 4, "name": "fourth", "grader": "script", "handoff": "early", "run": "scripts/cases/ok.sh"}' \
        >"$REAL/skills/late/evals/evals.json"
}
# run_real <uname>: the gate with an empty base, so every script case runs.
# OUT is its standard output, ERR its standard error.
run_real() {
    rm -f "$REAL/met.a" "$REAL/met.b"
    git -C "$REAL" add -A || exit 1
    OUT=$(cd "$REAL" && SKILL_GATE_BASE="" FAKE_UNAME=$1 PATH="$INSTALLED:$PATH" \
        "$BASH_BIN" scripts/skill-gate.sh 2>"$T/real.err")
    RC=$?
    ERR=$(cat "$T/real.err")
}
# real_is <label> <rc> <text>: the last run exited <rc> and its standard
# output holds <text>, whole lines in one piece.
real_is() {
    case "$RC|
$OUT
" in
        "$2|"*"
$3
"*) pass "$1" ;;
        *) fail "$1" "exit $RC, want $2 and [$3]; output: $OUT; standard error: $ERR" ;;
    esac
}
# plant <old> <new>: change the runner's copy, or stop if the text moved.
plant() {
    python3 - "$REAL/scripts/lib/script-cases.py" "$1" "$2" <<'PY' || exit 1
import sys
path, old, new = sys.argv[1:]
text = open(path, encoding="utf-8").read()
if text.count(old) != 1:
    sys.exit("skill-gate_test: %r is in script-cases.py %d times, want 1" % (old, text.count(old)))
open(path, "w", encoding="utf-8").write(text.replace(old, new))
PY
}
git init -q "$REAL" || exit 1

real_cases "meet.sh a b" "meet.sh b a"
run_real Darwin
real_is "macOS: two cases overlap, and the closing line counts the list" 0 "== early
PASS 1 first
PASS 2 second
== late
PASS 3 third
PASS 4 fourth
script cases: 4 of 4 passed
script cases: 4 of 4 listed ran"
if [ "$(printf '%s\n' "$ERR" | grep -cE '^script-cases: took (early 1 first|early 2 second|late 3 third|late 4 fourth): [0-9]+\.[0-9] s$')" = 4 ]; then
    pass "  ... and each case's time is on standard error"
else
    fail "  ... and each case's time is on standard error" "$ERR"
fi
run_real Linux
real_is "elsewhere: the same two never overlap" 1 "script cases: 3 of 4 passed
script cases: 4 of 4 listed ran"

real_cases broken.sh ok.sh
run_real Darwin
real_is "two at once: a failing case fails the gate, its output under its name" 1 "PASS 1 first
FAIL 2 second: exited 1
    broken-one
    broken-two
== late
PASS 3 third
PASS 4 fourth
script cases: 3 of 4 passed
script cases: 4 of 4 listed ran"

real_cases ok.sh stuck.sh
sed 's/"timeout": 20/"timeout": 2/' "$REAL/skills/late/evals/evals.json" >"$T/short.json"
cp "$T/short.json" "$REAL/skills/late/evals/evals.json"
run_real Darwin
real_is "two at once: a case that hangs fails at its limit, by name" 1 "FAIL 3 third: timed out after 2s
    stuck-here
PASS 4 fourth
script cases: 3 of 4 passed
script cases: 4 of 4 listed ran"

real_cases ok.sh ok.sh
plant 'if is_script_case(case)}' 'if is_script_case(case) and case["id"] != 2}'
run_real Darwin
real_is "two at once: a case the pool was never given fails the gate, by name" 1 \
    "FAIL 2 second: did not run: LookupError: the case was never started
== late
PASS 3 third
PASS 4 fourth
script cases: 3 of 4 passed
script cases: 3 of 4 listed ran"

cp "$HERE/lib/script-cases.py" "$REAL/scripts/lib/script-cases.py" || exit 1
plant '        started = time.monotonic()
        result, lines = judge_case(case, index)
        return result, lines, time' '        started = time.monotonic()
        if case["id"] == 3:
            raise RuntimeError("planted")
        result, lines = judge_case(case, index)
        return result, lines, time'
run_real Darwin
real_is "two at once: a case whose thread dies fails the gate, by name, and the rest still print" 1 \
    "PASS 2 second
== late
FAIL 3 third: did not run: RuntimeError: planted
PASS 4 fourth
script cases: 3 of 4 passed
script cases: 3 of 4 listed ran"

cp "$HERE/lib/script-cases.py" "$REAL/scripts/lib/script-cases.py" || exit 1
plant '        selected.append((position, case))' '        selected.extend([(position, case)] if case["id"] != 4 else [])' 
run_real Linux
real_is "one at a time: a listed case the run passes over fails the gate" 1 "script cases: 3 of 4 passed
script cases: 3 of 4 listed ran"

echo ""
echo "Results: $PASSED passed, $FAILED failed"
[ "$FAILED" -eq 0 ]
