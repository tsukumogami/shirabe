#!/usr/bin/env bash
# doc-events_test.sh -- does doc-events.sh record the right section writes and
# fix entries, and refuse what it should?
#
# The same stand-ins as doc-check_test.sh (scripts/lib/doc-check-testlib.sh):
# a stub koto keeping sessions as directories and a stub `shirabe`, so the
# suite needs only bash, git and jq and runs on the bash 3.2 floor.
#
# Usage: doc-events_test.sh
# Exit codes: 0 all pass, 1 any failed, 2 the harness could not run.

set -u
. "$(dirname "$0")/../scripts/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd -P)
EVENTS="$SCRIPT_DIR/doc-events.sh"
CHECK="$SCRIPT_DIR/doc-check.sh"

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

for tool in git jq; do
    command -v "$tool" >/dev/null 2>&1 || { echo "$tool is required to run this suite" >&2; exit 2; }
done
[ -x "$EVENTS" ] || { echo "$EVENTS is missing or not executable" >&2; exit 2; }

WORKDIR=$(mktemp -d "${TMPDIR:-/tmp}/doc-events-test.XXXXXX") || exit 2
WORKDIR=$(cd -P "$WORKDIR" && pwd -P) || exit 2
cleanup() { case "${WORKDIR:-}" in */doc-events-test.*) rm -rf "$WORKDIR" ;; esac; return 0; }
ktg_on_exit cleanup

# shellcheck source=lib/doc-check-testlib.sh
. "$SCRIPT_DIR/lib/doc-check-testlib.sh"
dct_setup "$WORKDIR"

OUT="$WORKDIR/out"
ERR="$WORKDIR/err"
RC=0
ev() { (cd "$REPO" && "$EVENTS" "$@") > "$OUT" 2> "$ERR"; RC=$?; }
show() { printf 'rc=%s out=[%s] err=[%s]' "$RC" "$(tr '\n' '|' < "$OUT")" "$(head -c 400 "$ERR" | tr '\n' '|')"; }
recorded() { grep '^[^ ]* section-written ' "$STUB_KOTO_DIR/review.log" | sed 's/^[^ ]* section-written //' | sort | tr '\n' '|'; }

PRD="docs/prds/PRD-t.md"
write_prd() { # <problem text> [<goals text>]
    mkdir -p "$REPO/docs/prds"
    {
        printf -- '---\nschema: prd/v1\nstatus: Draft\n---\n\n# PRD\n\n## Status\n\nDraft\n\n## Problem Statement\n\n%s\n\n' "$1"
        printf '```\n## Goals\nnot a heading, inside a fence\n```\n\n## Notes\n\nfree text %s\n' "$1"
        [ -z "${2-}" ] || printf '\n## Goals\n\n%s\n' "$2"
    } > "$REPO/$PRD"
}

# --- sections ---------------------------------------------------------------------

dct_repo sections
dct_session prd-t
write_prd "first problem"
dct_commit "docs: draft"
A=$(dct_head)
: > "$STUB_KOTO_DIR/review.log"
ev sections --doc "$PRD" --format prd
if [ "$RC" -eq 0 ] && [ "$(recorded)" = "--doc-format prd --section problem-statement --write first|--doc-format prd --section status --write first|" ] \
    && grep -qx 'doc-events: section status first' "$OUT"; then
    pass "no recorded commit: every present required section is first; a section the format doesn't require and a fenced heading are ignored"
else
    fail "first sections: $(show) recorded=[$(recorded)]"
fi
[ "$(dct_key prd-t work/doc-check.json | jq -r '.sections_commit')" = "$A" ] \
    && pass "the recorded commit is updated to HEAD afterwards" || fail "sections_commit: [$(dct_key prd-t work/doc-check.json)]"

write_prd "second problem" "the goals"
dct_commit "docs: more"
: > "$STUB_KOTO_DIR/review.log"
ev sections --doc "$PRD" --format prd
if [ "$RC" -eq 0 ] && [ "$(recorded)" = "--doc-format prd --section goals --write first|--doc-format prd --section problem-statement --write rewrite|" ]; then
    pass "a new section is first, a changed one rewrite, an unchanged one and a non-required one nothing"
