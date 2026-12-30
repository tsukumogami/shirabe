#!/usr/bin/env bash
# test-change.sh -- for /work-on: hold a pass that came with an edited test or
# an observation pair until the review panels have judged each one at its
# content now, and read the record back from the session. Nothing here writes
# to a pull request, and nothing here judges a test.
#
# references/red-first.md says what the hold means for a run. The judgments
# are the panels': panel-scope.sh --record keeps them in the session's
# verdict_ledger.json, and panel-scope.sh --due-items names every item that is
# due for a panel or carries an open adverse finding. This script lists the
# unit's items and asks it. Its own ledger, the context key
# `test_change_ledger.jsonl`, is written only here, under a lock, and holds
# the header, the run's notes and relocate lines; apart from the header no
# line in it changes whether the unit counts.
#
# Usage:
#   test-change.sh init     <session> [--entry] [--shared-branch <name>]
#   test-change.sh classify <session>
#   test-change.sh note     <session> --file <path> --reason <text>
#   test-change.sh status   <session> [--late-rounds | --before-verification]
#   test-change.sh covered  <session> <item>...
#   test-change.sh record   <session>
#
#   note's --reason is at most 300 bytes (TEXT_MAX). A longer one is a
#   usage error (exit 64) naming the limit and its length, and nothing is
#   recorded: the reason is kept whole or not at all, never clipped.
#
#   init      writes the ledger's header: the author (agent:<session>),
#             impl_base, the work tree, the repository (owner/name from
#             origin, or empty) and a run nonce. Refused (exit 1) when a
#             header is already written or the ledger already holds lines,
#             and when impl_base is not where the unit started: HEAD itself,
#             the merge-base of HEAD with the remote default branch (or local
#             main), or, with a non-empty --shared-branch, the shared branch's
#             remote tip. With --entry (fix_determination's action, which
#             re-runs on every entry) an existing header is left alone and the
#             exit is 0.
#   classify  the unit's test files, one `<label>\t<path>\t<digest>` row each
#             (scripts/lib/test-classify.sh over impl_base..HEAD with the rules
#             copy review-level.sh init stored): `added` (new, or only gaining
#             lines), `edited` (losing a line, deleted, binary, or a rename
#             that changed a line) or `unchanged`. For a fix with a red, a
#             reproducing test or harness file whose blob differs from the one
#             the red ran is `edited` too.
#   note      records why the run edited a test, while implementing; the
#             panels' packets carry it beside the test's hunks.
#   status    verification_ready's, pass_counting's, pr_precheck's and
#             ci_pass_counting's gate.
#             The items are the unit's edited tests and, when red_first.json
#             holds one, its observation pair. Exit 0 when none is held; exit
#             1 holding, one `held: <reason>` line each, then finding
#             test-change/held: no header, uncommitted changes, `<path> due
#             for <panel>` (no judgment of the panel at its content now),
#             `<path> weakens: an open finding of <panel>`, `observation due
#             for <panel>`, `observation not shown: an open finding of
#             <panel>`, and, while no panel has recorded a seat for the unit,
#             `<item> due: no panel has judged it`. The held lines then say what
#             may clear it: a round of the panels, one judgment made here
#             (panel-scope.sh --late-open, with the commands to run), or
#             neither, and why. How the exit tells these apart is under Going
#             back to the panels, below. Exit 2 when the verdict record,
#             the retry record or koto's log can't be read, or --due-items
#             can't decide, and when, with no retry left, a read of the pull
#             request failed: the held lines name the read, and the next status
#             reads again. A failed read never passes. Uncommitted changes can
#             give 2 as well (below). A pass
#             (exit 0) stores the commit it classified
#             at, 40 hex, as the context key `counted_head`, the one write a
#             pass makes (none with --before-verification); /execute's
#             ci-fix-tests.sh reads it to tell which commits the panels' record
#             covers. A write that fails is 66.
#   covered   read-only: exit 0 when no named item is held. red-first.sh
#             check-green asks it for an observation pair
#             (`observation:before`, `observation:after`), which is held with
#             the lines status prints for `observation`; a named test path is
#             held with its own lines. A named item the unit doesn't have is
#             held as not recorded.
#   record    read-only, for a person or a coordinator: the fix source, the
#             red and green (or the observations), each test file as added or
#             edited, the notes and relocations with their times, and the
#             unit's state as status reads it from the panels, and each late
#             edit judged in place with the helper that judged it and the seats
#             it stood in for, and each late round the run used. Seat, accept,
#             decline, refuse and overrule lines a run wrote before the panels
#             took over are listed as legacy history; nothing counts them. It
#             works while the unit is held and after the run finished, and
#             reports the state as undecided when the run's work tree is gone.
#             Control characters are shown escaped.
#
# Going back to the panels. An edited test that is due waits for the panels, and
# the way back to them is open while the panel retry budget has a retry left,
# whatever else is open, answered or unreadable. Only a pull request that is merged
# closes it then: nothing can follow in it. That is asked at ci_pass_counting
# alone, and while a retry is left a read that fails counts as not merged.
# With none left the run may still go back in at most two late rounds
# (LATE_ROUNDS), counted from koto's log of the session. A round that is needed
# only because the default branch was merged in isn't counted, once for each
# merged commit. references/red-first.md (A late edit with no retry left) is the
# rule. With no retry left these close the way whatever the count: any open
# blocking finding, on whatever file and of whichever panel, a reader who
# answered weakens for the test, a test due for the light panel after
# the level was raised (panel-scope.sh --late-way), and a merged pull request.
# A reader's cant_tell is no verdict, so it leaves the way open.
# While koto's log can't be read whole, or --late-way can't decide, the way is shut
# and no number is claimed, but the run doesn't end over it: with no retry left
# and no judgment to make here status exits 2, and the next one reads again.
# A test no panel has judged gets no late round: with a retry left the run goes
# back once, as koto's log shows, and otherwise status exits 3. status asks one of
# three questions:
#
#   (no flag)              pr_precheck, pr_creation, and pass_counting and
#                          ci_pass_counting in a run opened on an older template,
#                          which knows no exit past 3
#   --late-rounds          pass_counting and ci_pass_counting
#   --before-verification  verification_ready: the edited tests alone, since the
#                          observation pair's after half is recorded later.
#                          Uncommitted changes matter to it only at exit 2
#                          (below), and it never writes counted_head
#
#   exit  no flag                --late-rounds          --before-verification
#   0     nothing held           nothing held           no edited test due
#   1     held, and not 2 or 3   held, and no other     never
#                                row fits
#   2     undecided, or no       undecided, or no       undecided, no header, or
#         retry left and a       retry left and a       a record that can't be
#         record that can't be   record that can't be   read, and no judgment
#         read, and no           read, and no           here
#         judgment here          judgment here
#   3     held, no retry left, no way back and no judgment here (all three)
#   4     never                  due, the way is open   due, the way is open
#   5     never                  no way back, or one that can't be told, but one
#                                judgment here can clear it
#
# Two holds are 3 without fitting its row: one no panel has judged, when the run
# already went back once for it, though a retry is left; and, with no flag, one a
# judgment here could clear, when the older template's further lap (below) is used.
#
# Uncommitted changes shut the judgment here. With no retry left and no way back the
# exit is then 2 when nothing else shuts it, and whenever both late rounds are used:
# the run stays, and the held lines say what follows once they are committed. It isn't
# 1, on which the templates go back to implementation: that lap would be past the last
# round. At pr_precheck and pr_creation it stays 3, since pass_counting asks again.
#
# With no flag the last two are 1. An older template sends the run back on that,
# so with both rounds used and only the reader left it is 1 once, under the first
# line `late rounds used up, 2 of 2 used`, and 3 once koto's log shows that the run
# left such a check for implementation.
#
# With no retry left and the way open, whatever the exit, the first line is one of
#   late round: counts, <n> of 2 used, at <HEAD>
#   late round: merge <commit>, <n> of 2 used, at <HEAD>
# and koto keeps it in its log, since it keeps the first 64 KiB of what a gate
# prints. A used round is a move to implementation, a directed one or a rewind
# included, from verification_ready (gate
# tests_due), pass_counting or ci_pass_counting (gate tests_counted) whose last
# check there printed such a line, whatever the run answered. No other line may
# start with `late round: `. With the way closed the held lines list each used
# round and its tests, and record prints the same list (rounds_lines).
#
# A moved work tree. The run's work tree is the latest relocate line's `to`,
# else the header's. Every call that reads the work tree to decide (classify,
# status and covered) first asks `koto session list` where the run's session
# is bound, once per call. When the session's execution_dir is in another
# work tree than the ledger's, that tree is the run's, whether or not the old
# one still exists: when it is the same work (its origin names the header's
# repository, when the header records one, and its HEAD has impl_base as an
# ancestor) it is followed, and when it isn't the call exits 2 naming both
# trees. A listing that fails or doesn't parse exits 2 too; nothing falls back
# to the ledger's tree then. Only when the listing gives the session no
# directory, or its directory is gone, does the older rule apply: when the
# run's work tree is gone and the current directory's is the same work, that
# one is followed; otherwise it is the gone work tree (exit 2) it always was.
# status uses a followed tree and the first time appends a relocate line
# naming both paths and the HEAD moved to, under the lock (it takes the lock
# only for that), and says so on stderr; classify and covered use it for that
# call and write nothing. record never lists or follows the current
# directory: it reads the relocate lines alone, lists each one with its HEAD,
# and reports the state as undecided while the latest work tree is gone. init
# and note don't read the work tree to decide, and don't follow it.
#
# Ledger lines (JSON, one per line). The header comes first. Then `note`
# (identity, file, reason) and `relocate` (from, to, head). Every line has ts,
# event, source (`session`) and rule (`interim`). A ledger from a run started
# before the panels took over may also hold `seat`, `accept`, `decline`,
# `refuse` and `overrule` lines; status and covered never read them, and
# record lists them as legacy history.
#
# Session names match [A-Za-z0-9._-], 1 to 128 characters, not starting with
# - or . and holding no `..`: a child of /execute is named <parent>.<task>.
# Paths are repository-relative with no `..` segment and no leading - or /.
# Reasons and paths have control characters stripped, and every line is built
# with jq.
#
# Writers (init, note, and status while it records a moved work tree) hold a
# lock file, created with bash's noclobber, named for the session in a
# per-user state directory (mode 0700, owner checked), record their pid and
# its start time in it, break it only when that process is gone, exit 75 when
# it stays held past TEST_CHANGE_LOCK_WAIT seconds (default 10), and read the
# ledger back after writing. They need at least the koto minimum
# scripts/assert-koto-floor.sh defines, which addresses a session by name from
# any directory and keeps accepting context writes on a retained session.
#
# Environment:
#   SHIRABE_STATE_DIR      where `locks/` (the directory the lock files go in)
#                          lives; default ${XDG_STATE_HOME:-$HOME/.local/state}/shirabe
#   TEST_CHANGE_LOCK_WAIT  seconds a writer waits for the lock (tests)
#   TEST_CHANGE_READBACK_TRIES  times a ledger write's read-back is tried
#                          (default 3); the write itself is never repeated
#   TEST_CHANGE_READBACK_DELAY  seconds between read-back tries (default 2;
#                          tests)
#
# Exit codes:
#   0   recorded, or the gate passes
#   1   refused (a `refused:` line), or the gate holds (`held:` lines, then a
#       finding)
#   2   could not decide: no impl_base, no rules copy, no work tree, a ledger,
#       record or verdict record that doesn't parse, a --due-items or retry
#       budget that can't decide, a koto older than the floor, a session
#       listing that fails or doesn't parse, a session bound to a work tree
#       that isn't the run's work, or, in status with no retry left, a pull
#       request, koto's log or another record that could not be read, so that
#       the way back can't be told, or uncommitted changes with no way back
#       (with the `held:` lines and the finding)
#   3   status only: an item is held, no further lap can clear it and no
#       judgment made here can either
#   4   status with a flag only: a test is due and the run may go back to the
#       panels for it
#   5   status with a flag only: the run may not, but one judgment made here can
#       clear the hold
#   64  usage
#   66  a koto context read or write failed: a ledger write that read back
#       without its line, or not as written
#   67  a ledger write that could not be read back after
#       TEST_CHANGE_READBACK_TRIES tries, or whose add exited 0 but read back
#       as the prior ledger: written, not confirmed (or, when koto also
#       reported the add failed, not known). Don't repeat the
#       write, which would duplicate the line; `record` shows whether it's there
#   75  the lock is held by a live writer; retry
#
# Bash 3.2: no associative arrays, no mapfile.
set -uo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
PLUGIN_ROOT_SELF=$(cd "$HERE/../../.." && pwd)
RULE_IDS="test-change/held"
SCHEMA=shirabe-test-change/v1
LEDGER=test_change_ledger.jsonl
RECORD_KEY=red_first.json
COUNTED_HEAD_KEY=counted_head
ITEMS_HEAD=""
KIND_KEY=fix_kind.jsonl
RULES_KEY=review_level_rules.tsv
TEXT_MAX=300
# How many late rounds a run may use. The first line of status and the held lines
# say it as a number and in words.
LATE_ROUNDS=2
READBACK_TRIES=${TEST_CHANGE_READBACK_TRIES:-3}
case $READBACK_TRIES in '' | *[!0-9]* | 0) READBACK_TRIES=3 ;; esac
READBACK_DELAY=${TEST_CHANGE_READBACK_DELAY:-2}
case $READBACK_DELAY in '' | *[!0-9]*) READBACK_DELAY=2 ;; esac

