#!/usr/bin/env bash
# held-adopt_test.sh -- the one-time adoption of a pre-record pull request.
#
#   a live PR on the head, by this login, not a fork, whose marker names the
#     session's run_id: adopted=<url>, written to the record as held, and
#     held_adopted recorded
#   a foreign id, another author, a fork, a malformed marker, no marker:
#     adopted=none and no record key written
#   a second call: adopted=none with no gh call
#   a session with no run_id: adopted=none
#   an adopted coordination PR: its old index is parsed once and the node
#     pull requests (repo, number, head branch) go into the plan entry
#   a failed gh read: exit 2 with next=, held_adopted not recorded
#
# Usage: held-adopt_test.sh
# Exit codes: 0 all pass, 1 a failure. Needs jq. bash 3.2.

set -uo pipefail
. "$(dirname "$0")/../../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(CDPATH='' cd "$(dirname "$0")" && pwd)
ADOPT="$HERE/held-adopt.sh"
. "$HERE/held-testlib.sh"

PASS=0
FAIL=0
ok() { PASS=$((PASS + 1)); printf 'PASS: %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL: %s\n      %s\n' "$1" "${2-}"; }
eq() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "want [$2], got [$3]"; fi; }

command -v jq >/dev/null 2>&1 || { echo "FAIL: jq is required" >&2; exit 1; }

WORK=$(mktemp -d "${TMPDIR:-/tmp}/held-adopt-test.XXXXXX") || exit 1
ktg_on_exit 'rm -rf "$WORK"'
BIN="$WORK/bin"
mkdir -p "$BIN"
held_koto_stub "$BIN"
cat >"$BIN/gh" <<'STUB'
#!/usr/bin/env bash
fix="${GH_FIX:?}"
printf '%s\n' "$*" >>"$fix/calls.log"
case "$1 ${2:-}" in
    "api user") echo '{"login":"octo"}' ;;
    "pr list") [ -f "$fix/list.rc" ] && exit 1; cat "$fix/list.out" ;;
    "pr view") printf '{"headRefName":"impl/t-%s"}\n' "$3" ;;
    *) exit 1 ;;
esac
STUB
chmod +x "$BIN/gh"

FLEET=0123456789abcdef0123456789abcdef
RUN=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
OTHER=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
S=execute-demo

new_case() {
    CASE="$WORK/$1"
    mkdir -p "$CASE"; : >"$CASE/calls.log"
    export KST="$CASE/koto"
    mkdir -p "$KST"
    held_seed "$S" fleet_id "$FLEET"
    held_seed "$S" run_id "$RUN"
}
list() { # list <body> [jq-filter]
    jq -nc --arg b "$1" '[{number: 7, url: "https://github.com/o/r/pull/7", isCrossRepository: false,
        author: {login: "octo"}, headRefName: "impl/t", body: $b}]' \
        | jq -c "map(${2:-.})" >"$CASE/list.out"
}
run() { OUT=$(GH_FIX="$CASE" PATH="$BIN:$PATH" bash "$ADOPT" --repo o/r --head impl/t --session "$S" </dev/null 2>/dev/null); RC=$?; }
REC() { printf '%s' "$KST/sessions/fleet-$FLEET/ctx/$1"; }

new_case mine; list "Implements the plan.
<!-- shirabe-run: $RUN -->"
run
eq "own marker: adopted=<url>" "0 adopted=https://github.com/o/r/pull/7" "$RC $OUT"
eq "the adopted PR is in the record as held" '{"branch":"impl/t","issue":null,"number":7,"plan":null,"repo":"o/r","state":"held"}' "$(cat "$(REC held/o/r/7.json)" 2>/dev/null)"
eq "held_adopted is recorded" "https://github.com/o/r/pull/7" "$(cat "$KST/sessions/$S/ctx/held_adopted" 2>/dev/null)"
: >"$CASE/calls.log"
run
[ "$RC" -eq 0 ] && [ "$OUT" = adopted=none ] && [ ! -s "$CASE/calls.log" ] \
    && ok "a second call prints adopted=none with no gh call" || bad "second call" "rc=$RC [$OUT] $(cat "$CASE/calls.log")"

