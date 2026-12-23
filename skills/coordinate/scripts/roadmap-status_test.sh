#!/usr/bin/env bash
# roadmap-status_test.sh -- roadmap-status.sh, the write-back of a landed
# feature's Status and Delivered line to the roadmap as a pull request, and
# the record's row that says it is pending.
#
# Covers: --unit opens a pull request from a new branch whose only change to
# the roadmap is the feature's Status (Done), its Delivered line (added after
# it, or replacing one), its Needs line and its own Progress field (gone),
# with the populate run on it, every Outcome line in the file left as it
# was; on an item with milestone fields, a two-line Outcome kept byte for byte while a wrapped
# Needs and an earlier Delivered go with their wrapped lines; the Side effects row it writes and
# the entry that tells it; --list; a second --unit refused while one is
# pending; --confirm refused (1) while the roadmap on the default branch
# doesn't read Done, then removing the row once it reads an annotated
# `Done -- shipped in #12`; --drop removing it with the reason; a text with
# backslashes, &, % and regex characters written exactly; a CRLF roadmap
# keeping CRLF; the roadmap read at the default branch's head commit, which
# the branch starts from; refusals: a tag that isn't a feature (a prefixed
# tag with a letter suffix reaching that check), one already Done, one
# reading `Done -- shipped` or Dropped, a discipline scope, a malformed tag,
# a text over two lines or with a carriage return; nothing is ever merged.
#
# On a roadmap/v2 (milestone) roadmap (docs/designs/DESIGN-milestone-verdicts.md):
# --unit opens nothing, writes a verdict-owed row whose Who is the holding's
# topic or none, prints `verdict-owed TAG`, and run again writes nothing; it
# refuses a tag that isn't a milestone and a milestone already Done, and a
# pending feature-style row doesn't hold it back. --verdict for a verified
# verdict opens one pull request whose diff sets Done, drops Needs, adds the
# new work to Delivered and appends the Progress line with the entry's URL and
# hash, carries the entry in its body, writes a milestone-done row and is never
# merged; for changes needed the diff is the Progress line alone and the row
# milestone-verdict; --list names each row's Action; a second edit while one
# is pending is refused; --confirm checks per Action (Done, or the entry URL
# in Progress), exits 1 until main shows it, then clears the row and the
# verdict-owed row; confirming a changes-needed row writes a rework row
# (Who `verdict <id>`, the not-held clauses and the Changes needed line) and
# is refused when the comment changed since its Progress line hashed it;
# --drop keeps the verdict owed; the same entry, already posted on the dropped
# pull request, is refused after it, and the verdict written again as a new
# entry opens a new edit. Refused with nothing opened: no verdict-owed row, an entry
# check-verdict refuses, verified with follow-ups and no --follow-ups,
# --follow-ups on another verdict, a checker naming the holding worker, a
# checker or Work checked value outside its shape, an entry over 16 KiB, an
# entry of another kind, a Source naming another roadmap, a Source commit main doesn't contain,
# Evidence on main that differs from the Evidence at Source, a Changes
# needed line the rework row couldn't hold, and a TAG outside the
# heading-tag grammar. --follow-ups: a verified-with-follow-ups verdict adds
# each new section after the last milestone, Not started, and replaces an
# amended milestone's Outcome, Evidence and Left open with a Progress line
# naming the amendment, in the one pull request that sets Done; refused: a
# new tag already used, a new follow-up with no section, an amend of a tag
# the roadmap lacks, a section missing a field, a section the verdict
# doesn't name, a home path or a control character in the file, and a file
# over 32 KiB. --reopen: a failure against a Done milestone opens one pull
# request whose diff is MV1's Status back to In progress and the reopen
# Progress line with the entry's URL and hash, carries the entry in its body,
# writes a milestone-reopen row, prints the held dependent and is never
# merged; refused with nothing opened: a milestone not Done, a clause out of
# range, an entry of another kind, a bad TAG, a feature roadmap, and a second
# failure while the edit is pending. --confirm on it exits 1 while main reads Done or
# reads In progress with no reopen line, refuses a comment changed since its
# line hashed it, then writes a rework row (Who `failure <id>`, `Evidence
# clause <n> failed: ...`, a 600-byte report cut to 600 bytes); --drop clears
# it and the failure written again reopens. Once the roadmap moved to
# docs/roadmaps/done/, --confirm reads it there and clears the verdict-owed
# row, and with the roadmap at neither path exits 2 naming both.
#
# A milestone with a recorded issue: --confirm syncs it after removing the
# row and prints its line before the session's name: a verified (Done)
# verdict leaves the merge-closed issue unchanged, Dropped makes it not
# planned, Done with the issue open closes it as completed, and a
# changes-needed verdict and a reopen reopen it. A failed sync prints
# issue-sync-failed with the command that redoes it, and the exit code is
# the one the confirmation had.
#
# With held pull requests on and MV1's issue held by the fleet's draft:
# --confirm commits MV1's Status line onto the held branch (one contents
# commit, no pull request opened, only that line changed), marks the draft
# ready, prints held-edit and exits 1 with no issue write, and run again
# commits nothing; a change outside MV1's section exits 3 with one next=; a
# cross-repository head, or one held-read.sh doesn't read as mine, is 65;
# once the held pull request merged it clears the verdict-owed row with no
# pending row and syncs the issue; held off, or a milestone the record
# doesn't hold, is unchanged.
#
# Every verdict and failure is a session entry (state-entry.sh --on none),
# given as --entry N and posted on the pull request its edit opens, whose
# comment the Progress line cites; roadmap-status-entry_test.sh covers that
# post's failures and retries. The record is the run's session's; nothing is
# read from or written to a record issue.
#
# Usage: bash skills/coordinate/scripts/roadmap-status_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH"
. "$HERE/testdata/test-lib.sh"
# state-entry.sh posts on an item only when its repository opts in to
# workflow content; acme/widgets does here, through the reader's stand-in.
printf '#!/usr/bin/env bash\necho include\n' > "$T/pr-content-reader"
export STATE_ENTRY_PR_CONTENT_READER="$T/pr-content-reader"
RS="$HERE/roadmap-status.sh"
RA="$HERE/state-entry.sh"

# A stand-in shirabe: `roadmap populate <file>` is logged and leaves the file
# as it is, so the test sees exactly the three lines the script changes. A file
# with a `Table:` line has that line regenerated from the milestones' Status
# lines, as the real one regenerates the table and graph; $T/populate.fail
# makes it fail.
mkdir -p "$T/bin"
cat > "$T/bin/shirabe" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$T/shirabe.calls"
[ "\${1-} \${2-}" = "roadmap populate" ] || { echo "stand-in shirabe: unexpected call: \$*" >&2; exit 9; }
[ -f "\${3-}" ] || { echo "stand-in shirabe: no such roadmap: \${3-}" >&2; exit 2; }
[ ! -e "$T/populate.fail" ] || { echo "populate failed" >&2; exit 2; }
grep -q '^Table:' "\$3" || exit 0
awk 'NR == FNR { if (/^### /) t = substr(\$2, 1, length(\$2) - 1); if (/^\*\*Status:\*\* / && t != "") { s = s " " t "=" substr(\$0, 13); t = "" } next }
     /^Table:/ { print "Table:" s; next } { print }' "\$3" "\$3" > "\$3.new" && mv "\$3.new" "\$3"
EOF
chmod +x "$T/bin/shirabe"
# A stand-in date: roadmap-status.sh dates a verdict-owed row with
# `date -u +%Y-%m-%d` and the cases compare it with TODAY, so a run that
# crossed midnight UTC between the two failed them. That one form answers
# the day the suite started; every other call goes to the real date.
REAL_DATE=$(command -v date)
cat > "$T/bin/date" <<EOF
#!/usr/bin/env bash
[ "\$*" = "-u +%Y-%m-%d" ] && { echo $("$REAL_DATE" -u +%Y-%m-%d); exit 0; }
exec "$REAL_DATE" "\$@"
EOF
chmod +x "$T/bin/date"
PATH="$T/bin:$PATH"

ROADMAP=docs/roadmaps/ROADMAP-plugin-system.md
# An ordinary issue, no record: the pull requests a test opens number from 8.
issue7() { db '.issues += [{repo: "acme/widgets", number: 7, title: "the plugin tracker", body: "", state: "open", author: "alice", editor: null}]'; }
roadmap_text() { # roadmap_text <feature 2 status>
    printf -- '---\nstatus: Active\n---\n\n# ROADMAP: plugins\n\n## Features\n\n### Feature 1: the loader\n**Dependencies:** None\n**Status:** Done\n**Outcome:** acme/widgets#3\n\nThe loader.\n\n### Feature 2: the registry\n**Needs:** `needs-design` -- the registry shape\n**Dependencies:** Feature 1\n**Status:** %s\n**Functional outcome:** A plugin is found by name.\n\nThe registry.\n\n### Feature 3: the docs\n**Dependencies:** Feature 2\n**Status:** Not started\n\n## Progress\n\nFeature 1 is done.\n' "$1"
}
SR=coordinate-roadmap-plugin-system-20260926T070000Z
export RS_SESSION=$SR
seed() {
    db_init
    issue7
    db '.files["acme/widgets"]["main:docs/roadmaps/ROADMAP-plugin-system.md"] = $r' --arg r "$(roadmap_text "In progress")"
    seed_session "$SR" "$(record_json roadmap plugin-system)"
}
RM=(--scope roadmap --name plugin-system --repo "$REPO")
W=("${RM[@]}" --skip-session-checks)
live() { session_state "$SR"; }
# posted <n>: the comment URL entry N was posted at.
posted() { koto context get "$SR" "record/posted/$(printf '%06d' "$1")" 2>/dev/null; }
record_issue_calls() { grep -E 'issue (view|edit|create|close)|issues/[0-9]+/comments' "$GH_DB.calls"; }
on_branch() { jq -r --arg b "$1" '.files["acme/widgets"][$b + ":docs/roadmaps/ROADMAP-plugin-system.md"] // empty' "$GH_DB"; }

echo "== open =="
seed
OUT=$(bash "$RS" "${W[@]}" --unit "Feature 2" --outcome "acme/widgets#12 and #14, the registry and its docs" 2>"$T/err"); rc=$?
eq "the roadmap pull request is opened" "0 https://github.com/acme/widgets/pull/8" "$rc $OUT"
PRB=$(jq -r '.prs[] | select(.number == 8) | .headRefName' "$GH_DB")
case "$PRB" in coordinate/roadmap-status-feature-2-[0-9]*) ok "  ... from a new coordinate/roadmap-status branch" ;; *) bad "  ... from a new coordinate/roadmap-status branch" "$PRB" ;; esac
eq "  ... against the default branch, not a draft" "main false" "$(jq -r '.prs[] | select(.number == 8) | "\(.baseRefName) \(.isDraft)"' "$GH_DB")"
eq "  ... titled for the feature" "docs(roadmap): record Feature 2, the registry, as done" "$(jq -r '.prs[] | select(.number == 8) | .title' "$GH_DB")"
plain_body "  ... a plain body: no tool, coordinator, opener, entry or hash" 8
jq -r '.prs[] | select(.number == 8) | .body' "$GH_DB" | grep -qx -- '---' && ok "  ... its body has a Part 1 and a single separator" || bad "  ... its body has a Part 1 and a single separator"
diff <(roadmap_text "In progress") <(on_branch "$PRB") > "$T/d"
eq "only Feature 2's Needs and Status lines change, and a Delivered line is added" \
    "$(printf '%s\n' '17d16' '< **Needs:** `needs-design` -- the registry shape' '19c18,19' '< **Status:** In progress' '---' '> **Status:** Done' '> **Delivered:** acme/widgets#12 and #14, the registry and its docs')" "$(cat "$T/d")"
grep -q '^roadmap populate ROADMAP-plugin-system.md$' "$T/shirabe.calls" && ok "the generated sections are regenerated" || bad "the generated sections are regenerated" "$(cat "$T/shirabe.calls" 2>/dev/null)"
eq "main is untouched" "$(roadmap_text "In progress")" "$(jq -r '.files["acme/widgets"]["main:docs/roadmaps/ROADMAP-plugin-system.md"]' "$GH_DB")"
grep -qE 'pr merge|/merges|pulls/[0-9]+/merge' "$GH_DB.calls" && bad "nothing is merged" "$(calls)" || ok "nothing is merged"
eq "no record issue is read or written" "" "$(record_issue_calls)"
eq "the record holds the pending row" "roadmap-status|Feature 2 [#8](https://github.com/acme/widgets/pull/8)|the roadmap on main reads Feature 2 Done" \
    "$(live | jq -r '.side_effects[0] | "\(.action)|\(.target)|\(.how_to_confirm)"')"
eq "--list reads it" '[{"unit":"Feature 2","pull_request":"[#8](https://github.com/acme/widgets/pull/8)"}]' \
    "$(bash "$RS" "${RM[@]}" --list | jq -c 'map({unit, pull_request})')"
bash "$RA" "${RM[@]}" --list | jq -e '.[-1].kind == "roadmap-status" and (.[-1].text | test("Feature 2 landed"))' >/dev/null \
    && ok "an entry tells it" || bad "an entry tells it" "$(bash "$RA" "${RM[@]}" --list)"

