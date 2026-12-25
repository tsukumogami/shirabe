#!/usr/bin/env bash
# skill-paths_test.sh -- hold scripts/ci/skill-paths.tsv to the shared helpers
# the skills' suites source.
#
# The skill gate's suites part (scripts/skill-gate.sh) selects a skill when a
# changed path is under skills/<skill>/ or matches a glob of the skill's row in
# scripts/ci/skill-paths.tsv. A suite that sources a helper under scripts/lib/
# runs that helper's code, so a change to the helper alone has to select the
# skill, or the change passes with the suite never run. This suite fails when
# it wouldn't.
#
# For each skill with a skills/<skill>/scripts/ directory, row or no row, it
# reads every skills/<skill>/scripts/*_test.sh (the suites
# scripts/check-skill.sh runs for the skill) and collects the
# scripts/lib/<file> each one sources: a `.` or `source` line naming
# scripts/lib/<file>, and then each such helper's own `.` or `source` lines,
# naming scripts/lib/<file> or a file beside it through
# `$(dirname "${BASH_SOURCE[0]}")/<file>`, followed until none is new. A
# helper is listed when a glob of the skill's row matches it, `*` crossing `/`
# as the gate matches. A skill with no row lists nothing, so one whose suites
# source a helper needs a row. A helper the tree doesn't have is left out,
# since the suite that sources it fails on its own, and so is a commented-out
# line.
#
# A suite that names scripts/lib/stand-in-gh, the stand-in gh it puts on PATH,
# counts as sourcing scripts/lib/stand-in-gh/gh.
#
# What it doesn't cover: any other helper a suite runs as a program instead of
# sourcing it, and a helper sourced through a variable that holds the path.
#
# The cases below run the check on throwaway trees; the last runs it on this
# repository.
#
# Usage: bash scripts/ci/skill-paths_test.sh
#
# Exit codes:
#   0 -- every case passed
#   1 -- one or more cases failed
set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO=$(cd "$HERE/../.." && pwd)

command -v python3 >/dev/null 2>&1 || { echo "skill-paths_test: python3 is required" >&2; exit 1; }

