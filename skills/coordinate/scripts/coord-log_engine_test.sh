#!/usr/bin/env bash
# coord-log_engine_test.sh -- the koto behaviour /coordinate's check states rely
# on, proven against a three-state skeleton template driven by real koto, and
# coord-log.sh and coord-verdict.sh exercised against the logs it writes.
#
# Proves: a default action's sealed token is captured and reaches the same
# state's command gate in one advance; a verdict routes by coord-verdict.sh's
# exit code; a verdict with no arm leaves the state blocked; a token sealed at
# one visit fails `check` after a later entry into the state; an edited hash,
# another session's seal, and an unsealed token fail; `seal --file` stores the
# bytes and `check --key` verifies them and refuses an edited value; `capture`
# and `run-facts` read engine-written captures; `koto next --to` leaves a
# directed_transition that `directed-since 0` reports; `provenance` passes for
# the template the session was created from, still passes after that template
# is rewritten in place, even with text that doesn't compile (the run advancing
# from the copy koto compiled at init),
# and fails for an edited copy elsewhere or once koto's compiled copy is gone;
# `live-session` finds the live run and drops it once it ends; `compat` prints
# the compat the run's record/meta keeps for its own fingerprint before the
# table's, so a run the table no longer lists still names it, keeps the
# table's verdict as its exit status, and reads the table alone for a run with
# no pair recorded or a pair for another structure.
#
# Needs koto and jq; skips itself (exit 87) without koto, which CI asserts first.
# Usage: bash skills/coordinate/scripts/coord-log_engine_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
REPO_ROOT=$(cd "$HERE/../../.." && pwd -P)
for bin in koto jq; do
    command -v "$bin" >/dev/null 2>&1 || suite_skip "$bin not on PATH -- the engine cases did not run"
done

T=$(mktemp -d "${TMPDIR:-/tmp}/coord-log-engine.XXXXXX") || exit 1
T=$(cd -P "$T" && pwd -P) || exit 1
ktg_on_exit 'case "$T" in */coord-log-engine.*) rm -rf "$T" ;; esac'
export HOME="$T/home"
mkdir -p "$HOME"
export GIT_CEILING_DIRECTORIES="$T"

PASS=0
FAIL=0
pass() { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }
eq() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1" "want [$2], got [$3]"; fi; }
. "$HERE/testdata/engine-why.sh"
why_on_fail fail

# koto refuses a --var value outside its allowlist (a '+' in this checkout's
# path, for one), so PLUGIN_ROOT points at a symlink to the repository.
ln -s "$REPO_ROOT" "$T/plugin"
PR="$T/plugin"
CL="$PR/skills/coordinate/scripts/coord-log.sh"
CV="$PR/skills/coordinate/scripts/coord-verdict.sh"

mkdir -p "$T/work"
cd "$T/work" && git init -q && git commit -q --allow-empty -m init 2>/dev/null

TPL="$T/skeleton.md"
cat > "$TPL" <<'TPLEOF'
---
name: coord-skeleton
version: "1.0"
description: a skeleton for coord-log_engine_test.sh
initial_state: record_find
variables:
  PLUGIN_ROOT:
    description: plugin root
    required: true
  TOKFILE:
    description: the file holding the token the action prints
    required: true
  SCOPE:
    description: scope kind
    default: roadmap
  ROADMAP:
    description: roadmap path
    default: docs/roadmaps/ROADMAP-demo.md
  DISCIPLINE:
    description: discipline
    default: ""
  HOST_REPO:
    description: host
    default: acme/widgets
states:
  record_find:
    default_action:
      command: 'bash "{{PLUGIN_ROOT}}/skills/coordinate/scripts/coord-log.sh" seal --session "{{SESSION_NAME}}" --state record_find --token "$(cat "{{TOKFILE}}")"'
      capture_stdout_as: RECORD_FIND
      fallback: tick again
    gates:
      verdict:
        type: command
        command: 'bash "{{PLUGIN_ROOT}}/skills/coordinate/scripts/coord-verdict.sh" --session "{{SESSION_NAME}}" --state record_find --capture "{{RECORD_FIND}}"'
        overridable: false
    transitions:
      - target: hold
        when:
          gates.verdict.exit_code: 10
      - target: done
        when:
          gates.verdict.exit_code: 11
  hold:
    accepts:
      go:
        type: enum
        values: [again, note, finish]
        required: true
    transitions:
      - target: record_find
        when:
          go: again
      - target: record
        when:
          go: note
      - target: done
        when:
          go: finish
  record:
    terminal: true
  done:
    terminal: true
---

## record_find

Find.

## hold

Hold.

## record

Record.

## done

Done.
TPLEOF

S=coordinate-demo-20260101T000000Z
LOG=
start() { # start <session> <template> <token>
    printf '%s' "$3" > "$T/tok.$1"
    koto init "$1" --template "$2" --var PLUGIN_ROOT="$PR" --var TOKFILE="$T/tok.$1" >/dev/null 2>"$T/init.err" || { cat "$T/init.err"; return 1; }
}
tick() { why_next "$@" --no-cleanup; }

