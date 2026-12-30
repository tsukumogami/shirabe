#!/usr/bin/env bash
# work-on-open_test.sh -- /work-on's entry, with and without --koto-leg, and
# the result a leg receives from work-on.md's terminals.
# Part of the work-on skill
#
#   engine-free (a logging koto stub on PATH):
#     a repeated --koto-leg, a value that isn't <request-id>:work-on, an empty
#     or malformed request id, a bare --koto-leg, a tokens file that isn't an
#     array of strings, and the flag on a plan-backed child or a PLAN path are
#     this script's own refusals: exit 64, error=usage, no koto call, and the
#     tokens file and its directory removed
#     without --koto-leg, the plain open: one koto init with neither
#     --attach-live nor --koto-leg, the --var pairs and PLUGIN_ROOT, no level
#     read, opened=new and session=<name>; koto's session_live refusal of a
#     name in use passes through; a PLAN path among the tokens (a multi-pr
#     run's issue) is not refused
#     the review-level bound: --review-floor=/--review-ceiling= tokens become
#     REVIEW_FLOOR/REVIEW_CEILING pairs, one per occurrence, with or without
#     --koto-leg; without them the pairs are exactly ISSUE_NUMBER,
#     ARTIFACT_PREFIX and PLUGIN_ROOT, as before the flags existed, and no
#     REVIEW_LEVEL is passed for a session with no ledger; the verification
#     deferral maps the same way on both paths
#     a --verification-reason with a character outside koto's variable
#     allowlist (an apostrophe, a comma, a newline, a non-ASCII dash) is
#     refused the same way, with or without --koto-leg and in any occurrence,
#     and the message names the characters and the rule; a reason using every
#     allowed punctuation mark passes through unchanged
#     a partial delivery (#1736): --delivery= and --delivery-reason= become
#     DELIVERY/DELIVERY_REASON pairs, with or without --koto-leg; a reason
#     alone or with --delivery=closes is passed on, its characters still
#     checked, in a message naming --delivery-reason; --delivery=partial with
#     no reason or an empty one, on a free-form run, or with a PLAN path among
#     the tokens is refused: exit 64, error=usage, no koto call
#     a review-level read that fails (koto's refusal JSON on the read's
#     output, as for a session bound to another workspace, or the read
#     exiting non-zero) stops the open: exit 66, failed=level_unreadable, no
#     koto init; without --koto-leg the level is never read and the plain
#     open goes ahead
#     the unit kind: under --koto-leg a fix_kind.jsonl ledger recording fix
#     adds UNIT_KIND=fix, no ledger adds nothing, and without --koto-leg the
#     kind is never read; a kind read that fails or prints a kind other than
#     fix or change stops the open: exit 66, failed=kind_unreadable, no koto
#     init
#     koto-open.sh is handed --event-field unit.mode=issue_backed when an
#     ISSUE_NUMBER --var is given and unit.mode=free_form otherwise, with and
#     without --koto-leg (a copy of the script beside a stand-in koto-open.sh)
#     the claim read (a gh stand-in from scripts/lib/gh-issue-testlib.sh): an
#     issue assigned to another account, to the login and another account, or
#     with a non-collaborator's open closing pull request prints refused=held
#     with holder=, issue= and next=; a closed or merged issue refused=done; a
#     rate-limited read refused=unreadable with reason= and next=, never free;
#     each exits 2 with no koto call, one gh read and no gh write, with and
#     without --koto-leg; a free issue, the login's own, and one whose closing
#     pull request is the login's open as before; --continue-waiting reads
#     nothing
#     --dispatched-by: one link call after the open, run once more when it
#     fails, with a warning printed and recorded after a second failure, and
#     none without the flag or after a refused open; the name looked up once,
#     before the open: a session koto holds is linked with nothing said, a
#     coordinator run's or an anchor's name it doesn't hold and a lookup that
#     fails are linked with a notice, and any other name it doesn't hold is
#     refused with exit 64, nothing opened, linked or written, on
#     --continue-waiting too; a malformed or repeated name, and the run's own,
#     are refused before any koto call
#
#   engine-backed (the real koto; skipped, loudly, when koto is absent):
#     an issue-backed run opened under --koto-leg is bound to the leg, driven
#       to done_blocked, and the leg reads back the promoted result: status
#       failure, final state done_blocked
#     a free-form run driven through decide_first, with a decided attempt and
#       stop, to validation_exit: status success, final state
#       validation_exit
#     a session opened without the flag (the plain open SKILL.md uses) is
#       new; a second plain open of the live session is refused and leaves it
#       where it was; a later --koto-leg invocation attaches and binds it: the
#       resume path; and again after the plugin moved, with PLUGIN_ROOT
#       rebound rather than refused
#     a leg pinning another ISSUE_NUMBER: koto's input check refuses, the
#       refusal is recorded on the leg, and no session is left behind
#     a held issue: declined with no session left behind; a free one opens at
#       entry with one claim read and no write
#     a retained terminal session: koto's session_terminal refusal, recorded
#       on the leg
#     a live session whose level read fails: the open stops before koto
#       init, the leg stays unbound with no result, and a later open binds it
#     --review-floor=medium: koto's invalid_var at init, recorded on the leg,
#       no session
#     a run opened with --review-floor=standard has a `bound` line with that
#       floor before its first `choose`, and a light choice under it is refused
#     a plain open with --review-floor=standard records that floor, and a
#       resume through this script of the session once its ledger records a
#       level keeps REVIEW_LEVEL at that level (an attach resets every rebind
#       variable it isn't passed), where a bare attach empties it; a resume
#       naming a different floor is koto's var_mismatch
#     a plain open with --delivery=partial and a reason records both
#       variables; a DELIVERY outside its values, or a reason that does not
#       start with a letter or digit, is koto's invalid_var
#     a session made a fix with fix-kind.sh declare keeps UNIT_KIND=fix
#       through a resume by this script, where a bare attach empties it while
#       the ledger still records fix, and fix-kind.sh agree passes after it
#     the reason check's class, read out of scripts/lib/verification-deferral.sh
#       (which work-on-open.sh and execute-open.sh source), agrees with
#       koto's value allowlist: a value of every character it allows is
#       accepted by koto init on a scratch template and passed through by the
#       script, and each printable ASCII character it refuses, a newline, a
#       tab, a carriage return, DEL, SOH, ESC, a non-ASCII dash, an accented
#       Latin letter, a CJK character and an emoji is refused by both (koto's
#       invalid_var against the allowlist); a character they disagree on is
#       named
#
# Usage: work-on-open_test.sh
# Exit codes: 0 all pass (or koto absent), 1 a failure

set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)
OPEN="$SCRIPT_DIR/work-on-open.sh"
REPO_ROOT=$(CDPATH='' cd "$SCRIPT_DIR/../../.." && pwd)
KOTO_OPEN="$REPO_ROOT/scripts/koto-open.sh"
TEMPLATE="$SCRIPT_DIR/../koto-templates/work-on.md"

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL: $*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }
eq() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1: want [$2], got [$3]"; fi; }

command -v jq >/dev/null 2>&1 || { echo "FAIL: jq is required" >&2; exit 1; }

WORK=$(mktemp -d "${TMPDIR:-/tmp}/work-on-open-test.XXXXXX") || exit 1
WORK=$(cd -P "$WORK" && pwd -P) || exit 1
ktg_on_exit 'case "$WORK" in */work-on-open-test.*) rm -rf "$WORK" ;; esac'
export HOME="$WORK/home"
mkdir -p "$HOME"
# The held-pull-request setting reads off for every case but the ones that set
# it, so the line an unset setting prints doesn't reach the other cases'
# stderr. The variable is named through HV: scripts/held-setting.sh is the
# only script that may spell it out.
HV="SHIRABE_HELD""_PR"
export "$HV=off"
# not_records -- drop, from a koto call log, the two records an open makes once
# it is open: the fleet id (fleet-id.sh ensure) and what the worktree held
# (run-close.sh baseline). The cases below count the other calls, and the
# engine-backed cases at the end assert on these.
not_records() { grep -v -e ' fleet_id$' -e ' closing_baseline$'; }
# task_validation's exit goes to decide_first, which lets the run stop only
# with an attempt recorded for the arrival; decided_stop records one.
. "$SCRIPT_DIR/fixtures/decide-first/testlib.sh"
df_setup "$WORK" || echo "the free-form exit case will fail: no shirabe with question precedent"
export GIT_CEILING_DIRECTORIES="$WORK"

FIXREPO="$WORK/repo"
mkdir -p "$FIXREPO"
(cd "$FIXREPO" && git init -q . && git config user.email t@example.com && git config user.name t \
    && git commit -q --allow-empty -m init) >/dev/null 2>&1

# koto admits a variable value only inside its allowlist, and no case here runs
# a gate or action that needs the real plugin root, so a clean stand-in does.
export CLAUDE_PLUGIN_ROOT=/koto-probe

# Every issue-backed open reads the issue's claim first (unit-claim.sh read).
# A gh stand-in answers it free, so the cases below open as they did before the
# read existed; the claim cases set their own answers in their own stand-in.
. "$REPO_ROOT/scripts/lib/gh-issue-testlib.sh"
gh_issue_stand_in "$WORK/claim-gh"

# tokens <json array> -- a tokens file in a private directory outside the work
# tree, as SKILL.md has the agent write it.
tokens() {
    local d
    d=$(cd "$FIXREPO" && bash "$KOTO_OPEN" --alloc-dir)
    printf '%s' "$1" > "$d/tokens.json"
    TOKENS="$d/tokens.json"
}

# --- engine-free: this script's own refusals -----------------------------------

STUB_BIN="$WORK/stub-bin"
mkdir -p "$STUB_BIN"
cat > "$STUB_BIN/koto" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${KOTO_STUB_LOG:?}"
exit 1
STUB
chmod +x "$STUB_BIN/koto"

own_refusal() { # own_refusal <label> <json tokens>
    : > "$WORK/stub.log"
    tokens "$2"
    OUT=$(cd "$FIXREPO" && KOTO_STUB_LOG="$WORK/stub.log" PATH="$STUB_BIN:$PATH" \
        bash "$OPEN" --workflow issue_7 --var ISSUE_NUMBER=7 --var ARTIFACT_PREFIX=issue_7 "$TOKENS" 2>/dev/null)
    RC=$?
    if [ "$RC" -eq 64 ] && [ "$OUT" = "error=usage" ] && [ ! -s "$WORK/stub.log" ] && [ ! -e "$(dirname "$TOKENS")" ]; then
        pass "own refusal: $1 (exit 64, no koto call, tokens file and its directory removed)"
    else
        fail "own refusal: $1: exit $RC, out [$OUT], koto calls [$(cat "$WORK/stub.log")]"
    fi
}
own_refusal "--koto-leg with no colon" '["7","--koto-leg=abc"]'
own_refusal "--koto-leg naming another leg" '["7","--koto-leg=req1:execute"]'
own_refusal "--koto-leg with an empty request id" '["7","--koto-leg=:work-on"]'
own_refusal "--koto-leg with an uppercase request id" '["7","--koto-leg=REQ:work-on"]'
own_refusal "a bare --koto-leg" '["7","--koto-leg"]'
own_refusal "--koto-leg given twice" '["7","--koto-leg=r1:work-on","--koto-leg","r2:work-on"]'
own_refusal "a tokens file that is not an array of strings" '{"leg":"r1:work-on"}'
own_refusal "--koto-leg on a plan-backed child" '["--","plan-backed","github","7","--koto-leg=r1:work-on"]'
own_refusal "--koto-leg on a PLAN path" '["docs/plans/PLAN-x.md","--koto-leg=r1:work-on"]'
printf -- '---\nschema: plan/v1\n---\n# a plan\n' > "$FIXREPO/roadmap-plan.md"
own_refusal "--koto-leg on a .md file with plan/v1 frontmatter" '["roadmap-plan.md","--koto-leg=r1:work-on"]'
# A step plan is a plan too, by its frontmatter alone: the copy's name does not
# start with PLAN-.
cp "$SCRIPT_DIR/testdata/PLAN-v2-single-pr.md" "$FIXREPO/step-plan.md"
own_refusal "--koto-leg on a .md file with plan/v2 frontmatter" '["step-plan.md","--koto-leg=r1:work-on"]'
# A deferral to hosted CI needs its reason (#1012).
own_refusal "--verification=hosted-ci with no reason" '["7","--verification=hosted-ci","--koto-leg=r1:work-on"]'
own_refusal "--verification=hosted-ci with an empty reason" '["7","--verification=hosted-ci","--verification-reason=","--koto-leg=r1:work-on"]'
own_refusal "--verification=hosted-ci with no reason, without --koto-leg" '["7","--verification=hosted-ci"]'
own_refusal "--koto-leg given twice, the second a bare value" '["7","--koto-leg=r1:work-on","--koto-leg"]'

# A reason with a character outside koto's variable allowlist (#1019): refused
# before any koto call, and the message names the characters, JSON-quoted and
# sorted, and the rule.
# reason_refusal <label> <reason> <the characters as the message lists them> [token]...
# The tokens are "7", the given tokens, then --verification-reason=<reason>.
reason_refusal() {
    local label="$1" reason="$2" want="$3"
    shift 3
    : > "$WORK/stub.log"
    # The tokens reach jq as input lines, never as its arguments: jq takes a
    # --verification=... argument for one of its own options, even after --args.
    # Only the reason can hold a newline, and it goes in through --arg.
    tokens "$(printf '%s\n' 7 "$@" | jq -R . | jq -sc --arg r "$reason" '. + ["--verification-reason=" + $r]')"
    OUT=$(cd "$FIXREPO" && KOTO_STUB_LOG="$WORK/stub.log" PATH="$STUB_BIN:$PATH" \
        bash "$OPEN" --workflow issue_7 --var ISSUE_NUMBER=7 --var ARTIFACT_PREFIX=issue_7 "$TOKENS" 2>"$WORK/stderr")
    RC=$?
    ERR=$(cat "$WORK/stderr")
    if [ "$RC" -eq 64 ] && [ "$OUT" = "error=usage" ] && [ ! -s "$WORK/stub.log" ] && [ ! -e "$(dirname "$TOKENS")" ]; then
        pass "reason refusal: $label (exit 64, no koto call, tokens file and its directory removed)"
    else
        fail "reason refusal: $label: exit $RC, out [$OUT], koto calls [$(cat "$WORK/stub.log")]"
    fi
    case "$ERR" in
        *"in a variable value: $want. A reason may use only letters, digits, spaces and . _ / : @ + -"*"apostrophes and commas are not among them"*)
            pass "reason refusal: $label: the message names $want and the allowed characters" ;;
        *) fail "reason refusal: $label: want $want named, message [$ERR]" ;;
    esac
}
reason_refusal "an apostrophe and a comma, under --koto-leg" "host can't run suites, CI only" '"'"'"'" ","' \
    --verification=hosted-ci --koto-leg=r1:work-on
