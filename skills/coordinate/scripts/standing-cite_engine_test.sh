#!/usr/bin/env bash
# standing-cite_engine_test.sh -- a `decision` Source's class for a session
# decider, and the writer's accept rule, on real koto sessions of the shipped
# coordinate.md (docs/plans/PLAN-coordinator-standing-rule-provenance.md, step
# 10). The director D, the session that decided, is a plain koto session that
# holds record/meta; the manager M is a coordinate run bound to a request leg
# D created, opened after D; M2 takes M over with `--supersede`. D2 takes D
# over the same way, and D3 continues D2 with no fence. "Nothing written"
# means every record/ key but the entries byte-identical, and no key added.
# Prints one line per criterion:
#   1. own run: a row in M2's record citing a session decision M recorded
#      reads inferred, confirm true, its why naming the writer's own run, and
#      M2's write citing it exits 65 naming the own run, nothing written;
#   2. leg: M's write citing D's session decision, its What D's reason, exits
#      0, and --rules --id reads dispatcher-said, in-force, confirm false,
#      owner D and pointer {"decision": "D <id>"}; --counts prints
#      dispatcher-said 1;
#   3. forward through the fence: D2's session decision reads dispatcher-said
#      for M and writes; D3's, past a hop koto can't confirm, reads inferred
#      and its write exits 65;
#   4. no dispatcher-said without a qualifying leg: a link written by `koto
#      session link`, a leg to a session holding no record/meta, a leg to a
#      member of the writer's run, a leg to a session not created before the
#      writer and a coordinator no leg reaches each read inferred and their
#      writes exit 65 with nothing written; the five whys and the own-run
#      why are pairwise distinct;
#   5. cross-session fallback: with `decisions show` failing for every
#      session but M's, a row citing D reads unreadable with koto's failure,
#      the write exits 65 saying to write the ruling as inferred, and that
#      inferred row writes, reads inferred, confirm true, and the handover
#      lists it awaiting confirmation;
#   6. whole reason: a What equal to D's 300-byte reason under the
#      normalized match writes, and one equal to its first 200 characters is
#      refused, 65, nothing written;
#   7. Owner on a cited event row: a go-ahead citing D's decision writes with
#      Owner D and reads owner D, and with another Owner exits 65 naming
#      koto's decider; the same for the owner's verified answer and its
#      handle; the four uncited Source forms on an event kind exit 64;
#   8. only owner-said or dispatcher-said in effect: an inferred, an
#      unreadable and a reversed dispatcher-said citation exit 65 naming the
#      class and the why; the owner's verified marked answer still writes,
#      owner-said, and a person judgment still exits 65 as inferred;
#   9. no uncited refusal yet: an uncited go-ahead naming a person in Owner
#      writes and reads relayed;
#  10. version floor: on a koto one release below the floor, a decision
#      write exits 65 naming the floor with no `koto decisions` call, and
#      --rules reads each decision row unreadable naming the floor, every
#      uncited row byte for byte as at the floor;
#  11. scripts/check-template-compat.sh passes against the base branch's
#      coordinate.compat.json.
#
# Criteria 1 to 4 wait on koto's cross-session decision read: the suite
# probes it with a `decisions show` of D's decision, and on a koto where that
# fails it names them left out. Where real koto can't build a case (a leg to a
# member of the writer's run, a leg to a session not created before the
# writer, a supersede hop koto can't confirm) the KOTO_BIN wrapper below
# answers that one read, and runs the real koto for everything else.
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
# Needs koto, jq, git and, for criteria 7 and 8, a shirabe with `question
# answer` (SHIRABE_BIN, else the tree's target/release/shirabe, else PATH);
# skips itself (exit 87) without koto, which run-tests.sh --engine turns into a
# failure.
# Usage: bash skills/coordinate/scripts/standing-cite_engine_test.sh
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
    records_dir_make shirabe-standing-cite-test || { echo "FAIL: $RECORDS_WHY; no case ran"; exit 1; }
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
#   version          `koto version` prints `koto <that version> (stand-in)`
#   show-only        `decisions show S ...` exits 2 for every S but the one
#                    named, as a koto refusing a cross-session read would
#   chain-<S>.jq     `decisions chain S`: koto's answer through that jq filter
#   list.jq          `session list`: koto's answer through that jq filter
#   cont-<S>         `context list S --prefix koto/links/continues/` prints it
KB_PATH="$T/kbin/koto"
{ printf '#!/usr/bin/env bash\n'
  printf 'REAL=%q\nM=%q\n' "$REAL_KOTO" "$T/mode"
  cat <<'EOF'
printf '%s\n' "$*" >> "$M/calls"
if [ "${1:-}" = version ] && [ -f "$M/version" ]; then printf 'koto %s (stand-in)\n' "$(cat "$M/version")"; exit 0; fi
case "${1:-} ${2:-}" in
    "decisions show")
        if [ -f "$M/show-only" ] && [ "${3:-}" != "$(cat "$M/show-only")" ]; then
            echo '{"code":"session_unreadable","command":"decisions show","error":"another session is not read (stand-in)"}' >&2
            exit 2
        fi ;;
    "decisions chain")
        if [ -f "$M/chain-${3:-}.jq" ]; then "$REAL" "$@" | jq -c -f "$M/chain-$3.jq"; exit "${PIPESTATUS[0]}"; fi ;;
    "session list")
        if [ -f "$M/list.jq" ]; then "$REAL" "$@" | jq -c -f "$M/list.jq"; exit "${PIPESTATUS[0]}"; fi ;;
    "context list")
        if [ "${4:-}" = --prefix ] && [ "${5:-}" = koto/links/continues/ ] && [ -f "$M/cont-${3:-}" ]; then cat "$M/cont-$3"; exit 0; fi ;;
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
SP="$PS/standing-provenance.sh"
TPL="$PR/skills/coordinate/koto-templates/coordinate.md"
WD="$T/work"
mkdir -p "$WD"
(cd "$WD" && git init -q && git remote add origin https://github.com/acme/widgets.git)

# One line per criterion: need records what failed, crit keeps the line under
# its number and report prints them, 1 to 11.
WHY=
need() { [ "$2" = "$3" ] || WHY="$WHY; $1: want [$2], got [$3]"; }
needf() { WHY="$WHY; $1"; }
crit() { local n=${1%%.*}; printf -v "CM_$n" '%s' "$1"; printf -v "CW_$n" '%s' "$WHY"; WHY=; }
LEFT=" "
LEFT_WHY=
report() {
    local n m w
    for n in 1 2 3 4 5 6 7 8 9 10 11; do
        case "$LEFT" in *" $n "*) echo "left out $n: $LEFT_WHY"; continue ;; esac
        m="CM_$n" w="CW_$n"
        [ -n "${!m-}" ] || { bad "criterion $n" "no case reached it"; continue; }
        if [ -z "${!w}" ]; then ok "${!m}"; else bad "${!m}" "${!w#; }"; fi
    done
}
stop() { bad "$1" "${2-}"; done_tests standing-cite-engine; exit 1; }

