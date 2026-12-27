#!/usr/bin/env bash
# owed-answer_test.sh -- owed-answer.sh, which keeps an owner's answer koto
# hasn't recorded and records it once koto answers (shirabe#2306).
#
# Covers: --add from a not_recorded error (the Work row and the stored retry)
# and its refusals; the record refusing an owed-answer row written or removed
# by hand, and a bare --done keeping it; a retry that keeps failing staying
# owed with its tries and last cause; a retry recorded (the row and key gone);
# a question koto already shows answered ending the row with no write; two
# attempts close together making one write; an answer's retry held for the
# harness session it belongs to; a question withdrawn while owed; a koto read
# that fails or times out leaving the row as it was; a write koto doesn't
# confirm, recorded once a later read does; --end with a reason; a pick
# refused for what was typed since, and a typed reply kept from an earlier
# turn, neither of them run again; an answer kept on this machine, whose row
# says what became of its relay: not run yet, not counted, refused, or not
# readable. Every koto
# and shirabe call is a stand-in's, on a scratch store and a scratch HOME.
#
# Usage: bash skills/coordinate/scripts/owed-answer_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH"
. "$HERE/testdata/test-lib.sh"
OA="$HERE/owed-answer.sh"
RS="$HERE/state-stored-set.sh"
export HOME="$T/home"
mkdir -p "$HOME"
PATH="$HERE/testdata/question-stand-in:$PATH"
# check-skill exports SHIRABE_BIN as the tree's build; the retry here must
# reach the stand-in, whatever runs the suite.
export SHIRABE_BIN="$HERE/testdata/question-stand-in/shirabe"
export PATH
unset CLAUDE_CODE_SESSION_ID XDG_STATE_HOME

SR=coordinate-roadmap-plugin-system-20260926T070000Z
export RS_SESSION=$SR
# The record's writer as a test reaches it: the session's facts from flags.
cat > "$T/stored-set" <<EOF
#!/usr/bin/env bash
args=()
while [ \$# -gt 0 ]; do if [ "\$1" = --session ]; then shift 2; continue; fi; args+=("\$1"); shift; done
exec bash "$RS" "\${args[@]}" --scope roadmap --name plugin-system --repo "$REPO" --skip-session-checks
EOF
chmod +x "$T/stored-set"
export OWED_ANSWER_STORED_SET="$T/stored-set"
D="$KOTO_STORE/decisions"

QA=raiser-a/000000000002
QB=raiser-a/000000000003
hist() { # hist <identity> <open> [outcome] [the answer's text, else the choice err_file names]
    mkdir -p "$D/history"
    jq -nc --arg q "$1" --argjson o "$2" --arg out "${3:-}" --arg x "${4:-yes}" \
        '{identity: $q, open: $o} + (if $out == "" then {} else {answer: {session: "owner-s", id: 4, outcome: $out, text: $x}} end)' \
        > "$D/history/$(printf '%s' "$1" | tr '/' '_').json"
}
err_file() { # err_file <identity> <retry_from> [harness session]: a not_recorded error as #2308 prints it
    jq -nc --arg q "$1" --arg f "$2" --arg h "${3:-}" '{v: 1, error: ({code: "not_recorded", recorded: false, owed: true, identity: $q,
        message: "the answer is not recorded", cause: {code: "koto_timeout", message: "koto did not answer in time"},
        retry: (if $f == "any" then ["shirabe", "question", "settle", $q, "--in", "coordinate-x", "--chosen", "yes", "--reason", "it fits"]
                else ["shirabe", "question", "answer", $q, "--in", "coordinate-x", "--call", "c1", "--position", "1"] end),
        retry_command: "shirabe question ...", retry_from: $f, chosen: "yes"}
        + (if $h == "" then {} else {harness_session: $h, call: "c1", position: 1} end))}' > "$T/err.json"
}
hist_file() { printf '%s/history/%s.json' "$D" "$(printf '%s' "$1" | tr '/' '_')"; }
HOMEISH=/Users
HOMEISH+=/someone/x # a home path, which the record refuses
refusal() { # refusal <field> [extra fields, jq over $q]: the retry exits 1 with this refusal, as shirabe prints one
    local extra=$2
    echo 1 > "$D/retry-exit"
    jq -nc --arg q "$QA" --arg f "$1" '{v: 1, error: ({exit: 1, code: "refused", field: $f, identity: $q, message: ("the refusal for " + $f)} + ('"$extra"'))}' > "$D/retry-out"
}
closed_as() { # closed_as <identity> <fields, jq>: the question closed, koto's reading of it built from them
    mkdir -p "$D/history"
    jq -nc --arg q "$1" '{identity: $q, status: "in-effect", open: false, answer: null, closed_by: null} + ('"$2"')' > "$(hist_file "$1")"
}
owe() { # owe [jq over the error object]: a pick of "yes" made on 2026-09-20 in session h-owner is owed, its question open
    fresh
    err_file "$QA" harness_session h-owner
    jq -c '.error |= (.picked_at = "2026-09-20T10:00:00Z" | '"${1:-.}"')' "$T/err.json" > "$T/owe.json"
    bash "$OA" --session "$SR" --add "$T/owe.json" > /dev/null 2>&1
    hist "$QA" true
}
owner() { CLAUDE_CODE_SESSION_ID=h-owner retry "$@"; }
typed_err() { # typed_err <identity> <--words|--option LABEL>: a not_recorded error for a typed reply
    local q=$1
    shift
    jq -nc --arg q "$q" '{v: 1, error: {code: "not_recorded", recorded: false, owed: true, identity: $q,
        message: "the answer is not recorded", cause: {code: "koto_timeout", message: "koto did not answer in time"},
        retry: (["shirabe", "question", "answer", $q, "--in", "coordinate-x", "--typed"] + $ARGS.positional),
        retry_command: "shirabe question ...", retry_from: "harness_session", harness_session: "h-owner"}}' --args -- "$@" > "$T/err.json"
}
turn_is() { # turn_is <the session's message>: the person then typed something else
    mkdir -p "$D"
    jq -nc --arg a "$1" '{header: "#0123456789a", asked: $a, text: "run the linter too"}' > "$D/typed-turn.json"
}
typed_now() { "$SHIRABE_BIN" question answer "$QA" --in coordinate-x --typed --option Postgres; }
rows() { bash "$T/stored-set" --list | jq -c '[.work[] | select(.kind == "owed-answer") | {item, who}]'; }
next_of() { bash "$T/stored-set" --list | jq -r --arg i "$1" '[.work[] | select(.item == $i) | .next][0] // ""'; }
key() { koto context get "$SR" "coord/owed-answer/$1.json" 2>/dev/null; }
answers() { grep -c '^question \(answer\|settle\)' "$KOTO_STORE/shirabe-calls" 2>/dev/null || true; }
retry() { bash "$OA" --session "$SR" --retry --json "$@" 2> "$T/err"; }
fresh() { db_init; seed_session "$SR" "$(record_json roadmap plugin-system)"; rm -rf "$D" "$HOME/.cache" "$HOME/.local"; : > "$KOTO_STORE/shirabe-calls"; }
# What the answer command and the relay leave of a refused pick of QA on this
# machine and in koto (docs/guides/question-commands.md, --relayed).
kept_path() { printf '%s/shirabe/kept-answers/%s.json' "${XDG_STATE_HOME:-$HOME/.local/state}" "$(printf '%s' "$QA" | tr '/' '+')"; }
kept_here() { # kept_here <ask_again, JSON> [jq]: the pick's file, as shirabe writes it: private, in a private folder
    mkdir -p "$(dirname "$(kept_path)")" && chmod 700 "$(dirname "$(kept_path)")"
    : > "$(kept_path)" && chmod 600 "$(kept_path)"
    jq -nc --arg q "$QA" --argjson a "$1" '{v: 1, identity: $q, harness_session: "h-owner", call: "c1", position: 1, prompt: "h-owner/c1/1",
        reply: "yes", kept_at: "2026-09-20T10:00:05Z", check: "time", message: "koto refused it", ask_again: $a} | '"${2:-.}" > "$(kept_path)"
}
keep() { # keep: the pick of owe is refused and kept, and its row says so
    owe
    refusal kept '{kept: {reply: "yes"}, root: "coordinate-root", relay_command: ("shirabe question answer " + $q + " --relayed --in coordinate-root")}'
    kept_here null
    owner > /dev/null
}
uncounted() { # uncounted [jq]: koto holds a relay of QA it doesn't count, and the question is open
    jq -nc --arg q "$QA" '{identity: $q, status: "in-effect", open: true, answer: null, closed_by: null, entries: [
        {entry: "raise", session: "raiser-a", id: "000000000002"},
        {entry: "settled-on-intent", kind: "settled-on-intent", session: "coordinate-root", id: "000000000009", counted: false,
         anomaly: "writer_not_allowed", words: "yes (the owner\u0027s answer in the question prompt)", source_link: "prompt:h-owner/c1/1"}]} | '"${1:-.}" > "$(hist_file "$QA")"
}
KEPT_ROW="nothing to do: your answer (yes) is kept on this machine, and session coordinate-root closes the question with it: shirabe question answer $QA --relayed --in coordinate-root"
AGAIN_ROW="answer it again: your earlier choice (yes, 2026-09-20) could not be recorded: "
UNREAD_ROW="it is not known whether you have to answer again: your answer (yes) was kept on the machine you gave it on, and "
# says <name> <state> <the row's opening words> [words it holds]: the fact in
# $f and the row, which agree.
says() {
    local n
    n=$(next_of "$QA")
    eq "$1" "$2" "$(jq -r '.state // .status' <<< "$f")"
    case "$n" in "$3"*"${4:-}"*) ok "  ... its row saying so" ;; *) bad "  ... its row saying so" "$n" ;; esac
    eq "  ... and the report gets the same words" "$n" "$(jq -r '.next // ""' <<< "$f")"
}

