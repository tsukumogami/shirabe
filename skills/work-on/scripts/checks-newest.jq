# checks-newest.jq -- the rules checks-newest.sh judges a list by. Its header
# says what they mean; this file is only run by it.
#
# --slurpfile runs   every run at the head, each with `ours`: whether it
#                    counts for this pull request
# --slurpfile jobs   {"<run id>": [its jobs]}, for the runs `need` names
# --slurpfile files  null, or {pull_request: [{path, text}], pull_request_target: [...]},
#                    or {unread: <why>} when they can't be read
# --slurpfile off    paths of the workflows GitHub lists as disabled
# --argjson facts    {now, ready, updated, open, draft, mergeable}: seconds, and
#                    ready is null for a draft or with no ready event to see
# --argjson settle, limit   seconds
# --arg     mode     held (whether being marked ready can matter to any workflow),
#                    need (which runs' jobs to read), idle (whether a workflow
#                    with no run at the head is waited for), or judge

def secs: sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601;
def time: if type == "string" then (try secs catch 0) else 0 end;
def bucket: if . == "SUCCESS" then "pass"
    elif . == "SKIPPED" or . == "NEUTRAL" then "skipping"
    elif IN("FAILURE", "ERROR", "TIMED_OUT", "ACTION_REQUIRED", "STARTUP_FAILURE") then "fail"
    elif . == "CANCELLED" then "cancel"
    else "pending" end;