T=$(mktemp -d "${TMPDIR:-/tmp}/skill-paths-test.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT

PASSED=0
FAILED=0
pass() { PASSED=$((PASSED + 1)); printf 'PASS: %s\n' "$1"; }
fail() { FAILED=$((FAILED + 1)); printf 'FAIL: %s\n      %s\n' "$1" "${2-}"; }

# The check, written out once: python3 check.py <root> exits 0 when every
# helper is listed, 1 with one line per skill and helper that isn't, 2 when
# the table can't be read.
cat >"$T/check.py" <<'PY'
import os
import re
import sys

root = sys.argv[1]
TABLE = "scripts/ci/skill-paths.tsv"
# A `.` or `source` command: at the start of a line or after a separator.
SOURCE = re.compile(r"(?:^|[;&|({]|\s)(?:\.|source)\s+(.*)$")
# The stand-in gh is a program, put on PATH by its directory.
STAND_IN = re.compile(r"scripts/lib/stand-in-gh\b")
LIBREF = re.compile(r"scripts/lib/([A-Za-z0-9_.-]+)")
BESIDE = re.compile(r"BASH_SOURCE\[0\]\}\"?\)/([A-Za-z0-9_.-]+)")


def sourced(path, in_lib):
    """The scripts/lib file names a file's source lines name, in order."""
    names = []
    with open(path, encoding="utf-8", errors="replace") as fh:
        for line in fh:
            if line.lstrip().startswith("#"):
                continue
            if STAND_IN.search(line):
                names.append("stand-in-gh/gh")
            match = SOURCE.search(line)
            if not match:
                continue
            rest = match.group(1)
            hit = LIBREF.search(rest) or (BESIDE.search(rest) if in_lib else None)
            if hit:
                names.append(hit.group(1))
    return names


def helpers(suite):
    """Every scripts/lib helper the suite sources, directly or through another."""
    found = []
    todo = sourced(suite, False)
    while todo:
        name = todo.pop(0)
        if name in found:
            continue
        lib = os.path.join(root, "scripts", "lib", name)
        if not os.path.isfile(lib):
            continue
        found.append(name)
        todo.extend(sourced(lib, True))
    return found


def matches(glob, path):
    """The gate's match: `*` and `**` cross `/`, `?` is one character."""
    if glob in ("*", "**") or glob == path:
        return True
    pattern = "".join(".*" if c == "*" else "." if c == "?" else re.escape(c) for c in glob)
    return re.fullmatch(pattern, path) is not None


rows = {}
with open(os.path.join(root, TABLE), encoding="utf-8") as fh:
    for number, line in enumerate(fh.read().split("\n"), 1):
        if not line.strip() or line.startswith("#"):
            continue
        fields = line.split("\t")
        if len(fields) != 4:
            print(f"{TABLE}:{number}: not a row of 4 tab-separated fields")
            sys.exit(2)
        rows[fields[0]] = [g for g in fields[3].split(",") if g]

skills_dir = os.path.join(root, "skills")
skills = sorted(os.listdir(skills_dir)) if os.path.isdir(skills_dir) else []
missing = 0
sources = 0
for skill in skills:
    scripts = os.path.join(skills_dir, skill, "scripts")
    if not os.path.isdir(scripts):
        continue
    globs = rows.get(skill)
    by_helper = {}
    for name in sorted(os.listdir(scripts)):
        if not name.endswith("_test.sh"):
            continue
        for helper in helpers(os.path.join(scripts, name)):
            sources += 1
            by_helper.setdefault("scripts/lib/" + helper, []).append(name)
    for path in sorted(by_helper):
        if globs is not None and any(matches(g, path) for g in globs):
            continue
        missing += 1
        suites = by_helper[path]
        if len(suites) > 1:
            who = f"skills/{skill}/scripts/{suites[0]} and {len(suites) - 1} more source"
        else:
            who = f"skills/{skill}/scripts/{suites[0]} sources"
        if globs is None:
            print(f"{TABLE}: {skill} has no row, and {path}, which {who}, is a shared "
                  "helper, so a change to it alone doesn't run the skill's suites; "
                  f"give {skill} a row whose paths column names it")
        else:
            print(f"{TABLE}: no glob of the row of {skill} matches {path}, which {who}, "
                  "so a change to it alone doesn't run the skill's suites; add it to "
                  "the row's paths column")
if missing:
    sys.exit(1)
print(f"skill-paths: {len(rows)} rows, {sources} helper sources, every helper listed")
PY

# check <root>: holds the tree's table to its suites. Sets OUT and RC.
check() {
    RC=0
    OUT=$(python3 "$T/check.py" "$1" 2>&1) || RC=$?
}

# tree <name> <row's globs>: a tree with one row, for plan, whose suite
# sources scripts/lib/guard.sh, which sources skip.sh beside it. Prints its
# root.
tree() {
    local root="$T/$1"
    mkdir -p "$root/scripts/ci" "$root/scripts/lib" "$root/skills/plan/scripts" || exit 1
    printf '# skill\trunner\tjobs\tpaths\nplan\t-\tcheck-plan-scripts/test-plan\t%s\n' "$2" \
        >"$root/scripts/ci/skill-paths.tsv"
    cat >"$root/skills/plan/scripts/a_test.sh" <<'SH'
#!/usr/bin/env bash
. "$(dirname "$0")/../../../scripts/lib/guard.sh" || exit 1
SH
    cat >"$root/scripts/lib/guard.sh" <<'SH'
. "$(dirname "${BASH_SOURCE[0]}")/skip.sh" || exit 1
SH
    printf 'true\n' >"$root/scripts/lib/skip.sh"
    printf '%s\n' "$root"
}

root=$(tree listed 'skills/plan/**,scripts/lib/guard.sh,scripts/lib/skip.sh')
check "$root"
if [ "$RC" = 0 ] && [ "$OUT" = "skill-paths: 1 rows, 2 helper sources, every helper listed" ]; then
    pass "a row that lists every helper its suites source passes"
else
    fail "a row that lists every helper its suites source passes" "exit $RC: $OUT"
fi

root=$(tree direct 'skills/plan/**,scripts/lib/skip.sh')
check "$root"
if [ "$RC" = 1 ] && grep -qF "no glob of the row of plan matches scripts/lib/guard.sh, which skills/plan/scripts/a_test.sh sources," <<<"$OUT" \
    && grep -qF "add it to the row's paths column" <<<"$OUT" \
    && [ "$(grep -c 'no glob' <<<"$OUT")" = 1 ]; then
    pass "a helper a suite sources that the row misses fails, naming the row, the helper and the suite"
else
    fail "a helper a suite sources that the row misses fails" "exit $RC: $OUT"
fi

root=$(tree beside 'skills/plan/**,scripts/lib/guard.sh')
check "$root"
if [ "$RC" = 1 ] && grep -qF "no glob of the row of plan matches scripts/lib/skip.sh" <<<"$OUT"; then
    pass "a helper reached through another helper counts too"
else
    fail "a helper reached through another helper counts too" "exit $RC: $OUT"
fi

root=$(tree wide 'skills/plan/**,scripts/lib/**')
check "$root"
WIDE_RC=$RC
root=$(tree star 'skills/plan/**,scripts/*')
check "$root"
if [ "$WIDE_RC" = 0 ] && [ "$RC" = 0 ]; then
    pass "a glob covers the helpers it matches, with * crossing / as in the gate"
else
    fail "a glob covers the helpers it matches" "exit $WIDE_RC, then $RC: $OUT"
fi

root=$(tree two-suites 'skills/plan/**,scripts/lib/skip.sh')
cp "$root/skills/plan/scripts/a_test.sh" "$root/skills/plan/scripts/b_test.sh"
check "$root"
if [ "$RC" = 1 ] && grep -qF "matches scripts/lib/guard.sh, which skills/plan/scripts/a_test.sh and 1 more source" <<<"$OUT" \
    && [ "$(grep -c 'no glob' <<<"$OUT")" = 1 ]; then
    pass "one line per row and helper, however many suites source it"
else
    fail "one line per row and helper" "exit $RC: $OUT"
fi

root=$(tree stand-in 'skills/plan/**,scripts/lib/guard.sh,scripts/lib/skip.sh')
mkdir -p "$root/scripts/lib/stand-in-gh"
printf '#!/bin/sh\nexit 1\n' >"$root/scripts/lib/stand-in-gh/gh"
printf 'export PATH="$REPO_ROOT/scripts/lib/stand-in-gh:$PATH"\n' >>"$root/skills/plan/scripts/a_test.sh"
check "$root"
if [ "$RC" = 1 ] && grep -qF "no glob of the row of plan matches scripts/lib/stand-in-gh/gh, which skills/plan/scripts/a_test.sh sources," <<<"$OUT" \
    && [ "$(grep -c 'no glob' <<<"$OUT")" = 1 ]; then
    pass "the stand-in gh a suite puts on PATH counts as a helper"
else
    fail "the stand-in gh a suite puts on PATH counts as a helper" "exit $RC: $OUT"
fi

# Not counted: a commented-out source line, a helper the tree doesn't have, a
# file that isn't a suite, and a skill with no row whose suites source no
# helper.
root=$(tree not-counted 'skills/plan/**,scripts/lib/guard.sh,scripts/lib/skip.sh')
cat >>"$root/skills/plan/scripts/a_test.sh" <<'SH'
# . "$(dirname "$0")/../../../scripts/lib/commented.sh"
. "$(dirname "$0")/../../../scripts/lib/absent.sh"
SH
printf 'true\n' >"$root/scripts/lib/commented.sh"
printf '. "$(dirname "$0")/../../../scripts/lib/commented.sh"\n' >"$root/skills/plan/scripts/helper.sh"
mkdir -p "$root/skills/pending/scripts"
printf '#!/usr/bin/env bash\ntrue\n' >"$root/skills/pending/scripts/p_test.sh"
check "$root"
if [ "$RC" = 0 ]; then
    pass "a commented-out line, an absent helper, a non-suite file and a rowless skill sourcing nothing aren't counted"
else
    fail "what isn't counted" "exit $RC: $OUT"
fi

# A skill with no row: the gate selects it by its own directory alone, so a
# helper its suites source, directly or through another, has no row to list it.
root=$(tree rowless 'skills/plan/**,scripts/lib/guard.sh,scripts/lib/skip.sh')
mkdir -p "$root/skills/pending/scripts"
cp "$root/skills/plan/scripts/a_test.sh" "$root/skills/pending/scripts/p_test.sh"
check "$root"
if [ "$RC" = 1 ] && grep -qF "skill-paths.tsv: pending has no row, and scripts/lib/guard.sh, which skills/pending/scripts/p_test.sh sources, is a shared helper" <<<"$OUT" \
    && grep -qF "pending has no row, and scripts/lib/skip.sh, which" <<<"$OUT" \
    && grep -qF "give pending a row whose paths column names it" <<<"$OUT" \
    && [ "$(grep -c 'has no row' <<<"$OUT")" = 2 ] && [ "$(grep -c 'of the row of plan' <<<"$OUT")" = 0 ]; then
    pass "a skill with no row whose suites source a helper fails, one line per helper, naming the skill and suite"
else
    fail "a skill with no row whose suites source a helper fails" "exit $RC: $OUT"
fi

root=$(tree bad-row 'skills/plan/**')
printf 'plan\t-\tskills/plan/**\n' >>"$root/scripts/ci/skill-paths.tsv"
check "$root"
if [ "$RC" = 2 ] && grep -qF "skill-paths.tsv:3: not a row of 4 tab-separated fields" <<<"$OUT"; then
    pass "a table row with a missing field exits 2"
else
    fail "a table row with a missing field exits 2" "exit $RC: $OUT"
fi

check "$REPO"
if [ "$RC" = 0 ]; then
    pass "every skill of this repository whose suites source a helper has a row that lists it"
else
    fail "every skill of this repository whose suites source a helper has a row that lists it" "exit $RC:
$OUT"
fi

printf '\nResults: %d passed, %d failed\n' "$PASSED" "$FAILED"
[ "$FAILED" -eq 0 ]
