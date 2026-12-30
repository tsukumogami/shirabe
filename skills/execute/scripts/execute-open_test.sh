#!/usr/bin/env bash
# execute-open_test.sh — /execute's koto entry: every invocation's own flags,
# and koto as the only judge of them
# Part of the execute skill
#
# execute-open.sh maps an invocation's tokens to variable pairs with jq and
# enters `execute-<slug>` through koto-open.sh with --attach-live
# --replace-terminal. These cases pin what reaches koto and what koto decides:
#
#   engine-free (a logging koto stub on PATH):
#     a malformed --koto-leg, a leg other than `execute`, a repeated
#     --koto-leg, and an unreadable tokens file are this script's own refusals:
#     exit 64 and no koto call
#     a multi-pr PLAN: error=multi-pr, exit 64, no koto call, /work-on named;
#     a single-pr PLAN is not refused and reaches koto
#     a slug too long for a session name is no session: no lock, no koto
#     status and no `koto status ... failed` line, and the open goes to koto
#     init, which refuses it
#     the pairs a stub koto is handed: without the review-level flags exactly
#     PLAN_DOC, PLAN_SLUG, PLUGIN_ROOT, MERGE and PAUSE_BEFORE_FINALIZE, as
#     before the flags existed; --review-floor= and --review-ceiling= add one
#     REVIEW_FLOOR or REVIEW_CEILING pair per occurrence
#     with the stub answering `koto status`: a kept paused_for_review session
#     is the finalize resume (PAUSE_BEFORE_FINALIZE=false), and the same
#     answer with "removed": true, as koto 0.17.0 gives for a session it
#     removed, is not (PAUSE_BEFORE_FINALIZE stays true)
#     the five coordinated variables: a coordinated PLAN passes each exactly
#     once, empty without its flag and the given value (either spelling) with
#     it, a flag's separate value never read as the PLAN; a single-pr PLAN
#     passes one only when its flag was given; a valueless flag and --remove
#     without --follow-up are own refusals (error=usage); --follow-up's
#     <node>=<url> reaches koto as `<node> <url>`, and a value with no `=` is
#     an own refusal
#     a live coordinated session at coord_loop given --store,
#     --coordination-pr, --follow-up or --adopt-run: error=flag-needs-setup,
#     exit 64, no koto init; at coord_setup, or without the flags, the open
#     goes ahead
#     the lock: one a live opener holds is error=session-busy; one whose
#     holder is gone is taken over and released at exit
#     a session at done_waiting: while a question its result names is open,
#     waiting=<identity> per open one and session=, exit 3, no rewind and no
#     init; once every one is closed, `koto rewind` and continued=waiting,
#     with no replaced_result, no moved_to=, no init and no call to the
#     question tool; a rewind koto refuses is failed=waiting, exit 70
#     a deleted PLAN: execute-coordinated.md when the session's run/setup
#     says coordinated, when only the opener's snapshot does, and when only
#     git history does (the PLAN's version before the commit that deleted
#     it); a deleted single-pr PLAN, and one that never existed, stay on
#     execute.md
#     plan_abs on a coordinated attach: a recorded PLAN that is gone is
#     re-rooted to this checkout's PLAN when it is on coord_branch with
#     home_repo as its origin, naming both paths on stderr; a recorded PLAN
#     that still exists, another branch, another repository, and a replaced
#     (not attached) session leave it unchanged; stdout and the exit are the
#     same in every case
#     the review round, on a single-pr and a coordinated PLAN: a replaced
#     finished session's review_round.json is written once, byte for byte,
#     into the new session, with or without moved_to=; an attached or a new
#     session gets no write; a failing exists, get or add, and a value that
#     isn't one JSON object, print one warning naming the session and
#     review-round.sh and write nothing; in every case stdout and the exit
#     match the same open without a round, and no temporary file is left
#     the build-output pin: a single-pr replacement (resuming
#     paused_for_review, or re-invoking after ready_awaiting_merge) holds the
#     first session's run/cleanup/single, written once by the carry, with the
#     snapshot removed and stdout unchanged; a re-open over a session that
#     already holds the key carries nothing and removes the snapshot; a
#     failing carry keeps the snapshot with one stderr line; a coordinated
#     replacement holds the same run/cleanup/* keys with the same values
#
#   engine-backed (the real koto; skipped, loudly, when koto is absent):
#     a fresh run: MERGE=false, PAUSE_BEFORE_FINALIZE=true (interactive)
#     --merge --auto: MERGE=true, PAUSE_BEFORE_FINALIZE=false
#     the repository's `## Execution Mode: auto` header: PAUSE=false
#     a repeated --merge: koto's duplicate_var, exit 2, no session,
#       outcome=error step=execute:refused
#     --merge=yes: koto's invalid_var, exit 2, no session
#     both mode flags: duplicate_var on PAUSE_BEFORE_FINALIZE
#     a slug outside the pattern: invalid_var on PLAN_SLUG, no session
#     a live session resumed with --merge: attached, MERGE rebound to true,
#       and resumed again without it: rebound back to false
#     a live session from another template: template_mismatch, the session
#       untouched and its MERGE unchanged
#     under --koto-leg: that refusal recorded on the leg with source refused;
#       an accepted run bound to the leg
#     a retained paused_for_review session: replaced, and the resume passes
#       PAUSE_BEFORE_FINALIZE=false
#     --review-floor=standard --review-ceiling=full: both variables set on
#       the session; resumed without them, both rebound to empty, never
#       inherited, like MERGE; --review-floor=medium: invalid_var, no session;
#       a repeated --review-ceiling: duplicate_var; a coordinated PLAN takes
#       the bound too
#     a coordinated PLAN: execute-coordinated.md under the same execute-<slug>
#       name, no run_id minted before setup, the five variables bound empty;
#       --store session then an attach without it: STORE rebound to empty;
#       a malformed --adopt-run on a coordinated PLAN: koto's invalid_var;
#       --follow-up <node>=<url> on a coordinated PLAN: accepted by koto's
#       value allowlist and the template's pattern, FOLLOW_UP=`<node> <url>`;
#       --store on a single-pr PLAN: koto's unknown_var, worded for the flag;
#       on a live execute.md session koto's template_mismatch (session
#       unchanged, outcome=error step=execute:refused, recorded on the leg
#       under --koto-leg); a retained terminal execute.md session replaced
#     the review round: a real replace of a paused single-pr run, and of a
#       finished execute.md run by a coordinated PLAN, carries it byte for byte
#
# koto status does not print a session's variables, so the effective value is
# read from the session's own log: the init event's variables with every
# variables_rebound event applied in order.
#
# Usage: execute-open_test.sh
# Exit codes: 0 all pass (or koto absent), 1 a failure

set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)
OPEN="$SCRIPT_DIR/execute-open.sh"
REPO_ROOT=$(CDPATH='' cd "$SCRIPT_DIR/../../.." && pwd)
KOTO_OPEN="$REPO_ROOT/scripts/koto-open.sh"
TEMPLATE="$SCRIPT_DIR/../koto-templates/execute.md"

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL: $*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

command -v jq >/dev/null 2>&1 || { echo "FAIL: jq is required" >&2; exit 1; }

WORK=$(mktemp -d "${TMPDIR:-/tmp}/execute-open-test.XXXXXX") || exit 1
ktg_on_exit 'rm -rf "$WORK"'
export HOME="$WORK/home"
mkdir -p "$HOME"
# The held-pull-request setting reads off for every case but the ones that set
# it, so the line an unset setting prints doesn't reach the other cases'
# stderr. The variable is named through HV: scripts/held-setting.sh is the
# only script that may spell it out.
HV="SHIRABE_HELD""_PR"
export "$HV=off"

FIXREPO="$WORK/repo"
mkdir -p "$FIXREPO"
(cd "$FIXREPO" && git init -q . && git config user.email t@example.com && git config user.name t \
    && git commit -q --allow-empty -m init) >/dev/null 2>&1

# The plugin root is a stand-in: no case here ticks, so no action runs, and a
# checkout path outside koto's --var allowlist can't get in the way.
export CLAUDE_PLUGIN_ROOT=/koto-probe

# tokens <json array> — a tokens file in a private directory outside the work
# tree, as SKILL.md has the agent write it.
tokens() {
    local d
    d=$(cd "$FIXREPO" && bash "$KOTO_OPEN" --alloc-dir)
    printf '%s' "$1" > "$d/tokens.json"
    TOKENS="$d/tokens.json"
}

run_open() { # run_open <json array> [env...]
    tokens "$1"
    shift
    OUT=$(cd "$FIXREPO" && env "$@" bash "$OPEN" "$TOKENS" 2>"$WORK/stderr")
    RC=$?
    ERR=$(cat "$WORK/stderr")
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
    OUT=$(cd "$FIXREPO" && KOTO_STUB_LOG="$WORK/stub.log" PATH="$STUB_BIN:$PATH" bash "$OPEN" "$TOKENS" 2>/dev/null)
    RC=$?
    if [ "$RC" -eq 64 ] && [ ! -s "$WORK/stub.log" ] && [ ! -e "$TOKENS" ]; then
        pass "own refusal: $1 (exit 64, no koto call, tokens file removed)"
    else
        fail "own refusal: $1: exit $RC, koto calls [$(cat "$WORK/stub.log")], out [$OUT]"
    fi
}
own_refusal "--koto-leg with no colon" '["docs/plans/PLAN-t.md","--koto-leg=abc"]'
own_refusal "--koto-leg naming another leg" '["docs/plans/PLAN-t.md","--koto-leg=req1:scope"]'
own_refusal "--koto-leg with an empty request id" '["docs/plans/PLAN-t.md","--koto-leg=:execute"]'
own_refusal "--koto-leg given twice" '["docs/plans/PLAN-t.md","--koto-leg=r1:execute","--koto-leg","r2:execute"]'
own_refusal "a tokens file that is not an array of strings" '{"plan":"x"}'

# A multi-pr PLAN runs through /work-on: refused before any koto call, naming
# /work-on as the entry point.
mkdir -p "$FIXREPO/docs/plans"
printf -- '---\nschema: plan/v1\nstatus: Active\nexecution_mode: multi-pr\n---\n\n# PLAN: multi\n' \
    > "$FIXREPO/docs/plans/PLAN-multi.md"
: > "$WORK/stub.log"
tokens '["docs/plans/PLAN-multi.md","--auto","--koto-leg=req1:execute"]'
OUT=$(cd "$FIXREPO" && KOTO_STUB_LOG="$WORK/stub.log" PATH="$STUB_BIN:$PATH" bash "$OPEN" "$TOKENS" 2>"$WORK/stderr")
RC=$?
if [ "$RC" -eq 64 ] && [ "$OUT" = "error=multi-pr" ] && [ ! -s "$WORK/stub.log" ] && [ ! -e "$TOKENS" ] \
    && grep -q '/work-on docs/plans/PLAN-multi.md' "$WORK/stderr"; then
    pass "a multi-pr PLAN: error=multi-pr, exit 64, no koto call, /work-on named, tokens file removed"
else
    fail "multi-pr PLAN: exit $RC, out [$OUT], koto calls [$(cat "$WORK/stub.log")], stderr [$(cat "$WORK/stderr")]"
fi
# The control: the same PLAN at single-pr is not refused here and reaches koto.
printf -- '---\nschema: plan/v1\nstatus: Active\nexecution_mode: single-pr\n---\n\n# PLAN: single\n' \
    > "$FIXREPO/docs/plans/PLAN-single.md"
: > "$WORK/stub.log"
tokens '["docs/plans/PLAN-single.md"]'
OUT=$(cd "$FIXREPO" && KOTO_STUB_LOG="$WORK/stub.log" PATH="$STUB_BIN:$PATH" bash "$OPEN" "$TOKENS" 2>/dev/null)
if [ "$OUT" != "error=multi-pr" ] && grep -q 'execute-single' "$WORK/stub.log"; then
    pass "a single-pr PLAN is not refused as multi-pr and reaches koto"
else
    fail "single-pr control: out [$OUT], koto calls [$(cat "$WORK/stub.log")]"
fi
rm -f "$FIXREPO/docs/plans/PLAN-multi.md" "$FIXREPO/docs/plans/PLAN-single.md"

: > "$WORK/stub.log"
OUT=$(cd "$FIXREPO" && KOTO_STUB_LOG="$WORK/stub.log" PATH="$STUB_BIN:$PATH" bash "$OPEN" "$WORK/missing.json" 2>/dev/null)
[ $? -eq 64 ] && [ ! -s "$WORK/stub.log" ] && pass "own refusal: a missing tokens file" \
    || fail "missing tokens file"

# A slug whose execute-<slug> no session can have (tsukumogami/shirabe#2953),
# against a koto that answers its status not found and one that refuses it. The
# open runs under a time limit: it once waited forever for a lock file whose
# name was too long to create. The script's slug check already refuses letters
# outside ASCII, so length is the one way past it.
LONG_BIN="$WORK/long-bin"
mkdir -p "$LONG_BIN"
cat > "$LONG_BIN/koto" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${KOTO_STUB_LOG:?}"
if [ "${1-}" = status ]; then
    if [ -n "${KOTO_STUB_GUARDED-}" ]; then
        printf '{"code":"invalid_session","command":"status","error":"invalid session name: %s"}\n' "$2"
    else
        printf '{"command":"status","error":"workflow '"'%s'"' not found"}\n' "$2"
    fi
