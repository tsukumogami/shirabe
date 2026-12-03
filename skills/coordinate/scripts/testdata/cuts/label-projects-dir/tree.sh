#!/usr/bin/env bash
# Builds the label-projects-dir tree under the root given as $1: the two
# clones and a projects directory under the runtime directory whose child is
# named after an encoded host path, holding a session transcript.
set -eu
r=$1
h=$r/home/u
mkdir -p "$h/ws/public/pub" "$h/ws/private/priv" \
    "$h/.claude/projects/-home-u-dev-ws"
printf 'session body\n' >"$h/.claude/projects/-home-u-dev-ws/session.jsonl"
