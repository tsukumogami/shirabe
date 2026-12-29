# helpers.sh -- shared by the board, land and merge tests. Sourced after the
# test sets HERE (the scripts directory) and T (its temporary directory).
#
# bt_setup: a localized plugin tree at $T/plugin holding copies of the scripts
# under test, coord-log.sh and the record codec (and scripts/lib's
# squash-message.sh, at its own path in the tree), with stand-ins for
# posture-read.sh and state-holding.sh beside them, and a stand-in
# merge-exec.sh at skills/execute/scripts/ (so no test depends on the real
# ones, and no script needs an override to find them); gh-board as `gh` on
# PATH; the koto stand-in as KOTO_BIN.
# bt_materialize <case.json> <dir>: gh-board response files from one case.
# bt_session / bt_enter / bt_evidence / bt_capture / bt_sealed: hand-written
# session logs in the koto stand-in's store.
TD="$HERE/testdata"
H=0123456789abcdef0123456789abcdef01234567
MOVED=1111111111111111111111111111111111111111
HASH=feedfacefeedfacefeedfacefeedfacefeedfacefeedfacefeedfacefeedface

bt_setup() {
    local f S="$T/plugin/skills/coordinate/scripts"
    mkdir -p "$S" "$T/plugin/scripts/lib" "$T/plugin/skills/execute/scripts" "$T/plugin/skills/coordinate/koto-templates" "$T/bin" "$T/koto/sessions" "$T/koto/cache" "$T/state"
    for f in board-lib.sh board-verdict.sh runs-superseded.jq board-record.sh land-check.sh land-merge.sh merge-confirm.sh \
             merged-facts.sh coord-log.sh coord-verdict.sh state-common.sh state-read.sh state-schema.jq \
             panel-evidence.sh merge-order-entry.sh pause-read.sh milestone.sh dispatch-common.sh state-entry.sh \
             authority-refresh.sh state-write-core.sh; do
        cp "$HERE/$f" "$S/$f"
    done
    cp "$HERE/../../../scripts/lib/squash-message.sh" "$T/plugin/scripts/lib/squash-message.sh"
    # land-check.sh asks these which model review seats have to run on.
    for f in review-seat-model.sh lib/claude-md-header.sh lib/default-remote-ref.sh; do
        cp "$HERE/../../../scripts/$f" "$T/plugin/scripts/$f"
    done
    # state-common.sh sources the login pattern and scrubber from here.
    cp "$HERE/../../../scripts/lib/claim-state.sh" "$T/plugin/scripts/lib/claim-state.sh"
    ln -sf "$TD/board/stand-in-shirabe" "$T/bin/shirabe"
    cp "$TD/board/stand-in-posture-read.sh" "$S/posture-read.sh"
    cp "$TD/board/stand-in-state-holding.sh" "$S/state-holding.sh"
    # No holdings until a test writes some: an empty list, which every
    # holdings read (bl_review_evidence's included) reads as no row.
    echo '[]' > "$T/state/holdings"
    cp "$TD/board/stand-in-merge-exec.sh" "$T/plugin/skills/execute/scripts/merge-exec.sh"
    : > "$T/plugin/skills/coordinate/koto-templates/coordinate.md"
    ln -sf "$TD/gh-board" "$T/bin/gh"
    PATH="$T/bin:$PATH"
    PS="$S"
    export PATH KOTO_BIN="$TD/board/koto" KOTO_BOARD_DIR="$T/koto" KOTO_BOARD_HASH="$HASH" BT_STATE="$T/state"
    export GH_BOARD_DIR="$T/gh"
    mkdir -p "$GH_BOARD_DIR"
}

# bt_case <name>: the case's board JSON from base.jq and cases/<name>.jq.
bt_case() {
    jq -n -L "$TD/board" -f "$TD/board/base.jq" | jq -L "$TD/board" -f "$TD/board/cases/$1.jq"
}

