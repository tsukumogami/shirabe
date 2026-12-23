#!/usr/bin/env bash
# time1.sh <outdir> <suite> : one suite through coordinate's runner; appends name, rc, wall, user, sys
out=$1 s=$2 n=$(basename "$2")
mkdir -p "$out/log" ${BENCH_DIR:?}/q; TMPDIR=$(mktemp -d ${BENCH_DIR:?}/q/XXXX); export TMPDIR
l0=$(cut -d' ' -f1 /proc/loadavg)
TIMEFORMAT='%R %U %S'
t=$( { time bash skills/coordinate/scripts/run-tests.sh --suite "$s" </dev/null >"$out/log/$n" 2>&1; echo "rc=$?" >&2; } 2>&1 )
rc=$(sed -n 's/^rc=//p' <<<"$t"); w=$(grep -v rc= <<<"$t")
printf '%s\t%s\t%s\t%s\n' "$n" "$rc" "$(tr ' ' '\t' <<<"$w")" "$l0" >> "$out/times.tsv"
rm -rf "$TMPDIR"
