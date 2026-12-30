#!/usr/bin/env bash
# verification-hosted-coverage_test.sh -- does each hosted job a verification
# map row declares run every suite that row can select?
#
# A row's `hosted` declaration (skills/work-on/references/verification-map.md)
# says which hosted CI job runs the row's suites. The map can't prove that
# claim, so this suite does, for shirabe's committed map. For each row that
# declares hosted jobs, and each declared entry:
#
#   1. The declaration. `runs` is exactly `check-skill {skill}`, the full
#      check with no other flag; the workflow file exists; it has the job the
#      declared name points at (`skill-gate` for `skill-gate (ubuntu-latest)`),
#      with no `name:` of its own and a matrix of `os` alone whose fromJSON(...)
#      expression names the leg, so the name GitHub reports is the declared
#      one; and that job has a step guarded by `runner.os == 'Linux'` that runs
#      `bash scripts/skill-gate.sh`.
#   2. The trigger. The workflow's `pull_request:` paths list (not `push:`)
#      holds every path glob of every map entry that selects the row, so a
#      change that selects the row never has the job skipped by a path filter.
#   3. The selection. A throwaway repository holds a copy of the real
#      scripts/skill-gate.sh, the real map with every command's run replaced
#      by a stub, and one branch per fixture diff. For each diff the loader's
#      `run-verification.sh --start` writes run.json, whose invocations of the
#      row name the skills it selects, and `skill-gate.sh --list`, with
#      SKILL_GATE_BASE at the base, prints the job's plan. Every selected
#      skill has its plan line, the declared `runs` with {skill} replaced. The
#      one gap allowed is a skill the diff deletes: the row selects it and the
#      plan can't, and the gap is accepted only because check-skill.sh refuses
#      a skill missing at HEAD with exit 2, a failed check and never a timed-out
#      one, which this suite asserts.
#   4. The plan line runs the full check. The copied gate, run against a
#      recording stand-in check-skill.sh, passes each planned skill as the one
#      argument, with no flag.
#   5. The suites. For each diff and each selected skill, every suite
#      `check-skill.sh --changed --list <skill>` prints on the real tree, with
#      CHECK_SKILL_CHANGED set to the diff's paths, is in the skill's full set,
#      `check-skill.sh --list <skill>` without --changed. coordinate's full set
#      is every coordinate suite on disk.
#
# A sign-off-only row (`signoff_only: true`) runs one entry of a suite list,
# and its hosted job runs the whole list. It has no each, no matrix and no path
# filter, so checks 1 to 5 don't fit it; it gets these instead:
#
#   6. The declaration. `runs` is `run-suites` with the row's own arguments; the
#      workflow runs on every pull request, with no path filter; it has the
#      declared job, with no `name:`, no matrix and no job-level `if:`, so the
#      name GitHub reports is the job's id; and that job has a step that runs
#      the row's list, whole.
#   7. The entry. The list has one entry of the name the row passes to --only,
#      for pull requests, on every path. `check-rustfmt` is one of these: its
#      entry is named without the `build-and-test@` prefix the others have.
#
# A skill whose check is split for a developer's host (a `local-parts` row of
# its check-skill.tsv, scripts/check-skill.sh's --local-part) needs a map row
# for each part, or the map leaves out half of its suites without a word:
#
#   8. The parts. For every skill, the map's rows ask for exactly the parts the
#      skill has: part 1 alone, or 1 and 2 where it is split. coordinate's is
#      split, since the whole of it doesn't fit the hour one command can have.
#      For coordinate, the only split skill, on the real tree, the lists of
#      the map's own commands put together are exactly the list of the
#      undivided check, no suite or script case missing or twice, whatever the
#      change: some of its suites, a new one, another skill, shared code, none.
#      In a fix round the gate treats each part by its own record: one that
#      passed before is offered the round's base, or is carried over without a
#      run, and one that failed gets no base. The parts ignore the base, so
#      where both run, no suite the round selects is in neither. Where one is
#      carried over, the other still runs every suite it had; what a fix in
#      another skill newly selects in the carried half doesn't run (the known
#      limit in check-skill.sh's header).
#
# What such a job can still leave out is an entry signed off locally; that is
# checked when the job is read (verification-route.sh's vr_signed_off).
#
# Each check is a function, and each has a negative case: an altered copy (a
# job the workflow doesn't have, `skills/**` dropped from the pull_request
# paths, a plan missing one skill's line, a coordinate set missing one suite, a
# `runs` carrying --changed, a gate passing --changed, a map without the row for
# part 2, a part that drops a suite) must fail it.
#
# Two needs differ. Case 5 and the exit-2 assertion in 3 skip, saying so, where
# koto or python3 is missing; the macOS floor leg has no koto. Case 8 only
# lists, and check-skill.sh --list needs python3 but no koto, so it runs there.
#
# Usage: verification-hosted-coverage_test.sh
# Exit codes: 0 all pass, 1 any failed, 2 the harness could not run.
#
# bash 3.2 floor: no associative arrays, no mapfile.

set -u
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
for tool in git jq awk; do
    command -v "$tool" >/dev/null 2>&1 || { echo "$tool is required to run this suite" >&2; exit 2; }
done
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_COMMON_DIR
ROOT=$(git -C "$SCRIPT_DIR" rev-parse --show-toplevel 2>/dev/null) \
    || { echo "not inside a git working tree" >&2; exit 2; }

MAP="$ROOT/.claude/shirabe-extensions/verification-map.json"
START="$SCRIPT_DIR/run-verification.sh"
GATE="$ROOT/scripts/skill-gate.sh"
CHECK_SKILL="$ROOT/scripts/check-skill.sh"
for f in "$MAP" "$START" "$GATE" "$CHECK_SKILL"; do
    [ -r "$f" ] || { echo "$f is not readable" >&2; exit 2; }
done

PASS_COUNT=0
FAIL_COUNT=0
SKIP_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }
skip() { printf 'SKIP: %s\n' "$*"; SKIP_COUNT=$((SKIP_COUNT + 1)); }

WORKDIR=$(mktemp -d "${TMPDIR:-/tmp}/hosted-coverage-test.XXXXXX") || exit 2
WORKDIR=$(cd "$WORKDIR" && pwd -P) || exit 2
cleanup() { [ -n "${WORKDIR:-}" ] && rm -rf "$WORKDIR"; return 0; }
ktg_on_exit cleanup