# ---- helpers ---------------------------------------------------------------
cat > "$T/t.md" <<'EOF'
---
name: cite-probe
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
    db '.files["acme/widgets"]["main:docs/roadmaps/ROADMAP-\($n).md"] = $r' --arg n "$n" \
        --arg r "$(printf -- '---\nstatus: Active\n---\n\n# Roadmap\n\n## Features\n\n### Feature 1: first\n**Dependencies:** None\n**Status:** In progress\n')"
    jq -nc --arg r "docs/roadmaps/ROADMAP-$n.md" --arg p "$PR" '[["SCOPE", "roadmap"], ["ROADMAP", $r],
        ["HOST_REPO", "acme/widgets"], ["ROADMAP_FORM", "feature"], ["PLUGIN_ROOT", $p]]' > "$T/vars-$s.json"
    cp "$T/vars-$s.json" "$T/vars-$s.keep"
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
# $T/out, stderr in $T/err; NOTHING is yes when nothing was written.
wtry() {
    local s=$1 before
    shift
    before=$(snap "$s")
    (cd "$WD" && sss --session "$s" "$@") > "$T/out" 2> "$T/err"
    RC=$?
    if [ "$before" = "$(snap "$s")" ]; then NOTHING=yes; else NOTHING=no; fi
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
# readrow <session> <source> <what> [kind owner on]: --rules --id of a row
# citing <source>, put in the record as s99 and taken out again; its object
# in $T/view.json.
readrow() {
    local s=$1 src=$2 what=$3 kind=${4:-rule} owner=${5:-} on=${6:-}
    ctx "$s" record/standing > "$T/standing.keep" || printf '[]' > "$T/standing.keep"
    jq -e 'type == "array"' "$T/standing.keep" > /dev/null 2>&1 || printf '[]' > "$T/standing.keep"
    jq -c --arg src "$src" --arg w "$what" --arg k "$kind" --arg o "$owner" --arg on "$on" \
        '. + [{standing: "s99", kind: $k, on: $on, until: "", what: $w, owner: $o, relayed_by: "", set: "2026-10-20T09:00Z", source: $src}]' \
        "$T/standing.keep" > "$T/standing.read"
    put "$s" record/standing "$T/standing.read" > /dev/null || needf "cannot put the row citing $src in $s"
    rules "$s" --id s99 > "$T/view.json" 2> "$T/view.err" || needf "--rules --id s99 in $s fails: $(cat "$T/view.err")"
    put "$s" record/standing "$T/standing.keep" > /dev/null || needf "cannot put $s's Standing back"
}
# view <jq flags and filter>: jq over the last --rules object read.
view() { jq "$@" "$T/view.json" 2>&1; }
# sid <session>: the session id koto lists for it.
sid() { koto session list 2> /dev/null | jq -r --arg n "$1" '[.[] | select(.id == $n) | .session_id][0] // empty'; }
jstr() { jq -n --arg s "$1" '$s'; }
# unfenced_continues <succ> <pred>: a continues relation from SUCC to PRED
# with no fence, written straight into SUCC's store: the key
# koto/links/continues/<pred> and its manifest entry, which is what
# `context list --prefix koto/links/continues/` reads. koto no longer makes
# one (`--continues` requires `--supersede`) and refuses `context add` under
# koto/, so the suite writes it as an older koto's plain --continues left it:
# no fence on PRED and no marker naming SUCC.
unfenced_continues() {
    local dir body hash size
    dir=$(koto session dir "$1" 2> "$T/udir.err") && [ -d "$dir" ] \
        || { needf "$1's session directory: $(cat "$T/udir.err")"; return 1; }
    body=$(jq -nc --arg p "$2" --arg id "$(sid "$2")" --arg w "$WD" \
        '{v: 1, session: $p, session_id: $id, workspace: $w, prefix: null, at: "2026-10-20T09:00:00.000Z"}')
    mkdir -p "$dir/ctx/koto/links/continues" && printf '%s' "$body" > "$dir/ctx/koto/links/continues/$2" \
        || { needf "cannot write $1's continues key"; return 1; }
    if command -v sha256sum > /dev/null 2>&1; then hash=$(printf '%s' "$body" | sha256sum | cut -d' ' -f1)
    else hash=$(printf '%s' "$body" | shasum -a 256 | cut -d' ' -f1); fi
    size=$(printf '%s' "$body" | wc -c | tr -d ' ')
    { [ -f "$dir/ctx/manifest.json" ] && cat "$dir/ctx/manifest.json" || echo '{"keys": {}}'; } \
        | jq --arg k "koto/links/continues/$2" --arg h "$hash" --argjson n "$size" \
            '.keys[$k] = {created_at: "2026-10-20T09:00:00.000Z", size: $n, hash: $h, writer: "koto"}' \
            > "$T/manifest.new" && mv "$T/manifest.new" "$dir/ctx/manifest.json" \
        || { needf "cannot add $1's continues key to its manifest"; return 1; }
    [ "$(cd "$WD" && koto context list "$1" --prefix koto/links/continues/ 2>/dev/null | jq -c .)" = "[$(jstr "koto/links/continues/$2")]" ] \
        || needf "koto doesn't list $1's continues key to $2"
}

# The owner's answers (standing-provenance_engine_test.sh's harness records).
RULE_YES="Merge nothing after Friday noon."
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
# oraise <label>: a question marked standing, raised in WK on an undecided
# attempt, to the owner; its identity in QID.
oraise() {
    local a
    QID=
    qcontent "$T/q.json" "$1" true
    "$SHIRABE" question attempt --in "$WK" --what "when a merge may land" --result undecided > "$T/att.out" 2> "$T/att.err" \
        || { needf "an attempt in $WK: $(cat "$T/att.out" "$T/att.err")"; return 1; }
    a=$(jq -r '.id // empty' "$T/att.out")
    "$SHIRABE" question raise --in "$WK" --content "$T/q.json" --attempt "$a" --to person:owner > "$T/raise.out" 2> "$T/raise.err" \
        || { needf "raise $1 in $WK: $(cat "$T/raise.out" "$T/raise.err")"; return 1; }
    QID=$(jq -r '.identity // empty' "$T/raise.out")
}
harness_id() {
    od -An -N16 -tx1 /dev/urandom | tr -d ' \n' \
        | sed 's/^\(........\)\(....\)\(....\)\(....\)\(............\)$/\1-\2-\3-\4-\5/'
}
# oanswer <identity> <label picked> <session>: the owner's answer from a
# recorded harness session, given in <session>; ANS_S and ANS_ID name it.
oanswer() {
    local h now
    ANS_S='' ANS_ID=''
    [ -n "$RECORDS" ] || { needf "no folder for the harness records"; return 1; }
    "$SHIRABE" question render "$1" > "$T/render.out" 2> "$T/render.err" || { needf "render $1: $(cat "$T/render.err")"; return 1; }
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
}
FIXTURE="$REPO_ROOT/scripts/fixtures/question-commands/accepted.jsonl"

# ---- the sessions --------------------------------------------------------------
D=cite-director
D2=cite-director-2
D3=cite-director-3
E=cite-nometa
O=cite-outsider
WK=cite-worker
A=cite-answers
M=coordinate-roadmap-cite-20261020T090000Z
M2=coordinate-roadmap-cite-20261020T091000Z
WL=coordinate-roadmap-cite-link-20261020T090000Z
WE=coordinate-roadmap-cite-nometa-20261020T090000Z
REASON_D="Merge only after the nightly suite passes"
REASON_D2="Tag a release only from the default branch"
REASON_D3="Close a milestone only after its verdict"
REASON_REV="Hold every merge until the freeze lifts"
REASON_E="Rebase every lane before review"
REASON_O="Run the linter on every push"
REASON_M="Keep one lane per feature"
# 300 bytes, no punctuation: lane001 lane002 ... lane038 cut to 300.
REASON_LONG=
for ((i = 1; i <= 40; i++)); do printf -v REASON_LONG '%slane%03d ' "$REASON_LONG" "$i"; done
REASON_LONG=${REASON_LONG:0:300}

db_init
koto_store_ready || stop "this koto has the session store's features" "koto lacks context list --prefix or session import"
new_session "$D"
printf '{"scope": {"kind": "roadmap", "name": "director"}}' > "$T/dmeta.json"
koto context add "$D" record/meta --from-file "$T/dmeta.json" > /dev/null 2> "$T/meta.err" || needf "D's record/meta: $(cat "$T/meta.err")"
decide "$D" --by session --reason "$REASON_D" --subject what=merge; DID=$DECID
decide "$D" --by session --reason "$REASON_LONG" --subject what=release; DLONG=$DECID
decide "$D" --by session --reason "$REASON_REV" --subject what=freeze; DREV=$DECID
new_session "$E"
decide "$E" --by session --reason "$REASON_E" --subject what=rebase; EID=$DECID
new_session "$O"
decide "$O" --by session --reason "$REASON_O" --subject what=lint; OID=$DECID
decide "$O" --by person:bob --surface relay --reason "merge nothing after Friday noon" --subject what=merge-window; OJ=$DECID
new_session "$WK"
new_session "$A"
REQ=$(cd "$WD" && koto request create --role coordinate --template coordinate.md --inputs '{}' \
    --requested-by "$D" --coordinator-of-record "$D" 2> "$T/req.err" | jq -r '.request_id // empty')
[ -n "$REQ" ] || needf "D's request: $(cat "$T/req.err")"
REQ_E=$(cd "$WD" && koto request create --role coordinate --template coordinate.md --inputs '{}' \
    --requested-by "$E" --coordinator-of-record "$E" 2> "$T/req.err" | jq -r '.request_id // empty')
[ -n "$REQ_E" ] || needf "E's request: $(cat "$T/req.err")"
# Each writer is created after the session its leg or link names.
sleep 1
open_run "$M" cite --koto-leg "$REQ:coordinate" || stop "M opens on D's leg" "${WHY#; }"
decide "$M" --by session --reason "$REASON_M" --subject what=lanes; MID=$DECID
open_run "$WL" cite-link || stop "WL opens" "${WHY#; }"
koto session link "$WL" --dispatched-by "$D" > /dev/null 2> "$T/link.err" || needf "koto session link $WL: $(cat "$T/link.err")"
open_run "$WE" cite-nometa --koto-leg "$REQ_E:coordinate" || stop "WE opens on E's leg" "${WHY#; }"
[ -z "$WHY" ] || stop "the sessions are built" "${WHY#; }"
need "M's dispatched-by link to D is the leg's" leg "$(ctx "$M" "koto/links/dispatched-by/$D" | jq -r '.via // empty')"
need "WL's dispatched-by link to D is koto session link's" link "$(ctx "$WL" "koto/links/dispatched-by/$D" | jq -r '.via // empty')"
[ -z "$WHY" ] || stop "the links are as built" "${WHY#; }"

# The cross-session decision read: a show of D's decision, outside D.
XS=1
if ! (cd "$WD" && koto decisions show "$D" "$DID") > "$T/probe.out" 2> "$T/probe.err" \
        || [ "$(jq -r '.status // empty' "$T/probe.out")" != in-effect ]; then
    XS=0
    LEFT=" 1 2 3 4 "
    LEFT_WHY="it waits on koto's cross-session decision read, and this koto's show of $D's decision fails: $(head -c 200 "$T/probe.err")"
fi

# D2 takes D over; D's decision REASON_REV is reversed from D2 through the
# fence; D3 continues D2 with no fence (unfenced_continues, since koto makes
# no unfenced relation any more).
koto init "$D2" --template "$T/t.md" --continues "$D" --supersede > /dev/null 2> "$T/init.err" || needf "D2 supersedes D: $(cat "$T/init.err")"
decide "$D2" --by session --reason "$REASON_D2" --subject what=tag; D2ID=$DECID
koto decisions reverse "$D" "$DREV" --in "$D2" --by session --reason "the freeze is lifted" > "$T/rev" 2> "$T/rev.err" \
    || needf "the reversal of $D $DREV from D2: $(cat "$T/rev" "$T/rev.err")"
new_session "$D3"
unfenced_continues "$D3" "$D2"
decide "$D3" --by session --reason "$REASON_D3" --subject what=verdict; D3ID=$DECID
[ -z "$WHY" ] || stop "the directors' chain is built" "${WHY#; }"

if [ "$XS" = 1 ]; then
# ---- 2 ----------------------------------------------------------------------
wtry "$M" --standing rule --what "$REASON_D" --source "decision $D $DID"
written "M's row citing D's session decision"
N2=$(last_id "$M")
rules "$M" --id "$N2" > "$T/view.json" 2> "$T/view.err" || needf "--rules --id $N2: $(cat "$T/view.err")"
need "  ... --rules --id reads dispatcher-said, in force, nothing to confirm, owner D, the decision's pointer" \
    "$(jq -cn --arg d "$D" --arg p "$D $DID" '["dispatcher-said", "in-force", false, $d, {decision: $p}]')" \
    "$(view -c '[.class, .status, .confirm, .owner, .pointer]')"
rules "$M" --counts > "$T/counts" 2> "$T/counts.err" || needf "--rules --counts: $(cat "$T/counts.err")"
grep -qx 'dispatcher-said 1' "$T/counts" || needf "--rules --counts prints no dispatcher-said 1: $(tr '\n' '|' < "$T/counts")"
crit "2. a manager bound to its director's request leg cites the director's session decision by its reason: the write exits 0 and reads dispatcher-said, in-force, confirm false, owner the director, pointer {\"decision\": \"D <id>\"}; --counts prints dispatcher-said 1"

# ---- 3 ----------------------------------------------------------------------
wtry "$M" --standing rule --what "$REASON_D2" --source "decision $D2 $D2ID"
written "M's row citing D2's session decision, after D2 took D over"
rules "$M" --id "$(last_id "$M")" > "$T/view.json" 2> "$T/view.err"
need "  ... it reads dispatcher-said, in force, owner D2, as D's does" "dispatcher-said|in-force|$D2" "$(view -r '"\(.class)|\(.status)|\(.owner)"')"
# An unfenced continues relation has no marker, so the hop past D2 to
# D3 is the wrapper's: one koto would follow and can't confirm.
mode_clear
jq -nc --arg d "$D" --arg d3 "$D3" '{successor: {name: $d3, id: "stand-in-successor"}, confirmed: false,
    actor: "stand-in", time: "2026-10-20T09:30:00Z"}' > "$T/hop.json"
