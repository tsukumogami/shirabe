#!/usr/bin/env bash
# held-own_test.sh -- the record-based ownership lookup, held-own.sh.
#
# Drives held-own.sh through a gh stand-in that serves per-case fixtures and
# logs every call, and a file-backed koto stand-in holding the fleet record
# (held-testlib.sh). No case touches GitHub or a real koto store.
#
# Setting off, no record (the login-and-branch match, no marker):
#   one owned PR                                  its URL, exit 0
#   none / fork / other author / wrong base /
#     wrong head / closed or merged under open    empty, exit 0
#   two owned PRs                                 exit 3, a next= line
#   --state all and --state open-else-merged      the survivor sets
#                                                 owned-pr_test.sh expected,
#                                                 minus every marker case
#   a body carrying a foreign shirabe-run line    still returned: no body is
#                                                 requested or read
# The record:
#   an entry on the branch is returned; a login PR beside it isn't
#   an entry whose live PR fails a check (fork, base, state) prints nothing
#   a withdrawn or released entry is not the fleet's
#   the fleet named by --fleet or read from --session's fleet_id
# Setting on:
#   a PR on the branch by this login but not in the record: exit 5,
#     class=cant-tell pr=<owner/repo#n>, one next= line, no write call
#   another author's PR not in the record: empty, exit 0
# Failures: gh pr list, gh api user, not JSON, an unusable login, a URL
# naming another repository, an unreadable setting: exit 2 with a next=
# line. Usage errors: exit 64, no gh call.
#
# Usage: held-own_test.sh
# Exit codes: 0 all pass, 1 a failure. Needs jq. bash 3.2.

set -uo pipefail
. "$(dirname "$0")/../../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(CDPATH='' cd "$(dirname "$0")" && pwd)
OWN="$HERE/held-own.sh"
. "$HERE/held-testlib.sh"

PASS=0
FAIL=0
ok() { PASS=$((PASS + 1)); printf 'PASS: %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL: %s\n      %s\n' "$1" "${2-}"; }

command -v jq >/dev/null 2>&1 || { echo "FAIL: jq is required" >&2; exit 1; }

WORK=$(mktemp -d "${TMPDIR:-/tmp}/held-own-test.XXXXXX") || exit 1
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
URL1="https://github.com/o/r/pull/7"
URL2="https://github.com/o/r/pull/8"
FLEET=0123456789abcdef0123456789abcdef

pr() { # pr <number> <state> [jq-filter...] -- owned by default
    local n="$1" st="$2" f obj
    shift 2
    obj=$(jq -nc --argjson n "$n" --arg st "$st" --arg me "$ME" '{
        number: $n, url: ("https://github.com/o/r/pull/" + ($n | tostring)), state: $st,
        isCrossRepository: false, author: {login: $me},
        baseRefName: "main", headRefName: "feat/x", body: ""}')
    for f in "$@"; do obj=$(jq -c "$f" <<<"$obj"); done
    printf '%s' "$obj"
}

new_case() {
    CASE="$WORK/cases/$1"
    rm -rf "$CASE"; mkdir -p "$CASE"; : >"$CASE/calls.log"
    export KST="$CASE/koto"
    mkdir -p "$KST"
    printf '{"login":"%s"}\n' "$ME" >"$CASE/user.out"
    echo '{"default_branch":"main"}' >"$CASE/repo.out"
    echo '[]' >"$CASE/list.out"
    HELD=off
}

list() {
    local items="" p
    for p in "$@"; do items="${items:+$items,}$p"; done
    printf '[%s]\n' "$items" >"$CASE/list.out"
}

failing() { rm -f "$CASE/$1.out"; echo 1 >"$CASE/$1.rc"; }

