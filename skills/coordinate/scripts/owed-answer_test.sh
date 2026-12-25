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
# turn, neither of them run again. Every koto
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
unset CLAUDE_CODE_SESSION_ID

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
hist() { # hist <identity> <open> [outcome]
    mkdir -p "$D/history"
    jq -nc --arg q "$1" --argjson o "$2" --arg out "${3:-}" \
        '{identity: $q, open: $o} + (if $out == "" then {} else {answer: {session: "owner-s", id: 4, outcome: $out, text: "x"}} end)' \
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
refusal() { # refusal <field> [extra fields, jq over $q]: the retry exits 1 with this refusal, as shirabe prints one
    local extra=$2
    echo 1 > "$D/retry-exit"
    jq -nc --arg q "$QA" --arg f "$1" '{v: 1, error: ({exit: 1, code: "refused", field: $f, identity: $q, message: ("the refusal for " + $f)} + ('"$extra"'))}' > "$D/retry-out"
}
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
fresh() { db_init; seed_session "$SR" "$(record_json roadmap plugin-system)"; rm -rf "$D" "$HOME/.cache"; : > "$KOTO_STORE/shirabe-calls"; }

echo "== --add =="
fresh
err_file "$QA" any
out=$(bash "$OA" --session "$SR" --add "$T/err.json" 2>&1); rc=$?
eq "a not_recorded settle is kept" 0 "$rc"
eq "  ... as an owed-answer Work row naming the question and its holder" "[{\"item\":\"$QA\",\"who\":\"$SR\"}]" "$(rows)"
eq "  ... with a Next line in the owner's words" "nothing to do: your answer (yes) is kept and is tried again until koto holds it" "$(next_of "$QA")"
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
eq "a retry koto still doesn't record stays owed" "ok owed 1 koto_timeout" "$(jq -r '"\(.status) \(.state) \(.tries) \(.cause)"' <<<"$f")"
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
eq "  ... and nothing that was typed is stored" "" "$({ key "$QA"; bash "$T/stored-set" --list; } | grep -o 'run the linter too' | head -1)"
bash "$OA" --session "$SR" --retry --identity "$QA" --json --unrelated-through m1 > /dev/null 2>&1
eq "the unattended form can't say the messages were read" "64 1" "$? $(answers)"
out=$(CLAUDE_CODE_SESSION_ID=h-owner bash "$OA" --session "$SR" --retry 2>&1)
eq "an agent's own turn prints what was typed" "1 1" "$(grep -c 'run the linter too' <<<"$out") $(grep -c -- '--unrelated-through m1' <<<"$out")"
rm -f "$D/retry-exit" "$D/retry-out"
out=$(CLAUDE_CODE_SESSION_ID=h-owner bash "$OA" --session "$SR" --retry --identity "$QA" --unrelated-through m1 2>&1)
eq "  ... and records the pick once the messages were read as unrelated" "$QA: recorded" "$(head -1 <<<"$out" | cut -d' ' -f1,2)"
eq "  ... passing the id it was given" 1 "$(grep -c -- '--unrelated-through m1$' "$KOTO_STORE/shirabe-calls")"

echo "== the agent asks again =="
fresh
err_file "$QA" harness_session h-owner
bash "$OA" --session "$SR" --add "$T/err.json" > /dev/null 2>&1
hist "$QA" true
CLAUDE_CODE_SESSION_ID=h-owner bash "$OA" --session "$SR" --retry --identity "$QA" --unrelated-through m1 > /dev/null 2>&1
eq "--unrelated-through runs nothing for an answer nobody had to read first" 0 "$(answers)"
bash "$OA" --session "$SR" --ask-again "$QA" > /dev/null 2>&1
eq "--ask-again stops the retries" "0 ask_again 0" "$? $(CLAUDE_CODE_SESSION_ID=h-owner retry | jq -r .state) $(answers)"
eq "  ... and the row names the option chosen before and when" "answer it again: your earlier choice (yes, $(key "$QA" | jq -r '.added[:10]')) could not be recorded" "$(next_of "$QA")"
prefix=$(sed -n 's/.*startswith("\(answer it again[^"]*\)").*/\1/p' "$HERE/reconcile-report.sh")
case "$(next_of "$QA")" in "${prefix:-none}"*) ok "  ... in the words the reconcile report finds such a row by" ;; *) bad "  ... in the words the reconcile report finds such a row by" "$prefix" ;; esac
hist "$QA" false withdrawn
eq "  ... and still asked again once the old question is withdrawn" "ask_again 1" "$(retry | jq -r .state) $(rows | jq length)"
hist "$QA" false answered
eq "  ... and leaves once koto shows the question answered" "already_answered 0" "$(retry | jq -r .state) $(rows | jq length)"

