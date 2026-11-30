#!/usr/bin/env bash
# Builds the label-dotdot tree under the root given as $1: the two clones, a
# koto store, a note and a plugin skill file under the home directory, all
# reached from the public clone through `..` and `~`.
set -eu
r=$1
mkdir -p "$r/home/u/ws/public/pub/docs" "$r/home/u/ws/private/priv" \
    "$r/home/u/.koto" "$r/home/u/notes" "$r/home/u/.claude/plugins/cache/x/skills/y"
printf 'state body\n' >"$r/home/u/.koto/state.jsonl"
printf 'todo body\n' >"$r/home/u/notes/todo.txt"
printf 'skill body\n' >"$r/home/u/.claude/plugins/cache/x/skills/y/SKILL.md"