echo "== capture reaches the gate in one advance =="
start "$S" "$TPL" "found 7" || { echo "FAIL: koto init"; exit 1; }
R=$(tick "$S")
eq "found routes to hold" hold "$(printf '%s' "$R" | jq -r .state)"
LOG="$(koto session dir "$S")/koto-$S.state.jsonl"
CAP1=$(bash "$CL" capture --session "$S" --name RECORD_FIND)
case "$CAP1" in "found 7 sealed:"*) pass "the capture is the sealed token" ;; *) fail "the capture is the sealed token" "$CAP1" ;; esac
bash "$CL" check --session "$S" --state record_find --sealed "$CAP1" && pass "check accepts the latest visit's seal" || fail "check accepts the latest visit's seal"
# The find seals a bare `found` now the run's session holds the record; a
# numbered token is the old GitHub record's, which run-facts refuses.
bash "$CL" run-facts --session "$S" >/dev/null 2>&1; eq "run-facts refuses a numbered find token" 1 $?
SF=coordinate-facts-20260101T000005Z
start "$SF" "$TPL" "found" && tick "$SF" >/dev/null
eq "run-facts reads the run's scope, name and repository, and no record number" '{"scope":"roadmap","name":"demo","repo":"acme/widgets"}' "$(bash "$CL" run-facts --session "$SF")"
case "$(bash "$CL" run-start --session "$S")" in 20*T*Z) pass "run-start is the header's created_at" ;; *) fail "run-start is the header's created_at" ;; esac

echo "== seal failures =="
case "$CAP1" in *0) FLIP=1 ;; *) FLIP=0 ;; esac
bash "$CV" --session "$S" --state record_find --capture "${CAP1%?}$FLIP" >/dev/null 2>&1; eq "an edited hash exits the non-routing code" 1 $?
bash "$CV" --session "$S" --state record_find --capture "found 7" >/dev/null 2>&1; eq "an unsealed token exits the non-routing code" 1 $?
bash "$CV" --session "$S" --state record_find --capture "found 8 ${CAP1#found 7 }" >/dev/null 2>&1; eq "a token edited under its seal exits the non-routing code" 1 $?
bash "$CV" --session "$S" --state hold --capture "$CAP1" >/dev/null 2>&1; eq "a seal from another state exits the non-routing code" 1 $?

echo "== a later visit supersedes the seal =="
printf 'found 9' > "$T/tok.$S"
R=$(tick "$S" --with-data '{"go":"again"}')
eq "found again returns to hold" hold "$(printf '%s' "$R" | jq -r .state)"
bash "$CL" check --session "$S" --state record_find --sealed "$CAP1" 2>/dev/null; eq "the first visit's seal is no longer valid" 1 $?
bash "$CL" check --session "$S" --state record_find --sealed "$CAP1" --any-visit && pass "--any-visit still accepts a real earlier visit" || fail "--any-visit still accepts a real earlier visit"
eq "capture reads the latest value" "found 9" "$(bash "$CL" capture --session "$S" --name RECORD_FIND | cut -d' ' -f1-2)"
eq "capture --for picks by the second word" "found 7" "$(bash "$CL" capture --session "$S" --name RECORD_FIND --for 7 | cut -d' ' -f1-2)"
bash "$CL" capture --session "$S" --name NOPE >/dev/null; eq "an absent capture exits 1" 1 $?
bash "$CL" capture --session "$S" --name RECORD_FIND --for 7 --state record_find >/dev/null 2>&1; eq "capture --state refuses a value a later entry superseded" 1 $?
bash "$CL" capture --session "$S" --name RECORD_FIND --for 7 --state record_find --any-visit >/dev/null && pass "capture --state --any-visit accepts a per-unit value from an earlier visit" || fail "capture --state --any-visit accepts a per-unit value from an earlier visit"
bash "$CL" capture --session "$S" --name RECORD_FIND --state record_find >/dev/null && pass "capture --state accepts the latest visit's value" || fail "capture --state accepts the latest visit's value"

echo "== an unrouted verdict blocks =="
printf 'bogus' > "$T/tok.$S"
R=$(tick "$S" --with-data '{"go":"again"}')
eq "an unknown verdict leaves the state blocked in record_find" record_find "$(printf '%s' "$R" | jq -r .state)"
printf 'none' > "$T/tok.$S"
R=$(tick "$S")
eq "a routed verdict on the next tick moves on" done "$(printf '%s' "$R" | jq -r .state)"

echo "== seal --file and check --key =="
S2=coordinate-demo-20260101T000001Z
start "$S2" "$TPL" "found 3" && tick "$S2" >/dev/null
printf '{"verdict":"durable"}' > "$T/v.json"
SEALF=$(bash "$CL" seal --session "$S2" --state record_find --file "$T/v.json" --key coord/v)
case "$SEALF" in sealed:*) pass "seal --file prints a bare seal" ;; *) fail "seal --file prints a bare seal" "$SEALF" ;; esac
eq "check --key prints the verified bytes" '{"verdict":"durable"}' "$(bash "$CL" check --session "$S2" --state record_find --sealed "$SEALF" --key coord/v)"
printf '{"verdict":"forged"}' > "$T/f.json"
koto context add "$S2" coord/v --from-file "$T/f.json" >/dev/null 2>&1
bash "$CL" check --session "$S2" --state record_find --sealed "$SEALF" --key coord/v >/dev/null 2>&1; eq "an edited context value fails its seal" 1 $?
bash "$CL" check --session "$S" --state record_find --sealed "$(bash "$CL" capture --session "$S2" --name RECORD_FIND)" --any-visit >/dev/null 2>&1; eq "another session's seal fails" 1 $?

echo "== directed transitions =="
bash "$CL" directed-since --session "$S2" --from 0 >/dev/null; eq "no directed transition yet" 0 $?
koto next "$S2" --to done --no-cleanup >/dev/null 2>&1
OUT=$(bash "$CL" directed-since --session "$S2" --from 0); rc=$?
eq "a --to is reported" 1 $rc
case "$OUT" in *"hold->done"*) pass "the report names the edge" ;; *) fail "the report names the edge" "$OUT" ;; esac