reason_refusal "the same reason without --koto-leg" "host can't run suites, CI only" '"'"'"'" ","' \
    --verification=hosted-ci
reason_refusal "a newline" "$(printf 'two\nlines')" '"\n"' --verification=hosted-ci --koto-leg=r1:work-on
EMDASH=$(printf '\342\200\224')
reason_refusal "a non-ASCII dash" "host in a window $EMDASH CI only" "\"$EMDASH\"" \
    --verification=hosted-ci --koto-leg=r1:work-on
reason_refusal "a reason given with --verification=local" "CI only; see #1019" '"#" ";"' \
    --verification=local --koto-leg=r1:work-on
reason_refusal "an earlier occurrence, though the last one fits" "host is too small for the suites" '","' \
    --verification=hosted-ci --verification-reason=x,y --koto-leg=r1:work-on

# A partial delivery (#1736): refused before any koto call when it has no
# reason, a reason with a character outside koto's allowlist, or no single
# issue-backed run to leave open, and the message says which.
# delivery_refusal <label> <message substring> <json tokens> [opener args]...
# Without opener args the run is issue-backed: issue_7 with ISSUE_NUMBER=7.
delivery_refusal() {
    local label="$1" want="$2" t="$3"
    shift 3
    [ "$#" -gt 0 ] || set -- --workflow issue_7 --var ISSUE_NUMBER=7 --var ARTIFACT_PREFIX=issue_7
    : > "$WORK/stub.log"
    tokens "$t"
    OUT=$(cd "$FIXREPO" && KOTO_STUB_LOG="$WORK/stub.log" PATH="$STUB_BIN:$PATH" \
        bash "$OPEN" "$@" "$TOKENS" 2>"$WORK/stderr")
    RC=$?
    ERR=$(cat "$WORK/stderr")
    if [ "$RC" -eq 64 ] && [ "$OUT" = "error=usage" ] && [ ! -s "$WORK/stub.log" ] && [ ! -e "$(dirname "$TOKENS")" ]; then
        pass "delivery refusal: $label (exit 64, no koto call, tokens file and its directory removed)"
    else
        fail "delivery refusal: $label: exit $RC, out [$OUT], koto calls [$(cat "$WORK/stub.log")]"
    fi
    case "$ERR" in
        *"$want"*) pass "delivery refusal: $label: the message says [$want]" ;;
        *) fail "delivery refusal: $label: want [$want] in the message, got [$ERR]" ;;
    esac
}
NO_REASON="--delivery=partial needs --delivery-reason=<why>"
delivery_refusal "--delivery=partial with no reason" "$NO_REASON" '["7","--delivery=partial"]'
delivery_refusal "--delivery=partial with no reason, under --koto-leg" "$NO_REASON" \
    '["7","--delivery=partial","--koto-leg=r1:work-on"]'
delivery_refusal "--delivery=partial with an empty reason" "$NO_REASON" \
    '["7","--delivery=partial","--delivery-reason="]'
delivery_refusal "--delivery=partial with an empty reason, under --koto-leg" "$NO_REASON" \
    '["7","--delivery=partial","--delivery-reason=","--koto-leg=r1:work-on"]'
delivery_refusal "--delivery=partial whose last reason is empty" "$NO_REASON" \
    '["7","--delivery=partial","--delivery-reason=step 1 of 2","--delivery-reason="]'
delivery_refusal "--delivery=partial with a bare --delivery-reason" "$NO_REASON" \
    '["7","--delivery=partial","--delivery-reason"]'

BAD_CHARS="--delivery-reason has characters koto does not accept in a variable value: \",\". A reason may use only letters, digits, spaces and . _ / : @ + -"
delivery_refusal "a --delivery-reason with a comma" "$BAD_CHARS" \
    '["7","--delivery=partial","--delivery-reason=step 1, validator side"]'
delivery_refusal "a --delivery-reason with a comma, under --koto-leg" "$BAD_CHARS" \
    '["7","--delivery=partial","--delivery-reason=step 1, validator side","--koto-leg=r1:work-on"]'
delivery_refusal "a --delivery-reason with a comma, given alone" "$BAD_CHARS" \
    '["7","--delivery-reason=step 1, validator side"]'
delivery_refusal "a --delivery-reason with a comma, with --delivery=closes" "$BAD_CHARS" \
    '["7","--delivery=closes","--delivery-reason=step 1, validator side"]'
delivery_refusal "a --delivery-reason with a comma on a free-form run" "$BAD_CHARS" \
    '["tidy notes","--delivery-reason=step 1, validator side"]' --workflow task_tidy --var ARTIFACT_PREFIX=task_tidy
delivery_refusal "the delivery reason's message gives a reworded example" \
    "Reword it, for example: --delivery-reason=step 1 of 2: validator side" \
    '["7","--delivery=partial","--delivery-reason=it'"'"'s step 1"]'
# Both reasons bad: each flag gets its own line.
tokens '["7","--verification=hosted-ci","--verification-reason=CI only, sorry","--delivery=partial","--delivery-reason=step 1; more later"]'
(cd "$FIXREPO" && KOTO_STUB_LOG="$WORK/stub.log" PATH="$STUB_BIN:$PATH" \
    bash "$OPEN" --workflow issue_7 --var ISSUE_NUMBER=7 --var ARTIFACT_PREFIX=issue_7 "$TOKENS" >/dev/null 2>"$WORK/stderr")
case "$(cat "$WORK/stderr")" in
    *"--verification-reason has characters koto does not accept in a variable value: \",\""*"--delivery-reason has characters koto does not accept in a variable value: \";\""*)
        pass "both reasons with bad characters: one line for each flag, verification first" ;;
    *) fail "both reasons with bad characters: message [$(cat "$WORK/stderr")]" ;;
esac

NOT_ISSUE="--delivery=partial needs an issue-backed run (an ISSUE_NUMBER --var)"
delivery_refusal "--delivery=partial on a free-form run" "$NOT_ISSUE" \
    '["tidy notes","--delivery=partial","--delivery-reason=step 1 of 2"]' --workflow task_tidy --var ARTIFACT_PREFIX=task_tidy
delivery_refusal "--delivery=partial on a free-form run, under --koto-leg" "$NOT_ISSUE" \
    '["tidy notes","--delivery=partial","--delivery-reason=step 1 of 2","--koto-leg=r1:work-on"]' \
    --workflow task_tidy --var ARTIFACT_PREFIX=task_tidy
delivery_refusal "--delivery=partial with an empty ISSUE_NUMBER" "$NOT_ISSUE" \
    '["7","--delivery=partial","--delivery-reason=step 1 of 2"]' \
    --workflow issue_7 --var ISSUE_NUMBER= --var ARTIFACT_PREFIX=issue_7

ON_PLAN="--delivery=partial does not apply to a PLAN"
delivery_refusal "--delivery=partial with a PLAN path among the tokens" "$ON_PLAN (docs/plans/PLAN-x.md)" \
    '["docs/plans/PLAN-x.md","--delivery=partial","--delivery-reason=step 1 of 2"]'
delivery_refusal "--delivery=partial with a .md file with plan/v1 frontmatter" "$ON_PLAN (roadmap-plan.md)" \
    '["roadmap-plan.md","--delivery=partial","--delivery-reason=step 1 of 2"]'
delivery_refusal "--delivery=partial with a .md file with plan/v2 frontmatter" "$ON_PLAN (step-plan.md)" \
    '["step-plan.md","--delivery=partial","--delivery-reason=step 1 of 2"]'
# Under --koto-leg a PLAN path is the leg's own refusal, which comes first.
delivery_refusal "--delivery=partial with a PLAN path, under --koto-leg" "--koto-leg does not apply to a PLAN" \
    '["docs/plans/PLAN-x.md","--delivery=partial","--delivery-reason=step 1 of 2","--koto-leg=r1:work-on"]'

: > "$WORK/stub.log"
OUT=$(cd "$FIXREPO" && KOTO_STUB_LOG="$WORK/stub.log" PATH="$STUB_BIN:$PATH" \
    bash "$OPEN" --workflow issue_7 "$WORK/missing.json" 2>/dev/null)
[ $? -eq 64 ] && [ ! -s "$WORK/stub.log" ] && pass "own refusal: a missing tokens file" \
    || fail "missing tokens file: out [$OUT]"

# The pairs the tokens become, read from a stub that keeps a copy of the vars
# file koto would have been handed (koto-open.sh removes the original). The
# stub answers every other call (the ledger read) as an absent key.
PAIRS_BIN="$WORK/pairs-bin"
mkdir -p "$PAIRS_BIN"
cat > "$PAIRS_BIN/koto" <<'STUB'
#!/usr/bin/env bash
prev=""
for a in "$@"; do
    [ "$prev" = "--vars-file" ] && cp -- "$a" "${KOTO_STUB_VARS:?}"
    prev="$a"
done
exit 1
STUB
chmod +x "$PAIRS_BIN/koto"
pairs_of() { # pairs_of <json tokens>
    rm -f "$WORK/vars.json"
    tokens "$1"
    (cd "$FIXREPO" && KOTO_STUB_VARS="$WORK/vars.json" PATH="$PAIRS_BIN:$PATH" \
        bash "$OPEN" --workflow issue_7 --var ISSUE_NUMBER=7 --var ARTIFACT_PREFIX=issue_7 "$TOKENS" >/dev/null 2>&1)
}
pairs_of '["7","--koto-leg=r1:work-on"]'
eq "no bound flags: the pairs are the ones before the flags existed" \
    '["ISSUE_NUMBER","ARTIFACT_PREFIX","PLUGIN_ROOT"]' "$(jq -c 'map(.[0])' "$WORK/vars.json" 2>/dev/null)"
pairs_of '["7","--review-floor=standard","--review-ceiling=full","--koto-leg=r1:work-on"]'
eq "--review-floor=standard --review-ceiling=full: the bound pairs" \
    '[["REVIEW_FLOOR","standard"],["REVIEW_CEILING","full"]]' \
    "$(jq -c 'map(select(.[0] | startswith("REVIEW_")))' "$WORK/vars.json" 2>/dev/null)"
pairs_of '["7","--review-floor=light","--review-floor=full","--review-ceiling","--koto-leg=r1:work-on"]'
eq "a repeat is two pairs and a bare flag its literal token, both left to koto" \
    '[["REVIEW_FLOOR","light"],["REVIEW_FLOOR","full"],["REVIEW_CEILING","--review-ceiling"]]' \
    "$(jq -c 'map(select(.[0] | startswith("REVIEW_")))' "$WORK/vars.json" 2>/dev/null)"
pairs_of '["7","--verification=hosted-ci","--verification-reason=host is too small for the suites","--koto-leg=r1:work-on"]'
eq "--verification=hosted-ci with a reason: the deferral pairs, the reason one value" \
    '[["VERIFICATION","hosted-ci"],["VERIFICATION_DEFERRAL_REASON","host is too small for the suites"]]' \
    "$(jq -c 'map(select(.[0] | startswith("VERIFICATION")))' "$WORK/vars.json" 2>/dev/null)"
pairs_of '["7","--verification=hosted-ci","--verification-reason=CI only: v1.2_rc+build@host/x - 02:40Z","--koto-leg=r1:work-on"]'
eq "a reason using every allowed punctuation mark passes through unchanged" \
    '[["VERIFICATION","hosted-ci"],["VERIFICATION_DEFERRAL_REASON","CI only: v1.2_rc+build@host/x - 02:40Z"]]' \
    "$(jq -c 'map(select(.[0] | startswith("VERIFICATION")))' "$WORK/vars.json" 2>/dev/null)"
pairs_of '["7","--verification=local","--koto-leg=r1:work-on"]'
eq "--verification=local needs no reason" \
    '[["VERIFICATION","local"]]' \
    "$(jq -c 'map(select(.[0] | startswith("VERIFICATION")))' "$WORK/vars.json" 2>/dev/null)"
pairs_of '["7","--ci-wait=all","--koto-leg=r1:work-on"]'
eq "--ci-wait=all: the CI_WAIT pair, the opt-out from the relevant set" \
    '[["CI_WAIT","all"]]' \
    "$(jq -c 'map(select(.[0] == "CI_WAIT"))' "$WORK/vars.json" 2>/dev/null)"
pairs_of '["7","--delivery=partial","--delivery-reason=step 1 of 2: validator side","--koto-leg=r1:work-on"]'
eq "--delivery=partial with a reason: the delivery pairs, the reason one value" \
    '[["DELIVERY","partial"],["DELIVERY_REASON","step 1 of 2: validator side"]]' \
    "$(jq -c 'map(select(.[0] | startswith("DELIVERY")))' "$WORK/vars.json" 2>/dev/null)"
pairs_of '["7","--delivery-reason=step 1 of 2: validator side","--koto-leg=r1:work-on"]'
eq "--delivery-reason alone: passed on, for koto to keep and the run to ignore" \
    '[["DELIVERY_REASON","step 1 of 2: validator side"]]' \
    "$(jq -c 'map(select(.[0] | startswith("DELIVERY")))' "$WORK/vars.json" 2>/dev/null)"
pairs_of '["7","--delivery=closes","--delivery-reason=step 1 of 2: validator side","--koto-leg=r1:work-on"]'
eq "--delivery=closes with a reason: both pairs, no refusal" \
    '[["DELIVERY","closes"],["DELIVERY_REASON","step 1 of 2: validator side"]]' \
    "$(jq -c 'map(select(.[0] | startswith("DELIVERY")))' "$WORK/vars.json" 2>/dev/null)"