echo "== one at a time =="
bash "$RS" "${W[@]}" --unit "Feature 3" --outcome x >/dev/null 2>"$T/err"; eq "a second roadmap pull request is refused while one is pending" 65 $?
grep -q 'already pending' "$T/err" && ok "  ... saying which" || bad "  ... saying which" "$(cat "$T/err")"

echo "== confirm =="
bash "$RS" "${W[@]}" --confirm "Feature 2" >/dev/null 2>"$T/err"; eq "--confirm while main doesn't read Done is 1" 1 $?
eq "  ... and leaves the row" 1 "$(live | jq '.side_effects | length')"
db '.files["acme/widgets"]["main:docs/roadmaps/ROADMAP-plugin-system.md"] = $r' --arg r "$(roadmap_text 'Done -- shipped in #12')"
bash "$RS" "${W[@]}" --confirm "Feature 2" >/dev/null 2>"$T/err"; eq "--confirm once main reads Done -- shipped in #12" 0 $?
eq "  ... removes the row" 0 "$(live | jq '.side_effects | length')"
bash "$RS" "${W[@]}" --confirm "Feature 2" >/dev/null 2>"$T/err"; eq "  ... and a second confirm finds nothing pending" 65 $?

echo "== drop =="
seed
bash "$RS" "${W[@]}" --unit "Feature 2" --outcome "acme/widgets#12" >/dev/null 2>&1
bash "$RS" "${W[@]}" --drop "Feature 2" --reason "the pull request was closed; the feature needs one more fix" >/dev/null 2>"$T/err"; eq "--drop removes the row" "0 0" "$? $(live | jq '.side_effects | length')"
bash "$RA" "${RM[@]}" --list | jq -e '.[-1].text | test("dropped: the pull request was closed")' >/dev/null && ok "  ... and the entry gives the reason" || bad "  ... and the entry gives the reason"

echo "== Delivered replaced, not doubled; Outcome kept =="
seed
db '.files["acme/widgets"]["main:docs/roadmaps/ROADMAP-plugin-system.md"] |= sub("\\*\\*Status:\\*\\* In progress"; "**Status:** In progress\n**Outcome:** the promise\n**Delivered:** an old note")'
bash "$RS" "${W[@]}" --unit "Feature 2" --outcome "acme/widgets#12" >/dev/null 2>"$T/err"; eq "opened" 0 $?
PRB=$(jq -r '.prs[] | select(.number == 8) | .headRefName' "$GH_DB")
eq "one Delivered line, the new one" "**Delivered:** acme/widgets#12" "$(on_branch "$PRB" | sed -n '/^### Feature 2/,/^### Feature 3/p' | grep '^\*\*Delivered')"
eq "  ... and the Outcome line as it was" "**Outcome:** the promise" "$(on_branch "$PRB" | sed -n '/^### Feature 2/,/^### Feature 3/p' | grep '^\*\*Outcome')"

echo "== wrapped fields on a feature roadmap =="
db_init
issue7
V2=$(printf -- '---\nschema: roadmap/v1\nstatus: Active\n---\n\n# ROADMAP: plugins\n\n## Features\n\n### PS1: the loader\n**Outcome:** A plugin author installs a plugin by name\nand it loads on the next start.\n**Evidence:**\n- an author outside the team installs one\n**Needs:** `needs-design` -- the loader shape,\n  and where it reads from\n**Dependencies:** None\n**Status:** In progress\n**Delivered:** acme/widgets#3, a first cut\n  behind a flag\n**Left open:** remote plugins\n\nThe loader.\n\n### PS2: the registry\n**Outcome:** A plugin is found by name.\n**Dependencies:** PS1\n**Status:** Not started\n')
db '.files["acme/widgets"]["main:docs/roadmaps/ROADMAP-plugin-system.md"] = $r' --arg r "$V2"
seed_session "$SR" "$(record_json roadmap plugin-system)"
bash "$RS" "${W[@]}" --unit PS1 --outcome "acme/widgets#12" >/dev/null 2>"$T/err"; eq "opened" 0 $?
PRB=$(jq -r '.prs[] | select(.number == 8) | .headRefName' "$GH_DB")
diff <(printf '%s\n' "$V2") <(on_branch "$PRB") > "$T/d"
eq "  ... the Needs and old Delivered go with their wrapped lines; Status and Delivered are written; the two-line Outcome is untouched" \
    "$(printf '%s\n' '15,16d14' '< **Needs:** `needs-design` -- the loader shape,' '<   and where it reads from' '18,20c16,17' '< **Status:** In progress' '< **Delivered:** acme/widgets#3, a first cut' '<   behind a flag' '---' '> **Status:** Done' '> **Delivered:** acme/widgets#12')" "$(cat "$T/d")"

echo "== a Done write-back drops the feature's Progress field =="
# PS1's Progress field (two lines) goes; PS2's own Progress field and the
# roadmap's `## Progress` section stay byte-identical.
progress_roadmap() {
    printf -- '---\nschema: roadmap/v1\nstatus: Active\n---\n\n# ROADMAP: plugins\n\n## Features\n\n### PS1: the loader\n**Outcome:** A plugin loads by name.\n**Dependencies:** None\n**Status:** In progress\n%b**Left open:** remote plugins\n\nThe loader.\n\n### PS2: the registry\n**Outcome:** A plugin is found by name.\n**Dependencies:** PS1\n**Status:** Not started\n**Progress:** nothing merged yet\n\n## Progress\n\n- PS1: issues 1 to 3 merged.\n' "$1"
}
V3=$(progress_roadmap '**Progress:** PLAN-loader issues 1 to 3 merged;\n  issues 4 to 7 remain.\n')
db_init
issue7
db '.files["acme/widgets"]["main:docs/roadmaps/ROADMAP-plugin-system.md"] = $r' --arg r "$V3"
seed_session "$SR" "$(record_json roadmap plugin-system)"
bash "$RS" "${W[@]}" --unit PS1 --outcome "acme/widgets#12" >/dev/null 2>"$T/err"; eq "opened" 0 $?
PRB=$(jq -r '.prs[] | select(.number == 8) | .headRefName' "$GH_DB")
diff <(printf '%s\n' "$V3") <(on_branch "$PRB") > "$T/d"
eq "  ... PS1's Progress field goes with its wrapped line; Status and Delivered are written; PS2 and ## Progress are untouched" \
    "$(printf '%s\n' '13,15c13,14' '< **Status:** In progress' '< **Progress:** PLAN-loader issues 1 to 3 merged;' '<   issues 4 to 7 remain.' '---' '> **Status:** Done' '> **Delivered:** acme/widgets#12')" "$(cat "$T/d")"
V4=$(progress_roadmap '')
db_init
issue7
db '.files["acme/widgets"]["main:docs/roadmaps/ROADMAP-plugin-system.md"] = $r' --arg r "$V4"
seed_session "$SR" "$(record_json roadmap plugin-system)"
bash "$RS" "${W[@]}" --unit PS1 --outcome "acme/widgets#12" >/dev/null 2>"$T/err"; eq "a feature without a Progress field opens" 0 $?
PRB=$(jq -r '.prs[] | select(.number == 8) | .headRefName' "$GH_DB")
diff <(printf '%s\n' "$V4") <(on_branch "$PRB") > "$T/d"
eq "  ... only its Status and Delivered change, as before; PS2's Progress field and ## Progress are untouched" \
    "$(printf '%s\n' '13c13,14' '< **Status:** In progress' '---' '> **Status:** Done' '> **Delivered:** acme/widgets#12')" "$(cat "$T/d")"

echo "== an outcome taken as written =="
seed
OUTC='C:\temp\new & 100% "quoted" a\\b [x]* ^$ (.+)? \1'
bash "$RS" "${W[@]}" --unit "Feature 2" --outcome "$OUTC" >/dev/null 2>"$T/err"; eq "a text with backslashes, &, % and regex characters opens" 0 $?
PRB=$(jq -r '.prs[] | select(.number == 8) | .headRefName' "$GH_DB")
eq "  ... its Delivered line exactly as given" "**Delivered:** $OUTC" "$(on_branch "$PRB" | grep '^\*\*Delivered:\*\* C:')"

echo "== a CRLF roadmap keeps its line endings =="
seed
db '.files["acme/widgets"]["main:docs/roadmaps/ROADMAP-plugin-system.md"] |= gsub("\n"; "\r\n")'
bash "$RS" "${W[@]}" --unit "Feature 2" --outcome "acme/widgets#12" >/dev/null 2>"$T/err"; eq "opened" 0 $?
PRB=$(jq -r '.prs[] | select(.number == 8) | .headRefName' "$GH_DB")
diff <(roadmap_text "In progress" | sed 's/$/\r/') <(on_branch "$PRB") > "$T/d"
eq "  ... only the three lines differ: the Needs and old Status lines out, Status and Delivered in" "2 2" "$(grep -c '^< ' "$T/d") $(grep -c '^> ' "$T/d")"
[ "$(grep '^> ' "$T/d" | grep -c $'\r$')" = 2 ] && ok "  ... the changed lines end in CRLF" || bad "  ... the changed lines end in CRLF" "$(od -c "$T/d" | head -5)"

echo "== the branch starts at the commit the roadmap was read at =="
seed
bash "$RS" "${W[@]}" --unit "Feature 2" --outcome "acme/widgets#12" >/dev/null 2>"$T/err"
grep -q 'contents/docs/roadmaps/ROADMAP-plugin-system.md?ref=1111111111111111111111111111111111111111' "$GH_DB.calls" \
    && ok "the roadmap is read at the default branch's head commit" || bad "the roadmap is read at the default branch's head commit" "$(grep contents "$GH_DB.calls")"

echo "== refusals =="
seed
bash "$RS" "${W[@]}" --unit "Feature 9" --outcome x >/dev/null 2>"$T/err"; eq "a tag that isn't a feature is refused" 65 $?
bash "$RS" "${W[@]}" --unit "Feature 1" --outcome x >/dev/null 2>"$T/err"; eq "a feature already Done is refused" 65 $?
bash "$RS" "${W[@]}" --unit AB10a --outcome x >/dev/null 2>"$T/err"; eq "a prefixed tag with a letter suffix is a tag, refused as no feature" 65 $?
for st in 'Done -- shipped' Dropped; do
    db '.files["acme/widgets"]["main:docs/roadmaps/ROADMAP-plugin-system.md"] = $r' --arg r "$(roadmap_text "$st")"
    bash "$RS" "${W[@]}" --unit "Feature 2" --outcome x >/dev/null 2>"$T/err"; eq "a feature reading $st is refused" 65 $?
done
db '.files["acme/widgets"]["main:docs/roadmaps/ROADMAP-plugin-system.md"] = $r' --arg r "$(roadmap_text "In progress")"
grep -qE 'POST|PUT|pr create' "$GH_DB.calls" && bad "  ... with nothing written" "$(calls)" || ok "  ... with nothing written"
# A feature whose scoping alone landed isn't Done: its follow-up still stands.
seed_session "$SR" "$(record_json roadmap plugin-system | jq -c '.work = [{item: "Feature 2", kind: "follow-up",
    who: "acme/widgets#12", next: "/shirabe:execute docs/plans/PLAN-registry.md", wakes: "0", updated: "2026-09-26T07:00Z"}]')"
bash "$RS" "${W[@]}" --unit "Feature 2" --outcome "acme/widgets#12" >/dev/null 2>"$T/err"; eq "a feature with a follow-up row is refused" 65 $?
grep -q "its execution is a follow-up still to dispatch" "$T/err" && ok "  ... saying its execution is still to come" || bad "  ... saying its execution is still to come" "$(cat "$T/err")"
grep -qE 'POST|PUT|pr create' "$GH_DB.calls" && bad "  ... with nothing opened" "$(calls)" || ok "  ... with nothing opened"
seed
bash "$RS" "${W[@]}" --unit "the registry" --outcome x >/dev/null 2>"$T/err"; eq "a unit that isn't a heading tag is a usage error" 64 $?
bash "$RS" "${W[@]}" --unit "Feature 2" --outcome "$(printf 'two\nlines')" >/dev/null 2>"$T/err"; eq "a two-line outcome is a usage error" 64 $?
bash "$RS" "${W[@]}" --unit "Feature 2" --outcome "$(printf 'one\rtwo')" >/dev/null 2>"$T/err"; eq "an outcome with a carriage return is a usage error" 64 $?
bash "$RS" --scope discipline --name ci --repo "$REPO" --skip-session-checks --unit "Feature 2" --outcome x >/dev/null 2>"$T/err"; eq "a discipline scope is a usage error" 64 $?
bash "$RS" "${W[@]}" --unit "Feature 2" >/dev/null 2>&1; eq "--unit without --outcome is a usage error" 64 $?
eq "no refusal opened a pull request" 0 "$(jq '.prs | length' "$GH_DB")"

# ---- a milestone roadmap (docs/designs/DESIGN-milestone-verdicts.md) -------
# Written to a file first: bash 3.2 misreads a quote inside a here-document
# inside $( ).
cat > "$T/mv.md" <<'EOF'
---
schema: roadmap/v2
status: Active
---

# ROADMAP: plugins

## Features

### MV1: the plugin list