echo "== a directed transition that cites the run's own decision =="
# --cited passes over a --to the run's opener decided on its escalation
# target's word: a settled judgment recorded in this run, in the state it moved
# from, before the move, whose subject is `transition <the state it moved to>`,
# written by the harness that opened the run (the harness koto recorded when
# the anchor that holds the run opened), and whose basis is a question this run
# raised, which koto shows answered by its addressee's own harness (or by a
# verified person, when a person is the addressee) with `go on to <that
# state>`. Anything else is still reported, and the check without --cited
# reports every --to as before.
H_OPEN=cited-opener-0001 H_BOSS=cited-boss-00001 H_OTHER=cited-other-0001
anchor() { # anchor <harness> [dispatcher anchor]: an agent-session anchor's name
    if [ -n "${2:-}" ]; then KOTO_DISPATCHER_ANCHOR=$2 koto session anchor open --harness-session="$1" --source=startup
    else koto session anchor open --harness-session="$1" --source=startup; fi 2>/dev/null | sed -n 's/^anchor=//p'
}
A_BOSS=$(anchor "$H_BOSS")
A_OPEN=$(anchor "$H_OPEN" "$A_BOSS")
A_OTHER=$(anchor "$H_OTHER" "$A_BOSS")
[ -n "$A_BOSS" ] && [ -n "$A_OPEN" ] && [ -n "$A_OTHER" ] && pass "the boss, opener and other anchors open" \
    || fail "the boss, opener and other anchors open" "[$A_BOSS] [$A_OPEN] [$A_OTHER]"
opened() { # opened <session>: a run the opener's harness opened under its anchor
    CLAUDE_CODE_SESSION_ID=$H_OPEN KOTO_ANCHOR=$A_OPEN start "$1" "$TPL" "found 3" && tick "$1" >/dev/null
}
ask() { # ask <session> <harness> [recipient anchor]: the run raises its wedged question, to its dispatcher by default; prints its id
    CLAUDE_CODE_SESSION_ID=$2 koto decisions record "$1" --kind escalate --outcome escalated --subject question=wedged \
        --subject "text=Run $1 is wedged at hold. Go on to done, or stop the run?" --subject "recipient=anchor:${3:-$A_BOSS}" \
        --reason "the run refuses every step hold offers" 2>/dev/null | jq -r '.id // empty'
}
answer() { # answer <session> <question id> <text> <harness> [anchor]: an answer recorded in the boss's anchor, or <anchor>
    CLAUDE_CODE_SESSION_ID=$4 koto decisions answer "$1" "$2" --in "${5:-$A_BOSS}" --by session --text "$3" >/dev/null 2>&1
}
judge() { # judge <session> <target> <harness> [question id]: the transition decision, citing the question
    set -- "$@" ""
    CLAUDE_CODE_SESSION_ID=$3 koto decisions record "$1" --kind judgment --outcome settled --subject "what=transition $2" \
        --by session --reason "the escalation target answered: go on to $2" ${4:+--basis "$1:$4"} >/dev/null 2>&1
}
cited() { bash "$CL" directed-since --session "$1" --from 0 --cited >/dev/null 2>&1; }
# wedged <session> <answer text> <answering harness> <judging harness> [<target>]:
# the whole way forward, then the --to, to done by default.
wedged() {
    local q to=${5:-done}
    opened "$1" || return 1
    q=$(ask "$1" "$H_OPEN") && [ -n "$q" ] || return 1
    [ -z "$2" ] || answer "$1" "$q" "$2" "$3" || return 1
    judge "$1" "$to" "$4" "$q"
    koto next "$1" --to "$to" --no-cleanup >/dev/null 2>&1
}
SC=coordinate-cited-20260101T000010Z
wedged "$SC" "go on to done" "$H_BOSS" "$H_OPEN" || fail "the cited run is set up"
cited "$SC"; eq "a --to the opener decided on its target's answer is accepted" 0 $?
bash "$CL" directed-since --session "$SC" --from 0 >/dev/null 2>&1; eq "  ... and still reported without --cited" 1 $?
SH=coordinate-otherharness-20260101T000016Z
wedged "$SH" "go on to done" "$H_BOSS" "$H_OTHER" || fail "the other-harness run is set up"
cited "$SH"; eq "a decision another harness recorded in the run doesn't cite its --to" 1 $?
SN=coordinate-noopener-20260101T000017Z
CLAUDE_CODE_SESSION_ID=$H_OPEN start "$SN" "$TPL" "found 3" && tick "$SN" >/dev/null
QN=$(ask "$SN" "$H_OPEN"); answer "$SN" "$QN" "go on to done" "$H_BOSS"; judge "$SN" done "$H_OPEN" "$QN"
koto next "$SN" --to done --no-cleanup >/dev/null 2>&1
cited "$SN"; eq "a run with no opener's harness recorded refuses the --to" 1 $?
SM=coordinate-noharness-20260101T000018Z
wedged "$SM" "go on to done" "$H_BOSS" "" || fail "the no-harness run is set up"
cited "$SM"; eq "a decision with no harness behind it doesn't cite the --to" 1 $?
SQ=coordinate-unanswered-20260101T000019Z
wedged "$SQ" "" "" "$H_OPEN" || fail "the unanswered run is set up"
cited "$SQ"; eq "a decision citing a question nobody answered doesn't cite the --to" 1 $?
SB=coordinate-nobasis-20260101T000020Z
opened "$SB"; judge "$SB" done "$H_OPEN"
koto next "$SB" --to done --no-cleanup >/dev/null 2>&1
cited "$SB"; eq "a decision citing no question doesn't cite the --to" 1 $?
SA=coordinate-wronganswer-20260101T000021Z
wedged "$SA" "go on to record_find" "$H_BOSS" "$H_OPEN" || fail "the wrong-answer run is set up"
cited "$SA"; eq "an answer naming another state doesn't cite the --to" 1 $?
SS=coordinate-stopanswer-20260101T000022Z
wedged "$SS" "stop the run" "$H_BOSS" "$H_OPEN" || fail "the stop-answer run is set up"
cited "$SS"; eq "an answer to stop the run doesn't cite the --to" 1 $?
SF=coordinate-forgedanswer-20260101T000023Z
wedged "$SF" "go on to done" "$H_OTHER" "$H_OPEN" || fail "the forged-answer run is set up"
cited "$SF"; eq "an answer another harness wrote in the target's anchor doesn't cite the --to" 1 $?
# The addressee is the run's escalation target as koto links it: the opener
# addressing its own anchor and answering itself, or a sibling anchor under
# the same boss answering, approves nothing.
selfask() { # selfask <session> <addressee anchor> <answering harness>
    local q
    opened "$1" || return 1
    q=$(ask "$1" "$H_OPEN" "$2") && [ -n "$q" ] || return 1
    answer "$1" "$q" "go on to done" "$3" "$2" || return 1
    judge "$1" done "$H_OPEN" "$q"
    koto next "$1" --to done --no-cleanup >/dev/null 2>&1
}
SE=coordinate-selfanswer-20260101T000025Z
selfask "$SE" "$A_OPEN" "$H_OPEN" || fail "the self-answer run is set up"
cited "$SE"; eq "the opener's answer to its own question doesn't cite the --to" 1 $?
SG=coordinate-siblinganswer-20260101T000026Z
selfask "$SG" "$A_OTHER" "$H_OTHER" || fail "the sibling-answer run is set up"
cited "$SG"; eq "a sibling anchor's answer doesn't cite the --to" 1 $?
SY=coordinate-hyphenanswer-20260101T000027Z
wedged "$SY" "go on to done-now" "$H_BOSS" "$H_OPEN" || fail "the hyphen-answer run is set up"
cited "$SY"; eq "an answer naming a longer, hyphenated state doesn't cite the --to" 1 $?
# A state's name can be given with spaces for its underscores, the form a
# question's option has to take. Words after a name never count, since they can
# be the rest of a longer one: `record find` is record_find and never record.
n=0
said() { # said <state> <answer> <want: 0 cited, 1 not>
    n=$((n + 1))
    local s=coordinate-said$n-20260101T000030Z
    wedged "$s" "$2" "$H_BOSS" "$H_OPEN" "$1" || fail "the run answered \"$2\" is set up"
    eq "  ... which moved to $1" "hold->$1" "$(bash "$CL" directed-since --session "$s" --from 0 | cut -d' ' -f2)"
    cited "$s"; eq "the answer \"$2\" for a move to $1" "$3" $?
}
said record_find "go on to record find" 0
said record_find "Go on to record_find" 0
said record "go on to record" 0
said record "go on to record find" 1
said record "go on to record find now" 1
said record_find "go on to record find now" 1
said record_find "go on to record find please" 1
said record_find "go on to record_find now" 1
said record_find "go on to record find, now" 0
said done "go on to done, now" 0
said done "go on to done (skips hold)" 0
said done "go on to done now" 1
said done "go on to done - skips hold" 1
said record "go on to record _find" 1
said record "go on to record -find" 1
said record "go on to record .find" 1
said record "go on to record ~find" 1
said record $'go on to record\tfind' 1
said record $'go on to record\nfind' 1
said record "go on to record, please" 0
said record "go on to record (skips hold)" 0
# A person as the escalation target: the run raises its question to the owner
# with shirabe question raise, and the owner's answer, picked from the rendered
# prompt of a recorded harness session, is a verified person's answer.
. "$HERE/testdata/engine-questions.sh"
SP=coordinate-person-20260101T000024Z
if ! q_have; then
    echo "left out: the person's answer (no shirabe with the question commands: SHIRABE_BIN or target/release/shirabe)"
