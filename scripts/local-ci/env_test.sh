#!/usr/bin/env bash
# env_test.sh -- does scripts/local-ci/env.sh build the unit environment its
# declaration states, and refuse the names a map may not set?
#
# Sources the library and calls its functions; no repository and no network.
#
# Usage: env_test.sh
# Exit codes: 0 all pass, 1 any failed, 2 a missing tool.
#
# Bash 3.2: no associative arrays, no mapfile.

set -uo pipefail

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)
LIB="$SCRIPT_DIR/env.sh"

command -v jq >/dev/null 2>&1 || { echo "env_test: jq is not on PATH" >&2; exit 2; }

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $*"; PASS_COUNT=$((PASS_COUNT+1)); }
fail() { echo "FAIL: $*"; FAIL_COUNT=$((FAIL_COUNT+1)); }

WORKDIR=$(mktemp -d "${TMPDIR:-/tmp}/local-ci-env-test.XXXXXX") || exit 2
WORKDIR=$(CDPATH='' cd "$WORKDIR" && pwd -P) || exit 2
trap 'rm -rf "$WORKDIR"' EXIT

echo "--- sourcing"
SOURCED=$(env -i PATH="$PATH" bash --norc -uc '. "$1"' _ "$LIB" 2>&1 </dev/null)
RC=$?
if [ "$RC" -eq 0 ] && [ -z "$SOURCED" ]; then pass "sourcing alone, under set -u, exits 0 and prints nothing"
else fail "sourcing alone: rc $RC, output [$SOURCED]"; fi
# shellcheck source=env.sh
. "$LIB" || { echo "env_test: could not source env.sh" >&2; exit 1; }

# entry <name>: the value LCI_ENV holds for the name, or the word (unset).
entry() {
    local e
    for e in "${LCI_ENV[@]}"; do
        case "$e" in "$1="*) printf '%s\n' "${e#*=}"; return 0 ;; esac
    done
    echo "(unset)"
}
# names: the names of LCI_ENV, in order, on one line.
names() {
    local e out=""
    for e in "${LCI_ENV[@]}"; do out="$out${e%%=*} "; done
    printf '%s\n' "$out"
}

echo "--- the declaration"
case " $LCI_ENV_FIXED " in
    *" CI=true "*) pass "the declaration sets the CI indicator" ;;
    *) fail "LCI_ENV_FIXED has no CI=true: [$LCI_ENV_FIXED]" ;;
esac
if [ "$LCI_ENV_MASK" = 0022 ]; then pass "the declared mask is 0022"
else fail "the declared mask is $LCI_ENV_MASK"; fi

echo "--- reserved names"
for n in PATH HOME TMPDIR BASH_ENV ENV LD_PRELOAD LD_LIBRARY_PATH DYLD_INSERT_LIBRARIES DYLD_LIBRARY_PATH; do
    if lci_env_reserved "$n"; then pass "$n is reserved"
    else fail "$n is not reserved"; fi
done
for n in CI GITHUB_ACTIONS KOTO_DECIDER PATHS MY_HOME LDFLAGS ENVIRONMENT; do
    if lci_env_reserved "$n"; then fail "$n is reserved"
    else pass "$n is a name a map may set"; fi
done
if GOT=$(lci_env_refused '{"A": "1", "LD_PRELOAD": "x.so", "B": "2"}') && [ "$GOT" = LD_PRELOAD ]; then
    pass "an object that sets a reserved name is refused, naming it"
