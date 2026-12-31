#!/usr/bin/env bash
# reconcile-pass_test.sh -- reconcile-pass.sh advances a visit's work file in
# bounded passes, prints exactly one capturable line, writes only reconcile/
# context keys, and seals a report only when every re-check is done;
# reconcile-report-get.sh accepts only the report the seal names, and refuses
# with 3 one sealed before the run was imported here; its --md puts the record
# line coordinate-report.sh --record-line prints (a stand-in here) third, exits
# 4 printing nothing with no role row, and leaves the sealed report as it was.
#
# The scripts run from a copy of the tree. reconcile-read.sh,
# reconcile-check.sh and the record feature's coord-log.sh are stand-ins
# beside them; koto (a context store in a directory) and git are stand-ins on
# PATH. Every call is logged. The pass runs through its test entry with a
# clock file: a stand-in re-check adds its cost to the clock, and a wait adds
# to it instead of sleeping, so the 20-second cutoff and the 30-second re-read
# are tested without waiting. After each pass the test plays the engine: the
# printed line becomes the latest RECONCILE_SEAL capture. Cases holding an
# action-limit file run the pass under a stand-in for koto's 30-second action
# limit, which kills a tick whose clock passes it: a long chain walk, a
# re-check past its budget and a late record read each have to end pending
# before it.
#
# Usage: bash skills/coordinate/scripts/reconcile-pass_test.sh
# Exit codes: 0 all pass; 1 a failure.
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH"

PASS=0
FAIL=0
ok()  { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n%s\n' "$1" "${2-}"; }
check() { if [ "$2" = 0 ]; then ok "$1"; else bad "$1" "${3-}"; fi; }
eq() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "want [$2], got [$3]"; fi; }

T=$(mktemp -d "${TMPDIR:-/tmp}/reconcile-pass-test.XXXXXX") || exit 1
ktg_on_exit 'rm -rf "$T"'
# The pass makes its working directory under TMPDIR, and the planting cases
# glob TMPDIR for it: a TMPDIR of the suite's own keeps both away from another
# suite's pass running at the same time (check-skill.sh runs suites in parallel).
mkdir -p "$T/tmp" && export TMPDIR="$T/tmp"

SC="$T/tree/skills/coordinate/scripts"
mkdir -p "$SC" "$T/tree/skills/execute/scripts" "$T/tree/scripts/lib" "$T/bin"
cp "$HERE/../../../scripts/lib/claim-state.sh" "$T/tree/scripts/lib/"
for f in reconcile-pass.sh reconcile-deps.sh state-read.sh reconcile-report.sh reconcile-report-get.sh dispatch-common.sh worker-join.sh parent-read.sh state-schema.jq; do cp "$HERE/$f" "$SC/"; done
cp "$HERE/../../execute/scripts/coord-common.sh" "$T/tree/skills/execute/scripts/"
P="$SC/reconcile-pass.sh"
G="$SC/reconcile-report-get.sh"

sha() { if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -d' ' -f1; else shasum -a 256 | cut -d' ' -f1; fi; }

# The record reader: serves <case>/read.out with exit <case>/read.rc, and
# writes <case>/reasoning.src to --reasoning-out when present. It logs the
# per-read deadline it was given to <case>/read.deadline, names the part it
# reads on stderr the way the real reader does, adds <case>/read.cost seconds
# to the clock (none when absent) and sleeps <case>/read.sleep real seconds.
cat > "$SC/reconcile-read.sh" <<'STUB'
#!/usr/bin/env bash
echo "read $*" >> "$STUB_DIR/log"
printf '%s\n' "${RECONCILE_READ_DEADLINE-}" > "$STUB_DIR/read.deadline"
out=""
while [ $# -gt 0 ]; do [ "$1" = --reasoning-out ] && out=$2; shift; done
[ -n "$out" ] && [ -f "$STUB_DIR/reasoning.src" ] && cp "$STUB_DIR/reasoning.src" "$out"
echo "reconcile-read: reading the record's sections" >&2
if [ -f "$STUB_DIR/read.cost" ] && [ -n "${CLOCK-}" ]; then
    # The same lock and whole-file write as the re-check stand-ins below.
    w=0
    until ( set -C; : > "$CLOCK.lock" ) 2>/dev/null; do
        w=$((w + 1)); [ "$w" -gt 200 ] && { echo "stand-in: clock lock held past 10s" >&2; exit 98; }
        sleep 0.05
    done
    now=$(cat "$CLOCK")
    tmp=$(mktemp "$CLOCK.XXXXXX") || { rm -f "$CLOCK.lock"; echo "stand-in: can't write the clock" >&2; exit 98; }
    echo $(( now + $(cat "$STUB_DIR/read.cost") )) > "$tmp" && mv "$tmp" "$CLOCK"
    rm -f "$CLOCK.lock"
    [ -n "${ACTION_LIMIT-}" ] && { . "$ACTION_LIMIT"; action_limit; }
fi
[ -f "$STUB_DIR/read.sleep" ] && sleep "$(cat "$STUB_DIR/read.sleep")"
# The pass waits for this read before it launches any re-check, so a plant
# made here is in place before every launch.
[ -f "$STUB_DIR/plant-on.read" ] && sh "$STUB_DIR/plant"
cat "$STUB_DIR/read.out" 2>/dev/null
exit "$(cat "$STUB_DIR/read.rc" 2>/dev/null || echo 0)"
STUB

# The re-checks: one fact per call, from <case>/check.<sub>.<ident>.<N> (the
# Nth call for that sub and identifying argument), else check.<sub>.<N>, else
# check.<sub>, else a default ok fact. Each call adds <case>/cost.<sub>
# seconds (default 1) to the clock and logs the clock, its deadline and the
# number of re-checks running at once.
cat > "$SC/reconcile-check.sh" <<'STUB'
#!/usr/bin/env bash
sub=$1; shift
ident=$(printf '%s' "${2-}" | tr -c 'A-Za-z0-9._-' '_')
# One marker file per running stand-in: the count of markers is how many run
# at once. A stand-in the pass stops takes its marker with it: the trap is set
# before the marker exists, and the short sleeps below run in the background
# under `wait`, which a trapped TERM interrupts. A foreground sleep would hold
# the trap, and the marker, until it ended, so the stopped stand-in and the one
# the pass starts in its place would both be counted.
mark="$STUB_DIR/running.$$"; trap 'rm -f "$mark"' EXIT TERM; : > "$mark"
c=$(ls "$STUB_DIR"/running.* 2>/dev/null | wc -l | tr -d ' ')
m=$(cat "$STUB_DIR/max" 2>/dev/null || echo 0); [ "$c" -gt "$m" ] && echo "$c" > "$STUB_DIR/max"
# The same count per sub, in max.<sub>, from a marker of its own.
smark="$STUB_DIR/sub.$sub.$$"; trap 'rm -f "$mark" "$smark"' EXIT TERM; : > "$smark"
c=$(ls "$STUB_DIR"/sub."$sub".* 2>/dev/null | wc -l | tr -d ' ')
m=$(cat "$STUB_DIR/max.$sub" 2>/dev/null || echo 0); [ "$c" -gt "$m" ] && echo "$c" > "$STUB_DIR/max.$sub"
# Up to four stand-ins run at once, so the clock's read-and-add holds a lock:
# without it two stand-ins read the same time and one cost is lost.
# The lock is a file bash itself creates under noclobber (`set -C`), which
# opens it with O_EXCL, not a `mkdir`: the uutils mkdir that Ubuntu 26.04
# ships as /usr/bin/mkdir can exit 0 when it loses a race to create the same
# directory, so two stand-ins both took the lock and an advance was lost
# (#1611; uutils/coreutils#13970).
# The lock and the clock write use only bash and tools run-tests.sh's
# restricted PATH carries (rm, sleep, cat, mktemp, mv), and the wait is
# bounded: a lock left behind fails the case rather than hanging the job.
w=0
until ( set -C; : > "$CLOCK.lock" ) 2>/dev/null; do
    w=$((w + 1)); [ "$w" -gt 200 ] && { echo "stand-in: clock lock held past 10s" >&2; exit 98; }
    sleep 0.05 & wait $!
done
now=$(cat "$CLOCK")
# Written whole: a temp file of this writer's own, renamed into place. The pass
# reads the clock without the lock, and a truncate-then-write would let it read
# an empty file (#481).
tmp=$(mktemp "$CLOCK.XXXXXX") || { rm -f "$CLOCK.lock"; echo "stand-in: can't write the clock" >&2; exit 98; }
echo $(( now + $(cat "$STUB_DIR/cost.$sub" 2>/dev/null || echo 1) )) > "$tmp" && mv "$tmp" "$CLOCK"
rm -f "$CLOCK.lock"
[ -n "${ACTION_LIMIT-}" ] && { . "$ACTION_LIMIT"; action_limit; }
key="$sub.$ident"; nf="$STUB_DIR/.n.$key"; n=$(( $(cat "$nf" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$nf"
echo "$now $sub $* D=${RECONCILE_READ_DEADLINE-} BD=${RECONCILE_BOARD_DEADLINE-}" >> "$STUB_DIR/checks"
[ -f "$STUB_DIR/hang.$sub" ] && sleep 60
# Real seconds a re-check of this sub takes, under `wait` so a stop ends it.
[ -f "$STUB_DIR/sleep.$sub" ] && { sleep "$(cat "$STUB_DIR/sleep.$sub")" & wait $!; }
if [ "$sub" = deferral ]; then
    rf=""; prev=""; for a in "$@"; do [ "$prev" = --row-file ] && rf=$a; prev=$a; done
    [ -n "$rf" ] && cat "$rf" >> "$STUB_DIR/rows-seen" && echo >> "$STUB_DIR/rows-seen"
fi
if [ -f "$STUB_DIR/inject.$sub" ] && [ -f "$WORKFILE" ]; then
    jq -c '.facts["h0.pr"] = {kind: "pr", status: "ok", state: "MERGED", draft: false, head: "x", merge_state: "UNKNOWN", base: "main", read_at: "t", t: 0}' "$WORKFILE" > "$WORKFILE.x" && mv "$WORKFILE.x" "$WORKFILE"
fi
[ -f "$STUB_DIR/reenter.$sub" ] && echo 99 > "$STUB_DIR/visit"
[ -f "$STUB_DIR/look-on.$sub" ] && sh "$STUB_DIR/look"
sleep 0.2 & wait $!
# A clock jq can't take, left just before this re-check ends: the pass's next
# fold of this fact then has a time it can't write.
# `0x10` is a number to bash's arithmetic (16) and not to jq, so the pass
# reads it without complaint and fails at its next jq write that takes the
# time: the plan read or collect's fact write, both of which must refuse.
# This write skips the lock; the stand-in is the last to touch the clock.
if [ -f "$STUB_DIR/garble.$sub" ]; then
    tmp=$(mktemp "$CLOCK.XXXXXX") || { echo "stand-in: can't write the clock" >&2; exit 98; }
    echo 0x10 > "$tmp" && mv "$tmp" "$CLOCK"
fi
# A re-check that prints nothing: the file's text to stderr, exit 64.
[ -f "$STUB_DIR/silent.$sub" ] && { cat "$STUB_DIR/silent.$sub" >&2; exit 64; }
for f in "$STUB_DIR/check.$key.$n" "$STUB_DIR/check.$sub.$n" "$STUB_DIR/check.$sub"; do
    [ -f "$f" ] && { cat "$f"; exit 0; }
done
case "$sub" in
    pr) echo '{"kind":"pr","status":"ok","state":"OPEN","draft":false,"head":"1111111111111111111111111111111111111111","merge_state":"CLEAN","base":"main","read_at":"t"}' ;;
    board) echo '{"kind":"board","status":"ok","verdict":"holds","at":"x","read_at":"t"}' ;;
    branch) echo '{"kind":"branch","status":"ok","state":"present","tip":"1111111111111111111111111111111111111111","read_at":"t"}' ;;
    appeared) echo '{"kind":"appeared","status":"ok","prs":[],"read_at":"t"}' ;;
    host) echo '{"kind":"host","status":"ok","state":"found","reads":1,"path":"/home/someone/ws/ws+w_topic-0123abc","read_at":"t"}' ;;
    inventory) echo '{"kind":"inventory","status":"ok","taken":true,"items":[],"truncated":false,"read_at":"t"}' ;;
    leg) echo '{"kind":"leg","status":"ok","disposition":"open","result":"","read_at":"t"}' ;;
    merge) echo '{"kind":"merge","status":"ok","verdict":"confirmed","reason":"","read_at":"t"}' ;;
    close) echo '{"kind":"close","status":"ok","verdict":"confirmed","reason":"","read_at":"t"}' ;;
    teardown) echo '{"kind":"teardown","status":"ok","verdict":"confirmed","reason":"","reads":1,"read_at":"t"}' ;;
    deferral) echo '{"kind":"deferral","status":"ok","disposed":false,"how":"no disposition","read_at":"t"}' ;;
    files) echo '{"kind":"files","status":"ok","paths":["docs/a.md"],"truncated":false,"read_at":"t"}' ;;
    question) echo '{"kind":"question","status":"ok","open":true,"outcome":"","read_at":"t"}' ;;
    escalated) echo '{"kind":"question","status":"ok","open":true,"outcome":"","read_at":"t","wording":null}' ;;
esac
STUB

# koto's action limit, played by the stand-ins that move the clock: a pass run
# with ACTION_LIMIT set (pass, below, sets it for a case holding an
# action-limit file) is killed once the clock passes <case>/limit, its tick's
# start plus 30, as koto kills an action at its 30-second limit, and whatever
# it had yet to write is lost. <case>/killed records that it happened, and the
# tick's stderr ends with koto's own message for it.
cat > "$T/limit.sh" <<'STUB'
action_limit() {
    [ -f "$STUB_DIR/limit" ] || return 0
    [ "$(cat "$CLOCK")" -gt "$(cat "$STUB_DIR/limit")" ] || return 0
    : > "$STUB_DIR/killed"
    kill -KILL "$(cat "$STUB_DIR/pass.pid")" 2>/dev/null
    echo "command timed out after 30 seconds" >> "$STUB_DIR/stderr"
    exit 137
}
STUB

# The record feature's session-log helper, for the calls the pass and the
# report reader make. The visit is <case>/visit; the latest capture is
# <case>/capture.
# chain-start walks the chain in <case>/chain, one start a line, S's own
# first and then each run before it (members S, m1, m2, ...); without that
# file the chain is S at the run start and, when <case>/chain-start holds a
# time, one run before it. Each hop logs its number to <case>/hops and adds
# <case>/hop.cost seconds to the clock (none when absent). --back-to,
# --deadline (on this clock, not the wall's) and --from behave as
# coord-log.sh's, but the walk here knows its end without reading it.
cat > "$SC/coord-log.sh" <<'STUB'
#!/usr/bin/env bash
echo "coord-log $*" >> "$STUB_DIR/log"
cmd=$1; shift
S="" ST="" TOK="" NAME="" BACK="" DL="" FROM=""
while [ $# -gt 0 ]; do
    case "$1" in
        --session) S=$2; shift 2 ;; --state) ST=$2; shift 2 ;; --token) TOK=$2; shift 2 ;;
        --name) NAME=$2; shift 2 ;; --back-to) BACK=$2; shift 2 ;; --deadline) DL=$2; shift 2 ;;
        --from) FROM=$2; shift 2 ;; *) shift ;;
    esac
done
clock() { cat "${CLOCK:-/dev/null}" 2>/dev/null || echo 0; }
h() { if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -d' ' -f1; else shasum -a 256 | cut -d' ' -f1; fi; }
case "$cmd" in
    seal)
        [ -f "$STUB_DIR/visit" ] || exit 2
        v=$(cat "$STUB_DIR/visit")
        printf '%s sealed:%s:%s\n' "$TOK" "$v" "$(printf '%s|%s|%s|%s' "$S" "$ST" "$v" "$TOK" | h)" ;;
    capture)
        [ -s "$STUB_DIR/capture" ] || exit 1
        c=$(cat "$STUB_DIR/capture")
        if [ -n "$ST" ]; then
            case "$c" in *" sealed:"*) ;; *) exit 1 ;; esac
            seal=${c##* sealed:}; body=${c% sealed:*}; v=${seal%%:*}
            [ "$v" = "$(cat "$STUB_DIR/visit")" ] || exit 1
            [ "${seal#*:}" = "$(printf '%s|%s|%s|%s' "$S" "$ST" "$v" "$body" | h)" ] || exit 1
        fi
        printf '%s\n' "$c" ;;
    run-start) echo 2026-09-27T00:00:00Z ;;
    chain-start)
        starts=()
        if [ -f "$STUB_DIR/chain" ]; then
            while IFS= read -r l; do starts+=("$l"); done < "$STUB_DIR/chain"
        else
            starts=(2026-09-27T00:00:00Z)
            [ -s "$STUB_DIR/chain-start" ] && starts+=("$(cat "$STUB_DIR/chain-start")")
        fi
        # The cursor is "<hops> <start> <earliest> <member> <seen...>".
        i=0 start=${starts[0]} moved=0
        if [ -n "$FROM" ]; then i=${FROM%% *}; r=${FROM#* }; start=${r%% *}; r=${r#* }; least=${r%% *}; else least=$start; fi
        t0=$(clock)
        # In coord-log.sh's order: the bound, then the deadline, and only
        # then whether a run is left, so a deadline can stop a call that has
        # no hop left, as the real walk learns that only once it reads the
        # member's links.
        while :; do
            [ -n "$BACK" ] && ! [[ ${least:0:16} > ${BACK:0:16} ]] && break
            if [ -n "$DL" ] && [ "$moved" = 1 ] && [ $(( $(clock) - t0 )) -ge "$DL" ]; then
                seen=$S j=1
                while [ "$j" -le "$i" ]; do seen="$seen m$j"; j=$((j + 1)); done
                printf 'partial %s %s %s %s %s\n' "$i" "$start" "$least" "${seen##* }" "$seen"
                exit 3
            fi
            [ $((i + 1)) -lt "${#starts[@]}" ] || break
            i=$((i + 1)); start=${starts[$i]}; moved=1
            if [[ ${start:0:16} < ${least:0:16} ]]; then least=$start; fi
            echo "$i" >> "$STUB_DIR/hops"
            if [ -f "$STUB_DIR/hop.cost" ]; then
                tmp=$(mktemp "$CLOCK.XXXXXX") || { echo "stand-in: can't write the clock" >&2; exit 98; }
                echo $(( $(clock) + $(cat "$STUB_DIR/hop.cost") )) > "$tmp" && mv "$tmp" "$CLOCK"
                [ -n "${ACTION_LIMIT-}" ] && { . "$ACTION_LIMIT"; action_limit; }
            fi
        done
        # A bounded walk prints the earliest start it met, an unbounded one
        # the last, as coord-log.sh does.
        if [ -n "$BACK" ]; then printf '%s\n' "$least"; else printf '%s\n' "$start"; fi ;;
    directed-since)
        if [ -s "$STUB_DIR/directed" ]; then cat "$STUB_DIR/directed"; exit 1; fi; exit 0 ;;
    *) exit 64 ;;