**Outcome:** A maintainer lists the plugins they installed.

**Evidence:**
- A reviewer, from a clean install with three sample plugins, runs
  `widgets list` and sees exactly those three names.
- The same reviewer removes one manifest and sees it named as skipped.

**Left open:** the output layout.

**Needs:** `needs-design` -- the list layout
**Dependencies:** None
**Status:** In progress
**Delivered:** acme/widgets#3

### MV2: the host serves

**Outcome:** The host answers on its public name.

**Evidence:**
- An operator curls the host's public name and gets a 200.

**Left open:** None

**Dependencies:** MV1
**Status:** In progress

### MV3: done already

**Outcome:** Shipped.

**Evidence:**
- A reviewer saw it.

**Left open:** None

**Dependencies:** None
**Status:** Done

## Progress

- 2026-10-01: MV1 and MV2 started
EOF
MV=$(cat "$T/mv.md")
mv_seed() { # mv_seed [record-json]
    db_init
    issue7
    db '.files["acme/widgets"]["main:docs/roadmaps/ROADMAP-plugin-system.md"] = $r' --arg r "$MV"
    seed_session "$SR" "${1:-$(record_json roadmap plugin-system | jq -c --argjson h "$(holding plugin-list '{"unit": "MV1: the plugin list", "pull_request": ""}')" '.holdings = [$h]')}"
}
writes() { grep -cE 'POST repos/[^ ]*/git/refs|PUT repos|pr create|issue edit|PATCH|issues/[0-9]+/comments --input' "$GH_DB.calls"; }
owed() { live | jq -r --arg t "$1" '[(.work // [])[] | select(.kind == "verdict-owed" and .item == $t) | "\(.who)|\(.next)"][0] // "none"'; }
TODAY=$(date -u +%Y-%m-%d)

echo "== a milestone roadmap: --unit marks the verdict owed =="
mv_seed
OUT=$(bash "$RS" "${W[@]}" --unit MV1 2>"$T/err"); rc=$?
eq "--unit on a roadmap/v2 milestone prints verdict-owed" "0 verdict-owed MV1" "$rc $OUT"
grep -qE 'git/refs|PUT repos|pr create' "$GH_DB.calls" && bad "  ... with no branch, commit or pull request" "$(calls)" || ok "  ... with no branch, commit or pull request"
eq "  ... a verdict-owed row, Who its holding's topic" "plugin-list|verdict owed since $TODAY" "$(owed MV1)"
eq "  ... and no Side effects row" 0 "$(live | jq '.side_effects | length')"
bash "$RA" "${RM[@]}" --list | jq -e '.[-1].kind == "roadmap-status" and (.[-1].text | test("MV1.s work is finished \\(plugin-list held it\\); its verdict is owed"))' >/dev/null \
    && ok "  ... an entry tells it" || bad "  ... an entry tells it" "$(bash "$RA" "${RM[@]}" --list | jq -c '.[-1]')"
SNAP1=$(session_snapshot "$SR")
reset_calls
OUT=$(bash "$RS" "${W[@]}" --unit MV1 --outcome "acme/widgets#12" 2>"$T/err"); rc=$?
eq "run again it prints the same" "0 verdict-owed MV1" "$rc $OUT"
eq "  ... and writes nothing" "$SNAP1 0" "$(session_snapshot "$SR") $(writes)"
OUT=$(bash "$RS" "${W[@]}" --unit MV2 2>"$T/err"); rc=$?
eq "a milestone no holding names" "0 verdict-owed MV2" "$rc $OUT"
eq "  ... has Who none" "none|verdict owed since $TODAY" "$(owed MV2)"
bash "$RS" "${W[@]}" --unit MV9 >/dev/null 2>"$T/err"; eq "a tag that isn't a milestone is refused" 65 $?
bash "$RS" "${W[@]}" --unit MV3 >/dev/null 2>"$T/err"; eq "a milestone already Done is refused" 65 $?
eq "--list holds nothing pending" "[]" "$(bash "$RS" "${RM[@]}" --list)"
# The schema is read before any other refusal: a feature-roadmap rule (one
# roadmap pull request at a time) doesn't hold the mark back.
mv_seed "$(record_json roadmap plugin-system | jq -c '.side_effects = [{action: "roadmap-status", target: "MV3 [#5](https://github.com/acme/widgets/pull/5)", verified_head: "", attempted: "2026-09-26T07:00Z", how_to_confirm: "the roadmap on main reads MV3 Done"}]')"
OUT=$(bash "$RS" "${W[@]}" --unit MV2 2>"$T/err"); rc=$?
eq "a pending roadmap pull request doesn't hold back the mark" "0 verdict-owed MV2" "$rc $OUT"

echo "== --verdict: verified =="
mv_seed
bash "$RS" "${W[@]}" --unit MV1 >/dev/null 2>&1
bash "$RS" "${W[@]}" --unit MV2 >/dev/null 2>&1
SRC="Source: docs/roadmaps/ROADMAP-plugin-system.md at $SHA_MAIN"
ventry() { # ventry <file> <tag> <verdict> <checked-by> <work> <fit> <follow-ups> <changes> <clause>...
    local f=$1 tag=$2 v=$3 by=$4 work=$5 fit=$6 fu=$7 ch=$8 i=1; shift 8
    { printf 'Verdict: %s -- %s\nChecked by: %s\nChecked on: %s\n%s\nWork checked: %s\n\nEvidence:\n' "$tag" "$v" "$by" "$TODAY" "$SRC" "$work"
      for c in "$@"; do printf '%s. %s -- checked on a clean install\n' "$i" "$c"; i=$((i + 1)); done
      printf '\nStrategy fit: %s -- it serves the plugin bet\nFollow-ups: %s\nChanges needed: %s\n' "$fit" "$fu" "$ch"; } > "$f"
}
# entry_n <kind> <file>: the session entry, --on none; prints its number.
entry_n() {
    local o
    if [ "$1" = entry ]; then o=$(bash "$RA" "${RM[@]}" --text-file "$2") || return 1
    else o=$(bash "$RA" "${RM[@]}" --kind "$1" --on none --text-file "$2") || return 1; fi
    echo "$((10#${o##*/}))"
}
post() { entry_n milestone-verdict "$1"; }
ventry "$T/v1.txt" MV1 verified coordinate-plugins "acme/widgets#12, acme/widgets#3" fits none none held held
N1=$(post "$T/v1.txt")
reset_calls
OUT=$(bash "$RS" "${W[@]}" --verdict MV1 --entry "$N1" 2>"$T/err"); rc=$?
eq "a verified verdict opens the roadmap pull request" "0 https://github.com/acme/widgets/pull/8" "$rc $OUT"
URL1=$(posted "$N1")
case "$URL1" in https://github.com/acme/widgets/pull/8\#issuecomment-*) ok "  ... its entry posted on it" ;; *) bad "  ... its entry posted on it" "[$URL1]" ;; esac
PRB=$(jq -r '.prs[] | select(.number == 8) | .headRefName' "$GH_DB")
case "$PRB" in coordinate/roadmap-verdict-mv1-[0-9]*) ok "  ... from a new coordinate/roadmap-verdict branch" ;; *) bad "  ... from a new coordinate/roadmap-verdict branch" "$PRB" ;; esac
HASH=$( (sha256sum < "$T/v1.txt" 2>/dev/null || shasum -a 256 < "$T/v1.txt") | cut -c1-8)
diff <(printf '%s\n' "$MV") <(on_branch "$PRB") > "$T/d"
eq "  ... setting Done, dropping Needs, adding the new work to Delivered and a Progress line, and nothing else" \
    "$(printf '%s\n' '21d20' '< **Needs:** `needs-design` -- the list layout' '23,24c22,23' '< **Status:** In progress' '< **Delivered:** acme/widgets#3' '---' '> **Status:** Done' '> **Delivered:** acme/widgets#3, acme/widgets#12' '52a52' "> - $TODAY: MV1 -- verified, checked by coordinate-plugins ($URL1, $HASH)")" "$(cat "$T/d")"
jq -r '.prs[] | select(.number == 8) | .body' "$GH_DB" | grep -qxF '> Verdict: MV1 -- verified' && ok "  ... its body carries the entry" || bad "  ... its body carries the entry" "$(jq -r '.prs[] | select(.number == 8) | .body' "$GH_DB")"
eq "  ... titled for the milestone" "docs(roadmap): record MV1, the plugin list, as done on its verdict" "$(jq -r '.prs[] | select(.number == 8) | .title' "$GH_DB")"
plain_body "  ... a plain body: no tool, coordinator, opener, entry or hash" 8
grep -qE 'pr merge|/merges|pulls/[0-9]+/merge' "$GH_DB.calls" && bad "  ... never merged" "$(calls)" || ok "  ... never merged"
eq "  ... a milestone-done row" "milestone-done|MV1 [#8](https://github.com/acme/widgets/pull/8)|the roadmap on main reads MV1 Done (entry $N1)" \
    "$(live | jq -r '.side_effects[0] | "\(.action)|\(.target)|\(.how_to_confirm)"')"
eq "--list names its Action" '[{"unit":"MV1","action":"milestone-done"}]' "$(bash "$RS" "${RM[@]}" --list | jq -c 'map({unit, action})')"
eq "  ... and the verdict stays owed" "plugin-list|verdict owed since $TODAY" "$(owed MV1)"
ventry "$T/v2.txt" MV2 "changes needed" coordinate-plugins none fits none "answer on the public name" "not held"
N2=$(post "$T/v2.txt")
bash "$RS" "${W[@]}" --verdict MV2 --entry "$N2" >/dev/null 2>"$T/err"; eq "a second edit while one is pending is refused" 65 $?
bash "$RS" "${W[@]}" --confirm MV1 >/dev/null 2>"$T/err"; eq "--confirm while main doesn't read Done is 1" 1 $?
eq "  ... and keeps the mark" "plugin-list|verdict owed since $TODAY" "$(owed MV1)"
db '.files["acme/widgets"]["main:docs/roadmaps/ROADMAP-plugin-system.md"] = $r' --arg r "$(on_branch "$PRB")"
bash "$RS" "${W[@]}" --confirm MV1 >/dev/null 2>"$T/err"; eq "--confirm once main reads Done" 0 $?
eq "  ... removes the row and the verdict-owed mark" "0 none" "$(live | jq '.side_effects | length') $(owed MV1)"

echo "== --verdict: changes needed =="
reset_calls
OUT=$(bash "$RS" "${W[@]}" --verdict MV2 --entry "$N2" 2>"$T/err"); rc=$?
eq "a changes-needed verdict opens the roadmap pull request" "0 https://github.com/acme/widgets/pull/9" "$rc $OUT"
URL2=$(posted "$N2")
PRB2=$(jq -r '.prs[] | select(.number == 9) | .headRefName' "$GH_DB")
HASH2=$( (sha256sum < "$T/v2.txt" 2>/dev/null || shasum -a 256 < "$T/v2.txt") | cut -c1-8)
diff <(jq -r '.files["acme/widgets"]["main:docs/roadmaps/ROADMAP-plugin-system.md"]' "$GH_DB") <(on_branch "$PRB2") > "$T/d"
eq "  ... adding only the Progress line: Status and Delivered unchanged" \
    "$(printf '%s\n' '52a53' "> - $TODAY: MV2 -- changes needed, checked by coordinate-plugins ($URL2, $HASH2)")" "$(cat "$T/d")"
eq "  ... a milestone-verdict row" "milestone-verdict|the roadmap on main carries its entry's comment in Progress (entry $N2)" \
    "$(live | jq -r '.side_effects[0] | "\(.action)|\(.how_to_confirm)"')"
grep -qE 'pr merge|/merges|pulls/[0-9]+/merge' "$GH_DB.calls" && bad "  ... never merged" "$(calls)" || ok "  ... never merged"
bash "$RS" "${W[@]}" --confirm MV2 >/dev/null 2>"$T/err"; eq "--confirm before main carries the line is 1" 1 $?
db '.files["acme/widgets"]["main:docs/roadmaps/ROADMAP-plugin-system.md"] = $r' --arg r "$(on_branch "$PRB2")"
bash "$RS" "${W[@]}" --confirm MV2 >/dev/null 2>"$T/err"; rc=$?; eq "--confirm once main carries the entry in Progress" 0 $rc; [ $rc = 0 ] || cat "$T/err"
jq -r '.files["acme/widgets"]["main:docs/roadmaps/ROADMAP-plugin-system.md"]' "$GH_DB" > "$T/main.md"
eq "  ... removes the row and the mark; MV2 still reads In progress" "0 none In progress" \
    "$(live | jq '.side_effects | length') $(owed MV2) $(bash "$HERE/milestone.sh" evidence "$T/main.md" MV2 | jq -r .status)"
eq "  ... and writes a rework row from the entry: the not-held clauses and the Changes needed line" \
    "verdict ${URL2##*#issuecomment-}|Evidence clauses not held: 1. Changes needed: answer on the public name" \
    "$(live | jq -r '[.work[] | select(.kind == "rework" and .item == "MV2")][0] | "\(.who)|\(.next)"')"
