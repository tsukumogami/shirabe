#!/usr/bin/env bash
# panel-evidence.sh -- judge a worker's review round: the worker's own review
# round, which the land step reads instead of running a panel of its own
# (docs/designs/current/DESIGN-coordinate-merge-policy.md, Decision 1). The
# round is the JSON record review-round.sh stores in the worker's run session,
# read there or from the result block of the worker's report (board-lib.sh's
# bl_review_evidence). A pull request body's Review panel table is not a
# round, and nothing here reads one.
#
# Usage: panel-evidence.sh --round <file|->
#        panel-evidence.sh --jury <level>
#        panel-evidence.sh --seats <file|-> --rule <model>:<from>|none
#
# The input is one JSON object:
#
#   {"reviewed_head": "<40-hex sha>", "level": L, "unit": U,
#    "seats": [{"seat": S, "model": M, "run": R, "verdict": V}, ...]}
#
# and each seat is read as a row of seat, model, run, verdict and the round's
# reviewed head, then judged by the rules below. `level` is optional: a code
# round's level (light, standard or full) or a document jury's
# (`jury:<skill>`, one the jury table below names). A round without it is
# read as before. `unit` is optional too: the unit the round is of, as
# {"repo": "<owner>/<repo>", "branch": B, "issue": "<owner>/<repo>#<n>"}, the
# issue left out when none is known (review-round.sh writes it, and the land
# step matches it with the pull request).
#
# More fields say who sat on the seats. A seat's `agent` is the id the
# agent tool returned when its reviewer was started, and its `elsewhere` says
# why no log of that reviewer is on the recording machine. review-round.sh
# record adds the other ones: a seat's `check`, what seat-evidence.sh found
# (its header has the form), and on the round `"seat_check": 1`, which marks a
# round recorded with checks, and `"seat_model": {"model": M, "from":
# "workspace"|"repository"}`, the rule review-seat-model.sh gave there, if any.
#
# The jury table. JURIES below is the one place a document jury's size and
# documents are read from; this copy is for the reader, so change the two
# together:
#
#   level         seats  documents (matched against the path folded to
#                        lower case)
#   jury:design   2      docs/designs/design-*.md
#   jury:brief    1      docs/briefs/brief-*.md
#   jury:prd      3      docs/prds/prd-*.md
#
# The land step (land-check.sh step 4) reads a jury's row with --jury, which
# prints {"level":L,"size":N,"documents":"<regex>"} and exits 0, or exits 1
# for a level the table doesn't name. The regex admits a file directly under
# the jury's directory, nothing below it.
#
# Rules, each a `malformed` reason:
#   shape         the input isn't one object with a string reviewed_head and
#                 a seats array of objects whose four fields are strings
#   no-rows       seats is empty
#   control       a field holds a control character
#   cells         a seat has an empty field
#   run           a Run isn't ^[A-Za-z0-9][A-Za-z0-9._:/#-]{3,}$
#   verdict       a Verdict isn't pass or fail
#   head          the reviewed head isn't a full lowercase sha
#   seat-repeated two seats share a Seat, compared without case
#   run-repeated  two seats share a Run, compared exactly
#   heads-differ  the seats name different reviewed heads
#   level         `level` is there but isn't a string, or names neither a
#                 code level nor a jury the table names (`jury:plan`, say)
#   unit          `unit` is there (null included) but isn't an object with an
#                 owner/repo `repo`, a `branch` that is a string with
#                 characters in it and no control character, and an `issue`,
#                 when it has one, that is owner/repo#<n>
#   agent         a seat's `agent` is there but isn't
#                 ^[A-Za-z0-9][A-Za-z0-9_-]{3,127}$
#   elsewhere     a seat's `elsewhere` is there but isn't a string of 1 to 300
#                 characters with no control character in it
#   agent-repeated two seats share an `agent`: one reviewer sat on both
#   seat-check    `seat_check` is there but isn't 1, or `seat_model` is there
#                 but isn't a model and a place review-seat-model.sh prints
# Seats are checked in order, each against the per-seat rules in the order
# above; heads-differ and the two repeats, which compare seats, run once every
# seat passes, and the level, then the unit, once the seats pass. A repeated Seat or Run is a
# panel claim whose seats can't be told apart. The agent, elsewhere,
# agent-repeated and seat-check rules run last, in that order.
#
# --seats judges who sat on the seats, for the record step and the land step
# alike, so both refuse the same seats in the same words. <file> holds what
# --round printed. --rule is the seats' model and where it was set
# (`opus:workspace`), or `none`. It prints
#
#   {"recorded_with_checks": B, "faults": [{"seat":S,"reason":R,"why":W}],
#    "unchecked": [{"seat":S,"why":W}]}
#
# `recorded_with_checks` is whether record looked for the reviewers at all
# (`seat_check`); it doesn't say that it found them. `unchecked` lists the
# seats whose reviewer nobody looked for, or nobody could find or read. A seat
# has at most one fault, the first of:
#
#   seat-unproven   it names an `agent` and the round holds no valid `check`
#                   for it; or, with a rule, it has only its label
#   seat-model      the model its reviewer ran on isn't the one the round
#                   says; or, with a rule, either isn't the rule's
#   seat-unchecked  with a rule: its reviewer wasn't checked
#
# In a round recorded without checks only the written model can be compared,
# with the rule. A written `opus` is met by every Opus version, a written
# version (`claude-opus-5-6`, `Opus 5.6`) by that version. A `[1m]` at
# its end is the size of the context and doesn't count.
#
# Output, one JSON object on stdout:
#   {"status":"malformed","reason":R,"row":N}   N is the 1-based seat, or 0
#   {"status":"ok","reviewed_head":S,"seats":[{seat,model,run,verdict}],
#    "count":N,"passes":P[,"level":L][,"unit":U]
#    [,"seat_check":1][,"seat_model":{...}]}    each only when the round has
#                                               it, and so a seat's `agent`
#                                               and `check`
# A check is printed without the recording machine's name and session, which
# stay in the worker's session, and one that isn't in the form
# seat-evidence.sh writes, or says `seen` of a seat with no agent, isn't
# printed at all.
#
# Exit codes: 0 printed (--jury: the row printed); 1 --jury: no such jury;
# 2 the input couldn't be read; 64 usage.
set -uo pipefail

