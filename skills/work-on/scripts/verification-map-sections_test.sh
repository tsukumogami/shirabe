#!/usr/bin/env bash
# verification-map-sections_test.sh -- does the work-on supervisor read a
# verification map the same with and without the sections the local runner
# and the coverage drift check added?
#
# `coverage`, `hosted_only`, `tools` and `local_ci` are top-level sections of
# the map that scripts/local-ci.sh and scripts/check-ci-coverage.sh read. The
# supervisor reads none of them, and a supervisor installed before they
# existed has to keep reading a map that carries them: the schema string is
# still shirabe-verification-map/v1. This suite pins that, on the supervisor's
# own code and not on a copy of its rules:
#
#   - verification-lib.sh's loader accepts the map with the four sections,
#     and its selector prints the same selection for it as for the same map
#     without them, over several sets of changed paths;
#   - run-verification.sh --start and check-verification.sh --verdict, run in
#     a repository whose map carries the sections, start the same commands
#     and settle on the same verdict as in one whose map doesn't, for a
#     passing change and for a failing one;
#   - a map whose command declares `hosted` still loads, its selection still
#     carries the declaration on the invocation, and the four sections beside
#     it change nothing;
#   - a malformed new section (each of the four, as a string) is no reason
#     for the supervisor to refuse the map: holding those sections to their
#     rules is the runner's and the drift check's work.
#
# koto: the verdict records a settled result in koto context, so the cases
# run against a stand-in on PATH that keeps the write in a scratch directory.
#
# Usage: verification-map-sections_test.sh
# Exit codes: 0 all pass, 1 any failed, 2 the harness could not run.

set -u
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
unset SHIRABE_VERIFICATION_TEST_PAUSE SHIRABE_VERIFY_FULL SHIRABE_VERIFY_BASE

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
START="$SCRIPT_DIR/run-verification.sh"
VERDICT="$SCRIPT_DIR/check-verification.sh"
LIB="$SCRIPT_DIR/verification-lib.sh"

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

for tool in git jq; do
    command -v "$tool" >/dev/null 2>&1 || { echo "$tool is required to run this suite" >&2; exit 2; }
done
[ -x "$START" ] && [ -x "$VERDICT" ] && [ -r "$LIB" ] \
    || { echo "the scripts under test are missing or not executable" >&2; exit 2; }

WORKDIR=$(mktemp -d "${TMPDIR:-/tmp}/vmsections$$.XXXXXX") || exit 2
WORKDIR=$(cd "$WORKDIR" && pwd -P)
cleanup() { [ -n "${WORKDIR:-}" ] && rm -rf "$WORKDIR"; return 0; }
ktg_on_exit cleanup

export HOME="$WORKDIR/home"
export XDG_STATE_HOME="$WORKDIR/state"
mkdir -p "$HOME" "$WORKDIR/bin"
export GIT_CONFIG_NOSYSTEM=1
# From the scratch directory: nothing below depends on the checkout the suite
# was started in.
cd "$WORKDIR" || exit 2
git config --global user.email t@example.com
git config --global user.name t
git config --global init.defaultBranch main

# The koto stand-in: context add, exists, get and remove against files under
# $KOTO_STUB_STORE; anything else exits 9.
cat > "$WORKDIR/bin/koto" <<'EOF'
#!/bin/sh
case "$1 ${2-}" in
    "context add")
        mkdir -p "$KOTO_STUB_STORE/$3"
        [ "${5-}" = --from-file ] && cp "$6" "$KOTO_STUB_STORE/$3/$4" || cat > "$KOTO_STUB_STORE/$3/$4" ;;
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

# shellcheck source=verification-lib.sh
. "$LIB" || { echo "could not source verification-lib.sh" >&2; exit 2; }

# --- the maps ----------------------------------------------------------------

# The four sections, as the local runner and the drift check read them.
SECTIONS=$(jq -cn '{
  coverage: [
    {id: "fmt", run: ["scripts/ci/fmt.sh"], class: "neutral",
     reason: "Compares source text with the formatter output.", tools: ["fmt-tool"],
     paths: ["src/**"], timeout_secs: 600, env: {"MODE": "check"}},
    {id: "tests", run: ["scripts/ci/tests.sh"], class: "per-platform", sliced_by: "SLICE"},
    {id: "audit", run: ["scripts/ci/audit.sh"], tree_only: false,
     container: ("example/image@sha256:" + ("0123456789abcdef" * 4))}
  ],
  hosted_only: [
    {match: {run: ["scripts/ci/timing.sh"]}, reason: "runner-timing"},
    {match: {uses: "example/repo/.github/workflows/body.yml"}, reason: "pr-state"},
    {match: {workflow: ".github/workflows/validate.yml", job: "validate"}, reason: "required-check"}
  ],
  tools: {"fmt-tool": {version: "1.2.3", probe: ["fmt-tool", "--version"]}},
  local_ci: {min_free_gb: 25, env: {"DECIDER": "off"}, setup: [["scripts/ci/install-tools.sh"]]}
}')

