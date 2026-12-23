#!/usr/bin/env bash
# release-plugin-pin-check_test.sh -- test harness for
# scripts/release-plugin-pin-check.sh.
#
# Every case runs the check against a stub claude (RELEASE_CLAUDE_BIN) that
# prints a canned `plugin list --json` and logs its arguments, in a throwaway
# workspace root holding two instance directories. No real claude runs, and
# nothing on the host's Claude configuration is read or written.
#
#   every install under the root at the version     -> exit 0, the count line
#   one instance install at the previous version    -> exit 1, it is named
#   a user-scope install at the previous version    -> exit 1, it is named
#   an install with no version                      -> exit 1
#   installs outside the root, or at a removed path -> ignored
#   another plugin at another version               -> ignored
#   no install at user scope or under the root      -> exit 1
#   a prerelease release                            -> skipped, claude never runs
#   a projectPath that isn't absolute               -> ignored
#   claude failing, or printing something not a list -> exit 1
#   RELEASE_DRY_RUN=1                               -> exit 0, claude never runs
#   only `plugin list --json` is ever run           -> no write command
#   an argument, a bad version, no root, a bad dry-run value -> exit 2
#
# Usage: bash scripts/release-plugin-pin-check_test.sh
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -uo pipefail

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
CHECK="$SCRIPT_DIR/release-plugin-pin-check.sh"
BASH_BIN=$(command -v "${BASH:-bash}")

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

T=$(mktemp -d "${TMPDIR:-/tmp}/release-plugin-pin-check-test.XXXXXX") || exit 1
T=$(cd "$T" && pwd -P) || exit 1
trap 'rm -rf "$T"' EXIT

WS="$T/workspace"
mkdir -p "$WS/.niwa" "$WS/inst-a" "$WS/inst-b" "$T/elsewhere"
STUB="$T/claude"
LOG="$T/claude.log"
LIST="$T/list.json"
cat > "$STUB" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_LOG"
[ -n "${STUB_FAIL:-}" ] && { echo "claude: something went wrong" >&2; exit 1; }
[ "$*" = "plugin list --json" ] || { echo "stub: unexpected command: $*" >&2; exit 9; }
cat "$STUB_LIST"
EOF
chmod +x "$STUB"

# entry <scope> <version> [<projectPath>] [<id>]: one install, as JSON.
entry() {
    local id=${4:-shirabe@shirabe}
    if [ -n "${3:-}" ]; then
        printf '{"id":"%s","scope":"%s","version":"%s","projectPath":"%s","enabled":true}' "$id" "$1" "$2" "$3"
    else
        printf '{"id":"%s","scope":"%s","version":"%s","enabled":true}' "$id" "$1" "$2"
    fi
}
list() {
    local IFS=,
    printf '[%s]\n' "$*" > "$LIST"
}

OUT="" ERR="" RC=0
run() {
    : > "$LOG"
    OUT=$(RELEASE_CLAUDE_BIN="$STUB" STUB_LOG="$LOG" STUB_LIST="$LIST" "$BASH_BIN" "$CHECK" "$@" 2>"$T/err")
    RC=$?
    ERR=$(cat "$T/err")
}
check() {
    RELEASE_VERSION=${V-1.4.0} RELEASE_WORKSPACE_ROOT=${R-$WS} RELEASE_DRY_RUN=${D-0} run "$@"
}
assert_eq() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1: want [$2], got [$3] $ERR"; fi; }
assert_contains() { case "$3" in *"$2"*) pass "$1" ;; *) fail "$1: [$2] not in [$3]" ;; esac; }
assert_lacks() { case "$3" in *"$2"*) fail "$1: [$2] in [$3]" ;; *) pass "$1" ;; esac; }

echo "== every install moved =="
list "$(entry local 1.4.0 "$WS/inst-a")" "$(entry local 1.4.0 "$WS/inst-b")" "$(entry user 1.4.0)"
check
assert_eq "all at the version: exit 0" "0" "$RC"
assert_eq "all at the version: the count line" "shirabe plugin: 3 installs at 1.4.0" "$OUT"
assert_eq "only the read-only list ran" "plugin list --json" "$(cat "$LOG")"

echo "== an install didn't move =="
list "$(entry local 1.4.0 "$WS/inst-a")" "$(entry local 1.3.2 "$WS/inst-b")"
check
assert_eq "an instance at the previous version: exit 1" "1" "$RC"
assert_contains "it is named with its version and project" "at 1.3.2 (local scope in $WS/inst-b), not 1.4.0" "$ERR"
assert_contains "the summary counts it" "1 of 2 shirabe@shirabe installs didn't move to 1.4.0" "$ERR"
assert_contains "and says what to run again" "run niwa apply and this check again" "$ERR"
assert_lacks "and no user-scope remedy for a local lag" "user-scope install" "$ERR"
assert_eq "nothing on stdout" "" "$OUT"

list "$(entry local 1.4.0 "$WS/inst-a")" "$(entry user 1.3.2)"
check
assert_eq "a user-scope install at the previous version: exit 1" "1" "$RC"
assert_contains "it is named" "at 1.3.2 (user scope), not 1.4.0" "$ERR"
assert_contains "its owner is named as the fix" "niwa apply doesn't move a user-scope install: its owner updates it to 1.4.0" "$ERR"
assert_lacks "and niwa apply isn't offered for it" "run niwa apply and this check again" "$ERR"

list "$(entry local 1.3.2 "$WS/inst-a")" "$(entry user 1.3.2)"
check
assert_eq "a local and a user-scope install behind: exit 1" "1" "$RC"
assert_contains "the summary counts both" "2 of 2 shirabe@shirabe installs didn't move to 1.4.0" "$ERR"
assert_contains "niwa apply is offered for the local one" "run niwa apply and this check again" "$ERR"
assert_contains "and the owner for the user-scope one" "its owner updates it to 1.4.0" "$ERR"