usage() { sed -n '/^# Usage:/,/^#$/p' "$0" | sed -e '$d' -e 's/^# \{0,1\}//' >&2; exit 64; }

# The words a seat's model is compared with (see --seats).
FAMILIES='["fable", "opus", "sonnet", "haiku"]'

# The jury table (see the header). The regexes are JSON strings.
JURIES='{"jury:design": {"size": 2, "documents": "^docs/designs/design-[^/]*\\.md$"},
         "jury:brief":  {"size": 1, "documents": "^docs/briefs/brief-[^/]*\\.md$"},
         "jury:prd":    {"size": 3, "documents": "^docs/prds/prd-[^/]*\\.md$"}}'

if [ "${1-}" = --seats ]; then
    [ $# -eq 4 ] && [ "$3" = --rule ] || usage
    [[ $4 =~ ^(none|(fable|opus|sonnet|haiku):(workspace|repository))$ ]] || usage
    if [ "$2" = - ]; then IN=/dev/stdin
    else [ -r "$2" ] || { echo "panel-evidence: can't read $2" >&2; exit 2; }; IN=$2; fi
    jq -c --arg rule "$4" --argjson fam "$FAMILIES" '
      if .status != "ok" then error("not a round --round found ok") else . end
      | def plain: ascii_downcase | sub("\\[1m\\]$"; "") | gsub("[ ._]"; "-") | ltrimstr("claude-");
        def family: plain | split("-") as $w | first($fam[] | select(. as $f | any($w[]; . == $f))) // "";
        # Is the model as written ($w) the one the log names ($l)?
        def same($w; $l): if any($fam[]; . == ($w | plain)) then ($w | plain) == ($l | family)
                          else ($l | plain) as $p | ($w | plain) as $q | $p == $q or ($p | startswith($q + "-")) end;
        ($rule | if . == "none" then null else split(":")[0] end) as $m
        | ($rule | if . == "none" then "" else "reviews here have to run on \($m) (## Review Seat Model in the \(split(":")[1])\u0027s CLAUDE.md)" end) as $has
        | (.seat_check == 1) as $checked
        | [.seats[] | .check as $c | ($c.result == "seen") as $seen
            | {seat, why: (if $checked | not then "the round was recorded without seat evidence"
                           elif $seen then null elif $c != null then $c.why
                           elif has("agent") then "the round holds no evidence for its agent" else "no agent id given" end),
               fault: (
                 if $checked and $c == null and has("agent") then
                     ["seat-unproven", "seat \(.seat) names agent \(.agent), but the round holds no evidence that anyone looked it up; record the round again with review-round.sh"]
                 elif $checked and $m != null and (has("agent") | not) and ($c == null or $c.why == "no agent id given") then
                     ["seat-unproven", "seat \(.seat) names no reviewer: its run \(.run) is only a label, and \($has). Give the id the agent tool returned as the seat\u0027s \"agent\""]
                 elif $seen and (same(.model; $c.model) | not) then
                     ["seat-model", "seat \(.seat) ran on \($c.model), but the round says \(.model)"
                      + ((.model | family) as $w | if $w != "" and $w == ($c.model | family) then ". The family name alone is enough: \($w)" else "" end)]
                 elif $m != null and (.model | family) != $m then
                     ["seat-model", "seat \(.seat) is written down as \(.model)\(if $seen then " and ran on \($c.model)" else "" end), but \($has)"]
                 elif $m != null and $seen and ($c.model | family) != $m then
                     ["seat-model", "seat \(.seat) ran on \($c.model), but \($has)"]
                 elif $checked and $m != null and ($seen | not) then
                     ["seat-unchecked", "nobody checked who sat on seat \(.seat) (\($c.why)), and \($has). The land step won\u0027t land it: somebody has to look the seat up, or it has to be reviewed again"]
                 else null end)}]
        | {recorded_with_checks: $checked,
           faults: [.[] | select(.fault != null) | {seat, reason: .fault[0], why: .fault[1]}],
           unchecked: [.[] | select(.why != null) | {seat, why}]}' "$IN" \
        || { echo "panel-evidence: the round's seats couldn't be judged" >&2; exit 2; }
    exit 0
fi

[ $# -eq 2 ] || usage
if [ "$1" = --jury ]; then
    jq -nce --arg l "$2" --argjson j "$JURIES" '$j[$l] // empty | {level: $l} + .' || exit 1
    exit 0
fi
[ "$1" = --round ] || usage
shift
case "$1" in --*) usage ;; esac
if [ "$1" = - ]; then
    IN=/dev/stdin
else
    [ -r "$1" ] || { echo "panel-evidence: can't read $1" >&2; exit 2; }
    IN=$1
fi

# A file that isn't JSON at all is the round's shape, not a read failure: the
# record is there and says nothing the land step can use.
jq -Rsc '
  def bad($r; $n): {status: "malformed", reason: $r, row: $n};
  def unit_ok:
    type == "object" and (.repo | type) == "string" and (.branch | type) == "string"
    and (.repo | test("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$"))
    and .branch != "" and (.branch | explode | any(. < 32 or . == 127) | not)
    and (if has("issue") then (.issue | type) == "string" and (.issue | test("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+#[0-9]+$")) else true end);
  def line($n): type == "string" and length >= 1 and length <= $n and (explode | any(. < 32 or . == 127) | not);
  # line() first: a pattern that ends in $ also matches before a line break at
  # the end, and an id written once with it and once without would count as two.
  def agent_ok: line(128) and test("^[A-Za-z0-9][A-Za-z0-9_-]{3,127}$");
  # A check as seat-evidence.sh writes it, less the machine and the session.
  # Why a reviewer ran elsewhere stays in the stored round: it is free text
  # that can name a machine, and what is printed here goes on into the land
  # detail, which a public entry can be written from.
  def check_ok:
    if type != "object" then empty
    elif .result == "seen" and (.model | line(128)) and (.model | test(" ") | not)
         and (.bytes | type) == "number" and .bytes > 0 and (.sha256 | line(64)) and (.sha256 | test("^[0-9a-f]{64}$"))
         and (.names_head | type) == "boolean" and all(.first, .last, .checked_at; . == null or line(64))
    then {result, model, first, last, bytes, sha256, names_head, checked_at}
    elif .result == "unchecked" and (.why | line(320)) and (.checked_at | . == null or line(64))
    then {result, why: (if .why | startswith("elsewhere:") then "ran elsewhere, by the worker\u0027s word" else .why end), checked_at}
    else empty end;
  def who_ok($o):
    ([range(0; $o.seats | length) as $i | $o.seats[$i]
      | if has("agent") and (.agent | agent_ok | not) then bad("agent"; $i + 1)
        elif has("elsewhere") and (.elsewhere | line(300) | not) then bad("elsewhere"; $i + 1)
        else empty end] | first) as $err
    | [$o.seats[] | .agent // empty] as $agents
    | if $err != null then $err
      elif ($agents | unique | length) != ($agents | length) then bad("agent-repeated"; 0)
      elif ($o | has("seat_check")) and $o.seat_check != 1 then bad("seat-check"; 0)
      elif ($o | has("seat_model")) and
           ($o.seat_model | type == "object" and (.model | IN("fable", "opus", "sonnet", "haiku")) and (.from | IN("workspace", "repository")) | not)
      then bad("seat-check"; 0)
      else null end;
  def judge($rows; $o):
    $o.level as $lv |
    if ($rows | length) == 0 then bad("no-rows"; 0)
    else
      ([range(0; $rows | length) as $i | $rows[$i] as $r
        | if ($r | map(explode | any(. < 32 or . == 127)) | any) then bad("control"; $i + 1)
          elif ($r | length) != 5 or ($r | map(. == "") | any) then bad("cells"; $i + 1)
          elif ($r[2] | test("^[A-Za-z0-9][A-Za-z0-9._:/#-]{3,}$") | not) then bad("run"; $i + 1)
          elif ($r[3] | IN("pass", "fail") | not) then bad("verdict"; $i + 1)
          elif ($r[4] | test("^[0-9a-f]{40}$") | not) then bad("head"; $i + 1)
          else empty end] | first) as $err
      | if $err != null then $err
        elif ($rows | map(.[0] | ascii_downcase) | unique | length) != ($rows | length) then bad("seat-repeated"; 0)
        elif ($rows | map(.[2]) | unique | length) != ($rows | length) then bad("run-repeated"; 0)
        elif ($rows | map(.[4]) | unique | length) != 1 then bad("heads-differ"; 0)
        elif $lv != null and (($lv | type) != "string" or ($lv | IN("light", "standard", "full") or ($j | has($lv)) | not)) then bad("level"; 0)
        elif ($o | has("unit")) and ($o.unit | unit_ok | not) then bad("unit"; 0)
        elif who_ok($o) != null then who_ok($o)
        else {status: "ok", reviewed_head: $rows[0][4],
              seats: [range(0; $rows | length) as $i | $rows[$i] | {seat: .[0], model: .[1], run: .[2], verdict: .[3]}
                      + ($o.seats[$i] | (if has("agent") then {agent} else {} end)
                         + ([select($o.seat_check == 1 and (has("agent") or .check.result? != "seen")) | .check | check_ok] | if length == 1 then {check: .[0]} else {} end))],
              count: ($rows | length),
              passes: ([$rows[] | select(.[3] == "pass")] | length)}
             + (if $lv == null then {} else {level: $lv} end)
             + (if $o | has("unit") then {unit: ($o.unit | {repo, branch} + (if has("issue") then {issue} else {} end))} else {} end)
             + (if $o | has("seat_check") then {seat_check: 1} else {} end)
             + (if $o | has("seat_model") then {seat_model: ($o.seat_model | {model, from})} else {} end)
        end
    end;
  (try fromjson catch null) as $o
  | if ($o | type) != "object"
       or ($o.reviewed_head | type) != "string"
       or ($o.seats | type) != "array"
       or ($o.seats | map(type == "object" and ([.seat, .model, .run, .verdict] | map(type == "string") | all)) | all | not)
    then bad("shape"; 0)
    else judge([$o.seats[] | [.seat, .model, .run, .verdict, $o.reviewed_head]]; $o)
    end' --argjson j "$JURIES" "$IN" || { echo "panel-evidence: the round couldn't be parsed" >&2; exit 2; }
