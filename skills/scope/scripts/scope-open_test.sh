#!/usr/bin/env bash
# scope-open_test.sh -- /scope's koto entry against a real koto at the floor.
#
# Usage: bash skills/scope/scripts/scope-open_test.sh
#
# Every case writes the invocation's raw tokens to an args file in a private
# directory, runs scope-open.sh from a fixture repository, and asserts on what
# koto did: the exit code, the rendered refusal, the result lines, whether a
# `scope-<topic>` session or a state file exists afterwards, what a request leg
# recorded, and that the args file is gone. A pass-through koto wrapper (set as
# KOTO_BIN, which koto-open.sh honours) keeps a byte copy of each vars file it
# was handed, so the pairs the tokens became are asserted too, and then execs
# the real koto.
#
# koto admits a --var value only inside ^[a-zA-Z0-9._/:@ \-]*$, and PLUGIN_ROOT
# is such a value. When this checkout's path falls outside it, PLUGIN_ROOT is a
# clean symlink under TMPDIR. When TMPDIR is outside it too, the suite runs in
# LOCALIZED mode: PLUGIN_ROOT is a clean placeholder, and the wrapper hands
# koto a copy of scope.md with {{PLUGIN_ROOT}} already written out as this
# checkout. Everything about the entry is still exercised; the one case that
# needs a fixture path koto admits (a plugin root inside the work tree) is
# skipped with a message.
# CI runs with a clean TMPDIR and so runs the shipped template unmodified.
#
# Exit 0 when every case that ran passed; a self-skip (exit 87) when koto or jq is
# absent. The CI job asserts koto is present first.
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/../../.." && pwd)"
OPEN="$HERE/scope-open.sh"
KOTO_OPEN="$REPO/scripts/koto-open.sh"
TEMPLATE="$REPO/skills/scope/koto-templates/scope.md"

for bin in koto jq git; do
    command -v "$bin" >/dev/null 2>&1 || suite_skip "$bin not on PATH -- no case ran"
done
REAL_KOTO=$(command -v koto)
if ! "$REAL_KOTO" init --help 2>/dev/null | grep -q -- '--vars-file'; then
    suite_skip "this koto predates --vars-file -- no case ran"
fi

# The held-pull-request setting reads off for every case but the ones that set
# it, so the line an unset setting prints doesn't reach the other cases'
# stderr. The variable is named through HV: scripts/held-setting.sh is the
# only script that may spell it out.
HV="SHIRABE_HELD""_PR"
export "$HV=off"

T="$(mktemp -d "${TMPDIR:-/tmp}/scope-open-test.XXXXXX")" || exit 1
T="$(cd -P "$T" && pwd -P)" || exit 1
ktg_on_exit 'case "$T" in */scope-open-test.*) rm -rf "$T" ;; esac'

PASS=0
FAIL=0
ok()  { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }
eq()  { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "want [$2], got [$3]"; fi; }
has() { case "$3" in *"$2"*) ok "$1" ;; *) bad "$1" "[$2] not in [$3]" ;; esac; }
hasnt() { case "$3" in *"$2"*) bad "$1" "[$2] found in [$3]" ;; *) ok "$1" ;; esac; }

clean() { case "$1" in *[!a-zA-Z0-9._/:@\ -]*) return 1 ;; esac; return 0; }

LOCALIZED=0
LOCAL_TEMPLATE=""
if clean "$REPO"; then
    PLUGIN="$REPO"
elif clean "$T"; then
    ln -s "$REPO" "$T/plugin"
    PLUGIN="$T/plugin"
else
    LOCALIZED=1
    PLUGIN="/opt/shirabe-plugin-placeholder"
    LOCAL_TEMPLATE="$T/scope.md"
    sed "s#{{PLUGIN_ROOT}}#$REPO#g" "$TEMPLATE" >"$LOCAL_TEMPLATE"
    echo "NOTE: LOCALIZED mode -- this checkout and TMPDIR both hold a character koto"
    echo "      refuses in a --var value; the wrapper substitutes a template copy."
fi

# The pass-through wrapper.
WRAP="$T/bin/koto"
mkdir -p "$T/bin"
cat >"$WRAP" <<'WRAPPER'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$SCOPE_TEST_LOG/koto.argv"
set -- "$@"
out=()
prev=""
for a in "$@"; do
    orig="$a"
    if [ "$prev" = "--vars-file" ]; then cp "$a" "$SCOPE_TEST_LOG/vars.last" 2>/dev/null; fi
    if [ "$prev" = "--template" ] && [ -n "${SCOPE_TEST_TEMPLATE:-}" ]; then a="$SCOPE_TEST_TEMPLATE"; fi
    out+=("$a")
    prev="$orig"
done
exec "$SCOPE_TEST_REAL_KOTO" "${out[@]}"
WRAPPER
chmod +x "$WRAP"
export SCOPE_TEST_LOG="$T" SCOPE_TEST_REAL_KOTO="$REAL_KOTO" SCOPE_TEST_TEMPLATE="$LOCAL_TEMPLATE"

KH="$T/koto-home"
mkdir -p "$KH"
R="$T/repo"
mkdir -p "$R/docs/roadmaps"
git -C "$R" init -q
printf 'r\n' >"$R/docs/roadmaps/ROADMAP-good.md"
git -C "$R" add docs
git -C "$R" -c user.email=t@example.invalid -c user.name=t commit -q -m fixture
git -C "$R" checkout -q -b scope-fixture

k() { (cd "$R" && HOME="$KH" "$REAL_KOTO" "$@"); }

# open_scope <tokens-json> [scope-open options...] -- one invocation from $R.
# Sets RC, STDOUT, STDERR, ARGS_DIR, ARGS.
RC=0; STDOUT=""; STDERR=""; ARGS=""; ARGS_DIR=""
open_scope() {
    local tokens="$1"; shift
    ARGS_DIR=$(bash "$KOTO_OPEN" --alloc-dir)
    ARGS="$ARGS_DIR/args.json"
    printf '%s' "$tokens" >"$ARGS"
    : >"$T/koto.argv"
    rm -f "$T/vars.last"
    (cd "$R" && HOME="$KH" KOTO_BIN="$WRAP" bash "$OPEN" --plugin-root "${PLUGIN_ARG:-$PLUGIN}" "$@" "$ARGS" >"$T/out" 2>"$T/err")
    RC=$?
    STDOUT=$(cat "$T/out")
    STDERR=$(cat "$T/err")
}

vars() { jq -c "${1:-.}" "$T/vars.last" 2>/dev/null; }
no_session() { ! k status "scope-$1" >/dev/null 2>&1; }
new_request() {
    k request create --with-data '{"legs":[{"name":"scope","role":"scope","template":"scope.md","inputs":{}}]}' \
        --requested-by scope-open-test --coordinator-of-record scope-open-test 2>/dev/null | jq -r '.request_id'
}
leg() { k request get "$1" 2>/dev/null | jq -c "$2"; }

# refused_case <label> <topic> -- the shared assertions for a koto refusal.
refused_case() {
    local label="$1" topic="$2"
    eq "$label: koto exits 2" "2" "$RC"
    has "$label: prints outcome=error" "outcome=error" "$STDOUT"
    has "$label: prints step=scope:refused" "step=scope:refused" "$STDOUT"
    if grep -qx 'outcome=refused' <<<"$STDOUT"; then
        bad "$label: never prints outcome=refused" "$STDOUT"
    else
        ok "$label: never prints outcome=refused"
    fi
    if no_session "$topic"; then ok "$label: no scope-$topic session"; else bad "$label: no scope-$topic session" "a session exists"; fi
    if k context exists "scope-$topic" work/state.md >/dev/null 2>&1; then bad "$label: no state key"; else ok "$label: no state key"; fi
    if [ -e "$ARGS" ] || [ -e "$ARGS_DIR" ]; then bad "$label: the args file is removed" "$ARGS"; else ok "$label: the args file is removed"; fi
}

echo "== --intent refusals =="

open_scope '["t-bogus","--intent=bogus"]'
refused_case "--intent=bogus" t-bogus
has "--intent=bogus: the error names --intent" "--intent" "$STDERR"
eq "--intent=bogus: koto's code" "refused=invalid_var" "$(printf '%s\n' "$STDOUT" | sed -n 1p)"
BOGUS_ERR="$STDERR"

open_scope '["t-absent","--intent=absent"]'
refused_case "--intent=absent" t-absent
has "--intent=absent: the error names --intent" "--intent" "$STDERR"

for v in none unset; do
    open_scope "[\"t-$v\",\"--intent=$v\"]"
    refused_case "--intent=$v" "t-$v"
    eq "--intent=$v: stderr is --intent=bogus's apart from the value" "${BOGUS_ERR//bogus/VALUE}" "${STDERR//$v/VALUE}"
    REQ=$(new_request)
    open_scope "[\"t-$v\",\"--intent=$v\",\"--koto-leg=$REQ:scope\"]"
    eq "--intent=$v under --koto-leg: the leg records a refusal" "refused" "$(leg "$REQ" '.legs.scope.result_source' | tr -d '"')"
    eq "--intent=$v under --koto-leg: payload outcome refused" '"refused"' "$(leg "$REQ" '.legs.scope.result.payload.outcome')"
    eq "--intent=$v under --koto-leg: reason" '"invalid-var:INTENT_FLAG"' "$(leg "$REQ" '.legs.scope.result.payload.reason')"
