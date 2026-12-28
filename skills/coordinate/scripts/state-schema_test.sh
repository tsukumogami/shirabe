#!/usr/bin/env bash
# state-schema_test.sh -- state-schema.jq checks the coordinator state as JSON,
# and the write core runs it on the next state before anything is written.
#
# Covers: each refusal case fed as the state's JSON to check_record, and
# refused with its message (a disallowed top-level field, a control character,
# an empty required column, a recomputable column, an unknown column, a
# malformed worker, each column grammar, a malformed pull request link, a
# malformed hold or an illegal hold change, an unknown Run key, stored-set rows
# breaking their rules, an illegal Decisions state, transition or stamp, a
# private repository name, a home-directory path and a token-shaped string);
# the legacy `store session` Run row accepted, a `store github` row and any
# other value refused, and the crash-set rows allowed with no store row; the
# Run `role` row, manager or director, passing alone and beside the other rows,
# and `Director`, `lead`, an empty value and two role rows refused; the
# scan over every string in the state (scan_strings): each string path of a
# full state found, a field added at any depth found, a string no column check
# reads refused through check_record, a rotation's reasoning scanned; a valid
# state accepted and given back normalized; the module holding no markdown
# encoding, renderer or record parser (only the reader of a GitHub record's
# archived Decisions rows). Through state-write.sh and the core: a next state
# naming a private repository is refused from its JSON, and a refused schema
# rule, a stale read and a section owned by another writer flag each leave
# every key as it was. For a rule row the writer writes: a cited file's
# sentence split and the normalized match over testdata/standing-rules/cited.md,
# the What's two-part repository tokens, a path starting with `-` refused, and
# the 120-rule and 60-inferred caps.
# The match drops a trailing run of `.`, `!`, `?`, `,`, `;` and `:` (R44),
# and the split takes fences, headings and table lines as R45 says.
# For the brief intake: brief_candidates on
# the testdata/brief-golden briefs (21, 24 and 24 sentences, the ones
# testdata/standing-rules/brief-kept.json lists) and its section rule; the
# opt-in `## Standing rules` mode (near-miss headings and a fenced one fall
# back, a CRLF one switches, only the four rule sections count, an empty one
# gives none) and brief_outside_rules' count; brief_intake_plan's writes
# (indexed, from a start), ends, room and untaken, and its arity;
# briefs_read_start; and the Run briefs-read row's checks.
#
# Needs bash and jq only.
# Usage: bash skills/coordinate/scripts/state-schema_test.sh
# Exit codes: 0 all pass; 1 a failure.
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH"
. "$HERE/testdata/test-lib.sh"
W=2026-09-26T12:00:00Z
SHA40=0123456789abcdef0123456789abcdef01234567
# The shapes the checks refuse, put together at run time: the repository's
# public-content check refuses an added line that spells one out.
FX_UUID="w-6f1c2e3a-1b2c-4d5e-8f90-""123456789abc"
FX_INSTANCE="tsuku+topic-""43e4a66f"
FX_HOME_A="/ho""me/someone/notes"
FX_HOME_B="/Us""ers/bob/x"
FX_TOKEN="gh""p_abcdefghijklmnopqrstuvwxyz0123"

# check <json> [private-repos]: check_record over the JSON. Prints the
# refusal's message, from "refused: " on, or "ok" when it passes.
check() {
    printf '%s' "$1" > "$T/s.json"
    if jq -n -L "$HERE" --slurpfile s "$T/s.json" --arg private "${2-}" 'include "state-schema";
            $s[0] | check_record($private | split(",") | map(gsub("^\\s+|\\s+$"; "")) | map(select(. != ""))) | empty' \
            2> "$T/s.err" < /dev/null; then
        echo ok
    else
        sed -n 's/.*\(refused: \)/\1/p' "$T/s.err" | sed -n 1p
    fi
}
# same <label> <json> <expected substring> [private-repos]: the JSON is refused
# by check_record with a message holding the substring.
same() {
    local got
    got=$(check "$2" "${4-}")
    case "$got" in
        "refused: "*"$3"*) ok "$1" ;;
        *) bad "$1" "want a refusal holding [$3], got [$got]" ;;
    esac
}
# passes <label> <json>: check_record accepts it.
passes() {
    local got
    got=$(check "$2")
    if [ "$got" = ok ]; then ok "$1"; else bad "$1" "schema [$got]"; fi
}

full_record() {
    jq -nc --arg sha "$SHA40" '{
      scope: {kind: "roadmap", name: "plugin-system"},
      holdings: [{unit: "Feature 2", entry_point: "/shirabe:deliver", mode: "--auto", phase: "executing",
                  dispatch_status: "dispatched", return_path: "message", worker: "plugin-registry", repo: "acme/widgets",
                  branch: "feat/x", verified_head: $sha, dispatched: "2026-09-26",
                  pull_request: "[#12](https://github.com/acme/widgets/pull/12)"}],
      deferrals: [{deferral: "flaky test", reason: "not now", raised: "2026-09-25T10:00Z", disposition: ""}],
      side_effects: [{action: "merge", target: "#12", verified_head: $sha, attempted: "2026-09-26T11:02Z", how_to_confirm: "compare blobs on main"}],
      reversals: [{date: "2026-09-26T09:15Z", reversed: "merge on green", now: "hold for release", reason: "release freeze", from: "the human"}]}'
}
with() { full_record | jq -c "$@"; }

echo "== the module's shape =="
# The module holds no markdown encoding, renderer or record parser. Its one
# reader of markdown is the archived Decisions rows a GitHub record's body put
# in `decisions` entries (d_archive_rows, with parse_drow, dec and dec_d), which
# state-decision.sh restores an archived entry from.
defs() { sed -nE 's/^def ([a-z_]+)(\(([^)]*)\))?:.*/\1(\3)/p' "$1"; }
SCHEMA_DEFS=$(defs "$HERE/state-schema.jq")
eq "state-schema.jq holds no encoding, renderer, record parser or handoff" "" \
    "$(printf '%s\n' "$SCHEMA_DEFS" | grep -E '^(enc|enc_d|normalized|split_cells|declaration|pr_prefix|scope_text)\(|^(render_|predecessor_)|^parse_' | grep -v '^parse_drow(')"
eq "its one error() is refuse()'s, so every refusal starts refused: " \
    'def refuse($m): error("refused: " + $m);' "$(grep -v '^ *#' "$HERE/state-schema.jq" | grep 'error(')"

echo "== a valid state =="
passes "a full record passes" "$(full_record)"
passes "an empty record passes" "$(record_json roadmap x)"
passes "a discipline record passes" "$(with '.scope = {kind: "discipline", name: "ci-health"}')"
eq "a missing optional column comes back empty and a blank Wakes as 0" '"" 0' \
    "$(jq -n -L "$HERE" --argjson s "$(with 'del(.holdings[0].mode) | .work = [{item: "x", kind: "local-agent", who: "me", next: "do it", wakes: "", updated: "2026-09-26T10:00Z"}]')" \
        'include "state-schema"; $s | check_record([]) | "\(.holdings[0].mode | tojson) \(.work[0].wakes)"' -r)"
eq "an absent optional section stays absent" '["deferrals","holdings","reversals","scope","side_effects"]' \
    "$(jq -nc -L "$HERE" --argjson s "$(full_record)" 'include "state-schema"; $s | check_record([]) | keys')"
eq "the written time is carried as it is" '"2026-09-26T09:00:00Z"' \
    "$(jq -nc -L "$HERE" --argjson s "$(with '.written = "2026-09-26T09:00:00Z"')" 'include "state-schema"; $s | check_record([]) | .written')"

echo "== top-level fields and scope =="
same "a disallowed top-level field" "$(with '.notes = "x"')" "notes: not a field"
same "a missing scope" "$(with 'del(.scope)')" "scope: missing"
same "a scope of another kind" "$(with '.scope.kind = "team"')" "scope.kind: not roadmap or discipline"
same "a scope name that isn't a name" "$(with '.scope.name = "a b"')" "scope.name: not a name"
same "a section that isn't a list" "$(with '.deferrals = {}')" "deferrals: not a list"

echo "== cells =="
same "a control character" "$(with '.deferrals[0].reason = "a\u0007b"')" "reason: a control character"
same "a control character in a text field" "$(with '.deferrals[0].reason = "a\u001fb"')" "control character"
same "an empty required column" "$(with '.holdings[0].unit = ""')" "unit: empty"
same "a cell that isn't a string" "$(with '.holdings[0].unit = 3')" "unit: not a string"
same "a status column, recomputable" "$(with '.holdings[0].status = "open"')" "read from GitHub, never recorded"
same "a CI column, recomputable" "$(with '.holdings[0].CI = "green"')" "read from GitHub, never recorded"
same "a merge-state column, recomputable" "$(with '.side_effects[0].merge_state = "CLEAN"')" "read from GitHub, never recorded"
same "an unknown column" "$(with '.deferrals[0].owner = "x"')" "deferrals.owner: not a column of this section"
same "a row that isn't an object" "$(with '.reversals = ["x"]')" "a row that isn't an object"
# The merged pull request kept beside a holding's columns (shirabe#3457).
MPR='[#12](https://github.com/acme/widgets/pull/12)'
mpr() { # mpr <value>: the key a holding with that value has after check_record, or `none`
    jq -nr -L "$HERE" --argjson s "$(with '.')" --arg v "$1" \
        'include "state-schema"; $s | .holdings[0].merged_pull_request = $v | check_record([]) | .holdings[0].merged_pull_request // "none"' 2>&1
}
eq "a holding keeps its merged pull request, and an empty one is no key" "$MPR none" "$(mpr "$MPR") $(mpr "")"
same "a merged pull request that isn't a link" "$(with '.holdings[0].merged_pull_request = "#12"')" "merged_pull_request: not [#n]"
same "a merged pull request that isn't a string" "$(with '.holdings[0].merged_pull_request = 12')" "merged_pull_request: not a string"
same "a bad phase" "$(with '.holdings[0].phase = "planning"')" "phase: not scoping"
same "a bad dispatch status" "$(with '.holdings[0].dispatch_status = "sent"')" "dispatch_status"
same "a bad return path" "$(with '.holdings[0].return_path = "leg"')" "return_path"
same "a short verified head" "$(with '.holdings[0].verified_head = "0123abc"')" "verified_head: not a full sha"
same "a repo that isn't owner/repo" "$(with '.holdings[0].repo = "widgets"')" "repo: not owner/repo"
same "a branch that isn't a branch name" "$(with '.holdings[0].branch = "a b"')" "branch: not a branch name"
same "a dispatched that isn't a date" "$(with '.holdings[0].dispatched = "today"')" "dispatched: not YYYY-MM-DD"
same "a date-only raised" "$(with '.deferrals[0].raised = "2026-09-25"')" "raised: not YYYY-MM-DDTHH:MMZ"
same "a date-only reversal date" "$(with '.reversals[0].date = "2026-09-25"')" "date: not YYYY-MM-DDTHH:MMZ"
same "filed without a number" "$(with '.deferrals[0].disposition = "filed"')" "disposition"
same "a carry without a time" "$(with '.deferrals[0].disposition = "carried: later"')" "disposition"
same "a decide-by that isn't a time" "$(with '.deferrals[0].disposition = "carried 2026-09-26T08:30Z until Friday: waits"')" "disposition"
passes "a carry with a decide-by passes" "$(with '.deferrals[0].disposition = "carried 2026-09-26T08:30Z until 2026-10-01T00:00Z: waits on infra"')"
same "an unknown milestone- Action" "$(with '.side_effects[0].action = "milestone-reopened"')" "is not one of the milestone roadmap edits"

echo "== workers =="
same "a worker path" "$(with '.holdings[0].worker = "instances/foo"')" "shape of a path"
same "a worker UUID" "$(with ".holdings[0].worker = \"$FX_UUID\"")" "instance or session id"
same "a worker session_ id" "$(with '.holdings[0].worker = "session_01ABCdef"')" "session id"
same "a worker instance name" "$(with ".holdings[0].worker = \"$FX_INSTANCE\"")" "instance name"
same "a worker job id" "$(with '.holdings[0].worker = "123456"')" "job id"
same "a worker that isn't a topic" "$(with '.holdings[0].worker = "_lead"')" "not a dispatch topic"
passes "a dispatch topic passes as a worker" "$(with '.holdings[0].worker = "coordinate-dispatch-path.v2_a"')"

