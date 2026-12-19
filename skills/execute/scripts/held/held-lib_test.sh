#!/usr/bin/env bash
# held-lib_test.sh -- the fleet record library, held-lib.sh.
#
# Asserts, against a file-backed koto stub:
#   the grammars: owner, repo, number and branch accept their shapes and
#     refuse others; a key-building call with an input that fails its grammar
#     returns non-zero and prints nothing
#   the keys: held/<owner>/<repo>/<number>.json,
#     pending/<owner>/<repo>/<branch>.json, plan/<owner>/<repo>/<number>.json
#   the record session fleet-<id> is created on first use, once
#   a held entry reads back as exactly {repo,number,issue,branch,state,plan},
#     for each of the five states; any other state is refused, nothing
#     written; a pending entry as exactly {repo,branch,issue,created_at}; a
#     plan entry as exactly {repo,number,nodes} with nodes of {repo,number,head}
#   an entry whose fields don't match its key, or with an extra or missing
#     field, is refused with nothing written
#   two writers writing different keys of one fleet session at once leave
#     both entries intact, and a second write to one key replaces it
#   hl_list_held lists a repository's held entries only, sorted by number
#   hl_read: absent is rc 1, a malformed stored entry rc 2
#   no gh or git call carries the fleet id (stand-ins log every argument and
#     stdin)
#   held_branch_name maps session/<hex> to docs/<topic> and leaves a
#     work-named branch alone; held_branch_check accepts docs/, impl/,
#     feature/, fix/ and chore/ names and refuses (rc 2, next=) a session/
#     name, a run of eight or more hexadecimal characters and a name git
#     check-ref-format refuses
#   held_push, against a real git origin: pushes a new branch; contested (3)
#     on a branch origin has that the record doesn't hold (the setting on)
#     or let go (withdrawn), its three lines compared literally; a pending/
#     entry counts only when the caller recovers it; behind (5) on a branch
#     the record holds that origin refuses; never a force or `+` refspec
#   hl_contents_commit, over a stubbed gh: one PUT to the contents API with
#     the blob read (or given) and the branch, never a force or ref write;
#     a stale blob (409) is moved (3), another failure 2; a path, branch,
#     repository or message that fails its check is refused before any call
#   a plan entry with no nodes yet is written and reads back
# and, when koto is on PATH (in the guard's scratch store), the same write,
# read and list through the real koto, a write in a second shell included.
#
# Usage: held-lib_test.sh
# Exit codes: 0 all pass, 1 a failure. Needs jq. bash 3.2.

set -uo pipefail
. "$(dirname "$0")/../../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(CDPATH='' cd "$(dirname "$0")" && pwd)
LIB="$HERE/held-lib.sh"
REAL_KOTO=$(command -v koto 2>/dev/null || true)

PASS=0
FAIL=0
ok() { PASS=$((PASS + 1)); printf 'PASS: %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL: %s\n      %s\n' "$1" "${2-}"; }
eq() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "want [$2], got [$3]"; fi; }

command -v jq >/dev/null 2>&1 || { echo "FAIL: jq is required" >&2; exit 1; }

WORK=$(mktemp -d "${TMPDIR:-/tmp}/held-lib-test.XXXXXX") || exit 1
ktg_on_exit 'rm -rf "$WORK"'
BIN="$WORK/bin"
mkdir -p "$BIN"
export KST="$WORK/koto"
export LOG="$WORK/calls.log"
: >"$LOG"

