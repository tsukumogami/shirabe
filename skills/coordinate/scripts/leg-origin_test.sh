#!/usr/bin/env bash
# leg-origin_test.sh -- leg-origin.sh against a stand-in for koto's context
# and request store.
#
# Covered: a dispatched worker that binds and promotes under the kept id
# (confirmed); a leg bound on the worker's behalf, where bound_by isn't
# compared (confirmed with a matching promoter, whatever the binder reads);
# a session other than the worker that attaches first and promotes
# (id_differs); a second session driving the worker's bound session to its
# terminal (id_differs, the binder still the worker); a worker resumed under
# a new harness id (id_differs); koto's different_driver mark with matching
# ids; a promoter or self-attach binder stamp reading unknown
# (stamp_unknown); no promoter stamp, or no binder stamp on a self-attached
# leg (stamp_missing); a key with no identity or an off-pattern one
# (unchecked, whatever koto stamped); a hand-opened leg's key, with no
# identity, whose holding
# keeps the worker's (shirabe#3091): confirmed for that worker's result,
# id_differs for another session's, stamp_missing without stamps, and
# unchecked for every holding that isn't taken (none, another leg's, not
# dispatched, no valid id, a key naming no topic) and for a key
# dispatch-worker.sh wrote without an id; a key's own id is never
# replaced by the holding's; exit 2 for a holding that can't be read, a
# missing key, a key that
# isn't an object, a request koto can't read or doesn't hold, a leg the
# request lacks, and malformed arguments; --gate's exit mapping (0, 3, 4, 2)
# with the line unchanged; the wording (only "not confirmed as the
# delegate's" or "origin unchecked", never an accusing word); and no
# harness id on stdout or stderr.
#
# Usage: bash skills/coordinate/scripts/leg-origin_test.sh
# Exit codes: 0 all pass; 1 a failure. Needs jq. bash 3.2.
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
S="$HERE/leg-origin.sh"

command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH"

T=$(mktemp -d "${TMPDIR:-/tmp}/leg-origin-test.XXXXXX") || exit 1
T=$(cd -P "$T" && pwd -P) || exit 1
ktg_on_exit 'case "$T" in */leg-origin-test.*) rm -rf "$T" ;; esac'

PASS=0
FAIL=0
ok()  { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }
eq()  { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "want [$2], got [$3]"; fi; }

BIN="$T/bin"
mkdir -p "$BIN"
export ST="$T/state"

# A key with slashes is a file under directories. A request marked
# <request>.gone is one this host's store doesn't hold (koto's exit 2); one
# marked <request>.fail is a koto that fails (exit 1).
cat >"$BIN/koto" <<'EOF'
#!/usr/bin/env bash
case "$1 $2" in
    "context get") [ -f "$ST/ctx/$4" ] || exit 1; cat "$ST/ctx/$4" ;;
    "context list")
        [ -f "$ST/list.fail" ] && exit 1
        p=""; [ "${4-}" = --prefix ] && p=$5
        (cd "$ST/ctx" && find . -type f | sed 's#^\./##') | awk -v p="$p" 'index($0, p) == 1' | jq -R . | jq -sc . ;;
    "request get")
        [ -f "$ST/req/$3.gone" ] && exit 2
        [ -f "$ST/req/$3.fail" ] && exit 1
        [ -f "$ST/req/$3.json" ] || exit 1; cat "$ST/req/$3.json" ;;
    *) exit 64 ;;
esac
EOF
chmod +x "$BIN/koto"
export PATH="$BIN:$PATH"

# state-holding.sh: `--read --topic <t>` prints $ST/rows/<t>.json, exits 1
# with no such row, and 2 when $ST/rows.fail exists. Each call is logged.
cat >"$BIN/state-holding.sh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$ST/holding.log"
[ -f "$ST/rows.fail" ] && exit 2
t=""
while [ $# -gt 0 ]; do
    case "$1" in --topic) t=$2; shift 2 ;; *) shift ;; esac
done
[ -f "$ST/rows/$t.json" ] || exit 1
cat "$ST/rows/$t.json"
EOF
export DC_RECORD_HOLDING="$BIN/state-holding.sh"

# Synthetic hex ids, never UUID-shaped.
W=a1b2c3d4e5f60718      # the dispatched worker, as the key keeps it
O=0f1e2d3c4b5a6978      # another session
N=9a8b7c6d5e4f3021      # the worker resumed under a new harness id

