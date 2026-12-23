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
#   workspace   the repository set: `<visibility><TAB><physical clone path>`
#               lines, empty when there is none
#   resolved    `<cwd><TAB><path><TAB><resolved path>` lines, one per file
#               tool call's (calling entry's cwd, path) pair; the resolved
#               path is empty when it couldn't be resolved
#   home        the home directory, physical, or empty
#   tmpdir      the temporary directory, physical, or empty
#   after       the successor's transcript entries, for a takeover's
#               handover; empty or absent otherwise
#   successor   the successor's Claude session id, or empty
#   lineage     the run chain's first session id, or empty; when it is a
#               Claude session id it is every cut's cut.lineage, else the
#               event log header's session_id is
#   no_transcript  true for the transcript-less crash below, which reads no
#               transcript; absent otherwise
#   ledger      the run's telemetry/cuts-sent text, read only for the
#               transcript-less crash; empty or absent otherwise
#   win         absent for the whole transcript. Present, the transcript is
#               one cut's window of it (compute --cut), and win says where
#               the window sits: base, the boundaries before it; kind,
#               "compaction" (the window ends at the first turn after its
#               first boundary, and only that boundary's cut is printed) or
#               "end" (the window runs to the end of the file, and only the
#               session-end cut is printed); first_user, true when the
#               file's first user line is in the window. Cut ids and the
#               body's interval number count from base, so a window's record
#               is the whole transcript's record for the same cut.
#   pre         with win: entries from before the window, in file order:
#               the calls whose results the window holds, and the last
#               koto next tick's call and result. A call here sits before
#               every turn of the window, and the tick gives the first tick
#               inside the window the state it follows.
#
# With mode "bounds" the input is instead {mode, events, lines}, lines being
# {n, e} pairs of a line number and the parsed line, and the output is the
# line numbers of the boundaries the whole program would count, one per line.
#
# A turn is an assistant entry that isn't a sidechain and carries usage,
# counted once per message id (the first entry of the id). A turn's context
# is its input tokens plus its cache reads and cache writes. Each
# `system`/`compact_boundary` entry with a turn after it is one cut; one with
# no turn after it is still in progress and prints nothing. The n-th
# boundary in the file is cut `<session>:<n>`, and its interval is the turns
# between the boundary before it (or the file's start) and it. Its cause is
# context-limit when its compactMetadata.trigger is exactly "auto", else
# compaction.
#
# When the event log holds a session_superseded event, its time is the fence:
# a boundary after it isn't counted, and no turn after it is in the
# session-end cut. Capture takeover, given the successor's transcript, and
# capture close print one more cut after the compactions, `<session>:<k+1>`
# for k boundaries, over the turns after the last boundary: a handover (its
# context_after the successor's first turn, its successor --successor or that
# turn's session) or a finish (no context_after, no successor). With no turn
# in that interval, or a handover with no successor turn, it prints nothing.
# Capture reap and capture stale print the same cut as a crash: cause
# `crash`, form `end`, no context_after and no successor. The compaction cuts
# they print keep compaction or context-limit, so the cause order is finish,
# crash, context-limit, compaction, handover, with crash only ever the
# session-end cut of a reap or a stale check.
#
# The transcript-less crash. With no_transcript true (reap or stale, when the
# dead session's transcript is gone) the output is one crash record built
# from the event log and the ledger alone: `<session>:<n+1>`, n the largest
# index among the ledger's lines for that session that have the ledger line
# shape (`<id> <cut.at>`, or `<id> <cut.at> crash`), or 0; cut.at the epoch
# second of the log's last event that carries a timestamp. It holds cut.id,
# cut.session, cut.lineage, cut.cause, cut.form, cut.capture, cut.at and
# cut.breakdown false, and nothing else. A ledger that already holds a crash
# line for the session, an events file with no timestamp, or a session that
# isn't an id prints nothing.
#
# cut.breakdown is true on every record computed from a transcript and false
# only on the transcript-less crash.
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
# Labels. Each listed item also carries a label, built by rule and never from
# what the item says, so no file content, argument or home path reaches it:
#   - a file tool's result (Read, Write, Edit, MultiEdit, NotebookEdit, Grep,
#     Glob) is labelled by where its resolved path lands: in a public clone
#     (the longest matching clone path) its clone-relative path; in any other
#     clone `private-repo/<file name>`; outside every clone `<kind>/<file
#     name>`, the kind the first of plugin-file, temp-file, runtime-file,
#     koto-store, brief-file, home-file and system-file that matches. A path
#     that resolved to nothing is a system-file. The file name is tested
#     whole against the `deny` rows; a match makes it `redacted`, else it is
#     cut at 64 characters. Every part a label keeps, the file name and each
#     directory part of a clone-relative path, is split on every character
#     outside [A-Za-z0-9], and a piece equal to the home's base name or a
#     private clone's base name makes that part `redacted`. A path that
#     names no file of its own is its kind alone: a clone's root is `public-repo` or
#     `private-repo`, and the home, the temporary directory, a job's tmp,
#     <home>/.claude, its plugins, <home>/.koto and a child of
#     <home>/.claude/projects carry no file name. Such a call with no path at
#     all is its tool name;
#   - a Bash result is `pr/<n>` for `gh pr <subcommand> <n>`, else
#     `command/<program>` when the program (the first word after any
#     NAME=value words, reduced to its base name) is a `program` row, else
#     `command/other`;
#   - any other tool's result is its tool name, whatever its input holds;
#   - a `<cross-session-message` line is its `from` value when that is an
#     id, else `unknown`; a system entry or attachment is its hookEvent, else
#     its subtype or attachment type, else `system`; the coordinator's own
#     blocks are `own/<block type>`; the first user line is `first-user-line`
#     and other user text `user-text`.
# Every label is then mapped to the sender's name alphabet and cut at 128
# characters. Classes still match on the raw path, not the resolved one.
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