echo "== refusals no retry can change =="
for c in turn records reply; do
    fresh
    err_file "$QA" harness_session h-owner
    bash "$OA" --session "$SR" --add "$T/err.json" > /dev/null 2>&1
    hist "$QA" true
    refusal "$c" '{entries: []}'
    for _ in 1 2; do f=$(CLAUDE_CODE_SESSION_ID=h-owner retry); done
    eq "a pick refused for good ($c) is asked again, run once" "ask_again 1" "$(jq -r .state <<<"$f") $(answers)"
done
fresh
err_file "$QA" harness_session h-owner
bash "$OA" --session "$SR" --add "$T/err.json" > /dev/null 2>&1
hist "$QA" true
refusal session '{exit: 9, code: "no_person_turn"}'
echo 9 > "$D/retry-exit"
for _ in 1 2; do f=$(CLAUDE_CODE_SESSION_ID=h-owner retry); done
eq "a pick made with no person attending is asked again, run once" "ask_again 1" "$(jq -r .state <<<"$f") $(answers)"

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

echo "== a refusal a retry can change =="
for c in key records; do
    fresh
    err_file "$QA" harness_session h-owner
    bash "$OA" --session "$SR" --add "$T/err.json" > /dev/null 2>&1
    hist "$QA" true
    refusal "$c" '{}'
    for _ in 1 2; do f=$(CLAUDE_CODE_SESSION_ID=h-owner retry); done
    eq "a refusal a retry can change ($c) stays owed, with the command's own message" "owed 2 the refusal for $c" "$(jq -r '"\(.state) \(.tries) \(.cause)"' <<<"$f")"
done

echo "== a question raised on another machine =="
fresh
err_file "$QA" harness_session h-owner
bash "$OA" --session "$SR" --add "$T/err.json" > /dev/null 2>&1
hist "$QA" true
refusal key '{raised_on: "there"}'
for _ in 1 2; do f=$(CLAUDE_CODE_SESSION_ID=h-owner retry); done
eq "a key refusal naming the other machine is asked again, run once" "ask_again 1" "$(jq -r .state <<<"$f") $(answers)"
case "$(next_of "$QA")" in "answer it again: "*"answer it there, or enroll an owner key"*) ok "  ... its row saying what the owner can do" ;; *) bad "  ... its row saying what the owner can do" "$(next_of "$QA")" ;; esac

echo "== an answer kept on this machine =="
fresh
err_file "$QA" harness_session h-owner
bash "$OA" --session "$SR" --add "$T/err.json" > /dev/null 2>&1
hist "$QA" true
refusal kept '{kept: {reply: "yes"}, root: "coordinate-root", relay_command: ("shirabe question answer " + $q + " --relayed --in coordinate-root")}'
for _ in 1 2; do f=$(CLAUDE_CODE_SESSION_ID=h-owner retry); done
eq "a refusal carrying the kept answer stops the retries" "kept 1" "$(jq -r .state <<<"$f") $(answers)"
case "$(next_of "$QA")" in *"session coordinate-root closes"*"shirabe question answer $QA --relayed --in coordinate-root") ok "  ... its row naming the root and the relay command" ;; *) bad "  ... its row naming the root and the relay command" "$(next_of "$QA")" ;; esac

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
rm -f "$D/retry-exit"
hist "$QA" false answered
f=$(retry)
eq "  ... and recorded once a later read shows it, with no second write" "recorded 1 0" "$(jq -r .state <<<"$f") $(answers) $(rows | jq length)"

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