echo "== --add =="
fresh
err_file "$QA" any
out=$(bash "$OA" --session "$SR" --add "$T/err.json" 2>&1); rc=$?
eq "a not_recorded settle is kept" 0 "$rc"
eq "  ... as an owed-answer Work row naming the question and its holder" "[{\"item\":\"$QA\",\"who\":\"$SR\"}]" "$(rows)"
eq "  ... with a Next line in the owner's words" "nothing to do: your answer (yes) is not recorded yet, and it is tried again" "$(next_of "$QA")"
eq "  ... and its retry stored on the session" "settle any 0" "$(key "$QA" | jq -r '"\(.owed.retry[2]) \(.owed.retry_from) \(.tries)"')"
printf '{"v":1,"error":{"code":"koto_timeout"}}\n' > "$T/other.json"
bash "$OA" --session "$SR" --add "$T/other.json" > /dev/null 2>&1
eq "an error that isn't not_recorded is refused" 1 $?
bash "$RS" --scope roadmap --name plugin-system --repo "$REPO" --skip-session-checks --work "$QB" --kind owed-answer --who "$SR" --next x > /dev/null 2>&1
eq "the record refuses an owed-answer row written by hand" 64 $?
bash "$RS" --scope roadmap --name plugin-system --repo "$REPO" --skip-session-checks --done "$QA" --kind owed-answer > /dev/null 2>&1
eq "  ... and one removed by hand" 65 $?
bash "$RS" --scope roadmap --name plugin-system --repo "$REPO" --skip-session-checks --done "$QA" > /dev/null 2>&1
eq "  ... and a bare --done leaves it" 1 "$(rows | jq length)"

echo "== a retry that keeps failing =="
hist "$QA" true
echo 10 > "$D/retry-exit"
f=$(retry)
eq "a retry koto still doesn't record stays owed" "ok owed 1 koto did not answer in time" "$(jq -r '"\(.status) \(.state) \(.tries) \(.cause)"' <<<"$f")"
f=$(retry)
eq "  ... and again, its tries counted" "owed 2" "$(jq -r '"\(.state) \(.tries)"' <<<"$f")"
eq "  ... its row still standing" 1 "$(rows | jq length)"
eq "  ... one write per attempt" 2 "$(answers)"

echo "== recorded by a later retry =="
rm -f "$D/retry-exit"
f=$(retry)
eq "a retry koto records ends it" "ok recorded 3" "$(jq -r '"\(.status) \(.state) \(.tries)"' <<<"$f")"
eq "  ... the row gone" 0 "$(rows | jq length)"
key "$QA" > /dev/null && bad "  ... and its stored retry" || ok "  ... and its stored retry"

echo "== already answered in koto =="
fresh
err_file "$QA" any
bash "$OA" --session "$SR" --add "$T/err.json" > /dev/null 2>&1
hist "$QA" false answered
f=$(retry)
eq "a question koto shows answered ends the row" "already_answered" "$(jq -r .state <<<"$f")"
eq "  ... with no write" 0 "$(answers)"
eq "  ... and no row" 0 "$(rows | jq length)"

echo "== two attempts close together =="
fresh
err_file "$QA" any
bash "$OA" --session "$SR" --add "$T/err.json" > /dev/null 2>&1
hist "$QA" true
echo 3 > "$D/retry-delay"
retry > "$T/first.json" &
p1=$!
retry --identity "$QA" > "$T/second.json" &
p2=$!
wait "$p1" "$p2"
rm -f "$D/retry-delay"
eq "two attempts at once make one write" 1 "$(answers)"
eq "  ... one recorded it" recorded "$(cat "$T/first.json" "$T/second.json" | jq -r .state | grep -x recorded)"
f=$(retry --identity "$QA")
eq "  ... and an attempt after it finds it answered, writing nothing" "already_answered 1" "$(jq -r .state <<<"$f") $(answers)"

echo "== a lock its taker left with no pid =="
fresh
err_file "$QA" any
bash "$OA" --session "$SR" --add "$T/err.json" > /dev/null 2>&1
hist "$QA" true
LK="$HOME/.cache/shirabe/owed-answer/$SR/$(printf '%s' "$QA" | tr '/' '_').lock"
mkdir -p "$LK"
f=$(retry)
eq "a lock being taken, with no pid yet, is held" "owed 0" "$(jq -r .state <<<"$f") $(answers)"
touch -t 202001010000 "$LK"
f=$(retry)
eq "  ... but one left with no pid for over a minute is taken over" "recorded 1" "$(jq -r .state <<<"$f") $(answers)"