pairs_of '["7","--delivery","--koto-leg=r1:work-on"]'
eq "a bare --delivery is its literal token, left to koto" \
    '[["DELIVERY","--delivery"]]' \
    "$(jq -c 'map(select(.[0] | startswith("DELIVERY")))' "$WORK/vars.json" 2>/dev/null)"

# The plain open (no --koto-leg) hands koto the same pairs.
pairs_of '["7"]'
eq "no --koto-leg, no bound flags: the pairs are the ones before the flags existed" \
    '["ISSUE_NUMBER","ARTIFACT_PREFIX","PLUGIN_ROOT"]' "$(jq -c 'map(.[0])' "$WORK/vars.json" 2>/dev/null)"
pairs_of '["7","--review-floor=standard","--review-ceiling=full"]'
eq "no --koto-leg: the bound pairs" \
    '[["REVIEW_FLOOR","standard"],["REVIEW_CEILING","full"]]' \
    "$(jq -c 'map(select(.[0] | startswith("REVIEW_")))' "$WORK/vars.json" 2>/dev/null)"
pairs_of '["7","--review-floor=light","--review-floor=full","--review-ceiling"]'
eq "no --koto-leg: a repeat is two pairs and a bare flag its literal token" \
    '[["REVIEW_FLOOR","light"],["REVIEW_FLOOR","full"],["REVIEW_CEILING","--review-ceiling"]]' \
    "$(jq -c 'map(select(.[0] | startswith("REVIEW_")))' "$WORK/vars.json" 2>/dev/null)"
pairs_of '["7","--verification=hosted-ci","--verification-reason=host is too small for the suites"]'
eq "no --koto-leg: the deferral pairs, the reason one value" \
    '[["VERIFICATION","hosted-ci"],["VERIFICATION_DEFERRAL_REASON","host is too small for the suites"]]' \
    "$(jq -c 'map(select(.[0] | startswith("VERIFICATION")))' "$WORK/vars.json" 2>/dev/null)"
pairs_of '["7","--delivery=partial","--delivery-reason=step 1 of 2: validator side"]'
eq "no --koto-leg: the delivery pairs, the reason one value" \
    '[["DELIVERY","partial"],["DELIVERY_REASON","step 1 of 2: validator side"]]' \
    "$(jq -c 'map(select(.[0] | startswith("DELIVERY")))' "$WORK/vars.json" 2>/dev/null)"
pairs_of '["7","--delivery-reason=step 1 of 2: validator side"]'
eq "no --koto-leg: --delivery-reason alone is passed on" \
    '[["DELIVERY_REASON","step 1 of 2: validator side"]]' \
    "$(jq -c 'map(select(.[0] | startswith("DELIVERY")))' "$WORK/vars.json" 2>/dev/null)"
pairs_of '["docs/plans/PLAN-x.md","--delivery=closes"]'
eq "no --koto-leg: a PLAN path with --delivery=closes is not refused" \
    '[["DELIVERY","closes"]]' \
    "$(jq -c 'map(select(.[0] | startswith("DELIVERY")))' "$WORK/vars.json" 2>/dev/null)"

# --- the plain open: no --koto-leg ---------------------------------------------
#
# The real koto-open.sh over a stub that logs every call, keeps a copy of the
# vars file, and answers init with a new session, or with koto's session_live
# refusal when PLAIN_LIVE is set (a name in use).
PLAIN_BIN="$WORK/plain-bin"
mkdir -p "$PLAIN_BIN"
cat > "$PLAIN_BIN/koto" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${KOTO_STUB_LOG:?}"
[ "${1:-}" = init ] || exit 1
prev=""
for a in "$@"; do
    [ "$prev" = "--vars-file" ] && cp -- "$a" "${KOTO_STUB_VARS:?}"
    prev="$a"
done
if [ -n "${PLAIN_LIVE:-}" ]; then
    printf '{"error":"session %s already exists and is running","code":"session_live","command":"init"}\n' "${2:-}"
    exit 2
fi
printf '{"outcome":"created"}\n'
exit 0
STUB
chmod +x "$PLAIN_BIN/koto"
plain_open() { # plain_open <json tokens> [opener args]...
    local t="$1"
    shift
    : > "$WORK/stub.log"
    rm -f "$WORK/vars.json"
    tokens "$t"
    OUT=$(cd "$FIXREPO" && KOTO_STUB_LOG="$WORK/stub.log" KOTO_STUB_VARS="$WORK/vars.json" PATH="$PLAIN_BIN:$PATH" \
        bash "$OPEN" "$@" "$TOKENS" 2>"$WORK/stderr")
    RC=$?
    ERR=$(cat "$WORK/stderr")
    CALLS=$(not_records < "$WORK/stub.log")
}

plain_open '["7"]' --workflow issue_7 --var ISSUE_NUMBER=7 --var ARTIFACT_PREFIX=issue_7
eq "the plain open: exit 0" 0 "$RC"
eq "the plain open: opened=new, then session=" "opened=new
session=issue_7" "$OUT"
eq "the plain open: one koto call, an init of the session from work-on.md" 1 "$(printf '%s\n' "$CALLS" | grep -c .)"
case "$CALLS" in
    "init issue_7 --template "*"/koto-templates/work-on.md --vars-file "*) pass "the plain open: an init of issue_7 from work-on.md with --vars-file" ;;
    *) fail "the plain open: koto calls [$CALLS]" ;;
esac
case "$CALLS" in
    *--attach-live*|*--koto-leg*) fail "the plain open: --attach-live or --koto-leg reached koto: [$CALLS]" ;;
    *) pass "the plain open: neither --attach-live nor --koto-leg reaches koto" ;;
esac
eq "the plain open: the --var pairs and PLUGIN_ROOT reach koto" \
    '[["ISSUE_NUMBER","7"],["ARTIFACT_PREFIX","issue_7"],["PLUGIN_ROOT","/koto-probe"]]' \
    "$(jq -c . "$WORK/vars.json" 2>/dev/null)"
eq "the plain open: the tokens file and its directory are removed" no "$([ -e "$(dirname "$TOKENS")" ] && echo yes || echo no)"

plain_open '["fix the login timeout","--review-floor=standard","--verification=hosted-ci","--verification-reason=host is too small for the suites"]' \
    --workflow task_fix-login-timeout --var ARTIFACT_PREFIX=task_fix-login-timeout
eq "the plain open, free-form with a bound and a deferral: exit 0" 0 "$RC"
eq "the plain open, free-form: the pairs koto is handed" \
    '[["ARTIFACT_PREFIX","task_fix-login-timeout"],["REVIEW_FLOOR","standard"],["VERIFICATION","hosted-ci"],["VERIFICATION_DEFERRAL_REASON","host is too small for the suites"],["PLUGIN_ROOT","/koto-probe"]]' \
    "$(jq -c . "$WORK/vars.json" 2>/dev/null)"

# A name in use: koto's refusal passes through, and no session= line follows.
PLAIN_LIVE=1 plain_open '["7"]' --workflow issue_7 --var ISSUE_NUMBER=7 --var ARTIFACT_PREFIX=issue_7
eq "the plain open of a live session: exit 2" 2 "$RC"
eq "the plain open of a live session: koto's refusal, no session= line" "refused=session_live" "$OUT"
case "$CALLS" in
    *--attach-live*) fail "the plain open of a live session: it tried to attach: [$CALLS]" ;;
    "init issue_7 "*) pass "the plain open of a live session: one init, no attach" ;;
    *) fail "the plain open of a live session: koto calls [$CALLS]" ;;
esac
case "$ERR" in *"already exists"*) pass "the plain open of a live session: koto's message reaches stderr" ;; *) fail "the plain open of a live session: stderr [$ERR]" ;; esac

# A multi-pr PLAN run opens each issue here with the PLAN path in its tokens;
# only under --koto-leg is that refused.
plain_open '["docs/plans/PLAN-x.md"]' --workflow issue_7 --var ISSUE_NUMBER=7 --var ARTIFACT_PREFIX=issue_7
eq "the plain open with a PLAN path among the tokens: exit 0" 0 "$RC"
eq "the plain open with a PLAN path among the tokens: opened" "opened=new
session=issue_7" "$OUT"

# --dispatched-by works without the leg too.
plain_open '["7"]' --workflow issue_7 --var ISSUE_NUMBER=7 --var ARTIFACT_PREFIX=issue_7 --dispatched-by ../x
eq "the plain open: a malformed --dispatched-by is still refused" "64|error=usage|" "$RC|$OUT|$CALLS"

# --- the unit.mode event field --------------------------------------------------
#
# A copy of the script runs in a tree beside a stand-in scripts/koto-open.sh
# that logs the session and every argument after the args file, one per line,
# and opens. A stand-in review-level.sh reads no level, and a stand-in
# fix-kind.sh no kind.
MODE_TREE="$WORK/mode-tree"
mkdir -p "$MODE_TREE/skills/work-on/scripts" "$MODE_TREE/skills/work-on/koto-templates" "$MODE_TREE/scripts/lib"
cp "$OPEN" "$MODE_TREE/skills/work-on/scripts/work-on-open.sh"
cp "$REPO_ROOT/scripts/lib/verification-deferral.sh" "$REPO_ROOT/scripts/lib/dispatch-link.sh" "$MODE_TREE/scripts/lib/"
# The claim read an issue-backed open makes first, answered free by the stand-in.
cp "$REPO_ROOT/scripts/unit-claim.sh" "$MODE_TREE/scripts/" && cp "$REPO_ROOT/scripts/lib/claim-state.sh" "$MODE_TREE/scripts/lib/"
# The held-pull-request setting and the fleet id, read and recorded at entry.
cp "$REPO_ROOT/scripts/held-setting.sh" "$REPO_ROOT/scripts/fleet-id.sh" "$MODE_TREE/scripts/"
printf '#!/usr/bin/env bash\nexit 0\n' > "$MODE_TREE/skills/work-on/scripts/review-level.sh"
printf '#!/usr/bin/env bash\nexit 0\n' > "$MODE_TREE/skills/work-on/scripts/fix-kind.sh"
cat > "$MODE_TREE/scripts/koto-open.sh" <<'STUB'
#!/usr/bin/env bash
session="$1" args="$3"
shift 3
{ printf '%s\n' "$session"; for a in "$@"; do printf '%s\n' "$a"; done; } > "${OPEN_ARGV:?}"
rm -f -- "$args" "$(dirname -- "$args")/.koto-open-alloc"
rmdir -- "$(dirname -- "$args")" 2>/dev/null
printf 'opened=new\n'
exit 0
STUB
mode_open() { # mode_open <json tokens> [opener args]...
    local t="$1"
    shift
    rm -f "$WORK/open-argv"
    tokens "$t"
    OUT=$(cd "$FIXREPO" && OPEN_ARGV="$WORK/open-argv" \
        bash "$MODE_TREE/skills/work-on/scripts/work-on-open.sh" "$@" "$TOKENS" 2>/dev/null)
    RC=$?
    ARGV=$(tr '\n' ' ' < "$WORK/open-argv" 2>/dev/null)
}
mode_open '["7"]' --workflow issue_7 --var ISSUE_NUMBER=7 --var ARTIFACT_PREFIX=issue_7
eq "issue-backed, no --koto-leg: koto-open.sh gets unit.mode=issue_backed and no leg" \
    "0|issue_7 --event-field unit.mode=issue_backed " "$RC|$ARGV"
mode_open '["7","--koto-leg=r1:work-on"]' --workflow issue_7 --var ISSUE_NUMBER=7 --var ARTIFACT_PREFIX=issue_7
eq "issue-backed under --koto-leg: koto-open.sh gets the leg and unit.mode=issue_backed" \
    "0|issue_7 --attach-live --koto-leg r1:work-on --event-field unit.mode=issue_backed " "$RC|$ARGV"
mode_open '["7"]' --workflow issue_7 --var ISSUE_NUMBER=7 --var ARTIFACT_PREFIX=issue_7 --var ISSUE_REPO=acme/tracker
eq "an issue in another repository: still unit.mode=issue_backed" \
    "0|issue_7 --event-field unit.mode=issue_backed " "$RC|$ARGV"
mode_open '["tidy notes.md"]' --workflow task_tidy --var ARTIFACT_PREFIX=task_tidy
eq "free-form, no --koto-leg: koto-open.sh gets unit.mode=free_form" \
    "0|task_tidy --event-field unit.mode=free_form " "$RC|$ARGV"
mode_open '["tidy notes.md","--koto-leg","r2:work-on"]' --workflow task_tidy --var ARTIFACT_PREFIX=task_tidy
eq "free-form under --koto-leg: koto-open.sh gets the leg and unit.mode=free_form" \
    "0|task_tidy --attach-live --koto-leg r2:work-on --event-field unit.mode=free_form " "$RC|$ARGV"

# --- a failed review-level read (#1325) ----------------------------------------
#
# A stub whose ledger read fails the way $LEVEL_FAIL says, logging every call
# and keeping a copy of any vars file it is handed:
#   bound-elsewhere  `context exists` answers koto's refusal JSON on stdout,
#                    exit 1, as a session bound to another workspace does;
#                    review-level.sh takes the exit as an absent key and the
#                    JSON reaches its output
#   unreadable       `context exists` says yes and `context get` fails, so
#                    review-level.sh level itself exits non-zero
LEVEL_BIN="$WORK/level-bin"
mkdir -p "$LEVEL_BIN"
cat > "$LEVEL_BIN/koto" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${KOTO_STUB_LOG:?}"
case "${1:-} ${2:-}" in
    "context exists")
        case "${LEVEL_FAIL:-}" in
            bound-elsewhere)
                printf '{"error":{"code":"session_bound_elsewhere","message":"session %s is bound to another workspace"}}\n' "${3:-}"
                exit 1 ;;
            unreadable) exit 0 ;;
            held-elsewhere)
                printf '{"code":"session_unlocated","command":"context exists","error":"session_unlocated: session '"'"'%s'"'"' has no copy on this host and the bucket holds none under this directory'"'"'s prefix b04857cbacbe6c90, so nothing was read; run the command from the directory the session was started in","locations":["b04857cbacbe6c90"],"reason":"no_local_copy","session":"%s"}\n' "${3:-}" "${3:-}"
                exit 2 ;;
            recorded-mismatch)
                printf '{"code":"session_unlocated","command":"context exists","error":"session_unlocated: session '"'"'%s'"'"' records its copy under prefix b04857cbacbe6c90, but the copy there is missing","locations":["b04857cbacbe6c90"],"reason":"recorded_copy_mismatch","session":"%s"}\n' "${3:-}" "${3:-}"
                exit 2 ;;
            lookup-failed)
                printf '{"code":"session_lookup_failed","command":"context exists","error":"session '"'"'%s'"'"' has no copy on this host, and koto can'"'"'t tell whether the bucket holds it","index":"unknown","reason":"unreachable","session":"%s"}\n' "${3:-}" "${3:-}"
                exit 3 ;;
            kind-*) [ "${4:-}" = fix_kind.jsonl ] && exit 0 ;;
        esac
        exit 1 ;;
    "context get")
        case "${LEVEL_FAIL:-}:${4:-}" in
            kind-fix:fix_kind.jsonl)
                printf '{"ts":"t","event":"determine","kind":"fix","source":"label:bug"}\n'; exit 0 ;;
            kind-odd:fix_kind.jsonl)
                printf '{"ts":"t","event":"determine","kind":"odd","source":"label:bug"}\n'; exit 0 ;;
        esac
        exit 1 ;;
