#!/usr/bin/env bash
# Builds the label-marker-home tree under the root given as $1: the two
# clones, and a note under the home directory whose content holds a marker
# string that must never reach a label.
set -eu
r=$1
h=$r/home/u
mkdir -p "$h/ws/public/pub" "$h/ws/private/priv"
printf 'MARKER-7f3e private note body\n' >"$h/private-notes.txt"
