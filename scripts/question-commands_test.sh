#!/usr/bin/env bash
# question-commands_test.sh -- `shirabe question raise`, `pending`, `render`,
# `answer` and `settle` against the real koto.
#
# The Rust suites (crates/shirabe/tests/question_*.rs) drive the commands
# against a koto stand-in. This one runs them against the koto on PATH, so
# what koto itself decides is exercised: the recipient a session's origin
# gives, the attempt basis, the twenty-question limit, and the checks koto
# makes of a question prompt before it records the owner's answer.
#
# An owner's answer here comes from a recorded harness session, never a live
# prompt: each case writes a record built from
# scripts/fixtures/question-commands/accepted.jsonl (a copy of koto's own
# fixture) with the rendered question put in it, the way the harness records
# a question-tool call and its reply. koto reads that record from
# .claude/projects/ in the account's home as the system's user database gives
# it, so the records go in a folder of their own there,
# shirabe-question-commands-test.*, removed at exit.
#
# Cases:
#   every `shirabe question` subcommand the procedure and the guide name
#     answers --help, and the procedure says "escalat" only in code
#   a decision question without an attempt is refused; with one, it is
#     raised to person:owner from a session nothing dispatched and to the
#     dispatcher from a dispatched one, and its packet is koto's
#   pending lists the dispatched session's question once at the dispatcher, not
#     solo's (another tree, which solo lists itself), and writes nothing
#   render prints the same bytes from another directory under env -i, and its
#     header is koto's prompt_header; a question renders the same bytes after
#     the session that raised it reached its terminal state
#   a stored question that says what it asks for (asks, matter, checks, unit)
#     renders as the same question without the keys, pending lists it with
#     them under declares, raise refuses content holding them with nothing
#     recorded, and an answered prompt for it reads verified
#   an answered prompt is recorded as the owner's, reads verified and is
#     listed under answered until a decision cites it
#   a session with only its anchor lists its own question, shows every part of
#     it, and the owner's pick there closes it: as their answer under a koto that
#     takes one in the session that asked, and otherwise as that session's word,
#     at the one refusal whose code, field and set of fields are checked here.
#     So does their Overturn or Confirm of a provisional decision there, which
#     ends the review; words quoted with settle --on-intent don't end it
#   each check koto makes of the prompt refuses with its own name, nothing
#     recorded, the question still open and no text of the record printed:
#     call, question-text, options, result, time, session, sidechain,
#     identity and call-position-reused
#   a free-text reply is recorded verbatim; render then refuses the answered
#     question (exit 8); a second answer from a new prompt, opened from the
#     first render, names the first in its basis; an identity no question has is refused
#     with decision_not_found
#   a pick from an earlier turn needs koto to report that it left nothing of
#     the question's records unread (`unread` in decisions history,
#     tsukumogami/koto#1245). Under a koto that prints no such field the pick
#     is refused, and the cases that record one run with an empty list added to
#     what the real koto prints; under a koto that prints an empty list they
#     run as they are. The output says which. Any other form fails
#   such a pick is recorded after a notice ended its turn; one the owner typed
#     something after is refused, printing it, and recorded with
#     --unrelated-through, the later words kept in koto context
#   a late pick never replaces an answer: one that is the answer already exits
#     0, and one over an answer given elsewhere is refused, printing it. The
#     step that refusal names works: a new prompt, answered in its own turn
#   koto takes no second pick on a question raised with options of its own;
#     answer refuses it first, and the step it names works: a new question
#     that says in plain words what was asked and what was answered
#   an answer the owner typed in a later turn (answer --typed) is recorded as
#     theirs, reads verified with the typed text stored, and pending stops
#     listing the question; from the opening turn it is refused (exit 9);
#     a reply to a message that didn't name the question's header is refused;
#     the owner's words (--words) reach koto and are stored.
#     Skipped, saying so, under a koto whose decisions answer has no --typed
#   what the owner typed about a unit the session holds (ruling) is recorded
#     as their settled decision on it, with the text and the turn; the same
#     turn is refused (exit 9) for a unit carried into a run that started
#     after it
#   every answer case installs harness records under a stand-in account home
#     (KOTO_TEST_ACCOUNT_HOME, read only by debug builds of koto and
#     shirabe); with release builds, under the real one only on a
#     GitHub-hosted Actions runner, and otherwise all of them are skipped,
#     saying so
#   settle refuses a coordinator on each ground reserved for the owner, and
#     refuses the run that took its place through koto's fence on the same
#     ones, as it does after a second takeover; the new run settles a
#     question with no such ground, and is refused on one a session of
#     another tree recorded. A raiser may close its question past a ground
#     its dispatcher passed it up on. An entry of a finished run whose name
#     passed to a new one is read under the name koto moved the run to: a
#     reserved ground there still refuses the settle, none lets it go ahead,
#     and a run koto doesn't list refuses it. A run that carried the one before it is
#     refused on that one's ground. A run that took over an anchor is told to
#     pass the question up in the anchor's name, which koto takes. For a
#     recipient typed as a session, koto refuses that run's own name, as it
#     refuses the name of an unrelated run
#   an anchor a question waits on reads live in pending while it is open and
#     stopped once it has closed, whether the question names it as a session,
#     as one raised with no --to by a session it dispatched does, or as an
#     anchor
#   an answer the owner gave through an app (koto's `--program`), to a question
#     whose options are in koto's own record: precedent lists it with its
#     reading and the app's name, pending lists it as unseen and answered and
#     the question no longer as open, render refuses the closed question
#     (exit 8), seen marks it and settle takes it as a basis. Where koto
#     doesn't count it on this machine, precedent leaves it out, seen and
#     settle refuse it, and the question is open again
#   an ask with a command is raised, stored, rendered, listed and read back
#     with it, in a code block whose fence is longer than any run of
#     backquotes in it; a command that breaks a check is refused naming the field,
#     nothing recorded; a stored key this version doesn't know is named and
#     the ask still rendered, and one that opens with must_ is not rendered,
#     with no command to withdraw it
#   a question raised again with --carries while the first is open: the output
#     says that both wait until the first is withdrawn, and the command it
#     prints, run as printed, withdraws the first, from the session that raised
#     both, from one that took it over, and, for a caller koto wouldn't take the
#     withdrawal from, in the raiser's name. A first question answered in
#     between isn't withdrawn, and the second command printed withdraws the new
#     one. Nothing is said for a first question that is closed already
#   a twenty-first question for the owner is refused by koto
#
# Usage: bash scripts/question-commands_test.sh
#   shirabe from SHIRABE_BIN, or PATH; a koto on PATH with the combined read, which shipped in 0.48.0; jq.
#   QUESTION_COMMANDS_REQUIRE_ALL=1 fails a run that can't run every case,
#   such as one with release builds on a developer's machine. It is set by
#   itself in GitHub Actions. Without it, the last line names the cases that
#   were skipped and why.
#
# Exit codes:
#   0 -- all cases that ran pass
#   1 -- one or more cases failed, a tool is missing, or a case was skipped
#        with QUESTION_COMMANDS_REQUIRE_ALL=1
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -uo pipefail
. "$(dirname "$0")/../scripts/lib/koto-test-guard.sh" || exit 1

# The suite stands in for an attended harness session: a run mode inherited
# from the session running it would refuse every answer before koto checks
# it. The unattended refusal itself is covered by crates/shirabe/tests.
unset KOTO_RUN_MODE CLAUDE_CODE_SESSION_ATTENDED CLAUDE_CONFIG_DIR

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$SCRIPT_DIR/.." && pwd)
FIXTURE="$REPO/scripts/fixtures/question-commands/accepted.jsonl"

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }
[ "${GITHUB_ACTIONS:-}" = true ] && QUESTION_COMMANDS_REQUIRE_ALL=1
SKIPPED=""
# not_run <cases> <why>: cases this run can't run, named in its last line.
not_run() {
    if [ "${QUESTION_COMMANDS_REQUIRE_ALL:-}" = 1 ]; then
        fail "$1 can't run, and QUESTION_COMMANDS_REQUIRE_ALL=1 asks for them: $2"
    fi
    SKIPPED="$SKIPPED; skipped $1: $2"
}
finish() {
    echo
    echo "question-commands_test.sh: $PASS_COUNT passed, $FAIL_COUNT failed$SKIPPED"
    [ "$FAIL_COUNT" -eq 0 ]
    exit $?
}

# SHIRABE_BIN first, as the coordinate scripts read it, so a host with an
# older shirabe installed on PATH still tests the build it was handed.
SHIRABE=${SHIRABE_BIN:-}
[ -n "$SHIRABE" ] || SHIRABE=$(command -v shirabe) || SHIRABE=
if [ -z "$SHIRABE" ] || [ ! -x "$SHIRABE" ]; then
    fail "no shirabe in SHIRABE_BIN (or on PATH); build one first (cargo build --release)"
    finish
fi
for tool in koto jq; do
    command -v "$tool" >/dev/null 2>&1 || { fail "$tool is not on PATH"; finish; }
done

T=$(mktemp -d "${TMPDIR:-/tmp}/question-commands-test.XXXXXX") || { fail "mktemp failed"; finish; }
# Kept answers go under the run's own state directory, never the account's.
export XDG_STATE_HOME="$T/state"
# Harness records go under a stand-in account home in the run's directory,
# never the real ~/.claude/projects, which other tools read:
# scripts/lib/test-account-home.sh decides where they may go, and every case
# that needs one is skipped, saying so, when there is nowhere.
. "$REPO/scripts/lib/test-account-home.sh"
records_home_choose "$T" "$(command -v koto)" "$SHIRABE"
case $? in
    0) ;;
    1) fail "$RECORDS_WHY" ;;
    *) fail "$RECORDS_WHY"; finish ;;
esac
if [ -z "$RECORDS_HOME" ]; then
    not_run "the answer and typed-answer cases" \
        "they need a harness record, which takes debug builds of koto and shirabe or a GitHub-hosted runner"
    if [ "${QUESTION_COMMANDS_REQUIRE_ALL:-}" = 1 ]; then
        rm -rf "$T"
        finish
    fi
fi
cleanup() {
    [ -n "${T:-}" ] && rm -rf "$T"
    [ -n "$RECORDS" ] && rm -rf "$RECORDS"
    return 0
}
ktg_on_exit cleanup

# --- documents name only subcommands that exist -----------------------------

docs_ok=1
for doc in references/question-procedure.md docs/guides/question-commands.md; do
    for sub in $(grep -o 'shirabe question [a-z-]*' "$REPO/$doc" | awk '{print $3}' | sort -u); do
        if ! "$SHIRABE" question "$sub" --help >/dev/null 2>&1; then
            fail "$doc names \`shirabe question $sub\`, which answers --help with an error"
            docs_ok=0
        fi
    done
done
[ "$docs_ok" -eq 1 ] && pass "every shirabe question subcommand the procedure and the guide name answers --help"

if sed 's/`[^`]*`//g' "$REPO/references/question-procedure.md" | grep -qi 'escalat'; then
    fail "references/question-procedure.md says escalat outside a code span"
else
    pass "the procedure says escalat only inside code"
fi

# --- sessions ----------------------------------------------------------------

cd "$T" || { fail "cd $T"; finish; }
cat > "$T/two.md" <<'EOF'
---
name: two
version: "1.0"
initial_state: work
states:
  work:
    accepts:
      done:
        type: enum
        values: [yes]
        required: true
    transitions:
      - target: end
        when:
          done: yes
  end:
    terminal: true
---

## work

Do the work.

## end

Done.
EOF
for s in manager solo many late; do
    koto init "$s" --template "$T/two.md" >/dev/null 2>"$T/init.err" || { fail "koto init $s: $(cat "$T/init.err")"; finish; }
done
koto init worker --template "$T/two.md" --dispatched-by manager >/dev/null 2>"$T/init.err" \
    || { fail "koto init worker: $(cat "$T/init.err")"; finish; }

# content <file> <label> [question]
content() {
    jq -n --arg label "$2" --arg q "${3:-Which store should the build cache use?}" '{
        context: "The build cache is lost on every runner restart, so each run fills it again.",
        problem: "Two stores fit, and they differ in what an operator has to run.",
        question: $q,
        options: [
            {label: "SQLite", reason: "One file beside the runner, no server to run.", next: "I move the cache to a file today."},
            {label: "Postgres", reason: "Shared across runners, but a server to keep up.", next: "I set up the server and move the cache to it."}
        ],
        ground: "Picking a server changes what the team operates.",
        waiting: ["issue-12"],
        label: $label
    }' > "$1"
}

# attempt <session> -> the undecided attempt's id
attempt() {
    koto decisions record "$1" --kind judgment --outcome settled \
        --subject what="which store" --subject result=undecided --by session 2>"$T/att.err" \
        | jq -r '.id // .decision.id // empty'
}

# raise <session> <content file> [more args...] -> output in $T/raise.out, exit in $RC
raise() {
    local s=$1 c=$2
    shift 2
    "$SHIRABE" question raise --in "$s" --content "$c" "$@" >"$T/raise.out" 2>"$T/raise.err"
    RC=$?
}

# --- raise -------------------------------------------------------------------

content "$T/c1.json" "build cache store"
raise solo "$T/c1.json"
if [ "$RC" -eq 1 ] && jq -e '.error.code' "$T/raise.out" >/dev/null 2>&1; then
    pass "a decision question without an attempt is refused before koto records it (exit 1)"
else
    fail "raise without --attempt exited $RC: $(cat "$T/raise.out" "$T/raise.err")"
fi

A_SOLO=$(attempt solo)
[ -n "$A_SOLO" ] || { fail "koto decisions record printed no id: $(cat "$T/att.err")"; finish; }
raise solo "$T/c1.json" --attempt "$A_SOLO"
Q_SOLO=$(jq -r '.identity // empty' "$T/raise.out" 2>/dev/null)
if [ "$RC" -eq 0 ] && [ "$(jq -r '.recipient' "$T/raise.out")" = "person:owner" ]; then
    pass "a session nothing dispatched raises to person:owner ($Q_SOLO)"
else
    fail "raise in solo exited $RC: $(cat "$T/raise.out" "$T/raise.err")"
    finish
fi
SOLO_ID=$(jq -r '.id' "$T/raise.out")
SOLO_HEADER=$(jq -r '.prompt_header' "$T/raise.out")
SHOW_PACKET=$(koto decisions show solo "$SOLO_ID" 2>/dev/null | jq -r '.decision.subject.packet // .packet // empty')
if [ -n "$SHOW_PACKET" ] && [ "$SHOW_PACKET" = "$(jq -r '.packet' "$T/raise.out")" ]; then
    pass "the packet raise prints is the one koto holds"
else
    fail "raise printed packet $(jq -r '.packet' "$T/raise.out"), koto shows [$SHOW_PACKET]"
fi