else
    fail "second sections: $(show) recorded=[$(recorded)]"
fi
: > "$STUB_KOTO_DIR/review.log"
ev sections --doc "$PRD" --format prd
[ "$RC" -eq 0 ] && [ ! -s "$OUT" ] && [ ! -s "$STUB_KOTO_DIR/review.log" ] \
    && pass "run again on the same commit: nothing changed, nothing recorded" || fail "rerun: $(show)"
: > "$STUB_KOTO_DIR/review.log"
ev sections --doc "$PRD" --format prd --since "$A"
[ "$(recorded)" = "--doc-format prd --section goals --write first|--doc-format prd --section problem-statement --write rewrite|" ] \
    && pass "--since diffs from the commit given" || fail "--since: $(show) recorded=[$(recorded)]"
STUB_KOTO_REVIEW=missing ev sections --doc "$PRD" --format prd --since "$A"
if [ "$RC" -eq 0 ] && [ "$(grep -c 'notice: telemetry for section' "$ERR")" -eq 2 ] && [ "$(awk 'END { print NR }' "$OUT")" -eq 2 ]; then
    pass "a koto without the verb: one notice per failed call, the same output, exit 0"
else
    fail "sections without the verb: $(show)"
fi

# --- fix --------------------------------------------------------------------------

dct_repo fix
dct_session prd-t
write_prd "a problem"
dct_commit "docs: draft"
ev fix --doc "$PRD" --format prd --answers check_fail
[ "$RC" -eq 0 ] && [ ! -s "$OUT" ] && [ ! -s "$STUB_KOTO_DIR/review.log" ] && grep -q 'no check of' "$ERR" \
    && pass "no recorded check: no fix entry, a notice, exit 0" || fail "fix without a check: $(show)"

pline=$(grep -n '^a problem$' "$REPO/$PRD" | cut -d: -f1)
dct_envelope 2 \
    '{"code":"FC04","severity":"error","message":"[FC04] missing required section '"'"'## Goals'"'"'","file":"x","line":null}' \
    '{"code":"FC01","severity":"error","message":"[FC01] missing field","file":"x","line":2}' \
    "{\"code\":\"R6\",\"severity\":\"error\",\"message\":\"[R6] upstream\",\"file\":\"x\",\"line\":$pline}"
(cd "$REPO" && "$CHECK" --doc "$PRD" --format prd --moment pre_jury --phase 4 --topic t --skill prd) >/dev/null 2>&1
: > "$STUB_KOTO_DIR/review.log"
ev fix --doc "$PRD" --format prd --answers check_fail
call=$(sed -n 1p "$STUB_KOTO_DIR/review.log")
batch=$(sed -n 's/^file://p' "$STUB_KOTO_DIR/review.log")
want='[{"check_rule":"docs/required-fields","rule_id":"docs/required-fields","section":"other"},{"check_rule":"docs/required-sections","rule_id":"docs/required-sections","section":"goals"},{"check_rule":"docs/upstream-resolves","rule_id":"docs/upstream-resolves","section":"problem-statement"}]'
case "$call" in
    "prd-t fix --doc-format prd --answers check_fail --file "*)
        if [ "$(printf '%s' "$batch" | jq -c 'map(to_entries | sort_by(.key) | from_entries) | sort_by(.rule_id)')" = "$want" ] \
            && [ "$(awk 'END { print NR }' "$OUT")" -eq 3 ]; then
            pass "one fix entry per (rule, section), check_rule the failing rule, sections from the check or the finding's line"
        else
            fail "fix batch: [$batch] $(show)"
        fi ;;
    *) fail "fix call: [$call] $(show)" ;;
esac

dct_envelope 0
(cd "$REPO" && "$CHECK" --doc "$PRD" --format prd --moment post_fix --phase 4 --topic t --skill prd) >/dev/null 2>&1
: > "$STUB_KOTO_DIR/review.log"
ev fix --doc "$PRD" --format prd --answers check_fail
[ "$RC" -eq 0 ] && [ ! -s "$OUT" ] && [ ! -s "$STUB_KOTO_DIR/review.log" ] \
    && pass "a check with no failure: no fix entry written" || fail "fix after a clean check: $(show)"