run() { # run [args...] -- default: an open lookup on o/r feat/x base main
    [ $# -gt 0 ] || set -- --repo o/r --head feat/x --state open --base main
    OUT=$(GH_FIX="$CASE" SHIRABE_HELD_PR="$HELD" PATH="$BIN:$PATH" bash "$OWN" "$@" </dev/null 2>"$CASE/stderr")
    RC=$?
}

# expect <label> <url-or-empty> <rc> [args...] -- the URL is the stdout's
# only non-next= content; a non-zero exit carries exactly one next= line.
expect() {
    local label="$1" want="$2" wrc="$3" url nexts
    shift 3
    run "$@"
    url=$(grep -v '^next=' <<<"$OUT" | grep -v '^class=' || true)
    nexts=$(grep -c '^next=' <<<"$OUT")
    if [ "$RC" -ne "$wrc" ] || [ "$url" != "$want" ]; then
        bad "$label" "want rc=$wrc url=[$want], got rc=$RC out=[$OUT] err=[$(cat "$CASE/stderr")]"
        return
    fi
    if [ "$wrc" -ne 0 ] && [ "$wrc" -ne 64 ] && [ "$nexts" -ne 1 ]; then
        bad "$label" "a non-zero exit carries $nexts next= lines, want 1: [$OUT]"
        return
    fi
    ok "$label"
}

OEM=(--repo o/r --head feat/x --state open-else-merged --base main)
ALL=(--repo o/r --head feat/x --state all --base main)

# --- setting off, no record: the login-and-branch match ------------------------

new_case one; list "$(pr 7 OPEN)"
expect "off: one owned open PR" "$URL1" 0
new_case none
expect "off: no PR on the branch" "" 0
new_case fork; list "$(pr 7 OPEN '.isCrossRepository = true')"
expect "off: a same-named fork PR only" "" 0
new_case other-author; list "$(pr 7 OPEN '.author.login = "mallory"')"
expect "off: another author's PR only" "" 0
new_case wrong-base; list "$(pr 7 OPEN '.baseRefName = "dev"')"
expect "off: a wrong-base PR only" "" 0
new_case wrong-head; list "$(pr 7 OPEN '.headRefName = "feat/y"')"
expect "off: a wrong-head PR only" "" 0
new_case closed-open; list "$(pr 7 CLOSED)"
expect "off --state open: a closed owned PR is not a survivor" "" 0
new_case merged-open; list "$(pr 7 MERGED)"
expect "off --state open: a merged owned PR is not a survivor" "" 0
new_case two; list "$(pr 7 OPEN)" "$(pr 8 OPEN)"
expect "off: two owned PRs (exit 3)" "" 3
new_case two-plus-fork; list "$(pr 7 OPEN)" "$(pr 8 OPEN)" "$(pr 9 OPEN '.isCrossRepository = true')"
expect "off: two owned PRs beside a fork PR still refuse to pick" "" 3

new_case all-closed-open; list "$(pr 7 CLOSED)" "$(pr 8 OPEN)"
expect "off --state all: closed-unmerged plus open gives the open one" "$URL2" 0 "${ALL[@]}"
new_case all-merged; list "$(pr 7 MERGED)"
expect "off --state all: one merged owned PR alone" "$URL1" 0 "${ALL[@]}"
new_case all-merged-open; list "$(pr 7 MERGED)" "$(pr 8 OPEN)"
expect "off --state all: a merged and an open owned PR are several" "" 3 "${ALL[@]}"

new_case oem-open; list "$(pr 7 OPEN)"
expect "off open-else-merged: an open PR alone" "$URL1" 0 "${OEM[@]}"
new_case oem-merged; list "$(pr 7 MERGED)"
expect "off open-else-merged: a merged PR alone" "$URL1" 0 "${OEM[@]}"
new_case oem-closed; list "$(pr 7 CLOSED)"
expect "off open-else-merged: a closed-unmerged PR alone is no survivor" "" 0 "${OEM[@]}"
new_case oem-none
expect "off open-else-merged: no PR on the branch" "" 0 "${OEM[@]}"
new_case oem-merged-open; list "$(pr 7 MERGED)" "$(pr 8 OPEN)"
expect "off open-else-merged: a merged PR beside an open one gives the open one" "$URL2" 0 "${OEM[@]}"
new_case oem-other-author; list "$(pr 7 MERGED '.author.login = "mallory"')"
expect "off open-else-merged: another author's merged PR is no survivor" "" 0 "${OEM[@]}"
new_case oem-fork; list "$(pr 7 MERGED '.isCrossRepository = true')"
expect "off open-else-merged: a fork's merged PR is no survivor" "" 0 "${OEM[@]}"
new_case oem-two-merged; list "$(pr 7 MERGED)" "$(pr 8 MERGED)"
expect "off open-else-merged: two merged PRs are several (exit 3)" "" 3 "${OEM[@]}"
new_case oem-closed-merged; list "$(pr 7 CLOSED)" "$(pr 8 MERGED)"
expect "off open-else-merged: a closed-unmerged PR never stands beside the merged one" "$URL2" 0 "${OEM[@]}"
new_case oem-state-arg; list "$(pr 7 OPEN)"
run "${OEM[@]}"
grep -q -- '--state all' "$CASE/calls.log" && ok "open-else-merged lists every state from gh" || bad "open-else-merged gh state" "$(cat "$CASE/calls.log")"

new_case foreign-marker; list "$(pr 7 OPEN '.body = "Text.\n<!-- shirabe-run: ffffffffffffffffffffffffffffffff -->"')"
expect "off: a body with a foreign shirabe-run line is still returned" "$URL1" 0
grep -q 'pr list' "$CASE/calls.log" && ! grep -q 'body' "$CASE/calls.log" \
    && ok "no gh call requests a body" || bad "no body requested" "$(cat "$CASE/calls.log")"

new_case default-base; list "$(pr 7 OPEN)"
expect "without --base the repository's default branch is the base" "$URL1" 0 --repo o/r --head feat/x --state open
grep -q '^api repos/o/r$' "$CASE/calls.log" && ok "the default branch is read from gh api repos/<repo>" || bad "default branch read" "$(cat "$CASE/calls.log")"
new_case default-state; list "$(pr 7 OPEN)"
expect "--state defaults to open" "$URL1" 0 --repo o/r --head feat/x --base main
grep -q -- '--state open' "$CASE/calls.log" && ok "the default state lists open PRs" || bad "default state" "$(cat "$CASE/calls.log")"

# --- the record ------------------------------------------------------------------

new_case rec-one; list "$(pr 7 OPEN)" "$(pr 8 OPEN)"; held_record "$FLEET" o/r 7 feat/x
expect "off, record: the entry on the branch is returned, a login PR beside it isn't" "$URL1" 0 \
    --repo o/r --head feat/x --base main --fleet "$FLEET"
new_case rec-fork; list "$(pr 7 OPEN '.isCrossRepository = true')"; held_record "$FLEET" o/r 7 feat/x
expect "record: an entry whose live PR is a fork prints nothing" "" 0 --repo o/r --head feat/x --base main --fleet "$FLEET"
new_case rec-base; list "$(pr 7 OPEN '.baseRefName = "dev"')"; held_record "$FLEET" o/r 7 feat/x
expect "record: an entry whose live PR has another base prints nothing" "" 0 --repo o/r --head feat/x --base main --fleet "$FLEET"
new_case rec-closed; list "$(pr 7 CLOSED)"; held_record "$FLEET" o/r 7 feat/x
expect "record: an entry whose live PR is closed prints nothing" "" 0 --repo o/r --head feat/x --base main --fleet "$FLEET"
new_case rec-merged-all; list "$(pr 7 MERGED)"; held_record "$FLEET" o/r 7 feat/x merged
expect "record --state all: a merged entry is returned" "$URL1" 0 "${ALL[@]}" --fleet "$FLEET"
new_case rec-released; list "$(pr 7 OPEN)"; held_record "$FLEET" o/r 7 feat/x released
expect "record: a released entry is the fleet's no longer" "" 0 --repo o/r --head feat/x --base main --fleet "$FLEET"
new_case rec-other-branch; list "$(pr 7 OPEN)"; held_record "$FLEET" o/r 7 feat/other
expect "off, record on another branch: the login match decides" "$URL1" 0 --repo o/r --head feat/x --base main --fleet "$FLEET"
new_case rec-two; list "$(pr 7 OPEN)" "$(pr 8 OPEN)"; held_record "$FLEET" o/r 7 feat/x; held_record "$FLEET" o/r 8 feat/x
expect "record: two entries on the branch are several (exit 3)" "" 3 --repo o/r --head feat/x --base main --fleet "$FLEET"
new_case rec-session; list "$(pr 7 OPEN)" "$(pr 8 OPEN)"; held_record "$FLEET" o/r 7 feat/x
held_seed execute-demo fleet_id "$FLEET"
expect "--session: the fleet is read from the session's fleet_id" "$URL1" 0 --repo o/r --head feat/x --base main --session execute-demo

# --- setting on -----------------------------------------------------------------

new_case on-rec; HELD=on; list "$(pr 7 OPEN)"; held_record "$FLEET" o/r 7 feat/x
expect "on: the record's entry is returned" "$URL1" 0 --repo o/r --head feat/x --base main --fleet "$FLEET"
new_case on-rec-beside; HELD=on; list "$(pr 7 OPEN)" "$(pr 8 OPEN)"; held_record "$FLEET" o/r 7 feat/x
expect "on: a login PR beside the record's entry is never printed" "$URL1" 0 --repo o/r --head feat/x --base main --fleet "$FLEET"
new_case on-cant-tell; HELD=on; list "$(pr 7 OPEN)"
expect "on: a login PR not in the record exits 5" "" 5 --repo o/r --head feat/x --base main --fleet "$FLEET"
grep -qx 'class=cant-tell pr=o/r#7' <<<"$OUT" && ok "exit 5 prints class=cant-tell pr=o/r#7" || bad "cant-tell line" "[$OUT]"
NEXT=$(grep '^next=' <<<"$OUT")
case "$NEXT" in
    *"can't tell"*"o/r"*"feat/x"*"a person closes it or adopts it by hand"*) ok "exit 5's next= line says a person closes or adopts it" ;;
    *) bad "exit 5's next= line" "[$NEXT]" ;;