content "$T/c2.json" "worker store"
A_WORKER=$(attempt worker)
raise worker "$T/c2.json" --attempt "$A_WORKER"
Q_WORKER=$(jq -r '.identity // empty' "$T/raise.out" 2>/dev/null)
if [ "$RC" -eq 0 ] && [ "$(jq -r '.recipient' "$T/raise.out")" = "session:manager" ]; then
    pass "a dispatched session raises to its dispatcher (session:manager)"
else
    fail "raise in worker exited $RC: $(cat "$T/raise.out" "$T/raise.err")"
fi

# --- pending -----------------------------------------------------------------

before=$(koto decisions list manager --format v1 2>/dev/null) || before=
"$SHIRABE" question pending --in manager >"$T/pending.out" 2>"$T/pending.err"
RC=$?
after=$(koto decisions list manager --format v1 2>/dev/null)
n_worker=$(jq --arg q "$Q_WORKER" '[.questions[], .held[] | select(.identity == $q)] | length' "$T/pending.out" 2>/dev/null)
n_solo=$(jq --arg q "$Q_SOLO" '[.questions[], .held[] | select(.identity == $q)] | length' "$T/pending.out" 2>/dev/null)
"$SHIRABE" question pending --in solo >"$T/pending-solo.out" 2>>"$T/pending.err"
n_own=$(jq --arg q "$Q_SOLO" '[.questions[], .held[] | select(.identity == $q)] | length' "$T/pending-solo.out" 2>/dev/null)
# koto's combined read lists one session's tree: solo is another tree, so
# the dispatcher doesn't list solo's question, and solo lists it itself.
if [ "$RC" -eq 0 ] && [ "$n_worker" = 1 ] && [ "$n_solo" = 0 ] && [ "$n_own" = 1 ]; then
    pass "pending at the dispatcher lists the worker's question once and not solo's, which solo lists"
else
    fail "pending exited $RC, worker $n_worker, solo at manager $n_solo, solo at solo $n_own: $(cat "$T/pending.out" "$T/pending-solo.out" "$T/pending.err")"
fi
if [ -n "$before" ] && [ "$before" = "$after" ]; then
    pass "pending recorded nothing in the session it read from"
else
    fail "pending left a decision in manager"
fi

# --- render ------------------------------------------------------------------

"$SHIRABE" question render "$Q_SOLO" >"$T/render1.out" 2>"$T/render.err"
RC=$?
(cd / && env -i PATH="$PATH" HOME="$HOME" "$SHIRABE" question render "$Q_SOLO" >"$T/render2.out" 2>/dev/null)
if [ "$RC" -eq 0 ] && cmp -s "$T/render1.out" "$T/render2.out"; then
    pass "render prints the same bytes from another directory under env -i"
else
    fail "render exited $RC or differed: $(cat "$T/render.err"; diff "$T/render1.out" "$T/render2.out" | head -5)"
fi
if [ "$(jq -r '.prompts[0].questions[0].header' "$T/render1.out")" = "$SOLO_HEADER" ]; then
    pass "the rendered header is koto's prompt_header ($SOLO_HEADER)"
else
    fail "rendered header $(jq -r '.prompts[0].questions[0].header' "$T/render1.out"), koto's $SOLO_HEADER"
fi

# A question that says what it asks for. raise writes none of those keys, so
# koto is handed the stored bytes directly, made from solo's.
KEYS='"asks":"merge","matter":{"kind":"denied-step","states":"The host refused it.","refusal":"merge denied"},"checks":"read","unit":"cache-store"'
koto init keyed --template "$T/two.md" >/dev/null 2>"$T/init.err" || fail "koto init keyed: $(cat "$T/init.err")"
koto decisions content read "$Q_SOLO" >"$T/plain.bytes" 2>"$T/keyed.err"
{ printf '%s' "$(sed 's/}$//' "$T/plain.bytes")"; printf ',%s}' "$KEYS"; } >"$T/keyed.bytes"
K_HASH=$( (sha256sum "$T/keyed.bytes" 2>/dev/null || shasum -a 256 "$T/keyed.bytes") | cut -d' ' -f1)
K_ID=$(koto decisions record keyed --kind escalate --outcome escalated --subject question=q \
    --subject text="$(jq -r '.ask' "$T/keyed.bytes")" --subject recipient=person:owner \
    --subject label="$(jq -r '.label' "$T/keyed.bytes")" --subject need=decision \
    --subject packet="sha256:$K_HASH" --basis "keyed:$(attempt keyed)" --by session \
    2>>"$T/keyed.err" | tee -a "$T/keyed.err" | jq -r '.id // empty')
Q_KEYED=$(koto decisions content write --file "$T/keyed.bytes" keyed "$K_ID" \
    2>>"$T/keyed.err" | tee -a "$T/keyed.err" | jq -r '.question // empty')
"$SHIRABE" question render "$Q_KEYED" >"$T/keyed.out" 2>>"$T/keyed.err"
RC=$?
"$SHIRABE" question pending --in keyed >"$T/keyed-pending.out" 2>>"$T/keyed.err"
if [ "$RC" -eq 0 ] && [ -n "$Q_KEYED" ] \
    && [ "$(jq -c '.prompts[0].questions[0] | del(.header)' "$T/keyed.out")" = "$(jq -c '.prompts[0].questions[0] | del(.header)' "$T/render1.out")" ]; then
    pass "a question that says what it asks for renders as the same question without the keys"
else
    fail "render of a question with the keys exited $RC: $(cat "$T/keyed.out" "$T/keyed.err")"
fi
if [ "$(jq -cS --arg q "$Q_KEYED" '.questions[] | select(.identity == $q) | .declares' "$T/keyed-pending.out")" = "$(printf '{%s}' "$KEYS" | jq -cS .)" ]; then
    pass "pending lists it with what it asks for"
else
    fail "pending does not show the keys: $(cat "$T/keyed-pending.out" "$T/keyed.err")"
fi
before=$(koto decisions list keyed --format v1 2>/dev/null) || before=
jq --argjson k "{$KEYS}" '. + $k' "$T/c1.json" >"$T/keyed-in.json"
raise keyed "$T/keyed-in.json"
if [ "$RC" -eq 1 ] && jq -e '.error.message | contains("`asks`")' "$T/raise.out" >/dev/null 2>&1 \
    && [ -n "$before" ] && [ "$before" = "$(koto decisions list keyed --format v1 2>/dev/null)" ]; then
    pass "raise refuses content holding those keys and records nothing"
else
    fail "raise of content with the keys exited $RC: $(cat "$T/raise.out" "$T/raise.err")"
fi

# A question renders to the same bytes after the session that raised it has
# reached its terminal state.
koto init ender --template "$T/two.md" >/dev/null 2>"$T/init.err" || fail "koto init ender: $(cat "$T/init.err")"
content "$T/end.json" "ended raiser store" "Which store, once the raiser has ended?"
raise ender "$T/end.json" --attempt "$(attempt ender)" --to session:manager
Q_END=$(jq -r '.identity // empty' "$T/raise.out" 2>/dev/null)
"$SHIRABE" question render "$Q_END" >"$T/end1.out" 2>"$T/end.err"
RC1=$?
koto next ender --with-data '{"done":"yes"}' --no-cleanup >"$T/end-next.out" 2>&1
END_STATE=$(koto status ender 2>/dev/null | jq -r '.current_state // empty')
"$SHIRABE" question render "$Q_END" >"$T/end2.out" 2>>"$T/end.err"
RC2=$?
if [ -n "$Q_END" ] && [ "$RC1" -eq 0 ] && [ "$RC2" -eq 0 ] && [ "$END_STATE" = end ] \
    && cmp -s "$T/end1.out" "$T/end2.out"; then
    pass "render prints the same bytes after the raising session has ended"
else
    END_ERR=$(cat "$T/raise.err" "$T/end.err" "$T/end-next.out")
    fail "render after the raiser ended: raise $Q_END, exits $RC1/$RC2, state [$END_STATE]: ${END_ERR:0:600}"
fi

# --- answer ------------------------------------------------------------------

harness_id() {
    od -An -N16 -tx1 /dev/urandom | tr -d ' \n' \
        | sed 's/^\(........\)\(....\)\(....\)\(....\)\(............\)$/\1-\2-\3-\4-\5/'
}

# record <render file> <harness id> <label picked> <mutation> [other]
# Mutations: none; text (the question text one sentence longer); label (an
# option label changed); reply (a reply not from the user); time (the call made
# long before the question was raised); session (the record's lines name the
# harness session given as [other]); sidechain (the call in a subagent's
# conversation); header (the call shows [other], another question's header).
record() {
    local now
    now=$(date -u +%Y-%m-%dT%H:%M:%S.000Z)
    [ "$4" = time ] && now="2020-01-01T00:00:00.000Z"
    jq -c --slurpfile r "$1" --arg h "$2" --arg pick "$3" --arg mut "$4" --arg now "$now" \
        --arg other "${5:-}" '
        ($r[0].prompts[0].questions) as $qs
        | (if $mut == "text" then ($qs | .[0].question += " Edited.")
           elif $mut == "label" then ($qs | .[0].options[0].label += " (Recommended)")
           elif $mut == "header" then ($qs | .[0].header = $other)
           else $qs end) as $shown
        | if .type == "assistant" then
              .message.content[0].input.questions = $shown
              | .wireToolInputs["toolu_ZQXMARKERcall000000000001"].questions = $shown
          else
              .toolUseResult.questions = $shown
              | .toolUseResult.answers = {($shown[0].question): $pick}
              | (if $mut == "reply" then .permissionDecision.source = "rule" else . end)
          end
        | (if $mut == "sidechain" then .isSidechain = true else . end)
        | .timestamp = $now
        | (if $mut == "session" then .session_id = $other | .sessionId = $other
           else .session_id = $h | .sessionId = $h end)' "$FIXTURE" > "$RECORDS/$2.jsonl"
}

# Where shirabe alone is a debug build, only it can read a record under the
# stand-in home. The case below still runs: a koto that takes no answer in the
# session that asked says so before it looks for a record.
ASKER_HOME=$RECORDS_HOME
if [ -z "$ASKER_HOME" ] && _records_reads_test_home "$SHIRABE"; then
    ASKER_HOME=$KOTO_TEST_ACCOUNT_HOME
fi
if [ -n "$ASKER_HOME" ]; then
RECORDS_HOME=$ASKER_HOME records_dir_make shirabe-question-commands-test || { fail "$RECORDS_WHY"; finish; }

# A harness session that drives no workflow raises in its anchor, which is
# also where it would record the answer. The person runs the pass right there:
# the prompt shows every part of the question, and their pick closes it. A koto
# that takes no answer in the session that asked refuses the pick, which then
# closes the question as the session's word for it; one that takes it records
# the owner's answer. Either is a pass, and the output says which it was.
AH=$(harness_id)
as_asker() { CLAUDE_CODE_SESSION_ID="$AH" "$SHIRABE" question "$@"; }
# entries <session>: a checksum of the session's decisions, to see one added.
entries() { koto decisions list "$1" --format v1 2>/dev/null | cksum; }
# raise_here <file> <label> -> $Q_AO, raised in the anchor of $AH.
raise_here() {
    content "$1" "$2" "Which store, $2?"
    AA=$(as_asker attempt --what "which store" --result undecided 2>"$T/ao.err" | jq -r '.id // empty')
    as_asker raise --content "$1" --attempt "$AA" >"$T/ao-raise.out" 2>>"$T/ao.err"
    Q_AO=$(jq -r '.identity // empty' "$T/ao-raise.out")
}
# The same on the review of a provisional decision: the owner's pick ends it,
# and quoted words don't.
# reviewed_here <what> -> $PD, a decision of $AH's anchor, and $Q_AO, its
# review question.
reviewed_here() {
    PD=$(KOTO_RUN_MODE=unattended as_asker attempt --what "$1" --result provisional --undo cheap \
        --undo-reason "a rename touches one migration" --chosen cache_entries 2>"$T/ao.err" | jq -r '.id // empty')
    PD="anchor-$AH:${PD##*:}"
    as_asker provisional --review "$PD" >"$T/ao-raise.out" 2>>"$T/ao.err"
    Q_AO=$(jq -r '.identity // empty' "$T/ao-raise.out")
}
# awaiting_here: whether the awaiting listing holds $PD.
awaiting_here() { as_asker provisional --awaiting-review 2>>"$T/ao.err" | jq --arg e "$PD" '[.decisions[] | select(.entry == $e)] | length'; }
# reviews_here <answer|settled-on-intent>: the review cases, given the entry
# this koto closes the question with when the owner picks in the session that
# asked: their checked answer, or that session's word for it, after which koto
# itself goes on calling the decision awaiting. `counted` is true on either, so
# the entry's name is what tells them apart.
reviews_here() {
    local by=$1 state=reviewed pick before again
    [ "$by" = answer ] || state="reviewed on the owner's intent"
    for pick in Overturn Confirm; do
        AH=$(harness_id)
        reviewed_here "table name, $pick"
        before=$(awaiting_here)
        as_asker render "$Q_AO" >"$T/ao.render" 2>>"$T/ao.err"
        sleep 1
        record "$T/ao.render" "$AH" "$pick" none
        as_asker answer "$Q_AO" >"$T/ao.out" 2>>"$T/ao.err"
        RC=$?
        koto decisions history "$Q_AO" >"$T/ao.history" 2>>"$T/ao.err"
        as_asker provisional >"$T/ao.pv" 2>>"$T/ao.err"
        as_asker provisional --review "$PD" >"$T/ao.again" 2>>"$T/ao.err"
        again=$?
        if [ "$RC" -eq 0 ] && [ "$before" = 1 ] && [ "$(awaiting_here)" = 0 ] && [ "$again" -eq 1 ] \
            && jq -e --arg by "$by" 'if $by == "answer" then .reading == "verified" else .relayed == true end' "$T/ao.out" >/dev/null \
            && jq -e --arg by "$by" '.open == false and [.entries[] | select(.counted == true) | .entry] == [$by]' "$T/ao.history" >/dev/null \
            && jq -e --arg e "$PD" --arg state "$state" --arg pick "$pick" '.decisions[] | select(.entry == $e)
                | .overturned == ($pick == "Overturn") and .review_state == $state and .owner_said == $pick' "$T/ao.pv" >/dev/null; then
            pass "the owner's $pick in the session that asked ends the review and is not asked for again"
        else
            fail "a review answered $pick in the session that asked, exits $RC/$again, awaiting $before: $(cat "$T/ao.out" "$T/ao.err" "$T/ao.again"; jq -c . "$T/ao.history" "$T/ao.pv")"
        fi
    done
    reviewed_here "index name"
    as_asker settle "$Q_AO" --on-intent --words Confirm \
        --source-link "prompt:$AH/toolu_ZQXMARKERcall000000000001/1" >"$T/ao.out" 2>>"$T/ao.err"
    RC=$?
    if [ "$RC" -eq 0 ] && [ "$(koto decisions history "$Q_AO" | jq -r '.open')" = false ] && [ "$(awaiting_here)" = 1 ]; then
        pass "words quoted with settle --on-intent close the review question and leave the decision awaiting review"
    else
        fail "settle --on-intent of a review, exit $RC, awaiting $(awaiting_here): $(cat "$T/ao.out" "$T/ao.err")"
    fi
}
raise_here "$T/anchor-only.json" "case anchor only"
if [ -n "$Q_AO" ] && [ "$(jq -r '.recorded_in' "$T/ao-raise.out")" = "anchor-$AH" ]; then
    pass "a session that drives no workflow raises its question in its anchor"