# --- fix --answers jury_fail ----------------------------------------------------------

BRIEF="docs/briefs/BRIEF-t.md"
dct_repo jury
dct_session brief-t
mkdir -p "$REPO/docs/briefs"
printf -- '---\nschema: brief/v1\nstatus: Draft\n---\n\n# Brief\n\n## Status\n\nDraft\n' > "$REPO/$BRIEF"
dct_commit "docs: draft"
ev fix --doc "$BRIEF" --format brief --answers jury_fail
[ "$RC" -eq 0 ] && [ ! -s "$OUT" ] && [ ! -s "$STUB_KOTO_DIR/review.log" ] && grep -q 'no jury round' "$ERR" \
    && pass "jury_fail with no round recorded: no fix entry, a notice, exit 0" || fail "jury_fail no round: $(show)"

printf '2\n' | dct_put brief-t review/round
printf '# Content Quality Review\n\n**Verdict:** FAIL\n\n```review-verdicts\n%s\n```\n' \
    '[{"rule_id":"rs-021","section":"problem-statement","verdict":"FAIL"},{"rule_id":"rs-022","section":"user-outcome","verdict":"PASS"},{"rule_id":"rs-099","section":"status","verdict":"FAIL"},{"rule_id":"rs-056","section":"scope-boundary","verdict":"FAIL"},{"rule_id":"rs-056","section":"scope-boundary","verdict":"FAIL"},{"rule_id":"rs-verdict-missing","section":"document","verdict":"FAIL"}]' \
    | dct_put brief-t research/phase4_content-quality.md
# A key the brief jury's retired second seat left in an older session is not read.
printf '# Structural Format Review\n\n**Verdict:** FAIL\n\n```review-verdicts\n%s\n```\n' \
    '[{"rule_id":"rs-028","section":"status","verdict":"FAIL"}]' \
    | dct_put brief-t research/phase4_structural-format.md
ev fix --doc "$BRIEF" --format brief --answers jury_fail
call=$(sed -n 1p "$STUB_KOTO_DIR/review.log")
batch=$(sed -n 's/^file://p' "$STUB_KOTO_DIR/review.log")
want='[{"check_rule":"design/frontmatter-order","rule_id":"rs-056","section":"scope-boundary"},{"check_rule":"none","rule_id":"rs-021","section":"problem-statement"}]'
case "$call" in
    "brief-t fix --doc-format brief --answers jury_fail --round 2 --file "*)
        if [ "$(printf '%s' "$batch" | jq -c 'map(to_entries | sort_by(.key) | from_entries) | sort_by(.check_rule)')" = "$want" ] \
            && [ "$(grep -c '^brief-t fix ' "$STUB_KOTO_DIR/review.log")" -eq 1 ] && [ "$(awk 'END { print NR }' "$OUT")" -eq 2 ]; then
            pass "two FAIL verdicts answered by one fix: one call, two entries, the round, check_rule from held_by or none; an older seat's key is not read"
        else
            fail "jury_fail batch: [$batch] $(show)"
        fi ;;
    *) fail "jury_fail call: [$call] $(show)" ;;
esac
grep -q 'rule_id is not a registered rule' "$ERR" && pass "jury_fail drops an unregistered rule id with a notice" \
    || fail "jury_fail unregistered: $(show)"
held=$(jq -r '.rules[] | select(.id == "rs-056") | .held_by' "$SCRIPT_DIR/../references/rule-registry.json")
[ "$held" = design/frontmatter-order ] && pass "the check_rule written is the registry's held_by for the rubric item" \
    || fail "held_by of rs-056 is [$held]"

: > "$STUB_KOTO_DIR/review.log"
ev fix --doc "$BRIEF" --format brief --answers jury_fail --round 1
grep -q -- '--answers jury_fail --round 1 --file ' "$STUB_KOTO_DIR/review.log" \
    && pass "--round names the round the fix answers" || fail "jury_fail --round: [$(cat "$STUB_KOTO_DIR/review.log")]"

