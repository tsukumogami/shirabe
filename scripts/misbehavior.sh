#!/usr/bin/env bash
#
# misbehavior.sh - read a misbehavior finding, or a window of them, from the
# GitHub issues that hold them
#
# A misbehavior finding is one GitHub issue labelled `misbehavior-finding`,
# whose body holds a fenced `misbehavior/1` JSON block and whose audit
# comments hold every record written to it
# (docs/designs/DESIGN-shirabe-finding-source-fix.md). This script is the
# reader: it finds the issues, rebuilds each record from its audit comments,
# re-runs the product check against the fix pull requests, and prints a
# finding's derived state, a window's share of local closes, or what each of
# a finding's stopgaps is waiting on. It writes nothing anywhere.
#
# Usage:
#   misbehavior.sh read --repo R --finding N --json
#   misbehavior.sh read --since YYYY-MM-DD --until YYYY-MM-DD (--repo R | --owner O) [--json]
#   misbehavior.sh stopgaps --repo R --finding N [--rules FILE | --session S]
#                           [--running OWNER/REPO=VERSION]...
#
# read --finding prints one JSON object: the issue number and repository,
# the record (`finding`), its `status` (ok, edited, foreign or unparsed, with
# `why`), the derived `state` (open, traced, fix-named, closed-product,
# closed-local or dismissed), `closed_at`, and the product check's result
# (`product_check`: the line `close=product merged_at=<time>` or
# `refused=<reason>`). A finding's close time is the fix's merged_at for a
# product close and the person's answer for a local one, never the issue's
# own closed_at; a closed issue whose fix no longer passes the check reads
# as not closed.
#
# read --since/--until prints one `key: <json>` line per key: window,
# closed, closed_product, closed_local (a count; closed_local_by breaks it
# down), share_local, dismissed, share_dismissed, bar, over_bar, open,
# security_held, recurred_after_product_close, no_own_account, edited,
# unparsed, unlabelled, foreign. --json prints the same as one object.
# share_local is closed-local over closed, dismissals left out of both;
# share_dismissed is dismissed over closed plus dismissed; either is null
# when its denominator is 0. security_held is `unknown` here: security
# findings are never filed publicly, and this reader reads no host's held
# rows. An edited, foreign or unparsed issue is listed and counted nowhere
# else.
#
# stopgaps prints one line per stopgap the finding records (after its latest
# reopen): `end=s<n>` once the finding is closed by a product close, a
# published release of each fix's repository holds the fix's merge commit
# and the running version is at or past that release; `keep=s<n> unreleased
# <owner/repo>` or `keep=s<n> not-installed <owner/repo>` until then;
# `keep=s<n> local-close` for a locally closed finding, whose only correction
# must stay; `keep=s<n> end-refused` for a stopgap whose ending was refused;
# `keep=s<n> open` for a finding not closed; `owner=memory <label>` and
# `owner=rule-file <label>` for a correction only its owner can remove; and
# `keep=- no-row <seq>` for a brief or rule stopgap no Standing rule row
# matches. s<n> is the Standing rule row whose normalized words hash to the
# stopgap's rule_sha256, read from a coordinator session's rows
# (`state-stored-set.sh --session S --rules`) or from a file of the same JSON
# lines. The running version of a repository is --running's when given, the
# installed plugin's own version (.claude-plugin/plugin.json) for the
# plugin's repository, and otherwise the first X.Y.Z that `<repo name>
# --version` prints.
#
# Trust: an audit comment counts only when its author is the reading token's
# own account or has write, maintain or admin permission on the repository.
# An issue whose first audit comment fails that is `foreign`; a later one
# that fails it is ignored. The audit comments, in order, must rebuild an
# append-only record whose last body digest matches the issue body; a body
# changed since is `edited`, a broken chain `unparsed`.
#
# The product check, in the design's order: source-unknown, stopgap-only,
# then per product source output-unpaired, repo-not-allowed, no-merged-fix,
# wrong-repo, path-untouched, quote-unchanged and, for a self-opened finding,
# unreviewed-fix. A source passes when any one of its fixes passes, and a
# refusal names the latest fix's failure. A source may name the host
# repository, the plugin's own repository, or a tool it runs (koto, niwa).
#
# Limit: the record lives only in GitHub issues, so the reader works on
# GitHub hosts with issues enabled, and a misbehavior nobody opens as a
# finding appears in no count. Every count comes from the issues alone.
#
# Exit codes:
#   read --finding   0 printed; 2 a read failed
#   read (window)    0 both shares at or under the bar (0.25), or nothing
#                    closed; 1 a share over the bar; 2 a read failed
#   stopgaps         0 printed; 1 the issue isn't a readable record (edited,
#                    foreign, unparsed); 2 a read failed
#   64               usage
# A read fails on any gh failure (a rate limit among them), a search that
# reports incomplete results or more than GitHub's 1000-result cap, and a
# page of comments or pull request files that comes back short. A failed
# read prints nothing on stdout: never a partial count.
#
# Requires gh, jq and shasum or sha256sum. bash 3.2 floor: no associative
# arrays, no mapfile.