# ---- the triggers ----------------------------------------------------------
# listens($event), on a workflow file's text: {on: yes|no|unknown, sync, why},
# sync saying whether a push starts it too. It reads `on:` as a string, a list
# or a map, quoted or not, and calls any other form unknown, with why. Every
# mention of ready_for_review in `on:` has to be in an event's `types:` list that
# was read in full; when one isn't, both events are unknown.
def indent: capture("^(?<i> *)").i | length;
def dark($why): {on: "unknown", sync: false, why: $why};
def reads($event):
    [ gsub("\r"; "") | split("\n")[] | select(test("^\\s*(#|$)") | not) | sub("\\s+#.*$"; "") ] as $l
    | {on: "no", sync: false} as $no
    | if any($l[]; contains("ready_for_review")) | not then $no
      else [ range($l | length) | select($l[.] | test("^(on|\"on\"|'on')\\s*:")) ] as $at
        | if ($at | length) != 1 then dark("it doesn't have exactly one `on:` at the start of a line")
          else $l[$at[0] + 1:] as $rest
            | ([ range($rest | length) | select($rest[.] | test("^[^\\s\\-\\]]")) ] | first // ($rest | length)) as $end
            | ([$l[$at[0]]] + $rest[:$end]) as $b
            | if any($b[]; test("\t|<<\\s*:|[:\\-\\[,]\\s*[*&][A-Za-z_]")) then dark("its `on:` has a tab, an anchor, an alias or a merge key")
              elif any($b[]; contains("ready_for_review")) | not then $no
              else ([ $b[1:][] | indent ] | first // 0) as $first
                | $no + {seen: ([ $b[] | scan("ready_for_review") ] | length),
                         events: ([ $b[1:][] | select(indent == $first) | capture("^ *[\"']?(?<k>[A-Za-z_]+)[\"']?\\s*:").k ] | unique)} as $no
                | [ range(1; $b | length) | select($b[.] | test("^ +[\"']?" + $event + "[\"']?\\s*:")) ] as $e
                | if any($b[]; test("^\\S+\\s*:\\s*\\{|^ +[\"']?pull_request(_target)?[\"']?\\s*:\\s*\\S")) then dark("its `on:` gives an event's settings on one line")
                  elif ($e | length) == 0 then $no
                  elif ($e | length) > 1 then dark("its `on:` has \($event) more than once")
                  else ($b[$e[0]] | indent) as $in
                    | $b[$e[0] + 1:] as $r
                    | $r[:([ range($r | length) | select(($r[.] | indent) <= $in) ] | first // ($r | length))] as $s
                    | [ range($s | length) | select($s[.] | test("^ +[\"']?types[\"']?\\s*:")) ] as $t
                    | if ($t | length) == 0 then $no
                      elif ($t | length) > 1 then dark("its \($event) has `types:` more than once")
                      else ($s[$t[0]] | indent) as $ti
                        | $s[$t[0] + 1:] as $m
                        | ([$s[$t[0]] | sub("^[^:]*:"; "")]
                           + $m[:([ range($m | length) | select(($m[.] | indent) < $ti or ($m[.] | test("^ *[\"']?[A-Za-z_-]+[\"']?\\s*:"))) ]
                                  | first // ($m | length))] | join(" ")) as $v
                        | if ($v | test("^[\\[\\]A-Za-z_,\"' \\-]*$") | not) or ($v | test("[A-Za-z_]") | not) then dark("the `types:` of its \($event) isn't a plain list of names")
                          else [$v | scan("[A-Za-z_]+")] as $types
                            | $no + {named: (if ($v | contains("[")) == ($v | contains("]")) then [ $types[] | select(. == "ready_for_review") ] | length else 0 end),
                               on: (if $types | index("ready_for_review") != null then "yes" else "no" end),
                               sync: ($types | index("synchronize") != null), only: ($types | unique == ["ready_for_review"])} end
                      end
                  end
              end
          end
      end;
def listens($event):
    reads($event) as $r
    | ([ $r.events[]? as $e | reads($e).named // 0 ] | add // 0) as $named
    | if ($r.seen // 0) > $named then dark("its `on:` names ready_for_review outside a `types:` list this script can read") else $r end;

# ---- the conditions on drafts ----------------------------------------------
# on_drafts, on a workflow file's text: what an `if:` in it says about drafts, or
# null. A condition is its key's line and every line indented deeper, whatever
# form the value has, so `draft` anywhere in it is enough. Where a form can hide
# the word, the answer says that the `if:` can't be read.
def on_drafts:
    [ gsub("\r\n?"; "\n") | split("\n")[] | select(test("^\\s*(#|$)") | not)
      | sub("^(?<a>(?:[^'\"]|'[^']*'|\"[^\"]*\")*?)\\s#.*$"; .a) ] as $l
    | [ $l[] | indent ] as $in
    | [ range($l | length) as $i | $l[$i] | capture("^(?<at> *(?:- +)*)[\"']?if[\"']?\\s*:(?<v>.*)$") | (.at | length) as $at
        | ([ range($i + 1; $l | length) | select($in[.] <= $at) ] | first // ($l | length)) as $end
        | [.v] + $l[$i + 1:$end] | join("\n") ] as $ifs
    | ($l | join("\n")) as $all
    | if any($ifs[]; test("draft"; "i")) then "has a condition on drafts"
      elif any($ifs[]; contains("\\"))
        or (($all | test("draft"; "i")) and (($all | test("[{,]\\s*[\"']?if[\"']?\\s*:|(^|\n)[ -]*\\?\\s+[\"']?if\\b"))
            or any($ifs[]; test("^\\s*[*]") or (test("^\\s*[\"']") and (test("^\\s*(\"[^\"]*\"|'([^']|'')*')\\s*$") | not)))))
      then "has an `if:` that can't be read for certain"
      else null end;

# ---- the newest run of each workflow and event -----------------------------
. as $list
| $facts.now as $now
| $facts.ready as $ready
| ($ready // 0) as $since
| $runs[0] as $A
| [ $A[] | select(.ours) ] as $R
| ([ $R[] | select(.event | IN("pull_request", "pull_request_target")) | {event, path} ] | unique) as $ran
  # A run whose workflow file isn't among those read: deleted on the base branch,
  # say, or required from another repository. It counts as a file that can't be
  # read. GitHub's own workflows, under dynamic/, never have a file.
| "isn't among the workflow files read" as $gone
| def missing($event; $path): $files[0] != null and $files[0].unread == null
      and ($event | IN("pull_request", "pull_request_target")) and ($path // "" | startswith("dynamic/") | not)
      and (any($files[0][$event][]?; .path == $path) | not);
  .
| ([ select($files[0].unread != null)
     # No file at hand: every workflow with a run is unknown, and so is whether
     # one without a run starts.
     | ($ran[], {event: "pull_request", path: ".github/workflows"}) + dark($files[0].unread) ]
   + [ ("pull_request", "pull_request_target") as $ev
     | select($ready != null and $files[0] != null)
     | ($files[0][$ev] // [])[]
     | {event: $ev, path} + (.text | if type == "string" then listens($ev) else dark("GitHub gave its text cut short or not at all") end)
     | select(.on != "no") ]
   + [ $ran[] | select($ready != null and missing(.event; .path)) | . + dark("the file \($gone)") ]) as $L
| ($now < $since + $settle) as $early
  # Whether a run of the workflow from after "ready" is at the head, of either
  # event: a form this file can't read is unknown for both.
| def fresh($path): any($R[]; .path == $path and (.event | IN("pull_request", "pull_request_target")) and (.created_at | secs) >= $since);
  def listener($path; $event): first($L[] | select(.path == $path and .event == $event)) // null;
  # A listener with no run at the head, less one the facts say doesn't run for
  # this change.
  def idle: $L[] | . as $x
      | select($facts.open and (any($R[]; .path == $x.path and .event == $x.event) | not))
      | select(($x.on == "yes" and $x.sync and $facts.mergeable
                and any($R[]; .path != $x.path)
                and $now >= $ready + $settle
                and $now >= ([ $R[].created_at | secs ] | min) + $settle) | not)
      | select($x.on == "yes" or $early or (fresh($x.path) | not));
  # A commit status has no workflow and no event, and its link may be to a run
  # that only posted it. A check a job wrote through the API has a link of its
  # own choice: it is taken to be from its workflow's run when there is just one,
  # in its first attempt.
  def from_run: . as $c
      | if (.workflow // "") == "" and (.event // "") == "" then null
        else first((.link // "") | capture("/actions/runs/(?<id>[0-9]+)") | .id | tonumber)
          // ([ $R[] | select(($c.workflow // "") != "" and (.name == $c.workflow or .path == $c.workflow) and (($c.event // "") == "" or .event == $c.event)) ]
              | if length == 1 and (.[0].run_attempt // 1) == 1 then .[0].id else null end) end;
  def file_of($event; $path): ($files[0] // {})[$event][]? | select(.path == $path) | .text // "";
  # Why a skip that may be the draft's doesn't count, from this file, or nothing.
  def doubt($event; $path): if ($files[0].unread != null) and ($event | startswith("pull_request")) then $files[0].unread
      else ($files[0] // {})[$event][]? | select(.path == $path)
      | if .text == null then "GitHub gave \($path) cut short or not at all"
        else .text | on_drafts | select(. != null) | "\($path) \(.)" end end;
  # The workflows of this repository that one calls, and those they call: each
  # path its text names, whatever form the call has.
  def called($event; $path):
      def more: (. + [ .[] | file_of($event; .) | scan("\\./(\\.github/workflows/[^\\s\"'#,}\\]]+)")[0] ] | unique) as $n
          | if $n == . then . else $n | more end;
      [$path] | more | .[] | select(. != $path);
  # What decides a workflow and event: its newest run, or a run still to come
  # (wait), or nothing that can be told (unknown). A run from after "ready"
  # counts whatever the triggers say. A finished run that skipped every job
  # doesn't replace an earlier one, unless that one is from before "ready" and
  # "ready" starts the workflow. When that can't be told, neither run decides.
  def skipped_all: .status == "completed" and .conclusion == "skipped";
  ([ $R | group_by([.workflow_id, .event])[] | sort_by([(.created_at | secs), .id]) as $g
     | $g[-1] as $last
     | def before: $ready != null and (.created_at | secs) < $since;
       ([ $g[] | select(skipped_all | not) ][-1]) as $other
     | listener($last.path; $last.event) as $l
     | (if $other == null or ($last | skipped_all | not) then $last
        elif ($other | before) and ($last | before | not) and $l != null and $l.on == "yes" then $last
        else $other end) as $top
     | ($top | before) as $old
     | ($top.created_at | secs) as $born
     # Created so soon after "ready" that its event can be from the draft.
     | ($ready != null and ($old | not) and $born < $since + $settle) as $near
     | {k: [$top.workflow_id, $top.event], path: $top.path, event: $top.event, name: ([$top.name, $top.path | select(. != null and . != "")][0] // "a workflow without a name"), run: $top, on: $l.on, why: $l.why,
        over: (if $top.id == $last.id then null else $last.id end),
        # The runs since then. With one, and "ready" starting the workflow, a skip
        # counts when a run from before "ready" shows that a push has had its own,
        # or when nothing else starts it. Without either, a second run is waited for.
        near: (if $near then [ $g[] | select(before | not) | .id ] as $new
               | ($l != null and $l.on == "yes" and ($new | length) == 1) as $one
               | {runs: $new, counts: ($one and (any($g[]; before) or $l.only == true)), waits: $one} else null end),
        # For a run from before "ready" or right after it: why a job it skipped may
        # be the draft's, from its own file or one it calls, whose jobs are listed
        # as `<caller> / <job>`.
        drafts: (if $old or $near then first(doubt($top.event; $top.path), (select(missing($top.event; $top.path)) | "\($top.path) \($gone)")) // null else null end),
        # And the file that calls another repository's workflow.
        calls_out: (if $old then first(($top.path, called($top.event; $top.path)) as $p | file_of($top.event; $p)
            | select(test("(^|\n)[^#\n]*\\buses[\"']?\\s*:\\s*[\"']?[\\w.-]+/[\\w.-]+/\\.github/workflows/")) | $p) // null else null end),
        calls_drafts: (if $old or $near then first(called($top.event; $top.path) as $p | doubt($top.event; $p)) // null else null end),
        unknown: ($l != null and $l.on == "unknown" and ($early | not) and $old),
        wait: ($l != null and ($early or ($l.on == "yes" and $born < $since)))} ]) as $D
| def of_run($id): (first($A[] | select(.id == $id)) // null) as $r
      | if $r == null then null else first($D[] | select(.k == [$r.workflow_id, $r.event])) // null end;
  def start: (.run_started_at // .created_at) | time;
  def overdue: $now - ([$since, start] | max) > $limit;
  def going: .status != "completed";
  def listed_pending($run): any($list[]; .bucket == "pending" and from_run == $run.id);

  if $mode == "held" then
    $files[0] == null or $files[0].unread != null or any($ran[]; missing(.event; .path))
    or any(("pull_request", "pull_request_target") as $ev | $files[0][$ev][]? | .text
           | type != "string" or listens($ev).on != "no" or on_drafts != null; .)
  elif $mode == "idle" then any(idle; true)
  elif $mode == "need" then
    ([ $list[] | select(IN(.bucket; "pass", "skipping")) | from_run as $id | select($id != null) | of_run($id)
       | select(. != null and .run.id != $id and (.wait or .unknown | not) and (.run | going | not)) | .run.id ]
     + [ $D[] | select(.wait or .unknown | not) | .run | select(going and overdue) | . as $r | select(listed_pending($r) | not) | .id ])
    | unique
  else
    def row($name; $wf; $link; $event): {name: $name, workflow: $wf, link: $link, event: $event, description: "", completedAt: ""};
    def pending($at; $note): . + {state: "EXPECTED", bucket: "pending", note: $note,
        startedAt: (if $at > 0 then $at | todateiso8601 else "" end)};
    # Waiting can't settle it.
    def unsettled($note): . + {state: "UNSETTLED", bucket: "unreadable", startedAt: "", note: $note};
    def ran_out($from; $what): unsettled("\(.workflow): waited \($now - $from | floor) s for \($what), longer than the limit of \($limit) s, so it hasn't passed");
    # $d: a workflow with its path, and its `on` and `why` from listens.
    def dim($d): "\(.workflow): its triggers can't be told from \($d.path) (\($d.why))";
    def awaited($d): if $d.on == "unknown" then pending($since; "\(dim($d)), so a run from after the pull request was marked ready is waited for in the first \($settle) s")
        elif ($early | not) and $now - $since > $limit then ran_out($since; "a run from after the pull request was marked ready")
        else pending($since; "\(.workflow): starts when a pull request is marked ready (\($since | todateiso8601)), and no run from after that is listed yet") end;
    def unknown($d): unsettled("\(dim($d)), so it isn't known whether marking the pull request ready starts it");
    # The end of the wait is for what isn't listed: a run with a job queued or
    # running stays pending. Its age counts from its last sign of life.
    def stuck($run): ($run | overdue) and (listed_pending($run) | not)
        and (any($jobs[0]["\($run.id)"][]?; .status != "completed") | not);
    def held_by($run; $note): if stuck($run) then ran_out([$since, ($run | start)] | max;
            if .name == "" or .name == .workflow then "run \($run.id) to finish" else "\(.name) in run \($run.id)" end)
        else pending([($run | start), ($list[] | select(from_run == $run.id) | .startedAt, .completedAt | time)] | max; $note) end;
    def attempt: "\(.id) (attempt \(.run_attempt // 1))";
    # A run that ended without a check: a failed or cancelled run can still be
    # fixed or repeated, any other has nothing more to say.
    def well: .conclusion | IN("success", "skipped", "neutral");
    def ended_without($run; $note): unsettled($note) | if $run | well then . else .state = "MISSING" end;
    def how: if .conclusion == "action_required" then "is waiting for approval"
        elif .conclusion == "startup_failure" then "failed at start"
        else "ended as \(.conclusion // "unknown")" end;
    def without($run): "the newest run \($run.id) " + (if $run | well or .conclusion == "failure" then "ended without it" else "\($run | how) and doesn't list it" end);
    # A repeat lists the jobs it keeps under its own attempt, with the times
    # they had. So a job whose `attempt` is lower isn't part of the latest one.
    def left_out($run): .attempt != null and .attempt < ($run.run_attempt // 1);
    # A result of this run from before its latest attempt started.
    def stale($run): left_out($run) or ($run.run_attempt // 1) > 1 and ([.startedAt, .completedAt | time] | max) < ($run | start);
    # Whether that attempt can have ended before it reached every job. One that
    # failed lists the failed job, and repeating only the failed jobs keeps the
    # others' results.
    def cut_off($run): ($run | well | not)
        and ($run.conclusion != "failure" or (any($list[]; from_run == $run.id and (.bucket | IN("fail", "cancel"))) | not));
    # Waiting can't settle it, but an older failure can still be fixed. The
    # check stays as listed, and the message still names it and the run.
    def or_failed($was): if .state == "UNSETTLED" and ($was.bucket | IN("fail", "cancel")) then $was + {note} else . end;
    def of_job($was; $run): {name: $was.name, workflow: $was.workflow, link: (.html_url // ""), event: $run.event, description: "",
        state: ((if .status == "completed" then (.conclusion // "") else .status end) | ascii_upcase),
        startedAt: (.started_at // ""), completedAt: (.completed_at // "")} | . + {bucket: (.state | bucket)};
    # A skip from a run created just after "ready", whose event may still be the
    # draft's. What the other runs did with the job isn't looked up.
    def near_skip($d; $why):
        "\(.name) (\(.workflow)): run \($d.run.id), created right after the pull request was marked ready, skipped it, and \($why)" as $said
        | "push again for a new result, and mark a pull request ready only once a run at its newest commit is listed" as $way
        | if $d.near.counts then .
          elif $d.near.waits then ([$since, ($d.run | start)] | max) as $at
            | if $now - $at > $limit then ran_out($at; "a second run from after the pull request was marked ready, since run \($d.run.id) skipped \(.name) and \($why)") | .note += "; \($way)"
              else pending($at; "\($said), so a second run is waited for") end
          else unsettled("\($said), so it hasn't passed\(if ($d.near.runs | length) > 1 then " (runs since then: \($d.near.runs | map(tostring) | join(", ")))" else "" end); \($way)") end;
    def draft_skip($d): ($d.drafts // (if .name | contains(" / ") then $d.calls_drafts else null end)) as $why
        | if .state == "SKIPPED" and $why != null and $d.near != null then near_skip($d; $why)
          elif .state == "SKIPPED" and $why != null
          then unsettled("\(.name) (\(.workflow)): run \($d.run.id) skipped it before the pull request was marked ready, and \($why), so it hasn't passed")
          elif .state == "SKIPPED" and $d.calls_out != null and (.name | contains(" / "))
          then . + {note: "\(.name) (\(.workflow)): skipped in run \($d.run.id) before the pull request was marked ready, and it counts; \($d.calls_out) calls a workflow in another repository, where a condition on drafts isn't seen"}
          else . end;
    # What holds the list because a later run skipped every job says so.
    def passed_over($d): if $d.over == null or $d.wait or (.bucket | IN("pass", "skipping")) then .
        elif $d.unknown then .note += "; the later run \($d.over) skipped every job, so it doesn't settle that; push again for a new result"
        else .note = (.note // "\(.name) (\(.workflow)): \(.state | ascii_downcase) in run \($d.run.id)")
             + "; the later run \($d.over) skipped every job, so run \($d.run.id) still decides"
             + (if $d.run | going then "" else "; repeat that run, or push again, for a new result" end) end;

    [ $list[] | . as $c | from_run as $id
      | if $id == null then
          if ((.workflow // "") + (.event // "")) != "" and IN(.bucket; "pass", "skipping")
          then unsettled("\(.name) (\(.workflow)): its link names no run, so it isn't known which run it is from") else . end
        else of_run($id) as $d
        | if $d == null then
            if .bucket == "pass" or .bucket == "skipping" then
              ([.startedAt, .completedAt | time] | max) as $at
              | if $at > 0 and $now - $at > $limit then ran_out($at; "a run of this pull request")
                else pending($at; "\(.name) (\(.workflow)): the result is from run \($id), which isn't one of this pull request's runs at its head") end
            else . end
          elif $d.unknown then unknown($d) | or_failed($c)
          elif $d.wait then awaited($d) | or_failed($c)
          elif $d.run.id == $id then
            if (IN(.bucket; "pass", "skipping") and stale($d.run)) | not then draft_skip($d)
            elif $d.run | going then
              held_by($d.run; "\(.name) (\(.workflow)): the result is from before run \($d.run | attempt) started, and that is still going")
            elif cut_off($d.run) then
              ended_without($d.run; "\(.name) (\(.workflow)): the result is from before run \($d.run | attempt) started, and that \($d.run | how), so it hasn't passed")
            elif left_out($d.run) then
              if .bucket == "skipping" and ($d.run | well) then empty
              else ended_without($d.run; "\(.name) (\(.workflow)): run \($id) \(if .bucket == "pass" then "passed" else "skipped" end) it in attempt \(.attempt), but attempt \($d.run.run_attempt) ended without it, so it hasn't passed") end
            else draft_skip($d) end
          elif $d.run | going then
            held_by($d.run; "\(.name) (\(.workflow)): the result is from run \($id), and the newest run \($d.run | attempt) is still going") | or_failed($c)
          # A failed or cancelled check stays as it is: checks-superseded.sh
          # decides whether a newer run answers for it.
          elif IN(.bucket; "pass", "skipping") | not then .
          else ($jobs[0]["\($d.run.id)"] // []) as $j
            | [ $j[] | select(.name == $c.name) ] as $exact
            # A matrix job that is skipped is listed once, under its plain name.
            | [ $j[] | select(.name as $n | .conclusion == "skipped" and ($c.name | startswith($n + " ("))) ] as $plain
            | if ($exact | length) > 0 then $exact[] | of_job($c; $d.run) | draft_skip($d)
              elif .bucket == "skipping" or .description == "the workflow run" then empty
              elif ($plain | length) > 0 then $plain[0] | of_job($c; $d.run) | draft_skip($d)
              else ended_without($d.run; "\(.name) (\(.workflow)): run \($id) passed it, but \(without($d.run)), so it hasn't passed") end
          end
          | passed_over($d) | . + {k: $d.k}
        end ] as $judged
    | def judged($k; f): any($judged[]; .k == $k and f);
      def holds: IN(.bucket; "pass", "skipping") | not;
    # A run still going always holds the list: a repeat leaves out the jobs it
    # hasn't reached.
      [ $D[] | . as $d | select((.wait or .unknown | not) and (.run | going))
        | select(judged($d.k; .bucket == "pending" or .state == "UNSETTLED") | not)
        | row($d.name; $d.name; ($d.run.html_url // ""); $d.event)
        | held_by($d.run; "\($d.name): the newest run \($d.run | attempt) is still going") | passed_over($d) ] as $open
    # A newest run that ended badly and has nothing in the list to show for it:
    # it waits for approval, say, or failed before it had a job.
    | [ $D[] | . as $d | select($facts.open and (.event | startswith("pull_request")) and (.wait or .unknown | not))
        | select((.run | going or well | not) and (judged($d.k; holds) | not))
        | row($d.name; $d.name; ($d.run.html_url // ""); $d.event)
        | ended_without($d.run; "\($d.name): the newest run \($d.run | attempt) \($d.run | how), so its checks haven't passed") | passed_over($d) ] as $ended
    | [ $D[] | . as $d | select((.wait or .unknown) and (judged($d.k; holds) | not))
        | row($d.name; $d.name; ""; $d.event) | if $d.wait then awaited($d) else unknown($d) | passed_over($d) end ] as $next
    | [ idle | . as $x | select(.path as $p | $off[0] | index([$p]) == null)
        | row(.path; .path; ""; .event) | if $x.on == "yes" or $early then awaited($x) else unknown($x) end ] as $idle
    | (reduce ($judged + $open + $ended + $next + $idle)[] as $e ([];
          if any(.[]; [.name, .workflow, .event, .link, .bucket] == ($e | [.name, .workflow, .event, .link, .bucket])) then . else . + [$e] end)) as $out
    | {list: [ $out[] | del(.note, .k) ],
       notes: ([ $out[] | .note // empty ] | unique),
       # For a relevant check the list doesn't have: what its workflow says.
       # `listed` is whether a run that counts is at the head. A newest run that
       # ended without the check is waited on to the limit, since a check no run
       # at the head ever listed may not belong to this change.
       workflows: ([ $D[] | select((.event | startswith("pull_request")) or (.run | going)) | . as $d | row(""; .name; ""; .event)
                     | (if $d.unknown then unknown($d) elif $d.wait then awaited($d)
                        elif $d.run | going then held_by($d.run; "the newest run \($d.run | attempt) is still going")
                        else ([$since, ($d.run.updated_at | time), ($d.run | start)] | max) as $at
                          | if $now - $at > $limit then ran_out($at; "a check the newest run \($d.run.id) ended without")
                            else pending($at; "the newest run \($d.run.id) ended without it, so it hasn't passed") end end)
                     | {path: $d.path, event: $d.event, listed: ($d.unknown or $d.wait | not), state, bucket, startedAt, note} ]
                   + [ $idle[] | {path: (if .name == ".github/workflows" then "*" else .name end), event, listed: false, state, bucket, startedAt, note} ]
                   # Without a path: for a check whose workflow has no row here.
                   + [ select(($R | length) > 0) | ([$since, ($R[] | start)] | max) as $at
                       | row(""; "no run at the head accounts for it"; ""; "")
                       | if $now - $at > $limit then ran_out($at; "one") else pending($at; "no run at the head accounts for it yet") end
                       | {path: null, event: null, listed: false, state, bucket, startedAt, note} ])}
  end
