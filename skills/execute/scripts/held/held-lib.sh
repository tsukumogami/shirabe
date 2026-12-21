# held-lib.sh -- the fleet record: its key layout, its JSON shapes, and the
# koto calls that read and write it.
#
# Sourced, never run. A fleet's record is the koto session fleet-<fleet_id>
# (scripts/fleet-id.sh names it). It holds one context key per pull request
# the fleet holds, so two sessions of one fleet never rewrite the same key,
# and `koto context add` of one key replaces that key alone:
#
#   held/<owner>/<repo>/<number>.json
#       {"repo","number","issue","branch","state","plan"}
#       repo    "<owner>/<repo>", the key's own
#       number  the pull request's number, the key's own
#       issue   "<owner>/<repo>#<n>" the pull request closes, or null
#       branch  the pull request's head branch
#       state   pending, held, withdrawn, released or merged
#       plan    "<owner>/<repo>#<n>", the held plan pull request it belongs
#               to, or null
#   pending/<owner>/<repo>/<branch>.json
#       {"repo","branch","issue","created_at"}
#       written before `gh pr create`, so a session that dies between creating
#       a pull request and recording it can finish its own entry later.
#       created_at is an RFC 3339 UTC time, YYYY-MM-DDTHH:MM:SSZ.
#   plan/<owner>/<repo>/<number>.json
#       {"repo","number","nodes"}
#       a plan held across repositories: the held pull request, and nodes, a
#       list of {"repo","number","head"}, one per other pull request of the
#       plan.
#
# No other key and no other shape is written: a write whose key fails its
# grammar, or whose entry isn't exactly its key's shape, is refused before
# any koto call. Nothing in an entry is a title or a body, and the fleet id
# never leaves the session's name.
#
# Grammars (checked before any key is built):
#   owner   ^[A-Za-z0-9]([A-Za-z0-9-]{0,38})$
#   repo    ^[A-Za-z0-9._-]{1,100}$, and not `.` or `..`
#   number  ^[1-9][0-9]{0,9}$
#   branch  `/`-separated components, each ^[A-Za-z0-9][A-Za-z0-9._-]*$,
#           at most 200 bytes, no `..`, not ending in `.lock` or `.` -- a
#           git branch name that is also a koto key path
#   id      ^[0-9a-f]{32}$
#
# Functions:
#
#   hl_valid_owner <owner>, hl_valid_repo <repo>, hl_valid_number <n>,
#   hl_valid_branch <branch>, hl_valid_id <id>
#                           rc 0 when the value matches its grammar
#   hl_valid_slug <owner/repo>
#                           rc 0 for "<owner>/<repo>" with both parts valid
#   hl_session <id>         print fleet-<id>; rc 1 for an invalid id
#   hl_key_held <owner> <repo> <number>
#   hl_key_pending <owner> <repo> <branch>
#   hl_key_plan <owner> <repo> <number>
#                           print the key; rc 1, printing nothing, when an
#                           input fails its grammar
#   hl_held_json <owner/repo> <number> <issue|""> <branch> <state> [<plan|"">]
#   hl_pending_json <owner/repo> <branch> <issue|""> [<created_at>]
#                           print one entry of that shape (an empty issue or
#                           plan is null; created_at defaults to now); rc 1
#                           when a field fails its check
#   hl_ensure_session <id>  create the record session when it doesn't exist
#                           (koto init from koto-templates/skill-session.md);
#                           rc 2 when it can't be created
#   hl_write <id> <key>     write the entry on stdin as <key>; rc 1 when the
#                           key or the entry is refused (nothing written), rc
#                           2 when a koto call failed. Creates the session on
#                           first use.
#   hl_read <id> <key>      print the entry; rc 1 when absent, rc 2 when a
#                           read failed or the entry isn't its key's shape
#   hl_remove <id> <key>    drop one entry; rc 0 removed or absent, rc 1 a
#                           refused key, rc 2 a koto call failed
#   hl_set_state <id> <owner/repo> <number> <state>
#                           rewrite a held/ entry's state; rc 1 no such entry
#                           or a refused state, rc 2 a koto call failed
#   hl_list_held <id> <owner> <repo>
#                           print the repository's held/ entries, one compact
#                           JSON object per line, sorted by number; nothing
#                           when there are none; rc 1 for an invalid input,
#                           rc 2 when a read failed
#   held_branch_name <topic> <current-branch>
#                           print branch=<name>: the current branch when it is
#                           named from the work, docs/<topic> for a session/
#                           branch; rc 0
#   held_branch_check <name> [<topic>]
#                           rc 0 for a work-named branch; rc 2 and a next=
#                           line naming one to use for a session/ name, a run
#                           of eight or more hexadecimal characters, or a name
#                           git check-ref-format --branch refuses
#   held_push <target-branch> [<owner/repo> <fleet-id|""> [recover]]
#                           push HEAD to origin's <target-branch>, never
#                           forcing. Exits: 0 pushed (result=pushed); 3
#                           contested (result=contested, contested=<branch>,
#                           next=); 5 behind (result=behind, next=); 1 a
#                           refused branch or argument; 2 a read failed; 4
#                           the push failed otherwise. Details at the
#                           function.
#   held_push_from <source> <target-branch> [<owner/repo> <fleet-id|""> [<recover|""> [<left>]]]
#                           held_push with the commit taken from <source>,
#                           HEAD or a local refs/heads/<branch>; <left> is the
#                           tip of a leftover branch the caller may build on
#   hl_contents_commit <owner/repo> <branch> <path> <file> <message> [<blob>]
#                           one commit of <file> as <path> on <branch> through
#                           GitHub's contents API, given the file's current
#                           blob so it can't overwrite another change. Exits:
#                           0 committed (commit=<sha>); 3 the branch moved
#                           under it (moved=<branch>); 1 a refused argument;
#                           2 a read or the write failed. Details at the
#                           function.
#
# koto is `${KOTO_BIN:-koto}`. Callers set PROG and `set -uo pipefail`
# themselves; messages go to stderr prefixed with PROG.
#
# Requires: bash 3.2+, jq, koto; git for the branch functions; gh and base64
# for hl_contents_commit.

