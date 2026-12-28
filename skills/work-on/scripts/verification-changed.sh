#!/usr/bin/env bash
# verification-changed.sh -- may a coverage unit whose definition the commit
# changes be settled by its own hosted job?
# Part of the work-on skill
#
# Sourced, not run: by verification-route.sh for vc_check, and by
# scripts/local-ci.sh and run-verification.sh for vc_list_blob and
# vc_list_json. The local runner takes a unit's definition from the default
# branch, so it never starts a unit the commit changes: its record says
# `definition_changed`, and
# run-verification.sh gives the unit the outcome definition-changed, which is
# neither a pass nor a failure. Such a unit has no result at this head but the
# hosted job's, which runs the commit's own definition. This library answers
# yes for two changes, never both in one commit:
#   - a unit's `paths` gained entries, which can't make the check easier to
#     pass;
#   - the command of the unit's suite list entry changed, and nothing else of
#     the check but, if at all, its `reason`. That can make the check easier to
#     pass: the green job ran the branch's own command, whatever it does. No
#     rule here tells a harmless command from another, so the pull request has
#     to show both commands (VC_UNITS' `changed`), and the reviewer who reads
#     them is the check.
# Anything it can't read or doesn't know is a no, and each no names the
# condition that wasn't met.
#
#   vc_check <root> <head> <merge-base> <local-ci record> <unit ids json>
#       0 when the hosted job may settle every one of the units, else 1 with
#       VC_CAUSES, one per line. Sets VC_UNITS to {<unit id>: {entry: <its
#       suite list entry>, jobs: [{workflow, job}], changed: <null, or for a
#       changed command {command: {old, new}} and, when it changed too,
#       reason: {old, new}, read from the default branch commit and from
#       <head> merged into it>}}, VC_LISTS to the suite
#       lists it compared (a JSON array of paths), VC_DEFAULT to the default
#       branch commit the record was made against, VC_BRANCH to that branch's
#       name and VC_TREE to the tree of <head> merged into the commit; the
#       pull request has to go into VC_BRANCH, and the caller holds that pair to its own diff
#       checks too, over every other closing path.
#
# The conditions:
#   1. The record is a local runner's, made at <head>, its drift check ran and
#      found the hosted workflows and the map agree, and the two maps it read
#      are the ones the commits hold now.
#   2. It names a changed definition for each unit, in the field `paths` alone
#      or in the field `suite list command` alone, and in the same one for all.
#   3. The verification map differs only in units' `paths`, and each such list
#      only gained entries: the old ones are all there, in their order, and
#      none of the new ones is an exclusion (`!`). For changed commands it
#      differs only in the `reason` of those units.
#   4. Each unit's `run` starts one entry of a suite list, by the runner's own
#      name. That list is a file on both sides, no symbolic link, and has the
#      same entries in the same order, each with the same events, flags and
#      command; its paths may only have gained globs, as in 3, and one that ran
#      on every change (`*`) still does. For changed
#      commands the units' own entries have another command, and everything
#      else in the list is the same, paths included.
#   5. A job the pull request starts runs the entry (ci-argv-jobs.sh), and
#      reports under its own id: no `name` that differs, no matrix. The
#      job's workflow is unchanged, and so are every workflow that calls it,
#      directly or through another, everything else under .github/ but the
#      other workflow files, and each local action its own steps use. Not
#      followed: a workflow the job's workflow calls, and an action outside
#      .github/ that one of those actions uses; the job's log still has to
#      show that the entry ran and passed. Every job that ran the entry on the
#      old side still does on the new one, whatever the entry's paths were
#      then: with one of two such jobs gone, the other would settle the unit
#      alone. Only jobs ci-argv-jobs.sh finds are compared, so one it can't
#      read (behind an `if` it doesn't know, say) can go unseen.
# 3, 4 and 5 are asked of two pairs: the merge-base and <head>, which is what
# the commit changes, and the default branch commit of the record and <head>
# merged into it, which is what the local runner and the hosted job compare.
#
# What is not asked here: that the job ran the entry. A green job can have
# skipped it, so verification-route.sh reads that in the job's log.
#
# Written for the bash 3.2 floor, without `set -e`. Every value reaches jq
# through --arg, --argjson or a file.