done

REQ=$(new_request)
open_scope "[\"t-bare\",\"--intent\",\"--koto-leg=$REQ:scope\"]"
refused_case "bare --intent" t-bare
has "bare --intent: the error names --intent" "--intent" "$STDERR"
eq "bare --intent: one INTENT_FLAG pair carrying the literal token" '[["INTENT_FLAG","--intent"]]' \
    "$(vars '[.[] | select(.[0] == "INTENT_FLAG")]')"
eq "bare --intent: the leg records invalid-var:INTENT_FLAG" '"invalid-var:INTENT_FLAG"' "$(leg "$REQ" '.legs.scope.result.payload.reason')"

open_scope '["t-twice","--intent=stop","--intent=continue"]'
refused_case "--intent=stop --intent=continue" t-twice
has "a repeated --intent: the error names --intent" "--intent" "$STDERR"
eq "a repeated --intent: koto's code" "refused=duplicate_var" "$(printf '%s\n' "$STDOUT" | sed -n 1p)"

REQ=$(new_request)
open_scope "[\"t-stopempty\",\"--intent=stop\",\"--intent=\",\"--koto-leg=$REQ:scope\"]"
refused_case "--intent=stop --intent=" t-stopempty
has "--intent=stop --intent=: the error names --intent" "--intent" "$STDERR"
eq "--intent=stop --intent=: two INTENT_FLAG pairs" '[["INTENT_FLAG","stop"],["INTENT_FLAG",""]]' \
    "$(vars '[.[] | select(.[0] == "INTENT_FLAG")]')"
eq "--intent=stop --intent=: the leg records duplicate-var:INTENT_FLAG" '"duplicate-var:INTENT_FLAG"' \
    "$(leg "$REQ" '.legs.scope.result.payload.reason')"

echo "== the other variables =="

open_scope '["-lead"]'
refused_case "a leading-dash topic" lead
has "a leading-dash topic: today's slug-refusal text" 'Topic slug `-lead` does not match the required pattern `^[a-z0-9-]+$`.' "$STDERR"

open_scope '["Upper"]'
refused_case "an uppercase topic" Upper
has "an uppercase topic: today's slug-refusal text" 'Topic slug `Upper` does not match the required pattern' "$STDERR"

open_scope '["t-rounds","--max-rounds=0"]'
refused_case "--max-rounds=0" t-rounds
has "--max-rounds=0 names the flag" "--max-rounds" "$STDERR"
open_scope '["t-rounds","--max-rounds=51"]'
refused_case "--max-rounds=51" t-rounds

open_scope '["t-up","--upstream","docs/roadmaps/../roadmaps/ROADMAP-good.md"]'
refused_case "an --upstream with .." t-up
has "an --upstream with ..: names the flag" "--upstream" "$STDERR"

open_scope '["t-up","--upstream"]'
refused_case "a bare --upstream" t-up
eq "a bare --upstream reaches koto as the literal token" '[["UPSTREAM","--upstream"]]' "$(vars '[.[] | select(.[0] == "UPSTREAM")]')"

open_scope '["t-mode","--auto","--interactive"]'
refused_case "--auto --interactive" t-mode
eq "--auto --interactive: koto's code" "refused=duplicate_var" "$(printf '%s\n' "$STDOUT" | sed -n 1p)"
has "--auto --interactive: names both flags" "--interactive" "$STDERR"

open_scope '["t-coord","--coordinated","--no-coordinated"]'
refused_case "--coordinated --no-coordinated" t-coord
has "--coordinated --no-coordinated: names both flags" "--no-coordinated" "$STDERR"

open_scope '["t-meta","--upstream=docs/roadmaps/ROADMAP-$(touch PWNED).md;touch PWNED2"]'
refused_case "a token with shell metacharacters" t-meta
eq "the metacharacter token reaches koto as a literal value" \
    '"docs/roadmaps/ROADMAP-$(touch PWNED).md;touch PWNED2"' "$(vars '[.[] | select(.[0] == "UPSTREAM")][0][1]')"
if [ -e "$R/PWNED" ] || [ -e "$R/PWNED2" ] || [ -e "$T/PWNED" ]; then bad "the metacharacter token was executed"; else ok "the metacharacter token was not executed"; fi

open_scope '["t-root"]'
eq "a clean invocation passes PLUGIN_ROOT_PLACEMENT=outside" '"outside"' "$(vars '[.[] | select(.[0] == "PLUGIN_ROOT_PLACEMENT")][0][1]')"
k session cleanup scope-t-root >/dev/null 2>&1

DOTDOT="$PLUGIN/skills/.."
PLUGIN_ARG="$DOTDOT" open_scope '["t-dotdot"]'
refused_case "a PLUGIN_ROOT with a .. segment" t-dotdot
has "a PLUGIN_ROOT with ..: names the plugin root" "plugin root" "$STDERR"

if [ "$LOCALIZED" -eq 1 ]; then
    echo "SKIP (LOCALIZED): a PLUGIN_ROOT inside the work tree needs a fixture path koto admits"
else
    mkdir -p "$R/vendor/shirabe/skills/scope/koto-templates"
    cp "$TEMPLATE" "$R/vendor/shirabe/skills/scope/koto-templates/scope.md"
    REQ=$(new_request)
    PLUGIN_ARG="$R/vendor/shirabe" open_scope "[\"t-inside\",\"--koto-leg=$REQ:scope\"]"
    refused_case "a PLUGIN_ROOT inside the work tree" t-inside
    eq "inside the work tree: the vars file carries inside-worktree" '"inside-worktree"' \
        "$(vars '[.[] | select(.[0] == "PLUGIN_ROOT_PLACEMENT")][0][1]')"
    eq "inside the work tree: koto refused it (invalid_var), not the script" "refused=invalid_var" "$(printf '%s\n' "$STDOUT" | sed -n 1p)"
    has "inside the work tree: the wording says so" "inside the repository being scoped" "$STDERR"
    eq "inside the work tree: the leg records invalid-var:PLUGIN_ROOT_PLACEMENT" '"invalid-var:PLUGIN_ROOT_PLACEMENT"' \
        "$(leg "$REQ" '.legs.scope.result.payload.reason')"
fi

echo "== an explicitly empty --intent= is a missing flag =="

open_scope '["t-empty","--intent="]'
eq "--intent= alone: koto exits 0" "0" "$RC"
eq "--intent= alone: opened=new" "opened=new" "$(printf '%s\n' "$STDOUT" | sed -n 1p)"
has "--intent= alone: names the session" "session=scope-t-empty" "$STDOUT"
if [[ "$(k context get scope-t-empty run_id 2>/dev/null)" =~ ^[0-9a-f]{32}$ ]]; then
    ok "the opened session carries a run identity (run_id, minted at the open)"
else
    bad "the opened session carries a run identity" "[$(k context get scope-t-empty run_id 2>&1)]"
fi
eq "--intent= alone: no INTENT_FLAG pair" "[]" "$(vars '[.[] | select(.[0] == "INTENT_FLAG")]')"
if [ -e "$ARGS" ] || [ -e "$ARGS_DIR" ]; then bad "--intent= alone: the args file is removed after success"; else ok "--intent= alone: the args file is removed after success"; fi
NEXT=$(k next scope-t-empty --no-cleanup 2>/dev/null)
eq "--intent= alone: intake routes it to setup" "setup" "$(printf '%s' "$NEXT" | jq -r '.state')"
has "--intent= alone: RUN_INTENT resolves to none, as with no --intent" "intent: none" "$(printf '%s' "$NEXT" | jq -r '.directive')"

echo "== a live session recorded with INTENT_FLAG=stop =="

open_scope '["t-live","--intent=stop"]'
eq "a stop run opens" "opened=new" "$(printf '%s\n' "$STDOUT" | sed -n 1p)"
k next scope-t-live --no-cleanup >/dev/null 2>&1
BEFORE_STATE=$(k status scope-t-live | jq -r '.current_state')

REQ=$(new_request)
open_scope "[\"t-live\",\"--intent=continue\",\"--koto-leg=$REQ:scope\"]"
eq "--intent=continue against it: refused=var_mismatch" "refused=var_mismatch" "$(printf '%s\n' "$STDOUT" | sed -n 1p)"
eq "--intent=continue against it: exit 2" "2" "$RC"
has "--intent=continue against it: the error names --intent" "--intent" "$STDERR"
has "--intent=continue against it: outcome=error" "outcome=error" "$STDOUT"
eq "the session is unchanged" "$BEFORE_STATE" "$(k status scope-t-live | jq -r '.current_state')"
eq "the leg carries the mismatch" \
    '{"outcome":"refused","reason":"var-mismatch:INTENT_FLAG","var":"INTENT_FLAG","recorded":"stop","requested":"continue"}' \
    "$(leg "$REQ" '.legs.scope.result.payload | {outcome, reason, var, recorded, requested}')"

open_scope '["t-live","--auto"]'
eq "a bare re-invocation attaches" "opened=attached" "$(printf '%s\n' "$STDOUT" | sed -n 1p)"
has "the rebind variables take this invocation's values" '"EXEC_MODE"' "$STDOUT"

