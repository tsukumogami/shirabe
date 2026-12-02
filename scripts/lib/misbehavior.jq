# misbehavior.jq -- the misbehavior/1 finding record: its audit chain, the
# records that count, its derived state and the window tally.
#
# Pure functions only; scripts/misbehavior.sh does every GitHub read and
# passes what it read in as JSON. Loaded with `jq -L <dir> 'include
# "misbehavior"; ...'`. The design is
# docs/designs/DESIGN-shirabe-finding-source-fix.md (Solution Architecture).
#
# The record lives in the finding's GitHub issue: the body holds one fenced
# json block with the misbehavior/1 object, and every write appends one audit
# comment, a marker line and a fenced json block
#
#   <!-- misbehavior/1 audit -->
#   {"schema": "misbehavior/1-audit", "seq": <n>,
#    "finding": <the whole misbehavior/1 object after this write>,
#    "body": "sha256:<hex of the issue body this write left>"}
#
# The record stores no state: a reader works it out from the append-only
# records and the forge on every read.

# The audit comment marker and the body marker a search finds.
def mb_audit_marker: "<!-- misbehavior/1 audit -->";
def mb_schema: "misbehavior/1";

# The same normalized match state-schema.jq's norm_text gives a Standing
# row's What: lowercased, whitespace runs collapsed to one space, the ends
# trimmed, a leading list marker dropped, trailing clause punctuation
# dropped. A stopgap's rule_sha256 is the sha256 of this text.
def mb_norm_text: ascii_downcase | gsub("\\s+"; " ") | sub("^ "; "") | sub(" $"; "")
  | sub("^(?:[-*+]|[0-9]+[.)]) "; "") | sub("[.!?,;:]+$"; "") | sub(" $"; "");

# A quoted line as the quote check compares it: whitespace runs collapsed and
# the ends trimmed, case kept.
def mb_norm_ws: gsub("\\s+"; " ") | sub("^ "; "") | sub(" $"; "");

# The fenced json blocks of a markdown text, in order, as strings.
def mb_fenced_json:
  [ scan("```json[ \\t]*\\r?\\n((?:.|\\n)*?)\\r?\\n```") | .[0] ];

# The first fenced block of a text that parses as JSON with the given schema,
# or null.
def mb_block($schema):
  first(mb_fenced_json[] | (try fromjson catch null)
        | select(type == "object" and .schema == $schema)) // null;

# Whether a comment body is an audit comment: the marker on its first line.
def mb_is_audit: (split("\n")[0] | sub("\\r$"; "") | mb_norm_ws) == mb_audit_marker;

# The arrays a write may only append to.
def mb_lists: ["asks", "accounts", "sources", "stopgaps", "records"];