esac
STUB

# The misbehavior findings reader, at the plugin's scripts/misbehavior.sh:
# prints <case>/findings.out (nothing when absent) and exits
# <case>/findings.rc (0 when absent), with <case>/findings.err on stderr;
# every call logged to <case>/findings.log.
mkdir -p "$T/tree/scripts"
cat > "$T/tree/scripts/misbehavior.sh" <<'STUB'
#!/usr/bin/env bash
echo "misbehavior $*" >> "$STUB_DIR/findings.log"
cat "$STUB_DIR/findings.out" 2>/dev/null
cat "$STUB_DIR/findings.err" >&2 2>/dev/null
exit "$(cat "$STUB_DIR/findings.rc" 2>/dev/null || echo 0)"
STUB
chmod +x "$T/tree/scripts/misbehavior.sh"

# The record line: prints <case>/record-line, exiting with <case>/record-line.rc
# (0 when absent); every call logged.
cat > "$SC/coordinate-report.sh" <<'STUB'
#!/usr/bin/env bash
echo "coordinate-report $*" >> "$STUB_DIR/log"
rc=$(cat "$STUB_DIR/record-line.rc" 2>/dev/null || echo 0)
[ "$rc" = 0 ] && cat "$STUB_DIR/record-line"
exit "$rc"
STUB

# koto: a context store in <case>/ctx; every call logged. With <case>/koto.cost
# each call adds that many seconds to the clock: a slow backend's per-call
# cost. No re-check runs while the pass makes a koto call, so it takes no lock.
cat > "$T/bin/koto" <<'STUB'
#!/usr/bin/env bash
echo "koto $*" >> "$STUB_DIR/log"
if [ -f "$STUB_DIR/koto.cost" ] && [ -n "${CLOCK-}" ]; then
    now=$(cat "$CLOCK")
    tmp=$(mktemp "$CLOCK.XXXXXX") || { echo "stand-in: can't write the clock" >&2; exit 98; }
    echo $(( now + $(cat "$STUB_DIR/koto.cost") )) > "$tmp" && mv "$tmp" "$CLOCK"
    [ -n "${ACTION_LIMIT-}" ] && { . "$ACTION_LIMIT"; action_limit; }
fi
[ "$1" = context ] || exit 2
mkdir -p "$STUB_DIR/ctx"
if [ "$2" = list ]; then
    ls "$STUB_DIR/ctx" | sed 's#%#/#g' | awk -v p="${5-}" 'index($0, p) == 1' | jq -R . | jq -sc .
    exit 0
fi
k=$(printf '%s' "$4" | sed 's#/#%#g')
case "$2" in
    add) if [ "${5-}" = --from-file ]; then cp "$6" "$STUB_DIR/ctx/$k"; else cat > "$STUB_DIR/ctx/$k"; fi ;;
    remove) rm -f "$STUB_DIR/ctx/$k" ;;
    get) [ -f "$STUB_DIR/ctx/$k" ] || exit 1; cat "$STUB_DIR/ctx/$k" ;;
    exists) [ -f "$STUB_DIR/ctx/$k" ] ;;
    *) exit 2 ;;
esac
STUB
# git: only the pass's own repository read.
cat > "$T/bin/git" <<'STUB'
#!/usr/bin/env bash
echo "git $*" >> "$STUB_DIR/log"
case " $* " in *" rev-parse --show-toplevel "*) [ -f "$STUB_DIR/top" ] && { cat "$STUB_DIR/top"; exit 0; }; exit 128 ;; esac
exit 99
STUB
# The settle stand-in, for both writes it runs: the holding settle logs
# its arguments to <case>/settles and
# prints <case>/settle.out, else a settled fact. --successor logs to
# <case>/succs and prints <case>/succ.out, else the row left as it was.
cat > "$SC/reconcile-settle.sh" <<'STUB'
#!/usr/bin/env bash
if [ "$1" = --successor ]; then
    echo "$*" >> "$STUB_DIR/succs"
    cat "$STUB_DIR/succ.out" 2>/dev/null || echo '{"kind":"successor","status":"ok","before":"","now":"","settled":false,"session":"","listing":"","reason":"","read_at":"t"}'
    exit 0