VC_DIR=${BASH_SOURCE[0]%/*}
[ "$VC_DIR" != "${BASH_SOURCE[0]}" ] || VC_DIR=.
VC_MAP_PATH=.claude/shirabe-extensions/verification-map.json
# The name local-ci.sh's record gives a changed suite list command.
VC_COMMAND_FIELD="suite list command"
VC_CAUSES=""
VC_UNITS="{}"
VC_LISTS="[]"
VC_DEFAULT=""
VC_BRANCH=""
VC_TREE=""
# The units whose command changed, a JSON array of ids: all of the units asked
# about, or none.
VC_COMMANDS="[]"

vc_cause() {
    VC_CAUSES="$VC_CAUSES${VC_CAUSES:+
}$1"
}

# vc_causes <text>: one cause per non-empty line.
vc_causes() {
    local c
    while IFS= read -r c; do
        [ -z "$c" ] || vc_cause "$c"
    done <<EOF
$1
EOF
}

# VC_GAINED_JQ: `gained($old; $new)` is null when the list <new> only gained
# entries over <old>, else what it did.
# shellcheck disable=SC2016 # a jq program
VC_GAINED_JQ='
def gained($old; $new):
    if $old == $new then null
    elif ($old | type) != "array" or ($new | type) != "array" then "a list was added or taken away"
    elif any($old[], $new[]; type != "string") then "the list holds something that is no text"
    elif $old == ["*"] then "it ran on every change and no longer does"
    elif ($old - $new | length) > 0 then "it lost \($old - $new | join(", "))"
    elif (reduce $new[] as $e (0; if . < ($old | length) and $old[.] == $e then . + 1 else . end)) < ($old | length)
    then "its entries changed order"
    else ([$new[] | select(startswith("!")) | . as $e | select($old | index([$e]) == null)]) as $not
        | if ($not | length) > 0 then "it gained the exclusion \($not | join(", "))" else null end
    end;'

# vc_blob <root> <commit or tree> <path>: the path's blob id, empty when it
# isn't a file there; 1 when git can't say.
vc_blob() {
    local e
    e=$(git -C "$1" ls-tree "$2" -- "$3") || return 1
    case "$e" in
        "100644 blob "*|"100755 blob "*) e=${e#* blob }; printf '%s\n' "${e%%	*}" ;;
    esac
}

# vc_list_blob <commit> <path> <git command...>: the id of the file the suite
# runner opens at that path of the commit, symbolic links followed as it
# follows them; empty when git finds nothing there, which it also says of a
# path inside a submodule; 1 when a link leads out of the commit or to nothing,
# it is no file, or git names no file by such a path though the runner may open
# one (an absolute path, or one with an empty, `.` or `..` part).
vc_list_blob() {
    local ref="$1:$2" e
    case "/$2/" in *//*|*/./*|*/../*) return 1 ;; esac
    shift 2
    e=$(printf '%s\n' "$ref" | "$@" cat-file --batch-check='%(objectname) %(objecttype)' --follow-symlinks 2>/dev/null) || return 1
    case "$e" in
        "$ref missing") ;;
        # A link out of the commit is answered with its target, on more lines.
        *[!0-9a-f]*" blob"|" blob") return 1 ;;
        *" blob") printf '%s\n' "${e% blob}" ;;
        *) return 1 ;;
    esac
}

# vc_list_json <file>: the suite list as a JSON array of {name, events, paths,
# flags, command}, read by the hosted runner's own reader.
vc_list_json() (
    # shellcheck source=../../../scripts/lib/suite-run.sh
    . "$VC_DIR/../../../scripts/lib/suite-run.sh" || exit 1
    SR_COUNT=0
    suite_run_load_list "$1" || exit 1
    i=0
    while [ "$i" -lt "$SR_COUNT" ]; do
        jq -cn --arg n "${SR_NAME[$i]}" --arg e "${SR_EVENTS[$i]}" --arg p "${SR_PATHS[$i]}" \
            --arg f "${SR_FLAGS[$i]}" --arg c "${SR_CMD[$i]}" \
            '{name: $n, events: $e, paths: ($p | split(",") | map(gsub("^\\s+|\\s+$"; ""))), flags: $f, command: $c}' || exit 1
        i=$((i + 1))
    done | jq -cs .
    s=("${PIPESTATUS[@]}")
    [ "${s[0]}" = 0 ] && [ "${s[1]}" = 0 ]
)

# vc_maps <root> <old> <new> <where> <dir>: condition 3 for one pair.
vc_maps() {
    local out
    if ! git -C "$1" show "$2:$VC_MAP_PATH" > "$5/old.json" || ! git -C "$1" show "$3:$VC_MAP_PATH" > "$5/new.json" \
        || ! out=$(jq -rn --slurpfile o "$5/old.json" --slurpfile n "$5/new.json" --arg where "$4" \
            --argjson commands "$VC_COMMANDS" "$VC_GAINED_JQ"'
            def rest: if $commands == [] then del(.coverage[]?.paths)
                      else .coverage |= map(if .id as $i | $commands | index([$i]) then del(.reason) else . end) end;
            if ($o | length) != 1 or ($n | length) != 1 or ($o[0].coverage | type) != "array" or ($n[0].coverage | type) != "array"
            then error("not a map with coverage")
            elif ($o[0] | rest) != ($n[0] | rest)
            then "the verification map changed \($where) in more than "
                 + (if $commands == [] then "the paths of its units" else "the reason of the units whose suite list command changed" end)
            else range($o[0].coverage | length) as $i
                | $o[0].coverage[$i] as $a | $n[0].coverage[$i] as $b
                | gained($a.paths; $b.paths) | select(. != null)
                | "the paths of unit \($a.id) in the verification map did not only gain entries \($where): \(.)"
            end'); then
        vc_cause "the verification map could not be compared $4"
        return 0
    fi
    vc_causes "$out"
}

# vc_lists <root> <old> <new> <where> <dir> <list> <targets json>: condition 4
# for one pair. Adds the list's commands on both sides to <dir>/commands.jsonl.
# Only a file is read: git gives a link's target path for its text, and a path
# can read as a list with other commands than the file the runner opens.
vc_lists() {
    local out old new
    old=$(vc_blob "$1" "$2" "$6") && new=$(vc_blob "$1" "$3" "$6") || old=""
    if [ -z "$old" ] || [ -z "$new" ]; then
        vc_cause "the suite list $6 is a symbolic link or no file on one of the two sides compared $4"
        return 0
    fi
    if ! git -C "$1" cat-file blob "$old" > "$5/old.list" || ! git -C "$1" cat-file blob "$new" > "$5/new.list" \
        || ! vc_list_json "$5/old.list" > "$5/old.json" || ! vc_list_json "$5/new.list" > "$5/new.json" \
        || ! jq -cn --slurpfile o "$5/old.json" --slurpfile n "$5/new.json" --arg where "$4" --arg list "$6" '
            def by_name: map({key: .name, value: .command}) | from_entries;
            {where: $where, list: $list, old: ($o[0] | by_name), new: ($n[0] | by_name)}' >> "$5/commands.jsonl" \
        || ! out=$(jq -rn --slurpfile o "$5/old.json" --slurpfile n "$5/new.json" --arg where "$4" --arg list "$6" \
            --argjson commands "$VC_COMMANDS" --argjson targets "$7" "$VC_GAINED_JQ"'
            [$targets[] | select(.key as $k | $commands | index([$k])) | .argvs[0] | select(.[2] == $list) | .[4]] as $free |
            $o[0] as $a | $n[0] as $b
            | if ($a | map(.name)) != ($b | map(.name))
              then "the entries of \($list) are not the same ones in the same order \($where)"
              else range($a | length) as $i
                  | (["events", "flags", "command"][] as $f | select($a[$i][$f] != $b[$i][$f])
                     | select(($f == "command" and ($free | index([$a[$i].name]) != null)) | not)
                     | "entry \($a[$i].name) of \($list) changed its \($f) \($where)"),
                    (select($commands != [] and $a[$i].paths != $b[$i].paths)
                     | "entry \($a[$i].name) of \($list) changed its paths \($where), beside a changed command"),
                    (select($commands == []) | gained($a[$i].paths; $b[$i].paths) | select(. != null)
                     | "the paths of entry \($a[$i].name) of \($list) did not only gain globs \($where): \(.)")
              end'); then
        vc_cause "the suite list $6 could not be compared $4"
        return 0
    fi
    vc_causes "$out"
}

# vc_workflows <root> <old> <new> <where> <dir> <workflows json> <actions json>:
# condition 5's files for one pair: <workflows json> the jobs' workflows,
# <actions json> the local action directories they use.
vc_workflows() {
    local root=$1 dir=$5 changed names side f out
    if ! changed=$(git -C "$root" diff --name-only --no-renames -z "$2" "$3" \
            | jq -Rsc 'split("\u0000") | map(select(length > 0))'
            s=("${PIPESTATUS[@]}"); [ "${s[0]}" = 0 ] && [ "${s[1]}" = 0 ]); then
        vc_cause "the changed paths could not be read $4"
        return 0
    fi
    # Every workflow of both sides with its text: a caller has a `uses:` of
    # the job's file, or of a workflow that calls it. Both sides, so a caller
    # this commit adds or removes is seen.
    # In a file: together they are past what one argument can hold.
    : > "$dir/texts.jsonl" || { vc_cause "could not write a temporary file"; return 0; }
    for side in "$2" "$3"; do
        names=$(git -C "$root" ls-tree --name-only "$side" -- .github/workflows/) \
            || { vc_cause "the workflows could not be listed $4"; return 0; }
        while IFS= read -r f; do
            [ -n "$f" ] || continue
            git -C "$root" show "$side:$f" > "$dir/text" \
                && jq -cn --arg f "$f" --rawfile t "$dir/text" '{f: $f, t: $t}' >> "$dir/texts.jsonl" \
                || { vc_cause "the workflow $f could not be read $4"; return 0; }
        done <<EOF
$names
EOF
    done
    printf '%s\n' "$changed" > "$dir/changed.json"
    out=$(jq -rn --slurpfile ch "$dir/changed.json" --slurpfile all "$dir/texts.jsonl" --argjson wfs "$6" \
        --argjson acts "$7" --arg where "$4" '
        $ch[0] as $changed |
        # A `uses:` of the workflow file, on a line that is no comment.
        def called_by($text): (split("/") | last | gsub("(?<c>[^A-Za-z0-9_-])"; "[\(.c)]")) as $re
            | $text | test("(^|\\n)[^#\\n]*uses[^#\\n]*[.]github/workflows/\($re)([^A-Za-z0-9._-]|$)");
        def closure: . as $in
            | ($in + [$all[] | select(.t as $t | any($in[]; called_by($t))) | .f] | unique) as $more
            | if $more == ($in | unique) then $more else ($more | closure) end;
        ($wfs | closure) as $closed
        | $changed[] as $p
        | if ($closed | index([$p])) then "\($p) changed \($where), and it is the workflow of the hosted job or one that calls it"
          elif ($p | startswith(".github/")) and ($p | startswith(".github/workflows/") | not)
               or any($acts[]; . as $d | $p == $d or ($p | startswith($d + "/")))
          then "\($p) changed \($where), and the hosted job may run it"
          else empty end') \
        || { vc_cause "the workflows could not be compared $4"; return 0; }
    vc_causes "$out"
}

# vc_record <head> <record> <ids json>: conditions 1 and 2, less the maps'
# blobs, and sets VC_COMMANDS. 1 when the rest can't be asked without them.
vc_record() {
    local out
    VC_COMMANDS="[]"
    if [ ! -f "$2" ] || ! out=$(jq -r --arg head "$1" --argjson ids "$3" --arg command "$VC_COMMAND_FIELD" '
            if .schema != "shirabe-local-ci-record/v1" or (.units | type) != "array" then error("no record") else . end
            | (if .commit != $head then "the local runner'"'"'s record is for commit \(.commit), not \($head)" else empty end),
              (if .drift_check.outcome == "agree" then empty
               elif .drift_check.outcome == "findings" then "the drift check found the hosted workflows and the map disagree"
               elif (.drift_check.outcome | type) != "string" then "the local runner'"'"'s record does not say how the drift check ended"
               else "the drift check did not find that the hosted workflows and the map agree: it ended \(.drift_check.outcome)" end),
              (if ([.default_commit, .maps.default_branch, .maps.merge_commit] | all(type == "string" and test("^[0-9a-f]{40,64}$")))
                  and (.default_branch | type) == "string" and .default_branch != ""
               then empty else "the local runner'"'"'s record does not name the default branch commit and the maps it compared" end),
              ($ids[] as $id
               | [.units[] | select(.id == $id) | .definition_changed | select(. != null)] as $c
               | if ($c | length) == 0 or any($c[]; type != "array" or length == 0)
                 then "the local runner'"'"'s record names no changed definition for unit \($id)"
                 else ([$c[][] | .field // "an unnamed field"] | unique) as $f
                      | if $f == ([$command, "paths"] | unique)
                        then "the commit changes both the \($command) and the paths of unit \($id), and the hosted job can settle only one of the two in one pull request: split them"
                        else ($f - ["paths", $command])[]
                          | if . == "coverage entry" then "the commit removes unit \($id)"
                            else "the commit changes \(.) of unit \($id), and the hosted job can settle only paths that gained entries, or a \($command) that changed alone" end
                        end
                 end)' "$2"); then
        vc_cause "the local runner's record could not be read"
        return 1
    fi
    vc_causes "$out"
    [ -z "$out" ] || return 1
    # Each unit has one changed field now, of the two that can be settled.
    if ! VC_COMMANDS=$(jq -c --argjson ids "$3" --arg command "$VC_COMMAND_FIELD" '
            [.units[] | select(.definition_changed != null and any(.definition_changed[]; .field == $command)) | .id]
            | unique | map(select(. as $i | $ids | index([$i])))' "$2"); then
        VC_COMMANDS="[]"
        vc_cause "the local runner's record could not be read"
        return 1
    fi
    if [ "$VC_COMMANDS" != "[]" ] && ! jq -en --argjson a "$VC_COMMANDS" --argjson b "$3" '($a | unique) == ($b | unique)' >/dev/null; then
        vc_cause "the commit changes the $VC_COMMAND_FIELD of $(jq -r 'join(", ")' <<<"$VC_COMMANDS") and the paths of another unit, and the hosted job can settle only one of the two in one pull request: split them"
        return 1
    fi
}

# vc_check: see the header.
vc_check() {
    local root=$1 head=$2 mb=$3 rec=$4 ids=$5 dir rc=0
    VC_CAUSES=""; VC_UNITS="{}"; VC_LISTS="[]"; VC_DEFAULT=""; VC_BRANCH=""; VC_TREE=""
    vc_record "$head" "$rec" "$ids" || return 1
    dir=$(mktemp -d "${TMPDIR:-/tmp}/verification-changed.XXXXXX") \
        || { vc_cause "could not create a temporary directory"; return 1; }
    vc_compare "$root" "$head" "$mb" "$rec" "$ids" "$dir" || rc=1
    rm -rf "$dir"
    [ "$rc" -eq 0 ] || VC_UNITS="{}"
    return "$rc"
}

# vc_entry_jobs <root> <ref> <dir> <targets json> <changed json>: prints the
# jobs that run each target at <ref>, as ciaj_jobs does, with every entry's
# paths read as `*`: a commit that adds paths may be the first to reach the
# entry, and its jobs before that count too.
vc_entry_jobs() {
    git -C "$1" show "$2:$VC_MAP_PATH" > "$3.map" \
        && ciaj_model "$1" "$2" "$3.map" "$3" >/dev/null \
        && jq '(.jobs[].list_units[]?.entry.paths) = "*"' "$3/model.json" > "$3/model.new" \
        && mv "$3/model.new" "$3/model.json" \
        && ciaj_jobs "$3" "$4" "$5" "$VC_BRANCH"
}

# vc_kept_jobs <root> <mb> <head> <dir> <targets json> <changed json>:
# condition 5's jobs for both pairs: none that ran an entry on the old side is
# gone. The four lookups run side by side: the gates and the --record action
# that ask this end at koto's 30 s.
vc_kept_jobs() {
    local out ref old where i=0 ok=1 pids=()
    for ref in "$2" "$3" "$VC_DEFAULT" "$VC_TREE"; do
        vc_entry_jobs "$1" "$ref" "$4/side$i" "$5" "$6" > "$4/side$i.jobs" &
        pids[$i]=$!
        i=$((i + 1))
    done
    for i in 0 1 2 3; do wait "${pids[$i]}" || ok=0; done
    while read -r old where; do
        if [ "$ok" -eq 0 ] \
            || ! out=$(jq -rn --slurpfile was "$4/side$old.jobs" --slurpfile now "$4/side$((old + 1)).jobs" --arg where "$where" '
                $was[0][] | . as $w | ([$now[0][] | select(.key == $w.key) | .jobs[]]) as $n
                | $w.jobs[] | select(. as $j | $n | index([$j]) | not)
                | "the hosted job \(.job) of \(.workflow), which ran the entry of unit \($w.key), is gone \($where)"'); then
            vc_cause "the hosted jobs that ran the changed units could not be compared $where"
            continue
        fi
        vc_causes "$out"
    done <<EOF
0 since the merge-base
2 against the default branch
EOF
}

# vc_compare <root> <head> <mb> <record> <ids json> <dir>: the rest of
# vc_check, with a scratch directory of its own.
vc_compare() {
    local root=$1 head=$2 mb=$3 rec=$4 ids=$5 dir=$6 old new where lists list targets jobs changed wfs acts edited bad units shown
    VC_DEFAULT=$(jq -r .default_commit "$rec")
    VC_BRANCH=$(jq -r .default_branch "$rec")
    if ! git -C "$root" cat-file -e "$VC_DEFAULT^{commit}"; then
        vc_cause "the default branch commit $VC_DEFAULT the local runner compared with is not in this repository; fetch it"
        return 1
    fi
    if ! VC_TREE=$(git -C "$root" merge-tree --write-tree "$VC_DEFAULT" "$head") \
        || ! grep -Eq '^[0-9a-f]{40,64}$' <<<"$VC_TREE"; then
        VC_TREE=""
        vc_cause "$head could not be merged into the default branch commit $VC_DEFAULT (git 2.38 or later does it)"
        return 1
    fi
    old=$(vc_blob "$root" "$VC_DEFAULT" "$VC_MAP_PATH") && new=$(vc_blob "$root" "$VC_TREE" "$VC_MAP_PATH") || old=""
    if [ -z "$old" ] || [ "$old" != "$(jq -r .maps.default_branch "$rec")" ] || [ "$new" != "$(jq -r .maps.merge_commit "$rec")" ]; then
        vc_cause "the verification maps the local runner compared are not the ones the commits hold"
        return 1
    fi

    # The entries, from the merge-base's map: 3 holds each `run` to it.
    if ! git -C "$root" show "$mb:$VC_MAP_PATH" > "$dir/mb.json" \
        || ! targets=$(jq -c --argjson ids "$ids" '
            [$ids[] as $id | [.coverage[] | select(.id == $id)]
             | if length != 1 then {key: $id, argvs: []} else {key: $id, argvs: [.[0].run]} end]' "$dir/mb.json") \
        || ! bad=$(jq -r '.[] | select((.argvs[0] // []) as $r
                | ($r | length) == 5 and $r[0] == "scripts/run-suites.sh" and $r[1] == "--list" and $r[3] == "--only"
                  and all($r[2, 4]; type == "string" and test("^[A-Za-z0-9_][A-Za-z0-9._/@+-]*$"))
                  and ($r[2] | split("/") | any(. == ".." or . == "." or . == "") | not) | not)
            | "unit \(.key) at the merge-base does not run one entry of a suite list"' <<<"$targets"); then
        vc_cause "the changed units could not be read from the map at the merge-base $mb"
        return 1
    fi
    [ -z "$bad" ] || { vc_causes "$bad"; return 1; }
    VC_LISTS=$(jq -c '[.[].argvs[0][2]] | unique' <<<"$targets")
    lists=$(jq -r '.[]' <<<"$VC_LISTS")

    while read -r old new where; do
        vc_maps "$root" "$old" "$new" "$where" "$dir"
        while IFS= read -r list; do
            vc_lists "$root" "$old" "$new" "$where" "$dir" "$list" "$targets"
        done <<EOF
$lists
EOF
    done <<EOF
$mb $head since the merge-base
$VC_DEFAULT $VC_TREE against the default branch
EOF
    # Only now: the lookup reads the merged tree, and what is wrong above is
    # wrong whatever job there is.
    [ -z "$VC_CAUSES" ] || return 1
    # What the pull request has to show of a changed command: both versions,
    # from the two commits and never from what someone typed.
    shown="{}"
    if [ "$VC_COMMANDS" != "[]" ]; then
        if ! git -C "$root" show "$VC_DEFAULT:$VC_MAP_PATH" > "$dir/old.json" || ! git -C "$root" show "$VC_TREE:$VC_MAP_PATH" > "$dir/new.json" \
            || ! shown=$(jq -cn --slurpfile o "$dir/old.json" --slurpfile n "$dir/new.json" --slurpfile c "$dir/commands.jsonl" \
                --argjson targets "$targets" '
                def reason($id): first(.coverage[] | select(.id == $id) | .reason) // null;
                [$targets[] | .key as $k | .argvs[0] as $r
                 | first($c[] | select(.where == "against the default branch" and .list == $r[2])) as $l
                 | ($o[0] | reason($k)) as $a | ($n[0] | reason($k)) as $b
                 | {key: $k, value: ({command: {old: $l.old[$r[4]], new: $l.new[$r[4]]}}
                                     + (if $a == $b then {} else {reason: {old: $a, new: $b}} end))}] | from_entries'); then
            vc_cause "the changed commands could not be read"
            return 1
        fi
        bad=$(jq -r 'to_entries[] | select(.value.command | .old == .new or any(.[]; type != "string"))
            | "the suite lists do not hold two commands for unit \(.key), as the local runner'"'"'s record says"' <<<"$shown") \
            || { vc_cause "the changed commands could not be read"; return 1; }
        [ -z "$bad" ] || { vc_causes "$bad"; return 1; }
    fi

    # shellcheck source=ci-argv-jobs.sh
    . "$VC_DIR/ci-argv-jobs.sh" || { vc_cause "the job lookup (ci-argv-jobs.sh) could not be loaded"; return 1; }
    if ! changed=$(git -C "$root" diff --name-only --no-renames -z "$VC_DEFAULT" "$VC_TREE" \
            | jq -Rsc 'split("\u0000") | map(select(length > 0))'
            s=("${PIPESTATUS[@]}"); [ "${s[0]}" = 0 ] && [ "${s[1]}" = 0 ]) \
        || ! git -C "$root" show "$VC_TREE:$VC_MAP_PATH" > "$dir/map.json" \
        || ! ciaj_model "$root" "$VC_TREE" "$dir/map.json" "$dir/m" >/dev/null \
        || ! jobs=$(ciaj_jobs "$dir/m" "$targets" "$changed" "$VC_BRANCH"); then
        vc_cause "the hosted jobs of the changed units could not be looked up"
        return 1
    fi
    # The workflow comparison below needs a job to start from, so a workflow
    # edit that takes the unit's job out of the lookup is named here.
    edited=$(jq -r '[.[] | select(startswith(".github/workflows/"))][:5] | join(", ")' <<<"$changed") \
        || { vc_cause "the changed paths could not be read"; return 1; }
    bad=$(jq -r --arg edited "$edited" '
            .[] | select((.jobs | length) == 0 or (.missing | length) > 0)
            | "no job a pull request starts for this change runs unit \(.key), by the rules of ci-argv-jobs.sh"
              + (if $edited == "" then "" else "; the commit changes \($edited), which may be why" end)' <<<"$jobs") \
        || { vc_cause "the hosted jobs of the changed units could not be read"; return 1; }
    [ -z "$bad" ] || { vc_causes "$bad"; return 1; }
    if ! wfs=$(jq -c '[.[].jobs[].workflow | ltrimstr("./")] | unique' <<<"$jobs") \
        || ! acts=$(jq -cs --argjson wfs "$wfs" '
            [.[] | select((.workflow | ltrimstr("./")) as $w | $wfs | index([$w])) | .doc.jobs[]?.steps[]?.uses
             | strings | select(startswith("./")) | ltrimstr("./") | rtrimstr("/")] | unique' "$dir/m/wfs.jsonl"); then
        vc_cause "the workflows of the hosted jobs could not be read"
        return 1
    fi
    # The lookup answers with job ids, and GitHub reports a job by its name.
    if ! bad=$(jq -rn --argjson jobs "$jobs" --slurpfile w "$dir/m/wfs.jsonl" '
            [$jobs[].jobs[] | {w: (.workflow | ltrimstr("./")), job}] | unique[] as $j
            | $w[] | select((.workflow | ltrimstr("./")) == $j.w) | .doc.jobs[$j.job]
            | select((.name != null and .name != $j.job) or .strategy.matrix != null)
            | "the hosted job \($j.job) of \($j.w) reports under another name (it has a name or a matrix), so its result could not be found"'); then
        vc_cause "the names of the hosted jobs could not be read"
        return 1
    fi
    vc_causes "$bad"
    vc_kept_jobs "$root" "$mb" "$head" "$dir" "$targets" "$changed"
    vc_workflows "$root" "$mb" "$head" "since the merge-base" "$dir" "$wfs" "$acts"
    vc_workflows "$root" "$VC_DEFAULT" "$VC_TREE" "against the default branch" "$dir" "$wfs" "$acts"
    [ -z "$VC_CAUSES" ] || return 1
    units=$(jq -c --argjson t "$targets" --argjson shown "$shown" '
        ($t | map({key, value: .argvs[0][4]}) | from_entries) as $e
        | map({key, value: {entry: $e[.key], jobs: (.jobs | map({workflow, job})), changed: ($shown[.key] // null)}})
        | from_entries' <<<"$jobs") \
        || { vc_cause "the hosted jobs of the changed units could not be read"; return 1; }
    VC_UNITS=$units
}