else
    fail "raise with only an anchor: $(cat "$T/ao-raise.out" "$T/ao.err")"
fi
as_asker pending >"$T/ao.pending" 2>>"$T/ao.err"
as_asker render --person owner >"$T/ao.render" 2>>"$T/ao.err"
if jq -e --arg q "$Q_AO" '[.questions[] | select(.identity == $q)] | length == 1' "$T/ao.pending" >/dev/null \
    && jq -e --arg q "$Q_AO" --slurpfile c "$T/anchor-only.json" '
        $c[0] as $c | (.prompts | length == 1) and (.prompts[0] | .identities == [$q]
        and (.message | contains($c.label) and contains($c.waiting[0]) and contains($c.ground)
             and (contains("Not recorded") | not))
        and (.questions[0].question | contains($c.context) and contains($c.problem) and contains($c.question))
        and ([.questions[0].options[].label] == [$c.options[].label])
        and ([.questions[0].options, $c.options] | transpose | all(.[1] as $o | .[0].description
             | contains($o.reason) and contains("What happens next: " + $o.next))))' "$T/ao.render" >/dev/null; then
    pass "the session that asked lists its question and shows every part of it"
else
    fail "pending and render in the session that asked: $(cat "$T/ao.pending" "$T/ao.render" "$T/ao.err")"
fi
sleep 1
record "$T/ao.render" "$AH" "SQLite" none
# koto's own answer first, which writes nothing when it is a refusal, to say
# which of the two this koto gives.
before=$(entries "anchor-$AH")
CLAUDE_CODE_SESSION_ID="$AH" koto decisions answer "anchor-$AH" "${Q_AO##*/}" --in "anchor-$AH" \
    --by person:owner --prompt "$AH/toolu_ZQXMARKERcall000000000001/1" >"$T/ao.koto" 2>>"$T/ao.err"
KRC=$?
if [ -z "$RECORDS_HOME" ] && [ "$KRC" -ne 0 ] && [ "$(jq -r .code "$T/ao.koto")" != invalid_decision ]; then
    not_run "the owner's pick in the session that asked" "this koto goes on to the harness record, which a release build looks for under the real account home"
elif [ "$KRC" -eq 0 ]; then
    echo "note: this koto takes the owner's answer in the session that asked"
    if [ "$(koto decisions history "$Q_AO" | jq -r '.open')" = false ]; then
        pass "koto records the owner's pick in the session that asked"
    else
        fail "koto took the pick and the question is still open: $(cat "$T/ao.koto")"
    fi
    # koto takes one answer from a call. The record's call id is always the
    # same, so this prompt gets a harness session of its own.
    AH=$(harness_id)
    raise_here "$T/anchor-taken.json" "case anchor taken"
    as_asker render --person owner >"$T/ao.render" 2>>"$T/ao.err"
    sleep 1
    record "$T/ao.render" "$AH" "SQLite" none
    as_asker answer "$Q_AO" >"$T/ao.out" 2>>"$T/ao.err"
    RC=$?
    if [ "$RC" -eq 0 ] && [ "$(jq -r '"\(.reading) \(.text) \(.recorded_in)"' "$T/ao.out")" = "verified SQLite anchor-$AH" ] \
        && [ "$(koto decisions history "$Q_AO" | jq -r '.open')" = false ]; then
        pass "the owner's pick is recorded in the session that asked"
    else
        fail "answer with only an anchor exited $RC: $(cat "$T/ao.out" "$T/ao.err")"
    fi
    reviews_here answer
else
    echo "note: this koto refuses the owner's answer in the session that asked"
    if [ "$(jq -c '[keys, .code, .field]' "$T/ao.koto")" = '[["code","command","error","field"],"invalid_decision","in"]' ] \
        && [ "$(entries "anchor-$AH")" = "$before" ]; then
        pass "koto's refusal has the code, the field and the set of fields the close goes by"
    else
        fail "koto's refusal in the session that asked, exit $KRC: $(cat "$T/ao.koto")"
    fi
    as_asker answer "$Q_AO" >"$T/ao.out" 2>>"$T/ao.err"
    RC=$?
    as_asker pending >"$T/ao.pending" 2>>"$T/ao.err"
    if [ "$RC" -eq 0 ] && jq -e --arg q "$Q_AO" '.relayed == true and .outcome == "settled-on-intent"
            and .text == "SQLite" and .identity == $q and has("reading") == false' "$T/ao.out" >/dev/null \
        && [ "$(koto decisions history "$Q_AO" | jq -r '.open')" = false ] \
        && jq -e --arg q "$Q_AO" '([.questions[], .kept[] | select(.identity == $q)] | length == 0)
            and ([.settled_on_intent[] | select(.identity == $q)] | length == 1)' "$T/ao.pending" >/dev/null; then
        pass "the owner's pick closes the question in the session that asked, as that session's word"
    else
        fail "answer with only an anchor exited $RC: $(cat "$T/ao.out" "$T/ao.err" "$T/ao.pending")"
    fi

    reviews_here settled-on-intent
fi
fi

# Every case from here to the twenty-question limit installs a harness record,
# so it runs only where there is a home it may write records under (above).
if [ -n "$RECORDS_HOME" ]; then

# koto records an answer in the session that gives it, never in the asker's:
# the owner answers solo's questions from manager.

# The call must come no earlier than the question was raised.
sleep 1
H=$(harness_id)
record "$T/render1.out" "$H" "SQLite" none
CLAUDE_CODE_SESSION_ID="$H" "$SHIRABE" question answer "$Q_SOLO" --in manager >"$T/answer.out" 2>"$T/answer.err"
RC=$?
if [ "$RC" -eq 0 ] && [ "$(jq -r '.reading' "$T/answer.out")" = "verified" ] && [ "$(jq -r '.text' "$T/answer.out")" = "SQLite" ]; then
    pass "an answered prompt is recorded as the owner's and reads verified"
else
    fail "answer exited $RC: $(cat "$T/answer.out" "$T/answer.err")"
fi
ANSWER_ID=$(jq -r '.id // empty' "$T/answer.out")
ANSWER_IN=$(jq -r '.session // empty' "$T/answer.out")

"$SHIRABE" question pending --in solo >"$T/pending2.out" 2>/dev/null
if jq -e --arg q "$Q_SOLO" '[.answered[] | select((.identity // .question.identity // "") == $q or (.question // "") == $q)] | length >= 1' "$T/pending2.out" >/dev/null 2>&1; then
    pass "the raiser's pending lists the answer under answered"
else
    fail "pending --in solo does not list the answer: $(jq -c '.answered' "$T/pending2.out")"
fi
if [ -n "$ANSWER_ID" ] && koto decisions record solo --kind judgment --outcome settled \
        --subject what="used the cache answer" --basis "$ANSWER_IN:$ANSWER_ID" --by session >/dev/null 2>"$T/cite.err"; then
    "$SHIRABE" question pending --in solo >"$T/pending3.out" 2>/dev/null
    if [ "$(jq '.answered | length' "$T/pending3.out")" = 0 ]; then
        pass "an answer a decision cites leaves answered"
    else
        fail "the cited answer is still under answered: $(jq -c '.answered' "$T/pending3.out")"
    fi
else
    fail "citing the answer failed: $(cat "$T/cite.err")"
fi

# refused_ok <what> <check> <question> <manager before> [open: 1|0] -> PASS/FAIL
# on $T/r.out, $T/r.err and $RC: koto's exit 4 (shirabe's own exit 1 for the
# source check), the check named, nothing added to
# manager, the question still open (listed under kept when koto refused the
# pick, which answer keeps rather than asking again; never kept on the call,
# record or call-position-reused checks, which aren't about the pick), and no
# text value of the harness record
# (each one carries ZQX-MARKER) in anything printed. The call id is the
# pointer's own part, which the command is given, so it may be named.
refused_ok() {
    local what=$1 check=$2 q=$3 before=$4 open=${5:-1} want="4 prompt_unverified prompt" by=koto
    # shirabe itself refuses a prompt something other than the person accepted,
    # before it calls koto and before it keeps anything.
    if [ "$check" = source ]; then want="1 refused card" by=shirabe; fi
    if [ "$RC $(jq -r '.error | "\(.code) \(.field)"' "$T/r.out")" = "$want" ] \
        && [ "$(jq -r '.error.check' "$T/r.out")" = "$check" ] \
        && [ "$(entries manager)" = "$before" ] \
        && { case $check in source | call | record | call-position-reused) jq -e '.error.kept == null' "$T/r.out" >/dev/null ;; *) true ;; esac; } \
        && ! grep -q 'ZQX-MARKER' "$T/r.out" "$T/r.err" \
        && { [ "$open" = 0 ] || "$SHIRABE" question pending --in solo \
            | jq -e --arg q "$q" --argjson kept "$(jq '.error.kept != null' "$T/r.out")" \
                'if $kept then ([.kept[] | select(.identity == $q)] | length == 1)
                   and ([.questions[] | select(.identity == $q)] | length == 0)
                 else [.questions[] | select(.identity == $q)] | length == 1 end' >/dev/null; }; then
        pass "$what is refused with $by's '$check' check and nothing is recorded"
    else
        fail "$what: exit $RC, check $(jq -r '.error.check' "$T/r.out" 2>/dev/null), manager $(entries manager) (was $before): $(cat "$T/r.out" "$T/r.err")"
    fi
}

# refused <mutation> <check> <label> <what> [other] [answer args...]
# Each refusal on a question of its own, so no other check is reached first.
refused() {
    local mut=$1 check=$2 label=$3 what=$4 other=${5:-} q h before
    shift 5 2>/dev/null || shift $#
    content "$T/r-$mut.json" "$label" "Which store, case $label?"
    raise solo "$T/r-$mut.json" --attempt "$(attempt solo)"
    q=$(jq -r '.identity' "$T/raise.out")
    "$SHIRABE" question render "$q" >"$T/r-$mut.render" 2>/dev/null
    sleep 1
    h=$(harness_id)
    record "$T/r-$mut.render" "$h" "SQLite" "$mut" "$other"
    before=$(entries manager)
    CLAUDE_CODE_SESSION_ID="$h" "$SHIRABE" question answer "$q" --in manager "$@" >"$T/r.out" 2>"$T/r.err"
    RC=$?
    refused_ok "$what" "$check" "$q" "$before"
}
CALL=toolu_ZQXMARKERcall000000000001
# Without --call, answer looks for the call by the question's stored text and
# option labels, so a prompt whose text or a label differs matches no call.
# Given the call, koto's own question-text and options checks are reached.
refused text call "case textfind" "a prompt whose question text differs, found by its words"
refused label call "case labelfind" "a prompt with an option label changed, found by its words"
refused text question-text "case text" "a prompt whose question text differs" "" --call "$CALL" --position 1
refused label options "case label" "a prompt with an option label changed" "" --call "$CALL" --position 1
refused reply source "case reply" "a reply not from the user"
refused none call "case call" "a pointer to no such call" "" --call toolu_ZQXMARKERnosuchcall00001 --position 1
refused time time "case time" "a call made before the question was raised"
refused session session "case session" "a record naming another harness session" "$(harness_id)" --call "$CALL" --position 1
refused sidechain sidechain "case sidechain" "a call in a subagent's conversation"
refused header identity "case identity" "a call showing another question's header" "$SOLO_HEADER" --call "$CALL" --position 1

# The prompt that answered the first question, pointed at again.
before=$(entries manager)
CLAUDE_CODE_SESSION_ID="$H" "$SHIRABE" question answer "$Q_SOLO" --in manager >"$T/r.out" 2>"$T/r.err"
RC=$?
refused_ok "a call and position an earlier answer used" call-position-reused "$Q_SOLO" "$before" 0

# answer_fresh <question> <label picked> [render] -> a new prompt answering
# it; output in $T/a.out, exit in $RC. With [render], the prompt is opened
# from that earlier render: `render` refuses a question already answered, so
# a second answer is given from the render that opened the first prompt.
answer_fresh() {
    local h
    if [ -n "${3:-}" ]; then
        cp "$3" "$T/a.render"
    else
        "$SHIRABE" question render "$1" >"$T/a.render" 2>/dev/null
    fi
    sleep 1
    h=$(harness_id)
    record "$T/a.render" "$h" "$2" none
    CLAUDE_CODE_SESSION_ID="$h" "$SHIRABE" question answer "$1" --in manager >"$T/a.out" 2>"$T/a.err"
    RC=$?
}

# The question that says what it asks for: with no --call, answer finds the
# prompt by the words it reads from the stored content.
answer_fresh "$Q_KEYED" "SQLite"
if [ "$RC" -eq 0 ] && [ "$(jq -r '.text' "$T/a.out")" = "SQLite" ] && [ "$(jq -r '.reading' "$T/a.out")" = verified ]; then
    pass "a question that says what it asks for takes the owner's answer as any other"
else
    fail "answer to a question with the keys exited $RC: $(cat "$T/a.out" "$T/a.err")"
fi

# The same kind of question answered from another harness session is recorded
# as the owner's own answer, as before.
raise_here "$T/anchor-other.json" "case anchor other"
BH=$(harness_id)
CLAUDE_CODE_SESSION_ID="$BH" "$SHIRABE" question render "$Q_AO" >"$T/ao2.render" 2>"$T/ao2.err"
sleep 1
record "$T/ao2.render" "$BH" "SQLite" none
CLAUDE_CODE_SESSION_ID="$BH" "$SHIRABE" question answer "$Q_AO" >"$T/ao2.out" 2>>"$T/ao2.err"
RC=$?
if [ "$RC" -eq 0 ] && [ "$(jq -r '.reading' "$T/ao2.out")" = verified ] \
    && [ "$(jq -r '.text' "$T/ao2.out")" = SQLite ] \
    && [ "$(jq -r '.recorded_in' "$T/ao2.out")" = "anchor-$BH" ] \
    && [ "$(koto decisions history "$Q_AO" | jq -r '.open')" = false ]; then
    pass "the owner answers that question from another session"
else
    fail "answering from another session exited $RC: $(cat "$T/ao2.out" "$T/ao2.err")"
fi

# A reply typed into the prompt rather than chosen is recorded as typed.
content "$T/free.json" "case free text" "Which store, case free text?"
raise solo "$T/free.json" --attempt "$(attempt solo)"
Q_FREE=$(jq -r '.identity' "$T/raise.out")
FREE='Neither: keep the cache on the shared volume, "as is".'
answer_fresh "$Q_FREE" "$FREE"
if [ "$RC" -eq 0 ] && [ "$(jq -r '.text' "$T/a.out")" = "$FREE" ] \
    && [ "$(jq -r '.reading' "$T/a.out")" = verified ]; then
    pass "a free-text reply is recorded verbatim"
