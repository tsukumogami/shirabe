# process-running-testlib.sh -- whether a process a test stopped is still
# running. Sourced by test suites, never run. It defines functions only and
# changes no shell option.
#
# `kill -0` alone can't tell: it also answers for a zombie, a process that is
# dead and only waiting for its parent to reap it. A script that stops
# processes it isn't the parent of leaves them to whatever adopts them, which
# may take a while to reap them, so a case can meet one.
#
# The cases for process_running are in scripts/koto-open_test.sh.

# process_running <pid> -- true unless the process is gone, or is a zombie. A
# state ps doesn't give counts as running for as long as `kill -0` answers. ps
# rather than /proc, which macOS lacks. An empty <pid> reads as not running, so
# a caller checks first that it has one.
process_running() {
    local state
    kill -0 "$1" 2>/dev/null || return 1
    state=$(ps -o stat= -p "$1" 2>/dev/null | tr -d ' ')
    case "$state" in
        Z*) return 1 ;;
        "") kill -0 "$1" 2>/dev/null ;;
        *) return 0 ;;
    esac
}
