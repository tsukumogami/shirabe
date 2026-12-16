# suite-skip.sh -- how a suite says it skipped itself, and how a launcher
# reads that back.
#
# A suite that decides not to run (a tool it needs is missing, a host it
# can't reach) used to print a SKIP line and exit 0, which every launcher
# read as a pass. Now it calls suite_skip, which prints one reason line and
# exits SUITE_SKIP_CODE. A launcher reads the suite's exit code and log with
# suite_skip_verdict and gets `self-skipped`, never `passed`.
#
# Source it; never run it. scripts/lib/koto-test-guard.sh sources it, so a
# suite that sources the guard has suite_skip already; any other suite adds
#
#     . "$(dirname "$0")/<path to>/scripts/lib/suite-skip.sh" || exit 1
#
# It defines functions and SUITE_SKIP_* variables and changes no shell
# option, so a caller under `set -euo pipefail` can source it as it stands.
#
# suite_skip "<reason>"
#     Prints exactly one line, `SUITE-SKIPPED: <reason>`, with any newline in
#     the reason turned into a space, and exits SUITE_SKIP_CODE. Call it in
#     the suite's own shell: inside ( ), $( ) or a pipeline the exit would
#     only end that subshell and the suite would carry on, so it refuses
#     there (BASH_SUBSHELL is not 0). It also refuses an empty reason. A
#     refusal prints why on stderr and exits 2, which every launcher reads as
#     a failure.
#
# suite_skip_verdict <rc> <log>
#     Sets SUITE_SKIP_RESULT and SUITE_SKIP_REASON from a suite's exit code
#     and its log, and returns 0:
#       - rc 0: `passed`;
#       - rc SUITE_SKIP_CODE: the last line of the log that starts with
#         `SUITE-SKIPPED: `, once colour codes and a trailing CR are
#         stripped, gives `self-skipped` and its reason. With no such line,
#         or one whose reason is empty, the result is `failed`: an exit
#         code alone never reads as a skip;
#       - any other rc, a non-numeric one included: `failed`.
#     SUITE_SKIP_REASON is empty unless the result is `self-skipped`.
#
# The literal 87 appears here and in the launchers' own tests; everything
# else uses SUITE_SKIP_CODE. 77 already means "refused" in several of this
# repository's scripts, and 64 to 86 are taken, which is why it is 87.
#
# bash 3.2 floor: nothing here needs more.

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    echo "suite-skip.sh is a library: source it from a suite or a runner" >&2
    exit 2
fi

SUITE_SKIP_CODE=87

suite_skip() {
    local reason="$*"
    if [ "${BASH_SUBSHELL:-0}" != 0 ]; then
        echo "suite_skip: called in a subshell (BASH_SUBSHELL=$BASH_SUBSHELL), where its exit would end only the subshell; call it in the suite's own shell" >&2
        exit 2
    fi
    if [ -z "$reason" ]; then
        echo "suite_skip: a skip needs a reason" >&2
        exit 2
    fi
    reason=$(printf '%s' "$reason" | tr '\n\r' '  ')
    printf 'SUITE-SKIPPED: %s\n' "$reason"
    exit "$SUITE_SKIP_CODE"
}

suite_skip_verdict() {
    local rc=$1 log=$2 esc line
    SUITE_SKIP_RESULT=failed
    SUITE_SKIP_REASON=""
    case "$rc" in
        0) SUITE_SKIP_RESULT=passed; return 0 ;;
        "$SUITE_SKIP_CODE") ;;
        *) return 0 ;;
    esac
    [ -f "$log" ] || return 0
    esc=$(printf '\033')
    line=$(sed -e "s/${esc}\[[0-9;]*[A-Za-z]//g" -e 's/\r$//' "$log" 2>/dev/null \
        | grep '^SUITE-SKIPPED: ' | tail -n 1)
    line=${line#SUITE-SKIPPED: }
    # A reason of blanks only is no reason.
    case "$line" in
        *[![:space:]]*)
            SUITE_SKIP_RESULT=self-skipped
            SUITE_SKIP_REASON=$line
            ;;
    esac
    return 0
}