export XDG_STATE_HOME="$WORKDIR/state"
export GIT_CONFIG_NOSYSTEM=1

# check-skill.sh refuses to run a check without koto, python3 and git. --list
# needs no koto, so case 8 asks for python3 itself.
CS_MISSING=""
for tool in koto python3; do
    command -v "$tool" >/dev/null 2>&1 || CS_MISSING="$CS_MISSING $tool"
done

# --- the checks ---------------------------------------------------------------------
#
# Each prints why it failed and returns 1, or returns 0 silently.

# runs_ok <runs>: the plan line is the full check, `check-skill {skill}`, with
# nothing else on it.
runs_ok() {
    [ "$1" = "check-skill {skill}" ] && return 0
    echo "runs is [$1], not [check-skill {skill}]: the plan line must be the full check with no other flag"
    return 1
}

# job_block <workflow> <job id>: the lines of that job under `jobs:`.
job_block() {
    awk -v job="$2" '
        /^[^ #]/ { injobs = ($0 ~ /^jobs:/); cur = ""; next }
        injobs && /^  [A-Za-z0-9_-]+:/ { cur = $1; sub(/:.*/, "", cur); next }
        injobs && cur == job { print }
    ' "$1"
}

# job_ok <workflow> <declared job name>: the workflow has the job the name
# points at, GitHub reports it under that name, and its Linux leg runs the
# gate.
job_ok() {
    local wf="$1" name="$2" id leg block keys os_line
    [ -f "$wf" ] || { echo "the workflow $wf does not exist"; return 1; }
    case "$name" in
        *" ("*")") id=${name%% (*}; leg=${name#* (}; leg=${leg%)} ;;
        *) echo "job [$name] is not <job> (<matrix leg>)"; return 1 ;;
    esac
    case "$id$leg" in
        *[!A-Za-z0-9._-]*) echo "job [$name] is not <job> (<matrix leg>)"; return 1 ;;
    esac
    block=$(job_block "$wf" "$id")
    [ -n "$block" ] || { echo "$wf has no job $id"; return 1; }
    if grep -q '^    name:' <<<"$block"; then
        echo "job $id sets its own name:, so GitHub doesn't report it as [$name]"; return 1
    fi
    keys=$(awk '
        /^      matrix:/ { m = 1; next }
        m && /^        [A-Za-z0-9_-]+:/ { k = $1; sub(/:.*/, "", k); print k; next }
        m && /^ *#/ { next }
        m && /^         / { next }
        m { m = 0 }' <<<"$block")
    [ "$keys" = os ] || { echo "job $id's matrix keys are [$keys], not os alone, so its reported name isn't $id (<os>)"; return 1; }
    os_line=$(grep -E '^        os: .*fromJSON\(' <<<"$block")
    case "$os_line" in
        *"\"$leg\""*) ;;
        *) echo "job $id's matrix.os expression doesn't name \"$leg\""; return 1 ;;
    esac
    case "$leg" in
        ubuntu-*) ;;
        *) echo "leg $leg is not a Linux leg, the one whose step runs the gate"; return 1 ;;
    esac
    if ! printf '%s\n' "$block" | awk -v q="'" '
            function settle() { if (linux && gate) found = 1; linux = 0; gate = 0 }
            /^      - / { settle() }
            $0 ~ ("^ +if: runner\\.os == " q "Linux" q "[ ]*$") { linux = 1 }
            /^ +run: bash scripts\/skill-gate\.sh[ ]*$/ { gate = 1 }
            END { settle(); exit !found }'; then
        echo "job $id has no step guarded by runner.os == 'Linux' that runs bash scripts/skill-gate.sh"; return 1
    fi
    return 0
}

# list_twin_ok <workflow> <declared job name> <runs> <argv json> <root>: checks
# 6 and 7 for a sign-off-only row.
list_twin_ok() {
    local wf="$1" job="$2" runs="$3" argv="$4" root="$5" want list entry block n
    [ -f "$wf" ] || { echo "the workflow $wf does not exist"; return 1; }
    jq -e 'length == 5 and .[0] == "scripts/run-suites.sh" and .[1] == "--list" and .[3] == "--only"' <<<"$argv" >/dev/null \
        || { echo "the row runs $argv, not one entry of a suite list"; return 1; }
    want="run-suites $(jq -r '.[1:] | join(" ")' <<<"$argv")"
    [ "$runs" = "$want" ] || { echo "runs is [$runs], not [$want]"; return 1; }
    list=$(jq -r '.[2]' <<<"$argv")
    entry=$(jq -r '.[4]' <<<"$argv")
    awk '/^[^ #]/ { top = $0 }
         top ~ /^on:/ && /^  [A-Za-z_]+:/ { inpr = ($0 ~ /^  pull_request:/); if (inpr) seen = 1; next }
         top ~ /^on:/ && inpr && /^    (paths|paths-ignore|types|branches|branches-ignore):/ { bad = 1 }
         END { exit !(seen && !bad) }' "$wf" \
        || { echo "$wf doesn't run on every pull request"; return 1; }
    case "$job" in *[!A-Za-z0-9_-]*) echo "job [$job] is not a job id"; return 1 ;; esac
    block=$(job_block "$wf" "$job")
    [ -n "$block" ] || { echo "$wf has no job $job"; return 1; }
    if grep -Eq '^    (name|strategy|if):' <<<"$block"; then
        echo "job $job sets a name:, a matrix or an if:, so [$job] may not be what a pull request reports"; return 1
    fi
    grep -Fxq "        run: bash scripts/run-suites.sh --list $list" <<<"$block" \
        || { echo "job $job has no step that runs the whole of $list"; return 1; }
    n=$(awk -F' [|] ' -v e="$entry" '$1 == e' "$root/$list" | grep -c .)
    [ "$n" -eq 1 ] || { echo "$list has $n entries named $entry, not one"; return 1; }
    awk -F' [|] ' -v e="$entry" '$1 == e { n = split($2, ev, ","); for (i = 1; i <= n; i++) if (ev[i] == "pr") pr = 1
                                           if (pr && $3 == "*") ok = 1 } END { exit !ok }' "$root/$list" \
        || { echo "the entry $entry of $list isn't run on every pull request, whatever changed"; return 1; }
}