HL_RE_OWNER='^[A-Za-z0-9]([A-Za-z0-9-]{0,38})$'
HL_RE_REPO='^[A-Za-z0-9._-]{1,100}$'
HL_RE_NUMBER='^[1-9][0-9]{0,9}$'
HL_RE_COMPONENT='^[A-Za-z0-9][A-Za-z0-9._-]*$'
HL_RE_ID='^[0-9a-f]{32}$'
HL_RE_TIME='^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$'
HL_STATES='pending held withdrawn released merged'

HL_DIR=$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
HL_TEMPLATE="$HL_DIR/../../../../koto-templates/skill-session.md"

hl_say() { printf '%s: %s\n' "${PROG:-held-lib}" "$1" >&2; }
hl_koto() { "${KOTO_BIN:-koto}" "$@"; }

hl_valid_owner() { [[ ${1-} =~ $HL_RE_OWNER ]]; }
hl_valid_repo() {
    [[ ${1-} =~ $HL_RE_REPO ]] || return 1
    case "$1" in .|..) return 1 ;; esac
    return 0
}
hl_valid_number() { [[ ${1-} =~ $HL_RE_NUMBER ]]; }
hl_valid_id() { [[ ${1-} =~ $HL_RE_ID ]]; }
hl_valid_branch() {
    local b="${1-}" rest part
    [ -n "$b" ] && [ "${#b}" -le 200 ] || return 1
    case "$b" in *..*|*.lock|*.|*/.lock|*.lock/*) return 1 ;; esac
    rest="$b"
    while :; do
        part="${rest%%/*}"
        [[ $part =~ $HL_RE_COMPONENT ]] || return 1
        case "$part" in *.lock) return 1 ;; esac
        [ "$part" = "$rest" ] && break
        rest="${rest#*/}"
    done
    return 0
}
hl_valid_slug() {
    local s="${1-}"
    case "$s" in */*/*|'') return 1 ;; */*) ;; *) return 1 ;; esac
    hl_valid_owner "${s%%/*}" && hl_valid_repo "${s#*/}"
}
# hl_valid_ref <owner/repo#n> -- an issue or pull request reference.
hl_valid_ref() {
    local r="${1-}"
    case "$r" in *'#'*) ;; *) return 1 ;; esac
    hl_valid_slug "${r%%#*}" && hl_valid_number "${r#*#}"
}

hl_session() {
    hl_valid_id "${1-}" || return 1
    printf 'fleet-%s\n' "$1"
}

hl_key_held() {
    hl_valid_owner "${1-}" && hl_valid_repo "${2-}" && hl_valid_number "${3-}" || return 1
    printf 'held/%s/%s/%s.json\n' "$1" "$2" "$3"
}
hl_key_pending() {
    hl_valid_owner "${1-}" && hl_valid_repo "${2-}" && hl_valid_branch "${3-}" || return 1
    printf 'pending/%s/%s/%s.json\n' "$1" "$2" "$3"
}
hl_key_plan() {
    hl_valid_owner "${1-}" && hl_valid_repo "${2-}" && hl_valid_number "${3-}" || return 1
    printf 'plan/%s/%s/%s.json\n' "$1" "$2" "$3"
}