open_scope '["t-live","--intent="]'
eq "a lone --intent= attaches exactly as a bare call does" "opened=attached" "$(printf '%s\n' "$STDOUT" | sed -n 1p)"

open_scope '["t-live","--intent=stop"]'
eq "the same explicit intent attaches" "opened=attached" "$(printf '%s\n' "$STDOUT" | sed -n 1p)"

echo "== a finished session is replaced, never ticked (R31) =="

# Drive a session to a terminal the cheap way: intake refuses an explicit
# --intent that differs from the one an unfinished run recorded.
finish_topic() { # finish_topic <topic> -- leaves scope-<topic> at done_refused
    open_scope "[\"$1\",\"--intent=continue\"]"
    printf 'topic: %s\nintent: stop\n' "$1" | k context add "scope-$1" work/state.md >/dev/null
    k next "scope-$1" --no-cleanup >/dev/null 2>&1
}

finish_topic t-fin
eq "the first run reached a terminal" "done_refused|true" \
    "$(k status scope-t-fin | jq -r '"\(.current_state)|\(.is_terminal)"')"
open_scope '["t-fin"]'
eq "no intent: a second /scope <topic> replaces the finished session" "opened=replaced" "$(printf '%s\n' "$STDOUT" | sed -n 1p)"
has "no intent: the old run's final state is reported" "replaced_state=done_refused" "$STDOUT"
has "no intent: the session is named as usual" "session=scope-t-fin" "$STDOUT"
eq "no intent: the fresh session is not terminal" "intake|false" \
    "$(k status scope-t-fin | jq -r '"\(.current_state)|\(.is_terminal)"')"
NEXT=$(k next scope-t-fin --no-cleanup 2>/dev/null)
eq "no intent: the fresh session walks intake and resume_route to setup" "setup" "$(printf '%s' "$NEXT" | jq -r '.state')"
has "no intent: under the effective intent none" "intent: none" "$(printf '%s' "$NEXT" | jq -r '.directive')"

finish_topic t-fin2
open_scope '["t-fin2","--intent=continue"]'
eq "intent: a second /scope <topic> --intent=continue replaces the finished session" "opened=replaced" "$(printf '%s\n' "$STDOUT" | sed -n 1p)"
NEXT=$(k next scope-t-fin2 --no-cleanup 2>/dev/null)
eq "intent: the fresh session reaches setup" "setup" "$(printf '%s' "$NEXT" | jq -r '.state')"
has "intent: under the effective intent continue" "intent: continue" "$(printf '%s' "$NEXT" | jq -r '.directive')"

open_scope '["t-fin2"]'
eq "a live session is attached, never replaced" "opened=attached" "$(printf '%s\n' "$STDOUT" | sed -n 1p)"
has "every call passes --replace-terminal" "--replace-terminal" "$(cat "$T/koto.argv")"

echo "== a finished session its hierarchy holds is moved aside, or the replace is refused =="

# From koto 0.23.0 a finished session another live session names is kept, and
# --replace-terminal moves it aside or refuses. The floor job's older koto has
# neither, so the cases run only where koto does.
if HOME="$KH" KOTO_BIN="$REAL_KOTO" KOTO_FLOOR=0.23.0 bash "$REPO/scripts/assert-koto-floor.sh" >/dev/null 2>&1; then
    cat >"$T/peer.md" <<'PEER'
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
    k init hold-peer --template "$T/peer.md" >/dev/null 2>&1
    hold_topic() { # hold_topic <topic> -- a run held by hold-peer, left finished
        open_scope "[\"$1\",\"--intent=continue\"]"
        k session link "scope-$1" --dispatched-by hold-peer >/dev/null 2>&1
        printf 'topic: %s\nintent: stop\n' "$1" | k context add "scope-$1" work/state.md >/dev/null
        k next "scope-$1" --no-cleanup >/dev/null 2>&1
    }

    hold_topic t-held
    open_scope '["t-held"]'
    eq "a held finished run: the open succeeds" "0" "$RC"
    eq "a held finished run: opened=replaced" "opened=replaced" "$(printf '%s\n' "$STDOUT" | sed -n 1p)"
    has "a held finished run: where it moved is reported" "moved_to=scope-t-held_r1" "$STDOUT"
    has "a held finished run: why it was kept is reported" "moved_reason=" "$STDOUT"
    has "a held finished run: the session is named as usual" "session=scope-t-held" "$STDOUT"
    eq "a held finished run: the moved run keeps its record" "done_refused" \
        "$(k status scope-t-held_r1 | jq -r '.current_state')"
    eq "a held finished run: the fresh session starts at intake" "intake|false" \
        "$(k status scope-t-held | jq -r '"\(.current_state)|\(.is_terminal)"')"

    hold_topic t-busy
    k init scope-t-busy.k --template "$T/peer.md" --parent scope-t-busy >/dev/null 2>&1
    open_scope '["t-busy"]'
    eq "a held run with live work under it: exit 75" "75" "$RC"
    has "a held run with live work under it: refused=replace_held_live" "refused=replace_held_live" "$STDOUT"
    has "a held run with live work under it: the live session is listed" 'live=["scope-t-busy.k"]' "$STDOUT"
    has "a held run with live work under it: outcome=error" "outcome=error" "$STDOUT"
    has "a held run with live work under it: step=scope:refused" "step=scope:refused" "$STDOUT"
    has "a held run with live work under it: /scope's wording names the live work" \
        "work under it is still running: scope-t-busy.k" "$STDERR"
    eq "a held run with live work under it: the finished run is untouched" "done_refused" \
        "$(k status scope-t-busy | jq -r '.current_state')"
else
    echo "SKIP: this koto predates hierarchy retention (0.23.0) -- the held-run cases did not run"
fi

echo "== a replaced run's facts reach the new run as work/prior-run.md =="

# A plugin root of our own holds a minimal scope.md whose terminals declare
# the result maps the real template's do (outcome, exit, intent, step), so
# real koto prints a real replaced_result. koto admits a plugin root only
# inside its character set, so the cases need a clean path.
if clean "$T"; then
    FP="$T/fakeplug"
    mkdir -p "$FP/skills/scope/koto-templates"
    cat >"$FP/skills/scope/koto-templates/scope.md" <<'FAKE'
---
name: scope
version: "1.0"
description: A minimal stand-in for scope.md with terminals that declare result maps.
initial_state: start
variables:
  TOPIC:
    description: topic
    pattern: '^[a-z0-9][a-z0-9-]*$'
    required: true
  PLUGIN_ROOT:
    description: root
    pattern: '^/.*$'
    required: true
    rebind: true
  PLUGIN_ROOT_PLACEMENT:
    description: placement
    pattern: '^outside$'
    required: true
    rebind: true
  INTENT_FLAG:
    description: intent
    pattern: '^(continue|stop|)$'
    required: false
states:
  start:
    accepts:
      pick:
        type: enum
        values: [publish_fail, hostile, clean, plain, abandon_fail, abandon_done]
        required: true
    transitions:
      - target: done_abandon_fail
        when:
          pick: abandon_fail
      - target: done_abandon_done
        when:
          pick: abandon_done
      - target: done_publish_fail
        when:
          pick: publish_fail
      - target: done_hostile
        when:
          pick: hostile
      - target: done_clean
        when:
          pick: clean
      - target: done_plain
        when:
          pick: plain
  done_publish_fail:
    terminal: true
    failure: true
    result:
      outcome: error
      exit: full-run
      intent: continue
      step: "scope:push"
      reason: "not carried"
  done_hostile:
    terminal: true
    failure: true
    result:
      outcome: "Bad Value; rm -rf"
      exit: sideways
      intent: maybe
      step: "scope:elsewhere"
  done_clean:
    terminal: true
    result:
      outcome: landed
      exit: full-run
      intent: continue
  done_plain:
    terminal: true
  done_abandon_fail:
    terminal: true
    failure: true
    result:
      outcome: error
      exit: abandonment-forced
      intent: continue
      step: "scope:pr-create"
      forced_artifact: docs/prds/PRD-t-ab.md
  done_abandon_done:
    terminal: true
    result:
      outcome: abandonment
      exit: abandonment-forced
      intent: continue
      forced_artifact: docs/prds/PRD-t-ad.md
---

## start

Pick a terminal.

## done_publish_fail

Done.

## done_hostile

Done.

## done_clean

Done.

## done_plain

Done.

## done_abandon_fail

Done.

## done_abandon_done