# koto stub: sessions are directories under $KST; a key is a file under the
# session's ctx/. `init` and every `context add` are logged to $KST/ops.
cat >"$BIN/koto" <<'STUB'
#!/usr/bin/env bash
d="$KST/sessions"
mkdir -p "$d"
case "$1 ${2-}" in
    "status "*) [ -d "$d/$2" ] || { echo "{\"error\":\"workflow '$2' not found\"}"; exit 2; } ;;
    "init "*)
        echo "init $2" >>"$KST/ops"
        [ -d "$d/$2" ] && exit 1
        mkdir -p "$d/$2/ctx" ;;
    "context add")
        [ -d "$d/$3" ] || exit 2
        mkdir -p "$(dirname "$d/$3/ctx/$4")"
        tmp="$d/$3/ctx/$4.tmp.$$"
        cat >"$tmp" && mv -f "$tmp" "$d/$3/ctx/$4"
        echo "add $3 $4" >>"$KST/ops" ;;
    "context exists") [ -f "$d/$3/ctx/$4" ] ;;
    "context get") [ -f "$d/$3/ctx/$4" ] || exit 3; cat "$d/$3/ctx/$4" ;;
    "context list")
        p=""; [ "${4-}" = --prefix ] && p="$5"
        [ -d "$d/$3/ctx" ] || { echo '[]'; exit 0; }
        (cd "$d/$3/ctx" && find . -type f ! -name '*.tmp.*' | sed 's#^\./##') \
            | awk -v p="$p" 'index($0, p) == 1' | LC_ALL=C sort | jq -R . | jq -sc . ;;
    *) exit 64 ;;
esac
STUB
for tool in gh git; do
    cat >"$BIN/$tool" <<STUB
#!/usr/bin/env bash
printf '$tool %s\n' "\$*" >>"\$LOG"
[ -t 0 ] || cat >>"\$LOG"
exit 0
STUB
done
chmod +x "$BIN/koto" "$BIN/gh" "$BIN/git"

# hl <function> <args...> -- run one library function in a fresh shell with
# the stubs first on PATH.
hl() { PATH="$BIN:$PATH" bash -c 'set -uo pipefail; PROG=held-lib-test; . "$0"; "$@"' "$LIB" "$@"; }

ID=0123456789abcdef0123456789abcdef
S="fleet-$ID"

# --- grammars and keys ------------------------------------------------------------

eq "held key" "held/acme/widgets/12.json" "$(hl hl_key_held acme widgets 12)"
eq "pending key, a branch with a slash" "pending/acme/widgets/docs/topic.json" "$(hl hl_key_pending acme widgets docs/topic)"
eq "plan key" "plan/acme/widgets/7.json" "$(hl hl_key_plan acme widgets 7)"
eq "session name" "$S" "$(hl hl_session "$ID")"

refuse_key() { # refuse_key <label> <function> <args...>
    local label="$1" out rc
    shift
    out=$(hl "$@" 2>/dev/null); rc=$?
    if [ "$rc" -ne 0 ] && [ -z "$out" ]; then ok "refused, nothing printed: $label"; else bad "refused: $label" "rc=$rc out=[$out]"; fi
}
refuse_key "owner with a space" hl_key_held 'ac me' widgets 1
refuse_key "owner starting with -" hl_key_held -acme widgets 1
refuse_key "owner of 40 characters" hl_key_held aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa widgets 1
refuse_key "repo .." hl_key_held acme .. 1
refuse_key "repo with a slash" hl_key_held acme 'a/b' 1
refuse_key "number 0" hl_key_held acme widgets 0
refuse_key "number with a leading zero" hl_key_plan acme widgets 012
refuse_key "number not a number" hl_key_held acme widgets 1a
refuse_key "branch with .." hl_key_pending acme widgets 'a..b'
refuse_key "branch ending .lock" hl_key_pending acme widgets 'feat/x.lock'
refuse_key "branch with a space" hl_key_pending acme widgets 'feat x'
refuse_key "branch with an empty component" hl_key_pending acme widgets 'feat//x'
refuse_key "branch starting with /" hl_key_pending acme widgets '/feat'
refuse_key "branch with a shell character" hl_key_pending acme widgets 'feat;rm'
refuse_key "an invalid fleet id" hl_session 0123
[ ! -d "$KST/sessions" ] && ok "no key-building call reached koto" || bad "key-building reached koto" "$(ls "$KST/sessions")"

# --- writes and shapes ------------------------------------------------------------

write() { # write <key> <json> -- sets RC
    printf '%s' "$2" | hl hl_write "$ID" "$1" 2>/dev/null; RC=$?
}

