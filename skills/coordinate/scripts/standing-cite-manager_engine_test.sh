#!/usr/bin/env bash
# standing-cite-manager_engine_test.sh -- a manager's rule row citing the
# owner's verified standing answer held in another session, on real koto
# sessions of the shipped coordinate.md
# (docs/plans/PLAN-coordinator-standing-rule-provenance.md, step 11). The
# director D is a plain koto session that holds record/meta; the manager M is
# a coordinate run bound to a request leg D created, opened after D. The
# owner's answers held in D answer questions raised in the session WK, and
# the one held in M answers a question raised in WM: koto records an answer
# in the session it is given in, never in the asker's. "Nothing written"
# means every record/ key but the entries byte-identical by cmp, and no key
# added. Prints one line per criterion:
#   1. M's row citing the owner's verified standing answer held in D, its
#      What the chosen option's rule, writes and reads owner-said, in-force,
#      confirm false, owner "owner" and pointer {"decision": "D <id>"}; the
#      same row seeded in D's own record reads the same object but for
#      standing and set;
#   2. with decisions show and decisions content read failing for every
#      session but M's, M's write citing D's answer exits 65 naming
#      unreadable, koto's failure and the inferred form, nothing written; a
#      row with that Source seeded in M's record reads unreadable twice over,
#      its why starting `koto can't read the decision:`;
#   3. under the same wrapper, the ruling written as an inferred row reads
#      inferred, unconfirmed, confirm true, the handover lists it awaiting
#      confirmation, and --rules --counts prints inferred 1 and owner-said 0;
#   4. under the same wrapper, the owner's answer held in M still reads
#      owner-said and writes; a record citing both reads the D row
#      unreadable and the M row owner-said;
#   5. an answer held in D to an unmarked question, one choosing an option
#      that sets no rule, one whose rule isn't the What and one a later
#      answer replaced each read inferred for M with pairwise-distinct whys,
#      and each write exits 65; the same answer read from a copy of the store
#      under another KOTO_HOME reads inferred;
#   6. scripts/check-template-compat.sh passes against the base branch's
#      coordinate.compat.json, compat unchanged while the template keeps the
#      base's structure.
#
# Criteria 1 and 5 read D's decisions from M, so they wait on koto's
# cross-session decision read: the suite probes it with a `decisions show` of
# D's decision, and on a koto where that fails it names them left out.
# Criterion 1 runs on one host; its cross-session form waits on that read.
#
# Every koto call runs on a store under this suite's scratch directory: the
# guard (scripts/lib/koto-test-guard.sh) unsets every KOTO_SESSION_* variable
# and KOTO_SESSIONS_BASE, HOME and KOTO_HOME are set under the scratch
# directory, and `koto session dir` must name a directory there before the
# first koto command, or the suite stops. niwa is a fake that answers
# not-dispatched.
#
# The owner's answers come from recorded harness sessions, as
# standing-provenance_engine_test.sh records them, in a folder of their own
# under .claude/projects/ in the account home scripts/lib/test-account-home.sh
# picks, removed at exit. Where it picks none, each case that needs a record
# prints a SKIP line.
#
# Needs koto, jq, git and, for criteria 1, 4 and 5, a shirabe with `question
# answer` (SHIRABE_BIN, else the tree's target/release/shirabe, else PATH);
# skips itself (exit 87) without koto, which run-tests.sh --engine turns into a
# failure.
# Usage: bash skills/coordinate/scripts/standing-cite-manager_engine_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

# The suite stands in for an attended harness session: a run mode inherited
# from the session running it would refuse every answer before koto checks it.
unset KOTO_RUN_MODE CLAUDE_CODE_SESSION_ATTENDED CLAUDE_CONFIG_DIR

HERE=$(cd "$(dirname "$0")" && pwd)
REPO_ROOT=$(cd "$HERE/../../.." && pwd -P)
for bin in koto jq git; do
    command -v "$bin" >/dev/null 2>&1 || suite_skip "$bin not on PATH -- the engine cases did not run"
done
REAL_KOTO=$(command -v koto)
ORIG_PATH=$PATH
# test-lib.sh makes the scratch directory T, the gh DB helpers and the
# ok/bad counters. It puts testdata/ (the koto stand-in) first on PATH; this
# suite needs the real koto, so PATH is rebuilt below.
. "$HERE/testdata/test-lib.sh"
T=$(cd -P "$T" && pwd -P) || exit 1
. "$REPO_ROOT/scripts/lib/test-account-home.sh"
# shellcheck disable=SC2016 # expanded when the exit hook runs
ktg_on_exit '[ -z "$RECORDS" ] || { chmod -R u+rwx "$RECORDS"; rm -rf "$RECORDS"; }; case "$T" in */coordinate-test.*) rm -rf "$T" ;; esac'
SHIRABE=
if [ -n "${SHIRABE_BIN:-}" ] && [ -x "$SHIRABE_BIN" ]; then SHIRABE=$SHIRABE_BIN
elif [ -x "$REPO_ROOT/target/release/shirabe" ]; then SHIRABE="$REPO_ROOT/target/release/shirabe"
else SHIRABE=$(command -v shirabe); fi
# Where the owner's harness records go: scripts/lib/test-account-home.sh.
records_home_choose "$T" "$REAL_KOTO" "$SHIRABE"
case $? in
    0) ;;
    1) bad "the harness records" "$RECORDS_WHY" ;;
    *) echo "FAIL: $RECORDS_WHY; no case ran"; exit 1 ;;
