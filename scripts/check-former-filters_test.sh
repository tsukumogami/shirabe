#!/usr/bin/env bash
# check-former-filters_test.sh -- test harness for
# scripts/check-former-filters.sh and the record it holds,
# scripts/ci/former-filters.tsv.
#
# Usage: bash scripts/check-former-filters_test.sh
#
# The first cases derive rows from small workflow directories and compare
# them with what a reader of the workflows would write down. The rest run the
# check on the committed record, and on copies of it with one field changed,
# against the workflow files of the commit the record's header names. That
# commit has to be in the clone: a shallow checkout fetches it first
# (`git fetch --depth=1 origin <commit>`), and a clone without it fails here
# rather than passing unchecked. Requires mikefarah yq v4, python3 and git.
#
# Exit codes:
#   0 -- all cases pass
#   1 -- one or more cases failed

set -uo pipefail
. "$(dirname "$0")/../scripts/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
CHECK="$SCRIPT_DIR/check-former-filters.sh"
RECORD="$SCRIPT_DIR/ci/former-filters.tsv"

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

T=$(mktemp -d "${TMPDIR:-/tmp}/check-former-filters-test.XXXXXX") || exit 1
cleanup() { [ -n "${T:-}" ] && rm -rf "$T"; return 0; }
ktg_on_exit cleanup

RC=0
OUT=""
check() {
    RC=0
    OUT=$("$CHECK" "$@" 2>&1) || RC=$?
}
has() { grep -qF -- "$1" <<<"$OUT"; }
TAB=$(printf '\t')
row() { printf '%s\n' "$1$TAB$2$TAB$3$TAB$4$TAB$5$TAB$6"; }

# --- Deriving rows from workflow files --------------------------------------

W="$T/workflows"
mkdir -p "$W"
cat >"$W/plain.yml" <<'YAML'
name: Plain
on:
  pull_request:
jobs:
  lint:
    runs-on: ubuntu-latest
    steps:
      - run: "true"
YAML
cat >"$W/filtered.yml" <<'YAML'
name: Filtered
on:
  pull_request:
    types: [opened, synchronize, reopened, ready_for_review]
    paths:
      - 'skills/plan/**'
      - 'scripts/plan-mode.sh'
  push:
    branches: [main]
    paths:
      - 'skills/plan/**'
      - 'scripts/plan-mode.sh'
  schedule:
    - cron: '0 6 * * *'
  workflow_dispatch:
jobs:
  suites:
    strategy:
      matrix:
        os: ${{ fromJSON(github.event_name == 'pull_request' && github.event.pull_request.draft && '["ubuntu-latest"]' || '["ubuntu-latest", "macos-latest"]') }}
    runs-on: ${{ matrix.os }}
    steps:
      - run: "true"
  off-pr-macos:
    strategy:
      matrix:
        os: ${{ fromJSON(github.event_name == 'pull_request' && '["ubuntu-latest"]' || '["ubuntu-latest", "macos-latest"]') }}
    runs-on: ${{ matrix.os }}
    steps:
      - run: "true"
  ready:
    if: github.event.pull_request.draft == false
    runs-on: ubuntu-latest
    steps:
      - run: "true"
  pr-only:
    if: ${{ github.event_name == 'pull_request' }}
    runs-on: ubuntu-latest
    steps:
      - run: "true"
  floor:
    runs-on: ubuntu-latest
    steps:
      - run: tsuku install -y "tsukumogami/koto@$KOTO_FLOOR_RELEASE"
YAML
cat >"$W/push-differs.yaml" <<'YAML'
name: Push differs
on:
  push:
    branches: [main]
  pull_request:
    paths: ['docs/**']
jobs:
  docs:
    runs-on: ubuntu-latest
    env:
      KOTO_RELEASES: "0.40.0 0.41.0"
    steps:
      - run: "true"
YAML
cat >"$W/dispatch.yml" <<'YAML'
name: Not a pull-request workflow
on:
  workflow_dispatch:
  push:
jobs:
  release:
    runs-on: ubuntu-latest
    steps:
      - run: "true"
YAML

PLAN_PATHS='skills/plan/**,scripts/plan-mode.sh'
ALL='pr,push,schedule,dispatch'
{
    row filtered.yml suites "$ALL" "$PLAN_PATHS" = macos-ready-only
    row filtered.yml off-pr-macos "$ALL" "$PLAN_PATHS" = macos-off-pr
    row filtered.yml ready "$ALL" "$PLAN_PATHS" = draft-skip
    row filtered.yml pr-only pr "$PLAN_PATHS" - -
    row filtered.yml floor "$ALL" "$PLAN_PATHS" = koto-pin=floor
    row plain.yml lint pr '*' - -
    row push-differs.yaml docs pr,push 'docs/**' '*' koto-pin=releases
} >"$T/want.tsv"

