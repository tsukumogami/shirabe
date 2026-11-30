# cut-breakdown.jq -- turn one agent session's transcript and its coordinate
# run's koto event log into one flat record per context cut, with what filled
# the context class by class.
# docs/designs/DESIGN-coordinator-succession-context-breakdown.md is the
# design; cut-capture.sh is the only caller.
#
# Input, one JSON object:
#   transcript  the session's transcript entries, in file order
#   events      the koto state file's lines: the header, then the events
#   capture     loop | takeover | close | reap | stale
#   session     the agent session id the transcript belongs to
#   rules       the text of cut-classes.tsv
#
# A turn is an assistant entry that isn't a sidechain and carries usage,
# counted once per message id (the first entry of the id). A turn's context
# is its input tokens plus its cache reads and cache writes. Each
# `system`/`compact_boundary` entry with a turn after it is one cut; one with
# no turn after it is still in progress and prints nothing. The n-th
# boundary in the file is cut `<session>:<n>`, and its interval is the turns
# between the boundary before it (or the file's start) and it.
#
# Breakdown. The items between turn k-1 and turn k (every content block of
# the entries in between, sidechains and boundaries left out) share the
# growth from k-1 to k by byte length, rounded down, with the remainder on
# the largest item (the first on a tie). When the growth is zero or negative,
# or there are no item bytes, the items get 0 and the growth goes to
# cut.class.unattributed, which is signed, so the nine classes always sum to
# cut.context_before. Each item takes the class of the first matching row of
# cut-classes.tsv, or `other`. The interval's first turn is its base: the
# harness baseline in the session's first interval, the compaction carry in
# a later one; both count as read_in.
#
# Read-in ends at the first turn after the session's first entry into
# pick_facts or wait, counting only entries at or after the session's own
# first turn, so a takeover's predecessor's entries never count. read_in
# rows marked `before` apply only up to that turn, in the first interval.
#
# Idle. A tick is a Bash `koto next` on the run's workflow, and its result's
# state is the state after it. A tick is idle when it and the tick before it
# both report wait. Its reread is the context of the turns after the turn
# that issued it, up to and including the turn that issues the next tick (or
# the interval's last turn).
#
# Output: one object per cut, every value an id, an integer or a closed-list
# name, so each passes scripts/emit-event.sh's coordinator-cut shapes.

def epoch:
  if type == "string" then
    (sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch null)
  else null end
  | if type == "number" then floor else null end;