elif ! q_records; then
    fail "the harness records folder is made" "$(cat "$T/q.err")"
else
    ktg_on_exit 'case "$T" in */coord-log-engine.*) rm -rf "$T" ;; esac; [ -z "$Q_RECORDS" ] || rm -rf "$Q_RECORDS"'
    if opened "$SP" && q_session "$T/work" owner-desk \
        && CLAUDE_CODE_SESSION_ID=$H_OPEN q_raise "$T/work" "$SP" person:owner "The run is stuck. Should it go on without that step, or stop?" \
            wedged "go on to record find -- skips the step it is stuck at" "stop the run -- leaves it where it is" \
        && q_answer "$T/work" "$QI" "go on to record find" owner-desk; then
        judge "$SP" record_find "$H_OPEN" "${QI##*/}"
        koto next "$SP" --to record_find --no-cleanup >/dev/null 2>&1
        cited "$SP"; eq "a --to the opener decided on a person's verified answer is accepted" 0 $?
    else
        fail "the person's answer is set up" "$(cat "$T/q.err")"
    fi
fi
# Both ends of the label a session is told to offer: shirabe question raise
# takes it, and the plugin of the stuck run counts the answer that picks it.
# That plugin can be an older one. testdata/coord-log-0.72.0 is the first
# script that counts such an answer, a fixed copy nobody updates; every one up
# to 0.85.0 compares the answer in the same way. It counts the exact name and
# not the name with spaces, which is why coordinate.md has the exact name
# offered for a run that may be on one of them. It has no `.sh` ending because
# koto-minimum-consistency_test.sh and check-tool-diagnostic-discards.sh read
# every script with one: this copy names the koto minimum of its own release,
# and its discarded errors are that release's too.
OLDCL="$HERE/testdata/coord-log-0.72.0"
# A relayed answer is given with `question settle --owner-note`, which writes
# who said it behind the label; the readers count that as the label alone.
both_ends() { # both_ends <n> <label> <0: the older script counts the answer, 1: it doesn't> [relay note]
    local s=coordinate-ends$1-20260101T000031Z
    opened "$s" && q_attempt "$T/work" "$s" \
        && q_content "$T/ends.json" "The run is stuck. Should it go on without that step, or stop?" wedged "$2 -- The run can finish without the step." "stop the run -- The step matters more than the run." \
        && jq '.options |= [(.[0] | .next = "The session that opened the run moves it on, and the step is never done."),
                (.[1] | .next = "The run stays where it is, and its coordinator ends it.")]' "$T/ends.json" > "$T/ends-raise.json" \
        || { fail "the run offered \"$2\" is set up" "$(cat "$T/q.err")"; return; }
    (cd "$T/work" && CLAUDE_CODE_SESSION_ID=$H_OPEN "$SHIRABE_BIN" question raise --in "$s" --content "$T/ends-raise.json" \
        --attempt "$QA" --to "anchor:$A_BOSS" > "$T/ends-out.json" 2> "$T/q.err")
    eq "a stuck run's question that offers \"$2\" is raised" 0 $?
    QI=$(jq -r '.identity // empty' "$T/ends-out.json")
    [ -n "$QI" ] || { fail "  ... and has an identity" "$(cat "$T/ends-out.json" "$T/q.err")"; return; }
    if [ -n "${4:-}" ]; then
        (cd "$T/work" && CLAUDE_CODE_SESSION_ID=$H_BOSS "$SHIRABE_BIN" question settle "$QI" --in "$A_BOSS" --chosen "$2" \
            --reason "The person said which way the run goes." --owner-note "$4" > "$T/ends-settle.json" 2> "$T/q.err") \
            || { fail "  ... and is settled on a relayed word" "$(cat "$T/ends-settle.json" "$T/q.err")"; return; }
        eq "  ... and its answer is the label with the note behind it" "$2 (relayed, not the owner's answer: $4)" \
            "$(koto decisions history "$QI" 2>/dev/null | jq -r '.answer.text // empty')"
    else
        answer "$s" "${QI##*/}" "$2" "$H_BOSS" || { fail "  ... and is answered"; return; }
    fi
    judge "$s" record_find "$H_OPEN" "${QI##*/}"
    koto next "$s" --to record_find --no-cleanup >/dev/null 2>&1
    eq "  ... and the run moves" "hold->record_find" "$(bash "$CL" directed-since --session "$s" --from 0 | cut -d' ' -f2)"
    cited "$s"; eq "  ... and today's script counts the answer" 0 $?
    bash "$OLDCL" directed-since --session "$s" --from 0 --cited >/dev/null 2>&1
    eq "  ... and the older script gives $3 for it" "$3" $?
}
if ! q_have; then
    echo "left out: both ends of a stuck run's label (no shirabe with the question commands: SHIRABE_BIN or target/release/shirabe)"