J=$(hl hl_held_json acme/widgets 12 acme/widgets#3 docs/topic held)
write held/acme/widgets/12.json "$J"
eq "a held write succeeds" 0 "$RC"
eq "the record session is created on first use" "init $S" "$(grep '^init' "$KST/ops")"
GOT=$(hl hl_read "$ID" held/acme/widgets/12.json)
eq "a held entry reads back exactly" '{"branch":"docs/topic","issue":"acme/widgets#3","number":12,"plan":null,"repo":"acme/widgets","state":"held"}' "$GOT"
eq "a held entry has exactly the six fields" '["branch","issue","number","plan","repo","state"]' "$(printf '%s' "$GOT" | jq -c keys)"

for st in pending held withdrawn released merged; do
    write held/acme/widgets/20.json "$(hl hl_held_json acme/widgets 20 '' feat/x "$st" acme/widgets#99)"
    [ "$RC" -eq 0 ] && [ "$(hl hl_read "$ID" held/acme/widgets/20.json | jq -r .state)" = "$st" ] \
        && ok "state $st is written and read back" || bad "state $st" "rc=$RC"
done
eq "a second init is never attempted once the session exists" 1 "$(grep -c '^init' "$KST/ops")"

BEFORE=$(cat "$KST/sessions/$S/ctx/held/acme/widgets/20.json")
write held/acme/widgets/20.json '{"repo":"acme/widgets","number":20,"issue":null,"branch":"feat/x","state":"open","plan":null}'
[ "$RC" -eq 1 ] && [ "$(cat "$KST/sessions/$S/ctx/held/acme/widgets/20.json")" = "$BEFORE" ] \
    && ok "a write with any other state is refused, nothing written" || bad "other state refused" "rc=$RC"
OUT=$(hl hl_held_json acme/widgets 20 '' feat/x open 2>/dev/null); RC=$?
[ "$RC" -ne 0 ] && [ -z "$OUT" ] && ok "hl_held_json refuses another state" || bad "hl_held_json state" "rc=$RC [$OUT]"

refuse_entry() { # refuse_entry <label> <key> <json>
    N=$(grep -c '^add' "$KST/ops")
    write "$2" "$3"
    if [ "$RC" -eq 1 ] && [ "$(grep -c '^add' "$KST/ops")" -eq "$N" ]; then ok "refused, nothing written: $1"; else bad "refused: $1" "rc=$RC"; fi
}
refuse_entry "an extra field" held/acme/widgets/12.json '{"repo":"acme/widgets","number":12,"issue":null,"branch":"x","state":"held","plan":null,"title":"t"}'
refuse_entry "a missing field" held/acme/widgets/12.json '{"repo":"acme/widgets","number":12,"issue":null,"branch":"x","state":"held"}'
refuse_entry "a number that isn't the key's" held/acme/widgets/12.json '{"repo":"acme/widgets","number":13,"issue":null,"branch":"x","state":"held","plan":null}'
refuse_entry "a repo that isn't the key's" held/acme/widgets/12.json '{"repo":"acme/other","number":12,"issue":null,"branch":"x","state":"held","plan":null}'
refuse_entry "a number as a string" held/acme/widgets/12.json '{"repo":"acme/widgets","number":"12","issue":null,"branch":"x","state":"held","plan":null}'
refuse_entry "an issue that isn't a reference" held/acme/widgets/12.json '{"repo":"acme/widgets","number":12,"issue":"fix the thing","branch":"x","state":"held","plan":null}'
refuse_entry "a branch outside the grammar" held/acme/widgets/12.json '{"repo":"acme/widgets","number":12,"issue":null,"branch":"a..b","state":"held","plan":null}'
refuse_entry "a key outside the layout" other/acme/widgets/12.json '{"repo":"acme/widgets","number":12,"issue":null,"branch":"x","state":"held","plan":null}'
refuse_entry "a held key whose number fails its grammar" held/acme/widgets/012.json '{"repo":"acme/widgets","number":12,"issue":null,"branch":"x","state":"held","plan":null}'
refuse_entry "not JSON" held/acme/widgets/12.json 'not json'
OUT=$(printf '%s' "$J" | hl hl_write nope held/acme/widgets/12.json 2>/dev/null); RC=$?
[ "$RC" -eq 1 ] && ok "a write under an invalid fleet id is refused" || bad "invalid fleet id write" "rc=$RC"

P=$(hl hl_pending_json acme/widgets docs/topic acme/widgets#3 2026-01-02T03:04:05Z)
write pending/acme/widgets/docs/topic.json "$P"
GOT=$(hl hl_read "$ID" pending/acme/widgets/docs/topic.json)
[ "$RC" -eq 0 ] && [ "$GOT" = '{"branch":"docs/topic","created_at":"2026-01-02T03:04:05Z","issue":"acme/widgets#3","repo":"acme/widgets"}' ] \
    && ok "a pending entry reads back as exactly {repo,branch,issue,created_at}" || bad "pending entry" "rc=$RC [$GOT]"
DEF=$(hl hl_pending_json acme/widgets docs/topic '' | jq -r .created_at)
[[ $DEF =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] && ok "hl_pending_json defaults created_at to now, UTC" || bad "created_at default" "$DEF"
refuse_entry "a pending entry whose branch isn't the key's" pending/acme/widgets/docs/topic.json '{"repo":"acme/widgets","branch":"docs/other","issue":null,"created_at":"2026-01-02T03:04:05Z"}'
refuse_entry "a pending entry with a malformed time" pending/acme/widgets/docs/topic.json '{"repo":"acme/widgets","branch":"docs/topic","issue":null,"created_at":"yesterday"}'

PL='{"repo":"acme/widgets","number":7,"nodes":[{"repo":"acme/api","number":4,"head":"feat/a"},{"repo":"acme/web","number":9,"head":"feat/b"}]}'
write plan/acme/widgets/7.json "$PL"
GOT=$(hl hl_read "$ID" plan/acme/widgets/7.json)
[ "$RC" -eq 0 ] && [ "$(printf '%s' "$GOT" | jq -c keys)" = '["nodes","number","repo"]' ] \
    && [ "$(printf '%s' "$GOT" | jq -c '[.nodes[] | keys] | unique')" = '[["head","number","repo"]]' ] \
    && [ "$(printf '%s' "$GOT" | jq -c '[.nodes[].number]')" = '[4,9]' ] \
    && ok "a plan entry reads back as exactly {repo,number,nodes}, nodes of {repo,number,head}" || bad "plan entry" "rc=$RC [$GOT]"
refuse_entry "a plan node with an extra field" plan/acme/widgets/7.json '{"repo":"acme/widgets","number":7,"nodes":[{"repo":"acme/api","number":4,"head":"feat/a","url":"u"}]}'
refuse_entry "a plan node with a bad head" plan/acme/widgets/7.json '{"repo":"acme/widgets","number":7,"nodes":[{"repo":"acme/api","number":4,"head":"feat x"}]}'
refuse_entry "plan nodes that aren't a list" plan/acme/widgets/7.json '{"repo":"acme/widgets","number":7,"nodes":{}}'
write plan/acme/widgets/8.json '{"repo":"acme/widgets","number":8,"nodes":[]}'
GOT=$(hl hl_read "$ID" plan/acme/widgets/8.json); RC=$?
eq "a plan entry with no nodes yet is written and reads back" '0 {"nodes":[],"number":8,"repo":"acme/widgets"}' "$RC $GOT"

# --- two writers, one replace -------------------------------------------------------

A=$(hl hl_held_json acme/widgets 31 '' feat/a held)
B=$(hl hl_held_json acme/widgets 32 '' feat/b held)
i=0
while [ "$i" -lt 5 ]; do
    printf '%s' "$A" | hl hl_write "$ID" held/acme/widgets/31.json &
    printf '%s' "$B" | hl hl_write "$ID" held/acme/widgets/32.json &
    wait
    i=$((i + 1))
done
GA=$(hl hl_read "$ID" held/acme/widgets/31.json)
GB=$(hl hl_read "$ID" held/acme/widgets/32.json)
[ "$GA" = "$(printf '%s' "$A" | jq -cS .)" ] && [ "$GB" = "$(printf '%s' "$B" | jq -cS .)" ] \
    && ok "two writers writing different keys at once leave both entries intact" || bad "two writers" "[$GA] [$GB]"
A2=$(hl hl_held_json acme/widgets 31 '' feat/a merged)
write held/acme/widgets/31.json "$A2"
eq "a second write to one key replaces it" merged "$(hl hl_read "$ID" held/acme/widgets/31.json | jq -r .state)"
eq "the replace leaves the other key alone" held "$(hl hl_read "$ID" held/acme/widgets/32.json | jq -r .state)"

# --- read and list -------------------------------------------------------------------

hl hl_read "$ID" held/acme/widgets/99.json >/dev/null 2>&1; RC=$?
eq "reading an absent key is rc 1" 1 "$RC"
hl hl_read 11111111111111111111111111111111 held/acme/widgets/12.json >/dev/null 2>&1; RC=$?
eq "reading from a fleet with no record session yet is rc 1" 1 "$RC"
printf '{"repo":"acme/widgets","number":40,"issue":null,"branch":"x","state":"bogus","plan":null}' >"$KST/sessions/$S/ctx/held/acme/widgets/40.json"
hl hl_read "$ID" held/acme/widgets/40.json >/dev/null 2>&1; RC=$?
eq "a stored entry that isn't its shape reads as rc 2" 2 "$RC"
rm -f "$KST/sessions/$S/ctx/held/acme/widgets/40.json"

write held/acme/other/5.json "$(hl hl_held_json acme/other 5 '' feat/o held)"
LIST=$(hl hl_list_held "$ID" acme widgets)
eq "the list holds the repository's held entries only, sorted by number" '12 20 31 32' "$(printf '%s\n' "$LIST" | jq -r .number | tr '\n' ' ' | sed 's/ $//')"
eq "each listed entry is one compact object" 4 "$(printf '%s\n' "$LIST" | jq -c . | grep -c '^{')"
eq "an empty repository lists nothing" "" "$(hl hl_list_held "$ID" acme none)"
hl hl_list_held "$ID" acme 'bad repo' >/dev/null 2>&1; RC=$?
eq "listing an invalid repository is rc 1" 1 "$RC"

# --- the fleet id stays off GitHub ---------------------------------------------------

grep -qF -- "$ID" "$LOG" && bad "no gh or git call carried the fleet id" "$(cat "$LOG")" || ok "no gh or git call carried the fleet id"

# --- branch names ----------------------------------------------------------------------

# The branch functions run the real git (check-ref-format, the push), with the
# koto stub still first on PATH for the record.
BIN2="$WORK/bin2"
mkdir -p "$BIN2"
cp "$BIN/koto" "$BIN2/koto"
export GIT_CEILING_DIRECTORIES="$WORK"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
CWD="$WORK"
hlg() { (cd "$CWD" && PATH="$BIN2:$PATH" bash -c 'set -uo pipefail; PROG=held-lib-test; . "$0"; "$@"' "$LIB" "$@"); }
check() { # check <name> [<topic>] -- "<rc> <output>"
    local out rc
    out=$(hlg held_branch_check "$@" 2>/dev/null); rc=$?
    printf '%s %s' "$rc" "$out"
}

eq "map: a session/ branch becomes docs/<topic>" "branch=docs/topic" "$(hlg held_branch_name topic session/2618d079)"
eq "  ... and the mapped name is accepted" "0 " "$(check docs/topic)"
eq "check: session/2618d079 itself is refused, naming docs/<topic>" "2 next=docs/topic" "$(check session/2618d079 topic)"
eq "map: a work-named branch is left as it is" "branch=feature/12-add-x" "$(hlg held_branch_name topic feature/12-add-x)"
eq "check: docs/topic-deadbeef12 is refused, its hex run taken out" "2 next=docs/topic" "$(check docs/topic-deadbeef12)"
eq "check: impl/a1b2c3d4e5 is refused, naming docs/<topic>" "2 next=docs/plugins" "$(check impl/a1b2c3d4e5 plugins)"
eq "check: impl/a1b2c3d4e5 with no topic names the placeholder" "2 next=docs/<topic>" "$(check impl/a1b2c3d4e5)"
eq "check: an upper-case hex run of eight is refused" "2 next=docs/topic" "$(check fix/DEADBEEF topic)"
eq "check: a name git check-ref-format refuses" "2 next=docs/topic" "$(check 'docs/a..b' topic)"
for b in docs/topic impl/topic impl/topic-node feature/12-add-x fix/3-y chore/z docs/abcdef1; do
    eq "check: $b is accepted" "0 " "$(check "$b")"
done
hlg held_branch_name Bad session/x >/dev/null 2>&1; RC=$?
eq "map: an invalid topic is rc 1" 1 "$RC"

# --- the push -------------------------------------------------------------------------

PID=22222222222222222222222222222222
ORIGIN="$WORK/origin.git"
CWD="$WORK/clone"
git init -q --bare -b main "$ORIGIN"
git init -q -b main "$CWD"
printf 'one\n' >"$CWD/a.md"
git -C "$CWD" add a.md && git -C "$CWD" commit -q -m one
git -C "$CWD" remote add origin "$ORIGIN"
git -C "$CWD" push -q origin main
git -C "$CWD" checkout -q -b docs/topic
printf 'two\n' >>"$CWD/a.md"; git -C "$CWD" commit -q -am two
rsha() { git -C "$CWD" ls-remote origin "refs/heads/$1" | awk '{print $1}'; }
push() { # push <args...> -- sets OUT and RC
    OUT=$(hlg held_push "$@" 2>/dev/null); RC=$?
}
held_rec() { # held_rec <number> <branch> <state>
    printf '%s' "$(hl hl_held_json acme/gizmo "$1" '' "$2" "$3")" | hl hl_write "$PID" "held/acme/gizmo/$1.json" 2>/dev/null
}
CONTESTED="result=contested
contested=docs/topic
next=origin's docs/topic is a branch this fleet can't tell is its own; a person deletes or adopts it by hand, and the fleet takes another unit"

push session/2618d079
eq "push: a session/ target is refused before any push" "1 next=docs/<topic>" "$RC $OUT"
eq "  ... nothing on origin" "" "$(rsha session/2618d079)"
SHIRABE_HELD_PR=off push docs/topic acme/gizmo "$PID"
eq "push: a new branch is pushed" "0 result=pushed" "$RC $OUT"
eq "  ... origin holds HEAD" "$(git -C "$CWD" rev-parse HEAD)" "$(rsha docs/topic)"
printf 'three\n' >>"$CWD/a.md"; git -C "$CWD" commit -q -am three
SHIRABE_HELD_PR=on push docs/topic acme/gizmo "$PID"
eq "push: held on, origin has a branch the record doesn't hold: contested (3)" 3 "$RC"
eq "  ... the contested lines, literally" "$CONTESTED" "$OUT"
eq "  ... origin's branch unchanged" "$(git -C "$CWD" rev-parse HEAD~1)" "$(rsha docs/topic)"
SHIRABE_HELD_PR=off push docs/topic acme/gizmo "$PID"
eq "push: held off, a branch the record doesn't name: today's push" "0 result=pushed" "$RC $OUT"
held_rec 9 docs/topic withdrawn
printf 'four\n' >>"$CWD/a.md"; git -C "$CWD" commit -q -am four
SHIRABE_HELD_PR=off push docs/topic acme/gizmo "$PID"
eq "push: a branch the record let go (withdrawn) is contested, the setting off too" 3 "$RC"
mkdir -p "$KST/sessions/fleet-$PID/ctx/pending/acme/gizmo/docs"
printf '%s' "$(hl hl_pending_json acme/gizmo docs/topic '' 2026-12-01T00:00:00Z)" >"$KST/sessions/fleet-$PID/ctx/pending/acme/gizmo/docs/topic.json"
rm -f "$KST/sessions/fleet-$PID/ctx/held/acme/gizmo/9.json"
SHIRABE_HELD_PR=on push docs/topic acme/gizmo "$PID"
eq "push: a pending/ entry doesn't count unless the caller recovers it" 3 "$RC"
SHIRABE_HELD_PR=on push docs/topic acme/gizmo "$PID" recover
eq "push: a pending/ entry being recovered counts as held" "0 result=pushed" "$RC $OUT"
rm -f "$KST/sessions/fleet-$PID/ctx/pending/acme/gizmo/docs/topic.json"
held_rec 9 docs/topic held
printf 'five\n' >>"$CWD/a.md"; git -C "$CWD" commit -q -am five
SHIRABE_HELD_PR=on push docs/topic acme/gizmo "$PID"
eq "push: held on, a branch the record holds: pushed" "0 result=pushed" "$RC $OUT"
eq "  ... origin holds HEAD" "$(git -C "$CWD" rev-parse HEAD)" "$(rsha docs/topic)"
git -C "$CWD" checkout -q -b other main
printf 'other\n' >"$CWD/o.md"; git -C "$CWD" add o.md && git -C "$CWD" commit -q -m other
git -C "$CWD" checkout -q docs/topic
# Someone replaced origin's branch with other history.
git -C "$CWD" push -q origin :refs/heads/docs/topic
git -C "$CWD" push -q origin other:refs/heads/docs/topic
BEFORE=$(rsha docs/topic)
SHIRABE_HELD_PR=on push docs/topic acme/gizmo "$PID"
eq "push: origin refuses a branch the record holds: behind (5)" 5 "$RC"
eq "  ... result=behind first" "result=behind" "$(sed -n 1p <<<"$OUT")"
case "$(sed -n 2p <<<"$OUT")" in "next=fetch origin's docs/topic"*) ok "  ... and a next= line to fetch and rebase" ;; *) bad "  ... and a next= line to fetch and rebase" "$OUT" ;; esac
eq "  ... origin's branch unchanged" "$BEFORE" "$(rsha docs/topic)"
HITS=$(grep -nE 'push.*(--force|-f |\+refs|\+HEAD)' "$LIB" || true)
eq "held-lib.sh: no push forces or takes a + refspec" "" "$HITS"

# --- hl_contents_commit --------------------------------------------------------------

CBIN="$WORK/cbin"
mkdir -p "$CBIN"
export CLOG="$WORK/contents.log"
cat >"$CBIN/gh" <<'STUB'
#!/usr/bin/env bash
printf 'gh %s\n' "$*" >>"$CLOG"
case "$*" in
    "api --method GET repos/acme/roadmaps/contents/docs/ROADMAP-x.md?ref=docs/milestone-3 --jq .sha")
        printf '%s\n' "${CT_BLOB:-1111111111111111111111111111111111111111}" ;;
    "api --method PUT repos/acme/roadmaps/contents/docs/ROADMAP-x.md "*)
        case "${CT_PUT:-ok}" in
            ok) printf '2222222222222222222222222222222222222222\n' ;;
            conflict) echo 'gh: is at 3333 but expected 1111 (HTTP 409)' >&2; exit 1 ;;
            *) echo 'gh: server error (HTTP 500)' >&2; exit 1 ;;
        esac ;;
    *) exit 1 ;;