refused() { # refused <label> <body> [jq-filter]
    new_case "r-$PASS-$FAIL"; list "$2" "${3-}"
    run
    if [ "$RC" -eq 0 ] && [ "$OUT" = adopted=none ] && [ ! -e "$(REC held/o/r/7.json)" ]; then
        ok "$1: adopted=none, no record key"
    else
        bad "$1" "rc=$RC [$OUT]"
    fi
}
refused "a foreign id" "Body.
<!-- shirabe-run: $OTHER -->"
refused "another author" "Body.
<!-- shirabe-run: $RUN -->" '.author.login = "mallory"'
refused "a fork" "Body.
<!-- shirabe-run: $RUN -->" '.isCrossRepository = true'
refused "a malformed marker" "Body.
<!-- shirabe-run: not-an-id -->"
refused "two markers naming two runs" "Body.
<!-- shirabe-run: $RUN -->
<!-- shirabe-run: $OTHER -->"
refused "no marker" "Body."

new_case no-run; list "Body.
<!-- shirabe-run: $RUN -->"; rm -f "$KST/sessions/$S/ctx/run_id"
run
eq "a session with no run_id adopts nothing" "0 adopted=none" "$RC $OUT"

new_case coord; list "Coordination for t.

---

> This is a **coordination PR** for a coordinated effort. It is docs-only and
> merges **last**, once every indexed PR has merged and finalization is complete.
> See \`references/coordination-strategy.md\`.

store=github
run=$RUN

## PR Index

- pr-a | o/a:docs/plans/PLAN-t.md#4 | open | head=0123456789abcdef0123456789abcdef01234567
- pr-b | o/b:docs/plans/PLAN-t.md#9 | merged | head=0123456789abcdef0123456789abcdef01234567

<!-- shirabe-run: $RUN -->"
run
eq "a coordination PR is adopted" "0 adopted=https://github.com/o/r/pull/7" "$RC $OUT"
eq "its index's nodes go into the plan entry" '{"nodes":[{"head":"impl/t-4","number":4,"repo":"o/a"},{"head":"impl/t-9","number":9,"repo":"o/b"}],"number":7,"repo":"o/r"}' \
    "$(cat "$(REC plan/o/r/7.json)" 2>/dev/null)"

new_case list-fails; list "x"; echo 1 >"$CASE/list.rc"
run
[ "$RC" -eq 2 ] && grep -q '^next=' <<<"$OUT" && [ ! -e "$KST/sessions/$S/ctx/held_adopted" ] \
    && ok "a failed gh read exits 2 with next=, held_adopted not recorded" || bad "failed read" "rc=$RC [$OUT]"

# --here: the repository from origin, the head from the checked-out branch.
new_case here; list "Body.
<!-- shirabe-run: $RUN -->"
git init -q -b impl/t "$CASE/repo" && git -C "$CASE/repo" remote add origin https://github.com/o/r.git
OUT=$(cd "$CASE/repo" && GH_FIX="$CASE" PATH="$BIN:$PATH" bash "$ADOPT" --here --session "$S" </dev/null 2>/dev/null); RC=$?
eq "--here reads o/r and impl/t from the checkout and adopts" "0 adopted=https://github.com/o/r/pull/7" "$RC $OUT"
new_case here-local; list "x"
git init -q -b impl/t "$CASE/repo" && git -C "$CASE/repo" remote add origin /some/local/path
OUT=$(cd "$CASE/repo" && GH_FIX="$CASE" PATH="$BIN:$PATH" bash "$ADOPT" --here --session "$S" </dev/null 2>/dev/null); RC=$?
[ "$RC" -eq 0 ] && [ "$OUT" = adopted=none ] && [ ! -s "$CASE/calls.log" ] && [ ! -e "$KST/sessions/$S/ctx/held_adopted" ] \
    && ok "--here with an origin that isn't github.com: adopted=none, nothing recorded, no gh call" || bad "--here local" "rc=$RC [$OUT]"

for a in "--repo o/r --head impl/t" "--here --repo o/r --session $S" "--repo o --head impl/t --session $S" "--repo o/r --head a..b --session $S"; do
    # shellcheck disable=SC2086
    OUT=$(PATH="$BIN:$PATH" bash "$ADOPT" $a </dev/null 2>/dev/null); RC=$?
    eq "usage: $a" 64 "$RC"
done

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