bash "$RA" "${RM[@]}" --list | jq -e '.[-1].kind == "roadmap-status" and (.[-1].text | test("goes back to pick with a rework row"))' >/dev/null \
    && ok "  ... told as an entry" || bad "  ... told as an entry" "$(bash "$RA" "${RM[@]}" --list | jq -r '.[-1].text')"

echo "== --verdict: an entry naming its authority =="
mv_seed
bash "$RS" "${W[@]}" --unit MV1 >/dev/null 2>&1
ventry "$T/va.txt" MV1 verified coordinate-plugins "acme/widgets#12" fits none none held held
# A synthetic dispatch id in niwa's shape, built so no id-shaped literal is committed.
DID=$(printf '%08x-0000-4000-8000-%012x' 1 1)
awk -v d="$DID" '{ print } NR == 2 { print "Authority: dispatcher:" d }' "$T/va.txt" > "$T/va2.txt"
NA=$(post "$T/va2.txt")
OUT=$(bash "$RS" "${W[@]}" --verdict MV1 --entry "$NA" 2>"$T/err"); rc=$?
case "$rc $OUT" in "0 https://github.com/acme/widgets/pull/"[0-9]*) ok "a verdict with an Authority line opens the roadmap pull request" ;;
    *) bad "a verdict with an Authority line opens the roadmap pull request" "rc $rc: $OUT $(cat "$T/err")" ;; esac
awk '{ print } NR == 2 { print "Authority: owner" }' "$T/va.txt" | sed 's/^Source: .*/Source: docs\/roadmaps\/ROADMAP-other.md at '"$SHA_MAIN"'/' > "$T/va3.txt"
mv_seed
bash "$RS" "${W[@]}" --unit MV1 >/dev/null 2>&1
NB=$(post "$T/va3.txt")
bash "$RS" "${W[@]}" --verdict MV1 --entry "$NB" >/dev/null 2>"$T/err"; rc=$?
[ $rc = 65 ] && grep -q "the entry's Source is docs/roadmaps/ROADMAP-other.md" "$T/err" && ok "  ... and its Source is still read, one line down" || bad "  ... and its Source is still read, one line down" "rc $rc: $(cat "$T/err")"

echo "== --verdict: refusals =="
mv_seed
bash "$RS" "${W[@]}" --unit MV1 >/dev/null 2>&1
vrefuse() { # vrefuse <label> <tag> <entry-file> [entry-number]
    local n=${4-}
    [ -n "$n" ] || n=$(post "$3")
    reset_calls
    bash "$RS" "${W[@]}" --verdict "$2" --entry "$n" >/dev/null 2>"$T/err"; local rc=$?
    if [ $rc = 65 ] && [ "$(writes)" = 0 ]; then ok "$1"; else bad "$1" "rc $rc, writes $(writes): $(cat "$T/err")"; fi
}
ventry "$T/r.txt" MV2 verified coordinate-plugins none fits none none held
vrefuse "a milestone with no verdict-owed row" MV2 "$T/r.txt"
grep -q 'MV2 has no verdict-owed row' "$T/err" && ok "  ... saying so" || bad "  ... saying so" "$(cat "$T/err")"
ventry "$T/r.txt" MV1 verified coordinate-plugins none fits none none held
vrefuse "an entry check-verdict refuses (a clause count other than the milestone's)" MV1 "$T/r.txt"
grep -q 'line 8: the entry judges 1 clause' "$T/err" && ok "  ... naming the line" || bad "  ... naming the line" "$(cat "$T/err")"
ventry "$T/r.txt" MV1 "verified with follow-ups" coordinate-plugins none fits "new: a plugin search" none held held
vrefuse "a verified-with-follow-ups verdict with no --follow-ups" MV1 "$T/r.txt"
grep -q "give each one's section with --follow-ups FILE" "$T/err" && ok "  ... saying to give the sections" || bad "  ... saying to give the sections" "$(cat "$T/err")"
ventry "$T/r.txt" MV1 verified "Plugin-List relayed" none fits none none held held
vrefuse "a checker naming the holding worker's topic" MV1 "$T/r.txt"
ventry "$T/r.txt" MV1 verified "a/b" none fits none none held held
vrefuse "a checker outside its closed shape" MV1 "$T/r.txt"
ventry "$T/r.txt" MV1 verified coordinate-plugins "acme/widgets 12" fits none none held held
vrefuse "a Work checked value outside its closed shape" MV1 "$T/r.txt"
ventry "$T/r.txt" MV1 verified coordinate-plugins none fits none none held held
{ cat "$T/r.txt"; head -c 17000 /dev/zero | tr '\0' 'x'; } > "$T/big.txt"
vrefuse "an entry over 16 KiB" MV1 "$T/big.txt"
grep -q 'over 16384' "$T/err" && ok "  ... saying so" || bad "  ... saying so" "$(cat "$T/err")"
sed "s|^Source: .*|Source: docs/roadmaps/ROADMAP-other.md at $SHA_MAIN|" "$T/r.txt" > "$T/r2.txt"
vrefuse "a Source naming another roadmap" MV1 "$T/r2.txt"
# Evidence sharpened on main since the entry's Source: the clauses it judged
# are not the ones main carries now.
db '.files["acme/widgets"][$k] = $t' --arg k "$SHA_OTHER:docs/roadmaps/ROADMAP-plugin-system.md" --arg t "$MV"
db '.files["acme/widgets"]["main:docs/roadmaps/ROADMAP-plugin-system.md"] |= sub("named as skipped"; "named as skipped, with the reason")'
sed "s|^Source: .*|Source: docs/roadmaps/ROADMAP-plugin-system.md at $SHA_OTHER|" "$T/r.txt" > "$T/r3.txt"
vrefuse "a Source commit main doesn't contain" MV1 "$T/r3.txt"
grep -q "main doesn't contain the entry's Source commit, $SHA_OTHER" "$T/err" && ok "  ... saying so" || bad "  ... saying so" "$(cat "$T/err")"
grep -q "compare/$SHA_OTHER...$SHA_MAIN" "$GH_DB.calls" && ok "  ... read through the compare API against main's head" || bad "  ... read through the compare API against main's head" "$(calls)"
db '.history["acme/widgets"] = [$s]' --arg s "$SHA_OTHER"
vrefuse "Evidence on main that differs from the Evidence at Source" MV1 "$T/r3.txt"
grep -q "differs from its Evidence at the entry's Source" "$T/err" && ok "  ... saying to check the clauses again" || bad "  ... saying to check the clauses again" "$(cat "$T/err")"
db '.files["acme/widgets"]["main:docs/roadmaps/ROADMAP-plugin-system.md"] = $t' --arg t "$MV"
NE=$(entry_n entry "$T/r.txt")
vrefuse "an entry of another kind" MV1 "$T/r.txt" "$NE"
grep -q "not a milestone-verdict entry" "$T/err" && ok "  ... saying so" || bad "  ... saying so" "$(cat "$T/err")"
vrefuse "no such entry" MV1 "$T/r.txt" 999
ventry "$T/r5.txt" MV1 verified coordinate-plugins none fits none none held held
N5=$(post "$T/r5.txt")
printf '### MV9: x\n' > "$T/fu0.md"
reset_calls
bash "$RS" "${W[@]}" --verdict MV1 --entry "$N5" --follow-ups "$T/fu0.md" >/dev/null 2>"$T/err"
eq "--follow-ups with a verified verdict is refused, nothing written" "65 0" "$? $(writes)"
ventry "$T/r6.txt" MV1 "changes needed" coordinate-plugins none fits none "see https://example.com/notes for the list" "not held" held
vrefuse "a changes-needed verdict whose Changes needed line holds a URL" MV1 "$T/r6.txt"
grep -q "becomes the milestone's rework text" "$T/err" && ok "  ... saying the rework text couldn't hold it" || bad "  ... saying the rework text couldn't hold it" "$(cat "$T/err")"
bash "$RS" "${W[@]}" --verdict "not a tag" --entry "$N5" >/dev/null 2>"$T/err"
eq "a TAG outside the heading-tag grammar is refused" 65 $?
eq "no refusal opened a pull request or posted a comment" "0 0" "$(jq '.prs | length' "$GH_DB") $(jq '.comments // [] | length' "$GH_DB")"
bash "$RS" "${W[@]}" --verdict MV1 >/dev/null 2>&1; eq "--verdict without --entry is a usage error" 64 $?
bash "$RS" "${W[@]}" --verdict MV1 --entry "$N5" --outcome y >/dev/null 2>&1; eq "--verdict with --outcome is a usage error" 64 $?
bash "$RS" "${W[@]}" --verdict MV1 --entry-file "$T/r.txt" >/dev/null 2>&1; eq "--entry-file is no option" 64 $?
bash "$RS" "${W[@]}" --verdict MV1 --entry 0 >/dev/null 2>&1; eq "--entry 0 is a usage error" 64 $?

echo "== --drop keeps the verdict owed =="
NR=$(post "$T/r.txt")
bash "$RS" "${W[@]}" --verdict MV1 --entry "$NR" >/dev/null 2>"$T/err"; eq "the verdict's edit opens" 0 $?
bash "$RS" "${W[@]}" --drop MV1 --reason "closed unmerged: the reviewer wants a second look" >/dev/null 2>"$T/err"; eq "--drop removes its row" "0 0" "$? $(live | jq '.side_effects | length')"
eq "  ... and the verdict is still owed" "plugin-list|verdict owed since $TODAY" "$(owed MV1)"
NPR=$(jq '.prs | length' "$GH_DB")
bash "$RS" "${W[@]}" --verdict MV1 --entry "$NR" >/dev/null 2>"$T/err"; rc=$?
eq "after --drop the same entry, posted on the dropped pull request, is refused" "65 0" "$rc $(( $(jq '.prs | length' "$GH_DB") - NPR ))"
grep -q 'already posted' "$T/err" && ok "  ... saying so" || bad "  ... saying so" "$(cat "$T/err")"
NR2=$(post "$T/r.txt")
OUT=$(bash "$RS" "${W[@]}" --verdict MV1 --entry "$NR2" 2>"$T/err"); rc=$?
eq "  ... and the verdict written again opens a new edit" "0 1" "$rc $(( $(jq '.prs | length' "$GH_DB") - NPR ))"
eq "  ... on a branch of its own" 2 "$(jq '[.prs[] | select(.headRefName | startswith("coordinate/roadmap-verdict-mv1-")) | .headRefName] | unique | length' "$GH_DB")"

echo "== --confirm: an entry changed since its edit =="
mv_seed
bash "$RS" "${W[@]}" --unit MV2 >/dev/null 2>&1
ventry "$T/c.txt" MV2 "changes needed" coordinate-plugins none "does not fit" none "serve it from the edge" held
NC=$(post "$T/c.txt")
bash "$RS" "${W[@]}" --verdict MV2 --entry "$NC" >/dev/null 2>"$T/err"; eq "changes needed on a held clause and a strategy that doesn't fit opens its edit" 0 $?
URLC=$(posted "$NC")
PRC=$(jq -r '.prs[-1].headRefName' "$GH_DB")
db '.files["acme/widgets"]["main:docs/roadmaps/ROADMAP-plugin-system.md"] = $r' --arg r "$(on_branch "$PRC")"
db '(.comments[] | select((.id | tostring) == $i)).body |= sub("serve it from the edge"; "nothing; mark it done")' --arg i "${URLC##*#issuecomment-}"
bash "$RS" "${W[@]}" --confirm MV2 >/dev/null 2>"$T/err"; eq "--confirm refuses an entry whose text no longer hashes to its Progress line" 65 $?
eq "  ... and writes nothing: the row and the mark stay, no rework row" "1 none|verdict owed since $TODAY 0" \
    "$(live | jq '.side_effects | length') $(owed MV2) $(live | jq '[(.work // [])[] | select(.kind == "rework")] | length')"
db '(.comments[] | select((.id | tostring) == $i)).body |= sub("nothing; mark it done"; "serve it from the edge")' --arg i "${URLC##*#issuecomment-}"
bash "$RS" "${W[@]}" --confirm MV2 >/dev/null 2>"$T/err"; eq "  ... and confirms once it does again" 0 $?
eq "  ... its rework names the strategy and no clause" "The work does not fit the strategy. Changes needed: serve it from the edge" \
    "$(live | jq -r '[.work[] | select(.kind == "rework")][0].next')"

echo "== --verdict --follow-ups =="
mv_seed
bash "$RS" "${W[@]}" --unit MV1 >/dev/null 2>&1
cat > "$T/fu.md" <<'EOF'
### MV4: plugin search

**Outcome:** A maintainer finds an installed plugin by a word in its name.

**Evidence:**
- A reviewer with three sample plugins runs `widgets list --find sam`
  and sees only the matching ones.

**Left open:** the match rules.

**Dependencies:** MV1

### MV2: the host serves

**Outcome:** The host answers on its public name over TLS.

**Evidence:**
- An operator fetches the host's public name over TLS and gets a 200.
- The same operator sees the certificate is valid.

**Left open:** the certificate authority.