esac
STUB
chmod +x "$CBIN/gh"
hc() { PATH="$CBIN:$PATH" bash -c 'set -uo pipefail; PROG=held-lib-test; . "$0"; "$@"' "$LIB" hl_contents_commit "$@"; }
printf 'line one\n' >"$WORK/edit.md"
EXPECT_B64=$(base64 <"$WORK/edit.md" | tr -d '\n\r ')

: >"$CLOG"
OUT=$(hc acme/roadmaps docs/milestone-3 docs/ROADMAP-x.md "$WORK/edit.md" "docs: mark Milestone 3 done" 2>/dev/null); RC=$?
eq "contents commit: committed, the commit's sha printed" "0 commit=2222222222222222222222222222222222222222" "$RC $OUT"
eq "  ... the blob read first, then one PUT" 2 "$(wc -l <"$CLOG" | tr -d ' ')"
PUT=$(sed -n 2p "$CLOG")
case "$PUT" in *"sha=1111111111111111111111111111111111111111"*"branch=docs/milestone-3"*) ok "  ... the PUT carries the blob read and the branch" ;; *) bad "  ... the PUT carries the blob read and the branch" "$PUT" ;; esac
case "$PUT" in *"content=$EXPECT_B64 "*) ok "  ... and the file's bytes, base64" ;; *) bad "  ... and the file's bytes, base64" "$PUT" ;; esac
case "$PUT" in *force*|*git/refs*) bad "  ... no force and no ref write" "$PUT" ;; *) ok "  ... no force and no ref write" ;; esac