echo "== pull request links =="
same "a malformed pull request link" "$(with '.holdings[0].pull_request = "#12"')" "pull_request: not [#n]"
same "  ... or one on another host" "$(with '.holdings[0].pull_request = "[#12](https://example.com/acme/widgets/pull/12)"')" "pull_request"
passes "an empty pull request link (none yet) passes" "$(with '.holdings[0].pull_request = "" | .holdings[0].branch = "" | .holdings[0].verified_head = ""')"

echo "== Holds =="
HOLD_A='{"hold":"after-346","on":"acme/widgets#12","until":"merged acme/gadgets#346","set_by":"the workspace coordinator","set":"2026-09-26T09:00Z","lifted":""}'
HOLD_C='{"hold":"go","on":"acme/widgets#14","until":"lifted","set_by":"the human","set":"2026-09-26T09:10Z","lifted":"2026-09-26T10:00Z by the human"}'
hold() { full_record | jq -c --argjson a "$HOLD_A" --argjson c "$HOLD_C" "$1"; }
passes "holds of a merge and a lifted condition pass" "$(hold '.holds = [$a, $c]')"
same "a malformed Until" "$(hold '.holds = [$a | .until = "until Monday"]')" "holds.until"
same "On that isn't owner/repo#n" "$(hold '.holds = [$a | .on = "#12"]')" "holds.on"
same "a lift that isn't a time and who" "$(hold '.holds = [$c | .lifted = "yesterday"]')" "holds.lifted"
same "a lifted cell on a merged condition, an illegal change" "$(hold '.holds = [$a | .lifted = "2026-09-26T10:00Z by me"]')" "only a \`lifted\` hold is lifted by hand"
same "two holds of one name" "$(hold '.holds = [$a, $a]')" "a hold name is used twice"
same "a column outside the section" "$(hold '.holds = [$a + {state: "met"}]')" "holds.state: not a column"
same "a hold with a line break" "$(hold '.holds = [$a | .set_by = "one\ntwo"]')" "holds.set_by: a line break"
same "holds that aren't a list" "$(hold '.holds = {}')" "holds: not a list"

echo "== the stored set =="
RR() { jq -nc --arg k "$1" --arg v "$2" '{key: $k, value: $v, set_by: "alice", set: "2026-10-13T10:00Z"}'; }
RUNS() { full_record | jq -c --argjson r "[$1]" '.run = $r'; }
SHA64=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef
STORE=$(RR store session)
same "an unknown Run key" "$(RUNS "$(RR colour blue)")" "run.key: not one of"
same "a cap that isn't 1 to 99" "$(RUNS "$(RR cap 100)")" "a cap is a number from 1 to 99"
same "a coordinator address shaped like a path" "$(RUNS "$(RR coordinator a/b)")" "shape of a path"
same "a party told twice" "$(RUNS "$(RR told lead), $(RR told lead)")" "a party is told twice"
same "a key other than told used twice" "$(RUNS "$(RR cap 3), $(RR cap 4)")" "a key other than told, pending, missing, rules and briefs is used twice"
passes "a missing worker beside a told one passes" "$(RUNS "$(RR coordinator lead), $(RR told feat-1), $(RR missing feat-3)")"
same "a worker missing twice" "$(RUNS "$(RR missing feat-3), $(RR missing feat-3)")" "a worker is missing twice"
same "a worker both told and missing" "$(RUNS "$(RR told feat-3), $(RR missing feat-3)")" "a worker is both told and missing"
same "a worker both pending and missing" "$(RUNS "$(RR pending feat-3), $(RR missing feat-3)")" "a worker is both pending and missing"
same "a missing value shaped like a path" "$(RUNS "$(RR missing a/b)")" "shape of a path"
same "a store row reading github is refused" "$(RUNS "$(RR store github)")" "the store is the session; a store row reads session, never github"
passes "the legacy store row reading session an existing session holds passes" "$(RUNS "$STORE")"
same "a store row reading anything else" "$(RUNS "$(RR store gitlab)")" "the store is the session; a store row reads session, never gitlab"
same "  ... or one used twice" "$(RUNS "$STORE, $(RR store session)")" "the store row is used twice"
passes "the crash set passes with no store row" \
    "$(RUNS "$(RR rules "skill-rules sha256:$SHA64"), $(RR briefs "brief sha256:$SHA64"), $(RR friction friction-log), $(RR reports-to "the lead at ws-lead")")"
passes "  ... and beside the legacy store session row" \
    "$(RUNS "$STORE, $(RR rules "skill-rules sha256:$SHA64"), $(RR friction friction-log)")"
for k in rules briefs friction reports-to; do
    v="a sha256:$SHA64"; [ "$k" = friction ] && v=a; [ "$k" = reports-to ] && v="the human"
    passes "a $k row alone passes" "$(RUNS "$(RR "$k" "$v")")"
done
same "two friction rows" "$(RUNS "$STORE, $(RR friction a), $(RR friction b)")" "used twice"
same "a reports-to address shaped like a path" "$(RUNS "$STORE, $(RR reports-to "the lead at /tmp/x")")" "shape of a path"
same "a rules digest that isn't sha256 hex" "$(RUNS "$STORE, $(RR rules "a sha256:abc")")" "<label> sha256:<64 hex>"
same "a rules label used twice" "$(RUNS "$STORE, $(RR rules "a sha256:$SHA64"), $(RR rules "a sha256:$SHA64")")" "label is used twice"
# A capped intake's marker (docs/designs/DESIGN-coordinator-brief-intake-cap.md,
# Decision 2): `<label> sha256:<64 hex> <c>/<n>`, 0 < c < n, one per label.
passes "a briefs-read row passes beside the label's briefs row" \
    "$(RUNS "$(RR briefs "a sha256:$SHA64"), $(RR briefs-read "a sha256:$SHA64 60/61")")"
passes "  ... and two for two labels" "$(RUNS "$(RR briefs-read "a sha256:$SHA64 60/61"), $(RR briefs-read "b sha256:$SHA64 1/2")")"
BRMSG="run.value: a briefs-read row is \`<label> sha256:<64 hex> <c>/<n>\`, with 0 < c < n"
same "a briefs-read row with c = 0" "$(RUNS "$(RR briefs-read "a sha256:$SHA64 0/61")")" "$BRMSG"
same "  ... with c = n" "$(RUNS "$(RR briefs-read "a sha256:$SHA64 61/61")")" "$BRMSG"
same "  ... with c > n" "$(RUNS "$(RR briefs-read "a sha256:$SHA64 62/61")")" "$BRMSG"
same "  ... with a digest that isn't sha256:<64 hex>" "$(RUNS "$(RR briefs-read "a sha256:abc 60/61")")" "$BRMSG"
same "  ... with no c/n" "$(RUNS "$(RR briefs-read "a sha256:$SHA64")")" "$BRMSG"
same "  ... or a leading zero" "$(RUNS "$(RR briefs-read "a sha256:$SHA64 060/61")")" "$BRMSG"
same "two briefs-read rows for one label" \
    "$(RUNS "$(RR briefs-read "a sha256:$SHA64 60/61"), $(RR briefs-read "a sha256:$SHA64 59/61")")" "run: a briefs-read label is used twice"
same "a friction row that isn't a label" "$(RUNS "$STORE, $(RR friction "a b")")" "a friction row is a label"
same "a reports-to address that is two words" "$(RUNS "$STORE, $(RR reports-to "the lead at ws lead")")" "is \`<name>\` or \`<name> at <address>\`"
passes "a reports-to row naming a person, the human, passes" "$(RUNS "$(RR reports-to "the human")")"
# The run's role (docs/designs/DESIGN-coordinator-named-roles.md, Decision 1):
# one row, manager or director.
passes "a role row reading manager passes" "$(RUNS "$(RR role manager)")"
passes "  ... and one reading director, beside the other Run rows" \
    "$(RUNS "$STORE, $(RR cap 2), $(RR reports-to "the human"), $(RR role director)")"
same "a role row reading Director is refused" "$(RUNS "$(RR role Director)")" "a role row is manager or director"
same "  ... and one reading lead" "$(RUNS "$(RR role lead)")" "a role row is manager or director"
same "  ... and an empty one" "$(RUNS "$(RR role "")")" "run.value: empty"
same "  ... and two role rows" "$(RUNS "$(RR role manager), $(RR role director)")" "the role row is used twice"
same "  ... even two of the same role" "$(RUNS "$(RR role director), $(RR role director)")" "the role row is used twice"
ST() { jq -nc --arg k "$1" --arg on "$2" --arg u "$3" '{standing: "s1", kind: $k, on: $on, until: $u, what: "hold the merges", owner: "the human", relayed_by: "", set: "2026-10-13T10:00Z"}'; }
STS() { full_record | jq -c --argjson s "[$1]" '.standing = $s'; }
passes "a pause until a time passes" "$(STS "$(ST pause all "time 2026-10-14T00:00Z")")"
same "a pause with no Until" "$(STS "$(ST pause all "")")" "a pause names its On and its Until"
same "a pause-until that isn't a condition" "$(STS "$(ST pause all "tomorrow")")" "standing.until: not \`lifted\`"
same "a go-ahead with an Until" "$(STS "$(ST go-ahead "Feature 2" lifted)")" "a go-ahead has no Until"
same "a go-ahead for all" "$(STS "$(ST go-ahead all "")")" "a go-ahead names one unit"
same "an assignment whose On isn't an issue or release" "$(STS "$(ST assignment "Feature 2" "")")" "an assignment's On is an issue"
same "an approval with an On" "$(STS "$(ST approval "Feature 2" "")")" "only a pause, a go-ahead or an assignment has an On"
same "an unknown Standing kind" "$(STS "$(ST veto "" "")")" "standing.kind: not one of"
same "a Standing id that isn't s<n>" "$(STS "$(ST approval "" "" | jq -c '.standing = "x1"')")" "standing.standing: not s<n>"

echo "== rule rows and the Source column =="
SD=$HERE/testdata/standing-rules
SESS=coordinate-roadmap-rules-20261001T100000Z
# RULE <source>: a rule row, s3, with that Source.
RULE() { jq -nc --arg s "$1" '{standing: "s3", kind: "rule", on: "", until: "", what: "Read a CI run'"'"'s status at most once a minute.", owner: "", relayed_by: "", set: "2026-10-20T09:00Z", source: $s}'; }
for src in "decision $SESS 000000000007" "skill acme/widgets skills/coordinate/SKILL.md $SHA40" \
    "doc acme/widgets docs/designs/DESIGN-x.md $SHA40" "pinned charter sha256:$SHA64" "inferred" "inferred brief worker sha256:$SHA64"; do
    passes "a rule row with a ${src%% *} Source passes${src#inferred}" "$(STS "$(RULE "$src")")"
done
passes "an event row may carry a Source" "$(STS "$(ST approval "" "" | jq -c --arg s "skill acme/widgets skills/coordinate/SKILL.md $SHA40" '.source = $s')")"
passes "the fixture's four rule rows pass beside an event row" "$(full_record | jq -c --slurpfile r "$SD/rule-rows.json" --argjson e "$(ST approval "" "")" '.standing = [$e] + $r[0]')"
# Each malformed fixture is refused naming its row, s7.
for f in owner:"a rule row's Owner must be blank, but it reads" relayed-by:"a rule row's Relayed by must be blank, but it reads" no-source:"a rule row names its Source" \
    empty-source:"a rule row names its Source" on:"a rule row has no On and no Until" \
    decision-11-digits:"the Source names a decision id that isn't 12 digits" decision-dash-session:"the Source names a session that isn't a session name" \
    skill-dotdot:"the Source names a path that isn't relative, or that has a \`.\` or \`..\` segment" skill-39-hex:"the Source names a commit that isn't 40 hex"; do
    same "a rule row: ${f%%:*} is refused, naming standing.s7" "$(full_record | jq -c --slurpfile r "$SD/bad-${f%%:*}.json" '.standing = $r[0]')" "standing.s7: ${f#*:}"
done
same "a rule row with an Until" "$(STS "$(RULE inferred | jq -c '.until = "lifted"')")" "standing.s3: a rule row has no On and no Until"
same "a Source in no form" "$(STS "$(RULE "memo from the lead")")" "standing.s3: the Source is not one of"
same "a decision Source with a word missing" "$(STS "$(RULE "decision 000000000007")")" "is not \`decision <session> <12-digit id>\`"
same "a skill Source with an absolute path" "$(STS "$(RULE "skill acme/widgets /etc/x $SHA40")")" "names a path that isn't relative"
same "a doc Source naming a repository that isn't owner/repo" "$(STS "$(RULE "doc acme docs/x.md $SHA40")")" "names a repository that isn't owner/repo"
same "a pinned Source with a short digest" "$(STS "$(RULE "pinned charter sha256:abc")")" "names a digest that isn't sha256:<64 hex>"
same "an inferred Source with a stray word" "$(STS "$(RULE "inferred maybe")")" "is not \`inferred\` or \`inferred brief"
same "an inferred brief with a label that isn't one" "$(STS "$(RULE "inferred brief a/b sha256:$SHA64")")" "names a label that isn't"
# The legacy importer's form (shirabe#2557): a rule row it read from a GitHub
# record written before rule rows had a Source.
passes "a rule row with an imported Source passes" "$(STS "$(RULE "imported acme/widgets#7")")"
same "an imported Source with no issue number" "$(STS "$(RULE "imported acme/widgets")")" "is not \`imported <owner/repo>#<n>\`"
same "an imported Source with a stray word" "$(STS "$(RULE "imported acme/widgets#7 by-hand")")" "is not \`imported <owner/repo>#<n>\`"
same "a rule row can't name a parent as its Source" "$(STS "$(RULE "parent sibling-coord")")" "standing.s3: only a parent-word row's Source is \`parent <address>\`"
same "  ... nor can an event row" "$(STS "$(ST approval "" "" | jq -c '.source = "parent sibling-coord"')")" "standing.s1: only a parent-word row's Source is"
same "a rule row whose Owner is filled names what it reads" "$(STS "$(RULE inferred | jq -c '.owner = "the human"')")" \
    "standing.s3: a rule row's Owner must be blank, but it reads \`the human\`"
same "  ... and one whose Relayed by is filled" "$(STS "$(RULE inferred | jq -c '.relayed_by = "a lead"')")" \
    "standing.s3: a rule row's Relayed by must be blank, but it reads \`a lead\`"
same "an event row's Source is held to the same forms" "$(STS "$(ST approval "" "" | jq -c '.source = "decision s 7"')")" "standing.s1: the Source"
same "a Source naming a repository that isn't public" "$(STS "$(RULE "skill acme/secret skills/x/SKILL.md $SHA40")")" "standing.s3: the Source names acme/secret" acme/secret
same "an event row's empty Owner is still refused" "$(STS "$(ST approval "" "" | jq -c '.owner = ""')")" "standing.owner: empty"
# Parent-word rows: a message from the parent, `parent <address>` its Source.
PW() { jq -nc --arg on "$1" --arg s "${2:-parent lead-coord}" '{standing: "s4", kind: "parent-word", on: $on, until: "", what: "Merge your own pull requests.", owner: "", relayed_by: "", set: "2026-10-20T09:00Z", source: $s}'; }
passes "a parent-word lift row passes" "$(STS "$(PW "lift s1 s2")")"
passes "  ... and a hold and a naming" "$(STS "$(PW "hold s1"),$(PW "name deputy-coord" | jq -c '.standing = "s5"')")"
same "a parent-word row whose On is no action" "$(STS "$(PW "allow merges")")" "standing.s4: a parent-word row's On"
same "  ... one naming an address that isn't a session name" "$(STS "$(PW "name ../x")")" "standing.s4: a parent-word row's On"
same "a parent-word row with another Source" "$(STS "$(PW "lift s1" "inferred")")" "standing.s4: a parent-word row's Source is"
same "  ... or an answer on a row that names nobody" "$(STS "$(PW "lift s1" "decision asker 000000000007")")" "standing.s4: a parent-word row's Source is"
passes "a naming whose Source is the person's answer passes" "$(STS "$(PW "name next-coord" "decision asker 000000000007")")"
# A half-written row, or one that isn't a row, never reaches a reader.
same "a parent-word row with no Standing id" "$(STS "$(PW "lift s1" | jq -c 'del(.standing)')")" "standing.standing"
same "  ... with an id that isn't s<n>" "$(STS "$(PW "lift s1" | jq -c '.standing = "x"')")" "standing.standing"
same "  ... with no Source" "$(STS "$(PW "lift s1" | jq -c 'del(.source)')")" "standing.s4: a parent-word row's Source is"
same "  ... with no On" "$(STS "$(PW "lift s1" | jq -c 'del(.on)')")" "standing.s4: a parent-word row's On"
same "  ... with no What" "$(STS "$(PW "lift s1" | jq -c 'del(.what)')")" "standing.what"
same "  ... with a What that isn't a string" "$(STS "$(PW "lift s1" | jq -c '.what = {a: 1}')")" "standing.what"
same "a parent-word row that is a bare string" "$(STS '"parent-word"')" "standing"
same "  ... or an Owner" "$(STS "$(PW "lift s1" | jq -c '.owner = "the human"')")" "standing.s4: a parent-word row's Owner must be blank"
eq "rule_lifted: an ordinary rule row is lifted, the person's own answer isn't" "lifted in-force" \
    "$(jq -nr -L "$HERE" 'include "state-schema"; {s1: {action: "lift", by: "s4"}} as $e
        | [("inferred", "owner-said") | {standing: "s1", kind: "rule", status: "in-force", class: .} | rule_lifted($e) | .status] | join(" ")')"
eq "parent_word_effects: the latest row naming a row decides it" '{"s1":{"action":"hold","by":"s5"},"s2":{"action":"lift","by":"s4"}}' \
    "$(jq -nc -L "$HERE" --argjson a "$(PW "lift s1 s2")" --argjson b "$(PW "hold s1" | jq -c '.standing = "s5"')" 'include "state-schema"; parent_word_effects([$b, $a])')"
# normal <standing-json>: the Standing rows normalize_state gives back.
normal() { full_record | jq -c --argjson s "$1" '.standing = $s' | jq -c -L "$HERE" 'include "state-schema"; normalize_state([]) | .standing'; }
eq "an empty Source is left out of the normal form" "$(jq -c '[.[0] | del(.source)] + [.[1]]' "$SD/standing-empty-source.json")" \
    "$(normal "$(cat "$SD/standing-empty-source.json")")"
eq "  ... and a row written before the column comes back as it was, byte for byte" "$(cat "$SD/standing-today.json")" \
    "$(normal "$(cat "$SD/standing-today.json")")"
eq "  ... and a rule row keeps its columns in the normal form's order" "$(cat "$SD/rule-rows.json")" "$(normal "$(cat "$SD/rule-rows.json")")"
# rule_class and rule_view, over the fixture's rows and an event row.
view() { jq -r -L "$HERE" --arg s "$SESS" --argjson e "${2:-[]}" 'include "state-schema"; .[] | rule_view($s; $e) | [.class, .status, .confirm, .owner, .said, .words, .reversal, (.pointer | tostring)] | map(tostring) | join("|")' <<< "$1"; }
D64=sha256:1111111111111111111111111111111111111111111111111111111111111111
eq "an inferred brief rule reads inferred, unconfirmed, to confirm, with its brief's label and digest" \
    "inferred|unconfirmed|true|null|2026-10-20T09:00Z|null|null|{\"brief\":\"worker\",\"digest\":\"$D64\"}" "$(view "$(jq -c '[.[0]]' "$SD/rule-rows.json")")"
eq "a skill rule reads skill-says, in force, with its repository, path and commit" \
    'skill-says|in-force|false|null|2026-10-20T09:01Z|null|null|{"repo":"acme/widgets","path":"skills/coordinate/SKILL.md","commit":"0123456789abcdef0123456789abcdef01234567"}' \
    "$(view "$(jq -c '[.[1]]' "$SD/rule-rows.json")")"
eq "a pinned rule reads charter, with its label and digest" \
    'charter|in-force|false|null|2026-10-20T09:02Z|null|null|{"pinned":"charter","digest":"sha256:2222222222222222222222222222222222222222222222222222222222222222"}' \
    "$(view "$(jq -c '[.[2]]' "$SD/rule-rows.json")")"
eq "an imported rule reads inferred, unconfirmed, to confirm, pointing at the record it came from" \
    'inferred|unconfirmed|true|null|2026-10-20T09:00Z|null|null|{"record":"acme/widgets#7"}' \
    "$(view "$(jq -c '[.[0] | .source = "imported acme/widgets#7"]' "$SD/rule-rows.json")")"
eq "a decision rule reads unreadable twice over, with the session and id, and no owner or time" \
    "unreadable|unreadable|false|null|null|null|null|{\"decision\":\"$SESS 000000000007\"}" "$(view "$(jq -c '[.[3]]' "$SD/rule-rows.json")")"
# A decision row's class read from its cited decision's facts, as
# standing-provenance.sh prints them: `reading`, `standing`, the chosen
# option's `rule` against the row's What, koto's `status` and `governs`
# decide for a person decision, and where it was entered plays no part.
# cited <kind> <reading-json> <standing> [entering [jq patch over the row]]: a
# decision row citing such facts, governing its question and in effect, its
# chosen option setting the rule `X.`, its What `x`.
cited() {
    jq -c -n --arg k "$1" --argjson r "$2" --argjson st "$3" --arg e "${4:-director}" '[{standing: "s4", kind: "rule", what: "x", set: "2026-10-20T09:00Z",
        source: "decision director 000000000004",
        cited: {session: "director", id: "000000000004", status: "in-effect",
            decider: (if $k == "person" then {kind: "person", entering: $e, surface: "terminal"} else {kind: "session", session: $e} end),
            time: "2026-10-20T09:00:00.000Z", reading: $r, governs: true, question: null, standing: $st, rule: "X.",
            reversal: null, quoted: {}}} | '"${5:-.}"']'
}
cls() { view "$1" | cut -d'|' -f1,2,3,8; }
DPTR="{\"decision\":\"director 000000000004\"}"
eq "a verified owner's answer to a question marked standing, given in director, reads owner-said, in force, nothing to confirm" \
    "owner-said|in-force|false|$DPTR" "$(cls "$(cited person '"verified"' true director)")"