else
    fail "free-text reply: exit $RC: $(cat "$T/a.out" "$T/a.err")"
fi

# A second answer from a new prompt names the first in its basis.
FIRST=$(jq -r '.id' "$T/a.out")
cp "$T/a.render" "$T/first.render"
# An answered question is not rendered again: render exits 8 naming its state.
"$SHIRABE" question render "$Q_FREE" >"$T/closed.out" 2>/dev/null
RC=$?
if [ "$RC" -eq 8 ] && [ "$(jq -r '.error.state' "$T/closed.out")" = answered ]; then
    pass "render refuses an answered question (exit 8, state answered)"
else
    fail "render of an answered question: exit $RC: $(cat "$T/closed.out")"
fi
answer_fresh "$Q_FREE" "Postgres" "$T/first.render"
SECOND=$(jq -r '.id // empty' "$T/a.out")
if [ "$RC" -eq 0 ] && [ -n "$SECOND" ] \
    && koto decisions show manager "$SECOND" 2>/dev/null \
        | jq -e --arg f "$FIRST" '[.. | strings | select(endswith(":" + $f) or . == $f)] | length >= 1' >/dev/null; then
    pass "a second owner answer from a new prompt names the first in its basis"
else
    fail "second answer: exit $RC, first $FIRST: $(cat "$T/a.out" "$T/a.err"; koto decisions show manager "$SECOND" 2>&1 | head -c 800)"
fi

# --- a pick from an earlier turn ----------------------------------------------

# late_pick <question>: the owner types a turn, picks SQLite in a prompt there,
# and a background notice then starts a turn of its own. Harness id in $LATE.
late_pick() {
    "$SHIRABE" question render "$1" >"$T/l.render" 2>/dev/null
    sleep 1
    LATE=$(harness_id)
    record "$T/l.render" "$LATE" "SQLite" none
    jq -c --arg h "$LATE" 'if .type == "user" then .promptId = "pick-turn" | .turnPromptId = "pick-turn" else . end' \
        "$RECORDS/$LATE.jsonl" > "$T/l.pick"
    {
        late_turn pick-turn 2 human human typed "what is pending?"
        cat "$T/l.pick"
        late_turn notice-turn 3 task_notification task-notification system "a task finished"
    } > "$RECORDS/$LATE.jsonl"
}

# late_turn <turn> <index> <turnOrigin> <origin kind> <promptSource> <text>: a
# user entry starting a turn, now, in $LATE's record. Its uuid is <turn>-id.
late_turn() {
    jq -nc --arg h "$LATE" --arg now "$(date -u +%Y-%m-%dT%H:%M:%S.000Z)" --arg id "$1" --argjson i "$2" \
        --arg turn "$3" --arg kind "$4" --arg source "$5" --arg text "$6" \
        '{type: "user", isSidechain: false, promptId: $id, turnPromptId: $id, sessionId: $h,
          timestamp: $now, uuid: ($id + "-id"), origin: {kind: $kind}, promptSource: $source,
          turnOrigin: $turn, turnPosition: {promptIndex: $i, turnIndex: $i},
          message: {role: "user", content: $text}}'
}

# late_answer <question> [args]: output in $T/l.out, exit in $RC. It answers in
# a session of its own: keeping the later words makes koto record the harness
# session as that session's driver, and koto then takes answers there from no
# other one.
late_answer() {
    PATH="${LATE_PATH:-$PATH}" CLAUDE_CODE_SESSION_ATTENDED=1 CLAUDE_CODE_SESSION_ID="$LATE" \
        "$SHIRABE" question answer "$1" --in late "${@:2}" >"$T/l.out" 2>"$T/l.err"
    RC=$?
}

content "$T/late1.json" "case late notice" "Which store, case late notice?"
raise solo "$T/late1.json" --attempt "$(attempt solo)"
Q_LATE=$(jq -r '.identity' "$T/raise.out")
late_pick "$Q_LATE"

# What this koto says of the records it couldn't read decides how the cases
# that record a late pick run. LATE_PATH stays empty when it says there are none.
LATE_PATH=""
LATE_BY="this koto's own word that nothing was left unread"
case "$(koto decisions history "$Q_LATE" 2>/dev/null \
    | jq -r 'if has("unread") | not then "missing" elif .unread == [] then "empty" else "other" end')" in
    empty)
        echo "NOTE: this koto reports what it couldn't read: the late picks below are recorded on its own word"
        ;;
    missing)
        echo "NOTE: this koto doesn't report what it couldn't read: its late pick is refused, and those recorded below have an empty list added to its history"
        before=$(entries late)
        late_answer "$Q_LATE"
        if [ "$RC" -eq 1 ] && [ "$(entries late)" = "$before" ] \
            && jq -e '.error.field == "records" and .error.pick == "SQLite" and .error.unread == []' "$T/l.out" >/dev/null; then
            pass "a late pick is refused, printed, under a koto that doesn't report what it couldn't read"
        else
            fail "a late pick under this koto: exit $RC: $(cat "$T/l.out" "$T/l.err")"
        fi
        LATE_BY="an empty unread list added to this koto's history"
        mkdir "$T/reporting"
        cat > "$T/reporting/koto" <<EOF
#!/usr/bin/env bash
# The real koto, with the empty list a later one prints added to its history.
if [ "\$1 \$2" = "decisions history" ]; then
    out=\$("$(command -v koto)" "\$@") || { rc=\$?; printf '%s' "\$out"; exit "\$rc"; }
    printf '%s\n' "\$out" | jq -c '. + {unread: []}'
else
    exec "$(command -v koto)" "\$@"
fi
EOF
        chmod +x "$T/reporting/koto"
        LATE_PATH="$T/reporting:$PATH"
        ;;
    *)
        fail "koto decisions history prints an unread this test doesn't know, or nothing: $(koto decisions history "$Q_LATE" 2>&1 | head -c 800)"
        ;;
esac
late_answer "$Q_LATE"
if [ "$RC" -eq 0 ] && [ "$(jq -r '.reading' "$T/l.out")" = verified ] && [ "$(jq -r '.text' "$T/l.out")" = SQLite ]; then
    pass "a pick is recorded, verified, after a notice ended its turn (on $LATE_BY)"
else
    fail "a pick after a notice: exit $RC: $(cat "$T/l.out" "$T/l.err")"
fi

content "$T/late2.json" "case late typed" "Which store, case late typed?"
raise solo "$T/late2.json" --attempt "$(attempt solo)"
Q_LATE=$(jq -r '.identity' "$T/raise.out")
late_pick "$Q_LATE"
LATER_WORDS="run the linter ZQXLATER too"
late_turn later-turn 4 human human typed "$LATER_WORDS" >> "$RECORDS/$LATE.jsonl"
before=$(entries late)
late_answer "$Q_LATE"
if [ "$RC" -eq 1 ] && [ "$(entries late)" = "$before" ] \
    && jq -e --arg w "$LATER_WORDS" '.error.field == "turn" and (.error.typed_since | map(.text) == [$w])' "$T/l.out" >/dev/null; then
    pass "a pick the owner typed something after is refused, printing it, with nothing recorded"
else
    fail "a pick after typing: exit $RC: $(cat "$T/l.out" "$T/l.err")"
fi
late_answer "$Q_LATE" --unrelated-through later-turn-id
LATE_ID=$(jq -r '.id // empty' "$T/l.out")
LATE_IN=$(jq -r '.session // empty' "$T/l.out")
LATE_KEY=$(jq -r '.typed_since_kept.key // empty' "$T/l.out")
if [ "$RC" -eq 0 ] && [ "$(jq -r '.reading' "$T/l.out")" = verified ] \
    && [ "$(jq -r '.typed_since_kept.kept' "$T/l.out")" = true ] \
    && koto decisions show "$LATE_IN" "$LATE_ID" 2>/dev/null \
        | jq -e '[.. | strings | select(contains("later-turn-id"))] | length >= 1' >/dev/null \
    && koto context get "$LATE_IN" "$LATE_KEY" 2>/dev/null \
        | jq -e --arg w "$LATER_WORDS" '.ids == ["later-turn-id"] and .messages[0].text == $w' >/dev/null; then
    pass "with --unrelated-through the pick is recorded, and the later words are kept in koto context (on $LATE_BY)"
else
    fail "a pick with --unrelated-through: exit $RC: $(cat "$T/l.out" "$T/l.err"; koto decisions show "$LATE_IN" "$LATE_ID" 2>&1 | head -c 800)"
fi

# The same pick once more: it is the answer already, so nothing is written.
# From here on this koto's own history is read, with nothing added.
LATE_PATH=""
before=$(entries late)
late_answer "$Q_LATE"
if [ "$RC" -eq 0 ] && [ "$(entries late)" = "$before" ] \
    && jq -e --arg id "$LATE_ID" '.already_recorded == true and .id == $id and .text == "SQLite"' "$T/l.out" >/dev/null; then
    pass "a late pick that is the answer already exits 0 and records nothing"
else
    fail "a late pick recorded already: exit $RC: $(cat "$T/l.out" "$T/l.err")"
fi

# The owner picked SQLite here, then answered Postgres in another session.
content "$T/late3.json" "case late answered" "Which store, case late answered?"
raise solo "$T/late3.json" --attempt "$(attempt solo)"
Q_LATE=$(jq -r '.identity' "$T/raise.out")
late_pick "$Q_LATE"
answer_fresh "$Q_LATE" "Postgres"
ELSEWHERE=$(jq -r '.id // empty' "$T/a.out")
before=$(entries late)
late_answer "$Q_LATE"
if [ "$RC" -eq 1 ] && [ -n "$ELSEWHERE" ] && [ "$(entries late)" = "$before" ] \
    && jq -e --arg id "$ELSEWHERE" '.error.field == "answered" and .error.closed_by.text == "Postgres"
        and (.error.closed_by.entry | endswith(":" + $id))' "$T/l.out" >/dev/null \
    && koto decisions history "$Q_LATE" 2>/dev/null | jq -e --arg id "$ELSEWHERE" '.answer.id == $id' >/dev/null; then
    pass "a late pick over an answer given elsewhere is refused, printing it, and the answer stays"
else
    fail "a late pick over an answer: exit $RC, elsewhere $ELSEWHERE: $(cat "$T/l.out" "$T/l.err")"
fi
# The step that refusal ends in.
STEP=$(jq -r '.error.message | contains("in a new prompt with the header, text and options")' "$T/l.out")
answer_fresh "$Q_LATE" "SQLite" "$T/l.render"
if [ "$STEP" = true ] && [ "$RC" -eq 0 ] && [ "$(jq -r '.reading' "$T/a.out")" = verified ]; then
    pass "the step that refusal names, a new prompt answered in its own turn, is recorded"
else
    fail "the step after a refused late pick: named $STEP, exit $RC: $(cat "$T/a.out" "$T/a.err")"
fi

# A question raised with options of its own, which shirabe doesn't raise or
# render: koto records it, and its prompt is built from koto's own content.
jq -n '{need_kind: "ask", context: "The build cache is lost on every runner restart.",
    problem: "Two stores fit.", options: [
        {label: "SQLite", meaning: "confirmed", description: "One file.", reason: "No server to run."},
        {label: "Postgres", meaning: "declined", description: "A server.", reason: "Shared across runners."}]}' > "$T/need.json"
OPT_ID=$(koto decisions record solo --kind escalate --outcome escalated --subject question="Which store, case own options?" \
    --subject text="Which store, case own options?" --subject label="case own options" \
    --subject recipient=person:owner --subject need=decision --basis "solo:$(attempt solo)" \
    --need-file "$T/need.json" --by session 2>"$T/opt.err" | jq -r '.id // .decision.id // empty')
Q_OPT="${Q_LATE%/*}/$OPT_ID"
koto decisions content read "$Q_OPT" > "$T/opt.content" 2>>"$T/opt.err"
jq --slurpfile c "$T/opt.content" --arg h "$(koto decisions show solo "$OPT_ID" 2>>"$T/opt.err" | jq -r .prompt_header)" '
    .prompts[0].questions[0] |= (.header = $h | .question = $c[0].question
        | .options = [$c[0].options[] | {label, description}])' "$T/l.render" > "$T/opt.render"
answer_fresh "$Q_OPT" "SQLite" "$T/opt.render"
OPT_FIRST=$(jq -r '.id // empty' "$T/a.out")
answer_fresh "$Q_OPT" "Postgres" "$T/opt.render"
if [ -n "$OPT_FIRST" ] && [ "$RC" -eq 1 ] \
    && jq -e --arg q "$Q_OPT" '.error.field == "answered" and .error.closed_by.text == "SQLite"
        and .error.identity == $q
        and (.error.message | contains("raise a new question that says in plain words what was asked and what was answered"))' "$T/a.out" >/dev/null; then
    pass "another pick on a question with options of its own is refused, and what is recorded stands"
else
    fail "another pick on a question with options: first $OPT_FIRST, exit $RC: $(cat "$T/opt.err" "$T/a.out" "$T/a.err")"
fi
# koto's own answer to that pick, which the refusal goes by.
OPT_H=$(harness_id)
record "$T/opt.render" "$OPT_H" "Postgres" none
OPT_CALL=$(jq -r 'select(.type == "assistant") | .message.content[]? | select(.type == "tool_use") | .id' "$RECORDS/$OPT_H.jsonl" | head -1)
CLAUDE_CODE_SESSION_ID="$OPT_H" koto decisions answer solo "$OPT_ID" --in manager --by person:owner \
    --prompt "$OPT_H/$OPT_CALL/1" >"$T/k.out" 2>"$T/k.err"
RC=$?
if [ "$RC" -ne 0 ] && grep -q "already closed" "$T/k.out" "$T/k.err" \
    && koto decisions history "$Q_OPT" 2>/dev/null | jq -e --arg id "$OPT_FIRST" '.answer.id == $id' >/dev/null; then
    pass "koto itself takes no second pick on a question with options of its own"
else
    fail "koto on a second pick on a question with options: exit $RC: $(cat "$T/k.out" "$T/k.err")"
fi
content "$T/optnew.json" "case own options again" "SQLite was chosen for the build cache store. Which store now?"
raise solo "$T/optnew.json" --attempt "$(attempt solo)"
Q_NEW=$(jq -r '.identity // empty' "$T/raise.out")
answer_fresh "$Q_NEW" "Postgres"
if [ -n "$Q_NEW" ] && [ "$RC" -eq 0 ] && [ "$(jq -r '.reading' "$T/a.out")" = verified ]; then
    pass "the step that refusal names, a new question saying what was asked and answered, takes the owner's answer"
else
    fail "a new question saying what was asked and answered: exit $RC: $(cat "$T/raise.err" "$T/a.out" "$T/a.err")"