printf '.links |= map(if .session == %s then .hops += [%s] else . end)\n' "$(jstr "$D")" "$(cat "$T/hop.json")" > "$T/mode/chain-$M.jq"
KB=$KB_PATH
readrow "$M" "decision $D3 $D3ID" "$REASON_D3"
need "  ... D3's decision, past a hop koto can't confirm, reads inferred, to confirm" "inferred|unconfirmed|true" \
    "$(view -r '"\(.class)|\(.status)|\(.confirm)"')"
wtry "$M" --standing rule --what "$REASON_D3" --source "decision $D3 $D3ID"
refused "  ... and the write citing it" 65 "reads inferred, not owner-said or dispatcher-said"
KB=
mode_clear
crit "3. after the director is superseded, its successor's session decision reads dispatcher-said for the manager and writes; a decision past a supersede hop koto can't confirm reads inferred and its write exits 65"
fi

# ---- 5 ----------------------------------------------------------------------
# Every decisions show but M's own fails, as on a koto with no cross-session
# read. The row is criterion 2's, or put here on a koto that has none.
mode_clear
printf '%s' "$M" > "$T/mode/show-only"
KB=$KB_PATH
readrow "$M" "decision $D $DID" "$REASON_D"
need "a row citing D's decision, the show failing, reads unreadable twice over" "unreadable|unreadable" "$(view -r '"\(.class)|\(.status)"')"
need "  ... its why koto's failure" "koto can't read the decision: koto exited 2 (decisions show)" "$(view -r .why)"
wtry "$M" --standing rule --what "$REASON_D" --source "decision $D $DID"
refused "  ... the write citing it" 65 "reads unreadable, not owner-said or dispatcher-said (koto can't read the decision: koto exited 2 (decisions show))"
grep -qF "write the ruling as an \`inferred\` rule row instead" "$T/err" || needf "the refusal doesn't say to write it inferred: $(cat "$T/err")"
KB=
mode_clear
wtry "$M" --standing rule --source inferred --what "$REASON_D"
written "  ... the ruling as an inferred row"
N5=$(last_id "$M")
rules "$M" --id "$N5" > "$T/view.json" 2> "$T/view.err"
need "  ... it reads inferred, to confirm" "inferred|true" "$(view -r '"\(.class)|\(.confirm)"')"
(cd "$WD" && bash "$PS/state-handover.sh" --session "$M") > "$T/handover.json" 2> "$T/handover.err" || needf "the handover read: $(cat "$T/handover.err")"
need "  ... and the handover lists it awaiting confirmation" 1 \
    "$(jq --arg n "$N5" '[.rule_lists[] | select(.list == "awaiting-confirmation") | .rows[] | select(.standing == $n)] | length' "$T/handover.json" 2>&1)"
