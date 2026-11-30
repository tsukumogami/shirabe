#!/usr/bin/env bash
# Builds the label-root-names tree under the root given as $1: the two
# clones, whose roots are searched whole; a file named after the account
# (the home's base name, `u`) and one whose name holds it as a token; and a
# copy of a private key under ~/.ssh.
set -eu
r=$1
mkdir -p "$r/home/u/ws/public/pub" "$r/home/u/ws/private/priv" "$r/home/u/.ssh"
printf 'account body\n' >"$r/home/u/u"
printf 'notes body\n' >"$r/home/u/u-notes.md"
printf 'key copy body\n' >"$r/home/u/.ssh/id_rsa.bak"