esac
prev=""
for a in "$@"; do
    [ "$prev" = "--vars-file" ] && cp -- "$a" "${KOTO_STUB_VARS:?}"
    prev="$a"
done
printf '{"outcome":"created"}\n'
exit 0
STUB
chmod +x "$LEVEL_BIN/koto"
level_fail_open() { # level_fail_open <mode> <json tokens>
    : > "$WORK/stub.log"
    rm -f "$WORK/vars.json"
    tokens "$2"
    OUT=$(cd "$FIXREPO" && KOTO_STUB_LOG="$WORK/stub.log" KOTO_STUB_VARS="$WORK/vars.json" LEVEL_FAIL="$1" \
        PATH="$LEVEL_BIN:$PATH" bash "$OPEN" --workflow issue_7 --var ISSUE_NUMBER=7 --var ARTIFACT_PREFIX=issue_7 \
        "$TOKENS" 2>"$WORK/stderr")
    RC=$?
    ERR=$(cat "$WORK/stderr")
    INITS=$(grep '^init ' "$WORK/stub.log")
}
for mode in bound-elsewhere unreadable; do
    level_fail_open "$mode" '["7","--koto-leg=r1:work-on"]'
    if [ "$RC" -eq 66 ] && [ "$OUT" = "failed=level_unreadable" ] && [ -z "$INITS" ] \
        && [ ! -e "$WORK/vars.json" ] && [ ! -e "$(dirname "$TOKENS")" ]; then
        pass "a failed level read ($mode) under --koto-leg: exit 66, failed=level_unreadable, no koto init, tokens directory removed"
    else
        fail "a failed level read ($mode) under --koto-leg: exit $RC, out [$OUT], init calls [$INITS], pairs [$(cat "$WORK/vars.json" 2>/dev/null)]"
    fi
    case "$ERR" in
        *"issue_7's review level"*"no koto init"*) pass "a failed level read ($mode): the message names the session and says koto init was not run" ;;
        *) fail "a failed level read ($mode): stderr [$ERR]" ;;
    esac
    # Without --koto-leg the level is never read: the plain open never
    # attaches, so the one koto call is its init.
    level_fail_open "$mode" '["7"]'
    if [ "$RC" -eq 0 ] && [ "$OUT" = "opened=new
session=issue_7" ] && [ -z "$(grep -v '^init ' "$WORK/stub.log" | not_records)" ] && [ -n "$INITS" ] \
        && [ ! -e "$(dirname "$TOKENS")" ]; then
        pass "a failing level read ($mode) without --koto-leg: never run; the plain open goes ahead"
    else
        fail "a failing level read ($mode) without --koto-leg: exit $RC, out [$OUT], koto calls [$(cat "$WORK/stub.log")]"
    fi
done

# A name another directory's prefix holds (#1387): koto 0.37.2 refuses
# `context exists` with session_unlocated, reason no_local_copy, exit 2, when
# the name has no copy here and none under this directory's prefix but another
# prefix holds one. `koto init` checks only this host and this prefix, so the
# open makes a new session here; the level read before it answers the same
# scope, as no session, and the open goes ahead with an empty REVIEW_LEVEL.
level_fail_open held-elsewhere '["7","--koto-leg=r1:work-on"]'
if [ "$RC" -eq 0 ] && [ "$OUT" = "opened=new
session=issue_7" ] && [ -n "$INITS" ] \
    && [ "$(jq -r '[.[] | select(.[0] == "REVIEW_LEVEL")] | length' "$WORK/vars.json" 2>/dev/null)" = 0 ] \
    && [ ! -e "$(dirname "$TOKENS")" ]; then
    pass "a name held only under another directory's prefix under --koto-leg: opened as a new session, no level"
else
    fail "a name held only under another directory's prefix under --koto-leg: exit $RC, out [$OUT], init calls [$INITS], stderr [$ERR], pairs [$(cat "$WORK/vars.json" 2>/dev/null)]"
fi

# Every other refusal still stops the open: another unlocated reason, and a
# lookup koto couldn't finish (session_lookup_failed, exit 3).
for mode in recorded-mismatch lookup-failed; do
    level_fail_open "$mode" '["7","--koto-leg=r1:work-on"]'
    if [ "$RC" -eq 66 ] && [ "$OUT" = "failed=level_unreadable" ] && [ -z "$INITS" ] \
        && [ ! -e "$WORK/vars.json" ] && [ ! -e "$(dirname "$TOKENS")" ]; then
        pass "a refused level read ($mode) under --koto-leg: exit 66, failed=level_unreadable, no koto init"
    else
        fail "a refused level read ($mode) under --koto-leg: exit $RC, out [$OUT], init calls [$INITS], pairs [$(cat "$WORK/vars.json" 2>/dev/null)]"
    fi
done

# --- the unit kind on an attach (#1912) -----------------------------------------
#
# The same stub, with a fix_kind.jsonl ledger and no review-level ledger:
#   kind-fix         the ledger records fix
#   kind-odd         the ledger's kind is neither fix nor change
#   kind-unreadable  the ledger exists but `context get` fails
level_fail_open kind-fix '["7","--koto-leg=r1:work-on"]'
eq "a fix ledger under --koto-leg: exit 0" 0 "$RC"
eq "a fix ledger under --koto-leg: UNIT_KIND=fix is passed" fix \
    "$(jq -r '(map(select(.[0] == "UNIT_KIND") | .[1]) | first) // "<none>"' "$WORK/vars.json" 2>/dev/null)"
eq "a fix ledger under --koto-leg: no REVIEW_LEVEL with no level ledger" "<none>" \
    "$(jq -r '(map(select(.[0] == "REVIEW_LEVEL") | .[1]) | first) // "<none>"' "$WORK/vars.json" 2>/dev/null)"
level_fail_open kind-fix '["7"]'
eq "a fix ledger without --koto-leg: exit 0" 0 "$RC"
eq "a fix ledger without --koto-leg: the kind is never read" "" "$(grep -v '^init ' "$WORK/stub.log" | not_records)"
eq "a fix ledger without --koto-leg: no UNIT_KIND" "<none>" \
    "$(jq -r '(map(select(.[0] == "UNIT_KIND") | .[1]) | first) // "<none>"' "$WORK/vars.json" 2>/dev/null)"
level_fail_open unset '["7","--koto-leg=r1:work-on"]'
eq "no fix-kind ledger under --koto-leg: no UNIT_KIND" "<none>" \
    "$(jq -r '(map(select(.[0] == "UNIT_KIND") | .[1]) | first) // "<none>"' "$WORK/vars.json" 2>/dev/null)"
for mode in kind-odd kind-unreadable; do
    level_fail_open "$mode" '["7","--koto-leg=r1:work-on"]'
    if [ "$RC" -eq 66 ] && [ "$OUT" = "failed=kind_unreadable" ] && [ -z "$INITS" ] \
        && [ ! -e "$WORK/vars.json" ] && [ ! -e "$(dirname "$TOKENS")" ]; then
        pass "a failed kind read ($mode) under --koto-leg: exit 66, failed=kind_unreadable, no koto init, tokens directory removed"
    else
        fail "a failed kind read ($mode) under --koto-leg: exit $RC, out [$OUT], init calls [$INITS], pairs [$(cat "$WORK/vars.json" 2>/dev/null)]"
    fi
    case "$ERR" in
        *"issue_7's unit kind"*"no koto init"*) pass "a failed kind read ($mode): the message names the session and says koto init was not run" ;;
        *) fail "a failed kind read ($mode): stderr [$ERR]" ;;
    esac
done

# --- --dispatched-by: the link after the open ----------------------------------
#
# A stub that opens every session (`init` answers outcome created), records
# every call in $KOTO_STUB_LOG, fails `session link` the first $LINK_FAILS
# times it is called, and keeps the one key it is handed in $LINK_KEYS. It
# holds one session, execute-plan-x; `status` fails for lookup-down as it does
# on a file it can't read, and says "not found" for every other name.
LINK_BIN="$WORK/link-bin"
mkdir -p "$LINK_BIN"
cat > "$LINK_BIN/koto" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${KOTO_STUB_LOG:?}"
case "${1:-} ${2:-}" in
    "init "*) printf '{"outcome":"created"}\n'; exit 0 ;;
    "status execute-plan-x") printf '{"name":"execute-plan-x","is_terminal":false}\n'; exit 0 ;;
    "status lookup-down") printf '{"command":"status","error":"failed to open state file"}\n'; exit 1 ;;
    "status "*) printf '{"command":"status","error":"workflow '"'%s'"' not found"}\n' "$2"; exit 2 ;;
    "session link")
        n=$(cat "$LINK_KEYS/count" 2>/dev/null || echo 0)
        n=$((n + 1))
        printf '%s\n' "$n" > "$LINK_KEYS/count"
        [ "$n" -gt "${LINK_FAILS:-0}" ] || { printf '{"error":"stub"}\n'; exit 1; }
        printf '{"written":true}\n'; exit 0 ;;
    # The two records an open makes are not the link warning.
    "context add") case "${4:-}" in fleet_id|closing_baseline) cat > /dev/null ;; *) cat > "$LINK_KEYS/added" ;; esac; exit 0 ;;
    "context remove") exit 0 ;;
esac
exit 1
STUB
chmod +x "$LINK_BIN/koto"
LINK_KEYS="$WORK/link-keys"
link_open() { # link_open <link failures> [opener args]...
    local fails="$1"
    shift
    : > "$WORK/stub.log"
    rm -rf "$LINK_KEYS"; mkdir -p "$LINK_KEYS"
    tokens '["7","--koto-leg=r1:work-on"]'
    OUT=$(cd "$FIXREPO" && KOTO_STUB_LOG="$WORK/stub.log" LINK_FAILS="$fails" LINK_KEYS="$LINK_KEYS" PATH="$LINK_BIN:$PATH" \
        bash "$OPEN" --workflow issue_7 --var ISSUE_NUMBER=7 --var ARTIFACT_PREFIX=issue_7 "$@" "$TOKENS" 2>"$WORK/stderr")
    RC=$?
    LINKS=$(grep '^session link ' "$WORK/stub.log")
}

link_open 0 --dispatched-by execute-plan-x
eq "--dispatched-by: the open exits 0" 0 "$RC"
eq "--dispatched-by: a link that works prints only the open's lines" "opened=new
session=issue_7" "$OUT"
eq "--dispatched-by: one link call, naming the opened session and the dispatcher" \
    "session link issue_7 --dispatched-by execute-plan-x" "$LINKS"
[ -s "$LINK_KEYS/added" ] && fail "--dispatched-by: a link that works recorded a warning" \
    || pass "--dispatched-by: a link that works records no warning"

link_open 1 --dispatched-by execute-plan-x
eq "--dispatched-by, a link that fails once: exit 0" 0 "$RC"
eq "--dispatched-by, a link that fails once: no warning" "opened=new
session=issue_7" "$OUT"
eq "--dispatched-by, a link that fails once: run twice" 2 "$(printf '%s\n' "$LINKS" | grep -c .)"
[ -s "$LINK_KEYS/added" ] && fail "--dispatched-by: a retry that works recorded a warning" \
    || pass "--dispatched-by: a retry that works records no warning"

link_open 2 --dispatched-by execute-plan-x
eq "--dispatched-by, a link that fails twice: the open's exit code stands" 0 "$RC"
eq "--dispatched-by, a link that fails twice: the warning names the dispatcher, after session=" "opened=new
session=issue_7
warning=link-failed dispatched_by=execute-plan-x" "$OUT"
eq "--dispatched-by, a link that fails twice: tried twice and no more" 2 "$(printf '%s\n' "$LINKS" | grep -c .)"
eq "--dispatched-by, a link that fails twice: recorded in the run's own session" \
    "context add issue_7 session/link-warning" "$(grep '^context add ' "$WORK/stub.log" | not_records)"
eq "--dispatched-by, a link that fails twice: the record's value" "warning=link-failed
dispatched_by=execute-plan-x" "$(cat "$LINK_KEYS/added")"

link_open 0
eq "no --dispatched-by: the open exits 0" 0 "$RC"
eq "no --dispatched-by: the same lines as before" "opened=new
session=issue_7" "$OUT"
eq "no --dispatched-by: no link call" "" "$LINKS"
eq "no --dispatched-by: no key written or removed" "" "$(grep -E '^context (add|remove) ' "$WORK/stub.log" | not_records)"
eq "no --dispatched-by: no name is looked up" "" "$(grep '^status execute-' "$WORK/stub.log")"

