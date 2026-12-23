#!/usr/bin/env bash
# check-pr-url.sh -- for /work-on: is the pr_url a run submitted with
# `pr_status: created` the pull request's exact URL?
# Part of the work-on skill
#
# pr_creation records the submitted pr_url, and the waits ci_monitor and
# hosted_record declare name the pull request by it. A program that reads such
# a wait needs the one form gh prints:
#
#   https://<host>/<owner>/<repo>/pull/<number>
#
# with nothing after the number. A bare number, owner/repo#n, a commit, an
# issue URL, or a URL with a trailing slash, /files, a query or a fragment
# would be recorded as it stands, and nothing could tell when the checks
# finished. So the created edges wait on this gate.
#
# Run by koto, never by the agent, as pr_creation's pr_url_exact gate. koto
# gives a gate no evidence, so the script reads the latest `created`
# submission of the current pr_creation visit from the session log, as
# probe.sh check does.
#
# The host may be any lowercase host, with a port when it has one: a pull
# request on GitHub Enterprise has the same form.
#
# Usage: check-pr-url.sh <session-log>
#
# Exit codes:
#   0  the exact URL; or no created submission in this visit yet, with the
#      ::koto-not-ready:: marker
#   1  anything else was submitted, or no pr_url; one ::koto-finding:: line,
#      rule id pr-url/not-exact. The value isn't echoed
#   2  could not decide: no readable log, no jq, or bad arguments
#
# Bash 3.2; needs jq.
set -uo pipefail

PROG=check-pr-url

[ $# -eq 1 ] && [ -n "$1" ] || { printf 'usage: %s.sh <session-log>\n' "$PROG" >&2; exit 2; }
LOG=$1
command -v jq >/dev/null || { printf '%s: jq is required\n' "$PROG" >&2; exit 2; }
[ -f "$LOG" ] && [ -r "$LOG" ] || { printf '%s: cannot read the session log\n' "$PROG" >&2; exit 2; }

# \A and \z anchor the whole value: jq's ^ and $ match at every line.
ANSWER=$(jq -r -s '
    (map(select((.type == "transitioned" or .type == "rewound")
                and (.payload.to // "") == "pr_creation") | .seq) | max) as $entry
    | if $entry == null then "none" else
        ([ .[] | select(.seq > $entry and .type == "evidence_submitted"
                        and (.payload.state // "") == "pr_creation"
                        and (.payload.fields.pr_status // "") == "created") ] | last) as $sub
        | if $sub == null then "none"
          else ($sub.payload.fields.pr_url // "") as $u
            | if ($u | type) == "string"
                 and ($u | test("\\Ahttps://[a-z0-9][a-z0-9.-]*(:[0-9]+)?/[A-Za-z0-9._-]+/[A-Za-z0-9._-]+/pull/[1-9][0-9]{0,8}\\z"))
                 and ($u | split("/") | all(.[3:5][]; . != "." and . != ".."))
              then "exact" else "other" end
          end
      end' "$LOG") || { printf '%s: cannot read the session log\n' "$PROG" >&2; exit 2; }

case "$ANSWER" in
    exact) exit 0 ;;
    none) printf '::koto-not-ready::\n'; exit 0 ;;
    other)
        jq -cnr --arg m "pr_url is not the pull request's exact URL; submit pr_status: created again with pr_url as gh pr view --json url prints it, https://<host>/<owner>/<repo>/pull/<number> with nothing after the number" \
            '"::koto-finding::" + ({rule_id: "pr-url/not-exact", level: "error", message: $m} | tojson)' || exit 2
        exit 1 ;;
esac
printf '%s: no answer from the session log\n' "$PROG" >&2
exit 2
