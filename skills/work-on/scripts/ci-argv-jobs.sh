#!/usr/bin/env bash
# ci-argv-jobs.sh -- which pull-request jobs run a given command: the
# argv-to-job lookup run-verification.sh --plan and --twins place commands by.
# Part of the work-on skill
#
# run-verification.sh sources it, and so does verification-changed.sh, which
# also reads the wfs.jsonl that ciaj_model leaves; run as a command, it answers
# the same questions as subcommands (Usage, below). It reads a ref's workflows through the coverage reader
# (scripts/ci-coverage-lib.sh: ccov_map_load, ccov_workflows_load,
# ccov_model) and answers two questions: for each command, given as the argv
# a step must run, which jobs of a pull request against the default branch run
# that argv, as a step's own or through a suite list the step runs (`jobs`);
# and, for each declared twin, whether its workflow and job are in the ref,
# whether the pull request starts the job, and by which names its checks
# report (`twins`).
# It is kept apart from run-verification.sh, and small, so it can move into
# the coverage library as is.
#
# A job runs a command for a pull request when all of these hold:
#   - its workflow is started by `pull_request`, and that trigger's filters
#     admit this change (a workflow only `pull_request_target` starts is no
#     twin: its run usually checks out the base branch, so its pass says
#     nothing about the change): `types`, when present, lists both
#     `opened` and `synchronize`, so every head of the pull request runs it;
#     `branches` admits the default branch and `branches-ignore` does not;
#     `paths` admits at least one changed path and `paths-ignore` leaves at
#     least one out, over the whole change and not its last push, as GitHub
#     compares a pull request. Patterns are GitHub's: `**` crosses `/`, `*`
#     does not, `**/` also matches no directory (`**/*.md` admits README.md),
#     a leading `!` excludes, the last match deciding. GitHub compares only
#     the first 3,000 changed files with a path filter, so a longer change is
#     read as not admitted;
#   - the job has no `if`, or one that is exactly
#     `github.event_name == 'pull_request'` (any other `if`, even one a pull
#     request passes, such as `always()`, is read as no twin: a later reading
#     can admit more), and every job it `needs`, followed through their own
#     `needs`, has such an `if` too (GitHub skips a job whose needed job was
#     skipped, so a need gated on a label, an actor or a draft keeps the job
#     off the pull request; a need the workflow doesn't define is read the
#     same way), has no `continue-on-error` other than `false` (a
#     job whose failure doesn't fail the check covers nothing), calls no
#     reusable workflow, sets no working
#     directory, and a pull request runs it on Linux or macOS: the reader's
#     platforms name one, and when its `runs-on` or matrix is an expression
#     that names `pull_request`, the pull-request side of it (the text after
#     `'pull_request'`, up to `||`) is what is read, so a job whose pull-request
#     runner names neither is no twin, whatever it runs on the default branch.
#     A macOS job counts as a Linux one does: hosted CI is what the merge
#     rests on, so a job covers a command on whichever OS the pull request
#     runs it;
#   - one of its `run:` steps has no `if`, or an `if` that is exactly
#     `runner.os == 'Linux'` or `runner.os == 'macOS'` naming an OS the job
#     runs on for a pull request, has no `continue-on-error` other than
#     `false`, sets no working directory, and either is exactly the argv: the
#     reader's argv for a single command whose first word is a script in the
#     tree, or, for a step the reader keeps as text because its first word is
#     not one, the text split on blanks when it holds only the characters a
#     path or flag is written with. A leading `./` is set aside on both sides,
#     as the reader does.
#   - or one such step runs a suite list (`scripts/run-suites.sh --list
#     <file>`, the reader's list step) and the argv is the `run` of a coverage
#     unit the reader joins to an entry of that list, and a pull request
#     starts that entry: its events name `pr`, its flags don't say
#     `ready-only`, no `SUITE_SLICE` is set in the step's env, its job's or
#     its workflow's (one a step writes to $GITHUB_ENV can't be seen), and
#     its paths are
#     `*`, or the change touches a path that makes the runner skip nothing (the
#     list itself, SUITE_RUN_PROTECTED or a directory of
#     SUITE_RUN_PROTECTED_DIRS in scripts/lib/suite-run.sh), or a changed path
#     matches one of its paths as the runner's `case` does
#     (`*` crossing `/`; a pattern with `[` is read as matching nothing).
#     The protected paths are those of the runner beside this script, while the
#     job runs the tree's, so they count only when both skip by the same text
#     (the model's `lists.same_skipping`); otherwise only the entry's paths do.
#     A changed path git prints in quotes (a `"`, a `\`, a control or a
#     non-ASCII character) reaches nothing: the runner reads it quoted.
#     The answer holds for the changed paths and the tree passed in. The job
#     diffs the pull request's merge commit against the current base; a
#     caller that wants the job's own answer passes those, as
#     verification-changed.sh does. run-verification.sh --plan passes the
#     diff from the merge-base and the tree at HEAD.
#     SUITE_SLICE is the only env guard here: a step that pins SUITE_EVENT
#     to anything but `pr` isn't read, and the map's drift check is what
#     holds the SUITE_EVENT a list step of a unit sets to `pr` (references/verification-map.md, the coverage drift check).
#     SUITE_SIGNOFF is no guard either: the runner skips only an entry a
#     local run signed off at this head, which ran it. For the same reason
#     a list step may also carry the sign-off `if`, exactly
#     `steps.<id>.outputs.all_signed_off != 'true'` where the job's step
#     `<id>` runs `scripts/signoff-decide.sh` on the same list, setting no
#     working directory, and neither step sets SUITE_EVENT or SUITE_READY
#     of its own, so both read the job's: it skips the step only when every
#     entry the runner would start is signed off. A step that isn't a list
#     step gets no such leave.
# Anything else is no twin. The lookup only ever finds fewer jobs than run:
# a command it finds no job for runs locally, so a doubt costs a local run,
# never a skipped check.
#
# Usage, sourced (the functions) or run (the subcommands, the same arguments):
#   ci-argv-jobs.sh model <repo root> <ref> <map file> <out dir>
#   ci-argv-jobs.sh jobs <out dir> <targets json> <changed json> <default branch>
#   ci-argv-jobs.sh twins <out dir> <twins json> <changed json> <default branch>
#
#   ciaj_model <repo root> <ref> <map file> <out dir>
#       Writes <out dir>/wfs.jsonl (the ref's workflows, as
#       ccov_workflows_load writes them) and <out dir>/model.json
#       (ccov_model's join, with the map's coverage units). The reader reads
#       the whole tree at <ref>, written into <out dir>/root: the workflows
#       (every .yml or .yaml directly under .github/workflows/), the suite
#       lists their steps run and the scripts their steps name, so a unit run
#       through a list is joined to the job that runs the list. Returns 2,
#       the reason on stderr, when the reader's tools are missing or it can't
#       read the tree, the map or a workflow.
#   ciaj_jobs <out dir> <targets json> <changed json> <default branch>
#       Prints one JSON array, an entry per target: {key, jobs:
#       [{workflow, job}...], missing: [<argv no job runs>...]}.
#       A target is {key, argvs: [[<word>...]...]}: the argvs one placement
#       needs run, every one of them (a command's own, or each of its
#       coverage units' `run`). `jobs` lists only the jobs that run every
#       one of the argvs: a placement records one job, the one its checks
#       are waited on and re-read by, so argvs spread over several jobs
#       place nothing. Returns 2 when jq fails.
#   ciaj_twins <out dir> <twins json> <changed json> <default branch>
#       Prints one JSON array, an entry per declared twin {key, workflow,
#       job}: the twin with `present`, `starts`, `why`, `never`, `checks`,
#       `many`, `names`, `legs` and `others` added. A twin is `present` when
#       its workflow (a path from the root, `./` set aside) is one of the
#       ref's workflows and one of its jobs is the job: its id or its `name`
#       equal to it, or, for a job with a matrix, to the part before a
#       trailing ` (<values>)`, or, for a job that calls a reusable workflow,
#       to the part before ` / `, with its ` (<values>)` set aside when the
#       calling job has a matrix. This is looser than the check names GitHub
#       reports (a bare id or matrix job passes too): it only has to tell a
#       twin that is gone from one that is there. A job whose `name` is an
#       expression can't be read and counts as present.
#       `starts` is true when the pull request runs that job on this change:
#       `pull_request` starts its workflow and admits the change, and the job's `if` and `needs` pass, by
#       the rules above; the job a reusable workflow of this tree runs is held
#       to the same `if` and `needs` rules there, and a called workflow that
#       can't be read starts nothing. When a name may stand for several jobs,
#       every one of them has to start. A job named by an expression alone is
#       a doubt too: no check could be told to be another's. The runner's system and
#       `continue-on-error` don't count: the map's author chose the job. `why`
#       says what stops it, null when nothing does. `starts` is false on a
#       doubt; `never` is true only when no event can start the workflow at
#       the head of this pull request, so there is no check to wait for.
#       `checks` is a regular
#       expression over the names GitHub reports the twin's checks by: every
#       leg of a matrix the twin names bare, the one leg it names with its
#       values. `many` is true when that may be more than one check, so one
#       that passed doesn't say the rest did.
#       `checks` can match a check of another job too, one whose name starts
#       the same, so three fields say how to tell them apart:
#       `names` lists every name the checks the twin stands for can have, or
#       is null when they can't be written out. Those are the name of each
#       leg, and the job's `name` as the workflow has it, which GitHub gives
#       a job it skips. A twin that names one leg with its values has that
#       name alone. A job can be written out when it calls no reusable
#       workflow, every expression in its name is `${{ matrix.<axis> }}`, no
#       name is longer than 90 characters, and its matrix, if it has one,
#       has one to three axes and at most 256 legs, no `include` and no
#       `exclude`, and only plain values: strings with no expression in them
#       and whole numbers of at most nine digits, none twice in an axis. Past
#       these limits the names GitHub would give aren't known well enough to
#       tell two jobs apart. The values of several axes are listed in every
#       order, so nothing rests on the order GitHub uses.
#       `legs` is how many checks the job reports at least: the legs of a
#       matrix that can be written out, or the entries of one that is a list
#       under `include` alone, when they all have a key whose values are
#       plain and differ from entry to entry; else 1. A name that several
#       jobs have stands for all of them, so their names are joined and their
#       legs added.
#       `others` is a regular expression over the names the other jobs of the
#       workflow can report, null when there are none: a job's written-out
#       names, or, for one that can't be written out, any name that fits it.
#       A twin written as a name with values, `Test (mac, 1)`, isn't read as
#       a leg of `Test` when the legs of `Test` can be written out, none of
#       them has that name and exactly one other job can report it: it's read
#       as that job.
#       Returns 2 when jq fails.
#
# Bash 3.2: no associative arrays, no mapfile. Each function runs in a
# subshell, so sourcing the coverage reader leaves the caller's shell as it
# was.

