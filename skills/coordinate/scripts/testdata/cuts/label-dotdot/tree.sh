#!/usr/bin/env bash
# Builds the label-dotdot tree under the root given as $1: the two clones, a
# koto store, a note and a plugin skill file under the home directory, all
# reached from the public clone through `..` and `~`.
set -eu
r=$1
h=$r/home/u
mkdir -p "$h/ws/public/pub/docs" "$h/ws/private/priv" \
    "$h/.koto" "$h/notes" "$h/.claude/plugins/cache/x/skills/y"
printf 'state body\n' >"$h/.koto/state.jsonl"
printf 'todo body\n' >"$h/notes/todo.txt"
printf 'skill body\n' >"$h/.claude/plugins/cache/x/skills/y/SKILL.md"