hl_valid_state() {
    case " $HL_STATES " in *" ${1-} "*) [ -n "${1-}" ] ;; *) return 1 ;; esac
}

hl_held_json() {
    local repo="${1-}" number="${2-}" issue="${3-}" branch="${4-}" state="${5-}" plan="${6-}"
    hl_valid_slug "$repo" && hl_valid_number "$number" && hl_valid_branch "$branch" \
        && hl_valid_state "$state" || return 1
    [ -z "$issue" ] || hl_valid_ref "$issue" || return 1
    [ -z "$plan" ] || hl_valid_ref "$plan" || return 1
    jq -nc --arg repo "$repo" --argjson number "$number" --arg issue "$issue" \
        --arg branch "$branch" --arg state "$state" --arg plan "$plan" \
        '{repo: $repo, number: $number, issue: (if $issue == "" then null else $issue end),
          branch: $branch, state: $state, plan: (if $plan == "" then null else $plan end)}'
}

hl_pending_json() {
    local repo="${1-}" branch="${2-}" issue="${3-}" at="${4-}"
    [ -n "$at" ] || at=$(date -u +%Y-%m-%dT%H:%M:%SZ)
    hl_valid_slug "$repo" && hl_valid_branch "$branch" && [[ $at =~ $HL_RE_TIME ]] || return 1
    [ -z "$issue" ] || hl_valid_ref "$issue" || return 1
    jq -nc --arg repo "$repo" --arg branch "$branch" --arg issue "$issue" --arg at "$at" \
        '{repo: $repo, branch: $branch, issue: (if $issue == "" then null else $issue end), created_at: $at}'
}

# hl_key_kind <key> -- print held, pending or plan, with the key's owner,
# repo and last part (number or branch) on the next three lines; rc 1 for a
# key outside the layout.
hl_key_kind() {
    local key="${1-}" kind rest owner repo last
    case "$key" in
        held/*) kind=held ;;
        pending/*) kind=pending ;;
        plan/*) kind=plan ;;
        *) return 1 ;;
    esac
    rest="${key#*/}"
    case "$rest" in */*/*.json) ;; *) return 1 ;; esac
    owner="${rest%%/*}"; rest="${rest#*/}"
    repo="${rest%%/*}"; rest="${rest#*/}"
    last="${rest%.json}"
    case "$kind" in
        held|plan) [ "$(hl_key_"$kind" "$owner" "$repo" "$last")" = "$key" ] || return 1 ;;
        pending) [ "$(hl_key_pending "$owner" "$repo" "$last")" = "$key" ] || return 1 ;;
    esac
    printf '%s\n%s\n%s\n%s\n' "$kind" "$owner" "$repo" "$last"
}

# hl_check_entry <kind> <owner> <repo> <last> <json> -- the entry is exactly
# its key's shape, and names the key's repository and number or branch.
hl_check_entry() {
    local kind="$1" slug="$2/$3" last="$4" json="$5" out
    out=$(printf '%s' "$json" | jq -r --arg kind "$kind" --arg slug "$slug" --arg last "$last" \
        --arg states "$HL_STATES" --arg ref '^[A-Za-z0-9][A-Za-z0-9-]{0,38}/[A-Za-z0-9._-]{1,100}#[1-9][0-9]{0,9}$' \
        --arg slugre '^[A-Za-z0-9][A-Za-z0-9-]{0,38}/[A-Za-z0-9._-]{1,100}$' '
        def num: type == "number" and . == floor and . >= 1 and . <= 9999999999;
        def refornull: . == null or (type == "string" and test($ref));
        if type != "object" then "no" else
        if $kind == "held" then
            (keys == ["branch", "issue", "number", "plan", "repo", "state"])
            and .repo == $slug and (.number | num) and ((.number | tostring) == $last)
            and (.issue | refornull) and (.branch | type == "string")
            and (.state | type == "string" and (. as $s | $states | split(" ") | index($s) != null))
            and (.plan | refornull)
        elif $kind == "pending" then
            (keys == ["branch", "created_at", "issue", "repo"])
            and .repo == $slug and .branch == $last and (.issue | refornull)
            and (.created_at | type == "string" and test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$"))
        elif $kind == "plan" then
            (keys == ["nodes", "number", "repo"])
            and .repo == $slug and (.number | num) and ((.number | tostring) == $last)
            and (.nodes | type == "array" and all(.[];
                type == "object" and keys == ["head", "number", "repo"]
                and (.repo | type == "string" and test($slugre)) and (.number | num)
                and (.head | type == "string")))
        else false end
        | if . then "ok" else "no" end end' 2>/dev/null) || return 1
    [ "$out" = ok ] || return 1
    # The branch fields keep the branch grammar, which jq's regex can't hold
    # exactly; check them here.
    case "$kind" in
        held) hl_valid_branch "$(printf '%s' "$json" | jq -r '.branch')" || return 1 ;;
        plan)
            local h
            # A plan with no nodes yet gives the loop one empty line, which
            # names no head.
            [ "$(printf '%s' "$json" | jq '.nodes | length')" -gt 0 ] || return 0
            while IFS= read -r h; do
                hl_valid_branch "$h" || return 1
            done <<EOF
$(printf '%s' "$json" | jq -r '.nodes[].head')
EOF
            ;;
    esac
    return 0
}