reset() {
    rm -rf "$ST"
    mkdir -p "$ST/ctx/legs/req_a" "$ST/req" "$ST/rows"
}
# holding <session id> [<jq edit>]: alpha's holding on req_a:work-on, its
# kept identity naming the session id.
holding() {
    jq -cn --arg h "$1" '{worker:"alpha",dispatch_status:"dispatched",return_path:"leg req_a:work-on",
        identity:{session_id:$h,dispatch_id:"disp-7"}}' | jq -c "${2:-.}" >"$ST/rows/alpha.json"
}
# key [<harness_id>]: the leg key for req_a:work-on, with the id when given.
key() {
    if [ $# -ge 1 ]; then
        jq -cn --arg h "$1" '{request:"req_a",leg:"work-on",state:"open",topic:"alpha",harness_id:$h,dispatch_id:"disp-7"}'
    else
        jq -cn '{request:"req_a",leg:"work-on",state:"open",topic:"alpha"}'
    fi >"$ST/ctx/legs/req_a/work-on"
}
stamp() { jq -cn --arg h "$1" '{harness_id:$h, anchor:("anchor-" + $h), label:"observed"}'; }
# leg <json fields>: req_a's work-on leg, resolved and promoted, plus the fields.
leg() {
    jq -cn --argjson f "$1" '{request_id:"req_a", legs:{"work-on":({name:"work-on", disposition:"resolved", result_source:"promoted", result:{status:"success"}} + $f)}}' \
        >"$ST/req/req_a.json"
}
run() { OUT=$(bash "$S" coord req_a:work-on "$@" 2>"$T/err"); RC=$?; ERR=$(cat "$T/err"); }

# case_of <title> <want line> <want gate rc>: run plain and --gate.
case_of() {
    run
    eq "$1: prints $2" "$2" "$OUT"
    eq "$1: exits 0 without --gate" 0 "$RC"
    run --gate
    eq "$1: --gate prints the same line" "$2" "$OUT"
    eq "$1: --gate exits $3" "$3" "$RC"
    case "$OUT" in
        origin=confirmed) ;;
        origin=unchecked) case "$ERR" in *"origin unchecked"*) ok "$1: says origin unchecked" ;; *) bad "$1: says origin unchecked" "$ERR" ;; esac ;;
        *) case "$ERR" in *"not confirmed as the delegate's"*) ok "$1: says not confirmed as the delegate's" ;; *) bad "$1: says not confirmed as the delegate's" "$ERR" ;; esac ;;
    esac
    if grep -qiE 'impostor|forged|spoofed|impersonat' <<<"$OUT
$ERR"; then
        bad "$1: no accusing word" "$ERR"
    else
        ok "$1: no accusing word"
    fi
    if grep -qE "$W|$O|$N|disp-7|[0-9a-f]{8,}" <<<"$OUT
$ERR"; then
        bad "$1: no id in the output" "$OUT / $ERR"
    else
        ok "$1: no id in the output"
    fi
}

echo "== confirmed =="
reset; key "$W"
leg "{\"attach\":\"self\",\"bound_by\":$(stamp $W),\"promoted_by\":$(stamp $W),\"different_driver\":false}"
case_of "a dispatched worker binds and promotes under the kept id" origin=confirmed 0

reset; key "$W"
leg "{\"bound_by\":$(stamp $O),\"promoted_by\":$(stamp $W)}"
case_of "a leg bound on the worker's behalf: bound_by not compared" origin=confirmed 0

reset; key "$W"
leg "{\"bound_by\":$(stamp unknown),\"promoted_by\":$(stamp $W)}"
case_of "on the worker's behalf, an unknown binder isn't compared either" origin=confirmed 0

reset; key "$W"
leg "{\"promoted_by\":$(stamp $W)}"
case_of "on the worker's behalf, a missing binder isn't compared" origin=confirmed 0

echo "== not confirmed =="
reset; key "$W"
leg "{\"attach\":\"self\",\"bound_by\":$(stamp $O),\"promoted_by\":$(stamp $O),\"different_driver\":false}"
case_of "another session attaches first and promotes" "origin=not_confirmed reason=id_differs" 4

reset; key "$W"
leg "{\"attach\":\"self\",\"bound_by\":$(stamp $W),\"promoted_by\":$(stamp $O),\"different_driver\":true}"
case_of "a second session drives the worker's bound session to its terminal" "origin=not_confirmed reason=id_differs" 4

reset; key "$W"
leg "{\"attach\":\"self\",\"bound_by\":$(stamp $N),\"promoted_by\":$(stamp $N),\"different_driver\":false}"
case_of "the worker resumed under a new harness id finishes" "origin=not_confirmed reason=id_differs" 4

reset; key "$W"
leg "{\"bound_by\":$(stamp $W),\"promoted_by\":$(stamp $O)}"
case_of "on the worker's behalf, a promoter other than the worker" "origin=not_confirmed reason=id_differs" 4

