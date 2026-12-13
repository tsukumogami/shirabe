# roadmap-issues-lib.sh -- the readers and checks roadmap-issues.sh runs on.
# Sourced, never run: `. "$RI_DIR/roadmap-issues-lib.sh"` after the caller
# sets RI_DIR (this file's directory) and PROG.
#
# It reads a roadmap's issue pointers, its milestones' text, and the
# visibility of the repositories they name. The milestone parser is the
# coordinator's: state-common.sh lib_roadmap_features gives each item's tag,
# status properties and recorded `issue`, so a roadmap this script records
# into reads the same way to pick-facts.sh. ri_milestones adds what only the
# issue path needs (the title, the Issue line and where it sits, the Status
# line, Outcome and Evidence), keyed by the same heading rule.
#
# Requires: bash 3.2+, jq, awk, and gh for ri_visibility.

# The coordinator's scripts directory: state-common.sh and the milestone.sh it
# runs are read there, and state-common.sh finds the status table through it.
RI_COORD="$RI_DIR/../../coordinate/scripts"
RI_COORD=$(cd "$RI_COORD" 2> /dev/null && pwd) || { echo "$PROG: cannot find the coordinator's scripts beside $RI_DIR" >&2; exit 2; }
HERE=$RI_COORD
# shellcheck source=skills/coordinate/scripts/state-common.sh
. "$RI_COORD/state-common.sh"

# The value shapes. A milestone's `**Issue:**` line names a repository
# (`owner/repo`, where the issue will land) or a recorded issue
# (`owner/repo#n`); the frontmatter `issue:` is always a recorded issue. A
# repository name of `.` or `..` is no repository. shirabe-validate's FC21
# holds a committed roadmap to the same shapes.
RI_RE_TARGET='^[A-Za-z0-9][A-Za-z0-9-]*/[A-Za-z0-9_.-]+$'
RI_RE_POINTER='^[A-Za-z0-9][A-Za-z0-9-]*/[A-Za-z0-9_.-]+#[1-9][0-9]*$'

# ri_repo_ok <owner/repo>: the shape holds and the name isn't `.` or `..`.
ri_repo_ok() {
    [[ $1 =~ $RI_RE_TARGET ]] || return 1
    case "${1#*/}" in .|..) return 1 ;; esac
}

# ri_pointer_ok <owner/repo#n>: a recorded issue's shape.
ri_pointer_ok() {
    [[ $1 =~ $RI_RE_POINTER ]] || return 1
    ri_repo_ok "${1%%#*}"
}

# ri_frontmatter <roadmap.md>: the frontmatter's lines, without the `---`
# fences; nothing when the file doesn't open with one.
ri_frontmatter() {
    tr -d '\r' < "$1" | awk 'NR == 1 { if ($0 != "---") exit; next } $0 == "---" { exit } { print }'
}

# ri_fm_scalar <roadmap.md> <key>: a one-line frontmatter value, trimmed.
ri_fm_scalar() {
    ri_frontmatter "$1" | awk -v k="$2" 'index($0, k ":") == 1 { s = substr($0, length(k) + 2); sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); print s; exit }'
}

# ri_fm_block <roadmap.md> <key>: a frontmatter value written as a block
# scalar (`key: |`), its lines with the block's indentation removed, or a
# one-line value as it stands. Trailing blank lines go.
ri_fm_block() {
    ri_frontmatter "$1" | awk -v k="$2" '
        inb && /^[^ \t]/ { inb = 0; done = 1 }
        inb { lines[++n] = $0; next }
        !done && index($0, k ":") == 1 {
            s = substr($0, length(k) + 2); sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s)
            if (s ~ /^[|>][-+0-9]*$/) { inb = 1; next }
            print s; exit
        }
        END {
            ind = -1
            for (i = 1; i <= n; i++) {
                if (lines[i] ~ /^[ \t]*$/) continue
                match(lines[i], /^[ \t]*/)
                if (ind < 0 || RLENGTH < ind) ind = RLENGTH
            }
            while (n > 0 && lines[n] ~ /^[ \t]*$/) n--
            for (i = 1; i <= n; i++) print substr(lines[i], ind + 1)
        }'
}

