# test_cut.sh -- stops a script part way through, for a suite's cases that cut a
# script and run it again. Not shipped behaviour. Sourced by a *_test.sh, which
# must have set $T, its scratch directory, first. testdata/test-lib.sh sets it
# for pick-facts, state-holding and teardown-defect, and for
# checks-route_engine through testdata/coordinate-engine-lib.sh;
# dispatch-worker, land-merge and teardown-pass set their own
# (testdata/board/helpers.sh sets none).
#
# cut_run <before|after> <glob> <command> [args...]
#     Runs the command in a process group of its own with a shim for koto, gh
#     and niwa first on PATH. Each shim passes its call on to the command PATH
#     named before, until the call whose line
#     (`koto context add s k ...`, one space between words) matches <glob>:
#     then it kills the whole group with SIGKILL, before the call is made or
#     after it returned, as a cut session would. CUT_NTH=<n> takes the nth
#     matching call instead of the first. stdout, stderr and the exit status go
#     to $T/cut/out, $T/cut/err and CUT_RC. stdin is empty.
# cut_hit
#     Whether the last cut_run was cut: a case that never reached its call has
#     tested nothing, and says so by this.
#
# The command is an external one, never a shell function; the variables it reads
# must be exported. bash 3.2.

cut_run() {
    local when=$1 glob=$2 c
    shift 2
    mkdir -p "$T/cut/bin"
    rm -f "$T/cut/hit" "$T/cut/n" "$T/cut/pid"
    for c in koto gh niwa; do
        [ -x "$T/cut/bin/$c" ] && continue
        cat >"$T/cut/bin/$c" <<'SHIM'
#!/usr/bin/env bash
line="${0##*/} $*"
PATH=$CUT_PATH
hit=0
# shellcheck disable=SC2254 # the caller's glob is meant to be one
case "$line" in
    $CUT_GLOB)
        echo x >>"$CUT_DIR/n"
        [ "$(grep -c . "$CUT_DIR/n")" -ne "$CUT_NTH" ] || hit=1 ;;
esac
cut_now() { : >"$CUT_DIR/hit"; kill -9 -- "-$(cat "$CUT_DIR/pid")"; sleep 5; }
[ "$hit" = 0 ] || [ "$CUT_WHEN" != before ] || cut_now
[ "$hit" = 1 ] || exec "${0##*/}" "$@"
"${0##*/}" "$@"
cut_now
SHIM
        chmod +x "$T/cut/bin/$c"
    done
    # Job control gives the background command a group of its own, led by it.
    set -m
    CUT_DIR="$T/cut" CUT_PATH="$PATH" CUT_GLOB="$glob" CUT_WHEN="$when" CUT_NTH="${CUT_NTH:-1}" PATH="$T/cut/bin:$PATH" \
        bash -c 'echo "$$" >"$CUT_DIR/pid"; exec "$@"' cut "$@" </dev/null >"$T/cut/out" 2>"$T/cut/err" &
    { wait "$!"; CUT_RC=$?; } 2>/dev/null
    set +m
}
cut_hit() { [ -e "$T/cut/hit" ]; }