hl_ensure_session() {
    local s rc=0 out
    s=$(hl_session "${1-}") || { hl_say "the fleet id is not 32 lowercase hexadecimal characters"; return 2; }
    hl_koto status "$s" </dev/null >/dev/null 2>&1 && return 0
    out=$(hl_koto init "$s" --template "$HL_TEMPLATE" </dev/null 2>&1) || rc=$?
    [ "$rc" -eq 0 ] && return 0
    # A second writer may have created it between the status and the init.
    hl_koto status "$s" </dev/null >/dev/null 2>&1 && return 0
    hl_say "could not create the fleet record session $s"
    return 2
}

hl_write() {
    local id="${1-}" key="${2-}" s parts kind owner repo last json
    s=$(hl_session "$id") || { hl_say "the fleet id is not 32 lowercase hexadecimal characters"; return 1; }
    parts=$(hl_key_kind "$key") || { hl_say "the key is not in the fleet record's layout"; return 1; }
    kind=$(printf '%s\n' "$parts" | sed -n 1p)
    owner=$(printf '%s\n' "$parts" | sed -n 2p)
    repo=$(printf '%s\n' "$parts" | sed -n 3p)
    last=$(printf '%s\n' "$parts" | sed -n 4p)
    json=$(cat) || { hl_say "could not read the entry"; return 1; }
    hl_check_entry "$kind" "$owner" "$repo" "$last" "$json" \
        || { hl_say "the entry is not the shape of a $kind entry for its key"; return 1; }
    json=$(printf '%s' "$json" | jq -cS .) || return 1
    hl_ensure_session "$id" || return 2
    printf '%s\n' "$json" | hl_koto context add "$s" "$key" >/dev/null 2>&1 \
        || { hl_say "could not write $key to the fleet record"; return 2; }
    return 0
}

hl_read() {
    local id="${1-}" key="${2-}" s parts rc=0 json
    s=$(hl_session "$id") || { hl_say "the fleet id is not 32 lowercase hexadecimal characters"; return 2; }
    parts=$(hl_key_kind "$key") || { hl_say "the key is not in the fleet record's layout"; return 2; }
    hl_koto context exists "$s" "$key" </dev/null >/dev/null 2>&1 || rc=$?
    case "$rc" in
        0) ;;
        1) return 1 ;;
        *)
            # A record session that doesn't exist yet holds no entry.
            hl_koto status "$s" </dev/null >/dev/null 2>&1 || return 1
            hl_say "could not check $key in the fleet record"
            return 2
            ;;
    esac
    json=$(hl_koto context get "$s" "$key" </dev/null 2>/dev/null) \
        || { hl_say "could not read $key from the fleet record"; return 2; }
    hl_check_entry $(printf '%s\n' "$parts" | tr '\n' ' ') "$json" \
        || { hl_say "$key in the fleet record is not the shape of its kind"; return 2; }
    printf '%s' "$json" | jq -cS .
}

# hl_list_keys <id> <prefix> -- the fleet record's keys under <prefix>, one
# per line, in one koto call (two when the record session doesn't exist yet,
# which holds none). rc 0 listed, possibly nothing; rc 2 a koto call failed or
# its answer is not a key list.
hl_list_keys() {
    local id="${1-}" prefix="${2-}" s out
    s=$(hl_session "$id") || { hl_say "the fleet id is not 32 lowercase hexadecimal characters"; return 2; }
    if ! out=$(hl_koto context list "$s" --prefix "$prefix" </dev/null 2>/dev/null); then
        hl_koto status "$s" </dev/null >/dev/null 2>&1 || return 0
        hl_say "could not list the fleet record's keys under $prefix"
        return 2
    fi
    printf '%s' "$out" | jq -r --arg p "$prefix" \
        'if type == "array" and all(.[]; type == "string") then .[] | select(startswith($p)) else error("not a key list") end' \
        || { hl_say "the fleet record's key list is not a list of keys"; return 2; }
}

