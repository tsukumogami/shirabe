#!/usr/bin/env bash
# owed-answer-elsewhere_test.sh -- owed-answer.sh when koto refuses the
# owner's answer because the asking session runs on another machine
# (shirabe#3474): no further try, a row saying where to answer, and the ways
# that row leaves.
# Every koto and shirabe call is a stand-in's, on a scratch store and a scratch
# HOME.
#
# Usage: bash skills/coordinate/scripts/owed-answer-elsewhere_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH"
. "$HERE/testdata/test-lib.sh"
. "$HERE/testdata/owed-answer-lib.sh"

for m in 'null|the machine where the asking session runs; koto doesn'"'"'t know its name' '"desk"|machine '"'desk'"; do
    owe
    place session_elsewhere "{machine: ${m%%|*}, cause_kind: \"refused\"}"
    for _ in 1 2; do f=$(owner); done
    eq "an answer that belongs on another machine (${m%%|*}) gets no further try" "elsewhere 1 1" "$(jq -r .state <<<"$f") $(answers) $(rows | jq length)"
    n="answer this on ${m#*|}: your answer (yes) can't be recorded here"
    eq "  ... its row and its fact saying where to answer" "$n / $n" "$(next_of "$QA") / $(jq -r .next <<<"$f")"
done
eq "  ... and the key holds neither the choice nor a command" '["added","cause","last_try","machine","place_refusals","state","tries"] false' \
    "$(key "$QA" | jq -r '"\(keys) \(tostring | test("yes|shirabe question"))"')"
# The refusal names the choice, as shirabe prints it, and the owed error didn't.
save
fresh
jq -c 'del(.error.chosen, .error.picked_at)' "$T/err.json" > "$T/unnamed.json"
bash "$OA" --session "$SR" --add "$T/unnamed.json" --label yes > /dev/null 2>&1
hist "$QA" true
place session_elsewhere '{machine: "desk", cause_kind: "refused", chosen: "yes", picked_at: "2026-09-20T10:00:00Z"}'
f=$(owner)
eq "  ... nor one that only the refusal names" "elsewhere false" "$(jq -r .state <<<"$f") $(key "$QA" | jq 'tostring | test("yes|2026-09-20")')"
back
bash "$OA" --session "$SR" --ask-again "$QA" > /dev/null 2>&1
eq "  ... and it isn't asked again from here" "1 $n" "$? $(next_of "$QA")"
gone
f=$(owner)
eq "  ... and it keeps its words with nothing stored" "elsewhere $n" "$(jq -r .state <<<"$f") $(next_of "$QA")"
bash "$OA" --session "$SR" --end "$QA" --reason "the owner was told where to answer" > /dev/null 2>&1
eq "  ... and --end removes it" "0 0" "$? $(rows | jq length)"

echo "== the question closed =="
ANSWER='session: "s", id: "000000000009", outcome: "answered"'
for v in "SAME|already_answered|{answer: {$ANSWER, text: \"yes\"}}" "OTHER|ended|{answer: {$ANSWER, text: \"no\"}}" \
    'MOOT|ended|{closed_by: {kind: "moot", session: "s", id: "000000000009", reason: "no longer needed"}}' \
    "GONE|ended|{status: \"reversed\", answer: {$ANSWER, text: \"yes\"}}" "WITHDRAWN|ended|"; do
    IFS='|' read -r c want how <<<"$v"
    for stored in yes no; do
        back
        [ "$stored" = yes ] || gone
        if [ -n "$how" ]; then closed_as "$QA" "$how"; else hist "$QA" false withdrawn; fi
        f=$(owner)
        eq "once koto shows the question closed ($c, stored: $stored) the row leaves by itself" "$want 1 0" "$(jq -r .state <<<"$f") $(answers) $(rows | jq length)"
    done
done

# Another attempt ended the row after the caller listed it.
back
closed_as "$QA" "{answer: {$ANSWER, text: \"no\"}}"
owner > /dev/null
f=$(owner --identity "$QA" --holder "$SR")
eq "a row another attempt just ended isn't reported as an answer koto held" "ended 0" "$(jq -r .state <<<"$f") $(rows | jq length)"
eq "  ... and what is kept of it names no choice" "elsewhere false" \
    "$(koto context get "$SR" "coord/owed-answer-ended/$QA.json" | jq -r '"\(.was) \(tostring | test("yes"))"')"
