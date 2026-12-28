# koto-test-guard.sh -- sourced by every test suite that runs koto, so no
# suite can write to the caller's koto store or cloud bucket, or push to a
# real repository.
#
# A scratch HOME alone doesn't keep koto off the caller's sessions:
# KOTO_SESSIONS_BASE names a store outright, a run under a koto session
# inherits it and KOTO_TICK_SESSION, KOTO_HOME moves koto's whole root, the
# KOTO_SESSION_* settings choose a cloud backend and its bucket, and the AWS_*
# credentials are the backend's fallback. A review seat that ran a suite from
# a session with those set pushed the suite's sessions to the real bucket
# (shirabe#1288).
#
# CLAUDE_CODE_SESSION_ID goes too. koto 0.37.0 takes an id-shaped value as the
# agent session that decided a gate pass, so a suite run from inside an agent
# session has a decider that CI lacks, and passes locally where CI fails
# (shirabe#1733). A case that passes a gate as the agent sets its own stand-in
# id on that call.
#
# Usage, as the line after the suite's `set` line, with the path to this file
# written relative to the suite's own directory:
#
#     . "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
#
# The `|| exit 1` stops the suite when this file is missing. Once sourced:
#
#   - KOTO_SESSIONS_BASE, KOTO_TICK_SESSION, KOTO_HOME, KOTO_WORKFLOWS_DIR,
#     KOTO_WORKFLOWS_HOST_SESSION, KOTO_ANCHOR, KOTO_DISPATCHER_ANCHOR,
#     CLAUDE_CODE_SESSION_ID, every KOTO_SESSION_* variable and every AWS_*
#     variable are unset;
#   - HOME is a new directory under KOTO_TEST_GUARD_DIR, a directory made
#     here with mkdir under TMPDIR (not with mktemp, so a suite run under a
#     failing mktemp still reaches its own mktemp check). It is named
#     suite-scratch.*, without "koto": suites assert that output naming HOME
#     says nothing about koto;
#   - RUSTUP_HOME and CARGO_HOME name the caller's own .rustup and .cargo, so
#     a suite that builds shirabe uses the toolchain and crates already
#     installed instead of downloading both into the new HOME (shirabe#3078).
#     Each is set on its own, only when it is unset and the directory exists
#     under the caller's HOME. A value the caller set is left as it is. So is
#     an empty one, which rustup and cargo read as unset: they then look in
#     the new HOME, so a caller can still hide either directory by setting
#     its variable empty. scripts/local-ci/env.sh has the same rule but reads
#     empty as unset, so in a local-ci run an empty value hides nothing.
#     The guard points a suite at nothing else in the caller's home. A cargo
#     the suite runs reads the caller's cargo config and credentials there
#     and writes its crate cache there, and `cargo install` would write to
#     its bin. A rustup asked for a missing toolchain installs it in the
#     caller's .rustup, and one that sets a default, updates or removes a
#     toolchain changes the caller's own. A suite that does any of these on
#     purpose, or writes a cargo config, sets the variable to a directory of
#     its own first;
#   - when koto is on PATH, `koto session dir`, run from the suite's current
#     directory so a .koto/config.toml there counts, printed a path under
#     KOTO_TEST_GUARD_DIR. With no koto on PATH there is nothing to ask, and
#     the cleared environment and HOME are what a koto found later sees.
#
#   - GIT_ALLOW_PROTOCOL is `file`, so git refuses every fetch and push whose
#     remote isn't a local path, in the suite and in every script it runs that
#     leaves the variable alone. A suite that runs a pushing script from the
#     checkout, by mistake, fails there instead of writing to the checkout's
#     origin;
#   - a script that sets GIT_ALLOW_PROTOCOL itself, as /coordinate's
#     github-refs.sh and teardown-act.sh do for https, replaces that value, so
#     GIT_EXEC_PATH names a directory of git's own programs in which four are
#     replaced: git-remote-http, git-remote-https, git-remote-ftp and
#     git-remote-ftps, which git starts for a remote with such a URL. Each is
#     a script that says on stderr that this guard blocks the host, and exits
#     128, so no fetch, push or ls-remote of such a remote leaves the machine.
#     It holds whatever HOME, GIT_CONFIG_GLOBAL or other git config a suite
#     sets afterwards, and a suite adds no line for it, but only in a command
#     that inherits GIT_EXEC_PATH. No other program is replaced: what a script
#     reaches over ssh or git:// once it allows them, or with a git program
#     that connects by itself, such as git-imap-send, stays open. With no git
#     on PATH there is nothing to replace, and a git found later keeps its own
#     helpers;
#   - a command that is handed HOME and PATH but neither of those two
#     variables, as one koto runs in the environment it recorded for a session
#     or one started with `env -i`, has only HOME's git config. That sends
#     https reads and pushes of github.com to a proxy on a loopback port
#     nothing listens on, whose name says what blocks them (ktg_git_home,
#     below). Every other host, http:// and ssh are open to such a command.
#     NO_PROXY and no_proxy, which git obeys over a
#     configured proxy, name this machine alone, so a suite's own server on
#     127.0.0.1 is still reached directly. It isn't a URL rewrite
#     (url.<path>.insteadOf): teardown-act.sh pins its URL against one, and one
#     changes what `git remote get-url` answers to the scripts under test;
#   - suite_skip and suite_skip_verdict are defined: this file sources
#     scripts/lib/suite-skip.sh from its own directory, so a suite skips
#     itself with `suite_skip "<reason>"` and no further source line.
#
# Anything else exits the suite 1 with a FAIL line, before the suite's own
# code runs: a variable that can't be unset or set (readonly), a directory that
# can't be made, a git that doesn't name the directory of its programs, a
# `koto session dir` that fails or points anywhere else.
# A suite may set HOME or KOTO_SESSIONS_BASE to its own directory afterwards.
# A suite that sets HOME for a session koto records the environment of calls
#
#     ktg_git_home "$HOME"
#
# on the new HOME: it makes the directory when it is missing and adds the
# proxy setting to its .gitconfig. The shared engine setup
# (testdata/coordinate-engine-lib.sh) and the stand-in hosts
# (testdata/cloud-hosts.sh) do. Nothing makes a suite call it, and one that
# writes another .gitconfig over it loses the setting. A suite that turns
# koto's recorded environment off (scripts/lib/koto-legacy-env.sh) needs no
# such call, unless it is run with SHIRABE_KOTO_LEGACY_ENVIRONMENT=0, which
# leaves that environment on.
#
# KOTO_TEST_GUARD_DIR is removed on exit by the EXIT trap set here. A suite
# with its own exit cleanup hands it to ktg_on_exit instead of setting
# `trap ... EXIT`, which would replace the guard's trap and leave the
# directory under TMPDIR:
#
#     ktg_on_exit 'rm -rf "$T"'
#
# On exit the command runs first, as the suite's own trap would have run it,
# then the directory goes. A later call replaces the command an earlier one
# gave, as a second `trap` would, and keeps the guard's part. The command
# must not call exit, and under `set -e` one that fails ends the trap there
# as it would have ended the suite's own; either way the directory stays.
#
# A suite can also ask that `koto next` settle a background action, by calling
# ktg_settle_background once, after sourcing this file. From koto 0.40.0 a
# default_action with `background: true` (work-on's verification launcher is
# one) is started by one tick and read by a later one: the tick that starts it
# answers an `__action__` condition with status `running` and stops before the
# state's gates. A suite that asks where a submission leads, not how many
# ticks koto takes to say so, calls ktg_settle_background, which defines a
# `koto` function in the suite's shell: for `koto next` it ticks the same
# session again, with no evidence, until the answer is no longer that
# condition, and prints the last answer with its exit status. It gives up
# after KTG_SETTLE_TRIES re-ticks (300, about 30 seconds) and prints the
# running answer as it is. Every other koto command, and a koto older than
# background actions, passes through untouched. A case that has to see the
# tick that starts the run calls `command koto next`. The function reaches
# the suite's own shell and its subshells, not a script the suite runs, which
# calls the koto on PATH as it always did.
#
# It is opt-in because a function named koto changes what `command -v koto`
# prints, from the binary's path to the word koto, and many suites read the
# path that way. A suite that does must not call it. With no koto on PATH the
# call defines nothing, so `command -v koto` still says there is none.
#
# scripts/check-koto-test-guard.sh fails when a suite that names koto doesn't
# source this file before it does, and when a suite that sources it sets its
# own EXIT trap; scripts/check-koto-test-guard_test.sh covers both.
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

