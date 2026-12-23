#!/bin/bash
# One full local check of the coordinate skill in a fresh clone, for macOS
# (bash 3.2) or Linux. Writes everything to <folder>/proof.txt and
# <folder>/check.log.
# usage: proof.sh <commit> [<skill>]
set -u
commit=$1 skill=${2:-coordinate}
dir=$(mktemp -d "$HOME/csproof.XXXXXX") || exit 1
out=$dir/proof.txt
say() { printf '%s\n' "$*" | tee -a "$out"; }
now() { date -u +%Y-%m-%dT%H:%M:%SZ; }
load() { uptime | sed 's/.*load average[s]*: *//'; }
echo "writing to $dir"

# Nothing from the shell may choose the binary, the job count or the outputs.
unset CARGO_TARGET_DIR CARGO_BUILD_TARGET_DIR CARGO_BUILD_TARGET SHIRABE_BIN \
    SHIRABE_SUITE_SUMMARY CHECK_SKILL_JOBS CHECK_SKILL_MEMINFO CHECK_SKILL_ROOT \
    GITHUB_STEP_SUMMARY CI SUITE_SLICE
mkdir -m 700 "$dir/t" && export TMPDIR="$dir/t" || exit 1

git clone -q https://github.com/tsukumogami/shirabe.git "$dir/s" && cd "$dir/s" \
    && git checkout -q --detach "$commit" || { say "result: no checkout of $commit"; exit 1; }
say "commit: $(git rev-parse HEAD)"
say "host: $(uname -sm), $(getconf _NPROCESSORS_ONLN) processors, bash $BASH_VERSION"
for c in koto jq git python3 cargo; do
    command -v "$c" >/dev/null || { say "result: $c is not installed"; exit 1; }
done
say "tools: $(koto version 2>&1 | head -n 1); $(jq --version); $(git --version); $(python3 --version 2>&1); $(rustc --version)"

say "build start: $(now)"
cargo build --release --locked -p shirabe > "$dir/build.log" 2>&1
rc=$?
say "build end: $(now), exit status $rc"
# A target folder set in a cargo config would leave the check on the installed
# shirabe, so stop here if the build isn't where the check looks for it.
[ -x target/release/shirabe ] || { say "result: no target/release/shirabe, see build.log"; exit 1; }

awake=""
command -v caffeinate >/dev/null && awake="caffeinate -i"
say "check start: $(now), load $(load)"
SECONDS=0
$awake /bin/bash scripts/check-skill.sh "$skill" < /dev/null > "$dir/check.log" 2>&1
rc=$?
took=$SECONDS
say "check end: $(now), load $(load)"
say "exit status: $rc"
say "seconds: $took (limit 3600)"
grep -E '^check-skill: (up to|validating with|suites took|script cases took|stopped)|^FAIL|passed$' "$dir/check.log" | tee -a "$out"
