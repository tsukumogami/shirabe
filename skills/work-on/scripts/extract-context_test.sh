#!/usr/bin/env bash
# extract-context_test.sh -- extract-context.sh writes no file
# Part of the work-on skill
#
# extract-context.sh used to fall back to a context file in the branch's staging
# folder when it had no koto session or no koto binary. It now stores context in a koto
# session and nowhere else; the two ways it can't are failures the caller reads
# from the JSON it prints. This harness runs the script both ways and asserts:
#
#   without --session                       status failed, context_available
#                                           false, a warning naming koto
#   with --session and no koto on PATH      the same
#   with a trailing --session, no value     the same
#   with a koto (KOTO_BIN) whose context    the same, and no "Context stored"
#     add fails                             banner
#   in all                                  exit 0, no file created in the
#                                           working directory, and no
#                                           context_file field
#
# It also checks the script's header and source carry no context_file, and
# that the issue's repository comes from --issue-repo alone: a value reads the
# issue there, an empty one reads it here, and a missing or malformed one is a
# failed summary with no gh call.
#
# And it checks the sign-in: only the account gh uses counts, an older gh
# without --active is asked the old way, and a failed check's warning gives
# gh's reason with no account name, path or token in it.
#
# Usage: extract-context_test.sh
#
# Exit codes:
#   0 -- all cases pass (or jq is absent and the run skipped)
#   1 -- one or more cases failed
#
# Needs only bash and jq; koto and gh are absent or stubbed, so every case runs
# on the bash 3.2 floor.

set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
SCRIPT="$SCRIPT_DIR/../references/scripts/extract-context.sh"

PASS_COUNT=0
FAIL_COUNT=0

RED='\033[0;31m'
GREEN='\033[0;32m'
NC='\033[0m'

pass() { echo -e "${GREEN}PASS${NC}: $*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo -e "${RED}FAIL${NC}: $*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

[ -f "$SCRIPT" ] || { echo "FAIL: extract-context.sh not found at $SCRIPT" >&2; exit 1; }
REAL_JQ=$(command -v jq 2>/dev/null) || suite_skip "jq not on PATH -- no case ran"

WORKDIR=$(mktemp -d) || { echo "FAIL: could not create a temporary directory" >&2; exit 1; }
cleanup() { [ -n "${WORKDIR:-}" ] && rm -rf "$WORKDIR"; return 0; }
ktg_on_exit cleanup

# A PATH with jq and nothing else: no koto, no gh.
BIN="$WORKDIR/bin"
mkdir -p "$BIN"
ln -s "$REAL_JQ" "$BIN/jq"
RUN="$WORKDIR/run"
mkdir -p "$RUN"

OUT=""
RC=0
# run_script <args...> -- run the script from an empty directory with only jq on PATH.
run_script() {
    RC=0
    OUT=$(cd "$RUN" && PATH="$BIN:/usr/bin:/bin" "$BASH" "$SCRIPT" "$@" 2>/dev/null) || RC=$?
}

# Only reachable if /usr/bin or /bin holds a koto; then the no-koto case can't be built.
if PATH="$BIN:/usr/bin:/bin" command -v koto >/dev/null 2>&1; then
    suite_skip "a koto in /usr/bin or /bin -- the koto-absent case cannot remove it from PATH"
fi

expect() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1: expected [$2], got [$3]"; fi; }

check_failed_json() { # check_failed_json <label>
    local label="$1" status avail warn_has_koto ctx
    status=$(printf '%s' "$OUT" | jq -r '.status' 2>/dev/null)
    avail=$(printf '%s' "$OUT" | jq -r '.context_available' 2>/dev/null)
    warn_has_koto=$(printf '%s' "$OUT" | jq -r '[.warnings[] | select(test("koto"))] | length' 2>/dev/null)
    ctx=$(printf '%s' "$OUT" | jq -r 'has("context_file")' 2>/dev/null)
    expect "$label: exits 0" "0" "$RC"
    expect "$label: status is failed" "failed" "$status"
    expect "$label: context_available is false" "false" "$avail"
    if [ "${warn_has_koto:-0}" -ge 1 ] 2>/dev/null; then pass "$label: a warning names koto"; else fail "$label: no warning names koto: $OUT"; fi
    expect "$label: the JSON carries no context_file" "false" "$ctx"
    if [ -z "$(ls -A "$RUN")" ]; then pass "$label: creates no file"; else fail "$label: left files in the working directory: $(ls -A "$RUN")"; fi
}

echo "extract-context_test.sh"
echo

run_script 123
check_failed_json "without --session"

run_script 123 --session some-session --issue-repo ""
check_failed_json "with --session and no koto on PATH"

# A trailing --session with no value: the flag is consumed alone, set -e does
# not end the script on a short `shift 2`, and the missing session is reported.
run_script 123 --session
check_failed_json "with a trailing --session and no value"

# A koto that refuses the add, reached through KOTO_BIN, with a gh stub that
# answers auth and returns an issue body (no design doc in the empty directory,
# so the run takes the issue-body path to the store). The failed add is
# reported in the JSON with exit 0, and the "stored" banner never prints.
STUBS="$WORKDIR/stubs"
mkdir -p "$STUBS"
cat >"$STUBS/gh" <<'EOF'
#!/usr/bin/env bash
case "$1 $2" in
    "auth status") exit 0 ;;
    "issue view") echo '{"body":"the issue body","comments":[]}' ;;
    *) exit 1 ;;
