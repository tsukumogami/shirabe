#!/usr/bin/env bash
# workflow-start_test.sh -- does ci-argv-jobs.sh say a pull request starts a
# job only when GitHub is known to start it, for a job a verification map row
# names (`twins`) and for one found by its command (`jobs`)?
# Part of the work-on skill
#
# Three throwaway repositories under $TMPDIR: two are read with the coverage
# reader, and one without a map is planned by run-verification.sh, with a koto
# stand-in that keeps context keys as files. Nothing here reaches the network
# or starts a workflow's command, and no real koto or gh is called.
#
# Cases:
#   - the pattern tables of GitHub's workflow syntax page, "Patterns to match
#     file paths" and "Patterns to match branches and tags", row by row, with
#     the `!` and paths-ignore rules of the same page: each expected answer
#     follows from that page;
#   - the no-map route (run-verification.sh --plan in a repository without a
#     map): a `**/` pattern matches a root file there too, and a change whose
#     list of paths is too long for one argument is still read;
#   - a change of more than 3,000 files: GitHub compares a path filter with
#     the first 3,000 only, so no job behind one is said to start, and a job
#     behind none still is;
#   - a named job's `if` and `needs`, a workflow no pull request starts, and a
#     reusable workflow's called job, read by the same rules: whatever isn't
#     known to run is said not to, with what stops it;
#   - a workflow only pull_request_target starts, whose run usually checks out
#     the base branch: no check is left to it, named or found by its command,
#     and one pull_request starts too is judged by its pull_request filters;
#   - a job no event can start at this head, told apart from one that only
#     might not start: a doubt, or another trigger such as push, is not never;
#   - the check names a twin is looked for by: a matrix job named bare covers
#     every leg, one named with its values covers that leg, and each says
#     whether that may be more than one check; a job named by an expression
#     alone can't be told from the others, so it isn't said to start;
#   - which of those names are the job's own, how many checks it reports and
#     which names other jobs of its workflow can report.
#
# Usage: workflow-start_test.sh
# Exit codes: 0 all pass, 1 any failed, 2 the harness could not run.
#
# Bash 3.2: no associative arrays, no mapfile.

set -u
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
CIAJ="$SCRIPT_DIR/ci-argv-jobs.sh"
RV="$SCRIPT_DIR/run-verification.sh"

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }
eq() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1: want [$2], got [$3]"; fi; }

for tool in git jq; do
    command -v "$tool" >/dev/null 2>&1 || { echo "$tool is required to run this suite" >&2; exit 2; }
done
case "$(yq --version 2>&1)" in
    *mikefarah/yq*' version v4.'* | *mikefarah/yq*' version 4.'*) ;;
    *) suite_skip "mikefarah yq v4 not on PATH -- the workflows can't be read, so no job can be checked" ;;
esac

WORKDIR=$(mktemp -d "${TMPDIR:-/tmp}/workflow-start-test.XXXXXX") || exit 2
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

# --- the pattern tables --------------------------------------------------------------