crit "5. with decisions show failing for every session but the writer's, a row citing the director reads unreadable with koto's failure, the write exits 65 saying to write the ruling as inferred, and the inferred row writes, reads inferred with confirm true, and is awaiting confirmation"

# ---- 10 ---------------------------------------------------------------------
FLOOR=$(bash "$REPO_ROOT/scripts/assert-koto-floor.sh" --print-floor)
IFS=. read -r FMA FMI FPA <<< "$FLOOR"
if [ "$FMI" -gt 0 ]; then BELOW="$FMA.$((FMI - 1)).0"
elif [ "$FPA" -gt 0 ]; then BELOW="$FMA.$FMI.$((FPA - 1))"
else BELOW="$((FMA - 1)).99.0"; fi
# M's Standing holds criterion 2's and 3's decision rows (on a koto with the
# cross-session read) and criterion 5's inferred one; one more decision row
# is put here so the read below has one on any koto.
ctx "$M" record/standing > "$T/st10.keep"
jq -c --arg s "decision $D $DID" --arg w "$REASON_D" '. + [{standing: "s98", kind: "rule", on: "", until: "", what: $w, owner: "",
    relayed_by: "", set: "2026-10-20T09:00Z", source: $s}]' "$T/st10.keep" > "$T/st10.json"
