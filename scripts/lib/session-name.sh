#!/usr/bin/env bash
# session-name.sh -- whether a string can be the name of a koto session.
#
# Sourced, never run. From tsukumogami/koto#1169 on, every koto command that
# takes a session name refuses one no session can have, with exit 2 and the
# code invalid_session. Older versions answer such a name in a different way
# per command: `context list` exits 0, `context exists` 1, `context get` 3. A
# script that checks the name here first acts the same on both
# (tsukumogami/shirabe#2953).
#
# session_name_ok <name>
#   0  koto accepts the name: at most 255 bytes, and either a letter or digit
#      followed by letters, digits, `.`, `_` and `-`, or a letter followed by
#      those and `~`
#   1  no session can have it, the empty name included
#
# The body is a subshell so LC_ALL=C holds for the match and nothing else.
# Under a UTF-8 locale bash's `[a-z]` and `[0-9]` also match letters and digits
# outside ASCII, which koto refuses, and `${#1}` counts characters, not bytes.
session_name_ok() (
    LC_ALL=C
    [ "${#1}" -le 255 ] || exit 1
    case "$1" in
        '' | [!A-Za-z0-9]*) exit 1 ;;
        [0-9]*) case "$1" in *[!A-Za-z0-9._-]*) exit 1 ;; esac ;;
        *) case "$1" in *[!A-Za-z0-9._~-]*) exit 1 ;; esac ;;
    esac
    exit 0
)
