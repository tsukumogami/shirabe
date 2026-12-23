#!/usr/bin/env bash
# tree_test.sh -- does local-ci/tree.sh name the commit to test, and build a
# clean copy of it merged with the default branch?
#
# scripts/local-ci_test.sh drives tree.sh through the runner. This suite
# sources it alone and calls its functions by name, against fixture
# repositories and never the network, for what the runner's report doesn't
# show: the variables each function leaves, its return code for each refusal,
# that sourcing does nothing, and what the clone does and doesn't carry over
# from the source.
#
# Usage: tree_test.sh
# Exit codes: 0 all pass, 1 any failed, 2 a missing tool.
#
# Bash 3.2: no associative arrays, no mapfile.

set -uo pipefail

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)
LIB="$SCRIPT_DIR/tree.sh"

for tool in git awk sed tr; do
    command -v "$tool" >/dev/null 2>&1 || { echo "tree_test: $tool is not on PATH" >&2; exit 2; }
done

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $*"; PASS_COUNT=$((PASS_COUNT+1)); }
fail() { echo "FAIL: $*"; FAIL_COUNT=$((FAIL_COUNT+1)); }

WORKDIR=$(mktemp -d "${TMPDIR:-/tmp}/local-ci-tree-test.XXXXXX") || exit 2
WORKDIR=$(CDPATH='' cd "$WORKDIR" && pwd -P) || exit 2
# The pristine repositories are read-only, so they are opened before removal.
trap 'chmod -R u+w "$WORKDIR" 2>/dev/null; rm -rf "$WORKDIR"' EXIT

unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
export HOME="$WORKDIR/home"
export GIT_CONFIG_GLOBAL=/dev/null
export GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=fixture GIT_AUTHOR_EMAIL=fixture@example.invalid
export GIT_COMMITTER_NAME=fixture GIT_COMMITTER_EMAIL=fixture@example.invalid
mkdir -p "$HOME"

q() {
    local dir=$1
    shift
    git -C "$dir" "$@" >/dev/null 2>&1 || { echo "tree_test: setup failed in $dir: git $*" >&2; exit 2; }
}

echo "--- sourcing"
SOURCED=$(env -i PATH="$PATH" bash --norc -uc '. "$1"' _ "$LIB" 2>&1 </dev/null)
RC=$?
if [ "$RC" -eq 0 ] && [ -z "$SOURCED" ]; then pass "sourcing alone, under set -u, exits 0 and prints nothing"
else fail "sourcing alone: rc $RC, output [$SOURCED]"; fi
# shellcheck source=tree.sh
. "$LIB" || { echo "tree_test: could not source tree.sh" >&2; exit 1; }
for fn in lci_tree_git_ok lci_tree_resolve lci_tree_prepare lci_tree_unit; do
    if [ "$(type -t "$fn")" = function ]; then pass "tree.sh defines $fn"
    else fail "tree.sh does not define $fn"; fi
done
if lci_tree_git_ok 2>/dev/null; then pass "this git can build a merge without a work tree"
else fail "lci_tree_git_ok refused this git"; fi
# A git too old to build the merge, answered by a stand-in on PATH.
mkdir -p "$WORKDIR/oldgit"
printf '#!/bin/sh\necho "git version 2.30.1"\n' > "$WORKDIR/oldgit/git"
chmod +x "$WORKDIR/oldgit/git"
ERR=$(PATH="$WORKDIR/oldgit:$PATH" lci_tree_git_ok 2>&1)
RC=$?
case "$RC:$ERR" in
    2:*"git 2.30.1 is too old"*) pass "a git older than 2.38 is refused with 2, naming the version" ;;
    *) fail "old git: rc $RC [$ERR]" ;;
esac

# The fixture: a hub repository standing in for GitHub, the remote the
# checkout pushes to (a second repository, so the two can differ), and the
# checkout.
HUB="$WORKDIR/hub.git"
REMOTE="$WORKDIR/remote.git"
SRC="$WORKDIR/src"
git init -q --bare -b trunk "$HUB" || exit 2
git init -q -b trunk "$SRC" || exit 2
echo one > "$SRC/file.txt"
echo keep > "$SRC/other.txt"
q "$SRC" add -A
q "$SRC" commit -m base
q "$SRC" push "$HUB" trunk
git clone -q --bare "$HUB" "$REMOTE" || exit 2
q "$SRC" remote add origin "$REMOTE"
q "$SRC" push -u origin trunk
BASE=$(git -C "$SRC" rev-parse HEAD)

