#!/usr/bin/env bash
# report-item_test.sh -- report-item.sh over prepared sessions: an item added
# in its documented shape, for the seat --for names or, without it, the one
# lib_escalation_target names; the same item added twice kept once; list and
# clear; every malformed call refused before anything is written, the same
# under any locale.
#
# Usage: bash skills/coordinate/scripts/report-item_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH"
. "$HERE/testdata/test-lib.sh"
RI="$HERE/report-item.sh"
N=0
# fresh_run [<reports-to row value> [<REPORTS_TO variable>]]: a new session,
# its record's Run section holding the row when one is given.
fresh_run() {
    N=$((N + 1))
    S="coordinate-roadmap-feat-r$N-20260926T080000Z"
    found_session "$S" "$(roadmap_vars feat | jq -c --arg r "${2-}" 'if $r == "" then . else .REPORTS_TO = $r end')"
    if [ -n "${1-}" ]; then
        seed_session "$S" "$(record_json roadmap feat | jq -c --arg v "$1" '.run = [{key: "reports-to", value: $v, set_by: "alice", set: "2026-09-26T08:00Z"}]')"
    else
        seed_session "$S" "$(record_json roadmap feat)"
    fi
}
add() { bash "$RI" add --session "$S" "$@" 2>"$T/err"; }
list() { bash "$RI" list --session "$S" 2>"$T/err"; }

fresh_run
eq "a session with no items lists an empty array" "[]" "$(list)"
eq "add prints added" "added" "$(add --kind need --step merge --target acme/widgets#12 --message "merge acme/widgets#12, for dispatcher ws+lead")"
eq "the item has the documented keys, in order" '["kind","step","target","message","for","at"]' "$(list | jq -c '.[0] | keys_unsorted')"
eq "  ... and the values given, for a person when nothing names a seat" \
    '{"kind":"need","step":"merge","target":"acme/widgets#12","message":"merge acme/widgets#12, for dispatcher ws+lead","for":"a person"}' \
    "$(list | jq -c '.[0] | del(.at)')"
list | jq -e '.[0].at | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$")' > /dev/null \
    && ok "  ... at is a UTC time" || bad "  ... at is a UTC time" "$(list)"
eq "the same item again is kept once" "exists 1" "$(add --kind need --step merge --target acme/widgets#12 --message "other words") $(list | jq length)"
eq "another target is another item" "added 2" "$(add --kind need --step teardown --target "#40" --message "teardown #40, for dispatcher ws+lead") $(list | jq length)"
eq "  ... kept in the order added" "merge,teardown" "$(list | jq -r 'map(.step) | join(",")')"
eq "the items are stored under coord/report-items.json" "2" "$(koto context get "$S" coord/report-items.json | jq length)"
eq "clear empties them" "cleared []" "$(bash "$RI" clear --session "$S" 2>/dev/null) $(list)"
eq "after a clear an item is added again" "added" "$(add --kind need --step merge --target acme/widgets#12 --message "merge acme/widgets#12")"

fresh_run "director at director-a"
add --kind need --step close --target "acme/widgets#34" --message "close acme/widgets#34" > /dev/null
eq "a reports-to row names the seat the item is for" "coordinator director" "$(list | jq -r '.[0].for')"
fresh_run "" "lead-coord"
eq "the record holds no record/run key" no "$(koto context exists "$S" record/run && echo yes || echo no)"
add --kind need --step close --target "acme/widgets#34" --message "close acme/widgets#34" > /dev/null
eq "the REPORTS_TO variable names it when no row does" "coordinator lead-coord" "$(list | jq -r '.[0].for')"

# A record/run key that is there but read back empty is a failed read. Taken
# for no row, it would queue the item for the seat the run opened with, not
# the one the row names (shirabe#2726).
for blank in '' ' \n'; do
    fresh_run "director at director-a" "lead-coord"
    printf "$blank" > "$KOTO_STORE/context/$S/record/run"
    add --kind need --step close --target "acme/widgets#34" --message "close acme/widgets#34" > /dev/null
    eq "an empty record/run ('$blank') is a failed read: exit 2, no item added" "2 []" "$? $(list)"
    add --kind need --step close --target "acme/widgets#34" --message "close acme/widgets#34" > /dev/null
    grep -qF "cannot read the record's Run section: koto gave an empty answer" "$T/err" && ok "  ... and says so" || bad "  ... and says so" "$(cat "$T/err")"
done