fi
echo "$*" >> "$STUB_DIR/settles"
cat "$STUB_DIR/settle.out" 2>/dev/null || echo '{"kind":"settle","status":"ok","settled":true,"reason":"","read_at":"t"}'
STUB
# The legs classification, the pass's other write: logs its arguments to
# <case>/legs and prints <case>/legs.out, else a re-legged fact.
cat > "$SC/reconcile-legs.sh" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$STUB_DIR/legs"
cat "$STUB_DIR/legs.out" 2>/dev/null || echo '{"kind":"legs","status":"ok","outcome":"relegged","now":"leg req_9:deliver","reason":"","read_at":"t"}'
STUB
# The owed verdicts, the pass's third write at roadmap scope: logs its
# arguments to <case>/owes and prints <case>/owe.out, else a fact owing
# nothing, so every case without the file reads as it did before the write.
cat > "$SC/reconcile-owe.sh" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$STUB_DIR/owes"
cat "$STUB_DIR/owe.out" 2>/dev/null || echo '{"kind":"owe","status":"ok","owed":[],"reason":"","read_at":"t"}'
STUB
# An owed answer's retry, the pass's write for an owner answer koto hasn't
# recorded (shirabe#2306): logs its arguments to <case>/oweds and prints
# <case>/owed.out, else a fact still owed.
cat > "$SC/owed-answer.sh" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$STUB_DIR/oweds"
cat "$STUB_DIR/owed.out" 2>/dev/null || echo '{"kind":"owed","status":"ok","state":"owed","tries":1,"cause":"koto_timeout","reason":"","read_at":"t"}'
STUB
# The start's authority record (authority-refresh.sh --from-start): logs its
# arguments, and whether the pass's record-read cache reached it, to
# <case>/authority.
cat > "$SC/authority-refresh.sh" <<'STUB'
#!/usr/bin/env bash
echo "$* once=${RS_ONCE:+set}" >> "$STUB_DIR/authority"
echo 'authority: 0 entries, latest answered'
STUB
chmod +x "$SC"/*.sh "$T/bin/koto" "$T/bin/git"

SESSION=coordinate-plugin-system-20260927T000000Z
CASES=0
new_case() {
    CASES=$((CASES + 1))
    CASE="$T/case-$CASES-$1"
    SDIR="$CASE/sessions/$SESSION"
    mkdir -p "$CASE/ctx" "$SDIR"
    : > "$CASE/log"; : > "$CASE/checks"
    echo 7 > "$CASE/visit"
    echo 1000 > "$CASE/clock"
}
# pass -- one pass through the test entry; the line goes to $LINE, and the
# engine's capture becomes it. In a case holding an action-limit file the pass
# runs under the stand-in limit (limit.sh): in the background, its pid in
# <case>/pass.pid, written before it starts. A pass killed there prints
# nothing koto would capture, so the capture keeps the last tick's line, and
# KILLED is 1.
pass() {
    KILLED=0
    if [ -f "$CASE/action-limit" ]; then
        rm -f "$CASE/killed"
        echo $(( $(cat "$CASE/clock") + 30 )) > "$CASE/limit"
        STUB_DIR="$CASE" CLOCK="$CASE/clock" WORKFILE="$SDIR/coordinate-reconcile/visit.json" PATH="$T/bin:$PATH" GH_TOKEN="${TOKEN-}" \
            ACTION_LIMIT="$T/limit.sh" bash -c 'echo $$ > "$0" && exec "$@"' "$CASE/pass.pid" \
            bash "$P" --test-entry --clock-file "$CASE/clock" --session "$SESSION" --session-dir "$SDIR" > "$CASE/out" 2> "$CASE/stderr" &
        wait $!
        RC=$?
        rm -f "$CASE/limit" "$CASE/pass.pid"
        if [ -f "$CASE/killed" ]; then KILLED=1 LINE=; return; fi
        LINE=$(cat "$CASE/out")
    else
        LINE=$(STUB_DIR="$CASE" CLOCK="$CASE/clock" WORKFILE="$SDIR/coordinate-reconcile/visit.json" PATH="$T/bin:$PATH" GH_TOKEN="${TOKEN-}" \
            bash "$P" --test-entry --clock-file "$CASE/clock" --session "$SESSION" --session-dir "$SDIR" 2> "$CASE/stderr")
        RC=$?
    fi
    printf '%s\n' "$LINE" > "$CASE/capture"
}
get() { STUB_DIR="$CASE" PATH="$T/bin:$PATH" bash "$G" --session "$SESSION" "$@" 2>/dev/null; }
ctx() { cat "$CASE/ctx/$(printf '%s' "$1" | sed 's#/#%#g')" 2>/dev/null; }
has_ctx() { [ -f "$CASE/ctx/$(printf '%s' "$1" | sed 's#/#%#g')" ]; }
tick() { echo $(( $(cat "$CASE/clock") + $1 )) > "$CASE/clock"; }
lines_ok() {  # every line the pass printed is one of the three grammars and capturable
    grep -Eq '^(pending:[0-9]+:[0-9]+:[0-9a-f]{64}|blocked:(none|unreadable)|reconciled [0-9a-f]{64} sealed:[0-9]+:[0-9a-f]{64})$' <<<"$1" \
        && grep -Eq '^[A-Za-z0-9 :/_.@-]*$' <<<"$1" && [ "$(printf '%s\n' "$1" | wc -l | tr -d ' ')" = 1 ]
}

SHA1=1111111111111111111111111111111111111111
SHA2=2222222222222222222222222222222222222222
hold() {  # hold <worker> <pull_request> [extra jq]
    local extra=${3-}
    [ -n "$extra" ] || extra='{}'
    jq -nc --arg w "$1" --arg pr "$2" --arg sha "$SHA1" "{unit: \"Feature\", entry_point: \"/shirabe:deliver\", mode: \"--auto\", phase: \"executing\", dispatch_status: \"dispatched\", return_path: \"message\", worker: \$w, repo: \"acme/widgets\", branch: (\"feat/\" + \$w), verified_head: \$sha, dispatched: \"2026-09-26\", pull_request: \$pr} + ($extra)"
}
record() {  # record <holdings-json-array> [side-effects] [deferrals]
    jq -nc --argjson h "$1" --argjson s "${2:-[]}" --argjson d "${3:-[]}" \
        '{status: "found", scope: {kind: "roadmap", name: "plugin-system", repo: "acme/widgets"},
          record: {written: "2026-09-26T12:00:00Z", source: "record", handoff_date: null},
          holdings: [$h[] | {row: ., source: "record"}], deferrals: [$d[] | {row: ., source: "record"}],
          side_effects: [$s[] | {row: ., source: "record"}], unparseable: [], reasoning: null}' > "$CASE/read.out"
}
PR12='[#12](https://github.com/acme/widgets/pull/12)'

echo "== a full reconcile =="
new_case full
record "[$(hold with-pr "$PR12"),$(hold no-pr "")]" \
    '[{"action":"merge","target":"#12","verified_head":"'$SHA1'","attempted":"2026-09-26T11:00Z","how_to_confirm":"compare"},{"action":"teardown","target":"old-worker","verified_head":"","attempted":"2026-09-26T11:00Z","how_to_confirm":"listing"},{"action":"notify","target":"someone","verified_head":"","attempted":"2026-09-26T11:00Z","how_to_confirm":"ask"}]' \
    '[{"deferral":"flaky test","reason":"later","raised":"2026-09-25T10:00Z","disposition":""}]'
echo "$CASE" > "$CASE/top"
pass
lines_ok "$LINE"; check "the first pass prints one capturable line" $? "$LINE"
case "$LINE" in pending:7:*) ok "a teardown's second listing read, 30 seconds on, leaves the first pass pending" ;; *) bad "a teardown's second listing read, 30 seconds on, leaves the first pass pending" "$LINE $(cat "$CASE/stderr")" ;; esac
has_ctx reconcile/progress; check "a pending pass says why in reconcile/progress" $?
has_ctx reconcile/report.json && bad "no report before every re-check is done" || ok "no report before every re-check is done"
tick 31
pass
lines_ok "$LINE"; check "the second pass prints one capturable line" $? "$LINE"
case "$LINE" in "reconciled "*" sealed:7:"*) ok "the visit's last re-check done, the report is sealed to the visit" ;; *) bad "the visit's last re-check done, the report is sealed to the visit" "$LINE $(cat "$CASE/stderr")" ;; esac
has_ctx reconcile/progress && bad "progress is cleared once the report is sealed" || ok "progress is cleared once the report is sealed"
[ "$(ctx reconcile/report.json | sha)" = "$(printf '%s' "$LINE" | cut -d' ' -f2)" ]; check "the seal names the stored report's sha256" $?
get --check; check "the report reader accepts the sealed report" $?
ctx reconcile/report.md | grep -q '^# Reconcile report'; check "the rendered report is stored beside it" $?
ctx reconcile/report.json | jq -e '[.side_effects[] | .code] == ["confirmed", "confirmed", "not_rechecked"]' >/dev/null; check "a merge and a teardown are confirmed; any other side effect is not re-checked" $? "$(ctx reconcile/report.json | jq -c .side_effects)"
[ "$(grep -c ' teardown ' "$CASE/checks")" = 2 ]; check "a teardown is confirmed by two listing reads" $? "$(cat "$CASE/checks")"
ctx reconcile/report.md | grep -q 'ran from outside the repository'; check "the report says where the scripts ran from" $?
bad_keys=$(grep '^koto context \(add\|remove\)' "$CASE/log" | awk '{print $5}' | grep -v '^reconcile/' || true)
[ -z "$bad_keys" ]; check "the pass writes and removes only reconcile/ keys" $? "$bad_keys"
leak=$(cat "$CASE"/ctx/* | grep -c -e "$SESSION" -e '/home/someone' -e 'ws+w_topic' -e '0123abc' || true)
[ "$leak" = 0 ]; check "no stored key carries the session id, an instance path or a job id" $?
pass
case "$LINE" in "reconciled "*" sealed:7:"*) ok "a later tick in the same visit says the same sealed line" ;; *) bad "a later tick in the same visit says the same sealed line" "$LINE" ;; esac

echo "== blocked =="
for c in "none 3" "unreadable 4" "unreadable 5"; do
    set -- $c
    new_case "blocked-$1-$2"
    echo "{\"status\":\"x\",\"reason\":\"the reader said so\"}" > "$CASE/read.out"; echo "$2" > "$CASE/read.rc"
    pass
    [ "$LINE" = "blocked:$1" ]; check "a record read exiting $2 prints blocked:$1" $? "$LINE"
    ctx reconcile/refusal | grep -q "case: $1"; check "reconcile/refusal names the case ($1, exit $2)" $?
    has_ctx reconcile/report.json && bad "no report when blocked (exit $2)" || ok "no report when blocked (exit $2)"
done
new_case blocked-late
record "[]"; echo 20 > "$CASE/read.sleep"; echo 21 > "$CASE/koto.cost"
# The reader's deadline is the pass's own: the time left before the 24-second
# mark, here 3 s after a listing that cost 21. This stand-in outlives it.
start=$SECONDS
LINE=$(STUB_DIR="$CASE" CLOCK="$CASE/clock" PATH="$T/bin:$PATH" bash "$P" --test-entry --clock-file "$CASE/clock" --session "$SESSION" --session-dir "$SDIR" 2>/dev/null)
[ "$LINE" = blocked:unreadable ]; check "a record read that runs out its deadline is blocked" $? "$LINE"
ctx reconcile/refusal | grep -q 'timed out'; check "and the refusal says it timed out" $?
[ "$(cat "$CASE/read.deadline")" = 3 ]; check "the record read gets the time left before the 24-second mark" $? "$(cat "$CASE/read.deadline")"
[ "$(ctx reconcile/refusal | sed -n 's/^reason: //p')" = "reading the record timed out after 3 s, while reading the record's sections" ]
check "the refusal names the read's budget and the part it was reading" $? "$(ctx reconcile/refusal)"
[ $((SECONDS - start)) -lt 10 ]; check "the read is cut at its 3-second budget" $? "$((SECONDS - start))s"
new_case slow-read
record "[]"; echo 14 > "$CASE/read.sleep"
# A record that reads fine in 14 s, past the 12 s the pass once gave its read
# (shirabe#1140): the pass goes on and seals the visit.
pass
case "$LINE" in
    "reconciled "*" sealed:7:"*) ok "a record read that takes 14 s, past 12, goes on to seal the visit" ;;
    *) bad "a record read that takes 14 s, past 12, goes on to seal the visit" "$LINE $(ctx reconcile/refusal | tr '\n' ' ')" ;;
esac
[ "$(cat "$CASE/read.deadline")" = 24 ]; check "a pass that starts on time gives its record read 24 s" $? "$(cat "$CASE/read.deadline")"
new_case late-read-findings
record "[]"; echo 20 > "$CASE/read.cost"
# Every record with a scope repository has one re-check, the misbehavior
# findings read: a late read leaves it, and the next pass reads it and seals.
pass
[[ $LINE =~ ^pending:7:1:[0-9a-f]{64}$ ]]; check "a late read of a record with nothing else leaves the findings read" $? "$LINE $(tail -3 "$CASE/stderr")"
grep -q 'pending with 1 re-checks left: fo (findings)$' "$CASE/stderr"; check "  ... and names it" $? "$(tail -2 "$CASE/stderr")"
[ ! -e "$CASE/findings.log" ]; check "  ... launching it on the next pass, not this one" $? "$(cat "$CASE/findings.log" 2>/dev/null)"
rm -f "$CASE/read.cost"
pass
case "$LINE" in "reconciled "*" sealed:7:"*) ok "  ... which seals the visit" ;; *) bad "  ... which seals the visit" "$LINE $(tail -3 "$CASE/stderr")" ;; esac
eq "  ... with one read of the scope's findings" "misbehavior read --open --repo acme/widgets --closed-by $SESSION" "$(cat "$CASE/findings.log" 2>/dev/null)"
new_case late-read
# A record whose scope names no repository has no findings read, so a late
# read leaves nothing to re-check.
record "[]"; echo 20 > "$CASE/read.cost"
jq -c '.scope.repo = ""' "$CASE/read.out" > "$CASE/read.x" && mv "$CASE/read.x" "$CASE/read.out"
# A read that ends at the 20-second cutoff leaves the report and its seal to
# the next tick: the seal's koto calls might not fit this one's 30 seconds.
pass
[[ $LINE =~ ^pending:7:0:([0-9a-f]{64})$ ]]; check "a record read ending at the cutoff ends the pass pending with 0 left" $? "$LINE $(tail -3 "$CASE/stderr")"
lines_ok "$LINE"; check "the late pass prints one capturable line" $? "$LINE"
[ "${LINE##*:}" = "$(sha < "$SDIR/coordinate-reconcile/visit.json")" ]; check "the pending line names the saved work file" $?
ctx reconcile/progress | grep -q 'read late' && ! ctx reconcile/progress | grep -q 're-checks left'
check "reconcile/progress says the record was read late" $? "$(ctx reconcile/progress)"
has_ctx reconcile/report.json && bad "no report after a late record read" || ok "no report after a late record read"
[ ! -s "$CASE/checks" ]; check "a late record read launches no re-check" $? "$(cat "$CASE/checks")"
rm -f "$CASE/read.cost"
pass
case "$LINE" in
    "reconciled "*" sealed:7:"*) ok "the next pass seals the visit" ;;
    *) bad "the next pass seals the visit" "$LINE $(tail -3 "$CASE/stderr")" ;;
esac
[ "$(grep -c '^read ' "$CASE/log")" = 1 ]; check "the next pass trusts the work file and doesn't read the record again" $? "$(grep '^read ' "$CASE/log")"
[ "$(ctx reconcile/report.json | sha)" = "$(printf '%s' "$LINE" | cut -d' ' -f2)" ]; check "and the stored report is the one it sealed" $?
new_case late-read-holding
record "[$(hold no-pr "")]"; echo 21 > "$CASE/read.cost"
pass
[[ $LINE =~ ^pending:7:([1-9][0-9]*):[0-9a-f]{64}$ ]]; check "a late read with a holding ends pending with its re-checks left" $? "$LINE"
[ ! -s "$CASE/checks" ]; check "and launches none of them past the cutoff" $? "$(cat "$CASE/checks")"
ctx reconcile/progress | grep -q 're-checks left'; check "and its progress counts them" $? "$(ctx reconcile/progress)"

echo "== the misbehavior findings read =="
new_case findings
record "[]"
printf '#5 open\n#9 fix-named\n' > "$CASE/findings.out"
pass
case "$LINE" in "reconciled "*" sealed:7:"*) ok "a pass with the findings read seals" ;; *) bad "a pass with the findings read seals" "$LINE $(tail -3 "$CASE/stderr")" ;; esac
eq "  ... the sealed report carries the read's lines, graded measured" \
    '{"repo":"acme/widgets","lines":["#5 open","#9 fix-named"],"grade":"measured","reason":""}' "$(ctx reconcile/report.json | jq -c .findings)"
ctx reconcile/report.md | grep -qF -- '- [#5](https://github.com/acme/widgets/issues/5) open (measured).'
check "  ... and the rendered report lists them" $? "$(ctx reconcile/report.md)"
new_case findings-settled
record "[]"
printf '#5 open\n#6 closed-local by=manager class=none reason=Told the worker again.\n#8 dismissed by=manager class=none reason=The café file was right.\n' > "$CASE/findings.out"
pass
ctx reconcile/report.md | grep -qF -- '- [#6](https://github.com/acme/widgets/issues/6) closed-local by=manager class=none reason=Told the worker again. (measured).'
check "a finding the session closed itself is in the report, with class and reason" $? "$(ctx reconcile/report.md)"
ctx reconcile/report.md | grep -qF -- '- [#8](https://github.com/acme/widgets/issues/8) dismissed by=manager class=none reason=The café file was right. (measured).'
check "  ... and so is one it dismissed" $? "$(ctx reconcile/report.md)"
new_case findings-failed
record "[]"
echo 2 > "$CASE/findings.rc"; echo "misbehavior: gh: Server Error (HTTP 502)" > "$CASE/findings.err"
pass
case "$LINE" in "reconciled "*" sealed:7:"*) ok "a failed findings read still seals" ;; *) bad "a failed findings read still seals" "$LINE $(tail -3 "$CASE/stderr")" ;; esac
eq "  ... reported not verified with the reader's reason, never none open" \
    '{"repo":"acme/widgets","lines":[],"grade":"not verified","reason":"misbehavior.sh read --open exited 2: misbehavior: gh: Server Error (HTTP 502)"}' \
    "$(ctx reconcile/report.json | jq -c .findings)"
ctx reconcile/report.json | jq -e '.not_verified | any(.what == "the misbehavior findings of acme/widgets")' > /dev/null
check "  ... and listed under not verified" $? "$(ctx reconcile/report.json | jq -c .not_verified)"
new_case findings-shape
record "[]"
printf '#5 open\nsomething else\n' > "$CASE/findings.out"
pass
eq "a read printing a line of another shape is not verified" \
    "not verified|misbehavior.sh read --open exited 0: it printed a line of another shape" \
    "$(ctx reconcile/report.json | jq -r '.findings | "\(.grade)|\(.reason)"')"

echo "== the budget =="
new_case budget
h="["; for i in 1 2 3 4 5 6 7 8 9 10; do h="$h$(hold "w$i" "[#$i](https://github.com/acme/widgets/pull/$i)"),"; done; h="${h%,}]"
record "$h"
echo 3 > "$CASE/cost.pr"; echo 3 > "$CASE/cost.board"; echo 3 > "$CASE/cost.branch"
pass
case "$LINE" in pending:*) ok "more re-checks than one pass fits leave it pending" ;; *) bad "more re-checks than one pass fits leave it pending" "$LINE" ;; esac
[ "$(cat "$CASE/max")" -le 4 ]; check "at most four re-checks run at once" $? "max $(cat "$CASE/max")"
# The pass logs each launch as "launch <id> at +<s>s with <budget>s".
launches=$(sed -n 's/^reconcile-pass: launch [^ ]* at +\([0-9]*\)s with \([0-9]*\)s$/\1 \2/p' "$CASE/stderr")
[ -n "$launches" ]; check "the pass logs its launches" $?
late=$(printf '%s\n' "$launches" | awk '$1 >= 20')
[ -z "$late" ]; check "no re-check starts at or after 20 seconds" $? "$late"
over=$(printf '%s\n' "$launches" | awk '$1 + $2 > 24')
[ -z "$over" ]; check "every re-check's budget is clipped to the time left before 24 seconds" $? "$over"
over=$(awk '{ split($NF, b, "="); split($(NF-1), d, "="); if (d[2] > 8 || b[2] > 26) print }' "$CASE/checks")
[ -z "$over" ]; check "no re-check is given more than its own deadline" $? "$over"
n=0; while [ "$n" -lt 8 ] && case "$LINE" in pending:*) true ;; *) false ;; esac; do tick 1; pass; n=$((n + 1)); done
case "$LINE" in "reconciled "*) ok "later passes finish the visit" ;; *) bad "later passes finish the visit" "$LINE" ;; esac
lines=$(ctx reconcile/report.md | wc -l | tr -d ' ')
[ "$lines" -le 100 ]; check "a 10-holding report stays within the line bound (40 + 6 per holding)" $? "$lines lines"
ctx reconcile/report.md | grep -q '"kind"' && bad "the report carries no raw read output" || ok "the report carries no raw read output"

new_case overrun
record "[$(hold slow "")]"
# The appeared read costs 40 seconds of the clock and then hangs for real:
# the pass stops it at its budget and doesn't wait on it for its own line.
echo 40 > "$CASE/cost.appeared"
: > "$CASE/hang.appeared"
start=$SECONDS
pass
elapsed=$((SECONDS - start))
[ "$elapsed" -lt 20 ]; check "a re-check past its budget is stopped, and the pass's line doesn't wait for it" $? "${elapsed}s: $LINE"
case "$LINE" in pending:*) ok "and the visit stays pending, to read it again" ;; *) bad "and the visit stays pending, to read it again" "$LINE" ;; esac
# shirabe#1548: the stop is on stderr as it happens, so a tick koto kills
# later still shows which re-check was slow, and the pending exit names what
# is left to read.
grep -Eq '^reconcile-pass: stopped h0\.appeared \(appeared\) at its [0-9]+s budget(, clipped: read again in a later pass|: try 1 of 2)$' "$CASE/stderr"
check "stderr names the re-check still running when the pass gives up, as it stops it" $? "$(cat "$CASE/stderr")"
grep -Eq '^reconcile-pass: pending with [0-9]+ re-checks left: (.*, )?h0\.appeared \(appeared\)(, .*)?$' "$CASE/stderr"
check "the pending exit names the re-check still running when the pass gave up, among those left" $? "$(cat "$CASE/stderr")"

# An inventory that never fits its budget (shirabe#1166): each launch costs 40
# seconds of the clock and then hangs, so the pass stops it every time. Stopped
# with its whole 20-second budget in two passes, it is stored as timed out and
# the visit seals, instead of starting it again on every tick. The holding has
# no branch, so the listing read is the only other re-check.
new_case inventory-never-fits
record "[$(hold slow "" '{"branch": ""}')]"
echo 40 > "$CASE/cost.inventory"
: > "$CASE/hang.inventory"
pass
case "$LINE" in pending:*) ok "an inventory stopped at its whole budget once is read again" ;; *) bad "an inventory stopped at its whole budget once is read again" "$LINE" ;; esac
grep -qx 'reconcile-pass: stopped h0.inv (inventory) at its 20s budget: try 1 of 2' "$CASE/stderr"
check "stderr names the re-check still running at its whole budget, as try 1 of 2" $? "$(cat "$CASE/stderr")"
tick 1; pass
case "$LINE" in "reconciled "*) ok "stopped at its whole budget in two passes, the visit seals" ;; *) bad "stopped at its whole budget in two passes, the visit seals" "$LINE: $(ctx reconcile/progress)" ;; esac
grep -qx 'reconcile-pass: stopped h0.inv (inventory) at its 20s budget: try 2 of 2, stored as timed out' "$CASE/stderr"
check "stderr names the re-check still running at its last try, stored as timed out" $? "$(cat "$CASE/stderr")"
grep -q '^reconcile-pass: pending with ' "$CASE/stderr" && bad "a pass that seals writes no pending line" "$(cat "$CASE/stderr")" || ok "a pass that seals writes no pending line"
[ "$(grep -c ' inventory ' "$CASE/checks")" = 2 ]; check "the inventory was launched twice" $? "$(cat "$CASE/checks")"
ctx reconcile/report.md | grep -q 'inventory could not be taken (timed out: still running at the end of its 20 s budget in 2 passes)'
check "the report says the inventory timed out and was not taken" $? "$(ctx reconcile/report.md)"
jq -e '.not_verified | any(.what == "slow: inventory" and (.reason | startswith("timed out")))' <<<"$(ctx reconcile/report.json)" >/dev/null
check "and lists it as not verified" $? "$(ctx reconcile/report.json)"

# A stop with a clipped budget isn't a try: the record read costs 17 seconds
# and the listing read one more, so the first launch gets 6 of the
# inventory's 20 and the inventory is read again with its whole budget.
new_case inventory-clipped
record "[$(hold slow "" '{"branch": ""}')]"
echo 17 > "$CASE/read.cost"
echo 40 > "$CASE/cost.inventory"
: > "$CASE/hang.inventory"
pass
grep -Eq '^reconcile-pass: stopped h0\.inv \(inventory\) at its [0-9]+s budget, clipped: read again in a later pass$' "$CASE/stderr"
check "stderr names the re-check still running at a clipped budget, to be read again" $? "$(cat "$CASE/stderr")"
tick 1; pass
case "$LINE" in pending:*) ok "a stop with a clipped budget doesn't count as a try" ;; *) bad "a stop with a clipped budget doesn't count as a try" "$LINE" ;; esac
tick 1; pass
case "$LINE" in "reconciled "*) ok "two stops at the whole budget after it seal the visit" ;; *) bad "two stops at the whole budget after it seal the visit" "$LINE" ;; esac
[ "$(grep -c ' inventory ' "$CASE/checks")" = 3 ]; check "the inventory was launched three times" $? "$(cat "$CASE/checks")"

# Four found workers (shirabe#1202): inventories hold at most two of the four
# slots, so the other re-checks always have one, and every inventory is taken.
new_case inventories-share
h="["; for i in 1 2 3 4; do h="$h$(hold "w$i" "" '{"branch": ""}'),"; done; h="${h%,}]"
record "$h" '[{"action": "close", "target": "#9"}]'
echo 2 > "$CASE/sleep.inventory"
n=0; while [ "$n" -lt 6 ]; do pass; case "$LINE" in pending:*) ;; *) break ;; esac; tick 1; n=$((n + 1)); done
case "$LINE" in "reconciled "*) ok "four inventories seal the visit" ;; *) bad "four inventories seal the visit" "$LINE" ;; esac
[ "$(cat "$CASE/max.inventory")" -le 2 ]; check "at most two inventories run at once" $? "max $(cat "$CASE/max.inventory")"
[ "$(grep -c ' inventory ' "$CASE/checks")" = 4 ]; check "and each is taken once" $? "$(cat "$CASE/checks")"

echo "== a worker not found =="
new_case missed-twice
record "[$(hold quiet-one "")]"
echo '{"kind":"host","status":"ok","state":"missed","reads":1,"read_at":"t"}' > "$CASE/check.host"
pass
case "$LINE" in pending:*) ok "a miss with its re-read 30 seconds away leaves the pass pending" ;; *) bad "a miss with its re-read 30 seconds away leaves the pass pending" "$LINE" ;; esac
tick 10; pass
[ "$(grep -c ' host ' "$CASE/checks")" = 1 ]; check "the listing is not read again sooner than 30 seconds" $? "$(cat "$CASE/checks")"
tick 25; pass
t1=$(awk '$2 == "host" {print $1}' "$CASE/checks" | sed -n 1p); t2=$(awk '$2 == "host" {print $1}' "$CASE/checks" | sed -n 2p)
[ -n "$t2" ] && [ $((t2 - t1)) -ge 30 ]; check "the second listing read comes at least 30 seconds after the first" $? "$t1 $t2"
ctx reconcile/report.md | grep -q 'not found on this read'; check "two misses read as not found on this read" $?
exnw=$(ctx reconcile/report.md | grep -A2 '^## Exists nowhere else')
grep -q 'quiet-one' <<<"$exnw"; check "and the worker is listed under Exists nowhere else" $?
ctx reconcile/report.md | grep -q 'inventory could not be taken'; check "with an inventory that couldn't be taken" $?
ctx reconcile/report.md | grep -Eiq '\b(gone|dead|lost)\b.*worker|worker.*\b(gone|dead)\b' && bad "never gone, dead or lost" "$(ctx reconcile/report.md)" || ok "never gone, dead or lost"
new_case missed-then-found
record "[$(hold slow-one "")]"
echo 1015 > "$CASE/clock"; echo 995 > "$CASE/clock.start"
echo '{"kind":"host","status":"ok","state":"missed","reads":1,"read_at":"t"}' > "$CASE/check.host.1"
pass
tick 31; pass
ctx reconcile/report.md | grep -q 'worker found'; check "a miss then a match reads found" $? "$(ctx reconcile/report.md)"
grep -q ' inventory ' "$CASE/checks"; check "and the found instance's inventory is taken" $?
new_case miss-fits
record "[$(hold quick-one "")]"
echo '{"kind":"host","status":"ok","state":"missed","reads":1,"read_at":"t"}' > "$CASE/check.host.1"
# The first read happened in an earlier pass 15 seconds ago: the re-read is
# due 15 seconds into this one, before the cutoff, so this pass waits for it.
pass; tick 15; pass
[ "$(grep -c ' host ' "$CASE/checks")" = 2 ]; check "a re-read that falls before the cutoff is made within the pass" $? "$(cat "$CASE/checks")"

echo "== a holding left dispatching =="
# A refused write after the launch leaves the row dispatching with a live
# worker; the pass settles it once the listing finds the worker and, for a
# leg, the leg is bound.
new_case settle-message
record "[$(hold stuck "" '{dispatch_status: "dispatching", branch: "", verified_head: ""}')]"
pass
case "$LINE" in "reconciled "*) ok "a dispatching row with its worker found is reconciled in one pass" ;; *) bad "a dispatching row with its worker found is reconciled in one pass" "$LINE $(cat "$CASE/stderr")" ;; esac
[ "$(cat "$CASE/settles" 2>/dev/null)" = "--session $SESSION --topic stuck --return-path message" ]; check "the pass settles it, naming the session, topic and return path" $? "$(cat "$CASE/settles" 2>/dev/null)"
chg=$(ctx reconcile/report.md | sed -n '/^## Changed since then/,/^## /p')
grep -q '`stuck`: settled: record said dispatching' <<<"$chg"
check "the settle is reported under Changed since then" $? "$(ctx reconcile/report.md)"
new_case settle-leg-open
record "[$(hold legged "" '{dispatch_status: "dispatching", branch: "", verified_head: "", return_path: "leg req1:work-on"}')]"
pass
[ ! -s "$CASE/settles" ]; check "a leg still open and unbound leaves the row alone" $? "$(cat "$CASE/settles" 2>/dev/null)"
new_case settle-leg-bound
record "[$(hold legged "" '{dispatch_status: "dispatching", branch: "", verified_head: "", return_path: "leg req1:work-on"}')]"
echo '{"kind":"leg","status":"ok","disposition":"bound","result":"","read_at":"t"}' > "$CASE/check.leg"
pass
grep -q -- '--return-path leg req1:work-on' "$CASE/settles" 2>/dev/null; check "a bound leg and a live worker settle the row" $? "$(cat "$CASE/settles" 2>/dev/null) $(cat "$CASE/stderr")"
new_case settle-missed
record "[$(hold gone-quiet "" '{dispatch_status: "dispatching", branch: "", verified_head: ""}')]"
echo '{"kind":"host","status":"ok","state":"missed","reads":1,"read_at":"t"}' > "$CASE/check.host"
pass; tick 31; pass
[ ! -s "$CASE/settles" ]; check "a worker not found is never settled" $? "$(cat "$CASE/settles" 2>/dev/null)"
new_case settle-dispatched
record "[$(hold fine "" '{branch: "", verified_head: ""}')]"
pass
[ ! -s "$CASE/settles" ]; check "a row already dispatched is not written" $? "$(cat "$CASE/settles" 2>/dev/null)"
new_case settle-late
record "[$(hold stuck "" '{dispatch_status: "dispatching", branch: "", verified_head: ""}')]"
# The listing read costs 5 seconds, so a settle launched after it would have
# less than its 20-second budget: it waits for the next pass, which starts
# with it.
echo 5 > "$CASE/cost.host"
pass
case "$LINE" in pending:*) ok "a settle that doesn't fit whole leaves the pass pending" ;; *) bad "a settle that doesn't fit whole leaves the pass pending" "$LINE" ;; esac
[ ! -s "$CASE/settles" ]; check "and isn't started in it" $? "$(cat "$CASE/settles" 2>/dev/null)"
tick 1; pass
case "$LINE" in "reconciled "*) ok "the next pass settles it and seals" ;; *) bad "the next pass settles it and seals" "$LINE $(cat "$CASE/stderr")" ;; esac
[ -s "$CASE/settles" ]; check "with the settle run once" $?
new_case chain-start
record "[]" "[]" '[{"deferral":"flaky test","reason":"later","raised":"2026-09-25T10:00Z","disposition":"carried 2026-09-26T07:30Z: last run"}]'
echo 2026-09-26T07:00:00.000Z > "$CASE/chain-start"
pass
grep -q -- '--chain-start 2026-09-26T07:00:00.000Z' "$CASE/checks"; check "the deferral re-check is given the run's chain start" $? "$(cat "$CASE/checks")"
new_case settle-refused
record "[$(hold stuck "" '{dispatch_status: "dispatching", branch: "", verified_head: ""}')]"
echo '{"kind":"settle","status":"not_verified","reason":"the record refused the write","read_at":"t"}' > "$CASE/settle.out"
pass
nv=$(ctx reconcile/report.md | sed -n '/^## Not verified/,$p')
grep -q 'the record refused the write' <<<"$nv"; check "a refused settle is listed as not verified" $? "$(ctx reconcile/report.md)"
chg=$(ctx reconcile/report.md | sed -n '/^## Changed since then/,/^## /p')
grep -q 'settled' <<<"$chg" && bad "and not reported as changed" || ok "and not reported as changed"

echo "== owner questions and owed answers (shirabe#2306) =="
# The record read's decisions carry a question's identity, its answers and
# owed_answers come from Standing and Work. Each question gets one koto read
# (reconcile-check.sh question), and each owed answer one retry, the pass's
# write (owed-answer.sh --retry), run by the session holding it.
QA=raiser-a/000000000002
QB=raiser-a/000000000003
owed_record() {
    record "[]"
    jq -c --arg a "$QA" --arg b "$QB" '
        .decisions = [{decision: "1", question: "Keep the old flag?", target: "a person", state: "escalated",
                       recommendation: "", reason: "", source: "question \($a)", identity: $a},
                      {decision: "2", question: "Rename the module?", target: "a person", state: "escalated",
                       recommendation: "", reason: "", source: "question \($b)", identity: $b}]
        | .owed_answers = [{identity: $b, row: {item: $b, kind: "owed-answer", who: "coordinate-holder-a",
                            next: "nothing to do: your answer (yes) is kept and will be recorded when koto answers", updated: "2026-09-26T11:00Z"}}]
        | .answers = []' "$CASE/read.out" > "$CASE/read.tmp" && mv "$CASE/read.tmp" "$CASE/read.out"
}
new_case owed-still
owed_record
pass
case "$LINE" in "reconciled "*) ok "a visit with an owed answer seals in one pass" ;; *) bad "a visit with an owed answer seals in one pass" "$LINE $(cat "$CASE/stderr")" ;; esac
[ "$(grep -c ' escalated --identity ' "$CASE/checks")" = 2 ]; check "  ... each question escalated to a person gets one escalated read" $? "$(cat "$CASE/checks")"
[ "$(cat "$CASE/oweds" 2>/dev/null)" = "--session $SESSION --retry --identity $QB --holder coordinate-holder-a --json --read-deadline 4 --retry-deadline 10" ]
check "  ... the owed answer is retried once, by the session holding it" $? "$(cat "$CASE/oweds" 2>/dev/null)"
rep=$(ctx reconcile/report.json)
[ "$(jq -r '[.table[] | select(.unit == "answer to `'"$QB"'`") | .kind + "|" + .status][0]' <<<"$rep")" = "Ongoing|owner answered; not recorded in koto (tries 1, last koto_timeout)" ]
check "  ... a retry that fails leaves it owed and shown, with its tries" $? "$(jq -c .table <<<"$rep")"
[ "$(jq '[.table[] | select(.kind == "Blocked on you" and .unit == "Rename the module?")] | length' <<<"$rep")" = 0 ]
check "  ... and its question is not shown as waiting on the owner" $? "$(jq -c .table <<<"$rep")"
[ "$(jq -r '[.table[] | select(.unit == "Keep the old flag?") | .kind][0]' <<<"$rep")" = "Blocked on you" ]
check "  ... while a question koto shows open and nobody answered stays Blocked on you" $? "$(jq -c .table <<<"$rep")"
new_case owed-recorded
owed_record
echo '{"kind":"owed","status":"ok","state":"recorded","tries":2,"cause":"koto_timeout","reason":"","read_at":"t"}' > "$CASE/owed.out"
echo '{"kind":"question","status":"ok","open":false,"outcome":"answered","read_at":"t","wording":null}' > "$CASE/check.escalated.raiser-a_000000000003.1"
pass
case "$LINE" in "reconciled "*) ok "a later pass whose retry is recorded seals" ;; *) bad "a later pass whose retry is recorded seals" "$LINE $(cat "$CASE/stderr")" ;; esac
md=$(ctx reconcile/report.md)
grep -q "answer to \`$QB\`: recorded in koto by this pass; its Work row left" <<<"$md"
check "  ... and the report names it under Owner answers" $? "$md"
grep -q 'owner answered; not recorded in koto' <<<"$md" && bad "  ... with no owed row left" "$md" || ok "  ... with no owed row left"

echo "== koto's view of escalated questions (shirabe#2333) =="
# An entry escalated to a person gets reconcile-check.sh escalated, with twice
# the question read's budget and half of it per koto read; any other entry
# with a question gets the question read. What koto says reaches the table.
QC=raiser-a/000000000004
esc_record() {
    record "[]"
    jq -c --arg a "$QA" --arg b "$QB" --arg c "$QC" '
        .decisions = [{decision: "1", question: "Keep the old flag?", target: "a person", state: "escalated",
                       recommendation: "", reason: "", source: "question \($a)", identity: $a},
                      {decision: "2", question: "Rename the module?", target: "a person", state: "escalated",
                       recommendation: "", reason: "", source: "question \($b)", identity: $b},
                      {decision: "3", question: "Adopt the new schema?", target: "coordinator schema-rr", state: "escalated",
                       recommendation: "", reason: "", source: "question \($c)", identity: $c}]
        | .owed_answers = [] | .answers = []' "$CASE/read.out" > "$CASE/read.tmp" && mv "$CASE/read.tmp" "$CASE/read.out"
}
new_case escalated-closed
esc_record
echo '{"kind":"question","status":"ok","open":false,"outcome":"withdrawn","read_at":"t","wording":null}' > "$CASE/check.escalated.raiser-a_000000000002.1"
echo '{"kind":"question","status":"ok","open":false,"outcome":"answered","read_at":"t","wording":null}' > "$CASE/check.escalated.raiser-a_000000000003.1"
pass
case "$LINE" in "reconciled "*) ok "a visit with escalated questions seals in one pass" ;; *) bad "a visit with escalated questions seals in one pass" "$LINE $(cat "$CASE/stderr")" ;; esac
[ "$(grep -c " escalated --identity $QA D=8 " "$CASE/checks")" = 1 ] && [ "$(grep -c " escalated --identity $QB D=8 " "$CASE/checks")" = 1 ]
check "  ... each entry escalated to a person gets one escalated read, 8 s per koto read" $? "$(cat "$CASE/checks")"
[ "$(grep -c " question --identity $QC D=8 " "$CASE/checks")" = 1 ] && ! grep -q " escalated --identity $QC " "$CASE/checks"
check "  ... and one escalated to a coordinator gets the question read" $? "$(cat "$CASE/checks")"
grep -q 'launch q[01] at +[0-9]*s with 16s' "$CASE/stderr" && grep -q 'launch q2 at +[0-9]*s with 8s' "$CASE/stderr"
check "  ... with twice the question read's budget" $? "$(grep 'launch q' "$CASE/stderr")"
rep=$(ctx reconcile/report.json)
[ "$(jq '[.table[] | select(.kind == "Blocked on you")] | length' <<<"$rep")" = 0 ]
check "  ... a withdrawn or answered question is not Blocked on you after reconcile" $? "$(jq -c .table <<<"$rep")"
[ "$(jq -r '[.table[] | select(.unit == "Keep the old flag?" or .unit == "Rename the module?") | .kind + "|" + .status] | join(",")' <<<"$rep")" = "Ongoing|closed in koto (withdrawn),Ongoing|closed in koto (answered)" ]
check "  ... each reads closed in koto under Ongoing" $? "$(jq -c .table <<<"$rep")"
new_case escalated-wording
esc_record
echo '{"kind":"question","status":"ok","open":true,"outcome":"","read_at":"t","wording":{"recommendation":"keep","reason":"it is cheap"}}' > "$CASE/check.escalated.raiser-a_000000000002.1"
echo '{"kind":"question","status":"ok","open":true,"outcome":"","read_at":"t","wording":{"need":"credential","needed":"NPM_TOKEN"}}' > "$CASE/check.escalated.raiser-a_000000000003.1"
pass
md=$(ctx reconcile/report.md)
grep -qF '| Blocked on you | Keep the old flag? | N/A | N/A | decide | recommended: keep, because it is cheap |' <<<"$md" \
    && grep -qF '| Blocked on you | Rename the module? | N/A | N/A | decide | needed (credential): NPM_TOKEN |' <<<"$md"
check "an open escalated question's row shows koto's recommendation, or its need" $? "$md"
new_case escalated-unread
esc_record
echo '{"kind":"question","status":"not_verified","reason":"timed out after 8s","read_at":"t"}' > "$CASE/check.escalated.raiser-a_000000000002.1"
pass
md=$(ctx reconcile/report.md)
grep -qF "| Blocked on you | Keep the old flag? | N/A | N/A | decide; koto not read (timed out after 8s) | options and recommendation in question \`$QA\` |" <<<"$md"
check "an unread escalated read keeps the row, saying koto was not read" $? "$md"

echo "== a pending Run successor row =="
# The record read's successor (the Run successor row) is settled by
# reconcile-settle.sh --successor when it reads dispatching or dispatched, and
# a row still pending after it gets the report's Successor pending: line.
succ_row() { jq -c --arg r "$1" '.successor = $r' "$CASE/read.out" > "$CASE/read.tmp" && mv "$CASE/read.tmp" "$CASE/read.out"; }
succ_out() { jq -nc --arg st "$1" --arg b "$2" --arg n "$3" --argjson s "$4" --arg ss "$5" --arg l "$6" --arg r "${7:-}" \
    '{kind: "successor", status: $st, before: $b, now: $n, settled: $s, session: $ss, listing: $l, reason: $r, read_at: "t"}' > "$CASE/succ.out"; }
new_case succ-none
record "[]"
pass
[ ! -s "$CASE/succs" ]; check "no successor row is never settled" $? "$(cat "$CASE/succs" 2>/dev/null)"
grep -q '^Successor pending:' <<<"$(ctx reconcile/report.md)" && bad "  ... and the report has no Successor pending line" "$(ctx reconcile/report.md)" \
    || ok "  ... and the report has no Successor pending line"
[ "$(ctx reconcile/report.json | jq -c 'has("successor")')" = false ]; check "  ... nor a successor key in the report" $? "$(ctx reconcile/report.json)"
new_case succ-settled-row
record "[]"; succ_row "stranded succ-one 2026-09-26"
pass
[ ! -s "$CASE/succs" ]; check "a stranded row is never settled" $? "$(cat "$CASE/succs" 2>/dev/null)"
grep -q '^Successor pending:' <<<"$(ctx reconcile/report.md)" && bad "  ... and gets no Successor pending line" || ok "  ... and gets no Successor pending line"
new_case succ-confirm
record "[]"; succ_row "dispatching succ-one 2026-09-26"
succ_out ok "dispatching succ-one 2026-09-26" "dispatched succ-one 2026-11-25" true succ-one-1a2b listed
pass
case "$LINE" in "reconciled "*) ok "a pending successor row is reconciled in one pass" ;; *) bad "a pending successor row is reconciled in one pass" "$LINE $(cat "$CASE/stderr")" ;; esac
[ "$(cat "$CASE/succs" 2>/dev/null)" = "--successor --session $SESSION" ]; check "the pass settles it, naming the session" $? "$(cat "$CASE/succs" 2>/dev/null)"
rep=$(ctx reconcile/report.md)
grep -q '`succ-one`: the Run successor row settled: record said `dispatching succ-one 2026-09-26`, now `dispatched succ-one 2026-11-25`' <<<"$rep"
check "the settle is reported under Changed since then" $? "$rep"
[ "$(grep -A1 '^Scope: ' <<<"$rep" | sed -n 2p)" = 'Successor pending: the Run successor row reads `dispatched succ-one 2026-11-25`, session `succ-one-1a2b` listed; a new successor can be dispatched once the row reads dispatch-failed or stranded' ]
check "a row still pending is named after the Scope line, with its listed session" $? "$rep"
new_case succ-unconfirmed
record "[]"; succ_row "dispatching succ-one 2026-09-26"
succ_out ok "dispatching succ-one 2026-09-26" "dispatching succ-one 2026-09-26" false "" unlisted
pass
grep -qF "Successor pending: the Run successor row reads \`dispatching succ-one 2026-09-26\`, its launch unconfirmed; to finish it, run \`dispatch-worker.sh --session $SESSION --successor\` again with successor_input.json naming \`succ-one\`" <<<"$(ctx reconcile/report.md)"
check "an unconfirmed launch names the command to run again" $? "$(ctx reconcile/report.md)"
new_case succ-stranded
record "[]"; succ_row "dispatched succ-one 2026-09-26"
succ_out ok "dispatched succ-one 2026-09-26" "stranded succ-one 2026-11-25" true "" unlisted
pass
rep=$(ctx reconcile/report.md)
grep -q 'now `stranded succ-one 2026-11-25`' <<<"$rep"; check "an unlisted dispatched row settled stranded is a change" $? "$rep"
grep -q '^Successor pending:' <<<"$rep" && bad "  ... with no Successor pending line: the slot is free" "$rep" || ok "  ... with no Successor pending line: the slot is free"
new_case succ-unread
record "[]"; succ_row "dispatched succ-one 2026-09-26"
succ_out not_verified "dispatched succ-one 2026-09-26" "dispatched succ-one 2026-09-26" false "" unread "the listing couldn't be read (niwa list); nothing written"
pass
case "$LINE" in "reconciled "*) ok "a settle that couldn't read the listing does not block the pass" ;; *) bad "a settle that couldn't read the listing does not block the pass" "$LINE" ;; esac
rep=$(ctx reconcile/report.md)
sed -n '/^## Not verified/,$p' <<<"$rep" | grep -q "the listing couldn't be read (niwa list)"; check "  ... it is listed as not verified" $? "$rep"
grep -q "^Successor pending: the Run successor row reads \`dispatched succ-one 2026-09-26\`, but the listing couldn't be read" <<<"$rep"
check "  ... and the row is still named pending" $? "$rep"
new_case succ-held
record "[]"; succ_row "dispatched succ-one 2026-09-26"
succ_out not_verified "" "" false "" "" "another process holds the run's successor lock (L); nothing written"
pass
rep=$(ctx reconcile/report.md)
sed -n '/^## Not verified/,$p' <<<"$rep" | grep -q "holds the run's successor lock"; check "a held lock is listed as not verified" $? "$rep"
HMSG=$(bash -c '. "$1" && dc_successor_pending_msg "$2" "dispatched succ-one 2026-09-26" unread' _ "$HERE/dispatch-common.sh" "$SESSION")
[ "$(grep '^Successor pending:' <<<"$rep")" = "Successor pending: $HMSG" ]
check "  ... and the row as read is named pending with the unread sentence, no listing having been read" $? "$rep"

echo "== the owed verdicts of Completed milestones =="
# Once per visit, before the record read, the pass owes the verdict of every
# milestone a roadmap/v4 roadmap reads Completed that the record doesn't owe
# yet (reconcile-owe.sh, a stand-in here); each one owed is reported.
new_case owe-written
record '[]'
echo '{"kind":"owe","status":"ok","owed":["Milestone 3"],"reason":"","read_at":"t"}' > "$CASE/owe.out"
pass
case "$LINE" in "reconciled "*) ok "a visit that owes a verdict seals in one pass" ;; *) bad "a visit that owes a verdict seals in one pass" "$LINE $(cat "$CASE/stderr")" ;; esac
[ "$(cat "$CASE/owes" 2>/dev/null)" = "--session $SESSION" ]; check "the owed verdicts are written once, naming the session" $? "$(cat "$CASE/owes" 2>/dev/null)"
chg=$(ctx reconcile/report.md | sed -n '/^## Changed since then/,/^## /p')
grep -q '`Milestone 3`: verdict owed: the roadmap reads it Completed' <<<"$chg"
check "Milestone 3's owed verdict is reported under Changed since then" $? "$(ctx reconcile/report.md)"
ctx reconcile/report.json | jq -e '[.changes[] | select(.what == "verdict owed") | .topic] == ["Milestone 3"]' >/dev/null
check "  ... and in the sealed report's changes" $? "$(ctx reconcile/report.json | jq -c .changes)"
new_case owe-once
record "[$(hold with-pr "$PR12"),$(hold no-pr "")]" '[{"action":"teardown","target":"old-worker","verified_head":"","attempted":"2026-09-26T11:00Z","how_to_confirm":"listing"}]'
pass
case "$LINE" in pending:7:*) ok "a visit left pending after its first pass" ;; *) bad "a visit left pending after its first pass" "$LINE" ;; esac
tick 31
pass
case "$LINE" in "reconciled "*) ok "  ... seals on the next" ;; *) bad "  ... seals on the next" "$LINE $(cat "$CASE/stderr")" ;; esac
[ "$(grep -c . "$CASE/owes" 2>/dev/null)" = 1 ]; check "  ... having owed the verdicts once in the visit" $? "$(cat "$CASE/owes" 2>/dev/null)"
new_case owe-refused
record '[]'
echo '{"kind":"owe","status":"not_verified","reason":"the record refused the write: no live session","read_at":"t"}' > "$CASE/owe.out"
pass
case "$LINE" in "reconciled "*) ok "a refused owe still seals the visit" ;; *) bad "a refused owe still seals the visit" "$LINE" ;; esac
nv=$(ctx reconcile/report.md | sed -n '/^## Not verified/,$p')
grep -q 'the verdicts owed for Completed milestones: the record refused the write' <<<"$nv"
check "  ... and is listed as not verified" $? "$(ctx reconcile/report.md)"
new_case owe-silent
record '[]'
echo 'not json' > "$CASE/owe.out"
pass
nv=$(ctx reconcile/report.md | sed -n '/^## Not verified/,$p')
grep -q 'the verdicts owed for Completed milestones: it printed nothing readable' <<<"$nv"
check "an owe that printed nothing readable is listed as not verified" $? "$(ctx reconcile/report.md)"

echo "== a pull request in another repository (shirabe#1581) =="
# The holding's repo is acme/widgets; its link names acme/gadgets. The
# stand-in answers by the repository a read is sent to, as GitHub would: in
# acme/widgets there is no pull request #7 and no branch feat/elsewhere.
# seal_visit: passes 31 seconds apart until the visit is sealed.
seal_visit() { local i; for i in 1 2 3 4; do pass; case "$LINE" in "reconciled "*) return 0 ;; esac; tick 31; done; return 1; }
PR7G='[#7](https://github.com/acme/gadgets/pull/7)'
PR7W='[#7](https://github.com/acme/widgets/pull/7)'
SE7='[{"action":"merge","target":"#7","verified_head":"'$SHA1'","attempted":"2026-09-26T11:00Z","how_to_confirm":"compare"},{"action":"close","target":"#7","verified_head":"","attempted":"2026-09-26T11:00Z","how_to_confirm":"read"}]'
wrong_repo() {  # the answers GitHub gives in acme/widgets
    echo '{"kind":"pr","status":"not_verified","reason":"read failed (exit 1): GraphQL: Could not resolve to a PullRequest with the number of 7","read_at":"t"}' > "$CASE/check.pr.acme_widgets.1"
    echo '{"kind":"branch","status":"ok","state":"gone","read_at":"t"}' > "$CASE/check.branch.acme_widgets.1"
}
new_case other-repo
record "[$(hold elsewhere "$PR7G" '{"phase": "scoping"}')]" "$SE7"
wrong_repo
seal_visit; check "a holding linking another repository's pull request is reconciled" $? "$LINE $(cat "$CASE/stderr")"
for want in "pr --repo acme/gadgets --number 7 " "branch --repo acme/gadgets --branch feat/elsewhere " \
            "files --repo acme/gadgets --number 7 " "board --repo acme/gadgets --sha $SHA1 " \
            "merge --repo acme/gadgets --number 7 " "close --repo acme/gadgets --kind pr --number 7 "; do
    grep -q " $want" "$CASE/checks"; check "  ... ${want%% *} is read in the repository the link names" $? "$(cat "$CASE/checks")"
done
grep -q -- '--repo acme/widgets' "$CASE/checks" && bad "  ... and nothing is read in the holding's repo" "$(cat "$CASE/checks")" || ok "  ... and nothing is read in the holding's repo"
chg=$(ctx reconcile/report.md | sed -n '/^## Changed since then/,/^## /p')
grep -q 'now branch gone' <<<"$chg" && bad "  ... the live branch is not reported gone" "$chg" || ok "  ... the live branch is not reported gone"
grep -q '`elsewhere`: pull request is in `acme/gadgets`, not the holding'"'"'s repository `acme/widgets`' <<<"$chg"
check "  ... the report says the link and the holding's repo disagree" $? "$(ctx reconcile/report.md)"
ctx reconcile/report.json | jq -e '.holdings[0].state == "open" and (.not_verified | length) == 0' >/dev/null
check "  ... the pull request reads open, and nothing is left not verified" $? "$(ctx reconcile/report.json | jq -c '{h: .holdings[0].state, nv: .not_verified}')"

# A link that names no repository is read in the holding's repo, as before,
# and so is one that names the holding's own repository; neither is a change.
new_case no-link-repo
record "[$(hold bare '[#12]'),$(hold same "$PR12")]"
seal_visit; check "links naming no repository, or the holding's own, are reconciled" $? "$LINE $(cat "$CASE/stderr")"
[ "$(grep -c ' pr --repo acme/widgets --number 12 ' "$CASE/checks")" = 2 ] && [ "$(grep -c ' branch --repo acme/widgets ' "$CASE/checks")" = 2 ]
check "  ... both are read in the holding's repo" $? "$(cat "$CASE/checks")"
ctx reconcile/report.json | jq -e '.changes | any(.what == "pull request repository") | not' >/dev/null
check "  ... and neither is reported as a disagreement" $? "$(ctx reconcile/report.json | jq -c .changes)"

# Two holdings carry pull request #7, one in acme/gadgets and one in the
# scope's own acme/widgets: a target #7 that names no repository is the
# scope's, whichever row comes first; one naming acme/gadgets is that one.
new_case colliding-numbers
record "[$(hold first "$PR7G" '{"repo": "acme/gadgets"}'),$(hold second "$PR7W")]" \
    '[{"action":"merge","target":"#7","verified_head":"'$SHA1'","attempted":"2026-09-26T11:00Z","how_to_confirm":"compare"},{"action":"close","target":"acme/gadgets#7","verified_head":"","attempted":"2026-09-26T11:00Z","how_to_confirm":"read"}]'
seal_visit; check "two holdings with the same pull request number are reconciled" $? "$LINE $(cat "$CASE/stderr")"
grep -q ' merge --repo acme/widgets --number 7 ' "$CASE/checks"; check "  ... a bare #7 target is read in the scope's repository" $? "$(cat "$CASE/checks")"
grep -q ' close --repo acme/gadgets --kind pr --number 7 ' "$CASE/checks"; check "  ... and acme/gadgets#7 as that repository's pull request" $? "$(cat "$CASE/checks")"

echo "== the work file =="
new_case edited
record "[$(hold with-pr "$PR12")]" '[{"action":"teardown","target":"x","verified_head":"","attempted":"2026-09-26T11:00Z","how_to_confirm":"l"}]'
pass
before=$(grep -c . "$CASE/checks")
jq -c '.facts["h0.pr"].state = "MERGED"' "$SDIR/coordinate-reconcile/visit.json" > "$CASE/w" && cp "$CASE/w" "$SDIR/coordinate-reconcile/visit.json"
tick 31; pass
after=$(grep -c ' pr ' "$CASE/checks")
[ "$after" = 2 ]; check "a work file edited between passes is discarded and the visit's reads start again" $? "$(cat "$CASE/checks")"
new_case killed
record "[$(hold with-pr "$PR12")]" '[{"action":"teardown","target":"x","verified_head":"","attempted":"2026-09-26T11:00Z","how_to_confirm":"l"}]'
pass
echo "pending:7:1:0000000000000000000000000000000000000000000000000000000000000000" > "$CASE/capture"
tick 31; pass
[ "$(grep -c ' pr ' "$CASE/checks")" = 2 ]; check "a work file the last logged pass doesn't name (a killed pass) is discarded" $?
new_case new-visit
record "[$(hold with-pr "$PR12")]"
pass
echo 9 > "$CASE/visit"
echo stale > "$CASE/ctx/reconcile%reasoning.md"
record "[]"
pass
case "$LINE" in "reconciled "*" sealed:9:"*) ok "a new visit starts its own reads" ;; *) bad "a new visit starts its own reads" "$LINE" ;; esac
has_ctx reconcile/reasoning.md && bad "a new visit removes the old visit's reconcile/ keys" || ok "a new visit removes the old visit's reconcile/ keys"
[ "$(grep -c '^read ' "$CASE/log")" = 2 ]; check "and reads the record again" $?
eq_a() { [ "$2" = "$3" ] && ok "$1" || bad "$1" "want [$2], got [$3]"; }
eq_a "the start's pass records the start's authority read once, outside the record-read cache" \
    "--session $SESSION --from-start once=" "$(cat "$CASE/authority" 2>/dev/null)"
pass
eq_a "  ... and a new visit while a report is held, and its later passes, record none" 1 "$(grep -c . "$CASE/authority")"
new_case planted
record "[$(hold with-pr "$PR12")]"
# Read results left in the session directory, as an earlier pass's layout
# kept them: never read.
mkdir -p "$SDIR/coordinate-reconcile/reads"
echo '{"kind":"pr","status":"ok","state":"MERGED","draft":false,"head":"x","merge_state":"UNKNOWN","base":"main","read_at":"t"}' > "$SDIR/coordinate-reconcile/reads/h0.pr.out"
echo 0 > "$SDIR/coordinate-reconcile/reads/h0.pr.rc"
pass
ctx reconcile/report.json | jq -e '.holdings[0].state == "open"' >/dev/null; check "read results planted in the session directory are never taken" $? "$(ctx reconcile/report.json | jq -c .holdings)"
grep -q ' pr ' "$CASE/checks"; check "the pull request is read" $?
new_case stale-own-reads
record "[$(hold with-pr "$PR12")]"
# A result for this read left in the pass's own reads directory before it
# launches: cleared at launch, so the real read decides. The record read's
# stand-in plants it, and the plant notes that the pass had not launched the
# read yet. Planted from a re-check's stand-in, it raced the read it imitates,
# and one landing between that read's result and the pass's collect was taken
# (#2155). The pr re-check's stand-in then looks for the plant: finding it
# means the launch cleared nothing. The plant knows the launch by the line the
# pass prints for it on stderr, so the case also needs that line to be there.
cat > "$CASE/plant" <<'PLANT'
for d in "${TMPDIR:-/tmp}"/reconcile-pass.*/reads; do
    [ -d "$d" ] || continue
    printf '{"kind":"pr","status":"ok","state":"MERGED","draft":false,"head":"planted","merge_state":"UNKNOWN","base":"main","read_at":"t"}' > "$d/h0.pr.out" && echo 0 > "$d/h0.pr.rc" || continue
    grep -q 'launch h0\.pr ' "$STUB_DIR/stderr" || echo "$d" >> "$STUB_DIR/planted-first"
