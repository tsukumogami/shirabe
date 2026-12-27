#!/usr/bin/env bash
# retry-download_test.sh -- checks .github/actions/setup-suites/retry-download.sh,
# the helper the setup-suites and setup-floor-koto actions and
# build-and-test.yml run their tool downloads through.
#
# Sources the helper, stubs the command and `sleep`, and checks attempt
# counts, the pauses, the three message forms, exit status, the happy path's
# silence, injection, escaping, and that a command argument never reaches the
# helper's own output. The stub `sleep` moves a clock, so the default pauses are
# also held to the outage they are meant to outlast, two minutes, without the
# suite waiting for any of it. Also runs the executed form for exit status and
# usage.
#
# Then runs the pause step of the tsuku pair in every action that has one,
# which can't go through the helper, and holds it to the helper's window. It
# fails when fewer than two actions have the step.
#
# Then runs the setup-suites action's yq step against a stubbed download: the
# file and checksum tool each runner gets, a wrong checksum, and the runners
# it refuses.
#
# Usage: bash scripts/retry-download_test.sh   (exit 0 when every case passes)

set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
helper="$root/.github/actions/setup-suites/retry-download.sh"
work=$(mktemp -d "${TMPDIR:-/tmp}/retry-download-test.XXXXXX") || { echo "retry-download_test: no temporary directory" >&2; exit 1; }
trap 'rm -rf "$work"' EXIT

# shellcheck source=SCRIPTDIR/../.github/actions/setup-suites/retry-download.sh
. "$helper"

failures=0
fail() {
  echo "FAIL: $1"
  failures=$((failures + 1))
}
pass() {
  echo "PASS: $1"
}

# The stubs. `sleep` records its argument and moves the clock on by it instead
# of sleeping. `flaky` fails until its call count reaches SUCCEED_ON (0:
# never), exiting with FAIL_STATUS, and prints nothing. `outage` fails while
# the clock is short of OUTAGE_SECS, as a download does while its server is
# down. The counts are in files, since the helper runs in a subshell, and are
# read with `read`, which starts no process.
sleep() {
  local now
  echo "$1" >> "$work/sleeps"
  read -r now < "$work/clock"
  echo "$((now + $1))" > "$work/clock"
}
outage() {
  local now
  read -r now < "$work/clock"
  [ "$now" -ge "$OUTAGE_SECS" ]
}
flaky() {
  local n
  read -r n < "$work/calls"
  n=$((n + 1))
  echo "$n" > "$work/calls"
  if [ "${SUCCEED_ON:-0}" -ne 0 ] && [ "$n" -ge "$SUCCEED_ON" ]; then
    return 0
  fi
  return "${FAIL_STATUS:-1}"
}

# joined <file>: its lines, space-joined, in the variable of that name.
joined() {
  local line
  joined=""
  while read -r line; do
    joined="$joined${joined:+ }$line"
  done < "$1"
}

# run_case <succeed_on> [args to retry_download after the command]...
# Sets: out (the helper's output), status, calls, sleeps (space-joined),
# waited (the pauses' total, in seconds).
run_case() {
  SUCCEED_ON=$1
  shift
  echo 0 > "$work/calls"
  echo 0 > "$work/clock"
  : > "$work/sleeps"
  status=0
  out=$(retry_download "$@") || status=$?
  read -r calls < "$work/calls"
  read -r waited < "$work/clock"
  joined "$work/sleeps"
  sleeps=$joined
}

expect_eq() {
  if [ "$2" = "$3" ]; then
    pass "$1"
  else
    fail "$1: got [$2], want [$3]"
  fi
}

unset CI_INJECT_DOWNLOAD_FAILURE RETRY_DOWNLOAD_PAUSES

# Success on the first attempt: one call, no pause, no output.
run_case 1 tool 1.0 flaky
expect_eq "success-on-1 status" "$status" 0
expect_eq "success-on-1 calls" "$calls" 1
expect_eq "success-on-1 pauses" "$sleeps" ""
expect_eq "success-on-1 is silent" "$out" ""

# Success on the second attempt.
run_case 2 tool 1.0 flaky
expect_eq "success-on-2 status" "$status" 0
expect_eq "success-on-2 calls" "$calls" 2
expect_eq "success-on-2 pauses" "$sleeps" "15"
expect_eq "success-on-2 output" "$out" "::warning title=download::tool 1.0: attempt 1 of 4 failed; retrying in 15s"