# --for names the seat outright: the reports-to row and REPORTS_TO are not
# read for it, so a need need-check.sh routed to the dispatcher is queued for
# the dispatcher, not for the coordinator the record names.
fresh_run "director at director-a" "lead-coord"
eq "--for: added" "added" "$(add --kind need --step close --target "acme/widgets#34" --message "close acme/widgets#34, for dispatcher ws+lead" --for "dispatcher ws+lead")"
eq "  ... the item is for that seat, not the reports-to row's" "dispatcher ws+lead" "$(list | jq -r '.[0].for')"
eq "  ... and the same item for another seat is another item" "added 2" \
    "$(add --kind need --step close --target "acme/widgets#34" --message "close acme/widgets#34" --for "the person who started this run") $(list | jq length)"
fresh_run "../x; rm at y"
eq "--for: a reports-to row that can't be read is never consulted" "added the dispatcher" \
    "$(add --kind need --step merge --target "#12" --message "merge #12, for the dispatcher" --for "the dispatcher") $(list | jq -r '.[0].for')"

# The value checks read the same under any locale: a bidi override is
# refused and a message of 300 two-byte characters is accepted, in the C
# locale as in a UTF-8 one.
fresh_run
RLO=$(printf '\342\200\256')
LC_ALL=C bash "$RI" add --session "$S" --kind need --step merge --target x --message "merge ${RLO}21# egrem" > /dev/null 2>&1
eq "LC_ALL=C: a message with a bidi override is a usage error" "64 []" "$? $(list)"
LC_ALL=C bash "$RI" add --session "$S" --kind need --step merge --target x --message "$(printf 'a\302\205b')" > /dev/null 2>&1
eq "LC_ALL=C: a message with a C1 control is a usage error" "64 []" "$? $(list)"
WIDE=$(i=0; while [ $i -lt 300 ]; do printf '\303\251'; i=$((i + 1)); done)
eq "LC_ALL=C: 300 two-byte characters are within 500 characters" "added 300" \
    "$(LC_ALL=C bash "$RI" add --session "$S" --kind need --step merge --target x --message "$WIDE" 2>"$T/err") $(list | jq -r '.[0].message | length')"

# A hook stop: a step the session took that a workspace hook stopped, for the
# escalation target to take, with the hook's own message. A hook's message
# is often several lines, so it is made one line rather than refused.
fresh_run "director at director-a"
HOOKMSG="$(printf 'Blocked by push-guard:\nforce pushes need the owner\t(see docs)\033[0m')"
eq "a hook stop is added" "added" \
    "$(add --kind hook-stop --step force-push --target https://github.com/acme/widgets/pull/12 --message "$HOOKMSG")"
eq "  ... with the hook's message on one line, its control characters spaces" \
    '{"kind":"hook-stop","step":"force-push","target":"https://github.com/acme/widgets/pull/12","message":"Blocked by push-guard: force pushes need the owner (see docs) [0m","for":"coordinator director"}' \
    "$(list | jq -c '.[0] | del(.at)')"
LONGMSG="$(printf 'line\n%0600d' 0)"
add --kind hook-stop --step merge --target "acme/widgets#12" --message "$LONGMSG" > /dev/null
eq "  ... and a long one cut to 500 characters" "500" "$(list | jq -r '.[1].message | length')"
eq "a hook stop for the seat --for names" "added the dispatcher" \
    "$(add --kind hook-stop --step teardown --target "#40" --message "claude rm refused" --for "the dispatcher") $(list | jq -r '.[2].for')"
for st in merge close release teardown force-push; do
    fresh_run
    eq "a hook stop on $st is added" "added" "$(add --kind hook-stop --step "$st" --target "#7" --message "stopped")"
done
# The same hook stop again keeps the first item and its message: the check
# that runs again doesn't add it twice, and the report carries the first stop.
eq "the same hook stop again is kept once, with its first message" "exists stopped" \
    "$(add --kind hook-stop --step force-push --target "#7" --message "stopped again") $(list | jq -r '.[0].message')"

# --message-file: the hook's message read from a file, so a coordinator never
# pastes it into a shell argument. Shell syntax in it is stored as text.
fresh_run
printf '%s\n' 'refused: $(touch '"$T"'/ran) `id` "quoted" \back' 'second line' > "$T/hookmsg"
eq "a hook stop from --message-file is added" "added" \
    "$(add --kind hook-stop --step force-push --target https://github.com/acme/widgets/pull/12 --message-file "$T/hookmsg")"
eq "  ... its text stored as text, on one line" \
    'refused: $(touch '"$T"'/ran) `id` "quoted" \back second line' "$(list | jq -r '.[0].message')"
[ ! -e "$T/ran" ] && ok "  ... and nothing in it ran" || bad "  ... and nothing in it ran" "$T/ran exists"
printf 'merge acme/widgets#12, for the dispatcher\n' > "$T/needmsg"
eq "a need's one-line message from a file, its final line break dropped" "added merge acme/widgets#12, for the dispatcher" \
    "$(add --kind need --step merge --target acme/widgets#12 --message-file "$T/needmsg") $(list | jq -r '.[1].message')"