else
    both_ends 1 "go on to record_find" 0
    both_ends 2 "go on to record find" 1
    both_ends 3 "go on to record_find" 0 "they said so in the chat"
    both_ends 4 "go on to record find" 1 "they said so in the chat"
fi
# The owner's own words count when they are typed in answer to the question and
# recorded as an option: koto then stores the option's label, whatever the
# reply said, and reads it verified. The owner's words given anywhere else
# close the question on the owner's intent, which is no answer, so a move made
# on them is refused.
owners() { # owners <session>: a stuck run's question that waits on the owner
    opened "$1" && CLAUDE_CODE_SESSION_ID=$H_OPEN q_raise "$T/work" "$1" person:owner "The run is stuck. Should it go on without that step, or stop?" \
        wedged "go on to record find -- skips the step it is stuck at" "stop the run -- leaves it where it is"
}
moved() { # moved <session>: the opener decides on the answer and moves the run
    judge "$1" record_find "$H_OPEN" "${QI##*/}"
    koto next "$1" --to record_find --no-cleanup >/dev/null 2>&1
    eq "  ... and the run moves" "hold->record_find" "$(bash "$CL" directed-since --session "$1" --from 0 | cut -d' ' -f2)"
}
if ! q_have; then
    echo "left out: the owner's words on a stuck run (no shirabe with the question commands: SHIRABE_BIN or target/release/shirabe)"
else
    ST=coordinate-typed-20260101T000032Z
    if ! q_types; then
        echo "left out: the owner's typed answer (this koto's decisions answer has no --typed)"
    elif ! q_records; then
        fail "the harness records folder is made for a typed answer" "$(cat "$T/q.err")"
    else
        ktg_on_exit 'case "$T" in */coord-log-engine.*) rm -rf "$T" ;; esac; [ -z "$Q_RECORDS" ] || rm -rf "$Q_RECORDS"'
        if owners "$ST" && q_session "$T/work" typed-desk \
            && q_type "$T/work" "$QI" "go on to record find" "yes, skip that step" typed-desk; then
            eq "an answer the owner typed is stored as the option's label, and reads verified" "answered|go on to record find|verified" \
                "$(koto decisions history "$QI" 2>/dev/null | jq -r '"\(.answer.outcome)|\(.answer.text)|\(.answer.reading)"')"
            moved "$ST"
            cited "$ST"; eq "  ... and a --to decided on it is accepted" 0 $?
        else
            fail "the owner's typed answer is set up" "$(cat "$T/q-answer.json" "$T/q.err" 2>/dev/null)"
        fi
    fi
    SI=coordinate-intent-20260101T000033Z
    if owners "$SI" && (cd "$T/work" && CLAUDE_CODE_SESSION_ID=$H_BOSS "$SHIRABE_BIN" question settle "$QI" --in "$A_BOSS" --on-intent \
        --words "go on to record find" --source-link msg-1 > "$T/intent.json" 2> "$T/q.err"); then
        eq "a close on the owner's intent leaves the question closed with no answer" "false|null|settled-on-intent" \
            "$(koto decisions history "$QI" 2>/dev/null | jq -r '"\(.open)|\(.answer)|\(.closed_by.kind)"')"
        moved "$SI"
        cited "$SI"; eq "  ... and a --to decided on it is refused, though the words are the label" 1 $?
    else
        fail "the close on the owner's intent is set up" "$(cat "$T/intent.json" "$T/q.err" 2>/dev/null)"
    fi
