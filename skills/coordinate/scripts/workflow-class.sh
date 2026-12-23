#!/usr/bin/env bash
# workflow-class.sh -- how a pull request changes the files the merge table's
# workflow row covers (.github/workflows/, .github/actions/, a CODEOWNERS
# file): in a way an ordinary second look may clear, or in one that needs a
# director's recorded decision
# (docs/designs/current/DESIGN-coordinate-merge-policy.md, Decision 8).
#
# Usage: workflow-class.sh --repo <owner/repo> --head <sha> --files <file>
#
# <file> is the pull request's complete file list, one JSON array of GitHub's
# `pulls/<n>/files` entries. It prints one line:
#
#   none                  no covered file in the list
#   ordinary              every covered file changes in a listed ordinary way
#   director <why>        anything else, and anything this can't read
#
# The rule is an allow-list. A covered file is ordinary only when it is a
# modified .github/workflows/*.yml or *.yaml, no line of it is removed, its
# name says nothing of releasing, publishing or deploying, the whole file at
# the head holds no write permission or secret, runs only on pull_request,
# merge_group, schedule, workflow_dispatch, workflow_call or a push held to
# branches (so on no release or tag), every line of it is in the plain subset
# of YAML read here, and each added line is one of:
#
#   - a blank line or a comment, outside any block of text (a comment that
#     speaks to a checker, `# <tool>: ignore`, is not one)
#   - a path, with no `!`, in a `paths:` list its event already had
#   - a whole new step after every step its job already had, of an optional
#     `name` and one `run` that is exactly
#     `bash|sh|python3 <path>_test.sh|_test.py`, in a file that sets no
#     `defaults`. Ahead of one, it could change what that step's check reads.
#
# So a removed, skipped or loosened check, a permission, a secret and a change
# to a release are never ordinary, and neither is an edit this doesn't know.
#
# Reads, one per covered file that gets that far, tried three times:
#   gh api --method GET repos/<repo>/contents/<path>?ref=<head>
#
# Exit codes: 0 a line was printed; 2 a read failed, with nothing on stdout;
# 64 usage. Requires bash 3.2+, jq, gh, awk.
set -uo pipefail

PROG=workflow-class
usage() { sed -n '/^# Usage:/p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 64; }
REPO= HEAD= FILES=
while [ $# -gt 0 ]; do
    [ $# -ge 2 ] || usage
    case "$1" in
        --repo) REPO=$2 ;;
        --head) HEAD=$2 ;;
        --files) FILES=$2 ;;
        *) usage ;;
    esac
    shift 2