back
key "$QA" > "$T/left.json"
bash "$OA" --session "$SR" --end "$QA" --reason "the owner was told" > /dev/null 2>&1
koto context add "$SR" "coord/owed-answer/$QA.json" --from-file "$T/left.json" > /dev/null
owner --identity "$QA" --holder "$SR" > /dev/null
eq "a key left behind by an ended row doesn't bring the row back" 0 "$(rows | jq length)"

echo "== an option whose words read like the row's =="
fresh
jq -c '.error.chosen = "Keep it (v2) is best"' "$T/err.json" > "$T/like.json"
bash "$OA" --session "$SR" --add "$T/like.json" > /dev/null 2>&1
hist "$QA" true
place session_elsewhere '{machine: "desk"}'
owner > /dev/null
closed_as "$QA" "{answer: {$ANSWER, text: \"Keep it (v2) is best\"}}"
eq "it is still compared whole" already_answered "$(owner | jq -r .state)"

echo "== an option that ends in a date =="
dated() { # dated <the text the question closed with>: the state it leaves
    fresh
    jq -c '.error.chosen = "Ship Monday, 2026-10-05"' "$T/err.json" > "$T/dated.json"
    bash "$OA" --session "$SR" --add "$T/dated.json" > /dev/null 2>&1
    hist "$QA" true
    place session_elsewhere '{machine: "desk"}'
    owner > /dev/null
    closed_as "$QA" "{answer: {$ANSWER, text: \"$1\"}}"
    owner | jq -r .state
}
eq "the option without its date isn't taken for the owner's answer" ended "$(dated "Ship Monday")"
eq "  ... and the whole option is" already_answered "$(dated "Ship Monday, 2026-10-05")"

echo "== a machine name the record refuses =="
owe
place session_elsewhere '{machine: "desk"}'
jq -c --arg m "$HOMEISH" '.error.machine = $m' "$D/retry-out" > "$T/ro" && mv "$T/ro" "$D/retry-out"
for _ in 1 2; do f=$(owner); done
eq "a machine name the record can't hold still stops the tries" "elsewhere 1" "$(jq -r .state <<<"$f") $(answers)"
eq "  ... its row saying where the name is" "answer this on the machine named in the stored answer (owed-answer.sh --list): your answer (yes) can't be recorded here" "$(next_of "$QA")"
eq "  ... and the list has it" "$HOMEISH" "$(bash "$OA" --session "$SR" --list | jq -r .machine)"

echo "== a row that can't be written =="
owe
place session_elsewhere '{machine: "desk"}'
printf '#!/usr/bin/env bash\ncase " $* " in *" --work "*) exit 1 ;; esac\nexec bash "%s" "$@"\n' "$T/stored-set" > "$T/no-rows"
chmod +x "$T/no-rows"
f=$(OWED_ANSWER_STORED_SET="$T/no-rows" owner)
f=$(owner)
eq "it stops the tries all the same, and a later attempt writes the row" "elsewhere 1 answer this on machine 'desk': your answer (its option is not known here) can't be recorded here" \
    "$(jq -r .state <<<"$f") $(answers) $(next_of "$QA")"

fresh
bash "$OA" --session "$SR" --add "$T/like.json" > /dev/null 2>&1
hist "$QA" true
place session_elsewhere '{machine: "desk"}'
OWED_ANSWER_STORED_SET="$T/no-rows" owner > /dev/null
eq "an option the older row can't give whole isn't shown cut" "answer this on machine 'desk': your answer (its option is not known here) can't be recorded here" \
    "$(owner > /dev/null; next_of "$QA")"
fresh
bash "$OA" --session "$SR" --add "$T/like.json" > /dev/null 2>&1
hist "$QA" true
place session_elsewhere '{machine: "desk"}'
OWED_ANSWER_STORED_SET="$T/no-rows" owner > /dev/null
closed_as "$QA" "{answer: {$ANSWER, text: \"Keep it (v2\"}}"
eq "  ... nor taken for the owner's answer" ended "$(owner | jq -r .state)"

done_tests owed-answer-elsewhere_test