else fail "refused printed [$GOT]"; fi
if GOT=$(lci_env_refused '{"A": "1", "B": "2"}'); then fail "an object with no reserved name was refused: [$GOT]"
else pass "an object with no reserved name is accepted"; fi
if lci_env_refused '{}' >/dev/null; then fail "an empty object was refused"
else pass "an empty object is accepted"; fi
GOT=$(lci_env_refused '{"A": ')
RC=$?
if [ "$RC" -eq 2 ] && [ -z "$GOT" ]; then pass "an object that can't be read returns 2, apart from refused and accepted"
else fail "unreadable object: rc $RC [$GOT]"; fi
GOT=$(lci_env_refused '["PATH"]')
RC=$?
if [ "$RC" -eq 2 ]; then pass "a value that is no object returns 2 too, never accepted"
else fail "an array was accepted: rc $RC [$GOT]"; fi
GOT=$(PATH=/nonexistent lci_env_refused '{"A": "1"}')
RC=$?
if [ "$RC" -eq 2 ]; then pass "without jq the answer is 2, not accepted"
else fail "without jq: rc $RC [$GOT]"; fi
# Nothing to read is not an object with no reserved name: a caller whose own
# read of the object failed hands over an empty string.
GOT=$(lci_env_refused '')
RC=$?
if [ "$RC" -eq 2 ] && [ -z "$GOT" ]; then pass "an empty string returns 2, never accepted"
else fail "an empty string was accepted: rc $RC [$GOT]"; fi
# A temporary directory nothing can be written to. Before 5.1 bash writes a
# here-document to a file, so a check that walks the names through one walks
# none of them when the file can't be made. bash 3.2 takes no notice of
# TMPDIR for that file, so there, on 5.1 and later, and as root, this case
# runs as any other; the check itself now needs no file.
FULL_TMP="$WORKDIR/full-tmp"
mkdir -p "$FULL_TMP"
chmod 0555 "$FULL_TMP"
GOT=$(TMPDIR="$FULL_TMP" lci_env_refused '{"A": "1", "LD_PRELOAD": "x.so"}' 2>/dev/null)
RC=$?
chmod 0755 "$FULL_TMP"
if [ "$RC" -ne 1 ]; then pass "with a temporary directory that can't be written to, a reserved name is not accepted"
else fail "an unwritable TMPDIR let a reserved name through: rc $RC [$GOT]"; fi

echo "--- the search path"
CARGO_BIN="/srv/toolchains/cargo/bin"
GOT=$(lci_env_path linux "/opt/tools/bin"$'\n'"$CARGO_BIN")
if [ "$GOT" = "/opt/tools/bin:$CARGO_BIN:$LCI_ENV_SYSTEM_PATH_LINUX" ]; then
    pass "the search path is the tool directories, in order, then the system directories"
else fail "path: [$GOT]"; fi
GOT=$(lci_env_path macos "")
if [ "$GOT" = "$LCI_ENV_SYSTEM_PATH_MACOS" ]; then pass "with no tool directory the path is the platform's system directories"
else fail "macos path: [$GOT]"; fi
GOT=$(lci_env_path linux "/usr/bin"$'\n'"/opt/a"$'\n'"/opt/a"$'\n'"relative/dir"$'\n'"/has:colon")
if [ "$GOT" = "/opt/a:$LCI_ENV_SYSTEM_PATH_LINUX" ]; then
    pass "a directory is listed once, and a system, relative or colon-holding one adds nothing"
else fail "deduplicated path: [$GOT]"; fi
GOT=$(PATH="/custom/caller/bin:$PATH"; lci_env_path linux "/opt/a")
case ":$GOT:" in
    *":/custom/caller/bin:"*) fail "a directory of the caller's search path is in the unit's" ;;
    *) pass "the caller's own search path is not carried over" ;;
esac

echo "--- the declared set"
RUN="$WORKDIR/run"
mkdir "$RUN"
export HOME="$WORKDIR/home"
mkdir -p "$HOME"
unset RUSTUP_HOME CARGO_HOME CARGO_BUILD_JOBS
lci_env_start "$RUN" linux "/opt/a" ""
RC=$?
EXPECTED=""
for pair in $LCI_ENV_FIXED; do EXPECTED="$EXPECTED${pair%%=*} "; done
for n in ${LCI_ENV_LOCALE_NAMES:-}; do EXPECTED="$EXPECTED$n "; done
for pair in $LCI_ENV_RUN_DIRS; do EXPECTED="$EXPECTED${pair%%=*} "; done
EXPECTED="${EXPECTED}PATH "
if [ "$RC" -eq 0 ] && [ "$(names)" = "$EXPECTED" ]; then
    pass "the set is the fixed entries, the locale, the run directories and the search path, and nothing else"