# pr_paths <workflow>: the pull_request: paths list, one glob per line.
pr_paths() {
    awk -v q="'" '
        /^[^ #]/ { top = $0; inpr = 0; inpaths = 0; next }
        top ~ /^on:/ && /^  [A-Za-z_]+:/ { inpr = ($0 ~ /^  pull_request:/); inpaths = 0; next }
        inpr && /^    [A-Za-z_-]+:/ { inpaths = ($0 ~ /^    paths:/); next }
        inpr && inpaths && /^      - / {
            v = $0; sub(/^      - /, "", v); sub(/[ ]+#.*$/, "", v)
            gsub("^" q "|" q "$", "", v); gsub(/^"|"$/, "", v); print v }
    ' "$1"
}

# paths_ok <workflow> <row id>: every glob of every map entry that selects the
# row is on the workflow's pull_request: paths list (or the list has `**`).
paths_ok() {
    local list globs g missing=""
    list=$(pr_paths "$1")
    [ -n "$list" ] || { echo "$1 has no pull_request: paths list"; return 1; }
    globs=$(jq -r --arg id "$2" '.entries[] | select(.commands | index([$id])) | .paths[]' "$MAP")
    [ -n "$globs" ] || { echo "no map entry selects $2"; return 1; }
    # Read line by line: a glob in an unquoted word list would be expanded.
    while IFS= read -r g; do
        [ -n "$g" ] || continue
        grep -Fxq -- "$g" <<<"$list" && continue
        grep -Fxq -- '**' <<<"$list" && continue
        missing="$missing $g"
    done <<EOF
$globs
EOF
    [ -z "$missing" ] && return 0
    echo "the pull_request: paths list of $1 lacks:$missing"
    return 1
}

# plan_covers <selected skills> <plan> <runs> <fixture>: every selected skill
# has its plan line, except a skill missing at the fixture's HEAD, which is
# added to GAPS.
GAPS=""
plan_covers() {
    local s line missing=""
    GAPS=""
    for s in $1; do
        line=$(sed "s/[{]skill[}]/$s/g" <<<"$3")
        grep -Fxq -- "$line" <<<"$2" && continue
        if [ "$(git -C "$4" cat-file -t "HEAD:skills/$s" 2>/dev/null)" != tree ]; then
            GAPS="$GAPS $s"
            continue
        fi
        missing="$missing [$line]"
    done
    [ -z "$missing" ] && return 0
    echo "the plan lacks:$missing"
    return 1
}

# suites_covered <selected suites> <full set>: every selected suite is in the
# full set; names each one that isn't.
suites_covered() {
    local s missing=""
    for s in $1; do
        grep -Fxq -- "$s" <<<"$2" || missing="$missing $s"
    done
    [ -z "$missing" ] && return 0
    echo "not in the full set:$missing"
    return 1
}

# suite_lines <skill>: the suite lines of check-skill.sh output on stdin.
suite_lines() {
    grep -E "^skills/$1/scripts/[^/]+_test\\.sh\$" | LC_ALL=C sort
}

# expect_ok <label> <command...>: the check passes.
expect_ok() {
    local label="$1" msg
    shift
    if msg=$("$@"); then pass "$label"; else fail "$label: $msg"; fi
}

# expect_refused <label> <want fragment> <command...>: the check fails, saying
# <fragment>.
expect_refused() {
    local label="$1" want="$2" msg
    shift 2
    if msg=$("$@"); then
        fail "$label: the check passed"
    else
        case "$msg" in
            *"$want"*) pass "$label" ;;
            *) fail "$label: refused, but said [$msg], not [$want]" ;;
        esac
    fi
}

# --- 1 and 2: the declaration and the trigger -----------------------------------------

ROWS=$(jq -r '.commands | to_entries[] | select(.value | has("hosted")) | .key' "$MAP")
if [ -n "$ROWS" ]; then
    pass "the committed map declares hosted jobs on: $(printf '%s ' $ROWS)"
else
    fail "the committed map declares no hosted job on any row"
fi

# The sign-off-only rows, each declared or not, so one that loses its hosted
# entry fails here.
LIST_ROWS=$(jq -r '.commands | to_entries[] | select(.value.signoff_only == true) | .key' "$MAP")
LIST_COUNT=0
for row in $LIST_ROWS; do
    LIST_COUNT=$((LIST_COUNT + 1))
    wf=$(jq -r --arg id "$row" '.commands[$id].hosted[0].workflow // empty' "$MAP")
    job=$(jq -r --arg id "$row" '.commands[$id].hosted[0].job // empty' "$MAP")
    runs=$(jq -r --arg id "$row" '.commands[$id].hosted[0].runs // empty' "$MAP")
    argv=$(jq -c --arg id "$row" '.commands[$id].run' "$MAP")
    expect_ok "$row: $wf's job [$job] runs its list entry on every pull request" \
        list_twin_ok "$ROOT/$wf" "$job" "$runs" "$argv" "$ROOT"
done
if [ "$LIST_COUNT" -eq 7 ]; then
    pass "all seven sign-off-only rows are checked"
else
    fail "$LIST_COUNT sign-off-only rows are checked, not 7"
fi

L_WF="$ROOT/.github/workflows/build-and-test.yml"
L_LIST=scripts/ci/build-and-test.list
L_ARGV='["scripts/run-suites.sh","--list","scripts/ci/build-and-test.list","--only","check-rustfmt"]'
L_RUNS="run-suites --list $L_LIST --only check-rustfmt"
expect_refused "negative: a sign-off-only row whose runs names another entry fails" "runs is [" \
    list_twin_ok "$L_WF" build-and-test "run-suites --list $L_LIST --only build-and-test@pending" "$L_ARGV" "$ROOT"
expect_refused "negative: the job that runs the other list fails" "has no step that runs the whole of" \
    list_twin_ok "$L_WF" build-and-test-hosted "$L_RUNS" "$L_ARGV" "$ROOT"
expect_refused "negative: a job the workflow doesn't have fails for a list row" "has no job" \
    list_twin_ok "$L_WF" build-and-tes "$L_RUNS" "$L_ARGV" "$ROOT"
expect_refused "negative: an entry the list doesn't have fails" "has 0 entries named" \
    list_twin_ok "$L_WF" build-and-test "run-suites --list $L_LIST --only build-and-test@check-rustfmt" \
    "$(jq -c '.[4] = "build-and-test@check-rustfmt"' <<<"$L_ARGV")" "$ROOT"
