#!/usr/bin/env bash
# record-changed-paths_test.sh -- the changed-paths record, and the one place
# /work-on asks for the issue's type
# Part of the work-on skill
#
# `analysis` records `impl_base` once, a finished implementation goes through
# the mechanical `changed_paths_record` state, and the issue's type is asked
# exactly once, at the single-field `issue_type_routing` state. This suite pins
# both halves of that.
#
#   script cases -- record-changed-paths.sh against git fixtures, writing
#     through a koto stand-in on PATH that stores each key as a file. They need
#     no engine, so they also run on the macOS bash 3.2 floor leg, where koto is
#     absent.
#
#   engine cases -- the shipped work-on.md driven through real koto sessions:
#     the gate-free pass through changed_paths_record, each issue-type route
#     with and without commits, the commit check at scrutiny, the override and
#     blocked exits when the record can't be written, and a full plan-backed run
#     that must ask for issue_type exactly once. Skipped with a note when koto
#     is absent, the way the other engine-backed suites skip.
#
# Every run isolates HOME and builds its own git fixtures under a temp
# directory.
#
# Usage: record-changed-paths_test.sh
#
# Exit codes:
#   0 -- all cases pass (engine cases may have been skipped without koto)
#   1 -- one or more cases failed

set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
# verification's launcher is a koto background action: one tick starts it and
# a later one reads it. The cases here ask where a tick leads, so koto next
# settles a running action before it answers (the guard's header).
ktg_settle_background

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
SCRIPT="$SCRIPT_DIR/record-changed-paths.sh"
TEMPLATE="$SCRIPT_DIR/../koto-templates/work-on.md"
PLUGIN_ROOT=$(cd "$SCRIPT_DIR/../../.." && pwd)
# Round files name their runs (panel-scope.sh --record refuses one that doesn't).
. "$PLUGIN_ROOT/scripts/lib/panel-round-testlib.sh"

PASS_COUNT=0
FAIL_COUNT=0

RED='\033[0;31m'
GREEN='\033[0;32m'
NC='\033[0m'

pass() { echo -e "${GREEN}PASS${NC}: $*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo -e "${RED}FAIL${NC}: $*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

command -v git >/dev/null 2>&1 || suite_skip "git not on PATH -- no case ran"
[ -x "$SCRIPT" ] || { echo "FAIL: $SCRIPT is missing or not executable" >&2; exit 1; }

WORKDIR=$(mktemp -d) || exit 1
cleanup() { [ -n "${WORKDIR:-}" ] && rm -rf "$WORKDIR"; return 0; }
ktg_on_exit cleanup

export HOME="$WORKDIR/home"
# The verification runner keeps its results under the state directory.
export XDG_STATE_HOME="$WORKDIR/state"
mkdir -p "$HOME"
export GIT_CONFIG_NOSYSTEM=1
git config --global user.email t@example.com
git config --global user.name t
git config --global init.defaultBranch main
git config --global advice.detachedHead false

# --- the koto stand-in ---------------------------------------------------------
#
# `koto context add|get|exists|remove <session> <key>` against
# $SHIM_STORE/<session>/<key>. `get` and `exists` exit 1 for an absent key, as
# koto does. A session named `fail-*`
# refuses writes, which is how exit 66 is reached. `owed-*` refuses them the way
# tsukumogami/koto#1199 shows: exit 3, `push_owed` and `applied: true`, with
# nothing written. `kept-*` answers the same but did write or remove.
# `unread-*` refuses to read a key that is there, and to write one.

SHIM_BIN="$WORKDIR/shim-bin"
SHIM_STORE="$WORKDIR/shim-store"
mkdir -p "$SHIM_BIN" "$SHIM_STORE"
cat > "$SHIM_BIN/koto" <<'SHIM'
#!/usr/bin/env bash
[ "$1" = context ] || { echo "koto shim: unsupported: $*" >&2; exit 2; }
OWED='{"applied":true,"code":"push_owed","state":"changed_paths_record"}'
f="$SHIM_STORE/$3/$4"
case "$2" in
    add)
        case "$3" in
            fail-*|unread-*) echo "koto shim: refusing session $3" >&2; exit 9 ;;
            owed-*) echo "$OWED"; echo "koto shim: nothing was written" >&2; exit 3 ;;
        esac
        mkdir -p "$SHIM_STORE/$3"
        cat > "$f"
        case "$3" in kept-*) echo "$OWED"; exit 3 ;; esac
        ;;
    get)
        case "$3" in unread-*) echo "koto shim: the store can't be read" >&2; exit 3 ;; esac
        [ -f "$f" ] || { echo "koto shim: no key $4" >&2; exit 1; }
        cat "$f"
        ;;
    exists) [ -f "$f" ] ;;
    remove)
        case "$3" in owed-*) echo "$OWED"; echo "koto shim: nothing was written" >&2; exit 3 ;; esac
        rm -f "$f"
        case "$3" in kept-*) echo "$OWED"; exit 3 ;; esac
        ;;
    *) echo "koto shim: unsupported: $*" >&2; exit 2 ;;
esac
SHIM
chmod +x "$SHIM_BIN/koto"
export SHIM_STORE

# --- fixtures -----------------------------------------------------------------
#
# fixture <name>: a bare origin with a seeded main (README.md, src/a.go), and a
# `repo` clone on branch impl/<name>. origin/HEAD is set by the clone.
# local_fixture <name>: a repository with no remote at all, main plus impl/<name>.

FX=""
# fixture <name> [with-map]: with-map commits a verification map on main whose
# only command is `true`, for a run that has to pass `verification`.
fixture() {
    FX="$WORKDIR/fx-$1"
    mkdir -p "$FX"
    (
        cd "$FX" || exit 1
        git init -q --bare origin.git
        git clone -q origin.git seed 2>/dev/null
        cd seed || exit 1
        mkdir -p src
        printf 'readme\n' > README.md
        printf 'a1\na2\na3\na4\na5\na6\na7\na8\n' > src/a.go
        if [ "${2:-}" = with-map ]; then
            mkdir -p .claude/shirabe-extensions
            printf '%s\n' '{"schema": "shirabe-verification-map/v1", "commands": {"ok": {"run": ["true"]}}, "entries": [], "default": ["ok"]}' \
                > .claude/shirabe-extensions/verification-map.json
        fi
        git add -A && git commit -q -m init && git push -q origin main
        cd .. && git clone -q origin.git repo 2>/dev/null
        cd repo && git checkout -q -b "impl/$1"
    ) >/dev/null 2>&1
}

local_fixture() {
    FX="$WORKDIR/fx-$1"
    mkdir -p "$FX/repo"
    (
        cd "$FX/repo" || exit 1
        git init -q -b main .
        printf 'readme\n' > README.md
        git add -A && git commit -q -m init
        git checkout -q -b "impl/$1"
    ) >/dev/null 2>&1
}