echo "== an answer's retry and its harness session =="
fresh
err_file "$QA" harness_session h-owner
bash "$OA" --session "$SR" --add "$T/err.json" > /dev/null 2>&1
hist "$QA" true
f=$(CLAUDE_CODE_SESSION_ID=h-other retry)
eq "an answer's retry isn't run from another harness session" "waiting_session 0" "$(jq -r .state <<<"$f") $(answers)"
case "$(next_of "$QA")" in "nothing to do while the session you answered in is open"*) ok "  ... and its row says what it waits on" ;; *) bad "  ... and its row says what it waits on" "$(next_of "$QA")" ;; esac
f=$(CLAUDE_CODE_SESSION_ID=h-owner retry)
eq "  ... it runs from the one it belongs to" "recorded 1" "$(jq -r .state <<<"$f") $(answers)"

echo "== a pick the command refuses because something was typed since =="
fresh
err_file "$QA" harness_session h-owner
bash "$OA" --session "$SR" --add "$T/err.json" > /dev/null 2>&1
hist "$QA" true
refusal turn '{typed_since: [{id: "m1", time: "2026-12-25T10:00:00Z", text: "run the linter too"}], retry: ["shirabe", "question", "answer", $q, "--in", "coordinate-x", "--call", "c1", "--position", "1", "--unrelated-through", "m1", "--call-timeout", "15"]}'
for _ in 1 2 3; do f=$(CLAUDE_CODE_SESSION_ID=h-owner retry); done
eq "the pass stops retrying a pick refused for what was typed since" "needs_reading 1" "$(jq -r .state <<<"$f") $(answers)"

eq "  ... its Next line saying the coordinator reads first" "nothing to do yet" "$(next_of "$QA" | cut -c1-17)"
eq "  ... and nothing that was typed is stored" "" "$({ key "$QA"; bash "$T/stored-set" --list; } | grep -o 'run the linter too')"
bash "$OA" --session "$SR" --retry --identity "$QA" --json --unrelated-through m1 > /dev/null 2>&1
eq "the unattended form can't say the messages were read" "64 1" "$? $(answers)"
out=$(CLAUDE_CODE_SESSION_ID=h-owner bash "$OA" --session "$SR" --retry 2>&1)
eq "an agent's own turn prints what was typed" "1 1" "$(grep -c 'run the linter too' <<<"$out") $(grep -c -- '--unrelated-through m1' <<<"$out")"
rm -f "$D/retry-exit" "$D/retry-out"
out=$(CLAUDE_CODE_SESSION_ID=h-owner bash "$OA" --session "$SR" --retry --identity "$QA" --unrelated-through m1 2>&1)
eq "  ... and records the pick once the messages were read as unrelated" "$QA: recorded" "$(head -1 <<<"$out" | cut -d' ' -f1,2)"
eq "  ... passing the id it was given" 1 "$(grep -c -- '--unrelated-through m1$' "$KOTO_STORE/shirabe-calls")"

echo "== the agent asks again =="
owe
CLAUDE_CODE_SESSION_ID=h-owner bash "$OA" --session "$SR" --retry --identity "$QA" --unrelated-through m1 > /dev/null 2>&1
eq "--unrelated-through runs nothing for an answer nobody had to read first" 0 "$(answers)"
bash "$OA" --session "$SR" --ask-again "$QA" > /dev/null 2>&1
eq "--ask-again stops the retries" "0 ask_again 0" "$? $(CLAUDE_CODE_SESSION_ID=h-owner retry | jq -r .state) $(answers)"
eq "  ... and the row names the option chosen before and when" "answer it again: your earlier choice (yes, 2026-09-20) could not be recorded: koto did not answer in time" "$(next_of "$QA")"
prefix=$(sed -n 's/.*startswith("\(answer it again[^"]*\)").*/\1/p' "$HERE/reconcile-report.sh")
case "$(next_of "$QA")" in "${prefix:-none}"*) ok "  ... in the words the reconcile report finds such a row by" ;; *) bad "  ... in the words the reconcile report finds such a row by" "$prefix" ;; esac
hist "$QA" false withdrawn
eq "  ... and still asked again once the old question is withdrawn" "ask_again 1" "$(retry | jq -r .state) $(rows | jq length)"
hist "$QA" false answered
eq "  ... and leaves once koto shows the question answered" "already_answered 0" "$(retry | jq -r .state) $(rows | jq length)"

echo "== a refusal is taken by its cause =="
for c in turn records reply key session:9; do
    for k in refused:ask_again:1 unread:owed:2 unclear:owed:2 none:owed:2; do
        IFS=: read -r kind state runs <<<"$k"
        # The four share one path, so one field shows all of the causes.
        case "$c:$kind" in records:* | *:refused | *:unread) ;; *) continue ;; esac
        owe
        refusal "${c%%:*}" "{entries: [], cause_kind: \"$kind\", code: \"refused\"}"
        [ "$kind" != none ] || { jq -c 'del(.error.cause_kind)' "$D/retry-out" > "$T/ro" && mv "$T/ro" "$D/retry-out"; }
        [ "$c" = "${c%%:*}" ] || echo "${c##*:}" > "$D/retry-exit"
        for _ in 1 2; do f=$(owner); done
        eq "a refusal over ${c%%:*}, its cause $kind, is $state" "$state $runs" "$(jq -r .state <<<"$f") $(answers)"
        want="the refusal for ${c%%:*}"
        case "$kind" in unclear | none) want="it can't be told whether a later try can record it: $want" ;; esac
        eq "  ... with the command's message" "$want" "$(jq -r .cause <<<"$f")"
    done
done
for c in call-position-reused:ask_again:1 record:owed:2; do
    fresh
    err_file "$QA" harness_session h-owner
    bash "$OA" --session "$SR" --add "$T/err.json" > /dev/null 2>&1
    hist "$QA" true
    refusal prompt "{exit: 4, code: \"prompt_unverified\", check: \"${c%%:*}\"}"
    echo 4 > "$D/retry-exit"
    for _ in 1 2; do f=$(CLAUDE_CODE_SESSION_ID=h-owner retry); done
    eq "a pick koto can't verify (${c%%:*}) goes to $(cut -d: -f2 <<<"$c")" "$(cut -d: -f2,3 <<<"$c" | tr : ' ')" "$(jq -r .state <<<"$f") $(answers)"
done
# A refusal no list names goes by its cause too, and says so when it has none.
for c in in:1 identity:1 usage:2 check:4 koto:3 entry:5; do
    owe
    refusal "${c%%:*}"  '{check: "record"}'
    echo "${c##*:}" > "$D/retry-exit"
    for _ in 1 2; do f=$(owner); done
    eq "a refusal over ${c%%:*} (exit ${c##*:}) with no cause stays owed, and says it can't be told" \
        "owed 2 it can't be told whether a later try can record it: the refusal for ${c%%:*}" "$(jq -r .state <<<"$f") $(answers) $(jq -r .cause <<<"$f")"
done
owe
refusal in '{cause_kind: "refused"}'
for _ in 1 2; do f=$(owner); done
eq "  ... and one whose cause is a refusal is asked again" "ask_again 1 the refusal for in" "$(jq -r .state <<<"$f") $(answers) $(jq -r .cause <<<"$f")"
owe
refusal answered '{cause_kind: "refused"}'
for _ in 1 2; do f=$(owner); done
eq "a refusal over answered follows the answer command's rules for a closed question" "closed 1 1 the refusal for answered" \
    "$(jq -r .state <<<"$f") $(answers) $(rows | jq length) $(jq -r .cause <<<"$f")"
