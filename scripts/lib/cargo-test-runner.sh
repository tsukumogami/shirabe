#!/usr/bin/env bash
# cargo-test-runner.sh -- the program cargo starts each test program through
# (.cargo/config.toml), so a test that reaches the real gh fails the run.
#
# Tests don't depend on GitHub or on the caller's sign-in. A test program runs
# under the gh guard of scripts/lib/suite-run.sh: the first `gh` on PATH
# records its arguments and refuses, and the GitHub tokens are unset. When the
# program ends, a recorded call fails it even if every test passed, because the
# validator takes a refused `gh auth status` as a reason to skip a check. The
# report names the test program and the arguments, not the single test.
#
# A test whose program can reach gh puts a stand-in first on PATH:
# crates/shirabe/tests/gh_support/mod.rs. One that needs the real gh runs
# the one at SHIRABE_TEST_REAL_GH (empty when there is none), with the reason
# written beside the call. It signs in with gh's stored sign-in, or with a token
# the person running it sets under a name that test chooses. A test program
# started without cargo (target/debug/deps/<name>-<hash>) has no guard.
#
# `cargo run` comes through here too, and is handed straight over: this script
# becomes the program, with the environment, arguments, exit status and signals
# it would have had. A test program is told from it by its name, which ends in
# cargo's 16-digit hash (a doc test's is rust_out), or by nextest's NEXTEST.
#
# Exit status: the test program's own, or 1 when it passed and a call was
# recorded, or when the guard can't be set up. A test program that a signal
# ended ends this script by the same signal. The test program is in this
# script's process group and keeps its stdin, so Ctrl-C and a signal to the
# group reach it as before; a signal sent to this script alone does not.
#
# bash 3.2 floor.
set -u

[ $# -gt 0 ] || { echo "cargo-test-runner: cargo starts this with a program" >&2; exit 2; }

name=${1##*/}
if [ -z "${NEXTEST:-}" ] && ! [[ $name =~ -[0-9a-f]{16}$ || $name == rust_out* ]]; then
    exec "$@"
fi

SCRATCH=$(mktemp -d "${TMPDIR:-/tmp}/cargo-test-gh.XXXXXX") || {
    echo "cargo-test-runner: no temporary directory for the gh guard; $name was not run" >&2
    exit 1
}
trap 'rm -rf "$SCRATCH"' EXIT
# shellcheck source=scripts/lib/suite-run.sh
if ! . "$(dirname "${BASH_SOURCE[0]}")/suite-run.sh" || ! suite_run_gh_guard "$SCRATCH/gh"; then
    echo "cargo-test-runner: the gh guard could not be set up; $name was not run" >&2
    exit 1
fi

"$@"
rc=$?

calls=$(suite_run_gh_calls "$SCRATCH/gh")
# The one exception. The unit tests of shirabe-validate call validate_file in
# their own process, and it builds a GitHub client, which runs `gh auth
# status`, for every plan and roadmap. They get the recorder's refusal, never
# the real gh, and nothing but that one call is let through. Remove this once
# the program builds its GitHub client only when a read needs it.
case "$name" in
    shirabe_validate-*) calls=$(printf '%s\n' "$calls" | grep -vx 'gh auth status') ;;
esac
if [ -n "$calls" ]; then
    {
        echo "cargo-test-runner: $name reached the real gh:"
        printf '%s\n' "$calls" | sort | uniq -c
        echo "Give the test a stand-in (crates/shirabe/tests/gh_support/mod.rs)."
    } >&2
    [ "$rc" -ne 0 ] || rc=1
fi

# bash reports a program ended by signal n as 128+n.
if [ "$rc" -gt 128 ] && [ "$rc" -le 159 ]; then
    rm -rf "$SCRATCH"
    trap - EXIT
    kill -"$((rc - 128))" $$
fi
exit "$rc"