# base_map <record file>: commands that record their argv, one that fails, an
# each row, entries and a default.
base_map() {
    jq -cn --arg f "$1" '{
      schema: "shirabe-verification-map/v1",
      commands: {
        unit: {run: ["bin/rec.sh", $f, "unit"]},
        skill: {run: ["bin/rec.sh", $f, "skill"], each: "skills/*"},
        broken: {run: ["bin/fail.sh"]},
        fallback: {run: ["bin/rec.sh", $f, "fallback"], timeout_secs: 120}
      },
      entries: [
        {paths: ["src/**"], commands: ["unit"]},
        {paths: ["skills/**"], commands: ["skill", "unit"]},
        {paths: ["broken/**"], commands: ["broken"]}
      ],
      default: ["fallback"]
    }'
}
with_sections() { jq -c --argjson s "$SECTIONS" '. + $s' <<<"$1"; }

PLAIN=$(base_map /rec)
FULL=$(with_sections "$PLAIN")

for key in coverage hosted_only tools local_ci; do
    if jq -e --arg k "$key" 'has($k)' <<<"$FULL" >/dev/null && ! jq -e --arg k "$key" 'has($k)' <<<"$PLAIN" >/dev/null; then
        pass "the map under test carries $key and its twin does not"
    else
        fail "the fixture maps are not set up for $key"
    fi
done
[ "$(jq -r .schema <<<"$FULL")" = "shirabe-verification-map/v1" ] \
    && pass "the map with the sections keeps the schema string shirabe-verification-map/v1" \
    || fail "the map with the sections has another schema string"

# --- the supervisor's map parse: load and selection --------------------------

echo "--- load and selection"
printf '%s\n' "$PLAIN" > "$WORKDIR/plain.json"
printf '%s\n' "$FULL" > "$WORKDIR/full.json"
if OUT=$(verification_map_load "$WORKDIR/full.json" 2>&1); then
    pass "the loader accepts a map with the four sections"
else
    fail "the loader refuses a map with the four sections: $OUT"
fi
if WHY=$(verification_map_validate "$FULL"); then
    pass "the validator accepts a map with the four sections"
else
    fail "the validator refuses a map with the four sections: $WHY"
fi

# same_selection <label> <map a> <map b> <changed json>
same_selection() {
    local a b
    a=$(verification_map_select "$2" "$4") || { fail "$1: the selector could not run on the first map"; return 0; }
    b=$(verification_map_select "$3" "$4") || { fail "$1: the selector could not run on the second map"; return 0; }
    if [ -n "$a" ] && [ "$a" = "$b" ] && ! jq -e 'has("error")' <<<"$a" >/dev/null 2>&1; then
        pass "$1: the same selection ($(jq -c '[.. | objects | select(has("check")) | .check]' <<<"$a" 2>/dev/null))"
    else
        fail "$1: the selections differ: [$a] and [$b]"
    fi
}
same_selection "a path under an entry" "$PLAIN" "$FULL" '["src/x/f.txt"]'
same_selection "two skills and an each row" "$PLAIN" "$FULL" '["skills/a/f.txt", "skills/b/f.txt"]'
same_selection "a path no entry matches" "$PLAIN" "$FULL" '["top.txt"]'
same_selection "entries and the default together" "$PLAIN" "$FULL" '["src/x/f.txt", "top.txt", "skills/a/f.txt"]'
same_selection "no changed path" "$PLAIN" "$FULL" '[]'
# A path a unit's `paths` or a tool's name could be mistaken for selects
# nothing new: the supervisor reads `entries`, never `coverage`.
same_selection "a path only a coverage unit names" "$PLAIN" "$FULL" '["scripts/ci/fmt.sh"]'

# A new section the runner would refuse is still none of the supervisor's.
for key in coverage hosted_only tools local_ci; do
    BAD=$(jq -c --arg k "$key" '.[$k] = "not what the runner reads"' <<<"$FULL")
    if verification_map_validate "$BAD" >/dev/null; then
        same_selection "a malformed $key" "$PLAIN" "$BAD" '["src/x/f.txt", "top.txt"]'
    else
        fail "the supervisor refuses a map over its $key section, which it does not read"
    fi
