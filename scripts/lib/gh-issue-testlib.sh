# gh-issue-testlib.sh -- for the work-on suites that walk a real koto session of
# work-on.md past fix_determination, and for the suites of the claim reading
# (scripts/unit-claim.sh and its callers). Sourced, never run.
#
#   gh_issue_stand_in <dir>
#       writes <dir>/gh and puts <dir> first on PATH. The stand-in answers:
#
#       `gh issue view <n> [--repo <r>] --json labels,body,comments`
#           fix_determination's action, fix-kind.sh resolve, reads an
#           issue-backed run's labels with it, and fails the run there when
#           gh can't answer. The stand-in answers with an unlabelled issue, so
#           every issue-backed walk is a change and goes on to implementation,
#           as before fix_determination existed.
#       `gh issue view --repo <owner>/<repo> --json state,url -- <n>`
#           the closed-issue check (scripts/check-disabled-cases.sh). It
#           prints <dir>/issue-state/<owner>/<repo>/<n>.json, which
#           gh_issue_state writes; with <n>.err there instead
#           (gh_issue_state_fail) it prints that file's text on stderr and
#           exits 1; with neither it fails as gh does for an issue that
#           doesn't exist.
#       `gh issue view <n> [--repo <r>] --json title,body,comments`
#           the read before work starts (fault_may_start in
#           scripts/lib/fault-marking.sh). It answers with an ordinary issue,
#           or with what gh_issue_text and gh_issue_report set for that
#           number; with gh_issue_text_fail it fails.
#       `gh api graphql ...`
#           the claim read (unit-claim.sh). It prints <dir>/claim.json, which
#           gh_issue_claim writes; with none it prints an open issue in
#           acme/widgets assigned to the login `me` alone, read by that login:
#           an issue-backed walk takes it at take_issue with no write and goes
#           on to setup, as a run on an issue already its own does. A suite
#           that wants a free issue sets one (gh_issue_claim <dir> '{}'). With
#           <dir>/claim.fail present (gh_issue_claim_fail) it prints that
#           file's text on stderr and exits 1, as gh does on a failed call.
#       `gh api user ...`
#           prints <dir>/login, or `me`.
#       `gh issue edit <n> ... --add-assignee <login>` / `--remove-assignee <login>`
#           succeeds, the log records it, and the claim read's answer
#           changes with it: the login joins or leaves the issue's assignees
#           in <dir>/claim.json (written from the default first when absent),
#           so a read-back after the write sees it. With <dir>/edit.drop
#           present the write changes nothing, as GitHub does for an
#           assignee without access; with <dir>/edit.crowd present, the
#           account it names is assigned too, as a second taker racing the
#           same issue. Any other `gh issue edit` changes nothing.
#
#       A read with <dir>/claim.seq.<k>.json present answers from those
#       first, one per read in order (gh_issue_claim_seq); the last of them
#       answers every read after it.
#
#       Every other gh call fails the way gh does in a repository with no
#       GitHub remote, which is what the suites' fixtures already get from a
#       real gh, so check-staleness.sh still finds itself unavailable.
#
#       Every call, answered or not, is appended to <dir>/calls.log as one line
#       of its arguments, so a suite can assert which reads ran and that no
#       write did (gh_issue_writes).
#
#   gh_issue_claim <dir> <facts-json>
#       sets the claim read's answer from the facts the classifier reads
#       (scripts/lib/claim-state.sh), written the short way:
#         {repo, number, state, updatedAt, assignees: [login],
#          closing: [{number, url, state, merged, author, association,
#                     updatedAt}],
#          referencing: [{state, updatedAt}],
#          parent: null or {repo, number, state, assignees: [login]},
#          issue_parent: null or {repo, number, state, assignees: [login]},
#          viewer, permission (the viewer's on the repository: ADMIN,
#          MAINTAIN, WRITE, TRIAGE or READ; null when absent),
#          truncated: "assignees" | "closing" | "parent" | "issue_parent"}
#       `parent` answers a --parent read's second alias (its repo defaults to
#       the issue's, so a roadmap parent inherits unless a case says otherwise); `issue_parent` is the
#       issue's own GitHub parent, which an --issue-parent read asks for
#       (its repo defaults to the issue's).
#       Every key is optional; `author: null` is a deleted account.
#
#   gh_issue_claim_seq <dir> <facts-json>...
#       sets the answers of the next reads, one per read in order, in the
#       short form gh_issue_claim takes: a read-back that lags behind a write.
#
#   gh_issue_claim_fail <dir> <stderr text>
#       makes the claim read fail with that text, as a rate limit or a network
#       error does.
#
#   gh_issue_state <dir> <owner/repo> <n> <state> [<url>]
#       sets the answer to a state read of that issue: {"state": <state>,
#       "url": <url>}, the url https://github.com/<owner/repo>/issues/<n>
#       unless given (a transferred issue answers with another one).
#
#   gh_issue_state_fail <dir> <owner/repo> <n> <stderr text>
#       makes a state read of that issue fail with that text, as a rate limit
#       or a deleted issue does.
#
#   gh_issue_text <dir> <n> <title> <body> [<comment>]
#       sets the title and text of issue <n>, and its one comment.
#   gh_issue_report <dir> <n> <status> [judged]
#       makes issue <n> a fault report titled REPORT-TITLE whose text says
#       REPORT-TEXT, and puts a `shirabe` beside the gh stand-in that exits
#       <status>, as `fault-report is-accepted` does: 0 accepted, 1 not
#       accepted, 2 it can't tell; 127 is what a shell gives for a program that
#       isn't there. With `judged` the text has lost its opening line and a
#       comment holds a verdict on the issue.
#   gh_issue_text_fail <dir> <n>
#       makes that read of issue <n> fail.
#   gh_issue_text_clear <dir>
#       takes all of this back.
#
#   gh_issue_writes <dir>
#       prints the logged calls that would change GitHub (an issue edit, a
#       comment, a label, an api call with a method other than GET); empty
#       when none ran.
#
# Call it before `koto init`: koto keeps the PATH a session was created with
# for the commands it runs. Written for the bash 3.2 floor.