: >"$CLOG"
OUT=$(hc acme/roadmaps docs/milestone-3 docs/ROADMAP-x.md "$WORK/edit.md" "docs: mark Milestone 3 done" \
    4444444444444444444444444444444444444444 2>/dev/null); RC=$?
eq "contents commit: a given blob is used, with no read" "0 1" "$RC $(wc -l <"$CLOG" | tr -d ' ')"
case "$(cat "$CLOG")" in *"sha=4444444444444444444444444444444444444444"*) ok "  ... the PUT carries the given blob" ;; *) bad "  ... the PUT carries the given blob" "$(cat "$CLOG")" ;; esac

OUT=$(CT_PUT=conflict hc acme/roadmaps docs/milestone-3 docs/ROADMAP-x.md "$WORK/edit.md" "docs: m" 2>/dev/null); RC=$?
eq "contents commit: a stale blob is moved (3)" "3 moved=docs/milestone-3" "$RC $OUT"
OUT=$(CT_PUT=fail hc acme/roadmaps docs/milestone-3 docs/ROADMAP-x.md "$WORK/edit.md" "docs: m" 2>/dev/null); RC=$?
eq "contents commit: another failure is 2, nothing printed" "2 " "$RC $OUT"
OUT=$(CT_BLOB=nope hc acme/roadmaps docs/milestone-3 docs/ROADMAP-x.md "$WORK/edit.md" "docs: m" 2>/dev/null); RC=$?
eq "contents commit: a blob read as no sha is 2" 2 "$RC"