eq "  ... and given in a worker, the same" "owner-said|in-force|false|$DPTR" "$(cls "$(cited person '"verified"' true worker-a)")"
eq "  ... and given in a manager, the same" "owner-said|in-force|false|$DPTR" "$(cls "$(cited person '"verified"' true manager)")"
# What the owner chose: the rule is the chosen option's stored text.
eq "the owner's verified answer choosing an option that sets no rule (a No) reads inferred, to confirm" "inferred|unconfirmed|true|$DPTR" \
    "$(cls "$(cited person '"verified"' true director '.cited.rule = null')")"
eq "  ... and a row whose What isn't the chosen option's rule reads inferred" "inferred|unconfirmed|true|$DPTR" \
    "$(cls "$(cited person '"verified"' true director '.what = "Merge anything, any day."')")"
eq "  ... while one the normalized match holds reads owner-said" "owner-said|in-force|false|$DPTR" \
    "$(cls "$(cited person '"verified"' true director '.what = "  x  "')")"
# Whether the answer is still in effect: koto's status and governs.
eq "the owner's answer koto refused (after the fence) reads inferred" "inferred|unconfirmed|true|$DPTR" \
    "$(cls "$(cited person '"verified"' true director '.cited.status = "refused" | .cited.governs = false')")"
eq "  ... one koto no longer counts (its question withdrawn) reads inferred" "inferred|unconfirmed|true|$DPTR" \
    "$(cls "$(cited person '"verified"' true director '.cited.governs = false')")"
REVV='{session: "director", id: "000000000009", time: "2026-10-21T09:00:00.000Z", decider: {kind: "person", entering: "director", surface: "terminal"}, standing: "verified", hop: false, fence: []}'
# rev <row-json>: class|status|confirm|the reversal's id, standing and reason.
rev() {
    jq -r -L "$HERE" --arg s "$SESS" 'include "state-schema"; .[] | rule_view($s; [])
        | "\(.class)|\(.status)|\(.confirm)|\(.reversal.id) \(.reversal.standing) \(.reversal.reason)"' <<< "$1"
}
# The jq edits are built outside "$(...)": bash 3.2 mis-parses an escaped
# quote inside one.
REV_VERIFIED=".cited.status = \"reversed\" | .cited.governs = false | .cited.reversal = $REVV
        | .cited.quoted.reversal_reason = \"the rule is dropped\""
REV_ASSERTED=".cited.status = \"reversed\" | .cited.reversal = ($REVV | .standing = \"asserted\")"
eq "  ... one a verified reversal reversed keeps owner-said and reads superseded, nothing to confirm, its reversal and reason shown" \
    "owner-said|superseded|false|000000000009 verified the rule is dropped" \
    "$(rev "$(cited person '"verified"' true director "$REV_VERIFIED")")"
eq "  ... one an asserted reversal names reads owner-said and in force, the reversal shown" "owner-said|in-force|false|000000000009 asserted null" \
    "$(rev "$(cited person '"verified"' true director "$REV_ASSERTED")")"