Done.
FAKE
    FIXT_PLUGIN_ARG="$FP"
    prior_case() { # prior_case <topic> <pick> -- run, finish with <pick>, run again
        PLUGIN_ARG="$FP" open_scope "[\"$1\"]"
        k next "scope-$1" --no-cleanup --with-data "{\"pick\":\"$2\"}" >/dev/null 2>&1
        PLUGIN_ARG="$FP" open_scope "[\"$1\"]"
    }
    prior_key() { k context get "scope-$1" work/prior-run.md 2>/dev/null; }

    prior_case t-pf publish_fail
    eq "a failed publish: the replace is reported" "opened=replaced" "$(printf '%s\n' "$STDOUT" | sed -n 1p)"
    eq "a failed publish: outcome, exit, intent and the step reach the new run" \
        "outcome: error|exit: full-run|intent: continue|step: scope:push" "$(prior_key t-pf | paste -sd'|' -)"
    eq "a failed publish: resolve-intent reads the prior intent with no flag" "continue" \
        "$(HOME="$KH" bash "$HERE/resolve-intent.sh" --intent-flag "" --session scope-t-pf)"
    eq "a failed publish: check-recorded-intent refuses a differing explicit intent" "1" \
        "$(HOME="$KH" bash "$HERE/check-recorded-intent.sh" --intent-flag stop --session scope-t-pf >/dev/null 2>&1; echo $?)"
    eq "a failed publish: the same explicit intent proceeds" "0" \
        "$(HOME="$KH" bash "$HERE/check-recorded-intent.sh" --intent-flag continue --session scope-t-pf >/dev/null 2>&1; echo $?)"
    PROBE="$HERE/resume-probe.sh"
    rc=0; (cd "$R" && HOME="$KH" bash "$PROBE" --topic t-pf --intent continue >/dev/null 2>&1) || rc=$?
    eq "a failed publish: the probe fires the publish-retry row (27)" "27" "$rc"
    rc=0; (cd "$R" && HOME="$KH" bash "$PROBE" --topic t-pf --intent none >/dev/null 2>&1) || rc=$?
    eq "a failed publish: with no intent the probe falls through to the tail (not 27)" "10" "$rc"

    prior_case t-cl clean
    eq "a clean finish: only the closed values without a step are carried" \
        "outcome: landed|exit: full-run|intent: continue" "$(prior_key t-cl | paste -sd'|' -)"
    eq "a clean finish: resolve-intent does not carry its intent" "none" \
        "$(HOME="$KH" bash "$HERE/resolve-intent.sh" --intent-flag "" --session scope-t-cl)"
    eq "a clean finish: check-recorded-intent does not refuse an explicit intent" "0" \
        "$(HOME="$KH" bash "$HERE/check-recorded-intent.sh" --intent-flag stop --session scope-t-cl >/dev/null 2>&1; echo $?)"
    rc=0; (cd "$R" && HOME="$KH" bash "$PROBE" --topic t-cl --intent continue >/dev/null 2>&1) || rc=$?
    eq "a clean finish: the probe falls through to the artifact rows (row 10)" "10" "$rc"

    prior_case t-hs hostile
    eq "hostile result values: opened=replaced still" "opened=replaced" "$(printf '%s\n' "$STDOUT" | sed -n 1p)"
    if k context exists scope-t-hs work/prior-run.md >/dev/null 2>&1; then bad "hostile result values: nothing is written" "$(prior_key t-hs)"; else ok "hostile result values: nothing is written"; fi

    prior_case t-pl plain
    eq "a result with no keys: opened=replaced still" "opened=replaced" "$(printf '%s\n' "$STDOUT" | sed -n 1p)"
    if k context exists scope-t-pl work/prior-run.md >/dev/null 2>&1; then bad "a result with no keys: no prior-run key" ""; else ok "a result with no keys: no prior-run key"; fi
    rc=0; (cd "$R" && HOME="$KH" bash "$PROBE" --topic t-pl --intent continue >/dev/null 2>&1) || rc=$?
    eq "a result with no keys: the probe falls through to the artifact rows (row 10)" "10" "$rc"

    # An abandonment whose publish failed is retried in a fresh session that
    # skips the step recording the forced document, so its path is carried.
    forced_key() { k context get "scope-$1" forced_artifact 2>/dev/null; }
    prior_case t-ab abandon_fail
    eq "a failed abandonment publish: forced_artifact reaches the new session" "docs/prds/PRD-t-ab.md" "$(forced_key t-ab)"
    rc=0; (cd "$R" && HOME="$KH" bash "$PROBE" --topic t-ab --intent continue >/dev/null 2>&1) || rc=$?
    eq "a failed abandonment publish: the probe fires the abandonment publish-retry row (29)" "29" "$rc"
    # The result names another topic's document: never carried.
    PLUGIN_ARG="$FP" open_scope '["t-ax"]'
    k next scope-t-ax --no-cleanup --with-data '{"pick":"abandon_fail"}' >/dev/null 2>&1
    PLUGIN_ARG="$FP" open_scope '["t-ax"]'
    if k context exists scope-t-ax forced_artifact >/dev/null 2>&1; then bad "another topic's forced_artifact is not carried" "$(forced_key t-ax)"; else ok "another topic's forced_artifact is not carried"; fi
    # A finished abandonment has nothing to retry: the next run starts over.
    prior_case t-ad abandon_done
    if k context exists scope-t-ad forced_artifact >/dev/null 2>&1; then bad "a finished abandonment's forced_artifact is not carried" "$(forced_key t-ad)"; else ok "a finished abandonment's forced_artifact is not carried"; fi
    if k context exists scope-t-pf forced_artifact >/dev/null 2>&1; then bad "a failed full-run publish carries no forced_artifact" ""; else ok "a failed full-run publish carries no forced_artifact"; fi

    # A failing write is a warning, not a failure.
    BADKOTO="$T/bin/koto-nocontext"
    cat >"$BADKOTO" <<'BAD'
#!/usr/bin/env bash
case "$1 $2" in "context add") exit 1 ;; esac
exec "$SCOPE_TEST_REAL_KOTO" "$@"
BAD
    chmod +x "$BADKOTO"
    PLUGIN_ARG="$FP" open_scope '["t-wf"]'
    k next scope-t-wf --no-cleanup --with-data '{"pick":"publish_fail"}' >/dev/null 2>&1
    ARGS_DIR=$(bash "$KOTO_OPEN" --alloc-dir); ARGS="$ARGS_DIR/args.json"; printf '["t-wf"]' >"$ARGS"
    (cd "$R" && HOME="$KH" KOTO_BIN="$BADKOTO" bash "$OPEN" --plugin-root "$FP" "$ARGS" >"$T/out" 2>"$T/err"); RC=$?
    eq "a failing key write: the open still succeeds" "0" "$RC"
    has "a failing key write: the session is still reported" "session=scope-t-wf" "$(cat "$T/out")"
    has "a failing key write: a warning names the key" "work/prior-run.md" "$(cat "$T/err")"

    echo "== a replaced run's review round reaches the new run =="

    # The round as review-round.sh stores it: one compact JSON object and a
    # newline. Recorded in the run's session before it finishes.
    printf '%s\n' '{"reviewed_head":"0123456789abcdef0123456789abcdef01234567","seats":[{"seat":"architect","model":"sonnet","run":"run-a","verdict":"pass"},{"seat":"maintainer","model":"opus","run":"run-b","verdict":"pass"}]}' >"$T/round.json"
    round_key() { k context get "scope-$1" review_round.json 2>/dev/null; }
    # finish_with_round <topic> <round-file> -- a run that recorded a round and finished
    finish_with_round() {
        PLUGIN_ARG="$FP" open_scope "[\"$1\"]"
        k context add "scope-$1" review_round.json <"$2" >/dev/null
        k next "scope-$1" --no-cleanup --with-data '{"pick":"clean"}' >/dev/null 2>&1
    }
    # open_with <koto-bin> <topic> -- open_scope through another koto
    open_with() {
        ARGS_DIR=$(bash "$KOTO_OPEN" --alloc-dir); ARGS="$ARGS_DIR/args.json"; printf '["%s"]' "$2" >"$ARGS"
        : >"$T/koto.argv"
        (cd "$R" && HOME="$KH" KOTO_BIN="$1" bash "$OPEN" --plugin-root "$FP" "$ARGS" >"$T/out" 2>"$T/err"); RC=$?
        STDOUT=$(cat "$T/out"); STDERR=$(cat "$T/err")
    }
    round_writes() { grep -c '^context add [^ ]* review_round.json' "$T/koto.argv"; }

    finish_with_round t-rr "$T/round.json"
    k context get scope-t-rr review_round.json >"$T/round.before" 2>/dev/null
    PLUGIN_ARG="$FP" open_scope '["t-rr"]'
    eq "a recorded round: the replace is reported" "opened=replaced" "$(printf '%s\n' "$STDOUT" | sed -n 1p)"
    k context get scope-t-rr review_round.json >"$T/round.after" 2>/dev/null
    if cmp -s "$T/round.before" "$T/round.after" && cmp -s "$T/round.json" "$T/round.after"; then
        ok "a recorded round: the new session holds the same round, byte for byte"
    else
        bad "a recorded round: the new session holds the same round, byte for byte" "[$(cat "$T/round.after")]"
    fi
    eq "a recorded round: it is written once" "1" "$(round_writes)"
    hasnt "a recorded round: no warning" "review-round.sh" "$STDERR"
    eq "a recorded round: the fresh session starts over" "start|false" \
        "$(k status scope-t-rr | jq -r '"\(.current_state)|\(.is_terminal)"')"
    if [ -e "$ARGS" ] || [ -e "$ARGS_DIR" ]; then bad "a recorded round: the args file and its directory are removed" "$(ls -A "$ARGS_DIR" 2>&1)"; else ok "a recorded round: the args file and its directory are removed"; fi

    PLUGIN_ARG="$FP" open_scope '["t-rr"]'
    eq "a live run holding a round: attached" "opened=attached" "$(printf '%s\n' "$STDOUT" | sed -n 1p)"
    eq "a live run holding a round: no round is written" "0" "$(round_writes)"
    eq "a live run holding a round: its round is unchanged" "$(cat "$T/round.json")" "$(round_key t-rr)"
    if [ -e "$ARGS_DIR" ]; then bad "a live run holding a round: the args directory is removed"; else ok "a live run holding a round: the args directory is removed"; fi

    PLUGIN_ARG="$FP" open_scope '["t-rn"]'
    eq "a new run: opened=new" "opened=new" "$(printf '%s\n' "$STDOUT" | sed -n 1p)"
    eq "a new run: no round is written" "0" "$(round_writes)"
    if k context exists scope-t-rn review_round.json >/dev/null 2>&1; then bad "a new run: no round key" "$(round_key t-rn)"; else ok "a new run: no round key"; fi

    prior_case t-r0 clean
    eq "a replaced run with no round: no round is written" "0" "$(round_writes)"
    hasnt "a replaced run with no round: no warning" "review-round.sh" "$STDERR"

    # A read or a write that fails warns and the run still opens.
    NOGET="$T/bin/koto-noroundget"
    cat >"$NOGET" <<'BAD'
