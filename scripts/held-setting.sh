#!/usr/bin/env bash
# held-setting.sh -- the one reader of SHIRABE_HELD_PR, the per-user,
# per-workspace setting that turns fleet-held pull requests on.
#
# A contributor turns the setting on in the environment the agent session
# starts with: `export SHIRABE_HELD_PR=on` in the shell that starts it, or an
# `"env": {"SHIRABE_HELD_PR": "on"}` entry in the clone's untracked
# .claude/settings.local.json (docs/guides/held-pull-request.md). Nothing else
# reads the variable: every script and template that branches on the setting
# calls this one and reads its output.
#
# Output, one line on stdout:
#
#   held=on                   SHIRABE_HELD_PR is `on`
#   held=off reason=off       SHIRABE_HELD_PR is `off`
#   held=off reason=unset     SHIRABE_HELD_PR is unset or empty: the session
#                             was started without it, so the setting reads
#                             as off. The skills' entry scripts say so in
#                             one line.
#
# Any other value is refused: no held= line, and one `next=` line naming what
# to do. The value itself is never printed.
#
# --entry is how a skill's entry script calls it (scope-open.sh,
# deliver-open.sh, execute-open.sh, work-on-open.sh), once, before it opens a
# session: the same stdout, and when the setting reads off because the
# variable is unset, one line on stderr for the person running the session,
#
#   Held pull requests are off: SHIRABE_HELD_PR isn't set in this session.
#
# which the entry script passes through. The line lives here so that this
# script stays the only one that names the variable.
#
# Usage: held-setting.sh [--entry]
# Exit codes: 0 read (on or off); 2 a value other than on or off; 64 usage.
# Requires: bash 3.2+.
set -u

GUIDE=docs/guides/held-pull-request.md

ENTRY=0
case "$#:${1-}" in
    0:) ;;
    1:--entry) ENTRY=1 ;;
    *)
        echo "held-setting: the only argument is --entry" >&2
        echo "usage: held-setting.sh [--entry]" >&2
        exit 64
        ;;
esac

case "${SHIRABE_HELD_PR-}" in
    on) printf 'held=on\n' ;;
    off) printf 'held=off reason=off\n' ;;
    '')
        printf 'held=off reason=unset\n'
        [ "$ENTRY" -eq 0 ] || echo "Held pull requests are off: SHIRABE_HELD_PR isn't set in this session." >&2
        ;;
    *)
        printf 'next=set SHIRABE_HELD_PR to on or off in the environment the session starts with (%s)\n' "$GUIDE"
        echo "held-setting: SHIRABE_HELD_PR holds a value other than on or off" >&2
        exit 2
        ;;
esac
exit 0
