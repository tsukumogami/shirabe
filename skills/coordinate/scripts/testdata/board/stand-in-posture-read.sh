#!/usr/bin/env bash
# Stand-in posture-read.sh, copied beside the scripts under test in a
# localized plugin tree. Prints $BT_STATE/posture (a posture token) and exits
# with $BT_STATE/posture.rc; logs its arguments to $BT_STATE/posture.calls.
# Given --detail FILE, writes $BT_STATE/posture.json there ({} when absent).
printf '%s\n' "$*" >> "$BT_STATE/posture.calls"
[ -f "$BT_STATE/posture.rc" ] && exit "$(cat "$BT_STATE/posture.rc")"
while [ $# -gt 0 ]; do
    case "$1" in
        --detail) if [ -f "$BT_STATE/posture.json" ]; then cp "$BT_STATE/posture.json" "$2"; else echo '{}' > "$2"; fi; shift 2 ;;
        *) shift ;;
    esac
done
cat "$BT_STATE/posture"
