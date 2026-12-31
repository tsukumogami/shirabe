#!/usr/bin/env bash
# need-raise_engine_test.sh -- every "Blocked on you" row the progress table prints
# is backed by an entry `shirabe question pending` lists, against real koto
# and a real shirabe:
#   - need-raise.sh raises a need with a full question and options that say
#     what happens next, which `render --need` offers;
#   - its key is stable: the same blocker raised again reuses the one open
#     question, and two different blockers never share one;
#   - a question left open with its content not confirmed is reported raised,
#     and a second run reuses it, whether its content can be read by then or not;
#   - no need's words are refused, a name in them that `raise` takes for a
#     code included: the name stays in what is needed;
#   - need-raise.sh as plugins 0.83.0, 0.84.0 and 0.85.0 shipped it, whose
#     texts name a run or a path and, up to 0.84.0, say nothing of what happens
#     next, still gets every kind of need into the owner's list. The one of
#     0.71.0 is tried on a held run and a host change, and origin-hold.sh as
#     plugins 0.84.0 and 0.85.0 shipped it on its own question;
#   - the teardown row of #2667 and the forced `--to` and refused host
#     change of #2633 are each raised, listed under `needs`, and the table's
#     row names the question pending lists;
#   - the table always prints: a row with no need behind it is marked not
#     yet backed, and so is every row a failed, partial or slow queue read
#     can't confirm.
#
# Usage: bash skills/coordinate/scripts/need-raise_engine_test.sh
#   shirabe from SHIRABE_BIN, the tree's target/release/shirabe, or PATH;
#   koto on PATH; jq.
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
unset KOTO_RUN_MODE CLAUDE_CODE_SESSION_ATTENDED CLAUDE_CONFIG_DIR CLAUDE_CODE_SESSION_ID KOTO_ANCHOR SHIRABE_PRE_ACTION_HOOK NIWA_DISPATCH_MODE
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../../.." && pwd)
PASS=0 FAIL=0
ok()  { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }
eq()  { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "want [$2], got [$3]"; fi; }
for tool in koto jq; do command -v "$tool" > /dev/null || { bad "$tool is not on PATH"; echo "need-raise: $PASS passed, $FAIL failed"; exit 1; }; done
SHIRABE=${SHIRABE_BIN:-}
[ -n "$SHIRABE" ] || { [ -x "$REPO/target/release/shirabe" ] && SHIRABE="$REPO/target/release/shirabe"; }
[ -n "$SHIRABE" ] || SHIRABE=$(command -v shirabe) || SHIRABE=
[ -n "$SHIRABE" ] && [ -x "$SHIRABE" ] || { bad "no shirabe in SHIRABE_BIN, target/release or PATH; build one first (cargo build --release)"; echo "need-raise: $PASS passed, $FAIL failed"; exit 1; }
export SHIRABE_BIN=$SHIRABE
# The real queue reads below get a deadline well past the 8 s default, so a
# loaded host running every suite at once doesn't mark a backed row unbacked.
# The slow-read case sets its own short deadline.
export PROGRESS_QUEUE_DEADLINE=120

T=$(mktemp -d "${TMPDIR:-/tmp}/need-raise-test.XXXXXX") || exit 1
ktg_on_exit 'rm -rf "$T"'
cd "$T" || exit 1
# need-raise.sh checks a need before raising it and stamps it after: the
# stamps go under a scratch state home, and GitHub is a stub that can't be
# reached, so a check decides nothing and every need here is raised.
export XDG_STATE_HOME="$T/state"
printf '%s\n' '#!/usr/bin/env bash' 'echo "HTTP 503: unreachable" >&2; exit 1' > "$T/gh"
chmod 755 "$T/gh"
export GH="$T/gh"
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
koto init coord --template "$T/two.md" > /dev/null 2> "$T/init.err" || { bad "koto init coord" "$(cat "$T/init.err")"; exit 1; }
NR="$HERE/need-raise.sh"
raise() { bash "$NR" --session coord "$@" 2> "$T/raise.err"; }
pending() { "$SHIRABE" question pending --in coord 2>> "$T/stderr.log"; }

