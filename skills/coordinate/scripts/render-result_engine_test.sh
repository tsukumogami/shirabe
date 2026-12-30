#!/usr/bin/env bash
# render-result_engine_test.sh -- a message-path worker's link and result,
# link-dispatcher.sh then render-result.sh, against real koto in a scratch
# home.
#
# Proves: link-dispatcher.sh writes the dispatched-by link in the worker's own
# session and prints nothing; a link that fails once (koto behind a shim) is
# retried and recorded with no warning; one that fails twice prints
# warning=link-failed, records it in session/link-warning, writes no link and
# exits 0; a dispatcher koto doesn't hold is refused with nothing linked, and a
# coordinator run it doesn't hold here is linked with a notice; a malformed or
# self-naming dispatcher, a missing --dispatched-by
# and a session that isn't here are refused before any link. render-result.sh
# then renders the result block: with a warning recorded it carries
# `warning=link-failed dispatched_by=<name>`, one line per dispatcher the key
# names, and without one it carries none; each --pr is a line; a review round
# review-round.sh recorded is one `review_round=` line of compact JSON that
# panel-evidence.sh --round reads as ok, and a stored round that isn't JSON
# is refused; each source account the session recorded is one
# `source_account=<finding id> <decision id> sha256:<digest>` line, and a
# session with none has no such line; a session that isn't here, a missing --session and a --pr that
# isn't an https URL are refused with nothing printed. A manager's --unit,
# --open and --worker are one unit=, open= or worker= line each, after the
# pull requests, and a malformed or missing value is refused (64) with
# nothing printed; with none of them the block is as before.
#
# Needs koto and jq; skips itself (exit 87) without one, which run-tests.sh --engine
# turns into a failure.
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
HERE=$(cd "$(dirname "$0")" && pwd)
for b in koto jq; do command -v "$b" >/dev/null 2>&1 || suite_skip "$b not on PATH"; done
T=$(mktemp -d "${TMPDIR:-/tmp}/render-result-engine.XXXXXX") || exit 1
T=$(cd -P "$T" && pwd -P) || exit 1
ktg_on_exit 'case "$T" in */render-result-engine.*) rm -rf "$T" ;; esac'
export HOME="$T/home"; mkdir -p "$HOME"
PASS=0 FAIL=0
pass() { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }
eq() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1" "want [$2], got [$3]"; fi; }
LINK="$HERE/link-dispatcher.sh"
RESULT="$HERE/render-result.sh"

mkdir "$T/work" && cd "$T/work" || exit 1
printf -- '---\nname: plain\nversion: "1.0"\ndescription: One state.\ninitial_state: work\nstates:\n  work:\n    accepts:\n      status:\n        type: enum\n        values: [ok]\n        required: true\n    transitions:\n      - target: done\n        when:\n          status: ok\n  done:\n    terminal: true\n---\n\n## work\n\nSubmit `status: ok`.\n\n## done\n\nTerminal.\n' > plain.md
# koto behind a shim that logs each `session link` and fails the first
# LINK_FAILS of them.
REAL_KOTO=$(command -v koto)
cat > "$T/shim" <<EOF
#!/bin/sh
if [ "\$1 \$2" = "session link" ]; then
    printf '%s\n' "\$*" >> "$T/links"
    n=\$(wc -l < "$T/links")
    [ "\$n" -le "\${LINK_FAILS:-0}" ] && exit 1
fi
exec "$REAL_KOTO" "\$@"
EOF
chmod +x "$T/shim"
worker() { koto init "$1" --template plain.md > /dev/null 2>&1; }
link() { # link <fails> <args...>: link-dispatcher.sh behind the shim; output in $OUT, exit in $RC
    local f=$1; shift
    : > "$T/links"
    OUT=$(LINK_FAILS=$f KOTO_BIN="$T/shim" bash "$LINK" "$@" 2>"$T/err"); RC=$?
}
links() { koto context list "$1" --prefix koto/links/dispatched-by/ 2>/dev/null | jq -r '.[]' | tr '\n' ' ' | sed 's/ $//'; }
result() { OUT=$(bash "$RESULT" "$@" 2>"$T/err"); RC=$?; }