hist "$QA" false answered no
f=$(owner)
eq "  ... and the next pass reads the answer koto holds" "closed 1 the question closed with another answer (no)" "$(jq -r .state <<<"$f") $(answers) $(jq -r .cause <<<"$f")"
hist "$QA" false answered yes
f=$(owner)
eq "  ... and the row leaves when it is the same" "already_answered 1 0" "$(jq -r .state <<<"$f") $(answers) $(rows | jq length)"

echo "== no retry is stored any more, and the question is open =="
gone() { koto context remove "$SR" "coord/owed-answer/$QA.json" > /dev/null 2>&1; }
owe
gone
f=$(owner)
n="nothing is being retried: your answer (yes) is not recorded, and no command that records it is stored here; the coordinator puts the question to you again"
eq "the row says that nothing is being retried" "no_retry 0 $n" "$(jq -r .state <<<"$f") $(answers) $(next_of "$QA")"
eq "  ... and the fact carries that line" "$n" "$(jq -r .next <<<"$f")"
f=$(owner)
eq "  ... and the next pass leaves it so" "no_retry 0 $n" "$(jq -r .state <<<"$f") $(answers) $(next_of "$QA")"
eq "  ... and an agent's turn is told to ask again" 1 "$(CLAUDE_CODE_SESSION_ID=h-owner bash "$OA" --session "$SR" --retry --identity "$QA" 2>&1 | grep -c -- "--ask-again $QA")"
out=$(bash "$OA" --session "$SR" --ask-again "$QA" 2>&1)
eq "  ... which works" "0 answer it again: your earlier choice (yes) could not be recorded" "$? $(next_of "$QA")"
eq "  ... and names the option to offer first" 1 "$(grep -cF 'says: "You chose yes before, and that could not be recorded." Offer yes first,' <<<"$out")"
f=$(owner)
eq "  ... and it stays to be asked again" "ask_again 0" "$(jq -r .state <<<"$f") $(answers)"
owe
gone
out=$(KOTO_FAIL_ADD="coord/owed-answer/$QA.json" bash "$OA" --session "$SR" --ask-again "$QA" 2>&1)
eq "--ask-again works before a pass has read it, and with no session left to store on" \
    "0 answer it again: your earlier choice (yes) could not be recorded" "$? $(next_of "$QA")"
eq "  ... and still names the option to offer first" 1 "$(grep -cF 'Offer yes first,' <<<"$out")"
eq "  ... with no count of tries, which nothing holds" null "$(owner | jq -c .tries)"
owe
bash "$OA" --session "$SR" --ask-again "$QA" > /dev/null 2>&1
n=$(next_of "$QA")
gone
f=$(owner)
eq "a row to be asked again keeps its words" "ask_again $n" "$(jq -r .state <<<"$f") $(next_of "$QA")"
bash "$OA" --session "$SR" --ask-again "$QA" > /dev/null 2>&1
eq "  ... also when it is asked again once more" "0 $n" "$? $(next_of "$QA")"
owe
refusal prompt '{kept: true, root: "coordinate-x", relay_command: "shirabe question relay q"}'
jq -c '.error.kept = {}' "$D/retry-out" > "$T/ro" && mv "$T/ro" "$D/retry-out"
kept_here null
owner > /dev/null
n=$(next_of "$QA")
gone
f=$(owner)
eq "  ... and one kept on this machine keeps its relay command" "kept $n" "$(jq -r .state <<<"$f") $(next_of "$QA")"
bash "$OA" --session "$SR" --ask-again "$QA" > /dev/null 2>&1
eq "  ... and isn't asked again from here" 1 $?
owe
gone
CLAUDE_CODE_SESSION_ID=h-owner bash "$OA" --session "$SR" --retry --identity "$QA" --holder other-session > /dev/null 2>&1
eq "a read of another session's store changes no row" "nothing to do: your answer (yes) is not recorded yet, and it is tried again" "$(next_of "$QA")"

echo "== an answer that stays owed =="
owe
refusal records '{cause_kind: "unread"}'
f=$(owner); f=$(owner)
eq "the first tries leave the owner nothing to do" "nothing to do: your answer (yes) is not recorded yet, and it is tried again" "$(next_of "$QA")"
f=$(owner)
want="your answer (yes) is still not recorded after several tries: the refusal for records; it is tried again, and you can ask the coordinator to put the question to you again instead"
eq "after three the row says the answer isn't recorded, and why" "owed 3 $want" "$(jq -r '"\(.state) \(.tries)"' <<<"$f") $(next_of "$QA")"
f=$(owner)
eq "  ... and it is still tried" "owed 4 $want" "$(jq -r '"\(.state) \(.tries)"' <<<"$f") $(next_of "$QA")"
eq "no Next line of an answer that isn't recorded says it is kept" 0 "$(sed -n '/^next_line()/,/^}/p' "$OA" | grep -v 'on this machine' | grep -c 'is kept')"

echo "== the question asked again names the option and when it was chosen =="
owe
refusal records '{cause_kind: "refused", message: "A new prompt changes nothing. Tell the person running this session"}'
f=$(owner)
eq "the row has the owner's day, the option and the command's own message" \
    "answer it again: your earlier choice (yes, 2026-09-20) could not be recorded: A new prompt changes nothing. Tell the person running this session" "$(next_of "$QA")"
out=$(CLAUDE_CODE_SESSION_ID=h-owner bash "$OA" --session "$SR" --retry 2>&1)
eq "the agent is told to say it wasn't recorded, and to offer that option first" 1 \
    "$(grep -cF "The new question names $QA and says: \"You chose yes on 2026-09-20 before, and that could not be recorded.\" Offer yes first, and never say or suggest that the first choice counts already." <<<"$out")"
eq "  ... and nothing it prints says that the choice counts" 0 "$(grep -v 'never say or suggest' <<<"$out" | grep -ciE 'counts|stands|is recorded|already')"
owe 'del(.picked_at)'
bash "$OA" --session "$SR" --ask-again "$QA" > /dev/null 2>&1
eq "a day the error doesn't give is left out, never the row's own" "answer it again: your earlier choice (yes) could not be recorded: koto did not answer in time" "$(next_of "$QA")"
fresh
err_file "$QA" harness_session h-owner
jq -c 'del(.error.chosen)' "$T/err.json" > "$T/unnamed.json"
bash "$OA" --session "$SR" --add "$T/unnamed.json" > /dev/null 2>&1
eq "an error that names no option is refused without --label" "1 0" "$? $(rows | jq length)"
bash "$OA" --session "$SR" --add "$T/unnamed.json" --label "Keep it" > /dev/null 2>&1
bash "$OA" --session "$SR" --ask-again "$QA" > /dev/null 2>&1
eq "  ... and with it the row names that option" "answer it again: your earlier choice (Keep it) could not be recorded: koto did not answer in time" "$(next_of "$QA")"
owe
refusal records "{cause_kind: \"refused\", message: \"no file $HOMEISH\"}"
f=$(owner)
eq "a message the record can't hold still stops the retries, and is in the stored retry" "ask_again no file $HOMEISH" "$(jq -r .state <<<"$f") $(key "$QA" | jq -r .cause)"
case "$(next_of "$QA")" in "answer it again: your earlier choice (yes, 2026-09-20)"*"--list"*) ok "  ... which the row points at" ;; *) bad "  ... which the row points at" "$(next_of "$QA")" ;; esac

