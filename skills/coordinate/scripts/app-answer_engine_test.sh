#!/usr/bin/env bash
# app-answer_engine_test.sh -- a person's answer given through an app, read by
# each script of /coordinate and scripts/misbehavior.sh that acts on whose
# answer it is, on real koto sessions in a scratch store.
#
# An answer counts as the person's when koto reads it verified, or reads it as
# given through an app (`program`) and says it counts on this machine; the
# reading alone is never enough. So each reader runs twice on one answer:
# with koto's note of what this machine recorded moved aside, where it must
# leave the answer alone and the question open, and with the note back, where
# it must take it. Both runs are made in the form this koto prints and in the
# form of the koto release with koto#1286 (testdata/app-answer.sh):
#
#   origin-hold.sh          settle takes the owner's accept of a held result,
#                           and the record's entry names the app; a reversed
#                           answer settles nothing
#   standing-provenance.sh  prints the app and `counted`; state-schema.jq's
#                           rule_class reads the rule row owner-said or not
#   unit-prs.sh             up_decision, run from its own text: an answer is
#                           no settled judgment, counted or not
#   state-decision.sh       koto_facts, run from its own text: the entry's
#                           question is closed, and its evidence names the app
#   misbehavior.sh          close --local and dismiss
#
# coord-log.sh's reader needs a run its opener holds, so
# coord-log_engine_test.sh keeps its case.
#
# A koto whose `decisions answer` has no --program (the entry floor) can't
# record such an answer: there the last cases alone run, standing-provenance.sh
# on the stored form, and the others are named as left out.
#
# Needs koto, jq and git; skips itself (exit 87) without one.
# Usage: bash skills/coordinate/scripts/app-answer_engine_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
unset KOTO_RUN_MODE CLAUDE_JOB_DIR

HERE=$(cd "$(dirname "$0")" && pwd)
REPO_ROOT=$(cd "$HERE/../../.." && pwd -P)
for bin in koto jq git; do
    command -v "$bin" >/dev/null 2>&1 || suite_skip "$bin not on PATH -- the engine cases did not run"