_ktg_fail() {
    echo "FAIL: koto-test-guard: $*; no case ran" >&2
    exit 1
}

# suite_skip, for a suite that skips itself (scripts/lib/suite-skip.sh): every
# suite that sources this file has it with no line of its own.
# shellcheck source=scripts/lib/suite-skip.sh
. "$(dirname "${BASH_SOURCE[0]}")/suite-skip.sh" || _ktg_fail "could not source $(dirname "${BASH_SOURCE[0]}")/suite-skip.sh"

_ktg_cleanup() {
    case "${KOTO_TEST_GUARD_DIR:-}" in */suite-scratch.*) rm -rf "$KOTO_TEST_GUARD_DIR" ;; esac
}

# ktg_on_exit <command>: run <command> on exit, then remove the guard's
# directory (see the header).
ktg_on_exit() {
    if [ "$#" -ne 1 ]; then
        echo "FAIL: koto-test-guard: ktg_on_exit takes one command, got $#" >&2
        exit 1
    fi
    trap "$1
_ktg_cleanup" EXIT
}

# ktg_git_home <home>: keep git under that HOME off github.com (see the
# header). Nothing listens on port 1; a .localhost name is the loopback address.
ktg_git_home() {
    mkdir -p "$1" && printf '[http "https://github.com/"]\n\tproxy = http://koto-test-guard-blocks-github.com.localhost:1\n' >> "$1/.gitconfig" \
        || _ktg_fail "could not write $1/.gitconfig"
}

