#!/usr/bin/env bash
# Builds the label-root-names tree under the root given as $1: the two
# clones, whose roots are searched whole; a file named after the account
# (the home's base name, `u`) and one whose name holds it as a token; and a
# copy of a private key under the home's .ssh.
set -eu
r=$1
h=$r/home/u
mkdir -p "$h/ws/public/pub" "$h/ws/private/priv" "$h/.ssh"
printf 'account body\n' >"$h/u"
printf 'notes body\n' >"$h/u-notes.md"
printf 'key copy body\n' >"$h/.ssh/id_rsa.bak"