echo "--- resolving the commit"
lci_tree_resolve "$SRC" head 2>/dev/null
RC=$?
if [ "$RC" -eq 0 ] && [ "$LCI_COMMIT" = "$BASE" ] && [ "$LCI_PUSHED" = true ] && [ -z "$LCI_FETCH_URL" ]; then
    pass "head: the pushed head of the current branch, marked pushed, with nothing to fetch"
else fail "head: rc $RC commit [$LCI_COMMIT] pushed [$LCI_PUSHED]"; fi
case "$LCI_COMMIT_FROM" in
    "the pushed head of origin/trunk") pass "head: the report phrase names the remote branch" ;;
    *) fail "head: phrase [$LCI_COMMIT_FROM]" ;;
esac
q "$SRC" checkout -b topic
ERR=$(lci_tree_resolve "$SRC" head 2>&1)
RC=$?
case "$RC:$ERR" in
    10:*"the branch topic has no pushed head"*) pass "head: a branch the remote lacks returns 10" ;;
    *) fail "head, unpushed branch: rc $RC [$ERR]" ;;
esac
echo two > "$SRC/file.txt"
q "$SRC" commit -am "topic change"
q "$SRC" push -u origin topic
TOPIC=$(git -C "$SRC" rev-parse HEAD)
echo three > "$SRC/file.txt"
q "$SRC" commit -am "not pushed"
AHEAD=$(git -C "$SRC" rev-parse HEAD)
ERR=$(lci_tree_resolve "$SRC" head 2>&1)
RC=$?
case "$RC:$ERR" in
    11:*"$AHEAD"*"$TOPIC"*) pass "head: a local head ahead of the pushed one returns 11, naming both ids" ;;
    *) fail "head, differing: rc $RC [$ERR]" ;;
esac
# A branch pushed under another name is read by its upstream's name.
q "$SRC" checkout -b renamed "$TOPIC"
q "$SRC" branch --set-upstream-to=origin/topic
lci_tree_resolve "$SRC" head 2>/dev/null
RC=$?
if [ "$RC" -eq 0 ] && [ "$LCI_COMMIT" = "$TOPIC" ] && [ "$LCI_COMMIT_FROM" = "the pushed head of origin/topic" ]; then
    pass "head: a branch tracking another name is compared with its upstream"
else fail "head, renamed upstream: rc $RC [$LCI_COMMIT_FROM]"; fi
lci_tree_resolve "$SRC" ref topic 2>/dev/null
RC=$?
if [ "$RC" -eq 0 ] && [ "$LCI_COMMIT" = "$TOPIC" ] && [ "$LCI_PUSHED" = true ] \
    && [ "$LCI_FETCH_URL" = "$REMOTE" ] && [ "$LCI_FETCH_REF" = refs/heads/topic ]; then
    pass "ref: the remote branch's head, with the URL and ref to fetch it from"
else fail "ref: rc $RC commit [$LCI_COMMIT] url [$LCI_FETCH_URL] ref [$LCI_FETCH_REF]"; fi
lci_tree_resolve "$SRC" ref absent 2>/dev/null
RC=$?
if [ "$RC" -eq 10 ] && [ -z "$LCI_COMMIT" ]; then pass "ref: a branch the remote lacks returns 10 and leaves no commit"
else fail "ref, absent: rc $RC commit [$LCI_COMMIT]"; fi
# ls-remote matches a pattern at any depth; only the exact branch counts.
q "$SRC" push origin "$BASE:refs/heads/nested/topic"
q "$SRC" push origin --delete topic
lci_tree_resolve "$SRC" ref topic 2>/dev/null
RC=$?
if [ "$RC" -eq 10 ]; then pass "ref: a deeper branch ending in the same name is not taken for it"
else fail "ref, nested name: rc $RC commit [$LCI_COMMIT]"; fi
q "$SRC" push origin "$TOPIC:refs/heads/topic"
lci_tree_resolve "$SRC" commit "$AHEAD" 2>/dev/null
RC=$?
if [ "$RC" -eq 0 ] && [ "$LCI_COMMIT" = "$AHEAD" ] && [ "$LCI_PUSHED" = false ]; then
    pass "commit: a local commit, marked not pushed"