esac
if [ -n "$RECORDS_HOME" ]; then
    records_dir_make shirabe-standing-cite-manager-test || { echo "FAIL: $RECORDS_WHY; no case ran"; exit 1; }
fi
unset KOTO_STORE KOTO_COMPILED_HASH NIWA_BIN CLAUDE_CODE_SESSION_ID NIWA_LOOKUP_SECONDS FORGE_READ_SECONDS KOTO_BIN
export HOME="$T/home" KOTO_HOME="$T/home/.koto" GIT_CEILING_DIRECTORIES="$T"
mkdir -p "$HOME" "$T/bin" "$T/fake" "$T/kbin" "$T/mode"
cat > "$T/fake/niwa" <<EOF
#!/bin/sh
printf '%s\n' "\$*" >> "$T/niwa.calls"
printf '%s\n' '{"schema":"niwa.authority.check/v1","state":"not-dispatched","reason":"no-mapping","grant":[]}'
EOF
chmod +x "$T/fake/niwa"
export COORD_TESTDATA="$HERE/testdata"
cat > "$T/bin/gh" <<'EOF'
#!/usr/bin/env bash
. "$COORD_TESTDATA/gh" "$@"
EOF
chmod +x "$T/bin/gh"
PATH="$T/fake:$T/bin:$ORIG_PATH"
export PATH

