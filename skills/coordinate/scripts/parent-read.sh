#!/usr/bin/env bash
# parent-read.sh -- who is this coordinator's parent, and at what address
# does its word arrive?
#
# Usage:
#   parent-read.sh [--session S]
#   parent-read.sh --from-detail FILE
#
# The parent's address comes from niwa's check answer, never from a brief or
# a message: posture-read.sh --no-seal --detail asks `niwa authority check
# --json` behind its presence guard (niwa on PATH or in NIWA_BIN, a session
# id, an instance root), bounded by PARENT_READ_SECONDS (15), and this script
# reads the detail's grant_check. --from-detail FILE reads a detail
# posture-read.sh already wrote (the sealed coord/posture.json, say) and asks
# nothing. Nothing here reads GH_TOKEN or any other token, so the answer is
# the same under any account.
#
# It prints one JSON object:
#
#   source       `niwa` when a bound check answer decided it; `brief` when
#                niwa is absent, no session id or instance root was found,
#                the lookup failed, or the answer isn't bound: the parent is
#                then read from the brief and the reports-to row, as before
#   relation     `child` (a dispatched session), `parentless` (started with
#                `niwa dispatch --no-parent`: the answer has a `launcher`
#                object), `none` (niwa answered not-dispatched) or `unknown`
#                (source brief)
#   address      the parent's session name, parent.session_name, when it is
#                a well-formed session name; else null. Only a message from
#                this address, or from a session the parent named in its
#                place (the record's parent-word `name` row), is the
#                parent's word. A parentless session has none: no session's
#                message is its parent's, its launcher's included
#   session_id, session_source
#                parent.session_id and parent.session_source, or null
#   launcher     a parentless session's launcher, {session_name, session_id}
#                as niwa gives them (each null when absent), else null
#   escalation   `parent` (the parent, or the reports-to row when source is
#                brief) or `person` (a parentless or not-dispatched session:
#                the person running the sessions is its parent and
#                escalation target)
#   report_to    the seat reports, questions and direction that isn't the
#                parent's go to: `parent <address>`, `the parent (no
#                recorded address)`, `the person running the sessions`, or
#                null for source brief (the reports-to row decides, as
#                before)
#   parent_line  the start report's Parent line, one line of plain text
#
# Exit codes: 0 printed; 2 the detail couldn't be read; 64 usage.
set -uo pipefail

PROG=parent-read
HERE=$(cd "$(dirname "$0")" && pwd)
SESSION= FROM=
usage() { sed -n '/^# Usage:/,/^# The parent/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//' >&2; exit 64; }
while [ $# -gt 0 ]; do
    case "$1" in
        --session) [ $# -ge 2 ] || usage; SESSION=$2; shift 2 ;;
        --from-detail) [ $# -ge 2 ] && [ -n "$2" ] || usage; FROM=$2; shift 2 ;;
        *) usage ;;
    esac
done
[ -z "$SESSION" ] || [ -z "$FROM" ] || usage
[ -z "$SESSION" ] || [[ $SESSION =~ ^[A-Za-z0-9][A-Za-z0-9+_.-]{0,255}$ ]] || usage
die2() { echo "$PROG: $*" >&2; exit 2; }

T=$(mktemp -d "${TMPDIR:-/tmp}/parent-read.XXXXXX") || die2 "cannot make a temporary directory"
trap 'rm -rf "$T"' EXIT

if [ -n "$FROM" ]; then
    [ -f "$FROM" ] && [ -r "$FROM" ] || die2 "cannot read $FROM"
    cp "$FROM" "$T/detail.json" || die2 "cannot read $FROM"
else
    # shellcheck source=dispatch-common.sh
    . "$HERE/dispatch-common.sh" || die2 "cannot load dispatch-common.sh"
    # The session isn't passed on: the parent is in the check answer, and the
    # record's narrowing rows aren't needed for it.
    if ! dc_with_deadline "${PARENT_READ_SECONDS:-15}" dc_tree bash "$HERE/posture-read.sh" --no-seal --detail "$T/detail.json" \
            < /dev/null > /dev/null 2> "$T/read.err" || ! [ -s "$T/detail.json" ]; then
        echo '{"grant_check": {"lookup": "failed", "why": "the posture read failed or ran past its bound"}}' > "$T/detail.json"
    fi
fi

jq -c -L "$HERE" 'include "state-schema";
    (.grant_check // {} | if type == "object" then . else {} end) as $g
    | def name_ok: type == "string" and test(re_session_addr);
      def plain: tostring | gsub("[[:cntrl:]\"]"; " ") | .[0:128];
      def src_ok: type == "string" and test("^[a-z][a-z-]{0,31}$");
    if $g.lookup != "answered" or ($g.state != "bound" and $g.state != "not-dispatched") then
      {source: "brief", relation: "unknown", address: null, session_id: null, session_source: null, launcher: null,
       escalation: "parent", report_to: null,
       parent_line: ("read from the brief and the reports-to row (no niwa answer: "
         + (($g.note // $g.why // "no grant lookup") | plain) + ")")}
    elif $g.state == "not-dispatched" then
      {source: "niwa", relation: "none", address: null, session_id: null, session_source: null, launcher: null,
       escalation: "person", report_to: "the person running the sessions",
       parent_line: "none -- the person running the sessions (niwa records no dispatch for this session)"}
    elif ($g.launcher | type) == "object" then
      ($g.launcher) as $l
      | {session_name: (if ($l.session_name | name_ok) then $l.session_name else null end),
         session_id: (if ($l.session_id | name_ok) then $l.session_id else null end)} as $who
      | {source: "niwa", relation: "parentless", address: null, session_id: null, session_source: null, launcher: $who,
         escalation: "person", report_to: "the person running the sessions",
         parent_line: ("none -- the person running the sessions (started with no parent by "
           + (if $who.session_name != null then "\"\($who.session_name)\""
              elif $who.session_id != null then "session \($who.session_id)"
              else "an unrecorded session" end)
           + ", which gives this session no direction)")}
    else
      ($g.parent | if type == "object" then . else {} end) as $p
      | (if ($p.session_name | name_ok) then $p.session_name else null end) as $a
      | (if ($p.session_id | name_ok) then $p.session_id else null end) as $sid
      | (if ($p.session_source | src_ok) then $p.session_source else null end) as $ss
      | {source: "niwa", relation: "child", address: $a, session_id: $sid, session_source: $ss, launcher: null,
         escalation: "parent",
         report_to: (if $a != null then "parent \($a)" else "the parent (no recorded address)" end),
         parent_line: (if $a != null then
                         "\"\($a)\"" + (if $sid != null then " (session \($sid), link \($ss // "unknown"))" else "" end)
                       elif $sid != null then
                         "session \($sid) (link \($ss // "unknown")), no address recorded: no message is taken as the parent'"'"'s word"
                       else "no address recorded: no message is taken as the parent'"'"'s word" end)}
    end' "$T/detail.json" 2> "$T/jq.err" || die2 "the detail isn't JSON: $(head -c 200 "$T/jq.err" | tr '\n' ' ')"
