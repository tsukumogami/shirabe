#!/usr/bin/env bash
# cargo-test-runner_test.sh -- cargo starts its test programs through
# scripts/lib/cargo-test-runner.sh, so a test that reaches the real gh fails.
#
# The runner's own cases, on stand-in programs, are in suite-run_test.sh. This
# one goes through cargo: a crate with nothing to download, under a copy of
# this repository's .cargo/config.toml, whose one test calls gh and ignores the
# answer. It is a suite of its own because suite-run_test.sh also runs on
# the bash 3.2 floor, where nothing promises a cargo. Without cargo it skips
# itself, which a launcher reports, and fails in CI.
#
# Usage: bash scripts/lib/cargo-test-runner_test.sh
set -uo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../.." && pwd)
. "$HERE/suite-skip.sh" || exit 1
command -v cargo >/dev/null 2>&1 || suite_skip "cargo is not on PATH"

T=$(mktemp -d "${TMPDIR:-/tmp}/cargo-test-runner-test.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT
FAIL=0
ok() { printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n' "$1"; printf '%s\n' "${2-}" | sed 's/^/     /'; }

# A pretend real gh, which records its calls and must never get one.
mkdir -p "$T/realgh"
printf '#!/bin/sh\necho "$*" >> "%s/realgh/calls"\n' "$T" > "$T/realgh/gh"
chmod +x "$T/realgh/gh"
: > "$T/realgh/calls"

C="$T/crate"
mkdir -p "$C/.cargo" "$C/scripts/lib/stand-in-gh" "$C/src" "$C/tests"
cp "$REPO/.cargo/config.toml" "$C/.cargo/" || exit 1
cp -p "$HERE/cargo-test-runner.sh" "$HERE/suite-run.sh" "$HERE/suite-slice.sh" "$HERE/suite-skip.sh" "$C/scripts/lib/" || exit 1
cp -p "$HERE/stand-in-gh/gh" "$C/scripts/lib/stand-in-gh/" || exit 1
printf '[package]\nname = "gh-probe"\nversion = "0.0.0"\nedition = "2021"\n' > "$C/Cargo.toml"
: > "$C/src/lib.rs"
cat > "$C/tests/calls.rs" <<'EOF'
#[test]
fn ignores_the_refusal() {
    let _ = std::process::Command::new("gh").args(["api", "user"]).output();
}
EOF
cat > "$C/tests/stands_in.rs" <<'EOF'
#[test]
fn has_a_stand_in() {
    let dir = concat!(env!("CARGO_MANIFEST_DIR"), "/scripts/lib/stand-in-gh");
    let path = format!("{}:{}", dir, std::env::var("PATH").unwrap());
    let out = std::process::Command::new("gh").args(["api", "user"]).env("PATH", path).output().unwrap();
    assert_eq!(out.status.code(), Some(1));
}
EOF
# run_probe <test>: `cargo test` on that test program; output in $T/out. The
# pretend gh is first on PATH. The build folder is named, so that no setting of
# the caller's or of a cargo config can put this build in the workspace's.
run_probe() {
    (cd "$C" && env -u CARGO_BUILD_TARGET -u RUSTFLAGS -u SHIRABE_TEST_REAL_GH PATH="$T/realgh:$PATH" \
        CARGO_TARGET_DIR="$C/target" cargo test --offline --test "$1") >"$T/out" 2>&1
    RC=$?
}

run_probe calls
if [ $RC -ne 0 ] && grep -q '1 passed; 0 failed' "$T/out" && grep -q 'reached the real gh' "$T/out" \
    && grep -q 'gh api user' "$T/out"; then
    ok "cargo test: a test that calls gh and passes fails the run, naming the call"
else
    bad "cargo test: a test that calls gh and passes fails the run, naming the call" "exit $RC; $(cat "$T/out")"
fi
run_probe stands_in
if [ $RC -eq 0 ] && grep -q '1 passed; 0 failed' "$T/out"; then
    ok "cargo test: a test with a stand-in passes"
else
    bad "cargo test: a test with a stand-in passes" "exit $RC; $(cat "$T/out")"
fi
if [ ! -s "$T/realgh/calls" ]; then
    ok "no call got past the guard"
else
    bad "no call got past the guard" "$(cat "$T/realgh/calls")"
fi

[ "$FAIL" -eq 0 ]
