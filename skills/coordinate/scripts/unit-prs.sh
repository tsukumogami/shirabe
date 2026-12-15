# unit-prs.sh -- the pull requests tied to a /coordinate unit, as GitHub has
# them now. Sourced, never run: the caller sets HERE and PROG and sources
# board-lib.sh first (bl_gh, the bounded read, and the argument patterns).
# off-path-facts.sh, state-holding.sh --off-path and state-confirm.sh's
# off_path_facts case read through it, so the check, the manager's write and
# the record step judge the same facts the same way.
#
# up_unit_prs <pr-cell> <out>: the pull request the holding's own Pull
# request cell links (`[#n](https://github.com/o/r/pull/n)`, state-common.sh
# lib_pr_link), read with `gh pr view <n> --repo <o/r>`, written to <out> as a
# JSON array of
#
#   {repo, number, state, draft, base, head_branch, head_oid, merge_commit,
#    merged_by, merged_at, on_default}
#
# state is OPEN, MERGED or CLOSED. on_default is true only for a merged pull
# request whose merge commit is on the repository's default branch (the
# comparison of the default branch with the merge commit reads behind or
# identical, the test board-lib.sh's bl_merge_compare applies), so a merge
# into another base never counts as landed. Every read is bl_gh's, under its
# deadline; nothing here writes.
#
# Returns 0 read; 1 the facts can't be trusted (a cell that isn't a link, a
# read that failed or timed out, a record outside the shape asked for), with
# the reason in UP_WHY. Nothing defaults to a closing outcome.

# up_unit_prs <pr-cell> <out>
up_unit_prs() {
    local cell=$1 out=$2 d repo num rec def mc st
    UP_WHY=
    if ! lib_pr_link "$cell" || ! bl_repo_ok "$LINK_REPO" || ! bl_pr_ok "$LINK_NUM"; then
        UP_WHY="the holding's Pull request cell [${cell:0:120}] is not a pull request link"
        return 1
    fi
    repo=$LINK_REPO num=$LINK_NUM
    d=$(mktemp -d "${TMPDIR:-/tmp}/unit-prs.XXXXXX") || { UP_WHY="cannot make a temporary directory"; return 1; }
    if ! bl_gh "$d/pr" pr view "$num" --repo "$repo" \
        --json number,state,isDraft,baseRefName,headRefName,headRefOid,mergeCommit,mergedBy,mergedAt; then
        UP_WHY="$repo#$num could not be read ($(cat "$d/pr.fail" 2>/dev/null))"
        rm -rf "$d"; return 1
    fi
    # The shape: the number asked for, a known state, a draft flag and the
    # branches; a merged one also its merge commit and head as shas.
    rec=$(jq -c --argjson n "$num" --arg r "$repo" '
        select(type == "object" and .number == $n and (.state | IN("OPEN", "MERGED", "CLOSED"))
            and (.isDraft | type) == "boolean" and (.baseRefName | type) == "string"
            and (.headRefName | type) == "string")
        | {repo: $r, number: .number, state: .state, draft: .isDraft, base: .baseRefName,
           head_branch: .headRefName, head_oid: (.headRefOid // ""),
           merge_commit: ((.mergeCommit // {}) | .oid? // ""),
           merged_by: ((.mergedBy // {}) | .login? // "" | tostring | if test("^[A-Za-z0-9][A-Za-z0-9-]{0,38}(\\[bot\\])?$") then . else "" end),
           merged_at: (.mergedAt // "" | tostring | if test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z$") then . else "" end),
           on_default: false}' "$d/pr" 2>/dev/null)
    if [ -z "$rec" ]; then
        UP_WHY="$repo#$num's record is not the shape asked for"
        rm -rf "$d"; return 1
    fi
    if [ "$(printf '%s' "$rec" | jq -r .state)" = MERGED ]; then
        mc=$(printf '%s' "$rec" | jq -r .merge_commit)
        if ! bl_sha_ok "$mc" || ! bl_sha_ok "$(printf '%s' "$rec" | jq -r .head_oid)"; then
            UP_WHY="$repo#$num is merged with no merge commit or head sha"
            rm -rf "$d"; return 1
        fi
        if ! bl_gh "$d/repo" api --method GET "repos/$repo"; then
            UP_WHY="$repo could not be read ($(cat "$d/repo.fail" 2>/dev/null))"
            rm -rf "$d"; return 1
        fi
        def=$(jq -r '.default_branch // ""' "$d/repo" 2>/dev/null)
        bl_branch_ok "$def" || { UP_WHY="$repo's default branch [${def:0:80}] is not a branch name"; rm -rf "$d"; return 1; }
        if ! bl_gh "$d/cmp" api --method GET "repos/$repo/compare/$def...$mc"; then
            UP_WHY="the comparison of $repo's $def with #$num's merge commit could not be read ($(cat "$d/cmp.fail" 2>/dev/null))"
            rm -rf "$d"; return 1
        fi
        st=$(jq -r '.status // ""' "$d/cmp" 2>/dev/null)
        case "$st" in
            behind|identical) rec=$(printf '%s' "$rec" | jq -c '.on_default = true') ;;
            ahead|diverged) ;;
            *) UP_WHY="the comparison of $repo's $def with #$num's merge commit reads [${st:0:40}]"; rm -rf "$d"; return 1 ;;
        esac
    fi
    rm -rf "$d"
    printf '[%s]\n' "$rec" > "$out" || { UP_WHY="cannot write the pull requests read"; return 1; }
}

# up_outcome <prs-file>: the outcome the pull requests give, printed: landed
# when one merged onto the default branch. Anything else prints nothing and
# returns 1; the other outcomes come with the exit's later rows.
up_outcome() {
    jq -e 'any(.[]; .state == "MERGED" and .on_default)' "$1" >/dev/null 2>&1 || return 1
    echo landed
}

# up_latest_merge <prs-file>: the merged pull request the verified head comes
# from, the latest by merge time, as one compact JSON object.
up_latest_merge() {
    jq -c '[.[] | select(.state == "MERGED" and .on_default)] | sort_by(.merged_at) | last // empty' "$1"
}

# up_merged_list <prs-file>: the entry's `merged:` value, every merge onto
# the default branch as `<repo>#<n> <merge commit> by <login>`, comma
# separated, or `none`.
up_merged_list() {
    jq -r '[.[] | select(.state == "MERGED" and .on_default)] | sort_by(.merged_at)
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