done
ORIG_PATH=$PATH
# test-lib.sh makes T and the counters, and puts the koto stand-in first on
# PATH; this suite needs the real koto, so PATH is put back.
. "$HERE/testdata/test-lib.sh"
T=$(cd -P "$T" && pwd -P) || exit 1
unset KOTO_STORE KOTO_COMPILED_HASH KOTO_BIN KOTO
export HOME="$T/home" KOTO_HOME="$T/home/.koto" GIT_CEILING_DIRECTORIES="$T"
mkdir -p "$HOME" "$T/work"
PATH=$ORIG_PATH
export PATH
cd "$T/work" || exit 1
d=$(koto session dir probe 2>&1) || { echo "FAIL: koto session dir failed: [$d]; no case ran"; exit 1; }
case "$d" in "$T"/*) ;; *) echo "FAIL: koto's session directory is not under $T: [$d]; no case ran"; exit 1 ;; esac

has() { case "$2" in *"$3"*) ok "$1" ;; *) bad "$1" "[$3] not in [$2]" ;; esac; }
setup() { "$@" || { bad "setup: $*" "$APP_WHY"; done_tests app-answer-engine; exit 1; }; }
. "$HERE/testdata/app-answer.sh"
setup app_forms
BASE_PATH=$PATH

RULE="Merge nothing after Friday noon."
jq -n --arg r "$RULE" '{question: "From now on, merge nothing after Friday noon?", label: "way on", standing: true,
    options: [{label: "Yes", reason: "Merges wait.", rule: $r}, {label: "No", reason: "Merges land."}]}' > "$T/app-content.json"
# row_class: the class of a rule row citing the facts in $T/facts.
row_class() {
    jq -r -L "$HERE" --arg w "$RULE" 'include "state-schema";
        {source: "decision \(.session) \(.id)", what: $w, cited: .} | rule_class' "$T/facts" 2>&1
}

if app_have; then
cat > "$T/t.md" <<'TPL'
---
name: app-answer-probe
version: "1.0"
initial_state: open
states:
  open:
    transitions:
      - target: done
  done:
    terminal: true
---
## open
Open.
## done
Done.
TPL
session() { koto init "$1" --template "$T/t.md" > /dev/null 2> "$T/app.err" || { APP_WHY="koto init $1: $(cat "$T/app.err")"; return 1; }; }
ctx_put() { printf '%s\n' "$3" | koto context add "$1" "$2" > /dev/null 2> "$T/app.err" || { APP_WHY="context add $2: $(cat "$T/app.err")"; return 1; }; }

# fn <script> <name>: a function's own text, to run it without its script's
# arguments and record.
fn() { awk -v n="$2() {" '$0 == n { on = 1 } on { print } on && $0 == "}" { exit }' "$1"; }

for form in released coming; do
    PATH="$T/app-$form:$BASE_PATH"
    export PATH

    # ---- origin-hold.sh -----------------------------------------------------
    s="hold-$form"
    setup session "$s"
    setup app_ask "$s" "Accept this result?" accept refuse
    setup app_give "$s" accept
    setup ctx_put "$s" origin_question "$AQI"
    setup ctx_put "$s" origin_hold '{"topic":"alpha","request":"req_a","leg":"work-on","status":"not_confirmed","reason":"id_differs","phrase":"not confirmed as the delegate'"'"'s"}'
    printf '#!/usr/bin/env bash\nwhile [ $# -gt 0 ]; do case "$1" in --text-file) cat "$2" >> "%s"; shift 2 ;; *) shift ;; esac; done\n' \
        "$T/entries-$form" > "$T/entry.sh"
    : > "$T/entries-$form"
    settle() { ORIGIN_HOLD_ENTRY="$T/entry.sh" bash "$HERE/origin-hold.sh" settle --session "$s" 2> "$T/err"; }
    setup app_uncount "$s"
    out=$(settle); rc=$?
    eq "$form: origin-hold leaves an app's answer koto doesn't count here" "1||" "$rc|$out|$(cat "$T/entries-$form")"
    has "$form:   ... saying the question is still open" "$(cat "$T/err")" "still open"
    eq "$form:   ... and the hold records no answer" null "$(koto context get "$s" origin_hold | jq -r .answer)"
    setup app_recount
    out=$(settle); rc=$?
    eq "$form: origin-hold takes the owner's accept given through an app" "0|settled=accept" "$rc|$out"
    eq "$form:   ... and the hold records it" accept "$(koto context get "$s" origin_hold | jq -r .answer)"
    has "$form:   ... and the entry names the app" "$(cat "$T/entries-$form")" "The answer came through an app, desk-app."

    # A reversed answer never settles a hold. koto refuses to reverse an
    # answer, so the answer stays the owner's; a koto that records the
    # reversal instead must leave the hold as it was.
    s="reversed-$form"
    setup session "$s"
    setup app_ask "$s" "Accept this result?" accept refuse
    setup app_give "$s" accept
    setup ctx_put "$s" origin_question "$AQI"
    setup ctx_put "$s" origin_hold '{"topic":"alpha","request":"req_a","leg":"work-on","status":"not_confirmed","reason":"id_differs","phrase":"not confirmed as the delegate'"'"'s"}'
    : > "$T/entries-$form"
    koto decisions reverse "$s" "$AA" --in "$s" --by person:owner --surface relay --reason "changed my mind" > "$T/rev" 2>&1
    rc=$?
    echo "measured, $form: reverse exit $rc; the answer reads $(koto decisions show "$s" "$AA" | jq -c '[.status, .reading, .counted]'), its question open=$(koto decisions history "$AQI" | jq -c .open)"
    if [ "$rc" = 0 ]; then
        out=$(settle); rc=$?
        eq "$form: origin-hold settles nothing on a reversed app's answer" "1||" "$rc|$out|$(cat "$T/entries-$form")"
        eq "$form:   ... and the hold records no answer" null "$(koto context get "$s" origin_hold | jq -r .answer)"
    else
        has "$form: koto refuses to reverse an app's answer" "$(cat "$T/rev")" reverses_answer
        eq "$form:   ... which stays in effect" in-effect "$(koto decisions show "$s" "$AA" | jq -r .status)"
    fi

    # ---- standing-provenance.sh and the class of the row ----------------------
    s="rule-$form"
    setup session "$s"
    setup app_ask "$s" "From now on, merge nothing after Friday noon?" Yes No
    setup app_give "$s" Yes
    facts() { bash "$HERE/standing-provenance.sh" "$s" "$AA" > "$T/facts" 2> "$T/err"; jq -c '[.reading, .program, .counted, .decider.surface, .rule]' "$T/facts"; }
    setup app_uncount "$s"
    WANT="[\"program\",\"desk-app\",false,\"program\",\"$RULE\"]"
    eq "$form: standing-provenance says koto doesn't count the answer here" "$WANT" "$(facts)"
    eq "$form:   ... and the rule row reads inferred" inferred "$(row_class)"
    setup app_recount
    WANT="[\"program\",\"desk-app\",true,\"program\",\"$RULE\"]"
    eq "$form: standing-provenance says koto counts it" "$WANT" "$(facts)"
    eq "$form:   ... and the rule row reads owner-said" owner-said "$(row_class)"

    # ---- unit-prs.sh, on the same answer --------------------------------------
    mkdir -p "$T/up"
    cat > "$T/up/coord-log.sh" <<'LOG'
#!/usr/bin/env bash
echo '{"timestamp": "2000-01-01T00:00:00.000Z"}'
LOG
    up() {
        (
            eval "$(fn "$HERE/unit-prs.sh" up_decision)"
            OFF_PATH_PROVENANCE="$HERE/standing-provenance.sh"
            HERE="$T/up"
            UP_TS_JQ='def ts: .;'
            up_decision "$s" "$AA" alpha manager "$T/up/out"
            echo "$?|$UP_DEC_SLUG"
        )
    }
    eq "$form: unit-prs takes no app's answer as a decision to close a unit" "1|not-settled" "$(up)"
    setup app_uncount "$s"
    eq "$form:   ... nor one koto doesn't count here" "1|not-settled" "$(up)"
    setup app_recount

    # ---- state-decision.sh ------------------------------------------------------
    s="decide-$form"
    setup session "$s"
    setup app_ask "$s" "Which store?" SQLite Postgres
    setup app_give "$s" SQLite
    koto_facts_of() {
        (
            eval "$(fn "$HERE/state-decision.sh" koto_facts)"
            WD="$T"
            lib_die2() { echo "die: $*"; exit 2; }
            history_of() { koto decisions history "$1" > "$WD/history.json"; }
            koto_read() { local o=$1; shift; koto "$@" > "$o"; }
            koto_facts "$AQI" || { echo open; exit; }
            echo "$KO_AS:$KO_AID$KO_VIA: $KO_O|$KO_BY"
        )
    }
    setup app_uncount "$s"
    eq "$form: state-decision reads the question open where koto doesn't count the answer" open "$(koto_facts_of)"
    setup app_recount
    eq "$form: state-decision reads the owner's answer, and names the app" \
        "$s:$AA (given through an app, desk-app): SQLite|person owner" "$(koto_facts_of)"

    # ---- misbehavior.sh -----------------------------------------------------------
    mkdir -p "$T/mb-$form"
    # In a subshell: the suite's library has its own ok, bad and stand-in gh.
    (
        . "$REPO_ROOT/scripts/lib/misbehavior-testlib.sh" || exit 2
        mbt_setup "$T/mb-$form"
        MB="$REPO_ROOT/scripts/misbehavior.sh"
        G=acme/gadgets
        # one <option> <other option> <mode...>: a finding, the owner's
        # question on it, and the answer read uncounted, then counted.
        one() {
            local opt=$1 other=$2 f sn="mb-$1-$form"
            shift 2
            session "$sn" || { echo "setup: $APP_WHY"; return; }
            f=$("$MB" open --repo "$G" --observed "Closed the run with no $opt report." --subject worker-one --opener coord-one 2>&1)
            f=${f#opened=}
            app_ask "$sn" "Close this finding here?" "$opt" "$other" || { echo "setup: $APP_WHY"; return; }
            "$MB" asked --repo "$G" --finding "$f" --to person --outcome raised --question "$AQI" > /dev/null 2>&1
            app_give "$sn" "$opt" && app_uncount "$sn" || { echo "setup: $APP_WHY"; return; }
            echo "$opt uncounted: $("$MB" "$1" --repo "$G" --finding "$f" ${2+"$2"} --answer "$sn/$AA" 2>&1)"
            echo "$opt then: $("$MB" read --repo "$G" --finding "$f" --json | jq -r .state)"
            app_recount || { echo "setup: $APP_WHY"; return; }
            echo "$opt counted: $("$MB" "$1" --repo "$G" --finding "$f" ${2+"$2"} --answer "$sn/$AA" 2>&1 | sed 's/ answered_at=.*//')"
        }
        one local-close dismiss close --local
        one dismiss local-close dismiss
    ) > "$T/mb.out" 2> "$T/mb.err"
    cat > "$T/mb.want" <<'WANT'