fi
exit 2
STUB
chmod +x "$LONG_BIN/koto"
LONG_SLUG=$(printf '%0300d' 0)
for guarded in "" 1; do
    label="an over-long slug, koto status ${guarded:+refusing the name}"
    [ -n "$guarded" ] || label="${label}answering not found"
    : > "$WORK/stub.log"
    tokens '["docs/plans/PLAN-'"$LONG_SLUG"'.md"]'
    (cd "$FIXREPO" && KOTO_STUB_GUARDED="$guarded" KOTO_STUB_LOG="$WORK/stub.log" PATH="$LONG_BIN:$PATH" \
        exec bash "$OPEN" "$TOKENS" >"$WORK/long.out" 2>"$WORK/stderr") &
    open_pid=$!
    waited=0
    while kill -0 "$open_pid" 2>/dev/null && [ "$waited" -lt 30 ]; do sleep 1; waited=$((waited + 1)); done
    if kill "$open_pid" 2>/dev/null; then
        wait "$open_pid" 2>/dev/null
        fail "$label: still running after 30s, koto calls [$(cut -c1-60 "$WORK/stub.log")]"
        continue
    fi
    wait "$open_pid"
    RC=$?
    if [ "$RC" -ne 0 ] && grep -q "^init execute-$LONG_SLUG " "$WORK/stub.log" \
        && ! grep -q '^status ' "$WORK/stub.log" && ! grep -q 'koto status' "$WORK/stderr"; then
        pass "$label: no session, no status read, and koto init refuses it"
    else
        fail "$label: exit $RC, out [$(cat "$WORK/long.out")], koto calls [$(cut -c1-60 "$WORK/stub.log")], stderr [$(cat "$WORK/stderr")]"
    fi
done

# The pairs the tokens become, read from a stub that keeps a copy of the vars
# file koto would have been handed (koto-open.sh removes the original). With
# KOTO_STUB_STATUS set, the stub answers `koto status` with it, as koto would
# for the session the invocation names; without it there is no such session.
PAIRS_BIN="$WORK/pairs-bin"
mkdir -p "$PAIRS_BIN"
cat > "$PAIRS_BIN/koto" <<'STUB'
#!/usr/bin/env bash
[ -n "${KOTO_STUB_LOG-}" ] && printf '%s\n' "$*" >> "$KOTO_STUB_LOG"
if [ "${1-}" = status ]; then
    [ -n "${KOTO_STUB_STATUS-}" ] && { printf '%s\n' "$KOTO_STUB_STATUS"; exit 0; }
    printf '{"command":"status","error":"workflow '"'%s'"' not found"}\n' "$2"
    exit 2
fi
prev=""
for a in "$@"; do
    [ "$prev" = "--vars-file" ] && cp -- "$a" "${KOTO_STUB_VARS:?}"
    prev="$a"
done
exit 1
STUB
chmod +x "$PAIRS_BIN/koto"
pairs_of() { # pairs_of <json tokens> [koto status answer]
    rm -f "$WORK/vars.json"
    tokens "$1"
    (cd "$FIXREPO" && KOTO_STUB_VARS="$WORK/vars.json" KOTO_STUB_STATUS="${2-}" PATH="$PAIRS_BIN:$PATH" \
        bash "$OPEN" "$TOKENS" >/dev/null 2>&1)
}
pairs_eq() { # pairs_eq <label> <want> <jq filter>
    local got
    got=$(jq -c "$3" "$WORK/vars.json" 2>/dev/null)
    if [ "$got" = "$2" ]; then pass "$1"; else fail "$1: want [$2], got [$got]"; fi
}
pairs_of '["docs/plans/PLAN-t.md","--merge"]'
pairs_eq "no review-level flags: the pairs are the ones before the flags existed" \
    '["PLAN_DOC","PLAN_SLUG","PLUGIN_ROOT","MERGE","PAUSE_BEFORE_FINALIZE"]' 'map(.[0])'
pairs_of '["docs/plans/PLAN-t.md","--review-floor=standard","--review-ceiling=full"]'
pairs_eq "--review-floor=standard --review-ceiling=full: one pair each" \
    '[["REVIEW_FLOOR","standard"],["REVIEW_CEILING","full"]]' 'map(select(.[0] | startswith("REVIEW_")))'
pairs_of '["docs/plans/PLAN-t.md","--review-ceiling=light","--review-ceiling=full","--review-floor"]'
pairs_eq "a repeat is two pairs and a bare flag its literal token, both left to koto" \
    '[["REVIEW_FLOOR","--review-floor"],["REVIEW_CEILING","light"],["REVIEW_CEILING","full"]]' \
    'map(select(.[0] | startswith("REVIEW_")))'

# --step-drafts=off turns the step agent's drafts off; with no flag there is no
# pair (the no-flag case above pins the list), and the template reads empty as on.
pairs_of '["docs/plans/PLAN-t.md","--step-drafts=off"]'
pairs_eq "--step-drafts=off: one STEP_DRAFTS pair" \
    '[["STEP_DRAFTS","off"]]' 'map(select(.[0] == "STEP_DRAFTS"))'

# --max-concurrent-steps=N is the limit on steps started together; with no
# flag there is no pair (the no-flag case above pins the list), and the
# template reads empty as 2. koto's pattern judges the value, so a value
# outside 1 to 6 and a bare flag are passed as given.
pairs_of '["docs/plans/PLAN-t.md","--max-concurrent-steps=1"]'
pairs_eq "--max-concurrent-steps=1: one MAX_CONCURRENT_STEPS pair" \
    '[["MAX_CONCURRENT_STEPS","1"]]' 'map(select(.[0] == "MAX_CONCURRENT_STEPS"))'
pairs_of '["docs/plans/PLAN-t.md","--max-concurrent-steps=9","--max-concurrent-steps"]'
pairs_eq "--max-concurrent-steps: a value out of range and a bare flag are left to koto" \
    '[["MAX_CONCURRENT_STEPS","9"],["MAX_CONCURRENT_STEPS","--max-concurrent-steps"]]' \
    'map(select(.[0] == "MAX_CONCURRENT_STEPS"))'

# The verification deferral (#1017): one pair per flag given, none without
# them (the no-flag case above already pins the list), and /work-on's own two
# refusals before any koto call.
pairs_of '["docs/plans/PLAN-t.md","--verification=hosted-ci","--verification-reason=host is in a measurement window until 02:40Z"]'
pairs_eq "--verification=hosted-ci with a reason: one pair each, the reason unchanged" \
    '[["VERIFICATION","hosted-ci"],["VERIFICATION_DEFERRAL_REASON","host is in a measurement window until 02:40Z"]]' \
    'map(select(.[0] | startswith("VERIFICATION")))'
pairs_of '["docs/plans/PLAN-t.md","--verification=local"]'
pairs_eq "--verification=local alone: one pair, no reason" '[["VERIFICATION","local"]]' \
    'map(select(.[0] | startswith("VERIFICATION")))'
pairs_of '["docs/plans/PLAN-t.md","--verification=sometimes","--verification-reason=x"]'
pairs_eq "a value outside local and hosted-ci is passed through for koto's invalid_var" \
    '[["VERIFICATION","sometimes"],["VERIFICATION_DEFERRAL_REASON","x"]]' 'map(select(.[0] | startswith("VERIFICATION")))'
own_refusal "--verification=hosted-ci with no reason" '["docs/plans/PLAN-t.md","--verification=hosted-ci"]'
own_refusal "--verification=hosted-ci with an empty reason" '["docs/plans/PLAN-t.md","--verification=hosted-ci","--verification-reason="]'
own_refusal "a reason with an apostrophe and a comma" \
    "[\"docs/plans/PLAN-t.md\",\"--verification=hosted-ci\",\"--verification-reason=host can't run suites, CI only\"]"
own_refusal "a bad reason with --verification=local" \
    "[\"docs/plans/PLAN-t.md\",\"--verification=local\",\"--verification-reason=can't\"]"
# The words are /work-on's: the refusal names the characters and the allowlist.
tokens "[\"docs/plans/PLAN-t.md\",\"--verification=hosted-ci\",\"--verification-reason=host can't run suites, CI only\"]"
OUT=$(cd "$FIXREPO" && KOTO_STUB_LOG="$WORK/stub.log" PATH="$STUB_BIN:$PATH" bash "$OPEN" "$TOKENS" 2>"$WORK/stderr")
if [ "$OUT" = "error=usage" ] && grep -qF "\"'\" \",\"" "$WORK/stderr" \
    && grep -qF "apostrophes and commas are not among them" "$WORK/stderr" \
    && grep -q '^execute-open: --verification-reason has characters' "$WORK/stderr"; then
    pass "a bad reason: execute-open names the characters in /work-on's words"
else
    fail "bad reason wording: out [$OUT], stderr [$(cat "$WORK/stderr")]"
fi

# A retained paused_for_review session makes the invocation the finalize
# resume, which passes PAUSE_BEFORE_FINALIZE=false. From koto 0.17.0 `koto
# status` also answers for a session koto removed at that terminal, with
# "removed": true and the same state; a removed pause has nothing to resume, so
# the invocation keeps the interactive default.
PAUSED='{"name":"execute-t","current_state":"paused_for_review","is_terminal":true}'
pairs_of '["docs/plans/PLAN-t.md"]' "$PAUSED"
pairs_eq "a kept paused_for_review session: the resume passes PAUSE_BEFORE_FINALIZE=false" \
    '"false"' 'map(select(.[0] == "PAUSE_BEFORE_FINALIZE"))[0][1]'
pairs_of '["docs/plans/PLAN-t.md"]' "$(printf '%s' "$PAUSED" | jq -c '. + {removed: true}')"
pairs_eq "a paused_for_review session koto removed (removed: true) is no resume: PAUSE_BEFORE_FINALIZE stays true" \
    '"true"' 'map(select(.[0] == "PAUSE_BEFORE_FINALIZE"))[0][1]'

# The five coordinated variables. A coordinated PLAN passes each exactly once,
# empty when its flag is absent, so an attach rebinds an earlier value away; a
# single-pr PLAN passes one only when its flag was given, for koto to refuse.
export SHIRABE_STATE_DIR="$WORK/state"
mkdir -p "$FIXREPO/docs/plans"
printf -- '---\nschema: plan/v1\nstatus: Active\nexecution_mode: coordinated\n---\n\n# PLAN: cpairs\n' \
    > "$FIXREPO/docs/plans/PLAN-cpairs.md"
COORD_VARS='["STORE","COORDINATION_PR","FOLLOW_UP","FOLLOW_UP_REMOVE","ADOPT_RUN"]'
coord_pairs='map(select(.[0] as $v | '"$COORD_VARS"' | index($v)))'
pairs_of '["docs/plans/PLAN-cpairs.md"]'
pairs_eq "a coordinated PLAN with none of the flags: each of the five variables once, empty" \
    '[["STORE",""],["COORDINATION_PR",""],["FOLLOW_UP",""],["FOLLOW_UP_REMOVE",""],["ADOPT_RUN",""]]' "$coord_pairs"
pairs_of '["docs/plans/PLAN-cpairs.md","--store","session","--coordination-pr=https://github.com/o/r/pull/10","--follow-up","pr-a=https://github.com/o/r/pull/11","--remove","--adopt-run","0123456789abcdef0123456789abcdef"]'
pairs_eq "a coordinated PLAN with every flag, in both spellings: each value once, --follow-up's first = a space" \
    '[["STORE","session"],["COORDINATION_PR","https://github.com/o/r/pull/10"],["FOLLOW_UP","pr-a https://github.com/o/r/pull/11"],["FOLLOW_UP_REMOVE","true"],["ADOPT_RUN","0123456789abcdef0123456789abcdef"]]' \
    "$coord_pairs"
pairs_of '["docs/plans/PLAN-cpairs.md","--max-concurrent-steps=3","--step-drafts=off"]'
pairs_eq "a coordinated PLAN takes no MAX_CONCURRENT_STEPS or STEP_DRAFTS pair" \
    '[]' 'map(select(.[0] == "MAX_CONCURRENT_STEPS" or .[0] == "STEP_DRAFTS"))'
pairs_of '["docs/plans/PLAN-cpairs.md","--store","session","--coordination-pr=https://github.com/o/r/pull/10","--follow-up","pr-a=https://github.com/o/r/pull/11","--remove","--adopt-run","0123456789abcdef0123456789abcdef"]'
pairs_eq "a flag's separate value is never read as the PLAN" '"docs/plans/PLAN-cpairs.md"' 'map(select(.[0] == "PLAN_DOC"))[0][1]'
pairs_of '["docs/plans/PLAN-cpairs.md","--store","github","--store=session"]'
pairs_eq "a repeated --store is two pairs, left to koto's duplicate_var" '[["STORE","github"],["STORE","session"]]' \
    'map(select(.[0] == "STORE"))'
pairs_of '["docs/plans/PLAN-t.md","--merge"]'
pairs_eq "a single-pr PLAN without the flags passes none of the five" '[]' "$coord_pairs"
pairs_of '["docs/plans/PLAN-t.md","--store","session"]'
pairs_eq "a single-pr PLAN with --store passes it, for koto's unknown_var" '[["STORE","session"]]' "$coord_pairs"
own_refusal "a --store with no value" '["docs/plans/PLAN-cpairs.md","--store"]'
own_refusal "a --coordination-pr followed by another flag" '["docs/plans/PLAN-cpairs.md","--coordination-pr","--merge"]'
own_refusal "--remove without --follow-up" '["docs/plans/PLAN-cpairs.md","--remove"]'
own_refusal "a --follow-up value with no =" '["docs/plans/PLAN-cpairs.md","--follow-up","core"]'
own_refusal "a --follow-up= value with no =" '["docs/plans/PLAN-cpairs.md","--follow-up=core"]'
# The verification deferral on a coordinated PLAN (#1047): the two pairs pass
# as on a single-pr one, only when their flag is given (no empty pair: neither
# is rebind, and an empty VERIFICATION is outside its values), and /work-on's
# two refusals still come first.
pairs_of '["docs/plans/PLAN-cpairs.md","--verification=hosted-ci","--verification-reason=CI only"]'
pairs_eq "a coordinated PLAN with --verification=hosted-ci and a reason: one pair each, the reason unchanged" \
    '[["VERIFICATION","hosted-ci"],["VERIFICATION_DEFERRAL_REASON","CI only"]]' \
    'map(select(.[0] | startswith("VERIFICATION")))'
pairs_of '["docs/plans/PLAN-cpairs.md","--verification=local"]'
pairs_eq "a coordinated PLAN with --verification=local alone: one pair, no reason" '[["VERIFICATION","local"]]' \
    'map(select(.[0] | startswith("VERIFICATION")))'
pairs_of '["docs/plans/PLAN-cpairs.md"]'
pairs_eq "a coordinated PLAN without the flags: no verification pair at all" '[]' \
    'map(select(.[0] | startswith("VERIFICATION")))'
own_refusal "--verification=hosted-ci with no reason on a coordinated PLAN" \
    '["docs/plans/PLAN-cpairs.md","--verification=hosted-ci"]'
