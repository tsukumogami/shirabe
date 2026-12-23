#!/usr/bin/env bash
# teardown-row-gate.sh -- destroy's gate on `destroyed`: holds while the
# topic's Holdings row stands.
#
# The topic is teardown_topic, which a gate command can't be handed, so this
# reads it from the session and runs `state-holding.sh --topic <t> --check-row`.
#
# Usage: teardown-row-gate.sh --session <s>
# Exit codes: 0 the row is gone; 1 it still stands; 2 a read failed; 64 usage.
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=dispatch-common.sh
. "$HERE/dispatch-common.sh"
KOTO="${KOTO:-koto}"
[ "${1-}" = --session ] && [ $# -eq 2 ] || exit 64
TOPIC=$("$KOTO" context get "$2" teardown_topic 2>/dev/null) || exit 2
dc_valid_topic "$TOPIC" || exit 2
exec bash "$HERE/state-holding.sh" --session "$2" --topic "$TOPIC" --check-row