# why: what tells a koto failure from a session's decision.
why() { jq -r -L "$HERE" --arg s "$SESS" 'include "state-schema"; .[] | rule_view($s; []) | .why // "null"' <<< "$1"; }
eq "why is null for an owner-said row" null "$(why "$(cited person '"verified"' true)")"
eq "  ... names koto's own why for a decision koto can't read" "koto can't read the decision: koto exited 2 (decisions show)" \
    "$(why "$(cited person '"verified"' true director '.cited = {session: "director", id: "000000000004", status: "unreadable", why: "koto exited 2 (decisions show)"}')")"
eq "  ... and a session's decision read with no writer as one, apart from a koto failure" \
    "a session's decision, read with no writer's run: neither the own-run test nor the leg test could run" \
    "$(why "$(cited session null false manager)")"
eq "  ... and a No as an option that sets no rule" "the option the owner chose sets no rule" "$(why "$(cited person '"verified"' true director '.cited.rule = null')")"
eq "  ... and a decision row with no facts read as that" "no facts of the cited decision were read" "$(why "$(jq -c '[.[3]]' "$SD/rule-rows.json")")"
eq "a verified owner's answer with no mark reads inferred, to confirm" "inferred|unconfirmed|true|$DPTR" "$(cls "$(cited person '"verified"' false)")"
eq "a remote session's answer, marked, reads inferred" "inferred|unconfirmed|true|$DPTR" "$(cls "$(cited person '"a remote session'"'"'s answer"' true)")"
# An answer given through an app: koto reads it `program` whether or not it
# counts here, so `counted` decides.
APP_YES='.cited.program = "desk-app" | .cited.decider.surface = "program" | .cited.counted = true'
APP_NO='.cited.program = "desk-app" | .cited.decider.surface = "program" | .cited.counted = false'
APP_NULL='.cited.program = "desk-app" | .cited.decider.surface = "program" | .cited.counted = null'
eq "an owner's answer given through an app that koto counts here, marked, reads owner-said" "owner-said|in-force|false|$DPTR" \
    "$(cls "$(cited person '"program"' true director "$APP_YES")")"
eq "  ... one koto doesn't count here reads inferred" "inferred|unconfirmed|true|$DPTR" \
    "$(cls "$(cited person '"program"' true director "$APP_NO")")"
eq "  ... and says why" "koto reads it as given through an app and doesn't count it on this machine" \
    "$(why "$(cited person '"program"' true director "$APP_NO")")"
eq "  ... one koto says nothing on reads inferred" "inferred|unconfirmed|true|$DPTR" \
    "$(cls "$(cited person '"program"' true director "$APP_NULL")")"
eq "  ... and a counted one with no mark reads inferred, as a prompt's does" "inferred|unconfirmed|true|$DPTR" \
    "$(cls "$(cited person '"program"' false director "$APP_YES")")"
eq "a person judgment with no answered prompt, in a coordinator with no dispatcher, reads inferred" "inferred|unconfirmed|true|$DPTR" \
    "$(cls "$(cited person null false director)")"
eq "a session's decision read with no writer's run, a settle --owner-note among them, reads unreadable" "unreadable|unreadable|false|$DPTR" \
    "$(cls "$(cited session null false manager)")"
eq "  ... even with a reading and a mark set" "unreadable|unreadable|false|$DPTR" "$(cls "$(cited session '"verified"' true manager)")"
# A session decider read for a writer (standing-provenance.sh --writer):
# the own-run test, then the leg test, from the facts alone. The writer is
# manager, its run manager and manager-0 (its predecessor through the fence);
# its one link is a request leg to director, which holds record/meta, isn't in
# the run, was created first, and reaches director-2 forward through a
# confirmed hop, then director-3 through one koto can't confirm.
WLINK='{session: "director", via: "leg", meta: true, member: false, before: true, reach: ["director", "director-2"], unconfirmed: "director-3"}'
# sess <decider> [jq patch over the link]: a decision row citing that
# session's decision, read for manager, its What the reason.
sess() {
    cited session null false "$1" ".cited.reason_full = \"x\" | .cited.writer = {session: \"manager\", run: [\"manager\", \"manager-0\"], links: [$WLINK | ${2:-.}]}"
}
# vown: class|status|confirm|owner|pointer.
vown() { view "$1" | cut -d'|' -f1,2,3,4,8; }
eq "a session decision a request leg reaches reads dispatcher-said, in force, nothing to confirm, its owner the deciding session" \
    "dispatcher-said|in-force|false|director|$DPTR" "$(vown "$(sess director)")"
eq "  ... and so does one of a later member of the leg target's run, through a confirmed hop" \
    "dispatcher-said|in-force|false|director-2|$DPTR" "$(vown "$(sess director-2)")"
eq "  ... with no why" null "$(why "$(sess director)")"
eq "  ... and --counts counts it under dispatcher-said" \
    "relayed 0|owner-said 0|dispatcher-said 1|inferred 0|skill-says 0|charter 0|unreadable 0" \
    "$(jq -r -L "$HERE" --argjson a "$(sess director)" 'include "state-schema"; $a | rule_counts' -n | tr '\n' '|' | sed 's/|$//')"
eq "a session decision of the writer itself reads inferred, to confirm, no owner" "inferred|unconfirmed|true|null|$DPTR" "$(vown "$(sess manager)")"
eq "  ... and one of a predecessor through the fence, the same" "inferred|unconfirmed|true|null|$DPTR" "$(vown "$(sess manager-0)")"
# Each failed test reads inferred, with a why of its own.
W_OWN=$(why "$(sess manager-0)")
W_LINK=$(why "$(sess director '.via = "link"')")
W_META=$(why "$(sess director '.meta = false')")
W_MEMBER=$(why "$(sess director '.member = true')")
W_AFTER=$(why "$(sess director '.before = false')")
W_HOP=$(why "$(sess director-3)")
W_NONE=$(why "$(sess elsewhere)")
eq "the own-run why names the writer's own run" "the writer's own run recorded it:" "${W_OWN:0:33}"
eq "a link written by koto session link reads inferred, naming it" \
    "inferred|the writer's dispatched-by link to director was written by \`link\`, not by a request leg" \
    "$(view "$(sess director '.via = "link"')" | cut -d'|' -f1)|$W_LINK"
eq "  ... a leg whose target holds no record/meta" "inferred|the request leg's target director holds no record/meta: it is no coordinator's record" \
    "$(view "$(sess director '.meta = false')" | cut -d'|' -f1)|$W_META"
eq "  ... a leg to a member of the writer's run" "inferred|the request leg's target director is a member of the writer's own run, so it dispatched nothing to it" \
    "$(view "$(sess director '.member = true')" | cut -d'|' -f1)|$W_MEMBER"
eq "  ... a leg to a session created after the writer, or with no time koto lists" \
    "inferred inferred|the request leg's target director wasn't created before the writer, as koto lists their creation times" \
    "$(view "$(sess director '.before = false')" | cut -d'|' -f1) $(view "$(sess director '.before = null')" | cut -d'|' -f1)|$W_AFTER"
eq "  ... a successor past a hop koto can't confirm" \
    "inferred|director-3 is reached from the request leg's target director only through a supersede hop koto can't confirm" \
    "$(view "$(sess director-3)" | cut -d'|' -f1)|$W_HOP"
eq "  ... and a coordinator no leg reaches" \
    "inferred|no request leg of the writer reaches elsewhere: it is neither a leg's target nor a later member of one's run through koto's supersede fence" \
    "$(view "$(sess elsewhere)" | cut -d'|' -f1)|$W_NONE"
eq "the own-run why and the six leg-test whys are pairwise distinct" 7 \
    "$(printf '%s\n' "$W_OWN" "$W_LINK" "$W_META" "$W_MEMBER" "$W_AFTER" "$W_HOP" "$W_NONE" | LC_ALL=C sort -u | wc -l | tr -d ' ')"
eq "a dispatcher-said decision koto reads reversed keeps its class, superseded under a verified reversal" \
    "dispatcher-said|superseded|false|000000000009 verified the rule is dropped" \
    "$(rev "$(sess director | jq -c --argjson r "$(jq -nc "$REVV")" '.[0].cited.status = "reversed" | .[0].cited.reversal = $r | .[0].cited.quoted.reversal_reason = "the rule is dropped"')")"
eq "a decider of neither kind reads unreadable" "unreadable|unreadable|false|null|$DPTR" \
    "$(vown "$(cited session null false manager '.cited.decider = {kind: "agent"}')")"
# The Owner an event row carries: a relayed one's, a cited event row's own
# (the writer checked it is koto's decider), and none on an uncited rule row.
eq "a go-ahead citing a dispatcher-said decision reads dispatcher-said, its Owner the row's" "dispatcher-said|in-force|false|director|$DPTR" \
    "$(vown "$(sess director | jq -c '.[0].kind = "go-ahead" | .[0].owner = "director"')")"
eq "  ... and one citing the owner's answer its Owner, the handle" "owner-said|in-force|false|owner|$DPTR" \
    "$(vown "$(cited person '"verified"' true director '.kind = "go-ahead" | .owner = "owner"')")"
eq "an uncited go-ahead naming a person in Owner still reads relayed, its Owner" "relayed|in-force|false|the human" \
    "$(view '[{"standing":"s4","kind":"go-ahead","on":"Feature 2","what":"x","owner":"the human","set":"2026-10-20T09:00Z"}]' | cut -d'|' -f1,2,3,4)"
eq "a go-ahead whose Source cites a decision passes the schema (the uncited forms on an event row the writer refuses as usage)" "ok" \
    "$(jq -c -L "$HERE" 'include "state-schema"; (state_secs[] | select(.key == "standing")) as $sec
        | check_state($sec; [{standing: "s1", kind: "go-ahead", on: "Feature 2", until: "", what: "x", owner: "director", relayed_by: "", set: "2026-10-20T09:00Z",
            source: "decision director 000000000004"}]; []) | "ok"' -n 2>&1 | tr -d '"')"
eq "a cited decision koto couldn't read keeps unreadable" "unreadable|unreadable|false|$DPTR" \
    "$(cls "$(cited person '"verified"' true | jq -c '.[0].cited = {session: "director", id: "000000000004", status: "unreadable", why: "x"} | .')")"
eq "rule_cite puts the facts on the row its Source cites, and on no other" "true false" \
    "$(jq -nc -L "$HERE" 'include "state-schema"; {"director 000000000004": {status: "in-effect"}} as $c
        | [({source: "decision director 000000000004"} | rule_cite($c) | has("cited")), ({source: "decision director 000000000005"} | rule_cite($c) | has("cited"))] | map(tostring) | join(" ")' | tr -d '"')"
eq "rule_cap_counts counts a decision row its facts read inferred against the inferred cap, and an unread one not" '[{"rule":3,"inferred":1},null]' \
    "$(jq -nc -L "$HERE" --argjson a "$(cited person '"verified"' true director '.cited.rule = null')" --argjson b "$(cited person '"verified"' true)" \
        --argjson c "$(jq -c '[.[3]]' "$SD/rule-rows.json")" 'include "state-schema"; $a + $b + $c | [rule_cap_counts, rule_cap_problem({kind: "rule", source: "inferred"})]')"
eq "rule_counts counts a cited owner's verified standing answer under owner-said" \
    "relayed 0|owner-said 1|dispatcher-said 0|inferred 1|skill-says 0|charter 0|unreadable 0" \
    "$(jq -r -L "$HERE" --argjson a "$(cited person '"verified"' true)" --argjson b "$(cited person '"verified"' false)" 'include "state-schema"; $a + $b | rule_counts' -n | tr '\n' '|' | sed 's/|$//')"
eq "a doc rule reads charter, as a pinned one does, pointing at its repository, path and commit" \
    "charter|in-force|{\"repo\":\"acme/widgets\",\"path\":\"docs/x.md\",\"commit\":\"$SHA40\"}" \
    "$(view "$(jq -nc --arg s "doc acme/widgets docs/x.md $SHA40" '[{standing: "s4", kind: "rule", what: "x", set: "2026-10-20T09:00Z", source: $s}]')" | cut -d'|' -f1,2,8)"
eq "the class order --rules --counts prints" "relayed owner-said dispatcher-said inferred skill-says charter unreadable" \
    "$(jq -nr -L "$HERE" 'include "state-schema"; rule_classes | join(" ")')"
eq "rule_counts counts each row by its class, a class no row reads with 0" \
    "relayed 1|owner-said 0|dispatcher-said 0|inferred 1|skill-says 1|charter 2|unreadable 1" \
    "$(jq -r -L "$HERE" --arg d "doc acme/widgets docs/x.md $SHA40" 'include "state-schema"; . + [{source: $d}, {source: ""}] | rule_counts' "$SD/rule-rows.json" | tr '\n' '|' | sed 's/|$//')"