esac
grep -Eq 'pr (edit|ready|close|merge|comment)|api -X (PATCH|POST)' "$CASE/calls.log" \
    && bad "exit 5 leaves the pull request alone" "$(cat "$CASE/calls.log")" || ok "exit 5 leaves the pull request alone (no write call)"
new_case on-no-fleet; HELD=on; list "$(pr 7 OPEN)"
expect "on, no fleet at all: a login PR exits 5" "" 5
new_case on-session-no-fleet; HELD=on; list "$(pr 7 OPEN)"; mkdir -p "$KST/sessions/execute-bare/ctx"
expect "on, a session with no fleet_id: a login PR exits 5" "" 5 --repo o/r --head feat/x --base main --session execute-bare
new_case on-other; HELD=on; list "$(pr 7 OPEN '.author.login = "mallory"')"
expect "on: another author's PR not in the record is none" "" 0 --repo o/r --head feat/x --base main --fleet "$FLEET"
new_case on-fork; HELD=on; list "$(pr 7 OPEN '.isCrossRepository = true')"
expect "on: a fork PR is none" "" 0 --repo o/r --head feat/x --base main --fleet "$FLEET"
new_case on-oem; HELD=on; list "$(pr 7 MERGED)" "$(pr 8 OPEN)"; held_record "$FLEET" o/r 7 feat/x merged; held_record "$FLEET" o/r 8 feat/x
expect "on open-else-merged: the record's open entry wins over its merged one" "$URL2" 0 "${OEM[@]}" --fleet "$FLEET"