awk '{ print } $0 == "  build-and-test:" { print "    name: Build" }' "$L_WF" > "$WORKDIR/named.yml"
expect_refused "negative: a list job with its own name fails" "sets a name:" \
    list_twin_ok "$WORKDIR/named.yml" build-and-test "$L_RUNS" "$L_ARGV" "$ROOT"
awk '{ print } $0 == "  build-and-test:" { print "    strategy:"; print "      matrix:"; print "        leg: [1, 2]" }' "$L_WF" > "$WORKDIR/matrix.yml"
expect_refused "negative: a list job with a matrix fails" "sets a name:, a matrix or an if:" \
    list_twin_ok "$WORKDIR/matrix.yml" build-and-test "$L_RUNS" "$L_ARGV" "$ROOT"
awk '{ print } $0 == "  build-and-test:" { print "    if: github.actor != \047x\047" }' "$L_WF" > "$WORKDIR/jobif.yml"
expect_refused "negative: a list job with an if: fails" "sets a name:, a matrix or an if:" \
    list_twin_ok "$WORKDIR/jobif.yml" build-and-test "$L_RUNS" "$L_ARGV" "$ROOT"
awk '{ print } $0 == "  pull_request:" { print "    paths:"; print "      - docs/**" }' "$L_WF" > "$WORKDIR/filtered.yml"
expect_refused "negative: a list workflow with a path filter fails" "doesn't run on every pull request" \
    list_twin_ok "$WORKDIR/filtered.yml" build-and-test "$L_RUNS" "$L_ARGV" "$ROOT"
mkdir -p "$WORKDIR/lists/scripts/ci" || exit 2
sed 's/^check-rustfmt | pr,push | [*] |/check-rustfmt | pr,push | crates\/** |/' "$ROOT/$L_LIST" > "$WORKDIR/lists/$L_LIST"
expect_refused "negative: a list entry limited to some paths fails" "isn't run on every pull request" \
    list_twin_ok "$L_WF" build-and-test "$L_RUNS" "$L_ARGV" "$WORKDIR/lists"
sed 's/^check-rustfmt | pr,push |/check-rustfmt | push |/' "$ROOT/$L_LIST" > "$WORKDIR/lists/$L_LIST"
expect_refused "negative: a list entry for pushes alone fails" "isn't run on every pull request" \
    list_twin_ok "$L_WF" build-and-test "$L_RUNS" "$L_ARGV" "$WORKDIR/lists"

for row in $ROWS; do
    grep -Fxq -- "$row" <<<"$LIST_ROWS" && continue
    n=$(jq -r --arg id "$row" '.commands[$id].hosted | length' "$MAP")
    i=0
    while [ "$i" -lt "$n" ]; do
        wf=$(jq -r --arg id "$row" --argjson i "$i" '.commands[$id].hosted[$i].workflow' "$MAP")
        job=$(jq -r --arg id "$row" --argjson i "$i" '.commands[$id].hosted[$i].job' "$MAP")
        runs=$(jq -r --arg id "$row" --argjson i "$i" '.commands[$id].hosted[$i].runs' "$MAP")
        expect_ok "$row: runs [$runs] is the full check with no other flag" runs_ok "$runs"
        expect_ok "$row: $wf has job [$job], reported under that name, whose Linux leg runs skill-gate.sh" \
            job_ok "$ROOT/$wf" "$job"
        expect_ok "$row: $wf's pull_request: paths cover every glob that selects the row" \
            paths_ok "$ROOT/$wf" "$row"
        i=$((i + 1))
    done
done

WF="$ROOT/.github/workflows/check-skill-gate.yml"
expect_refused "negative: a declaration naming a job the workflow doesn't have fails" \
    "has no job" job_ok "$WF" "skill-gat (ubuntu-latest)"
expect_refused "negative: a declaration naming a leg the matrix doesn't have fails" \
    "doesn't name" job_ok "$WF" "skill-gate (ubuntu-20.04)"
expect_refused "negative: a declaration naming the macOS leg fails" \
    "not a Linux leg" job_ok "$WF" "skill-gate (macos-latest)"
expect_refused "negative: a runs carrying --changed fails" \
    "no other flag" runs_ok "check-skill --changed {skill}"