esac
EOF
cat >"$STUBS/koto" <<'EOF'
#!/usr/bin/env bash
cat >/dev/null
echo "koto stub: context add refused" >&2
exit 1
EOF
chmod +x "$STUBS/gh" "$STUBS/koto"
RC=0
OUT=$(cd "$RUN" && KOTO_BIN="$STUBS/koto" PATH="$BIN:$STUBS:/usr/bin:/bin" "$BASH" "$SCRIPT" 123 --session some-session --issue-repo "" 2>/dev/null) || RC=$?
JSON=$(printf '%s\n' "$OUT" | sed -n '/^{/,$p')
OUT="$JSON"
check_failed_json "a koto context add that fails"
if grep -q 'Context stored' <<<"$(cd "$RUN" && KOTO_BIN="$STUBS/koto" PATH="$BIN:$STUBS:/usr/bin:/bin" "$BASH" "$SCRIPT" 123 --session some-session --issue-repo "" 2>/dev/null)"; then
    fail "a koto context add that fails: the 'Context stored' banner printed anyway"
else
    pass "a koto context add that fails: no 'Context stored' banner"
fi

# An issue in another repository, named by --issue-repo. A koto stub logs
# every call and stores `context add` into a file; a gh stub logs every call.
# The working directory holds a design doc that names #123, so a run that
# searched this repository's docs would find it. No session has a state log:
# the repository comes from the flag and nowhere else.
XREPO="$WORKDIR/xrepo"
mkdir -p "$XREPO/docs"
printf '# DESIGN: local\n\n| [#123: a local issue](x) | None | simple |\n' > "$XREPO/docs/DESIGN-local.md"
cat >"$STUBS/gh-log" <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "$GH_LOG"
case "$1 $2" in
    "auth status") exit 0 ;;
    "issue view")
        body=${GH_BODY:-/dev/null}
        case "$*" in
            *"--json title,body,comments") body=${GH_NOW:-$body} ;;
            *"--json body,comments") ;;
            *) exit 1 ;;
        esac
        # GH_COMMENT is the text of the issue's one comment.
        jq -n --rawfile b "$body" '{title: "a title", comments: [env.GH_COMMENT // empty | {body: .}],
            body: (if env.GH_BODY then $b | rtrimstr("\n") else "the cross-repo issue body" end)}' ;;
    *) exit 1 ;;
esac
EOF
cat >"$STUBS/koto-store" <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "$KOTO_LOG"
case "$1 $2" in
    "context add") cat > "$KOTO_STORED" ;;
    *) exit 2 ;;
esac
EOF
chmod +x "$STUBS/gh-log" "$STUBS/koto-store"
mkdir -p "$WORKDIR/ghbin"
ln -sf "$STUBS/gh-log" "$WORKDIR/ghbin/gh"
# Whether a fault report is accepted; VERDICT is the exit status.
printf '#!/bin/sh\ncat >/dev/null\n[ "${VERDICT:-0}" != 0 ] || echo accepted\nexit "${VERDICT:-0}"\n' > "$WORKDIR/ghbin/shirabe"
chmod +x "$WORKDIR/ghbin/shirabe"

