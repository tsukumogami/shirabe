#!/usr/bin/env bash
# check-template-waits.sh -- hold every koto template state to its row in
# references/template-waits.tsv.
#
# koto 0.56.0 lets a template state carry a `wait:` list, which koto records
# as the session's declared wait on every tick that ends in the state. The TSV
# classifies every state of shirabe's templates, one row per (template path,
# state). This check finds every koto template in the tree (each `.md` file
# under a `koto-templates/` directory, its `.mermaid.md` diagrams aside),
# compiles each template the TSV names with the koto on PATH, and compares
# the compiled `.states` with the rows. It reads compiled
# JSON rather than template source, so koto stays the only owner of the
# template-to-JSON mapping, and compiling proves each template compiles on
# that koto.
#
# The TSV starts with the header line
#   template<TAB>state<TAB>category<TAB>wait_json<TAB>reason<TAB>agent_option
# and every other non-blank line is a row:
#   template      the template's path, relative to the root
#   state         the state's name
#   category      marked, listed or not-waiting
#   wait_json     for a marked row, the state's compiled `.wait` as compact
#                 JSON; empty otherwise
#   reason        for a listed row, terminal or never-ticked; empty otherwise
#   agent_option  3 or 4 on a state that waits on a target only the agent
#                 knows; empty otherwise. 3 is an event described in words,
#                 so it goes on a marked row with an event item; 4 is a
#                 state nobody ticks while it waits, so it goes on a listed
#                 row
#
# Rules, each reported as `check-template-waits: <rule>: <template> <state>`:
#   no-rows            a koto template in the tree has no row at all
#                      (reported with the state `-`)
#   unclassified       a compiled state has no row
#   unknown-state      a row names no state of its template
#   renamed            a template has exactly one unclassified state and
#                      exactly one row naming no state: one rename, reported
#                      once under the new name
#   duplicate-row      a (template, state) pair has more than one row
#   bad-category       the category is none of the three
#   bad-json           a marked row's wait_json isn't a JSON list, or an
#                      unmarked row has one
#   bad-reason         a listed row's reason is neither terminal nor
#                      never-ticked, or an unlisted row has a reason
#   bad-option         agent_option is neither empty, 3 nor 4
#   option-mismatch    agent_option 3 on a row that isn't marked with an
#                      event item, or 4 on a row that isn't listed
#   next-instruction   a row's list holds a next-instruction item beside
#                      others, or on a row with an agent_option: the item
#                      says a person's reply ends the wait, so it is the
#                      whole list or absent, and never stands for a target
#                      only the agent knows
#   signal             a row's item names a signal other than the watcher
#                      wait-watch on /coordinate's wait and wait_leg
#   missing-signal     /coordinate's wait or wait_leg row has no event item
#                      carrying the watcher wait-watch, the one waking
#                      mechanism a shirabe template starts
#   unsignalled-event  a marked row's list holds an event item with no
#                      signal: nothing could tell when a described event
#                      happened, and koto refuses such an item
#   missing-comment    a row listed as terminal names a state whose block in
#                      the template source lacks the line
#                      `# no wait: terminal (references/template-waits.md)`
#   marker-mismatch    a marked state's compiled wait differs from its row
#   unexpected-marker  a state whose row isn't marked carries a wait
#   not-terminal       a row listed as terminal names a state that isn't
#   undocumented       a listed row has no row in the document's table
#   not-listed         a row of the document's table names a state that no
#                      listed row of the TSV does
#   reason-mismatch    a listed row's reason differs from its table row's
# A row that breaks the next-instruction or signal rule isn't compared with
# its compiled wait or checked against its agent_option as well, so one
# wrong row is one finding.
#
# The document is references/template-waits.md. Its table of the states that
# can't carry a marker starts at the line
#   | Template | State | Waits on | Reason |
# and runs to the first line that doesn't start with `|`; each row gives the
# template's path, the state in backticks, what the run waits on, and the
# reason. The check holds that table to the TSV's listed rows.
#
# Usage: scripts/check-template-waits.sh [--root <dir>]
#
# --root is the tree to check (default: the repository this script is in).
# The TSV, the document and every template path are read under it, so a test
# can run the check on a mutated copy.
#
# Exit codes:
#   0  every state agrees with its row
#   1  a rule fails (one line per finding on stderr)
#   2  the check couldn't decide: no koto or jq, a template that doesn't
#      compile, a TSV that can't be read or has the wrong header, or a
#      document that can't be read or has no table under its header
#   64 usage
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -uo pipefail

PROG=check-template-waits
die2() { echo "$PROG: $*" >&2; exit 2; }

ROOT=$(cd "$(dirname "$0")/.." && pwd)
while [ $# -gt 0 ]; do
    case "$1" in
        --root)
            [ $# -ge 2 ] || { echo "usage: $0 [--root <dir>]" >&2; exit 64; }
            ROOT=$2; shift 2 ;;
        *) echo "usage: $0 [--root <dir>]" >&2; exit 64 ;;
    esac
done