show_errlog() {
    if [ -n "${ERRLOG:-}" ] && [ -s "$ERRLOG" ]; then
        echo "test-change: the tools' last diagnostics:" >&2
        tail -n 5 "$ERRLOG" >&2
    fi
}

undecided() {
    echo "test-change: $*" >&2
    show_errlog
    exit 2
}

usage() {
    echo "test-change: $1" >&2
    cat >&2 <<'EOF'
usage: test-change.sh init     <session> [--entry] [--shared-branch <name>]
       test-change.sh classify <session>
       test-change.sh note     <session> --file <path> --reason <text>
       test-change.sh status   <session> [--late-rounds | --before-verification]
       test-change.sh covered  <session> <item>...
       test-change.sh record   <session>
EOF
    echo "note's --reason is at most $TEXT_MAX bytes; a longer one is refused and nothing is recorded." >&2
    exit 64
}

die66() {
    echo "test-change: $1" >&2
    show_errlog
    exit 66
}

die67() {
    echo "test-change: $1" >&2
    show_errlog
    exit 67
}

refuse() {
    echo "refused: $1"
    exit 1
}

TMP=$(mktemp -d "${TMPDIR:-/tmp}/test-change.XXXXXX") || { echo "test-change: could not create a temporary directory" >&2; exit 2; }
ERRLOG="$TMP/tool-stderr.log"
: > "$ERRLOG"
LOCK=""
cleanup() {
    [ -z "$LOCK" ] || rm -rf "$LOCK"
    rm -rf "$TMP"
}
trap cleanup EXIT

# shellcheck source=../../../scripts/lib/test-classify.sh
. "$PLUGIN_ROOT_SELF/scripts/lib/test-classify.sh" || undecided "cannot load scripts/lib/test-classify.sh"

valid_session() {
    [ "${#1}" -le 128 ] || return 1
    case "$1" in
        ""|-*|.*|*..*|*[!A-Za-z0-9._-]*) return 1 ;;
    esac
    return 0
}

valid_repo() {
    case "$1" in
        -*|/*|*/|*/*/*|*..*|*[!A-Za-z0-9_./-]*) return 1 ;;
        */*) return 0 ;;
    esac
    return 1
}

# repo_of_url <url>: the owner/name an origin URL names, or nothing.
repo_of_url() {
    local repo
    repo=$(printf '%s' "$1" | sed -E 's#\.git$##; s#^.*[:/]([^/:]+/[^/:]+)$#\1#')
    valid_repo "$repo" && printf '%s\n' "$repo"
    return 0
}

