#!/usr/bin/env bash
# reconcile-report.sh -- turn a reconcile facts document into the reconcile
# report, as JSON or as the text the agent reads.
#
# A pure function. It reads one facts document on stdin and writes one result
# on stdout; it reads no file, calls no network and runs nothing but jq. The
# pass gathers the facts from GitHub and the host, builds the report with
# `json`, seals those bytes, and renders the sealed report with `md`, so
# the text the agent reads comes from exactly what the seal covers.
#
# Usage:
#   reconcile-report.sh json < facts.json    the report, schema
#                                            coordinate-reconcile-report/v1
#   reconcile-report.sh md   < facts.json    the report rendered as text; md
#                                            also takes a report document,
#                                            which is how the pass renders
#                                            the report it sealed
#   reconcile-report.sh md --record-line L < report.json
#                                            the same text with the record
#                                            line L as its third line, after
#                                            the title and a blank line, and
#                                            the Scope line fifth; L must
#                                            match the record line's pattern
#                                            below (reconcile-report-get.sh
#                                            --md passes what
#                                            coordinate-report.sh
#                                            --record-line printed)
#   reconcile-report.sh line < {session, host, address, role}
#                                            the record line, the one line
#                                            every report starts with
#
# The record line. One template, record_line below, with the role always the
# last word before the closing period:
#   Record: session `<session>` on `<owner>/<repo>`, address `<address>`. Role: manager.
#   Record: session `<session>` on `<owner>/<repo>`. Role: director.
# The address clause appears only when address is a non-empty string that
# differs from session (the Run `coordinator` row, when the record holds one).
# role is manager or director and nothing else: there is no form for a missing
# role. Every line printed matches
#   ^Record: session `[^`]+` on `[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+`(, address `[^`]+`)?\. Role: (manager|director)\.$
# (docs/designs/DESIGN-coordinator-named-roles.md, Decision 3).
#
# Exit codes: 0 written; 64 usage error (and a --record-line value that isn't
# a record line); 65 the input is not a facts document (or, for md, not a
# well-formed report document; for line, not a {session, host, address, role}
# object whose values fit the line), or can't be built.
#
# Requires: bash 3.2+, jq.
#
# ---------------------------------------------------------------------------
# Input: coordinate-reconcile-facts/v1
#
#   schema         "coordinate-reconcile-facts/v1"
#   scope          {kind: roadmap|discipline, name, repo}
#   record         {written: <ISO time the record says it was written>,
#                   source: record|handoff|"record and handoff",
#                   handoff_date: <date>|null,
#                   import: optional, null or {source_session,
#                   source_workspace, template_hash} for a run imported
#                   from another host (record/host)}
#   reconciled_at  <ISO time the pass finished>
#   record_read_at optional: <ISO time the visit read the record>, kept in the
#                  header for the next visit's parent-word rows
#   plugin_root    optional: inside|outside|unknown, where the scripts that
#                  ran sit relative to the repository being worked on
#   chain          optional: {start, back_to}, the chain start the pass
#                  judged the deferrals' carries against (coord-log.sh
#                  chain-start) and the minute (YYYY-MM-DDTHH:MM) its
#                  bounded walk went back to, which a carry at or after it is
#                  judged by; back_to null when the start is the run start,
#                  no carry dating before it
#   holdings[]     one per Holdings row:
#     source       optional: record|handoff, for a discipline start that
#                  mixes its predecessor's rows with its own
#     row          the record's row keys: unit, entry_point, mode, phase,
#                  dispatch_status, return_path, worker, repo, branch,
#                  verified_head, dispatched, pull_request
#     refused      null, or why the record's reader refused the row (outside
#                  the scope's repositories, head branch differs); a refused
#                  row carries no facts
#     facts[]      {kind, status: ok|not_verified, read_at, reason, ...}:
#       pr         state OPEN|MERGED|CLOSED, draft, head, merge_state
#       board      at (sha), verdict holds|pending|fails|not-run (a
#                  pending board is neither: it isn't ready to land and it
#                  isn't the worker's to fix; a not-run board had a job
#                  GitHub never started, which a person clears), detail
#                  (first failing job or missing run, or the job that never
#                  ran with GitHub's reason)
#       branch     state present|gone, tip
#       appeared   prs[] {number, url, state}
#       files      paths[] (the pull request's changed paths, both sides of
#                  a rename), truncated (bool); classified here, see phase
#                  below
#       host       state found|missed|ambiguous, reads (count), and
#                  optionally stopped (bool): every Claude job of the
#                  worker on this host has finished. A row with a Verified
#                  head and no pull request, every pull request on its
#                  branch merged, waits for its teardown only once its
#                  worker has finished: stopped true on a message row, or
#                  a leg fact resolved or abandoned on a leg-bound one.
#                  Otherwise it is waited on and listed as Ongoing.
#       inventory  taken (bool), items[] {clone, kind: commit|change|file|
#                  worktree|unchecked, path}, truncated (bool); an unchecked
#                  item is a clone that couldn't be read, with the reason
#                  as its path, and is listed as not verified, not unique
#       leg        disposition (open|bound|resolved|abandoned; bound is an
#                  open leg with a child attached), source (koto's
#                  result_source: promoted, explicit or refused; null with
#                  no result), result: a short token -- a result map's
#                  outcome, or the engine's own terminal status and final
#                  state, or "refused:<reason>"
#       settle     settled (bool), now (the row's status after it), reason:
#                  the pass's one write, a row read `dispatching` whose
#                  worker was found live (and its leg, if any, bound or
#                  resolved) rewritten `dispatched` (reconcile-settle.sh); a
#                  row that is `dispatched` now, by this write or an earlier
#                  pass's, is reported under changes, a failed settle under
#                  not_verified
#       legs       outcome (watched|relegged|unwatchable|none), now (the
#                  row's Return path after it), reason: the pass's other
#                  write, a dispatched holding whose leg's request this
#                  host's store doesn't hold given an end by
#                  reconcile-legs.sh (PRD R15); relegged and unwatchable are
#                  reported under changes, a failed one under not_verified
#   side_effects[] {row: {action, target, verified_head, attempted},
#                   fact: {kind: merge|close|teardown|other,
#                          verdict: confirmed|not_confirmed|not_rechecked,
#                          reason, status, read_at}}
#   deferrals[]    {row: {deferral, reason, raised, disposition}, disposed
#                   (bool), how, status: ok|not_verified, reason}; a
#                   deferral whose disposal check failed is reported under
#                   not_verified with the reason, and in neither list
#   reasoning      present|absent|not_recorded, or null at roadmap scope
#   unparseable[]  {raw, reason}: rows the reader couldn't parse
#   owe            optional, at roadmap scope: {kind: "owe", status:
#                  ok|not_verified, owed: [<tag>...], reason, read_at}, the
#                  pass's third write (reconcile-owe.sh): each milestone a
#                  roadmap/v4 roadmap reads Completed that the record owed no
#                  verdict for, now owed one, is reported under changes, a
#                  failed write under not_verified; absent, nothing is
#                  reported
#   successor      optional: {row, fact, pending}, the Run successor row
#                  the record read found dispatching or dispatched. row is
#                  its value as read; fact the pass's fourth write
#                  (reconcile-settle.sh --successor): {kind: "successor",
#                  status: ok|not_verified, before, now, settled, session,
#                  listing, reason, read_at}, a written row (settled true)
#                  reported under changes, a failed settle under
#                  not_verified; pending, null or {row, status, topic,
#                  session, sentence}: the row as the settle left it (as
#                  read when the settle didn't finish) while it still reads
#                  dispatching or dispatched, with the sentence
#                  dispatch-common.sh dc_successor_pending_msg gave the pass
#                  for it, the same one dispatch-worker.sh's exit 12 prints.
#                  Absent, nothing is reported
#   grant_first_notice optional: true on the run's first start report (the
#                  pass found no report from an earlier visit); absent or
#                  any other value, no notice
#   decisions[]    optional: the escalated entries, {decision, question,
#                  recommendation, reason, target, identity, koto}. identity
#                  is the question an entry held by one names (Source
#                  `question <identity>`), else null; koto is the pass's
#                  bounded read of it (reconcile-check.sh question, or
#                  escalated for an entry escalated to a person):
#                  {kind: question, status: ok|not_verified, open (bool),
#                  outcome, reason, read_at, wording}, or null when not
#                  read. A read that says closed moves the row out of
#                  Blocked on you; one that failed leaves it there, marked,
#                  and not verified. wording, escalated's only, is koto's
#                  for an open question: {recommendation, reason} or {need,
#                  needed}, rendered "recommended: <option>, because
#                  <reason>" or "needed (<kind>): <what>"; null or absent,
#                  the cell names the question
#   owed_answers[] optional: the record's owed-answer Work rows,
#                  {identity, row: {item, kind, who, next, updated}, fact}.
#                  fact is the pass's retry (owed-answer.sh --retry --json):
#                  {kind: owed, status: ok|not_verified, state:
#                  recorded|already_answered|owed|unconfirmed|
#                  waiting_session|withdrawn|closed|needs_reading|ask_again|kept|
#                  elsewhere|place_unread|ended|no_retry,
#                  tries (null once no retry is stored), cause, reason, next (optional, the row's Next line
#                  as this attempt left it), read_at}. The question of
#                  ask_again, elsewhere and place_unread is listed under
#                  Blocked on you until koto shows it closed; ended, whose row
#                  left without the answer, is told with the first two under
#                  Owner answers; every other state stays Ongoing
#   answers[]      optional: Standing answer rows citing a question,
#                  {identity, what, owed (an owed-answer row covers it),
#                  koto: the question read, as for decisions}
#   set_aside[]    optional: what a takeover couldn't read and nobody has
#                  settled yet, <section>:<name> (coord/set-aside.json)
#   inferred_review[] optional: the inferred rule rows no person has
#                  reviewed (state-schema.jq's rule_awaits_review),
#                  {standing, what, rule_kind}
#   parent         optional: {line, relation, source}, the start read's
#                  parent as parent-read.sh reads it from the sealed
#                  coord/posture.json; absent, no Parent line
#   parent_words[] optional: the parent-word rows set since the last start
#                  report (every one on the first), {standing, on, what,
#                  source, set}
#   findings       optional: the pass's read of the misbehavior findings
#                  open in the scope's repository (misbehavior.sh read
#                  --open): {kind: "findings", status: ok|not_verified,
#                  repo, lines: [<the reader's lines>], reason, read_at}; a
#                  failed read is reported under not_verified. Absent,
#                  nothing is reported
#
# Output: coordinate-reconcile-report/v1
#
#   header         {scope, written, reconciled_at, source, handoff_date,
#                   import (null, or the import facts; the text gives them one
#                   sentence), repo, plugin_root, record_read_at (when the
#                   facts carry it; the next visit's pass reads it)}
#   changes[]      {topic, what, recorded, live, written, grade}
#   holdings[]     {topic, unit, phase, phase_flag, state, merge_state,
#                   board, leg, next, next_code, source, read_at,
#                   grade: {state, board, leg, phase, next}}
#                  next_code is the token a reader routes on: teardown, decide,
#                  fix_ci, not_run, land, held, wait, read_again, refused,
#                  replace_leg. not_run is a board whose jobs GitHub never
#                  started: it waits on a person, never on the worker.
#                  replace_leg is a leg spent before its worker reported,
#                  the worker found: recoverable, not gone. source is
#                  record or handoff, per row when a holding carries
#                  `source`, else the document's.
#   waiting[]      {topic, why, grade}
#   table[]        {kind, unit, session, pr, status, next}: the one table a
#                  person reads, in four kinds and this order --
#                  "Ready to merge" (holdings ready to land, and held ones,
#                  in the record's holding order), "Blocked on you" (what
#                  waits on a person: a decision, an unconfirmed merge),
#                  "Ongoing" (every other holding still in flight), and
#                  "Waiting to be assigned" (none: reconcile reads the
#                  record, not the scope's unassigned work; the renderer
#                  prints one N/A row pointing at the scope read). A merged
#                  or refused holding has no row; its change or refusal is
#                  reported in its own section.
#   nowhere_else[] {topic, why, inventory, grade}
#   side_effects[] {action, target, code, verdict, reason, grade}
#                  code: confirmed, not_confirmed, not_rechecked, or
#                  not_verified when the re-check itself failed
#   deferrals[]    {deferral, reason, raised, why, grade}: undisposed only;
#                  why is the disposal check's verdict (empty, malformed,
#                  carried-before-chain-start, decide-by-passed)
#   deferrals_disposed[]  {deferral, raised, how, disposition, grade}: every
#                  deferral the disposal check read as disposed, with how
#                  (filed #<n>, closed, carried <time>, raised this run)
#   reasoning      {status, key} or null
#   not_verified[] {what, reason, raw}
#   decisions[]    {decision, question, recommendation, reason, target,
#                   identity, koto}: the escalated entries, as the table
#                   reads them
#   owed_answers[] {identity, next, fact}, answers[] {identity, koto}: the
#                  facts' owed and standing answers, as the table reads them
#   owner_answers[] one line per owed answer this pass found koto holding
#                  (recorded by its retry, or already there); the text
#                  prints them under "Owner answers", only when there are any
#   set_aside[]    optional: the facts' set-aside items, present only when
#                  there are any; the text lists them with the command that
#                  settles one
#   inferred_review[] optional: {standing, what, rule_kind}, the facts'
#                  unreviewed inferred rule rows, present only when there are
#                  any; the text lists them under "Inferred rules awaiting
#                  review" with the --review command, and a row confirmed,
#                  changed or retired is not listed again
#   successor      optional: {row, status, topic, session, line}, present
#                  only while the Run successor row reads dispatching or
#                  dispatched after the pass. line is `Successor pending: `
#                  and the facts' sentence; the text prints it after the
#                  Scope line. A stranded or dispatch-failed row, and no
#                  row, give no key and no line: the slot is free. The key
#                  is optional, so the schema stays
#                  coordinate-reconcile-report/v1
#   grant_first_notice optional: the one-time line saying the grant-first
#                  rule is in force, present only on the run's first start
#                  report; the text prints it after the Scope line and any
#                  successor line. Optional, so the schema stays
#                  coordinate-reconcile-report/v1
#   parent         optional: {line, relation, source}; the text prints
#                  `Parent: <line>` after the Scope line
#   parent_words[] optional: {standing, on, what, source, set}; the text
#                  lists them, quoted, under "Parent's word since the last
#                  start"
#   findings       optional: {repo, lines, grade, reason}, present only when
#                  the facts hold the findings read. lines are the reader's
#                  (`#<n> open|traced|fix-named`, `#<n> closed-product
#                  end=...`, `#<n> closed-local|dismissed by=manager
#                  class=... reason=...`, `skipped #<n> <status>`), graded
#                  "measured"; a
#                  read that failed gives no lines, "not verified" and its
#                  reason, never none open. The text prints them under
#                  "Misbehavior findings", only when the key is there
#   chain          the facts' chain, {start, back_to}, as given, present only
#                  when the facts hold one whose start is a string and whose
#                  back_to is a string or null. It is not rendered: the pass
#                  seals it so deferral-check.sh can take the chain start
#                  from the sealed report rather than walk the chain again.
#
# Phase. A row's `phase` value decides it, matched whole and ignoring case:
# "scoping" or "scoping-ahead" is scoping ahead, "executing" is executing,
# and "held" is held: checks passed, with the merge stopped by a hold in the record
# that the land check read as unmet (the coordinator writes the Phase at
# surface after land's `held` verdict).
# A held holding waits on the human, not on its worker: its next line is
# "held", it is in `waiting[]`, and its row in the table is under "Ready to
# merge", since the merge is the human's to make; unless its pull request has
# merged or closed since.
# An empty `phase` falls back to the entry point and mode: the scoping entry
# point (".../scope"), or a mode carrying `--intent=stop` or `--intent stop`,
# is scoping ahead; anything else is executing. Any other `phase` value is
# not guessed at: the holding is marked executing and the value is listed
# under "not verified". A scoping-ahead holding is flagged when its pull
# request changes a path outside docs/: a path is inside docs/ only when it
# starts with "docs/" exactly, so "docsx/a" is outside.
#
# Grades: "measured" for a value read live (pull request state, branch tip,
# a listing read, an inventory, a leg); "verified by reading" for a
# conclusion drawn by comparing reads (a board judged by its property, a side
# effect confirmed, a deferral's disposal); "inferred" for anything taken
# from the record's text without a live read (a phase mark, a next line, the
# waiting list). A claim whose read failed is graded "not verified", never
# with the grade a successful read would have earned.
# ---------------------------------------------------------------------------
set -uo pipefail