# <filter> | <its patterns> | <changed files, or the base branch> | <does the
# workflow run>. A list's items are separated by one space.
TABLE='paths|*|README.md|yes
paths|*|server.rb|yes
paths|*|docs/file.txt|no
paths|*.jsx?|page.js|yes
paths|*.jsx?|page.jsx|yes
paths|**|all/the/files.md|yes
paths|*.js|app.js|yes
paths|*.js|index.js|yes
paths|*.js|src/js/app.js|no
paths|**.js|index.js|yes
paths|**.js|js/index.js|yes
paths|**.js|src/js/app.js|yes
paths|docs/*|docs/README.md|yes
paths|docs/*|docs/file.txt|yes
paths|docs/*|docs/mona/octocat.txt|no
paths|docs/**|docs/README.md|yes
paths|docs/**|docs/mona/octocat.txt|yes
paths|docs/**|README.md|no
paths|docs/**/*.md|docs/README.md|yes
paths|docs/**/*.md|docs/mona/hello-world.md|yes
paths|docs/**/*.md|docs/a/markdown/file.md|yes
paths|docs/**/*.md|docsREADME.md|no
paths|**/docs/**|docs/hello.md|yes
paths|**/docs/**|dir/docs/my-file.txt|yes
paths|**/docs/**|space/docs/plan/space.doc|yes
paths|**/docs/**|mydocs/hello.md|no
paths|**/README.md|README.md|yes
paths|**/README.md|js/README.md|yes
paths|**/README.md|MYREADME.md|no
paths|**/*src/**|a/src/app.js|yes
paths|**/*src/**|my-src/code/js/app.js|yes
paths|**/*-post.md|my-post.md|yes
paths|**/*-post.md|path/their-post.md|yes
paths|**/migrate-*.sql|migrate-10909.sql|yes
paths|**/migrate-*.sql|db/migrate-v1.0.sql|yes
paths|**/migrate-*.sql|db/sept/migrate-v1.sql|yes
paths|*.md !README.md|hello.md|yes
paths|*.md !README.md|README.md|no
paths|*.md !README.md|docs/hello.md|no
paths|*.md !README.md|README.md hello.md|yes
paths|*.md !README.md README*|hello.md|yes
paths|*.md !README.md README*|README.md|yes
paths|*.md !README.md README*|README.doc|yes
paths|sub-project/** !sub-project/docs/**|sub-project/index.js|yes
paths|sub-project/** !sub-project/docs/**|sub-project/docs/readme.md|no
paths|src/** !**/*.md|src/README.md|no
paths-ignore|docs/**|docs/README.md|no
paths-ignore|docs/**|docs/README.md src/a.js|yes
paths-ignore|**/*.md|README.md|no
paths-ignore|**/*.md|README.md docs/a.md|no
paths-ignore|**/*.md|README.md app.js|yes
branches|feature/*|feature/my-branch|yes
branches|feature/*|feature/beta-a/my-branch|no
branches|feature/**|feature/beta-a/my-branch|yes
branches|main releases/**|main|yes
branches|main releases/**|releases/mona-the-octocat|yes
branches|*|main|yes
branches|*|all/the/branches|no
branches|**|all/the/branches|yes
branches|*feature|mona-feature|yes
branches|*feature|ver-10-feature|yes
branches|v2*|v2.9|yes
branches|v[12].[0-9]+.[0-9]+|v1.10.1|yes
branches|v[12].[0-9]+.[0-9]+|v2.0.0|yes
branches|v[12].[0-9]+.[0-9]+|v3.0.0|no
branches-ignore|releases/**|main|yes
branches-ignore|releases/**|releases/10|no'

REPO="$WORKDIR/table"
mkdir -p "$REPO/.github/workflows" "$REPO/.claude"
cd "$REPO" || exit 2
git init -q -b main .
echo '{"schema": "shirabe-verification-map/v1", "commands": {"x": {"run": ["true"]}}, "entries": [], "default": ["x"]}' > .claude/map.json

# words <text>: the space-separated items, as a JSON array.
words() { jq -cn --arg s "$1" '$s | split(" ")'; }

# One workflow a filter, w<n>.yml, whose job j runs scripts/w<n>.sh.
: > "$WORKDIR/filters"
printf '%s\n' "$TABLE" | cut -d'|' -f1,2 | sort -u > "$WORKDIR/filters"
N=0
while IFS='|' read -r kind patterns; do
    N=$((N + 1))
    printf 'on:\n  pull_request:\n    %s: %s\njobs:\n  j:\n    runs-on: ubuntu-latest\n    steps:\n      - run: scripts/w%s.sh\n' \
        "$kind" "$(words "$patterns")" "$N" > ".github/workflows/w$N.yml"
done < "$WORKDIR/filters"
printf 'on:\n  pull_request:\njobs:\n  j:\n    runs-on: ubuntu-latest\n    steps:\n      - run: scripts/open.sh\n' > .github/workflows/open.yml
git add -A && git commit -q -m init
"$CIAJ" model "$REPO" HEAD .claude/map.json "$WORKDIR/table.m" >/dev/null 2>"$WORKDIR/err" \
    || { echo "the tables' workflows could not be read: $(cat "$WORKDIR/err")" >&2; exit 2; }
TWINS=$(jq -cn --argjson n "$N" '[(range(1; $n + 1) | tostring | "w" + .), "open"
    | {key: ., workflow: ".github/workflows/\(.).yml", job: "j"}]')
TARGETS=$(jq -c '[.[] | {key, argvs: [["scripts/\(.key).sh"]]}]' <<<"$TWINS")

# starts <changed json> <base>: per workflow, {<key>: [<as a named job>, <as a found one>]}.
starts() {
    "$CIAJ" twins "$WORKDIR/table.m" "$TWINS" "$1" "$2" > "$WORKDIR/t.json" || return 1
    "$CIAJ" jobs "$WORKDIR/table.m" "$TARGETS" "$1" "$2" > "$WORKDIR/j.json" || return 1
    jq -cn --slurpfile t "$WORKDIR/t.json" --slurpfile j "$WORKDIR/j.json" '
        [$t[0][] | . as $x | {key, value: [.starts, (first($j[0][] | select(.key == $x.key)) | .jobs | length > 0)]}] | from_entries'
}

echo "--- GitHub's pattern tables, for a named job and a found one"
# The rows are taken change by change, so each change is read once.
printf '%s\n' "$TABLE" | awk -F'|' '{ print ($1 ~ /^branches/ ? "base" : "files") "|" $3 }' | sort -u > "$WORKDIR/changes"
while IFS='|' read -r what subject; do
    if [ "$what" = base ]; then
        GOT=$(starts '["a.txt"]' "$subject") || fail "$subject: the lookup failed"
    else
        GOT=$(starts "$(words "$subject")" main) || fail "$subject: the lookup failed"
    fi
    while IFS='|' read -r kind patterns s want; do
        [ "$s" = "$subject" ] || continue
        case "$what:$kind" in base:branches* | files:paths*) ;; *) continue ;; esac
        n=$(grep -nxF "$kind|$patterns" "$WORKDIR/filters" | cut -d: -f1)
        [ "$want" = yes ] && want='[true,true]' || want='[false,false]'
        eq "$kind [$patterns] and $subject" "$want" "$(jq -c --arg k "w$n" '.[$k]' <<<"$GOT")"
    done <<EOF
$TABLE
EOF
done < "$WORKDIR/changes"

echo "--- a change of more files than GitHub compares with a path filter"
# Each of these two filters admits every file big lists; only the count differs.
EVERY=w$(grep -nxF 'paths|**' "$WORKDIR/filters" | cut -d: -f1)
IGNORE=w$(grep -nxF 'paths-ignore|docs/**' "$WORKDIR/filters" | cut -d: -f1)
big() { # <count>: that many changed files, as a JSON array
    jq -cn --argjson n "$1" '[range($n) | "f\(.)"]'
}
pick='[.[$a], .[$b], .open] | map(unique) | tojson'
eq "3,000 files: every workflow is judged" '[[true],[true],[true]]' \
    "$(starts "$(big 3000)" main | jq -r --arg a "$EVERY" --arg b "$IGNORE" "$pick")"
eq "3,001 files: none behind a path filter is said to start" '[[false],[false],[true]]' \
    "$(starts "$(big 3001)" main | jq -r --arg a "$EVERY" --arg b "$IGNORE" "$pick")"
WHY=$(jq -r --arg k "$EVERY" '.[] | select(.key == $k) | .why' "$WORKDIR/t.json")
eq "3,001 files: the reason says so" \
    "its workflow filters on paths, and GitHub compares only the first 3000 of the 3001 changed files" "$WHY"

# --- what else keeps a named job from running ------------------------------------------

REPO="$WORKDIR/jobs"
mkdir -p "$REPO/.github/workflows" "$REPO/.claude"
cd "$REPO" || exit 2
git init -q -b main .
cp "$WORKDIR/table/.claude/map.json" .claude/map.json
cat > .github/workflows/ci.yml <<'EOF'
on:
  pull_request:
jobs:
  plain: {runs-on: ubuntu-latest, steps: [{run: "true"}]}
  only-pr: {if: "github.event_name == 'pull_request'", runs-on: ubuntu-latest, steps: [{run: "true"}]}
  only-push: {if: "github.event_name == 'push'", runs-on: ubuntu-latest, steps: [{run: "true"}]}
  only-ready: {if: "!github.event.pull_request.draft", runs-on: ubuntu-latest, steps: [{run: "true"}]}
  after-plain: {needs: plain, runs-on: ubuntu-latest, steps: [{run: "true"}]}
  after-push: {needs: [plain, only-push], runs-on: ubuntu-latest, steps: [{run: "true"}]}
  after-both: {needs: after-push, runs-on: ubuntu-latest, steps: [{run: "true"}]}
  legs: {strategy: {matrix: {os: [ubuntu-latest, macos-latest]}}, runs-on: "${{ matrix.os }}", steps: [{run: "true"}]}
  called: {uses: ./.github/workflows/inner.yml}
  called-gone: {uses: ./.github/workflows/no-such.yml}
  called-far: {uses: acme/other/.github/workflows/x.yml@v1}
  twice: {uses: ./.github/workflows/outer.yml}
EOF
cat > .github/workflows/inner.yml <<'EOF'
on:
  workflow_call:
jobs:
  ok: {runs-on: ubuntu-latest, steps: [{run: "true"}]}
  only-push: {if: "github.event_name == 'push'", runs-on: ubuntu-latest, steps: [{run: "true"}]}
EOF
cat > .github/workflows/outer.yml <<'EOF'
on:
  workflow_call:
jobs:
  mid: {uses: ./.github/workflows/inner.yml}
EOF
printf 'on:\n  push:\njobs:\n  p: {runs-on: ubuntu-latest, steps: [{run: "true"}]}\n' > .github/workflows/push.yml
cat > .github/workflows/target.yml <<'EOF'
on:
  pull_request_target:
jobs:
  plain: {runs-on: ubuntu-latest, steps: [{run: "true"}]}
  only-pr: {if: "github.event_name == 'pull_request'", runs-on: ubuntu-latest, steps: [{run: "true"}]}
EOF
printf 'on:\n  pull_request:\n    types: [labeled]\njobs:\n  l: {runs-on: ubuntu-latest, steps: [{run: "true"}]}\n' > .github/workflows/labeled.yml
# on <file> <its on: block>: a workflow with one job, j.
on() { printf 'on:\n%b\njobs:\n  j: {runs-on: ubuntu-latest, steps: [{run: "true"}]}\n' "$2" > ".github/workflows/$1.yml"; }
on far '  pull_request:\n    paths: ["far/**"]'
on typed '  pull_request:\n    types: [opened, synchronize]'
on opened-only '  pull_request:\n    types: [opened]'
on far-labeled '  pull_request:\n    types: [labeled]\n    paths: ["far/**"]'
on far-hand '  workflow_dispatch:\n  pull_request:\n    paths-ignore: ["*.txt"]'
on far-push '  push:\n  pull_request:\n    paths: ["far/**"]'
on other-branch '  pull_request:\n    branches: [release]'
on hand '  workflow_dispatch:'
on both '  pull_request:\n    paths: ["far/**"]\n  pull_request_target:'
on both-near '  pull_request:\n  pull_request_target:'
on both-far '  pull_request:\n    paths: ["far/**"]\n  pull_request_target:\n    paths: ["far/**"]'
cat > .github/workflows/named.yml <<'EOF'
on:
  pull_request:
jobs:
  all-expr: {name: "${{ matrix.n }}", strategy: {matrix: {n: [a, b]}}, runs-on: ubuntu-latest, steps: [{run: "true"}]}
  part-expr: {name: "part ${{ matrix.n }}", strategy: {matrix: {n: [a, b]}}, runs-on: ubuntu-latest, steps: [{run: "true"}]}
EOF
LONG=$(printf '%090d' 0 | tr 0 x)
cat > .github/workflows/shared.yml <<EOF
on:
  pull_request:
jobs:
  test: {name: Test, strategy: {matrix: {os: [ubuntu-latest]}}, runs-on: ubuntu-latest, steps: [{run: "true"}]}
  mac: {name: "Test (macOS, \${{ matrix.n }})", strategy: {matrix: {n: [1, 2]}}, runs-on: ubuntu-latest, steps: [{run: "true"}]}
  plain: {runs-on: ubuntu-latest, steps: [{run: "true"}]}
  two: {strategy: {fail-fast: false, matrix: {os: [x, y], n: [1, 2]}}, runs-on: ubuntu-latest, steps: [{run: "true"}]}
  expr: {strategy: {matrix: {os: "\${{ fromJSON('[1]') }}"}}, runs-on: ubuntu-latest, steps: [{run: "true"}]}
  whole: {strategy: {matrix: "\${{ fromJSON('{}') }}"}, runs-on: ubuntu-latest, steps: [{run: "true"}]}
  value: {strategy: {matrix: {os: [a, "\${{ vars.OS }}"]}}, runs-on: ubuntu-latest, steps: [{run: "true"}]}
  incl: {strategy: {matrix: {os: [a], include: [{os: b}]}}, runs-on: ubuntu-latest, steps: [{run: "true"}]}
  excl: {strategy: {matrix: {os: [a, b], exclude: [{os: b}]}}, runs-on: ubuntu-latest, steps: [{run: "true"}]}
  bool: {strategy: {matrix: {os: [true, a]}}, runs-on: ubuntu-latest, steps: [{run: "true"}]}
  part: {strategy: {matrix: {os: [1.5]}}, runs-on: ubuntu-latest, steps: [{run: "true"}]}
  empty: {strategy: {matrix: {os: ["", a]}}, runs-on: ubuntu-latest, steps: [{run: "true"}]}
  twice: {strategy: {matrix: {os: [a, a]}}, runs-on: ubuntu-latest, steps: [{run: "true"}]}
  axes: {strategy: {matrix: {a: [1], b: [1], c: [1], d: [1]}}, runs-on: ubuntu-latest, steps: [{run: "true"}]}
  long: {strategy: {matrix: {os: [$LONG]}}, runs-on: ubuntu-latest, steps: [{run: "true"}]}
  same-a: {name: Same, runs-on: ubuntu-latest, steps: [{run: "true"}]}
  same-b: {name: Same, runs-on: ubuntu-latest, steps: [{run: "true"}]}
  call: {uses: ./.github/workflows/inner.yml}
  call-mac: {name: "Test (mac)", uses: ./.github/workflows/inner.yml}
  num: {strategy: {matrix: {os: [1.0, 2]}}, runs-on: ubuntu-latest, steps: [{run: "true"}]}
  many: {strategy: {matrix: {a: [$(seq -s, 1 17)], b: [$(seq -s, 1 16)]}}, runs-on: ubuntu-latest, steps: [{run: "true"}]}
  axes-name: {name: "on \${{matrix.os}}, \${{ matrix.n }}", strategy: {matrix: {os: [x, y], n: [1]}}, runs-on: ubuntu-latest, steps: [{run: "true"}]}
  axis-gone: {name: "gone \${{ matrix.v }}", strategy: {matrix: {n: [1]}}, runs-on: ubuntu-latest, steps: [{run: "true"}]}
  other-expr: {name: "ref \${{ matrix.n }} \${{ github.ref }}", strategy: {matrix: {n: [1]}}, runs-on: ubuntu-latest, steps: [{run: "true"}]}
  listed: {strategy: {matrix: {include: [{os: a, n: 1}, {os: b, n: 1}, {os: c}]}}, runs-on: ubuntu-latest, steps: [{run: "true"}]}
  merged: {strategy: {matrix: {include: [{os: a}, {n: 1}]}}, runs-on: ubuntu-latest, steps: [{run: "true"}]}
  repeated: {strategy: {matrix: {include: [{os: a, n: 1}, {os: a, n: 1}]}}, runs-on: ubuntu-latest, steps: [{run: "true"}]}
  open: {strategy: {matrix: {include: [{os: a}, {os: "\${{ vars.OS }}"}]}}, runs-on: ubuntu-latest, steps: [{run: "true"}]}
  no-matrix: {name: "none \${{ matrix.n }}", runs-on: ubuntu-latest, steps: [{run: "true"}]}
EOF
# One leg of a job whose name starts with another's.
cat > .github/workflows/one-leg.yml <<'EOF'
on:
  pull_request:
jobs:
  test: {name: Test, strategy: {matrix: {os: [linux, "both, 1"]}}, runs-on: ubuntu-latest, steps: [{run: "true"}]}
  mac: {name: "Test (mac, ${{ matrix.n }})", strategy: {matrix: {n: [1, 2]}}, runs-on: ubuntu-latest, steps: [{run: "true"}]}
  unit: {name: "Test (unit, ${{ matrix.n }})", strategy: {matrix: {include: [{n: 1}, {n: 2}]}}, if: "github.event_name == 'push'", runs-on: ubuntu-latest, steps: [{run: "true"}]}
  both: {name: "Test (both, ${{ matrix.n }})", strategy: {matrix: {n: [1, 2]}}, runs-on: ubuntu-latest, steps: [{run: "true"}]}
  dup-a: {name: "Test (dup, ${{ matrix.n }})", strategy: {matrix: {n: [1]}}, runs-on: ubuntu-latest, steps: [{run: "true"}]}
  dup-b: {name: "Test (dup, ${{ matrix.n }})", strategy: {matrix: {n: [1]}}, runs-on: ubuntu-latest, steps: [{run: "true"}]}
  open: {name: Open, strategy: {matrix: {os: "${{ fromJSON('[1]') }}"}}, runs-on: ubuntu-latest, steps: [{run: "true"}]}
  open-mac: {name: "Open (mac, ${{ matrix.n }})", strategy: {matrix: {n: [1]}}, runs-on: ubuntu-latest, steps: [{run: "true"}]}
EOF
# A job named by an expression alone beside a plain one, its values written out
# and not.
cat > .github/workflows/beside-list.yml <<'EOF'
on:
  pull_request:
jobs:
  lint: {runs-on: ubuntu-latest, steps: [{run: "true"}]}
  each: {name: "${{ matrix.n }}", strategy: {matrix: {n: [x86, arm]}}, runs-on: ubuntu-latest, steps: [{run: "true"}]}
EOF
cat > .github/workflows/beside-expr.yml <<'EOF'
on:
  pull_request:
jobs:
  lint: {runs-on: ubuntu-latest, steps: [{run: "true"}]}
  each: {name: "${{ matrix.n }}", strategy: {matrix: {n: "${{ fromJSON('[1]') }}"}}, runs-on: ubuntu-latest, steps: [{run: "true"}]}
EOF
git add -A && git commit -q -m init
"$CIAJ" model "$REPO" HEAD .claude/map.json "$WORKDIR/jobs.m" >/dev/null 2>"$WORKDIR/err" \
    || { echo "the jobs' workflows could not be read: $(cat "$WORKDIR/err")" >&2; exit 2; }

# job <file> <job> <starts> <a word of why, or -> [<checks> [<many>]]
job() {
    local got
    got=$("$CIAJ" twins "$WORKDIR/jobs.m" "$(jq -cn --arg w ".github/workflows/$1.yml" --arg j "$2" '[{key: "k", workflow: $w, job: $j}]')" \
        '["a.txt"]' main | jq -c '.[0]')
    eq "$1/$2: starts" "$3" "$(jq -r '.starts' <<<"$got")"
    if [ "$4" = - ]; then
        eq "$1/$2: nothing stops it" null "$(jq -r '.why' <<<"$got")"
    else
        case "$(jq -r '.why' <<<"$got")" in
            *"$4"*) pass "$1/$2: the reason says why" ;;
            *) fail "$1/$2: [$4] not in [$(jq -r '.why' <<<"$got")]" ;;
        esac
    fi
    [ $# -lt 5 ] || eq "$1/$2: the check names it is looked for by" "$5" "$(jq -r '.checks' <<<"$got")"
    [ $# -lt 6 ] || eq "$1/$2: whether they may be more than one" "$6" "$(jq -r '.many' <<<"$got")"
}

echo "--- a named job's if, needs, trigger and called workflow"
job ci plain true - '^(plain)$' false
job ci only-pr true -
job ci only-push false "its job \`only-push\` has an \`if\`"
job ci only-ready false "its job \`only-ready\` has an \`if\`"
job ci after-plain true -
job ci after-push false "a job that \`after-push\` needs"
job ci after-both false "a job that \`after-both\` needs"
job ci "called / ok" true - '^(called / (ok))$' false
job ci "called / only-push" false "its job \`only-push\` has an \`if\`"
job ci called false "its job \`only-push\` has an \`if\`" '^(called / .*)$' true
job ci "called-gone / ok" false "calls can not be read"
job ci "called-far / x" false "calls can not be read"
job ci "twice / mid / ok" true -
job ci "twice / mid / only-push" false "its job \`only-push\` has an \`if\`"
job push p false "no pull request starts its workflow"
job target plain false "only \`pull_request_target\` starts its workflow"
job target only-pr false "only \`pull_request_target\` starts its workflow"
job both j false "\`paths\` filter matches no changed file"
job both-near j true -
job labeled l false "\`types\` filter"
job typed j true -
job opened-only j false "\`types\` filter"

echo "--- a job found by its command, in a workflow pull_request_target starts"
# Every job with steps here runs `true`, so the lookup lists each of those that
# is known to run in a workflow pull_request itself starts.
FOUND=$("$CIAJ" jobs "$WORKDIR/jobs.m" '[{"key": "k", "argvs": [["true"]]}]' '["a.txt"]' main \
    | jq -c '[.[0].jobs[].workflow | ltrimstr(".github/workflows/")] | unique')
eq "only pull_request_target starts it: not found" false "$(jq 'any(.[]; . == "target.yml")' <<<"$FOUND")"
eq "pull_request starts it too: found" true "$(jq 'any(.[]; . == "both-near.yml")' <<<"$FOUND")"
eq "pull_request starts it too, on other files: not found" false "$(jq 'any(.[]; . == "both.yml")' <<<"$FOUND")"

echo "--- a job no event can start, told from one that only might not start"
# never <file> <job> <never> [<changed json>]
never() {
    eq "$1/$2: never starts" "$3" "$("$CIAJ" twins "$WORKDIR/jobs.m" \
        "$(jq -cn --arg w ".github/workflows/$1.yml" --arg j "$2" '[{key: "k", workflow: $w, job: $j}]')" \
        "${4:-[\"a.txt\"]}" main | jq -r '.[0].never')"
}
never ci plain false
never ci only-ready false
never labeled l false
never push p false
never far j true
never far j false '["a.txt", "far/x"]'
never far j false "$(big 3001)"
never far-labeled j true
never far-hand j true
never far-push j false
never other-branch j true
never hand j true
never both j false
never both-far j true

echo "--- a job whose checks can't be told from the others of its workflow"
job named all-expr false "is named by an expression alone"
job named part-expr true -

echo "--- the legs of a matrix a name covers"
job ci legs true - '^(legs( \(.*\))?)$' true
job ci "legs (macos-latest)" true - '^(legs \(macos-latest\))$' false

echo "--- a job's own names, its number of checks and the other jobs' names"
# own <job> <names json> <legs> [<name> <whether another job can report it>]...
# The job is one of shared.yml, or of the workflow OWN_WF names.
OWN_WF=shared
own() {
    local got j=$1
    got=$("$CIAJ" twins "$WORKDIR/jobs.m" "$(jq -cn --arg j "$j" --arg w "$OWN_WF" '[{key: "k", workflow: ".github/workflows/\($w).yml", job: $j}]')" \
        '["a.txt"]' main | jq -c '.[0]')
    eq "$OWN_WF/$j: its own names" "$2" "$(jq -c '.names' <<<"$got")"
    eq "$OWN_WF/$j: how many checks it reports" "$3" "$(jq -c '.legs' <<<"$got")"
    shift 3
    while [ $# -ge 2 ]; do
        eq "$OWN_WF/$j: whether another job can report [$1]" "$2" "$(jq --arg n "$1" '.others as $o | $n | test($o)' <<<"$got")"
        shift 2
    done
}
own test '["Test","Test (ubuntu-latest)"]' 1 "Test (ubuntu-latest)" false "Test (macOS, 1)" true \
    'Test (macOS, ${{ matrix.n }})' true "plain" true "Test (macOS, 3)" false \
    "Test (mac)" true "Test (mac) / ok" true "expr (1)" true "expr 1" false
own "Test (ubuntu-latest)" '["Test (ubuntu-latest)"]' 1 "Test (ubuntu-latest)" false
own plain '["plain"]' 1 plain false "two (x, 1)" true
own two '["two","two (x, 1)","two (1, x)","two (x, 2)","two (2, x)","two (y, 1)","two (1, y)","two (y, 2)","two (2, y)"]' 4 "two (x, 1)" false
for j in expr whole value incl excl bool part empty twice axes long; do own $j null 1 "$j (a)" false; done
for j in merged repeated open; do own $j null 1 "$j (a)" false; done
own listed null 3 "listed (a, 1)" false
for j in many axis-gone other-expr no-matrix; do own $j null 1 "$j (a)" false; done
own mac '["Test (macOS, ${{ matrix.n }})","Test (macOS, 1)","Test (macOS, 2)"]' 2 "Test (macOS, 1)" false \
    'Test (macOS, ${{ matrix.n }})' false "Test" true "Test (ubuntu-latest)" true
own axes-name '["on ${{matrix.os}}, ${{ matrix.n }}","on x, 1","on y, 1"]' 2 "on x, 1" false
own num '["num","num (1)","num (2)"]' 2
own Same '["Same"]' 2 Same false
own same-a '["Same"]' 1 Same true
own call null 1 "call / ok" false
own "call / ok" null 1 "call / ok" false
OWN_WF=one-leg
own unit null 2 "Test (unit, 1)" false
own "Test (linux)" '["Test (linux)"]' 1 "Test (linux)" false
own "Test (mac, 1)" null 1 "Test (mac, 1)" false "Test (linux)" true
own "Test (unit, 1)" null 1 "Test (unit, 1)" false
own "Test (both, 1)" '["Test (both, 1)"]' 1 "Test (both, 1)" true
own "Test (dup, 1)" '["Test (dup, 1)"]' 1 "Test (dup, 1)" true
own "Open (mac, 1)" '["Open (mac, 1)"]' 1 "Open (mac, 1)" true
job one-leg "Test (mac, 1)" true - '^(Test \(mac, 1\))$' false
job one-leg "Test (unit, 1)" false "has an \`if\`"
OWN_WF=beside-list
own lint '["lint"]' 1 lint false x86 true '${{ matrix.n }}' true
OWN_WF=beside-expr
own lint '["lint"]' 1 lint true
eq "a workflow of one job: no other names" null "$("$CIAJ" twins "$WORKDIR/jobs.m" \
    '[{"key": "k", "workflow": ".github/workflows/typed.yml", "job": "j"}]' '["a.txt"]' main | jq -c '.[0].others')"

# --- the no-map route reads the same patterns ---------------------------------------------

echo "--- no verification map: a root file under **/"
cat > "$WORKDIR/bin/koto" <<'EOF'
#!/bin/sh
case "$1 ${2-}" in
    "context add")
        mkdir -p "$KOTO_STUB_STORE/$3"
        if [ "${5-}" = --from-file ]; then cp "$6" "$KOTO_STUB_STORE/$3/$4"; else cat > "$KOTO_STUB_STORE/$3/$4"; fi ;;
    "context exists") [ -f "$KOTO_STUB_STORE/$3/$4" ] ;;
    "context get") [ -f "$KOTO_STUB_STORE/$3/$4" ] || exit 1; cat "$KOTO_STUB_STORE/$3/$4" ;;
    *) exit 9 ;;