echo "== a question raised on another machine =="
fresh
err_file "$QA" harness_session h-owner
bash "$OA" --session "$SR" --add "$T/err.json" > /dev/null 2>&1
hist "$QA" true
refusal key '{raised_on: "there", cause_kind: "refused"}'
for _ in 1 2; do f=$(CLAUDE_CODE_SESSION_ID=h-owner retry); done
eq "a key refusal naming the other machine is asked again, run once" "ask_again 1" "$(jq -r .state <<<"$f") $(answers)"
case "$(next_of "$QA")" in "answer it again: "*"answer it there, or enroll an owner key"*) ok "  ... its row saying what the owner can do" ;; *) bad "  ... its row saying what the owner can do" "$(next_of "$QA")" ;; esac

echo "== an answer kept on this machine =="
fresh
err_file "$QA" harness_session h-owner
bash "$OA" --session "$SR" --add "$T/err.json" > /dev/null 2>&1
hist "$QA" true
refusal kept '{kept: {reply: "yes"}, root: "coordinate-root", relay_command: ("shirabe question answer " + $q + " --relayed --in coordinate-root")}'
kept_here null
for _ in 1 2; do f=$(CLAUDE_CODE_SESSION_ID=h-owner retry); done
eq "a refusal carrying the kept answer stops the retries" "kept 1" "$(jq -r .state <<<"$f") $(answers)"
case "$(next_of "$QA")" in *"session coordinate-root closes"*"shirabe question answer $QA --relayed --in coordinate-root") ok "  ... its row naming the root and the relay command" ;; *) bad "  ... its row naming the root and the relay command" "$(next_of "$QA")" ;; esac

echo "== what became of a kept answer's relay =="
# The question is open all along, and nothing here runs a command.
keep
f=$(retry)
says "a relay that hasn't run yet leaves the answer kept" kept "$KEPT_ROW"
uncounted '.entries[1].source_link = "https://example.com/thread"'
f=$(retry)
says "  ... and so does another close koto doesn't count" kept "$KEPT_ROW"

uncounted
kept_here '"not_counted"'
f=$(retry)
says "a relay koto didn't count asks for the answer again" ask_again "$AGAIN_ROW" "koto did not count"
f=$(retry)
says "  ... and the next attempt too" ask_again "$AGAIN_ROW" "koto did not count"
eq "  ... no attempt running anything after the pick was kept" 1 "$(answers)"
out=$(bash "$OA" --session "$SR" --retry 2>&1)
case "$out" in *'You chose yes on 2026-09-20 before, and that could not be recorded.'*) ok "  ... and the agent is told how to ask" ;; *) bad "  ... and the agent is told how to ask" "$out" ;; esac

keep
uncounted
f=$(retry)
says "  ... also when the kept answer doesn't say so" ask_again "$AGAIN_ROW" "koto did not count"
keep
uncounted
rm -f "$(kept_path)"
f=$(retry)
says "  ... or is gone" ask_again "$AGAIN_ROW" "koto did not count"

for c in "same_text|same wording" "other_question|another question" "other_wording|with another text or other options" "unsure_reply|can't be told whether" "something_new|something_new"; do
    keep
    kept_here "\"${c%%|*}\""
    f=$(retry)
    says "a relay refused as ${c%%|*} asks for the answer again" ask_again "$AGAIN_ROW" "${c#*|}"
done
keep
kept_here null '.reply = null'
f=$(retry)
says "a kept entry that holds no reply asks for the answer again" ask_again "$AGAIN_ROW" "holds no reply"
keep
kept_here null '.reply = 5'
f=$(retry)
says "  ... and so does one whose reply isn't text, as shirabe reads it" ask_again "$AGAIN_ROW" "holds no reply"
keep
kept_here 5
f=$(retry)
says "  ... while an ask_again that isn't text says nothing" kept "$KEPT_ROW"

# Given again in a new prompt, and kept again: that one's relay is due.
keep
uncounted
kept_here '"not_counted"'
f=$(retry)
kept_here null '.call = "c2" | .prompt = "h-owner/c2/1" | .reply = "no"'
f=$(retry)
says "an answer given again and kept again waits on its relay" kept "nothing to do: your answer (the one you gave later) is kept on this machine, and session coordinate-root closes the question with it"
uncounted '.entries[1].source_link = "prompt:h-owner/c2/1"'
f=$(retry)
says "  ... and is asked for again when koto doesn't count that one" ask_again "$AGAIN_ROW" "the one you gave later is not recorded either, since koto did not count"

# A row asked again for another reason: the later answer is kept all the same.
owe
refusal records '{cause_kind: "refused"}'
owner > /dev/null
f=$(retry)
says "an answer koto refused for good is asked for again" ask_again "$AGAIN_ROW" "the refusal for records"
kept_here null '.call = "c2" | .reply = "no"'
f=$(retry)
says "  ... until a later one is kept" kept "nothing to do: your answer (the one you gave later) is kept on this machine"
kept_here '"not_counted"' '.call = "c2" | .reply = "no"'
f=$(retry)
says "  ... and again when koto doesn't count that one" ask_again "$AGAIN_ROW" "the one you gave later is not recorded either"

# An older answer given back before says nothing about why this one can't be recorded.
owe
kept_here '"not_counted"' '.call = "c0"'
refusal records '{cause_kind: "refused"}'
owner > /dev/null
for _ in 1 2; do f=$(retry); done
says "an older answer given back leaves the row its own cause" ask_again "$AGAIN_ROW" "the refusal for records"

# The later answer is kept on the machine it was given on; the record is read
# on another one too, which finds the first answer's relay alone.
elsewhere() { XDG_STATE_HOME="$T/another-machine" retry; }
keep
uncounted
kept_here '"not_counted"'
f=$(retry)
kept_here null '.call = "c2" | .reply = "no"'
f=$(retry)
LATER_UNREAD="it is not known whether you have to answer again: your answer (the one you gave later) was kept on the machine you gave it on, and "
for _ in 1 2; do f=$(elsewhere); done
says "a later answer kept on another machine leaves it unknown there" kept_unread "$LATER_UNREAD" "is not among the answers kept on this machine"
f=$(retry)
says "  ... and it waits on its relay where it is kept" kept "nothing to do: your answer (the one you gave later) is kept on this machine"
uncounted '.entries[1].source_link = "prompt:h-owner/c2/1"'
f=$(elsewhere)
says "  ... and its own uncounted relay is seen from there" ask_again "$AGAIN_ROW" "the one you gave later is not recorded either"
# From the second later answer on, the prompt last seen is the one that counts.
kept_here null '.call = "c3" | .reply = "no"'
f=$(retry)
f=$(elsewhere)
says "  ... and a third answer is told from the second" kept_unread "$LATER_UNREAD" "is not among the answers kept on this machine"