PROG=reconcile-report

usage() {
    echo "usage: $PROG json|md [--record-line L]|line < input" >&2
    exit 64
}

# The record line's pattern, which a --record-line value must match whole.
RECORD_LINE_RE='^Record: session `[^`]+` on `[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+`(, address `[^`]+`)?\. Role: (manager|director)\.$'
RECORD_LINE=""
[ $# -ge 1 ] || usage
MODE=$1; shift
case "$MODE" in
    json|line) [ $# -eq 0 ] || usage ;;
    md)
        if [ $# -gt 0 ]; then
            [ $# -eq 2 ] && [ "$1" = --record-line ] || usage
            RECORD_LINE=$2
            case "$RECORD_LINE" in *[[:cntrl:]]*) usage ;; esac
            [[ $RECORD_LINE =~ $RECORD_LINE_RE ]] || usage
        fi ;;
    *) usage ;;
esac

# A builtin read, so the script needs nothing but bash and jq.
INPUT=""
IFS= read -r -d '' INPUT || true

# The record line: the template, held once, and the checks its values pass
# before it is printed. A value with a backtick or a control character, a host
# that isn't owner/repo, or a role other than manager or director prints
# nothing and exits 65.
if [ "$MODE" = line ]; then
    printf '%s' "$INPUT" | jq -er '