else fail "commit: rc $RC commit [$LCI_COMMIT] pushed [$LCI_PUSHED]"; fi
case "$LCI_COMMIT_FROM" in
    unpushed:*) pass "commit: the report phrase says unpushed" ;;
    *) fail "commit: phrase [$LCI_COMMIT_FROM]" ;;
esac
lci_tree_resolve "$SRC" commit "$(git -C "$SRC" rev-parse --short "$AHEAD")" 2>/dev/null
if [ "$LCI_COMMIT" = "$AHEAD" ]; then pass "commit: a short id is resolved to the full one"
else fail "commit, short id: [$LCI_COMMIT]"; fi
lci_tree_resolve "$SRC" commit nonesuch 2>/dev/null
RC=$?
if [ "$RC" -eq 2 ] && [ -z "$LCI_COMMIT" ]; then pass "commit: an id naming no commit returns 2"
else fail "commit, bad id: rc $RC"; fi
NOREMOTE="$WORKDIR/noremote"
git init -q -b trunk "$NOREMOTE" || exit 2
echo x > "$NOREMOTE/x"
q "$NOREMOTE" add -A
q "$NOREMOTE" commit -m x
lci_tree_resolve "$NOREMOTE" head 2>/dev/null
RC=$?
if [ "$RC" -eq 10 ]; then pass "head: a checkout with no remote returns 10"
else fail "head, no remote: rc $RC"; fi
q "$NOREMOTE" remote add origin "$WORKDIR/does-not-exist.git"
lci_tree_resolve "$NOREMOTE" head 2>/dev/null
RC=$?
if [ "$RC" -eq 2 ]; then pass "head: a remote that doesn't answer returns 2, not 10"
else fail "head, dead remote: rc $RC"; fi

echo "--- preparing the tree"
# The hub's trunk moves on after the topic branched; the checkout's remote
# keeps the old trunk.
ADV="$WORKDIR/adv"
git clone -q "$HUB" "$ADV" || exit 2
echo moved > "$ADV/other.txt"
q "$ADV" commit -am "trunk moves"
q "$ADV" push origin trunk
HUB_HEAD=$(git -C "$ADV" rev-parse HEAD)
# A hook and a template in the source, neither of which may run in the clone.
mkdir -p "$SRC/.git/hooks"
printf '#!/bin/sh\necho ran > "%s/hook-ran"\n' "$WORKDIR" > "$SRC/.git/hooks/post-checkout"
chmod +x "$SRC/.git/hooks/post-checkout"
# And a template directory git would copy hooks from into any new repository:
# with it honoured and hooks on, the clone's own checkout would run this one.
mkdir -p "$WORKDIR/template/hooks"
printf '#!/bin/sh\necho ran > "%s/template-hook-ran"\n' "$WORKDIR" > "$WORKDIR/template/hooks/post-checkout"
chmod +x "$WORKDIR/template/hooks/post-checkout"
export GIT_TEMPLATE_DIR="$WORKDIR/template"
lci_tree_resolve "$SRC" ref topic 2>/dev/null
# The pristine repository first, then one unit's tree cloned from it.
PRISTINE="$WORKDIR/pristine-clean.git"
DIR="$WORKDIR/tree-clean"
lci_tree_prepare "$SRC" "$HUB" "$PRISTINE" 2>"$WORKDIR/stderr"
RC=$?
if [ "$RC" -eq 0 ]; then pass "a commit that merges cleanly is prepared"
else fail "prepare: rc $RC [$(cat "$WORKDIR/stderr")]"; fi
if [ "$(git -C "$PRISTINE" rev-parse --is-bare-repository)" = true ] && [ -z "$(git -C "$PRISTINE" for-each-ref)" ] \
    && [ "$(git -C "$PRISTINE" rev-parse HEAD)" = "$LCI_MERGE_COMMIT" ] && [ "$LCI_TREE_ORIGIN" = "$HUB" ]; then
    pass "the pristine repository is bare, holds no ref of the source, and is at the merge commit"