echo "== link-dispatcher.sh =="
# The dispatchers koto holds in this store.
worker coord-a; worker coord-b; worker coord-c
worker task_w0
link 0 task_w0 --dispatched-by coord-a
eq "a link to a session koto holds prints nothing on stdout or stderr" "0  " "$RC $OUT $(cat "$T/err")"
eq "  ... and is written" "koto/links/dispatched-by/coord-a" "$(links task_w0)"
# A name koto plainly doesn't hold is refused before any link.
link 0 task_w0 --dispatched-by lead-1a2b3c4d
eq "a name koto doesn't hold is refused, exit 64" 64 "$RC"
grep -qF -- "--dispatched-by takes the name of a koto session, not of a Claude session, and koto finds no session named lead-1a2b3c4d on this machine. Give the dispatcher's koto session (a coordinator's is its run, coordinate-<scope>-<time>, or its anchor, anchor-<id>), or don't run this script: koto records the dispatcher itself when it knows it. Nothing was linked." "$T/err" \
    && pass "  ... saying what to give instead" || fail "  ... saying what to give instead" "$(cat "$T/err")"
eq "  ... with no link call" "" "$(cat "$T/links")"
eq "  ... and the session's links as they were" "koto/links/dispatched-by/coord-a" "$(links task_w0)"
koto context exists task_w0 session/link-warning; eq "  ... and no warning key" 1 $?
worker task_w1
link 0 task_w1 --dispatched-by coordinate-roadmap-x-20261024T000000Z
eq "a link to a coordinator run koto doesn't hold here exits 0 and prints nothing on stdout" "0 " "$RC $OUT"
eq "  ... with a notice on stderr" "link-dispatcher: koto finds no coordinator run named coordinate-roadmap-x-20261024T000000Z here; it may be on another machine. This doesn't stop the link. To check the name, run \`koto status coordinate-roadmap-x-20261024T000000Z\` where that coordinator runs. If the name is wrong, questions this session passes up may not reach its dispatcher." "$(cat "$T/err")"
eq "  ... written in the worker's own session" "koto/links/dispatched-by/coordinate-roadmap-x-20261024T000000Z" "$(links task_w1)"
eq "  ... by one link call" 1 "$(wc -l < "$T/links" | tr -d ' ')"
worker task_w2
link 1 task_w2 --dispatched-by coord-a
eq "a link that fails once exits 0 and prints nothing" "0 " "$RC $OUT"
eq "  ... run twice" 2 "$(wc -l < "$T/links" | tr -d ' ')"
eq "  ... and recorded" "koto/links/dispatched-by/coord-a" "$(links task_w2)"
koto context exists task_w2 session/link-warning; eq "  ... with no warning key" 1 $?
worker task_w3
link 2 task_w3 --dispatched-by coord-a
eq "a link that fails twice exits 0 with the warning" "0 warning=link-failed dispatched_by=coord-a" "$RC $OUT"
eq "  ... recorded in the worker's own session" "warning=link-failed
dispatched_by=coord-a" "$(koto context get task_w3 session/link-warning)"
eq "  ... no link written" "" "$(links task_w3)"
for args in "task_w1 --dispatched-by ../x" "task_w1 --dispatched-by task_w1" "task_w1" "task_w1 --dispatched-by a --dispatched-by b" "--dispatched-by coord-a"; do
    # shellcheck disable=SC2086
    link 0 $args
    if [ "$RC" -eq 64 ] && [ ! -s "$T/links" ]; then pass "usage, no link: $args"; else fail "usage, no link: $args" "rc=$RC $(cat "$T/err")"; fi
done
link 0 task_nosuch --dispatched-by coord-a
if [ "$RC" -eq 2 ] && [ ! -s "$T/links" ]; then pass "a session that isn't here is refused before any link"; else fail "a session that isn't here is refused before any link" "rc=$RC $OUT $(cat "$T/err")"; fi

echo "== render-result.sh =="
result --session task_w1 --pr https://github.com/acme/widgets/pull/7
eq "a result with no warning recorded carries none" "=== RESULT ===
session=task_w1
pr=https://github.com/acme/widgets/pull/7
=== END RESULT ===" "$OUT"
eq "  ... exit 0" 0 "$RC"
result --session task_w3 --pr https://github.com/acme/widgets/pull/8 --pr https://github.com/acme/widgets/pull/9
eq "a result after a failed link carries the warning" "=== RESULT ===
session=task_w3
pr=https://github.com/acme/widgets/pull/8
pr=https://github.com/acme/widgets/pull/9
warning=link-failed dispatched_by=coord-a
=== END RESULT ===" "$OUT"
# A second dispatcher whose link failed too: one warning line each.
link 2 task_w3 --dispatched-by coord-b
result --session task_w3
eq "a warning for each dispatcher the key names" "=== RESULT ===
session=task_w3
warning=link-failed dispatched_by=coord-a
warning=link-failed dispatched_by=coord-b
=== END RESULT ===" "$OUT"
# The link works later: its line goes, and with the last one the warning.
link 0 task_w3 --dispatched-by coord-a
link 0 task_w3 --dispatched-by coord-b
result --session task_w3
eq "once every link has worked the result carries no warning" "=== RESULT ===
session=task_w3
=== END RESULT ===" "$OUT"
# The worker's review round, recorded with review-round.sh: one line, the
# round as compact JSON, after the pull requests and before any warning.
H=0123456789abcdef0123456789abcdef01234567
ROUND=$(jq -nc --arg h "$H" '{reviewed_head: $h, seats: [
    {seat: "architect", model: "sonnet", run: "agent-r1", verdict: "pass"},
    {seat: "maintainer", model: "sonnet", run: "agent-r2", verdict: "pass"},
    {seat: "pragmatic", model: "sonnet", run: "agent-r3", verdict: "pass"}]}')