# The workflow with skills/** dropped from pull_request: only.
WF_COPY="$WORKDIR/check-skill-gate.yml"
awk -v q="'" '
    /^[^ #]/ { top = $0; inpr = 0 }
    top ~ /^on:/ && /^  [A-Za-z_]+:/ { inpr = ($0 ~ /^  pull_request:/) }
    inpr && $0 == ("      - " q "skills/**" q) { next }
    { print }' "$WF" > "$WF_COPY"
copy_paths=$(pr_paths "$WF_COPY")
if grep -Fxq 'skills/*/check-skill.tsv' <<<"$copy_paths" \
        && ! grep -Fxq 'skills/**' <<<"$copy_paths" \
        && grep -Fq "'skills/**'" "$WF_COPY"; then
    expect_refused "negative: pull_request: paths without skills/** fail, though skills/*/check-skill.tsv stays and push: keeps it" \
        "lacks: skills/**" paths_ok "$WF_COPY" check-skill
else
    fail "negative: could not build the workflow copy without skills/** on pull_request:"
fi

# --- 3 and 4: the selection and the plan, over fixture diffs ----------------------------

ROW=check-skill
RUNS=$(jq -r --arg id "$ROW" '.commands[$id].hosted[0].runs // empty' "$MAP")

FIX="$WORKDIR/fixture"
mkdir -p "$FIX/bin" "$FIX/scripts/lib" "$FIX/.claude/shirabe-extensions" || exit 2
g() { git -C "$FIX" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false "$@"; }
g init -q -b main . || exit 2
jq '.commands |= map_values(.run = ["bin/stub.sh"])' "$MAP" > "$FIX/.claude/shirabe-extensions/verification-map.json" || exit 2
printf '#!/bin/sh\nexit 0\n' > "$FIX/bin/stub.sh"
chmod +x "$FIX/bin/stub.sh"
cp "$GATE" "$FIX/scripts/skill-gate.sh" || exit 2
# A recording stand-in for check-skill.sh: the gate's arguments, one line per
# call.
cat > "$FIX/scripts/check-skill.sh" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$GATE_REC"
EOF
printf 'import sys\nsys.exit(0)\n' > "$FIX/scripts/lib/script-cases.py"

# The fixture diffs: <label>|<paths>, `-` before a path deleting it.
DIFFS="a change under one skill's scripts/|skills/plan/scripts/plan-to-tasks.sh
changes under two skills|skills/plan/scripts/plan-to-tasks.sh skills/work-on/scripts/run-verification.sh
a nested scripts/testdata/ path|skills/work-on/scripts/testdata/fixture.txt
a root scripts/ change with a skill change|scripts/review-packet.sh skills/plan/SKILL.md
a change that selects all of coordinate's suites|skills/coordinate/check-skill.tsv
a deleted skill|-skills/retired/SKILL.md"
ALL_PATHS=$(printf '%s\n' "$DIFFS" | sed 's/^[^|]*|//' | tr ' ' '\n' | sed 's/^-//' | LC_ALL=C sort -u)
for p in $ALL_PATHS; do
    mkdir -p "$FIX/$(dirname "$p")"
    echo base > "$FIX/$p"
done
g add -A && g commit -q -m base || exit 2
BASE=$(g rev-parse HEAD) || exit 2

# wait_result <session>: until the supervisor has written the result, for at
# most 30s.
wait_result() {
    local res k=0
    res=$(cd "$FIX" && "$START" --locate --session "$1" 2>/dev/null | sed -n 3p)
    while [ -n "$res" ] && [ ! -f "$res" ] && [ "$k" -lt 150 ]; do
        sleep 0.2
        k=$((k + 1))
    done
}

FULL_CACHE="$WORKDIR/full"
mkdir -p "$FULL_CACHE"
# full_set <skill>: check-skill.sh --list <skill> on the real tree, cached.
full_set() {
    if [ ! -f "$FULL_CACHE/$1" ]; then
        (cd "$WORKDIR" && bash "$CHECK_SKILL" --list "$1" 2>/dev/null) | suite_lines "$1" > "$FULL_CACHE/$1"
    fi
    cat "$FULL_CACHE/$1"
}

d=0
# The diffs are read on fd 3, so nothing the loop runs can read them.
while IFS='|' read -r label paths <&3; do
    [ -n "$label" ] || continue
    d=$((d + 1))
    g checkout -q -B "d$d" "$BASE" || { fail "$label: could not branch"; continue; }
    changed=""
    for p in $paths; do
        case "$p" in
            -*) g rm -q -- "${p#-}" ;;
            *) echo "change $d" >> "$FIX/$p" ;;
        esac
        changed="$changed${p#-}
