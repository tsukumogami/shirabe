# takeover-flags.sh -- whether the running koto can take a run over, for the
# coordinate engine suites. Not shipped behaviour.
#
# entry-floor runs the engine suites against the oldest koto shirabe supports
# (scripts/assert-koto-floor.sh --print-floor). That floor, 0.49.0, lists both
# `koto init --continues` and `--supersede` in its `koto init --help`, so every
# takeover case runs there; this file still guards a koto below it, run
# locally. A case that needs the flags can't run on such a koto, so a suite
# declares each such case instead and the case is left out with a line naming
# it. If the floor ever drops below a koto with the flags, a suite that ends
# through suite_skip on that account skips under CI, and the CI rule fails it
# until scripts/ci/declared-skips.tsv declares it.
#
# Sourced at a suite's top level, after the koto-test-guard.sh line, with koto
# on PATH and HERE set to the suite's directory (coordinate-engine-lib.sh
# needs it too):
#
#     . "$HERE/testdata/takeover-flags.sh"
#
# Sourcing reads `koto init --help` once and sets TAKEOVER_FLAGS to 1 when it
# lists both --continues and --supersede, 0 otherwise: a takeover is
# `koto init --continues <pred> --supersede`, and --supersede needs
# --continues. Then, per case:
#
#     if needs_takeover "3: past the hop cap"; then
#         ...the case...
#     fi
#
# needs_takeover <case> returns 0 when the flags are there. Without them it
# prints `left out <case>: this koto has no init --continues or --supersede`,
# adds one to TAKEOVER_LEFT_OUT and returns 1. A suite whose remaining cases
# all need the flags can end there in one line:
#
#     needs_takeover "4-7: the takeover" || { echo "...summary..."; [ "$FAIL" -eq 0 ]; exit; }
#
# A case that runs only on a koto without the flags tests TAKEOVER_FLAGS = 0.
#
# bash 3.2 floor: plain case matching only.

TAKEOVER_FLAGS=0
TAKEOVER_LEFT_OUT=0
# A --help that fails reads as no flags; its stderr stays in the suite's output.
_tf_help=$(koto init --help) || _tf_help=
case "$_tf_help" in
    *--continues*) case "$_tf_help" in *--supersede*) TAKEOVER_FLAGS=1 ;; esac ;;
esac
unset _tf_help

needs_takeover() { # needs_takeover <case>
    [ "$TAKEOVER_FLAGS" = 1 ] && return 0
    TAKEOVER_LEFT_OUT=$((TAKEOVER_LEFT_OUT + 1))
    printf 'left out %s: this koto has no init --continues or --supersede\n' "$1"
    return 1
}