# The look at the dispatcher's name, before the open. The notices and the
# refusal are dispatch-link.sh's; scripts/skill-session_test.sh has a case for
# each answer koto gives.
#
# said: the last open's stderr without the lines the same open prints with no
# --dispatched-by, and nothing else left out.
cp "$WORK/stderr" "$WORK/stderr.plain"
said() { awk 'FILENAME == ARGV[1] { plain[$0] = 1; next } !($0 in plain)' "$WORK/stderr.plain" "$WORK/stderr"; }
link_open 0 --dispatched-by execute-plan-x
eq "--dispatched-by a session koto holds: nothing is said about it" "" "$(said)"
eq "--dispatched-by a session koto holds: looked up once, before the open" "status execute-plan-x" \
    "$(grep -E '^(init |status execute-)' "$WORK/stub.log" | sed -n 1p)"
eq "--dispatched-by a session koto holds: looked up once" 1 "$(grep -c '^status execute-' "$WORK/stub.log")"

AWAY=coordinate-roadmap-x-20261024T000000Z
link_open 0 --dispatched-by "$AWAY"
eq "--dispatched-by a coordinator run koto doesn't hold here: the open goes on" "0 opened=new
session=issue_7" "$RC $OUT"
eq "--dispatched-by a coordinator run koto doesn't hold here: linked" "session link issue_7 --dispatched-by $AWAY" "$LINKS"
eq "--dispatched-by a coordinator run koto doesn't hold here: the notice" \
    "work-on-open: koto finds no coordinator run named $AWAY here; it may be on another machine. This doesn't stop the start. To check the name, run \`koto status $AWAY\` where that coordinator runs. If the name is wrong, questions this session passes up may not reach its dispatcher." "$(said)"
link_open 0 --dispatched-by anchor-0a1b2c3d
eq "--dispatched-by an anchor that isn't open yet: linked" "0 session link issue_7 --dispatched-by anchor-0a1b2c3d" "$RC $LINKS"
eq "--dispatched-by an anchor that isn't open yet: the notice" \
    "work-on-open: koto finds no anchor named anchor-0a1b2c3d here. This doesn't stop the start. A link to it works once that anchor is opened. If the name is wrong, questions this session passes up may not reach its dispatcher." "$(said)"
link_open 0 --dispatched-by lookup-down
eq "--dispatched-by a name whose lookup failed: linked" "0 session link issue_7 --dispatched-by lookup-down" "$RC $LINKS"
eq "--dispatched-by a name whose lookup failed: the notice" \
    "work-on-open: koto couldn't say whether it holds lookup-down: failed to open state file. This doesn't stop the start. If the name is wrong, questions this session passes up may not reach its dispatcher." "$(said)"

link_open 0 --dispatched-by lead-1a2b3c4d
eq "--dispatched-by a name koto doesn't hold: refused, exit 64" "64 error=usage" "$RC $OUT"
eq "--dispatched-by a name koto doesn't hold: nothing opened, linked or written" "" \
    "$(grep -E '^(init|next|session link|context add|context remove) ' "$WORK/stub.log")"
eq "--dispatched-by a name koto doesn't hold: the refusal says what to give instead" \
    "work-on-open: --dispatched-by takes the name of a koto session, not of a Claude session, and koto finds no session named lead-1a2b3c4d on this machine. Give the dispatcher's koto session (a coordinator's is its run, coordinate-<scope>-<time>, or its anchor, anchor-<id>), or leave the option out: koto then records the dispatcher itself when it knows it. Nothing was opened or linked." "$(said)"
[ ! -e "$(dirname "$TOKENS")" ] && pass "--dispatched-by a name koto doesn't hold: the tokens file and its directory are removed" \
    || fail "--dispatched-by a name koto doesn't hold: $(dirname "$TOKENS") is left"
# The look is a continuation's only koto call when it refuses the name: the
# waiting session isn't read, rewound or succeeded.
link_open 0 --dispatched-by lead-1a2b3c4d --continue-waiting
eq "--continue-waiting --dispatched-by a name koto doesn't hold: refused, exit 64" "64 error=usage" "$RC $OUT"
eq "--continue-waiting --dispatched-by a name koto doesn't hold: only the look is made" \
    "status lead-1a2b3c4d" "$(cat "$WORK/stub.log")"

# A refused open links nothing.
cat > "$WORK/refuse-bin-koto" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${KOTO_STUB_LOG:?}"
case "${1:-}" in
    init) printf '{"error":"refused","code":"session_terminal"}\n'; exit 2 ;;
esac
exit 1
STUB
mkdir -p "$WORK/refuse-bin"
mv "$WORK/refuse-bin-koto" "$WORK/refuse-bin/koto"
chmod +x "$WORK/refuse-bin/koto"
: > "$WORK/stub.log"
tokens '["7","--koto-leg=r1:work-on"]'
OUT=$(cd "$FIXREPO" && KOTO_STUB_LOG="$WORK/stub.log" PATH="$WORK/refuse-bin:$PATH" \
    bash "$OPEN" --workflow issue_7 --dispatched-by execute-plan-x "$TOKENS" 2>/dev/null)
eq "--dispatched-by on a refused open: koto's refusal passes through" "refused=session_terminal" "$OUT"
eq "--dispatched-by on a refused open: no link call" "" "$(grep '^session link ' "$WORK/stub.log")"

# The refusals of the flag's form: exit 64, error=usage, no koto call.
dispatch_refusal() { # dispatch_refusal <label> <opener args>...
    local label="$1"
    shift
    : > "$WORK/stub.log"
    tokens '["7","--koto-leg=r1:work-on"]'
    OUT=$(cd "$FIXREPO" && KOTO_STUB_LOG="$WORK/stub.log" PATH="$LINK_BIN:$PATH" \
        bash "$OPEN" --workflow issue_7 "$@" "$TOKENS" 2>/dev/null)
    RC=$?
    if [ "$RC" -eq 64 ] && [ "$OUT" = "error=usage" ] && [ ! -s "$WORK/stub.log" ] && [ ! -e "$(dirname "$TOKENS")" ]; then
        pass "own refusal: $label (exit 64, no koto call, tokens file and its directory removed)"
    else
        fail "own refusal: $label: exit $RC, out [$OUT], koto calls [$(cat "$WORK/stub.log")]"
    fi
}
dispatch_refusal "--dispatched-by ../x" --dispatched-by ../x
dispatch_refusal "--dispatched-by -x" --dispatched-by -x
dispatch_refusal "--dispatched-by naming the run itself" --dispatched-by issue_7
dispatch_refusal "--dispatched-by given twice" --dispatched-by a1 --dispatched-by a2

# --- the claim read: an issue held elsewhere is declined before any session ---
#
# Each case gives the claim read its own answer through a gh stand-in of its
# own (scripts/lib/gh-issue-testlib.sh), with the logging koto stub first on
# PATH: a decline makes no koto call at all, so no session can exist, and the
# stand-in's call log shows the one read and no write.
CLAIM_GH="$WORK/claim-cases-gh"
(gh_issue_stand_in "$CLAIM_GH")
claim_open() { # claim_open [opener args]...: an issue-backed open of issue_7
    : > "$WORK/stub.log"
    : > "$CLAIM_GH/calls.log"
    tokens '["7"]'
    [ "$#" -gt 0 ] || set -- --var ISSUE_NUMBER=7 --var ARTIFACT_PREFIX=issue_7
    OUT=$(cd "$FIXREPO" && KOTO_STUB_LOG="$WORK/stub.log" PATH="$STUB_BIN:$CLAIM_GH:$PATH" \
        bash "$OPEN" --workflow issue_7 "$@" "$TOKENS" 2>"$WORK/stderr")
    RC=$?
    KOTO_CALLS=$(cat "$WORK/stub.log")
    GH_READS=$(grep -c '^api graphql' "$CLAIM_GH/calls.log")
    GH_WRITES=$(gh_issue_writes "$CLAIM_GH")
    TOKENS_LEFT=$(ls -A "$(dirname "$TOKENS")" 2>/dev/null)
}
# declined <label> <want stdout>: exit 2, that output, no koto call, one gh
# read, no gh write, and the tokens file and its directory removed.
declined() {
    eq "$1: exit 2" 2 "$RC"
    eq "$1: the refusal" "$2" "$OUT"
    eq "$1: no koto call, so no session" "" "$KOTO_CALLS"
    eq "$1: one claim read" 1 "$GH_READS"
    eq "$1: no gh write" "" "$GH_WRITES"
    eq "$1: the tokens file is removed" "" "$TOKENS_LEFT"
}

gh_issue_claim "$CLAIM_GH" '{"assignees":["someone-else"]}'
claim_open
declined "an issue assigned to another account" "refused=held
holder=someone-else
issue=acme/widgets#7
next=ask @someone-else to unassign acme/widgets#7, or reassign it on GitHub, then re-run"

# A milestone's issue with no assignee of its own, under a roadmap issue
# another account holds, is declined through the roadmap.
gh_issue_claim "$CLAIM_GH" '{"issue_parent":{"number":3,"assignees":["someone-else"]}}'
claim_open
declined "a milestone under a roadmap another account holds" "refused=held
holder=someone-else
issue=acme/widgets#7
next=acme/widgets#7 is held through its roadmap issue acme/widgets#3 by @someone-else; ask them to unassign acme/widgets#3, then re-run"
eq "the read asks for the issue's parent" 1 "$(grep -c -- 'parent { number' "$CLAIM_GH/calls.log")"
gh_issue_claim "$CLAIM_GH" '{"issue_parent":{"number":3,"assignees":["me"]}}'
claim_open
eq "a milestone under the session's own roadmap is not declined: koto init is reached" 1 "$(grep -c '^init issue_7' "$WORK/stub.log")"

gh_issue_claim "$CLAIM_GH" '{"assignees":["someone-else"]}'
claim_open --var ISSUE_NUMBER=7 --var ARTIFACT_PREFIX=issue_7 --var ISSUE_REPO=acme/tracker
eq "an issue in another repository is read there" 1 \
    "$(grep -c -- '-f owner=acme -f repo=tracker' "$CLAIM_GH/calls.log")"
eq "an issue in another repository held elsewhere: refused=held" "2|refused=held" "$RC|$(sed -n 1p <<<"$OUT")"

gh_issue_claim "$CLAIM_GH" '{"assignees":["someone-else"]}'
tokens '["7","--koto-leg=r1:work-on"]'
: > "$WORK/stub.log"
OUT=$(cd "$FIXREPO" && KOTO_STUB_LOG="$WORK/stub.log" PATH="$STUB_BIN:$CLAIM_GH:$PATH" \
    bash "$OPEN" --workflow issue_7 --var ISSUE_NUMBER=7 --var ARTIFACT_PREFIX=issue_7 "$TOKENS" 2>/dev/null)
eq "under --koto-leg a held issue is declined the same way, with no koto call" "2|refused=held|" \
    "$?|$(sed -n 1p <<<"$OUT")|$(cat "$WORK/stub.log")"

gh_issue_claim "$CLAIM_GH" '{"assignees":["me","someone-else"]}'
claim_open
declined "an issue assigned to the login and another account" "refused=held
holder=someone-else
issue=acme/widgets#7
next=unassign one of @me, @someone-else on acme/widgets#7, then re-run"

gh_issue_claim "$CLAIM_GH" '{"closing":[{"number":12,"author":"outsider","association":"NONE"}]}'
claim_open
declined "an unassigned issue with a non-collaborator's open closing pull request" "refused=held
holder=outsider
issue=acme/widgets#7
next=acme/widgets#7 has open pull request https://github.com/acme/widgets/pull/12 by @outsider, not a collaborator; a person closes it or assigns the issue, then re-run"

gh_issue_claim "$CLAIM_GH" '{"state":"CLOSED"}'
claim_open
declined "a closed issue" "refused=done
issue=acme/widgets#7
next=acme/widgets#7 is closed or merged; pick another unit"

gh_issue_claim "$CLAIM_GH" '{"closing":[{"state":"MERGED","merged":true}]}'
claim_open
declined "an issue a merged pull request closed" "refused=done
issue=acme/widgets#7
next=acme/widgets#7 is closed or merged; pick another unit"

gh_issue_claim "$CLAIM_GH" '{"permission":"READ"}'
claim_open
declined "a free issue in a repository where the login can't assign issues" "refused=needs-assignment
issue=acme/widgets#7
next=@me can't assign issues in acme/widgets; get acme/widgets#7 assigned to @me the way acme/widgets assigns issues, then re-run"
gh_issue_claim "$CLAIM_GH" '{"permission":"READ","assignees":["me"]}'
claim_open
eq "an issue already the login's where it can't assign issues opens: koto init is reached" 1 "$(grep -c '^init issue_7' "$WORK/stub.log")"

gh_issue_claim_fail "$CLAIM_GH" "GraphQL: API rate limit exceeded for user ID 1."
claim_open
declined "a rate-limited read" "refused=unreadable
issue=#7
reason=GitHub's rate limit refused the read: GraphQL: API rate limit exceeded for user ID 1. 
next=re-run after the rate limit resets (gh api rate_limit shows when): unit-claim.sh read --issue 7 --issue-parent"
case "$OUT" in *claim=free*|*session=*) fail "a rate-limited read opened or read free: [$OUT]" ;;
    *) pass "a rate-limited read is never free and opens nothing" ;; esac

# A free issue and the login's own: the read passes and the open goes on to
# koto exactly as before (the stub's refusal is what the plain open passes on).
for spec in '{}' '{"assignees":["me"]}' '{"closing":[{"author":"me"}]}'; do
    gh_issue_claim "$CLAIM_GH" "$spec"
    claim_open
    case "$OUT" in refused=held*|refused=done*|refused=unreadable*)
        fail "the claim $spec was declined: [$OUT]" ;;
        *) pass "the claim $spec is not declined" ;; esac
    eq "the claim $spec: koto init is reached" 1 "$(grep -c '^init issue_7' "$WORK/stub.log")"
    eq "the claim $spec: one claim read, no write" "1|" "$GH_READS|$GH_WRITES"
done

# A continued run reads no claim: it already started on the issue.
: > "$CLAIM_GH/calls.log"
tokens '["7"]'
(cd "$FIXREPO" && KOTO_STUB_LOG="$WORK/stub.log" PATH="$STUB_BIN:$CLAIM_GH:$PATH" \
    bash "$OPEN" --workflow issue_7 --var ISSUE_NUMBER=7 --var ARTIFACT_PREFIX=issue_7 --continue-waiting "$TOKENS" >/dev/null 2>&1)
