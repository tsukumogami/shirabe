#!/usr/bin/env bash
# leg-origin.sh -- did a leg result come from the worker this coordinator
# dispatched? (shirabe#2682)
#
# dispatch-worker.sh keeps the launched worker's harness id on the leg key
# legs/<request>/<leg> as harness_id (shirabe#2678). koto stamps the process
# that bound the leg (bound_by) and the one that wrote its result
# (promoted_by), and on a self-attached leg marks a result written by a
# process other than the binder (different_driver). This script compares the
# two and prints exactly one line on stdout, by first match:
#
#   origin=unchecked
#       no identity is kept for the worker (none was written, or the value
#       doesn't match DC_RE_HARNESS_ID), whatever koto stamped;
#   origin=not_confirmed reason=<reason>
#       stamp_missing     koto wrote no promoted_by (an older koto), or, on a
#                         self-attached leg, no bound_by;
#       stamp_unknown     a compared stamp's harness_id reads `unknown`;
#       id_differs        the kept id differs from promoted_by's, or, on a
#                         self-attached leg, from bound_by's;
#       different_driver  koto set different_driver on the leg;
#   origin=confirmed
#       otherwise.
#
# The kept id is the leg key's. The key of a leg opened by hand keeps none,
# and takes the id kept beside the holding of the topic the key names
# (state-holding.sh's `identity`; shirabe#3091), only while that holding is
# `dispatched` on this very leg, so another leg's id is never compared here.
# Such a key is told by its missing `templates`, which dispatch-worker.sh
# writes on every key it makes. A key it made without an id stays unchecked:
# --releg leaves the id out of a superseded leg's replacement on purpose, and
# the holding may still keep the replaced session's. A leg opened by hand has
# no such sign: when its worker's id never reached the holding, it is compared
# with the one the holding still keeps, which may be an earlier session's.
#
# On a leg bound on the worker's behalf (no `attach: self`) the binder is the
# coordinator, so bound_by is never compared there; only the promoter is.
#
# The status is attribution among processes run by the same user, not proof,
# and a mismatch has innocent causes (a worker resumed under a new harness
# id, a record moved by import). So the one sentence on stderr says "not
# confirmed as the delegate's" or "origin unchecked" and nothing stronger.
# Neither stdout nor stderr ever carries a harness id or a dispatch id.
#
# Usage:
#   leg-origin.sh <session> <request>:<leg> [--gate]
#
# Exit codes, without --gate:
#   0  one origin= line printed, whatever the status
#   2  koto or the leg key can't be read (no key, a key that isn't a JSON
#      object, a request koto doesn't hold or can't read, a leg the request
#      doesn't have), a hand-opened leg whose holding can't be read, or
#      malformed arguments. Never read as unchecked.
#
# With --gate (coordinate.md's wait_leg runs it this way, since koto gives a
# command gate only its exit code), the same line is printed and the status
# picks the exit code: 0 confirmed, 3 unchecked, 4 not_confirmed, 2 as above.
#
# Environment: KOTO, DC_RECORD_HOLDING (the record's script).
# Read-only. bash 3.2; needs jq.
set -uo pipefail

PROG=leg-origin
HERE=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=dispatch-common.sh
. "$HERE/dispatch-common.sh"

KOTO="${KOTO:-koto}"

usage() {
    printf 'usage: %s <session> <request>:<leg> [--gate]\n' "$PROG" >&2
    exit 2
}

GATE=0
ARGS=()
for a in "$@"; do
    case "$a" in
        --gate) GATE=1 ;;
        -*) usage ;;
        *) ARGS+=("$a") ;;
    esac
done
[ "${#ARGS[@]}" -eq 2 ] || usage
SESSION=${ARGS[0]}
RL=${ARGS[1]}
case "$RL" in *:*) ;; *) usage ;; esac
REQ=${RL%%:*}
LEG=${RL#*:}
[[ $SESSION =~ $DC_RE_SESSION ]] || { printf '%s: the session name is malformed\n' "$PROG" >&2; exit 2; }
[[ $REQ =~ $DC_RE_REQ ]] || { printf '%s: the request id is malformed\n' "$PROG" >&2; exit 2; }
[[ $LEG =~ $DC_RE_LEG ]] || { printf '%s: the leg name is malformed\n' "$PROG" >&2; exit 2; }

KEY=$(dc_leg_get "$SESSION" "$REQ" "$LEG")
case "$?" in
    0) ;;
    1) printf '%s: no leg key for %s:%s; its origin could not be read\n' "$PROG" "$REQ" "$LEG" >&2; exit 2 ;;
    *) printf '%s: the leg key for %s:%s could not be read\n' "$PROG" "$REQ" "$LEG" >&2; exit 2 ;;