# A hook stop's target is a link: a pull request, issue, comment or release
# link on github.com, owner/repo#n, or #n.
fresh_run
for tg in "https://github.com/acme/widgets/pull/12" "https://github.com/acme/widgets/issues/9#issuecomment-123" \
    "https://github.com/acme/widgets/releases/tag/v1.2.0" "acme/widgets#12" "#12"; do
    eq "a hook stop's target may be [$tg]" "added" "$(add --kind hook-stop --step merge --target "$tg" --message "stopped" --for "seat $tg")"
done
# A comment link may carry any anchor GitHub gives a comment: an issue or
# pull request comment, a review, a review comment (in the conversation or
# on the files view), a discussion comment and a commit comment.
fresh_run
for tg in "https://github.com/acme/widgets/pull/12#discussion_r1234567" \
    "https://github.com/acme/widgets/pull/12#pullrequestreview-2345678" \
    "https://github.com/acme/widgets/pull/12/files#r1234567" \
    "https://github.com/acme/widgets/pull/12/changes#r1234567" \
    "https://github.com/acme/widgets/discussions/5#discussioncomment-345678" \
    "https://github.com/acme/widgets/commit/0123456789abcdef0123456789abcdef01234567#commitcomment-456789"; do
    eq "a hook stop's target may be the comment [$tg]" "added" "$(add --kind hook-stop --step merge --target "$tg" --message "stopped" --for "seat $tg")"
done

# A --message-file is read only when it is a regular file that resolves under
# ${TMPDIR:-/tmp}, where the template has the coordinator write it: a path
# elsewhere, a link out of it and a .. that climbs out are refused.
fresh_run
mkdir -p "$T/tmpd" "$T/outside"
printf 'stopped by a hook\n' > "$T/tmpd/msg"
printf 'not for a report\n' > "$T/outside/msg"
ln -s "$T/outside/msg" "$T/tmpd/link"
tadd() { TMPDIR="$T/tmpd" bash "$RI" add --session "$S" "$@" 2>"$T/terr"; }
eq "a --message-file under TMPDIR is read" "added stopped by a hook" \
    "$(tadd --kind hook-stop --step merge --target "#7" --message-file "$T/tmpd/msg") $(list | jq -r '.[0].message')"
for mf in "$T/outside/msg" "$T/tmpd/link" "$T/tmpd/../outside/msg"; do
    tadd --kind hook-stop --step merge --target "#8" --message-file "$mf" > /dev/null
    eq "a --message-file outside TMPDIR is refused: [${mf#"$T"/}]" "64 1" "$? $(list | jq length)"
done
grep -q 'TMPDIR' "$T/terr" && ok "  ... and the refusal names TMPDIR" || bad "  ... and the refusal names TMPDIR" "$(cat "$T/terr")"
# An empty path is refused as a usage error, not read as the flag left out.
fresh_run
tadd --kind hook-stop --step merge --target "#8" --message-file "" > /dev/null
eq "an empty --message-file is refused" "64 0" "$? $(list | jq length)"
# A relative path whose name starts with a dash, given from inside TMPDIR, is
# a file like any other: dirname must not read it as an option.
printf 'dash named\n' > "$T/tmpd/-note"
eq "a --message-file named with a leading dash is read" "added dash named" \
    "$(cd "$T/tmpd" && tadd --kind hook-stop --step merge --target "#9" --message-file -note) $(list | jq -r '.[0].message')"