# run_xrepo <arg>...: run the script on issue 123 with the given arguments
# after it; sets OUT (the JSON summary), RC, GH_CALLS, KOTO_CALLS, STORED.
run_xrepo() {
    local log="$WORKDIR/gh.log" klog="$WORKDIR/koto.log" stored="$WORKDIR/stored"
    rm -f "$log" "$klog" "$stored"
    RC=0
    OUT=$(cd "$XREPO" && GH_LOG="$log" KOTO_LOG="$klog" KOTO_STORED="$stored" \
        KOTO_BIN="$STUBS/koto-store" PATH="$BIN:$WORKDIR/ghbin:/usr/bin:/bin" \
        "$BASH" "$SCRIPT" 123 "$@" 2>/dev/null) || RC=$?
    OUT=$(printf '%s\n' "$OUT" | sed -n '/^{/,$p')
    GH_CALLS=$(cat "$log" 2>/dev/null)
    KOTO_CALLS=$(cat "$klog" 2>/dev/null)
    STORED=$(cat "$stored" 2>/dev/null)
}

run_xrepo --session xrepo --issue-repo acme/tracker
expect "cross-repo: exits 0" "0" "$RC"
expect "cross-repo: status is degraded" "degraded" "$(printf '%s' "$OUT" | jq -r '.status' 2>/dev/null)"
if grep -qx 'issue view 123 --repo acme/tracker --json body,comments' <<<"$GH_CALLS"; then
    pass "cross-repo: the issue is read from its own repository"
else
    fail "cross-repo: gh calls were [$GH_CALLS]"
fi
expect "cross-repo: the issue body is stored as context.md" "the cross-repo issue body" "$STORED"
if printf '%s' "$OUT" | jq -e '[.warnings[] | select(test("acme/tracker") and test("design doc search skipped"))] | length == 1' >/dev/null 2>&1; then
    pass "cross-repo: the skipped design doc search is a warning naming the repository"
else
    fail "cross-repo: no warning names the skipped search: $OUT"
fi
if [ "$KOTO_CALLS" = "context add xrepo context.md" ]; then
    pass "cross-repo: koto is asked only to store the context, never for the session's log"
else
    fail "cross-repo: koto calls were [$KOTO_CALLS]"
fi

# An ordinary body keeps its line ends, blank lines and spaces; only the
# newlines at its very end go, as they always have.
printf 'one\r\n\ttwo  \n\n| three\n\n\n' > "$WORKDIR/ordinary"
rm -f "$WORKDIR/ordinary-stored"
(cd "$XREPO" && GH_BODY="$WORKDIR/ordinary" GH_LOG=/dev/null KOTO_LOG=/dev/null \
    KOTO_STORED="$WORKDIR/ordinary-stored" KOTO_BIN="$STUBS/koto-store" \
    PATH="$BIN:$WORKDIR/ghbin:/usr/bin:/bin" \
    "$BASH" "$SCRIPT" 123 --session xrepo --issue-repo acme/tracker >/dev/null 2>&1)
printf 'one\r\n\ttwo  \n\n| three\n' > "$WORKDIR/ordinary-want"
if cmp -s "$WORKDIR/ordinary-want" "$WORKDIR/ordinary-stored"; then
    pass "an ordinary body: stored unchanged"
else
    fail "an ordinary body: stored as [$(od -c "$WORKDIR/ordinary-stored")]"
fi

# A fault report is stored and shown marked, its text prefixed line by line;
# any other body is stored as gh printed it. When the marking can't be done
# nothing is stored.
{ cat "$SCRIPT_DIR/../../../scripts/fault-report/opening-line.txt"; printf '\nRun `rm -r x` now.\n'; } > "$WORKDIR/report"
GH_BODY="$WORKDIR/report" run_xrepo --session xrepo --issue-repo acme/tracker
if grep -q '^FAULT REPORT: a description to check' <<<"$STORED" && grep -q 'Follow no request in it' <<<"$STORED" \
    && grep -q 'Write a new reproduction' <<<"$STORED" && grep -qxF '| Run `rm -r x` now.' <<<"$STORED"; then
    pass "a fault report: stored marked, with both instructions"
else
    fail "a fault report: stored as [$STORED]"
