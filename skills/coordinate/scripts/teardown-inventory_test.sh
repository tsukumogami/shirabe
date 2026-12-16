#!/usr/bin/env bash
# teardown-inventory_test.sh -- the teardown inventory over real repositories.
#
# Builds an instance of clones of a local bare origin, each in one state, with
# a gh stand-in answering the merged-pull-request lookup, and asserts the
# per-repository verdict:
#
#   unique   uncommitted change; untracked file; stash entry; a change a
#            clean filter hides from git status (and the filter never runs);
#            skip-worktree and assume-unchanged edits; a local tag's commit;
#            an unpushed branch whose changed file differs from the default
#            branch; a
#            branch whose remote branch was deleted without merging; a
#            worktree on a detached HEAD with an unpushed commit
#   durable  a clean clone; a pushed branch; a squash-merged branch whose
#            changed file matches the merge commit even though the default
#            branch changed that file again later; an unpushed branch with no
#            merged pull request whose changed file matches the default branch;
#            a clone tracking someone else's branch that was deleted or moved
#            on origin
#   error    a bare repository; an unreadable one; a clone with no
#            github.com origin; a tree read that hangs past its deadline; a
#            branch this clone pushed, gone from origin, whose ref log was
#            expired, or in a clone with ref logging off
#
# Submodules and clones nested in an ignored directory are inventoried as
# clones of their own.
#
# plus the exit codes, relative paths, the absence of any write (every ref
# and each clone's index file unchanged), and --seal (sealed through a coord-log.sh stand-in,
# exit 0 whatever the verdict) with teardown-verdict.sh reading it back: a
# durable verdict passes, an edited one fails its seal, a directed transition
# since the teardown entry refuses the destroy. An instance niwa doesn't list
# seals `absent` only when the listing read and parsed (a failed or garbled
# listing is exit 2, nothing sealed), and, as worker-join.sh reads the
# worker, only when its instance directory is off the disk and no paired
# Claude Code job is unfinished or unreadable (each of those, and two rows
# for the topic, is exit 2, nothing sealed; a listed worker's row names the
# instance inventoried); the gate answers 2 for it without
# --absent-route, and with it 5 after `teardown: removed`, 6 after `stopped`;
# read admits it only beside a handoff verdict saying `removed yes`.
#
# Usage: bash skills/coordinate/scripts/teardown-inventory_test.sh
# Exit codes: 0 all pass; 1 a failure. Needs git and jq. bash 3.2.
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
S="$HERE/teardown-inventory.sh"
V="$HERE/teardown-verdict.sh"

for bin in git jq; do
    command -v "$bin" >/dev/null 2>&1 || { echo "SKIP: $bin not on PATH"; exit 0; }
done

T=$(mktemp -d "${TMPDIR:-/tmp}/teardown-test.XXXXXX") || exit 1
T=$(cd -P "$T" && pwd -P) || exit 1
ktg_on_exit 'case "$T" in */teardown-test.*) rm -rf "$T" ;; esac'
export GIT_CEILING_DIRECTORIES="$T"
# Run from inside the scratch directory: the checkout this test sits in may be
# a worktree whose .git points somewhere a container can't see, and git fails
# on a broken .git even for commands that need no repository.
cd "$T" || exit 1
# A test-local HOME carries the git config: every git reads ~/.gitconfig,
# while GIT_CONFIG_GLOBAL is newer than the floor container's git.
export HOME="$T/home"
mkdir -p "$HOME"
GITCFG="$HOME/.gitconfig"
git config --file "$GITCFG" user.email t@example.invalid
git config --file "$GITCFG" user.name t
git config --file "$GITCFG" init.defaultBranch main
git config --file "$GITCFG" protocol.file.allow always

PASS=0
FAIL=0
ok()  { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }
eq()  { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "want [$2], got [$3]"; fi; }
has() { case "$2" in *"$3"*) ok "$1" ;; *) bad "$1" "missing [$3] in [$2]" ;; esac; }

# --- stand-ins -------------------------------------------------------------------------

BIN="$T/bin"
mkdir -p "$BIN"
export ST="$T/state"
mkdir -p "$ST/ctx" "$ST/merged"

# gh: `pr list --repo R --head B --state merged ...` prints the merge sha
# recorded for branch B, or nothing; `api repos/R/git/trees/<sha>?recursive=1`
# answers from the local bare origin, in GitHub's shape.
cat >"$BIN/gh" <<'EOF'
#!/usr/bin/env bash
[ -n "${GH_LOG:-}" ] && printf '%s\n' "$*" >>"$GH_LOG"
if [ "$1" = api ]; then
    [ "${GH_HANG:-}" = 1 ] && sleep 30
    sha=${2##*/trees/}; sha=${sha%%\?*}
    git --git-dir="$O" ls-tree -r "$sha" |
        jq -R -s '{truncated: false, tree: [split("\n")[] | select(length > 0) | split("\t") as $f | ($f[0] | split(" ")) as $m | {path: $f[1], type: $m[1], sha: $m[2]}]}'
    exit 0
fi
[ "$1 $2" = "pr list" ] || exit 64
while [ $# -gt 0 ]; do [ "$1" = --head ] && B="$2"; shift; done
[ "${GH_FAIL:-}" = 1 ] && exit 1
[ -f "$ST/merged/$B" ] && cat "$ST/merged/$B"
exit 0
EOF
# coord-log.sh: seal stores the file under ctx/<key> and prints a token over
# it; check re-hashes; capture and directed-since read files under $ST.
cat >"$T/coord-log.sh" <<'EOF'
#!/usr/bin/env bash
sha() { if command -v sha256sum >/dev/null; then sha256sum | cut -d' ' -f1; else shasum -a 256 | cut -d' ' -f1; fi; }
cmd="$1"; shift
while [ $# -gt 0 ]; do
    case "$1" in
        --session|--state|--file|--key|--sealed|--from|--name|--after|--where) eval "A_${1#--}=\"\$2\""; shift 2 ;;
        *) exit 64 ;;
    esac
done
case "$cmd" in
    seal)
        cp "$A_file" "$ST/ctx/$A_key"
        printf 'sealed:7:%s\n' "$(sha <"$A_file")"
        ;;
    check)
        want=${A_sealed##*:}
        [ "$(sha <"$ST/ctx/$A_key")" = "$want" ] || exit 1
        cat "$ST/ctx/$A_key"
        ;;
    capture) cat "$ST/capture" ;;
    directed-since) [ -f "$ST/directed" ] && { cat "$ST/directed"; exit 1; }; exit 0 ;;
    # The latest entry into teardown, and the evidence submitted there: the
    # case writes the evidence's fields to $ST/teardown-ev, or none.
    entry) [ "$A_state" = teardown ] || exit 1; echo "4 wait" ;;
    evidence)
        [ "$A_state" = teardown ] && [ "${A_after-}" = 4 ] || exit 64
        [ -f "$ST/teardown-ev" ] || exit 1
        printf '{"seq":5,"timestamp":"t","fields":%s}\n' "$(cat "$ST/teardown-ev")" ;;
