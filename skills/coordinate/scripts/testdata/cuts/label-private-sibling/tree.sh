#!/usr/bin/env bash
# Builds the label-private-sibling tree under the root given as $1: the
# public clone, a private sibling clone, and a clone whose visibility the
# workspace lists as unknown.
set -eu
r=$1
mkdir -p "$r/home/u/ws/public/pub" "$r/home/u/ws/private/priv/docs" "$r/home/u/ws/other/odd"
printf 'roadmap body\n' >"$r/home/u/ws/private/priv/docs/roadmap.md"
printf 'readme body\n' >"$r/home/u/ws/other/odd/readme.txt"
