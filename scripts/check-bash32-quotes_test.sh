#!/usr/bin/env bash
# check-bash32-quotes_test.sh -- scripts/check-bash32-quotes.sh, and what the
# running bash does with each form it reads.
set -uo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
export PYTHONDONTWRITEBYTECODE=1
T=$(mktemp -d "${TMPDIR:-/tmp}/check-bash32-quotes-test.XXXXXX") || exit 1
trap 'case "$T" in */check-bash32-quotes-test.*) rm -rf "$T" ;; esac' EXIT
CASES="$HERE/check-bash32-quotes.cases"
NL=$'\n'
PRELUDE=$(awk -F'\t' '$1 == "prelude" { print $2 }' "$CASES")
echo "bash: $BASH_VERSION"
while IFS=$'\t' read -r kind label text want; do
    case "$kind" in probe|refused|fine) ;; *) continue ;; esac
    text=${text//<NL>/$NL} want=${want//<NL>/$NL}
    printf '%s\n%s\n' "$PRELUDE" "$text" > "$T/f.sh"
    got=$(bash "$T/f.sh" 2>&1)
    hits=$(python3 "$HERE/check-bash32-quotes.py" "$T/f.sh" | sed -n 's/^[^[]*\(\[[a-z-]*\]\).*/\1/p' | sort -u | tr '\n' ' ')
    if [ "$got" = "$want" ]; then r=SAME; else r=DIFF; fi
    printf '%s\t%s\t%s\t%s\n' "$r" "$kind" "$label" "${hits:--}"
    [ "$r" = SAME ] || printf '       want %s\n       got  %s\n' "$want" "$got"
done < "$CASES"
