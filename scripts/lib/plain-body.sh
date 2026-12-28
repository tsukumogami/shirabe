# plain-body.sh -- take the toolkit's own content out of a pull request body.
#
# Sourced, never run. A body the toolkit writes is plain: a description a
# person would write, and nothing that names a tool, a fleet or a run. Bodies
# written before that carried such content, and every writer that rewrites a
# body it owns passes the new body through pb_strip first, so the content
# goes on that writer's next rewrite:
#
#   - a run marker line, `<!-- shirabe-run: ... -->`, in any spacing;
#   - a record line, `<key>=<value>` alone on its line, for the keys topic,
#     exit, outcome, intent, mode, store and run;
#   - the coordination declaration, the quoted block that opens
#     `> This is a **coordination PR**`, up to the end of that quote;
#   - the `## PR Index` and `## Merge Order` sections, from the heading to the
#     next `## ` heading or the end of the body. A heading inside a ``` fence is
#     text like any other: it neither starts nor ends a section.
#
# Trailing blank lines are dropped, and a run of blank lines the removal left
# is closed up to one. Nothing else in the body changes: a line keeps its
# trailing \r, and blank lines no removal touched stay as they were.
#
# Functions:
#   pb_strip <file>   rewrite <file> in place; rc 0, or 1 when it can't be
#                     read or written (the file is left as it was)
#   pb_has_tool_content <file>
#                     rc 0 when <file> carries any of the content above
#
# Requires: bash 3.2+, awk.

PB_AWK='
function tool_line(l) {
    if (l ~ /^[ \t]*<!--[ \t]*shirabe-run:/) return 1
    if (l ~ /^(topic|exit|outcome|intent|mode|store|run)=[^ \t]*[ \t\r]*$/) return 1
    return 0
}
# Each line is matched with any trailing \r taken off, and kept as it came,
# \r included. Blank lines between two kept lines stay as they were, unless
# a line between them was dropped: then they close up to one.
{
    raw = $0; l = $0; sub(/\r$/, "", l)
    if (inquote) {
        if (l ~ /^>/) { dropped = 1; next }
        inquote = 0
    }
    if (l ~ /^> This is a \*\*coordination PR\*\*/) { inquote = 1; dropped = 1; next }
    if (l ~ /^[ \t]*```/) fence = !fence
    if (!fence && l ~ /^## /) {
        insection = (l ~ /^## (PR Index|Merge Order)[ \t]*$/)
        if (insection) { dropped = 1; next }
    }
    if (insection) { dropped = 1; next }
    if (tool_line(l)) { found = 1; dropped = 1; next }
    if (l ~ /^[ \t]*$/) { blanks[++nb] = raw; next }
    if (n > 0 && nb > 0) {
        if (dropped) out[++n] = blanks[1]
        else for (b = 1; b <= nb; b++) out[++n] = blanks[b]
    }
    nb = 0; dropped = 0
    out[++n] = raw
}
END { for (i = 1; i <= n; i++) print out[i] }
'

pb_strip() {
    local f="${1-}" tmp
    [ -f "$f" ] && [ -r "$f" ] || return 1
    tmp="$f.plain.$$"
    awk "$PB_AWK" "$f" >"$tmp" 2>/dev/null && mv -f "$tmp" "$f" && return 0
    rm -f "$tmp"
    return 1
}

pb_has_tool_content() {
    local f="${1-}"
    [ -f "$f" ] || return 1
    # POSIX classes, not \t or \r: inside a grep -E bracket GNU and BSD grep
    # read \t as a backslash and a t, so a record line whose value holds a t
    # (exit=stop) would slip past while PB_AWK, where \t is a tab, strips it.
    grep -Eq '^[[:blank:]]*<!--[[:blank:]]*shirabe-run:|^(topic|exit|outcome|intent|mode|store|run)=[^[:space:]]*[[:space:]]*$|^> This is a \*\*coordination PR\*\*|^## (PR Index|Merge Order)[[:space:]]*$' "$f"
}