done
PLANT
cat > "$CASE/look" <<'LOOK'
for f in "${TMPDIR:-/tmp}"/reconcile-pass.*/reads/h0.pr.rc; do
    [ -f "$f" ] && echo "$f" >> "$STUB_DIR/not-cleared"
done
LOOK
: > "$CASE/plant-on.read"; : > "$CASE/look-on.pr"
pass
[ -s "$CASE/planted-first" ] && grep -q 'launch h0\.pr ' "$CASE/stderr" && [ ! -s "$CASE/not-cleared" ] && ctx reconcile/report.json | jq -e '.holdings[0].state == "open"' >/dev/null
check "a result planted in the pass's own reads directory is not taken for a read" $? \
    "launches seen: $(grep -c 'launch h0\.pr ' "$CASE/stderr"); planted, and before the launch: $([ -s "$CASE/planted-first" ] && echo yes || echo no); still there after the launch: $([ -s "$CASE/not-cleared" ] && echo yes || echo no)
taken for h0.pr (the plant's head is \"planted\"): $(jq -c '.facts["h0.pr"]' "$SDIR/coordinate-reconcile/visit.json" 2>&1)
$(ctx reconcile/report.json | jq -c .holdings)"

new_case deferral-row
record "[]" '[]' '[{"deferral":"flaky test","reason":"later","raised":"2026-09-25T10:00Z","disposition":""}]'
# A row file where an earlier layout kept them, saying the deferral is
# disposed: the check must see the work document's own row instead.
mkdir -p "$SDIR/coordinate-reconcile"
printf '{"deferral":"flaky test","reason":"later","raised":"2026-09-25T10:00Z","disposition":"closed: done"}' > "$SDIR/coordinate-reconcile/d0.row.json"
pass
jq -e -s 'length >= 1 and all(.disposition == "")' "$CASE/rows-seen" >/dev/null 2>&1; check "each deferral is checked from the work document's own row" $? "$(cat "$CASE/rows-seen" 2>&1)"
grep ' deferral ' "$CASE/checks" | grep -q -- "--row-file $SDIR" && bad "no deferral row is read from the session directory" || ok "no deferral row is read from the session directory"
# A re-check that prints nothing still says how it ended (shirabe#552): its
# exit code and the last line it wrote to stderr, with a token redacted.
new_case silent-check
record "[]" '[]' '[{"deferral":"flaky test","reason":"later","raised":"2026-09-25T10:00Z","disposition":""}]'
printf 'deferral-check: usage\nrun start ghp_abcdefghijklmnop refused\n' > "$CASE/silent.deferral"
pass
ctx reconcile/report.json | jq -e '.not_verified | any(.what == "deferral flaky test" and .reason == "the re-check printed nothing readable (exit 64: run start [redacted] refused)")' >/dev/null
check "a re-check that printed nothing is reported with its exit and its last stderr line" $? "$(ctx reconcile/report.json | jq -c .not_verified)"
new_case edited-mid-pass
record "[$(hold with-pr "$PR12")]"
: > "$CASE/inject.branch"
pass
case "$LINE" in "reconciled "*) ok "the pass seals" ;; *) bad "the pass seals" "$LINE $(cat "$CASE/stderr")" ;; esac
ctx reconcile/report.json | jq -e '.holdings[0].state == "open"' >/dev/null; check "a fact written into the work file while a pass runs never reaches the report" $? "$(ctx reconcile/report.json | jq -c .holdings)"
new_case reentered
record "[$(hold with-pr "$PR12")]"
: > "$CASE/reenter.branch"
pass
[ "$RC" != 0 ] && [ -z "$LINE" ]; check "a pass whose state was entered again while it ran seals nothing" $? "$RC $LINE"
new_case due-at-cutoff
record "[$(hold late-one "")]"
echo '{"kind":"host","status":"ok","state":"missed","reads":1,"read_at":"t"}' > "$CASE/check.host.1"
pass
t1=$(awk '$2 == "host" {print $1; exit}' "$CASE/checks")
# The next pass starts 10 seconds after the first read: the re-read is due
# exactly 20 seconds in, at the cutoff, where nothing is launched.
echo $((t1 + 10)) > "$CASE/clock"
start=$(cat "$CASE/clock")
pass
[ $(( $(cat "$CASE/clock") - start )) -lt 20 ]; check "a re-read due at the cutoff doesn't make the pass wait for nothing" $? "clock moved $(( $(cat "$CASE/clock") - start ))s: $LINE"
case "$LINE" in pending:*) ok "and it is left to the next pass" ;; *) bad "and it is left to the next pass" "$LINE" ;; esac
new_case blocked-fast
echo '{"status":"none","reason":"no record"}' > "$CASE/read.out"; echo 3 > "$CASE/read.rc"
start=$SECONDS
pass
[ $((SECONDS - start)) -lt 10 ]; check "a blocked pass returns without waiting on the record read's deadline" $? "$((SECONDS - start))s; $(cat "$CASE/stderr" | tail -3)"

