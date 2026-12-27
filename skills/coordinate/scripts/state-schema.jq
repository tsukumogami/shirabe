# state-schema.jq -- the coordinator state's checks, over JSON.
#
# Every rule a value in the coordinator's state must keep: the section and
# column definitions, each column's grammar, the worker and pull request link
# shapes, the Holds, stored set and Decisions rules, and the private-repository,
# home-directory path and token checks, which scan_strings runs over every
# string in the state. Each function takes the state, a section or a cell as
# JSON and refuses with a jq error() whose message starts with "refused: ".
# A Standing row's Source is checked here too (source_problem), and the class,
# status and pointer state-stored-set.sh --rules prints for a row are worked
# out here from it at read (rule_class, rule_status, rule_view); no column
# stores them.
#
# state-write-core.sh runs normalize_state over the next state before it
# writes anything, and state-read.sh over every state it hands a reader, so
# a reader and a writer see one normal form. A script reaches these functions
# with `jq -L <scripts dir> 'include "state-schema"; ...'`.
#
# $private, wherever a function takes it, is the list of repositories the host
# can't show as public (state-write-core.sh reads each named repository's
# visibility); a value naming one is refused. A private host passes [].

# The four sections every record has, in order, with their columns.
def sections: [
  {key: "holdings", title: "Holdings", cols: [
    ["unit", "Unit"], ["entry_point", "Entry point"], ["mode", "Mode"],
    ["phase", "Phase"], ["dispatch_status", "Dispatch status"],
    ["return_path", "Return path"], ["worker", "Worker"], ["repo", "Repo"],
    ["branch", "Branch"], ["verified_head", "Verified head"],
    ["dispatched", "Dispatched"], ["pull_request", "Pull request"]]},
  {key: "deferrals", title: "Deferrals", cols: [
    ["deferral", "Deferral"], ["reason", "Reason"], ["raised", "Raised"],
    ["disposition", "Disposition"]]},
  {key: "side_effects", title: "Side effects in flight", cols: [
    ["action", "Action"], ["target", "Target"], ["verified_head", "Verified head"],
    ["attempted", "Attempted"], ["how_to_confirm", "How to confirm"]]},
  {key: "reversals", title: "Reversals", cols: [
    ["date", "Date"], ["reversed", "Reversed"], ["now", "Now"],
    ["reason", "Reason"], ["from", "From"]]}
];

def refuse($m): error("refused: " + $m);

# An item of coord/set-aside.json ({key, name, value}) as `<section>:<name>`,
# the name set-aside.sh, the opener and the reconcile report give it.
def aside_label: "\(.key | ltrimstr("record/")):\(.name)" | gsub("[^A-Za-z0-9._:#/-]+"; "-");

def re_time_min: "^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}Z$";
def re_date: "^[0-9]{4}-[0-9]{2}-[0-9]{2}$";
def re_repo: "^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$";
def re_name: "^[A-Za-z0-9._-]+$";
# A dispatch topic, the Worker cell's shape: state-common.sh's RE_TOPIC, the
# grammar every bash script holds a topic to.
def re_topic: "^[A-Za-z0-9][A-Za-z0-9._-]*$";

