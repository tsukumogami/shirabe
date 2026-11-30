#!/usr/bin/env bash
# Builds the label-projects-dir tree under the root given as $1: the two
# clones and a projects directory under the runtime directory whose child is
# named after an encoded host path, holding a session transcript.
set -eu
r=$1
mkdir -p "$r/home/u/ws/public/pub" "$r/home/u/ws/private/priv" \
    "$r/home/u/.claude/projects/-home-u-dev-ws"
printf 'session body\n' >"$r/home/u/.claude/projects/-home-u-dev-ws/session.jsonl"
