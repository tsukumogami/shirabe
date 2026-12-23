#!/usr/bin/env bash
# session-name_test.sh -- the name of an issue-backed /work-on run.
#
# The naming and refusal cases need git and jq only: koto is a stand-in that
# holds no session. The cases about runs already open (#1387, #1842) drive the
# real koto on a small template and don't run without it.
#
# Usage: session-name_test.sh
# Exit codes: 0 all pass, 1 a failure

set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)
NAMES="$SCRIPT_DIR/session-name.sh"

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL: $*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }
eq() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1: want [$2], got [$3]"; fi; }
has() { case "$3" in *"$2"*) pass "$1" ;; *) fail "$1: want [$2] in [$3]" ;; esac; }

command -v jq >/dev/null 2>&1 || { echo "FAIL: jq is required" >&2; exit 1; }

WORK=$(mktemp -d "${TMPDIR:-/tmp}/session-name-test.XXXXXX") || exit 1
WORK=$(cd -P "$WORK" && pwd -P) || exit 1
ktg_on_exit 'case "$WORK" in */session-name-test.*) rm -rf "$WORK" ;; esac'
export HOME="$WORK/home"
mkdir -p "$HOME"
export GIT_CEILING_DIRECTORIES="$WORK"

checkout() { # checkout <dir> [<origin url>]
    mkdir -p "$WORK/$1"
    git -C "$WORK/$1" init -q
    [ -z "${2:-}" ] || git -C "$WORK/$1" remote add origin "$2"
}
name_in() { # name_in <dir> <args>... -- sets OUT, ERR and RC
    local d="$WORK/$1"
    shift
    OUT=$(cd "$d" && bash "$NAMES" "$@" 2>"$WORK/stderr")
    RC=$?
    ERR=$(cat "$WORK/stderr")
}
name_case() { # name_case <label> <want> <dir> <args>...
    local label="$1" want="$2"
    shift 2
    name_in "$@"
    eq "$label" "0|$want" "$RC|$OUT"
    # koto's own rule for a workflow name, less the dot: koto reads what comes
    # before a name's last dot as its parent when it moves a session.
    if [[ "$OUT" =~ ^[A-Za-z0-9][A-Za-z0-9_-]*$ ]] && [ "${#OUT}" -le 255 ]; then
        pass "$label: koto takes the name, and it holds no dot"
    else
        fail "$label: [$OUT] is not a dotless koto name"
    fi
}
refusal() { # refusal <label> <dir> <args>...
    local label="$1"
    shift
    name_in "$@"
    eq "refuses $label: exit 64, nothing on stdout" "64|" "$RC|$OUT"
}

# --- the name of a new run --------------------------------------------------------

STUB_BIN="$WORK/stub-bin"
mkdir -p "$STUB_BIN"
cat > "$STUB_BIN/koto" <<'STUB'
#!/usr/bin/env bash
case "$1 ${2:-}" in
    "session dir") printf '%s\n' "/nonexistent/$3" ;;
    "status issue_66")
        printf '{"code":"session_lookup_failed","error":"the bucket is unreachable","reason":"unreachable"}\n'
        exit 3 ;;
    "status "*) printf '{"error":"workflow not found"}\n'; exit 1 ;;
    *) exit 9 ;;
esac
STUB
chmod +x "$STUB_BIN/koto"
REAL_PATH=$PATH
PATH="$STUB_BIN:$PATH"

checkout tools https://github.com/acme/tools.git
name_case "no repository given: the checkout's origin" acme_tools_issue_7 tools 7
name_case "an empty repository is none given" acme_tools_issue_7 tools 7 ""
name_case "the repository given wins over origin" other_thing_issue_7 tools 7 other/thing
name_case "case is folded" acme_my-repo_issue_7 tools 7 Acme/My-Repo
name_case "a dot in the repository" acme_tools_dv2_issue_7 tools 7 acme/tools.v2
name_case "a repository that starts with a dot" acme__dgithub_issue_7 tools 7 acme/.github
name_case "an underscore in the repository" acme_my_utools_issue_7 tools 7 acme/my_tools
LONG_OWNER=$(printf 'o%.0s' {1..39})
LONG_REPO=$(printf 'r%.0s' {1..100})
name_case "the longest owner and repository" "${LONG_OWNER}_${LONG_REPO}_issue_9999999999" \
    tools 9999999999 "$LONG_OWNER/$LONG_REPO"