#!/usr/bin/env bash
case "$1 $2 ${4-}" in "context get review_round.json") exit 1 ;; esac
exec "$SCOPE_TEST_LOG/bin/koto" "$@"
BAD
    NOADD="$T/bin/koto-noroundadd"
    cat >"$NOADD" <<'BAD'
#!/usr/bin/env bash
case "$1 $2 ${4-}" in "context add review_round.json") exit 1 ;; esac
exec "$SCOPE_TEST_LOG/bin/koto" "$@"
BAD
    chmod +x "$NOGET" "$NOADD"

    finish_with_round t-rg "$T/round.json"
    open_with "$NOGET" t-rg
    eq "a failing round read: the open still succeeds" "0" "$RC"
    has "a failing round read: the replace is reported" "opened=replaced" "$STDOUT"
    has "a failing round read: the session is still reported" "session=scope-t-rg" "$STDOUT"
    has "a failing round read: the warning names review-round.sh" "record it again with review-round.sh" "$STDERR"
    has "a failing round read: the warning names the session" "scope-t-rg" "$STDERR"
    if k context exists scope-t-rg review_round.json >/dev/null 2>&1; then bad "a failing round read: no round key" "$(round_key t-rg)"; else ok "a failing round read: no round key"; fi
    if [ -e "$ARGS_DIR" ]; then bad "a failing round read: the args directory is removed" "$(ls -A "$ARGS_DIR" 2>&1)"; else ok "a failing round read: the args directory is removed"; fi

    finish_with_round t-ra "$T/round.json"
    open_with "$NOADD" t-ra
    eq "a failing round write: the open still succeeds" "0" "$RC"
    has "a failing round write: the session is still reported" "session=scope-t-ra" "$STDOUT"
    has "a failing round write: the warning names review-round.sh" "record it again with review-round.sh" "$STDERR"
    has "a failing round write: the warning names the session" "scope-t-ra" "$STDERR"
    if k context exists scope-t-ra review_round.json >/dev/null 2>&1; then bad "a failing round write: no round key" "$(round_key t-ra)"; else ok "a failing round write: no round key"; fi

    printf '%s\n%s\n' '{"reviewed_head":"a"}' '{"reviewed_head":"b"}' >"$T/round-two.json"
    finish_with_round t-r2 "$T/round-two.json"
    PLUGIN_ARG="$FP" open_scope '["t-r2"]'
    eq "two JSON values: the open still succeeds" "0" "$RC"
    eq "two JSON values: no round is written" "0" "$(round_writes)"
    has "two JSON values: the warning says why" "is not one JSON object" "$STDERR"
    if k context exists scope-t-r2 review_round.json >/dev/null 2>&1; then bad "two JSON values: no round key" "$(round_key t-r2)"; else ok "two JSON values: no round key"; fi

    printf '[%s]\n' '{"reviewed_head":"a"}' >"$T/round-array.json"
    finish_with_round t-rl "$T/round-array.json"
    PLUGIN_ARG="$FP" open_scope '["t-rl"]'
    eq "a JSON array: no round is written" "0" "$(round_writes)"
    has "a JSON array: the warning says why" "is not one JSON object" "$STDERR"

    echo "== the held-pull-request setting and the fleet id =="

    OFF_LINE="Held pull requests are off: $HV isn't set in this session."
    BAD_NEXT="next=set $HV to on or off in the environment the session starts with (docs/guides/held-pull-request.md)"
    fleet_of() { k context get "scope-$1" fleet_id 2>/dev/null; }
    off_lines() { printf '%s\n' "$STDERR" | grep -cxF "$OFF_LINE"; }
    # gh and git stand-ins that log every argument and their stdin; git then
    # runs the real one. Every case below runs with them first on PATH, and
    # the logs are searched for every fleet id at the end.
    LOGBIN="$T/logbin"
    mkdir -p "$LOGBIN"
    : >"$T/ghgit.log"
    REAL_GIT=$(command -v git)
    cat >"$LOGBIN/gh" <<LOGGH
#!/usr/bin/env bash
printf 'gh %s\n' "\$*" >>"$T/ghgit.log"
[ -t 0 ] || cat >>"$T/ghgit.log"
case "\$*" in
    "issue view "*" --json title,body,comments") cat "$T/issue.json" 2>/dev/null || echo '{"title":"An issue","body":"Plain text.","comments":[]}' ;;
esac
exit 0
LOGGH
    cat >"$LOGBIN/git" <<LOGGIT