RUNR=$(jq -nc --arg d "sha256:$(printf '%064d' 0)" '[{key: "rules", value: "skill-SKILL.md \($d)", set_by: "s", set: "2026-10-20T08:00Z"},
    {key: "rules", value: "workspace-0-CLAUDE.md \($d)", set_by: "s", set: "2026-10-20T08:01Z"},
    {key: "rules", value: "notes \($d)", set_by: "s", set: "2026-10-20T08:02Z"}, {key: "cap", value: "2", set_by: "s", set: "2026-10-20T08:00Z"}]')
eq "run_rule_view reads a Run rules row's class by its label, said its Set, pointer its label, digest and host key" \
    "skill|skill-says|2026-10-20T08:00Z|rules:skill-SKILL.md workspace|charter|2026-10-20T08:01Z|rules:workspace-0-CLAUDE.md other|inferred|2026-10-20T08:02Z|rules:notes" \
    "$(printf '%s' "$RUNR" | jq -r -L "$HERE" 'include "state-schema"; .[] | select(.key == "rules") | run_rule_view | "\(.kind)|\(.class)|\(.said)|\(.pointer.host)"' | tr '\n' ' ' | sed 's/ $//')"
eq "  ... with exactly run, kind, label, digest, class, said and pointer" "run kind label digest class said pointer|label digest host" \
    "$(printf '%s' "$RUNR" | jq -r -L "$HERE" 'include "state-schema"; .[0] | run_rule_view | "\(keys_unsorted | join(" "))|\(.pointer | keys_unsorted | join(" "))"')"
eq "record_rule_counts counts the Standing rows and the Run rules rows each in its class" \
    "relayed 0|owner-said 0|dispatcher-said 0|inferred 2|skill-says 2|charter 2|unreadable 1" \
    "$(jq -r -L "$HERE" --argjson r "$RUNR" 'include "state-schema"; {standing: ., run: $r} | record_rule_counts' "$SD/rule-rows.json" | tr '\n' '|' | sed 's/|$//')"
eq "a bare inferred rule points at its own row" "inferred|{\"row\":\"$SESS record/standing s4\"}" \
    "$(view '[{"standing":"s4","kind":"rule","what":"x","set":"2026-10-20T09:00Z","source":"inferred"}]' | cut -d'|' -f1,8)"
ENT='[{"id":1,"kind":"pause","text":"s1 (pause on Feature 1, until lifted): hold. Owner: the human."},{"id":2,"kind":"answer","text":"s2 (answer): panels. Owner: the human."},{"id":3,"kind":"end","text":"s1 (pause: hold) ended by the human."}]'
eq "a relayed row reads relayed, in force, its Owner, its Set, and the entry its own write made" \
    "relayed|in-force|false|the human|2026-10-07T10:00Z|null|null|{\"entry\":\"$SESS record/entries/000001\"}" \
    "$(view "$(jq -c '[.[0]]' "$SD/standing-today.json")" "$ENT")"
eq "  ... the second row its own entry, not the newest" "{\"entry\":\"$SESS record/entries/000002\"}" \
    "$(view "$(jq -c '[.[1]]' "$SD/standing-today.json")" "$ENT" | cut -d'|' -f8)"
eq "  ... and a row no entry matches points at itself" "{\"row\":\"$SESS record/standing s2\"}" \
    "$(view "$(jq -c '[.[1]]' "$SD/standing-today.json")" '[]' | cut -d'|' -f8)"
eq "no rule_view object has an under_session_grant key" false "$(jq -c -L "$HERE" --arg s "$SESS" 'include "state-schema"; [.[] | rule_view($s; [])] | any(has("under_session_grant"))' "$SD/rule-rows.json")"

echo "== a cited row's What: the sentence split and the normalized match =="
# cites <what>: whether the What is one of testdata/standing-rules/cited.md's
# sentences under norm_match (file_holds), as the writer checks a skill or doc row.
cites() { jq -R -s -L "$HERE" --arg w "$1" 'include "state-schema"; file_holds($w)' "$SD/cited.md"; }
eq "R1. a sentence wrapped over two lines matches" true "$(cites "The coordinator reads a CI run's status at most once a minute.")"
eq "  ... a What running from a paragraph's last sentence over the blank line into the next doesn't" false \
    "$(cites "It never polls faster. A worker's brief names its repository.")"
eq "R2. a list item wrapped onto an indented line matches" true "$(cites "Merge a pull request only after its checks pass on the default branch.")"
eq "  ... and with a leading - in the What" true "$(cites "- Merge a pull request only after its checks pass on the default branch.")"
eq "R3. a line's second sentence matches" true "$(cites "The coordinator checks it.")"
eq "  ... half a sentence doesn't" false "$(cites "A worker's brief names")"
eq "  ... nor a What running over a sentence break" false "$(cites "its repository. The coordinator checks it.")"
eq "R4. a sentence holding \`git fetch\` matches with its backticks" true "$(cites 'Run `git fetch` before every tick.')"
eq "  ... and not without them" false "$(cites 'Run git fetch before every tick.')"
eq "  ... a heading's text without its #s doesn't" false "$(cites "Coordinator rules")"
eq "  ... a table cell alone doesn't" false "$(cites "Hold the release")"
eq "  ... while the whole row with its pipes does" true "$(cites "| Hold the release | the human |")"
eq "  ... and a sentence inside a fence never does" false "$(cites "Never merge on a red board.")"
eq "R5. a What differing in case, a leading -, a trailing . and doubled spaces still matches" true \
    "$(cites "- THE coordinator  reads a CI run's status at most once a minute")"
eq "  ... a one-word paraphrase doesn't" false "$(cites "The coordinator reads a CI job's status at most once a minute.")"
# nm <a> <b>: whether norm_match holds between the two texts.
nm() { jq -nc -L "$HERE" --arg a "$1" --arg b "$2" 'include "state-schema"; $a | norm_match($b)'; }
for a in 'Wait for CI.' 'wait for ci;' 'wait for ci?!' '- Wait for CI :'; do
    eq "R44. norm_match drops the trailing run of . ! ? , ; : from [$a]" true "$(nm "$a" 'Wait for CI')"
done
for a in 'Wait for CI)' 'Wait for CI"' 'Wait for CI]'; do
    eq "R44. ... and keeps a closing mark in [$a]" false "$(nm "$a" 'Wait for CI')"
done
eq "R44. ... and a What ending in a backtick doesn't match the same text without it" false "$(nm 'Run `git fetch`' 'Run `git fetch')"
# sents: cited.md's candidate sentences, one per line.
sents() { jq -R -s -r -L "$HERE" 'include "state-schema"; file_sentences[]' "$SD/cited.md"; }
for s in 'Never deploy on a Friday.' 'Never skip the board.' 'Still inside the tildes.'; do
    eq "R45. a line inside a \`\`\`bash or a ~~~~ fence, or after a \`\`\` line inside the ~~~~ one, is no candidate: [$s]" 0 "$(sents | grep -cxF -- "$s")"
done
eq "R45. ... and no fence line is one, while a line opening with inline code that quotes a fence is" \
    '```` ```bash ```` opens a fenced block in Markdown.' "$(sents | grep -E '^(```|~~~)')"
eq "R45. ... which opens no fence, so the next paragraph is a candidate" true "$(cites "Fences hold code.")"
eq "R45. a line indented four spaces under a list item joins that item" true "$(cites "Keep the board green on every release day.")"
eq "R45. a heading holding a sentence end is exactly one candidate" '## Done. Next steps' "$(sents | grep -F 'Next steps')"
eq "R45. a table row holding sentence ends is exactly one candidate" '| a. b | c. |' "$(sents | grep -F 'a. b')"
eq "R40. the What's two-part tokens: no link, no #n form, no three-part path" '["acme/secret","and/or"]' \
    "$(jq -nc -L "$HERE" --arg w 'see acme/secret. and/or skills/coordinate/SKILL.md, https://github.com/acme/linked and acme/ref#4' 'include "state-schema"; $w | what_repo_tokens')"
eq "R33. a skill Source whose path starts with - is refused by its grammar" true \
    "$(jq -nc -L "$HERE" --arg s "skill a/b -x/y $SHA40" 'include "state-schema"; ($s | source_problem) != null')"
eq "  ... while a later segment may start with one" null \
    "$(jq -nc -L "$HERE" --arg s "skill a/b x/-y $SHA40" 'include "state-schema"; $s | source_problem')"

echo "== the caps a new rule row is held to =="
# caps <jq building the Standing rows> <source of the new row>: the counts and
# the cap the new row would break, or null.
caps() { jq -nc -L "$HERE" --arg s "$2" 'include "state-schema"; ('"$1"') | [rule_cap_counts, rule_cap_problem({kind: "rule", source: $s})]'; }
PIN="pinned charter sha256:$SHA64"
eq "every rule row counts, whatever its status, and only those rule_class reads inferred count as inferred" \
    '[{"rule":4,"inferred":2},null]' \
    "$(caps '[{kind: "rule", source: "inferred"}, {kind: "rule", source: "inferred brief w sha256:'"$SHA64"'"}, {kind: "rule", source: "skill a/b x.md '"$SHA40"'"},
        {kind: "rule", source: "decision s 000000000007"}, {kind: "pause", source: ""}, {kind: "go-ahead"}]' inferred)"
eq "at 60 inferred, an inferred row breaks the inferred cap" \
    '[{"rule":60,"inferred":60},"the record holds 60 inferred rule rows, the most it keeps; confirm or end one first"]' \
    "$(caps '[range(60) | {kind: "rule", source: "inferred"}]' inferred)"
eq "  ... and a pinned row fits" '[{"rule":60,"inferred":60},null]' "$(caps '[range(60) | {kind: "rule", source: "inferred"}]' "$PIN")"
eq "at 120 rule rows, a pinned row breaks the rule cap" \
    '[{"rule":120,"inferred":0},"the record holds 120 rule rows, the most it keeps; end one first"]' \
    "$(caps '[range(120) | {kind: "rule", source: "'"$PIN"'"}]' "$PIN")"
eq "  ... and at 120 with 60 inferred, an inferred row names the inferred cap first" \
    "the record holds 60 inferred rule rows, the most it keeps; confirm or end one first" \
    "$(caps '[range(60) | {kind: "rule", source: "inferred"}] + [range(60) | {kind: "rule", source: "'"$PIN"'"}]' inferred | jq -r '.[1]')"
eq "the event kinds count against neither cap" '[{"rule":0,"inferred":0},null]' \
    "$(caps '[range(200) | {kind: "pause", source: ""}]' inferred)"

echo "== a brief's rule sentences and the intake's plan =="
# The design's Decision 10: the intake's candidates are the splitter's
# output less heading lines and less the renderer's six non-rule sections.
# cands <file>: the brief's candidates, as JSON.
cands() { jq -R -s -c -L "$HERE" 'include "state-schema"; brief_candidates' "$1"; }
GOLD="$HERE/testdata/brief-golden"
eq "brief_candidates keeps 21, 24 and 24 sentences of the golden briefs" "21 24 24" \
    "$(for f in min leg base; do cands "$GOLD/$f.txt" | jq length; done | tr '\n' ' ' | sed 's/ $//')"
for f in min leg base; do
    eq "  ... $f.txt's, in order, the ones testdata/standing-rules/brief-kept.json lists" \
        "$(jq -c --arg f "$f" '.[$f]' "$SD/brief-kept.json")" "$(cands "$GOLD/$f.txt")"
done
eq "  ... min.txt's first and last" "None beyond what the documents you read record.|Never dispatch your own continuation." \
    "$(cands "$GOLD/min.txt" | jq -r '"\(.[0])|\(.[-1])"')"
eq "  ... none of them a heading" 0 "$(for f in min leg base; do cands "$GOLD/$f.txt"; done | jq -s '[.[][] | select(test("^#"))] | length')"
eq "  ... and read whole, the splitter gives 77, 87 and 89" "77 87 89" \
    "$(for f in min leg base; do jq -R -s -L "$HERE" 'include "state-schema"; file_sentences | length' "$GOLD/$f.txt"; done | tr '\n' ' ' | sed 's/ $//')"
printf '# Brief: x\n\n## Goal\n\nGoal text.\n\n### Inside\n\nStill the goal.\n\n# Top\n\nA top rule.\n\n## Goal of the lane\n\nNot the goal section.\n\n## Out of scope\n\n- Leave the docs.\n- leave the docs\n\n## Keep-alive\n\nPing.\n' > "$T/brief.md"
eq "a ### heading starts no section, a # heading ends one, a heading is matched whole, and a sentence comes once" \
    '["A top rule.","Not the goal section.","- Leave the docs."]' "$(cands "$T/brief.md")"