else fail "pristine repository: refs [$(git -C "$PRISTINE" for-each-ref)] head [$(git -C "$PRISTINE" rev-parse HEAD 2>&1)]"; fi
if [ -z "$(find "$PRISTINE" -perm -u+w 2>/dev/null)" ]; then pass "nothing in the pristine repository is writable"
else fail "the pristine repository holds writable paths: [$(find "$PRISTINE" -perm -u+w | sed -n '1,5p')]"; fi
lci_tree_unit "$PRISTINE" "$DIR" 2>"$WORKDIR/stderr"
RC=$?
if [ "$RC" -eq 0 ]; then pass "a unit's tree is cloned from the pristine repository"
else fail "unit tree: rc $RC [$(cat "$WORKDIR/stderr")]"; fi
if [ "$LCI_DEFAULT_BRANCH" = trunk ] && [ "$LCI_DEFAULT_COMMIT" = "$HUB_HEAD" ]; then
    pass "the default branch's name and head come from the URL, not the source's remote"
else fail "default: [$LCI_DEFAULT_BRANCH] [$LCI_DEFAULT_COMMIT], hub at $HUB_HEAD"; fi
if [ "$LCI_MERGE_BASE" = "$BASE" ]; then pass "the merge base is left for the caller's diff"
else fail "merge base [$LCI_MERGE_BASE]"; fi
if [ "$(git -C "$DIR" rev-parse HEAD)" = "$LCI_MERGE_COMMIT" ] \
    && [ "$(git -C "$DIR" rev-parse HEAD^1)" = "$HUB_HEAD" ] && [ "$(git -C "$DIR" rev-parse HEAD^2)" = "$TOPIC" ]; then
    pass "the merge commit is checked out: first parent the default head, second the tested commit"
else fail "merge commit parents"; fi
if ! git -C "$DIR" symbolic-ref -q HEAD >/dev/null; then pass "the checkout is detached"
else fail "the checkout is on a branch"; fi
if [ "$(cat "$DIR/file.txt")" = two ] && [ "$(cat "$DIR/other.txt")" = moved ]; then
    pass "the tree holds both sides' changes"
else fail "tree content: [$(cat "$DIR/file.txt")] [$(cat "$DIR/other.txt")]"; fi
if [ ! -e "$WORKDIR/hook-ran" ] && [ "$(git -C "$DIR" config core.hooksPath)" = /dev/null ]; then
    pass "the source's hook didn't run, and the clone has hooks off"
else fail "a hook ran, or hooks are on in the clone"; fi
if [ -z "$(ls -A "$DIR/.git/hooks" 2>/dev/null)" ]; then pass "the clone was made with no template hooks"
else fail "the clone has template hooks: $(ls "$DIR/.git/hooks")"; fi
if [ ! -e "$WORKDIR/template-hook-ran" ] && [ ! -e "$DIR/.git/hooks/post-checkout" ]; then
    pass "a template directory's hook is neither copied into the clone nor run by its checkout"
else fail "the template's hook reached the clone"; fi
unset GIT_TEMPLATE_DIR
if [ -z "$(git -C "$DIR" status --porcelain)" ]; then pass "the prepared tree is clean"
else fail "the prepared tree has changes"; fi
if [ "$(git -C "$DIR" remote get-url origin)" = "$HUB" ] \
    && [ "$(git -C "$DIR" for-each-ref --format='%(refname) %(objectname)')" = "refs/remotes/origin/trunk $HUB_HEAD" ]; then
    pass "the tree's origin is the default URL and its one ref is origin/<default branch> at the fetched head"
else fail "unit tree remote and refs: [$(git -C "$DIR" remote get-url origin)] [$(git -C "$DIR" for-each-ref)]"; fi
if [ -z "$(git -C "$DIR" config --get-regexp '^branch\.')" ]; then pass "the tree's configuration names no branch of the source"
else fail "branch settings in the tree: [$(git -C "$DIR" config --get-regexp '^branch\.')]"; fi
# A second tree from the same pristine repository, after the first was
# written to as a unit might: its repository and its files are its own.
echo scribble > "$DIR/file.txt"
mkdir -p "$DIR/.git/hooks"
echo '#!/bin/sh' > "$DIR/.git/hooks/post-checkout"
git -C "$DIR" config core.worktree "$WORKDIR/elsewhere"
SECOND="$WORKDIR/tree-second"
lci_tree_unit "$PRISTINE" "$SECOND" 2>"$WORKDIR/stderr"
RC=$?
if [ "$RC" -eq 0 ] && [ "$(cat "$SECOND/file.txt")" = two ] && [ ! -e "$SECOND/.git/hooks/post-checkout" ] \
    && [ -z "$(git -C "$SECOND" config --get core.worktree)" ] && [ "$(git -C "$SECOND" rev-parse HEAD)" = "$LCI_MERGE_COMMIT" ]; then
    pass "a second tree holds nothing written to the first tree or its repository"
