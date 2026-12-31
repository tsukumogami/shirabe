#!/usr/bin/env bash
# pending.sh -- the script cases for /pending.
#
# Usage: scripts/cases/pending.sh <listing|anchors|no-prompt|attending|bare|provisional|need|needs-together|kept|recheck|thin|first|lifecycle-tree|lifecycle-machines>
#
# listing, anchors, no-prompt, attending, bare, provisional, need,
# needs-together, kept and recheck each run one group of
# skills/pending/scripts/pending_test.sh against the real koto, after its
# shared setup: the listing across the five sessions, a listing at a run that
# reaches what hangs off its anchors, the prompt input refused in a turn no
# person typed, a person attending a turn a notice began, the anchor a bare
# harness session opens, the provisional review, a need's own options rendered
# with what happens next (the default ones for a need raised with none, none at
# all for one stored without options) and the owner's pick on a need recorded
# through koto's check, several needs in one prompt recorded one at a time with
# the unanswered ones left open, and a kept answer closed by the root's relay,
# left kept when koto doesn't count that relay, with nothing kept for a
# question that got no reply, for two with the same wording in one prompt or
# for a pick from another question's prompt.
# recheck runs the group that shows a need whose condition has cleared is
# withdrawn by its raiser's re-check, or declined by `render --need`, and never
# put to the owner as still open. thin runs
# skills/pending/scripts/thin-skill_test.sh, which checks that SKILL.md stays
# short, that it and references/pending-rest.md point at the question procedure,
# restate none of its rules and keep the skill's own on the bounded pass, how
# the reply starts and an item without a reply, and what the load line prints.
# first runs skills/pending/scripts/pending-first_engine_test.sh: the first
# prompt from a store of about 2,300 sessions, in less time than a set share of
# its own koto calls made one after another. It compares times, so its case runs
# alone.
# lifecycle-tree and lifecycle-machines each run one part of
# question-lifecycle_engine_test.sh on two scratch hosts sharing a fake bucket:
# the key, moot, on-intent and carry rules on one host's tree, and the adoption
# and cross-machine answer rules on the anchors both hosts read. Each is its
# own case, so each has the runner's whole timeout.
#
# scripts/lib/script-cases.py runs it from the repository root in a closed
# environment. The suite finds shirabe as SHIRABE_BIN, the tree's
# target/release/shirabe (scripts/check-skill.sh builds it) or PATH.
#
# Exit codes: the suite's (0 pass, 1 fail), 2 usage.

set -uo pipefail
[ "$#" -eq 1 ] || { echo "usage: pending.sh <listing|anchors|no-prompt|attending|bare|provisional|need|needs-together|kept|recheck|thin|first|lifecycle-tree|lifecycle-machines>"; exit 2; }
DIR="$(dirname "$0")/../../skills/pending/scripts"
case "$1" in
    listing|anchors|no-prompt|attending|bare|provisional|need|needs-together|kept|recheck) exec bash "$DIR/pending_test.sh" "$1" ;;
    thin) exec bash "$DIR/thin-skill_test.sh" ;;
    first) exec bash "$DIR/pending-first_engine_test.sh" ;;
    lifecycle-tree|lifecycle-machines) exec bash "$DIR/question-lifecycle_engine_test.sh" "${1#lifecycle-}" ;;
    *) echo "usage: pending.sh <listing|anchors|no-prompt|attending|bare|provisional|need|needs-together|kept|recheck|thin|first|lifecycle-tree|lifecycle-machines>"; exit 2 ;;
esac