done

# --- the `hosted` field keeps its meaning -------------------------------------

echo "--- hosted"
HOSTED_DECL='[{"workflow": ".github/workflows/gate.yml", "job": "gate (ubuntu-latest)", "runs": "check {skill}"}]'
HOSTED_PLAIN=$(jq -c --argjson h "$HOSTED_DECL" '.commands.skill.hosted = $h' <<<"$PLAIN")
HOSTED_FULL=$(with_sections "$HOSTED_PLAIN")
if verification_map_validate "$HOSTED_PLAIN" >/dev/null && verification_map_validate "$HOSTED_FULL" >/dev/null; then
    pass "a map using hosted loads, with the sections and without"
else
    fail "a map using hosted is refused"
fi
same_selection "hosted, a skill change" "$HOSTED_PLAIN" "$HOSTED_FULL" '["skills/a/f.txt"]'
SEL=$(verification_map_select "$HOSTED_FULL" '["skills/a/f.txt"]')
# The declaration rides on the row's invocation and on no other.
if jq -e --argjson h "$HOSTED_DECL" \
    '[.. | objects | select(has("check"))] as $inv
     | ($inv | map(select(.check == "skill:a")) | length) == 1
       and ($inv | map(select(.check == "skill:a"))[0].hosted) == $h
       and ($inv | map(select(.check == "unit"))[0].hosted) == []' <<<"$SEL" >/dev/null 2>&1; then
    pass "hosted: the selection carries the row's declaration, and [] for a row with none"
else
    fail "hosted: the selection does not carry the declaration as before: $SEL"
fi
# A malformed hosted is still refused, sections or not: the field's rules stand.
BAD=$(jq -c '.commands.skill.hosted = []' <<<"$HOSTED_FULL")
if WHY=$(verification_map_validate "$BAD"); then
    fail "an empty hosted array is accepted beside the new sections"
else
    case "$WHY" in
        *skill*) pass "an empty hosted array is still refused, naming the command" ;;
        *) fail "an empty hosted array is refused without naming the command: $WHY" ;;
    esac
fi
# coverage's own `hosted`-like words are not the field: a hosted_only entry
# does not give a command a twin.
if jq -e '[.. | objects | select(has("check")) | .hosted] | all(. == [])' \
    <<<"$(verification_map_select "$FULL" '["src/x/f.txt", "skills/a/f.txt", "top.txt"]')" >/dev/null 2>&1; then
    pass "hosted_only gives no command a hosted twin"
else
    fail "a command gained a hosted twin from the new sections"
fi

# --- the supervisor end to end: the same commands, the same verdict ----------