echo "== a kept answer's relay that can't be read =="
keep
rm -f "$(kept_path)"
f=$(retry)
says "a kept answer that isn't on this machine leaves it unknown" kept_unread "$UNREAD_ROW" "is not among the answers kept on this machine"
bash "$OA" --session "$SR" --ask-again "$QA" > /dev/null 2>&1
eq "  ... and isn't asked again from here" "1 kept_unread" "$? $(key "$QA" | jq -r .state)"
kept_here null
f=$(retry)
says "  ... until it can be read" kept "$KEPT_ROW"
# Every reason shirabe has for passing over a file (kept.rs, read_private and
# from_json): it then offers the question to the owner again.
for c in '.v = 2' '.v = "1"' 'del(.v)' '.identity = "raiser-a/000000000007"' 'del(.identity)' 'del(.harness_session)' \
    'del(.call)' '.call = 1' 'del(.position)' '.position = -1' '.position = 1.5' '.position = "1"' 'del(.kept_at)'; do
    keep
    kept_here null "$c"
    f=$(retry)
    says "a kept answer with $c, which shirabe passes over, leaves it unknown" kept_unread "$UNREAD_ROW" "can't be read"
done
passed_over() { # passed_over <name>: the kept file isn't one shirabe takes, and is again once it's put right
    f=$(retry)
    says "$1 leaves it unknown" kept_unread "$UNREAD_ROW" "shirabe passes over"
}
for m in 640 604; do
    keep
    chmod "$m" "$(kept_path)"
    passed_over "a kept file with mode $m"
done
for m in 750 701; do
    keep
    chmod "$m" "$(dirname "$(kept_path)")"
    passed_over "a kept file in a folder with mode $m"
done
chmod 700 "$(dirname "$(kept_path)")"
f=$(retry)
says "  ... until both are private again" kept "$KEPT_ROW"
chmod 3700 "$(dirname "$(kept_path)")"
f=$(retry)
says "  ... and bits that give nobody a right change nothing" kept "$KEPT_ROW"
chmod 0700 "$(dirname "$(kept_path)")"
keep
mv "$(dirname "$(kept_path)")" "$T/kept-elsewhere" && ln -s "$T/kept-elsewhere" "$(dirname "$(kept_path)")"
passed_over "a link in place of its folder"
keep
mkdir -p "$T/other-user"
printf '#!/bin/sh\necho 4242\n' > "$T/other-user/id" && chmod +x "$T/other-user/id"
f=$(PATH="$T/other-user:$PATH" retry)
says "a kept file of another user's leaves it unknown" kept_unread "$UNREAD_ROW" "shirabe passes over"
keep
rm -f "$(kept_path)" && mkdir "$(kept_path)"
f=$(retry)
says "a folder in place of the kept file leaves it unknown" kept_unread "$UNREAD_ROW" "can't be read"
for c in 'not json' '{"v":2,"ask_again":null}' '{"v":1,"identity":"raiser-a/000000000007","reply":"yes","ask_again":null}'; do
    keep
    printf '%s\n' "$c" > "$(kept_path)"
    f=$(retry)
    says "a kept answer that reads as $c leaves it unknown" kept_unread "$UNREAD_ROW" "can't be read"
done
keep
mv "$(kept_path)" "$T/elsewhere.json" && ln -s "$T/elsewhere.json" "$(kept_path)"
f=$(retry)
says "  ... and so does a link in its place" kept_unread "$UNREAD_ROW" "can't be read"
keep
uncounted '.entries[1] = {entry: "unreadable", session: "coordinate-root", id: "000000000009", counted: false, reason: "unreadable"}'
f=$(retry)
says "an entry koto can't read leaves it unknown" kept_unread "$UNREAD_ROW" "can't read all of the question's history"

keep
rm -f "$(hist_file "$QA")"
f=$(retry)
says "a history that can't be read is said in the row" not_verified "$UNREAD_ROW" "koto could not read the question"
hist "$QA" true
f=$(retry)
says "  ... until it can be read" kept "$KEPT_ROW"
kept_here '"same_text"'
f=$(retry)
rm -f "$(hist_file "$QA")"
f=$(retry)
case "$(next_of "$QA")" in "$AGAIN_ROW"*) ok "  ... and leaves a question to be answered again as it is" ;; *) bad "  ... and leaves a question to be answered again as it is" "$(next_of "$QA")" ;; esac

export XDG_STATE_HOME="$T/state"
keep
f=$(retry)
says "the kept answers are read where XDG_STATE_HOME puts them" kept "$KEPT_ROW"
unset XDG_STATE_HOME

echo "== a kept answer with no retry stored any more =="
keep
koto context remove "$SR" "coord/owed-answer/$QA.json" > /dev/null 2>&1
f=$(retry)
says "its relay not run: kept" kept "$KEPT_ROW"
rm -f "$(kept_path)"
f=$(retry)
says "its relay unknown: the row says so" kept_unread "$UNREAD_ROW" "is not among the answers kept on this machine"
kept_here null
f=$(retry)
says "  ... until it can be read" kept "nothing to do: your answer (yes) is kept on this machine, and the root of the question tree closes the question with it"
rm -f "$(hist_file "$QA")"
f=$(retry)
says "  ... and when the history can't be read" not_verified "$UNREAD_ROW" "koto could not read the question"
uncounted
f=$(retry)
AGAIN_ALONE="answer it again: your earlier choice (yes) could not be recorded: "
says "its relay not counted: asked for again" ask_again "$AGAIN_ALONE" "koto did not count"
rm -f "$(kept_path)"
f=$(retry)
says "  ... and still, with nothing kept" ask_again "$AGAIN_ALONE" "koto did not count"
kept_here '"unsure_reply"' '.call = "c2"'
f=$(retry)
says "  ... and with another answer given back already" ask_again "$AGAIN_ALONE" "koto did not count"
kept_here null '.call = "c2" | .reply = "no"'
chmod 640 "$(kept_path)"
f=$(retry)
says "  ... and with one shirabe passes over" ask_again "$AGAIN_ALONE" "koto did not count"
chmod 600 "$(kept_path)"
f=$(retry)
LATER_ROW="nothing to do: your answer (the one you gave later) is kept on this machine, and the root of the question tree closes the question with it"
says "given again and kept again: waits on that one's relay" kept "$LATER_ROW"
f=$(retry)
says "  ... and the next attempt too" kept "$LATER_ROW"
f=$(elsewhere)
says "  ... and it isn't known on another machine" kept_unread "$LATER_UNREAD" "is not among the answers kept on this machine"
f=$(retry)
says "  ... and is again where it is kept" kept "$LATER_ROW"
uncounted '.entries[1].source_link = "prompt:h-owner/c2/1"'
f=$(retry)
says "  ... and is asked for again when koto doesn't count that one" ask_again "answer it again: " "koto did not count"

# Both happened before the row was read once: the second answer took the
# first one's place, and its relay closed nothing either.
alone() { # alone: the kept pick of keep, its stored retry gone
    keep
    koto context remove "$SR" "coord/owed-answer/$QA.json" > /dev/null 2>&1
}
alone
kept_here null '.call = "c2" | .reply = "no"'
uncounted '.entries[1].source_link = "prompt:h-owner/c2/1"'
f=$(retry)
says "a second answer koto doesn't count either, read at once" ask_again "$AGAIN_ALONE" "koto did not count"
alone
kept_here '"not_counted"' '.call = "c2" | .reply = "no"'
f=$(retry)
says "  ... or given back in its file" ask_again "$AGAIN_ALONE" "koto did not count"
alone
uncounted
rm -f "$(kept_path)"
f=$(retry)
says "an uncounted relay is read with the kept file gone" ask_again "$AGAIN_ALONE" "koto did not count"