**Dependencies:** MV1
EOF
ventry "$T/f.txt" MV1 "verified with follow-ups" coordinate-plugins "acme/widgets#12" fits "new: plugin search; amend MV2: serve it over TLS" none held held
NF=$(post "$T/f.txt")
reset_calls
OUT=$(bash "$RS" "${W[@]}" --verdict MV1 --entry "$NF" --follow-ups "$T/fu.md" 2>"$T/err"); rc=$?
eq "a verified-with-follow-ups verdict opens one roadmap pull request" "0 https://github.com/acme/widgets/pull/8" "$rc $OUT"
URLF=$(posted "$NF")
[ $rc = 0 ] || printf '     %s\n' "$(cat "$T/err")"
PRF=$(jq -r '.prs[] | select(.number == 8) | .headRefName' "$GH_DB")
HASHF=$( (sha256sum < "$T/f.txt" 2>/dev/null || shasum -a 256 < "$T/f.txt") | cut -c1-8)
diff <(printf '%s\n' "$MV") <(on_branch "$PRF") > "$T/d"
cat > "$T/want.d" <<EOF
21d20
< **Needs:** \`needs-design\` -- the list layout
23,24c22,23
< **Status:** In progress
< **Delivered:** acme/widgets#3
---
> **Status:** Done
> **Delivered:** acme/widgets#3, acme/widgets#12
28c27
< **Outcome:** The host answers on its public name.
---
> **Outcome:** The host answers on its public name over TLS.
31c30,31
< - An operator curls the host's public name and gets a 200.
---
> - An operator fetches the host's public name over TLS and gets a 200.
> - The same operator sees the certificate is valid.
33c33
< **Left open:** None
---
> **Left open:** the certificate authority.
49a50,62
> ### MV4: plugin search
> 
> **Outcome:** A maintainer finds an installed plugin by a word in its name.
> 
> **Evidence:**
> - A reviewer with three sample plugins runs \`widgets list --find sam\`
>   and sees only the matching ones.
> 
> **Left open:** the match rules.
> 
> **Dependencies:** MV1
> **Status:** Not started
> 
52a66,67
> - $TODAY: MV1 -- verified with follow-ups, checked by coordinate-plugins ($URLF, $HASHF)
> - $TODAY: MV2 amended -- a follow-up of the verified verdict on MV1 ($URLF)
EOF
eq "  ... setting Done, amending MV2 in place, adding MV4 after the last milestone, with both Progress lines" "$(cat "$T/want.d")" "$(cat "$T/d")"
eq "  ... a milestone-done row" "milestone-done" "$(live | jq -r '.side_effects[0].action')"
jq -r '.prs[] | select(.number == 8) | .body' "$GH_DB" | grep -q '^- adds MV4: plugin search' && ok "  ... its body names the follow-ups" \
    || bad "  ... its body names the follow-ups" "$(jq -r '.prs[] | select(.number == 8) | .body' "$GH_DB")"
grep -qE 'pr merge|/merges|pulls/[0-9]+/merge' "$GH_DB.calls" && bad "  ... never merged" "$(calls)" || ok "  ... never merged"
# Refusals, each from a fresh record with MV1's verdict owed.
furefuse() { # furefuse <label> <follow-ups line> <follow-ups file> <stderr text>
    mv_seed
    bash "$RS" "${W[@]}" --unit MV1 >/dev/null 2>&1
    ventry "$T/fr.txt" MV1 "verified with follow-ups" coordinate-plugins none fits "$2" none held held
    local n
    n=$(post "$T/fr.txt")
    reset_calls
    bash "$RS" "${W[@]}" --verdict MV1 --entry "$n" --follow-ups "$3" >/dev/null 2>"$T/err"; local rc=$?
    if [ $rc = 65 ] && [ "$(writes)" = 0 ] && grep -qF -- "$4" "$T/err"; then ok "$1"; else bad "$1" "rc $rc, writes $(writes): $(cat "$T/err")"; fi
}
FU2="new: plugin search; amend MV2: serve it over TLS"
sed 's/^### MV4:/### MV3:/' "$T/fu.md" > "$T/fu1.md"
furefuse "a new follow-up under a tag already used" "$FU2" "$T/fu1.md" "takes the tag MV3, which the roadmap already uses"
furefuse "a new follow-up with no section" "new: plugin ratings; amend MV2: serve it over TLS" "$T/fu.md" "new: plugin ratings\` has no section"
sed 's/^### MV2: the host serves/### MV7: the host serves/' "$T/fu.md" > "$T/fu2.md"
furefuse "an amend of a tag the roadmap lacks" "new: plugin search; amend MV7: serve it over TLS" "$T/fu2.md" "amend MV7\` names a tag the roadmap has no milestone for"
grep -v '^\*\*Left open:\*\* the match rules\.' "$T/fu.md" > "$T/fu3.md"
furefuse "a section missing a required field" "$FU2" "$T/fu3.md" "follow-up section MV4: no Left open"
furefuse "a section the verdict doesn't name" "new: plugin search" "$T/fu.md" "section MV2 is no follow-up the verdict names"
# The path is built at run time, so the repository never carries a
# home-directory path itself.
HOME_PATH="/Us""ers/someone/notes"
sed "s|the match rules\\.|the match rules, in $HOME_PATH.|" "$T/fu.md" > "$T/fu4.md"
furefuse "follow-up text that fails the redaction check" "$FU2" "$T/fu4.md" "home-directory path"
{ cat "$T/fu.md"; printf 'x\001y\n'; } > "$T/fu5.md"
furefuse "a control character in the follow-ups file" "$FU2" "$T/fu5.md" "control character"
{ cat "$T/fu.md"; head -c 33000 /dev/zero | tr '\0' 'x'; } > "$T/fu6.md"
furefuse "a follow-ups file over 32 KiB" "$FU2" "$T/fu6.md" "over 32768"
sed 's/^### MV2: the host serves/### MV2: the host answers/' "$T/fu.md" > "$T/fu7.md"
furefuse "an amend that retitles its milestone" "$FU2" "$T/fu7.md" "retitles it"

# ---- --reopen: a failure against a Done milestone ---------------------------
# The roadmap with MV1 Done (the first In progress Status) and MV2, which
# depends on MV1, still In progress and held by a worker.
printf '%s\n' "$MV" | awk '!d && /^\*\*Status:\*\* In progress$/ { print "**Status:** Done"; d = 1; next } { print }' > "$T/mvd.md"
MVD=$(cat "$T/mvd.md")
rs_seed() { # rs_seed: the record with MV2's holding, main reading MV1 Done
    mv_seed "$(record_json roadmap plugin-system | jq -c --argjson h "$(holding mv2-host '{"unit": "MV2: the host serves", "pull_request": ""}')" '.holdings = [$h]')"
    db '.files["acme/widgets"]["main:docs/roadmaps/ROADMAP-plugin-system.md"] = $r' --arg r "$MVD"
}
fentry() { # fentry <file> <tag> <clause> <what>
    printf 'Failure: %s\nReported by: an operator\nSeen on: %s\nClause: %s\nWhat was seen: %s\n' "$2" "$TODAY" "$3" "$4" > "$1"
}
fpost() { entry_n milestone-failure "$1"; }
rrefuse() { # rrefuse <label> <tag> <entry-file> [entry-number]
    local n=${4-}
    [ -n "$n" ] || n=$(fpost "$3")
    reset_calls
    bash "$RS" "${W[@]}" --reopen "$2" --entry "$n" >/dev/null 2>"$T/err"; local rc=$?
    if [ $rc = 65 ] && [ "$(writes)" = 0 ]; then ok "$1"; else bad "$1" "rc $rc, writes $(writes): $(cat "$T/err")"; fi
}
main_md() { jq -r '.files["acme/widgets"]["main:docs/roadmaps/ROADMAP-plugin-system.md"]' "$GH_DB"; }

echo "== --reopen: refusals =="
rs_seed
fentry "$T/f2.txt" MV2 1 "the public name timed out"
rrefuse "a failure against a milestone not Done" MV2 "$T/f2.txt"
grep -q 'line 1: MV2 reads In progress, not Done' "$T/err" && ok "  ... naming the line" || bad "  ... naming the line" "$(cat "$T/err")"
fentry "$T/f3.txt" MV1 3 "a third check failed"
rrefuse "a clause out of range" MV1 "$T/f3.txt"
grep -q "line 4: clause 3 is not one of MV1's Evidence clauses" "$T/err" && ok "  ... naming the line" || bad "  ... naming the line" "$(cat "$T/err")"
fentry "$T/f.txt" MV1 2 "the removed manifest was listed as installed"
rrefuse "an entry of another kind" MV1 "$T/f.txt" "$(post "$T/f.txt")"
grep -q 'not a milestone-failure entry' "$T/err" && ok "  ... saying so" || bad "  ... saying so" "$(cat "$T/err")"
NF=$(fpost "$T/f.txt")
bash "$RS" "${W[@]}" --reopen "not a tag" --entry "$NF" >/dev/null 2>&1; eq "a TAG outside the heading-tag grammar is refused" 65 $?
bash "$RS" "${W[@]}" --reopen MV1 --entry "$NF" --follow-ups "$T/f.txt" >/dev/null 2>&1; eq "--reopen with --follow-ups is a usage error" 64 $?
bash "$RS" "${W[@]}" --reopen MV1 >/dev/null 2>&1; eq "--reopen without --entry is a usage error" 64 $?
eq "no refusal opened a pull request or posted a comment" "0 0" "$(jq '.prs | length' "$GH_DB") $(jq '.comments // [] | length' "$GH_DB")"

echo "== --reopen: the edit =="
reset_calls
OUT=$(bash "$RS" "${W[@]}" --reopen MV1 --entry "$NF" 2>"$T/err"); rc=$?
eq "a failure against Done MV1 opens the reopen pull request" "0 https://github.com/acme/widgets/pull/8" "$rc $(head -1 <<<"$OUT")"
URLF=$(posted "$NF")
[ $rc = 0 ] || printf '     %s\n' "$(cat "$T/err")"
eq "  ... and names MV2, which depends on MV1 and holds a worker" "held-dependent MV2 mv2-host" "$(printf '%s\n' "$OUT" | sed -n '2,$p')"
PRR=$(jq -r '.prs[] | select(.number == 8) | .headRefName' "$GH_DB")
case "$PRR" in coordinate/roadmap-reopen-mv1-[0-9]*) ok "  ... from a new coordinate/roadmap-reopen branch" ;; *) bad "  ... from a new coordinate/roadmap-reopen branch" "$PRR" ;; esac
HASHF=$( (sha256sum < "$T/f.txt" 2>/dev/null || shasum -a 256 < "$T/f.txt") | cut -c1-8)
diff "$T/mvd.md" <(on_branch "$PRR") > "$T/d"
eq "  ... setting MV1 In progress and adding the reopen Progress line, and nothing else" \
    "$(printf '%s\n' '23c23' '< **Status:** Done' '---' '> **Status:** In progress' '52a53' "> - $TODAY: MV1 -- reopened: clause 2 failed, reported by an operator ($URLF, $HASHF)")" "$(cat "$T/d")"
jq -r '.prs[] | select(.number == 8) | .body' "$GH_DB" | grep -qxF '> What was seen: the removed manifest was listed as installed' \
    && ok "  ... its body carries the entry" || bad "  ... its body carries the entry" "$(jq -r '.prs[] | select(.number == 8) | .body' "$GH_DB")"
eq "  ... titled for the reopen" "docs(roadmap): reopen MV1, the plugin list, on a reported failure" "$(jq -r '.prs[] | select(.number == 8) | .title' "$GH_DB")"
plain_body "  ... a plain body: no tool, coordinator, opener, entry or hash" 8
grep -qE 'pr merge|/merges|pulls/[0-9]+/merge' "$GH_DB.calls" && bad "  ... never merged" "$(calls)" || ok "  ... never merged"
eq "  ... a milestone-reopen row" "milestone-reopen|MV1 [#8](https://github.com/acme/widgets/pull/8)|the roadmap on main reads MV1 In progress (entry $NF)" \
    "$(live | jq -r '.side_effects[0] | "\(.action)|\(.target)|\(.how_to_confirm)"')"
eq "--list names its Action" '[{"unit":"MV1","action":"milestone-reopen"}]' "$(bash "$RS" "${RM[@]}" --list | jq -c 'map({unit, action})')"
bash "$RA" "${RM[@]}" --list | jq -e '.[-1].kind == "roadmap-status" and (.[-1].text | test("A failure of Evidence clause 2 of MV1"))' >/dev/null \
    && ok "  ... told as an entry" || bad "  ... told as an entry" "$(bash "$RA" "${RM[@]}" --list | jq -r '.[-1].text')"
fentry "$T/f5.txt" MV1 1 "the list printed nothing"
rrefuse "a second failure while the reopen edit is pending opens nothing" MV1 "$T/f5.txt"
grep -q 'already pending' "$T/err" && ok "  ... saying an edit is pending" || bad "  ... saying an edit is pending" "$(cat "$T/err")"

echo "== --reopen: --confirm =="
bash "$RS" "${W[@]}" --confirm MV1 >/dev/null 2>"$T/err"; eq "--confirm while main still reads Done is 1" 1 $?
eq "  ... and leaves the row" 1 "$(live | jq '.side_effects | length')"
# In progress on main by some other hand, with no reopen line: not this edit.
sed 's/^\*\*Status:\*\* Done$/**Status:** In progress/' "$T/mvd.md" | awk '/^### MV3/ { m = 1 } m && /^\*\*Status:\*\*/ { print "**Status:** Done"; m = 0; next } { print }' > "$T/hand.md"
db '.files["acme/widgets"]["main:docs/roadmaps/ROADMAP-plugin-system.md"] = $r' --arg r "$(cat "$T/hand.md")"
bash "$RS" "${W[@]}" --confirm MV1 >/dev/null 2>"$T/err"; eq "--confirm with MV1 In progress but no reopen line on main is 1" 1 $?
grep -q 'is no reopen this run wrote' "$T/err" && ok "  ... saying so" || bad "  ... saying so" "$(cat "$T/err")"
db '.files["acme/widgets"]["main:docs/roadmaps/ROADMAP-plugin-system.md"] = $r' --arg r "$(on_branch "$PRR")"
db '(.comments[] | select((.id | tostring) == $i)).body |= sub("listed as installed"; "fine after all")' --arg i "${URLF##*#issuecomment-}"
bash "$RS" "${W[@]}" --confirm MV1 >/dev/null 2>"$T/err"; eq "--confirm refuses a failure entry whose text no longer hashes to its Progress line" 65 $?
eq "  ... and writes nothing" "1 0" "$(live | jq '.side_effects | length') $(live | jq '[(.work // [])[] | select(.kind == "rework")] | length')"
db '(.comments[] | select((.id | tostring) == $i)).body |= sub("fine after all"; "listed as installed")' --arg i "${URLF##*#issuecomment-}"
bash "$RS" "${W[@]}" --confirm MV1 >/dev/null 2>"$T/err"; rc=$?; eq "--confirm once main reads MV1 In progress with the reopen line" 0 $rc; [ $rc = 0 ] || cat "$T/err"
eq "  ... removes the row and writes a rework row from the failure" \
    "0|failure ${URLF##*#issuecomment-}|Evidence clause 2 failed: the removed manifest was listed as installed" \
    "$(live | jq '.side_effects | length')|$(live | jq -r '[.work[] | select(.kind == "rework" and .item == "MV1")][0] | "\(.who)|\(.next)"')"
bash "$RA" "${RM[@]}" --list | jq -e '.[-1].kind == "roadmap-status" and (.[-1].text | test("goes back to pick with a rework row"))' >/dev/null \
    && ok "  ... told as an entry" || bad "  ... told as an entry" "$(bash "$RA" "${RM[@]}" --list | jq -r '.[-1].text')"

echo "== --reopen: --drop, and a long report =="
rs_seed
fentry "$T/f6.txt" MV1 1 "$(head -c 600 /dev/zero | tr '\0' 'x')"
N6=$(fpost "$T/f6.txt")
bash "$RS" "${W[@]}" --reopen MV1 --entry "$N6" >/dev/null 2>"$T/err"; eq "a 600-byte What was seen opens its edit" 0 $?
bash "$RS" "${W[@]}" --drop MV1 --reason "closed unmerged: the report was a misread" >/dev/null 2>"$T/err"; eq "--drop removes the reopen row" "0 0" "$? $(live | jq '.side_effects | length')"
NPR=$(jq '.prs | length' "$GH_DB")
bash "$RS" "${W[@]}" --reopen MV1 --entry "$N6" >/dev/null 2>"$T/err"; eq "after --drop the same entry's --reopen is refused" "65 0" "$? $(( $(jq '.prs | length' "$GH_DB") - NPR ))"
N7=$(fpost "$T/f6.txt")
bash "$RS" "${W[@]}" --reopen MV1 --entry "$N7" >/dev/null 2>"$T/err"; eq "  ... and the failure written again opens a new edit" "0 1" "$? $(( $(jq '.prs | length' "$GH_DB") - NPR ))"
db '.files["acme/widgets"]["main:docs/roadmaps/ROADMAP-plugin-system.md"] = $r' --arg r "$(on_branch "$(jq -r '.prs[-1].headRefName' "$GH_DB")")"
bash "$RS" "${W[@]}" --confirm MV1 >/dev/null 2>"$T/err"; eq "  ... which confirms" 0 $?
live | jq -r '[.work[] | select(.kind == "rework")][0].next' > "$T/next.txt"
eq "  ... into a rework text cut to 600 bytes, ending ..." "600 true" \
    "$(tr -d '\n' < "$T/next.txt" | LC_ALL=C wc -c | tr -d ' ') $(grep -q '^Evidence clause 1 failed: x*\.\.\.$' "$T/next.txt" && echo true)"
seed
fentry "$T/ff.txt" "Feature 1" 1 "the loader failed"
bash "$RS" "${W[@]}" --reopen "Feature 1" --entry "$(fpost "$T/ff.txt")" >/dev/null 2>"$T/err"
eq "--reopen on a feature roadmap is refused" 65 $?
eq "  ... opening nothing" 0 "$(jq '.prs | length' "$GH_DB")"

# ---- a roadmap/v3 milestone roadmap, its record written under Feature N ------
# The same milestones as mv.md under `## Milestones` with `### Milestone N:`
# headings; the record names them `Feature N`, as a coordinator's record did
# before the roadmap was renamed, and every lookup still finds them.
sed -e 's/^schema: roadmap\/v2$/schema: roadmap\/v3/' -e 's/^## Features$/## Milestones/' \
    -e 's/^### MV\([0-9]\): /### Milestone \1: /' -e 's/^\*\*Dependencies:\*\* MV1$/**Dependencies:** Feature 1/' \
    -e 's/^- 2026-10-01: MV1 and MV2 started$/- 2026-10-01: Milestones 1 and 2 started/' "$T/mv.md" > "$T/mv3.md"
