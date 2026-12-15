# unit-prs.sh -- the pull requests tied to a /coordinate unit, as GitHub has
# them now. Sourced, never run: the caller sets HERE and PROG and sources
# board-lib.sh first (bl_gh, the bounded read, and the argument patterns).
# off-path-facts.sh, state-holding.sh (--off-path, and --retire of a unit
# torn down outside the run) and state-confirm.sh's off_path_facts case read
# through it, so the check, the manager's write and the record step judge the
# same facts the same way.
#
# up_unit_prs <repo> <branch> <pr-cell> <out>: every pull request tied to the
# unit whose Holdings row has Repo <repo>, Branch <branch> and Pull request
# cell <pr-cell>, written to <out> as a JSON array of
#
#   {repo, number, state, draft, base, head_branch, head_oid, merge_commit,
#    merged_by, merged_at, on_default}
#
# sorted by number. Two reads make the list:
#
#   - the row's own pull request, when the cell links one
#     (`[#n](https://github.com/o/r/pull/n)`, state-common.sh lib_pr_link),
#     read with `gh pr view <n> --repo <o/r>`. The manager writes that cell,
#     so it is taken only when it names a pull request in <repo> whose head
#     is <branch> in <repo> itself; any other cell is a read that can't be
#     trusted;
#   - when the row has a branch, every pull request in <repo> whose head is
#     <branch> (`gh pr list --head <branch> --state all --limit 100`),
#     keeping only those whose head repository is <repo> itself
#     (isCrossRepository false): a fork's pull request from a branch of the
#     same name is someone else's work and never counts. A list of 100 may
#     be cut short, so it is a read that can't be trusted, as is a list that
#     leaves out the row's own pull request.
#
# The branch is checked against git's ref-name rules before any read. state
# is OPEN, MERGED or CLOSED; draft is the draft flag. on_default is false
# here; up_mark_default sets it. Every read is bl_gh's, under its deadline;
# nothing here writes.
#
# up_mark_default <out>: sets on_default on each MERGED record of <out> whose
# merge commit is on <repo>'s default branch (the comparison of the default
# branch with the merge commit reads behind or identical, the test
# board-lib.sh's bl_merge_compare applies), so a merge into another base
# never counts as landed. One read of the repository and one comparison per
# merge; a merged record without its merge commit and head as shas is a read
# that can't be trusted.
#
# Both return 0 read; 1 the facts can't be trusted (a cell that isn't the
# unit's, a read that failed or timed out, a record outside the shape asked
# for), with the reason in UP_WHY. Nothing defaults to a closing outcome.

# up_branch_ok <branch>: a branch name git would take (git check-ref-format
# --branch's rules on the characters board-lib.sh's branch pattern admits):
# no leading `-` or `.`, no `..`, `//`, `/.` or `@{`, no trailing `/`, `.` or
# `.lock`.
up_branch_ok() {
    bl_branch_ok "$1" || return 1
    case "$1" in -*|*/.*|*.|*.lock|*/.lock|*@\{*) return 1 ;; esac
    return 0
}