echo "== a key refusal that carries the retry =="
fresh
err_file "$QA" harness_session h-owner
jq -c '.error |= (.code = "refused" | .field = "key" | .exit = 1 | .message = "which machine raised it can'"'"'t be told" | del(.cause, .recorded))' "$T/err.json" > "$T/key-err.json"
bash "$OA" --session "$SR" --add "$T/key-err.json" > /dev/null 2>&1
eq "a key refusal that carries the retry is kept" "0 1" "$? $(rows | jq length)"
jq -c 'del(.error.retry)' "$T/key-err.json" > "$T/other.json"
bash "$OA" --session "$SR" --add "$T/other.json" > /dev/null 2>&1
eq "  ... and one with no retry is refused" 1 $?

echo "== the default limit of a retry in the agent's turn =="
eq "the default limit covers the longest retry the answer command prints" 600 "$(sed -n 's/^READ_SECS=[0-9]* RETRY_SECS=\([0-9]*\)$/\1/p' "$OA")"

echo "== a typed reply kept from an earlier turn =="
# A typed reply is recorded only in the turn it is given in, so the pass asks
# for it again. The stand-in applies koto's checks on a typed reply too.
fresh
typed_err "$QA" --option Postgres
bash "$OA" --session "$SR" --add "$T/err.json" > /dev/null 2>&1
hist "$QA" true
turn_is "Carrying on with the release."
typed_now > "$T/checked"
eq "koto refuses a typed reply to a message that doesn't name the question" "4 named" "$? $(jq -r .error.check "$T/checked")"
turn_is "Still owed: question #0123456789a."
typed_now > "$T/checked"
eq "  ... and one to a message that doesn't name the option" "4 offered" "$? $(jq -r .error.check "$T/checked")"
turn_is "Still owed: your answer Postgres to question #0123456789a."
: > "$KOTO_STORE/shirabe-calls"
f=$(CLAUDE_CODE_SESSION_ID=h-owner retry)
eq "a typed reply is not rerun from the store" "ask_again 0 open=true" \
    "$(jq -r .state <<<"$f") $(answers) open=$(jq -r .open "$(hist_file "$QA")")"

echo "== withdrawn while owed =="
fresh
err_file "$QA" any
bash "$OA" --session "$SR" --add "$T/err.json" > /dev/null 2>&1
hist "$QA" false withdrawn
f=$(retry)
eq "a question withdrawn while owed keeps its row, marked withdrawn" "withdrawn 0 1" "$(jq -r .state <<<"$f") $(answers) $(rows | jq length)"
case "$(next_of "$QA")" in "koto shows this question withdrawn"*) ok "  ... its Next line saying so" ;; *) bad "  ... its Next line saying so" "$(next_of "$QA")" ;; esac

# The first error can come before the prompt is found; a later one names it.
owe 'del(.picked_at)'
echo 1 > "$D/retry-exit"
echo '{"v":1,"error":{"code":"refused","field":"records","cause_kind":"refused","message":"m","chosen":"yes","picked_at":"2026-09-20T10:00:00.123Z"}}' > "$D/retry-out"
owner > /dev/null
eq "a later refusal names the option's day when the first error didn't" "answer it again: your earlier choice (yes, 2026-09-20) could not be recorded: m" "$(next_of "$QA")"
owe '.picked_at = "2026-09-21T02:00:00Z"'
eq "the day is the owner's, not UTC's" "answer it again: your earlier choice (yes, 2026-09-20) could not be recorded: koto did not answer in time" \
    "$(TZ=America/New_York bash "$OA" --session "$SR" --ask-again "$QA" > /dev/null 2>&1; next_of "$QA")"
owe
echo 1 > "$D/retry-exit"
echo '{"v":1,"error":{"code":"refused","field":"key","owed":true,"raised_on":"other","message":"m"}}' > "$D/retry-out"
eq "a question raised elsewhere is asked again without a cause_kind too" ask_again "$(owner | jq -r .state)"
fresh
typed_err "$QA" --words
bash "$OA" --session "$SR" --add "$T/err.json" > /dev/null 2>&1
hist "$QA" true
out=$(CLAUDE_CODE_SESSION_ID=h-owner bash "$OA" --session "$SR" --retry --identity "$QA" 2>&1)
eq "a reply in the owner's own words is asked for again, not offered as an option" "yes no" \
    "$(grep -q 'You typed a reply before' <<<"$out" && echo yes || echo no) $(grep -q 'Offer ' <<<"$out" && echo yes || echo no)"

echo "== a closed question follows the answer command's rules =="
# Each reading of a closed question, in the three places the script takes one:
# before a retry, after one, and with the stored retry gone.
MOOT='{closed_by: {kind: "moot", session: "s", id: "000000000009", reason: "no longer needed"}}'
OTHER='{answer: {session: "s", id: "000000000009", outcome: "answered", text: "no"}}'
GONE='{status: "reversed", answer: {session: "s", id: "000000000009", outcome: "answered", text: "yes"}}'
SAME='{answer: {session: "s", id: "000000000009", outcome: "answered", text: "yes"}}'
SETTLED='{answer: {session: "s", id: "000000000009", outcome: "settled", text: "why", option: "yes"}}'
for c in "MOOT|closed|the question closed without it (moot: no longer needed)" \
    "OTHER|closed|the question closed with another answer (no)" \
    "GONE|closed|the question no longer stands in koto (reversed)" \
    "SAME|done|" "SETTLED|done|"; do
    IFS='|' read -r v want how <<<"$c"
    owe
    closed_as "$QA" "${!v}"
    f=$(owner)
    if [ "$want" = done ]; then
        eq "before a retry ($v) the row is done" "already_answered 0 0" "$(jq -r .state <<<"$f") $(answers) $(rows | jq length)"
    else
        f=$(owner)
        eq "before a retry ($v) the row stays and nothing runs" "closed 0 1 $how" "$(jq -r .state <<<"$f") $(answers) $(rows | jq length) $(jq -r .cause <<<"$f")"
        eq "  ... saying how the question closed, and the owner's choice" \
            "nothing to do yet: your answer (yes) is not shown to be recorded: $how; it is not tried again, and a session reads this and ends the row with a reason" "$(next_of "$QA")"
        eq "  ... the stored retry with it" yes "$(key "$QA" | jq -r .label)"
    fi
    owe
    closed_as "$QA" "${!v}"
    mv "$(hist_file "$QA")" "$T/after.json"
    hist "$QA" true
    cat > "$T/closes" <<EOS
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$KOTO_STORE/shirabe-calls"
cp "$T/after.json" "$(hist_file "$QA")"
echo '{"v":1,"session":"stand-in","id":"000000000001"}'
EOS
    chmod +x "$T/closes"
    f=$(SHIRABE_BIN="$T/closes" owner)
    if [ "$want" = done ]; then
        eq "after a retry ($v) the row is done" "recorded 1 0" "$(jq -r .state <<<"$f") $(answers) $(rows | jq length)"
    else
        f=$(SHIRABE_BIN="$T/closes" owner)
        eq "after a retry ($v) the row stays, and it isn't run again" "closed 1 1 $how" "$(jq -r .state <<<"$f") $(answers) $(rows | jq length) $(jq -r .cause <<<"$f")"
    fi
    [ "$v" != SETTLED ] || continue
    owe
    koto context remove "$SR" "coord/owed-answer/$QA.json" > /dev/null 2>&1
    closed_as "$QA" "${!v}"
    f=$(owner)
    eq "with the stored retry gone ($v) the row stays for a session to read" "closed 0 1" "$(jq -r .state <<<"$f") $(answers) $(rows | jq length)"
    n=$(next_of "$QA")
    eq "  ... saying how the question closed, and the owner's choice" yes \
        "$([[ $n == "nothing to do yet: your answer (yes) is not shown to be recorded: the question "* && $n == *"it is not tried again"* ]] && [ "$n" = "$(jq -r .next <<<"$f")" ] && echo yes || echo "$n")"
    owner > /dev/null
    eq "  ... and the next pass leaves it so" "$n" "$(next_of "$QA")"