own_refusal "a reason with an apostrophe on a coordinated PLAN" \
    "[\"docs/plans/PLAN-cpairs.md\",\"--verification=hosted-ci\",\"--verification-reason=can't\"]"
tokens '["docs/plans/PLAN-cpairs.md","--verification=hosted-ci","--verification-reason=CI only"]'
: > "$WORK/stub.log"
OUT=$(cd "$FIXREPO" && KOTO_STUB_LOG="$WORK/stub.log" KOTO_STUB_VARS="$WORK/vars.json" \
    PATH="$PAIRS_BIN:$PATH" bash "$OPEN" "$TOKENS" 2>"$WORK/stderr")
if [ "$OUT" != "error=usage" ] && ! grep -q 'single-pr PLAN only' "$WORK/stderr" \
    && grep -q '^init execute-cpairs --template .*/execute-coordinated.md' "$WORK/stub.log"; then
    pass "a coordinated PLAN with the deferral reaches koto init on execute-coordinated.md, with no refusal of its own"
else
    fail "coordinated deferral open: out [$OUT], stub log [$(cat "$WORK/stub.log")], stderr [$(cat "$WORK/stderr")]"
fi

# A live coordinated session past coord_setup refuses the setup-only flags:
# setup has run, so they would be accepted and never applied.
LOOPING='{"name":"execute-cpairs","current_state":"coord_loop","is_terminal":false}'
for flag in '"--store","session"' '"--coordination-pr","https://github.com/o/r/pull/10"' \
            '"--follow-up","pr-a=https://github.com/o/r/pull/11"' '"--adopt-run","0123456789abcdef0123456789abcdef"'; do
    : > "$WORK/stub.log"
    tokens "[\"docs/plans/PLAN-cpairs.md\",$flag]"
    OUT=$(cd "$FIXREPO" && KOTO_STUB_LOG="$WORK/stub.log" KOTO_STUB_VARS="$WORK/vars.json" KOTO_STUB_STATUS="$LOOPING" \
        PATH="$PAIRS_BIN:$PATH" bash "$OPEN" "$TOKENS" 2>"$WORK/stderr")
    RC=$?
    if [ "$RC" -eq 64 ] && [ "$OUT" = "error=flag-needs-setup" ] && ! grep -q '^init' "$WORK/stub.log" \
        && grep -q 'coord_loop' "$WORK/stderr"; then
        pass "a live session at coord_loop with [$flag]: error=flag-needs-setup, exit 64, no koto init"
    else
        fail "flag-needs-setup [$flag]: exit $RC, out [$OUT], calls [$(tr '\n' ';' < "$WORK/stub.log")]"
    fi
done
: > "$WORK/stub.log"
tokens '["docs/plans/PLAN-cpairs.md","--store","session"]'
OUT=$(cd "$FIXREPO" && KOTO_STUB_LOG="$WORK/stub.log" KOTO_STUB_VARS="$WORK/vars.json" \
    KOTO_STUB_STATUS='{"name":"execute-cpairs","current_state":"coord_setup","is_terminal":false}' \
    PATH="$PAIRS_BIN:$PATH" bash "$OPEN" "$TOKENS" 2>/dev/null)
if [ "$OUT" != "error=flag-needs-setup" ] && grep -q '^init' "$WORK/stub.log"; then
    pass "a live session still at coord_setup takes --store: koto init is called"
else
    fail "at coord_setup: out [$OUT], calls [$(tr '\n' ';' < "$WORK/stub.log")]"
fi
: > "$WORK/stub.log"
tokens '["docs/plans/PLAN-cpairs.md"]'
OUT=$(cd "$FIXREPO" && KOTO_STUB_LOG="$WORK/stub.log" KOTO_STUB_VARS="$WORK/vars.json" KOTO_STUB_STATUS="$LOOPING" \
    PATH="$PAIRS_BIN:$PATH" bash "$OPEN" "$TOKENS" 2>/dev/null)
if [ "$OUT" != "error=flag-needs-setup" ] && grep -q '^init' "$WORK/stub.log"; then
    pass "a live session past coord_setup without the flags is attached as before"
else
    fail "past coord_setup, no flags: out [$OUT]"
fi

# A lock another live opener holds: error=session-busy, no koto init.
mkdir -p "$SHIRABE_STATE_DIR/execute-carry/execute-cpairs.lock"
sleep 60 &
HOLDER=$!
printf '%s\n' "$HOLDER" > "$SHIRABE_STATE_DIR/execute-carry/execute-cpairs.lock/pid"
: > "$WORK/stub.log"
tokens '["docs/plans/PLAN-cpairs.md"]'
OUT=$(cd "$FIXREPO" && KOTO_STUB_LOG="$WORK/stub.log" KOTO_STUB_VARS="$WORK/vars.json" \
    PATH="$PAIRS_BIN:$PATH" bash "$OPEN" "$TOKENS" 2>/dev/null)
RC=$?
kill "$HOLDER" 2>/dev/null; wait "$HOLDER" 2>/dev/null
if [ "$RC" -eq 64 ] && [ "$OUT" = "error=session-busy" ] && ! grep -q '^init' "$WORK/stub.log"; then
    pass "a lock a live opener holds: error=session-busy, exit 64, no koto init"
else
    fail "session-busy: exit $RC, out [$OUT]"
fi
# The same lock, its holder gone: taken over, and released after the open.
: > "$WORK/stub.log"
tokens '["docs/plans/PLAN-cpairs.md"]'
OUT=$(cd "$FIXREPO" && KOTO_STUB_LOG="$WORK/stub.log" KOTO_STUB_VARS="$WORK/vars.json" \
    PATH="$PAIRS_BIN:$PATH" bash "$OPEN" "$TOKENS" 2>/dev/null)
if grep -q '^init' "$WORK/stub.log" && [ ! -e "$SHIRABE_STATE_DIR/execute-carry/execute-cpairs.lock" ]; then
    pass "a lock whose holder is gone is taken over, and released when the opener exits"
else
    fail "stale lock: out [$OUT], lock [$(ls "$SHIRABE_STATE_DIR/execute-carry" 2>&1)]"
fi
# The lock as this version writes it, a file holding the pid: a live holder
# makes the opener busy.
sleep 60 &
HOLDER=$!
printf '%s\n' "$HOLDER" > "$SHIRABE_STATE_DIR/execute-carry/execute-cpairs.lock"
: > "$WORK/stub.log"
tokens '["docs/plans/PLAN-cpairs.md"]'
OUT=$(cd "$FIXREPO" && KOTO_STUB_LOG="$WORK/stub.log" KOTO_STUB_VARS="$WORK/vars.json" \
    PATH="$PAIRS_BIN:$PATH" bash "$OPEN" "$TOKENS" 2>/dev/null)
RC=$?
kill "$HOLDER" 2>/dev/null; wait "$HOLDER" 2>/dev/null
rm -f "$SHIRABE_STATE_DIR/execute-carry/execute-cpairs.lock"
if [ "$RC" -eq 64 ] && [ "$OUT" = "error=session-busy" ] && ! grep -q '^init' "$WORK/stub.log"; then
    pass "a lock file a live opener holds: error=session-busy, exit 64, no koto init"
else
    fail "session-busy, lock file: exit $RC, out [$OUT]"
fi
# Five openers race for one session's lock, under a mkdir that reports success
# for a directory that already exists, the way uutils mkdir (Ubuntu 26.04) did
# when it lost the race to create one. The opener that gets the lock is held at
# its koto status read until the others have given up.
RACE="$WORK/race"
rm -rf "$RACE"
mkdir -p "$RACE/bin"
printf '#!/bin/sh\nexec %s -p "$@"\n' "$(command -v mkdir)" > "$RACE/bin/mkdir"
cat > "$RACE/bin/koto" <<EOF
#!/usr/bin/env bash
if [ "\${1-}" = status ]; then
    : > "$RACE/in.\$\$"
    n=0
    until [ -e "$RACE/release" ] || [ "\$n" -ge 150 ]; do sleep 0.1; n=\$((n + 1)); done
fi
exec "$PAIRS_BIN/koto" "\$@"
EOF
chmod +x "$RACE/bin/mkdir" "$RACE/bin/koto"
: > "$WORK/stub.log"
PIDS=""
for i in 1 2 3 4 5; do
    tokens '["docs/plans/PLAN-cpairs.md"]'
    (cd "$FIXREPO" && KOTO_STUB_LOG="$WORK/stub.log" KOTO_STUB_VARS="$WORK/vars.json" \
        PATH="$RACE/bin:$PAIRS_BIN:$PATH" bash "$OPEN" "$TOKENS" > "$RACE/out.$i" 2>/dev/null
     echo "$?" > "$RACE/rc.$i") &
    PIDS="$PIDS $!"
done
n=0
until [ "$(ls "$RACE" | grep -c '^rc\.')" -ge 4 ] || [ "$n" -ge 150 ]; do sleep 0.1; n=$((n + 1)); done
INSIDE=$(ls "$RACE" | grep -c '^in\.')
: > "$RACE/release"
# shellcheck disable=SC2086
wait $PIDS
BUSY=$(cat "$RACE"/out.* | grep -c '^error=session-busy$')
if [ "$INSIDE" -eq 1 ] && [ "$BUSY" -eq 4 ] && [ ! -e "$SHIRABE_STATE_DIR/execute-carry/execute-cpairs.lock" ]; then
    pass "five openers racing for one session's lock: exactly one wins, four are busy, and the lock is released"
else
    fail "five openers racing for one session's lock: exactly one wins: $INSIDE inside, $BUSY busy, lock [$(ls "$SHIRABE_STATE_DIR/execute-carry" 2>&1)]"
fi
rm -f "$FIXREPO/docs/plans/PLAN-cpairs.md"

# A PLAN the cascade deleted takes its run's mode: the session's run/setup,
# else the opener's snapshot, else the PLAN's last committed version. The stub
# answers `context exists|get <s> run/setup` with KOTO_STUB_SETUP when it is
# set, `status` as no such session, and every other call as absent or failed;
# the template koto would have been handed is in the init call it logs.
MODE_BIN="$WORK/mode-bin"
mkdir -p "$MODE_BIN"
cat > "$MODE_BIN/koto" <<'STUB'
#!/usr/bin/env bash
[ -n "${KOTO_STUB_LOG-}" ] && printf '%s\n' "$*" >> "$KOTO_STUB_LOG"
if [ "${1-} ${2-}" = "context exists" ] && [ "${4-}" = run/setup ] && [ -n "${KOTO_STUB_SETUP-}" ]; then exit 0; fi
if [ "${1-} ${2-}" = "context get" ] && [ "${4-}" = run/setup ] && [ -n "${KOTO_STUB_SETUP-}" ]; then
    printf '%s\n' "$KOTO_STUB_SETUP"
    exit 0
fi
if [ "${1-}" = status ]; then
    printf '{"command":"status","error":"workflow '"'%s'"' not found"}\n' "$2"
    exit 2
fi
exit 1
STUB
chmod +x "$MODE_BIN/koto"
template_of() { # template_of <json tokens> [KOTO_STUB_SETUP] -- the template the init call named
    : > "$WORK/stub.log"
    tokens "$1"
    (cd "$FIXREPO" && KOTO_STUB_LOG="$WORK/stub.log" KOTO_STUB_SETUP="${2-}" PATH="$MODE_BIN:$PATH" \
        bash "$OPEN" "$TOKENS" >/dev/null 2>&1)
    sed -n 's#^init [^ ]* .*--template [^ ]*/\([^/ ]*\.md\).*#\1#p' "$WORK/stub.log" | tail -1
}
SETUP_COORD='{"mode":"coordinated","store":"github"}'
got=$(template_of '["docs/plans/PLAN-gone.md"]' "$SETUP_COORD")
[ "$got" = execute-coordinated.md ] \
    && pass "a deleted PLAN whose session holds run/setup (mode coordinated) opens execute-coordinated.md" \
    || fail "deleted PLAN, session record: template [$got], calls [$(tr '\n' ';' < "$WORK/stub.log")]"
mkdir -p "$SHIRABE_STATE_DIR/execute-carry/execute-snapgone"
printf '%s\n' '{"run/setup":{"mode":"coordinated"}}' > "$SHIRABE_STATE_DIR/execute-carry/execute-snapgone/record.json"
got=$(template_of '["docs/plans/PLAN-snapgone.md"]')
[ "$got" = execute-coordinated.md ] && pass "a deleted PLAN with only the opener's snapshot opens execute-coordinated.md" \
    || fail "deleted PLAN, snapshot: template [$got]"
rm -rf "$SHIRABE_STATE_DIR/execute-carry/execute-snapgone"
printf -- '---\nschema: plan/v1\nstatus: Active\nexecution_mode: coordinated\n---\n\n# PLAN: hist\n' \
    > "$FIXREPO/docs/plans/PLAN-hist.md"
printf -- '---\nschema: plan/v1\nstatus: Active\nexecution_mode: single-pr\n---\n\n# PLAN: hsingle\n' \
    > "$FIXREPO/docs/plans/PLAN-hsingle.md"
(cd "$FIXREPO" && git add docs/plans/PLAN-hist.md docs/plans/PLAN-hsingle.md && git commit -q -m "docs: plans" \
    && git rm -q docs/plans/PLAN-hist.md docs/plans/PLAN-hsingle.md && git commit -q -m "chore: cascade")
got=$(template_of '["docs/plans/PLAN-hist.md"]')
[ "$got" = execute-coordinated.md ] \
    && pass "a deleted coordinated PLAN with no session and no snapshot opens execute-coordinated.md from git history" \
    || fail "deleted PLAN, history: template [$got]"
got=$(template_of '["docs/plans/PLAN-hsingle.md"]')
[ "$got" = execute.md ] && pass "a deleted single-pr PLAN stays on execute.md" || fail "deleted single-pr PLAN: template [$got]"
got=$(template_of '["docs/plans/PLAN-never.md"]')
[ "$got" = execute.md ] && pass "a PLAN that never existed stays on execute.md" || fail "a PLAN that never existed: template [$got]"