bt_materialize() {
    local f=$1 d=$2 k n i suffix
    rm -rf "$d"; mkdir -p "$d"
    # The repository has no CLAUDE.md on its base branch until a test writes
    # one, so it names no model for review seats.
    echo 'gh: Not Found (HTTP 404)' > "$d/contents-main-CLAUDE.md.err"; echo 1 > "$d/contents-main-CLAUDE.md.rc"
    for k in $(jq -r 'keys[] | select(startswith("__") | not)' "$f"); do
        n=$(jq -r --arg k "$k" '.[$k] | if type == "object" and has("__seq") then (.__seq | length) else 1 end' "$f")
        i=1
        while [ "$i" -le "$n" ]; do
            suffix=; [ "$i" -gt 1 ] && suffix=".$i"
            jq -c --arg k "$k" --argjson i $((i - 1)) '.[$k]
                | (if type == "object" and has("__seq") then .__seq[$i] else . end)
                | if type == "object" and has("__pages") then .__pages[] else . end' "$f" > "$d/$k.out$suffix"
            i=$((i + 1))
        done
    done
    for k in rc err sleep; do
        jq -r --arg k "__$k" '(.[$k] // {}) | to_entries[] | "\(.key)\t\(.value)"' "$f" | while IFS='	' read -r key val; do
            printf '%s\n' "$val" > "$d/$key.$k"
        done
    done
}

# bt_board <name>: materialize a case into $GH_BOARD_DIR.
# With BT_PRVIEW_BODY set, it also writes pull request #12's view: the
# merge state CLEAN, a title, and that body (land-merge.sh reads title and
# body for the message).
# A suite whose own gh stand-in answers `gh pr view` leaves it unset, since a
# prview file routes every `pr view` to gh-board.
bt_board() {
    bt_case "$1" > "$T/case.json" && bt_materialize "$T/case.json" "$GH_BOARD_DIR" || return 1
    if [ -n "${BT_PRVIEW_BODY-}" ]; then
        printf '%s' "$BT_PRVIEW_BODY" > "$T/prview-body"
        bt_prview CLEAN "$T/prview-body"
    fi
}

bt_logf() { printf '%s\n' "$KOTO_BOARD_DIR/sessions/$1/koto-$1.state.jsonl"; }
bt_append() { # bt_append <S> <type> <payload-json> [timestamp]
    local f seq
    f=$(bt_logf "$1")
    seq=$(wc -l < "$f" | tr -d ' ')
    jq -nc --argjson s "$seq" --arg ts "${4:-2026-09-26T12:00:00.000Z}" --arg t "$2" --argjson p "$3" \
        '{seq: $s, timestamp: $ts, type: $t, payload: $p}' >> "$f"
}
# bt_session <S> [plugin-root] [hash] [host] [scope]
bt_session() {
    local s=$1 root=${2:-$T/plugin} hash=${3:-$HASH} host=${4:-acme/widgets} scope=${5:-roadmap}
    mkdir -p "$KOTO_BOARD_DIR/sessions/$s"
    jq -nc --arg w "$s" --arg h "$hash" '{schema_version: 1, workflow: $w, template_hash: $h, created_at: "2026-09-26T10:00:00.000Z"}' > "$(bt_logf "$s")"
    bt_append "$s" workflow_initialized "$(jq -nc --arg r "$root" --arg host "$host" --arg sc "$scope" \
        '{template_path: "x", variables: {PLUGIN_ROOT: $r, SCOPE: $sc, ROADMAP: "docs/roadmaps/ROADMAP-demo.md", DISCIPLINE: "", HOST_REPO: $host}}')"
}
bt_enter() { bt_append "$1" "${3:-transitioned}" "$(jq -nc --arg t "$2" '{from: "x", to: $t, condition_type: "auto"}')"; }
bt_evidence() { # bt_evidence <S> <state> <fields-json> [timestamp]
    bt_append "$1" evidence_submitted "$(jq -nc --arg s "$2" --argjson f "$3" '{state: $s, fields: $f}')" "${4-}"
}
bt_capture() { bt_append "$1" variable_captured "$(jq -nc --arg k "$2" --arg v "$3" '{key: $k, value: $v}')"; }
# bt_sealed <S> <state> <NAME> <token>: a capture sealed to the latest entry into <state>.
bt_sealed() {
    local v
    v=$(bash "$PS/coord-log.sh" seal --session "$1" --state "$2" --token "$4") || return 1
    bt_capture "$1" "$3" "$v"
}

PASS=0
FAIL=0
ok()  { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }
eq() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "want [$2], got [$3]"; fi; }