# The shape every pull request record must have, and the record it becomes.
UP_REC_JQ='def up_rec($r):
    select(type == "object" and (.number | type) == "number" and .number >= 1
        and (.state | IN("OPEN", "MERGED", "CLOSED")) and (.isDraft | type) == "boolean"
        and (.isCrossRepository | type) == "boolean"
        and (.baseRefName | type) == "string" and (.headRefName | type) == "string")
    | {repo: $r, number: .number, state: .state, draft: .isDraft, cross: .isCrossRepository,
       base: .baseRefName, head_branch: .headRefName, head_oid: (.headRefOid // "" | tostring),
       merge_commit: ((.mergeCommit // {}) | .oid? // "" | tostring),
       merged_by: ((.mergedBy // {}) | .login? // "" | tostring | if test("^[A-Za-z0-9][A-Za-z0-9-]{0,38}(\\[bot\\])?$") then . else "" end),
       merged_at: (.mergedAt // "" | tostring | if test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z$") then . else "" end),
       on_default: false};'
UP_FIELDS=number,state,isDraft,isCrossRepository,baseRefName,headRefName,headRefOid,mergeCommit,mergedBy,mergedAt
UP_LIMIT=100

# up_unit_prs <repo> <branch> <pr-cell> <out>
up_unit_prs() {
    local repo=$1 branch=$2 cell=$3 out=$4 d num= rec n
    UP_WHY=
    bl_repo_ok "$repo" || { UP_WHY="the holding's Repo [${repo:0:80}] is not owner/repo"; return 1; }
    if [ -n "$branch" ] && ! up_branch_ok "$branch"; then
        UP_WHY="the holding's Branch [${branch:0:80}] is not a branch name"; return 1
    fi
    d=$(mktemp -d "${TMPDIR:-/tmp}/unit-prs.XXXXXX") || { UP_WHY="cannot make a temporary directory"; return 1; }
    echo '[]' > "$d/own"
    if [ -n "$cell" ]; then
        if ! lib_pr_link "$cell" || ! bl_pr_ok "$LINK_NUM"; then
            UP_WHY="the holding's Pull request cell [${cell:0:120}] is not a pull request link"
            rm -rf "$d"; return 1
        fi
        if [ "$(printf '%s' "$LINK_REPO" | tr '[:upper:]' '[:lower:]')" != "$(printf '%s' "$repo" | tr '[:upper:]' '[:lower:]')" ]; then
            UP_WHY="the holding's Pull request cell names $LINK_REPO#$LINK_NUM, outside the unit's repository $repo"
            rm -rf "$d"; return 1
        fi
        num=$LINK_NUM
        if ! bl_gh "$d/pr" pr view "$num" --repo "$repo" --json "$UP_FIELDS"; then
            UP_WHY="$repo#$num could not be read ($(cat "$d/pr.fail" 2>/dev/null))"
            rm -rf "$d"; return 1
        fi
        rec=$(jq -c --argjson n "$num" --arg r "$repo" "$UP_REC_JQ"' up_rec($r) | select(.number == $n)' "$d/pr" 2>/dev/null)
        [ -n "$rec" ] || { UP_WHY="$repo#$num's record is not the shape asked for"; rm -rf "$d"; return 1; }
        if [ "$(printf '%s' "$rec" | jq -r '.cross')" != false ] \
            || [ "$(printf '%s' "$rec" | jq -r '.head_branch')" != "$branch" ]; then
            UP_WHY="the holding's Pull request cell names $repo#$num, whose head [$(printf '%s' "$rec" | jq -r 'if .cross then "a fork" else "" end') $(printf '%s' "$rec" | jq -r '.head_branch[0:80]')] is not the unit's branch [${branch:0:80}] in $repo"
            rm -rf "$d"; return 1
        fi
        printf '[%s]\n' "$rec" > "$d/own"
    fi
    echo '[]' > "$d/list"
    if [ -n "$branch" ]; then
        if ! bl_gh "$d/pl" pr list --repo "$repo" --head "$branch" --state all --limit "$UP_LIMIT" --json "$UP_FIELDS"; then
            UP_WHY="the pull requests from $repo's $branch could not be listed ($(cat "$d/pl.fail" 2>/dev/null))"
            rm -rf "$d"; return 1
        fi
        n=$(jq -r 'if type == "array" then length else "x" end' "$d/pl" 2>/dev/null)
        [[ $n =~ ^[0-9]+$ ]] || { UP_WHY="the pull requests from $repo's $branch are not a list"; rm -rf "$d"; return 1; }
        [ "$n" -lt "$UP_LIMIT" ] || { UP_WHY="the pull requests from $repo's $branch came back $n long, so the list may be cut short"; rm -rf "$d"; return 1; }
        jq -c --arg r "$repo" "$UP_REC_JQ"' [.[] | up_rec($r)]' "$d/pl" > "$d/list" 2>/dev/null \
            && [ "$(jq length "$d/list")" = "$n" ] \
            || { UP_WHY="a pull request from $repo's $branch is not the shape asked for"; rm -rf "$d"; return 1; }
        # The unit's own: from its own repository and its own branch.
        jq -c --arg b "$branch" '[.[] | select(.cross == false and .head_branch == $b)]' "$d/list" > "$d/l2" && mv "$d/l2" "$d/list" \
            || { UP_WHY="cannot filter the pull requests read"; rm -rf "$d"; return 1; }
        if [ -n "$num" ] && ! jq -e --argjson n "$num" 'any(.[]; .number == $n)' "$d/list" >/dev/null; then
            UP_WHY="the pull requests from $repo's $branch leave out the holding's own $repo#$num"
            rm -rf "$d"; return 1
        fi
    fi
    # The row's own record wins over its list entry: it was read on its own.
    jq -c -s '(.[0] + .[1]) | group_by(.number) | map(.[0] | del(.cross))' "$d/own" "$d/list" > "$out" 2>/dev/null \
        || { UP_WHY="cannot write the pull requests read"; rm -rf "$d"; return 1; }
    rm -rf "$d"
}

# up_mark_default <out>
up_mark_default() {
    local f=$1 d def mc st n num head repo
    UP_WHY=
    n=$(jq '[.[] | select(.state == "MERGED")] | length' "$f" 2>/dev/null) || { UP_WHY="cannot read the pull requests read"; return 1; }
    [ "$n" -gt 0 ] || return 0
    d=$(mktemp -d "${TMPDIR:-/tmp}/unit-prs.XXXXXX") || { UP_WHY="cannot make a temporary directory"; return 1; }
    repo=$(jq -r '[.[] | select(.state == "MERGED")][0].repo' "$f")
    if ! bl_gh "$d/repo" api --method GET "repos/$repo"; then
        UP_WHY="$repo could not be read ($(cat "$d/repo.fail" 2>/dev/null))"
        rm -rf "$d"; return 1
    fi
    def=$(jq -r '.default_branch // ""' "$d/repo" 2>/dev/null)
    bl_branch_ok "$def" || { UP_WHY="$repo's default branch [${def:0:80}] is not a branch name"; rm -rf "$d"; return 1; }
    cp "$f" "$d/prs"
    while IFS='	' read -r num mc head; do
        if ! bl_sha_ok "$mc" || ! bl_sha_ok "$head"; then
            UP_WHY="$repo#$num is merged with no merge commit or head sha"
            rm -rf "$d"; return 1
        fi
        if ! bl_gh "$d/cmp" api --method GET "repos/$repo/compare/$def...$mc"; then
            UP_WHY="the comparison of $repo's $def with #$num's merge commit could not be read ($(cat "$d/cmp.fail" 2>/dev/null))"
            rm -rf "$d"; return 1
        fi
        st=$(jq -r '.status // ""' "$d/cmp" 2>/dev/null)
        case "$st" in
            behind|identical)
                jq -c --argjson n "$num" 'map(if .number == $n then .on_default = true else . end)' "$d/prs" > "$d/p2" && mv "$d/p2" "$d/prs" \
                    || { UP_WHY="cannot mark #$num"; rm -rf "$d"; return 1; } ;;
            ahead|diverged) ;;
            *) UP_WHY="the comparison of $repo's $def with #$num's merge commit reads [${st:0:40}]"; rm -rf "$d"; return 1 ;;
        esac
    done < <(jq -r '.[] | select(.state == "MERGED") | [.number, .merge_commit, .head_oid] | @tsv' "$f")
    mv "$d/prs" "$f" || { UP_WHY="cannot write the pull requests read"; rm -rf "$d"; return 1; }
    rm -rf "$d"
}

# up_read <repo> <branch> <pr-cell> <out>: up_unit_prs, then up_mark_default.
up_read() { up_unit_prs "$@" && up_mark_default "$4"; }

# up_outcome <prs-file>: the outcome the pull requests give, printed:
# open-pr when any of them is open or a draft (it is refused, whatever else
# merged), else landed when one merged onto the default branch. Anything else
# prints nothing and returns 1; the other outcomes come with the exit's later
# rows.
up_outcome() {
    if jq -e 'any(.[]; .state == "OPEN")' "$1" >/dev/null 2>&1; then echo open-pr; return 0; fi
    jq -e 'any(.[]; .state == "MERGED" and .on_default)' "$1" >/dev/null 2>&1 || return 1
    echo landed
}

# up_open_list <prs-file>: the open pull requests, `<repo>#<n>` (with
# ` (draft)` after a draft), comma separated.
up_open_list() {
    jq -r '[.[] | select(.state == "OPEN") | "\(.repo)#\(.number)\(if .draft then " (draft)" else "" end)"] | join(", ")' "$1"
}

# up_fingerprint <prs-file>: what the outcome rests on, one line: each pull
# request's number, state, draft flag, merge commit and whether it is on the
# default branch. Two reads that differ here are two different sets of facts.
up_fingerprint() {
    jq -c 'map([.repo, .number, .state, .draft, .merge_commit, .on_default]) | sort' "$1"
}
# up_latest_merge <prs-file>: the merged pull request the verified head comes
# from, the latest by merge time, as one compact JSON object.
up_latest_merge() {
    jq -c '[.[] | select(.state == "MERGED" and .on_default)] | sort_by(.merged_at, .number) | last // empty' "$1"
}

# up_merged_list <prs-file>: the entry's `merged:` value, every merge onto
# the default branch as `<repo>#<n> <merge commit> by <login>`, comma
# separated, or `none`.
up_merged_list() {
    jq -r '[.[] | select(.state == "MERGED" and .on_default)] | sort_by(.merged_at, .number)
        | if length == 0 then "none"
          else map("\(.repo)#\(.number) \(.merge_commit) by \(if .merged_by == "" then "unknown" else .merged_by end)") | join(", ") end' "$1"
}

# up_sealed_facts <session> <out>: the facts the latest visit to
# off_path_facts stored, read only through their key seal: the OFF_PATH_FACTS
# capture must be sealed to the latest entry into off_path_facts (a capture
# from an earlier visit is refused), its `keyseal:` must verify the bytes of
# context key coord/off_path_facts.json, and those facts must name the same
# verdict, unit and visit as the token. Writes the facts to <out> and sets
# UP_WORD, UP_UNIT, UP_VISIT and UP_CAP_TIME (the capture's log time).
# Returns 0 read; 1 refused, the reason in UP_WHY; 2 the log can't be read.
up_sealed_facts() {
    local s=$1 out=$2 cap ks rc
    UP_WHY= UP_WORD= UP_UNIT= UP_VISIT= UP_CAP_TIME=
    cap=$(bash "$HERE/coord-log.sh" capture --session "$s" --name OFF_PATH_FACTS --state off_path_facts 2>/dev/null)
    rc=$?
    case $rc in
        0) ;;
        1) UP_WHY="no OFF_PATH_FACTS capture sealed to the latest visit to off_path_facts"; return 1 ;;
        *) UP_WHY="the session log can't be read"; return 2 ;;
    esac
    set -f; set -- $cap; set +f
    UP_WORD=${1-} UP_UNIT=${2-} ks=${3-}
    case "$ks" in keyseal:[0-9]*:*) ;; *) UP_WHY="the OFF_PATH_FACTS capture carries no key seal"; return 1 ;; esac
    UP_VISIT=${ks#keyseal:}; UP_VISIT=${UP_VISIT%%:*}
    [[ $UP_VISIT =~ ^[1-9][0-9]*$ ]] || { UP_WHY="the OFF_PATH_FACTS key seal names no visit"; return 1; }
    bash "$HERE/coord-log.sh" check --session "$s" --state off_path_facts --sealed "sealed:${ks#keyseal:}" \
        --key coord/off_path_facts.json > "$out" 2>/dev/null
    case $? in
        0) ;;
        1) UP_WHY="the stored off-path facts don't match their key seal"; return 1 ;;
        *) UP_WHY="the stored off-path facts can't be read"; return 2 ;;
    esac
    jq -e --arg v "$UP_WORD" --arg u "$UP_UNIT" --argjson n "$UP_VISIT" \
        '.verdict == $v and .unit == $u and .visit == $n and (.prs | type) == "array" and (.prior | type) == "object"' \
        "$out" >/dev/null 2>&1 || { UP_WHY="the stored off-path facts don't name the token's verdict, unit and visit"; return 1; }
    UP_CAP_TIME=$(bash "$HERE/coord-log.sh" captures --session "$s" --name OFF_PATH_FACTS --after "$((UP_VISIT - 1))" 2>/dev/null \
        | tail -1 | jq -r '.timestamp // ""')
    [ -n "$UP_CAP_TIME" ] || { UP_WHY="the OFF_PATH_FACTS capture has no time in the log"; return 2; }
}

# up_entry_text <facts-file>: the `off-path` entry the facts call for:
#   off-path <unit>: <outcome>; merged: <...|none>; closed: <...|none>;
#   instance: <present|gone>; reason: <text>
up_entry_text() {
    local merged
    merged=$(jq '.prs' "$1" > "$1.prs" && up_merged_list "$1.prs") || return 1
    rm -f "$1.prs"
    jq -r --arg m "$merged" '"off-path \(.unit): \(.verdict); merged: \($m); closed: none; instance: \(.instance); reason: \(.reason)"' "$1"
}