put "$M" record/standing "$T/st10.json" > /dev/null || needf "cannot put the decision row"
rules "$M" > "$T/at-floor.rules" 2> "$T/err" || needf "--rules at the floor: $(cat "$T/err")"
mode_clear
printf '%s' "$BELOW" > "$T/mode/version"
KB=$KB_PATH
rules "$M" > "$T/below.rules" 2> "$T/err" || needf "--rules below the floor: $(cat "$T/err")"
need "below the floor, every decision row reads unreadable twice over" true \
    "$(jq -s '[.[] | select((.source // "") | startswith("decision "))] | length > 0 and all(.class == "unreadable" and .status == "unreadable")' "$T/below.rules" 2>&1)"
need "  ... its why naming the floor" true \
    "$(jq -s --arg f "below the floor $FLOOR" '[.[] | select((.source // "") | startswith("decision "))] | all(.why | type == "string" and contains($f))' "$T/below.rules" 2>&1)"
jq -c 'select((.source // "") | startswith("decision ") | not)' "$T/at-floor.rules" > "$T/at-floor.uncited" 2>&1
jq -c 'select((.source // "") | startswith("decision ") | not)' "$T/below.rules" > "$T/below.uncited" 2>&1
[ -s "$T/at-floor.uncited" ] || needf "no uncited row was read"
cmp -s "$T/at-floor.uncited" "$T/below.uncited" || needf "an uncited row reads otherwise below the floor: $(diff "$T/at-floor.uncited" "$T/below.uncited" | head -n 4)"
put "$M" record/standing "$T/st10.keep" > /dev/null || needf "cannot put M's Standing back"
: > "$T/mode/calls"
wtry "$M" --standing rule --what "$REASON_D" --source "decision $D $DID"
refused "  ... a decision write" 65 "below the floor $FLOOR"
[ -s "$T/mode/calls" ] || needf "the wrapper was never run"
grep -qE '^decisions( |$)' "$T/mode/calls" && needf "a koto decisions call was made: $(grep -E '^decisions( |$)' "$T/mode/calls" | head -n 3)"
KB=
mode_clear
crit "10. on a koto one release below the floor, a decision write exits 65 naming the floor with no koto decisions call, and --rules reads every decision row unreadable naming the floor, every uncited row byte for byte as on a koto at the floor"

