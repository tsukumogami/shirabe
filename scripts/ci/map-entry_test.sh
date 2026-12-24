#!/usr/bin/env bash
# map-entry_test.sh -- the verification map's entry for workflows and CI
# scripts: a change limited to its files selects the five checks that test
# them and no `cargo test`, and one file outside it brings the whole default
# list back.
#
# It selects with verification_map_select, the function /work-on's gate
# selects with, on the committed map. Each rule is a function of a map, so
# the last cases run the same rules on altered copies and require them to
# fail.
#
# Usage: bash scripts/ci/map-entry_test.sh
# Exit codes: 0 all pass, 1 any failed, 2 the harness could not run.
set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO=$(cd "$HERE/../.." && pwd)
MAP="$REPO/.claude/shirabe-extensions/verification-map.json"
LIST=scripts/ci/static-checks.list

for tool in git jq; do
    command -v "$tool" >/dev/null 2>&1 || { echo "map-entry_test: $tool is required" >&2; exit 2; }
done
# shellcheck source=skills/work-on/scripts/verification-lib.sh
. "$REPO/skills/work-on/scripts/verification-lib.sh" || exit 2

T=$(mktemp -d "${TMPDIR:-/tmp}/map-entry-test.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT

PASSED=0
FAILED=0
pass() { PASSED=$((PASSED + 1)); printf 'PASS: %s\n' "$1"; }
fail() { FAILED=$((FAILED + 1)); printf 'FAIL: %s\n      %s\n' "$1" "${2-}"; }

FIVE="check-ci-coverage check-ci-layout check-macos-floor-legs check-suite-slices release-required-checks"

git -C "$REPO" ls-files >"$T/tracked" && [ -s "$T/tracked" ] \
    || { echo "map-entry_test: no tracked files in $REPO" >&2; exit 2; }
TRACKED=$(jq -Rnc '[inputs]' <"$T/tracked") || exit 2

# selected <map file> <path>...: the ids the change selects, sorted, on one line.
selected() {
    local map=$1 changed
    shift
    changed=$(printf '%s\n' "$@" | jq -Rnc '[inputs]') || return 1
    verification_map_select "$(cat "$map")" "$changed" \
        | jq -r 'if .error then "error: \(.error)" else [.invocations[].id] | sort | join(" ") end'
}

# entry_globs <map file>: the paths of the entry that names check-ci-layout.
entry_globs() {
    jq -r '.entries[] | select(.commands | index("check-ci-layout")) | .paths[]' "$1"
}

# matches <glob>: the tracked files the gate matches the glob with, found by
# asking the selector about a map that holds that glob alone. An answer
# without a list of unmatched files is an error, not a match.
matches() {
    local one
    one=$(jq -nc --arg g "$1" '{schema: "shirabe-verification-map/v1",
        commands: {x: {run: ["true"]}, y: {run: ["true"]}},
        entries: [{paths: [$g], commands: ["x"]}], default: ["y"]}')
    verification_map_select "$one" "$TRACKED" >"$T/one.json"
    jq -r --slurpfile one "$T/one.json" -n '[inputs]
        | if ($one[0].unmatched | type) == "array" then (. - $one[0].unmatched)[]
          else error("the selector gave no unmatched list") end' -R <"$T/tracked"
}

# The rules. Each prints why it does not hold and returns 1.

# Every glob matches a tracked file.
rule_globs_match() {
    local g bad=""
    while IFS= read -r g; do
        [ -n "$(matches "$g")" ] || bad="$bad $g"
    done < <(entry_globs "$1")
    [ -z "$bad" ] || { echo "no tracked file matches:$bad"; return 1; }
}

# The files the entry covers select exactly the five, one per glob on its own
# and all of them together.
rule_five() {
    local g f got files=()
    while IFS= read -r g; do
        f=$(matches "$g" | sed -n 1p)
        [ -n "$f" ] || continue
        files+=("$f")
        got=$(selected "$1" "$f")
        [ "$got" = "$FIVE" ] || { echo "$f selects: $got"; return 1; }
    done < <(entry_globs "$1")
    [ "${#files[@]}" -gt 0 ] || { echo "the entry covers no file"; return 1; }
    got=$(selected "$1" "${files[@]}")
    [ "$got" = "$FIVE" ] || { echo "all of them together select: $got"; return 1; }
}

# One file outside every entry adds the whole default list of the committed
# map to the five.
WANT_MIXED=$(jq -r --arg five "$FIVE" '[.default[], ($five | split(" "))[]] | unique | join(" ")' "$MAP")
rule_outside() {
    local f got
    for f in README.md crates/shirabe/src/main.rs .claude/shirabe-extensions/verification-map.json; do
        grep -Fqx -- "$f" "$T/tracked" || { echo "$f is not a tracked file"; return 1; }
        got=$(selected "$1" .github/workflows/ci-static.yml "$f")
        [ "$got" = "$WANT_MIXED" ] || { echo "with $f the change selects: $got"; return 1; }
    done
}

# Files left out on purpose get the default list: skills or the release check
# rely on them, the default checks run through them, or none of the five tests
# them.
WANT_DEFAULT=$(jq -r '.default | sort | join(" ")' "$MAP")
rule_left_out() {
    local f got
    for f in scripts/check-ci-coverage.sh scripts/ci-coverage-lib.sh \
        scripts/macos-floor-verdict.sh scripts/release-floor-check.sh scripts/signoff-read.sh \
        scripts/pr-workflow-content.sh scripts/ci/build-and-test.list scripts/run-suites.sh \
        scripts/lib/suite-run.sh scripts/lib/suite-slice.sh scripts/lib/suite-skip.sh \
        scripts/ci/declared-skips.tsv scripts/ci/skill-paths.tsv scripts/check-bash-floor.sh \
        scripts/ci/macos-exemptions.tsv .github/actions/setup-suites/retry-download.sh \
        .claude/shirabe-extensions/release.md; do
        grep -Fqx -- "$f" "$T/tracked" || { echo "$f is not a tracked file"; return 1; }
        got=$(selected "$1" "$f")
        [ "$got" = "$WANT_DEFAULT" ] || { echo "$f selects: $got"; return 1; }
    done
}

# Each of the five runs its own row of the suite list, and the row is there.
rule_rows() {
    local id
    for id in $FIVE; do
        jq -e --arg id "$id" --arg l "$LIST" \
            '.commands[$id].run == ["scripts/run-suites.sh", "--list", $l, "--only", $id]' "$1" >/dev/null \
            || { echo "$id does not run its row of $LIST"; return 1; }
        grep -q "^$id |" "$REPO/$LIST" || { echo "$LIST has no row $id"; return 1; }
    done
}

# Each script the entry names has its suite run by a row of the five, so a
# script added without one, or a row that drops a suite, is caught. The two
# release suites are named here because the entry names no script of theirs:
# it relies on them to read the workflows.
FIVE_ROWS=$(for id in $FIVE; do grep "^$id |" "$REPO/$LIST"; done)
rule_tested() {
    local f suite n=0
    while IFS= read -r f; do
        case "$f" in
            scripts/macos-floor-report.sh) suite=scripts/macos-floor-verdict_test.sh ;; # runs both scripts
            *_test.sh) suite=$f ;;
            *.sh) suite=${f%.sh}_test.sh ;;
            *) continue ;;
        esac
        n=$((n + 1))
        case "$FIVE_ROWS " in
            *"bash $suite "* | *"bash $suite"$'\n'*) ;;
            *) echo "none of the five runs $suite, for $f"; return 1 ;;
        esac
    done < <(entry_globs "$1")
    [ "$n" -gt 0 ] || { echo "the entry names no script"; return 1; }
    for suite in required-checks_test.sh required-checks-run_test.sh; do
        case "$FIVE_ROWS " in
            *"bash skills/release/scripts/$suite "* | *"bash skills/release/scripts/$suite"$'\n'*) ;;
            *) echo "none of the five runs $suite"; return 1 ;;
        esac
    done
}