MV3=$(cat "$T/mv3.md")
mv3_seed() { # mv3_seed [roadmap-file]: holdings `Feature 1: the plugin list` and `Feature 2: the host serves`
    db_init
    issue7
    db '.files["acme/widgets"]["main:docs/roadmaps/ROADMAP-plugin-system.md"] = $r' --arg r "$(cat "${1:-$T/mv3.md}")"
    seed_session "$SR" "$(record_json roadmap plugin-system | jq -c --argjson a "$(holding plugin-list '{"unit": "Feature 1: the plugin list", "pull_request": ""}')" \
        --argjson c "$(holding mv2-host '{"unit": "Feature 2: the host serves", "pull_request": ""}')" '.holdings = [$a, $c]')"
}

echo "== roadmap/v3: --unit, --verdict and --confirm on a record that names Feature N =="
mv3_seed
OUT=$(bash "$RS" "${W[@]}" --unit "Feature 1" 2>"$T/err"); rc=$?
eq "--unit Feature 1 on a v3 roadmap marks Milestone 1's verdict owed" "0 verdict-owed Feature 1" "$rc $OUT"
eq "  ... Who the holding that names it Feature 1" "plugin-list|verdict owed since $TODAY" "$(owed "Feature 1")"
bash "$RS" "${W[@]}" --unit "Feature 01" >/dev/null 2>"$T/err"; eq "Feature 01 is no Milestone 1" 65 $?
bash "$RS" "${W[@]}" --unit "Feature 3" >/dev/null 2>"$T/err"; eq "Feature 3 finds Milestone 3, already Done" 65 $?
grep -q 'already reads Done' "$T/err" && ok "  ... saying so" || bad "  ... saying so" "$(cat "$T/err")"
ventry "$T/v3v.txt" "Feature 1" verified coordinate-plugins "acme/widgets#12, acme/widgets#3" fits none none held held
N3=$(post "$T/v3v.txt")
reset_calls
OUT=$(bash "$RS" "${W[@]}" --verdict "Feature 1" --entry "$N3" 2>"$T/err"); rc=$?
eq "a verified verdict naming Feature 1 opens the roadmap pull request" "0 https://github.com/acme/widgets/pull/8" "$rc $OUT"
URL3=$(posted "$N3")
[ $rc = 0 ] || printf '     %s\n' "$(cat "$T/err")"
PRB3=$(jq -r '.prs[] | select(.number == 8) | .headRefName' "$GH_DB")
HASH3=$( (sha256sum < "$T/v3v.txt" 2>/dev/null || shasum -a 256 < "$T/v3v.txt") | cut -c1-8)
diff "$T/mv3.md" <(on_branch "$PRB3") > "$T/d"
eq "  ... writing Done, Delivered and a Progress line into ### Milestone 1:, and nothing else" \
    "$(printf '%s\n' '21d20' '< **Needs:** `needs-design` -- the list layout' '23,24c22,23' '< **Status:** In progress' '< **Delivered:** acme/widgets#3' '---' '> **Status:** Done' '> **Delivered:** acme/widgets#3, acme/widgets#12' '52a52' "> - $TODAY: Milestone 1 -- verified, checked by coordinate-plugins ($URL3, $HASH3)")" "$(cat "$T/d")"
eq "  ... titled for the milestone as the roadmap heads it" "docs(roadmap): record Milestone 1, the plugin list, as done on its verdict" "$(jq -r '.prs[] | select(.number == 8) | .title' "$GH_DB")"
eq "  ... its row keeps the record's tag" "milestone-done|Feature 1 [#8](https://github.com/acme/widgets/pull/8)" "$(live | jq -r '.side_effects[0] | "\(.action)|\(.target)"')"
db '.files["acme/widgets"]["main:docs/roadmaps/ROADMAP-plugin-system.md"] = $r' --arg r "$(on_branch "$PRB3")"
bash "$RS" "${W[@]}" --confirm "Milestone 1" >/dev/null 2>"$T/err"; rc=$?
eq "--confirm Milestone 1 finds the row written for Feature 1" 0 $rc; [ $rc = 0 ] || cat "$T/err"
eq "  ... and clears it and the verdict-owed row" "0 none" "$(live | jq '.side_effects | length') $(owed "Feature 1")"

echo "== roadmap/v3: --reopen on a failure naming Feature 1 =="
on_branch "$PRB3" > "$T/mv3d.md"
mv3_seed "$T/mv3d.md"
fentry "$T/f3v.txt" "Feature 1" 2 "the removed manifest was listed as installed"
NF3=$(fpost "$T/f3v.txt")
reset_calls
OUT=$(bash "$RS" "${W[@]}" --reopen "Feature 1" --entry "$NF3" 2>"$T/err"); rc=$?
eq "a failure naming Feature 1 against Done Milestone 1 opens the reopen pull request" "0 https://github.com/acme/widgets/pull/8" "$rc $(head -1 <<<"$OUT")"
URLF3=$(posted "$NF3")
[ $rc = 0 ] || printf '     %s\n' "$(cat "$T/err")"
eq "  ... naming Milestone 2, whose Dependencies prose reads Feature 1 and whose holding names Feature 2" "held-dependent Milestone 2 mv2-host" "$(printf '%s\n' "$OUT" | sed -n '2,$p')"
PRR3=$(jq -r '.prs[] | select(.number == 8) | .headRefName' "$GH_DB")
HASHF3=$( (sha256sum < "$T/f3v.txt" 2>/dev/null || shasum -a 256 < "$T/f3v.txt") | cut -c1-8)
diff "$T/mv3d.md" <(on_branch "$PRR3") > "$T/d"
eq "  ... returning Milestone 1 to In progress with the reopen Progress line, and nothing else" \
    "$(printf '%s\n' '22c22' '< **Status:** Done' '---' '> **Status:** In progress' '52a53' "> - $TODAY: Milestone 1 -- reopened: clause 2 failed, reported by an operator ($URLF3, $HASHF3)")" "$(cat "$T/d")"
db '.files["acme/widgets"]["main:docs/roadmaps/ROADMAP-plugin-system.md"] = $r' --arg r "$(on_branch "$PRR3")"
bash "$RS" "${W[@]}" --confirm "Feature 1" >/dev/null 2>"$T/err"; rc=$?
eq "--confirm finds the Milestone 1 reopen line for Feature 1" 0 $rc; [ $rc = 0 ] || cat "$T/err"
eq "  ... and writes the rework row under the record's tag" "0|failure ${URLF3##*#issuecomment-}|Evidence clause 2 failed: the removed manifest was listed as installed" \
    "$(live | jq '.side_effects | length')|$(live | jq -r '[.work[] | select(.kind == "rework" and .item == "Feature 1")][0] | "\(.who)|\(.next)"')"

eq "no record issue was read or written, only the roadmap pull request's comments" "" "$(record_issue_calls | grep -v 'issues/8/comments')"