: >"$CLOG"
for args in "acme/roadmaps docs/milestone-3 ../etc/passwd" "acme/roadmaps session/../x docs/ROADMAP-x.md" \
    "acme docs/milestone-3 docs/ROADMAP-x.md"; do
    # shellcheck disable=SC2086
    hc $args "$WORK/edit.md" "docs: m" >/dev/null 2>&1; RC=$?
    eq "contents commit: refused before any call: $args" 1 "$RC"
done
hc acme/roadmaps docs/milestone-3 docs/ROADMAP-x.md "$WORK/edit.md" "two
lines" >/dev/null 2>&1; RC=$?
eq "contents commit: a message of two lines is refused" 1 "$RC"
eq "  ... and no refused call reached gh" 0 "$(wc -l <"$CLOG" | tr -d ' ')"

# --- the real koto -------------------------------------------------------------------

if [ -z "$REAL_KOTO" ]; then
    echo "SKIP: koto is not on PATH; the real-koto cases need it"
else
    RID=fedcba9876543210fedcba9876543210
    rk() { (cd "$HOME" && bash -c 'set -uo pipefail; PROG=held-lib-test; . "$0"; "$@"' "$LIB" "$@"); }
    J=$(hl hl_held_json acme/widgets 12 acme/widgets#3 docs/topic held)
    printf '%s' "$J" | rk hl_write "$RID" held/acme/widgets/12.json; RC=$?
    eq "real koto: the first write creates fleet-<id> and succeeds" 0 "$RC"
    (cd "$HOME" && koto status "fleet-$RID" >/dev/null 2>&1) && ok "real koto: the record session exists" || bad "real koto: the record session exists"
    # A second shell: a separate bash process lists and reads it back.
    OUT=$(cd "$HOME" && bash -c 'PROG=t; . "$0"; hl_list_held "$1" acme widgets; hl_read "$1" held/acme/widgets/12.json' "$LIB" "$RID")
    eq "real koto: a second shell lists and reads the same entry" "$(printf '%s' "$J" | jq -cS .)
$(printf '%s' "$J" | jq -cS .)" "$OUT"
    printf '%s' "$(hl hl_held_json acme/widgets 12 acme/widgets#3 docs/topic released)" | rk hl_write "$RID" held/acme/widgets/12.json
    eq "real koto: a second write replaces the key" released "$(rk hl_read "$RID" held/acme/widgets/12.json | jq -r .state)"
fi

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