else fail "second tree: rc $RC [$(cat "$WORKDIR/stderr")]"; fi
# Counted as hard links: a file of a tree's repository shared with the
# pristine one would be a way to write to it.
SHARED_LINKS=$(find "$SECOND/.git" -type f -links +1 | wc -l | tr -d ' ')
if [ "$SHARED_LINKS" = 0 ]; then pass "no file of a tree's repository is hard-linked to another"
else fail "$SHARED_LINKS files of the unit's repository are hard links"; fi
git -C "$DIR" config --unset core.worktree
ERR=$(lci_tree_prepare "$SRC" "$HUB" "$PRISTINE" 2>&1)
RC=$?
if [ "$RC" -eq 2 ]; then pass "a pristine directory that already exists is refused"
else fail "existing directory: rc $RC [$ERR]"; fi
ERR=$(lci_tree_unit "$PRISTINE" "$DIR" 2>&1)
RC=$?
if [ "$RC" -eq 2 ]; then pass "a tree directory that already exists is refused"
else fail "existing tree directory: rc $RC [$ERR]"; fi
ERR=$(LCI_MERGE_COMMIT=""; lci_tree_unit "$PRISTINE" "$WORKDIR/tree-unprepared" 2>&1)
RC=$?
if [ "$RC" -eq 2 ] && [ ! -e "$WORKDIR/tree-unprepared" ]; then pass "with no pristine repository prepared no tree is cloned"
else fail "unprepared: rc $RC [$ERR]"; fi

echo "--- a conflict, and what can't be merged"
q "$ADV" checkout -b clash
echo clash > "$ADV/file.txt"
q "$ADV" commit -am "clashes with topic"
q "$ADV" push origin clash:trunk
lci_tree_resolve "$SRC" ref topic 2>/dev/null
DIR="$WORKDIR/tree-conflict"
# Not in a command substitution: the variables it leaves are read below.
lci_tree_prepare "$SRC" "$HUB" "$DIR" 2>"$WORKDIR/stderr"
RC=$?
ERR=$(cat "$WORKDIR/stderr")
case "$RC:$ERR" in
    12:*"conflicts with trunk"*"file.txt"*) pass "a conflict returns 12, naming the branch and the path" ;;
    *) fail "conflict: rc $RC [$ERR]" ;;
esac
if [ -z "$LCI_MERGE_COMMIT" ] && [ -z "$LCI_TREE_ORIGIN" ] && ! lci_tree_unit "$DIR" "$WORKDIR/tree-of-conflict" 2>/dev/null \
    && [ ! -e "$WORKDIR/tree-of-conflict" ]; then
    pass "a conflict leaves no merge commit, and no tree can be cloned"
else fail "conflict left a tree: [$LCI_MERGE_COMMIT] [$(ls -A "$WORKDIR/tree-of-conflict" 2>/dev/null)]"; fi
ALIEN="$WORKDIR/alien.git"
git init -q --bare -b trunk "$ALIEN" || exit 2
ALIEN_WORK="$WORKDIR/alien-work"
git init -q -b trunk "$ALIEN_WORK" || exit 2
echo alien > "$ALIEN_WORK/a"
q "$ALIEN_WORK" add -A
q "$ALIEN_WORK" commit -m alien
q "$ALIEN_WORK" push "$ALIEN" trunk
ERR=$(lci_tree_prepare "$SRC" "$ALIEN" "$WORKDIR/tree-alien" 2>&1)
RC=$?
case "$RC:$ERR" in
    2:*"shares no history"*) pass "a default branch with no common history returns 2, saying so" ;;
    *) fail "unrelated history: rc $RC [$ERR]" ;;