echo "== --confirm once the roadmap moved to docs/roadmaps/done/ (shirabe#1512) =="
# The pull request that finishes the roadmap may set it Done and move it to
# docs/roadmaps/done/ in one go; the verdict-owed row still clears.
mv_seed
bash "$RS" "${W[@]}" --unit MV1 >/dev/null 2>&1
ventry "$T/vd.txt" MV1 verified coordinate-plugins "acme/widgets#12, acme/widgets#3" fits none none held held
ND=$(post "$T/vd.txt")
bash "$RS" "${W[@]}" --verdict MV1 --entry "$ND" >/dev/null 2>"$T/err"; eq "the verdict's edit opens" 0 $?
PRD=$(jq -r '.prs[-1].headRefName' "$GH_DB")
db '.files["acme/widgets"] |= del(.["main:docs/roadmaps/ROADMAP-plugin-system.md"])'
bash "$RS" "${W[@]}" --confirm MV1 >/dev/null 2>"$T/err"; eq "--confirm with the roadmap at neither path exits 2" 2 $?
grep -q 'docs/roadmaps/done/ROADMAP-plugin-system.md' "$T/err" && ok "  ... naming its done/ path too" || bad "  ... naming its done/ path too" "$(cat "$T/err")"
eq "  ... and leaves the row and the mark" "1 plugin-list|verdict owed since $TODAY" "$(live | jq '.side_effects | length') $(owed MV1)"
db '.files["acme/widgets"]["main:docs/roadmaps/done/ROADMAP-plugin-system.md"] = $r' --arg r "$(on_branch "$PRD")"
bash "$RS" "${W[@]}" --confirm MV1 >/dev/null 2>"$T/err"; rc=$?
eq "--confirm reads the roadmap at docs/roadmaps/done/, MV1 Done there" 0 $rc; [ $rc = 0 ] || cat "$T/err"
eq "  ... and clears the row and the verdict-owed mark" "0 none" "$(live | jq '.side_effects | length') $(owed MV1)"

# ---- --confirm moves the milestone's issue (DESIGN-roadmap-milestone-issues) -
# The same roadmap with its pointers recorded: the roadmap's issue
# acme/widgets#40, MV1's #41 and MV2's #42, both linked under #40. The issue
# calls roadmap-issues.sh makes go to its own gh stand-in, whose issue state
# and ClosedEvent closer are fixtures; every other call to this suite's.
awk '/^status: Active$/ { print; print "issue: acme/widgets#40"; next }
     /^### MV/ { m = substr($2, 3, 1) }
     /^\*\*Status:\*\*/ { print; if (m == 1 || m == 2) print "**Issue:** acme/widgets#4" m; next } { print }' "$T/mv.md" > "$T/mvi.md"
MVI=$(cat "$T/mvi.md")
RIGH_STUB="$HERE/../../roadmap/scripts/testdata/gh"
COORD_GH="$HERE/testdata/gh"
mkdir -p "$T/ribin"
cat > "$T/ribin/gh" <<EOF
#!/usr/bin/env bash
case "\$1 \${2-} \${3-}" in
    "api graphql "*|"issue close "*|"issue reopen "*|"api --method PATCH") exec "$RIGH_STUB" "\$@" ;;
esac
case "\$*" in
    *" --jq .visibility"|*"/sub_issues "*|"api repos/"*"/issues/"*" --jq .id") exec "$RIGH_STUB" "\$@" ;;