fi

# An identity no question has.
"$SHIRABE" question answer "${Q_SOLO%/*}/999999999999" --in manager >"$T/r.out" 2>"$T/r.err"
RC=$?
if [ "$RC" -eq 4 ] && [ "$(jq -r '.error.code' "$T/r.out")" = decision_not_found ]; then
    pass "answer aimed at an identity that does not exist exits 4 with decision_not_found"
else
    fail "unknown identity: exit $RC: $(cat "$T/r.out" "$T/r.err")"
fi

# --- an answer the owner typed in the session ---------------------------------

# typed_record <harness id> <text> <asked>: a record whose opening turn is a
# brief, then the session's message <asked> (where it puts a question to the
# owner by its header), then a turn the owner typed, now, replying to it.
typed_record() {
    local now
    now=$(date -u +%Y-%m-%dT%H:%M:%S.000Z)
    jq -nc --arg h "$1" --arg now "$now" --arg text "$2" --arg asked "${3:-}" '
        def turn($id; $i; $t): {type: "user", isSidechain: false, promptId: $id,
            turnPromptId: $id, sessionId: $h, timestamp: $now,
            origin: {kind: "human"}, promptSource: "typed", turnOrigin: "human",
            turnPosition: {promptIndex: $i, turnIndex: $i},
            message: {role: "user", content: $t}};
        turn("brief-turn"; 1; "the brief"),
        {type: "assistant", isSidechain: false, sessionId: $h, timestamp: $now,
            message: {role: "assistant", content: [{type: "text", text: $asked}]}},
        turn("typed-turn"; 2; $text)' > "$RECORDS/$1.jsonl"
}


if koto decisions answer --help 2>&1 | grep -q -- '--typed'; then
    content "$T/typed.json" "case typed" "Which store, case typed?"
    raise solo "$T/typed.json" --attempt "$(attempt solo)"
    Q_TYPED=$(jq -r '.identity' "$T/raise.out")
    H_TYPED=$(jq -r '.prompt_header' "$T/raise.out")
    listed() {
        "$SHIRABE" question pending --in solo 2>/dev/null \
            | jq --arg q "$Q_TYPED" '[.questions[], .held[] | select(.identity == $q)] | length'
    }
    BEFORE_LISTED=$(listed)
    sleep 1
    h=$(harness_id)
    TYPED_TEXT='Postgres, since every runner shares it.'
    typed_record "$h" "$TYPED_TEXT" "Which store, case typed? ($H_TYPED) SQLite or Postgres; I recommend Postgres."
    CLAUDE_CODE_SESSION_ATTENDED=1 CLAUDE_CODE_SESSION_ID="$h" "$SHIRABE" question answer "$Q_TYPED" \
        --in manager --typed --option Postgres >"$T/t.out" 2>"$T/t.err"
    RC=$?
    TYPED_ID=$(jq -r '.id // empty' "$T/t.out")
    TYPED_IN=$(jq -r '.session // empty' "$T/t.out")
    if [ "$RC" -eq 0 ] && [ "$(jq -r '.reading' "$T/t.out")" = verified ] \
        && [ "$(jq -r '.typed' "$T/t.out")" = "$h/typed-turn" ] \
        && [ "$BEFORE_LISTED" = 1 ] && [ "$(listed)" = 0 ] \
        && koto decisions show "$TYPED_IN" "$TYPED_ID" 2>/dev/null \
            | jq -e --arg t "$TYPED_TEXT" '.reading == "verified" and ([.. | objects | select(.typed? .text? == $t)] | length >= 1)' >/dev/null; then
        pass "an answer the owner typed is recorded as theirs, reads verified, and pending stops listing the question"
    else
        fail "typed answer: exit $RC, listed before $BEFORE_LISTED, after $(listed): $(cat "$T/t.out" "$T/t.err"; koto decisions show "$TYPED_IN" "$TYPED_ID" 2>&1 | head -c 800)"
    fi

    # The message `render` prints opens with the question and names it on its
    # last line. A typed reply to that message, with each option's label added
    # as the question procedure says, is taken.
    content "$T/typed5.json" "case typed message" "Which store, case typed message?"
    raise solo "$T/typed5.json" --attempt "$(attempt solo)"
    Q_SHOWN=$(jq -r '.identity' "$T/raise.out")
    H_SHOWN=$(jq -r '.prompt_header' "$T/raise.out")
    M_SHOWN=$("$SHIRABE" question render "$Q_SHOWN" 2>"$T/r.err" | jq -r '.prompts[0].message // empty')
    sleep 1
    h=$(harness_id)
    typed_record "$h" "$TYPED_TEXT" "$(printf '%s\n\n%s\n%s' "$M_SHOWN" SQLite Postgres)"
    CLAUDE_CODE_SESSION_ATTENDED=1 CLAUDE_CODE_SESSION_ID="$h" "$SHIRABE" question answer "$Q_SHOWN" \
        --in manager --typed --option Postgres >"$T/t.out" 2>"$T/t.err"
    RC=$?
    if [ "$RC" -eq 0 ] && [ "$(jq -r '.reading' "$T/t.out")" = verified ] \
        && [ "$(printf '%s\n' "$M_SHOWN" | sed -n 1p)" = "Which store, case typed message?" ] \
        && [ "$(printf '%s\n' "$M_SHOWN" | sed -n '$p')" = "Reference: $H_SHOWN" ]; then
        pass "a typed reply to the message render prints, with each option's label added, is recorded"
    else
        fail "typed answer to render's message: exit $RC, message [$M_SHOWN]: $(cat "$T/t.out" "$T/t.err" "$T/r.err")"
    fi

    # The same command in the brief's turn, which carries the typed label too.
    content "$T/typed2.json" "case typed brief" "Which store, case typed brief?"
    raise solo "$T/typed2.json" --attempt "$(attempt solo)"
    Q_BRIEF=$(jq -r '.identity' "$T/raise.out")
    H_BRIEF=$(jq -r '.prompt_header' "$T/raise.out")
    h=$(harness_id)
    typed_record "$h" "Postgres" "$H_BRIEF"
    jq -c 'select(.promptId == "brief-turn")' "$RECORDS/$h.jsonl" > "$T/brief.jsonl"
    cp "$T/brief.jsonl" "$RECORDS/$h.jsonl"
    before=$(entries manager)
    CLAUDE_CODE_SESSION_ATTENDED=1 CLAUDE_CODE_SESSION_ID="$h" "$SHIRABE" question answer "$Q_BRIEF" \
        --in manager --typed --words >"$T/t.out" 2>"$T/t.err"
    RC=$?
    if [ "$RC" -eq 9 ] && [ "$(jq -r '.error.code' "$T/t.out")" = no_person_turn ] \
        && [ "$(entries manager)" = "$before" ]; then
        pass "a typed answer from the session's opening turn is refused (exit 9) with nothing recorded"
    else
        fail "typed answer in the opening turn: exit $RC: $(cat "$T/t.out" "$T/t.err")"
    fi

    # A reply to a message that didn't name the question: koto refuses it.
    content "$T/typed3.json" "case typed unnamed" "Which store, case typed unnamed?"
    raise solo "$T/typed3.json" --attempt "$(attempt solo)"
    Q_UNNAMED=$(jq -r '.identity' "$T/raise.out")
    H_UNNAMED=$(jq -r '.prompt_header' "$T/raise.out")
    sleep 1
    h=$(harness_id)
    typed_record "$h" "ok" "Thanks, carrying on."
    before=$(entries manager)
    CLAUDE_CODE_SESSION_ATTENDED=1 CLAUDE_CODE_SESSION_ID="$h" "$SHIRABE" question answer "$Q_UNNAMED" \
        --in manager --typed --option Postgres >"$T/t.out" 2>"$T/t.err"
    RC=$?
    if [ "$RC" -ne 0 ] && [ "$(entries manager)" = "$before" ] \
        && grep -q named "$T/t.out" "$T/t.err"; then
        pass "a typed reply to a message that didn't name the question is refused with nothing recorded"
    else
        fail "typed answer to an unnamed question: exit $RC: $(cat "$T/t.out" "$T/t.err")"
    fi

    # The owner's words reach koto on its standard input, and are stored.
    sleep 1
    h=$(harness_id)
    WORDS='Postgres for now; revisit after the migration.'
    typed_record "$h" "$WORDS" "Which store, case typed unnamed? $H_UNNAMED"
    CLAUDE_CODE_SESSION_ATTENDED=1 CLAUDE_CODE_SESSION_ID="$h" "$SHIRABE" question answer "$Q_UNNAMED" \
        --in manager --typed --words >"$T/t.out" 2>"$T/t.err"
    RC=$?
    W_ID=$(jq -r '.id // empty' "$T/t.out")
    W_IN=$(jq -r '.session // empty' "$T/t.out")
    if [ "$RC" -eq 0 ] && koto decisions show "$W_IN" "$W_ID" 2>/dev/null \
        | jq -e --arg t "$WORDS" '.reading == "verified" and ([.. | objects | select(.typed? .text? == $t)] | length >= 1)' >/dev/null; then
        pass "the owner's typed words are handed to koto and stored with the answer"
    else
        fail "typed words: exit $RC: $(cat "$T/t.out" "$T/t.err")"
    fi

    # A typed reply koto didn't record in its own turn, kept by a coordinator.
    # It works only in that turn, so in a later one it is asked for again.
    content "$T/typed4.json" "case typed kept" "Which store, case typed kept?"
    raise solo "$T/typed4.json" --attempt "$(attempt solo)"
    Q_KEPT=$(jq -r '.identity' "$T/raise.out")
    H_KEPT=$(jq -r '.prompt_header' "$T/raise.out")
    sleep 1
    h=$(harness_id)
    jq -nc --arg q "$Q_KEPT" --arg h "$h" '{v: 1, error: {code: "not_recorded", recorded: false, owed: true, identity: $q,
        cause: {code: "koto_timeout"}, retry: ["shirabe", "question", "answer", $q, "--in", "manager", "--typed", "--option", "Postgres"],
        retry_from: "harness_session", harness_session: $h}}' > "$T/kept.json"
    # The coordinate record's own writer isn't under test here.
    printf '#!/usr/bin/env bash\nexit 0\n' > "$T/stored-set"
    chmod +x "$T/stored-set"
    owed_answer() {
        OWED_ANSWER_STORED_SET="$T/stored-set" SHIRABE_BIN="$SHIRABE" CLAUDE_CODE_SESSION_ATTENDED=1 CLAUDE_CODE_SESSION_ID="$h" \
            bash "$REPO/skills/coordinate/scripts/owed-answer.sh" --session manager "$@"
    }
    owed_answer --add "$T/kept.json" >"$T/k.out" 2>"$T/k.err"
    RC=$?
    typed_record "$h" "run the linter too" "Still owed to koto: your answer Postgres to question $H_KEPT."
    before=$(entries manager)
    owed_answer --retry --identity "$Q_KEPT" --json --retry-deadline 60 >"$T/t.out" 2>"$T/t.err"
    if [ "$RC" -eq 0 ] && [ "$(entries manager)" = "$before" ] && [ "$(jq -r .state "$T/t.out")" = ask_again ] \
        && koto decisions history "$Q_KEPT" 2>/dev/null | jq -e '.open == true' >/dev/null; then
        pass "a typed reply kept from an earlier turn is not rerun in a later one, and its question stays open"
    else
        fail "a typed reply kept from an earlier turn: add exit $RC: $(cat "$T/k.out" "$T/k.err" "$T/t.out" "$T/t.err"; koto decisions history "$Q_KEPT" 2>&1 | jq -c '{open, answer}' 2>&1)"
    fi
else
    echo "SKIP: this koto's decisions answer has no --typed -- the typed-answer cases did not run"
    not_run "the typed-answer cases" "this koto's decisions answer has no --typed"
fi

# --- the owner's typed word on a unit -----------------------------------------

printf '%s' '[{"unit":"#12","worker":"store-choice","repo":"acme/app","pull_request":""}]' > "$T/holdings.json"
koto context add manager record/holdings --from-file "$T/holdings.json" >/dev/null 2>"$T/ctx.err" \
    || fail "koto context add record/holdings: $(cat "$T/ctx.err")"
sleep 1
h=$(harness_id)
RULING_TEXT='--store-choice aside, store-choice is handled elsewhere.'
typed_record "$h" "$RULING_TEXT" ""
CLAUDE_CODE_SESSION_ATTENDED=1 CLAUDE_CODE_SESSION_ID="$h" "$SHIRABE" question ruling \
    --in manager --unit store-choice >"$T/t.out" 2>"$T/t.err"
RC=$?
read -r R_IN R_ID < "$T/t.out"
if [ "$RC" -eq 0 ] && [ "$R_IN" = manager ] \
    && koto decisions show manager "$R_ID" 2>/dev/null \
        | jq -e --arg t "$RULING_TEXT" --arg e "$h/typed-turn" '
            ([.. | strings] | (index([$t]) != null) and (index(["unit:store-choice"]) != null)
                and any(.[]; endswith($e)))
            and ([.. | objects | select(.kind? == "person")] | length >= 1)' >/dev/null; then
    pass "what the owner typed about a unit is recorded as their decision on it, with the text and the turn"
else
    fail "ruling: exit $RC: $(cat "$T/t.out" "$T/t.err"; koto decisions show manager "$R_ID" 2>&1 | head -c 800)"
fi

# The same turn, read by a run that started after it: the unit was carried in.
sleep 1
koto init later --template "$T/two.md" >/dev/null 2>"$T/init.err" || fail "koto init later: $(cat "$T/init.err")"
koto context add later record/holdings --from-file "$T/holdings.json" >/dev/null 2>"$T/ctx.err" \
    || fail "koto context add record/holdings: $(cat "$T/ctx.err")"
before=$(entries later)
CLAUDE_CODE_SESSION_ATTENDED=1 CLAUDE_CODE_SESSION_ID="$h" "$SHIRABE" question ruling \
    --in later --unit store-choice >"$T/t.out" 2>"$T/t.err"
RC=$?
if [ "$RC" -eq 9 ] && [ "$(jq -r '.error.check' "$T/t.out")" = before-dispatch ] \
    && [ "$(entries later)" = "$before" ]; then
    pass "a turn typed before a carried unit's run started is refused (exit 9) with nothing recorded"
else
    fail "ruling before the run started: exit $RC: $(cat "$T/t.out" "$T/t.err")"
fi

else
    skip_record "the answer and typed-answer cases"
fi

# --- a ground reserved for the owner, across a takeover ----------------------

