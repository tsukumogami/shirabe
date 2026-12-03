#!/usr/bin/env bash
# Builds the label-private-sibling tree under the root given as $1: the
# public clone, a private sibling clone, and a clone whose visibility the
# workspace lists as unknown.
set -eu
r=$1
h=$r/home/u
mkdir -p "$h/ws/public/pub" "$h/ws/private/priv/docs" "$h/ws/other/odd"
printf 'roadmap body\n' >"$h/ws/private/priv/docs/roadmap.md"
printf 'readme body\n' >"$h/ws/other/odd/readme.txt"