done
LC_ALL=C
export LC_ALL
[[ $REPO =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] && [[ $HEAD =~ ^[0-9a-f]{40}$ ]] && [ -r "$FILES" ] || usage

T=$(mktemp -d "${TMPDIR:-/tmp}/workflow-class.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT
director() { printf 'director %s\n' "$*"; exit 0; }

# The files the row covers. merge-verdict.sh's row 14 and land-check.sh's step
# 7b hold the same test; a change to one is a change to all three.
jq -c '.[] | select([.filename, (.previous_filename // empty)] | map(strings)
        | any(startswith(".github/workflows/") or startswith(".github/actions/")
              or . == "CODEOWNERS" or endswith("/CODEOWNERS")))' "$FILES" > "$T/covered" 2> /dev/null \
    || { echo "$PROG: the file list is not a list of files" >&2; exit 2; }
[ -s "$T/covered" ] || { echo none; exit 0; }

# file_at <path>: the file's bytes at the head, in $T/head. Returns 1 when
# GitHub gave no content (a file over the size it inlines), 2 when the read
# failed.
file_at() {
    local n=1
    while ! gh api --method GET "repos/$REPO/contents/$1?ref=$HEAD" < /dev/null > "$T/contents" 2> "$T/err"; do
        echo "$PROG: $1 at the head couldn't be read (attempt $n of 3): $(head -1 "$T/err")" >&2
        [ "$n" -lt 3 ] || return 2
        sleep "$n"
        n=$((n + 1))
    done
    jq -r 'select(.type == "file" and .encoding == "base64") | .content // empty' "$T/contents" 2> /dev/null | tr -d '\n\r ' > "$T/b64"
    [ -s "$T/b64" ] || return 1
    base64 -d < "$T/b64" > "$T/head" 2> /dev/null || base64 -D < "$T/b64" > "$T/head" 2> /dev/null
}

# The judgment of one file: the head's lines, then the numbers of the added
# ones. Prints nothing when every added line is ordinary, else why not.
cat > "$T/judge.awk" <<'AWK'
function indent(s) { match(s, /^ */); return RLENGTH }
function no(why) { if (!said) print why; said = 1; exit }
# plain(v): a scalar in the forms read here: empty, a quoted string with no
# quote or backslash inside, a flow list, or an unquoted one that opens with
# nothing YAML gives a meaning.
function plain(v) {
    if (v == "" || v ~ /^'[^']*'$/ || v ~ /^"[^"\\]*"$/) return 1
    if (v ~ /^\[[^][{}"&*!|>#]*\]$/) return 1
    if (v ~ /^[][{}&*!|>'"%@`#,?]/ || v ~ /^- / || v == "-") return 0
    return v !~ / #/ && v !~ /: / && v !~ /:$/
}
# nest(c, what): the children of one parent are all keys or all entries, at
# one column, under a parent with no value of its own. Anything else is either
# not YAML or a line YAML folds into the value above it, which would change that
# value while looking like an added line.
function nest(c, what) {
    if (parent == "" && what == "item") no("line " i " is outside the YAML read here")
    if (text[parent] != "") no("line " i " continues the value above it")
    if ((parent in shape) && (shape[parent] != what || at_col[parent] != c)) no("line " i " isn't lined up with the entries beside it")
    shape[parent] = what; at_col[parent] = c
}
# event(e): one event the file runs on. Only these are known not to be a
# release's, a tag's or one that runs with the base's rights.
function event(e) {
    gsub(/^['" ]+|['" ]+$/, "", e); events++
    if (e == "push") pushed = 1
    else if (e !~ /^(pull_request|merge_group|schedule|workflow_dispatch|workflow_call)$/) no("the file runs on `" e "`, which isn't an event an ordinary change may touch")
}
FNR == NR { added[$1] = 1; next }
{ line[++n] = $0 }
END {
    depth = 0; block = -1
    for (i = 1; i <= n; i++) {
        s = line[i]
        if (s ~ /\t/ || s ~ /\r/) no("line " i " holds a tab or a carriage return")
        in_ = indent(s)
        # A block of text runs to the first line no deeper than its key.
        if (block >= 0) {
            if (s ~ /^ *$/ || in_ > block) {
                if (i in added) no("line " i " is added inside a block of text")
                kind[i] = "text"; continue
            }
            block = -1
        }
        if (s ~ /^ *$/) { kind[i] = "blank"; continue }
        body = substr(s, in_ + 1)
        if (body ~ /^#/) {
            kind[i] = "comment"
            if ((i in added) && tolower(body) ~ /(ignore|disable|nosec|nosem|nolint|noqa|pragma|suppress|allow|skip|exempt)/) no("line " i " is a comment a checker may read as an exemption")
            continue
        }
        item = 0; col = in_
        if (body ~ /^- /) { item = 1; body = substr(body, 3); col = in_ + 2; if (body ~ /^ /) no("line " i " is outside the YAML read here") }
        # Leave the keys this line closes.
        while (depth > 0 && (at[depth] > in_ || (at[depth] == in_ && !item))) depth--
        parent = depth ? path[depth] : ""
        if (match(body, /^[A-Za-z_][A-Za-z0-9_-]*:( |$)/)) {
            key = body; sub(/:.*$/, "", key)
            val = substr(body, length(key) + 2); sub(/^ */, "", val); sub(/ *$/, "", val)
            nest(item ? in_ : col, item ? "item" : "key")
            if (item) { items++; parent = parent "/-" items; depth++; at[depth] = in_ + 1; path[depth] = parent }
            depth++; at[depth] = col; path[depth] = parent "/" key
            kind[i] = "key"; where[i] = parent; name[i] = key; value[i] = val
            if ((parent, key) in seen) no("line " i " repeats a key")
            seen[parent, key] = i; text[parent "/" key] = val
            if (item) { shape[parent] = "key"; at_col[parent] = col }
            if (val ~ /^[|>][+-]?$/) { block = col; continue }
            if (!plain(val)) no("line " i " is outside the YAML read here")
        } else if (item && plain(body)) {
            nest(in_, "item")
            kind[i] = "item"; where[i] = parent; value[i] = body
            if (body == "") no("line " i " is outside the YAML read here")
        } else no("line " i " is outside the YAML read here")
        last[parent] = i
    }
    for (i = 1; i <= n; i++) {
        if (kind[i] == "key" && name[i] == "defaults") defaults = 1
        if (where[i] == "/on") event(kind[i] == "key" ? name[i] : value[i])
        else if (where[i] ~ /^\/on\/-/) no("line " i " is outside the YAML read here")
    }
    if (text["/on"] != "") {
        v = text["/on"]; gsub(/^\[|\]$/, "", v); m = split(v, listed, ",")
        for (i = 1; i <= m; i++) event(listed[i])
    }
    if (!events) no("the file names no event it runs on")
    # A push held to no branches runs on a new tag too.
    for (v in shape) if (v ~ /^\/on\/push\/branches(-ignore)?$/) held = 1
    for (v in text) if (v ~ /^\/on\/push\/branches(-ignore)?$/ && text[v] !~ /^(\[ *\]|~|null)?$/) held = 1
    if (pushed && !held) no("the file runs on a push held to no branches, which a tag starts")
    for (i = 1; i <= n; i++) {
        if (!(i in added) || kind[i] == "blank" || kind[i] == "comment") continue
        w = where[i]
        if (kind[i] == "item") {
            v = value[i]; gsub(/^['"]|['"]$/, "", v)
            if (w !~ /^\/on\/[a-z_]+\/paths$/) no("line " i " adds an entry that isn't a path a check runs on")
            up = w; sub(/\/paths$/, "", up)
            if (seen[up, "paths"] in added) no("line " i " is in a paths list this change adds")
            if (v ~ /^!/ || v == "" || value[i] ~ /^\[/) no("line " i " narrows the paths a check runs on")
            continue
        }
        if (w !~ /^\/jobs\/[^\/]+\/steps\/-[0-9]+$/) no("line " i " adds `" name[i] "`, which isn't a new test step")
        if (name[i] != "name" && name[i] != "run") no("line " i " gives a step `" name[i] "`")
        if (defaults) no("line " i " adds a step where the file sets `defaults`")
        if (name[i] == "run") {
            v = value[i]
            if (v !~ /^(bash|sh|python3) [A-Za-z0-9_][A-Za-z0-9_.\/-]*_test\.(sh|py)$/ || v ~ /\.\./) no("line " i " adds a step that isn't one test script")
        }
        step[w] = 1
    }
    # A new step is all new and runs something; every key of it was added.
    for (i = 1; i <= n; i++) if (kind[i] == "key" && (where[i] in step)) {
        if (!(i in added)) no("line " i " is an existing step's, and this change gives it lines")
        if (name[i] == "run") runs[where[i]] = 1
    }
    for (w in step) if (!(w in runs)) no("an added step runs nothing")
    # A step's number rises through the file, so one numbered below an
    # existing step of its job runs before it.
    for (i = 1; i <= n; i++) if (kind[i] == "key" && match(where[i], /^\/jobs\/[^\/]+\/steps\/-[0-9]+$/) && !(where[i] in step)) {
        job = where[i]; sub(/-[0-9]+$/, "", job); num = substr(where[i], length(job) + 2) + 0
        if (!(job in old) || num > old[job]) old[job] = num
    }
    for (w in step) {
        job = w; sub(/-[0-9]+$/, "", job); num = substr(w, length(job) + 2) + 0
        if ((job in old) && num < old[job]) no("an added step runs before one the job already had")
    }
}
AWK

while IFS= read -r entry; do
    field() { printf '%s' "$entry" | jq -r "$1"; }
    path=$(field '.filename | strings')
    case "$path" in
        .github/workflows/*/*) director "$path is not a workflow file read here" ;;
        .github/workflows/*.yml | .github/workflows/*.yaml) ;;
        *) director "$path is not a workflow file: an action, a CODEOWNERS file or a file moved away" ;;
    esac
    [[ $path =~ ^[A-Za-z0-9_./-]+$ ]] || director "a workflow file's name has characters this doesn't read"
    status=$(field '.status | strings')
    [ "$status" = modified ] || director "$path is $status, not modified"
    [ "$(field '.deletions')" = 0 ] || director "$path has removed or changed lines, which can remove, skip or loosen a check"
    case "$(printf '%s' "${path##*/}" | tr 'A-Z' 'a-z')" in
        *release* | *publish* | *deploy*) director "$path is about how releases are cut" ;;
    esac
    printf '%s' "$entry" | jq -r '.patch // "" | strings' > "$T/patch"
    [ -s "$T/patch" ] || director "$path comes with no readable patch"

    file_at "$path"
    case $? in
        0) ;;
        1) director "$path at the head has no readable content" ;;
        *) exit 2 ;;
    esac
    # A control character, or one of the three YAML 1.1 ends a line at, can
    # hide a key in what reads here as one comment.
    tr -d '\000-\010\013\014\016-\037\177' < "$T/head" | cmp -s - "$T/head" \
        && ! grep -qF -e $'\302\205' -e $'\342\200\250' -e $'\342\200\251' "$T/head" \
        || director "$path holds a control character or a line break other than a newline"
    tr 'A-Z' 'a-z' < "$T/head" > "$T/lower"
    grep -qE 'secrets|write-all|id-token|^[^#]*: *["'\'']?write["'\'']? *(#.*)?$' "$T/lower" && director "$path holds a secret or a write permission"
    grep -qE 'pull_request_target|workflow_run|gh release|action-gh-release|^ *release:|^ *tags(-ignore)?:|\[[^]]*release' "$T/lower" \
        && director "$path is started by a release or a tag, or by an event that runs with the base's rights"

    # The patch's added lines, as "<line at the head>": their count is the one
    # GitHub gives, and each is the head's own line, so the patch is this
    # head's and complete.
    awk '
        /^@@ / { split($3, a, ","); at = substr(a[1], 2) + 0; next }
        /^\+/ { print at "\t" substr($0, 2); at++; next }
        /^\\/ { next }
        /^-/ { print "0\t"; next }
        { at++ }' "$T/patch" > "$T/added"
    [ "$(wc -l < "$T/added" | tr -d ' ')" = "$(field '.additions')" ] || director "$path has a patch that isn't complete"
    awk -F'\t' 'FNR == NR { l[FNR] = $0; next }
        { n = $1; sub(/^[0-9]*\t/, ""); if (n == 0 || !(n in l) || l[n] != $0) exit 1 }' "$T/head" "$T/added" \
        || director "$path has a patch that isn't the head's"
    cut -f1 "$T/added" > "$T/numbers"
    why=$(awk -f "$T/judge.awk" "$T/numbers" "$T/head") || director "$path couldn't be judged"
    [ -z "$why" ] || director "$path: $why"
done < "$T/covered"
echo ordinary