eq "  ... with nothing on stderr" "" "$(cat "$T/terr")"
# The check stops accidents, not a hostile caller, who sets TMPDIR: a hard
# link in TMPDIR to a file elsewhere (a link count above 1), a TMPDIR of /,
# a FIFO and a directory are refused too, each naming TMPDIR; a TMPDIR that
# is itself a symlink (as /tmp is on macOS) is read through.
fresh_run
ln "$T/outside/msg" "$T/tmpd/hard"
tadd --kind hook-stop --step merge --target "#8" --message-file "$T/tmpd/hard" > /dev/null
eq "a hard link in TMPDIR to a file outside it is refused" "64 0" "$? $(list | jq length)"
grep -q 'TMPDIR' "$T/terr" && ok "  ... naming TMPDIR" || bad "  ... naming TMPDIR" "$(cat "$T/terr")"
TMPDIR=/ bash "$RI" add --session "$S" --kind hook-stop --step merge --target "#8" --message-file "$T/outside/msg" > /dev/null 2>"$T/terr"
eq "a TMPDIR of / is refused" "64 0" "$? $(list | jq length)"
grep -q 'TMPDIR' "$T/terr" && ok "  ... naming TMPDIR" || bad "  ... naming TMPDIR" "$(cat "$T/terr")"
mkfifo "$T/tmpd/fifo"
tadd --kind hook-stop --step merge --target "#8" --message-file "$T/tmpd/fifo" > /dev/null
eq "a FIFO in TMPDIR is refused" "64 0" "$? $(list | jq length)"
grep -q 'TMPDIR' "$T/terr" && ok "  ... naming TMPDIR" || bad "  ... naming TMPDIR" "$(cat "$T/terr")"
mkdir -p "$T/tmpd/adir"
tadd --kind hook-stop --step merge --target "#8" --message-file "$T/tmpd/adir" > /dev/null
eq "a directory in TMPDIR is refused" "64 0" "$? $(list | jq length)"
grep -q 'TMPDIR' "$T/terr" && ok "  ... naming TMPDIR" || bad "  ... naming TMPDIR" "$(cat "$T/terr")"
ln -s "$T/tmpd" "$T/tmplink"
TMPDIR="$T/tmplink" bash "$RI" add --session "$S" --kind hook-stop --step merge --target "#9" --message-file "$T/tmplink/msg" > /dev/null 2>"$T/terr"
eq "a TMPDIR that is a symlink is read through" "0 1" "$? $(list | jq length)"

fresh_run
usage_is() { # usage_is <what> <args...>: the call is a usage error and writes nothing
    local what=$1; shift
    bash "$RI" "$@" > /dev/null 2>&1
    eq "usage: $what" "64 []" "$? $(list)"
}
usage_is "no mode" --session "$S"
usage_is "an unknown mode" drop --session "$S"
usage_is "no session" add --kind need --step merge --target x --message y
usage_is "a session that isn't a name" list --session '../x'
usage_is "no kind" add --session "$S" --step merge --target x --message y
usage_is "a kind that isn't a word" add --session "$S" --kind 'Need!' --step merge --target x --message y
usage_is "a step that isn't a word" add --session "$S" --kind need --step 'merge now' --target x --message y
usage_is "no target" add --session "$S" --kind need --step merge --message y
usage_is "a message over two lines" add --session "$S" --kind need --step merge --target x --message "$(printf 'a\nb')"
usage_is "a message over 500 characters" add --session "$S" --kind need --step merge --target x --message "$(printf '%0501d' 0)"
usage_is "list takes no item" list --session "$S" --kind need
usage_is "list takes no seat" list --session "$S" --for "the dispatcher"
usage_is "an empty --for" add --session "$S" --kind need --step merge --target x --message y --for ""
usage_is "a --for over two lines" add --session "$S" --kind need --step merge --target x --message y --for "$(printf 'a\nb')"
usage_is "a hook stop on a step no hook stops for the session" add --session "$S" --kind hook-stop --step deploy --target "#7" --message y
usage_is "a hook stop with no message" add --session "$S" --kind hook-stop --step merge --target "#7" --message ""
usage_is "a hook stop whose message is only control characters" add --session "$S" --kind hook-stop --step merge --target "#7" --message "$(printf '\n\t\n')"
usage_is "a hook stop's target over two lines" add --session "$S" --kind hook-stop --step merge --target "$(printf 'a\nb')" --message y
for tg in x 'main' 'https://evil.example/acme/widgets/pull/12' 'acme/widgets#12; rm -rf /' '$(id)' '#0' 'https://github.com/acme/widgets/pull/12 x'; do
    usage_is "a hook stop's target that isn't a link: [$tg]" add --session "$S" --kind hook-stop --step merge --target "$tg" --message y
done
printf 'stopped\n' > "$T/okmsg"
usage_is "--message and --message-file together" add --session "$S" --kind hook-stop --step merge --target "#7" --message y --message-file "$T/okmsg"
usage_is "a --message-file that doesn't exist" add --session "$S" --kind hook-stop --step merge --target "#7" --message-file "$T/nope"
usage_is "a --message-file that is a directory" add --session "$S" --kind hook-stop --step merge --target "#7" --message-file "$T"
printf 'line one\nline two\n' > "$T/twolines"
usage_is "a need's --message-file over two lines" add --session "$S" --kind need --step merge --target x --message-file "$T/twolines"
usage_is "list takes no --message-file" list --session "$S" --message-file "$T/okmsg"
printf 'not json' | koto context add "$S" coord/report-items.json
bash "$RI" list --session "$S" > /dev/null 2>&1
eq "a stored key that isn't an array is a read failure" "2" "$?"
add --kind need --step merge --target x --message y > /dev/null
eq "  ... and add refuses to write over it" "2 not json" "$? $(koto context get "$S" coord/report-items.json)"

done_tests report-item