esac
KEPT=$(dc_leg_field "$KEY" harness_id) || { printf '%s: the leg key for %s:%s could not be read\n' "$PROG" "$REQ" "$LEG" >&2; exit 2; }
[[ $KEPT =~ $DC_RE_HARNESS_ID ]] || KEPT=""

# holding_identity: for a hand-opened leg (no `templates` in its key), KEPT
# from the holding of the topic the key names, when it is dispatched on this
# leg and keeps a session id. 0 taken or nothing to take, 2 the key or the
# holding can't be read.
holding_identity() {
    local made topic row rp id
    made=$(jq -r 'has("templates")' <<<"$KEY") || return 2
    [ "$made" = false ] || return 0
    topic=$(jq -r '.topic // "" | strings' <<<"$KEY") || return 2
    [[ $topic =~ $DC_RE_TOPIC ]] || return 0
    row=$(dc_record_read "$SESSION" "$topic")
    case "$?" in
        0) ;;
        1) return 0 ;;
        *) return 2 ;;
    esac
    [ "$(jq -r '.dispatch_status // "" | strings' <<<"$row")" = dispatched ] || return 0
    rp=$(dc_rp_from_row "$(jq -r '.return_path // "" | strings' <<<"$row")")
    [ "$rp" = "$REQ:$LEG" ] || return 0
    id=$(jq -r '.identity | objects | .session_id // "" | strings' <<<"$row") || return 2
    [[ $id =~ $DC_RE_HARNESS_ID ]] && KEPT=$id
    return 0
}
if [ -z "$KEPT" ]; then
    holding_identity || { printf '%s: the leg key for %s:%s keeps no identity and the holding could not be read\n' "$PROG" "$REQ" "$LEG" >&2; exit 2; }
fi

VIEW=$("$KOTO" request get "$REQ" </dev/null) || { printf '%s: koto could not read request %s\n' "$PROG" "$REQ" >&2; exit 2; }
LV=$(jq -ce --arg l "$LEG" '(.request // .) | .legs[$l] // empty | select(type == "object")' <<<"$VIEW") \
    || { printf '%s: request %s has no readable leg %s\n' "$PROG" "$REQ" "$LEG" >&2; exit 2; }

# say <status line> <exit under --gate> <sentence>
say() {
    printf '%s\n' "$1"
    printf '%s: the result on %s:%s is %s\n' "$PROG" "$REQ" "$LEG" "$3" >&2
    [ "$GATE" -eq 1 ] && exit "$2"
    exit 0
}

if [ -z "$KEPT" ]; then
    say "origin=unchecked" 3 "origin unchecked: no launched worker's identity is kept that this leg's result can be compared with"
fi

# The compared stamps: promoted_by always, bound_by on a self-attached leg.
# Each reads as missing (no object, or one with no string harness_id),
# unknown, or its id.
REASON=$(jq -r --arg kept "$KEPT" '
    def id: if type == "object" and (.harness_id | type) == "string" and .harness_id != ""
            then .harness_id else null end;
    (.attach == "self") as $self
    | ([.promoted_by | id] + (if $self then [.bound_by | id] else [] end)) as $ids
    | if any($ids[]; . == null) then "stamp_missing"
      elif any($ids[]; . == "unknown") then "stamp_unknown"
      elif any($ids[]; . != $kept) then "id_differs"
      elif .different_driver == true then "different_driver"
      else "" end' <<<"$LV") || { printf '%s: request %s has no readable leg %s\n' "$PROG" "$REQ" "$LEG" >&2; exit 2; }

case "$REASON" in
    stamp_missing) say "origin=not_confirmed reason=stamp_missing" 4 "not confirmed as the delegate's: koto recorded no stamp to compare" ;;
    stamp_unknown) say "origin=not_confirmed reason=stamp_unknown" 4 "not confirmed as the delegate's: koto could not read the writing process" ;;
    id_differs) say "origin=not_confirmed reason=id_differs" 4 "not confirmed as the delegate's: it was written by a session other than the launched worker" ;;
    different_driver) say "origin=not_confirmed reason=different_driver" 4 "not confirmed as the delegate's: koto marks it written by a process other than the one that bound the leg" ;;
    '') say "origin=confirmed" 0 "confirmed as the delegate's" ;;
    *) printf '%s: unexpected comparison result\n' "$PROG" >&2; exit 2 ;;
esac