new_case cleared
record "[]"
echo x > "$CASE/ctx/reconcile%refusal"; echo x > "$CASE/ctx/reconcile%progress"
pass
has_ctx reconcile/refusal || has_ctx reconcile/progress
[ $? != 0 ]; check "refusal and progress are cleared at the start of every pass" $?

echo "== a run at the end of a long chain, under koto's 30-second limit (shirabe#1548) =="
# A run carried by its opener at the end of a 107-run chain, every hop of the
# walk a second of the clock, the record read six. The pass runs under the
# stand-in action limit, so a tick that outruns 30 seconds is killed with
# nothing written, as koto kills it. What passes is what the ticks leave, never
# how long they took.
long_chain() {
    jq -rn '("2026-09-27T00:00:00Z" | fromdateiso8601) as $s | range(0; 107) | ($s - . * 3600 | todate)' > "$CASE/chain"
    echo 1 > "$CASE/hop.cost"; echo 6 > "$CASE/read.cost"; : > "$CASE/action-limit"
}
# ticks N -- up to N ticks, a second apart, until the visit seals. KILLS counts
# the ticks killed at the limit; QUIET the ticks that ended pending with no
# reconcile/progress left behind.
ticks() {
    local n=0
    KILLS=0 QUIET=0 TICKS=0
    while [ "$n" -lt "$1" ]; do
        pass; n=$((n + 1)); TICKS=$n
        [ "$KILLED" = 1 ] && KILLS=$((KILLS + 1))
        case "$LINE" in
            "reconciled "*) return 0 ;;
            pending:*) has_ctx reconcile/progress || QUIET=$((QUIET + 1)) ;;
        esac
        tick 1
    done
    return 1
}
EARLIEST=$(jq -rn '("2026-09-27T00:00:00Z" | fromdateiso8601) - 106 * 3600 | todate')
eq() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "want [$2], got [$3]"; fi; }

