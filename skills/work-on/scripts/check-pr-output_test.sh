#!/usr/bin/env bash
# check-pr-output_test.sh -- does check-pr-output.sh translate the shipped
# checks' answers into the gate convention, name the right rule, and pass the
# PR's text through as data?
#
# gh, shirabe and held-own.sh are stand-ins on PATH, driven by environment
# variables, so each case sets the exact exit status and output the script
# must translate. The stand-ins record their arguments one file per argument,
# which is how the title is shown to arrive as a single argument.
# The --rerun-record cases add a koto stand-in serving the
# verification_attempts ledger from files, as run-verification_test.sh does.
#
# What the stand-ins cannot cover is the shape of the real tools' output. The
# PB messages below are copied from crates/shirabe-validate/src/pr_body.rs;
# held-own.sh's exit codes are its documented contract.
#
# Every finding line the script prints is checked against koto's finding shape
# (`jq -e '.rule_id and .level and .message and .rule_ref'`).
#
# Usage: check-pr-output_test.sh
# Exit codes: 0 all pass, 1 any failed, 2 the harness could not run.

set -u
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
CHECK="$SCRIPT_DIR/check-pr-output.sh"

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

command -v jq >/dev/null 2>&1 || { echo "jq is required to run this suite" >&2; exit 2; }
[ -x "$CHECK" ] || { echo "$CHECK is missing or not executable" >&2; exit 2; }

WORKDIR=$(mktemp -d "${TMPDIR:-/tmp}/check-pr-output-test.XXXXXX") || exit 1
WORKDIR=$(cd -P "$WORKDIR" && pwd -P) || exit 1
cleanup() { case "${WORKDIR:-}" in */check-pr-output-test.*) rm -rf "$WORKDIR" ;; esac; return 0; }
ktg_on_exit cleanup

# A real validator for the PB5 cases near the end, found before the stand-ins
# go on PATH: CHECK_PR_OUTPUT_REAL_SHIRABE, else the shirabe already on PATH.
# The cases run only when it knows --writing-style; CI builds one from this
# checkout and sets CHECK_PR_OUTPUT_REQUIRE_SHIRABE=1, which makes a missing
# one a failure instead of a skip.
REAL_SHIRABE=${CHECK_PR_OUTPUT_REAL_SHIRABE:-$(command -v shirabe 2>/dev/null || true)}

BIN="$WORKDIR/bin"
LOG="$WORKDIR/log"
mkdir -p "$BIN" "$LOG"
export LOG

# Every finding the runs below print is logged and verified against the rule
# registry at the end.
# shellcheck source=../../../scripts/lib/rule-findings-testlib.sh
. "$SCRIPT_DIR/../../../scripts/lib/rule-findings-testlib.sh"
rf_test_setup "$WORKDIR"

# record <tool> <args>...: one file per argument under $LOG/<tool>/.
cat > "$BIN/record.sh" <<'EOF'
tool=$1
shift
mkdir -p "$LOG/$tool"
rm -f "$LOG/$tool"/arg.*
i=0
for a in "$@"; do
    i=$((i + 1))
    printf '%s' "$a" > "$LOG/$tool/arg.$i"
done
printf '%s\n' "$i" > "$LOG/$tool/argc"
# One line per call, appended, so a case can count calls.
printf 'call\n' >> "$LOG/$tool/calls"
EOF

# gh pr view [<url>] --json title,body: FAKE_GH_OWNED_JSON for a URL,
# FAKE_GH_BRANCH_JSON for the checked-out branch; FAKE_GH_RC overrides, with
# FAKE_GH_ERR as its stderr line.
cat > "$BIN/gh" <<'EOF'
#!/usr/bin/env bash
. "$(dirname "$0")/record.sh" gh "$@"
[ "${FAKE_GH_RC:-0}" = 0 ] || { echo "${FAKE_GH_ERR:-gh: failed}" >&2; exit "$FAKE_GH_RC"; }
case "${3-}" in
    https://*) printf '%s\n' "$FAKE_GH_OWNED_JSON" ;;
    *) printf '%s\n' "$FAKE_GH_BRANCH_JSON" ;;
esac
EOF

# shirabe validate ...: prints FAKE_SHIRABE_OUT, exits FAKE_SHIRABE_RC, and
# keeps a copy of the body file it was handed. FAKE_SHIRABE_VANISH=1 then
# removes the directory holding that body file, the script's temporary
# directory, before it exits; off by default.
cat > "$BIN/shirabe" <<'EOF'
#!/usr/bin/env bash
. "$(dirname "$0")/record.sh" shirabe "$@"
prev=""
body=""
for a in "$@"; do
    if [ "$prev" = --pr-body ]; then
        cp "$a" "$LOG/shirabe/body"
        body=$a
    fi
    prev=$a
done
printf '%s\n' "${FAKE_SHIRABE_OUT-}"
if [ "${FAKE_SHIRABE_VANISH:-0}" = 1 ] && [ -n "$body" ]; then
    rm -rf "$(dirname "$body")"
fi
exit "${FAKE_SHIRABE_RC:-0}"
EOF

# held-own.sh: prints FAKE_OWNED_OUT, exits FAKE_OWNED_RC, after sleeping
# FAKE_OWNED_SLEEP seconds.
cat > "$BIN/held-own.sh" <<'EOF'
#!/usr/bin/env bash
. "$(dirname "$0")/record.sh" owned "$@"
[ -z "${FAKE_OWNED_SLEEP-}" ] || sleep "$FAKE_OWNED_SLEEP"
[ -z "${FAKE_OWNED_OUT-}" ] || printf '%s\n' "$FAKE_OWNED_OUT"
exit "${FAKE_OWNED_RC:-0}"
EOF
chmod +x "$BIN/gh" "$BIN/shirabe" "$BIN/held-own.sh"
export PATH="$BIN:$PATH"
# The script never takes held-own.sh from PATH; this variable is its one seam.
# The stand-in also sits on PATH, so the case at the end can show PATH's copy
# is ignored once the variable is unset.
CHECK_PR_OUTPUT_OWNED_PR="$BIN/held-own.sh"
export CHECK_PR_OUTPUT_OWNED_PR

URL1='https://github.com/acme/widgets/pull/12'
OWNED_ARGS="--repo acme/widgets --head impl/x --state open"