# safe_path <path>: repository-relative, no `..` segment, no leading `-` or `/`.
safe_path() {
    case "$1" in
        ""|-*|/*|..|../*|*/..|*/../*) return 1 ;;
    esac
    return 0
}

now() { date -u +%Y-%m-%dT%H:%M:%SZ; }

# reason_fits <reason>: a usage refusal when the reason is longer than
# TEXT_MAX bytes. A reason is the record of why a test changed, so it is
# refused whole rather than clipped by clean(), and the caller learns the
# limit before anything is written. It counts bytes
# under LC_ALL=C, so the limit doesn't move with the caller's locale, and a
# reason that fits has at most TEXT_MAX characters too, so clean()'s cut never
# shortens it and no multi-byte character is split. Non-ASCII text gets fewer
# characters under the same cap.
reason_fits() {
    local n
    n=$(printf '%s' "$1" | LC_ALL=C wc -c | tr -d ' ')
    [ "$n" -le "$TEXT_MAX" ] || usage "--reason is $n bytes, over the $TEXT_MAX-byte limit; shorten it and run again (nothing was recorded)"
}

# clean <text>: control characters (newlines included) become spaces, capped.
# A reason reaches it only after reason_fits, so its cut never shortens one;
# it still caps paths and the other text that passes through.
clean() {
    printf '%s' "$1" | LC_ALL=C tr '\000-\037\177' ' ' | cut -c "1-$TEXT_MAX"
}

# clean_paths <file>: every line of <file> as clean() gives it, in place and in
# order, with one pass for the whole list. Undecided when it fails or the
# number of lines changed, since the callers read the lines beside another
# list. It has to give what clean() gives, so change the two together.
clean_paths() {
    LC_ALL=C tr '\000-\011\013-\037\177' ' ' < "$1" | cut -c "1-$TEXT_MAX" > "$1.clean" \
        || undecided "could not clean the unit's test paths"
    [ "$(wc -l < "$1")" -eq "$(wc -l < "$1.clean")" ] || undecided "could not clean the unit's test paths: a line was lost"
    mv "$1.clean" "$1"
}

# ctx_has <session> <key>: 0 when the key is present, 1 when koto answers that
# it is absent, 2 when the read failed. koto's `context exists` answers an
# absent key with exit 1 and nothing on stdout; a refusal (a session bound to
# another workspace, say) prints its JSON on stdout and exits 2. An exit 1
# that prints anything is a failed read too, never an absent key. What koto
# prints goes to $ERRLOG, never to stdout.
ctx_has() {
    local rc=0
    koto context exists "$1" "$2" > "$TMP/exists.out" 2>>"$ERRLOG" || rc=$?
    cat "$TMP/exists.out" >> "$ERRLOG"
    case "$rc" in
        0) return 0 ;;
        1) [ -s "$TMP/exists.out" ] || return 1 ;;
    esac
    echo "koto context exists $1 $2 exited $rc" >> "$ERRLOG"
    return 2
}

# ctx_get <session> <key> <file>: the key's content into <file>, empty when the
# key is absent. Returns 1 when the read failed, with <file> empty.
ctx_get() {
    : > "$3"
    ctx_has "$1" "$2"
    case $? in
        0) ;;
        1) return 0 ;;
        *) return 1 ;;
    esac
    koto context get "$1" "$2" > "$3" 2>>"$ERRLOG" && return 0
    : > "$3"
    return 1
}

# ctx_put <session> <key> <file> <prior>: add <file> as <key>, then read it
# back. The add runs once: the ledger is append-only, so a second add after
# one that landed would duplicate the line. The read-back alone is retried, up
# to READBACK_TRIES times, and it decides what happened, since an add can fail
# after its write landed (a failed cloud push) and a read can fail on its own
# (a transient listing error). Returns:
#   0  the read-back ran and matches <file>
#   1  the add failed and the read-back matches <prior>: not written
#   2  the read-back ran and matches neither
#   3  the add exited 0 and no read-back ran: written, not confirmed
#   4  the add failed and no read-back ran: not known whether it was written
#   5  the add exited 0 but the read-back matches <prior>: not confirmed
# Three tries two seconds apart ride out a transient listing error (koto#713)
# and hold the lock at most four seconds longer, well inside a waiting
# writer's TEST_CHANGE_LOCK_WAIT default of ten.
ctx_put() {
    local added=0 try=1
    koto context add "$1" "$2" < "$3" >/dev/null 2>>"$ERRLOG" && added=1
    until koto context get "$1" "$2" > "$TMP/readback" 2>>"$ERRLOG"; do
        [ "$try" -lt "$READBACK_TRIES" ] || { [ "$added" = 1 ] && return 3; return 4; }
        try=$((try + 1))
        sleep "$READBACK_DELAY"
    done
    if cmp -s "$3" "$TMP/readback"; then
        [ "$added" = 1 ] || echo "test-change: warning: koto reported a failure adding $2, but it read back as written" >&2
        return 0
    fi
    if cmp -s "$4" "$TMP/readback"; then
        # An add that exited 0 and reads back as the prior ledger may be a
        # stale copy, older than the write, so it is only not confirmed.
        [ "$added" = 1 ] && return 5
        return 1
    fi
    return 2
}

# koto_floor: undecided unless koto is at least shirabe's minimum, the one
# scripts/assert-koto-floor.sh defines. That release addresses a session by
# name from any directory and keeps accepting context writes on a retained
# session, which the ledger relies on. KOTO_FLOOR is dropped from the
# environment, since the assertion honours it as a test override.
koto_floor() {
    env -u KOTO_FLOOR "$PLUGIN_ROOT_SELF/scripts/assert-koto-floor.sh" > "$TMP/floor.out" 2>&1 \
        || undecided "koto is below shirabe's minimum, which the ledger needs (a session addressed by name from any directory, context writes on a retained session): $(tail -n 1 "$TMP/floor.out")"
}

# -------------------------------------------------------- state directory ----

state_base() {
    printf '%s\n' "${SHIRABE_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/shirabe}"
}

# private_dir <dir>: created with mode 0700 and owned by this user, or undecided.
private_dir() {
    ( umask 077; mkdir -p "$1" ) 2>>"$ERRLOG" || undecided "could not create $1"
    [ -O "$1" ] || undecided "$1 is not owned by this user"
    chmod 700 "$1" 2>>"$ERRLOG" || undecided "could not make $1 private"
}

# ------------------------------------------------------------------- lock ----

proc_start() {
    ps -o lstart= -p "$1" 2>/dev/null | tr -s ' ' | sed 's/^ //; s/ $//'
}

take_lock() {
    local s="$1" base dir wait_s start opid ostart own
    base=$(state_base)
    dir="$base/locks"
    private_dir "$base"
    private_dir "$dir"
    wait_s="${TEST_CHANGE_LOCK_WAIT:-10}"
    case "$wait_s" in ""|*[!0-9]*) wait_s=10 ;; esac
    start=$(date +%s)
    while :; do
        # One open with O_EXCL, made by bash itself: not mkdir, which on
        # Ubuntu 26.04 (uutils) can report success to two racing callers.
        if (set -C && printf '%s\t%s\n' "$$" "$(proc_start "$$")" > "$dir/test-change.$s.lock") 2>/dev/null; then
            LOCK="$dir/test-change.$s.lock"
            return 0
        fi
        opid="" ostart="" own="$dir/test-change.$s.lock"
        # A lock directory an earlier version left holds its owner in `owner`.
        [ -d "$own" ] && own="$own/owner"
        if [ -f "$own" ]; then
            IFS="$(printf '\t')" read -r opid ostart < "$own"
        fi
        if [ -n "$opid" ]; then
            if ! kill -0 "$opid" 2>/dev/null || [ "$(proc_start "$opid")" != "$ostart" ]; then
                # The owner is gone (or its pid was reused): break the lock.
                rm -rf "$dir/test-change.$s.lock"
                continue
            fi
        fi
        if [ $(( $(date +%s) - start )) -ge "$wait_s" ]; then
            echo "test-change: the ledger lock for $s is held by pid ${opid:-unknown}; try again" >&2
            exit 75
        fi
        sleep 0.2
    done
}

drop_lock() {
    [ -z "$LOCK" ] || rm -rf "$LOCK"
    LOCK=""
}

# ----------------------------------------------------------------- ledger ----


# load_ledger <session>: the ledger into $TMP/ledger.
load_ledger() {
    ctx_get "$1" "$LEDGER" "$TMP/ledger" || die66 "could not read $LEDGER"
}

# load_header: 0 with the H_* values set when the ledger starts with a header.
# The work tree is the latest relocate line's `to`, else the header's.
load_header() {
    local h moved
    h=$(head -n 1 "$TMP/ledger" | jq -c 'select(type == "object" and .event == "header")' 2>>"$ERRLOG")
    [ -n "$h" ] || return 1
    H_AUTHOR=$(printf '%s' "$h" | jq -r '.author // ""')
    H_BASE=$(printf '%s' "$h" | jq -r '.impl_base // ""')
    H_WORKTREE=$(printf '%s' "$h" | jq -r '.worktree // ""')
    H_REPO=$(printf '%s' "$h" | jq -r '.repo // ""')
    [ -n "$H_AUTHOR" ] && [ -n "$H_BASE" ] && [ -n "$H_WORKTREE" ] || return 1
    moved=$(jq -Rr 'fromjson? | select(type == "object" and .event == "relocate") | .to // empty' "$TMP/ledger" 2>>"$ERRLOG" | tail -n 1)
    [ -z "$moved" ] || H_WORKTREE=$moved
    return 0
}

# append <session> <line-file>: the ledger plus one line, read back.
append() {
    cat "$TMP/ledger" "$2" > "$TMP/ledger.next"
    ctx_put "$1" "$LEDGER" "$TMP/ledger.next" "$TMP/ledger"
    case $? in
        0) ;;
        1) die66 "could not write $LEDGER: it read back without the new line" ;;
        2) die66 "$LEDGER didn't read back as written" ;;
        3) die67 "wrote $LEDGER, but could not read it back to check it (written, not confirmed): do not run it again; \`test-change.sh record $1\` shows whether the line is there" ;;
        5) die67 "wrote $LEDGER, but it read back without the new line, perhaps from a copy older than the write (not confirmed): do not run it again; \`test-change.sh record $1\` shows whether the line is there" ;;
        *) die67 "koto reported a failure adding to $LEDGER and it could not be read back, so it may have been written: do not run it again; \`test-change.sh record $1\` shows whether the line is there" ;;
    esac
    cp "$TMP/ledger.next" "$TMP/ledger"
}

# same_work <top>: 0 when the work tree at <top> is clearly the run's work:
# its origin names the header's repository (when the header records one) and
# its HEAD has impl_base as an ancestor. A header records no repository when
# init's origin named no owner/name; impl_base's ancestry alone decides then,
# since there is no repository to compare.
same_work() {
    local url repo
    if [ -n "$H_REPO" ]; then
        url=$(git -C "$1" remote get-url origin 2>>"$ERRLOG") || return 1
        repo=$(repo_of_url "$url")
        [ "$repo" = "$H_REPO" ] || return 1
    fi
    git -C "$1" merge-base --is-ancestor "$H_BASE" HEAD 2>>"$ERRLOG"
}

# moved_here: prints the current directory's work tree when the run's work
# tree is gone and this one is the same work (same_work). Prints nothing
# otherwise.
moved_here() {
    local top
    [ ! -d "$H_WORKTREE" ] || return 0
    top=$(git rev-parse --show-toplevel 2>>"$ERRLOG") || return 0
    [ -n "$top" ] && [ "$top" != "$H_WORKTREE" ] || return 0
    same_work "$top" || return 0
    printf '%s\n' "$top"
}

# bound_tree <session>: sets BOUND to the top of the work tree koto has the
# session bound to (its execution_dir in `koto session list`), or to nothing
# when the listing gives the session no directory or the directory is gone.
# The listing is read once per call and reused, so the re-check under the
# lock sees the same answer. A listing that fails or doesn't parse, or a bound
# directory outside any git work tree, is undecided (exit 2): the run's tree
# is unknown, and nothing falls back to the ledger's.
BOUND="" LISTED=0
bound_tree() {
    local dir
    BOUND=""
    if [ "$LISTED" -eq 0 ]; then
        koto session list > "$TMP/listing" 2>>"$ERRLOG" \
            || undecided "koto session list failed, so the directory the run's session is bound to is unknown"
        jq -e 'type == "array"' "$TMP/listing" >/dev/null 2>>"$ERRLOG" \
            || undecided "koto session list printed something that doesn't parse, so the directory the run's session is bound to is unknown"
        LISTED=1
    fi
    dir=$(jq -r --arg s "$1" 'map(select(type == "object" and .id == $s)) | first | .execution_dir // empty' "$TMP/listing" 2>>"$ERRLOG")
    [ -n "$dir" ] && [ -d "$dir" ] || return 0
    BOUND=$(git -C "$dir" rev-parse --show-toplevel 2>>"$ERRLOG") && [ -n "$BOUND" ] \
        || undecided "the run's session is bound to [$dir], which is not in a git work tree"
}

# move_target <session>: sets MOVE_TO to the work tree the run is in when it
# isn't the ledger's (H_WORKTREE), and MOVE_WHY to `bound` or `gone`; both
# empty otherwise. The session's bound directory decides first, whether or
# not the ledger's work tree still exists: one that differs and is the same
# work is followed, one that differs and isn't is undecided (exit 2), naming
# both. With no bound directory, the gone work tree's rule (moved_here) is
# unchanged.
MOVE_TO="" MOVE_WHY=""
move_target() {
    MOVE_TO="" MOVE_WHY=""
    bound_tree "$1"
    if [ -n "$BOUND" ]; then
        [ "$BOUND" != "$H_WORKTREE" ] || return 0
        same_work "$BOUND" \
            || undecided "the run's session is bound to [$BOUND], which is not the same work as the ledger's work tree [$H_WORKTREE]: another repository, or impl_base is not in its history"
        MOVE_TO=$BOUND MOVE_WHY=bound
        return 0
    fi
    MOVE_TO=$(moved_here)
    [ -z "$MOVE_TO" ] || MOVE_WHY=gone
}

# follow_move <session> write|read: when the run is in another work tree than
# the ledger's (move_target), use it. `write` records the move as one relocate
# line, with the HEAD it moved to, under the lock (taking it when the caller
# doesn't hold it, and reading the ledger again once it does) and names it on
# stderr; `read` uses it for this call only. Otherwise nothing changes, and
# compute_items reports a gone work tree as before. A refuse, undecided or
# die66 while it holds the lock exits through the EXIT trap, which removes
# the lock.
follow_move() {
    local s="$1" mode="$2" from head locked_here=0
    move_target "$s"
    [ -n "$MOVE_TO" ] || return 0
    if [ "$mode" = read ]; then
        H_WORKTREE=$MOVE_TO
        return 0
    fi
    if [ -z "$LOCK" ]; then
        take_lock "$s"
        locked_here=1
        load_ledger "$s"
        load_header || refuse "the ledger has no header; test-change.sh init writes it at fix_determination"
        move_target "$s"
        if [ -z "$MOVE_TO" ]; then
            drop_lock
            return 0
        fi
    fi
    from=$H_WORKTREE
    head=$(git -C "$MOVE_TO" rev-parse -q --verify "HEAD^{commit}" 2>>"$ERRLOG") \
        || undecided "HEAD names no commit in $MOVE_TO"
    jq -nc --arg ts "$(now)" --arg from "$from" --arg to "$MOVE_TO" --arg head "$head" '
        {ts: $ts, event: "relocate", from: $from, to: $to, head: $head, source: "session", rule: "interim"}' > "$TMP/relocate.line"
    append "$s" "$TMP/relocate.line"
    H_WORKTREE=$MOVE_TO
    if [ "$MOVE_WHY" = gone ]; then
        echo "test-change: the run's work tree [$from] is gone; following it to [$MOVE_TO], the same repository with impl_base in its history (recorded)" >&2
    else
        echo "test-change: the run's session is bound to [$MOVE_TO], not the ledger's work tree [$from]; following it there, the same repository with impl_base in its history (recorded)" >&2
    fi
    [ "$locked_here" -eq 0 ] || drop_lock
}

G() { git -C "$H_WORKTREE" "$@"; }

# ------------------------------------------------------------------ items ----

# compute_items <session>: $TMP/classified (the test rows) and $TMP/items
# (<item>\t<digest> for every edited test and recorded observation).
compute_items() {
    local s="$1" head tab label path digest
    tab=$(printf '\t')
    [ -d "$H_WORKTREE" ] || undecided "the run's work tree [$H_WORKTREE] is gone"
    head=$(G rev-parse -q --verify "HEAD^{commit}" 2>>"$ERRLOG") || undecided "HEAD names no commit in $H_WORKTREE"
    ITEMS_HEAD=$head
    ctx_get "$s" "$RULES_KEY" "$TMP/rules" || die66 "could not read $RULES_KEY"
    [ -s "$TMP/rules" ] || undecided "no rules copy ($RULES_KEY) is stored; review-level.sh init stores it, in analysis's action"

    # The test rows, with a fix's reproducing tests and harness files changed
    # since the red ran labelled edited too (test_classify_unit).
    ctx_get "$s" "$RECORD_KEY" "$TMP/record" || die66 "could not read $RECORD_KEY"
    if [ -s "$TMP/record" ]; then
        jq -e 'type == "object"' "$TMP/record" >/dev/null 2>>"$ERRLOG" || undecided "$RECORD_KEY does not parse"
    fi
    # A test the unit added is an item too once a line of it went after a panel
    # last recorded.
    ctx_get "$s" verdict_ledger.json "$TMP/panels" || undecided "could not read verdict_ledger.json"
    ( cd "$H_WORKTREE" && test_classify_unit "$H_BASE" "$head" "$TMP/rules" "$TMP/record" "$TMP/panels" ) > "$TMP/classified" 2>"$TMP/classify.err" \
        || undecided "could not classify the unit's test files: $(head -c 300 "$TMP/classify.err")"

    while IFS="$tab" read -r label path digest; do
        [ "$label" = edited ] || continue
        printf '%s\n' "$path" >&3
        printf '%s\n' "$digest" >&4
    done < "$TMP/classified" 3> "$TMP/item_paths" 4> "$TMP/item_digests"
    clean_paths "$TMP/item_paths"
    paste "$TMP/item_paths" "$TMP/item_digests" > "$TMP/items" || undecided "could not list the unit's edited tests"
    if [ -s "$TMP/record" ]; then
        jq -r '(.observations // {}) | to_entries[] | select(.value.digest != null) | "observation:\(.key)\t\(.value.digest)"' \
            "$TMP/record" >> "$TMP/items" 2>>"$ERRLOG" || undecided "could not read the observations from $RECORD_KEY"
    fi
}

# uncommitted: prints a reason when the work tree has changes to tracked files
# or untracked files under a test-class path, which a count would miss.
uncommitted() {
    local globs f rc=0
    G diff --quiet HEAD -- 2>>"$ERRLOG" || rc=$?
    case "$rc" in
        0) ;;
        1) echo "uncommitted changes to tracked files; commit them so they are classified"
           return 0 ;;
        *) undecided "could not compare the work tree with HEAD (git diff exited $rc)" ;;
    esac
    globs=$(awk -F '\t' '$1 == "class" && $2 == "test" && $3 != "" { print $3 }' "$TMP/rules")
    G ls-files --others --exclude-standard -z 2>>"$ERRLOG" | tr '\0' '\n' > "$TMP/untracked" \
        || undecided "could not list the untracked files, so a test file among them would be missed"
    while IFS= read -r f; do
        [ -n "$f" ] || continue
        if _tc_is_test "$f" "$globs"; then
            echo "uncommitted changes: the untracked test file $(clean "$f")"
            return 0
        fi
    done < "$TMP/untracked"
}

# escaped <file>: control characters other than newline shown as ^X, so a
# crafted path or line can't rewrite what the terminal shows.
escaped() { LC_ALL=C cat -v "$1"; }

# record_counted_head <session>: a passing status stores the commit it counted
# at as `counted_head`, so a later reader (/execute's ci-fix-tests.sh) can tell
# which commits the panels' record covered. Nothing here reads it back to
# decide. Only a status that read the work tree has a head to store. Unlike
# the ledger it is overwritten, not appended to, so a repeated write is
# harmless: any write that doesn't read back as written, confirmed or not,
# exits 66 and the gate holds rather than pass with no record.
record_counted_head() {
    [ -n "$ITEMS_HEAD" ] || return 0
    printf '%s' "$ITEMS_HEAD" > "$TMP/counted_head"
    ctx_put "$1" "$COUNTED_HEAD_KEY" "$TMP/counted_head" /dev/null || die66 "could not write $COUNTED_HEAD_KEY (or it didn't read back as written)"
}

# ------------------------------------------------------------------- init ----

cmd_init() {
    [ $# -ge 1 ] || usage "init takes <session>"
    local s="$1" entry=0 shared=""
    shift
    valid_session "$s" || usage "bad session name [$s]"
    while [ $# -gt 0 ]; do
        case "$1" in
            --entry) entry=1; shift ;;
            --shared-branch) [ $# -ge 2 ] || usage "--shared-branch needs a value"; shared="$2"; shift 2 ;;
            *) usage "unknown argument [$1]" ;;
        esac
    done
    case "$shared" in -*|*..*|*[!A-Za-z0-9._/-]*) usage "--shared-branch [$shared] is not a branch name" ;; esac
    koto_floor
    take_lock "$s"
    load_ledger "$s"
    if load_header; then
        if [ "$entry" -eq 1 ]; then
            echo "unchanged: the ledger's header is already written (author $H_AUTHOR, base $H_BASE)"
            exit 0
        fi
        refuse "the ledger's header is already written; init runs once per run"
    fi
    [ ! -s "$TMP/ledger" ] || refuse "$LEDGER already holds lines but no header; a header can only be the first line"

    local base head top
    ctx_get "$s" impl_base "$TMP/base" || die66 "could not read impl_base"
    base=$(tr -d '[:space:]' < "$TMP/base")
    [ -n "$base" ] || undecided "no impl_base is recorded; analysis records it"
    git cat-file -e "$base^{commit}" 2>>"$ERRLOG" || undecided "impl_base [$base] names no commit"
    base=$(git rev-parse "$base^{commit}")
    head=$(git rev-parse -q --verify "HEAD^{commit}") || undecided "HEAD names no commit"
    top=$(git rev-parse --show-toplevel 2>>"$ERRLOG") || undecided "not inside a git work tree"
    ctx_get "$s" "$RULES_KEY" "$TMP/rules" || die66 "could not read $RULES_KEY"
    [ -s "$TMP/rules" ] || undecided "no rules copy ($RULES_KEY) is stored; review-level.sh init stores it, in analysis's action"

    # Where the unit started: impl_base must be one of these, so neither a
    # later nor an older base narrows the test class. HEAD counts because
    # this runs at fix_determination, before implementation: analysis
    # recorded impl_base as HEAD on a shared branch or in a fix round, so the
    # two still agree unless the base was rewritten by hand. Off a shared
    # branch analysis recorded the merge-base with the default branch, which
    # is a candidate here too; with the shared branch's remote tip it also
    # covers a commit made between the two states.
    git merge-base --is-ancestor "$base" "$head" 2>>"$ERRLOG" \
        || refuse "impl_base $base is not an ancestor of HEAD; it is not where this unit started"
    local cands="$head" ref mb
    if [ -n "$shared" ]; then
        ref=$(git rev-parse -q --verify "refs/remotes/origin/$shared^{commit}" 2>>"$ERRLOG") && cands="$cands $ref"
    else
        ref=$(git symbolic-ref -q --short refs/remotes/origin/HEAD 2>>"$ERRLOG")
        [ -n "$ref" ] || { git rev-parse -q --verify refs/remotes/origin/main >/dev/null 2>>"$ERRLOG" && ref=origin/main; }
        if [ -n "$ref" ] && mb=$(git merge-base HEAD "$ref" 2>>"$ERRLOG"); then cands="$cands $mb"; fi
        if mb=$(git merge-base HEAD refs/heads/main 2>>"$ERRLOG"); then cands="$cands $mb"; fi
    fi
    case " $cands " in
        *" $base "*) ;;
        *) refuse "impl_base $base is neither HEAD, the merge-base with the default branch, nor the shared branch's remote tip; it is not where this unit started" ;;
    esac


    local url repo=""
    url=$(git remote get-url origin 2>>"$ERRLOG") || url=""
    [ -z "$url" ] || repo=$(repo_of_url "$url")
    local nonce
    nonce=$(od -An -N16 -tx1 /dev/urandom 2>/dev/null | tr -d ' \n')
    jq -nc --arg ts "$(now)" --arg schema "$SCHEMA" --arg author "agent:$s" --arg session "$s" \
        --arg base "$base" --arg wt "$top" --arg repo "$repo" --arg nonce "$nonce" \
        --arg shared "$shared" '
        {ts: $ts, event: "header", schema: $schema, author: $author, session: $session,
         impl_base: $base, worktree: $wt, repo: $repo, shared_branch: $shared, nonce: $nonce,
         source: "session", rule: "interim"}' > "$TMP/line"
    append "$s" "$TMP/line"
    echo "recorded: header (author agent:$s, base $base)"
    exit 0
}

# --------------------------------------------------------------- classify ----

cmd_classify() {
    [ $# -eq 1 ] || usage "classify takes <session>"
    local s="$1"
    valid_session "$s" || usage "bad session name [$s]"
    load_ledger "$s"
    load_header || refuse "the ledger has no header; test-change.sh init writes it at fix_determination"
    follow_move "$s" read
    compute_items "$s"
    cat "$TMP/classified"
    exit 0
}

# ------------------------------------------------------------------- note ----

cmd_note() {
    [ $# -ge 1 ] || usage "note takes <session>"
    local s="$1" file="" reason="" has_reason=0
    shift
    valid_session "$s" || usage "bad session name [$s]"
    while [ $# -gt 0 ]; do
        case "$1" in
            --file) [ $# -ge 2 ] || usage "--file needs a path"; file="$2"; shift 2 ;;
            --reason) [ $# -ge 2 ] || usage "--reason needs a value"; reason="$2"; has_reason=1; shift 2 ;;
            *) usage "unknown argument [$1]" ;;
        esac
    done
    safe_path "$file" || usage "--file [$file] is not a repository-relative path"
    [ "$has_reason" -eq 1 ] || usage "note needs --reason"
    reason_fits "$reason"
    reason=$(clean "$reason")
    [ -n "$(printf '%s' "$reason" | tr -d ' ')" ] || usage "--reason is empty"
    koto_floor
    take_lock "$s"
    load_ledger "$s"
    load_header || refuse "the ledger has no header; test-change.sh init writes it at fix_determination"
    jq -nc --arg ts "$(now)" --arg id "$H_AUTHOR" --arg file "$(clean "$file")" --arg reason "$reason" '
        {ts: $ts, event: "note", identity: $id, file: $file, reason: $reason, source: "session", rule: "interim"}' > "$TMP/line"
    append "$s" "$TMP/line"
    echo "recorded: note on $file"
    exit 0
}

# ----------------------------------------------------------------- judged ----

# judge_items <session>: what holds the unit's items ($TMP/items: edited tests,
# and `observation:before` / `observation:after`), read from the panels'
# record, into $TMP/item_held as `<key>\t<reason>` lines, where <key> is the
# test's path or `observation`. Once a review panel has recorded a seat for
# the unit (verdict_ledger.json holds a seat entry), panel-scope.sh
# --due-items names each item due for a panel (no judgment of the panel at its
# content now) or carrying an open adverse finding. Before any panel has
# recorded, every item is due: no panel has judged it. Undecided when the
# verdict record can't be read or --due-items can't decide.
judge_items() {
    local s="$1" rc tab path why panel digest
    tab=$(printf '\t')
    : > "$TMP/item_held"
    [ -s "$TMP/items" ] || return 0
    ctx_get "$s" verdict_ledger.json "$TMP/verdicts" || undecided "could not read verdict_ledger.json"
    if [ -s "$TMP/verdicts" ]; then
        jq -e 'type == "object"' "$TMP/verdicts" >/dev/null 2>>"$ERRLOG" || undecided "verdict_ledger.json does not parse"
    fi
    if [ ! -s "$TMP/verdicts" ] || ! jq -e '((.seats // {}) | length) > 0' "$TMP/verdicts" >/dev/null 2>>"$ERRLOG"; then
        # No panel has judged anything yet: every item waits for one.
        while IFS="$tab" read -r path digest; do
            case "$path" in
                observation:*) path=observation ;;
            esac
            printf '%s\t%s due: no panel has judged it\n' "$path" "$path"
        done < "$TMP/items" | LC_ALL=C sort -u > "$TMP/item_held"
        NO_PANEL=1
        return 0
    fi
    rc=0
    ( cd "$H_WORKTREE" && "$PLUGIN_ROOT_SELF/skills/work-on/scripts/panel-scope.sh" --due-items "$s" ) \
        > "$TMP/due" 2>>"$ERRLOG" || rc=$?
    case "$rc" in
        0|1) ;;
        *) undecided "panel-scope.sh --due-items could not read the panels' record (exit $rc)" ;;
    esac
    [ "$rc" = 0 ] || [ -s "$TMP/due" ] || undecided "panel-scope.sh --due-items held with nothing named"
    while IFS="$tab" read -r path why panel; do
        [ -n "$path" ] || continue
        printf '%s\n' "$path" >&3
        printf '%s\t%s\n' "$why" "$panel" >&4
    done < "$TMP/due" 3> "$TMP/due_paths" 4> "$TMP/due_whys"
    clean_paths "$TMP/due_paths"
    while IFS= read -r path <&3 && IFS="$tab" read -r why panel <&4; do
        case "$why" in
            due) printf '%s\t%s due for %s\n' "$path" "$path" "$panel" ;;
            weakens) printf '%s\t%s weakens: an open finding of %s\n' "$path" "$path" "$panel" ;;
            "not shown") printf '%s\t%s not shown: an open finding of %s\n' "$path" "$path" "$panel" ;;
            *) printf '%s\t%s %s for %s\n' "$path" "$path" "$(clean "$why")" "$panel" ;;
        esac
    done 3< "$TMP/due_paths" 4< "$TMP/due_whys" > "$TMP/item_held"
}

NO_PANEL=""

# went_back_unjudged <session>: 0 when the run has already submitted
# `counting_status: declined` or `panels_due` at pass_counting or
# ci_pass_counting, or `verification_go: panels_due` at verification_ready, while
# no panel had recorded. `test_gap` at ci_pass_counting, the way back of an older
# template, counts when the check there held an item no panel had judged. At
# pass_counting `test_gap` isn't counted, as it wasn't before the late rounds came.
# A unit routed as docs or task that edits a test reaches
# no panel, and going back once is its chance to route as code; a second hold
# with still no panel on record means it didn't, and no lap on that route can
# clear the items, so status ends the run (exit 3) rather than loop. The
# count comes from koto's own log of the session (`koto session dir`); a log
# that isn't there counts none, and one that can't be read is undecided.
went_back_unjudged() {
    local dir log n
    dir=$(koto session dir "$1" 2>>"$ERRLOG") || undecided "koto session dir $1 failed, so the run's earlier counting laps can't be read"
    log="$dir/koto-$1.state.jsonl"
    [ -f "$log" ] || return 1
    # A lap counts once it has left: such a submission at one of these
    # states followed by the transition out of that state. The submission
    # this gate is being evaluated for has no transition yet, so it never
    # counts against itself.
    n=$(jq -Rn 'reduce (inputs | fromjson? | select(type == "object")) as $e ({pending: {}, unjudged: {}, n: 0};
            ($e.payload.state // "") as $at
            | if $e.type == "gate_evaluated"
              then .unjudged[$at] = ((.unjudged[$at] // false)
                  or (($e.payload.stdout // "") | tostring | contains("due: no panel has judged it")))
            elif $e.type == "evidence_submitted" and ($at == "pass_counting" or $at == "ci_pass_counting")
            then ($e.payload.fields.counting_status // "") as $said
                | .pending[$at] = ($said == "declined" or $said == "panels_due"
                    or ($said == "test_gap" and $at == "ci_pass_counting" and (.unjudged[$at] // false)))
            elif $e.type == "evidence_submitted" and $at == "verification_ready"
            then .pending[$at] = (($e.payload.fields.verification_go // "") == "panels_due")
            elif $e.type == "transitioned"
            then ($e.payload.from // "") as $left
                | (if .pending[$left] // false then .n += 1 else . end)
                | .pending[$left] = false | .unjudged[$left] = false
            else . end) | .n' "$log" 2>>"$ERRLOG") \
        || undecided "koto's log of $1 could not be read"
    [ "${n:-0}" -ge 1 ]
}

# budget_spent <session>: 0 when panel-retry-budget.sh --remaining reports no
# retry left, 1 when one is. Undecided when it can't answer.
budget_spent() {
    local out rc=0 left
    out=$("$HERE/panel-retry-budget.sh" --remaining "$1" 2>>"$ERRLOG") || rc=$?
    [ "$rc" = 0 ] || undecided "panel-retry-budget.sh --remaining could not read the retry record (exit $rc)"
    left=$(sed -n 's/^remaining=\([0-9][0-9]*\) .*/\1/p' <<< "$out")
    left=${left%%$'\n'*}
    [ -n "$left" ] || undecided "panel-retry-budget.sh --remaining printed no count: [$(clean "$out")]"
    [ "$left" -eq 0 ]
}

