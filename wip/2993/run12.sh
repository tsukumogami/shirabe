#!/usr/bin/env bash
# After the four retakes end: the whole change held to CPUs 0-11, stopped by
# process id at the given UTC time if it is still running.
# usage: run12.sh <outdir> <HH:MM:SS>
set -u
out=$1 stop_at=$(date -u -d "$2" +%s)
export BENCH_DIR=/home/ubuntu/bench
n=0
until [ "$(grep -c . "$BENCH_DIR/t3/times.tsv" 2>/dev/null)" -ge 4 ]; do
    sleep 1; n=$((n + 1))
    [ "$n" -lt 900 ] || { echo "the retakes did not end"; exit 1; }
done
sleep 2
git checkout -q --detach origin/perf/2993-check-skill-runner || exit 1
echo "retakes ended, starting $(date -u +%H:%M:%SZ) at $(git rev-parse --short=9 HEAD), load $(cut -d' ' -f1-3 /proc/loadavg)"
taskset -c 0-11 bash "$BENCH_DIR/fullrun.sh" "$out" &
top=$!
while kill -0 "$top" 2>/dev/null; do
    if [ "$(date +%s)" -ge "$stop_at" ]; then
        # The runner is a child of our own run; stop that one process, and its
        # own TERM trap stops the suites it started.
        for sub in $(ps -o pid= --ppid "$top"); do
            for pid in $sub $(ps -o pid= --ppid "$sub"); do
                args=$(ps -o args= -p "$pid")
                [ "$args" = "bash scripts/check-skill.sh coordinate" ] || continue
                echo "STOPPED at $(date -u +%H:%M:%SZ): pid $pid, parent $(ps -o ppid= -p "$pid"), $args"
                kill -TERM "$pid"
                break 2
            done
        done
        break
    fi
    sleep 1
done
wait "$top"
echo "ended $(date -u +%H:%M:%SZ), load $(cut -d' ' -f1-3 /proc/loadavg)"