# hl_remove <id> <key> -- drop one entry (a pending/ entry once its pull
# request is recorded). rc 0 removed or already absent, rc 1 a refused key,
# rc 2 a koto call failed.
hl_remove() {
    local id="${1-}" key="${2-}" s rc=0
    s=$(hl_session "$id") || { hl_say "the fleet id is not 32 lowercase hexadecimal characters"; return 1; }
    hl_key_kind "$key" >/dev/null || { hl_say "the key is not in the fleet record's layout"; return 1; }
    hl_koto context exists "$s" "$key" </dev/null >/dev/null 2>&1 || rc=$?
    case "$rc" in
        0) ;;
        1) return 0 ;;
        *) hl_koto status "$s" </dev/null >/dev/null 2>&1 || return 0
           hl_say "could not check $key in the fleet record"; return 2 ;;
    esac
    hl_koto context remove "$s" "$key" </dev/null >/dev/null 2>&1 \
        || { hl_say "could not remove $key from the fleet record"; return 2; }
    return 0
}

# hl_resolve_fleet <fleet-id|""> <session|""> -- print the fleet id a caller
# named: the id itself, or the fleet_id of the session (scripts/fleet-id.sh
# get), or nothing when neither names one (no record). rc 1 for an id or
# session name that fails its grammar, rc 2 when the session's fleet_id
# can't be read.
hl_resolve_fleet() {
    local id="${1-}" s="${2-}" out rc=0
    if [ -n "$id" ]; then
        hl_valid_id "$id" || return 1
        printf '%s\n' "$id"
        return 0
    fi
    [ -n "$s" ] || return 0
    [[ $s =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || return 1
    out=$(bash "$HL_DIR/../../../../scripts/fleet-id.sh" get "$s" </dev/null 2>/dev/null) || rc=$?
    case "$rc" in
        0) id="${out#fleet_id=}"; hl_valid_id "$id" || return 2; printf '%s\n' "$id" ;;
        3) ;;
        *) return 2 ;;
    esac
    return 0
}

# hl_set_state <id> <owner/repo> <number> <state> -- rewrite a held/ entry's
# state, keeping its other fields. rc 1 when there is no such entry or the
# state is refused, rc 2 when a koto call failed.
hl_set_state() {
    local id="${1-}" slug="${2-}" n="${3-}" state="${4-}" key entry rc=0
    hl_valid_slug "$slug" && hl_valid_state "$state" || return 1
    key=$(hl_key_held "${slug%%/*}" "${slug#*/}" "$n") || return 1
    entry=$(hl_read "$id" "$key") || rc=$?
    [ "$rc" -eq 0 ] || return "$rc"
    printf '%s' "$entry" | jq -c --arg s "$state" '.state = $s' | hl_write "$id" "$key"
}

hl_list_held() {
    local id="${1-}" owner="${2-}" repo="${3-}" s out keys key entry rc
    s=$(hl_session "$id") || { hl_say "the fleet id is not 32 lowercase hexadecimal characters"; return 1; }
    hl_valid_owner "$owner" && hl_valid_repo "$repo" || { hl_say "the repository is not owner/repo"; return 1; }
    out=$(hl_koto context list "$s" --prefix "held/$owner/$repo/" </dev/null 2>/dev/null) \
        || { hl_say "could not list the fleet record's held entries"; return 2; }
    keys=$(printf '%s' "$out" | jq -r --arg p "held/$owner/$repo/" \
        'if type == "array" and all(.[]; type == "string") then .[] | select(startswith($p)) else error("not a key list") end') \
        || { hl_say "the fleet record's key list is not a list of keys"; return 2; }
    [ -n "$keys" ] || return 0
    {
        while IFS= read -r key; do
            [ -n "$key" ] || continue
            # A key under the prefix but outside the layout (a deeper path)
            # is not an entry of this repository.
            hl_key_kind "$key" >/dev/null || continue
            rc=0
            entry=$(hl_read "$id" "$key") || rc=$?
            case "$rc" in
                0) printf '%s\n' "$entry" ;;
                1) ;;
                *) return 2 ;;
            esac
        done <<EOF
$keys
EOF
    } | jq -sc 'sort_by(.number) | .[]'
    return "${PIPESTATUS[0]}"
}

# ---- branch names and the push ------------------------------------------------
#
# Every branch the toolkit pushes is named from the work: docs/<topic> for
# scoping, impl/<topic> and impl/<topic>-<node> for a plan, /work-on's
# feature/, fix/ and chore/ branches. A caller maps first (held_branch_name)
# and checks second (held_branch_check), so a refusal only fires on a name
# that is still bad after the mapping. held_push pushes HEAD to that name and
# never forces.