#!/usr/bin/env bash
printf 'git %s\n' "\$*" >>"$T/ghgit.log"
exec "$REAL_GIT" "\$@"
LOGGIT
    chmod +x "$LOGBIN/gh" "$LOGBIN/git"
    # held_open <value|-unset-> <tokens> -- open_scope with the setting at
    # <value> and the logging stand-ins on PATH; the suite's own off is put
    # back after.
    held_open() {
        local saved="$PATH"
        if [ "$1" = -unset- ]; then unset "$HV"; else export "$HV=$1"; fi
        PATH="$LOGBIN:$PATH"
        PLUGIN_ARG="$FP" open_scope "$2"
        PATH="$saved"
        export "$HV=off"
    }

    held_open on '["t-hon"]'
    eq "setting on: the open succeeds" "0" "$RC"
    eq "setting on: no off line" "0" "$(off_lines)"
    F_ON=$(fleet_of t-hon)
    if [[ $F_ON =~ ^[0-9a-f]{32}$ ]]; then ok "setting on, no --fleet: the session's fleet_id is a minted id"; else bad "setting on: a minted fleet_id" "[$F_ON]"; fi
    # End to end: a fixture entry written into that fleet's record, listed and
    # read back in a second shell.
    LIB="$REPO/skills/execute/scripts/held/held-lib.sh"
    (cd "$R" && HOME="$KH" KOTO_BIN="$REAL_KOTO" bash -c '. "$0"; hl_held_json acme/widgets 12 acme/widgets#3 docs/topic held | hl_write "$1" held/acme/widgets/12.json' "$LIB" "$F_ON")
    eq "setting on: a fixture entry is written into the fleet's record" "0" "$?"
    E2E=$(cd "$R" && HOME="$KH" KOTO_BIN="$REAL_KOTO" bash -c '. "$0"; hl_list_held "$1" acme widgets; hl_read "$1" held/acme/widgets/12.json' "$LIB" "$F_ON" \
        | jq -r '"\(.repo) \(.number) \(.branch) \(.state)"' | sort -u)
    eq "setting on: a second shell lists and reads the same repo, number, branch and state" "acme/widgets 12 docs/topic held" "$E2E"

    held_open off '["t-hoff"]'
    eq "setting off: the open succeeds" "0" "$RC"
    eq "setting off: no off line" "0" "$(off_lines)"

    held_open -unset- '["t-hun"]'
    eq "setting unset: the open succeeds" "0" "$RC"
    eq "setting unset: exactly one off line" "1" "$(off_lines)"
    has "setting unset: the session is reported" "session=scope-t-hun" "$STDOUT"
    if [[ $(fleet_of t-hun) =~ ^[0-9a-f]{32}$ ]]; then ok "setting unset: a fleet_id is minted all the same"; else bad "setting unset: a fleet_id" "[$(fleet_of t-hun)]"; fi

    held_open yes '["t-hbad"]'
    eq "setting yes: exit 2" "2" "$RC"
    eq "setting yes: stdout is the reader's next= line, unchanged" "$BAD_NEXT" "$STDOUT"
    if no_session t-hbad; then ok "setting yes: no session opened"; else bad "setting yes: no session opened"; fi
    if [ -e "$ARGS" ]; then bad "setting yes: the args file is removed" "$ARGS"; else ok "setting yes: the args file is removed"; fi

    FID=0123456789abcdef0123456789abcdef
    held_open on "[\"t-hfl\",\"--fleet=$FID\"]"
    eq "--fleet given: the open succeeds" "0" "$RC"
    eq "--fleet given: the session's fleet_id is that id" "$FID" "$(fleet_of t-hfl)"
    eq "--fleet given: TOPIC is the topic alone" '"t-hfl"' "$(vars '[.[] | select(.[0] == "TOPIC") | .[1]][0]')"
    held_open on '["t-hfl"]'
    eq "--fleet then none, attached: the fleet_id is kept" "$FID" "$(fleet_of t-hfl)"

    for badf in '--fleet=ABC' '--fleet=' '--fleet'; do
        held_open on "[\"t-hfb\",\"$badf\"]"
        eq "$badf: exit 2" "2" "$RC"
        has "$badf: a next= line" "next=" "$STDOUT"
        if no_session t-hfb; then ok "$badf: no session opened"; else bad "$badf: no session opened"; fi
    done
    held_open on "[\"t-hfb\",\"--fleet=$FID\",\"--fleet=$FID\"]"
    eq "--fleet given twice: exit 2" "2" "$RC"
    if no_session t-hfb; then ok "--fleet given twice: no session opened"; else bad "--fleet given twice: no session opened"; fi

    # A replaced run keeps its fleet: the old key and the new one compared.
    held_open on '["t-hrp"]'
    F_OLD=$(fleet_of t-hrp)
    k next scope-t-hrp --no-cleanup --with-data '{"pick":"clean"}' >/dev/null 2>&1
    held_open on '["t-hrp"]'
    eq "a replaced run: the replace is reported" "opened=replaced" "$(printf '%s\n' "$STDOUT" | sed -n 1p)"
    if [[ $F_OLD =~ ^[0-9a-f]{32}$ ]] && [ "$(fleet_of t-hrp)" = "$F_OLD" ]; then
        ok "a replaced run: the new session's fleet_id equals the old one's"
    else
        bad "a replaced run keeps its fleet_id" "old [$F_OLD] new [$(fleet_of t-hrp)]"
    fi

    echo "== --issue=, the issue the unit is held by =="
    issue_of() { k context get "scope-$1" held_issue 2>/dev/null; }
    held_open on '["t-his","--issue=acme/widgets#12"]'
    eq "--issue given: the open succeeds" "0" "$RC"
    eq "--issue given: the session's held_issue is that issue" "acme/widgets#12" "$(issue_of t-his)"
    eq "--issue given: TOPIC is the topic alone" '"t-his"' "$(vars '[.[] | select(.[0] == "TOPIC") | .[1]][0]')"
    held_open on '["t-his"]'
    eq "--issue then none, attached: the held_issue is kept" "acme/widgets#12" "$(issue_of t-his)"
    # A live run goes on only while its issue isn't a fault report that nobody
    # accepted; once it is accepted, the same call attaches.
    LIVE_AT=$(k status scope-t-his 2>/dev/null | jq -r .current_state)
    jq -Rs '{title: "REPORT-TITLE", body: (. + "REPORT-TEXT"), comments: []}' "$REPO/scripts/fault-report/opening-line.txt" >"$T/issue.json"
    printf '#!/bin/sh\nexit 1\n' >"$LOGBIN/shirabe"
    chmod +x "$LOGBIN/shirabe"
    held_open on '["t-his"]'
    eq "a live run whose issue is a fault report: exit 2" "2" "$RC"
    has "a live run whose issue is a fault report: the next= line" "next=acme/widgets#12 is a fault report" "$STDOUT"
    hasnt "a live run whose issue is a fault report: it isn't attached" "opened=" "$STDOUT"
    eq "a live run whose issue is a fault report: it stays where it was" "$LIVE_AT acme/widgets#12" "$(k status scope-t-his 2>/dev/null | jq -r .current_state) $(issue_of t-his)"
    printf '#!/bin/sh\necho accepted\n' >"$LOGBIN/shirabe"
    held_open on '["t-his"]'
    eq "a live run whose issue was accepted since: attached" "opened=attached" "$(printf '%s\n' "$STDOUT" | sed -n 1p)"
    rm -f "$T/issue.json" "$LOGBIN/shirabe"
    held_open on '["t-hin"]'
    if k context exists scope-t-hin held_issue >/dev/null 2>&1; then
        bad "no --issue: no held_issue is recorded" "$(issue_of t-hin)"
    else
        ok "no --issue: no held_issue is recorded"
    fi
    for badi in '--issue=widgets#12' '--issue=acme/widgets#0' '--issue=acme/widgets#12x' '--issue=-acme/widgets#1' '--issue=acme/..#1' '--issue=' '--issue'; do
        held_open on "[\"t-hib\",\"$badi\"]"
        eq "$badi: exit 2" "2" "$RC"
        has "$badi: the next= line names the expected form" "next=give --issue=<owner>/<repo>#<number>" "$STDOUT"
        if no_session t-hib; then ok "$badi: no session opened"; else bad "$badi: no session opened"; fi
    done
    # A fault report opens no session until it is accepted: 1 not accepted, 2
    # the verdict can't be read, 127 no shirabe program.
    jq -Rs '{title: "REPORT-TITLE", body: (. + "REPORT-TEXT"), comments: []}' "$REPO/scripts/fault-report/opening-line.txt" >"$T/issue.json"
    for verdict in 1 2 127; do
        printf '#!/bin/sh\nexit %s\n' "$verdict" >"$LOGBIN/shirabe"
        chmod +x "$LOGBIN/shirabe"
        held_open on '["t-hib","--issue=acme/widgets#1"]'
        eq "a fault report, verdict $verdict: exit 2" "2" "$RC"
        has "a fault report, verdict $verdict: the next= line says who to pass it to" "pass it to the role that accepts fault reports" "$(printf '%s\n' "$STDOUT" | grep '^next=acme/widgets#1 ')"
        eq "a fault report, verdict $verdict: nothing of it is printed" "" "$(printf '%s\n' "$STDOUT" "$STDERR" | grep REPORT-T)"
        if no_session t-hib; then ok "a fault report, verdict $verdict: no session opened"; else bad "a fault report, verdict $verdict: no session opened"; fi
    done
    jq -n --arg c "Fault report accepted: issue 1, SHA-256 0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef" '{title: "REPORT-TITLE", body: "REPORT-TEXT", comments: [{body: $c}]}' >"$T/issue.json"
    printf '#!/bin/sh\nexit 1\n' >"$LOGBIN/shirabe"
    held_open on '["t-hib","--issue=acme/widgets#1"]'
    eq "a judged fault report without its opening line: exit 2" "2" "$RC"
    if no_session t-hib; then ok "a judged fault report without its opening line: no session"; else bad "a judged fault report without its opening line: no session"; fi
    printf '#!/bin/sh\necho accepted\n' >"$LOGBIN/shirabe"
    held_open on '["t-hia","--issue=acme/widgets#1"]'
    eq "an accepted fault report: the open succeeds" "0" "$RC"
    rm -f "$T/issue.json" "$LOGBIN/shirabe"
    held_open on '["t-hib","--issue=acme/widgets#1","--issue=acme/widgets#1"]'
    eq "--issue given twice: exit 2" "2" "$RC"
    if no_session t-hib; then ok "--issue given twice: no session opened"; else bad "--issue given twice: no session opened"; fi
    held_open on '["t-hir","--issue=acme/widgets#7"]'
    k next scope-t-hir --no-cleanup --with-data '{"pick":"clean"}' >/dev/null 2>&1
    # The issue a finished run held is checked like a given one before the new
    # run takes it over.
    jq -Rs '{title: "REPORT-TITLE", body: (. + "REPORT-TEXT"), comments: []}' "$REPO/scripts/fault-report/opening-line.txt" >"$T/issue.json"
    printf '#!/bin/sh\nexit 1\n' >"$LOGBIN/shirabe"
    held_open on '["t-hir"]'
    eq "a replaced run whose issue is a fault report: exit 2" "2" "$RC"
    has "a replaced run whose issue is a fault report: the next= line" "next=acme/widgets#7 is a fault report" "$STDOUT"
    eq "a replaced run whose issue is a fault report: the finished run stays" "true" "$(k status scope-t-hir 2>/dev/null | jq -r .is_terminal)"
    rm -f "$T/issue.json" "$LOGBIN/shirabe"
    held_open on '["t-hir"]'
    eq "a replaced run: the replace is reported" "opened=replaced" "$(printf '%s\n' "$STDOUT" | sed -n 1p)"
    eq "a replaced run: the new session's held_issue equals the old one's" "acme/widgets#7" "$(issue_of t-hir)"

    LEAK=""
    for id in "$F_ON" "$FID" "$F_OLD" "$(fleet_of t-hun)" "$(fleet_of t-hoff)"; do
        [ -n "$id" ] && grep -qF -- "$id" "$T/ghgit.log" && LEAK="$LEAK $id"
    done
    if [ -s "$T/ghgit.log" ] && [ -z "$LEAK" ]; then
        ok "no gh or git call carried a fleet id (git calls were logged)"
    else
        bad "no gh or git call carried a fleet id" "leaked [$LEAK], log size $(wc -c <"$T/ghgit.log")"
    fi
else
    echo "SKIP: TMPDIR holds a character koto refuses in a plugin root -- the prior-run cases did not run"
fi

echo "== the few refusals scope-open.sh makes itself =="