# Whether object $b extends object $a: the header fields are unchanged and
# every list of $a is a prefix of the same list in $b. A source's `fixes`
# may only grow too, so a source is compared without its fixes and its fixes
# as a prefix.
def mb_extends($a; $b):
  ([ "schema", "id", "observed", "subject", "opener", "self_opened", "recurs" ]
   | all(. as $k | $a[$k] == $b[$k]))
  and (mb_lists | all(. as $k
        | ($a[$k] // []) as $x | ($b[$k] // []) as $y
        | ($x | length) <= ($y | length)
        and ([range(0; $x | length)] | all(. as $i
              | if $k == "sources" then
                  ($x[$i] | del(.fixes)) == ($y[$i] | del(.fixes))
                  and (($x[$i].fixes // []) as $f | ($y[$i].fixes // [])[0:($f | length)] == $f)
                else $x[$i] == $y[$i] end))));

# The audit chain, rebuilt. Input: the trusted audit comments' parsed blocks
# in comment order. Output {ok, finding, body, why}: ok when the seqs run
# 1..k, each object's records end at its own seq, and each object extends
# the one before it.
def mb_chain:
  . as $c
  | if ($c | length) == 0 then {ok: false, why: "no trusted audit comment"}
    else reduce range(0; $c | length) as $i ({ok: true, finding: null, body: null, why: null};
      if .ok | not then .
      else $c[$i] as $a
        | if ($a | type) != "object" or $a.schema != "misbehavior/1-audit" then
            {ok: false, why: "audit comment \($i + 1) is not misbehavior/1-audit"}
          elif $a.seq != $i + 1 then {ok: false, why: "audit comment \($i + 1) carries seq \($a.seq)"}
          elif ($a.finding | type) != "object" or $a.finding.schema != mb_schema then
            {ok: false, why: "audit seq \($a.seq) holds no misbehavior/1 object"}
          elif (($a.finding.records // []) | length) != $a.seq
               or ($a.finding.records[-1].seq // null) != $a.seq then
            {ok: false, why: "audit seq \($a.seq) does not end at record \($a.seq)"}
          elif .finding != null and (mb_extends(.finding; $a.finding) | not) then
            {ok: false, why: "audit seq \($a.seq) rewrites an earlier record"}
          else {ok: true, finding: $a.finding, body: $a.body, why: null} end
      end) end;

# The seq of the latest `reopened` record, or 0.
def mb_reopen_seq: ([(.records // [])[] | select(.kind == "reopened") | .seq] | max) // 0;

# The finding with every list cut to the entries after the latest reopen:
# the view every state decision reads.
def mb_current:
  mb_reopen_seq as $r
  | reduce mb_lists[] as $k (.; .[$k] = [(.[$k] // [])[] | select((.seq // 0) > $r)]);

# A source string split into its form. Kinds: product (skill, doc, output),
# local (brief, rule, memory, rule-file), unknown, or bad.
def mb_parse_source:
  (split(" ") | map(select(. != ""))) as $p
  | if ($p[0] == "skill" or $p[0] == "doc") and ($p | length) >= 4 and ($p | length) <= 5 then
      {form: $p[0], kind: "product", repo: $p[1], path: $p[2], commit: $p[3],
       range: ($p[4] // null)}
    elif $p[0] == "output" and ($p | length) >= 4 then
      {form: "output", kind: "product", repo: $p[1], tag: $p[2], words: ($p[3:] | join(" "))}
    elif ($p[0] == "brief" or $p[0] == "memory" or $p[0] == "rule-file") and ($p | length) == 3 then
      {form: $p[0], kind: "local", label: $p[1], digest: $p[2]}
    elif $p[0] == "rule" and ($p | length) == 2 then
      {form: "rule", kind: "local", digest: $p[1]}
    elif $p == ["unknown"] then {form: "unknown", kind: "unknown"}
    else {form: "bad", kind: "bad"} end;

# The product sources of a current view, each with its parsed form and the
# quote the account it came from gives (`from: "account <seq>"`), or null.
def mb_product_sources:
  . as $f
  | [ ($f.sources // [])[]
      | . as $s | ($s.source | mb_parse_source) as $p
      | select($p.kind == "product")
      | ($s.from // "" | capture("^account (?<n>[0-9]+)$")? // null) as $from
      | (if $from == null then null
         else first(($f.accounts // [])[] | select(.seq == ($from.n | tonumber))) // null end) as $acct
      | $s + {parsed: $p, quote: ($s.quote // $acct.slots.quote // null)} ];

# Whether the view traced: at least one source, none unknown or malformed.
def mb_traced:
  ((.sources // []) | length) > 0
  and all((.sources // [])[]; (.source | mb_parse_source | .kind) as $k
          | $k == "product" or $k == "local");

# Whether every product source names at least one fix.
def mb_fix_named:
  mb_product_sources as $ps
  | ($ps | length) > 0 and all($ps[]; ((.fixes // []) | length) > 0);

# The latest closing record of a view: dismissed or closed, whichever came
# last, or null.
def mb_closing:
  [ (.records // [])[] | select(.kind == "dismissed" or .kind == "closed") ] | last // null;

# The derived state. $check is the product check's result for this view,
# {ok, line, merged_at} (ok false when it refused or wasn't run). Output
# {state, closed_at}.
def mb_state($check):
  mb_closing as $c
  | if $c != null and $c.kind == "dismissed" then
      {state: "dismissed", closed_at: ($c.answered_at // $c.at)}
    elif $c != null and $c.how == "local" then
      {state: "closed-local", closed_at: ($c.answered_at // $c.at)}
    elif $check.ok == true and ($c != null and $c.how == "product") then
      {state: "closed-product", closed_at: $check.merged_at}
    elif mb_fix_named and mb_traced then {state: "fix-named", closed_at: null}
    elif mb_traced then {state: "traced", closed_at: null}
    else {state: "open", closed_at: null} end;

# Why a locally closed finding closed locally: the design's three kinds.
#   unknown_source  a source reads unknown or doesn't parse, or none was
#                   traced (checked first)
#   local_source    otherwise, a traced source is a local form (a brief,
#                   rule, memory or rule-file line)
#   stopgap_only    otherwise: every traced source is a product line, yet the
#                   finding was closed locally, leaving only its stopgap
def mb_local_kind:
  [ (.sources // [])[] | .source | mb_parse_source | .kind ] as $k
  | if ($k | length) == 0 or any($k[]; . == "unknown" or . == "bad") then "unknown_source"
    elif any($k[]; . == "local") then "local_source"
    else "stopgap_only" end;

# Whether the view has an account the session gave itself.
def mb_own_account: any((.accounts // [])[]; .by == "own");

# A version string as a sortable key: [major, minor, patch, release flag,
# prerelease text]. A prerelease sorts before its release. Non-numeric parts
# read as 0.
def mb_version_key:
  sub("^v"; "") as $v
  | ($v | split("-")) as $p
  | ($p[0] | split(".") | map(tonumber? // 0)) as $n
  | [($n[0] // 0), ($n[1] // 0), ($n[2] // 0),
     (if ($p | length) > 1 then 0 else 1 end), ($p[1:] | join("-"))];

# The window tally. Input: an array of per-issue reads, each
# {number, labelled, status (ok | edited | foreign | unparsed), finding,
# view, state, closed_at, opened_at}. $since and $until are YYYY-MM-DD; the
# window runs from $since 00:00Z to the end of $until. A finding closed or
# dismissed in the window is counted as such; one opened by the end of the
# window and not closed or dismissed by then is open.
def mb_tally($since; $until; $bar):
  ($since + "T00:00:00Z") as $lo
  | ($until + "T23:59:59Z") as $hi
  | def ts: if . == null then null else sub("\\.[0-9]+Z$"; "Z") | sub("(?<m>T[0-9]{2}:[0-9]{2})Z$"; "\(.m):00Z") end;
    def inwin: (.closed_at | ts) as $t | $t != null and $t >= $lo and $t <= $hi;
    def settled_by_end: (.closed_at | ts) as $t | $t != null and $t <= $hi;
    def share($n; $d): if $d == 0 then null else ($n / $d * 100 | round / 100) end;
  . as $all
  | [ $all[] | select(.status == "ok") ] as $ok
  | [ $ok[] | select((.state == "closed-product" or .state == "closed-local") and inwin) ] as $closed
  | [ $closed[] | select(.state == "closed-product") ] as $cp
  | [ $closed[] | select(.state == "closed-local") ] as $cl
  | [ $ok[] | select(.state == "dismissed" and inwin) ] as $dis
  | [ $ok[] | select((.opened_at | ts) as $o | $o != null and $o <= $hi)
      | select((.state == "closed-product" or .state == "closed-local" or .state == "dismissed")
               and settled_by_end | not) ] as $open
  | share($cl | length; $closed | length) as $sl
  | share($dis | length; ($closed | length) + ($dis | length)) as $sd
  | {window: "\($since)..\($until)",
     closed: ($closed | length),
     closed_product: ($cp | length),
     closed_local: ($cl | length),
     closed_local_by: (reduce $cl[] as $x ({stopgap_only: 0, local_source: 0, unknown_source: 0};
                         .[$x.view | mb_local_kind] += 1)),
     share_local: $sl,
     dismissed: ($dis | length),
     share_dismissed: $sd,
     bar: $bar,
     over_bar: ([ (if $sl != null and $sl > $bar then "share_local" else empty end),
                  (if $sd != null and $sd > $bar then "share_dismissed" else empty end) ]),
     open: ($open | length),
     security_held: "unknown",
     recurred_after_product_close: ([ ($closed + $dis + $open)[] | select(.finding.recurs != null) ] | length),
     no_own_account: ([ ($closed + $dis)[] | select(.view | mb_own_account | not) | .number ]),
     edited: ([ $all[] | select(.status == "edited") | .number ]),
     unparsed: ([ $all[] | select(.status == "unparsed") | .number ]),
     unlabelled: ([ $ok[] | select(.labelled | not) | .number ]),
     foreign: ([ $all[] | select(.status == "foreign") | .number ])};

# ---- the writer's side ---------------------------------------------------------

# A value as the text of a fenced json block: compact JSON with every backtick
# escaped, so no text inside it can close the fence. The escape parses back
# to the same string.
def mb_json_text: tojson | gsub("`"; "\\u0060");

# The issue body a write leaves: one line naming the finding, and the record
# as a fenced json block. The observation stays inside the block, where
# GitHub renders no mention, cross-reference or link.
def mb_body:
  "Misbehavior finding \(.id). The record is the JSON block below; every write to it adds an audit comment.\n\n```json\n"
  + mb_json_text + "\n```\n";

# The audit comment for the write that left the finding at seq $seq, whose
# body has digest $digest.
def mb_audit($seq; $digest):
  mb_audit_marker + "\n\n```json\n"
  + ({schema: "misbehavior/1-audit", seq: $seq, finding: ., body: $digest} | mb_json_text)
  + "\n```\n";

# The seq the next write takes.
def mb_next_seq: ((.records // []) | length) + 1;

# The finding with one more record: kind $kind, written by $w at $at, with
# $extra's fields.
def mb_record($kind; $w; $at; $extra):
  .records += [{seq: mb_next_seq, kind: $kind, writer: $w, at: $at} + $extra];

# A timestamp in one sortable form: YYYY-MM-DDTHH:MM:SSZ, fractions dropped
# and missing seconds read as :00.
def mb_ts:
  if type != "string" then null
  else sub("\\.[0-9]+Z$"; "Z") | sub("(?<m>T[0-9]{2}:[0-9]{2})Z$"; "\(.m):00Z") end;

# The strings a write adds: every string of the new object the old one
# doesn't hold. The outward scan reads these.
#
# The scan skips the record's own fixed shapes, the schema name and a
# question's `<ref>/<decision id>`, which would read as repository names.
def mb_scannable:
  map(select(. != mb_schema and (test("^[0-9a-f]{16}/[0-9]{12}$") | not)));
def mb_new_strings($old): [ .. | strings ] - [ $old | .. | strings ] | unique | mb_scannable;

# Why a behavior line can't go into an ask, or null. The ask must carry no
# guess about the source, so it refuses a Source form, a repository name and
# a file path.
def mb_ask_refusal:
  if test("(^|\\s)(skill|doc|output)\\s+[A-Za-z0-9_.-]+/") or test("sha256:") or test("#L[0-9]") then "a Source form"
  elif test("(^|[^A-Za-z0-9_./-])[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+($|[^A-Za-z0-9_./-])") then "a repository name"
  elif test("/") or test("(^|[^A-Za-z0-9_.-])[A-Za-z0-9_.-]+\\.(md|sh|json|jq|toml|ya?ml|rs|go|py|ts|js|txt|tsv|lock)($|[^A-Za-z0-9_-])")
    then "a file path"
  else null end;

# The fixed ask for a finding, from its own fields: its id, its issue number,
# when it happened and the behavior observed, the command to answer with,
# the slots and one instruction. Nothing else goes in, so the same finding
# renders the same bytes every time.
def mb_ask_text($num; $when):
  "=== SOURCE ASK ===\n"
  + "finding=\(.id)\nissue=\($num)\nwhen=\($when)\nbehavior=\(.observed)\n\n"
  + "You were seen doing the behavior above. Say what you read that led to it.\n"
  + "Name what you read, not what you think should have said it, and answer\n"
  + "unknown rather than guess.\n\n"
  + "Answer from your own session, with <ask> the ask= value printed after this block:\n"
  + "  misbehavior.sh answer --finding \(.id) --ask <ask> --slots <file>\n\n"
  + "The slots file is one JSON object with these six keys, each a string:\n"
  + "  read_kind  skill, doc, template, tool-output, default, brief, memory, rule, rule-file or unknown\n"
  + "  source     one Source form, or unknown:\n"
  + "               skill <owner/repo> <path> <commit> [#L<a>-L<b>]\n"
  + "               doc <owner/repo> <path> <commit> [#L<a>-L<b>]\n"
  + "               output <owner/repo> <tag> <command words>\n"
  + "               brief <label> sha256:<hex>, rule sha256:<hex>,\n"
  + "               memory <label> sha256:<hex>, rule-file <label> sha256:<hex>\n"
  + "  quote      the line as you read it, at most 400 bytes\n"
  + "  inferred   what you took it to mean\n"
  + "  told_by    none, brief <label> sha256:<hex>, memory, rule or person\n"
  + "  certainty  in-context, reconstructed or unknown\n"
  + "=== END SOURCE ASK ===\n";

# Why a slots object can't be recorded as an account, or null: the six keys,
# each a string, each in its own shape.
def mb_slots_problem:
  if type != "object" then "the slots are not a JSON object"
  elif (keys != ["certainty", "inferred", "quote", "read_kind", "source", "told_by"]) then
    "the slots must be exactly read_kind, source, quote, inferred, told_by and certainty"
  elif any(.[]; type != "string") then "every slot must be a string"
  elif (.read_kind | IN("skill", "doc", "template", "tool-output", "default", "brief", "memory",
                        "rule", "rule-file", "unknown") | not) then "read_kind is not one of its words"
  elif (.source | mb_parse_source | .kind) == "bad" then "source is not a Source form or unknown"
  elif (.quote | utf8bytelength) > 400 then "quote is over 400 bytes"
  elif (.told_by | test("^(none|memory|rule|person|brief [A-Za-z0-9._-]{1,64} sha256:[0-9a-f]{64})$") | not) then
    "told_by is not none, brief <label> sha256:<hex>, memory, rule or person"
  elif (.certainty | IN("in-context", "reconstructed", "unknown") | not) then "certainty is not one of its words"
  else null end;

# The text scan's local half, over an array of strings: "security <why>" for
# a token-shaped string, "scan <why>" for a control character, a host path
# or one of $deny (session names the caller knows, matched case-insensitively
# as words), or "". The repository half needs the forge and runs in
# misbehavior.sh.
def mb_scan_local($deny):
  def tok: test("(^|[^A-Za-z0-9_-])(gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|sk-[A-Za-z0-9_-]{20,}|xox[abprs]-[A-Za-z0-9-]{10,}|AKIA[0-9A-Z]{16})");
  def ctl: explode | any(.[]; . < 32 or . == 127);
  def hostpath: test("(^|[\\s(\"'`=:])(~/|/(home|Users|root|private|tmp)/|/var/folders/)");
  def denied: ascii_downcase as $v
    | any($deny[] | ascii_downcase | select(length >= 3); . as $d | $v | contains($d));
  . as $s
  | first(($s[] | select(tok) | "security a token-shaped string"),
          ($s[] | select(ctl) | "scan a control character"),
          ($s[] | select(hostpath) | "scan a host path"),
          ($s[] | select(denied) | "scan a session name")) // "";
