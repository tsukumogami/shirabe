#!/usr/bin/env bash
# verified-once.sh -- was a pull request's change verified once: by hosted CI,
# by this machine, or by both? A read-only checker. It reads GitHub with
# `gh api --method GET` only, posts nothing, and nothing it prints can make a
# job skip.
#
# Usage:
#   verified-once.sh --pr <n> [--repo <owner/name>] [--json]
#   verified-once.sh --report --since <YYYY-MM-DD> [--until <YYYY-MM-DD>]
#                    [--repo <owner/name>]... [--json]
#   verified-once.sh --help
#
# Without --repo the repository is the current checkout's origin on
# github.com. --pr judges the pull request's final head. --report judges every
# (pull request, head) pair of each repository in the window: the head of
# each pull-request run created in it, and the final head of each pull request
# updated in it. --json prints one JSON object in place of the text.
#
# Exit codes, --pr: 0 the head is `once` (or recorded `none`), 1 `double` or
# `missed`, 2 `unclassifiable` or a usage error. --report exits 0 once it has
# printed, 2 when a read it needs failed.
#
# What counts. A check is one hosted job leg (its workflow file and job name)
# or a local unit no hosted job runs. Hosted executions are the jobs that
# started in any attempt of any pull-request run at the head: a job carried
# into a later attempt keeps its id and counts once, a skipped job not at all.
# A second execution after a success is `double: hosted-rerun`; one after a
# failure or a cancel is a retry, and still once. Every platform a run started
# a job on is counted as it ran; nothing assumes which platforms run.
#
# Verdicts: `once: hosted`, `once: local (signoff/<platform>)`, `once: split`
# (a job's legs ran some locally under a signoff and some hosted),
# `once: local-only` (no hosted run, and this machine's records say it ran
# here), `none` (the plan log records that nothing verifies the change), the
# last two with `(self-attested)` when only the pull request body says so;
# `double: <cause>`, the cause one of both-sides-route, late-signoff,
# signoff-invalid, local-unsigned, hosted-rerun, local-rerun, hand-started;
# `missed: <why>` (an unjustified skip, a signoff no local record backs, or a
# head nothing verified); `unclassifiable: <why>` (a read failed, a run is
# still going, or a signoff is posted with no ledger to read).
#
# Sources. GitHub: the pull request, its head's pull-request runs and every
# attempt's jobs, the head's commit statuses, and, only when a `signoff/`
# status is posted, the `run-once ledger` notice annotation of each job whose
# name holds `aggregat`. This machine, under ${XDG_STATE_HOME:-$HOME/.local/
# state}/shirabe/: local-ci/records/*.json (shirabe-local-ci-record/v1) at
# the head, verification-plans/*.jsonl (the plan log run-verification.sh
# writes), and suite-runs/*.jsonl. A local unit pairs with the hosted job the
# plan log's placement names for it, on the same platform or, for a `neutral`
# unit, on any.
#
# Not produced yet, so read only as this checker assumes them and exercised
# only against fixtures: the `signoff/<platform>` statuses and the ledger
# annotation (its message one JSON object, {"workflow", "jobs": [{"job",
# "skipped", "justified", "signoff", "units"}]}); a record's `pr` and `caller`
# fields; and suite-runs lines ({"commit", "suite", "caller", "platform",
# "started_at"}, a caller other than local-ci, supervisor or ci being a hand
# start). Where one is absent at a head the output says which.
#
# --report figures, per repository: verdict counts and causes; hosted jobs
# and minutes by platform; and, over busy days, the median time from a head's
# first hosted run to its last job's end and the median of that time's excess
# over the head's longest job. A run starts when it was created: a re-run moves
# its run_started_at, never its created_at, so a retried head keeps its whole
# wait. A busy day is a UTC day whose count of heads
# with hosted runs is at or above the median count of the window's days that
# had any. The all-days medians are printed beside them.
#
# Redaction: --json and the report print no path on this machine. Record and
# log files are named by their base name, and any string holding a home or
# temporary directory is rewritten before it is printed.

set -u

PROG=verified-once
STATE=${XDG_STATE_HOME:-${HOME:-}/.local/state}
RECORDS_DIR="$STATE/shirabe/local-ci/records"
PLANS_DIR="$STATE/shirabe/verification-plans"
SUITES_DIR="$STATE/shirabe/suite-runs"

usage_exit() {
    [ -n "${1:-}" ] && echo "$PROG: $1" >&2
    echo "usage: verified-once.sh --pr <n> [--repo <owner/name>] [--json]" >&2
    echo "       verified-once.sh --report --since <YYYY-MM-DD> [--until <YYYY-MM-DD>] [--repo <owner/name>]... [--json]" >&2
    exit 2
}

