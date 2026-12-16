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
#   hl_list_held <id> <owner> <repo>
#                           print the repository's held/ entries, one compact
#                           JSON object per line, sorted by number; nothing
#                           when there are none; rc 1 for an invalid input,
#                           rc 2 when a read failed
#
# koto is `${KOTO_BIN:-koto}`. Callers set PROG and `set -uo pipefail`
# themselves; messages go to stderr prefixed with PROG.
#
# Requires: bash 3.2+, jq, koto.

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
