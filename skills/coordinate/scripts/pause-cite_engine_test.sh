#!/usr/bin/env bash
# pause-cite_engine_test.sh -- pause-read.sh's read of a pause or go-ahead row
# whose Source is `decision <session> <id>`, on real koto sessions and on
# KOTO_BIN fakes (docs/plans/PLAN-coordinator-standing-rule-provenance.md,
# step 12). Prints one line per criterion:
#   1. no citation: every pause-read_test.sh fixture and step 1's record A
#      print the bytes kept in testdata/pause-read/, with no koto call;
#   2. a verified reversal: once the owner reverses a cited pause on Feature
#      2 in the run's session, the read lists no pause for it, covers gives
#      null, pick marks Feature 2 free and the dispatch check sends it; the
#      handover lists the pause as superseded, with its reversal;
#   3. an asserted reversal (koto's chain broken) leaves the pause holding:
#      in-force, covering Feature 1, and pick marks Feature 1 paused;
#   4. a cited pause in effect holds by its Until as an uncited one does,
#      whatever its class: an inferred one with `lifted` reads in-force;
#   5. a koto whose `decisions show` fails: a met cited pause stays met, an
#      unmet one reads unreadable and covers its unit, exit 0;
#   6. a cited go-ahead lets Feature 1 through an `all` pause when it reads
#      owner-said or dispatcher-said in force; inferred, unreadable,
#      superseded, asserted-reversal and no --session grant nothing;
#   7. uncited first: with a koto that sleeps past the helper's deadline, an
#      uncited `all` pause after five cited ones is read, and `all` names it;
#   8. the 16 bound: 17 decisions make 16 `decisions show` calls in record
#      order and the 17th row reads unreadable naming the bound; 20 rows on
#      3 decisions make 3 calls, one state per decision;
#   9. the 20-second budget: with a koto that sleeps 6 seconds, every call
#      starts within 20 seconds, the read exits 0 within 26, and the rows it
#      didn't reach read unreadable naming the budget;
#  10. `unread`: each unreadable cited row once, its Standing row plus why;
#      no key when none;
#  11. exit 2 for a file it can't read and a condition read out of time, 64
#      for usage, and never non-zero for an unreadable citation;
#  12. scripts/check-template-compat.sh passes against the base branch's
#      coordinate.compat.json;
#  13. the run's own ticks (testdata/engine-tick.sh): a reconcile pass that
#      answers pending because a re-check hung is ticked again, one that
#      never finishes fails after a fixed number of ticks naming what was
#      left, and one that fails isn't ticked again; on a stand-in koto, the
#      evidence goes with the first tick only, the last tick's exit status
#      comes back, and a blocked pass or another state isn't ticked again.
#
# The dispatcher-said go-ahead needs koto's cross-session decision read: the
# suite probes it with a show of the director's decision from outside it, and
# on a koto where that fails it names that case unrun.
#
# Every koto call runs on a store under this suite's scratch directory: the
# guard (scripts/lib/koto-test-guard.sh) unsets every KOTO_SESSION_* variable
# and KOTO_SESSIONS_BASE, HOME and KOTO_HOME are set under the scratch
# directory, and `koto session dir` must name a directory there before the
# first koto command, or the suite stops.
#
# The owner's answers come from recorded harness sessions, as
# standing-cite_engine_test.sh records them, in a folder of their own under
# .claude/projects/ in the account home
# scripts/lib/test-account-home.sh picks, removed at exit. Where it picks
# none, each case that needs a record prints a SKIP line.
#
# Needs koto, jq, git and, for the owner-said cases, a shirabe with `question
# answer` (SHIRABE_BIN, else the tree's target/release/shirabe, else PATH);
# skips itself (exit 87) without koto, which run-tests.sh --engine turns into a
# failure.
# Usage: bash skills/coordinate/scripts/pause-cite_engine_test.sh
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
    records_dir_make shirabe-pause-cite-test || { echo "FAIL: $RECORDS_WHY; no case ran"; exit 1; }
fi
unset KOTO_STORE KOTO_COMPILED_HASH NIWA_BIN CLAUDE_CODE_SESSION_ID NIWA_LOOKUP_SECONDS FORGE_READ_SECONDS KOTO_BIN BL_NOW BOARD_DEADLINE_SECS
export HOME="$T/home" KOTO_HOME="$T/home/.koto" GIT_CEILING_DIRECTORIES="$T"
mkdir -p "$HOME" "$T/bin" "$T/fake" "$T/board-bin" "$T/board"
cat > "$T/fake/niwa" <<'EOF'
#!/bin/sh
printf '%s\n' '{"schema":"niwa.authority.check/v1","state":"not-dispatched","reason":"no-mapping","grant":[]}'
EOF
chmod +x "$T/fake/niwa"
ln -sf "$HERE/testdata/gh" "$T/bin/gh"
ln -sf "$HERE/testdata/board/stand-in-shirabe" "$T/bin/shirabe"
# The gh-board stand-in answers the conditions pause-read_test.sh reads.
ln -s "$HERE/testdata/gh-board" "$T/board-bin/gh"
echo '{"state":"MERGED"}' > "$T/board/prview-30.out"
echo '{"state":"OPEN"}' > "$T/board/prview-31.out"
echo 'gh: Could not resolve to a PullRequest (HTTP 404)' > "$T/board/prview-99.err"; echo 1 > "$T/board/prview-99.rc"
echo '{"ref":"refs/tags/v1.0.0","object":{"sha":"abc"}}' > "$T/board/tag-v1.0.0.out"
echo 'gh: Not Found (HTTP 404)' > "$T/board/tag-v2.0.0.err"; echo 1 > "$T/board/tag-v2.0.0.rc"
PATH="$T/fake:$T/bin:$ORIG_PATH"
export PATH