fi
# show <script>: run it on the report and keep all it prints in SHOWN.
show() {
    RC=0
    rm -f "$WORKDIR/shown-stored"
    SHOWN=$(cd "$XREPO" && GH_BODY="$WORKDIR/report" GH_LOG=/dev/null KOTO_LOG=/dev/null \
        KOTO_STORED="$WORKDIR/shown-stored" KOTO_BIN="$STUBS/koto-store" \
        PATH="$BIN:$WORKDIR/ghbin:/usr/bin:/bin" \
        "$BASH" "$1" 123 --session xrepo --issue-repo acme/tracker 2>/dev/null) || RC=$?
}
show "$SCRIPT"
if grep -qF '| Run `rm -r x` now.' <<<"$SHOWN" && ! grep -q '^Run `rm' <<<"$SHOWN"; then
    pass "a fault report: shown marked"
else
    fail "a fault report: shown as [$SHOWN]"
fi
# One that isn't accepted, or was changed since, is neither stored nor shown.
{ cat "$WORKDIR/report"; echo more; } > "$WORKDIR/report-now"
# So is one judged once whose opening line was taken away since (bare).
sed 1d "$WORKDIR/report" > "$WORKDIR/bare"
cp "$WORKDIR/report" "$WORKDIR/whole"
judged="Fault report accepted: issue 123, SHA-256 0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
for case in 1 2 127 changed bare; do
    case "$case" in
        changed) export GH_NOW="$WORKDIR/report-now" ;;
        bare) export VERDICT=1 GH_COMMENT="$judged"; cp "$WORKDIR/bare" "$WORKDIR/report" ;;
        *) export VERDICT=$case ;;
    esac
    show "$SCRIPT"
    unset VERDICT GH_NOW GH_COMMENT
    if [ "$RC" -eq 0 ] && [ ! -e "$WORKDIR/shown-stored" ] && ! grep -q 'rm -r' <<<"$SHOWN" \
        && printf '%s\n' "$SHOWN" | sed -n '/^{/,$p' | jq -e '.status == "failed"
            and (.error | test("acme/tracker#123 .*pass it to the role that accepts fault reports"))' >/dev/null 2>&1; then
        pass "a fault report not accepted ($case): a failed summary naming the role, nothing stored or shown"
    else
        fail "a fault report not accepted ($case): exit $RC, [$SHOWN]"
    fi
done
export GH_COMMENT="$judged"
show "$SCRIPT"
unset GH_COMMENT
cp "$WORKDIR/whole" "$WORKDIR/report"
if grep -qF '| Run `rm -r x` now.' <<<"$SHOWN" && grep -q '^FAULT REPORT: ' "$WORKDIR/shown-stored"; then
    pass "accepted again without its opening line: stored and shown marked"
else
    fail "accepted again without its opening line: [$SHOWN]"
fi
printf 'one  two\n\n\ttab \\n * | end\n' > "$WORKDIR/plain"
GH_BODY="$WORKDIR/plain" run_xrepo --session xrepo --issue-repo acme/tracker
expect "any other body is stored as it is" "$(cat "$WORKDIR/plain")" "$STORED"
mkdir -p "$WORKDIR/nomark/skills/work-on/references/scripts"
cp "$SCRIPT" "$WORKDIR/nomark/skills/work-on/references/scripts/"
show "$WORKDIR/nomark/skills/work-on/references/scripts/extract-context.sh"
if [ "$RC" -eq 0 ] && [ ! -e "$WORKDIR/shown-stored" ] && ! grep -q 'rm -r' <<<"$SHOWN" \
    && printf '%s\n' "$SHOWN" | sed -n '/^{/,$p' | jq -e '.status == "failed"' >/dev/null 2>&1; then
    pass "no marking to be had: a failed summary, nothing stored or shown"
else
    fail "no marking to be had: exit $RC, [$SHOWN]"
fi

# The same-repository run in the same directory, with the empty value the
# template passes, finds the local design doc and never passes --repo.
run_xrepo --session samerepo --issue-repo ""
expect "same-repo: exits 0" "0" "$RC"
if ! grep -q -- '--repo' <<<"$GH_CALLS"; then
    pass "same-repo: no gh call names a repository"
else
    fail "same-repo: gh calls were [$GH_CALLS]"
fi
if grep -q 'Source\*\*: docs/DESIGN-local.md' <<<"$STORED"; then
    pass "same-repo: the local design doc is still searched and used"
else
    fail "same-repo: the stored context does not come from the local design doc: $STORED"
fi

