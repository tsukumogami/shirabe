#!/usr/bin/env bash
# coord-log-chain_engine_test.sh -- coord-log.sh chain-start against real koto:
# the chain is what koto's links give, whatever the runs are named.
#
# Proves, printing each chain start it reads:
#   - a three-member chain of takeovers (koto init --supersede, each writing
#     koto/links/continues/<pred>) whose names share no prefix returns its
#     first member from every member;
#   - cancelled runs named with S's prefix and stamp, which the name walk this
#     replaced would have followed, are not in S's chain, and a run continuing
#     a differently named run reaches that run, not its name neighbours;
#   - a member with no relation follows its dispatched-by link to the run it
#     carried when that run was cancelled and has the same scope and name (a
#     restart), the newest of several, and not to a run that ended at a
#     terminal (a rotation's predecessor) or a cancelled coordinator of
#     another scope (one that dispatched it);
#   - runs written before the relation existed, carried and linked only by
#     dispatched-by under coordinate-<slug>-<stamp> names, return the start
#     the name walk returned for them;
#   - a run that took another over has the predecessor's chain start as its
#     own, so deferral-check.sh still reads a carry made before the takeover
#     but after that chain start as disposed, and one made before the chain
#     start as open.
# And that each member's continues relation is read from its own local
#     context manifest, with no koto context list call: a link the manifest
#     holds is followed even when the listing says none; a link the log
#     records but the manifest no longer holds (taken back after a failed
#     push) is not; a manifest that is missing, unreadable, not one JSON
#     document or shaped differently falls back to the listing, and one
#     koto's own reader refuses exits as the listing does; a member
#     whose manifest names no link follows a link only the bucket holds,
#     through the listing; a member whose manifest names one link follows it
#     even when the listing would put a bucket-only second link first (the
#     two-host race) or would refuse the member as imported into another
#     workspace, both pinned here so a change to them shows; and a 40-member
#     chain lists only its
#     root, so with each listing taking 0.75 s (a remote store) it finishes
#     well inside koto's 30-second action limit.
# And the bounded walk (shirabe#1548): with no flag the output is the
#     unbounded walk's alone; --back-to stops at the first run that started
#     at or before its minute, with no hop when S's own start is; --deadline
#     0 makes one hop a call, and --from resumes each cursor to the unbounded
#     walk's start, through a member whose name holds `_` and `.`; the seen
#     list and the 1024-run cap hold across a resume; on a chain whose clock
#     ran back, a bounded walk prints the earliest start it met, across a
#     resume too, while the unbounded walk's output is unchanged; and a
#     cursor for another session, or whose hops, start, earliest start,
#     member or seen list is wrong, is refused with 64, each case named by
#     its rule, as are a bad --back-to and --deadline.
#
# Every session lives in a scratch HOME and KOTO_HOME (koto-test-guard.sh
# clears every KOTO_SESSION_* name, KOTO_SESSIONS_BASE and KOTO_HOME first).
# Each fixture's created_at values are rewritten to fixed times once koto has
# written everything, so the starts read as distinct minutes.
#
# Needs koto and jq; SKIPs (exit 0) without koto, which CI asserts first.
# On a koto without init --supersede (the entry floor among them) no run can
# take another over: there it runs only the cases with no takeover in them and
# prints a left-out line naming the cases of each block it leaves out
# (testdata/takeover-flags.sh).
# Usage: bash skills/coordinate/scripts/coord-log-chain_engine_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
for bin in koto jq; do
    command -v "$bin" >/dev/null 2>&1 || { echo "SKIP: $bin not on PATH -- the chain cases did not run"; exit 0; }
done

T=$(mktemp -d "${TMPDIR:-/tmp}/coord-log-chain.XXXXXX") || exit 1
T=$(cd -P "$T" && pwd -P) || exit 1
ktg_on_exit 'case "$T" in */coord-log-chain.*) rm -rf "$T" ;; esac'
export HOME="$T/home" KOTO_HOME="$T/home/.koto"
mkdir -p "$HOME"
export GIT_CEILING_DIRECTORIES="$T"

PASS=0
FAIL=0
pass() { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }
eq() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1" "want [$2], got [$3]"; fi; }

CL="$HERE/coord-log.sh"
DC="$HERE/deferral-check.sh"

