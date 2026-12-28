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

# The shape every pull request record must have, and the record it becomes. A
# MERGED record must also carry its merge fields: its head, its merge commit,
# its merge time and a mergedBy key (null for a merger GitHub no longer
# names). A record without one is dropped here, which the callers count as a
# read that can't be trusted.
UP_REC_JQ='def up_rec($r):
    select(type == "object" and (.number | type) == "number" and .number >= 1
        and (.state | IN("OPEN", "MERGED", "CLOSED")) and (.isDraft | type) == "boolean"
        and (.isCrossRepository | type) == "boolean"
        and (.baseRefName | type) == "string" and (.headRefName | type) == "string"
        and (.state != "MERGED"
            or ((.headRefOid | type) == "string" and (.mergeCommit | type) == "object"
                and (.mergeCommit.oid | type) == "string" and has("mergedBy")
                and (.mergedAt | type) == "string"
                and (.mergedAt | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z$")))))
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
        rec=$(jq -c --argjson n "$num" --arg r "$repo" "$UP_REC_JQ"' up_rec($r) | select(.number == $n)' "$d/pr")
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
        n=$(jq -r 'if type == "array" then length else "x" end' "$d/pl")
        [[ $n =~ ^[0-9]+$ ]] || { UP_WHY="the pull requests from $repo's $branch are not a list"; rm -rf "$d"; return 1; }
        [ "$n" -lt "$UP_LIMIT" ] || { UP_WHY="the pull requests from $repo's $branch came back $n long, so the list may be cut short"; rm -rf "$d"; return 1; }
        jq -c --arg r "$repo" "$UP_REC_JQ"' [.[] | up_rec($r)]' "$d/pl" > "$d/list" \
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
    jq -c -s '(.[0] + .[1]) | group_by(.number) | map(.[0] | del(.cross))' "$d/own" "$d/list" > "$out" \
        || { UP_WHY="cannot write the pull requests read"; rm -rf "$d"; return 1; }
    rm -rf "$d"
}

# up_mark_default <out>
up_mark_default() {
    local f=$1 d def mc st n num head repo
    UP_WHY=
    n=$(jq '[.[] | select(.state == "MERGED")] | length' "$f") || { UP_WHY="cannot read the pull requests read"; return 1; }
    [ "$n" -gt 0 ] || return 0
    d=$(mktemp -d "${TMPDIR:-/tmp}/unit-prs.XXXXXX") || { UP_WHY="cannot make a temporary directory"; return 1; }
    repo=$(jq -r '[.[] | select(.state == "MERGED")][0].repo' "$f")
    if ! bl_gh "$d/repo" api --method GET "repos/$repo"; then
        UP_WHY="$repo could not be read ($(cat "$d/repo.fail" 2>/dev/null))"
        rm -rf "$d"; return 1
    fi
    def=$(jq -r 'if type == "object" then .default_branch // "" | tostring else "" end' "$d/repo") \
        || { UP_WHY="$repo's record is not JSON"; rm -rf "$d"; return 1; }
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
        st=$(jq -r 'if type == "object" then .status // "" | tostring else "" end' "$d/cmp") \
            || { UP_WHY="the comparison of $repo's $def with #$num's merge commit is not JSON"; rm -rf "$d"; return 1; }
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

# up_merged_now <row-json>: whether the pull request of that Holdings row is
# merged: the one its cell links, else the one it kept when it merged, else
# those from its branch, none of which may still be open. The branch's are
# read too when the linked one was closed without a merge, since a later one
# may have replaced it. 0 merged, named in UP_WHY; 1 not merged, or the row
# names none; 2 it can't be told, with the reason in UP_WHY.
up_merged_now() {
    local repo branch cell kept d st
    UP_WHY=
    repo=$(jq -r '.repo // "" | strings' <<<"$1") && branch=$(jq -r '.branch // "" | strings' <<<"$1") \
        && cell=$(jq -r '.pull_request // "" | strings' <<<"$1") && kept=$(jq -r '.merged_pull_request // "" | strings' <<<"$1") \
        || { UP_WHY="the holding is not JSON"; return 2; }
    if [ -z "$cell" ] && [ -n "$kept" ]; then UP_WHY=$kept; return 0; fi
    [ -n "$cell$branch" ] || return 1
    d=$(mktemp -d "${TMPDIR:-/tmp}/unit-prs.XXXXXX") || { UP_WHY="cannot make a temporary directory"; return 2; }
    if [ -n "$cell" ]; then
        if ! lib_pr_link "$cell" || ! bl_pr_ok "$LINK_NUM"; then
            UP_WHY="the holding's Pull request cell [${cell:0:120}] is not a pull request link"; rm -rf "$d"; return 2
        fi
        bl_gh "$d/pr" pr view "$LINK_NUM" --repo "$LINK_REPO" --json number,state \
            && st=$(jq -r '.state | select(IN("OPEN", "MERGED", "CLOSED"))' "$d/pr") && [ -n "$st" ] \
            || { UP_WHY="$LINK_REPO#$LINK_NUM could not be read"; rm -rf "$d"; return 2; }
        if [ "$st" != CLOSED ] || [ -z "$branch" ]; then
            rm -rf "$d"
            [ "$st" = MERGED ] || return 1
            UP_WHY="$LINK_REPO#$LINK_NUM"
            return 0
        fi
    fi
    up_unit_prs "$repo" "$branch" "" "$d/prs" || { rm -rf "$d"; return 2; }
    UP_WHY=$(jq -r 'if any(.[]; .state == "OPEN") then "" else [.[] | select(.state == "MERGED") | "\(.repo)#\(.number)"] | join(", ") end' "$d/prs") \
        || { UP_WHY="cannot read the pull requests read"; rm -rf "$d"; return 2; }
    rm -rf "$d"
    [ -n "$UP_WHY" ]
}

# up_read <repo> <branch> <pr-cell> <out>: up_unit_prs, then up_mark_default.
up_read() { up_unit_prs "$@" && up_mark_default "$4"; }

# up_outcome <prs-file>: the outcome the pull requests give, printed:
# open-pr when any of them is open or a draft (it is refused, whatever else
# merged), else landed when one merged onto the default branch, else ended
# (every one closed unmerged or merged into another base, or none at all). A
# cited decision turns ended into handled; that is off-path-facts.sh's call,
# not this one's. Returns 1, printing nothing, only when the file isn't a
# list of records.
up_outcome() {
    jq -e 'type == "array"' "$1" >/dev/null || return 1
    if jq -e 'any(.[]; .state == "OPEN")' "$1" >/dev/null; then echo open-pr; return 0; fi
    if jq -e 'any(.[]; .state == "MERGED" and .on_default)' "$1" >/dev/null; then echo landed; return 0; fi
    echo ended
}

# up_base_word <word>: the word up_outcome gives for facts that read <word>:
# handled is ended with a decision, so a re-read that gives ended still
# holds a handled close.
up_base_word() { case "$1" in handled) echo ended ;; *) echo "$1" ;; esac; }

# up_closed_list <prs-file>: the entry's `closed:` value, every pull request
# closed unmerged as `<repo>#<n>` and every one merged into a base other than
# the default branch as `<repo>#<n> into <base>`, by number, comma separated,
# or `none`.
up_closed_list() {
    jq -r '[.[] | select(.state == "CLOSED" or (.state == "MERGED" and (.on_default | not)))] | sort_by(.number)
        | if length == 0 then "none"
          else map("\(.repo)#\(.number)\(if .state == "MERGED" then " into \(.base)" else "" end)") | join(", ") end' "$1"
}

# up_branch_ahead <repo> <branch> <prs-file>: how many commits the unit's
# branch holds beyond <repo>'s default branch that no merged pull request
# carries, printed. A branch GitHub doesn't have holds none, and so does one
# whose head is the head of a pull request in <prs-file> that merged (into
# any base): that merge carries every commit on it. Otherwise the count is
# GitHub's comparison of the default branch with the branch's head commit
# (its ahead_by), the test teardown-handoff.sh's dc_branch_ahead applies
# before it removes a worker. Returns 0 printed; 1 a read failed or came
# back outside the shape asked for, the reason in UP_WHY.
up_branch_ahead() {
    local repo=$1 br=$2 f=$3 d sha def n
    UP_WHY=
    up_branch_ok "$br" || { UP_WHY="the branch [${br:0:80}] is not a branch name"; return 1; }
    d=$(mktemp -d "${TMPDIR:-/tmp}/unit-prs.XXXXXX") || { UP_WHY="cannot make a temporary directory"; return 1; }
    if ! bl_gh "$d/ref" api --method GET "repos/$repo/git/ref/heads/$br"; then
        if [ "$(cat "$d/ref.fail" 2>/dev/null)" = notfound ]; then rm -rf "$d"; echo 0; return 0; fi
        UP_WHY="$repo's branch $br could not be read ($(cat "$d/ref.fail" 2>/dev/null))"
        rm -rf "$d"; return 1
    fi
    sha=$(jq -r '.object.sha // "" | tostring' "$d/ref")
    bl_sha_ok "$sha" || { UP_WHY="$repo's branch $br names no commit"; rm -rf "$d"; return 1; }
    if jq -e --arg h "$sha" 'any(.[]; .state == "MERGED" and .head_oid == $h)' "$f" >/dev/null; then
        rm -rf "$d"; echo 0; return 0
    fi
    if ! bl_gh "$d/repo" api --method GET "repos/$repo"; then
        UP_WHY="$repo could not be read ($(cat "$d/repo.fail" 2>/dev/null))"; rm -rf "$d"; return 1
    fi
    def=$(jq -r '.default_branch // ""' "$d/repo")
    bl_branch_ok "$def" || { UP_WHY="$repo's default branch [${def:0:80}] is not a branch name"; rm -rf "$d"; return 1; }
    if ! bl_gh "$d/cmp" api --method GET "repos/$repo/compare/$def...$sha"; then
        UP_WHY="the comparison of $repo's $def with $br could not be read ($(cat "$d/cmp.fail" 2>/dev/null))"
        rm -rf "$d"; return 1
    fi
    n=$(jq -r 'if type == "object" and (.ahead_by | type) == "number" and .ahead_by == (.ahead_by | floor) then .ahead_by | tostring else "" end' "$d/cmp")
    [[ $n =~ ^[0-9]+$ ]] || { UP_WHY="the comparison of $repo's $def with $br gives no commit count"; rm -rf "$d"; return 1; }
    rm -rf "$d"
    echo "$n"
}

# up_decision <cite-session> <cite-id> <unit> <manager-session> <out>: a
# decision cited to close <unit> as handled, read through
# standing-provenance.sh (OFF_PATH_PROVENANCE names a stand-in, for tests)
# with --writer <manager-session> and --kind, and judged by the off-path
# exit's rules (docs/designs/current/DESIGN-cf2-off-path-exit.md, Decision 2). It is
# refused when koto can't find or read it (not-found), when it is reversed
# (reversed) or refused (refused), when it isn't a settled `judgment`
# (not-settled), when it names no decider (no-decider), when its subject's
# pointer isn't exactly `unit:<unit>` (wrong-unit; koto's judgment takes no
# `unit` subject field, so the pointer carries it), when it was recorded at
# or before the holding's dispatch (before-dispatch), and when a session
# decided it that is the manager's own or one of its run (self-decided).
#
# The dispatch time is the latest `dispatch` evidence naming <unit> in the
# manager's log with `dispatched: sent`, since a `paused` or `failed` one
# launched nobody and would move the bound past a decision already made; a holding with none there was carried in from an earlier
# run, dispatched before this one started, so the run's own start stands in
# for it, a later and so stricter bound. Nothing the manager writes in the
# record decides it.
#
# Returns 0 accepted, writing {session, id, decider_kind, decider, surface,
# reading, reason, time} to <out>; 1 refused, the short reason in
# UP_DEC_SLUG and the whole one in UP_WHY; 2 the manager's log can't be read.
UP_TS_JQ='def ts: if type != "string" then null
    else ([capture("^(?<s>[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2})(?<f>\\.[0-9]+)?(Z|\\+00:00)$")][0]
        | if . == null then null else ((.s + "Z") | fromdateiso8601) + ("0\(.f // ".0")" | tonumber) end) end;'
up_decision() {
    local cs=$1 cid=$2 unit=$3 mgr=$4 out=$5 d floor p
    UP_WHY= UP_DEC_SLUG=
    p=${OFF_PATH_PROVENANCE:-$HERE/standing-provenance.sh}
    d=$(mktemp -d "${TMPDIR:-/tmp}/unit-prs.XXXXXX") || { UP_WHY="cannot make a temporary directory"; return 2; }
    floor=$(bash "$HERE/coord-log.sh" evidence --session "$mgr" --state dispatch --where "topic=$unit" --where "dispatched=sent" 2>/dev/null)
    case $? in
        0) floor=$(printf '%s' "$floor" | jq -r '.timestamp // ""') ;;
        1) floor=$(bash "$HERE/coord-log.sh" run-start --session "$mgr" 2>/dev/null) || floor= ;;
        *) floor= ;;
    esac
    [ -n "$floor" ] || { UP_WHY="the manager's log gives no time the holding was dispatched"; rm -rf "$d"; return 2; }
    bash "$p" --writer "$mgr" --kind "$cs" "$cid" > "$d/prov" < /dev/null
    if ! jq -e 'type == "object"' "$d/prov" >/dev/null; then
        UP_DEC_SLUG=not-found UP_WHY="the decision $cs $cid could not be read"; rm -rf "$d"; return 1
    fi
    UP_DEC_SLUG=$(jq -r --arg u "unit:$unit" --arg floor "$floor" "$UP_TS_JQ"'
        if .status == "reversed" then "reversed"
        elif .status == "refused" then "refused"
        elif .status != "in-effect" then "not-found"
        elif .kind != "judgment" or .outcome != "settled" then "not-settled"
        elif (.decider.kind | IN("session", "person") | not)
            or (.decider.kind == "session" and ((.decider.session // "") == ""))
            or (.decider.kind == "person" and ((.quoted.handle // "") == "")) then "no-decider"
        elif (.quoted.subject.pointer // null) != $u then "wrong-unit"
        elif (.time | ts) == null or ($floor | ts) == null or ((.time | ts) <= ($floor | ts)) then "before-dispatch"
        elif .decider.kind == "session" and ((.writer.run // null) | type) != "array" then "not-found"
        elif .decider.kind == "session" and (.decider.session as $s | any(.writer.run[]; . == $s)) then "self-decided"
        else "" end' "$d/prov") || UP_DEC_SLUG=not-found
    case "$UP_DEC_SLUG" in
        "") ;;
        not-found) UP_WHY="the decision $cs $cid can't be found or read ($(jq -r '.why // "no reason given" | tostring | .[0:200]' "$d/prov"))" ;;
        reversed) UP_WHY="the decision $cs $cid is reversed" ;;
        refused) UP_WHY="the decision $cs $cid is refused" ;;
        not-settled) UP_WHY="the decision $cs $cid is a $(jq -r '"\(.kind // "kind the decision store doesn'"'"'t name") \(.outcome // "")"' "$d/prov"), not a settled judgment" ;;
        no-decider) UP_WHY="the decision $cs $cid names no decider" ;;
        wrong-unit) UP_WHY="the decision $cs $cid's subject pointer is [$(jq -r '.quoted.subject.pointer // "" | tostring' "$d/prov")], not unit:$unit" ;;
        before-dispatch) UP_WHY="the decision $cs $cid was recorded at $(jq -r '.time // "no time" | tostring' "$d/prov"), not after $unit was dispatched ($floor)" ;;
        self-decided) UP_WHY="the decision $cs $cid was decided by $(jq -r '.decider.session' "$d/prov"), the manager's own session or one of its run; a manager can't authorize its own closure" ;;
        *) UP_DEC_SLUG=not-found UP_WHY="the decision $cs $cid could not be judged" ;;
    esac
    if [ -n "$UP_DEC_SLUG" ]; then rm -rf "$d"; return 1; fi
    # Every text the entry quotes is data: control characters, `;` and `"`
    # become spaces, and the reason is cut to 200 bytes, as the report is.
    jq -c 'def clean: tostring | explode | map(if . < 32 or . == 127 or . == 59 or . == 34 then 32 else . end) | implode
            | gsub(" +"; " ") | ltrimstr(" ") | rtrimstr(" ");
        def cut: if utf8bytelength > 200 then .[0:length - 1] | cut else . end;
        {session, id, decider_kind: .decider.kind,
        decider: ((if .decider.kind == "session" then .decider.session else .quoted.handle end) | clean),
        surface: ((if .decider.kind == "session" then "session" else (.decider.surface // "unknown") end) | clean),
        reading, reason: (.quoted.reason // "" | .[0:200] | clean | cut), time}' "$d/prov" > "$out" \
        || { UP_DEC_SLUG=not-found UP_WHY="the decision $cs $cid's facts can't be put together"; rm -rf "$d"; return 1; }
    rm -rf "$d"
}

# up_decision_check <facts-file> <manager-session>: the decision the facts
# cite, judged again now (up_decision), so one reversed or otherwise no longer
# holding after the check doesn't stand. Facts with no decision pass. Returns
# as up_decision.
up_decision_check() {
    local f=$1 mgr=$2 cs cid
    UP_WHY= UP_DEC_SLUG=
    jq -e '.decision == null' "$f" >/dev/null && return 0
    cs=$(jq -r '.decision.session // ""' "$f"); cid=$(jq -r '.decision.id // ""' "$f")
    up_decision "$cs" "$cid" "$(jq -r '.unit' "$f")" "$mgr" "$f.dec"
    local rc=$?
    rm -f "$f.dec"
    return $rc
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
# verdict, unit and visit as the token, with a prior.merge_row that is null
# or {at, row}. Writes the facts to <out> and sets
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
        "$out" >/dev/null || { UP_WHY="the stored off-path facts don't name the token's verdict, unit and visit"; return 1; }
    # prior.merge_row is what a withdrawal puts back; facts without it (from
    # before it was kept) could never be withdrawn whole, so they fail closed.
    jq -e '.prior | has("merge_row") and (.merge_row == null
            or ((.merge_row | type) == "object" and (.merge_row.at | type) == "number" and (.merge_row.row | type) == "object"))' \
        "$out" >/dev/null || { UP_WHY="the stored off-path facts keep no Side effects merge row (prior.merge_row)"; return 1; }
    UP_CAP_TIME=$(bash "$HERE/coord-log.sh" captures --session "$s" --name OFF_PATH_FACTS --after "$((UP_VISIT - 1))" 2>/dev/null \
        | tail -1 | jq -r '.timestamp // ""')
    [ -n "$UP_CAP_TIME" ] || { UP_WHY="the OFF_PATH_FACTS capture has no time in the log"; return 2; }
}

# up_entry_text <facts-file>: the `off-path` entry the facts call for:
#   off-path <unit>: <outcome>; merged: <...|none>; closed: <...|none>;
#   instance: <present|gone>; reason: <text>[; decided by <decider> via
#   <surface> (<session> <id>): "<the decision's reason>"]
# The decision clause comes only with a cited decision, after the manager's
# reason, which carries no `;` and so can't forge it.
up_entry_text() {
    local merged closed
    jq '.prs' "$1" > "$1.prs" || return 1
    merged=$(up_merged_list "$1.prs") && closed=$(up_closed_list "$1.prs") || { rm -f "$1.prs"; return 1; }
    rm -f "$1.prs"
    jq -r --arg m "$merged" --arg c "$closed" '"off-path \(.unit): \(.verdict); merged: \($m); closed: \($c); instance: \(.instance); reason: \(.reason)"
        + (if .decision == null then ""
           else .decision | "; decided by \(.decider_kind) \(.decider) via \(.surface) (\(.session) \(.id)): \"\(.reason)\"" end)' "$1"
}