# rounds_read <session>: the late rounds the run has used, from koto's log of the
# session (Going back to the panels, in the header), and where it stands. Sets
# RUN_STATE, ROUNDS_USED (those that count) and SENT_BACK (1 when the run left a
# check that printed `late rounds used up` for implementation), and writes one
# `counts|merge<TAB><merged commit or -><TAB><state><TAB><head or -><TAB><tests>`
# row for each round to $TMP/rounds. Returns 1, claiming no number, when the log
# isn't there or can't be read whole: every line has to be an event, and one has
# to open the run. A directed move or a rewind to implementation counts like any
# other move there, since the panels are reached again all the same. One to another
# state takes nothing back: only entering a state again forgets what its last
# visit's check printed.
RUN_STATE="" ROUNDS_USED="" SENT_BACK="" ROUNDS_BAD=""
rounds_read() {
    local dir log
    RUN_STATE="" ROUNDS_USED="" SENT_BACK="" ROUNDS_BAD=1
    : > "$TMP/rounds"
    dir=$(koto session dir "$1" 2>>"$ERRLOG") || return 1
    log="$dir/koto-$1.state.jsonl"
    [ -f "$log" ] || return 1
    jq -rn '
        def gate_of: {verification_ready: "tests_due", pass_counting: "tests_counted", ci_pass_counting: "tests_counted"}[.];
        def round($from): split("\n") as $lines | $lines[0] as $first
            | [ (if $first | startswith("late rounds used up") then "sent_back"
                 elif $first | test("^late round: merge [0-9a-f]{40,64}([^0-9a-f]|$)") then "merge"
                 else "counts" end),
                (($first | capture("^late round: merge (?<c>[0-9a-f]{40,64})").c) // "-"),
                $from,
                (($first | capture(", at (?<c>[0-9a-f]{40,64})$").c) // "-"),
                ([$lines[] | capture("^held: (?<p>.+) due for [a-z]+$").p] | unique | join(", ")) ] | join("\t");
        reduce inputs as $e ({opened: false, to: "", said: {}, rounds: []};
            if ($e | type) != "object" then error("not an event") else . end
            | ($e.payload // {}) as $p
            | if $e.type == "workflow_initialized" then .opened = true
              elif $e.type == "gate_evaluated" and ($p.state | type) == "string" and $p.gate == ($p.state | gate_of)
              then .said[$p.state] = (if ($p.stdout | type) == "string" then $p.stdout else "" end)
              elif $e.type == "transitioned" or $e.type == "directed_transition" or $e.type == "rewound"
              then ($p.from // .to) as $from | (.said[$from] // "") as $said
                | (if $p.to == "implementation"
                      and ($said | startswith("late round: ") or startswith("late rounds used up"))
                   then .rounds += [$said | round($from)] else . end)
                | .to = ($p.to // "") | .said[.to] = ""
              else . end)
        | if .opened then "state\t\(.to)", .rounds[] else error("no event opens the run") end' \
        "$log" > "$TMP/rounds.read" 2>>"$ERRLOG" || return 1
    RUN_STATE=$(sed -n '1s/^state	//p' "$TMP/rounds.read")
    ! grep -q '^sent_back	' "$TMP/rounds.read" || SENT_BACK=1
    grep -e '^counts	' -e '^merge	' "$TMP/rounds.read" > "$TMP/rounds"
    ROUNDS_USED=$(grep -c '^counts	' "$TMP/rounds")
    ROUNDS_BAD=""
}

# rounds_lines: the late rounds rounds_read found, a line for each under a line
# with the number, or nothing when the run used none. The tests are the ones the
# check that sent the run back held as due.
rounds_lines() {
    local kind merged from head tests
    if [ -n "$ROUNDS_BAD" ]; then
        echo "late rounds: not known, koto's log could not be read"
        return 0
    fi
    [ -s "$TMP/rounds" ] || return 0
    echo "late rounds: $ROUNDS_USED of $LATE_ROUNDS used"
    while IFS=$'\t' read -r kind merged from head tests; do
        [ "$head" = - ] && head="" || head=" at $head"
        case "$kind" in
            merge) echo "  not counted, after the merge of $merged, from $from$head: $tests" ;;
            *) echo "  counted, from $from$head: $tests" ;;
        esac
    done < "$TMP/rounds"
}

# pr_state: the state of the run's pull request, or nothing when it can't be read.
pr_state() {
    ( cd "$H_WORKTREE" && gh pr view --json state --jq .state 2>>"$ERRLOG" </dev/null ) || true
}
PR_MERGED="the pull request is merged, so no commit can be added to it"

# way_back_on_retry <session>: way_back while a panel retry is left. What is due
# goes back as it always could, so only a merged pull request closes the way. The
# log is read for nothing but where the run stands, and one that can't be read
# leaves the way open.
way_back_on_retry() {
    # An open finding with nothing due is not for this to send back.
    grep -q '	due	' "$TMP/due" || return 0
    rounds_read "$1" || ROUNDS_BAD=""
    if [ "$RUN_STATE" = ci_pass_counting ] && [ "$(pr_state)" = MERGED ]; then
        WAY_WHY=$PR_MERGED
        return 0
    fi
    WAY=1
}

# way_back <session>: whether the run, with no panel retry left, may go back to the
# panels for what is due ($TMP/due). Sets WAY when it may, and WAY_LINE to the
# first line that says what going back uses. Otherwise WAY_WHY says why not, and
# WAY_READ is `pull request` when that could not be read and `record` when koto's
# log or what --late-way asks could not.
WAY="" WAY_LINE="" WAY_WHY="" WAY_READ="" WAY_MERGE=""
ROUNDS_GONE="both late rounds are used"
way_back() {
    local rc=0 merge line
    if ! rounds_read "$1"; then
        WAY_READ=record WAY_WHY="koto's log could not be read, so the late rounds used can't be counted"
        return 0
    fi
    ( cd "$H_WORKTREE" && "$HERE/panel-scope.sh" --late-way "$1" "$TMP/due" ) > "$TMP/way" 2>>"$ERRLOG" || rc=$?
    if [ "$rc" != 0 ]; then
        [ "$rc" = 1 ] || WAY_READ=record
        WAY_WHY=$(sed -n 's/^closed: //p' "$TMP/way" | sed -n 1p)
        [ -n "$WAY_WHY" ] || WAY_WHY="could not decide"
        WAY_WHY=$(clean "$WAY_WHY")
        return 0
    fi
    merge=$(sed -n 's/^merge: \([0-9a-f][0-9a-f]*\)$/\1/p' "$TMP/way")
    # Each state of the default branch gives one round that isn't counted.
    if [ -n "$merge" ] && ! grep -q "^merge	$merge	" "$TMP/rounds"; then
        line="late round: merge $merge" WAY_MERGE=$merge
    elif [ "$ROUNDS_USED" -ge "$LATE_ROUNDS" ]; then
        WAY_WHY=$ROUNDS_GONE
        return 0
    else
        line="late round: counts"
    fi
    line="$line, $ROUNDS_USED of $LATE_ROUNDS used, at $ITEMS_HEAD"
    # Asked last, and only where the pull request may be merged already.
    if [ "$RUN_STATE" = ci_pass_counting ]; then
        case "$(pr_state)" in
            OPEN|CLOSED) ;;
            MERGED) WAY_WHY=$PR_MERGED; return 0 ;;
            *) WAY_READ="pull request" WAY_WHY="could not decide: the pull request's state could not be read"; return 0 ;;
        esac
    fi
    WAY=1 WAY_LINE=$line
}