esac
ERR=$(lci_tree_prepare "$SRC" "$WORKDIR/no-such-hub.git" "$WORKDIR/tree-dead" 2>&1)
RC=$?
case "$RC:$ERR" in
    2:*"could not read the default branch"*) pass "a URL that doesn't answer returns 2, naming it" ;;
    *) fail "dead URL: rc $RC [$ERR]" ;;
esac
LCI_COMMIT=""
ERR=$(lci_tree_prepare "$SRC" "$HUB" "$WORKDIR/tree-none" 2>&1)
RC=$?
if [ "$RC" -eq 2 ] && [ ! -e "$WORKDIR/tree-none" ]; then pass "with no commit resolved nothing is cloned"
else fail "no commit: rc $RC"; fi

echo "--- the source is left alone"
if [ -z "$(git -C "$SRC" for-each-ref refs/local-ci)" ] && ! git -C "$SRC" cat-file -e "$HUB_HEAD" 2>/dev/null \
    && [ "$(git -C "$SRC" worktree list | wc -l | tr -d ' ')" = 1 ]; then
    pass "the source repository gained no ref, no object of the hub's and no worktree"
else fail "the source repository was changed"; fi

echo "--- the repository a checkout pushes to"
# owner_name <url> <expected, empty for refused>
owner_name() {
    local got rc
    got=$(printf '%s\n' "$1" | lci_tree_owner_name)
    rc=$?
    if [ -n "$2" ] && [ "$rc" -eq 0 ] && [ "$got" = "$2" ]; then pass "$1 names $2"
    elif [ -z "$2" ] && [ "$rc" -eq 1 ] && [ -z "$got" ]; then pass "$1 names no repository"
    else fail "$1: rc $rc [$got], expected [$2]"; fi
}
owner_name "https://github.com/acme/widget.git" acme/widget
owner_name "https://github.com/acme/widget" acme/widget
owner_name "https://github.com/acme/widget.git/" acme/widget
owner_name "git@github.com:acme/widget.git" acme/widget
owner_name "ssh://git@github.com/acme/widget.git" acme/widget
owner_name "ssh://git@github.com:22/acme/wid.get_2" acme/wid.get_2
owner_name "$WORKDIR/hub/acme/widget.git" acme/widget
owner_name "widget.git" ""
owner_name "git@github.com:widget.git" ""
owner_name "https://github.com/acme/wid get.git" ""
owner_name "https://github.com/acme/.git" ""
owner_name "https://github.com/acme/..git" ""
owner_name "" ""
# The push URL decides, not the fetch URL, and not a file a commit holds.
PUSHER="$WORKDIR/pusher"
git init -q -b trunk "$PUSHER" || exit 2
q "$PUSHER" remote add origin "https://example.invalid/fetch/side.git"
q "$PUSHER" remote set-url --push origin "git@example.invalid:acme/widget.git"
lci_tree_repository "$PUSHER" 2>/dev/null
RC=$?
if [ "$RC" -eq 0 ] && [ "$LCI_REPOSITORY" = acme/widget ] && [ "$LCI_PUSH_REMOTE" = origin ] \
    && [ "$LCI_PUSH_URL" = "git@example.invalid:acme/widget.git" ]; then
    pass "the repository is read from the remote's push URL"
else fail "push URL: rc $RC [$LCI_REPOSITORY] [$LCI_PUSH_URL]"; fi
q "$PUSHER" remote add upstream "https://example.invalid/other/place.git"
q "$PUSHER" config branch.trunk.remote upstream
lci_tree_repository "$PUSHER" 2>/dev/null
if [ "$LCI_REPOSITORY" = other/place ] && [ "$LCI_PUSH_REMOTE" = upstream ]; then
    pass "the remote is the current branch's configured one, as for the pushed head"
else fail "branch remote: [$LCI_REPOSITORY] [$LCI_PUSH_REMOTE]"; fi
q "$PUSHER" remote set-url upstream "nowhere"
lci_tree_repository "$PUSHER" 2>"$WORKDIR/err"
RC=$?
ERR=$(cat "$WORKDIR/err")
case "$RC:$ERR" in
    2:*"does not end in an owner/name"*) pass "a push URL that names no owner/name returns 2, saying so" ;;
    *) fail "unparseable URL: rc $RC [$ERR]" ;;
