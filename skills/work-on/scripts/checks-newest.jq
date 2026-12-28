# checks-newest.jq -- the rules checks-newest.sh judges a list by. Its header
# says what they mean; this file is only run by it.
#
# --slurpfile runs   every run at the head, each with `ours`: whether it
#                    counts for this pull request
# --slurpfile jobs   {"<run id>": [its jobs]}, for the runs `need` names
# --slurpfile files  null, or {pull_request: [{path, text}], pull_request_target: [...]},
#                    or {unread: <why>} when they can't be read
# --slurpfile off    paths of the workflows GitHub lists as disabled
# --argjson facts    {now, ready, open, mergeable}: seconds, and ready is null
#                    for a draft or a pull request that never was one
# --argjson settle, limit   seconds
# --arg     mode     need (which runs' jobs to read), idle (whether a workflow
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
# or a map, quoted or not, and calls any other form unknown, with why.
def indent: capture("^(?<i> *)").i | length;
def dark($why): {on: "unknown", sync: false, why: $why};
def listens($event):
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
              else [ range(1; $b | length) | select($b[.] | test("^ +[\"']?" + $event + "[\"']?\\s*:")) ] as $e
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
                            | {on: (if $types | index("ready_for_review") != null then "yes" else "no" end),
                               sync: ($types | index("synchronize") != null)} end
                      end
                  end
              end
          end
      end;

