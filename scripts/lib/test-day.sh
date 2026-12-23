# test-day.sh -- the run's UTC day, for a suite that compares it with a day
# a script stamps later.
#
# A suite that read the day once at the start and compared it with a day a
# script wrote later failed whenever the run crossed 00:00 UTC between the
# two reads: the script stamped the new day and the suite still expected the
# old one. No script these suites drive takes its day from a variable, so the
# clock can't be pinned; instead the suite reads the day again after the
# write and accepts a stamp of the start day or of the day it reads then.
#
# Source it; never run it:
#
#     . "$(dirname "$0")/<path to>/scripts/lib/test-day.sh" || exit 1
#
# It sets one variable, defines one function and changes no shell option.
#
# SHIRABE_TEST_DAY
#     The UTC day (YYYY-MM-DD) when the suite sourced this file, the day
#     its expected values are built from. A value already set is kept, which
#     is how a run forces a crossing: SHIRABE_TEST_DAY=<the day before> makes
#     every stamp the suite reads back land on the day after its start day.
#     A value that isn't a YYYY-MM-DD day fails the source (status 1).
#
# day_fold
#     A filter for a value read back after a script stamped it. It reads the
#     UTC day again; when that differs from SHIRABE_TEST_DAY, the run crossed
#     midnight since it started, and it rewrites every occurrence of the later
#     day to SHIRABE_TEST_DAY, so an expected value built from the start day
#     matches a stamp of either day. The rewrite doesn't know which field is
#     the stamp: any other date in the value that equals the later day is
#     rewritten too, so fold only values whose dates are stamps or start-day
#     values. A stamp of any other day still differs, and a run that crosses
#     midnight twice isn't covered. When the two reads agree it passes the
#     value through unchanged.

: "${SHIRABE_TEST_DAY:=$(date -u +%Y-%m-%d)}"
[[ $SHIRABE_TEST_DAY =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || {
    echo "test-day.sh: SHIRABE_TEST_DAY is not a YYYY-MM-DD day: $SHIRABE_TEST_DAY" >&2
    return 1
}

day_fold() {
    local now
    now=$(date -u +%Y-%m-%d)
    if [ "$now" = "$SHIRABE_TEST_DAY" ]; then
        cat
    else
        sed "s/$now/$SHIRABE_TEST_DAY/g"
    fi
}