def record_line:
  "Record: session `\(.session)` on `\(.host)`"
  + (if (.address // "") == "" or .address == .session then "" else ", address `\(.address)`" end)
  + ". Role: \(.role).";
def plain: type == "string" and length > 0 and (test("[`[:cntrl:]]") | not);
if type == "object" and (.session | plain)
   and (.host | type == "string" and test("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$"))
   and (.address == null or .address == "" or (.address | plain))
   and (.role == "manager" or .role == "director")
then record_line else error("not a record line'"'"'s values") end' \
        || { echo "$PROG: input is not {session, host, address, role} with values a record line can hold" >&2; exit 65; }
    exit 0
fi

SCHEMA=$(printf '%s' "$INPUT" | jq -r '.schema? // empty' 2>/dev/null)
case "$MODE:$SCHEMA" in
    *:coordinate-reconcile-facts/v1) ;;
    # md also renders a report the pass already wrote, so the text the agent
    # reads comes from the same bytes the seal covers.
    md:coordinate-reconcile-report/v1) ;;
    *)
        if [ "$MODE" = md ]; then
            echo "$PROG: input is not a facts or report document" >&2
        else
            echo "$PROG: input is not a coordinate-reconcile-facts/v1 document" >&2
        fi
        exit 65 ;;
esac

