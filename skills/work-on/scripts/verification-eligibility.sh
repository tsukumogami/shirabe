#!/usr/bin/env bash
# verification-eligibility.sh -- may this verification result be run again at
# the same head?
# Part of the work-on skill
#
# Sourced, not run. run-verification.sh, check-verification.sh and
# verification-route.sh load it by a path built from their own directory, so the launcher that archives an
# attempt and the gate that reports on it count re-runs the same way. It
# defines:
#
#   VE_CAP        the number of archived attempts allowed per head and
#                 merge-base: 2
#   VE_CLEAN_JQ   a jq program defining `clean`, the one cleaning for any text
#                 an earlier run wrote (a reason, a command id): ANSI escape
#                 sequences removed, control characters and newlines made
#                 spaces, Unicode format characters (bidirectional controls,
#                 zero-width characters, the byte-order mark) removed, then
#                 trimmed and capped at 500 characters
#   verification_clean <text>
#                 prints <text> cleaned by VE_CLEAN_JQ; empty when nothing is
#                 left
#   verification_attempts_at <ledger-file> <head> <merge-base>
#                 prints how many ledger lines name that head and merge-base,
#                 and returns 1, printing nothing, when the file is missing or
#                 any non-empty line isn't a JSON object with string `head` and
#                 `merge_base`
#   verification_eligibility <result-file> <ledger-file>
#                 prints exactly one line, below
#   verification_gate_exit <result-file>
#                 prints whether any command failed in an eligible result, as
#                 the gate exit that stands for it: 1 when one did, 5 when none
#                 did and one timed out. The verdict itself can differ on a 5: a
#                 skip held after a failure routes to 1 with the route closed,
#                 and so does a timeout beside a unit the commit changes.
#                 Returns 1, printing nothing, when jq can't read the file
#   verification_held_skips <result-file> <ledger-file>
#                 the checks this result skipped (skipped-no-signoff) that an
#                 earlier attempt at the same head and merge-base ran without
#                 passing, below. Sets VE_HELD and returns 0, or sets VE_WHY
#                 and returns 1 when the history can't be read
#   verification_carry_history <head-dir> <ledger-file> <head> <merge-base> <open>
#                 which checks a fix round may not carry, below. <open> is a
#                 JSON array of {check, id, base}: each check the round would
#                 carry, or run on a narrower base (`base`, else null). Sets
#                 VE_RERUN to a JSON array of {check, keep_base, why} and
#                 returns 0, or 1 when it couldn't be built
#   unit_stood, drift_found
#                 how one unit, and the drift check, ended in a local runner's
#                 log; each function's own comment has its arguments
#
# verification_held_skips compares each skipped check with the earlier
# attempts, newest first, passing over the ones that ran nothing for it either
# (skipped, or carried); the newest attempt that ran it decides. VE_HELD is a
# JSON array of {id, check, last, attempt}, `last` being "failed" or "timed
# out", one per check whose deciding attempt did not pass; a check that passed
# there, or that no attempt ran, is not in it. The outcomes come from each
# attempt's stored result (attempts/<folder>/result.json beside <result-file>),
# since a ledger line has none. An attempt folder with no result, other than the
# one run.json names as this attempt's, is an attempt that was stopped, or
# whose result was moved aside: the note its supervisor left
# (attempts/<folder>/units.json, run-verification.sh) has to say that nothing
# had run, or that each check skipped now was skipped or passed there, or that
# it was for another head or merge-base. Such an attempt never decides a check;
# it only has to leave nothing open. The history can't be read when the ledger
# doesn't parse or its lines at the pair aren't numbered as --archive numbers
# them, when the stored results at the pair aren't the ones the ledger names,
# when one doesn't parse or gives a command other facts than its line, when an
# attempt with no result has no such note, and when the deciding attempt has no record of the check or an unknown outcome
# for it. None of those is ever a clean history. A result that skipped nothing
# reads no history and holds nothing.
#
# verification_carry_history goes through every attempt at the pair, newest
# first by folder number, the result still in the head directory included, and
# the first that says anything of a check decides it: passed leaves it alone,
# anything else puts it in VE_RERUN. An attempt that carried the check, or by
# its run.json never had it, says nothing of it; one with no result is judged by
# its run.json and note. Unlike the held skips, a history that can't be read is
# an answer here: the checks still undecided go in VE_RERUN, so doubt runs a
# check and never stops the start. run-verification.sh's header (A fix round's
# carry) lists each case. keep_base is true only when the deciding attempt ran
# the check on the same base.
#
# A command record is one of five kinds, read the way check-verification.sh
# ranks it. A record with `outcome` timed out when the outcome is
# timed-out-limit or timed-out-inside; one without timed out when timed_out
# is true. A failure is any other record that did not pass, was not skipped,
# did not grow past max_procs, did start, and has a numeric exit_status (a stop
# at the limit whose suite summary lists a failed suite, or whose log has a
# failure line, is `outcome: failed`, so a failure). A pass exits 0 with every
# flag false.
#
# The fourth kind is a skipped command: `outcome:
# skipped-no-signoff`, a sign-off-only command the local runner couldn't run on
# this host. It is neither a pass, a failure nor a timeout, so it counts
# neither for nor against a re-run: eligibility is judged on the commands that
# ran, and the fresh suite asks the runner about the skipped one again.
#
# The fifth kind is a changed unit: `outcome: definition-changed`, a coverage
# unit the local runner won't start because the commit changes its definition,
# or one that ran in the working tree and passed after an earlier attempt found
# it changed. Neither shows whether the changed unit passes, so it counts
# neither for nor against a re-run either, and a fresh suite at the same head
# would refuse it again unless the runner passes it: alone, it is ineligible.
# As an earlier attempt's record it is no pass, so a check skipped after it is
# held.
#
# verification_eligibility's line:
#
#   eligible             the result's status is `done` or `timed-out` (a stop at
#                        the run's total budget), at least one command failed
#                        or timed out (or the status is `timed-out`), every
#                        other command passed, was skipped or is a changed
#                        unit, no command grew
#                        past max_procs or failed to start, a budget stop
#                        left no command unstarted, and fewer than
#                        VE_CAP ledger lines are at the result's head and
#                        merge-base. A failed command beside a timed-out one is
#                        eligible too
#   over-cap             the same result, with VE_CAP or more ledger lines at
#                        its head and merge-base
#   ineligible <cause>   anything else. <cause> is:
#                          no-result    there is no result file (a suite still
#                                       running, or none started)
#                          passed       every command passed
#                          skipped-no-signoff
#                                       nothing failed or timed out, and at
#                                       least one command was skipped: there is
#                                       no failure to run again
#                          definition-changed
#                                       nothing failed or timed out, and the
#                                       commit changes a unit's definition: a
#                                       re-run would refuse the unit again
#                          <status>     the status of a result that is neither
#                                       `done` nor `timed-out`: attended,
#                                       dirty-tree, no-map, bad-map,
#                                       supervisor-error, removal-running
#                          runaway      a command grew past its max_procs
#                          not-started  a command could not start, or a budget
#                                       stop left commands unstarted: fewer
#                                       records than the invocations in the
#                                       run.json beside the result
#                          unreadable   the result is not one result object jq
#                                       can read, the run.json beside a budget
#                                       stop doesn't parse, or the ledger is
#                                       missing or doesn't parse
#
# The result's own causes are decided first, and the ledger is read only for a
# result that would otherwise be eligible: over-cap applies to nothing else,
# and a passing result stays `ineligible passed` whatever the ledger holds. A
# missing ledger file (or no second argument) is `ineligible unreadable`, never
# an empty ledger: a caller that found no ledger key passes an empty file. A
# missing run.json is no unstarted command, as verification-route.sh's open
# check reads it.
#
# A runaway and a command that never started say something other than "this
# command failed once" or "this command ran out of time", so neither is
# eligible here. Every input is read only through jq, and fetching the ledger
# from koto is the caller's job; a parse error reads as `unreadable`.
# verification_eligibility always returns 0: the answer is the line, not the
# status.
#
# Written for the bash 3.2 floor, without `set -e`. jq decodes its input to
# Unicode code points whatever the locale, so the cleaning matches U+202E or
# U+FEFF and counts 500 characters, not bytes, under LC_ALL=C on macOS too,
# where tr and sed work on bytes.