HL_RE_TOPIC='^[a-z0-9][a-z0-9-]*$'
HL_RE_HEXRUN='[0-9a-fA-F]{8,}'
HL_SETTING="$HL_DIR/../../../../scripts/held-setting.sh"

# held_branch_name <topic> <current-branch> -- print branch=<name>: the
# current branch unchanged when it is named from the work, and docs/<topic>
# when it is a session/ branch (a niwa worktree's own, which stays as niwa
# made it locally). rc 1, printing nothing, for an invalid topic or an empty
# branch.
held_branch_name() {
    local topic="${1-}" current="${2-}"
    [[ $topic =~ $HL_RE_TOPIC ]] && [ -n "$current" ] || return 1
    case "$current" in
        session/*) printf 'branch=docs/%s\n' "$topic" ;;
        *) printf 'branch=%s\n' "$current" ;;
    esac
}

# held_branch_bad <name> -- rc 0 when the name may not be pushed: a session/
# name, any run of eight or more hexadecimal characters, a leading `-`, or a
# name git check-ref-format --branch refuses.
held_branch_bad() {
    local name="${1-}"
    [ -n "$name" ] || return 0
    case "$name" in session/*|-*) return 0 ;; esac
    [[ $name =~ $HL_RE_HEXRUN ]] && return 0
    git check-ref-format --branch "$name" >/dev/null 2>&1 || return 0
    return 1
}

# held_branch_check <name> [<topic>] -- rc 0 for a name built from the work.
# Otherwise rc 2 and one next= line naming a work-named branch to use:
# docs/<topic> when the topic is given, else the name with its session/
# prefix and hexadecimal runs taken out, else the literal docs/<topic>.
held_branch_check() {
    local name="${1-}" topic="${2-}" sug=""
    held_branch_bad "$name" || return 0
    if [[ $topic =~ $HL_RE_TOPIC ]]; then
        sug="docs/$topic"
    else
        sug=$(printf '%s' "${name#session/}" | sed -E -e 's/[0-9a-fA-F]{8,}//g' -e 's/-+/-/g' \
            -e 's#/-#/#g' -e 's#-/#/#g' -e 's#^-##' -e 's#-$##' -e 's#//+#/#g' -e 's#^/##' -e 's#/$##')
        case "$name" in session/*) [ -z "$sug" ] || sug="docs/$sug" ;; esac
        case "$sug" in */*) ;; *) sug="" ;; esac
        if [ -z "$sug" ] || held_branch_bad "$sug"; then
            sug='docs/<topic>'
        fi
    fi
    printf 'next=%s\n' "$sug"
    return 2
}

# hl_holds_branch <owner/repo> <fleet-id|""> <branch> [recover] -- rc 0 when
# the fleet holds the branch: its record has a held/ entry for the repository
# naming that branch in state held or pending (held-adopt.sh's entries count),
# or, with recover, a pending/ entry for it that existed before this call. An
# entry only in state withdrawn, released or merged is the fleet's no longer:
# rc 1. A branch the record doesn't name, or no record at all, is decided by
# the setting as held-own.sh decides a pull request: off keeps today's
# behaviour (rc 0), on can't tell (rc 1). rc 2 when a read failed.
hl_holds_branch() {
    local slug="${1-}" id="${2-}" branch="${3-}" recover="${4-}" owner repo s list states rc setting
    owner="${slug%%/*}" repo="${slug#*/}"
    if [ -n "$id" ]; then
        s=$(hl_session "$id") || return 2
        if hl_koto status "$s" </dev/null >/dev/null 2>&1; then
            list=$(hl_list_held "$id" "$owner" "$repo") || return 2
            states=$(printf '%s' "$list" | jq -r --arg b "$branch" 'select(.branch == $b) | .state') || return 2
            if [ -n "$states" ]; then
                grep -Eqx 'held|pending' <<<"$states" && return 0
            fi
            # A take being recovered is newer than any ended entry: the fleet
            # may have handed the unit back and begun to take it again.
            if [ "$recover" = recover ]; then
                rc=0
                hl_read "$id" "$(hl_key_pending "$owner" "$repo" "$branch")" >/dev/null || rc=$?
                case "$rc" in 0) return 0 ;; 1) ;; *) return 2 ;; esac
            fi
            [ -z "$states" ] || return 1
        fi
    fi
    setting=$(bash "$HL_SETTING" </dev/null 2>/dev/null) || return 2
    case "$setting" in
        held=on) return 1 ;;
        held=off*) return 0 ;;
        *) return 2 ;;
    esac
}

