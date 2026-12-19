#!/usr/bin/env bash
# claim-state.sh -- the one reading of a unit's GitHub issue against the
# session's login. Sourced, never run, and it does no I/O of its own: callers
# read GitHub and hand the facts in.
#
# A unit's issue reads as one of five claims:
#
#   done       the issue is closed, or a merged pull request closes it
#   own        assigned to the login only
#   contested  assigned to the login and to another account, or held by an
#              open closing pull request a person has to judge
#   held       assigned to other accounts only, or (unassigned) an open
#              closing pull request by a collaborator
#   free       nothing claims it
#
# The rules run in this order, and the first that applies decides:
#
#   1. closed, or any closing pull request merged: done
#   2. an assignee list decides through own_of, whatever any pull request says
#   3. an unassigned issue reads its OPEN closing pull requests: one by the
#      login is ignored (the session's own work reads free); one by an OWNER,
#      MEMBER or COLLABORATOR is held by its author; any other author, a fork's
#      "Fixes #n" included, or a deleted account (a null author, shown as
#      `ghost`) is contested. Closed unmerged pull requests are ignored.
#   4. only an issue with neither an assignee nor an open closing pull request
#      reads its parent (a milestone's roadmap issue): an open parent's
#      assignee list goes through the same own_of, so holding a roadmap holds
#      its unclaimed milestones with no write on them (claim_via roadmap). A
#      closed or unassigned parent, or none, leaves the issue free, and so
#      does a parent in another repository than the issue's: a roadmap's
#      holder holds nothing in a repository the roadmap doesn't live in, where
#      that repository's own assignment is the only claim. The repositories
#      compare case-insensitively, and a missing name on either side counts
#      as the same repository, so a read that lacks one keeps the holder.
#
# own_of is the only place an assignee list meets the login. It is the seam a
# later per-user rule refines; no caller compares logins itself.
#
# Beside the claim, classify says whether the login can write an assignment
# on the issue (assignable): GitHub lets an account assign issues at triage
# permission or higher. The facts carry the account's permission on the
# issue's repository (permission: ADMIN, MAINTAIN, WRITE, TRIAGE or READ, as
# GraphQL's viewerPermission names it); READ, or any other value outside the
# four, is not assignable, and a missing or null value counts as assignable,
# so a read that lacks it takes as before. It changes no claim: a caller
# declines a take it would have to write when assignable is false.
#
# A failed read is never one of the five: callers print `claim=unreadable`
# and leave the unit alone. That marker is theirs, not this file's.
#
# This file also holds the login pattern and the output scrubber, which
# skills/coordinate/scripts/state-common.sh sources from here.
#
# Requires: bash 3.2+, jq.

# RE_LOGIN is a GitHub login, an app's `[bot]` suffix allowed. Every login read
# from GitHub or given on a command line is matched against it before it
# reaches an output line.
# shellcheck disable=SC2034 # read by the files that source this one
RE_LOGIN='^[A-Za-z0-9][A-Za-z0-9-]*(\[bot\])?$'

# lib_redact: replace anything shaped like a GitHub token (a ghp_, gho_,
# ghu_, ghs_ or ghr_ prefix, or github_pat_, then six or more token
# characters) and drop control characters. The one token rule; lib_scrub and
# board-lib.sh's bl_scrub differ only in how much text they keep.
lib_redact() {
    sed -E 's/(gh[pousr]_[A-Za-z0-9_]{6,}|github_pat_[A-Za-z0-9_]{6,})/[redacted]/g' | tr -d '\000-\010\013\014\016-\037'
}

# lib_scrub: a gh error quoted inside one diagnostic, redacted and capped at
# 300 bytes, so it can never carry a credential.
lib_scrub() {
    lib_redact | head -c 300
}

# The silence threshold: a held unit untouched this many hours is named silent.
# 168 (a week) unless a caller sets another with cs_set_silent_hours; the
# coordinate manager's pick takes a coordinator record's Run `silent-hours` row
# there, so a person can shorten it for one run.
CS_SILENT_HOURS=168
CS_RE_SILENT_HOURS='^(0|[1-9][0-9]{0,5})$'

# CS_JQ_DEFS: own_of and classify as jq, so pick-facts.sh can run them over a
# whole batch inside one jq program and unit-claim.sh over one issue. It is
# built from CS_JQ_DEFS_SRC below by cs_set_silent_hours, which fills in the
# silence threshold: set the threshold only through that function, and before
# CS_JQ_DEFS is read or copied, since assigning CS_SILENT_HOURS alone changes
# nothing.
#
# own_of($login): input an array of assignee logins; "none" for an empty list,
# "own" for the login alone, "contested" for the login beside another account,
# "held" for other accounts only. Logins compare case-insensitively, as GitHub
# compares them.
#
# classify($login; $now): input the issue facts
#   {repo (owner/name or absent), state, updatedAt, assignees: [login],
#    closing: [{number, url, state, merged, author (login or null),
#    association, updatedAt}],
#    referencing: [{updatedAt}] (open pull requests that mention the issue),
#    parent: null or {repo (owner/name or absent), state, assignees: [login]},
#    permission (the login's on the issue's repository, or absent)}
# output {claim, holders, claim_via, pr, pr_open, last_activity, age_hours,
# silent, assignable}. $now is epoch seconds.
CS_JQ_DEFS_SRC='
def cs_lc: ascii_downcase;
def own_of($login):
    . as $a
    | ($login | cs_lc) as $me
    | ($a | map(select((. | cs_lc) == $me)) | length > 0) as $mine
    | ($a | map(select((. | cs_lc) != $me))) as $others
    | if ($a | length) == 0 then "none"
      elif $mine and ($others | length) == 0 then "own"
      elif $mine then "contested"
      else "held" end;