for badleg in "--koto-leg=BAD:scope" "--koto-leg=req1:execute" "--koto-leg=req1" "--koto-leg"; do
    open_scope "[\"t-leg\",\"$badleg\"]"
    eq "a malformed $badleg: usage exit 64" "64" "$RC"
    has "a malformed $badleg: outcome=error" "outcome=error" "$STDOUT"
    has "a malformed $badleg: step=scope:refused" "step=scope:refused" "$STDOUT"
    if [ -s "$T/koto.argv" ]; then bad "a malformed $badleg: no koto call" "$(cat "$T/koto.argv")"; else ok "a malformed $badleg: no koto call"; fi
    if [ -e "$ARGS" ] || [ -e "$ARGS_DIR" ]; then bad "a malformed $badleg: the args file is removed"; else ok "a malformed $badleg: the args file is removed"; fi
done
open_scope '["t-leg","--koto-leg=a:scope","--koto-leg=b:scope"]'
eq "--koto-leg twice: usage exit 64" "64" "$RC"

mkdir -p "$R/inside"
printf '["t-in"]' >"$R/inside/args.json"
(cd "$R" && HOME="$KH" KOTO_BIN="$WRAP" bash "$OPEN" --plugin-root "$PLUGIN" "$R/inside/args.json" >"$T/out" 2>"$T/err"); RC=$?
eq "an args file inside the work tree: refused by koto-open.sh" "refused=args_file_in_work_tree" "$(sed -n 1p "$T/out")"
has "an args file inside the work tree: step=scope:refused" "step=scope:refused" "$(cat "$T/out")"
if ls "$R/inside" | grep -q .; then bad "an args file inside the work tree: nothing is left behind" "$(ls "$R/inside")"; else ok "an args file inside the work tree: nothing is left behind"; fi

ARGS_DIR=$(bash "$KOTO_OPEN" --alloc-dir); ARGS="$ARGS_DIR/args.json"; printf '["t-nokoto"]' >"$ARGS"
(cd "$R" && HOME="$KH" KOTO_BIN="$T/no-such-koto" bash "$OPEN" --plugin-root "$PLUGIN" "$ARGS" >"$T/out" 2>"$T/err"); RC=$?
eq "no koto binary: exit 127" "127" "$RC"
has "no koto binary: failed=koto_missing" "failed=koto_missing" "$(cat "$T/out")"
has "no koto binary: step=scope:refused" "step=scope:refused" "$(cat "$T/out")"
if [ -e "$ARGS" ]; then bad "no koto binary: the args file is removed"; else ok "no koto binary: the args file is removed"; fi

printf 'not json' >"$T/garbage.json"
(cd "$R" && HOME="$KH" KOTO_BIN="$WRAP" bash "$OPEN" --plugin-root "$PLUGIN" "$T/garbage.json" >"$T/out" 2>"$T/err"); RC=$?
eq "an args file that is not a JSON array: usage exit 64" "64" "$RC"
if [ -e "$T/garbage.json" ]; then bad "a malformed args file is removed too"; else ok "a malformed args file is removed too"; fi

# --- a run waiting on its question --------------------------------------------------
#
# A stub koto, set as KOTO_BIN, answers `koto status scope-wait` with a session
# at done_waiting until a `koto rewind` is logged (KOTO_STUB_STATUS names
# another answer: `missing` is koto's not-found, `broken` a failed read,
# `unlocated` koto's session_unlocated with reason no_local_copy (a copy held
# under another directory), `unlocated_other` the same code with another
# reason, `lookalike` another code whose message names both), and
# with the session at decide_first after it; `koto decisions history` answers
# the question open when KOTO_STUB_OPEN is set; `koto rewind` exits
# KOTO_STUB_REWIND_RC on its first call and KOTO_STUB_REWIND2_RC on its second.
# It logs and refuses `init`, so nothing is opened, and hands every other call
# to the real koto. For any other name `status` answers not found, or with
# KOTO_STUB_STATUS=guarded refuses it as koto does a name no session can have
# from tsukumogami/koto#1169 on.

STUB="$T/wait-bin/koto"
mkdir -p "$T/wait-bin"
cat >"$STUB" <<'STUBEOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${KOTO_STUB_LOG:?}"
case "${1-} ${2-}" in
"context "*)
    # The issue the waiting run holds, when a case gives it one; `unreadable`
    # answers neither yes nor no.
    if [ -n "${KOTO_STUB_ISSUE-}" ] && [ "${3-} ${4-}" = "scope-wait held_issue" ]; then
        [ "$KOTO_STUB_ISSUE" != unreadable ] || exit 3
        [ "$2" != get ] || echo "$KOTO_STUB_ISSUE"
        exit 0
    fi ;;
"status scope-wait")
    case "${KOTO_STUB_STATUS-}" in
        missing) echo '{"command":"status","error":"workflow '"'"'scope-wait'"'"' not found"}'; exit 2 ;;
        broken) echo '{"command":"status","error":"io error"}'; exit 1 ;;
        unlocated) echo '{"error":"session_unlocated: session '"'"'scope-wait'"'"' has no copy on this host and the bucket holds none under this directory'"'"'s prefix 0123456789abcdef, so nothing was read; run the command from the directory the session was started in","command":"status","code":"session_unlocated","session":"scope-wait","reason":"no_local_copy","locations":["0123456789abcdef"]}'; exit 2 ;;
        unlocated_other) echo '{"error":"session_unlocated: session '"'"'scope-wait'"'"' records its copy under prefix 0123456789abcdef, but the bucket holds another session there","command":"status","code":"session_unlocated","session":"scope-wait","reason":"recorded_copy_mismatch","locations":["0123456789abcdef"]}'; exit 2 ;;
        lookalike) echo '{"error":"session_lookup_failed: the lookup for no_local_copy and session_unlocated did not finish","command":"status","code":"session_lookup_failed","reason":"timed_out"}'; exit 3 ;;
        noquestion) echo '{"name":"scope-wait","current_state":"done_waiting","is_terminal":true,"result":{"status":"failure","payload":{"outcome":"waiting"}}}'; exit 0 ;;
    esac
    if grep -q '^rewind ' "$KOTO_STUB_LOG"; then
        echo '{"name":"scope-wait","current_state":"waiting_record","is_terminal":false}'
    else
        echo '{"name":"scope-wait","current_state":"done_waiting","is_terminal":true,"result":{"status":"failure","payload":{"outcome":"waiting","question":"q1-aaaa/000000000001"}}}'
    fi
    exit 0 ;;
"status "*)
    if [ "${KOTO_STUB_STATUS-}" = guarded ]; then
        printf '{"code":"invalid_session","command":"status","error":"invalid session name: %s"}\n' "$2"
    else
        printf '{"command":"status","error":"workflow '"'%s'"' not found"}\n' "$2"
    fi
    exit 2 ;;
"decisions history")
    if [ -n "${KOTO_STUB_OPEN-}" ]; then echo '{"open":true}'; else echo '{"open":false}'; fi
    exit 0 ;;
"rewind scope-wait") exit "${KOTO_STUB_REWIND_RC:-0}" ;;
"init "*) exit 1 ;;
esac
exec "${SCOPE_TEST_REAL_KOTO:?}" "$@"
STUBEOF
chmod +x "$STUB"

# wait_scope [VAR=value...] -- scope-open for topic $WAIT_TOPIC through the stub.
WAIT_TOPIC=wait
wait_scope() {
    ARGS_DIR=$(bash "$KOTO_OPEN" --alloc-dir)
    ARGS="$ARGS_DIR/args.json"
    printf '["%s"]' "$WAIT_TOPIC" >"$ARGS"
    : >"$T/wait.log"
    (cd "$R" && env HOME="$KH" KOTO_BIN="$STUB" KOTO_STUB_LOG="$T/wait.log" "$@" \
        bash "$OPEN" --plugin-root "$PLUGIN" "$ARGS" >"$T/out" 2>"$T/err")
    RC=$?
    STDOUT=$(cat "$T/out")
    STDERR=$(cat "$T/err")
}
rewinds() { grep -c '^rewind scope-wait --rationale ' "$T/wait.log"; }

wait_scope KOTO_STUB_OPEN=1
eq "a waiting run whose question is open: exit 3" "3" "$RC"
eq "a waiting run whose question is open: waiting= and session=, nothing else" "waiting=q1-aaaa/000000000001
session=scope-wait" "$STDOUT"
eq "a waiting run whose question is open: no rewind" "0" "$(rewinds)"
hasnt "a waiting run whose question is open: no koto init" "init " "$(cat "$T/wait.log")"

wait_scope
eq "a waiting run whose question is closed: continued=waiting first" "continued=waiting" "${STDOUT%%$'\n'*}"
eq "a waiting run whose question is closed: rewound once, to waiting_record" "1" "$(rewinds)"
has "a waiting run whose question is closed: attached as a live session" "--attach-live" "$(grep '^init ' "$T/wait.log")"
hasnt "a waiting run whose question is closed: the session is never replaced" "--replace-terminal" "$(cat "$T/wait.log")"
hasnt "a waiting run whose question is closed: no moved_to" "moved_to=" "$STDOUT"