else fail "rc $RC, names [$(names)], expected [$EXPECTED]"; fi
if [ "$(entry TZ)" = UTC ]; then pass "the time zone is fixed at UTC"
else fail "TZ is [$(entry TZ)], the host's zone and not UTC as on a hosted run"; fi

echo "--- the locale"
# A stand-in `locale` whose list the case chooses.
LOCALE_BIN="$WORKDIR/locale-bin"
mkdir -p "$LOCALE_BIN"
# locale_lists <name>...: makes `locale -a` print those names.
locale_lists() {
    { echo '#!/bin/sh'; printf 'echo "%s"\n' "$@"; } > "$LOCALE_BIN/locale"
    chmod +x "$LOCALE_BIN/locale"
}
locale_lists C C.utf8 POSIX
GOT=$(PATH="$LOCALE_BIN:$PATH"; lci_env_locale)
if [ "$GOT" = C.UTF-8 ]; then pass "a host that lists C.utf8 gets C.UTF-8"
else fail "locale on a host with C.utf8: [$GOT]"; fi
locale_lists C C.UTF-8 en_US.UTF-8
GOT=$(PATH="$LOCALE_BIN:$PATH"; lci_env_locale)
if [ "$GOT" = C.UTF-8 ]; then pass "a host that lists C.UTF-8 gets C.UTF-8"
else fail "locale on a host with C.UTF-8: [$GOT]"; fi
locale_lists C POSIX en_US.UTF-8
GOT=$(PATH="$LOCALE_BIN:$PATH"; lci_env_locale)
if [ "$GOT" = C ]; then pass "a host without C.UTF-8, an older macOS say, falls back to C"
else fail "locale on a host without C.UTF-8: [$GOT]"; fi
if (PATH="$LOCALE_BIN:$PATH"; lci_env_start "$RUN" linux "" "" && [ "$(entry LANG)" = C ] && [ "$(entry LC_ALL)" = C ] && [ "$LCI_ENV_LOCALE_USED" = C ]); then
    pass "the fallback is what LANG and LC_ALL carry, and LCI_ENV_LOCALE_USED says which was used"
else fail "the set does not carry the fallback locale"; fi
rm -f "$LOCALE_BIN/locale"
EMPTY_BIN="$WORKDIR/empty-bin"
mkdir -p "$EMPTY_BIN"
GOT=$(PATH="$EMPTY_BIN"; lci_env_locale)
if [ "$GOT" = C ]; then pass "a host with no locale program falls back to C"
else fail "locale with no locale program: [$GOT]"; fi
lci_env_start "$RUN" linux "/opt/a" ""
if [ "$(entry LANG)" = "$(lci_env_locale)" ] && [ "$(entry LC_ALL)" = "$(lci_env_locale)" ]; then
    pass "LANG and LC_ALL are the locale this host has"
else fail "LANG [$(entry LANG)] LC_ALL [$(entry LC_ALL)], host locale [$(lci_env_locale)]"; fi

echo "--- the directories a unit is given"
# The runner makes a unit's directory anew for each unit, so the set only
# names the directories and lci_env_dirs makes them.
if [ -z "$(ls -A "$RUN")" ]; then pass "lci_env_start makes nothing in the unit's directory"
else fail "lci_env_start made [$(ls -A "$RUN")]"; fi
lci_env_dirs "$RUN"
RC=$?
OK=1
for pair in $LCI_ENV_RUN_DIRS; do
    [ -d "$RUN/${pair#*=}" ] || OK=0
    [ "$(entry "${pair%%=*}")" = "$RUN/${pair#*=}" ] || OK=0