for tool in gh jq; do
    command -v "$tool" >/dev/null 2>&1 || { echo "$PROG: $tool is required" >&2; exit 2; }
done

MODE=""
PR=""
SINCE=""
UNTIL=""
JSON=0
REPOS=""
while [ $# -gt 0 ]; do
    case "$1" in
        --pr) [ $# -ge 2 ] || usage_exit "--pr needs a number"; MODE=pr; PR=$2; shift 2 ;;
        --report) MODE=report; shift ;;
        --since) [ $# -ge 2 ] || usage_exit "--since needs a date"; SINCE=$2; shift 2 ;;
        --until) [ $# -ge 2 ] || usage_exit "--until needs a date"; UNTIL=$2; shift 2 ;;
        --repo) [ $# -ge 2 ] || usage_exit "--repo needs owner/name"; REPOS="$REPOS $2"; shift 2 ;;
        --json) JSON=1; shift ;;
        -h|--help) sed -n '2,/^$/p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) usage_exit "unknown argument [$1]" ;;
    esac
done

case "$MODE" in
    pr) case "$PR" in ''|*[!0-9]*) usage_exit "--pr takes a pull request number" ;; esac ;;
    report)
        grep -Eq '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' <<<"$SINCE" || usage_exit "--report needs --since YYYY-MM-DD"
        [ -z "$UNTIL" ] || grep -Eq '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' <<<"$UNTIL" || usage_exit "--until takes YYYY-MM-DD" ;;
    *) usage_exit "give --pr <n> or --report --since <date>" ;;
esac

# origin_repo: <owner>/<name> of the current checkout's origin on github.com.
origin_repo() {
    local url
    url=$(git config --get remote.origin.url 2>/dev/null) || return 1
    url=${url%.git}
    case "$url" in
        https://github.com/*) url=${url#https://github.com/} ;;
        git@github.com:*) url=${url#git@github.com:} ;;
        ssh://git@github.com/*) url=${url#ssh://git@github.com/} ;;
        *) return 1 ;;
    esac
    printf '%s' "$url"
}

if [ -z "$REPOS" ]; then
    REPOS=$(origin_repo) || usage_exit "no --repo, and this checkout has no github.com origin"
fi
for r in $REPOS; do
    grep -Eq '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$' <<<"$r" || usage_exit "[$r] is not owner/name"
done
[ "$MODE" = report ] || [ "$(printf '%s\n' $REPOS | wc -l | tr -d ' ')" = 1 ] || usage_exit "--pr takes one --repo"

WORK=$(mktemp -d "${TMPDIR:-/tmp}/verified-once.XXXXXX") || exit 2
trap 'rm -rf "$WORK"' EXIT

# gh_get <path> [args]: every GitHub read goes through here, and only here.
gh_get() {
    gh api --method GET "$@"
}

# gh_pages <path> <key> <out> [<stop jq>]: every page of a list read, joined
# into one JSON array in <out>. <key> names the array in each page's object,
# or is empty for a page that is an array. A page shorter than 100, the stop
# expression true of a page's array, or 30 pages ends the read.
gh_pages() {
    local path=$1 key=$2 out=$3 stop=${4:-false} sep page=1 n
    case "$path" in *\?*) sep='&' ;; *) sep='?' ;; esac
    : > "$out.pages"
    while :; do
        gh_get "${path}${sep}per_page=100&page=$page" > "$out.page" 2>> "$WORK/gh.err" || { echo "$path" > "$WORK/failed"; return 1; }
        jq -c --arg k "$key" 'if $k == "" then (if type == "array" then . else [] end) else (.[$k] // []) end' \
            "$out.page" > "$out.arr" 2>/dev/null || { echo "$path" > "$WORK/failed"; return 1; }
        cat "$out.arr" >> "$out.pages"
        n=$(jq length "$out.arr")
        [ "$n" -lt 100 ] && break
        [ "$(jq "$stop" "$out.arr" 2>/dev/null)" = true ] && break
        page=$((page + 1))
        [ "$page" -le 30 ] || { echo "$PROG: $path: stopped after 30 pages; later entries are not read" >&2; break; }
    done
    jq -s 'add // []' "$out.pages" > "$out"
}