TSV="$ROOT/references/template-waits.tsv"
HEADER=$(printf 'template\tstate\tcategory\twait_json\treason\tagent_option')
DOC="$ROOT/references/template-waits.md"
DOC_HEADER='| Template | State | Waits on | Reason |'

command -v jq >/dev/null 2>&1 || die2 "jq is not on PATH"
command -v koto >/dev/null 2>&1 || die2 "koto is not on PATH; the check compiles the templates with it"
[ -r "$TSV" ] || die2 "cannot read $TSV"
[ "$(head -1 "$TSV")" = "$HEADER" ] || die2 "$TSV does not start with the header line"
[ -r "$DOC" ] || die2 "cannot read $DOC"

T=$(mktemp -d "${TMPDIR:-/tmp}/check-template-waits.XXXXXX") || die2 "mktemp failed"
trap 'rm -rf "$T"' EXIT

# The rows as JSON objects, one per line.
tail -n +2 "$TSV" | jq -R -c '
    select(length > 0)
    | split("\t")
    | {t: .[0], s: (.[1] // ""), cat: (.[2] // ""), json: (.[3] // ""),
       reason: (.[4] // ""), opt: (.[5] // ""), fields: length}
' >"$T/rows.jsonl" || die2 "cannot parse the rows of $TSV"
if [ "$(jq -s '[.[] | select(.fields != 6)] | length' "$T/rows.jsonl")" != 0 ]; then
    die2 "$TSV has a row without exactly six tab-separated fields"
fi

# The document's table rows as JSON objects, one per line. awk exits 3 when
# no line is the table's header.
awk -v h="$DOC_HEADER" '
    function trim(x) { gsub(/^[ \t]+|[ \t]+$/, "", x); return x }
    { line = $0; sub(/[ \t\r]+$/, "", line) }
    !tbl && line == h { tbl = 1; found = 1; next }
    tbl && line !~ /^\|/ { exit }
    tbl {
        if (line ~ /^\|[ :|-]+\|$/) next
        n = split(line, f, "|")
        s = trim(f[3]); gsub(/`/, "", s)
        printf "%s\t%s\t%s\n", trim(f[2]), s, trim(f[5])
    }
    END { if (!found) exit 3 }
' "$DOC" >"$T/doc.tsv"
case $? in
    0) ;;
    3) die2 "$DOC has no table under the header $DOC_HEADER" ;;
    *) die2 "cannot read the table in $DOC" ;;
esac
jq -R -c 'split("\t") | {t: .[0], s: .[1], reason: .[2]}' "$T/doc.tsv" >"$T/doc.jsonl" \
    || die2 "cannot parse the table in $DOC"

# Every koto template in the tree, as a path relative to the root.
(cd "$ROOT" && find . -type f -path '*/koto-templates/*' -name '*.md' ! -name '*.mermaid.md' \
    -not -path './.git/*' -not -path './target/*') >"$T/found.txt" \
    || die2 "cannot list the koto templates under $ROOT"
sed 's|^\./||' "$T/found.txt" | jq -R -c . >"$T/found.jsonl" || die2 "cannot list the koto templates under $ROOT"

# Every template the TSV names, compiled; its states as JSON objects. The
# states whose block in the template source carries the terminal comment, one
# JSON object each.
: >"$T/states.jsonl"
: >"$T/comments.jsonl"
for tpl in $(jq -r '.t' "$T/rows.jsonl" | sort -u); do
    [ -r "$ROOT/$tpl" ] || die2 "cannot read the template $tpl"
    awk -v t="$tpl" '
        NR == 1 && $0 == "---" { fm = 1; next }
        fm && $0 == "---" { exit }
        fm && $0 == "states:" { st = 1; next }
        st && /^[^ #]/ { st = 0; cur = "" }
        st && /^  [A-Za-z0-9_]+:[ \t]*$/ { cur = $0; sub(/^  /, "", cur); sub(/:[ \t]*$/, "", cur); next }
        st && cur != "" && /^[ \t]+# no wait: terminal \(references\/template-waits\.md\)[ \t]*$/ {
            printf "%s\t%s\n", t, cur
        }
    ' "$ROOT/$tpl" | jq -R -c 'split("\t") | {t: .[0], s: .[1]}' >>"$T/comments.jsonl" \
        || die2 "cannot read the comments of $tpl"
    compiled=$(cd "$ROOT" && koto template compile "$tpl" 2>"$T/compile.err") \
        || die2 "$tpl does not compile: $(tail -1 "$T/compile.err")"
    [ -r "$compiled" ] || die2 "koto template compile printed no readable path for $tpl"
    jq -c --arg t "$tpl" '
        .states | to_entries[]
        | {t: $t, s: .key, wait: (.value.wait // null), terminal: (.value.terminal // false)}
    ' "$compiled" >>"$T/states.jsonl" || die2 "cannot read the compiled states of $tpl"
done

jq -n -r --slurpfile rows "$T/rows.jsonl" --slurpfile states "$T/states.jsonl" \
    --slurpfile doc "$T/doc.jsonl" --slurpfile found "$T/found.jsonl" \
    --slurpfile comments "$T/comments.jsonl" '
    def find($rule; $t; $s): "\($rule)\t\($t)\t\($s)";
    def coordinate: "skills/coordinate/koto-templates/coordinate.md";
    def wait_watch: {kind: "watcher", name: "wait-watch"};
    def watched($t; $s): $t == coordinate and ($s == "wait" or $s == "wait_leg");
    def allowed_signal($t; $s; $sig): $sig == wait_watch and watched($t; $s);

    ($rows | map(.t) | unique) as $templates
    | ($rows | group_by([.t, .s])) as $groups
    # duplicates
    | ($groups[] | select(length > 1) | .[0] | find("duplicate-row"; .t; .s)),
    # templates in the tree that no row names
    ( ($found | unique) - $templates | .[] | find("no-rows"; .; "-") ),
    # coverage, per template
    ( $templates[] as $t
      | ([$states[] | select(.t == $t) | .s]) as $cs
      | ([$rows[] | select(.t == $t) | .s] | unique) as $rs
      | ($cs - $rs) as $un
      | ($rs - $cs) as $stale
      | if ($un | length) == 1 and ($stale | length) == 1 then
            find("renamed"; $t; $un[0])
        else
            ($un[] | find("unclassified"; $t; .)),
            ($stale[] | find("unknown-state"; $t; .))
        end ),
    # each classified state, by its first row
    ( $groups[] | .[0] as $r
      | ([$states[] | select(.t == $r.t and .s == $r.s)] | first) as $c
      | select($c != null)
      | (if $r.cat == "marked" then ($r.json | try fromjson catch "\u0000bad")
         else null end) as $w
      | (($w | type) == "array") as $list
      | ($list and ([$w[] | select(.kind == "next-instruction")] | length) > 0
         and ($w != [{kind: "next-instruction"}] or ($r.opt | IN("3", "4")))) as $ni_broken
      | ($list and ([$w[] | select(has("signal")) | .signal
                     | select(allowed_signal($r.t; $r.s; .) | not)] | length) > 0) as $sig_broken
      | if ($r.cat | IN("marked", "listed", "not-waiting") | not) then
            find("bad-category"; $r.t; $r.s)
        else
            ( if $r.cat == "listed" then
                  (if ($r.reason | IN("terminal", "never-ticked")) then empty
                   else find("bad-reason"; $r.t; $r.s) end),
                  (if $r.reason == "terminal" and ($c.terminal != true)
                   then find("not-terminal"; $r.t; $r.s)
                   elif $r.reason == "terminal"
                        and ([$comments[] | select(.t == $r.t and .s == $r.s)] | length) == 0
                   then find("missing-comment"; $r.t; $r.s)
                   else empty end)
              elif $r.reason != "" then find("bad-reason"; $r.t; $r.s)
              else empty end ),
            ( if ($r.opt | IN("", "3", "4") | not) then find("bad-option"; $r.t; $r.s)
              elif $ni_broken or $sig_broken then empty
              elif $r.opt == "3"
                   and ($list and ([$w[] | select(.kind == "event")] | length) > 0 | not)
              then find("option-mismatch"; $r.t; $r.s)
              elif $r.opt == "4" and $r.cat != "listed"
              then find("option-mismatch"; $r.t; $r.s)
              else empty end ),
            ( if $r.cat == "marked" then
                  if $list | not then find("bad-json"; $r.t; $r.s)
                  elif $ni_broken then find("next-instruction"; $r.t; $r.s)
                  elif $sig_broken then find("signal"; $r.t; $r.s)
                  elif watched($r.t; $r.s)
                       and ([$w[] | select(.kind == "event" and .signal == wait_watch)] | length) == 0
                  then find("missing-signal"; $r.t; $r.s)
                  elif ([$w[] | select(.kind == "event" and (has("signal") | not))] | length) > 0
                  then find("unsignalled-event"; $r.t; $r.s)
                  elif $w != $c.wait then find("marker-mismatch"; $r.t; $r.s)
                  else empty end
              elif $r.json != "" then find("bad-json"; $r.t; $r.s)
              elif watched($r.t; $r.s) then find("missing-signal"; $r.t; $r.s)
              elif $c.wait != null then find("unexpected-marker"; $r.t; $r.s)
              else empty end )
        end ),
    # the table in the document against the listed rows
    ( ([$rows[] | select(.cat == "listed")]) as $listed
      | ( $listed[] as $r
          | ([$doc[] | select(.t == $r.t and .s == $r.s)] | first) as $d
          | if $d == null then find("undocumented"; $r.t; $r.s)
            elif $d.reason != $r.reason then find("reason-mismatch"; $r.t; $r.s)
            else empty end ),
        ( $doc[] as $d
          | select([$listed[] | select(.t == $d.t and .s == $d.s)] | length == 0)
          | find("not-listed"; $d.t; $d.s) ) )
' >"$T/findings.tsv" || die2 "the comparison failed"

if [ -s "$T/findings.tsv" ]; then
    while IFS="	" read -r rule tpl state; do
        echo "$PROG: $rule: $tpl $state" >&2
    done <"$T/findings.tsv"
    exit 1
fi
exit 0