done
if [ "$RC" -eq 0 ] && [ "$OK" -eq 1 ] && [ -z "$(find "$RUN" -type f)" ]; then pass "lci_env_dirs makes each declared directory, empty, where the set names it"
else fail "lci_env_dirs: rc $RC [$(ls -A "$RUN")]"; fi
: > "$WORKDIR/not-a-dir"
if ! lci_env_dirs "$WORKDIR/not-a-dir" 2>/dev/null; then pass "lci_env_dirs returns nonzero when a directory can't be made"
else fail "lci_env_dirs made directories under a file"; fi
OK=1
for pair in $LCI_ENV_FIXED; do
    [ "$(entry "${pair%%=*}")" = "${pair#*=}" ] || OK=0
done
if [ "$OK" -eq 1 ]; then pass "each fixed entry has its declared value"
else fail "fixed entries: [${LCI_ENV[*]}]"; fi
OK=1
for pair in $LCI_ENV_RUN_DIRS; do
    [ "$(entry "${pair%%=*}")" = "$RUN/${pair#*=}" ] && [ -d "$RUN/${pair#*=}" ] || OK=0
done
if [ "$OK" -eq 1 ]; then pass "each run directory variable names a directory made inside the run directory"
else fail "run directories: [${LCI_ENV[*]}]"; fi
if [ "$(entry PATH)" = "/opt/a:$LCI_ENV_SYSTEM_PATH_LINUX" ] && [ "$LCI_ENV_PATH" = "$(entry PATH)" ]; then
    pass "PATH is the built search path, also left in LCI_ENV_PATH"
else fail "PATH [$(entry PATH)], LCI_ENV_PATH [$LCI_ENV_PATH]"; fi

echo "--- the toolchain manager's home variables"
if [ "$(entry RUSTUP_HOME)" = "(unset)" ] && [ "$(entry CARGO_HOME)" = "(unset)" ]; then
    pass "with no value and no directory, neither toolchain home variable is passed"
else fail "toolchain homes: [${LCI_ENV[*]}]"; fi
mkdir "$HOME/.rustup"
export CARGO_HOME="$WORKDIR/elsewhere/cargo"
lci_env_start "$RUN" linux "" ""
if [ "$(entry RUSTUP_HOME)" = "$HOME/.rustup" ]; then pass "a default toolchain home that exists is passed"
else fail "RUSTUP_HOME [$(entry RUSTUP_HOME)]"; fi
if [ "$(entry CARGO_HOME)" = "$WORKDIR/elsewhere/cargo" ]; then pass "a toolchain home the caller set is passed as set"
else fail "CARGO_HOME [$(entry CARGO_HOME)]"; fi
unset CARGO_HOME
rmdir "$HOME/.rustup"

echo "--- the build job limit"
if [ "$(entry CARGO_BUILD_JOBS)" = "(unset)" ]; then pass "with no job limit set, none is passed"
else fail "CARGO_BUILD_JOBS [$(entry CARGO_BUILD_JOBS)] passed though the caller set none"; fi
export CARGO_BUILD_JOBS=4
ERR=$(lci_env_start "$RUN" linux "" "" 2>&1 >/dev/null)
lci_env_start "$RUN" linux "" "" 2>/dev/null
if [ "$(entry CARGO_BUILD_JOBS)" = 4 ] && [ -z "$ERR" ]; then pass "a whole-number job limit the caller set is passed as set, saying nothing"
else fail "CARGO_BUILD_JOBS [$(entry CARGO_BUILD_JOBS)], stderr [$ERR]"; fi
for bad in four 0 04 -2 2.5 '4 ' 10000 '$(id)'; do
    export CARGO_BUILD_JOBS="$bad"
    ERR=$(lci_env_start "$RUN" linux "" "" 2>&1 >/dev/null)
    lci_env_start "$RUN" linux "" "" 2>/dev/null
    if [ "$(entry CARGO_BUILD_JOBS)" = "(unset)" ] && grep -q 'CARGO_BUILD_JOBS is not a whole number' <<<"$ERR"; then
        pass "a job limit of [$bad] is left out, and stderr says so"
    else fail "job limit [$bad]: entry [$(entry CARGO_BUILD_JOBS)], stderr [$ERR]"; fi
