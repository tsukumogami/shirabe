#!/usr/bin/env bash
# held-plan_test.sh -- held-plan.sh keeps a held plan's entry in the record.
#
#   add writes plan/<owner>/<repo>/<n>.json in the fleet's record session,
#     prints nodes=<count> and exits 0; the same node twice leaves the count
#     unchanged and writes nothing; a node's head is --head, or read live
#   list prints one node= head= line per node in the order they were added
#   merge-ready: ready=yes when every node reads MERGED; ready=no and one
#     waiting= line per node that doesn't; an entry with no nodes, or none,
#     prints ready=no and a next= line
#   ensure writes an empty entry once and prints nodes=<count>
#   a write failure, a read failure and a failed gh read exit 2 with one
#     next= line
#   an owner, repository or number that fails held-lib.sh's grammar exits 2
#     with a next= line that names the part and never echoes the value
#   the fleet read from --session's fleet_id
#
# Usage: held-plan_test.sh
# Exit codes: 0 all pass, 1 a failure. Needs jq. bash 3.2.

set -uo pipefail
. "$(dirname "$0")/../../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(CDPATH='' cd "$(dirname "$0")" && pwd)
PLAN="$HERE/held-plan.sh"
. "$HERE/held-testlib.sh"

PASS=0
FAIL=0
ok() { PASS=$((PASS + 1)); printf 'PASS: %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL: %s\n      %s\n' "$1" "${2-}"; }
eq() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "want [$2], got [$3]"; fi; }

WORK=$(mktemp -d "${TMPDIR:-/tmp}/held-plan-test.XXXXXX") || exit 1
ktg_on_exit 'rm -rf "$WORK"'
BIN="$WORK/bin"
mkdir -p "$BIN"
held_koto_stub "$BIN"
export KST="$WORK/koto"
export GHS="$WORK/gh"
mkdir -p "$KST" "$GHS"
# gh stub: a pull request's head and state are files under $GHS; a missing
# one is a failed read. Every call is logged.
cat >"$BIN/gh" <<'STUB'
#!/usr/bin/env bash
echo "gh $*" >>"$GHS/log"
[ "$1 $2" = "pr view" ] || exit 1
f="$GHS/$(printf '%s' "$5" | tr '/' '_')_$3"
case "$7" in
    headRefName) [ -f "$f.head" ] || exit 1; cat "$f.head" ;;
    state) [ -f "$f.state" ] || exit 1; cat "$f.state" ;;
    *) exit 1 ;;
esac
STUB
chmod +x "$BIN/gh"
gh_pr() { # gh_pr <owner/repo> <n> <head> <state>
    local f="$GHS/$(printf '%s' "$1" | tr '/' '_')_$2"
    printf '%s\n' "$3" >"$f.head"
    printf '%s\n' "$4" >"$f.state"
}

FLEET=0123456789abcdef0123456789abcdef
KEYF="$KST/sessions/fleet-$FLEET/ctx/plan/acme/home/5.json"
run() { OUT=$(PATH="$BIN:$PATH" bash "$PLAN" "$@" </dev/null 2>/dev/null); RC=$?; }
adds() { grep -c '^add ' "$KST/ops" 2>/dev/null || echo 0; }

gh_pr acme/one 11 impl/topic-one OPEN
gh_pr acme/two 21 impl/topic-two OPEN

run add --pr 'acme/home#5' --node 'acme/one#11' --fleet "$FLEET"
eq "add: the first node, head read live" "0 nodes=1" "$RC $OUT"
eq "  ... the entry is the plan key's shape" '{"nodes":[{"head":"impl/topic-one","number":11,"repo":"acme/one"}],"number":5,"repo":"acme/home"}' "$(cat "$KEYF")"
N=$(adds)
run add --pr 'acme/home#5' --node 'acme/one#11' --fleet "$FLEET"
eq "add: the same node again leaves the count" "0 nodes=1" "$RC $OUT"
eq "  ... and writes nothing" "$N" "$(adds)"
run add --pr 'acme/home#5' --node 'acme/two#21' --head impl/topic-two --fleet "$FLEET"
eq "add: a second node with --head" "0 nodes=2" "$RC $OUT"
grep -q 'acme/two' "$GHS/log" && bad "  ... --head reads no head live" "$(cat "$GHS/log")" || ok "  ... --head reads no head live"

run list --pr 'acme/home#5' --fleet "$FLEET"
eq "list: one line per node, in the order added" "0 node=acme/one#11 head=impl/topic-one
node=acme/two#21 head=impl/topic-two" "$RC $OUT"

run merge-ready --pr 'acme/home#5' --fleet "$FLEET"
eq "merge-ready: both open" "0 ready=no
waiting=acme/one#11
waiting=acme/two#21" "$RC $OUT"
gh_pr acme/one 11 impl/topic-one MERGED
run merge-ready --pr 'acme/home#5' --fleet "$FLEET"
eq "merge-ready: one merged, one waiting" "0 ready=no
waiting=acme/two#21" "$RC $OUT"
gh_pr acme/two 21 impl/topic-two MERGED
run merge-ready --pr 'acme/home#5' --fleet "$FLEET"
eq "merge-ready: every node merged" "0 ready=yes" "$RC $OUT"