d=$(koto session dir probe 2>&1) || { echo "FAIL: koto session dir failed: [$d]; no case ran"; exit 1; }
case "$d" in
    "$T"/*) ;;
    *) echo "FAIL: koto's session directory is not under $T: [$d]; no case ran"; exit 1 ;;
esac

. "$REPO_ROOT/scripts/lib/koto-legacy-env.sh"
koto_legacy_env_enable
# session_seed and koto_store_ready.
. "$HERE/testdata/engine-session.sh"
# tick_why and stored_verdict: why a tick stopped where it did.
. "$HERE/testdata/engine-why.sh"
# pass_next: koto next, ticking on while reconcile_pass answers pending.
. "$HERE/testdata/engine-tick.sh"

ln -s "$REPO_ROOT" "$T/plugin"
PR="$T/plugin"
PS="$PR/skills/coordinate/scripts"
PREAD="$PS/pause-read.sh"
ROWS="$HERE/testdata/standing-rules/pause-cite-rows.json"
TD="$HERE/testdata/pause-read"
WD="$T/work"
mkdir -p "$WD/.niwa" "$WD/.claude"
(cd "$WD" && git init -q && git remote add origin https://github.com/acme/widgets.git)
echo '{}' > "$WD/.niwa/instance.json"
jq -n '{permissions: {defaultMode: "bypassPermissions"}}' > "$WD/.claude/settings.json"

# One line per criterion: need records what failed, crit keeps the line under
# its number and report prints them, 1 to 13.
WHY=
need() { [ "$2" = "$3" ] || WHY="$WHY; $1: want [$2], got [$3]"; }
needf() { WHY="$WHY; $1"; }
# reach is need for the state or verdict a tick led to: a miss also keeps why the
# run stands where it does, the criterion's first only, since later ones follow.
STUCK=
reach() { need "$@"; [ "$2" = "$3" ] || [ -n "$STUCK" ] || STUCK=$'\n'$(tick_why "$S"); }
crit() { local n=${1%%.*}; printf -v "CM_$n" '%s' "$1"; printf -v "CW_$n" '%s' "$WHY$STUCK"; WHY='' STUCK=''; }
UNRUN=
report() {
    local n m w
    for n in 1 2 3 4 5 6 7 8 9 10 11 12 13; do
        m="CM_$n" w="CW_$n"
        [ -n "${!m-}" ] || { bad "criterion $n" "no case reached it"; continue; }
        if [ -z "${!w}" ]; then ok "${!m}"; else bad "${!m}" "${!w#; }"; fi
    done
    [ -z "$UNRUN" ] || echo "unrun: $UNRUN"
}
stop() { bad "$1" "${2-}"; done_tests pause-cite-engine; exit 1; }

# ---- helpers ---------------------------------------------------------------
cat > "$T/t.md" <<'EOF'
---
name: pause-cite-probe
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
# judge <session> <reason>: a person judgment, relayed (it reads inferred).
judge() { decide "$1" --by person:owner --surface relay --reason "$2" --subject what=lane; }
# reverse <session> <id> <in> <by args...>: koto decisions reverse; its
# standing in REV.
reverse() {
    local s=$1 i=$2 in=$3
    shift 3
    REV=
    koto decisions reverse "$s" "$i" --in "$in" "$@" --reason "the hold is lifted" > "$T/rev" 2> "$T/rev.err" \
        || { needf "the reversal of $s $i in $in: $(cat "$T/rev" "$T/rev.err")"; return 1; }
    REV=$(jq -r '.decision.standing // empty' "$T/rev")
}
# rows <set> <refs-json> <file>: the set's rows from pause-cite-rows.json as a
# Standing file, each `@name` Source or What replaced by refs[name].
rows() {
    jq --arg set "$1" --argjson r "$2" '{standing: [.[$set][]
        | if ((.source // "") | startswith("@")) then .source = $r[.source[1:]] else . end
        | if (.what | startswith("@")) then .what = $r[.what[1:]] else . end]}' "$ROWS" > "$3"
}
# pread <standing file> <units...> [-- <pause-read flags...>]: the read, its
# output in $T/pr.out, its exit in PRC, its seconds in PSECS.
pread() {
    local f=$1 t0
    shift
    local units=()
    while [ $# -gt 0 ] && [ "$1" != -- ]; do units+=("$1"); shift; done
    [ $# -gt 0 ] && shift
    printf '%s\n' "${units[@]}" | jq -R . | jq -s . > "$T/units.json"
    t0=$(date +%s)
    PSTART=$t0
    bash "$PREAD" --standing "$f" --units "$T/units.json" "$@" > "$T/pr.out" 2> "$T/pr.err"
    PRC=$?
    PSECS=$(($(date +%s) - t0))
}
pr() { jq "$@" "$T/pr.out" 2>&1; }
# The KOTO_BIN fakes: each logs every call with its start time to $T/kcalls.
fake_koto() { # fake_koto <name> <body>
    { printf '#!/usr/bin/env bash\n'
      printf 'printf "%%s %%s\\n" "$(date +%%s.%%N)" "$*" >> %q\n' "$T/kcalls"
      printf 'REAL=%q\n' "$REAL_KOTO"
      printf '%s\n' "$2"; } > "$T/kbin-$1"
    chmod +x "$T/kbin-$1"
}
fake_koto logged 'exec "$REAL" "$@"'
fake_koto showfail 'case "${1:-} ${2:-}" in "decisions show") echo "{\"code\":\"stand_in\",\"error\":\"decisions show fails here\"}" >&2; exit 2 ;; esac
exec "$REAL" "$@"'
fake_koto slow 'sleep 6'
shows() { grep -c ' decisions show ' "$T/kcalls" 2>/dev/null || true; }

# The owner's answers (standing-provenance_engine_test.sh's harness records).
RULE_YES="Merge nothing after Friday noon."
qcontent() {
    jq -n --arg l "$2" '{
        context: "Two lanes merged on a Friday evening last month, and both broke the build.",
        problem: "Nothing says when a merge may land, so each lane decides for itself.",
        question: "From now on, merge nothing after Friday noon?",
        options: [
            {label: "Yes", reason: "Merges wait for Monday, when somebody is around to fix them.", next: "I hold every merge from Friday noon to Monday.", rule: "Merge nothing after Friday noon."},
            {label: "No", reason: "Merges land whenever checks pass.", next: "I go on merging as each unit turns green."}
        ],
        ground: "It binds every lane.",
        waiting: [],
        label: $l,
        standing: true
    }' > "$1"
}
# oraise <label>: a question marked standing, raised in WK on an undecided
# attempt, to the owner; its identity in QID.
oraise() {
    local a
    QID=
    qcontent "$T/q.json" "$1"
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

koto_store_ready || stop "this koto has the session store's features" "koto lacks context list --prefix or session import"

# ---- 1 ----------------------------------------------------------------------
# The bytes the read printed before it read citations, for every fixture of
# pause-read_test.sh and step 1's record A, on the gh-board stand-in.
: > "$T/kcalls"
same() { # same <fixture> <output> <BL_NOW>
    PATH="$T/board-bin:$PATH" GH_BOARD_DIR="$T/board" KOTO_BIN="$T/kbin-logged" BL_NOW=$3 \
        bash "$PREAD" --standing "$TD/$1.standing.json" --units "$TD/$1.units.json" > "$T/same.out" 2> /dev/null
    cmp -s "$TD/$2.out" "$T/same.out" || needf "$2: not byte-identical: $(diff "$TD/$2.out" "$T/same.out" | head -n 3)"
}
same time time-before 2026-10-07T13:59Z
same time time-at 2026-10-07T14:00Z
for f in lifted merged-tag go-ahead go-ahead-repo rename-feature rename-milestone rename-none rename-go record-a; do
    same "$f" "$f" 2026-10-07T13:59Z
done
need "the KOTO_BIN wrapper's call log stays empty" "" "$(cat "$T/kcalls")"
crit "1. a Standing file with no decision Source on a pause or go-ahead (every pause-read_test.sh fixture, and record A with its decision rule row) prints the bytes kept in testdata/pause-read/, with no koto call"

# ---- the sessions --------------------------------------------------------------
D=pause-cite-director
O=pause-cite-outsider
GONE=pause-cite-gone
W=pause-cite-broken
WK=pause-cite-worker
A=pause-cite-answers
B=pause-cite-many
M=coordinate-roadmap-pcite-20261020T090000Z
REASON_D="Start Feature 1 while the rest waits"
GONE_D=pause-cite-gone-director
new_session "$GONE_D"
new_session "$D" --dispatched-by "$GONE_D"
rm -rf "$(koto session dir "$GONE_D")"
printf '{"scope": {"kind": "roadmap", "name": "director"}}' > "$T/dmeta.json"
koto context add "$D" record/meta --from-file "$T/dmeta.json" > /dev/null 2> "$T/meta.err" || needf "D's record/meta: $(cat "$T/meta.err")"
decide "$D" --by session --reason "$REASON_D" --subject what=go; DID=$DECID
decide "$D" --by session --reason "$REASON_D" --subject what=go-again; DREV=$DECID
reverse "$D" "$DREV" "$D" --by session
need "D's reversal of its own decision stands verified" verified "$REV"
decide "$D" --by session --reason "$REASON_D" --subject what=go-asserted; DAS=$DECID
new_session "$O"
judge "$O" "Start Feature 1"; OJ=$DECID
new_session "$GONE"
new_session "$W" --dispatched-by "$GONE"
rm -rf "$(koto session dir "$GONE")"
judge "$W" "hold the first lane"; WJ=$DECID
reverse "$W" "$WJ" "$O" --by session
need "a reversal of the broken chain's decision from outside it stands asserted" asserted "$REV"
reverse "$D" "$DAS" "$O" --by session
need "a reversal of D's decision from outside D's broken chain stands asserted" asserted "$REV"
new_session "$WK"
new_session "$A"
new_session "$B"
# M, a coordinate run bound to D's request leg, opened after D.
db_init
db '.files["acme/widgets"]["main:docs/roadmaps/ROADMAP-pcite.md"] = $r' \
    --arg r "$(printf -- '---\nstatus: Active\n---\n\n# Roadmap\n\n## Features\n\n### Feature 1: first\n**Dependencies:** None\n**Status:** In progress\n')"
REQ=$(cd "$WD" && koto request create --role coordinate --template coordinate.md --inputs '{}' \
    --requested-by "$D" --coordinator-of-record "$D" 2> "$T/req.err" | jq -r '.request_id // empty')
[ -n "$REQ" ] || needf "D's request: $(cat "$T/req.err")"
sleep 1
jq -nc --arg p "$PR" '[["SCOPE", "roadmap"], ["ROADMAP", "docs/roadmaps/ROADMAP-pcite.md"],
    ["HOST_REPO", "acme/widgets"], ["ROADMAP_FORM", "feature"], ["PLUGIN_ROOT", $p]]' > "$T/vars-m.json"
(cd "$WD" && bash "$PR/scripts/koto-open.sh" "$M" "$PR/skills/coordinate/koto-templates/coordinate.md" "$T/vars-m.json" \
    --koto-leg "$REQ:coordinate") > "$T/open.out" 2> "$T/open.err" || needf "M opens on D's leg: $(cat "$T/open.out" "$T/open.err")"
[ -z "$WHY" ] || stop "the sessions are built" "${WHY#; }"
# The cross-session decision read: a show of D's decision, outside D.
XS=1
if ! (cd "$WD" && koto decisions show "$D" "$DID") > "$T/probe.out" 2> "$T/probe.err" \
        || [ "$(jq -r '.status // empty' "$T/probe.out")" != in-effect ]; then
    XS=0
    UNRUN="the dispatcher-said go-ahead (criterion 6): it waits on koto's cross-session decision read, and this koto's show of $D's decision fails: $(head -c 200 "$T/probe.err")"
fi
# The owner's answer, in effect, in A. koto reverses no answer, so the
# asserted-reversal go-ahead cites D's decision instead.
ANS_OK='' ANS_OK_ID='' OWNER_WHY='' OWNER_SKIP=''
if [ -z "$SHIRABE" ] || ! "$SHIRABE" question answer --help > /dev/null 2>&1; then
    OWNER_WHY="no shirabe with \`question answer\` (SHIRABE_BIN, target/release/shirabe or PATH); build the branch's (cargo build --release)"
elif [ -z "$RECORDS" ]; then
    OWNER_SKIP=1
elif oraise pcite-ok && oanswer "$QID" Yes "$A"; then
    ANS_OK=$ANS_S ANS_OK_ID=$ANS_ID
else
    OWNER_WHY="the owner's answer wasn't recorded: ${WHY#; }"
fi
WHY=

# ---- 4 ----------------------------------------------------------------------
UNREAD_NONE=
for at in 2026-10-07T13:59Z 2026-10-07T14:00Z; do
    rows until "$(jq -nc --arg p "decision $O $OJ" '{pause: $p}')" "$T/until-cited.json"
    jq '.standing |= map(del(.source))' "$T/until-cited.json" > "$T/until-plain.json"
    BL_NOW=$at pread "$T/until-plain.json" "Feature 3" "Feature 4" -- --session "$M"
    jq -c '[.pauses[] | del(.source)] , .covers, .all' "$T/pr.out" > "$T/until-plain.view"
    BL_NOW=$at pread "$T/until-cited.json" "Feature 3" "Feature 4" -- --session "$M"
    jq -c '[.pauses[] | del(.source)] , .covers, .all' "$T/pr.out" > "$T/until-cited.view"
    cmp -s "$T/until-plain.view" "$T/until-cited.view" \
        || needf "at $at the cited pauses read otherwise than uncited ones: $(diff "$T/until-plain.view" "$T/until-cited.view" | head -n 4)"
    [ "$at" = 2026-10-07T13:59Z ] && need "  ... the inferred-class cited pause with an unmet lifted Until reads in-force, covering Feature 3" \
        "in-force s1" "$(pr -r '"\(.pauses[0].state) \(.covers["Feature 3"])"')"
    [ "$at" = 2026-10-07T14:00Z ] && need "  ... the cited time pause reads met at its minute" met "$(pr -r '.pauses[1].state')"
    pr -e 'has("unread") | not' > /dev/null || needf "an unread key with nothing unreadable"
done
cp "$T/pr.out" "$T/no-unread.out"
crit "4. a cited pause in effect holds by its Until exactly as an uncited one does, whatever its class: an inferred-class cited pause with an unmet lifted Until reads in-force, and a cited time pause reads met at its minute, as the uncited rows do"

# ---- 5 ----------------------------------------------------------------------
: > "$T/kcalls"
rows fail "$(jq -nc --arg m "decision $O $OJ" --arg u "decision $W $WJ" '{met: $m, unmet: $u}')" "$T/fail.json"
KOTO_BIN="$T/kbin-showfail" BL_NOW=2026-10-07T15:00Z pread "$T/fail.json" "Feature 1" "Feature 2" -- --session "$M"
need "the read exits 0 with decisions show failing" 0 "$PRC"
need "the met cited pause stays met; the unmet one reads unreadable" "met unreadable" "$(pr -r '[.pauses[].state] | join(" ")')"
need "  ... and covers Feature 2, never Feature 1" "null s2" "$(pr -r '[.covers["Feature 1", "Feature 2"]] | map(. // "null") | join(" ")')"
[ "$(shows)" -ge 1 ] || needf "the fake was never asked decisions show"
cp "$T/pr.out" "$T/fail.out"
cp "$T/fail.json" "$T/fail.standing"
crit "5. with a KOTO_BIN fake whose decisions show exits non-zero, a cited pause whose time Until is met reads met, and one whose Until is unmet reads unreadable and covers its unit; the read exits 0"

# ---- 6 ----------------------------------------------------------------------
# goes <label> <source> <what> [no-session]: the go-ahead citing <source>
# under the all pause; GRANT is yes when it lets Feature 1 through.
goes() {
    local flags=(--session "$M")
    [ "${4:-}" = no-session ] && flags=()
    rows go-ahead "$(jq -nc --arg g "$2" --arg w "$3" '{go: $g, what: $w}')" "$T/go.json"
    pread "$T/go.json" "Feature 1" "Feature 2" -- ${flags[@]+"${flags[@]}"}
    need "$1: exit" 0 "$PRC"
    GO_VIEW=$(pr -c '[[.go_aheads[].standing], .through, .covers["Feature 1"], .covers["Feature 2"]]')
}
granted() {
    goes "$@"
    need "$1: in go_aheads, through it, Feature 1 free, Feature 2 held" '[["s2"],{"Feature 1":"s2"},null,"s1"]' "$GO_VIEW"
}
denied() {
    goes "$@"
    need "$1: not in go_aheads, no through key, the all pause covers Feature 1" '[[],{},"s1","s1"]' "$GO_VIEW"
}
SKIPS6=$RECORD_SKIPS
if [ -n "$OWNER_SKIP" ]; then
    skip_record "6. the go-ahead citing the owner's answer, owner-said in force"
elif [ -n "$OWNER_WHY" ]; then
    needf "the owner-said cases: $OWNER_WHY"
else
    granted "owner-said in force" "decision $ANS_OK $ANS_OK_ID" "$RULE_YES"
fi
if [ "$XS" = 1 ]; then
    granted "dispatcher-said in force" "decision $D $DID" "$REASON_D"
    denied "dispatcher-said with an asserted reversal" "decision $D $DAS" "$REASON_D"
    denied "dispatcher-said, run without --session" "decision $D $DID" "$REASON_D" no-session
    pr -e 'has("unread") | not' > /dev/null || needf "without --session the session decision is listed unread"
fi
denied "dispatcher-said reversed, superseded" "decision $D $DREV" "$REASON_D"
denied "inferred, a person judgment" "decision $O $OJ" "Start Feature 1"
denied "unreadable, a decision koto doesn't hold" "decision $O 000000000099" "Start Feature 1"
cp "$T/pr.out" "$T/go-unread.out"
cp "$T/go.json" "$T/go-unread.standing"
crit "6. with --session, a cited go-ahead on Feature 1 under an all pause lets it through when it reads owner-said or dispatcher-said in force, and grants nothing (not in go_aheads, no through key, covers the all pause) when inferred, unreadable, superseded or asserted-reversed, or citing a dispatcher's decision without --session$(records_skipped_since "$SKIPS6")"

# ---- 7 ----------------------------------------------------------------------
: > "$T/kcalls"
jq -n '{standing: ([range(1; 6) | {standing: "s\(.)", kind: "pause", on: "Feature \(.)", until: "lifted", what: "hold lane \(.)",
        owner: "the human", relayed_by: "", set: "2026-10-07T10:00Z", source: "decision pause-cite-many 00000000000\(.)"}]
    + [{standing: "s6", kind: "pause", on: "all", until: "lifted", what: "hold every lane", owner: "the human", relayed_by: "", set: "2026-10-07T10:00Z"},
       {standing: "s7", kind: "pause", on: "all", until: "lifted", what: "hold every lane again", owner: "the human", relayed_by: "", set: "2026-10-07T10:00Z"}])}' > "$T/first.json"
KOTO_BIN="$T/kbin-slow" pread "$T/first.json" "Feature 9" -- --session "$M"
need "the read exits 0" 0 "$PRC"
need "all names the uncited pause, the first on all in record order, read in force" "s6 in-force s6" \
    "$(pr -r '"\(.all) \(.pauses[] | select(.standing == "s6") | .state) \(.covers["Feature 9"])"')"
need "  ... every cited pause holds, unreadable" "unreadable unreadable unreadable unreadable unreadable" \
    "$(pr -r '[.pauses[] | select(.standing != "s6" and .standing != "s7") | .state] | join(" ")')"
crit "7. uncited first: with a fake koto that sleeps past the helper's deadline, an uncited all pause after five cited ones is read in force, and all names the first on all in record order"

# ---- 8 ----------------------------------------------------------------------
for i in {1..17}; do judge "$B" "hold lane $i"; done
: > "$T/kcalls"
jq -n '{standing: [range(1; 18) | {standing: "s\(.)", kind: "pause", on: "Feature \(.)", until: "lifted", what: "hold lane \(.)",
        owner: "the human", relayed_by: "", set: "2026-10-07T10:00Z", source: ("decision pause-cite-many " + ("00000000000\(.)" | .[-12:]))}]}' > "$T/bound.json"
KOTO_BIN="$T/kbin-logged" pread "$T/bound.json" "Feature 17" -- --session "$M"
need "17 decisions: exit 0" 0 "$PRC"
need "  ... 16 decisions show calls" 16 "$(shows)"
need "  ... in the record order of their rows" "$(printf '%012d ' {1..16})" \
    "$(grep ' decisions show ' "$T/kcalls" | awk '{print $NF}' | tr '\n' ' ')"
need "  ... the first 16 hold by their Until; the 17th reads unreadable and covers Feature 17" "16 unreadable s17" \
    "$(pr -r '"\([.pauses[0:16][] | select(.state == "in-force")] | length) \(.pauses[16].state) \(.covers["Feature 17"])"')"
B17_WHY=$(pr -r '.unread[0].why')
case "$B17_WHY" in *"bound of 16 decisions"*) ;; *) needf "the 17th row's why names no 16-decision bound: [$B17_WHY]" ;; esac
cp "$T/pr.out" "$T/bound.out"
cp "$T/bound.json" "$T/bound.standing"
: > "$T/kcalls"
jq -n '{standing: [range(1; 21) | {standing: "s\(.)", kind: "pause", on: "Feature \(.)", until: "lifted", what: "hold lane \(.)",
        owner: "the human", relayed_by: "", set: "2026-10-07T10:00Z", source: "decision pause-cite-many 00000000000\(((. - 1) % 3) + 1)"}]}' > "$T/three.json"
KOTO_BIN="$T/kbin-logged" pread "$T/three.json" "Feature 1" -- --session "$M"
need "20 rows on 3 decisions: 3 decisions show calls" 3 "$(shows)"
need "  ... every row citing one decision reads the same state" 3 \
    "$(jq -r --slurpfile s "$T/three.json" '[.pauses[] | . as $p | {d: ($s[0].standing[] | select(.standing == $p.standing) | .source), st: .state}] | unique | length' "$T/pr.out" 2>&1)"
need "  ... and all 20 are listed" 20 "$(pr '.pauses | length')"
crit "8. the 16 bound: 17 cited pauses on 17 decisions make exactly 16 decisions show calls in record order, the 17th row reads unreadable, holds, and its why names the bound; 20 rows on 3 decisions make 3 calls, one state per decision"

# ---- 9 ----------------------------------------------------------------------
: > "$T/kcalls"
jq -n '{standing: [range(1; 7) | {standing: "s\(.)", kind: "pause", on: "Feature \(.)", until: "lifted", what: "hold lane \(.)",
        owner: "the human", relayed_by: "", set: "2026-10-07T10:00Z", source: "decision pause-cite-many 00000000000\(.)"}]}' > "$T/budget.json"
KOTO_BIN="$T/kbin-slow" pread "$T/budget.json" "Feature 6" -- --session "$M"
need "a 6-second koto: exit 0" 0 "$PRC"
[ "$PSECS" -le 26 ] || needf "the read took ${PSECS}s, past 26"
# The helper's first koto call (its version check) sleeps past its deadline,
# so each decision it reaches costs one logged call and 5 seconds.
[ -s "$T/kcalls" ] || needf "the fake was never called"
LATE=$(awk -v s="$PSTART" '$1 - s > 20 { print }' "$T/kcalls")
need "  ... every call starts within 20 seconds of the read's start" "" "$LATE"
NREACHED=$(pr '[.unread[] | select(.why | test("time budget") | not)] | length')
[ "$NREACHED" -ge 1 ] && [ "$NREACHED" -lt 6 ] || needf "the budget let $NREACHED of 6 decisions be read: $(cat "$T/kcalls")"
need "  ... one logged call per decision reached" "$NREACHED" "$(grep -c . "$T/kcalls")"
need "  ... every row reads unreadable, holding" 6 "$(pr '[.pauses[] | select(.state == "unreadable")] | length')"
need "  ... each row it didn't reach names the time budget" "$((6 - NREACHED))" \
    "$(pr '[.unread[] | select(.why | test("time budget"))] | length')"
cp "$T/pr.out" "$T/budget.out"
cp "$T/budget.json" "$T/budget.standing"
crit "9. the 20-second budget: with a fake that sleeps 6 seconds on every call, every call starts within 20 seconds of the read's start, the read exits 0 within 26 seconds (${PSECS}s), and each row it didn't reach reads unreadable naming the time budget"

# ---- 10 ---------------------------------------------------------------------
# once <label> <out> <standing>: each unreadable cited row of <standing> is in
# <out>'s unread once, as its Standing row plus why.
once() {
    need "$1: each unread entry is its Standing row plus a why, once" true \
        "$(jq -nc --slurpfile o "$2" --slurpfile s "$3" '
            ($o[0].unread // []) as $u
            | [$u[] | select((.why | type == "string" and length > 0 | not)
                             or (del(.why) as $r | [$s[0].standing[] | select(. == $r)] | length != 1))] as $bad
            | if ($u | length) == 0 then "no unread entries"
              elif ($bad | length) > 0 then {not_a_row_plus_why: $bad[0]}
              elif ([$u[].standing] | unique | length) != ($u | length) then {listed_twice: [$u[].standing]}
              else true end' 2>&1)"
}
once "the failing koto's pause" "$T/fail.out" "$T/fail.standing"
need "  ... the unmet and the met pause both listed, with the helper's why" "s1 s2 true" \
    "$(jq -r '"\([.unread[].standing] | join(" ")) \(all(.unread[]; .why | test("koto")))"' "$T/fail.out")"
once "the unreadable go-ahead" "$T/go-unread.out" "$T/go-unread.standing"
need "  ... its source naming the cited session and id" "go-ahead decision $O 000000000099" \
    "$(jq -r '.unread[0] | "\(.kind) \(.source)"' "$T/go-unread.out")"
once "the 16 bound" "$T/bound.out" "$T/bound.standing"
need "  ... only the 17th row" s17 "$(jq -r '[.unread[].standing] | join(" ")' "$T/bound.out")"
once "the time budget" "$T/budget.out" "$T/budget.standing"
jq -e 'has("unread") | not' "$T/no-unread.out" > /dev/null || needf "an unread key with no unreadable row"
crit "10. each cited row that reads unreadable, pause or go-ahead, is listed once in unread as its Standing row (its source naming the cited session and id) plus why, the helper's or the bound's; with none the key isn't printed"

# ---- 11 ---------------------------------------------------------------------
echo '"not rows"' > "$T/bad.json"
bash "$PREAD" --standing "$T/bad.json" > /dev/null 2>&1
need "a file it can't read: 2" 2 $?
bash "$PREAD" --standing "$T/missing.json" > /dev/null 2>&1
need "a file that isn't there: 2" 2 $?
echo '{"state":"MERGED"}' > "$T/board/prview-30.out"
echo 5 > "$T/board/prview-30.sleep"
jq -n '{standing: [{standing: "s1", kind: "pause", on: "Feature 1", until: "merged acme/widgets#30", what: "x", owner: "the human",
        relayed_by: "", set: "2026-10-07T10:00Z", source: "decision pause-cite-many 000000000001"}]}' > "$T/slowgh.json"
PATH="$T/board-bin:$PATH" GH_BOARD_DIR="$T/board" BOARD_DEADLINE_SECS=1 bash "$PREAD" --standing "$T/slowgh.json" > /dev/null 2> "$T/slowgh.err"
need "a condition read out of time: 2" 2 $?
rm -f "$T/board/prview-30.sleep"
bash "$PREAD" > /dev/null 2>&1
need "no --standing: 64" 64 $?
bash "$PREAD" --standing "$T/fail.json" --session > /dev/null 2>&1
need "--session with no value: 64" 64 $?
bash "$PREAD" --standing "$T/fail.json" --session "a b" > /dev/null 2>&1
need "--session that names no session: 64" 64 $?
KOTO_BIN="$T/kbin-showfail" BL_NOW=2026-10-07T15:00Z bash "$PREAD" --standing "$T/fail.json" > /dev/null 2>&1
need "an unreadable citation, with no --session: 0" 0 $?
crit "11. the read exits 2 for a file it can't read and for a condition read out of time, 64 for a usage error, and 0 with every citation unreadable"

# ---- 13, 3 and 2: the run ----------------------------------------------------
S=
# A date 25 seconds ahead: past the time reconcile-pass.sh gives its reads
# (READS_END, 24) and past the end of the findings read, 20 seconds and 2 more.
. "$HERE/testdata/date-stand-in.sh"
set_clock 25
mv "$T/bin/date" "$T/late-date"
hash -r
# hold_recheck: the next read of the open findings, one of the pass's re-checks,
# hangs and moves the clock past the pass's window, so that pass stops it and
# answers pending. It holds once; a later pass reads as usual.
hold_recheck() {
    touch "$T/hold"
    cat > "$T/fake/gh" <<EOF
#!/usr/bin/env bash
case "\$*" in
    *misbehavior-finding*)
        if rm "$T/hold" 2>/dev/null; then
            sleep 1    # until the pass has noted when it started this read
            echo held >> "$T/held"
            cp "$T/late-date" "$T/fake/date"
            exec sleep 30
        fi ;;
esac
exec "$T/bin/gh" "\$@"
EOF
    chmod +x "$T/fake/gh"
}
let_recheck() { rm -f "$T/fake/gh" "$T/fake/date" "$T/hold"; }
# clock_as <shell line>: `date +%s` runs the line, which has to end in `exit`,
# since the real date runs after it; every other date is real.
clock_as() {
    printf '#!/usr/bin/env bash\n[ "$*" != +%%s ] || { %s; }\nexec "%s" "$@"\n' "$1" "$REAL_DATE" > "$T/fake/date"
    chmod +x "$T/fake/date"
    hash -r
}
# passes: how many reconcile passes the run has made.
passes() {
    jq -rRn '[inputs | fromjson? | select(.type == "default_action_executed" and .payload.state == "reconcile_pass")] | length' \
        "$(koto session dir "$S")/koto-$S.state.jsonl"
}
# Ticks on while pick_facts reads in the background (testdata/coordinate-engine-lib.sh's tick).
tick() { (KTG_SETTLE_TRIES=1200; ktg_settle_background; cd "$WD" && pass_next "$S" "$@" --no-cleanup 2>"$T/tick.err"); }
at() { tick "$@" | tee "$T/tick.out" | jq -r '.state // empty'; }
pick_json() { (cd "$WD" && koto context get "$S" coord/pick.json 2>/dev/null); }
paused_of() { pick_json | jq -r --arg u "$1" '.units[] | select(.unit == $u) | .paused // "free"'; }
send() { at --with-data "$(jq -nc --arg u "$1" '{choice: "send_execution", unit: $u, rationale: "its blocker landed"}')"; }
RM=docs/roadmaps/ROADMAP-pause.md
db '.files["acme/widgets"]["main:docs/roadmaps/ROADMAP-pause.md"] = $t' --arg t "$(printf -- '---\nstatus: Active\n---\n\n# Roadmap\n\n## Features\n\n### Feature 1: first\n**Dependencies:** None\n**Status:** In progress\n\n### Feature 2: second\n**Dependencies:** None\n**Status:** In progress\n\n### Feature 3: third\n**Dependencies:** None\n**Status:** Not started\n')"
printf '["%s","--role","manager"]' "$RM" > "$T/args.json"
OPEN_OUT=$(cd "$WD" && bash "$PS/coordinate-open.sh" --plugin-root "$PR" "$T/args.json" 2>"$T/open.err")
S=$(printf '%s\n' "$OPEN_OUT" | sed -n 's/^session=//p')
[ -n "$S" ] || stop "the run opens" "$(cat "$T/open.err")"
# The pause on Feature 2 cites the owner's ruling recorded in the run; the one
# on Feature 1 cites W's ruling, whose reversal stands asserted.
judge "$S" "hold the second lane"; SJ=$DECID
rows run "$(jq -nc --arg f2 "decision $S $SJ" --arg f1 "decision $W $WJ" '{"pause-f2": $f2, "pause-f1": $f1}')" "$T/run.json"
LA=$(holding lane-a '{"unit": "Feature 1", "phase": "scoping-ahead", "dispatch_status": "dispatched", "branch": "feat/first", "pull_request": ""}')
LB=$(holding lane-b '{"unit": "Feature 2", "phase": "scoping-ahead", "dispatch_status": "dispatched", "branch": "feat/second", "pull_request": ""}')
RECORD=$(record_json roadmap pause | jq -c --argjson a "$LA" --argjson b "$LB" --slurpfile r "$T/run.json" '
    .holdings = [$a, $b]
    | .standing = $r[0].standing
    | .run = [{key: "arguments", value: "--roadmap docs/roadmaps/ROADMAP-pause.md", set_by: "the human", set: "2026-10-07T10:00Z"},
              {key: "cap", value: "5", set_by: "the human", set: "2026-10-07T10:00Z"},
              {key: "coordinator", value: "lane-coord", set_by: "lane-coord", set: "2026-10-07T10:00Z"},
              {key: "reports-to", value: "the human", set_by: "the human", set: "2026-10-07T10:00Z"},
              {key: "role", value: "manager", set_by: "start --role", set: "2026-10-07T10:00Z"},
              {key: "told", value: "lane-a", set_by: "lane-coord", set: "2026-10-07T10:00Z"},
              {key: "told", value: "lane-b", set_by: "lane-coord", set: "2026-10-07T10:00Z"}]
    | .work = [{item: "Feature 1", kind: "holding", who: "lane-a", next: "scoping, then its execution", updated: "2026-10-07T10:00Z"},
               {item: "Feature 2", kind: "holding", who: "lane-b", next: "scoping, then its execution", updated: "2026-10-07T10:00Z"}]')
(cd "$WD" && session_seed "$S" "$RECORD" 2026-10-07T10:00:00Z) || stop "the record is seeded into the run" ""
# pass_on "<exit>/<state>/<the pass's line> ..." [args...]: pass_next on a stand-in
# koto that gives these answers in turn, one a tick. Prints the state and exit
# status that came back, then every call koto got.
pass_on() (
    d="$T/pass-on"
    rm -rf "$T/pass-on"
    mkdir -p "$d"
    printf '%s\n' "$1" | tr ' ' '\n' > "$d/answers"
    shift
    koto() {
        local rc st line
        [ "$1 $2" != "session dir" ] || { echo "$d"; return; }
        echo "$*" >> "$d/calls"
        IFS=/ read -r rc st line < <(sed -n "$(($(wc -l < "$d/calls")))p" "$d/answers")
        jq -nc --arg l "$line" '{type: "default_action_executed", payload: {state: "reconcile_pass", stdout: $l, stderr: "left"}}' >> "$d/koto-s.state.jsonl"
        jq -nc --arg s "$st" '{state: $s}'
        return "$rc"
    }
    out=$(pass_next s "$@" --no-cleanup); rc=$?
    echo "$(jq -r .state <<< "$out") $rc: $(tr '\n' ';' < "$d/calls")"
)
need "the evidence goes once, and the last tick's exit status comes back" \
    'pick 3: next s --with-data {"a":"b"} --no-cleanup;next s --no-cleanup;' \
    "$(pass_on "0/reconcile_pass/pending:1:1:a 3/pick/-" --with-data '{"a":"b"}')"
need "a blocked pass isn't ticked again" "reconcile_pass 0: next s --no-cleanup;" "$(pass_on "0/reconcile_pass/blocked:x 0/pick/-")"
need "another state isn't ticked again" "decide 0: next s --no-cleanup;" "$(pass_on "0/decide/pending:1:1:a 0/pick/-")"
# A pass that never finishes: once the visit has its work file, every look at
# the clock is 30 seconds after the last, so no pass launches a re-check.
echo 0 > "$T/ahead"
clock_as "[ ! -f \"$(koto session dir "$S")/coordinate-reconcile/visit.json\" ] || echo \$((\$(cat \"$T/ahead\") + 30)) > \"$T/ahead\"; echo \$((\$(\"$REAL_DATE\" +%s) + \$(cat \"$T/ahead\"))); exit"
LATE=$(WHY='' STUCK=''; reach "the run reaches reconcile" reconcile "$(at)"; printf '%s%s' "$WHY" "$STUCK")
need "a pass that never finishes is ticked $((PASS_RETICKS + 1)) times" "$((PASS_RETICKS + 1))" "$(passes)"
for w in "want [reconcile], got [reconcile_pass]" "still answers pending after $((PASS_RETICKS + 1)) ticks" "fo (findings)"; do
    case "$LATE" in *"$w"*) ;; *) needf "its failure doesn't say [$w]: $LATE" ;; esac
done
# A pass that fails, here because it can't read the clock, isn't pending.
clock_as "exit 1"
need "a pass that fails leaves the run there" reconcile_pass "$(at)"
need "  ... after one tick" "$((PASS_RETICKS + 2))" "$(passes)"
rm -f "$T/fake/date"
hold_recheck
AT=$(at)
let_recheck
need "one re-check was held back" held "$(cat "$T/held" 2>/dev/null)"
need "the run reaches reconcile once the pass that was pending is ticked again" reconcile "$AT"
crit "13. the run's ticks go on while reconcile_pass answers pending, stop after $((PASS_RETICKS + 1)) naming the re-checks left, and stop at once at a pass that failed or is blocked; the evidence goes once and the last exit status comes back"
reach "the run reaches reconcile" reconcile "$AT"
reach "and pick" pick "$(at --with-data '{"reconciled":"reported"}')"
need "before the reversal, pick marks Feature 1 and Feature 2 paused by their cited pauses, Feature 3 free" "s2 s1 free" \
    "$(paused_of "Feature 1") $(paused_of "Feature 2") $(paused_of "Feature 3")"
reach "it holds to wait" wait "$(at --with-data '{"choice":"hold"}')"
P2_BEFORE=$WHY P2_STUCK=$STUCK
WHY='' STUCK=''
# the record's Standing, as pause-read's callers read it.
stand() { (cd "$WD" && bash "$PS/state-stored-set.sh" --session "$S" --list) | jq '{standing}' > "$T/live.json"; }
stand
pread "$T/live.json" "Feature 1" "Feature 2" -- --session "$S"
need "the asserted reversal's pause is in pauses, in-force" "in-force" "$(pr -r '.pauses[] | select(.standing == "s2") | .state')"
need "  ... covers names it for Feature 1" s2 "$(pr -r '.covers["Feature 1"]')"
need "  ... pick marks Feature 1 paused by it" s2 "$(paused_of "Feature 1")"
crit "3. a cited pause whose only reversal stands asserted (koto's chain broken) still holds: in pauses in-force, covers names it for Feature 1, and pick marks Feature 1 paused"

WHY=$P2_BEFORE STUCK=$P2_STUCK
reverse "$S" "$SJ" "$S" --by person:owner --surface relay
need "the owner's reversal in the run's newest member stands verified" verified "$REV"
reach "a resume tick brings pick" pick "$(at --with-data '{"event":"resume"}')"
need "pick marks Feature 2 free, Feature 1 still paused" "free s2" "$(paused_of "Feature 2") $(paused_of "Feature 1")"
stand
pread "$T/live.json" "Feature 1" "Feature 2" -- --session "$S"
need "the read lists no pause for Feature 2" "s2" "$(pr -r '[.pauses[].standing] | join(" ")')"
need "  ... covers gives null for Feature 2" null "$(pr -c '.covers["Feature 2"]')"
(cd "$WD" && bash "$PS/state-handover.sh" --session "$S") > "$T/handover.json" 2> "$T/handover.err" || needf "the handover read: $(cat "$T/handover.err")"
need "the handover lists the pause under superseded, with its reversal and reason" "s1 pause $S verified the hold is lifted" \
    "$(jq -r '[.rule_lists[] | select(.list == "superseded") | .rows[]] | map("\(.standing) \(.kind) \(.reversal.session // "none") \(.reversal.standing // "none") \(.reversal.reason // "none")") | join(",")' "$T/handover.json" 2>&1)"
need "  ... the asserted one under asserted-reversal" s2 \
    "$(jq -r '[.rule_lists[] | select(.list == "asserted-reversal") | .rows[].standing] | join(",")' "$T/handover.json" 2>&1)"
reach "sending Feature 2's lane its execution goes ahead" dispatch "$(send lane-b)"
reach "  ... the dispatch check's verdict is ok, not paused" ok "$(stored_verdict "$S" coord/dispatch_check.json)"
crit "2. once the owner reverses the cited pause on Feature 2 in the run's newest member (a reversal standing verified), the read lists no pause for it, covers gives null, pick marks Feature 2 free and the dispatch check sends it; on a record holding a rule row the handover lists the pause as superseded, with its reversal"

# ---- 12 ---------------------------------------------------------------------
BASE=$(git -C "$REPO_ROOT" rev-parse --verify -q origin/main 2>/dev/null) || BASE=$(git -C "$REPO_ROOT" rev-parse --verify -q main 2>/dev/null) || BASE=
if [ -n "$BASE" ]; then
    git -C "$REPO_ROOT" show "$BASE:skills/coordinate/koto-templates/coordinate.compat.json" > "$T/base.compat.json" 2> "$T/base.err" \
        || needf "the base's coordinate.compat.json can't be read: $(cat "$T/base.err")"
    # compat stays the base's only while the template keeps the structure the
    # base lists at its compat (standing-provenance_engine_test.sh's guard).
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
crit "12. scripts/check-template-compat.sh passes against the base branch's coordinate.compat.json, compat unchanged while the template keeps the base's structure"

report
done_tests pause-cite-engine