CIAJ_DIR=${BASH_SOURCE[0]%/*}
[ "$CIAJ_DIR" != "${BASH_SOURCE[0]}" ] || CIAJ_DIR=.
CIAJ_LIB="$CIAJ_DIR/../../../scripts/ci-coverage-lib.sh"

# The one reading of a pull request's trigger filters, and of a job's `if` and
# `needs`: the job lookup, the twin check and run-verification.sh's no-map
# route all start with it, so a filter reads the same wherever it is asked.
# shellcheck disable=SC2016 # a jq program: its $names are jq's, not the shell's
CIAJ_FILTER_JQ='
def list: if type == "array" then map(tostring) elif type == "string" then [.] else [] end;
# One of GitHub`s filter patterns as a regular expression over the whole path
# or branch: `*` stops at `/`, `**` does not, and `**/` at the start or after
# a `/` also matches no directory at all, so `**/*.md` admits README.md and
# `docs/**/*.md` admits docs/a.md. `?`, `+` and `[]` mean what they do in a
# regular expression.
def gh_re:
  def one: gsub("(?<c>[.(){}|^$\\\\])"; "\\\(.c)") | gsub("\\*"; "[^/]*");
  split("**") as $s
  | reduce range(1; $s | length) as $i ("^" + (($s[0] // "") | one);
      if (($i == 1 and $s[0] == "") or ($s[$i - 1] | endswith("/"))) and ($s[$i] | startswith("/"))
      then . + "(.*/)?" + ($s[$i][1:] | one)
      else . + ".*" + ($s[$i] | one) end)
  | . + "$";
def admits($s): reduce .[] as $p (false;
    if ($p | startswith("!")) then (if ($s | test($p[1:] | gh_re)) then false else . end)
    else (if ($s | test($p | gh_re)) then true else . end) end);
# How many changed files GitHub compares with a path filter: a match after
# them does not start the workflow. The order it lists them in is its own, so
# a longer change can not be judged here.
def path_filter_files: 3000;
# The filters of the pull_request trigger, {} when it carries none. It is
# asked only of a workflow by_pull_request holds for.
def pr_on:
  (.on // .["true"] // null)
  | if type == "object" then (.pull_request // {} | if type == "object" then . else {} end) else {} end;
# Whether pull_request itself starts the workflow. The run of one that only
# pull_request_target starts usually checks out the base branch, so no check
# is ever left to it.
def by_pull_request:
  (.on // .["true"] // null)
  | if type == "object" then has("pull_request") else (list | index(["pull_request"])) != null end;
# The filter of a trigger, $f, that leaves this change out for certain, as words
# to print, or null. Null too when there is only a doubt (a `types` filter, a
# change past the files GitHub compares): filter_stops names those.
def leaves_out($f; $changed; $base):
    if ($f | has("branches")) and ($f.branches | list | admits($base) | not) then
      "its workflow\u0027s `branches` filter leaves out `\($base)`"
    elif ($f | has("branches-ignore")) and ($f["branches-ignore"] | list | admits($base)) then
      "its workflow\u0027s `branches-ignore` filter lists `\($base)`"
    elif ($changed | length) > path_filter_files then null
    elif ($f | has("paths")) and (any($changed[]; . as $c | $f.paths | list | admits($c)) | not) then
      "its workflow\u0027s `paths` filter matches no changed file"
    elif ($f | has("paths-ignore")) and (any($changed[]; . as $c | $f["paths-ignore"] | list | admits($c) | not) | not) then
      "its workflow\u0027s `paths-ignore` filter matches every changed file"
    else null end;
# Why the filters of the trigger keep this change from starting the workflow,
# or may, as words to print, or null when they admit it.
def filter_stops($changed; $base):
  pr_on as $f
  | if ($f | has("types")) and (($f.types | list) as $t | ($t | index(["opened"])) == null or ($t | index(["synchronize"])) == null) then
      "its workflow\u0027s `types` filter does not list both `opened` and `synchronize`"
    else leaves_out($f; $changed; $base)
      // (if (($f | has("paths")) or ($f | has("paths-ignore"))) and ($changed | length) > path_filter_files then
            "its workflow filters on paths, and GitHub compares only the first \(path_filter_files) of the \($changed | length) changed files"
          else null end) end;
# Whether no event can start the workflow at the head of this pull request:
# each pull request trigger it has leaves the change out, and it has no trigger
# besides, such as `push`, that could. One started by hand or on a
# schedule is not counted, nor is a call, which reports under its caller.
def never_starts($changed; $base):
  (.on // .["true"] // null)
  as $on | ($on | if type == "object" then keys else list end) as $events
  | ($events | length) > 0
    and ($events - ["pull_request", "pull_request_target", "workflow_dispatch", "workflow_call", "schedule"]) == []
    and all($events[] | select(startswith("pull_request"));
            . as $e | leaves_out(($on | if type == "object" then .[$e] else null end | if type == "object" then . else {} end);
                                 $changed; $base) != null);
def reaches($changed; $base): filter_stops($changed; $base) == null;
# A job a pull request runs, by its if: none, or exactly
# the comparison of github.event_name with the pull_request string (either
# order, inside an expression or not), which only a run that pull_request
# itself started passes.
def job_pr_if: . == null or (type == "string" and test("^\\s*(\\$\\{\\{\\s*)?(github\\.event_name\\s*==\\s*\u0027pull_request\u0027|\u0027pull_request\u0027\\s*==\\s*github\\.event_name)\\s*(\\}\\}\\s*)?$"));
# Every job the named one needs, followed through their own needs, is one a
# pull request runs by its if: GitHub skips a job whose needed job was
# skipped, so a need behind any other if keeps the job off the pull request.
# A need the workflow does not define, or a cycle, is read the same way.
def needs_run($doc; $name; $seen):
  ($doc.jobs[$name].needs | list) | all(.[]; . as $n
    | ($seen | index([$n])) == null and ($doc.jobs[$n] | type) == "object"
      and ($doc.jobs[$n].if | job_pr_if) and needs_run($doc; $n; $seen + [$n]));
'

# shellcheck disable=SC2016 # a jq program: its $names are jq's, not the shell's
CIAJ_JOBS_JQ="$CIAJ_FILTER_JQ"'
def norm: if length > 0 then [(.[0] | ltrimstr("./"))] + .[1:] else . end;
# The operating systems a pull request runs the job on, linux and/or macos:
# an expression naming pull_request is read for its pull-request side;
# anything else by the platforms the reader gives.
def oses: [if test("ubuntu|linux"; "i") then "linux" else empty end,
           if test("macos"; "i") then "macos" else empty end];
def pr_oses($j; $doc):
  ([$doc.jobs[$j.job]["runs-on"], ($doc.jobs[$j.job].strategy.matrix? // null)] | tojson) as $text
  | if ($text | test("pull_request")) then
      $text | split("pull_request")[1:] | join("pull_request") | split("||")[0] | oses
    else ($j.platforms // []) | map(select(. == "linux" or . == "macos")) end;
# A step a pull request runs on one of the operating systems of the job: no if,
# or a plain runner.os comparison naming one of them.
def step_on($os):
  if . == null then true
  else (capture("^\\s*(\\$\\{\\{\\s*)?runner\\.os\\s*==\\s*\u0027(?<os>Linux|macOS)\u0027\\s*(\\}\\}\\s*)?$")? // null) as $m
    | $m != null and ($os | index([$m.os | ascii_downcase])) != null end;
# A list step`s if that skips it only when a local run signed off, at this
# head, every entry of its list the runner would start: exactly
# steps.<id>.outputs.all_signed_off != true (quoted), where the job`s step
# <id> runs scripts/signoff-decide.sh on that same list, with no working
# directory, and neither that step nor the list step ($lenv is its env)
# sets SUITE_EVENT or SUITE_READY of its own: both read the job`s, so the
# decide step selects the entries the list step does. A signed-off entry
# ran and passed locally at the head, so the skip leaves no check unrun.
def own_event_env:
  (. // {}) | type != "object" or has("SUITE_EVENT") or has("SUITE_READY");
def signoff_if($dsteps; $file; $lenv):
  type == "string"
  and ($lenv | own_event_env | not)
  and ((capture("^\\s*(\\$\\{\\{\\s*)?steps\\.(?<id>[A-Za-z0-9_-]+)\\.outputs\\.all_signed_off\\s*!=\\s*\u0027true\u0027\\s*(\\}\\}\\s*)?$")? // null) as $m
       | $m != null
         and any(($dsteps | if type == "array" then .[] else empty end);
                 type == "object" and .id == $m.id and (.run | type) == "string"
                 and (has("working-directory") | not)
                 and (.env | own_event_env | not)
                 and ([.run | splits("\\s+") | select(length > 0) | ltrimstr("./")] as $w
                      | $w == ["bash", "scripts/signoff-decide.sh", $file]
                        or $w == ["scripts/signoff-decide.sh", $file])));
# A failure that fails the check: no continue-on-error, or one that is false.
def fails_check: . == null or . == false;
def step_argv:
  if .kind == "command" then .argv
  elif ((.why // "") | startswith("its first word, "))
       and (.text | test("^[A-Za-z0-9_./=:,+@%-]+([ \\t]+[A-Za-z0-9_./=:,+@%-]+)*$"))
    then [.text | splits("[ \\t]+") | select(length > 0)] | norm
  else null end;
# A changed path a pattern of a list entry matches, as the runner`s `case`
# does: `*` crosses `/`, `?` is one character; a pattern with `[` matches
# nothing here, so it never reads as reached when the runner might skip it.
def case_re: "^" + (gsub("(?<c>[.(){}|^$+\\\\])"; "\\\(.c)") | gsub("\\*"; ".*") | gsub("\\?"; ".")) + "$";
def case_hits($changed):
  split(",") | map(sub("^\\s+"; "") | sub("\\s+$"; "")) | map(select(length > 0))
  | any(.[]; . as $g | ($g | test("\\[") | not) and any($changed[]; test($g | case_re)));
# A path git prints as it is, not in quotes.
def unquoted: test("[^ -~]|[\"\\\\]") | not;
# The change touches a path that makes the runner skip no entry of the list.
def skips_nothing($lists; $file; $changed):
  $lists.same_skipping == true
  and any($changed[]; . as $p
          | $p == $file or ($lists.protected | index([$p])) != null
            or any($lists.protected_dirs[]; . as $d | $p | startswith($d)));
# A list entry a pull request starts, as the runner reads it. $all: the change
# makes the runner skip none.
def entry_runs($changed; $all):
  (.events | index(["pr"])) != null
  and ((.flags | split(",") | map(sub("^\\s+"; "") | sub("\\s+$"; ""))) | index(["ready-only"])) == null
  and ((.paths | sub("^\\s+"; "") | sub("\\s+$"; "")) == "*" or $all or (.paths | case_hits($changed)));
# The units argvs a list step runs: each unit the reader joined to an entry
# of the list, when a pull request starts that entry and the step sets no
# slice.
def list_argvs($j; $runs; $changed):
  if .kind == "list" and (.list.report | not) and all(.env[]?; .name != "SUITE_SLICE") then
    . as $s
    | ($changed | map(select(unquoted))) as $seen
    | skips_nothing($model[0].lists; $s.list.file; $seen) as $all
    | $j.list_units[]? | select(.n == $s.n and (.entry | entry_runs($seen; $all)))
    | $runs[.unit] // empty
  else empty end;

($wfs | map({key: .workflow, value: .doc}) | from_entries) as $docs
| ($model[0].map.units // [] | map({key: .id, value: (.run | norm)}) | from_entries) as $runs
| [$model[0].jobs[]
   | . as $j
   | $docs[$j.workflow] as $doc
   | select($j.pr_started == true and ($doc | by_pull_request))
   | select($j.uses == null and ($j.if | job_pr_if) and ($j.workdir | not))
   | select($doc | reaches($changed; $base))
   | select($doc.jobs[$j.job]["continue-on-error"] | fails_check)
   | select(needs_run($doc; $j.job; [$j.job]))
   | pr_oses($j; $doc) as $os
   | select($os | length > 0)
   | {workflow: $j.workflow, job: $j.job,
      argvs: [$j.steps[] | select((.workdir | not)
                             and ($doc.jobs[$j.job].steps[.n - 1]["continue-on-error"] | fails_check))
                      | . as $s
                      | if ($s.if | step_on($os)) then
                          ((step_argv | select(. != null)), list_argvs($j; $runs; $changed))
                        elif $s.kind == "list"
                             and ($s.if | signoff_if($doc.jobs[$j.job].steps; $s.list.file;
                                                    $doc.jobs[$j.job].steps[$s.n - 1].env)) then
                          list_argvs($j; $runs; $changed)
                        else empty end]}] as $jobs
| [$targets[]
   | . as $t
   | [$t.argvs[] | norm] as $want
   | {key: $t.key,
      jobs: [$jobs[] | . as $jb | select(all($want[]; . as $a | $jb.argvs | index([$a]) != null)) | {workflow, job}],
      missing: [$want[] | . as $a | select(all($jobs[]; .argvs | index([$a]) == null))]}]
'

# shellcheck disable=SC2016 # a jq program: its $names are jq's, not the shell's
CIAJ_TWINS_JQ="$CIAJ_FILTER_JQ"'
def bare: ltrimstr("./");
def entries: (.jobs? // {}) | if type == "object" then to_entries[] | select((.value | type) == "object") else empty end;
def name_of: (.name // null) | if type == "string" and . != "" then . else null end;
# A `name` with no text of its own: a check of any name could be this job`s.
def nameless: name_of | . != null and ([splits("\\$\\{\\{.*?\\}\\}")] | join("") | test("\\S") | not);
def has_matrix: (.strategy.matrix? // null) != null;
# How a check of this workflow names the job (.key, .value): by its id or its
# name, a matrix job`s with its values in parentheses, a reusable call`s with
# the called job after ` / ` (and the caller`s values, when it has a matrix).
# Looser than GitHub`s check names on purpose: a bare id or matrix job
# passes, since a twin is only held when it is plainly gone. Gives
# {id, vals, inner, sure}, `vals` the values and `inner` the called job when
# the name carries them; a job whose own name is an expression can be read
# only as a maybe (`sure` false), and any other job gives nothing.
def reads($job):
  .key as $id | .value as $def | ($def | name_of) as $n
  | def base($b):
      if $b == $id or $b == $n then {vals: null}
      elif $def | has_matrix then
        (($b | capture("^(?<c>.*) (?<v>\\(.*\\))$")? // null) as $m
         | if $m != null and ($m.c == $id or $m.c == $n) then {vals: $m.v} else empty end)
      else empty end;
    ([(base($job) + {inner: null}),
      (if (($def.uses? // null) | type) == "string"
       then (($job | capture("^(?<b>.*?) / (?<i>.*)$")? // null) as $m
             | if $m == null then empty else base($m.b) + {inner: $m.i} end)
       else empty end)] | first // null) as $hit
  | if $hit != null then $hit + {id: $id, sure: true}
    elif $n != null and ($n | test("\\$\\{\\{")) then {id: $id, vals: null, inner: null, sure: false}
    else empty end;
# The jobs a name may stand for: those it surely names, else every maybe.
def named($job):
  [entries | reads($job)] | if any(.[]; .sure) then map(select(.sure)) else . end;
# The workflow of this tree a job calls, or null: one of another repository
# can not be read here.
def called($docs):
  (.uses // "") | if type == "string" and startswith("./") then $docs[bare] // null else null end;
# Why a pull request that starts the workflow might still not run the job, as
# words to print, or null when it runs. The job a reusable call runs is held
# to the same rules in the called workflow, which reads the event of its
# caller. $deep stops a call that comes back to itself; GitHub allows fewer
# levels than that.
def job_stops($docs; $doc; $m; $deep):
  $doc.jobs[$m.id] as $j
  | if ($j.if | job_pr_if | not) then "its job `\($m.id)` has an `if` that is not known to pass on a pull request"
    elif (needs_run($doc; $m.id; [$m.id]) | not) then "a job that `\($m.id)` needs is not known to run on a pull request"
    elif ($j.uses // null) == null then null
    else ($j | called($docs)) as $c
      | if $c == null or $deep > 10 then "the workflow its job `\($m.id)` calls can not be read"
        else ($c | if $m.inner == null then [entries | {id: .key, inner: null}] else named($m.inner) end) as $in
          | if ($in | length) == 0 then "the workflow its job `\($m.id)` calls has no such job"
            else [$in[] as $i | job_stops($docs; $c; $i; $deep + 1) | select(. != null)] | .[0] end
        end
    end;
# The names GitHub reports the checks of a twin by, as a regular expression
# over the whole name: the job`s own `name`, or its id without one, an
# expression in it standing for any text; then the values a matrix adds, those
# the twin names or any; then the called job of a reusable call, the one the
# twin names or every one. A maybe is reported by the very name the twin gives.
def lit: gsub("(?<c>[.()\\[\\]{}|^$+*?\\\\])"; "\\\(.c)");
def check_re($docs; $doc; $m; $job; $deep):
  if ($m.sure | not) then $job | lit
  else $doc.jobs[$m.id] as $j
    | (($j | name_of) // $m.id | [splits("\\$\\{\\{.*?\\}\\}")] | map(lit) | join(".*"))
      + (if $m.vals != null then " " + ($m.vals | lit) elif ($j | has_matrix) then "( \\(.*\\))?" else "" end)
      + (if ($j.uses // null) == null then ""
         elif $m.inner == null then " / .*"
         else ($j | called($docs)) as $c
           | (if $c == null or $deep > 10 then [] else ($c | named($m.inner)) end) as $in
           | " / " + (if ($in | length) == 0 then $m.inner | lit
                      else "(" + ([$in[] as $i | check_re($docs; $c; $i; $m.inner; $deep + 1)] | join("|")) + ")" end)
         end)
  end;
# The legs of a matrix, each an object of its axes and their values as text;
# null when they can not be written out.
def plain_values:
  type == "array" and length > 0 and length == (map(tostring) | unique | length)
  and all(.[]; (type == "number" and . == floor and . < 1000000000 and . > -1000000000)
               or (type == "string" and test("\\A\\S(.*\\S)?\\z") and (test("\\$\\{\\{") | not)));
def leg_values:
  .strategy.matrix as $x
  | if ($x | type) != "object" or ($x | length) == 0 or ($x | length) > 3
       or ($x | has("include") or has("exclude")) or ([$x[] | plain_values] | all | not)
       or ([$x[] | length] | reduce .[] as $n (1; . * $n)) > 256 then null
    else [[$x | to_entries[] | .key as $k | [.value[] | {($k): (if type == "number" then floor else . end | tostring)}]]
          | combinations | add] end;
# How many legs a matrix has when it is a list under `include` alone. GitHub
# may merge an entry into a leg it does not contradict, so the entries are
# counted only when a key they all have tells each from the others; else 1.
def include_legs:
  .strategy.matrix as $x
  | if ($x | type) == "object" and ($x | keys) == ["include"] and ($x.include | type) == "array"
       and ($x.include | length) > 0 and all($x.include[]; type == "object")
       and any($x.include[0] | keys[]; . as $k | $x.include | map(.[$k]) | plain_values)
    then $x.include | length else 1 end;
# {names, legs} of the job a twin surely names: every name its checks can have,
# or null, and how many checks it reports at least. GitHub adds the values of
# a leg to a name without an expression, and to no other.
def orders: if length < 2 then [.] else [range(length) as $i | [.[$i]] + (del(.[$i]) | orders[])] end;
def own_names($doc; $m):
  $doc.jobs[$m.id] as $j
  | (($j | name_of) // $m.id) as $n
  | {names: null, legs: 1} as $open
  | ($n | [splits("\\$\\{\\{\\s*matrix\\.[A-Za-z_][A-Za-z0-9_-]*\\s*\\}\\}")] | join("") | test("\\$\\{\\{")) as $other
  | [$n | scan("\\$\\{\\{\\s*matrix\\.([A-Za-z_][A-Za-z0-9_-]*)\\s*\\}\\}") | .[0]] as $axes
  | if ($m.sure | not) or $other or ($j.uses // null) != null then $open
    elif $m.vals != null then if ($axes | length) == 0 then {names: [$n + " " + $m.vals], legs: 1} else $open end
    elif ($j | has_matrix | not) then if ($axes | length) == 0 then {names: [$n], legs: 1} else $open end
    else ($j | leg_values) as $v
      | if $v == null then $open + {legs: ($j | include_legs)}
        elif any($axes[]; . as $a | $v[0] | has($a) | not) then $open
        else {legs: ($v | length),
              names: ([$n] + [$v[] as $leg
                | if ($axes | length) > 0 then
                    $n | gsub("\\$\\{\\{\\s*matrix\\.(?<a>[A-Za-z_][A-Za-z0-9_-]*)\\s*\\}\\}"; $leg[.a])
                  else [$leg[]] | orders[] | $n + " (" + join(", ") + ")" end])} end end
  | if .names != null and any(.names[]; length > 90) then $open else . end;
# The names the other jobs of the workflow can report, as a regular expression,
# or null: the names own_names writes out, else those check_re gives. A job
# that calls a workflow is reported by its own name too, when it is skipped.
# When the twin is only a maybe, the jobs that could report its name can not be
# told apart, so with several of them each is another job.
def others_re($docs; $doc; $found; $job):
  def re($d; $id): check_re($docs; $d; {id: $id, vals: null, inner: null, sure: true}; $job; 0);
  def names_re($id):
    own_names($doc; {id: $id, vals: null, inner: null, sure: true}).names as $n
    | if $n != null then $n | map(lit) | join("|")
      elif ($doc.jobs[$id].uses // null) != null then re($doc; $id) + "|" + re($doc | del(.jobs[$id].uses); $id)
      else re($doc; $id) end;
  ([$found[] | select(.sure | not) | .id | select(re($doc; .) as $r | $job | test("^(" + $r + ")$"))]) as $maybes
  | ($found | map(.id)) as $mine
  | [$doc | entries | .key
     | select(. as $id | ($mine | index([$id])) == null or (($maybes | length) > 1 and ($maybes | index([$id])) != null))
     | names_re(.)]
  | if length == 0 then null else "^(" + join("|") + ")$" end;
# The jobs a twin stands for: those `named` gives, but a leg its job is known
# not to have is the leg of the one other job that can report that name.
def twin_jobs($docs; $doc; $job):
  def fits: . as $id | {id: $id, vals: null, inner: null, sure: true} as $m
    | own_names($doc; $m).names as $n
    | if $n != null then ($n | index([$job])) != null
      else check_re($docs; $doc; $m; $job; 0) as $r | $job | test("^(" + $r + ")$") end;
  [$doc | named($job)[] as $m
   | if $m.sure and $m.vals != null and $m.inner == null
        and (own_names($doc; $m + {vals: null}).names as $n | $n != null and ($n | index([$job])) == null) then
       [$doc | entries | select(.key != $m.id and (.key | fits))] as $o
       | [$o[] | reads($job)] as $r
       | if ($o | length) == 1 and ($r | length) == 1 then $r[0] else $m end
     else $m end] | reduce .[] as $m ([]; if any(.[]; .id == $m.id) then . else . + [$m] end);
($wfs | map({key: (.workflow | bare), value: .doc}) | from_entries) as $docs
| ([$model[0].jobs[] | select(.pr_started == true) | .workflow | bare] | unique) as $started
| [$twins[]
   | . as $t
   | ($t.workflow | bare) as $wf
   | ($docs[$wf] // null) as $doc
   | (if ($doc | type) == "object" then twin_jobs($docs; $doc; $t.job) else [] end) as $found
   | $t + (if ($found | length) == 0 then {present: false, starts: false, why: null, never: false, checks: null, many: null,
                  names: null, legs: null, others: null}
           else (if ($started | index([$wf])) == null then "no pull request starts its workflow"
                elif ($doc | by_pull_request | not) then
                  "only `pull_request_target` starts its workflow, and such a run usually checks out the base branch, so its pass says nothing about this change"
                else ($doc | filter_stops($changed; $base))
                     // (first($found[] | select(.sure and ($doc.jobs[.id] | nameless))
                               | "its job `\(.id)` is named by an expression alone, so its checks can not be told from the others") // null)
                     // ([$found[] as $m | job_stops($docs; $doc; $m; 0) | select(. != null)] | .[0]) end) as $why
             | {present: true, starts: ($why == null), why: $why, never: ($doc | never_starts($changed; $base)),
                checks: ("^(" + ([$found[] as $m | check_re($docs; $doc; $m; $t.job; 0)] | join("|")) + ")$")}
               # Open text and an alternative are the two ways check_re lets
               # one name cover several checks.
               | .many = (.checks | contains(".*") or contains("|"))
               | ([$found[] as $m | own_names($doc; $m)]) as $own
               | .names = (if any($own[]; .names == null) then null else [$own[].names[]] | reduce .[] as $n ([]; if index([$n]) then . else . + [$n] end) end)
               | .legs = (if all($found[]; .sure) then [$own[].legs] | add else 1 end)
               | .others = others_re($docs; $doc; $found; $t.job) end)]
'

ciaj_model() (
    root=$1 ref=$2 map=$3 out=$4
    # shellcheck source=../../../scripts/ci-coverage-lib.sh
    . "$CIAJ_LIB" || { echo "ci-argv-jobs: could not load the coverage reader" >&2; exit 2; }
    ccov_tools_ok || exit 2
    mkdir -p "$out/root" || { echo "ci-argv-jobs: could not create $out/root" >&2; exit 2; }
    # The whole tree at the ref, as the reader reads a checkout: it finds a
    # step's script in it and joins a step that runs a suite list to the
    # list's units through the list file. git archive honours the tree's
    # .gitattributes: a path marked export-ignore is left out, so a workflow
    # under it reads as not a file below.
    git -C "$root" archive --format=tar -o "$out/tree.tar" "$ref" \
        || { echo "ci-argv-jobs: could not read the tree at $ref" >&2; exit 2; }
    tar -xf "$out/tree.tar" -C "$out/root" \
        || { echo "ci-argv-jobs: could not write the tree at $ref" >&2; exit 2; }
    rm -f "$out/tree.tar"
    names=$(git -C "$root" ls-tree --name-only "$ref" -- .github/workflows/) \
        || { echo "ci-argv-jobs: could not list the workflows at $ref" >&2; exit 2; }
    files=""
    while IFS= read -r wf; do
        case "$wf" in
            .github/workflows/*.yml|.github/workflows/*.yaml) ;;
            *) continue ;;
        esac
        case "${wf#.github/workflows/}" in */*) continue ;; esac
        [ -f "$out/root/$wf" ] || { echo "ci-argv-jobs: $wf at $ref is not a file in git archive's tree (export-ignore in .gitattributes?)" >&2; exit 2; }
        files="$files$out/root/$wf"$'\n'
    done <<EOF
$names
EOF
    ccov_map_load "$map" > "$out/map.json" || exit 2
    # One path per line, none with a blank: the workflow names come from the
    # ls-tree above, under a directory this function made.
    # shellcheck disable=SC2086
    (IFS=$'\n'; ccov_workflows_load "$out/root" "$out/wfs.jsonl" $files) || exit 2
    ccov_model "$out/root" "$out/map.json" "$out/wfs.jsonl" > "$out/model.json" || exit 2
    jq -e '.jobs | type == "array"' "$out/model.json" >/dev/null \
        || { echo "ci-argv-jobs: the coverage reader gave no jobs: $(jq -r '.error // "unreadable"' "$out/model.json")" >&2; exit 2; }
)

# Both take the changed list on stdin: Linux allows one argument 128 KiB, which
# a change of a few thousand files is past.
ciaj_jobs() (
    printf '%s\n' "$3" | jq -cn --slurpfile model "$1/model.json" --slurpfile wfs "$1/wfs.jsonl" \
        --argjson targets "$2" --arg base "$4" 'input as $changed | '"$CIAJ_JOBS_JQ" \
        || { echo "ci-argv-jobs: the job lookup failed" >&2; exit 2; }
)

ciaj_twins() (
    printf '%s\n' "$3" | jq -cn --slurpfile model "$1/model.json" --slurpfile wfs "$1/wfs.jsonl" \
        --argjson twins "$2" --arg base "$4" 'input as $changed | '"$CIAJ_TWINS_JQ" \
        || { echo "ci-argv-jobs: the twin check failed" >&2; exit 2; }
)

# Run as a command rather than sourced, the same functions are its
# subcommands, so an agent or a script can ask the question in one command.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    set -u
    case "${1-}" in
        model) [ $# -eq 5 ] || { echo "usage: ci-argv-jobs.sh model <repo root> <ref> <map file> <out dir>" >&2; exit 2; }
               ciaj_model "$2" "$3" "$4" "$5"; exit $? ;;
        jobs) [ $# -eq 5 ] || { echo "usage: ci-argv-jobs.sh jobs <out dir> <targets json> <changed json> <default branch>" >&2; exit 2; }
              ciaj_jobs "$2" "$3" "$4" "$5"; exit $? ;;
        twins) [ $# -eq 5 ] || { echo "usage: ci-argv-jobs.sh twins <out dir> <twins json> <changed json> <default branch>" >&2; exit 2; }
               ciaj_twins "$2" "$3" "$4" "$5"; exit $? ;;
        *) echo "usage: ci-argv-jobs.sh model|jobs|twins ..." >&2; exit 2 ;;
    esac
fi