# bt_run <S> <start-posture-token>: a run that started, read its posture,
# found its record (its own session holds it: a sealed bare `found`), and
# reached verify with a prediction.
bt_run() {
    bt_session "$1"
    bt_enter "$1" start_posture
    bt_sealed "$1" start_posture POSTURE "$2"
    bt_enter "$1" record_find
    bt_sealed "$1" record_find RECORD_FIND "${BT_FIND_TOKEN:-found}"
    bt_enter "$1" verify
    bt_evidence "$1" verify '{"prediction":"every job green"}'
}
# bt_verified <S> <pr> <sha>: verify_board's sealed verdict, then on to land.
bt_verified() {
    bt_enter "$1" verify_board
    bt_sealed "$1" verify_board VERIFIED "verified $2 $3"
    bt_enter "$1" verified_confirm
}
# bt_record_body <reversals-json> [holds-json]: the run's record, with the
# given Reversals rows and holds, as $T/rec.json (the real codec renders it to
# check it), and, when the session $S names is open on the koto stand-in, in
# its keys (bt_session_record).
bt_record_body() {
    jq -nc --argjson r "$1" --argjson h "${2:-[]}" '{scope: {kind: "roadmap", name: "demo"}, holdings: [], deferrals: [], side_effects: [], reversals: $r, holds: $h}' > "$T/rec.json"
    bt_record_here
}
# bt_record_here: the record into $S's keys, when $S is a session the koto
# stand-in holds a log for; otherwise the suite seeds it later.
bt_record_here() {
    [ -n "${S-}" ] && [ -f "$(bt_logf "$S")" ] || return 0
    bt_session_record "$S"
}
# bt_record_paused <standing-rows-json> [holds-json]: the record, with pull
# request #12's holding on Feature 2 and the given Standing rows; bt_pause
# <id> <kind> <on> <until> prints one Standing row.
bt_record_paused() {
    jq -nc --argjson s "$1" --argjson h "${2:-[]}" '{scope: {kind: "roadmap", name: "demo"},
        holdings: [{unit: "Feature 2", entry_point: "/shirabe:deliver", mode: "--auto", phase: "executing",
            dispatch_status: "dispatched", return_path: "message", worker: "worker-f2", repo: "acme/widgets",
            branch: "feat/x", verified_head: "", dispatched: "2026-09-26",
            pull_request: "[#12](https://github.com/acme/widgets/pull/12)"}],
        deferrals: [], side_effects: [], reversals: [], holds: $h, standing: $s}' > "$T/rec.json"
    bt_record_here
}
# bt_session_record <S>: the record bt_record_body or bt_record_paused last
# built ($T/rec.json), as the session holds it in S's keys (record/meta and one
# key per section), so a reader finds the record's holds or pauses there.
bt_session_record() {
    local f pair field key
    # A record seeded before in the stand-in's store goes first, so no section
    # it held and this one doesn't is left behind.
    rm -f "${KOTO_BOARD_DIR:-/nonexistent}/sessions/$1/ctx/record__"*
    jq -c '{scope, store: "session", written: "2026-09-26T11:00:00Z", pending: false}' "$T/rec.json" > "$T/meta.json"
    "$KOTO_BIN" context add "$1" record/meta --from-file "$T/meta.json" || return 1
    for pair in holdings:holdings deferrals:deferrals side_effects:side-effects reversals:reversals decisions:decisions holds:holds run:run standing:standing work:work; do
        field=${pair%%:*} key=${pair#*:}
        jq -e --arg f "$field" 'has($f)' "$T/rec.json" > /dev/null || continue
        jq -c --arg f "$field" '.[$f]' "$T/rec.json" > "$T/sec.json"
        "$KOTO_BIN" context add "$1" "record/$key" --from-file "$T/sec.json" || return 1
    done
}
bt_pause() {
    jq -nc --arg s "$1" --arg k "$2" --arg o "$3" --arg u "$4" \
        '{standing: $s, kind: $k, on: $o, until: $u, what: "x", owner: "the human", relayed_by: "", set: "2026-10-01T19:37Z"}'
}
bt_holdings() { # bt_holdings <pr-links...>: Holdings rows for worker-f12 linking each
    local l
    for l in "$@"; do jq -nc --arg l "$l" '{worker: "worker-f12", pull_request: $l, repo: "x", return_path: "message"}'; done | jq -sc . > "$BT_STATE/holdings"
}

# bt_leg_round <request> <leg> <child> [round-json]: a Holdings row linking
# acme/widgets#12 that returns on the leg, the request's view with the leg
# bound to <child>, and, when given, the child session's review_round.json.
bt_leg_round() {
    jq -nc --arg rp "leg $1:$2" '[{worker: "w", pull_request: "[#12](https://github.com/acme/widgets/pull/12)", repo: "acme/widgets", return_path: $rp}]' > "$BT_STATE/holdings"
    mkdir -p "$KOTO_BOARD_DIR/requests" "$KOTO_BOARD_DIR/sessions/$3/ctx"
    jq -nc --arg r "$1" --arg l "$2" --arg c "$3" '{request_id: $r, legs: {($l): {name: $l, bound_child: $c}}}' > "$KOTO_BOARD_DIR/requests/$1.json"
    rm -f "$KOTO_BOARD_DIR/sessions/$3/ctx/review_round.json"
    [ $# -lt 4 ] || printf '%s\n' "$4" > "$KOTO_BOARD_DIR/sessions/$3/ctx/review_round.json"
}
# bt_result [round-json] [session]: a message-path worker's final report,
# ending with the result block render-result.sh prints for <session>
# (issue_12), which carries a review_round line when a round is given.
bt_result() {
    printf 'Ready: review passed, CI green.\n\n=== RESULT ===\nsession=%s\npr=https://github.com/acme/widgets/pull/12\n' "${2:-issue_12}"
    [ -z "${1-}" ] || printf 'review_round=%s\n' "$1"
    printf '=== END RESULT ===\n\n=== WORK IN FLIGHT ===\n- acme/widgets#12\n'
}
# bt_report <S> <topic> [round-json] [event]: in <S>'s log, the `wait`
# evidence the coordinator submitted for <topic>'s message (event report
# unless given), the worker's result block included.
bt_report() {
    bt_evidence "$1" wait "$(jq -nc --arg t "$2" --arg e "${4:-report}" --arg r "$(bt_result "${3-}")" '{event: $e, unit: $t, report: $r}')"
}
# bt_reported_round <S> <topic> [round-json]: a Holdings row for <topic>
# linking acme/widgets#12 that returns by message (no leg, so no session the
# land step can reach), and <topic>'s report (bt_report).
bt_reported_round() {
    jq -nc --arg t "$2" '[{worker: $t, pull_request: "[#12](https://github.com/acme/widgets/pull/12)", repo: "acme/widgets", return_path: "message"}]' > "$BT_STATE/holdings"
    bt_report "$1" "$2" "${3-}"
}
# bt_round [reviewed-head] [verdict-of-third-seat]: a three-seat review round
# of the unit pull request #12 is for: acme/widgets#12, on the branch
# bt_prview gives as the pull request's head.
bt_round() {
    jq -nc --arg h "${1:-$H}" --arg v "${2:-pass}" '{reviewed_head: $h,
        unit: {repo: "acme/widgets", branch: "feat/x", issue: "acme/widgets#12"}, seats: [
        {seat: "architect", model: "sonnet", run: "agent-r1", verdict: "pass"},
        {seat: "maintainer", model: "sonnet", run: "agent-r2", verdict: "pass"},
        {seat: "pragmatic", model: "sonnet", run: "agent-r3", verdict: $v}]}'
}
# bt_of <branch> <issue-number>: the round on stdin, as one of that unit.
bt_of() { jq -c --arg b "$1" --arg n "$2" '.unit = {repo: "acme/widgets", branch: $b, issue: "acme/widgets#\($n)"}'; }
# bt_old: the round on stdin as one stored before rounds named their unit.
bt_old() { jq -c 'del(.unit)'; }
# bt_child <child> [round-json]: a worker's session, holding that round.
bt_child() {
    mkdir -p "$KOTO_BOARD_DIR/sessions/$1/ctx"
    rm -f "$KOTO_BOARD_DIR/sessions/$1/ctx/review_round.json"
    [ $# -lt 2 ] || printf '%s\n' "$2" > "$KOTO_BOARD_DIR/sessions/$1/ctx/review_round.json"
}
# bt_child_log <child> <issue-number> [issue-repo] [taken-repo]: the child's
# log, for a run of that issue: ISSUE_REPO as given ("" for an issue in the
# run's own repository), and the repository its claim read named.
bt_child_log() {
    local f
    bt_session "$1"
    f=$(bt_logf "$1")
    jq -c --arg n "$2" --arg r "${3-}" 'if .type == "workflow_initialized"
        then .payload.variables = {ISSUE_NUMBER: $n, ISSUE_REPO: $r} else . end' "$f" > "$T/child.log" \
        && mv "$T/child.log" "$f"
    mkdir -p "$KOTO_BOARD_DIR/sessions/$1/ctx"
    rm -f "$KOTO_BOARD_DIR/sessions/$1/ctx/work__take_read"
    [ -z "${4-}" ] || printf 'issue=%s#%s\nlogin=w\n' "$4" "$2" > "$KOTO_BOARD_DIR/sessions/$1/ctx/work__take_read"
}
# bt_child_result <child> <pr-url>: the finished child's result names <pr-url>.
bt_child_result() {
    mkdir -p "$KOTO_BOARD_DIR/status"
    jq -nc --arg p "$2" '{current_state: "done", is_terminal: true, result: {status: "success", payload: {pr: $p}}}' > "$KOTO_BOARD_DIR/status/$1.json"
}

# bt_merged <state> <files-json>: pull request #12's view, and the default
# branch; then bt_blob <ref> <path> <sha|absent|fail> for each blob read.
# bt_body: a pull request body with a Part 1 and a Part 2 that carries no
# review round, as every body does: the land step reads the round elsewhere.
BT_PART1='Reads the worker'"'"'s **review round** in the `land` step.'
bt_body() {
    printf '%s\n\n---\n\n## Verification\n\nThe suites pass.\n' "$BT_PART1"
}
# bt_table_body [reviewed-head] [verdict-of-third-seat]: a body whose Part 2
# also carries a three-seat Review panel table at <reviewed-head> ($H), as
# bodies written before the round left them did. The land step never reads it.
bt_table_body() {
    local r=${1:-$H} v=${2:-pass}
    printf '%s\n\n---\n\n## Review panel\n\n| Seat | Model | Run | Verdict | Reviewed head |\n|---|---|---|---|---|\n' "$BT_PART1"
    printf '| architect | sonnet | comment-101 | pass | %s |\n| maintainer | sonnet | comment-102 | pass | %s |\n| pragmatic | sonnet | comment-103 | %s | %s |\n' "$r" "$r" "$v" "$r"
}
# bt_prview <merge-state> [body-file]: pull request #12's view for land-check
# (default body: bt_body), its head branch feat/x in acme/widgets.
bt_prview() {
    local b
    if [ -n "${2-}" ]; then b=$(cat "$2"); else b=$(bt_body); fi
    jq -nc --arg s "$1" --arg b "$b" \
        '{mergeStateStatus: $s, body: $b, title: "feat(land): read the round", baseRefName: "main",
          headRefName: "feat/x", headRepository: {name: "widgets", nameWithOwner: "acme/widgets"},
          headRepositoryOwner: {login: "acme"},
          files: [{path: "skills/x.sh", additions: 1, deletions: 0}]}' > "$GH_BOARD_DIR/prview-12.out"
}

# The merge confirmation's reads (board-lib.sh's bl_merge_compare): pull
# request #12's record and the repository, then the comparison of main with
# the merge commit. BT_MC is the merge commit unless a case names another.
BT_MC=cccccccccccccccccccccccccccccccccccccccc
# bt_merged <state> [head] [merge-commit]: #12's record, the head GitHub
# merged (default $H, the verified head) and its merge commit (default
# $BT_MC; "" for none); and the repository, whose default branch is main.
bt_merged() {
    jq -nc --arg s "$1" --arg h "${2-$H}" --arg m "${3-$BT_MC}" \
        '{state: $s, headRefOid: $h, mergeCommit: (if $m == "" then null else {oid: $m} end)}' > "$GH_BOARD_DIR/prview-12.out"
    echo '{"full_name":"acme/widgets","default_branch":"main"}' > "$GH_BOARD_DIR/repo.out"
}
# bt_reach <status|fail|notfound> [merge-commit]: the comparison of main with
# the merge commit (default $BT_MC): a status (behind or identical means the
# commit is on main), or a failed read.
bt_reach() {
    local k="compare-main...${2-$BT_MC}"
    rm -f "$GH_BOARD_DIR/$k.out" "$GH_BOARD_DIR/$k.err" "$GH_BOARD_DIR/$k.rc"
    case "$1" in
        notfound) echo 'gh: Not Found (HTTP 404)' > "$GH_BOARD_DIR/$k.err"; echo 1 > "$GH_BOARD_DIR/$k.rc" ;;
        fail) echo 'gh: Server Error (HTTP 502)' > "$GH_BOARD_DIR/$k.err"; echo 1 > "$GH_BOARD_DIR/$k.rc" ;;
        *) jq -nc --arg s "$1" '{status: $s}' > "$GH_BOARD_DIR/$k.out" ;;
    esac
}