# way_lines <question> <retries left> <exit> <dirty>: what the held lines say of the
# way back. <question> is plain, counting (--late-rounds) or before
# (--before-verification). An answer is named only where the state the run stands at
# takes it now: not at exit 2, and not while uncommitted changes (<dirty>) keep the
# exit off 4.
# shellcheck disable=SC2016  # the backquotes are for the reader
way_lines() {
    local cost answer how
    if [ -n "$WAY" ]; then
        if [ -n "$NO_PANEL" ]; then
            cost="which it does once for a test no panel has judged"
        elif [ "$2" -eq 1 ]; then
            cost="which uses no late round while a panel retry is left"
        elif [ -n "$WAY_MERGE" ]; then
            cost="which uses no late round: the panels are due only for what merging the default branch at $WAY_MERGE brought in"
        else
            cost="which uses one of the run's two late rounds ($ROUNDS_USED used so far)"
        fi
        if [ "$3" -eq 2 ]; then
            how="not yet, since the next status has to read again first"
        elif [ "$1" != plain ] && [ -n "$4" ]; then
            how="commit or undo the uncommitted changes first, then tick"
        elif [ "$1" = before ]; then
            how='submit `verification_go: panels_due`'
        else
            case "$1 $RUN_STATE" in
                "plain pr_precheck") answer='`precheck_status: recount`' ;;
                "plain pr_creation") answer='`pr_status: shared`' ;;
                *) answer="" ;;
            esac
            if [ -n "$answer" ]; then
                how="submit $answer, which goes back to pass_counting, where the round is asked for"
            else
                how='submit `counting_status: panels_due` (on a run whose template has no such answer, `declined` at pass_counting, `test_gap` at ci_pass_counting)'
            fi
        fi
        echo "the run can go back to the panels, $cost: $how"
        [ "$2" -eq 1 ] || echo "a late round grants no retry: a blocking finding in it ends the run"
        return 0
    fi
    [ -z "$WAY_WHY" ] || echo "no way back to the panels: $WAY_WHY"
    if [ "$1" = before ]; then
        if [ -n "$NO_PANEL" ]; then answer="as it was before the edit"; else answer="as it was judged"; fi
        how="; otherwise submit \`verification_go: blocked\` with these held lines in \`detail\`"
        [ "$3" -ne 2 ] || how=""
        echo "to go on without the panels, put the test back $answer and commit$how"
    fi
}