# claude_id: a Claude session id, the shape cut-capture.sh checks its
# --lineage and --successor values against.
def claude_id: type == "string" and test("^[0-9a-f][0-9a-f-]{7,63}$");

# turns_of: the turns of a list of transcript entries (the input), in file
# order, one per message id, with their position. The first entry of each
# message id is kept by a foreach that emits it, and positions are numbered
# afterwards: growing the output inside the fold copied it on every turn,
# which made a long transcript's breakdown quadratic.
def turns_of:
  [ foreach (to_entries[]
      | select(.value.type == "assistant"
               and (.value.isSidechain // false) != true
               and (.value.message.usage | type) == "object"
               and (.value.message.id | type) == "string")) as $e
      ({seen: {}, new: false};
       if .seen[$e.value.message.id] then .new = false
       else .seen[$e.value.message.id] = true | .new = true end;
       select(.new) | $e) ]
  | to_entries
  | map(.key as $p | .value as $e
        | {i: $e.key, p: $p,
           at: ($e.value.timestamp | epoch),
           ms: ($e.value.timestamp | ms),
           ctx: ($e.value | context_of),
           sid: $e.value.sessionId});

# at_or_before($x): the position of the last turn whose entry is at or
# before entry $x, -1 when none is; the input is the turns' entry indexes,
# ascending, so a binary search finds it.
def at_or_before($x):
  bsearch($x) as $r | if $r >= 0 then $r else -2 - $r end;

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

def file_tools: ["Read", "Write", "Edit", "MultiEdit", "NotebookEdit", "Grep", "Glob"];

# to_name: the sender's name alphabet, cut at 128 characters, never empty.
def to_name:
  (if type == "string" then . else "" end)
  | gsub("[^A-Za-z0-9._:/@-]"; "_") | .[0:128]
  | if . == "" then "unknown" else . end;

def base_name: sub("/+$"; "") | split("/") | (last // "");

# under($d): the path is $d or below it. An empty $d holds nothing.
def under($d):
  $d != "" and (. == $d or startswith(if $d == "/" then "/" else $d + "/" end));

# protected($ctx): the path part (the input) holds a protected name as a
# token: split on every character outside [A-Za-z0-9], some piece equals the
# home's base name or a private clone's base name. Those are the account
# name and a private repository's name, which a part such as `<user>-notes.md`
# or a public clone's `<user>/` directory would otherwise carry into a label.
def protected($ctx):
  . as $n | any($n | splits("[^A-Za-z0-9]"); . as $w | any($ctx.protected[]; . == $w));

# dir_part($ctx): a directory part a label keeps, `redacted` when it holds a
# protected name. Deny patterns are file-name patterns, so they don't apply.
def dir_part($ctx): if protected($ctx) then "redacted" else . end;

# name_part($ctx): a file name, `redacted` when a deny pattern matches it
# whole or when it holds a protected name, else cut at 64 characters.
def name_part($ctx):
  . as $n
  | if any($ctx.deny[]; . as $p | ($n | try test($p) catch true)) or ($n | protected($ctx))
    then "redacted"
    else $n[0:64] end;

# rest_parts($d): the parts of the path below $d + "/", or null when the path
# isn't below it.
def rest_parts($d):
  if startswith($d + "/") then .[($d + "/" | length):] | split("/") else null end;

# path_label($ctx; $raw): the label of a file tool's path. $ctx holds the
# clones, home, its base name, tmp, deny list and resolutions; the input is
# the cwd.
def path_label($ctx; $raw):
  ($ctx.resolved[[., $raw] | tojson] // "") as $r
  | if $r == "" then "system-file/" + ($raw | base_name | name_part($ctx))
    else
      ([$ctx.clones[] | select(. as $c | $r | under($c.path))] | max_by(.path | length)) as $c
      | ($r | base_name | name_part($ctx)) as $n
      # A clone's root names no file of its own, and its directory name is
      # the clone's name, so it is labelled by visibility alone.
      | if $c != null and $r == $c.path then
          (if $c.vis == "public" then "public-repo" else "private-repo" end)
        elif $c != null and $c.vis == "public" then
          ($r[($c.path | length) + (if $c.path == "/" then 0 else 1 end):] | split("/")) as $parts
          | ($parts[:-1] | map(dir_part($ctx)) | join("/")) as $dir
          | (if $dir == "" then "" else $dir + "/" end) + ($parts[-1] | name_part($ctx))
        elif $c != null then "private-repo/" + $n
        else
          (if $ctx.home == "/" then "" else $ctx.home end) as $hp
          | (if $ctx.home == "" then null else $r | rest_parts($hp + "/.claude/jobs") end) as $job
          | (if $ctx.home == "" then null else $r | rest_parts($hp + "/.claude/projects") end) as $proj
          | ($job != null and ($job | length >= 2 and .[0] != "" and .[1] == "tmp")) as $in_job_tmp
          | (if $ctx.home != "" and ($r | under($hp + "/.claude/plugins")) then "plugin-file"
             # A job's tmp sits under <home>/.claude, so it is tested before
             # runtime-file. A tmp directory anywhere else is no temp file.
             elif ($r | under($ctx.tmp)) or $in_job_tmp then "temp-file"
             elif $ctx.home != "" and ($r | under($hp + "/.claude")) then "runtime-file"
             elif $ctx.home != "" and ($r | under($hp + "/.koto")) then "koto-store"
             elif ($r | split("/") | .[:-1] | any(.[]; . == "dispatch-briefs")) then "brief-file"
             elif $r | under($ctx.home) then "home-file"
             else "system-file" end) as $kind
          # A kind's own directory names no file, and its last part is the
          # account name (the home) or a fixed name, so it is the kind alone.
          # A projects directory's child is an encoded host path, which holds
          # the account name too.
          | if ($ctx.home != "" and ($r == $ctx.home or $r == $hp + "/.claude"
                  or $r == $hp + "/.claude/plugins" or $r == $hp + "/.koto"))
               or ($ctx.tmp != "" and $r == $ctx.tmp)
               or ($in_job_tmp and ($job | length) == 2)
               or ($proj != null and ($proj | length) == 1 and $proj[0] != "")
            then $kind
            else $kind + "/" + $n end
        end
    end;

# command_label($programs): a Bash command's label, from its program alone.
def command_label($programs):
  ([(if type == "string" then . else "" end) | splits("[ \t\n]+") | select(length > 0)]
   | until(length == 0 or (.[0] | test("^[A-Za-z_][A-Za-z0-9_]*=") | not); .[1:])) as $w
  | (($w[0] // "") | base_name) as $prog
  | if $prog == "gh" and ($w | length) >= 4 and $w[1] == "pr"
       and ($w[3] | test("^[1-9][0-9]{0,9}$")) then "pr/" + $w[3]
    elif $prog != "" and any($programs[]; . == $prog) then "command/" + $prog
    else "command/other" end;

# message_label: a user line's label.
def message_label($first):
  if test("^<cross-session-message") then
    ((first(capture("^<cross-session-message[^>]*[ \t]from=\"(?<f>[^\"]*)\"")) | .f) // null) as $f
    | if $f | id_ok then $f else "unknown" end
  elif $first then "first-user-line"
  else "user-text" end;

# fence_of: the time of the run's session_superseded event, when its log (the
# input's events) holds one. Nothing after it is the predecessor's own: a
# boundary past it isn't counted, and the session-end interval stops at it.
def fence_of:
  first((.events // [])[1:][] | select(.type == "session_superseded")
    | (.timestamp | ms) | select(. != null)) // null;

# is_bound($fence): the entry (the input) is a boundary the program counts.
def is_bound($fence):
  type == "object" and .type == "system" and .subtype == "compact_boundary"
  and ($fence == null or ((.timestamp | ms) as $m | $m != null and $m <= $fence));

if .mode == "bounds" then
  fence_of as $fence
  | (.lines // [])[] | select(.e | is_bound($fence)) | .n
else

(.transcript // []) as $t
| (.session // "") as $sess
| (.win // null) as $win
| ($win.base // 0) as $base
| (.capture // "loop") as $cap
| ((.events // [])[0] // {}) as $hdr
| (if (.lineage | claude_id) then .lineage
   elif ($hdr | has("schema_version")) and ($hdr.session_id | id_ok)
   then $hdr.session_id else null end) as $lineage
| ([(.rules // "") | split("\n")[]
    | select(length > 0 and (startswith("#") | not))
    | split("\t") | select(length >= 5)
    | {class: .[0], part: .[1], when: .[2], target: .[3], pattern: .[4]}]) as $rules
# The label rows: two columns, so the class rules above never read them.
| ([(.rules // "") | split("\n")[]
    | select(length > 0 and (startswith("#") | not))
    | split("\t") | select(length == 2)]) as $lrows
| ({
    programs: [$lrows[] | select(.[0] == "program") | .[1]],
    deny: [$lrows[] | select(.[0] == "deny") | .[1]],
    clones: [(.workspace // "") | split("\n")[] | split("\t")
             | select(length == 2 and (.[1] | startswith("/")))
             | {vis: .[0], path: .[1]}],
    resolved: (reduce ((.resolved // "") | split("\n")[] | split("\t") | select(length == 3)) as $p
                ({}; .[[$p[0], $p[1]] | tojson] = $p[2])),
    home: (.home | if type == "string" then . else "" end),
    tmp: (.tmpdir | if type == "string" then . else "" end)
  }
  # The protected names no kept path part may carry: the home's base name
  # (the account name) and every private clone's base name. A clone whose
  # visibility isn't `public` is private. An empty name, from no home or a
  # root of `/`, protects nothing.
  | . + {protected: ([(.home | base_name),
                       (.clones[] | select(.vis != "public") | .path | base_name)]
                      | map(select(. != "")) | unique)})
  as $ctx

# Turns, in file order, one per message id, with their position.
| ($t | turns_of) as $turns

# The fence (fence_of).
| fence_of as $fence

# Boundaries, in file order, those past the fence left out.
| [ $t | to_entries[] | select(.value | is_bound($fence)) | .key ] as $bounds

# The calls tool results answer, by tool_use id. A window's calls from before
# it (pre) come first, at entry -1, before every turn of the window.
| (reduce (((.pre // []) | map({key: -1, value: .})), ($t | to_entries)
      | .[]
      | select(.value | type == "object")
      | select(.value.type == "assistant" and (.value.isSidechain // false) != true)
      | .key as $x
      | (if (.value.cwd | type) == "string" then .value.cwd else "" end) as $cwd
      | (.value.message.content // [] | if type == "array" then .[] else empty end)
      | select(type == "object" and .type == "tool_use" and (.id | type) == "string")
      | {x: $x, id: .id, tool: .name,
         path: ((.input.file_path // .input.path // null) | strings? // null),
         command: ((.input.command // null) | strings? // null),
         # The label's path, read the way cut-capture.sh read it when it
         # resolved the pair, so the two keys meet.
         cwd: $cwd,
         lpath: ((.input.file_path? // .input.notebook_path? // .input.path? // null) | strings? // null)})
    as $u ({}; .[$u.id] = $u)) as $uses

# The session's first user line. A window holds it only when win says so;
# otherwise its first user line is a later one.
| (if $win != null and $win.first_user != true then null
   else first($t | to_entries[]
     | select(.value.type == "user" and (.value.isSidechain // false) != true
              and (.value.message.content | type) == "string")
     | .key) // null end) as $first_user

# Items, every content block between turns.
| [ $t | to_entries[] | .key as $x | .value as $e
    | select(($e.isSidechain // false) != true)
    | if $e.type == "assistant" then
        ($e.message.content // [] | if type == "array" then to_entries[] else {key: 0, value: {type: "text", text: .}} end
         | {x: $x, o: .key, kind: "assistant",
            label: ("own/" + (.value | if type == "object" and (.type | type) == "string" then .type
                              else "unknown" end)),
            bytes: (.value | if type != "object" then .
                    elif .type == "text" then .text
                    elif .type == "tool_use" then .input
                    elif .type == "thinking" then .thinking
                    else . end | bytes_of)})
      elif $e.type == "user" then
        ($e.message.content
         | if type == "string" then
             {x: $x, o: 0, kind: "user_text", text: ., bytes: bytes_of, first_user: ($x == $first_user),
              label: message_label($x == $first_user)}
           elif type == "array" then
             (to_entries[] | .key as $o | .value as $c
              | if ($c | type) == "object" and $c.type == "tool_result" then
                  ($uses[$c.tool_use_id // ""] // {}) as $u
                  | {x: $x, o: $o, kind: "tool_result", use: ($c.tool_use_id // null),
                     tool: $u.tool, path: $u.path, command: $u.command,
                     label: (if ($u.tool | type) != "string" then "unknown"
                             elif any(file_tools[]; . == $u.tool) then
                               (if $u.lpath == null then $u.tool
                                else ($u.cwd // "") | path_label($ctx; $u.lpath) end)
                             elif $u.tool == "Bash" then ($u.command | command_label($ctx.programs))
                             else $u.tool end),
                     result: ($c.content | text_of), bytes: ($c.content | bytes_of)}
                elif ($c | type) == "object" and $c.type == "text" then
                  {x: $x, o: $o, kind: "user_text", text: ($c.text // ""), bytes: ($c.text | bytes_of),
                   label: (($c.text // "") | if type == "string" then message_label(false) else "user-text" end)}
                else {x: $x, o: $o, kind: "user_text", text: "", bytes: ($c | bytes_of), label: "user-text"}
                end)
           else empty end)
      elif ($e.type == "system" and $e.subtype != "compact_boundary") or $e.type == "attachment" then
        {x: $x, o: 0, kind: "system", bytes: (($e.content // $e.attachment // $e) | bytes_of),
         label: (if ($e.hookEvent | type) == "string" then $e.hookEvent
                 elif ($e.attachment | type) == "object" and ($e.attachment.hookEvent | type) == "string"
                   then $e.attachment.hookEvent
                 elif ($e.subtype | type) == "string" then $e.subtype
                 elif ($e.attachment | type) == "object" and ($e.attachment.type | type) == "string"
                   then $e.attachment.type
                 else "system" end)}
      else empty end ] as $items

# The turns' entry indexes, for at_or_before, and the items grouped by the
# turn gap they fall in: $gaps[$g + 1] holds, in file order, the items after
# turn $g and before turn $g + 1 ($gaps[0] those before the first turn). An
# interval's growth then reads its own gaps instead of scanning every item,
# which keeps the breakdown linear in the transcript's length.
| [ $turns[].i ] as $ti
| (reduce ($items | map(. as $it | . + {g: ($ti | at_or_before($it.x))}) | group_by(.g))[] as $grp
    ([]; .[$grp[0].g + 1] = $grp)) as $gaps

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
# A window's tick before it (from pre) leads, at issue -1, so the window's
# first tick follows the state it followed in the whole transcript; a call
# from before the window's turns issues at -1 too, below every interval.
| (($hdr.workflow // "") | gsub("\\."; "\\.")) as $wf
| def koto_next: $wf != "" and type == "string" and test("(^|[ ;&|(])koto next " + $wf + "( |$)");
  ([ (.pre // [])[]
     | select(type == "object" and .type == "user" and (.isSidechain // false) != true)
     | (.message.content | if type == "array" then .[] else empty end)
     | select(type == "object" and .type == "tool_result")
     | select($uses[.tool_use_id // ""].command | koto_next)
     | {state: ((.content | text_of | fromjson? | .state?) // null), issue: -1} ] | last) as $pre_tick
| [ ($pre_tick | values),
    ($items[]
     | select(.kind == "tool_result" and (.command | koto_next))
     | . as $r
     | {state: (($r.result | fromjson? | .state?) // null),
        issue: (($uses[$r.use].x // $r.x) as $ux
                | ($ti | at_or_before($ux))
                | if . >= 0 then . elif $win != null then -1 else null end)}) ] as $ticks

# body($iv; $n): what filled the context over the interval $iv, the session's
# ($n + 1)-th, class by class, with its read-in parts, largest items and idle
# ticks. A compaction cut and the session-end cut share it.
| def body($iv; $n):
    if ($iv | length) == 0 then {} else
      # Each later turn's growth, shared among its items and classed.
      [ range(1; $iv | length) as $j
        | ($n == 0 and ($rpos == null or $iv[$j].p <= $rpos)) as $early
        # The items from turn $iv[$j - 1] up to turn $iv[$j], read gap by
        # gap; turns the fence left out of $iv still give their gaps here.
        | [ range($iv[$j - 1].p; $iv[$j].p) as $g | ($gaps[$g + 1] // [])[] ]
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
               | .["cut.item\($e.key + 1).label"] = ($e.value.label | to_name)
               | .["cut.item\($e.key + 1).tokens"] = $e.value.tok))
        # Idle wait ticks in this interval.
        # The context re-read between two ticks is a difference of running
        # sums over $iv, found by binary search on its positions.
        + (($iv[0].p) as $first | (($iv | last).p) as $last
           | [ $iv[].p ] as $ivp
           | ([0] + [ foreach $iv[] as $v (0; . + $v.ctx) ]) as $run
           | def upto($p): $ivp | bsearch($p) | if . >= 0 then . + 1 else -1 - . end;
           [ range(0; $ticks | length) as $q
               | select($q > 0 and $ticks[$q - 1].state == "wait" and $ticks[$q].state == "wait"
                        and $ticks[$q].issue != null
                        and $ticks[$q].issue >= $first and $ticks[$q].issue <= $last)
               | $ticks[$q].issue as $from
               | ((if $q + 1 < ($ticks | length) and $ticks[$q + 1].issue != null
                     and $ticks[$q + 1].issue <= $last
                   then $ticks[$q + 1].issue else $last end)) as $to
               | if $to > $from then $run[upto($to)] - $run[upto($from)] else 0 end ] as $idle
           | ($iv | map(.ctx) | add // 0) as $total
           | ($idle | add // 0) as $reread
           | {"cut.idle_ticks": ($idle | length),
              "cut.idle_reread": $reread,
              "cut.idle_share_ppm": (if $total > 0 then (($reread * 1000000 / $total) | floor) else 0 end)})
    end;

# cut_head($sid; $k; $cause; $form; $before): the fields every cut opens with.
def cut_head($sid; $k; $cause; $form; $before):
  {"cut.id": "\($sid):\($k)", "cut.session": $sid, "cut.cause": $cause, "cut.form": $form, "cut.capture": $cap,
   "cut.breakdown": true}
  + (if $lineage != null then {"cut.lineage": $lineage} else {} end)
  + (if $before != null and $before.at != null then {"cut.at": $before.at} else {} end)
  + (if $before != null then {"cut.context_before": $before.ctx} else {} end);

# The compaction cuts. A boundary whose compactMetadata.trigger is exactly
# "auto" is the context limit's; any other trigger, or none, is a compaction.
# A compaction window prints its first boundary's cut alone, and an end
# window none; the cut's number counts the boundaries before the window.
( range(0; if $win == null then ($bounds | length)
           elif $win.kind == "compaction" then ([($bounds | length), 1] | min)
           else 0 end) as $ln
  | ($ln + $base) as $n
  | $bounds[$ln] as $b
  | (if $ln == 0 then -1 else $bounds[$ln - 1] end) as $lo
  # A boundary is no turn, so the turns before it end at the last one at or
  # before it, and the interval is the turns after $lo up to that one.
  | ($ti | at_or_before($b)) as $bp
  | (if $bp >= 0 then $turns[$bp] else null end) as $before
  | $turns[$bp + 1] as $after
  | select($after != null)
  | (if $sess | id_ok then $sess else ($t[$b].sessionId // "") end) as $sid
  | select($sid | id_ok)
  | $turns[($ti | at_or_before($lo)) + 1:$bp + 1] as $iv
  | (if ($t[$b].compactMetadata | if type == "object" then .trigger else null end) == "auto"
     then "context-limit" else "compaction" end) as $cause
  | cut_head($sid; $n + 1; $cause; "compaction"; $before)
    + {"cut.context_after": $after.ctx}
    + body($iv; $n) ),

# The session-end cut, after the last boundary, its interval stopping at the
# fence. A takeover's is a handover, given the successor's transcript: its
# first turn's context is context_after, and the successor is --successor or
# that turn's session. A close's is a finish, with neither; a reap's or a
# stale check's is a crash, with neither. An interval with no turn, a
# takeover with no successor turn or successor, and a loop capture print
# none.
( select($win == null or $win.kind == "end")
  | ($bounds | length) as $lk
  | ($lk + $base) as $k
  | (if $lk == 0 then -1 else $bounds[$lk - 1] end) as $lo
  | [ $turns[] | select(.i > $lo and ($fence == null or (.ms != null and .ms <= $fence))) ] as $iv
  | select(($iv | length) > 0)
  | ($iv | last) as $before
  | (if $sess | id_ok then $sess else ($t[$before.i].sessionId // "") end) as $sid
  | select($sid | id_ok)
  | if $cap == "close" then
      cut_head($sid; $k + 1; "finish"; "finish"; $before) + body($iv; $k)
    elif $cap == "reap" or $cap == "stale" then
      cut_head($sid; $k + 1; "crash"; "end"; $before) + body($iv; $k)
    elif $cap == "takeover" then
      ((.after // []) | turns_of | first) as $a
      | select($a != null)
      | (if .successor | claude_id then .successor
         elif $a.sid | claude_id then $a.sid else null end) as $succ
      | select($succ != null)
      | cut_head($sid; $k + 1; "handover"; "handover"; $before)
        + {"cut.context_after": $a.ctx, "cut.successor": $succ}
        + body($iv; $k)
    else empty end ),

# The transcript-less crash, from the event log and the ledger alone. The two
# outputs above print nothing for it, since its transcript is empty.
( select(.no_transcript == true and ($cap == "reap" or $cap == "stale"))
  | select($sess | id_ok)
  | [ (.ledger // "" | strings) | split("\n")[]
      | select(test("^[A-Za-z0-9._:-]{1,128} [0-9]+( crash)?$"))
      | split(" ")
      | select(.[0] | startswith($sess + ":"))
      | {n: (.[0][($sess | length) + 1:] | if test("^[0-9]{1,18}$") then tonumber else null end),
         crash: (length == 3)}
      | select(.n != null) ] as $led
  | select(any($led[]; .crash) | not)
  | ([ (.events // [])[1:][] | select(type == "object") | (.timestamp | epoch) | select(. != null) ] | last) as $at
  | select($at != null)
  | {"cut.id": "\($sess):\(([$led[].n] | max // 0) + 1)", "cut.session": $sess,
     "cut.cause": "crash", "cut.form": "end", "cut.capture": $cap, "cut.at": $at,
     "cut.breakdown": false}
    + (if $lineage != null then {"cut.lineage": $lineage} else {} end) )

end