# --- engine-free: plan_abs on a moved attach ----------------------------------
# The run's checkout moved: the coordinated session is attached from a new
# clone, and the plan_abs it recorded names the old one. A stub koto answers
# status (a live run at coord_loop), init (attached, or KOTO_STUB_OUTCOME), and
# context reads and writes from files under KOTO_STUB_STORE.
REROOT_BIN="$WORK/reroot-bin"
mkdir -p "$REROOT_BIN"
cat > "$REROOT_BIN/koto" <<'STUB'
#!/usr/bin/env bash
d="${KOTO_STUB_STORE:?}"
case "${1-} ${2-}" in
    "status "*) printf '{"name":"%s","current_state":"coord_loop","is_terminal":false}\n' "$2"; exit 0 ;;
    "init "*) printf '{"outcome":"%s"}\n' "${KOTO_STUB_OUTCOME:-attached}"; exit 0 ;;
    "context exists") [ -f "$d/$3/$4" ]; exit ;;
    "context get") [ -f "$d/$3/$4" ] || exit 1; cat "$d/$3/$4"; exit 0 ;;
    "context add") mkdir -p "$(dirname "$d/$3/$4")"; cat > "$d/$3/$4"; exit 0 ;;
    "context remove") rm -f "$d/$3/$4"; exit 0 ;;
esac
exit 1
STUB
chmod +x "$REROOT_BIN/koto"
RR_STORE="$WORK/reroot-store"
RR_GONE="$WORK/old-checkout/docs/plans/PLAN-mv.md"
# rr_checkout <dir> <branch> <origin URL>: a checkout holding the coordinated PLAN.
rr_checkout() {
    mkdir -p "$1/docs/plans"
    printf -- '---\nschema: plan/v1\nexecution_mode: coordinated\n---\n\n# PLAN: mv\n' > "$1/docs/plans/PLAN-mv.md"
    (cd "$1" && git init -q . && git config user.email t@example.com && git config user.name t \
        && git add -A && git commit -q -m plan && git checkout -q -b "$2" \
        && git remote add origin "$3") >/dev/null 2>&1
}
# rr_open <dir> [env...]: execute-open.sh on PLAN-mv.md from <dir>, over a
# session recording coord/mv, acme/plans and plan_abs $RR_ABS.
rr_open() {
    local dir="$1"
    shift
    rm -rf "$RR_STORE"
    mkdir -p "$RR_STORE/execute-mv"
    printf '%s' "$RR_ABS" > "$RR_STORE/execute-mv/plan_abs"
    printf '%s' coord/mv > "$RR_STORE/execute-mv/coord_branch"
    printf '%s' acme/plans > "$RR_STORE/execute-mv/home_repo"
    tokens '["docs/plans/PLAN-mv.md"]'
    OUT=$(cd "$dir" && env KOTO_STUB_STORE="$RR_STORE" PATH="$REROOT_BIN:$PATH" "$@" bash "$OPEN" "$TOKENS" 2>"$WORK/stderr")
    RC=$?
    ERR=$(cat "$WORK/stderr")
}
# koto-open.sh's lines for the stub's attach, then this script's session line.
RR_WANT=$(printf 'opened=attached\nrebound={}\nsession=execute-mv')
rr_checkout "$WORK/rr-moved" coord/mv https://github.com/acme/plans.git
rr_checkout "$WORK/rr-branch" coord/other https://github.com/acme/plans.git
rr_checkout "$WORK/rr-repo" coord/mv https://github.com/acme/other.git
RR_NEW="$(cd "$WORK/rr-moved/docs/plans" && pwd -P)/PLAN-mv.md"
RR_ABS="$RR_GONE"
rr_open "$WORK/rr-moved"
if [ "$RC" -eq 0 ] && [ "$OUT" = "$RR_WANT" ] && [ "$(cat "$RR_STORE/execute-mv/plan_abs")" = "$RR_NEW" ]; then
    pass "a coordinated attach from a moved checkout on coord_branch with home_repo's origin re-roots a gone plan_abs, stdout and exit unchanged"
else
    fail "moved attach: exit $RC, out [$OUT], plan_abs [$(cat "$RR_STORE/execute-mv/plan_abs")]; $ERR"
fi
grep -qF "[$RR_GONE] is gone; re-rooted to [$RR_NEW]" "$WORK/stderr" \
    && pass "the re-root names both paths on stderr" || fail "moved attach stderr: [$ERR]"
RR_ABS="$WORK/rr-branch/docs/plans/PLAN-mv.md"
rr_open "$WORK/rr-moved"
if [ "$RC" -eq 0 ] && [ "$OUT" = "$RR_WANT" ] && [ "$(cat "$RR_STORE/execute-mv/plan_abs")" = "$RR_ABS" ]; then
    pass "a recorded plan_abs that still exists is left unchanged, stdout and exit unchanged"
else
    fail "existing plan_abs: exit $RC, out [$OUT], plan_abs [$(cat "$RR_STORE/execute-mv/plan_abs")]; $ERR"
fi
RR_ABS="$RR_GONE"
rr_open "$WORK/rr-branch"
if [ "$RC" -eq 0 ] && [ "$OUT" = "$RR_WANT" ] && [ "$(cat "$RR_STORE/execute-mv/plan_abs")" = "$RR_GONE" ]; then
    pass "an attach from another branch leaves a gone plan_abs unchanged, stdout and exit unchanged"
else
    fail "other branch: exit $RC, out [$OUT], plan_abs [$(cat "$RR_STORE/execute-mv/plan_abs")]; $ERR"
fi
rr_open "$WORK/rr-repo"
if [ "$RC" -eq 0 ] && [ "$OUT" = "$RR_WANT" ] && [ "$(cat "$RR_STORE/execute-mv/plan_abs")" = "$RR_GONE" ]; then
    pass "an attach from another repository leaves a gone plan_abs unchanged, stdout and exit unchanged"
else
    fail "other repository: exit $RC, out [$OUT], plan_abs [$(cat "$RR_STORE/execute-mv/plan_abs")]; $ERR"
fi
rr_open "$WORK/rr-moved" KOTO_STUB_OUTCOME=replaced
if [ "$RC" -eq 0 ] && [ "$(cat "$RR_STORE/execute-mv/plan_abs")" = "$RR_GONE" ]; then
    pass "only an attach re-roots: a replaced session's plan_abs is left to setup"
else
    fail "replaced: exit $RC, out [$OUT], plan_abs [$(cat "$RR_STORE/execute-mv/plan_abs")]; $ERR"
fi

# The old checkout kept: the run's sessions were rebound to a new clone of the
# same coordination branch while the first checkout stayed on disk, so the
# recorded PLAN still exists. A second stub answers `session list` with the
# session's execution_dir from KOTO_STUB_EXEC_DIR and hands every other call to
# the stub above.
RRL_BIN="$WORK/reroot-list-bin"
mkdir -p "$RRL_BIN"
cat > "$RRL_BIN/koto" <<STUB
#!/usr/bin/env bash
if [ "\${1-} \${2-}" = "session list" ]; then
    jq -cn --arg d "\${KOTO_STUB_EXEC_DIR-}" '[{id: "execute-mv", parent_workflow: null}
        + (if \$d == "" then {} else {execution_dir: \$d} end)]'
    exit 0
fi
exec "$REROOT_BIN/koto" "\$@"
STUB
chmod +x "$RRL_BIN/koto"
rr_checkout "$WORK/rr-old" coord/mv https://github.com/acme/plans.git
git clone -q "$WORK/rr-old" "$WORK/rr-new"
git -C "$WORK/rr-new" remote set-url origin https://github.com/acme/plans.git
RR_OLD="$(cd "$WORK/rr-old/docs/plans" && pwd -P)/PLAN-mv.md"
RR_KEPT_NEW="$(cd "$WORK/rr-new/docs/plans" && pwd -P)/PLAN-mv.md"
RR_ABS="$RR_OLD"
rr_open "$WORK/rr-new" PATH="$RRL_BIN:$PATH" KOTO_STUB_EXEC_DIR="$(cd "$WORK/rr-old" && pwd -P)"
if [ "$RC" -eq 0 ] && [ "$OUT" = "$RR_WANT" ] && [ "$(cat "$RR_STORE/execute-mv/plan_abs")" = "$RR_OLD" ]; then
    pass "an attach from a new checkout the session isn't bound to leaves a kept checkout's plan_abs unchanged"
else
    fail "kept, not rebound: exit $RC, out [$OUT], plan_abs [$(cat "$RR_STORE/execute-mv/plan_abs")]; $ERR"
fi
rr_open "$WORK/rr-new" PATH="$RRL_BIN:$PATH" KOTO_STUB_EXEC_DIR="$(cd "$WORK/rr-new" && pwd -P)"
if [ "$RC" -eq 0 ] && [ "$OUT" = "$RR_WANT" ] && [ "$(cat "$RR_STORE/execute-mv/plan_abs")" = "$RR_KEPT_NEW" ]; then
    pass "a coordinated attach from the checkout the session was rebound to re-roots plan_abs though the old checkout is kept, stdout and exit unchanged"
else
    fail "kept, rebound: --reroot-plan refuses while the old PLAN exists: exit $RC, out [$OUT], plan_abs [$(cat "$RR_STORE/execute-mv/plan_abs")]; $ERR"
fi
grep -qF "re-rooted to [$RR_KEPT_NEW]" "$WORK/stderr" \
    && pass "the kept-checkout re-root names the new path on stderr" || fail "kept attach stderr: [$ERR]"

# --- engine-free: the review round on a replace -------------------------------
# A re-invocation that replaces a finished run carries the round review-round.sh
# recorded there (review_round.json) into the fresh session, byte for byte; an
# attach or a new session gets no write. A stub koto keeps each session's
# context as files under KOTO_STUB_STORE and logs every call beside it.
# KOTO_STUB_OUTCOME is koto init's outcome: replaced empties the session,
# moved moves it to <session>_r1 first, created empties it as a new one, and
# attached leaves it. KOTO_STUB_FAIL makes `context exists`, `get` or `add`
# of review_round.json fail. Each open runs with TMPDIR a fresh directory, so
# a temporary file left behind shows there.
ROUND_BIN="$WORK/round-bin"
mkdir -p "$ROUND_BIN"
cat > "$ROUND_BIN/koto" <<'STUB'
#!/usr/bin/env bash
d="${KOTO_STUB_STORE:?}"
printf '%s\n' "$*" >> "$d.argv"
fail="${KOTO_STUB_FAIL-}"
outcome="${KOTO_STUB_OUTCOME:-replaced}"
case "${1-} ${2-}" in
    "status "*)
        terminal=true
        [ "$outcome" = attached ] && terminal=false
        printf '{"name":"%s","current_state":"done_blocked","is_terminal":%s}\n' "$2" "$terminal"
        exit 0
        ;;
    "init "*)
        case "$outcome" in
            replaced|created) rm -rf "${d:?}/$2"; mkdir -p "$d/$2" ;;
            moved) rm -rf "${d:?}/$2_r1"; mv "$d/$2" "$d/$2_r1"; mkdir -p "$d/$2" ;;
        esac
        case "$outcome" in
            replaced) printf '{"outcome":"replaced","replaced_state":"done_blocked","replaced_result":null}\n' ;;
            moved) printf '{"outcome":"replaced","replaced_state":"done_blocked","replaced_result":null,"moved_to":"%s_r1","moved_reason":"held"}\n' "$2" ;;
            attached) printf '{"outcome":"attached","rebound":{}}\n' ;;
            created) printf '{"outcome":"created"}\n' ;;
        esac
        exit 0
        ;;
    "workflows ") (cd "$d" && for s in *; do printf '%s\n' "$s"; done) | jq -R '{name: ., parent_workflow: null}' | jq -s .; exit 0 ;;
    "session reports") printf '{"complete":true,"reports":[]}\n'; exit 0 ;;
    "decisions open") printf '{"items":[],"unread":[]}\n'; exit 0 ;;
    "context list") printf '[]\n'; exit 0 ;;
    "context exists")
        [ "$fail" = exists ] && [ "$4" = review_round.json ] && exit 3
        [ -f "$d/$3/$4" ]
        exit
        ;;
    "context get")
        [ "$fail" = get ] && [ "$4" = review_round.json ] && exit 1
        [ -f "$d/$3/$4" ] || exit 1
        cat "$d/$3/$4"
        exit 0
        ;;
    "context add")
        [ "$fail" = add ] && [ "$4" = review_round.json ] && exit 1
        mkdir -p "$d/$3"
        cat > "$d/$3/$4"
        exit 0
        ;;
    "context remove") rm -f "$d/$3/$4"; exit 0 ;;
esac
exit 1
STUB
chmod +x "$ROUND_BIN/koto"
RS_STORE="$WORK/round-store"
RS_TMP="$WORK/round-tmp"
# The round as review-round.sh stores it: one compact JSON object and a newline.
printf '%s\n' '{"reviewed_head":"0123456789abcdef0123456789abcdef01234567","seats":[{"seat":"architect","model":"sonnet","run":"run-a","verdict":"pass"},{"seat":"maintainer","model":"opus","run":"run-b","verdict":"pass"}]}' \
    > "$WORK/round.json"