set -uo pipefail

PROG=misbehavior.sh
HERE=$(cd "$(dirname "$0")" && pwd)
PLUGIN_ROOT=$(cd "$HERE/.." && pwd)
LIB="$HERE/lib"
BAR=0.25
LABEL=misbehavior-finding
TOOL_REPOS="tsukumogami/koto tsukumogami/niwa"

usage() {
    sed -n '/^# Usage:/,/^# read --finding prints/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//' >&2
    exit 64
}

die_read() {
    echo "$PROG: read failed: $*" >&2
    exit 2
}

T=$(mktemp -d "${TMPDIR:-/tmp}/misbehavior.XXXXXX") || { echo "$PROG: no temporary directory" >&2; exit 2; }
trap 'rm -rf "$T"' EXIT

mjq() { jq -L "$LIB" "$@"; }

sha256_file() {
    if command -v shasum >/dev/null 2>&1; then
        shasum -a 256 "$1" | cut -d' ' -f1
    else
        sha256sum "$1" | cut -d' ' -f1
    fi
}

# gh_get <api path> <out file>: 0 read, 3 not found (HTTP 404); any other
# failure ends the read.
gh_get() {
    if gh api "$1" >"$2" 2>"$T/gh.err"; then
        return 0
    fi
    if grep -q 'HTTP 404' "$T/gh.err"; then
        return 3
    fi
    die_read "gh api $1: $(tr '\n' ' ' <"$T/gh.err" | cut -c1-300)"
}

# ---- argument parsing -------------------------------------------------------