VE_CAP=2

# The order matters: escape sequences go first, since ESC is itself a control
# character the next step would turn into a space. \p{Cc} is C0, DEL and C1;
# U+2028 and U+2029, the line and paragraph separators, become spaces with
# them. The code points listed beside \p{Cf} keep the soft hyphen (U+00AD), the
# Arabic letter mark (U+061C), U+200B..U+200F, the bidirectional embeddings and
# overrides (U+202A..U+202E), U+2060..U+2064, the isolates and other format
# characters (U+2066..U+206F) and the byte-order mark (U+FEFF) removed even
# under a jq build whose Unicode tables are older. Those code points are built
# with implode, from their decimal values, so this file stays ASCII and no
# editor or copy can turn an escape into the invisible character itself (45 is
# the hyphen that makes a range). Backticks stay: whoever renders the text in a
# code span removes them there.
VE_CLEAN_JQ='
def clean: tostring
  | gsub("\u001b\\[[0-?]*[ -/]*[@-~]"; "")
  | gsub("\u001b\\][^\u0007\u001b]*(\u0007|\u001b\\\\)"; "")
  | gsub("\u001b[@-_]?"; "")
  | gsub("[\\p{Cc}" + ([8232, 8233] | implode) + "]"; " ")
  | gsub("[\\p{Cf}" + ([173, 1564, 8203, 45, 8207, 8234, 45, 8238, 8288, 45, 8292, 8294, 45, 8303, 65279]
                       | implode) + "]"; "")
  | sub("^\\s+"; "") | sub("\\s+$"; "") | .[0:500] | sub("\\s+$"; "");
