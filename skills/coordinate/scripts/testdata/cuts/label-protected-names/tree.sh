#!/usr/bin/env bash
# Builds the label-protected-names tree under the root given as $1: the two
# clones; inside the private clone, a directory and a file each named after
# the clone (`priv`); inside the public clone, a doc whose name holds the
# private clone's name as a token, and a directory named after the account
# (the home's base name, `u`) holding a file whose own name is harmless.
set -eu
r=$1
h=$r/home/u
mkdir -p "$h/ws/public/pub/docs" "$h/ws/public/pub/u" \
    "$h/ws/private/priv/cmd/priv"
printf 'manifest body\n' >"$h/ws/private/priv/priv.toml"
printf 'doc notes body\n' >"$h/ws/public/pub/docs/priv-notes.md"
printf 'public notes body\n' >"$h/ws/public/pub/u/notes.txt"