eq "--continue-waiting makes no claim read" "" "$(cat "$CLAIM_GH/calls.log")"

# --- engine-backed ------------------------------------------------------------

if ! command -v koto >/dev/null 2>&1 || ! koto init --help 2>/dev/null | grep -q -- '--koto-leg'; then
    echo
    echo "SKIP: no koto with --koto-leg on PATH -- the engine-backed cases did not run"
    echo "SKIP: the reason check's agreement with koto's value allowlist did not run"
    echo "Results: $PASS_COUNT passed, $FAIL_COUNT failed"
    [ "$FAIL_COUNT" -eq 0 ]
    exit $?
fi

# shellcheck source=../../../scripts/lib/closing-testlib.sh
. "$REPO_ROOT/scripts/lib/closing-testlib.sh"
k() { (cd "$FIXREPO" && koto "$@"); }
state_of() { k status "$1" 2>/dev/null | jq -r '.current_state // "none"'; }
leg() { k request get "$1" 2>/dev/null | jq -c ".legs[\"work-on\"]$2"; }
new_request() { # new_request <inputs json>
    k request create --with-data "$(jq -nc --argjson i "$1" '{legs: [{name: "work-on", role: "work-on", template: "work-on.md", inputs: $i}]}')" \
        --requested-by test --coordinator-of-record test | jq -r '.request_id'
}
run_open() { # run_open <workflow> <json tokens> [--var ...]
    local wf="$1" t="$2"
    shift 2
    tokens "$t"
    OUT=$(cd "$FIXREPO" && bash "$OPEN" --workflow "$wf" "$@" "$TOKENS" 2>"$WORK/stderr")
    RC=$?
    ERR=$(cat "$WORK/stderr")
}
tick() { k next "$@" --no-cleanup >/dev/null 2>&1; }

# An issue-backed run, bound, driven to done_blocked.
REQ=$(new_request '{"ISSUE_NUMBER":"7","ARTIFACT_PREFIX":"issue_7"}')
run_open issue_7 "[\"7\",\"--koto-leg=$REQ:work-on\"]" --var ISSUE_NUMBER=7 --var ARTIFACT_PREFIX=issue_7
eq "issue-backed under --koto-leg: exit 0" 0 "$RC"
case "$OUT" in *opened=new*session=issue_7*) pass "prints opened=new and session=issue_7" ;; *) fail "open output: [$OUT] [$ERR]" ;; esac
eq "the leg is bound to issue_7" '"issue_7"' "$(leg "$REQ" .bound_child)"
eq "the tokens file is removed" "" "$(ls "$(dirname "$TOKENS")" 2>/dev/null)"
tick issue_7 --with-data '{"mode":"issue_backed","issue_number":"7"}'
tick issue_7 --with-data '{"status":"blocked","detail":"issue unreachable"}'
eq "the run ends at done_blocked" done_blocked "$(state_of issue_7)"
eq "the leg's result was promoted" '"promoted"' "$(leg "$REQ" .result_source)"
eq "the leg records the terminal state" '"done_blocked"' "$(leg "$REQ" .result_final_state)"
eq "the leg's status is failure" '"failure"' "$(leg "$REQ" .result.status)"

# A free-form run, driven to validation_exit.
REQ=$(new_request '{}')
# decide_first's default action runs decide-first-gate.sh from PLUGIN_ROOT,
# so this run is opened with the real plugin root, not /koto-probe; a checkout
# whose path koto would refuse as a variable is reached through a symlink.
FF_ROOT=$REPO_ROOT
case "$FF_ROOT" in
    *[!a-zA-Z0-9._/:@+\ -]*) ln -s "$FF_ROOT" "$WORK/plugin"; FF_ROOT="$WORK/plugin" ;;
esac
CLAUDE_PLUGIN_ROOT=$FF_ROOT run_open task_ff "[\"tidy notes.md\",\"--koto-leg\",\"$REQ:work-on\"]" --var ARTIFACT_PREFIX=task_ff
eq "free-form under --koto-leg: exit 0" 0 "$RC"
tick task_ff --with-data '{"mode":"free_form","task_description":"do a thing"}'
tick task_ff --with-data '{"verdict":"exit","rationale":"not needed"}'
eq "exit goes to decide_first" decide_first "$(state_of task_ff)"
(cd "$FIXREPO" && decided_stop task_ff) || fail "task_ff: the stop at decide_first was not taken"
eq "the stop waits for the run-end brief" exit_closing "$(state_of task_ff)"
(cd "$FIXREPO" && closed_run task_ff) || fail "task_ff: could not close the run"
tick task_ff
eq "the run ends at validation_exit" validation_exit "$(state_of task_ff)"
eq "the leg records the terminal state" '"validation_exit"' "$(leg "$REQ" .result_final_state)"
eq "the leg's status is success" '"success"' "$(leg "$REQ" .result.status)"

# The plain open (no --koto-leg): a new session, and a second plain open of
# the live session is koto's refusal, leaving it where it was.
run_open issue_8 '["8"]' --var ISSUE_NUMBER=8 --var ARTIFACT_PREFIX=issue_8
eq "the plain open: exit 0" 0 "$RC"
case "$OUT" in opened=new*session=issue_8) pass "the plain open prints opened=new and session=issue_8" ;; *) fail "plain open output: [$OUT] [$ERR]" ;; esac
eq "the plain open: the session is at entry" entry "$(state_of issue_8)"
tick issue_8 --with-data '{"mode":"issue_backed","issue_number":"8"}'
run_open issue_8 '["8"]' --var ISSUE_NUMBER=8 --var ARTIFACT_PREFIX=issue_8
case "$RC:$OUT" in 0:*|*:*session=*) fail "a second plain open of a live session was not refused: exit $RC, [$OUT]" ;;
    *:refused=*) pass "a second plain open of a live session is refused ($OUT, exit $RC)" ;;
    *) fail "a second plain open: exit $RC, [$OUT] [$ERR]" ;; esac
eq "and the live session stays where it was" context_injection "$(state_of issue_8)"

# Resume: a live session opened the plain way is attached and bound.
REQ=$(new_request '{"ISSUE_NUMBER":"8","ARTIFACT_PREFIX":"issue_8"}')
run_open issue_8 "[\"8\",\"--koto-leg=$REQ:work-on\"]" --var ISSUE_NUMBER=8 --var ARTIFACT_PREFIX=issue_8
eq "a live session under --koto-leg: exit 0" 0 "$RC"
case "$OUT" in *opened=attached*) pass "the live session is attached" ;; *) fail "resume output: [$OUT] [$ERR]" ;; esac
eq "and stays where it was" context_injection "$(state_of issue_8)"
eq "the attached session is bound to the leg" '"issue_8"' "$(leg "$REQ" .bound_child)"

# A resume after the plugin moved: PLUGIN_ROOT is rebind, so the attach
# re-applies the new path instead of refusing the changed value.
k init issue_10 --template "$TEMPLATE" --var ISSUE_NUMBER=10 --var ARTIFACT_PREFIX=issue_10 --var PLUGIN_ROOT=/koto-probe-old >/dev/null 2>&1
REQ=$(new_request '{"ISSUE_NUMBER":"10"}')
run_open issue_10 "[\"10\",\"--koto-leg=$REQ:work-on\"]" --var ISSUE_NUMBER=10 --var ARTIFACT_PREFIX=issue_10
eq "a resume after a plugin move: exit 0" 0 "$RC"
case "$OUT" in *opened=attached*PLUGIN_ROOT*) pass "attached, with PLUGIN_ROOT rebound" ;; *) fail "plugin-move output: [$OUT] [$ERR]" ;; esac
eq "the moved session is bound to the leg" '"issue_10"' "$(leg "$REQ" .bound_child)"

# The held-pull-request setting and the fleet id, against the real engine.
# gh and git stand-ins log every argument and their stdin (git then runs the
# real one); the logs are searched for every fleet id at the end.
OFF_LINE="Held pull requests are off: $HV isn't set in this session."
BAD_NEXT="next=set $HV to on or off in the environment the session starts with (docs/guides/held-pull-request.md)"
LOGBIN="$WORK/logbin"; mkdir -p "$LOGBIN"; : > "$WORK/ghgit.log"
REAL_GIT=$(command -v git)
printf '#!/usr/bin/env bash\nprintf "gh %%s\\n" "$*" >> "%s"\n[ -t 0 ] || cat >> "%s"\nexit 0\n' "$WORK/ghgit.log" "$WORK/ghgit.log" > "$LOGBIN/gh"
printf '#!/usr/bin/env bash\nprintf "git %%s\\n" "$*" >> "%s"\nexec "%s" "$@"\n' "$WORK/ghgit.log" "$REAL_GIT" > "$LOGBIN/git"
chmod +x "$LOGBIN/gh" "$LOGBIN/git"
fleet_of() { k context get "$1" fleet_id 2>/dev/null; }
off_lines() { printf '%s\n' "$ERR" | grep -cxF "$OFF_LINE"; }
held_open() { # held_open <value|-unset-> <workflow> <json tokens>
    local v="$1" wf="$2" t="$3"
    tokens "$t"
    if [ "$v" = -unset- ]; then
        OUT=$(cd "$FIXREPO" && env -u "$HV" PATH="$LOGBIN:$PATH" bash "$OPEN" --workflow "$wf" --var "ARTIFACT_PREFIX=$wf" "$TOKENS" 2>"$WORK/stderr")
    else
        OUT=$(cd "$FIXREPO" && env "$HV=$v" PATH="$LOGBIN:$PATH" bash "$OPEN" --workflow "$wf" --var "ARTIFACT_PREFIX=$wf" "$TOKENS" 2>"$WORK/stderr")
    fi
    RC=$?
    ERR=$(cat "$WORK/stderr")
}
held_open on task_hon '["tidy notes.md"]'
if [ "$RC" -eq 0 ] && [ "$(off_lines)" = 0 ] && [[ $(fleet_of task_hon) =~ ^[0-9a-f]{32}$ ]]; then
    pass "setting on, no --fleet: opened, no off line, a minted fleet_id"
else
    fail "setting on: exit $RC, fleet [$(fleet_of task_hon)]; $ERR"
fi
held_open off task_hoff '["tidy notes.md"]'
if [ "$RC" -eq 0 ] && [ "$(off_lines)" = 0 ]; then pass "setting off: opened, no off line"; else fail "setting off: exit $RC; $ERR"; fi
held_open -unset- task_hun '["tidy notes.md"]'
if [ "$RC" -eq 0 ] && [ "$(off_lines)" = 1 ]; then pass "setting unset: opened, exactly one off line"; else fail "setting unset: exit $RC; $ERR"; fi
held_open nope task_hbad '["tidy notes.md"]'
if [ "$RC" -eq 2 ] && [ "$OUT" = "$BAD_NEXT" ] && [ "$(state_of task_hbad)" = none ] && [ ! -e "$(dirname "$TOKENS")" ]; then
    pass "setting nope: exit 2, the reader's next= line, no session, tokens directory removed"
else
    fail "setting nope: exit $RC, out [$OUT]; $ERR"
fi
HFID=0123456789abcdef0123456789abcdef
held_open on task_hfl '["tidy notes.md","--fleet='"$HFID"'"]'
if [ "$RC" -eq 0 ] && [ "$(fleet_of task_hfl)" = "$HFID" ]; then
    pass "--fleet given: the session's fleet_id is that id"
else
    fail "--fleet given: exit $RC, fleet [$(fleet_of task_hfl)]; $ERR"
fi
for badf in '--fleet=0123' '--fleet'; do
    held_open on task_hfb '["tidy notes.md","'"$badf"'"]'
    if [ "$RC" -eq 2 ] && grep -q '^next=' <<<"$OUT" && [ "$(state_of task_hfb)" = none ]; then
        pass "$badf: exit 2 with a next= line, no session"
    else
        fail "$badf: exit $RC, out [$OUT]; $ERR"
    fi
done
LEAK=""
for id in "$(fleet_of task_hon)" "$HFID" "$(fleet_of task_hun)" "$(fleet_of task_hoff)"; do
    [ -n "$id" ] && grep -qF -- "$id" "$WORK/ghgit.log" && LEAK="$LEAK $id"
done
if [ -z "$LEAK" ]; then pass "no gh or git call carried a fleet id"; else fail "a fleet id reached gh or git:$LEAK"; fi

# What the worktree held as the run opened (run-close.sh baseline): recorded by
# the open that creates the session, and left alone by one that attaches, so a
# file the run itself left is never taken for an older one.
printf 'x\n' > "$FIXREPO/there-before.txt"
run_open issue_61 '["61"]' --var ISSUE_NUMBER=61 --var ARTIFACT_PREFIX=issue_61
BASELINE=$(k context get issue_61 closing_baseline 2>/dev/null)
if [ "$RC" -eq 0 ] && grep -qxF "head: $(git -C "$FIXREPO" rev-parse HEAD)" <<<"$BASELINE" \
    && grep -qxF "stray: there-before.txt" <<<"$BASELINE"; then
    pass "a new run records the head and the stray file that were there before it"
else
    fail "a new run's closing_baseline: exit $RC, [$BASELINE]; $ERR"
fi
printf 'x\n' > "$FIXREPO/left-by-run.txt"
REQ=$(new_request '{"ISSUE_NUMBER":"61"}')
run_open issue_61 "[\"61\",\"--koto-leg=$REQ:work-on\"]" --var ISSUE_NUMBER=61 --var ARTIFACT_PREFIX=issue_61
case "$OUT" in *opened=attached*) pass "the live run is attached with a file of its own in the worktree" ;; *) fail "attach output: [$OUT] [$ERR]" ;; esac
eq "an attach keeps the record the run opened with" "$BASELINE" "$(k context get issue_61 closing_baseline 2>/dev/null)"
rm -f "$FIXREPO/there-before.txt" "$FIXREPO/left-by-run.txt"
# What an open under a leg prints with no --dispatched-by, for said below.
cp "$WORK/stderr" "$WORK/stderr.plain"

