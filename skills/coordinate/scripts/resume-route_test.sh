#!/usr/bin/env bash
# resume-route_test.sh -- resume-route.sh exits with the code of the event
# wait's edge wrote as resume_event.
#
# Covers: each event wait takes has its own code from 10 up; a failure with a
# unit exits 24 and one with a blank or missing unit 25; a missing
# resume_event, or one that names no event, exits 3; a koto read that fails
# for a key the session holds exits 2; a malformed session name exits 64.
# coordinate-template-structure_engine_test.sh pins the codes to the
# template's resume_read arms.
#
# Runs offline on a koto stand-in that answers context reads from files.
# Usage: bash skills/coordinate/scripts/resume-route_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/testdata/test-lib.sh"

# The stand-in: `context get S <key>` prints $T/keys/<key>, or fails as koto
# does for a missing key; with $T/broken present every get fails while
# `context exists` still says the key is there.
mkdir -p "$T/keys"
cat > "$T/stand-in-koto" <<EOF
#!/usr/bin/env bash
case "\$1 \$2" in
    "context get") [ -e "$T/broken" ] && { echo "koto: store unreachable" >&2; exit 1; }
        [ -f "$T/keys/\$4" ] && cat "$T/keys/\$4" && exit 0; echo "no such key" >&2; exit 1 ;;
    "context exists") [ -f "$T/keys/\$4" ] ;;
    *) exit 9 ;;
esac
EOF
chmod +x "$T/stand-in-koto"

route() { # route <event|-> [unit|-]: the exit code for what the edge wrote
    rm -f "$T/keys/"*
    [ "$1" = - ] || printf '%s' "$1" > "$T/keys/resume_event"
    [ "${2:--}" = - ] || printf '%s' "$2" > "$T/keys/resume_unit"
    KOTO_BIN="$T/stand-in-koto" bash "$HERE/resume-route.sh" --session coordinate-roadmap-x-20260926T070000Z 2> "$T/err"
    echo $?
}

echo "== each event has its own code =="
WANT="report:10 progress:11 leg:12 quiet:13 decision:14 deferral:15 merged:16 misbehavior:17 retire:18 off-path:19 answer:20 evidence:21 raise:22 landed:23 resume:26 moved:27 redispatch:28 end:29 checks:30 director-hold:31"
GOT=
for pair in $WANT; do GOT="$GOT ${pair%%:*}:$(route "${pair%%:*}")"; done
eq "every event but failure exits its code" "$WANT" "${GOT# }"

echo "== a failure routes on its unit =="
eq "a failure with a unit exits 24" 24 "$(route failure MV2)"
eq "a failure whose unit is blank exits 25" 25 "$(route failure '  ')"
eq "a failure whose unit is empty exits 25" 25 "$(route failure '')"
eq "a failure with no unit written exits 25" 25 "$(route failure -)"

echo "== what no arm routes =="
eq "no resume_event exits 3" 3 "$(route -)"
eq "a resume_event naming no event exits 3" 3 "$(route reportx)"
: > "$T/broken"
eq "a resume_event the store holds but can't give exits 2" 2 "$(route report)"
rm -f "$T/broken"
KOTO_BIN="$T/stand-in-koto" bash "$HERE/resume-route.sh" --session 'bad name' 2>/dev/null
eq "a malformed session name is usage" 64 $?

done_tests resume-route