if [ "$XS" = 1 ]; then
# ---- 4 ----------------------------------------------------------------------
# cited_inferred <label> <writer> <source> <what>: the row reads inferred, its why in
# CWHY, and the write exits 65 naming inferred with nothing written.
cited_inferred() {
    readrow "$2" "$3" "$4"
    need "$1: reads inferred, to confirm" "inferred|unconfirmed|true" "$(view -r '"\(.class)|\(.status)|\(.confirm)"')"
    CWHY=$(view -r .why)
    wtry "$2" --standing rule --what "$4" --source "$3"
    refused "$1: the write" 65 "reads inferred, not owner-said or dispatcher-said ($CWHY)"
}
cited_inferred "a dispatched-by link koto session link wrote" "$WL" "decision $D $DID" "$REASON_D"; W_LINK=$CWHY
cited_inferred "a leg to a session holding no record/meta" "$WE" "decision $E $EID" "$REASON_E"; W_META=$CWHY
cited_inferred "a coordinator no leg reaches" "$M" "decision $O $OID" "$REASON_O"; W_NONE=$CWHY
cited_inferred "the writer's own decision" "$M" "decision $M $MID" "$REASON_M"; W_OWN=$CWHY
# A leg to a member of M's run: the wrapper gives M a continues link to D and
# D a marker naming M, so M's run is M and D; D2, which D's fence reaches, is
# then reached only through the run's own member.
MSID=$(sid "$M")
[ -n "$MSID" ] || needf "koto lists no session id for $M"
mode_clear
jq -nc --arg d "$D" '["koto/links/continues/\($d)"]' > "$T/mode/cont-$M"
printf '.marker = {v: 1, successor: {name: %s, id: %s}, actor: "stand-in", time: "2026-10-20T09:30:00Z", decisions_through: null}\n' \
    "$(jstr "$M")" "$(jstr "$MSID")" > "$T/mode/chain-$D.jq"
KB=$KB_PATH
cited_inferred "a leg to a member of the writer's run" "$M" "decision $D2 $D2ID" "$REASON_D2"; W_MEMBER=$CWHY
# A leg to a session not created before the writer: the wrapper lists D as
# created when M was.
mode_clear
printf '([.[] | select(.id == %s) | .created_at][0]) as $m | map(if .id == %s then .created_at = $m else . end)\n' \
    "$(jstr "$M")" "$(jstr "$D")" > "$T/mode/list.jq"
cited_inferred "a leg to a session not created before the writer" "$M" "decision $D $DID" "$REASON_D"; W_AFTER=$CWHY
KB=
mode_clear
need "the five whys and the own-run why are pairwise distinct" 6 \
    "$(printf '%s\n' "$W_LINK" "$W_META" "$W_MEMBER" "$W_AFTER" "$W_NONE" "$W_OWN" | LC_ALL=C sort -u | grep -c .)"
case "$W_OWN" in *"the writer's own run"*) ;; *) needf "the own-run why names no own run: [$W_OWN]" ;; esac
crit "4. a koto session link, a leg to a session with no record/meta, a leg to a member of the writer's run, a leg to a session not created before the writer and a coordinator no leg reaches each read inferred, their writes exit 65 with nothing written, and their whys and the own-run why are pairwise distinct"
fi