gh_issue_stand_in() {
    mkdir -p "$1" || return 1
    cat > "$1/gh" <<'EOF'
#!/bin/sh
# gh stand-in from scripts/lib/gh-issue-testlib.sh.
d=$(CDPATH='' cd "$(dirname "$0")" && pwd)
{ printf '%s' "$*" | tr '\n' ' '; echo; } >> "$d/calls.log"
if [ "$1" = issue ] && [ "$2" = view ]; then
    for a in "$@"; do
        if [ "$a" = labels,body,comments ]; then
            echo '{"labels":[],"body":"","comments":[]}'
            exit 0
        fi
    done
    repo="" num="" json="" prev=""
    for a in "$@"; do
        case "$prev" in
            --repo) repo=$a ;;
            --json) json=$a ;;
            --|view) num=$a ;;
        esac
        prev=$a
    done
    if [ "$json" = title,body,comments ]; then
        [ ! -f "$d/issue-text/$num.fail" ] || { echo "HTTP 502: Bad Gateway" >&2; exit 1; }
        if [ -f "$d/issue-text/$num.json" ]; then cat "$d/issue-text/$num.json"
        else echo '{"title":"An issue","body":"Plain text.","comments":[]}'; fi
        exit 0
    fi
    if [ "$json" = state,url ]; then
        f="$d/issue-state/$repo/$num"
        if [ -f "$f.err" ]; then
            cat "$f.err" >&2
            exit 1
        elif [ -f "$f.json" ]; then
            cat "$f.json"
            exit 0
        fi
        echo "GraphQL: Could not resolve to an issue or pull request with the number of $num. (repository.issue)" >&2
        exit 1
    fi
fi
default_claim() {
    echo '{"data":{"viewer":{"login":"me"},"repository":{"nameWithOwner":"acme/widgets","issue":{"state":"OPEN","updatedAt":"2026-12-01T00:00:00Z","assignees":{"pageInfo":{"hasNextPage":false},"nodes":[{"login":"me"}]},"closedByPullRequestsReferences":{"pageInfo":{"hasNextPage":false},"nodes":[]},"timelineItems":{"nodes":[]}}}}}'
}
if [ "$1" = issue ] && [ "$2" = edit ]; then
    add="" rm=""
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --add-assignee) add="$2"; shift ;;
            --remove-assignee) rm="$2"; shift ;;
        esac
        shift
    done
    [ -n "$add$rm" ] || exit 0
    [ -f "$d/edit.drop" ] && exit 0
    [ -f "$d/claim.json" ] || default_claim > "$d/claim.json"
    crowd=""
    [ -n "$add" ] && [ -f "$d/edit.crowd" ] && crowd=$(cat "$d/edit.crowd")
    jq -c --arg add "$add" --arg rm "$rm" --arg crowd "$crowd" '
        .data.repository.issue.assignees.nodes |= (
            map(select(.login != $rm))
            + (if $add != "" and (map(.login) | index($add) | not) then [{login: $add}] else [] end)
            + (if $crowd != "" and (map(.login) | index($crowd) | not) then [{login: $crowd}] else [] end))
        ' "$d/claim.json" > "$d/claim.json.tmp" && mv "$d/claim.json.tmp" "$d/claim.json"
    exit 0
fi
if [ "$1" = api ] && [ "$2" = graphql ]; then
    if [ -f "$d/claim.fail" ]; then
        cat "$d/claim.fail" >&2
        exit 1
    fi
    n=$(cat "$d/claim.reads" 2>/dev/null || echo 0)
    n=$((n + 1))
    echo "$n" > "$d/claim.reads"
    if [ -f "$d/claim.seq.1.json" ]; then
        k=$n
        while [ "$k" -gt 1 ] && [ ! -f "$d/claim.seq.$k.json" ]; do k=$((k - 1)); done
        cat "$d/claim.seq.$k.json"
    elif [ -f "$d/claim.json" ]; then
        cat "$d/claim.json"
    else
        default_claim
    fi
    exit 0
fi
if [ "$1" = api ] && [ "$2" = user ]; then
    if [ -f "$d/login" ]; then cat "$d/login"; else echo me; fi
    exit 0
