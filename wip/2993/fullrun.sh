#!/usr/bin/env bash
# fullrun.sh <outdir> [<skill>] -- one full `check-skill.sh`, coordinate by default, from the current
# checkout, on the runner's own job count, each output line stamped with the
# seconds since the start; host, commit and load beside it. Same TMPDIR setup
# as time1.sh.
set -uo pipefail
out=$1
mkdir -p "$out" ${BENCH_DIR:?}/q || exit 1
TMPDIR=$(mktemp -d ${BENCH_DIR:?}/q/XXXX) || exit 1
export TMPDIR
unset CHECK_SKILL_JOBS
# The runner writes each suite's seconds to the step summary, on main too, and
# unsets the variable before any suite starts.
: > "$out/suites.md"
export GITHUB_STEP_SUMMARY=$out/suites.md
export SHIRABE_BIN=${BENCH_DIR:?}/bench/shirabe
info() { printf '%s %s load %s\n' "$1" "$(date -u +%H:%M:%SZ)" "$(cut -d' ' -f1-3 /proc/loadavg)" >> "$out/info"; }
{ echo "commit $(git rev-parse HEAD), $(git status --porcelain | wc -l) uncommitted"; echo "cores $(nproc)"; grep -E 'MemTotal|MemAvailable' /proc/meminfo; echo "TMPDIR $TMPDIR"
  for c in rustc cargo cargo-nextest jq git python3 bash; do
      echo "tool $c: $(command -v "$c" >/dev/null && "$c" --version 2>&1 | head -1 || echo absent)"
  done
  echo "tool koto: $(koto version 2>&1 | head -1)"; } > "$out/info"
info start
while sleep 30; do printf '%s %s\n' "$(date -u +%H:%M:%SZ)" "$(cut -d' ' -f1-3 /proc/loadavg)" >> "$out/load"; done &
LOADER=$!
SECONDS=0
bash scripts/check-skill.sh "${2:-coordinate}" < /dev/null 2>&1 |
    while IFS= read -r l; do printf '%5d %s\n' "$SECONDS" "$l"; done > "$out/log"
rc=${PIPESTATUS[0]}
echo "rc $rc wall $SECONDS" >> "$out/info"
info end
kill "$LOADER"
rm -rf "$TMPDIR"
cat "$out/info"