esac
if [ -z "$LCI_REPOSITORY" ]; then pass "a refusal leaves no repository"
else fail "a refusal left [$LCI_REPOSITORY]"; fi
BARE_OF_REMOTES="$WORKDIR/no-remote"
git init -q -b trunk "$BARE_OF_REMOTES" || exit 2
ERR=$(lci_tree_repository "$BARE_OF_REMOTES" 2>&1)
RC=$?
case "$RC:$ERR" in
    2:*"has no remote"*) pass "a checkout with no remote returns 2, saying so" ;;
    *) fail "no remote: rc $RC [$ERR]" ;;
esac

echo "--- the caller's git configuration"
# A caller whose global configuration converts line endings: a hosted checkout
# has no such setting, so a script of the tested tree keeps the line endings
# it was committed with.
CRLF_HUB="$WORKDIR/crlf-hub.git"
CRLF_SRC="$WORKDIR/crlf-src"
git init -q --bare -b trunk "$CRLF_HUB" || exit 2
git init -q -b trunk "$CRLF_SRC" || exit 2
printf '#!/bin/sh\necho ok\n' > "$CRLF_SRC/run.sh"
chmod +x "$CRLF_SRC/run.sh"
q "$CRLF_SRC" add -A
q "$CRLF_SRC" commit -m base
q "$CRLF_SRC" remote add origin "$CRLF_HUB"
q "$CRLF_SRC" push -u origin trunk
printf '[core]\n\tautocrlf = true\n\teol = crlf\n' > "$WORKDIR/crlf-gitconfig"
export GIT_CONFIG_GLOBAL="$WORKDIR/crlf-gitconfig"
lci_tree_resolve "$CRLF_SRC" head 2>/dev/null
lci_tree_prepare "$CRLF_SRC" "$CRLF_HUB" "$WORKDIR/crlf-pristine.git" 2>"$WORKDIR/stderr" \
    && lci_tree_unit "$WORKDIR/crlf-pristine.git" "$WORKDIR/crlf-tree" 2>>"$WORKDIR/stderr"
RC=$?
export GIT_CONFIG_GLOBAL=/dev/null
if [ "$RC" -eq 0 ] && [ -f "$WORKDIR/crlf-tree/run.sh" ] && cmp -s "$CRLF_SRC/run.sh" "$WORKDIR/crlf-tree/run.sh"; then
    pass "with core.autocrlf in the caller's global configuration a script of the tree keeps its line endings"
else
    fail "the caller's core.autocrlf reached the tested tree: rc $RC, first line [$(sed -n 1p "$WORKDIR/crlf-tree/run.sh" 2>/dev/null | od -c | sed -n 1p)] [$(cat "$WORKDIR/stderr")]"
fi
if [ -z "$(git -C "$WORKDIR/crlf-tree" status --porcelain 2>/dev/null)" ] && [ "$RC" -eq 0 ]; then
    pass "that tree is clean"
else fail "the tree made under the caller's configuration has changes"; fi
# The reads of a remote keep the caller's configuration: a URL rewrite there
# (as a credential helper would be) is what reaches the remote, and the same
# configuration's core.autocrlf still changes no file of the tree.
REWRITTEN=https://rewritten.invalid/acme/widget.git
printf '[core]\n\tautocrlf = true\n\teol = crlf\n[url "%s"]\n\tinsteadOf = %s\n' "$CRLF_HUB" "$REWRITTEN" > "$WORKDIR/crlf-gitconfig"
export GIT_CONFIG_GLOBAL="$WORKDIR/crlf-gitconfig"
lci_tree_resolve "$CRLF_SRC" head 2>/dev/null
lci_tree_prepare "$CRLF_SRC" "$REWRITTEN" "$WORKDIR/rewritten-pristine.git" 2>"$WORKDIR/stderr" \
    && lci_tree_unit "$WORKDIR/rewritten-pristine.git" "$WORKDIR/rewritten-tree" 2>>"$WORKDIR/stderr"
RC=$?
export GIT_CONFIG_GLOBAL=/dev/null
if [ "$RC" -eq 0 ] && [ "$LCI_DEFAULT_COMMIT" = "$(git -C "$CRLF_SRC" rev-parse HEAD)" ]; then
    pass "a read of the remote follows a URL rewrite of the caller's configuration"