# dirty_lines: why the run stays over uncommitted changes, and what follows once
# they are gone, so that nobody commits without knowing that the run ends then.
# SHORT_DIRTY is `alone` when one judgment here would be open without them, and
# SHORT_BASIS what that judgment would rest on.
dirty_lines() {
    local back="puts the test back as it was judged"
    echo "not decided: the work tree has uncommitted changes, so the run stays here: commit or undo them, then tick"
    if [ "$SHORT_DIRTY" != alone ]; then
        echo "once they are committed or undone the run ends, unless a commit $back or leaves an edit that one judgment here can clear"
        return 0
    elif [ "$ask" = plain ] && [ -n "$SENT_BACK" ]; then
        # An older template's one further lap is used, whatever a reader could settle.
        echo "once they are committed or undone the run ends, unless a commit $back"
        return 0
    fi
    case "$SHORT_BASIS" in
        before_verification)
            echo "once they are committed, one judgment here can clear this only when the commit changes tests alone; otherwise the run ends, unless the commit $back" ;;
        hosted_ci)
            echo "once they are committed the run ends, unless the commit changes tests alone and one judgment can still be made here, or it $back" ;;
        pull_request)
            echo "once they are committed the run ends, unless the commit $back, or changes tests alone, is pushed, and every check of the pull request has passed at it" ;;
        *) echo "once they are committed the run ends, unless the commit $back" ;;
    esac
    echo "once they are undone, one judgment here can clear this"
}