# The report, computed once. Everything the rendering prints comes from here.
REPORT_JQ='
def fact($k): (.facts // []) | map(select(.kind == $k)) | .[0]
  | if . != null and $k == "pr" then .state = ((.state // "") | ascii_upcase) else . end;
def ok($f): $f != null and $f.status == "ok";
def safe_path: if type == "string" and startswith("/") then "(absolute path withheld)" else . end;
def topic: .row.worker // "(no worker)";

def phase_key: (.row.phase // "") | ascii_downcase;
def phase_known: phase_key | . == "" or . == "scoping" or . == "scoping-ahead" or . == "executing" or . == "held";
def phase_of:
  phase_key as $p
  | if $p == "scoping" or $p == "scoping-ahead" then "scoping ahead"
    elif $p == "executing" then "executing"
    elif $p == "held" then "held"
    elif $p != "" then "executing"
    elif ((.row.entry_point // "") | test("(^|:|/)scope$"))
      or ((.row.mode // "") | test("--intent(=| +)stop( |$)")) then "scoping ahead"
    else "executing" end;
def outside_docs: fact("files") as $f | ok($f) and ((($f.paths // []) | map(select(startswith("docs/") | not)) | length) > 0);
# A truncated list with no path outside docs/ settles nothing: the paths it
# left out may include one. The holding is then not flagged, and the open
# question is listed under not_verified.
def docs_unsettled: fact("files") as $f | ok($f) and $f.truncated == true and (outside_docs | not);

# Whether the holding has a pull request is a claim about the record and
# the appeared read, not about whether the pr read succeeded. One test,
# used by the state line, the next line and "Exists nowhere else", so the
# three never describe one holding two ways. A failed appeared read leaves
# the question open, which counts as having one: "no pull request" is only
# ever said when it was checked.
def no_pr_recorded: (.row.pull_request // "") | test("^(none yet|none|)$"; "i");
def has_pr:
  fact("appeared") as $ap
  | (no_pr_recorded | not)
    or ($ap != null and (ok($ap) | not))
    or (ok($ap) and (($ap.prs // []) | length) > 0);
# A row whose merge was confirmed: its Pull request cell was cleared and its
# Verified head kept, and every pull request on its branch is merged. The
# merged pull request is no news.
def merged_pair:
  fact("appeared") as $ap
  | no_pr_recorded and ((.row.verified_head // "") != "")
    and ok($ap) and (($ap.prs // []) | length) > 0 and all($ap.prs[]; .state == "MERGED");
# Has the worker of the row finished? The worker of a leg-bound row has when
# its leg is resolved or abandoned; that of a message row when the host read
# found every Claude job of it on this host stopped. Anything else (no read,
# a leg still open, no job seen) is a worker that may still be live.
def worker_finished:
  if ((.row.return_path // "") | startswith("leg ")) then
    fact("leg") as $l | ok($l) and (($l.disposition // "") | IN("resolved", "abandoned"))
  else
    fact("host") as $h | ok($h) and ($h.stopped == true)
  end;
# A merged row waits for the teardown of its worker only once that worker
# has finished. A worker that goes on to the next pull request of its unit keeps
# the same pair while it is live, so it is waited on, and listed in Where
# things stand (shirabe#2080).
def merged_awaiting_teardown: merged_pair and worker_finished;

def state_of:
  if .refused != null then "refused"
  else fact("pr") as $pr
  | fact("host") as $h
  | if ok($pr) then ($pr.state | ascii_downcase)
    elif merged_awaiting_teardown then "merged"
    elif merged_pair then "merged; worker still live"
    elif has_pr then "pull request not verified"
    elif ok($h) then ("no pull request; worker " + (if $h.state == "found" then "found"
                      elif $h.state == "ambiguous" then "ambiguous" else "not found on this read" end))
    else "not verified" end
  end;

def leg_of:
  fact("leg") as $l
  | if ok($l) then (($l.disposition // "") + (if ($l.result // "") != "" then ": " + $l.result else "" end)) else null end;
def grade_of($f): if ok($f) then "measured" elif $f == null then null else "not verified" end;

def board_of:
  [.facts // [] | .[] | select(.kind == "board" and .status == "ok")]
  | if length == 0 then null
    elif any(.[]; .verdict == "fails") then "fails" + (map(select(.verdict == "fails"))[0].detail // "" | if . == "" then "" else ": " + . end)
    elif any(.[]; .verdict == "not-run") then "not run" + (map(select(.verdict == "not-run"))[0].detail // "" | if . == "" then "" else ": " + . end)
    elif any(.[]; .verdict == "pending") then "pending"
    else "holds" end;

# A leg spent before its worker reported: abandoned, or resolved with a
# result the session of its worker did not promote (a cancellation, a
# refusal at the preflight of the entry point, the cancellation of a retired
# batch promoted as a failure). With the worker found, the holding is recoverable
# whether or not it links a pull request: its leg is replaced
# (dispatch-worker.sh --releg), the worker and any linked pull request kept.
# A worker missed or unread gets no such offer.
def leg_spent_early:
  fact("leg") as $l
  | ok($l) and ($l.disposition == "abandoned" or ($l.disposition == "resolved" and ($l.source // "") != "promoted"));
def releggable: fact("host") as $h | leg_spent_early and ok($h) and $h.state == "found";

# The next line is decided as a token, the one readers route on (the pick
# side counts and routes on these); the sentence the agent reads is looked
# up from it, so rewording a sentence cannot change what a reader sees.
def next_code_of:
  fact("pr") as $pr | fact("host") as $h
  | if .refused != null then "refused"
    elif ok($pr) then
      (if $pr.state == "MERGED" then "teardown"
       elif $pr.state == "CLOSED" then "decide"
       elif phase_key == "held" then "held"
       elif (board_of == "holds") and ((.row.verified_head // "") != "")
            and ($pr.head == .row.verified_head) then "land"
       # An open pull request whose leg was spent before its worker reported:
       # the worker can never answer that leg, so the leg is replaced before
       # anything else waits on the worker.
       elif releggable then "replace_leg"
       elif ((board_of // "") | startswith("fails")) then "fix_ci"
       elif ((board_of // "") | startswith("not run")) then "not_run"
       else "wait" end)
    elif merged_awaiting_teardown then "teardown"
    elif merged_pair then "wait"
    elif has_pr then "read_again"
    elif releggable then "replace_leg"
    elif ok($h) and $h.state == "found" then "wait"
    else "read_again" end;
def next_text:
  {teardown: "merged; tear down its worker, which removes the row", decide: "with me: re-dispatch or drop",
   fix_ci: "worker fixes CI",
   not_run: "CI never ran; a person clears the cause and re-runs it, not the worker",
   land: "ready to land",
   held: "checks passed; merge stopped by a hold in the record (the land check names it)",
   wait: "wait on worker",
   read_again: "read again, then decide", refused: "refused by the record reader",
   replace_leg: "leg spent before the worker reported; replace the leg (dispatch-worker.sh --releg), keeping the worker"}[.];
def next_of: next_code_of | next_text;

def changes_of($written):
  topic as $t | fact("pr") as $pr | fact("branch") as $br | fact("appeared") as $ap | fact("settle") as $st | fact("legs") as $lg
  | ((.row.pull_request // "") | [capture("^\\[#[0-9]+\\]\\(https://github\\.com/(?<r>[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)/pull/[0-9]+\\)$") | .r][0]) as $link_repo
  | [
      # A link naming a repository other than the row repo: the pass read the
      # pull request there, and the report says the two disagree (shirabe#1581).
      (if $link_repo != null and ((.row.repo // "") | ascii_downcase) != ($link_repo | ascii_downcase) then
        {topic: $t, what: "pull request repository", recorded: (.row.repo // ""), live: $link_repo, written: $written, grade: "verified by reading"}
       else empty end),
      (if ok($st) and ($st.settled == true or $st.now == "dispatched") then
        {topic: $t, what: "dispatch status", recorded: "dispatching", live: "dispatched", written: $written, grade: "measured"}
       else empty end),
      (if ok($lg) and ($lg.outcome == "relegged" or $lg.outcome == "unwatchable") then
        {topic: $t, what: ("leg " + $lg.outcome), recorded: (.row.return_path // ""), live: ($lg.now // ""), written: $written, grade: "measured"}
       else empty end),
      (if ok($pr) and $pr.state != "OPEN" then
        {topic: $t, what: "pull request", recorded: "open", live: ($pr.state | ascii_downcase), written: $written, grade: "measured"}
       else empty end),
      (if ok($pr) and $pr.state == "OPEN" and $pr.draft == true and ((.row.verified_head // "") != "") then
        {topic: $t, what: "draft", recorded: "ready (parked)", live: "draft", written: $written, grade: "measured"}
       else empty end),
      (if ok($pr) and ((.row.verified_head // "") != "") and ($pr.head // "") != "" and $pr.head != .row.verified_head then
        {topic: $t, what: "head moved", recorded: .row.verified_head, live: $pr.head, written: $written, grade: "measured"}
       else empty end),
      (if ok($br) and $br.state == "gone" then
        {topic: $t, what: "branch", recorded: (.row.branch // ""), live: "branch gone", written: $written, grade: "measured"}
       elif ok($br) and ok($pr) and ($br.tip // "") != ($pr.head // "") then
        {topic: $t, what: "branch tip differs", recorded: ($pr.head // ""), live: ($br.tip // ""), written: $written, grade: "measured"}
       else empty end),
      (if merged_pair then empty
       elif ok($ap) and (($ap.prs // []) | length) == 1 then
        {topic: $t, what: "pull request appeared", recorded: "none yet", live: ($ap.prs[0].url // ""), written: $written, grade: "measured"}
       elif ok($ap) and (($ap.prs // []) | length) > 1 then
        {topic: $t, what: "pull request ambiguous", recorded: "none yet", live: ([$ap.prs[].url] | join(", ")), written: $written, grade: "measured"}
       else empty end)
    ];

. as $in
| $in.record.written as $w
| ("Grant-first rule in force: each finishing step reads your posture fresh at the step, and a merge, close"
   + " or release your grant gives you is yours unless a deny or ask rule, or a narrowing row from a brief"
   + " you pinned, holds it.") as $grant_first_line
| {
    schema: "coordinate-reconcile-report/v1",
    header: ({scope: (($in.scope.kind // "") + " " + ($in.scope.name // "")), written: $w,
             reconciled_at: $in.reconciled_at, source: ($in.record.source // "record"),
             handoff_date: ($in.record.handoff_date // null),
             import: ($in.record.import // null
                      | if type == "object" and ((.source_session // null) | type) == "string" and .source_session != ""
                        then {source_session, source_workspace: (.source_workspace // "" | tostring),
                              template_hash: (.template_hash // "" | tostring)}
                        else null end),
             repo: ($in.scope.repo // null),
             plugin_root: (if ($in.plugin_root == "inside" or $in.plugin_root == "outside") then $in.plugin_root else null end)}
             + (if ($in.record_read_at // null) == null then {} else {record_read_at: $in.record_read_at} end)),
    changes: ([$in.holdings[]? | select(.refused == null) | changes_of($w)[]]
      + [($in.owe // null) | select(ok(.)) | (.owed // [])[] | strings
         | {topic: ., what: "verdict owed", recorded: "Completed, no verdict owed", live: "verdict owed", written: $w, grade: "measured"}]
      # The Run successor row the pass settled (reconcile-settle.sh --successor).
      + [($in.successor // null) | select(type == "object") | .fact as $sf
         | select(ok($sf) and $sf.settled == true)
         | {topic: ((($sf.before // "") | split(" "))[1] // ""), what: "successor row", recorded: ($sf.before // ""),
            live: ($sf.now // ""), written: $w, grade: "measured"}]),
    holdings: [$in.holdings[]? | phase_of as $ph | {
        topic: topic, unit: (.row.unit // ""), phase: $ph,
        pull_request: ((.row.pull_request // "") as $p
          | if ($p | test("^\\[#[0-9]+\\]\\(https://github\\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/pull/[0-9]+\\)$")) then $p
            elif ($p | test("^([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)?#[0-9]+$")) then $p
            else null end),
        phase_flag: ($ph == "scoping ahead" and outside_docs),
        state: state_of,
        merge_state: (fact("pr") as $pr | if ok($pr) then ($pr.merge_state // null) else null end),
        board: board_of, leg: leg_of, next: next_of, next_code: next_code_of,
        source: (.source // $in.record.source // "record"),
        read_at: ([.facts // [] | .[].read_at // empty] | max),
        grade: {
          state: (fact("pr") as $pr | fact("host") as $h
                  | if .refused != null then "not verified"
                    elif ok($pr) then "measured"
                    elif has_pr then "not verified"
                    elif ok($h) then "measured" else "not verified" end),
          board: (if board_of == null then null else "verified by reading" end),
          leg: grade_of(fact("leg")),
          phase: "inferred", next: "inferred"}
      }],
    nowhere_else: [$in.holdings[]? | select(.refused == null)
      | fact("pr") as $pr | fact("host") as $h | fact("inventory") as $inv
      | (has_pr | not) as $nopr
      | (ok($inv) and ([($inv.items // [])[] | select(.kind != "unchecked")] | length) > 0) as $unique
      | select($nopr or $unique)
      | {topic: topic,
         why: (if $nopr and ok($h) and $h.state == "missed" then "no pull request; worker not found on this read"
               elif $nopr and ok($h) and $h.state == "ambiguous" then "no pull request; worker ambiguous in the listing"
               elif $nopr then "no pull request" else "unpushed work" end),
         grade: (if ok($inv) then "measured" else "not verified" end),
         inventory: (if ok($inv) and $inv.taken == true then
                       (if (($inv.items // []) | length) == 0 then
                          (if $inv.truncated == true then "nothing unique found in what was read, but not everything was read" else "nothing unique found" end)
                        else ([$inv.items[] | "\(.clone // "." | safe_path): \(.kind) \(.path | safe_path)"] | join("; "))
                             + (if $inv.truncated == true then " (truncated)" else "" end) end)
                     else "inventory could not be taken" + (if ($inv.reason // "") != "" then " (" + $inv.reason + ")" else "" end) end)}],
    decisions: [$in.decisions[]? | {decision, question, recommendation: (.recommendation // ""), reason: (.reason // ""), target,
                                    identity: (.identity // null), koto: (.koto // null)}],
    owed_answers: [$in.owed_answers[]? | {identity, next: (.row.next // ""), fact: (.fact // null)}],
    answers: [$in.answers[]? | select(.owed != true) | {identity, koto: (.koto // null)}],
    side_effects: [$in.side_effects[]? | (.fact // {verdict: "not_rechecked"}) as $fact | . + {fact: $fact}
      | ((.fact.status // "ok") == "ok") as $read
      | {action: (.row.action // ""), target: (.row.target // ""),
        code: (if $read then (.fact.verdict // "not_rechecked") else "not_verified" end),
        verdict: (if $read then (.fact.verdict // "not_rechecked" | gsub("_"; " ")) else "not verified" end),
        reason: (.fact.reason // ""),
        grade: (if ($read | not) then "not verified"
                elif (.fact.verdict // "") == "not_rechecked" then "inferred"
                else "verified by reading" end)}],
    deferrals: [$in.deferrals[]? | select((.status // "ok") == "ok" and .disposed != true)
      | {deferral: (.row.deferral // ""), reason: (.row.reason // ""), raised: (.row.raised // ""),
         why: (.how // ""), grade: "verified by reading"}],
    # Every deferral the disposal check read as disposed, with how, so the
    # report accounts for each row it read and not only the open ones.
    deferrals_disposed: [$in.deferrals[]? | select((.status // "ok") == "ok" and .disposed == true)
      | {deferral: (.row.deferral // ""), raised: (.row.raised // ""), how: (.how // ""),
         disposition: (.row.disposition // ""), grade: "verified by reading"}],
    reasoning: (if $in.reasoning == null then null
                else {status: $in.reasoning, key: (if $in.reasoning == "present" then "reconcile/reasoning.md" else null end)} end),
    # the report as a whole says which scope the phase marks are counted in
    not_verified: (
      [$in.unparseable[]? | {what: "unreadable record value", reason: (.reason // ""), raw: (.raw // "")}]
      + [$in.holdings[]? | select(.refused != null) | {what: ("holding " + topic), topic: topic, reason: ("refused: " + .refused), raw: null}]
      + [$in.holdings[]? | topic as $t | (.facts // [])[] | select(.status != "ok")
          | {what: ($t + ": " + .kind), topic: $t, reason: (.reason // "read failed"), raw: null}]
      + [$in.holdings[]? | topic as $t | fact("inventory") as $inv
          | select(ok($inv) and $inv.taken != true)
          | {what: ($t + ": inventory"), topic: $t, reason: ($inv.reason // "inventory not taken"), raw: null}]
      + [$in.holdings[]? | select(phase_of == "scoping ahead" and docs_unsettled)
          | {what: ("holding " + topic + ": files"), topic: topic, reason: "file list truncated; whether it changes paths outside docs/ is unsettled", raw: null}]
      + [$in.holdings[]? | topic as $t | fact("inventory") as $inv
          | select(ok($inv) and $inv.truncated == true)
          | {what: ($t + ": inventory"), topic: $t, reason: "truncated: more clones or files than one inventory reads", raw: null}]
      + [$in.holdings[]? | topic as $t | fact("inventory") as $inv
          | select(ok($inv)) | ($inv.items // [])[] | select(.kind == "unchecked")
          | {what: ($t + ": inventory of " + (.clone // ".")), topic: $t, reason: (.path // "not read"), raw: null}]
      + [$in.holdings[]? | select(phase_known | not)
          | {what: ("holding " + topic + ": phase"), topic: topic, reason: ("unrecognised phase value; marked executing"), raw: null}]
      + [$in.deferrals[]? | select((.status // "ok") != "ok")
          | {what: ("deferral " + (.row.deferral // "")), reason: (.reason // "disposal check failed"), raw: null}]
      + [$in.side_effects[]? | select((.fact.status // "ok") != "ok")
          | {what: ((.row.action // "") + " " + (.row.target // "")), action: (.row.action // ""), target: (.row.target // ""), reason: (.fact.reason // "read failed"), raw: null}]
      + [($in.owe // null) | select(. != null and (ok(.) | not))
          | {what: "the verdicts owed for Completed milestones", reason: (.reason // "the write failed"), raw: null}]
      + [($in.successor // null) | select(type == "object" and .fact != null and (ok(.fact) | not))
          | {what: "the Run successor row'"'"'s settle", reason: (.fact.reason // "the settle failed"), raw: null}]
      # A koto read of an owner question that timed out or failed is
      # unknown: its row stays as the record has it, and it is listed here,
      # never read as closed (shirabe#2306).
      + [$in.decisions[]? | select(.identity != null and .koto != null and (ok(.koto) | not))
          | {what: ("question `" + .identity + "`"), reason: ("koto not read: " + (.koto.reason // "read failed")), raw: null}]
      + [$in.owed_answers[]? | select(.fact != null and (ok(.fact) | not))
          | {what: ("answer to `" + .identity + "`"), reason: ("koto not read: " + (.fact.reason // "read failed")), raw: null}]
      + [$in.answers[]? | select(.owed != true and .koto != null and (ok(.koto) | not))
          | {what: ("answer to `" + .identity + "`"), reason: ("koto not read: " + (.koto.reason // "read failed")), raw: null}]
      # A findings read that failed is unknown, never none open.
      + [($in.findings // null) | select(type == "object" and (ok(.) | not))
          | {what: ("the misbehavior findings of " + (.repo // "the scope repository")), reason: (.reason // "read failed"), raw: null}])
  }
  # The misbehavior findings open in the scope repository, as the pass read
  # them. No read in the facts, no key, so the report reads as before.
  + ($in.findings // null
     | if type == "object" then
         {findings: {repo: (.repo // ""), lines: (if ok(.) then [(.lines // [])[] | strings] else [] end),
                     grade: grade_of(.), reason: (if ok(.) then "" else (.reason // "read failed") end)}}
       else {} end)
  # The chain facts the deferrals were judged against, carried for the later
  # readers of the seal; a facts document without them gets no key, so its
  # report reads as it did before.
  + ($in.chain | if type == "object" and (.start | type == "string") and (.back_to == null or (.back_to | type == "string"))
                 then {chain: {start, back_to}} else {} end)
  # A Run successor row still pending after the pass: its line, after the
  # Scope line. No pending row, no key, so the report reads as before.
  + ($in.successor.pending // null
     | if type == "object" and (.sentence | type) == "string" and .sentence != ""
       then {successor: {row: (.row // ""), status: (.status // ""), topic: (.topic // ""), session: (.session // ""),
                         line: ("Successor pending: " + .sentence)}}
       else {} end)
  # The one-time notice that the grant-first rule is in force, on the first
  # start report of the run only. No flag, no key, so the report reads as before.
  + (if $in.grant_first_notice == true then {grant_first_notice: $grant_first_line} else {} end)
  # What a takeover set aside and nobody has settled.
  + ([$in.set_aside[]? | strings] | if length == 0 then {} else {set_aside: .} end)
  # The parent, as the start read found it. None, no key.
  + ($in.parent // null
     | if type == "object" and (.line | type) == "string" and .line != ""
       then {parent: {line: (.line | gsub("[[:cntrl:]]"; " ")), relation: (.relation // null), source: (.source // null)}}
       else {} end)
  # The parent-word rows set since the last start report. None, no key.
  + ($in.parent_words // [] | if length == 0 then {} else {parent_words: .} end)
  # The inferred rule rows no person has reviewed, each until a confirm,
  # change or retire marks it. None, no key, so the report reads as before.
  + ([$in.inferred_review[]? | select(type == "object" and (.standing | type) == "string" and (.standing | test("^s[1-9][0-9]*$")))
      | {standing, what: (.what // "" | tostring), rule_kind: (.rule_kind // "standing" | tostring)}]
     | if length == 0 then {} else {inferred_review: .} end)
| .waiting = (
    [.holdings[] | select(.next_code == "land" or .next_code == "held") | {topic, why: .next, grade: "inferred"}]
    + [.side_effects[] | select(.action == "merge" and .code == "not_confirmed") | {topic: .target, why: "merge not confirmed", grade: "inferred"}])
| def status_of: .phase
      + (if .phase_flag then ", but its pull request changes paths outside docs/" else "" end)
      + "; " + .state + " (" + .grade.state + ")"
      + (if .merge_state != null then ", merge state " + .merge_state else "" end)
      + (if .leg != null then "; leg " + .leg + " (" + .grade.leg + ")" else "" end)
      + (if .board != null then "; board " + .board + " (" + .grade.board + ")" else "" end)
      + "; read " + (.read_at // "not read")
      + (if .source == "handoff" then "; row as written by the previous rotation" else "" end);
  # A holding with no pull request yet reads "none yet": a pull request still
  # applies to it. N/A is only for a cell that cannot apply.
  def row($kind): {kind: $kind, unit: .unit, session: .topic, pr: (.pull_request // "none yet"), status: status_of, next: .next};
  # koto'"'"'s read of an entry'"'"'s question (shirabe#2306): closed only on a read
  # that succeeded and said so; a read that failed is unknown, and the row
  # stays where the record puts it.
  def kok: .koto != null and (.koto.status // "") == "ok";
  def qclosed: .identity != null and kok and .koto.open == false;
  def qunread: .identity != null and .koto != null and (kok | not);
  def unread_note($f): "koto not read (" + ($f.reason // "read failed") + ")";
  # An entry held by a question has no Recommendation in the record: its
  # options and recommendation are koto'"'"'s. The cell gives koto'"'"'s own
  # wording when the read brought it (reconcile-check.sh escalated,
  # shirabe#2333), and otherwise names the question rather than print an
  # empty option.
  def rec_cell: (if .reason != "" then ", because " + .reason else "" end) as $why
    | (if kok then (.koto.wording // null) else null end) as $w
    | if ($w | type) == "object" and ($w.recommendation | type) == "string" and ($w.reason | type) == "string" then
        "recommended: " + $w.recommendation + ", because " + $w.reason
      elif ($w | type) == "object" and ($w.need | type) == "string" and ($w.needed | type) == "string" then
        "needed (" + $w.need + "): " + $w.needed
      elif ((.recommendation // "") | test("^\\s*$") | not) then "recommended: " + .recommendation + $why
      elif .identity != null then "options and recommendation in question `" + .identity + "`" + $why
      else "no recommendation recorded" + $why end;
  def answer_unit: "answer to `" + .identity + "`";
  def owed_done: .fact != null and (.fact.status // "") == "ok" and (.fact.state == "recorded" or .fact.state == "already_answered" or .fact.state == "ended");
  .owner_answers = [.owed_answers[] | select(owed_done)
      | answer_unit + ": " + (if .fact.state == "recorded" then "recorded in koto by this pass"
          elif .fact.state == "ended" then "not recorded from here, and the question closed since: " + (.fact.cause // "") else "koto already held it" end) + "; its Work row left"]
  # An answer that has to be given again waits on the person. Its state comes
  # from the attempt of this pass or, when that did not read it, from the
  # Next line of the row, in the words owed-answer.sh writes for that state. A
  # fact of owed can stand beside that line when another attempt held the lock.
  # The status it gets there, or null for one that waits on nobody.
  | def asks: (.fact.state // "") as $s
      | (if $s == "" or $s == "owed" then .next // "" else "" end) as $n
      | if $s == "ask_again" or ($n | startswith("answer it again: ")) then "decide again"
        elif $s == "elsewhere" or ($n | startswith("answer this on ")) then "answer on another machine"
        elif $s == "place_unread" or ($n | test("^your answer \\(.*\\) (can\u0027t be recorded here: |couldn\u0027t be recorded after )")) then "answer not recorded"
        else null end;
  # The question in the words its decision entry has, else by identity.
  def asked_unit($ds): .identity as $i
      | ([$ds[] | select(.identity == $i) | .question | strings | select(. != "")][0]) // ("question `" + $i + "`");
  .decisions as $ds
  # A question the owner has answered, with that answer owed to koto, waits on
  # koto rather than on them: its owed row says so, under Ongoing. One asked
  # again has its own row under Blocked on you, in place of that of its entry.
  | [.owed_answers[] | select(owed_done | not) | .identity] as $oids
  | def owed: . as $d | $d.identity != null and any($oids[]; . == $d.identity);
  .table = (
    [.holdings[] | select(.next_code == "land" or .next_code == "held") | row("Ready to merge")]
    # A person is asked only about an escalated decision entry or a step the
    # workspace reserves for one. A holding whose pull request was closed is
    # a call for the coordinator (it holds the dispatch), so it stays Ongoing,
    # and a coordinator that cannot make it raises a decision entry for it.
    + [.decisions[] | select(.target == "a person" and (qclosed | not) and (owed | not))
       | {kind: "Blocked on you", unit: .question, session: null, pr: null,
          status: ("decide" + (if qunread then "; " + unread_note(.koto) else "" end)),
          next: rec_cell}]
    # CI that GitHub never started waits on whoever holds the account.
    + [.holdings[] | select(.next_code == "not_run") | row("Blocked on you")]
    + [.side_effects[] | select(.action == "merge" and .code == "not_confirmed")
       | {kind: "Blocked on you", unit: null, session: null, pr: .target, status: "merge not confirmed",
          next: ("confirm the merge" + (if (.reason // "") != "" then ": " + .reason else "" end))}]
    + [.holdings[] | select(.next_code == "wait" or .next_code == "fix_ci" or .next_code == "read_again" or .next_code == "decide" or .next_code == "replace_leg") | row("Ongoing")]
    + [.decisions[] | select(.target != "a person" and (qclosed | not))
       | {kind: "Ongoing", unit: .question, session: null, pr: null,
          status: ("with `" + (.target | sub("^coordinator "; "")) + "` for a decision"), next: null}]
    # A question koto shows closed waits on nobody: the record settles its
    # entry at its next decision step.
    + [.decisions[] | select(qclosed)
       | {kind: "Ongoing", unit: .question, session: null, pr: null,
          status: ("closed in koto" + (if (.koto.outcome // "") != "" then " (" + .koto.outcome + ")" else "" end)),
          next: "the record settles it at its next decision step"}]
    + [.owed_answers[] | select((owed_done | not) and asks != null)
       | {kind: "Blocked on you", unit: asked_unit($ds), session: null, pr: null,
          status: (asks + (if .fact != null and (.fact.status // "") != "ok" then "; " + unread_note(.fact) else "" end)),
          next: (.fact.next // .next)}]
    # An owner answer koto has not recorded yet: owed, never dropped.
    + [.owed_answers[] | select((owed_done or asks != null) | not)
       | {kind: "Ongoing", unit: answer_unit, session: null, pr: null,
          status: ("owner answered; "
                   # One statement for a write whose outcome is unknown; the
                   # cause, which quotes the command, stays in the Next line.
                   + (if (.fact.status // "") == "ok" and .fact.state == "unconfirmed"
                      then "not confirmed as recorded in koto, since the write\u0027s outcome isn\u0027t known" else "not recorded in koto" end)
                   + (if .fact != null and (.fact.status // "") == "ok" then
                        (if (.fact.tries // null) != null then " (tries \(.fact.tries)" + (if (.fact.cause // "") != "" and .fact.state != "unconfirmed" then ", last " + .fact.cause else "" end) + ")" else "" end)
                        + (if .fact.state == "waiting_session" then "; its retry waits on the session the owner answered in"
                           elif .fact.state == "withdrawn" then "; koto shows it withdrawn while the answer was owed"
                           elif .fact.state == "closed" then "; koto shows it closed, not shown to hold this answer"
                           elif .fact.state == "needs_reading" then "; not retried until the coordinator reads what was typed after it"
                           elif .fact.state == "no_retry" then "; nothing is retried, since no retry is stored"
                           elif .fact.state == "kept" then "; koto refused it, and it is kept on this machine"
                           else "" end)
                      elif .fact != null then "; " + unread_note(.fact) else "" end)),
          next: (.fact.next // .next)}]
    # A standing answer row whose question koto still shows open, with no
    # owed-answer row retrying it.
    + [.answers[] | select(.koto != null and (.koto.status // "") == "ok" and .koto.open == true)
       | {kind: "Ongoing", unit: answer_unit, session: null, pr: null,
          status: "answered here, still open in koto; nothing retries it",
          next: "nothing to do: the coordinator still has to record your answer in koto"}])
'

if [ "$SCHEMA" = coordinate-reconcile-report/v1 ]; then
    if ! printf '%s' "$INPUT" | jq -e '(.header | type) == "object" and ([.changes, .holdings, .waiting, .nowhere_else, .side_effects, .deferrals, .not_verified] | all(type == "array"))' >/dev/null 2>&1; then
        echo "$PROG: the report document is malformed" >&2
        exit 65
    fi
    REPORT=$INPUT
else
    # A facts document that passes the schema check but can't be built is
    # malformed input too, so it shares exit 65.
    REPORT=$(printf '%s' "$INPUT" | jq -c "$REPORT_JQ") || { echo "$PROG: could not build the report" >&2; exit 65; }
fi

if [ "$MODE" = json ]; then
    printf '%s\n' "$REPORT"
    exit 0
fi

# The rendering. Section order is fixed; an empty section reads "None.". With
# --record-line the record line is the third line, as given: it is never
# rewritten, so it reads the same as the line coordinate-report.sh prints.
printf '%s' "$REPORT" | jq -r --arg rl "$RECORD_LINE" '
def section($title; $lines): "## " + $title, (if ($lines | length) == 0 then "None." else $lines[] end), "";
# What the human reads: a worker (session) name is inline code, a pull request
# or issue reference is a link, and no commit hash appears.
def code: "`" + . + "`";
.header.repo as $repo
| def refs($kind): . as $r
    | ([$r | capture("^(?:(?<o>[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+))?#(?<n>[0-9]+)$")] | first) as $c
    | if $c == null or (($c.o // $repo) == null) then $r
      else "[#\($c.n)](https://github.com/\($c.o // $repo)/\($kind)/\($c.n))" end;
  def urllink: . as $u | ([$u | capture("/(pull|issues)/(?<n>[0-9]+)$")] | first) as $c
    | if $c == null then $u else "[#\($c.n)](\($u))" end;
  def who: if test("^([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)?#[0-9]+$") then refs("pull") else code end;
  def with_topic($t): if $t == null then . else split($t) | join($t | code) end;
"# Reconcile report",
"",
(if $rl == "" then empty else ($rl, "") end),
((
(if .header.handoff_date == null then "" else " on \(.header.handoff_date)" end) as $on
| "Scope: \(.header.scope). Record written \(.header.written // "at a time it does not state"); reconciled \(.header.reconciled_at)."
  + (if .header.source == "handoff" then " Rows as written by the previous rotation\($on)."
     elif .header.source == "record and handoff" then " Rows marked as the previous rotation'"'"'s are as it wrote them\($on)."
     else "" end)
  + (.header.import as $im
     | if ($im | type) != "object" or ($im.source_session | type) != "string" or $im.source_session == "" then ""
       else " This run was imported from session \($im.source_session | code)"
         + (if ($im.source_workspace | type) == "string" and $im.source_workspace != "" then " in workspace \($im.source_workspace | code)" else "" end)
         + (if ($im.template_hash | type) == "string" and $im.template_hash != "" then ", compiled from template \($im.template_hash | code)" else "" end)
         + "." end)
  + (if .header.plugin_root == "inside" then " The reconcile scripts ran from inside the repository being worked on."
     elif .header.plugin_root == "outside" then " The reconcile scripts ran from outside the repository being worked on."
     else "" end),
(if (.successor.line // null) | type == "string" then .successor.line else empty end),
(if (.grant_first_notice // null) | type == "string" then .grant_first_notice else empty end),
(if (.parent.line // null) | type == "string" then "Parent: " + .parent.line else empty end),
"",
(if ((.parent_words // []) | length) > 0 then
   section("Parent'"'"'s word since the last start";
     ["Each row below is a message the parent, or a session named in its place, sent this session, or an answer in which the person named that session.", ""]
     + [.parent_words[] | "- \(.standing | code) (\(.on | gsub("[\n\r]"; " "))), from \((.source | sub("^parent "; "")) | code), set \(.set): \"\(.what | gsub("[\n\r]"; " "))\""])
 else empty end),
section("Changed since then"; [.changes[] | "- \(.topic | code): "
    + (if .what == "head moved" then "head moved past the verified head"
       elif .what == "branch tip differs" then "branch tip differs from the pull request head"
       elif .what == "dispatch status" then "settled: record said dispatching, the worker is live, and the record now says dispatched"
       elif .what == "successor row" then "the Run successor row settled: record said \(.recorded | code), now \(.live | code)"
       elif .what == "verdict owed" then "verdict owed: the roadmap reads it Completed and the record owed no verdict for it, so the record now owes its verdict and pick offers it"
       elif .what == "leg relegged" then "re-legged: its session came here with the import, so the record now says \(.live | code) in place of \(.recorded | code)"
       elif .what == "leg unwatchable" then "reports by message: its leg \(.recorded | code) cannot be watched from this host, so the record now says message; re-brief the worker (dispatch-worker.sh --rebrief) so its brief gives this coordinator'"'"'s address and names this run as the dispatcher it records"
       elif .what == "pull request appeared" then "pull request appeared: record said none yet, now \(.live | urllink)"
       elif .what == "pull request repository" then "pull request is in \(.live | code), not the holding'"'"'s repository \(.recorded | code); it was read there"
       elif .what == "pull request ambiguous" then "pull requests appeared: record said none yet, now \(.live | split(", ") | map(urllink) | join(", "))"
       else "\(.what): record said \(.recorded), now \(.live)" end)
    + " (written \(.written); \(.grade))."]),
# The one table a person reads: four kinds in a fixed order, N/A where a
# column does not apply.
def cell: if . == null or . == "" then "N/A" else gsub("[|]"; "\\|") end;
def prcell: if . == null or . == "" then "N/A" elif startswith("[") then . else refs("pull") end;
"## Where things stand",
"| Kind | Unit | Session | PR | Status | Next or needs |",
"|---|---|---|---|---|---|",
(.table[] | "| \(.kind) | \(.unit | cell) | \(if .session == null then "N/A" else (.session | code) end) | \(.pr | prcell) | \(.status | cell) | \(.next | cell) |"),
"| Waiting to be assigned | N/A | N/A | N/A | not read by reconcile | the scope read after this report lists it, in assignment order |",
"",
(if ((.owner_answers // []) | length) > 0 then section("Owner answers"; [.owner_answers[] | "- " + . + "."]) else empty end),
(if ((.set_aside // []) | length) > 0 then
   section("Set aside at a takeover, not settled yet";
     ["This version couldn'"'"'t read each item below, so it is in no section above; its value is in `coord/set-aside.json`. Settle each from GitHub and this host before any dispatch, merge or close: a holding'"'"'s worker may still be running, so look in `niwa list` before its unit is dispatched again. Then `set-aside.sh --session <run> --settle <item>`; a settled item is not listed again.", ""]
     + [.set_aside[] | "- \(code)"])
 else empty end),
(if ((.inferred_review // []) | length) > 0 then
   section("Inferred rules awaiting review";
     ["Each row below was inferred from a brief and no person has reviewed it. Confirm, change or retire each with `state-stored-set.sh --review <id> confirm|change|retire --by <who>`; a reviewed row is not listed again, and confirming one grants nothing.", ""]
     + [.inferred_review[] | "- \(.standing | code) (\(.rule_kind)): \(.what | gsub("[\n\r]"; " "))"])
 else empty end),
(if (.findings // null) | type == "object" then
   .findings as $fd
   | section("Misbehavior findings";
       if $fd.grade == "measured" then
         [$fd.lines[] | . as $l | ([$l | capture("^(?<p>skipped )?#(?<n>[0-9]+)(?<r>.*)$")] | first) as $c
          | "- " + (if $c == null then $l else ($c.p // "") + ("#" + $c.n | refs("issues")) + $c.r end) + " (measured)."]
       else ["- Not read: " + $fd.reason + " (not verified)."] end)
 else empty end),
section("Exists nowhere else"; [.nowhere_else[] | "- \(.topic | code): \(.why); \(.inventory) (\(.grade))."]),
section("Side effects"; [.side_effects[] | . as $se | "- \(.action) \(.target | refs(if $se.action == "merge" then "pull" else "issues" end)): \(.verdict)" + (if .reason != "" then " (\(.reason))" else "" end) + " (\(.grade))."]),
section("Undisposed deferrals"; [.deferrals[] | "- \(.deferral) (raised \(.raised)): \(.reason)"
    + (if (.why // "") != "" then "; open because " + ({"empty": "it has no disposition", "malformed": "its disposition is malformed",
         "carried-before-chain-start": "it was carried before the chain start", "decide-by-passed": "its decide-by has passed"}[.why] // .why) else "" end)
    + " (\(.grade))."]),
section("Disposed deferrals"; [(.deferrals_disposed // [])[] | "- \(.deferral) (raised \(.raised)): "
    + (if .how == "raised this run" then "raised in this run, so not a predecessor'"'"'s to dispose of" else .how end)
    + " (\(.grade))."]),
(if .reasoning != null then
  section("Predecessor'"'"'s reasoning";
    [if .reasoning.status == "present" then "The previous rotation'"'"'s reasoning is in \(.reasoning.key), as its view; nothing here re-checked it."
     else "No reasoning was received from the previous rotation." end])
 else empty end),
section("Not verified"; [.not_verified[] | . as $e
    | "- \(if $e.target != null then "\($e.action) \($e.target | refs(if $e.action == "merge" then "pull" else "issues" end))" else ($e.what | with_topic($e.topic)) end): \($e.reason)"
    + (if ($e.raw // "") != "" then "\n\n  ```\n  \($e.raw)\n  ```" else "" end)])
) | gsub("(?<![0-9a-f])[0-9a-f]{40}(?![0-9a-f])"; "<commit>"))
'

