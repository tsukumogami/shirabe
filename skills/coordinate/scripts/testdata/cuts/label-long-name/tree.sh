#!/usr/bin/env bash
# Builds the label-long-name tree under the root given as $1: a public clone
# holding a file with a 70-character name and one with a space in its name.
set -eu
r=$1
h=$r/home/u
mkdir -p "$h/ws/public/pub/docs" "$h/ws/private/priv"
long=$(printf 'a%.0s' $(seq 1 67)).md
printf 'long name body\n' >"$h/ws/public/pub/docs/$long"
printf 'notes body\n' >"$h/ws/public/pub/docs/my notes.md"