# --- a need with real options ----------------------------------------------
FV2="reserved-step teardown https://github.com/acme/widgets/pull/12"
R1=$(raise --need "$FV2" --waiting fv2-worker); RC=$?
ID1=${R1#raised }
eq "the teardown blocker of #2667 is raised" "0 raised" "$RC ${R1%% *}"
"$SHIRABE" question render --need "$ID1" > "$T/render.json" 2> "$T/render.err"
eq "render --need offers the teardown's own options" '["I tore it down","Keep it","Do it another way"]' \
    "$(jq -c '[.prompts[0].questions[0].options[].label]' "$T/render.json" 2> /dev/null)"
jq -e '.prompts[0].questions[0].options | (.[0].description | startswith("Recommended. The worker is no longer needed") and contains("\nWhat happens next: The coordinator reads the worker as gone"))
    and (.[1].description | test("\nWhat happens next: .*moves on without tearing it down"))
    and (.[2].description | contains("\nWhat happens next: You say how in your own words"))' "$T/render.json" > /dev/null \
    && ok "  ... each option says why to choose it and what happens next" || bad "  ... each option says why to choose it and what happens next" "$(cat "$T/render.json" "$T/render.err")"
jq -e '.prompts[0].questions[0].question | contains("held at the teardown") and contains("reserves a teardown for a person") and contains("Will you tear down")' "$T/render.json" > /dev/null \
    && ok "  ... under its context, problem and question" || bad "  ... under its context, problem and question" "$(jq -r '.prompts[0].questions[0].question' "$T/render.json")"

# --- every kind of need -------------------------------------------------------
# `raise` refuses content that says too little, so each kind's own words go
# through it here, and no option leaves out what happens next.
koto init kinds --template "$T/two.md" > /dev/null 2> "$T/init.err" || bad "koto init kinds" "$(cat "$T/init.err")"
LONG_RUN=$(printf 'manager-%0100d' 7)
LONG_STATE=$(printf 'review_%057d' 7)
KINDS=0
while IFS= read -r need; do
    KINDS=$((KINDS + 1))
    RK=$(bash "$NR" --session kinds --need "$need" 2> "$T/raise.err"); RC=$?
    "$SHIRABE" question render --need "${RK#raised }" > "$T/kind.json" 2>> "$T/raise.err" < /dev/null
    [ "$RC" = 0 ] && jq -e '.prompts[0].questions[0].options | length == 3
            and all(.[]; .description | test("[^ ] \nWhat happens next: [^ ]"))' "$T/kind.json" > /dev/null \
        && ok "raised, with what happens next for each option: $need" \
        || bad "raised, with what happens next for each option: $need" "exit $RC $RK: $(cat "$T/raise.err" "$T/kind.json")"
done << EOF
credential NPM_TOKEN
access acme/widgets
reserved-step merge https://github.com/acme/widgets/pull/21
reserved-step release https://github.com/acme/widgets/releases/tag/v1.2.0
reserved-step close https://github.com/acme/widgets/issues/22
reserved-step teardown https://github.com/acme/widgets/pull/23
reserved-step transition manager-k review
reserved-step host /srv/ws/instance-9
reserved-step transition acme_widgets_issue_12 origin_check
reserved-step transition $LONG_RUN $LONG_STATE
EOF
eq "every kind was tried, with names of every length" 10 "$KINDS"
eq "  ... and the options of a held run name neither the run nor the step" '["Skip the step","Stop the run","Do it another way"]' \
    "$(jq -c '[.prompts[0].questions[0].options[].label]' "$T/kind.json" 2> /dev/null)"
jq -e --arg r "$LONG_RUN" --arg s "$LONG_STATE" '.prompts[0]
        | (.questions[0].question | contains($r) or contains($s) | not) and (.message | contains($r) and contains($s))' "$T/kind.json" > /dev/null \
    && ok "  ... and what is needed gives both in full" || bad "  ... and what is needed gives both in full" "$(cat "$T/kind.json")"

# A credential or a repository can have a name `raise` refuses. The need is
# raised all the same: the question says what the name stands for, and what
# is needed gives the name.
while read -r need name said; do
    RK=$(bash "$NR" --session kinds --need "$need $name" 2> "$T/raise.err"); RC=$?
    "$SHIRABE" question render --need "${RK#raised }" > "$T/kind.json" 2>> "$T/raise.err" < /dev/null
    [ "$RC" = 0 ] && jq -e --arg n "$name" --arg said "$said" '.prompts[0]
            | (.questions[0].question | contains($said) and (contains($n) | not))
                and (.message | split($n) | length == 2)' "$T/kind.json" > /dev/null \
        && ok "raised without its name in the question: $need $name" \
        || bad "raised without its name in the question: $need $name" "exit $RC $RK: $(cat "$T/raise.err" "$T/kind.json")"
done << 'EOF'
credential npm_token the credential
access acme/deploy.sh the repository
EOF
RK=$(bash "$NR" --session kinds --need "reserved-step teardown acme/deploy.sh#12" 2> "$T/raise.err"); RC=$?
eq "a repository named like a script can stand in a reference to its pull request" "0 raised" "$RC ${RK%% *}"

# --- an older plugin's need-raise.sh -------------------------------------------
# A session keeps the plugin it started with while an upgrade replaces the
# shirabe it calls. testdata/need-raise-0.83.0.sh is that plugin's script, and
# 0.84.0, the last to send a need this way, shipped the same bytes and the
# same two libraries. need-raise-0.71.0.sh is the one of 0.68.0 to 0.71.0,
# whose text for a held run is another, and need-raise-0.85.0.sh is 0.85.0's:
# fixed copies nobody updates. Each is laid beside the current need-lib.sh and
# phrasing-lib.sh, which are the same bytes as 0.83.0's.
lay_plugin() {
    mkdir -p "$T/plugin-$1/skills/coordinate/scripts" "$T/plugin-$1/skills/coordinate/references"
    cp "$2" "$T/plugin-$1/skills/coordinate/scripts/need-raise.sh"
    cp "$HERE/need-lib.sh" "$HERE/phrasing-lib.sh" "$T/plugin-$1/skills/coordinate/scripts/"
    cp "$HERE/../references/decision-phrasings.tsv" "$T/plugin-$1/skills/coordinate/references/"
}
lay_plugin 0.71.0 "$HERE/testdata/need-raise-0.71.0.sh"
lay_plugin 0.83.0 "$HERE/testdata/need-raise-0.83.0.sh"
lay_plugin 0.84.0 "$HERE/testdata/need-raise-0.83.0.sh"
lay_plugin 0.85.0 "$HERE/testdata/need-raise-0.85.0.sh"
OLDP="$T/plugin-0.83.0"
sha256_of() { if command -v sha256sum > /dev/null; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d ' ' -f 1; }
while read -r sum lib; do
    if [ "$(sha256_of "$HERE/$lib")" = "$sum" ]; then ok "$lib is the one plugin 0.83.0 shipped"; else
        bad "$lib is the one plugin 0.83.0 shipped" "it changed since; add 0.83.0's copy as testdata/${lib%.sh}-0.83.0.sh and lay that one beside the old need-raise.sh here"
    fi
done << EOF
4e4b3ae6b660660c4ef7aad99210041172d883d383ffe3c0148056ac2ea33b6a need-lib.sh
29f5d6394b3edda2602131b3fdd04f3bcd0968f0b38d2b1b8da26cbc02c3ed1b phrasing-lib.sh
EOF
koto init older --template "$T/two.md" > /dev/null 2> "$T/init.err" || bad "koto init older" "$(cat "$T/init.err")"
OLDKINDS=0
while IFS= read -r need; do
    OLDKINDS=$((OLDKINDS + 1))
    RK=$(bash "$OLDP/skills/coordinate/scripts/need-raise.sh" --session older --need "$need" 2> "$T/raise.err"); RC=$?
    IDK=${RK#raised }
    "$SHIRABE" question pending --in older > "$T/older.json" 2>> "$T/raise.err" < /dev/null
    "$SHIRABE" question render --need "$IDK" > "$T/kind.json" 2>> "$T/raise.err" < /dev/null
    [ "$RC" = 0 ] && jq -e --arg id "$IDK" 'any(.needs[]; .identity == $id)' "$T/older.json" > /dev/null \
        && jq -e '.prompts[0] | (.questions[0].options | length == 3) and (.message | contains("Not recorded: what happens next, for "))' "$T/kind.json" > /dev/null \
        && ok "0.83.0's script gets it to the owner, with what it lacks named: $need" \
        || bad "0.83.0's script gets it to the owner, with what it lacks named: $need" "exit $RC $RK: $(cat "$T/raise.err" "$T/kind.json")"
done << EOF
credential NPM_TOKEN
access acme/widgets
reserved-step merge https://github.com/acme/widgets/pull/21
reserved-step release https://github.com/acme/widgets/releases/tag/v1.2.0
reserved-step close https://github.com/acme/widgets/issues/22
reserved-step teardown https://github.com/acme/widgets/pull/23
reserved-step transition manager-k review
reserved-step transition acme_widgets_issue_12 origin_check
reserved-step host /srv/ws/instance-9
EOF
eq "  ... and every kind was tried" 9 "$OLDKINDS"
# Its own need-lib.sh took no step after the run's name; the current one asks
# for it, and the script's text doesn't name it.
koto init older71 --template "$T/two.md" > /dev/null 2> "$T/init.err" || bad "koto init older71" "$(cat "$T/init.err")"
for need in "reserved-step transition acme_widgets_issue_12 origin_check" "reserved-step host /srv/ws/instance-9"; do
    RK=$(bash "$T/plugin-0.71.0/skills/coordinate/scripts/need-raise.sh" --session older71 --need "$need" 2> "$T/raise.err"); RC=$?
    "$SHIRABE" question render --need "${RK#raised }" > "$T/kind.json" 2>> "$T/raise.err" < /dev/null
    [ "$RC" = 0 ] && jq -e '.prompts[0] | (.questions[0].options | length == 3) and (.message | contains("Not recorded: what happens next, for "))' "$T/kind.json" > /dev/null \
        && ok "0.71.0's script gets it to the owner, with what it lacks named: $need" \
        || bad "0.71.0's script gets it to the owner, with what it lacks named: $need" "exit $RC $RK: $(cat "$T/raise.err" "$T/kind.json")"
done
koto init older85 --template "$T/two.md" > /dev/null 2> "$T/init.err" || bad "koto init older85" "$(cat "$T/init.err")"
OLDKINDS=0
while IFS= read -r need; do
    OLDKINDS=$((OLDKINDS + 1))
    RK=$(bash "$T/plugin-0.85.0/skills/coordinate/scripts/need-raise.sh" --session older85 --need "$need" 2> "$T/raise.err"); RC=$?
    "$SHIRABE" question render --need "${RK#raised }" > "$T/kind.json" 2>> "$T/raise.err" < /dev/null
    [ "$RC" = 0 ] && jq -e '.prompts[0] | (.questions[0].options | length == 3) and (.message | contains("Not recorded:") | not)' "$T/kind.json" > /dev/null \
        && ok "0.85.0's script gets it to the owner: $need" \
        || bad "0.85.0's script gets it to the owner: $need" "exit $RC $RK: $(cat "$T/raise.err" "$T/kind.json")"
done << EOF
credential npm_token
access acme/deploy.sh
reserved-step merge https://github.com/acme/widgets/pull/21
reserved-step release https://github.com/acme/widgets/releases/tag/v1.2.0
reserved-step close https://github.com/acme/widgets/issues/22
reserved-step teardown https://github.com/acme/widgets/pull/23
reserved-step transition acme_widgets_issue_12 origin_check
reserved-step transition $LONG_RUN $LONG_STATE
reserved-step host /srv/ws/instance-9
EOF
eq "  ... and every kind was tried" 9 "$OLDKINDS"

# --- the question's label ---------------------------------------------------
# The label is the need word for word, which is where the re-check reads what
# to check. Over the 128 bytes a label may have it is shortened, and two needs
# still never share one: koto lets an answer settle another question with the
# same label.
label_of() { "$SHIRABE" question pending --in kinds 2>> "$T/stderr.log" | jq -r --arg id "$1" '.needs[] | select(.identity == $id) | .label'; }
lraise() { bash "$NR" --session kinds --need "$1" 2>> "$T/stderr.log"; }
P104=/srv/$(printf '%0104d' 7)
N128="reserved-step host $P104"
N129A="${N128}a" N129B="${N128}b"
eq "the need at the limit is 128 bytes, the longer ones 129" "128 129 129" "${#N128} ${#N129A} ${#N129B}"
L1=$(lraise "$N128") LA=$(lraise "$N129A") LB=$(lraise "$N129B")
eq "a need of 128 bytes is its own label, letter for letter" "$N128" "$(label_of "${L1#raised }")"
LABA=$(label_of "${LA#raised }") LABB=$(label_of "${LB#raised }")
[ "$LABA" != "$N129A" ] && [ "${#LABA}" -le 128 ] && [ "${LABA:0:30}" = "${N129A:0:30}" ] \
    && ok "one byte more is shortened, and keeps the kind, the step and the start of the name" \
    || bad "one byte more is shortened, and keeps the kind, the step and the start of the name" "$LABA"
[ -n "$LABB" ] && [ "$LABA" != "$LABB" ] \
    && ok "two long needs that differ in their last character have labels of their own" \
    || bad "two long needs that differ in their last character have labels of their own" "$LABA / $LABB"
eq "a long need raised again, spaced differently, reuses its one question" "reused ${LA#raised }" "$(lraise "reserved-step   host  ${N129A#reserved-step host }")"
LW=$(lraise "$(printf 'reserved-step %120s host   /srv/ws/instance-77' '')")
eq "a need that is long only for its spaces is its own label, spaced once" "reserved-step host /srv/ws/instance-77" "$(label_of "${LW#raised }")"
"$SHIRABE" question recheck --in kinds > "$T/recheck.json" 2>> "$T/stderr.log"
eq "the re-check takes a shortened label for no other need: it checks nothing" "unchecked" \
    "$(jq -r --arg id "${LA#raised }" '.needs[] | select(.identity == $id) | .result' "$T/recheck.json")"

# --- the hold on an unconfirmed origin -------------------------------------
# origin-hold.sh only writes the content, and the coordinator raises it: what
# it writes has to be content `raise` takes.
# That holds for 0.84.0's and 0.85.0's script too, which quote the reason a
# result is held for: a coordinator keeps the plugin it started with. 0.84.0's
# says for neither answer what happens next, and the prompt says so.
cp "$HERE/testdata/origin-hold-0.84.0.sh" "$T/plugin-0.84.0/skills/coordinate/scripts/origin-hold.sh"
cp "$HERE/testdata/origin-hold-0.85.0.sh" "$T/plugin-0.85.0/skills/coordinate/scripts/origin-hold.sh"
cp "$HERE/dispatch-common.sh" "$T/plugin-0.84.0/skills/coordinate/scripts/"
cp "$HERE/dispatch-common.sh" "$T/plugin-0.85.0/skills/coordinate/scripts/"
HOLDS=0
while read -r plugin status reason; do
    HOLDS=$((HOLDS + 1))
    case "$plugin" in
        current) script="$HERE/origin-hold.sh" ;;
        0.84.0) script="$T/plugin-0.84.0/skills/coordinate/scripts/origin-hold.sh" ;;
        0.85.0) script="$T/plugin-0.85.0/skills/coordinate/scripts/origin-hold.sh" ;;
    esac
    phrase="not confirmed as the delegate's"
    [ "$status" = not_confirmed ] || phrase="origin unchecked"
    jq -n --arg s "$status" --arg r "$reason" --arg p "$phrase" \
        '{status: $s, topic: "queue-reader", session: "worker-alpha", reason: $r, request: "req-hold", leg: "work-on", phrase: $p}' > "$T/hold.json"
    koto context add coord origin_hold --from-file "$T/hold.json" > /dev/null 2> "$T/hold.err" || bad "koto context add origin_hold" "$(cat "$T/hold.err")"
    bash "$script" content --session coord --out "$T/hold.content.json" 2> "$T/hold.err" < /dev/null; RC=$?
    HOLDA=$("$SHIRABE" question attempt --in coord --what "whether to land the held result $HOLDS" --result undecided --ground reserved-step 2>> "$T/hold.err" < /dev/null | jq -r '.id // empty')
    HOLDQ=$("$SHIRABE" question raise --in coord --content "$T/hold.content.json" --to person:owner --key "alpha/origin-hold-$HOLDS" --attempt "$HOLDA" 2>> "$T/hold.err" < /dev/null | jq -r '.identity // empty')
    "$SHIRABE" question render "$HOLDQ" > "$T/hold.render.json" 2>> "$T/hold.err" < /dev/null
    [ "$RC" = 0 ] && [ -n "$HOLDQ" ] && jq -e --arg plugin "$plugin" '.prompts[0].message
            | contains("Not recorded: what happens next, for ") == ($plugin == "0.84.0")' "$T/hold.render.json" > /dev/null \
        && ok "raise takes for the owner what $plugin's origin-hold.sh writes: $status $reason" \
        || bad "raise takes for the owner what $plugin's origin-hold.sh writes: $status $reason" "exit $RC: $(cat "$T/hold.err" "$T/hold.content.json" "$T/hold.render.json")"
done << 'EOF'
current not_confirmed id_differs
current not_confirmed stamp_missing
current not_confirmed stamp_unknown
current not_confirmed different_driver
current not_confirmed request_not_on_host
current unchecked
current unreadable
0.84.0 not_confirmed id_differs
0.84.0 not_confirmed request_not_on_host
0.84.0 unchecked
0.84.0 unreadable
0.85.0 not_confirmed id_differs
0.85.0 not_confirmed request_not_on_host
0.85.0 unchecked
0.85.0 unreadable
EOF
eq "  ... and every case was tried" 15 "$HOLDS"

# --- a stable key -------------------------------------------------------------
R2=$(raise --need "reserved-step   teardown  https://github.com/acme/widgets/pull/12"); RC=$?
eq "the same blocker raised again (spaced differently) reuses its one question" "0 reused $ID1" "$RC $R2"
KEY=$(. "$HERE/need-lib.sh"; need_key "$FV2")
eq "  ... and pending lists one open need under its key" "1" "$(pending | jq --arg k "$KEY" '[.needs[] | select(.key == $k)] | length')"
R3=$(raise --need "reserved-step teardown https://github.com/acme/widgets/pull/13"); RC=$?
ID3=${R3#raised }
[ "$RC" = 0 ] && [ "${R3%% *}" = raised ] && [ "$ID3" != "$ID1" ] \
    && ok "a different blocker gets a question of its own" || bad "a different blocker gets a question of its own" "$RC $R3 vs $ID1: $(cat "$T/raise.err")"
K3=$(. "$HERE/need-lib.sh"; need_key "reserved-step teardown https://github.com/acme/widgets/pull/13")
[ "$K3" != "$KEY" ] && ok "  ... under a key of its own" || bad "  ... under a key of its own" "$K3"

# --- --need-file ------------------------------------------------------------------
# The need read from a file the coordinator wrote, so a worker's words never
# pass through its shell. Only a regular file under TMPDIR is read.
TD="$T/tmpd"
mkdir -p "$TD/adir" "$T/outside" || exit 1
printf '%s\n' "$FV2" > "$TD/need"
R4=$(TMPDIR="$TD" raise --need-file "$TD/need"); RC=$?
eq "--need-file raises the same need as --need" "0 reused $ID1" "$RC $R4"
HOSTILE='reserved-step teardown $(touch pwned-sub) `touch pwned-tick` "quoted" \ back'
printf '%s' "$HOSTILE" > "$TD/hostile"
printf '%s' "$FV2" > "$T/outside/need"
ln -s "$TD/need" "$TD/needlink"
(cd "$T" && TMPDIR="$TD" bash "$NR" --session coord --need-file "$TD/hostile" > /dev/null 2> "$T/hostile.err"); RC=$?
[ "$RC" = 1 ] && [ ! -e "$T/pwned-sub" ] && [ ! -e "$T/pwned-tick" ] && grep -qF "refused:" "$T/hostile.err" \
    && ok "--need-file: a need off the grammar is refused by the grammar, and nothing in it ran" \
    || bad "--need-file: a hostile need" "exit $RC: $(cat "$T/hostile.err")"
TMPDIR="$TD" raise --need-file "$TD/needlink" > /dev/null; RC=$?
TMPDIR="$TD" raise --need-file "$TD/adir" > /dev/null; RC="$RC $?"
TMPDIR="$TD" raise --need-file "$T/outside/need" > /dev/null; RC="$RC $?"
TMPDIR="$TD" raise --need "$FV2" --need-file "$TD/need" > /dev/null; RC="$RC $?"
TMPDIR="$TD" raise --need-file "" > /dev/null; RC="$RC $?"
eq "--need-file refuses a symlink, a directory, a file outside TMPDIR, --need beside it and an empty path" "64 64 64 64 64" "$RC"

# --- a need whose content can't be read back ------------------------------------
# koto, answering every content read with nothing while $T/unread exists.
REAL_KOTO=$(command -v koto)
mkdir -p "$T/kbin" || exit 1
cat > "$T/kbin/koto" <<EOF
#!/usr/bin/env bash
if [ -e "$T/unread" ] && [ "\${1:-} \${2:-} \${3:-}" = "decisions content read" ]; then exit 0; fi
exec "$REAL_KOTO" "\$@"
EOF
chmod 755 "$T/kbin/koto"
unread_raise() { PATH="$T/kbin:$PATH" raise "$@"; }
UNREAD="reserved-step teardown https://github.com/acme/widgets/pull/15"
KU=$(. "$HERE/need-lib.sh"; need_key "$UNREAD")
: > "$T/unread"
RU=$(unread_raise --need "$UNREAD"); RC=$?
IDU=${RU#raised }
[ "$RC" = 0 ] && [ "${RU%% *}" = raised ] && [ -n "$IDU" ] && grep -qF "$IDU is open, but its content could not be read back" "$T/raise.err" \
    && ok "a need whose content can't be read back is raised, and stderr says it isn't confirmed" \
    || bad "a need whose content can't be read back is raised" "exit $RC [$RU]: $(cat "$T/raise.err")"
RU2=$(unread_raise --need "$UNREAD"); RC=$?
eq "  ... a second run while it can't be read reuses it" "0 reused $IDU" "$RC $RU2"
grep -qF "withdrew" "$T/raise.err" && bad "  ... and withdraws nothing" "$(cat "$T/raise.err")" || ok "  ... and withdraws nothing"
PU=$(PATH="$T/kbin:$PATH" pending)
jq -e --arg q "$IDU" '([(.unread_questions // [])[] | select(.identity == $q)] | length) == 1 and ([(.incomplete // [])[] | select(.identity == $q)] | length) == 0' <<< "$PU" > /dev/null \
    && ok "  ... pending lists it as unread, not as incomplete" || bad "  ... pending lists it as unread, not as incomplete" "$PU"
rm -f "$T/unread"
RU3=$(unread_raise --need "$UNREAD"); RC=$?
eq "  ... a run once it can be read reuses it" "0 reused $IDU" "$RC $RU3"
eq "  ... and pending then lists that one need under its key" "$IDU" "$(pending | jq -r --arg k "$KU" '[.needs[] | select(.key == $k) | .identity] | join(" ")')"

# --- a need raised before needs carried options --------------------------------
# Stored the old way under the need's own key, with no options: koto would
# refuse any answer to it. Raising the need again withdraws it and raises it
# with its options under the same key, so the person is never shown it.
OLD="reserved-step teardown https://github.com/acme/widgets/pull/14"
KO=$(. "$HERE/need-lib.sh"; need_key "$OLD")
jq -cnj '{context: "Coordinated work is held at a teardown.", problem: "The worker cannot finish until it is torn down.",
    ask: "Will you tear it down?", question: "Coordinated work is held at a teardown.\n\nThe worker cannot finish until it is torn down.\n\nWill you tear it down?",
    need: "reserved-step", needed: "teardown #14, reserved for a person", ground: "A step reserved to the owner: the coordinator may not take it.",
    waiting: [], label: "reserved-step teardown #14"}' > "$T/legacy.bytes"
LPKT="sha256:$( (sha256sum 2> /dev/null || shasum -a 256) < "$T/legacy.bytes" | cut -d' ' -f1)"
LID=$(koto decisions record --kind=escalate --outcome=escalated --subject=question=q "--subject=text=Will you tear it down?" \
    --subject=recipient=person:owner "--subject=label=reserved-step teardown #14" --subject=need=reserved-step \
    "--subject=packet=$LPKT" "--subject=key=$KO" --by=session -- coord 2>> "$T/stderr.log" | jq -r '.id // empty')
koto decisions content write "--file=$T/legacy.bytes" -- coord "$LID" > "$T/legacy.out" 2>> "$T/stderr.log"
QO=$(jq -r '.question // empty' "$T/legacy.out" 2>> "$T/stderr.log")
# koto 0.55.0 and later store no need without options (ask_incomplete on
# options), so one can't be made here: the escalate is withdrawn and the
# checks on it are left out. A store an older koto wrote still holds them.
if [ -z "$QO" ] && [ "$(jq -r '.code // .error.code // empty' "$T/legacy.out" 2>> "$T/stderr.log")" = ask_incomplete ]; then
    koto decisions answer --in coord --outcome withdrawn --reason "koto refused the legacy content" --by session coord "$LID" > /dev/null 2>> "$T/stderr.log"
    echo "left out: a need stored with no options (this koto refuses to store one; ask_incomplete)"
else
"$SHIRABE" question render --need "$QO" > "$T/old.json" 2> /dev/null; RC=$?
[ -n "$QO" ] && [ "$RC" = 5 ] && [ "$(jq -r '.error.code' "$T/old.json")" = need_without_options ] \
    && [ "$(pending | jq -r --arg q "$QO" '[.needs[] | select(.identity == $q) | .unanswerable][0]')" = "raised before needs carried options; the raiser must raise it again" ] \
    && ok "a need stored with no options gets no prompt, and pending says the raiser must raise it again" \
    || bad "a need stored with no options gets no prompt" "[$QO] exit $RC: $(cat "$T/old.json")"
RO=$(raise --need "$OLD"); RC=$?
IDO=${RO#raised }
pending > "$T/pending-old.json"
[ "$RC" = 0 ] && [ "${RO%% *}" = raised ] && [ "$IDO" != "$QO" ] \
    && [ "$(jq --arg q "$QO" '[.needs[] | select(.identity == $q)] | length' "$T/pending-old.json")" = 0 ] \
    && [ "$(jq -r --arg k "$KO" '[.needs[] | select(.key == $k) | .identity] | join(" ")' "$T/pending-old.json")" = "$IDO" ] \
    && grep -qF "withdrew $QO" "$T/raise.err" \
    && ok "raising it again withdraws it and raises it with its options under the same key" \
    || bad "raising it again withdraws the option-less need" "exit $RC [$RO] old $QO: $(cat "$T/raise.err") $(jq -c '[.needs[] | {identity, key}]' "$T/pending-old.json")"
"$SHIRABE" question render --need "$IDO" > "$T/new.json" 2> /dev/null
eq "  ... and the person is shown its options" '["I tore it down","Keep it","Do it another way"]' \
    "$(jq -c '[.prompts[0].questions[0].options[].label]' "$T/new.json" 2> /dev/null)"
fi

# --- the two cases of #2633 ---------------------------------------------------
TO="reserved-step transition manager-a review"
HOST="reserved-step host /srv/ws/instance-3"
RT=$(raise --need "$TO"); IDT=${RT#raised }
RH=$(raise --need "$HOST"); IDH=${RH#raised }
eq "a wedged run's way forward and a host change teardown refused are raised" "raised raised" "${RT%% *} ${RH%% *}"
# A wedged run's question asks the owner for an outcome and never asks them to
# run an engine command. The run and the state the way forward skips stand in
# what is needed, which is shown with it.
"$SHIRABE" question render --need "$IDT" > "$T/wedged.json" 2> /dev/null
eq "  ... the wedged run's options are outcomes" '["Skip the step","Stop the run","Do it another way"]' \
    "$(jq -c '[.prompts[0].questions[0].options[].label]' "$T/wedged.json" 2> /dev/null)"
jq -e '[.prompts[0].questions[0].question, (.prompts[0].questions[0].options[].description)] | join(" ")
        | contains("skip") and (test("koto|--to|`|manager-a") | not)' "$T/wedged.json" > /dev/null \
    && jq -e '.prompts[0].message | contains("manager-a") and contains("review")' "$T/wedged.json" > /dev/null \
    && ok "  ... its question says the step is skipped and holds no engine command, and what is needed names it" \
    || bad "  ... its question says the step is skipped and holds no engine command, and what is needed names it" "$(jq -c '.prompts[0] | {message, questions}' "$T/wedged.json")"
pending > "$T/pending.json"
for id in "$ID1" "$ID3" "$IDT" "$IDH"; do
    jq -e --arg id "$id" '[.needs[] | select(.identity == $id)] | length == 1' "$T/pending.json" > /dev/null \
        && ok "pending lists $id under needs" || bad "pending lists $id under needs" "$(jq -c '[.needs[] | {identity, key}]' "$T/pending.json")"
done
raise --need "reserved-step host relative/x" > /dev/null; eq "a need outside the grammar is refused" 1 "$?"
raise --need "credential decide-whether-to-ship" > /dev/null; eq "a need that reads as a decision is refused" 1 "$?"

# --- the progress table's rows ------------------------------------------------
jq '.holdings += [
      {worker: "fv2-worker", unit: "FV2", phase: "executing", dispatch_status: "dispatched", parked: false, pull_request: "[#12](https://github.com/acme/widgets/pull/12)"},
      {worker: "manager-a", unit: "Feature 8", phase: "executing", dispatch_status: "dispatched", parked: false, pull_request: ""},
      {worker: "manager-b", unit: "Feature 9", phase: "executing", dispatch_status: "dispatched", parked: false, pull_request: ""}
    ]' "$HERE/testdata/progress/pick.json" > "$T/pick.json"
view() {
    bash "$HERE/progress-view.sh" --merge-order plugin-sandbox,plugin-manifest "$@" \
        --blocked fv2-worker="$FV2" --blocked manager-a="$TO" --blocked manager-b="$HOST" \
        --blocked plugin-cli="credential NPM_TOKEN" "$T/pick.json" 2> "$T/view.err"
}
OUT=$(view --queue coord); RC=$?
eq "the table renders with the queue read" "0" "$RC$( [ "$RC" = 0 ] || cat "$T/view.err")"
row() { printf '%s\n' "$OUT" | grep -F "| \`$1\` |"; }
for pair in "fv2-worker $ID1" "manager-a $IDT" "manager-b $IDH"; do
    w=${pair%% *} id=${pair#* }
    row "$w" | grep -qF "| blocked; question \`$id\` |" \
        && ok "the $w row names the question pending lists" || bad "the $w row names the question pending lists" "$(row "$w")"
done
row fv2-worker | grep -qF "| teardown https://github.com/acme/widgets/pull/12, reserved for a person |" \
    && ok "  ... and keeps its need's words" || bad "  ... and keeps its need's words" "$(row fv2-worker)"
# A row no recorded need backs is left out of Blocked on you, and named on
# stderr: the table never shows a person a block nothing records.
row plugin-cli | grep -qF '| Blocked on you |' \
    && bad "a row with no need behind it is left out of Blocked on you" "$(row plugin-cli)" || ok "a row with no need behind it is left out of Blocked on you"
grep -qF "refused: plugin-cli: no recorded need under $(. "$HERE/need-lib.sh"; need_key "credential NPM_TOKEN")" "$T/view.err" \
    && ok "  ... and named on stderr" || bad "  ... and named on stderr" "$(cat "$T/view.err")"
# Every person-bound row the table prints is backed by a listed need.
BLOCKED_ROWS=$(printf '%s\n' "$OUT" | grep -c '^| Blocked on you |')
MARKED=$(printf '%s\n' "$OUT" | grep '^| Blocked on you |' | grep -c '| blocked; question `')
eq "every Blocked on you row is backed by a listed need" "3 3" "$BLOCKED_ROWS $MARKED"

# A queue read that fails, or that runs past its deadline, never refuses the
# table: its rows say why they couldn't be confirmed.
cat > "$T/shirabe-fail" <<'EOS'
#!/usr/bin/env bash
echo '{"error":{"code":"koto_failed","message":"koto is down"}}'; exit 5
EOS
cat > "$T/shirabe-slow" <<'EOS'
#!/usr/bin/env bash
sleep 5; echo '{"needs":[]}'
EOS
chmod +x "$T/shirabe-fail" "$T/shirabe-slow"
OUT=$(SHIRABE_BIN="$T/shirabe-fail" view --queue coord); RC=$?
[ "$RC" = 0 ] && row fv2-worker | grep -qF "| blocked; not yet backed (the question queue read failed (exit 5)) |" \
    && ok "a failed queue read prints the table, the rows marked not yet backed" || bad "a failed queue read prints the table" "exit $RC: $OUT $(cat "$T/view.err")"
# A partial read: pending says some sessions could not be read. A row whose
# need it still lists is backed; one it doesn't list says the read was partial.
cat > "$T/shirabe-partial" <<EOS
#!/usr/bin/env bash
"$SHIRABE" "\$@" | jq -c '.incomplete = [{"session":"other","reason":"unreadable"}]'
EOS
chmod +x "$T/shirabe-partial"
OUT=$(SHIRABE_BIN="$T/shirabe-partial" view --queue coord); RC=$?
[ "$RC" = 0 ] && row fv2-worker | grep -qF "| blocked; question \`$ID1\` |" \
    && row plugin-cli | grep -qF "| blocked; not yet backed (the question queue read was partial; no open need under" \
    && ok "a partial queue read backs the rows it lists and marks the rest" || bad "a partial queue read backs what it lists" "exit $RC: $OUT $(cat "$T/view.err")"
# A need pending lists under `met` (its last check found it met) is named as
# waiting on its withdrawal, never as not backed.
cat > "$T/shirabe-met" <<EOS
#!/usr/bin/env bash
"$SHIRABE" "\$@" | jq -c --arg id "$ID1" '.met = [.needs[] | select(.identity == \$id)] | .needs |= map(select(.identity != \$id))'
EOS
chmod +x "$T/shirabe-met"
OUT=$(SHIRABE_BIN="$T/shirabe-met" view --queue coord); RC=$?
[ "$RC" = 0 ] && row fv2-worker | grep -qF "| met-pending-withdraw; question \`$ID1\` was last found met |" \
    && ok "a need listed as met reads met-pending-withdraw, not not-yet-backed" || bad "a need listed as met reads met-pending-withdraw" "exit $RC: $(row fv2-worker) $(cat "$T/view.err")"
START=$(date +%s)
OUT=$(SHIRABE_BIN="$T/shirabe-slow" PROGRESS_QUEUE_DEADLINE=1 view --queue coord); RC=$?
END=$(date +%s)
[ "$RC" = 0 ] && row manager-a | grep -qF "| blocked; not yet backed (the question queue read timed out after 1s) |" && [ $((END - START)) -lt 5 ] \
    && ok "a slow queue read is cut at its deadline and the table still prints" || bad "a slow queue read is cut at its deadline" "exit $RC in $((END - START))s: $OUT $(cat "$T/view.err")"
OUT=$(bash "$HERE/progress-view.sh" --merge-order plugin-sandbox,plugin-manifest --dispatcher lead-coord --queue coord \
    --blocked plugin-cli="reserved-step merge #3" "$T/pick.json" 2> "$T/view.err")
row plugin-cli | grep -qF "| blocked | merge #3, for dispatcher lead-coord |" \
    && ok "a merge routed to the dispatcher asks the person nothing, and is not looked up" || bad "a dispatcher-routed merge is not looked up" "$(row plugin-cli)"
# surface_check's reports-to fallback words the step for that seat, not a
# person, and raises nothing: the row must not read as an unbacked need.
OUT=$(bash "$HERE/progress-view.sh" --merge-order plugin-sandbox,plugin-manifest --reports-to lead-coord --queue coord \
    --blocked plugin-cli="reserved-step merge #3" "$T/pick.json" 2> "$T/view.err")
row plugin-cli | grep -qF "| blocked | merge #3, for lead-coord (reports-to) |" \
    && ok "a merge routed to the reports-to seat asks the person nothing, and is not looked up" || bad "a reports-to merge is not looked up" "$(row plugin-cli)"

echo
echo "need-raise: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