# --- read failures ---------------------------------------------------------------

new_case list-fails; failing list
expect "a failing gh pr list exits 2" "" 2
new_case user-fails; list "$(pr 7 OPEN)"; failing user
expect "a failing gh api user exits 2" "" 2
new_case list-not-json; echo 'not json' >"$CASE/list.out"
expect "gh pr list printing something that is not JSON exits 2" "" 2
new_case bad-login; echo '{"login":"bad login"}' >"$CASE/user.out"
expect "an unusable login exits 2" "" 2
new_case foreign-url; list "$(pr 7 OPEN '.url = "https://github.com/x/y/pull/7"')"
expect "a survivor whose URL names another repository exits 2" "" 2
new_case bad-setting; HELD=yes; list "$(pr 7 OPEN)"
expect "an unreadable setting exits 2" "" 2
[ ! -s "$CASE/calls.log" ] && ok "an unreadable setting makes no gh call" || bad "bad setting gh calls" "$(cat "$CASE/calls.log")"
new_case record-fails; list "$(pr 7 OPEN)"; mkdir -p "$KST/sessions/fleet-$FLEET/ctx/held/o/r"; echo 'nope' >"$KST/sessions/fleet-$FLEET/ctx/held/o/r/7.json"
expect "a record entry that can't be read exits 2" "" 2 --repo o/r --head feat/x --base main --fleet "$FLEET"

# --- usage ------------------------------------------------------------------------

usage() { # usage <label> <args...>
    local label="$1"
    shift
    new_case "usage-$PASS-$FAIL"
    run "$@"
    if [ "$RC" -eq 64 ] && [ -z "$OUT" ] && [ ! -s "$CASE/calls.log" ]; then ok "usage: $label"; else bad "usage: $label" "rc=$RC out=[$OUT]"; fi
}
usage "no --repo" --head feat/x
usage "no --head" --repo o/r
usage "a bad repo" --repo 'o/r/x' --head feat/x
usage "a dot repo" --repo 'o/..' --head feat/x
usage "a bad head" --repo o/r --head '../x'
usage "a bad state" --repo o/r --head feat/x --state closed
usage "a bad fleet" --repo o/r --head feat/x --fleet 0123
usage "a bad session" --repo o/r --head feat/x --session '-x'
usage "both --fleet and --session" --repo o/r --head feat/x --fleet "$FLEET" --session s
usage "a flag twice" --repo o/r --repo o/r --head feat/x
usage "an unknown flag" --repo o/r --head feat/x --run-id "$FLEET"

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