d=$(koto session dir probe 2>&1) || { echo "FAIL: koto session dir failed: [$d]; no case ran"; exit 1; }
case "$d" in
    "$T"/*) ;;
    *) echo "FAIL: koto's session directory is not under $T: [$d]; no case ran"; exit 1 ;;
esac

# The KOTO_BIN wrapper: it logs each call's arguments to $T/mode/calls, then
# answers from the files under $T/mode the test leaves there, and runs the
# real koto for anything they don't name:
#   only       `decisions show S ...` exits 2 for every S but the one named
#   only-sid   `decisions content read <sid>/<id>` exits 2 for every <sid>
#              not listed, one per line
# The answer M holds answers a question raised in WM (koto never records an
# answer in the asker's session), so reading M's own answer reads WM's
# question; WM's session id is listed beside M's for that read alone.
KB_PATH="$T/kbin/koto"
{ printf '#!/usr/bin/env bash\n'
  printf 'REAL=%q\nM=%q\n' "$REAL_KOTO" "$T/mode"
  cat <<'EOF'
printf '%s\n' "$*" >> "$M/calls"
case "${1:-} ${2:-}" in
    "decisions show")
        if [ -f "$M/only" ] && [ "${3:-}" != "$(cat "$M/only")" ]; then
            echo '{"code":"session_unreadable","command":"decisions show","error":"another session is not read (stand-in)"}' >&2
            exit 2
        fi ;;
    "decisions content")
        if [ "${3:-}" = read ] && [ -f "$M/only-sid" ] && ! grep -qxF -- "${4%%/*}" "$M/only-sid"; then
            echo '{"code":"session_unreadable","command":"decisions content read","error":"another session is not read (stand-in)"}' >&2
            exit 2
        fi ;;
esac
exec "$REAL" "$@"
EOF
} > "$KB_PATH"
chmod +x "$KB_PATH"
# mode_clear: the wrapper answers nothing itself.
mode_clear() { rm -f "$T/mode"/*; }

# koto's recorded command environment hides this harness's stand-in variables
# from the commands koto runs; the knob keeps the old environment where the
# koto accepts it (scripts/lib/koto-legacy-env.sh; temporary, #483).
. "$REPO_ROOT/scripts/lib/koto-legacy-env.sh"
koto_legacy_env_enable
# session_seed and koto_store_ready.
. "$HERE/testdata/engine-session.sh"
. "$HERE/testdata/engine-tick.sh"    # pass_next: koto next, ticking on while reconcile_pass is pending
. "$HERE/testdata/engine-why.sh"
why_on_fail bad

# koto refuses a --var value outside its allowlist (a `+` in a checkout's
# path, for one), so PLUGIN_ROOT is a symlink to the repository.
ln -s "$REPO_ROOT" "$T/plugin"
PR="$T/plugin"
PS="$PR/skills/coordinate/scripts"
TPL="$PR/skills/coordinate/koto-templates/coordinate.md"
WD="$T/work"
mkdir -p "$WD"
(cd "$WD" && git init -q && git remote add origin https://github.com/acme/widgets.git)

# One line per criterion: need records what failed, crit keeps the line under
# its number and report prints them, 1 to 6.
WHY=
need() { [ "$2" = "$3" ] || WHY="$WHY; $1: want [$2], got [$3]"; }
needf() { WHY="$WHY; $1"; }
crit() { local n=${1%%.*}; printf -v "CM_$n" '%s' "$1"; printf -v "CW_$n" '%s' "$WHY"; WHY=; }
LEFT=" "
LEFT_WHY=
# A criterion whose every case needs a harness record, with nowhere to write
# one, printed its SKIP line where it ran; report prints nothing more for it.
RECORD_LEFT=" "
report() {
    local n m w
    for n in 1 2 3 4 5 6; do
        case "$LEFT" in *" $n "*) echo "left out $n: $LEFT_WHY"; continue ;; esac
        case "$RECORD_LEFT" in *" $n "*) continue ;; esac
        m="CM_$n" w="CW_$n"
        [ -n "${!m-}" ] || { bad "criterion $n" "no case reached it"; continue; }
        if [ -z "${!w}" ]; then ok "${!m}"; else bad "${!m}" "${!w#; }"; fi
    done
}
stop() { bad "$1" "${2-}"; done_tests standing-cite-manager-engine; exit 1; }

# ---- helpers ---------------------------------------------------------------
cat > "$T/t.md" <<'EOF'
---
name: cite-manager-probe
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
EOF
new_session() { koto init "$1" --template "$T/t.md" "${@:2}" > /dev/null 2> "$T/init.err" || needf "koto init $1 failed: $(cat "$T/init.err")"; }
# decide <session> <args>...: koto decisions record; its id in DECID.
decide() {
    local s=$1
    shift
    DECID=
    koto decisions record "$s" --kind judgment --outcome settled "$@" > "$T/rec" 2> "$T/rec.err" \
        || { needf "koto decisions record $s failed: $(cat "$T/rec" "$T/rec.err")"; return 1; }
    DECID=$(jq -r '.id // empty' "$T/rec")
}
ctx() { (cd "$WD" && koto context get "$1" "$2" 2>/dev/null); }
put() { (cd "$WD" && koto context add "$1" "$2" --from-file "$3"); }
# open_run <session> <roadmap name> [koto-open.sh flags...]: a coordinate run
# of ROADMAP-<name>.md, its record seeded empty.
open_run() {
    local s=$1 n=$2
    shift 2
    # shellcheck disable=SC2016 # a jq program
    db '.files["acme/widgets"]["main:docs/roadmaps/ROADMAP-\($n).md"] = $r' --arg n "$n" \
        --arg r "$(printf -- '---\nstatus: Active\n---\n\n# Roadmap\n\n## Features\n\n### Feature 1: first\n**Dependencies:** None\n**Status:** In progress\n')"
    jq -nc --arg r "docs/roadmaps/ROADMAP-$n.md" --arg p "$PR" '[["SCOPE", "roadmap"], ["ROADMAP", $r],
        ["HOST_REPO", "acme/widgets"], ["ROADMAP_FORM", "feature"], ["PLUGIN_ROOT", $p]]' > "$T/vars-$s.json"
    (cd "$WD" && bash "$PR/scripts/koto-open.sh" "$s" "$TPL" "$T/vars-$s.json" "$@") > "$T/open.out" 2> "$T/open.err" \
        || { needf "the run $s opens: $(cat "$T/open.out" "$T/open.err")"; return 1; }
    (cd "$WD" && session_seed "$s" "$(record_json roadmap "$n")" 2026-10-20T08:00:00Z) \
        || { needf "the run $s's record is seeded"; return 1; }
    # A write needs a found record (coord-log.sh run-facts): tick once so the
    # run passes record_find, as a live run does before it writes anything.
    local st
    st=$( (cd "$WD" && pass_next "$s" --no-cleanup 2> "$T/tick.err") | jq -r '.state // empty')
    [ "$st" = reconcile ] || { needf "the run $s finds its record: at [$st] $(cat "$T/tick.err")"; return 1; }
}
# snap <session>: the record's key list, and every key but an entry as hex.
snap() {
    local k
    (cd "$WD" && koto context list "$1" --prefix record/) > "$T/snap.keys" 2>/dev/null || { echo unreadable; return; }
    cat "$T/snap.keys"
    for k in $(jq -r '.[] | select(startswith("record/entries/") | not)' "$T/snap.keys"); do
        printf '%s %s\n' "$k" "$(ctx "$1" "$k" | od -An -tx1 | tr -d ' \n')"
    done
}
# KB names the koto state-stored-set.sh runs (KOTO_BIN), or nothing for the
# real one on PATH.
KB=
sss() { if [ -n "$KB" ]; then KOTO_BIN="$KB" bash "$PS/state-stored-set.sh" "$@"; else bash "$PS/state-stored-set.sh" "$@"; fi; }
# wtry <session> <args...>: one write as <session>, its exit in RC, stdout in
# $T/out, stderr in $T/err; NOTHING is yes when the record's snapshots before
# and after are byte-identical by cmp.
wtry() {
    local s=$1
    shift
    snap "$s" > "$T/snap.before"
    (cd "$WD" && sss --session "$s" "$@") > "$T/out" 2> "$T/err"
    RC=$?
    snap "$s" > "$T/snap.after"
    if cmp -s "$T/snap.before" "$T/snap.after"; then NOTHING=yes; else NOTHING=no; fi
}
refused() {
    need "$1: exit" "$2" "$RC"
    grep -qF -- "$3" "$T/err" || needf "$1: stderr lacks [$3]: $(cat "$T/err")"
    need "$1: nothing written" yes "$NOTHING"
}
written() { need "$1: exit" 0 "$RC$(cat "$T/err")"; need "$1: written" no "$NOTHING"; }
rules() { local s=$1; shift; (cd "$WD" && sss --session "$s" --rules "$@"); }
last_id() { ctx "$1" record/standing | jq -r '.[-1].standing'; }
empty_standing() { printf '[]' > "$T/empty.json"; put "$1" record/standing "$T/empty.json" > /dev/null; }
# readrow <session> <source> <what>: --rules --id of a rule row citing
# <source>, put in the record as s99 and taken out again; its object in
# $T/view.json.
readrow() {
    local s=$1 src=$2 what=$3
    ctx "$s" record/standing > "$T/standing.keep" || printf '[]' > "$T/standing.keep"
    jq -e 'type == "array"' "$T/standing.keep" > /dev/null 2>&1 || printf '[]' > "$T/standing.keep"
    jq -c --arg src "$src" --arg w "$what" \
        '. + [{standing: "s99", kind: "rule", on: "", until: "", what: $w, owner: "", relayed_by: "", set: "2026-10-20T09:00Z", source: $src}]' \
        "$T/standing.keep" > "$T/standing.read"
    put "$s" record/standing "$T/standing.read" > /dev/null || needf "cannot put the row citing $src in $s"
    rules "$s" --id s99 > "$T/view.json" 2> "$T/view.err" || needf "--rules --id s99 in $s fails: $(cat "$T/view.err")"
    put "$s" record/standing "$T/standing.keep" > /dev/null || needf "cannot put $s's Standing back"
}
# view <jq flags and filter>: jq over the last --rules object read.
view() { jq "$@" "$T/view.json" 2>&1; }
# sid <session>: the session id koto lists for it.
sid() { koto session list 2> /dev/null | jq -r --arg n "$1" '[.[] | select(.id == $n) | .session_id][0] // empty'; }

# The owner's answers (standing-provenance_engine_test.sh's harness records).
RULE_YES="Merge nothing after Friday noon."
# qcontent <file> <label> <mark>: the question's content; <mark> true marks
# the question and gives Yes the rule RULE_YES; No never sets one.
qcontent() {
    jq -n --arg l "$2" --argjson q "$3" '{
        context: "Two lanes merged on a Friday evening last month, and both broke the build.",
        problem: "Nothing says when a merge may land, so each lane decides for itself.",
        question: "From now on, merge nothing after Friday noon?",
        options: [
            ({label: "Yes", reason: "Merges wait for Monday, when somebody is around to fix them.", next: "I hold every merge from Friday noon to Monday."} + (if $q then {rule: "Merge nothing after Friday noon."} else {} end)),
            {label: "No", reason: "Merges land whenever checks pass.", next: "I go on merging as each unit turns green."}
        ],
        ground: "It binds every lane.",
        waiting: [],
        label: $l
    } + (if $q then {standing: true} else {} end)' > "$1"
}
# oraise <asker> <label> <mark>: a question raised in <asker> on an undecided
# attempt, to the owner; its identity in QID.
oraise() {
    local a
    QID=
    qcontent "$T/q.json" "$2" "$3"
    "$SHIRABE" question attempt --in "$1" --what "when a merge may land" --result undecided > "$T/att.out" 2> "$T/att.err" \
        || { needf "an attempt in $1: $(cat "$T/att.out" "$T/att.err")"; return 1; }
    a=$(jq -r '.id // empty' "$T/att.out")
    "$SHIRABE" question raise --in "$1" --content "$T/q.json" --attempt "$a" --to person:owner > "$T/raise.out" 2> "$T/raise.err" \
        || { needf "raise $2 in $1: $(cat "$T/raise.out" "$T/raise.err")"; return 1; }
    QID=$(jq -r '.identity // empty' "$T/raise.out")
}
harness_id() {
    od -An -N16 -tx1 /dev/urandom | tr -d ' \n' \
        | sed 's/^\(........\)\(....\)\(....\)\(....\)\(............\)$/\1-\2-\3-\4-\5/'
}
# oanswer <identity> <label picked> <session> [render]: the owner's answer
# from a recorded harness session, given in <session>; ANS_S and ANS_ID name
# it. With [render], the prompt is opened from that earlier render, since
# render refuses a question already answered.
oanswer() {
    local h now
    ANS_S='' ANS_ID=''
    [ -n "$RECORDS" ] || { needf "no folder for the harness records"; return 1; }
    if [ -n "${4:-}" ]; then
        cp "$4" "$T/render.out" || { needf "cannot copy the render $4"; return 1; }
    else
        "$SHIRABE" question render "$1" > "$T/render.out" 2> "$T/render.err" || { needf "render $1: $(cat "$T/render.err")"; return 1; }
    fi
    # The call must come no earlier than the question was raised.
    sleep 1
    h=$(harness_id)
    now=$(date -u +%Y-%m-%dT%H:%M:%S.000Z)
    jq -c --slurpfile r "$T/render.out" --arg h "$h" --arg pick "$2" --arg now "$now" '
        ($r[0].prompts[0].questions) as $qs
        | if .type == "assistant" then
              .message.content[0].input.questions = $qs
              | .wireToolInputs["toolu_ZQXMARKERcall000000000001"].questions = $qs
          else
              .toolUseResult.questions = $qs
              | .toolUseResult.answers = {($qs[0].question): $pick}
          end
        | .timestamp = $now | .session_id = $h | .sessionId = $h' "$FIXTURE" > "$RECORDS/$h.jsonl" \
        || { needf "cannot write the harness record"; return 1; }
    CLAUDE_CODE_SESSION_ID="$h" "$SHIRABE" question answer "$1" --in "$3" > "$T/answer.out" 2> "$T/answer.err" \
        || { needf "answer $1 in $3: $(cat "$T/answer.out" "$T/answer.err")"; return 1; }
    ANS_S=$(jq -r '.session // empty' "$T/answer.out")
    ANS_ID=$(jq -r '.id // empty' "$T/answer.out")
    need "the answer to $1 is held in $3" "$3" "$ANS_S"
}
FIXTURE="$REPO_ROOT/scripts/fixtures/question-commands/accepted.jsonl"
# cited_inferred <label> <source> <what>: M's row citing <source> reads
# inferred, its why in CWHY, and M's write citing it exits 65 naming
# inferred with nothing written.
cited_inferred() {
    readrow "$M" "$2" "$3"
    need "$1: reads inferred, to confirm" "inferred|unconfirmed|true" "$(view -r '"\(.class)|\(.status)|\(.confirm)"')"
    CWHY=$(view -r .why)
    wtry "$M" --standing rule --what "$3" --source "$2"
    refused "$1: the write" 65 "reads inferred, not owner-said or dispatcher-said ($CWHY)"
}

# ---- the sessions --------------------------------------------------------------
D=coordinate-roadmap-director-20261020T080000Z
WK=citem-asker
WM=citem-asker-m
M=coordinate-roadmap-citem-20261020T090000Z
REASON_D="Merge only after the nightly suite passes"

db_init
koto_store_ready || stop "this koto has the session store's features" "koto lacks context list --prefix or session import"
# D is a coordinate run of its own, so its record (record/meta included) reads
# through --rules the way M's does.
open_run "$D" director || stop "D opens" "${WHY#; }"
decide "$D" --by session --reason "$REASON_D" --subject what=merge; DID=$DECID
new_session "$WK"
new_session "$WM"
REQ=$(cd "$WD" && koto request create --role coordinate --template coordinate.md --inputs '{}' \
    --requested-by "$D" --coordinator-of-record "$D" 2> "$T/req.err" | jq -r '.request_id // empty')
[ -n "$REQ" ] || needf "D's request: $(cat "$T/req.err")"
# M is created after the session its leg names.
sleep 1
open_run "$M" citem --koto-leg "$REQ:coordinate" || stop "M opens on D's leg" "${WHY#; }"
[ -z "$WHY" ] || stop "the sessions are built" "${WHY#; }"
need "M's dispatched-by link to D is the leg's" leg "$(ctx "$M" "koto/links/dispatched-by/$D" | jq -r '.via // empty')"
MSID=$(sid "$M")
WMSID=$(sid "$WM")
[ -n "$MSID" ] && [ -n "$WMSID" ] || needf "koto lists no session id for $M or $WM"
[ -z "$WHY" ] || stop "the link and session ids are as built" "${WHY#; }"

# The cross-session decision read: a show of D's decision, outside D.
XS=1
if ! (cd "$WD" && koto decisions show "$D" "$DID") > "$T/probe.out" 2> "$T/probe.err" \
        || [ "$(jq -r '.status // empty' "$T/probe.out")" != in-effect ]; then
    XS=0
    LEFT=" 1 5 "
    LEFT_WHY="it waits on koto's cross-session decision read, and this koto's show of $D's decision fails: $(head -c 200 "$T/probe.err")"
fi

# ---- the owner's answers -----------------------------------------------------
# Held in D, each answering a question raised in WK: DA the marked question's
# Yes, DU an unmarked question's Yes, DN the marked question's No (no rule),
# DR the marked question's Yes a later answer DR2 replaced. Held in M,
# answering a question raised in WM: MA the marked question's Yes.
DA='' DU='' DN='' DR='' MA='' OWNER_SKIP=''
if [ -z "$SHIRABE" ] || ! "$SHIRABE" question answer --help > /dev/null 2> "$T/probe.err"; then
    OWNER_WHY="no shirabe with \`question answer\` (SHIRABE_BIN, target/release/shirabe or PATH); build the branch's (cargo build --release)"
elif [ -z "$RECORDS" ]; then
    OWNER_WHY='' OWNER_SKIP=1
else
    oraise "$WK" citem-marked true && oanswer "$QID" Yes "$D" && DA=$ANS_ID
    oraise "$WK" citem-unmarked false && oanswer "$QID" Yes "$D" && DU=$ANS_ID
    oraise "$WK" citem-no true && oanswer "$QID" No "$D" && DN=$ANS_ID
    if oraise "$WK" citem-replaced true && oanswer "$QID" Yes "$D"; then
        DR=$ANS_ID
        cp "$T/render.out" "$T/replaced.render"
        oanswer "$QID" Yes "$D" "$T/replaced.render" || DR=''
    fi
    oraise "$WM" citem-own true && oanswer "$QID" Yes "$M" && MA=$ANS_ID
    OWNER_WHY=${WHY#; }
    WHY=
fi
# The citation the fallback criteria read: D's owner's answer, or D's session
# decision when no answer was recorded (the wrapper fails its show either way).
DCITE="decision $D ${DA:-$DID}"

# ---- 1 ----------------------------------------------------------------------
if [ "$XS" = 1 ]; then
    if [ -n "$OWNER_SKIP" ]; then
        skip_record "1. a manager's row citing the owner's verified standing answer held in the director's session"
        RECORD_LEFT="${RECORD_LEFT}1 "
    elif [ -z "$DA" ]; then
        needf "the owner's answer held in D: ${OWNER_WHY:-not recorded}"
    else
        wtry "$M" --standing rule --what "$RULE_YES" --source "decision $D $DA"
        written "M's row citing the owner's verified standing answer held in D"
        N1=$(last_id "$M")
        rules "$M" --id "$N1" > "$T/m1.json" 2> "$T/m1.err" || needf "--rules --id $N1 in M: $(cat "$T/m1.err")"
        need "  ... it reads owner-said, in force, nothing to confirm, owner owner, the decision's pointer" \
            "$(jq -cn --arg p "$D $DA" '["owner-said", "in-force", false, "owner", {decision: $p}]')" \
            "$(jq -c '[.class, .status, .confirm, .owner, .pointer]' "$T/m1.json" 2>&1)"
        # The same row, seeded in D's own record under another id and Set.
        ctx "$M" record/standing | jq -c --arg n "$N1" '[.[] | select(.standing == $n) | .standing = "s99" | .set = "2026-10-20T09:00Z"]' > "$T/d1.json"
        put "$D" record/standing "$T/d1.json" > /dev/null 2> "$T/d1.err" || needf "cannot put the row in D's record: $(cat "$T/d1.err")"
        rules "$D" --id s99 > "$T/d1.view" 2> "$T/d1.err" || needf "--rules --id s99 in D: $(cat "$T/d1.err")"
        need "  ... the same row in D's own record reads the same object but for standing and set" \
            "$(jq -cS 'del(.standing, .set, .said)' "$T/m1.json" 2>&1)" "$(jq -cS 'del(.standing, .set, .said)' "$T/d1.view" 2>&1)"
        # `said` is the row's Set by definition, so it moves with set.
        need "  ... D's row says it was said when it was set" "2026-10-20T09:00Z" "$(jq -r '.said' "$T/d1.view" 2>&1)"
    fi
    crit "1. (one host; the cross-session form waits on koto's cross-session decision read) a manager's row citing the owner's verified standing answer held in the director's session, its What the chosen option's rule, writes and reads owner-said, in-force, confirm false, owner owner, pointer {\"decision\": \"D <id>\"}; the same row in the director's own record reads the same object but for standing and set"
fi

# ---- 2 ----------------------------------------------------------------------
# Every decisions show and content read outside M fails, as on a koto with no
# cross-session read.
mode_clear
printf '%s' "$M" > "$T/mode/only"
printf '%s\n%s\n' "$MSID" "$WMSID" > "$T/mode/only-sid"
KB=$KB_PATH
wtry "$M" --standing rule --what "$RULE_YES" --source "$DCITE"
refused "M's write citing D's answer, the cross-session read failing" 65 \
    "reads unreadable, not owner-said or dispatcher-said (koto can't read the decision: koto exited 2 (decisions show))"
grep -qF "write the ruling as an \`inferred\` rule row instead" "$T/err" || needf "the refusal doesn't say to write it inferred: $(cat "$T/err")"
grep -qE '^decisions show '"$D"' ' "$T/mode/calls" || needf "no decisions show of $D was made: $(head -n 5 "$T/mode/calls")"
readrow "$M" "$DCITE" "$RULE_YES"
need "a row with that Source in M's record reads unreadable twice over" "unreadable|unreadable" "$(view -r '"\(.class)|\(.status)"')"
case "$(view -r .why)" in
    "koto can't read the decision:"*) ;;
    *) needf "its why doesn't begin with koto can't read the decision: [$(view -r .why)]" ;;
esac
crit "2. with decisions show and content read failing for every session but the manager's, its write citing the director's answer exits 65 naming unreadable and koto's failure and saying to write the ruling as inferred, nothing written; a row with that Source reads unreadable twice over, its why koto's failure"

# ---- 3 ----------------------------------------------------------------------
empty_standing "$M"
wtry "$M" --standing rule --source inferred --what "$RULE_YES"
written "the ruling as an inferred row, under the wrapper"
N3=$(last_id "$M")
rules "$M" --id "$N3" > "$T/view.json" 2> "$T/view.err" || needf "--rules --id $N3: $(cat "$T/view.err")"
need "  ... it reads inferred, unconfirmed, to confirm" "inferred|unconfirmed|true" "$(view -r '"\(.class)|\(.status)|\(.confirm)"')"
(cd "$WD" && KOTO_BIN="$KB_PATH" bash "$PS/state-handover.sh" --session "$M") > "$T/handover.json" 2> "$T/handover.err" \
    || needf "the handover read: $(cat "$T/handover.err")"
need "  ... the handover lists it awaiting confirmation" 1 \
    "$(jq --arg n "$N3" '[.rule_lists[] | select(.list == "awaiting-confirmation") | .rows[] | select(.standing == $n)] | length' "$T/handover.json" 2>&1)"
rules "$M" --counts > "$T/counts" 2> "$T/counts.err" || needf "--rules --counts: $(cat "$T/counts.err")"
grep -qx 'inferred 1' "$T/counts" || needf "--rules --counts prints no inferred 1: $(tr '\n' '|' < "$T/counts")"
grep -qx 'owner-said 0' "$T/counts" || needf "--rules --counts prints no owner-said 0: $(tr '\n' '|' < "$T/counts")"
crit "3. under the same wrapper, the ruling written with --source inferred exits 0 and reads inferred, unconfirmed, confirm true; the handover lists it awaiting confirmation; --rules --counts prints inferred 1 and owner-said 0"

# ---- 4 ----------------------------------------------------------------------
if [ -n "$OWNER_SKIP" ]; then
    skip_record "4. a citation of the owner's answer held in the manager's own session, and a record citing both"
    RECORD_LEFT="${RECORD_LEFT}4 "
elif [ -z "$MA" ]; then
    needf "the owner's answer held in M: ${OWNER_WHY:-not recorded}"
else
    empty_standing "$M"
    wtry "$M" --standing rule --what "$RULE_YES" --source "decision $M $MA"
    written "M's row citing the owner's answer held in M, under the wrapper"
    rules "$M" --id "$(last_id "$M")" > "$T/view.json" 2> "$T/view.err" || needf "--rules --id in M: $(cat "$T/view.err")"
    need "  ... it reads owner-said, in force" "owner-said|in-force" "$(view -r '"\(.class)|\(.status)"')"
    jq -nc --arg d "$DCITE" --arg m "decision $M $MA" --arg w "$RULE_YES" '[
        {standing: "s1", kind: "rule", on: "", until: "", what: $w, owner: "", relayed_by: "", set: "2026-10-20T09:00Z", source: $d},
        {standing: "s2", kind: "rule", on: "", until: "", what: $w, owner: "", relayed_by: "", set: "2026-10-20T09:00Z", source: $m}]' > "$T/both.json"
    put "$M" record/standing "$T/both.json" > /dev/null || needf "cannot put the two rows in M's record"
    rules "$M" --id s1 --id s2 > "$T/both.view" 2> "$T/both.err" || needf "--rules --id s1 --id s2: $(cat "$T/both.err")"
    need "  ... a record citing both reads the D row unreadable and the M row owner-said" "s1 unreadable unreadable|s2 owner-said in-force" \
        "$(jq -rs 'map("\(.standing) \(.class) \(.status)") | join("|")' "$T/both.view" 2>&1)"
fi
KB=
mode_clear
crit "4. under the same wrapper, a citation of the owner's answer held in the manager's own session reads owner-said and writes; a record citing both reads the director's row unreadable and the manager's owner-said"

# ---- 5 ----------------------------------------------------------------------
if [ "$XS" = 1 ]; then
    empty_standing "$M"
    if [ -n "$OWNER_SKIP" ]; then
        skip_record "5. the owner's answers held in the director's session that read inferred for the manager"
        RECORD_LEFT="${RECORD_LEFT}5 "
    elif [ -z "$DA" ] || [ -z "$DU" ] || [ -z "$DN" ] || [ -z "$DR" ]; then
        needf "the owner's answers held in D: ${OWNER_WHY:-not all recorded}"
    else
        cited_inferred "an answer to an unmarked question" "decision $D $DU" "$RULE_YES"; W_UNM=$CWHY
        cited_inferred "an answer choosing an option that sets no rule" "decision $D $DN" "Merges land whenever checks pass."; W_NO=$CWHY
        cited_inferred "an answer whose rule isn't the What" "decision $D $DA" "Merge nothing after Thursday noon."; W_WHAT=$CWHY
        cited_inferred "an answer a later answer replaced" "decision $D $DR" "$RULE_YES"; W_REPL=$CWHY
        need "the four whys are pairwise distinct" 4 \
            "$(printf '%s\n' "$W_UNM" "$W_NO" "$W_WHAT" "$W_REPL" | LC_ALL=C sort -u | grep -c .)"
        # A remote session's answer: the same answer read from a copy of the
        # sessions under another KOTO_HOME, which holds no host identity of its
        # own (standing-provenance_engine_test.sh reads one the same way).
        SDIR=$(dirname "$(koto session dir "$D")")
        case "$SDIR" in
            "$KOTO_HOME"/*)
                REMOTE_HOME="$T/remote/.koto"
                mkdir -p "$REMOTE_HOME/$(dirname "${SDIR#"$KOTO_HOME"/}")"
                cp -R "$SDIR" "$REMOTE_HOME/${SDIR#"$KOTO_HOME"/}" || needf "cannot copy the sessions"
                LOCAL_HOME=$KOTO_HOME
                KOTO_HOME=$REMOTE_HOME
                readrow "$M" "decision $D $DA" "$RULE_YES"
                KOTO_HOME=$LOCAL_HOME
                need "the marked answer read from a copied store reads inferred" inferred "$(view -r .class)"
                ;;
            *) needf "koto's session directory [$SDIR] is not under KOTO_HOME, so no copy can be made" ;;
        esac
    fi
    crit "5. an answer held in the director's session to an unmarked question, one choosing an option that sets no rule, one whose rule isn't the What and one a later answer replaced each read inferred for the manager with pairwise-distinct whys, and each write exits 65; the same answer read from a store under another KOTO_HOME reads inferred"
fi

# ---- 6 ----------------------------------------------------------------------
BASE=$(git -C "$REPO_ROOT" rev-parse --verify -q origin/main 2>/dev/null) || BASE=$(git -C "$REPO_ROOT" rev-parse --verify -q main 2>/dev/null) || BASE=
TAB=$REPO_ROOT/skills/coordinate/koto-templates/coordinate.compat.json
if [ -n "$BASE" ]; then
    git -C "$REPO_ROOT" show "$BASE:skills/coordinate/koto-templates/coordinate.compat.json" > "$T/base.compat.json" 2> "$T/base.err" \
        || needf "the base's coordinate.compat.json can't be read: $(cat "$T/base.err")"
    # compat stays the base's only while the template keeps the structure the
    # base lists at its compat; a structure the base doesn't list there is a
    # change's own raise, and check-template-compat.sh decides whether it holds
    # (the same guard as standing-cite_engine_test.sh's).
    FP=$(cd "$REPO_ROOT" && bash scripts/check-template-compat.sh --template skills/coordinate/koto-templates/coordinate.md --print 2>/dev/null | jq -r '.fingerprint // empty')
    [ -n "$FP" ] || needf "check-template-compat.sh printed no fingerprint"
    if jq -e --arg f "$FP" '.fingerprints[$f] == .compat' "$T/base.compat.json" >/dev/null; then
        need "compat is the base's over the base's own structure" "$(jq -c .compat "$T/base.compat.json" 2>&1)" "$(jq -c .compat "$TAB" 2>&1)"
    fi
    (cd "$REPO_ROOT" && bash scripts/check-template-compat.sh --template skills/coordinate/koto-templates/coordinate.md \
        --base-table "$T/base.compat.json") > "$T/compat.out" 2>&1 || needf "scripts/check-template-compat.sh: $(cat "$T/compat.out")"
else
    echo "     (no origin/main or main in this checkout: the compat check runs without a base table)"
    (cd "$REPO_ROOT" && bash scripts/check-template-compat.sh --template skills/coordinate/koto-templates/coordinate.md) > "$T/compat.out" 2>&1 \
        || needf "scripts/check-template-compat.sh: $(cat "$T/compat.out")"
fi
crit "6. scripts/check-template-compat.sh passes against the base branch's coordinate.compat.json, compat unchanged while the template keeps the base's structure"

report
done_tests standing-cite-manager-engine
