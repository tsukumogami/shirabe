# held-testlib.sh -- stand-ins the held/ suites share. Sourced by a test,
# never run.
#
#   held_koto_stub <bin-dir>
#       Write a file-backed `koto` into <bin-dir>. Sessions are directories
#       under $KST/sessions (the caller exports KST); a context key is a file
#       under the session's ctx/. It answers status, init, context add (from
#       stdin), exists, get, remove and list --prefix, the calls held-lib.sh,
#       fleet-id.sh and the scripts under test make. Every init and add is
#       logged to $KST/ops as `init <session>` or `add <session> <key>`, and
#       every remove as `remove <session> <key>`. Every call, whatever it
#       is, is logged to $KST/calls as its arguments, one line each.
#
#   held_seed <session> <key> <value>
#       Store a context key directly, as a session that already holds it.
#
#   held_record <fleet-id> <owner/repo> <number> <branch> [<state>]
#       Seed one held/ entry in the fleet's record (state defaults to held).
#
# Requires: bash 3.2+, jq.

held_koto_stub() {
    cat >"$1/koto" <<'STUB'
#!/usr/bin/env bash
d="$KST/sessions"
mkdir -p "$d"
echo "$*" >>"$KST/calls"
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
        if [ "${5-}" = --from-file ]; then cat "$6" >"$tmp"; else cat >"$tmp"; fi
        mv -f "$tmp" "$d/$3/ctx/$4"
        echo "add $3 $4" >>"$KST/ops" ;;
    "context exists") [ -f "$d/$3/ctx/$4" ] ;;
    "context remove")
        [ -f "$d/$3/ctx/$4" ] || exit 0
        rm -f "$d/$3/ctx/$4"
        echo "remove $3 $4" >>"$KST/ops" ;;
    "context get") [ -f "$d/$3/ctx/$4" ] || exit 3; cat "$d/$3/ctx/$4" ;;
    "context list")
        p=""; [ "${4-}" = --prefix ] && p="$5"
        [ -d "$d/$3/ctx" ] || { echo '[]'; exit 0; }
        (cd "$d/$3/ctx" && find . -type f ! -name '*.tmp.*' | sed 's#^\./##') \
            | awk -v p="$p" 'index($0, p) == 1' | LC_ALL=C sort | jq -R . | jq -sc . ;;
    *) exit 64 ;;
esac
STUB
    chmod +x "$1/koto"
}

held_seed() {
    mkdir -p "$KST/sessions/$1/ctx/$(dirname "$2")"
    printf '%s' "$3" >"$KST/sessions/$1/ctx/$2"
}

held_record() {
    local owner="${2%%/*}" repo="${2#*/}"
    held_seed "fleet-$1" "held/$owner/$repo/$3.json" \
        "$(jq -nc --arg r "$2" --argjson n "$3" --arg b "$4" --arg s "${5:-held}" \
            '{branch: $b, issue: null, number: $n, plan: null, repo: $r, state: $s}')"
}