list "$(entry project "" "$WS/inst-a")"
check
assert_eq "an install with no version: exit 1" "1" "$RC"
assert_contains "it is named" "at no version (project scope in $WS/inst-a)" "$ERR"

echo "== installs this workspace can't load =="
list "$(entry local 1.4.0 "$WS/inst-a")" "$(entry local 1.3.2 "$T/elsewhere")" \
    "$(entry local 1.3.2 "$WS/removed-instance")" "$(entry local 0.1.0 "$WS/inst-b" other-skills@other)"
check
assert_eq "outside the root, a removed path and another plugin are ignored: exit 0" "0" "$RC"
assert_eq "only the one install counts" "shirabe plugin: 1 installs at 1.4.0" "$OUT"

ln -s "$WS/inst-a" "$T/link-a"
list "$(entry local 1.3.2 "$T/link-a")"
check
assert_eq "a projectPath reached through a symlink is resolved: exit 1" "1" "$RC"

list "$(entry local 1.4.0 "$T/elsewhere")"
check
assert_eq "no install at user scope or under the root: exit 1" "1" "$RC"
assert_contains "it says the pin can't be confirmed" "can't be confirmed" "$ERR"

list
check
assert_eq "an empty list: exit 1" "1" "$RC"

list "$(entry local 1.4.0 "$WS/inst-a")"
R="$WS/" check
assert_eq "a trailing slash on the root changes nothing" "0" "$RC"
list "$(entry local 1.4.0 "$T/workspace-two")"
mkdir -p "$T/workspace-two"
check
assert_eq "a sibling directory sharing the root's prefix isn't under it: exit 1" "1" "$RC"

echo "== a prerelease =="
# niwa pins the newest stable tag, so a prerelease cut leaves every install on
# the previous stable release: the check has nothing to confirm and skips.
list "$(entry local 1.3.2 "$WS/inst-a")"
V=1.4.0-rc.1 check
assert_eq "a prerelease release with installs on the last stable: exit 0" "0" "$RC"
assert_eq "it says why it skipped" "shirabe plugin: 1.4.0-rc.1 is a prerelease; niwa pins the newest stable tag, so there is nothing to check" "$OUT"
assert_eq "and claude never runs" "" "$(cat "$LOG")"
list "$(entry local 1.4.0-rc.1 "$WS/inst-a")"
V=1.4.0 check
assert_eq "a prerelease install isn't the release: exit 1" "1" "$RC"

echo "== a projectPath that isn't absolute =="
# Only an absolute path names an instance. `cd -` goes to OLDPWD, not to a
# directory, and fails when OLDPWD is unset; a relative path resolves against
# wherever the check happens to run.
mkdir -p "$WS/-" "$WS/rel"
list "$(entry local 1.3.2 "-")" "$(entry local 1.4.0 "$WS/inst-a")"
RC=$(cd "$WS" && check >/dev/null 2>&1; echo "$RC")
assert_eq "a projectPath of - is skipped, even beside a directory named -: exit 0" "0" "$RC"
list "$(entry local 1.3.2 "rel")" "$(entry local 1.4.0 "$WS/inst-a")"
RC=$(cd "$WS" && check >/dev/null 2>&1; echo "$RC")
assert_eq "a relative projectPath is skipped, even run from the root: exit 0" "0" "$RC"
rmdir "$WS/-" "$WS/rel"

echo "== claude's list can't be read =="
list "$(entry local 1.4.0 "$WS/inst-a")"
STUB_FAIL=1 check
assert_eq "claude failing: exit 1" "1" "$RC"
assert_contains "its error passes through" "something went wrong" "$ERR"
assert_contains "and the check says what failed" "plugin list --json\` failed" "$ERR"

echo '{"plugins": []}' > "$LIST"
check
assert_eq "an answer that isn't a list: exit 1" "1" "$RC"
assert_contains "it says so" "didn't print a list of installs" "$ERR"
echo 'not json' > "$LIST"
check
assert_eq "an answer that isn't JSON: exit 1" "1" "$RC"

OUT=$(RELEASE_CLAUDE_BIN="$T/no-such-claude" RELEASE_VERSION=1.4.0 RELEASE_WORKSPACE_ROOT=$WS "$BASH_BIN" "$CHECK" 2>&1)
assert_eq "a claude that isn't there: exit 1" "1" "$?"

echo "== dry run =="
list "$(entry local 1.3.2 "$WS/inst-a")"
D=1 check
assert_eq "a dry run exits 0 whatever the installs" "0" "$RC"
assert_contains "it says what it would read" "would read \`$STUB plugin list --json\`" "$OUT"
assert_eq "and runs no claude" "" "$(cat "$LOG")"

echo "== usage =="
check extra
assert_eq "an argument is a usage error" "2" "$RC"
for v in "" "v1.4.0" "1.4" "main" "1.4.0 && echo x"; do
    V="$v" check
    assert_eq "RELEASE_VERSION [$v] is a usage error" "2" "$RC"
done
R="" check
assert_eq "no workspace root is a usage error" "2" "$RC"
assert_contains "it says so" "not in a niwa workspace" "$ERR"
R="$T/missing" check
assert_eq "a root that isn't a directory is a usage error" "2" "$RC"
D=yes check
assert_eq "a dry-run value other than 0 or 1 is a usage error" "2" "$RC"
assert_eq "no usage error runs claude" "" "$(cat "$LOG")"

echo
echo "release-plugin-pin-check_test.sh: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
