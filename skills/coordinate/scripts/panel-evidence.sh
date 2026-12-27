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
# Seats are checked in order, each against the per-seat rules in the order
# above; heads-differ and the two repeats, which compare seats, run once every
# seat passes, and the level, then the unit, once the seats pass. A repeated Seat or Run is a
# panel claim whose seats can't be told apart.
#
# Output, one JSON object on stdout:
#   {"status":"malformed","reason":R,"row":N}   N is the 1-based seat, or 0
#   {"status":"ok","reviewed_head":S,"seats":[{seat,model,run,verdict}],
#    "count":N,"passes":P[,"level":L][,"unit":U]}   level and unit only when the
#                                               round has one
#
# Exit codes: 0 printed (--jury: the row printed); 1 --jury: no such jury;
# 2 the input couldn't be read; 64 usage.
set -uo pipefail

usage() { sed -n '/^# Usage:/,/^#$/p' "$0" | sed -e '$d' -e 's/^# \{0,1\}//' >&2; exit 64; }

# The jury table (see the header). The regexes are JSON strings.
JURIES='{"jury:design": {"size": 2, "documents": "^docs/designs/design-[^/]*\\.md$"},
         "jury:brief":  {"size": 1, "documents": "^docs/briefs/brief-[^/]*\\.md$"},
         "jury:prd":    {"size": 3, "documents": "^docs/prds/prd-[^/]*\\.md$"}}'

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
        else {status: "ok", reviewed_head: $rows[0][4],
              seats: [$rows[] | {seat: .[0], model: .[1], run: .[2], verdict: .[3]}],
              count: ($rows | length),
              passes: ([$rows[] | select(.[3] == "pass")] | length)}
             + (if $lv == null then {} else {level: $lv} end)
             + (if $o | has("unit") then {unit: ($o.unit | {repo, branch} + (if has("issue") then {issue} else {} end))} else {} end)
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