check --derive --workflows "$W"
printf '%s\n' "$OUT" | grep -v '^#' >"$T/got.tsv"
if [ "$RC" -eq 0 ] && diff "$T/want.tsv" "$T/got.tsv" >"$T/diff" && has "# workflow${TAB}job${TAB}events${TAB}paths${TAB}push_paths${TAB}conditions"; then
    pass "rows are derived for every job of every pull-request workflow: events, both path filters and the conditions"
else
    fail "derived rows (rc=$RC): $(cat "$T/diff" 2>/dev/null) $OUT"
fi

# The derived record checks clean against the directory it came from, and
# the two counts it prints are the rows and the jobs.
printf '%s\n' "$OUT" >"$T/fixture.tsv"
check --record "$T/fixture.tsv" --workflows "$W"
if [ "$RC" -eq 0 ] && has "7 rows in the record, 7 pull-request jobs in 3 workflows"; then
    pass "a record derived from a directory checks clean against it, printing both counts"
else
    fail "fixture record against its directory (rc=$RC): $OUT"
fi

# change <from file> <to file> <workflow> <job> <field number> <new value>
change() {
    awk -F'\t' -v OFS='\t' -v w="$3" -v j="$4" -v f="$5" -v v="$6" \
        '$1 == w && $2 == j { $f = v } { print }' "$1" >"$2"
}

change "$T/fixture.tsv" "$T/narrowed.tsv" filtered.yml suites 4 'skills/plan/**'
check --record "$T/narrowed.tsv" --workflows "$W"
if [ "$RC" -eq 1 ] && has "filtered.yml suites: paths: recorded skills/plan/**, derived $PLAN_PATHS" \
    && [ "$(printf '%s\n' "$OUT" | grep -c ': paths: ')" -eq 1 ]; then
    pass "a row whose path filter is narrowed fails, naming the row and the field, with the row count unchanged"
else
    fail "narrowed path filter (rc=$RC): $OUT"
fi

change "$T/fixture.tsv" "$T/star.tsv" push-differs.yaml docs 4 '*'
check --record "$T/star.tsv" --workflows "$W"
if [ "$RC" -eq 1 ] && has "push-differs.yaml docs: paths: recorded *, derived docs/**"; then
    pass "a row whose path filter is replaced by * fails, naming the row"
else
    fail "path filter replaced by * (rc=$RC): $OUT"
fi

change "$T/fixture.tsv" "$T/event.tsv" filtered.yml floor 3 'pr,push,dispatch'
check --record "$T/event.tsv" --workflows "$W"
if [ "$RC" -eq 1 ] && has "filtered.yml floor: events: recorded pr,push,dispatch, derived $ALL"; then
    pass "a row missing an event fails, naming the row"
else
    fail "missing event (rc=$RC): $OUT"
fi

change "$T/fixture.tsv" "$T/push.tsv" push-differs.yaml docs 5 '='
check --record "$T/push.tsv" --workflows "$W"
PUSH_RC=$RC
PUSH_OUT=$OUT
change "$T/fixture.tsv" "$T/condition.tsv" filtered.yml suites 6 '-'
check --record "$T/condition.tsv" --workflows "$W"
if [ "$PUSH_RC" -eq 1 ] && grep -qF "push-differs.yaml docs: push_paths: recorded =, derived *" <<<"$PUSH_OUT" \
    && [ "$RC" -eq 1 ] && has "filtered.yml suites: conditions: recorded -, derived macos-ready-only"; then
    pass "a differing push filter and a dropped condition each fail, naming the row"
else
    fail "push filter (rc=$PUSH_RC: $PUSH_OUT) or condition (rc=$RC): $OUT"
fi

grep -v "^plain.yml$TAB" "$T/fixture.tsv" >"$T/short.tsv"
check --record "$T/short.tsv" --workflows "$W"
SHORT_RC=$RC
SHORT_OUT=$OUT
{ cat "$T/fixture.tsv"; row gone.yml lint pr '*' - -; } >"$T/long.tsv"
check --record "$T/long.tsv" --workflows "$W"
if [ "$SHORT_RC" -eq 1 ] && grep -qF "plain.yml lint: the record has no row for this pull-request job" <<<"$SHORT_OUT" \
    && grep -qF "6 rows in the record, 7 pull-request jobs" <<<"$SHORT_OUT" \
    && [ "$RC" -eq 1 ] && has "gone.yml lint: the record has this row and the workflows have no such pull-request job"; then
    pass "a job with no row, and a row with no job, each fail"
else
    fail "missing row (rc=$SHORT_RC: $SHORT_OUT) or unknown row (rc=$RC): $OUT"
fi

{ cat "$T/fixture.tsv"; printf 'plain.yml\tlint\tpr\n'; } >"$T/malformed.tsv"
check --record "$T/malformed.tsv" --workflows "$W"
if [ "$RC" -eq 2 ] && has "not 6 tab-separated fields"; then
    pass "a row with missing fields exits 2"