reset; key "$W"
leg "{\"attach\":\"self\",\"bound_by\":$(stamp $W),\"promoted_by\":$(stamp $W),\"different_driver\":true}"
case_of "koto marks a different driver" "origin=not_confirmed reason=different_driver" 4

reset; key "$W"
leg "{\"attach\":\"self\",\"bound_by\":$(stamp $W),\"promoted_by\":$(stamp unknown),\"different_driver\":true}"
case_of "the promoter stamp reads unknown" "origin=not_confirmed reason=stamp_unknown" 4

reset; key "$W"
leg "{\"promoted_by\":$(stamp unknown)}"
case_of "on the worker's behalf, the promoter stamp reads unknown" "origin=not_confirmed reason=stamp_unknown" 4

reset; key "$W"
leg "{\"attach\":\"self\",\"bound_by\":$(stamp unknown),\"promoted_by\":$(stamp $W),\"different_driver\":true}"
case_of "a self-attach binder stamp reads unknown" "origin=not_confirmed reason=stamp_unknown" 4

reset; key "$W"
leg "{\"attach\":\"self\",\"bound_by\":$(stamp $W)}"
case_of "no promoter stamp (an older koto)" "origin=not_confirmed reason=stamp_missing" 4

reset; key "$W"
leg "{}"
case_of "on the worker's behalf, no promoter stamp" "origin=not_confirmed reason=stamp_missing" 4

reset; key "$W"
leg "{\"attach\":\"self\",\"promoted_by\":$(stamp $W)}"
case_of "a self-attached leg with no binder stamp" "origin=not_confirmed reason=stamp_missing" 4

reset; key "$W"
leg "{\"attach\":\"self\",\"bound_by\":$(stamp $W),\"promoted_by\":{\"anchor\":\"x\"}}"
case_of "a promoter stamp with no harness id" "origin=not_confirmed reason=stamp_missing" 4

echo "== unchecked =="
reset; key
leg "{\"attach\":\"self\",\"bound_by\":$(stamp $W),\"promoted_by\":$(stamp $W),\"different_driver\":false}"
case_of "a key with no identity, even with matching stamps" origin=unchecked 3

reset; key
leg "{\"attach\":\"self\",\"bound_by\":$(stamp $O),\"promoted_by\":$(stamp $O)}"
case_of "a key with no identity and a stranger's stamps" origin=unchecked 3

reset; key
leg "{}"
case_of "a key with no identity and no stamps" origin=unchecked 3

reset; key "not an id;"
leg "{\"promoted_by\":$(stamp $W)}"
case_of "an off-pattern kept id counts as none" origin=unchecked 3

reset; key ""
leg "{\"promoted_by\":$(stamp $W)}"
case_of "an empty kept id counts as none" origin=unchecked 3

echo "== the holding's identity, for a key that kept none (shirabe#3091) =="
SELF_W="{\"attach\":\"self\",\"bound_by\":$(stamp $W),\"promoted_by\":$(stamp $W),\"different_driver\":false}"
SELF_O="{\"attach\":\"self\",\"bound_by\":$(stamp $O),\"promoted_by\":$(stamp $O),\"different_driver\":false}"
reset; key; holding "$W"; leg "$SELF_W"
case_of "hand-opened leg: the holding's worker wrote the result" origin=confirmed 0

reset; key; holding "$W"; leg "$SELF_O"
case_of "hand-opened leg: another session wrote the result" "origin=not_confirmed reason=id_differs" 4

reset; key; holding "$W"; leg "{\"attach\":\"self\",\"bound_by\":$(stamp $W),\"promoted_by\":$(stamp $O),\"different_driver\":true}"
case_of "hand-opened leg: another session drove the worker's run" "origin=not_confirmed reason=id_differs" 4

reset; key; holding "$W"; leg "{}"
case_of "hand-opened leg: koto stamped nothing" "origin=not_confirmed reason=stamp_missing" 4

reset; key "not an id;"; holding "$W"; leg "$SELF_W"
case_of "an off-pattern kept id counts as none, so the holding's is read" origin=confirmed 0

# dispatch-worker.sh wrote this key and kept no id in it: a superseded leg's
# replacement, or an identity write that never landed.
reset; holding "$W"; leg "$SELF_W"
jq -cn '{request:"req_a",leg:"work-on",state:"open",topic:"alpha",templates:["work-on.md"],inputs:{},opened:"2026-12-01T00:00:00Z"}' \
    >"$ST/ctx/legs/req_a/work-on"
case_of "a key dispatch-worker.sh left without an id" origin=unchecked 3
eq "a key dispatch-worker.sh left without an id: the holding isn't read" "" "$(cat "$ST/holding.log" 2>/dev/null)"