# ri_title <roadmap.md>: the roadmap's title, its `# ` heading with a leading
# `ROADMAP: ` removed.
ri_title() {
    tr -d '\r' < "$1" | awk '
        NR == 1 && $0 == "---" { infm = 1; next }
        infm { if ($0 == "---") infm = 0; next }
        /^# / { s = substr($0, 3); sub(/^ROADMAP:[ \t]*/, "", s); sub(/[ \t]+$/, "", s); print s; exit }'
}

# ri_milestones <roadmap.md>: the items, in source order, as a JSON array of
# {number, tag, title, issue, issue_line, status_line, heading_line, outcome,
# evidence, status, takes_work, satisfies, closes}. issue is the Issue line's
# value as written ("" without one); the *_line values are the file's line
# numbers (0 when absent). outcome joins its lines with single spaces;
# evidence is one string per `- ` clause, its indented continuation joined.
# status, takes_work, satisfies and closes are lib_roadmap_features', matched
# by position.
ri_milestones() {
    local tsv feats
    lib_roadmap_words "$1"
    feats=$(lib_roadmap_features "$1") || return 2
    tsv=$(tr -d '\r' < "$1" | RF_SECTION="$RM_SECTION" RF_WORD="$RM_WORD" LC_ALL=C awk '
        BEGIN { sect = "## " ENVIRON["RF_SECTION"]; headre = "^(" ENVIRON["RF_WORD"] " [0-9]+|[A-Za-z]+[0-9]+[a-z]?): " }
        function flush() {
            if (have) {
                gsub(/\t/, " ", title); gsub(/\t/, " ", issue); gsub(/\t/, " ", outcome); gsub(/\t/, " ", ev)
                printf "%d\t%s\t%s\t%s\t%d\t%d\t%d\t%s\t%s\n", n, tag, title, issue, iline, sline, hline, outcome, ev
            }
            have = 0; field = ""
        }
        function joined(v, s) { return v == "" ? s : v " " s }
        /^## / { if (inm) { flush(); inm = 0 } s = $0; sub(/[ \t]+$/, "", s); if (s == sect) inm = 1; next }
        !inm { next }
        /^### / {
            flush()
            line = substr($0, 5)
            if (match(line, headre)) {
                n++; have = 1
                tag = substr(line, 1, RLENGTH - 2); title = substr(line, RLENGTH + 1); sub(/[ \t]+$/, "", title)
                issue = ""; iline = 0; sline = 0; hline = NR; outcome = ""; ev = ""; field = ""
            }
            next
        }
        !have { next }
        /^\*\*[A-Z][A-Za-z ]*:\*\*/ {
            name = $0; sub(/^\*\*/, "", name); sub(/:\*\*.*/, "", name)
            rest = $0; sub(/^\*\*[A-Z][A-Za-z ]*:\*\*[ \t]*/, "", rest); sub(/[ \t]+$/, "", rest)
            field = name
            if (name == "Issue") { issue = rest; iline = NR }
            else if (name == "Status") sline = NR
            else if (name == "Outcome") outcome = rest
            next
        }
        /^[ \t]*$/ { field = ""; next }
        field == "Outcome" { s = $0; sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); outcome = joined(outcome, s); next }
        field == "Evidence" {
            if (substr($0, 1, 2) == "- ") {
                s = substr($0, 3); sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s)
                if (s != "") ev = (ev == "" ? s : ev "\037" s)
            } else if ($0 ~ /^[ \t]/ && ev != "") {
                s = $0; sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); ev = ev " " s
            } else field = ""
            next
        }
        END { if (inm) flush() }') || return 2
    printf '%s\n' "$tsv" | jq -R -s -c --argjson f "$feats" 'split("\n") | map(select(. != "") | split("\t"))
        | map(. as $r | ($f[($r[0] | tonumber) - 1] // {}) as $p
            | {number: ($r[0] | tonumber), tag: $r[1], title: $r[2], issue: $r[3],
               issue_line: ($r[4] | tonumber), status_line: ($r[5] | tonumber), heading_line: ($r[6] | tonumber),
               outcome: $r[7], evidence: (($r[8] // "") | if . == "" then [] else split("\u001f") end),
               status: ($p.status // ""), takes_work: ($p.takes_work // true),
               satisfies: ($p.satisfies // false), closes: ($p.closes // false)})'
}

# ri_visibility <owner/repo>: set RI_V to the repository's visibility, read
# live once per run and kept in RI_VIS: public, private or internal, or
# unreadable when the read fails or answers anything else. Never cached
# across runs: a stale value is a leak. Call it outside a command
# substitution, or the run's cache is lost with the subshell.
RI_VIS= RI_V=
ri_visibility() {
    local line
    while IFS= read -r line; do
        [ "${line%% *}" = "$1" ] && { RI_V=${line#* }; return 0; }
    done <<EOF
$RI_VIS
EOF
    RI_V=$(gh api "repos/$1" --jq .visibility 2> /dev/null < /dev/null) || RI_V=
    case "$RI_V" in public|private|internal) ;; *) RI_V=unreadable ;; esac
    RI_VIS="$RI_VIS$1 $RI_V"$'\n'
}

# ri_issue_from_url <url>: owner/repo#n from an issue URL gh prints, or
# nothing (and 1) for any other text.
ri_issue_from_url() {
    local re='^https://github\.com/([A-Za-z0-9][A-Za-z0-9-]*/[A-Za-z0-9_.-]+)/issues/([1-9][0-9]*)$'
    [[ $1 =~ $re ]] || return 1
    printf '%s#%s\n' "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}"
}

# ri_want <milestone.json>: the state the milestone's issue is held to, from
# the fixed status-to-state table: `completed` for a status that satisfies
# (Done and its spellings, Completed, Verified), `not-planned` for one that
# closes without satisfying (Dropped), and `open` for the rest (Not started,
# In progress). It reads `satisfies` first, not only the table's `closes`,
# because v4's Completed keeps the milestone on the roadmap (closes false)
# while its work, and so its issue, is finished.
ri_want() {
    jq -r 'if .satisfies then "completed" elif .closes then "not-planned" else "open" end' "$1"
}

# ri_issue_read <owner/repo#n>: read the issue in one GraphQL query and set
# RI_STATE (open or closed), RI_HAVE (open, completed, not-planned or
# duplicate), RI_MERGED (true when its last ClosedEvent names a merged pull
# request as the closer, else false) and RI_PARENT (the owner/repo#n it is a
# sub-issue of, or empty). Returns 1 when the read fails or answers anything
# else. Call it outside a command substitution.
RI_ISSUE_Q='query($owner: String!, $name: String!, $number: Int!) {
  repository(owner: $owner, name: $name) {
    issue(number: $number) {
      state stateReason
      parent { number repository { nameWithOwner } }
      timelineItems(last: 20, itemTypes: CLOSED_EVENT) {
        nodes { ... on ClosedEvent { closer { ... on PullRequest { merged } } } }
      }
    }
  }
}'
RI_STATE= RI_HAVE= RI_MERGED= RI_PARENT=
ri_issue_read() {
    local r=${1%%#*} n=${1##*#} out row
    RI_STATE= RI_HAVE= RI_MERGED= RI_PARENT=
    out=$(gh api graphql -f query="$RI_ISSUE_Q" -f owner="${r%%/*}" -f name="${r#*/}" -F number="$n" 2> /dev/null < /dev/null) || return 1
    row=$(printf '%s' "$out" | jq -r '.data.repository.issue // empty
        | select(.state == "OPEN" or .state == "CLOSED")
        | [(.state | ascii_downcase),
           (if .state == "OPEN" then "open"
            elif .stateReason == "NOT_PLANNED" then "not-planned"
            elif .stateReason == "DUPLICATE" then "duplicate"
            else "completed" end),
           (((.timelineItems.nodes // []) | last // {} | .closer // {} | .merged) == true | tostring),
           (if .parent then "\(.parent.repository.nameWithOwner)#\(.parent.number)" else "" end)]
        | join("\t")' 2> /dev/null)
    [ -n "$row" ] || return 1
    IFS=$'\t' read -r RI_STATE RI_HAVE RI_MERGED RI_PARENT <<EOF
$row
EOF
    return 0
}