# Milliseconds since the epoch, so entries within one second still order.
def ms:
  if type == "string" then
    (first(capture("^(?<b>[^.Z]+)(\\.(?<f>[0-9]+))?Z$")) // null) as $c
    | if $c == null then null
      else ((($c.b + "Z") | try fromdateiso8601 catch null)) as $s
        | if $s == null then null
          else $s * 1000 + ((($c.f // "") + "000")[0:3] | tonumber)
          end
      end
  else null end;

def context_of:
  (.message.usage // {}) as $u
  | (($u.input_tokens // 0) + ($u.cache_read_input_tokens // 0)
     + ($u.cache_creation_input_tokens // 0)) | floor;

def id_ok: type == "string" and test("^[A-Za-z0-9._:-]{1,128}$");

def bytes_of: if type == "string" then utf8bytelength else (tojson | utf8bytelength) end;

def text_of: if type == "string" then .
  elif type == "array" then (map(.text? // "" | strings) | join(""))
  else "" end;

def sum_tok: map(.tok) | add // 0;

def classes: ["read_in", "koto_directive", "peer_message", "record_read",
  "pr_and_doc_read", "hook_and_system", "own_writing", "other", "unattributed"];

def readin_parts: ["skill_file", "brief_and_rules", "record_copy"];

# row_ok($it; $before): the rule row (the input) matches item $it.
def row_ok($it; $before):
  (.when != "before" or $before)
  and (.pattern as $pat
    | if .target == "kind" then ($it.kind | test($pat))
      elif .target == "tool" then ($it.tool | type == "string" and test($pat))
      elif .target == "path" then ($it.path | type == "string" and test($pat))
      elif .target == "command" then ($it.command | type == "string" and test($pat))
      elif .target == "first_user" then $it.first_user == true
      elif .target == "user_text" then ($it.kind == "user_text" and ($it.text // "" | test($pat)))
      else false end);

# shares($g): the turn's items (the input) with .tok, and the unattributed rest.
def shares($g):
  . as $l
  | ($l | map(.bytes) | add // 0) as $bytes
  | if $g > 0 and $bytes > 0 then
      ($l | map(. + {tok: (($g * .bytes / $bytes) | floor)})) as $s
      | ($g - ($s | sum_tok)) as $rem
      | (reduce range(0; $s | length) as $k (0;
          if $s[$k].bytes > $s[.].bytes then $k else . end)) as $big
      | {items: ($s | .[$big].tok += $rem), un: 0}
    else {items: ($l | map(. + {tok: 0})), un: $g}
    end;

(.transcript // []) as $t
| (.session // "") as $sess
| (.capture // "loop") as $cap
| ((.events // [])[0] // {}) as $hdr
| (if ($hdr | has("schema_version")) and ($hdr.session_id | id_ok)
   then $hdr.session_id else null end) as $lineage
| ([(.rules // "") | split("\n")[]
    | select(length > 0 and (startswith("#") | not))
    | split("\t") | select(length >= 5)
    | {class: .[0], part: .[1], when: .[2], target: .[3], pattern: .[4]}]) as $rules

# Turns, in file order, one per message id, with their position.
| ([ $t | to_entries[]
     | select(.value.type == "assistant"
              and (.value.isSidechain // false) != true
              and (.value.message.usage | type) == "object"
              and (.value.message.id | type) == "string") ]
   | reduce .[] as $e ({seen: {}, out: []};
       if .seen[$e.value.message.id] then .
       else .seen[$e.value.message.id] = true
            | .out += [{i: $e.key, p: (.out | length),
                        at: ($e.value.timestamp | epoch),
                        ms: ($e.value.timestamp | ms),
                        ctx: ($e.value | context_of)}]
       end)
   | .out) as $turns

# Boundaries, in file order.
| [ $t | to_entries[]
    | select(.value.type == "system" and .value.subtype == "compact_boundary")
    | .key ] as $bounds

# The calls tool results answer, by tool_use id.
| (reduce ($t | to_entries[]
      | select(.value.type == "assistant" and (.value.isSidechain // false) != true)
      | .key as $x
      | (.value.message.content // [] | if type == "array" then .[] else empty end)
      | select(type == "object" and .type == "tool_use" and (.id | type) == "string")
      | {x: $x, id: .id, tool: .name,
         path: ((.input.file_path // .input.path // null) | strings? // null),
         command: ((.input.command // null) | strings? // null)})
    as $u ({}; .[$u.id] = $u)) as $uses

| (first($t | to_entries[]
    | select(.value.type == "user" and (.value.isSidechain // false) != true
             and (.value.message.content | type) == "string")
    | .key) // null) as $first_user

# Items, every content block between turns.
| [ $t | to_entries[] | .key as $x | .value as $e
    | select(($e.isSidechain // false) != true)
    | if $e.type == "assistant" then
        ($e.message.content // [] | if type == "array" then to_entries[] else {key: 0, value: {type: "text", text: .}} end
         | {x: $x, o: .key, kind: "assistant",
            bytes: (.value | if type != "object" then .
                    elif .type == "text" then .text
                    elif .type == "tool_use" then .input
                    elif .type == "thinking" then .thinking
                    else . end | bytes_of)})
      elif $e.type == "user" then
        ($e.message.content
         | if type == "string" then
             {x: $x, o: 0, kind: "user_text", text: ., bytes: bytes_of, first_user: ($x == $first_user)}
           elif type == "array" then
             (to_entries[] | .key as $o | .value as $c
              | if ($c | type) == "object" and $c.type == "tool_result" then
                  ($uses[$c.tool_use_id // ""] // {}) as $u
                  | {x: $x, o: $o, kind: "tool_result", use: ($c.tool_use_id // null),
                     tool: $u.tool, path: $u.path, command: $u.command,
                     result: ($c.content | text_of), bytes: ($c.content | bytes_of)}
                elif ($c | type) == "object" and $c.type == "text" then
                  {x: $x, o: $o, kind: "user_text", text: ($c.text // ""), bytes: ($c.text | bytes_of)}
                else {x: $x, o: $o, kind: "user_text", text: "", bytes: ($c | bytes_of)}
                end)
           else empty end)
      elif ($e.type == "system" and $e.subtype != "compact_boundary") or $e.type == "attachment" then
        {x: $x, o: 0, kind: "system", bytes: (($e.content // $e.attachment // $e) | bytes_of)}
      else empty end ] as $items

# Read-in end: the first turn after the session's first pick_facts or wait
# entry at or after its own first turn.
| ($turns[0].ms // null) as $t0
| (if $t0 == null then null else
     first((.events // [])[1:][]
       | select((.type == "transitioned" or .type == "directed_transition")
                and (.payload.to == "pick_facts" or .payload.to == "wait"))
       | (.timestamp | ms) | select(. != null and . >= $t0)) // null
   end) as $entry_ms
| (if $entry_ms == null then null else
     first($turns[] | select(.ms != null and .ms > $entry_ms) | .p) // null
   end) as $rpos

# Ticks: koto next on this run's workflow, in file order.
| (($hdr.workflow // "") | gsub("\\."; "\\.")) as $wf
| [ $items[]
    | select($wf != "" and .kind == "tool_result" and (.command | type) == "string"
             and (.command | test("(^|[ ;&|(])koto next " + $wf + "( |$)")))
    | . as $r
    | {state: (($r.result | fromjson? | .state?) // null),
       issue: (($uses[$r.use].x // $r.x) as $ux
               | [$turns[] | select(.i <= $ux) | .p] | last)} ] as $ticks

| range(0; $bounds | length) as $n
| $bounds[$n] as $b
| (if $n == 0 then -1 else $bounds[$n - 1] end) as $lo
| ([ $turns[] | select(.i < $b) ] | last) as $before
| ([ $turns[] | select(.i > $b) ] | first) as $after
| select($after != null)
| (if $sess | id_ok then $sess else ($t[$b].sessionId // "") end) as $sid
| select($sid | id_ok)
| [ $turns[] | select(.i > $lo and .i < $b) ] as $iv
| {
    "cut.id": "\($sid):\($n + 1)",
    "cut.session": $sid,
    "cut.cause": "compaction",
    "cut.form": "compaction",
    "cut.capture": $cap,
    "cut.context_after": $after.ctx
  }
  + (if $lineage != null then {"cut.lineage": $lineage} else {} end)
  + (if $before != null and $before.at != null then {"cut.at": $before.at} else {} end)
  + (if $before != null then {"cut.context_before": $before.ctx} else {} end)
  + (if ($iv | length) == 0 then {} else
      # Each later turn's growth, shared among its items and classed.
      [ range(1; $iv | length) as $j
        | ($n == 0 and ($rpos == null or $iv[$j].p <= $rpos)) as $early
        | [ $items[] | select(.x >= $iv[$j - 1].i and .x < $iv[$j].i) ]
        | map(. as $it
              | (first($rules[] | select(row_ok($it; $early)))
                 // {class: "other", part: "-"}) as $row
              | . + {class: $row.class, part: $row.part})
        | shares($iv[$j].ctx - $iv[$j - 1].ctx) ] as $ap
      | [ $ap[].items[] ] as $all
      | ($ap | map(.un) | add // 0) as $un
      | (if $n == 0 then $iv[0].ctx else 0 end) as $baseline
      | (if $n == 0 then 0 else $iv[0].ctx end) as $carry
      | (reduce readin_parts[] as $k ({};
          .[$k] = ([ $all[] | select(.class == "read_in" and .part == $k) ] | sum_tok))) as $parts
      | ($baseline + $carry + ($parts | add // 0)) as $readin
      | (reduce classes[] as $c ({};
          .["cut.class.\($c)"] =
            (if $c == "read_in" then $readin
             elif $c == "unattributed" then $un
             else ([ $all[] | select(.class == $c) ] | sum_tok) end))) as $cls
      | {"cut.readin.harness_baseline": $baseline, "cut.readin.compaction_carry": $carry}
        + (reduce readin_parts[] as $k ({}; .["cut.readin.\($k)"] = $parts[$k]))
        + $cls
        # The read-in end, when it falls inside the session's first interval.
        + (if $n == 0 and $rpos != null and $rpos <= ($iv | last).p then
             {"cut.readin_total": $turns[$rpos].ctx,
              "cut.readin_end.harness_baseline": $baseline}
             + (reduce readin_parts[] as $k ({}; .["cut.readin_end.\($k)"] = $parts[$k]))
           else {} end)
        # The ten largest items, largest first, then in file order.
        + ([ $all[] | select(.tok > 0) ] | sort_by([- .tok, .x, .o]) | .[0:10]
           | to_entries
           | reduce .[] as $e ({};
               .["cut.item\($e.key + 1).class"] = $e.value.class
               | .["cut.item\($e.key + 1).tokens"] = $e.value.tok))
        # Idle wait ticks in this interval.
        + (($iv[0].p) as $first | (($iv | last).p) as $last
           | [ range(0; $ticks | length) as $q
               | select($q > 0 and $ticks[$q - 1].state == "wait" and $ticks[$q].state == "wait"
                        and $ticks[$q].issue != null
                        and $ticks[$q].issue >= $first and $ticks[$q].issue <= $last)
               | $ticks[$q].issue as $from
               | ((if $q + 1 < ($ticks | length) and $ticks[$q + 1].issue != null
                     and $ticks[$q + 1].issue <= $last
                   then $ticks[$q + 1].issue else $last end)) as $to
               | [ $iv[] | select(.p > $from and .p <= $to) | .ctx ] | add // 0 ] as $idle
           | ($iv | map(.ctx) | add // 0) as $total
           | ($idle | add // 0) as $reread
           | {"cut.idle_ticks": ($idle | length),
              "cut.idle_reread": $reread,
              "cut.idle_share_ppm": (if $total > 0 then (($reread * 1000000 / $total) | floor) else 0 end)})
    end)