'

# The record kinds (see the header), shared by verification_eligibility and
# verification_gate_exit.
VE_RECORD_JQ='
def flag($k): .[$k] == true;
def skipped_rec: .outcome == "skipped-no-signoff" and (flag("runaway") | not) and (flag("not_started") | not);
def changed_rec: .outcome == "definition-changed" and (flag("runaway") | not) and (flag("not_started") | not);
def passed: (skipped_rec | not) and (changed_rec | not) and (.exit_status == 0) and (flag("timed_out") | not)
            and (flag("runaway") | not) and (flag("not_started") | not);
def timed_out_rec: if has("outcome")
                   then (.outcome == "timed-out-limit" or .outcome == "timed-out-inside")
                   else flag("timed_out") end;
def failed_rec: (passed | not) and (skipped_rec | not) and (changed_rec | not) and (flag("runaway") | not) and (flag("not_started") | not)
                and (timed_out_rec | not) and ((.exit_status | type) == "number");
'

verification_clean() {
    jq -rn --arg r "${1-}" "$VE_CLEAN_JQ"' $r | clean'
}

verification_attempts_at() {
    local file=${1-} out
    [ -n "$file" ] && [ -f "$file" ] || return 1
    # Line by line, so one line holding two JSON values is not two lines.
    out=$(jq -nR --arg head "${2-}" --arg mb "${3-}" '
        [inputs | select(length > 0) | fromjson
         | if type == "object" and (.head | type) == "string" and (.merge_base | type) == "string"
           then . else error("not a ledger line") end]
        | map(select(.head == $head and .merge_base == $mb)) | length
    ' "$file") || return 1
    case "$out" in ''|*[!0-9]*) return 1 ;; esac
    printf '%s\n' "$out"
}

verification_eligibility() {
    local file=${1-} ledger=${2-} out rh rmb at runf inv=""
    if [ ! -e "$file" ]; then
        echo "ineligible no-result"
        return 0
    fi
    # The invocations a budget stop was given, from the run.json beside the
    # result: empty when there is none, `bad` when it doesn't parse.
    runf="$(dirname "$file")/run.json"
    if [ -e "$runf" ]; then
        inv=$(jq -r 'if type == "object" and (.invocations | type) == "array"
                     then (.invocations | length) else "bad" end' "$runf") || inv=bad
        case "$inv" in ''|*[!0-9]*) inv=bad ;; esac
    fi
    out=$(jq -rs --arg inv "$inv" "$VE_RECORD_JQ"'
        if length != 1 or (.[0] | type) != "object" then "ineligible unreadable"
        else .[0]
        | if (.status | type) != "string" then "ineligible unreadable"
          elif (.status | test("^[a-z][a-z-]*$") | not) then "ineligible unreadable"
          elif .status != "done" and .status != "timed-out" then "ineligible \(.status)"
          elif (.commands | type) != "array" then "ineligible unreadable"
          elif (.commands | all(type == "object") | not) then "ineligible unreadable"
          else [.commands[] | select(passed | not)] as $bad
          | [$bad[] | select((skipped_rec or changed_rec) | not)] as $ran
          | if any($bad[]; flag("runaway")) then "ineligible runaway"
            elif any($bad[]; flag("not_started")) then "ineligible not-started"
            elif .status == "timed-out" and $inv == "bad" then "ineligible unreadable"
            elif .status == "timed-out" and $inv != "" and (.commands | length) < ($inv | tonumber)
            then "ineligible not-started"
            elif ($bad | length) == 0 and .status == "done" then "ineligible passed"
            elif ($ran | length) == 0 and .status == "done"
            then (if any($bad[]; changed_rec) then "ineligible definition-changed" else "ineligible skipped-no-signoff" end)
            elif all($ran[]; failed_rec or timed_out_rec) then "eligible"
            else "ineligible unreadable" end
          end
        end
    ' "$file" 2>/dev/null) || out=""
    case "$out" in
        eligible|"ineligible "*) ;;
        *) out="ineligible unreadable" ;;
    esac
    # One line, whatever jq printed.
    out=${out%%
*}
    if [ "$out" = eligible ]; then
        rh=$(jq -r 'if (.head | type) == "string" then .head else empty end' "$file")
        rmb=$(jq -r 'if (.merge_base | type) == "string" then .merge_base else empty end' "$file")
        if [ -z "$rh" ] || [ -z "$rmb" ]; then
            out="ineligible unreadable"
        elif ! at=$(verification_attempts_at "$ledger" "$rh" "$rmb"); then
            out="ineligible unreadable"
        elif [ "$at" -ge "$VE_CAP" ]; then
            out=over-cap
        fi
    fi
    printf '%s\n' "$out"
    return 0
}

