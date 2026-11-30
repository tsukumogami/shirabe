#!/usr/bin/env bash
# Builds the label-kind-roots tree under the root given as $1: the two clones
# and the directories each kind is rooted at, searched whole: a job's tmp
# directory, the plugins directory under the runtime directory, and the koto
# store. The temporary directory, $1/tmp, is made by the caller.
set -eu
r=$1
mkdir -p "$r/home/u/ws/public/pub" "$r/home/u/ws/private/priv" \
    "$r/home/u/.claude/jobs/j1/tmp" "$r/home/u/.claude/plugins" "$r/home/u/.koto" "$r/tmp"