reset; key "$O"; holding "$W"; leg "$SELF_W"
case_of "the key's own id stands over the holding's" "origin=not_confirmed reason=id_differs" 4
eq "the key's own id: the holding isn't read" "" "$(cat "$ST/holding.log" 2>/dev/null)"

reset; key; holding "$W" '.return_path = "leg req_b:work-on"'; leg "$SELF_W"
case_of "a holding on another request" origin=unchecked 3

reset; key; holding "$W" '.return_path = "leg req_a:scope"'; leg "$SELF_W"
case_of "a holding on another leg of the request" origin=unchecked 3

reset; key; holding "$W" '.return_path = "message"'; leg "$SELF_W"
case_of "a holding that reports by message" origin=unchecked 3

for st in stranded dispatching dispatch-failed; do
    reset; key; holding "$W" ".dispatch_status = \"$st\""; leg "$SELF_W"
    case_of "a $st holding" origin=unchecked 3
done

reset; key; holding "$W" 'del(.identity)'; leg "$SELF_W"
case_of "a holding that keeps no identity" origin=unchecked 3

reset; key; holding "not an id;"; leg "$SELF_W"
case_of "a holding whose id is off-pattern" origin=unchecked 3

reset; holding "$W"; leg "$SELF_W"
jq -cn '{request:"req_a",leg:"work-on",state:"open"}' >"$ST/ctx/legs/req_a/work-on"
case_of "a key that names no topic" origin=unchecked 3

echo "== unreadable =="
# unreadable <title>: both modes exit 2 and print no origin line.
unreadable() {
    run
    eq "$1: exits 2" 2 "$RC"
    eq "$1: prints no origin line" "" "$OUT"
    run --gate
    eq "$1: --gate exits 2" 2 "$RC"
}
reset
leg "{\"promoted_by\":$(stamp $W)}"
unreadable "no leg key"

reset; printf '"a string"\n' >"$ST/ctx/legs/req_a/work-on"
leg "{\"promoted_by\":$(stamp $W)}"
unreadable "a leg key that isn't an object"

reset; key "$W"; touch "$ST/list.fail"
leg "{\"promoted_by\":$(stamp $W)}"
unreadable "koto can't list the session's keys"

reset; key "$W"; jq -cn '{request:"req_a",leg:"work-on",state:"open",harness_id:7}' >"$ST/ctx/legs/req_a/work-on"
leg "{\"promoted_by\":$(stamp $W)}"
unreadable "a kept id that isn't a string"

# None of these is taken for a hand-opened leg, whose holding would confirm.
reset; holding "$W"; leg "$SELF_W"
unreadable "no leg key, beside a holding that keeps the worker's id"

reset; holding "$W"; leg "$SELF_W"; printf '{"request":"req_a","topic":"alpha",' >"$ST/ctx/legs/req_a/work-on"
unreadable "a truncated leg key, beside a holding that keeps the worker's id"

reset; key; holding "$W"; leg "$SELF_W"; touch "$ST/list.fail"
unreadable "koto can't list the keys, beside a holding that keeps the worker's id"

reset; key; touch "$ST/rows.fail"
leg "{\"promoted_by\":$(stamp $W)}"
unreadable "the holding can't be read"

reset; key "$W"; touch "$ST/req/req_a.fail"
unreadable "koto can't read the request"

reset; key "$W"; touch "$ST/req/req_a.gone"
unreadable "this host's store doesn't hold the request"

reset; key "$W"; printf '{"request_id":"req_a","legs":{"scope":{"name":"scope"}}}\n' >"$ST/req/req_a.json"
unreadable "the request has no such leg"

reset; key "$W"; printf 'not json\n' >"$ST/req/req_a.json"
unreadable "koto prints something that isn't JSON"

echo "== usage =="
reset; key "$W"; leg "{\"promoted_by\":$(stamp $W)}"
bash "$S" coord 2>/dev/null; eq "one argument is refused" 2 "$?"
bash "$S" coord req_a 2>/dev/null; eq "a request without a leg is refused" 2 "$?"
bash "$S" coord 'req_a;x:work-on' 2>/dev/null; eq "a malformed request id is refused" 2 "$?"
bash "$S" coord 'req_a:work on' 2>/dev/null; eq "a malformed leg name is refused" 2 "$?"
bash "$S" 'co rd' req_a:work-on 2>/dev/null; eq "a malformed session is refused" 2 "$?"
bash "$S" coord req_a:work-on --other 2>/dev/null; eq "an unknown flag is refused" 2 "$?"
OUT=$(bash "$S" --gate coord req_a:work-on 2>/dev/null); eq "--gate may come first" origin=confirmed "$OUT"

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
