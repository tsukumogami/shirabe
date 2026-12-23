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
# confirm, recorded once a later read does; an answer no longer read can
# record asking a person; a pass held under ten minutes with several slow
# answers owed; a pass killed partway; --end with a reason. Every koto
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
eq "  ... with a Next line in the owner's words" "nothing to do: your answer (yes) is kept and will be recorded when koto answers" "$(next_of "$QA")"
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

echo "== how long a retry may run =="
# Both retries take 31 seconds, side by side: past a settle's 30, inside the
# 36 an answer gets with a 1-second combined read.
fresh
err_file "$QA" harness_session h-owner
jq -c '.error.retry += ["--read-timeout", "1"]' "$T/err.json" > "$T/answer.json"
bash "$OA" --session "$SR" --add "$T/answer.json" > /dev/null 2>&1
err_file "$QB" any
bash "$OA" --session "$SR" --add "$T/err.json" > /dev/null 2>&1
hist "$QA" true
hist "$QB" true
echo 31 > "$D/retry-delay"
CLAUDE_CODE_SESSION_ID=h-owner retry --identity "$QA" > "$T/first.json" &
p1=$!
bash "$OA" --session "$SR" --retry --json --identity "$QB" > "$T/second.json" 2> /dev/null &
p2=$!
wait "$p1" "$p2"
eq "an answer's retry gets the time its combined read may take" recorded "$(jq -r .state "$T/first.json")"
eq "  ... a settle's keeps 30 seconds" "owed the retry ran past 30s" "$(jq -r '"\(.state) \(.cause)"' "$T/second.json")"
echo 3 > "$D/retry-delay"
f=$(retry --identity "$QB" --retry-deadline 1)
eq "  ... and --retry-deadline still sets it" "the retry ran past 1s" "$(jq -r .cause <<<"$f")"
rm -f "$D/retry-delay"

echo "== a longer read the retry asks for =="
fresh
err_file "$QA" harness_session h-owner
bash "$OA" --session "$SR" --add "$T/err.json" > /dev/null 2>&1
hist "$QA" true
echo 10 > "$D/retry-exit"
jq -c '.error.retry + ["--read-timeout", "320"]' "$T/err.json" > "$D/retry-next"
CLAUDE_CODE_SESSION_ID=h-owner retry > /dev/null
jq -c '.error.retry + ["--read-timeout", "540"]' "$T/err.json" > "$D/retry-next"
CLAUDE_CODE_SESSION_ID=h-owner retry > /dev/null
eq "a retry that needs a longer read runs with it next time" "question answer $QA --in coordinate-x --call c1 --position 1 --read-timeout 320" "$(tail -1 "$KOTO_STORE/shirabe-calls")"
eq "  ... and a longer one still is kept, its tries counted" "540 2" "$(key "$QA" | jq -r '"\(.owed.retry[-1]) \(.tries)"')"
jq -c '.error.retry | .[9] = "2" | . + ["--read-timeout", "60"]' "$T/err.json" > "$D/retry-next"
CLAUDE_CODE_SESSION_ID=h-owner retry > /dev/null
eq "  ... but a retry that differs in anything else is not" "1 540" "$(key "$QA" | jq -r '"\(.owed.retry[9]) \(.owed.retry[-1])"')"