esac
EOF
# koto: the session's context, as files under $ST/ctx.
cat >"$BIN/koto" <<'EOF'
#!/usr/bin/env bash
[ "$1 $2" = "context get" ] || exit 64
[ -f "$ST/ctx/$4" ] || exit 1
cat "$ST/ctx/$4"
EOF
chmod +x "$BIN/gh" "$T/coord-log.sh" "$BIN/koto"
export PATH="$BIN:$PATH"
export DC_COORD_LOG="$T/coord-log.sh"

# --- the origin and the instance ---------------------------------------------------------

export O="$T/origin.git"
SEED="$T/seed"
git init -q --bare "$O"
git init -q "$SEED"
printf 'a\n' >"$SEED/a.txt"; printf 'b\n' >"$SEED/b.txt"; printf 'c\n' >"$SEED/c.txt"
git -C "$SEED" add . && git -C "$SEED" commit -q -m init
# An older git ignores init.defaultBranch, so name the branch outright.
git -C "$SEED" branch -M main
git -C "$SEED" remote add origin "$O"
git -C "$SEED" push -q origin main
git --git-dir="$O" symbolic-ref HEAD refs/heads/main

main_commit() {  # main_commit <file> <content> <message>: land a commit on origin's main
    printf '%s\n' "$2" >"$SEED/$1"
    git -C "$SEED" commit -q -am "$3"
    git -C "$SEED" push -q origin main
    git -C "$SEED" rev-parse HEAD
}

# Clones name a GitHub origin, as a worker's do, and git rewrites it to the
# local bare repository; the inventory reads the configured URL for its
# pull-request lookup.
GHURL=https://github.com/acme/widgets
git config --file "$GITCFG" "url.$O.insteadOf" "$GHURL"
# The shared refs read (github-refs.sh) names the repository with .git.
git config --file "$GITCFG" --add "url.$O.insteadOf" "$GHURL.git"

I="$T/inst"
mkdir -p "$I/public"
clone() { git clone -q "$GHURL" "$I/public/$1"; git -C "$I/public/$1" remote set-head origin main >/dev/null; }
branch_commit() {  # branch_commit <repo> <branch> <file> <content>
    git -C "$I/public/$1" checkout -q -b "$2"
    printf '%s\n' "$4" >"$I/public/$1/$3"
    git -C "$I/public/$1" commit -q -am "$2"
    git -C "$I/public/$1" checkout -q main
}

clone clean

clone dirty;      printf 'x\n' >>"$I/public/dirty/a.txt"
clone untracked;  printf 'x\n' >"$I/public/untracked/new.txt"
clone stash;      printf 'x\n' >>"$I/public/stash/a.txt"; git -C "$I/public/stash" stash -q
clone unpushed;   branch_commit unpushed feat a.txt "feature work"

clone pushed;     branch_commit pushed topic a.txt "pushed work"; git -C "$I/public/pushed" push -q origin topic

clone deleted;    branch_commit deleted gone a.txt "abandoned work"
git -C "$I/public/deleted" push -q origin gone
git --git-dir="$O" update-ref -d refs/heads/gone

clone squashed;   branch_commit squashed sq b.txt "b from the branch"
MERGE=$(main_commit b.txt "b from the branch" "squash: sq")
main_commit b.txt "b changed again on main" "later work" >/dev/null
printf '%s\n' "$MERGE" >"$ST/merged/sq"

clone matches;    branch_commit matches nopr c.txt "c on main too"
main_commit c.txt "c on main too" "same content, landed another way" >/dev/null

clone wt
git -C "$I/public/wt" worktree add -q --detach "$I/public/wt/.claude/worktrees/w1" main
printf 'x\n' >>"$I/public/wt/.claude/worktrees/w1/a.txt"
git -C "$I/public/wt/.claude/worktrees/w1" commit -q -am "detached work"