fi
# The same, answered through an app, in the form this koto prints and in the
# form of the koto release with koto#1286. An answer koto doesn't count on this
# machine leaves the question open, and the --to stays uncited.
. "$HERE/testdata/app-answer.sh"
if ! app_have; then
    echo "left out: the owner's answer given through an app (this koto's decisions answer has no --program)"
elif ! app_forms; then
    fail "the two forms of koto are made" "$APP_WHY"
else
    SAPP=coordinate-app-20260101T000025Z
    if opened "$SAPP" \
        && CLAUDE_CODE_SESSION_ID=$H_OPEN app_ask "$SAPP" "Run $SAPP is wedged at hold. Go on to done, or stop the run?" "go on to done" "stop the run" \
        && app_give "$SAPP" "go on to done"; then
        judge "$SAPP" done "$H_OPEN" "$AQ"
        koto next "$SAPP" --to done --no-cleanup >/dev/null 2>&1
        for form in released coming; do
            KOTO_BIN="$T/app-$form/koto" cited "$SAPP"
            eq "$form form: a --to the opener decided on a person's answer through an app is accepted" 0 $?
            # koto reopens a question whose answer it doesn't count, so a
            # stand-in serves the rest: the question still closed and answered,
            # the answer shown as not counted. Only target_said's own check of
            # `counted` can refuse that.
            mkdir -p "$T/app-closed"
            printf '#!/usr/bin/env bash\n[ "$*" = "decisions show %s %s" ] || exec %q "$@"\n%q "$@" | jq -c ".counted = false"\n' \
                "$SAPP" "$AA" "$T/app-$form/koto" "$T/app-$form/koto" > "$T/app-closed/koto"
            chmod +x "$T/app-closed/koto"
            if "$T/app-closed/koto" decisions show "$SAPP" "$AA" | jq -e '.reading == "program" and .counted == false' >/dev/null \
                && "$T/app-closed/koto" decisions history "$AQI" | jq -e '.open == false and .answer.outcome == "answered"' >/dev/null; then
                KOTO_BIN="$T/app-closed/koto" cited "$SAPP"
                eq "$form form: ... and refused when the answer isn't counted, though the question reads closed" 1 $?
            else
                fail "$form form: the stand-in shows an uncounted answer to a closed question" "$SAPP $AA"
            fi
            if app_uncount "$SAPP"; then
                KOTO_BIN="$T/app-$form/koto" cited "$SAPP"
                eq "$form form: ... and refused where koto doesn't count that answer" 1 $?
            else
                fail "$form form: koto stops counting the answer" "$APP_WHY"
            fi
            app_recount || fail "$form form: koto counts the answer again" "$APP_WHY"
        done
    else
        fail "the owner's answer through an app is set up" "$APP_WHY"
    fi
fi
SU=coordinate-uncited-20260101T000011Z
opened "$SU"
koto next "$SU" --to done --no-cleanup >/dev/null 2>&1
OUT=$(bash "$CL" directed-since --session "$SU" --from 0 --cited 2>/dev/null); rc=$?
eq "an uncited --to is refused" 1 $rc
case "$OUT" in *"hold->done"*) pass "  ... naming its edge" ;; *) fail "  ... naming its edge" "$OUT" ;; esac
SW=coordinate-wrongstate-20260101T000012Z
opened "$SW"
QW=$(ask "$SW" "$H_OPEN"); answer "$SW" "$QW" "go on to done" "$H_BOSS"; judge "$SW" record_find "$H_OPEN" "$QW"
koto next "$SW" --to done --no-cleanup >/dev/null 2>&1
cited "$SW"; eq "a decision naming another state doesn't cite the --to" 1 $?
SL=coordinate-late-20260101T000013Z
opened "$SL"
QL=$(ask "$SL" "$H_OPEN"); answer "$SL" "$QL" "go on to done" "$H_BOSS"
koto next "$SL" --to done --no-cleanup >/dev/null 2>&1
judge "$SL" done "$H_OPEN" "$QL"
cited "$SL"; eq "a decision recorded after the --to doesn't cite it" 1 $?
# The answer itself must be in before the move: a --to taken on a judgment whose
# question is still open is refused, and stays refused once the answer arrives.
SR=coordinate-lateanswer-20260101T000028Z
opened "$SR"
QR=$(ask "$SR" "$H_OPEN"); judge "$SR" done "$H_OPEN" "$QR"
koto next "$SR" --to done --no-cleanup >/dev/null 2>&1
cited "$SR"; eq "a --to taken before its question is answered is refused" 1 $?
answer "$SR" "$QR" "go on to done" "$H_BOSS" || fail "the late answer is recorded"
cited "$SR"; eq "  ... and stays refused once the answer arrives after the move" 1 $?
# The question belongs to the visit the move leaves: an answer from an earlier
# wedge at the same state approves nothing once the run has left and come back.
SV=coordinate-stalevisit-20260101T000029Z
opened "$SV"
QV=$(ask "$SV" "$H_OPEN"); answer "$SV" "$QV" "go on to done" "$H_BOSS"
tick "$SV" --with-data '{"go":"again"}' >/dev/null
eq "the stale-visit run is back at hold" hold "$(koto status "$SV" | jq -r '.current_state // .state // empty')"
judge "$SV" done "$H_OPEN" "$QV"
koto next "$SV" --to done --no-cleanup >/dev/null 2>&1
cited "$SV"; eq "an answer to a question raised on an earlier visit doesn't cite the --to" 1 $?
SO=coordinate-otherrun-20260101T000014Z
SX=coordinate-decider-20260101T000015Z
opened "$SO"; opened "$SX"
QX=$(ask "$SX" "$H_OPEN"); answer "$SX" "$QX" "go on to done" "$H_BOSS"; judge "$SX" done "$H_OPEN" "$QX"
koto next "$SO" --to done --no-cleanup >/dev/null 2>&1
cited "$SO"; eq "a decision recorded in another run doesn't cite this run's --to" 1 $?

