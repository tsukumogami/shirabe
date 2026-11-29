# cut-breakdown.jq -- turn one agent session's transcript and its coordinate
# run's koto event log into one flat record per context cut.
# docs/designs/DESIGN-coordinator-succession-context-breakdown.md is the
# design; cut-capture.sh is the only caller.
#
# Input, one JSON object:
#   transcript  the session's transcript entries, in file order
#   events      the koto state file's lines: the header, then the events
#   capture     loop | takeover | close | reap | stale
#   session     the agent session id the transcript belongs to
#
# A turn is an assistant entry that isn't a sidechain and carries usage,
# counted once per message id (the first entry of the id). A turn's context
# is its input tokens plus its cache reads and cache writes. Each
# `system`/`compact_boundary` entry with a turn after it is one cut; one with
# no turn after it is still in progress and prints nothing. The n-th
# boundary in the file is cut `<session>:<n>`.
#
# Output: one object per cut, every value an id, an integer or a closed-list
# name, so each passes scripts/emit-event.sh's coordinator-cut shapes.

def epoch:
  if type == "string" then
    (sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch null)
  else null end
  | if type == "number" then floor else null end;

def context_of:
  (.message.usage // {}) as $u
  | (($u.input_tokens // 0) + ($u.cache_read_input_tokens // 0)
     + ($u.cache_creation_input_tokens // 0)) | floor;

def id_ok: type == "string" and test("^[A-Za-z0-9._:-]{1,128}$");

(.transcript // []) as $t
| (.session // "") as $sess
| (.capture // "loop") as $cap
| ((.events // [])[0] // {}) as $hdr
| (if ($hdr | has("schema_version")) and ($hdr.session_id | id_ok)
   then $hdr.session_id else null end) as $lineage

# Turns, in file order, one per message id.
| ([ $t | to_entries[]
     | select(.value.type == "assistant"
              and (.value.isSidechain // false) != true
              and (.value.message.usage | type) == "object"
              and (.value.message.id | type) == "string") ]
   | reduce .[] as $e ({seen: {}, out: []};
       if .seen[$e.value.message.id] then .
       else .seen[$e.value.message.id] = true
            | .out += [{i: $e.key, at: ($e.value.timestamp | epoch),
                        ctx: ($e.value | context_of)}]
       end)
   | .out) as $turns

# Boundaries, in file order.
| [ $t | to_entries[]
    | select(.value.type == "system" and .value.subtype == "compact_boundary")
    | .key ] as $bounds

| range(0; $bounds | length) as $n
| $bounds[$n] as $b
| ([ $turns[] | select(.i < $b) ] | last) as $before
| ([ $turns[] | select(.i > $b) ] | first) as $after
| select($after != null)
| (if $sess | id_ok then $sess else ($t[$b].sessionId // "") end) as $sid
| select($sid | id_ok)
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