# hl_contested <branch> -- the contested result: fixed strings over the
# checked branch name.
hl_contested() {
    printf 'result=contested\ncontested=%s\n' "$1"
    printf "next=origin's %s is a branch this fleet can't tell is its own; a person deletes or adopts it by hand, and the fleet takes another unit\n" "$1"
}

# held_push <target-branch> [<owner/repo> <fleet-id|""> [recover]] -- push
# HEAD to origin's refs/heads/<target-branch> with a plain refspec: never a
# force option and never a `+` refspec. The repository and fleet id name the
# record hl_holds_branch reads; recover counts a pending/ entry that existed
# before the call (one a caller is recovering, never one it just wrote).
#
#   0  pushed, or origin already holds HEAD on a branch the fleet holds:
#      result=pushed
#   3  contested: origin already has the branch and the fleet doesn't hold
#      it, or origin refused the push because the branch exists with other
#      history and the fleet doesn't hold it. Prints result=contested,
#      contested=<branch> and one next= line; nothing is written to the
#      branch.
#   5  behind: origin refused the push on a branch the fleet holds. Prints
#      result=behind and one next= line saying to fetch the branch and rebase
#      onto it; nothing is forced.
#   1  the target fails the branch check (its next= line printed) or an
#      argument fails its grammar
#   2  a read failed (git rev-parse, git ls-remote, the record, the setting)
#   4  the push failed for another reason
held_push() {
    held_push_from HEAD "$@"
}

