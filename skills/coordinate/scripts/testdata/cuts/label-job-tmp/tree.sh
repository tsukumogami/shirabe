#!/usr/bin/env bash
# Builds the label-job-tmp tree under the root given as $1: the two clones,
# a job's tmp directory under the runtime directory (a temp file), a tmp
# directory elsewhere under home (a home file, since only a job's tmp
# counts), and a runtime file outside any job's tmp.
set -eu
r=$1
h=$r/home/u
mkdir -p "$h/ws/public/pub" "$h/ws/private/priv" \
    "$h/.claude/jobs/j1/tmp" "$h/work/tmp"
printf 'scratch body\n' >"$h/.claude/jobs/j1/tmp/scratch.txt"
printf 'build log body\n' >"$h/work/tmp/build.log"
printf '{}\n' >"$h/.claude/settings.json"