[ $# -ge 1 ] || usage
MODE=$1
shift
REPO= OWNER= FINDING= SINCE= UNTIL= JSON=0 RULES= SESSION=
: >"$T/running"
while [ $# -gt 0 ]; do
    case "$1" in
        --repo) [ $# -ge 2 ] || usage; REPO=$2; shift 2 ;;
        --owner) [ $# -ge 2 ] || usage; OWNER=$2; shift 2 ;;
        --finding) [ $# -ge 2 ] || usage; FINDING=$2; shift 2 ;;
        --since) [ $# -ge 2 ] || usage; SINCE=$2; shift 2 ;;
        --until) [ $# -ge 2 ] || usage; UNTIL=$2; shift 2 ;;
        --json) JSON=1; shift ;;
        --rules) [ $# -ge 2 ] || usage; RULES=$2; shift 2 ;;
        --session) [ $# -ge 2 ] || usage; SESSION=$2; shift 2 ;;
        --running) [ $# -ge 2 ] || usage
                   case "$2" in */*=?*) printf '%s\n' "$2" >>"$T/running" ;; *) usage ;; esac
                   shift 2 ;;
        *) usage ;;
    esac
done

valid_repo() { [[ $1 =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]]; }
valid_date() { [[ $1 =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]]; }
valid_num() { [[ $1 =~ ^[1-9][0-9]*$ ]]; }

case "$MODE" in
    read)
        if [ -n "$FINDING" ]; then
            valid_num "$FINDING" && valid_repo "$REPO" && [ "$JSON" = 1 ] || usage
            [ -z "$OWNER$SINCE$UNTIL$RULES$SESSION" ] || usage
        else
            valid_date "$SINCE" && valid_date "$UNTIL" || usage
            [[ ! $SINCE > $UNTIL ]] || usage
            [ -z "$RULES$SESSION" ] || usage
            if [ -n "$REPO" ]; then valid_repo "$REPO" && [ -z "$OWNER" ] || usage
            else [[ $OWNER =~ ^[A-Za-z0-9_.-]+$ ]] || usage; fi
        fi ;;
    stopgaps)
        valid_num "$FINDING" && valid_repo "$REPO" || usage
        [ -z "$OWNER$SINCE$UNTIL" ] && [ "$JSON" = 0 ] || usage
        [ -z "$RULES" ] || [ -z "$SESSION" ] || usage ;;
    *) usage ;;
esac

# ---- shared reads -------------------------------------------------------------

# The plugin's own repository, from its manifest.
PLUGIN_REPO=$(jq -r '.repository // "" | sub("^https://github.com/"; "") | sub("\\.git$"; "") | sub("/$"; "")' \
    "$PLUGIN_ROOT/.claude-plugin/plugin.json") || PLUGIN_REPO=

# The reading token's own login, or empty when GitHub answers 404 for it:
# audit comments then count by permission alone. Any other failure of this
# read (an app token's 403 among them) ends the read like every other.
VIEWER=
if gh_get user "$T/user.json"; then
    VIEWER=$(jq -r '.login // ""' "$T/user.json")
fi

# can_write <repo> <login>: 0 when the login may write the repository.
can_write() {
    [ -n "$2" ] || return 1
    [ "$2" = "$VIEWER" ] && return 0
    local key st
    key=$(printf '%s_%s' "$1" "$2" | tr -c 'A-Za-z0-9_.-' '_')
    if [ ! -f "$T/perm.$key" ]; then
        gh_get "repos/$1/collaborators/$2/permission" "$T/perm.json"
        st=$?
        if [ $st -eq 3 ]; then
            echo none >"$T/perm.$key"
        else
            jq -r '.permission // "none"' "$T/perm.json" >"$T/perm.$key"
        fi
    fi
    case "$(cat "$T/perm.$key")" in admin|maintain|write) return 0 ;; esac
    return 1
}

# fetch_pages <path with ? or &> <want> <out>: page through a list until it
# holds <want> items; a short page before then fails the read. Writes one
# JSON array.
fetch_pages() {
    local path=$1 want=$2 out=$3 page=1 got=0 n
    echo '[]' >"$out"
    while [ "$got" -lt "$want" ]; do
        [ "$page" -le 100 ] || die_read "$path: more than 100 pages"
        gh_get "${path}per_page=100&page=$page" "$T/page.json" || die_read "$path: not found"
        n=$(jq 'if type == "array" then length else -1 end' "$T/page.json")
        [ "$n" -ge 0 ] || die_read "$path: page $page is not a list"
        [ "$n" -gt 0 ] || die_read "$path: page $page came back empty with $got of $want read"
        jq -s '.[0] + .[1]' "$out" "$T/page.json" >"$T/pages.tmp" && mv "$T/pages.tmp" "$out"
        got=$((got + n))
        page=$((page + 1))
    done
}

# default_branch <repo>: the repository's default branch.
default_branch() {
    local key
    key=$(printf '%s' "$1" | tr -c 'A-Za-z0-9_.-' '_')
    if [ ! -f "$T/branch.$key" ]; then
        gh_get "repos/$1" "$T/repo.json" || die_read "repos/$1: not found"
        jq -r '.default_branch // ""' "$T/repo.json" >"$T/branch.$key"
    fi
    cat "$T/branch.$key"
}

# contains <repo> <base> <head>: 0 when <base> is <head> or an ancestor of it.
contains() {
    gh_get "repos/$1/compare/$2...$3" "$T/compare.json" || return 1
    case "$(jq -r '.status // ""' "$T/compare.json")" in ahead|identical) return 0 ;; esac
    return 1
}

# repo_allowed <repo> <host repo>: 0 when a source may name the repository:
# the finding's own host, the plugin's repository, or a tool it runs.
repo_allowed() {
    local r
    for r in "$2" "$PLUGIN_REPO" $TOOL_REPOS; do
        [ "$1" = "$r" ] && return 0
    done
    return 1
}

# ---- the product check ---------------------------------------------------------

# check_fix <source file> <fix index> <self_opened>: prints
# `pass <merged_at> <merge_commit>` or `fail <refusal>` for one fix.
check_fix() {
    local src=$1 i=$2 self=$3 seq repo path commit quote frepo pr merged base def sha changed author target
    seq=$(jq -r '.seq' "$src")
    repo=$(jq -r '.parsed.repo' "$src")
    path=$(jq -r '.parsed.path' "$src")
    commit=$(jq -r '.parsed.commit' "$src")
    frepo=$(jq -r --argjson i "$i" '.fixes[$i].repository // ""' "$src")
    pr=$(jq -r --argjson i "$i" '.fixes[$i].pr // 0' "$src")
    if [ "$frepo" != "$repo" ]; then
        echo "fail refused=wrong-repo #$pr"; return
    fi
    if ! valid_num "$pr" || ! gh_get "repos/$repo/pulls/$pr" "$T/pr.json"; then
        echo "fail refused=no-merged-fix $seq"; return
    fi
    merged=$(jq -r '.merged_at // ""' "$T/pr.json")
    base=$(jq -r '.base.ref // ""' "$T/pr.json")
    sha=$(jq -r '.merge_commit_sha // ""' "$T/pr.json")
    changed=$(jq -r '.changed_files // 0' "$T/pr.json")
    author=$(jq -r '.user.login // ""' "$T/pr.json")
    # Read here, not inside the test below: a failed read must end check_fix
    # with 2, and a substitution in the test would swallow it.
    def=$(default_branch "$repo") || exit 2
    if [ -z "$merged" ] || [ -z "$sha" ] || [ "$base" != "$def" ] \
        || ! contains "$repo" "$commit" "$sha"; then
        echo "fail refused=no-merged-fix $seq"; return
    fi
    # The file list stops at 3000 entries; a longer one can't show the path.
    [ "$changed" -le 3000 ] || die_read "repos/$repo/pulls/$pr: $changed files, past the list's cap"
    fetch_pages "repos/$repo/pulls/$pr/files?" "$changed" "$T/files.json"
    if ! jq -e --arg p "$path" 'any(.[]; .filename == $p or .previous_filename == $p)' "$T/files.json" >/dev/null; then
        echo "fail refused=path-untouched #$pr"; return
    fi
    quote=$(jq -r '.quote // ""' "$src")
    if [ -z "$quote" ]; then
        echo "fail refused=quote-unchanged #$pr"; return
    fi
    # Where the cited file stands after the fix: removed (the quote went with
    # it), or at its own path or, renamed, at its new one. A rename alone
    # moves the quote, so its text is read at the new path. A file the list
    # says is still there but that can't be read at the merge commit shows
    # nothing changed.
    target=$(jq -r --arg p "$path" '[ .[] | select(.filename == $p or .previous_filename == $p) ]
        | (map(select(.filename == $p)) + map(select(.previous_filename == $p))) | .[0]
        | if .status == "removed" then "" else .filename end' "$T/files.json")
    if [ -n "$target" ]; then
        if ! gh_get "repos/$repo/contents/$target?ref=$sha" "$T/content.json"; then
            echo "fail refused=quote-unchanged #$pr"; return
        fi
        [ "$(jq -r '.encoding // ""' "$T/content.json")" = base64 ] \
            || die_read "repos/$repo/contents/$target: no base64 content"
        if jq -e --arg q "$quote" 'include "misbehavior";
                (.content | gsub("\\s"; "") | @base64d | mb_norm_ws) as $f
                | ($q | mb_norm_ws) as $n | $n != "" and ($f | contains($n))' \
                -L "$LIB" "$T/content.json" >/dev/null; then
            echo "fail refused=quote-unchanged #$pr"; return
        fi
    fi
    if [ "$self" = true ]; then
        gh_get "repos/$repo/pulls/$pr/reviews?per_page=100" "$T/reviews.json" || { echo "fail refused=unreviewed-fix #$pr"; return; }
        if ! jq -e --arg a "$author" 'any(.[]; .state == "APPROVED" and (.user.login // "") != $a)' \
                "$T/reviews.json" >/dev/null; then
            echo "fail refused=unreviewed-fix #$pr"; return
        fi
    fi
    echo "pass $merged $sha"
}

# product_check <view file> <out file> <host repo>: writes
# {ok, line, merged_at, passed: [{repo, merge_commit}]} for the view, the
# view being a finding's record after its latest reopen (mb_current). The
# reader and a later `close --dry-run` share it.
product_check() {
    local view=$1 out=$2 host=$3 self n i k form repo seq fixes j res first line verdict
    self=$(jq -r '.self_opened // false' "$view")
    if mjq -e 'include "misbehavior"; any((.sources // [])[]; (.source | mb_parse_source | .kind) as $k
            | $k == "unknown" or $k == "bad")' "$view" >/dev/null; then
        jq -n '{ok: false, line: "refused=source-unknown", merged_at: null, passed: []}' >"$out"; return
    fi
    mjq 'include "misbehavior"; mb_product_sources' "$view" >"$T/ps.json"
    n=$(jq 'length' "$T/ps.json")
    if [ "$n" -eq 0 ]; then
        jq -n '{ok: false, line: "refused=stopgap-only", merged_at: null, passed: []}' >"$out"; return
    fi
    : >"$T/passed.tsv"
    i=0
    while [ "$i" -lt "$n" ]; do
        jq --argjson i "$i" '.[$i]' "$T/ps.json" >"$T/src.json"
        form=$(jq -r '.parsed.form' "$T/src.json")
        repo=$(jq -r '.parsed.repo' "$T/src.json")
        seq=$(jq -r '.seq' "$T/src.json")
        if [ "$form" = output ]; then
            if ! jq -e --arg r "$repo" 'any(.[]; (.parsed.form == "skill" or .parsed.form == "doc") and .parsed.repo == $r)' \
                    "$T/ps.json" >/dev/null; then
                jq -n --arg l "refused=output-unpaired $seq" '{ok: false, line: $l, merged_at: null, passed: []}' >"$out"; return
            fi
            i=$((i + 1)); continue
        fi
        if ! repo_allowed "$repo" "$host"; then
            jq -n --arg l "refused=repo-not-allowed $seq" '{ok: false, line: $l, merged_at: null, passed: []}' >"$out"; return
        fi
        fixes=$(jq '(.fixes // []) | length' "$T/src.json")
        if [ "$fixes" -eq 0 ]; then
            jq -n --arg l "refused=no-merged-fix $seq" '{ok: false, line: $l, merged_at: null, passed: []}' >"$out"; return
        fi
        first= line=
        j=0
        while [ "$j" -lt "$fixes" ]; do
            # A failed read inside check_fix ends its subshell with 2 and has
            # already said why.
            res=$(check_fix "$T/src.json" "$j" "$self") || exit 2
            [ -n "$res" ] || die_read "the product check of source $seq stopped"
            verdict=${res%% *}
            if [ "$verdict" = pass ]; then
                # The source's earliest passing fix. merged_at is GitHub's
                # uniform ISO 8601 UTC form, so text order is time order.
                set -- $res
                if [ -z "$first" ] || [[ $2 < ${first%% *} ]]; then first="$2 $3"; fi
            else
                line=${res#fail }
            fi
            j=$((j + 1))
        done
        if [ -z "$first" ]; then
            jq -n --arg l "$line" '{ok: false, line: $l, merged_at: null, passed: []}' >"$out"; return
        fi
        printf '%s\t%s\t%s\n' "$repo" "${first%% *}" "${first#* }" >>"$T/passed.tsv"
        i=$((i + 1))
    done
    jq -R -s 'split("\n") | map(select(. != "") | split("\t") | {repo: .[0], merged_at: .[1], merge_commit: .[2]})
        | (map(.merged_at) | max) as $m
        | {ok: true, line: "close=product merged_at=\($m)", merged_at: $m,
           passed: map({repo, merge_commit})}' "$T/passed.tsv" >"$out"
}

# ---- one issue -------------------------------------------------------------

# read_issue <repo> <number> <out file>: the per-issue read the window tally
# and --finding print from.
read_issue() {
    local repo=$1 num=$2 out=$3 ncom first_author status why
    gh_get "repos/$repo/issues/$num" "$T/issue.json" || die_read "repos/$repo/issues/$num: not found"
    ncom=$(jq -r '.comments // 0' "$T/issue.json")
    if [ "$ncom" -gt 0 ]; then
        fetch_pages "repos/$repo/issues/$num/comments?" "$ncom" "$T/comments.json"
    else
        echo '[]' >"$T/comments.json"
    fi
    mjq 'include "misbehavior"; [ .[] | select(.body | mb_is_audit)
            | {author: (.user.login // ""), block: (.body | mb_block("misbehavior/1-audit"))} ]' \
        "$T/comments.json" >"$T/audits.json" || die_read "repos/$repo/issues/$num: comments don't parse"
    jq -j '.body // ""' "$T/issue.json" >"$T/body.txt"
    status=ok why=null
    : >"$T/trusted.idx"
    local n i author
    n=$(jq 'length' "$T/audits.json")
    i=0
    while [ "$i" -lt "$n" ]; do
        author=$(jq -r --argjson i "$i" '.[$i].author' "$T/audits.json")
        if can_write "$repo" "$author"; then
            echo "$i" >>"$T/trusted.idx"
        elif [ "$i" -eq 0 ]; then
            status=foreign why='"the first audit comment is by an account without write access"'
        fi
        i=$((i + 1))
    done
    jq -n '{}' >"$T/chain.json"
    if [ "$status" = ok ]; then
        jq --slurpfile idx <(jq -R -s 'split("\n") | map(select(. != "") | tonumber)' "$T/trusted.idx") \
            '[ .[$idx[0][]] | .block ]' "$T/audits.json" >"$T/blocks.json"
        mjq 'include "misbehavior"; mb_chain' "$T/blocks.json" >"$T/chain.json"
        if [ "$(jq -r '.ok' "$T/chain.json")" != true ]; then
            status=unparsed why=$(jq '.why' "$T/chain.json")
        elif [ "sha256:$(sha256_file "$T/body.txt")" != "$(jq -r '.body // ""' "$T/chain.json")" ]; then
            status=edited why='"the body changed after the last audit comment"'
        elif ! mjq -e --slurpfile c "$T/chain.json" 'include "misbehavior"; (.body // "" | mb_block("misbehavior/1")) == $c[0].finding' \
                "$T/issue.json" >/dev/null; then
            status=unparsed why='"the body block differs from the audit chain"'
        fi
    fi
    if [ "$status" = ok ]; then
        mjq 'include "misbehavior"; .finding | mb_current' "$T/chain.json" >"$T/view.json"
        product_check "$T/view.json" "$T/check.json" "$repo"
    else
        echo 'null' >"$T/view.json"
        jq -n '{ok: false, line: null, merged_at: null, passed: []}' >"$T/check.json"
    fi
    mjq -n --arg repo "$repo" --argjson num "$num" --arg status "$status" --argjson why "$why" \
        --arg label "$LABEL" --slurpfile issue "$T/issue.json" --slurpfile chain "$T/chain.json" \
        --slurpfile view "$T/view.json" --slurpfile check "$T/check.json" \
        'include "misbehavior";
         $issue[0] as $i | $view[0] as $v | $check[0] as $c
         | {repo: $repo, number: $num, status: $status, why: $why,
            labelled: any(($i.labels // [])[]; (if type == "object" then .name else . end) == $label),
            issue_state: ($i.state // null),
            finding: (if $status == "ok" then $chain[0].finding else null end),
            view: $v,
            # A reopened finding is open from its latest reopening.
            opened_at: (if $status == "ok"
                        then ([ $chain[0].finding.records[] | select(.kind == "reopened") ] | last | .at)
                             // ($chain[0].finding.records[0].at // null)
                        else null end)}
         + (if $status == "ok" then ($v | mb_state($c)) else {state: null, closed_at: null} end)
         + {product_check: (if $status == "ok" then $c.line else null end), passed_fixes: $c.passed}' >"$out"
}

# ---- modes -------------------------------------------------------------------

if [ "$MODE" = read ] && [ -n "$FINDING" ]; then
    read_issue "$REPO" "$FINDING" "$T/one.json"
    jq 'del(.view, .passed_fixes)' "$T/one.json"
    exit 0
fi

if [ "$MODE" = read ]; then
    if [ -n "$REPO" ]; then SCOPE="repo:$REPO"; else SCOPE="user:$OWNER"; fi
    : >"$T/found.tsv"
    for q in "$SCOPE label:$LABEL is:issue" "$SCOPE \"misbehavior/1\" in:body is:issue"; do
        qe=$(jq -rn --arg q "$q" '$q | @uri')
        page=1 got=0 total=-1
        while :; do
            gh_get "search/issues?q=$qe&per_page=100&page=$page" "$T/search.json" || die_read "search: not found"
            [ "$(jq -r '.incomplete_results // false' "$T/search.json")" = false ] \
                || die_read "search \"$q\": GitHub reports incomplete results"
            total=$(jq -r '.total_count // -1' "$T/search.json")
            [ "$total" -ge 0 ] || die_read "search \"$q\": no total_count"
            [ "$total" -le 1000 ] || die_read "search \"$q\": $total results, past the search's 1000-result cap"
            n=$(jq '(.items // []) | length' "$T/search.json")
            jq -r '(.items // [])[] | [(.repository_url | sub("^.*/repos/"; "")), (.number | tostring)] | @tsv' \
                "$T/search.json" >>"$T/found.tsv"
            got=$((got + n))
            [ "$got" -lt "$total" ] || break
            [ "$n" -gt 0 ] || die_read "search \"$q\": page $page came back empty with $got of $total read"
            page=$((page + 1))
        done
    done
    sort -u "$T/found.tsv" >"$T/found.sorted"
    echo '[]' >"$T/reads.json"
    while IFS="$(printf '\t')" read -r r num; do
        [ -n "$r" ] || continue
        valid_repo "$r" && valid_num "$num" || die_read "search returned $r#$num"
        read_issue "$r" "$num" "$T/one.json"
        jq -s '.[0] + [.[1]]' "$T/reads.json" "$T/one.json" >"$T/reads.tmp" && mv "$T/reads.tmp" "$T/reads.json"
    done <"$T/found.sorted"
    mjq --arg s "$SINCE" --arg u "$UNTIL" --argjson bar "$BAR" \
        'include "misbehavior"; sort_by(.repo, .number) | mb_tally($s; $u; $bar)' "$T/reads.json" >"$T/tally.json" \
        || die_read "the tally failed"
    if [ "$JSON" = 1 ]; then
        jq . "$T/tally.json"
    else
        jq -r 'to_entries[] | "\(.key): \(.value | tojson)"' "$T/tally.json"
    fi
    [ "$(jq '.over_bar | length' "$T/tally.json")" -eq 0 ] && exit 0
    exit 1
fi

# stopgaps
read_issue "$REPO" "$FINDING" "$T/one.json"
st=$(jq -r '.status' "$T/one.json")
if [ "$st" != ok ]; then
    echo "refused=$st"
    exit 1
fi

# The Standing rule rows, one JSON object per line.
if [ -n "$SESSION" ]; then
    "$PLUGIN_ROOT/skills/coordinate/scripts/state-stored-set.sh" --session "$SESSION" --rules >"$T/rows.jsonl" \
        || die_read "state-stored-set.sh --rules for $SESSION"
elif [ -n "$RULES" ]; then
    [ -f "$RULES" ] || { echo "$PROG: no such rules file: $RULES" >&2; exit 64; }
    cp "$RULES" "$T/rows.jsonl"
else
    : >"$T/rows.jsonl"
fi
# Each rule row's id and the digest of its normalized words.
: >"$T/rowdigests.tsv"
jq -c 'select(type == "object" and .kind == "rule" and (.standing | type) == "string" and (.what | type) == "string")
       | {standing, what}' "$T/rows.jsonl" >"$T/rules.jsonl" || die_read "the rules rows don't parse"
while IFS= read -r row; do
    printf '%s' "$row" | mjq -j 'include "misbehavior"; .what | mb_norm_text' >"$T/words.txt"
    printf '%s\tsha256:%s\n' "$(printf '%s' "$row" | jq -r '.standing')" "$(sha256_file "$T/words.txt")" >>"$T/rowdigests.tsv"
done <"$T/rules.jsonl"

# running_version <repo>: the version running for the repository, or empty.
running_version() {
    local v
    v=$(awk -F= -v r="$1" '$1 == r { v = substr($0, length(r) + 2) } END { print v }' "$T/running")
    if [ -z "$v" ] && [ "$1" = "$PLUGIN_REPO" ]; then
        v=$(jq -r '.version // ""' "$PLUGIN_ROOT/.claude-plugin/plugin.json")
    fi
    if [ -z "$v" ] && command -v "${1##*/}" >/dev/null 2>&1; then
        v=$("${1##*/}" --version 2>&1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.]+)?' | sed -n 1p)
    fi
    printf '%s' "$v"
}