# The issue it holds became a fault report nobody accepted while it waited: an
# open question is still what it waits on, and a closed one moves nothing.
WAIT_GH="$T/wait-gh"
(. "$REPO/scripts/lib/gh-issue-testlib.sh"
gh_issue_stand_in "$WAIT_GH"
gh_issue_report "$WAIT_GH" 9 1)
wait_scope KOTO_STUB_ISSUE=acme/widgets#9 PATH="$WAIT_GH:$PATH" KOTO_STUB_OPEN=1
eq "a waiting run on a fault report, its question open: exit 3" "3" "$RC"
wait_scope KOTO_STUB_ISSUE=acme/widgets#9 PATH="$WAIT_GH:$PATH"
eq "a waiting run on a fault report: exit 2" "2" "$RC"
has "a waiting run on a fault report: the next= line" "next=acme/widgets#9 is a fault report" "$STDOUT"
eq "a waiting run on a fault report: no rewind" "0" "$(rewinds)"
hasnt "a waiting run on a fault report: no koto init" "init " "$(cat "$T/wait.log")"
(. "$REPO/scripts/lib/gh-issue-testlib.sh"
gh_issue_report "$WAIT_GH" 9 0)
wait_scope KOTO_STUB_ISSUE=acme/widgets#9 PATH="$WAIT_GH:$PATH"
eq "a waiting run whose report was accepted: continued" "continued=waiting" "${STDOUT%%$'\n'*}"

# Whether the session holds an issue can't be read: that isn't "none", so
# nothing goes on, for a waiting run or any other.
wait_scope KOTO_STUB_ISSUE=unreadable
eq "a waiting run whose held issue can't be read: exit 2" "2" "$RC"
has "a waiting run whose held issue can't be read: the next= line says to run it again" "run /scope again" "$(printf '%s\n' "$STDOUT" | grep '^next=')"
eq "a waiting run whose held issue can't be read: no rewind" "0" "$(rewinds)"
hasnt "a waiting run whose held issue can't be read: no koto init" "init " "$(cat "$T/wait.log")"
wait_scope KOTO_STUB_ISSUE=unreadable KOTO_STUB_STATUS=missing
eq "a held issue that can't be read, no run waiting: exit 2" "2" "$RC"
hasnt "a held issue that can't be read, no run waiting: no koto init" "init " "$(cat "$T/wait.log")"

wait_scope KOTO_STUB_REWIND_RC=1
eq "a rewind koto refuses: exit 70" "70" "$RC"
eq "a rewind koto refuses: failed=waiting" "failed=waiting" "$STDOUT"
hasnt "a rewind koto refuses: no koto init" "init " "$(cat "$T/wait.log")"

wait_scope KOTO_STUB_STATUS=broken
eq "a status koto fails to read: exit 70, fail closed" "70" "$RC"
eq "a status koto fails to read: failed=waiting" "failed=waiting" "$STDOUT"
hasnt "a status koto fails to read: no koto init" "init " "$(cat "$T/wait.log")"

wait_scope KOTO_STUB_STATUS=noquestion
eq "done_waiting with no question in its result: exit 70" "70" "$RC"
eq "done_waiting with no question in its result: failed=waiting" "failed=waiting" "$STDOUT"

wait_scope KOTO_STUB_STATUS=missing
hasnt "no session: nothing about waiting is printed" "waiting" "$STDOUT"
eq "no session: no rewind" "0" "$(rewinds)"
has "no session: the open goes on to koto init" "init " "$(cat "$T/wait.log")"

# koto's no_local_copy means another directory holds a copy, which may be
# waiting on a question: the open refuses, and says so.
wait_scope KOTO_STUB_STATUS=unlocated
eq "a copy held under another directory: exit 70" "70" "$RC"
eq "a copy held under another directory: failed=waiting" "failed=waiting" "$STDOUT"
hasnt "a copy held under another directory: no koto init" "init " "$(cat "$T/wait.log")"
eq "a copy held under another directory: no rewind" "0" "$(rewinds)"
has "a copy held under another directory: stderr says where the copy is" "under another directory" "$STDERR"
has "a copy held under another directory: stderr says it may be waiting" "may be waiting on a question" "$STDERR"
has "a copy held under another directory: stderr names the read-only read" "koto --workspace <the directory scope-wait was started in> status scope-wait" "$STDERR"
has "a copy held under another directory: stderr leaves moving the run to a person" "a person's decision" "$STDERR"
# The refusal is text an agent acts on, so it offers one command, the read
# that changes nothing, and no other: every backticked span is that read (and
# there is at least one), nothing says import, `koto` appears only inside the
# read, and no word names a command that moves, copies, removes or rewinds.
ALLOWED_READ='`koto --workspace <the directory scope-wait was started in> status scope-wait`'
SPANS=$(grep -o '`[^`]*`' <<<"$STDERR")
if [ -z "$SPANS" ]; then
    bad "a copy held under another directory: stderr's only command is the read" "no backticked command in [$STDERR]"
elif grep -qvxF -- "$ALLOWED_READ" <<<"$SPANS"; then
    bad "a copy held under another directory: stderr's only command is the read" "$SPANS"
else
    ok "a copy held under another directory: stderr's only command is the read"
fi
if grep -qi 'import' <<<"$STDERR"; then
    bad "a copy held under another directory: stderr never says import" "$STDERR"
else
    ok "a copy held under another directory: stderr never says import"
fi
OUTSIDE_READ=${STDERR//"$ALLOWED_READ"/}
if grep -qi 'koto' <<<"$OUTSIDE_READ"; then
    bad "a copy held under another directory: koto appears only inside the read" "$OUTSIDE_READ"
else
    ok "a copy held under another directory: koto appears only inside the read"
fi
if grep -Eqiw 'mv|cp|rm|copy-to|rebind|resolve|rewind|cleanup|cancel|init|session' <<<"$OUTSIDE_READ"; then
    bad "a copy held under another directory: no command word outside the read" "$OUTSIDE_READ"
else
    ok "a copy held under another directory: no command word outside the read"
fi

wait_scope KOTO_STUB_STATUS=unlocated_other
eq "an unlocated session for another reason: exit 70" "70" "$RC"
eq "an unlocated session for another reason: failed=waiting" "failed=waiting" "$STDOUT"
hasnt "an unlocated session for another reason: no koto init" "init " "$(cat "$T/wait.log")"
has "an unlocated session for another reason: the failed-read message" "koto status scope-wait failed (exit 2)" "$STDERR"
hasnt "an unlocated session for another reason: not the other-directory message" "under another directory" "$STDERR"

wait_scope KOTO_STUB_STATUS=lookalike
eq "another code whose message names no_local_copy: exit 70" "70" "$RC"
has "another code whose message names no_local_copy: the failed-read message" "koto status scope-wait failed (exit 3)" "$STDERR"
hasnt "another code whose message names no_local_copy: read from the fields, not the text" "under another directory" "$STDERR"

# A topic whose scope-<topic> no session can have has nothing waiting, on a
# koto that answers not found and on one that refuses the name: koto init is
# what refuses it (tsukumogami/shirabe#2953). A letter outside ASCII passes
# the topic pattern on some hosts only: a host can have en_US.UTF-8 and still
# refuse it, as macOS does, so LETTER_PASSES asks the pattern itself. Refused, the
# open goes to koto init under the placeholder name for an invalid topic.
LETTER=$(printf 'caf\303\251')
LETTER_PASSES=""
if LC_ALL=en_US.UTF-8 bash -c '[[ $1 =~ ^[a-z0-9][a-z0-9-]*$ ]]' _ "$LETTER" 2>/dev/null; then LETTER_PASSES=1; fi
[ -n "$LETTER_PASSES" ] || echo "note: the topic pattern refuses a letter outside ASCII here, so its cases expect the placeholder name"
for status in absent guarded; do
    for case in "an over-long topic|$(printf '%0300d' 0)|C" "a letter outside ASCII|$LETTER|en_US.UTF-8"; do
        label="${case%%|*}, koto status $status"
        loc=${case##*|}
        WAIT_TOPIC=${case#*|}
        WAIT_TOPIC=${WAIT_TOPIC%|*}
        if [ "$WAIT_TOPIC" = "$LETTER" ] && [ -z "$LETTER_PASSES" ]; then
            # The placeholder is a name koto accepts, so no koto refuses it.
            [ "$status" = absent ] || continue
            wait_scope KOTO_STUB_STATUS="$status" LC_ALL="$loc"
            has "$label: refused by the pattern, so init gets the placeholder name" "init scope-invalid-topic " "$(cat "$T/wait.log")"
            hasnt "$label: refused by the pattern, so koto never sees the name" "scope-$LETTER" "$(cat "$T/wait.log")"
            continue
        fi
        wait_scope KOTO_STUB_STATUS="$status" LC_ALL="$loc"
        eq "$label: nothing about waiting is printed" "outcome=error
step=scope:refused" "$(printf '%s\n' "$STDOUT" | tail -n 2)"
        hasnt "$label: not failed=waiting" "failed=waiting" "$STDOUT"
        has "$label: the open goes on to koto init" "init scope-$WAIT_TOPIC " "$(cat "$T/wait.log")"
        hasnt "$label: koto status isn't asked" "status scope-" "$(cat "$T/wait.log")"
    done
done
WAIT_TOPIC=wait

EVAL_HITS=$(grep -n 'eval' "$OPEN" | grep -v '^[0-9]*:[[:space:]]*#')
if grep -q . <<<"$EVAL_HITS"; then
    bad "scope-open.sh uses eval" "$(grep -n eval "$OPEN")"
else
    ok "scope-open.sh has no eval"
fi

echo
echo "passed: $PASS   failed: $FAIL"
[ "$FAIL" -eq 0 ]