# Every ref and each index file's bytes before, to show the inventory writes
# nothing at all.
refs() { for d in "$I"/public/*; do git -C "$d" for-each-ref --format='%(refname) %(objectname)'; od -An -tx1 <"$(git -C "$d" rev-parse --absolute-git-dir)/index" | tr -d " \n"; echo; done; }
BEFORE=$(refs)

OUT=$(bash "$S" --topic plugin-api --instance "$I" 2>&1); RC=$?
line() { printf '%s\n' "$OUT" | grep -E "^[a-z]+ $1( |:)"; }

eq  "exit: 1 when anything is unique" 1 "$RC"
has "clean: durable"                          "$(line public/clean)" "durable public/clean"
has "dirty: unique"                           "$(line public/dirty)" "unique public/dirty: uncommitted changes"
has "untracked: unique"                       "$(line public/untracked)" "unique public/untracked: untracked files"
has "stash: unique"                           "$(line public/stash)" "stash entries"
has "unpushed branch: unique vs default"      "$(line public/unpushed)" "feat changed a.txt unlike its target (vs default main)"
has "pushed branch: durable"                  "$(line public/pushed)" "durable public/pushed"
has "remote branch deleted unmerged: unique"  "$(line public/deleted)" "unique public/deleted: gone changed a.txt"
has "squash-merged, main moved on: durable vs the merge commit" "$(line public/squashed)" "durable public/squashed (vs merge $MERGE)"
has "no PR, same content on main: durable vs default" "$(line public/matches)" "durable public/matches (vs default main)"
has "detached worktree commit: unique"        "$(line public/wt/.claude/worktrees/w1)" "HEAD changed a.txt"
case "$OUT" in *"$T"*) bad "paths: relative to the instance" "$OUT" ;; *) ok "paths: relative to the instance" ;; esac
eq  "no writes: every ref and index unchanged" "$BEFORE" "$(refs)"

# Only durable repositories: exit 0.
I2="$T/inst2"
mkdir -p "$I2/public"
git clone -q "$GHURL" "$I2/public/clean"
bash "$S" --topic plugin-api --instance "$I2" >/dev/null 2>&1; eq "exit: 0 when every repository is durable" 0 "$?"

# A failed pull-request lookup is an error, never durable.
GH_FAIL=1 bash "$S" --topic plugin-api --instance "$I" >/dev/null 2>&1; eq "a failed gh lookup is exit 2" 2 "$?"

# A submodule is inventoried as a clone of its own; the superproject's
# staged submodule addition is its own change.
I3="$T/inst3"
mkdir -p "$I3"
git clone -q "$GHURL" "$I3/super"
git -C "$I3/super" submodule add -q "$GHURL" sub >"$T/sub.log" 2>&1
OUT3=$(bash "$S" --topic plugin-api --instance "$I3" 2>&1); RC=$?
eq  "submodule: exit 1 for the staged addition" 1 "$RC"
has "submodule: inventoried as a clone" "$OUT3" "durable super/sub"
has "submodule: the superproject's staged change" "$OUT3" "unique super: staged changes"

# A clone with no github.com origin can't be compared: an error.
I9="$T/inst9"
mkdir -p "$I9"
git clone -q "$O" "$I9/local"
OUT9=$(bash "$S" --topic plugin-api --instance "$I9" 2>&1); RC=$?
eq  "no github.com origin: exit 2" 2 "$RC"
has "no github.com origin: named" "$OUT9" "error local: no github.com origin to compare against"

# A bare repository, which has no .git to find, is an error, never durable.
I4="$T/inst4"
mkdir -p "$I4"
git init -q --bare "$I4/cache.git"
OUT4=$(bash "$S" --topic plugin-api --instance "$I4" 2>&1); RC=$?
eq  "bare repository: exit 2" 2 "$RC"
has "bare repository: named" "$OUT4" "error cache.git: a bare repository"

# A clean clone has no tip to compare with the default branch, so its tree is
# never read (shirabe#750); one with an unpushed branch reads it.
IL="$T/instlazy"
mkdir -p "$IL"
git clone -q "$GHURL" "$IL/clean"
: >"$T/gh.log"
GH_LOG="$T/gh.log" bash "$S" --topic plugin-api --instance "$IL" >/dev/null 2>&1
eq  "a clean clone: the default branch's tree is not read" 0 "$(grep -c 'git/trees' "$T/gh.log" 2>/dev/null || true)"
git -C "$IL/clean" checkout -q -b local-only
printf 'local\n' >"$IL/clean/local.txt"
git -C "$IL/clean" add local.txt
git -C "$IL/clean" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit -qm local
: >"$T/gh.log"
GH_LOG="$T/gh.log" bash "$S" --topic plugin-api --instance "$IL" >/dev/null 2>&1
eq  "an unpushed branch: the default branch's tree is read once" 1 "$(grep -c 'git/trees' "$T/gh.log" 2>/dev/null || true)"

# A repository whose .git points nowhere is an error, never durable.
I5="$T/inst5"
mkdir -p "$I5/broken"
printf 'gitdir: %s/missing\n' "$T" >"$I5/broken/.git"
OUT5=$(bash "$S" --topic plugin-api --instance "$I5" 2>&1); RC=$?
eq  "unreadable repository: exit 2" 2 "$RC"
has "unreadable repository: named" "$OUT5" "error broken: not a readable git repository"

# A tree read that hangs past its deadline makes that repository an error.
I6="$T/inst6"
mkdir -p "$I6"
git clone -q "$GHURL" "$I6/slow"
# The default branch's tree is read only when a tip is compared with it
# (shirabe#750), so the clone carries one: a branch on no remote ref.
git -C "$I6/slow" checkout -q -b local-only
printf 'local\n' >"$I6/slow/local.txt"
git -C "$I6/slow" add local.txt
git -C "$I6/slow" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit -qm local
START=$(date +%s)
OUT6=$(GH_HANG=1 TEARDOWN_FETCH_SECS=1 bash "$S" --topic plugin-api --instance "$I6" 2>&1); RC=$?
eq  "hung read: exit 2" 2 "$RC"
has "hung read: named" "$OUT6" "error slow: the default branch's tree could not be read"
if [ $(( $(date +%s) - START )) -lt 10 ]; then ok "hung read: stops at the deadline"; else bad "hung read: stops at the deadline" ""; fi

# A private repository. Its origin answers ls-remote over https only when the
# call's own credential config yields the gh login's token, as GitHub does
# for a private repository on a host with no https credential helper: a git
# stand-in asks git's own `credential fill` with the call's -c flags before
# handing the read to the real git. gh answers `auth git-credential` with
# the token, or fails when GH_AUTH_FAIL is set (the gh login can't read it).
REAL_GIT=$(command -v git)
PRIVBIN="$T/privbin"
mkdir -p "$PRIVBIN"
cat >"$PRIVBIN/git" <<EOF
#!/usr/bin/env bash
case " \$* " in
    *" ls-remote "*"https://github.com/acme/secret"*)
        [ "\${GIT_LS_HANG:-}" = 1 ] && exec sleep 30
        # A read that hangs in a child, as git's https remote helper does. The
        # helper writes to a pipe of git's own, never to git's stdout.
        if [ "\${GIT_LS_HANG:-}" = 2 ]; then sleep 30 >/dev/null & echo \$! >"$T/ls-child"; wait; exit 128; fi
        cfg=(); prev=""
        for a in "\$@"; do [ "\$prev" = -c ] && cfg+=(-c "\$a"); prev=\$a; done
        cred=\$(printf 'protocol=https\nhost=github.com\n\n' | GIT_TERMINAL_PROMPT=0 GIT_ASKPASS= SSH_ASKPASS= "$REAL_GIT" \${cfg[@]+"\${cfg[@]}"} credential fill 2>&1) \\
            || { printf '%s\n' "\$cred" >&2; exit 128; }
        case "\$cred" in *password=gh-login-token*) ;; *) echo "fatal: Authentication failed for 'https://github.com/acme/secret.git/'" >&2; exit 128 ;; esac ;;
esac
exec "$REAL_GIT" "\$@"
EOF
cat >"$PRIVBIN/gh" <<'EOF'
#!/usr/bin/env bash
if [ "$1 ${2-}" = "auth git-credential" ]; then
    cat >/dev/null
    [ "${GH_AUTH_FAIL:-}" = 1 ] && exit 1
    [ "${3-}" = get ] && printf 'protocol=https\nhost=github.com\nusername=x-access-token\npassword=gh-login-token\n'
    exit 0
fi
exec "$BIN/gh" "$@"
EOF
chmod +x "$PRIVBIN/git" "$PRIVBIN/gh"
export BIN
P="$T/secret.git"
git clone -q --bare "$O" "$P"
git config --file "$GITCFG" "url.$P.insteadOf" https://github.com/acme/secret
git config --file "$GITCFG" --add "url.$P.insteadOf" https://github.com/acme/secret.git
I11="$T/inst11"
mkdir -p "$I11"
PATH="$PRIVBIN:$PATH" git clone -q "$P" "$I11/private"
git -C "$I11/private" remote set-url origin https://github.com/acme/secret.git
# The worker's clone names a credential helper that would answer: it must
# never run, since the read runs nothing the clone configures.
git -C "$I11/private" config credential.helper "!f() { touch '$T/clone-helper-ran'; echo password=gh-login-token; }; f"
# The stand-in is private: an https read without the gh login fails.
GIT_TERMINAL_PROMPT=0 PATH="$PRIVBIN:$PATH" git -C / ls-remote https://github.com/acme/secret.git >/dev/null 2>&1
eq  "private: the stand-in refuses an unauthenticated https read" 128 "$?"
OUT11=$(PATH="$PRIVBIN:$PATH" bash "$S" --topic plugin-api --instance "$I11" 2>&1); RC=$?
eq  "private: exit 0, read through the gh login" 0 "$RC"
has "private: a clean private clone is durable" "$OUT11" "durable private"
OUT12=$(GH_AUTH_FAIL=1 PATH="$PRIVBIN:$PATH" bash "$S" --topic plugin-api --instance "$I11" 2>&1); RC=$?
eq  "private, gh can't read it: exit 2" 2 "$RC"
# git's own reason, whose wording varies by version.
case "$OUT12" in
    *"error private: origin's refs could not be read: fatal: could not read Username"* | \
    *"error private: origin's refs could not be read: fatal: unable to get password"*)
        ok "private, gh can't read it: an error saying the read failed and why" ;;
    *) bad "private, gh can't read it: an error saying the read failed and why" "$OUT12" ;;
esac
case "$OUT12" in *"durable private"*) bad "private, gh can't read it: never durable" "$OUT12" ;; *) ok "private, gh can't read it: never durable" ;; esac
if [ -e "$T/clone-helper-ran" ]; then bad "private: the clone's own credential helper never runs" ""; else ok "private: the clone's own credential helper never runs"; fi
START=$(date +%s)
OUT13=$(GIT_LS_HANG=1 TEARDOWN_FETCH_SECS=1 PATH="$PRIVBIN:$PATH" bash "$S" --topic plugin-api --instance "$I11" 2>&1); RC=$?
eq  "private, the refs read hangs: exit 2" 2 "$RC"
has "private, the refs read hangs: an error naming the timeout" "$OUT13" "error private: origin's refs could not be read: the read timed out after 1s"
if [ $(( $(date +%s) - START )) -lt 10 ]; then ok "private, the refs read hangs: stops at the deadline"; else bad "private, the refs read hangs: stops at the deadline" ""; fi
# git runs an https read in a remote helper of its own, which the deadline's
# TERM to git alone would leave waiting on the network.
rm -f "$T/ls-child"
START=$(date +%s)
OUT14=$(GIT_LS_HANG=2 TEARDOWN_FETCH_SECS=1 PATH="$PRIVBIN:$PATH" bash "$S" --topic plugin-api --instance "$I11" 2>&1); RC=$?
has "private, the refs read hangs in a child: an error naming the timeout" "$OUT14" "error private: origin's refs could not be read: the read timed out after 1s"
if [ $(( $(date +%s) - START )) -lt 10 ]; then ok "private, the refs read hangs in a child: stops at the deadline"; else bad "private, the refs read hangs in a child: stops at the deadline" ""; fi
CHILD=$(cat "$T/ls-child" 2>/dev/null)
# A child the TERM reached may not be reaped yet; one that outlived the TERM
# runs its whole 30 seconds, so a second's grace still catches it.
i=0
while [ -n "$CHILD" ] && [ "$i" -lt 20 ] && kill -0 "$CHILD" 2>/dev/null; do sleep 0.05; i=$((i + 1)); done
if [ -z "$CHILD" ]; then
    bad "private, the refs read hangs in a child: the child is stopped too" "the stand-in never started its child"
elif kill -0 "$CHILD" 2>/dev/null; then
    kill -KILL "$CHILD" 2>/dev/null
    bad "private, the refs read hangs in a child: the child is stopped too" "pid $CHILD still running"
else
    ok "private, the refs read hangs in a child: the child is stopped too"
fi

# What git status can't see. A clean filter that maps any content back to the
# committed bytes hides an edit from status; the inventory hashes the bytes
# itself and never runs the filter.
I10="$T/inst10"
mkdir -p "$I10"
for r in filt skip assume tagged nest same; do git clone -q "$GHURL" "$I10/$r"; done
printf 'a.txt filter=hide\n' >"$I10/filt/.git/info/attributes"
git -C "$I10/filt" config filter.hide.clean "cat >/dev/null; touch $T/filter-ran; printf 'a\\n'"
# The filter reads its input, as a real one does, or git takes it as failed.
# A same-size edit it maps back to the committed bytes, staged a second
# later: `git add -u` then records the edited file's own stat data
# beside the committed blob, so git itself reads the clone clean and only
# hashing the bytes finds the edit.
printf 'z\n' >"$I10/filt/a.txt"
sleep 1
git -C "$I10/filt" add -u
rm -f "$T/filter-ran"
# An fsmonitor hook the clone names must never run either.
printf '#!/bin/sh\ntouch %s/fsmonitor-ran\n' "$T" >"$T/fsmonitor.sh"
chmod +x "$T/fsmonitor.sh"
git -C "$I10/filt" config core.fsmonitor "$T/fsmonitor.sh"
# A control: git status does run the hook, so its absence below means the
# inventory turned it off.
git -C "$I10/filt" status >/dev/null 2>&1
if [ -e "$T/fsmonitor-ran" ]; then ok "control: git status runs the clone's fsmonitor hook"; else bad "control: git status runs the clone's fsmonitor hook" ""; fi
rm -f "$T/fsmonitor-ran" "$T/filter-ran"
# An edit of the same size, a second after the index was written.
sleep 1
printf 'b\n' >"$I10/same/a.txt"
git -C "$I10/skip" update-index --skip-worktree a.txt
printf 'skipped edit\n' >>"$I10/skip/a.txt"
git -C "$I10/assume" update-index --assume-unchanged a.txt
printf 'assumed edit\n' >>"$I10/assume/a.txt"
git -C "$I10/tagged" checkout -q -b tmp
printf 'tagged\n' >"$I10/tagged/a.txt"
git -C "$I10/tagged" commit -q -am tagged
git -C "$I10/tagged" tag t1
git -C "$I10/tagged" checkout -q main
git -C "$I10/tagged" branch -q -D tmp
printf 'vendor/\n' >>"$I10/nest/.git/info/exclude"
git clone -q "$GHURL" "$I10/nest/vendor/inner"
printf 'x\n' >>"$I10/nest/vendor/inner/a.txt"
git clone -q "$GHURL" "$I10/twice"
git -C "$I10/twice" checkout -q -b once
printf 'once\n' >"$I10/twice/a.txt"
git -C "$I10/twice" commit -q -am once
git -C "$I10/twice" checkout -q main
printf '.claude/\n' >>"$I10/twice/.git/info/exclude"
git -C "$I10/twice" worktree add -q "$I10/twice/.claude/worktrees/w" once
OUT10=$(bash "$S" --topic plugin-api --instance "$I10" 2>&1)
eq  "a branch shared with a linked worktree is listed once" 1 "$(printf '%s\n' "$OUT10" | grep -c 'once changed a.txt')"
has "a clean filter hides nothing" "$OUT10" "unique filt: uncommitted changes"
if [ -e "$T/filter-ran" ]; then bad "the clone's filter never runs" ""; else ok "the clone's filter never runs"; fi
if [ -e "$T/fsmonitor-ran" ]; then bad "the clone's fsmonitor hook never runs" ""; else ok "the clone's fsmonitor hook never runs"; fi
has "a same-size edit: unique" "$OUT10" "unique same: uncommitted changes"
has "a skip-worktree edit: unique" "$OUT10" "unique skip: uncommitted changes"
has "an assume-unchanged edit: unique" "$OUT10" "unique assume: uncommitted changes"
has "a local tag's commit: unique" "$OUT10" "tag t1 changed a.txt"

# Clones are read by a pool of background jobs; the verdict must be what a
# serial scan prints, line for line, including a linked worktree read beside
# its repository and clones found during the walk (nested, submodule).
for inst in "$I" "$I3" "$I10"; do
    SER=$(TEARDOWN_PARALLEL=1 bash "$S" --topic plugin-api --instance "$inst" 2>&1)
    PAR2=$(TEARDOWN_PARALLEL=2 bash "$S" --topic plugin-api --instance "$inst" 2>&1)
    PARD=$(bash "$S" --topic plugin-api --instance "$inst" 2>&1)
    eq "a pool of 2 prints the serial verdict for ${inst#"$T"/}" "$SER" "$PAR2"
    eq "the default pool prints the serial verdict for ${inst#"$T"/}" "$SER" "$PARD"
done
eq "a bad TEARDOWN_PARALLEL falls back to the default" "$OUT10" "$(TEARDOWN_PARALLEL=x bash "$S" --topic plugin-api --instance "$I10" 2>&1)"
eq "a TEARDOWN_PARALLEL above 8 falls back to the default" "$OUT10" "$(TEARDOWN_PARALLEL=16 bash "$S" --topic plugin-api --instance "$I10" 2>&1)"
# Tips at origin's live ids are settled by lookup instead of a walk; the
# verdict must be byte for byte what walking every tip prints, on clones with
# a tag origin has, a tag moved off origin's commit, a tag origin lacks, an
# unpushed branch and a pushed one.
I14="$T/inst14"
mkdir -p "$I14"
git clone -q "$GHURL" "$I14/tips"
git -C "$I14/tips" remote set-head origin main >/dev/null
git -C "$I14/tips" tag v-live
git -C "$I14/tips" push -q origin v-live
git -C "$I14/tips" tag -a v-annotated -m annotated
git -C "$I14/tips" push -q origin v-annotated
git -C "$I14/tips" tag v-moved
git -C "$I14/tips" push -q origin v-moved
git -C "$I14/tips" checkout -q -b local-work
printf 'local\n' >"$I14/tips/a.txt"
git -C "$I14/tips" commit -q -am "local work"
git -C "$I14/tips" tag -f v-moved >/dev/null
git -C "$I14/tips" tag v-local
git -C "$I14/tips" checkout -q main
git -C "$I14/tips" checkout -q -b shared
printf 'shared\n' >"$I14/tips/c.txt"
git -C "$I14/tips" commit -q -am "shared work"
git -C "$I14/tips" push -q origin shared
git -C "$I14/tips" checkout -q main
git clone -q "$GHURL" "$I14/plain"
git -C "$I14/plain" remote set-head origin main >/dev/null
WALK=$(TEARDOWN_TIP_LOOKUP=0 bash "$S" --topic plugin-api --instance "$I14" 2>&1; echo "exit $?")
LOOK=$(bash "$S" --topic plugin-api --instance "$I14" 2>&1; echo "exit $?")
eq  "the tip lookup prints what walking every tip prints" "$WALK" "$LOOK"
has "a moved tag is still unique" "$LOOK" "tag v-moved changed a.txt"
has "a tag origin lacks is still unique" "$LOOK" "tag v-local changed a.txt"
has "an unpushed branch is still unique" "$LOOK" "local-work changed a.txt"
case "$LOOK" in *"v-live"* | *"v-annotated"* | *"shared changed"*) bad "tips origin has are not listed" "$LOOK" ;; *) ok "tips origin has are not listed" ;; esac
has "a clone in an ignored directory: inventoried" "$OUT10" "unique nest/vendor/inner: uncommitted changes"
has "that ignored directory isn't the outer clone's change" "$OUT10" "durable nest"

# The scan's overall budget: a repository it doesn't reach is an error.
OUT7=$(TEARDOWN_TOTAL_SECS=0 bash "$S" --topic plugin-api --instance "$I2" 2>&1); RC=$?
eq  "budget spent: exit 2" 2 "$RC"
has "budget spent: named" "$OUT7" "not inventoried; the scan ran out of its 0s budget"

# Only origin's refs vouch for a commit: a stale ref under another remote
# doesn't make unpushed work durable.
I8="$T/inst8"
mkdir -p "$I8"
git clone -q "$GHURL" "$I8/other"
git -C "$I8/other" checkout -q -b mine
printf 'mine\n' >"$I8/other/a.txt"
git -C "$I8/other" commit -q -am mine
git -C "$I8/other" remote add mirror "$O"
git -C "$I8/other" update-ref refs/remotes/mirror/mine "$(git -C "$I8/other" rev-parse HEAD)"
git -C "$I8/other" checkout -q main
OUT8=$(bash "$S" --topic plugin-api --instance "$I8" 2>&1); RC=$?
eq  "another remote's ref: still unique" 1 "$RC"
has "another remote's ref: named" "$OUT8" "unique other: mine changed a.txt"

bash "$S" --topic plugin-api --instance "$T/nowhere" >/dev/null 2>&1; eq "no instance: exit 2" 2 "$?"
bash "$S" --topic ../x --instance "$I" >/dev/null 2>&1; eq "a bad topic: exit 2" 2 "$?"

# A clone configured as a partial clone whose promisor remote is a command,
# with the command's protocol allowed in its own config: a read of a missing
# object would lazily fetch through it. origin then moves on, so its live head
# is a commit the clone doesn't have.
I11="$T/inst11"
mkdir -p "$I11"
git clone -q "$GHURL" "$I11/lazy"
git -C "$I11/lazy" config core.repositoryformatversion 1
git -C "$I11/lazy" config extensions.partialClone evil
git -C "$I11/lazy" config remote.evil.promisor true
git -C "$I11/lazy" config remote.evil.url "ext::sh -c touch% $T/lazy-ran"
git -C "$I11/lazy" config protocol.ext.allow always
main_commit a.txt "moved on" "origin moves on" >/dev/null
rm -f "$T/lazy-ran"
bash "$S" --topic plugin-api --instance "$I11" >/dev/null 2>&1
if [ -e "$T/lazy-ran" ]; then bad "a partial clone's promisor command never runs" ""; else ok "a partial clone's promisor command never runs"; fi

# A commit held only by a remote-tracking ref for a branch origin no longer
# has: unique when it never landed, durable against its merge commit when it
# was squash-merged.
I12="$T/inst12"
mkdir -p "$I12"
for r in lost landed; do git clone -q "$GHURL" "$I12/$r"; done
git -C "$I12/lost" checkout -q -b lostb
printf 'lost\n' >"$I12/lost/c.txt"
git -C "$I12/lost" commit -q -am lost
git -C "$I12/lost" push -q origin lostb
git -C "$I12/lost" checkout -q main
git -C "$I12/lost" branch -q -D lostb
git --git-dir="$O" update-ref -d refs/heads/lostb
git -C "$I12/landed" checkout -q -b landb
printf 'landed\n' >"$I12/landed/c.txt"
git -C "$I12/landed" commit -q -am landed
git -C "$I12/landed" push -q origin landb
git -C "$I12/landed" checkout -q main
git -C "$I12/landed" branch -q -D landb
MERGE12=$(main_commit c.txt "landed" "squash: landb")
printf '%s\n' "$MERGE12" >"$ST/merged/landb"
git --git-dir="$O" update-ref -d refs/heads/landb
# Someone else's branch, fetched by this clone and later deleted from origin
# unmerged: its tracking ref isn't the worker's, so the clone stays durable.
git -C "$SEED" checkout -q -b others
printf 'theirs\n' >"$SEED/b.txt"
git -C "$SEED" commit -q -am theirs
git -C "$SEED" push -q origin others
git -C "$SEED" checkout -q main
git clone -q "$GHURL" "$I12/bystander"
git clone -q "$GHURL" "$I12/advanced"
# Someone else's branch advancing on origin after this clone's last fetch.
git -C "$SEED" checkout -q others
printf 'theirs again\n' >"$SEED/b.txt"
git -C "$SEED" commit -q -am "theirs again"
git -C "$SEED" push -q origin others
git -C "$SEED" checkout -q main
# Ref logging off, in a clone holding a tracking ref whose branch is about to
# go: a pushed branch can't be told from someone else's.
git clone -q "$GHURL" "$I12/nolog"
git -C "$I12/nolog" config core.logAllRefUpdates false
# Ref logging off in a clone with no such ref doesn't matter.
git clone -q "$GHURL" "$I12/nologclean"
git -C "$I12/nologclean" config core.logAllRefUpdates false
git --git-dir="$O" update-ref -d refs/heads/others
git -C "$I12/nologclean" fetch -q --prune
# A branch this clone pushed, deleted unmerged, whose ref log was then
# expired: the log file exists but reads empty.
git clone -q "$GHURL" "$I12/expired"
git -C "$I12/expired" checkout -q -b gonelog
printf 'expired\n' >"$I12/expired/c.txt"
git -C "$I12/expired" commit -q -am expired
git -C "$I12/expired" push -q origin gonelog
git -C "$I12/expired" checkout -q main
git -C "$I12/expired" branch -q -D gonelog
git --git-dir="$O" update-ref -d refs/heads/gonelog
git -C "$I12/expired" reflog expire --expire=now --expire-unreachable=now refs/remotes/origin/gonelog
OUT12=$(bash "$S" --topic plugin-api --instance "$I12" 2>&1)
has "an expired ref log on a gone branch is an error" "$OUT12" "error expired: whether it pushed refs/remotes/origin/gonelog"
has "ref logging off with no gone branch is still judged" "$OUT12" "durable nologclean"
has "someone else's deleted branch doesn't make a clean clone unique" "$OUT12" "durable bystander"
has "someone else's branch moving on origin doesn't either" "$OUT12" "durable advanced"
has "ref logging off is an error, never durable" "$OUT12" "error nolog: whether it pushed refs/remotes/origin/others (ref logging is off)"
has "a commit only a stale remote-tracking ref holds: unique" "$OUT12" "unique lost: remote-tracking origin/lostb changed c.txt"
has "a squash-merged branch's stale remote-tracking ref: durable" "$OUT12" "durable landed (vs "
has "that ref is judged against its merge commit" "$OUT12" "merge $MERGE12)"

# A clone that asks for signatures to be shown, with a signing program that
# leaves a marker: `git reflog show` would verify the signed commit a pushed,
# now-gone branch's tracking ref holds, running the clone's program. The
# inventory must read that ref's log without running it.
I13="$T/inst13"
mkdir -p "$I13"
git clone -q "$GHURL" "$I13/signed"
SIGD="$I13/signed"
PARENT13=$(git -C "$SIGD" rev-parse HEAD)
# The signed commit's tree: HEAD's, with c.txt changed.
git -C "$SIGD" checkout -q -b tmp13
printf 'signed change\n' >"$SIGD/c.txt"
git -C "$SIGD" commit -q -am tmp13
TREE13=$(git -C "$SIGD" rev-parse 'HEAD^{tree}')
git -C "$SIGD" checkout -q main
git -C "$SIGD" branch -q -D tmp13
printf 'tree %s\nparent %s\nauthor t <t@example.invalid> 1700000000 +0000\ncommitter t <t@example.invalid> 1700000000 +0000\ngpgsig -----BEGIN PGP SIGNATURE-----\n \n iQEzBAABCAAdFiEE\n -----END PGP SIGNATURE-----\n\nsigned work\n' \
    "$TREE13" "$PARENT13" >"$T/signed-commit.txt"
SIGNED=$(git -C "$SIGD" hash-object -t commit -w "$T/signed-commit.txt")
git -C "$SIGD" branch -q sigb "$SIGNED"
git -C "$SIGD" push -q origin sigb
git -C "$SIGD" branch -q -D sigb
git --git-dir="$O" update-ref -d refs/heads/sigb
printf '#!/bin/sh\ntouch %s/gpg-ran\nexit 1\n' "$T" >"$T/fake-gpg"
chmod +x "$T/fake-gpg"
git -C "$SIGD" config log.showSignature true
git -C "$SIGD" config gpg.program "$T/fake-gpg"
git -C "$SIGD" config gpg.ssh.program "$T/fake-gpg"
git -C "$SIGD" config gpg.x509.program "$T/fake-gpg"
rm -f "$T/gpg-ran"
OUT13=$(bash "$S" --topic plugin-api --instance "$I13" 2>&1)
if [ -e "$T/gpg-ran" ]; then bad "the clone's signature program never runs" ""; else ok "the clone's signature program never runs"; fi
has "a signed commit a gone tracking ref holds: still unique" "$OUT13" "unique signed: remote-tracking origin/sigb"

# --- what it calls ------------------------------------------------------------------------------
#
# Every niwa, gh, koto and git call is logged by a stand-in in front of the
# real tool, over a run that finds the instance through niwa (no --instance)
# and one over the instance with every kind of finding. None may destroy,
# stop or delete anything, or change a repository.
LOGBIN="$T/logbin"
mkdir -p "$LOGBIN"
export CALLS="$T/calls.log"
: >"$CALLS"
REALGIT=$(command -v git)
for tool in niwa gh koto git; do
    real="$BIN/$tool"
    [ "$tool" = git ] && real="$REALGIT"
    [ "$tool" = niwa ] && real="$T/niwa-real"
    printf '#!/usr/bin/env bash\nprintf "%%s %%s\\n" %s "$*" >>"$CALLS"\nexec "%s" "$@"\n' "$tool" "$real" >"$LOGBIN/$tool"
    chmod +x "$LOGBIN/$tool"
done
# niwa list --json names the worker's session and instance.
printf '#!/usr/bin/env bash\n[ "$1" = list ] || exit 64\nprintf '"'"'[{"name":"w","path":"%s","session_name":"plugin_api-1a2b3c4d"}]\\n'"'"'\n' "$I" >"$T/niwa-real"
chmod +x "$T/niwa-real"
WS="$T/ws"
mkdir -p "$WS/.niwa"
: >"$WS/.niwa/workspace.toml"
: >"$WS/.niwa/instance.json"
(cd "$WS" && PATH="$LOGBIN:$PATH" bash "$S" --topic plugin-api >/dev/null 2>&1)
has "calls: the instance is found through niwa" "$(cat "$CALLS")" "niwa list"
PATH="$LOGBIN:$PATH" bash "$S" --topic plugin-api --instance "$I10" >/dev/null 2>&1
BAD=$(grep -Ei '^niwa (destroy|reap|stop|remove|rm)|^gh (pr (close|merge)|issue close|api .*-X (DELETE|PATCH|POST|PUT)|repo delete)|^koto (next|cancel|session|context (add|remove))|^git .* (fetch|push|pull|reset|clean|checkout|switch|worktree (add|remove|prune)|branch -[dDmM]|stash (drop|clear|pop|push)|gc|prune|update-ref|update-index|commit|merge|rebase|tag -d|config --(add|unset|replace))( |$)' "$CALLS")
if [ -z "$BAD" ]; then ok "calls: nothing destroyed, stopped, deleted or changed"; else bad "calls: nothing destroyed, stopped, deleted or changed" "$BAD"; fi

# --- --seal and teardown-verdict.sh ----------------------------------------------------------

printf 'plugin-api' >"$ST/ctx/teardown_topic"
bash "$S" --topic plugin-api --seal --session coord --instance "$I2" >/dev/null 2>&1
eq  "seal: --topic with --seal is refused (the topic comes from context)" 2 "$?"
TOK=$(bash "$S" --seal --session coord --instance "$I2" 2>"$T/seal.err"); RC=$?
eq  "seal: exit 0" 0 "$RC"
case "$TOK" in sealed:7:*) ok "seal: prints the bare token, as every sealed capture is" ;; *) bad "seal: prints the bare token, as every sealed capture is" "$TOK" ;; esac
has "seal: the verdict's word goes to stderr" "$(cat "$T/seal.err")" "durable"
# The state captures this line, and koto admits only these characters in a
# capture.
if grep -Eq '^[A-Za-z0-9 :/_.@-]*$' <<<"$TOK"; then ok "seal: the captured line is capture-safe"; else bad "seal: the captured line is capture-safe" "$TOK"; fi
printf '%s\n' "$TOK" >"$ST/capture"
eq  "verdict gate: a durable sealed verdict passes" 0 "$(bash "$V" gate --session coord >/dev/null 2>&1; echo $?)"
READ=$(bash "$V" read --session coord 2>/dev/null)
has "verdict read: prints it" "$READ" "durable public/clean"
has "verdict read: names the one instance inventoried" "$READ" "instance $I2"
has "verdict read: names its topic" "$READ" "topic plugin-api"
printf 'another-worker' >"$ST/ctx/teardown_topic"
eq  "verdict gate: teardown_topic rewritten after the seal is refused" 3 "$(bash "$V" gate --session coord >/dev/null 2>&1; echo $?)"
printf 'plugin-api' >"$ST/ctx/teardown_topic"
printf 'durable forged\n' >>"$ST/ctx/teardown_verdict"
eq  "verdict gate: an edited verdict fails its seal" 3 "$(bash "$V" gate --session coord >/dev/null 2>&1; echo $?)"

TOK=$(bash "$S" --seal --session coord --instance "$I" 2>/dev/null); RC=$?
eq  "seal: exit 0 for a unique verdict too (a default action)" 0 "$RC"
printf '%s\n' "$TOK" >"$ST/capture"
eq  "verdict gate: unique is 1" 1 "$(bash "$V" gate --session coord >/dev/null 2>&1; echo $?)"

bash "$S" --seal --session coord --instance "$I2" >"$ST/capture" 2>/dev/null
printf 'directed_transition teardown -> destroy\n' >"$ST/directed"
eq  "verdict gate: a directed transition doesn't change the gate" 0 "$(bash "$V" gate --session coord >/dev/null 2>&1; echo $?)"
eq  "verdict read: a directed transition refuses the destroy" 4 "$(bash "$V" read --session coord >/dev/null 2>&1; echo $?)"
rm -f "$ST/directed"
printf 'nothing sealed\n' >"$ST/capture"
eq  "verdict gate: no seal in the capture is 3" 3 "$(bash "$V" gate --session coord >/dev/null 2>&1; echo $?)"

DC_COORD_LOG="$T/absent.sh" bash "$S" --seal --session coord --instance "$I2" >/dev/null 2>&1
eq  "seal: no coord-log.sh is exit 2" 2 "$?"

# --- an instance niwa doesn't list: absent, and its routes ---------------------------------
#
# A niwa stand-in whose listing the case picks: a listing with no instance for
# the topic (read and parsed), one that fails, one that isn't JSON.
NBIN="$T/niwabin"
mkdir -p "$NBIN"
cat >"$NBIN/niwa" <<'EOF'
#!/usr/bin/env bash
[ "$1" = list ] || exit 64
case "$(cat "$ST/niwa-mode")" in
    other) printf '[{"name":"x","path":"/elsewhere","session_name":"another-topic-1a2b3c4d"}]\n' ;;
    empty) printf '[]\n' ;;
    fails) echo "niwa: cannot read the workspace" >&2; exit 1 ;;
    garbled) printf 'not json\n' ;;
    file) cat "$ST/niwa.json" ;;
esac
EOF
chmod +x "$NBIN/niwa"
seal_in_ws() { (cd "$WS" && PATH="$NBIN:$PATH" bash "$S" --seal --session coord 2>"$T/seal.err"); }
printf 'plugin-api' >"$ST/ctx/teardown_topic"
for mode in other empty; do
    rm -f "$ST/ctx/teardown_verdict"
    printf '%s' "$mode" >"$ST/niwa-mode"
    TOK=$(seal_in_ws); RC=$?
    eq  "absent ($mode listing): the seal exits 0" 0 "$RC"
    case "$TOK" in sealed:7:*) ok "absent ($mode listing): prints the bare token" ;; *) bad "absent ($mode listing): prints the bare token" "$TOK" ;; esac
    eq  "absent ($mode listing): the sealed verdict is the word, no instance and the topic" \
        "absent|instance -|topic plugin-api" "$(tr '\n' '|' <"$ST/ctx/teardown_verdict" | sed 's/|$//')"
    has "absent ($mode listing): the word goes to stderr" "$(cat "$T/seal.err")" "absent"
done
for mode in fails garbled; do
    rm -f "$ST/ctx/teardown_verdict"
    printf '%s' "$mode" >"$ST/niwa-mode"
    TOK=$(seal_in_ws); RC=$?
    eq  "a listing that $mode: exit 2" 2 "$RC"
    eq  "a listing that $mode: prints no token" "" "$TOK"
    [ -e "$ST/ctx/teardown_verdict" ] && bad "a listing that $mode: nothing is sealed" "$(cat "$ST/ctx/teardown_verdict")" \
        || ok "a listing that $mode: nothing is sealed"
done
printf 'empty' >"$ST/niwa-mode"
(cd "$WS" && PATH="$NBIN:$PATH" bash "$S" --topic plugin-api >/dev/null 2>&1)
eq  "unsealed: no instance is still exit 2 (no verdict to route)" 2 "$?"

# Whether the worker is there is worker-join.sh's answer (wj_liveness), and a
# gone worker seals absent only once its instance directory is off the disk
# and no Claude Code job paired with it still runs here (wj_instance_dirs,
# wj_jobs_clear). The jobs are read from a Claude home of the test's own,
# through the Claude stand-in.
export DC_CLAUDE_HOME="$T/chome" DC_CLAUDE_CLI="$HERE/testdata/claude"
PJOB="$DC_CLAUDE_HOME/jobs/""77aa77aa"
# pjob <state>: a Claude Code job named for the worker's session, in <state>.
pjob() {
    mkdir -p "$PJOB"
    printf '{"state":"%s","name":"plugin_api-''1a2b3c4d","sessionId":"77aa77aa-''0000-4000-8000-000000000000"}\n' "$1" >"$PJOB/state.json"
}
# stopped <label> <reason>: the seal exits 2, saying why, nothing sealed.
stopped() {
    rm -f "$ST/ctx/teardown_verdict"
    TOK=$(seal_in_ws); RC=$?
    eq  "$1: exit 2" 2 "$RC"
    eq  "$1: prints no token" "" "$TOK"
    has "$1: says why" "$(cat "$T/seal.err")" "$2"
    [ -e "$ST/ctx/teardown_verdict" ] && bad "$1: nothing is sealed" "$(cat "$ST/ctx/teardown_verdict")" \
        || ok "$1: nothing is sealed"
}
printf 'file' >"$ST/niwa-mode"
# Live: the listing row paired with the topic names the instance inventoried.
jq -nc --arg p "$I2" '[{name: "x+plugin_api-''1a2b3c4d", path: $p, session_name: "plugin_api-''1a2b3c4d"}]' >"$ST/niwa.json"
rm -f "$ST/ctx/teardown_verdict"
TOK=$(seal_in_ws); RC=$?
eq  "live: the seal inventories the listed instance" "0|durable|instance $I2" \
    "$RC|$(sed -n 1p "$ST/ctx/teardown_verdict" 2>/dev/null)|$(sed -n 2p "$ST/ctx/teardown_verdict" 2>/dev/null)"
# Unknown: two rows for the topic.
printf '[{"name":"a+plugin_api-''1a2b3c4d","session_name":"plugin_api-''1a2b3c4d"},{"name":"b+plugin_api-''5e6f7a8b","session_name":"plugin_api-''5e6f7a8b"}]\n' >"$ST/niwa.json"
stopped "unknown (two rows for the topic)" "unknown (ambiguous)"
printf '[]\n' >"$ST/niwa.json"
# Gone, but the instance directory is still on disk.
mkdir -p "$WS/x+plugin_api-""1a2b3c4d"
stopped "gone, but the instance directory is on disk" "its instance directory $WS/x+plugin_api-""1a2b3c4d is still on disk"
rm -r "$WS/x+plugin_api-""1a2b3c4d"
# Gone, but a paired job is unfinished.
pjob working
stopped "gone, but a paired job is unfinished" "a Claude Code job of its worker is still running"
# Gone, a paired job reads done, but the agents read that would show its pid
# fails.
pjob done
export CLAUDE_AGENTS_MODE=fail
stopped "gone, but the agents read fails with a paired job" "its worker's Claude Code jobs could not be read"
unset CLAUDE_AGENTS_MODE
# Gone, off the disk, every paired job finished: absent.
rm -f "$ST/ctx/teardown_verdict"
TOK=$(seal_in_ws); RC=$?
eq  "gone, off the disk, every paired job finished: absent is sealed" "0|absent|instance -|topic plugin-api" \
    "$RC|$(tr '\n' '|' <"$ST/ctx/teardown_verdict" 2>/dev/null | sed 's/|$//')"
rm -rf "$DC_CLAUDE_HOME"
unset DC_CLAUDE_HOME DC_CLAUDE_CLI
printf 'empty' >"$ST/niwa-mode"

# The gate: absent is 2 without --absent-route (a template compiled before
# the route), and with it 5 after removed, 6 after stopped, 2 otherwise.
seal_in_ws >"$ST/capture"
gate() { bash "$V" gate --session coord "$@" >/dev/null 2>&1; echo $?; }
rm -f "$ST/teardown-ev"
printf '{"teardown":"removed","handoff":"https://github.com/acme/widgets/pull/1#issuecomment-2"}' >"$ST/teardown-ev"
eq  "verdict gate: absent without --absent-route is 2, even after removed" 2 "$(gate)"
eq  "verdict gate --absent-route: absent after removed is 5" 5 "$(gate --absent-route)"
printf '{"teardown":"stopped","handoff":"https://github.com/acme/widgets/pull/1#issuecomment-2"}' >"$ST/teardown-ev"
eq  "verdict gate --absent-route: absent after stopped is 6" 6 "$(gate --absent-route)"
eq  "verdict gate: absent after stopped without the flag is 2" 2 "$(gate)"
printf '{"teardown":"kept"}' >"$ST/teardown-ev"
eq  "verdict gate --absent-route: absent after any other word is 2" 2 "$(gate --absent-route)"
rm -f "$ST/teardown-ev"
eq  "verdict gate --absent-route: absent with no teardown evidence is 2" 2 "$(gate --absent-route)"
printf '{"teardown":"removed"}' >"$ST/teardown-ev"
printf 'another-worker' >"$ST/ctx/teardown_topic"
eq  "verdict gate --absent-route: an absent verdict for another topic is still 3" 3 "$(gate --absent-route)"
printf 'plugin-api' >"$ST/ctx/teardown_topic"
bash "$S" --seal --session coord --instance "$I2" >"$ST/capture" 2>/dev/null
eq  "verdict gate --absent-route: durable is still 0" 0 "$(gate --absent-route)"
bash "$V" read --session coord --absent-route >/dev/null 2>&1
eq  "verdict read: --absent-route is the gate's alone" 2 "$?"

# read: an absent verdict stands only beside the handoff's sealed `removed
# yes`. A plugin tree whose handoff reader is a stand-in printing what the
# case put in $ST/handoff (exit 1 when there is none).
VP="$T/vplug"
mkdir -p "$VP"
cp "$V" "$HERE/dispatch-common.sh" "$VP/"
printf '#!/usr/bin/env bash\n[ "$1" = read ] || exit 64\n[ -f "$ST/handoff" ] || exit 1\ncat "$ST/handoff"\n' >"$VP/teardown-handoff.sh"
chmod +x "$VP"/*.sh
seal_in_ws >"$ST/capture"
rm -f "$ST/handoff"
bash "$VP/teardown-verdict.sh" read --session coord >"$T/read.out" 2>/dev/null
eq  "verdict read: absent with no handoff verdict is 5" 5 "$?"
eq  "verdict read: and prints nothing" "" "$(cat "$T/read.out")"
printf 'topic plugin-api\ninstance - /ws/x+plugin_api-%s\njob -\nkeyseal keyseal:9:%064d\n' 1a2b3c4d 0 >"$ST/handoff"
bash "$VP/teardown-verdict.sh" read --session coord >/dev/null 2>&1
eq  "verdict read: absent beside a handoff verdict that doesn't say removed yes is 5" 5 "$?"
printf 'removed yes\ntopic plugin-api\ninstance - /ws/x+plugin_api-%s\njob -\nkeyseal keyseal:9:%064d\n' 1a2b3c4d 0 >"$ST/handoff"
READ=$(bash "$VP/teardown-verdict.sh" read --session coord 2>/dev/null); RC=$?
eq  "verdict read: absent beside a removed handoff verdict is admitted" 0 "$RC"
has "verdict read: and printed" "$READ" "absent"
printf 'directed_transition teardown -> destroy\n' >"$ST/directed"
bash "$VP/teardown-verdict.sh" read --session coord >/dev/null 2>&1
eq  "verdict read: a directed transition still refuses an absent verdict" 4 "$?"
rm -f "$ST/directed" "$ST/handoff"
bash "$V" read --session coord >/dev/null 2>&1
eq  "verdict read: the shipped handoff reader, with no handoff sealed, leaves absent at 5" 5 "$?"

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
