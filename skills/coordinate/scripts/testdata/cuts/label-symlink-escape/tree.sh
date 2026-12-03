#!/usr/bin/env bash
# Builds the label-symlink-escape tree under the root given as $1: a public
# clone whose vendor/ directory and LINKED.md file are symbolic links out of
# the clone, into the home directory.
set -eu
r=$1
h=$r/home/u
mkdir -p "$h/ws/public/pub/docs" "$h/ws/private/priv" "$h/notes"
printf 'plan body\n' >"$h/notes/plan.txt"
printf 'journal body\n' >"$h/journal.md"
printf 'guide body\n' >"$h/ws/public/pub/docs/guide.md"
ln -s "$h/notes" "$h/ws/public/pub/vendor"
ln -s "$h/journal.md" "$h/ws/public/pub/LINKED.md"
