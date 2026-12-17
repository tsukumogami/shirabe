#!/usr/bin/env bash
# owned-pr_test.sh -- owned-pr.sh is a wrapper over held/held-own.sh.
# Part of the execute skill
#
# For every fixture below, owned-pr.sh's stdout and exit code are the same as
# held-own.sh's on the same fixture and the same --repo, --head, --state and
# --base: the login-and-branch cases, every --state, the read failures, and
# the setting on and off. --run-id and --take-over are accepted and change
# nothing: no body is requested from gh and no pull request is ever edited.
# Usage errors exit 64 with no gh call.
#
# Usage: owned-pr_test.sh
# Exit codes: 0 all pass, 1 a failure (or jq missing)

set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)
OWNED="$SCRIPT_DIR/owned-pr.sh"
OWN="$SCRIPT_DIR/held/held-own.sh"
. "$SCRIPT_DIR/held/held-testlib.sh"

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL: $*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

command -v jq >/dev/null 2>&1 || { echo "FAIL: jq is required" >&2; exit 1; }

WORK=$(mktemp -d "${TMPDIR:-/tmp}/owned-pr-test.XXXXXX") || exit 1
ktg_on_exit 'rm -rf "$WORK"'
BIN="$WORK/bin"
mkdir -p "$BIN" "$WORK/cases"
held_koto_stub "$BIN"

cat >"$BIN/gh" <<'STUB'
#!/usr/bin/env bash
fix="${GH_FIX:?}"
printf '%s\n' "$*" >> "$fix/calls.log"
key=unknown
case "$1 ${2:-}" in
    "api user") key=user ;;
    "api repos/"*) key=repo ;;
    "pr list") key=list ;;
esac
[ -f "$fix/$key.out" ] || [ -f "$fix/$key.rc" ] || { echo "gh stub: no fixture for [$key]" >&2; exit 1; }
[ -f "$fix/$key.out" ] && cat "$fix/$key.out"
rc=0; [ -f "$fix/$key.rc" ] && rc=$(cat "$fix/$key.rc")
exit "$rc"
STUB
chmod +x "$BIN/gh"

ME=octo
MINE=0123456789abcdef0123456789abcdef
OTHER=fedcba9876543210fedcba9876543210

pr() {
    local n="$1" st="$2" f obj
    shift 2
    obj=$(jq -nc --argjson n "$n" --arg st "$st" --arg me "$ME" '{
        number: $n, url: ("https://github.com/o/r/pull/" + ($n | tostring)), state: $st,
        isCrossRepository: false, author: {login: $me},
        baseRefName: "main", headRefName: "feat/x", body: ""}')
    for f in "$@"; do obj=$(jq -c "$f" <<<"$obj"); done
    printf '%s' "$obj"
}

FIXTURES=""
fixture() { # fixture <name> <setting> <gh-failure|-> <pr-json>...
    local name="$1" d="$WORK/cases/$1" items="" p
    mkdir -p "$d"
    printf '%s' "$2" >"$d/setting"
    printf '{"login":"%s"}\n' "$ME" >"$d/user.out"
    echo '{"default_branch":"main"}' >"$d/repo.out"
    [ "$3" = - ] || { rm -f "$d/$3.out"; echo 1 >"$d/$3.rc"; }
    shift 3
    for p in "$@"; do items="${items:+$items,}$p"; done
    printf '[%s]\n' "$items" >"$d/list.out"
    FIXTURES="$FIXTURES $name"
}

MARK_FOREIGN='.body = "Text.\n<!-- shirabe-run: '"$OTHER"' -->"'
MARK_MINE='.body = "Text.\n<!-- shirabe-run: '"$MINE"' -->"'

fixture one off - "$(pr 7 OPEN)"
fixture none off -
fixture fork off - "$(pr 7 OPEN '.isCrossRepository = true')"
fixture other-author off - "$(pr 7 OPEN '.author.login = "mallory"')"
fixture wrong-base off - "$(pr 7 OPEN '.baseRefName = "dev"')"
fixture closed off - "$(pr 7 CLOSED)"
fixture merged off - "$(pr 7 MERGED)"
fixture two off - "$(pr 7 OPEN)" "$(pr 8 OPEN)"
fixture closed-open off - "$(pr 7 CLOSED)" "$(pr 8 OPEN)"
fixture merged-open off - "$(pr 7 MERGED)" "$(pr 8 OPEN)"
fixture marker-foreign off - "$(pr 7 OPEN "$MARK_FOREIGN")"
fixture marker-mine off - "$(pr 7 OPEN "$MARK_MINE")"
fixture marker-two-runs off - "$(pr 7 OPEN "$MARK_MINE")" "$(pr 8 OPEN "$MARK_FOREIGN")"
fixture list-fails off list "$(pr 7 OPEN)"
fixture user-fails off user "$(pr 7 OPEN)"
fixture on-cant-tell on - "$(pr 7 OPEN)"
fixture on-other on - "$(pr 7 OPEN '.author.login = "mallory"')"

# both <fixture> <owned-pr extra args...> -- run held-own.sh on the four
# forwarded flags and owned-pr.sh on them plus the extras; compare.
both() {
    local name="$1" d="$WORK/cases/$1" st oo orc ho hrc
    shift
    for st in open all open-else-merged; do
        : >"$d/calls.log"
        export KST="$d/koto"
        ho=$(GH_FIX="$d" SHIRABE_HELD_PR="$(cat "$d/setting")" PATH="$BIN:$PATH" \
            bash "$OWN" --repo o/r --head feat/x --state "$st" --base main </dev/null 2>/dev/null)
        hrc=$?
        oo=$(GH_FIX="$d" SHIRABE_HELD_PR="$(cat "$d/setting")" PATH="$BIN:$PATH" \
            bash "$OWNED" --repo o/r --head feat/x --state "$st" --base main "$@" </dev/null 2>/dev/null)
        orc=$?
        if [ "$oo" = "$ho" ] && [ "$orc" -eq "$hrc" ]; then
            pass "$name --state $st${1:+ $*}: owned-pr.sh matches held-own.sh (rc=$hrc)"
        else
            fail "$name --state $st${1:+ $*}: owned-pr.sh rc=$orc [$oo], held-own.sh rc=$hrc [$ho]"
        fi
        if grep -q 'body' "$d/calls.log" || grep -Eq '^pr (edit|ready|close|merge|comment)' "$d/calls.log"; then
            fail "$name --state $st: a body was requested or a pull request written: $(cat "$d/calls.log")"
        fi
    done
}

for f in $FIXTURES; do
    both "$f"
    both "$f" --run-id "$MINE"
    both "$f" --run-id "$MINE" --take-over
done

# Usage errors exit 64 with no gh call.
usage() {
    local label="$1" d="$WORK/cases/usage" out rc
    shift
    mkdir -p "$d"; : >"$d/calls.log"
    out=$(GH_FIX="$d" PATH="$BIN:$PATH" bash "$OWNED" "$@" </dev/null 2>/dev/null); rc=$?
    if [ "$rc" -eq 64 ] && [ -z "$out" ] && [ ! -s "$d/calls.log" ]; then pass "usage: $label"; else fail "usage: $label rc=$rc [$out]"; fi
}
usage "no --state" --repo o/r --head feat/x
usage "an unknown flag" --repo o/r --head feat/x --state open --nope
usage "--run-id twice" --repo o/r --head feat/x --state open --run-id "$MINE" --run-id "$MINE"
usage "--take-over twice" --repo o/r --head feat/x --state open --take-over --take-over
usage "a bad head, refused by held-own.sh" --repo o/r --head ../x --state open

echo ""
echo "owned-pr_test: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