# commit_file <path> [content]: writes and commits one file in the run's repo.
commit_file() {
    (cd "$FX/repo" && mkdir -p "$(dirname "$1")" && printf '%s\n' "${2:-x}" > "$1" \
        && git add -A && git commit -q -m "feat: $1") >/dev/null 2>&1
}

RC=0
OUT=""
PATHS=""
# run <mode> <session>: runs the script in the fixture through the shim.
run() {
    OUT=$(cd "$FX/repo" && PATH="$SHIM_BIN:$PATH" "$SCRIPT" "$@" 2>"$WORKDIR/stderr")
    RC=$?
    PATHS=$(cat "$SHIM_STORE/${2:-none}/changed_paths.txt" 2>/dev/null)
}

stored() { cat "$SHIM_STORE/$1/$2" 2>/dev/null; }
head_sha() { (cd "$FX/repo" && git rev-parse "${1:-HEAD}"); }
path_lines() { printf '%s\n' "$PATHS" | sed '1,2d'; }

# --- impl_base is recorded once -------------------------------------------------

fixture base-fixed
run --base s-base
first=$(head_sha)
if [ "$RC" -eq 0 ] && [ "$(stored s-base impl_base)" = "$first" ]; then
    pass "--base writes impl_base as git rev-parse HEAD"
else
    fail "--base: rc $RC, impl_base [$(stored s-base impl_base)], HEAD $first"
fi
if [ -z "$OUT" ]; then
    pass "a successful --base writes nothing to stdout"
else
    fail "--base stdout should be empty, got [$OUT]"
fi
commit_file src/new.go
run --base s-base
if [ "$RC" -eq 0 ] && [ "$(stored s-base impl_base)" = "$first" ] && [ "$(head_sha)" != "$first" ]; then
    pass "a second --base after a new commit leaves the stored impl_base unchanged"
else
    fail "re-entry moved impl_base: rc $RC, stored [$(stored s-base impl_base)], first $first"
fi
run --write s-base
if [ "$RC" -eq 0 ] && [ "$(printf '%s\n' "$PATHS" | sed -n 1p)" = "base: $first" ] \
    && [ "$(printf '%s\n' "$PATHS" | sed -n 2p)" = "commits: 1" ] \
    && [ "$(path_lines)" = "$(printf 'A\tsrc/new.go')" ]; then
    pass "--write diffs from impl_base: base line, commits line, one name-status line"
else
    fail "--write after impl_base: rc $RC, paths [$PATHS]"
fi
if [ -z "$OUT" ]; then
    pass "a successful --write writes nothing to stdout"
else
    fail "--write stdout should be empty, got [$OUT]"
fi

# --- a shared branch: siblings' earlier commits stay out -------------------------

fixture shared
commit_file sibling/one.md "sibling one"
commit_file sibling/two.md "sibling two"
run --base s-shared
commit_file mine/work.go
run --write s-shared
if [ "$RC" -eq 0 ] && [ "$(path_lines)" = "$(printf 'A\tmine/work.go')" ] \
    && [ "$(printf '%s\n' "$PATHS" | sed -n 2p)" = "commits: 1" ]; then
    pass "SHARED_BRANCH: sibling commits made before --base do not appear"
else
    fail "SHARED_BRANCH: rc $RC, paths [$PATHS]"
fi
case "$PATHS" in
    *sibling*) fail "SHARED_BRANCH: a sibling path leaked into changed_paths.txt" ;;
    *) pass "SHARED_BRANCH: no sibling path anywhere in the record" ;;
esac

# --- work committed before analysis: the base is the merge-base -------------------
#
# A run that reaches analysis on a branch whose code is already committed ahead
# of the default branch (a continuation, or a branch with an open pull request)
# reviews that code too. The template passes SHARED_BRANCH, empty off a shared
# branch, so --base takes the merge-base with origin's default branch rather
# than HEAD, the code commit itself.

fixture late
commit_file src/early.go
run --base s-late --shared-branch ""
late_main=$(head_sha origin/main)
if [ "$RC" -eq 0 ] && [ "$(stored s-late impl_base)" = "$late_main" ]; then
    pass "--base on a branch with work committed before analysis records the merge-base with main"
else
    fail "impl_base would be that commit rather than the merge-base with main: rc $RC, impl_base [$(stored s-late impl_base)], merge-base $late_main, HEAD $(head_sha)"
fi
run --write s-late
if [ "$RC" -eq 0 ] && [ "$(printf '%s\n' "$PATHS" | sed -n 2p)" = "commits: 1" ] \
    && [ "$(path_lines)" = "$(printf 'A\tsrc/early.go')" ]; then
    pass "work committed before analysis is in changed_paths.txt"
else
    fail "work committed before analysis is missing from the record: rc $RC, paths [$PATHS]"
fi

# Every other case keeps HEAD.
fixture late-none
run --base s-late-none --shared-branch ""
if [ "$RC" -eq 0 ] && [ "$(stored s-late-none impl_base)" = "$(head_sha)" ]; then
    pass "--base with no commits ahead of main records HEAD, which is the merge-base"
else
    fail "--base with no commits ahead: rc $RC, impl_base [$(stored s-late-none impl_base)], HEAD $(head_sha)"
fi

fixture late-shared
commit_file sibling/one.md "sibling one"
run --base s-late-shared --shared-branch impl/late-shared
if [ "$RC" -eq 0 ] && [ "$(stored s-late-shared impl_base)" = "$(head_sha)" ]; then
    pass "--base --shared-branch <branch> with commits ahead records HEAD, keeping siblings out"
else
    fail "--base on a shared branch: rc $RC, impl_base [$(stored s-late-shared impl_base)], HEAD $(head_sha)"
fi

fixture late-round
commit_file src/child.go
mkdir -p "$SHIM_STORE/s-late-round"
printf '{}\n' > "$SHIM_STORE/s-late-round/fix_round.json"
run --base s-late-round --shared-branch ""
if [ "$RC" -eq 0 ] && [ "$(stored s-late-round impl_base)" = "$(head_sha)" ]; then
    pass "--base in a fix round (fix_round.json present) records HEAD, so the round reviews only its fix"
else
    fail "--base in a fix round: rc $RC, impl_base [$(stored s-late-round impl_base)], HEAD $(head_sha)"
fi

fixture late-noflag
commit_file src/early.go
run --base s-late-noflag
if [ "$RC" -eq 0 ] && [ "$(stored s-late-noflag impl_base)" = "$(head_sha)" ]; then
    pass "--base with no --shared-branch flag records HEAD, as before"
else
    fail "--base with no flag: rc $RC, impl_base [$(stored s-late-noflag impl_base)], HEAD $(head_sha)"
fi

local_fixture late-local
commit_file src/early.go
run --base s-late-local --shared-branch ""
if [ "$RC" -eq 0 ] && [ "$(stored s-late-local impl_base)" = "$(head_sha)" ]; then
    pass "--base with no origin default-branch ref records HEAD, never a local branch's merge-base"
else
    fail "--base with no origin: rc $RC, impl_base [$(stored s-late-local impl_base)], HEAD $(head_sha)"
fi