echo "== provenance and live session =="
S3=coordinate-demo-20260101T000002Z
start "$S3" "$TPL" "found 1" && tick "$S3" >/dev/null
bash "$CL" provenance --session "$S3" --template "$TPL" && pass "provenance passes for the template the session came from" || fail "provenance passes for the template the session came from"
sed 's/^description: a skeleton/description: an edited skeleton/' "$TPL" > "$T/edited.md"
S4=coordinate-other-20260101T000003Z
start "$S4" "$T/edited.md" "found 1" && tick "$S4" >/dev/null
bash "$CL" provenance --session "$S4" --template "$TPL" 2>/dev/null; eq "provenance fails for an edited copy" 1 $?
# The template rewritten in place under a live run, as a plugin reinstall
# under the same version directory does: the run still passes, and still runs.
mkdir -p "$T/swap"
cp "$TPL" "$T/swap/coordinate.md"
S5=coordinate-swap-20260101T000004Z
start "$S5" "$T/swap/coordinate.md" "found 1" && tick "$S5" >/dev/null
cp "$T/edited.md" "$T/swap/coordinate.md"
bash "$CL" provenance --session "$S5" --template "$T/swap/coordinate.md" && pass "provenance passes after the template is rewritten in place" || fail "provenance passes after the template is rewritten in place"
bash "$CL" provenance --session "$S4" --template "$TPL" 2>/dev/null; eq "a session from an edited copy elsewhere still fails" 1 $?
# A rewrite koto can't even compile: provenance still passes, and the run
# advances through record_find again from the copy koto compiled at init.
printf 'not a template\n' > "$T/swap/coordinate.md"
bash "$CL" provenance --session "$S5" --template "$T/swap/coordinate.md" && pass "provenance passes when the rewritten template doesn't compile" || fail "provenance passes when the rewritten template doesn't compile"
BEFORE=$(bash "$CL" entry --session "$S5" --state record_find | cut -d' ' -f1)
tick "$S5" --with-data '{"go":"again"}' >/dev/null
AFTER=$(bash "$CL" entry --session "$S5" --state record_find | cut -d' ' -f1)
[ -n "$AFTER" ] && [ "$AFTER" -gt "${BEFORE:-0}" ] && pass "the run still advances after the rewrite" || fail "the run still advances after the rewrite" "record_find entry $BEFORE, then $AFTER"
eq "and returns to hold" hold "$(koto status "$S5" | jq -r '.current_state // .state // empty')"
eq "live-session finds the one live run" "$S3" "$(bash "$CL" live-session --scope-slug demo)"
tick "$S3" --with-data '{"go":"finish"}' >/dev/null
bash "$CL" live-session --scope-slug demo >/dev/null 2>&1; eq "no live run once it ends" 1 $?
# Last, since it breaks S5 for koto itself (and live-session with it): the
# compiled copy the run executes, removed.
RUN_COPY=$(jq -r 'select(.type == "workflow_initialized") | .payload.template_path' "$(koto session dir "$S5")/koto-$S5.state.jsonl")
rm -f "$RUN_COPY"
bash "$CL" provenance --session "$S5" --template "$T/swap/coordinate.md" 2>/dev/null; eq "provenance fails once koto's compiled copy is gone" 1 $?