done
export CARGO_BUILD_JOBS=""
ERR=$(lci_env_start "$RUN" linux "" "" 2>&1 >/dev/null)
lci_env_start "$RUN" linux "" "" 2>/dev/null
if [ "$(entry CARGO_BUILD_JOBS)" = "(unset)" ] && [ -z "$ERR" ]; then pass "an empty job limit reads as unset, saying nothing"
else fail "empty job limit: entry [$(entry CARGO_BUILD_JOBS)], stderr [$ERR]"; fi
unset CARGO_BUILD_JOBS

echo "--- shared build output"
lci_env_start "$RUN" linux "" "$WORKDIR/shared"
if [ "$(entry "$LCI_ENV_SHARED_BUILD")" = "$WORKDIR/shared" ]; then pass "the shared build directory is passed in its variable"
else fail "shared build: [${LCI_ENV[*]}]"; fi
lci_env_start "$RUN" linux "" ""
if [ "$(entry "$LCI_ENV_SHARED_BUILD")" = "(unset)" ]; then pass "without one the variable is not set"
else fail "shared build variable set without a directory"; fi

echo "--- map entries over the set"
BEFORE=${#LCI_ENV[@]}
lci_env_overlay '{"KOTO_DECIDER": "off", "CI": "false", "SPACED": "two words"}'
if [ "$(entry KOTO_DECIDER)" = off ] && [ "$(entry SPACED)" = "two words" ]; then
    pass "a map entry is added, a value with a space whole"
else fail "overlay: [${LCI_ENV[*]}]"; fi
if [ "$(entry CI)" = false ] && [ "${#LCI_ENV[@]}" -eq $((BEFORE + 2)) ]; then
    pass "a map entry of an existing name replaces it in place"
else fail "replace: ${#LCI_ENV[@]} entries, CI [$(entry CI)]"; fi
lci_env_overlay '{"KOTO_DECIDER": "on"}'
if [ "$(entry KOTO_DECIDER)" = on ]; then pass "a later entry replaces an earlier one of the same name"
else fail "later overlay: [$(entry KOTO_DECIDER)]"; fi
lci_env_overlay '{}'
if [ "${#LCI_ENV[@]}" -eq $((BEFORE + 2)) ]; then pass "an empty object changes nothing"
else fail "an empty overlay changed the set"; fi

echo "--- printing"
LCI_ENV=("A=1" "B=two words")
GOT=$(lci_env_print)
if [ "$GOT" = "local-ci: env A=1"$'\n'"local-ci: env B=two words" ]; then pass "the set prints one line per variable"
else fail "print: [$GOT]"; fi
GOT=$(lci_env_print " (unit x)")
if [ "$GOT" = "local-ci: env A=1 (unit x)"$'\n'"local-ci: env B=two words (unit x)" ]; then pass "a suffix marks whose entries they are"
else fail "print with suffix: [$GOT]"; fi

echo "--- what a program started with the set sees"
lci_env_start "$RUN" linux "" ""
export LOCAL_CI_PROBE=1
SEEN=$(/usr/bin/env -i "${LCI_ENV[@]}" /usr/bin/env)
case "$SEEN" in
    *LOCAL_CI_PROBE*) fail "a variable of the caller reached the program" ;;
    *) pass "a variable of the caller does not reach a program started with the set" ;;
esac
if [ "$(sort <<<"$SEEN")" = "$(printf '%s\n' "${LCI_ENV[@]}" | sort)" ]; then
    pass "the program's environment is the set exactly"
else fail "program saw [$SEEN]"; fi

echo
echo "env_test.sh: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