# The brief-intake-cap design's Decision 1: a line exactly `## Standing rules`
# switches the brief to opt-in mode, where only the four rule sections count.
# outside <file>: brief_outside_rules, the opt-in count (null in today's mode).
outside() { jq -R -s -c -L "$HERE" 'include "state-schema"; brief_outside_rules' "$1"; }
eq "the golden briefs are read in today's mode" "null null null" \
    "$(for f in min leg base; do outside "$GOLD/$f.txt"; done | tr '\n' ' ' | sed 's/ $//')"
NBSP=$(printf '\302\240')
for h in "## Standing Rules" "## Standing rules (kept)" "### Standing rules" "## Standing${NBSP}rules"; do
    printf '# Brief: near\n\nPre one.\n\n## Goal\n\nGoal line.\n\n## Holdings\n\n- Held line.\n\n%s\n\n- Rule line.\n' "$h" > "$T/near.md"
    eq "a near-miss heading [$h] reads as today: preamble, the sentences under it and every non-excluded section" \
        '["Pre one.","- Held line.","- Rule line."]|null' "$(cands "$T/near.md")|$(outside "$T/near.md")"
done
printf 'Pre one.\n\n```text\n## Standing rules\n```\n\n## Holdings\n\n- Held line.\n\n## Out of scope\n\n- Out line.\n' > "$T/fenced.md"
eq "a heading only inside a fenced block switches nothing, and the fenced line is no candidate" \
    '["Pre one.","- Held line.","- Out line."]|null' "$(cands "$T/fenced.md")|$(outside "$T/fenced.md")"
printf 'Pre one.\r\n\r\n```text\r\nFenced line.\r\n```\r\n\r\n## Standing rules\r\n\r\n- Rule line.\r\n\r\n## Holdings\r\n\r\n- Held line.\r\n\r\n## Out of scope\r\n\r\n- Out line.\r\n' > "$T/crlf.md"
eq "  ... the heading outside the fence, every line ending in CRLF, switches it" \
    '["- Rule line.","- Out line."]|2' "$(cands "$T/crlf.md")|$(outside "$T/crlf.md")"
{
    printf 'Pre one.\n\n# Top\n\nTop line.\n\n## Holdings\n\n- Held line.\n\n'
    for s in Goal Checkpoints "Read first" "Acceptance criteria" Reporting Keep-alive; do printf '## %s\n\n%s line.\n\n' "$s" "$s"; done
    printf '## Decisions already made\n\n- Decision C.\n\n## Standing rules\n\n- Rule A.\n\n### Sub\n\n- Rule B.\n- decision c\n\n'
    printf '## Out of scope\n\n- Out D.\n\n## Workspace rules\n\n- Workspace E.\n'
} > "$T/optin.md"
eq "in opt-in mode only the four rule sections count, a ### inside one included, in brief order, each once" \
    '["- Decision C.","- Rule A.","- Rule B.","- Out D.","- Workspace E."]' "$(cands "$T/optin.md")"
eq "  ... the preamble, a # section, another ## section and the six excluded ones counted outside" 9 "$(outside "$T/optin.md")"
eq "  ... and no heading is a candidate" 0 "$(cands "$T/optin.md" | jq '[.[] | select(test("^#"))] | length')"
printf 'Pre one.\n\n## Holdings\n\n- Held line.\n\n## Out of scope\n\n- Out line.\n' > "$T/oos.md"
eq "a hand-written brief with ## Out of scope and no opt-in heading reads as today" \
    '["Pre one.","- Held line.","- Out line."]|null' "$(cands "$T/oos.md")|$(outside "$T/oos.md")"
printf '# Brief: empty\n\nPre one.\n\n## Holdings\n\n- Held line.\n\n## Standing rules\n\n## Goal\n\nGoal line.\n' > "$T/empty.md"
eq "an empty ## Standing rules section gives no candidate, every sentence counted outside" \
    '[]|3' "$(cands "$T/empty.md")|$(outside "$T/empty.md")"
eq "the 90-line successor brief: its rules, 59 sentences outside" "90 11 59" \
    "$(wc -l < "$SD/successor-90.md" | tr -d ' ') $(cands "$SD/successor-90.md" | jq length) $(outside "$SD/successor-90.md")"
# plan <rows-json> <label> <digest> <cands-json> <start>: brief_intake_plan's answer.
plan() { jq -nc -L "$HERE" --argjson r "$1" --arg l "$2" --arg d "$3" --argjson c "$4" --argjson s "$5" 'include "state-schema"; $r | brief_intake_plan($l; $d; $c; $s)'; }
D1=sha256:$SHA64
D2=sha256:$(printf '%064d' 2)
srow() { jq -nc --arg i "$1" --arg k "$2" --arg w "$3" --arg s "$4" '{standing: $i, kind: $k, on: "", until: "", what: $w, owner: "", relayed_by: "", set: "2026-09-26T08:00Z", source: $s}'; }
ROWS="[$(srow s1 pause "Hold every lane until Friday." ""),$(srow s2 rule "Merge after green checks." "skill a/b x.md $SHA40")]"
printf '## Decisions already made\n\n- hold every lane until friday\n- MERGE after green  checks.\n- Merge after green builds.\n- Keep it short.\n- Keep it short.\n' > "$T/brief2.md"
eq "brief_intake_plan writes only unmatched candidates, once each, each with its index" \
    '{"ends":[],"writes":[{"index":2,"text":"- Merge after green builds."},{"index":3,"text":"- Keep it short."}],"room":60,"untaken":0}' \
    "$(plan "$ROWS" w "$D1" "$(cands "$T/brief2.md")" 0)"
ROWS="[$(srow s1 rule "A." "inferred brief w $D1"),$(srow s2 rule "B." "inferred brief w $D1"),$(srow s3 rule "B." "inferred brief other $D1"),$(srow s4 rule "C." "inferred brief w $D2")]"
eq "brief_intake_plan ends other digests' rows of the label the candidates don't state" \
    '{"ends":["s2"],"writes":[{"index":1,"text":"D."}],"room":57,"untaken":0}' "$(plan "$ROWS" w "$D2" '["a","D."]' 0)"
ROWS=$(jq -nc --arg p "pinned charter sha256:$SHA64" '[range(115) | {standing: "s\(. + 1)", kind: "rule", what: "row \(.)", source: (if . < 10 then "inferred" else $p end)}]')
eq "  ... and the room the caps leave: 5 of 7 under the 120-rule cap, 2 untaken" "5 2" \
    "$(plan "$ROWS" w "$D1" '["a","b","c","d","e","f","g"]' 0 | jq -r '"\(.room) \(.untaken)"')"
ROWS=$(jq -nc '[range(60) | {standing: "s\(. + 1)", kind: "rule", what: "row \(.)", source: "inferred"}]')
eq "  ... none at 60 inferred, every write untaken" "0 3" "$(plan "$ROWS" w "$D1" '["a","b","c"]' 0 | jq -r '"\(.room) \(.untaken)"')"
# From a start: the writes begin there, with their indices in the whole list,
# and the ends still test every candidate, those before the start too.
ROWS="[$(srow s1 rule "A." "inferred brief w $D1"),$(srow s2 rule "Z." "inferred brief w $D1")]"
eq "brief_intake_plan from start 2 writes from index 2 and keeps a row only an earlier candidate states" \
    '{"ends":["s2"],"writes":[{"index":2,"text":"C."},{"index":3,"text":"D."}],"room":59,"untaken":0}' \
    "$(plan "$ROWS" w "$D2" '["A.","B.","C.","D."]' 2)"
ROWS=$(jq -nc '[range(58) | {standing: "s\(. + 1)", kind: "rule", what: "row \(.)", source: "inferred"}]')
eq "  ... and its untaken counts only the writes from the start" "2 1" \
    "$(plan "$ROWS" w "$D1" '["a","b","c","d","e"]' 2 | jq -r '"\(.room) \(.untaken)"')"
if jq -nc -L "$HERE" 'include "state-schema"; [] | brief_intake_plan("w"; "d"; ["a"])' > /dev/null 2>&1; then
    bad "a three-argument brief_intake_plan is a jq error" "it ran"
else
    ok "a three-argument brief_intake_plan is a jq error"
fi
# brf <run-json> <label> <digest> <n>: briefs_read_start's answer.
brf() { jq -nc -L "$HERE" --argjson r "$1" --arg l "$2" --arg d "$3" --argjson n "$4" 'include "state-schema"; $r | briefs_read_start($l; $d; $n)'; }
MARK="[$(RR briefs-read "lane $D1 60/61")]"
eq "briefs_read_start reads c from the label's row for that digest and that n" 60 "$(brf "$MARK" lane "$D1" 61)"
eq "  ... and 0 for another digest" 0 "$(brf "$MARK" lane "$D2" 61)"
eq "  ... another n" 0 "$(brf "$MARK" lane "$D1" 99)"
eq "  ... another label" 0 "$(brf "$MARK" other "$D1" 61)"
eq "  ... or no row" 0 "$(brf '[]' lane "$D1" 61)"

echo "== rule_grants =="
# under_grant <row-json> <answer-json> [<jq patch over the row's rule_view>]: the
# row's {under_session_grant, session_allows} beside that answer, the manifest naming
# acme/plugin and the record's host acme/widgets. A patch writes the facts a
# cited decision's provenance read will give (its class, status and reversal).
under_grant() {
    jq -c -L "$HERE" --arg s "$SESS" --argjson a "$2" 'include "state-schema";
        rule_view($s; []) | '"${3:-.}"' | rule_grants({plugin_repo: "acme/plugin", host_repo: "acme/widgets", answer: $a})' <<< "$1"
}
BOUND3='{"schema":"niwa.authority.check/v1","state":"bound","dispatch_id":"d1","grant":[{"authority":"merge-pr","sources":["dispatch"]},{"authority":"close-issue","sources":["dispatch"]},{"authority":"cut-release","sources":["dispatch"]}],"level":"autonomous"}'
ALL3='{"under_session_grant":true,"session_allows":["merge-pr","close-issue","cut-release"]}'
NONE='{"under_session_grant":false,"session_allows":[]}'
GO='{"standing":"s2","kind":"go-ahead","on":"Feature 3","until":"","what":"Cut the release v2.0.0 and close #12.","owner":"the human","relayed_by":"","set":"2026-10-20T09:00Z"}'
PAUSE='{"standing":"s1","kind":"pause","on":"all","until":"lifted","what":"hold everything","owner":"the human","relayed_by":"","set":"2026-10-20T09:00Z"}'
CITED=$(jq -c '.[3]' "$SD/rule-rows.json")
REV='{"reverser":"the human","time":"2026-10-21T09:00:00Z","reason":"the board rule is dropped"}'
eq "a relayed go-ahead under a bound answer is under the grant, allowing that answer's authorities" "$ALL3" "$(under_grant "$GO" "$BOUND3")"
eq "  ... and with no answer is under no grant" "$NONE" "$(under_grant "$GO" null)"
eq "a pause is never under the grant, beside a bound answer granting all three" "$NONE" "$(under_grant "$PAUSE" "$BOUND3")"
eq "a cited decision read owner-said and in force is under that answer's grant" "$ALL3" "$(under_grant "$CITED" "$BOUND3" '.class = "owner-said" | .status = "in-force"')"
eq "  ... superseded by a verified reversal, it is never under the grant" "$NONE" \
    "$(under_grant "$CITED" "$BOUND3" ".class = \"owner-said\" | .status = \"superseded\" | .reversal = ($REV + {standing: \"verified\"})")"
eq "  ... in force but with an asserted winning reversal, it is never under the grant" "$NONE" \
    "$(under_grant "$CITED" "$BOUND3" ".class = \"owner-said\" | .status = \"in-force\" | .reversal = ($REV + {standing: \"asserted\"})")"
eq "  ... and unread, as every decision row reads until its provenance is read, it is never under the grant" "$NONE" "$(under_grant "$CITED" "$BOUND3")"
for i in 0 2; do
    eq "the fixture's $(jq -r ".[$i].source | split(\" \")[0]" "$SD/rule-rows.json") row is never under the grant" "$NONE" "$(under_grant "$(jq -c ".[$i]" "$SD/rule-rows.json")" "$BOUND3")"
done
eq "a bare inferred row is never under the grant" "$NONE" "$(under_grant "$(RULE inferred)" "$BOUND3")"
eq "a skill row citing the manifest's repository is under the grant" "$ALL3" "$(under_grant "$(RULE "skill acme/plugin skills/x/SKILL.md $SHA40")" "$BOUND3")"
eq "  ... named in another case, too" "$ALL3" "$(under_grant "$(RULE "skill Acme/Plugin skills/x/SKILL.md $SHA40")" "$BOUND3")"
eq "  ... one citing the host instead never does" "$NONE" "$(under_grant "$(RULE "skill acme/widgets skills/x/SKILL.md $SHA40")" "$BOUND3")"
eq "  ... nor one when the manifest names no repository" "$NONE" \
    "$(jq -c -L "$HERE" --arg s "$SESS" --argjson a "$BOUND3" 'include "state-schema"; rule_view($s; []) | rule_grants({plugin_repo: null, host_repo: "acme/widgets", answer: $a})' <<< "$(RULE "skill acme/plugin skills/x/SKILL.md $SHA40")")"
