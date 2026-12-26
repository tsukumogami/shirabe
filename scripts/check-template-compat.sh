#!/usr/bin/env bash
# check-template-compat.sh -- keep a koto template's compat table honest.
#
# A coordinate run is resumed or imported by another plugin version, or from
# another plugin root, when the compat table shipped beside its template
# (`<template>.compat.json`, e.g. coordinate.compat.json) lists the structure
# of the template the run was compiled from at the table's compat number
# (coord-log.sh provenance). That is only safe while the number moves whenever
# what a run does changes, and this check is what makes it move:
#
#   - the template's structure, its fingerprint, is listed in `fingerprints`
#     at `compat`. The fingerprint is the sha256 of the compiled template run
#     through template-fingerprint.jq (beside the skill's scripts): the
#     initial state, the variables and every state's accepts, gates, actions
#     and transitions, with every description, directive and details text and
#     a variable's `rebind` flag left out, since none of them changes what a
#     run does. It doesn't depend on the bytes koto writes, so the table holds
#     across koto versions;
#   - `gate_scripts` covers every script the template's gates and
#     actions invoke and everything those scripts source or run through
#     `$HERE`, so a script whose meaning may have changed without the template
#     changing (a gate's exit 1 meaning something new) can't land unnoticed.
#     It is written either as one digest over all of them or as a list with
#     each script's own checksum (below);
#   - against the base branch's table (--base-table), compat never goes down,
#     and a structure the base doesn't list comes with a compat number above
#     the base's.
#
# Recording a new `gate_scripts` value at the same compat number is the
# author's statement that the scripts' change keeps their meaning. A run is
# told apart by its structure alone, so raising `compat` over a structure the
# base already lists would admit the base's runs just the same, and is
# refused (`raise-needs-structure`): a script change that alters what a run
# does changes how the template invokes it too (a new flag, a new script
# name), and that new structure is listed at the raised number.
#
# The two forms of `gate_scripts`:
#
#   - a string is the digest, one sha256 over the whole set;
#   - an object is the list: one entry per script, keyed by the path --list
#     prints for it, holding an array with that script's sha256 and nothing
#     else. Two changes to different scripts then touch different lines, and
#     the three lines --print-list gives each entry keep a merge from seeing
#     two neighbouring ones as one conflict.
#
# The list has to name exactly the scripts --list prints. A list that isn't
# well formed can't be decided, and neither can a file that gives gate_scripts
# twice with a list among them, or one script twice: jq keeps only the last of
# two equal names, so a badly resolved merge would go by unseen. A table and
# its base table may each use either form.
#
# Usage:
#   check-template-compat.sh --template T [--base-table F] [--compiled J]
#   check-template-compat.sh --template T --print [--compiled J]
#   check-template-compat.sh --template T --print-list [--compiled J]
#   check-template-compat.sh --template T --list [--compiled J]
#
# --compiled is the compiled template JSON (koto template compile's output);
# without it the template is compiled with koto. --print prints the computed
# {"fingerprint","gate_scripts"} for an author to record, with the digest.
# --print-list prints the same two with the list, laid out as in the table, so
# its gate_scripts lines can be pasted there. --list prints the files
# gate_scripts covers, one per line, as paths relative to the scripts
# directory beside the template's skill, so another check can read the same
# set gate_scripts records without computing it a second way.
#
# Exit 0 the table holds; 1 a rule fails (one `check-template-compat: <rule>:`
# line per failure on stderr); 2 the check couldn't decide (no koto, an
# unreadable template, table or base table); 64 usage.
set -uo pipefail

PROG=check-template-compat
usage() { sed -n '/^# Usage:/,/^# Exit/p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 64; }
die2() { echo "$PROG: $*" >&2; exit 2; }

TEMPLATE= BASE= COMPILED= PRINT=0 PRINT_LIST=0 LIST_ONLY=0
while [ $# -gt 0 ]; do
    case "$1" in
        --template) [ $# -ge 2 ] || usage; TEMPLATE=$2; shift 2 ;;
        --base-table) [ $# -ge 2 ] || usage; BASE=$2; shift 2 ;;
        --compiled) [ $# -ge 2 ] || usage; COMPILED=$2; shift 2 ;;
        --print) PRINT=1; shift ;;
        --print-list) PRINT_LIST=1; shift ;;
        --list) LIST_ONLY=1; shift ;;
        *) usage ;;
    esac
