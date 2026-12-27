#!/usr/bin/env bash
# parent-read.sh -- who is this coordinator's parent, and at what address
# does its word arrive?
#
# Usage:
#   parent-read.sh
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
#   source       `niwa` when a check answer decided it; `brief` when niwa is
#                absent, no session id or instance root was found, the lookup
#                failed, or the answer is neither bound nor not-dispatched:
#                the parent is then read from the brief and the reports-to
#                row, as before
#   relation     `child` (the answer has a `parent`), `none` (it has none:
#                the session was started with no parent, or niwa answered
#                not-dispatched) or `unknown` (source brief)
#   address      the parent's session name, parent.session_name, when it is
#                a well-formed session name, an unverified link's included;
#                else null. Only a message from this address, or from a
#                session named in the parent's place (the record's
#                parent-word `name` row), is the parent's word
#   escalation   `parent`, or `person` with no parent: the person running the
#                sessions then directs this session and gets its reports
#   report_to    whom niwa's answer gives for direction that isn't the
#                parent's and for gate refusals: `parent <address>`, `the
#                person running the sessions`, or null when niwa names nobody
#                to send to (source brief, an unverified link, no address).
#                report-item.sh sends them to the reports-to row's seat, when
#                the record has one, rather than to a parent or null
#   parent_line  the start report's Parent line, one line of plain text
#
# Exit codes: 0 printed; 2 the detail couldn't be read; 64 usage.
set -uo pipefail

PROG=parent-read
HERE=$(cd "$(dirname "$0")" && pwd)
FROM=
usage() { sed -n '/^# Usage:/,/^# The parent/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//' >&2; exit 64; }
while [ $# -gt 0 ]; do
    case "$1" in
        --from-detail) [ $# -ge 2 ] && [ -n "$2" ] || usage; FROM=$2; shift 2 ;;
        *) usage ;;
    esac
done
die2() { echo "$PROG: $*" >&2; exit 2; }

T=$(mktemp -d "${TMPDIR:-/tmp}/parent-read.XXXXXX") || die2 "cannot make a temporary directory"
trap 'rm -rf "$T"' EXIT

if [ -n "$FROM" ]; then
    [ -f "$FROM" ] && [ -r "$FROM" ] || die2 "cannot read $FROM"
    cp "$FROM" "$T/detail.json" || die2 "cannot read $FROM"
else
    # shellcheck source=dispatch-common.sh
    . "$HERE/dispatch-common.sh" || die2 "cannot load dispatch-common.sh"
    # No session is passed to the posture read: the parent is in the check
    # answer, and the record's narrowing rows aren't needed for it.
    if ! dc_with_deadline "${PARENT_READ_SECONDS:-15}" dc_tree bash "$HERE/posture-read.sh" --no-seal --detail "$T/detail.json" \
            < /dev/null > /dev/null 2> "$T/read.err" || ! [ -s "$T/detail.json" ]; then
        echo '{"grant_check": {"lookup": "failed", "why": "the posture read failed or ran past its bound"}}' > "$T/detail.json"
    fi
fi

jq -c -L "$HERE" 'include "state-schema";
    (.grant_check // {} | if type == "object" then . else {} end) as $g
    | def name_ok: type == "string" and test(re_session_addr);
      def plain: tostring | gsub("[[:cntrl:]\"]"; " ") | .[0:128];
      "no address recorded: no message is taken as the parent'"'"'s word" as $nobody
      | "the person running the sessions" as $person
    | if $g.lookup != "answered" or ($g.state != "bound" and $g.state != "not-dispatched") then
      {source: "brief", relation: "unknown", address: null, escalation: "parent", report_to: null,
       parent_line: ("read from the brief and the reports-to row (no niwa answer: "
         + (($g.note // $g.why // "no grant lookup") | plain) + ")")}
    elif $g.state == "not-dispatched" then
      {source: "niwa", relation: "none", address: null, escalation: "person", report_to: $person,
       parent_line: "none -- \($person) (niwa records no dispatch for this session); \($nobody)"}
    elif ($g.parent | type) != "object" then
      {source: "niwa", relation: "none", address: null, escalation: "person", report_to: $person,
       parent_line: "none -- \($person) directs this session and gets its reports; \($nobody)"}
    else
      $g.parent as $p
      | (if ($p.session_name | name_ok) then $p.session_name else null end) as $a
      | (if $p.session_id == null then null
         else "session \($p.session_id | plain)" end) as $sid
      | ("link \($p.session_source // "unknown" | plain)") as $link
      | {source: "niwa", relation: "child", address: $a, escalation: "parent",
         report_to: (if $a != null and $p.session_source != "unverified" then "parent \($a)" else null end),
         parent_line: (if $a != null then "\"\($a)\"" + (if $sid != null then " (\($sid), \($link))" else "" end)
                       elif $sid != null then "\($sid) (\($link)), \($nobody)"
                       else "an unrecorded session, \($nobody)" end)}
    end' "$T/detail.json" 2> "$T/jq.err" || die2 "the detail isn't JSON: $(head -c 200 "$T/jq.err" | tr '\n' ' ')"