# crew raises to boss, one question per reserved ground and one with none;
# boss2 then takes boss's place through koto's fence. crew's origin still
# names boss, so nothing on crew's chain leads to boss2.
start() { # start <session> [koto init flags...]
    local s=$1
    shift
    koto init "$s" --template "$T/two.md" "$@" >/dev/null 2>"$T/init.err" \
        || { fail "koto init $s: $(cat "$T/init.err")"; finish; }
}
# grounded <session> <ground> [more args...] -> the id of its undecided attempt
grounded() {
    local s=$1 g=$2
    shift 2
    "$SHIRABE" question attempt --in "$s" --what "which store" --result undecided --ground "$g" "$@" 2>"$T/att.err" \
        | jq -r '.id // empty'
}
# settled <identity> <session>: settle it there, output in $T/settle.out, exit in $RC
settled() {
    "$SHIRABE" question settle "$1" --in "$2" --chosen SQLite --reason "one file" >"$T/settle.out" 2>"$T/settle.err"
    RC=$?
}
# holds <ground> <entry>: the last settle was refused on that ground and entry
holds() {
    [ "$RC" -eq 1 ] && jq -e --arg g "$1" --arg by "$2" \
        '.error | .field == "ground" and .ground == $g and .recorded_by == $by and (.message | contains($by))' "$T/settle.out" >/dev/null
}

start top
start boss --dispatched-by top
start crew --dispatched-by boss
RESERVED="contradicts-answer changes-scope outward-facing reserved-step"
: > "$T/grounded.tsv"
for g in $RESERVED; do
    a=$(grounded crew "$g")
    content "$T/g.json" "store $g" "Which store, on $g?"
    raise crew "$T/g.json" --attempt "$a"
    [ -n "$a" ] && [ "$RC" -eq 0 ] || { fail "crew's question on $g: $(cat "$T/att.err" "$T/raise.out")"; finish; }
    printf '%s %s crew:%s\n' "$g" "$(jq -r '.identity' "$T/raise.out")" "$a" >> "$T/grounded.tsv"
done
content "$T/g.json" "store plain" "Which store, on no ground?"
raise crew "$T/g.json" --attempt "$(attempt crew)"
PLAIN=$(jq -r '.identity' "$T/raise.out")
content "$T/g.json" "store aside" "Which store, with a bystander's ground?"
raise crew "$T/g.json" --attempt "$(attempt crew)"
ASIDE=$(jq -r '.identity' "$T/raise.out")
content "$T/g.json" "store above" "Which store, with a ground above?"
raise crew "$T/g.json" --attempt "$(attempt crew)"
ABOVE=$(jq -r '.identity' "$T/raise.out")

while read -r g q by; do
    settled "$q" boss
    if holds "$g" "$by"; then pass "before a takeover, settle refuses boss on $g"
    else fail "before a takeover, boss's settle on $g exited $RC: $(cat "$T/settle.out" "$T/settle.err")"; fi
done < "$T/grounded.tsv"

# A dispatcher passes a question up to top on a ground, and its raiser then
# closes it on a decision of top's that covers it. The dispatcher's ground
# doesn't stop the raiser once koto calls the dispatcher's chain complete,
# which it does only for a session newer than the first successor the store
# recorded. boss is older than that; lead isn't.
C_TOP=$(koto decisions record top --kind judgment --outcome settled --subject what="which store" --by session 2>/dev/null \
    | jq -r '.id // .decision.id // empty')
# past <identity> <raiser> <dispatcher>: pass it up from one, settle it in the other
past() {
    PASSED=$(grounded "$3" changes-scope --basis "$2:${1#*/}")
    "$SHIRABE" question pass-up "$1" --in "$3" --ground changes-scope --attempt "$PASSED" >"$T/up.out" 2>&1 \
        || fail "$3's pass-up: $(cat "$T/up.out")"
    "$SHIRABE" question settle "$1" --in "$2" --chosen SQLite --reason "top decided it" --basis "top:$C_TOP" \
        >"$T/settle.out" 2>"$T/settle.err"
    RC=$?
}
past "$ABOVE" crew boss
if holds changes-scope "boss:$PASSED"; then
    pass "a ground above the raiser holds while koto can't say its session was never replaced"
else
    fail "crew's settle past boss's ground exited $RC: $(cat "$T/settle.out" "$T/settle.err")"
fi

start spare
start spare2 --continues spare --supersede --expect-state "$(koto status spare 2>/dev/null | jq -r .current_state)"
start lead --dispatched-by top
start hand --dispatched-by lead
content "$T/g.json" "store hand" "Which store, with lead's ground above?"
raise hand "$T/g.json" --attempt "$(attempt hand)"
past "$(jq -r '.identity' "$T/raise.out")" hand lead
if [ "$RC" -eq 0 ]; then pass "a raiser closes its question past a ground its dispatcher passed it up on"
else fail "hand's settle past lead's ground exited $RC: $(cat "$T/settle.out" "$T/settle.err")"; fi

# lead2 records a ground on its worker's question and finishes; its name then
# passes to a new run, whose own decision takes the same id. The old run's
# ground still holds.
start lead2 --dispatched-by top
start hand2 --dispatched-by lead2
content "$T/g.json" "store hand2" "Which store, with a ground by a run whose name was reused?"
raise hand2 "$T/g.json" --attempt "$(attempt hand2)"
REUSED=$(jq -r '.identity' "$T/raise.out")
OLD=$(grounded lead2 outward-facing --basis "hand2:${REUSED#*/}")
printf '{"done":"yes"}\n' > "$T/done.json"
koto next lead2 --no-cleanup --with-data "@$T/done.json" >"$T/next.out" 2>&1 || fail "lead2's finish: $(cat "$T/next.out")"
start lead2 --dispatched-by top --replace-terminal
NEW=$(attempt lead2)
settled "$REUSED" lead2
if [ -n "$OLD" ] && [ "$OLD" = "$NEW" ] && holds outward-facing "lead2:$OLD"; then
    pass "a ground by a finished run holds after its name passed to a new one"
else
    fail "lead2's settle past the old lead2's ground (ids $OLD, $NEW) exited $RC: $(cat "$T/settle.out" "$T/settle.err")"
fi
# The name the refusal gives for the entry shows it, where lead2 shows the new
# run's decision.
AT=$(jq -r '.error.readable_as // empty' "$T/settle.out")
if [ -n "$AT" ] && koto decisions show "${AT%%:*}" "${AT#*:}" 2>/dev/null \
    | jq -e '.decision.reason | contains("ground: outward-facing")' >/dev/null; then
    pass "and the refusal gives a name koto shows that ground under"
else
    fail "the name lead2's refusal gives ($AT) doesn't show the ground: $(cat "$T/settle.out")"
fi

# The same reuse, with no reserved ground on the old run's entry: koto lists
# the old run under another name with the same session id, and settle reads
# the entry there.
# reuse <session>: finish it and start a new run under its name. The name the
# old run has now is left in $MOVED.
reuse() {
    koto next "$1" --no-cleanup --with-data "@$T/done.json" >"$T/next.out" 2>&1 || fail "$1's finish: $(cat "$T/next.out")"
    MOVED=$(koto init "$1" --template "$T/two.md" --dispatched-by top --replace-terminal 2>"$T/init.err" | jq -r '.moved_to // empty')
    [ -n "$MOVED" ] || { fail "koto moved no run aside for $1: $(cat "$T/init.err")"; finish; }
}
# asked_of <session>: start it with a worker whose question it holds, and record
# its attempt on that question, with no ground. Sets $REUSED and $OLD.
asked_of() {
    start "$1" --dispatched-by top
    start "$1-hand" --dispatched-by "$1"
    content "$T/g.json" "store $1" "Which store, asked of $1?"
    raise "$1-hand" "$T/g.json" --attempt "$(attempt "$1-hand")"
    REUSED=$(jq -r '.identity' "$T/raise.out")
    OLD=$("$SHIRABE" question attempt --in "$1" --what "which store" --result undecided \
        --basis "$1-hand:${REUSED#*/}" 2>"$T/att.err" | jq -r '.id // empty')
    [ -n "$OLD" ] || { fail "$1's attempt on its worker's question: $(cat "$T/att.err")"; finish; }
}
# went_ahead: the last settle was recorded and the question is closed
went_ahead() {
    [ "$RC" -eq 0 ] && [ "$(koto decisions history "$REUSED" 2>/dev/null | jq -r '.open')" = false ]
}

asked_of lead3
reuse lead3
NEW=$(attempt lead3)
# What the real koto keeps under the new name: the old run's decision, by its
# old name and its own session id, where the name shows the new run's.
if [ "$OLD" = "$NEW" ] && [ "$(koto decisions show "$MOVED" "$OLD" 2>/dev/null | jq -r '.decision.session.name')" = lead3 ] \
    && [ "$(koto decisions show "$MOVED" "$OLD" 2>/dev/null | jq -r '.decision.session.id')" \
        != "$(koto decisions show lead3 "$OLD" 2>/dev/null | jq -r '.decision.session.id')" ]; then
    pass "koto keeps a replaced run's decision under the name it moved the run to"
else
    fail "lead3's old decision under $MOVED: $(koto decisions show "$MOVED" "$OLD" 2>&1)"
fi
settled "$REUSED" lead3
if went_ahead; then pass "a finished run's entry with no reserved ground is settled past after its name passed to a new one"
else fail "lead3's settle past the old lead3's entry exited $RC: $(cat "$T/settle.out" "$T/settle.err")"; fi

asked_of lead4
reuse lead4
settled "$REUSED" lead4
if went_ahead; then pass "so is one whose id the new run holds no decision for"
else fail "lead4's settle, the new run holding no decision, exited $RC: $(cat "$T/settle.out" "$T/settle.err")"; fi

# The run that took the name is gone too, so the name shows nothing at all.
asked_of lead7
reuse lead7
koto session cleanup lead7 >"$T/cleanup.out" 2>&1 || fail "lead7's removal: $(cat "$T/cleanup.out")"
"$SHIRABE" question settle "$REUSED" --in lead7-hand --basis "$MOVED:$OLD" --chosen SQLite --reason "one file" \
    >"$T/settle.out" 2>"$T/settle.err"
RC=$?
if went_ahead; then pass "so is one whose name no run holds any more"
else fail "the settle past lead7's entry, lead7 being gone, exited $RC: $(cat "$T/settle.out" "$T/settle.err")"; fi

# Reused twice: the entry is the oldest run's. The middle run and the newest
# each hold a decision with the same id, the middle one's with a ground.
asked_of lead5
reuse lead5
OLDEST=$MOVED
MID=$(grounded lead5 outward-facing)
reuse lead5
NEW=$(attempt lead5)
settled "$REUSED" lead5
if [ "$OLDEST" != "$MOVED" ] && [ "$OLD" = "$MID" ] && [ "$OLD" = "$NEW" ] && went_ahead; then
    pass "a name reused twice is read from the run that recorded the entry"
else
    fail "lead5's settle after two reuses ($OLDEST, $MOVED, ids $OLD, $MID, $NEW) exited $RC: $(cat "$T/settle.out" "$T/settle.err")"
fi

# The old run goes between koto's answer about the history, which still lists
# its entry, and the lookup: a wrapper leaves it out of `koto session list`
# and hands every other call to the real koto.
asked_of lead6
reuse lead6
attempt lead6 >/dev/null
mkdir -p "$T/unlisted"
KOTO_REAL=$(command -v koto)
{
    printf '#!/bin/sh\n'
    printf 'if [ "$1 $2" = "session list" ]; then\n'
    printf '    "%s" "$@" | jq --arg gone "%s" '\''map(select(.id != $gone))'\''\n' "$KOTO_REAL" "$MOVED"
    printf 'else\n    exec "%s" "$@"\nfi\n' "$KOTO_REAL"
} > "$T/unlisted/koto"
chmod +x "$T/unlisted/koto"
PATH="$T/unlisted:$PATH" "$SHIRABE" question settle "$REUSED" --in lead6 --chosen SQLite --reason "one file" \
    >"$T/settle.out" 2>"$T/settle.err"
RC=$?
if [ "$RC" -eq 1 ] \
    && jq -e --arg e "lead6:$OLD" '.error | .field == "ground" and .entry == $e and (.message | contains("lists no run with the session id"))' "$T/settle.out" >/dev/null; then
    pass "an entry whose run koto no longer lists still refuses the settle, saying so"
else
    fail "lead6's settle with its old run unlisted exited $RC: $(cat "$T/settle.out" "$T/settle.err")"
fi
settled "$REUSED" lead6
if went_ahead; then pass "and is settled once koto lists the run again"
else fail "lead6's settle with its old run listed exited $RC: $(cat "$T/settle.out" "$T/settle.err")"; fi

BS=$(koto status boss 2>/dev/null | jq -r '.current_state')
start boss2 --continues boss --supersede --expect-state "$BS"

while read -r g q by; do
    settled "$q" boss2
    if holds "$g" "$by" && koto decisions history "$q" 2>/dev/null | jq -e '.open' >/dev/null; then
        pass "after a takeover, settle refuses the new coordinator on $g, the question still open"
    else
        fail "after a takeover, boss2's settle on $g exited $RC: $(cat "$T/settle.out" "$T/settle.err")"
    fi
done < "$T/grounded.tsv"

settled "$PLAIN" boss2
if [ "$RC" -eq 0 ] && [ "$(koto decisions history "$PLAIN" 2>/dev/null | jq -r '.open')" = false ]; then
    pass "after a takeover, the new coordinator settles a question with no reserved ground"
else
    fail "boss2's settle of the plain question exited $RC: $(cat "$T/settle.out" "$T/settle.err")"
fi

# A second takeover on top of the first.
BS=$(koto status boss2 2>/dev/null | jq -r '.current_state')
start boss3 --continues boss2 --supersede --expect-state "$BS"
while read -r g q by; do
    settled "$q" boss3
    if holds "$g" "$by"; then pass "after a second takeover, settle refuses the newest coordinator on $g"
    else fail "after a second takeover, boss3's settle on $g exited $RC: $(cat "$T/settle.out" "$T/settle.err")"; fi
done < "$T/grounded.tsv"

# solo is in another tree; its attempt names the question, which ties it.
a=$(grounded solo outward-facing --basis "crew:${ASIDE#*/}")
settled "$ASIDE" boss3
if [ -n "$a" ] && holds outward-facing "solo:$a"; then
    pass "a ground recorded by a session outside the settling session's chain refuses the settle and is named"
else
    fail "boss3's settle past solo's ground exited $RC: $(cat "$T/settle.out" "$T/settle.err")"
fi

# A takeover by carry: haul2 is dispatched by haul, the run it carried, and
# haul's coord/carried-by key is all that says haul was taken over. haul is
# newer than the first successor the store recorded, so without the key its
# ground reads as one above haul2, and the settle goes to koto.
start haul --dispatched-by top
start mate --dispatched-by haul
content "$T/g.json" "store mate" "Which store, across a carry?"
raise mate "$T/g.json" --attempt "$(attempt mate)"
CARRIED=$(jq -r '.identity' "$T/raise.out")
a=$(grounded haul reserved-step --basis "mate:${CARRIED#*/}")
start haul2 --dispatched-by haul
settled "$CARRIED" haul2
if [ -n "$a" ] && [ "$RC" -eq 4 ]; then
    pass "before a carry, a ground recorded above the settling session leaves the settle to koto"