new_case long-chain-no-deferral
record "[]"; long_chain
ticks 4
check "a carried run at the end of a 107-run chain seals its visit within four ticks" $? "after $TICKS ticks: [$LINE] $(tail -3 "$CASE/stderr")"
eq "  ... with no tick killed at koto's 30-second limit" 0 "$KILLS"
eq "  ... and no chain walked: no deferral carries a time before the run start" 0 "$(grep -c '^coord-log chain-start' "$CASE/log")"
eq "  ... the sealed report keeping the run start as the chain start, with no bound" \
    '{"start":"2026-09-27T00:00:00Z","back_to":null}' "$(ctx reconcile/report.json | jq -c .chain)"

new_case long-chain-later-carry
record "[]" "[]" '[{"deferral":"flaky test","reason":"later","raised":"2026-09-25T10:00Z","disposition":"carried 2026-09-27T00:30Z: this run"}]'
long_chain
ticks 4
check "a carry dated after the run start seals within four ticks" $? "after $TICKS ticks: [$LINE] $(tail -3 "$CASE/stderr")"
eq "  ... walking no chain" 0 "$(grep -c '^coord-log chain-start' "$CASE/log")"
grep -q -- '--chain-start 2026-09-27T00:00:00Z' "$CASE/checks"; check "  ... and judging the carry against the run start" $? "$(cat "$CASE/checks")"

new_case long-chain-old-carry
record "[]" "[]" '[{"deferral":"flaky test","reason":"later","raised":"2026-08-30T10:00Z","disposition":"carried 2026-09-01T00:00Z: long ago"}]'
long_chain
ticks 12
check "a predecessor's carry from before the whole chain seals within twelve ticks" $? "after $TICKS ticks: [$LINE] $(tail -3 "$CASE/stderr")"
[ "$TICKS" -gt 2 ]; check "  ... over several ticks, the walk not fitting one" $? "$TICKS ticks"
eq "  ... with no tick killed at koto's 30-second limit" 0 "$KILLS"
eq "  ... and every pending tick leaving reconcile/progress" 0 "$QUIET"
eq "  ... the record read once, the later ticks trusting the work file" 1 "$(grep -c '^read ' "$CASE/log")"
[ "$(grep -c -- '^coord-log chain-start .*--from ' "$CASE/log")" -ge 1 ]; check "  ... the walk resumed from its cursor" $? "$(grep '^coord-log chain-start' "$CASE/log" | cut -c1-120)"
eq "  ... each of the 106 hops made once" "106 106" "$(wc -l < "$CASE/hops" | tr -d ' ') $(sort -u "$CASE/hops" | wc -l | tr -d ' ')"
eq "  ... the deferral re-checked once, after the walk" 1 "$(grep -c ' deferral ' "$CASE/checks")"
grep -q -- "--chain-start $EARLIEST" "$CASE/checks"; check "  ... against the start of the chain's first run" $? "$(cat "$CASE/checks")"
eq "  ... which the sealed report keeps, with the carry's minute as its bound" \
    "$(jq -nc --arg s "$EARLIEST" '{start: $s, back_to: "2026-09-01T00:00"}')" "$(ctx reconcile/report.json | jq -c .chain)"
# The first tick's progress, as it was left: the walk then unfinished.
new_case long-chain-progress
record "[]" "[]" '[{"deferral":"flaky test","reason":"later","raised":"2026-08-30T10:00Z","disposition":"carried 2026-09-01T00:00Z: long ago"}]'
long_chain
pass
case "$LINE" in pending:7:2:*) ok "a tick that leaves the walk unfinished ends pending, the deferral and the findings read left" ;; *) bad "a tick that leaves the walk unfinished ends pending, the deferral and the findings read left" "$LINE $(tail -3 "$CASE/stderr")" ;; esac
ctx reconcile/progress | grep -q 'chain start.*still being read'; check "  ... and its progress says the chain start is still being read" $? "$(ctx reconcile/progress)"
[ ! -s "$CASE/checks" ]; check "  ... launching no deferral re-check" $? "$(cat "$CASE/checks")"
jq -e '.chain_start == null and .chain_back_to == "2026-09-01T00:00" and (.chain_cursor | test("^[0-9]+ "))' "$SDIR/coordinate-reconcile/visit.json" >/dev/null
check "  ... its work file keeping the bound and the cursor" $? "$(jq -c '{chain_start, chain_back_to, chain_cursor: (.chain_cursor // "" | .[0:60])}' "$SDIR/coordinate-reconcile/visit.json")"

new_case long-chain-near-carry
# Carried half an hour after the third run back started: the walk stops there.
record "[]" "[]" '[{"deferral":"flaky test","reason":"later","raised":"2026-09-25T10:00Z","disposition":"carried 2026-09-26T21:30Z: three runs back"}]'
long_chain
ticks 1
check "a carry three runs back seals in one tick" $? "[$LINE] $(tail -3 "$CASE/stderr")"
eq "  ... the walk bounded by it to three hops" 3 "$(wc -l < "$CASE/hops" | tr -d ' ')"
grep -q -- '--chain-start 2026-09-26T21:00:00Z' "$CASE/checks"; check "  ... the carry judged against the start of the run it stopped at" $? "$(cat "$CASE/checks")"
eq "  ... and the sealed report keeping that start and the minute it holds for" \
    '{"start":"2026-09-26T21:00:00Z","back_to":"2026-09-26T21:30"}' "$(ctx reconcile/report.json | jq -c .chain)"

echo "== a slow re-check or record read, under koto's 30-second limit (shirabe#1548) =="
# The issue's other causes, run under the same stand-in limit: a re-check that
# runs past its budget and then hangs, and a record read that ends late. Each
# tick has to end pending before the limit, keeping what it read, so the next
# tick resumes the visit instead of starting it over.

new_case limit-overrun
record "[$(hold slow "")]"; : > "$CASE/action-limit"
# The appeared read takes 20 seconds of the clock, past its 8-second budget
# but short of the limit, and then hangs for real.
echo 20 > "$CASE/cost.appeared"
: > "$CASE/hang.appeared"
pass
eq "a re-check past its budget, under the limit, doesn't get the tick killed" 0 "$KILLED"
case "$LINE" in pending:*) ok "  ... the tick ends pending" ;; *) bad "  ... the tick ends pending" "$LINE $(tail -3 "$CASE/stderr")" ;; esac
has_ctx reconcile/progress; check "  ... leaving reconcile/progress for the next tick" $? "$(ls "$CASE/ctx")"
grep -Eq '^reconcile-pass: stopped h0\.appeared \(appeared\) at its [0-9]+s budget' "$CASE/stderr"
check "  ... and naming the re-check it stopped on stderr" $? "$(cat "$CASE/stderr")"

new_case limit-late-read
record "[$(hold no-pr "")]"; : > "$CASE/action-limit"
# A record read of 23 seconds, as seen on a loaded host: 7 seconds are left
# under the limit for everything after it.
echo 23 > "$CASE/read.cost"
pass
eq "a 23-second record read, under the limit, doesn't get the tick killed" 0 "$KILLED"
[[ $LINE =~ ^pending:7:([1-9][0-9]*):[0-9a-f]{64}$ ]]; check "  ... the tick ends pending with the holding's re-checks left" $? "$LINE $(tail -3 "$CASE/stderr")"
ctx reconcile/progress | grep -q 're-checks left'; check "  ... leaving reconcile/progress that counts them" $? "$(ctx reconcile/progress)"
[ "${LINE##*:}" = "$(sha < "$SDIR/coordinate-reconcile/visit.json")" ]; check "  ... and naming the saved work file" $?
rm -f "$CASE/read.cost"
tick 1; pass
[ "$(grep -c '^read ' "$CASE/log")" = 1 ]; check "  ... the next tick trusts the work file and doesn't read the record again" $? "$(grep '^read ' "$CASE/log")"

echo "== the report reader =="
new_case getter
record "[$(hold with-pr "$PR12")]"
pass
get --check; check "the sealed report reads" $?
get | jq -e '.report.schema == "coordinate-reconcile-report/v1" and .directed_transitions == []' >/dev/null; check "with no directed transition in the run, none is named" $?
printf '12 record_find->pick_facts\n' > "$CASE/directed"
get | jq -e '.directed_transitions == ["12 record_find->pick_facts"]' >/dev/null; check "a directed transition anywhere in the run is named" $?
: > "$CASE/directed"
ctx reconcile/report.json | jq -c '.holdings = []' > "$CASE/agent.json"; cp "$CASE/agent.json" "$CASE/ctx/reconcile%report.json"
get --check; [ $? = 1 ]; check "a report the agent wrote is refused" $?
pass
get --check; check "the next tick in the same visit puts the sealed report back" $?
echo 8 > "$CASE/visit"
get --check; [ $? = 1 ]; check "a report sealed in an earlier visit is refused" $?
echo 7 > "$CASE/visit"; rm -f "$CASE/ctx/reconcile%report.json"
get --check; [ $? = 2 ]; check "an absent report can't be read" $?
echo "pending:7:1:$(printf x | sha)" > "$CASE/capture"
get --check; [ $? = 1 ]; check "a pending capture is no report" $?

echo "== the first report's record line (docs/designs/DESIGN-coordinator-named-roles.md, Decision 3) =="
eq() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "want [$2], got [$3]"; fi; }
new_case record-line
record "[$(hold with-pr "$PR12")]"
pass
RL="Record: session \`$SESSION\` on \`acme/widgets\`, address \`plugin-coord\`. Role: manager."
printf '%s\n' "$RL" > "$CASE/record-line"
SEALED_MD=$(ctx reconcile/report.md); SEALED_JSON=$(ctx reconcile/report.json); SEALED_CAP=$(cat "$CASE/capture")
: > "$CASE/log"
MD=$(get --md); rc=$?
eq "--md prints the title, a blank line, the record line as line 3 and a blank line" "0 # Reconcile report||$RL|" \
    "$rc $(printf '%s\n' "$MD" | sed -n '1,4p' | tr '\n' '|' | sed 's/|$//')"
case "$(printf '%s\n' "$MD" | sed -n 5p)" in "Scope: roadmap plugin-system."*) ok "  ... and the unchanged Scope line as line 5" ;; *) bad "  ... and the unchanged Scope line as line 5" "$MD" ;; esac
eq "  ... the rest as the sealed report renders it" "$(printf '%s\n' "$SEALED_MD" | sed '1,2d')" "$(printf '%s\n' "$MD" | sed '1,4d')"
eq "  ... the record line read through coordinate-report.sh --record-line, once" "coordinate-report --session $SESSION --record-line" "$(grep '^coordinate-report ' "$CASE/log")"
eq "the sealed report, its rendering and its seal are unchanged" "$SEALED_JSON|$SEALED_MD|$SEALED_CAP" "$(ctx reconcile/report.json)|$(ctx reconcile/report.md)|$(cat "$CASE/capture")"
# The agent's relay of the first report (shirabe#2227): pasted as --md prints
# it, with its own lines after, it passes; a relay that drops the heading,
# turns a table into a sentence or a section into a bold label names the first
# line it lost.
grep -q '^| ' <<< "$MD" && ok "  ... (the report has a table)" || bad "  ... (the report has a table)" "$MD"
relay() { STUB_DIR="$CASE" PATH="$T/bin:$PATH" bash "$G" --session "$SESSION" --relay "$CASE/relay.md" 2> "$CASE/relay.err"; echo "$? $(sed -n 's/.*First missing: //p' "$CASE/relay.err" | cut -c1-2)"; }
printf '%s\n\nI hold one unit; nothing waits on you.\n' "$MD" > "$CASE/relay.md"
eq "--relay: the report as printed, the agent's lines after it, passes" "0 " "$(relay)"
printf '%s\n' "$MD" | sed 's/  *$//' | sed 's/$/\r/' > "$CASE/relay.md"
eq "  ... trailing spaces and carriage returns aside" "0 " "$(relay)"
printf '%s\n' "$MD" | sed 1d > "$CASE/relay.md"
eq "  ... without the heading it exits 1, naming it" "1 # " "$(relay)"
printf '%s\n' "$MD" | grep -v '^|' > "$CASE/relay.md"
eq "  ... a table turned to prose exits 1, naming its first line" "1 | " "$(relay)"
printf '%s\n' "$MD" | sed 's/^## \(.*\)$/**\1:**/' > "$CASE/relay.md"
eq "  ... a section under a bold label exits 1, naming its heading" "1 ##" "$(relay)"
get --relay "$CASE/no-such-relay.md" 2> /dev/null; eq "  ... and a relay file that can't be read is usage" 64 $?
: > "$CASE/log"
get --check; check "--check reads no record line" $?
get > /dev/null; check "  ... nor does the JSON mode" $?
grep -q '^coordinate-report ' "$CASE/log" && bad "  ... (no coordinate-report.sh call in either)" "$(cat "$CASE/log")" || ok "  ... (no coordinate-report.sh call in either)"
echo 4 > "$CASE/record-line.rc"
MD=$(get --md); rc=$?
eq "with no role row --md exits 4 and prints nothing" "4 " "$rc $MD"
get --check; check "  ... while --check still passes: the reconcile gate never reads the role" $?
echo 65 > "$CASE/record-line.rc"
MD=$(get --md); rc=$?
eq "a record line that can't be read: --md exits 2, printing nothing" "2 " "$rc $MD"
rm -f "$CASE/record-line.rc"
printf 'Record: session `%s` on `acme/widgets`. Role: lead.\n' "$SESSION" > "$CASE/record-line"
MD=$(get --md); rc=$?
eq "a line that isn't a record line is never printed: exit 2, nothing printed" "2 " "$rc $MD"
echo "== the owner answers the brief says couldn't be read =="
new_case unread-answers
record "[$(hold with-pr "$PR12")]"
pass
printf '%s\n' "$RL" > "$CASE/record-line"
# The listing: prints <case>/pending.json after <case>/pending.sleep seconds,
# exiting with <case>/pending.rc, <case>/pending.says on stderr.
cat > "$CASE/shirabe" <<'STUB'
#!/usr/bin/env bash
echo "shirabe $*" >> "$STUB_DIR/log"
[ -f "$STUB_DIR/pending.sleep" ] && sleep "$(cat "$STUB_DIR/pending.sleep")"
[ ! -f "$STUB_DIR/pending.says" ] || cat "$STUB_DIR/pending.says" >&2
cat "$STUB_DIR/pending.json"
exit "$(cat "$STUB_DIR/pending.rc" 2>/dev/null || echo 0)"
STUB
chmod +x "$CASE/shirabe"
# The two forms of the section are render-brief.sh's; handover_engine_test.sh
# takes both from there, beside a listing in the program's own form.
SECTION="## Owner answers that couldn't be read"
printf '# Brief\n\n%s\n\nRun it:\n\n- `r-1/7` (a `quoted` label): answer `w-1:9` (koto_timeout)\n- `r-1/8`: answer `w-2:4` (koto_timeout)\n\n## Keep-alive\n\n- `r-9/9`: answer `w-9:9` (not one of them)\n' "$SECTION" > "$CASE/named.md"
printf '# Brief\n\n%s\n\nYour predecessor could not read the list.\n\n## Keep-alive\n' "$SECTION" > "$CASE/unnamed.md"
printf '# Brief\n\nIt quotes "%s" in a sentence.\n\n## Keep-alive\n' "$SECTION" > "$CASE/without.md"
brief() { jq -nc --arg b "$1" '{"briefs:start": $b}' > "$CASE/ctx/record%host"; }
listing() { printf '%s\n' "$1" > "$CASE/pending.json"; rm -f "$CASE/pending.rc" "$CASE/pending.sleep"; }
part() { SHIRABE_BIN="$CASE/shirabe" get --md > "$CASE/md"; echo "$?" > "$CASE/md.rc"; awk -v h="$HEAD_LINE" '$0 == h { on = 1 } on' "$CASE/md"; }
arelay() { STUB_DIR="$CASE" PATH="$T/bin:$PATH" SHIRABE_BIN="$CASE/shirabe" bash "$G" --session "$SESSION" --relay "$CASE/relay.md" 2> "$CASE/relay.err"; echo $?; }
HEAD_LINE="## Owner answers that couldn't be read at the handover"
ASK="\`shirabe question pending --in $SESSION\`"
SOME="Not all of them show in the listing now. For one that can't be read, run $ASK again later:"
ELSEWHERE="An answer given in another session to a question of the earlier run, or of one of its workers, may be missing from this listing."