"
    done
    g add -A && g commit -q -m "diff $d" || { fail "$label: could not commit"; continue; }

    # The row's selection, from the loader.
    if ! (cd "$FIX" && "$START" --start --session "cov-$d" >"$WORKDIR/start.out" 2>&1); then
        fail "$label: --start failed: $(cat "$WORKDIR/start.out")"; continue
    fi
    wait_result "cov-$d"
    run_json="$(dirname "$(cd "$FIX" && "$START" --locate --session "cov-$d" | sed -n 3p)")/run.json"
    selected=$(jq -r --arg id "$ROW" '.invocations[] | select(.id == $id) | .argv[-1]' "$run_json" 2>/dev/null)
    if [ -z "$selected" ]; then
        fail "$label: the loader selected no $ROW invocation: $(head -c 400 "$run_json" 2>&1)"; continue
    fi
    jq -e --arg id "$ROW" --argjson h "$(jq -c --arg id "$ROW" '.commands[$id].hosted' "$MAP")" \
        '[.invocations[] | select(.id == $id) | .hosted] | all(. == $h)' "$run_json" >/dev/null 2>&1 \
        && pass "$label: each $ROW invocation carries the row's declaration" \
        || fail "$label: the $ROW invocations don't carry the row's declaration"

    # Part 2 of a split check is selected with part 1, for that skill alone.
    second=$(jq -r '.invocations[] | select(.id == "check-skill-2") | .argv[-1]' "$run_json" 2>/dev/null | tr '\n' ' ')
    want=""
    grep -Fxq coordinate <<<"$selected" && want="coordinate "
    if [ "$second" = "$want" ]; then
        pass "$label: the row for part 2 selects [${want% }]"
    else
        fail "$label: the row for part 2 selects [${second% }], not [${want% }]"
    fi

    # The job's plan for the same base and head.
    plan=$(cd "$WORKDIR" && SKILL_GATE_BASE="$BASE" bash "$FIX/scripts/skill-gate.sh" --list 2>"$WORKDIR/gate.err")
    gate_rc=$?
    if [ "$gate_rc" -ne 0 ]; then
        fail "$label: skill-gate.sh --list exited $gate_rc: $(cat "$WORKDIR/gate.err")"; continue
    fi
    sel_words=$(printf '%s ' $selected)
    if msg=$(plan_covers "$selected" "$plan" "$RUNS" "$FIX"); then
        pass "$label: every skill the row selects ($sel_words) has its plan line, a skill missing at HEAD excepted"
    else
        fail "$label: selected $sel_words: $msg"
    fi
    # Again outside a command substitution, for the gaps it records.
    plan_covers "$selected" "$plan" "$RUNS" "$FIX" >/dev/null
    gaps=$GAPS

    case "$label" in
        "a deleted skill")
            if [ "$gaps" = " retired" ]; then
                pass "$label: the row selects the deleted skill and the plan doesn't, the one gap"
            else
                fail "$label: the gap is [$gaps], not [ retired]"
            fi
            if [ -n "$CS_MISSING" ]; then
                skip "$label: check-skill.sh's exit 2 for a skill missing at HEAD (needs$CS_MISSING, not on PATH)"
            else
                out=$(cd "$WORKDIR" && CHECK_SKILL_ROOT="$FIX" bash "$CHECK_SKILL" --changed retired 2>&1)
                rc=$?
                case "$rc:$out" in
                    "2:"*"no such skill"*) pass "$label: check-skill.sh refuses the deleted skill with exit 2, a failed check, never a timeout" ;;
                    *) fail "$label: check-skill.sh on the deleted skill exited $rc: $out" ;;
                esac
            fi ;;
        *)
            [ -z "$gaps" ] && pass "$label: no gap" || fail "$label: a gap where no skill was deleted:$gaps" ;;
    esac

    if [ "$label" = "changes under two skills" ]; then
        drop=$(grep -Fx 'check-skill plan' <<<"$plan")
        short=$(grep -Fxv 'check-skill plan' <<<"$plan")
        if [ -n "$drop" ]; then
            expect_refused "negative: a plan with one selected skill's line removed fails" \
                "[check-skill plan]" plan_covers "$selected" "$short" "$RUNS" "$FIX"
        else
            fail "negative: the two-skill plan has no check-skill plan line to remove: [$plan]"
        fi
        expect_refused "negative: a runs carrying --changed matches no plan line" \
            "the plan lacks" plan_covers "$selected" "$plan" "check-skill --changed {skill}" "$FIX"

        # 4: the gate runs each planned skill as the one argument.
        : > "$WORKDIR/gate.rec"
        (cd "$WORKDIR" && GATE_REC="$WORKDIR/gate.rec" SKILL_GATE_BASE="$BASE" \
            bash "$FIX/scripts/skill-gate.sh" >/dev/null 2>&1)
        want=$(printf '%s\n' "$plan" | sed -n 's/^check-skill //p' | LC_ALL=C sort)
        got=$(LC_ALL=C sort "$WORKDIR/gate.rec")
        if [ -n "$want" ] && [ "$got" = "$want" ]; then
            pass "the gate runs each plan line as scripts/check-skill.sh <skill>, with no other flag"
        else
            fail "the gate ran check-skill.sh with [$(tr '\n' ';' < "$WORKDIR/gate.rec")], want [$(printf '%s' "$want" | tr '\n' ';')]"
        fi
        sed 's|bash scripts/check-skill.sh "|bash scripts/check-skill.sh --changed "|' "$GATE" > "$FIX/scripts/skill-gate-altered.sh"
        : > "$WORKDIR/gate.rec"
        (cd "$WORKDIR" && GATE_REC="$WORKDIR/gate.rec" SKILL_GATE_BASE="$BASE" \
            bash "$FIX/scripts/skill-gate-altered.sh" >/dev/null 2>&1)
        got=$(LC_ALL=C sort "$WORKDIR/gate.rec")
        if ! grep -Fq -- '--changed "' "$FIX/scripts/skill-gate-altered.sh"; then
            fail "negative: could not build a gate copy that passes --changed"
        elif [ "$got" != "$want" ]; then
            pass "negative: a gate whose plan line runs check-skill.sh --changed fails the check"
        else
            fail "negative: a gate passing --changed still matched [$got]"
        fi
        rm -f "$FIX/scripts/skill-gate-altered.sh"
    fi

    # 5: every suite the row's command can select is in the skill's full set.
    if [ -n "$CS_MISSING" ]; then
        skip "$label: the suite sets (check-skill.sh needs$CS_MISSING, not on PATH)"
        continue
    fi
    for s in $selected; do
        case " $gaps " in *" $s "*) continue ;; esac
        out=$(cd "$WORKDIR" && CHECK_SKILL_CHANGED="$changed" bash "$CHECK_SKILL" --changed --list "$s" 2>&1)
        rc=$?
        if [ "$rc" -ne 0 ]; then
            fail "$label: check-skill.sh --changed --list $s exited $rc: $(printf '%s' "$out" | tail -n 5)"; continue
        fi
        sel_suites=$(printf '%s\n' "$out" | suite_lines "$s")
        full=$(full_set "$s")
        if [ -z "$full" ]; then
            fail "$label: check-skill.sh --list $s listed no suite"; continue
        fi
        if msg=$(suites_covered "$sel_suites" "$full"); then
            pass "$label: the $(printf '%s\n' "$sel_suites" | grep -c .) suites --changed selects for $s are all in its full set of $(printf '%s\n' "$full" | grep -c .)"
        else
            fail "$label: $s: $msg"
        fi
        if [ "$s" = coordinate ] && [ "$label" = "a change that selects all of coordinate's suites" ]; then
            case "$out" in
                *"runs every suite"*) ;;
                *) fail "$label: --changed doesn't run every coordinate suite: $(printf '%s\n' "$out" | grep '^check-skill: --changed')" ;;
            esac
            if [ "$sel_suites" = "$full" ]; then
                pass "$label: the selection is coordinate's whole set"
            else
                fail "$label: the selection is not coordinate's whole set"
            fi
            COORD_SELECTED=$sel_suites
        fi
    done
done 3<<EOF
$DIFFS
EOF