printf '# Content Quality Review\n\n**Verdict:** PASS\n\n```review-verdicts\n[{"rule_id":"rs-021","section":"problem-statement","verdict":"PASS"}]\n```\n' \
    | dct_put brief-t research/phase4_content-quality.md
: > "$STUB_KOTO_DIR/review.log"
ev fix --doc "$BRIEF" --format brief --answers jury_fail
[ "$RC" -eq 0 ] && [ ! -s "$OUT" ] && [ ! -s "$STUB_KOTO_DIR/review.log" ] \
    && pass "no FAIL verdict: no fix entry" || fail "jury_fail no fail: $(show)"

printf 'no block\n' | dct_put brief-t research/phase4_content-quality.md
: > "$STUB_KOTO_DIR/review.log"
ev fix --doc "$BRIEF" --format brief --answers jury_fail
[ "$RC" -eq 0 ] && [ ! -s "$OUT" ] && [ ! -s "$STUB_KOTO_DIR/review.log" ] && grep -q 'seat content-quality: no review-verdicts block' "$ERR" \
    && pass "a seat with no block: no fix entry, a notice" || fail "jury_fail no block: $(show)"

# The hardening cases below run on a PRD repository.
dct_repo hardening
dct_session prd-t
write_prd "a problem"
dct_commit "docs: draft"

# --- input hardening ----------------------------------------------------------------

refused() { # <label> <args...>
    local label=$1
    shift
    : > "$STUB_KOTO_DIR/review.log"
    ev "$@"
    if [ "$RC" -eq 2 ] && [ ! -s "$OUT" ] && [ ! -s "$STUB_KOTO_DIR/review.log" ]; then
        pass "refused: $label"
    else
        fail "refused: $label: $(show)"
    fi
}
refused "an unknown subcommand" record --doc "$PRD" --format prd
refused "--round on --answers check_fail" fix --doc "$PRD" --format prd --answers check_fail --round 1
refused "--round 0" fix --doc "$PRD" --format prd --answers jury_fail --round 0
refused "--round past 50" fix --doc "$PRD" --format prd --answers jury_fail --round 51
refused "--round on sections" sections --doc "$PRD" --format prd --round 1
refused "--answers outside its set" fix --doc "$PRD" --format prd --answers maybe
refused "--answers on sections" sections --doc "$PRD" --format prd --answers check_fail
refused "--since on fix" fix --doc "$PRD" --format prd --answers check_fail --since "$(dct_head)"
refused "--since abbreviated" sections --doc "$PRD" --format prd --since "$(dct_head | cut -c1-12)"
refused "--since not hexadecimal" sections --doc "$PRD" --format prd --since HEAD
refused "--since naming no commit" sections --doc "$PRD" --format prd --since 0123456789012345678901234567890123456789
refused "--format outside the seven" sections --doc "$PRD" --format comp
refused "--skill outside the skill pattern" sections --doc "$PRD" --format prd --skill 'P;x'
refused "--doc not a canonical path" sections --doc CLAUDE.md --format prd
refused "--doc another format's path" sections --doc "$PRD" --format brief
mkdir -p "$WORKDIR/outside/docs/prds"
cp "$REPO/$PRD" "$WORKDIR/outside/docs/prds/PRD-t.md"
ln -s "$WORKDIR/outside/docs/prds/PRD-t.md" "$REPO/link-out.md"
refused "--doc a symlink resolving outside the repository" sections --doc link-out.md --format prd
refused "--doc with a bad topic" sections --doc docs/prds/PRD-Bad_Topic.md --format prd

