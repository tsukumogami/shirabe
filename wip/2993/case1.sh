#!/usr/bin/env bash
# case1.sh <outdir> <skill> <name>
out=$1; mkdir -p "$out/log" ${BENCH_DIR:?}/q; TMPDIR=$(mktemp -d ${BENCH_DIR:?}/q/XXXX); export TMPDIR
l0=$(cut -d' ' -f1 /proc/loadavg)
TIMEFORMAT='%R %U %S'
t=$( { time python3 scripts/lib/script-cases.py "$2" --scenario "$3" </dev/null >"$out/log/case.$2.$3" 2>&1; echo "rc=$?" >&2; } 2>&1 )
rc=$(sed -n 's/^rc=//p' <<<"$t"); w=$(grep -v rc= <<<"$t")
printf '%s\t%s\t%s\t%s\n' "$2:$3" "$rc" "$(tr ' ' '\t' <<<"$w")" "$l0" >> "$out/times.tsv"
rm -rf "$TMPDIR"