else
    fail "malformed row (rc=$RC): $OUT"
fi

mkdir -p "$T/ignore"
printf 'name: Ignore\non:\n  pull_request:\n    paths-ignore: ["docs/**"]\njobs:\n  a:\n    runs-on: ubuntu-latest\n    steps:\n      - run: "true"\n' >"$T/ignore/ignore.yml"
check --derive --workflows "$T/ignore"
if [ "$RC" -eq 2 ] && has "paths-ignore"; then
    pass "a filter the record cannot hold (paths-ignore) is refused, not recorded as *"
else
    fail "paths-ignore (rc=$RC): $OUT"
fi

# --- The committed record ----------------------------------------------------

grep -v '^# commit: ' "$RECORD" >"$T/no-header.tsv"
check --record "$T/no-header.tsv"
if [ "$RC" -eq 2 ] && has "has no '# commit: <40 hex>' header line"; then
    pass "a record with no commit header exits 2"
else
    fail "record without a commit header (rc=$RC): $OUT"
fi

sed 's/^# commit: .*/# commit: 0123456789abcdef0123456789abcdef01234567/' "$RECORD" >"$T/unknown.tsv"
check --record "$T/unknown.tsv"
if [ "$RC" -eq 2 ] && has "this clone does not have commit 0123456789abcdef0123456789abcdef01234567"; then
    pass "a record made from a commit the clone lacks exits 2, saying what to fetch"
else
    fail "unknown commit (rc=$RC): $OUT"
fi

COMMIT=$(sed -n 's/^# commit: \([0-9a-f]\{40\}\)$/\1/p' "$RECORD")
check
if [ "$RC" -eq 0 ] && [ -n "$COMMIT" ] && has "pull-request jobs in" && has "at $COMMIT"; then
    ROWS=$(grep -vc '^#' "$RECORD")
    if has "$ROWS rows in the record, $ROWS pull-request jobs in"; then
        pass "the committed record is the one derived from the commit it names, row for row ($ROWS)"
    else
        fail "the committed record's counts: $OUT"
    fi
else
    fail "the committed record (rc=$RC): $OUT"
fi

check --derive --commit "$COMMIT"
if [ "$RC" -eq 0 ] && printf '%s\n' "$OUT" | diff - "$RECORD" >"$T/diff"; then
    pass "deriving from the recorded commit reproduces the committed file byte for byte"
else
    fail "re-derived record differs (rc=$RC): $(head -n 5 "$T/diff" 2>/dev/null)"
fi

# One field of one real row changed, three ways; the commit's workflows are
# the comparison, so these keep working once the workflow files are deleted.
change "$RECORD" "$T/real-narrowed.tsv" check-evals.yml check-evals 4 'skills/plan/**'
check --record "$T/real-narrowed.tsv"
NARROW_RC=$RC
NARROW_OUT=$OUT
change "$RECORD" "$T/real-star.tsv" check-evals.yml check-evals 4 '*'
check --record "$T/real-star.tsv"
STAR_RC=$RC
STAR_OUT=$OUT
change "$RECORD" "$T/real-event.tsv" build-and-test.yml build-and-test 3 'pr'
check --record "$T/real-event.tsv"
if [ "$NARROW_RC" -eq 1 ] && grep -qF "check-evals.yml check-evals: paths: recorded skills/plan/**, derived skills/**" <<<"$NARROW_OUT" \
    && [ "$STAR_RC" -eq 1 ] && grep -qF "check-evals.yml check-evals: paths: recorded *, derived skills/**" <<<"$STAR_OUT" \
    && [ "$RC" -eq 1 ] && has "build-and-test.yml build-and-test: events: recorded pr, derived pr,push"; then
    pass "the committed record with a narrowed filter, a * filter or a missing event fails, naming the row"
else
    fail "changed real rows (narrowed rc=$NARROW_RC: $NARROW_OUT; star rc=$STAR_RC: $STAR_OUT; event rc=$RC: $OUT)"
fi

# The record holds what the layout guard's rules read: the conditions a
# merged job has to keep are there for the jobs known to have them.
if grep -q "^check-koto-entry-floor.yml${TAB}entry-floor${TAB}.*${TAB}koto-pin=floor$" "$RECORD" \
    && grep -q "^check-skill-gate.yml${TAB}skill-gate${TAB}pr,push${TAB}.*${TAB}macos-ready-only$" "$RECORD" \
    && grep -q "^macos-floor-watchdog.yml${TAB}watchdog${TAB}pr,push,schedule,dispatch${TAB}" "$RECORD" \
    && grep -q "^check-coordinate-scripts.yml${TAB}test-coordinate-scripts${TAB}.*${TAB}macos-off-pr$" "$RECORD"; then
    pass "the record carries the koto pin, the macOS conditions and the non-pull-request events of the jobs that have them"
else
    fail "the record lacks a condition or an event a known job has"
fi

printf '\nResults: %d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