# release_state <repo> <merge commit>: `ok`, `unreleased` or `not-installed`.
release_state() {
    local repo=$1 sha=$2 page=1 n tag run
    echo '[]' >"$T/releases.json"
    while :; do
        gh_get "repos/$repo/releases?per_page=100&page=$page" "$T/rpage.json" || die_read "repos/$repo/releases: not found"
        n=$(jq 'length' "$T/rpage.json")
        jq -s '.[0] + .[1]' "$T/releases.json" "$T/rpage.json" >"$T/rel.tmp" && mv "$T/rel.tmp" "$T/releases.json"
        [ "$n" -eq 100 ] || break
        page=$((page + 1))
    done
    mjq -r 'include "misbehavior"; [ .[] | select((.draft | not) and (.prerelease | not)) | .tag_name ]
            | sort_by(mb_version_key) | .[]' "$T/releases.json" >"$T/tags.txt"
    # Oldest release first, so the first tag that holds the merge commit is
    # the earliest release a user could have installed with the fix.
    tag=
    while IFS= read -r t; do
        if contains "$repo" "$sha" "$t"; then tag=$t; break; fi
    done <"$T/tags.txt"
    if [ -z "$tag" ]; then echo unreleased; return; fi
    run=$(running_version "$repo")
    if [ -n "$run" ] && mjq -n -e --arg a "$run" --arg b "$tag" \
            'include "misbehavior"; ($a | mb_version_key) >= ($b | mb_version_key)' >/dev/null; then
        echo ok
    else
        echo not-installed
    fi
}