done
[ -n "$TEMPLATE" ] || usage
[ -r "$TEMPLATE" ] || die2 "can't read $TEMPLATE"

sha256() {
    if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -d' ' -f1
    else shasum -a 256 | cut -d' ' -f1; fi
}

SCRIPTS_DIR=$(cd "$(dirname "$TEMPLATE")/../scripts" 2>/dev/null && pwd) || die2 "no scripts directory beside $TEMPLATE"
FP_PROGRAM=$SCRIPTS_DIR/template-fingerprint.jq
[ -r "$FP_PROGRAM" ] || die2 "no template-fingerprint.jq in $SCRIPTS_DIR"

if [ -z "$COMPILED" ]; then
    command -v "${KOTO_BIN:-koto}" >/dev/null 2>&1 || die2 "koto isn't installed, so $TEMPLATE can't be compiled"
    COMPILED=$("${KOTO_BIN:-koto}" template compile "$TEMPLATE" </dev/null) || die2 "$TEMPLATE doesn't compile"
fi
[ -r "$COMPILED" ] || die2 "can't read the compiled template $COMPILED"

STRUCTURE=$(jq -S -c -f "$FP_PROGRAM" "$COMPILED") || die2 "can't read the compiled template $COMPILED"
# The fingerprint comes from the same script coord-log.sh hashes a run's copy
# with, so the table CI records is the one a resume compares against.
FINGERPRINT=$(bash "$SCRIPTS_DIR/template-fingerprint.sh" "$COMPILED") || die2 "can't fingerprint the compiled template $COMPILED"

# The scripts the structure invokes by name, then everything they reach
# through $HERE, until nothing new turns up. A path is kept relative to the
# scripts directory beside the template's skill.
LIST=$(printf '%s' "$STRUCTURE" | jq -r '[.. | strings | scan("/scripts/([A-Za-z0-9_][A-Za-z0-9_./-]*\\.sh)") | .[0]] | unique | .[]')
NL='
'
SEEN=
while [ -n "$LIST" ]; do
    NEXT=
    while IFS= read -r rel; do
        [ -n "$rel" ] || continue
        # A membership test with no pipe: `printf | grep -q` under pipefail can
        # read a match as a miss when grep stops first and printf takes SIGPIPE.
        case "$NL$SEEN$NL" in *"$NL$rel$NL"*) continue ;; esac
        [ -f "$SCRIPTS_DIR/$rel" ] || continue
        SEEN="$SEEN$NL$rel"
        NEXT=$(printf '%s\n%s' "$NEXT" "$(grep -oE '\$HERE/[A-Za-z0-9_][A-Za-z0-9_./-]*\.(sh|jq|tsv)' "$SCRIPTS_DIR/$rel" | sed 's|^\$HERE/||' | sort -u)")
    done <<EOF
$LIST
EOF
    LIST=$NEXT
done
if [ "$LIST_ONLY" = 1 ]; then
    printf '%s\n' "$SEEN" | grep -v '^$' | LC_ALL=C sort
    exit 0
fi
checksums() { # one "<path> <sha256>" line per script, in --list's order
    printf '%s\n' "$SEEN" | grep -v '^$' | LC_ALL=C sort | while IFS= read -r rel; do
        printf '%s %s\n' "$rel" "$(sha256 < "$SCRIPTS_DIR/$rel")"
    done
}
script_list() { # the list form, as JSON; a path never holds a space
    checksums | jq -Rn 'reduce (inputs | split(" ")) as $e ({}; .[$e[0]] = [$e[1]])'
}