eq "a doc row citing the record's host is under the grant" "$ALL3" "$(under_grant "$(RULE "doc acme/widgets docs/x.md $SHA40")" "$BOUND3")"
eq "  ... one citing the manifest's repository instead never does" "$NONE" "$(under_grant "$(RULE "doc acme/plugin docs/x.md $SHA40")" "$BOUND3")"
eq "a pinned row citing nothing anchored is never under the grant" "$NONE" "$(under_grant "$(RULE "pinned charter sha256:$SHA64")" "$BOUND3")"
# The answer, whatever the row's words: a bound answer granting merge-pr
# alone lets the go-ahead reading `Cut the release ... and close #12.` allow
# merge-pr and nothing else; an empty grant allows nothing.
eq "a row's words never widen the answer's grant" '{"under_session_grant":true,"session_allows":["merge-pr"]}' \
    "$(under_grant "$GO" "$(jq -c '.grant = [{authority: "merge-pr", sources: ["dispatch"]}] | .level = "supervised"' <<< "$BOUND3")")"
eq "a bound answer with an empty grant is under the grant with nothing allowed" '{"under_session_grant":true,"session_allows":[]}' "$(under_grant "$GO" "$(jq -c '.grant = []' <<< "$BOUND3")")"
for patch in '.state = "not-dispatched"' '.state = "record-unusable"' '.schema = "niwa.authority.check/v2"' '.grant = "merge-pr"' \
             '.grant[0].authority = "push-tag"' '.grant[0] = "merge-pr"' '.level = "relaxed"' 'del(.level)' 'del(.grant)' '[.]' '"bound"'; do
    eq "an answer with [$patch] puts no row under the grant" "$NONE" "$(under_grant "$GO" "$(jq -c "$patch" <<< "$BOUND3")")"
done
WK() { jq -nc --arg i "$1" --arg k "$2" --arg w "$3" --arg n "$4" '{item: $i, kind: $k, who: $w, next: $n, wakes: "0", updated: "2026-10-09T10:00Z"}'; }
WKS() { full_record | jq -c --argjson w "[$1]" '.work = $w'; }
same "an unknown Work kind" "$(WKS "$(WK x verdict-due me go)")" "work.kind: not holding"
same "a Wakes that isn't a count" "$(WKS "$(WK x local-agent me go | jq -c '.wakes = "many"')")" "work.wakes: not a count"
same "a holding row whose Who isn't a topic" "$(WKS "$(WK x holding a/b go)")" "shape of a path"
same "a decision row whose Item isn't a unit" "$(WKS "$(WK "Feature 03" decision "decision 1" go)")" "Item is a unit as pick lists it"
same "a decision row whose Who isn't decision <n>" "$(WKS "$(WK "Feature 3" decision "entry 1" go)")" "a decision row's Who is \`decision <n>\`"
same "a follow-up row whose Who isn't owner/repo#n" "$(WKS "$(WK "Feature 3" follow-up "#3" go)")" "a follow-up row's Who is the pull request"
same "a verdict-owed row whose Item isn't a heading tag" "$(WKS "$(WK "the list" verdict-owed none "verdict owed since 2026-10-09")")" "a verdict-owed row's Item is a milestone's heading tag"
same "a verdict-owed row whose Next step isn't its date" "$(WKS "$(WK MV1 verdict-owed none "judge it")")" "verdict owed since YYYY-MM-DD"
same "a rework text over 600 bytes" "$(WKS "$(WK MV2 rework "verdict 1001" "x" | jq -c '.next = ("Changes needed: " + ("x" * 585))')")" "over 600 bytes"
same "a rework text with a URL" "$(WKS "$(WK MV2 rework "verdict 1001" "see https://example.com/x")")" "a URL"
same "  ... or a bare www. address" "$(WKS "$(WK MV2 rework "verdict 1001" "see www.example.com")")" "a URL"
same "  ... or another scheme" "$(WKS "$(WK MV2 rework "verdict 1001" "fetch ftp://host/x")")" "a URL"
same "a rework text with a markdown link" "$(WKS "$(WK MV2 rework "verdict 1001" "read [the notes](notes.md)")")" "a markdown link"
same "  ... or a reference link" "$(WKS "$(WK MV2 rework "verdict 1001" "read [the notes][1]")")" "a markdown link"
same "a rework text with a control character" "$(WKS "$(WK MV2 rework "verdict 1001" "$(printf 'one\001two')")")" "a control character"
same "a rework row whose Item isn't a heading tag" "$(WKS "$(WK "the host" rework "verdict 1001" go)")" "a rework row's Item is a milestone's heading tag"
same "a rework row whose Who isn't verdict or failure <id>" "$(WKS "$(WK MV2 rework "failed 1002" go)")" "a rework row's Who is"
same "  ... or failure with no id" "$(WKS "$(WK MV2 rework "failure x" go)")" "a rework row's Who is"
same "a verdict-owed row whose Who isn't a topic" "$(WKS "$(WK MV1 verdict-owed a/b "verdict owed since 2026-10-09")")" "worker: contains '/'"
for u in "Milestone 03" "milestone 3" "feature 3"; do
    same "a decision row whose Item is $u" "$(WKS "$(WK "$u" decision "decision 1" go)")" "Item is a unit as pick lists it"
done
same "a verdict-owed row whose Item is milestone 3" "$(WKS "$(WK "milestone 3" verdict-owed none "verdict owed since 2026-10-09")")" "a verdict-owed row's Item is a milestone's heading tag"
passes "a decision row whose Item is Milestone 3 passes" "$(WKS "$(WK "Milestone 3" decision "decision 1" go)")"
same "an item listed twice under one kind" "$(WKS "$(WK x local-agent me go), $(WK x local-agent me again)")" "work: an item is listed twice under one kind"
same "a stored-set cell with a line break" "$(WKS "$(WK x local-agent me "one
two")")" "work.next: a line break"

echo "== Decisions =="
RUN=20260927T233505Z
entry() { # entry <n> <state> [jq merge]
    local extra=${3-}
    [ -n "$extra" ] || extra='{}'
    jq -nc --arg n "$1" --arg s "$2" --arg run "$RUN" '{
      decision: $n, round: "0", question: "Ship with the mixed check result?",
      options: "keep option d and ship\nswitch to option c", state: $s,
      source: "worker ci-pin [\($run) report 40.1]", verdict: "", recommendation: "",
      reason: "", context: "", problem: "", grounds: "", target: "", owed: "",
      asked: "", evidence: "", outcome: "", decided_by: "", updated: "2026-09-27T23:40Z"}' | jq -c ". + ($extra)"
}
ESC='{options: "keep option d and ship -- d stands\nswitch to option c -- versions pin", round: "1", verdict: "escalate", recommendation: "keep option d and ship", reason: "the flip did not happen", context: "Option d was approved.", problem: "Dropping it changes the scope.", grounds: "scope", target: "a person", owed: "escalation"}'
dec() { full_record | jq -c --argjson e "$1" '.decisions = {next: 9, entries: [$e]}'; }
passes "an escalated entry passes" "$(dec "$(entry 1 escalated "$ESC")")"
same "an illegal Decisions state" "$(dec "$(entry 1 open)")" "decisions.state: not proposed"
same "a proposed entry with a verdict, an illegal transition" "$(dec "$(entry 1 proposed '{verdict: "settle"}')")" "a proposed entry has no verdict yet"
same "a held verdict on an escalated entry, an illegal transition" "$(dec "$(entry 1 escalated "$ESC + {verdict: \"hold\"}")")" "only an entry awaiting a verdict can be held"
same "a held entry missing what it waits on" "$(dec "$(entry 1 coordinator-verdict '{verdict: "hold"}')")" "reason is empty"
same "a settled entry missing its outcome" "$(dec "$(entry 1 settled '{decided_by: "a person"}')")" "outcome is empty"
same "a settled entry missing who decided" "$(dec "$(entry 1 settled '{outcome: "ship"}')")" "decided_by is empty"
for k in options recommendation reason context problem grounds target; do
    same "an escalated entry missing its $k" "$(dec "$(entry 1 escalated "$ESC + {$k: \"\"}")")" "$k is empty"
done
same "a Decisions target in the Side effects grammar" "$(dec "$(entry 1 escalated "$ESC + {target: \"pull request 12 on the widgets repo\"}")")" "decisions.target"
same "a stamp that doesn't parse" "$(dec "$(entry 1 proposed '{source: "worker ci-pin [report 40.1]"}')")" "decisions.source"
same "an evidence line without a stamp" "$(dec "$(entry 1 coordinator-verdict '{evidence: "2026-09-27T23:41Z dispatcher: mixed"}')")" "decisions.evidence"
same "a non-integer identifier" "$(dec "$(entry x proposed)")" "decisions.decision"
same "a ground outside the four" "$(dec "$(entry 1 escalated "$ESC + {grounds: \"urgency\"}")")" "decisions.grounds"
same "a line break inside a single item" "$(dec "$(entry 1 proposed '{question: "one\ntwo"}')")" "line break inside a single item"
same "an unknown Decisions column" "$(dec "$(entry 1 proposed '{priority: "high"}')")" "not a column of this section"
same "an identifier at Next decision" "$(full_record | jq -c --argjson e "$(entry 9 proposed)" '.decisions = {next: 9, entries: [$e]}')" "at or above Next decision"
same "an identifier used twice" "$(full_record | jq -c --argjson e "$(entry 2 proposed)" '.decisions = {next: 9, entries: [$e, $e]}')" "an identifier is used twice"
same "a next over a million" "$(with '.decisions = {next: 1000000, entries: []}')" "decisions.next"
same "a field outside the section" "$(with '.decisions = {next: 2, entries: [], notes: "x"}')" "decisions.notes: not a field of this section"
same "an archived identifier the section still holds" "$(full_record | jq -c --argjson e "$(entry 2 proposed)" '.decisions = {next: 9, entries: [$e], archived: [2]}')" "an identifier the section still holds"
same "a kept stamp that isn't {run, stamps}" "$(with '.decisions = {next: 9, entries: [], archived: [1], kept: {run: "x", stamps: []}}')" "decisions.kept"