printf '%s\n%s\n' '{"reviewed_head":"a"}' '{"reviewed_head":"b"}' > "$WORK/round-two.json"
printf '[%s]\n' '{"reviewed_head":"a"}' > "$WORK/round-array.json"
printf 'not json\n' > "$WORK/round-text.json"
mkdir -p "$FIXREPO/docs/plans"
printf -- '---\nschema: plan/v1\nexecution_mode: coordinated\n---\n\n# PLAN: rc\n' > "$FIXREPO/docs/plans/PLAN-rc.md"
# rs_open <slug> <round file, or ""> [env...]: execute-open.sh on PLAN-<slug>.md
# over a finished execute-<slug> holding that round (none for "").
rs_open() {
    local slug="$1" round="$2"
    shift 2
    rm -rf "$RS_STORE" "$RS_STORE.argv" "$RS_TMP"
    mkdir -p "$RS_STORE/execute-$slug" "$RS_TMP"
    [ -z "$round" ] || cp "$round" "$RS_STORE/execute-$slug/review_round.json"
    tokens "[\"docs/plans/PLAN-$slug.md\"]"
    OUT=$(cd "$FIXREPO" && env KOTO_STUB_STORE="$RS_STORE" PATH="$ROUND_BIN:$PATH" TMPDIR="$RS_TMP" "$@" \
        bash "$OPEN" "$TOKENS" 2>"$WORK/stderr")
    RC=$?
    ERR=$(cat "$WORK/stderr")
}
rs_writes() { grep -c '^context add [^ ]* review_round.json' "$RS_STORE.argv"; }
rs_warnings() { grep -c 'review-round.sh' <<<"$ERR"; }
rs_left() { ls -A "$RS_TMP" 2>/dev/null | tr '\n' ' '; }
# rs_same <label> <want out> <want rc>: stdout and the exit match the same open
# without a round.
rs_same() {
    if [ "$OUT" = "$2" ] && [ "$RC" -eq "$3" ]; then
        pass "$1: stdout and exit match the same open without a round"
    else
        fail "$1: exit $RC (want $3), out [$OUT], want [$2]"
    fi
}
for rs_arm in "rs single-pr execute.md" "rc coordinated execute-coordinated.md"; do
    read -r slug arm tpl <<<"$rs_arm"
    S="execute-$slug"

    rs_open "$slug" ""
    if grep -q "^init $S --template [^ ]*/koto-templates/$tpl " "$RS_STORE.argv"; then
        pass "$arm: the open enters $tpl"
    else
        fail "$arm: the open did not enter $tpl: [$(grep '^init' "$RS_STORE.argv")]"
    fi

    for outcome in replaced moved; do
        rs_open "$slug" "" KOTO_STUB_OUTCOME=$outcome
        BASE_OUT=$OUT BASE_RC=$RC
        rs_open "$slug" "$WORK/round.json" KOTO_STUB_OUTCOME=$outcome
        if [ "$RC" -eq 0 ] && cmp -s "$WORK/round.json" "$RS_STORE/$S/review_round.json" \
            && [ "$(rs_writes)" = 1 ] && [ "$(rs_warnings)" = 0 ]; then
            pass "$arm, $outcome: the new session holds the finished run's round byte for byte, reviewed_head included, written once, no warning"
        else
            fail "$arm, $outcome: the new session's review_round.json [$(cat "$RS_STORE/$S/review_round.json" 2>/dev/null)], exit $RC, writes [$(rs_writes)]; $ERR"
        fi
        rs_same "$arm, $outcome with a round" "$BASE_OUT" "$BASE_RC"
        [ -z "$(rs_left)" ] && pass "$arm, $outcome: no temporary file is left" \
            || fail "$arm, $outcome: left in TMPDIR [$(rs_left)]"
    done
    if cmp -s "$WORK/round.json" "$RS_STORE/${S}_r1/review_round.json"; then
        pass "$arm: the moved run keeps its own round"
    else
        fail "$arm: the moved run's round [$(cat "$RS_STORE/${S}_r1/review_round.json" 2>&1)]"
    fi

    for outcome in attached created; do
        rs_open "$slug" "" KOTO_STUB_OUTCOME=$outcome
        BASE_OUT=$OUT BASE_RC=$RC
        rs_open "$slug" "$WORK/round.json" KOTO_STUB_OUTCOME=$outcome
        if [ "$(rs_writes)" = 0 ] && [ "$(rs_warnings)" = 0 ]; then
            pass "$arm, opened=${outcome/created/new}: no round is written and no warning"
        else
            fail "$arm, $outcome: writes [$(rs_writes)]; $ERR"
        fi
        rs_same "$arm, $outcome with a round" "$BASE_OUT" "$BASE_RC"
        [ -z "$(rs_left)" ] && pass "$arm, $outcome: no temporary file is left" \
            || fail "$arm, $outcome: left in TMPDIR [$(rs_left)]"
    done
    if cmp -s "$WORK/round.json" "$RS_STORE/$S/review_round.json"; then
        fail "$arm, opened=new: the new session holds a round"
    else
        pass "$arm, opened=new: the new session holds no round"
    fi

    # A read or a write that fails, and a value that isn't one JSON object:
    # one warning naming the session and review-round.sh, nothing written,
    # and the open goes on unchanged.
    rs_open "$slug" ""
    BASE_OUT=$OUT BASE_RC=$RC
    for c in "exists|$WORK/round.json|could not be read" "get|$WORK/round.json|could not be read" \
             "add|$WORK/round.json|could not be written" "|$WORK/round-two.json|is not one JSON object" \
             "|$WORK/round-array.json|is not one JSON object" "|$WORK/round-text.json|is not one JSON object"; do
        IFS='|' read -r failing file why <<<"$c"
        if [ -n "$failing" ]; then label="$arm, a failing $failing"; else label="$arm, $(basename "$file")"; fi
        rs_open "$slug" "$file" KOTO_STUB_FAIL="$failing"
        if [ "$(rs_warnings)" = 1 ] && [ "$(printf '%s\n' "$ERR" | grep -c .)" = 1 ] \
            && grep -q "$S $why, so the new run has none; record it again with review-round.sh" <<<"$ERR" \
            && [ ! -e "$RS_STORE/$S/review_round.json" ]; then
            pass "$label: one warning naming $S and review-round.sh ($why), no round in the new session"
        else
            fail "$label: round [$(cat "$RS_STORE/$S/review_round.json" 2>&1)], stderr [$ERR]"
        fi
        rs_same "$label" "$BASE_OUT" "$BASE_RC"
        [ -z "$(rs_left)" ] && pass "$label: no temporary file is left" || fail "$label: left in TMPDIR [$(rs_left)]"
    done
done
rm -f "$FIXREPO/docs/plans/PLAN-rc.md"