# ---- the newest run of each workflow and event -----------------------------
. as $list
| $facts.now as $now
| $facts.ready as $ready
| ($ready // 0) as $since
| $runs[0] as $A
| [ $A[] | select(.ours) ] as $R
| ([ $R[] | select(.event | IN("pull_request", "pull_request_target")) | {event, path} ] | unique) as $ran
| ([ select($files[0].unread != null)
     # No file at hand: every workflow with a run is unknown, and so is whether
     # one without a run starts.
     | ($ran[], {event: "pull_request", path: ".github/workflows"}) + dark($files[0].unread) ]
   + [ ("pull_request", "pull_request_target") as $ev
     | select($ready != null and $files[0] != null)
     | ($files[0][$ev] // [])[]
     | {event: $ev, path} + (.text | if type == "string" then listens($ev) else dark("GitHub gave its text cut short or not at all") end)
     | select(.on != "no") ]) as $L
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
  # that only posted it.
  def from_run: if (.workflow // "") == "" and (.event // "") == "" then null else (.link // "") | (capture("/actions/runs/(?<id>[0-9]+)") | .id | tonumber) // null end;
  def file_of($event; $path): ($files[0] // {})[$event][]? | select(.path == $path) | .text // "";
  def on_drafts: test("(^|\\n) *(- +)?if:(\\s*[>|][^\\n]*\\n([^\\n:]*\\n)*)?[^\\n]*(\\.|\\[[\"'])draft\\b");
  # The workflows of this repository that one calls, and those they call.
  def called($event; $path; $deep): file_of($event; $path)
      | scan("\\n *uses: *[\"']?\\./(\\.github/workflows/[^\\s\"'#]+)")[0]
      | ., (if $deep > 0 then called($event; .; $deep - 1) else empty end);
  # What decides a workflow and event: its newest run, or a run still to come
  # (wait), or nothing that can be told (unknown). A run from after "ready"
  # counts whatever the triggers say.
  ([ $R | group_by([.workflow_id, .event])[]
     | sort_by([(.created_at | secs), .id])[-1] as $top
     | listener($top.path; $top.event) as $l
     | ($top.created_at | secs) as $born
     | ($ready != null and $born < $since) as $old
     | {k: [$top.workflow_id, $top.event], path: $top.path, event: $top.event, name: ([$top.name, $top.path | select(. != null and . != "")][0] // "a workflow without a name"), run: $top, on: $l.on, why: $l.why,
        # With no run since ready: the file that has an `if:` on drafts, its
        # own or one it calls, whose jobs are listed as `<caller> / <job>`.
        drafts: (if $old then first(file_of($top.event; $top.path) | select(on_drafts) | $top.path) // null else null end),
        # And the file that calls another repository's workflow.
        calls_out: (if $old then first(($top.path, called($top.event; $top.path; 9)) as $p | file_of($top.event; $p)
            | select(test("\\n *uses: *[\"']?[\\w.-]+/[\\w.-]+/\\.github/workflows/")) | $p) // null else null end),
        calls_drafts: (if $old then first(called($top.event; $top.path; 9) as $p | file_of($top.event; $p) | select(on_drafts) | $p) // null else null end),
        unknown: ($l != null and $l.on == "unknown" and ($early | not) and $born < $since),
        wait: ($l != null and ($early or ($l.on == "yes" and $born < $since)))} ]) as $D
| def of_run($id): (first($A[] | select(.id == $id)) // null) as $r
      | if $r == null then null else first($D[] | select(.k == [$r.workflow_id, $r.event])) // null end;
  def start: (.run_started_at // .created_at) | time;
  def overdue: $now - ([$since, start] | max) > $limit;
  def going: .status != "completed";
  def listed_pending($run): any($list[]; .bucket == "pending" and from_run == $run.id);

  if $mode == "idle" then any(idle; true)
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
        elif $now - $since > $limit then ran_out($since; "a run from after the pull request was marked ready")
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
    def draft_skip($d): ($d.drafts // (if .name | contains(" / ") then $d.calls_drafts else null end)) as $file
        | if .state == "SKIPPED" and $file != null
          then unsettled("\(.name) (\(.workflow)): run \($d.run.id) skipped it before the pull request was marked ready, and \($file) has a condition on drafts, so it hasn't passed")
          elif .state == "SKIPPED" and $d.calls_out != null and (.name | contains(" / "))
          then . + {note: "\(.name) (\(.workflow)): skipped in run \($d.run.id) before the pull request was marked ready, and it counts; \($d.calls_out) calls a workflow in another repository, where a condition on drafts isn't seen"}
          else . end;
    def of_job($was; $run): {name: $was.name, workflow: $was.workflow, link: (.html_url // ""), event: $run.event, description: "",
        state: ((if .status == "completed" then (.conclusion // "") else .status end) | ascii_upcase),
        startedAt: (.started_at // ""), completedAt: (.completed_at // "")} | . + {bucket: (.state | bucket)};

    [ $list[] | . as $c | from_run as $id
      | if $id == null then $c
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
          | . + {k: $d.k}
        end ] as $judged
    | def judged($k; f): any($judged[]; .k == $k and f);
      def holds: IN(.bucket; "pass", "skipping") | not;
    # A run still going always holds the list: a repeat leaves out the jobs it
    # hasn't reached.
      [ $D[] | . as $d | select((.wait or .unknown | not) and (.run | going))
        | select(judged($d.k; .bucket == "pending" or .state == "UNSETTLED") | not)
        | row($d.name; $d.name; ($d.run.html_url // ""); $d.event)
        | held_by($d.run; "\($d.name): the newest run \($d.run | attempt) is still going") ] as $open
    # A newest run that ended badly and has nothing in the list to show for it:
    # it waits for approval, say, or failed before it had a job.
    | [ $D[] | . as $d | select($facts.open and (.event | startswith("pull_request")) and (.wait or .unknown | not))
        | select((.run | going or well | not) and (judged($d.k; holds) | not))
        | row($d.name; $d.name; ($d.run.html_url // ""); $d.event)
        | ended_without($d.run; "\($d.name): the newest run \($d.run | attempt) \($d.run | how), so its checks haven't passed") ] as $ended
    | [ $D[] | . as $d | select((.wait or .unknown) and (judged($d.k; holds) | not))
        | row($d.name; $d.name; ""; $d.event) | if $d.wait then awaited($d) else unknown($d) end ] as $next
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
       workflows: ([ $D[] | select(.event | startswith("pull_request")) | . as $d | row(""; .name; ""; .event)
                     | (if $d.unknown then unknown($d) elif $d.wait then awaited($d)
                        elif $d.run | going then held_by($d.run; "the newest run \($d.run | attempt) is still going")
                        else ([$since, ($d.run.updated_at | time), ($d.run | start)] | max) as $at
                          | if $now - $at > $limit then ran_out($at; "a check the newest run \($d.run.id) ended without")
                            else pending($at; "the newest run \($d.run.id) ended without it, so it hasn't passed") end end)
                     | {path: $d.path, listed: ($d.unknown or $d.wait | not), state, bucket, startedAt, note} ]
                   + [ $idle[] | {path: (if .name == ".github/workflows" then "*" else .name end), listed: false, state, bucket, startedAt, note} ])}
  end