fixture late-usage
run --base s-late-usage --shared-branch
if [ "$RC" -eq 67 ] && [ ! -e "$SHIM_STORE/s-late-usage/impl_base" ]; then
    pass "--base --shared-branch with no value exits 67 and records nothing"
else
    fail "--shared-branch with no value: rc $RC, impl_base [$(stored s-late-usage impl_base)]"
fi
run --base s-late-usage --bogus
if [ "$RC" -eq 67 ] && [ ! -e "$SHIM_STORE/s-late-usage/impl_base" ]; then
    pass "--base with an unknown argument exits 67 and records nothing"
else
    fail "--base with an unknown argument: rc $RC, impl_base [$(stored s-late-usage impl_base)]"
fi

# --- a merge of the default branch after impl_base -------------------------------

# origin/main gains a koto-templates file after the fork, and the run merges it
# between two of its own commits. What the merge brought in is not the run's.
fixture merged-main
commit_file sibling/one.md "sibling one"
run --base s-merged
ibase=$(head_sha)
commit_file mine/before.go
(cd "$FX/seed" && mkdir -p skills/x/koto-templates && seq 1 500 > skills/x/koto-templates/x.md \
    && git add -A && git commit -q -m up && git push -q origin main) >/dev/null 2>&1
(cd "$FX/repo" && git fetch -q origin && git merge -q --no-edit origin/main) >/dev/null 2>&1
commit_file mine/after.go
run --write s-merged
if [ "$RC" -eq 0 ] && [ "$(path_lines)" = "$(printf 'A\tmine/after.go\nA\tmine/before.go')" ] \
    && [ "$(printf '%s\n' "$PATHS" | sed -n 2p)" = "commits: 3" ]; then
    pass "a merge of main after impl_base: only the run's own paths and commits are listed"
else
    fail "a merge of main after impl_base counts as the step's own change: rc $RC, paths [$PATHS]"
fi
base_line=$(printf '%s\n' "$PATHS" | sed -n 1p)
if (cd "$FX/repo" && git merge-base --is-ancestor "$ibase" "${base_line#base: }" \
    && git merge-base --is-ancestor origin/main "${base_line#base: }"); then
    pass "a merge of main after impl_base: the base holds both impl_base and the merged-in main"
else
    fail "a merge of main after impl_base: base is [$base_line], impl_base $ibase"
fi

# The same merge, then origin/main is replaced by a commit that shares no
# history with HEAD: the default branch falls back to local main, which holds
# the merged-in commit, and the merge is still folded (#1715).
fixture merged-orphan-origin
commit_file sibling/one.md "sibling one"
run --base s-orphan
commit_file mine/before.go
(cd "$FX/seed" && mkdir -p skills/x/koto-templates && seq 1 500 > skills/x/koto-templates/x.md \
    && git add -A && git commit -q -m up && git push -q origin main) >/dev/null 2>&1
(cd "$FX/repo" && git fetch -q origin && git merge -q --no-edit origin/main \
    && git branch -f main origin/main \
    && git update-ref refs/remotes/origin/main \
        "$(git commit-tree -m orphan "$(git hash-object -t tree -w /dev/null)")") >/dev/null 2>&1
commit_file mine/after.go
run --write s-orphan
if [ "$RC" -eq 0 ] && [ "$(path_lines)" = "$(printf 'A\tmine/after.go\nA\tmine/before.go')" ]; then
    pass "an origin/main with no shared history: local main's merge is folded, only the run's paths listed"
else
    fail "an origin/main with no shared history: rc $RC, paths [$PATHS]"
fi

# origin/main moves but is never merged: the base is impl_base, as before.
fixture main-unmerged
run --base s-unmerged
ibase=$(head_sha)
(cd "$FX/seed" && printf 'up\n' > upstream.md && git add -A && git commit -q -m up \
    && git push -q origin main) >/dev/null 2>&1
(cd "$FX/repo" && git fetch -q origin) >/dev/null 2>&1
commit_file mine/work.go
run --write s-unmerged
if [ "$RC" -eq 0 ] && [ "$(printf '%s\n' "$PATHS" | sed -n 1p)" = "base: $ibase" ] \
    && [ "$(path_lines)" = "$(printf 'A\tmine/work.go')" ]; then
    pass "main moved but never merged: the base is impl_base itself"
else
    fail "main moved but never merged: rc $RC, impl_base $ibase, paths [$PATHS]"
fi

# --- impl_base unset: merge-base with origin's default branch -------------------

fixture mergebase
fork=$(head_sha)
commit_file src/b.go
# origin/main moves after the fork; its change must not appear.
(cd "$FX/seed" && printf 'up\n' > upstream.md && git add -A && git commit -q -m up \
    && git push -q origin main) >/dev/null 2>&1
(cd "$FX/repo" && git fetch -q origin) >/dev/null 2>&1
run --write s-mb
if [ "$RC" -eq 0 ] && [ "$(printf '%s\n' "$PATHS" | sed -n 1p)" = "base: $fork" ] \
    && [ "$(path_lines)" = "$(printf 'A\tsrc/b.go')" ]; then
    pass "impl_base unset: the base is merge-base HEAD origin/<default>, upstream changes excluded"
else
    fail "merge-base fallback: rc $RC, fork $fork, paths [$PATHS]"
fi

fixture no-origin-head
fork=$(head_sha)
(cd "$FX/repo" && git remote set-head origin -d) >/dev/null 2>&1
commit_file src/c.go
run --write s-noh
if [ "$RC" -eq 0 ] && [ "$(printf '%s\n' "$PATHS" | sed -n 1p)" = "base: $fork" ]; then
    pass "impl_base unset, origin/HEAD unset: origin/main is taken as origin's default"
else
    fail "origin/main fallback: rc $RC, paths [$PATHS]"
fi

local_fixture local-main
fork=$(head_sha)
commit_file src/d.go
run --write s-local
if [ "$RC" -eq 0 ] && [ "$(printf '%s\n' "$PATHS" | sed -n 1p)" = "base: $fork" ] \
    && [ "$(path_lines)" = "$(printf 'A\tsrc/d.go')" ]; then
    pass "no origin default resolves: the base falls back to merge-base HEAD main"
else
    fail "local main fallback: rc $RC, paths [$PATHS]"
fi

# --- renames -------------------------------------------------------------------

fixture rename
run --base s-ren
(cd "$FX/repo" && git mv src/a.go src/renamed.go && git commit -q -m "refactor: rename") >/dev/null 2>&1
run --write s-ren
lines=$(path_lines)
if [ "$RC" -eq 0 ] && [ "$(printf '%s\n' "$lines" | wc -l | tr -d ' ')" = 1 ] \
    && grep -qE "^R[0-9]*	src/a.go	src/renamed.go$" <<<"$lines"; then
    pass "a rename is one R line naming both paths, not a delete plus an add"
else
    fail "rename: rc $RC, lines [$lines]"
fi

# --- the caps ------------------------------------------------------------------