if [ "$PRINT_LIST" = 1 ]; then
    WANT=$(script_list) || die2 "can't build the list of scripts"
    jq -n --arg f "$FINGERPRINT" --argjson g "$WANT" '{fingerprint: $f, gate_scripts: $g}'
    exit 0
fi
GATE_SCRIPTS=$(checksums | sha256)

if [ "$PRINT" = 1 ]; then
    jq -nc --arg f "$FINGERPRINT" --arg g "$GATE_SCRIPTS" '{fingerprint: $f, gate_scripts: $g}'
    exit 0
fi

TABLE=${TEMPLATE%.md}.compat.json
[ -r "$TABLE" ] || die2 "no compat table at $TABLE"
# How a message shows a script's name: as it is, or quoted when it holds
# anything a path of ours doesn't.
NAME='def name: if . != "" and (test("[^A-Za-z0-9_./-]") | not) then . else tojson end;'
# LIST_FAULTS reads a table with `jq --stream`, which shows every name in the
# file, a repeated one included, and prints what is wrong with a gate_scripts
# list on one line, or nothing. It says nothing about a file whose
# gate_scripts is only ever a string: WELL_FORMED judges that one alone.
LIST_FAULTS=$NAME'
    def sha: type == "string" and length == 64 and test("^[0-9a-f]{64}$");
    [inputs | select(.[0][0] == "gate_scripts")] as $events
    | [$events[] | select(length == 2)] as $values
    # Each gate_scripts in the file is one value of its own, or one event
    # that closes a list with entries.
    | ([$values[] | select(.[0] | length == 1)] | length) as $plain
    | ([$events[] | select(length == 1 and (.[0] | length == 2))] | length) as $closed
    | if any($values[]; (.[0] | length > 1) or (.[1] | type == "object" or type == "array")) | not then empty
      elif $plain + $closed > 1 then "gate_scripts is given \($plain + $closed) times; keep one, either the digest or the list"
      elif any($values[]; (.[0] | length == 1) and .[1] == {}) then "it is empty"
      elif any($values[]; (.[0] | length == 1) or (.[0][1] | type == "number"))
          then "it is an array, not an object with one entry per script"
      else [$values | group_by(.[0][1])[]
          | (.[0][0][1] | name) as $script
          | [.[][0]] as $paths
          | if ($paths | length != (unique | length)) or (($paths | length > 1) and any($paths[]; length == 2))
                then "\($script) is listed more than once"
            elif $paths[0] | length == 2 then
                if .[0][1] == [] then "\($script) has an empty array, with no checksum"
                else "\($script) has a plain value, not an array with its checksum" end
            elif any($paths[]; length != 3 or (.[2] | type != "number"))
                then "\($script) has something other than one checksum in an array"
            elif $paths | length > 1 then "\($script) has \($paths | length) values in its array, not one checksum"
            elif .[0][1] | sha | not then "the value of \($script) is not a sha256"
            else empty end] | if . == [] then empty else join("; ") end end'
# LIST_DIFFERENCES prints one line per kind of difference between a table's
# list and $want, naming every script of that kind.
LIST_DIFFERENCES=$NAME'
    def line($what; $scripts): if $scripts == [] then empty else "\($what): \($scripts | map(name) | join(", "))" end;
    .gate_scripts as $have
    | line("not in the list, but a gate or action of the template reaches it"; ($want | keys) - ($have | keys)),
      line("in the list, but no gate or action of the template reaches it"; ($have | keys) - ($want | keys)),
      line("changed since its checksum was recorded"; [$want | keys[] | select($have[.] != null and $have[.] != $want[.])])'
WELL_FORMED='type == "object"
    and (.compat | type == "number" and . >= 1 and . == floor)
    and (.gate_scripts | type == "object" or (type == "string" and test("^[0-9a-f]{64}$")))
    and (.fingerprints | type == "object" and length > 0
         and all(to_entries[]; (.key | test("^[0-9a-f]{64}$")) and (.value | type == "number" and . >= 1 and . == floor)))'