else
    fail "haul2's settle under a running haul exited $RC: $(cat "$T/settle.out" "$T/settle.err")"
fi
printf 'haul2' | koto context add haul coord/carried-by >/dev/null 2>"$T/ctx.err" \
    || fail "haul's coord/carried-by: $(cat "$T/ctx.err")"
settled "$CARRIED" haul2
if [ -n "$a" ] && holds reserved-step "haul:$a"; then
    pass "after a takeover by carry, settle refuses the new coordinator on the old one's ground"
else
    fail "haul2's settle after the carry exited $RC: $(cat "$T/settle.out" "$T/settle.err")"
fi

# A question that waits on an anchor. The refusal's commands are what a
# session that took the anchor over runs, so koto has to take them.
koto session anchor open --harness-session qct --source startup >"$T/anchor.out" 2>&1 \
    || fail "koto session anchor open: $(cat "$T/anchor.out")"
koto session anchor open --harness-session qct2 --source startup >"$T/anchor.out" 2>&1 \
    || fail "koto session anchor open: $(cat "$T/anchor.out")"
# held <anchor> <session> [koto init flags...]: start a session the anchor holds
held() {
    local a=$1
    shift
    KOTO_ANCHOR=$a
    export KOTO_ANCHOR
    start "$@"
    unset KOTO_ANCHOR
}
held anchor-qct helm
start deck --dispatched-by anchor-qct
# helm2 takes over what helm drove, under an anchor of its own.
held anchor-qct2 helm2 --continues helm --supersede --expect-state "$BS"
a=$(grounded deck changes-scope)
content "$T/g.json" "store deck" "Which store, asked of an anchor?"
raise deck "$T/g.json" --attempt "$a"
ANCHORED=$(jq -r '.identity' "$T/raise.out")
settled "$ANCHORED" helm2
if holds changes-scope "deck:$a" \
    && jq -e --arg up "shirabe question pass-up $ANCHORED --in anchor-qct --ground changes-scope" \
        --arg basis "--in anchor-qct --basis deck:${ANCHORED#*/}" \
        '.error | (.message | contains($up) and contains($basis) and contains("Any other session leaves it there.")
                and contains("--in anchor-qct --moot"))
            and (has("moot_command") | not)' "$T/settle.out" >/dev/null; then
    pass "a session that took over an anchor is told to pass the question up in the anchor's name"
else
    fail "helm2's settle of the anchor's question exited $RC: $(cat "$T/settle.out" "$T/settle.err")"
fi
# anchored_up <session>: pass the anchor's question up from it, exit in $RC.
# The attempt is named with its session: a continued run's list holds its
# predecessors' attempts too, whose ids repeat.
anchored_up() {
    local own
    own=$(grounded "$1" changes-scope --basis "deck:${ANCHORED#*/}")
    "$SHIRABE" question pass-up "$ANCHORED" --in "$1" --ground changes-scope --attempt "$1:$own" >"$T/up.out" 2>"$T/up.err"
    RC=$?
}
for who in helm2 boss3; do
    anchored_up "$who"
    if [ "$RC" -eq 4 ] && jq -e '.error.field == "in"' "$T/up.out" >/dev/null; then
        pass "koto refuses the anchor's pass-up in the name of $who (helm2 took the anchor over, boss3 is unrelated)"
    else
        fail "$who's pass-up in its own name exited $RC: $(cat "$T/up.out" "$T/up.err")"
    fi
done
anchored_up anchor-qct
if [ "$RC" -eq 0 ] && [ "$(jq -r '.addressee' "$T/up.out")" = "person:owner" ]; then
    pass "koto takes the pass-up the refusal names, in the anchor's name"
else
    fail "the pass-up in the anchor's name exited $RC: $(cat "$T/up.out" "$T/up.err")"
fi
content "$T/g.json" "store moot" "Which store, ruled moot?"
raise deck "$T/g.json" --attempt "$(attempt deck)"
MOOT=$(jq -r '.identity' "$T/raise.out")
# mooted <session>: close that question as moot from it, exit in $RC
mooted() {
    "$SHIRABE" question settle "$MOOT" --in "$1" --moot --owner-note "not needed" --reason "ruled moot" >"$T/settle.out" 2>"$T/settle.err"
    RC=$?
}
for who in helm2 boss3; do
    mooted "$who"
    if [ "$RC" -eq 4 ] && jq -e '.error.field == "in"' "$T/settle.out" >/dev/null; then
        pass "koto refuses the anchor's moot close in the name of $who"
    else
        fail "$who's moot close in its own name exited $RC: $(cat "$T/settle.out" "$T/settle.err")"
    fi
done
mooted anchor-qct
if [ "$RC" -eq 0 ] && jq -e '.moot == true' "$T/settle.out" >/dev/null; then
    pass "koto takes the moot close the refusal names, in the anchor's name"
else
    fail "the moot close in the anchor's name exited $RC: $(cat "$T/settle.out" "$T/settle.err")"
fi

# What `pending` says of the addressee when the anchor a question waits on has
# closed. A session the anchor dispatched raises with no --to, so koto's link
# names the anchor as session:<name>; --to names it as anchor:<name>. The
# anchor was itself dispatched, which must not hide that it is one.
koto session anchor open --harness-session qct3 --source startup --observed-key qct3-key --dispatched-by anchor-qct >"$T/anchor.out" 2>&1 \
    || fail "koto session anchor open: $(cat "$T/anchor.out")"
# standing_of <session> <addressee>: the standing pending gives that addressee
standing_of() {
    "$SHIRABE" question pending --in "$1" 2>"$T/pending.err" \
        | jq -r --arg a "$2" '[.questions[] | select(.addressee == $a) | .addressee_standing] | map(. // "null") | join(",")' 2>>"$T/pending.err"
}
start tug --dispatched-by anchor-qct3
content "$T/g.json" "store tug" "Which store, asked of the anchor that dispatched this?"
raise tug "$T/g.json" --attempt "$(attempt tug)"
TUG_TO=$(jq -r '.recipient' "$T/raise.out")
content "$T/g.json" "store tug typed" "Which store, asked of that anchor by its kind?"
raise tug "$T/g.json" --attempt "$(attempt tug)" --to anchor:anchor-qct3
LIVE="$(standing_of tug session:anchor-qct3) $(standing_of tug anchor:anchor-qct3)"
koto session anchor close --key qct3-key --harness-session qct3 >"$T/anchor.out" 2>&1 \
    || fail "koto session anchor close: $(cat "$T/anchor.out")"
CLOSED="$(standing_of tug session:anchor-qct3) $(standing_of tug anchor:anchor-qct3)"
if [ "$TUG_TO" = session:anchor-qct3 ] && [ "$LIVE" = "live live" ] && [ "$CLOSED" = "stopped stopped" ]; then
    pass "an anchor a question waits on reads live while open and stopped once closed, named as a session or as an anchor"
else
    fail "a question raised to $TUG_TO read [$LIVE] before the anchor closed and [$CLOSED] after (session, then anchor): $(cat "$T/pending.err")"
fi

# --- an answer given through an app ------------------------------------------

koto init app --template "$T/two.md" >/dev/null 2>"$T/init.err" || fail "koto init app: $(cat "$T/init.err")"
# koto takes such an answer only by an option in its own record, and raise
# puts none there, so the question is recorded with koto directly.
jq -n '{
    need_kind: "ask",
    context: "The build cache is lost on every runner restart.",
    problem: "Two stores fit, and they differ in what an operator has to run.",
    options: [
        {label: "SQLite", meaning: "confirmed", description: "One file.", reason: "No server to run."},
        {label: "Postgres", meaning: "declined", description: "A server.", reason: "Shared across runners."}
    ]
}' >"$T/need-app.json"
koto decisions record app --kind escalate --outcome escalated --subject question=store \
    --subject text="Which store should the build cache use?" --subject label="app store" \
    --subject recipient=person:owner --subject need=decision --basis "app:$(attempt app)" \
    --need-file "$T/need-app.json" --by session >"$T/app.out" 2>"$T/app.err"
Q_APP=$(jq -r 'select(.id) | "\(.decision.session.id)/\(.id)"' "$T/app.out")
env -u CLAUDE_CODE_SESSION_ID -u KOTO_ANCHOR koto decisions answer app "${Q_APP##*/}" \
    --by person:owner --program desk-app --option SQLite >"$T/app-ans.out" 2>>"$T/app.err"
APP_ANS=$(jq -r '.decision.id // .id // empty' "$T/app-ans.out")
[ -n "$APP_ANS" ] || fail "koto took no answer through an app: $(cat "$T/app.out" "$T/app-ans.out" "$T/app.err")"
APP_NOTE="$(koto session dir app)/koto-verified-here"
# app_reads: every read of that question and its answer, in $T/app-*.out
app_reads() {
    "$SHIRABE" question precedent --in app --label "app store" >"$T/app-prec.out" 2>"$T/app.err"
    "$SHIRABE" question pending --in app >"$T/app-pending.out" 2>>"$T/app.err"
    "$SHIRABE" question render "$Q_APP" >"$T/app-render.out" 2>>"$T/app.err"
    RENDER_RC=$?
    APP_OPEN=$(jq --arg q "$Q_APP" '[.questions[], .needs[], .held[], .incomplete[] | select(.identity == $q)] | length' "$T/app-pending.out" 2>/dev/null)
}
# app_settle: settle a second question under the label on that answer, exit in $RC
content "$T/app2.json" "app store" "Which store should the second cache use?"
raise app "$T/app2.json" --attempt "$(attempt app)"
Q_APP2=$(jq -r '.identity // empty' "$T/raise.out")
app_settle() {
    "$SHIRABE" question settle "$Q_APP2" --in app --chosen SQLite --reason "the owner chose SQLite" \
        --basis "app:$APP_ANS" >"$T/settle.out" 2>"$T/settle.err"
    RC=$?
}
app_seen() {
    "$SHIRABE" question seen "app:$APP_ANS" --in app >"$T/seen.out" 2>"$T/seen.err"
    RC=$?
}

app_reads
if jq -e --arg q "$Q_APP" --arg b "app:$APP_ANS" '.answers | length == 1 and .[0].identity == $q and .[0].basis == $b
        and .[0].reading == "program" and .[0].program == "desk-app" and .[0].text == "SQLite"' "$T/app-prec.out" >/dev/null; then
    pass "precedent lists an answer given through an app, with its reading and the app's name"
else
    fail "precedent of an app's answer: $(cat "$T/app-prec.out" "$T/app.err")"
fi
if [ "$APP_OPEN" = 0 ] \
    && jq -e --arg q "$Q_APP" '[.unseen[] | select(.identity == $q and .reading == "program" and .program == "desk-app")] | length == 1' "$T/app-pending.out" >/dev/null \
    && jq -e --arg q "$Q_APP" '[.answered[] | select(.identity == $q)] | length == 1' "$T/app-pending.out" >/dev/null; then
    pass "pending lists that question as answered and unseen, saying which way the answer came, and not as open"
else
    fail "pending of a question answered through an app lists it open $APP_OPEN times: $(cat "$T/app-pending.out" "$T/app.err")"
fi
[ "$RENDER_RC" -eq 8 ] && pass "render refuses the question answered through an app as closed (exit 8)" \
    || fail "render of a question answered through an app exited $RENDER_RC: $(cat "$T/app-render.out")"

mv "$APP_NOTE" "$T/app-note" || fail "no $APP_NOTE to move aside"
before=$(koto decisions list app --format v1 2>/dev/null | cksum)
app_reads
if jq -e '.answers == []' "$T/app-prec.out" >/dev/null && [ "$APP_OPEN" = 1 ] && [ "$RENDER_RC" -ne 8 ] \
    && jq -e --arg q "$Q_APP" '[.unseen[], .answered[] | select(.identity == $q)] == []' "$T/app-pending.out" >/dev/null; then
    pass "where koto doesn't count the app's answer, precedent and pending leave it out and the question is open"
else
    fail "an app's answer koto doesn't count: open $APP_OPEN times, render $RENDER_RC: $(cat "$T/app-prec.out" "$T/app-pending.out" "$T/app.err")"
fi
app_seen
if [ "$RC" -eq 1 ] && jq -e '.error.field == "answer" and .error.reading == "program"' "$T/seen.out" >/dev/null; then
    pass "seen refuses an app's answer koto doesn't count here"
else
    fail "seen of an app's answer koto doesn't count exited $RC: $(cat "$T/seen.out" "$T/seen.err")"
fi
app_settle
if [ "$RC" -eq 1 ] && jq -e '.error.field == "basis"' "$T/settle.out" >/dev/null \
    && [ "$before" = "$(koto decisions list app --format v1 2>/dev/null | cksum)" ]; then
    pass "settle refuses it as a basis, and nothing was recorded"
else
    fail "settle on an app's answer koto doesn't count exited $RC: $(cat "$T/settle.out" "$T/settle.err")"
fi
mv "$T/app-note" "$APP_NOTE" || fail "could not put $APP_NOTE back"

app_seen
if [ "$RC" -eq 0 ] && jq -e '.recorded == true' "$T/seen.out" >/dev/null; then
    pass "seen marks an answer given through an app"
else
    fail "seen of an app's answer exited $RC: $(cat "$T/seen.out" "$T/seen.err")"
fi
app_settle
[ "$RC" -eq 0 ] && pass "settle takes an answer given through an app as its basis" \
    || fail "settle on an app's answer exited $RC: $(cat "$T/settle.out" "$T/settle.err")"

# The gate's own test of whose answer it is, on an app's answer in the exact
# form the koto release with koto#1286 prints: no `meaning`, the label as the
# text. The function is run from its own text, with that form for `show`.
gate_takes() {
    (
        eval "$(awk '$0 == "person_answer() {" { on = 1 } on { print } on && $0 == "}" { exit }' "$REPO/skills/work-on/scripts/decide-first-gate.sh")"
        show() { jq "$1" "$REPO/scripts/fixtures/app-answer/show.json"; }
        person_answer "$1" x
    )
}
if gate_takes . && ! gate_takes '.counted = false' && ! gate_takes 'del(.counted)'; then
    pass "decide-first-gate takes an app's answer with no meaning as the owner's only where koto counts it"
else
    fail "decide-first-gate's person_answer on an app's answer with no meaning"
fi

# --- an ask's command, and keys this version doesn't know --------------------