# many_files <n> <prefix>: one commit adding n files named <prefix><i>.
many_files() {
    (cd "$FX/repo" && mkdir -p m && i=1 && while [ "$i" -le "$1" ]; do
        : > "m/$2$i"; i=$((i + 1)); done && git add -A && git commit -q -m "feat: many") >/dev/null 2>&1
}

fixture cap-lines
run --base s-cl
many_files 250 f
run --write s-cl
nlines=$(path_lines | grep -c '^A	')
last=$(printf '%s\n' "$PATHS" | tail -1)
if [ "$RC" -eq 0 ] && [ "$nlines" = 200 ] && [ "$last" = "... 50 more paths" ]; then
    pass "250 paths: 200 path lines, then '... 50 more paths'"
else
    fail "line cap: rc $RC, $nlines path lines, last [$last]"
fi

fixture cap-exact
run --base s-ce
many_files 200 f
run --write s-ce
if [ "$RC" -eq 0 ] && [ "$(path_lines | grep -c '^A	')" = 200 ] \
    && ! grep -q 'more paths' <<<"$PATHS"; then
    pass "exactly 200 paths: all kept, no trailer"
else
    fail "200 paths: rc $RC, last [$(printf '%s\n' "$PATHS" | tail -1)]"
fi

fixture cap-bytes
run --base s-cb
LONG=$(printf 'long-name-%080d-' 0)
many_files 150 "$LONG"
run --write s-cb
bytes=$(printf '%s\n' "$PATHS" | wc -c | tr -d ' ')
kept=$(path_lines | grep -c '^A	')
last=$(printf '%s\n' "$PATHS" | tail -1)
if [ "$RC" -eq 0 ] && [ "$bytes" -le 8192 ] && [ "$kept" -lt 150 ] && [ "$kept" -gt 0 ] \
    && [ "$last" = "... $((150 - kept)) more paths" ]; then
    pass "150 long paths: cut by the 8192-byte cap ($bytes bytes, $kept kept), '... $((150 - kept)) more paths'"
else
    fail "byte cap: rc $RC, $bytes bytes, $kept kept, last [$last]"
fi
# Nothing classifies: every line is a header, a name-status line, or the trailer.
stray=$(printf '%s\n' "$PATHS" | grep -vE '^(base: [0-9a-f]{40}|commits: [0-9]+|[ACDMRTUX][0-9]*	.+|\.\.\. [0-9]+ more paths)$')
if [ -z "$stray" ]; then
    pass "the record holds only base, commits, name-status lines and the trailer -- no classification"
else
    fail "unexpected lines in changed_paths.txt: [$stray]"
fi

# --- exit codes ----------------------------------------------------------------

fixture exits
run
if [ "$RC" -eq 67 ]; then pass "no arguments: exit 67"; else fail "no arguments: rc $RC"; fi
run --write
if [ "$RC" -eq 67 ] && [ ! -e "$SHIM_STORE/none/changed_paths.txt" ]; then
    pass "--write with no session: exit 67, nothing written"
else
    fail "--write with no session: rc $RC"
fi
run --classify s-x
if [ "$RC" -eq 67 ] && [ ! -e "$SHIM_STORE/s-x/changed_paths.txt" ]; then
    pass "an unrecognised mode: exit 67, nothing written"
else
    fail "unrecognised mode: rc $RC"
fi
run --base
if [ "$RC" -eq 67 ]; then pass "--base with no session: exit 67"; else fail "--base with no session: rc $RC"; fi

# No base resolves: no impl_base, no remote, no local main.
FX="$WORKDIR/fx-orphan"
mkdir -p "$FX/repo"
(cd "$FX/repo" && git init -q -b trunk . && : > x && git add x && git commit -q -m init) >/dev/null 2>&1
run --write s-orphan
if [ "$RC" -eq 64 ] && [ ! -e "$SHIM_STORE/s-orphan/changed_paths.txt" ]; then
    pass "no base resolves: exit 64, no changed_paths.txt"
else
    fail "no base: rc $RC, paths [$PATHS]"
fi
# A record left by an earlier lap is removed, so the gate cannot pass on it.
mkdir -p "$SHIM_STORE/s-stale"
printf 'base: stale\n' > "$SHIM_STORE/s-stale/changed_paths.txt"
run --write s-stale
if [ "$RC" -eq 64 ] && [ ! -e "$SHIM_STORE/s-stale/changed_paths.txt" ]; then
    pass "exit 64 removes a changed_paths.txt from an earlier lap"
else
    fail "stale record: rc $RC, file present: $([ -e "$SHIM_STORE/s-stale/changed_paths.txt" ] && echo yes || echo no)"
fi
# When that remove fails, the script says the old record is still there and
# --check refuses it; koto's `applied` decides neither.
mkdir -p "$SHIM_STORE/owed-stale" "$SHIM_STORE/kept-stale"
printf 'base: stale\n' > "$SHIM_STORE/owed-stale/changed_paths.txt"
run --write owed-stale
if [ "$RC" -eq 64 ] && grep -q 'changed_paths.txt.* is still there' "$WORKDIR/stderr"; then
    pass "no base and a failed remove: exit 64, and stderr names the record left behind"
else
    fail "failed remove: the script doesn't say that the old record is still there: rc $RC, stderr [$(cat "$WORKDIR/stderr")]"
fi
run --check owed-stale
if [ "$RC" -eq 1 ]; then pass "--check refuses the old record when no base resolves"; else fail "--check on the old record: rc $RC"; fi
printf 'base: stale\n' > "$SHIM_STORE/kept-stale/changed_paths.txt"
run --write kept-stale
if [ "$RC" -eq 64 ] && ! grep -q 'still there' "$WORKDIR/stderr"; then
    pass "a remove that landed but exited 3: exit 64, no old record claimed"
else
    fail "landed remove: rc $RC, stderr [$(cat "$WORKDIR/stderr")]"
fi
FX="$WORKDIR/fx-notgit"
mkdir -p "$FX/repo"
run --base s-notgit
if [ "$RC" -eq 64 ] && [ ! -e "$SHIM_STORE/s-notgit/impl_base" ]; then
    pass "--base outside a git repository: exit 64, nothing written"
else
    fail "--base outside git: rc $RC"
fi
run --write s-notgit
if [ "$RC" -eq 64 ] && [ ! -e "$SHIM_STORE/s-notgit/changed_paths.txt" ]; then
    pass "--write outside a git repository: exit 64, no changed_paths.txt"
else
    fail "--write outside git: rc $RC"
fi

fixture write-fails
commit_file src/e.go
run --write fail-session
if [ "$RC" -eq 66 ]; then
    pass "a failed koto context add: exit 66"
else
    fail "context add failure: rc $RC"
fi
if ! grep -q 'still there' "$WORKDIR/stderr"; then
    pass "a failed add with no earlier record claims none"
else
    fail "failed add, no earlier record: stderr [$(cat "$WORKDIR/stderr")]"
