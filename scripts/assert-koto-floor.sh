#!/usr/bin/env bash
# assert-koto-floor.sh -- fail unless the koto on PATH is at least the release
# shirabe requires.
#
# shirabe's CI gets koto through tsuku. The project manifest tracks the newest
# koto 0.x rather than an exact release (an exact pin would make
# `tsuku install` downgrade a newer koto a developer already has), and CI
# installs that newest release except while .github/actions/setup-suites holds
# it at an earlier one, for the reason that file gives. Every suite
# that drives a real koto session skips itself (exit 87) when koto is absent, so a
# workflow that installs koto runs this right after the install: it prints
# `koto version`, and fails the job when koto is missing or older than the
# floor. Without it, a skip, or a stale koto left on a runner, would pass as
# green having tested something shirabe does not support.
#
# The floor is FLOOR below, not a value read from .tsuku.toml: the manifest
# names the major version shirabe tracks, the floor names the oldest release
# that has what shirabe uses. It is shirabe's koto minimum, and this line is
# its one definition: check-koto-entry-floor.yml and check-koto-release.sh read
# it from here, and scripts/koto-minimum-consistency_test.sh fails when a
# document or workflow states another value. 0.14.0 is the release that keeps
# a session reaching a failure terminal and delivers a child's result whether
# or not its tick carried --no-cleanup, which is what lets every skill pass the
# flag on every tick (references/koto-session-retention.md); it also has the
# koto init entry flags /scope, /execute and /deliver enter through, which
# shipped in 0.13.0. 0.14.1 is the release that accepts `+` in --var values
# (tsukumogami/koto#266), so a plugin root or checkout under a directory whose
# name carries `+` works; a session whose recorded variables hold `+` fails
# every tick on an older koto, because each tick re-checks recorded values. It
# also records a batch's final view when the completing tick leaves the
# batching state (tsukumogami/koto#263). 0.15.0 is the release that routes a
# `when` clause on a template variable's value (`vars.NAME: <value>` and
# `{is_set: ...}`, tsukumogami/koto#296), enforces a variable's `pattern:` at
# init and on every rebind, and declares `decider-check` gates
# (tsukumogami/koto#294): /work-on's review level routes on REVIEW_LEVEL and
# its scrutiny carries a decider check, so a template that has
# them doesn't compile on an older koto. 0.20.0 is the release whose decider
# checks fall back to the agent when the decider gives no verdict
# (tsukumogami/koto#374): the criterion waits, pending, under the gate's
# output.awaiting until `koto decider answer` records the agent's answer, for a
# shadow user as well as a veto one, where an older koto passed it unjudged.
# /work-on's scrutiny tells the agent to answer, and an older koto
# has no such command. 0.21.0 is the release that journals a check's findings
# and disputes and returns a passing check's warn-stage findings to the agent
# as advisories (tsukumogami/koto#393), which is what makes a rule at warn
# reach the agent rather than behave as shadow (references/check-lifecycle.md).
# 0.22.0 is the release that ships `koto session link --dispatched-by`, which
# skill-session.sh's adopt and open --dispatched-by and /work-on's opener run,
# `koto init --dispatched-by`, which /execute's coordinated step agent passes,
# and `koto session hierarchy`, which answers whether a session may be
# reclaimed (references/skill-session-convention.md).
# 0.31.0 is the release that records a rule a directive carries
# (`directive_rules`, a rule_delivered event with via: directive) and delivers
# an empty capture under `capture_allow_empty`: /work-on's probe states use
# both (docs/guides/probe.md), and a template that has them doesn't compile on
# an older koto.
# 0.33.0 is the release that ships `koto review record <session> code-round`,
# which writes a pull request review panel to the run journal as a code review
# round and one verdict per seat, apart from the document review kinds:
# skills/coordinate/scripts/review-round.sh sends every round it records there.
# 0.37.0 is the release whose `koto overrides record` takes a decider
# (`--by person:<handle>`, with `--surface` and `--link`) and records the
# decision with the override: /work-on's panel verdict directives have the run
# record a person's override of a panel gate naming that person, and an older
# koto refuses the flags.
# 0.42.0 is the release that records a question as an `escalate` with a typed
# recipient, a label, a need and a content hash, stores the content once
# (`koto decisions content`), lists open questions for a person or a position
# (`koto decisions open`), and records a person's answer only from the pointer
# to the question prompt that asked it (`koto decisions answer --by person:...
# --prompt`): `shirabe question` raises, lists, renders and answers through
# them, and an older koto has none of them.
# 0.48.0 is the release with the combined read of a position's tree (`koto
# decisions open --person owner --at <position> --format v1`): one walk of the
# sessions dispatched at and below the position, across machines, returning
# each open question with its raiser and what it waits on, and the parts it
# couldn't read as `unread`. `shirabe question pending`, `question render
# --person owner` and /coordinate's report-questions.sh read through it, and
# an older koto has no `--format v1`.
# 0.49.0 is the release that stamps a request leg with who bound it and who
# wrote its result (`bound_by`, `promoted_by`, and `different_driver` on a
# self-attached leg, tsukumogami/koto#930 and #931): /coordinate's
# leg-origin.sh compares them with the worker it launched before a leg result
# lands, and an older koto writes neither stamp.
# 0.56.0 is the release that accepts a state's `wait:` list and records it as
# the session's declared wait on every tick that ends there: the templates
# mark their waiting states with it (references/template-waits.tsv), and a
# template that has one doesn't compile on an older koto.
# 0.59.0 is the release that sets the directory a session runs in (`koto
# session update --execution-dir`) and deprecates `koto session rebind`:
# /execute's step-group.sh sets each step's child to run in the step's own
# worktree and back with it, and an older koto refuses the flag.
# 0.59.1 is the release that, on the cloud backend, registers the children of a
# batch an older koto started when this host holds no copy of them
# (tsukumogami/koto#1112): 0.59.0 skips them and starts each one a second time,
# so an /execute batch taken up on another host would run its steps twice.
# 0.65.0 is the release that records a typed reply in a session another program
# holds, when that program states in the session's record that a person sent it,
# and that refuses a question card that ended without an answer (skipped,
# dismissed or closed after a wait) with the code `prompt_unanswered`
# (tsukumogami/koto#1399): an older koto refuses every such reply, and can
# record the text an unanswered card leaves as the person's answer.
# Raise it in the pull request that adopts a feature from a
# newer koto: change FLOOR, run scripts/koto-minimum-consistency_test.sh, and
# update each restatement it names, adding to this paragraph what the new
# release brings.
#
# The FLOOR line is also read at skill load. scripts/lib/preflight-minimum.sh
# reads it from the installed plugin to report a koto below the minimum, so
# the line's shape -- FLOOR="${KOTO_FLOOR:-MAJOR.MINOR.PATCH}" -- is a runtime
# contract, not only CI's. KOTO_FLOOR is honoured here only; the preflight
# ignores it, so the environment can't lower the minimum a user is held to.
#
# Usage: scripts/assert-koto-floor.sh
#        scripts/assert-koto-floor.sh --print-floor
#
# --print-floor prints the floor defined below and exits, ignoring KOTO_FLOOR
# and checking no koto. It is how everything else reads the minimum
# (check-koto-entry-floor.yml, check-koto-release.sh and its test, the
# consistency test), so the value has one definition and one reader.
#
# Environment:
#   KOTO_BIN     the koto binary to check (default: `koto` from PATH)
#   KOTO_FLOOR   override the floor (used by the tests; ignored by --print-floor)
#
# Exit codes:
#   0 -- koto is present and at or above the floor, or --print-floor printed it
#   1 -- koto is missing, its version is unreadable, or it is below the floor,
#        or the defined floor is not MAJOR.MINOR.PATCH
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile, no sort -V.