check_list() { # <table>: stops the check when its gate_scripts list is malformed
    local faults
    if ! faults=$(jq -nr --stream "$LIST_FAULTS" "$1" 2>/dev/null); then
        # What isn't JSON is refused by WELL_FORMED, next.
        jq empty "$1" >/dev/null 2>&1 && die2 "can't read the gate_scripts of $1"
        return 0
    fi
    [ -z "$faults" ] || die2 "the gate_scripts list in $1 is malformed: $faults"
}
check_list "$TABLE"
jq -e "$WELL_FORMED" "$TABLE" >/dev/null 2>&1 || die2 "$TABLE isn't a compat table (compat, fingerprints, gate_scripts)"

FAILS=0
fail() { echo "$PROG: $1: $2" >&2; FAILS=$((FAILS + 1)); }
COMPAT=$(jq -r '.compat' "$TABLE")
LISTED=$(jq -r --arg f "$FINGERPRINT" '.fingerprints[$f] // empty' "$TABLE")
[ "$LISTED" = "$COMPAT" ] \
    || fail fingerprint "the template's structure is $FINGERPRINT; list it in fingerprints at compat $COMPAT, raising compat first when a run's behaviour changed"
jq -e '.compat >= ([.fingerprints[]] | max)' "$TABLE" >/dev/null 2>&1 \
    || fail compat-below "a fingerprint is listed above compat $COMPAT"
if [ "$(jq -r '.gate_scripts | type' "$TABLE")" = object ]; then
    WANT=$(script_list) || die2 "can't build the list of scripts"
    DIFFERENCES=$(jq -r --argjson want "$WANT" "$LIST_DIFFERENCES" "$TABLE") || die2 "can't compare the gate_scripts list in $TABLE"
    while IFS= read -r difference; do
        [ -z "$difference" ] || fail gate-scripts "$difference; record what --print-list gives, and if what a script means to a run changed, change how the template invokes it and list that structure at a raised compat"
    done <<EOF
$DIFFERENCES
EOF
elif [ "$(jq -r '.gate_scripts' "$TABLE")" != "$GATE_SCRIPTS" ]; then
    fail gate-scripts "a script the template's gates or actions reach changed (digest $GATE_SCRIPTS); record the digest as gate_scripts, and if what the script means to a run changed, change how the template invokes it and list that structure at a raised compat"
fi

if [ -n "$BASE" ]; then
    [ -r "$BASE" ] || die2 "can't read the base table $BASE"
    check_list "$BASE"
    jq -e "$WELL_FORMED" "$BASE" >/dev/null 2>&1 || die2 "the base table $BASE isn't a compat table"
    BASE_COMPAT=$(jq -r '.compat' "$BASE")
    [ "$COMPAT" -ge "$BASE_COMPAT" ] || fail compat-down "compat went from $BASE_COMPAT down to $COMPAT"
    if [ -z "$(jq -r --arg f "$FINGERPRINT" '.fingerprints[$f] // empty' "$BASE")" ]; then
        [ "$COMPAT" -gt "$BASE_COMPAT" ] \
            || fail structure "the template's structure is one the base doesn't list, so a run compiled from the base can't be driven the same way; raise compat above $BASE_COMPAT"
    elif [ "$COMPAT" -gt "$BASE_COMPAT" ]; then
        fail raise-needs-structure "compat went from $BASE_COMPAT to $COMPAT over a structure the base already lists; runs are told apart by structure, so the base's runs would still be admitted. Change how the template invokes what changed (a new flag or script name) and list that structure at $COMPAT, or keep compat at $BASE_COMPAT"
    fi
    jq -e --slurpfile b "$BASE" '. as $t | all($b[0].fingerprints | to_entries[]; . as $e | $t.fingerprints[$e.key] == null or $t.fingerprints[$e.key] == $e.value)' "$TABLE" >/dev/null 2>&1 \
        || fail renumbered "a fingerprint the base lists changed its compat number; a structure keeps the number it shipped with"
fi
[ "$FAILS" -eq 0 ] || exit 1
echo "$PROG: $TABLE holds: structure $FINGERPRINT at compat $COMPAT"