printf '%s\n' "$ROUND" | jq . > "$T/round.json"
bash "$HERE/review-round.sh" record --session task_w1 "$T/round.json" > /dev/null 2>&1
eq "review-round.sh records the round in the worker's session" 0 $?
# The block carries the stored round without the machine and the agent session.
ROUND=$(koto context get task_w1 review_round.json 2>/dev/null | jq -c 'del(.seats[].check.host, .seats[].check.session)')
result --session task_w1 --pr https://github.com/acme/widgets/pull/7
eq "a result carries the recorded round on one line" "=== RESULT ===
session=task_w1
pr=https://github.com/acme/widgets/pull/7
review_round=$ROUND
=== END RESULT ===" "$OUT"
eq "  ... exit 0" 0 "$RC"
link 2 task_w1 --dispatched-by coord-c
result --session task_w1
eq "  ... before a warning line" "=== RESULT ===
session=task_w1
review_round=$ROUND
warning=link-failed dispatched_by=coord-c
=== END RESULT ===" "$OUT"
LINE=$(printf '%s\n' "$OUT" | sed -n 's/^review_round=//p')
printf '%s' "$LINE" > "$T/carried.json"
eq "  ... and the carried round is one the land step reads as ok" ok \
    "$(bash "$HERE/panel-evidence.sh" --round "$T/carried.json" | jq -r .status)"
# A round whose reviewers were looked up: the store keeps the machine, the
# agent session and why a reviewer ran elsewhere, and the block, which can be
# read outside the machine, has none of the three.
worker task_w6
printf '%s' "$ROUND" | jq '.seats[0] += {agent: "agent01", check: {result: "seen", model: "claude-sonnet-5-6", session: "session-one", host: "machine-one",
        first: "t1", last: "t2", bytes: 9, sha256: ("a" * 64), names_head: true, checked_at: "t3"}}
    | .seats[1] += {agent: "agent02", elsewhere: "ran on machine-two", check: {result: "unchecked", why: "elsewhere: ran on machine-two", host: "machine-one", checked_at: "t3"}}' > "$T/seen.json"
koto context add task_w6 review_round.json --from-file "$T/seen.json" > /dev/null 2>&1
result --session task_w6
LINE=$(printf '%s\n' "$OUT" | sed -n 's/^review_round=//p')
eq "a checked round's block keeps the seat's agent, model and digest" "agent01 seen claude-sonnet-5-6 64" \
    "$(printf '%s' "$LINE" | jq -r '.seats[0] | "\(.agent) \(.check.result) \(.check.model) \(.check.sha256 | length)"')"
eq "  ... says of the other that it ran elsewhere, and no more" "{\"result\":\"unchecked\",\"why\":\"ran elsewhere, by the worker's word\",\"checked_at\":\"t3\"} false" \
    "$(printf '%s' "$LINE" | jq -r '.seats[1] | "\(.check | tojson) \(has("elsewhere"))"')"
case "$OUT" in *machine-one*|*machine-two*|*session-one*) fail "  ... and names no machine and no agent session" "$OUT" ;; *) pass "  ... and names no machine and no agent session" ;; esac
# The source accounts the session recorded (as misbehavior.sh answer records
# them): one source_account= line each, oldest first, with the digest of the
# recorded account, after any warning; a source ask, another judgment and a
# malformed finding id give none.
judge() { # judge <session> <what> <reason>: a judgment as the session's own; prints its id
    CLAUDE_CODE_SESSION_ID=harness-test-1 koto decisions record "$1" --kind judgment --outcome settled --by session \
        --subject "what=$2" --reason "$3" 2>/dev/null | jq -r '.id // empty'
}
dig() { printf '%s' "$1" | { if command -v sha256sum >/dev/null 2>&1; then sha256sum; else shasum -a 256; fi; } | cut -d' ' -f1; }
F1=0123456789abcdef F2=fedcba9876543210
A1='{"ask":"sha256:1111111111111111111111111111111111111111111111111111111111111111","finding":"0123456789abcdef","source":"brief","text":"the brief line"}'
A2='{"ask":"sha256:2222222222222222222222222222222222222222222222222222222222222222","finding":"fedcba9876543210","source":"none","text":"none named"}'
judge task_w2 "source ask $F1" '{"ask":"x"}' > /dev/null
I1=$(judge task_w2 "source account $F1" "$A1")
judge task_w2 "a judgment of another kind" "no account" > /dev/null
judge task_w2 "source account 0123" "$A1" > /dev/null
I2=$(judge task_w2 "source account $F2" "$A2")
[[ $I1 =~ ^[0-9]{12}$ ]] && [[ $I2 =~ ^[0-9]{12}$ ]] && pass "two source accounts recorded in the worker's session" \
    || fail "two source accounts recorded in the worker's session" "[$I1] [$I2]"