def cs_others($login): ($login | cs_lc) as $me | map(select((. | cs_lc) != $me));
def cs_epoch: if . == null or . == "" then null else (try fromdateiso8601 catch null) end;
def cs_same_repo($a; $b):
    ($a == null or $a == "" or $b == null or $b == "") or (($a | cs_lc) == ($b | cs_lc));
def cs_uniq: reduce .[] as $x ([]; if index([$x]) then . else . + [$x] end);
def classify($login; $now):
    . as $i
    | ($i.closing // []) as $cl
    | ($cl | map(select(.state == "OPEN"))) as $open
    | ([$i.updatedAt] + (($i.referencing // []) | map(.updatedAt)) + ($open | map(.updatedAt))
        | map(cs_epoch) | map(select(. != null)) | max) as $last
    | (if $last == null then 0 else ((($now - $last) / 3600) | floor | if . < 0 then 0 else . end) end) as $age
    | ($open | map(select(.author == null or ((.author | cs_lc) != ($login | cs_lc))))) as $theirs
    | (if ($i.state // "") != "OPEN" then
           {claim: "done", holders: [], claim_via: "closed", pr: ""}
       elif any($cl[]; .merged == true or .state == "MERGED") then
           {claim: "done", holders: [], claim_via: "merged-pr",
            pr: ([$cl[] | select(.merged == true or .state == "MERGED") | .url // ""] | first // "")}
       elif (($i.assignees // []) | length) > 0 then
           {claim: ($i.assignees | own_of($login)), holders: ($i.assignees | cs_others($login)),
            claim_via: "assignee", pr: ""}
       elif ($theirs | length) > 0 then
           (if any($theirs[]; .author == null
                   or ((.association // "") | IN("OWNER", "MEMBER", "COLLABORATOR") | not))
            then "contested" else "held" end) as $c
           | {claim: $c, holders: ($theirs | map(.author // "ghost") | cs_uniq), claim_via: "pr",
              pr: ($theirs[0].url // "")}
       elif ($open | length) > 0 then
           {claim: "free", holders: [], claim_via: "pr", pr: ""}
       elif $i.parent != null and ($i.parent.state // "") == "OPEN"
            and (($i.parent.assignees // []) | length) > 0
            and cs_same_repo($i.repo; $i.parent.repo) then
           {claim: ($i.parent.assignees | own_of($login)), holders: ($i.parent.assignees | cs_others($login)),
            claim_via: "roadmap", pr: ""}
       else
           {claim: "free", holders: [], claim_via: "none", pr: ""}
       end) as $r
    | $r + {
        pr_open: (($open | length) > 0),
        last_activity: (if $last == null then "" else ($last | todate) end),
        age_hours: $age,
        silent: ($r.claim == "held" and ($r.claim_via == "assignee" or $r.claim_via == "pr")
                 and $age >= @CS_SILENT_HOURS@),
        assignable: (($i.permission // null) as $p
                     | $p == null or $p == "" or ($p | IN("ADMIN", "MAINTAIN", "WRITE", "TRIAGE")))
      };
'

# cs_set_silent_hours <hours>: the threshold CS_JQ_DEFS's classify names a
# held unit silent at, a whole number from 0 to 999999. Returns 1, changing
# nothing, on any other value.
cs_set_silent_hours() {
    [[ "${1-}" =~ $CS_RE_SILENT_HOURS ]] || return 1
    CS_SILENT_HOURS=$((10#$1))
    CS_JQ_DEFS=${CS_JQ_DEFS_SRC//@CS_SILENT_HOURS@/$CS_SILENT_HOURS}
}
cs_set_silent_hours "$CS_SILENT_HOURS"

# cs_test_login: the login a session treats as its own in place of the
# token's, from SHIRABE_TEST_LOGIN. A TEST SETTING, not a feature: it lets a
# walkthrough on a host with one GitHub account run live sessions as another
# login against issues really assigned to that account. It changes only which
# login the claim reads compare against (unit-claim.sh read without --login, and the
# coordinate manager's pick); every write still goes out under the token's
# own account. Prints the login and returns 0 when the variable is set and
# matches RE_LOGIN; returns 1, printing nothing, when it is unset or empty;
# returns 2 when it is set to anything else.
cs_test_login() {
    [ -n "${SHIRABE_TEST_LOGIN-}" ] || return 1
    [[ "$SHIRABE_TEST_LOGIN" =~ $RE_LOGIN ]] || return 2
    printf '%s\n' "$SHIRABE_TEST_LOGIN"
}

# cs_classify <login> <now-epoch>: the issue facts on stdin, one JSON object
# per line out (see classify above). Exits non-zero when jq can't read them.
cs_classify() {
    jq -c --arg login "$1" --argjson now "$2" "$CS_JQ_DEFS classify(\$login; \$now)"
}

# own_of <login> [<assignee>...]: prints none, own, contested or held.
own_of() {
    local login="$1"
    shift
    jq -nr --arg login "$login" "$CS_JQ_DEFS \$ARGS.positional | own_of(\$login)" --args "$@"
}
