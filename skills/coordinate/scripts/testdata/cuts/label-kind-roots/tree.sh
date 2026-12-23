#!/usr/bin/env bash
# Builds the label-kind-roots tree under the root given as $1: the two clones
# and the directories each kind is rooted at, searched whole: a job's tmp
# directory, the plugins directory under the runtime directory, and the koto
# store. The temporary directory, $1/tmp, is made by the caller.
set -eu
r=$1
h=$r/home/u
mkdir -p "$h/ws/public/pub" "$h/ws/private/priv" \
    "$h/.claude/jobs/j1/tmp" "$h/.claude/plugins" "$h/.koto" "$r/tmp"
