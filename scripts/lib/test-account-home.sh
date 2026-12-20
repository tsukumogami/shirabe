# test-account-home.sh -- sourced, never run: where a suite may write the
# harness records a person's answer needs, so none lands under the real
# account home of a developer's machine.
#
# koto and shirabe find a harness record under the account home the user
# database names (`~$(id -un)`), never under $HOME. Only their debug builds
# read KOTO_TEST_ACCOUNT_HOME first; a release build carries no trace of the
# name. So a suite has three places it might write a record, and picks one:
#
#   - debug builds of both koto and shirabe: a stand-in account home under the
#     suite's own scratch directory, removed with it;
#   - release builds on a GitHub-hosted Actions runner: the runner's own
#     account home, which goes with the job. A self-hosted runner may run as a
#     developer's own user, so it doesn't count;
#   - anywhere else: nowhere. Each case that needs a record prints a SKIP line
#     (skip_record) and the suite runs on to its own result. On any GitHub
#     Actions runner that isn't hosted, that would leave CI not running those
#     cases, so the choice fails instead and the suite reports it.
#
# The skip is per case, never the whole suite's: nothing here exits, and a
# suite that sources this ends with its own pass and fail counts, so no row
# in scripts/ci/declared-skips.tsv is needed (AGENTS.md, "A Suite That Skips
# Itself").
#
# Functions:
#
#   records_home_choose <scratch dir> <koto binary> <shirabe binary>
#       Exports KOTO_TEST_ACCOUNT_HOME=<scratch dir>/account (made, with its
#       .claude/projects), then sets RECORDS_HOME to the account home records
#       go under, or to empty when there is none, and prints one NOTE line
#       saying which. Pass the binaries the suite runs: a stand-in koto first
#       on PATH is not the one to judge. Returns 0 with RECORDS_HOME set or
#       empty; 1 when there is nowhere to write and this is a GitHub Actions
#       runner, and 2 when the stand-in can't be made, each with
#       RECORDS_WHY saying why: the suite fails with it.
#
#   records_dir_make <name>
#       With RECORDS_HOME set, makes RECORDS, a folder of its own under
#       $RECORDS_HOME/.claude/projects named <name>.XXXXXX, holding a file
#       `placeholder` at once. Returns 1 with RECORDS_WHY set when it can't.
#       The suite removes "$RECORDS" at exit, as it removes its scratch
#       directory.
#
#   skip_record <case>
#       Prints `SKIP: <case>: it needs a harness record, and there is nowhere
#       to write one` and counts it in RECORD_SKIPS.
#
#   records_skipped_since <count>
#       Prints a note to append to a result line whose cases include some
#       skipped since RECORD_SKIPS was <count>, and nothing when none was, so
#       a line that passes says it passed without them.
#
# Bash 3.2 safe: the macOS legs run on the floor (scripts/check-bash-floor.sh).

RECORDS_HOME=""
RECORDS=""
RECORDS_WHY=""
RECORD_SKIPS=0

# _records_reads_test_home <binary>: the binary holds the stand-in's name,
# which only a debug build does.
_records_reads_test_home() {
    [ -n "$1" ] && LC_ALL=C grep -a -q KOTO_TEST_ACCOUNT_HOME "$1" 2>/dev/null
}

records_home_choose() {
    RECORDS_HOME=""
    RECORDS_WHY=""
    export KOTO_TEST_ACCOUNT_HOME="$1/account"
    if ! mkdir -p "$KOTO_TEST_ACCOUNT_HOME/.claude/projects"; then
        RECORDS_WHY="cannot make the stand-in account home $KOTO_TEST_ACCOUNT_HOME"
        return 2
    fi
    if _records_reads_test_home "$2" && _records_reads_test_home "$3"; then
        RECORDS_HOME=$KOTO_TEST_ACCOUNT_HOME
        echo "NOTE: debug builds of koto and shirabe -- harness records go under a stand-in account home"
        return 0
    fi
    if [ "${GITHUB_ACTIONS:-}" = true ] && [ -n "${RUNNER_TEMP:-}" ] \
        && [ "${RUNNER_ENVIRONMENT:-}" = github-hosted ]; then
        unset KOTO_TEST_ACCOUNT_HOME
        RECORDS_HOME=$(eval echo "~$(id -un)")
        echo "NOTE: release builds on a GitHub-hosted runner -- harness records go under the runner's own account home ($RECORDS_HOME)"
        return 0
    fi
    echo "NOTE: koto (${2:-none}) or shirabe (${3:-none}) is not a debug build and this is not a GitHub-hosted runner -- the cases that need a harness record are skipped, since they would write under the real account home"
    if [ "${GITHUB_ACTIONS:-}" = true ]; then
        RECORDS_WHY="the cases that need a harness record can't run on this Actions runner, and CI has to run them"
        return 1
    fi
    return 0
}

records_dir_make() {
    RECORDS_WHY=""
    if [ -z "$RECORDS_HOME" ]; then
        RECORDS_WHY="no account home to write harness records under"
        return 1
    fi
    # A fresh home has no .claude/projects until something makes it.
    if ! mkdir -p "$RECORDS_HOME/.claude/projects"; then
        RECORDS_WHY="cannot make $RECORDS_HOME/.claude/projects"
        return 1
    fi
    if ! RECORDS=$(mktemp -d "$RECORDS_HOME/.claude/projects/$1.XXXXXX"); then
        RECORDS=""
        RECORDS_WHY="cannot make a record folder under $RECORDS_HOME/.claude/projects"
        return 1
    fi
    # Never an empty folder: Claude Code's periodic cleanup seems to remove
    # empty folders under .claude/projects, and the first record may come late.
    : >"$RECORDS/placeholder"
}

skip_record() {
    RECORD_SKIPS=$((RECORD_SKIPS + 1))
    echo "SKIP: $1: it needs a harness record, and there is nowhere to write one"
}

records_skipped_since() {
    [ "$RECORD_SKIPS" -gt "$1" ] || return 0
    printf ' (without its %s case(s) that need a harness record, skipped above)' "$((RECORD_SKIPS - $1))"
}