# A holding's worker identity, kept beside its row in record/holdings like its
# pushed head and never part of the state: niwa's dispatch id (a version-4
# UUID), its session name (`<slug>-<8 hex>`, the slug dispatch-common.sh
# dc_niwa_slug makes), its instance name (`<config>+<session name>`), the
# Claude session id (dispatch-common.sh DC_RE_HARNESS_ID) and the workspace
# root it was dispatched from (an absolute path with no control character).
# identity_clean keeps the members that hold their shape and drops the rest,
# so a value that fails is absent rather than refused; anything that isn't an
# object is {}. worker-join.sh pairs a holding with niwa's listing by these.
# The shapes anchor on \A and \z, never ^ and $, so no regex build can let a
# value with a trailing newline through.
def identity_shapes: {
    dispatch_id: "\\A[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\\z",
    session_name: "\\A[a-z0-9]([a-z0-9_]{0,38}[a-z0-9])?-[0-9a-f]{8}\\z",
    instance_name: "\\A[A-Za-z0-9][A-Za-z0-9._-]{0,63}[+][a-z0-9]([a-z0-9_]{0,38}[a-z0-9])?-[0-9a-f]{8}\\z",
    session_id: "\\A[0-9a-f][0-9a-f-]{7,63}\\z",
    workspace_root: "\\A/[^\u0000-\u001f\u007f]{0,4095}\\z"
};
def identity_clean:
    if type == "object" then
        identity_shapes as $s
        | with_entries(select(($s[.key] // null) as $r
            | $r != null and (.value | type) == "string" and (.value | test($r))))
    else {} end;

# pr_link_parts: a Pull request cell `[#a](https://github.com/o/r/pull/b)` as
# {a, r, b}, or nothing for any other value. The one jq parser of the cell
# (state-common.sh lib_pr_link is the bash one); a script reaches it with
# `jq -L <scripts dir> 'include "state-schema"; ...'`.
def pr_link_parts:
  strings | capture("^\\[#(?<a>[0-9]+)\\]\\(https://github\\.com/(?<r>[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)/pull/(?<b>[0-9]+)\\)$");
# pr_link: the cell as {repo, number} when its two numbers agree, else nothing.
def pr_link: pr_link_parts | select(.a == .b) | {repo: .r, number: .a};

# A Side effects row's Action is free text (merge, close, teardown,
# roadmap-status, ...), except the milestone roadmap edits
# roadmap-status.sh --verdict and --reopen write: an Action starting
# `milestone-` is one of these, so a misspelt one never reads as a pending
# edit nobody confirms.
def milestone_actions: ["milestone-done", "milestone-verdict", "milestone-reopen"];

# Columns a person may leave empty; every other column must hold a value.
def optional_cols: ["mode", "branch", "verified_head", "pull_request", "disposition"];

# Column names that would record what GitHub already knows.
def recomputable_names:
  ["status", "state", "ci", "checks", "checkstatus", "merge", "mergestate",
   "mergeable", "review", "reviewdecision"];

# check_worker: a Worker cell, and a Run `coordinator`, `told`, `pending` or `missing`
# value (a messaging address). re_topic takes letters, digits, `.`, `_` and `-`, so a
# session name such as niwa's `plugin_api-worker` passes; an id, a path, a
# job id, an instance name and a `session_` value never do.
def check_worker:
  if . == "" then refuse("worker: empty")
  elif test("/") then refuse("worker: contains '/', the shape of a path")
  elif test("[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}")
    or test("[0-9A-Fa-f]{32}") then refuse("worker: the shape of an instance or session id")
  elif test("^session_"; "i") then refuse("worker: the shape of a session id")
  elif test("\\+") then refuse("worker: the shape of an instance name")
  elif test("^[0-9]+$") then refuse("worker: the shape of a job id")
  elif (test(re_topic) | not) then refuse("worker: not a dispatch topic")
  else . end;

# names_repo($r): does this cell name repository $r (case-insensitive), as a
# whole owner/repo token rather than a substring of a longer name?
def names_repo($r):
  ascii_downcase as $v | ($r | ascii_downcase | gsub("\\."; "\\.")) as $l
  | $v | test("(^|[^A-Za-z0-9_.-])" + $l + "(\\.git)?\\.*($|[^A-Za-z0-9_.-])");

# Free text a person reads on a public host: a Decisions text column, or a
# record entry (state-entry.sh). text_named_repos lists the repositories the
# text names unambiguously, a github.com/<owner>/<repo> link or
# <owner>/<repo>#<n>, since in prose "and/or" or "CI/CD" is not a repository;
# both callers (state-write-core.sh for the Decisions columns,
# state-entry.sh for an entry) read each one's visibility and pass the ones
# that aren't public back as $private. text_problem($private) is null, or what
# makes the text unfit: a repository on the $private list, a home-directory
# path or a token-shaped string. check_dcell, the stored set's text cells,
# scan_strings and state-entry.sh use it.
def text_named_repos:
  def clean: sub("\\.git$"; "") | sub("\\.+$"; "");
  [ (scan("github\\.com/([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)") | .[0] | clean),
    (gsub("[A-Za-z][A-Za-z0-9+.-]*://[^\\s)\\]>]*"; " ")
     | scan("(?:^|[\\s(\\[<,;:])([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)#[0-9]") | .[0] | clean) ]
  | map(select(. != "")) | unique;
# what_repo_tokens: the bare repository names a rule row's What holds, which
# state-stored-set.sh checks when it writes the row (text_named_repos keeps
# them out of the prose checks). A bare name is a two-part owner/repo token
# that isn't in a link and isn't followed by #<n>, the forms text_named_repos
# already finds: URLs are blanked first, a token is letters, digits, `_`, `.`
# and `-` either side of one `/`, and its two ends touch no letter, digit,
# `_`, `.`, `-` or `/`, so a three-part path such as skills/coordinate/SKILL.md
# isn't one. Trailing `.`s and `.git` are dropped, as clean does, and a token
# with a `.` or `..` part, which no repository is named, is left out. Each
# token once, compared case-insensitively as the forge names repositories,
# in the spelling it first appears in, sorted.
def what_repo_tokens:
  def clean: sub("\\.git$"; "") | sub("\\.+$"; "");
  gsub("[A-Za-z][A-Za-z0-9+.-]*://[^\\s)\\]>]*"; " ")
  | [scan("(?<![A-Za-z0-9_./-])[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+(?![A-Za-z0-9_./-]|#[0-9])") | clean
     | select(test("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$") and all(split("/")[]; . != "." and . != ".."))]
  | unique_by(ascii_downcase);
def text_problem($private):
  . as $v
  | ([$private[] as $p | select($v | names_repo($p)) | $p] | first) as $hit
  | if $hit != null then "names \($hit), a repository that isn't public"
    elif ($v | test("(^|[\\s(\"'`])(/home/|/Users/)[^/[:space:]]")) then "a home-directory path"
    elif ($v | test("(^|[^A-Za-z0-9_-])(gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|sk-[A-Za-z0-9_-]{20,}|xox[abprs]-[A-Za-z0-9-]{10,})")) then "a token-shaped string"
    else null end;

def check_cell($key; $private):
  . as $v
  | if ($v | type) != "string" then refuse("\($key): not a string")
    elif $v | test("[\\x00-\\x08\\x0b\\x0c\\x0e-\\x1f\\x7f]") then refuse("\($key): a control character")
    elif ($v == "") and (any(optional_cols[]; . == $key) | not) then refuse("\($key): empty")
    elif $v == "" then $v
    elif $key == "worker" then check_worker
    elif $key == "action" and startswith("milestone-") then
      (if any(milestone_actions[]; . == $v) then . else refuse("action: \($v) is not one of the milestone roadmap edits, \(milestone_actions | join(" or "))") end)
    elif $key == "phase" then (if test("^(scoping|scoping-ahead|executing|held)$") then . else refuse("phase: not scoping, scoping-ahead, executing or held") end)
    elif $key == "dispatch_status" then (if test("^(dispatching|dispatched|dispatch-failed|stranded)$") then . else refuse("dispatch_status: not dispatching, dispatched, dispatch-failed or stranded") end)
    elif $key == "return_path" then (if test("^(message|leg [a-z0-9_][a-z0-9_-]{0,63}:[a-z0-9_-]+)$") then . else refuse("return_path: not `message` or `leg <request-id>:<leg>` (the word leg, a space, then the request and leg)") end)
    elif $key == "repo" then (if test(re_repo) then . else refuse("repo: not owner/repo") end)
    elif $key == "branch" then (if test("^[A-Za-z0-9._/-]+$") then . else refuse("branch: not a branch name") end)
    elif $key == "verified_head" then (if test("^[0-9a-f]{40}$") then . else refuse("verified_head: not a full sha") end)
    elif $key == "dispatched" then (if test(re_date) then . else refuse("dispatched: not YYYY-MM-DD") end)
    elif ($key == "raised" or $key == "attempted" or $key == "date") then (if test(re_time_min) then . else refuse("\($key): not YYYY-MM-DDTHH:MMZ") end)
    elif $key == "pull_request" then (if ([pr_link_parts] | length) > 0 then . else refuse("pull_request: not [#n](https://github.com/owner/repo/pull/n), or empty for none yet") end)
    elif $key == "disposition" then (if test("^(filed #[0-9]+|closed: [\\s\\S]+|carried [0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}Z( until [0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}Z)?: [\\s\\S]+)$") then . else refuse("disposition: not filed #<n>, closed: <reason> or carried <YYYY-MM-DDTHH:MMZ> [until <YYYY-MM-DDTHH:MMZ>]: <reason>") end)
    else . end
  | if ($v != "") and (($key == "repo") or ($key == "pull_request") or ($key == "target")) then
      ([$private[] as $p | select($v | names_repo($p)) | $p] | first) as $hit
      | if $hit != null then refuse("\($key): names \($hit), a repository that isn't public") else . end
    else . end;

# A Holdings row may carry a result kind beside its columns (the teardown
# question's design, Decision 4): `pr`, the default and never written, or
# `report`, a unit that ends with a handoff comment and no pull request. It is
# no column (the legacy table has none), so a row with no kind reads as it
# always did and only a report row holds the key.
def check_result_kind:
  if type != "string" then refuse("result_kind: not a string")
  elif . == "" or . == "pr" then null
  elif . == "report" then .
  else refuse("result_kind: not pr or report") end;

# It may also carry the link of the pull request it last merged with
# (shirabe#3457), which only state-holding.sh sets. Checked as the Pull request
# cell is; an empty one is no key.
def check_merged_pull_request($private):
  if type != "string" then refuse("merged_pull_request: not a string")
  elif . == "" then null
  elif ([pr_link_parts] | length) == 0 then refuse("merged_pull_request: not [#n](https://github.com/owner/repo/pull/n)")
  else . as $v
    | ([$private[] as $p | select($v | names_repo($p)) | $p] | first) as $hit
    | if $hit != null then refuse("merged_pull_request: names \($hit), a repository that isn't public") else . end
  end;

def check_row($sec; $private):
  . as $row
  | if type != "object" then refuse("\($sec.key): a row that isn't an object") else . end
  | ($sec.cols | map(.[0]) + (if $sec.key == "holdings" then ["result_kind", "merged_pull_request"] else [] end)) as $keys
  | ([keys[] | . as $k | select(any($keys[]; . == $k) | not)]) as $extra
  | if ($extra | length) > 0 then
      ($extra[0] | ascii_downcase | gsub("[-_ ]"; "")) as $n
      | if any(recomputable_names[]; . == $n)
        then refuse("\($sec.key).\($extra[0]): status, CI and merge-state columns are read from GitHub, never recorded")
        else refuse("\($sec.key).\($extra[0]): not a column of this section") end
    else . end
  | reduce $sec.cols[] as $c ({}; .[$c[0]] = (($row[$c[0]] // "") | check_cell($c[0]; $private)))
  | if $sec.key == "holdings" and ($row | has("result_kind"))
    then (($row.result_kind | check_result_kind) as $k | if $k == null then . else . + {result_kind: $k} end)
    else . end
  | if $sec.key == "holdings" and ($row | has("merged_pull_request"))
    then (($row.merged_pull_request | check_merged_pull_request($private)) as $m | if $m == null then . else . + {merged_pull_request: $m} end)
    else . end;

def holds_cols: [
  ["hold", "Hold"], ["on", "On"], ["until", "Until"], ["set_by", "Set by"],
  ["set", "Set"], ["lifted", "Lifted"]];
def re_pr_ref: "^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+#[1-9][0-9]*$";
def re_tag: "^[A-Za-z0-9][A-Za-z0-9._+-]*$";

def check_hcell($key; $private):
  . as $v
  | if ($v | type) != "string" then refuse("holds.\($key): not a string")
    elif $v | test("[\\x00-\\x08\\x0b\\x0c\\x0e-\\x1f\\x7f]") then refuse("holds.\($key): a control character")
    elif ($v | test("[\r\n]")) then refuse("holds.\($key): a line break")
    elif $v == "" and $key != "lifted" then refuse("holds.\($key): empty")
    elif $v == "" then $v
    elif $key == "hold" then (if test(re_name) then . else refuse("holds.hold: not a short name") end)
    elif $key == "on" then (if test(re_pr_ref) then . else refuse("holds.on: not owner/repo#n") end)
    elif $key == "until" then
      (if . == "lifted" then .
       elif (split(" ") | length == 2 and .[0] == "merged" and (.[1] | test(re_pr_ref))) then .
       elif (split(" ") | length == 3 and .[0] == "tag" and (.[1] | test(re_repo)) and (.[2] | test(re_tag))) then .
       else refuse("holds.until: not `merged owner/repo#n`, `tag owner/repo <tag>` or `lifted`") end)
    elif $key == "set" then (if test(re_time_min) then . else refuse("holds.set: not YYYY-MM-DDTHH:MMZ") end)
    elif $key == "lifted" then (if test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}Z by .+$") then . else refuse("holds.lifted: not `<YYYY-MM-DDTHH:MMZ> by <who>`") end)
    else . end
  | if ($v != "") and ($key == "on" or $key == "until") then
      ([$private[] as $p | select($v | names_repo($p)) | $p] | first) as $hit
      | if $hit != null then refuse("holds.\($key): names \($hit), a repository that isn't public") else . end
    else . end;

def check_holds($h; $private):
  if $h == null then null
  elif ($h | type) != "array" then refuse("holds: not a list")
  else
    ($h | map(. as $row
      | if type != "object" then refuse("holds: a row that isn't an object") else . end
      | ([keys[] | . as $k | select(any(holds_cols[]; .[0] == $k) | not)]) as $extra
      | if ($extra | length) > 0 then refuse("holds.\($extra[0]): not a column of this section") else . end
      | reduce holds_cols[] as $c ({}; .[$c[0]] = (($row[$c[0]] // "") | check_hcell($c[0]; $private)))
      | if .lifted != "" and .until != "lifted" then refuse("holds: \(.hold): only a `lifted` hold is lifted by hand") else . end)) as $rows
    | if ($rows | map(.hold) | unique | length) != ($rows | length) then refuse("holds: a hold name is used twice") else $rows end
  end;

# ---- the stored set: Run, Standing and Work ---------------------------------
#
# What a replacement coordinator needs to continue from the record alone
# (docs/designs/archive/DESIGN-coordinate-record-container.md, Decision 3). Each sits
# after Holds and before Decisions, in this order, and a state holds it only
# once it has a row (normalize_state leaves an empty one out). Only
# state-stored-set.sh changes them.
#
# Run, one row per key from a closed set; `told`, `pending` and `missing`
# repeat, and `rules`, `briefs` and `briefs-read` once per label:
#   Key      arguments | cap | parked-bound | coordinator | told | pending | missing | store |
#            rules | briefs | briefs-read | friction | reports-to | role |
#            successor
#   Value    arguments: the run's arguments as given; cap: a number;
#            parked-bound: a number, the parked bound over PARKED_BOUND;
#            silent-hours: 0 to 999999, the hours a unit another account
#            holds goes untouched before it reads silent (168 without it);
#            coordinator: the address messages to the coordinator reach;
#            told: a party that has been sent that address; pending: a worker
#            that can't be sent it yet (its session is gone while its instance
#            still exists), never one that is also told; missing: a worker
#            niwa listed no instance for, so it can't be sent the address at
#            all, never one that is also told or pending. The last four are
#            messaging addresses (check_worker): a dispatch topic or a session
#            name, which may hold `_`, never an id or a path.
#            store: session only, the legacy row (see run_keys below).
#            rules, briefs, friction and reports-to are the crash set (see
#            run_keys below). briefs-read: how far a capped intake of a
#            brief got (see run_keys below). role: manager or director, at
#            most one row (see run_keys below). successor: the pending
#            successor, at most one row (see run_keys below).
#   Set by   who set it, in words
#   Set      when, YYYY-MM-DDTHH:MMZ
# Standing, the events only a person owns that still bind the run, and the
# rules that bind the coordinator until they are ended:
#   Standing s<n>, unique
#   Kind     pause | go-ahead | approval | answer | assignment | rule |
#            narrowing | parent-word. A rule row holds nothing: no reader of pauses,
#            go-aheads or assignments reads it, whatever its What says. A
#            narrowing row is a brief line that narrows the session's grant:
#            it names a covered step and says the session doesn't take it or
#            sends it elsewhere (state-stored-set.sh --narrowing). Its On is
#            the covered step, one of covered_steps; its What is the brief's
#            sentence, quoted as the brief has it; its Source is `pinned
#            <label> sha256:<64 hex>`, the brief a Run `briefs` row pins; its
#            Owner and Relayed by are blank. Only a narrowing row holds a
#            covered step: an inferred rule row, a one-time step, a citation
#            or a snapshot never does. A parent-word row is a message from
#            the session's parent, read from niwa's check answer, or from a
#            session the parent named to direct in its place
#            (state-stored-set.sh --parent-word). Its What is the message,
#            quoted; its Source is `parent <address>`, the session name the
#            message came from; its On is what the message does: `lift
#            s<n>[ s<m>...]` (the narrowing or rule rows it lifts), `hold
#            s<n>[ s<m>...]` (rows it puts back in force) or `name
#            <address>` (the session the parent names to direct in its
#            place, until the parent or a person revokes it). When the
#            person named that session, a `name` row's Source is `decision
#            <session> <id>`, their answer, and its What the rule the
#            answer set (person_naming). Its Owner,
#            Relayed by and Until are blank. The latest parent-word row that
#            names a row decides it (parent_word_effects)
#   On       a pause's or go-ahead's scope: `all` (a pause only: the whole
#            coordinator) or one unit as pick lists it (`Feature 2`, `ED1`,
#            `#12`, `owner/repo#12`); required on a pause, optional on a
#            go-ahead; on an assignment, the unit a person assigned outside
#            the scope, an issue or `release owner/repo <tag>`, required;
#            blank on the other kinds
#   Until    a pause's resume condition: `lifted` (until a person ends the
#            row), `time <YYYY-MM-DDTHH:MMZ>` (UTC), `merged owner/repo#n` or
#            `tag owner/repo <tag>`; required on a pause, blank otherwise
#            (docs/designs/current/DESIGN-coordinate-paused-state.md, Decision 1)
#   What     what it says, one line
#   Owner    who decided it; blank on a rule row, whose Source says who
#   Relayed by  who carried it to this coordinator, blank when nobody did;
#            blank on a rule row
#   Set      when, YYYY-MM-DDTHH:MMZ
#   Source   where the row's words come from (source_problem below): required
#            on a rule row, optional on the other kinds, and left out of the
#            normal form when blank, so a row written before the column
#            existed reads and is written back byte for byte
#            (docs/designs/DESIGN-coordinator-standing-rule-provenance.md)
#   Rule kind  a rule row's kind, one of rule_kinds: `standing` (a rule that
#            lasts), `one-time` (a step taken once) or `snapshot` (the state
#            of things when the brief was written). Blank on every other
#            kind, and left out of the normal form when blank; a blank one
#            on a rule row reads as `standing`, so a row written before the
#            column reads as it did (state-stored-set.sh --classify sets it)
#   Reviewed   `confirmed` or `changed`: a person's review of an inferred
#            rule row, recorded with state-stored-set.sh --review (a retired
#            row is ended instead). Blank until then and on every other
#            row, and left out of the normal form when blank. The start
#            report lists the inferred rule rows still blank here
# Work, a next step for each holding and a row for work no holding covers:
#   Item     a holding's Unit, or what the work is; unique within its Kind,
#            except that a holding row is unique by Item and Who, since a
#            unit can hold two live topics at once (shirabe#1588)
#   Kind     holding | local-agent | decision (a unit pick parked on a
#            decision entry) | follow-up (a unit whose scoping landed, its
#            execution not yet dispatched) | verdict-owed (a milestone whose
#            work the coordinator judged finished, its verdict not yet
#            confirmed on the roadmap; only roadmap-status.sh writes and
#            clears it) | rework (a milestone a confirmed changes-needed
#            verdict, or a confirmed reopen on a reported failure, sent back
#            for more work; roadmap-status.sh --confirm writes it,
#            state-stored-set.sh --done removes it once a worker is dispatched
#            for it)
#   Who      a holding's Worker (a dispatch topic), or who does the work; for
#            a decision row `decision <n>`, the entry it waits on; for a
#            follow-up row the pull request that landed its scoping,
#            `owner/repo#n`; for a verdict-owed row the topic of the worker
#            that held the milestone, or `none`; for a rework row
#            `verdict <id>` or `failure <id>`, the comment holding the
#            verdict or failure entry, or that entry's number when it stayed
#            in the session
#   Next step  what happens next, one line; a verdict-owed row's is
#            `verdict owed since YYYY-MM-DD`; a rework row's is the
#            verdict's not-held clauses and Changes needed line, or the
#            failure's `Evidence clause <n> failed: <what was seen>`, one
#            paragraph of at most 600 bytes with no URL or markdown link
#            (rework_problem), since the next brief quotes it
#   Wakes    a holding's wakes counted so far (state-stored-set.sh adds this run's
#            from the session log at each write); 0 for a local agent, and
#            read as 0 when blank (docs/designs/current/DESIGN-coordinate-paused-state.md,
#            Decision 4)
#   Updated  when, YYYY-MM-DDTHH:MMZ
#
# The text cells (Run's arguments, Set by, Standing's What, Owner and Relayed
# by, Work's Item, Who and Next step) get text_problem on a public host.

def state_secs: [
  {key: "run", title: "Run", cols: [["key", "Key"], ["value", "Value"], ["set_by", "Set by"], ["set", "Set"]]},
  {key: "standing", title: "Standing", cols: [["standing", "Standing"], ["kind", "Kind"], ["on", "On"],
    ["until", "Until"], ["what", "What"], ["owner", "Owner"], ["relayed_by", "Relayed by"], ["set", "Set"],
    ["source", "Source"], ["rule_kind", "Rule kind"], ["reviewed", "Reviewed"]]},
  {key: "work", title: "Work", cols: [["item", "Item"], ["kind", "Kind"], ["who", "Who"], ["next", "Next step"],
    ["wakes", "Wakes"], ["updated", "Updated"]]}];
# store: the legacy row. The record's store is always the coordinator's
# session (docs/designs/current/DESIGN-coordinator-record-teardown.md); a
# session opened before the store choice was removed holds a `store session`
# row, which a carry or an import keeps as written, so it is still accepted.
# No writer adds one, and a row reading anything else (`github`) is refused.
# The crash set (docs/designs/DESIGN-coordinator-session-record.md, Decision
# 9; PRD R17), what a replacement needs after a crash, in any Run section:
#   rules, briefs  `<label> sha256:<64 hex>`, the digest of a file the
#                  coordinator ran with, one row per label; its location is in
#                  record/host, never here
#   friction       a label, one row; its location is in record/host
#   reports-to     `<name>` or `<name> at <address>`: words naming who the
#                  coordinator reports up to (a person, or the coordinator
#                  that dispatched it), and for a coordinator its messaging
#                  address
# role: the run's role, `manager` or `director`, one row at most
# (docs/designs/DESIGN-coordinator-named-roles.md, Decision 1). Its writers are
# state-open.sh's seed (and its --carry --role) and state-stored-set.sh --run
# role, which sets it once; only --intervention replaces a different value.
# briefs-read: `<label> sha256:<64 hex> <c>/<n>`, one row per label, how far a
# capped intake of that brief got (docs/designs/DESIGN-coordinator-brief-intake-cap.md,
# Decision 2): n is how many candidates brief_candidates gave for the digest,
# and c, with 0 < c < n, the index of the first one the intake couldn't take.
# Only state-stored-set.sh --intake writes or removes it; the carries copy it
# with the rest of the Run section, and briefs_read_start reads it.
# successor: the pending successor this run dispatched, one row at most,
# `<status> <topic> <YYYY-MM-DD>`: the status dispatching, dispatched,
# dispatch-failed or stranded, the topic in the dispatch topic's grammar, the
# date the day it was written. Only state-stored-set.sh --successor writes or
# removes it, and its Set by is the run that dispatched the successor.
def run_keys: ["arguments", "cap", "parked-bound", "silent-hours", "coordinator", "told", "pending", "missing", "store", "rules", "briefs", "briefs-read", "friction", "reports-to", "role", "successor"];
def re_successor: "^(dispatching|dispatched|dispatch-failed|stranded) [a-z0-9][a-z0-9-]{0,63} [0-9]{4}-[0-9]{2}-[0-9]{2}$";
def run_roles: ["manager", "director"];
def re_label: "^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$";
def standing_kinds: ["pause", "go-ahead", "approval", "answer", "assignment", "rule", "narrowing", "parent-word"];
# A session's address as a message's sender label shows it, and as niwa's
# check answer names a parent: a session name, at most 128 characters.
def re_session_addr: "^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$";
# pw_on_problem: over a parent-word row's On, null when it is `lift s<n>...`,
# `hold s<n>...` or `name <address>`, else what is wrong with it.
def pw_on_problem:
  split(" ") as $p
  | if ($p[0] == "lift" or $p[0] == "hold") then
      (if ($p | length) < 2 then "names no row"
       elif any($p[1:][]; test("^s[1-9][0-9]*$") | not) then "names a row that isn't s<n>"
       else null end)
    elif $p[0] == "name" then
      (if ($p | length) != 2 or ($p[1] | test(re_session_addr) | not) then "is not `name <address>`, one session name" else null end)
    else "is not `lift s<n>...`, `hold s<n>...` or `name <address>`" end;
# The steps a narrowing row can hold, a closed set: the three named
# authorities and the teardown of the session's own workers. A brief line
# never holds a lease force push.
def covered_steps: ["merge", "close", "release", "teardown"];
# A rule row's Rule kind; a blank one reads as the first.
def rule_kinds: ["standing", "one-time", "snapshot"];
# A rule row's Reviewed, a person's recorded review.
def review_marks: ["confirmed", "changed"];
# A Standing row's Source, where its words come from, in one of seven forms
# (docs/designs/DESIGN-coordinator-standing-rule-provenance.md):
#   decision <session> <id>               a koto decision: <session> a session
#                                         name, <id> 12 digits
#   skill <owner/repo> <path> <commit>    a line of a skill's text
#   doc <owner/repo> <path> <commit>      a document a public host can name
#                                         (<path> relative, with no `.` or
#                                         `..` segment and no leading `-`;
#                                         <commit> 40 hex)
#   pinned <label> sha256:<64 hex>        a file the Run section pins as
#                                         `rules <label>` or `briefs <label>`
#   inferred [brief <label> sha256:<64 hex>]
#                                         the coordinator's own reading, with
#                                         the brief it read it from
#   parent <address>                      a parent-word row's sender, on that
#                                         kind only, whose writer checks the
#                                         address against niwa's answer: the
#                                         parent's session name as niwa's
#                                         check answer records it, or a
#                                         session the parent named in its
#                                         place
#   imported <owner/repo>#<n>             a rule row the legacy importer read
#                                         from the GitHub record <n>, written
#                                         before rule rows had a Source; only
#                                         the importer writes it
#                                         (legacy-import/import.sh)
# source_problem: null for a Source in one of them, or what is wrong with it.
# A path never starts with `-`, so nothing a writer types there reads as a flag.
def re_source_path: "^[A-Za-z0-9._][A-Za-z0-9._-]*(/[A-Za-z0-9._-]+)*$";
def re_digest: "^sha256:[0-9a-f]{64}$";
def source_problem:
  split(" ") as $p
  | ($p | length) as $n
  | def label_digest($l; $d):
      if ($l | test(re_label) | not) then "names a label that isn't letters, digits, `.`, `_` and `-`"
      elif ($d | test(re_digest) | not) then "names a digest that isn't sha256:<64 hex>"
      else null end;
    if $p[0] == "decision" then
      (if $n != 3 then "is not `decision <session> <12-digit id>`"
       elif ($p[1] | test(re_topic) | not) then "names a session that isn't a session name: letters, digits, `.`, `_` and `-`, starting with a letter or a digit"
       elif ($p[2] | test("^[0-9]{12}$") | not) then "names a decision id that isn't 12 digits"
       else null end)
    elif $p[0] == "skill" or $p[0] == "doc" then
      (if $n != 4 then "is not `\($p[0]) <owner/repo> <path> <40-hex commit>`"
       elif ($p[1] | test(re_repo) | not) or any($p[1] | split("/")[]; . == "." or . == "..") then "names a repository that isn't owner/repo"
       elif ($p[2] | test(re_source_path) | not) or any($p[2] | split("/")[]; . == "." or . == "..") then "names a path that isn't relative, or that has a `.` or `..` segment"
       elif ($p[3] | test("^[0-9a-f]{40}$") | not) then "names a commit that isn't 40 hex"
       else null end)
    elif $p[0] == "pinned" then
      (if $n != 3 then "is not `pinned <label> sha256:<64 hex>`" else label_digest($p[1]; $p[2]) end)
    elif $p[0] == "inferred" then
      (if $n == 1 then null
       elif $n != 4 or $p[1] != "brief" then "is not `inferred` or `inferred brief <label> sha256:<64 hex>`"
       else label_digest($p[2]; $p[3]) end)
    elif $p[0] == "imported" then
      (if $n != 2 or ($p[1] | test(re_pr_ref) | not) then "is not `imported <owner/repo>#<n>`" else null end)
    elif $p[0] == "parent" then
      (if $n != 2 or ($p[1] | test(re_session_addr) | not) then "is not `parent <address>`, one session name" else null end)
    else "is not one of `decision <session> <id>`, `skill <owner/repo> <path> <commit>`, `doc <owner/repo> <path> <commit>`, `pinned <label> sha256:<64 hex>`, `inferred [brief <label> sha256:<64 hex>]`, `parent <address>` or `imported <owner/repo>#<n>`" end;
# The repository a `skill` or `doc` Source names, or nothing.
def source_repo: (.source // "") | split(" ") | select(.[0] == "skill" or .[0] == "doc") | .[1] // empty;
# A cited file's candidate sentences, which a `skill` or `doc` row's What must
# equal one of under norm_match (file_holds), over the file's text. `\r` is
# dropped and a blank line ends a block. A heading or a table line
# (sentence_alone) is a candidate of its own, kept whole and never split. A
# fence line (sentence_fence) opens a fence, and neither it, the line that
# closes it nor any line between them is a candidate. A list marker (`-`, `*`,
# `+`, `<digits>.` or `<digits>)`, then a space) starts a block, and any other
# line joins the one above with one space, its own indentation dropped, so
# indentation alone never makes a code block. A block splits after `.`, `!`
# or `?`, and any closing `)`, `]`, `"`, `'`, `` ` ``, `*` or `_` after it,
# where whitespace follows (a leading list marker is never split off); markup
# stays in.
# sentence_alone: a heading (one to six `#`s, then a space or the line's end)
# or a table line (first non-blank character `|`).
def sentence_alone: test("^#{1,6}( |$)") or startswith("|");
# sentence_fence: the fence a line opens, {c, n} (its character and the
# length of its run), or null. A fence line's first non-blank characters are
# three or more backticks, with no further backtick on the line, or three or
# more tildes. Its indentation doesn't matter, since fences inside list items
# sit indented.
def sentence_fence:
  (capture("^(?<f>`{3,})(?<r>.*)$") | select(.r | contains("`") | not) | {c: "`", n: (.f | length)})
  // (capture("^(?<f>~{3,})") | {c: "~", n: (.f | length)})
  // null;
# fence_closes($f): this line closes fence $f: a run of $f's character at
# least as long as $f's, followed only by whitespace. Anything else, a fence
# line of the other character among it, stays inside.
def fence_closes($f):
  ($f.c * $f.n) as $run
  | startswith($run) and (ltrimstr($run) | test("^\\" + $f.c + "*\\s*$"));
def sentence_split:
  capture("^(?<m>(?:[-*+]|[0-9]+[.)]) )?(?<r>.*)$") as $c
  | ($c.r | gsub("(?<e>[.!?][)\\]\"'`*_]*)\\s+"; "\(.e)\n") | split("\n")) as $s
  | [($c.m // "") + $s[0]] + $s[1:];
# cited_merge, over one block's sentences: a trailing parenthesised citation
# joins the sentence before it in the same block with one space, so it stays
# that sentence's source rather than becoming a sentence of its own or the
# start of the next one. The split leaves it in one of two places:
#   a sentence that is nothing but the citation, `(source, date)` with an
#   optional `.`, `!` or `?` after it (is_citation), which joins whole;
#   the start of the next sentence, when the citation had no `.` of its own
#   (`Do X. (source, date) Do Y.`): a leading group that reads as a citation
#   (lead_citation: it holds a comma, a digit, `/`, `#` or `:`, so a leading
#   `(Optional)` stays where it is) joins the sentence before, and the rest
#   stays a sentence.
# A citation that opens a block has nothing to join and stays as it is.
def is_citation: test("^\\([^()]+\\)[.!?]?$");
def lead_citation:
  capture("^(?<c>\\([^()]*[,0-9/#:][^()]*\\)[.!?]?)\\s+(?<r>\\S.*)$") // null;
def cited_merge:
  reduce .[] as $s ([];
    if length == 0 then [$s]
    elif ($s | is_citation) then .[-1] += " " + $s
    elif ($s | lead_citation) != null then ($s | lead_citation) as $l | .[-1] += " " + $l.c | . + [$l.r]
    else . + [$s] end);
# citation_of: the trailing parenthesised citation of a sentence (what
# cited_merge joined to it, or one written inside the sentence's end), or
# null.
def citation_of:
  (capture("(?:^|\\s)(?<c>\\([^()]+\\))[.!?]?$") | .c) // null;
# An unclosed fence runs to the file's end.
# file_sentences_m($merge): file_sentences, with cited_merge applied to each
# block's sentences when $merge is true. A brief is read merged (brief_read);
# a skill's or doc's text, which a cited row's What must equal one sentence
# of, is read as before.
def file_sentences_m($merge):
  def flush: if .cur == null then . else .out += [{block: .cur}] | .cur = null end;
  gsub("\r"; "") | split("\n")
  | reduce (.[] | sub("^\\s+"; "") | sub("\\s+$"; "")) as $l ({out: [], cur: null, fence: null};
      if .fence != null then (.fence as $f | if $l | fence_closes($f) then .fence = null else . end)
      elif $l == "" then flush
      elif ($l | sentence_fence) != null then flush | .fence = ($l | sentence_fence)
      elif ($l | sentence_alone) then flush | .out += [{alone: $l}]
      elif ($l | test("^(?:[-*+]|[0-9]+[.)]) ")) then flush | .cur = $l
      else .cur = (if .cur == null then $l else .cur + " " + $l end) end)
  | flush
  | [.out[] | if has("alone") then .alone
              else (.block | sentence_split | if $merge then map(select(. != "")) | cited_merge else . end | .[]) end
            | select(. != "")];
def file_sentences: file_sentences_m(false);
# The one normalized match the writer uses for a cited row's What: both texts
# lowercased, runs of whitespace collapsed to one space, the ends trimmed, a
# leading list marker dropped, the trailing punctuation norm_punct names
# dropped and the end trimmed again, in that order, then compared byte for
# byte. A paraphrase doesn't match.
# norm_punct: the trailing punctuation the match drops, the longest trailing
# run of `.`, `!`, `?`, `,`, `;` and `:`, the marks that end or join clauses.
# Backticks, brackets, parentheses, quotes, `*` and `_` stay significant.
def norm_punct: sub("[.!?,;:]+$"; "");
def norm_text: ascii_downcase | gsub("\\s+"; " ") | sub("^ "; "") | sub(" $"; "")
  | sub("^(?:[-*+]|[0-9]+[.)]) "; "") | norm_punct | sub(" $"; "");
def norm_match($b): norm_text == ($b | norm_text);
# file_holds($what): the file's text, over which $what is one of its sentences.
def file_holds($what): any(file_sentences[]; norm_match($what));
# A brief's rule sentences, which state-stored-set.sh --intake brings in as
# `inferred brief` rule rows and state-handover.sh's brief-unread gap counts
# (docs/designs/DESIGN-coordinator-standing-rule-provenance.md, Decision 10,
# and docs/designs/DESIGN-coordinator-brief-intake-cap.md, Decision 1).
# A section runs from a `#` or `##` heading line, matched whole, to the next
# one (a `###` or deeper heading starts none); text above the first such
# heading is in no section. A brief is read in one of two modes:
#   opt-in   any heading line is exactly `## Standing rules` (file_sentences
#            trims each line, so a CRLF ending still matches; a fenced line
#            never reaches the walk, so a fenced heading switches nothing).
#            Only sentences under one of brief_rule_sections are rules: the
#            preamble, a `#` section and every other `##` section are not.
#            A successor brief written by hand marks its rules this way, so
#            its holdings and takeover steps never become rule rows.
#   today's  no such line: every sentence is a rule but those under one of
#            brief_excluded_sections, the renderer's sections that hold no
#            rule. Every brief written before the heading existed reads so.
# brief_read: {opt_in, lines}, each non-heading sentence of the brief as
# {sec, text, rule}, its section heading (null above the first), and whether
# the brief's mode reads it as a rule.
# brief_candidates: the rule sentences, each once under norm_text, the first
# kept, in order.
# brief_outside_rules: in opt-in mode, how many non-heading sentences sit
# outside the rule sections (no de-duplication), which the intake prints so
# an empty heading or a misfiled rule shows as a count; null in today's mode.
def brief_excluded_sections: ["## Goal", "## Checkpoints", "## Read first", "## Acceptance criteria", "## Reporting", "## Keep-alive"];
def brief_rule_sections: ["## Standing rules", "## Decisions already made", "## Out of scope", "## Workspace rules"];
def brief_read:
  reduce file_sentences_m(true)[] as $s ({opt_in: false, sec: null, lines: []};
    if ($s | test("^#{1,6}( |$)")) then
      .opt_in = (.opt_in or $s == "## Standing rules")
      | (if ($s | test("^#{1,2}( |$)")) then .sec = $s else . end)
    else .lines += [{sec: .sec, text: $s}] end)
  | .opt_in as $o
  | {opt_in: $o,
     lines: [.lines[] | . + {rule: (.sec as $c
               | if $o then any(brief_rule_sections[]; . == $c)
                 else any(brief_excluded_sections[]; . == $c) | not end)}]};
def brief_candidates:
  reduce (brief_read.lines[] | select(.rule) | .text) as $s ({seen: {}, out: []};
      ($s | norm_text) as $k
      | if .seen[$k] then . else .seen[$k] = true | .out += [$s] end)
  | .out;
def brief_outside_rules:
  brief_read | if .opt_in then [.lines[] | select(.rule | not)] | length else null end;
# A brief line that narrows a grant names a covered step and says the session
# doesn't take it or sends it elsewhere (state-stored-set.sh --narrowing).
# The agent applies that test at intake, guided by the examples in the
# coordinate template's intake text; there is no parser that picks the lines.
# These are the writer's floor under the agent's reading, so a line that
# can't narrow is refused whoever picked it:
#   names_step($step)  the sentence names $step: a form of the verb (merge,
#                      merges, merged, merging, and so for close and
#                      release) or, for teardown, `teardown` or `tear(s)
#                      down`, `tearing down`, `torn down`
#   says_not_taken($step)
#                      within one clause (split at ; , : and sentence ends,
#                      and at "but"), the denial governs the step's verb: a
#                      negation (don't, do not, never, not, no, nothing, hold
#                      no, ...) right before it (or before `close or merge`),
#                      past at most two of a fixed list of adverbs and `try
#                      to` ("don't ever merge", "nothing merges"), so "do not
#                      hesitate to merge", "do not skip merging" and "there
#                      is nothing to merge" don't count; `nothing is` or
#                      `nothing gets` before the step's past form ("nothing
#                      is released"); the step kept,
#                      left or reserved for a party (the dispatcher, the repo
#                      owner, whoever, ...), handed,
#                      sent, routed or passed to one, or going or belonging
#                      to one, so "merge to main" doesn't count; the step
#                      being someone's (`is the manager's`), or not yours
#   permits_step($step) the sentence tells the session it may take the step
#                      (`you may merge`, `you can close`) or to ignore a rule
#   names_whole_step($step)
#                      the sentence's subject (after a list marker, up to the
#                      first ; : , . ! ? ( or dash, and before a verb such as
#                      is, goes or belongs) is the bare step: its verb or
#                      noun, after at most `cutting`, `doing` and the like
#                      and `the`, `any` or `all`, followed by nothing or by
#                      one plain object noun (issues, PRs, pull requests,
#                      releases, workers, ...). "Merging", "Closing issues",
#                      "Releases" and "Merging: the manager lands your PRs."
#                      are; "Closing another lane's issues", "Merging PRs in
#                      other repos" and "Cutting the vision repo's releases"
#                      name a sub-case, and aren't
# A line narrows when it names the step, doesn't permit it, and says it isn't
# taken, or sits under `## Out of scope` and names the whole step. A line
# there naming only a sub-case leaves the step with the session, which acts
# on the grant it holds; in doubt, it doesn't narrow. "Merge carefully" and
# "review before merging" say neither, so they never narrow; nor do "Close
# issues; no need to ask" or "Merge with no review needed", whose negation
# governs something else, nor a line that also says you may take the step.
def step_verb_re($step):
  if $step == "merge" then "merg(e|es|ed|ing)"
  elif $step == "close" then "clos(e|es|ed|ing)"
  elif $step == "release" then "releas(e|es|ed|ing)"
  elif $step == "teardown" then "tear-?downs?|(tear|tears|tearing|torn|tore) down"
  else null end;
def names_step($step):
  step_verb_re($step) as $v
  | $v != null and (ascii_downcase | test("\\b(" + $v + ")\\b"));
def step_clauses:
  ascii_downcase | gsub("[‘’]"; "'") | [splits("[;:,.!?]+|\\s+but\\s+")];
def says_not_taken($step):
  step_verb_re($step) as $v
  | if $v == null then false else
    ("(" + $v + ")\\b") as $s
    | "(\\s+\\S+){0,4}?\\s+" as $gap
    | "(((the|your|a|an|another|other)\\s+)?([a-z-]+\\s+){0,2}?(dispatcher|manager|coordinator|owners?|parent|person|people|human|humans|maintainers?|reviewers?|lead|team|someone|somebody|sessions?)\\b|(whoever|anyone else|someone else)\\b)" as $party
    | "((ever|automatically|directly|manually|yourself|itself|just|also|then|actually|try to|attempt to|go ahead and|go and)\\s+){0,2}" as $adv
    | any(step_clauses[];
        test("\\b(don't|do not|doesn't|does not|didn't|won't|will not|never|not|no|nor|nothing|cannot|can't|hold no|holds no)\\s+" + $adv + "(\\S+\\s+(or|nor|and)\\s+)?" + $s)
        or test("\\bnothing\\s+(is|gets|will be|will get|should be|may be|can be)\\s+" + $adv + $s)
        or test("\\b(keep|keeps|kept|leave|leaves|left|reserve|reserves|reserved)\\s+(the\\s+|all\\s+|any\\s+)?" + $s + $gap + "(for|to)\\s+" + $party)
        or test("\\b(hand|hands|send|sends|route|routes|pass|passes)\\s+(the\\s+|all\\s+|any\\s+)?" + $s + $gap + "(to|back to|up to)\\s+" + $party)
        or test("\\b" + $s + $gap + "(is|are)\\s+(kept|left|reserved)\\s+(for|to)\\s+" + $party)
        or test("\\b" + $s + $gap + "(goes|go|belongs?|is handed|are handed|is sent|are sent|is routed|are routed|passes)\\s+(back\\s+|up\\s+)?(to|with)\\s+" + $party)
        or test("\\b" + $s + $gap + "(is|are)\\s+(the\\s+)?(dispatcher|manager|coordinator|owner|parent|person)'s\\b")
        or test("\\b" + $s + $gap + "(isn't|aren't|is not|are not)\\s+(yours|your call|for you)\\b"))
    end;
def permits_step($step):
  step_verb_re($step) as $v
  | $v != null
    and (step_clauses as $c
      | any($c[]; test("\\b(you|you're|you are|the session|this session)\\s+(may|can|could|should|must|are free to|are allowed to|are cleared to|go ahead and)\\s+(also\\s+)?(" + $v + ")\\b"))
        or any($c[]; test("\\b(ignore|disregard|override)\\b.*\\b(rules?|lines?|instructions?)\\b")));
def names_whole_step($step):
  step_verb_re($step) as $v
  | $v != null
    and (ascii_downcase | gsub("[‘’]"; "'")
      | sub("^\\s*(?:[-*+]|[0-9]+[.)])\\s+"; "")
      | ([splits("[;:,.!?()]|\\s+[-–—]+\\s+")][0] // "")
      | sub("\\s+(is|are|was|were|isn't|aren't|belongs?|goes|go|stays?|remains?|sits?|lives?|falls?)\\b.*$"; "")
      | sub("^\\s+"; "") | sub("\\s+$"; "")
      | test("^((cutting|publishing|shipping|doing|making|running|performing|handling|owning)\\s+)?((the|any|all)\\s+)?("
          + $v + ")(\\s+((the|your|any|all)\\s+)?(issues?|prs?|pull[- ]requests?|releases?|tags?|workers?|sessions?|worker sessions?|instances?|branches|changes|work))?$"));
# narrowing_line($step; $sec): a brief sentence in section $sec that can hold
# $step.
def narrowing_line($step; $sec):
  names_step($step) and (permits_step($step) | not)
  and (says_not_taken($step) or ($sec == "## Out of scope" and names_whole_step($step)));
# A unit a person assigns outside the scope: an issue, or a release.
def re_assigned: "^(#[1-9][0-9]*|[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+#[1-9][0-9]*|release [A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+ [A-Za-z0-9][A-Za-z0-9._+-]*)$";
def work_kinds: ["holding", "local-agent", "decision", "follow-up", "verdict-owed", "rework", "owed-answer"];
# The rework text a rework row carries into a worker's brief: one paragraph
# (the cell already refuses a line break and a control character), at most
# 600 bytes, with no URL and no markdown link, so what a brief quotes as data
# can't point a worker anywhere. null when it fits.
def rework_problem:
  if utf8bytelength > 600 then "over 600 bytes"
  elif test("[a-z][a-z0-9+.-]*://"; "i") or test("(^|[^A-Za-z0-9])www\\."; "i") then "a URL"
  elif test("\\]\\(|\\]\\[|<[a-z][a-z0-9+.-]*:"; "i") then "a markdown link"
  else null end;
# A milestone's heading tag, as a verdict-owed row's Item names it: the
# heading-tag grammar roadmap-status.sh takes (`Feature 7`, `Milestone 7`, `ED1`, `AB10b`).
def re_heading_tag: "^(Feature [0-9]+|Milestone [0-9]+|[A-Za-z]+[0-9]+[a-z]?)$";
def s_text_cols: {run: ["value", "set_by"], standing: ["what", "owner", "relayed_by"], work: ["item", "who", "next"]};
# A unit as pick lists it: a roadmap feature's heading tag or an issue.
def re_unit: "^(Feature [1-9][0-9]*|Milestone [1-9][0-9]*|[A-Za-z]+[1-9][0-9]*|#[1-9][0-9]*|[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+#[1-9][0-9]*)$";
# A pause's resume condition: the merge policy's hold conditions and a time.
def pause_until_ok:
  . == "lifted"
  or (split(" ") | length == 2 and .[0] == "time" and (.[1] | test(re_time_min)))
  or (split(" ") | length == 2 and .[0] == "merged" and (.[1] | test(re_pr_ref)))
  or (split(" ") | length == 3 and .[0] == "tag" and (.[1] | test(re_repo)) and (.[2] | test(re_tag)));

def check_scell($sk; $key; $private):
  . as $v
  | "\($sk).\($key)" as $n
  | if ($v | type) != "string" then refuse("\($n): not a string")
    elif $v | test("[\\x00-\\x08\\x0b\\x0c\\x0e-\\x1f\\x7f]") then refuse("\($n): a control character")
    elif ($v | test("[\r\n]")) then refuse("\($n): a line break")
    elif $v == "" and $sk == "work" and $key == "wakes" then "0"
    elif $v == "" and ($sk != "standing" or ($key != "relayed_by" and $key != "on" and $key != "until" and $key != "source" and $key != "rule_kind" and $key != "reviewed")) then refuse("\($n): empty")
    elif $v == "" then $v
    elif ($key == "set" or $key == "updated") then (if test(re_time_min) then . else refuse("\($n): not YYYY-MM-DDTHH:MMZ") end)
    elif $sk == "run" and $key == "key" then (if any(run_keys[]; . == $v) then . else refuse("run.key: not one of \(run_keys | join(", "))") end)
    elif $sk == "standing" and $key == "standing" then (if test("^s[1-9][0-9]*$") then . else refuse("standing.standing: not s<n>") end)
    elif $sk == "standing" and $key == "kind" then (if any(standing_kinds[]; . == $v) then . else refuse("standing.kind: not one of \(standing_kinds | join(", "))") end)
    elif $sk == "work" and $key == "kind" then (if any(work_kinds[]; . == $v) then . else refuse("work.kind: not holding, local-agent, decision, follow-up, verdict-owed, rework or owed-answer") end)
    elif $sk == "work" and $key == "wakes" then (if test("^(0|[1-9][0-9]{0,5})$") then . else refuse("work.wakes: not a count") end)
    elif $sk == "standing" and $key == "rule_kind" then (if any(rule_kinds[]; . == $v) then . else refuse("standing.rule_kind: not one of \(rule_kinds | join(", "))") end)
    elif $sk == "standing" and $key == "reviewed" then (if any(review_marks[]; . == $v) then . else refuse("standing.reviewed: not one of \(review_marks | join(", "))") end)
    elif $sk == "standing" and $key == "on" then (if . == "all" or test(re_unit) or test(re_assigned) then . else refuse("standing.on: not `all` or a unit (`Feature 2`, `Milestone 2`, `ED1`, `#12`, `owner/repo#12`, `release owner/repo <tag>`)") end)
    elif $sk == "standing" and $key == "until" then (if pause_until_ok then . else refuse("standing.until: not `lifted`, `time <YYYY-MM-DDTHH:MMZ>`, `merged owner/repo#n` or `tag owner/repo <tag>`") end)
    else . end
  | if ($v != "") and $sk == "standing" and ($key == "on" or $key == "until") then
      ([$private[] as $p | select($v | names_repo($p)) | $p] | first) as $hit
      | if $hit != null then refuse("\($n): names \($hit), a repository that isn't public") else . end
    else . end
  | if ($v != "") and any(s_text_cols[$sk][]; . == $key) then
      ($v | text_problem($private)) as $why
      | if $why != null then refuse("\($n): \($why)") else . end
    else . end;

def check_srow($sec; $private):
  . as $row
  | if type != "object" then refuse("\($sec.key): a row that isn't an object") else . end
  | ([keys[] | . as $k | select(any($sec.cols[]; .[0] == $k) | not)]) as $extra
  | if ($extra | length) > 0 then refuse("\($sec.key).\($extra[0]): not a column of this section") else . end
  # A rule row's Owner is blank (check_srow refuses one that isn't, naming the
  # row); every other row's is required.
  # A narrowing row's Owner is blank too, and its On is a covered step, never
  # a unit.
  | reduce $sec.cols[] as $c ({}; .[$c[0]] = (($row[$c[0]] // "") as $v
      | if $sec.key == "standing" and $c[0] == "owner" and $v == "" and ($row.kind == "rule" or $row.kind == "narrowing" or $row.kind == "parent-word") then $v
        elif $sec.key == "standing" and $c[0] == "on" and $row.kind == "narrowing" then
          (if ($v | type) == "string" and any(covered_steps[]; . == $v) then $v
           else refuse("standing.\($row.standing // "?"): a narrowing row's On is one covered step: \(covered_steps | join(", "))") end)
        elif $sec.key == "standing" and $c[0] == "on" and $row.kind == "parent-word" then
          (if ($v | type) != "string" then refuse("standing.\($row.standing // "?"): a parent-word row's On isn't a string")
           else ($v | pw_on_problem) as $why
             | if $why != null then refuse("standing.\($row.standing // "?"): a parent-word row's On \($why)") else $v end end)
        else $v | check_scell($sec.key; $c[0]; $private) end))
  | if $sec.key == "run" then
      (if .key == "cap" then (if .value | test("^[1-9][0-9]?$") then . else refuse("run.value: a cap is a number from 1 to 99") end)
       elif .key == "parked-bound" then (if .value | test("^[1-9][0-9]?$") then . else refuse("run.value: a parked bound is a number from 1 to 99") end)
       elif .key == "silent-hours" then (if .value | test("^(0|[1-9][0-9]{0,5})$") then . else refuse("run.value: silent-hours is a whole number from 0 to 999999") end)
       elif .key == "coordinator" or .key == "told" or .key == "pending" or .key == "missing" then (.value | check_worker) as $_ | .
       elif .key == "store" then (if .value == "session" then . else refuse("run.value: the store is the session; a store row reads session, never \(.value)") end)
       elif .key == "rules" or .key == "briefs" then
         (if (.value | test("^[A-Za-z0-9][A-Za-z0-9._-]{0,63} sha256:[0-9a-f]{64}$")) then .
          else refuse("run.value: a \(.key) row is `<label> sha256:<64 hex>`, the label letters, digits, `.`, `_` and `-`") end)
       elif .key == "briefs-read" then
         (if (.value | test("^[A-Za-z0-9][A-Za-z0-9._-]{0,63} sha256:[0-9a-f]{64} (0|[1-9][0-9]{0,8})/(0|[1-9][0-9]{0,8})$"))
             and (.value | split(" ")[2] | split("/") | map(tonumber) | .[0] > 0 and .[0] < .[1]) then .
          else refuse("run.value: a briefs-read row is `<label> sha256:<64 hex> <c>/<n>`, with 0 < c < n") end)
       elif .key == "friction" then
         (if (.value | test(re_label)) then . else refuse("run.value: a friction row is a label: letters, digits, `.`, `_` and `-`") end)
       elif .key == "reports-to" then
         (if (.value | test(" at ")) then
            (.value | sub("^.* at "; "")) as $addr | (.value | sub(" at [^ ]*$"; "")) as $name
            | if ($addr | test(" ")) or $name == "" then refuse("run.value: a reports-to row is `<name>` or `<name> at <address>`")
              else ($addr | check_worker) as $_ | . end
          else . end)
       elif .key == "role" then
         (.value as $v | if any(run_roles[]; . == $v) then . else refuse("run.value: a role row is manager or director") end)
       elif .key == "successor" then
         (if (.value | test(re_successor)) then .
          else refuse("run.value: a successor row is `<dispatching|dispatched|dispatch-failed|stranded> <topic> <YYYY-MM-DD>`") end)
       else . end)
    elif $sec.key == "work" and .kind == "holding" then (.who | check_worker) as $_ | .
    elif $sec.key == "work" and (.kind == "decision" or .kind == "follow-up") then
      (if ((.item | test(re_unit)) or (.item | test(re_assigned))) | not then refuse("work.item: a \(.kind) row's Item is a unit as pick lists it (`Feature 2`, `Milestone 2`, `ED1`, `#12`, `owner/repo#12`, `release owner/repo <tag>`)")
       elif .kind == "decision" and (.who | test("^decision [1-9][0-9]*$") | not) then refuse("work.who: a decision row's Who is `decision <n>`")
       elif .kind == "follow-up" and (.who | test(re_pr_ref) | not) then refuse("work.who: a follow-up row's Who is the pull request that landed its scoping, `owner/repo#n`")
       else . end)
    elif $sec.key == "work" and .kind == "verdict-owed" then
      (if (.item | test(re_heading_tag) | not) then refuse("work.item: a verdict-owed row's Item is a milestone's heading tag (`Feature 2`, `Milestone 2`, `MV1`, `AB10b`)")
       elif (.next | test("^verdict owed since [0-9]{4}-[0-9]{2}-[0-9]{2}$") | not) then refuse("work.next: a verdict-owed row's Next step is `verdict owed since YYYY-MM-DD`")
       else (.who | check_worker) as $_ | . end)
    elif $sec.key == "work" and .kind == "rework" then
      (if (.item | test(re_heading_tag) | not) then refuse("work.item: a rework row's Item is a milestone's heading tag (`Feature 2`, `Milestone 2`, `MV1`, `AB10b`)")
       elif (.who | test("^(verdict|failure) [1-9][0-9]*$") | not) then refuse("work.who: a rework row's Who is `verdict <id>` or `failure <id>`, the comment holding its verdict or failure entry, or that entry's number when it stayed in the session")
       elif (.next | rework_problem) != null then refuse("work.next: a rework row's text is one paragraph of at most 600 bytes with no URL or markdown link: \(.next | rework_problem)")
       else . end)
    elif $sec.key == "standing" then
      (if .kind == "rule" then
         (if .owner != "" then refuse("standing.\(.standing): a rule row's Owner must be blank, but it reads `\(.owner)`; its Source says who said it")
          elif .relayed_by != "" then refuse("standing.\(.standing): a rule row's Relayed by must be blank, but it reads `\(.relayed_by)`; its Source says where it came from")
          elif .on != "" or .until != "" then refuse("standing.\(.standing): a rule row has no On and no Until; it binds until it is ended")
          elif .source == "" then refuse("standing.\(.standing): a rule row names its Source")
          elif .reviewed != "" and ((.source | split(" ")[0]) != "inferred") then refuse("standing.\(.standing): only an inferred rule row is reviewed; this one's Source reads `\(.source)`")
          else . end)
       elif .rule_kind != "" or .reviewed != "" then
         refuse("standing.\(.standing): only a rule row has a Rule kind or a Reviewed mark")
       elif .kind == "narrowing" then
         (if .owner != "" then refuse("standing.\(.standing): a narrowing row's Owner must be blank, but it reads `\(.owner)`; its Source names the brief")
          elif .relayed_by != "" then refuse("standing.\(.standing): a narrowing row's Relayed by must be blank, but it reads `\(.relayed_by)`")
          elif .until != "" then refuse("standing.\(.standing): a narrowing row has no Until; it binds until it is ended")
          elif (.source | split(" ")[0]) != "pinned" then refuse("standing.\(.standing): a narrowing row's Source is `pinned <label> sha256:<64 hex>`, the brief its line is quoted from")
          else . end)
       elif .kind == "parent-word" then
         (if .owner != "" then refuse("standing.\(.standing): a parent-word row's Owner must be blank, but it reads `\(.owner)`; its Source names the sender")
          elif .relayed_by != "" then refuse("standing.\(.standing): a parent-word row's Relayed by must be blank, but it reads `\(.relayed_by)`")
          elif .until != "" then refuse("standing.\(.standing): a parent-word row has no Until; it binds until a later word or an end")
          elif (.source | startswith("decision ")) and (.on | startswith("name ")) then .
          elif (.source | split(" ")[0]) != "parent" then refuse("standing.\(.standing): a parent-word row's Source is `parent <address>`, the session its message came from")
          else . end)
       elif .kind == "pause" then
         (if .on == "" or .until == "" then refuse("standing.\(.standing): a pause names its On and its Until") else . end)
       elif .kind == "go-ahead" then
         (if .until != "" then refuse("standing.\(.standing): a go-ahead has no Until; it ends when used")
          elif .on == "all" then refuse("standing.\(.standing): a go-ahead names one unit, never `all`")
          else . end)
       elif .kind == "assignment" then
         (if .until != "" then refuse("standing.\(.standing): an assignment has no Until; it ends when its work is done")
          elif (.on | test(re_assigned) | not) then refuse("standing.\(.standing): an assignment's On is an issue (`#12`, `owner/repo#12`) or `release owner/repo <tag>`")
          else . end)
       elif .on != "" or .until != "" then refuse("standing.\(.standing): only a pause, a go-ahead or an assignment has an On, and only a pause an Until")
       else . end)
      # The Source, on any kind that has one, in one of its seven forms and
      # naming no repository the host can't show; a blank one is left out of
      # the normal form, so a row written before the column reads as written.
      | (if .rule_kind == "" then del(.rule_kind) else . end)
      | (if .reviewed == "" then del(.reviewed) else . end)
      | (if .source == "" then del(.source)
         elif .kind != "parent-word" and (.source | split(" ")[0]) == "parent" then
           refuse("standing.\(.standing): only a parent-word row's Source is `parent <address>`; record the parent's word with --parent-word")
         else (.source | source_problem) as $why
           | if $why != null then refuse("standing.\(.standing): the Source \($why)") else . end
           | ([source_repo as $sr | $private[] as $p | select($sr | names_repo($p)) | $p] | first) as $hit
           | if $hit != null then refuse("standing.\(.standing): the Source names \($hit), a repository that isn't public") else . end
         end)
    else . end;

def check_state($sec; $rows; $private):
  if $rows == null then null
  elif ($rows | type) != "array" then refuse("\($sec.key): not a list")
  else ($rows | map(check_srow($sec; $private))) as $r
    | if $sec.key == "run" then
        ($r | map(select(.key != "told" and .key != "pending" and .key != "missing" and .key != "rules" and .key != "briefs" and .key != "briefs-read") | .key)) as $once
        | ($r | map(select(.key == "told") | .value)) as $told
        | ($r | map(select(.key == "pending") | .value)) as $pending
        | ($r | map(select(.key == "missing") | .value)) as $missing
        | ($r | map(select(.key == "rules" or .key == "briefs") | "\(.key) \(.value | split(" ")[0])")) as $labels
        | ($r | map(select(.key == "briefs-read") | .value | split(" ")[0])) as $read
        | if ($once | map(select(. == "store")) | length) > 1 then refuse("run: the store row is used twice")
          elif ($once | map(select(. == "role")) | length) > 1 then refuse("run: the role row is used twice; a run has one role")
          elif ($once | map(select(. == "successor")) | length) > 1 then refuse("run: the successor row is used twice; a run has one pending successor")
          elif ($once | unique | length) != ($once | length) then refuse("run: a key other than told, pending, missing, rules and briefs is used twice")
          elif ($told | unique | length) != ($told | length) then refuse("run: a party is told twice")
          elif ($pending | unique | length) != ($pending | length) then refuse("run: a worker is pending twice")
          elif any($pending[]; . as $p | $told | index($p) != null) then refuse("run: a worker is both told and pending")
          elif ($missing | unique | length) != ($missing | length) then refuse("run: a worker is missing twice")
          elif any($missing[]; . as $m | $told | index($m) != null) then refuse("run: a worker is both told and missing")
          elif any($missing[]; . as $m | $pending | index($m) != null) then refuse("run: a worker is both pending and missing")
          elif ($labels | unique | length) != ($labels | length) then refuse("run: a rules or briefs label is used twice")
          elif ($read | unique | length) != ($read | length) then refuse("run: a briefs-read label is used twice")
          else $r end
      elif $sec.key == "standing" then
        (if ($r | map(.standing) | unique | length) != ($r | length) then refuse("standing: an id is used twice") else $r end)
      else
        (if ($r | map([.item, .kind, (if .kind == "holding" then .who else null end)]) | unique | length) != ($r | length)
         then refuse("work: an item is listed twice under one kind (a holding row, twice for one worker)") else $r end)
      end
  end;

# rule_class: a Standing row's class, worked out at read from its Source; no
# column stores it, so nothing can disagree with where the words came from.
#   relayed     no Source: an event a person owns, carried here by --standing
#   inferred    `inferred`, with or without its brief
#   skill-says  `skill ...`
#   charter     `doc ...` or `pinned ...`
#   owner-said  `decision ...` citing a person decision whose facts (the
#               row's `cited`, standing-provenance.sh's object, put there by
#               rule_cite at read and never stored) owner_said_gap finds
#               nothing wrong with: the owner's answer, one that counts on this
#               machine (`reading` and `counted`), to a question carrying the
#               standing mark on the question or on the option chosen
#               (`standing`), the chosen option setting a rule (`rule`) that
#               the row's What says under norm_match, and koto reading the
#               answer in effect and governing its question, or reversed: a
#               reversed answer keeps its class and reads superseded
#               (rule_view). Wherever it was given
#   inferred    also `decision ...` citing any other person decision: a
#               counted answer to an unmarked question, with a marked option
#               not chosen, choosing an option that sets no rule (a "No"), or
#               whose rule the What doesn't say; an answer koto reads refused,
#               or one that no longer governs its question; an answer given
#               through an app that koto doesn't count here; a remote session's
#               answer; a person judgment with no answered prompt behind it.
#               Where it was entered isn't read, so being the top coordinator
#               makes no row the owner's
#   dispatcher-said
#               `decision ...` citing a session decision that session_gap
#               finds nothing wrong with: the leg test. Among the writer's
#               koto-written dispatched-by links (the facts' `writer.links`,
#               which standing-provenance.sh --writer reads), one written by
#               a request leg (`via` leg) whose target holds record/meta,
#               isn't a member of the writer's run and was created before
#               the writer reaches the decider: the target itself, or a
#               later member of its run, forward through koto's supersede
#               fence with every hop confirmed
#   inferred    also `decision ...` citing any other session decision: one
#               the writer's own run recorded (`writer.run`, the writer and
#               every member back through the fence), and one no qualifying
#               leg reaches. A session's decision that notes the owner
#               (shirabe question settle --owner-note) is still a session's
#               decision, never owner-said
#   unreadable  `decision ...` with no facts read, facts koto couldn't give,
#               a session decider with no writer facts read, or a decider of
#               another kind
# The tests run in that order: unreadable, then a person decider to the
# evidence test, then a session decider to the own-run test and the leg test.
# The facts decide; rule_class checks nothing against koto itself. rule_why
# says which test a `decision` row failed.
# rule_status, over a class: in-force, unconfirmed (an inferred row, waiting
# for a person to confirm it) or unreadable.
# rule_classes: every class, in the order state-stored-set.sh --rules --counts
# prints them.
# rule_counts: a Standing value's `<class> <count>` lines, one per class in
# that order, a class no row reads printed with 0.
# class_counts: the same lines over an array of class names.
def rule_classes: ["relayed", "owner-said", "dispatcher-said", "inferred", "skill-says", "charter", "unreadable"];
# owner_said_gap: over a `decision` row whose `cited` is a person decision's
# facts, null when they make the row owner-said, else why not, the first test
# failed in this order.
# An answer counts as the person's when koto reads it verified, or reads it as
# given through an app (`program`) and says it counts on this machine; the
# reading alone is never enough.
def owner_said_gap:
  .cited as $c
  | if $c.reading == "program" and $c.counted != true then
      "koto reads it as given through an app and doesn't count it on this machine"
    elif $c.reading != "verified" and $c.reading != "program" then
      "koto doesn't read it as an answer given through a prompt this host checked (its reading: \($c.reading // "none"))"
    elif $c.standing != true then
      "it answers no question marked standing, or chose an option the mark doesn't cover"
    elif ($c.rule | type) != "string" then "the option the owner chose sets no rule"
    elif ((.what // "") | norm_match($c.rule)) | not then "the row's What isn't the rule the chosen option sets"
    elif $c.status == "reversed" then null
    elif $c.status != "in-effect" then "koto reads the answer \($c.status // "with no status"), never in effect"
    elif $c.governs != true then "the answer no longer governs its question: a later answer does, or koto doesn't count it"
    else null end;
# session_gap: over a `decision` row whose `cited` is a session decision's
# facts with `writer` read, null when they make the row dispatcher-said, else
# why not. The own-run test comes first; then the leg test, whose why names
# the first of the writer's links that has to do with the decider (its
# target, a member of the target's run koto reaches forward, or the hop koto
# can't confirm), in this order: not a leg, no record/meta, a member of the
# writer's run, not created before the writer, a hop koto can't confirm; and
# when no link has to do with it, that no leg reaches it. Each why differs
# from every other, so it names the test that failed.
def leg_ok: .via == "leg" and .meta == true and .member == false and .before == true;
def session_gap:
  .cited as $c
  | $c.decider.session as $d
  | ($c.writer.run // []) as $run
  | ($c.writer.links // [] | if type == "array" then map(select(type == "object")) else [] end) as $links
  | if any($run[]; . == $d) then
      "the writer's own run recorded it: \($d) is the writer or a member of its run back through koto's supersede fence, and a coordinator's own decision is no dispatcher's word"
    elif any($links[]; leg_ok and any((.reach // [])[]; . == $d)) then null
    else
      ([$links[] | select(.session == $d or any((.reach // [])[]; . == $d) or .unconfirmed == $d)][0]) as $l
      | if $l == null then
          "no request leg of the writer reaches \($d): it is neither a leg's target nor a later member of one's run through koto's supersede fence"
        elif $l.via != "leg" then
          (if $l.via == "unknown" then "the writer's dispatched-by link to \($l.session) records no way koto wrote it, so it isn't known to be a request leg"
           else "the writer's dispatched-by link to \($l.session) was written by `\($l.via)`, not by a request leg" end)
        elif $l.meta != true then
          "the request leg's target \($l.session) holds no record/meta: it is no coordinator's record"
        elif $l.member != false then
          "the request leg's target \($l.session) is a member of the writer's own run, so it dispatched nothing to it"
        elif $l.before != true then
          "the request leg's target \($l.session) wasn't created before the writer, as koto lists their creation times"
        else
          "\($d) is reached from the request leg's target \($l.session) only through a supersede hop koto can't confirm"
        end
    end;
def rule_class:
  ((.source // "") | split(" ")[0] // "") as $f
  | if $f == "" then "relayed"
    elif $f == "inferred" or $f == "imported" then "inferred"
    elif $f == "skill" then "skill-says"
    elif $f == "doc" or $f == "pinned" then "charter"
    elif $f == "parent" then "dispatcher-said"
    elif $f == "decision" then
      (.cited // null) as $c
      | if ($c | type) != "object" or $c.status == "unreadable" then "unreadable"
        elif ($c.decider.kind // null) == "person" then
          (if owner_said_gap == null then "owner-said" else "inferred" end)
        elif ($c.decider.kind // null) == "session" and ($c.decider.session | type) == "string" then
          (if ($c.writer | type) != "object" then "unreadable"
           elif session_gap == null then "dispatcher-said"
           else "inferred" end)
        else "unreadable" end
    else "unreadable" end;
# rule_why: over a Standing row, null for a row whose Source isn't `decision`
# and for one that reads owner-said or dispatcher-said; else why not: no
# facts read, koto couldn't read it (its own why), a session decision with no
# writer read, a decider of another kind, or the test owner_said_gap or
# session_gap failed. A reversed decision keeps its class, and its why stays
# null.
def rule_why:
  if ((.source // "") | split(" ")[0]) != "decision" then null
  else (.cited // null) as $c
    | if ($c | type) != "object" then "no facts of the cited decision were read"
      elif $c.status == "unreadable" then "koto can't read the decision: \($c.why // "no reason given")"
      elif ($c.decider.kind // null) == "person" then owner_said_gap
      elif ($c.decider.kind // null) == "session" and ($c.decider.session | type) == "string" then
        (if ($c.writer | type) != "object" then "a session's decision, read with no writer's run: neither the own-run test nor the leg test could run"
         else session_gap end)
      else "a decision whose decider is neither a person nor a session" end
  end;
# rule_cited_status: over a Standing row, `superseded` for a `decision` row
# whose cited decision koto reads reversed by a reversal standing verified,
# else the status its class gives (rule_status). A reversal standing asserted
# leaves the status its class gives; rule_view shows the reversal, and the
# floor keeps the row from granting.
def rule_cited_status($class):
  if ((.source // "") | split(" ")[0]) == "decision" and (.cited | type) == "object"
     and .cited.status == "reversed" and (.cited.reversal.standing // null) == "verified"
  then "superseded"
  else ($class | if . == "inferred" then "unconfirmed" elif . == "unreadable" then "unreadable" else "in-force" end) end;
# rule_cite($cited): a Standing row with its cited decision's facts as
# `cited`, when its Source is `decision <session> <id>` and $cited (an object
# keyed "<session> <id>", the facts state-stored-set.sh read) holds them; any
# other row as it is.
def rule_cite($cited):
  ((.source // "") | split(" ")) as $p
  | if $p[0] == "decision" and ($p | length) == 3 and ($cited | type) == "object" and $cited["\($p[1]) \($p[2])"] != null
    then . + {cited: $cited["\($p[1]) \($p[2])"]} else . end;
def class_counts:
  . as $c
  | rule_classes[] | . as $k | "\($k) \([$c[] | select(. == $k)] | length)";
def rule_counts: [.[] | rule_class] | class_counts;
# A Run `rules` row, `<label> sha256:<64 hex>`, read as a sourced line at read
# time (the design's Decision 5): nothing is stored for it, and the schema is
# unchanged.
# run_rule_class: its class by its label, skill-says for a `skill-` label,
# charter for a `workspace-` label, inferred for any other.
# run_rule_view: the object state-stored-set.sh --rules prints for it: run,
# kind (skill, workspace or other, as before), label and digest, then class,
# said (the row's Set) and pointer {label, digest, host}, host the name of the
# record/host key that holds the file's path, which isn't read. It carries no
# status, confirm or grant field: the class is for reading only, and
# rule_grants judges Standing rows alone.
# record_rule_counts: over a record, the `<class> <count>` lines counting its
# Standing rows and its Run `rules` rows each in its class.
def run_rule_class:
  (.value | split(" ")[0]) as $l
  | if ($l | startswith("skill-")) then "skill-says"
    elif ($l | startswith("workspace-")) then "charter"
    else "inferred" end;
def run_rule_view:
  (.value | split(" ")) as $p
  | {run: "rules",
     kind: (if ($p[0] | startswith("skill-")) then "skill" elif ($p[0] | startswith("workspace-")) then "workspace" else "other" end),
     label: $p[0], digest: $p[1], class: run_rule_class, said: .set,
     pointer: {label: $p[0], digest: $p[1], host: "rules:\($p[0])"}};
def record_rule_counts:
  [((.standing // [])[] | rule_class), ((.run // [])[] | select(.key == "rules") | run_rule_class)] | class_counts;
def rule_status:
  if . == "inferred" then "unconfirmed" elif . == "unreadable" then "unreadable" else "in-force" end;
# The caps state-stored-set.sh holds a new rule row to, over a Standing value:
# at most 120 `rule` rows, of which at most 60 read inferred. Every rule row
# counts, whatever its status; the event kinds count against neither. The
# writer enforces them on the row it writes, and no read checks them, so a
# record over a cap stays readable.
# rule_cap_counts: {rule, inferred}, the rule rows and those rule_class reads
# inferred. rule_cap_problem($row): null when $row fits, else which cap it
# breaks, the inferred one tested first for an inferred row.
def rule_cap: 120;
def inferred_cap: 60;
def rule_cap_counts:
  [.[] | select(.kind == "rule")] | {rule: length, inferred: ([.[] | select(rule_class == "inferred")] | length)};
def rule_cap_problem($row):
  rule_cap_counts as $n
  | if ($row | rule_class) == "inferred" and $n.inferred >= inferred_cap then
      "the record holds \(inferred_cap) inferred rule rows, the most it keeps; confirm or end one first"
    elif $n.rule >= rule_cap then "the record holds \(rule_cap) rule rows, the most it keeps; end one first"
    else null end;
# brief_intake_plan($label; $digest; $cands; $start): over a Standing value,
# what an intake of the brief <label> at <digest> ("sha256:<64 hex>") whose
# candidates are $cands does from candidate $start on (0, or what
# briefs_read_start reads from a capped intake's marker), with no forge read:
#   ends     the ids of the rows whose Source is `inferred brief <label> <d>`,
#            <d> another digest, whose What matches no candidate under
#            norm_match; every candidate counts, those before $start too
#   writes   the candidates from $start on that no row left once those end
#            holds under norm_match (any kind, any Source), in order, each
#            {index: <its index in $cands>, text: <the candidate>}
#   room     how many rows the caps leave once those end: the inferred cap's
#            room or the rule cap's, whichever is smaller, never below 0
#   untaken  how many of the writes the caps leave out
# The start is a parameter rather than a second function
# (docs/designs/DESIGN-coordinator-brief-intake-cap.md, Decision 4), so no
# caller can count from 0 by using the form that ignores the marker.
def brief_intake_plan($label; $digest; $cands; $start):
  . as $rows
  | [$rows[] | select(((.source // "") | split(" ")) as $p
        | ($p | length) == 4 and $p[0] == "inferred" and $p[1] == "brief" and $p[2] == $label and $p[3] != $digest)
      | select((.what // "") as $w | any($cands[]; norm_match($w)) | not) | .standing] as $ends
  | [$rows[] | select(.standing as $s | any($ends[]; . == $s) | not)] as $keep
  | [$keep[] | (.what // "") | norm_text] as $held
  | [$cands | to_entries[] | select(.key >= $start) | {index: .key, text: .value}
      | select(.text | norm_text as $k | any($held[]; . == $k) | not)] as $writes
  | ($keep | rule_cap_counts) as $n
  | ([inferred_cap - $n.inferred, rule_cap - $n.rule] | min | if . < 0 then 0 else . end) as $room
  | {ends: $ends, writes: $writes, room: $room,
     untaken: (($writes | length) - $room | if . < 0 then 0 else . end)};
# briefs_read_start($label; $digest; $n): over a Run value, where an intake of
# the brief <label> at <digest> with $n candidates starts: c from the label's
# `briefs-read` row `<label> <digest> <c>/<n>` when it names that digest and
# that n, else 0. The intake and the brief-unread gap both read it, so the
# count the gap names starts where the intake will.
def briefs_read_start($label; $digest; $n):
  [.[] | select(.key == "briefs-read") | .value | split(" ")
   | select(length == 3 and .[0] == $label and .[1] == $digest)
   | .[2] | split("/") | select(length == 2 and (.[1] | tonumber? // -1) == $n) | (.[0] | tonumber? // 0)]
  | first // 0
  | if . > 0 and . < $n then . else 0 end;
# rule_awaits_review, over one Standing row: a rule row whose Source is
# `inferred` (bare or with its brief) and that no person has reviewed (a
# blank Reviewed). The start report lists these (reconcile-read.sh), and
# state-stored-set.sh --review confirms, changes or retires one; a reviewed
# row isn't listed again. It reads the Source alone, so a reader with no
# cited decision's facts lists the same rows.
def rule_awaits_review:
  .kind == "rule" and (((.source // "") | split(" ")[0]) == "inferred") and ((.reviewed // "") == "");

# rule_view($session; $entries): one Standing row, as state-stored-set.sh
# --rules prints it, for the record in $session whose entries
# (state-entry.sh --list) are $entries:
#   class, status   rule_class and rule_status
#   owner           the row's Owner for a relayed row and for an event row
#                   citing a decision (the writer checked it is koto's
#                   decider); the deciding session's name for a
#                   dispatcher-said rule row; `owner` for an owner-said rule
#                   row, which only the owner's answer reads as, wherever the
#                   answer is held; else null: the Source and the
#                   pointer say who or what said it
#   said            the row's Set, or null for an unreadable row, whose
#                   decision's time isn't read
#   pointer         a relayed row's entry, the first whose kind is the row's
#                   and whose text begins `s<n> (`, the one its own --standing
#                   wrote: {entry: "<session> record/entries/<n>"}, or
#                   {row: "<session> record/standing s<n>"} when no entry
#                   matches; a decision's {decision: "<session> <id>"}; a
#                   skill's or doc's {repo, path, commit}; a pinned file's
#                   {pinned: <label>, digest}; an inferred brief rule's
#                   {brief: <label>, digest}; a bare inferred row's own row
#   words           null: only a cited decision's recorded words would go
#                   here, and none is read yet
#   source          the Source, or null for none
#   status          rule_cited_status: superseded for a decision a verified
#                   reversal reversed, else rule_status of the class
#   reversal        for a decision koto reads reversed, the winning
#                   reversal as standing-provenance.sh read it, with its
#                   reason: {session, id, time, decider, standing, hop, fence,
#                   reason}; null for any other row
#   why             rule_why: null, or why a decision row reads neither
#                   owner-said nor dispatcher-said, naming the test it failed
#                   or koto's failure
#   confirm         true for an inferred row a reversal hasn't superseded,
#                   which a person confirms
#   rule_kind       a rule row's Rule kind, `standing` when blank; null on
#                   any other kind
#   reviewed        the Reviewed mark, or null
#   review          rule_awaits_review: the start report lists the row
#   citation        the What's trailing parenthesised citation, its source
#                   as the brief gave it (citation_of), or null
#   step, quote     a narrowing row's covered step (its On) and the brief
#                   line it quotes (its What); a parent-word row's quote is
#                   the message it quotes; null on any other kind
#   parent_word     a parent-word row's {action, from, rows} (lift or hold)
#                   or {action, from, named} (name); null on any other kind
# state-stored-set.sh --rules then applies rule_lifted, so a row a
# parent-word row lifts reads status `lifted` with `lifted_by`.
def rule_view($session; $entries):
  . as $r
  | rule_class as $c
  | rule_cited_status($c) as $st
  | (($r.source // "") | split(" ")) as $p
  | {row: "\($session) record/standing \($r.standing)"} as $self
  | {standing: $r.standing, kind: $r.kind, class: $c, what: $r.what,
     owner: (if $c == "relayed" then $r.owner
             elif $p[0] == "decision" and $r.kind != "rule" and ($r.owner // "") != "" then $r.owner
             elif $p[0] == "parent" then $p[1]
             elif $c == "dispatcher-said" then $r.cited.decider.session
             elif $c == "owner-said" then "owner"
             else null end),
     said: (if $c == "unreadable" then null else $r.set end),
     set: $r.set,
     pointer: (if $c == "relayed" then
                 (first($entries[] | select(.kind == $r.kind and ((.text // "") | startswith($r.standing + " (")))) // null) as $e
                 | if $e == null then $self
                   else {entry: "\($session) record/entries/\("000000\($e.id)" | .[-6:])"} end
               elif $p[0] == "decision" then {decision: "\($p[1]) \($p[2])"}
               elif $p[0] == "skill" or $p[0] == "doc" then {repo: $p[1], path: $p[2], commit: $p[3]}
               elif $c == "charter" then {pinned: $p[1], digest: $p[2]}
               elif $p[0] == "imported" then {record: $p[1]}
               elif ($p | length) == 4 then {brief: $p[2], digest: $p[3]}
               else $self end),
     words: null,
     source: (if ($r.source // "") == "" then null else $r.source end),
     status: $st,
     reversal: (if $p[0] == "decision" and ($r.cited | type) == "object" and $r.cited.status == "reversed"
                then ($r.cited.reversal // {}) + {reason: ($r.cited.quoted.reversal_reason // null)} else null end),
     why: rule_why,
     confirm: ($c == "inferred" and $st != "superseded"),
     rule_kind: (if $r.kind == "rule" then (($r.rule_kind // "") | if . == "" then "standing" else . end) else null end),
     reviewed: (if ($r.reviewed // "") == "" then null else $r.reviewed end),
     review: rule_awaits_review,
     citation: (($r.what // "") | citation_of),
     step: (if $r.kind == "narrowing" then $r.on else null end),
     quote: (if $r.kind == "narrowing" or $r.kind == "parent-word" then $r.what else null end),
     parent_word: (if $r.kind == "parent-word" then
                     (($r.on // "") | split(" ")) as $o
                     | {action: $o[0], from: (if $p[0] == "parent" then $p[1] else "the person running the sessions" end)}
                       + (if $o[0] == "name" then {named: $o[1]} else {rows: $o[1:]} end)
                   else null end)};
# parent_word_effects($rows): over a Standing value, an object keyed by each
# row id a parent-word row's `lift` or `hold` names, holding {action, by}:
# the latest such row decides, rows read in id order (ids only grow), so a
# parent's later word on the same row wins over an earlier one.
def parent_word_effects($rows):
  reduce ([$rows[] | select(.kind == "parent-word")] | sort_by(.standing[1:] | tonumber)[]
          | ((.on // "") | split(" ")) as $o | select($o[0] == "lift" or $o[0] == "hold")
          | {a: $o[0], ids: $o[1:], by: .standing}) as $w
    ({}; reduce $w.ids[] as $i (.; .[$i] = {action: $w.a, by: $w.by}));
# rule_lifted($effects): over one rule_view object, the same view with status
# `lifted` and `lifted_by` the parent-word row, when the latest parent-word
# row naming it lifts it and it would otherwise be in force or unconfirmed; a
# lifted narrowing row holds no step (posture-read.sh reads in-force rows
# only). A rule row that reads owner-said stays as it is: the writer refuses to
# lift one, and a decision row's class is read again each time, so a lift
# written while it read otherwise doesn't outlast the person's answer. Any
# other view as it is.
def rule_lifted($effects):
  ($effects[.standing] // null) as $e
  | if $e != null and $e.action == "lift" and (.kind == "narrowing" or (.kind == "rule" and .class != "owner-said"))
       and (.status == "in-force" or .status == "unconfirmed")
    then .status = "lifted" | .lifted_by = $e.by else . end;
# person_naming($named; $parent): the rule a person's answer sets when it
# names the session that directs in a parent's place, the What of that row.
def person_naming($named; $parent): "\($named) directs in the place of \($parent).";
# parent_named($rows; $parent): the address the latest parent-word `name` row
# names, or null: the session named to direct in $parent's place, by $parent
# or by the person. A naming in another parent's place counts for nothing.
def parent_named($rows; $parent):
  [$rows[] | select(.kind == "parent-word" and ((.on // "") | startswith("name ")))
   | select(.source == "parent \($parent)" or ((.source | startswith("decision ")) and .what == person_naming(.on | ltrimstr("name "); $parent)))]
  | sort_by(.standing[1:] | tonumber) | last | if . == null then null else (.on | split(" ")[1]) end;

# Whether a row may grant, over one rule_view object
# (docs/designs/DESIGN-coordinator-standing-rule-provenance.md). shirabe keeps
# two expectations about a row's text and builds no grant model: what a grant
# allows is the session's, as niwa's authority read answers it.
#
# rule_floor: true for a row that can only restrict: a pause, an inferred row,
# a `pinned` row, an unreadable row, a row not in force (superseded,
# unconfirmed) and a row with a reversal (an `asserted` one leaves it in force
# but never lets it grant).
# A narrowing row is on the floor by its kind, whatever its Source says: it
# only takes a step away, never stands under the grant. So is a parent-word
# row: it lifts or puts back other rows, and grants nothing itself.
def rule_floor:
  ((.source // "") | split(" ")[0] // "") as $f
  | .kind == "pause" or .kind == "narrowing" or .kind == "parent-word" or .class == "inferred" or .class == "unreadable" or $f == "pinned"
    or .status != "in-force" or .reversal != null;
# rule_anchored($facts): false for a `skill` row citing any repository but the
# one the installed plugin's manifest names ($facts.plugin_repo, null when it
# names none) and for a `doc` row citing any repository but the record's host
# ($facts.host_repo); true for every other row. It is a rule about whose
# merged words a row may quote, and the authority read doesn't replace it.
def rule_anchored($facts):
  ((.source // "") | split(" ")) as $p
  | def same($r): ($r | type) == "string" and $r != "" and ($p[1] | ascii_downcase) == ($r | ascii_downcase);
    if $p[0] == "skill" then same($facts.plugin_repo)
    elif $p[0] == "doc" then same($facts.host_repo)
    else true end;
# rule_passes($facts): the row passes the floor and the anchor, so only the
# authority read settles it.
def rule_passes($facts): (rule_floor | not) and rule_anchored($facts);
# grant_allows: over `niwa authority check --json`'s document, the authorities
# its grant holds, in niwa's order, when it is a niwa.authority.check/v1
# document with state bound, a grant array whose every authority is merge-pr,
# close-issue or cut-release, and a level of autonomous, supervised or strict;
# null for any other document or value.
def grant_allows:
  def in_set($s): . as $v | any($s[]; . == $v);
  if type == "object"
     and .schema == "niwa.authority.check/v1"
     and .state == "bound"
     and (.grant | type == "array")
     and all(.grant[]; type == "object" and (.authority | in_set(["merge-pr", "close-issue", "cut-release"])))
     and (.level | in_set(["autonomous", "supervised", "strict"]))
  then [.grant[].authority] else null end;
# rule_grants($facts): {under_session_grant, session_allows} for one
# rule_view object. $facts is {plugin_repo, host_repo, answer}, answer the
# authority read's document, or null when no read was made or it failed. The
# row grants nothing itself: under_session_grant is true only for a row that
# passes the floor and the anchor under a bound answer, and session_allows is
# then the session's grant as that answer gives it, never more whatever the
# row's words say, and [] otherwise.
def rule_grants($facts):
  (if $facts.answer == null then null else ($facts.answer | grant_allows) end) as $a
  | if $a != null and rule_passes($facts) then {under_session_grant: true, session_allows: $a}
    else {under_session_grant: false, session_allows: []} end;

def decisions_cols: [
  ["decision", "Decision"], ["round", "Round"], ["question", "Question"],
  ["options", "Options"], ["state", "State"], ["source", "Source"],
  ["verdict", "Verdict"], ["recommendation", "Recommendation"], ["reason", "Reason"],
  ["context", "Context"], ["problem", "Problem"], ["grounds", "Grounds"],
  ["target", "Target"], ["owed", "Owed"], ["asked", "Asked"],
  ["evidence", "Evidence"], ["outcome", "Outcome"], ["decided_by", "Decided by"],
  ["updated", "Updated"], ["accepts", "Accepts"]];
# The columns a Decisions table archived on a GitHub record carries: the
# section before Accepts. An archived entry reads back with no Accepts.
def d_archive_cols: decisions_cols | map(select(.[0] != "accepts"));
# An Accepts line: a red check a settled entry accepts, at one head of one pull
# request (state-decision.sh --settle --accepts; board-record.sh reads it).
def re_accepts_line: "^#[1-9][0-9]* [0-9a-f]{40} [^\\x00-\\x1f\\x7f]*[^\\x00-\\x20\\x7f]$";

def d_states: ["proposed", "coordinator-verdict", "escalated", "settled"];
# The legacy grounds, then shirabe question pass-up's own: an entry held by a
# question identity is passed up on exactly one of d_passup_grounds.
def d_grounds: ["scope", "supplied-decision", "reserved-step", "outside-scope",
  "contradicts-answer", "changes-scope", "outward-facing"];
def d_passup_grounds: ["contradicts-answer", "changes-scope", "outward-facing", "reserved-step", "outside-scope"];
# A question's identity, `<raiser's session id>/<decision id>`: the session
# part in koto's session-name shape (shirabe's name_ok), the decision id one
# to twenty digits (its decision_id_ok). The one pattern every script uses.
def re_identity: "[A-Za-z0-9][A-Za-z0-9._-]*/[0-9]{1,20}";
# The pass-up grounds that reserve a question for the owner: an entry carrying
# one is never answered or settled by the coordinator; it is passed up.
def d_reserved_grounds: ["contradicts-answer", "changes-scope", "outward-facing", "reserved-step"];
# time_key: a koto time (`YYYY-MM-DDTHH:MM:SS[.fraction]Z`) as an ordering key
# that orders by the instant it names, as shirabe's own ordering does (its
# epoch_order): [0, seconds, nanoseconds], and [1, 0, 0] for a time that does
# not parse, which sorts last. A record time (`YYYY-MM-DDTHH:MMZ`) reads too.
def time_key:
  if type == "string" and test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}(:[0-9]{2}(\\.[0-9]{1,9})?)?Z$") then
    ((capture("\\.(?<f>[0-9]+)Z$").f // "") + "000000000")[0:9] as $f
    | (if test("T[0-9]{2}:[0-9]{2}Z$") then sub("Z$"; ":00Z") else sub("\\.[0-9]+Z$"; "Z") end) as $t
    | [0, ($t | strptime("%Y-%m-%dT%H:%M:%SZ") | mktime), ($f | tonumber)]
  else [1, 0, 0] end;
# age_minutes($now): whole minutes since a time time_key reads, null for one
# it doesn't.
def age_minutes($now): time_key as $k | if $k[0] == 0 then ((($now - $k[1]) / 60) | floor) else null end;
# The columns a person or the coordinator writes in words: a public host's
# check reads them, and `@` is encoded in them so a record never mentions
# anyone.
def d_text_cols: ["question", "options", "recommendation", "reason", "context",
  "problem", "evidence", "outcome", "decided_by"];
# A stamp names the run (the UTC stamp in the session's name) and the visit
# that caused a write, so no run's write is mistaken for another's.
def re_stamp: "\\[[0-9]{8}T[0-9]{6}Z (report|wait|raise|hold|redirect|ask) [1-9][0-9]*(\\.[1-9][0-9]*)?\\]";

# check_dcell($key; $private): one Decisions cell, by this section's grammars.
def check_dcell($key; $private):
  . as $v
  | if ($v | type) != "string" then refuse("decisions.\($key): not a string")
    elif $v | test("[\\x00-\\x08\\x0b\\x0c\\x0e-\\x1f\\x7f]") then refuse("decisions.\($key): a control character")
    elif ($v | test("\r")) then refuse("decisions.\($key): a carriage return")
    elif ($v != "") and (($key != "options") and ($key != "evidence") and ($key != "accepts")) and ($v | test("\n")) then refuse("decisions.\($key): a line break inside a single item")
    elif $v == "" then $v
    elif $key == "decision" then (if test("^[1-9][0-9]*$") then . else refuse("decisions.decision: not a positive integer") end)
    elif $key == "round" then (if test("^(0|[1-9][0-9]*)$") then . else refuse("decisions.round: not a count") end)
    elif $key == "state" then (if any(d_states[]; . == $v) then . else refuse("decisions.state: not proposed, coordinator-verdict, escalated or settled") end)
    elif $key == "source" then (if test("^(worker [A-Za-z0-9][A-Za-z0-9._-]*|coordinator [A-Za-z0-9][A-Za-z0-9._-]* #[1-9][0-9]* round [1-9][0-9]*|dispatcher|self|question " + re_identity + ") " + re_stamp + "$") then . else refuse("decisions.source: not `worker <topic>`, `coordinator <topic> #<n> round <r>`, `dispatcher`, `self` or `question <identity>`, then a stamp") end)
    elif $key == "verdict" then (if test("^(settle|escalate|hold)$") then . else refuse("decisions.verdict: not settle, escalate or hold") end)
    elif $key == "grounds" then (if (split(", ") | all(. as $g | any(d_grounds[]; . == $g))) then . else refuse("decisions.grounds: not a comma list of \(d_grounds | join(", "))") end)
    elif $key == "target" then (if test("^(a person|coordinator [A-Za-z0-9][A-Za-z0-9._-]*( [A-Za-z0-9._-]+)*)$") then . else refuse("decisions.target: not `a person` or `coordinator <name>`") end)
    elif $key == "owed" then (if test("^(escalation|withdrawal|reply)$") then . else refuse("decisions.owed: not escalation, withdrawal or reply") end)
    elif ($key == "asked" or $key == "updated") then (if test(re_time_min) then . else refuse("decisions.\($key): not YYYY-MM-DDTHH:MMZ") end)
    elif $key == "accepts" then (if (split("\n") | all(test(re_accepts_line))) then . else refuse("decisions.accepts: a line that isn't `#<pr> <40-hex head> <check name>`") end)
    elif $key == "options" then (if (split("\n") | all(length > 0)) then . else refuse("decisions.options: an empty option") end)
    elif $key == "evidence" then (if (split("\n") | all(test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}Z [^\\[]+ " + re_stamp + ": .+$"))) then . else refuse("decisions.evidence: a line that isn't `<time> <source> <stamp>: <text>`") end)
    else . end
  | if ($v != "") and any(d_text_cols[]; . == $key) then
      ($v | text_problem($private)) as $why
      | if $why != null then refuse("decisions.\($key): \($why)") else . end
    else . end;

def re_kept_stamp: "^[1-9][0-9]* (report|wait|raise|hold|redirect|ask) [1-9][0-9]*(\\.[1-9][0-9]*)?( addressed)?$";

def check_drow($private):
  . as $row
  | if type != "object" then refuse("decisions: a row that isn't an object") else . end
  | (decisions_cols | map(.[0])) as $keys
  | ([keys[] | . as $k | select(any($keys[]; . == $k) | not)]) as $extra
  | if ($extra | length) > 0 then refuse("decisions.\($extra[0]): not a column of this section") else . end
  | (reduce decisions_cols[] as $c ({}; .[$c[0]] = (($row[$c[0]] // "") | check_dcell($c[0]; $private)))) as $r
  | def need($ks; $why): ($ks | map(select(($r[.] // "") == "")) | first) as $m
      | if $m != null then refuse("decisions: entry \($r.decision): \($m) is empty, and \($why)") else . end;
    ($r | need(["decision", "round", "question", "state", "source", "updated"]; "every entry needs it"))
  # An entry held by a question identity keeps its options and wording in
  # koto, so it needs no columns of its own for them.
  | ($r.source | startswith("question ")) as $held
  | if $r.state == "escalated" then
      (if $held then need(["grounds", "target"]; "an escalated entry needs it")
       else need(["options", "recommendation", "reason", "context", "problem", "grounds", "target"]; "an escalated entry needs it") end)
    elif $r.state == "settled" then need(["outcome", "decided_by"]; "a settled entry needs it")
    elif $r.state == "proposed" and ($held | not) then need(["options"]; "a proposed entry needs it")
    elif $r.verdict == "hold" then need(["reason"]; "a held verdict needs what it waits on")
    else . end
  | if $r.state == "proposed" and $r.verdict != ""
    then refuse("decisions: entry \($r.decision): a proposed entry has no verdict yet") else . end
  | if $r.accepts != "" and $r.state != "settled"
    then refuse("decisions: entry \($r.decision): only a settled entry accepts a check") else . end
  | if $r.verdict == "hold" and $r.state != "coordinator-verdict"
    then refuse("decisions: entry \($r.decision): only an entry awaiting a verdict can be held") else . end
  | $r;

# check_decisions($d; $private): the section's JSON, checked; null when absent.
def check_decisions($d; $private):
  if $d == null then null
  elif ($d | type) != "object" then refuse("decisions: not an object")
  elif (($d | keys) - ["entries", "next", "archived", "kept"]) != [] then refuse("decisions.\((($d | keys) - ["entries", "next", "archived", "kept"])[0]): not a field of this section")
  elif ($d.next | type) != "number" or $d.next < 1 or $d.next > 999999 or ($d.next | floor) != $d.next then refuse("decisions.next: not a positive integer below a million")
  elif (($d.entries // []) | type) != "array" then refuse("decisions.entries: not a list")
  elif (($d.archived // []) | type) != "array" or any(($d.archived // [])[]; type != "number" or . < 1 or floor != .)
    then refuse("decisions.archived: not a list of identifiers")
  elif $d.kept != null and (($d.kept | type) != "object" or ($d.kept | keys) != ["run", "stamps"]
      or ($d.kept.run | type) != "string" or ($d.kept.run | test("^[0-9]{8}T[0-9]{6}Z$") | not)
      or ($d.kept.stamps | type) != "array" or ($d.kept.stamps | length) == 0
      or any($d.kept.stamps[]; type != "object" or keys != ["addressed", "decision", "kind", "seq"]
             or (.decision | type) != "number" or (.addressed | type) != "boolean"
             or ("\(.decision) \(.kind) \(.seq)" | test(re_kept_stamp) | not)))
    then refuse("decisions.kept: not {run, stamps: [{decision, kind, seq, addressed}]}")
  else
    ($d.entries // [] | map(check_drow($private))) as $rows
    | ($rows | map(.decision | tonumber)) as $ids
    | ($d.archived // [] | unique) as $arch
    | if ($ids | unique | length) != ($ids | length) then refuse("decisions: an identifier is used twice")
      elif any($ids[]; . >= $d.next) then refuse("decisions: an identifier at or above Next decision (\($d.next))")
      elif any($arch[]; . >= $d.next) then refuse("decisions.archived: an identifier at or above Next decision (\($d.next))")
      elif any($arch[]; . as $a | $ids | index($a)) then refuse("decisions.archived: an identifier the section still holds")
      elif $d.kept != null and any($d.kept.stamps[]; .decision as $k | $arch | index($k) | not)
        then refuse("decisions.kept: a stamp of an entry that isn't archived")
      # floor: a number written 7.0 or 7e0 is kept as 7, the one form a
      # reader is handed.
      else {next: ($d.next | floor), entries: $rows}
        + (if ($arch | length) > 0 then {archived: $arch} else {} end)
        + (if $d.kept != null then {kept: $d.kept} else {} end) end
  end;

def checked_sections($in; $private):
  sections | map(. as $sec
    | ($in[$sec.key] // []) as $rows
    | if ($rows | type) != "array" then refuse("\($sec.key): not a list") else . end
    | {sec: $sec, rows: ($rows | map(check_row($sec; $private)))});

def check_top($in; $allowed):
  ([$in | keys[] | . as $k | select(any($allowed[]; . == $k) | not)]) as $extra
  | if ($extra | length) > 0 then refuse("\($extra[0]): not a field of this format") else . end;

# check_scope($s): the record's scope, {kind: roadmap|discipline, name}.
def check_scope($s):
  if ($s | type) != "object" then refuse("scope: missing")
  elif ($s.name // "" | test(re_name) | not) then refuse("scope.name: not a name")
  elif $s.kind != "roadmap" and $s.kind != "discipline" then refuse("scope.kind: not roadmap or discipline")
  else $s end;

# The top-level fields a record's state may hold. `written` is the version a
# write was edited from; the write core compares it, so no grammar is held here.
def record_fields: ["scope", "written", "holdings", "deferrals", "side_effects", "reversals", "holds", "run", "standing", "work", "decisions"];

# scan_strings($private): every string in the value, at any depth, the value
# itself when it is one, through text_problem: a repository on the $private
# list, a home-directory path or a token-shaped string is refused, naming the
# string's path (`holdings[0].branch`). It walks the value instead of a list
# of columns, so a field added later is scanned without being named here.
# Gives the value back unchanged.
def scan_strings($private):
  . as $v
  | ([paths(strings)] + (if type == "string" then [[]] else [] end)) as $ps
  | (first($ps[] as $p | ($v | getpath($p) | text_problem($private)) as $why
      | select($why != null) | {p: $p, why: $why}) // null) as $hit
  | if $hit == null then $v
    else refuse("\($hit.p | map(if type == "number" then "[\(.)]" else ".\(.)" end) | join("") | ltrimstr(".") | if . == "" then "value" else . end): \($hit.why)") end;

# check_record($private): a whole state, checked in this order: the
# top-level fields, the scope, the four sections, Holds, the
# stored set and Decisions, then every string in it (scan_strings). Gives the
# state back as the checks normalize it (every column present, a blank Wakes
# read as 0, an absent optional section left out), or refuses with the first
# rule it breaks.
def check_record($private):
  . as $in
  | check_top($in; record_fields)
  | check_scope($in.scope) as $_
  | ({scope: $in.scope}
    + (if $in | has("written") then {written: $in.written} else {} end)
    + (checked_sections($in; $private) | map({(.sec.key): .rows}) | add)
    + (check_holds($in.holds; $private) | if . == null then {} else {holds: .} end)
    + reduce state_secs[] as $sec ({};
        check_state($sec; $in[$sec.key]; $private) as $rows
        | if $rows == null then . else .[$sec.key] = $rows end)
    + (check_decisions($in.decisions; $private) | if . == null then {} else {decisions: .} end)) as $out
  | ($in | scan_strings($private)) as $_
  | $out;

# normalize_state($private): the state as a reader is handed it and a writer
# stores it. check_record's normal form, less the optional sections that hold
# nothing: a Holds or stored-set section with no rows, and a Decisions section
# with no entries whose Next decision is 1. Those are the sections a record
# with nothing in them never carried, so a state written through here holds no
# key for them, as a state written through the old markdown body never did
# (normalize_test.sh holds normalize_state to that result for every section
# shape).
def normalize_state($private):
  check_record($private)
  | (if (.holds // null) == [] then del(.holds) else . end)
  | reduce state_secs[] as $sec (.; if (.[$sec.key] // null) == [] then del(.[$sec.key]) else . end)
  | (if .decisions != null and (.decisions.entries | length) == 0 and .decisions.next == 1 then del(.decisions) else . end);

# ---- the Decisions entries' helpers -----------------------------------------
#
# escalation_problems($target): what keeps a recorded escalate verdict from
# being escalated to $target, as a list (empty when it may be). The one
# validator state-decision.sh and decision-render.sh share.
#
# An escalated entry's Options lines each carry an explanation, written
# `<option> -- <explanation>` so the column's grammar is unchanged; the
# recommendation names the option part. d_options gives them as
# {label, explanation}, in the record's order.
def d_options:
  (.options // "") | split("\n") | map(select(length > 0)
    | split(" -- ") as $p | {label: $p[0], explanation: ($p[1:] | join(" -- "))});
# d_identity: the question identity an entry is held by, "" for none. Only a
# Source `question <identity>` holds one.
def d_identity: [(.source // "") | capture("^question (?<id>" + re_identity + ") ") | .id] | first // "";
# An entry is escalated only by its question identity: what the target is
# shown is the question's own content in koto (shirabe question render), so an
# entry with no identity can't be escalated, and one with an identity needs
# exactly one pass-up ground and the run's target. The attempt behind it is
# checked against koto by state-decision.sh and decision-render.sh, not here.
#
# An entry held by no identity is an old-style escalation, recorded before
# entries were held by question identities (a run already under way): it is
# checked as it was then, its recommendation one of its options, every option
# explained, reason, context and problem non-empty after trimming, a ground,
# and the run's target. Such an entry is released and rendered as it was then
# (state-decision.sh, decision-render.sh); a new escalation of one is refused
# until the coordinator raises its question and holds it by --identity.
def escalation_problems($target):
  def blank: (. // "") | gsub("^\\s+|\\s+$"; "") | . == "";
  . as $e
  | if ($e | d_identity) == "" then
      [ (if ([$e | d_options[].label] | index($e.recommendation // "")) == null then "the recommendation is not one of the options" else empty end),
        (if any($e | d_options[]; .explanation | blank) then "an option has no explanation" else empty end),
        (if ($e.reason | blank) then "the reason is empty" else empty end),
        (if ($e.context | blank) then "the context is empty" else empty end),
        (if ($e.problem | blank) then "the problem is empty" else empty end),
        (if ($e.grounds | blank) then "no ground" else empty end),
        (if ($e.target // "") != $target then "the target is not the run's (\($target))" else empty end) ]
    else [ (if any(d_passup_grounds[]; . == ($e.grounds // "")) | not
              then "the ground is not one of \(d_passup_grounds | join(", "))" else empty end),
           (if ($e.target // "") != $target then "the target is not the run's (\($target))" else empty end) ]
    end;

# The stamps an entry carries, by position: the one ending its Source, and the
# one after each Evidence line's source. A stamp-like string inside a line's
# text is not a stamp. Each is {run, kind, seq, text}; text is the Evidence
# line's text, "" for the Source's.
def d_stamps:
  [ ((.source // "") | capture(" \\[(?<run>[0-9]{8}T[0-9]{6}Z) (?<kind>[a-z]+) (?<seq>[0-9.]+)\\]$") | . + {text: ""}),
    ((.evidence // "") | split("\n")[] | select(length > 0)
      | capture("^[^ ]+ [^\\[]+ \\[(?<run>[0-9]{8}T[0-9]{6}Z) (?<kind>[a-z]+) (?<seq>[0-9.]+)\\]: (?<text>.*)$")) ];
# The text of the Evidence line that marks an extracted question as addressed
# to a person, stamped with the report that carried it. A report with one owes
# its worker a redirect; decision-next.sh routes it, decision-render.sh renders
# it, and state-decision.sh --open-from-report writes the mark.
def d_addressed_mark: "addressed to a person";

# compact_settled: a settled entry that owes nothing keeps its identity, round,
# question, options, target, source, outcome, who decided, when, and its
# redirect lines; every other cell is blanked. `Next decision` keeps its identifier from
# being reused.
def compact_settled:
  if .state == "settled" and (.owed // "") == "" then
    . as $e | reduce (decisions_cols[] | .[0]) as $k ({}; .[$k] = "")
    | .decision = $e.decision | .round = $e.round | .question = $e.question
    | .options = $e.options | .target = ($e.target // "")
    | .state = "settled" | .source = $e.source | .outcome = $e.outcome
    | .decided_by = $e.decided_by | .updated = $e.updated | .accepts = ($e.accepts // "")
    # Options stay because evidence can reopen a settled entry, which then
    # needs them to be escalated again; the target because it alone says which
    # seat an entry settled through koto went to; a redirect line stays because losing it
    # would owe the report's redirect a second time.
    | .evidence = ([($e.evidence // "") | split("\n")[]
        | select(test("^[^ ]+ [^\\[]+ \\[[0-9]{8}T[0-9]{6}Z redirect [0-9]+\\]: "))] | join("\n"))
  else . end;

# A record moved from a GitHub record may keep entries its body archived: an
# `archived` list of identifiers, and `kept`, the archiving run's stamps on
# them, {run, stamps: [{decision, kind, seq, addressed}]}. The replay guard
# (state-decision.sh) and the unrecorded and redirect rules (decision-next.sh)
# read a kept stamp as they read a row's. Nothing archives an entry any more.
#
# d_section_stamps: every stamp a Decisions section holds, in its rows and kept,
# each {run, kind, seq, text, decision}; a kept stamp's text is the addressed
# mark or empty.
def d_section_stamps:
  [(.entries // [])[] | . as $e | d_stamps[] | . + {decision: $e.decision}]
  + (if .kept == null then [] else .kept.run as $r
       | [.kept.stamps[] | {run: $r, kind, seq, text: (if .addressed then d_addressed_mark else "" end), decision: (.decision | tostring)}] end);

# d_archive_rows: the entries a `decisions` entry's text holds, the rows of a
# Decisions table a GitHub record's body archived, under the table's header,
# whatever precedes it. A cell was written escaped (dec_d reads it back), and
# state-decision.sh restores an archived entry from the latest entry holding
# its row.
def dec:
  gsub("&#9;"; "\t") | gsub("&#32;"; " ") | gsub("<br>"; "\n")
  | gsub("&#13;"; "\r") | gsub("\\\\\\|"; "|") | gsub("&#92;"; "\\")
  | gsub("&gt;"; ">") | gsub("&lt;"; "<") | gsub("&amp;"; "&");
def dec_d: gsub("&#64;"; "@") | dec;
def d_header:
  ("| " + (d_archive_cols | map(.[1]) | join(" | ")) + " |") + "\n"
  + ("|" + (d_archive_cols | map("---") | join("|")) + "|");
def parse_drow:
  (if (startswith("| ") and endswith(" |")) | not then refuse("table row: not | cell | ... |") else . end
   | .[2:-2] | gsub("\\\\\\|"; "\u001f") | split(" | ") | map(gsub("\u001f"; "\\|") | dec_d)) as $cells
  | if ($cells | length) != (d_archive_cols | length) then refuse("Decisions: a row with \($cells | length) cells, not \(d_archive_cols | length)")
    else [range(0; d_archive_cols | length) as $i | {(d_archive_cols[$i][0]): $cells[$i]}] | add end;
def d_archive_rows:
  split("\n") | (index([d_header | split("\n")[0]]) // null) as $h
  | if $h == null then [] else .[$h + 2:] | map(select(startswith("| ")) | parse_drow) end;

# ---- the rework text ---------------------------------------------------------
#
# rework_cap: a failure's rework text held to the 600 bytes rework_problem
# allows. What was seen may itself be 600 bytes and the row's text puts
# `Evidence clause <n> failed: ` before it, so a longer text is cut, a whole
# codepoint at a time, and ends `...` to show the cut. A changes-needed
# verdict's text is refused instead (roadmap-status.sh --verdict), since the
# coordinator writes it and can shorten it.
def rework_cap:
  if utf8bytelength <= 600 then .
  else (explode | until((implode | utf8bytelength) <= 597; .[:-1]) | implode) + "..." end;

# ---- the listers' projections ------------------------------------------------
# What state-holding.sh, state-stored-set.sh, state-decision.sh and
# roadmap-status.sh print for --list, from a record. pick-facts.sh takes all of
# them from one read rather than running each lister, which would read the
# record once apiece (shirabe#840).
def holdings_list: .holdings;
def state_list: {run: (.run // []), standing: (.standing // []), work: (.work // [])};
def decisions_list: .decisions // {next: 1, entries: []};
# The Side effects Actions that are roadmap edits: a feature's Done
# (roadmap-status), a milestone verdict's (milestone-done, milestone-verdict)
# and a milestone's reopen (milestone-reopen).
def roadmap_edit_actions: ["roadmap-status", "milestone-done", "milestone-verdict", "milestone-reopen"];
# The pending roadmap pull requests, {unit, pull_request, attempted, action,
# how_to_confirm}: the Target is `<TAG> [#n](URL)`.
def pending_rows: roadmap_edit_actions as $acts
  | [.side_effects[] | select(.action as $a | any($acts[]; . == $a))
     | (.target | capture("^(?<unit>.+) (?<pr>\\[#[0-9]+\\]\\(https://github\\.com/[^)]+\\))$")) as $t
     | {unit: ($t.unit // .target), pull_request: ($t.pr // ""), attempted, action, how_to_confirm}];
def pending_list: pending_rows | map(del(.how_to_confirm));