esac
exec "$COORD_GH" "\$@"
EOF
chmod +x "$T/ribin/gh"
export RI_GH="$T/righ"
# ri_world: GitHub's side of the issues, each open and linked.
ri_world() {
    rm -rf "$RI_GH"
    mkdir -p "$RI_GH/vis" "$RI_GH/issues"
    echo public > "$RI_GH/vis/acme_widgets"
    : > "$RI_GH/calls"
    for n in 40 41 42; do printf 'title' > "$RI_GH/issues/acme_widgets_$n.title"; done
    printf '%s\n' "acme/widgets#40 acme/widgets#41" "acme/widgets#40 acme/widgets#42" > "$RI_GH/links"
}
# ri_issue <n> <STATE> <REASON|-> <merged|other|->: acme/widgets#n as GitHub holds it.
ri_issue() {
    local f="$RI_GH/issues/acme_widgets_$1"
    echo "$2" > "$f.state"
    rm -f "$f.reason" "$f.closer"
    [ "$3" = - ] || echo "$3" > "$f.reason"
    [ "$4" = - ] || echo "$4" > "$f.closer"
}
ri_have() { local f="$RI_GH/issues/acme_widgets_$1"; echo "$(cat "$f.state") $(cat "$f.reason" 2>/dev/null)"; }
ri_writes() { grep -E '^(issue (close|reopen)|api --method (PATCH|POST))' "$RI_GH/calls"; }
# mvi_seed <MV1 status>: main reads MVI with MV1 at that status, and the
# record holds MV1's pending milestone-done row (its verdict's edit).
mvi_seed() {
    mv_seed "$(record_json roadmap plugin-system | jq -c '.side_effects = [{action: "milestone-done", target: "MV1 [#5](https://github.com/acme/widgets/pull/5)", verified_head: "", attempted: "2026-09-26T07:00Z", how_to_confirm: "the roadmap on main reads MV1 Done (entry 1)"}]')"
    db '.files["acme/widgets"]["main:docs/roadmaps/ROADMAP-plugin-system.md"] = $r' \
        --arg r "$(printf '%s\n' "$MVI" | awk -v s="$1" '!d && /^\*\*Status:\*\* In progress$/ { print "**Status:** " s; d = 1; next } { print }')"
    ri_world
}
PATH_BEFORE=$PATH
PATH="$T/ribin:$PATH"

echo "== --confirm: a verified verdict keeps the merge-closed issue closed =="
mvi_seed Done
ri_issue 41 CLOSED COMPLETED merged
OUT=$(bash "$RS" "${W[@]}" --confirm MV1 2>"$T/err"); rc=$?
eq "--confirm removes the row and prints unchanged for MV1's issue" "0 0|unchanged acme/widgets#41|$SR" "$rc $(live | jq '.side_effects | length')|${OUT//$'\n'/|}"
eq "  ... no issue write; it stays closed as completed" "|CLOSED COMPLETED" "$(ri_writes)|$(ri_have 41)"

echo "== --confirm: Dropped sets the reason to not planned =="
mvi_seed Dropped
ri_issue 41 CLOSED COMPLETED merged
OUT=$(bash "$RS" "${W[@]}" --confirm MV1 2>"$T/err"); rc=$?
eq "--confirm prints closed not-planned" "0|closed acme/widgets#41 not-planned|$SR" "$rc|${OUT//$'\n'/|}"
eq "  ... and the issue's state reason is not planned" "CLOSED NOT_PLANNED" "$(ri_have 41)"

echo "== --confirm: Done with the issue still open closes it =="
mvi_seed Done
OUT=$(bash "$RS" "${W[@]}" --confirm MV1 2>"$T/err"); rc=$?
eq "--confirm prints closed completed" "0|closed acme/widgets#41 completed|$SR" "$rc|${OUT//$'\n'/|}"
eq "  ... through gh issue close, as completed" "issue close 41 --repo acme/widgets --reason completed|CLOSED COMPLETED" "$(ri_writes)|$(ri_have 41)"

echo "== --confirm: a GitHub failure during the sync =="
mvi_seed Done
echo graphql > "$RI_GH/fail"
OUT=$(bash "$RS" "${W[@]}" --confirm MV1 2>"$T/err"); rc=$?
eq "--confirm exits 0 as without the failure, naming the sync that redoes it" \
    "0 0|issue-sync-failed MV1 read -- roadmap-issues.sh sync docs/roadmaps/ROADMAP-plugin-system.md --tag MV1 --confirmed|$SR" \
    "$rc $(live | jq '.side_effects | length')|${OUT//$'\n'/|}"
eq "  ... and no issue write" "" "$(ri_writes)"

echo "== --confirm: a changes-needed verdict reopens the merge-closed issue =="
mv_seed
db '.files["acme/widgets"]["main:docs/roadmaps/ROADMAP-plugin-system.md"] = $r' --arg r "$MVI"
ri_world
bash "$RS" "${W[@]}" --unit MV2 >/dev/null 2>&1
ventry "$T/vi.txt" MV2 "changes needed" coordinate-plugins none fits none "answer on the public name" "not held"
NI=$(post "$T/vi.txt")
bash "$RS" "${W[@]}" --verdict MV2 --entry "$NI" >/dev/null 2>"$T/err"; rc=$?
eq "the changes-needed verdict's edit opens" 0 $rc; [ $rc = 0 ] || cat "$T/err"
db '.files["acme/widgets"]["main:docs/roadmaps/ROADMAP-plugin-system.md"] = $r' --arg r "$(on_branch "$(jq -r '.prs[-1].headRefName' "$GH_DB")")"
ri_issue 42 CLOSED COMPLETED merged
OUT=$(bash "$RS" "${W[@]}" --confirm MV2 2>"$T/err"); rc=$?
eq "--confirm prints reopened for MV2's issue" "0|reopened acme/widgets#42|$SR" "$rc|${OUT//$'\n'/|}"; [ $rc = 0 ] || cat "$T/err"
eq "  ... through gh issue reopen, and the issue is open" "issue reopen 42 --repo acme/widgets|OPEN" "$(ri_writes)|$(cat "$RI_GH/issues/acme_widgets_42.state")"

echo "== --confirm: a reopen to In progress reopens the issue =="
printf '%s\n' "$MVI" | awk '!d && /^\*\*Status:\*\* In progress$/ { print "**Status:** Done"; d = 1; next } { print }' > "$T/mvdi.md"
mv_seed "$(record_json roadmap plugin-system | jq -c --argjson h "$(holding mv2-host '{"unit": "MV2: the host serves", "pull_request": ""}')" '.holdings = [$h]')"
db '.files["acme/widgets"]["main:docs/roadmaps/ROADMAP-plugin-system.md"] = $r' --arg r "$(cat "$T/mvdi.md")"
ri_world
ri_issue 41 CLOSED COMPLETED merged
fentry "$T/fi.txt" MV1 2 "the removed manifest was listed as installed"
bash "$RS" "${W[@]}" --reopen MV1 --entry "$(fpost "$T/fi.txt")" >/dev/null 2>"$T/err"; rc=$?
eq "the reopen edit opens" 0 $rc; [ $rc = 0 ] || cat "$T/err"
db '.files["acme/widgets"]["main:docs/roadmaps/ROADMAP-plugin-system.md"] = $r' --arg r "$(on_branch "$(jq -r '.prs[-1].headRefName' "$GH_DB")")"
OUT=$(bash "$RS" "${W[@]}" --confirm MV1 2>"$T/err"); rc=$?
eq "--confirm prints reopened for MV1's issue" "0|reopened acme/widgets#41|$SR" "$rc|${OUT//$'\n'/|}"; [ $rc = 0 ] || cat "$T/err"
eq "  ... and the issue is open" "OPEN" "$(cat "$RI_GH/issues/acme_widgets_41.state")"

# ---- --confirm with held pull requests on: the done edit on the held PR -----
# MV1's issue acme/widgets#41 is held by the fleet's draft acme/widgets#9 on
# docs/plugin-system, whose roadmap reads MV1 In progress. held-read.sh is a
# stand-in answering class mine for #9.
HF=0123456789abcdef0123456789abcdef
HB=docs/plugin-system
HRM=docs/roadmaps/ROADMAP-plugin-system.md
cat > "$T/held-read" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "${HELD_READ_OUT:-holder=mine
pr=acme/widgets#9 class=mine silent=no}"
EOF
chmod +x "$T/held-read"
# held_seed <MV1 status on main> [record-json]: main and the held branch read
# MVI with MV1 at that status (main) and In progress (the branch); the
# session's fleet holds #9 for MV1's issue; the record holds MV1's
# verdict-owed row and no pending row.
held_seed() {
    mv_seed "${2:-$(record_json roadmap plugin-system | jq -c --arg d "$TODAY" '.work = [{item: "MV1", kind: "verdict-owed", who: "none", next: ("verdict owed since " + $d), wakes: "0", updated: "2026-09-26T07:00Z"}]')}"
    db '.files["acme/widgets"]["main:" + $p] = $r' --arg p "$HRM" \
        --arg r "$(printf '%s\n' "$MVI" | awk -v s="$1" '!d && /^\*\*Status:\*\* In progress$/ { print "**Status:** " s; d = 1; next } { print }')"
    db '.branches["acme/widgets"][$b] = "c000000000000000000000000000000000000009" | .files["acme/widgets"][$b + ":" + $p] = $r
        | .prs += [{repo: "acme/widgets", number: 9, title: "feat: load plugins", body: "Loads plugins by name.\n\nCloses #41.\n\n---\n\nNotes.", state: "OPEN", isDraft: true,
                    isCrossRepository: false, baseRefName: "main", headRefName: $b, headRefOid: "c000000000000000000000000000000000000009", author: "coord"}]' \
        --arg b "$HB" --arg p "$HRM" --arg r "$MVI"
    mkdir -p "$KOTO_STORE/context/$SR" "$KOTO_STORE/context/fleet-$HF/held/acme/widgets"
    printf '%s' "$HF" > "$KOTO_STORE/context/$SR/fleet_id"
    jq -nc --arg b "$HB" '{branch: $b, issue: "acme/widgets#41", number: 9, plan: null, repo: "acme/widgets", state: "held"}' \
        > "$KOTO_STORE/context/fleet-$HF/held/acme/widgets/9.json"
    ri_world
    reset_calls
}
held_confirm() { OUT=$(SHIRABE_HELD_PR=on RS_HELD_READ="$T/held-read" bash "$RS" "${W[@]}" --confirm MV1 2>"$T/err"); rc=$?; }
held_branch() { jq -r --arg k "$HB:$HRM" '.files["acme/widgets"][$k]' "$GH_DB"; }

echo "== --confirm, held: the done edit goes onto the open held pull request =="
held_seed "In progress"
held_confirm
eq "--confirm prints held-edit and exits 1" "1|held-edit https://github.com/acme/widgets/pull/9" "$rc|$OUT"
eq "  ... no pull request opened, one contents commit on the held branch" "0 1" \
    "$(grep -c 'pr create' "$GH_DB.calls") $(grep -c "PUT repos/acme/widgets/contents/$HRM" "$GH_DB.calls")"
eq "  ... the held branch reads MV1 Done, and only that line changed" "1" \
    "$(diff <(printf '%s\n' "$MVI") <(held_branch) | grep -c '^[<>]' | awk '{ print ($1 == 2) }')"
grep -q '^> \*\*Status:\*\* Done$' <(diff <(printf '%s\n' "$MVI") <(held_branch)) && ok "  ... MV1's Status line reads Done" \
    || bad "  ... MV1's Status line reads Done" "$(diff <(printf '%s\n' "$MVI") <(held_branch))"
eq "  ... the draft is marked ready" "false" "$(jq -r '.prs[] | select(.number == 9) | .isDraft' "$GH_DB")"
eq "  ... no issue write and the verdict-owed row stays" "|verdict owed since $TODAY" "$(ri_writes)|$(owed MV1 | cut -d'|' -f2)"
held_confirm
eq "  ... run again: held-edit again, no second commit" "1 0" "$rc $(grep -c "PUT repos/acme/widgets/contents/$HRM" "$GH_DB.calls" | awk '{ print $1 - 1 }')"

echo "== --confirm, held: a change outside MV1's section is refused =="
held_seed "In progress"
db '.files["acme/widgets"][$k] |= sub("The host answers on its public name."; "The host answers on any name.")' --arg k "$HB:$HRM"
held_confirm
eq "--confirm exits 3 with one next= line" "3 1" "$rc $(grep -c '^next=' <<<"$OUT")"
eq "  ... nothing committed and the draft left a draft" "0 true" \
    "$(grep -c 'PUT repos' "$GH_DB.calls") $(jq -r '.prs[] | select(.number == 9) | .isDraft' "$GH_DB")"

echo "== --confirm, held: one that still has its opening title and body isn't marked ready =="
held_seed "In progress"
db '(.prs[] | select(.number == 9)) |= (.title = "Plugins load by name" | .body = "Closes #41.\n\nThe description is written when there is work to show.\n")'
held_confirm
eq "--confirm exits 3, nothing committed, still a draft" "3 0 true" \
    "$rc $(grep -c 'PUT repos' "$GH_DB.calls") $(jq -r '.prs[] | select(.number == 9) | .isDraft' "$GH_DB")"
eq "  ... next= says what to write and to confirm again" \
    "next=write a Conventional Commits title and a body: what the change does, the line \"Closes #41.\", a line holding only ---, then notes for the reviewer on https://github.com/acme/widgets/pull/9 with gh pr edit, then run --confirm MV1 again" "$OUT"
db '(.prs[] | select(.number == 9)) |= (.title = "feat: load plugins" | .body = "Loads plugins by name.\n\nCloses #41.\n\n---\n\nNotes.")'
held_confirm
eq "  ... once written, --confirm goes on" "1|held-edit https://github.com/acme/widgets/pull/9" "$rc|$OUT"

echo "== --confirm, held: a held pull request from another repository is refused =="
held_seed "In progress"
db '(.prs[] | select(.number == 9) | .isCrossRepository) = true'
held_confirm
eq "--confirm exits 65, nothing committed" "65 0" "$rc $(grep -c 'PUT repos' "$GH_DB.calls")"

echo "== --confirm, held: a pull request held-read.sh doesn't read as mine is refused =="
held_seed "In progress"
HELD_READ_OUT="holder=other
pr=acme/widgets#9 class=cant-tell silent=no" held_confirm
eq "--confirm exits 65, nothing committed" "65 0" "$rc $(grep -c 'PUT repos' "$GH_DB.calls")"

echo "== --confirm, held: once the held pull request merged =="
held_seed Done
db '(.prs[] | select(.number == 9) | .state) = "MERGED"'
held_confirm
eq "--confirm closes the issue after the merge and prints the session" "0|closed acme/widgets#41 completed|$SR" "$rc|${OUT//$'\n'/|}"
[ $rc = 0 ] || cat "$T/err"
eq "  ... the verdict-owed row is cleared, no pull request opened" "none 0" "$(owed MV1) $(grep -c 'pr create' "$GH_DB.calls")"

echo "== --confirm, held: another milestone landed since the branch started =="
# set_status <tag> <status>: the roadmap on stdin with TAG's Status line set.
set_status() { awk -v t="### $1: " -v s="$2" '/^### / { b = index($0, t) == 1 } b && /^\*\*Status:\*\* / { print "**Status:** " s; next } { print }'; }
main_rm() { jq -r --arg k "main:$HRM" '.files["acme/widgets"][$k]' "$GH_DB"; }
BASE_AT=b000000000000000000000000000000000000001
held_seed "In progress"
db '.files["acme/widgets"][$b + ":" + $p] = $r | .files["acme/widgets"]["main:" + $p] = $m | .merge_base["acme/widgets"]["main..." + $h] = $b' \
    --arg b "$BASE_AT" --arg h "$HB" --arg p "$HRM" --arg r "$MVI" --arg m "$(printf '%s\n' "$MVI" | set_status MV2 Done)"
held_confirm
eq "MV2's landing isn't read as the pull request's own change" "1|held-edit https://github.com/acme/widgets/pull/9" "$rc|$OUT"
eq "  ... the commit on the held branch changes MV1's Status line alone" "$(printf '%s\n' "$MVI" | set_status MV1 Done)" "$(held_branch)"
printf '%s\n' "$MVI" > "$T/m.base"; held_branch > "$T/m.ours"; main_rm > "$T/m.theirs"
git merge-file -p "$T/m.ours" "$T/m.base" "$T/m.theirs" > "$T/m.out"; rc=$?
eq "  ... and the merge keeps both milestones Done" "0 $(printf '%s\n' "$MVI" | set_status MV1 Done | set_status MV2 Done)" "$rc $(cat "$T/m.out")"
db '.files["acme/widgets"][$k] |= sub("The host answers on its public name."; "The host answers on any name.")' --arg k "$HB:$HRM"
reset_calls
held_confirm
eq "a change of its own outside MV1's section is still refused" "3 0" "$rc $(grep -c 'PUT repos' "$GH_DB.calls")"

echo "== --confirm, held: the table and graph follow the landed milestone =="
# The roadmap has a generated line (the stand-in populate's `Table:`), which
# the held pull request left as it was.
MVT=$(printf '%s\n\n## Implementation Issues\n\nTable: MV1=In progress MV2=Not started MV3=Done\n\n## Dependency Graph\n' "$(printf '%s\n' "$MVI" | set_status MV2 "Not started")")
main_is() { db '.files["acme/widgets"]["main:" + $p] = $r' --arg p "$HRM" --arg r "$1"; }
# pending_row: the record's roadmap edits, each as `action|target|how`.
pending_row() { live | jq -r '[.side_effects[] | "\(.action)|\(.target)|\(.how_to_confirm)"] | join(";")'; }
HOW="the roadmap on main gives each milestone the same status in its table and graph as in its section"
landed_seed() {
    held_seed Done
    main_is "$(printf '%s\n' "$MVT" | set_status MV1 Done)"
    db '(.prs[] | select(.number == 9) | .state) = "MERGED"'
}
landed_seed
held_confirm
TURL=$(sed -n 's/^table-edit //p' <<<"$OUT"); TN=${TURL##*/}
eq "--confirm clears the verdict and names the pull request that corrects the table" "0 none https://github.com/acme/widgets/pull/$TN" "$rc $(owed MV1) $TURL"
eq "  ... it changes the generated line and nothing else" \
    "$(printf '%s\n' "$MVT" | set_status MV1 Done | sed 's/^Table:.*/Table: MV1=Done MV2=Not started MV3=Done/')" "$(on_branch "$(jq -r --argjson n "${TN:-0}" '.prs[] | select(.number == $n) | .headRefName' "$GH_DB")")"
eq "  ... it's the record's one pending edit" "roadmap-status|MV1 [#$TN]($TURL)|$HOW" "$(pending_row)"
eq "  ... its title and body can be its squash commit" "docs(roadmap): bring the table and graph up to date 1" \
    "$(jq -r --argjson n "${TN:-0}" '.prs[] | select(.number == $n) | "\(.title) \([.body | split("\n")[] | select(. == "---")] | length)"' "$GH_DB")"
held_confirm
eq "while it's open, --confirm waits for it" "1 roadmap-status|MV1 [#$TN]($TURL)|$HOW" "$rc $(pending_row)"
# MV2 lands before the correction does: the merge leaves MV2's entry behind.
main_is "$(printf '%s\n' "$MVT" | set_status MV1 Done | set_status MV2 Done | sed 's/^Table:.*/Table: MV1=Done MV2=Not started MV3=Done/')"
db '(.prs[] | select(.number == $n) | .state) = "MERGED"' --argjson n "${TN:-0}"
sleep 1
held_confirm
TURL2=$(sed -n 's/^table-edit //p' <<<"$OUT"); TN2=${TURL2##*/}
eq "once it merged, --confirm finds what landed meanwhile" "0 roadmap-status|MV1 [#$TN2]($TURL2)|$HOW" "$rc $(pending_row)"
eq "  ... in a second pull request" "yes" "$([ -n "$TN2" ] && [ "$TN2" != "$TN" ] && echo yes)"
db '(.prs[] | select(.number == $n) | .state) = "CLOSED"' --argjson n "${TN2:-0}"
held_confirm
eq "closed unmerged, --confirm says to drop it" "1 1" "$rc $(grep -c -- '--drop "MV1" --reason' "$T/err")"
main_is "$(printf '%s\n' "$MVT" | set_status MV1 Done | set_status MV2 Done | sed 's/^Table:.*/Table: MV1=Done MV2=Done MV3=Done/')"
db '(.prs[] | select(.number == $n) | .state) = "MERGED"' --argjson n "${TN2:-0}"
reset_calls
held_confirm
eq "a roadmap that agrees ends it: no row, no pull request" "0||0" "$rc|$(pending_row)|$(grep -c 'pr create' "$GH_DB.calls")"

echo "== --confirm, held: when the table is left alone =="
landed_seed
: > "$T/populate.fail"
held_confirm
populate_warn="table and graph weren't checked or corrected"
eq "a populate that fails is a warning, and the confirmation stands" "0 none 1" "$rc $(owed MV1) $(grep -c "$populate_warn" "$T/err")"
rm -f "$T/populate.fail"
held_seed Done "$(record_json roadmap plugin-system | jq -c --arg d "$TODAY" '.work = [{item: "MV1", kind: "verdict-owed", who: "none", next: ("verdict owed since " + $d), wakes: "0", updated: "2026-09-26T07:00Z"}]
    | .side_effects = [{action: "milestone-done", target: "MV2 [#5](https://github.com/acme/widgets/pull/5)", verified_head: "", attempted: "2026-09-26T07:00Z", how_to_confirm: "the roadmap on main reads MV2 Done (entry 1)"}]')"
main_is "$(printf '%s\n' "$MVT" | set_status MV1 Done)"
db '(.prs[] | select(.number == 9) | .state) = "MERGED"'
held_confirm
eq "with another roadmap edit pending nothing is opened" "0 none 0" "$rc $(owed MV1) $(grep -c 'pr create' "$GH_DB.calls")"
mvi_seed Done
main_is "$(printf '%s\n' "$MVT" | set_status MV1 Done)"
reset_calls
OUT=$(SHIRABE_HELD_PR=off bash "$RS" "${W[@]}" --confirm MV1 2>"$T/err"); rc=$?
eq "with the setting off nothing is opened" "0 0" "$rc $(grep -c 'pr create' "$GH_DB.calls")"

echo "== --confirm, held: a verdict's own roadmap pull request is the one to confirm =="
held_seed "In progress" "$(record_json roadmap plugin-system | jq -c '.side_effects = [{action: "milestone-done", target: "MV1 [#5](https://github.com/acme/widgets/pull/5)", verified_head: "", attempted: "2026-09-26T07:00Z", how_to_confirm: "the roadmap on main reads MV1 Done (entry 1)"}]')"
held_confirm
eq "no second done edit goes on the held pull request" "1 0" "$rc $(grep -c 'PUT repos' "$GH_DB.calls")"

echo "== --confirm, held on: a milestone the record doesn't hold is unchanged =="
held_seed "In progress"
rm -f "$KOTO_STORE/context/fleet-$HF/held/acme/widgets/9.json"
held_confirm
eq "--confirm refuses with no pending row, nothing committed" "65 0" "$rc $(grep -c 'PUT repos' "$GH_DB.calls")"

echo "== --confirm, held off: unchanged =="
held_seed "In progress"
OUT=$(SHIRABE_HELD_PR=off RS_HELD_READ="$T/held-read" bash "$RS" "${W[@]}" --confirm MV1 2>"$T/err"); rc=$?
eq "--confirm refuses with no pending row, nothing committed" "65 0" "$rc $(grep -c 'PUT repos' "$GH_DB.calls")"
PATH=$PATH_BEFORE

done_tests roadmap-status_test