set -uo pipefail

PRINT_FLOOR=0
if [ "${1-}" = "--print-floor" ]; then
    PRINT_FLOOR=1
    unset KOTO_FLOOR
fi

FLOOR="${KOTO_FLOOR:-0.65.0}"
KOTO="${KOTO_BIN:-koto}"

# semver_ge A B -- exit 0 when MAJOR.MINOR.PATCH A >= B, compared numerically
# field by field. Missing fields count as 0; any pre-release or build suffix on
# the patch field is dropped.
semver_ge() {
    local a="$1" b="$2" i x y
    local IFS=.
    # shellcheck disable=SC2206
    local av=($a) bv=($b)
    for i in 0 1 2; do
        x="${av[$i]:-0}"; x="${x%%[!0-9]*}"; x="${x:-0}"
        y="${bv[$i]:-0}"; y="${y%%[!0-9]*}"; y="${y:-0}"
        if [ "$((10#$x))" -gt "$((10#$y))" ]; then return 0; fi
        if [ "$((10#$x))" -lt "$((10#$y))" ]; then return 1; fi
    done
    return 0
}

FLOOR="${FLOOR#v}"
if ! grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' <<<"$FLOOR"; then
    echo "assert-koto-floor: the floor \"$FLOOR\" is not a MAJOR.MINOR.PATCH version" >&2
    exit 1
fi

if [ "$PRINT_FLOOR" -eq 1 ]; then
    printf '%s\n' "$FLOOR"
    exit 0
fi

if ! command -v "$KOTO" >/dev/null 2>&1; then
    echo "assert-koto-floor: koto is not on PATH; shirabe needs koto $FLOOR or later" >&2
    exit 1
fi

VERSION_LINE=$("$KOTO" version 2>/dev/null | head -1)
echo "koto version: ${VERSION_LINE:-<no output>}"
GOT=$(printf '%s' "$VERSION_LINE" | sed -n 's/^koto v\{0,1\}\([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\).*$/\1/p')
if [ -z "$GOT" ]; then
    echo "assert-koto-floor: cannot read a version from \`$KOTO version\`; shirabe needs koto $FLOOR or later" >&2
    exit 1
fi
if ! semver_ge "$GOT" "$FLOOR"; then
    echo "assert-koto-floor: koto on PATH is $GOT, below the floor $FLOOR; upgrade koto" >&2
    exit 1
fi
echo "assert-koto-floor: koto $GOT meets the floor $FLOOR"