# _ktg_git_exec: point GIT_EXEC_PATH at git's own programs with the four
# git-remote-* ones for http and ftp replaced (see the header). No git, no
# change; a git that can't say where they are stops the suite.
_ktg_git_exec() {
    local real dir="$KOTO_TEST_GUARD_DIR/git-exec" h
    type -P git >/dev/null || return 0
    real=$(git --exec-path 2>/dev/null) && [ -d "$real" ] || _ktg_fail "git --exec-path named no directory: [$real]"
    mkdir "$dir" && ln -s "$real"/* "$dir/" || _ktg_fail "could not fill $dir"
    # git calls a helper with the remote and its URL. A URL can carry a
    # credential, so only its host and port are shown: what stands before the
    # first /, ? or #, and after an @.
    cat > "$KOTO_TEST_GUARD_DIR/git-remote-blocked" <<'BLOCKED'
#!/bin/sh
u=${2-${1-}}; u=${u#*://}; u=${u%%[/?#]*}; u=${u##*@}
echo "koto-test-guard.sh: blocked git's request to $u: a test suite reads and pushes to no network host" >&2
exit 128
BLOCKED
    chmod +x "$KOTO_TEST_GUARD_DIR/git-remote-blocked" || _ktg_fail "could not write the blocked git helper"
    for h in http https ftp ftps; do
        ln -sf "$KOTO_TEST_GUARD_DIR/git-remote-blocked" "$dir/git-remote-$h" || _ktg_fail "could not replace git-remote-$h"
    done
    export GIT_EXEC_PATH="$dir" || _ktg_fail "GIT_EXEC_PATH could not be set"
}

# ktg_settle_background: see the header.
ktg_settle_background() {
type -P koto >/dev/null || return 0
koto() {
    if [ "${1:-}" != next ]; then
        command koto "$@"
        return
    fi
    local _ktg_o _ktg_rc _ktg_s="${2:-}" _ktg_keep="" _ktg_a _ktg_n=0
    _ktg_o=$(command koto "$@")
    _ktg_rc=$?
    for _ktg_a in "$@"; do
        [ "$_ktg_a" = --no-cleanup ] && _ktg_keep=--no-cleanup
    done
    case "$_ktg_s" in ''|-*) _ktg_n=${KTG_SETTLE_TRIES:-300} ;; esac
    while [ "$_ktg_n" -lt "${KTG_SETTLE_TRIES:-300}" ]; do
        case "$_ktg_o" in
            *'"name":"__action__"'*'"status":"running"'*) ;;
            *) break ;;
        esac
        sleep 0.1
        # $_ktg_keep is empty or one flag, so it is left unquoted.
        _ktg_o=$(command koto next "$_ktg_s" $_ktg_keep)
        _ktg_rc=$?
        _ktg_n=$((_ktg_n + 1))
    done
    [ -z "$_ktg_o" ] || printf '%s\n' "$_ktg_o"
    return "$_ktg_rc"
}
}

for _ktg_v in KOTO_SESSIONS_BASE KOTO_TICK_SESSION KOTO_HOME KOTO_WORKFLOWS_DIR \
    KOTO_WORKFLOWS_HOST_SESSION KOTO_ANCHOR KOTO_DISPATCHER_ANCHOR CLAUDE_CODE_SESSION_ID \
    $(env | sed -n 's/^\(KOTO_SESSION_[A-Za-z0-9_]*\)=.*/\1/p; s/^\(AWS_[A-Za-z0-9_]*\)=.*/\1/p'); do
    unset "$_ktg_v" || _ktg_fail "$_ktg_v could not be unset"
done
_ktg_left=$(env | sed -n -E 's/^(KOTO_SESSIONS_BASE|KOTO_TICK_SESSION|KOTO_HOME|KOTO_SESSION_[A-Za-z0-9_]*|AWS_[A-Za-z0-9_]*)=.*/\1/p')
[ -z "$_ktg_left" ] || _ktg_fail "still set after unset: $(printf '%s ' $_ktg_left)"

_ktg_tmp=${TMPDIR:-/tmp}
_ktg_tmp=${_ktg_tmp%/}
_ktg_dir=""
for _ktg_try in 1 2 3 4 5; do
    _ktg_dir="$_ktg_tmp/suite-scratch.$$.$RANDOM"
    mkdir -m 700 "$_ktg_dir" && break
    _ktg_dir=""
done
[ -n "$_ktg_dir" ] || _ktg_fail "could not make a directory under $_ktg_tmp"
KOTO_TEST_GUARD_DIR=$(cd -P "$_ktg_dir" && pwd -P)
case "$KOTO_TEST_GUARD_DIR" in
    */suite-scratch.*) ;;
    *) _ktg_fail "could not resolve $_ktg_dir" ;;
