#!/usr/bin/env bash
# dispatch-link.sh -- record which session dispatched a session, through
# koto's link verb, and say so when koto won't record it.
#
# Sourced by scripts/skill-session.sh (`adopt`, and `open --dispatched-by`),
# skills/work-on/scripts/work-on-open.sh (`--dispatched-by`) and /coordinate's
# coordinate-open.sh and link-dispatcher.sh, so the openers that link a session
# to its dispatcher retry, warn and record the same way. koto keeps a session
# while anything in its hierarchy is alive (`koto session hierarchy <name>`
# shows why), and a dispatched-by link is what joins a dispatched session to
# the session that dispatched it.
#
# dl_valid_dispatcher <name>
#   exit 0 when <name> can be a dispatcher: koto's session-name rule
#   (^[A-Za-z0-9][A-Za-z0-9._-]*$) and at most 200 bytes, so the link key
#   koto/links/dispatched-by/<name> stays inside koto's key length cap. The
#   caller refuses anything else before any koto call.
#
# dl_look <koto> <name> [start|join|link]
#   asks koto, once, whether this machine knows the session a caller was given
#   as a dispatcher, before the caller opens or links anything. koto links a
#   run to any name, known or not, and a run linked to a name koto can't find
#   can't pass its questions up to the session that dispatched it. The call is
#   dl_status's: `<koto> status <name>` on the local store, which never asks
#   the bucket, so it changes nothing about another session's run. Not found
#   therefore means not known on this machine, never that the run has ended or
#   doesn't exist. Sets DL_SAID, empty or one line for the caller to print on
#   stderr after its own prefix, and returns:
#     0, DL_SAID empty  koto finds <name>.
#     0, DL_SAID set    a notice: the caller goes on. Either koto finds no
#                       <name> here and it has the form of a coordinator's run
#                       (coordinate-<scope>-<time>, which another machine may
#                       hold) or starts with anchor- (an anchor may be opened
#                       later), or koto's answer doesn't settle it: any answer
#                       other than its plain not-found, a not-found with
#                       anything beside it included. That notice carries
#                       koto's own words and never says the session is
#                       missing.
#     1                 koto plainly finds no <name> here, and it has neither
#                       form. DL_SAID is the refusal; the caller stops there.
#   The last argument picks the words for what the caller does with the name:
#   start (the default) opens a session and links it, join opens a run that
#   continues <name>, link only links a session that is open already. The
#   caller has checked the name's form and that koto is there; without jq the
#   answer can't be read, which is a notice.
#
# dl_link <koto> <session> <dispatcher>
#   runs `<koto> session link <session> --dispatched-by <dispatcher>` and, when
#   it fails, runs it once more. On success it removes an earlier failure's
#   record of this dispatcher from <session> (DL_WARNING_KEY) and returns 0,
#   printing nothing. When both attempts fail it prints, on stdout,
#     warning=link-failed dispatched_by=<dispatcher>
#   writes the key DL_WARNING_KEY into <session> as the two lines
#     warning=link-failed
#     dispatched_by=<dispatcher>
#   says what happened on stderr, and returns 1. A failed link never stops the
#   caller: the session is open and usable, it is just not joined to its
#   dispatcher's hierarchy. A key that can't be written is said on stderr too.
#   A session linked to two dispatchers (a carried /coordinate run, joined to
#   the run it carried and to the run that dispatched it) keeps one
#   dispatched_by line per dispatcher whose link failed, under the one
#   warning line: a failure adds its line, a success removes only its own,
#   and the key goes when no line is left. A key that can't be read is taken
#   as holding no other dispatcher.
#
# Requires: bash 3.2+, and jq for dl_look. No eval, no associative arrays, no namerefs.

DL_WARNING_KEY="session/link-warning"
DL_RE_NAME='^[A-Za-z0-9][A-Za-z0-9._-]*$'
DL_RE_COORDINATOR='^coordinate-.+-[0-9]{8}T[0-9]{6}Z$'
DL_SAID=""

dl_valid_dispatcher() {
    [ "${#1}" -le 200 ] || return 1
    [[ "$1" =~ $DL_RE_NAME ]]
}

# dl_status <koto> <name>: the one koto call dl_look makes. The setting is for
# this call alone: the link, and everything else a caller runs, keeps the
# backend the caller had.
dl_status() { KOTO_SESSION_BACKEND=local "$1" status "$2" 2>&1 </dev/null; }