rm -f "$CASE/ctx/record%host"
listing '{}'
: > "$CASE/log"
get --md > "$CASE/plain"
part > /dev/null
cmp -s "$CASE/plain" "$CASE/md"; check "no brief recorded: the report as it was" $?
brief "$CASE/without.md"
part > /dev/null
cmp -s "$CASE/plain" "$CASE/md"; check "a brief without the section: the report byte for byte" $?
eq "  ... exit 0" 0 "$(cat "$CASE/md.rc")"
cp "$CASE/plain" "$CASE/relay.md"
eq "  ... and --relay asks for nothing more" 0 "$(arelay)"
grep -q '^shirabe ' "$CASE/log" && bad "  ... with no listing read in any of them" "$(grep '^shirabe ' "$CASE/log")" || ok "  ... with no listing read in any of them"

brief "$CASE/named.md"
listing '{"listing":"complete","unseen":[{"identity":"r-1/7","answer":"w-1:9"}],"answered":[{"identity":"r-1/8","answer":{"session":"w-2","id":"4"}}],"unplaced":[],"partly_read":null}'
eq "all read: the part's line, then that they can be read" "$HEAD_LINE

All of them can be read now: the listing is complete and shows every answer the brief names. Run $ASK to see them. $ELSEWHERE" "$(part)"
eq "  ... exit 0" 0 "$(cat "$CASE/md.rc")"
eq "  ... after the report as it was" "$(cat "$CASE/plain")" "$(awk -v h="$HEAD_LINE" '$0 == h { exit } { print }' "$CASE/md")"
eq "  ... from one listing of this run" "shirabe question pending --in $SESSION" "$(grep '^shirabe ' "$CASE/log")"
: > "$CASE/log"
get --check; get > /dev/null
grep -q '^shirabe ' "$CASE/log" && bad "  ... which --check and the JSON mode don't make" "$(cat "$CASE/log")" || ok "  ... which --check and the JSON mode don't make"

listing '{"listing":"partial","unseen":null,"answered":null,"partly_read":{"answered":null,"unseen":[{"identity":"r-1/8","answer":"w-2:4"}]},"unplaced":[{"identity":"r-1/7","answer":"w-1:9","code":"koto_timeout","missing_from":["answered","unseen"]},{"identity":"r-3/1","answer":null,"code":"koto_failed","missing_from":["unseen"]},{"identity":"r-4/1","answer":null,"code":"koto_failed","missing_from":["answered"]}]}'
eq "some unread: each named with its code, one the brief doesn't name too" "$HEAD_LINE

$SOME