fi
run --check fail-session
if [ "$RC" -eq 1 ]; then pass "--check with no record: exit 1"; else fail "--check with no record: rc $RC"; fi
# The same over an earlier lap's record, refused outright and as push_owed.
for s in fail-stale owed-add; do
    mkdir -p "$SHIM_STORE/$s"
    printf 'base: stale\n' > "$SHIM_STORE/$s/changed_paths.txt"
    run --write "$s"
    if [ "$RC" -eq 66 ] && grep -q 'changed_paths.txt.* is still there' "$WORKDIR/stderr"; then
        pass "$s: a failed add over an old record: exit 66, saying it is still there"
    else
        fail "$s: rc $RC, stderr [$(cat "$WORKDIR/stderr")]"
    fi
    run --check "$s"
    if [ "$RC" -eq 1 ]; then pass "$s: --check refuses the old record"; else fail "$s: --check rc $RC"; fi
done
# An add that landed though koto exited 3 is there, so --check passes on it.
run --write kept-add
if [ "$RC" -eq 66 ] && ! grep -q 'still there' "$WORKDIR/stderr"; then
    pass "an add that landed but exited 3: exit 66, no old record claimed"
else
    fail "landed add: rc $RC, stderr [$(cat "$WORKDIR/stderr")]"
fi
run --check kept-add
if [ "$RC" -eq 0 ]; then pass "--check passes on the record read back"; else fail "--check on the landed record: rc $RC"; fi
commit_file src/later.go
run --check kept-add
if [ "$RC" -eq 1 ]; then pass "--check refuses the record once a later commit isn't in it"; else fail "--check after a later commit: rc $RC"; fi
# A record an earlier version of this script stored has the same form, so a run
# that was already past its write passes on it. Written here by hand, not by
# --write, to hold the form itself.
mkdir -p "$SHIM_STORE/s-older"
older_base=$(head_sha origin/main)
printf '%s\n' "$older_base" > "$SHIM_STORE/s-older/impl_base"
printf 'base: %s\ncommits: 2\nA\tsrc/e.go\nA\tsrc/later.go\n' "$older_base" > "$SHIM_STORE/s-older/changed_paths.txt"
run --check s-older
if [ "$RC" -eq 0 ]; then pass "--check passes on a record stored before --check existed"; else fail "--check on an earlier version's record: rc $RC, stderr [$(cat "$WORKDIR/stderr")]"; fi
# A read koto refuses isn't a match, and koto's reason reaches the reader.
mkdir -p "$SHIM_STORE/unread-check"
printf 'base: stale\n' > "$SHIM_STORE/unread-check/changed_paths.txt"
run --check unread-check
if [ "$RC" -eq 1 ] && grep -q "koto shim: the store can't be read" "$WORKDIR/stderr"; then
    pass "--check on a record koto can't read: exit 1, with koto's reason"
else
    fail "--check on an unreadable record: rc $RC, stderr [$(cat "$WORKDIR/stderr")]"
fi
# After a failed add, such a record is reported as there and not compared.
run --write unread-check
if [ "$RC" -eq 66 ] && grep -q "is there .* wasn't compared" "$WORKDIR/stderr" \
    && ! grep -q "it isn't this lap's record" "$WORKDIR/stderr"; then
    pass "a failed add over a record koto can't read: exit 66, claiming no comparison"
else
    fail "a failed add over an unreadable record: rc $RC, stderr [$(cat "$WORKDIR/stderr")]"
fi
run --check
if [ "$RC" -eq 67 ]; then pass "--check with no session: exit 67"; else fail "--check with no session: rc $RC"; fi

# --- engine cases ---------------------------------------------------------------

if ! command -v koto >/dev/null 2>&1 || ! command -v jq >/dev/null 2>&1; then
    echo "SKIP: koto or jq not on PATH -- the engine cases did not run"
    echo
    echo "Results: $PASS_COUNT passed, $FAIL_COUNT failed"
    [ "$FAIL_COUNT" -eq 0 ] || exit 1
    exit 0
fi

# koto validates --var values against ^[a-zA-Z0-9._/:@ \-]*$; a checkout path
# may not be inside that set, so the plugin root is reached through a clean
# symlink when it isn't.
case "$PLUGIN_ROOT" in
    *[!a-zA-Z0-9._/:@\ -]*)
        ln -s "$PLUGIN_ROOT" "$WORKDIR/plugin"
        PLUGIN_ROOT="$WORKDIR/plugin"
        ;;
esac

# A plugin root whose record-changed-paths.sh fails every --write, and is the
# real script otherwise, for the cases where the record cannot be written.
FAKE_ROOT="$WORKDIR/fake-plugin"
mkdir -p "$FAKE_ROOT/skills/work-on/scripts"
cat > "$FAKE_ROOT/skills/work-on/scripts/record-changed-paths.sh" <<STUB
#!/usr/bin/env bash
[ "\$1" = --write ] || exec "$PLUGIN_ROOT/skills/work-on/scripts/record-changed-paths.sh" "\$@"
echo "stub: refusing \$1" >&2
exit 64
STUB
chmod +x "$FAKE_ROOT/skills/work-on/scripts/record-changed-paths.sh"
# The review level's script and what it reads, reached through the fake root,
# so its rebinds keep PLUGIN_ROOT pointing there.
ln -s "$PLUGIN_ROOT/skills/work-on/scripts/review-level.sh" "$FAKE_ROOT/skills/work-on/scripts/review-level.sh"
ln -s "$PLUGIN_ROOT/skills/work-on/koto-templates" "$FAKE_ROOT/skills/work-on/koto-templates"
ln -s "$PLUGIN_ROOT/skills/work-on/references" "$FAKE_ROOT/skills/work-on/references"
# fix_determination's action and gate, and the library they source, the same way.
ln -s "$PLUGIN_ROOT/skills/work-on/scripts/fix-kind.sh" "$FAKE_ROOT/skills/work-on/scripts/fix-kind.sh"
mkdir -p "$FAKE_ROOT/scripts"
ln -s "$PLUGIN_ROOT/scripts/lib" "$FAKE_ROOT/scripts/lib"
ln -s "$PLUGIN_ROOT/scripts/fault-report" "$FAKE_ROOT/scripts/fault-report"
# implementation's gate on the local suites, its library and the lock's.
ln -s "$PLUGIN_ROOT/skills/work-on/scripts/start-suite.sh" "$FAKE_ROOT/skills/work-on/scripts/start-suite.sh"
ln -s "$PLUGIN_ROOT/skills/work-on/scripts/suite-start-lib.sh" "$FAKE_ROOT/skills/work-on/scripts/suite-start-lib.sh"
ln -s "$PLUGIN_ROOT/scripts/local-ci" "$FAKE_ROOT/scripts/local-ci"
# take_issue's action and the claim read it runs, the same way.
ln -s "$PLUGIN_ROOT/skills/work-on/scripts/issue-take.sh" "$FAKE_ROOT/skills/work-on/scripts/issue-take.sh"
ln -s "$PLUGIN_ROOT/scripts/unit-claim.sh" "$FAKE_ROOT/scripts/unit-claim.sh"
# The same action writes the test-change ledger's header first, after
# checking koto against shirabe's minimum.
ln -s "$PLUGIN_ROOT/skills/work-on/scripts/test-change.sh" "$FAKE_ROOT/skills/work-on/scripts/test-change.sh"
ln -s "$PLUGIN_ROOT/scripts/assert-koto-floor.sh" "$FAKE_ROOT/scripts/assert-koto-floor.sh"
# fix_determination reads the issue's labels with gh; the stand-in serves an
# unlabelled issue, so these runs are changes.
. "$PLUGIN_ROOT/scripts/lib/gh-issue-testlib.sh"
gh_issue_stand_in "$WORKDIR/gh-bin"