# Names no koto session can have (tsukumogami/shirabe#2953): refused before koto,
# here a stand-in that logs every call.
mkdir -p "$WORKDIR/never"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >>"${0%%/*}.log"\nexit 2\n' >"$WORKDIR/never/koto"
chmod +x "$WORKDIR/never/koto"
# Under a UTF-8 locale bash's [a-z] also matches an accented letter, which koto
# refuses in a name. A host where it doesn't runs these under C.
UTF8=C
(LC_ALL=en_US.UTF-8; [[ $(printf '\303\251') =~ ^[a-z]$ ]]) 2>/dev/null && UTF8=en_US.UTF-8
LONG=$(printf '%0256d' 0 | tr 0 a)
ACCENT=$(printf 't\303\251')
export KOTO_BIN="$WORKDIR/never/koto"
unasked() { # <label>: koto was not called since the last check
    if [ ! -s "$WORKDIR/never.log" ]; then pass "$1: koto never asked"; else fail "$1: koto was asked [$(cat "$WORKDIR/never.log")]"; fi
    : > "$WORKDIR/never.log"
}
: > "$WORKDIR/never.log"
refused "a skill and topic over 255 bytes together" sections --doc "$PRD" --format prd --skill "$LONG"
unasked "a skill and topic over 255 bytes together"
cp "$REPO/$PRD" "$REPO/docs/prds/PRD-$ACCENT.md"
LC_ALL=$UTF8 refused "a topic with a letter outside ASCII" sections --doc "docs/prds/PRD-$ACCENT.md" --format prd
unasked "a topic with a letter outside ASCII"
# The library's own calls, which doc-check.sh and doc-shadow-check.sh share.
# shellcheck disable=SC2034 # read by the sourced library
lib() ( # <function> <args...>
    PROG=doc-session PLUGIN_ROOT=$(cd "$(dirname "$EVENTS")/.." && pwd -P) KOTO=$KOTO_BIN
    . "$PLUGIN_ROOT/scripts/lib/doc-session.sh" || exit 9
    "$@"
)
# A dispatch naming such a parent leaves the telemetry with the skill's own
# session. skill-session.sh is a stand-in that prints the parent.
mkdir -p "$WORKDIR/chain/scripts/lib"
ln -s "$(cd "$(dirname "$EVENTS")" && pwd -P)/lib/session-name.sh" "$WORKDIR/chain/scripts/lib/session-name.sh"
printf '#!/usr/bin/env bash\nprintf "parent=%%s\\n" "$PARENT"\n' >"$WORKDIR/chain/scripts/skill-session.sh"
chmod +x "$WORKDIR/chain/scripts/skill-session.sh"
# shellcheck disable=SC2034 # read by the sourced library
parent_of() ( # <parent>: the session ds_record_session picks for prd-t
    PROG=doc-session PLUGIN_ROOT="$WORKDIR/chain" KOTO=$KOTO_BIN PARENT=$1
    export PARENT
    . "$(dirname "$EVENTS")/lib/doc-session.sh" || exit 9
    ds_record_session prd t
    printf '%s' "$DS_RECORD_SESSION"
)
for n in scope-t "scope-$LONG" "scope-$ACCENT"; do
    want=prd-t; [ "$n" != scope-t ] || want=scope-t
    GOT=$(LC_ALL=$UTF8; export LC_ALL; parent_of "$n" 2>&1)
    [ "$GOT" = "$want" ] && pass "ds_record_session: parent [${n:0:10}] (${#n} characters) records to $want" || fail "ds_record_session: parent [${n:0:10}]: [$GOT], want $want"
done
unasked "ds_record_session"
for n in "$LONG" "prd-$ACCENT"; do
    LC_ALL=$UTF8 lib ds_state_read "$n" "$WORKDIR/state.out" 2> "$ERR"; RC=$?
    [ "$RC" -eq 0 ] && [ "$(cat "$WORKDIR/state.out")" = '{}' ] && pass "ds_state_read: no such session is no state" || fail "ds_state_read: rc=$RC [$(cat "$WORKDIR/state.out")]"
    unasked "ds_state_read"
    LC_ALL=$UTF8 lib ds_record "the check" "$n" checked 2> "$ERR"; RC=$?
    [ "$RC" -eq 0 ] && grep -q 'the check was not recorded' "$ERR" && pass "ds_record: one notice, and the caller goes on" || fail "ds_record: rc=$RC [$(cat "$ERR")]"
    unasked "ds_record"
done

echo
echo "doc-events_test: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