esac
EOF
chmod +x "$WORKDIR/bin/koto"
export KOTO_STUB_STORE="$WORKDIR/kotostore"
mkdir -p "$KOTO_STUB_STORE" "$WORKDIR/nomap/.github/workflows"
cd "$WORKDIR/nomap" || exit 2
git init -q -b main .
git init -q --bare "$WORKDIR/nomap.git" || exit 2
printf 'on:\n  pull_request:\n    paths: ["**/*.txt"]\njobs:\n  j:\n    runs-on: ubuntu-latest\n    steps:\n      - run: "true"\n' > .github/workflows/txt.yml
printf 'test:\n\ttrue\n' > Makefile
git add -A && git commit -q -m init
git remote add origin "$WORKDIR/nomap.git"
git push -q origin main && git fetch -q origin || exit 2
for f in notes.txt notes.md; do
    git checkout -q -B "work-$f" origin/main
    echo x > "$f"
    git add -A && git commit -q -m "add $f"
    PATH="$WORKDIR/bin:$PATH" "$RV" --plan --session "nomap-$f" >/dev/null 2>"$WORKDIR/err"
done
eq "no map: a root .txt file reaches the workflow" hosted-ci \
    "$(jq -r .resolution "$KOTO_STUB_STORE/nomap-notes.txt/verification_plan")"
eq "no map: a root .md file doesn't" local \
    "$(jq -r .resolution "$KOTO_STUB_STORE/nomap-notes.md/verification_plan")"
# 2,500 paths of about 70 characters: past the 128 KiB Linux allows one
# argument, and short of the 3,000 files GitHub compares with a path filter.
git checkout -q -B work-long origin/main
mkdir -p a-directory-with-a-name-that-is-long-enough-to-matter
(cd a-directory-with-a-name-that-is-long-enough-to-matter && awk 'BEGIN { for (i = 1; i <= 2500; i++) { f = sprintf("a-file-%05d.txt", i); print i > f; close(f) } }')
git add -A && git commit -q -m "a long change" || exit 2
PATH="$WORKDIR/bin:$PATH" "$RV" --plan --session nomap-long >/dev/null 2>"$WORKDIR/err"
eq "no map: 2,500 long .txt paths reach the workflow" "hosted-ci .github/workflows/txt.yml" \
    "$(jq -r '"\(.resolution) \(.workflow)"' "$KOTO_STUB_STORE/nomap-long/verification_plan")"

echo
echo "workflow-start_test: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
