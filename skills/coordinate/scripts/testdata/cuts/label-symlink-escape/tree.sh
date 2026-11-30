#!/usr/bin/env bash
# Builds the label-symlink-escape tree under the root given as $1: a public
# clone whose vendor/ directory and LINKED.md file are symbolic links out of
# the clone, into the home directory.
set -eu
r=$1
mkdir -p "$r/home/u/ws/public/pub/docs" "$r/home/u/ws/private/priv" "$r/home/u/notes"
printf 'plan body\n' >"$r/home/u/notes/plan.txt"
printf 'journal body\n' >"$r/home/u/journal.md"
printf 'guide body\n' >"$r/home/u/ws/public/pub/docs/guide.md"
ln -s "$r/home/u/notes" "$r/home/u/ws/public/pub/vendor"
ln -s "$r/home/u/journal.md" "$r/home/u/ws/public/pub/LINKED.md"