run merge-ready --pr 'acme/home#6' --fleet "$FLEET"
eq "merge-ready: no entry is ready=no" "0 ready=no" "$RC $(sed -n 1p <<<"$OUT")"
case "$(sed -n 2p <<<"$OUT")" in "next=no node pull request is recorded"*) ok "  ... with a next= line" ;; *) bad "  ... with a next= line" "$OUT" ;; esac
run ensure --pr 'acme/home#6' --fleet "$FLEET"
eq "ensure: an empty entry" "0 nodes=0" "$RC $OUT"
N=$(adds)
run ensure --pr 'acme/home#6' --fleet "$FLEET"
eq "ensure again: nothing written" "0 nodes=0 $N" "$RC $OUT $(adds)"
run merge-ready --pr 'acme/home#6' --fleet "$FLEET"
eq "merge-ready: an entry with no nodes is ready=no" "ready=no" "$(sed -n 1p <<<"$OUT")"
eq "  ... and one next= line" 1 "$(grep -c '^next=' <<<"$OUT")"
run list --pr 'acme/home#7' --fleet "$FLEET"
eq "list: no entry prints nothing" "0 " "$RC $OUT"

held_seed execute-demo fleet_id "$FLEET"
run list --pr 'acme/home#5' --session execute-demo
eq "the fleet read from --session" 2 "$(grep -c '^node=' <<<"$OUT")"

rm -f "$GHS/acme_two_21.state"
run merge-ready --pr 'acme/home#5' --fleet "$FLEET"
eq "merge-ready: a failed read exits 2" 2 "$RC"
eq "  ... with exactly one next= line and nothing else" "1 1" "$(grep -c '^next=' <<<"$OUT") $(printf '%s\n' "$OUT" | wc -l | tr -d ' ')"
run add --pr 'acme/home#5' --node 'acme/three#31' --fleet "$FLEET"
eq "add: a head that can't be read exits 2" 2 "$RC"
eq "  ... with one next= line" 1 "$(grep -c '^next=' <<<"$OUT")"

# A stored entry that isn't the plan shape is a read failure.
held_seed "fleet-$FLEET" plan/acme/home/8.json '{"repo":"acme/home","number":8}'
run list --pr 'acme/home#8' --fleet "$FLEET"
eq "list: a malformed entry exits 2" 2 "$RC"
grep -q '^next=' <<<"$OUT" && ok "  ... with a next= line" || bad "  ... with a next= line" "$OUT"

printf '#!/usr/bin/env bash\ncase "$1 $2" in "context add") exit 1 ;; esac\nexec "%s/koto.real" "$@"\n' "$BIN" >"$WORK/koto.fail"
mv "$BIN/koto" "$BIN/koto.real"; cp "$WORK/koto.fail" "$BIN/koto"; chmod +x "$BIN/koto"
run add --pr 'acme/home#5' --node 'acme/two#22' --head impl/topic-two --fleet "$FLEET"
eq "add: a write failure exits 2" 2 "$RC"
grep -q '^next=' <<<"$OUT" && ok "  ... with a next= line" || bad "  ... with a next= line" "$OUT"
mv "$BIN/koto.real" "$BIN/koto"

# Grammar refusals: exit 2, a next= line, and the value never echoed.
grammar() { # grammar <label> <value-to-look-for> <args...>
    local label="$1" val="$2"
    shift 2
    : >"$GHS/log"
    run "$@"
    if [ "$RC" -eq 2 ] && grep -q '^next=' <<<"$OUT" && ! grep -qF -- "$val" <<<"$OUT" && [ ! -s "$GHS/log" ]; then
        ok "grammar: $label refused, value not echoed, no gh call"
    else
        bad "grammar: $label" "rc=$RC out=[$OUT]"
    fi
}
grammar "an owner with a space" 'ev il' add --pr 'ev il/home#5' --node 'acme/one#11' --fleet "$FLEET"
grammar "a repository of .." '..#' list --pr 'acme/..#5' --fleet "$FLEET"
grammar "a number with a leading zero" '#05' list --pr 'acme/home#05' --fleet "$FLEET"
grammar "a node number that isn't one" 'one#x1' add --pr 'acme/home#5' --node 'acme/one#x1' --fleet "$FLEET"
grammar "a title-like value" 'Fix the thing' merge-ready --pr 'Fix the thing' --fleet "$FLEET"

run frobnicate --pr 'acme/home#5' --fleet "$FLEET"
eq "an unknown subcommand is a usage error" 64 "$RC"
run add --pr 'acme/home#5' --fleet "$FLEET"
eq "add without --node is a usage error" 64 "$RC"

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