# held_push_from <source> <target-branch> [<owner/repo> <fleet-id|""> [<recover|""> [<left>]]]
# -- held_push with the commit taken from <source> (HEAD or a local
# refs/heads/<branch>) instead of HEAD: held-open.sh pushes a branch it built
# without checking it out. <left> is the tip held-open.sh proved to be a
# leftover of a closed pull request: while origin's branch is still there, the
# push goes on although the fleet doesn't hold the branch, and git refuses it
# unless <source> contains that tip. Exits and output as held_push.
held_push_from() {
    local src="${1-}" target="${2-}" slug="${3-}" id="${4-}" recover="${5-}" left="${6-}" oid remote hold=0
    case "$src" in
        HEAD) ;;
        refs/heads/*) hl_valid_branch "${src#refs/heads/}" || { hl_say "the source is not HEAD or a local branch"; return 1; } ;;
        *) hl_say "the source is not HEAD or a local branch"; return 1 ;;
    esac
    held_branch_check "$target" || return 1
    hl_valid_branch "$target" || { hl_say "the branch $target is not one the record can hold"; return 1; }
    if [ -n "$slug$id" ]; then
        hl_valid_slug "$slug" || { hl_say "the repository is not owner/repo"; return 1; }
        [ -z "$id" ] || hl_valid_id "$id" || { hl_say "the fleet id is not 32 lowercase hexadecimal characters"; return 1; }
    fi
    oid=$(git rev-parse --verify -q "$src^{commit}") || { hl_say "git rev-parse $src failed"; return 2; }
    remote=$(git ls-remote origin "refs/heads/$target" </dev/null) \
        || { hl_say "git ls-remote origin failed"; return 2; }
    remote=$(printf '%s\n' "$remote" | awk 'NR == 1 { print $1 }')
    if [ -n "$remote" ] && [ "$remote" != "$left" ]; then
        hl_holds_branch "$slug" "$id" "$target" "$recover" || hold=$?
        case "$hold" in
            0) ;;
            1) hl_contested "$target"; return 3 ;;
            *) hl_say "whether the fleet holds $target can't be read"; return 2 ;;
        esac
        if [ "$remote" = "$oid" ]; then
            printf 'result=pushed\n'
            return 0
        fi
    fi
    if git push -q origin "$src:refs/heads/$target" </dev/null >&2; then
        printf 'result=pushed\n'
        return 0
    fi
    remote=$(git ls-remote origin "refs/heads/$target" </dev/null) \
        || { hl_say "the push to $target failed, and git ls-remote origin failed after it"; return 2; }
    remote=$(printf '%s\n' "$remote" | awk 'NR == 1 { print $1 }')
    if [ -n "$remote" ] && [ "$remote" != "$oid" ]; then
        hold=0
        hl_holds_branch "$slug" "$id" "$target" "$recover" || hold=$?
        case "$hold" in
            0) printf 'result=behind\n'
               printf "next=fetch origin's %s, the branch the fleet holds, rebase onto it and push again; nothing was forced\n" "$target"
               return 5 ;;
            1) hl_contested "$target"; return 3 ;;
            *) hl_say "whether the fleet holds $target can't be read"; return 2 ;;
        esac
    fi
    hl_say "the push of HEAD to origin's $target failed"
    return 4
}

# The sentence an opening body carries until there is work to describe
# (held-open.sh writes it). A body that still has it hasn't been written yet.
HL_OPENING_LINE='The description is written when there is work to show.'

# hl_conventional_title <title> -- 0 when the title is a Conventional Commits
# one whose scope is not an issue number (references/pr-body-conformance.md,
# PB1), so it can be a squash commit's subject.
HL_RE_TITLE='^(feat|fix|docs|style|refactor|perf|test|chore|ci|build|revert)(\(([^()]+)\))?!?: +[^ ].*$'
HL_RE_ISSUE_SCOPE='^([Ii][Ss][Ss][Uu][Ee][-_]?)?#?[0-9]+$'
hl_conventional_title() {
    [[ ${1-} =~ $HL_RE_TITLE ]] || return 1
    local scope="${BASH_REMATCH[3]-}"
    ! [[ $scope =~ $HL_RE_ISSUE_SCOPE ]]
}

# ---- a commit through the contents API ----------------------------------------
#
# The git data API writer in held-open.sh makes a branch and its start commit
# in a repository the session has no clone of. This is its companion for a
# later edit on that branch: one file, one commit, through
# `PUT repos/<repo>/contents/<path>`. The PUT carries the blob sha the edit
# was made against, so GitHub refuses it when the file changed on the branch
# meanwhile; nothing is forced and no ref is written.

HL_RE_PATH='^[A-Za-z0-9._-]+(/[A-Za-z0-9._-]+)*$'
HL_RE_BLOB='^[0-9a-f]{40}$'

# hl_contents_commit <owner/repo> <branch> <path> <file> <message> [<blob>]
# -- commit <file>'s bytes as <path> on <branch>. <blob> is the sha of the
# copy the edit was made from; without it the file's blob on the branch is
# read first (`GET repos/<repo>/contents/<path>?ref=<branch>`). <message> is
# one line.
#
#   0  committed: commit=<sha> on stdout
#   3  the branch moved under the edit: GitHub refused the blob as stale
#      (409 or 422). moved=<branch> on stdout; nothing was written. Read the
#      file again and redo the edit.
#   1  an argument fails its check (nothing was called)
#   2  a read failed, or the write failed for another reason
hl_contents_commit() {
    local slug="${1-}" branch="${2-}" path="${3-}" file="${4-}" msg="${5-}" blob="${6-}" err out rc=0
    hl_valid_slug "$slug" || { hl_say "the repository is not owner/repo"; return 1; }
    hl_valid_branch "$branch" || { hl_say "the branch is not one the record can hold"; return 1; }
    [[ $path =~ $HL_RE_PATH ]] || { hl_say "the path is not a repository path"; return 1; }
    case "/$path/" in */../*|*/./*) hl_say "the path is not a repository path"; return 1 ;; esac
    [ -f "$file" ] || { hl_say "the file to commit is not a file"; return 1; }
    case "$msg" in ''|*$'\n'*|*$'\r'*) hl_say "the commit message is not one line"; return 1 ;; esac
    [ -z "$blob" ] || [[ $blob =~ $HL_RE_BLOB ]] || { hl_say "the blob is not a sha"; return 1; }
    if [ -z "$blob" ]; then
        blob=$(gh api --method GET "repos/$slug/contents/$path?ref=$branch" --jq .sha </dev/null 2>/dev/null) \
            || { hl_say "the blob of $path on $branch can't be read"; return 2; }
        [[ $blob =~ $HL_RE_BLOB ]] || { hl_say "the blob of $path on $branch read as no sha"; return 2; }
    fi
    err=$(mktemp "${TMPDIR:-/tmp}/held-contents.XXXXXX") || { hl_say "no temporary file for the contents write"; return 2; }
    out=$(gh api --method PUT "repos/$slug/contents/$path" -f "message=$msg" \
        -f "content=$(base64 <"$file" | tr -d '\n\r ')" -f "sha=$blob" -f "branch=$branch" \
        --jq .commit.sha </dev/null 2>"$err") || rc=$?
    if [ "$rc" -ne 0 ]; then
        if grep -Eq 'HTTP (409|422)' "$err"; then
            rm -f "$err"
            printf 'moved=%s\n' "$branch"
            return 3
        fi
        rm -f "$err"
        hl_say "the contents write to $path on $branch failed"
        return 2
    fi
    rm -f "$err"
    [[ $out =~ $HL_RE_BLOB ]] || { hl_say "the contents write named no commit"; return 2; }
    printf 'commit=%s\n' "$out"
    return 0
}