echo "== no longer read left to ask for =="
jq -c '.error.retry + ["--read-timeout", "540"]' "$T/err.json" > "$D/retry-next"
f=$(CLAUDE_CODE_SESSION_ID=h-owner retry)
eq "another read that stops says nothing about the combined one" owed "$(jq -r .state <<<"$f")"
echo '{"had_secs": 135, "retry_secs": 540}' > "$D/retry-read"
f=$(CLAUDE_CODE_SESSION_ID=h-owner retry)
eq "  ... nor does a combined read a longer one may help" owed "$(jq -r .state <<<"$f")"
echo '{"had_secs": 540, "retry_secs": 540}' > "$D/retry-read"
f=$(CLAUDE_CODE_SESSION_ID=h-owner retry)
eq "an answer the longest read can't record needs a person" needs_person "$(jq -r .state <<<"$f")"
case "$(next_of "$QA")" in *"Ask the coordinator to set up a signing key"*) ok "  ... its row says what they can do" ;; *) bad "  ... its row says what they can do" "$(next_of "$QA")" ;; esac
before=$(rows; next_of "$QA")
f=$(CLAUDE_CODE_SESSION_ID=h-other retry)
eq "  ... and still does from another harness session" "needs_person $before" "$(jq -r .state <<<"$f") $(rows; next_of "$QA")"
f=$(CLAUDE_CODE_SESSION_ID=h-owner retry --retry-deadline 1)
eq "  ... and still does after a reconcile pass's short attempt" needs_person "$(jq -r .state <<<"$f")"
rm -f "$D/retry-exit" "$D/retry-next" "$D/retry-read"
f=$(CLAUDE_CODE_SESSION_ID=h-owner retry)
eq "  ... until a retry records it" "recorded []" "$(jq -r .state <<<"$f") $(rows)"
# A read time set past the flag's 540 puts no flag on the retry.
fresh
err_file "$QA" harness_session h-owner
bash "$OA" --session "$SR" --add "$T/err.json" > /dev/null 2>&1
hist "$QA" true
echo 10 > "$D/retry-exit"
echo '{"had_secs": 600, "retry_secs": 600}' > "$D/retry-read"
f=$(CLAUDE_CODE_SESSION_ID=h-owner SHIRABE_KOTO_READ_TIMEOUT=600 retry)
eq "a read already past the flag's longest needs a person too" needs_person "$(jq -r .state <<<"$f")"
rm -f "$D/retry-exit" "$D/retry-read"
bash "$OA" --session "$SR" --end "$QA" --reason "the suite's" > /dev/null 2>&1
bash "$OA" --session "$SR" --add "$T/err.json" > /dev/null 2>&1
echo 6 > "$D/retry-delay"
f=$(CLAUDE_CODE_SESSION_ID=h-owner SHIRABE_KOTO_READ_TIMEOUT=600 OWED_ANSWER_PASS_SECS=5 retry --read-deadline 2)
eq "  ... as does one this script had to stop" needs_person "$(jq -r .state <<<"$f")"
rm -f "$D/retry-delay"

echo "== a pick that can't be recorded any more =="
for how in "1 turn" "9 none"; do
    fresh
    err_file "$QA" harness_session h-owner
    bash "$OA" --session "$SR" --add "$T/err.json" > /dev/null 2>&1
    hist "$QA" true
    echo "${how% *}" > "$D/retry-exit"
    echo "${how#* }" > "$D/retry-field"
    f=$(CLAUDE_CODE_SESSION_ID=h-owner retry)
    eq "a pick refused for its turn needs a person (exit ${how% *})" needs_person "$(jq -r .state <<<"$f")"
    case "$(next_of "$QA")" in *"put the question to you again"*) ok "  ... its row says it is asked again" ;; *) bad "  ... its row says it is asked again" "$(next_of "$QA")" ;; esac
    f=$(CLAUDE_CODE_SESSION_ID=h-owner retry)
    eq "  ... and it isn't run again" "needs_person 1" "$(jq -r .state <<<"$f") $(answers)"
    hist "$QA" false answered
    f=$(CLAUDE_CODE_SESSION_ID=h-owner retry)
    eq "  ... but leaves once koto shows the question answered" "already_answered []" "$(jq -r .state <<<"$f") $(rows)"
done
fresh
bash "$OA" --session "$SR" --add "$T/err.json" > /dev/null 2>&1
hist "$QA" true
echo 1 > "$D/retry-exit"
echo key > "$D/retry-field"
f=$(CLAUDE_CODE_SESSION_ID=h-owner retry)
eq "a refusal over anything else stays owed" owed "$(jq -r .state <<<"$f")"
rm -f "$D/retry-exit" "$D/retry-field"

echo "== several slow answers in one pass =="
# Each may take 545 of the pass's 570 seconds, and the first takes 20.
fresh
for q in "$QA" "$QB"; do
    err_file "$q" harness_session h-owner
    jq -c '.error.retry += ["--read-timeout", "510"]' "$T/err.json" > "$T/answer.json"
    bash "$OA" --session "$SR" --add "$T/answer.json" > /dev/null 2>&1
    hist "$q" true
