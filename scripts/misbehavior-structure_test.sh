#!/usr/bin/env bash
#
# misbehavior-structure_test.sh - holds where a misbehavior finding may be
# written from. It fails when:
#
#   - a script other than scripts/misbehavior.sh writes a GitHub issue and
#     names the misbehavior-finding label (a script being any code or
#     workflow file: .sh, .bash, .jq, .py, .js, .ts, .go, .rs, .yml, .yaml);
#   - scripts/misbehavior.sh calls `koto decisions record` anywhere but its
#     koto_record function, or calls koto_record anywhere but its answer and
#     ask (--record) modes;
#   - any other script records a `source ask` or `source account` judgment.
#
# Test files (*_test.sh and scripts/lib/misbehavior-testlib.sh) are left out:
# their stubs and fixtures write issues on purpose.
#
# Usage:
#   bash scripts/misbehavior-structure_test.sh            check this clone,
#       then plant each violation in a scratch copy and check that it fails
#   bash scripts/misbehavior-structure_test.sh --root DIR check DIR only
# Exit codes: 0 holds (and, with no flag, every planted violation failed);
# 1 a violation, or a planted one that wasn't caught; 2 setup failed.

set -uo pipefail
. "$(dirname "$0")/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)

# check <root>: print one `violation: ...` line per violation; 1 when any.
check() {
    local root=$1 f rel bad=0 mb="$1/scripts/misbehavior.sh"
    [ -f "$mb" ] || { echo "violation: no scripts/misbehavior.sh under $root"; return 1; }
    while IFS= read -r f; do
        rel=${f#"$root"/}
        case "$rel" in
            scripts/misbehavior.sh|*_test.sh|scripts/lib/misbehavior-testlib.sh) continue ;;
        esac
        if grep -q 'misbehavior-finding' "$f" \
            && grep -Eq 'gh[[:space:]]+issue[[:space:]]+(create|edit|comment|close|reopen)|gh[[:space:]]+api[^#]*(-X|--method)[[:space:]]*(POST|PATCH|PUT)|(POST|PATCH)[^#]*issues' "$f"; then
            echo "violation: $rel writes an issue and names the misbehavior-finding label"
            bad=1
        fi
        if grep -q 'decisions record' "$f" && grep -Eq 'source (ask|account)' "$f"; then
            echo "violation: $rel records a source ask or source account judgment"
            bad=1
        fi
    done < <(find "$root" -type d \( -name .git -o -name node_modules -o -name target \) -prune -o -type f \
        \( -name '*.sh' -o -name '*.bash' -o -name '*.jq' -o -name '*.py' -o -name '*.js' -o -name '*.ts' \
           -o -name '*.go' -o -name '*.rs' -o -name '*.yml' -o -name '*.yaml' \) -print)

    # Inside misbehavior.sh: the function each code line sits in, by the
    # `name() {` line that opens it and the `}` in column one that ends it.
    awk '
        /^[[:space:]]*#/ { next }
        /^[A-Za-z_][A-Za-z0-9_]*\(\) *\{/ { fn = $1; sub(/\(\).*/, "", fn); next }
        /^\}/ { fn = ""; next }
        /decisions record/ && fn != "koto_record" {
            printf "violation: misbehavior.sh line %d calls koto decisions record outside koto_record\n", NR }
        /(^|[^A-Za-z0-9_])koto_record([^A-Za-z0-9_(]|$)/ && fn != "mode_answer" && fn != "mode_ask" {
            printf "violation: misbehavior.sh line %d calls koto_record outside the answer and ask modes\n", NR }
    ' "$mb" >"$T/mb.out"
    if [ -s "$T/mb.out" ]; then cat "$T/mb.out"; bad=1; fi
    return $bad
}

T=$(mktemp -d "${TMPDIR:-/tmp}/misbehavior-structure-test.XXXXXX") || { echo "no temporary directory" >&2; exit 2; }
ktg_on_exit 'rm -rf "$T"'

if [ "${1:-}" = --root ]; then
    [ $# -eq 2 ] && [ -d "$2" ] || { echo "usage: misbehavior-structure_test.sh [--root DIR]" >&2; exit 2; }
    check "$(cd "$2" && pwd)"
    exit $?
fi
[ $# -eq 0 ] || { echo "usage: misbehavior-structure_test.sh [--root DIR]" >&2; exit 2; }

PASS=0 FAIL=0
ok() { PASS=$((PASS + 1)); echo "ok   $1"; }
bad() { FAIL=$((FAIL + 1)); echo "FAIL $1"; [ $# -lt 2 ] || printf '%s\n' "$2" | sed 's/^/     /'; }

ROOT=$(cd "$HERE/.." && pwd)
if out=$(check "$ROOT"); then ok "this clone: only misbehavior.sh writes findings, and only its answer and ask record"
else bad "this clone" "$out"; fi

# planted <name> <want> <setup...>: a scratch root holding this clone's
# misbehavior.sh, changed by the setup command; the check must fail with a
# violation line containing <want>.
planted() {
    local name=$1 want=$2 r
    shift 2
    r="$T/$name"
    mkdir -p "$r/scripts" || exit 2
    cp "$HERE/misbehavior.sh" "$r/scripts/misbehavior.sh" || exit 2
    "$@" "$r" || exit 2
    if out=$(check "$r"); then bad "planted $name: the check passed"; return; fi
    case "$out" in
        *"$want"*) ok "planted $name: fails" ;;
        *) bad "planted $name: the wrong violation" "$out" ;;
    esac
}

other_writer() {
    printf '#!/bin/sh\ngh issue create --repo acme/widgets --label misbehavior-finding --title x --body y\n' >"$1/scripts/other.sh"
}
other_api_writer() {
    mkdir -p "$1/skills/demo/scripts" || return 1
    printf '#!/bin/sh\nLABEL=misbehavior-finding\ngh api -X POST repos/acme/widgets/issues --input new.json\n' \
        >"$1/skills/demo/scripts/file.sh"
}
other_recorder() {
    printf '#!/bin/sh\nkoto decisions record "$S" --kind judgment --subject "what=source account $F" --reason x\n' \
        >"$1/scripts/other.sh"
}
record_elsewhere() {
    awk '{ print } /^mode_open\(\) \{/ { print "    koto decisions record \"$S\" --kind judgment --reason x" }' \
        "$1/scripts/misbehavior.sh" >"$1/mb.tmp" && mv "$1/mb.tmp" "$1/scripts/misbehavior.sh"
}
call_elsewhere() {
    awk '{ print } /^mode_open\(\) \{/ { print "    koto_record \"$S\" \"source ask x\" \"$T/r\"" }' \
        "$1/scripts/misbehavior.sh" >"$1/mb.tmp" && mv "$1/mb.tmp" "$1/scripts/misbehavior.sh"
}
planted gh-issue-create "scripts/other.sh writes an issue" other_writer
planted gh-api-post "skills/demo/scripts/file.sh writes an issue" other_api_writer
planted other-recorder "scripts/other.sh records a source ask or source account" other_recorder
planted record-outside "calls koto decisions record outside koto_record" record_elsewhere
planted call-outside "calls koto_record outside the answer and ask modes" call_elsewhere

echo "misbehavior-structure_test: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
