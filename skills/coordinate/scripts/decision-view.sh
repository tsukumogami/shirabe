#!/usr/bin/env bash
# decision-view.sh -- koto's view of the decision rows a table shows a person.
#
# Usage: decision-view.sh < rows.json
#
# Reads a JSON array of Decisions entries (each with the record's `source`)
# and prints the array the reconcile report and the progress table render.
# An entry held by a question (state-schema.jq's d_identity) keeps its state
# and its wording in koto, not the record, so for each such row:
#   - one `koto decisions history <identity>`: a question koto shows closed
#     (answered or withdrawn) waits on nobody, so its row is dropped, whatever
#     its state or target; an answer still owed a settle is the settle check's
#     to report (decision-next --owed), not a table row;
#   - for a row still open and escalated to `a person`, one
#     `koto decisions content read <identity>`: its first option is the
#     recommendation (`options[0].label`, `.reason`); a need gives `need` and
#     `needed` instead.
# A read that fails, or content with no wording, keeps the row with
# `wording: "unread"`, so the table says koto couldn't be read rather than
# printing an empty option. Every row gains `identity` ("" when no question
# holds it) and `wording` (`record`, `koto` or `unread`); a row no question
# holds is otherwise passed through unchanged and costs no koto call.
#
# Wording a table can't show is treated as unread too: a word shaped like a
# commit hash (progress-view refuses a table holding one) keeps the row with
# `wording: "unread"` rather than refusing the table over one row.
#
# Cost: one koto read per question-held row, a second for an open one
# escalated to a person; a row no question holds costs none. Each read names
# one question, but koto answers it by reading every session in its local
# store (its decisions index scan), so a read grows with the store; seconds,
# on a store of thousands of sessions.
#
# Exit 0 with the array on stdout; 2 when stdin is not a JSON array; 64 usage.
# Requires: bash 3.2+, jq, koto (KOTO_BIN overrides), state-schema.jq beside
# this file.
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
KOTO=${KOTO_BIN:-koto}
die() { echo "decision-view: $*" >&2; exit 2; }
[ $# -eq 0 ] || { echo "usage: decision-view.sh < rows.json" >&2; exit 64; }

T=$(mktemp -d "${TMPDIR:-/tmp}/decision-view.XXXXXX") || die "cannot make a scratch directory"
trap 'rm -rf "$T"' EXIT
cat > "$T/rows.json" || die "cannot read stdin"
jq -e 'type == "array"' "$T/rows.json" > /dev/null 2> "$T/jq.err" || die "stdin is not a JSON array of decision rows"
jq -c -L "$HERE" 'include "state-schema"; .[] | . + {identity: d_identity, wording: "record"}' "$T/rows.json" > "$T/in.lines" \
    || die "cannot read the rows' question identities"

: > "$T/out.lines"
while IFS= read -r row; do
    id=$(jq -r '.identity' <<< "$row")
    if [ -z "$id" ]; then printf '%s\n' "$row" >> "$T/out.lines"; continue; fi
    # koto's stderr is kept in a file and not shown: an unread row says so in
    # the table, which is where a reader looks.
    if ! "$KOTO" decisions history "$id" > "$T/history.json" 2> "$T/koto.err" \
        || ! jq -e 'has("open")' "$T/history.json" > /dev/null 2>> "$T/koto.err"; then
        jq -c '. + {wording: "unread"}' <<< "$row" >> "$T/out.lines"; continue
    fi
    [ "$(jq -r '.open' "$T/history.json")" = false ] && continue
    if [ "$(jq -r '.target // ""' <<< "$row")" != "a person" ]; then printf '%s\n' "$row" >> "$T/out.lines"; continue; fi
    if "$KOTO" decisions content read "$id" > "$T/content.json" 2> "$T/koto.err" \
        && jq -c --argjson r "$row" '
            def text: if type == "string" then gsub("[\r\n]+"; " ") | gsub("^ +| +$"; "") else "" end;
            def hashy: [scan("(?<![0-9A-Za-z])[0-9a-f]{7,40}(?![0-9A-Za-z])")] | any(.[]; test("[0-9]") and test("[a-f]"));
            if any(.need, .needed, (.options // [])[0].label, (.options // [])[0].reason; text | hashy) then error("wording the table refuses")
            elif (.need | text) != "" and (.needed | text) != "" then
                $r + {wording: "koto", need: (.need | text), needed: (.needed | text)}
            elif ((.options // [])[0] // {}) as $o | ($o.label | text) != "" and ($o.reason | text) != "" then
                $r + {wording: "koto", recommendation: (.options[0].label | text), reason: (.options[0].reason | text)}
            else error("no wording") end' "$T/content.json" >> "$T/out.lines" 2>> "$T/koto.err"; then
        continue
    fi
    jq -c '. + {wording: "unread"}' <<< "$row" >> "$T/out.lines"
done < "$T/in.lines"
jq -s -c . "$T/out.lines" || die "cannot assemble the rows"