# ---- 6 ----------------------------------------------------------------------
empty_standing "$M"
need "D's long reason is 300 bytes" 300 "${#REASON_LONG}"
wtry "$M" --standing rule --what "${REASON_LONG:0:200}" --source "decision $D $DLONG"
refused "a What equal to the reason's first 200 characters" 65 "the What isn't the reason koto records for $D $DLONG"
WHAT_LONG="$(printf '%s' "$REASON_LONG" | tr '[:lower:]' '[:upper:]' | sed 's/ /  /g')."
wtry "$M" --standing rule --what "$WHAT_LONG" --source "decision $D $DLONG"
written "a What equal to the whole reason but for case, whitespace and a trailing period"
crit "6. a session decision is cited by its whole 300-byte reason under the normalized match: that What writes, and its first 200 characters are refused, 65, nothing written"

# ---- the owner's answers -----------------------------------------------------
ANS_OK='' ANS_OK_ID='' HANDLE='' OWNER_SKIP=''
if [ -z "$SHIRABE" ] || ! "$SHIRABE" question answer --help > /dev/null 2> "$T/probe.err"; then
    OWNER_WHY="no shirabe with \`question answer\` (SHIRABE_BIN, target/release/shirabe or PATH); build the branch's (cargo build --release)"
elif [ -z "$RECORDS" ]; then
    OWNER_WHY='' OWNER_SKIP=1
else
    OWNER_WHY=
    if oraise cite-marked && oanswer "$QID" Yes "$A"; then
        ANS_OK=$ANS_S ANS_OK_ID=$ANS_ID
        HANDLE=$(bash "$SP" "$ANS_OK" "$ANS_OK_ID" | jq -r '.quoted.handle // empty')
        [ -n "$HANDLE" ] || OWNER_WHY="the owner's answer names no handle"
    else
        OWNER_WHY="the owner's answer wasn't recorded: ${WHY#; }"
        WHY=
    fi
fi

# ---- 7 ----------------------------------------------------------------------
SKIPS7=$RECORD_SKIPS
empty_standing "$M"
wtry "$M" --standing go-ahead --on "Feature 1" --what "$REASON_D" --owner "$D" --source "decision $D $DID"
written "a go-ahead citing D's decision, its Owner D"
rules "$M" --id "$(last_id "$M")" > "$T/view.json" 2> "$T/view.err"
need "  ... it reads owner D" "$D" "$(view -r .owner)"
empty_standing "$M"
wtry "$M" --standing go-ahead --on "Feature 1" --what "$REASON_D" --owner "the human" --source "decision $D $DID"
refused "  ... with another Owner" 65 "the Owner isn't koto's decider of $D $DID, $D:"
if [ -n "$OWNER_SKIP" ]; then
    skip_record "7. the go-ahead citing the owner's verified answer, its Owner the handle koto records"
elif [ -n "$OWNER_WHY" ]; then
    needf "the person decision's half: $OWNER_WHY"
else
    empty_standing "$M"
    wtry "$M" --standing go-ahead --on "Feature 1" --what "$RULE_YES" --owner "$HANDLE" --source "decision $ANS_OK $ANS_OK_ID"
    written "a go-ahead citing the owner's verified answer, its Owner the handle koto records"
    rules "$M" --id "$(last_id "$M")" > "$T/view.json" 2> "$T/view.err"
    need "  ... it reads owner-said, its owner the handle" "owner-said|$HANDLE" "$(view -r '"\(.class)|\(.owner)"')"
    empty_standing "$M"
    wtry "$M" --standing go-ahead --on "Feature 1" --what "$RULE_YES" --owner "the human" --source "decision $ANS_OK $ANS_OK_ID"
    refused "  ... with another Owner" 65 "the Owner isn't koto's decider of $ANS_OK $ANS_OK_ID, $HANDLE:"
fi
SHA=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
for src in inferred "inferred brief worker sha256:$(printf '%064d' 1)" "pinned workspace-charter sha256:$(printf '%064d' 2)" \
        "skill acme/widgets skills/x/SKILL.md $SHA" "doc acme/widgets docs/x.md $SHA"; do
    wtry "$M" --standing go-ahead --on "Feature 1" --what "$REASON_D" --owner "$D" --source "$src"
    need "a go-ahead with the uncited Source ${src%% *}: a usage error" "64|yes" "$RC|$NOTHING"
done
crit "7. a go-ahead citing a decision writes when its Owner is koto's decider, the deciding session or the owner's handle, and reads that owner; another Owner exits 65 naming the decider; an uncited Source form on an event kind exits 64$(records_skipped_since "$SKIPS7")"

# ---- 8 ----------------------------------------------------------------------
SKIPS8=$RECORD_SKIPS
empty_standing "$M"
readrow "$M" "decision $O $OJ" "$RULE_YES"
OJ_WHY=$(view -r .why)
wtry "$M" --standing rule --what "$RULE_YES" --source "decision $O $OJ"
refused "a person judgment" 65 "reads inferred, not owner-said or dispatcher-said ($OJ_WHY)"
wtry "$M" --standing rule --what "$REASON_O" --source "decision $O 000000000099"
refused "a decision koto doesn't hold" 65 "reads unreadable, not owner-said or dispatcher-said (koto can't read the decision: koto exited "
if [ "$XS" = 1 ]; then
    wtry "$M" --standing rule --what "$REASON_REV" --source "decision $D $DREV"
    refused "D's decision D2 reversed" 65 "reads dispatcher-said, but koto reads it reversed, not in effect"