# local_store <repo> <head> <dir>: this machine's records, plan log lines and
# suite-run lines at the head, as JSON arrays in <dir>, and store.json saying
# which stores exist here and whether any record is this repository's.
local_store() {
    local repo=$1 head=$2 d=$3 f here=false
    : > "$d/records.jsonl"
    if [ -d "$RECORDS_DIR" ]; then
        for f in "$RECORDS_DIR"/*.json; do
            [ -f "$f" ] || continue
            jq -c --arg f "${f##*/}" --arg r "$repo" \
                'select(type == "object" and .schema == "shirabe-local-ci-record/v1")
                 | {file: $f, repository: (.repository // null), commit, pr: (.pr // null),
                    caller: (.caller // null), started_at, platform: (.platform // null),
                    units: (.units // []), here: ((.repository // $r) == $r)}' "$f" >> "$d/records.jsonl" 2>/dev/null
        done
    fi
    jq -s --arg h "$head" '[.[] | select(.commit == $h and .here)]' "$d/records.jsonl" > "$d/records.json"
    if jq -e -s 'any(.[]; .here)' "$d/records.jsonl" >/dev/null 2>&1; then here=true; fi
    : > "$d/plans.jsonl"
    if [ -d "$PLANS_DIR" ]; then
        for f in "$PLANS_DIR"/*.jsonl; do
            [ -f "$f" ] || continue
            jq -cR --arg h "$head" --arg r "$repo" \
                'fromjson? | select(type == "object" and ((.repository // $r) == $r)
                 and ((.kind == "plan" and .record.head == $h) or (.kind == "result" and .head == $h)))' \
                "$f" >> "$d/plans.jsonl" 2>/dev/null
        done
    fi
    jq -s 'sort_by(.logged_at) | map(select(.kind == "plan"))' "$d/plans.jsonl" > "$d/plan.json"
    jq -s 'sort_by(.logged_at) | map(select(.kind == "result"))' "$d/plans.jsonl" > "$d/results.json"
    : > "$d/suites.jsonl"
    if [ -d "$SUITES_DIR" ]; then
        for f in "$SUITES_DIR"/*.jsonl; do
            [ -f "$f" ] || continue
            jq -cR --arg h "$head" --arg r "$repo" \
                'fromjson? | select(type == "object" and .commit == $h and ((.repository // $r) == $r))' \
                "$f" >> "$d/suites.jsonl" 2>/dev/null
        done
    fi
    jq -s '.' "$d/suites.jsonl" > "$d/suites.json"
    jq -n --argjson here "$here" --arg rd "$([ -d "$RECORDS_DIR" ] && echo y)" \
        --arg pd "$([ -d "$PLANS_DIR" ] && echo y)" --arg sd "$([ -d "$SUITES_DIR" ] && echo y)" \
        '{records_here: $here, records_store: ($rd == "y"), plan_store: ($pd == "y"), suite_store: ($sd == "y")}' > "$d/store.json"
}

# The classification, from the files classify_head gathers.
CLASSIFY_JQ='
def ts: if . == null then null else (sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601) end;
def plat: ascii_downcase | if test("mac|darwin|osx") then "macos" elif test("windows") then "windows"
    elif test("linux|ubuntu") then "linux" else . end;
def base: sub(" \\([^()]*\\)$"; "");
def after_success: . as $xs | any(range(1; $xs | length); $xs[. - 1].outcome == "passed" or $xs[. - 1].conclusion == "success");
def precedence: ["both-sides-route", "late-signoff", "signoff-invalid", "local-unsigned", "hosted-rerun", "local-rerun", "hand-started"];

$hosted[0] as $H | $runs[0] as $R | $store[0] as $ST
| ($sig[0] | map(select((.context // "") | startswith("signoff/")))
    | group_by(.context) | map(max_by(.created_at) | . + {platform: (.context | ltrimstr("signoff/") | plat)})) as $S
| $ledger[0] as $L
| ($plan[0] | last) as $P
| $results[0] as $RES
| ($H | map(select(.job == "decide")) | group_by(.workflow)
    | map({key: .[0].workflow, value: (map(.completed_at) | min)}) | from_entries) as $decided
| ($H | group_by(.check) | map(sort_by(.started_at)
    | {check: .[0].check, workflow: .[0].workflow, job: .[0].job, platform: .[0].platform,
       hosted: map({id, attempt, conclusion, started_at, completed_at, secs})})) as $HC
| ([$P.record.placements[]? | select(.job != null) as $p
    | (if (($p.units // []) | length) > 0 then $p.units[] else $p.check end) | {unit: ., job: $p.job}]) as $PAIRS
| ([$records[0][] | . as $rec | select($rec.pr == null or $rec.pr == $pr)
    | $rec.units[] | select(.outcome == "passed" or .outcome == "failed")
    | {unit: .id, platform: ((.platform // $rec.platform // "") | plat), class: (.class // null),
       outcome, started_at: $rec.started_at, source: "record", record: $rec.file, caller: $rec.caller,
       reason: (.reason // null)}]) as $LR
| ([$suites[0][] | select((.caller // "") as $c | ["local-ci", "supervisor", "ci"] | index($c) | not)
    | {unit: .suite, platform: ((.platform // "") | plat), class: null, outcome: (.outcome // null),
       started_at: (.started_at // null), source: "suite-run", caller: (.caller // null)}]) as $HAND
| ([$L[] | (.workflow // null) as $wf | (.jobs // [])[]
    | . + {workflow: (.workflow // $wf)} | . + {check: (.workflow + "/" + .job)}]) as $LEDGER
| ($LEDGER | map(select(.skipped == true and .justified == true))) as $LOCALSIG
| ($HC | map(.check)) as $RAN
| def paired($u; $p; $class): [$PAIRS[] | select(.unit == $u) | .job] as $jobs
    | [$HC[] | select((.check as $c | $jobs | index($c)) and (.platform == $p or $class == "neutral"))];
  ([
    ($HC[] | select(.hosted | after_success) | {kind: "double", cause: "hosted-rerun", check,
       detail: "\(.check) ran again after it passed"}),
    ($LEDGER[] | select(.skipped == true and .justified != true) | {kind: "missed", check,
       detail: "\(.check) was skipped and the ledger does not justify the skip"}),
    ($LEDGER[] | select(.skipped != true and .signoff != null) as $e
       | ($S | map(select(.context == $e.signoff)) | first) as $s
       | select($s != null and ($RAN | index($e.check)))
       | {kind: "double", check: $e.check,
          cause: (if $s.state != "success" then "signoff-invalid"
                  elif ($decided[$e.workflow] != null and ($s.created_at | ts) > ($decided[$e.workflow] | ts)) then "late-signoff"
                  else "both-sides-route" end),
          detail: "\($e.check) ran hosted beside \($e.signoff) (\($s.state), created \($s.created_at))"}),
    (if $ST.records_here then ($S[] | select(.state == "success") as $s
       | select(any($LR[]; .platform == $s.platform and .outcome == "passed") | not)
       | {kind: "missed", check: $s.context, detail: "\($s.context) is posted and no local record at the head backs it"})
     else empty end),
    ($LR | group_by([.unit, .platform]) | .[] | sort_by(.started_at) | select(after_success)
       | {kind: "double", cause: "local-rerun", check: ("local:" + .[0].unit),
          detail: "unit \(.[0].unit) ran locally again after it passed"}),
    ($LR[] | . as $l | select(($S | map(.platform) | index($l.platform)) | not)
       | paired($l.unit; $l.platform; $l.class)[]
       | {kind: "double", cause: "local-unsigned", check,
          detail: "unit \($l.unit) ran locally with no signoff, and \(.check) ran it hosted too"}),
    ($HAND[] | . as $x
       | select(any($LR[]; .unit == $x.unit) or (paired($x.unit; $x.platform; null) | length > 0))
       | {kind: "double", cause: "hand-started", check: ("local:" + $x.unit),
          detail: "suite \($x.unit) was started by hand (caller \($x.caller // "none")) beside another run"})
  ] | unique) as $F
| ($F | map(select(.kind == "double")) | sort_by(.cause as $c | precedence | index($c))) as $DOUBLES
| ($F | map(select(.kind == "missed"))) as $MISSED
| ($R | map(.status) | map(select(. != "completed")) | length) as $OPEN
| ($body | test("(?m)^No verification: ")) as $BODY_NONE
| ($body | test("(?m)^## Verification")) as $BODY_VER
| ($body | test("deferred to hosted CI|[Hh]osted CI is the build of record")) as $BODY_HOSTED
| ($HC | length) as $NH
| ($LOCALSIG | map(.check | base)) as $LOCALBASE
| (if $OPEN > 0 then {verdict: "unclassifiable: \($OPEN) pull-request run(s) at the head are still running", exit: 2}
   elif ($S | length) > 0 and ($L | length) == 0 then
     {verdict: "unclassifiable: \($S | map(.context) | join(", ")) is posted and no run-once ledger was found", exit: 2}
   elif ($MISSED | length) > 0 then {verdict: "missed: \($MISSED[0].detail)", exit: 1}
   elif ($DOUBLES | length) > 0 then {verdict: "double: \($DOUBLES[0].cause)", cause: $DOUBLES[0].cause, exit: 1}
   elif $NH > 0 or ($LOCALSIG | length) > 0 then
     (if any($HC[]; (.check | base) as $b | $LOCALBASE | index($b)) and ($LOCALSIG | length) > 0
        then {verdict: "once: split", exit: 0}
      elif ($LOCALSIG | length) > 0 then {verdict: "once: local (\($LOCALSIG | map(.signoff) | unique | join(", ")))", exit: 0}
      else {verdict: "once: hosted", exit: 0} end)
   elif $P != null and $P.record.resolution == "none" then {verdict: "none", exit: 0}
   elif any($RES[]; .status == "done") or any($LR[]; .outcome == "passed") then {verdict: "once: local-only", exit: 0}
   elif $P != null and $P.record.resolution == "hosted-ci" then
     {verdict: "missed: the plan deferred to hosted CI and no hosted job ran at the head", exit: 1}
   elif $BODY_NONE then {verdict: "none (self-attested)", exit: 0}
   elif $BODY_VER and ($BODY_HOSTED | not) then {verdict: "once: local-only (self-attested)", exit: 0}
   elif $BODY_HOSTED then {verdict: "missed: the body defers to hosted CI and no hosted job ran at the head", exit: 1}
   else {verdict: "missed: no hosted job ran, nothing here records a local run, and the body claims none", exit: 1} end) as $V
| {
    schema: "shirabe-verified-once/v1",
    repository: $repo, pr: $pr, head: $head, final: $final, merged: $merged
  } + $V + {
    findings: $F,
    checks: (
      [$HC[] | . as $c | {check, platform, hosted: (.hosted | length),
        local: ([$LR[] | select(paired(.unit; .platform; .class) | any(.check == $c.check))] | length)}]
      + [$LOCALSIG[] | {check, platform: ((.signoff // "") | ltrimstr("signoff/") | plat), hosted: 0,
          local: ((.units // []) | length | if . == 0 then 1 else . end), signoff}]
      + [$LR | group_by([.unit, .platform])[] | select((paired(.[0].unit; .[0].platform; .[0].class) | length) == 0)
          | {check: ("local:" + .[0].unit), platform: .[0].platform, hosted: 0, local: length,
             records: map(.record), reasons: (map(.reason) | map(select(. != null)))}]),
    hosted: {
      runs: ($R | length),
      jobs: ($H | group_by(.platform) | map({key: .[0].platform, value: length}) | from_entries),
      secs: ($H | group_by(.platform) | map({key: .[0].platform, value: (map(.secs // 0) | add)}) | from_entries),
      first_run_at: ($R | map(.created_at // .run_started_at) | min),
      last_job_end_at: ($H | map(.completed_at) | map(select(. != null)) | max),
      longest_job_secs: ($H | map(.secs // 0) | max)
    },
    sources: [
      (if ($S | length) > 0 then "signoff statuses: \($S | map("\(.context) \(.state)") | join(", "))"
       else "signoff statuses: none posted at the head" end),
      (if ($S | length) == 0 then "run-once ledger: not read (no signoff at the head)"
       elif ($L | length) == 0 then "run-once ledger: missing"
       else "run-once ledger: \($L | length) annotation(s)" end),
      (if $ST.records_store | not then "local-ci records: no record store on this machine"
       elif ($records[0] | length) == 0 then "local-ci records: none at the head on this machine"
       else "local-ci records: \($records[0] | length) at the head" end),
      (if ($records[0] | length) > 0 and all($records[0][]; .pr == null and .caller == null)
       then "record pr and caller fields: absent (the records predate them)" else empty end),
      (if $ST.plan_store | not then "plan log: none on this machine"
       elif $P == null then "plan log: no plan line for the head"
       else "plan log: \($P.record.resolution) at the head" end),
      (if $ST.suite_store | not then "suite-run lines: no suite-run log on this machine"
       elif ($suites[0] | length) == 0 then "suite-run lines: none at the head"
       else "suite-run lines: \($suites[0] | length) at the head" end)
    ]
  }
'

# REDACT_JQ: no path on this machine survives into what is printed.
REDACT_JQ='walk(if type == "string" then
    gsub("/(Users|home|private|var|tmp|root|opt|Volumes)/[^ \"\u0027\\])>,;]*"; "<path>")
  else . end)'

# classify_head <repo> <pr> <head> <final> <merged> <bodyfile> <out>
classify_head() {
    local repo=$1 pr=$2 head=$3 final=$4 merged=$5 body=$6 out=$7 d id att path a
    d=$(mktemp -d "$WORK/h.XXXXXX") || return 1
    if ! gh_pages "repos/$repo/actions/runs?head_sha=$head&event=pull_request" workflow_runs "$d/runs.json"; then
        unclassifiable "$repo" "$pr" "$head" "a GitHub read failed: $(cat "$WORK/failed")" > "$out"
        return 0
    fi
    : > "$d/jobs.jsonl"
    if ! jq -r '.[] | "\(.id) \(.run_attempt // 1) \(.path // "")"' "$d/runs.json" | while read -r id att path; do
        a=1
        while [ "$a" -le "$att" ]; do
            gh_pages "repos/$repo/actions/runs/$id/attempts/$a/jobs" jobs "$d/p.json" || exit 1
            jq -c --arg wf "${path%%@*}" --argjson a "$a" '.[] | . + {wf: $wf, attempt: $a}' "$d/p.json" >> "$d/jobs.jsonl"
            a=$((a + 1))
        done
    done; then
        unclassifiable "$repo" "$pr" "$head" "a GitHub read failed: $(cat "$WORK/failed")" > "$out"
        return 0
    fi
    jq -s '
        def plat: ((.labels // []) | map(ascii_downcase) | join(" ")) as $l
            | if ($l | test("macos|darwin|osx")) then "macos" elif ($l | test("windows")) then "windows"
              elif $l == "" then "unknown" else "linux" end;
        def ts: sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601;
        map(select(.conclusion != "skipped" and .started_at != null))
        | group_by(if .id != null then (.id | tostring) else (.name + "@" + .started_at) end)
        | map(min_by(.attempt))
        | map({check: (.wf + "/" + .name), workflow: .wf, job: .name, id, attempt, conclusion,
               started_at, completed_at, platform: plat,
               secs: (if .completed_at != null then ((.completed_at | ts) - (.started_at | ts)) else null end)})' \
        "$d/jobs.jsonl" > "$d/hosted.json"
    jq -n '[]' > "$d/statuses.json"
    if ! gh_pages "repos/$repo/commits/$head/statuses" "" "$d/statuses.json"; then
        unclassifiable "$repo" "$pr" "$head" "a GitHub read failed: $(cat "$WORK/failed")" > "$out"
        return 0
    fi
    : > "$d/ledger.jsonl"
    if jq -e 'any(.[]; (.context // "") | startswith("signoff/"))' "$d/statuses.json" >/dev/null; then
        for id in $(jq -r '.[] | select(.job | test("aggregat"; "i")) | .id' "$d/hosted.json"); do
            if ! gh_pages "repos/$repo/check-runs/$id/annotations" "" "$d/ann.json"; then
                unclassifiable "$repo" "$pr" "$head" "a GitHub read failed: $(cat "$WORK/failed")" > "$out"
                return 0
            fi
            jq -c --arg wf "$(jq -r --arg id "$id" '.[] | select((.id | tostring) == $id) | .workflow' "$d/hosted.json")" \
                '.[] | select(.title == "run-once ledger") | (.message | fromjson?) | select(type == "object")
                 | . + {workflow: (.workflow // $wf)}' "$d/ann.json" >> "$d/ledger.jsonl"
        done
    fi
    jq -s '.' "$d/ledger.jsonl" > "$d/ledger.json"
    local_store "$repo" "$head" "$d"
    jq -n --arg repo "$repo" --argjson pr "$pr" --arg head "$head" \
        --argjson final "$final" --argjson merged "$merged" --rawfile body "$body" \
        --slurpfile hosted "$d/hosted.json" --slurpfile runs "$d/runs.json" \
        --slurpfile sig "$d/statuses.json" --slurpfile ledger "$d/ledger.json" \
        --slurpfile records "$d/records.json" --slurpfile plan "$d/plan.json" \
        --slurpfile results "$d/results.json" --slurpfile suites "$d/suites.json" \
        --slurpfile store "$d/store.json" "$CLASSIFY_JQ" > "$out" \
        || unclassifiable "$repo" "$pr" "$head" "the classification could not run" > "$out"
}

# unclassifiable <repo> <pr> <head> <why>: the verdict object for a head
# that could not be judged.
unclassifiable() {
    jq -n --arg repo "$1" --argjson pr "${2:-null}" --arg head "$3" --arg why "$4" \
        '{schema: "shirabe-verified-once/v1", repository: $repo, pr: $pr, head: $head,
          verdict: ("unclassifiable: " + $why), exit: 2, findings: [], checks: [], sources: []}'
}

# print_head <verdict json>: the text form of one head's verdict.
print_head() {
    jq -r '
        "\(.repository)#\(.pr // "?") at \(.head[0:12]): \(.verdict)",
        (if .hosted then "  hosted: \(.hosted.runs) run(s), jobs " + ((.hosted.jobs // {}) | to_entries
            | map("\(.key) \(.value)") | join(", ") | if . == "" then "none" else . end) else empty end),
        (.findings[]? | "  \(.kind)\(if .cause then " (" + .cause + ")" else "" end): \(.detail)"),
        (.checks[]? | select(.check | startswith("local:")) | "  local-only check \(.check | ltrimstr("local:")) on \(.platform): ran \(.local)x"),
        (.sources[]? | "  source: \(.)")' "$1"
}

if [ "$MODE" = pr ]; then
    REPO=$(printf '%s' "$REPOS" | tr -d ' ')
    if ! gh_get "repos/$REPO/pulls/$PR" > "$WORK/pr.json" 2>> "$WORK/gh.err"; then
        unclassifiable "$REPO" "$PR" "" "a GitHub read failed: repos/$REPO/pulls/$PR" > "$WORK/v.json"
    else
        HEAD=$(jq -r '.head.sha // empty' "$WORK/pr.json")
        jq -r '.body // ""' "$WORK/pr.json" > "$WORK/body.txt"
        MERGED=$(jq '.merged_at != null' "$WORK/pr.json")
        if [ -z "$HEAD" ]; then
            unclassifiable "$REPO" "$PR" "" "the pull request has no head" > "$WORK/v.json"
        else
            classify_head "$REPO" "$PR" "$HEAD" true "$MERGED" "$WORK/body.txt" "$WORK/v.json"
        fi
    fi
    jq "$REDACT_JQ" "$WORK/v.json" > "$WORK/out.json"
    if [ "$JSON" = 1 ]; then
        cat "$WORK/out.json"
    else
        print_head "$WORK/out.json"
    fi
    exit "$(jq -r '.exit // 2' "$WORK/out.json")"
fi

# --- report ---------------------------------------------------------------

WINDOW=">=$SINCE"
[ -z "$UNTIL" ] || WINDOW="$SINCE..$UNTIL"
WINDOW_Q=$(printf '%s' "$WINDOW" | sed -e 's/>/%3E/g' -e 's/=/%3D/g')
: > "$WORK/heads.jsonl"
for REPO in $REPOS; do
    rd="$WORK/r-${REPO%%/*}-${REPO##*/}"
    mkdir -p "$rd"
    if ! gh_pages "repos/$REPO/actions/runs?event=pull_request&created=$WINDOW_Q" workflow_runs "$rd/runs.json"; then
        echo "$PROG: a GitHub read failed: $(cat "$WORK/failed")" >&2
        exit 2
    fi
    if ! gh_pages "repos/$REPO/pulls?state=all&sort=updated&direction=desc" "" "$rd/pulls.json" \
        "(last.updated_at // \"\") < \"$SINCE\""; then
        echo "$PROG: a GitHub read failed: $(cat "$WORK/failed")" >&2
        exit 2
    fi
    # Every (pull request, head) pair: each run's head, and each pull request's
    # final head when it was updated in the window.
    jq -c --arg since "$SINCE" --arg until "$UNTIL" --slurpfile pulls "$rd/pulls.json" '
        ($pulls[0] | map({key: .head.sha, value: .}) | from_entries) as $byhead
        | ($pulls[0] | map({key: (.number | tostring), value: .}) | from_entries) as $bynum
        | ([.[] | {head: .head_sha, pr: (.pull_requests[0].number // $byhead[.head_sha].number // null)}]
           + [$pulls[0][] | select(.updated_at[0:10] >= $since and ($until == "" or .updated_at[0:10] <= $until))
              | {head: .head.sha, pr: .number}])
        | unique_by(.head) | .[]
        | . + {final: ((.pr != null) and ($bynum[(.pr | tostring)].head.sha == .head)),
               merged: ((.pr != null) and ($bynum[(.pr | tostring)].merged_at != null)),
               body: (if .pr != null then ($bynum[(.pr | tostring)].body // "") else "" end)}' \
        "$rd/runs.json" > "$rd/heads.jsonl"
    n=0
    while read -r line; do
        n=$((n + 1))
        printf '%s' "$line" | jq -r '.body' > "$rd/body.txt"
        classify_head "$REPO" "$(printf '%s' "$line" | jq '.pr')" "$(printf '%s' "$line" | jq -r '.head')" \
            "$(printf '%s' "$line" | jq '.final')" "$(printf '%s' "$line" | jq '.merged')" \
            "$rd/body.txt" "$rd/v-$n.json" < /dev/null
        cat "$rd/v-$n.json" >> "$WORK/heads.jsonl"
    done < "$rd/heads.jsonl"
done

jq -s --arg since "$SINCE" --arg until "$UNTIL" '
def median: sort | if length == 0 then null elif length % 2 == 1 then .[(length - 1) / 2]
    else ((.[length / 2 - 1] + .[length / 2]) / 2) end;
def ts: sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601;
def kind: .verdict | split(":")[0] | split(" ")[0];
def mins: if . == null then null else (. / 60 * 10 | round / 10) end;
def figures:
  (map(select(.hosted.first_run_at != null and .hosted.last_job_end_at != null)
       | {day: .hosted.first_run_at[0:10],
          wait: ((.hosted.last_job_end_at | ts) - (.hosted.first_run_at | ts)),
          excess: (((.hosted.last_job_end_at | ts) - (.hosted.first_run_at | ts)) - (.hosted.longest_job_secs // 0))})) as $w
  | ($w | group_by(.day) | map(length)) as $counts
  | ($counts | median) as $m
  | ($w | group_by(.day) | map(select(length >= ($m // 0))) | map(.[0].day)) as $busy
  | ($w | map(select(.day as $d | $busy | index($d)))) as $bw
  | {heads: length,
     verdicts: (group_by(kind) | map({key: .[0] | kind, value: length}) | from_entries),
     causes: (map(select(.cause != null)) | group_by(.cause) | map({key: .[0].cause, value: length}) | from_entries),
     busy_day_threshold: $m, busy_days: ($busy | length), days: ($counts | length),
     busy_day_median_wait_min: ($bw | map(.wait) | median | mins),
     busy_day_median_excess_min: ($bw | map(.excess) | median | mins),
     all_days_median_wait_min: ($w | map(.wait) | median | mins),
     all_days_median_excess_min: ($w | map(.excess) | median | mins),
     hosted_jobs: (map(.hosted.jobs // {} | to_entries[]) | group_by(.key) | map({key: .[0].key, value: (map(.value) | add)}) | from_entries),
     hosted_minutes: (map(.hosted.secs // {} | to_entries[]) | group_by(.key) | map({key: .[0].key, value: (map(.value) | add | mins)}) | from_entries),
     merged_final_missed: (map(select(.final == true and .merged == true and kind == "missed")) | map(.pr))};
{schema: "shirabe-verified-once-report/v1", since: $since, until: (if $until == "" then null else $until end),
 repositories: (group_by(.repository) | map({key: .[0].repository, value: figures}) | from_entries),
 all: figures,
 heads: map({repository, pr, head, verdict, cause, final, merged})}
| . + {week: (
    (.all.verdicts.once // 0) as $once | (.all.verdicts.none // 0) as $none
    | {heads: .all.heads, repositories: (.repositories | length),
       once_share: (if (.all.heads - $none) > 0 then ($once / (.all.heads - $none) * 1000 | round / 10) else null end),
       both_sides_route: (.all.causes["both-sides-route"] // 0),
       merged_final_missed: (.all.merged_final_missed | length)}
    | . + {pass: (.heads >= 20 and .repositories >= 2 and (.once_share // 0) >= 95
                 and .both_sides_route == 0 and .merged_final_missed == 0)})}' \
    "$WORK/heads.jsonl" | jq "$REDACT_JQ" > "$WORK/report.json"

if [ "$JSON" = 1 ]; then
    cat "$WORK/report.json"
    exit 0
fi
jq -r '
def line($name; $f):
  "\($name): \($f.heads) heads; " + ($f.verdicts | to_entries | map("\(.key) \(.value)") | join(", ")),
  (if ($f.causes | length) > 0 then "  causes: " + ($f.causes | to_entries | map("\(.key) \(.value)") | join(", ")) else empty end),
  "  busy days (\($f.busy_days) of \($f.days), at least \($f.busy_day_threshold // 0) heads): median wait \($f.busy_day_median_wait_min // "n/a") min, over the longest job \($f.busy_day_median_excess_min // "n/a") min",
  "  all days: median wait \($f.all_days_median_wait_min // "n/a") min, over the longest job \($f.all_days_median_excess_min // "n/a") min",
  "  hosted jobs: " + ($f.hosted_jobs | to_entries | map("\(.key) \(.value) (\($f.hosted_minutes[.key] // 0) min)") | join(", ") | if . == "" then "none" else . end);
"verified-once report since \(.since)\(if .until then " until " + .until else "" end) (UTC)",
(.repositories | to_entries[] as $r | line($r.key; $r.value)),
line("all repositories"; .all),
"week read: \(.week.heads) heads across \(.week.repositories) repositories, once \(.week.once_share // "n/a")% of heads not none, both-sides-route \(.week.both_sides_route), merged final heads missed \(.week.merged_final_missed): \(if .week.pass then "pass" else "not met" end)"' \
    "$WORK/report.json"
exit 0