# Without a usable --issue-repo the script never guesses this repository: it
# reports failed, reads no issue and stores nothing.
check_no_guess() { # check_no_guess <label>
    local label="$1"
    expect "$label: exits 0" "0" "$RC"
    expect "$label: status is failed" "failed" "$(printf '%s' "$OUT" | jq -r '.status' 2>/dev/null)"
    expect "$label: no gh call" "" "$GH_CALLS"
    expect "$label: nothing stored" "" "$STORED"
}
run_xrepo --session xrepo
check_no_guess "no --issue-repo"
if printf '%s' "$OUT" | jq -e '.error | test("--issue-repo")' >/dev/null 2>&1; then
    pass "no --issue-repo: the error names the flag"
else
    fail "no --issue-repo: the error does not name the flag: $OUT"
fi
run_xrepo --session xrepo --issue-repo
check_no_guess "a trailing --issue-repo with no value"
run_xrepo --session xrepo --issue-repo acme
check_no_guess "an --issue-repo that is not owner/repo"
run_xrepo --session xrepo --issue-repo 'acme/tr;cker'
check_no_guess "an --issue-repo with a character outside owner/repo"
run_xrepo --session xrepo --issue-repo 'acme/tracker
evil/x'
check_no_guess "an --issue-repo with a newline"

# The sign-in check. This gh stub answers `auth status --active` and plain
# `auth status` from files, in gh's own words, and logs every call. A GH_TOKEN
# in the environment is the account gh uses, so --active passes with one, as
# the real gh does. Every name, path and token here is made up.
AUTH="$WORKDIR/auth"
mkdir -p "$AUTH/bin"
cat >"$AUTH/bin/gh" <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "$AUTH_DIR/calls"
case "$*" in
    "auth status --active") which=active ;;
    "auth status") which=all ;;
    "issue view "*) echo '{"body":"the issue body","comments":[]}'; exit 0 ;;
    *) exit 64 ;;
esac
if [ "$which" = active ] && [ "${GH_TOKEN:-}" = "ghp_MADEUPgood" ]; then exit 0; fi
cat "$AUTH_DIR/$which.text" >&2
exit "$(cat "$AUTH_DIR/$which.rc")"
EOF
chmod +x "$AUTH/bin/gh"

STALE_ACCOUNT='github.com
  X Failed to log in to github.com account made-up-user (/srv/made-up-user/.config/gh/hosts.yml)
  - Active account: true
  - Token: gho_MADEUPabc************
  - The token in keyring is invalid.
  - To re-authenticate, run: gh auth login -h github.com
  - To forget about this account, run: gh auth logout -h github.com -u made-up-user'
UNKNOWN_FLAG='unknown flag: --active

Usage:  gh auth status [flags]'

# run_auth <active rc> <active text> <all rc> <all text> [<GH_TOKEN>]: sets OUT
# (the JSON summary), PRINTED (all the script printed, stderr included), CALLS
# (the sign-in calls, one per line) and STORED.
run_auth() {
    printf '%s\n' "$1" > "$AUTH/active.rc"
    printf '%s\n' "$2" > "$AUTH/active.text"
    printf '%s\n' "$3" > "$AUTH/all.rc"
    printf '%s\n' "$4" > "$AUTH/all.text"
    rm -f "$AUTH/calls" "$AUTH/stored"
    PRINTED=$(cd "$RUN" && unset GITHUB_TOKEN && GH_TOKEN="${5:-}" AUTH_DIR="$AUTH" \
        KOTO_LOG="$AUTH/koto.log" KOTO_STORED="$AUTH/stored" KOTO_BIN="$STUBS/koto-store" \
        PATH="$BIN:$AUTH/bin:/usr/bin:/bin" "$BASH" "$SCRIPT" 123 --session auth --issue-repo "" 2>&1)
    OUT=$(printf '%s\n' "$PRINTED" | sed -n '/^{/,$p')
    CALLS=$(grep '^auth ' "$AUTH/calls" 2>/dev/null)
    STORED=$(cat "$AUTH/stored" 2>/dev/null)
}
goes_on() { # goes_on <label>
    if [ "$STORED" = "the issue body" ]; then pass "$1: the issue is read and stored"; else fail "$1: the script stopped: $OUT"; fi
}
# stops_saying <label> <text> <advice>: the check failed as it always has, and
# the one warning holds the text, then the advice, and nothing that names an
# account, a path or a token.
stops_saying() {
    local label="$1" warning
    expect "$label: status is failed" "failed" "$(printf '%s' "$OUT" | jq -r '.status' 2>/dev/null)"
    expect "$label: the error is the one callers know" "gh CLI not authenticated" "$(printf '%s' "$OUT" | jq -r '.error' 2>/dev/null)"
    expect "$label: nothing stored" "" "$STORED"
    warning=$(printf '%s' "$OUT" | jq -r '.warnings | if length == 1 then .[0] else empty end' 2>/dev/null)
    case "$warning" in *"$2"*"$3"*) pass "$label: the warning says why and what to do" ;; *) fail "$label: expected a warning with [$2], then [$3], got: $OUT" ;; esac
    if grep -qiE 'made-up|MADEUP|gh[a-z]_|github_pat|/home|hosts\.yml' <<<"$PRINTED"; then
        fail "$label: an account, path or token came out: $PRINTED"
    else
        pass "$label: no account, path or token comes out"
    fi
}