fi
if [ -n "$OWNER_SKIP" ]; then
    skip_record "8. the owner's verified answer to a marked question, written owner-said"
elif [ -n "$OWNER_WHY" ]; then
    needf "the owner's answer's regression line: $OWNER_WHY"
else
    wtry "$M" --standing rule --what "$RULE_YES" --source "decision $ANS_OK $ANS_OK_ID"
    written "the owner's verified answer to a marked question, the chosen option's rule its What"
    rules "$M" --id "$(last_id "$M")" > "$T/view.json" 2> "$T/view.err"
    need "  ... it reads owner-said" owner-said "$(view -r .class)"
fi
crit "8. the writer accepts only owner-said or dispatcher-said in effect: a person judgment (inferred), a decision koto doesn't hold (unreadable) and a dispatcher-said decision koto reads reversed exit 65 naming the class and the why; the owner's verified marked answer still writes, owner-said$(records_skipped_since "$SKIPS8")"

# ---- 9 ----------------------------------------------------------------------
empty_standing "$M"
wtry "$M" --standing go-ahead --on "Feature 1" --what "Start Feature 1." --owner "the human"
written "an uncited go-ahead naming a person in Owner"
rules "$M" --id "$(last_id "$M")" > "$T/view.json" 2> "$T/view.err"
need "  ... it reads relayed, its Owner" "relayed|the human" "$(view -r '"\(.class)|\(.owner)"')"
crit "9. on a koto at the floor, an uncited go-ahead naming a person in Owner still writes and reads relayed"

if [ "$XS" = 1 ]; then
# ---- 1 ----------------------------------------------------------------------
cp "$T/vars-$M.keep" "$T/vars-m2.json"
(cd "$WD" && koto init "$M2" --template "$TPL" --vars-file "$T/vars-m2.json" --continues "$M" --supersede --carry record/) \
    > /dev/null 2> "$T/init.err" || needf "M2 takes M over: $(cat "$T/init.err")"
readrow "$M2" "decision $M $MID" "$REASON_M"
need "a row in M2's record citing M's session decision reads inferred, to confirm" "inferred|true" "$(view -r '"\(.class)|\(.confirm)"')"
M2_WHY=$(view -r .why)
case "$M2_WHY" in "the writer's own run recorded it: $M is the writer or a member of its run"*) ;; *) needf "its why names no own run: [$M2_WHY]" ;; esac
wtry "$M2" --standing rule --what "$REASON_M" --source "decision $M $MID"
refused "  ... M2's write citing it" 65 "the writer's own run recorded it"
crit "1. own run: a row in the successor's record citing a session decision its superseded predecessor recorded reads inferred, confirm true, its why the writer's own run, and the write exits 65 naming it, nothing written"
fi

# ---- 11 ---------------------------------------------------------------------
BASE=$(git -C "$REPO_ROOT" rev-parse --verify -q origin/main 2>/dev/null) || BASE=$(git -C "$REPO_ROOT" rev-parse --verify -q main 2>/dev/null) || BASE=
if [ -n "$BASE" ]; then
    git -C "$REPO_ROOT" show "$BASE:skills/coordinate/koto-templates/coordinate.compat.json" > "$T/base.compat.json" 2> "$T/base.err" \
        || needf "the base's coordinate.compat.json can't be read: $(cat "$T/base.err")"
    # compat stays the base's only while the template keeps the structure the
    # base lists at its compat; a structure the base doesn't list there is a
    # change's own raise, and check-template-compat.sh decides whether it holds
    # (the same guard as standing-provenance_engine_test.sh's).
    FP=$(cd "$REPO_ROOT" && bash scripts/check-template-compat.sh --template skills/coordinate/koto-templates/coordinate.md --print 2>/dev/null | jq -r '.fingerprint // empty')
    [ -n "$FP" ] || needf "check-template-compat.sh printed no fingerprint"
    if jq -e --arg f "$FP" '.fingerprints[$f] == .compat' "$T/base.compat.json" >/dev/null; then
        need "compat is the base's over the base's own structure" "$(jq -c .compat "$T/base.compat.json" 2>/dev/null)" \
            "$(jq -c .compat "$REPO_ROOT/skills/coordinate/koto-templates/coordinate.compat.json")"
    fi
    (cd "$REPO_ROOT" && bash scripts/check-template-compat.sh --template skills/coordinate/koto-templates/coordinate.md \
        --base-table "$T/base.compat.json") > "$T/compat.out" 2>&1 || needf "scripts/check-template-compat.sh: $(cat "$T/compat.out")"
else
    echo "     (no origin/main or main in this checkout: the compat check runs without a base table)"
    (cd "$REPO_ROOT" && bash scripts/check-template-compat.sh --template skills/coordinate/koto-templates/coordinate.md) > "$T/compat.out" 2>&1 \
        || needf "scripts/check-template-compat.sh: $(cat "$T/compat.out")"
fi
crit "11. scripts/check-template-compat.sh passes against the base branch's coordinate.compat.json, compat unchanged while the template keeps the base's structure"

report
done_tests standing-cite-engine