mkdir -p "$T/work"
cd "$T/work" && git init -q && git commit -q --allow-empty -m init 2>/dev/null
case "$(koto session dir probe)" in "$T"/*) ;; *) echo "FAIL: koto's store is outside the scratch directory; no case ran"; exit 1 ;; esac
. "$HERE/testdata/takeover-flags.sh"

TPL="$T/skeleton.md"
cat > "$TPL" <<'TPLEOF'
---
name: chain-skeleton
version: "1.0"
description: a skeleton for coord-log-chain_engine_test.sh
initial_state: work
variables:
  SCOPE:
    description: scope kind
    default: roadmap
  ROADMAP:
    description: roadmap path
    default: docs/roadmaps/ROADMAP-demo.md
  DISCIPLINE:
    description: discipline
    default: ""
  HOST_REPO:
    description: host
    default: acme/widgets
states:
  work:
    transitions:
      - target: done
  done:
    terminal: true
---

## work

Work.

## done

Done.
TPLEOF

# open <session> [koto init flags...]: a run of the demo roadmap unless the
# flags say otherwise.
open() {
    local s=$1; shift
    koto init "$s" --template "$TPL" "$@" >/dev/null 2>"$T/init.err" || { fail "koto init $s" "$(cat "$T/init.err")"; return 1; }
}
takeover() { local s=$1 p=$2; shift 2; open "$s" --continues "$p" --supersede "$@"; } # takeover <successor> <predecessor> [koto init flags...]
carry() { koto session link "$1" --dispatched-by "$2" >/dev/null 2>&1 || fail "link $1 dispatched-by $2"; } # carry <new run> <run it carried>
cancel() { koto cancel "$1" >/dev/null 2>&1 || fail "koto cancel $1"; }
finish() { koto next "$1" --no-cleanup >/dev/null 2>&1 || fail "koto next $1"; }
# stamp <session> <created_at>: rewrite the header's created_at, once koto is
# done writing the session.
stamp() {
    local f
    f="$(koto session dir "$1")/koto-$1.state.jsonl"
    { head -1 "$f" | jq -c --arg t "$2" '.created_at = $t' && tail -n +2 "$f"; } > "$f.new" && mv "$f.new" "$f" || fail "stamp $1"
}
chain() { bash "$CL" chain-start --session "$1" 2>"$T/chain.err"; }
show() { printf '     chain-start %s -> %s\n' "$1" "$2"; }
check_chain() { # check_chain <label> <want> <session>
    local got
    got=$(chain "$3")
    show "$3" "$got"
    eq "$1" "$2" "$got"
}

echo "== a continues chain whose names share no prefix =="
if needs_takeover "the newest member reaches the first; the middle member reaches the first; the first member is its own chain start"; then
    open north-17 && takeover q.relay north-17 && takeover zz-final q.relay
    stamp north-17 2026-05-01T08:00:00.000Z
    stamp q.relay 2026-05-02T08:00:00.000Z
    stamp zz-final 2026-05-03T08:00:00.000Z
    check_chain "the newest member reaches the first" 2026-05-01T08:00:00.000Z zz-final
    check_chain "the middle member reaches the first" 2026-05-01T08:00:00.000Z q.relay
    check_chain "the first member is its own chain start" 2026-05-01T08:00:00.000Z north-17
fi

echo "== same-prefix runs outside the chain =="
A=coordinate-demo-20260601T000000Z B=coordinate-demo-20260602T000000Z S=coordinate-demo-20260603T000000Z
open "$A" && open "$B" && open "$S"
cancel "$A"
cancel "$B"
stamp "$A" 2026-06-01T00:00:00.000Z
stamp "$B" 2026-06-02T00:00:00.000Z
stamp "$S" 2026-06-03T00:00:00.000Z
# The name walk read A's start here: S's prefix and stamp, every earlier one cancelled.
check_chain "cancelled runs named like S, unlinked, are not S's chain" 2026-06-03T00:00:00.000Z "$S"
if needs_takeover "a run continuing another name reaches it, not its name neighbours"; then
    open elsewhere-run
    stamp elsewhere-run 2026-05-20T00:00:00.000Z
    S2=coordinate-demo-20260604T000000Z
    takeover "$S2" elsewhere-run
    stamp "$S2" 2026-06-04T00:00:00.000Z
    check_chain "a run continuing another name reaches it, not its name neighbours" 2026-05-20T00:00:00.000Z "$S2"
fi

echo "== a member with only a dispatched-by link =="
open head-run && open mid-run
carry mid-run head-run
cancel head-run
[ "$TAKEOVER_FLAGS" = 1 ] && takeover tail-run mid-run
stamp head-run 2026-07-01T00:00:00.000Z
stamp mid-run 2026-07-02T00:00:00.000Z
if needs_takeover "the relation, then the carried run's dispatched-by link"; then
    stamp tail-run 2026-07-03T00:00:00.000Z
    check_chain "the relation, then the carried run's dispatched-by link" 2026-07-01T00:00:00.000Z tail-run
fi
check_chain "a member with only a dispatched-by link reaches the run it carried" 2026-07-01T00:00:00.000Z mid-run
open rot-old --var SCOPE=discipline --var DISCIPLINE=ci-health
finish rot-old
open rot-new --var SCOPE=discipline --var DISCIPLINE=ci-health
carry rot-new rot-old
stamp rot-old 2026-07-10T00:00:00.000Z
stamp rot-new 2026-07-11T00:00:00.000Z
check_chain "a predecessor that ended at a terminal (a rotation) ends the chain" 2026-07-11T00:00:00.000Z rot-new
open parent-coord --var ROADMAP=docs/roadmaps/ROADMAP-other.md
open child-coord --var SCOPE=discipline --var DISCIPLINE=ci-health
carry child-coord parent-coord
cancel parent-coord
stamp parent-coord 2026-07-20T00:00:00.000Z
stamp child-coord 2026-07-21T00:00:00.000Z
check_chain "a cancelled dispatcher of another scope is not in the chain" 2026-07-21T00:00:00.000Z child-coord
open older-carry && open newer-carry && open both-links
carry both-links parent-coord
carry both-links older-carry
carry both-links newer-carry
cancel older-carry
cancel newer-carry
stamp older-carry 2026-07-22T00:00:00.000Z
stamp newer-carry 2026-07-23T00:00:00.000Z
stamp both-links 2026-07-24T00:00:00.000Z
check_chain "of several carried runs, the newest" 2026-07-23T00:00:00.000Z both-links

echo "== a member joined to the run it carried (coord/predecessor) =="
# coordinate-open.sh's join: chain/parent and coord/predecessor name the run
# it carried, and its one dispatched-by link is its route, another scope's
# run, which the walk doesn't follow.
open join-head && open join-mid
printf '%s' join-head | koto context add join-mid coord/predecessor
printf '%s' join-head | koto context add join-mid chain/parent
carry join-mid parent-coord
cancel join-head
stamp join-head 2026-07-25T00:00:00.000Z
stamp join-mid 2026-07-26T00:00:00.000Z
check_chain "a member joined by coord/predecessor reaches the run it carried, not its route" 2026-07-25T00:00:00.000Z join-mid

echo "== runs written before the relation, linked only by dispatched-by =="
L1=coordinate-legacy-20260801T000000Z L2=coordinate-legacy-20260802T000000Z L3=coordinate-legacy-20260803T000000Z
open "$L1" --var ROADMAP=docs/roadmaps/ROADMAP-legacy.md
open "$L2" --var ROADMAP=docs/roadmaps/ROADMAP-legacy.md
carry "$L2" "$L1"
cancel "$L1"
open "$L3" --var ROADMAP=docs/roadmaps/ROADMAP-legacy.md
carry "$L3" "$L2"
cancel "$L2"
stamp "$L1" 2026-08-01T00:00:00.000Z
stamp "$L2" 2026-08-02T00:00:00.000Z
stamp "$L3" 2026-08-03T00:00:00.000Z
# The name walk read the same starts: each earlier run of the prefix cancelled.
check_chain "a carried restart reaches the run it carried, as the name walk did" 2026-08-01T00:00:00.000Z "$L2"
check_chain "two restarts back, as the name walk did" 2026-08-01T00:00:00.000Z "$L3"

echo "== a takeover keeps the predecessor's chain start =="
open tk-a --var ROADMAP=docs/roadmaps/ROADMAP-tk.md
open tk-b --var ROADMAP=docs/roadmaps/ROADMAP-tk.md
carry tk-b tk-a
cancel tk-a
[ "$TAKEOVER_FLAGS" = 1 ] && takeover tk-new tk-b --var ROADMAP=docs/roadmaps/ROADMAP-tk.md
stamp tk-a 2026-09-01T00:00:00.000Z
stamp tk-b 2026-09-02T00:00:00.000Z
check_chain "the predecessor's chain start" 2026-09-01T00:00:00.000Z tk-b
if needs_takeover "a takeover's chain start is its predecessor's; the takeover's own run start is later; a carry made in the chain before the takeover stays disposed; a carry made before the chain start is open"; then
    stamp tk-new 2026-09-03T00:00:00.000Z
    CS=$(chain tk-new)
    show tk-new "$CS"
    eq "a takeover's chain start is its predecessor's" 2026-09-01T00:00:00.000Z "$CS"
    RS=$(bash "$CL" run-start --session tk-new)
    eq "the takeover's own run start is later" 2026-09-03T00:00:00.000Z "$RS"
    row() { jq -nc --arg d "$1" '{deferral: "x", reason: "r", raised: "2026-08-31T10:00Z", disposition: $d}' > "$T/row.json"; bash "$DC" --row-file "$T/row.json" --run-start "$RS" --chain-start "$CS"; }
    OUT=$(row 'carried 2026-09-01T12:00Z: tk-a carried it'); RC=$?
    printf '     deferral carried 2026-09-01T12:00Z -> %s\n' "$OUT"
    eq "a carry made in the chain before the takeover stays disposed" "0 disposed carried 2026-09-01T12:00Z" "$RC $OUT"
    OUT=$(row 'carried 2026-08-31T12:00Z: before the chain'); RC=$?
    printf '     deferral carried 2026-08-31T12:00Z -> %s\n' "$OUT"
    eq "a carry made before the chain start is open" "1 undisposed carried-before-chain-start" "$RC $OUT"
fi

echo "== the relation comes from each member's local manifest =="
# A koto that records every continues listing to $T/listings, answers it with
# no keys when HIDE is set, answers LISTING_FOR's with LISTING when both are
# set (a key only the bucket holds), and sleeps DELAY seconds before it when
# DELAY is set, so a walk that still lists shows up in the count, one that
# needed the listing ends early, and one that lists every hop is as slow as
# on a remote store.
cat > "$T/koto-counting" <<'WRAPEOF'
#!/usr/bin/env bash
case " $* " in
    *" context list "*" --prefix koto/links/continues/ "*)
        printf '%s\n' "$3" >> "$COUNT_FILE"
        [ -z "${DELAY:-}" ] || sleep "$DELAY"
        [ "$3" != "${REFUSE_FOR:-}" ] || { echo "error: session '$3' was imported into another workspace" >&2; exit 1; }
        [ -z "${HIDE:-}" ] || { echo '[]'; exit 0; }
        [ -z "${LISTING:-}" ] || [ "$3" != "${LISTING_FOR:-}" ] || { printf '%s\n' "$LISTING"; exit 0; } ;;
esac
exec koto "$@"
WRAPEOF
chmod +x "$T/koto-counting"
counted() { : > "$T/listings"; KOTO_BIN="$T/koto-counting" COUNT_FILE="$T/listings" HIDE="${HIDE:-}" DELAY="${DELAY:-}" LISTING="${LISTING:-}" LISTING_FOR="${LISTING_FOR:-}" REFUSE_FOR="${REFUSE_FOR:-}" bash "$CL" chain-start --session "$1" 2>"$T/chain.err"; }
listed() { sort "$T/listings" | tr '\n' ' ' | sed 's/ $//'; } # the members whose continues relation was listed
manifest() { printf '%s/ctx/manifest.json' "$(koto session dir "$1")"; }
if needs_takeover "a link the manifest holds is followed with the listing hidden; a link the manifest no longer holds is not; a manifest that is missing, unreadable or shaped differently falls back to the listing; a bucket-only link is followed through the listing; the two-host race follows the local link; a 40-member chain lists only its root and finishes inside koto's limit"; then
    open lg-a && takeover lg-b lg-a
    stamp lg-a 2026-10-01T00:00:00.000Z
    stamp lg-b 2026-10-02T00:00:00.000Z
    GOT=$(HIDE=1 counted lg-b)
    show lg-b "$GOT"
    eq "a link the manifest holds is followed with the listing hidden" 2026-10-01T00:00:00.000Z "$GOT"
    eq "only the root's relation is listed" lg-a "$(listed)"

    # A take-back after a failed push removes the key from the store and
    # logs no context_removed, so the log still names the link.
    open rm-a && takeover rm-b rm-a
    stamp rm-a 2026-10-03T00:00:00.000Z
    stamp rm-b 2026-10-04T00:00:00.000Z
    M=$(manifest rm-b)
    jq 'del(.keys["koto/links/continues/rm-a"])' "$M" > "$M.new" && mv "$M.new" "$M"
    GOT=$(counted rm-b)
    show rm-b "$GOT"
    eq "a link the manifest no longer holds is not followed" 2026-10-04T00:00:00.000Z "$GOT"
    eq "a member with no link in its manifest is listed" rm-b "$(listed)"

    # Each manifest koto might not write falls back to the listing, here
    # answered as the store would, and reaches the same start.
    open fb-a && takeover fb-b fb-a
    stamp fb-a 2026-10-05T00:00:00.000Z
    stamp fb-b 2026-10-06T00:00:00.000Z
    M=$(manifest fb-b)
    cp "$M" "$T/fb-b.manifest"
    for shape in missing unreadable truncated empty other-field keys-array not-object entry-not-object two-documents; do
        cp "$T/fb-b.manifest" "$M" && chmod 644 "$M"
        case $shape in
            missing) rm -f "$M" ;;
            unreadable) chmod 000 "$M" ;;
            truncated) head -c 40 "$T/fb-b.manifest" > "$M" ;;
            other-field) jq '{entries: .keys}' "$T/fb-b.manifest" > "$M" ;;
            keys-array) jq '.keys |= keys' "$T/fb-b.manifest" > "$M" ;;
            not-object) echo '["koto/links/continues/fb-a"]' > "$M" ;;
            entry-not-object) jq '.keys["koto/links/continues/fb-a"] = "x"' "$T/fb-b.manifest" > "$M" ;;
            empty) : > "$M" ;;
            two-documents) { echo '{"keys": {}}'; cat "$T/fb-b.manifest"; } > "$M" ;;
        esac
        GOT=$(LISTING_FOR=fb-b LISTING='["koto/links/continues/fb-a"]' counted fb-b)
        show "fb-b ($shape manifest)" "$GOT"
        eq "a $shape manifest falls back to the listing" 2026-10-05T00:00:00.000Z "$GOT"
        eq "a $shape manifest lists that member and the root" "fb-a fb-b" "$(listed)"
    done
    # A manifest koto's own reader refuses is refused here too: the walk
    # goes to koto's listing, which refuses it, and exits as the listing
    # walk does.
    for shape in byte-order-mark duplicate-keys-field float-size lone-surrogate; do
        cp "$T/fb-b.manifest" "$M" && chmod 644 "$M"
        case $shape in
            byte-order-mark) { printf '\357\273\277'; cat "$T/fb-b.manifest"; } > "$M" ;;
            duplicate-keys-field) { printf '{"keys": {}, '; tail -c +2 "$T/fb-b.manifest"; } > "$M" ;;
            float-size) jq '.keys["koto/links/continues/fb-a"].size = 1.0' "$T/fb-b.manifest" > "$M" ;;
            lone-surrogate) jq '.keys["koto/links/continues/fb-a"].hash = "HASH"' "$T/fb-b.manifest" | sed 's/"HASH"/"\\ud800"/' > "$M" ;;
        esac
        GOT=$(counted fb-b); RC=$?
        show "fb-b ($shape manifest)" "$GOT"
        eq "a $shape manifest exits as koto's listing does" "2 " "$RC $GOT"
    done
    chmod 644 "$M" 2>/dev/null; cp "$T/fb-b.manifest" "$M"

    # A link only the bucket holds, on a member whose manifest names none.
    open ro-a && open ro-b
    stamp ro-a 2026-10-09T00:00:00.000Z
    stamp ro-b 2026-10-10T00:00:00.000Z
    GOT=$(LISTING_FOR=ro-b LISTING='["koto/links/continues/ro-a"]' counted ro-b)
    show ro-b "$GOT"
    eq "a bucket-only link is followed through the listing" 2026-10-09T00:00:00.000Z "$GOT"

    # The two-host race: the manifest names one predecessor while the bucket
    # alone holds a second that sorts first. koto refuses a second
    # predecessor, so only a race leaves this state; the walk follows the
    # local link where the listing's first key would be the other. Pinned so
    # a change to it shows.
    open rc-0 && open rc-a && takeover rc-b rc-a
    stamp rc-0 2026-10-11T00:00:00.000Z
    stamp rc-a 2026-10-12T00:00:00.000Z
    stamp rc-b 2026-10-13T00:00:00.000Z
    GOT=$(LISTING_FOR=rc-b LISTING='["koto/links/continues/rc-0","koto/links/continues/rc-a"]' counted rc-b)
    show rc-b "$GOT"
    eq "the two-host race follows the link the manifest holds" 2026-10-12T00:00:00.000Z "$GOT"
    eq "the two-host race lists only the root" rc-a "$(listed)"

    # A member imported into another workspace: koto's listing refuses it,
    # which only the bucket can tell, and the listing walk exits 2. The local
    # manifest still names the predecessor it had before the import, so this
    # walk follows it. Pinned, at the walk's start and mid-chain, so a change
    # to it shows.
    open mg-a && takeover mg-b mg-a && takeover mg-c mg-b
    stamp mg-a 2026-10-14T00:00:00.000Z
    stamp mg-b 2026-10-15T00:00:00.000Z
    stamp mg-c 2026-10-16T00:00:00.000Z
    GOT=$(REFUSE_FOR=mg-c counted mg-c); RC=$?
    show "mg-c (its listing refused)" "$GOT"
    eq "an imported start follows the predecessor its manifest names" "0 2026-10-14T00:00:00.000Z" "$RC $GOT"
    eq "an imported start is never listed" mg-a "$(listed)"
    GOT=$(REFUSE_FOR=mg-b counted mg-c); RC=$?
    show "mg-c (mg-b's listing refused)" "$GOT"
    eq "an imported member mid-chain is walked through" "0 2026-10-14T00:00:00.000Z" "$RC $GOT"
    eq "an imported member mid-chain is never listed" mg-a "$(listed)"

    open lc-0
    i=1
    while [ "$i" -lt 40 ]; do takeover "lc-$i" "lc-$((i - 1))" || break; i=$((i + 1)); done
    stamp lc-0 2026-10-07T00:00:00.000Z
    stamp lc-39 2026-10-08T00:00:00.000Z
    GOT=$(counted lc-39)
    show lc-39 "$GOT"
    eq "a 40-member chain reaches its first member" 2026-10-07T00:00:00.000Z "$GOT"
    eq "a 40-member chain lists only its root" lc-0 "$(listed)"
    # 0.75 s a listing, the cost on a remote store: a walk that listed every
    # hop would take 30 s here, koto's whole action limit.
    BEGAN=$SECONDS
    GOT=$(DELAY=0.75 counted lc-39)
    TOOK=$((SECONDS - BEGAN))
    printf '     chain-start lc-39 with 0.75 s listings -> %s in %s s\n' "$GOT" "$TOOK"
    if [ "$GOT" = 2026-10-07T00:00:00.000Z ] && [ "$TOOK" -lt 30 ]; then
        pass "a 40-member chain on 0.75 s listings finishes inside koto's limit"
    else
        fail "a 40-member chain on 0.75 s listings finishes inside koto's limit" "took ${TOOK} s and returned [$GOT]; a koto action running it would have timed out after 30 seconds"
    fi
fi

echo "== a bounded walk: --back-to, --deadline and --from (shirabe#1548) =="
# A five-run chain of takeovers, a day apart: bw-0 on 2026-11-01 to bw-4 on
# 2026-11-05. The fourth run's name, bw_3.c, holds a `_` and a `.`, as koto
# lets a session name hold, so the resume loop below hands back a cursor whose
# member and seen list hold one. koto refuses a name that starts with a digit,
# so a cursor naming one is refused below.
if needs_takeover "--back-to stops early and at zero hops; --deadline 0 and --from resume hop by hop to the unbounded walk's start, through a member named with an underscore and a dot; the earliest start met is held across resumes; the cycle and 1024-run rules across resumes; a bad cursor is refused; no flag changes nothing"; then
    open bw-0 && takeover bw-1 bw-0 && takeover bw-2 bw-1 && takeover bw_3.c bw-2 && takeover bw-4 bw_3.c
    i=0
    for m in bw-0 bw-1 bw-2 bw_3.c bw-4; do stamp "$m" "2026-11-0$((i + 1))T00:00:00.000Z"; i=$((i + 1)); done
    walk() { bash "$CL" chain-start --session "$@" 2>"$T/chain.err"; }

    OUT=$(walk bw-4); RC=$?
    eq "with no flag, the walk prints the first run's start alone, as before" "0|2026-11-01T00:00:00.000Z|1|" \
        "$RC|$OUT|$(walk bw-4 | wc -l | tr -d ' ')|$(cat "$T/chain.err")"

    OUT=$(walk bw-4 --back-to 2026-11-03T12:00Z); RC=$?
    eq "--back-to stops at the first run that started at or before its minute" "0 2026-11-03T00:00:00.000Z" "$RC $OUT"
    OUT=$(walk bw-4 --back-to 2026-11-03T00:00:59.999Z); RC=$?
    eq "  ... a start in the same minute is at it" "0 2026-11-03T00:00:00.000Z" "$RC $OUT"
    OUT=$(walk bw-4 --back-to 2026-11-05T00:00Z); RC=$?
    eq "--back-to at S's own start's minute makes no hop" "0 2026-11-05T00:00:00.000Z" "$RC $OUT"
    OUT=$(walk bw-4 --back-to 2026-10-01T00:00Z); RC=$?
    eq "--back-to before the whole chain walks all of it" "0 2026-11-01T00:00:00.000Z" "$RC $OUT"

    # One hop a call: each call prints a cursor the next resumes from, until
    # the call that finds no run before the one it holds.
    CURS=()
    OUT=$(walk bw-4 --deadline 0); RC=$?
    n=1
    while [ "$RC" = 3 ] && [ "$n" -lt 10 ]; do
        CURS+=("${OUT#partial }")
        OUT=$(walk bw-4 --deadline 0 --from "${OUT#partial }"); RC=$?
        n=$((n + 1))
    done
    eq "--deadline 0 and --from walk hop by hop to the unbounded walk's start" "0 2026-11-01T00:00:00.000Z" "$RC $OUT"
    eq "  ... one hop a call, four calls stopped and a fifth that ends" "5 1 2 3 4" "$n $(for c in "${CURS[@]}"; do printf '%s ' "${c%% *}"; done | sed 's/ $//')"
    eq "  ... the first cursor naming the member it reached, underscore and dot and all" \
        "1 2026-11-04T00:00:00.000Z 2026-11-04T00:00:00.000Z bw_3.c bw-4 bw_3.c" "${CURS[0]}"
    eq "  ... the cursor naming the hops, the start, the earliest start, the member and the runs seen" \
        "2 2026-11-03T00:00:00.000Z 2026-11-03T00:00:00.000Z bw-2 bw-4 bw_3.c bw-2" "${CURS[1]}"
    OUT=$(walk bw-4 --deadline 0 --back-to 2026-11-03T00:00Z --from "${CURS[0]}"); RC=$?
    eq "--back-to holds on a resumed walk, ending it before the deadline is asked" "0 2026-11-03T00:00:00.000Z" "$RC $OUT"
    OUT=$(walk bw-4 --back-to 2026-11-03T00:00Z --from "${CURS[1]}"); RC=$?
    eq "  ... and a resume already at its bound makes no hop" "0 2026-11-03T00:00:00.000Z" "$RC $OUT"
    # The seen list carries across a resume: bw-2's predecessor bw-1 is in it.
    OUT=$(walk bw-4 --from "2 2026-11-03T00:00:00.000Z 2026-11-03T00:00:00.000Z bw-2 bw-4 bw-1 bw-2"); RC=$?
    eq "a run the resumed walk has seen ends it, as in one call" "0 2026-11-03T00:00:00.000Z" "$RC $OUT"
    LIST=bw-4 i=1
    while [ "$i" -lt 1024 ]; do LIST="$LIST x$i"; i=$((i + 1)); done
    OUT=$(walk bw-4 --from "1024 2026-11-02T00:00:00.000Z 2026-11-02T00:00:00.000Z bw-1 $LIST bw-1"); RC=$?
    eq "a resumed walk at 1024 runs stops there, short of bw-0" "0 2026-11-02T00:00:00.000Z" "$RC $OUT"

    # Each refusal names the rule the cursor breaks: "<rule>|<session>|<cursor>".
    C=2026-11-03T00:00:00.000Z
    for bad in "a seen list not starting at the session walked|bw_3.c|${CURS[1]}" \
               "a hop count over 1024|bw-4|1025 $C $C bw-2 bw-4 bw_3.c bw-2" \
               "a hop count that isn't the seen list's length|bw-4|3 $C $C bw-2 bw-4 bw_3.c bw-2" \
               "a member that isn't the last run seen|bw-4|2 $C $C bw_3.c bw-4 bw_3.c bw-2" \
               "a hop count with a leading zero|bw-4|02 $C $C bw-2 bw-4 bw_3.c bw-2" \
               "a run seen twice|bw-4|2 $C $C bw-2 bw-4 bw-2 bw-2" \
               "a start that isn't a time|bw-4|2 yesterday $C bw-2 bw-4 bw_3.c bw-2" \
               "an earliest start that isn't a time|bw-4|2 $C yesterday bw-2 bw-4 bw_3.c bw-2" \
               "a trailing space|bw-4|2 $C $C bw-2 bw-4 bw_3.c bw-2 " \
               "a name koto can't hold|bw-4|2 $C $C bw-2 bw-4 b\$w bw-2" \
               "a name starting with a dot|bw-4|2 $C $C bw-2 bw-4 .bw3 bw-2" \
               "a name starting with a digit, which koto refuses|bw-4|2 $C $C bw-2 bw-4 3bw bw-2" \
               "a start that isn't the member's own created_at|bw-4|2 2026-11-04T00:00:00.000Z 2026-11-04T00:00:00.000Z bw-2 bw-4 bw_3.c bw-2" \
               "an earliest start after the start|bw-4|2 $C 2026-11-04T00:00:00.000Z bw-2 bw-4 bw_3.c bw-2" \
               "no hop made and an earliest start other than the start|bw-4|0 2026-11-05T00:00:00.000Z 2026-11-04T00:00:00.000Z bw-4 bw-4"; do
        rule=${bad%%|*} rest=${bad#*|}
        walk "${rest%%|*}" --from "${rest#*|}" > /dev/null; RC=$?
        eq "a cursor with $rule is refused" 64 "$RC"
    done
    walk bw-4 --back-to yesterday > /dev/null; eq "a --back-to that isn't a time is refused" 64 $?
    walk bw-4 --deadline -1 > /dev/null; eq "a --deadline that isn't a whole number is refused" 64 $?

    # A clock that ran back: sk-1 started before sk-0, the run it took over.
    # The bounded walk holds the earliest start it met, 11-08, not the last,
    # sk-0's 11-10, which the unbounded walk still prints, and it holds it
    # across a resume.
    open sk-0 && takeover sk-1 sk-0 && takeover sk-2 sk-1
    stamp sk-0 2026-11-10T00:00:00.000Z
    stamp sk-1 2026-11-08T00:00:00.000Z
    stamp sk-2 2026-11-12T00:00:00.000Z
    OUT=$(walk sk-2); RC=$?
    eq "with no flag, a chain whose clock ran back prints its last run's start, as before" "0 2026-11-10T00:00:00.000Z" "$RC $OUT"
    OUT=$(walk sk-2 --back-to 2026-11-07T00:00Z); RC=$?
    eq "--back-to prints the earliest start the walk met" "0 2026-11-08T00:00:00.000Z" "$RC $OUT"
    OUT=$(walk sk-2 --back-to 2026-11-09T00:00Z); RC=$?
    eq "  ... and stops at it once that is at or before the bound" "0 2026-11-08T00:00:00.000Z" "$RC $OUT"
    OUT=$(walk sk-2 --back-to 2026-11-07T00:00Z --deadline 0); RC=$?
    OUT=$(walk sk-2 --back-to 2026-11-07T00:00Z --deadline 0 --from "${OUT#partial }"); RC=$?
    eq "  ... the cursor keeping it past a later start" \
        "3 2 2026-11-10T00:00:00.000Z 2026-11-08T00:00:00.000Z sk-0 sk-2 sk-1 sk-0" "$RC ${OUT#partial }"
    OUT=$(walk sk-2 --back-to 2026-11-07T00:00Z --from "${OUT#partial }"); RC=$?
    eq "  ... and the resume printing it" "0 2026-11-08T00:00:00.000Z" "$RC $OUT"
fi

echo "== chain-start --id: the first run's header session_id =="
# --id prints the header session_id of the run the walk ends at in place of
# its created_at; the walk is the same, and the other flags work with it.
sid() { head -1 "$(koto session dir "$1")/koto-$1.state.jsonl" | jq -r '.session_id // empty'; }
idwalk() { bash "$CL" chain-start --session "$@" --id 2>"$T/chain.err"; }
HEAD_ID=$(sid head-run)
[ -n "$HEAD_ID" ] && pass "koto writes a session_id in the run's header" || fail "koto writes a session_id in the run's header" "head-run's header has none"
OUT=$(idwalk mid-run); RC=$?
eq "--id from a carried restart prints the carried run's header session_id" "0 $HEAD_ID" "$RC $OUT"
OUT=$(idwalk mid-run --back-to 2026-06-01T00:00Z); RC=$?
eq "  ... and with --back-to before the chain, the same" "0 $HEAD_ID" "$RC $OUT"
OUT=$(idwalk rot-new); RC=$?
eq "--id from a run that is its own chain start prints its own header session_id" "0 $(sid rot-new)" "$RC $OUT"
if needs_takeover "--id from a successor prints the first run's header session_id, and from the first run its own"; then
    open id-a && takeover id-b id-a
    stamp id-a 2026-12-01T00:00:00.000Z
    stamp id-b 2026-12-02T00:00:00.000Z
    A_SID=$(sid id-a)
    [ -n "$A_SID" ] && [ "$A_SID" != "$(sid id-b)" ] && pass "the two runs carry distinct header session_ids" \
        || fail "the two runs carry distinct header session_ids" "[$A_SID] [$(sid id-b)]"
    OUT=$(idwalk id-b); RC=$?
    eq "--id from the successor prints the first run's header session_id" "0 $A_SID" "$RC $OUT"
    OUT=$(idwalk id-a); RC=$?
    eq "--id from the first run prints its own" "0 $A_SID" "$RC $OUT"
    OUT=$(bash "$CL" chain-start --session id-b 2>"$T/chain.err"); RC=$?
    eq "without --id the walk still prints the first run's created_at" "0 2026-12-01T00:00:00.000Z" "$RC $OUT"
fi

echo "== reads that fail =="
bash "$CL" chain-start --session no-such-run >/dev/null 2>&1; eq "an unreadable S exits 2" 2 $?

echo
if [ "$TAKEOVER_LEFT_OUT" -gt 0 ]; then
    echo "coord-log chain: $PASS passed, $FAIL failed, $TAKEOVER_LEFT_OUT blocks left out (this koto has no init --supersede: no takeover ran)"
else
    echo "coord-log chain: $PASS passed, $FAIL failed"
fi
[ "$FAIL" -eq 0 ]