# --dispatched-by against the real koto: the link lands in the run's own
# session, and the leg is bound as before.
if koto session link --help >/dev/null 2>&1; then
    k init execute-plan-y --template "$TEMPLATE" --var ISSUE_NUMBER=1 --var ARTIFACT_PREFIX=issue_1 --var PLUGIN_ROOT=/koto-probe >/dev/null 2>&1
    REQ=$(new_request '{"ISSUE_NUMBER":"11"}')
    run_open issue_11 "[\"11\",\"--koto-leg=$REQ:work-on\"]" --var ISSUE_NUMBER=11 --var ARTIFACT_PREFIX=issue_11 \
        --dispatched-by execute-plan-y
    eq "--dispatched-by under --koto-leg: exit 0" 0 "$RC"
    eq "--dispatched-by a session this koto holds: nothing is said about it" "" "$(said)"
    eq "--dispatched-by under --koto-leg: no warning" "" "$(printf '%s\n' "$OUT" | grep '^warning=')"
    if k context exists issue_11 koto/links/dispatched-by/execute-plan-y >/dev/null 2>&1; then
        pass "--dispatched-by records the dispatched-by link in the run's own session"
    else
        fail "--dispatched-by left no koto/links/dispatched-by/execute-plan-y in issue_11: [$OUT] [$ERR]"
    fi
    eq "the linked session is bound to the leg" '"issue_11"' "$(leg "$REQ" .bound_child)"

    # A live run resumed under a new leg with a name this koto doesn't hold:
    # refused, with the run, its keys and the leg as they were. Without the
    # flag the same start attaches it.
    run_open issue_13 '["13"]' --var ISSUE_NUMBER=13 --var ARTIFACT_PREFIX=issue_13
    eq "a run to resume opens" 0 "$RC"
    REQ=$(new_request '{"ISSUE_NUMBER":"13"}')
    run_state() { cat "$(k session dir issue_13)/koto-issue_13.state.jsonl"; k context list issue_13; }
    BEFORE=$(run_state)
    [ -n "$BEFORE" ] || fail "issue_13's state could not be read"
    run_open issue_13 "[\"13\",\"--koto-leg=$REQ:work-on\"]" --var ISSUE_NUMBER=13 --var ARTIFACT_PREFIX=issue_13 \
        --dispatched-by lead-1a2b3c4d
    eq "a resume with a name this koto doesn't hold is refused" "64 error=usage" "$RC $OUT"
    eq "the refusal leaves the live run as it was" "$BEFORE" "$(run_state)"
    eq "the refusal leaves the leg unbound" null "$(leg "$REQ" .bound_child)"
    run_open issue_13 "[\"13\",\"--koto-leg=$REQ:work-on\"]" --var ISSUE_NUMBER=13 --var ARTIFACT_PREFIX=issue_13
    case "$RC:$OUT" in 0:*opened=attached*session=issue_13*) pass "without the flag the same start resumes the run" ;; *) fail "resume without the flag: exit $RC, [$OUT] [$ERR]" ;; esac
    eq "and binds it to the leg" '"issue_13"' "$(leg "$REQ" .bound_child)"
else
    echo "SKIP: this koto has no \`session link\` -- the real --dispatched-by case did not run"
fi

# A leg pinning another issue: refused, recorded, no session.
REQ=$(new_request '{"ISSUE_NUMBER":"99"}')
run_open issue_9 "[\"9\",\"--koto-leg=$REQ:work-on\"]" --var ISSUE_NUMBER=9 --var ARTIFACT_PREFIX=issue_9
eq "a leg pinning another ISSUE_NUMBER: exit 2" 2 "$RC"
case "$OUT" in refused=*) pass "prints refused=" ;; *) fail "mismatch output: [$OUT]" ;; esac
eq "the refusal is recorded on the leg" '"refused"' "$(leg "$REQ" .result_source)"
eq "the recorded outcome is refused" '"refused"' "$(leg "$REQ" .result.payload.outcome)"
eq "the recorded reason" '"input-mismatch"' "$(leg "$REQ" .result.payload.reason)"
eq "no session is left behind" none "$(state_of issue_9)"

# A held issue against the real koto: declined, and no session exists. The
# same open of a free issue creates the session, with one read and no write.
gh_issue_claim "$CLAIM_GH" '{"assignees":["someone-else"]}'
: > "$CLAIM_GH/calls.log"
PATH="$CLAIM_GH:$PATH" run_open issue_31 '["31"]' --var ISSUE_NUMBER=31 --var ARTIFACT_PREFIX=issue_31
eq "a held issue against koto: exit 2 and refused=held" "2|refused=held" "$RC|$(sed -n 1p <<<"$OUT")"
eq "a held issue against koto: no session is left behind" none "$(state_of issue_31)"
eq "a held issue against koto: no gh write" "" "$(gh_issue_writes "$CLAIM_GH")"
gh_issue_claim "$CLAIM_GH" '{}'
: > "$CLAIM_GH/calls.log"
PATH="$CLAIM_GH:$PATH" run_open issue_32 '["32"]' --var ISSUE_NUMBER=32 --var ARTIFACT_PREFIX=issue_32
case "$RC:$OUT" in 0:opened=new*session=issue_32) pass "a free issue against koto opens as before" ;;
    *) fail "a free issue against koto: exit $RC, [$OUT] [$ERR]" ;; esac
eq "a free issue against koto: the session is at entry" entry "$(state_of issue_32)"
eq "a free issue against koto: one claim read and no write" "1|" \
    "$(grep -c '^api graphql' "$CLAIM_GH/calls.log")|$(gh_issue_writes "$CLAIM_GH")"

# A retained terminal session: session_terminal, recorded on the leg.
REQ=$(new_request '{"ISSUE_NUMBER":"7"}')
run_open issue_7 "[\"7\",\"--koto-leg=$REQ:work-on\"]" --var ISSUE_NUMBER=7 --var ARTIFACT_PREFIX=issue_7
eq "a terminal session under --koto-leg: exit 2" 2 "$RC"
eq "koto's refusal code" "refused=session_terminal" "$OUT"
eq "the refusal is recorded on the leg" '"refused"' "$(leg "$REQ" .result_source)"
eq "the recorded reason" '"session-terminal"' "$(leg "$REQ" .result.payload.reason)"
eq "the terminal session is untouched" done_blocked "$(state_of issue_7)"

# A failed level read leaves the leg open (#1325). A shim over the real koto
# answers the live session's ledger read the way koto answers one for a
# session bound to another workspace; every other call goes to the real koto.
# The open stops before koto init, the leg stays unbound with no result, and a
# later open with the real koto binds the same leg.
SHIM_BIN="$WORK/shim-bin"
mkdir -p "$SHIM_BIN"
cat > "$SHIM_BIN/koto" <<'STUB'
#!/usr/bin/env bash
if [ "${1:-} ${2:-}" = "context exists" ] && [ "${4:-}" = "review_level.jsonl" ]; then
    printf '{"error":{"code":"session_bound_elsewhere","message":"session %s is bound to another workspace"}}\n' "${3:-}"
    exit 1
fi
exec "${KOTO_REAL:?}" "$@"
STUB
chmod +x "$SHIM_BIN/koto"
k init issue_12 --template "$TEMPLATE" --var ISSUE_NUMBER=12 --var ARTIFACT_PREFIX=issue_12 --var PLUGIN_ROOT="$CLAUDE_PLUGIN_ROOT" >/dev/null 2>&1
REQ=$(new_request '{"ISSUE_NUMBER":"12","ARTIFACT_PREFIX":"issue_12"}')
KOTO_REAL=$(command -v koto) PATH="$SHIM_BIN:$PATH" \
    run_open issue_12 "[\"12\",\"--koto-leg=$REQ:work-on\"]" --var ISSUE_NUMBER=12 --var ARTIFACT_PREFIX=issue_12
eq "a failed level read on a live session: exit 66" 66 "$RC"
eq "a failed level read on a live session: failed=level_unreadable" "failed=level_unreadable" "$OUT"
eq "the leg is still unbound" null "$(leg "$REQ" .bound_child)"
eq "the leg has no result" null "$(leg "$REQ" .result_source)"
run_open issue_12 "[\"12\",\"--koto-leg=$REQ:work-on\"]" --var ISSUE_NUMBER=12 --var ARTIFACT_PREFIX=issue_12
eq "a later open of the same leg: exit 0" 0 "$RC"
case "$OUT" in *opened=attached*session=issue_12*) pass "the later open attaches issue_12" ;; *) fail "later open output: [$OUT] [$ERR]" ;; esac
eq "the later open binds the leg" '"issue_12"' "$(leg "$REQ" .bound_child)"

# --- the review-level bound -----------------------------------------------------

# A floor outside the three names: koto's pattern refuses it at init, and the
# refusal is recorded on the leg.
REQ=$(new_request '{}')
run_open task_badfloor "[\"tidy\",\"--review-floor=medium\",\"--koto-leg=$REQ:work-on\"]" --var ARTIFACT_PREFIX=task_badfloor
eq "--review-floor=medium: exit 2" 2 "$RC"
eq "koto's refusal code" "refused=invalid_var" "$OUT"
eq "the refusal is recorded on the leg" '"refused"' "$(leg "$REQ" .result_source)"
eq "no session is left behind" none "$(state_of task_badfloor)"

# The cases below tick into fix_determination, whose action runs
# review-level.sh, so PLUGIN_ROOT must reach this checkout. koto admits a
# value only inside its allowlist, so a checkout path outside it is reached
# through a symlink.
REAL_ROOT="$REPO_ROOT"
case "$REAL_ROOT" in
    *[!a-zA-Z0-9._/:@\ -]*) ln -s "$REPO_ROOT" "$WORK/plugin"; REAL_ROOT="$WORK/plugin" ;;