RESP=""
STATE=""
ACTION=""
TRACE="$WORKDIR/trace"
: > "$TRACE"
tick() {
    # $1 session, $2 data (optional). Every response is appended to $TRACE.
    if [ -n "${2:-}" ]; then
        RESP=$(cd "$FX/repo" && koto next "$1" --with-data "$2" --no-cleanup 2>/dev/null)
    else
        RESP=$(cd "$FX/repo" && koto next "$1" --no-cleanup 2>/dev/null)
    fi
    printf '%s\n' "$RESP" | jq -c --arg s "$1" '{session: $s, state, action, expects}' >> "$TRACE" 2>/dev/null
    STATE=$(printf '%s' "$RESP" | jq -r '.state // empty' 2>/dev/null)
    ACTION=$(printf '%s' "$RESP" | jq -r '.action // empty' 2>/dev/null)
    # verification_ready starts nothing until the go (shirabe#2485): give it,
    # so the walk enters verification as it did before the go point.
    if [ "$STATE" = verification_ready ]; then
        tick "$1" '{"verification_go":"go"}'
    fi
}

ctx() { (cd "$FX/repo" && koto context "$@") 2>/dev/null; }

# pass_round <session> <panel> <seat>...: records a clean round for every seat
# and ticks with nothing submitted. A panel's pass is its <panel>_verdict gate,
# read from the verdict ledger; there is no passed value to submit.
pass_round() {
    local s="$1" p="$2" seat
    shift 2
    for seat in "$@"; do printf '{"seat":"%s","findings":[]}\n' "$seat"; done | jq -s . > "$WORKDIR/round.json"
    panel_round_runs "$s" "$p" "$WORKDIR/round.json"
    (cd "$FX/repo" && "$PLUGIN_ROOT/skills/work-on/scripts/panel-scope.sh" --record "$p" "$s" "$WORKDIR/round.json") >/dev/null \
        || fail "$s: panel-scope.sh --record $p failed"
    tick "$s"
}

# at_verification <session>: the run took the verification path. These runs
# are VERIFICATION=auto, so the way in is verification_plan, which decides in
# the same tick and records its decision as verification_plan. The fixture
# has no verification map, no pull-request workflow and no test entry point,
# so the plan resolves none and the run goes on through
# verification_deferred rather than failing closed at done_blocked.
at_verification() {
    local res
    res=$(ctx get "$1" verification_plan | jq -r '.resolution // empty' 2>/dev/null)
    [ "$res" = none ] && [ "$STATE" != done_blocked ]
}

# prestart_verification <session>: start the runner for the session and wait
# for its result, so the tick that enters verification settles at once rather
# than on the poll gate's 15-second interval.
# The wait is bounded by wall time (VERIFY_WAIT_SECS, default 180), not by a
# count of sleeps; finalization-shape_test.sh says why (shirabe#866).
prestart_verification() {
    local rv="$PLUGIN_ROOT/skills/work-on/scripts/run-verification.sh" f end=$((SECONDS + ${VERIFY_WAIT_SECS:-180}))
    (cd "$FX/repo" && "$rv" --start --session "$1") >/dev/null 2>&1
    f=$(cd "$FX/repo" && "$rv" --locate --session "$1" 2>/dev/null | sed -n 3p)
    while [ -n "$f" ] && [ ! -f "$f" ] && [ "$SECONDS" -lt "$end" ]; do sleep 0.2; done
}

start() {
    # $1 session, $2 plugin root (optional). START_HINT sets ISSUE_TYPE, the
    # type hint (code when unset).
    (cd "$FX/repo" && koto init "$1" --template "$TEMPLATE" \
        --var ARTIFACT_PREFIX=issue_7 --var ISSUE_NUMBER=7 \
        --var ISSUE_TYPE="${START_HINT:-code}" \
        --var PLUGIN_ROOT="${2:-$PLUGIN_ROOT}" >/dev/null 2>&1)
}

# Issue-backed to analysis; the two overrides cross the states that read a
# real GitHub issue and a real baseline. staleness_check routes on its own
# gate: the fixture's origin is no GitHub repository, so the check is
# unavailable (exit 3) and the run goes on to analysis.
to_analysis() {
    start "$1" "${2:-}"
    tick "$1" '{"mode":"issue_backed","issue_number":"7"}'
    tick "$1" '{"status":"override"}'
    tick "$1" '{"status":"override"}'
}

to_implementation() {
    to_analysis "$1" "${2:-}"
    printf 'plan\n' | ctx add "$1" plan.md
    # plan_ready runs through fix_determination, whose action records the
    # bound and the kind and whose kind_route gate routes on it in the same
    # tick, to implementation.
    tick "$1" '{"plan_outcome":"plan_ready"}'
    raise_level "$1" "${2:-}"
}

# raise_level <session> [<plugin root>]: a raise to full at implementation,
# which the level check keeps; full keeps every panel on the code route. The
# script is run from the session's own plugin root, which its rebind passes as
# PLUGIN_ROOT.
raise_level() {
    (cd "$FX/repo" && "${2:-$PLUGIN_ROOT}/skills/work-on/scripts/review-level.sh" set "$1" full) >/dev/null 2>&1
}

# The routing question, reached through changed_paths_record with no evidence.
fixture e-route
to_implementation e-route
base=$(ctx get e-route impl_base)
if [ "$STATE" = implementation ] && [ "$base" = "$(head_sha)" ]; then
    pass "analysis records impl_base as HEAD on entry"
else
    fail "analysis: state [$STATE], impl_base [$base]"
fi
commit_file docs/guide.md
tick e-route '{"implementation_status":"complete","local_suites":"left_to_verification"}'
if [ "$STATE" = issue_type_routing ] && [ "$ACTION" = evidence_required ] \
    && [ "$(printf '%s' "$RESP" | jq -c '.expects.fields | keys')" = '["issue_type"]' ]; then
    pass "complete with no issue_type crosses changed_paths_record and stops at issue_type_routing asking for issue_type"
else
    fail "complete: state [$STATE], action [$ACTION], expects $(printf '%s' "$RESP" | jq -c '.expects.fields' 2>/dev/null)"
fi
if ctx exists e-route changed_paths.txt >/dev/null && ctx get e-route changed_paths.txt | grep -q '^A	docs/guide.md$'; then
    pass "changed_paths.txt is in context when the question is asked"