# short_way <session>: asks panel-scope.sh --late-open whether one judgment,
# made where the run stands, may stand in for the panels the held items are
# due for (red-first.md, A late edit, judged once in place). Sets SHORT_OPEN
# when it may, and otherwise adds each reason to the held lines. An answer that
# isn't a plain yes is a no, and SHORT_UNREAD is set when it is no answer at
# all, because the pull request could not be read. SHORT_DIRTY says that there are
# uncommitted changes: `alone` when nothing else closes it, with SHORT_BASIS then
# what HEAD rests on, and `too` otherwise.
SHORT_OPEN="" SHORT_UNREAD="" SHORT_DIRTY="" SHORT_BASIS=""
short_way() {
    local rc=0 why
    ( cd "$H_WORKTREE" && "$HERE/panel-scope.sh" --late-open "$1" ) > "$TMP/late" 2>>"$ERRLOG" || rc=$?
    if [ "$rc" = 0 ]; then
        SHORT_OPEN=1
        return 0
    fi
    [ "$rc" != 3 ] || SHORT_UNREAD=1
    if [ "$rc" = 4 ]; then
        SHORT_DIRTY=alone SHORT_BASIS=$(sed -n 's/^basis: //p' "$TMP/late")
    elif grep -Fxq "closed: the work tree has uncommitted changes" "$TMP/late"; then
        SHORT_DIRTY=too
    fi
    grep -q '^closed: .' "$TMP/late" || echo "closed: could not decide" > "$TMP/late"
    while IFS= read -r why; do
        echo "can't be judged in place: $(clean "$why")" >> "$TMP/held"
    done < <(sed -n 's/^closed: //p' "$TMP/late")
}

# short_way_commands <session> [<flag>]: what clears the hold in place, in order, as
# commands to run from the work tree. The last asks status the question it was
# asked now, <flag> included.
# shellcheck disable=SC2016  # ${TMPDIR} is for the shell that runs them
short_way_commands() {
    local ps="$HERE/panel-scope.sh" f='${TMPDIR:-/tmp}'"/$1-late"
    printf 'one judgment here can clear this (1): "%s" --late-plan %s "%s-packet.md"\n' "$ps" "$1" "$f"
    printf 'one judgment here can clear this (2): a fresh helper on Opus that did not write the change reads that packet; save its JSON answer as "%s-answer.json"\n' "$f"
    printf 'one judgment here can clear this (3): "%s" --late-record %s "%s-answer.json" --reader "<the id of the helper that answered>"\n' "$ps" "$1" "$f"
    printf 'one judgment here can clear this (4): "%s/test-change.sh" status %s%s, which passes when the answer is corrects\n' "$HERE" "$1" "${2:+ $2}"
}

# ----------------------------------------------------------------- status ----

cmd_status() {
    local s="${1:-}" flag="${2:-}" ask=plain
    [ $# -ge 1 ] && [ $# -le 2 ] || usage "status takes <session> and at most one flag"
    if [ $# -eq 2 ]; then
        case "$flag" in
            --late-rounds) ask=counting ;;
            --before-verification) ask=before ;;
            *) usage "status: unknown argument [$flag]" ;;
        esac
    fi
    valid_session "$s" || usage "bad session name [$s]"
    # shellcheck source=../../../scripts/lib/rule-findings.sh
    . "$PLUGIN_ROOT_SELF/scripts/lib/rule-findings.sh" || undecided "cannot load scripts/lib/rule-findings.sh"
    rf_require test-change/held
    load_ledger "$s"
    : > "$TMP/held"
    : > "$TMP/items"
    : > "$TMP/item_held"
    : > "$TMP/due"
    local no_header="" dirty=""
    if ! load_header; then
        no_header=1
        echo "no header: the ledger has no header line, so nothing it holds can count (test-change.sh init writes it at fix_determination)" > "$TMP/held"
    else
        follow_move "$s" write
        compute_items "$s"
        if [ "$ask" = before ]; then
            only_tests "$TMP/items" '^observation:'
        else
            uncommitted >> "$TMP/held"
            [ ! -s "$TMP/held" ] || dirty=1
        fi
        judge_items "$s"
        if [ "$ask" = before ]; then
            only_tests "$TMP/due" '^observation$'
            only_tests "$TMP/item_held" '^observation$'
            # Asked is whether a test is due. An open finding on one that isn't
            # is the counting gates' to hold.
            [ -n "$NO_PANEL" ] || grep -q '	due	' "$TMP/due" || : > "$TMP/item_held"
        fi
        cut -f 2- "$TMP/item_held" >> "$TMP/held"
    fi
    if [ ! -s "$TMP/held" ]; then
        if [ "$ask" = before ]; then
            echo "not due: no edited test waits for a panel's judgment"
            exit 0
        elif [ -s "$TMP/items" ]; then
            echo "counted: the panels judged every edited test and the observation pair at their content now"
        else
            echo "counted: no edited test or observation needs a panel's judgment"
        fi
        record_counted_head "$s"
        exit 0
    fi
    # The exit, and the first line when it says something of the late rounds.
    local code=1 left=1 first=""
    if [ -n "$no_header" ]; then
        [ "$ask" != before ] || code=2
    elif [ -s "$TMP/item_held" ]; then
        [ -n "$NO_PANEL" ] || short_way "$s"
        ! budget_spent "$s" || left=0
        if [ -n "$NO_PANEL" ]; then
            if [ "$left" -eq 0 ]; then
                :
            elif went_back_unjudged "$s"; then
                echo "no panel reached: the run already went back once with these items held and still no panel has recorded, so its route reaches no panel that can clear them" >> "$TMP/held"
            else
                WAY=1
            fi
        elif [ "$left" -eq 0 ]; then
            way_back "$s"
        elif [ "$ask" != plain ]; then
            way_back_on_retry "$s"
        fi
        if [ "$left" -eq 0 ] && [ -z "$WAY" ] && [ -z "$WAY_READ" ]; then
            echo "budget spent: panel-retry-budget.sh --remaining reports no retry left, so no further panel round can clear these items" >> "$TMP/held"
        fi
        status_code
        # With a retry left the plain question says what it always did.
        [ "$ask" = plain ] && [ "$left" -eq 1 ] || way_lines "$ask" "$left" "$code" "$dirty" >> "$TMP/held"
        if [ -z "$WAY" ] && [ -z "$NO_PANEL" ] && [ "$left" -eq 0 ]; then
            rounds_lines >> "$TMP/held"
        fi
    fi
    [ -z "$SHORT_OPEN" ] || [ "$code" -eq 3 ] || short_way_commands "$s" "$flag" >> "$TMP/held"
    [ -z "$first" ] || printf '%s\n' "$first"
    sed 's/^/held: /' "$TMP/held"
    rf_finding test-change/held "$(paste -sd ';' "$TMP/held" | sed 's/;/; /g')"
    # No dispute hint on 2: the hold rests on a failed read, which another tick
    # settles and a dispute wouldn't.
    if [ "$code" -eq 3 ] || { [ "$code" -ne 2 ] && [ "$RF_COUNTED" -eq 1 ]; }; then rf_dispute_hint; fi
    rf_deliver
    case "$code" in
        2|3) exit "$code" ;;
    esac
    [ "$RF_COUNTED" -ne 1 ] || exit "$code"
    [ "$ask" = before ] || record_counted_head "$s"
    exit 0
}

# only_tests <file> <pattern>: the file without the rows whose first field matches,
# those of the observation pair.
only_tests() {
    OBS="$2" LC_ALL=C awk -F '\t' '$1 !~ ENVIRON["OBS"]' "$1" > "$1.tests" && mv "$1.tests" "$1" \
        || undecided "could not list the unit's edited tests"
}

# status_code: sets cmd_status's `code` and `first` for held items, from what it
# found out: the question asked (ask), the retries left (left), the way back (WAY,
# WAY_READ), the judgment in place (SHORT_OPEN, SHORT_UNREAD, SHORT_DIRTY) and the
# work tree (dirty).
status_code() {
    local unread=""
    [ -z "$WAY" ] || first=$WAY_LINE
    if [ "$WAY_READ" = "pull request" ]; then unread=1; fi
    # With the way open, uncommitted changes come before the read.
    if [ "$left" -eq 0 ] && [ -n "$SHORT_UNREAD" ] && { [ -z "$WAY" ] || [ -z "$SHORT_DIRTY" ]; }; then unread=1; fi
    if [ -n "$unread" ]; then
        # Only a read that answered may end the run.
        code=2
        echo "not decided: the pull request could not be read, so the run stays here; the next status will read again" >> "$TMP/held"
    elif [ -n "$WAY" ]; then
        code=4
        [ "$ask" != plain ] && [ -z "$dirty" ] || code=1
    elif [ -n "$SHORT_OPEN" ]; then
        code=5
        [ "$ask" = plain ] || return 0
        code=1
        # An older template goes back on 1, and no panel round is left there: so
        # that happens once, and then only a judgment clears the test.
        if [ "$left" -eq 0 ] && [ "${ROUNDS_USED:-0}" -ge "$LATE_ROUNDS" ]; then
            if [ -n "$SENT_BACK" ]; then code=3; else first="late rounds used up, $LATE_ROUNDS of $LATE_ROUNDS used"; fi
        fi
    elif [ -n "$WAY_READ" ]; then
        code=2
        if [ -n "$ROUNDS_BAD" ]; then unread="koto's log could not be read"; else unread="whether the run may go back to the panels could not be told"; fi
        echo "not decided: $unread, so the run stays here; the next status will read again" >> "$TMP/held"
    elif [ "$left" -eq 0 ] && { [ "$SHORT_DIRTY" = alone ] || { [ -n "$SHORT_DIRTY" ] && [ "$WAY_WHY" = "$ROUNDS_GONE" ]; }; }; then
        # Uncommitted changes don't end a run. 2 and not 1, because the templates go
        # back to implementation on 1, which would be a lap past the last round.
        code=2
        dirty_lines >> "$TMP/held"
    elif [ -n "$NO_PANEL" ] || [ "$left" -eq 0 ]; then
        code=3
    fi
}

# ---------------------------------------------------------------- covered ----

cmd_covered() {
    [ $# -ge 2 ] || usage "covered takes <session> <item>..."
    local s="$1" item digest key tab
    tab=$(printf '\t')
    shift
    valid_session "$s" || usage "bad session name [$s]"
    load_ledger "$s"
    load_header || { echo "held: no header"; exit 1; }
    follow_move "$s" read
    compute_items "$s"
    : > "$TMP/keys"
    for item in "$@"; do
        digest=$(awk -F '\t' -v p="$item" '$1 == p { print $2; exit }' "$TMP/items")
        [ -n "$digest" ] || { echo "held: $item is not recorded"; exit 1; }
        case "$item" in
            observation:*) key=observation ;;
            *) key=$(clean "$item") ;;
        esac
        printf '%s\n' "$key" >> "$TMP/keys"
    done
    judge_items "$s"
    : > "$TMP/held"
    while IFS="$tab" read -r key item; do
        grep -Fxq -- "$key" "$TMP/keys" && printf '%s\n' "$item" >> "$TMP/held"
    done < "$TMP/item_held"
    if [ -s "$TMP/held" ]; then
        sed 's/^/held: /' "$TMP/held"
        exit 1
    fi
    echo "covered: $*"
    exit 0
}