N=0
for url in https://github.com/acme/tools ssh://git@github.com/acme/tools.git \
    git@github.com:acme/tools.git git@github.com:Acme/Tools https://github.com/acme/tools/; do
    N=$((N + 1))
    checkout "url$N" "$url"
    name_case "origin $url" acme_tools_issue_7 "url$N" 7
done

# Pairs that a plain join, or a plain dot-to-underscore, would give one name.
distinct() { # distinct <owner/repo> <owner/repo>
    local a
    name_in tools 7 "$1"
    a=$OUT
    name_in tools 7 "$2"
    if [ -n "$a" ] && [ -n "$OUT" ] && [ "$a" != "$OUT" ]; then
        pass "$1 and $2 get distinct names"
    else
        fail "$1 and $2: [$a] and [$OUT]"
    fi
}
distinct a-b/c a/b-c
distinct acme/x.y acme/x_y
distinct acme/x.y acme/x_dy
distinct acme/x.y acme/xdy

checkout no-origin
checkout bad-origin tools
refusal "a checkout with no origin" no-origin 7
refusal "an origin that names no owner/repo" bad-origin 7
name_case "no origin, but the repository given" acme_tools_issue_7 no-origin 7 acme/tools
refusal "no issue number" tools
refusal "a non-numeric issue number" tools x7
refusal "issue number 0" tools 0
refusal "a zero-padded issue number" tools 07
refusal "an extra argument" tools 7 acme/tools more
for bad in acme acme/ /tools a/b/c ac.me/tools acme_x/tools -acme/tools acme/.. acme/. "acme/to ols"; do
    refusal "the repository [$bad]" tools 7 "$bad"
done

# koto that can't say whether an older name is held is not a refusal: the new
# name is printed, and stderr says which name was not checked.
name_in tools 66
eq "a failed lookup of an older name: the new name" "0|acme_tools_issue_66" "$RC|$OUT"
has "a failed lookup of an older name is said on stderr" "could not ask koto about issue_66" "$ERR"

PATH=$REAL_PATH

# --- runs already open --------------------------------------------------------------

cat > "$WORK/run.md" <<'TEMPLATE'
---
name: run
version: "1.0"
description: A stand-in for work-on.md with its live and terminal states
initial_state: entry
variables:
  ISSUE_NUMBER:
    description: The issue
    default: ""
  ISSUE_REPO:
    description: The issue's repository
    default: ""
states:
  entry:
    accepts:
      to:
        type: enum
        values: [done, done_waiting]
        required: true
    transitions:
      - target: done
        when:
          to: done
      - target: done_waiting
        when:
          to: done_waiting
  done:
    terminal: true
  done_waiting:
    terminal: true
---

## entry

Submit `to`.

## done

Done.

## done_waiting

Waiting.
TEMPLATE

open_run() { # open_run <dir> <session> <issue> [<issue repo>]
    (cd "$WORK/$1" && koto init "$2" --template "$WORK/run.md" --var "ISSUE_NUMBER=$3" \
        --var "ISSUE_REPO=${4:-}") > "$WORK/init.out" 2>&1 || fail "could not open $2: $(cat "$WORK/init.out")"
}
end_run() { # end_run <dir> <session> <state>
    (cd "$WORK/$1" && koto next "$2" --with-data "{\"to\":\"$3\"}" --no-cleanup) > "$WORK/next.out" 2>&1 \
        || fail "could not end $2: $(cat "$WORK/next.out")"
}
claim_read() { # claim_read <dir> <session> <owner/repo> <issue> -- as issue-take.sh stores it
    (cd "$WORK/$1" && printf 'issue=%s#%s\nclaim=own\n' "$3" "$4" | koto context add "$2" work/take_read) \
        > "$WORK/claim.out" 2>&1 || fail "could not store the claim of $2: $(cat "$WORK/claim.out")"
}