- \`r-1/7\`: answer \`w-1:9\` still can't be read (koto_timeout)
- \`r-3/1\`: its answer still can't be read (koto_failed)" "$(part)"
grep -qF "${ELSEWHERE%.}" "$CASE/md" && bad "  ... and nothing of answers given in another session, since each has its reason" "$(cat "$CASE/md")" || ok "  ... and nothing of answers given in another session, since each has its reason"
cp "$CASE/md" "$CASE/relay.md"
eq "--relay: the report with the part passes" 0 "$(arelay)"
sed 's/$/\r/' "$CASE/md" > "$CASE/relay.md"
eq "  ... carriage returns aside" 0 "$(arelay)"
: > "$CASE/log"
cp "$CASE/plain" "$CASE/relay.md"
eq "  ... without the part it's refused" 1 "$(arelay)"
eq "  ... saying what is missing and how to get it" "reconcile-report-get: the relay leaves out the part about owner answers after the report, which starts with the line: $HEAD_LINE. Run --md again and copy that part, from that line to its end, after the report" "$(cat "$CASE/relay.err")"
grep -q '^shirabe ' "$CASE/log" && bad "  ... with no second listing" "$(cat "$CASE/log")" || ok "  ... with no second listing"

GONE="- \`r-1/8\`: answer \`w-2:4\` isn't in the listing now. It may have been marked seen since, or it may belong elsewhere; \`koto decisions history r-1/8\` shows it
- ${ELSEWHERE%.}"
listing '{"listing":"complete","unseen":[{"identity":"r-1/7","answer":"w-1:9"}],"answered":[],"unplaced":[],"partly_read":null}'
eq "an answer the listing doesn't show isn't called read" "$HEAD_LINE

$SOME

$GONE" "$(part)"
listing '{"listing":"partial","unseen":[{"identity":"r-1/7","answer":"w-1:9"}],"answered":[],"unplaced":[],"partly_read":null}'
eq "  ... and a listing that came back partial is said beside it" "$HEAD_LINE

$SOME

$GONE
- The listing came back partial, so it may lack others" "$(part)"
listing '{"listing":"partial","unseen":[{"identity":"r-1/7","answer":"w-1:9"},{"identity":"r-1/8","answer":"w-2:4"}],"answered":[],"unplaced":[],"partly_read":null}'
eq "a listing partial for another reason that shows them all: all read, and not called complete" "$HEAD_LINE

All of them can be read now: the listing shows every answer the brief names. Run $ASK to see them. $ELSEWHERE" "$(part)"

brief "$CASE/unnamed.md"
listing '{"listing":"complete","unseen":[],"answered":[],"unplaced":[],"partly_read":null}'
eq "a brief that names none, its section a known form: a complete listing" "$HEAD_LINE

The brief couldn't name them. The owner's answers can be read now: the listing is complete. $ELSEWHERE" "$(part)"
listing '{"listing":"partial","unseen":[],"answered":[],"unplaced":[],"partly_read":null}'
eq "  ... and one partial for another reason" "$HEAD_LINE

The brief couldn't name them. The owner's answers can be read now: their list is whole. $ELSEWHERE" "$(part)"

failed() { eq "$1" "$HEAD_LINE

They couldn't be read this time either: $2. Run $ASK before relying on this report." "$(part)"; eq "  ... exit 0" 0 "$(cat "$CASE/md.rc")"; }
listing '{"listing":"partial","unseen":null,"unseen_error":{"code":"koto_timeout"},"answered":[],"unplaced":null}'
failed "a listing with no list and nothing named is a failed read" "the listing failed or came back without the owner's answers"
listing 'not JSON'; echo 2 > "$CASE/pending.rc"
failed "a listing that fails" "the listing failed or came back without the owner's answers"
printf 'koto refused: store locked\na second line\n' > "$CASE/pending.says"
eq "  ... with the first line of its error on stderr" "reconcile-report-get: shirabe question pending: koto refused: store locked" \
    "$(STUB_DIR="$CASE" PATH="$T/bin:$PATH" SHIRABE_BIN="$CASE/shirabe" bash "$G" --session "$SESSION" --md 2>&1 > /dev/null)"
failed "  ... and not in the report" "the listing failed or came back without the owner's answers"
rm -f "$CASE/pending.says"
: > "$CASE/pending.json"
failed "a listing that prints nothing" "the listing failed or came back without the owner's answers"
listing '{"listing":"complete","unseen":[]}'; echo 20 > "$CASE/pending.sleep"
export RECONCILE_ANSWERS_DEADLINE=1
failed "a listing past the deadline doesn't hold the report" "the listing took longer than 1 seconds"
unset RECONCILE_ANSWERS_DEADLINE
cp "$CASE/md" "$CASE/relay.md"
eq "  ... and --relay takes that part too" 0 "$(arelay)"

UNREADABLE="$HEAD_LINE

The brief recorded for this run can't be read, so it isn't known whether it names any. Run $ASK before relying on this report."
: > "$CASE/log"
# A folder in the brief's place can't be read by root either.
mkdir "$CASE/folder.md"
brief "$CASE/folder.md"
eq "a recorded brief that is there and can't be read is said, not passed over" "$UNREADABLE" "$(part)"
eq "  ... exit 0" 0 "$(cat "$CASE/md.rc")"
cp "$CASE/plain" "$CASE/relay.md"
eq "  ... and --relay asks for it" 1 "$(arelay)"
printf '%s\n\n- an answer in another form\n' "$SECTION" > "$CASE/other.md"
brief "$CASE/other.md"
eq "a section in another form is one too" "$UNREADABLE" "$(part)"
grep -q '^shirabe ' "$CASE/log" && bad "  ... with no listing read for either" "$(cat "$CASE/log")" || ok "  ... with no listing read for either"

GONE_LINE="recorded for this run isn't at its recorded place any more, so this report can't say whether it named owner answers that couldn't be read."
brief "$CASE/no-such-brief.md"
part > /dev/null
eq "a recorded brief that is gone: one sentence after the report, no heading" "$(cat "$CASE/plain")

The brief $GONE_LINE" "$(cat "$CASE/md")"
eq "  ... which --relay doesn't ask for" 0 "$(arelay)"

# Several briefs: every one is read, whatever the ones before it were.
jq -nc --arg a "$CASE/folder.md" --arg b "$CASE/no-such-brief.md" --arg c "$CASE/named.md" --arg d "$CASE/unnamed.md" \
    '{"briefs:a": $a, "briefs:b": $b, "briefs:c": $c, "briefs:d": $d}' > "$CASE/ctx/record%host"
listing '{"listing":"complete","unseen":[{"identity":"r-1/7","answer":"w-1:9"}],"answered":[],"unplaced":[],"partly_read":null}'
eq "several briefs, two before the one that names answers unread: its answers, then that not all could be read" "$HEAD_LINE

$SOME

$GONE

Not every brief recorded for this run can be read whole, so there may be answers this part doesn't name. Run $ASK before relying on this report." "$(part)"
grep -qxF "A brief $GONE_LINE" "$CASE/md" && ok "  ... and the one that is gone has its sentence" || bad "  ... and the one that is gone has its sentence" "$(cat "$CASE/md")"

echo "== a report sealed before an import =="
new_case imported
record "[]"
pass
get --check; check "a run never imported reads its report" $?
jq -nc '{source_workspace: "/srv/ws-a", source_session: "coordinate-roadmap-plugin-system-20260927T000000Z", friction: "/srv/ws-a/f.md"}' \
    > "$CASE/ctx/record%host"
get --check; [ $? = 3 ]; check "a report sealed before the run was imported here is refused with 3" $?
get --md > /dev/null; [ $? = 3 ]; check "  ... in every mode" $?
echo 8 > "$CASE/visit"
jq -c --slurpfile h "$CASE/ctx/record%host" '.record.import = ($h[0] | {source_workspace, source_session, template_hash})' "$CASE/read.out" > "$CASE/read.x" && mv "$CASE/read.x" "$CASE/read.out"
pass
get --check; check "the next visit's report, read under the import, reads" $?
grep -q 'This run was imported from session' <<< "$(ctx reconcile/report.md)"; check "  ... and names the source" $?
g_code=$(grep -v '^[[:space:]]*#' "$G")
if ! grep -q -- '--sealed' <<<"$g_code" && grep -q 'capture --session "$SESSION" --name RECONCILE_SEAL' "$G"; then
    ok "the reader takes no sealed token and reads the capture from the log itself"
else bad "the reader takes no sealed token and reads the capture from the log itself"; fi

echo "== the grant-first notice, once (shirabe#2789) =="
# The run's first start report says once that the grant-first rule is in
# force; a later visit's report, with the first still held, doesn't.
new_case grant-first
record "[]"
pass
case "$LINE" in "reconciled "*" sealed:7:"*) ok "the first visit seals its report" ;; *) bad "the first visit seals its report" "$LINE $(tail -3 "$CASE/stderr")" ;; esac
MD=$(ctx reconcile/report.md)
grep -q '^Grant-first rule in force: ' <<< "$MD"; check "the first start report carries the grant-first notice" $? "$MD"
eq "  ... after the Scope line" "Grant-first rule in force:" \
    "$(awk '/^Scope: / { getline; print $1, $2, $3, $4; exit }' <<< "$MD")"
jq -e '.grant_first_notice | type == "string"' >/dev/null <<< "$(ctx reconcile/report.json)"; check "  ... and its sealed JSON holds the line" $?
pass
grep -q '^Grant-first rule in force: ' <<< "$(ctx reconcile/report.md)"; check "  ... the same visit's sealed report, said again, still holds it" $?
echo 8 > "$CASE/visit"
pass
case "$LINE" in "reconciled "*" sealed:8:"*) ok "the next visit seals its own report" ;; *) bad "the next visit seals its own report" "$LINE $(tail -3 "$CASE/stderr")" ;; esac
MD=$(ctx reconcile/report.md)
grep -q 'Grant-first rule in force' <<< "$MD" && bad "the second start report carries no notice" "$MD" \
    || ok "the second start report carries no notice"
jq -e 'has("grant_first_notice") | not' >/dev/null <<< "$(ctx reconcile/report.json)"; check "  ... and its JSON has no key" $?
get --check; check "  ... and the reader accepts it" $?

echo "== the Parent line and the parent's word since the last start =="
# The Parent line comes from the start read's sealed coord/posture.json; the
# parent-word rows listed are those set since the previous start report,
# every one on the first.
new_case parent-word
record "[]"
jq -nc '{grant_check: {lookup: "answered", state: "bound", grant: []}}' \
    > "$CASE/ctx/coord%posture.json"
jq -c '.parent_words = [{standing: "s4", on: "lift s1", what: "Merge it.", source: "parent lead-coord", set: "2000-01-01T00:05Z"}]' \
    "$CASE/read.out" > "$CASE/read.x" && mv "$CASE/read.x" "$CASE/read.out"
pass
MD=$(ctx reconcile/report.md)
grep -qxF "Parent: none -- the person running the sessions directs this session and gets its reports; no address recorded: no message is taken as the parent's word" <<< "$MD"
check "the start report of a session with no parent names the person as its parent" $? "$MD"
eq "  ... and the first report lists every parent-word row" "s4" "$(ctx reconcile/report.json | jq -r '[.parent_words[]?.standing] | join(" ")')"
# The pass stamps its report with the wall clock: the earlier row predates it,
# the later one (set at the end of time) comes after it.
echo 8 > "$CASE/visit"
jq -c '.parent_words += [{standing: "s5", on: "hold s1", what: "Hold merges.", source: "parent lead-coord", set: "9999-12-31T23:59Z"}]' \
    "$CASE/read.out" > "$CASE/read.x" && mv "$CASE/read.x" "$CASE/read.out"
pass
eq "the next report lists only the rows set since the last one" "s5" "$(ctx reconcile/report.json | jq -r '[.parent_words[]?.standing] | join(" ")')"
# A row set after that visit read the record and before it sealed is in no
# report yet, so the next one lists it.
jq -e '.header.record_read_at | type == "string"' > /dev/null <<< "$(ctx reconcile/report.json)"; check "  ... and its header says when the record was read" $?
ctx reconcile/report.json | jq -c '.header.record_read_at = "2026-01-01T10:00:00Z" | .header.reconciled_at = "2026-01-01T10:05:00Z"' > "$CASE/rep.x" \
    && cp "$CASE/rep.x" "$CASE/ctx/reconcile%report.json" && mv "$CASE/rep.x" "$SDIR/coordinate-reconcile/report.json"
jq -c '.parent_words = [{standing: "s6", on: "lift s1", what: "Merge it.", source: "parent lead-coord", set: "2026-01-01T10:03Z"},
    {standing: "s7", on: "hold s1", what: "Hold.", source: "parent lead-coord", set: "2026-01-01T09:59Z"}]' \
    "$CASE/read.out" > "$CASE/read.x" && mv "$CASE/read.x" "$CASE/read.out"
echo 10 > "$CASE/visit"
pass
eq "a row set between the last visit's read and its seal is listed next" "s6" "$(ctx reconcile/report.json | jq -r '[.parent_words[]?.standing] | join(" ")')"
rm -f "$CASE/ctx/coord%posture.json"
echo 11 > "$CASE/visit"
pass
grep -q '^Parent: ' <<< "$(ctx reconcile/report.md)" && bad "no sealed posture read: no Parent line" "$(ctx reconcile/report.md)" \
    || ok "no sealed posture read: no Parent line"

echo "== a leg this host's store doesn't hold (PRD R15) =="
new_case legs
record "[$(hold legged "$PR12" '{"return_path": "leg req_1:deliver"}'),$(hold watched "" '{"return_path": "leg req_2:deliver", "branch": ""}')]"
printf '%s\n' '{"kind":"leg","status":"not_verified","reason":"request not found on this host","read_at":"t"}' > "$CASE/check.leg.leg_req_1_deliver.1"
pass
while case "$LINE" in pending:*) true ;; *) false ;; esac; do tick 31; pass; done
case "$LINE" in "reconciled "*) ok "the visit seals" ;; *) bad "the visit seals" "$LINE $(cat "$CASE/stderr")" ;; esac
eq() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "want [$2], got [$3]"; fi; }
eq "the legs classification runs once, for the holding whose request isn't here" \
    "--session $SESSION --topic legged --return-path leg req_1:deliver" "$(cat "$CASE/legs" 2>/dev/null)"
ctx reconcile/report.json | jq -e '[.changes[] | select(.topic == "legged" and .what == "leg relegged" and .live == "leg req_9:deliver")] | length == 1' >/dev/null
check "its re-leg is reported under Changed since then" $? "$(ctx reconcile/report.json | jq -c .changes)"
grep -q 're-legged: its session came here with the import' <<< "$(ctx reconcile/report.md)"; check "  ... in the rendered report" $?
new_case legs-unwatchable
record "[$(hold legged "$PR12" '{"return_path": "leg req_1:deliver"}')]"
printf '%s\n' '{"kind":"leg","status":"not_verified","reason":"request not found on this host","read_at":"t"}' > "$CASE/check.leg.leg_req_1_deliver.1"
printf '%s\n' '{"kind":"legs","status":"ok","outcome":"unwatchable","now":"message","reason":"x","read_at":"t"}' > "$CASE/legs.out"
pass
while case "$LINE" in pending:*) true ;; *) false ;; esac; do tick 31; pass; done
grep -q 'reports by message: its leg `leg req_1:deliver` cannot be watched from this host' <<< "$(ctx reconcile/report.md)"
check "an unwatchable leg is reported, naming the move to message" $? "$(ctx reconcile/report.md)"
new_case legs-dispatching
record "[$(hold early "" '{"return_path": "leg req_1:deliver", "dispatch_status": "dispatching", "branch": ""}')]"
printf '%s\n' '{"kind":"leg","status":"not_verified","reason":"request not found on this host","read_at":"t"}' > "$CASE/check.leg.leg_req_1_deliver.1"
pass
while case "$LINE" in pending:*) true ;; *) false ;; esac; do tick 31; pass; done
[ -e "$CASE/legs" ] && bad "a holding still dispatching gets no legs classification" "$(cat "$CASE/legs")" || ok "a holding still dispatching gets no legs classification"

echo "== a linked holding whose leg was spent early (shirabe#2759) =="
# A holding that links a pull request has its worker read only when its leg
# was spent before the worker reported; found, the report offers replace_leg.
new_case linked-spent
record "[$(hold linked "$PR12" '{"return_path": "leg req_1:deliver", "verified_head": ""}')]"
printf '%s\n' '{"kind":"leg","status":"ok","disposition":"resolved","source":"refused","result":"refused:origin-mismatch","read_at":"t"}' > "$CASE/check.leg"
pass
while case "$LINE" in pending:*) true ;; *) false ;; esac; do tick 31; pass; done
[ "$(grep -c ' host --topic linked ' "$CASE/checks")" = 1 ]; check "a linked holding with a spent leg has its worker read" $? "$(cat "$CASE/checks")"
[ "$(grep -c ' inventory ' "$CASE/checks")" = 0 ]; check "  ... and no inventory taken for it" $? "$(cat "$CASE/checks")"
ctx reconcile/report.json | jq -e '.holdings[0].next_code == "replace_leg"' >/dev/null
check "  ... and the report offers replace_leg" $? "$(ctx reconcile/report.json | jq -c '.holdings[0]')"
new_case linked-open
record "[$(hold linked "$PR12" '{"return_path": "leg req_1:deliver", "verified_head": ""}')]"
pass
while case "$LINE" in pending:*) true ;; *) false ;; esac; do tick 31; pass; done
[ "$(grep -c ' host ' "$CASE/checks")" = 0 ]; check "a linked holding whose leg is still open has no worker read" $? "$(cat "$CASE/checks")"

echo "== koto calls per tick (shirabe#844) =="
# On koto's cloud backend each context call costs seconds against the action's
# 30-second cap, so the pass's own koto calls per tick are pinned: one listing
# of reconcile/, a remove only for a key that is there, and the writes the
# tick's outcome needs. The pass's helpers here are stand-ins that don't call
# koto, so every `koto` line in the log is the pass's own.
kcalls() { grep -c '^koto ' "$CASE/log" || true; }
eq() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "want [$2], got [$3]: $(grep '^koto ' "$CASE/log")"; fi; }
new_case calls
record "[$(hold no-pr "")]"
# The worker isn't in the first listing read, so the visit ends pending until
# the second read, 30 seconds on.
printf '%s\n' '{"kind":"host","status":"ok","state":"missed","reads":1,"read_at":"t"}' > "$CASE/check.host.1"
: > "$CASE/log"; pass
case "$LINE" in pending:7:*) ok "a visit's first tick ends pending" ;; *) bad "a visit's first tick ends pending" "$LINE" ;; esac
eq "  ... in two koto calls: the listing and its progress" 2 "$(kcalls)"
grep -q '^koto context remove' "$CASE/log" && bad "  ... and removes no key that isn't there" "$(cat "$CASE/log")" || ok "  ... and removes no key that isn't there"
tick 31; : > "$CASE/log"; pass
case "$LINE" in "reconciled "*) ok "the next tick seals" ;; *) bad "the next tick seals" "$LINE" ;; esac
eq "  ... in six: the listing, progress removed, the start read's posture, the report and its rendering, the read back" 6 "$(kcalls)"
: > "$CASE/log"; pass
eq "a tick in a sealed visit makes three: the listing and the report put back" 3 "$(kcalls)"
echo 8 > "$CASE/visit"; : > "$CASE/log"; pass
case "$LINE" in "reconciled "*" sealed:8:"*) ok "a new visit reads again and seals" ;; *) bad "a new visit reads again and seals" "$LINE" ;; esac
eq "  ... in seven: the listing, the old report's two keys removed, the start read's posture, the new one's two written and read back" 7 "$(kcalls)"
new_case calls-late-read
record "[]"; echo 20 > "$CASE/read.cost"
: > "$CASE/log"; pass
case "$LINE" in pending:7:1:*) ok "a visit whose record read ends late ends its first tick pending, the findings read left" ;; *) bad "a visit whose record read ends late ends its first tick pending, the findings read left" "$LINE" ;; esac
eq "  ... in two koto calls: the listing and its progress" 2 "$(kcalls)"
rm -f "$CASE/read.cost"; : > "$CASE/log"; pass
case "$LINE" in "reconciled "*) ok "the next tick seals" ;; *) bad "the next tick seals" "$LINE" ;; esac
eq "  ... in six, without reading the record again" 6 "$(kcalls)"

echo "== the clock =="
# #481: the stand-ins advance the clock while the pass reads it. Four writers
# running the real stand-in re-check, against a reader that must never see
# the file empty.
new_case clock-hammer
: > "$CASE/empties"
WRITERS=""
for w in 1 2 3 4; do
    ( i=0; while [ "$i" -lt 12 ]; do
        STUB_DIR="$CASE" CLOCK="$CASE/clock" WORKFILE="$CASE/none" bash "$SC/reconcile-check.sh" pr --repo o/r >/dev/null 2>&1
        i=$((i + 1)); done ) &
    WRITERS="$WRITERS $!"
done
writing() { local p; for p in $WRITERS; do kill -0 "$p" 2>/dev/null && return 0; done; return 1; }
while writing; do
    [ -n "$(cat "$CASE/clock")" ] || echo empty >> "$CASE/empties"
done
wait
[ ! -s "$CASE/empties" ]; check "a reader never sees the clock empty while four re-checks advance it" $? "$(wc -l < "$CASE/empties") empty reads"
WANT=$((1000 + 4 * 12))   # the start, plus four writers' twelve one-second advances
[ "$(cat "$CASE/clock")" = "$WANT" ]; check "and no advance is lost" $? "clock $(cat "$CASE/clock"), want $WANT"
ls "$CASE"/clock.* >/dev/null 2>&1 && bad "no clock temp file is left behind" "$(ls "$CASE"/clock.*)" || ok "no clock temp file is left behind"

# An empty read is retried: a clock filled shortly after the pass starts is
# read, not taken for a time.
new_case clock-late
record "[$(hold with-pr "$PR12")]"
: > "$CASE/clock"
( sleep 0.3; echo 1000 > "$CASE/clock.late" && mv "$CASE/clock.late" "$CASE/clock" ) &
pass
wait
[ "$RC" = 0 ] && lines_ok "$LINE"; check "a clock that reads empty at first is read again, and the pass goes on" $? "$RC $LINE $(cat "$CASE/stderr")"
grep -q 'argjson' "$CASE/stderr" && bad "and no empty time reaches jq" "$(cat "$CASE/stderr")" || ok "and no empty time reaches jq"

# A clock that stays empty ends the pass, naming the clock.
new_case clock-empty
record "[$(hold with-pr "$PR12")]"
: > "$CASE/clock"
pass
[ "$RC" != 0 ] && [ -z "$LINE" ] && grep -q 'test clock .* read empty' "$CASE/stderr"; check "a clock that stays empty ends the pass with its own message" $? "$RC $LINE $(cat "$CASE/stderr")"
[ ! -e "$SDIR/coordinate-reconcile/visit.json" ]; check "and writes no work file" $? "$(cat "$SDIR/coordinate-reconcile/visit.json" 2>&1)"

# A jq write that fails never replaces the work file: a time jq can't take
# ends the pass, and the work file keeps the visit it held. The holding has no
# branch, so the garbling stand-in is the only one that writes the clock: a
# branch stand-in running late added its cost to 0x10 and left 17, a time the
# pass takes (#1933).
new_case clock-garbled
record "[$(hold with-pr "$PR12" '{branch: ""}')]"
: > "$CASE/garble.pr"
pass
[ "$RC" != 0 ] && [ -z "$LINE" ]; check "a fact whose write fails ends the pass" $? "$RC $LINE $(cat "$CASE/stderr")"
jq -e '.visit == "7" and (.facts | type) == "object"' "$SDIR/coordinate-reconcile/visit.json" >/dev/null 2>&1
check "and the work file still holds the visit" $? "$(cat "$SDIR/coordinate-reconcile/visit.json" 2>&1)"
grep -q 'could not be written\|the plan could not be read' "$CASE/stderr"; check "and the pass says which write failed" $? "$(cat "$CASE/stderr")"

# The record reaches jq through a file, not an argument: Linux caps one
# argument at 131072 bytes, and a long-lived record outgrows that.
new_case big-record
record "[$(hold with-pr "$PR12")]"
jq -c '.deferrals += [range(600) | {row: {deferral: ("d\(.) " + ("x" * 250)), reason: "r", raised: "2026-09-25T10:00Z",
                                           disposition: "closed: moot"}, source: "record"}]' "$CASE/read.out" > "$CASE/read.x" \
    && mv "$CASE/read.x" "$CASE/read.out"
[ "$(wc -c < "$CASE/read.out")" -gt 131072 ]; check "a record over 131072 bytes" $? "$(wc -c < "$CASE/read.out")"
pass
jq -e '.record.deferrals | length == 600' "$SDIR/coordinate-reconcile/visit.json" >/dev/null 2>&1
check "the first pass stores it whole in the work file" $? "$RC $(head -3 "$CASE/stderr")"
grep -v '^[[:space:]]*#' "$P" | grep -n 'save "\$(' && bad "every save takes a document whose jq status was checked" || ok "every save takes a document whose jq status was checked"

echo "== the token =="
SECRET=s3cr3t-token-value-for-the-test
new_case token
record "[$(hold with-pr "$PR12")]"
TOKEN=$SECRET pass
grep -rq "$SECRET" "$CASE" && bad "nothing the pass prints, logs or stores holds the token" "$(grep -rl "$SECRET" "$CASE")" || ok "nothing the pass prints, logs or stores holds the token"
grep -q 'CLOCK\|RECONCILE_.*CLOCK\|SLEEP' <(grep -o '\${[A-Z_]*' "$P" | sort -u) && bad "no environment variable sets the clock or the sleep" || ok "no environment variable sets the clock or the sleep"

echo "== a full reconcile: the koto calls don't grow with the entries (shirabe#1315) =="
# The visit's one record read gets the four sections reconcile-read.sh builds
# its view from, each directly, and never lists record/, which names every
# entry: the same sealing pass on a record with 3 entries and with 300 makes
# the same koto calls, and reads no entry. The reader above is a stand-in that
# reads nothing, so this runs from a copy of the tree with the real
# reconcile-read.sh, reading a session record from the case's context store;
# coord-log.sh answers run-facts for it and is the stand-in above otherwise.
TR="$T/tree1315/skills/coordinate/scripts"
mkdir -p "$TR" "$T/tree1315/skills/execute/scripts" "$T/tree1315/scripts"
cp "$SC"/*.sh "$TR/"
cp "$T/tree/scripts/misbehavior.sh" "$T/tree1315/scripts/"
cp "$HERE/reconcile-read.sh" "$HERE/state-schema.jq" "$TR/"
cp "$HERE/../../execute/scripts/coord-common.sh" "$T/tree1315/skills/execute/scripts/"
mv "$TR/coord-log.sh" "$TR/coord-log-stand-in.sh"
cat > "$TR/coord-log.sh" <<'STUB'
#!/usr/bin/env bash
if [ "$1" = run-facts ]; then
    echo "coord-log $*" >> "$STUB_DIR/log"
    echo '{"scope":"roadmap","name":"plugin-system","repo":"acme/widgets"}'
    exit 0
fi
exec bash "$(dirname "$0")/coord-log-stand-in.sh" "$@"
STUB
chmod +x "$TR"/*.sh
# put <key> <value>: a context key as the koto stand-in keeps it.
put() { printf '%s' "$2" > "$CASE/ctx/$(printf '%s' "$1" | sed 's#/#%#g')"; }
# koto_calls <entries>: the sealing pass's line, its seal dropped, and its koto
# calls on a record with a holding linking #12, a deferral and <entries>
# entries, the calls kept in $T/kc.calls.
koto_calls() {
    local i
    new_case "calls-1315-$1"
    put record/meta '{"scope":{"kind":"roadmap","name":"plugin-system"},"store":"session","written":"2026-09-26T12:00:00Z","pending":false}'
    put record/holdings "[$(hold with-pr "$PR12")]"
    put record/deferrals '[{"deferral":"flaky test","reason":"later","raised":"2026-09-25T10:00Z","disposition":""}]'
    put record/side-effects '[]'
    put record/decisions '{"next":1,"entries":[]}'
    for ((i = 1; i <= $1; i++)); do
        put "record/entries/$(printf '%06d' "$i")" "{\"n\":$i,\"stamp\":\"2026-09-26T08:00:00Z\",\"kind\":\"entry\",\"text\":\"note $i\"}"
    done
    P="$TR/reconcile-pass.sh" pass
    printf '%s %s' "${LINE%% *}" "$(grep -c '^koto ' "$CASE/log")"
    grep '^koto ' "$CASE/log" > "$T/kc.calls"
}
FEW=$(koto_calls 3)
MANY=$(koto_calls 300)
eq "the same line and koto calls with 3 entries and with 300 (${FEW##* } calls)" "$FEW" "$MANY"
eq "  ... the visit sealed" reconciled "${MANY% *}"
eq "  ... reading no entry and never listing record/" "0 0" \
    "$(grep -c '^koto context get [^ ]* record/entries/' "$T/kc.calls") $(grep -c '^koto context list [^ ]* --prefix record/$' "$T/kc.calls")"
# The pass reads the Run section beside the other four, for the successor
# row the pass settles, and Standing and Work for the owner's answers
# (shirabe#2306); each section is still got once.
eq "  ... the seven sections of the view, each got once" "decisions deferrals holdings run side-effects standing work" \
    "$(sed -n "s|^koto context get $SESSION record/\([a-z-]*\)\$|\1|p" "$T/kc.calls" | grep -vx meta | LC_ALL=C sort | tr '\n' ' ' | sed 's/ $//')"

echo
echo "passed: $PASS  failed: $FAIL"
[ "$FAIL" -eq 0 ]