# Success on the third attempt.
run_case 3 tool 1.0 flaky
expect_eq "success-on-3 status" "$status" 0
expect_eq "success-on-3 calls" "$calls" 3
expect_eq "success-on-3 pauses" "$sleeps" "15 45"
expect_eq "success-on-3 output" "$out" "::warning title=download::tool 1.0: attempt 1 of 4 failed; retrying in 15s
::warning title=download::tool 1.0: attempt 2 of 4 failed; retrying in 45s"

# Success on the fourth and last attempt.
run_case 4 tool 1.0 flaky
expect_eq "success-on-4 status" "$status" 0
expect_eq "success-on-4 calls" "$calls" 4
expect_eq "success-on-4 pauses" "$sleeps" "15 45 65"

# Every attempt fails: four calls, the last status, the error line.
FAIL_STATUS=7
run_case 0 tool 1.0 flaky
unset FAIL_STATUS
expect_eq "fail-all status is the last attempt's" "$status" 7
expect_eq "fail-all calls" "$calls" 4
expect_eq "fail-all pauses" "$sleeps" "15 45 65"
expect_eq "fail-all output" "$out" "::warning title=download::tool 1.0: attempt 1 of 4 failed; retrying in 15s
::warning title=download::tool 1.0: attempt 2 of 4 failed; retrying in 45s
::warning title=download::tool 1.0: attempt 3 of 4 failed; retrying in 65s
::error title=download::downloading tool 1.0 failed after 4 attempts"
window=$waited

# The outages the default pauses are for. The attempts themselves take no time
# here, which is the hard case: on a runner they only add to the wait. The
# one-minute outage is over at the third attempt, so it doesn't cost the whole
# window.
OUTAGE_SECS=120
run_case 0 tool 1.0 outage
expect_eq "a download that fails for two minutes and then works succeeds" "$status" 0
OUTAGE_SECS=60
run_case 0 tool 1.0 outage
expect_eq "a download that fails for one minute and then works: status" "$status" 0
expect_eq "a download that fails for one minute and then works: seconds waited" "$waited" 60

# Injection: only the exact value `true` skips attempt 1.
export CI_INJECT_DOWNLOAD_FAILURE=true
run_case 1 tool 1.0 flaky
expect_eq "injection status" "$status" 0
expect_eq "injection skips attempt 1's command" "$calls" 1
expect_eq "injection pauses" "$sleeps" "15"
expect_eq "injection output" "$out" "download: injected failure for tool 1.0 on attempt 1 of 4
::warning title=download::tool 1.0: attempt 1 of 4 failed; retrying in 15s"
for value in false TRUE 1 "" " true"; do
  export CI_INJECT_DOWNLOAD_FAILURE="$value"
  run_case 1 tool 1.0 flaky
  expect_eq "no injection for [$value]" "$calls/$out" "1/"
done
unset CI_INJECT_DOWNLOAD_FAILURE

# Escaping of %, CR and LF in the tool and version.
run_case 0 'to%ol' $'1.0\r\n::error::forged' flaky
expect_eq "escaping" "${out##*$'\n'}" "::error title=download::downloading to%25ol 1.0%0D%0A::error::forged failed after 4 attempts"
case $'\n'"$out" in
  *$'\n::error::forged'*) fail "a version with a newline started a second workflow command" ;;
  *) pass "a version with a newline starts no second workflow command" ;;
esac

# A distinctive argument never appears in the helper's own output.
secret_arg="arg-$RANDOM-do-not-print"
quiet_fail() { return 1; }
echo 0 > "$work/calls"
out=$(retry_download tool 1.0 quiet_fail "$secret_arg") || true
case "$out" in
  *"$secret_arg"*) fail "the command's argument appeared in the helper's output" ;;
  *) pass "the command's argument never appears in the helper's output" ;;
esac

# The pause override, for tests only.
RETRY_DOWNLOAD_PAUSES="0 0 0" run_case 0 tool 1.0 flaky
expect_eq "RETRY_DOWNLOAD_PAUSES overrides the pauses" "$sleeps" "0 0 0"

# Sourced usage error.
status=0
retry_download tool 1.0 2>/dev/null || status=$?
expect_eq "sourced usage error" "$status" 64