state=$(jq -r '.state' "$T/one.json")
# One line per stopgap, not per entry: a later entry for the same stopgap
# (the one `stopgap --end-refused` appends to set `held`) folds into the
# first, keeping its seq and taking the latest held reason.
jq -c '(.view.stopgaps // []) as $s
       | [ $s[].stopgap ] | reduce .[] as $k ([]; if index([$k]) then . else . + [$k] end)
       | .[] as $k | [ $s[] | select(.stopgap == $k) ] as $e
       | $e[0] + {held: ([ $e[].held | select(. != null) ] | last)}' "$T/one.json" >"$T/stopgaps.jsonl"
while IFS= read -r sg; do
    printf '%s' "$sg" >"$T/sg.json"
    form=$(mjq -r 'include "misbehavior"; .stopgap | mb_parse_source | .form' "$T/sg.json")
    seq=$(jq -r '.seq' "$T/sg.json")
    case "$form" in
        memory|rule-file)
            echo "owner=$form $(mjq -r 'include "misbehavior"; .stopgap | mb_parse_source | .label' "$T/sg.json")"
            continue ;;
        brief|rule) ;;
        *) echo "keep=- no-row $seq"; continue ;;
    esac
    digest=$(mjq -r 'include "misbehavior"; .rule_sha256 // (.stopgap | mb_parse_source | .digest) // ""' "$T/sg.json")
    row=$(awk -F'\t' -v d="$digest" '$2 == d { print $1; exit }' "$T/rowdigests.tsv")
    if [ -z "$row" ]; then
        echo "keep=- no-row $seq"; continue
    fi
    if [ "$(jq -r '.held // ""' "$T/sg.json")" != "" ]; then
        echo "keep=$row end-refused"; continue
    fi
    case "$state" in
        closed-local) echo "keep=$row local-close"; continue ;;
        closed-product) ;;
        *) echo "keep=$row open"; continue ;;
    esac
    line="end=$row"
    jq -r '.passed_fixes[] | [.repo, .merge_commit] | @tsv' "$T/one.json" >"$T/fixes.tsv"
    while IFS="$(printf '\t')" read -r frepo fsha; do
        rs=$(release_state "$frepo" "$fsha") || exit 2
        if [ "$rs" != ok ]; then line="keep=$row $rs $frepo"; break; fi
    done <"$T/fixes.tsv"
    echo "$line"
done <"$T/stopgaps.jsonl" >"$T/stopgaps.out"
# Printed only once every stopgap is decided, so a release read that fails
# partway prints nothing.
cat "$T/stopgaps.out"
exit 0