# ----------------------------------------------------------------- record ----

# unit_view <session>: what record shows about the unit now, from the panels'
# record as status reads it. Sets VIEW_STATE (counted, held or undecided) and
# VIEW_REASONS, and leaves $TMP/classified, $TMP/items and $TMP/record.
# Committed state only: the work tree's uncommitted changes are status's
# concern.
VIEW_STATE="" VIEW_REASONS=""
unit_view() {
    local s="$1"
    : > "$TMP/classified"
    : > "$TMP/items"
    ctx_get "$s" "$RECORD_KEY" "$TMP/record" || die66 "could not read $RECORD_KEY"
    if [ ! -d "$H_WORKTREE" ] || ! G rev-parse -q --verify "HEAD^{commit}" >/dev/null 2>&1; then
        VIEW_STATE=undecided
        VIEW_REASONS="the run's work tree is gone, so its test files can't be classified now"
        return 0
    fi
    compute_items "$s"
    judge_items "$s"
    if [ -s "$TMP/item_held" ]; then
        VIEW_STATE=held
        VIEW_REASONS=$(cut -f 2- "$TMP/item_held" | paste -sd ';' - | sed 's/;/; /g')
    else
        VIEW_STATE=counted
        VIEW_REASONS=""
    fi
}

# kind_of <session>: KIND_LINE, the unit's kind and the source behind it.
KIND_LINE=""
kind_of() {
    ctx_get "$1" "$KIND_KEY" "$TMP/kind" || die66 "could not read $KIND_KEY"
    local fixsrc lastk
    fixsrc=$(jq -Rr 'fromjson? | select(type == "object" and (.event == "determine" or .event == "declare") and .kind == "fix") | .source // ""' "$TMP/kind" | sed -n 1p)
    lastk=$(jq -Rr 'fromjson? | select(type == "object" and (.event == "determine" or .event == "declare")) | .kind // ""' "$TMP/kind" | tail -n 1)
    if [ -n "$fixsrc" ]; then
        KIND_LINE="fix (source $fixsrc)"
    elif [ -n "$lastk" ]; then
        KIND_LINE="$lastk (not a fix)"
    else
        KIND_LINE="not determined"
    fi
}

# history_rows: one tab-separated row per ledger event for record:
# ts, event, identity, kind, authority, items, rule, reason, id, target.
# Seat, accept, decline, refuse and overrule lines are a run's from before the
# panels took over; record lists them as legacy history, and nothing counts
# them.
# A relocate line carries its from path as items, its to path as target and
# the HEAD it moved to as id (`-` on a line written before relocate recorded
# one).
history_rows() {
    jq -Rr 'fromjson? | select(type == "object" and .event != "header")
        | [(.ts // ""), (.event // ""), (.identity // ""), (.kind // ""), (.authority // ""),
           (if .event == "note" then (.file // "") elif .event == "relocate" then (.from // "")
            elif .event == "seat" then ((.cut // []) | map(tostring) | join(","))
            else ([(.files // [])[] | select(type == "object") | .path] | join(",")) end),
           (if .event == "refuse" then "\(.action // "") refused, rule \(.rule_id // "")" else (.rule // "") end),
           (.reason // ""), (if .event == "relocate" then (.head // "") else (.id // "") end),
           (if .event == "relocate" then (.to // "")
            elif .event == "accept" or .event == "decline" then ((.read_whole // []) | map(tostring) | join(","))
            else (.target // "") end)]
        | map(tostring | gsub("[\t\n\r]"; " ") | if . == "" then "-" else . end) | join("\t")' "$TMP/ledger"
}

# late_edits_view <session>: each late edit judged in place, from the panels'
# record: the read, what it was made on, the helper that judged, each test's
# judgment and reason, and the seats it stood in for. Prints nothing when there is none.
late_edits_view() {
    ctx_get "$1" verdict_ledger.json "$TMP/verdicts" || { echo "late edits: verdict_ledger.json could not be read"; return 0; }
    [ -s "$TMP/verdicts" ] || return 0
    jq -r '(.late_edits // []) | if length == 0 then empty else "late edits judged in place:",
        (.[] | "  \(.run) at \(.head) (\(.state), resting on \(.basis.kind))\(if (.plans // 1) > 1 then ", planned \(.plans) times" else "" end), judged by \(.reader // "a helper with no id recorded" | gsub("[\n\r]"; " "))",
            (.items[] | "    \(.item) (\(.content)) \(.judgment): \(.reason | gsub("[\n\r]"; " "))",
                (.stands_in_for[] | "      in place of \(.panel) (\(.seats | join(", "))), \(if .by == "reader" then "for which a reader judged" else "which judged" end) \(.from_content) at \(.judged_at)\(if .merged then ", after the default branch was merged (\(.merged.from) to \(.merged.to))" else "" end)"))) end' \
        "$TMP/verdicts" 2>>"$ERRLOG" || echo "late edits: verdict_ledger.json does not parse"
}

cmd_record() {
    [ $# -eq 1 ] || usage "record takes <session>"
    local s="$1" tab
    tab=$(printf '\t')
    valid_session "$s" || usage "bad session name [$s]"
    load_ledger "$s"
    load_header || refuse "the ledger has no header; test-change.sh init writes it at fix_determination"
    kind_of "$s"
    unit_view "$s"
    {
        echo "test-change record for $s (the panels judge; identities are recorded claims)"
        echo "author: $H_AUTHOR   base: $H_BASE   repository: ${H_REPO:-unknown}"
        echo "unit: $KIND_LINE"
        if [ -s "$TMP/record" ] && jq -e '.red != null' "$TMP/record" >/dev/null 2>>"$ERRLOG"; then
            jq -r '.red | "red: \(.command | join(" ")) on base \(.base) exited \(.exit) at \(.ran_at)\n  reproducing tests: \([(.tests // [])[] | "\(.path) (\(.blob))"] | join(", "))\n  marker: \(.marker)\n  report passage (\(.report_source // "report")): \(.passage)\n  output around the marker:\n\(.marker_context | split("\n") | map("    " + .) | join("\n"))"' "$TMP/record"
        else
            echo "red: none recorded"
        fi
        if [ -s "$TMP/record" ] && jq -e '.green != null' "$TMP/record" >/dev/null 2>>"$ERRLOG"; then
            jq -r '.green | "green: \(.command | join(" ")) at \(.head) exited \(.exit) at \(.ran_at)"' "$TMP/record"
        else
            echo "green: none recorded"
        fi
        if [ -s "$TMP/record" ] && jq -e '(.observations // {}) | length > 0' "$TMP/record" >/dev/null 2>>"$ERRLOG"; then
            jq -r '(.observations // {}) | to_entries[] | "observation \(.key) (digest \(.value.digest), at \(.value.recorded_at)):\n\(.value.text // "" | split("\n") | map("    " + .) | join("\n"))"' "$TMP/record"
        fi
        echo "test files:"
        if [ -s "$TMP/classified" ]; then
            awk -F '\t' '{ printf "  %s %s (%s)\n", $1, $2, $3 }' "$TMP/classified"
        elif [ "$VIEW_STATE" = undecided ]; then
            echo "  (not classified: the work tree is gone)"
        else
            echo "  (none)"
        fi
        echo "history:"
        history_rows > "$TMP/hist"
        if [ -s "$TMP/hist" ]; then
            local ts ev who kind auth items rule reason id target
            while IFS="$tab" read -r ts ev who kind auth items rule reason id target; do
                case "$ev" in
                    seat)
                        if [ "$items" = - ]; then
                            printf '  %s legacy, ignored: seat %s minted\n' "$ts" "$who"
                        else
                            printf '  %s legacy, ignored: seat %s minted, its brief cut %s\n' "$ts" "$who" "$items"
                        fi ;;
                    relocate)
                        if [ "$id" = - ]; then
                            printf '  %s relocate: the work tree [%s] moved to [%s]\n' "$ts" "$items" "$target"
                        else
                            printf '  %s relocate: the work tree [%s] moved to [%s] at %s\n' "$ts" "$items" "$target" "$id"
                        fi ;;
                    note) printf '  %s note by %s on %s: %s\n' "$ts" "$who" "$items" "$reason" ;;
                    overrule) printf '  %s legacy, ignored: %s %s by %s (%s at %s) of %s [%s]: %s\n' "$ts" "$ev" "$id" "$who" "$kind" "$auth" "$target" "$items" "$reason" ;;
                    refuse) printf '  %s legacy, ignored: refuse: %s by %s (%s at %s) of %s: %s\n' "$ts" "$rule" "$who" "$kind" "$auth" "$items" "$reason" ;;
                    accept|decline)
                        printf '  %s legacy, ignored: %s %s by %s (%s at %s) of %s: %s' "$ts" "$ev" "$id" "$who" "$kind" "$auth" "$items" "$reason"
                        [ "$target" = - ] || printf ' (read whole: %s)' "$target"
                        echo ;;
                    *) printf '  %s %s by %s: %s\n' "$ts" "$ev" "$who" "$reason" ;;
                esac
            done < "$TMP/hist"
        else
            echo "  (nothing recorded)"
        fi
        late_edits_view "$s"
        rounds_read "$s"
        rounds_lines
        if [ -n "$VIEW_REASONS" ]; then
            echo "state: $VIEW_STATE: $VIEW_REASONS"
        else
            echo "state: $VIEW_STATE"
        fi
    } > "$TMP/record.out"
    escaped "$TMP/record.out"
    exit 0
}

command -v jq >/dev/null || undecided "jq is not on PATH"
command -v git >/dev/null || undecided "git is not on PATH"
[ $# -ge 1 ] || usage "no subcommand"
sub="$1"
shift
case "$sub" in
    init)     cmd_init "$@" ;;
    classify) cmd_classify "$@" ;;
    note)     cmd_note "$@" ;;
    status)   cmd_status "$@" ;;
    covered)  cmd_covered "$@" ;;
    record)   cmd_record "$@" ;;
    *) usage "unknown subcommand [$sub]" ;;
esac
