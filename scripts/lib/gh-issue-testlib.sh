# gh-issue-testlib.sh -- for the work-on suites that walk a real koto session of
# work-on.md past fix_determination, and for the suites of the claim reading
# (scripts/unit-claim.sh and its callers). Sourced, never run.
#
#   gh_issue_stand_in <dir>
#       writes <dir>/gh and puts <dir> first on PATH. The stand-in answers:
#
#       `gh issue view <n> [--repo <r>] --json labels,body`
#           fix_determination's action, fix-kind.sh resolve, reads an
#           issue-backed run's labels with it, and fails the run there when
#           gh can't answer. The stand-in answers with an unlabelled issue, so
#           every issue-backed walk is a change and goes on to implementation,
#           as before fix_determination existed.
#       `gh api graphql ...`
#           the claim read (unit-claim.sh). It prints <dir>/claim.json, which
#           gh_issue_claim writes; with none it prints a free, open, unassigned
#           issue in acme/widgets, read by the login `me`. With
#           <dir>/claim.fail present (gh_issue_claim_fail) it prints that
#           file's text on stderr and exits 1, as gh does on a failed call.
#       `gh api user ...`
#           prints <dir>/login, or `me`.
#       `gh issue edit ...`
#           succeeds and changes nothing; the log records it.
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
#          viewer, truncated: "assignees" | "closing" | "parent"}
#       Every key is optional; `author: null` is a deleted account.
#
#   gh_issue_claim_fail <dir> <stderr text>
#       makes the claim read fail with that text, as a rate limit or a network
#       error does.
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
        if [ "$a" = labels,body ]; then
            echo '{"labels":[],"body":""}'
            exit 0
        fi
    done
fi
if [ "$1" = issue ] && [ "$2" = edit ]; then
    exit 0
fi
if [ "$1" = api ] && [ "$2" = graphql ]; then
    if [ -f "$d/claim.fail" ]; then
        cat "$d/claim.fail" >&2
        exit 1
    fi
    if [ -f "$d/claim.json" ]; then
        cat "$d/claim.json"
    else
        echo '{"data":{"viewer":{"login":"me"},"repository":{"nameWithOwner":"acme/widgets","issue":{"state":"OPEN","updatedAt":"2026-12-01T00:00:00Z","assignees":{"pageInfo":{"hasNextPage":false},"nodes":[]},"closedByPullRequestsReferences":{"pageInfo":{"hasNextPage":false},"nodes":[]},"timelineItems":{"nodes":[]}}}}}'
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
    rm -f "$1/claim.fail"
    printf '%s' "$2" | jq -c '
        def conn($nodes; $trunc): {pageInfo: {hasNextPage: $trunc}, nodes: $nodes};
        . as $f
        | {data: ({
            viewer: {login: ($f.viewer // "me")},
            repository: {
              nameWithOwner: ($f.repo // "acme/widgets"),
              issue: {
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
            }
          }
          + (if $f.parent == null then {} else {parent: {
              nameWithOwner: ($f.parent.repo // "acme/roadmaps"),
              issue: {state: ($f.parent.state // "OPEN"),
                      assignees: conn(($f.parent.assignees // []) | map({login: .}); $f.truncated == "parent")}}} end))
        }' > "$1/claim.json"
}

gh_issue_claim_fail() {
    printf '%s\n' "$2" > "$1/claim.fail"
}

gh_issue_writes() {
    [ -f "$1/calls.log" ] || return 0
    grep -E '^(issue (edit|comment|close|reopen|lock|delete)|pr (edit|comment|close)|label |api .*(-X|--method) *(POST|PATCH|PUT|DELETE))' "$1/calls.log" || true
}