if [ -z "$CS_MISSING" ]; then
    full=$(full_set coordinate)
    on_disk=$(cd "$ROOT" && ls skills/coordinate/scripts/*_test.sh | LC_ALL=C sort)
    if [ -n "$full" ] && [ "$full" = "$on_disk" ]; then
        pass "coordinate's full set is every coordinate suite on disk ($(printf '%s\n' "$full" | grep -c .))"
    else
        fail "coordinate's full set differs from the suites on disk"
    fi
    dropped=$(printf '%s\n' "$full" | sed -n 1p)
    short=$(printf '%s\n' "$full" | sed 1d)
    expect_refused "negative: a coordinate set missing one suite fails, naming it" \
        "$dropped" suites_covered "${COORD_SELECTED:-$full}" "$short"
else
    skip "coordinate's full set against the suites on disk (check-skill.sh needs$CS_MISSING, not on PATH)"
fi

# --- 8: the parts of a split check ----------------------------------------------------

# part_rows <map> <skill>: the ids of the rows that run check-skill.sh for the
# skill on a change under it, in the map's order.
part_rows() {
    jq -r --arg s "$2" '. as $m
        | [$m.entries[] | select(.paths | index("skills/**")) | .commands[]] as $ids
        | $m.commands | to_entries[]
        | select(.key as $k | $ids | index($k))
        | select(.value.run[0] == "scripts/check-skill.sh")
        | select(.value.each == "skills/*" or .value.each == "skills/" + $s) | .key' "$1"
}
# is_split <skill>: its check-skill.tsv has a local-parts row.
is_split() { grep -q "^local-parts$(printf '\t')" "$ROOT/skills/$1/check-skill.tsv" 2>/dev/null; }
# parts_asked_ok <map> <skill>: the rows ask for the parts the skill has.
parts_asked_ok() {
    local id asked="" want=1 secs=""
    ! is_split "$2" || want="1 2"
    for id in $(part_rows "$1" "$2"); do
        asked="$asked $(jq -r --arg id "$id" '.commands[$id].run as $r | ($r | index("--local-part")) as $i
            | if $i == null then "whole" else $r[$i + 1] end' "$1")"
        secs=$(jq -r --arg id "$id" '.commands[$id].timeout_secs // 1800' "$1")
    done
    [ "$asked" = " $want" ] && return 0
    echo "the map's rows for the $2 skill ask for [${asked# }], not [$want]"
    # The words of shirabe#2993, whose failure this is.
    [ "$asked$secs" != " whole3600" ] || [ "$2" != coordinate ] \
        || echo "the coordinate skill's \`check-skill\` run has every suite in one hour (\`timeout_secs\` $secs)"
    return 1
}
# The tree the lists are taken from.
TREE=$ROOT
# list_of <argv...>: what that check-skill.sh command would run, one suite or
# script case a line, repeats kept.
list_of() {
    local out
    out=$(cd "$TREE" && bash "$@" 2>&1) \
        || { echo "refused: $* : $(printf '%s' "$out" | tail -n 2)"; return 1; }
    printf '%s\n' "$out" | grep -E '^(skills/|script case: )'
}
# check_list <changed paths> <argv...>: the same, for a change to those paths.
check_list() {
    local changed="$1"
    shift
    (export CHECK_SKILL_CHANGED="$changed"; list_of "$@")
}
# parts_list <map> <skill> <changed paths>: the lists of the map's commands for
# the skill, put together.
parts_list() {
    local id words
    for id in $(part_rows "$1" "$2"); do
        words=$(jq -r --arg id "$id" '.commands[$id].run | join(" ")' "$1")
        # shellcheck disable=SC2086 # the row's own words
        check_list "$3" $words --list "$2"
    done
}
# same_lists <whole> <parts>: the same lines, each as often.
same_lists() {
    local a b
    a=$(printf '%s\n' "$1" | LC_ALL=C sort)
    b=$(printf '%s\n' "$2" | LC_ALL=C sort)
    [ -n "$1" ] && [ "$a" = "$b" ] && return 0
    echo "missing: $(LC_ALL=C comm -23 <(printf '%s\n' "$a") <(printf '%s\n' "$b") | tr '\n' ' '); repeated or extra: $(LC_ALL=C comm -13 <(printf '%s\n' "$a") <(printf '%s\n' "$b") | tr '\n' ' ')"
    return 1
}

# all_in_either <wanted> <list> <list>: every line wanted is in one list or both.
all_in_either() {
    local left
    left=$(LC_ALL=C comm -23 <(printf '%s\n' "$1" | LC_ALL=C sort -u) <(printf '%s\n%s\n' "$2" "$3" | LC_ALL=C sort -u))
    [ -n "$1" ] && [ -z "$left" ] && return 0
    echo "in neither: $(printf '%s\n' "$left" | grep -c .): $(printf '%s' "$left" | tr '\n' ' ')"
    return 1
}

for dir in "$ROOT"/skills/*/; do
    s=$(basename "$dir")
    expect_ok "$s: the map's rows ask for every part its check has" parts_asked_ok "$MAP" "$s"
done
if is_split coordinate; then
    pass "coordinate's check is split in two"
else
    fail "coordinate's check isn't split: no local-parts row in its check-skill.tsv"
fi

# selected_argv <map> <changed paths as a JSON array>: what the gate's own
# selection starts for the change, one command a line, in order.
selected_argv() {
    # shellcheck source=/dev/null
    (. "$SCRIPT_DIR/verification-lib.sh" && verification_map_select "$(cat "$1")" "$2") \
        | jq -r 'if .error then "error: \(.error)" else .invocations[] | "\(.check) \(.argv | join(" "))" end'
}
# The row for part 2 shares its entry with check-skill, so every change under
# skills/ names it. A change it has no directory for leaves it out of the plan
# altogether: no command without a skill, and none for another skill.
P1="scripts/check-skill.sh --changed --local-part 1"
P2="scripts/check-skill.sh --changed --local-part 2"
# <what>|<changed paths>|<the plan, its lines joined by ;>
while IFS='|' read -r what changed want <&3; do
    got=$(selected_argv "$MAP" "$changed" | paste -s -d ';' -)
    if [ "$got" = "$want" ]; then
        pass "a change to $what plans [$want]"
    else
        fail "a change to $what plans [$got], not [$want]"
    fi
done 3<<EOF
another skill alone|["skills/execute/SKILL.md"]|check-skill:execute $P1 execute
coordinate alone|["skills/coordinate/SKILL.md"]|check-skill:coordinate $P1 coordinate;check-skill-2:coordinate $P2 coordinate
both|["skills/coordinate/SKILL.md","skills/execute/SKILL.md"]|check-skill:coordinate $P1 coordinate;check-skill:execute $P1 execute;check-skill-2:coordinate $P2 coordinate
a file directly in skills/ beside another skill|["skills/notes.md","skills/execute/SKILL.md"]|check-skill:execute $P1 execute
a file directly in skills/ alone|["skills/notes.md"]|
EOF

jq 'del(.commands["check-skill-2"]) | .entries |= map(.commands |= map(select(. != "check-skill-2")))' "$MAP" > "$WORKDIR/one-part.json"
if ! command -v python3 >/dev/null 2>&1; then
    skip "the parts' lists against the undivided check (check-skill.sh needs python3, not on PATH)"
elif is_split coordinate; then
    # A copy of the tree with one more suite in coordinate, which nothing names
    # and which has no cost row, in a repository of its own.
    COPY="$WORKDIR/copy"
    NEW=skills/coordinate/scripts/zz-parts-probe_test.sh
    HOLDING=skills/coordinate/scripts/state-holding.sh
    mkdir "$COPY" && cp -R "$ROOT/skills" "$ROOT/scripts" "$ROOT/references" "$ROOT/koto-templates" "$COPY/" || exit 2
    printf '#!/usr/bin/env bash\nexit 0\n' > "$COPY/$NEW"
    commit_copy() {
        (cd "$COPY" && git add -A && git -c user.name=t -c user.email=t@example.com commit -qm "$1") >/dev/null 2>&1 || exit 2
    }
    (cd "$COPY" && git init -q -b main .) >/dev/null 2>&1 || exit 2
    commit_copy base

    # <what the change selects>|<changed path>
    while IFS='|' read -r what path <&3; do
        TREE=$ROOT
        [ "$path" != "$NEW" ] || TREE=$COPY
        whole=$(check_list "$path" scripts/check-skill.sh --changed --list coordinate)
        parts=$(parts_list "$MAP" coordinate "$path")
        n=$(printf '%s\n' "$whole" | suite_lines coordinate | grep -c .)
        all=$(full_set coordinate | grep -c .)
        [ "$TREE" = "$ROOT" ] || all=$((all + 1))
        case "$what" in
            every) [ "$n" -eq "$all" ] ;;
            few) [ "$n" -gt 0 ] && [ "$n" -lt 10 ] ;;
            *) [ "$n" -gt 2 ] && [ "$n" -lt "$all" ] ;;
        esac && pass "a change to ${path:-nothing} selects $what of coordinate's $all suites ($n)" \
            || fail "a change to ${path:-nothing} selects $n of coordinate's $all suites, not $what"
        [ "$path" != "$NEW" ] || case "$whole" in
            *"$NEW"*) pass "  ... the new suite among them" ;;
            *) fail "  ... but not the new suite" ;;
        esac
        expect_ok "a change to ${path:-nothing}: the two parts together are exactly the undivided check" \
            same_lists "$whole" "$parts"
        case "$whole" in
            *"script case: "*) pass "  ... and the script cases are among them" ;;
            *) fail "  ... but the undivided list has no script case" ;;
        esac
        expect_refused "negative: $what of its suites, a map without the row for part 2 fails" "missing: s" \
            same_lists "$whole" "$(parts_list "$WORKDIR/one-part.json" coordinate "$path")"
        first=$(printf '%s\n' "$parts" | sed -n 1p)
        expect_refused "negative: $what of its suites, a part that drops a suite fails, naming it" "missing: $first" \
            same_lists "$whole" "$(printf '%s\n' "$parts" | sed 1d)"
        expect_refused "negative: $what of its suites, a suite in both parts fails, naming it" "repeated or extra: $first" \
            same_lists "$whole" "$parts