done
# With no retry stored: words the record refuses, and a withdrawn question.
owe
koto context remove "$SR" "coord/owed-answer/$QA.json" > /dev/null 2>&1
closed_as "$QA" '{answer: {session: "s", id: "000000000009", outcome: "answered", text: "see '"$HOMEISH"'"}}'
f=$(owner)
eq "a row whose question closed in words the record can't hold points at its history" "closed yes" \
    "$(jq -r .state <<<"$f") $([[ $(next_of "$QA") == *"your answer (yes) is not shown to be recorded: how the question closed is in its history"* ]] && echo yes || next_of "$QA")"
owe
koto context remove "$SR" "coord/owed-answer/$QA.json" > /dev/null 2>&1
hist "$QA" false withdrawn
f=$(owner)
eq "a withdrawn question's row says so with no retry stored too" "withdrawn yes" \
    "$(jq -r .state <<<"$f") $([[ $(next_of "$QA") == "koto shows this question withdrawn while your answer (yes) was owed"* ]] && echo yes || next_of "$QA")"
owe
bash "$OA" --session "$SR" --ask-again "$QA" > /dev/null 2>&1
n=$(next_of "$QA")
koto context remove "$SR" "coord/owed-answer/$QA.json" > /dev/null 2>&1
hist "$QA" false withdrawn
f=$(owner)
eq "  ... and one to be asked again stays so" "ask_again same" "$(jq -r .state <<<"$f") $([ "$n" = "$(next_of "$QA")" ] && echo same || next_of "$QA")"
out=$(bash "$OA" --session "$SR" --retry --identity "$QA" 2>&1)
eq "  ... an agent's turn still told the option to offer first, and its day" 1 \
    "$(grep -cF 'says: "You chose yes on 2026-09-20 before, and that could not be recorded." Offer yes first,' <<<"$out")"
fresh
typed_err "$QA" --words
bash "$OA" --session "$SR" --add "$T/err.json" > /dev/null 2>&1
bash "$OA" --session "$SR" --ask-again "$QA" > /dev/null 2>&1
koto context remove "$SR" "coord/owed-answer/$QA.json" > /dev/null 2>&1
hist "$QA" false withdrawn
out=$(bash "$OA" --session "$SR" --retry --identity "$QA" 2>&1)
eq "  ... and told to ask for a typed reply again, offering none" "1 0" \
    "$(grep -c 'says: "You typed a reply' <<<"$out") $(grep -c 'Offer ' <<<"$out")"
fresh
typed_err "$QA" --words
bash "$OA" --session "$SR" --add "$T/err.json" > /dev/null 2>&1
closed_as "$QA" "$OTHER"
eq "  ... for a reply in the owner's own words too" \
    "closed the question closed with an answer not shown to be the same (no)" "$(owner | jq -r '"\(.state) \(.cause)"')"
owe
closed_as "$QA" "$OTHER"
f=$(owner)
bash "$OA" --session "$SR" --ask-again "$QA" > /dev/null 2>&1
eq "a closed row isn't asked again from here" 1 $?
hist "$QA" true
eq "  ... and stays closed, whatever koto reads later" "closed 0" "$(owner | jq -r .state) $(answers)"
closed_as "$QA" "$OTHER"
bash "$OA" --session "$SR" --end "$QA" --reason "read: the later answer is the owner's" > /dev/null 2>&1
eq "  ... and a session ends it with a reason" "0 0" "$? $(rows | jq length)"
owe
echo 7 > "$D/retry-exit"
echo '{"v":1,"error":{"exit":7,"code":"answer_unconfirmed","entry":"s:000000000009"}}' > "$D/retry-out"
f=$(owner)
closed_as "$QA" '{answer: {session: "s", id: "000000000009", outcome: "answered", text: "Yes, in full"}}'
f=$(owner)
eq "the entry the retry itself wrote ends the row, whatever its text" "recorded 1 0" "$(jq -r .state <<<"$f") $(answers) $(rows | jq length)"

echo "== a koto read that fails or times out =="
fresh
err_file "$QA" any
bash "$OA" --session "$SR" --add "$T/err.json" > /dev/null 2>&1
before=$(bash "$T/stored-set" --list | jq -c .work)
f=$(retry)
eq "a history koto can't read is unknown" "not_verified koto could not read the question" "$(jq -r '"\(.status) \(.reason)"' <<<"$f")"
eq "  ... nothing written" "0 $before" "$(answers) $(bash "$T/stored-set" --list | jq -c .work)"
mkdir -p "$T/slow"
cat > "$T/slow/koto" <<EOF
#!/usr/bin/env bash
[ "\$1 \$2" = "decisions history" ] && sleep 5
exec "$HERE/testdata/koto" "\$@"
EOF
chmod +x "$T/slow/koto"
hist "$QA" true
f=$(KOTO_BIN="$T/slow/koto" retry --read-deadline 1)
eq "a history read past its deadline is unknown" "not_verified timed out after 1s" "$(jq -r '"\(.status) \(.reason)"' <<<"$f")"
eq "  ... the row as it was, nothing written" "0 $before" "$(answers) $(bash "$T/stored-set" --list | jq -c .work)"

echo "== a write koto doesn't confirm =="
echo 7 > "$D/retry-exit"
f=$(retry)
eq "a write the confirming read doesn't show is unconfirmed" "unconfirmed 1" "$(jq -r .state <<<"$f") $(rows | jq length)"
for _ in 1 2 3; do retry > /dev/null; done
eq "  ... its Next line saying so after any number of tries, and offering nothing the script refuses" \
    "nothing to do: your answer (yes) is not confirmed yet: the command says it is recorded, and koto doesn't show it yet; it is looked up again" "$(next_of "$QA")"
: > "$KOTO_STORE/shirabe-calls"
rm -f "$D/retry-exit"
hist "$QA" false answered
f=$(retry)
eq "  ... and recorded once a later read shows it, with no second write" "recorded 0 0" "$(jq -r .state <<<"$f") $(answers) $(rows | jq length)"

echo "== --end =="
fresh
err_file "$QA" harness_session h-gone
bash "$OA" --session "$SR" --add "$T/err.json" > /dev/null 2>&1
bash "$OA" --session "$SR" --end "$QA" > /dev/null 2>&1
eq "--end needs a reason" 64 $?
bash "$OA" --session "$SR" --end "$QA" --reason "the session the owner answered in has ended" > /dev/null 2>&1
eq "--end with a reason removes the row" "0 0" "$? $(rows | jq length)"
eq "  ... keeping the reason" "the session the owner answered in has ended" "$(koto context get "$SR" "coord/owed-answer-ended/$QA.json" | jq -r .reason)"

done_tests owed-answer_test