else fail "the remote read did not use the caller's configuration: rc $RC [$(cat "$WORKDIR/stderr")]"; fi
if [ "$RC" -eq 0 ] && cmp -s "$CRLF_SRC/run.sh" "$WORKDIR/rewritten-tree/run.sh"; then
    pass "and the tree made after it still holds the committed line endings"
else fail "the configuration the remote read kept reached the tree: rc $RC"; fi
# git also takes settings from outside its configuration files: the user's
# attributes file, which it reads from $XDG_CONFIG_HOME/git/attributes when
# no setting names another, and configuration handed over in the
# environment. None of them reaches the tree either.
# crlf_tree <name>: prepares and clones a tree of the fixture under whatever
# the caller has set, leaving RC.
crlf_tree() {
    lci_tree_resolve "$CRLF_SRC" head 2>/dev/null
    lci_tree_prepare "$CRLF_SRC" "$CRLF_HUB" "$WORKDIR/$1-pristine.git" 2>"$WORKDIR/stderr" \
        && lci_tree_unit "$WORKDIR/$1-pristine.git" "$WORKDIR/$1-tree" 2>>"$WORKDIR/stderr"
    RC=$?
}
# crlf_kept <name> <what was set>
crlf_kept() {
    if [ "$RC" -eq 0 ] && cmp -s "$CRLF_SRC/run.sh" "$WORKDIR/$1-tree/run.sh"; then
        pass "with $2 a script of the tree keeps its line endings"
    else
        fail "$2 reached the tested tree: rc $RC, first line [$(sed -n 1p "$WORKDIR/$1-tree/run.sh" 2>/dev/null | od -c | sed -n 1p)] [$(cat "$WORKDIR/stderr")]"
    fi
}
HAD_XDG=${XDG_CONFIG_HOME+set}
WAS_XDG=${XDG_CONFIG_HOME:-}
mkdir -p "$WORKDIR/xdg/git"
printf '* text eol=crlf\n' > "$WORKDIR/xdg/git/attributes"
export XDG_CONFIG_HOME="$WORKDIR/xdg"
crlf_tree attr
if [ -n "$HAD_XDG" ]; then export XDG_CONFIG_HOME="$WAS_XDG"; else unset XDG_CONFIG_HOME; fi
crlf_kept attr "an attributes file of the caller's in XDG_CONFIG_HOME"
# A caller may have these set already; they are put back after the case.
HAD_COUNT=${GIT_CONFIG_COUNT+set}
WAS_COUNT=${GIT_CONFIG_COUNT:-}
WAS_KEY=${GIT_CONFIG_KEY_0:-}
WAS_VALUE=${GIT_CONFIG_VALUE_0:-}
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.autocrlf GIT_CONFIG_VALUE_0=true
crlf_tree envcount
if [ -n "$HAD_COUNT" ]; then
    export GIT_CONFIG_COUNT="$WAS_COUNT" GIT_CONFIG_KEY_0="$WAS_KEY" GIT_CONFIG_VALUE_0="$WAS_VALUE"
else
    unset GIT_CONFIG_COUNT GIT_CONFIG_KEY_0 GIT_CONFIG_VALUE_0
fi
crlf_kept envcount "core.autocrlf in the caller's GIT_CONFIG_COUNT variables"
export GIT_CONFIG_PARAMETERS="'core.autocrlf=true'"
crlf_tree envparams
unset GIT_CONFIG_PARAMETERS
crlf_kept envparams "core.autocrlf in the caller's GIT_CONFIG_PARAMETERS"
# GIT_ATTR_SOURCE names a tree whose attributes git uses in place of the
# checkout's own: here a commit of the fixture that sets `eol=crlf`.
ATTR_SRC="$WORKDIR/attr-src"
git clone -q "$CRLF_HUB" "$ATTR_SRC" || exit 2
printf '* text eol=crlf\n' > "$ATTR_SRC/.gitattributes"
q "$ATTR_SRC" add -A
q "$ATTR_SRC" commit -m "attributes"
q "$CRLF_SRC" fetch "$ATTR_SRC" HEAD
GIT_ATTR_SOURCE=$(git -C "$ATTR_SRC" rev-parse HEAD)
export GIT_ATTR_SOURCE
crlf_tree attrsource
unset GIT_ATTR_SOURCE
crlf_kept attrsource "a tree of attributes named by the caller's GIT_ATTR_SOURCE"

echo
echo "tree_test.sh: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" = 0 ]