else
    fail "changed_paths.txt missing or wrong: [$(ctx get e-route changed_paths.txt)]"
fi
if grep '"session":"e-route"' "$TRACE" | grep -q '"state":"changed_paths_record"'; then
    fail "changed_paths_record stopped for the agent on the passing path"
else
    pass "changed_paths_record never stopped for the agent: the gate passed with no evidence"
fi
if [ "$(printf '%s' "$RESP" | jq -c '.expects.fields.issue_type.values')" = '["code","docs","task"]' ]; then
    pass "issue_type offers exactly code, docs and task"
else
    fail "issue_type values: $(printf '%s' "$RESP" | jq -c '.expects.fields.issue_type' 2>/dev/null)"
fi
tick e-route '{"issue_type":"docs"}'
if at_verification e-route; then
    pass "docs with commits reaches verification"
else
    fail "docs with commits reached [$STATE]"
fi

# A run that reaches analysis with its code already committed on the branch:
# the shipped template passes the empty SHARED_BRANCH, so impl_base is the
# merge-base with origin/main and the earlier commit is in the record.
# A task hint, so the run stops at the question: a code hint over src/early.go
# would take the code route on entry (code_route), past issue_type_routing.
fixture e-late
commit_file src/early.go
START_HINT=task to_implementation e-late
base=$(ctx get e-late impl_base | tr -d '[:space:]')
if [ "$STATE" = implementation ] && [ "$base" = "$(head_sha origin/main)" ] && [ "$base" != "$(head_sha)" ]; then
    pass "analysis records the merge-base with origin/main when code was committed before it"
else
    fail "late run: state [$STATE], impl_base [$base], origin/main $(head_sha origin/main), HEAD $(head_sha)"
fi
tick e-late '{"implementation_status":"complete","local_suites":"left_to_verification"}'
if [ "$STATE" = issue_type_routing ] && ctx get e-late changed_paths.txt | grep -q '^A	src/early.go$'; then
    pass "the commit made before analysis is in changed_paths.txt"
else
    fail "late run changed_paths.txt: state [$STATE], [$(ctx get e-late changed_paths.txt)]"
fi

# code with no commits since impl_base still reaches scrutiny; scrutiny then holds
# passed until a commit exists.
fixture e-code
to_implementation e-code
tick e-code '{"implementation_status":"complete","local_suites":"left_to_verification"}'
tick e-code '{"issue_type":"code"}'
if [ "$STATE" = scrutiny ]; then
    pass "code reaches scrutiny with no commits since impl_base"
else
    fail "code with no commits reached [$STATE]"
fi
pass_round e-code scrutiny completeness justification intent
if [ "$STATE" = scrutiny ]; then
    pass "scrutiny: a recorded clean round with no commits does not reach review"
else
    fail "scrutiny with no commits reached [$STATE]"
fi
# The seats judged no work; with a commit the tick re-plans them, and their
# round is recorded again.
commit_file src/fix.go
tick e-code
pass_round e-code scrutiny completeness justification intent
if [ "$STATE" = review ]; then
    pass "scrutiny: passed with commits reaches review"
else
    fail "scrutiny with commits reached [$STATE]"
fi

fixture e-task
to_implementation e-task
tick e-task '{"implementation_status":"complete","local_suites":"left_to_verification"}'
tick e-task '{"issue_type":"task"}'
if at_verification e-task; then
    pass "task with no commits reaches verification"
else
    fail "task with no commits reached [$STATE]"
fi

fixture e-docs-empty
to_implementation e-docs-empty
tick e-docs-empty '{"implementation_status":"complete","local_suites":"left_to_verification"}'
tick e-docs-empty '{"issue_type":"docs"}'
if [ "$STATE" = issue_type_routing ]; then
    pass "docs with no commits does not advance"
else
    fail "docs with no commits reached [$STATE]"
fi

# The record cannot be written: changed_paths_record stops, and both exits work.
fixture e-override
to_implementation e-override "$FAKE_ROOT"
tick e-override '{"implementation_status":"complete","local_suites":"left_to_verification"}'
if [ "$STATE" = changed_paths_record ] && ! ctx exists e-override changed_paths.txt >/dev/null; then
    pass "script fails, changed_paths.txt absent: changed_paths_record stops for the agent ($ACTION)"
else
    fail "failed record: state [$STATE], action [$ACTION]"
fi
tick e-override '{"paths_status":"override"}'
if [ "$STATE" = issue_type_routing ]; then
    pass "paths_status override reaches issue_type_routing"
else
    fail "override reached [$STATE]"
fi

fixture e-blocked
to_implementation e-blocked "$FAKE_ROOT"
tick e-blocked '{"implementation_status":"complete","local_suites":"left_to_verification"}'
tick e-blocked '{"paths_status":"blocked","detail":"no base"}'
if [ "$STATE" = done_blocked ]; then
    pass "paths_status blocked reaches done_blocked"
else
    fail "blocked reached [$STATE]"
fi

# An earlier lap's record that can't be removed or replaced doesn't carry the
# run on. The action's own failure stops the first tick whatever the gate says;
# the gate decides what the agent's answer to that stop does. koto is reached
# through a wrapper that refuses, as push_owed with `applied: true` and nothing
# written, the `context <verb>` named in $WORKDIR/refuse, for changed_paths.txt
# alone.
# type -P: koto is the test guard's function here, and the wrapper needs the file.
REAL_KOTO=$(type -P koto)
mkdir -p "$WORKDIR/refuse-bin"
cat > "$WORKDIR/refuse-bin/koto" <<REFUSE
#!/usr/bin/env bash
if [ "\$1" = context ] && [ "\${4:-}" = changed_paths.txt ] && [ "\$2" = "\$(cat "$WORKDIR/refuse" 2>/dev/null)" ]; then
    echo '{"applied":true,"code":"push_owed","state":"changed_paths_record"}'
    echo "nothing was written, run the command again" >&2
    exit 3
fi
exec "$REAL_KOTO" "\$@"
REFUSE
chmod +x "$WORKDIR/refuse-bin/koto"
# koto runs a state's action with the PATH recorded at init, so the wrapper is on
# PATH for the whole of these cases and refuses only once a verb is named.
PATH_BEFORE_REFUSE=$PATH
PATH="$WORKDIR/refuse-bin:$PATH"