# The executed form. A real sleep would make this slow, so the pauses are 0.
status=0
RETRY_DOWNLOAD_PAUSES="0 0 0" bash "$helper" --tool t --version v -- true >/dev/null 2>&1 || status=$?
expect_eq "executed success" "$status" 0
status=0
RETRY_DOWNLOAD_PAUSES="0 0 0" bash "$helper" --tool t --version v -- sh -c 'exit 3' >/dev/null 2>&1 || status=$?
expect_eq "executed failure returns the last status" "$status" 3
for args in "--version v -- true" "--tool t -- true" "--tool t --version v true" "--tool t --version v --"; do
  status=0
  # shellcheck disable=SC2086 # the cases are word lists on purpose
  bash "$helper" $args >/dev/null 2>&1 || status=$?
  expect_eq "executed usage error for [$args]" "$status" 64
done

# step_script <action file> <step name>: the step's script, cut out of the
# action with awk, so reading it needs no yq.
step_script() {
  awk -v name="    - name: $2" '
    /^    - name: / { in_step = ($0 == name); in_run = 0 }
    in_step && $0 == "      run: |" { in_run = 1; next }
    in_run && $0 != "" && substr($0, 1, 8) != "        " { exit }
    in_run { sub(/^        /, ""); print }
  ' "$1"
}

# The tsuku pair in every action that has one. A `uses:` step can't go through
# the helper, so the pair has one pause of its own, run here as the action has
# it. It has to be as long as the helper's pauses together: every `tsuku
# install` comes after it, so with a shorter one an outage would end the job
# before the helper's longer pauses could help. The actions are found by the
# step's name, so a new one with such a pair is held to the same pause.
pause_step="Pause before the second tsuku attempt"
pairs=0
for file in "$root"/.github/actions/*/action.yml; do
  grep -qxF "    - name: $pause_step" "$file" || continue
  pairs=$((pairs + 1))
  name=${file%/action.yml}
  name=${name##*/}
  step_script "$file" "$pause_step" > "$work/pause-step.sh"
  echo 0 > "$work/clock"
  : > "$work/sleeps"
  # shellcheck source=/dev/null
  out=$(. "$work/pause-step.sh")
  read -r waited < "$work/clock"
  expect_eq "$name: the tsuku pair waits as long as the helper" "$waited" "$window"
  case "$out" in
    "::warning title=download::tsuku "*": attempt 1 of 2 failed; retrying in ${window}s") pass "$name: the tsuku pair says how long it waits" ;;
    *) fail "$name: the tsuku pair doesn't say it waits ${window}s: $out" ;;
  esac
done
if [ "$pairs" -ge 2 ]; then
  pass "the tsuku pairs of at least two actions were checked"
else
  fail "found $pairs action(s) with the step \"$pause_step\", expected at least 2"
fi

# The setup-suites action's own yq step, run as the action has it, with a stub
# `curl` that writes a stand-in binary, and the digests given in the step's own
# variables. The checksum tool is real: each name is a wrapper that records its
# use and runs whichever of the two this host has.
action="$root/.github/actions/setup-suites/action.yml"
step_script "$action" "Install pinned mikefarah yq" > "$work/yq-step.sh"
if grep -q 'retry_download' "$work/yq-step.sh"; then
  pass "the yq step's script was read from the action"
else
  fail "the yq step's script was not found in $action"
fi

real_shasum=$(command -v shasum || true)
real_sha256sum=$(command -v sha256sum || true)
mkdir -p "$work/bin"
cat > "$work/bin/curl" <<'EOF'
#!/usr/bin/env bash
out=""
for arg in "$@"; do
  [ "${prev:-}" = -o ] && out=$arg
  prev=$arg
done
echo "$prev" >> "$STUB_LOG/urls"
cp "$STUB_LOG/download" "$out"
EOF
cat > "$work/bin/sha256sum" <<'EOF'
#!/usr/bin/env bash
echo sha256sum >> "$STUB_LOG/sums"
[ -n "$REAL_SHA256SUM" ] && exec "$REAL_SHA256SUM" "$@"
exec "$REAL_SHASUM" -a 256 "$@"
EOF
cat > "$work/bin/shasum" <<'EOF'
#!/usr/bin/env bash
echo "shasum $1 $2" >> "$STUB_LOG/sums"
[ -n "$REAL_SHASUM" ] && exec "$REAL_SHASUM" "$@"
shift 2
exec "$REAL_SHA256SUM" "$@"
EOF
chmod +x "$work/bin/curl" "$work/bin/sha256sum" "$work/bin/shasum"
cat > "$work/download" <<'EOF'
#!/bin/sh
echo "yq (https://github.com/mikefarah/yq/) version v4.47.1"
EOF
if [ -n "$real_sha256sum" ]; then
  good=$("$real_sha256sum" "$work/download")