verification_gate_exit() {
    local out
    out=$(jq -r "$VE_RECORD_JQ"'
        if any((.commands // [])[]; type == "object" and failed_rec) then 1 else 5 end' "${1-}") || return 1
    case "$out" in
        1|5) printf '%s\n' "$out" ;;
        *) return 1 ;;
    esac
}

# What an earlier record says about its command, for verification_held_skips
# and verification_carry_history:
# `none` when nothing ran it there (skipped, or carried from an earlier head).
# A changed unit didn't run either, but the runner refused it for what the
# commit does, so a later skip is no answer to it: it counts as `failed`.
# shellcheck disable=SC2016 # a jq program
VE_KIND_JQ='
def kind:
    if flag("runaway") or flag("not_started") then "failed"
    elif has("outcome") | not then
        (if flag("timed_out") then "timed out" elif .exit_status == 0 then "passed" else "failed" end)
    elif .outcome == "skipped-no-signoff" or .outcome == "carried" then "none"
    elif .outcome == "passed" then (if passed then "passed" else "failed" end)
    elif .outcome == "failed" or .outcome == "definition-changed" then "failed"
    elif timed_out_rec then "timed out"
    else "unknown" end;
'

# unit_stood <id> <log> [ended]: how a coverage unit stood when the local runner was stopped,
# from the runner's log: failed, cut_off, unread (cut off, with no word from the runner
# on its output), passed or not_started. The runner prints
# `local-ci: running <unit>` as it starts a unit, the unit's result line as it
# ends, and when it is stopped `local-ci: stopped while running <unit>: ...`,
# where <unit> is the id, with @<platform> for a per-platform one. The output
# of a unit it quotes, between `--- <unit>: ...` lines, is passed over, so
# nothing a unit prints reads as a result; its last line is looked for at the
# end of a line, since output with no final newline runs into it. A
# per-platform unit with a leg that was not run hasn't passed. With `ended` the
# caller didn't see the runner stop, so not_started has to be shown: it is
# `unknown` instead when the log ends inside a quote, which may hide the unit's
# lines, or has the runner's record and no result line for the unit.
# The END block is if/else because macOS's awk refuses an unparenthesised `!=` in a
# print expression, which a nested `? :` there had.
unit_stood() {
    LC_ALL=C awk -v id="$1" -v ended="${3-}" '
        function ours(s) { if (s == id) return 1; sub(/@[^@]*$/, "", s); return s == id }
        quoted != "" {
            if (length($0) >= length(quoted) && substr($0, length($0) - length(quoted) + 1) == quoted) quoted = ""
            next
        }
        /^--- .*: (the last [0-9]+ lines (of its output|its setup printed)|its failure lines)$/ {
            quoted = $0
            sub(/: (the last [0-9]+ lines (of its output|its setup printed)|its failure lines)$/, "", quoted)
            quoted = quoted ": end of output"
            next
        }
        /^local-ci: running / { if (ours(substr($0, 19))) running = 1; next }
        /^local-ci: stopped while running .*: its output already shows a failure$/ {
            s = substr($0, 33)
            sub(/: its output already shows a failure$/, "", s)
            if (ours(s)) failed = 1
            next
        }
        /^local-ci: stopped while running .*: its output shows no failure so far$/ { told = 1; next }
        /^local-ci: record / { finished = 1; next }
        $1 == "unit" && ours($2) {
            running = 0; answered = 1
            if ($4 == "failed") failed = 1
            if ($4 == "passed") passed = 1
            if ($4 == "not-run") missed = 1
        }
        END {
            if (failed) print "failed"
            else if (running && told) print "cut_off"
            else if (running) print "unread"
            else if (passed && !missed) print "passed"
            else if (ended != "" && (quoted != "" || (finished && !answered))) print "unknown"
            else print "not_started"
        }' "$2"
}

# drift_found <log>: 0 when the runner's drift check, which it makes before it starts
# any unit, had a finding. It fails every unit of a run that ends with no unit
# failed (exit 17), so it fails every unit of a stopped one, whose other units
# nobody saw end. A unit whose definition the commit changes (exit 16) isn't
# read here: the runner never starts it, and its record says so.
drift_found() {
    LC_ALL=C awk '
        /^local-ci: running / { exit }
        /^local-ci: drift check: [0-9]+ finding\(s\): / { found = 1; exit }
        END { exit !found }' "$1"
}

# shellcheck disable=SC2034 # both are read by the scripts that source this one
VE_HELD="[]"
VE_WHY=""

# shellcheck disable=SC2034 # as above
verification_held_skips() {
    local result=${1-} ledger=${2-} hd skips names head mb lines count f n cur at_pair disk=0 out
    local -a files
    files=()
    VE_HELD="[]"
    VE_WHY=""
    skips=$(jq -c '[.commands[] | select(type == "object" and .outcome == "skipped-no-signoff")
                    | {id, check: (.check // .id)}] | unique' "$result") \
        || { VE_WHY="the result $result could not be read"; return 1; }
    [ "$skips" != "[]" ] || return 0
    names=$(jq -rn --argjson s "$skips" "$VE_CLEAN_JQ"' [$s[].check | clean] | join(", ")')
    head=$(jq -r .head "$result")
    mb=$(jq -r .merge_base "$result")
    hd=$(dirname "$result")

    # The ledger's lines at this pair, oldest first, numbered 1, 2, ... as
    # --archive numbers them.
    if ! verification_attempts_at "$ledger" "$head" "$mb" >/dev/null \
        || ! lines=$(jq -cnR --arg head "$head" --arg mb "$mb" '
            [inputs | select(length > 0) | fromjson | select(.head == $head and .merge_base == $mb)]
            | if all(.[]; (.folder | type) == "number" and .folder == (.folder | floor)
                          and .folder >= 1 and .folder <= 999999999
                          and (.commands | type) == "array"
                          and all(.commands[]; type == "object"))
                 and map(.attempt) == [range(1; length + 1)]
                 and (map(.folder) | unique | length) == length
              then . else error("not the lines --archive writes") end' "$ledger"); then
        VE_WHY="the ledger of earlier attempts does not parse or lacks a line, and this attempt skipped $names"
        return 1
    fi
    count=$(jq length <<<"$lines")

    # The archived results at this pair are the ledger's, no more and no
    # fewer. One that doesn't parse could be at this pair, so it counts as a
    # history that can't be read.
    for f in "$hd"/attempts/*/result.json; do
        [ -e "$f" ] || [ -L "$f" ] || continue
        n=${f%/result.json}
        case "${n##*/}" in ''|*[!0-9]*) continue ;; esac
        if ! at_pair=$(jq -rs --arg head "$head" --arg mb "$mb" '
                if length == 1 and (.[0] | type) == "object" and (.[0].commands | type) == "array"
                then .[0] | .head == $head and .merge_base == $mb
                else error("not one result") end' "$f"); then
            VE_WHY="the earlier attempt's result $f can't be read, and this attempt skipped $names"
            return 1
        fi
        [ "$at_pair" = false ] || disk=$((disk + 1))
    done
    if [ "$disk" -ne "$count" ]; then
        VE_WHY="the ledger has $count earlier attempt(s) at this head and merge-base and $disk result(s) are on disk, and this attempt skipped $names"
        return 1
    fi

    # An attempt with no result: only its note can say it left nothing open.
    cur=$(jq -r '.attempt // empty' "$hd/run.json") || cur=""
    for f in "$hd"/attempts/*; do
        n=${f##*/}
        case "$n" in ''|*[!0-9]*) continue ;; esac
        [ -d "$f" ] && [ ! -e "$f/result.json" ] && [ "$n" != "$cur" ] || continue
        at_pair=$([ ! -f "$f/units.json" ] || jq -rs --arg head "$head" --arg mb "$mb" --argjson skips "$skips" \
            "$VE_RECORD_JQ$VE_KIND_JQ"'
            if length != 1 or (.[0] | (.head | type) != "string" or (.merge_base | type) != "string") then "open"
            else .[0]
                | if .head != $head or .merge_base != $mb or .state == "waiting" then "clear"
                  elif .state == "running" then "running"
                  elif .state == "answered" and (.commands as $c | all($skips[]; . as $s
                       | [$c[] | select(.id == $s.id) | kind] | length > 0 and all(.[]; . == "none" or . == "passed"))) then "clear"
                  else "open" end
            end' "$f/units.json")
        # Stopped before the runner had answered: its log says how far it got.
        # It names a unit before it starts it, so one the log doesn't name as
        # started never ran. A killed supervisor doesn't stop the runner, so
        # the log can also be of one that finished.
        if [ "$at_pair" = running ] && [ -f "$f/local-ci.log" ] && [ -r "$f/local-ci.log" ] \
            && ! drift_found "$f/local-ci.log"; then
            at_pair=clear
            while IFS= read -r n; do
                case "$(unit_stood "$n" "$f/local-ci.log" ended)" in
                    passed|not_started) ;;
                    *) at_pair=open ;;
                esac
            done < <(jq -r '.[].id' <<<"$skips")
        fi
        [ "$at_pair" != clear ] || continue
        VE_WHY="an earlier attempt was stopped or its result moved, and what it left in $f doesn't show that it skipped or passed $names, which this attempt skipped"
        return 1
    done
    [ "$count" -gt 0 ] || return 0
    for n in $(jq -r '.[].folder' <<<"$lines"); do
        files+=("$hd/attempts/$n/result.json")
    done

    # Newest first, the first attempt that ran the command decides. jq prints
    # {held: [...]}, or a string saying why the history can't be used.
    out=$(jq -cn --argjson lines "$lines" --argjson skips "$skips" --arg head "$head" --arg mb "$mb" \
        "$VE_CLEAN_JQ$VE_RECORD_JQ$VE_KIND_JQ"'
        def facts: [.commands[] | {id: (.id | if type == "string" then clean else null end), exit_status, timed_out}];
        [inputs] as $was
        | ([range($lines | length)] | reverse) as $newest
        | [$skips[] | . as $s | . + (
              first($newest[] as $i
                  | $lines[$i].attempt as $n
                  | [$was[$i].commands[] | select(.id == $s.id) | kind] as $k
                  | if ($k | length) == 0 then {why: "earlier attempt \($n) has no record of \($s.check | clean), which this attempt skipped"}
                    elif $k | index(["unknown"]) then {why: "earlier attempt \($n) gives \($s.check | clean), which this attempt skipped, an outcome this script does not know"}
                    elif $k | index(["failed"]) then {last: "failed", attempt: $n}
                    elif $k | index(["timed out"]) then {last: "timed out", attempt: $n}
                    elif $k | index(["passed"]) then {last: "passed"}
                    else empty end)
              // {last: "none"})] as $said
        | first($newest[] as $i
              | select($was[$i].head != $head or $was[$i].merge_base != $mb
                       or ($was[$i] | facts) != ($lines[$i] | facts))
              | "earlier attempt \($lines[$i].attempt) differs between the ledger and its stored result, and this attempt skipped \([$skips[].check | clean] | join(", "))")
          // first($said[] | .why // empty)
          // {held: [$said[] | select(.last == "failed" or .last == "timed out") | {id, check, last, attempt}]}
        ' "${files[@]}") \
        || { VE_WHY="the earlier attempts could not be compared, and this attempt skipped $names"; return 1; }
    case "$out" in
        '{"held":'*) VE_HELD=$(jq -c .held <<<"$out") || { VE_HELD="[]"; VE_WHY="the earlier attempts could not be compared"; return 1; } ;;
        *) VE_WHY=$(jq -r 'if type == "string" then . else "the earlier attempts could not be compared" end' <<<"$out")
           return 1 ;;
    esac
}

# One attempt against the checks still open, for verification_carry_history:
# $open is [{check, id, base}]. $res, $run and $note are the texts of the
# attempt's result.json, run.json and units.json, null for a file that is not
# there. $line is its ledger line at the pair, or null, and $cur is true for the
# result still in the head directory, which has no line yet. Gives
# {done: [the checks it settles], again: [{check, keep_base, why}]}.
# shellcheck disable=SC2016 # a jq program
VE_CARRY_JQ='
def obj: if . == null then null else (try fromjson catch null) | if type == "object" then . else null end end;
def paired: (.head | type) == "string" and (.merge_base | type) == "string";
def here: .head == $head and .merge_base == $mb;
def list($k): (.[$k] | type) == "array" and all(.[$k][]; type == "object");
def facts: [.commands[] | {id: (.id | if type == "string" then clean else null end), exit_status, timed_out}];
def of($c): map(select((.check // .id) == $c.check or (.check == null and .id == $c.id)));
def all_again($why): {done: [$open[].check], again: [$open[] | {check, keep_base: false, why: $why}]};
def nothing: {done: [], again: []};
# 999999999 stands for a run.json that names no attempt (verification_carry_history).
(if $n == 999999999 then "the newest attempt at this commit" else "attempt \($n) at this commit" end) as $a
| ($res | obj) as $r
| ($note | obj | if . != null and paired then . else null end) as $u
| ($run | obj | if . != null and paired and list("invocations") and (.attempt == null or .attempt == $n)
                then . else null end) as $ran
# What the attempt was to run for the check, without what it only carried.
| def invs($c): if $ran == null then null else [$ran.invocations | of($c)[] | select(.carried == null)] end;
  def same_base($c): invs($c) as $i
      | $c.base != null and $i != null and ($i | length) > 0 and all($i[]; .verify_base == $c.base);
  # f gives nothing when the attempt says nothing of the check, {why: null}
  # when it passed there, and the reason to run it otherwise.
  def each_open(f): [$open[] | . as $c | f | . + {check: $c.check, keep_base: same_base($c)}]
      | {done: map(.check), again: map(select(.why != null))};
  if $res != null then
      if $r == null or ($r | paired and list("commands") | not) then all_again("the result of \($a) can not be read")
      elif ($r | here | not) then
          (if $line == null then nothing else all_again("the ledger and the result of \($a) disagree") end)
      elif ($cur | not) and ($line == null or ($r | facts) != ($line | facts)) then
          all_again("the ledger and the result of \($a) disagree")
      else each_open(. as $c
          | [$r.commands | of($c)[]] as $rec
          | [$rec[] | if .outcome == "skipped-no-signoff" and kind == "none" then "skipped" else kind end] as $k
          | if ($k | length) == 0 then
                (if invs($c) == [] then empty else {why: "\($a) has no record of it"} end)
            elif $k | index(["failed"]) then
                {why: (if any($rec[]; kind == "failed" and .not_started != true and .outcome != "definition-changed")
                       then "it failed in \($a)"
                       elif any($rec[]; .outcome == "definition-changed")
                       then "\($a) did not count it, since the commit changes its definition or nothing shows that it doesn\u0027t"
                       else "it could not start in \($a)" end)}
            elif $k | index(["timed out"]) then {why: "it timed out in \($a)"}
            elif $k | index(["unknown"]) then {why: "\($a) gives it an outcome this script does not know"}
            elif $k | index(["skipped"]) then {why: "\($a) skipped it for want of a sign-off"}
            elif $k | index(["passed"]) then {why: null}
            else empty end)
      end
  elif $line == null and (($u != null and ($u | here | not)) or ($u == null and $ran != null and ($ran | here | not)))
  then nothing
  elif $line == null and $u != null and $u.state == "waiting" then nothing
  elif $ran == null then all_again("\($a) has no result, and nothing left of it says which checks it ran")
  else each_open(. as $c
      | if invs($c) == [] then empty
        else {why: "\($a) was to run it and has no result: it was stopped, or its result is gone"} end)
  end
'

# shellcheck disable=SC2034 # read by run-verification.sh
VE_RERUN="[]"

# carry_text <file>: the file as one JSON string, or null when there is none.
# One that can't be read is an empty string, which parses as nothing. It is
# always one value: jq prints one of its own before it fails on such a file.
# jq's own error, when it has one, goes to stderr ahead of this reader's reason.
# That is meant: for a file that can't be opened it names the file and why,
# which the reason doesn't. A file that opens and doesn't parse gets a parse
# error without its name, or none.
carry_text() {
    local text
    if [ -e "$1" ] || [ -L "$1" ]; then
        text=$(jq -Rs . "$1") || text='""'
        printf '%s\n' "$text"
    else
        echo null
    fi
}

# carry_attempts <head-dir> <ledger lines> <current attempt or empty>: every
# attempt a folder, a ledger line or run.json names, newest first, as
# `<number> <folder name>`. A number can come twice.
carry_attempts() {
    local d name
    {
        for d in "$1"/attempts/*; do
            [ -d "$d" ] || continue
            name=${d##*/}
            case "$name" in ''|*[!0-9]*) continue ;; esac
            [ "${#name}" -le 9 ] || continue
            # 10# so a leading zero never reads as octal.
            echo "$((10#$name)) $name"
        done
        jq -r '.[].folder | floor | "\(.) \(.)"' <<<"$2"
        [ -z "$3" ] || echo "$3 $3"
    } | LC_ALL=C sort -rn
}

# shellcheck disable=SC2034 # as above
verification_carry_history() {
    local hd=${1-} ledger=${2-} head=${3-} mb=${4-} open=${5-}
    local lines cur="" curres=0 iscur list n name out d run res seen=" "
    VE_RERUN="[]"
    [ "$open" != "[]" ] || return 0
    # Unlike verification_held_skips, this doesn't ask that the lines be numbered
    # without a gap: an attempt whose line is lost still has its folder, whose
    # result then disagrees with the ledger.
    if ! verification_attempts_at "$ledger" "$head" "$mb" >/dev/null \
        || ! lines=$(jq -cnR --arg head "$head" --arg mb "$mb" '
            [inputs | select(length > 0) | fromjson | select(.head == $head and .merge_base == $mb)]
            | if all(.[]; (.folder | type) == "number" and .folder == (.folder | floor)
                          and .folder >= 1 and .folder <= 999999999
                          and (.commands | type) == "array" and all(.commands[]; type == "object"))
                 and (map(.folder) | unique | length) == length
              then . else error("not the lines --archive writes") end' "$ledger"); then
        VE_RERUN=$(jq -c 'map({check, keep_base: false, why: "the ledger of the attempts at this commit can not be read"})' <<<"$open")
        return
    fi

    # The attempt run.json in the head directory is of. Its result is beside it
    # until it is archived or moved aside. A run.json from before attempt
    # folders, or a damaged one, counts as the newest attempt.
    if [ -e "$hd/run.json" ]; then
        cur=$(jq -r 'if (.attempt | type) == "number" and .attempt == (.attempt | floor)
                        and .attempt >= 1 and .attempt <= 999999999
                     then (.attempt | floor) else empty end' "$hd/run.json") || cur=""
        [ -n "$cur" ] || cur=999999999
    fi
    # Nothing was run for a dirty-tree or removal-running result, so it is of no
    # attempt.
    if [ -e "$hd/result.json" ] && ! jq -e '.status == "dirty-tree" or .status == "removal-running"' "$hd/result.json" >/dev/null; then
        curres=1
        [ -n "$cur" ] || cur=999999999
    fi
    list=$(carry_attempts "$hd" "$lines" "$cur")
    while read -r n name; do
        [ -n "$n" ] || continue
        case "$seen" in *" $n "*) continue ;; esac
        seen="$seen$n "
        d="$hd/attempts/$name"
        res="$d/result.json"
        run="$d/run.json"
        iscur=false
        if [ "$n" = "$cur" ]; then
            [ -e "$run" ] || run="$hd/run.json"
            if [ "$curres" -eq 1 ]; then
                res="$hd/result.json"
                iscur=true
            fi
        fi
        # On stdin, not as arguments: Linux allows one argument 128 KiB.
        out=$({ carry_text "$res"; carry_text "$run"; carry_text "$d/units.json"; printf '%s\n%s\n' "$lines" "$open"; } \
            | jq -cn --arg head "$head" --arg mb "$mb" --argjson n "$n" --argjson cur "$iscur" \
                "$VE_CLEAN_JQ$VE_RECORD_JQ$VE_KIND_JQ"'
                input as $res | input as $run | input as $note | input as $lines | input as $open
                | ([$lines[] | select(.folder == $n)][0]) as $line
                | ('"$VE_CARRY_JQ"') as $said
                | {again: $said.again,
                   open: [$open[] | select(.check as $c | $said.done | index([$c]) | not)]}') \
            || out=$(jq -c --arg n "$n" \
                '{open: [], again: map({check, keep_base: false, why: "attempt \($n) at this commit can not be read"})}' <<<"$open")
        VE_RERUN=$(printf '%s\n%s\n' "$VE_RERUN" "$out" | jq -cn 'input as $was | input as $now | $was + $now.again') \
            && open=$(jq -c .open <<<"$out") && [ -n "$open" ] || return 1
        [ "$open" != "[]" ] || break
    done <<<"$list"
    return 0
}