koto init asker --template "$T/two.md" >/dev/null 2>"$T/init.err" || fail "koto init asker: $(cat "$T/init.err")"
COMMAND='gh pr merge 12 --squash && echo "merged *12*"'
content "$T/plain.json" "merge step" "Shall the merge go ahead?"
jq --arg c "$COMMAND" '. + {command: $c}' "$T/plain.json" >"$T/cmd.json"
raise asker "$T/cmd.json" --attempt "$(attempt asker)"
Q_CMD=$(jq -r '.identity // empty' "$T/raise.out")
koto decisions content read "$Q_CMD" >"$T/cmd.bytes" 2>"$T/cmd.err"
"$SHIRABE" question render "$Q_CMD" >"$T/cmd-render.out" 2>>"$T/cmd.err"
"$SHIRABE" question pending --in asker >"$T/cmd-pending.out" 2>>"$T/cmd.err"
if [ -n "$Q_CMD" ] && [ "$(jq -r '.command' "$T/cmd.bytes")" = "$COMMAND" ] \
    && [ "$(jq -r 'keys_unsorted | last' "$T/cmd.bytes")" = command ]; then
    pass "an ask with a command is raised, and koto holds the command after every other key"
else
    fail "raise of an ask with a command: $(cat "$T/raise.out" "$T/raise.err" "$T/cmd.bytes" "$T/cmd.err")"
fi
if jq -e --arg q "$Q_CMD" --arg c "$COMMAND" '.prompts[0] | .commands[$q] == $c and (.text | contains("\n\nCommand:\n\n```\n" + $c + "\n```\n\n"))' "$T/cmd-render.out" >/dev/null \
    && jq -e --arg q "$Q_CMD" --arg c "$COMMAND" '[.questions[] | select(.identity == $q and .command == $c)] | length == 1' "$T/cmd-pending.out" >/dev/null; then
    pass "render and pending show the command as it was raised"
else
    fail "the command is not shown as raised: $(cat "$T/cmd-render.out" "$T/cmd-pending.out" "$T/cmd.err")"
fi
# The fence is longer than the command's longest run of backquotes, the run it
# ends in included, and the command is the one line between the two.
# shellcheck disable=SC2016
TICKED='ls *.md `cat list` # ```'
jq --arg c "$TICKED" '. + {command: $c}' "$T/plain.json" >"$T/ticked.json"
raise asker "$T/ticked.json" --attempt "$(attempt asker)"
Q_TICKED=$(jq -r '.identity // empty' "$T/raise.out")
"$SHIRABE" question render "$Q_TICKED" >"$T/ticked-render.out" 2>"$T/ticked.err"
if [ -n "$Q_TICKED" ] && jq -e --arg q "$Q_TICKED" --arg c "$TICKED" '.prompts[0] | .commands[$q] == $c and (.text | contains("\n\nCommand:\n\n````\n" + $c + "\n````\n\n"))' "$T/ticked-render.out" >/dev/null; then
    pass "a command holding backquotes and an asterisk is shown whole in a code block with a longer fence"
else
    fail "a command holding backquotes and an asterisk: $(cat "$T/raise.out" "$T/raise.err" "$T/ticked-render.out" "$T/ticked.err")"
fi
# A code fence at the start of a part of the ask's text is shown as typed, by
# identity and with --need, and the command stays alone in its block.
# shellcheck disable=SC2016
FENCE_IN='```sh is the first word of this context, typed as a plain part.'
# shellcheck disable=SC2016
FENCE_OUT='\`\`\`sh is the first word of this context, typed as a plain part.'
jq --arg c "$TICKED" --arg x "$FENCE_IN" '. + {command: $c, context: $x}' "$T/plain.json" >"$T/fence-ask.json"
raise asker "$T/fence-ask.json" --attempt "$(attempt asker)"
Q_FENCE=$(jq -r '.identity // empty' "$T/raise.out")
"$SHIRABE" question render "$Q_FENCE" >"$T/fence-ask.out" 2>"$T/fence-ask.err"
jq '. + {need: "reserved-step", needed: "Run the listing.", label: "fence need", options: [
    {label: "I ran it", reason: "The listing is yours to run on this host.", next: "I read the listing and go on with the merge."},
    {label: "Skip it", reason: "The merge can go ahead without the listing.", next: "I go on without the listing and say so in the report."}]}' "$T/fence-ask.json" >"$T/fence-need.json"
raise asker "$T/fence-need.json"
Q_FENCE_NEED=$(jq -r '.identity // empty' "$T/raise.out")
"$SHIRABE" question render --need "$Q_FENCE_NEED" >"$T/fence-need.out" 2>>"$T/fence-ask.err"
for form in fence-ask fence-need; do
    if jq -e --arg c "$TICKED" --arg x "$FENCE_OUT" --arg in "$FENCE_IN" '.prompts[0]
        | (.text | contains("\n\n" + $x + "\n\n") and contains("\n\nCommand:\n\n````\n" + $c + "\n````\n\n"))
        and (.questions[0].question | startswith($in + "\n\n"))' "$T/$form.out" >/dev/null; then
        pass "a code fence at the start of a part of the ask's text is shown as typed, with the command in a code block ($form)"
    else
        fail "a code fence at the start of a part of the ask's text ($form): $(cat "$T/raise.out" "$T/raise.err" "$T/$form.out" "$T/fence-ask.err")"
    fi
done
BAD_ATTEMPT=$(attempt asker)
before=$(koto decisions list asker --format v1 2>/dev/null | cksum)
jq '. + {command: "gh pr merge 12\nrm notes"}' "$T/plain.json" >"$T/bad-cmd.json"
raise asker "$T/bad-cmd.json" --attempt "$BAD_ATTEMPT"
if [ "$RC" -eq 1 ] && jq -e '.error.field == "command" and (.error.message | contains("`command`"))' "$T/raise.out" >/dev/null \
    && [ "$before" = "$(koto decisions list asker --format v1 2>/dev/null | cksum)" ]; then
    pass "a command that breaks a check is refused naming the field, and nothing is recorded"
else
    fail "raise of a command with a line break exited $RC: $(cat "$T/raise.out" "$T/raise.err")"
fi

# by_hand <keys>: hand koto that ask's stored bytes with <keys> after its
# own, as a newer shirabe would store them -> its identity in $Q_HAND
by_hand() {
    { printf '%s' "$(sed 's/}$//' "$T/cmd.bytes")"; printf ',%s}' "$1"; } >"$T/hand.bytes"
    local hash id
    hash=$( (sha256sum "$T/hand.bytes" 2>/dev/null || shasum -a 256 "$T/hand.bytes") | cut -d' ' -f1)
    id=$(koto decisions record asker --kind escalate --outcome escalated --subject question=q \
        --subject text="Shall the merge go ahead?" --subject recipient=person:owner \
        --subject label="merge step" --subject need=decision --subject packet="sha256:$hash" \
        --basis "asker:$(attempt asker)" --by session 2>"$T/hand.err" | jq -r '.id // empty')
    Q_HAND=$(koto decisions content write --file "$T/hand.bytes" asker "$id" 2>>"$T/hand.err" | jq -r '.question // empty')
    [ -n "$Q_HAND" ] || fail "koto did not take the stored bytes with $1: $(cat "$T/hand.err")"
}
by_hand '"later":{"a": 1}'
"$SHIRABE" question render "$Q_HAND" >"$T/hand.out" 2>>"$T/hand.err"
RC=$?
if [ "$RC" -eq 0 ] && jq -e --arg q "$Q_HAND" '.prompts[0] | .unknown_keys[$q] == ["later"] and (.text | contains("Not shown: this ask also holds later"))' "$T/hand.out" >/dev/null \
    && [ "$(jq -c '.prompts[0].questions[0] | del(.header)' "$T/hand.out")" = "$(jq -c '.prompts[0].questions[0] | del(.header)' "$T/cmd-render.out")" ]; then
    pass "an ask with a key this version doesn't know is rendered as the same question, the key named"
else
    fail "render of an ask with an unknown key exited $RC: $(cat "$T/hand.out" "$T/hand.err")"
fi
by_hand '"must_confirm":true'
"$SHIRABE" question render "$Q_HAND" >"$T/hand.out" 2>>"$T/hand.err"
RC=$?
"$SHIRABE" question pending --in asker >"$T/hand-pending.out" 2>>"$T/hand.err"
if [ "$RC" -eq 5 ] && jq -e '.error.code == "needs_newer_shirabe"' "$T/hand.out" >/dev/null \
    && jq -e --arg q "$Q_HAND" '[.incomplete[] | select(.identity == $q)] | length == 1 and .[0].needs_newer_shirabe == true and (.[0] | has("withdraw") | not)' "$T/hand-pending.out" >/dev/null; then
    pass "an ask with a must_ key is not rendered: it needs a newer shirabe, and no command to withdraw it is offered"
else
    fail "an ask with a must_ key: render exited $RC: $(cat "$T/hand.out" "$T/hand-pending.out" "$T/hand.err")"
fi

# --- a question raised again while the first is open ------------------------

mkdir -p "$T/as-printed"
ln -s "$SHIRABE" "$T/as-printed/shirabe"
# as_printed <command>: run a command shirabe printed, word for word -> $T/printed.out, $RC
as_printed() {
    printf '%s\n' "$1" > "$T/printed.sh"
    PATH="$T/as-printed:$PATH" bash "$T/printed.sh" >"$T/printed.out" 2>"$T/printed.err"
    RC=$?
}
is_open() { koto decisions history "$1" 2>/dev/null | jq -r '.open'; }
# first_of <session> <label> [raise args...]: a question raised there -> $FIRST
first_of() {
    local s=$1
    content "$T/again.json" "$2" "Which store, asked twice?"
    shift 2
    raise "$s" "$T/again.json" --attempt "$(attempt "$s")" "$@"
    FIRST=$(jq -r '.identity // empty' "$T/raise.out")
    [ -n "$FIRST" ] || { fail "the first question in $s: $(cat "$T/raise.out" "$T/raise.err")"; finish; }
}
# again_in <session> [raise args...]: $FIRST raised again there -> $SECOND, and
# the withdraw command and the message printed for the first
again_in() {
    local s=$1
    shift
    raise "$s" "$T/again.json" --attempt "$(attempt "$s")" --carries "$FIRST" "$@"
    SECOND=$(jq -r '.identity // empty' "$T/raise.out")
    [ -n "$SECOND" ] || { fail "$FIRST raised again in $s: $(cat "$T/raise.out" "$T/raise.err")"; finish; }
    WITHDRAW=$(jq -r '.first_still_open.withdraw_command // empty' "$T/raise.out")
    SAID=$(jq -r '.first_still_open.message // empty' "$T/raise.out")
}
# withdrawn_as_printed <what>: the printed command closes the first alone
withdrawn_as_printed() {
    as_printed "$WITHDRAW"
    if [ "$RC" -eq 0 ] && [ "$(is_open "$FIRST") $(is_open "$SECOND")" = "false true" ]; then
        pass "$1: the printed command withdraws the first and leaves the new one open"
    else
        fail "$1: [$WITHDRAW] exited $RC, first open $(is_open "$FIRST"), new open $(is_open "$SECOND"): $(cat "$T/printed.out" "$T/printed.err")"
    fi
}

start twice
first_of twice "asked twice" --to person:owner
again_in twice --to person:owner
case "$SAID" in
    *"$FIRST is still open, so both questions wait on the owner until it is withdrawn."*"Withdraw it now: "*)
        pass "raising an open question again says that both wait on the owner until the first is withdrawn" ;;
    *) fail "raising $FIRST again said [$SAID]: $(cat "$T/raise.out")" ;;
esac
withdrawn_as_printed "the same session"
FIRST_CLOSED=$FIRST
again_in twice --to person:owner
if [ "$FIRST" = "$FIRST_CLOSED" ] && jq -e --arg q "$FIRST" '.carries == $q and (has("first_still_open") | not)' "$T/raise.out" >/dev/null; then
    pass "nothing is said about withdrawing a first question that is closed already"
else
    fail "raising the closed $FIRST again printed $(cat "$T/raise.out")"
fi

# A session that took the raiser over withdraws in its own name.
first_of twice "asked before" --to person:owner
start twice2 --continues twice --supersede --expect-state "$(koto status twice 2>/dev/null | jq -r .current_state)"
again_in twice2 --to person:owner
case "$WITHDRAW" in *" --in twice2 "*) ;; *) fail "the successor's command names another session: [$WITHDRAW]" ;; esac
withdrawn_as_printed "a session that took the raiser over"

# A session koto wouldn't take the withdrawal from is told who can.
start teller
first_of teller "asked by another" --to person:owner
start asker-too
again_in asker-too --to person:owner
case "$SAID" in
    *"asker-too can't: only teller, which raised it, or a session that continues it can."*)
        pass "a session that can't withdraw the first is told who can" ;;
    *) fail "asker-too was told [$SAID]" ;;
esac
if "$SHIRABE" question withdraw "$FIRST" --in asker-too --reason "not mine" >"$T/printed.out" 2>&1; then
    fail "koto took a withdrawal of $FIRST from asker-too"
fi
withdrawn_as_printed "another session, in the raiser's name"

# The first is answered between the raise and the withdrawal.
start asked
start asking --dispatched-by asked
first_of asking "answered in between"
again_in asking
case "$SAID" in *"both questions wait for an answer"*) ;; *) fail "a question to a session said [$SAID]" ;; esac
settled "$FIRST" asked
[ "$RC" -eq 0 ] || fail "asked's answer exited $RC: $(cat "$T/settle.out" "$T/settle.err")"
as_printed "$WITHDRAW"
if [ "$RC" -eq 4 ] && [ "$(koto decisions history "$FIRST" 2>/dev/null | jq -r '.answer.outcome')" != withdrawn ]; then
    pass "a first question answered in between isn't withdrawn: koto refuses it and the answer stands"
else
    fail "withdrawing the answered $FIRST exited $RC: $(cat "$T/printed.out" "$T/printed.err")"
fi
# The message's last command, between backquotes, is the one for this case.
OTHER=$(printf '%s\n' "$SAID" | awk -F '`' '{ print $(NF - 1) }')
as_printed "$OTHER"
if [ "$RC" -eq 0 ] && [ "$(is_open "$SECOND")" = false ]; then
    pass "and the second command printed withdraws the new question"
else
    fail "[$OTHER] exited $RC: $(cat "$T/printed.out" "$T/printed.err")"
fi

# --- the twenty-question limit ---------------------------------------------

A_MANY=$(attempt many)
i=1
limit_ok=1
while [ "$i" -le 20 ]; do
    content "$T/m.json" "many $i" "Which store for runner $i?"
    raise many "$T/m.json" --attempt "$A_MANY"
    if [ "$RC" -ne 0 ]; then
        fail "question $i of 20 was refused: $(cat "$T/raise.out")"
        limit_ok=0
        break
    fi
    i=$((i + 1))
done
if [ "$limit_ok" -eq 1 ]; then
    content "$T/m.json" "many 21" "Which store for runner 21?"
    raise many "$T/m.json" --attempt "$A_MANY"
    if [ "$RC" -eq 4 ] && [ "$(jq -r '.error.field' "$T/raise.out")" = "subject.recipient" ]; then
        pass "a twenty-first open question for the owner is refused by koto (exit 4, subject.recipient)"
    else
        fail "the twenty-first question exited $RC: $(cat "$T/raise.out")"
    fi
fi

finish