echo "== compat: the run's recorded compat before the table's =="
# A compat table beside a template copy, naming the run's structure or not,
# and the run's record/meta holding a compat pair or not (shirabe#1333).
S6=coordinate-compat-20260101T000005Z
start "$S6" "$TPL" "found 1" && tick "$S6" >/dev/null
FP=$(bash "$PR/skills/coordinate/scripts/template-fingerprint.sh" "$(jq -r 'select(.type == "workflow_initialized") | .payload.template_path' "$(koto session dir "$S6")/koto-$S6.state.jsonl")")
[[ $FP =~ ^[0-9a-f]{64}$ ]] && pass "the run's fingerprint is read" || fail "the run's fingerprint is read" "$FP"
# 64 hex characters each, written out: run-tests.sh's PATH has no seq.
OTHER=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
GS=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
mkdir -p "$T/ct"
cp "$TPL" "$T/ct/coordinate.md"
table() { # table <compat> <fingerprints-json>: the compat table beside the copy
    jq -nc --argjson c "$1" --argjson f "$2" --arg g "$GS" '{compat: $c, fingerprints: $f, gate_scripts: $g}' > "$T/ct/coordinate.compat.json"
}
meta() { printf '%s' "$1" > "$T/meta.json"; koto context add "$S6" record/meta --from-file "$T/meta.json" >/dev/null; }
compat() { OUT=$(bash "$CL" compat --session "$S6" --template "$T/ct/coordinate.md" 2>/dev/null); RC=$?; }
table 3 "$(jq -nc --arg f "$FP" '{($f): 3}')"
compat; eq "a run with no record/meta, listed at the shipped compat: the table's compat, exit 0" "0 3 3 $FP" "$RC $OUT"
table 4 "$(jq -nc --arg f "$OTHER" '{($f): 4}')"
compat; eq "a run with no record/meta the table no longer lists reads compat -, exit 1, as before" "1 - 4 $FP" "$RC $OUT"
meta "$(jq -nc --arg f "$FP" '{scope: {kind: "roadmap", name: "compat"}, store: "session", written: "", pending: false}')"
compat; eq "a record/meta without the pair still reads the table" "1 - 4 $FP" "$RC $OUT"
meta "$(jq -nc --arg f "$FP" '{scope: {kind: "roadmap", name: "compat"}, store: "session", written: "", pending: false, template_compat: 3, template_fingerprint: $f}')"
compat; eq "a run the table no longer lists reports the compat its record/meta keeps, still exit 1" "1 3 4 $FP" "$RC $OUT"
table 3 "$(jq -nc --arg f "$FP" '{($f): 3}')"
compat; eq "the recorded compat agrees with a table that lists the run, exit 0" "0 3 3 $FP" "$RC $OUT"
table 4 "$(jq -nc --arg f "$OTHER" '{($f): 4}')"
meta "$(jq -nc --arg f "$OTHER" '{scope: {kind: "roadmap", name: "compat"}, store: "session", written: "", pending: false, template_compat: 2, template_fingerprint: $f}')"
compat; eq "a record/meta pair for another structure is ignored for the table's" "1 - 4 $FP" "$RC $OUT"
meta "$(jq -nc --arg f "$FP" '{scope: {kind: "roadmap", name: "compat"}, store: "session", written: "", pending: false, template_compat: "3", template_fingerprint: $f}')"
compat; eq "a recorded compat that isn't a whole number is ignored" "1 - 4 $FP" "$RC $OUT"

echo "== compat --fingerprint: the table's verdict with no session =="
# An import judges a source's template by its fingerprint before koto copies
# the run (shirabe#1941): the table's compat alone, as no session here holds
# a record/meta for it.
fpc() { OUT=$(bash "$CL" compat --fingerprint "$1" --template "$T/ct/coordinate.md" 2>/dev/null); RC=$?; }
table 4 "$(jq -nc --arg f "$OTHER" '{($f): 4}')"
fpc "$OTHER"; eq "a fingerprint listed at the shipped compat: exit 0" "0 4 4 $OTHER" "$RC $OUT"
fpc "$FP"; eq "a fingerprint the table doesn't list reads compat -, exit 1" "1 - 4 $FP" "$RC $OUT"
table 4 "$(jq -nc --arg f "$OTHER" '{($f): 3}')"
fpc "$OTHER"; eq "a fingerprint listed at another compat: that compat, exit 1" "1 3 4 $OTHER" "$RC $OUT"
printf 'not json' > "$T/ct/coordinate.compat.json"
fpc "$OTHER"; eq "an unreadable table exits 2 with nothing on stdout" "2 " "$RC $OUT"
fpc nothex; eq "a fingerprint that isn't one is a usage error" 64 "$RC"
OUT=$(bash "$CL" compat --fingerprint "$OTHER" --session "$S6" 2>/dev/null); eq "  ... and so is --fingerprint with --session" 64 $?

echo "== keys-before: what koto logs for an entry written, rewritten and carried (shirabe#2976) =="
# state-confirm.sh skips the entries this prints, so it has to hold on the log
# koto itself writes, and after a takeover: koto logs every key it carries as
# a write in the new run, at the time of the carry, which is before anything
# the new run does.
S7=coordinate-keys-20260101T000030Z S8=coordinate-keys-20260101T000031Z
start "$S7" "$TPL" "found 1" && tick "$S7" >/dev/null
entry() { printf '{"n":%d,"stamp":"2026-01-01T00:00:00Z","kind":"entry","text":"%s"}' "$2" "$3" | koto context add "$1" "record/entries/00000$2" >/dev/null; }
now() { date -u +%Y-%m-%dT%H:%M:%SZ; }
before() { bash "$CL" keys-before --session "$1" --prefix record/entries/ --before-time "$2" | tr '\n' ' '; }
entry "$S7" 1 one; entry "$S7" 2 two
sleep 1; AT=$(now)
eq "entries written before a time are printed" "record/entries/000001 record/entries/000002 " "$(before "$S7" "$AT")"
entry "$S7" 2 "two again"; entry "$S7" 3 three
eq "one rewritten or first written since isn't" "record/entries/000001 " "$(before "$S7" "$AT")"
printf 'found 1' > "$T/tok.$S8"
koto init "$S8" --template "$TPL" --var PLUGIN_ROOT="$PR" --var TOKFILE="$T/tok.$S8" --continues "$S7" --supersede --carry record/ >/dev/null 2>"$T/carry.err" \
    && pass "a run takes the first over, carrying its record" || fail "a run takes the first over, carrying its record" "$(cat "$T/carry.err")"
eq "  ... with its three entries" 3 "$(koto context list "$S8" --prefix record/entries/ | jq length)"
sleep 1; AT=$(now)
tick "$S8" >/dev/null
entry "$S8" 4 four
eq "every carried entry is before the new run's own events, and its new entry isn't" \
    "record/entries/000001 record/entries/000002 record/entries/000003 " "$(before "$S8" "$AT")"

echo
echo "coord-log engine: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