local-close uncounted: refused=answer-mismatch
local-close then: open
local-close counted: close=local
dismiss uncounted: refused=answer-mismatch
dismiss then: open
dismiss counted: dismissed
WANT
    eq "$form: misbehavior takes a person's answer to a finding only when koto says it counts on this machine" \
        "$(cat "$T/mb.want")" "$(cat "$T/mb.out")"
done
PATH=$BASE_PATH
else
    echo "left out: every case that records an answer through an app (this koto's decisions answer has no --program)"
fi

# ---- the stored form, on any koto ---------------------------------------------
mkdir -p "$T/stored"
{
    printf '#!/usr/bin/env bash\nREAL=%q\nD=%q\n' "$APP_KOTO" "$T"
    cat <<'SH'
case "${1-} ${2-}" in
    "decisions show") cat "$D/stored/show.json" ;;
    "decisions content") cat "$D/app-content.json" ;;
    *) exec "$REAL" "$@" ;;
esac
SH
} > "$T/stored/koto"
chmod +x "$T/stored/koto"
for c in true false; do
    jq -c --argjson c "$c" '.counted = $c | .governs = $c | .option = "Yes" | .decision.subject = {text: "Yes", option: "Yes"}' \
        "$REPO_ROOT/scripts/fixtures/app-answer/show.json" > "$T/stored/show.json"
    PATH="$T/stored:$PATH" bash "$HERE/standing-provenance.sh" asker 000000000004 > "$T/facts" 2> "$T/err"
    want=inferred
    [ "$c" = true ] && want=owner-said
    got=$(jq -r '"\(.program)|\(.counted)|\(.rule)"' "$T/facts")
    eq "stored form, counted $c: the reader prints it and the row reads $want" "desk-app|$c|$RULE|$want" "$got|$(row_class)"
done

done_tests app-answer-engine