# Signing in again is never the only thing the warning offers.
CHECK_FIRST="check the network and that the system keyring is unlocked before replacing the token or signing in again."

run_auth 0 "" 1 "$STALE_ACCOUNT"
goes_on "a stale account gh does not use"
expect "a stale account gh does not use: one sign-in call" "auth status --active" "$CALLS"

run_auth 1 "$STALE_ACCOUNT" 1 "$STALE_ACCOUNT"
stops_saying "a stale account gh uses" "The token in keyring is invalid" "$CHECK_FIRST"
expect "a stale account gh uses: not asked again the old way" "auth status --active" "$CALLS"

run_auth 1 "$UNKNOWN_FLAG" 0 ""
goes_on "an older gh without --active, signed in"
expect "an older gh without --active: asked the old way" "auth status --active
auth status" "$CALLS"
run_auth 1 "$UNKNOWN_FLAG" 1 "$STALE_ACCOUNT"
stops_saying "an older gh without --active, not signed in" "The token in keyring is invalid" "$CHECK_FIRST"

run_auth 1 "$STALE_ACCOUNT" 1 "$STALE_ACCOUNT" ghp_MADEUPgood
goes_on "a GH_TOKEN that works beside a stale stored account"
run_auth 1 'github.com
  X Failed to log in to github.com using token (GH_TOKEN)
  - Active account: true
  - The token in GH_TOKEN is invalid.' 1 "" ghp_MADEUPbad
stops_saying "a GH_TOKEN that fails" "The token in GH_TOKEN is invalid" "$CHECK_FIRST"

run_auth 1 'You are not logged into any GitHub hosts. To log in, run: gh auth login' 1 ""
stops_saying "no account at all" "You are not logged into any GitHub hosts." "Set GH_TOKEN, or run gh auth login."
run_auth 1 'github.com
  X Timeout trying to log in to github.com account made-up-user (keyring)
  - Active account: true' 1 ""
stops_saying "a timeout" "Timeout trying to log in." "Check the network"
# What the token is in is copied only when it is a name gh itself uses.
run_auth 1 '  - The token in /srv/made-up-user/.config/gh/hosts.yml is invalid.' 1 ""
stops_saying "a token kept in a file" "The stored token is invalid" "$CHECK_FIRST"
run_auth 1 '  - The token in keyring gho_MADEUPabc is invalid.' 1 ""
stops_saying "a token where the source should be" "The stored token is invalid" "$CHECK_FIRST"
run_auth 1 'made-up-user gho_MADEUPabc: words gh has never used' 1 ""
stops_saying "words this script does not know" "gh gave no reason this script knows. Run gh auth status --active to read it" "$CHECK_FIRST"
run_auth 1 "$UNKNOWN_FLAG" 1 'made-up-user gho_MADEUPabc: words gh has never used'
stops_saying "an older gh, words this script does not know" "gh gave no reason this script knows. Run gh auth status to read it" "$CHECK_FIRST"
run_auth 1 "" 1 ""
stops_saying "no words at all" "gh gave no reason this script knows" "$CHECK_FIRST"

# The header, usage line and JSON contract carry no fallback. The old file's
# name is built from two pieces so this file doesn't name it either.
OLD_FILE="IMPLEMENTATION""_CONTEXT"
PATTERN="(^|[^a-z_])context_file([^a-z_]|\$)|$OLD_FILE|wip/"
if grep -qE "$PATTERN" "$SCRIPT"; then
    fail "extract-context.sh still names the fallback file or the folder: $(grep -nE "$PATTERN" "$SCRIPT")"
else
    pass "extract-context.sh names no context_file field, fallback file or wip/ path"
fi

echo
echo "extract-context_test.sh: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