# mkrepo <name> <map json>: a repository on branch `work` whose main carries
# the map and the fixture commands. Leaves the shell in the repository.
mkrepo() {
    local dir="$WORKDIR/r-$1"
    mkdir -p "$dir/bin" "$dir/src/x" "$dir/skills/a" "$dir/skills/b" "$dir/broken" \
        "$dir/.claude/shirabe-extensions"
    cd "$dir" || exit 2
    git init -q -b main .
    cat > bin/rec.sh <<'EOF'
#!/bin/sh
rec=$1; shift
printf '%s\n' "$*" >> "$rec"
EOF
    printf '#!/bin/sh\nexit 3\n' > bin/fail.sh
    chmod +x bin/*.sh
    echo base > top.txt
    echo base > src/x/f.txt
    echo base > skills/a/f.txt
    echo base > skills/b/f.txt
    echo base > broken/f.txt
    printf '%s\n' "$2" > .claude/shirabe-extensions/verification-map.json
    git add -A && git commit -q -m init
    git checkout -q -b work
}
change() {
    local p
    for p in "$@"; do echo changed >> "$p"; done
    git add -A && git commit -q -m "change $*"
}
# settle <session>: --start, then --verdict until it stops saying pending, for
# at most 60s. Sets RC and OUT.
settle() {
    local n=0
    "$START" --start --session "$1" >"$WORKDIR/start.out" 2>&1 \
        || fail "$1: --start exited $?: $(cat "$WORKDIR/start.out")"
    while :; do
        OUT=$("$VERDICT" --verdict --session "$1" 2>"$WORKDIR/verdict.err")
        RC=$?
        [ "$RC" -ne 75 ] && return 0
        n=$((n + 1))
        [ "$n" -ge 240 ] && return 0
        sleep 0.25
    done
}
# rule_ids: the rule ids of the findings in OUT, sorted, one line.
rule_ids() {
    local line ids=""
    while IFS= read -r line; do
        case "$line" in
            ::koto-finding::*) ids="$ids $(printf '%s' "${line#::koto-finding::}" | jq -r .rule_id 2>/dev/null)" ;;
        esac
    done <<EOF
$OUT
EOF
    [ -n "$ids" ] || return 0
    # shellcheck disable=SC2086 # word splitting is the point
    printf '%s\n' $ids | sort | tr '\n' ' '
}
# outcomes <session>: each command record of the settled result, as
# `<check>=<outcome>`, sorted, one line.
outcomes() {
    local res
    res=$("$START" --locate --session "$1" 2>/dev/null | sed -n 3p)
    jq -r '[.commands[] | "\(.check // .id)=\(.outcome)"] | sort | join(" ")' "$res" 2>/dev/null
}

# run_pair <label> <want exit> <changed path>...: the same change in a
# repository with the plain map and in one with the sections.
run_pair() {
    local label=$1 want=$2 side rc_plain="" rc_full="" ids_plain="" ids_full="" out_plain="" out_full="" slug
    shift 2
    slug=$(printf '%s' "$label" | tr -c 'a-z0-9' '-')
    for side in plain full; do
        : > "$WORKDIR/$slug-$side.rec"
        if [ "$side" = plain ]; then
            mkrepo "$slug-$side" "$(base_map "$WORKDIR/$slug-$side.rec")"
        else
            mkrepo "$slug-$side" "$(with_sections "$(base_map "$WORKDIR/$slug-$side.rec")")"
        fi
        change "$@"
        settle "s-$slug-$side"
        if [ "$side" = plain ]; then
            rc_plain=$RC; ids_plain=$(rule_ids); out_plain=$(outcomes "s-$slug-$side")
        else
            rc_full=$RC; ids_full=$(rule_ids); out_full=$(outcomes "s-$slug-$side")
        fi
        cd "$WORKDIR" || exit 2
    done
    if [ "$rc_plain" -eq "$want" ] && [ "$rc_full" -eq "$want" ]; then
        pass "$label: verdict exit $want with the sections and without"
    else
        fail "$label: verdict exit $rc_plain without the sections and $rc_full with, want $want (stderr: $(cat "$WORKDIR/verdict.err"))"
    fi
    if [ "$ids_plain" = "$ids_full" ]; then
        pass "$label: the same findings (${ids_plain:-none})"
    else
        fail "$label: findings [$ids_plain] without the sections and [$ids_full] with"
    fi
    if [ -n "$out_plain" ] && [ "$out_plain" = "$out_full" ]; then
        pass "$label: the same command records ($out_plain)"
    else
        fail "$label: command records [$out_plain] without the sections and [$out_full] with"
    fi
    if [ "$(sort "$WORKDIR/$slug-plain.rec")" = "$(sort "$WORKDIR/$slug-full.rec")" ]; then
        pass "$label: the same commands ran ($(sort "$WORKDIR/$slug-plain.rec" | tr '\n' ';'))"
    else
        fail "$label: ran [$(sort "$WORKDIR/$slug-plain.rec" | tr '\n' ';')] without the sections and [$(sort "$WORKDIR/$slug-full.rec" | tr '\n' ';')] with"
    fi
}

echo "--- the supervisor, with the sections and without"
run_pair "entries and an each row" 0 src/x/f.txt skills/a/f.txt skills/b/f.txt
run_pair "the default list" 0 top.txt
run_pair "a failing command" 1 broken/f.txt src/x/f.txt

# --- the schema reference documents the sections -----------------------------

echo "--- the schema reference"
REF="$SCRIPT_DIR/../references/verification-map.md"
for word in '### `coverage`' '### `hosted_only`' '### `tools`' '### `local_ci`' \
    '`neutral`' '`per-platform`' '`linux-bound`' \
    '`pr-state`' '`secret`' '`write-token`' '`runner-timing`' '`clean-install`' '`required-check`' \
    '`tree_only`' '`sliced_by`' '`container`' '`timeout_secs`' '`min_free_gb`' '`setup`' \
    'with no `class` is `linux-bound`' \
    'the schema string stays `shirabe-verification-map/v1`'; do
    if grep -Fq -- "$word" "$REF"; then
        pass "verification-map.md says: $word"
    else
        fail "verification-map.md does not say: $word"
    fi
done

echo
echo "Results: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ] || exit 1
exit 0