$first"
    done 3<<EOF
every|skills/coordinate/check-skill.tsv
some|$HOLDING
few|$NEW
every|skills/execute/SKILL.md
every|scripts/lib/suite-skip.sh
every|
EOF
    TREE=$ROOT

    # A fix round, one part passed before and one not. Inside coordinate both
    # run again: the gate gives the one that passed the round's base
    # (SHIRABE_VERIFY_BASE) and the other none. The branch changed the skill's
    # check-skill.tsv, which selects every suite; the round changed one script.
    (cd "$COPY" && git checkout -q -b topic && printf '# more\n' >> skills/coordinate/check-skill.tsv) >/dev/null 2>&1 || exit 2
    commit_copy branch
    BASE=$(git -C "$COPY" rev-parse HEAD) || exit 2
    printf '# more\n' >> "$COPY/$HOLDING"
    commit_copy round
    TREE=$COPY
    # shellcheck disable=SC2086 # P1 and P2 are the map's own words
    {
        wanted=$(export SHIRABE_VERIFY_BASE="$BASE"; list_of scripts/check-skill.sh --changed --list coordinate | suite_lines coordinate)
        n=$(printf '%s\n' "$wanted" | grep -c .)
        based1=$(export SHIRABE_VERIFY_BASE="$BASE"; list_of $P1 --list coordinate)
        based2=$(export SHIRABE_VERIFY_BASE="$BASE"; list_of $P2 --list coordinate)
        free1=$(list_of $P1 --list coordinate)
        free2=$(list_of $P2 --list coordinate)
    }
    TREE=$ROOT
    [ "$n" -gt 2 ] && [ "$n" -lt "$(full_set coordinate | grep -c .)" ] \
        && pass "a fix round's own change selects some of coordinate's suites ($n)" \
        || fail "a fix round's own change selects $n of coordinate's suites, not some"
    expect_ok "a fix round, part 1 passed before and part 2 not: every suite the round selects is in a part" \
        all_in_either "$wanted" "$based1" "$free2"
    expect_ok "a fix round, part 2 passed before and part 1 not: every suite the round selects is in a part" \
        all_in_either "$wanted" "$free1" "$based2"

    # A fix in another skill alone starts neither part again, so the one that
    # passed is carried over with the suites it had; the one that failed runs
    # again, on a branch that now selects every suite.
    # shellcheck disable=SC2086 # as above
    {
        before1=$(check_list "$HOLDING" $P1 --list coordinate)
        before2=$(check_list "$HOLDING" $P2 --list coordinate)
        after1=$(check_list "$HOLDING
skills/execute/SKILL.md" $P1 --list coordinate)
        after2=$(check_list "$HOLDING
skills/execute/SKILL.md" $P2 --list coordinate)
    }
    expect_ok "a fix in another skill, part 1 failed before: it runs all the suites it had" \
        all_in_either "$before1" "$after1" ""
    expect_ok "a fix in another skill, part 2 failed before: it runs all the suites it had" \
        all_in_either "$before2" "$after2" ""
    first=$(printf '%s\n' "$before1" | sed -n 1p)
    expect_refused "negative: a suite in neither part fails, naming it" "in neither: 1: $first" \
        all_in_either "$before1" "$(printf '%s\n' "$before1" | sed 1d)" "$before2"
fi
expect_refused "negative: a map without the row for part 2 asks for too little" "ask for [1], not [1 2]" \
    parts_asked_ok "$WORKDIR/one-part.json" coordinate
# The map as it was before the split, one undivided row for every skill.
jq '.commands["check-skill"].run = ["scripts/check-skill.sh", "--changed"]' "$WORKDIR/one-part.json" > "$WORKDIR/undivided.json"
expect_refused "negative: a map with one undivided row fails, naming the hour" "has every suite in one hour" \
    parts_asked_ok "$WORKDIR/undivided.json" coordinate
jq '.commands["check-skill-2"].each = "skills/*"' "$MAP" > "$WORKDIR/part-too-many.json"
expect_refused "negative: a map that asks for part 2 of a skill that isn't split fails" "ask for [1 2], not [1]" \
    parts_asked_ok "$WORKDIR/part-too-many.json" plan

printf '\n%d passed, %d failed, %d skipped\n' "$PASS_COUNT" "$FAIL_COUNT" "$SKIP_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