esac
# fix_determination's action reads the issue's labels with gh; the stand-in
# serves an unlabelled issue, so these runs are changes and go on to
# implementation. It goes on PATH before the sessions below are created, since
# koto keeps the PATH a session was created with.
. "$REPO_ROOT/scripts/lib/gh-issue-testlib.sh"
gh_issue_stand_in "$WORK/gh-bin"
RL="$REAL_ROOT/skills/work-on/scripts/review-level.sh"
ledger_events() { k context get "$1" review_level.jsonl 2>/dev/null | jq -r .event | tr '\n' ' ' | sed 's/ $//'; }
# session_var <session> <VAR> -- the effective value from the session's log:
# the init event's variables with every variables_rebound event applied.
session_var() {
    local dir
    dir=$(k session dir "$1" 2>/dev/null) || { echo "<no session>"; return; }
    cat "$dir"/*.state.jsonl 2>/dev/null | jq -rs --arg v "$2" '
        reduce (.[] | select(.type == "workflow_initialized" or .type == "variables_rebound")) as $e
            ({}; . + ($e.payload.variables // {})) | .[$v] // "<unset>"'
}
# to_analysis <session> -- from entry to analysis, as an issue-backed run that
# skips its setup states, with its plan stored but not yet submitted.
to_analysis() {
    tick "$1" --with-data '{"mode":"issue_backed","issue_number":"42"}'
    tick "$1" --with-data '{"status":"override"}'
    tick "$1" --with-data '{"status":"override"}'
    tick "$1" --with-data '{"staleness_signal":"override"}'
    printf '# Issue\n\n## Acceptance Criteria\n\n- [ ] it works\n' | k context add "$1" context.md >/dev/null 2>&1
    printf 'plan\n' | k context add "$1" plan.md >/dev/null 2>&1
}
# to_implementation <session> -- to_analysis, then plan_ready, whose tick runs
# through fix_determination (which records the bound) to implementation.
to_implementation() {
    to_analysis "$1"
    tick "$1" --with-data '{"plan_outcome":"plan_ready"}'
}

# Opened through this script with --review-floor=standard: the bound line,
# with that floor, is in the ledger before any choice.
REQ=$(new_request '{}')
CLAUDE_PLUGIN_ROOT="$REAL_ROOT" run_open issue_42 "[\"42\",\"--review-floor=standard\",\"--koto-leg=$REQ:work-on\"]" \
    --var ISSUE_NUMBER=42 --var ARTIFACT_PREFIX=issue_42
eq "--review-floor=standard under --koto-leg: exit 0" 0 "$RC"
eq "the session's REVIEW_FLOOR" standard "$(session_var issue_42 REVIEW_FLOOR)"
to_implementation issue_42
eq "plan_ready with no level goes on to implementation" implementation "$(state_of issue_42)"
eq "the ledger holds the bound line and no level yet" bound "$(ledger_events issue_42)"
eq "the bound line records floor standard" standard \
    "$(k context get issue_42 review_level.jsonl 2>/dev/null | jq -r 'select(.event == "bound") | .floor')"
(cd "$FIXREPO" && "$RL" set issue_42 light --reason small >/dev/null 2>&1)
eq "a light level under the standard floor is refused" 1 "$?"
(cd "$FIXREPO" && "$RL" set issue_42 standard >/dev/null 2>&1)
eq "a standard level is recorded" 0 "$?"
eq "the ledger reads bound, then choose" "bound choose" "$(ledger_events issue_42)"

# A resume through this script keeps the level the run set. The session is
# opened the plain way (this script with no --koto-leg, the bound in the
# tokens), its level raised, and a bare attach shows what the script guards
# against: the attach resets REVIEW_LEVEL, which isn't passed.
CLAUDE_PLUGIN_ROOT="$REAL_ROOT" run_open issue_43 '["43","--review-floor=standard"]' \
    --var ISSUE_NUMBER=43 --var ARTIFACT_PREFIX=issue_43
eq "the plain open with --review-floor=standard: exit 0" 0 "$RC"
eq "the plain open records REVIEW_FLOOR=standard" standard "$(session_var issue_43 REVIEW_FLOOR)"
to_implementation issue_43
(cd "$FIXREPO" && "$RL" set issue_43 full >/dev/null 2>&1)
eq "the level is raised" full "$(session_var issue_43 REVIEW_LEVEL)"
eq "review-level.sh level reads it from the ledger" full "$(cd "$FIXREPO" && "$RL" level issue_43 2>/dev/null)"
k init issue_43 --template "$TEMPLATE" --attach-live --var PLUGIN_ROOT="$REAL_ROOT" >/dev/null 2>&1
eq "control: a bare attach empties REVIEW_LEVEL" "" "$(session_var issue_43 REVIEW_LEVEL)"
(cd "$FIXREPO" && "$RL" set issue_43 full >/dev/null 2>&1)
REQ=$(new_request '{"ISSUE_NUMBER":"43"}')
CLAUDE_PLUGIN_ROOT="$REAL_ROOT" run_open issue_43 "[\"43\",\"--review-floor=standard\",\"--koto-leg=$REQ:work-on\"]" \
    --var ISSUE_NUMBER=43 --var ARTIFACT_PREFIX=issue_43
eq "a resume through work-on-open.sh: exit 0" 0 "$RC"
case "$OUT" in *opened=attached*) pass "the live session is attached" ;; *) fail "resume output: [$OUT] [$ERR]" ;; esac
eq "the resume keeps REVIEW_LEVEL at the ledger's level" full "$(session_var issue_43 REVIEW_LEVEL)"
eq "and the bound it was opened with" standard "$(session_var issue_43 REVIEW_FLOOR)"
eq "the resumed session is bound to the leg" '"issue_43"' "$(leg "$REQ" .bound_child)"
eq "and still waits where it was" implementation "$(state_of issue_43)"

# The bound doesn't move inside a run: REVIEW_FLOOR isn't rebind in
# work-on.md, so a resume naming a different floor is refused.
REQ=$(new_request '{"ISSUE_NUMBER":"43"}')
CLAUDE_PLUGIN_ROOT="$REAL_ROOT" run_open issue_43 "[\"43\",\"--review-floor=full\",\"--koto-leg=$REQ:work-on\"]" \
    --var ISSUE_NUMBER=43 --var ARTIFACT_PREFIX=issue_43
eq "a resume with a different floor: exit 2" 2 "$RC"
eq "koto's refusal code" "refused=var_mismatch" "$OUT"
eq "the session keeps its floor" standard "$(session_var issue_43 REVIEW_FLOOR)"
eq "and its level" full "$(session_var issue_43 REVIEW_LEVEL)"

# --- the partial delivery (#1736) -------------------------------------------------

# The shipped template takes both variables at init, and koto refuses a
# DELIVERY outside its two values.
run_open issue_47 '["47","--delivery=partial","--delivery-reason=step 1 of 2: validator side"]' \
    --var ISSUE_NUMBER=47 --var ARTIFACT_PREFIX=issue_47
eq "--delivery=partial with a reason: exit 0" 0 "$RC"
eq "the session's DELIVERY" partial "$(session_var issue_47 DELIVERY)"
eq "the session's DELIVERY_REASON" "step 1 of 2: validator side" "$(session_var issue_47 DELIVERY_REASON)"
run_open issue_45 '["45","--delivery=whole","--delivery-reason=step 1 of 2"]' \
    --var ISSUE_NUMBER=45 --var ARTIFACT_PREFIX=issue_45
eq "--delivery=whole: exit 2" 2 "$RC"
eq "--delivery=whole: koto's refusal code" "refused=invalid_var" "$OUT"
eq "--delivery=whole: no session is left behind" none "$(state_of issue_45)"
run_open issue_46 '["46","--delivery=partial","--delivery-reason=-x"]' \
    --var ISSUE_NUMBER=46 --var ARTIFACT_PREFIX=issue_46
eq "a reason that does not start with a letter or digit: koto's refusal code" "2|refused=invalid_var" "$RC|$OUT"

# A resume through this script keeps the unit kind too (#1912). A session is
# opened the plain way and made a fix with fix-kind.sh declare, which rebinds
# UNIT_KIND and records it in the fix_kind.jsonl ledger; a bare attach shows
# the reset the script guards against, and the resume puts the ledger's kind
# back on the variable.
FK="$REAL_ROOT/skills/work-on/scripts/fix-kind.sh"
CLAUDE_PLUGIN_ROOT="$REAL_ROOT" run_open issue_44 '["44"]' --var ISSUE_NUMBER=44 --var ARTIFACT_PREFIX=issue_44
eq "the plain open of issue_44: exit 0" 0 "$RC"
to_analysis issue_44
(cd "$FIXREPO" && "$FK" declare issue_44 --reason "the report says the behaviour is wrong" >/dev/null 2>&1)
eq "fix-kind.sh declare makes the unit a fix" 0 "$?"
eq "UNIT_KIND is fix" fix "$(session_var issue_44 UNIT_KIND)"
k init issue_44 --template "$TEMPLATE" --attach-live --var PLUGIN_ROOT="$REAL_ROOT" >/dev/null 2>&1
eq "control: a bare attach empties UNIT_KIND" "" "$(session_var issue_44 UNIT_KIND)"
eq "while the ledger still records fix" fix "$(cd "$FIXREPO" && "$FK" kind issue_44 2>/dev/null)"
REQ=$(new_request '{"ISSUE_NUMBER":"44"}')
CLAUDE_PLUGIN_ROOT="$REAL_ROOT" run_open issue_44 "[\"44\",\"--koto-leg=$REQ:work-on\"]" \
    --var ISSUE_NUMBER=44 --var ARTIFACT_PREFIX=issue_44
eq "a resume of a fix through work-on-open.sh: exit 0" 0 "$RC"
case "$OUT" in *opened=attached*) pass "the live fix session is attached" ;; *) fail "resume output: [$OUT] [$ERR]" ;; esac
eq "the resume keeps UNIT_KIND at the ledger's kind" fix "$(session_var issue_44 UNIT_KIND)"
eq "fix-kind.sh agree passes on the resumed session" 0 \
    "$(cd "$FIXREPO" && "$FK" agree issue_44 "$(session_var issue_44 UNIT_KIND)" >/dev/null 2>&1; echo $?)"

# --- the reason check against koto's value allowlist (#1040) --------------------

# The reason check's class is a hand copy of koto's VALUE_PATTERN
# (src/engine/substitute.rs), and the engine-free cases above run it against a
# stub. Here it meets the real koto. The class is read out of
# scripts/lib/verification-deferral.sh, the one copy work-on-open.sh sources, so
# the check is against the code as shipped. Every character it allows goes
# through one koto init in a single value; every printable ASCII character it
# refuses goes through alone, and so do a newline, a tab, a carriage return,
# DEL, two more C0 controls (SOH and ESC), and non-ASCII text from several
# scripts: a dash, an accented Latin letter (U+00E9), a CJK character (U+5B57)
# and an emoji (U+1F600). The carriage return and everything after it are
# built by code point, so this file holds no raw control bytes or emoji; NUL is
# left out, since an argument can't carry it. koto and the script must agree on each, and a character they
# disagree on is named.
CLASS_SRC="$REPO_ROOT/scripts/lib/verification-deferral.sh"
CLASS_RE=$(sed -n 's/.*select(test("\(\^\[[^"]*]\$\)").*/\1/p' "$CLASS_SRC")
CANDIDATES=$(jq -nc --arg em "$EMDASH" '[range(32; 127)] | map([.] | implode)
    + ["\n", "\t", $em] + ([13, 127, 1, 27, 233, 23383, 128512] | map([.] | implode))')

PROBE_TPL="$WORK/allowlist-probe.md"
cat > "$PROBE_TPL" <<'EOF'
---
name: allowlist-probe
version: "1.0"
description: one variable, to hold a value up to koto's allowlist
initial_state: start
variables:
  VALUE:
    description: the value under test
    required: false
states:
  start:
    accepts:
      go:
        type: enum
        values: [go]
    transitions:
      - target: done
        when:
          go: go
  done:
    terminal: true
---

## start

Start.

## done

Done.
EOF

# char_at <json array> <index> -- C is the character, its trailing newline
# kept, and NAME is it JSON-quoted, so a newline or a tab shows.
char_at() {
    C=$(printf '%s' "$1" | jq -j ".[$2]"; printf '.')
    C="${C%.}"
    NAME=$(printf '%s' "$1" | jq -c ".[$2]")
}
# koto_verdict <value> -- KV is accepts, refuses (invalid_var against the
# allowlist), or what koto said otherwise. Each probe gets its own session.
PROBE_N=0
koto_verdict() {
    local out rc
    PROBE_N=$((PROBE_N + 1))
    out=$(k init "allowlist-probe-$PROBE_N" --template "$PROBE_TPL" --var "VALUE=$1" 2>/dev/null)
    rc=$?
    if [ "$rc" -eq 0 ]; then
        KV=accepts
    elif [ "$(printf '%s' "$out" | jq -r '"\(.code // "")/\(.constraint // "")"' 2>/dev/null)" = invalid_var/allowlist ]; then
        KV=refuses
    else
        KV="exits $rc with [$(head -c 300 <<<"$out")]"
    fi
}
# script_verdict <value> -- SV is passes (the value reaches koto unchanged as
# VERIFICATION_DEFERRAL_REASON), refuses (exit 64, error=usage, no koto call,
# and the reason check's own message, so another usage refusal doesn't count),
# or what the script did otherwise.
script_verdict() {
    local out rc
    rm -f "$WORK/vars.json"
    tokens "$(jq -nc --arg r "$1" '["7", "--verification=hosted-ci", "--verification-reason=" + $r, "--koto-leg=r1:work-on"]')"
    out=$(cd "$FIXREPO" && KOTO_STUB_VARS="$WORK/vars.json" PATH="$PAIRS_BIN:$PATH" \
        bash "$OPEN" --workflow issue_7 --var ISSUE_NUMBER=7 --var ARTIFACT_PREFIX=issue_7 "$TOKENS" 2>"$WORK/open.err")
    rc=$?
    if [ -f "$WORK/vars.json" ] \
        && jq -e --arg v "$1" 'any(.[]; . == ["VERIFICATION_DEFERRAL_REASON", $v])' "$WORK/vars.json" >/dev/null 2>&1; then
        SV=passes
    elif [ "$rc" -eq 64 ] && [ "$out" = "error=usage" ] && [ ! -f "$WORK/vars.json" ] \
        && grep -qF -- "--verification-reason has characters koto does not accept" "$WORK/open.err"; then
        SV=refuses
    else
        SV="exits $rc with [$out]"
    fi
}

if [ "$(printf '%s\n' "$CLASS_RE" | grep -c '^\^\[')" -ne 1 ]; then
    fail "allowlist agreement: want one reason class in scripts/lib/verification-deferral.sh, found [$CLASS_RE]"
elif ! koto template compile "$PROBE_TPL" >/dev/null 2>"$WORK/compile.err"; then
    fail "allowlist agreement: the scratch template does not compile: $(cat "$WORK/compile.err")"
else
    pass "allowlist agreement: the reason class read from scripts/lib/verification-deferral.sh is $CLASS_RE"
    ALLOWED=$(printf '%s' "$CANDIDATES" | jq -c --arg re "$CLASS_RE" 'map(select(test($re)))')
    REFUSED=$(printf '%s' "$CANDIDATES" | jq -c --arg re "$CLASS_RE" 'map(select(test($re) | not))')
    # The issue's sample, by code point: an apostrophe, a comma, ;, $, a
    # backtick and a newline.
    eq "allowlist agreement: the class refuses an apostrophe, a comma, ;, \$, a backtick and a newline" '[]' \
        "$(jq -nc --argjson r "$REFUSED" '[39, 44, 59, 36, 96, 10] | map([.] | implode) - $r')"

    # Every allowed character at once. When either side refuses the value, each
    # character is tried alone to name the ones it refuses.
    ALL=$(printf '%s' "$ALLOWED" | jq -j 'join("")')
    koto_verdict "$ALL"
    script_verdict "$ALL"
    if [ "$KV" = accepts ] && [ "$SV" = passes ]; then
        pass "allowlist agreement: koto accepts, and the script passes through, a value of every character the class allows [$ALL]"
    else
        fail "allowlist agreement: a value of every character the class allows [$ALL]: koto $KV, the script $SV"
        i=0
        N=$(printf '%s' "$ALLOWED" | jq length)
        while [ "$i" -lt "$N" ]; do
            char_at "$ALLOWED" "$i"
            koto_verdict "a${C}b"
            script_verdict "a${C}b"
            [ "$KV" = accepts ] && [ "$SV" = passes ] \
                || fail "allowlist agreement: $NAME, which the script's class allows: koto $KV, the script $SV"
            i=$((i + 1))
        done
    fi

    # Every refused character alone, between two allowed ones.
    i=0
    N=$(printf '%s' "$REFUSED" | jq length)
    while [ "$i" -lt "$N" ]; do
        char_at "$REFUSED" "$i"
        koto_verdict "a${C}b"
        script_verdict "a${C}b"
        if [ "$KV" = refuses ] && [ "$SV" = refuses ]; then
            pass "allowlist agreement: $NAME is refused by koto (invalid_var, allowlist) and by the script"
        else
            fail "allowlist agreement: $NAME, which the script's class refuses: koto $KV, the script $SV"
        fi
        i=$((i + 1))
    done
fi

# --- the same issue number in two repositories (#1842) -------------------------
#
# Two checkouts whose origins name different repositories each open their own
# issue 750 as SKILL.md says, under session-name.sh's name. The second open is
# not refused on the first's name, and a resume from the first checkout finds
# its run. Without session-name.sh the name is the one SKILL.md gave before it,
# issue_<N>, the same for both.
name_of() { # name_of <checkout>
    if [ -f "$SCRIPT_DIR/session-name.sh" ]; then
        (cd "$1" && bash "$SCRIPT_DIR/session-name.sh" 750 2>/dev/null)
    else
        printf 'issue_750'
    fi
}
for r in alpha beta; do
    mkdir -p "$WORK/collide-$r"
    (cd "$WORK/collide-$r" && git init -q . && git config user.email t@example.com && git config user.name t \
        && git commit -q --allow-empty -m init \
        && git remote add origin "https://github.com/acme/$r.git") >/dev/null 2>&1
    WF=$(name_of "$WORK/collide-$r")
    tokens '["750"]'
    OUT=$(cd "$WORK/collide-$r" && bash "$OPEN" --workflow "$WF" --var ISSUE_NUMBER=750 \
        --var ARTIFACT_PREFIX=issue_750 "$TOKENS" 2>"$WORK/stderr")
    eq "issue 750 in acme/$r opens as a new session of its own" "0|opened=new
session=$WF" "$?|$OUT"
    eq "a resume from acme/$r finds the same name" "$WF" "$(name_of "$WORK/collide-$r")"
done

echo
echo "Results: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
