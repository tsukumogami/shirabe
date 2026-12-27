#!/usr/bin/env bash
# plain-body_test.sh -- pb_strip takes the toolkit's own content out of an
# old-shape body and leaves the rest; pb_has_tool_content sees it.
#
# Usage: plain-body_test.sh
# Exit codes: 0 all pass, 1 a failure. bash 3.2.

set -uo pipefail
HERE=$(CDPATH='' cd "$(dirname "$0")" && pwd)
. "$HERE/plain-body.sh"

PASS=0
FAIL=0
ok() { PASS=$((PASS + 1)); printf 'PASS: %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL: %s\n      %s\n' "$1" "${2-}"; }

WORK=$(mktemp -d "${TMPDIR:-/tmp}/plain-body-test.XXXXXX") || exit 1
trap 'rm -rf "$WORK"' EXIT

cat >"$WORK/old.md" <<'EOF'
Adds the export.

Fixes #12.

---

> This is a **coordination PR** for a coordinated effort. It is docs-only and
> merges **last**, once every indexed PR has merged and finalization is complete.
> See `references/coordination-strategy.md`.

topic=export
exit=done
outcome=plan
intent=continue
mode=coordinated
store=github
run=0123456789abcdef0123456789abcdef

## PR Index

- pr-a | acme/a:docs/plans/PLAN-export.md#4 | open | head=abc

## Merge Order

```merge-order
pr-a | pr | after: -
```

## Notes

Keep this. mode=fast is prose, not a record line.

  <!-- shirabe-run: 0123456789abcdef0123456789abcdef -->
EOF
cat >"$WORK/want.md" <<'EOF'
Adds the export.

Fixes #12.

---

## Notes

Keep this. mode=fast is prose, not a record line.
EOF

pb_has_tool_content "$WORK/old.md" && ok "an old-shape body carries tool content" || bad "old body detected"
pb_strip "$WORK/old.md"; RC=$?
if [ "$RC" -eq 0 ] && cmp -s "$WORK/old.md" "$WORK/want.md"; then
    ok "pb_strip drops the marker, record lines, declaration, PR Index and Merge Order, and keeps the rest"
else
    bad "pb_strip" "rc=$RC $(diff "$WORK/want.md" "$WORK/old.md")"
fi
pb_has_tool_content "$WORK/old.md" && bad "a stripped body carries no tool content" || ok "a stripped body carries no tool content"

# A record line alone, with a t in its value and no marker beside it: the
# detector must see it under GNU and BSD grep, as PB_AWK strips it.
for line in 'exit=stop' 'topic=export' 'intent=continue'; do
    printf 'Body.\n\n%s\n' "$line" >"$WORK/rec.md"
    pb_has_tool_content "$WORK/rec.md" && ok "a lone $line line is tool content" || bad "lone $line not detected"
    printf 'Body.\r\n\r\n%s\r\n' "$line" >"$WORK/rec.md"
    pb_has_tool_content "$WORK/rec.md" && ok "a lone CRLF $line line is tool content" || bad "lone CRLF $line not detected"
done
printf 'Body.\n\nexit=st op\n' >"$WORK/rec.md"
pb_has_tool_content "$WORK/rec.md" && bad "a value with a space is prose, not a record line" || ok "a value with a space is prose, not a record line"

printf 'Plain body.\n\nSecond paragraph.\n' >"$WORK/plain.md"
cp "$WORK/plain.md" "$WORK/plain.want"
pb_strip "$WORK/plain.md"
cmp -s "$WORK/plain.md" "$WORK/plain.want" && ok "a plain body is unchanged" || bad "plain body changed" "$(cat "$WORK/plain.md")"
printf 'One.\r\n\r\n\r\nTwo.\r\nintent=stop\r\n\r\nThree.\r\n' >"$WORK/crlf.md"
printf 'One.\r\n\r\n\r\nTwo.\r\n\r\nThree.\r\n' >"$WORK/crlf.want"
pb_strip "$WORK/crlf.md"
cmp -s "$WORK/crlf.md" "$WORK/crlf.want" \
    && ok "CRLF lines keep their \\r, and blank lines no removal touched stay" \
    || bad "crlf" "$(od -c "$WORK/crlf.md" | head -4)"
# A heading inside a ``` fence is text like any other: it neither starts nor
# ends a section.
printf 'Use it so:\n\n```text\n## PR Index\n\n- a\n```\n\nEnd.\n' >"$WORK/fence.md"
cp "$WORK/fence.md" "$WORK/fence.want"
pb_strip "$WORK/fence.md"
cmp -s "$WORK/fence.md" "$WORK/fence.want" \
    && ok "a dropped heading quoted in a fence is kept, fence and all" \
    || bad "a quoted heading" "$(cat "$WORK/fence.md")"
printf 'One.\n\n## Merge Order\n\n```text\n## Not a heading\n```\n\nold\n\n## Notes\n\nTwo.\n' >"$WORK/inner.md"
printf 'One.\n\n## Notes\n\nTwo.\n' >"$WORK/inner.want"
pb_strip "$WORK/inner.md"
cmp -s "$WORK/inner.md" "$WORK/inner.want" \
    && ok "a dropped section goes whole, with a fence that quotes a heading" \
    || bad "a fence in a dropped section" "$(cat "$WORK/inner.md")"
pb_strip "$WORK/missing.md"; RC=$?
[ "$RC" -eq 1 ] && ok "a missing file is rc 1" || bad "missing file" "rc=$RC"

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