case_blind() { # case_blind <session> <other spelling> -- find the session's log under both
    local base
    base=$(dirname "$(koto session dir "$1")")
    [ -e "$base/$2" ] || ln -s "$1" "$base/$2" || fail "could not link $2"
    [ -e "$base/$2/koto-$2.state.jsonl" ] || ln -s "koto-$1.state.jsonl" "$base/$2/koto-$2.state.jsonl" \
        || fail "could not link the log of $2"
}
case_ignored() { # 0 when this disk ignores letter case
    : > "$WORK/case-probe"
    [ -e "$WORK/CASE-PROBE" ]
}
record_name() { # record_name <session> <json> -- what the log says the session is called
    local log
    log="$(koto session dir "$1")/koto-$1.state.jsonl"
    jq -c --argjson n "$2" 'if input_line_number <= 1 and has("workflow") then .workflow = $n else . end' \
        "$log" > "$WORK/log.new" && cat "$WORK/log.new" > "$log" || fail "could not rewrite the log of $1"
}

live_run_cases() {
    checkout other https://github.com/acme/other.git

    # Each name a live run of this issue can have is the one printed.
    open_run tools issue_11 11
    name_in tools 11
    eq "a live run called issue_<N> keeps its name" "0|issue_11" "$RC|$OUT"
    open_run tools tools_issue_12 12
    name_in tools 12
    eq "a live run called <repo>_issue_<N> keeps its name" "0|tools_issue_12" "$RC|$OUT"
    # With an older name live beside it, so a lookup that skips the new name fails.
    open_run tools acme_tools_issue_13 13
    open_run tools issue_13 13
    name_in tools 13
    eq "a live run called <owner>_<repo>_issue_<N> comes before an older name" "0|acme_tools_issue_13" "$RC|$OUT"

    # Another worktree of the same repository finds it too: koto then refuses the
    # second open, as it did when both were called issue_<N>.
    checkout tools-again git@github.com:acme/tools.git
    name_in tools-again 11
    eq "a second checkout of the repository prints the live run's name" "0|issue_11" "$RC|$OUT"

    # The same number in another repository is another run.
    name_in other 11
    eq "another repository's issue_<N> is passed over" "0|acme_other_issue_11" "$RC|$OUT"
    eq "and nothing is said about it" "" "$(printf '%s\n' "$ERR" | grep '^session-name:')"
    checkout fork https://github.com/someone/tools.git
    name_in fork 12
    eq "another owner's <repo>_issue_<N> is passed over" "0|someone_tools_issue_12" "$RC|$OUT"

    # A run's recorded ISSUE_REPO says whose issue it is, before its origin does.
    open_run tools issue_14 14 Acme/Tracker
    name_in tools 14
    eq "a run on another repository's issue is not this repository's run" "0|acme_tools_issue_14" "$RC|$OUT"
    name_in tools 14 acme/tracker
    eq "and is found when that repository is given" "0|issue_14" "$RC|$OUT"

    # A finished run doesn't hold the name; a waiting one is continued under it.
    open_run tools issue_15 15
    end_run tools issue_15 "done"
    name_in tools 15
    eq "a finished run's name is not taken again" "0|acme_tools_issue_15" "$RC|$OUT"
    open_run tools issue_16 16
    end_run tools issue_16 done_waiting
    name_in tools 16
    eq "a run at done_waiting keeps its name" "0|issue_16" "$RC|$OUT"

    # A session of that name that isn't this issue's run.
    open_run tools issue_17 71
    name_in tools 17
    eq "a session recording another issue number is passed over" "0|acme_tools_issue_17" "$RC|$OUT"

    # A run whose checkout is gone. Its claim record still says whose issue it is.
    checkout gone https://github.com/acme/tools.git
    checkout gone-other https://github.com/acme/other.git
    open_run gone issue_18 18
    claim_read gone issue_18 acme/tools 18
    open_run gone issue_19 19
    claim_read gone issue_19 Acme/Tools 19
    end_run gone issue_19 done_waiting
    open_run gone issue_20 20 acme/tools
    end_run gone issue_20 done_waiting
    open_run gone issue_21 21
    end_run gone issue_21 done_waiting
    open_run gone-other issue_22 22
    claim_read gone-other issue_22 acme/other 22
    end_run gone-other issue_22 done_waiting
    open_run gone-other issue_23 23
    claim_read gone-other issue_23 acme/other 23
    open_run gone acme_tools_issue_26 26
    open_run gone acme_tools_issue_27 27
    end_run gone acme_tools_issue_27 done_waiting
    open_run gone tools_issue_28 28
    claim_read gone tools_issue_28 acme/tools 28
    rm -rf "$WORK/gone" "$WORK/gone-other"
    said() { printf '%s\n' "$ERR" | grep '^session-name:'; }
    # A run left behind under the new name holds the very name a new one needs.
    name_in tools 26
    eq "a run left behind under the new name leaves only that name" "0|acme_tools_issue_26" "$RC|$OUT"
    has "and stderr says a new run can't open under it" "no new run can open under that name" "$ERR"
    has "and how to drop it" "koto session cleanup acme_tools_issue_26" "$ERR"
    has "and how to move it" "koto session update acme_tools_issue_26 --execution-dir" "$ERR"
    name_in tools 27
    eq "a waiting run under the new name is found by it" "0|acme_tools_issue_27" "$RC|$OUT"
    eq "its name says whose it is, so nothing is said" "" "$(said)"
    name_in tools 28
    eq "each name is looked up once, so a message comes once" "1" "$(said | wc -l | tr -d ' ')"
    name_in tools 18
    eq "a running run whose directory is gone has no worker and doesn't hold the name" \
        "0|acme_tools_issue_18" "$RC|$OUT"
    has "and stderr names the run left behind" "issue_18 is a run of this issue whose directory" "$ERR"
    name_in tools 19
    eq "a waiting run whose directory is gone keeps its name" "0|issue_19" "$RC|$OUT"
    name_in tools 20
    eq "and so does one that records its ISSUE_REPO" "0|issue_20" "$RC|$OUT"
    name_in tools 21
    eq "a waiting run nothing ties to a repository is not taken" "0|acme_tools_issue_21" "$RC|$OUT"
    has "and stderr names it" "issue_21 is a waiting run of an issue 21, and nothing says" "$ERR"
    name_in tools 22
    eq "another repository's waiting run whose directory is gone is passed over" "0|acme_tools_issue_22" "$RC|$OUT"
    eq "without a word" "" "$(said)"
    name_in tools 23
    eq "and so is its running one" "0|acme_tools_issue_23" "$RC|$OUT"
    eq "without a word either" "" "$(said)"

    # The command stderr gives for a checkout that was only moved works, on
    # every koto the skill supports. It is run as printed, bar the path.
    checkout moved https://github.com/acme/tools.git
    name_in tools 18
    REMEDY=$(printf '%s\n' "$ERR" | sed -n 's/^.*If the checkout moved: \(.*\) <its new path>$/\1/p')
    read -r -a REMEDY_WORDS <<<"$REMEDY"
    eq "stderr gives a koto command for a moved checkout" "koto" "${REMEDY_WORDS[0]:-}"
    if [ "${REMEDY_WORDS[0]:-}" = koto ]; then
        if REMEDY_OUT=$("${REMEDY_WORDS[@]}" "$WORK/moved" 2>&1); then
            pass "koto takes that command"
        else
            fail "koto takes that command: $REMEDY_OUT"
        fi
    fi
    name_in tools 18
    eq "and the run is found again under its name" "0|issue_18" "$RC|$OUT"

    # The repository's own capitals in the name of a run a person opened by hand.
    checkout caps https://github.com/acme/MyRepo.git
    open_run caps MyRepo_issue_24 24
    name_in caps 24
    eq "a live run named with the repository's capitals keeps its name" "0|MyRepo_issue_24" "$RC|$OUT"

    # A disk that ignores letter case, as a Mac's does by default, finds that
    # run under the lower-case name too. Links under the lower-case spelling
    # imitate one here; on such a disk the names are already there.
    case_blind MyRepo_issue_24 myrepo_issue_24
    name_in caps 24
    eq "a disk that ignores case: the name the run's log records" "0|MyRepo_issue_24" "$RC|$OUT"
    open_run caps Acme_MyRepo_issue_29 29
    case_blind Acme_MyRepo_issue_29 acme_myrepo_issue_29
    name_in caps 29
    eq "and so for a run found by the new name" "0|Acme_MyRepo_issue_29" "$RC|$OUT"
    checkout caps-gone https://github.com/acme/MyRepo.git
    open_run caps-gone MyRepo_issue_30 30
    claim_read caps-gone MyRepo_issue_30 acme/MyRepo 30
    end_run caps-gone MyRepo_issue_30 done_waiting
    case_blind MyRepo_issue_30 myrepo_issue_30
    rm -rf "$WORK/caps-gone"
    name_in caps 30
    eq "and its claim and state are read under that name" "0|MyRepo_issue_30" "$RC|$OUT"

    # Where case tells names apart, two spellings are two runs.
    if ! case_ignored; then
        checkout caps-other https://github.com/other/MyRepo.git
        open_run caps myrepo_issue_31 31
        open_run caps MyRepo_issue_31 31
        name_in caps 31
        eq "two runs in two spellings: the lower-case one comes first" "0|myrepo_issue_31" "$RC|$OUT"
        open_run caps-other myrepo_issue_32 32
        open_run caps MyRepo_issue_32 32
        name_in caps 32
        eq "another repository's lower-case run doesn't hide the one in capitals" "0|MyRepo_issue_32" "$RC|$OUT"
    else
        echo "SKIP: this disk ignores letter case -- two spellings can't be two runs"
    fi

    # The log's own name decides: one that names another run, or none, isn't taken.
    open_run tools issue_33 33
    record_name issue_33 '"other_issue_33"'
    name_in tools 33
    eq "a log that records another name is passed over" "0|acme_tools_issue_33" "$RC|$OUT"
    open_run tools issue_34 34
    record_name issue_34 null
    name_in tools 34
    eq "a log that records no name is passed over" "0|acme_tools_issue_34" "$RC|$OUT"

    # koto refusing to read this repository's run is the caller's to see.
    open_run tools issue_25 25
    mkdir -p "$WORK/refuse-bin"
    cat > "$WORK/refuse-bin/koto" <<STUB
#!/usr/bin/env bash
[ "\$1" != status ] || { echo '{"error":"refused for the test"}'; exit 2; }
exec "$(command -v koto)" "\$@"
STUB
    chmod +x "$WORK/refuse-bin/koto"
    PATH="$WORK/refuse-bin:$PATH"
    name_in tools 25
    PATH=$REAL_PATH
    eq "a run of this issue koto refuses to read keeps its name" "0|issue_25" "$RC|$OUT"
    has "and stderr carries koto's words" "koto could not read issue_25: {\"error\":\"refused for the test\"}" "$ERR"
}

if command -v koto >/dev/null 2>&1; then
    live_run_cases
else
    echo "SKIP: no koto on PATH -- the cases about runs already open did not run"
fi

echo
echo "Results: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