esac
trap _ktg_cleanup EXIT
# The caller's toolchain, while HOME is still the caller's (see the header).
# HOME may be unset, and the suite may run under set -u. ${VAR+set}, not
# ${VAR:-}: an empty value is the caller's choice to keep the directory hidden.
if [ -z "${RUSTUP_HOME+set}" ] && [ -n "${HOME:-}" ] && [ -d "$HOME/.rustup" ]; then
    export RUSTUP_HOME="$HOME/.rustup" || _ktg_fail "RUSTUP_HOME could not be set"
fi
if [ -z "${CARGO_HOME+set}" ] && [ -n "${HOME:-}" ] && [ -d "$HOME/.cargo" ]; then
    export CARGO_HOME="$HOME/.cargo" || _ktg_fail "CARGO_HOME could not be set"
fi
export GIT_ALLOW_PROTOCOL=file || _ktg_fail "GIT_ALLOW_PROTOCOL could not be set"
export HOME="$KOTO_TEST_GUARD_DIR/home" || _ktg_fail "HOME could not be set"
mkdir "$HOME" || _ktg_fail "could not make $HOME"
ktg_git_home "$HOME"
export NO_PROXY=localhost,127.0.0.1 no_proxy=localhost,127.0.0.1 \
    || _ktg_fail "NO_PROXY or no_proxy could not be set"
_ktg_git_exec

if command -v koto >/dev/null; then
    _ktg_out=$(koto session dir koto-test-guard-probe 2>&1) \
        || _ktg_fail "koto session dir failed: [$_ktg_out]"
    case "$_ktg_out" in
        "$KOTO_TEST_GUARD_DIR"/*) ;;
        *) _ktg_fail "koto's session directory is not under $KOTO_TEST_GUARD_DIR: [$_ktg_out]" ;;
    esac
fi

unset _ktg_v _ktg_left _ktg_tmp _ktg_dir _ktg_try _ktg_out