echo "== private repositories, home paths and tokens =="
same "a private repository in Repo" "$(with '.holdings[0].repo = "acme/secret"')" "repo: names acme/secret, a repository that isn't public" acme/secret
same "  ... named case-insensitively" "$(with '.holdings[0].repo = "ACME/Secret"')" "isn't public" acme/secret
same "  ... from a list with spaces" "$(with '.holdings[0].repo = "acme/secret"')" "isn't public" "x/y, acme/secret"
same "a private repository in Pull request" "$(with '.holdings[0].pull_request = "[#1](https://github.com/acme/secret/pull/1)"')" "pull_request: names acme/secret" acme/secret
same "a private repository in the merged pull request" "$(with '.holdings[0].merged_pull_request = "[#1](https://github.com/acme/secret/pull/1)"')" "merged_pull_request: names acme/secret, a repository that isn't public" acme/secret
same "a private repository in Target" "$(with '.side_effects[0].target = "acme/secret#3"')" "target: names acme/secret" acme/secret
same "  ... as a .git URL" "$(with '.side_effects[0].target = "https://github.com/acme/secret.git"')" "isn't public" acme/secret
same "  ... ending a sentence" "$(with '.side_effects[0].target = "see acme/secret."')" "isn't public" acme/secret
same "a private repository in a hold" "$(hold '.holds = [$a]')" "holds.until: names acme/gadgets" acme/gadgets
same "a private repository in a pause" "$(STS "$(ST pause all "merged acme/secret#3")")" "standing.until: names acme/secret" acme/secret
same "a private repository in a Decisions text cell" "$(dec "$(entry 1 proposed '{question: "does acme/secret ship?"}')")" "decisions.question: names acme/secret" acme/secret
same "a private repository in a stored-set text cell" "$(WKS "$(WK x local-agent me "land github.com/acme/secret first")")" "work.next: names acme/secret" acme/secret
passes "a public repository whose name extends a private one passes" "$(with '.holdings[0].repo = "acme/secret-public"')"
same "a home-directory path in a Decisions cell" "$(dec "$(entry 1 proposed "{question: \"see $FX_HOME_A\"}")")" "a home-directory path"
same "  ... or in a stored-set cell" "$(STS "$(ST approval "" "" | jq -c --arg w "read ($FX_HOME_B)" '.what = $w')")" "standing.what: a home-directory path"
same "a token-shaped string in a Decisions cell" "$(dec "$(entry 1 proposed "{question: \"use $FX_TOKEN\"}")")" "a token-shaped string"
same "  ... or in a stored-set cell" "$(RUNS "$(RR arguments "sk-abcdefghijklmnopqrstuvwxyz0123")")" "run.value: a token-shaped string"

echo "== the scan walks every string =="
# scan <json> [private-repos]: scan_strings over the value; the refusal from
# "refused: " on, or "ok".
scan() {
    printf '%s' "$1" > "$T/sc.json"
    if jq -n -L "$HERE" --slurpfile s "$T/sc.json" --arg private "${2-}" 'include "state-schema";
            $s[0] | scan_strings($private | split(",") | map(select(. != ""))) | empty' 2> "$T/sc.err" < /dev/null; then
        echo ok
    else
        sed -n 's/.*\(refused: \)/\1/p' "$T/sc.err" | sed -n 1p
    fi
}
# Every string of a state holding every section, each replaced in turn by a
# token-shaped string, is refused, naming its path: the scan reads the value,
# not a list of columns.
FULL=$(with '.holds = [{hold: "h1", on: "acme/widgets#12", until: "lifted", set_by: "the human", set: "2026-09-29T20:30Z", lifted: ""}]
    | .run = [{key: "cap", value: "3", set_by: "the human", set: "2026-09-28T11:27Z"}]
    | .standing = [{standing: "s1", kind: "answer", on: "", until: "", what: "panels first", owner: "alice", relayed_by: "", set: "2026-09-29T17:42Z"}]
    | .work = [{item: "audit", kind: "local-agent", who: "me", next: "finish", wakes: "0", updated: "2026-09-29T17:42Z"}]
    | .decisions = {next: 2, entries: [{decision: "1", round: "0", question: "which?", options: "a\nb", state: "proposed", source: "self [20260927T233505Z raise 41]", updated: "2026-09-27T23:40Z"}]}
    | .written = "2026-09-26T09:00:00Z"')
eq "a full state passes the scan" ok "$(scan "$FULL")"
printf '%s' "$FULL" | jq -c '[paths(strings)]' > "$T/paths.json"
NP=$(jq length "$T/paths.json")
MISSED=
i=0
while [ "$i" -lt "$NP" ]; do
    P=$(jq -c --argjson i "$i" '.[$i]' "$T/paths.json")
    NAME=$(printf '%s' "$P" | jq -r 'map(if type == "number" then "[\(.)]" else ".\(.)" end) | join("") | ltrimstr(".")')
    GOT=$(scan "$(printf '%s' "$FULL" | jq -c --argjson p "$P" --arg t "$FX_TOKEN" 'setpath($p; "use " + $t)')")
    [ "$GOT" = "refused: $NAME: a token-shaped string" ] || MISSED="$MISSED $NAME[$GOT]"
    i=$((i + 1))
done
[ "$NP" -ge 50 ] && [ -z "$MISSED" ] && ok "every string of a full state is scanned, naming its path ($NP paths)" \
    || bad "every string of a full state is scanned, naming its path ($NP paths)" "$MISSED"
# A field no check knows yet, at any depth, is scanned without being named:
# a scan over a list of columns would miss it.
eq "a new top-level field's string is scanned" "refused: notes: a home-directory path" "$(scan "$(with --arg h "$FX_HOME_A" '.notes = $h')")"
eq "  ... and one nested in a new object and list" "refused: holdings[0].extra.more[1]: a token-shaped string" \
    "$(scan "$(with --arg t "$FX_TOKEN" '.holdings[0].extra = {more: ["fine", $t]}')")"
eq "  ... and a private repository in it" "refused: holdings[0].extra.note: names acme/secret, a repository that isn't public" \
    "$(scan "$(with '.holdings[0].extra = {note: "after acme/secret#3"}')" acme/secret)"
eq "a string value itself is scanned (record/reasoning)" "refused: value: a home-directory path" "$(scan "$(jq -nc --arg h "$FX_HOME_B" '"see " + $h')")"
eq "  ... and a rotation's fields (record/rotation)" "refused: predecessor: a token-shaped string" \
    "$(scan "$(jq -nc --arg t "$FX_TOKEN" '{start: "2026-10-01", end: "2026-10-07", host_repo: "acme/widgets", predecessor: $t}')")"
# check_record runs it last, over strings no column check reads.
eq "check_record refuses a token in a How to confirm, which no column check reads" "refused: side_effects[0].how_to_confirm: a token-shaped string" \
    "$(check "$(with --arg t "$FX_TOKEN" '.side_effects[0].how_to_confirm = "use " + $t')")"
eq "  ... a home path in a deferral's reason" "refused: deferrals[0].reason: a home-directory path" \
    "$(check "$(with --arg h "$FX_HOME_A" '.deferrals[0].reason = "see " + $h')")"
eq "  ... and a private repository in a reversal" "refused: reversals[0].reason: names acme/secret, a repository that isn't public" \
    "$(check "$(with '.reversals[0].reason = "waits on acme/secret#3"')" acme/secret)"
eq "  ... while a column's own check still speaks first" "refused: repo: names acme/secret, a repository that isn't public" \
    "$(check "$(with '.holdings[0].repo = "acme/secret"')" acme/secret)"

echo "== through state-write.sh and the core =="
# A roadmap record in the session, written through the real write script with
# the GitHub and koto stand-ins.
WR="$HERE/state-write.sh"
SW=coordinate-roadmap-plugin-system-20260926T140000Z
export RS_SESSION=$SW
RM=(--scope roadmap --name plugin-system --repo "$REPO" --skip-session-checks)
NEWJ=$(record_json roadmap plugin-system | jq -c --argjson h "$(holding feature-2)" '.holdings = [$h]')
seed_rm() { db_init; seed_session "$SW" "$(record_json roadmap plugin-system)"; }
# A state that names a private repository passes every check that needs no
# visibility read, so only the core's check against the host's private list
# can refuse it.
state_json "$(printf '%s' "$NEWJ" | jq -c '.holdings[0].repo = "acme/secret"')" > "$T/priv.json"

seed_rm
SNAP=$(session_snapshot "$SW")
[ "$SNAP" != none ] && ok "the session holds the record's keys" || bad "the session holds the record's keys" ""
bash "$WR" "${RM[@]}" --state-file "$T/priv.json" > /dev/null 2> "$T/err"; rc=$?
eq "a state naming a private repository is refused before any key is written" 65 "$rc"
grep -q 'state-write: refused: repo: names acme/secret, a repository that isn.t public' "$T/err" \
    && ok "  ... with the module's message" || bad "  ... with the module's message" "$(cat "$T/err")"
eq "  ... and no key changed" "$SNAP" "$(session_snapshot "$SW")"
state_json "$NEWJ" > "$T/new.json"
jq -c '.holdings[0].worker = "session_feature-2"' "$T/new.json" > "$T/worker.json"
bash "$WR" "${RM[@]}" --state-file "$T/worker.json" > /dev/null 2> "$T/err"; rc=$?
eq "a worker shaped like a session id is refused" 65 "$rc"
grep -q 'refused: worker: the shape of a session id' "$T/err" && ok "  ... with its refused: message" || bad "  ... with its refused: message" "$(cat "$T/err")"
eq "  ... and no key changed" "$SNAP" "$(session_snapshot "$SW")"
# A write the core accepts, then one built from the read before it.
bash "$WR" "${RM[@]}" --state-file "$T/new.json" > /dev/null 2> "$T/err"; rc=$?
eq "a valid state is written to the session" 0 "$rc"
SNAP=$(session_snapshot "$SW")
bash "$WR" "${RM[@]}" --state-file "$T/new.json" > /dev/null 2> "$T/err"; rc=$?
eq "a write built from a stale read is refused as record-changed" 12 "$rc"
grep -q 'record-changed' "$T/err" && ok "  ... naming record-changed" || bad "  ... naming record-changed" "$(cat "$T/err")"
eq "  ... and no key changed" "$SNAP" "$(session_snapshot "$SW")"
# A write that changes a section another writer flag owns: Holds, through
# state-write.sh, which never opens HOLDS_WRITER.
session_state "$SW" | jq -c '.holdings |= map(del(.pushed_head))
    | .holds = [{hold: "after-release", on: "acme/widgets#12", until: "lifted", set_by: "the human", set: "2026-09-29T20:30Z", lifted: ""}]' > "$T/hold.json"
bash "$WR" "${RM[@]}" --state-file "$T/hold.json" > /dev/null 2> "$T/err"; rc=$?
eq "a write changing a section another writer owns is refused" 65 "$rc"
grep -q 'Holds section changes only through state-hold.sh' "$T/err" && ok "  ... by the owner check" || bad "  ... by the owner check" "$(cat "$T/err")"
eq "  ... and no key changed" "$SNAP" "$(session_snapshot "$SW")"

echo "== question identities, times, old entries' escalation =="
sj() { jq -nc -L "$HERE" "include \"state-schema\"; $1"; }
eq "identity: one pattern, a decision id of 1 to 20 digits" "true|true|false|false" \
    "$(sj '["w1/1", "work-on.w1_x/12345678901234567890", "w1/123456789012345678901", "-w1/2"] | map(test("^" + re_identity + "$")) | map(tostring) | join("|")' | jq -r .)"
eq "identity: d_identity reads it from a question source" "w1/000000000002|" \
    "$(sj '[{source: "question w1/000000000002 [20260926T070000Z report 3.1]"}, {source: "worker w1 [20260926T070000Z report 3.1]"}] | map(d_identity) | join("|")' | jq -r .)"
eq "time_key: raise and record times as instants, a fraction after its whole second, an unreadable one last" \
    '["2026-09-26T06:00:00Z","2026-09-26T06:00Z","2026-09-26T06:00:00.5Z","2026-09-26T06:00:01Z","soon"]' \
    "$(sj '["soon", "2026-09-26T06:00:01Z", "2026-09-26T06:00:00.5Z", "2026-09-26T06:00:00Z", "2026-09-26T06:00Z"] | sort_by(time_key, .)')"
eq "age_minutes: whole minutes since, null when the time doesn't read" "[90,null,null]" \
    "$(sj '["2026-09-26T06:00Z", "", null] | map(age_minutes("2026-09-26T07:30:30Z" | strptime("%Y-%m-%dT%H:%M:%SZ") | mktime))')"
# An entry with no identity keeps the checks it was escalated under.
probs() { jq -nc -L "$HERE" --argjson e "$1" --arg t "${2:-a person}" "include \"state-schema\"; \$e | escalation_problems(\$t) | length"; }
eq "escalation_problems: an old entry passing the old checks passes" 0 "$(probs "$(entry 1 coordinator-verdict "$ESC")")"
for k in recommendation reason context problem grounds; do
    M_BLANK="$ESC + {$k: \" \"}"
    eq "escalation_problems: an old entry with a blank $k fails, as before" true "$(probs "$(entry 1 coordinator-verdict "$M_BLANK")" | jq '. > 0')"
done
M_REC_LATER="$ESC + {recommendation: \"ship later\"}"
eq "escalation_problems: an old entry whose recommendation isn't an option fails" true "$(probs "$(entry 1 coordinator-verdict "$M_REC_LATER")" | jq '. > 0')"
M_OPT_UNEXPLAINED="$ESC + {options: \"keep option d and ship\nswitch to option c -- versions pin\"}"
eq "escalation_problems: an old entry with an option unexplained fails" true "$(probs "$(entry 1 coordinator-verdict "$M_OPT_UNEXPLAINED")" | jq '. > 0')"
eq "escalation_problems: an old entry for another target fails" true "$(probs "$(entry 1 coordinator-verdict "$ESC")" "coordinator ws" | jq '. > 0')"
# Built outside the command substitutions: bash 3.2 mis-parses an escaped
# quote inside "$(cmd "...")" written inline.
HELD_OK="$ESC + {source: \"question w1/000000000002 [20260926T070000Z report 3.1]\", options: \"\", recommendation: \"\", context: \"\", grounds: \"changes-scope\"}"
HELD_BAD="$ESC + {source: \"question w1/000000000002 [20260926T070000Z report 3.1]\", grounds: \"scope\"}"
eq "escalation_problems: a held entry needs only its pass-up ground and target" "0|true" \
    "$(probs "$(entry 1 coordinator-verdict "$HELD_OK")")|$(probs "$(entry 1 coordinator-verdict "$HELD_BAD")" | jq '. > 0')"

done_tests state-schema