holds() { # holds <label> <rule>
    local why
    if why=$("$2" "$MAP"); then pass "$1"; else fail "$1" "$why"; fi
}
holds "every path of the entry matches a tracked file" rule_globs_match
holds "a change limited to the entry selects exactly the five checks" rule_five
holds "one file outside the entry adds the whole default list" rule_outside
holds "the files left out on purpose get the default list" rule_left_out
holds "each of the five runs its row of $LIST" rule_rows
holds "each script in the entry has its suite run by one of the five" rule_tested

# The same rules on altered maps have to fail.
jq . "$MAP" >"$T/committed.json" || exit 2
breaks() { # breaks <label> <rule> <jq edit>
    local why
    if ! jq "$3" "$MAP" >"$T/altered.json" || cmp -s "$T/committed.json" "$T/altered.json"; then
        fail "$1" "the edit did not change the map"
        return
    fi
    if why=$("$2" "$T/altered.json"); then fail "$1" "the rule still holds"; else pass "$1 ($why)"; fi
}
ENTRY='(.entries[] | select(.commands | index("check-ci-layout")))'
breaks "a path that matches nothing is caught" rule_globs_match "$ENTRY.paths += [\"scripts/gone.sh\"]"
breaks "cargo-test in the entry is caught" rule_five "$ENTRY.commands += [\"cargo-test\"]"
breaks "a check missing from the entry is caught" rule_five "$ENTRY.commands -= [\"check-suite-slices\"]"
breaks "an entry that swallows an outside file is caught" rule_outside "$ENTRY.paths += [\"*.md\"]"
breaks "a default list that lost a check is caught" rule_outside '.default -= ["cargo-test"]'
breaks "an entry widened to scripts/** is caught" rule_left_out "$ENTRY.paths += [\"scripts/**\"]"
breaks "a script whose suite none of the five runs is caught" rule_tested "$ENTRY.paths += [\"scripts/signoff-check.sh\"]"
ROWS=$FIVE_ROWS
FIVE_ROWS=${ROWS/bash skills\/release\/scripts\/required-checks-run_test.sh/true}
if [ "$FIVE_ROWS" != "$ROWS" ] && why=$(rule_tested "$MAP"); then
    fail "a row that drops a suite is caught" "the rule still holds"
elif [ "$FIVE_ROWS" = "$ROWS" ]; then
    fail "a row that drops a suite is caught" "the edit did not change the rows"
else
    pass "a row that drops a suite is caught ($why)"
fi
FIVE_ROWS=$ROWS
breaks "a check pointed at another row is caught" rule_rows '.commands["check-ci-layout"].run[4] = "signoff"'

echo
echo "$PASSED passed, $FAILED failed"
[ "$FAILED" -eq 0 ]