pr_json() { jq -cn --arg t "$1" --arg b "$2" '{title: $t, body: $b}'; }
export FAKE_GH_BRANCH_JSON
export FAKE_GH_OWNED_JSON
FAKE_GH_BRANCH_JSON=$(pr_json "feat: the branch PR" "Branch body.

---

Context.")
FAKE_GH_OWNED_JSON=$(pr_json "feat: the owned PR" "Owned body.

---

Context.")

OUT=""
RC=0
run() {
    OUT=$("$CHECK" "$@" 2>"$WORKDIR/stderr")
    RC=$?
}

findings() { printf '%s\n' "$OUT" | sed -n 's/^::koto-finding:://p'; }
finding_count() { printf '%s\n' "$OUT" | grep -c '^::koto-finding::'; }
not_ready_count() { printf '%s\n' "$OUT" | grep -c '^::koto-not-ready::'; }
# delivered <rule> <extent> <delivery>: the exact delivery marker line.
delivered() { printf '::koto-rule-delivered::{"rule_id":"%s","extent":"%s","delivery":"%s"}' "$1" "$2" "$3"; }
delivered_count() { printf '%s\n' "$OUT" | grep -cxF -- "$(delivered "$@")"; }

# undecided_case <label> <rule> <not-ready 0|1>: the last run held the gate
# (2) with exactly one finding, of <rule>, its summary delivery marker, the
# not-ready marker when <not-ready> is 1 and not otherwise, and no finding
# named after the gate or outside pr-body/.
undecided_case() {
    local got
    got=$(findings | jq -r '.rule_id' | tr '\n' ' ')
    if [ "$RC" -eq 2 ] && [ "$got" = "$2 " ] && [ "$(delivered_count "$2" summary printed)" -eq 1 ] \
        && [ "$(not_ready_count)" -eq "$3" ] \
        && ! grep -qv '^pr-body/' <<<"$(findings | jq -r '.rule_id')"; then
        pass "$1: exit 2 with one $2 finding, its delivery marker and $3 not-ready marker(s)"
    else
        fail "$1: rc $RC, rules [$got], not-ready $(not_ready_count), stdout [$OUT], stderr $(cat "$WORKDIR/stderr")"
    fi
}

check_shape() { # <label>
    local line bad=0 n=0
    while IFS= read -r line; do
        [ -n "$line" ] || continue
        n=$((n + 1))
        printf '%s' "$line" | jq -e '.rule_id and .level and .message and .rule_ref' >/dev/null 2>&1 || bad=1
    done <<EOF
$(findings)
EOF
    if [ "$bad" -ne 0 ]; then
        fail "$1: a finding line does not parse as koto's finding shape: $OUT"
    else
        pass "$1: finding lines parse as koto's finding shape ($n)"
    fi
}

expect_rc() { # <label> <exit>
    if [ "$RC" -eq "$2" ]; then
        pass "$1"
    else
        fail "$1: want exit $2, got $RC (stdout: $OUT; stderr: $(cat "$WORKDIR/stderr"))"
    fi
}

msg_json() { # <message>... -> the validator's JSON envelope
    local items="[]" m
    for m in "$@"; do
        items=$(printf '%s' "$items" | jq -c --arg m "$m" '. + [{line: 1, message: $m}]')
    done
    printf '{"schema":"shirabe-pr-body/v1","outcome":"violations","findings":%s}' "$items"
}

# --- --pr-body: the validator's exit status ------------------------------------

export FAKE_SHIRABE_RC FAKE_SHIRABE_OUT
FAKE_SHIRABE_RC=0
FAKE_SHIRABE_OUT='{"schema":"shirabe-pr-body/v1","outcome":"clean","findings":[]}'
run --pr-body
expect_rc "--pr-body: validator exit 0 maps to 0" 0
[ "$(finding_count)" -eq 0 ] && pass "--pr-body: a clean body prints no finding" || fail "--pr-body: a clean body printed findings: $OUT"

PB1='PR title "added stuff" is not Conventional Commits. Use `<type>[optional scope]: <description>` with <type> one of feat|fix|docs|style|refactor|perf|test|chore|ci|build|revert; see references/pr-body-conformance.md.'
PB2='the PR body has no `---` separator. Add a single line that is exactly `---` between Part 1 (the squash commit body) and Part 2 (reviewer context deleted at merge); see references/pr-body-conformance.md.'
PB2_EMPTY='Part 1 (everything above the `---` separator) is empty. Part 1 becomes the squash commit body, so it must contain a factual description of the change; see references/pr-body-conformance.md.'
PB2_MANY='the PR body has 2 top-level `---` separators; it must have exactly one. Everything from the first `---` down is deleted at merge, so a second bare `---` is ambiguous; see references/pr-body-conformance.md.'
PB3='the PR body carries an AI-attribution / co-author footer. Remove the `Co-Authored-By:` AI trailer or the "Generated with Claude Code" line; the org convention forbids AI attribution and co-author lines (see references/pr-body-conformance.md).'
PB4='Part 1 (the squash commit body, above the `---` separator) contains a markdown section heading. Part 1 lands permanently on `main` as the commit message and must be plain prose, not a heading-structured document; rewrite Part 1 as prose and move any `## Section` headings below the `---` into Part 2 (see references/pr-body-conformance.md).'
UNKNOWN='something the gate has never seen'

FAKE_SHIRABE_RC=2
FAKE_SHIRABE_OUT=$(msg_json "$PB1")
run --pr-body
expect_rc "--pr-body: validator exit 2 maps to 1" 1
check_shape "--pr-body: violations"

for rc in 1 3 4; do
    FAKE_SHIRABE_RC=$rc
    FAKE_SHIRABE_OUT=''
    run --pr-body
    expect_rc "--pr-body: validator exit $rc maps to 2" 2
    undecided_case "--pr-body: validator exit $rc" pr-body/read-failed 0
done

# --- --pr-body: the rule each message names ------------------------------------

FAKE_SHIRABE_RC=2
FAKE_SHIRABE_OUT=$(msg_json "$PB1" "$PB2" "$PB2_EMPTY" "$PB2_MANY" "$PB3" "$PB4" "$UNKNOWN")
run --pr-body
expect_rc "--pr-body: seven findings exit 1" 1
GOT=$(findings | jq -r '.rule_id' | tr '\n' ' ')
WANT='pr-body/conventional-title pr-body/one-separator pr-body/one-separator pr-body/one-separator pr-body/no-ai-trailer pr-body/no-heading-in-part1 pr-body/conformance '
if [ "$GOT" = "$WANT" ]; then
    pass "--pr-body: PB1 to PB4 map to their rule names and an unrecognized message to pr-body/conformance"
else
    fail "--pr-body: rule names: want [$WANT], got [$GOT]"
fi
REFS=$(findings | jq -r '.rule_ref' | grep -cE '^references/pr-body-conformance\.md#L[0-9]+-L[0-9]+@([0-9a-f]{12}|worktree)$')
[ "$REFS" -eq 7 ] && pass "--pr-body: every rule_ref is <path>#L<a>-L<b>@<revision>" || fail "--pr-body: rule_ref shape: $(findings | jq -r '.rule_ref')"
REF=$(findings | jq -r 'select(.rule_id == "pr-body/no-ai-trailer") | .rule_ref')
WANT_RANGE=$(rf_test_expected_range pr-body/no-ai-trailer)
[ "${REF%@*}" = "$WANT_RANGE" ] && pass "--pr-body: pr-body/no-ai-trailer's range is $WANT_RANGE, found from its anchors with grep" \
    || fail "--pr-body: pr-body/no-ai-trailer range [${REF%@*}], want [$WANT_RANGE]"
MSG=$(findings | jq -r 'select(.rule_id == "pr-body/no-ai-trailer") | .message')
SUMMARY=$("$SCRIPT_DIR/../../../scripts/rule-registry.sh" summary pr-body/no-ai-trailer)
[ "$MSG" = "$SUMMARY: $PB3" ] && pass "--pr-body: the finding carries the rule's summary, then the validator's message" || fail "--pr-body: message [$MSG]"
check_shape "--pr-body: every rule"

# Each finding line is followed by its rule's summary delivery marker, on
# stdout, and stderr carries none. (PB4's full-text release adds one full
# marker, covered in the next section.)
PREV=""
PAIRED=0
UNPAIRED=0
while IFS= read -r LINE; do
    case "$PREV" in
        ::koto-finding::*)
            ID=$(printf '%s' "${PREV#::koto-finding::}" | jq -r '.rule_id')
            if [ "$LINE" = "$(delivered "$ID" summary printed)" ]; then
                PAIRED=$((PAIRED + 1))
            else
                UNPAIRED=$((UNPAIRED + 1))
            fi
            ;;
    esac
    PREV=$LINE
done <<EOF
$OUT

EOF
if [ "$PAIRED" -eq 7 ] && [ "$UNPAIRED" -eq 0 ] \
    && [ "$(printf '%s\n' "$OUT" | grep -c '^::koto-rule-delivered::.*"extent":"summary"')" -eq 7 ] \
    && ! grep -q 'koto-rule-delivered' "$WORKDIR/stderr"; then
    pass "--pr-body: each of the seven findings is followed on stdout by its summary delivery marker"
else
    fail "--pr-body: summary markers: $PAIRED paired, $UNPAIRED not, stdout [$OUT]"
fi

# --- --pr-body: PB4's text is released when PB4 is broken -----------------------
#
# The offload canary may leave PB4 out of a run's preloaded text, so a PB4
# finding releases the rule's lines on stderr, once, and nothing else does.

release_count() { grep -c '^::shirabe-rule::{"rule_id":"pr-body/no-heading-in-part1"' "$WORKDIR/stderr"; }
PB4_FIRST=$(jq -r '.rules[] | select(.id == "pr-body/no-heading-in-part1") | .text.first' \
    "$SCRIPT_DIR/../../../references/rule-registry.json")

# PB4 has one home: outside the lines its entry anchors, the conformance file
# names neither PB4 nor a heading, so leaving those lines out leaves no trace
# of the rule; and the lines fit release's 60-line cap.
CONF="$SCRIPT_DIR/../../../references/pr-body-conformance.md"
PB4_RANGE=$(rf_test_expected_range pr-body/no-heading-in-part1)
PB4_A=${PB4_RANGE#*#L}; PB4_A=${PB4_A%-L*}
PB4_B=${PB4_RANGE##*-L}
OUTSIDE=$(awk -v a="$PB4_A" -v b="$PB4_B" 'NR < a || NR > b' "$CONF" | grep -ciE 'PB4|heading')
if [ "$OUTSIDE" -eq 0 ] && [ $((PB4_B - PB4_A + 1)) -le 60 ]; then
    pass "references/pr-body-conformance.md states PB4 only inside its anchored lines ($PB4_RANGE)"
else
    fail "references/pr-body-conformance.md: $OUTSIDE lines outside $PB4_RANGE mention PB4 or a heading"
fi

FAKE_SHIRABE_RC=2
FAKE_SHIRABE_OUT=$(msg_json "$PB4")
run --pr-body
expect_rc "--pr-body: a PB4 finding exits 1" 1
if [ "$(release_count)" -eq 1 ] && grep -qF -- "$PB4_FIRST" "$WORKDIR/stderr" \
    && grep -q '^::shirabe-rule-end::$' "$WORKDIR/stderr"; then
    pass "--pr-body: a PB4 finding releases PB4's text between the marker lines"
else
    fail "--pr-body: PB4 release missing from stderr: $(cat "$WORKDIR/stderr")"
fi
[ "$(findings | jq -r '.rule_id')" = pr-body/no-heading-in-part1 ] \
    && pass "--pr-body: the release leaves the finding on stdout unchanged" \
    || fail "--pr-body: findings with a release: $OUT"
if [ "$(delivered_count pr-body/no-heading-in-part1 full printed)" -eq 1 ] \
    && [ "$(delivered_count pr-body/no-heading-in-part1 summary printed)" -eq 1 ] \
    && ! grep -q 'koto-rule-delivered' "$WORKDIR/stderr"; then
    pass "--pr-body: the release prints its full delivery marker on stdout beside the summary one"
else
    fail "--pr-body: PB4 release markers: stdout [$OUT]"
fi

FAKE_SHIRABE_OUT=$(msg_json "$PB4" "$PB3")
run --pr-body
if [ "$RC" -eq 1 ] && [ "$(finding_count)" -eq 2 ] && [ "$(release_count)" -eq 1 ]; then
    pass "--pr-body: PB4 and PB3 print both findings and release PB4's text once"
else
    fail "--pr-body: PB4+PB3: rc $RC, $(finding_count) findings, $(release_count) releases"
fi

FAKE_SHIRABE_OUT=$(msg_json "$PB2")
run --pr-body
if [ "$RC" -eq 1 ] && ! grep -q '^::shirabe-rule::' "$WORKDIR/stderr"; then
    pass "--pr-body: a PB2-only violation releases no rule text"
else
    fail "--pr-body: PB2 only: rc $RC, stderr $(cat "$WORKDIR/stderr")"
fi

FAKE_SHIRABE_RC=0
FAKE_SHIRABE_OUT='{"schema":"shirabe-pr-body/v1","outcome":"clean","findings":[]}'
run --pr-body
if [ "$RC" -eq 0 ] && ! grep -q '^::shirabe-rule::' "$WORKDIR/stderr"; then
    pass "--pr-body: a conformant body releases no rule text"
else
    fail "--pr-body: conformant: rc $RC, stderr $(cat "$WORKDIR/stderr")"
fi

# --- --pr-body: stages -----------------------------------------------------------
#
# A finding prints at its rule's stage and only a block finding fails the gate.
# The copies' findings go to logs of their own, verified against each copy's
# registry, so the suite's log keeps only real-registry findings.

PR_PATHS="skills/work-on/scripts/check-pr-output.sh skills/writing-style/rules.yaml"
pr_body_in_copy() { # <copy>
    "$1/skills/work-on/scripts/check-pr-output.sh" --pr-body
}
FAKE_SHIRABE_RC=2
FAKE_SHIRABE_OUT=$(msg_json "$PB2")
# shellcheck disable=SC2086 # the two paths, split on purpose
rf_test_stages "--pr-body" pr-body/one-separator 1 "" pr_body_in_copy $PR_PATHS

STAGE_COPY="$RF_TEST_DIR/stage-copy"
STAGE_LOG="$RF_TEST_DIR/stage-copy.log"
# run_copy: --pr-body from the copy; sets OUT and RC, stderr to the usual file.
run_copy() {
    : > "$STAGE_LOG"
    OUT=$(SHIRABE_FINDINGS_LOG="$STAGE_LOG" "$STAGE_COPY/skills/work-on/scripts/check-pr-output.sh" --pr-body 2>"$WORKDIR/stderr")
    RC=$?
}

# A listed finding below block is still a listed finding: no fallback is added
# for it, and the gate passes.
# shellcheck disable=SC2086 # the two paths, split on purpose
if rf_test_stage_copy "$STAGE_COPY" pr-body/one-separator warn $PR_PATHS; then
    run_copy
    if [ "$RC" -eq 0 ] && [ "$(findings | jq -r '.rule_id' | tr '\n' ' ')" = "pr-body/one-separator " ]; then
        pass "--pr-body: a warn-stage finding as the only listed one exits 0 with no pr-body/conformance finding"
    else
        fail "--pr-body: warn-stage only: rc $RC, findings $OUT"
    fi
    rf_test_verify_copy "--pr-body warn-only" "$STAGE_COPY" "$STAGE_LOG"
    if grep -qF 'the findings above are of rules below it' "$WORKDIR/stderr"; then
        pass "--pr-body: a passing run that printed a finding points at the findings above"
    else
        fail "--pr-body: warn-stage only: stderr $(cat "$WORKDIR/stderr")"
    fi
else
    fail "--pr-body: could not make a plugin copy with pr-body/one-separator at warn"
fi

# A finding of a retired rule prints nothing, so the closing line must not
# point at findings above it.
# shellcheck disable=SC2086 # the two paths, split on purpose
if rf_test_stage_copy "$STAGE_COPY" pr-body/one-separator retired $PR_PATHS; then
    run_copy
    if [ "$RC" -eq 0 ] && [ -z "$OUT" ] && ! grep -qF 'findings above' "$WORKDIR/stderr" \
        && grep -qF 'every finding is of a retired rule, so none printed' "$WORKDIR/stderr"; then
        pass "--pr-body: a retired-only finding prints nothing and the closing line says none printed"
    else
        fail "--pr-body: retired only: rc $RC, out [$OUT], stderr $(cat "$WORKDIR/stderr")"
    fi
else
    fail "--pr-body: could not make a plugin copy with pr-body/one-separator at retired"
fi

# Violations the validator didn't list still fail the gate, through the
# fallback rule.
FAKE_SHIRABE_OUT='{"schema":"shirabe-pr-body/v1","outcome":"violations","findings":[]}'
run --pr-body
if [ "$RC" -eq 1 ] && [ "$(findings | jq -r '.rule_id' | tr '\n' ' ')" = "pr-body/conformance " ]; then
    pass "--pr-body: a validator exit 2 listing no finding prints the pr-body/conformance fallback and exits 1"
else
    fail "--pr-body: unlisted violations: rc $RC, findings $OUT"
fi

# PB4's text is released only when its finding is shown as something to act
# on: at warn and at block, once; at shadow, not at all.
FAKE_SHIRABE_OUT=$(msg_json "$PB4" "$PB4")
for pair in shadow:0:0 warn:0:1 block:1:1; do
    stage=${pair%%:*}; rest=${pair#*:}; want_rc=${rest%%:*}; want_rel=${rest#*:}
    # shellcheck disable=SC2086 # the two paths, split on purpose
    if rf_test_stage_copy "$STAGE_COPY" pr-body/no-heading-in-part1 "$stage" $PR_PATHS; then
        run_copy
        if [ "$RC" -eq "$want_rc" ] && [ "$(release_count)" -eq "$want_rel" ] && [ "$(finding_count)" -eq 2 ]; then
            pass "--pr-body: two PB4 findings at $stage exit $want_rc and release PB4's text $want_rel time(s)"
        else
            fail "--pr-body: PB4 at $stage: rc $RC, $(finding_count) findings, $(release_count) releases"
        fi
        rf_test_verify_copy "--pr-body PB4 at $stage" "$STAGE_COPY" "$STAGE_LOG"
    else
        fail "--pr-body: could not make a plugin copy with pr-body/no-heading-in-part1 at $stage"
    fi
done
rm -rf "$STAGE_COPY" "$STAGE_LOG"
FAKE_SHIRABE_RC=0
FAKE_SHIRABE_OUT='{"schema":"shirabe-pr-body/v1","outcome":"clean","findings":[]}'

# --- --pr-body: the escalation ladder -------------------------------------------
#
# With the template's ladder context, PB4 is delivered like every rule: its
# summary on the first failure, its text from the second (koto's count, read
# from the session log). The cases above, run without the context, are the
# no-ladder path: PB4's text on every failure.

LADDER_LOG="$WORKDIR/ladder.jsonl"
run_ladder() {
    OUT=$(SHIRABE_GATE_LOG="$LADDER_LOG" SHIRABE_GATE_NAME=pr_body_conformant \
        SHIRABE_GATE_EXITS="pr_creation:pr_status finalization:finalization_status pr_precheck:precheck_status" \
        "$CHECK" "$@" 2>"$WORKDIR/stderr")
    RC=$?
}
# same_with_ladder <label>: the run with the context exits and prints on
# standard output exactly what the run without it did, apart from the
# delivery markers: without the context PB4's text is released on every
# failure, so its full marker prints where the ladder's count 1 prints none.
same_with_ladder() {
    local plain_out plain_rc
    run --pr-body; plain_out=$(printf '%s\n' "$OUT" | grep -v '^::koto-rule-delivered::'); plain_rc=$RC
    run_ladder --pr-body
    if [ "$RC" -eq "$plain_rc" ] && [ "$(printf '%s\n' "$OUT" | grep -v '^::koto-rule-delivered::')" = "$plain_out" ]; then
        pass "--pr-body ladder: $1 exits and prints the same findings with the context"
    else
        fail "--pr-body ladder: $1 differs with the context: rc $RC vs $plain_rc"
    fi
}

FAKE_SHIRABE_RC=2
FAKE_SHIRABE_OUT=$(msg_json "$PB4")
rf_test_ladder_log "$LADDER_LOG" pr_creation pr_body_conformant
run_ladder --pr-body
if [ "$RC" -eq 1 ] && [ "$(release_count)" -eq 0 ] \
    && [ "$(findings | jq -r '.rule_id')" = pr-body/no-heading-in-part1 ]; then
    pass "--pr-body ladder: PB4's first failure prints its summary finding and no text"
else
    fail "--pr-body ladder: count 1: rc $RC, $(release_count) releases, stderr $(cat "$WORKDIR/stderr")"
fi
if [ "$(delivered_count pr-body/no-heading-in-part1 summary printed)" -eq 1 ] \
    && ! grep -q '"extent":"full"' <<<"$OUT"; then
    pass "--pr-body ladder: count 1 prints the summary delivery marker and no full one"
else
    fail "--pr-body ladder: count 1 markers: stdout [$OUT]"
fi
same_with_ladder "a PB4 violation at count 1"

rf_test_ladder_log "$LADDER_LOG" pr_creation pr_body_conformant pr-body/no-heading-in-part1 1
run_ladder --pr-body
if [ "$RC" -eq 1 ] && [ "$(release_count)" -eq 1 ] && grep -qF -- "$PB4_FIRST" "$WORKDIR/stderr" \
    && ! grep -q '^::shirabe-check-exit::' "$WORKDIR/stderr"; then
    pass "--pr-body ladder: PB4's second failure releases its text once"
else
    fail "--pr-body ladder: count 2: rc $RC, $(release_count) releases, stderr $(cat "$WORKDIR/stderr")"
fi
if [ "$(delivered_count pr-body/no-heading-in-part1 full printed)" -eq 1 ] \
    && ! grep -q 'koto-rule-delivered' "$WORKDIR/stderr"; then
    pass "--pr-body ladder: the count-2 release prints its full delivery marker on stdout"
else
    fail "--pr-body ladder: count 2 markers: stdout [$OUT]"
fi
same_with_ladder "a PB4 violation at count 2"

rf_test_ladder_log "$LADDER_LOG" pr_creation pr_body_conformant pr-body/no-heading-in-part1 2
run_ladder --pr-body
if [ "$RC" -eq 1 ] && [ "$(release_count)" -eq 1 ] \
    && grep -q '^::shirabe-check-exit::{"rule_id":"pr-body/no-heading-in-part1","count":3,"state":"pr_creation","submit":{"pr_status":"check_unsatisfiable"' "$WORKDIR/stderr"; then
    pass "--pr-body ladder: PB4's third failure offers the pr_creation exit"
else
    fail "--pr-body ladder: count 3: rc $RC, stderr $(cat "$WORKDIR/stderr")"
fi

FAKE_SHIRABE_RC=0
FAKE_SHIRABE_OUT='{"schema":"shirabe-pr-body/v1","outcome":"clean","findings":[]}'
same_with_ladder "a conformant body"
FAKE_SHIRABE_RC=1
FAKE_SHIRABE_OUT='not json'
same_with_ladder "a validator that fails to run (undecided)"

# --- --pr-body: a refused full-text release (the koto parser's contract line) ---
#
# In a plugin copy whose registry points pr-body/one-separator's text at
# rules.yaml, outside the paths release prints from, the rule still resolves
# and release refuses it. At count 2 the ladder's refusal prints the exact
# line koto's marker parser fixture accepts.

REFUSE_COPY="$RF_TEST_DIR/refuse-copy"
REFUSE_LOG="$RF_TEST_DIR/refuse-copy.log"
CONTRACT='::koto-rule-delivered::{"rule_id":"pr-body/one-separator","extent":"full","delivery":"refused"}'
# shellcheck disable=SC2086 # the two paths, split on purpose
if rf_test_stage_copy "$REFUSE_COPY" pr-body/one-separator block $PR_PATHS; then
    REG="$REFUSE_COPY/references/rule-registry.json"
    jq '(.rules[] | select(.id == "pr-body/banned-word") | .text) as $t
        | .rules |= map(if .id == "pr-body/one-separator" then .text = $t else . end)' \
        "$REG" > "$REG.tmp" && mv "$REG.tmp" "$REG"
    FAKE_SHIRABE_RC=2
    FAKE_SHIRABE_OUT=$(msg_json "$PB2")
    rf_test_ladder_log "$LADDER_LOG" pr_creation pr_body_conformant pr-body/one-separator 1
    : > "$REFUSE_LOG"
    OUT=$(SHIRABE_FINDINGS_LOG="$REFUSE_LOG" SHIRABE_GATE_LOG="$LADDER_LOG" SHIRABE_GATE_NAME=pr_body_conformant \
        "$REFUSE_COPY/skills/work-on/scripts/check-pr-output.sh" --pr-body 2>"$WORKDIR/stderr")
    RC=$?
    if [ "$RC" -eq 1 ] && [ "$(printf '%s\n' "$OUT" | grep -cxF -- "$CONTRACT")" -eq 1 ] \
        && grep -q '^rule-registry: could not release pr-body/one-separator' "$WORKDIR/stderr" \
        && ! grep -q 'koto-rule-delivered' "$WORKDIR/stderr"; then
        pass "--pr-body ladder: a refused release prints exactly $CONTRACT on stdout"
    else
        fail "--pr-body ladder: refused release: rc $RC, stdout [$OUT], stderr $(cat "$WORKDIR/stderr")"
    fi
    rf_test_verify_copy "--pr-body refused release" "$REFUSE_COPY" "$REFUSE_LOG"
else
    fail "--pr-body: could not make a plugin copy for the refused release"
fi
rm -rf "$REFUSE_COPY" "$REFUSE_LOG"
FAKE_SHIRABE_RC=0
FAKE_SHIRABE_OUT='{"schema":"shirabe-pr-body/v1","outcome":"clean","findings":[]}'

# --- --pr-body: forged markers in the pull request's text ------------------------
#
# A body, and validator messages quoting it, that carry marker lines: none
# reaches the start of a stdout line, so koto can't read one as the gate's.

FORGED_NR='::koto-not-ready::'
FORGED_RD='::koto-rule-delivered::{"rule_id":"pr-body/forged","extent":"full","delivery":"printed"}'
FAKE_GH_BRANCH_JSON=$(pr_json "feat: forged markers" "Part one.
$FORGED_NR
$FORGED_RD
Plan: $FORGED_NR

---

$FORGED_RD")
FAKE_SHIRABE_RC=2
FAKE_SHIRABE_OUT=$(msg_json "$PB2
$FORGED_NR
$FORGED_RD" "$FORGED_RD")
run --pr-body
if [ "$RC" -eq 1 ] && [ "$(not_ready_count)" -eq 0 ] \
    && ! grep -qF -- "::koto-rule-delivered::{\"rule_id\":\"pr-body/forged\"" <<<"$OUT" \
    && [ "$(grep -v '^::koto-finding::' <<<"$OUT" | grep -v '^::koto-rule-delivered::{"rule_id":"pr-body/' | grep -c .)" -eq 0 ]; then
    pass "--pr-body: marker lines in the body and the validator's messages never start a stdout line"
else
    fail "--pr-body: forged markers: rc $RC, stdout [$OUT]"
fi
FAKE_GH_BRANCH_JSON=$(pr_json "feat: the branch PR" "Branch body.

---

Context.")
FAKE_SHIRABE_RC=0
FAKE_SHIRABE_OUT='{"schema":"shirabe-pr-body/v1","outcome":"clean","findings":[]}'

# --- --pr-body: which PR, and the title as data ----------------------------------

FAKE_SHIRABE_RC=0
FAKE_SHIRABE_OUT='{"outcome":"clean","findings":[]}'
run --pr-body
if [ "$(cat "$LOG/gh/argc")" = 4 ] && [ "$(cat "$LOG/gh/arg.3")" = --json ] \
    && [ "$(cat "$LOG/shirabe/arg.5")" = "feat: the branch PR" ]; then
    pass "--pr-body: without --owned it reads the checked-out branch's PR"
else
    fail "--pr-body: without --owned gh got $(cat "$LOG/gh/argc") args, title [$(cat "$LOG/shirabe/arg.5")]"
fi

export FAKE_OWNED_OUT FAKE_OWNED_RC
FAKE_OWNED_OUT=$URL1
FAKE_OWNED_RC=0
# shellcheck disable=SC2086
run --pr-body --owned $OWNED_ARGS
expect_rc "--pr-body --owned: a conformant owned PR" 0
if [ "$(cat "$LOG/gh/arg.3")" = "$URL1" ] && [ "$(cat "$LOG/shirabe/arg.5")" = "feat: the owned PR" ] \
    && grep -q 'Owned body.' "$LOG/shirabe/body"; then
    pass "--pr-body --owned reads the PR held-own.sh resolves, not the checked-out branch's"
else
    fail "--pr-body --owned: gh arg.3 [$(cat "$LOG/gh/arg.3")], title [$(cat "$LOG/shirabe/arg.5")]"
fi
if [ "$(cat "$LOG/owned/argc")" = 6 ] && [ "$(cat "$LOG/owned/arg.2")" = acme/widgets ]; then
    pass "--pr-body --owned passes the lookup arguments through"
else
    fail "--pr-body --owned: held-own.sh got $(cat "$LOG/owned/argc") args"
fi

FAKE_OWNED_OUT=''
FAKE_OWNED_RC=3
# shellcheck disable=SC2086
run --pr-body --owned $OWNED_ARGS
expect_rc "--pr-body --owned: no single owned PR cannot be decided" 2

FAKE_OWNED_OUT=$URL1
FAKE_OWNED_RC=0
TITLE="feat: x \$(touch $WORKDIR/pwned) \"quoted\" it's \`here\`"
FAKE_GH_OWNED_JSON=$(pr_json "$TITLE" "Body.

---

Context.")
# shellcheck disable=SC2086
run --pr-body --owned $OWNED_ARGS
if [ "$(cat "$LOG/shirabe/arg.4")" = --pr-title ] && [ "$(cat "$LOG/shirabe/arg.5")" = "$TITLE" ] \
    && [ "$(cat "$LOG/shirabe/arg.6")" = --format ] && [ ! -e "$WORKDIR/pwned" ]; then
    pass "--pr-body: a title containing \$( and quotes reaches the validator as one argument, unevaluated"
else
    fail "--pr-body: title argument [$(cat "$LOG/shirabe/arg.5")], argc $(cat "$LOG/shirabe/argc")"
fi

FAKE_GH_RC=7
export FAKE_GH_RC
run --pr-body
expect_rc "--pr-body: a gh read that fails cannot be decided" 2
undecided_case "--pr-body: a gh read that fails" pr-body/read-failed 0

# --- --pr-body: the could-not-decide paths name their rule ---------------------
#
# gh's wording for a branch with no pull request is "no pull requests found
# for branch ..."; the owned lookup's 3 is "not exactly one".

FAKE_GH_RC=1
FAKE_GH_ERR='no pull requests found for branch "impl/x"'
export FAKE_GH_ERR
run --pr-body
undecided_case "--pr-body: no pull request for the branch" pr-body/pr-missing 1
unset FAKE_GH_RC FAKE_GH_ERR

FAKE_OWNED_OUT=''
FAKE_OWNED_RC=3
# shellcheck disable=SC2086
run --pr-body --owned $OWNED_ARGS
undecided_case "--pr-body --owned: no single owned pull request" pr-body/pr-missing 1

FAKE_OWNED_RC=2
# shellcheck disable=SC2086
run --pr-body --owned $OWNED_ARGS
undecided_case "--pr-body --owned: a lookup that fails" pr-body/read-failed 0

FAKE_OWNED_OUT=$URL1
FAKE_OWNED_RC=0
FAKE_GH_RC=1
export FAKE_GH_RC
# shellcheck disable=SC2086
run --pr-body --owned $OWNED_ARGS
undecided_case "--pr-body --owned: a gh read of the owned pull request that fails" pr-body/read-failed 0
unset FAKE_GH_RC

SAVED_BRANCH_JSON=$FAKE_GH_BRANCH_JSON
for shape in '{"title":"feat: no body"}' '{"title":"feat: null body","body":null}' '{"body":"no title"}' '[]'; do
    FAKE_GH_BRANCH_JSON=$shape
    run --pr-body
    undecided_case "--pr-body: gh returned $shape" pr-body/body-missing 1
done
FAKE_GH_BRANCH_JSON=$SAVED_BRANCH_JSON

run --pr-body --bogus
expect_rc "--pr-body: an unknown flag is a usage error" 2

# --- --owned-pr: the lookup's answer -------------------------------------------

owned_case() { # <label> <owned rc> <owned stdout> <want exit>
    FAKE_OWNED_RC=$2
    FAKE_OWNED_OUT=$3
    # shellcheck disable=SC2086
    run --owned-pr $OWNED_ARGS
    expect_rc "--owned-pr: $1 maps to $4" "$4"
    if [ "$(finding_count)" -eq 0 ]; then
        pass "--owned-pr: $1 prints no finding"
    else
        fail "--owned-pr: $1 printed a finding: $OUT"
    fi
}
owned_case "exit 0 with one URL" 0 "$URL1" 0
[ "$OUT" = "$URL1" ] && pass "--owned-pr: the URL is the only stdout" || fail "--owned-pr: stdout [$OUT]"
owned_case "exit 0 with empty output" 0 "" 3
owned_case "exit 3" 3 "" 3
owned_case "exit 4 (no longer a held-own.sh answer)" 4 "" 2
owned_case "exit 5" 5 "" 3
owned_case "exit 2" 2 "" 2
owned_case "exit 64" 64 "" 2
owned_case "exit 0 with two URLs" 0 "$URL1
https://github.com/acme/widgets/pull/13" 2

FAKE_OWNED_SLEEP=5
CHECK_PR_OUTPUT_OWNED_TIMEOUT=1
export FAKE_OWNED_SLEEP CHECK_PR_OUTPUT_OWNED_TIMEOUT
owned_case "a lookup that does not answer in time" 0 "$URL1" 2
unset FAKE_OWNED_SLEEP CHECK_PR_OUTPUT_OWNED_TIMEOUT

FAKE_OWNED_RC=0
FAKE_OWNED_OUT=$URL1
# shellcheck disable=SC2086
run --owned-pr $OWNED_ARGS --session execute-t --take-over
expect_rc "--owned-pr: --take-over is refused" 2

# --- which held-own.sh runs ----------------------------------------------------
#
# Without the test variable, the script runs the execute skill's
# held/held-own.sh beside it, even with another held-own.sh on PATH. A copy of the script in a
# fake plugin tree, whose execute skill holds a second stand-in recording under
# its own name, shows which one answered.
PLUG="$WORKDIR/plugin"
mkdir -p "$PLUG/skills/work-on/scripts" "$PLUG/skills/execute/scripts/held" "$PLUG/scripts"
cp "$CHECK" "$PLUG/skills/work-on/scripts/"
cp -R "$SCRIPT_DIR/../../../scripts/lib" "$PLUG/scripts/"
cp "$SCRIPT_DIR/../../../scripts/rule-registry.sh" "$PLUG/scripts/"
cat > "$PLUG/skills/execute/scripts/held/held-own.sh" <<'EOF'
#!/usr/bin/env bash
. "$LOG/../bin/record.sh" owned-execute "$@"
printf '%s\n' "$FAKE_OWNED_OUT"
exit 0
EOF
chmod +x "$PLUG/skills/execute/scripts/held/held-own.sh"
rm -rf "$LOG/owned" "$LOG/owned-execute"
FAKE_OWNED_OUT=$URL1
OUT=$(env -u CHECK_PR_OUTPUT_OWNED_PR "$PLUG/skills/work-on/scripts/check-pr-output.sh" --owned-pr --repo acme/widgets 2>/dev/null)
RC=$?
if [ "$RC" -eq 0 ] && [ -f "$LOG/owned-execute/argc" ] && [ ! -e "$LOG/owned" ]; then
    pass "without CHECK_PR_OUTPUT_OWNED_PR the execute skill's held-own.sh answers, not PATH's"
else
    fail "held-own.sh resolution: rc=$RC, execute copy ran: $([ -f "$LOG/owned-execute/argc" ] && echo yes || echo no), PATH copy ran: $([ -e "$LOG/owned" ] && echo yes || echo no)"
fi

# --- --pr-body: banned words (PB5, --writing-style) ----------------------------

PLUGIN_RULES="$(cd "$SCRIPT_DIR/../../writing-style" && pwd -P)/rules.yaml"
PB5_BODY='[PB5] writing-style banned word "leverage" on line 3 -- Prefer the plain verb. Most of these are longer ways to say use, help, or show.'
PB5_TITLE='[PB5] writing-style banned word "seamless" in the title -- These assert a quality instead of demonstrating it. Cut, or replace with the specific claim.'

# arg_after <tool> <flag>: the argument the stand-in received after <flag>.
arg_after() {
    local i=1 n
    n=$(cat "$LOG/$1/argc")
    while [ "$i" -lt "$n" ]; do
        if [ "$(cat "$LOG/$1/arg.$i")" = "$2" ]; then
            cat "$LOG/$1/arg.$((i + 1))"
            return 0
        fi
        i=$((i + 1))
    done
    return 1
}

FAKE_SHIRABE_RC=0
FAKE_SHIRABE_OUT='{"schema":"shirabe-pr-body/v1","outcome":"clean","findings":[]}'
run --pr-body
if [ "$RC" -eq 0 ] && [ "$(arg_after shirabe --writing-style)" = "$PLUGIN_RULES" ] \
    && [ "$(cat "$LOG/shirabe/arg.4")" = --pr-title ] && [ "$(cat "$LOG/shirabe/arg.6")" = --format ]; then
    pass "--pr-body: the validator gets --writing-style with this plugin's own rules.yaml, after the existing arguments"
else
    fail "--pr-body: --writing-style got [$(arg_after shirabe --writing-style)], want [$PLUGIN_RULES]"
fi

# Neither SHIRABE_RULES nor a rules.yaml where the gate runs changes the file
# the validator is told to load.
mkdir -p "$WORKDIR/repo/skills/writing-style"
printf 'words: []\n' > "$WORKDIR/repo/skills/writing-style/rules.yaml"
OUT=$(cd "$WORKDIR/repo" && SHIRABE_RULES=/dev/null "$CHECK" --pr-body 2>"$WORKDIR/stderr")
RC=$?
if [ "$RC" -eq 0 ] && [ "$(arg_after shirabe --writing-style)" = "$PLUGIN_RULES" ]; then
    pass "--pr-body: SHIRABE_RULES and a rules.yaml in the working directory don't change the rules passed"
else
    fail "--pr-body: with SHIRABE_RULES and a local rules.yaml, --writing-style got [$(arg_after shirabe --writing-style)]"
fi

# Each stand-in appends one line to its `calls` file per call.
rm -rf "$LOG/gh" "$LOG/shirabe"
run --pr-body
calls() { grep -c . "$LOG/$1/calls" 2>/dev/null || echo 0; }
if [ "$(calls gh)" -eq 1 ] && [ "$(calls shirabe)" -eq 1 ]; then
    pass "--pr-body: one gh pr view and one validator run per evaluation"
else
    fail "--pr-body: gh ran $(calls gh), shirabe ran $(calls shirabe) times"
fi

FAKE_SHIRABE_RC=2
FAKE_SHIRABE_OUT=$(msg_json "$PB5_BODY")
run --pr-body
expect_rc "--pr-body: a PB5 finding exits 1" 1
check_shape "--pr-body: PB5"
F=$(findings)
REF=$(printf '%s' "$F" | jq -r '.rule_ref')
WANT_REF=$("$SCRIPT_DIR/../../../scripts/rule-registry.sh" ref pr-body/banned-word)
SUMMARY=$("$SCRIPT_DIR/../../../scripts/rule-registry.sh" summary pr-body/banned-word)
if [ "$(finding_count)" -eq 1 ] && [ "$(printf '%s' "$F" | jq -r '.rule_id')" = pr-body/banned-word ] \
    && [ "$(printf '%s' "$F" | jq -r '.level')" = error ] && [ "$REF" = "$WANT_REF" ] \
    && [ "$(printf '%s' "$F" | jq -r '.message')" = "$SUMMARY: $PB5_BODY" ]; then
    pass "--pr-body: a [PB5] message is one pr-body/banned-word finding at level error, with the entry's summary and rule_ref"
else
    fail "--pr-body: PB5 finding [$F], want rule_ref [$WANT_REF]"
fi
case "$REF" in
    skills/writing-style/rules.yaml#L*) pass "--pr-body: pr-body/banned-word's rule_ref opens skills/writing-style/rules.yaml" ;;
    *) fail "--pr-body: pr-body/banned-word rule_ref [$REF]" ;;
esac

FAKE_SHIRABE_OUT=$(msg_json "$PB5_TITLE")
# shellcheck disable=SC2086
run --pr-body --owned $OWNED_ARGS
GOT=$(findings | jq -r '.rule_id' | tr '\n' ' ')
if [ "$RC" -eq 1 ] && [ "$GOT" = "pr-body/banned-word " ]; then
    pass "--pr-body --owned: a title-only PB5 finding is pr-body/banned-word, not pr-body/conventional-title"
else
    fail "--pr-body --owned: title PB5 rc $RC, rules [$GOT]"
fi

FAKE_SHIRABE_OUT=$(msg_json "$PB2" "$PB5_BODY")
run --pr-body
GOT=$(findings | jq -r '.rule_id' | tr '\n' ' ')
if [ "$RC" -eq 1 ] && [ "$GOT" = "pr-body/one-separator pr-body/banned-word " ]; then
    pass "--pr-body: PB2 and PB5 together print both findings and exit 1"
else
    fail "--pr-body: PB2+PB5 rc $RC, rules [$GOT]"
fi

# A validator exit 1 for any reason but the flag holds the gate, without the
# upgrade wording.
FAKE_SHIRABE_RC=1
FAKE_SHIRABE_OUT=''
run --pr-body
if [ "$RC" -eq 2 ] && [ "$(findings | jq -r '.rule_id')" = pr-body/read-failed ] && ! grep -q 'predates' "$WORKDIR/stderr"; then
    pass "--pr-body: a validator exit 1 for another reason holds the gate (2) with pr-body/read-failed and without the upgrade message"
else
    fail "--pr-body: validator exit 1: rc $RC, stderr $(cat "$WORKDIR/stderr")"
fi

# An installed shirabe older than --writing-style: clap rejects the flag (exit
# 1, its usage hint on the last stderr line), and the gate holds and says to
# upgrade. That validator lives in its own directory, put ahead of $BIN for
# this one run, so the suite's stand-in is never rewritten. The message is the
# one clap prints today; the gate matches on it, so a clap upgrade that
# rewords it would show up here first.
OLDSH="$WORKDIR/oldsh"
mkdir -p "$OLDSH"
cat > "$OLDSH/shirabe" <<'EOF'
#!/usr/bin/env bash
echo "error: unexpected argument '--writing-style' found" >&2
echo "" >&2
echo "For more information, try '--help'." >&2
exit 1
EOF
chmod +x "$OLDSH/shirabe"
OUT=$(PATH="$OLDSH:$PATH" "$CHECK" --pr-body 2>"$WORKDIR/stderr")
RC=$?
if [ "$RC" -eq 2 ] && [ "$(findings | jq -r '.rule_id')" = pr-body/read-failed ] \
    && grep -q 'predates the PR writing-style check' "$WORKDIR/stderr"; then
    pass "--pr-body: a shirabe that rejects --writing-style holds the gate (2) with pr-body/read-failed and names the upgrade"
else
    fail "--pr-body: old shirabe: rc $RC, stderr $(cat "$WORKDIR/stderr")"
fi

# No shirabe on PATH at all.
NOSH="$WORKDIR/nosh"
mkdir -p "$NOSH"
for t in gh record.sh held-own.sh; do cp "$BIN/$t" "$NOSH/"; done
for t in jq bash cat sed grep awk mktemp rm tail wc tr cut head dirname printf mkdir cp git; do
    p=$(command -v "$t" 2>/dev/null) && ln -sf "$p" "$NOSH/$t"
done
OUT=$(PATH="$NOSH" "$CHECK" --pr-body 2>"$WORKDIR/stderr")
RC=$?
if [ "$RC" -eq 2 ] && [ "$(finding_count)" -eq 0 ]; then
    pass "--pr-body: no shirabe on PATH holds the gate (2) with no finding"
else
    fail "--pr-body: without shirabe: rc $RC, stdout $OUT"
fi

# This plugin's rules.yaml missing from an installed-style copy: the gate
# holds with no finding (the control is the unaltered copy deciding).
NORULES="$WORKDIR/norules"
rf_test_copy_plugin "$NORULES"
FAKE_SHIRABE_RC=0
FAKE_SHIRABE_OUT='{"schema":"shirabe-pr-body/v1","outcome":"clean","findings":[]}'
OUT=$(SHIRABE_FINDINGS_LOG="" "$NORULES/skills/work-on/scripts/check-pr-output.sh" --pr-body 2>"$WORKDIR/stderr")
RC_CONTROL=$?
rm -f "$NORULES/skills/writing-style/rules.yaml"
OUT=$(SHIRABE_FINDINGS_LOG="" "$NORULES/skills/work-on/scripts/check-pr-output.sh" --pr-body 2>"$WORKDIR/stderr")
RC=$?
if [ "$RC_CONTROL" -eq 0 ] && [ "$RC" -eq 2 ] && [ "$(finding_count)" -eq 0 ]; then
    pass "--pr-body: a plugin copy without its rules.yaml holds the gate (2) with no finding"
else
    fail "--pr-body: missing rules.yaml: control rc $RC_CONTROL, rc $RC, stderr $(cat "$WORKDIR/stderr")"
fi
rf_test_drop_plugin "$NORULES"

# --- --pr-body against a real validator -----------------------------------------
#
# The stand-in can't show that the real messages carry the prefix the gate
# maps on, or that a broken rules file stops the real validator.

real_ok=0
if [ -n "$REAL_SHIRABE" ] && [ -x "$REAL_SHIRABE" ] \
    && grep -q -- '--writing-style' <<<"$("$REAL_SHIRABE" validate --help 2>/dev/null)"; then
    real_ok=1
fi
if [ "$real_ok" -eq 0 ]; then
    if [ "${CHECK_PR_OUTPUT_REQUIRE_SHIRABE:-0}" = 1 ]; then
        fail "real validator: no shirabe with --writing-style (got [${REAL_SHIRABE:-none}])"
    else
        echo "SKIP: real-validator cases (no shirabe with --writing-style; set CHECK_PR_OUTPUT_REAL_SHIRABE)"
    fi
else
    REALBIN="$WORKDIR/realbin"
    mkdir -p "$REALBIN" "$WORKDIR/realcwd"
    ln -sf "$REAL_SHIRABE" "$REALBIN/shirabe"
    real_run() { # <plugin root> [args...]: run that plugin's gate with the real validator
        local root=$1
        shift
        OUT=$(cd "$WORKDIR/realcwd" && PATH="$REALBIN:$PATH" "$root/skills/work-on/scripts/check-pr-output.sh" "$@" 2>"$WORKDIR/stderr")
        RC=$?
    }
    PLUGIN_ROOT_HERE=$(cd "$SCRIPT_DIR/../../.." && pwd -P)

    FAKE_GH_BRANCH_JSON=$(pr_json "feat: a plain title" "Part one.

We will leverage the cache.

---

Part two.")
    real_run "$PLUGIN_ROOT_HERE" --pr-body
    F=$(findings)
    if [ "$RC" -eq 1 ] && [ "$(finding_count)" -eq 1 ] \
        && [ "$(printf '%s' "$F" | jq -r '.rule_id')" = pr-body/banned-word ] \
        && [ "$(printf '%s' "$F" | jq -r '.rule_ref')" = "$WANT_REF" ] \
        && grep -qF -- "$SUMMARY: [PB5] writing-style banned word \"leverage\" on line 3 -- Prefer the plain verb." <<<"$(jq -r '.message' <<<"$F")"; then
        pass "real validator: body line 3's leverage is one pr-body/banned-word finding with the summary, line, guidance and rule_ref"
    else
        fail "real validator: line-3 case rc $RC, findings [$F], stderr $(cat "$WORKDIR/stderr")"
    fi

    MANY=""
    i=0
    while [ "$i" -lt 60 ]; do MANY="$MANY
leverage
"; i=$((i + 1)); done
    FAKE_GH_BRANCH_JSON=$(pr_json "feat: a plain title" "Part one.
$MANY
---

Part two.")
    real_run "$PLUGIN_ROOT_HERE" --pr-body
    N=$(findings | jq -r 'select(.rule_id == "pr-body/banned-word") | .message' | grep -c 'truncated at 50')
    if [ "$RC" -eq 1 ] && [ "$(finding_count)" -eq 51 ] && [ "$N" -eq 1 ]; then
        pass "real validator: 60 occurrences give 50 findings and one truncation finding, all pr-body/banned-word"
    else
        fail "real validator: truncation rc $RC, $(finding_count) findings, $N truncation"
    fi

    # Broken copies of this plugin's rules.yaml: the anchors the registry reads
    # stay, so the rule still resolves and the validator is what refuses.
    BROKEN="$WORKDIR/broken"
    rf_test_copy_plugin "$BROKEN"
    FAKE_GH_BRANCH_JSON=$(pr_json "feat: a plain title" "We will leverage it.

---

Part two.")
    # The copy's findings carry the copy's refs, so they stay out of the
    # suite's findings log.
    SAVED_FINDINGS_LOG=$SHIRABE_FINDINGS_LOG
    SHIRABE_FINDINGS_LOG=""
    printf '%s\n' '# Banned words, grouped by the category the guidance uses.' 'words: [unclosed' '# - Moreover' \
        > "$BROKEN/skills/writing-style/rules.yaml"
    real_run "$BROKEN" --pr-body
    if [ "$RC" -eq 2 ] && [ "$(findings | jq -r '.rule_id')" = pr-body/read-failed ]; then
        pass "real validator: invalid YAML in the plugin's rules.yaml holds the gate (2) with pr-body/read-failed"
    else
        fail "real validator: invalid rules rc $RC, stdout $OUT"
    fi
    printf '%s\n' '# Banned words, grouped by the category the guidance uses.' 'words: []' '# - Moreover' \
        > "$BROKEN/skills/writing-style/rules.yaml"
    real_run "$BROKEN" --pr-body
    if [ "$RC" -eq 2 ] && [ "$(findings | jq -r '.rule_id')" = pr-body/read-failed ]; then
        pass "real validator: an emptied words: block holds the gate (2) with pr-body/read-failed"
    else
        fail "real validator: empty rules rc $RC, stdout $OUT"
    fi
    SHIRABE_FINDINGS_LOG=$SAVED_FINDINGS_LOG
    rf_test_drop_plugin "$BROKEN"
fi

# --- --deferral-record: the verification deferral in the body (#1012) -----------

DREASON="host is in a measurement window until 02:40Z"
FAKE_GH_RC=0
export FAKE_GH_RC

# The body holds the deferral only in a repository that opts in to workflow
# content; everything from here to the rule registry runs in one, then the
# default is pinned at the end of the section.
SUITE_PWD=$PWD
mkdir -p "$WORKDIR/include-repo" "$WORKDIR/omit-repo"
printf '# A repo\n\n## PR Workflow Content: include\n' > "$WORKDIR/include-repo/CLAUDE.md"
printf '# A repo\n' > "$WORKDIR/omit-repo/CLAUDE.md"
cd "$WORKDIR/include-repo" || exit 2
deferral_body() {
    # deferral_body <local line> <reason line> <record line>
    pr_json "feat: a deferred change" "A change.

---

## Verification

$1
$2
$3

Fixes #12"
}

FAKE_GH_BRANCH_JSON=$(deferral_body "Local verification did not run: it was deferred to hosted CI." \
    "Reason: $DREASON" "Hosted CI is the build of record for this change.")
run --deferral-record --reason "$DREASON"
if [ "$RC" -eq 0 ] && [ -z "$(findings)" ]; then
    pass "--deferral-record: a body with all three parts passes, with no finding"
else
    fail "--deferral-record: complete body rc $RC, stdout [$OUT]"
fi
if [ "$(cat "$LOG/gh/arg.1" "$LOG/gh/arg.2" "$LOG/gh/arg.3" "$LOG/gh/arg.4" 2>/dev/null | tr -d '\n')" = "prview--jsonbody" ] \
    && [ "$(cat "$LOG/gh/argc")" = 4 ]; then
    pass "--deferral-record: reads the checked-out branch's body with gh pr view --json body"
else
    fail "--deferral-record: gh was called with $(cat "$LOG/gh/argc" 2>/dev/null) argument(s)"
fi

FAKE_GH_BRANCH_JSON=$(deferral_body "LOCAL VERIFICATION DID NOT RUN." \
    "Reason: $DREASON" "hosted ci is the build of record.")
run --deferral-record --reason "$DREASON"
[ "$RC" -eq 0 ] && pass "--deferral-record: the two phrases match without regard to case" \
    || fail "--deferral-record: case-folded phrases rc $RC"

FAKE_GH_BRANCH_JSON=$(deferral_body "Local verification did not run: it was deferred to hosted CI." \
    "Reason: the host was busy" "Hosted CI is the build of record for this change.")
run --deferral-record --reason "$DREASON"
if [ "$RC" -eq 1 ] && [ -z "$(findings)" ] \
    && grep -qF "no line reading exactly: Reason: $DREASON" "$WORKDIR/stderr"; then
    pass "--deferral-record: a body with another reason fails (1), naming the line it wants, with no finding"
else
    fail "--deferral-record: wrong reason rc $RC, stdout [$OUT], stderr [$(cat "$WORKDIR/stderr")]"
fi

# A reason is a whole `Reason: <reason>` line (#1053). Each short reason below
# is inside the required "hosted CI is the build of record" phrase, so a
# substring match would pass a body that never records it.
for short in CI hosted build "hosted CI" "build of record"; do
    FAKE_GH_BRANCH_JSON=$(deferral_body "Local verification did not run: it was deferred to hosted CI." \
        "Reason: the host was busy" "Hosted CI is the build of record for this change.")
    run --deferral-record --reason "$short"
    if [ "$RC" -eq 1 ] && grep -qF "no line reading exactly: Reason: $short" "$WORKDIR/stderr"; then
        pass "--deferral-record: reason [$short], found only inside the build-of-record phrase, fails (1)"
    else
        fail "--deferral-record: reason [$short] inside the phrase rc $RC, stderr [$(cat "$WORKDIR/stderr")]"
    fi
done

FAKE_GH_BRANCH_JSON=$(deferral_body "Local verification did not run: it was deferred to hosted CI." \
    "Reason: CI" "Hosted CI is the build of record for this change.")
run --deferral-record --reason CI
[ "$RC" -eq 0 ] && pass "--deferral-record: a short reason on its own Reason: line passes" \
    || fail "--deferral-record: short reason on its line rc $RC, stderr [$(cat "$WORKDIR/stderr")]"

FAKE_GH_BRANCH_JSON=$(deferral_body "Local verification did not run: it was deferred to hosted CI." \
    "The $DREASON, so nothing ran here." "Hosted CI is the build of record for this change.")
run --deferral-record --reason "$DREASON"
[ "$RC" -eq 1 ] && pass "--deferral-record: the reason in prose, with no Reason: line, fails (1)" \
    || fail "--deferral-record: reason in prose rc $RC"

for shape in "- Reason: $DREASON" "Reason:  $DREASON" "reason: $DREASON" "Reason: $DREASON." \
    " Reason: $DREASON" "**Reason:** $DREASON" "> Reason: $DREASON"; do
    FAKE_GH_BRANCH_JSON=$(deferral_body "Local verification did not run: it was deferred to hosted CI." \
        "$shape" "Hosted CI is the build of record for this change.")
    run --deferral-record --reason "$DREASON"
    [ "$RC" -eq 1 ] && pass "--deferral-record: a line [$shape] is not the Reason: line (1)" \
        || fail "--deferral-record: line [$shape] rc $RC"
done

# One reason that starts another: the longer one's line must not satisfy the
# shorter, in either order of the --reason flags.
PREFIX="runner pool is down"
LONGER="runner pool is down until Monday"
FAKE_GH_BRANCH_JSON=$(deferral_body "Local verification did not run: it was deferred to hosted CI." \
    "Reason: $LONGER" "Hosted CI is the build of record for this change.")
run --deferral-record --reason "$PREFIX" --reason "$LONGER"
if [ "$RC" -eq 1 ] && grep -qxF "check-pr-output: the PR body has no line reading exactly: Reason: $PREFIX" "$WORKDIR/stderr" \
    && ! grep -qF "exactly: Reason: $LONGER" "$WORKDIR/stderr"; then
    pass "--deferral-record: a reason that starts a longer one isn't satisfied by the longer one's line (1)"
else
    fail "--deferral-record: prefix reason rc $RC, stderr [$(cat "$WORKDIR/stderr")]"
fi
run --deferral-record --reason "$LONGER" --reason "$PREFIX"
[ "$RC" -eq 1 ] && pass "--deferral-record: the same, with the longer reason given first (1)" \
    || fail "--deferral-record: prefix reason, longer first, rc $RC"
FAKE_GH_BRANCH_JSON=$(deferral_body "Local verification did not run: it was deferred to hosted CI." \
    "Reason: $PREFIX" "Hosted CI is the build of record for this change.")
run --deferral-record --reason "$LONGER"
[ "$RC" -eq 1 ] && pass "--deferral-record: the shorter reason's line doesn't satisfy the longer reason (1)" \
    || fail "--deferral-record: longer reason against the shorter line rc $RC"
FAKE_GH_BRANCH_JSON=$(deferral_body "Local verification did not run: it was deferred to hosted CI." \
    "Reason: $PREFIX
Reason: $LONGER
Reason: CI" "Hosted CI is the build of record for this change.")
run --deferral-record --reason "$PREFIX" --reason "$LONGER" --reason CI
[ "$RC" -eq 0 ] && pass "--deferral-record: three reasons, a prefix pair among them, each on its own Reason: line, pass" \
    || fail "--deferral-record: three reason lines rc $RC, stderr [$(cat "$WORKDIR/stderr")]"

# A body edited on GitHub's web form comes back with CRLF line ends.
CR=$(printf '\r')
FAKE_GH_BRANCH_JSON=$(pr_json "feat: a deferred change" "A change.$CR
$CR
---$CR
$CR
## Verification$CR
$CR
Local verification did not run: it was deferred to hosted CI.$CR
Reason: $DREASON$CR
Hosted CI is the build of record for this change.$CR
$CR
Fixes #12")
run --deferral-record --reason "$DREASON"
[ "$RC" -eq 0 ] && pass "--deferral-record: a CRLF body with the Reason: line passes" \
    || fail "--deferral-record: CRLF body rc $RC, stderr [$(cat "$WORKDIR/stderr")]"
FAKE_GH_BRANCH_JSON=$(pr_json "feat: a deferred change" "Local verification did not run.$CR
Reason: the host was busy$CR
Hosted CI is the build of record.$CR")
run --deferral-record --reason "$DREASON"
[ "$RC" -eq 1 ] && pass "--deferral-record: a CRLF body without the Reason: line still fails (1)" \
    || fail "--deferral-record: CRLF body, wrong reason, rc $RC"

# GitHub renders a lone CR as a line break, so a CR inside what looks like
# the Reason line splits it: none of these bodies shows `Reason: foo`.
for split in "Reason: fo${CR}o" "Rea${CR}son: foo" "Reason: ${CR}foo"; do
    FAKE_GH_BRANCH_JSON=$(deferral_body "Local verification did not run: it was deferred to hosted CI." \
        "$split" "Hosted CI is the build of record for this change.")
    run --deferral-record --reason foo
    [ "$RC" -eq 1 ] && pass "--deferral-record: a lone CR splitting the Reason line fails (1) [$(printf '%s' "$split" | tr '\r' '^')]" \
        || fail "--deferral-record: lone CR split [$(printf '%s' "$split" | tr '\r' '^')] rc $RC"
done
# ... and a lone CR before a real Reason line is a line break before it.
FAKE_GH_BRANCH_JSON=$(deferral_body "Local verification did not run: it was deferred to hosted CI." \
    "Notes.${CR}Reason: foo" "Hosted CI is the build of record for this change.")
run --deferral-record --reason foo
[ "$RC" -eq 0 ] && pass "--deferral-record: a Reason line after a lone CR is its own line and passes" \
    || fail "--deferral-record: Reason line after a lone CR rc $RC, stderr [$(cat "$WORKDIR/stderr")]"

FAKE_GH_BRANCH_JSON=$(deferral_body "Local verification did not run: it was deferred to hosted CI." \
    "Reason: $DREASON" "CI will run on the pull request.")
run --deferral-record --reason "$DREASON"
if [ "$RC" -eq 1 ] && grep -q 'build of record' "$WORKDIR/stderr"; then
    pass "--deferral-record: a body that doesn't name hosted CI as the build of record fails (1)"
else
    fail "--deferral-record: no build-of-record line rc $RC, stderr [$(cat "$WORKDIR/stderr")]"
fi

FAKE_GH_BRANCH_JSON=$(deferral_body "Tests were skipped." \
    "Reason: $DREASON" "Hosted CI is the build of record for this change.")
run --deferral-record --reason "$DREASON"
if [ "$RC" -eq 1 ] && grep -q 'local verification did not run' "$WORKDIR/stderr"; then
    pass "--deferral-record: a body that doesn't say local verification did not run fails (1)"
else
    fail "--deferral-record: no local line rc $RC, stderr [$(cat "$WORKDIR/stderr")]"
fi

FAKE_GH_BRANCH_JSON=$(pr_json "feat: a plain change" "A change.

---

Fixes #12")
run --deferral-record --reason "$DREASON"
[ "$RC" -eq 1 ] && pass "--deferral-record: a body with no Verification section fails (1)" \
    || fail "--deferral-record: no section rc $RC"

run --deferral-record --reason ""
[ "$RC" -eq 2 ] && pass "--deferral-record: an empty reason can't be decided (2)" \
    || fail "--deferral-record: empty reason rc $RC"
run --deferral-record
[ "$RC" -eq 2 ] && pass "--deferral-record: no --reason is a usage error (2)" \
    || fail "--deferral-record: no --reason rc $RC"
run --deferral-record --because "$DREASON"
[ "$RC" -eq 2 ] && pass "--deferral-record: an unknown flag is a usage error (2)" \
    || fail "--deferral-record: unknown flag rc $RC"

FAKE_GH_RC=1
run --deferral-record --reason "$DREASON"
[ "$RC" -eq 2 ] && pass "--deferral-record: a failed gh read can't be decided (2)" \
    || fail "--deferral-record: gh failure rc $RC"
FAKE_GH_RC=0

# --- --deferral-record with several reasons and --owned (/execute's shared PR, #1017)

DREASON2="CI only while the runner pool is down"
FAKE_GH_OWNED_JSON=$(pr_json "feat: a shared change" "A change.

---

## Verification

Local verification did not run: it was deferred to hosted CI.
Reason: $DREASON
Reason: $DREASON2
Hosted CI is the build of record for this change.")
FAKE_GH_BRANCH_JSON=$(pr_json "feat: the branch PR" "Branch body.

---

Context.")
export FAKE_OWNED_OUT FAKE_OWNED_RC
FAKE_OWNED_OUT="$URL1"
FAKE_OWNED_RC=0

# shellcheck disable=SC2086
run --deferral-record --reason "$DREASON" --reason "$DREASON2" --owned $OWNED_ARGS
if [ "$RC" -eq 0 ] && [ "$(cat "$LOG/gh/arg.3" 2>/dev/null)" = "$URL1" ]; then
    pass "--deferral-record --owned: reads the owned PR's body and passes with both reasons"
else
    fail "--deferral-record --owned: two reasons rc $RC, gh arg 3 [$(cat "$LOG/gh/arg.3" 2>/dev/null)], stderr [$(cat "$WORKDIR/stderr")]"
fi
if [ "$(cat "$LOG/owned/arg.1" "$LOG/owned/arg.2" 2>/dev/null | tr -d '\n')" = "--repoacme/widgets" ]; then
    pass "--deferral-record --owned: hands the arguments after --owned to held-own.sh"
else
    fail "--deferral-record --owned: held-own.sh got [$(cat "$LOG/owned/arg.1" "$LOG/owned/arg.2" 2>/dev/null)]"
fi

# shellcheck disable=SC2086
run --deferral-record --reason "$DREASON" --reason "a reason no child gave" --owned $OWNED_ARGS
if [ "$RC" -eq 1 ] && grep -qF 'exactly: Reason: a reason no child gave' "$WORKDIR/stderr" \
    && ! grep -qF "exactly: Reason: $DREASON" "$WORKDIR/stderr"; then
    pass "--deferral-record: a second reason the body lacks fails (1), naming only that reason"
else
    fail "--deferral-record: missing second reason rc $RC, stderr [$(cat "$WORKDIR/stderr")]"
fi

run --deferral-record --reason "$DREASON" --reason "$DREASON2"
[ "$RC" -eq 1 ] && pass "--deferral-record without --owned reads the checked-out branch's PR, not the owned one (1)" \
    || fail "--deferral-record without --owned: rc $RC"

FAKE_OWNED_RC=3
FAKE_OWNED_OUT=""
# shellcheck disable=SC2086
run --deferral-record --reason "$DREASON" --owned $OWNED_ARGS
[ "$RC" -eq 2 ] && pass "--deferral-record --owned: no single owned PR can't be decided (2)" \
    || fail "--deferral-record --owned: lookup 3 rc $RC"
FAKE_OWNED_RC=0
FAKE_OWNED_OUT="$URL1"

run --deferral-record --reason "$DREASON" --owned
[ "$RC" -eq 2 ] && pass "--deferral-record: --owned with no arguments is a usage error (2)" \
    || fail "--deferral-record: bare --owned rc $RC"
run --deferral-record --reason "$DREASON" --reason
[ "$RC" -eq 2 ] && pass "--deferral-record: a --reason with no value is a usage error (2)" \
    || fail "--deferral-record: dangling --reason rc $RC"
run --deferral-record --reason "$DREASON" --reason ""
[ "$RC" -eq 2 ] && pass "--deferral-record: an empty second reason can't be decided (2)" \
    || fail "--deferral-record: empty second reason rc $RC"
# grep -F would read a reason with a newline as two patterns, either of which
# would do, so a reason must be one line.
# shellcheck disable=SC2086
run --deferral-record --reason "a reason no child gave
Hosted CI is the build of record for this change." --owned $OWNED_ARGS
[ "$RC" -eq 2 ] && pass "--deferral-record: a reason over two lines can't be decided (2)" \
    || fail "--deferral-record: two-line reason rc $RC"
# shellcheck disable=SC2086
run --deferral-record --reason "$DREASON$(printf '\r')" --owned $OWNED_ARGS
[ "$RC" -eq 2 ] && pass "--deferral-record: a reason with a carriage return can't be decided (2)" \
    || fail "--deferral-record: reason with a CR rc $RC"
for blank in " " "   " "$(printf '\t')"; do
    # shellcheck disable=SC2086
    run --deferral-record --reason "$blank" --owned $OWNED_ARGS
    [ "$RC" -eq 2 ] && pass "--deferral-record: a reason of spaces alone can't be decided (2)" \
        || fail "--deferral-record: blank reason [$blank] rc $RC"
done
# shellcheck disable=SC2086
run --deferral-record --owned $OWNED_ARGS
[ "$RC" -eq 2 ] && pass "--deferral-record: --owned with no --reason is a usage error (2)" \
    || fail "--deferral-record: --owned without a reason rc $RC"

# --- --deferral-record --public-reason: a public wording in place of the reasons (#1537)

PREASON="The change was verified by the hosted CI run on this pull request."
public_body() {
    # public_body <local line> <reason lines> <record line>: an owned PR's body.
    pr_json "feat: a deferred node change" "A change.

---

## Verification

$1
$2
$3"
}
FAKE_GH_OWNED_JSON=$(public_body "Local verification did not run: it was deferred to hosted CI." \
    "Reason: $PREASON" "Hosted CI is the build of record for this change.")
# shellcheck disable=SC2086
run --deferral-record --reason "$DREASON" --reason "$DREASON2" --public-reason "$PREASON" --body --owned $OWNED_ARGS
[ "$RC" -eq 0 ] && pass "--deferral-record --public-reason: the public wording's line stands in for the verbatim ones (0)" \
    || fail "--deferral-record --public-reason: public line rc $RC, stderr [$(cat "$WORKDIR/stderr")]"
# shellcheck disable=SC2086
run --deferral-record --reason "$DREASON" --reason "$DREASON2" --body --owned $OWNED_ARGS
[ "$RC" -eq 1 ] && pass "--deferral-record: without --public-reason the public wording's line is not enough (1)" \
    || fail "--deferral-record: public line without the flag rc $RC"

FAKE_GH_OWNED_JSON=$(public_body "Local verification did not run: it was deferred to hosted CI." \
    "Reason: $DREASON
Reason: $DREASON2" "Hosted CI is the build of record for this change.")
# shellcheck disable=SC2086
run --deferral-record --reason "$DREASON" --reason "$DREASON2" --public-reason "$PREASON" --body --owned $OWNED_ARGS
[ "$RC" -eq 0 ] && pass "--deferral-record --public-reason: the verbatim lines still pass (0)" \
    || fail "--deferral-record --public-reason: verbatim lines rc $RC, stderr [$(cat "$WORKDIR/stderr")]"

FAKE_GH_OWNED_JSON=$(public_body "Local verification did not run: it was deferred to hosted CI." \
    "" "Hosted CI is the build of record for this change.")
# shellcheck disable=SC2086
run --deferral-record --reason "$DREASON" --public-reason "$PREASON" --body --owned $OWNED_ARGS
if [ "$RC" -eq 1 ] && grep -qF "public wording either: Reason: $PREASON" "$WORKDIR/stderr" \
    && grep -qF "exactly: Reason: $DREASON" "$WORKDIR/stderr"; then
    pass "--deferral-record --public-reason: a body with no Reason line fails (1), naming the verbatim and the public line"
else
    fail "--deferral-record --public-reason: no Reason line rc $RC, stderr [$(cat "$WORKDIR/stderr")]"
fi

FAKE_GH_OWNED_JSON=$(public_body "Tests were skipped." \
    "Reason: $PREASON" "Hosted CI is the build of record for this change.")
# shellcheck disable=SC2086
run --deferral-record --reason "$DREASON" --public-reason "$PREASON" --body --owned $OWNED_ARGS
if [ "$RC" -eq 1 ] && grep -qF 'local verification did not run' "$WORKDIR/stderr"; then
    pass "--deferral-record --public-reason: the public line doesn't excuse the local-verification line (1)"
else
    fail "--deferral-record --public-reason: no local line rc $RC, stderr [$(cat "$WORKDIR/stderr")]"
fi

FAKE_GH_OWNED_JSON=$(public_body "Local verification did not run: it was deferred to hosted CI." \
    "Reason: $PREASON Also, more." "Hosted CI is the build of record for this change.")
# shellcheck disable=SC2086
run --deferral-record --reason "$DREASON" --public-reason "$PREASON" --body --owned $OWNED_ARGS
[ "$RC" -eq 1 ] && pass "--deferral-record --public-reason: the wording only inside a longer line fails (1)" \
    || fail "--deferral-record --public-reason: wording inside a longer line rc $RC"

# shellcheck disable=SC2086
run --deferral-record --reason "$DREASON" --public-reason "" --body --owned $OWNED_ARGS
[ "$RC" -eq 2 ] && pass "--deferral-record: an empty --public-reason can't be decided (2)" \
    || fail "--deferral-record: empty --public-reason rc $RC"
# shellcheck disable=SC2086
run --deferral-record --reason "$DREASON" --public-reason "$PREASON
Hosted CI is the build of record for this change." --body --owned $OWNED_ARGS
[ "$RC" -eq 2 ] && pass "--deferral-record: a --public-reason over two lines can't be decided (2)" \
    || fail "--deferral-record: two-line --public-reason rc $RC"
for blank in " " "   " "$(printf '\t')"; do
    # shellcheck disable=SC2086
    run --deferral-record --reason "$DREASON" --public-reason "$blank" --body --owned $OWNED_ARGS
    [ "$RC" -eq 2 ] && pass "--deferral-record: a --public-reason of spaces alone can't be decided (2)" \
        || fail "--deferral-record: blank --public-reason [$blank] rc $RC"
done
run --deferral-record --reason "$DREASON" --public-reason
[ "$RC" -eq 2 ] && pass "--deferral-record: a --public-reason with no value is a usage error (2)" \
    || fail "--deferral-record: dangling --public-reason rc $RC"
run --deferral-record --public-reason "$PREASON" --reason "$DREASON"
[ "$RC" -eq 2 ] && pass "--deferral-record: --public-reason before the --reasons is a usage error (2)" \
    || fail "--deferral-record: --public-reason first rc $RC"

# --- workflow content: the default omits it, a repository opts in (#1114) ------

cd "$WORKDIR/omit-repo" || exit 2
rm -rf "$LOG/gh"
FAKE_GH_BRANCH_JSON=$(pr_json "feat: a deferred change" "A change.

---

Hosted CI verified this change.

Fixes #12")
run --deferral-record --reason "$DREASON"
expect_rc "--deferral-record, default: passes without the deferral in the body" 0
[ ! -e "$LOG/gh/calls" ] && pass "--deferral-record, default: reads nothing from GitHub" \
    || fail "--deferral-record, default: gh was called"
# shellcheck disable=SC2086
run --deferral-record --reason "$DREASON" --owned $OWNED_ARGS
expect_rc "--deferral-record --owned, default: passes too" 0
run --deferral-record
expect_rc "--deferral-record, default: still refuses a missing --reason (2)" 2

FAKE_SHIRABE_RC=0
FAKE_SHIRABE_OUT='{"schema":"shirabe-pr-body/v1","outcome":"clean","findings":[]}'
H40=0123456789abcdef0123456789abcdef01234567
WC_BODY="Reads the review round from the session.

---

## Review panel

| Seat | Model | Run | Verdict | Reviewed head |
|---|---|---|---|---|
| architect | sonnet | agent-1 | pass | $H40 |

Plan: docs/plans/PLAN-demo.md
Roadmap: docs/roadmaps/ROADMAP-demo.md
Implements docs/plans/PLAN-demo.md.

Fixes #12"
FAKE_GH_BRANCH_JSON=$(pr_json "feat: read the round" "$WC_BODY")
run --pr-body
expect_rc "--pr-body, default: workflow records in the body hold the gate (1)" 1
check_shape "--pr-body, default: workflow records"
[ "$(findings | jq -r 'select(.rule_id == "pr-body/workflow-content") | .rule_id' | grep -c .)" -eq 5 ] \
    && pass "--pr-body, default: the heading, the table, Plan:, Roadmap: and Implements are five findings" \
    || fail "--pr-body, default: workflow-content findings: $OUT"
WC_MESSAGES=$(findings | jq -r .message)
grep -qF 'a `## Review panel` heading (line 5)' <<<"$WC_MESSAGES" \
    && pass "--pr-body, default: a finding names the record and its line" \
    || fail "--pr-body, default: no line-numbered heading finding: $OUT"
FAKE_SHIRABE_RC=2
FAKE_SHIRABE_OUT=$(msg_json "$PB1")
run --pr-body
[ "$(findings | jq -r .rule_id | sort -u | tr '\n' ' ')" = "pr-body/conventional-title pr-body/workflow-content " ] \
    && pass "--pr-body, default: workflow findings print beside the validator's" \
    || fail "--pr-body, default: with a validator finding: $OUT"
FAKE_SHIRABE_RC=0
FAKE_SHIRABE_OUT='{"schema":"shirabe-pr-body/v1","outcome":"clean","findings":[]}'
FAKE_GH_BRANCH_JSON=$(pr_json "feat: read the round" "Reads the review round from the session.

---

The plan was to read the round from the review panel; the Plan file is gone.
A run implements docs/plans/PLAN-demo.md in prose here.

\`\`\`text
## Review panel
| Seat | Model | Run | Verdict | Reviewed head |
Plan: docs/plans/PLAN-demo.md
\`\`\`

Fixes #12")
run --pr-body
expect_rc "--pr-body, default: prose about plans and panels, and records inside a fence, pass" 0
[ "$(finding_count)" -eq 0 ] && pass "--pr-body, default: ... with no finding" || fail "--pr-body, default: fenced records: $OUT"

cd "$WORKDIR/include-repo" || exit 2
FAKE_GH_BRANCH_JSON=$(pr_json "feat: read the round" "$WC_BODY")
run --pr-body
expect_rc "--pr-body, include: today's workflow records pass" 0
[ "$(finding_count)" -eq 0 ] && pass "--pr-body, include: ... with no finding" || fail "--pr-body, include: $OUT"
cd "$SUITE_PWD" || exit 2

# --- --rerun-record: one re-run line per archived attempt ----------------------

# The koto stand-in, over $KOTO_STUB_STORE/<s>/<key>, logging each call:
# `koto context exists <s> <key>` exits 0 or 1 (printing nothing), `get`
# prints the key (1 when absent). KOTO_STUB_FAIL=exists or KOTO_STUB_FAIL=get
# makes that call fail with exit 3 and a line on stderr, the forced failure a
# failed read is. Anything else exits 9.
cat > "$BIN/koto" <<'EOF'
#!/bin/sh
[ "$1" = context ] || exit 9
echo "${2-} ${3-} ${4-}" >> "$KOTO_STUB_STORE/log"
case "${2-}" in
    exists)
        [ "${KOTO_STUB_FAIL:-}" != exists ] || { echo "koto: the session store is unreadable" >&2; exit 3; }
        [ -e "$KOTO_STUB_STORE/$3/$4" ] || exit 1
        ;;
    get)
        [ "${KOTO_STUB_FAIL:-}" != get ] || { echo "koto: the session store is unreadable" >&2; exit 3; }
        [ -e "$KOTO_STUB_STORE/$3/$4" ] || exit 1
        cat "$KOTO_STUB_STORE/$3/$4"
        ;;
    *) exit 9 ;;
esac
EOF
chmod +x "$BIN/koto"
export KOTO_STUB_STORE="$WORKDIR/kotostore"
mkdir -p "$KOTO_STUB_STORE"
: > "$KOTO_STUB_STORE/log"

RRH=fedcba9876543210fedcba9876543210fedcba98
RRH2=abcdef0123456789abcdef0123456789abcdef01
RRM=1111111111111111111111111111111111111111
RRREASON='flaky "net" test'
# rr_ledger_line <attempt> <head> <unit exit> [<e2e timed out: true|false>]:
# one ledger line, as run-verification.sh --archive writes it, with a failing
# or passing `unit` and a passing or timed-out `e2e`.
rr_ledger_line() {
    jq -cn --argjson n "$1" --arg h "$2" --arg m "$RRM" --argjson ux "$3" --argjson to "${4:-false}" \
        --arg r "$RRREASON" '{attempt: $n, folder: $n, head: $h, merge_base: $m, exit: 1, status: "done",
            reason: $r, archived_at: "2026-01-01T00:00:00Z",
            commands: [{id: "unit", exit_status: $ux, timed_out: false, duration_secs: 3, log: "attempts/\($n)/0-unit.log"},
                       {id: "e2e", exit_status: (if $to then null else 0 end), timed_out: $to, duration_secs: 9,
                        log: "attempts/\($n)/1-e2e.log"}]}'
}
# rr_store <session> <key> <value>: a context key in the stand-in's store.
rr_store() { mkdir -p "$KOTO_STUB_STORE/$1"; printf '%s\n' "$3" > "$KOTO_STUB_STORE/$1/$2"; }
# rr_result <session> <head> <status> <unit exit> <log folder>: a
# verification_results.json in the stand-in's store.
rr_result() {
    rr_store "$1" verification_results.json "$(jq -cn --arg h "$2" --arg m "$RRM" --arg st "$3" \
        --argjson ux "$4" --arg f "$5" '{schema: "shirabe-verification-result/v1", head: $h, merge_base: $m,
            status: $st, detail: "", commands: [{id: "unit", exit_status: $ux, timed_out: false,
            log: "/state/shirabe/verification/s/\($h)/attempts/\($f)/0-unit.log"}]}')"
}
# rr_body <line>...: a PR body whose Verification section holds the lines.
rr_body() {
    local l lines=""
    for l in "$@"; do lines="$lines$l
"; done
    pr_json "feat: a re-run change" "A change.

---

## Verification

Ran the verification map's commands.
$lines
Fixes #12"
}
RR_LINE1='Re-run attempt 1 at `fedcba9`: `unit` failed; reason `flaky "net" test`.'
# rr_case <label> <exit> <stderr text, or empty>: the last run's exit, and the
# text on its stderr.
rr_case() {
    if [ "$RC" -eq "$2" ] && { [ -z "$3" ] || grep -qF -- "$3" "$WORKDIR/stderr"; }; then
        pass "$1 ($RC)"
    else
        fail "$1: want exit $2 and [$3], got $RC; stderr [$(cat "$WORKDIR/stderr")]"
    fi
}
rr_no_gh() { # <label>: no gh call since the log was cleared
    [ ! -e "$LOG/gh/calls" ] && pass "$1: no gh call" || fail "$1: gh was called"
}
FAKE_GH_RC=0
FAKE_OWNED_OUT="$URL1"
FAKE_OWNED_RC=0

# No ledger: nothing is asked for, and GitHub isn't read.
rm -rf "$LOG/gh"
FAKE_GH_BRANCH_JSON=$(rr_body)
run --rerun-record --session s-none
rr_case "--rerun-record: no verification_attempts key (koto reports it missing) passes" 0 "nothing to record"
rr_no_gh "--rerun-record: no ledger"
grep -qF 'exists s-none verification_attempts' "$KOTO_STUB_STORE/log" \
    && pass "--rerun-record: the ledger is read with koto context exists" \
    || fail "--rerun-record: koto calls [$(cat "$KOTO_STUB_STORE/log")]"
rr_store s-empty verification_attempts ""
run --rerun-record --session s-empty
rr_case "--rerun-record: an empty ledger passes" 0 "nothing to record"

# A failed read is not a missing key.
rr_store s-one verification_attempts "$(rr_ledger_line 1 "$RRH" 1)"
rm -rf "$LOG/gh"
FAKE_GH_BRANCH_JSON=$(rr_body "$RR_LINE1")
export KOTO_STUB_FAIL=exists
run --rerun-record --session s-one
rr_case "--rerun-record: a failing koto context exists can't be decided" 2 \
    "could not read verification_attempts for session s-one from koto context; a failed read is not an empty ledger"
rr_no_gh "--rerun-record: a failed ledger read"
run --rerun-record --session s-none
rr_case "--rerun-record: a failed read of a session with no ledger is still a failed read" 2 \
    "a failed read is not an empty ledger"
KOTO_STUB_FAIL=get
run --rerun-record --session s-one
rr_case "--rerun-record: a failing koto context get can't be decided" 2 \
    "could not read verification_attempts for session s-one"
unset KOTO_STUB_FAIL
rr_store s-bad verification_attempts "not json"
run --rerun-record --session s-bad
rr_case "--rerun-record: a ledger line that doesn't parse can't be decided" 2 "is not a ledger line"

# One attempt: refused without its line, accepted with it.
FAKE_GH_BRANCH_JSON=$(rr_body)
run --rerun-record --session s-one
rr_case "--rerun-record: one attempt, no re-run line: refused, naming attempt 1 and its head" 1 \
    "no re-run line for attempt 1 at fedcba987654"
FAKE_GH_BRANCH_JSON=$(rr_body "$RR_LINE1")
run --rerun-record --session s-one
rr_case "--rerun-record: the same body with attempt 1's line passes" 0 "records every verification re-run"
if [ "$(cat "$LOG/gh/arg.1" "$LOG/gh/arg.2" "$LOG/gh/arg.3" "$LOG/gh/arg.4" 2>/dev/null | tr -d '\n')" = "prview--jsonbody" ]; then
    pass "--rerun-record: reads the checked-out branch's body with gh pr view --json body"
else
    fail "--rerun-record: gh was called with $(cat "$LOG/gh/argc" 2>/dev/null) argument(s)"
fi
FAKE_GH_BRANCH_JSON=$(rr_body "- re-run ATTEMPT 1 at \`fedcba9876543210\`: \`unit\` failed; reason \`flaky \"net\" test\`.")
run --rerun-record --session s-one
rr_case "--rerun-record: a list marker, any case and a longer head prefix pass" 0 ""
FAKE_GH_BRANCH_JSON=$(rr_body 'Re-run attempt 1 at `0123456`: `unit` failed; reason `flaky "net" test`.')
run --rerun-record --session s-one
rr_case "--rerun-record: a line naming another head is not attempt 1's" 1 "no re-run line for attempt 1 at fedcba987654"
FAKE_GH_BRANCH_JSON=$(rr_body 'Re-run attempt 12 at `fedcba9`: `unit` failed; reason `flaky "net" test`.')
run --rerun-record --session s-one
rr_case "--rerun-record: attempt 12's line is not attempt 1's" 1 "no re-run line for attempt 1"
FAKE_GH_BRANCH_JSON=$(pr_json "feat: a re-run change" "A change.

---

$RR_LINE1

## Verification

\`\`\`text
$RR_LINE1
\`\`\`

## Notes

$RR_LINE1")
run --rerun-record --session s-one
rr_case "--rerun-record: a line outside the Verification section or inside a fence doesn't count" 1 \
    "no re-run line for attempt 1"
FAKE_GH_BRANCH_JSON=$(jq -cn --arg b "$(printf 'A change.\r\n\r\n---\r\n\r\n### Verification\r\n\r\n%s\r\n' "$RR_LINE1")" '{body: $b}')
run --rerun-record --session s-one
rr_case "--rerun-record: a CRLF body under a ### Verification heading passes" 0 ""

# The failed and timed-out ids, and the reason, in code spans.
rr_store s-to verification_attempts "$(rr_ledger_line 1 "$RRH" 1 true)"
FAKE_GH_BRANCH_JSON=$(rr_body "$RR_LINE1")
run --rerun-record --session s-to
rr_case "--rerun-record: a timed-out command's id is asked for too" 1 "names no failed command e2e"
FAKE_GH_BRANCH_JSON=$(rr_body 'Re-run attempt 1 at `fedcba9`: `unit` failed, `e2e` timed out; reason `flaky "net" test`.')
run --rerun-record --session s-to
rr_case "--rerun-record: the failed and the timed-out id each in a code span pass" 0 ""
FAKE_GH_BRANCH_JSON=$(rr_body 'Re-run attempt 1 at `fedcba9`: unit failed; reason `flaky "net" test`.')
run --rerun-record --session s-one
rr_case "--rerun-record: a command id outside a code span is refused with its own message" 1 \
    "has command id unit outside a code span"
grep -qF "names no failed command" "$WORKDIR/stderr" \
    && fail "--rerun-record: an id outside a code span was also reported as missing" \
    || pass "--rerun-record: an id outside a code span isn't reported as missing"
FAKE_GH_BRANCH_JSON=$(rr_body 'Re-run attempt 1 at `fedcba9`: `unit` failed; reason flaky "net" test.')
run --rerun-record --session s-one
rr_case "--rerun-record: the reason outside a code span is refused with its own message" 1 \
    "has its reason outside a code span"
grep -qF "carries no reason" "$WORKDIR/stderr" \
    && fail "--rerun-record: a reason outside a code span was also reported as missing" \
    || pass "--rerun-record: a reason outside a code span isn't reported as missing"
FAKE_GH_BRANCH_JSON=$(rr_body 'Re-run attempt 1 at `fedcba9`: a test failed; reason `flaky "net" test`.')
run --rerun-record --session s-one
rr_case "--rerun-record: a line naming no failed command is refused" 1 "names no failed command unit"
FAKE_GH_BRANCH_JSON=$(rr_body 'Re-run attempt 1 at `fedcba9`: `unit` failed.')
run --rerun-record --session s-one
rr_case "--rerun-record: a line carrying no reason is refused" 1 "carries no reason"
rr_store s-spaced verification_attempts "$(rr_ledger_line 1 "$RRH" 1 | jq -c '.reason = "flaky   `net`\ttest "')"
FAKE_GH_BRANCH_JSON=$(rr_body 'Re-run attempt 1 at `fedcba9`: `unit` failed; reason `flaky net test`.')
run --rerun-record --session s-spaced
rr_case "--rerun-record: the reason is matched with backticks removed and whitespace collapsed" 0 ""

# No absolute path in a re-run line.
for path_text in 'log /var/log/x.log' 'see ~/x.log' 'log (/tmp/x.log)' 'log=/tmp/x' 'C:\logs\x.log'; do
    FAKE_GH_BRANCH_JSON=$(rr_body "Re-run attempt 1 at \`fedcba9\`: \`unit\` failed; reason \`flaky \"net\" test\`; $path_text.")
    run --rerun-record --session s-one
    rr_case "--rerun-record: a line holding an absolute path [$path_text] is refused" 1 \
        "holds an absolute path; log paths stay out of the PR body, which may be public"
done
FAKE_GH_BRANCH_JSON=$(rr_body 'Re-run attempt 1 at `fedcba9`: `unit` failed; reason `flaky "net" test`; logs in attempts/1/.')
run --rerun-record --session s-one
rr_case "--rerun-record: a relative path is not an absolute one" 0 ""

# The next attempt's result: from verification_results.json for the last
# archived attempt, and only when its head and merge-base match.
rr_result s-one "$RRH" done 0 2
FAKE_GH_BRANCH_JSON=$(rr_body "$RR_LINE1")
run --rerun-record --session s-one
rr_case "--rerun-record: verification_results.json at the head says attempt 2 passed, the line doesn't" 1 \
    "does not say what attempt 2 showed; add: attempt 2 passed"
FAKE_GH_BRANCH_JSON=$(rr_body 'Re-run attempt 1 at `fedcba9`: `unit` failed; reason `flaky "net" test`; attempt 2 passed.')
run --rerun-record --session s-one
rr_case "--rerun-record: ... and with attempt 2 passed in the line it passes" 0 ""
rr_result s-one "$RRH" done 1 2
FAKE_GH_BRANCH_JSON=$(rr_body 'Re-run attempt 1 at `fedcba9`: `unit` failed; reason `flaky "net" test`; attempt 2 passed.')
run --rerun-record --session s-one
rr_case "--rerun-record: a failing attempt 2 must be called failed" 1 "add: attempt 2 failed"
# A command skipped in the re-run (outcome skipped-no-signoff, exit_status
# null) is neither a pass nor a failure: the attempt passed beside it, and the
# line has to say both that it passed and which command it skipped. A failure
# beside a skip is still a failure, and in the archived attempt's own ledger
# line a skipped command isn't one of the failed ids.
rr_skip() { # <session> <unit exit>: rr_result's attempt 2 with a skipped command added
    rr_result "$1" "$RRH" done "$2" 2
    jq -c '.commands[0].outcome = (if .commands[0].exit_status == 0 then "passed" else "failed" end)
        | .commands += [{id: "signoff", exit_status: null, timed_out: false, outcome: "skipped-no-signoff", log: null}]' \
        "$KOTO_STUB_STORE/$1/verification_results.json" > "$WORKDIR/rr-skip.json" \
        && mv "$WORKDIR/rr-skip.json" "$KOTO_STUB_STORE/$1/verification_results.json"
}
RR_SKIP_HEAD='Re-run attempt 1 at `fedcba987654`: `unit` failed; reason `flaky "net" test`'
RR_SKIP_LINE="$RR_SKIP_HEAD"'; attempt 2 passed, `signoff` skipped.'
rr_store s-skip verification_attempts "$(rr_ledger_line 1 "$RRH" 1 \
    | jq -c '.commands += [{id: "signoff", exit_status: null, timed_out: false, duration_secs: 0, log: null}]')"
rr_skip s-skip 0
FAKE_GH_BRANCH_JSON=$(rr_body "$RR_SKIP_LINE")
run --rerun-record --session s-skip
rr_case "--rerun-record: a re-run that passed with a command skipped, and says both, passes" 0 "records every verification re-run"
FAKE_GH_BRANCH_JSON=$(rr_body "$RR_SKIP_HEAD; attempt 2 passed.")
run --rerun-record --session s-skip
rr_case "--rerun-record: a line that leaves out the skipped command is refused" 1 \
    'does not say attempt 2 skipped command signoff; add: `signoff` skipped'
FAKE_GH_BRANCH_JSON=$(rr_body "$RR_SKIP_HEAD"'; attempt 2 passed, `signoff` passed.')
run --rerun-record --session s-skip
rr_case "--rerun-record: a line that calls the skipped command passed is refused" 1 "does not say attempt 2 skipped command signoff"
FAKE_GH_BRANCH_JSON=$(rr_body)
run --rerun-record --session s-skip
rr_case "--rerun-record: a body that hides the failed attempt is refused, and told the whole line" 1 \
    'attempt 2 passed, `signoff` skipped.'
FAKE_GH_BRANCH_JSON=$(rr_body 'Re-run attempt 1 at `fedcba9`: reason `flaky "net" test`; attempt 2 passed, `signoff` skipped.')
run --rerun-record --session s-skip
rr_case "--rerun-record: a line that hides which command failed is refused beside a skip" 1 "names no failed command unit"
run --rerun-record --session s-skip --print
RR_SKIP_OUT=$OUT
[ "$RC" -eq 0 ] && [ "$RR_SKIP_OUT" = "$RR_SKIP_LINE" ] \
    && pass "--rerun-record: --print names the failed command as failed and the skipped one as skipped" \
    || fail "--rerun-record: --print with a skipped command: exit $RC, stdout [$RR_SKIP_OUT]"
# A unit the re-run didn't start because the commit changes its definition reads
# the same way in the line: the attempt passed beside it, and it is named.
RR_SKIP_STORED="$KOTO_STUB_STORE/s-skip/verification_results.json"
cp "$RR_SKIP_STORED" "$WORKDIR/rr-skip-kept.json"
jq -c '(.commands[] | select(.id == "signoff") | .outcome) = "definition-changed"' "$WORKDIR/rr-skip-kept.json" > "$RR_SKIP_STORED"
FAKE_GH_BRANCH_JSON=$(rr_body "$RR_SKIP_LINE")
run --rerun-record --session s-skip
rr_case "--rerun-record: a unit with a changed definition is named as skipped" 0 "records every verification re-run"
FAKE_GH_BRANCH_JSON=$(rr_body "$RR_SKIP_HEAD; attempt 2 passed.")
run --rerun-record --session s-skip
rr_case "--rerun-record: a line that leaves out the changed unit is refused" 1 "does not say attempt 2 skipped command signoff"
cp "$WORKDIR/rr-skip-kept.json" "$RR_SKIP_STORED"
# The recorded line reads back, and asks for the same parts.
FAKE_GH_BRANCH_JSON=$(rr_body "$RR_SKIP_LINE")
run --rerun-record --line "$RR_SKIP_LINE"
rr_case "--rerun-record: --line with a skipped command passes a body that carries it" 0 ""
FAKE_GH_BRANCH_JSON=$(rr_body "$RR_SKIP_HEAD; attempt 2 passed.")
run --rerun-record --line "$RR_SKIP_LINE"
rr_case "--rerun-record: --line with a skipped command refuses a body that leaves it out" 1 "does not say attempt 2 skipped command signoff"
FAKE_GH_BRANCH_JSON=$(rr_body "$RR_SKIP_HEAD"'; attempt 2 passed, `signoff` skipped, `signoff` passed.')
run --rerun-record --line "$RR_SKIP_LINE"
rr_case "--rerun-record: --line with a skipped command refuses a body that also calls it passed" 1 "calls command signoff passed"
# The command that failed is the one the re-run skipped: its skipped mention
# doesn't also stand for the failure.
rr_store s-skipself verification_attempts "$(rr_ledger_line 1 "$RRH" 1)"
rr_skip s-skipself 0
jq -c '.commands |= [.[1] | .id = "unit"]' "$KOTO_STUB_STORE/s-skipself/verification_results.json" > "$WORKDIR/rr-skip.json" \
    && mv "$WORKDIR/rr-skip.json" "$KOTO_STUB_STORE/s-skipself/verification_results.json"
FAKE_GH_BRANCH_JSON=$(rr_body 'Re-run attempt 1 at `fedcba9`: reason `flaky "net" test`; attempt 2 passed, `unit` skipped.')
run --rerun-record --session s-skipself
rr_case "--rerun-record: a skipped mention does not name the same command's failure" 1 "names no failed command unit"
FAKE_GH_BRANCH_JSON=$(rr_body "$RR_SKIP_HEAD"'; attempt 2 passed, `unit` skipped.')
run --rerun-record --session s-skipself
rr_case "--rerun-record: a command named as failed and then as skipped passes" 0 "records every verification re-run"
# A pass that didn't happen, claimed for the failed command or a skipped one.
# rr_claim <want> <text after "Re-run attempt 1 at `fedcba9`: "> <name> <needle>
rr_claim() {
    FAKE_GH_BRANCH_JSON=$(rr_body 'Re-run attempt 1 at `fedcba9`: '"$2")
    run --rerun-record --session s-skip
    rr_case "--rerun-record: $3" "$1" "$4"
}
RR_OK="records every verification re-run"
RR_R='reason `flaky "net" test`'
rr_skip s-skip 0
rr_claim 1 '`unit` passed; '"$RR_R"'; attempt 2 passed, `signoff` skipped.' \
    "a failed command called passed is refused" "names no failed command unit"
rr_claim 1 "$RR_R"'; attempt 2 passed, `unit` passed, `signoff` skipped.' \
    "a failed command named only by its later pass is refused" "names no failed command unit"
rr_claim 1 '`unit` failed; '"$RR_R"'; attempt 2 passed, `signoff` skipped, `signoff` passed.' \
    "a command called both skipped and passed is refused" "calls command signoff passed"
rr_claim 1 '`unit` failed; '"$RR_R"'; attempt 2 passed, `signoff` skipped, `signoff` passed in attempt 2.' \
    "a false pass before a second mention of the next attempt is refused" "calls command signoff passed"
rr_claim 1 '`unit` failed; attempt 2 passed, `signoff` PASSED, `signoff` skipped; '"$RR_R"', as attempt 2 shows.' \
    "a false pass is refused wherever the reason stands" "calls command signoff passed"
rr_claim 0 '`unit` failed; '"$RR_R"'; attempt 2 passed, `unit` passed, `signoff` skipped.' \
    "the failed command's real pass in the next attempt is accepted" "$RR_OK"
rr_claim 0 '`unit` failed; '"$RR_R"'; attempt 2 passed: `unit` passed in attempt 2, `signoff` skipped.' \
    "a real pass that names its attempt again is accepted" "$RR_OK"
rr_claim 0 '`unit` failed, `unit` passed in attempt 2; '"$RR_R"' (éééééééé); attempt 2 passed, `signoff` skipped.' \
    "a real pass said early, beside non-ASCII text, is accepted" "$RR_OK"
rr_skip s-skip 1
rr_claim 1 '`unit` failed; '"$RR_R"'; attempt 2 failed, `signoff` passed.' \
    "a skipped command called passed beside a failed re-run is refused" "calls command signoff passed"
rr_claim 1 '`unit` failed; '"$RR_R"'; attempt 2 failed, `unit` passed.' \
    "a command that failed twice called passed is refused" "calls command unit passed"
rr_claim 0 '`unit` failed; '"$RR_R"'; attempt 2 failed, `e2e` passed.' \
    "a command that did pass, named beside a failed re-run, is accepted" "$RR_OK"
rm -f "$KOTO_STUB_STORE/s-skip/verification_results.json"
rr_claim 0 '`unit` failed; '"$RR_R"'; attempt 2 passed, `unit` passed.' \
    "with no next result on record, a later pass is not judged" "$RR_OK"
rr_claim 1 '`unit` passed; '"$RR_R"'.' \
    "with no next result on record, the failure must still be named" "names no failed command unit"
rr_skip s-skip 1
FAKE_GH_BRANCH_JSON=$(rr_body "$RR_SKIP_LINE")
run --rerun-record --session s-skip
rr_case "--rerun-record: a pass claimed for a re-run that failed beside a skip is refused" 1 "add: attempt 2 failed"
rr_result s-one "$RRH2" done 0 2
FAKE_GH_BRANCH_JSON=$(rr_body "$RR_LINE1")
run --rerun-record --session s-one
rr_case "--rerun-record: verification_results.json for another head asks for no next result" 0 ""
rr_result s-one "$RRH" done 1 1
run --rerun-record --session s-one
rr_case "--rerun-record: verification_results.json that is the archived attempt's own asks for no next result" 0 ""
rm -f "$KOTO_STUB_STORE/s-one/verification_results.json"

# From the following ledger line at the same head and merge-base.
rr_store s-two verification_attempts "$(rr_ledger_line 1 "$RRH" 1)
$(rr_ledger_line 2 "$RRH" 1 true)"
rr_result s-two "$RRH" done 0 3
FAKE_GH_BRANCH_JSON=$(rr_body 'Re-run attempt 1 at `fedcba9`: `unit` failed; reason `flaky "net" test`; attempt 2 passed.' \
    'Re-run attempt 2 at `fedcba9`: `unit` failed, `e2e` timed out; reason `flaky "net" test`; attempt 3 passed.')
run --rerun-record --session s-two
rr_case "--rerun-record: the next result comes from the following ledger line (attempt 2 timed out)" 1 \
    "attempt 1 at fedcba987654 does not say what attempt 2 showed; add: attempt 2 timed out"
FAKE_GH_BRANCH_JSON=$(rr_body 'Re-run attempt 1 at `fedcba9`: `unit` failed; reason `flaky "net" test`; attempt 2 timed out.' \
    'Re-run attempt 2 at `fedcba9`: `unit` failed, `e2e` timed out; reason `flaky "net" test`; attempt 3 passed.')
run --rerun-record --session s-two
rr_case "--rerun-record: two attempts, each line with its next result, pass" 0 ""
FAKE_GH_BRANCH_JSON=$(rr_body 'Re-run attempt 1 at `fedcba9`: `unit` failed; reason `flaky "net" test`; attempt 2 timed out.')
run --rerun-record --session s-two
rr_case "--rerun-record: two attempts, attempt 2's line missing" 1 "no re-run line for attempt 2 at fedcba987654"

# Two sessions checked against one body: each message names its session.
rr_store s-other verification_attempts "$(rr_ledger_line 1 "$RRH2" 1)"
FAKE_GH_BRANCH_JSON=$(rr_body "$RR_LINE1")
run --rerun-record --session s-one --session s-other
rr_case "--rerun-record: two sessions, one line missing: refused, naming that session" 1 \
    "no re-run line for attempt 1 at abcdef012345 (session s-other)"
grep -qF "(session s-one)" "$WORKDIR/stderr" \
    && fail "--rerun-record: two sessions: the session whose line is there was reported" \
    || pass "--rerun-record: two sessions: only the session whose line is missing is named"
FAKE_GH_BRANCH_JSON=$(rr_body "$RR_LINE1" 'Re-run attempt 1 at `abcdef0`: `unit` failed; reason `flaky "net" test`.')
run --rerun-record --session s-one --session s-other
rr_case "--rerun-record: two sessions, both lines: passes" 0 ""
run --rerun-record --session s-none --session s-one
rr_case "--rerun-record: a session with no ledger beside one with its line: passes" 0 ""

# --owned: the owned pull request's body, as --deferral-record --owned reads it.
FAKE_GH_OWNED_JSON=$(rr_body "$RR_LINE1")
FAKE_GH_BRANCH_JSON=$(rr_body)
# shellcheck disable=SC2086
run --rerun-record --session s-one --owned $OWNED_ARGS
if [ "$RC" -eq 0 ] && [ "$(cat "$LOG/gh/arg.3" 2>/dev/null)" = "$URL1" ] \
    && [ "$(cat "$LOG/owned/arg.1" "$LOG/owned/arg.2" 2>/dev/null | tr -d '\n')" = "--repoacme/widgets" ]; then
    pass "--rerun-record --owned: reads the owned PR's body, with the arguments after --owned, and passes"
else
    fail "--rerun-record --owned: rc $RC, gh arg 3 [$(cat "$LOG/gh/arg.3" 2>/dev/null)], stderr [$(cat "$WORKDIR/stderr")]"
fi
FAKE_GH_OWNED_JSON=$(rr_body)
# shellcheck disable=SC2086
run --rerun-record --session s-one --owned $OWNED_ARGS
rr_case "--rerun-record --owned: the owned PR's body without the line is refused" 1 "no re-run line for attempt 1"
FAKE_OWNED_RC=3
# shellcheck disable=SC2086
run --rerun-record --session s-one --owned $OWNED_ARGS
rr_case "--rerun-record --owned: no single owned PR can't be decided" 2 "no single owned pull request"
FAKE_OWNED_RC=0
rm -rf "$LOG/owned" "$LOG/gh"
# shellcheck disable=SC2086
run --rerun-record --session s-none --owned $OWNED_ARGS
rr_case "--rerun-record --owned: no ledger passes" 0 "nothing to record"
[ ! -e "$LOG/owned/calls" ] && [ ! -e "$LOG/gh/calls" ] \
    && pass "--rerun-record --owned: no ledger: no owned-PR lookup and no gh call" \
    || fail "--rerun-record --owned: no ledger, but GitHub was read"

# The workflow-content setting doesn't change the check.
cd "$WORKDIR/omit-repo" || exit 2
FAKE_GH_BRANCH_JSON=$(rr_body)
run --rerun-record --session s-one
rr_case "--rerun-record, default (omit): a body without the line is still refused" 1 "no re-run line for attempt 1"
cd "$SUITE_PWD" || exit 2

# Usage and could-not-decide.
run --rerun-record
rr_case "--rerun-record: no --session is a usage error" 2 ""
run --rerun-record --session
rr_case "--rerun-record: a --session with no value is a usage error" 2 ""
run --rerun-record --session ../x
rr_case "--rerun-record: a session name with a slash can't be decided" 2 "is not a session name"
run --rerun-record --session s-one --owned
rr_case "--rerun-record: --owned with no arguments is a usage error" 2 ""
run --rerun-record --session s-one --because x
rr_case "--rerun-record: an unknown flag is a usage error" 2 ""
FAKE_GH_RC=1
run --rerun-record --session s-one
rr_case "--rerun-record: a failed gh read can't be decided" 2 "gh pr view failed"
FAKE_GH_RC=0

# --print: the line each archived attempt asks for, read from the ledgers with
# no GitHub read; /execute records these for a coordinated node.
RR_PRINT1='Re-run attempt 1 at `fedcba987654`: `unit` failed; reason `flaky "net" test`.'
RR_PRINT2A='Re-run attempt 1 at `fedcba987654`: `unit` failed; reason `flaky "net" test`; attempt 2 timed out.'
RR_PRINT2B='Re-run attempt 2 at `fedcba987654`: `unit` failed, `e2e` timed out; reason `flaky "net" test`; attempt 3 passed.'
rm -rf "$LOG/gh"
run --rerun-record --session s-one --print
[ "$RC" -eq 0 ] && [ "$OUT" = "$RR_PRINT1" ] \
    && pass "--rerun-record --print: one attempt's line, in phase-6-pr.md's shape" \
    || fail "--rerun-record --print: rc $RC, printed [$OUT], stderr [$(cat "$WORKDIR/stderr")]"
rr_no_gh "--rerun-record --print"
run --rerun-record --session s-two --print
[ "$RC" -eq 0 ] && [ "$OUT" = "$(printf '%s\n%s' "$RR_PRINT2A" "$RR_PRINT2B")" ] \
    && pass "--rerun-record --print: two attempts, each with its next result" \
    || fail "--rerun-record --print, two attempts: rc $RC, printed [$OUT]"
FAKE_GH_BRANCH_JSON=$(rr_body "$RR_PRINT2A" "$RR_PRINT2B")
run --rerun-record --session s-two
rr_case "--rerun-record: the lines --print wrote pass the session check" 0 "records every verification re-run"
run --rerun-record --session s-one --session s-one --print
[ "$RC" -eq 0 ] && [ "$OUT" = "$RR_PRINT1" ] && pass "--rerun-record --print: the same line is printed once" \
    || fail "--rerun-record --print, a session twice: printed [$OUT]"
rm -rf "$LOG/gh"
run --rerun-record --session s-none --print
[ "$RC" -eq 0 ] && [ -z "$OUT" ] && pass "--rerun-record --print: no ledger prints nothing" \
    || fail "--rerun-record --print, no ledger: rc $RC, printed [$OUT]"
rr_no_gh "--rerun-record --print, no ledger"
# shellcheck disable=SC2086
run --rerun-record --session s-one --print --owned $OWNED_ARGS
rr_case "--rerun-record: --print with --owned is a usage error" 2 ""

# --line: the recorded lines in place of the sessions, with no koto read.
: > "$KOTO_STUB_STORE/log"
FAKE_GH_BRANCH_JSON=$(rr_body "$RR_LINE1")
run --rerun-record --line "$RR_PRINT1"
rr_case "--rerun-record --line: a body line for the recorded attempt passes" 0 "records every verification re-run (1 recorded"
[ ! -s "$KOTO_STUB_STORE/log" ] && pass "--rerun-record --line: no koto read" \
    || fail "--rerun-record --line: koto calls [$(cat "$KOTO_STUB_STORE/log")]"
FAKE_GH_BRANCH_JSON=$(rr_body)
run --rerun-record --line "$RR_PRINT1"
rr_case "--rerun-record --line: a body without it is refused, naming the line to add" 1 \
    "no re-run line for attempt 1 at fedcba987654; add: $RR_PRINT1"
FAKE_GH_BRANCH_JSON=$(rr_body "$RR_LINE1")
run --rerun-record --line "$RR_PRINT2A"
rr_case "--rerun-record --line: the recorded next result is asked for" 1 \
    "does not say what attempt 2 showed; add: attempt 2 timed out"
FAKE_GH_BRANCH_JSON=$(rr_body 'Re-run attempt 2 at `fedcba9`: `unit` failed; reason `flaky "net" test`; attempt 3 passed.')
run --rerun-record --line "$RR_PRINT2B"
rr_case "--rerun-record --line: each recorded id is asked for" 1 "names no failed command e2e"
FAKE_GH_BRANCH_JSON=$(rr_body "$RR_PRINT2A" "$RR_PRINT2B")
run --rerun-record --line "$RR_PRINT2A" --line "$RR_PRINT2B"
rr_case "--rerun-record --line: two recorded lines, both in the body, pass" 0 "(2 recorded"
FAKE_GH_BRANCH_JSON=$(rr_body "$RR_PRINT2A")
run --rerun-record --line "$RR_PRINT2A" --line "$RR_PRINT2B"
rr_case "--rerun-record --line: two recorded lines, the second missing" 1 "no re-run line for attempt 2 at fedcba987654"
FAKE_GH_OWNED_JSON=$(rr_body "$RR_LINE1")
FAKE_GH_BRANCH_JSON=$(rr_body)
# shellcheck disable=SC2086
run --rerun-record --line "$RR_PRINT1" --owned $OWNED_ARGS
rr_case "--rerun-record --line --owned: reads the owned PR's body" 0 "records every verification re-run"
run --rerun-record --line 'Attempt 1 was re-run.'
rr_case "--rerun-record --line: a line in another shape can't be decided" 2 "is not a re-run line in the shape this check reads"
run --rerun-record --line 'Re-run attempt 1 at `fedcba987654`: `unit` failed; reason `x`; attempt 3 passed.'
rr_case "--rerun-record --line: a next attempt other than n+1 can't be decided" 2 "as the one after attempt 1"
run --rerun-record --line "$(printf 'Re-run attempt 1 at `fedcba9`.\nmore')"
rr_case "--rerun-record --line: a line spanning lines can't be decided" 2 "spans more than one line"
run --rerun-record --line ""
rr_case "--rerun-record: an empty --line is a usage error" 2 ""
run --rerun-record --line "$RR_PRINT1" --session s-one
rr_case "--rerun-record: --line with --session is a usage error" 2 ""
run --rerun-record --line "$RR_PRINT1" --print
rr_case "--rerun-record: --line with --print is a usage error" 2 ""
rm -f "$BIN/koto"

# --- --hosted-record: the draft and its Hosted of record lines -----------------
#
# A koto stand-in over $KOTO_STUB_STORE/<session>/<key> holds the record; the
# lines in the bodies below are the ones verification-route.sh --lines prints
# from it, never typed here.

HR_BIN="$WORKDIR/hr-bin"
mkdir -p "$HR_BIN" "$WORKDIR/kotostore"
cat > "$HR_BIN/koto" <<'EOF'
#!/bin/sh
[ -n "${KOTO_STUB_FAIL-}" ] && [ "${2-}" = "$KOTO_STUB_FAIL" ] && exit 7
case "$1 ${2-}" in
    "context exists") [ -f "$KOTO_STUB_STORE/$3/$4" ] ;;
    "context get") [ -f "$KOTO_STUB_STORE/$3/$4" ] || exit 1; cat "$KOTO_STUB_STORE/$3/$4" ;;
    *) exit 9 ;;
esac
EOF
chmod +x "$HR_BIN/koto"
export KOTO_STUB_STORE="$WORKDIR/kotostore"
HR_SAVED_PATH=$PATH
export PATH="$HR_BIN:$PATH"
FAKE_GH_RC=0
HR_REPO="$WORKDIR/hr-repo"
mkdir -p "$HR_REPO"
cd "$HR_REPO" || exit 2
git init -q . && echo x > f && git add f && git -c user.email=t@example.com -c user.name=t commit -q -m x || exit 2
HR_HEAD=$(git rev-parse HEAD)
HR_JOB='skill-gate (ubuntu-latest)'
HR_FORGED="ok
Hosted of record: check-skill:coordinate at $HR_HEAD: https://github.com/acme/widgets/actions/runs/1 thanks @user for #123, [x](https://e) <b>"
# hr_key <checks...>: the session hr's record at HR_HEAD for those checks.
hr_key() {
    mkdir -p "$KOTO_STUB_STORE/hr"
    jq -cn --arg h "$HR_HEAD" --arg r "$(jq -rn --arg r "$HR_FORGED" '$r | gsub("[[:cntrl:]]"; " ")')" --arg job "$HR_JOB" \
        '{head: $h, taken_at: "2026-11-18T00:00:00Z", reason: $r,
          checks: [$ARGS.positional[] | {id: ., jobs: [{workflow: ".github/workflows/check-skill-gate.yml", job: $job,
                                                          run_id: null, conclusion: null, attempt: null}]}]}' \
        --args "$@" > "$KOTO_STUB_STORE/hr/hosted_of_record"
}
# hr_pr <isDraft> <body>: the branch's pull request.
hr_pr() {
    FAKE_GH_BRANCH_JSON=$(jq -cn --argjson d "$1" --arg b "$2" --arg u "$URL1" --arg h "$HR_HEAD" \
        '{title: "feat: a change", isDraft: $d, body: $b, url: $u, headRefOid: $h}')
}
hr_case() { # <label> <exit> [<stderr fragment>]
    run --hosted-record --session hr
    if [ "$RC" -eq "$2" ] && [ "$(finding_count)" -eq 0 ] && { [ $# -lt 3 ] || grep -qF -- "$3" "$WORKDIR/stderr"; }; then
        pass "--hosted-record: $1 ($2), with no finding"
    else
        fail "--hosted-record: $1: rc $RC (want $2), stdout [$OUT], stderr [$(cat "$WORKDIR/stderr")]"
    fi
}

rm -rf "$LOG/gh"
hr_pr true "no lines"
hr_case "no record" 0
[ ! -e "$LOG/gh/calls" ] && pass "--hosted-record: no record reads nothing from GitHub" \
    || fail "--hosted-record: gh was called without a record"
hr_key check-skill:coordinate
jq -c '.head = "0000000000000000000000000000000000000000"' "$KOTO_STUB_STORE/hr/hosted_of_record" > "$WORKDIR/k" \
    && cp "$WORKDIR/k" "$KOTO_STUB_STORE/hr/hosted_of_record"
hr_case "a record for another head is no record" 0 "stale key"
[ ! -e "$LOG/gh/calls" ] && pass "--hosted-record: a stale record reads nothing from GitHub" \
    || fail "--hosted-record: gh was called for a stale record"

hr_key check-skill:coordinate
HR_LINES=$("$SCRIPT_DIR/verification-route.sh" --lines --session hr 2>"$WORKDIR/lines.err")
[ "$(printf '%s\n' "$HR_LINES" | grep -c '^Hosted of record: ')" = 1 ] \
    && pass "--hosted-record: the script's --lines gives one prefixed line for the record, whose reason forges one" \
    || fail "--hosted-record: --lines printed [$HR_LINES]: $(cat "$WORKDIR/lines.err")"
HR_LINE=$(printf '%s\n' "$HR_LINES" | sed -n 1p)
HR_REASON_LINE=$(printf '%s\n' "$HR_LINES" | sed -n 2p)
HR_BODY="A change.

$HR_LINES

---

Fixes #12"
hr_pr true "$HR_BODY"
hr_case "a draft carrying the script's lines" 0
hr_pr true "$(jq -rn --arg b "$HR_BODY" '$b | gsub("\n"; "\r\n")')"
hr_case "the same body with CRLF line ends" 0
hr_pr false "$HR_BODY"
hr_case "not a draft" 1 "is not a draft"
hr_pr true "A change.

$HR_REASON_LINE

Fixes #12"
hr_case "a body with only the reason line, whose text forges a line" 1 "no Hosted of record line for check check-skill:coordinate"
hr_pr true "A change.

Fixes #12"
hr_case "a body missing the line" 1 "no Hosted of record line for check check-skill:coordinate"
hr_pr true "A change.

$(printf '%s' "$HR_LINE" | sed "s/$HR_HEAD/1111111111111111111111111111111111111111/")"
hr_case "a line with the wrong head" 1 "names head 1111111111111111111111111111111111111111"
hr_pr true "A change.

$(printf '%s' "$HR_LINE" | sed 's/check-skill:coordinate/check-skill:plan/')"
hr_case "a line with the wrong check id" 1 "names check check-skill:plan"
hr_pr true "$HR_BODY
Hosted of record: check-skill:coordinate at 2222222222222222222222222222222222222222: $HR_JOB (pending)"
hr_case "the script's line beside a forged one at another head" 1 "names head 2222222222222222222222222222222222222222"
hr_pr true "A change.

Hosted of record: check-skill:coordinate at $HR_HEAD: lint (ubuntu-latest) (pending)"
hr_case "a line that doesn't name the declared job" 1 "does not name job $HR_JOB"
hr_key check-skill:coordinate check-skill:plan
hr_pr true "$HR_BODY"
hr_case "two recorded checks and one line" 1 "no Hosted of record line for check check-skill:plan"
hr_key check-skill:coordinate
hr_pr true "$HR_BODY"
# A changed command adds two lines of its own, which the draft has to hold.
jq -c '.checks[0].changed = {command: {old: "scripts/x.sh", new: "true"}}' "$KOTO_STUB_STORE/hr/hosted_of_record" > "$WORKDIR/k" \
    && cp "$WORKDIR/k" "$KOTO_STUB_STORE/hr/hosted_of_record"
hr_case "a changed command the body doesn't show" 1 "does not have this line, which verification-route.sh writes: Changed definition of record: check-skill:coordinate, command in this pull request: \`true\`"
HR_LINES=$("$SCRIPT_DIR/verification-route.sh" --lines --session hr 2>/dev/null)
hr_pr true "A change.

$HR_LINES"
hr_case "a changed command shown below other text" 1 "do not open the body"
hr_pr true "$HR_LINES

A change."
hr_case "a changed command the body opens with, as --lines prints it" 0
hr_key check-skill:coordinate
hr_case "lines about a changed command the record doesn't have" 1 "is not one verification-route.sh wrote for this record"
hr_pr true "$HR_BODY"
FAKE_GH_RC=1
hr_case "gh failing" 2
FAKE_GH_RC=0
KOTO_STUB_FAIL=get run --hosted-record --session hr
[ "$RC" -eq 2 ] && pass "--hosted-record: koto failing to read the record (2)" || fail "--hosted-record: koto failing: rc $RC"
KOTO_STUB_FAIL=exists run --hosted-record --session hr
[ "$RC" -eq 2 ] && pass "--hosted-record: koto failing to answer exists (2)" || fail "--hosted-record: koto failing on exists: rc $RC"
run --hosted-record
[ "$RC" -eq 2 ] && pass "--hosted-record without --session is a usage error (2)" || fail "--hosted-record without --session: rc $RC"
export PATH="$HR_SAVED_PATH"
cd "$SUITE_PWD" || exit 2

# --- --pr-body: a temporary directory lost mid-run (shirabe#2229) ---------------
# The scan writes the workflow records into the temporary directory before the
# validator runs, and the validator's clean exit is read with
# `[ ! -s "$WORK/records" ]`. A directory removed in between made that test
# true, so a body holding a `## Review panel` heading, a violation in a
# repository that doesn't opt in to workflow content (exit 1 when the run
# finishes), passed as conformant with exit 0. The seam is the shirabe
# stand-in: with FAKE_SHIRABE_VANISH=1 it removes the directory holding the
# body file it was handed, which is the script's temporary directory, after
# answering clean.
cd "$WORKDIR/omit-repo" || exit 2
VANISH_SAVED_BRANCH_JSON=$FAKE_GH_BRANCH_JSON
FAKE_GH_RC=0
FAKE_SHIRABE_RC=0
FAKE_SHIRABE_OUT='{"schema":"shirabe-pr-body/v1","outcome":"clean","findings":[]}'
FAKE_GH_BRANCH_JSON=$(pr_json "feat: read the round" "Reads the review round from the session.

---

## Review panel

Fixes #12")
out=$(FAKE_SHIRABE_VANISH=1 "$CHECK" --pr-body 2>&1); rc=$?
if [ "$rc" -eq 2 ]; then pass "a temporary directory lost mid-run is undecided (2)"; else fail "a temporary directory lost mid-run exited $rc, expected 2: $out"; fi
case "$out" in
  *"is gone or unreadable"*) pass "  ... that names the cause" ;;
  *) fail "  ... that names the cause: $out" ;;
esac
case "$out" in
  *"the PR title and body conform"*) fail "  ... and never passes: $out" ;;
  *) pass "  ... and never passes" ;;
esac
FAKE_GH_BRANCH_JSON=$VANISH_SAVED_BRANCH_JSON
cd "$SUITE_PWD" || exit 2

# --- --no-verification-record: a change nothing verified says so ---------------
# A repository with no map, no pull-request workflow that reaches the change
# and no test entry point resolves to none; its body must carry a line
# starting `No verification:` that says why, in every repository.
NV_SAVED_BRANCH_JSON=$FAKE_GH_BRANCH_JSON
FAKE_GH_RC=0
nv_body() { pr_json "feat: an unverified change" "A change.

---

## Verification

$1

Fixes #12"; }
cd "$WORKDIR/omit-repo" || exit 2
FAKE_GH_BRANCH_JSON=$(nv_body "No verification: this repository has no verification map, no pull-request workflow that reaches the change and no test entry point.")
run --no-verification-record
[ "$RC" -eq 0 ] && [ -z "$(findings)" ] && pass "--no-verification-record: a body with the line passes (0), with no finding" \
    || fail "--no-verification-record: the line present: rc $RC, stdout [$OUT], stderr [$(cat "$WORKDIR/stderr")]"
if [ "$(cat "$LOG/gh/arg.1" "$LOG/gh/arg.2" "$LOG/gh/arg.3" "$LOG/gh/arg.4" 2>/dev/null | tr -d '\n')" = "prview--jsonbody" ] \
    && [ "$(cat "$LOG/gh/argc")" = 4 ]; then
    pass "--no-verification-record: reads the checked-out branch's body with gh pr view --json body"
else
    fail "--no-verification-record: gh was called with $(cat "$LOG/gh/argc" 2>/dev/null) argument(s)"
fi
FAKE_GH_BRANCH_JSON=$(pr_json "feat: an unverified change" "A change.$(printf '\r\n')No verification: nothing here runs tests.$(printf '\r\n')")
run --no-verification-record
[ "$RC" -eq 0 ] && pass "--no-verification-record: a body whose lines end in carriage returns is read line by line (0)" \
    || fail "--no-verification-record: carriage-return body rc $RC"
for shape in "Nothing verified this change." "No verification:" "No verification:   " \
    "- No verification: none" " No verification: none" "no verification: none" "**No verification:** none"; do
    FAKE_GH_BRANCH_JSON=$(nv_body "$shape")
    run --no-verification-record
    if [ "$RC" -eq 1 ] && grep -qF 'add one starting `No verification: `' "$WORKDIR/stderr"; then
        pass "--no-verification-record: a line [$shape] is not the line (1), and stderr says what to add"
    else
        fail "--no-verification-record: line [$shape] rc $RC, stderr [$(cat "$WORKDIR/stderr")]"
    fi
done
cd "$WORKDIR/include-repo" || exit 2
FAKE_GH_BRANCH_JSON=$(nv_body "Nothing ran.")
run --no-verification-record
[ "$RC" -eq 1 ] && pass "--no-verification-record: a repository that opts in to workflow content needs it too (1)" \
    || fail "--no-verification-record: include repo without the line rc $RC"
FAKE_GH_RC=1
FAKE_GH_ERR='no pull requests found for branch "work"'
export FAKE_GH_ERR
run --no-verification-record
[ "$RC" -eq 2 ] && pass "--no-verification-record: a failed gh pr view is undecided (2)" \
    || fail "--no-verification-record: failed gh rc $RC"
unset FAKE_GH_ERR
FAKE_GH_RC=0
FAKE_GH_BRANCH_JSON='{"title": "x"}'
run --no-verification-record
[ "$RC" -eq 2 ] && pass "--no-verification-record: an answer with no body is undecided (2)" \
    || fail "--no-verification-record: no body rc $RC"
run --no-verification-record extra
[ "$RC" -eq 2 ] && pass "--no-verification-record takes no argument (2)" \
    || fail "--no-verification-record with an argument: rc $RC"
FAKE_GH_BRANCH_JSON=$NV_SAVED_BRANCH_JSON
cd "$SUITE_PWD" || exit 2

# --- the rule registry ----------------------------------------------------------

# The stand-in validator reports a PB3 violation, so the unaltered copy's
# control run in rf_test_refusals decides (exit 1) and the --pr-body rules are
# the ones the refusals exercise.
FAKE_SHIRABE_RC=2
FAKE_SHIRABE_OUT=$(msg_json "$PB3")
rf_test_refusals "--pr-body" skills/work-on/scripts/check-pr-output.sh pr-body/no-ai-trailer --pr-body
# The log verify-findings checks holds the PB5 findings printed above, so the
# new rule is among the ones it verifies.
if grep -q '"rule_id":"pr-body/banned-word"' "$SHIRABE_FINDINGS_LOG"; then
    pass "--pr-body: the verified findings log includes pr-body/banned-word findings"
else
    fail "--pr-body: no pr-body/banned-word finding in $SHIRABE_FINDINGS_LOG"
fi
rf_test_verify "--pr-body"

echo
echo "check-pr-output_test: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