# stale_lap <session> <hint> <verb>: a run at implementation that holds an
# earlier round's record, with <verb> refused; for remove, no base resolves.
stale_lap() {
    rm -f "$WORKDIR/refuse"
    fixture "$1"
    START_HINT="$2" to_implementation "$1"
    printf 'base: stale\ncommits: 1\nM\tsrc/earlier-round.go\n' | ctx add "$1" changed_paths.txt
    commit_file docs/this-round.md
    if [ "$3" = remove ]; then
        ctx remove "$1" impl_base >/dev/null
        (cd "$FX/repo" && git remote remove origin && git branch -D main) >/dev/null 2>&1
    fi
    printf '%s\n' "$3" > "$WORKDIR/refuse"
    tick "$1" '{"implementation_status":"complete","local_suites":"left_to_verification"}'
}
for verb in remove add; do
    stale_lap "e-stale-$verb" task "$verb"
    if [ "$STATE" = changed_paths_record ] && ctx get "e-stale-$verb" changed_paths.txt | grep -q earlier-round; then
        pass "a refused $verb over an earlier round's record: the run stops at changed_paths_record"
    else
        fail "a refused $verb: the run went on to [$STATE] on the earlier round's record"
    fi
    tick "e-stale-$verb" '{"paths_status":"override"}'
    if [ "$STATE" = issue_type_routing ]; then
        pass "a refused $verb: override still reaches issue_type_routing"
    else
        fail "a refused $verb: override reached [$STATE]"
    fi
done
# `blocked` ends the run; a gate that passed on the old key would go on instead.
for verb in remove add; do
    stale_lap "e-stale-$verb-blocked" task "$verb"
    tick "e-stale-$verb-blocked" '{"paths_status":"blocked","detail":"the write is refused"}'
    if [ "$STATE" = done_blocked ]; then
        pass "a refused $verb: blocked reaches done_blocked"
    else
        fail "a refused $verb: blocked went on to [$STATE] on the earlier round's record"
    fi
done
# With a code hint the earlier round's paths would decide the type by themselves.
stale_lap e-stale-code code add
tick e-stale-code '{"paths_status":"override"}'
if [ "$STATE" = issue_type_routing ]; then
    pass "override with a code hint asks for the type: the earlier round's paths don't answer it"
else
    fail "override with a code hint reached [$STATE] on the earlier round's record"
fi
# Once koto takes the write, a tick with nothing submitted goes on.
stale_lap e-stale-heals task add
rm -f "$WORKDIR/refuse"
tick e-stale-heals
if [ "$STATE" = issue_type_routing ] && ctx get e-stale-heals changed_paths.txt | grep -q this-round; then
    pass "the next tick replaces the record and goes on"
else
    fail "after the write works again: [$STATE], [$(ctx get e-stale-heals changed_paths.txt)]"
fi
PATH=$PATH_BEFORE_REFUSE

# A full plan-backed run on a shared branch: issue_type is asked exactly once,
# and the sibling's earlier commit stays out of the record. The plan's Type
# field is task, so the facts don't decide the type and the question is asked;
# the agent's answer overrides the hint. (A code hint over src/mine.go would
# take the code route on entry and ask nothing, which is code_route's case,
# pinned in issue-type-route_test.sh.)
fixture e-plan with-map
commit_file sibling/earlier.md "a sibling's commit"
(cd "$FX/repo" && koto init e-plan --template "$TEMPLATE" \
    --var ARTIFACT_PREFIX=issue_7 --var ISSUE_NUMBER=7 --var ISSUE_SOURCE=plan_outline \
    --var ISSUE_TYPE=task \
    --var PLAN_DOC=docs/plans/PLAN-t.md --var SHARED_BRANCH=impl/e-plan \
    --var PLUGIN_ROOT="$PLUGIN_ROOT" >/dev/null 2>&1)
tick e-plan '{"mode":"plan_backed","issue_source":"plan_outline"}'
printf 'outline\n' | ctx add e-plan context.md
tick e-plan '{"status":"completed","issue_source":"plan_outline"}'
tick e-plan '{"verdict":"proceed"}'
# With SHARED_BRANCH set, setup_plan_backed's skip_if moves the child on to
# analysis on arrival, with nothing submitted there (#1461).
if [ "$STATE" = analysis ]; then
    pass "plan-backed: SHARED_BRANCH skips setup_plan_backed on arrival"
else
    fail "plan-backed: with SHARED_BRANCH set the child stopped at $STATE instead of analysis"
fi
# On a shared branch the orchestrator made the branch; setup_plan_backed takes
# override, as its directive says.
[ "$STATE" = setup_plan_backed ] && tick e-plan '{"status":"override"}'
if [ "$STATE" = analysis ]; then
    pass "plan-backed: plan_validation proceed, then setup, reaches analysis"
else
    fail "plan-backed: expected analysis, got [$STATE]"
fi
printf 'plan\n' | ctx add e-plan plan.md
tick e-plan '{"plan_outcome":"plan_ready"}'
raise_level e-plan
commit_file src/mine.go
tick e-plan '{"implementation_status":"complete","local_suites":"left_to_verification"}'
if ctx get e-plan changed_paths.txt | grep -q sibling; then
    fail "plan-backed: a sibling's earlier commit leaked into changed_paths.txt"
else
    pass "plan-backed: the sibling's earlier commit is not in changed_paths.txt"
fi
tick e-plan '{"issue_type":"code"}'
pass_round e-plan scrutiny completeness justification intent
pass_round e-plan review architect maintainer
prestart_verification e-plan
pass_round e-plan qa tester
printf '## Changes Made\n' | ctx add e-plan summary.md
printf 'cleanup_commit: %s\ndesign_diagram: not-applicable: fixture\n' "$(head_sha)" | ctx add e-plan pre_pr.md
tick e-plan '{"finalization_status":"ready_for_pr","cleanup_done":"none_found","design_diagram":"not_applicable"}'
# finalization goes straight to pr_precheck, which reads the branch on entry
# and may advance on its own, so the arrival is read from the state log.
arrived=$(jq -s '[.[] | select(.type == "transitioned" and .payload.from == "finalization" and .payload.to == "pr_precheck")] | length' \
    "$HOME/.koto/sessions/e-plan/koto-e-plan.state.jsonl" 2>/dev/null)
if [ "$arrived" = 1 ]; then
    pass "plan-backed: the run reaches pr_precheck"
else
    fail "plan-backed: expected pr_precheck, got [$STATE] (arrivals: [$arrived])"
fi
# pr_creation and ci_monitor read GitHub; cross them to the terminal.
(cd "$FX/repo" && koto next e-plan --to done --rationale "no GitHub in this fixture" --no-cleanup >/dev/null 2>&1)
asked=$(grep '"session":"e-plan"' "$TRACE" | grep -c '"issue_type"')
if [ "$asked" = 1 ]; then
    pass "plan-backed: issue_type is requested exactly once across the run"
else
    fail "plan-backed: issue_type requested $asked times"
fi
asked_at=$(grep '"session":"e-plan"' "$TRACE" | grep '"issue_type"' | jq -r .state)
if [ "$asked_at" = issue_type_routing ]; then
    pass "plan-backed: the one request is at issue_type_routing"
else
    fail "plan-backed: issue_type requested at [$asked_at]"
fi

# The issue-backed run above asks exactly once too.
asked=$(grep '"session":"e-route"' "$TRACE" | grep -c '"issue_type"')
if [ "$asked" = 1 ]; then
    pass "issue-backed: issue_type is requested exactly once"
else
    fail "issue-backed: issue_type requested $asked times"
fi

echo
echo "Results: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ] || exit 1
exit 0