else
  good=$("$real_shasum" -a 256 "$work/download")
fi
good=${good%% *}
bad=$(printf '%064d' 0)

# yq_step <runner os> <runner arch> <linux digest> <macOS digest>
# Sets: out, status, urls (the downloads asked for, space-joined), sums (the
# checksum commands used, comma-joined, a repeat left out) and on_path (what the
# step added to PATH).
yq_step() {
  local line
  rm -rf "$work/runner"
  mkdir -p "$work/runner"
  : > "$work/urls"
  : > "$work/sums"
  : > "$work/github-path"
  status=0
  out=$(PATH="$work/bin:$PATH" STUB_LOG="$work" \
    REAL_SHASUM="$real_shasum" REAL_SHA256SUM="$real_sha256sum" \
    RUNNER_OS_NAME="$1" RUNNER_ARCH_NAME="$2" YQ_VERSION=v4.47.1 \
    YQ_SHA256="$3" YQ_SHA256_DARWIN_ARM64="$4" \
    RUNNER_TEMP="$work/runner" GITHUB_PATH="$work/github-path" \
    GITHUB_ACTION_PATH="${helper%/*}" RETRY_DOWNLOAD_PAUSES="0 0 0" \
    bash "$work/yq-step.sh" 2>&1) || status=$?
  joined "$work/urls"
  urls=$joined
  sums=""
  while read -r line; do
    [ "$line" = "${sums##*,}" ] || sums="$sums${sums:+,}$line"
  done < "$work/sums"
  joined "$work/github-path"
  on_path=$joined
}
release=https://github.com/mikefarah/yq/releases/download/v4.47.1

yq_step macOS ARM64 "$bad" "$good"
expect_eq "yq on macOS arm64: status" "$status" 0
expect_eq "yq on macOS arm64: the download" "$urls" "$release/yq_darwin_arm64"
expect_eq "yq on macOS arm64: the checksum tool" "$sums" "shasum -a 256"
expect_eq "yq on macOS arm64: on PATH" "$on_path" "$work/runner/yq-bin"
case "$out" in
  *"version v4.47.1"*) pass "yq on macOS arm64: the log names the version" ;;
  *) fail "yq on macOS arm64: the log doesn't name the version: $out" ;;
esac

# The Linux digest is the good one here, so passing would mean the step
# checked against the wrong platform's.
yq_step macOS ARM64 "$good" "$bad"
expect_eq "yq on macOS arm64, wrong checksum: status" "$status" 1
expect_eq "yq on macOS arm64, wrong checksum: tried four times" "$urls" \
  "$release/yq_darwin_arm64 $release/yq_darwin_arm64 $release/yq_darwin_arm64 $release/yq_darwin_arm64"
expect_eq "yq on macOS arm64, wrong checksum: nothing on PATH" "$on_path" ""
case "$out" in
  *"::error title=download::downloading yq v4.47.1 failed after 4 attempts"*) pass "yq on macOS arm64, wrong checksum: the error names the download" ;;
  *) fail "yq on macOS arm64, wrong checksum: no error line: $out" ;;
esac

yq_step Linux X64 "$good" "$bad"
expect_eq "yq on Linux x86-64: status" "$status" 0
expect_eq "yq on Linux x86-64: the download" "$urls" "$release/yq_linux_amd64"
expect_eq "yq on Linux x86-64: the checksum tool" "$sums" "sha256sum"
expect_eq "yq on Linux x86-64: on PATH" "$on_path" "$work/runner/yq-bin"
yq_step Linux X64 "$bad" "$good"
expect_eq "yq on Linux x86-64, wrong checksum: status" "$status" 1
expect_eq "yq on Linux x86-64, wrong checksum: nothing on PATH" "$on_path" ""

for runner in "macOS X64" "Linux ARM64" "Windows X64"; do
  yq_step "${runner% *}" "${runner#* }" "$good" "$good"
  expect_eq "yq on $runner: refused before any download" "$status/$urls/$on_path" "1//"
  case "$out" in
    *"pinned for Linux X64 and macOS ARM64 only; this runner is $runner"*) pass "yq on $runner: the message names the runner" ;;
    *) fail "yq on $runner: unclear message: $out" ;;
  esac
done

if [ "$failures" -ne 0 ]; then
  echo "retry-download_test: $failures case(s) failed"
  exit 1
fi
echo "retry-download_test: all cases passed"
