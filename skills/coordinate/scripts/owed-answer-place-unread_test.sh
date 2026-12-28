#!/usr/bin/env bash
# owed-answer-place-unread_test.sh -- owed-answer.sh when koto refuses the
# owner's answer because it can't tell where the asking session runs
# (shirabe#3474): a stop at once for a reason waiting doesn't change, a stop
# after three refusals in a row for one that may pass, and any other result
# starting that count at zero. An owed typed reply isn't here: the script never
# runs one, so it meets no refusal (owed-answer_test.sh).
# Every koto and shirabe call is a stand-in's, on a scratch store and a scratch
# HOME.
#
# Usage: bash skills/coordinate/scripts/owed-answer-place-unread_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH"
. "$HERE/testdata/test-lib.sh"
. "$HERE/testdata/owed-answer-lib.sh"

passing() { place session_place_unread "{reason: \"$1\", retry_command: \"shirabe question answer again\", next: \"Run this command once more in this turn: shirabe question answer again.\"}"; }

for r in '"denied"' '"unreadable"' '"copied_home"' '"a_new_reason"' null; do
    owe
    place session_place_unread "{reason: $r}"
    for _ in 1 2; do f=$(owner); done
    eq "a reason that waiting doesn't change ($r) stops the tries at once" "place_unread 1 1" "$(jq -r .state <<<"$f") $(answers) $(rows | jq length)"
    eq "  ... with koto's message" "your answer (yes) can't be recorded here: koto refused: the refusal of session_place_unread" "$(next_of "$QA")"
done

echo "== a reason that may pass =="
owe
for r in timeout unreachable; do
    passing "$r"
    f=$(owner)
    eq "a passing reason ($r) is tried again" owed "$(jq -r .state <<<"$f")"
    eq "  ... its cause koto's reason, with no command in it" "koto couldn't tell where the asking session runs ($r)" "$(jq -r .cause <<<"$f")"
done
save
passing throttled
for _ in 1 2; do f=$(owner); done
eq "the third in a row stops the tries, and there is no fourth" "place_unread 3 3" "$(says "$f") $(answers)"
after3="your answer (yes) couldn't be recorded after 3 tries, and the question is still open: answer it again through /shirabe:pending"
eq "  ... its row saying that the question is still open" "$after3" "$(next_of "$QA")"
gone
f=$(owner)
eq "  ... and it keeps its words with nothing stored" "place_unread $after3" "$(jq -r .state <<<"$f") $(next_of "$QA")"
bash "$OA" --session "$SR" --ask-again "$QA" > /dev/null 2>&1
eq "  ... and it can be asked again" "0 answer it again: your earlier choice (yes) could not be recorded" "$? $(next_of "$QA")"
back
passing throttled
owner > /dev/null
hist "$QA" false answered yes
eq "  ... and leaves once koto shows the owner's choice" "already_answered 0" "$(owner | jq -r .state) $(rows | jq length)"

echo "== any other result starts the count at zero =="
for other in 10 6 124 unread unclear 7; do
    back
    case "$other" in
        10 | 6 | 124 | 7) rm -f "$D/retry-out"; echo "$other" > "$D/retry-exit" ;;
        *) refusal records "{cause_kind: \"$other\"}" ;;
    esac
    owner > /dev/null
    passing timeout
    for _ in 1 2; do f=$(owner); done
    eq "two refusals, another result ($other) and two more don't stop it" "owed 5" "$(says "$f")"
done
eq "  ... and the third in a row after it does" "place_unread 6" "$(says "$(owner)")"

echo "== a row that can't be written =="
owe
rm -f "$D/retry-out"
echo 10 > "$D/retry-exit"
for _ in 1 2 3 4; do owner > /dev/null; done
printf '#!/usr/bin/env bash\ncase " $* " in *" --work "*) exit 1 ;; esac\nexec bash "%s" "$@"\n' "$T/stored-set" > "$T/no-rows"
chmod +x "$T/no-rows"
passing timeout
for _ in 1 2 3; do f=$(OWED_ANSWER_STORED_SET="$T/no-rows" owner); done
eq "each refusal counts all the same, and the third stops the tries" "place_unread 7" "$(says "$f")"
f=$(owner)
eq "  ... and a later attempt writes the row and runs nothing" "place_unread 7 0" "$(says "$f") $(next_of "$QA" | grep -vc "couldn't be recorded after")"

done_tests owed-answer-place-unread_test