result --session task_w2 --pr https://github.com/acme/widgets/pull/7
eq "a result carries one source_account= line per recorded account, nothing for the rest" "=== RESULT ===
session=task_w2
pr=https://github.com/acme/widgets/pull/7
source_account=$F1 $I1 sha256:$(dig "$A1")
source_account=$F2 $I2 sha256:$(dig "$A2")
=== END RESULT ===" "$OUT"
eq "  ... exit 0" 0 "$RC"
result --session task_w1
eq "  ... and a session with no account carries none" 0 "$(printf '%s\n' "$OUT" | grep -c '^source_account=')"
worker task_w4
printf 'not json\n' > "$T/bad"
koto context add task_w4 review_round.json --from-file "$T/bad" > /dev/null 2>&1
result --session task_w4
eq "a round that isn't JSON: exit 2, nothing printed" "2 " "$RC $OUT"
result --session task_nosuch
eq "a session that isn't here: exit 2, nothing printed" "2 " "$RC $OUT"
result --pr https://github.com/acme/widgets/pull/7
eq "no --session: usage" "64 " "$RC $OUT"
result --session task_w1 --pr "acme/widgets#7"
eq "a --pr that isn't an https URL: usage" "64 " "$RC $OUT"

echo "== a manager's report lines: --unit, --open, --worker =="
# A manager reporting to its director names each unit it finished, each open
# lane pull request and each worker pull request it sends up ready; the
# director's alignment reader reads these lines from the block. A session of
# its own, with no round and no warning, so the block is only these lines.
worker task_w5
result --session task_w5 --unit 'plugin-loader done acme/widgets#12' --unit 'cache-split reopened acme/cache#3'
eq "--unit: one unit= line each, in order" "=== RESULT ===
session=task_w5
unit=plugin-loader done acme/widgets#12
unit=cache-split reopened acme/cache#3
=== END RESULT ===" "$OUT"
eq "  ... exit 0" 0 "$RC"
result --session task_w5 --open acme/widgets#13 --open acme/cache#4
eq "--open: one open= line each" "=== RESULT ===
session=task_w5
open=acme/widgets#13
open=acme/cache#4
=== END RESULT ===" "$OUT"
result --session task_w5 --worker acme/widgets#14
eq "--worker: one worker= line" "=== RESULT ===
session=task_w5
worker=acme/widgets#14
=== END RESULT ===" "$OUT"
result --session task_w5 --pr https://github.com/acme/widgets/pull/7 --worker acme/widgets#14 --open acme/widgets#13 \
    --unit 'old-thing dropped acme/widgets#11'
eq "all three with a --pr: pr=, then unit=, open=, worker=" "=== RESULT ===
session=task_w5
pr=https://github.com/acme/widgets/pull/7
unit=old-thing dropped acme/widgets#11
open=acme/widgets#13
worker=acme/widgets#14
=== END RESULT ===" "$OUT"
for v in 'plugin-loader finished acme/widgets#12' 'plugin-loader acme/widgets#12' '-bad done acme/widgets#12' \
         'plugin-loader done acme/widgets#0' 'plugin-loader done acme/widgets#12 ' 'plugin-loader done https://github.com/acme/widgets/pull/12'; do
    result --session task_w5 --unit "$v"
    eq "a malformed --unit is refused, nothing printed: [$v]" "64 " "$RC $OUT"
done
for f in --open --worker; do
    for v in https://github.com/acme/widgets/pull/13 'acme#13' acme/widgets 'acme/widgets#14x' 'acme/widgets#0'; do
        result --session task_w5 "$f" "$v"
        eq "a malformed $f is refused, nothing printed: [$v]" "64 " "$RC $OUT"
    done
    result --session task_w5 "$f"
    eq "$f with no value: usage" "64 " "$RC $OUT"
done
result --session task_w5 --unit
eq "--unit with no value: usage" "64 " "$RC $OUT"

echo; echo "render-result engine: $PASS passed, $FAIL failed"; [ "$FAIL" -eq 0 ]