# dl_answer <name> <exit code>: what a failed dl_status said, on stdin. Prints
# none or unknown, and for unknown a second line, koto's words for it.
dl_answer() {
    jq -Rrn --arg n "$1" --arg rc "$2" '
        [inputs | select(test("[^[:space:]]"))] as $lines
        | ($lines | map(fromjson? | objects) | last // {}) as $o
        | ($lines | map(select([fromjson? | objects] == []))) as $rest
        | (($o.error | strings) // "") as $error
        | ("workflow \u0027\($n)\u0027 not found") as $absent
        | if $rc == "2" and $o.code == null and $error == $absent and $rest == [] then "none"
          else "unknown",
              ((if $error == "" or $error == $absent then $rest[0] else $error end)
               // "koto status exited \($rc)"
               | gsub("[[:cntrl:]]+"; " ") | .[:300])
          end' 2>/dev/null
}

dl_look() {
    local koto="$1" name="$2" use="${3:-start}" out rc=0 answer why goes instead nothing
    DL_SAID=""
    out=$(dl_status "$koto" "$name") || rc=$?
    [ "$rc" -ne 0 ] || return 0
    answer=$(printf '%s\n' "$out" | dl_answer "$name" "$rc") || answer=""
    goes="The start goes on and the link is written"
    instead="or leave the option out: koto then records the dispatcher itself when it knows it"
    nothing="Nothing was opened or linked"
    case "$use" in
        join) goes="The start goes on and the run is joined to it" ;;
        link) goes="The link is written"
              instead="or don't run this script: koto records the dispatcher itself when it knows it"
              nothing="Nothing was linked" ;;
    esac
    if [ "$answer" != none ]; then
        why="its answer (exit $rc) can't be read"
        case "$answer" in unknown$'\n'*) why=${answer#*$'\n'} ;; esac
        DL_SAID="koto couldn't say whether it holds $name: $why. $goes unchecked."
        return 0
    fi
    if [[ "$name" =~ $DL_RE_COORDINATOR ]]; then
        DL_SAID="koto finds no coordinator run named $name here; it may be on another machine. $goes. To check the name, run \`koto status $name\` where that coordinator runs. If the name is wrong, questions this session passes up won't reach its dispatcher."
        return 0
    fi
    case "$name" in
        anchor-*)
            DL_SAID="koto finds no anchor named $name here. $goes; it works once that anchor is opened."
            return 0 ;;
    esac
    DL_SAID="--dispatched-by takes the name of a koto session, not of a Claude session, and koto finds no session named $name on this machine. Give the dispatcher's koto session (a coordinator's is its run, coordinate-<scope>-<time>), $instead. $nothing."
    return 1
}

# dl_others <koto> <session> <dispatcher>: the dispatched_by lines the
# session's warning key holds for every other dispatcher, one per line.
dl_others() {
    "$1" context get "$2" "$DL_WARNING_KEY" 2>/dev/null </dev/null \
        | grep '^dispatched_by=' | grep -vxF "dispatched_by=$3"
    return 0
}

dl_link() {
    local koto="$1" s="$2" d="$3" others
    if "$koto" session link "$s" --dispatched-by "$d" >/dev/null 2>&1 \
        || "$koto" session link "$s" --dispatched-by "$d" >/dev/null 2>&1; then
        others=$(dl_others "$koto" "$s" "$d")
        if [ -z "$others" ]; then
            "$koto" context remove "$s" "$DL_WARNING_KEY" >/dev/null 2>&1
        else
            printf 'warning=link-failed\n%s\n' "$others" | "$koto" context add "$s" "$DL_WARNING_KEY" >/dev/null 2>&1
        fi
        return 0
    fi
    printf 'warning=link-failed dispatched_by=%s\n' "$d"
    printf 'dispatch-link: koto did not record that %s dispatched %s (two attempts); %s is open but outside %s'"'"'s hierarchy, so koto may reclaim it on its own schedule\n' \
        "$d" "$s" "$s" "$d" >&2
    others=$(dl_others "$koto" "$s" "$d")
    if ! printf 'warning=link-failed\n%s%sdispatched_by=%s\n' "$others" "${others:+$'\n'}" "$d" \
        | "$koto" context add "$s" "$DL_WARNING_KEY" >/dev/null 2>&1; then
        printf 'dispatch-link: could not record the failed link in %s as %s either\n' "$s" "$DL_WARNING_KEY" >&2
    fi
    return 1
}