done
echo 20 > "$D/retry-delay"
echo 1 > "$D/retry-exit"
f=$(CLAUDE_CODE_SESSION_ID=h-owner retry)
first=$(jq -r 'select(.tries == 1) | .identity' <<<"$f")
second=$(jq -r 'select(.reason | startswith("not tried")) | "\(.identity) \(.state) \(.tries)"' <<<"$f")
eq "a retry that doesn't fit in the pass isn't started" "1 $QA $QB owed 0" "$(answers) $first $second"
rm -f "$D/retry-delay" "$D/retry-exit"
f=$(CLAUDE_CODE_SESSION_ID=h-owner retry)
eq "  ... and the next pass takes it first, then the other" "$QB recorded,$QA recorded" "$(jq -r '"\(.identity) \(.state)"' <<<"$f" | paste -sd, -)"

echo "== a pass killed partway =="
# killed_pass [all]: a pass killed once its retry has started; "all" kills
# the question command with it.
killed_pass() {
    local p n=0
    CLAUDE_CODE_SESSION_ID=h-owner bash "$OA" --session "$SR" --retry > /dev/null 2>&1 &
    p=$!
    while [ "$(answers)" != 1 ] && [ "$n" -lt 200 ]; do sleep 0.1; n=$((n + 1)); done
    [ "${1:-}" != all ] || pkill -KILL -P "$p" 2> /dev/null
    kill -KILL "$p" 2> /dev/null
    wait "$p" 2> /dev/null
}
fresh
err_file "$QA" harness_session h-owner
jq -c '.error.retry += ["--read-timeout", "320"]' "$T/err.json" > "$T/answer.json"
bash "$OA" --session "$SR" --add "$T/answer.json" > /dev/null 2>&1
hist "$QA" true
stored=$(key "$QA" | jq -c .owed)
echo 60 > "$D/retry-delay"
killed_pass all
eq "a pass killed during its retry leaves the answer owed" "[{\"item\":\"$QA\",\"who\":\"$SR\"}]" "$(rows)"
eq "  ... with the retry it had, and the cut-off as its cause" "$stored the attempt was cut off" "$(key "$QA" | jq -r '"\(.owed | tojson) \(.cause)"')"
rm -f "$D/retry-delay"
f=$(CLAUDE_CODE_SESSION_ID=h-owner retry)
eq "  ... and the next pass records it with that same retry" "recorded 2 1" "$(jq -r .state <<<"$f") $(answers) $(grep '^question answer' "$KOTO_STORE/shirabe-calls" | sort -u | grep -c .)"
# The question command can outlive the pass that started it, and record.
fresh
bash "$OA" --session "$SR" --add "$T/answer.json" > /dev/null 2>&1
hist "$QA" true
echo 3 > "$D/retry-delay"
killed_pass
n=0
while [ "$(jq -r .open "$D/history/$(printf '%s' "$QA" | tr '/' '_').json")" = true ] && [ "$n" -lt 200 ]; do sleep 0.1; n=$((n + 1)); done
f=$(CLAUDE_CODE_SESSION_ID=h-owner retry)
eq "  ... or finds what the killed one's command recorded, and writes nothing" "already_answered 1 []" "$(jq -r .state <<<"$f") $(answers) $(rows)"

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
# Each of three questions' reads takes 3 of a pass's 8 seconds.
for q in "$QB" raiser-a/000000000004; do
    err_file "$q" any
    bash "$OA" --session "$SR" --add "$T/err.json" > /dev/null 2>&1
    hist "$q" true
done
s0=$SECONDS
f=$(KOTO_BIN="$T/slow/koto" OWED_ANSWER_PASS_SECS=8 retry --read-deadline 3)
took=$((SECONDS - s0))
eq "a pass with no time for a question's read leaves it for the next" "2 1" "$(jq -r 'select(.reason == "timed out after 3s") | 1' <<<"$f" | grep -c .) $(jq -r 'select(.reason | startswith("not tried")) | 1' <<<"$f" | grep -c .)"
[ "$took" -le 11 ] && ok "  ... so many slow reads can't outlast it" || bad "  ... so many slow reads can't outlast it" "took ${took}s"
for q in "$QB" raiser-a/000000000004; do bash "$OA" --session "$SR" --end "$q" --reason "the suite's" > /dev/null 2>&1; done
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
