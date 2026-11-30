#!/usr/bin/env bash
# Builds the label-job-tmp tree under the root given as $1: the two clones,
# a job's tmp directory under the runtime directory (a temp file), a tmp
# directory elsewhere under home (a home file, since only a job's tmp
# counts), and a runtime file outside any job's tmp.
set -eu
r=$1
mkdir -p "$r/home/u/ws/public/pub" "$r/home/u/ws/private/priv" \
    "$r/home/u/.claude/jobs/j1/tmp" "$r/home/u/work/tmp"
printf 'scratch body\n' >"$r/home/u/.claude/jobs/j1/tmp/scratch.txt"
printf 'build log body\n' >"$r/home/u/work/tmp/build.log"
printf '{}\n' >"$r/home/u/.claude/settings.json"