# --- engine-free: the build-output pin across a replacement --------------------
# run/cleanup/<id> is the base a run's end cleans a worktree's declared build
# output against, pinned once. A replacement session must hold the first
# session's value, written by the carry and by nothing else. A stub koto keeps
# context as files under KOTO_STUB_STORE (`context list` answers the run/
# keys a session holds) and logs every call beside it. KOTO_STUB_OUTCOME is
# koto init's outcome (replaced empties the session, attached leaves it),
# KOTO_STUB_STATE the finished session's state, and KOTO_STUB_FAIL=add makes
# the add of a run/cleanup/ key fail.
PIN_BIN="$WORK/pin-bin"
mkdir -p "$PIN_BIN"
cat > "$PIN_BIN/koto" <<'STUB'
#!/usr/bin/env bash
d="${KOTO_STUB_STORE:?}"
printf '%s\n' "$*" >> "$d.argv"
outcome="${KOTO_STUB_OUTCOME:-replaced}"
case "${1-} ${2-}" in
    "status "*)
        terminal=true
        [ "$outcome" = attached ] && terminal=false
        printf '{"name":"%s","current_state":"%s","is_terminal":%s}\n' "$2" "${KOTO_STUB_STATE:-ready_awaiting_merge}" "$terminal"
        exit 0
        ;;
    "init "*)
        case "$outcome" in
            replaced) rm -rf "${d:?}/$2"; mkdir -p "$d/$2"
                printf '{"outcome":"replaced","replaced_state":"%s","replaced_result":null}\n' "${KOTO_STUB_STATE:-ready_awaiting_merge}" ;;
            attached) printf '{"outcome":"attached","rebound":{}}\n' ;;
        esac
        exit 0
        ;;
    "context list")
        if [ -d "$d/$3/run" ]; then
            (cd "$d/$3" && find run -type f | LC_ALL=C sort) | jq -R . | jq -cs .
        else
            printf '[]\n'
        fi
        exit 0
        ;;
    "context exists") [ -f "$d/$3/$4" ]; exit ;;
    "context get") [ -f "$d/$3/$4" ] || exit 1; cat "$d/$3/$4"; exit 0 ;;
    "context add")
        case "$4" in run/cleanup/*) [ "${KOTO_STUB_FAIL-}" = add ] && exit 1 ;; esac
        mkdir -p "$(dirname "$d/$3/$4")"
        cat > "$d/$3/$4"
        exit 0
        ;;
    "context remove") rm -f "$d/$3/$4"; exit 0 ;;
esac
exit 1
STUB
chmod +x "$PIN_BIN/koto"
PIN_STORE="$WORK/pin-store"
PIN_CR="$SHIRABE_STATE_DIR/execute-carry"
PIN_V='{"path":"/work/tree","pin":"1111111111111111111111111111111111111111"}'
PIN_OTHER='{"path":"/work/tree","pin":"2222222222222222222222222222222222222222"}'
printf -- '---\nschema: plan/v1\nexecution_mode: single-pr\n---\n\n# PLAN: pins\n' > "$FIXREPO/docs/plans/PLAN-pins.md"
printf -- '---\nschema: plan/v1\nexecution_mode: coordinated\n---\n\n# PLAN: pinc\n' > "$FIXREPO/docs/plans/PLAN-pinc.md"
# pin_open <slug> <pin value, or ""> [env...]: execute-open.sh on PLAN-<slug>.md
# over an execute-<slug> holding run/cleanup/single at that value (none for "").
# The carry directory is left as the caller set it up.
pin_open() {
    local slug="$1" v="$2"
    shift 2
    rm -rf "$PIN_STORE" "$PIN_STORE.argv"
    mkdir -p "$PIN_STORE/execute-$slug"
    if [ -n "$v" ]; then
        mkdir -p "$PIN_STORE/execute-$slug/run/cleanup"
        printf '%s' "$v" > "$PIN_STORE/execute-$slug/run/cleanup/single"
    fi
    tokens "[\"docs/plans/PLAN-$slug.md\"]"
    OUT=$(cd "$FIXREPO" && env KOTO_STUB_STORE="$PIN_STORE" PATH="$PIN_BIN:$PATH" "$@" \
        bash "$OPEN" "$TOKENS" 2>"$WORK/stderr")
    RC=$?
    ERR=$(cat "$WORK/stderr")
}
pin_held() { jq -cS . "$PIN_STORE/execute-$1/run/cleanup/single" 2>/dev/null; }
pin_adds() { grep -c "^context add execute-$1 run/cleanup/" "$PIN_STORE.argv"; }

for state in paused_for_review ready_awaiting_merge; do
    rm -rf "$PIN_CR/execute-pins"
    pin_open pins "" KOTO_STUB_STATE=$state
    BASE_OUT=$OUT BASE_RC=$RC
    pin_open pins "$PIN_V" KOTO_STUB_STATE=$state
    if [ "$RC" -eq 0 ] && [ "$(pin_held pins)" = "$(jq -cS . <<<"$PIN_V")" ] && [ "$(pin_adds pins)" = 1 ] \
        && [ ! -e "$PIN_CR/execute-pins" ] && [ -z "$ERR" ]; then
        pass "single-pr, replacing a run at $state: the new session holds the first run/cleanup/single, written once by the carry, snapshot removed"
    else
        fail "single-pr $state: held [$(pin_held pins)], adds [$(pin_adds pins)], snapshot [$(ls "$PIN_CR" 2>&1)], exit $RC; $ERR"
    fi
    if [ "$OUT" = "$BASE_OUT" ] && [ "$RC" -eq "$BASE_RC" ]; then
        pass "single-pr $state: stdout and exit match the same open with no pin"
    else
        fail "single-pr $state: out [$OUT] (want [$BASE_OUT]), exit $RC"
    fi
done

# A re-open over a session that already holds the key: nothing carried, and
# the snapshot an earlier open left is removed.
mkdir -p "$PIN_CR/execute-pins"
jq -cn --argjson v "$PIN_OTHER" '{"run/cleanup/single": $v}' > "$PIN_CR/execute-pins/record.json"
pin_open pins "$PIN_V" KOTO_STUB_OUTCOME=attached
if [ "$RC" -eq 0 ] && [ "$(pin_held pins)" = "$(jq -cS . <<<"$PIN_V")" ] && [ "$(pin_adds pins)" = 0 ] \
    && [ ! -e "$PIN_CR/execute-pins" ]; then
    pass "single-pr, a session already holding run/cleanup/single: nothing carried, its value kept, the snapshot removed"
else
    fail "single-pr held: held [$(pin_held pins)], adds [$(pin_adds pins)], snapshot [$(ls "$PIN_CR" 2>&1)]; $ERR"
fi

# A carry that fails: the open goes on unchanged, one stderr line, and the
# snapshot stays for the next open.
rm -rf "$PIN_CR/execute-pins"
pin_open pins "" KOTO_STUB_STATE=ready_awaiting_merge
BASE_OUT=$OUT BASE_RC=$RC
pin_open pins "$PIN_V" KOTO_STUB_STATE=ready_awaiting_merge KOTO_STUB_FAIL=add
if [ "$OUT" = "$BASE_OUT" ] && [ "$RC" -eq "$BASE_RC" ] && [ -f "$PIN_CR/execute-pins/record.json" ] \
    && [ "$(printf '%s\n' "$ERR" | grep -c 'run/cleanup/single')" = 1 ]; then
    pass "single-pr, a carry that fails: same stdout and exit, one stderr line, the snapshot kept"
else
    fail "single-pr failed carry: out [$OUT], exit $RC, snapshot [$(ls "$PIN_CR/execute-pins" 2>&1)]; $ERR"
fi
rm -rf "$PIN_CR/execute-pins"

# A coordinated replacement carries every run/cleanup/* key with the rest of
# the record.
rm -rf "$PIN_CR/execute-pinc"
rm -rf "$PIN_STORE" "$PIN_STORE.argv"
mkdir -p "$PIN_STORE/execute-pinc/run/cleanup" "$PIN_STORE/execute-pinc/run/node"
printf '%s' '{"coordination_pr":10,"mode":"coordinated","nodes":[{"kind":"pr","name":"a","repo":"acme/r","waits_on":[]},{"kind":"pr","name":"b","repo":"acme/r","waits_on":[]}],"repos":["acme/r"],"store":"github"}' \
    > "$PIN_STORE/execute-pinc/run/setup"
printf '%s' '{"head":"1111111111111111111111111111111111111111","pr":11,"repo":"acme/r"}' > "$PIN_STORE/execute-pinc/run/node/a"
printf '%s' '{"path":"/work/a","pin":"1111111111111111111111111111111111111111"}' > "$PIN_STORE/execute-pinc/run/cleanup/a"
printf '%s' '{"path":"/work/b","pin":"2222222222222222222222222222222222222222"}' > "$PIN_STORE/execute-pinc/run/cleanup/b"
cp -R "$PIN_STORE/execute-pinc" "$WORK/pinc-before"
tokens '["docs/plans/PLAN-pinc.md"]'
OUT=$(cd "$FIXREPO" && env KOTO_STUB_STORE="$PIN_STORE" PATH="$PIN_BIN:$PATH" bash "$OPEN" "$TOKENS" 2>"$WORK/stderr")
RC=$?
same=1
for key in run/cleanup/a run/cleanup/b; do
    [ "$(jq -cS . "$PIN_STORE/execute-pinc/$key" 2>/dev/null)" = "$(jq -cS . "$WORK/pinc-before/$key")" ] || same=0
done
if [ "$RC" -eq 0 ] && grep -qx 'carried=4' <<<"$OUT" && [ "$same" -eq 1 ] && [ ! -e "$PIN_CR/execute-pinc" ]; then
    pass "a coordinated replacement holds the same run/cleanup/* keys with the same values"
else
    fail "coordinated pin carry: exit $RC, out [$OUT], same [$same]; $(cat "$WORK/stderr")"
fi
rm -rf "$WORK/pinc-before" "$PIN_CR/execute-pinc"
rm -f "$FIXREPO/docs/plans/PLAN-pins.md" "$FIXREPO/docs/plans/PLAN-pinc.md"

# --- engine-backed ------------------------------------------------------------

if ! command -v koto >/dev/null 2>&1; then
    echo
    echo "SKIP: koto not on PATH -- the engine-backed cases did not run"
    echo "Results: $PASS_COUNT passed, $FAIL_COUNT failed"
    [ "$FAIL_COUNT" -eq 0 ]
    exit $?
fi

k() { (cd "$FIXREPO" && koto "$@"); }
# k_agent: k as the agent, under a stand-in session id. From koto 0.37.0 a
# `koto next --to` past an unmet gate needs a decider, and the guard clears the
# caller's id (shirabe#1733).
k_agent() { (cd "$FIXREPO" && env CLAUDE_CODE_SESSION_ID=execute-test-agent koto "$@"); }

# record_write_set <session> — write the `repos` record write_set_record's
# script would have made, so repos_recorded is satisfied by its real input. The
# fixture has no origin remote for the script to read, so the value is a fixed
# owner/repo inside the gate's pattern.
record_write_set() { printf 'o/r' | k context add "$1" repos >/dev/null 2>&1; }

# The walks to paused_for_review hop out of pr_finalization, whose owned-PR
# lookup (final_owned_pr) is overridable: false, so koto runs it on the hop
# and refuses the hop unless it answers 0. /koto-probe has no scripts to run,
# so those two sessions are opened under a stand-in plugin root whose lookup
# answers one owned PR; nothing else on the walk runs a script.
WALK_ROOT="$WORK/walk-plugin"
mkdir -p "$WALK_ROOT/skills/work-on/scripts" "$WALK_ROOT/skills/execute/scripts"
printf '#!/usr/bin/env bash\necho https://github.com/o/r/pull/1\n' > "$WALK_ROOT/skills/work-on/scripts/check-pr-output.sh"
printf '#!/usr/bin/env bash\necho 00112233445566778899aabbccddeeff\n' > "$WALK_ROOT/skills/execute/scripts/run-id.sh"
# spawn_and_await's parked_state and parked_stop gates are overridable: false,
# so koto refuses the walk's directed hop out of it unless parked_state reads
# 0 (no step parked) as an edge needs; parked_stop's park.sh cited exits 1
# (no decision cites an answer).
printf '#!/usr/bin/env bash\nexit 0\n' > "$WALK_ROOT/skills/execute/scripts/parked-state.sh"
printf '#!/usr/bin/env bash\nexit 1\n' > "$WALK_ROOT/skills/execute/scripts/park.sh"
chmod +x "$WALK_ROOT/skills/work-on/scripts/check-pr-output.sh" "$WALK_ROOT/skills/execute/scripts/run-id.sh" \
    "$WALK_ROOT/skills/execute/scripts/parked-state.sh" "$WALK_ROOT/skills/execute/scripts/park.sh"

# session_var <session> <VAR> — the variable's effective value from the log.
session_var() {
    local dir
    dir=$(k session dir "$1" 2>/dev/null) || { echo "<no session>"; return; }
    cat "$dir"/*.state.jsonl 2>/dev/null | jq -rs --arg v "$2" '
        reduce (.[] | select(.type == "workflow_initialized" or .type == "variables_rebound")) as $e
            ({}; . + ($e.payload.variables // {})) | .[$v] // "<unset>"'
}
# log_len_without_reads <session> -- how many entries the session's log holds,
# reads left out. From koto's context-read logging (tsukumogami/koto#290),
# execute-open.sh's own `koto context exists` presence check appends a
# context_read to the session it probes; that records the read, not a change,
# so a session a refusal left untouched still compares equal. It fails, and
# prints nothing, when the session's log can't be found or read, so a caller
# can't compare two failed reads as equal.
log_len_without_reads() {
    local dir n
    dir=$(k session dir "$1" 2>/dev/null) && [ -n "$dir" ] || return 1
    set -- "$dir"/*.state.jsonl
    [ -f "$1" ] || return 1
    n=$(cat "$@" | jq -c 'select(.type != "context_read")' | wc -l) || return 1
    printf '%s\n' "$n" | tr -d ' '
}
exists() { k status "$1" >/dev/null 2>&1; }
line() { grep -qx "$1" <<<"$OUT"; }

# A fresh run, no flags.
run_open '["docs/plans/PLAN-fresh.md"]'
if [ "$RC" -eq 0 ] && line 'opened=new' && line 'session=execute-fresh' \
    && [ "$(session_var execute-fresh MERGE)" = false ] \
    && [ "$(session_var execute-fresh PAUSE_BEFORE_FINALIZE)" = true ]; then
    pass "a fresh run: opened=new, MERGE=false, PAUSE_BEFORE_FINALIZE=true"
else
    fail "fresh: exit $RC, out [$OUT], MERGE [$(session_var execute-fresh MERGE)]; $ERR"
fi
if [ "$(session_var execute-fresh PLUGIN_ROOT)" = /koto-probe ] && [ "$(session_var execute-fresh PLAN_SLUG)" = fresh ]; then
    pass "PLUGIN_ROOT comes from CLAUDE_PLUGIN_ROOT and PLAN_SLUG from the PLAN's basename"
else
    fail "vars: PLUGIN_ROOT [$(session_var execute-fresh PLUGIN_ROOT)], PLAN_SLUG [$(session_var execute-fresh PLAN_SLUG)]"
fi

run_open '["docs/plans/PLAN-merging.md","--merge","--auto"]'
if [ "$RC" -eq 0 ] && [ "$(session_var execute-merging MERGE)" = true ] \
    && [ "$(session_var execute-merging PAUSE_BEFORE_FINALIZE)" = false ]; then
    pass "--merge --auto: MERGE=true, PAUSE_BEFORE_FINALIZE=false"
else
    fail "--merge --auto: exit $RC, out [$OUT]; $ERR"
fi

# The repository's own header, when no mode flag is given.
printf '# x\n\n## Execution Mode: auto\n' > "$FIXREPO/CLAUDE.md"
run_open '["docs/plans/PLAN-headered.md"]'
rm -f "$FIXREPO/CLAUDE.md"
if [ "$RC" -eq 0 ] && [ "$(session_var execute-headered PAUSE_BEFORE_FINALIZE)" = false ]; then
    pass "## Execution Mode: auto with no mode flag: PAUSE_BEFORE_FINALIZE=false"
else
    fail "header mode: [$(session_var execute-headered PAUSE_BEFORE_FINALIZE)]"
fi

# koto's refusals: exit 2, no session, and the refused exit lines.
refusal() { # refusal <label> <tokens> <code> <session that must not exist>
    run_open "$2"
    if [ "$RC" -eq 2 ] && line "refused=$3" && line 'outcome=error' && line 'step=execute:refused' \
        && ! exists "$4"; then
        pass "$1: koto's $3, exit 2, no session, outcome=error step=execute:refused"
    else
        fail "$1: exit $RC, out [$OUT], session exists: $(exists "$4" && echo yes || echo no); $ERR"
    fi
}
refusal "a repeated --merge" '["docs/plans/PLAN-dup.md","--merge","--merge"]' duplicate_var execute-dup
refusal "--merge=yes" '["docs/plans/PLAN-yes.md","--merge=yes"]' invalid_var execute-yes
refusal "both mode flags" '["docs/plans/PLAN-modes.md","--auto","--interactive"]' duplicate_var execute-modes
refusal "a slug outside ^[a-z0-9-]+\$" '["docs/plans/PLAN-Bad_Slug.md"]' invalid_var execute-unnamed
run_open '["docs/plans/PLAN-yes.md","--merge=yes"]'
if grep -q 'MERGE' <<<"$ERR"; then
    pass "the invalid_var wording names the variable"
else
    fail "invalid_var wording: [$ERR]"
fi

# A live session resumed with, then without, --merge.
run_open '["docs/plans/PLAN-fresh.md","--merge"]'
if [ "$RC" -eq 0 ] && line 'opened=attached' && [ "$(session_var execute-fresh MERGE)" = true ]; then
    pass "resumed with --merge: attached, and MERGE is rebound to true"
else
    fail "resume with --merge: out [$OUT], MERGE [$(session_var execute-fresh MERGE)]; $ERR"
fi
run_open '["docs/plans/PLAN-fresh.md"]'
if [ "$RC" -eq 0 ] && line 'opened=attached' && [ "$(session_var execute-fresh MERGE)" = false ]; then
    pass "resumed without --merge: MERGE is rebound back to false, never inherited"
else
    fail "resume without --merge: MERGE [$(session_var execute-fresh MERGE)]"
fi

# The review-level bound: set on the session when given, and, being rebind
# like MERGE, rebound to empty by a resume that doesn't pass it.
run_open '["docs/plans/PLAN-bounded.md","--review-floor=standard","--review-ceiling=full"]'
if [ "$RC" -eq 0 ] && [ "$(session_var execute-bounded REVIEW_FLOOR)" = standard ] \
    && [ "$(session_var execute-bounded REVIEW_CEILING)" = full ]; then
    pass "--review-floor=standard --review-ceiling=full: both set on the session"
else
    fail "bounded: exit $RC, floor [$(session_var execute-bounded REVIEW_FLOOR)], ceiling [$(session_var execute-bounded REVIEW_CEILING)]; $ERR"
fi
run_open '["docs/plans/PLAN-bounded.md"]'
if [ "$RC" -eq 0 ] && line 'opened=attached' && [ "$(session_var execute-bounded REVIEW_FLOOR)" = "" ] \
    && [ "$(session_var execute-bounded REVIEW_CEILING)" = "" ]; then
    pass "resumed without the bound flags: both rebound to empty, never inherited"
else
    fail "bounded resume: out [$OUT], floor [$(session_var execute-bounded REVIEW_FLOOR)], ceiling [$(session_var execute-bounded REVIEW_CEILING)]"
fi
if [ "$(session_var execute-fresh REVIEW_FLOOR)" = "<unset>" ] || [ "$(session_var execute-fresh REVIEW_FLOOR)" = "" ]; then
    pass "a run without the flags carries no review floor"
else
    fail "unbounded run: REVIEW_FLOOR [$(session_var execute-fresh REVIEW_FLOOR)]"
fi
refusal "--review-floor=medium" '["docs/plans/PLAN-medium.md","--review-floor=medium"]' invalid_var execute-medium
refusal "a repeated --review-ceiling" '["docs/plans/PLAN-twice.md","--review-ceiling=light","--review-ceiling=full"]' duplicate_var execute-twice

# The step limit: set on the session when given, rebound to empty (the
# default, 2) by a resume without it, and refused by koto outside 1 to 6.
run_open '["docs/plans/PLAN-limited.md","--max-concurrent-steps=1"]'
if [ "$RC" -eq 0 ] && [ "$(session_var execute-limited MAX_CONCURRENT_STEPS)" = 1 ]; then
    pass "--max-concurrent-steps=1: set on the session"
else
    fail "limited: exit $RC, MAX_CONCURRENT_STEPS [$(session_var execute-limited MAX_CONCURRENT_STEPS)]; $ERR"
fi
run_open '["docs/plans/PLAN-limited.md"]'
if [ "$RC" -eq 0 ] && line 'opened=attached' && [ "$(session_var execute-limited MAX_CONCURRENT_STEPS)" = "" ]; then
    pass "resumed without --max-concurrent-steps: rebound to empty, the default"
else
    fail "limited resume: out [$OUT], MAX_CONCURRENT_STEPS [$(session_var execute-limited MAX_CONCURRENT_STEPS)]"
fi
refusal "--max-concurrent-steps=7" '["docs/plans/PLAN-seven.md","--max-concurrent-steps=7"]' invalid_var execute-seven
refusal "--max-concurrent-steps=0" '["docs/plans/PLAN-zero.md","--max-concurrent-steps=0"]' invalid_var execute-zero
refusal "a bare --max-concurrent-steps" '["docs/plans/PLAN-bare.md","--max-concurrent-steps"]' invalid_var execute-bare

# A live session from another template: refused at attach, untouched.
cat > "$WORK/other.md" <<'OTHER'
---
name: other
version: "1.0"
description: a live session under the execute-<slug> name from another template
initial_state: wait
variables:
  PLAN_DOC:
    required: true
  PLAN_SLUG:
    required: true
  PLUGIN_ROOT:
    required: true
  PAUSE_BEFORE_FINALIZE:
    default: "false"
    rebind: true
  MERGE:
    default: "false"
    rebind: true
states:
  wait:
    accepts:
      go:
        type: enum
        values: [x]
    transitions:
      - target: fin
        when:
          go: x
  fin:
    terminal: true
---
## wait
Waiting.
## fin
Done.
OTHER
k init execute-other --template "$WORK/other.md" --var PLAN_DOC=docs/plans/PLAN-other.md \
    --var PLAN_SLUG=other --var PLUGIN_ROOT=/koto-probe --var MERGE=false >/dev/null 2>&1
LOG_BEFORE=$(log_len_without_reads execute-other) || LOG_BEFORE="unreadable (before)"
refusal "a live session from another template" '["docs/plans/PLAN-other.md","--merge"]' template_mismatch execute-nonexistent
LOG_AFTER=$(log_len_without_reads execute-other) || LOG_AFTER="unreadable (after)"
if [ "$(session_var execute-other MERGE)" = false ] && [ "$LOG_BEFORE" = "$LOG_AFTER" ] \
    && [ "$(k status execute-other | jq -r .current_state)" = wait ]; then
    pass "the other template's session is untouched: same state, same log, MERGE still false"
else
    fail "other session changed: MERGE [$(session_var execute-other MERGE)], log $LOG_BEFORE -> $LOG_AFTER"
fi

# Under --koto-leg: the refusal is recorded on the leg by koto.
REQ=$(k request create --with-data '{"legs":[{"name":"execute","role":"execute","template":"execute.md","inputs":{}}]}' \
    --requested-by execute-open-test --coordinator-of-record execute-open-test 2>/dev/null \
    | jq -r 'if type == "object" then (.id // .request_id // .request // "") else . end' 2>/dev/null)
if [ -z "$REQ" ] || [ "$REQ" = null ]; then
    fail "koto request create printed no request id"
else
    run_open '["docs/plans/PLAN-other.md","--merge","--koto-leg='"$REQ"':execute"]'
    SOURCE=$(k request get "$REQ" 2>/dev/null | jq -r '[.. | objects | select(has("result_source")) | .result_source][0] // ""')
    if [ "$RC" -eq 2 ] && line 'refused=template_mismatch' && [ "$SOURCE" = refused ] \
        && [ "$(session_var execute-other MERGE)" = false ]; then
        pass "under --koto-leg the refusal is recorded on the leg (source refused), MERGE unchanged"
    else
        fail "--koto-leg refusal: exit $RC, out [$OUT], leg source [$SOURCE]; $(k request get "$REQ" 2>&1 | head -c 600)"
    fi
fi

REQ2=$(k request create --with-data '{"legs":[{"name":"execute","role":"execute","template":"execute.md","inputs":{}}]}' \
    --requested-by execute-open-test --coordinator-of-record execute-open-test 2>/dev/null \
    | jq -r 'if type == "object" then (.id // .request_id // .request // "") else . end' 2>/dev/null)
run_open '["docs/plans/PLAN-legged.md","--koto-leg='"$REQ2"':execute"]'
if [ "$RC" -eq 0 ] && line 'opened=new' && grep -q '^leg=' <<<"$OUT"; then
    pass "an accepted run under --koto-leg is bound to the leg"
else
    fail "--koto-leg accepted: exit $RC, out [$OUT]; $ERR"
fi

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
held_open() { # held_open <value|-unset-> <json array>
    if [ "$1" = -unset- ]; then run_open "$2" -u "$HV" PATH="$LOGBIN:$PATH"
    else run_open "$2" "$HV=$1" PATH="$LOGBIN:$PATH"; fi
}
held_open on '["docs/plans/PLAN-hon.md"]'
if [ "$RC" -eq 0 ] && [ "$(off_lines)" = 0 ] && [[ $(fleet_of execute-hon) =~ ^[0-9a-f]{32}$ ]]; then
    pass "setting on, no --fleet: opened, no off line, a minted fleet_id"
else
    fail "setting on: exit $RC, fleet [$(fleet_of execute-hon)]; $ERR"
fi
held_open off '["docs/plans/PLAN-hoff.md"]'
if [ "$RC" -eq 0 ] && [ "$(off_lines)" = 0 ]; then pass "setting off: opened, no off line"; else fail "setting off: exit $RC; $ERR"; fi
held_open -unset- '["docs/plans/PLAN-hun.md"]'
if [ "$RC" -eq 0 ] && [ "$(off_lines)" = 1 ]; then pass "setting unset: opened, exactly one off line"; else fail "setting unset: exit $RC; $ERR"; fi
held_open sure '["docs/plans/PLAN-hbad.md"]'
if [ "$RC" -eq 2 ] && [ "$OUT" = "$BAD_NEXT" ] && ! k status execute-hbad >/dev/null 2>&1 && [ ! -e "$TOKENS" ]; then
    pass "setting sure: exit 2, the reader's next= line, no session, tokens file removed"
else
    fail "setting sure: exit $RC, out [$OUT]; $ERR"
fi
HFID=0123456789abcdef0123456789abcdef
held_open on '["docs/plans/PLAN-hfl.md","--fleet='"$HFID"'"]'
if [ "$RC" -eq 0 ] && [ "$(fleet_of execute-hfl)" = "$HFID" ]; then
    pass "--fleet given: the session's fleet_id is that id"
else
    fail "--fleet given: exit $RC, fleet [$(fleet_of execute-hfl)]; $ERR"
fi
for badf in '--fleet=nothex' '--fleet='; do
    held_open on '["docs/plans/PLAN-hfb.md","'"$badf"'"]'
    if [ "$RC" -eq 2 ] && grep -q '^next=' <<<"$OUT" && ! k status execute-hfb >/dev/null 2>&1; then
        pass "$badf: exit 2 with a next= line, no session"
    else
        fail "$badf: exit $RC, out [$OUT]; $ERR"
    fi
done
LEAK=""
for id in "$(fleet_of execute-hon)" "$HFID" "$(fleet_of execute-hun)" "$(fleet_of execute-hoff)"; do
    [ -n "$id" ] && grep -qF -- "$id" "$WORK/ghgit.log" && LEAK="$LEAK $id"
done
if [ -z "$LEAK" ]; then pass "no gh or git call carried a fleet id"; else fail "a fleet id reached gh or git:$LEAK"; fi

# A retained paused_for_review session: replaced, and resumed as the finalize
# invocation. What the worktree held as the first run opened (run-close.sh
# baseline) is recorded then, and kept through an attach and the replacement.
printf 'x\n' > "$FIXREPO/there-before.txt"
run_open '["docs/plans/PLAN-paused.md"]' CLAUDE_PLUGIN_ROOT="$WALK_ROOT"
FIRST_BASELINE=$(k context get execute-paused closing_baseline 2>/dev/null)
if grep -qxF "head: $(git -C "$FIXREPO" rev-parse HEAD)" <<<"$FIRST_BASELINE" \
    && grep -qxF "stray: there-before.txt" <<<"$FIRST_BASELINE"; then
    pass "a new run records the head and the stray file that were there before it"
else
    fail "a new run's closing_baseline: [$FIRST_BASELINE]; $ERR"
fi
printf 'x\n' > "$FIXREPO/left-by-run.txt"
run_open '["docs/plans/PLAN-paused.md"]' CLAUDE_PLUGIN_ROOT="$WALK_ROOT"
if line 'opened=attached' && [ "$(k context get execute-paused closing_baseline 2>/dev/null)" = "$FIRST_BASELINE" ]; then
    pass "an attach keeps the record the run opened with"
else
    fail "attach: out [$OUT], closing_baseline [$(k context get execute-paused closing_baseline 2>/dev/null)]; $ERR"
fi
FIRST_RUN_ID=$(k context get execute-paused run_id 2>/dev/null)
FIRST_FLEET=$(k context get execute-paused fleet_id 2>/dev/null)
if [[ $FIRST_RUN_ID =~ ^[0-9a-f]{32}$ ]]; then
    pass "an opened session carries a run identity (run_id)"
else
    fail "no run_id after open: [$FIRST_RUN_ID]"
fi
# The first hop leaves write_set_record across repos_recorded, which is
# overridable: false. From koto 0.14 (koto#257) a directed hop across such a
# gate is refused unless the gate's current result satisfies the edge, so the
# walk records the write set first, as write_set_record's own script would.
record_write_set execute-paused
for t in orchestrator_setup settled_branch_record drift_facts worktree_sync worktree_discipline_check \
         claim_check spawn_and_await pr_finalization paused_for_review; do
    k_agent next execute-paused --to "$t" --rationale probe --no-cleanup >/dev/null 2>&1
done
if [ "$(k status execute-paused | jq -r .current_state)" = paused_for_review ]; then
    k context add execute-paused review_round.json < "$WORK/round.json" >/dev/null 2>&1
    run_open '["docs/plans/PLAN-paused.md"]'
    k context get execute-paused review_round.json > "$WORK/round.after" 2>/dev/null
    if cmp -s "$WORK/round.json" "$WORK/round.after" && ! grep -q 'review-round.sh' <<<"$ERR"; then
        pass "a real replace of a paused single-pr run carries its review round byte for byte, reviewed_head included"
    else
        fail "a real single-pr replace: the new session's review_round.json [$(cat "$WORK/round.after")]; $ERR"
    fi
    if [ "$RC" -eq 0 ] && line 'opened=replaced' && line 'replaced_state=paused_for_review' \
        && [ "$(session_var execute-paused PAUSE_BEFORE_FINALIZE)" = false ]; then
        pass "a retained pause is replaced, and the resume passes PAUSE_BEFORE_FINALIZE=false"
    else
        fail "paused resume: out [$OUT], PAUSE [$(session_var execute-paused PAUSE_BEFORE_FINALIZE)]; $ERR"
    fi
    if [ "$(k context get execute-paused run_id 2>/dev/null)" = "$FIRST_RUN_ID" ]; then
        pass "the replacement carries the finished run's identity, so it still owns that run's PR"
    else
        fail "run_id after replacement: [$(k context get execute-paused run_id 2>/dev/null)], was [$FIRST_RUN_ID]"
    fi
    if [[ $FIRST_FLEET =~ ^[0-9a-f]{32}$ ]] && [ "$(k context get execute-paused fleet_id 2>/dev/null)" = "$FIRST_FLEET" ]; then
        pass "the replacement keeps the finished run's fleet_id (old and new keys compared)"
    else
        fail "fleet_id after replacement: [$(k context get execute-paused fleet_id 2>/dev/null)], was [$FIRST_FLEET]"
    fi
    if [ -n "$FIRST_BASELINE" ] && [ "$(k context get execute-paused closing_baseline 2>/dev/null)" = "$FIRST_BASELINE" ]; then
        pass "the replacement keeps the finished run's closing_baseline, without the file that run left"
    else
        fail "closing_baseline after replacement: [$(k context get execute-paused closing_baseline 2>/dev/null)], was [$FIRST_BASELINE]"
    fi
else
    fail "could not walk execute-paused to paused_for_review"
fi
rm -f "$FIXREPO/there-before.txt" "$FIXREPO/left-by-run.txt"

# A retained pause its hierarchy holds. From koto 0.23.0 a finished session a
# live session names is kept, and --replace-terminal moves it aside instead of
# removing it, or refuses when work under it is still running. The floor job's
# older koto has neither, so these cases run only where koto does.
if KOTO_FLOOR=0.23.0 bash "$REPO_ROOT/scripts/assert-koto-floor.sh" >/dev/null 2>&1; then
    cat > "$WORK/peer.md" <<'PEER'
---
name: peer
version: "1.0"
description: A session that stays live.
initial_state: wait
states:
  wait:
    accepts:
      go:
        type: enum
        values: [now]
        required: true
    transitions:
      - target: over
        when:
          go: now
  over:
    terminal: true
---

## wait

Wait.

## over

Over.
PEER
    k init hold-peer --template "$WORK/peer.md" >/dev/null 2>&1
    pause_held() { # pause_held <slug> -- execute-<slug> held by hold-peer, walked to paused_for_review
        run_open "[\"docs/plans/PLAN-$1.md\"]" CLAUDE_PLUGIN_ROOT="$WALK_ROOT"
        k session link "execute-$1" --dispatched-by hold-peer >/dev/null 2>&1
        record_write_set "execute-$1"
        for t in orchestrator_setup settled_branch_record drift_facts worktree_sync worktree_discipline_check \
                 claim_check spawn_and_await pr_finalization paused_for_review; do
            k_agent next "execute-$1" --to "$t" --rationale probe --no-cleanup >/dev/null 2>&1
        done
        [ "$(k status "execute-$1" | jq -r .current_state)" = paused_for_review ]
    }

    if pause_held held; then
        HELD_RUN_ID=$(k context get execute-held run_id 2>/dev/null)
        run_open '["docs/plans/PLAN-held.md"]'
        if [ "$RC" -eq 0 ] && line 'opened=replaced' && line 'moved_to=execute-held_r1' \
            && grep -q '^moved_reason=' <<<"$OUT" && line 'session=execute-held'; then
            pass "a held retained pause: opened=replaced, then moved_to and moved_reason"
        else
            fail "held pause: exit $RC, out [$OUT]; $ERR"
        fi
        if [ "$(k status execute-held_r1 2>/dev/null | jq -r .current_state)" = paused_for_review ]; then
            pass "the moved run stays readable under its new name"
        else
            fail "no paused execute-held_r1 after the move"
        fi
        if [ "$(k context get execute-held run_id 2>/dev/null)" = "$HELD_RUN_ID" ]; then
            pass "the fresh session still carries the moved run's identity"
        else
            fail "run_id after a move: [$(k context get execute-held run_id 2>/dev/null)], was [$HELD_RUN_ID]"
        fi
    else
        fail "could not walk execute-held to paused_for_review"
    fi

    if pause_held busy; then
        k init execute-busy.k --template "$WORK/peer.md" --parent execute-busy >/dev/null 2>&1
        run_open '["docs/plans/PLAN-busy.md"]'
        if [ "$RC" -eq 75 ] && line 'refused=replace_held_live' && grep -qxF 'live=["execute-busy.k"]' <<<"$OUT" \
            && line 'outcome=error' && line 'step=execute:refused'; then
            pass "a held pause with live work under it: replace_held_live, exit 75, the refused exit lines"
        else
            fail "held pause with live work: exit $RC, out [$OUT]; $ERR"
        fi
        if grep -q 'Nothing was started or replaced' <<<"$ERR"; then
            pass "replace_held_live is worded in /execute's words"
        else
            fail "replace_held_live wording: [$ERR]"
        fi
        if [ "$(k status execute-busy | jq -r .current_state)" = paused_for_review ]; then
            pass "a refused replace leaves the finished run where it was"
        else
            fail "execute-busy changed on a refused replace"
        fi
    else
        fail "could not walk execute-busy to paused_for_review"
    fi
else
    echo "SKIP: this koto predates hierarchy retention (0.23.0) -- the held-pause cases did not run"
fi

# --- the coordinated template ------------------------------------------------------
#
# A PLAN whose execution_mode is coordinated enters execute-coordinated.md
# under the same execute-<slug> name. A live execute.md session of that name is
# koto's template_mismatch; a retained terminal one is replaced.

coord_plan() { # coord_plan <slug>
    mkdir -p "$FIXREPO/docs/plans"
    printf -- '---\nschema: plan/v1\nstatus: Active\nexecution_mode: coordinated\ntracking_level: none\n---\n\n# PLAN: %s\n' \
        "$1" > "$FIXREPO/docs/plans/PLAN-$1.md"
}
built_from() { # built_from <session> -> the template file name the session was built from
    local m
    m=$(cat "$(k session dir "$1")"/*.state.jsonl 2>/dev/null \
        | grep -o 'execute-coordinated\.md\|koto-templates/execute\.md\|"execute\.md"')
    [ -n "$m" ] || return 1
    printf '%s\n' "${m%%$'\n'*}"
}

coord_plan cfresh
run_open '["docs/plans/PLAN-cfresh.md","--merge"]'
if [ "$RC" -eq 0 ] && line 'opened=new' && line 'session=execute-cfresh' \
    && [ "$(built_from execute-cfresh)" = execute-coordinated.md ] \
    && [ "$(session_var execute-cfresh MERGE)" = true ] \
    && [ "$(k status execute-cfresh | jq -r .current_state)" = coord_setup ]; then
    pass "a coordinated PLAN opens execute-coordinated.md under execute-<slug>, MERGE from --merge"
else
    fail "coordinated open: exit $RC, out [$OUT], template [$(built_from execute-cfresh)]; $ERR"
fi

if k context exists execute-cfresh run_id >/dev/null 2>&1; then
    fail "a coordinated open minted run_id before setup: [$(k context get execute-cfresh run_id 2>/dev/null)]"
else
    pass "a coordinated open mints no run_id: coord_setup mints it when it seals the run record"
fi
if [ "$(session_var execute-cfresh STORE)" = "" ] && [ "$(session_var execute-cfresh ADOPT_RUN)" = "" ]; then
    pass "a coordinated open without the flags binds the five variables empty"
else
    fail "coordinated vars: STORE [$(session_var execute-cfresh STORE)], ADOPT_RUN [$(session_var execute-cfresh ADOPT_RUN)]"
fi

# --store on one invocation, then an attach without it: rebound to empty,
# never inherited.
coord_plan cstore
run_open '["docs/plans/PLAN-cstore.md","--store","session"]'
if [ "$RC" -eq 0 ] && line 'opened=new' && [ "$(session_var execute-cstore STORE)" = session ]; then
    pass "a coordinated run opened with --store session: STORE=session"
else
    fail "cstore open: exit $RC, out [$OUT], STORE [$(session_var execute-cstore STORE)]; $ERR"
fi
run_open '["docs/plans/PLAN-cstore.md"]'
if [ "$RC" -eq 0 ] && line 'opened=attached' && [ "$(session_var execute-cstore STORE)" = "" ]; then
    pass "attached again without --store: STORE is rebound to empty, never inherited"
else
    fail "cstore attach: exit $RC, out [$OUT], STORE [$(session_var execute-cstore STORE)]; $ERR"
fi
coord_plan cadopt
refusal "a malformed --adopt-run on a coordinated PLAN" '["docs/plans/PLAN-cadopt.md","--adopt-run","XYZ"]' \
    invalid_var execute-cadopt
# --follow-up <node>=<url>: koto's own value allowlist has no `=`, so the
# opener carries it as `<node> <url>`, which that allowlist and the template's
# FOLLOW_UP pattern both accept.
coord_plan cfollow
run_open '["docs/plans/PLAN-cfollow.md","--follow-up","core=https://github.com/acme/repo/pull/7"]'
if [ "$RC" -eq 0 ] && line 'opened=new' \
    && [ "$(session_var execute-cfollow FOLLOW_UP)" = "core https://github.com/acme/repo/pull/7" ]; then
    pass "--follow-up core=<url> on a coordinated PLAN: koto init accepts it, FOLLOW_UP=\"core <url>\""
else
    fail "cfollow open: exit $RC, out [$OUT], FOLLOW_UP [$(session_var execute-cfollow FOLLOW_UP)]; $ERR"
fi
run_open '["docs/plans/PLAN-t.md","--store","session"]'
if [ "$RC" -eq 2 ] && line 'refused=unknown_var' && grep -q -- '--store applies only to a coordinated PLAN' <<<"$ERR"; then
    pass "--store on a single-pr PLAN is koto's unknown_var, worded for the flag"
else
    fail "single-pr --store: exit $RC, out [$OUT]; $ERR"
fi

# A live execute.md session, then a coordinated invocation of the same topic.
run_open '["docs/plans/PLAN-mix.md"]'
[ "$(built_from execute-mix)" != execute-coordinated.md ] && line 'opened=new' \
    || fail "could not open a single-pr execute-mix session: [$OUT]"
coord_plan mix
LOG_BEFORE=$(log_len_without_reads execute-mix) || LOG_BEFORE="unreadable (before)"
STATE_BEFORE=$(k status execute-mix | jq -r .current_state)
run_open '["docs/plans/PLAN-mix.md","--merge"]'
LOG_AFTER=$(log_len_without_reads execute-mix) || LOG_AFTER="unreadable (after)"
if [ "$RC" -eq 2 ] && line 'refused=template_mismatch' && line 'outcome=error' && line 'step=execute:refused' \
    && [ "$LOG_BEFORE" = "$LOG_AFTER" ] && [ "$(k status execute-mix | jq -r .current_state)" = "$STATE_BEFORE" ] \
    && [ "$(session_var execute-mix MERGE)" = false ]; then
    pass "a coordinated invocation on a live execute.md session: template_mismatch, outcome=error step=execute:refused, session unchanged"
else
    fail "template mismatch: exit $RC, out [$OUT], log $LOG_BEFORE -> $LOG_AFTER; $ERR"
fi
if grep -q "outcome=""refused" <<<"$OUT"; then
    fail "the refusal printed the refused token after outcome="
else
    pass "the refusal never prints the refused token after outcome="
fi
REQ3=$(k request create --with-data '{"legs":[{"name":"execute","role":"execute","template":["execute.md","execute-coordinated.md"],"inputs":{}}]}' \
    --requested-by execute-open-test --coordinator-of-record execute-open-test 2>/dev/null \
    | jq -r 'if type == "object" then (.id // .request_id // .request // "") else . end' 2>/dev/null)
run_open '["docs/plans/PLAN-mix.md","--koto-leg='"$REQ3"':execute"]'
SOURCE=$(k request get "$REQ3" 2>/dev/null | jq -r '[.. | objects | select(has("result_source")) | .result_source][0] // ""')
if [ "$RC" -eq 2 ] && line 'refused=template_mismatch' && [ "$SOURCE" = refused ]; then
    pass "under --koto-leg the template mismatch is recorded on the leg (source refused)"
else
    fail "--koto-leg template mismatch: exit $RC, out [$OUT], source [$SOURCE]"
fi

# A retained terminal execute.md session is replaced by the coordinated run.
run_open '["docs/plans/PLAN-swap.md"]' CLAUDE_PLUGIN_ROOT="$WALK_ROOT"
record_write_set execute-swap
for t in orchestrator_setup settled_branch_record drift_facts worktree_sync worktree_discipline_check \
         claim_check spawn_and_await pr_finalization paused_for_review; do
    k_agent next execute-swap --to "$t" --rationale probe --no-cleanup >/dev/null 2>&1
done
coord_plan swap
if [ "$(k status execute-swap | jq -r .current_state)" = paused_for_review ]; then
    k context add execute-swap review_round.json < "$WORK/round.json" >/dev/null 2>&1
    run_open '["docs/plans/PLAN-swap.md"]'
    if [ "$RC" -eq 0 ] && line 'opened=replaced' && [ "$(built_from execute-swap)" = execute-coordinated.md ]; then
        pass "a retained terminal execute.md session is replaced by the coordinated run"
    else
        fail "replace: exit $RC, out [$OUT], template [$(built_from execute-swap)]; $ERR"
    fi
    k context get execute-swap review_round.json > "$WORK/round.after" 2>/dev/null
    if cmp -s "$WORK/round.json" "$WORK/round.after" && ! grep -q 'review-round.sh' <<<"$ERR"; then
        pass "a real replace by the coordinated run carries the finished run's review round byte for byte"
    else
        fail "a real coordinated replace: the new session's review_round.json [$(cat "$WORK/round.after")]; $ERR"
    fi
else
    fail "could not walk execute-swap to paused_for_review"
fi

# A coordinated PLAN takes the bound too.
printf -- '---\nschema: plan/v1\nstatus: Active\nexecution_mode: coordinated\n---\n\n# PLAN: cbound\n' \
    > "$FIXREPO/docs/plans/PLAN-cbound.md"
run_open '["docs/plans/PLAN-cbound.md","--review-floor=light"]'
if [ "$RC" -eq 0 ] && [ "$(built_from execute-cbound)" = execute-coordinated.md ] \
    && [ "$(session_var execute-cbound REVIEW_FLOOR)" = light ]; then
    pass "a coordinated PLAN with --review-floor=light: execute-coordinated.md, REVIEW_FLOOR=light"
else
    fail "coordinated bound: exit $RC, template [$(built_from execute-cbound)], floor [$(session_var execute-cbound REVIEW_FLOOR)]; $ERR"
fi

# --- a run waiting on its questions ---------------------------------------------
#
# A stub koto answers `koto status` with a session at done_waiting until a
# `koto rewind` is logged, and with the session at spawn_and_await after it;
# `koto decisions history` answers each question open or closed as
# KOTO_STUB_OPEN lists it. A shirabe stand-in logs any call.

WAIT_BIN="$WORK/wait-bin"
mkdir -p "$WAIT_BIN"
cat > "$WAIT_BIN/koto" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${KOTO_STUB_LOG:?}"
case "${1-} ${2-}" in
"status "*)
    if grep -q '^rewind ' "$KOTO_STUB_LOG"; then
        printf '%s\n' '{"name":"execute-wait","current_state":"spawn_and_await","is_terminal":false}'
    else
        printf '%s\n' '{"name":"execute-wait","current_state":"done_waiting","is_terminal":true,"result":{"status":"failure","payload":{"outcome":"waiting","question":"q1-aaaa/000000000001 q2-bbbb/000000000002"}}}'
    fi
    exit 0 ;;
"decisions history")
    q="${4-}"
    case " ${KOTO_STUB_OPEN-} " in *" $q "*) echo '{"open":true}' ;; *) echo '{"open":false}' ;; esac
    exit 0 ;;
"rewind "*) exit "${KOTO_STUB_REWIND_RC:-0}" ;;
"init "*)
    # The rewound session is live, so koto attaches to it.
    printf '%s\n' '{"name":"execute-wait","outcome":"attached","rebound":{}}'
    exit 0 ;;
esac
exit 1
STUB
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "${SHIRABE_STUB_LOG:?}"\nexit 70\n' > "$WAIT_BIN/shirabe"
chmod +x "$WAIT_BIN/koto" "$WAIT_BIN/shirabe"
printf -- '---\nschema: plan/v1\nstatus: Active\nexecution_mode: single-pr\n---\n\n# PLAN: wait\n' \
    > "$FIXREPO/docs/plans/PLAN-wait.md"
wait_open() { # wait_open <open questions> [rewind exit]
    : > "$WORK/wait.log"
    : > "$WORK/shirabe.log"
    tokens '["docs/plans/PLAN-wait.md"]'
    OUT=$(cd "$FIXREPO" && KOTO_STUB_LOG="$WORK/wait.log" SHIRABE_STUB_LOG="$WORK/shirabe.log" KOTO_STUB_OPEN="$1" \
        KOTO_STUB_REWIND_RC="${2:-0}" PATH="$WAIT_BIN:$PATH" bash "$OPEN" "$TOKENS" 2>"$WORK/stderr")
    RC=$?
}

wait_open "q2-bbbb/000000000002"
if [ "$RC" -eq 3 ] && [ "$OUT" = "waiting=q2-bbbb/000000000002
session=execute-wait" ] && ! grep -q '^rewind \|^init ' "$WORK/wait.log"; then
    pass "done_waiting with a question still open: waiting= per open question, session=, exit 3, no rewind and no init"
else
    fail "done_waiting, one open: exit $RC, out [$OUT], koto [$(tr '\n' ';' < "$WORK/wait.log")]"
fi

wait_open ""
if [ "${OUT%%$'\n'*}" = "continued=waiting" ] \
    && grep -q '^rewind execute-wait --rationale ' "$WORK/wait.log" \
    && grep -qx 'opened=attached' <<< "$OUT" \
    && ! grep -q 'replaced_result\|moved_to=' <<< "$OUT" \
    && [ "$(grep -c '^init execute-wait .*--attach-live' "$WORK/wait.log")" = 1 ] \
    && [ "$(grep -n '^rewind ' "$WORK/wait.log" | cut -d: -f1)" -lt "$(grep -n '^init ' "$WORK/wait.log" | cut -d: -f1)" ] \
    && [ ! -s "$WORK/shirabe.log" ]; then
    pass "done_waiting with every question closed: rewound in place, then attached to the live session (continued=waiting, opened=attached), no replacement, no question tool call"
else
    fail "done_waiting, all closed: exit $RC, out [$OUT], koto [$(tr '\n' ';' < "$WORK/wait.log")], shirabe [$(cat "$WORK/shirabe.log")]"
fi

wait_open "" 1
if [ "$RC" -eq 70 ] && [ "$OUT" = "failed=waiting" ]; then
    pass "a rewind koto refuses: failed=waiting, exit 70"
else
    fail "refused rewind: exit $RC, out [$OUT]"
fi

echo
echo "Results: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ] || exit 1
exit 0