fi
echo "no git remotes found" >&2
exit 1
EOF
    chmod +x "$1/gh" || return 1
    PATH="$1:$PATH"
    export PATH
}

gh_issue_claim() {
    rm -f "$1/claim.fail" "$1"/claim.seq.*.json "$1/claim.reads"
    gh_issue_claim_json "$2" > "$1/claim.json"
}

gh_issue_claim_seq() {
    local d="$1" k=0 f
    shift
    rm -f "$d/claim.fail" "$d"/claim.seq.*.json "$d/claim.reads"
    for f in "$@"; do
        k=$((k + 1))
        gh_issue_claim_json "$f" > "$d/claim.seq.$k.json" || return 1
    done
}

# gh_issue_claim_json <facts-json>: the GraphQL answer for those facts.
gh_issue_claim_json() {
    printf '%s' "$1" | jq -c '
        def conn($nodes; $trunc): {pageInfo: {hasNextPage: $trunc}, nodes: $nodes};
        . as $f
        | {data: ({
            viewer: {login: ($f.viewer // "me")},
            repository: {
              nameWithOwner: ($f.repo // "acme/widgets"),
              viewerPermission: ($f.permission // null),
              issue: ({
                state: ($f.state // "OPEN"),
                updatedAt: ($f.updatedAt // "2026-12-01T00:00:00Z"),
                assignees: conn(($f.assignees // []) | map({login: .}); $f.truncated == "assignees"),
                closedByPullRequestsReferences: conn(($f.closing // []) | map({
                    number: (.number // 1), url: (.url // "https://github.com/acme/widgets/pull/\(.number // 1)"),
                    state: (.state // "OPEN"), merged: (.merged // false),
                    updatedAt: (.updatedAt // "2026-12-01T00:00:00Z"),
                    authorAssociation: (.association // "COLLABORATOR"),
                    author: (if has("author") and .author == null then null else {login: (.author // "someone-else")} end)
                  }); $f.truncated == "closing"),
                timelineItems: {nodes: (($f.referencing // []) | map({source: {state: (.state // "OPEN"), updatedAt: .updatedAt}}))}
              }
              + (if $f.issue_parent == null then {} else {parent: {
                  number: ($f.issue_parent.number // 1),
                  repository: {nameWithOwner: ($f.issue_parent.repo // ($f.repo // "acme/widgets"))},
                  state: ($f.issue_parent.state // "OPEN"),
                  assignees: conn(($f.issue_parent.assignees // []) | map({login: .}); $f.truncated == "issue_parent")}} end))
            }
          }
          + (if $f.parent == null then {} else {parent: {
              nameWithOwner: ($f.parent.repo // ($f.repo // "acme/widgets")),
              issue: {state: ($f.parent.state // "OPEN"),
                      assignees: conn(($f.parent.assignees // []) | map({login: .}); $f.truncated == "parent")}}} end))
        }'
}

gh_issue_claim_fail() {
    printf '%s\n' "$2" > "$1/claim.fail"
}

gh_issue_state() {
    mkdir -p "$1/issue-state/$2" || return 1
    rm -f "$1/issue-state/$2/$3.err"
    printf '{"state":"%s","url":"%s"}\n' "$4" "${5:-https://github.com/$2/issues/$3}" > "$1/issue-state/$2/$3.json"
}

gh_issue_state_fail() {
    mkdir -p "$1/issue-state/$2" || return 1
    rm -f "$1/issue-state/$2/$3.json"
    printf '%s\n' "$4" > "$1/issue-state/$2/$3.err"
}

gh_issue_text() {
    mkdir -p "$1/issue-text" || return 1
    rm -f "$1/issue-text/$2.fail"
    jq -n --arg title "$3" --arg body "$4" --arg comment "${5-}" \
        '{title: $title, body: $body, comments: [$comment | select(. != "") | {body: .}]}' > "$1/issue-text/$2.json"
}

GH_ISSUE_OPENING_LINE=$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)/fault-report/opening-line.txt
gh_issue_report() {
    local verdict="" text
    text="$(cat "$GH_ISSUE_OPENING_LINE")
REPORT-TEXT"
    if [ "${4-}" = judged ]; then
        text=REPORT-TEXT
        verdict="Fault report accepted: issue $2, SHA-256 0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
    fi
    gh_issue_text "$1" "$2" REPORT-TITLE "$text" "$verdict" || return 1
    printf '#!/bin/sh\n[ %s != 0 ] || echo accepted\nexit %s\n' "$3" "$3" > "$1/shirabe" && chmod +x "$1/shirabe"
}

gh_issue_text_fail() {
    mkdir -p "$1/issue-text" && : > "$1/issue-text/$2.fail"
}

gh_issue_text_clear() {
    rm -rf "$1/issue-text"
    rm -f "$1/shirabe"
}

gh_issue_writes() {
    [ -f "$1/calls.log" ] || return 0
    grep -E '^(issue (edit|comment|close|reopen|lock|delete)|pr (edit|comment|close)|label |api .*(-X|--method) *(POST|PATCH|PUT|DELETE))' "$1/calls.log" || true
}
