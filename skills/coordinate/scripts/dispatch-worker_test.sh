#!/usr/bin/env bash
# dispatch-worker_test.sh -- dispatch-worker.sh and holding-recorded.sh against
# stand-ins for niwa, koto and the record's script, which log every call to one
# file so the order of the record write and the launch can be read back.
#
# Covered: the holding written before the launch and rewritten after; the
# launch's arguments and prompt; a leg opened for an entry point that has one
# and none for one that doesn't; a re-run on a dispatched topic launching
# nothing; a resumed `dispatching` row confirmed without a launch, or
# launched once when no session exists; a failed launch leaving
# dispatch-failed and an abandoned request; a failed launch whose session did
# appear confirmed; an unreadable listing leaving dispatching; the deadline; a
# topic a live session uses; the exact session match; a concurrent run
# refused by the lock; a mismatched topic; the record refusing a write, and a
# write ending in exit 13 (no verdict now) a plain failed write;
# --rebrief; a review-level bound in the prompt and the brief, kept out of
# the holding's mode and given once on a re-brief; --releg replacing a spent leg (and refusing an open one, a
# promoted one, a holding with a pull request); send_execution rewriting a
# scoping-ahead holding with a new leg and the execution's entry point,
# mode and phase; no session id, instance path or job id in the holding; the
# leg key written open at dispatch (and a dispatch stopped when it can't be),
# spent on a failed launch, replaced by --releg; a leg no holding names
# released when its run stops before the row is written (a failed or refused
# write, a key that can't be written, a --releg whose write fails), with the
# exit code kept and stderr saying what was left; a stranded unit dispatched
# under a new topic whose brief names the old branch and pushed head, the
# stranded row retired after, and the stranded topic itself refused;
# a roadmap unit pick lists with an explicit null issue refused, exit 1, with
# nothing written, naming roadmap-issues.sh ensure, and a paired unit's brief
# naming no milestone issue;
# --releg-imported re-attaching an imported worker, finishing after a crash at
# each step with one binding, and refusing each case the design names with
# nothing left half-done; and every exit code of holding-recorded.sh. Each
# path that moves a worker to the message path (a re-brief, a leg-bound one
# included; a re-brief after a leg was found unwatchable, from the importing
# run; an execution sent to an entry point with no leg) renders a brief whose
# dispatcher_session is the run that rendered it, which its Reporting resolves
# the coordinator from, and which shows no link step; an execution sent on a
# leg carries none.
# A confirmed launch sends one `dispatched` event whose arguments a stand-in
# for scripts/emit-event.sh records (from niwa's output on a launch, from the
# listing row on a resumed run, without a leg on the message path); a re-run,
# a re-brief and a failed launch send none; and a helper that exits non-zero
# or is missing leaves the exit code, stdout and stderr as they were. The
# scripts run from a copy of the skill laid out as the repository is, so no
# case reaches the repository's own helper.
# The input's launch field reaches niwa dispatch as exactly the --model,
# --permission-mode and --accept-session-messages it names, only when niwa's
# help lists each (a stderr line names each one dropped), with the launch
# unchanged when it's absent, and a value outside its fixed set refused before
# anything is written or launched.
# Every launch, a worker's and a lane's, carries --purpose delivery when niwa's
# help lists --purpose, and --purpose evaluation for launch.purpose evaluation;
# a niwa without it gets no --purpose and one stderr line naming it, and a
# purpose outside delivery and evaluation is refused before anything is
# written or launched.
# The launch's profile reaches niwa dispatch as --profile <name>, on a dispatch
# and on a successor, only when niwa's help lists --profile itself (not
# --no-profile, nor --profile named in another flag's text); a name outside
# niwa's profile-name grammar is refused before anything is written or
# launched.
# The worker's grant comes from one fresh `niwa authority check` made before
# a dispatch that passes authority (none for one that passes none): a
# successor's `own` carries a grant the double gained and drops one it lost
# while coord/posture.json says otherwise, and the launched worker's own check
# shows what it was passed; a named authority a bound read lacks, and any
# authority on a read that times out, is refused before launch with nothing
# written, the read handed to authority-refresh.sh either way.
# The role on a coordinator's brief: the worker path reads no Run role row.
# A coordinate brief naming this run's own scope, as coord-log.sh run-facts
# reports it and never the session name (the roadmap, with a director row
# and with none; the discipline's name and host in either order, with or
# without successor in the input), is refused, exit 1 naming --successor,
# with no holding, leg, record write, brief, lock file or launch, even for a
# paused or verdict-owed unit; a brief differing in name or host isn't its
# own; facts that can't be read exit 2 for a coordinate brief and are never
# asked for a worker's; a lane gets manager whatever the run records; a
# worker gets none, its brief and prompt the same with role fields in its
# input or run-facts failing; a plain --rebrief and a --releg read neither
# the role row nor run-facts; niwa's own arguments are the same whatever the
# role, with no --role among them; a role_change --rebrief of a held lane
# renders --role <new> and the change flags naming this run's address, and a
# plain one renders no --role; role_change is refused on a new dispatch, a
# successor, --releg, a worker holding, a bad value and a seeded holding of
# the run's own roadmap, and an address over 80 characters at render; and
# /deliver and /work-on re-briefs render as before.
# A --rebrief of a waiting unit (a recorded leg payload whose `question`
# names a question, testdata/waiting-leg/): while koto's history reads it
# open, exit 9 with nothing written; once closed, the unit runs again on a
# new leg whose brief names the answered question; a history koto can't
# read exits 2 with nothing written; an input's own answered_question never
# reaches a brief; a raiser name with `.` and `_` is an identity.
#
# Each section names the hand-offs it walks: `deliver`, `execute`, `scope` or
# `work-on`, the entry points its cases dispatch to or assert on. A section
# that walks none of them (a lock file, a missing record script, the holding
# gate, an entry point with no leg, a coordinator's own role) runs only with
# HANDOFF_ROUTE unset. HANDOFF_ROUTE=<route> runs only the sections on the
# hand-off to that entry point; with it unset every section runs.
# scripts/check-handoff.sh sets it for its routes check. The stand-ins, the
# workspace and the helpers a later section uses are set up outside every
# section, so any one route's sections run on their own.
#
# Usage: [HANDOFF_ROUTE=deliver|execute|scope|work-on] [DW_SECTION=<title>] bash skills/coordinate/scripts/dispatch-worker_test.sh
# Exit codes: 0 all pass; 1 a failure, or a HANDOFF_ROUTE this suite has no
# sections for. Needs jq. bash 3.2.
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
. "$(dirname "$0")/../../../scripts/lib/test-day.sh" || exit 1

ROUTE=${HANDOFF_ROUTE:-}
case "$ROUTE" in
    ''|deliver|execute|scope|work-on) ;;
    *) echo "FAIL HANDOFF_ROUTE=$ROUTE: this suite's routes are deliver, execute, scope and work-on"; exit 1 ;;
esac
# section <routes> <title>: print the section's header and succeed when it
# runs under HANDOFF_ROUTE, or fail so the caller skips it. An empty <routes>
# runs only with HANDOFF_ROUTE unset. DW_SECTION=<title> runs only the
# section of that title (scripts/cases/coordinate-unpaired.sh sets it).
section() {
    if [ -n "${DW_SECTION:-}" ] && [ "$2" != "$DW_SECTION" ]; then return 1; fi
    if [ -n "$ROUTE" ]; then
        case " $1 " in *" $ROUTE "*) ;; *) return 1 ;; esac
    fi
    echo "== $2 =="
}

HERE=$(cd "$(dirname "$0")" && pwd)

command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH"

T=$(mktemp -d "${TMPDIR:-/tmp}/dispatch-worker-test.XXXXXX") || exit 1
T=$(cd -P "$T" && pwd -P) || exit 1
ktg_on_exit 'case "$T" in */dispatch-worker-test.*) rm -rf "$T" ;; esac'
# dispatch-worker.sh reads koto's sessions and Claude's jobs under the home
# when a row's worker stopped; none of this host's is this suite's.
export HOME="$T/home"; mkdir -p "$HOME"

# The scripts run from a copy of the skill under $T/plugin, laid out as the
# repository is, so the dispatched event reaches the stand-in helper at
# $T/plugin/scripts/emit-event.sh (below), never the repository's.
DW="$T/plugin"
mkdir -p "$DW/skills/coordinate/scripts" "$DW/scripts"
cp "$HERE"/*.sh "$HERE"/*.jq "$DW/skills/coordinate/scripts/" || exit 1
cp -R "$HERE/../references" "$HERE/../koto-templates" "$DW/skills/coordinate/" || exit 1
# state-common.sh sources the login pattern and scrubber from scripts/lib.
mkdir -p "$DW/scripts/lib" && cp "$HERE/../../../scripts/lib/claim-state.sh" "$DW/scripts/lib/" || exit 1
# The fleet id a worker joins comes from the repository's one helper.
cp "$HERE/../../../scripts/fleet-id.sh" "$DW/scripts/" || exit 1
# So does the held pull request setting, which decides whether --issue= goes on.
cp "$HERE/../../../scripts/held-setting.sh" "$DW/scripts/" || exit 1
S="$DW/skills/coordinate/scripts/dispatch-worker.sh"
G="$DW/skills/coordinate/scripts/holding-recorded.sh"
# The copied skill's decision-next.sh is a stand-in: it logs its arguments to
# $ST/decision-next.log and prints DN_LINE (`none` unless a case sets one),
# exiting DN_RC (0 unless a case sets one, with DN_ERR on stderr).
cat >"$DW/skills/coordinate/scripts/decision-next.sh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$ST/decision-next.log"
if [ "${DN_RC:-0}" != 0 ]; then
    printf '%s\n' "${DN_ERR:-decision-next: a read failed}" >&2
    exit "$DN_RC"
fi
printf '%s\n' "${DN_LINE:-none}"
EOF
chmod +x "$DW/skills/coordinate/scripts/decision-next.sh"
# The copied skill's authority-refresh.sh is a stand-in too: it logs its
# arguments to $ST/refresh.log and keeps the detail it was given as
# $ST/recorded.json (authority-refresh_test.sh covers what the real one
# writes from it). posture-read.sh is the real one, asking the niwa stand-in
# below about CLAUDE_CODE_SESSION_ID.
cat >"$DW/skills/coordinate/scripts/authority-refresh.sh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$ST/refresh.log"
[ "${3-}" = --from-detail ] && { cp "$4" "$ST/recorded.json" 2>/dev/null || echo none >"$ST/recorded.json"; }
exit 0
EOF
chmod +x "$DW/skills/coordinate/scripts/authority-refresh.sh"
export CLAUDE_CODE_SESSION_ID=coord-under-test
unset KOTO_ANCHOR NIWA_BIN

PASS=0
FAIL=0
ok()  { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }
eq()  { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "want [$2], got [$3]"; fi; }
has() { if grep -Fq -- "$3" <<<"$2"; then ok "$1"; else bad "$1" "missing [$3] in [$2]"; fi; }
lacks() { if grep -Fq -- "$3" <<<"$2"; then bad "$1" "unexpected [$3]"; else ok "$1"; fi; }

# --- stand-ins ------------------------------------------------------------------------
#
# State lives under $ST: ctx/<key> for the session's context, rows/<topic>.json
# for the record, sessions.json for niwa's listing, calls.log for every call.

BIN="$T/bin"
mkdir -p "$BIN"
export ST="$T/state"

# A key with slashes (the legs/<request>/<leg> keys) is a file under
# directories. Leg-key writes aren't logged to calls.log, whose order the
# launch cases read; KOTO_LEG_PUT_FAIL=1 fails them.
cat >"$BIN/koto" <<'EOF'
#!/usr/bin/env bash
case "$1 $2" in
    # KOTO_GET_FAIL_KEY's first read fails, or every one with KOTO_GET_FAIL_ALL=1.
    "context get")
        [ -f "$ST/ctx/$4" ] || exit 1
        if [ -n "${KOTO_GET_FAIL_KEY:-}" ] && [ "$4" = "$KOTO_GET_FAIL_KEY" ]; then
            [ "${KOTO_GET_FAIL_ALL:-}" != 1 ] && [ -e "$ST/get_failed" ] || { : >"$ST/get_failed"; exit 1; }
        fi
        cat "$ST/ctx/$4"
        ;;
    "context exists")
        [ "${KOTO_EXISTS_FAIL_KEY:-}" != "$4" ] || exit 3
        [ -f "$ST/ctx/$4" ] || exit 1
        ;;
    "context add")
        case "$4" in legs/*) [ "${KOTO_LEG_PUT_FAIL:-}" = 1 ] && exit 1 ;; esac
        [ -n "${KOTO_ADD_FAIL_KEY:-}" ] && [ "$4" = "$KOTO_ADD_FAIL_KEY" ] && exit 1
        mkdir -p "$(dirname "$ST/ctx/$4")"
        if [ "${5-}" = --from-file ]; then cat "$6" >"$ST/ctx/$4"; else cat >"$ST/ctx/$4"; fi
        ;;
    "context remove")
        rm "$ST/ctx/$4" || exit 1
        ;;
    # KOTO_NEXT_OUT is a tick's stdout, KOTO_NEXT_ERR its stderr and
    # KOTO_NEXT_RC its exit status.
    "next "*)
        echo "koto $*" >>"$ST/calls.log"
        [ -z "${KOTO_NEXT_ERR:-}" ] || printf '%s\n' "$KOTO_NEXT_ERR" >&2
        printf '%s\n' "${KOTO_NEXT_OUT:-}"
        exit "${KOTO_NEXT_RC:-0}"
        ;;
    # A case that sets KOTO_STATE puts the run at that state.
    "status "*)
        [ -n "${KOTO_STATE:-}" ] || exit 64
        printf '{"name":"%s","current_state":"%s","is_terminal":false}\n' "$2" "$KOTO_STATE"
        ;;
    "context list")
        p=""; [ "${4-}" = --prefix ] && p=$5
        (cd "$ST/ctx" && find . -type f | sed 's#^\./##') | awk -v p="$p" 'index($0, p) == 1' | jq -R . | jq -sc .
        ;;
    "session list")
        if [ -f "$ST/koto_sessions.json" ]; then cat "$ST/koto_sessions.json"; else echo '[]'; fi
        ;;
    "request attach")
        echo "koto $*" >>"$ST/calls.log"
        [ "${KOTO_ATTACH_FAIL:-}" = 1 ] && { echo '{"error":"template-mismatch"}'; exit 1; }
        # --session <child> <request> <leg>
        jq -c --arg l "$6" --arg c "$4" '.legs[$l].bound_child = $c' "$ST/requests/$5.json" >"$ST/r.tmp" && mv "$ST/r.tmp" "$ST/requests/$5.json"
        ;;
    "request create")
        echo "koto request create $*" >>"$ST/calls.log"
        [ "${KOTO_CREATE_FAIL:-}" = 1 ] && exit 1
        n=$(( $(cat "$ST/req_n" 2>/dev/null || echo 0) + 1 )); echo "$n" >"$ST/req_n"
        # Kept as the request's view when the case keeps requests (requests/).
        if [ -d "$ST/requests" ]; then
            jq -c --arg id "req_$n" '{request_id: $id, request_state: "open", legs: (.legs | map({key: .name, value: (. + {disposition: "open", bound_child: null})}) | from_entries)}' <<<"$4" >"$ST/requests/req_$n.json"
        fi
        printf '{"request_id":"req_%s"}\n' "$n"
        ;;
    "request get")
        echo "koto request get $3" >>"$ST/calls.log"
        # A request of its own under requests/ (the re-leg cases), else the
        # one shared answer.
        [ -f "$ST/requests/$3.json" ] && { cat "$ST/requests/$3.json"; exit 0; }
        [ -f "$ST/request_get.rc" ] && exit "$(cat "$ST/request_get.rc")"
        [ -f "$ST/request_get.json" ] || exit 2
        cat "$ST/request_get.json"
        ;;
    "session dir")
        printf '%s\n' "$ST/session"
        ;;
    "request abandon-request")
        echo "koto request abandon-request $3" >>"$ST/calls.log"
        if [ "${KOTO_ABANDON_FAIL:-}" = 1 ]; then exit 1; fi
        ;;
    "request list")
        if [ -f "$ST/open_requests.json" ]; then cat "$ST/open_requests.json"; else printf '{"requests":[]}\n'; fi
        ;;
    "decisions history")
        echo "koto decisions history $3" >>"$ST/calls.log"
        [ -f "$ST/history.rc" ] && { echo "koto: the store is locked" >&2; exit "$(cat "$ST/history.rc")"; }
        [ -f "$ST/history/$3.json" ] || { echo '{"code":"decision_not_found"}' >&2; exit 2; }
        cat "$ST/history/$3.json"
        ;;
    *) exit 64 ;;
esac
EOF

cat >"$BIN/niwa" <<'EOF'
#!/usr/bin/env bash
# leave_rows: add the rows of $ST/left.json to the listing; a file that isn't
# a JSON array becomes the listing, which then can't be read.
leave_rows() {
    if jq -e 'type == "array"' "$ST/left.json" >/dev/null 2>&1; then
        jq -c --slurpfile l "$ST/left.json" '. + $l[0]' "$ST/sessions.json" >"$ST/s.tmp" && mv "$ST/s.tmp" "$ST/sessions.json"
    else
        cp "$ST/left.json" "$ST/sessions.json"
    fi
}
case "$1" in
    list)
        echo "niwa list" >>"$ST/calls.log"
        [ "${NIWA_LIST_FAIL:-}" = 1 ] && exit 1
        # NIWA_LIST_AT=<n> is the one read, counted from the first, that
        # fails, or that shows $ST/at.json when there is one.
        if [ -n "${NIWA_LIST_AT:-}" ] && [ "$(grep -c '^niwa list' "$ST/calls.log")" = "$NIWA_LIST_AT" ]; then
            [ -f "$ST/at.json" ] || exit 1
            cat "$ST/at.json"; exit 0
        fi
        cat "$ST/sessions.json"
        ;;
    authority)
        # `niwa authority check`, logged to $ST/authority.calls. The
        # coordinator's own answer (CLAUDE_CODE_SESSION_ID's) is NIWA_AUTH:
        # `bound` (default) holding NIWA_AUTH_GRANT (default all three),
        # `root` a well-formed answer that isn't bound, `hang` past every
        # bound. A worker's answer (the session id its launch printed) holds
        # what its launch passed as --grant. NIWA_AUTH_REASONS, a JSON object
        # of authority to {reason, reason_source}, gives the coordinator's
        # held entries their reasons, as niwa's check answer carries them.
        echo "niwa $*" >>"$ST/authority.calls"
        sid=; prev=
        for a in "$@"; do [ "$prev" = --session ] && sid=$a; prev=$a; done
        held=${NIWA_AUTH_GRANT-merge-pr close-issue cut-release}
        mode=${NIWA_AUTH:-bound}
        if [ "$sid" != "$CLAUDE_CODE_SESSION_ID" ]; then
            [ -f "$ST/worker-grant.$sid" ] || exit 1
            held=$(cat "$ST/worker-grant.$sid"); mode=bound
        fi
        case "$mode" in
            hang) sleep 8; exit 1 ;;
            root) printf '%s\n' '{"schema":"niwa.authority.check/v1","state":"not-dispatched","reason":"no-mapping","grant":[]}' ;;
            bound)
                r='{}'; [ "$sid" = "$CLAUDE_CODE_SESSION_ID" ] && r=${NIWA_AUTH_REASONS:-'{}'}
                jq -nc --arg h "$held" --argjson r "$r" '{schema: "niwa.authority.check/v1", state: "bound", binding: "mapping",
                    dispatch_id: "dispatch-under-test", parent: {instance: "ws+root-coord"},
                    grant: [$h | splits(" ") | select(. != "") | {authority: ., since: "2026-09-26T05:00:00Z", sources: ["dispatch"]} + ($r[.] // {})],
                    level: "autonomous",
                    points: [("merge-pr", "close-issue", "cut-release") | {point: ., decider: "session", author_exclusion: "off"}]}' ;;
        esac
        ;;
    dispatch)
        # NIWA_HELP picks the niwa being stood in for: `lineage` lists
        # --brief and --skill, `old` predates them, `fail` can't print help.
        # `grant` adds --grant and --parent-from to `lineage`.
        if [ "${2:-}" = --help ]; then
            case "${NIWA_HELP:-lineage}" in
                lineage) printf 'Flags:\n      --brief string\n      --detach\n      --name string\n      --skill string\n' ;;
                grant) printf 'Flags:\n      --brief string\n      --detach\n      --grant strings\n      --name string\n      --parent-from string\n      --skill string\n' ;;
                # `reason` adds --grant-reason to `grant`; `reasonprose`
                # names it only inside --grant's text.
                reason) printf 'Flags:\n      --brief string\n      --detach\n      --grant strings\n      --grant-reason stringArray   <authority>=<text>\n      --name string\n      --parent-from string\n      --skill string\n' ;;
                reasonprose) printf 'Flags:\n      --brief string\n      --detach\n      --grant strings   pair with --grant-reason in a later niwa\n      --name string\n      --parent-from string\n      --skill string\n' ;;
                # `launch` adds --model, --permission-mode and
                # --accept-session-messages to `lineage`.
                launch) printf 'Flags:\n      --accept-session-messages   accept messages\n      --brief string\n      --detach\n      --model string\n      --name string\n      --permission-mode string\n      --skill string\n' ;;
                # `prose` names the three flags only inside other flags' text.
                prose) printf 'Flags:\n      --brief string     not --model or --permission-mode\n      --detach\n      --model-category string   the --accept-session-messages-ish flag\n      --name string\n      --skill string\n' ;;
                # `profile` adds --no-profile and --profile to `grant`;
                # `noprofile` adds only --no-profile to `lineage`, and its
                # text names --profile.
                profile) printf 'Flags:\n      --brief string\n      --detach\n      --grant strings\n      --name string\n      --no-profile   launch with no profile\n      --parent-from string\n      --profile string   a [session.dispatch_profiles] name\n      --skill string\n' ;;
                noprofile) printf 'Flags:\n      --brief string\n      --detach\n      --name string\n      --no-profile   it cannot be combined with --profile\n      --skill string\n' ;;
                # `purpose` adds --purpose to `profile`; `purposeprose`
                # names --purpose only inside another flag's text.
                purpose) printf 'Flags:\n      --brief string\n      --detach\n      --grant strings\n      --name string\n      --parent-from string\n      --profile string   a [session.dispatch_profiles] name\n      --purpose string   delivery or evaluation\n      --skill string\n' ;;
                purposeprose) printf 'Flags:\n      --brief string\n      --detach\n      --name string\n      --purpose-tag string   not --purpose\n      --skill string\n' ;;
                # `json` adds --json to `lineage`: a launch passed it prints
                # niwa's niwa.dispatch/v1 document instead of its lines.
                json) printf 'Flags:\n      --brief string\n      --detach\n      --json\n      --name string\n      --skill string\n' ;;
                old) printf 'Flags:\n      --detach\n      --name string\n' ;;
                fail) exit 1 ;;
            esac
            exit 0
        fi
        shift
        printf 'niwa dispatch' >>"$ST/calls.log"
        # One line per call: a newline inside an argument (a coordinator's
        # prompt) is logged as \n.
        for a in "$@"; do printf ' [%s]' "${a//$'\n'/\\n}" >>"$ST/calls.log"; done
        echo >>"$ST/calls.log"
        printf '%s\n' "$1" >"$ST/prompt"
        mode=${NIWA_MODE:-ok}
        # `refuse-profile` is niwa refusing --profile <NIWA_REFUSE_PROFILE>
        # (default coordinator) as undeclared, before it provisions anything;
        # any other launch goes as `ok`.
        if [ "$mode" = refuse-profile ]; then
            mode=ok
            prev=
            for a in "$@"; do
                if [ "$prev" = --profile ] && [ "$a" = "${NIWA_REFUSE_PROFILE:-coordinator}" ]; then
                    echo "niwa: error: unknown dispatch profile \"$a\": [session.dispatch_profiles] has no such entry (declared: worker)" >&2
                    exit 1
                fi
                prev=$a
            done
        fi
        # niwa's own never-wider check against the coordinator's grant as the
        # authority stand-in holds it now, then the launched worker's grant
        # kept for its own `authority check`.
        if [ "$mode" = ok ]; then
            wg=; prev=
            for a in "$@"; do
                if [ "$prev" = --grant ]; then
                    case " ${NIWA_AUTH_GRANT-merge-pr close-issue cut-release} " in
                        *" $a "*) ;;
                        *) echo "niwa: error: authority $a (requested by --grant) is wider than the dispatcher's grant: the dispatcher holds ${NIWA_AUTH_GRANT-merge-pr close-issue cut-release} (dispatch d1)" >&2; exit 1 ;;
                    esac
                    wg="$wg $a"
                fi
                prev=$a
            done
            printf '%s\n' "${wg# }" >"$ST/worker-grant.${NIWA_HID:-0}"
        fi
        case "$mode" in
            # NIWA_HID is the harness id the `Dispatched session` line names
            # (default 0), and NIWA_NO_HID=1 leaves the line out; NIWA_DID
            # gives the listing row a dispatch_id (NIWA_NO_ROW_DID=1 keeps it
            # off the row alone), and NIWA_INST its name (default x).
            ok)
                rdid=${NIWA_DID:-}
                [ "${NIWA_NO_ROW_DID:-}" = 1 ] && rdid=""
                jq -c --arg d "$rdid" --arg n "${NIWA_INST:-x}" '. + [{"name":$n,"path":"/p","session_name":"'"$NIWA_NAME"'"} + (if $d == "" then {} else {dispatch_id: $d} end)]' "$ST/sessions.json" >"$ST/s.tmp" && mv "$ST/s.tmp" "$ST/sessions.json"
                case " $* " in
                    *" --json "*)
                        jq -nc --arg d "${NIWA_DID:-}" --arg h "${NIWA_HID:-0}" --arg s "$NIWA_NAME" --arg r "$PWD" \
                            '{schema: "niwa.dispatch/v1", session: {dispatch_id: $d, session_id: $h, short_id: $h[0:8],
                              session_name: $s, instance_name: ("ws+" + $s), instance_path: "/p", workspace_root: $r, agent: "claude"}}'
                        exit 0
                        ;;
                esac
                [ "${NIWA_NO_HID:-}" = 1 ] || printf 'Dispatched session %s\n' "${NIWA_HID:-0}"
                printf '  instance: /p\n  session name: %s\n' "$NIWA_NAME"
                ;;
            fail) exit 1 ;;
            # niwa's never-wider refusal, before any instance exists.
            refuse-wider)
                echo "niwa: error: authority close-issue (requested by --grant) is wider than the dispatcher's grant: the dispatcher holds merge-pr (dispatch d1)" >&2
                exit 1
                ;;
            fail-but-launched)
                jq -c '. + [{"name":"x","path":"/p","session_name":"'"$NIWA_NAME"'"}]' "$ST/sessions.json" >"$ST/s.tmp" && mv "$ST/s.tmp" "$ST/sessions.json"
                exit 1
                ;;
            hang) sleep 30 ;;
            # fail-left exits 1 leaving the rows of $ST/left.json listed;
            # hang-left leaves them when the deadline's TERM stops it.
            fail-left) leave_rows; exit 1 ;;
            hang-left)
                sleep 30 &
                hung=$!
                trap 'leave_rows; kill "$hung"; exit 143' TERM
                wait "$hung"
                ;;
        esac
        ;;
    *) exit 64 ;;
esac
EOF

cat >"$T/state-holding.sh" <<'EOF'
#!/usr/bin/env bash
READ=0; LIST=0; RETIRE=0; TOPIC=""; ROWF=""; SESSION=""
while [ $# -gt 0 ]; do
    case "$1" in
        --read) READ=1; shift ;;
        --list) LIST=1; shift ;;
        --retire) RETIRE=1; shift ;;
        --topic) TOPIC="$2"; shift 2 ;;
        --row-file) ROWF="$2"; shift 2 ;;
        --session) SESSION="$2"; shift 2 ;;
        --identity) IDF="$2"; shift 2 ;;
        *) exit 64 ;;
    esac
done
[ -n "$SESSION" ] || exit 64
# --identity keeps the file as $ST/identity/<topic>.json; RECORD_IDENTITY_MODE
# =fail fails it.
if [ -n "${IDF:-}" ]; then
    echo "record identity $TOPIC" >>"$ST/calls.log"
    [ "${RECORD_IDENTITY_MODE:-}" = fail ] && { echo "state-holding: the record changed" >&2; exit 12; }
    mkdir -p "$ST/identity" && cp "$IDF" "$ST/identity/$TOPIC.json"
    exit 0
fi
if [ "$LIST" = 1 ]; then
    [ "${RECORD_READ_MODE:-}" = refuse ] && exit 10
    [ "${RECORD_READ_MODE:-}" = fail ] && exit 2
    cat "$ST"/rows/*.json 2>/dev/null | jq -sc .
    exit 0
fi
if [ "$RETIRE" = 1 ]; then
    echo "record retire $TOPIC" >>"$ST/calls.log"
    [ "$(jq -r .dispatch_status "$ST/rows/$TOPIC.json" 2>/dev/null)" = stranded ] || exit 65
    rm -f "$ST/rows/$TOPIC.json"
    exit 0
fi
if [ "$READ" = 1 ]; then
    [ "${RECORD_READ_MODE:-}" = refuse ] && exit 10
    [ "${RECORD_READ_MODE:-}" = fail ] && exit 2
    [ -f "$ST/rows/$TOPIC.json" ] || exit 1
    cat "$ST/rows/$TOPIC.json"
    exit 0
fi
echo "record write $TOPIC $(jq -r .dispatch_status "$ROWF")" >>"$ST/calls.log"
[ "${RECORD_WRITE_MODE:-}" = refuse ] && exit 10
[ "${RECORD_WRITE_MODE:-}" = full ] && exit 13
# changed: the record always changes under the write (exit 12); changed-once:
# only the first write sees it.
[ "${RECORD_WRITE_MODE:-}" = changed ] && exit 12
if [ "${RECORD_WRITE_MODE:-}" = changed-once ] && [ ! -e "$ST/changed-once" ]; then
    : >"$ST/changed-once"
    exit 12
fi
cp "$ROWF" "$ST/rows/$TOPIC.json"
# The real writer prints the record's URL on a successful write.
echo "https://github.com/acme/widgets/issues/1"
EOF
chmod +x "$BIN/koto" "$BIN/niwa" "$T/state-holding.sh"
export PATH="$BIN:$PATH"
export DC_RECORD_HOLDING="$T/state-holding.sh"
# state-stored-set.sh: the Run section names the coordinator's address,
# lane-coord, unless RECORD_ADDRESS sets another or is empty, and its `role`
# row is RECORD_ROLE's, none when it is unset or empty; the Work rows
# are RECORD_WORK's (a JSON array), none by default. Every call but --list is
# logged as `state-stored-set <args>`; RECORD_DONE_MODE=fail fails a --done.
cat >"$T/state-stored-set.sh" <<'EOF'
#!/usr/bin/env bash
[ "${RECORD_STATE_MODE:-}" = fail ] && exit 2
if [ "${1-}" != --list ]; then
    printf 'state-stored-set %s\n' "$*" >>"$ST/calls.log"
    [ "${RECORD_DONE_MODE:-}" = fail ] && { echo "state-stored-set: the record changed" >&2; exit 12; }
    exit 0
fi
jq -nc --arg a "${RECORD_ADDRESS-lane-coord}" --arg r "${RECORD_ROLE:-}" --argjson w "${RECORD_WORK:-[]}" '{run: ((if $a == "" then [] else [{key: "coordinator", value: $a, set_by: "lane-coord", set: "2026-09-26T08:00Z"}] end)
    + (if $r == "" then [] else [{key: "role", value: $r, set_by: "the human", set: "2026-09-26T08:00Z"}] end)), standing: [], work: $w}'
EOF
chmod +x "$T/state-stored-set.sh"
export DC_RECORD_STATE="$T/state-stored-set.sh"
# The event helper's stand-in: each call's arguments, one per line and then
# `--`, appended to $ST/emit.calls; it prints on both streams and exits with
# $ST/emit.rc (0 without it), all of which the caller must ignore.
cat >"$DW/scripts/emit-event.sh" <<'EOF'
#!/usr/bin/env bash
{ printf '%s\n' "$@"; echo --; } >>"$ST/emit.calls"
echo "emit-event stand-in: stdout"
echo "emit-event stand-in: stderr" >&2
exit "$(cat "$ST/emit.rc" 2>/dev/null || echo 0)"
EOF

# --- the workspace -------------------------------------------------------------------

W="$T/ws"
mkdir -p "$W/.niwa" "$W/inst/.niwa"
: >"$W/.niwa/workspace.toml"
: >"$W/.niwa/instance.json"
: >"$W/inst/.niwa/instance.json"

INPUT_DELIVER='{
  "topic": "plugin-api", "repo": "acme/widgets", "entry_point": "deliver",
  "entry_args": ["plugin-api", "--no-merge"], "run_mode": "--auto", "phase": "executing",
  "authority": "You are working for the owner on acme/widgets.",
  "goal": "The plugin API ships.", "unit": "Feature 2: the plugin API",
  "checkpoints": ["The scoping PR is open.", "The PR is ready with CI green."],
  "acceptance": ["It loads a plugin."], "dispatcher_session": "coord-alpha"
}'
# What pick_facts listed (coord/pick.json): the unit must be a form pick reads
# as covering one of these.
PICK_ROADMAP='{"scope":"roadmap","name":"plugin-system","units":[
  {"unit":"Feature 1","number":1,"title":"the manifest"},{"unit":"Feature 2","number":2,"title":"the plugin API"}]}'
INPUT_SCOPE=$(printf '%s' "$INPUT_DELIVER" | jq -c '.entry_point = "scope" | .entry_args = ["plugin-api", "--intent=continue"]')

FLEET_FIXED=0123456789abcdef0123456789abcdef
# sealed <topic> [verdict]: the detail dispatch_check sealed in context
# (coord/dispatch_check.json), passing <topic>, or with another verdict.
# A new dispatch takes its topic from here, never from dispatch_topic.
# Written by printf, since every reset seals one and the hand-off eval runs
# this file on the bash 3.2 floor; a value holding a quote or a backslash,
# which printf would not escape, goes through jq.
sealed() {
    case "$1${2:-}" in
        *[\"\\]*)
            jq -nc --arg t "$1" --arg v "${2:-ok}" '{verdict: $v, reason: "", open_deferrals: [], active: 0, parked: 0,
                cap: 3, parked_bound: 2, choice: "", topic: $t}' >"$ST/ctx/coord/dispatch_check.json" ;;
        *)
            printf '{"verdict":"%s","reason":"","open_deferrals":[],"active":0,"parked":0,"cap":3,"parked_bound":2,"choice":"","topic":"%s"}\n' \
                "${2:-ok}" "$1" >"$ST/ctx/coord/dispatch_check.json" ;;
    esac
}
reset() {
    rm -rf "$ST"
    mkdir -p "$ST/ctx/coord" "$ST/rows"
    printf '[]\n' >"$ST/sessions.json"
    : >"$ST/calls.log"
    printf '%s' "$1" >"$ST/ctx/brief_input.json"
    printf '%s' "${2:-plugin-api}" >"$ST/ctx/dispatch_topic"
    sealed "${2:-plugin-api}"
    printf '%s' "$PICK_ROADMAP" >"$ST/ctx/coord/pick.json"
    # The coordinator's fleet id, fixed so two dispatches compose the same
    # prompt; the fleet section removes it to show the mint.
    printf '%s' "$FLEET_FIXED" >"$ST/ctx/fleet_id"
    rm -rf "$W/.niwa/dispatch-briefs"
    export NIWA_MODE=ok NIWA_NAME=plugin_api-1a2b3c4d
    unset NIWA_LIST_FAIL KOTO_CREATE_FAIL RECORD_READ_MODE RECORD_WRITE_MODE DISPATCH_DEADLINE_SECS NIWA_HELP RECORD_ADDRESS RECORD_ROLE RECORD_STATE_MODE RECORD_WORK RECORD_DONE_MODE KOTO_LEG_PUT_FAIL KOTO_ATTACH_FAIL KOTO_ABANDON_FAIL NIWA_HID NIWA_NO_HID NIWA_DID RECORD_IDENTITY_MODE
    unset CL_SCOPE CL_NAME CL_REPO CL_FACTS_RC
    unset NIWA_LIST_AT
    unset NIWA_AUTH NIWA_AUTH_GRANT NIWA_AUTH_REASONS NIWA_LOOKUP_SECONDS DISPATCH_POSTURE_SECONDS
}
# auth_calls: how many `niwa authority check` calls the run made.
auth_calls() { if [ -f "$ST/authority.calls" ]; then wc -l <"$ST/authority.calls" | tr -d ' '; else echo 0; fi; }
# The coord-log.sh `run` and `rrun` reach (DC_COORD_LOG): run-facts answers
# from CL_SCOPE, CL_NAME and CL_REPO (roadmap, plugin-system and acme/widgets
# unless a case sets one), or exits CL_FACTS_RC when a case sets it non-zero;
# every other subcommand goes to the copied skill's own coord-log.sh. Each
# call is logged to calls.log as `coord-log <args>`, so a case can read
# whether run-facts was asked.
CL_RUN="$T/coord-log-run.sh"
export COORD_LOG_COPY="$DW/skills/coordinate/scripts/coord-log.sh"
cat >"$CL_RUN" <<'EOF'
#!/usr/bin/env bash
printf 'coord-log %s\n' "$*" >>"$ST/calls.log"
if [ "${1-}" = run-facts ]; then
    if [ "${CL_FACTS_RC:-0}" != 0 ]; then
        echo "coord-log: the stand-in's run-facts fails" >&2
        exit "$CL_FACTS_RC"
    fi
    printf '{"scope":"%s","name":"%s","repo":"%s"}\n' "${CL_SCOPE:-roadmap}" "${CL_NAME:-plugin-system}" "${CL_REPO:-acme/widgets}"
    exit 0
fi
# The run's variables, when a case sets CL_VARS_ROADMAP (the unpaired
# refusal names the roadmap from them); otherwise the copied script answers.
if [ "${1-}" = vars ] && [ -n "${CL_VARS_ROADMAP:-}" ]; then
    printf '{"SCOPE":"roadmap","ROADMAP":"%s","HOST_REPO":"acme/widgets"}\n' "$CL_VARS_ROADMAP"
    exit 0
fi
exec bash "$COORD_LOG_COPY" "$@"
EOF
chmod +x "$CL_RUN"
run() { (cd "$W/inst" && DC_COORD_LOG="$CL_RUN" bash "$S" --session coord "$@"); }
row() { jq -r ".$1" "$ST/rows/plugin-api.json" | day_fold; }
calls() { cat "$ST/calls.log"; }

# --- a fresh dispatch: /deliver, which answers a leg ---------------------------------------

if section "deliver" "a fresh /deliver dispatch"; then
reset "$INPUT_DELIVER"
OUT=$(run 2>/dev/null); RC=$?
eq  "fresh: exit 0" 0 "$RC"
eq  "fresh: prints the session name" "session=plugin_api-1a2b3c4d" "$OUT"
LOG=$(calls)
FIRST_WRITE=$(grep -n 'record write plugin-api dispatching' "$ST/calls.log" | head -1 | cut -d: -f1)
LAUNCH=$(grep -n '^niwa dispatch' "$ST/calls.log" | head -1 | cut -d: -f1)
LAST_WRITE=$(grep -n 'record write plugin-api dispatched' "$ST/calls.log" | tail -1 | cut -d: -f1)
if [ -n "$FIRST_WRITE" ] && [ -n "$LAUNCH" ] && [ "$FIRST_WRITE" -lt "$LAUNCH" ]; then ok "fresh: holding written before the launch"; else bad "fresh: holding written before the launch" "$LOG"; fi
if [ -n "$LAST_WRITE" ] && [ "$LAST_WRITE" -gt "$LAUNCH" ]; then ok "fresh: rewritten dispatched after"; else bad "fresh: rewritten dispatched after" "$LOG"; fi
eq  "fresh: one launch" 1 "$(grep -c '^niwa dispatch' "$ST/calls.log")"
has "fresh: --name topic" "$LOG" "[--name] [plugin-api]"
has "fresh: --detach" "$LOG" "[--detach]"
has "fresh: a deliver leg opened, pinning the topic" "$LOG" '"name":"deliver","role":"deliver","template":"deliver.md","inputs":{"TOPIC":"plugin-api"}'
eq  "row: status" dispatched "$(row dispatch_status)"
eq  "row: return path" "leg req_1:deliver" "$(row return_path)"
eq  "row: worker is the topic" plugin-api "$(row worker)"
eq  "row: repo" acme/widgets "$(row repo)"
eq  "row: entry point" deliver "$(row entry_point)"
eq  "row: mode" "--auto --no-merge" "$(row mode)"
eq  "row: phase" executing "$(row phase)"
eq  "row: unit" "Feature 2: the plugin API" "$(row unit)"
eq  "row: branch empty" "" "$(row branch)"
eq  "row: pull request empty (the record's none yet)" "" "$(row pull_request)"
eq  "row: date" "$SHIRABE_TEST_DAY" "$(row dispatched)"
ROWTXT=$(cat "$ST/rows/plugin-api.json")
lacks "row: no session name" "$ROWTXT" "plugin_api-1a2b3c4d"
lacks "row: no instance path" "$ROWTXT" "/p\""
P=$(cat "$ST/prompt")
has "prompt: authority" "$P" "You are working for the owner on acme/widgets."
has "prompt: invocation" "$P" '`/shirabe:deliver plugin-api --auto --no-merge --koto-leg=req_1:deliver --fleet='"$FLEET_FIXED"'`'
has "prompt: repository" "$P" "in acme/widgets"
has "prompt: stop checkpoint" "$P" "stop at: The PR is ready with CI green."
has "prompt: brief path" "$P" "$W/.niwa/dispatch-briefs/plugin-api.md"
[ -f "$W/.niwa/dispatch-briefs/plugin-api.md" ] && ok "brief: written" || bad "brief: written" ""
lacks "fresh: no rework row, no removal" "$(calls)" "state-stored-set --session"
fi

# --- a milestone a changes-needed verdict sent back -----------------------------------------

if section "deliver" "a milestone a changes-needed verdict sent back"; then
# Its rework row is quoted into the brief and removed once the dispatch is
# confirmed; a failed removal is reported and the dispatch still succeeds.
REWORK_ROWS='[{"item":"Feature 2","kind":"rework","who":"verdict 1001","next":"Evidence clauses not held: 2. Changes needed: name the skipped plugin","wakes":"0","updated":"2026-09-26T07:00Z"},{"item":"Feature 1","kind":"rework","who":"verdict 1002","next":"Changes needed: other","wakes":"0","updated":"2026-09-26T07:00Z"}]'
reset "$INPUT_DELIVER"
printf '%s' "$PICK_ROADMAP" | jq -c '.units |= map(if .unit == "Feature 2" then .rework = "Evidence clauses not held: 2. Changes needed: name the skipped plugin" else . end)' >"$ST/ctx/coord/pick.json"
export RECORD_WORK="$REWORK_ROWS"
OUT=$(run 2>"$T/rw.err"); RC=$?
eq  "rework: dispatched" "0 session=$NIWA_NAME" "$RC $OUT"
has "rework: the brief quotes the verdict's report" "$(cat "$W/.niwa/dispatch-briefs/plugin-api.md")" "> Evidence clauses not held: 2. Changes needed: name the skipped plugin"
has "rework: the unit's rework row is removed" "$(calls)" "state-stored-set --session coord --done Feature 2 --kind rework"
lacks "rework: and no other unit's" "$(calls)" "--done Feature 1"
RM_AT=$(grep -n 'state-stored-set --session coord --done' "$ST/calls.log" | head -1 | cut -d: -f1)
LAST_WRITE=$(grep -n 'record write plugin-api dispatched' "$ST/calls.log" | tail -1 | cut -d: -f1)
if [ -n "$RM_AT" ] && [ -n "$LAST_WRITE" ] && [ "$RM_AT" -gt "$LAST_WRITE" ]; then ok "rework: removed after the holding reads dispatched"; else bad "rework: removed after the holding reads dispatched" "$(calls)"; fi
reset "$INPUT_DELIVER"
export RECORD_WORK="$REWORK_ROWS" RECORD_DONE_MODE=fail
OUT=$(run 2>"$T/rw.err"); RC=$?
eq  "rework: a failed removal still dispatches" "0 session=$NIWA_NAME" "$RC $OUT"
has "rework: and says how to remove the row" "$(cat "$T/rw.err")" 'remove it with state-stored-set.sh --session coord --done "Feature 2" --kind rework'
reset "$INPUT_DELIVER"
export RECORD_WORK="$REWORK_ROWS"
NIWA_MODE=fail; export NIWA_MODE
run >/dev/null 2>&1
lacks "rework: a failed launch removes nothing" "$(calls)" "state-stored-set --session"
fi

# --- a re-run on a dispatched topic ---------------------------------------------------------

if section "deliver" "a re-run on a dispatched topic"; then
# The fresh dispatch the re-run starts from.
reset "$INPUT_DELIVER"
run >/dev/null 2>&1

: >"$ST/calls.log"
OUT=$(run 2>/dev/null); RC=$?
eq  "re-run: exit 0" 0 "$RC"
eq  "re-run: already-dispatched" already-dispatched "$OUT"
eq  "re-run: no launch, no write" "" "$(grep -E '^niwa dispatch|record write' "$ST/calls.log")"
fi

# --- the topic a new dispatch takes: dispatch_check's, not dispatch_topic ---------------------

# A redispatch from failure (shirabe#2756): dispatch_topic is written only on
# the edge from pick, so it still names the unit pick last chose. The topic
# the dispatch checks the brief against is the one dispatch_check sealed in
# coord/dispatch_check.json, which on that visit is the failing unit's.
if section "deliver" "a redispatch from failure"; then
reset "$INPUT_DELIVER" manifest
sealed plugin-api
OUT=$(run 2>"$T/rd.err"); RC=$?
eq  "redispatch: a redispatch from failure dispatches the failing unit, not the last unit pick chose" "0 session=plugin_api-""1a2b3c4d" "$RC $OUT"
lacks "  ... with no refusal naming the stale topic" "$(cat "$T/rd.err")" "names topic"
has "  ... launching the failing unit's topic" "$(calls)" "[--name] [plugin-api]"
eq  "  ... its holding dispatched" dispatched "$(row dispatch_status)"
[ -e "$ST/rows/manifest.json" ] && bad "  ... and no holding for the stale topic" "$(cat "$ST/rows/manifest.json")" || ok "  ... and no holding for the stale topic"
# A dispatch from pick: dispatch_topic and the sealed topic agree, and a brief
# naming another topic is refused as before.
reset "$INPUT_DELIVER"
OUT=$(run 2>/dev/null); RC=$?
eq  "from pick: dispatch_topic equal to the sealed topic and the brief's dispatches" "0 session=plugin_api-""1a2b3c4d" "$RC $OUT"
reset "$(printf '%s' "$INPUT_DELIVER" | jq -c '.topic = "manifest"')"
ERR=$(run 2>&1 >/dev/null); RC=$?
eq  "from pick: a brief naming another topic is refused, exit 2" 2 "$RC"
has "  ... naming both topics" "$ERR" "brief_input.json names topic [manifest], not [plugin-api]"
eq  "  ... with nothing written or launched" "" "$(grep -E '^niwa dispatch|record write|request create' "$ST/calls.log")"
# A sealed detail that doesn't pass this dispatch refuses it, exit 2, before
# anything is written or launched, as a missing dispatch_topic did.
sealed_refused() { # sealed_refused <label> <stderr text>
    ERR=$(run 2>&1 >/dev/null); RC=$?
    eq  "sealed: $1 is refused, exit 2" 2 "$RC"
    has "  ... saying why" "$ERR" "$2"
    eq  "  ... with nothing written or launched" "" "$(grep -E '^niwa dispatch|record write|request create' "$ST/calls.log")"
}
reset "$INPUT_DELIVER"; rm -f "$ST/ctx/coord/dispatch_check.json"
sealed_refused "a missing coord/dispatch_check.json" "cannot read coord/dispatch_check.json"
reset "$INPUT_DELIVER"; printf 'ok plugin-api' >"$ST/ctx/coord/dispatch_check.json"
sealed_refused "an unreadable coord/dispatch_check.json" "is not dispatch_check's JSON detail"
reset "$INPUT_DELIVER"; printf '["ok","plugin-api"]' >"$ST/ctx/coord/dispatch_check.json"
sealed_refused "a detail that isn't an object" "records no passed topic"
reset "$INPUT_DELIVER"; sealed plugin-api at-cap
sealed_refused "a verdict that did not pass" "records no passed topic"
reset "$INPUT_DELIVER"; sealed plugin-api paused
sealed_refused "a paused verdict" "records no passed topic"
reset "$INPUT_DELIVER"; sealed "Plugin API"
sealed_refused "an invalid sealed topic" "isn't a valid topic"
reset "$INPUT_DELIVER"; sealed ""
sealed_refused "a passing verdict with no topic" "records no passed topic"
fi

# --- the leg path ------------------------------------------------------------------------------

if section "scope" "the leg path"; then
reset "$INPUT_SCOPE"
OUT=$(run 2>/dev/null); RC=$?
eq  "leg: exit 0" 0 "$RC"
LOG=$(calls)
has "leg: one-leg request named scope" "$LOG" '"name":"scope","role":"scope","template":"scope.md","inputs":{"TOPIC":"plugin-api"}'
has "leg: coordinator of record" "$LOG" "--coordinator-of-record coordinate-plugin-api"
eq  "leg: return path in the record's form" "leg req_1:scope" "$(row return_path)"
has "leg: prompt carries --koto-leg" "$(cat "$ST/prompt")" "--koto-leg=req_1:scope"
has "leg: the brief shows the same invocation" "$(cat "$W/.niwa/dispatch-briefs/plugin-api.md")" '`/shirabe:scope plugin-api --auto --intent=continue --koto-leg=req_1:scope`'
CREATE=$(grep -n 'koto request create' "$ST/calls.log" | cut -d: -f1)
if [ "$CREATE" -lt "$(grep -n 'record write' "$ST/calls.log" | head -1 | cut -d: -f1)" ]; then ok "leg: opened before the write-ahead"; else bad "leg: opened before the write-ahead" "$LOG"; fi
fi

# --- the worker's lineage flags ------------------------------------------------------------

if section "scope" "the worker's lineage flags"; then
# A niwa that takes them gets the brief and the entry point's skill.
reset "$INPUT_SCOPE"
run >/dev/null 2>&1
LAUNCHED=$(grep '^niwa dispatch' "$ST/calls.log")
has "lineage: --skill names the entry point's skill" "$LAUNCHED" "[--skill] [shirabe:scope]"
has "lineage: --brief names the brief file" "$LAUNCHED" "[--brief] [$W/.niwa/dispatch-briefs/plugin-api.md]"
[ -f "$W/.niwa/dispatch-briefs/plugin-api.md" ] && ok "lineage: the brief exists at launch" || bad "lineage: the brief exists at launch" ""

# A niwa that predates them, or whose help can't be read, launches exactly as
# before.
for help in old fail; do
    reset "$INPUT_SCOPE"
    export NIWA_HELP=$help
    run >/dev/null 2>&1; RC=$?
    eq  "lineage ($help help): exit 0" 0 "$RC"
    LAUNCHED=$(grep '^niwa dispatch' "$ST/calls.log")
    lacks "lineage ($help help): no --brief" "$LAUNCHED" "[--brief]"
    lacks "lineage ($help help): no --skill" "$LAUNCHED" "[--skill]"
    case "$LAUNCHED" in
        *" [--name] [plugin-api] [--detach]") ok "lineage ($help help): the launch ends as before" ;;
        *) bad "lineage ($help help): the launch ends as before" "$LAUNCHED" ;;
    esac
done
fi

# --- the worker's grant ------------------------------------------------------------------

BRIEF_FILE="$W/.niwa/dispatch-briefs/plugin-api.md"
named() { grep '^Named authority:' "$BRIEF_FILE"; }
if section "deliver" "the worker's grant"; then
# A worker the brief hands a merge: --grant merge-pr and nothing wider, the
# coordinator's own instance as --parent-from, and a brief that names exactly
# merge-pr.
reset "$(jq -c '.grant = ["merge-pr"]' <<<"$INPUT_DELIVER")"
export NIWA_HELP=grant
OUT=$(run 2>"$T/err"); RC=$?
eq  "grant: exit 0" "0 session=$NIWA_NAME" "$RC $OUT"
LAUNCHED=$(grep '^niwa dispatch' "$ST/calls.log")
has "grant: --grant merge-pr" "$LAUNCHED" "[--grant] [merge-pr]"
eq  "grant: one --grant" 1 "$(grep -o '\[--grant\]' <<<"$LAUNCHED" | wc -l | tr -d ' ')"
has "grant: --parent-from names the coordinator's own instance" "$LAUNCHED" "[--parent-from] [$W/inst]"
eq  "grant: the brief names merge-pr and nothing else" "Named authority: you hold merge-pr and nothing else. Report your finished work to the coordinator for review before you merge anything, and merge only after the coordinator's own message clears that pull request at a head it names, and merge it pinned to that head. A merge, close or release that needs an authority you don't hold isn't yours to take: hand it back to the coordinator in a report, and don't reach the same result another way." "$(named)"
lacks "grant: the brief names no other authority" "$(cat "$BRIEF_FILE")" "close-issue"

# A worker the brief hands no landing step: no --grant at all, and a brief that
# says it holds none. An empty list reads the same.
for g in absent empty; do
    if [ "$g" = absent ]; then reset "$INPUT_DELIVER"; else reset "$(jq -c '.grant = []' <<<"$INPUT_DELIVER")"; fi
    export NIWA_HELP=grant
    run >/dev/null 2>&1; RC=$?
    eq  "no landing step ($g): exit 0" 0 "$RC"
    LAUNCHED=$(grep '^niwa dispatch' "$ST/calls.log")
    lacks "no landing step ($g): no --grant" "$LAUNCHED" "[--grant]"
    has "no landing step ($g): --parent-from still" "$LAUNCHED" "[--parent-from] [$W/inst]"
    has "no landing step ($g): the brief says it holds none" "$(named)" "Named authority: you hold no named authority."
done

# A niwa whose dispatch help lacks --grant: dispatched without one, and the
# brief says the worker holds none.
for help in lineage old; do
    reset "$(jq -c '.grant = ["merge-pr"]' <<<"$INPUT_DELIVER")"
    export NIWA_HELP=$help
    run >/dev/null 2>"$T/err"; RC=$?
    eq  "old niwa ($help): exit 0" 0 "$RC"
    LAUNCHED=$(grep '^niwa dispatch' "$ST/calls.log")
    lacks "old niwa ($help): no --grant" "$LAUNCHED" "[--grant]"
    lacks "old niwa ($help): no --parent-from" "$LAUNCHED" "[--parent-from]"
    has "old niwa ($help): the brief says it holds none" "$(named)" "Named authority: you hold no named authority."
    has "old niwa ($help): says why" "$(cat "$T/err")" "takes no --grant"
done
fi

if section "" "the worker's grant: a successor coordinator"; then
# A successor (entry point coordinate, grant `own`) gets this coordinator's
# own grant as one fresh niwa authority check reads it now, never the start
# read stored in coord/posture.json, which here is stale either way.
INPUT_SUCCESSOR=$(jq -c '.entry_point = "coordinate" | .entry_args = ["plugin-api"] | .run_mode = "" | .grant = "own"' <<<"$INPUT_DELIVER")
STALE_CLOSE='{"grant_check":{"lookup":"answered","state":"bound","binding":"mapping","level":"autonomous","grant":["close-issue"],"parent":{"instance":"ws+root-coord"}}}'
STALE_BOTH='{"grant_check":{"lookup":"answered","state":"bound","binding":"mapping","level":"autonomous","grant":["merge-pr","close-issue"],"parent":{"instance":"ws+root-coord"}}}'
# Gained: the double holds merge-pr now, the start read didn't.
reset "$INPUT_SUCCESSOR"
export NIWA_HELP=grant NIWA_AUTH_GRANT="close-issue merge-pr"
printf '%s' "$STALE_CLOSE" >"$ST/ctx/coord/posture.json"
run >/dev/null 2>&1; RC=$?
eq  "successor, gained: exit 0" 0 "$RC"
LAUNCHED=$(grep '^niwa dispatch' "$ST/calls.log")
echo "     launched: $(grep -o '\[--grant\] \[[a-z-]*\]' <<<"$LAUNCHED" | tr '\n' ' ')"
has "successor, gained: --grant merge-pr, which coord/posture.json lacks" "$LAUNCHED" "[--grant] [merge-pr]"
has "successor, gained: --grant close-issue" "$LAUNCHED" "[--grant] [close-issue]"
lacks "successor, gained: nothing it doesn't hold" "$LAUNCHED" "[cut-release]"
eq  "successor, gained: coord/posture.json still lacks merge-pr" '["close-issue"]' "$(jq -c .grant_check.grant "$ST/ctx/coord/posture.json")"
eq  "successor, gained: one niwa authority check" 1 "$(auth_calls)"
has "successor, gained: the read is recorded from its detail" "$(cat "$ST/refresh.log")" "--session coord --from-detail"
eq  "successor, gained: ... the detail niwa's bound answer" "answered bound" "$(jq -r '.grant_check | "\(.lookup) \(.state)"' "$ST/recorded.json")"
has "successor, gained: the brief names its grant" "$(named)" "Named authority: you hold close-issue, merge-pr and nothing else."
has "successor, gained: ... and says the live reading replaces only the grant" "$(named)" "its answer replaces the grant named here and nothing else"
has "successor, gained: ... and that a narrowing line still decides" "$(named)" "a line of this brief that narrows the grant, or the coordinator's word, still decides"
has "successor, gained: ... and that its lane's decisions are its own" "$(named)" "you decide for that lane whether a pull request or an issue is reviewed, merged, closed or left open"
lacks "successor, gained: ... and waits for no clearing message on a pull request it didn't write" "$(named)" "clears that pull request"
WCHECK=$(niwa authority check --json --session 0 -C "$W/inst" --point merge-pr)
eq  "successor, gained: the worker's own check in the double shows merge-pr held" "bound merge-pr" \
    "$(jq -r '"\(.state) \([.grant[].authority | select(. == "merge-pr")] | join(","))"' <<<"$WCHECK")"
# Lost: the double dropped merge-pr since the start read, which still holds it.
reset "$INPUT_SUCCESSOR"
export NIWA_HELP=grant NIWA_AUTH_GRANT="close-issue"
printf '%s' "$STALE_BOTH" >"$ST/ctx/coord/posture.json"
run >/dev/null 2>&1; RC=$?
eq  "successor, lost: exit 0, not niwa's exit 11" 0 "$RC"
LAUNCHED=$(grep '^niwa dispatch' "$ST/calls.log")
lacks "successor, lost: no --grant merge-pr" "$LAUNCHED" "[merge-pr]"
has "successor, lost: --grant close-issue" "$LAUNCHED" "[--grant] [close-issue]"
has "successor, lost: the brief names what it holds now" "$(named)" "Named authority: you hold close-issue and nothing else."
# A coordinator niwa didn't dispatch holds nothing to pass on, whatever the
# start read said.
reset "$INPUT_SUCCESSOR"
export NIWA_HELP=grant NIWA_AUTH=root
printf '%s' "$STALE_BOTH" >"$ST/ctx/coord/posture.json"
run >/dev/null 2>"$T/err"; RC=$?
eq  "successor, root: exit 0" 0 "$RC"
lacks "successor, root: no --grant" "$(grep '^niwa dispatch' "$ST/calls.log")" "[--grant]"
has "successor, root: the brief says it holds none" "$(named)" "Named authority: you hold no named authority."
has "successor, root: ... and hands a step up with its decision made" "$(named)" "hand the step up to the coordinator in a report with your decision made"
has "successor, root: says why" "$(cat "$T/err")" "shows no bound grant"
# A read that times out refuses `own` before launch, naming the failed read,
# and the read is recorded as a failed lookup (authority-refresh.sh appends
# `unreadable` for it).
reset "$INPUT_SUCCESSOR"
export NIWA_HELP=grant NIWA_AUTH=hang NIWA_LOOKUP_SECONDS=1
printf '%s' "$STALE_BOTH" >"$ST/ctx/coord/posture.json"
run >/dev/null 2>"$T/err"; RC=$?
eq  "successor, failed read: exit 1" 1 "$RC"
has "successor, failed read: names the failed read" "$(cat "$T/err")" "fresh authority read failed (niwa authority check exited non-zero or ran past its bound)"
eq  "successor, failed read: nothing written or launched" "" "$(grep -E '^niwa dispatch|record write|request create' "$ST/calls.log")"
eq  "successor, failed read: recorded as a failed lookup" failed "$(jq -r .grant_check.lookup "$ST/recorded.json")"
# The script reads no stored posture and keeps no claim that niwa leaves a
# running session's grant alone.
lacks "the script reads no coord/posture.json" "$(cat "$HERE/dispatch-worker.sh")" "coord/posture.json"
lacks "the script's never-changes comment is gone" "$(cat "$HERE/dispatch-worker.sh")" "never changes a running session's grant"
fi

if section "deliver" "the worker's grant: the fresh read"; then
# A named grant under a bound read that doesn't hold it is refused before
# launch, naming the authority, with nothing written.
reset "$(jq -c '.grant = ["merge-pr"]' <<<"$INPUT_DELIVER")"
export NIWA_HELP=grant NIWA_AUTH_GRANT="close-issue"
run >/dev/null 2>"$T/err"; RC=$?
eq  "named, not held: exit 1" 1 "$RC"
has "named, not held: names merge-pr" "$(cat "$T/err")" "fresh authority read doesn't hold merge-pr"
eq  "named, not held: nothing written or launched" "" "$(grep -E '^niwa dispatch|record write|request create' "$ST/calls.log")"
eq  "named, not held: one niwa authority check" 1 "$(auth_calls)"
# A named grant on a read that times out: refused before launch, naming the
# failed read.
reset "$(jq -c '.grant = ["merge-pr"]' <<<"$INPUT_DELIVER")"
export NIWA_HELP=grant NIWA_AUTH=hang NIWA_LOOKUP_SECONDS=1
run >/dev/null 2>"$T/err"; RC=$?
eq  "named, failed read: exit 1" 1 "$RC"
has "named, failed read: names the failed read" "$(cat "$T/err")" "fresh authority read failed"
eq  "named, failed read: nothing written or launched" "" "$(grep -E '^niwa dispatch|record write|request create' "$ST/calls.log")"
eq  "named, failed read: recorded as a failed lookup" failed "$(jq -r .grant_check.lookup "$ST/recorded.json")"
# A named grant the read holds: launched with it, after exactly one read.
reset "$(jq -c '.grant = ["merge-pr"]' <<<"$INPUT_DELIVER")"
export NIWA_HELP=grant
run >/dev/null 2>&1; RC=$?
eq  "named, held: exit 0" 0 "$RC"
has "named, held: --grant merge-pr" "$(grep '^niwa dispatch' "$ST/calls.log")" "[--grant] [merge-pr]"
eq  "named, held: one niwa authority check" 1 "$(auth_calls)"
# No authority, absent or empty: no read at all.
for g in absent empty; do
    if [ "$g" = absent ]; then reset "$INPUT_DELIVER"; else reset "$(jq -c '.grant = []' <<<"$INPUT_DELIVER")"; fi
    export NIWA_HELP=grant
    run >/dev/null 2>&1; RC=$?
    eq  "no grant ($g): exit 0" 0 "$RC"
    eq  "no grant ($g): no niwa authority check" 0 "$(auth_calls)"
    eq  "no grant ($g): nothing recorded" no "$( [ -f "$ST/refresh.log" ] && echo yes || echo no)"
done
fi

if section "deliver" "the worker's grant: refused and wider grants"; then
# `own` is for a successor only, and a grant names known authorities once
# each: anything else is refused with nothing written or launched.
for bad_grant in '"own"' '["merge"]' '["merge-pr","merge-pr"]' '"merge-pr"'; do
    reset "$(jq -c --argjson g "$bad_grant" '.grant = $g' <<<"$INPUT_DELIVER")"
    export NIWA_HELP=grant
    run >/dev/null 2>"$T/err"; RC=$?
    eq  "refused grant $bad_grant: exit 1" 1 "$RC"
    eq  "refused grant $bad_grant: nothing written or launched" "" "$(grep -E '^niwa dispatch|record write|request create' "$ST/calls.log")"
done

# A grant wider than the coordinator's own: niwa refuses it, and the refusal is
# reported, never retried.
reset "$(jq -c '.grant = ["merge-pr", "close-issue"]' <<<"$INPUT_DELIVER")"
export NIWA_HELP=grant NIWA_MODE=refuse-wider
run >/dev/null 2>"$T/err"; RC=$?
eq  "wider: exit 11" 11 "$RC"
eq  "wider: one launch, no retry" 1 "$(grep -c '^niwa dispatch' "$ST/calls.log")"
has "wider: niwa's refusal is passed on" "$(cat "$T/err")" "is wider than the dispatcher's grant:"
has "wider: reported as niwa's refusal" "$(cat "$T/err")" "report the refusal"
eq  "wider: row dispatch-failed" dispatch-failed "$(row dispatch_status)"
has "wider: the request is abandoned" "$(calls)" "koto request abandon-request req_1"
# Any other failure stays exit 4.
reset "$(jq -c '.grant = ["merge-pr"]' <<<"$INPUT_DELIVER")"
export NIWA_HELP=grant NIWA_MODE=fail
run >/dev/null 2>&1; RC=$?
eq  "grant, other failure: exit 4" 4 "$RC"
fi

# --- the worker's launch flags ------------------------------------------------------------

if section "deliver" "the worker's launch flags"; then
#
# The input's launch field reaches niwa dispatch as exactly the flags it names,
# each value one argument, and only the flags niwa's help lists.
LAUNCH_ALL='{"model": "opus", "permission_mode": "bypassPermissions", "accept_session_messages": true}'
reset "$(jq -c --argjson l "$LAUNCH_ALL" '.launch = $l' <<<"$INPUT_DELIVER")"
export NIWA_HELP=launch
OUT=$(run 2>"$T/err"); RC=$?
eq  "launch: exit 0" "0 session=$NIWA_NAME" "$RC $OUT"
LAUNCHED=$(grep '^niwa dispatch' "$ST/calls.log")
has "launch: --model opus" "$LAUNCHED" "[--model] [opus]"
has "launch: --permission-mode bypassPermissions" "$LAUNCHED" "[--permission-mode] [bypassPermissions]"
has "launch: --accept-session-messages" "$LAUNCHED" "[--accept-session-messages]"
eq  "launch: one of each" "1 1 1" "$(grep -o -e '\[--model\]' <<<"$LAUNCHED" | wc -l | tr -d ' ') $(grep -o -e '\[--permission-mode\]' <<<"$LAUNCHED" | wc -l | tr -d ' ') $(grep -o -e '\[--accept-session-messages' <<<"$LAUNCHED" | wc -l | tr -d ' ')"
eq  "launch: nothing dropped" "" "$(grep 'launch:' "$T/err")"
reset "$(jq -c '.launch = {"accept_session_messages": false, "model": "balanced"}' <<<"$INPUT_DELIVER")"
export NIWA_HELP=launch
run >/dev/null 2>&1
LAUNCHED=$(grep '^niwa dispatch' "$ST/calls.log")
has "launch: false is --accept-session-messages=false" "$LAUNCHED" "[--accept-session-messages=false]"
has "launch: a category goes on as given" "$LAUNCHED" "[--model] [balanced]"
lacks "launch: a key not given adds no flag" "$LAUNCHED" "[--permission-mode]"

# None given: the launch is exactly what it was, whatever niwa takes.
for help in launch lineage; do
    reset "$INPUT_DELIVER"
    export NIWA_HELP=$help
    run >/dev/null 2>"$T/err"
    LAUNCHED=$(grep '^niwa dispatch' "$ST/calls.log")
    case "$LAUNCHED" in
        *" [--name] [plugin-api] [--detach] [--brief] [$BRIEF_FILE] [--skill] [shirabe:deliver]") ok "launch absent ($help): the launch ends as before" ;;
        *) bad "launch absent ($help): the launch ends as before" "$LAUNCHED" ;;
    esac
    eq  "launch absent ($help): nothing said" "" "$(grep 'launch:' "$T/err")"
done

# A niwa whose help doesn't list a flag gets no such flag, and a stderr line
# names each one dropped; a flag named only in prose isn't listed.
for help in lineage old fail prose; do
    reset "$(jq -c --argjson l "$LAUNCH_ALL" '.launch = $l' <<<"$INPUT_DELIVER")"
    export NIWA_HELP=$help
    run >/dev/null 2>"$T/err"; RC=$?
    eq  "launch, niwa without the flags ($help): exit 0" 0 "$RC"
    LAUNCHED=$(grep '^niwa dispatch' "$ST/calls.log")
    lacks "launch, niwa without the flags ($help): no --model" "$LAUNCHED" "[--model]"
    lacks "launch, niwa without the flags ($help): no --permission-mode" "$LAUNCHED" "[--permission-mode]"
    lacks "launch, niwa without the flags ($help): no --accept-session-messages" "$LAUNCHED" "[--accept-session-messages"
    for f in --model --permission-mode --accept-session-messages; do
        has "launch, niwa without the flags ($help): says $f is dropped" "$(cat "$T/err")" "takes no $f"
    done
done

# A value outside the fixed sets, one with a space or a leading dash, or a key
# that isn't one of the three: refused before anything is written or launched.
for l in '{"model": "opus --permission-mode bypassPermissions"}' '{"model": "--dangerously-skip-permissions"}' \
         '{"permission_mode": "yolo"}' '{"accept_session_messages": "yes"}' '{"agent": "coder"}' '{}'; do
    reset "$(jq -c --argjson l "$l" '.launch = $l' <<<"$INPUT_DELIVER")"
    export NIWA_HELP=launch
    run >/dev/null 2>"$T/err"; RC=$?
    eq  "launch refused $l: exit 1" 1 "$RC"
    eq  "launch refused $l: nothing written or launched" "" "$(grep -E '^niwa dispatch|record write|request create' "$ST/calls.log")"
    has "launch refused $l: says why" "$(cat "$T/err")" "launch: "
done
fi

if section "deliver" "the worker's launch profile"; then
#
# The launch's profile reaches niwa dispatch as --profile <name>, one flag and
# its name as its own argument, when niwa's help lists --profile.
reset "$(jq -c '.launch = {"profile": "lean-worker"}' <<<"$INPUT_DELIVER")"
export NIWA_HELP=profile
OUT=$(run 2>"$T/err"); RC=$?
eq  "launch profile: exit 0" "0 session=$NIWA_NAME" "$RC $OUT"
LAUNCHED=$(grep '^niwa dispatch' "$ST/calls.log")
has "launch profile: dispatch-worker.sh passes it as --profile <name>" "$LAUNCHED" "[--profile] [lean-worker]"
eq  "launch profile: one --profile" 1 "$(grep -o -e '\[--profile\]' <<<"$LAUNCHED" | wc -l | tr -d ' ')"
lacks "launch profile: no --no-profile" "$LAUNCHED" "[--no-profile]"
eq  "launch profile: nothing dropped but the purpose" "" "$(grep 'takes no' "$T/err" | grep -v 'takes no --purpose')"

# With the other keys, each is judged on its own help line.
reset "$(jq -c '.launch = {"model": "opus", "permission_mode": "bypassPermissions", "profile": "lean-worker"}' <<<"$INPUT_DELIVER")"
export NIWA_HELP=profile
run >/dev/null 2>"$T/err"; RC=$?
eq  "launch profile with other keys: exit 0" 0 "$RC"
LAUNCHED=$(grep '^niwa dispatch' "$ST/calls.log")
has "launch profile with other keys: --profile <name> goes on" "$LAUNCHED" "[--profile] [lean-worker]"
lacks "launch profile with other keys: no --model" "$LAUNCHED" "[--model]"
lacks "launch profile with other keys: no --permission-mode" "$LAUNCHED" "[--permission-mode]"
has "launch profile with other keys: says --model is dropped" "$(cat "$T/err")" "takes no --model"
has "launch profile with other keys: says --permission-mode is dropped" "$(cat "$T/err")" "takes no --permission-mode"

# A niwa whose help doesn't list --profile itself gets none, and a stderr line
# says so; --no-profile, and --profile named in its text, don't count.
for help in lineage old noprofile; do
    reset "$(jq -c '.launch = {"profile": "lean-worker"}' <<<"$INPUT_DELIVER")"
    export NIWA_HELP=$help
    run >/dev/null 2>"$T/err"; RC=$?
    eq  "launch profile, niwa without --profile ($help): exit 0" 0 "$RC"
    LAUNCHED=$(grep '^niwa dispatch' "$ST/calls.log")
    lacks "launch profile, niwa without --profile ($help): no --profile" "$LAUNCHED" "[--profile]"
    has "launch profile, niwa without --profile ($help): says --profile <name> is dropped" "$(cat "$T/err")" "takes no --profile"
done

# No profile given: the launch is what it is on this help with no profile,
# even on a niwa that takes --profile.
reset "$INPUT_DELIVER"
export NIWA_HELP=profile
run >/dev/null 2>"$T/err"
LAUNCHED=$(grep '^niwa dispatch' "$ST/calls.log")
case "$LAUNCHED" in
    *" [--name] [plugin-api] [--detach] [--brief] [$BRIEF_FILE] [--skill] [shirabe:deliver] [--parent-from] [$W/inst]") ok "launch profile absent: the launch ends as before" ;;
    *) bad "launch profile absent: the launch ends as before" "$LAUNCHED" ;;
esac
lacks "launch profile absent: no --profile" "$LAUNCHED" "[--profile]"

# A name outside niwa's profile-name grammar, or a value that isn't a string:
# refused before anything is written or launched. The lane cases under "a
# coordinator's profile and prompt" cover -x, the empty name, a number and a
# trailing newline; these are the ones they don't.
for l in '{"profile": "Lean"}' '{"profile": "--no-profile"}' '{"profile": "lean worker"}' '{"profile": "lean\nworker"}'; do
    reset "$(jq -c --argjson l "$l" '.launch = $l' <<<"$INPUT_DELIVER")"
    export NIWA_HELP=profile
    run >/dev/null 2>"$T/err"; RC=$?
    eq  "launch profile refused $l: exit 1" 1 "$RC"
    eq  "launch profile refused $l: nothing written or launched" "" "$(grep -E '^niwa dispatch|record write|request create' "$ST/calls.log")"
    has "launch profile refused $l: says why" "$(cat "$T/err")" "launch: profile must be"
done
fi

if section "scope" "the leg path: a leftover request under the topic"; then
reset "$INPUT_SCOPE"
printf '{"requests":[{"request_id":"req_left","coordinator_of_record":"coordinate-plugin-api","request_state":"open"},{"request_id":"req_other","coordinator_of_record":"coordinate-other","request_state":"open"}]}\n' >"$ST/open_requests.json"
run >/dev/null 2>&1
LOG=$(calls)
has "leg: a leftover request under the topic is abandoned first" "$LOG" "koto request abandon-request req_left"
lacks "leg: another topic's request is left alone" "$LOG" "abandon-request req_other"
fi

if section "execute" "the leg path: /execute's templates and plan slug"; then
reset "$(printf '%s' "$INPUT_DELIVER" | jq -c '.entry_point = "execute" | .entry_args = ["docs/plans/PLAN-plugin-api.md"]')"
run >/dev/null 2>&1
has "leg: execute admits both templates and pins the plan slug" "$(calls)" '"template":["execute.md","execute-coordinated.md"],"inputs":{"PLAN_SLUG":"plugin-api"}'
# A request opened and never named on the invocation leaves the coordinator
# waiting on a leg /execute was never told to answer.
has "leg: execute's prompt carries --koto-leg" "$(cat "$ST/prompt")" "--koto-leg=req_1:execute"
has "leg: execute's brief carries --koto-leg" "$(cat "$W/.niwa/dispatch-briefs/plugin-api.md")" "--koto-leg=req_1:execute"
fi

if section "scope" "the leg path: a failed create"; then
reset "$INPUT_SCOPE"
export KOTO_CREATE_FAIL=1
run >/dev/null 2>&1; RC=$?
eq  "leg: a failed create is exit 2" 2 "$RC"
eq  "leg: a failed create writes and launches nothing" "" "$(grep -E '^niwa dispatch|record write' "$ST/calls.log")"
fi

# --- the message path ----------------------------------------------------------------------------

if section "work-on" "the message path: /work-on"; then
# /work-on answers its leg for an issue, pinning nothing.
reset "$(printf '%s' "$INPUT_DELIVER" | jq -c '.entry_point = "work-on" | .entry_args = ["123"]')"
run >/dev/null 2>&1
has "work-on: an issue gets a leg that pins nothing" "$(calls)" '"name":"work-on","role":"work-on","template":"work-on.md","inputs":{}'
eq  "work-on: return path in the record's form" "leg req_1:work-on" "$(row return_path)"

# Given a PLAN path it never reaches its leg, so none is opened.
reset "$(printf '%s' "$INPUT_DELIVER" | jq -c '.entry_point = "work-on" | .entry_args = ["docs/plans/PLAN-plugin-api.md"]')"
run >/dev/null 2>&1
lacks "work-on: a PLAN path opens no request" "$(calls)" "koto request create"
eq  "work-on: a PLAN path reports by message" message "$(row return_path)"
lacks "work-on: a PLAN path's invocation carries no leg" "$(cat "$ST/prompt")" "--koto-leg"
fi

if section "" "the leg path: the skill-session.md skills"; then
# /explore, /decision and /release answer their legs at their close
# (shirabe#2680): each opens a leg on the shared template and pins nothing.
has "explore: entry-points.tsv names its leg" "$(grep '^explore	' "$DW/skills/coordinate/references/entry-points.tsv")" "explore	explore	skill-session.md"
reset "$(printf '%s' "$INPUT_DELIVER" | jq -c '.entry_point = "explore" | .entry_args = ["plugin-api"]')"
run >/dev/null 2>&1
has "explore: a leg on skill-session.md that pins nothing" "$(calls)" '"name":"explore","role":"explore","template":"skill-session.md","inputs":{}'
eq  "explore: return path in the record's form" "leg req_1:explore" "$(row return_path)"
has "explore: the invocation carries the leg" "$(cat "$ST/prompt")" "--koto-leg=req_1:explore"
reset "$(printf '%s' "$INPUT_DELIVER" | jq -c '.entry_point = "decision" | .entry_args = ["queue-choice"] | .run_mode = "--auto"')"
run >/dev/null 2>&1
has "decision: a leg on skill-session.md" "$(calls)" '"name":"decision","role":"decision","template":"skill-session.md","inputs":{}'
eq  "decision: return path" "leg req_1:decision" "$(row return_path)"
has "decision: the invocation carries the leg" "$(cat "$ST/prompt")" "--koto-leg=req_1:decision"
reset "$(printf '%s' "$INPUT_DELIVER" | jq -c '.entry_point = "release" | .entry_args = ["v0.25.0"] | .run_mode = ""')"
run >/dev/null 2>&1
has "release: a leg on skill-session.md" "$(calls)" '"name":"release","role":"release","template":"skill-session.md","inputs":{}'
eq  "release: return path" "leg req_1:release" "$(row return_path)"
has "release: the invocation carries the leg" "$(cat "$ST/prompt")" "--koto-leg=req_1:release"
fi

if section "" "the message path: entry points with no leg"; then
# So does a charter (shirabe#1290), and its brief names the run that rendered
# it as the one Reporting resolves, with no link step: koto records the
# dispatcher when the worker's session opens.
reset "$(printf '%s' "$INPUT_DELIVER" | jq -c '.entry_point = "charter" | .entry_args = ["plugin-api"] | .run_mode = "--auto"')"
OUT=$(run 2>/dev/null); RC=$?
eq  "charter: dispatched" "0 session=$NIWA_NAME" "$RC $OUT"
lacks "charter: no request opened" "$(calls)" "koto request create"
eq  "charter: return path" message "$(row return_path)"
eq  "charter: one launch" 1 "$(grep -c '^niwa dispatch' "$ST/calls.log")"
lacks "charter: the invocation carries no leg" "$(cat "$ST/prompt")" "--koto-leg"
has "charter: the prompt runs charter" "$(cat "$ST/prompt")" "/shirabe:charter plugin-api --auto"
has "charter: the brief resolves the run that rendered it" "$(cat "$W/.niwa/dispatch-briefs/plugin-api.md")" 'resolve-coordinator.sh" coord`'
lacks "charter: the brief shows no link step" "$(cat "$W/.niwa/dispatch-briefs/plugin-api.md")" "link-dispatcher.sh"
lacks "charter: the brief has no dispatcher_session line" "$(cat "$W/.niwa/dispatch-briefs/plugin-api.md")" "dispatcher_session:"
fi

# --- a resumed dispatching row -------------------------------------------------------------------

if section "deliver" "the worker's launch purpose"; then
#
# Every worker launch asks for a purpose: --purpose delivery, one flag and its
# value as its own argument, when niwa's help lists --purpose, whatever else
# the input's launch gives or leaves out.
for l in none '{"model": "opus"}' '{"purpose": "delivery"}'; do
    if [ "$l" = none ]; then reset "$INPUT_DELIVER"; else reset "$(jq -c --argjson l "$l" '.launch = $l' <<<"$INPUT_DELIVER")"; fi
    export NIWA_HELP=purpose
    OUT=$(run 2>"$T/err"); RC=$?
    eq  "purpose ($l): exit 0" "0 session=$NIWA_NAME" "$RC $OUT"
    LAUNCHED=$(grep '^niwa dispatch' "$ST/calls.log")
    has "purpose ($l): the worker launch carries --purpose delivery" "$LAUNCHED" "[--purpose] [delivery]"
    eq  "purpose ($l): one --purpose" 1 "$(grep -o -e '\[--purpose\]' <<<"$LAUNCHED" | wc -l | tr -d ' ')"
    eq  "purpose ($l): nothing said about it" "" "$(grep -- '--purpose' "$T/err")"
done

# launch.purpose evaluation is passed instead of the default.
reset "$(jq -c '.launch = {"purpose": "evaluation"}' <<<"$INPUT_DELIVER")"
export NIWA_HELP=purpose
OUT=$(run 2>"$T/err"); RC=$?
eq  "purpose evaluation: exit 0" "0 session=$NIWA_NAME" "$RC $OUT"
LAUNCHED=$(grep '^niwa dispatch' "$ST/calls.log")
has "purpose evaluation: the launch carries --purpose evaluation" "$LAUNCHED" "[--purpose] [evaluation]"
lacks "purpose evaluation: ... and not delivery" "$LAUNCHED" "[--purpose] [delivery]"
eq  "purpose evaluation: one --purpose" 1 "$(grep -o -e '\[--purpose\]' <<<"$LAUNCHED" | wc -l | tr -d ' ')"

# A niwa whose help doesn't list --purpose itself gets none, and one stderr
# line names it; --purpose named only in another flag's text doesn't count.
for help in lineage old fail launch purposeprose; do
    for l in none '{"purpose": "evaluation"}'; do
        if [ "$l" = none ]; then reset "$INPUT_DELIVER"; else reset "$(jq -c --argjson l "$l" '.launch = $l' <<<"$INPUT_DELIVER")"; fi
        export NIWA_HELP=$help
        OUT=$(run 2>"$T/err"); RC=$?
        eq  "purpose, niwa without it ($help, $l): exit 0" "0 session=$NIWA_NAME" "$RC $OUT"
        lacks "purpose, niwa without it ($help, $l): no --purpose" "$(grep '^niwa dispatch' "$ST/calls.log")" "[--purpose]"
        eq  "purpose, niwa without it ($help, $l): one stderr line names it" 1 "$(grep -c 'takes no --purpose, so the worker is launched without it' "$T/err")"
    done
done

# A purpose outside delivery and evaluation: refused before anything is
# written or launched.
for l in '{"purpose": "eval"}' '{"purpose": "Delivery"}' '{"purpose": ""}' '{"purpose": "delivery --model opus"}' '{"purpose": 1}'; do
    reset "$(jq -c --argjson l "$l" '.launch = $l' <<<"$INPUT_DELIVER")"
    export NIWA_HELP=purpose
    run >/dev/null 2>"$T/err"; RC=$?
    eq  "purpose refused $l: exit 1" 1 "$RC"
    eq  "purpose refused $l: nothing written or launched" "" "$(grep -E '^niwa dispatch|record write|request create' "$ST/calls.log")"
    has "purpose refused $l: says why" "$(cat "$T/err")" "launch: purpose must be delivery or evaluation"
done
fi

if section "deliver" "a resumed dispatching row, launched"; then
reset "$INPUT_DELIVER"
printf '%s' '{"dispatch_status":"dispatching","return_path":"message","worker":"plugin-api","repo":"acme/widgets","mode":"--auto --no-merge"}' >"$ST/rows/plugin-api.json"
printf '[{"name":"x","path":"/p","session_name":"plugin_api-1a2b3c4d"}]\n' >"$ST/sessions.json"
OUT=$(run 2>/dev/null); RC=$?
eq  "resume, launched: exit 0" 0 "$RC"
eq  "resume, launched: confirmed from the listing" "session=plugin_api-1a2b3c4d" "$OUT"
eq  "resume, launched: no launch" 0 "$(grep -c '^niwa dispatch' "$ST/calls.log")"
eq  "resume, launched: row dispatched" dispatched "$(row dispatch_status)"
fi

# leg_view <request> <disposition> <bound child as JSON>: what koto answers for
# a request whose one leg is scope.
leg_view() {
    jq -nc --arg r "$1" --arg d "$2" --argjson c "$3" \
        '{request_id: $r, request_state: "open", legs: {scope: {name: "scope", disposition: $d, bound_child: $c}}}' >"$ST/request_get.json"
}
if section "scope" "a resumed dispatching row, not launched"; then
reset "$INPUT_SCOPE"
printf '%s' '{"dispatch_status":"dispatching","return_path":"leg req_9:scope","worker":"plugin-api","repo":"acme/widgets","mode":"--auto --intent=continue"}' >"$ST/rows/plugin-api.json"
leg_view req_9 open null
OUT=$(run 2>/dev/null); RC=$?
eq  "resume, not launched: exit 0" 0 "$RC"
eq  "resume, not launched: one launch" 1 "$(grep -c '^niwa dispatch' "$ST/calls.log")"
lacks "resume, not launched: reuses the recorded request" "$(calls)" "koto request create"
has "resume, not launched: prompt uses the recorded leg" "$(cat "$ST/prompt")" "--koto-leg=req_9:scope"

# No worker is listed, but its leg was bound or resolved: one started, so the
# row is settled and nothing is launched, then or on the next run.
GONE='{"dispatch_status":"dispatching","return_path":"leg req_9:scope","worker":"plugin-api","repo":"acme/widgets","mode":"--auto --intent=continue"}'
for leg in 'open "scope-plugin-api"' 'resolved "scope-plugin-api"' 'resolved null'; do
    reset "$INPUT_SCOPE"
    printf '%s' "$GONE" >"$ST/rows/plugin-api.json"
    leg_view req_9 "${leg%% *}" "${leg#* }"
    eq  "resume, worker gone, leg $leg: no marker names a session" no "$([ -e "$ST/ctx/coord/dispatch_owed/plugin-api.json" ] && echo yes || echo no)"
    OUT=$(run 2>"$T/err"); RC=$?
    lacks "resume, worker gone, leg $leg: no empty session name printed" "$OUT $(cat "$T/err")" "session="
    has "resume, worker gone, leg $leg: says its result waits for the owner" "$(cat "$T/err")" "a result it promotes will wait for the owner to accept it"
    eq  "resume, worker gone, leg $leg: settled, no launch" "0 already-dispatched dispatched 0" "$RC $OUT $(row dispatch_status) $(grep -c '^niwa dispatch' "$ST/calls.log")"
    OUT=$(run 2>/dev/null); RC=$?
    eq  "resume, worker gone, leg $leg: a further run launches none" "0 already-dispatched 0" "$RC $OUT $(grep -c '^niwa dispatch' "$ST/calls.log")"
done

# An instance with no recorded session whose leg is bound: its worker started.
reset "$INPUT_SCOPE"
printf '%s' "$GONE" >"$ST/rows/plugin-api.json"
jq -nc --arg n "ws+$NIWA_NAME" '[{name: $n, path: "/p"}]' >"$ST/sessions.json"
leg_view req_9 open '"scope-plugin-api"'
OUT=$(run 2>/dev/null); RC=$?
eq  "resume, no session recorded, leg bound: settled, no launch" "0 already-dispatched dispatched 0" "$RC $OUT $(row dispatch_status) $(grep -c '^niwa dispatch' "$ST/calls.log")"

# A leg that can't say: koto fails, doesn't hold the request, answers no JSON
# or no legs, leaves out who bound the leg, the request is closed, or the leg
# was abandoned unbound.
for leg in fail missing junk empty no-bound-child closed abandoned; do
    reset "$INPUT_SCOPE"
    printf '%s' "$GONE" >"$ST/rows/plugin-api.json"
    case "$leg" in
        fail) printf 1 >"$ST/request_get.rc" ;;
        missing) printf 2 >"$ST/request_get.rc" ;;
        junk) printf 'not json' >"$ST/request_get.json" ;;
        empty) printf '{}' >"$ST/request_get.json" ;;
        no-bound-child)
            leg_view req_9 open null
            jq -c 'del(.legs.scope.bound_child)' "$ST/request_get.json" >"$ST/r" && mv "$ST/r" "$ST/request_get.json"
            ;;
        closed)
            leg_view req_9 open null
            jq -c '.request_state = "closed"' "$ST/request_get.json" >"$ST/r" && mv "$ST/r" "$ST/request_get.json"
            ;;
        abandoned) leg_view req_9 abandoned null ;;
    esac
    run >/dev/null 2>"$T/err"; RC=$?
    eq  "resume, worker gone, leg unknown ($leg): exit 6, no launch" "6 dispatching 0" "$RC $(row dispatch_status) $(grep -c '^niwa dispatch' "$ST/calls.log")"
    has "resume, worker gone, leg unknown ($leg): names the leg" "$(cat "$T/err")" "its leg req_9:scope can't be read or ended unbound"
    has "resume, worker gone, leg unknown ($leg): says to abandon the request" "$(cat "$T/err")" "abandon its request if it has one"
    rm -f "$ST/request_get.rc" "$ST/request_get.json"
done

# A listing that can't be read launches nothing, though the leg is open.
reset "$INPUT_SCOPE"
printf '%s' "$GONE" >"$ST/rows/plugin-api.json"
leg_view req_9 open null
export NIWA_LIST_FAIL=1
run >/dev/null 2>"$T/err"; RC=$?
eq  "resume, unreadable listing, leg open: exit 6, no launch" "6 dispatching 0" "$RC $(row dispatch_status) $(grep -c '^niwa dispatch' "$ST/calls.log")"
has "resume, unreadable listing, leg open: says so" "$(cat "$T/err")" "niwa list can't be read"
unset NIWA_LIST_FAIL
fi

if section "deliver" "a resumed dispatching row on the message path, its worker gone"; then
reset "$INPUT_DELIVER"
printf '%s' '{"dispatch_status":"dispatching","return_path":"message","worker":"plugin-api","repo":"acme/widgets","mode":"--auto --no-merge"}' >"$ST/rows/plugin-api.json"
run >/dev/null 2>"$T/err"; RC=$?
eq  "resume, message path, nothing listed: launched once and confirmed" "0 dispatched 1" "$RC $(row dispatch_status) $(grep -c '^niwa dispatch' "$ST/calls.log")"
# With a half-made or half-removed instance listed it isn't.
reset "$INPUT_DELIVER"
printf '%s' '{"dispatch_status":"dispatching","return_path":"message","worker":"plugin-api","repo":"acme/widgets","mode":"--auto --no-merge"}' >"$ST/rows/plugin-api.json"
for st in half-made half-removed; do
    jq -nc --arg n "ws+$NIWA_NAME" --arg s "$st" '[{name: $n, path: ("/ws/" + $n), state: $s}]' >"$ST/sessions.json"
    run >/dev/null 2>"$T/err"; RC=$?
    eq  "resume, message path, only $st: exit 6, no launch" "6 dispatching 0" "$RC $(row dispatch_status) $(grep -c '^niwa dispatch' "$ST/calls.log")"
    has "resume, message path, only $st: names it" "$(cat "$T/err")" "ws+$NIWA_NAME ($st, /ws/ws+$NIWA_NAME)"
    has "resume, message path, only $st: says what to do" "$(cat "$T/err")" "if nothing has changed, look for a session, branch or pull request of plugin-api"
done
fi

# --- failures --------------------------------------------------------------------------------------

if section "scope" "failures: a failed launch"; then
reset "$INPUT_SCOPE"
export NIWA_MODE=fail
run >/dev/null 2>&1; RC=$?
eq  "failed launch: exit 4" 4 "$RC"
eq  "failed launch: row dispatch-failed" dispatch-failed "$(row dispatch_status)"
has "failed launch: request abandoned" "$(calls)" "koto request abandon-request req_1"
fi

if section "deliver" "failures: a session that appeared, an unreadable listing, the deadline"; then
reset "$INPUT_DELIVER"
export NIWA_MODE=fail-but-launched
OUT=$(run 2>/dev/null); RC=$?
eq  "failed exit, session appeared: exit 0" 0 "$RC"
eq  "failed exit, session appeared: confirmed" dispatched "$(row dispatch_status)"

reset "$INPUT_DELIVER"
printf '%s' '{"dispatch_status":"dispatching","return_path":"message","worker":"plugin-api","repo":"acme/widgets","mode":"--auto --no-merge"}' >"$ST/rows/plugin-api.json"
export NIWA_LIST_FAIL=1
run >/dev/null 2>&1; RC=$?
eq  "unreadable listing on resume: exit 6" 6 "$RC"
eq  "unreadable listing on resume: stays dispatching" dispatching "$(row dispatch_status)"
eq  "unreadable listing on resume: no launch" 0 "$(grep -c '^niwa dispatch' "$ST/calls.log")"

reset "$INPUT_DELIVER"
export NIWA_MODE=hang DISPATCH_DEADLINE_SECS=1
START=$(date +%s)
run >/dev/null 2>&1; RC=$?
ELAPSED=$(( $(date +%s) - START ))
eq  "deadline: a hung launch fails as exit 4" 4 "$RC"
if [ "$ELAPSED" -lt 15 ]; then ok "deadline: returns promptly"; else bad "deadline: returns promptly" "${ELAPSED}s"; fi
fi

# left_row <state> [session name]: a listing row as niwa writes one for an
# instance whose setup or removal didn't finish: no session name, and `state`.
left_row() {
    jq -nc --arg n "ws+${2:-$NIWA_NAME}" --arg s "$1" \
        '{name: $n, path: ("/ws/" + $n), ephemeral: false, accepts_session_messages: false, state: $s}'
}
# worker_row: the row of a worker that started, under NIWA_NAME.
worker_row() { jq -nc --arg n "$NIWA_NAME" '{name: ("ws+" + $n), path: "/p", session_name: $n}'; }
# bare_row: the row of an instance niwa finished whose session it never
# recorded: no state, no session name and no dispatch id.
bare_row() { left_row "" | jq -c 'del(.state)'; }
if section "scope" "failures: a launch stopped before its worker started"; then
# The deadline stops niwa while it sets the instance up: the instance stays
# listed as half-made, with no session name, and no worker exists.
reset "$INPUT_SCOPE"
left_row half-made | jq -sc . >"$ST/left.json"
export NIWA_MODE=hang-left DISPATCH_DEADLINE_SECS=1
OUT=$(run 2>"$T/err"); RC=$?
ERR=$(cat "$T/err")
eq  "deadline, half-made row: exit 4" 4 "$RC"
eq  "deadline, half-made row: no session printed" "" "$OUT"
eq  "deadline, half-made row: row dispatch-failed" dispatch-failed "$(row dispatch_status)"
has "deadline, half-made row: request abandoned" "$(calls)" "koto request abandon-request req_1"
has "deadline, half-made row: names the instance left behind" "$ERR" "ws+$NIWA_NAME (half-made, /ws/ws+$NIWA_NAME)"
has "deadline, half-made row: says the deadline stopped it" "$ERR" "stopped at its 1 s deadline (DISPATCH_DEADLINE_SECS)"
has "deadline, half-made row: says to leave it" "$ERR" "Leave it where it is: it doesn't block a new topic"
lacks "deadline, half-made row: never written dispatched" "$(calls)" "record write plugin-api dispatched"

# The unit goes out again under a new topic with nothing repaired by hand,
# the leftover still listed.
printf '%s' "$INPUT_SCOPE" >"$ST/ctx/brief_input.json"
jq -c '.topic = "plugin-api-2"' "$ST/ctx/brief_input.json" >"$ST/in.tmp" && mv "$ST/in.tmp" "$ST/ctx/brief_input.json"
printf 'plugin-api-2' >"$ST/ctx/dispatch_topic"
sealed plugin-api-2
export NIWA_MODE=ok NIWA_NAME=plugin_api_2-""1a2b3c4d
unset DISPATCH_DEADLINE_SECS
OUT=$(run 2>"$T/err"); RC=$?
eq  "after a half-made launch: the unit is dispatched under a new topic" "0 session=plugin_api_2-""1a2b3c4d" "$RC $OUT"

# niwa failing by itself says nothing of a deadline; a half-removed instance
# is no worker either.
for st in half-made half-removed; do
    reset "$INPUT_SCOPE"
    left_row "$st" | jq -sc . >"$ST/left.json"
    export NIWA_MODE=fail-left
    run >/dev/null 2>"$T/err"; RC=$?
    eq  "failed launch, $st row: exit 4, row dispatch-failed" "4 dispatch-failed" "$RC $(row dispatch_status)"
    has "failed launch, $st row: request abandoned" "$(calls)" "koto request abandon-request req_1"
    has "failed launch, $st row: names it" "$(cat "$T/err")" "ws+$NIWA_NAME ($st, /ws/ws+$NIWA_NAME)"
    lacks "failed launch, $st row: no deadline named" "$(cat "$T/err")" "DISPATCH_DEADLINE_SECS"
done

# A failed or stopped launch with no worker listed, whose leg was bound or
# resolved: a worker ran, so the row is settled as a re-run settles it.
# One nobody bound leaves the launch failed, a half-made instance or not.
for leg in 'open "scope-plugin-api"' 'resolved null'; do
    for mode in fail-left hang-left; do
        for st in nothing half-made; do
            reset "$INPUT_SCOPE"
            printf '[]' >"$ST/left.json"
            [ "$st" = nothing ] || left_row "$st" | jq -sc . >"$ST/left.json"
            leg_view req_1 "${leg%% *}" "${leg#* }"
            export NIWA_MODE=$mode DISPATCH_DEADLINE_SECS=1
            OUT=$(run 2>/dev/null); RC=$?
            eq  "$mode, $st listed, leg $leg: settled, launched once" "0 already-dispatched dispatched 1" "$RC $OUT $(row dispatch_status) $(grep -c '^niwa dispatch' "$ST/calls.log")"
            lacks "$mode, $st listed, leg $leg: the request stays open" "$(calls)" "abandon-request"
        done
    done
done
reset "$INPUT_SCOPE"
left_row half-made | jq -sc . >"$ST/left.json"
leg_view req_1 open null
export NIWA_MODE=fail-left
run >/dev/null 2>&1; RC=$?
eq  "fail-left, half-made listed, leg open and unbound: exit 4, dispatch-failed" "4 dispatch-failed" "$RC $(row dispatch_status)"
has "fail-left, half-made listed, leg open and unbound: request abandoned" "$(calls)" "koto request abandon-request req_1"

# A stopped launch that left nothing listed still names the deadline.
reset "$INPUT_SCOPE"
export NIWA_MODE=hang DISPATCH_DEADLINE_SECS=1
run >/dev/null 2>"$T/err"; RC=$?
eq  "deadline, nothing listed: exit 4, row dispatch-failed" "4 dispatch-failed" "$RC $(row dispatch_status)"
has "deadline, nothing listed: says the deadline stopped it" "$(cat "$T/err")" "stopped at its 1 s deadline (DISPATCH_DEADLINE_SECS)"

# A worker that did start is confirmed though it is first listed after the
# deadline, with a half-made instance beside it or without.
reset "$INPUT_SCOPE"
worker_row | jq -sc . >"$ST/left.json"
export NIWA_MODE=hang-left DISPATCH_DEADLINE_SECS=1
OUT=$(run 2>/dev/null); RC=$?
eq  "deadline, a real worker listed after it: confirmed" "0 session=$NIWA_NAME" "$RC $OUT"
eq  "deadline, a real worker listed after it: row dispatched" dispatched "$(row dispatch_status)"
lacks "deadline, a real worker listed after it: its request stays open" "$(calls)" "abandon-request"
eq  "deadline, a real worker listed after it: launched once" 1 "$(grep -c '^niwa dispatch' "$ST/calls.log")"
run >/dev/null 2>&1
eq  "deadline, a real worker listed after it: a re-run launches no second" 1 "$(grep -c '^niwa dispatch' "$ST/calls.log")"
reset "$INPUT_SCOPE"
{ left_row half-made plugin_api-""0000abcd; worker_row; } | jq -sc . >"$ST/left.json"
export NIWA_MODE=hang-left DISPATCH_DEADLINE_SECS=1
OUT=$(run 2>/dev/null); RC=$?
eq  "deadline, a real worker beside a half-made row: confirmed" "0 session=$NIWA_NAME" "$RC $OUT"
eq  "deadline, a real worker beside a half-made row: launched once" 1 "$(grep -c '^niwa dispatch' "$ST/calls.log")"

# An instance niwa is still making has neither failed nor started.
reset "$INPUT_SCOPE"
left_row being-made | jq -sc . >"$ST/left.json"
export NIWA_MODE=hang-left DISPATCH_DEADLINE_SECS=1
run >/dev/null 2>"$T/err"; RC=$?
eq  "deadline, an instance still being made: exit 6, stays dispatching" "6 dispatching" "$RC $(row dispatch_status)"
has "deadline, an instance still being made: says so" "$(cat "$T/err")" "niwa is still making an instance"

# A listing that can't be read after the deadline stays unknown.
reset "$INPUT_SCOPE"
printf 'not json' >"$ST/left.json"
export NIWA_MODE=hang-left DISPATCH_DEADLINE_SECS=1
run >/dev/null 2>"$T/err"; RC=$?
eq  "deadline, unreadable listing: exit 6, stays dispatching" "6 dispatching" "$RC $(row dispatch_status)"
lacks "deadline, unreadable listing: the request stays open" "$(calls)" "abandon-request"

# A resumed dispatching row launches nothing beside a half-made or
# half-removed instance, though its leg is open: the first may be a create
# whose lock niwa can't check, the second a live worker's instance whose
# removal is backing out. A bound leg settles it, and once the instance is
# gone it launches. With one still being made nothing is launched, resumed or
# new.
HELD='{"dispatch_status":"dispatching","return_path":"leg req_9:scope","worker":"plugin-api","repo":"acme/widgets","mode":"--auto --intent=continue"}'
reset "$INPUT_SCOPE"
printf '%s' "$HELD" >"$ST/rows/plugin-api.json"
left_row half-made plugin_api-""0000abcd | jq -sc . >"$ST/sessions.json"
leg_view req_9 open null
OUT=$(run 2>"$T/err"); RC=$?
eq  "resume, a half-made row: exit 6, no launch" "6 dispatching 0" "$RC$OUT $(row dispatch_status) $(grep -c '^niwa dispatch' "$ST/calls.log")"
has "resume, a half-made row: names it" "$(cat "$T/err")" "ws+plugin_api-""0000abcd (half-made, "
has "resume, a half-made row: says how to settle it by hand" "$(cat "$T/err")" "record the row dispatch-failed (state-holding.sh --row-file)"
printf '[]\n' >"$ST/sessions.json"
OUT=$(run 2>/dev/null); RC=$?
eq  "resume, a half-made row, then gone: launched once and confirmed" "0 session=$NIWA_NAME 1" "$RC $OUT $(grep -c '^niwa dispatch' "$ST/calls.log")"
for named in no yes; do
    reset "$INPUT_SCOPE"
    printf '%s' "$HELD" >"$ST/rows/plugin-api.json"
    if [ "$named" = yes ]; then
        worker_row | jq -sc 'map(.state = "half-removed")' >"$ST/sessions.json"
    else
        left_row half-removed | jq -sc . >"$ST/sessions.json"
    fi
    leg_view req_9 open null
    OUT=$(run 2>"$T/err"); RC=$?
    eq  "resume, a half-removed row (session name: $named): exit 6, no launch" "6 dispatching 0" "$RC$OUT $(row dispatch_status) $(grep -c '^niwa dispatch' "$ST/calls.log")"
    has "resume, a half-removed row (session name: $named): names it" "$(cat "$T/err")" "ws+$NIWA_NAME (half-removed, "
    leg_view req_9 open '"scope-plugin-api"'
    OUT=$(run 2>/dev/null); RC=$?
    eq  "resume, a half-removed row (session name: $named), leg bound: settled, no launch" "0 already-dispatched dispatched 0" "$RC $OUT $(row dispatch_status) $(grep -c '^niwa dispatch' "$ST/calls.log")"
done
reset "$INPUT_SCOPE"
printf '%s' "$HELD" >"$ST/rows/plugin-api.json"
left_row being-made | jq -sc . >"$ST/sessions.json"
run >/dev/null 2>&1; RC=$?
eq  "resume, an instance still being made: exit 6, no launch" "6 0" "$RC $(grep -c '^niwa dispatch' "$ST/calls.log")"
reset "$INPUT_SCOPE"
left_row being-made | jq -sc . >"$ST/sessions.json"
run >/dev/null 2>&1; RC=$?
eq  "a new dispatch, an instance still being made: exit 5, no launch" "5 0" "$RC $(grep -c '^niwa dispatch' "$ST/calls.log")"
run >/dev/null 2>"$T/err"
has "a new dispatch, an instance still being made: says to run it again" "$(cat "$T/err")" "run this again once it's done"

# niwa stopped after it finished the instance and before it recorded a
# session: nobody can tell whether the worker started, so the row stays
# dispatching, launched once, until the instance is gone from the listing.
for mode in hang-left fail-left; do
    reset "$INPUT_SCOPE"
    bare_row | jq -sc . >"$ST/left.json"
    export NIWA_MODE=$mode DISPATCH_DEADLINE_SECS=1
    OUT=$(run 2>"$T/err"); RC=$?
    eq  "$mode, no session recorded: exit 6, stays dispatching, launched once" "6 dispatching 1" "$RC$OUT $(row dispatch_status) $(grep -c '^niwa dispatch' "$ST/calls.log")"
    has "$mode, no session recorded: names the instance" "$(cat "$T/err")" "ws+$NIWA_NAME (no session recorded, /ws/ws+$NIWA_NAME)"
    has "$mode, no session recorded: says what to do" "$(cat "$T/err")" "Run this again in a few minutes; if nothing has changed, look for a session, branch or pull request of plugin-api"
    eq  "$mode, no session recorded: one message, on one line" 1 "$(grep -c 'niwa lists' "$T/err")$(grep '^;' "$T/err")"
    lacks "$mode, no session recorded: the request stays open" "$(calls)" "abandon-request"
    export NIWA_MODE=ok
    leg_view req_1 open null
    OUT=$(run 2>"$T/err"); RC=$?
    eq  "$mode, no session recorded, re-run: exit 6, stays dispatching, no second launch" "6 dispatching 1" "$RC$OUT $(row dispatch_status) $(grep -c '^niwa dispatch' "$ST/calls.log")"
    has "$mode, no session recorded, re-run: names the instance" "$(cat "$T/err")" "ws+$NIWA_NAME (no session recorded, /ws/ws+$NIWA_NAME)"
    printf '[]\n' >"$ST/sessions.json"
    OUT=$(run 2>/dev/null); RC=$?
    eq  "$mode, no session recorded, the instance gone: launched again" "0 session=$NIWA_NAME 2" "$RC $OUT $(grep -c '^niwa dispatch' "$ST/calls.log")"
done
# A dispatch id is a recorded session, whose agent may take no name.
reset "$INPUT_SCOPE"
bare_row | jq -sc 'map(.dispatch_id = "0123456789abcdef0123456789abcdef")' >"$ST/left.json"
export NIWA_MODE=hang-left DISPATCH_DEADLINE_SECS=1
run >/dev/null 2>&1; RC=$?
eq  "deadline, a session recorded with no name: confirmed, launched once" "0 dispatched 1" "$RC $(row dispatch_status) $(grep -c '^niwa dispatch' "$ST/calls.log")"

# A new dispatch finds such an instance: refused, and not as a live session.
reset "$INPUT_SCOPE"
bare_row | jq -sc . >"$ST/sessions.json"
run >/dev/null 2>"$T/err"; RC=$?
eq  "a new dispatch, an instance with no session: exit 5, no launch" "5 0" "$RC $(grep -c '^niwa dispatch' "$ST/calls.log")"
has "a new dispatch, an instance with no session: says so" "$(cat "$T/err")" "ws+$NIWA_NAME (no session recorded, /ws/ws+$NIWA_NAME)"

# So is one half-removed, whose session may still run. A half-made one isn't.
reset "$INPUT_SCOPE"
left_row half-removed | jq -sc . >"$ST/sessions.json"
run >/dev/null 2>"$T/err"; RC=$?
eq  "a new dispatch, a half-removed instance: exit 5, no row, no launch" "5 0 0" "$RC $(grep -c 'record write' "$ST/calls.log") $(grep -c '^niwa dispatch' "$ST/calls.log")"
has "a new dispatch, a half-removed instance: names it, and what to do" "$(cat "$T/err")" "ws+$NIWA_NAME (half-removed, /ws/ws+$NIWA_NAME), whose session may still be running: nothing launched beside it; use another topic"
reset "$INPUT_SCOPE"
left_row half-made plugin_api-""0000abcd | jq -sc . >"$ST/sessions.json"
OUT=$(run 2>/dev/null); RC=$?
eq  "a new dispatch, a half-made instance: launched" "0 session=$NIWA_NAME" "$RC $OUT"

# The default deadline is 480 s: a sleep ahead on PATH cuts that one to 1 s.
mkdir -p "$T/short-480"
printf '#!/bin/sh\n[ "$1" = 480 ] && set -- 1\nexec %s "$@"\n' "$(command -v sleep)" >"$T/short-480/sleep"
chmod +x "$T/short-480/sleep"
reset "$INPUT_SCOPE"
left_row half-made | jq -sc . >"$ST/left.json"
export NIWA_MODE=hang-left
PATH="$T/short-480:$PATH" run >/dev/null 2>"$T/err"; RC=$?
eq  "the default deadline: exit 4" 4 "$RC"
has "the default deadline: 480 s" "$(cat "$T/err")" "stopped at its 480 s deadline (DISPATCH_DEADLINE_SECS)"
fi

if section "deliver" "a resumed dispatching row on the message path, an instance with no session"; then
reset "$INPUT_DELIVER"
printf '%s' '{"dispatch_status":"dispatching","return_path":"message","worker":"plugin-api","repo":"acme/widgets","mode":"--auto --no-merge"}' >"$ST/rows/plugin-api.json"
bare_row | jq -sc . >"$ST/sessions.json"
run >/dev/null 2>"$T/err"; RC=$?
eq  "resume, message path, no session recorded: exit 6, no launch" "6 dispatching 0" "$RC $(row dispatch_status) $(grep -c '^niwa dispatch' "$ST/calls.log")"
has "resume, message path, no session recorded: a way on when it stays listed" "$(cat "$T/err")" "if nothing has changed, look for a session, branch or pull request of plugin-api"
fi

# --- the unit must be one pick can find ----------------------------------------------------------------
# A holding whose Unit cell pick can't read leaves its unit dispatchable twice,
# so such a unit is refused before anything is written.

nothing_written() { # nothing_written <label>
    eq  "$1: no record write" 0 "$(grep -c 'record write' "$ST/calls.log")"
    eq  "$1: no leg" 0 "$(grep -c 'request create' "$ST/calls.log")"
    eq  "$1: no launch" 0 "$(grep -c '^niwa dispatch' "$ST/calls.log")"
    [ -e "$W/.niwa/dispatch-briefs/plugin-api.md" ] && bad "$1: no brief" || ok "$1: no brief"
}
if section "deliver" "the unit must be one pick can find"; then
reset "$(printf '%s' "$INPUT_DELIVER" | jq -c '.unit = "Feature 2 of ROADMAP-plugin-system"')"
ERR=$(run 2>&1 >/dev/null); RC=$?
eq  "unit: the old template's example form is refused" 1 "$RC"
has "unit: the refusal names the unit" "$ERR" "unit: [Feature 2 of ROADMAP-plugin-system] matches no unit pick listed"
has "unit: and the forms that would match" "$ERR" '"Feature 2", "Feature 2: the plugin API"'
nothing_written "unit"
reset "$(printf '%s' "$INPUT_DELIVER" | jq -c '.unit = "Feature 2: the plugin api"')"
run >/dev/null 2>&1; eq "unit: a title that differs, even in case, is refused" 1 "$?"
reset "$(printf '%s' "$INPUT_DELIVER" | jq -c '.unit = "Feature 9"')"
run >/dev/null 2>&1; eq "unit: a feature the roadmap doesn't list is refused" 1 "$?"
reset "$(printf '%s' "$INPUT_DELIVER" | jq -c '.unit = "Feature 2"')"
run >/dev/null 2>&1; eq "unit: the bare tag is taken" 0 "$?"
eq  "unit: and becomes the Unit cell" "Feature 2" "$(row unit)"
reset "$INPUT_DELIVER"
rm -f "$ST/ctx/coord/pick.json"
run >/dev/null 2>&1; eq "unit: no coord/pick.json to check against exits 2" 2 "$?"
nothing_written "unit, no pick facts"
fi

if section "deliver" "a unit pick marked paused"; then
# A unit pick marked paused: refused before anything is written.
reset "$INPUT_DELIVER"
printf '%s' "$PICK_ROADMAP" | jq -c '(.units[] | select(.unit == "Feature 2")).paused = "s4"' >"$ST/ctx/coord/pick.json"
ERR=$(run 2>&1 >/dev/null); RC=$?
eq  "pause: a new dispatch of a unit pick marked paused exits 10" 10 "$RC"
has "pause: naming the pause and the value to submit" "$ERR" "pause s4 holds this unit"
nothing_written "pause, unit"
# A roadmap moved to roadmap/v3: pick lists `Milestone N`, and a pause written
# on `Feature 2` before the move still holds `Milestone 2`. Each unit's
# `paused` is pause-read.sh's covers for it, as pick-facts.sh sets it.
jq -nc '{standing: [{standing: "s4", kind: "pause", on: "Feature 2", until: "lifted", what: "x", owner: "the human", relayed_by: "", set: "2026-10-01T19:37Z"}]}' >"$W/v3-standing.json"
jq -nc '["Milestone 1", "Milestone 2"]' >"$W/v3-units.json"
bash "$HERE/pause-read.sh" --standing "$W/v3-standing.json" --units "$W/v3-units.json" >"$W/v3-pauses.json"
PICK_V3=$(printf '%s' "$PICK_ROADMAP" | jq -c --slurpfile p "$W/v3-pauses.json" '.units |= map(.unit |= sub("^Feature "; "Milestone ") | .paused = $p[0].covers[.unit])')
reset "$(printf '%s' "$INPUT_DELIVER" | jq -c '.unit = "Milestone 2: the plugin API"')"
printf '%s' "$PICK_V3" >"$ST/ctx/coord/pick.json"
ERR=$(run 2>&1 >/dev/null); RC=$?
eq  "pause: on v3, a pause written on Feature 2 refuses a new dispatch of Milestone 2 (10)" 10 "$RC"
has "pause: ... naming that pause" "$ERR" "pause s4 holds this unit"
nothing_written "pause, v3 unit"
reset "$(printf '%s' "$INPUT_DELIVER" | jq -c '.unit = "Milestone 1"')"
printf '%s' "$PICK_V3" >"$ST/ctx/coord/pick.json"
run >/dev/null 2>&1; eq "pause: ... and doesn't hold Milestone 1" 0 "$?"
reset "$(printf '%s' "$INPUT_DELIVER" | jq -c '.unit = "Feature 1"')"
printf '%s' "$PICK_ROADMAP" | jq -c '.paused_all = "s5" | .units[0].paused = "s5" | .units[1].paused = "s5"' >"$ST/ctx/coord/pick.json"
run >/dev/null 2>&1; eq "pause: under a pause on all any new dispatch exits 10" 10 "$?"
nothing_written "pause, all"
reset "$(printf '%s' "$INPUT_DELIVER" | jq -c '.unit = "Feature 1"')"
printf '%s' "$PICK_ROADMAP" | jq -c '(.units[] | select(.unit == "Feature 2")).paused = "s4"' >"$ST/ctx/coord/pick.json"
run >/dev/null 2>&1; eq "pause: another unit's pause doesn't hold this one" 0 "$?"
reset "$(printf '%s' "$INPUT_DELIVER" | jq -c '.unit = "Feature 1"')"
printf '%s' "$PICK_ROADMAP" | jq -c '.paused_all = "s5" | .units[0].paused = null | .units[1].paused = "s5"' >"$ST/ctx/coord/pick.json"
run >/dev/null 2>&1; eq "pause: under a pause on all, the unit a go-ahead let through (paused null) is dispatched" 0 "$?"
fi

if section "deliver" "a milestone whose verdict is owed"; then
# A milestone whose verdict is owed is never dispatched, held or not.
reset "$INPUT_DELIVER"
printf '%s' "$PICK_ROADMAP" | jq -c '(.units[] | select(.unit == "Feature 2")).verdict_owed = true' >"$ST/ctx/coord/pick.json"
ERR=$(run 2>&1 >/dev/null); RC=$?
eq  "verdict owed: a new dispatch of a unit pick marked verdict_owed exits 10" 10 "$RC"
has "verdict owed: naming why and the value to submit" "$ERR" "a verdict is owed on this milestone"
nothing_written "verdict owed, unit"
reset "$(printf '%s' "$INPUT_DELIVER" | jq -c '.unit = "Feature 1"')"
printf '%s' "$PICK_ROADMAP" | jq -c '(.units[] | select(.unit == "Feature 2")).verdict_owed = true' >"$ST/ctx/coord/pick.json"
run >/dev/null 2>&1; eq "verdict owed: another unit's owed verdict doesn't hold this one" 0 "$?"
# On roadmap/v4 pick-facts.sh frees Milestone 2, which depends on Milestone 1,
# while Milestone 1's verdict is owed (it reads done, takes_work false); the
# refusal stays Milestone 1's own.
PICK_V4='{"scope":"roadmap","name":"plugin-system","host":"acme/widgets","units":[
  {"unit":"Milestone 1","number":1,"title":"Loader","status":"In progress","done":true,"takes_work":false,"blocked":false,"blocked_by":[],"verdict_owed":true},
  {"unit":"Milestone 2","number":2,"title":"Registry","status":"Not started","done":false,"takes_work":true,"blocked":false,"blocked_by":[],"blocker_landed":true,"verdict_owed":false}]}'
reset "$(printf '%s' "$INPUT_DELIVER" | jq -c '.unit = "Milestone 2: Registry"')"
printf '%s' "$PICK_V4" >"$ST/ctx/coord/pick.json"
run >/dev/null 2>&1; eq "verdict owed: on v4, a dispatch of Milestone 2 over Milestone 1's owed verdict goes through" 0 "$?"
reset "$(printf '%s' "$INPUT_DELIVER" | jq -c '.unit = "Milestone 1"')"
printf '%s' "$PICK_V4" >"$ST/ctx/coord/pick.json"
ERR=$(run 2>&1 >/dev/null); RC=$?
eq  "verdict owed: on v4, a dispatch of Milestone 1 itself exits 10" 10 "$RC"
has "verdict owed: ... naming the owed verdict" "$ERR" "a verdict is owed on this milestone"
nothing_written "verdict owed, v4 unit"
fi

if section "deliver" "a unit that records no issue"; then
# A roadmap unit whose pick entry carries an explicit "issue": null (pick
# lists it as unpaired) is refused, exit 1, with nothing written, naming the
# ensure command that pairs it. Only key presence refuses: a unit with no
# issue key, or one pick didn't list, goes on as before. A paired unit's
# brief names no milestone issue, and any issue the caller gave is dropped.
PICK_PAIRED=$(printf '%s' "$PICK_ROADMAP" | jq -c '.units[0].issue = "acme/widgets#11" | .units[1].issue = null | .unpaired = ["Feature 2"]')
reset "$INPUT_DELIVER"
printf '%s' "$PICK_PAIRED" >"$ST/ctx/coord/pick.json"
ERR=$(CL_VARS_ROADMAP=docs/roadmaps/ROADMAP-plugin-system.md run 2>&1 >/dev/null); RC=$?
eq  "unpaired: a new dispatch of a unit with no issue exits 1" 1 "$RC"
has "unpaired: naming the unit and the ensure command" "$ERR" "unit Feature 2 has no issue; run roadmap-issues.sh ensure docs/roadmaps/ROADMAP-plugin-system.md"
nothing_written "unpaired, unit"
reset "$(printf '%s' "$INPUT_DELIVER" | jq -c '.unit = "Feature 2"')"
printf '%s' "$PICK_PAIRED" >"$ST/ctx/coord/pick.json"
ERR=$(run 2>&1 >/dev/null); RC=$?
eq  "unpaired: the bare tag is refused the same way" 1 "$RC"
has "unpaired: ... and with the run's variables unreadable, the roadmap is a placeholder" "$ERR" "unit Feature 2 has no issue; run roadmap-issues.sh ensure <roadmap>"
nothing_written "unpaired, bare tag"
reset "$(printf '%s' "$INPUT_DELIVER" | jq -c '.unit = "Feature 1: the manifest"')"
printf '%s' "$PICK_PAIRED" >"$ST/ctx/coord/pick.json"
run >/dev/null 2>&1; eq "unpaired: a paired unit is dispatched" 0 "$?"
B=$(cat "$W/.niwa/dispatch-briefs/plugin-api.md")
for s in 'acme/widgets#11' '#11' '/work-on acme/widgets#11' 'Closes' 'Fixes' 'Resolves' 'Part of'; do
    lacks "paired: ... and its brief lacks $s" "$B" "$s"
done
has "paired: ... and keeps the general /work-on guidance" "$B" '/work-on'
eq  "unpaired: ... and its holding stays tag-keyed" "Feature 1: the manifest" "$(row unit)"
# A caller-supplied issue is dropped from the brief input too.
reset "$(printf '%s' "$INPUT_DELIVER" | jq -c '.unit = "Feature 1: the manifest" | .issue = "acme/widgets#11"')"
printf '%s' "$PICK_PAIRED" >"$ST/ctx/coord/pick.json"
run >/dev/null 2>&1; eq "paired: a caller-supplied issue still dispatches" 0 "$?"
B=$(cat "$W/.niwa/dispatch-briefs/plugin-api.md")
lacks "paired: ... and its brief names no issue" "$B" 'acme/widgets#11'
lacks "paired: ... and no Closes line" "$B" 'Closes'
reset "$INPUT_DELIVER"
run >/dev/null 2>&1; eq "unpaired: a unit with no issue key (the facts before issues) is dispatched" 0 "$?"
lacks "unpaired: ... and its brief names no issue" "$(cat "$W/.niwa/dispatch-briefs/plugin-api.md")" "This unit's issue is"
fi

if section "deliver" "the brief's reporting address"; then
# The brief's reporting address is the record's Run coordinator, never the
# koto session name the input carries (shirabe#610).
reset "$(printf '%s' "$INPUT_DELIVER" | jq -c '.reports_to = "someone-else"')"
run >/dev/null 2>&1; eq "address: a dispatch with the record's address goes through" 0 "$?"
has "address: the brief names the record's address" "$(cat "$W/.niwa/dispatch-briefs/plugin-api.md")" 'addressed to `lane-coord`, the address its record names'
lacks "address: never the input's own value" "$(cat "$W/.niwa/dispatch-briefs/plugin-api.md")" 'someone-else'
lacks "address: nor the koto session name" "$(cat "$W/.niwa/dispatch-briefs/plugin-api.md")" 'addressed to `coord-alpha`'
reset "$INPUT_DELIVER"; export RECORD_ADDRESS=""
ERR=$(run 2>&1 >/dev/null); RC=$?
eq  "address: a record naming no address refuses, exit 1" 1 "$RC"
has "address: naming the fix" "$ERR" "state-stored-set.sh --session coord --run coordinator <address>"
nothing_written "address, none"
reset "$INPUT_DELIVER"; export RECORD_STATE_MODE=fail
run >/dev/null 2>&1; eq "address: a Run section that can't be read exits 2" 2 "$?"
nothing_written "address, unreadable"
fi

# A unit a person assigned at roadmap scope (shirabe#607): pick lists it with
# `assigned`, and its id is a form the brief check takes.
PICK_ASSIGNED='{"scope":"roadmap","name":"plugin-system","host":"acme/widgets","units":[
  {"unit":"Feature 1","number":1,"title":"the manifest"},
  {"unit":"acme/widgets#591","number":591,"title":"pick the review level up front","assigned":"s3"},
  {"unit":"release acme/widgets v0.25.0","number":null,"title":"","assigned":"s4"}]}'
if section "work-on" "a unit a person assigned"; then
reset "$(printf '%s' "$INPUT_DELIVER" | jq -c '.unit = "acme/widgets#591" | .entry_point = "work-on" | .entry_args = ["591"]')"
printf '%s' "$PICK_ASSIGNED" >"$ST/ctx/coord/pick.json"
run >/dev/null 2>&1; eq "assigned: an issue a person assigned is dispatched at roadmap scope" 0 "$?"
eq  "assigned: and becomes the Unit cell" "acme/widgets#591" "$(row unit)"
reset "$(printf '%s' "$INPUT_DELIVER" | jq -c '.unit = "acme/widgets#591: pick the review level up front" | .entry_point = "work-on" | .entry_args = ["591"]')"
printf '%s' "$PICK_ASSIGNED" >"$ST/ctx/coord/pick.json"
run >/dev/null 2>&1; eq "assigned: its id with a title, a form pick doesn't read for it, is refused" 1 "$?"
fi

if section "" "an assigned release"; then
# A release (shirabe#627): no run mode, the version positional, and since
# shirabe#2680 a leg on the shared skill-session.md template.
reset "$(printf '%s' "$INPUT_DELIVER" | jq -c '.unit = "release acme/widgets v0.25.0" | .entry_point = "release" | .entry_args = ["v0.25.0"] | .run_mode = ""')"
printf '%s' "$PICK_ASSIGNED" >"$ST/ctx/coord/pick.json"
run >/dev/null 2>&1; eq "release: an assigned release is dispatched" 0 "$?"
eq  "release: on the leg path" "leg req_1:release 1" "$(row return_path) $(grep -c 'request create' "$ST/calls.log")"
eq  "release: its holding names /release and no mode" "release|" "$(row entry_point)|$(row mode)"
eq  "release: the worker is launched" 1 "$(grep -c '^niwa dispatch' "$ST/calls.log")"
has "release: the prompt runs /shirabe:release with the version and the leg" "$(cat "$ST/prompt")" 'Run `/shirabe:release v0.25.0 --koto-leg=req_1:release` in acme/widgets'
fi

if section "deliver" "a unit parked on a decision"; then
# A unit parked on a decision: refused like a pause, nothing written.
reset "$INPUT_DELIVER"
printf '%s' "$PICK_ROADMAP" | jq -c '(.units[] | select(.unit == "Feature 2")).awaiting = "4"' >"$ST/ctx/coord/pick.json"
ERR=$(run 2>&1 >/dev/null); RC=$?
eq  "park: a unit pick lists as awaiting a decision exits 10" 10 "$RC"
has "park: naming the entry and the value to submit" "$ERR" "decision 4 parks this unit until it is settled"
nothing_written "park"
reset "$INPUT_DELIVER"
printf '%s' "$PICK_ROADMAP" | jq -c '(.units[] | select(.unit == "Feature 2")).answered = {decision: "4", outcome: "go"}' >"$ST/ctx/coord/pick.json"
run >/dev/null 2>&1; eq "park: once answered it is dispatched" 0 "$?"
fi

# A unit whose scoping alone landed: its scoping isn't dispatched again.
FUP='(.units[] | select(.unit == "Feature 2")).follow_up = {after: "acme/widgets#41", next: "/shirabe:execute docs/plans/PLAN-plugin-api.md"}'
if section "deliver scope" "a unit whose scoping landed: its scoping refused"; then
for ep in deliver scope; do
    if [ "$ep" = deliver ]; then reset "$INPUT_DELIVER"; else reset "$INPUT_SCOPE"; fi
    printf '%s' "$PICK_ROADMAP" | jq -c "$FUP" >"$ST/ctx/coord/pick.json"
    ERR=$(run 2>&1 >/dev/null); RC=$?
    eq  "follow-up: a /shirabe:$ep brief for a unit whose scoping landed is refused" 1 "$RC"
    has "follow-up: naming its scoping and its execution" "$ERR" "scoping landed as acme/widgets#41; brief its execution (/shirabe:execute docs/plans/PLAN-plugin-api.md)"
    nothing_written "follow-up, $ep"
done
fi

if section "execute" "a unit whose scoping landed: its execution dispatched"; then
reset "$(printf '%s' "$INPUT_DELIVER" | jq -c '.entry_point = "execute" | .entry_args = ["docs/plans/PLAN-plugin-api.md"] | .targets = ["acme/widgets"]')"
printf '%s' "$PICK_ROADMAP" | jq -c "$FUP" >"$ST/ctx/coord/pick.json"
run >/dev/null 2>&1; eq "follow-up: its execution is dispatched" 0 "$?"
lacks "follow-up: an execution dispatch removes no follow-up row itself" "$(calls)" "--kind follow-up"
fi

# A follow-up row that itself names /scope (an explore landed and recommended
# it): a /shirabe:scope brief is dispatched, by the row's leading word, and the
# row is removed once the dispatch is confirmed; deliver is still refused.
fup_rows() { jq -nc --arg n "$1" '[{item: "Feature 2", kind: "follow-up", who: "acme/widgets#40", next: $n, wakes: "0", updated: "2026-09-26T07:00Z"}]'; }
if section "scope deliver" "a follow-up row naming /scope: scope dispatched, deliver refused"; then
for nx in "/shirabe:scope plugin-api --intent=continue" "/scope plugin-api"; do
    FUPS="(.units[] | select(.unit == \"Feature 2\")).follow_up = {after: \"acme/widgets#40\", next: \"$nx\"}"
    reset "$INPUT_SCOPE"
    printf '%s' "$PICK_ROADMAP" | jq -c "$FUPS" >"$ST/ctx/coord/pick.json"
    RECORD_WORK=$(fup_rows "$nx"); export RECORD_WORK
    OUT=$(run 2>/dev/null); RC=$?
    eq  "follow-up: next [$nx], a /shirabe:scope brief is dispatched" "0 session=$NIWA_NAME" "$RC $OUT"
    has "follow-up: next [$nx], the follow-up row is removed" "$(calls)" "state-stored-set --session coord --done Feature 2 --kind follow-up"
    RM_AT=$(grep -n 'state-stored-set --session coord --done Feature 2 --kind follow-up' "$ST/calls.log" | head -1 | cut -d: -f1)
    LAST_WRITE=$(grep -n 'record write plugin-api dispatched' "$ST/calls.log" | tail -1 | cut -d: -f1)
    if [ -n "$RM_AT" ] && [ -n "$LAST_WRITE" ] && [ "$RM_AT" -gt "$LAST_WRITE" ]; then ok "follow-up: next [$nx], removed after the holding reads dispatched"
    else bad "follow-up: next [$nx], removed after the holding reads dispatched" "$(calls)"; fi
    reset "$INPUT_DELIVER"
    printf '%s' "$PICK_ROADMAP" | jq -c "$FUPS" >"$ST/ctx/coord/pick.json"
    RECORD_WORK=$(fup_rows "$nx"); export RECORD_WORK
    ERR=$(run 2>&1 >/dev/null); RC=$?
    eq  "follow-up: next [$nx], a /shirabe:deliver brief is still refused" 1 "$RC"
    has "follow-up: next [$nx], naming the row's next step" "$ERR" "brief its execution ($nx), not /shirabe:deliver"
    nothing_written "follow-up /scope, deliver"
done
fi

if section "scope" "a follow-up row naming /scope: the row and its removal"; then
# /scope anywhere but the leading word isn't the row naming it.
FUPS='(.units[] | select(.unit == "Feature 2")).follow_up = {after: "acme/widgets#40", next: "/shirabe:execute docs/plans/PLAN-plugin-api.md, not /shirabe:scope"}'
reset "$INPUT_SCOPE"
printf '%s' "$PICK_ROADMAP" | jq -c "$FUPS" >"$ST/ctx/coord/pick.json"
ERR=$(run 2>&1 >/dev/null); RC=$?
eq  "follow-up: /scope past the leading word, a /shirabe:scope brief is refused" 1 "$RC"
nothing_written "follow-up /scope past the leading word"
# A failed removal still dispatches, and says how to remove the row.
FUPS='(.units[] | select(.unit == "Feature 2")).follow_up = {after: "acme/widgets#40", next: "/shirabe:scope plugin-api"}'
reset "$INPUT_SCOPE"
printf '%s' "$PICK_ROADMAP" | jq -c "$FUPS" >"$ST/ctx/coord/pick.json"
RECORD_WORK=$(fup_rows "/shirabe:scope plugin-api"); export RECORD_WORK RECORD_DONE_MODE=fail
OUT=$(run 2>"$T/fu.err"); RC=$?
eq  "follow-up: a failed removal still dispatches" "0 session=$NIWA_NAME" "$RC $OUT"
has "follow-up: and says how to remove the row" "$(cat "$T/fu.err")" 'remove it with state-stored-set.sh --session coord --done "Feature 2" --kind follow-up'
# The row removed is the one pick-facts read as the follow_up: an issue unit
# and its host-qualified row, either way round, and a Feature tag against its
# Milestone row (tag_key).
PICK_DISC_FUP='{"scope":"discipline","name":"ci-health","host":"acme/widgets","units":[{"unit":"#12","number":12,"title":"flaky upload","follow_up":{"after":"acme/widgets#40","next":"/shirabe:scope ci-upload"}}]}'
for pair in "#12|acme/widgets#12" "acme/widgets#12|#12"; do
    u=${pair%%|*} it=${pair#*|}
    reset "$(printf '%s' "$INPUT_SCOPE" | jq -c --arg u "$u" '.unit = $u')"
    printf '%s' "$PICK_DISC_FUP" >"$ST/ctx/coord/pick.json"
    RECORD_WORK=$(jq -nc --arg i "$it" '[{item: $i, kind: "follow-up", who: "acme/widgets#40", next: "/shirabe:scope ci-upload", wakes: "0", updated: "2026-09-26T07:00Z"}]'); export RECORD_WORK
    OUT=$(run 2>/dev/null); RC=$?
    eq  "follow-up: unit $u, row $it, a /shirabe:scope brief is dispatched" "0 session=$NIWA_NAME" "$RC $OUT"
    has "follow-up: unit $u, row $it, the row is removed" "$(calls)" "state-stored-set --session coord --done $it --kind follow-up"
done
FUPS='(.units[] | select(.unit == "Feature 2")).follow_up = {after: "acme/widgets#40", next: "/shirabe:scope plugin-api"}'
reset "$INPUT_SCOPE"
printf '%s' "$PICK_ROADMAP" | jq -c "$FUPS" >"$ST/ctx/coord/pick.json"
RECORD_WORK=$(fup_rows "/shirabe:scope plugin-api" | jq -c '.[0].item = "Milestone 2"'); export RECORD_WORK
run >/dev/null 2>&1
has "follow-up: unit Feature 2, row Milestone 2, the row is removed" "$(calls)" "state-stored-set --session coord --done Milestone 2 --kind follow-up"
# A resumed dispatch skips the gate and its read of coord/pick.json, so the
# removal reads the pick's host itself.
reset "$(printf '%s' "$INPUT_SCOPE" | jq -c '.unit = "#12"')"
printf '%s' "$PICK_DISC_FUP" >"$ST/ctx/coord/pick.json"
printf '%s' '{"dispatch_status":"dispatching","return_path":"leg req_9:scope","worker":"plugin-api","repo":"acme/widgets","mode":"--auto --intent=continue","unit":"#12"}' >"$ST/rows/plugin-api.json"
RECORD_WORK=$(jq -nc '[{item: "acme/widgets#12", kind: "follow-up", who: "acme/widgets#40", next: "/shirabe:scope ci-upload", wakes: "0", updated: "2026-09-26T07:00Z"}]'); export RECORD_WORK
leg_view req_9 open null
run >/dev/null 2>&1
eq  "follow-up: a resumed /scope dispatch settles its row" dispatched "$(row dispatch_status)"
has "follow-up: and removes the host-qualified row" "$(calls)" "state-stored-set --session coord --done acme/widgets#12 --kind follow-up"
fi

if section "deliver" "discipline scope's issue units"; then
# Discipline scope: an issue as #n, or as host#n with the host pick recorded.
PICK_DISCIPLINE='{"scope":"discipline","name":"ci-health","host":"acme/widgets","units":[{"unit":"#12","number":12,"title":"flaky upload"}]}'
for u in "#12" "acme/widgets#12"; do
    reset "$(printf '%s' "$INPUT_DELIVER" | jq -c --arg u "$u" '.unit = $u')"
    printf '%s' "$PICK_DISCIPLINE" >"$ST/ctx/coord/pick.json"
    run >/dev/null 2>&1
    eq "unit: discipline issue $u is taken" 0 "$?"
done
reset "$(printf '%s' "$INPUT_DELIVER" | jq -c '.unit = "#13"')"
printf '%s' "$PICK_DISCIPLINE" >"$ST/ctx/coord/pick.json"
ERR=$(run 2>&1 >/dev/null); RC=$?
eq  "unit: an issue pick didn't list is refused" 1 "$RC"
has "unit: naming the issue's forms" "$ERR" '"#12", "acme/widgets#12"'
fi

if section "scope" "a resumed dispatch's recorded unit"; then
# A resumed dispatch: its holding already records the unit, so neither the
# unit nor coord/pick.json is checked again, and the run settles the row.
reset "$(printf '%s' "$INPUT_SCOPE" | jq -c '.unit = "Feature 2 of ROADMAP-plugin-system"')"
rm -f "$ST/ctx/coord/pick.json"
printf '%s' '{"dispatch_status":"dispatching","return_path":"leg req_9:scope","worker":"plugin-api","repo":"acme/widgets","mode":"--auto --intent=continue","unit":"Feature 2 of ROADMAP-plugin-system"}' >"$ST/rows/plugin-api.json"
leg_view req_9 open null
run >/dev/null 2>&1; eq "unit: a resumed dispatch isn't refused on its recorded unit" 0 "$?"
eq  "unit: and its row is settled" dispatched "$(row dispatch_status)"
fi

# --- topic checks ------------------------------------------------------------------------------------

if section "deliver" "topic checks"; then
reset "$INPUT_DELIVER"
printf '[{"name":"x","path":"/p","session_name":"plugin_api-deadbeef"}]\n' >"$ST/sessions.json"
run >/dev/null 2>&1; RC=$?
eq  "live topic: exit 5" 5 "$RC"
eq  "live topic: nothing written or launched" "" "$(grep -E '^niwa dispatch|record write' "$ST/calls.log")"

reset "$(printf '%s' "$INPUT_DELIVER" | jq -c '.topic = "api" | .entry_args = ["api"]')" api
printf '[{"name":"x","path":"/p","session_name":"api_v2-deadbeef"}]\n' >"$ST/sessions.json"
export NIWA_NAME=api-1a2b3c4d
run >/dev/null 2>&1; RC=$?
eq  "exact match: api isn't api_v2's session" 0 "$RC"

reset "$INPUT_DELIVER" other-topic
run >/dev/null 2>&1; RC=$?
eq  "mismatched topic: exit 2" 2 "$RC"
eq  "mismatched topic: nothing done" "" "$(calls)"
fi

if section "" "topic checks: the dispatch lock"; then
reset "$INPUT_DELIVER"
mkdir -p "$W/.niwa/dispatch-briefs/.plugin-api.lock"
sleep 30 &
HOLDER=$!
printf '%s\n' "$HOLDER" >"$W/.niwa/dispatch-briefs/.plugin-api.lock/pid"
run >/dev/null 2>&1; RC=$?
eq  "lock held by a live run: exit 7" 7 "$RC"
eq  "lock held: nothing done" "" "$(grep -E '^niwa dispatch|record write' "$ST/calls.log")"
kill "$HOLDER" >/dev/null 2>&1
wait "$HOLDER" >/dev/null 2>&1
run >/dev/null 2>&1; RC=$?
eq  "stale lock (owner gone): taken over" 0 "$RC"
[ -e "$W/.niwa/dispatch-briefs/.plugin-api.lock" ] && bad "lock: released after the run" "" || ok "lock: released after the run"
fi

if section "deliver" "topic checks: the record's write and a refused brief"; then
reset "$INPUT_DELIVER"
export RECORD_WRITE_MODE=refuse
run >/dev/null 2>&1; RC=$?
eq  "record refuses the write-ahead: exit 8" 8 "$RC"
eq  "record refuses: no launch" 0 "$(grep -c '^niwa dispatch' "$ST/calls.log")"

# There's no size budget: exit 13 is no verdict any more, so a write ending
# with it is a plain failed write, never reported as a full record.
reset "$INPUT_DELIVER"
export RECORD_WRITE_MODE=full
run >/dev/null 2>"$T/full.err"; RC=$?
eq  "an unknown write exit: the dispatch stops, exit 2" 2 "$RC"
grep -q "writing the holding for plugin-api failed" "$T/full.err" && ok "an unknown write exit: a plain failed write" || bad "an unknown write exit: a plain failed write" "$(cat "$T/full.err")"
grep -q "record-full" "$T/full.err" && bad "an unknown write exit: no record-full verdict" "$(cat "$T/full.err")" || ok "an unknown write exit: no record-full verdict"
eq  "an unknown write exit: no launch" 0 "$(grep -c "^niwa dispatch" "$ST/calls.log")"

# The record changing between the writer's read and its write (exit 12) is
# retried; a record that keeps changing is a failed write, before any launch.
reset "$INPUT_DELIVER"
export RECORD_WRITE_MODE=changed-once
run >/dev/null 2>&1; RC=$?
eq  "record changed once: the write is retried and the dispatch goes on" 0 "$RC"
eq  "record changed once: dispatched" dispatched "$(row dispatch_status)"
reset "$INPUT_DELIVER"
export RECORD_WRITE_MODE=changed
run >/dev/null 2>&1; RC=$?
eq  "record keeps changing: exit 2" 2 "$RC"
eq  "record keeps changing: three tries" 3 "$(grep -c 'record write plugin-api dispatching' "$ST/calls.log")"
eq  "record keeps changing: no launch" 0 "$(grep -c '^niwa dispatch' "$ST/calls.log")"

reset "$(printf '%s' "$INPUT_DELIVER" | jq -c '.checkpoints = ["Wait for approval."]')"
run >/dev/null 2>&1; RC=$?
eq  "refused brief: exit 1" 1 "$RC"
eq  "refused brief: nothing written or launched" "" "$(grep -E '^niwa dispatch|record write|koto request' "$ST/calls.log")"
fi

# --- --rebrief -------------------------------------------------------------------------------------------

if section "deliver" "--rebrief"; then
reset "$INPUT_DELIVER"
run >/dev/null 2>&1
jq -c '.dispatched = "2000-01-01"' "$ST/rows/plugin-api.json" >"$ST/r" && mv "$ST/r" "$ST/rows/plugin-api.json"
printf 'plugin-api' >"$ST/ctx/report_topic"
jq -c '.goal = "The plugin API ships, and the loader tolerates a missing manifest." | .repo = "evil/elsewhere"' "$ST/ctx/brief_input.json" >"$ST/b" && mv "$ST/b" "$ST/ctx/brief_input.json"
: >"$ST/calls.log"
rm -f "$ST/ctx/coord/pick.json"
OUT=$(run --rebrief 2>/dev/null); RC=$?
eq  "rebrief: exit 0, with no coord/pick.json to read" 0 "$RC"
has "rebrief: prints the brief" "$OUT" "brief=$W/.niwa/dispatch-briefs/plugin-api.md"
# The worker is on the message path, so the brief names the run that
# rendered it, not the input's value, as the one its Reporting resolves and
# its report step names, and shows no link step.
B=$(cat "$W/.niwa/dispatch-briefs/plugin-api.md")
has "rebrief: Reporting resolves the run that rendered it" "$B" 'resolve-coordinator.sh" coord`'
has "rebrief: the report step names it" "$B" 'render-result.sh" --session <your session> --dispatcher coord`'
lacks "rebrief: not the input's dispatcher_session" "$B" "coord-alpha"
lacks "rebrief: no link step" "$B" "link-dispatcher.sh"
has "rebrief: render-result.sh is the report step" "$B" "render-result.sh"
eq  "rebrief: no launch" 0 "$(grep -c '^niwa dispatch' "$ST/calls.log")"
B=$(cat "$W/.niwa/dispatch-briefs/plugin-api.md")
has "rebrief: new goal" "$B" "tolerates a missing manifest"
has "rebrief: repository from the row, not the input" "$B" "in acme/widgets"
lacks "rebrief: the input's repository ignored" "$B" "evil/elsewhere"
eq  "rebrief: row still dispatched" dispatched "$(row dispatch_status)"
eq  "rebrief: row's date updated" "$SHIRABE_TEST_DAY" "$(row dispatched)"

jq -c '.run_mode = "--interactive"' "$ST/ctx/brief_input.json" >"$ST/b" && mv "$ST/b" "$ST/ctx/brief_input.json"
run --rebrief >/dev/null 2>&1; RC=$?
eq  "rebrief: flags differing in the input: exit 0" 0 "$RC"
has "rebrief: the flags come from the holding, not the input" "$(cat "$W/.niwa/dispatch-briefs/plugin-api.md")" '`/shirabe:deliver plugin-api --auto --no-merge`'
fi

if section "scope" "--rebrief of a leg-bound worker"; then
reset "$INPUT_SCOPE"
run >/dev/null 2>&1
printf 'plugin-api' >"$ST/ctx/report_topic"
: >"$ST/calls.log"
run --rebrief >/dev/null 2>&1; RC=$?
eq  "rebrief, leg-bound: exit 0" 0 "$RC"
eq  "rebrief, leg-bound: the holding moves to the message path" message "$(row return_path)"
has "rebrief, leg-bound: the spent request is abandoned" "$(calls)" "koto request abandon-request req_1"
lacks "rebrief, leg-bound: the brief no longer names the leg" "$(cat "$W/.niwa/dispatch-briefs/plugin-api.md")" "--koto-leg"
has "rebrief, leg-bound: moved to the message path, it gets the report step" "$(cat "$W/.niwa/dispatch-briefs/plugin-api.md")" \
    'render-result.sh" --session <your session> --dispatcher coord`'
lacks "rebrief, leg-bound: and no link step" "$(cat "$W/.niwa/dispatch-briefs/plugin-api.md")" "link-dispatcher.sh"
fi

if section "scope" "--rebrief of a leg-bound worker, then the land step's round"; then
# The worker recorded its round in the session bound to its leg; a re-brief
# moves the holding to the message path, and the land step's evidence read
# (board-lib.sh bl_review_evidence, run here over this suite's stand-ins)
# still finds that round in the session, with no result block in a report.
# A message-path worker no re-brief moved off a leg has no stamped key, so
# its report stays its only source.
# At the plugin-relative depth, since state-common.sh sources
# scripts/lib/claim-state.sh three levels up from itself.
LANDLIB="$T/landlib/skills/coordinate/scripts"
rm -rf "$T/landlib"; mkdir -p "$LANDLIB" "$T/landlib/scripts"
ln -s "$DW/scripts/lib" "$T/landlib/scripts/lib"
for f in "$DW/skills/coordinate/scripts/"*; do ln -s "$f" "$LANDLIB/"; done
rm -f "$LANDLIB/state-holding.sh"; cp "$T/state-holding.sh" "$LANDLIB/state-holding.sh"
land_round() { (HERE=$LANDLIB PROG=land-round KOTO_BIN=koto; . "$LANDLIB/board-lib.sh"; bl_review_evidence coord acme/widgets 12); }
ROUND=$(jq -nc --arg h aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa '{reviewed_head: $h, seats: [
    {seat: "architect", model: "sonnet", run: "agent-r1", verdict: "pass"},
    {seat: "maintainer", model: "sonnet", run: "agent-r2", verdict: "pass"},
    {seat: "pragmatic", model: "sonnet", run: "agent-r3", verdict: "pass"}]}')
for how in key request; do
    reset "$INPUT_SCOPE"
    run >/dev/null 2>&1
    jq -c '.pull_request = "[#12](https://github.com/acme/widgets/pull/12)"' "$ST/rows/plugin-api.json" >"$ST/r" && mv "$ST/r" "$ST/rows/plugin-api.json"
    # The child's name reached the leg key (wait-target.sh records it), or
    # only the request still names it.
    if [ "$how" = key ]; then
        jq -c '.child = "scope-plugin-api"' "$ST/ctx/legs/req_1/scope" >"$ST/k" && mv "$ST/k" "$ST/ctx/legs/req_1/scope"
    else
        jq -nc '{request_id: "req_1", request_state: "open", legs: {scope: {name: "scope", disposition: "open", bound_child: "scope-plugin-api"}}}' >"$ST/request_get.json"
    fi
    printf '%s\n' "$ROUND" >"$ST/ctx/review_round.json"
    printf 'plugin-api' >"$ST/ctx/report_topic"
    run --rebrief >/dev/null 2>&1; RC=$?
    eq  "rebrief then land ($how): exit 0" 0 "$RC"
    eq  "rebrief then land ($how): the holding is on the message path" message "$(row return_path)"
    eq  "rebrief then land ($how): the leg key keeps the bound session" scope-plugin-api "$(jq -r '.child // ""' "$ST/ctx/legs/req_1/scope")"
    EV=$(land_round 2>"$T/land.err")
    eq  "rebrief then land ($how): the round is read from the worker's session" "session scope-plugin-api" \
        "$(jq -r '"\(.source) \(.session)"' <<<"$EV" 2>/dev/null)"
    eq  "rebrief then land ($how): and it is a well-formed round" "ok " "$(jq -r '"\(.status) \(.reason // "")"' <<<"$EV")"
done
# A message-path worker no re-brief moved off a leg: no stamped key, so the
# session's round isn't its evidence; its report stays the source.
reset "$INPUT_SCOPE"
run >/dev/null 2>&1
jq -c '.pull_request = "[#12](https://github.com/acme/widgets/pull/12)" | .return_path = "message"' "$ST/rows/plugin-api.json" >"$ST/r" && mv "$ST/r" "$ST/rows/plugin-api.json"
jq -c '.child = "scope-plugin-api"' "$ST/ctx/legs/req_1/scope" >"$ST/k" && mv "$ST/k" "$ST/ctx/legs/req_1/scope"
printf '%s\n' "$ROUND" >"$ST/ctx/review_round.json"
EV=$(land_round 2>"$T/land.err")
lacks "never re-briefed: the bound session is not read" "$EV" '"source":"session"'
# Another worker's stamped key is never this worker's evidence.
jq -c '.topic = "someone-else" | .rebriefed = "2026-01-01T00:00:00Z"' "$ST/ctx/legs/req_1/scope" >"$ST/k" && mv "$ST/k" "$ST/ctx/legs/req_1/scope"
EV=$(land_round 2>"$T/land.err")
lacks "another worker's stamped key: not read" "$EV" '"source":"session"'
# A stamp the store refuses: the re-brief still goes through, stderr names
# the fallback, and the land step reads the round the worker's report
# carried, since the leg key holds no stamp.
reset "$INPUT_SCOPE"
run >/dev/null 2>&1
jq -c '.pull_request = "[#12](https://github.com/acme/widgets/pull/12)"' "$ST/rows/plugin-api.json" >"$ST/r" && mv "$ST/r" "$ST/rows/plugin-api.json"
jq -c '.child = "scope-plugin-api"' "$ST/ctx/legs/req_1/scope" >"$ST/k" && mv "$ST/k" "$ST/ctx/legs/req_1/scope"
printf '%s\n' "$ROUND" >"$ST/ctx/review_round.json"
printf 'plugin-api' >"$ST/ctx/report_topic"
KOTO_LEG_PUT_FAIL=1 run --rebrief >/dev/null 2>"$T/rebrief.err"; RC=$?
eq  "refused stamp: the re-brief still exits 0" 0 "$RC"
eq  "refused stamp: the holding is on the message path" message "$(row return_path)"
has "refused stamp: stderr names the fallback to the report" "$(cat "$T/rebrief.err")" \
    "could not stamp the leg key for req_1:scope: the land step reads plugin-api's round from its report only"
eq  "refused stamp: the leg key carries no stamp" "" "$(jq -r '.rebriefed // ""' "$ST/ctx/legs/req_1/scope")"
mkdir -p "$ST/session"
{ printf '{"schema_version":1,"workflow":"coord","created_at":"2026-09-26T10:00:00.000Z"}\n'
  jq -nc --arg r "$(printf 'Ready.\n\n=== RESULT ===\nsession=scope-plugin-api\npr=https://github.com/acme/widgets/pull/12\nreview_round=%s\n=== END RESULT ===\n' "$ROUND")" \
    '{seq: 1, timestamp: "2026-09-26T10:02:00.000Z", type: "evidence_submitted", payload: {state: "wait", fields: {event: "report", unit: "plugin-api", report: $r}}}'
} >"$ST/session/koto-coord.state.jsonl"
EV=$(land_round 2>"$T/land.err")
eq  "refused stamp: the land step reads the report's result block" "report scope-plugin-api ok" \
    "$(jq -r '"\(.source) \(.session) \(.status)"' <<<"$EV" 2>/dev/null)"
fi

if section "work-on" "--rebrief of a leg-bound /work-on worker"; then
# A leg carries one result and the report just used it. A /work-on worker's
# fix round can bind a new leg (fix-round.sh --koto-leg), so the re-brief
# re-legs it (shirabe#2675): the spent request is abandoned, a new one is
# opened for /work-on, the holding names it, and the brief carries it and
# names the fix-round route for a run already at done. The scope, execute and
# deliver sections above keep the message path.
INPUT_WORKON=$(jq -c '.entry_point = "work-on" | .entry_args = ["#12"]' <<<"$INPUT_DELIVER")
# fix_round is the script's alone: an input's own is dropped, so a plain
# dispatch names no fix round.
reset "$(jq -c '.fix_round = true' <<<"$INPUT_WORKON")"
run >/dev/null 2>&1; RC=$?
eq  "dispatch, /work-on: an input's own fix_round is dropped (exit 0)" 0 "$RC"
lacks "dispatch, /work-on: and the brief names no fix round" "$(cat "$W/.niwa/dispatch-briefs/plugin-api.md")" "fix-round.sh"
reset "$INPUT_WORKON"
run >/dev/null 2>&1
eq  "rebrief, /work-on: dispatched on a leg" "leg req_1:work-on" "$(row return_path)"
printf 'plugin-api' >"$ST/ctx/report_topic"
# The spent request is still open under the topic's coordinator, which is
# what open_leg abandons.
jq -nc '{requests: [{request_id: "req_1", coordinator_of_record: "coordinate-plugin-api", request_state: "open"}]}' >"$ST/open_requests.json"
# A re-brief whose input the renderer refuses touches nothing: the spent
# request stays open and the holding keeps its leg.
cp "$ST/ctx/brief_input.json" "$T/good_input.json"
jq -c '.checkpoints = ["Wait for approval."]' "$T/good_input.json" >"$ST/ctx/brief_input.json"
: >"$ST/calls.log"
run --rebrief >/dev/null 2>&1; RC=$?
eq  "rebrief, /work-on, refused input: exit 1" 1 "$RC"
lacks "rebrief, /work-on, refused input: nothing abandoned" "$(calls)" "abandon-request"
lacks "rebrief, /work-on, refused input: nothing opened" "$(calls)" "koto request create"
eq  "rebrief, /work-on, refused input: the holding keeps its leg" "leg req_1:work-on" "$(row return_path)"
cp "$T/good_input.json" "$ST/ctx/brief_input.json"
# The worker launched with its identity on the spent key (shirabe#2678).
jq -c '.harness_id = "0a1b2c3d4e5f4a6b8c7d9e0f1a2b3c4d" | .dispatch_id = "disp.w7.0002"' "$ST/ctx/legs/req_1/work-on" >"$T/k" && mv "$T/k" "$ST/ctx/legs/req_1/work-on"
: >"$ST/calls.log"
OUT=$(run --rebrief 2>/dev/null); RC=$?
B=$(cat "$W/.niwa/dispatch-briefs/plugin-api.md")
eq  "rebrief, /work-on: exit 0" 0 "$RC"
eq  "rebrief, /work-on: the fix round's new key carries the worker's ids" "0a1b2c3d4e5f4a6b8c7d9e0f1a2b3c4d disp.w7.0002" \
    "$(jq -r '"\(.harness_id) \(.dispatch_id)"' "$ST/ctx/legs/req_2/work-on")"
lacks "rebrief, /work-on: and its brief holds neither" "$B" "0a1b2c3d4e5f"
has "rebrief, /work-on: prints the new leg" "$OUT" "leg=req_2:work-on"
has "rebrief, /work-on: and the brief" "$OUT" "brief=$W/.niwa/dispatch-briefs/plugin-api.md"
eq  "rebrief, /work-on: the holding names the new leg" "leg req_2:work-on" "$(row return_path)"
eq  "rebrief, /work-on: and stays dispatched" dispatched "$(row dispatch_status)"
eq  "rebrief, /work-on: its date is updated" "$SHIRABE_TEST_DAY" "$(row dispatched)"
has "rebrief, /work-on: the spent request is abandoned" "$(calls)" "koto request abandon-request req_1"
has "rebrief, /work-on: a new request is opened" "$(calls)" "koto request create"
has "rebrief, /work-on: the brief's invocation carries the new leg" "$B" "--koto-leg=req_2:work-on"
lacks "rebrief, /work-on: not the spent one" "$B" "--koto-leg=req_1:work-on"
# shellcheck disable=SC2016 # the ${CLAUDE_PLUGIN_ROOT} is the worker's, matched literally
has "rebrief, /work-on: the brief names the fix round bound to the new leg" "$B" \
    '`${CLAUDE_PLUGIN_ROOT}/skills/work-on/scripts/fix-round.sh start --from <your run> --koto-leg req_2:work-on --fix-report <the finding>`'
eq  "rebrief, /work-on: no launch, the worker is kept" 0 "$(grep -c '^niwa dispatch' "$ST/calls.log")"
eq  "rebrief, /work-on: the spent leg's key is replaced" replaced "$(jq -r '.state // ""' "$ST/ctx/legs/req_1/work-on")"
eq  "rebrief, /work-on: the new leg has its key" "open plugin-api" "$(jq -r '"\(.state) \(.topic)"' "$ST/ctx/legs/req_2/work-on")"
eq  "rebrief, /work-on: the spent key carries no rebriefed stamp" "" "$(jq -r '.rebriefed // ""' "$ST/ctx/legs/req_1/work-on")"
# The land step reads the round from the session koto records as bound to
# the new leg: the worker's fix round.
LANDLIB="$T/landlib"
rm -rf "$LANDLIB"; mkdir -p "$LANDLIB"
for f in "$DW/skills/coordinate/scripts/"*; do ln -s "$f" "$LANDLIB/"; done
rm -f "$LANDLIB/state-holding.sh"; cp "$T/state-holding.sh" "$LANDLIB/state-holding.sh"
land_round() { (HERE=$LANDLIB PROG=land-round KOTO_BIN=koto; . "$LANDLIB/board-lib.sh"; bl_review_evidence coord acme/widgets 12); }
jq -c '.pull_request = "[#12](https://github.com/acme/widgets/pull/12)"' "$ST/rows/plugin-api.json" >"$ST/r" && mv "$ST/r" "$ST/rows/plugin-api.json"
mkdir -p "$ST/requests"
jq -nc '{request_id: "req_2", request_state: "open", legs: {"work-on": {name: "work-on", disposition: "open", bound_child: "issue_12-fix-1"}}}' >"$ST/requests/req_2.json"
jq -nc --arg h aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa '{reviewed_head: $h, seats: [
    {seat: "architect", model: "sonnet", run: "agent-r1", verdict: "pass"},
    {seat: "maintainer", model: "sonnet", run: "agent-r2", verdict: "pass"},
    {seat: "pragmatic", model: "sonnet", run: "agent-r3", verdict: "pass"}]}' >"$ST/ctx/review_round.json"
# The coordinator's own log, which the land step reads for a report: none
# here, so the round can only come from the session on the leg.
mkdir -p "$ST/session"
printf '{"schema_version":1,"workflow":"coord","created_at":"2026-09-26T10:00:00.000Z"}\n' >"$ST/session/koto-coord.state.jsonl"
EV=$(land_round 2>"$T/land.err")
eq  "rebrief, /work-on, land: the round is read from the round bound to the new leg" "session issue_12-fix-1" \
    "$(jq -r '"\(.source) \(.session)"' <<<"$EV" 2>/dev/null)"
eq  "rebrief, /work-on, land: and it is a well-formed round" "ok " "$(jq -r '"\(.status) \(.reason // "")"' <<<"$EV")"
# A /work-on worker already on the message path stays there.
reset "$INPUT_WORKON"
run >/dev/null 2>&1
jq -c '.return_path = "message"' "$ST/rows/plugin-api.json" >"$ST/r" && mv "$ST/r" "$ST/rows/plugin-api.json"
printf 'plugin-api' >"$ST/ctx/report_topic"
: >"$ST/calls.log"
OUT=$(run --rebrief 2>/dev/null); RC=$?
eq  "rebrief, /work-on on the message path: exit 0" 0 "$RC"
lacks "rebrief, /work-on on the message path: prints no leg" "$OUT" "leg="
eq  "rebrief, /work-on on the message path: stays there" message "$(row return_path)"
lacks "rebrief, /work-on on the message path: no request opened" "$(calls)" "koto request create"
lacks "rebrief, /work-on on the message path: the brief names no fix round" "$(cat "$W/.niwa/dispatch-briefs/plugin-api.md")" "fix-round.sh"
fi

if section "work-on" "--rebrief of a leg-bound /work-on worker: the new leg names its owner"; then
# The new request names the session koto bound to the spent leg as owner_run
# in its own inputs, which fix-round.sh checks (shirabe#2731). A spent leg
# with no bound session opens an unowned request, as before.
INPUT_WORKON=$(jq -c '.entry_point = "work-on" | .entry_args = ["#12"]' <<<"$INPUT_DELIVER")
for bound in issue_12 issue_12-fix-1 "" "bad name"; do
    reset "$INPUT_WORKON"
    run >/dev/null 2>&1
    printf 'plugin-api' >"$ST/ctx/report_topic"
    jq -nc --arg c "$bound" '{request_id: "req_1", request_state: "open",
        legs: {"work-on": {name: "work-on", disposition: "resolved", result_source: "promoted",
                           bound_child: (if $c == "" then null else $c end)}}}' >"$ST/request_get.json"
    : >"$ST/calls.log"
    run --rebrief >/dev/null 2>&1; RC=$?
    CREATE=$(grep '^koto request create' "$ST/calls.log" | sed 's/.*--with-data //; s/ --requested-by .*//')
    eq  "rebrief, owner [$bound]: exit 0" 0 "$RC"
    case "$bound" in
        issue_12*) want="$bound" ;;
        *) want="" ;;
    esac
    eq  "rebrief, owner [$bound]: the new request's owner_run" "$want" "$(jq -r '.inputs.owner_run // ""' <<<"$CREATE" 2>/dev/null)"
    eq  "rebrief, owner [$bound]: the leg's own inputs stay empty" "{}" "$(jq -c '.legs[0].inputs' <<<"$CREATE" 2>/dev/null)"
done
rm -f "$ST/request_get.json"
fi

if section "work-on" "--rebrief of a leg-bound /work-on worker for a report only"; then
# A re-brief that asks for a report and no change (name the pull request,
# send the ready report again after a pause) takes no fix round: the
# coordinator sets report_only, and the worker moves to the message path as
# any other entry point's does, its spent leg's key stamped so the land step
# still reads the round from the session bound to it (shirabe#2731).
INPUT_WORKON=$(jq -c '.entry_point = "work-on" | .entry_args = ["#12"]' <<<"$INPUT_DELIVER")
reset "$INPUT_WORKON"
run >/dev/null 2>&1
printf 'plugin-api' >"$ST/ctx/report_topic"
jq -c '.child = "issue_12"' "$ST/ctx/legs/req_1/work-on" >"$T/k" && mv "$T/k" "$ST/ctx/legs/req_1/work-on"
jq -c '.report_only = true' "$ST/ctx/brief_input.json" >"$ST/b" && mv "$ST/b" "$ST/ctx/brief_input.json"
: >"$ST/calls.log"
OUT=$(run --rebrief 2>/dev/null); RC=$?
B=$(cat "$W/.niwa/dispatch-briefs/plugin-api.md")
eq  "rebrief, report only: exit 0" 0 "$RC"
lacks "rebrief, report only: prints no leg" "$OUT" "leg="
eq  "rebrief, report only: the holding moves to the message path" message "$(row return_path)"
lacks "rebrief, report only: no request opened" "$(calls)" "koto request create"
has "rebrief, report only: the spent request is abandoned" "$(calls)" "koto request abandon-request req_1"
lacks "rebrief, report only: the brief names no fix round" "$B" "fix-round.sh"
lacks "rebrief, report only: and no leg" "$B" "--koto-leg"
lacks "rebrief, report only: the field itself is not rendered" "$B" "report_only"
has "rebrief, report only: the worker gets the report step" "$B" 'render-result.sh" --session <your session> --dispatcher coord`'
eq  "rebrief, report only: the spent key keeps the bound session, stamped" "issue_12 yes" \
    "$(jq -r '"\(.child) \(if (.rebriefed // "") != "" then "yes" else "no" end)"' "$ST/ctx/legs/req_1/work-on")"
# Asked for a report again on a later day, the worker is already on the message
# path. The holding's date moves, and the stamp moves with it: the land step
# reads a stamp dated before the holding's date as stale (board-lib.sh
# bl_rebriefed_round) and would stop reading the worker's session.
# again_from <dispatched> <rebriefed>: the first re-brief dated in the past,
# then the second one, today.
again_from() {
    jq -c --arg d "$1" '.dispatched = $d' "$ST/rows/plugin-api.json" >"$T/r" && mv "$T/r" "$ST/rows/plugin-api.json"
    jq -c --arg a "$2" '.opened = "2026-01-01T09:00:00Z" | .rebriefed = $a' "$ST/ctx/legs/req_1/work-on" >"$T/k" && mv "$T/k" "$ST/ctx/legs/req_1/work-on"
    printf 'plugin-api' >"$ST/ctx/report_topic"
    run --rebrief >/dev/null 2>&1; RC=$?
    DAY=$(jq -r '.dispatched' "$ST/rows/plugin-api.json")
    AT=$(jq -r '.rebriefed' "$ST/ctx/legs/req_1/work-on")
}
again_from 2026-01-01 2026-01-01T10:00:00Z
eq  "rebrief, report only on a later day: exit 0" 0 "$RC"
if [[ $DAY > 2026-01-01 ]]; then ok "rebrief, report only on a later day: the holding's date moves"; else bad "rebrief, report only on a later day: the holding's date moves" "$DAY"; fi
if [[ ${AT:0:10} < $DAY ]]; then bad "rebrief, report only on a later day: the stamp moves with it" "stamped $AT, dispatched $DAY"; else ok "rebrief, report only on a later day: the stamp moves with it"; fi
# A stamp already older than the holding's date names an earlier dispatch of
# the topic, so it stays stale.
again_from 2026-01-02 2026-01-01T10:00:00Z
eq  "rebrief, report only, a stamp from an earlier dispatch: exit 0" 0 "$RC"
eq  "rebrief, report only, a stamp from an earlier dispatch: left as it is" 2026-01-01T10:00:00Z "$AT"
again_from 2026-01-01 2026-01-01T10:00:00Z
# The same worker is then asked for a fix. Its round is a new session, so it
# gets a new leg again, owned by the session the spent key keeps, and the land
# step reads the round bound to that leg, not the one the stamped key names.
printf 'plugin-api' >"$ST/ctx/report_topic"
jq -c 'del(.report_only)' "$ST/ctx/brief_input.json" >"$ST/b" && mv "$ST/b" "$ST/ctx/brief_input.json"
jq -c '.harness_id = "0a1b2c3d4e5f4a6b8c7d9e0f1a2b3c4d"' "$ST/ctx/legs/req_1/work-on" >"$T/k" && mv "$T/k" "$ST/ctx/legs/req_1/work-on"
: >"$ST/calls.log"
OUT=$(run --rebrief 2>"$T/ro.err"); RC=$?
eq  "rebrief, a fix after report only: exit 0" 0 "$RC"
LEG=$(sed -n 's/^leg=//p' <<<"$OUT")
has "rebrief, a fix after report only: a new leg is opened" "$LEG" ":work-on"
eq  "rebrief, a fix after report only: the holding returns on it" "leg $LEG" "$(row return_path)"
CREATE=$(grep '^koto request create' "$ST/calls.log" | sed 's/.*--with-data //; s/ --requested-by .*//')
eq  "rebrief, a fix after report only: owned by the moved worker's session" issue_12 "$(jq -r '.inputs.owner_run // ""' <<<"$CREATE" 2>/dev/null)"
has "rebrief, a fix after report only: the brief names the fix round" "$(cat "$W/.niwa/dispatch-briefs/plugin-api.md")" "fix-round.sh"
eq  "rebrief, a fix after report only: the worker's identity follows" "0a1b2c3d4e5f4a6b8c7d9e0f1a2b3c4d" \
    "$(jq -r '.harness_id // ""' "$ST/ctx/legs/${LEG%%:*}/work-on" 2>/dev/null)"
for bad in false '"true"' 1 null; do
    reset "$INPUT_WORKON"
    run >/dev/null 2>&1
    printf 'plugin-api' >"$ST/ctx/report_topic"
    jq -c --argjson v "$bad" '.report_only = $v' "$ST/ctx/brief_input.json" >"$ST/b" && mv "$ST/b" "$ST/ctx/brief_input.json"
    : >"$ST/calls.log"
    run --rebrief >/dev/null 2>"$T/ro.err"; RC=$?
    eq  "rebrief, report_only $bad: refused (exit 1)" 1 "$RC"
    has "rebrief, report_only $bad: names the field" "$(cat "$T/ro.err")" "report_only: true or absent"
    lacks "rebrief, report_only $bad: nothing abandoned or opened" "$(calls)" "koto request"
    eq  "rebrief, report_only $bad: the holding keeps its leg" "leg req_1:work-on" "$(row return_path)"
done
fi

if section "work-on" "--rebrief for a fix after the topic was dispatched again with no leg"; then
# A report-only re-brief stamps the leg's key; the topic is then dispatched
# again on a PLAN, which takes no leg, so no later leg supersedes the stamp. A
# fix re-brief naming an issue must not take the stamped leg: its owner is the
# earlier dispatch's run, and fix-round.sh would refuse the new worker's round
# as another run's. The stamp is out of effect when it is dated before the
# holding's date, or, inside one day, when its key and the holding name
# different workers.
INPUT_WORKON=$(jq -c '.entry_point = "work-on" | .entry_args = ["#12"]' <<<"$INPUT_DELIVER")
W1_HID=0a1b2c3d4e5f4a6b8c7d9e0f1a2b3c4d W1_DID="0a1b2c3d-""0000-4000-8000-00000000000a"
W2_HID=9f8e7d6c5b4a439281706f5e4d3c2b1a W2_DID="9f8e7d6c-""0000-4000-8000-00000000000b"
# row_identity: the holding read back with the identity kept beside it, as
# state-holding.sh --read prints it.
row_identity() {
    jq -c --slurpfile i "$ST/identity/plugin-api.json" '.identity = $i[0]' "$ST/rows/plugin-api.json" >"$T/r" && mv "$T/r" "$ST/rows/plugin-api.json"
}
# moved_off: a /work-on worker on leg req_1, moved to the message path by a
# report-only re-brief today.
moved_off() {
    reset "$INPUT_WORKON"
    export NIWA_HELP=json NIWA_HID=$W1_HID NIWA_DID=$W1_DID NIWA_INST="ws+$NIWA_NAME"
    run >/dev/null 2>&1
    row_identity
    printf 'plugin-api' >"$ST/ctx/report_topic"
    jq -c '.child = "issue_12" | .opened = "2026-01-01T09:00:00Z"' "$ST/ctx/legs/req_1/work-on" >"$T/k" && mv "$T/k" "$ST/ctx/legs/req_1/work-on"
    jq -c '.report_only = true' "$ST/ctx/brief_input.json" >"$ST/b" && mv "$ST/b" "$ST/ctx/brief_input.json"
    run --rebrief >/dev/null 2>&1
    jq -c 'del(.report_only)' "$ST/ctx/brief_input.json" >"$ST/b" && mv "$ST/b" "$ST/ctx/brief_input.json"
}
# on_plan <case>: the topic's holding ends and it is dispatched again on a PLAN.
on_plan() {
    rm -f "$ST/rows/plugin-api.json" "$ST/ctx/report_topic"; printf '[]' >"$ST/sessions.json"
    jq -c '.entry_args = ["docs/plans/PLAN-plugin-api.md"]' "$ST/ctx/brief_input.json" >"$ST/b" && mv "$ST/b" "$ST/ctx/brief_input.json"
    export NIWA_HID=$W2_HID NIWA_DID=$W2_DID
    run >/dev/null 2>&1
    eq  "$1: dispatched again, on the message path" "dispatched message" "$(row dispatch_status) $(row return_path)"
}
# fix_rebrief: the fix re-brief naming an issue; OWNER is the new leg's.
fix_rebrief() {
    printf 'plugin-api' >"$ST/ctx/report_topic"
    jq -c '.entry_args = ["#34"]' "$ST/ctx/brief_input.json" >"$ST/b" && mv "$ST/b" "$ST/ctx/brief_input.json"
    : >"$ST/calls.log"
    run --rebrief >"$T/o" 2>"$T/e"; RC=$?
    OWNER=$(grep '^koto request create' "$ST/calls.log" | sed 's/.*--with-data //; s/ --requested-by .*//' | jq -r '.inputs.owner_run // ""' 2>/dev/null)
}
moved_off
on_plan "a stamp from an earlier day"
jq -c '.rebriefed = "2026-01-01T10:00:00Z"' "$ST/ctx/legs/req_1/work-on" >"$T/k" && mv "$T/k" "$ST/ctx/legs/req_1/work-on"
fix_rebrief
eq  "a stamp from an earlier day: the fix re-brief goes out, exit 0" 0 "$RC"
eq  "a stamp from an earlier day: the earlier run owns nothing" "" "$OWNER"
eq  "a stamp from an earlier day: as with no stamp, the worker reports by message" message "$(row return_path)"
moved_off
on_plan "a stamp from the same day"
row_identity
fix_rebrief
eq  "a stamp from the same day, another worker: the fix re-brief goes out, exit 0" 0 "$RC"
eq  "a stamp from the same day, another worker: the earlier run owns nothing" "" "$OWNER"
eq  "a stamp from the same day, another worker: the worker reports by message" message "$(row return_path)"
# The same worker, never dispatched again: the stamp is in effect.
moved_off
fix_rebrief
eq  "a current stamp: the fix re-brief goes out, exit 0" 0 "$RC"
eq  "a current stamp: the new leg names the worker's run" issue_12 "$OWNER"
unset NIWA_HELP NIWA_HID NIWA_DID NIWA_INST
fi

if section "work-on" "a leg-bound /work-on worker re-dispatched on a PLAN: the spent request is abandoned"; then
# open_leg gives a /work-on worker on a PLAN path no leg. A request still open
# under the topic is abandoned all the same, so a re-leg that lands on the
# message path never leaves the spent leg open with nothing to resolve it.
INPUT_WORKON=$(jq -c '.entry_point = "work-on" | .entry_args = ["#12"]' <<<"$INPUT_DELIVER")
reset "$INPUT_WORKON"
run >/dev/null 2>&1
printf 'plugin-api' >"$ST/ctx/report_topic"
jq -c '.entry_args = ["docs/plans/PLAN-plugin-api.md"]' "$ST/ctx/brief_input.json" >"$ST/b" && mv "$ST/b" "$ST/ctx/brief_input.json"
jq -nc '{requests: [{request_id: "req_1", coordinator_of_record: "coordinate-plugin-api", request_state: "open"}]}' >"$ST/open_requests.json"
: >"$ST/calls.log"
OUT=$(run --rebrief 2>"$T/plan.err"); RC=$?
eq  "rebrief, /work-on on a PLAN: exit 0" 0 "$RC"
eq  "rebrief, /work-on on a PLAN: the holding is on the message path" message "$(row return_path)"
has "rebrief, /work-on on a PLAN: the spent request is abandoned" "$(calls)" "koto request abandon-request req_1"
lacks "rebrief, /work-on on a PLAN: no request opened" "$(calls)" "koto request create"
lacks "rebrief, /work-on on a PLAN: prints no leg" "$OUT" "leg="
rm -f "$ST/open_requests.json"
fi

if section "deliver" "--rebrief from the importing run"; then
# A leg reconcile found unwatchable after an import (reconcile-legs.sh): the
# holding reports by message from then on, and the importing run re-briefs
# the worker, whose brief names that run as its dispatcher.
reset "$INPUT_DELIVER"
run >/dev/null 2>&1
jq -c '.return_path = "message"' "$ST/rows/plugin-api.json" >"$ST/r" && mv "$ST/r" "$ST/rows/plugin-api.json"
printf 'plugin-api' >"$ST/ctx/report_topic"
(cd "$W/inst" && bash "$S" --session coordinate-roadmap-plugin-system-20261024T090000Z --rebrief) >/dev/null 2>&1
eq  "unwatchable: the importing run re-briefs the worker" 0 "$?"
B=$(cat "$W/.niwa/dispatch-briefs/plugin-api.md")
has "unwatchable: Reporting resolves the importing run" "$B" 'resolve-coordinator.sh" coordinate-roadmap-plugin-system-20261024T090000Z`'
has "unwatchable: the report step names it" "$B" '--dispatcher coordinate-roadmap-plugin-system-20261024T090000Z`'
lacks "unwatchable: no link step" "$B" "link-dispatcher.sh"
fi

# --- a review-level bound ---------------------------------------------------------------------------------

if section "deliver" "a review-level bound"; then
#
# The brief and the dispatch prompt name the same command, the bound's flags
# before --koto-leg; the holding's mode stays without them, so a re-brief,
# which rebuilds run_mode from that cell and keeps review_level, gives them
# once.

reset "$(printf '%s' "$INPUT_DELIVER" | jq -c '.review_level = {"floor": "standard", "ceiling": "full"}')"
run >/dev/null 2>&1; RC=$?
eq  "review level: dispatched, exit 0" 0 "$RC"
RL_INV='`/shirabe:deliver plugin-api --auto --no-merge --review-floor=standard --review-ceiling=full --koto-leg=req_1:deliver'
has "review level: the prompt carries the bound before the leg, then the fleet" "$(cat "$ST/prompt")" "$RL_INV --fleet=$FLEET_FIXED\`"
has "review level: the brief names the same command, without the fleet" "$(cat "$W/.niwa/dispatch-briefs/plugin-api.md")" "$RL_INV\`"
eq  "review level: the holding's mode leaves the bound out" "--auto --no-merge" "$(row mode)"
printf 'plugin-api' >"$ST/ctx/report_topic"
: >"$ST/calls.log"
run --rebrief >/dev/null 2>&1; RC=$?
eq  "review level: rebrief, exit 0" 0 "$RC"
B=$(cat "$W/.niwa/dispatch-briefs/plugin-api.md")
has "review level: rebrief keeps the bound" "$B" '`/shirabe:deliver plugin-api --auto --no-merge --review-floor=standard --review-ceiling=full`'
eq  "review level: rebrief gives each flag once" 1 "$(printf '%s\n' "$B" | grep -o -- '--review-floor=' | wc -l | tr -d ' ')"
eq  "review level: rebrief, the holding's mode still leaves it out" "--auto --no-merge" "$(row mode)"
reset "$(printf '%s' "$INPUT_DELIVER" | jq -c '.review_level = {"floor": "full", "ceiling": "light"}')"
run >/dev/null 2>&1; RC=$?
eq  "review level: a floor above the ceiling is refused, exit 1" 1 "$RC"
eq  "review level: refused, nothing written or launched" "" "$(grep -E '^niwa dispatch|record write|koto request' "$ST/calls.log")"
fi

# --- --releg: a leg spent before the worker reported -------------------------------------------------------

# A scope worker dispatched on leg req_1:scope; its leg is cancelled before
# it reports. --releg opens req_2 for the same holding, keeps the worker.
spent() { # spent <disposition> <result_source>: koto's view of req_1
    jq -nc --arg d "$1" --arg s "$2" '{request_id: "req_1", request_state: (if $d == "open" then "open" else "closed" end),
        legs: {scope: {name: "scope", disposition: $d, result: (if $s == "" then null else {status: "failure"} end),
               result_source: (if $s == "" then null else $s end)}}}' >"$ST/request_get.json"
}
if section "scope" "--releg: a leg spent before the worker reported"; then
reset "$INPUT_SCOPE"
run >/dev/null 2>&1
printf 'plugin-api' >"$ST/ctx/report_topic"
rm -f "$ST/ctx/coord/pick.json"
spent resolved explicit
printf '{"requests":[{"request_id":"req_1","coordinator_of_record":"coordinate-plugin-api","request_state":"open"}]}\n' >"$ST/open_requests.json"
: >"$ST/calls.log"
OUT=$(run --releg 2>"$ST/err"); RC=$?
eq  "releg: a cancelled leg is replaced, exit 0" 0 "$RC"
has "releg: prints the brief" "$OUT" "brief=$W/.niwa/dispatch-briefs/plugin-api.md"
has "releg: prints the new leg" "$OUT" "leg=req_2:scope"
has "releg: prints the worker's session to message" "$OUT" "session=$NIWA_NAME"
eq  "releg: the holding is on the new leg" "leg req_2:scope" "$(row return_path)"
eq  "releg: the holding stays dispatched" dispatched "$(row dispatch_status)"
eq  "releg: its entry point stays" scope "$(row entry_point)"
has "releg: the spent request is abandoned" "$(calls)" "koto request abandon-request req_1"
has "releg: the new leg pins the same inputs" "$(calls)" '"name":"scope","role":"scope","template":"scope.md","inputs":{"TOPIC":"plugin-api"}'
eq  "releg: no launch, the worker is kept" 0 "$(grep -c '^niwa dispatch' "$ST/calls.log")"
has "releg: the brief names the new leg" "$(cat "$W/.niwa/dispatch-briefs/plugin-api.md")" "--koto-leg=req_2:scope"
reset "$INPUT_SCOPE"; run >/dev/null 2>&1; printf 'plugin-api' >"$ST/ctx/report_topic"
spent resolved refused; : >"$ST/calls.log"
run --releg >/dev/null 2>&1; eq "releg: a leg refused at preflight is replaced" 0 "$?"
eq  "releg: refused: the holding is on the new leg" "leg req_2:scope" "$(row return_path)"
has "releg: refused: the new leg pins the same inputs" "$(calls)" '"inputs":{"TOPIC":"plugin-api"}'
reset "$INPUT_SCOPE"; run >/dev/null 2>&1; printf 'plugin-api' >"$ST/ctx/report_topic"
jq -nc '{request_id: "req_1", request_state: "closed", legs: {scope: {name: "scope", disposition: "open", bound_child: null, result: null, result_source: null}}}' >"$ST/request_get.json"
: >"$ST/calls.log"
run --releg >/dev/null 2>&1; eq "releg: a leg left open on a closed request is spent, and replaced" 0 "$?"
reset "$INPUT_SCOPE"; run >/dev/null 2>&1; printf 'plugin-api' >"$ST/ctx/report_topic"
jq -nc '{request_id: "req_1", request_state: "closed", legs: {scope: {name: "scope", disposition: "resolved", result: {status: "success"}, result_source: "explicit"}}}' >"$ST/request_get.json"
: >"$ST/calls.log"
run --releg >/dev/null 2>&1; eq "releg: a leg resolved by hand as a success isn't spent early: exit 9" 9 "$?"
eq  "releg: nothing written for it" "" "$(grep -E 'record write|koto request create' "$ST/calls.log")"
reset "$INPUT_SCOPE"; run >/dev/null 2>&1; printf 'plugin-api' >"$ST/ctx/report_topic"
rm -f "$ST/request_get.json"; : >"$ST/calls.log"
run --releg >/dev/null 2>&1; eq "releg: a leg koto no longer has (missing) is replaced" 0 "$?"
reset "$INPUT_SCOPE"; run >/dev/null 2>&1; printf 'plugin-api' >"$ST/ctx/report_topic"
spent open ""; : >"$ST/calls.log"
ERR=$(run --releg 2>&1 >/dev/null); RC=$?
eq  "releg: an open leg isn't spent: exit 9" 9 "$RC"
has "releg: and says so" "$ERR" "still open"
eq  "releg: nothing written or opened" "" "$(grep -E 'record write|koto request create|abandon' "$ST/calls.log")"
spent resolved promoted; : >"$ST/calls.log"
run --releg >/dev/null 2>&1; eq "releg: a promoted result is the worker's report: exit 9" 9 "$?"
eq  "releg: nothing written for a promoted result" "" "$(grep -E 'record write|koto request create' "$ST/calls.log")"
# The owner answered origin_hold (shirabe#2682): accept keeps the promoted
# result the worker's report; refuse lets the unit go out on a new leg.
jq -c '.origin_answer = "accept"' "$ST/ctx/legs/req_1/scope" >"$ST/k" && mv "$ST/k" "$ST/ctx/legs/req_1/scope"
: >"$ST/calls.log"
run --releg >/dev/null 2>&1; eq "releg: a promoted result the owner accepted is still the report: exit 9" 9 "$?"
jq -c '.origin_answer = "refuse"' "$ST/ctx/legs/req_1/scope" >"$ST/k" && mv "$ST/k" "$ST/ctx/legs/req_1/scope"
printf '{"requests":[{"request_id":"req_1","coordinator_of_record":"coordinate-plugin-api","request_state":"open"}]}\n' >"$ST/open_requests.json"
: >"$ST/calls.log"
OUT=$(run --releg 2>"$ST/err"); RC=$?
eq  "releg: a promoted result the owner refused is replaced, exit 0" 0 "$RC"
has "releg: refused origin: prints the new leg" "$OUT" "leg=req_2:scope"
eq  "releg: refused origin: the holding is on the new leg" "leg req_2:scope" "$(row return_path)"
# A result handed over to a successor (shirabe#2681 review): the successor's
# id is taken from it only when it is the delegate's. leg-origin.sh can't
# confirm a key that kept no id, so --releg refuses until the owner accepts.
HOID=c0ffee00777788889999aaaabbbbcccc
reset "$INPUT_SCOPE"; run >/dev/null 2>&1; printf 'plugin-api' >"$ST/ctx/report_topic"
jq -nc --arg h "$HOID" '{request_id: "req_1", request_state: "closed", legs: {scope: {name: "scope", disposition: "resolved", result_source: "promoted",
    result: {status: "success", payload: {outcome: "handed_over", successor: "plugin-api-next", successor_id: $h}}}}}' >"$ST/request_get.json"
jq -c 'del(.harness_id, .origin_answer)' "$ST/ctx/legs/req_1/scope" >"$ST/k" && mv "$ST/k" "$ST/ctx/legs/req_1/scope"
: >"$ST/calls.log"
ERR=$(run --releg 2>&1 >/dev/null); RC=$?
eq  "releg: a handover not confirmed as the delegate's: exit 9" 9 "$RC"
has "releg: ... saying the successor waits on the owner" "$ERR" "not confirmed as the delegate's"
eq  "releg: ... nothing written or opened" "" "$(grep -E 'record write|koto request create|abandon' "$ST/calls.log")"
lacks "releg: ... the successor's id printed nowhere" "$ERR" "$HOID"
jq -c '.origin_answer = "accept"' "$ST/ctx/legs/req_1/scope" >"$ST/k" && mv "$ST/k" "$ST/ctx/legs/req_1/scope"
printf '{"requests":[{"request_id":"req_1","coordinator_of_record":"coordinate-plugin-api","request_state":"open"}]}\n' >"$ST/open_requests.json"
: >"$ST/calls.log"
OUT=$(run --releg 2>"$ST/err"); RC=$?
eq  "releg: the owner accepted the handover: the successor's leg opens, exit 0" 0 "$RC"
has "releg: ... naming the successor" "$OUT" "successor=plugin-api-next"
eq  "releg: ... its key holding the successor's id" "$HOID" "$(jq -r '.harness_id // ""' "$ST/ctx/legs/req_2/scope" 2>/dev/null)"
# With no linked pull request the liveness read is not asked, as before.
reset "$INPUT_SCOPE"; run >/dev/null 2>&1; printf 'plugin-api' >"$ST/ctx/report_topic"
spent resolved refused; printf '[]\n' >"$ST/sessions.json"; : >"$ST/calls.log"
run --releg >/dev/null 2>&1; eq "releg: no pull request, a spent leg is replaced as before whatever the listing reads" 0 "$?"
reset "$INPUT_DELIVER"; jq -c '.entry_point = "charter" | .entry_args = ["q"]' "$ST/ctx/brief_input.json" >"$ST/b" && mv "$ST/b" "$ST/ctx/brief_input.json"
run >/dev/null 2>&1; printf 'plugin-api' >"$ST/ctx/report_topic"
run --releg >/dev/null 2>&1; eq "releg: a message-path holding has no leg to replace: exit 9" 9 "$?"
run --releg --rebrief >/dev/null 2>&1; eq "releg and rebrief together: usage" 2 "$?"
reset "$INPUT_SCOPE"; run >/dev/null 2>&1; printf 'plugin-api' >"$ST/ctx/report_topic"
jq -c '.entry_point = "charter"' "$ST/rows/plugin-api.json" >"$ST/r" && mv "$ST/r" "$ST/rows/plugin-api.json"
spent resolved explicit; : >"$ST/calls.log"
run --releg >/dev/null 2>&1; eq "releg: an entry point that takes no leg has none to replace: exit 9" 9 "$?"
eq  "releg: and nothing written" "" "$(grep -E 'record write|koto request create' "$ST/calls.log")"
fi
if section "scope" "--releg: a holding that links a pull request"; then
# A holding that links a pull request (shirabe#2759): its leg spent early by
# a refused koto init or a retired batch's cancellation is replaced while its
# worker reads live, the Pull request cell kept; gone or unread refuses, and
# every other leg state still refuses.
PR9="[#9](https://github.com/acme/widgets/pull/9)"
linked() { # linked <disposition> <result_source>: a dispatched holding linking #9, its leg as given
    reset "$INPUT_SCOPE"; run >/dev/null 2>&1; printf 'plugin-api' >"$ST/ctx/report_topic"
    jq -c --arg p "$PR9" '.pull_request = $p' "$ST/rows/plugin-api.json" >"$ST/r" && mv "$ST/r" "$ST/rows/plugin-api.json"
    spent "$1" "$2"
    printf '{"requests":[{"request_id":"req_1","coordinator_of_record":"coordinate-plugin-api","request_state":"open"}]}\n' >"$ST/open_requests.json"
    : >"$ST/calls.log"
}
for src in refused explicit; do
    linked resolved "$src"
    OUT=$(run --releg 2>"$ST/err"); RC=$?
    eq  "releg linked [$src]: a spent leg whose worker reads live is replaced, exit 0" 0 "$RC"
    has "releg linked [$src]: ... prints the new leg" "$OUT" "leg=req_2:scope"
    eq  "releg linked [$src]: ... the holding is on the new leg" "leg req_2:scope" "$(row return_path)"
    eq  "releg linked [$src]: ... the Pull request cell is unchanged" "$PR9" "$(row pull_request)"
    eq  "releg linked [$src]: ... no launch, the worker is kept" 0 "$(grep -c '^niwa dispatch' "$ST/calls.log")"
    linked resolved "$src"; printf '[]\n' >"$ST/sessions.json"
    ERR=$(run --releg 2>&1 >/dev/null); RC=$?
    eq  "releg linked [$src]: a worker gone: exit 9" 9 "$RC"
    has "releg linked [$src]: ... says the worker is gone" "$ERR" "its worker is gone"
    eq  "releg linked [$src]: ... nothing written or opened" "" "$(grep -E 'record write|koto request create|abandon' "$ST/calls.log")"
    linked resolved "$src"; export NIWA_LIST_FAIL=1
    ERR=$(run --releg 2>&1 >/dev/null); RC=$?
    unset NIWA_LIST_FAIL
    eq  "releg linked [$src]: a listing that fails (unknown): exit 9" 9 "$RC"
    has "releg linked [$src]: ... says the worker could not be read" "$ERR" "could not be read"
    eq  "releg linked [$src]: ... nothing written or opened" "" "$(grep -E 'record write|koto request create|abandon' "$ST/calls.log")"
done
linked resolved refused; left_row being-made | jq -sc . >"$ST/sessions.json"
ERR=$(run --releg 2>&1 >/dev/null); RC=$?
eq  "releg linked: an instance still being made: exit 9" 9 "$RC"
has "releg linked: ... says so" "$ERR" "niwa is still making an instance for it"
linked abandoned ""
run --releg >/dev/null 2>&1; eq "releg linked: an abandoned leg whose worker reads live is replaced, exit 0" 0 "$?"
eq  "releg linked: ... the Pull request cell is unchanged" "$PR9" "$(row pull_request)"
linked resolved promoted
run --releg >/dev/null 2>&1; eq "releg linked: a promoted result is the worker's report: exit 9" 9 "$?"
eq  "releg linked: ... nothing written" "" "$(grep -E 'record write|koto request create|abandon' "$ST/calls.log")"
linked resolved promoted
jq -c '.origin_answer = "refuse"' "$ST/ctx/legs/req_1/scope" >"$ST/k" && mv "$ST/k" "$ST/ctx/legs/req_1/scope"
run --releg >/dev/null 2>&1; eq "releg linked: a promoted result the owner refused still refuses with a pull request: exit 9" 9 "$?"
linked open ""
ERR=$(run --releg 2>&1 >/dev/null); RC=$?
eq  "releg linked: an open leg: exit 9" 9 "$RC"
has "releg linked: ... saying the leg is open" "$ERR" "is open"
eq  "releg linked: ... nothing written or opened" "" "$(grep -E 'record write|koto request create|abandon' "$ST/calls.log")"
linked open ""
jq -nc '{request_id: "req_1", request_state: "open", legs: {scope: {name: "scope", disposition: "open", bound_child: "scope-plugin-api", result: null, result_source: null}}}' >"$ST/request_get.json"
run --releg >/dev/null 2>&1; eq "releg linked: a bound leg: exit 9" 9 "$?"
linked resolved explicit
jq -nc '{request_id: "req_1", request_state: "closed", legs: {scope: {name: "scope", disposition: "resolved", result: {status: "success"}, result_source: "explicit"}}}' >"$ST/request_get.json"
run --releg >/dev/null 2>&1; eq "releg linked: a hand-made success: exit 9" 9 "$?"
eq  "releg linked: ... nothing written" "" "$(grep -E 'record write|koto request create|abandon' "$ST/calls.log")"
fi

# --- --rebrief of a waiting unit ----------------------------------------------------------------------------

# A scope worker on leg req_1:scope stopped at its waiting terminal: its
# promoted result is the recorded waiting payload, its question Q1. The
# worker's-identity section uses it too, so it's set up outside both.
WL="$HERE/testdata/waiting-leg"
Q1=5b0e7a52-w/4
waiting_leg() { # waiting_leg open|closed: req_1's view and Q1's history
    jq -c '.request_id = "req_1" | .legs = {scope: (.legs["work-on"] | .name = "scope")}' "$WL/request.json" >"$ST/request_get.json"
    mkdir -p "$ST/history/${Q1%/*}"
    cp "$WL/history-$1.json" "$ST/history/$Q1.json"
    printf '{"requests":[{"request_id":"req_1","coordinator_of_record":"coordinate-plugin-api","request_state":"open"}]}\n' >"$ST/open_requests.json"
}
if section "scope" "--rebrief of a waiting unit"; then
reset "$INPUT_SCOPE"
run >/dev/null 2>&1
printf 'plugin-api' >"$ST/ctx/report_topic"
waiting_leg open
cp "$W/.niwa/dispatch-briefs/plugin-api.md" "$T/brief-before.md"
: >"$ST/calls.log"
ERR=$(run --rebrief 2>&1 >/dev/null); RC=$?
eq  "waiting: a question still open: exit 9" 9 "$RC"
has "  ... saying the unit waits on it" "$ERR" "waits on question $Q1"
has "  ... koto's history was read" "$(calls)" "koto decisions history $Q1"
eq  "  ... nothing written, opened or abandoned" "" "$(grep -E 'record write|koto request create|abandon' "$ST/calls.log")"
eq  "  ... the holding keeps its leg" "leg req_1:scope" "$(row return_path)"
cmp -s "$T/brief-before.md" "$W/.niwa/dispatch-briefs/plugin-api.md" && ok "  ... and the brief is untouched" \
    || bad "  ... and the brief is untouched" "the brief changed"
waiting_leg closed
: >"$ST/calls.log"
OUT=$(run --rebrief 2>"$ST/err"); RC=$?
eq  "answered: once closed, the unit runs again: exit 0" 0 "$RC"
has "  ... on a new leg" "$OUT" "leg=req_2:scope"
eq  "  ... the holding is on it" "leg req_2:scope" "$(row return_path)"
eq  "  ... and stays dispatched" dispatched "$(row dispatch_status)"
eq  "  ... no launch: the worker is kept" 0 "$(grep -c '^niwa dispatch' "$ST/calls.log")"
B=$(cat "$W/.niwa/dispatch-briefs/plugin-api.md")
has "  ... the brief names the new leg" "$B" "--koto-leg=req_2:scope"
has "  ... and the answered question" "$B" "This invocation continues your waiting run: question \`$Q1\`, which you raised, has been answered."
reset "$INPUT_SCOPE"; run >/dev/null 2>&1; printf 'plugin-api' >"$ST/ctx/report_topic"
waiting_leg open
echo 1 >"$ST/history.rc"; : >"$ST/calls.log"
ERR=$(run --rebrief 2>&1 >/dev/null); RC=$?
eq  "waiting: a history koto can't read: exit 2" 2 "$RC"
has "  ... saying so" "$ERR" "cannot read the history of question $Q1"
eq  "  ... nothing written, opened or abandoned" "" "$(grep -E 'record write|koto request create|abandon' "$ST/calls.log")"
rm -f "$ST/history.rc"
reset "$INPUT_SCOPE"; run >/dev/null 2>&1; printf 'plugin-api' >"$ST/ctx/report_topic"
jq -c --arg q "$Q1" '.answered_question = $q' "$ST/ctx/brief_input.json" >"$ST/b" && mv "$ST/b" "$ST/ctx/brief_input.json"
run --rebrief >/dev/null 2>&1; RC=$?
eq  "an input's own answered_question: a plain re-brief, exit 0" 0 "$RC"
lacks "  ... and the brief names no answered question" "$(cat "$W/.niwa/dispatch-briefs/plugin-api.md")" "continues your waiting run"
# The one identity shape: a raiser's session id may hold `.` and `_`, and such
# a question holds the unit like any other.
reset "$INPUT_SCOPE"; run >/dev/null 2>&1; printf 'plugin-api' >"$ST/ctx/report_topic"
waiting_leg open
Q2=scope-plugin_api.v2/12
jq -c --arg q "$Q2" '.legs.scope.result.payload.question = $q' "$ST/request_get.json" >"$ST/r" && mv "$ST/r" "$ST/request_get.json"
mkdir -p "$ST/history/${Q2%/*}"
cp "$WL/history-open.json" "$ST/history/$Q2.json"
ERR=$(run --rebrief 2>&1 >/dev/null); RC=$?
eq  "identity: a raiser name with . and _ is read as a question: exit 9" 9 "$RC"
has "  ... waiting on it" "$ERR" "waits on question $Q2"
fi

# --- send_execution: a scoping-ahead holding sent its execution ------------------------------------------

log_pick() { # log_pick <choice> <unit>: the session log's latest entry into pick and its evidence
    mkdir -p "$ST/session"
    { printf '{"schema_version":1,"workflow":"coord","created_at":"2026-09-26T10:00:00.000Z"}\n'
      jq -nc '{seq: 1, timestamp: "2026-09-26T10:01:00.000Z", type: "transitioned", payload: {from: "pick_facts", to: "pick"}}'
      jq -nc --arg c "$1" --arg u "$2" '{seq: 2, timestamp: "2026-09-26T10:02:00.000Z", type: "evidence_submitted", payload: {state: "pick", fields: {choice: $c, unit: $u}}}'
    } >"$ST/session/koto-coord.state.jsonl"
}
INPUT_EXEC=$(printf '%s' "$INPUT_DELIVER" | jq -c '.entry_point = "execute" | .entry_args = ["docs/plans/PLAN-plugin-api.md"] | .phase = "executing"')
if section "scope execute" "send_execution: a scoping holding sent its execution"; then
reset "$(printf '%s' "$INPUT_SCOPE" | jq -c '.phase = "scoping-ahead"')"
run >/dev/null 2>&1
eq  "send_execution: the scoping holding starts scoping ahead" scoping-ahead "$(row phase)"
printf '%s' "$INPUT_EXEC" >"$ST/ctx/brief_input.json"
log_pick send_execution plugin-api
: >"$ST/calls.log"
OUT=$(run 2>"$ST/err"); RC=$?
eq  "send_execution: exit 0" 0 "$RC"
lacks "send_execution: never already-dispatched" "$OUT" "already-dispatched"
has "send_execution: prints the brief" "$OUT" "brief=$W/.niwa/dispatch-briefs/plugin-api.md"
eq  "send_execution: phase executing" executing "$(row phase)"
eq  "send_execution: entry point execute" execute "$(row entry_point)"
eq  "send_execution: mode from the execution's input" "--auto" "$(row mode)"
eq  "send_execution: a new leg for /execute" "leg req_2:execute" "$(row return_path)"
eq  "send_execution: the unit is kept" "Feature 2: the plugin API" "$(row unit)"
has "send_execution: the leg pins the plan slug" "$(calls)" '"inputs":{"PLAN_SLUG":"plugin-api"}'
eq  "send_execution: nothing launched" 0 "$(grep -c '^niwa dispatch' "$ST/calls.log")"
has "send_execution: the brief is the execution's" "$(cat "$W/.niwa/dispatch-briefs/plugin-api.md")" "/shirabe:execute docs/plans/PLAN-plugin-api.md"
lacks "send_execution: on a leg, the brief carries no link command" "$(cat "$W/.niwa/dispatch-briefs/plugin-api.md")" "--dispatched-by"
# The same worker takes its execution, so its identity follows it to the new
# leg (shirabe#2678).
reset "$(printf '%s' "$INPUT_SCOPE" | jq -c '.phase = "scoping-ahead"')"
export NIWA_HID=0a1b2c3d4e5f4a6b8c7d9e0f1a2b3c4d NIWA_DID=disp.w7.0002
run >/dev/null 2>&1
unset NIWA_HID NIWA_DID
printf '%s' "$INPUT_EXEC" >"$ST/ctx/brief_input.json"
log_pick send_execution plugin-api
run >/dev/null 2>&1
eq  "send_execution: the worker's ids are carried to the execution's leg" "0a1b2c3d4e5f4a6b8c7d9e0f1a2b3c4d disp.w7.0002" \
    "$(jq -r '"\(.harness_id) \(.dispatch_id)"' "$ST/ctx/legs/req_2/execute")"
fi

if section "work-on" "send_execution to the message path"; then
# An execution whose entry point takes no leg here (/work-on given a PLAN)
# goes to the message path, and its brief names the run for Reporting, with
# no link step.
reset "$(printf '%s' "$INPUT_SCOPE" | jq -c '.phase = "scoping-ahead"')"; run >/dev/null 2>&1
printf '%s' "$INPUT_DELIVER" | jq -c '.entry_point = "work-on" | .entry_args = ["docs/plans/PLAN-plugin-api.md"] | .phase = "executing"' >"$ST/ctx/brief_input.json"
log_pick send_execution plugin-api; : >"$ST/calls.log"
run >/dev/null 2>"$ST/err"; eq "send_execution to the message path: exit 0" 0 "$?"
eq  "send_execution to the message path: the holding reports by message" message "$(row return_path)"
B=$(cat "$W/.niwa/dispatch-briefs/plugin-api.md")
has "send_execution to the message path: Reporting resolves the run" "$B" 'resolve-coordinator.sh" coord`'
has "send_execution to the message path: the report step names it" "$B" 'render-result.sh" --session <your session> --dispatcher coord`'
lacks "send_execution to the message path: no link step" "$B" "link-dispatcher.sh"
fi

if section "scope execute" "send_execution refused"; then
reset "$(printf '%s' "$INPUT_SCOPE" | jq -c '.phase = "scoping-ahead"')"; run >/dev/null 2>&1
printf '%s' "$INPUT_EXEC" >"$ST/ctx/brief_input.json"; log_pick dispatch plugin-api; : >"$ST/calls.log"
eq  "a pick that isn't send_execution: already-dispatched, nothing changed" already-dispatched "$(run 2>/dev/null)"
eq  "and the holding still scoping ahead" scoping-ahead "$(row phase)"
log_pick send_execution another-topic; : >"$ST/calls.log"
eq  "a send_execution pick for another unit: already-dispatched" already-dispatched "$(run 2>/dev/null)"
log_pick send_execution plugin-api
jq -nc '{request_id: "req_1", request_state: "open", legs: {scope: {name: "scope", disposition: "open", bound_child: "scope-plugin-api", result: null, result_source: null}}}' >"$ST/request_get.json"
: >"$ST/calls.log"
run >/dev/null 2>&1; eq "send_execution while the worker is still attached to its scoping leg: exit 9" 9 "$?"
eq  "and nothing written" "" "$(grep -E 'record write|koto request create|abandon' "$ST/calls.log")"
echo 1 >"$ST/request_get.rc"; : >"$ST/calls.log"
run >/dev/null 2>&1; eq "send_execution when the scoping leg can't be read: exit 2" 2 "$?"
eq  "and nothing written or abandoned" "" "$(grep -E 'record write|koto request create|abandon' "$ST/calls.log")"
rm -f "$ST/request_get.rc" "$ST/request_get.json"
printf '%s' "$INPUT_SCOPE" | jq -c '.phase = "scoping-ahead"' >"$ST/ctx/brief_input.json"; : >"$ST/calls.log"
run >/dev/null 2>&1; eq "send_execution with the scoping brief again: refused, exit 1" 1 "$?"
eq  "and nothing written" "" "$(grep -E 'record write|koto request create' "$ST/calls.log")"
fi

# --- a lock left with no pid ---------------------------------------------------------------------------

if section "" "a lock left with no pid"; then
reset "$INPUT_DELIVER"
mkdir -p "$W/.niwa/dispatch-briefs/.plugin-api.lock"
ERR=$(run 2>&1 >/dev/null); RC=$?
eq  "pid-less lock, fresh: exit 7" 7 "$RC"
has "pid-less lock, fresh: says no pid" "$ERR" "pid not yet written"
touch -t 200001010000 "$W/.niwa/dispatch-briefs/.plugin-api.lock"
run >/dev/null 2>&1; RC=$?
eq  "pid-less lock, over a minute old: taken over" 0 "$RC"
fi

# --- the lock file ------------------------------------------------------------------------------

if section "" "the lock file"; then
reset "$INPUT_DELIVER"
mkdir -p "$W/.niwa/dispatch-briefs"
sleep 30 &
HOLDER=$!
printf '%s\n' "$HOLDER" >"$W/.niwa/dispatch-briefs/.plugin-api.lock"
run >/dev/null 2>&1; RC=$?
eq  "lock file held by a live run: exit 7" 7 "$RC"
kill "$HOLDER" >/dev/null 2>&1
wait "$HOLDER" >/dev/null 2>&1
run >/dev/null 2>&1; RC=$?
eq  "lock file, its owner gone: taken over" 0 "$RC"
[ -e "$W/.niwa/dispatch-briefs/.plugin-api.lock" ] && bad "lock file: released after the run" "" || ok "lock file: released after the run"
fi

# --- racing takers ------------------------------------------------------------------------------
#
# Five runs take one topic's lock at once, under a mkdir that reports success
# for a directory that already exists, the way uutils mkdir (Ubuntu 26.04) did
# when it lost the race to create one. The run that gets the lock is held at
# its first record read, so the others all try while it is inside.

if section "" "racing takers"; then
reset "$INPUT_DELIVER"
RACE="$T/race"
rm -rf "$RACE"
mkdir -p "$RACE/bin"
printf '#!/bin/sh\nexec %s -p "$@"\n' "$(command -v mkdir)" >"$RACE/bin/mkdir"
cat >"$RACE/holding.sh" <<EOF
#!/usr/bin/env bash
if [ "\${1-}" = --read ]; then
    : >"$RACE/in.\$\$"
    n=0
    until [ -e "$RACE/release" ] || [ "\$n" -ge 150 ]; do sleep 0.1; n=\$((n + 1)); done
fi
exec "$T/state-holding.sh" "\$@"
EOF
chmod +x "$RACE/bin/mkdir" "$RACE/holding.sh"
PIDS=""
for i in 1 2 3 4 5; do
    (cd "$W/inst" && PATH="$RACE/bin:$PATH" DC_RECORD_HOLDING="$RACE/holding.sh" bash "$S" --session coord >/dev/null 2>&1
     echo "$?" >"$RACE/rc.$i") &
    PIDS="$PIDS $!"
done
n=0
until [ "$(ls "$RACE" | grep -c '^rc\.')" -ge 4 ] || [ "$n" -ge 150 ]; do sleep 0.1; n=$((n + 1)); done
eq  "five runs racing for one topic's lock: exactly one wins" 1 "$(ls "$RACE" | grep -c '^in\.')"
: >"$RACE/release"
# shellcheck disable=SC2086
wait $PIDS
eq  "  ... and the other four exit 7" 4 "$(cat "$RACE"/rc.* | grep -c '^7$')"
fi

# --- the record's script missing -------------------------------------------------------------------------

if section "" "the record's script missing"; then
reset "$INPUT_DELIVER"
ERR=$(cd "$W/inst" && DC_RECORD_HOLDING="$T/absent.sh" bash "$S" --session coord 2>&1 >/dev/null); RC=$?
eq  "no record script: exit 2" 2 "$RC"
has "no record script: says so" "$ERR" "state-holding.sh is not installed"
eq  "no record script: nothing launched" 0 "$(grep -c '^niwa dispatch' "$ST/calls.log")"
fi

# --- the leg keys (PRD R13) ---------------------------------------------------------------------------------

lkey() { cat "$ST/ctx/legs/$1/$2" 2>/dev/null; }
if section "deliver" "the leg keys"; then
reset "$INPUT_DELIVER"
run >/dev/null 2>&1
eq  "legkey: a dispatch on a leg writes its key, open, with the worker, the declaration and the unit" \
    '{"request":"req_1","leg":"deliver","topic":"plugin-api","state":"open","templates":["deliver.md"],"inputs":{"TOPIC":"plugin-api"},"unit":"Feature 2: the plugin API"}' \
    "$(lkey req_1 deliver | jq -c 'del(.opened)')"
eq  "legkey: and the UTC time the leg was opened" true \
    "$(lkey req_1 deliver | jq '.opened | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$")')"
reset "$(printf '%s' "$INPUT_DELIVER" | jq -c '.unit = "Feature (2): the plugin API"')"
printf '%s' "$PICK_ROADMAP" | jq -c '.units[1].unit = "Feature (2)"' >"$ST/ctx/coord/pick.json"
run >/dev/null 2>&1
eq  "legkey: a unit whose tag is outside the cost capture's pattern is left off the key" null "$(lkey req_1 deliver | jq -c .unit)"
reset "$(printf '%s' "$INPUT_DELIVER" | jq -c '.entry_point = "charter" | .entry_args = ["plugin-api"]')"
run >/dev/null 2>&1
eq  "legkey: a message-path dispatch writes none" "" "$(ls "$ST/ctx/legs" 2>/dev/null)"
reset "$INPUT_DELIVER"
export KOTO_LEG_PUT_FAIL=1
run >/dev/null 2>&1; eq "legkey: a key that can't be written stops the dispatch: exit 2" 2 "$?"
eq  "  ... before any holding is written or worker launched" "" "$(grep -E 'record write|^niwa dispatch' "$ST/calls.log")"
unset KOTO_LEG_PUT_FAIL
reset "$INPUT_DELIVER"
NIWA_MODE=fail; export NIWA_MODE
run >/dev/null 2>&1
eq  "legkey: a failed launch's leg reads spent" spent "$(lkey req_1 deliver | jq -r .state)"
fi

if section "scope" "the leg keys: --releg"; then
reset "$INPUT_SCOPE"
run >/dev/null 2>&1
printf 'plugin-api' >"$ST/ctx/report_topic"
rm -f "$ST/ctx/coord/pick.json"
spent resolved explicit
printf '{"requests":[{"request_id":"req_1","coordinator_of_record":"coordinate-plugin-api","request_state":"open"}]}\n' >"$ST/open_requests.json"
run --releg >/dev/null 2>&1
eq  "legkey: --releg marks the spent leg's key replaced" replaced "$(lkey req_1 scope | jq -r .state)"
eq  "  ... and writes the new leg's key open" "open plugin-api" "$(lkey req_2 scope | jq -r '"\(.state) \(.topic)"')"
fi

# --- a leg no holding names (shirabe#1756) ------------------------------------------------------------------
#
# A run that stops after opening its leg and before writing the row that
# names it releases the leg: the request is abandoned, the key marked spent,
# and stderr says what was left. The exit code is the one the stop had.

if section "deliver" "a leg no holding names: a failed holding write"; then
reset "$INPUT_DELIVER"
export RECORD_WRITE_MODE=full
run >/dev/null 2>"$T/unclaimed.err"; RC=$?
ERR=$(cat "$T/unclaimed.err")
eq  "unclaimed: a failed holding write still exits 2" 2 "$RC"
has "  ... the request it opened is abandoned" "$(calls)" "koto request abandon-request req_1"
eq  "  ... and no longer leaves that leg open: its key reads spent" spent "$(lkey req_1 deliver | jq -r .state)"
eq  "  ... no holding is written" "" "$(ls "$ST/rows")"
eq  "  ... no worker is launched" 0 "$(grep -c '^niwa dispatch' "$ST/calls.log")"
has "  ... stderr names the released leg" "$ERR" "released the leg req_1:deliver, which no holding names: its request req_1 is abandoned"
has "  ... and the key it marked" "$ERR" "the leg key for req_1:deliver is marked spent"
# A re-run starts clean: a new request with its key open, the old key spent.
unset RECORD_WRITE_MODE
: >"$ST/calls.log"
run >/dev/null 2>&1; RC=$?
eq  "unclaimed: a re-run dispatches" "0 dispatched" "$RC $(row dispatch_status)"
eq  "  ... on a new leg" "leg req_2:deliver" "$(row return_path)"
eq  "  ... whose key is open" open "$(lkey req_2 deliver | jq -r .state)"
eq  "  ... and the released key stays spent" spent "$(lkey req_1 deliver | jq -r .state)"

reset "$INPUT_DELIVER"
export RECORD_WRITE_MODE=refuse
run >/dev/null 2>&1; RC=$?
eq  "unclaimed: a refused holding write still exits 8" 8 "$RC"
has "  ... and releases the leg" "$(calls)" "koto request abandon-request req_1"
eq  "  ... its key spent" spent "$(lkey req_1 deliver | jq -r .state)"

reset "$INPUT_DELIVER"
export RECORD_WRITE_MODE=full KOTO_ABANDON_FAIL=1
run >/dev/null 2>"$T/unclaimed.err"; RC=$?
eq  "unclaimed: an abandon that fails leaves the exit as it was" 2 "$RC"
has "  ... and says the request stays open" "$(cat "$T/unclaimed.err")" \
    "could not abandon request req_1, which no holding names: it stays open until the next dispatch of plugin-api abandons it"
eq  "  ... the key is marked spent all the same" spent "$(lkey req_1 deliver | jq -r .state)"

reset "$INPUT_DELIVER"
export KOTO_LEG_PUT_FAIL=1
run >/dev/null 2>"$T/unclaimed.err"; RC=$?
eq  "unclaimed: a leg key that can't be written: exit 2" 2 "$RC"
has "  ... the request just created is abandoned" "$(calls)" "koto request abandon-request req_1"
has "  ... and stderr says no key was written" "$(cat "$T/unclaimed.err")" "req_1:deliver has no leg key: none was written"
fi

if section "" "a leg no holding names: the message path"; then
reset "$(printf '%s' "$INPUT_DELIVER" | jq -c '.entry_point = "charter" | .entry_args = ["plugin-api"]')"
export RECORD_WRITE_MODE=full
run >/dev/null 2>"$T/unclaimed.err"; RC=$?
eq  "unclaimed: a message-path dispatch whose write fails: exit 2" 2 "$RC"
lacks "  ... opens and abandons no request" "$(calls)" "koto request"
lacks "  ... and releases nothing" "$(cat "$T/unclaimed.err")" "released"
fi

if section "deliver" "a leg no holding names: a written row and a failed launch"; then
reset "$INPUT_DELIVER"
run >/dev/null 2>&1
lacks "unclaimed: a dispatch whose row is written releases nothing" "$(calls)" "abandon-request"
eq  "  ... its key stays open" open "$(lkey req_1 deliver | jq -r .state)"
reset "$INPUT_DELIVER"
export NIWA_MODE=fail
run >/dev/null 2>&1
eq  "unclaimed: a failed launch abandons its request once" 1 "$(grep -c 'abandon-request req_1' "$ST/calls.log")"
fi

# A --releg whose row write fails: the new request is released, and the
# holding and the old key stay as they were.
if section "scope" "a leg no holding names: --releg"; then
reset "$INPUT_SCOPE"
run >/dev/null 2>&1
printf 'plugin-api' >"$ST/ctx/report_topic"
rm -f "$ST/ctx/coord/pick.json"
spent resolved explicit
printf '{"requests":[{"request_id":"req_1","coordinator_of_record":"coordinate-plugin-api","request_state":"open"}]}\n' >"$ST/open_requests.json"
: >"$ST/calls.log"
export RECORD_WRITE_MODE=full
run --releg >/dev/null 2>&1; RC=$?
eq  "unclaimed: a --releg whose row write fails: exit 2" 2 "$RC"
has "  ... abandons the new request" "$(calls)" "koto request abandon-request req_2"
eq  "  ... marks its key spent" spent "$(lkey req_2 scope | jq -r .state)"
eq  "  ... leaves the old key unreplaced" open "$(lkey req_1 scope | jq -r .state)"
eq  "  ... and the holding on the old leg" "leg req_1:scope" "$(row return_path)"
fi

# --- a re-dispatch's earlier legs (shirabe#1759) -------------------------------------------------------------
#
# A plain dispatch of a topic ends the topic's earlier leg keys still reading
# open once its row names the new leg, as --releg does: each one whose request
# is no longer open is marked replaced. That covers the request this dispatch
# abandons and a key an earlier re-dispatch left open. Another topic's keys,
# keys in any other state, a request still open and one this host doesn't hold
# are left as they are, and nothing here stops the dispatch.

# seed_leg <request> <leg> <topic> <state>: a leg key an earlier dispatch wrote.
seed_leg() {
    mkdir -p "$ST/ctx/legs/$1"
    jq -nc --arg r "$1" --arg l "$2" --arg t "$3" --arg s "$4" \
        '{request: $r, leg: $l, topic: $t, state: $s, templates: ["deliver.md"], inputs: {}}' >"$ST/ctx/legs/$1/$2"
}
# req_view <request> <request_state> <leg> <disposition>: koto's view of it.
req_view() {
    mkdir -p "$ST/requests"
    jq -nc --arg r "$1" --arg s "$2" --arg l "$3" --arg d "$4" \
        '{request_id: $r, request_state: $s, legs: {($l): {name: $l, disposition: $d, bound_child: null}}}' >"$ST/requests/$1.json"
}
# left_state <request> <leg>: the key's state, a key still open as the report has it.
left_state() { lkey "$1" "$2" | jq -r 'if .state == "open" then "still reads open" else .state end'; }

if section "deliver" "a re-dispatch's earlier legs: the request it abandons"; then
reset "$INPUT_DELIVER"
seed_leg req_7 deliver plugin-api open
req_view req_7 closed deliver open
printf '{"requests":[{"request_id":"req_7","coordinator_of_record":"coordinate-plugin-api","request_state":"open"}]}\n' >"$ST/open_requests.json"
run >/dev/null 2>"$T/left.err"; RC=$?
eq  "redispatch: dispatches" "0 dispatched" "$RC $(row dispatch_status)"
has "  ... abandons the earlier request" "$(calls)" "koto request abandon-request req_7"
eq  "  ... the holding is on the new leg" "leg req_1:deliver" "$(row return_path)"
eq  "  ... whose key is open" open "$(lkey req_1 deliver | jq -r .state)"
eq  "  ... and the earlier leg's key is replaced" replaced "$(left_state req_7 deliver)"
has "  ... stderr names the key it marked" "$(cat "$T/left.err")" \
    "the leg key for req_7:deliver, left open by an earlier dispatch of plugin-api, is marked replaced"
fi

if section "deliver" "a re-dispatch's earlier legs: a key left open before"; then
reset "$INPUT_DELIVER"
seed_leg req_7 deliver plugin-api open
req_view req_7 closed deliver open
run >/dev/null 2>"$T/left.err"; RC=$?
eq  "redispatch: a key left open by an earlier re-dispatch: dispatches" "0 dispatched" "$RC $(row dispatch_status)"
lacks "  ... its request is already closed: nothing to abandon" "$(calls)" "abandon-request req_7"
eq  "  ... and its key is replaced" replaced "$(left_state req_7 deliver)"
has "  ... stderr names it" "$(cat "$T/left.err")" "the leg key for req_7:deliver, left open by an earlier dispatch of plugin-api, is marked replaced"
fi

if section "deliver" "a re-dispatch's earlier legs: what it leaves"; then
reset "$INPUT_DELIVER"
seed_leg req_8 deliver other-topic open
req_view req_8 closed deliver open
seed_leg req_9 deliver plugin-api open
req_view req_9 open deliver open
seed_leg req_10 deliver plugin-api open
seed_leg req_11 deliver plugin-api spent
req_view req_11 closed deliver resolved
seed_leg req_12 deliver plugin-api taken
req_view req_12 closed deliver resolved
run >/dev/null 2>"$T/left.err"; RC=$?
ERR=$(cat "$T/left.err")
eq  "redispatch: keys it leaves: dispatches" "0 dispatched" "$RC $(row dispatch_status)"
eq  "  ... another topic's open key stays open" open "$(lkey req_8 deliver | jq -r .state)"
eq  "  ... a key whose request is still open stays open" open "$(lkey req_9 deliver | jq -r .state)"
has "  ... and stderr says so" "$ERR" "the leg key for req_9:deliver reads open and its request is still open: left as it is"
eq  "  ... a key whose request this host doesn't hold stays open" open "$(lkey req_10 deliver | jq -r .state)"
has "  ... and is left to reconcile-legs.sh" "$ERR" "this host's store doesn't hold request req_10: left for reconcile-legs.sh"
eq  "  ... a spent key stays spent" spent "$(lkey req_11 deliver | jq -r .state)"
eq  "  ... a taken key stays taken" taken "$(lkey req_12 deliver | jq -r .state)"
eq  "  ... the new leg's key is open" open "$(lkey req_1 deliver | jq -r .state)"
lacks "  ... and nothing else is marked" "$ERR" "is marked replaced"

reset "$INPUT_DELIVER"
seed_leg req_7 deliver plugin-api open
printf '1' >"$ST/request_get.rc"
run >/dev/null 2>"$T/left.err"; RC=$?
eq  "redispatch: a request read that fails still dispatches" "0 dispatched" "$RC $(row dispatch_status)"
eq  "  ... and leaves the key open" open "$(lkey req_7 deliver | jq -r .state)"
has "  ... saying so" "$(cat "$T/left.err")" "could not read request req_7: the leg key for req_7:deliver may still read open"

reset "$INPUT_DELIVER"
seed_leg req_7 deliver plugin-api open
req_view req_7 closed deliver open
chmod 444 "$ST/ctx/legs/req_7/deliver"
run >/dev/null 2>"$T/left.err"; RC=$?
chmod 644 "$ST/ctx/legs/req_7/deliver"
eq  "redispatch: a mark that fails still dispatches" "0 dispatched" "$RC $(row dispatch_status)"
has "  ... saying the key still reads open" "$(cat "$T/left.err")" "could not mark the leg key for req_7:deliver replaced: it still reads open"
fi

if section "" "a re-dispatch's earlier legs: the message path"; then
reset "$(printf '%s' "$INPUT_DELIVER" | jq -c '.entry_point = "charter" | .entry_args = ["plugin-api"]')"
seed_leg req_7 deliver plugin-api open
req_view req_7 closed deliver open
run >/dev/null 2>&1; RC=$?
eq  "redispatch: a message-path re-dispatch: dispatches" "0 message" "$RC $(row return_path)"
eq  "  ... and replaces the topic's earlier key" replaced "$(left_state req_7 deliver)"
fi

# --- the launched worker's identity on its leg key (shirabe#2678) -------------------------------------------
#
# A confirmed launch writes the worker's harness id (niwa's `Dispatched
# session` line) and dispatch id (its listing row) into the leg key before the
# run exits; a value off its pattern is kept as absent; the same worker moved
# to a new leg carries both; a new worker writes its own; and neither id
# reaches the brief, the holding or the record.

HID=0a1b2c3d4e5f4a6b8c7d9e0f1a2b3c4d
DID=disp.w7.0002
# The fields a leg key may hold: anything else (a caller key, a hash of one)
# is a field nobody declared.
KEY_FIELDS='["child","dispatch_id","from","harness_id","inputs","leg","new_request","opened","rebriefed","request","state","templates","topic","unit"]'
if section "deliver" "the worker's identity on its leg key"; then
reset "$INPUT_DELIVER"
export NIWA_HID=$HID NIWA_DID=$DID
OUT=$(run 2>"$T/id.err"); RC=$?
eq  "identity: the launch is confirmed" "0 session=$NIWA_NAME" "$RC $OUT"
eq  "  ... the leg key holds the harness id and the dispatch id" "$HID $DID" \
    "$(lkey req_1 deliver | jq -r '"\(.harness_id) \(.dispatch_id)"')"
eq  "  ... and nothing on stderr about them" "" "$(grep -E 'harness id|identity' "$T/id.err")"
eq  "  ... the key holds no field outside the declared set" "[]" \
    "$(lkey req_1 deliver | jq -c --argjson k "$KEY_FIELDS" '[keys[] | select(. as $f | $k | index($f) | not)]')"
lacks "identity: the brief holds neither id" "$(cat "$W/.niwa/dispatch-briefs/plugin-api.md")" "$HID"
lacks "  ... (the dispatch id)" "$(cat "$W/.niwa/dispatch-briefs/plugin-api.md")" "$DID"
lacks "  ... nor does the holding" "$(cat "$ST/rows/plugin-api.json")" "$HID"
lacks "  ... (the dispatch id)" "$(cat "$ST/rows/plugin-api.json")" "$DID"
lacks "  ... nor any record write or coord-log call" "$(grep -E 'record write|^coord-log' "$ST/calls.log")" "$HID"
lacks "  ... (the dispatch id)" "$(grep -E 'record write|^coord-log' "$ST/calls.log")" "$DID"
lacks "  ... nor the prompt sent to the worker" "$(cat "$ST/prompt")" "$HID"
lacks "  ... (the dispatch id)" "$(cat "$ST/prompt")" "$DID"
reset "$INPUT_DELIVER"
export NIWA_NO_HID=1
OUT=$(run 2>"$T/id.err"); RC=$?
eq  "identity: no Dispatched session line still dispatches" "0 session=$NIWA_NAME" "$RC $OUT"
eq  "  ... and the key holds no harness id" null "$(lkey req_1 deliver | jq -c .harness_id)"
has "  ... the missing line is reported at launch" "$(cat "$T/id.err")" "niwa printed no harness id for plugin-api"
unset NIWA_NO_HID
reset "$INPUT_DELIVER"
export NIWA_HID="$HID"$'\r'
run >/dev/null 2>&1
eq  "identity: a harness id with a trailing carriage return is kept without it" "$HID" "$(lkey req_1 deliver | jq -r .harness_id)"
for bad_hid in "0a1b2c3d;rm" "0a1b2c3d 4e5f"; do
    reset "$INPUT_DELIVER"
    export NIWA_HID=$bad_hid NIWA_DID="disp 1;x"
    OUT=$(run 2>"$T/id.err"); RC=$?
    eq  "identity: a harness id [$bad_hid] off its pattern still dispatches" 0 "$RC"
    eq  "  ... and neither it nor a dispatch id off its pattern is kept" "null null" \
        "$(lkey req_1 deliver | jq -r '"\(.harness_id) \(.dispatch_id)"')"
    has "  ... the harness id is reported as not kept" "$(cat "$T/id.err")" "is not a session id: it is not kept"
    lacks "  ... without printing it" "$(cat "$T/id.err")" "$bad_hid"
done
unset NIWA_HID NIWA_DID
fi

if section "deliver" "the worker's identity: a new worker writes its own"; then
reset "$INPUT_DELIVER"
seed_leg req_7 deliver plugin-api open
jq -c --arg h "$HID" --arg d "$DID" '.harness_id = $h | .dispatch_id = $d' "$ST/ctx/legs/req_7/deliver" >"$T/k" && mv "$T/k" "$ST/ctx/legs/req_7/deliver"
req_view req_7 closed deliver open
NEW_HID=9f8e7d6c5b4a439281706f5e4d3c2b1a
export NIWA_HID=$NEW_HID NIWA_DID=disp.w7.0003
run >/dev/null 2>&1; RC=$?
eq  "identity: a re-dispatch to a new worker dispatches" "0 dispatched" "$RC $(row dispatch_status)"
eq  "  ... its new key holds the new worker's ids, not the earlier worker's" "$NEW_HID disp.w7.0003" \
    "$(lkey req_1 deliver | jq -r '"\(.harness_id) \(.dispatch_id)"')"
eq  "  ... and the earlier key keeps its own" "$HID $DID" "$(lkey req_7 deliver | jq -r '"\(.harness_id) \(.dispatch_id)"')"
unset NIWA_HID NIWA_DID
fi

# A niwa whose dispatch takes --json is passed it, and its niwa.dispatch/v1
# document names the worker: the session name the run confirms, the ids its
# leg key keeps, and the five values kept beside the holding
# (state-holding.sh --identity) for worker-join.sh to pair the holding with
# niwa's listing. A write of them that fails is reported, never fatal; a niwa
# without --json is never passed it, and nothing is kept beside the holding.
JDID=5d0c1a2b-''3c4d-4e5f-8a6b-7c8d9e0f1a2b
JHID=9f8e7d6c-''5b4a-4321-9876-543210fedcba
JDID2=6e1d2b3c-''4d5e-4f60-9b7c-8d9e0f1a2b3c
if section "deliver" "the worker's identity from niwa's JSON document"; then
reset "$INPUT_DELIVER"
export NIWA_HELP=json NIWA_HID=$JHID NIWA_DID=$JDID
OUT=$(run 2>"$T/id.err"); RC=$?
eq  "json: a launch through --json is confirmed by the document's session name" "0 session=$NIWA_NAME" "$RC $OUT"
has "  ... niwa was passed --json" "$(grep '^niwa dispatch' "$ST/calls.log")" "[--json]"
eq  "  ... the leg key holds the document's ids" "$JHID $JDID" "$(lkey req_1 deliver | jq -r '"\(.harness_id) \(.dispatch_id)"')"
eq  "  ... the five values are kept beside the holding" \
    "$JDID|$NIWA_NAME|ws+$NIWA_NAME|$JHID|$W" \
    "$(jq -r '[.dispatch_id, .session_name, .instance_name, .session_id, .workspace_root] | join("|")' "$ST/identity/plugin-api.json" 2>/dev/null)"
eq  "  ... and nothing else" 5 "$(jq 'length' "$ST/identity/plugin-api.json" 2>/dev/null)"
JSON_ID=$(jq -cS . "$ST/identity/plugin-api.json" 2>/dev/null)
lacks "  ... the holding row holds none of them" "$(cat "$ST/rows/plugin-api.json")" "$JDID"
eq  "  ... and nothing on stderr about them" "" "$(grep -E "identity|harness id" "$T/id.err")"
reset "$INPUT_DELIVER"
export NIWA_HELP=json NIWA_HID=$JHID NIWA_DID=$JDID RECORD_IDENTITY_MODE=fail
OUT=$(run 2>"$T/id.err"); RC=$?
eq  "json: an identity write that fails still dispatches" "0 session=$NIWA_NAME dispatched" "$RC $OUT $(row dispatch_status)"
has "  ... and says so" "$(cat "$T/id.err")" "the worker identity for plugin-api was not kept beside its holding"

reset "$INPUT_DELIVER"
export NIWA_HID=$JHID NIWA_DID=$JDID NIWA_INST="ws+$NIWA_NAME"
OUT=$(run 2>"$T/id.err"); RC=$?
lacks "json: a niwa without --json is not passed it" "$(grep '^niwa dispatch' "$ST/calls.log")" "[--json]"
eq  "text: the launch is confirmed by its session name line" "0 session=$NIWA_NAME" "$RC $OUT"
eq  "  ... the five values are kept beside the holding: the harness id from its Dispatched session line, the rest from the listed row whose session name is the one niwa printed" \
    "$JDID|$NIWA_NAME|ws+$NIWA_NAME|$JHID|$W" \
    "$(jq -r '[.dispatch_id, .session_name, .instance_name, .session_id, .workspace_root] | join("|")' "$ST/identity/plugin-api.json" 2>/dev/null)"
eq  "  ... the same identity --json keeps" "$JSON_ID" "$(jq -cS . "$ST/identity/plugin-api.json" 2>/dev/null)"
reset "$INPUT_DELIVER"
jq -nc --arg d "$JDID2" '[{name: "ws+other", path: "/o", session_name: "other-0000ffff", dispatch_id: $d}]' > "$ST/sessions.json"
export NIWA_HID=$JHID NIWA_NO_ROW_DID=1 NIWA_INST="ws+$NIWA_NAME"
OUT=$(run 2>"$T/id.err"); RC=$?
eq  "text: a listed row with no dispatch id leaves dispatch_id out, not empty" "0 session=$NIWA_NAME|$NIWA_NAME|ws+$NIWA_NAME|$JHID|false" \
    "$RC $OUT|$(jq -r '[.session_name, .instance_name, .session_id, has("dispatch_id")] | join("|")' "$ST/identity/plugin-api.json" 2>/dev/null)"
lacks "  ... nor another row's" "$(cat "$ST/identity/plugin-api.json" 2>/dev/null)" "$JDID2"
reset "$INPUT_DELIVER"
unset NIWA_NO_ROW_DID
export NIWA_NO_HID=1 NIWA_DID=$JDID NIWA_INST="ws+$NIWA_NAME"
OUT=$(run 2>"$T/id.err"); RC=$?
eq  "text: no Dispatched session line leaves session_id out" "0 false $JDID" \
    "$RC $(jq -r '"\(has("session_id")) \(.dispatch_id)"' "$ST/identity/plugin-api.json" 2>/dev/null)"
unset NIWA_HID NIWA_DID NIWA_NO_HID NIWA_NO_ROW_DID NIWA_INST
fi

# A message-path holding keeps the same five values either way niwa names its
# worker: from --json's document, or from the `Dispatched session` line, the
# session name line and the listed row of that exact session name.
if section "deliver" "the worker's identity on the message path"; then
INPUT_MSG=$(printf '%s' "$INPUT_DELIVER" | jq -c '.entry_point = "charter" | .entry_args = ["plugin-api"]')
reset "$INPUT_MSG"
export NIWA_HELP=json NIWA_HID=$JHID NIWA_DID=$JDID NIWA_INST="ws+$NIWA_NAME"
run >/dev/null 2>&1
MSG_JSON=$(jq -cS . "$ST/identity/plugin-api.json" 2>/dev/null)
eq  "message path, --json: the five values are kept" "message|$JDID|$NIWA_NAME|ws+$NIWA_NAME|$JHID|$W" \
    "$(row return_path)|$(jq -r '[.dispatch_id, .session_name, .instance_name, .session_id, .workspace_root] | join("|")' "$ST/identity/plugin-api.json" 2>/dev/null)"
reset "$INPUT_MSG"
export NIWA_HID=$JHID NIWA_DID=$JDID NIWA_INST="ws+$NIWA_NAME"
run >/dev/null 2>&1
eq  "message path, text: the same identity as --json" "$MSG_JSON" "$(jq -cS . "$ST/identity/plugin-api.json" 2>/dev/null)"
unset NIWA_HID NIWA_DID NIWA_INST
fi

# Two topics that share their first 40 characters reduce to one niwa slug, as
# niwa cuts it at 40: their workers' session names differ only in the hex. A
# sibling holding's kept identity claims its own row, so it neither blocks
# this topic's launch nor is taken for its worker; two rows pairing with the
# topic and no identity to tell them apart refuse the launch as ambiguous.
LONG1=abcdefghij-abcdefghij-abcdefghij-abcdefg-one
LONG2=abcdefghij-abcdefghij-abcdefghij-abcdefg-two
LSLUG=abcdefghij_abcdefghij_abcdefghij_abcdefg
SDID=7a8b9c0d-''1e2f-4a3b-8c4d-5e6f7a8b9c0d
if section "deliver" "siblings whose topics share their first 40 characters"; then
INPUT_LONG=$(printf '%s' "$INPUT_DELIVER" | jq -c --arg t "$LONG1" '.topic = $t | .entry_args = [$t, "--no-merge"]')
# sibling: LONG2's holding, its identity kept, and its worker's row listed.
sibling() {
    jq -nc --arg t "$LONG2" --arg d "$SDID" --arg s "$LSLUG-0000aaaa" \
        '{worker: $t, dispatch_status: "dispatched", return_path: "message", repo: "acme/widgets", identity: {dispatch_id: $d, session_name: $s}}' \
        >"$ST/rows/$LONG2.json"
    jq -nc --arg d "$SDID" --arg s "$LSLUG-0000aaaa" '[{name: ("ws+" + $s), path: "/p", session_name: $s, dispatch_id: $d}]' >"$ST/sessions.json"
}
reset "$INPUT_LONG" "$LONG1"
sibling
export NIWA_NAME="$LSLUG-1a2b3c4d" NIWA_HID=$JHID NIWA_DID=$JDID NIWA_INST="ws+$LSLUG-1a2b3c4d"
OUT=$(run 2>"$T/sib.err"); RC=$?
eq  "siblings: a sibling sharing the 40-character slug doesn't block the launch" "0 session=$NIWA_NAME" "$RC $OUT"
eq  "  ... one launch" 1 "$(grep -c '^niwa dispatch' "$ST/calls.log")"
eq  "  ... the identity kept is the new worker's, not the sibling's" "$JDID|$NIWA_NAME|ws+$NIWA_NAME" \
    "$(jq -r '[.dispatch_id, .session_name, .instance_name] | join("|")' "$ST/identity/$LONG1.json" 2>/dev/null)"
reset "$INPUT_LONG" "$LONG1"
sibling
export NIWA_MODE=fail-but-launched NIWA_NAME="$LSLUG-1a2b3c4d"
OUT=$(run 2>"$T/sib.err"); RC=$?
eq  "siblings: a launch settled from the listing reads the new worker's row, the sibling's left out" "0 session=$NIWA_NAME dispatched" \
    "$RC $OUT $(jq -r .dispatch_status "$ST/rows/$LONG1.json")"
eq  "  ... and keeps that row's session name" "$NIWA_NAME" "$(jq -r .session_name "$ST/identity/$LONG1.json" 2>/dev/null)"
reset "$INPUT_LONG" "$LONG1"
jq -nc --arg s "$LSLUG" '[{name: ("ws+" + $s + "-0000aaaa"), path: "/p", session_name: ($s + "-0000aaaa")},
    {name: ("ws+" + $s + "-0000bbbb"), path: "/p", session_name: ($s + "-0000bbbb")}]' >"$ST/sessions.json"
export NIWA_NAME="$LSLUG-1a2b3c4d"
ERR=$(run 2>&1 >/dev/null); RC=$?
eq  "siblings: two rows pairing with the topic and no identity refuse the launch" 5 "$RC"
has "  ... as ambiguous" "$ERR" "ambiguous"
eq  "  ... with nothing written or launched" "" "$(grep -E '^niwa dispatch|record write' "$ST/calls.log")"
unset NIWA_HID NIWA_DID NIWA_INST
fi

# A nested coordinator that handed its leg over to a successor: the re-leg
# replaces the holding's kept identity whole with the successor's, its
# session id the result's and the rest from the successor's listed row, so
# nothing of the worker that handed over is left.
if section "scope" "a handover replaces the kept identity"; then
SUCC_SID=4b5c6d7e-''8f90-4a1b-9c2d-3e4f5a6b7c8d
reset "$INPUT_SCOPE"
export NIWA_HELP=json NIWA_HID=$JHID NIWA_DID=$JDID
run >/dev/null 2>&1
unset NIWA_HELP NIWA_HID NIWA_DID
cp "$ST/identity/plugin-api.json" "$T/old-identity.json"
jq -c --argjson i "$(cat "$T/old-identity.json")" '.identity = $i' "$ST/rows/plugin-api.json" >"$ST/r" && mv "$ST/r" "$ST/rows/plugin-api.json"
printf 'plugin-api' >"$ST/ctx/report_topic"
jq -nc --arg s "$SUCC_SID" '{request_id: "req_1", request_state: "closed", legs: {scope: {name: "scope", disposition: "resolved",
    result_source: "promoted", result: {status: "success", payload: {outcome: "handed_over", successor: "plugin-api-next", successor_id: $s}}}}}' \
    >"$ST/request_get.json"
printf '{"requests":[{"request_id":"req_1","coordinator_of_record":"coordinate-plugin-api","request_state":"open"}]}\n' >"$ST/open_requests.json"
jq -nc --arg d "$JDID2" --arg p "$JHID" '[{name: "ws+plugin_api_next-''0000cccc", path: "/n", session_name: "plugin_api_next-''0000cccc",
    dispatch_id: $d, parent_session_id: $p}]' >"$ST/sessions.json"
: >"$ST/calls.log"
OUT=$(run --releg 2>"$T/ho.err"); RC=$?
eq  "handover: a successor not confirmed as the delegate's is refused, exit 9" 9 "$RC"
# The owner accepts the handover at origin_hold (shirabe#2681 review): only
# then is the successor's id taken from the result.
jq -c '.origin_answer = "accept"' "$ST/ctx/legs/req_1/scope" >"$ST/k" && mv "$ST/k" "$ST/ctx/legs/req_1/scope"
: >"$ST/calls.log"
OUT=$(run --releg 2>"$T/ho.err"); RC=$?
eq  "handover: the re-leg moves the holding to the successor's leg" "0 leg req_2:scope" "$RC $(row return_path)"
has "  ... and names the successor" "$OUT" "successor=plugin-api-next"
eq  "  ... the kept identity is the successor's: its session id, and its row's dispatch id, session name and instance name" \
    "$SUCC_SID|$JDID2|plugin_api_next-""0000cccc|ws+plugin_api_next-""0000cccc" \
    "$(jq -r '[.session_id, .dispatch_id, .session_name, .instance_name] | join("|")' "$ST/identity/plugin-api.json" 2>/dev/null)"
lacks "  ... with no value of the worker that handed over" "$(cat "$ST/identity/plugin-api.json" 2>/dev/null)" "$JDID"
lacks "  ... not its session id" "$(cat "$ST/identity/plugin-api.json" 2>/dev/null)" "$JHID"
# A successor row whose parent is some other session isn't taken: the
# identity holds the session id alone.
jq -c --argjson i "$(cat "$T/old-identity.json")" '.identity = $i | .return_path = "leg req_1:scope"' "$ST/rows/plugin-api.json" >"$ST/r" && mv "$ST/r" "$ST/rows/plugin-api.json"
jq -c '.[0].parent_session_id = "0f0e0d0c-''0b0a-4909-8807-060504030201"' "$ST/sessions.json" >"$ST/s" && mv "$ST/s" "$ST/sessions.json"
printf '{"requests":[{"request_id":"req_1","coordinator_of_record":"coordinate-plugin-api","request_state":"open"}]}\n' >"$ST/open_requests.json"
run --releg >/dev/null 2>"$T/ho.err"; RC=$?
eq  "handover: a successor row with a foreign parent leaves the session id alone" "0 {\"session_id\":\"$SUCC_SID\"}" \
    "$RC $(jq -c . "$ST/identity/plugin-api.json" 2>/dev/null)"
fi

if section "scope" "the worker's identity: a re-leg and a re-brief carry it"; then
reset "$INPUT_SCOPE"
export NIWA_HID=$HID NIWA_DID=$DID
run >/dev/null 2>&1
unset NIWA_HID NIWA_DID
eq  "identity: the scope worker's key holds its ids" "$HID $DID" "$(lkey req_1 scope | jq -r '"\(.harness_id) \(.dispatch_id)"')"
printf 'plugin-api' >"$ST/ctx/report_topic"
spent resolved explicit
printf '{"requests":[{"request_id":"req_1","coordinator_of_record":"coordinate-plugin-api","request_state":"open"}]}\n' >"$ST/open_requests.json"
: >"$ST/calls.log"
run --releg >/dev/null 2>"$T/rl.err"; RC=$?
eq  "identity: --releg moves the worker: exit 0" "0 leg req_2:scope" "$RC $(row return_path)"
lacks "  ... with no error on stderr (every function it calls is defined by then)" "$(cat "$T/rl.err")" "command not found"
eq  "  ... and copies both ids to the new key" "$HID $DID" "$(lkey req_2 scope | jq -r '"\(.harness_id) \(.dispatch_id)"')"
eq  "  ... with no launch" 0 "$(grep -c '^niwa dispatch' "$ST/calls.log")"
reset "$INPUT_SCOPE"
export NIWA_HID=$HID NIWA_DID=$DID
run >/dev/null 2>&1
unset NIWA_HID NIWA_DID
printf 'plugin-api' >"$ST/ctx/report_topic"
waiting_leg closed
: >"$ST/calls.log"
OUT=$(run --rebrief 2>/dev/null); RC=$?
eq  "identity: an answered question's re-brief moves the worker to a new leg" "0 leg req_2:scope" "$RC $(row return_path)"
eq  "  ... and copies both ids to the new key" "$HID $DID" "$(lkey req_2 scope | jq -r '"\(.harness_id) \(.dispatch_id)"')"
lacks "  ... the re-brief's brief holds neither id" "$(cat "$W/.niwa/dispatch-briefs/plugin-api.md")" "$HID"
reset "$INPUT_SCOPE"
run >/dev/null 2>&1
printf 'plugin-api' >"$ST/ctx/report_topic"
spent resolved explicit
printf '{"requests":[{"request_id":"req_1","coordinator_of_record":"coordinate-plugin-api","request_state":"open"}]}\n' >"$ST/open_requests.json"
run --releg >/dev/null 2>&1
eq  "identity: a re-leg of a key with no ids writes none" "null null" "$(lkey req_2 scope | jq -r '"\(.harness_id) \(.dispatch_id)"')"
fi

# --- a stranded holding (PRD R15; shirabe#732) ---------------------------------------------------------------

if section "deliver" "a stranded holding"; then
PUSHED=cccccccccccccccccccccccccccccccccccccccc
stranded_row() {
    jq -nc --arg h "$PUSHED" '{unit: "Feature 2: the plugin API", entry_point: "deliver", mode: "--auto --no-merge", phase: "executing",
        dispatch_status: "stranded", return_path: "message", worker: "plugin-api", repo: "acme/widgets", branch: "feat/plugin-api",
        verified_head: "", dispatched: "2026-10-01", pull_request: "", pushed_head: $h}' >"$ST/rows/plugin-api.json"
}
# The stranded leg's request also named by a live holding (shirabe#2681
# review): closing it would end that holding's leg, so the dispatch is
# refused before anything is written; with no such holding it is closed.
reset "$(printf '%s' "$INPUT_DELIVER" | jq -c '.topic = "relaunch" | .continues = "plugin-api"')" relaunch
stranded_row
jq -c '.return_path = "leg req_s:deliver"' "$ST/rows/plugin-api.json" >"$ST/r" && mv "$ST/r" "$ST/rows/plugin-api.json"
jq -c '.worker = "plugin-twin" | .unit = "Feature 3: the twin" | .dispatch_status = "dispatched"' "$ST/rows/plugin-api.json" >"$ST/rows/plugin-twin.json"
jq -nc '{request_id: "req_s", request_state: "open", legs: {deliver: {name: "deliver", disposition: "open"}}}' >"$ST/request_get.json"
: >"$ST/calls.log"
ERR=$(run 2>&1 >/dev/null); RC=$?
eq  "stranded leg shared with a live holding: refused, exit 1" 1 "$RC"
has "stranded leg shared with a live holding: ... naming the holding" "$ERR" "the live holding plugin-twin also names"
eq  "stranded leg shared with a live holding: ... nothing closed, opened or launched" "" "$(grep -E 'abandon-request|request create|^niwa dispatch' "$ST/calls.log")"
rm -f "$ST/rows/plugin-twin.json"
: >"$ST/calls.log"
run >/dev/null 2>&1
has "stranded leg on its own request: closed as superseded" "$(cat "$ST/calls.log")" "koto request abandon-request req_s"
rm -f "$ST/request_get.json"

reset "$(printf '%s' "$INPUT_DELIVER" | jq -c '.topic = "relaunch" | .continues = "plugin-api"')" relaunch
stranded_row
export NIWA_NAME=relaunch-1a2b3c4d
OUT=$(run 2>"$T/st.err"); RC=$?
eq  "stranded: the unit is dispatched under a new topic" "0 session=relaunch-1a2b3c4d" "$RC $OUT"
has "stranded: the new brief names the old branch and last pushed head" "$(cat "$W/.niwa/dispatch-briefs/relaunch.md")" \
    "This unit was held by worker plugin-api, which was stranded: continue from its branch \`feat/plugin-api\`, last pushed head \`$PUSHED\`, rather than starting over."
[ -f "$ST/rows/plugin-api.json" ] && bad "stranded: the stranded row is retired" "$(cat "$ST/rows/plugin-api.json")" || ok "stranded: the stranded row is retired"
RET=$(grep -n 'record retire plugin-api' "$ST/calls.log" | cut -d: -f1)
DONE=$(grep -n 'record write relaunch dispatched' "$ST/calls.log" | tail -1 | cut -d: -f1)
if [ -n "$RET" ] && [ -n "$DONE" ] && [ "$RET" -gt "$DONE" ]; then ok "  ... after the new holding reads dispatched"; else bad "  ... after the new holding reads dispatched" "$(calls)"; fi
reset "$INPUT_DELIVER"
stranded_row
run >/dev/null 2>&1; eq "stranded: dispatching the stranded topic itself is exit 3" 3 "$?"
eq  "  ... and launches nothing" 0 "$(grep -c '^niwa dispatch' "$ST/calls.log")"
reset "$(printf '%s' "$INPUT_DELIVER" | jq -c '.topic = "relaunch" | .unit = "Feature 1"')" relaunch
stranded_row
run >/dev/null 2>&1
has "stranded: another unit's stranded row isn't named" "$(cat "$W/.niwa/dispatch-briefs/relaunch.md")" "None beyond what the documents you read record."
[ -f "$ST/rows/plugin-api.json" ] && ok "  ... or retired" || bad "  ... or retired" ""

# Two topics stranded on one unit (shirabe#1588): the dispatch names the one it
# continues, and only that one is rendered and retired.
second_stranded_row() {
    jq -c '.worker = "plugin-docs" | .branch = "docs/plugin-api" | .pushed_head = "dddddddddddddddddddddddddddddddddddddddd"' \
        "$ST/rows/plugin-api.json" >"$ST/rows/plugin-docs.json"
}
reset "$(printf '%s' "$INPUT_DELIVER" | jq -c '.topic = "relaunch" | .continues = "plugin-api"')" relaunch
stranded_row
second_stranded_row
export NIWA_NAME=relaunch-1a2b3c4d
run >/dev/null 2>"$T/st2.err"
eq  "stranded two topics: the dispatch that continues one goes out" 0 "$?"
BR=$(cat "$W/.niwa/dispatch-briefs/relaunch.md")
has "stranded two topics: the brief names the topic it continues" "$BR" "This unit was held by worker plugin-api, which was stranded"
lacks "stranded two topics: the brief names no other topic's stranded row on the same unit" "$BR" "worker plugin-docs"
[ -f "$ST/rows/plugin-api.json" ] && bad "stranded two topics: the continued row is retired" "" || ok "stranded two topics: the continued row is retired"
[ -f "$ST/rows/plugin-docs.json" ] && ok "stranded two topics: a dispatch retires only the stranded row of the topic it continues, never another topic's row on the same unit" ||
    bad "stranded two topics: a dispatch retires only the stranded row of the topic it continues, never another topic's row on the same unit" "$(calls)"

# A dispatch of another topic on the unit that continues nothing takes no
# stranded row.
reset "$(printf '%s' "$INPUT_DELIVER" | jq -c '.topic = "followup"')" followup
stranded_row
export NIWA_NAME=followup-1a2b3c4d
run >/dev/null 2>"$T/st3.err"
eq  "stranded, continuing nothing: the other topic goes out" 0 "$?"
lacks "stranded, continuing nothing: the brief names no stranded predecessor" "$(cat "$W/.niwa/dispatch-briefs/followup.md")" "which was stranded"
[ -f "$ST/rows/plugin-api.json" ] && ok "stranded, continuing nothing: a dispatch never retires another topic's row on the same unit" ||
    bad "stranded, continuing nothing: a dispatch never retires another topic's row on the same unit" "$(calls)"

# continues naming no stranded holding of the unit is refused before anything is written.
reset "$(printf '%s' "$INPUT_DELIVER" | jq -c '.topic = "relaunch" | .continues = "no-such-topic"')" relaunch
stranded_row
export NIWA_NAME=relaunch-1a2b3c4d
run >/dev/null 2>"$T/st4.err"
eq  "stranded: continues naming no stranded holding of the unit is exit 1" 1 "$?"
has "  ... naming it" "$(cat "$T/st4.err")" "no-such-topic"
eq  "  ... and launches nothing" 0 "$(grep -c '^niwa dispatch' "$ST/calls.log")"
[ -f "$ST/rows/relaunch.json" ] && bad "  ... and writes no row" "$(cat "$ST/rows/relaunch.json")" || ok "  ... and writes no row"
[ -f "$ST/rows/plugin-api.json" ] && ok "  ... and retires nothing" || bad "  ... and retires nothing" ""
fi

# --- a redispatch dispatch_check gave a new topic, and one it left alone (shirabe#3259) ------------------------

if section "deliver" "what dispatch_check says of a redispatch"; then
# checked <topic> <continues> <held>: dispatch_check's detail for a redispatch.
checked() {
    jq -nc --arg t "$1" --arg c "$2" --arg h "$3" '{verdict: "ok", open_deferrals: [], active: 0, parked: 0, cap: 3, parked_bound: 2,
        choice: "redispatch", topic: $t, continues: (if $c == "" then null else $c end), held: (if $h == "" then null else $h end),
        reason: (if $c == "" then "clear to dispatch" else "clear to dispatch under the new topic \($t), not \($c): its worker was launched" end)}' \
        >"$ST/ctx/coord/dispatch_check.json"
}
old_row() { # old_row <Dispatch status>: the holding of plugin-api, on the message path
    jq -nc --arg s "$1" '{unit: "Feature 2: the plugin API", entry_point: "deliver", mode: "--auto --no-merge", phase: "executing",
        dispatch_status: $s, return_path: "message", worker: "plugin-api", repo: "acme/widgets", branch: "feat/plugin-api",
        verified_head: "", dispatched: "2026-10-01", pull_request: "", pushed_head: ""}' >"$ST/rows/plugin-api.json"
}
nothing_out() { eq "  ... and launches nothing" 0 "$(grep -c '^niwa dispatch' "$ST/calls.log")"; }

reset "$INPUT_DELIVER"
old_row dispatched
checked plugin-api "" dispatched
OUT=$(run 2>"$T/rd.err"); RC=$?
eq  "redispatch of a worker that stands: already-dispatched, exit 0" "0 already-dispatched" "$RC $OUT"
has "  ... saying nobody was launched" "$(cat "$T/rd.err")" "nobody was launched: plugin-api was dispatched before this redispatch"
has "  ... and what to submit" "$(cat "$T/rd.err")" "Submit dispatched: paused."
nothing_out
sealed plugin-api
OUT=$(run 2>"$T/rd.err"); RC=$?
eq  "the same on a visit no redispatch made: already-dispatched, exit 0" "0 already-dispatched" "$RC $OUT"
has "  ... sent only for a launch of this visit" "$(cat "$T/rd.err")" "submit dispatched: sent only when an earlier run in this same visit launched it, else dispatched: paused"

reset "$(printf '%s' "$INPUT_DELIVER" | jq -c '.topic = "relaunch"')" relaunch
old_row stranded
checked relaunch plugin-api stranded
export NIWA_NAME=relaunch-1a2b3c4d
OUT=$(run 2>"$T/rd.err"); RC=$?
eq  "a brief that leaves continues out: dispatched" "0 session=relaunch-1a2b3c4d" "$RC $OUT"
has "  ... continuing the holding dispatch_check named" "$(cat "$W/.niwa/dispatch-briefs/relaunch.md")" "This unit was held by worker plugin-api"

reset "$(printf '%s' "$INPUT_DELIVER" | jq -c '.topic = "relaunch" | .continues = "plugin-docs"')" relaunch
old_row stranded
checked relaunch plugin-api stranded
run >/dev/null 2>"$T/rd.err"
eq  "a brief that continues another holding than dispatch_check named is exit 1" 1 "$?"
has "  ... naming the one to continue" "$(cat "$T/rd.err")" "continues isn't [plugin-api]"
nothing_out

reset "$INPUT_DELIVER"
old_row stranded
checked relaunch plugin-api stranded
run >/dev/null 2>"$T/rd.err"
eq  "a brief under the old topic is exit 2" 2 "$?"
has "  ... with the new topic and why" "$(cat "$T/rd.err")" \
    "names topic [plugin-api], not [relaunch]: clear to dispatch under the new topic relaunch, not plugin-api: its worker was launched"
nothing_out

# One unit under its two spellings, pick's rule: an issue with and without the
# host, and a roadmap's `Feature 2` it now heads `Milestone 2`. The row is
# written under the first, the brief under the second.
PICK_ISSUE='{"scope":"discipline","name":"ci-health","host":"acme/widgets","units":[{"unit":"#12","number":12,"title":"flaky upload"},{"unit":"#120","number":120,"title":"another"}]}'
PICK_RENAMED='{"scope":"roadmap","name":"plugin-system","host":"acme/widgets","units":[{"unit":"Milestone 2","title":"the plugin API","issue":"acme/widgets#12"}]}'
two_spellings() { # two_spellings <topic given> <continues> <status> <the row's unit> <the brief's unit>
    reset "$(printf '%s' "$INPUT_DELIVER" | jq -c --arg u "$5" '.topic = "relaunch" | .unit = $u')" relaunch
    old_row "$3"
    jq -c --arg u "$4" '.unit = $u' "$ST/rows/plugin-api.json" >"$T/row.json" && cp "$T/row.json" "$ST/rows/plugin-api.json"
    case "$5" in Milestone*) printf '%s' "$PICK_RENAMED" ;; *) printf '%s' "$PICK_ISSUE" ;; esac >"$ST/ctx/coord/pick.json"
    checked "$1" "$2" "$3"
    export NIWA_NAME=relaunch-1a2b3c4d
    OUT=$(run 2>"$T/rd.err"); RC=$?
}
for pair in "#12|acme/widgets#12" "acme/widgets#12|#12" "Feature 2: the plugin API|Milestone 2"; do
    two_spellings relaunch "" dispatched "${pair%%|*}" "${pair#*|}"
    eq  "held as ${pair%%|*}, redispatched as ${pair#*|}: exit 10" 10 "$RC"
    has "  ... naming the holding" "$(cat "$T/rd.err")" "is held by plugin-api (dispatched)"
    nothing_out
    two_spellings relaunch plugin-api stranded "${pair%%|*}" "${pair#*|}"
    eq  "stranded as ${pair%%|*}, taken over as ${pair#*|}: dispatched" "0 session=relaunch-1a2b3c4d" "$RC $OUT"
done
two_spellings relaunch "" dispatched "#12" "#120"
eq  "another issue whose number starts the same isn't held" "0 session=relaunch-1a2b3c4d" "$RC $OUT"

# The host the spellings differ by is the picker's: one failed read of its
# file, or a file that isn't its JSON, isn't an empty host.
rm -f "$ST/get_failed"; export KOTO_GET_FAIL_KEY=coord/pick.json
two_spellings relaunch "" dispatched "#12" "acme/widgets#12"
unset KOTO_GET_FAIL_KEY
eq  "the picker's file can't be read: exit 2" 2 "$RC"
has "  ... naming the file" "$(cat "$T/rd.err")" "nobody was launched: coord/pick.json, the units pick_facts listed, can't be read"
nothing_out
rm -f "$ST/get_failed"; export KOTO_GET_FAIL_KEY=coord/pick.json KOTO_EXISTS_FAIL_KEY=coord/pick.json
two_spellings relaunch "" dispatched "#12" "acme/widgets#12"
unset KOTO_GET_FAIL_KEY KOTO_EXISTS_FAIL_KEY
eq  "  ... nor when koto can't tell whether it's there" 2 "$RC"
nothing_out
# A dispatch cut before its launch, run again: the gate's read of the file is skipped.
resumed() { # resumed <status>: the row of relaunch itself, beside the holding of plugin-api
    jq -c --arg s "$1" '.worker = "relaunch" | .unit = "acme/widgets#12" | .dispatch_status = $s' "$ST/rows/plugin-api.json" >"$ST/rows/relaunch.json"
    rm -f "$ST/get_failed"; OUT=$(KOTO_GET_FAIL_KEY=coord/pick.json KOTO_GET_FAIL_ALL=1 run 2>"$T/rd.err"); RC=$?
}
two_spellings relaunch "" dispatched "#12" "acme/widgets#12"
resumed dispatching
eq  "  ... nor on a rerun that would launch" 2 "$RC"
has "  ... which names it too" "$(cat "$T/rd.err")" "nobody was launched: coord/pick.json"
nothing_out
resumed dispatched
eq  "  ... and a worker already launched stands" "0 already-dispatched" "$RC $OUT"

# The same rerun, whose brief names another unit than the row it wrote: the
# worker would be launched on the wrong one. Two spellings are one unit.
rerun_as() { # rerun_as <the row's unit> <the brief's unit>
    two_spellings relaunch "" dispatch-failed "$1" "$2"
    jq -c --arg u "$1" '.worker = "relaunch" | .unit = $u | .dispatch_status = "dispatching"' "$ST/rows/plugin-api.json" >"$ST/rows/relaunch.json"
    : >"$ST/calls.log"
    printf '[]\n' >"$ST/sessions.json" # that run launched one
    OUT=$(run 2>"$T/rd.err"); RC=$?
}
rerun_as "#12" "#120"
eq  "a rerun whose brief names another unit than its row: exit 1" 1 "$RC"
has "  ... naming both, and what to do" "$(cat "$T/rd.err")" \
    "relaunch was to be dispatched for unit [#12], and brief_input.json now names unit [#120]. Correct the unit in brief_input.json and run this again"
nothing_out
eq  "  ... and its row stands" "#12 dispatching" "$(jq -r '"\(.unit) \(.dispatch_status)"' "$ST/rows/relaunch.json")"
for pair in "#12|acme/widgets#12" "Feature 2: the plugin API|Milestone 2"; do
    rerun_as "${pair%%|*}" "${pair#*|}"
    eq  "a rerun for ${pair%%|*} whose brief says ${pair#*|}: launched" "0 session=relaunch-1a2b3c4d 1" "$RC $OUT $(grep -c '^niwa dispatch' "$ST/calls.log")"
done

# A brief with no unit is refused for that, not for the record.
two_spellings relaunch "" dispatched "#12" ""
eq  "a brief with no unit is exit 1" 1 "$RC"
has "  ... for that reason" "$(cat "$T/rd.err")" "refused: brief_input.json names no unit"
nothing_out
fi

# --- --releg-imported: a worker that moved here with the session (PRD R15) ------------------------------------

if section "deliver" "--releg-imported"; then
# The holding plugin-api reports on leg req_9:deliver, which this host's store
# never held (the stand-in answers 2 for it); the child deliver-plugin-api,
# bound to it on the old host, came here with the import and is bound to
# nothing.
child_log() { # child_log <template-file> <TOPIC>
    mkdir -p "$ST/session"
    jq -nc --arg t "$1" '{schema_version: 1, workflow: "deliver-plugin-api", template_source_file: $t}' >"$ST/session/koto-deliver-plugin-api.state.jsonl"
    jq -nc --arg v "$2" '{seq: 1, type: "workflow_initialized", payload: {variables: {TOPIC: $v, MODE: "auto"}}}' >>"$ST/session/koto-deliver-plugin-api.state.jsonl"
}
imp_setup() {
    reset "$INPUT_DELIVER"
    mkdir -p "$ST/requests" "$ST/ctx/legs/req_9"
    jq -nc '{unit: "Feature 2: the plugin API", entry_point: "deliver", mode: "--auto --no-merge", phase: "executing",
        dispatch_status: "dispatched", return_path: "leg req_9:deliver", worker: "plugin-api", repo: "acme/widgets",
        branch: "", verified_head: "", dispatched: "2026-10-01", pull_request: ""}' >"$ST/rows/plugin-api.json"
    jq -nc '{request: "req_9", leg: "deliver", topic: "plugin-api", state: "open", templates: ["deliver.md"],
        inputs: {TOPIC: "plugin-api"}, child: "deliver-plugin-api"}' >"$ST/ctx/legs/req_9/deliver"
    printf '[{"id":"deliver-plugin-api","parent_workflow":null}]\n' >"$ST/koto_sessions.json"
    child_log deliver.md plugin-api
    : >"$ST/calls.log"
}
attaches() { grep -c '^koto request attach' "$ST/calls.log"; }
untouched() { # untouched <name>: nothing opened, attached or written
    eq "$1" "" "$(grep -E 'record write|koto request create|koto request attach' "$ST/calls.log")"
}
imp_setup
OUT=$(run --releg-imported plugin-api 2>"$T/imp.err"); RC=$?
eq  "imported: exit 0" 0 "$RC"
eq  "imported: prints the new leg and the child" "leg=req_1:deliver child=deliver-plugin-api" "$(printf '%s' "$OUT" | tr '\n' ' ' | sed 's/ $//')"
has "imported: the new request declares the holding's leg, templates and pinned inputs" "$(calls)" \
    '"name":"deliver","role":"deliver","template":"deliver.md","inputs":{"TOPIC":"plugin-api"}'
has "  ... under the topic's coordinator" "$(calls)" "--coordinator-of-record coordinate-plugin-api"
has "imported: the child is attached to it" "$(calls)" "koto request attach --session deliver-plugin-api req_1 deliver"
eq  "imported: the holding's return path names the new leg" "leg req_1:deliver" "$(row return_path)"
eq  "imported: the old key reads relegged, naming the new request" "relegged req_1" "$(lkey req_9 deliver | jq -r '"\(.state) \(.new_request)"')"
eq  "imported: the new key is open, from the old request, with the child" "open req_9 deliver-plugin-api" \
    "$(lkey req_1 deliver | jq -r '"\(.state) \(.from) \(.child)"')"
eq  "  ... and no unit, the old key having none" null "$(lkey req_1 deliver | jq -c .unit)"
eq  "imported: no launch, no brief" "0 none" "$(grep -c '^niwa dispatch' "$ST/calls.log") $([ -f "$W/.niwa/dispatch-briefs/plugin-api.md" ] && echo some || echo none)"
: >"$ST/calls.log"
run --releg-imported plugin-api >/dev/null 2>&1; eq "imported: a re-run after it finished exits 0" 0 "$?"
eq  "  ... and attaches nothing again" 0 "$(attaches)"

# Killed after the request opened but before the key named it: the re-run
# abandons that stray request and opens its own.
imp_setup
# The listing names the leg being re-legged too, as a store that did hold it
# would: it is never abandoned.
printf '{"requests":[{"request_id":"req_7","coordinator_of_record":"coordinate-plugin-api","request_state":"open"},{"request_id":"req_9","coordinator_of_record":"coordinate-plugin-api","request_state":"open"}]}\n' >"$ST/open_requests.json"
jq -nc '{request_id: "req_7", request_state: "open", legs: {deliver: {name: "deliver", disposition: "open", bound_child: null}}}' >"$ST/requests/req_7.json"
run --releg-imported plugin-api >/dev/null 2>&1; eq "crash: killed before releg-pending, a re-run finishes: exit 0" 0 "$?"
has "  ... abandoning the request the interrupted run left" "$(calls)" "koto request abandon-request req_7"
lacks "  ... and never the request being re-legged" "$(calls)" "koto request abandon-request req_9"
eq  "  ... and attaching once, to its own" 1 "$(attaches)"

# Killed after the pending request was written: a re-run attaches it once.
imp_setup
jq -nc '{request_id: "req_1", request_state: "open", legs: {deliver: {name: "deliver", disposition: "open", bound_child: null}}}' >"$ST/requests/req_1.json"
echo 1 >"$ST/req_n"
jq -c '.state = "releg-pending" | .new_request = "req_1"' "$ST/ctx/legs/req_9/deliver" >"$T/k" && mv "$T/k" "$ST/ctx/legs/req_9/deliver"
run --releg-imported plugin-api >/dev/null 2>&1; eq "crash: killed after releg-pending, a re-run finishes: exit 0" 0 "$?"
eq  "  ... opening no second request" "" "$(grep 'koto request create' "$ST/calls.log")"
eq  "  ... and attaching once" 1 "$(attaches)"
eq  "  ... with the holding on the pending request" "leg req_1:deliver" "$(row return_path)"
# Killed after the attach: no second attach.
imp_setup
jq -nc '{request_id: "req_1", request_state: "open", legs: {deliver: {name: "deliver", disposition: "open", bound_child: "deliver-plugin-api"}}}' >"$ST/requests/req_1.json"
echo 1 >"$ST/req_n"
jq -c '.state = "releg-pending" | .new_request = "req_1"' "$ST/ctx/legs/req_9/deliver" >"$T/k" && mv "$T/k" "$ST/ctx/legs/req_9/deliver"
run --releg-imported plugin-api >/dev/null 2>&1; eq "crash: killed after the attach, a re-run finishes: exit 0" 0 "$?"
eq  "  ... with one binding" 0 "$(attaches)"
eq  "  ... and the old key relegged" relegged "$(lkey req_9 deliver | jq -r .state)"
# Killed after the holding moved, before the old key was marked.
imp_setup
jq -nc '{request_id: "req_1", request_state: "open", legs: {deliver: {name: "deliver", disposition: "open", bound_child: "deliver-plugin-api"}}}' >"$ST/requests/req_1.json"
jq -c '.state = "releg-pending" | .new_request = "req_1"' "$ST/ctx/legs/req_9/deliver" >"$T/k" && mv "$T/k" "$ST/ctx/legs/req_9/deliver"
mkdir -p "$ST/ctx/legs/req_1"
jq -c '.request = "req_1" | .state = "open" | .from = "req_9" | del(.new_request)' "$ST/ctx/legs/req_9/deliver" >"$ST/ctx/legs/req_1/deliver"
jq -c '.return_path = "leg req_1:deliver"' "$ST/rows/plugin-api.json" >"$T/r" && mv "$T/r" "$ST/rows/plugin-api.json"
run --releg-imported plugin-api >/dev/null 2>&1; eq "crash: killed before the old key's mark, a re-run marks it: exit 0" 0 "$?"
eq  "  ... relegged" relegged "$(lkey req_9 deliver | jq -r .state)"
untouched "  ... touching nothing else"

# Refusals: exit 9, nothing opened, attached or written.
imp_setup
jq -c '.topic = "someone-else"' "$ST/ctx/legs/req_9/deliver" >"$T/k" && mv "$T/k" "$ST/ctx/legs/req_9/deliver"
run --releg-imported plugin-api >/dev/null 2>&1; eq "refused: a key naming another worker than the holding's is 9" 9 "$?"
untouched "  ... nothing done"
imp_setup
jq -c 'del(.child)' "$ST/ctx/legs/req_9/deliver" >"$T/k" && mv "$T/k" "$ST/ctx/legs/req_9/deliver"
run --releg-imported plugin-api >/dev/null 2>&1; eq "refused: no recorded child is 9" 9 "$?"
untouched "  ... nothing done"
imp_setup
jq -c '.child = "../deliver-plugin-api"' "$ST/ctx/legs/req_9/deliver" >"$T/k" && mv "$T/k" "$ST/ctx/legs/req_9/deliver"
run --releg-imported plugin-api >/dev/null 2>&1; eq "refused: a child name off the session grammar is 9" 9 "$?"
untouched "  ... nothing done"
imp_setup
printf '[]\n' >"$ST/koto_sessions.json"
run --releg-imported plugin-api >/dev/null 2>&1; eq "refused: a child left on the old host is 9" 9 "$?"
untouched "  ... nothing done"
imp_setup
child_log scope.md plugin-api
run --releg-imported plugin-api >/dev/null 2>&1; eq "refused: a child on a template the leg doesn't admit is 9" 9 "$?"
untouched "  ... nothing done"
imp_setup
child_log deliver.md another-topic
run --releg-imported plugin-api >/dev/null 2>&1; eq "refused: a child whose TOPIC differs from the declaration is 9" 9 "$?"
untouched "  ... nothing done"
imp_setup
jq -nc '{request_id: "req_5", request_state: "open", legs: {deliver: {name: "deliver", disposition: "open", bound_child: "deliver-plugin-api"}}}' >"$ST/requests/req_5.json"
printf '{"requests":[{"request_id":"req_5","coordinator_of_record":"coordinate-other","request_state":"open"}]}\n' >"$ST/open_requests.json"
run --releg-imported plugin-api >/dev/null 2>&1; eq "refused: a child bound to another leg here is 9" 9 "$?"
untouched "  ... nothing done"
imp_setup
printf '{"requests":[{"request_id":"req_6","coordinator_of_record":"coordinate-other","request_state":"open"}]}\n' >"$ST/open_requests.json"
run --releg-imported plugin-api >/dev/null 2>&1; eq "refused: an open request whose binding can't be read stops the re-leg: 2" 2 "$?"
untouched "  ... nothing done"
imp_setup
jq -nc '{request_id: "req_9", request_state: "open", legs: {deliver: {name: "deliver", disposition: "open", bound_child: null}}}' >"$ST/requests/req_9.json"
run --releg-imported plugin-api >/dev/null 2>&1; eq "refused: a leg whose request this host holds is watched as before: 9" 9 "$?"
untouched "  ... nothing done"
imp_setup
rm -rf "$ST/ctx/legs"
run --releg-imported plugin-api >/dev/null 2>&1; eq "refused: a holding dispatched before leg keys is 9" 9 "$?"
untouched "  ... nothing done"
imp_setup
jq -c '.return_path = "message"' "$ST/rows/plugin-api.json" >"$T/r" && mv "$T/r" "$ST/rows/plugin-api.json"
run --releg-imported plugin-api >/dev/null 2>&1; eq "refused: a message-path holding is 9" 9 "$?"
untouched "  ... nothing done"
imp_setup
export KOTO_ATTACH_FAIL=1
run --releg-imported plugin-api >/dev/null 2>&1; eq "refused: koto refusing the attach is 9" 9 "$?"
has "  ... the new request is abandoned" "$(calls)" "koto request abandon-request req_1"
eq  "  ... the old key is open again, naming no pending request" "open null" "$(lkey req_9 deliver | jq -r '"\(.state) \(.new_request)"')"
eq  "  ... and the holding stays on its leg" "leg req_9:deliver" "$(row return_path)"
unset KOTO_ATTACH_FAIL
run --releg-imported plugin-api --rebrief >/dev/null 2>&1; eq "imported and rebrief together: usage" 2 "$?"
imp_setup
jq -c '.unit = "Feature 2: the plugin API"' "$ST/ctx/legs/req_9/deliver" >"$T/k" && mv "$T/k" "$ST/ctx/legs/req_9/deliver"
run --releg-imported plugin-api >/dev/null 2>&1
eq  "imported: an old key's unit is carried to the new key" '"Feature 2: the plugin API"' "$(lkey req_1 deliver | jq -c .unit)"
# The same worker moves, so its identity follows it (shirabe#2678); an id
# off its pattern is not carried.
imp_setup
jq -c '.harness_id = "0a1b2c3d4e5f4a6b8c7d9e0f1a2b3c4d" | .dispatch_id = "disp.w7.0002"' "$ST/ctx/legs/req_9/deliver" >"$T/k" && mv "$T/k" "$ST/ctx/legs/req_9/deliver"
run --releg-imported plugin-api >/dev/null 2>&1
eq  "imported: the old key's harness id and dispatch id are carried to the new key" "0a1b2c3d4e5f4a6b8c7d9e0f1a2b3c4d disp.w7.0002" \
    "$(lkey req_1 deliver | jq -r '"\(.harness_id) \(.dispatch_id)"')"
imp_setup
jq -c '.harness_id = "0a1b;rm" | .dispatch_id = "disp 1"' "$ST/ctx/legs/req_9/deliver" >"$T/k" && mv "$T/k" "$ST/ctx/legs/req_9/deliver"
run --releg-imported plugin-api >/dev/null 2>&1
eq  "imported: ids off their patterns are not carried" "null null" "$(lkey req_1 deliver | jq -r '"\(.harness_id) \(.dispatch_id)"')"
fi

# --- the dispatched event ----------------------------------------------------------------------------------
# A confirmed launch sends one `dispatched` event through the stand-in helper,
# whose arguments are read back whole; nothing that launches no worker sends
# one; and a helper that fails or is missing changes nothing the run prints
# or returns.

CS=coordinate-roadmap-plugin-system-20261030T090000Z
PA_S=plugin_api-""1a2b3c4d
crun() { (cd "$W/inst" && bash "$S" --session "$CS" "$@"); }
emits() { cat "$ST/emit.calls" 2>/dev/null; }
if section "deliver scope" "the dispatched event"; then
reset "$INPUT_DELIVER"
BEFORE=$(date -u +%s)
OUT=$(crun 2>/dev/null); RC=$?
AFTER=$(date -u +%s)
eq  "dispatched: the launch is confirmed" "0 session=$PA_S" "$RC $OUT"
AT=$(sed -n 's/^unit\.requested_at=//p' "$ST/emit.calls" 2>/dev/null)
if [[ $AT =~ ^[0-9]+$ ]] && [ "$AT" -ge "$BEFORE" ] && [ "$AT" -le "$AFTER" ]; then
    ok "dispatched: requested_at is when this run opened the leg, in Unix seconds"
else
    bad "dispatched: requested_at is when this run opened the leg, in Unix seconds" "[$AT] not in [$BEFORE, $AFTER]"
fi
eq  "dispatched: one call, every field the run has, the koto dir the workspace root" \
    "$(printf '%s\n' event --scope unit-cost --kind dispatched --koto-dir "$W" \
        unit.request=req_1 "unit.requested_at=$AT" unit.leg=deliver unit.topic=plugin-api \
        unit.scope_slug=roadmap-plugin-system "unit.koto_session=$CS" unit.roadmap=ROADMAP-plugin-system \
        "unit.milestone=Feature 2" unit.entry_point=deliver unit.repo=acme/widgets unit.mode=auto:no-merge \
        unit.worker_session=0 --)" \
    "$(emits)"

# Confirmed from the listing on a resumed run: the listing row's dispatch_id,
# no requested_at (an earlier run opened the leg), no roadmap (pick isn't
# read), no milestone (an issue reference), no scope slug (the session name
# isn't a coordinator run's) and no worker session (no launch output).
reset "$INPUT_SCOPE"
printf '%s' '{"dispatch_status":"dispatching","return_path":"leg req_9:scope","worker":"plugin-api","repo":"acme/widgets","entry_point":"scope","mode":"--auto","unit":"acme/widgets#12"}' >"$ST/rows/plugin-api.json"
printf '[{"name":"x","path":"/p","session_name":"%s","dispatch_id":"disp.w5.0001"}]\n' "$PA_S" >"$ST/sessions.json"
OUT=$(run 2>/dev/null); RC=$?
eq  "dispatched, resumed: confirmed from the listing" "0 session=$PA_S" "$RC $OUT"
eq  "dispatched, resumed: the listing row's dispatch id, and only the fields the run has" \
    "$(printf '%s\n' event --scope unit-cost --kind dispatched --koto-dir "$W" \
        unit.request=req_9 unit.leg=scope unit.topic=plugin-api unit.koto_session=coord \
        unit.entry_point=scope unit.repo=acme/widgets unit.mode=auto \
        unit.worker_dispatch=disp.w5.0001 --)" \
    "$(emits)"

# A message-path worker has no request or leg to name.
reset "$INPUT_DELIVER"
printf '%s' '{"dispatch_status":"dispatching","return_path":"message","worker":"plugin-api","repo":"acme/widgets","entry_point":"deliver","mode":"","unit":"Feature 2: the plugin API"}' >"$ST/rows/plugin-api.json"
printf '[{"name":"x","path":"/p","session_name":"%s"}]\n' "$PA_S" >"$ST/sessions.json"
run >/dev/null 2>&1
eq  "dispatched, message path: no request, leg, empty mode or absent dispatch id" \
    "$(printf '%s\n' event --scope unit-cost --kind dispatched --koto-dir "$W" \
        unit.topic=plugin-api unit.koto_session=coord "unit.milestone=Feature 2" \
        unit.entry_point=deliver unit.repo=acme/widgets --)" \
    "$(emits)"

# Paths that launch no worker send nothing.
reset "$INPUT_DELIVER"
crun >/dev/null 2>&1
rm -f "$ST/emit.calls"
OUT=$(crun 2>/dev/null)
eq  "no worker launched: already-dispatched sends nothing" "already-dispatched|" "$OUT|$(emits)"
printf 'plugin-api' >"$ST/ctx/report_topic"
OUT=$(crun --rebrief 2>/dev/null); RC=$?
eq  "no worker launched: --rebrief sends nothing" "0|" "$RC|$(emits)"
reset "$INPUT_SCOPE"
export NIWA_MODE=fail
crun >/dev/null 2>&1; RC=$?
eq  "no worker launched: a failed launch sends nothing" "4|" "$RC|$(emits)"

# A helper that exits non-zero, and one that is missing, leave the run's
# output, stderr and exit code as a helper that works leaves them.
reset "$INPUT_DELIVER"
OUT=$(crun 2>"$T/emit-ok.err"); RC=$?
WANT="$RC|$OUT|$(cat "$T/emit-ok.err")"
reset "$INPUT_DELIVER"
echo 3 >"$ST/emit.rc"
OUT=$(crun 2>"$T/emit-fail.err"); RC=$?
eq  "a helper that exits 3: the same exit, output and stderr" "$WANT" "$RC|$OUT|$(cat "$T/emit-fail.err")"
eq  "  ... and it was called" 1 "$(grep -c '^dispatched$' "$ST/emit.calls" 2>/dev/null)"
eq  "  ... the row still dispatched" dispatched "$(row dispatch_status)"
reset "$INPUT_DELIVER"
mv "$DW/scripts/emit-event.sh" "$T/emit-event.aside"
OUT=$(crun 2>"$T/emit-missing.err"); RC=$?
mv "$T/emit-event.aside" "$DW/scripts/emit-event.sh"
eq  "a missing helper: the same exit, output and stderr" "$WANT" "$RC|$OUT|$(cat "$T/emit-missing.err")"
eq  "  ... the row still dispatched" dispatched "$(row dispatch_status)"
fi

# --- a dispatch cut part way and run again --------------------------------------------------------------------
# The run is killed after each write it makes once niwa has launched the
# worker, then started again with the same input: the worker's ids are on its
# leg key and beside its holding, leg-origin.sh has an id to check, one
# dispatched event went out with what the cut run knew, and niwa was asked to
# launch once over both runs. Cut just before the launch, the second run makes
# it.

cut_dispatch() { # cut_dispatch before|after <call>
    cd "$W/inst" || return 1
    DC_COORD_LOG="$CL_RUN" cut_run "$1" "$2" bash "$S" --session "$CS"
    cd "$HERE" || return 1
}
ids() { lkey req_1 deliver | jq -r '"\(.harness_id) \(.dispatch_id)"'; }
origin() { (KOTO=koto; export KOTO; bash "$DW/skills/coordinate/scripts/leg-origin.sh" "$CS" req_1:deliver 2>/dev/null); }
launches() { grep -c '^niwa dispatch' "$ST/calls.log"; }
# On no route: it tests the recovery of a dispatch, not a hand-off.
if section "" "a dispatch cut part way and run again"; then
. "$HERE/testdata/test_cut.sh"
for help in json lineage; do
    # What a run that isn't cut sends and keeps.
    reset "$INPUT_DELIVER"
    export NIWA_HELP=$help NIWA_HID=$JHID NIWA_DID=$JDID
    mkdir -p "$ST/requests"
    crun >/dev/null 2>&1
    WANT_EMIT=$(emits | sed '/^unit\.requested_at=/d') WANT_ID=$(jq -cS . "$ST/identity/plugin-api.json")
    eq "cut, $help: a run that isn't cut leaves nothing owed" false "$(jq -r .owed "$ST/ctx/coord/dispatch_owed/plugin-api.json")"
    n=1
    while [ "$n" -le 12 ]; do
        reset "$INPUT_DELIVER"
        export NIWA_HELP=$help NIWA_HID=$JHID NIWA_DID=$JDID
        mkdir -p "$ST/requests"
        # The marker's two writes: kept before the holding reads dispatched,
        # and marked done after the event. The row's own write goes through the
        # record's stand-in, cut below.
        CUT_NTH=$n cut_dispatch after "koto context add $CS coord/dispatch_owed/* *"
        cut_hit || break
        OUT=$(crun 2>"$T/err"); RC=$?
        # Cut before the row reads dispatched, the run confirms what it finds;
        # after it, the run finishes what was owed.
        case "$n" in 1) WANT="0 session=$NIWA_NAME" ;; *) WANT="0 already-dispatched" ;; esac
        eq "cut, $help: cut after write $n of the marker and run again" "$WANT" "$RC $OUT"
        eq "  ... the leg key holds the worker's ids" "$JHID $JDID" "$(ids)"
        eq "  ... the ids are beside the holding" "$WANT_ID" "$(jq -cS . "$ST/identity/plugin-api.json")"
        eq "  ... the event went out once, as a run that isn't cut sends it" "$WANT_EMIT" "$(emits | sed '/^unit\.requested_at=/d')"
        eq "  ... niwa was asked to launch once" 1 "$(launches)"
        n=$((n + 1))
    done
    eq "cut, $help: both writes of the marker were cut" 3 "$n"

    # Cut between the event and the marker's second write: nothing says the
    # event went out, so it goes out again, never not at all.
    reset "$INPUT_DELIVER"
    export NIWA_HELP=$help NIWA_HID=$JHID NIWA_DID=$JDID
    mkdir -p "$ST/requests"
    CUT_NTH=2 cut_dispatch before "koto context add $CS coord/dispatch_owed/* *"
    cut_hit && ok "cut, $help: cut between the event and its marker" || bad "cut, $help: cut between the event and its marker" "$(cat "$T/cut/err")"
    eq "  ... the event went out" "$WANT_EMIT" "$(emits | sed '/^unit\.requested_at=/d')"
    OUT=$(crun 2>"$T/err"); RC=$?
    eq "  ... and run again, it finishes" "0 already-dispatched" "$RC $OUT"
    eq "  ... the event went out a second time" "$(printf '%s\n%s' "$WANT_EMIT" "$WANT_EMIT")" "$(emits | sed '/^unit\.requested_at=/d')"
    eq "  ... niwa was asked to launch once" 1 "$(launches)"
done

# Cut before the row reads dispatched, and the worker gone from the listing by
# the next run: its leg shows it started, and the marker still names it.
reset "$INPUT_DELIVER"
export NIWA_HELP=json NIWA_HID=$JHID NIWA_DID=$JDID
mkdir -p "$ST/requests"
CUT_NTH=1 cut_dispatch after "koto context add $CS coord/dispatch_owed/* *"
cut_hit && ok "cut, worker gone: cut once the marker is kept" || bad "cut, worker gone: cut once the marker is kept" "$(cat "$T/cut/err")"
printf '[]\n' >"$ST/sessions.json"
jq -c '.legs.deliver.bound_child = "deliver-plugin-api"' "$ST/requests/req_1.json" >"$T/k" && mv "$T/k" "$ST/requests/req_1.json"
OUT=$(crun 2>"$T/err"); RC=$?
eq "cut, worker gone, its leg bound: settled under the name the marker holds" "0 session=$NIWA_NAME dispatched" "$RC $OUT $(row dispatch_status)"
eq "  ... the leg key holds the worker's ids" "$JHID $JDID" "$(ids)"
eq "  ... niwa was asked to launch once" 1 "$(launches)"

# Cut as soon as the holding reads dispatched: a stand-in for the record's
# writer that kills the run's group after that write.
reset "$INPUT_DELIVER"
export NIWA_HELP=json NIWA_HID=$JHID NIWA_DID=$JDID RECORD_WORK='[{"item": "Feature 2", "kind": "rework", "next": "redo"}]'
mkdir -p "$ST/requests"
# held_cut: the dispatch, killed there.
held_cut() {
    local real=$DC_RECORD_HOLDING
    export HOLDING_REAL=$real DC_RECORD_HOLDING="$T/holding-cut.sh"
    cut_dispatch before 'koto cut-here'
    export DC_RECORD_HOLDING=$real
}
cat >"$T/holding-cut.sh" <<'EOF'
#!/usr/bin/env bash
bash "$HOLDING_REAL" "$@" || exit
case " $* " in
    *" --row-file "*) [ "$(cat "$ST"/rows/plugin-api.json | jq -r .dispatch_status)" != dispatched ] || exec koto cut-here ;;
esac
EOF
held_cut
cut_hit && ok "cut: the run is killed once its holding reads dispatched" || bad "cut: the run is killed once its holding reads dispatched" "$(cat "$T/cut/err")"
eq "  ... the row reads dispatched, and its leg key holds no id yet" "dispatched null null" "$(row dispatch_status) $(ids)"
eq "  ... so leg-origin.sh can't check it" "origin=unchecked" "$(origin)"
eq "  ... and no event went out" "" "$(emits)"
OUT=$(crun 2>"$T/err"); RC=$?
eq "cut: run again, it finishes" "0 already-dispatched" "$RC $OUT"
eq "  ... the leg key holds the worker's ids" "$JHID $JDID" "$(ids)"
case "$(origin)" in
    'origin=unchecked'|'') bad "  ... leg-origin.sh has an id to check" "$(origin)" ;;
    *) ok "  ... leg-origin.sh has an id to check" ;;
esac
eq "  ... one dispatched event went out, with the time the leg was opened" "1 1" \
    "$(grep -c '^dispatched$' "$ST/emit.calls") $(grep -Ec '^unit\.requested_at=[0-9]+$' "$ST/emit.calls")"
eq "  ... the rework row it answers is removed" 1 "$(grep -c -- '--done Feature 2 --kind rework' "$ST/calls.log")"
eq "  ... niwa was asked to launch once over both runs" 1 "$(launches)"
: >"$ST/calls.log"
OUT=$(crun 2>"$T/err"); RC=$?
eq "cut: a third run sends and launches nothing" "0 already-dispatched|1|0" \
    "$RC $OUT|$(grep -c '^dispatched$' "$ST/emit.calls")|$(launches)"
# A marker another dispatch of the topic left is not this one's.
jq -c '.owed = true | .return_path = "leg req_0:deliver"' "$ST/ctx/coord/dispatch_owed/plugin-api.json" >"$T/k" && mv "$T/k" "$ST/ctx/coord/dispatch_owed/plugin-api.json"
OUT=$(crun 2>"$T/err"); RC=$?
eq "cut: a marker for another leg is left alone" "0 already-dispatched|1" "$RC $OUT|$(grep -c '^dispatched$' "$ST/emit.calls")"
# A dispatch that passed a grant, cut around its launch. The run after it reads
# the coordinator's authority again. Finishing passes nothing on, so a worker
# already launched is finished whatever that read says, the refusal printed; a
# run that would launch is refused as a first one is.
for at in row marker launch; do
    for again in held lost failed; do
        reset "$(jq -c '.grant = ["merge-pr"]' <<<"$INPUT_DELIVER")"
        export NIWA_HELP=grant NIWA_HID=$JHID NIWA_DID=$JDID
        mkdir -p "$ST/requests"
        # What finishing prints, and the harness id it can know: before the
        # marker, niwa's output is lost with the run and the listing names none.
        case "$at" in
            row) held_cut; WANT="0 already-dispatched" WANT_IDS="$JHID $JDID" ;;
            marker) cut_dispatch after "koto context add $CS coord/dispatch_owed/* *"
                WANT="0 session=$NIWA_NAME" WANT_IDS="$JHID $JDID" ;;
            launch) cut_dispatch after 'niwa dispatch Y*'
                WANT="0 session=$NIWA_NAME" WANT_IDS="null $JDID" ;;
        esac
        L="cut at the $at, grant then $again"
        cut_hit && ok "$L: the worker was launched" || bad "$L: the worker was launched" "$(cat "$T/cut/err")"
        rm -f "$ST/authority.calls"
        case "$again" in
            lost) export NIWA_AUTH_GRANT=close-issue ;;
            failed) export NIWA_AUTH=hang NIWA_LOOKUP_SECONDS=1 ;;
        esac
        OUT=$(crun 2>"$T/err"); RC=$?
        eq "$L: run again, it finishes" "$WANT dispatched" "$RC $OUT $(row dispatch_status)"
        eq "  ... after one fresh authority read" 1 "$(auth_calls)"
        eq "  ... with the ids kept, one event and one launch" "$WANT_IDS 1 1" "$(ids) $(grep -c '^dispatched$' "$ST/emit.calls") $(launches)"
        [ "$again" != held ] || continue
        has "  ... saying the grant is refused" "$(cat "$T/err")" "refused: grant: the coordinator's fresh authority read"
        OUT=$(crun 2>"$T/err"); RC=$?
        eq "  ... and with nothing owed the refusal stands" "1 " "$RC $OUT"
    done
done
for again in lost failed; do
    reset "$(jq -c '.grant = ["merge-pr"]' <<<"$INPUT_DELIVER")"
    export NIWA_HELP=grant NIWA_HID=$JHID NIWA_DID=$JDID
    mkdir -p "$ST/requests"
    cut_dispatch before 'niwa dispatch Y*'
    cut_hit && ok "cut before the launch, grant then $again: no worker" || bad "cut before the launch, grant then $again: no worker" "$(cat "$T/cut/err")"
    case "$again" in
        lost) export NIWA_AUTH_GRANT=close-issue ;;
        failed) export NIWA_AUTH=hang NIWA_LOOKUP_SECONDS=1 ;;
    esac
    OUT=$(crun 2>"$T/err"); RC=$?
    eq "  ... run again, it is refused and launches nothing" "1  dispatching 0" "$RC $OUT $(row dispatch_status) $(launches)"
    eq "  ... and sends no event" "" "$(emits)"
done
# A marker that can't be written changes nothing a run prints or does.
reset "$INPUT_DELIVER"
export NIWA_HELP=json NIWA_HID=$JHID NIWA_DID=$JDID
OUT=$(KOTO_ADD_FAIL_KEY=coord/dispatch_owed/plugin-api.json crun 2>"$T/err"); RC=$?
eq "cut: a marker that can't be written still dispatches" "0 session=$NIWA_NAME $JHID $JDID 1" "$RC $OUT $(ids) $(launches)"
has "  ... and says so" "$(cat "$T/err")" "could not keep what the dispatch of plugin-api owes"

# Stopped just before niwa dispatch: the row is written, no worker exists.
reset "$INPUT_DELIVER"
export NIWA_HELP=json NIWA_HID=$JHID NIWA_DID=$JDID
mkdir -p "$ST/requests"
cut_dispatch before 'niwa dispatch Y*'
cut_hit && ok "cut: the run is killed just before niwa dispatch" || bad "cut: the run is killed just before niwa dispatch" "$(cat "$T/cut/err")"
eq "  ... the holding reads dispatching and nothing was launched" "dispatching 0" "$(row dispatch_status) $(launches)"
OUT=$(crun 2>"$T/err"); RC=$?
eq "cut: run again, it launches the worker, once" "0 session=$NIWA_NAME dispatched 1" "$RC $OUT $(row dispatch_status) $(launches)"
eq "  ... with its ids kept and one event sent" "$JHID $JDID 1" "$(ids) $(grep -c '^dispatched$' "$ST/emit.calls")"
fi

# --- the role on a coordinator's brief ---------------------------------------------------------------------
#
# docs/designs/DESIGN-coordinator-named-roles.md, Decision 2; PRD R5 and R7;
# docs/designs/DESIGN-coordinate-successor-role.md. dispatch-worker.sh writes
# the input's role itself and reads no Run role row on the worker path:
# manager for a lane on a new dispatch, nothing for a worker or a --rebrief
# of a held lane unless its input has role_change. A coordinate brief naming
# this run's own scope, as coord-log.sh run-facts reports it (the stand-in
# above), would start this run's successor, and is refused naming
# --successor, the one route to a successor. The run here has a real
# coordinator session name, whose scope slug is roadmap-plugin-system; the
# test reads the facts, never that name.
RS=coordinate-roadmap-plugin-system-20261101T090000Z
rrun() { (cd "$W/inst" && DC_COORD_LOG="$CL_RUN" bash "$S" --session "$RS" "$@"); }
CBRIEF="$W/.niwa/dispatch-briefs/plugin-api.md"
# legnorm: a coordinate brief's invocation carries the caller's leg
# (shirabe#2681); the request id varies by stub, so the leg reads <req>.
legnorm() { sed -E 's/--koto-leg=[A-Za-z0-9_-]+:coordinate/--koto-leg=<req>:coordinate/'; }
role_line() { grep -F -- '--role' "$CBRIEF" | legnorm; }
INPUT_OWN=$(jq -c '.entry_point = "coordinate" | .entry_args = ["docs/roadmaps/ROADMAP-plugin-system.md"] | .run_mode = ""' <<<"$INPUT_DELIVER")
INPUT_LANE=$(jq -c '.entry_point = "coordinate" | .entry_args = ["docs/roadmaps/ROADMAP-sub.md"] | .run_mode = ""' <<<"$INPUT_DELIVER")
POSTURE='{"grant_check":{"lookup":"answered","state":"bound","binding":"mapping","level":"autonomous","grant":["merge-pr","close-issue"],"parent":{"instance":"ws+root-coord"}}}'
FIRST_TOKEN="entry_args: the first token must be the positional argument, one line, not a flag"
# own_untouched <label>: the dispatch just run wrote, rendered and launched
# nothing for the topic: no holding row, no request, no legs/ key, no record
# write, no --successor write, no brief or lock file, no niwa dispatch.
own_untouched() {
    if [ -n "$(ls -A "$ST/rows" 2>/dev/null)" ]; then bad "$1: no holding row" "$(ls "$ST/rows")"; else ok "$1: no holding row"; fi
    eq  "$1: no request, record write, --successor write or launch" "" "$(grep -E '^niwa dispatch|record write|request create|state-stored-set|--successor' "$ST/calls.log")"
    if [ -e "$ST/ctx/legs" ]; then bad "$1: no legs/ key" "$(cd "$ST/ctx" && find legs -type f)"; else ok "$1: no legs/ key"; fi
    if [ -e "$CBRIEF" ] || [ -e "$W/.niwa/dispatch-briefs/.plugin-api.lock" ]; then
        bad "$1: no brief or lock file for the topic" "$(ls -A "$W/.niwa/dispatch-briefs")"
    else
        ok "$1: no brief or lock file for the topic"
    fi
}
# own_refused <label> <exit> <run> <scope words>: refused as this run's own
# scope, naming the --successor mode, with nothing written.
own_refused() {
    eq  "$1: exit 1" 1 "$2"
    has "$1: names the --successor mode" "$(cat "$T/err")" "dispatch-worker.sh --session $3 --successor"
    has "$1: ... and successor_input.json" "$(cat "$T/err")" "and its input in successor_input.json"
    has "$1: ... naming the run's own scope" "$(cat "$T/err")" "this coordinate brief names this run's own $4, so it would start this run's successor"
    lacks "$1: ... and no role row command" "$(cat "$T/err")" "--run role"
    own_untouched "$1"
}
if section "" "the role on a coordinator's brief"; then
# The run's own roadmap, its record holding director, and holding no role row:
# refused either way, before anything is written, read or locked.
for rec in director ""; do
    reset "$INPUT_OWN"; export RECORD_ROLE=$rec NIWA_HELP=grant; printf '%s' "$POSTURE" >"$ST/ctx/coord/posture.json"
    run >/dev/null 2>"$T/err"
    own_refused "own scope, role row [${rec:-none}]" "$?" coord "roadmap docs/roadmaps/ROADMAP-plugin-system.md"
    has "own scope, role row [${rec:-none}]: run-facts was read" "$(calls)" "coord-log run-facts --session coord"
done
# Whatever the input's role, successor and grant fields say.
reset "$(jq -c '.role = "director" | .successor = true | .grant = "own" | .goal = "You are the director now."' <<<"$INPUT_OWN")"
export RECORD_ROLE=manager NIWA_HELP=grant; printf '%s' "$POSTURE" >"$ST/ctx/coord/posture.json"
run >/dev/null 2>"$T/err"
own_refused "own scope, the input naming a role, successor and own" "$?" coord "roadmap docs/roadmaps/ROADMAP-plugin-system.md"
# Before pick's unit checks: a unit pick marked paused or verdict owed exits
# 1, not 10.
for mark in '.paused = "s4"' '.verdict_owed = true'; do
    reset "$INPUT_OWN"; export RECORD_ROLE=director
    printf '%s' "$PICK_ROADMAP" | jq -c "(.units[] | select(.unit == \"Feature 2\")) |= ($mark)" >"$ST/ctx/coord/pick.json"
    run >/dev/null 2>"$T/err"
    own_refused "own scope, the unit marked [$mark]" "$?" coord "roadmap docs/roadmaps/ROADMAP-plugin-system.md"
done

# The facts, not the session name. A run named for plugin-system whose facts
# name sub: the plugin-system brief is a lane, the sub brief its own.
reset "$INPUT_OWN"; export RECORD_ROLE=director CL_NAME=sub
rrun >/dev/null 2>"$T/err"; eq "facts over name: a brief naming the session name's roadmap is a lane, exit 0" 0 "$?"
eq  "facts over name: ... rendering --role manager" 'Run `/shirabe:coordinate docs/roadmaps/ROADMAP-plugin-system.md --role manager --koto-leg=<req>:coordinate` in acme/widgets.' "$(role_line)"
eq  "facts over name: ... and writing its holding" dispatched "$(row dispatch_status)"
reset "$INPUT_LANE"; export RECORD_ROLE=director CL_NAME=sub
rrun >/dev/null 2>"$T/err"
own_refused "facts over name: a brief naming the facts' roadmap" "$?" "$RS" "roadmap docs/roadmaps/ROADMAP-sub.md"
# A run named coord carries no scope slug; its facts name plugin-system.
reset "$INPUT_OWN"; export RECORD_ROLE=manager
run >/dev/null 2>"$T/err"
own_refused "facts over name: a run named coord" "$?" coord "roadmap docs/roadmaps/ROADMAP-plugin-system.md"

# A discipline run's own scope: the tokens in either order, with or without
# successor in the input.
for args in '["--discipline", "ci-health", "--host", "acme/widgets"]' '["--host", "acme/widgets", "--discipline", "ci-health"]'; do
    for succ in false true; do
        reset "$(jq -c --argjson a "$args" --argjson s "$succ" '.entry_point = "coordinate" | .entry_args = $a | .run_mode = "" | if $s then .successor = true else . end' <<<"$INPUT_DELIVER")"
        export RECORD_ROLE=director CL_SCOPE=discipline CL_NAME=ci-health CL_REPO=acme/widgets
        run >/dev/null 2>"$T/err"
        own_refused "own discipline $args, successor $succ" "$?" coord "discipline ci-health on acme/widgets"
        lacks "own discipline $args, successor $succ: no first-token refusal" "$(cat "$T/err")" "$FIRST_TOKEN"
    done
done
# Not its own: another name or another host keeps the first-token refusal; a
# lane on a discipline run is a manager.
for args in '["--discipline", "release", "--host", "acme/widgets"]' '["--discipline", "ci-health", "--host", "acme/other"]'; do
    reset "$(jq -c --argjson a "$args" '.entry_point = "coordinate" | .entry_args = $a | .run_mode = ""' <<<"$INPUT_DELIVER")"
    export RECORD_ROLE=director CL_SCOPE=discipline CL_NAME=ci-health CL_REPO=acme/widgets
    run >/dev/null 2>"$T/err"; eq "not own, discipline $args: exit 1" 1 "$?"
    has "not own, discipline $args: the first-token refusal" "$(cat "$T/err")" "$FIRST_TOKEN"
    lacks "not own, discipline $args: no --successor" "$(cat "$T/err")" "--successor"
done
reset "$INPUT_LANE"; export RECORD_ROLE=director CL_SCOPE=discipline CL_NAME=ci-health CL_REPO=acme/widgets
run >/dev/null 2>"$T/err"; eq "not own: a lane on a discipline run exits 0" 0 "$?"
eq  "not own: ... rendering --role manager" 'Run `/shirabe:coordinate docs/roadmaps/ROADMAP-sub.md --role manager --koto-leg=<req>:coordinate` in acme/widgets.' "$(role_line)"
# The discipline tokens on a roadmap run: the first-token refusal.
reset "$(jq -c '.entry_point = "coordinate" | .entry_args = ["--discipline", "ci-health", "--host", "acme/widgets"] | .run_mode = ""' <<<"$INPUT_DELIVER")"
export RECORD_ROLE=director
run >/dev/null 2>"$T/err"; eq "not own: discipline tokens on a roadmap run exit 1" 1 "$?"
has "not own: ... with the first-token refusal" "$(cat "$T/err")" "$FIRST_TOKEN"
lacks "not own: ... and no --successor" "$(cat "$T/err")" "--successor"

# Facts that can't be read: a lane isn't launched, exit 2, nothing written.
for frc in 1 2; do
    reset "$INPUT_LANE"; export RECORD_ROLE=manager CL_FACTS_RC=$frc
    run >/dev/null 2>"$T/err"; eq "facts unreadable ($frc): a lane exits 2" 2 "$?"
    has "facts unreadable ($frc): names coord-log.sh run-facts and its exit" "$(cat "$T/err")" "coord-log.sh run-facts exit $frc"
    own_untouched "facts unreadable ($frc)"
done

# A lane: manager, whatever the run records and whatever the input says.
for rec in manager director; do
    reset "$(jq -c '.role = "director" | .held_rerender = true | .role_change_by = "lane-coord" | .goal = "You are the director of the sub roadmap."' <<<"$INPUT_LANE")"
    export RECORD_ROLE=$rec NIWA_HELP=grant
    rrun >/dev/null 2>"$T/err"; eq "role: a lane dispatched by a run recorded $rec exits 0" 0 "$?"
    eq  "role: ... renders --role manager alone" 'Run `/shirabe:coordinate docs/roadmaps/ROADMAP-sub.md --role manager --koto-leg=<req>:coordinate` in acme/widgets.' "$(role_line)"
    lacks "role: ... with no fresh-args clause (held_rerender is never the input's)" "$(cat "$CBRIEF")" 'into a fresh `$ARGS_DIR/args.json` first'
    eval "LANE_$rec=\$(grep '^niwa dispatch' \"\$ST/calls.log\")"
done

# --- a coordinator's profile and prompt ---------------------------------------------------
#
# A coordinator (entry point coordinate) asks for niwa's coordinator dispatch
# profile when the help lists --profile, and its prompt starts with its
# invocation on a line of its own whatever niwa takes. Any other worker asks
# for no profile and keeps the prompt it had.
reset "$INPUT_LANE"; export RECORD_ROLE=manager NIWA_HELP=profile
rrun >/dev/null 2>"$T/err"; eq "profile: a lane exits 0" 0 "$?"
LAUNCHED=$(grep '^niwa dispatch' "$ST/calls.log")
has "profile: a lane asks for --profile coordinator" "$LAUNCHED" "[--profile] [coordinator]"
eq  "profile: ... once" 1 "$(grep -o -e '\[--profile\]' <<<"$LAUNCHED" | wc -l | tr -d ' ')"
eq  "profile: ... in one launch" 1 "$(grep -c '^niwa dispatch' "$ST/calls.log")"
eq  "profile: its prompt's first line is its invocation" '/shirabe:coordinate docs/roadmaps/ROADMAP-sub.md --role manager --koto-leg=<req>:coordinate' "$(head -1 "$ST/prompt" | legnorm)"
eq  "profile: ... then a blank line" "" "$(sed -n 2p "$ST/prompt")"
case "$(sed -n 3p "$ST/prompt")" in
    "You are working for the owner on acme/widgets. Work in acme/widgets. Stop at: "*" Read $CBRIEF for your complete task brief, then do it.") ok "profile: ... then the authority, the repo, the stop and the brief" ;;
    *) bad "profile: ... then the authority, the repo, the stop and the brief" "$(cat "$ST/prompt")" ;;
esac
lacks "profile: ... and no sentence asking it to run the skill" "$(cat "$ST/prompt")" 'Run `/shirabe:coordinate'
eq  "profile: nothing said about a dropped flag" "" "$(grep 'takes no --profile' "$T/err")"

# A niwa without --profile: no flag and a stderr line, the prompt the same.
for help in grant lineage old; do
    reset "$INPUT_LANE"; export RECORD_ROLE=manager NIWA_HELP=$help
    rrun >/dev/null 2>"$T/err"; eq "profile, niwa without it ($help): exit 0" 0 "$?"
    lacks "profile, niwa without it ($help): no --profile" "$(grep '^niwa dispatch' "$ST/calls.log")" "[--profile]"
    has "profile, niwa without it ($help): says so" "$(cat "$T/err")" "takes no --profile, so the worker is launched without the coordinator profile"
    eq  "profile, niwa without it ($help): the prompt still starts with the invocation" '/shirabe:coordinate docs/roadmaps/ROADMAP-sub.md --role manager --koto-leg=<req>:coordinate' "$(head -1 "$ST/prompt" | legnorm)"
done

# A worker: no profile, nothing said, and the prompt it always had.
for help in profile grant; do
    reset "$INPUT_DELIVER"; export NIWA_HELP=$help
    run >/dev/null 2>"$T/err"; eq "profile, a worker ($help): exit 0" 0 "$?"
    lacks "profile, a worker ($help): no --profile" "$(grep '^niwa dispatch' "$ST/calls.log")" "[--profile]"
    eq  "profile, a worker ($help): nothing said" "" "$(grep -- '--profile' "$T/err")"
    case "$(cat "$ST/prompt")" in
        "You are working for the owner on acme/widgets. Run \`/shirabe:deliver "*"\` in acme/widgets, and stop at: "*" for your complete task brief, then do it.") ok "profile, a worker ($help): the prompt as before" ;;
        *) bad "profile, a worker ($help): the prompt as before" "$(cat "$ST/prompt")" ;;
    esac
    eq  "profile, a worker ($help): one line" 1 "$(wc -l <"$ST/prompt" | tr -d ' ')"
done

# launch.profile names the profile, for a coordinator or any worker.
reset "$(jq -c '.launch = {"profile": "coordinator-window"}' <<<"$INPUT_LANE")"; export RECORD_ROLE=manager NIWA_HELP=profile
rrun >/dev/null 2>"$T/err"; eq "profile named: a lane exits 0" 0 "$?"
LAUNCHED=$(grep '^niwa dispatch' "$ST/calls.log")
has "profile named: the lane asks for the named one" "$LAUNCHED" "[--profile] [coordinator-window]"
lacks "profile named: ... not the default" "$LAUNCHED" "[--profile] [coordinator]"
# niwa's profile grammar has no length cap, so a name over 64 characters is taken.
printf -v LONG '%070d' 0; LONG=coordinator-${LONG//0/a}
reset "$(jq -c --arg p "$LONG" '.launch = {"profile": $p}' <<<"$INPUT_LANE")"; export RECORD_ROLE=manager NIWA_HELP=profile
rrun >/dev/null 2>"$T/err"; eq "profile over 64 characters: a lane exits 0" 0 "$?"
has "profile over 64 characters: the lane asks for it" "$(grep '^niwa dispatch' "$ST/calls.log")" "[--profile] [$LONG]"
reset "$(jq -c '.launch = {"profile": "worker"}' <<<"$INPUT_DELIVER")"; export NIWA_HELP=profile
run >/dev/null 2>&1; eq "profile named: a worker exits 0" 0 "$?"
has "profile named: the worker asks for it" "$(grep '^niwa dispatch' "$ST/calls.log")" "[--profile] [worker]"
reset "$(jq -c '.launch = {"profile": "worker"}' <<<"$INPUT_DELIVER")"; export NIWA_HELP=grant
run >/dev/null 2>"$T/err"; eq "profile named, niwa without it: exit 0" 0 "$?"
lacks "profile named, niwa without it: no --profile" "$(grep '^niwa dispatch' "$ST/calls.log")" "[--profile]"
has "profile named, niwa without it: says so" "$(cat "$T/err")" "takes no --profile, so the worker is launched without the worker profile"

# niwa refusing the default as undeclared: once more without it, one session.
reset "$INPUT_LANE"; export RECORD_ROLE=manager NIWA_HELP=profile NIWA_MODE=refuse-profile
OUT=$(rrun 2>"$T/err"); RC=$?
eq  "profile undeclared: exit 0" "0 session=$NIWA_NAME" "$RC $OUT"
eq  "profile undeclared: two launches" 2 "$(grep -c '^niwa dispatch' "$ST/calls.log")"
has "profile undeclared: the first asks for it" "$(grep '^niwa dispatch' "$ST/calls.log" | head -1)" "[--profile] [coordinator]"
lacks "profile undeclared: the second doesn't" "$(grep '^niwa dispatch' "$ST/calls.log" | tail -1)" "[--profile]"
eq  "profile undeclared: ... and is otherwise the same launch" "$(grep '^niwa dispatch' "$ST/calls.log" | head -1 | sed 's/ \[--profile\] \[coordinator\]//')" "$(grep '^niwa dispatch' "$ST/calls.log" | tail -1)"
has "profile undeclared: niwa's refusal passed on" "$(cat "$T/err")" 'unknown dispatch profile "coordinator"'
has "profile undeclared: ... and the relaunch said" "$(cat "$T/err")" "niwa refused the coordinator profile, so plugin-api is launched without it"
eq  "profile undeclared: the row dispatched" dispatched "$(row dispatch_status)"
# A profile the input named is never dropped: its refusal is the failure.
reset "$(jq -c '.launch = {"profile": "coordinator"}' <<<"$INPUT_LANE")"; export RECORD_ROLE=manager NIWA_HELP=profile NIWA_MODE=refuse-profile
rrun >/dev/null 2>"$T/err"; eq "profile named and refused: exit 4" 4 "$?"
eq  "profile named and refused: one launch" 1 "$(grep -c '^niwa dispatch' "$ST/calls.log")"
eq  "profile named and refused: the row dispatch-failed" dispatch-failed "$(row dispatch_status)"
unset NIWA_MODE

# A malformed launch.profile: refused before anything is written or launched.
for l in '{"profile": "Coordinator"}' '{"profile": "-x"}' '{"profile": "a b"}' '{"profile": 7}' '{"profile": ""}' '{"profile": "lean\n"}'; do
    reset "$(jq -c --argjson l "$l" '.launch = $l' <<<"$INPUT_LANE")"; export RECORD_ROLE=manager NIWA_HELP=profile
    rrun >/dev/null 2>"$T/err"; eq "profile refused $l: exit 1" 1 "$?"
    eq  "profile refused $l: nothing written or launched" "" "$(grep -E '^niwa dispatch|record write|request create' "$ST/calls.log")"
    has "profile refused $l: says why" "$(cat "$T/err")" "launch: profile must be a dispatch profile name"
done
eq  "role: a lane's whole niwa dispatch, prompt and grant, is byte-identical for a run recorded manager or director" "$LANE_manager" "$LANE_director"

# A coordinator's launch carries --purpose delivery beside its profile when
# the help lists --purpose, and launch.purpose evaluation passes that instead;
# a niwa without it gets none and one stderr line.
reset "$INPUT_LANE"; export RECORD_ROLE=manager NIWA_HELP=purpose
rrun >/dev/null 2>"$T/err"; eq "purpose: a lane exits 0" 0 "$?"
LAUNCHED=$(grep '^niwa dispatch' "$ST/calls.log")
has "purpose: a lane's launch carries --purpose delivery" "$LAUNCHED" "[--purpose] [delivery]"
has "purpose: ... beside --profile coordinator" "$LAUNCHED" "[--profile] [coordinator]"
eq  "purpose: ... once" 1 "$(grep -o -e '\[--purpose\]' <<<"$LAUNCHED" | wc -l | tr -d ' ')"
reset "$(jq -c '.launch = {"purpose": "evaluation"}' <<<"$INPUT_LANE")"; export RECORD_ROLE=manager NIWA_HELP=purpose
rrun >/dev/null 2>"$T/err"; eq "purpose evaluation: a lane exits 0" 0 "$?"
has "purpose evaluation: a lane's launch carries --purpose evaluation" "$(grep '^niwa dispatch' "$ST/calls.log")" "[--purpose] [evaluation]"
reset "$INPUT_LANE"; export RECORD_ROLE=manager NIWA_HELP=profile
rrun >/dev/null 2>"$T/err"; eq "purpose, niwa without it: a lane exits 0" 0 "$?"
lacks "purpose, niwa without it: a lane's launch has no --purpose" "$(grep '^niwa dispatch' "$ST/calls.log")" "[--purpose]"
eq  "purpose, niwa without it: one stderr line names it" 1 "$(grep -c 'takes no --purpose' "$T/err")"
fi

if section "deliver" "the role: a worker's brief has none"; then
# A worker: no role line, whatever the input gave.
reset "$INPUT_DELIVER"; run >/dev/null 2>&1; cp "$CBRIEF" "$T/plain.md"; cp "$ST/prompt" "$T/plain.prompt"
reset "$(jq -c '.role = "manager" | .held_rerender = true | .role_change_by = "lane-coord"' <<<"$INPUT_DELIVER")"; export RECORD_ROLE=director
run >/dev/null 2>&1; eq "role: a worker dispatch with role fields in its input exits 0" 0 "$?"
cmp -s "$CBRIEF" "$T/plain.md" && ok "role: ... its brief is byte-identical to one without them" || bad "role: ... its brief is byte-identical to one without them" "$(diff "$T/plain.md" "$CBRIEF")"
cmp -s "$ST/prompt" "$T/plain.prompt" && ok "role: ... and so is its prompt" || bad "role: ... and so is its prompt"
fi

if section "" "role_change on a held lane"; then
# role_change on a --rebrief of a held coordinate lane: --role <new> with this
# run's own address (its Run coordinator row, the brief's reports_to) as
# --role-change-by, whatever the input names.
reset "$INPUT_LANE"; export RECORD_ROLE=director
rrun >/dev/null 2>&1; eq "role: the lane is dispatched" 0 "$?"
printf 'plugin-api' >"$ST/ctx/report_topic"
jq -c '.role_change = "director" | .role_change_by = "someone-else" | .role = "manager"' "$ST/ctx/brief_input.json" >"$ST/b" && mv "$ST/b" "$ST/ctx/brief_input.json"
: >"$ST/calls.log"
OUT=$(rrun --rebrief 2>"$T/err"); RC=$?
eq  "role_change: a --rebrief of a held lane exits 0" 0 "$RC"
has "role_change: ... and writes the brief" "$OUT" "brief=$CBRIEF"
eq  "role_change: ... its invocation carries --role director and the change flags naming this run's address" \
    'Run `/shirabe:coordinate docs/roadmaps/ROADMAP-sub.md --role director --role-change-by lane-coord --role-change-source dispatcher` in acme/widgets.' "$(role_line)"
has "role_change: ... the address the brief reports to" "$(cat "$CBRIEF")" 'addressed to `lane-coord`'
has "role_change: ... and the fresh-args clause" "$(cat "$CBRIEF")" 'into a fresh `$ARGS_DIR/args.json` first'
eq  "role_change: ... launching nothing" 0 "$(grep -c '^niwa dispatch' "$ST/calls.log")"
# A plain --rebrief of the same lane: no --role at all, so it never undoes the
# change; it isn't a new dispatch.
jq -c 'del(.role_change, .role_change_by)' "$ST/ctx/brief_input.json" >"$ST/b" && mv "$ST/b" "$ST/ctx/brief_input.json"
OUT=$(rrun --rebrief 2>"$T/err"); RC=$?
eq  "role: a plain --rebrief of the held lane exits 0" 0 "$RC"
has "role: ... and writes a brief" "$OUT" "brief=$CBRIEF"
lacks "role: ... with no --role at all" "$(cat "$CBRIEF")" "--role"
has "role: ... its invocation the positional alone" "$(cat "$CBRIEF")" 'Run `/shirabe:coordinate docs/roadmaps/ROADMAP-sub.md` in acme/widgets.'
has "role: ... and the fresh-args clause" "$(cat "$CBRIEF")" 'into a fresh `$ARGS_DIR/args.json` first'
# The lane, changed to director, dispatched again under a new topic: a new
# dispatch renders --role manager, which the opener refuses role-mismatch
# against the lane's director row (coordinate-takeover_engine_test.sh, case
# 11), so stopping a lane and dispatching it again can't carry a change.
printf 'sub-again' >"$ST/ctx/dispatch_topic"
sealed sub-again
jq -c '.topic = "sub-again" | .role_change = null | del(.role_change)' "$ST/ctx/brief_input.json" >"$ST/b" && mv "$ST/b" "$ST/ctx/brief_input.json"
# The fake niwa's session name follows the topic; it's assembled from parts so
# the fixture doesn't read as a real instance name to the public-content scan.
SUFFIX=1a2b3c4d
NIWA_NAME="sub_again-$SUFFIX" rrun >/dev/null 2>"$T/err"; eq "role: the lane dispatched again under a new topic exits 0" 0 "$?"
eq  "role: ... and renders --role manager, never the changed role" 'Run `/shirabe:coordinate docs/roadmaps/ROADMAP-sub.md --role manager --koto-leg=<req>:coordinate` in acme/widgets.' \
    "$(grep -F -- '--role' "$W/.niwa/dispatch-briefs/sub-again.md" | legnorm)"
# An address over the opener's 80-character --role-change-by limit: the
# re-brief is refused at render, exit 1, the holding and brief as they were.
LONGA=$(printf '%081d' 0 | tr 0 a)
reset "$INPUT_LANE"; export RECORD_ADDRESS=$LONGA
rrun >/dev/null 2>&1; eq "role_change: a lane reporting to an 81-character address is dispatched" 0 "$?"
printf 'plugin-api' >"$ST/ctx/report_topic"; cp "$CBRIEF" "$T/before.md"; cp "$ST/rows/plugin-api.json" "$T/before-row.json"
jq -c '.role_change = "director"' "$ST/ctx/brief_input.json" >"$ST/b" && mv "$ST/b" "$ST/ctx/brief_input.json"
: >"$ST/calls.log"
rrun --rebrief >/dev/null 2>"$T/err"; eq "role_change: ... its role_change re-brief is refused, exit 1" 1 "$?"
has "role_change: ... naming the limit" "$(cat "$T/err")" "role_change_by: one address of 1 to 80 characters"
cmp -s "$CBRIEF" "$T/before.md" && cmp -s "$ST/rows/plugin-api.json" "$T/before-row.json" && ok "role_change: ... nothing written" || bad "role_change: ... nothing written"
eq  "role_change: ... no record write" "" "$(grep 'record write' "$ST/calls.log")"
fi

# seed_own_holding: a held coordinate lane on the run's own roadmap, written
# straight into the record as a holding from before the --successor mode
# would leave it (the worker path no longer dispatches one), with the topic
# in report_topic for a --rebrief.
seed_own_holding() {
    jq -nc --arg d "$(date -u +%Y-%m-%d)" '{dispatch_status: "dispatched", return_path: "message", worker: "plugin-api",
        repo: "acme/widgets", entry_point: "coordinate", mode: "", phase: "executing",
        unit: "Feature 2: the plugin API", branch: "", verified_head: "", pull_request: "", dispatched: $d}' >"$ST/rows/plugin-api.json"
    printf 'plugin-api' >"$ST/ctx/report_topic"
}
# role_change anywhere else: exit 1, the field named, nothing written or launched.
rc_refused() { # rc_refused <label> <want in stderr> <args...>
    local label=$1 want=$2
    shift 2
    : >"$ST/calls.log"
    rrun "$@" >/dev/null 2>"$T/err"
    eq "role_change refused, $label: exit 1" 1 "$?"
    has "role_change refused, $label: names the field" "$(cat "$T/err")" "$want"
    eq "role_change refused, $label: nothing written or launched" "" "$(grep -E '^niwa dispatch|record write|request create|abandon' "$ST/calls.log")"
}
if section "" "role_change refused"; then
reset "$(jq -c '.role_change = "director"' <<<"$INPUT_LANE")"
rc_refused "a new dispatch of a lane" "role_change: \"director\" on a new dispatch"
reset "$(jq -c '.role_change = "manager"' <<<"$INPUT_OWN")"; export RECORD_ROLE=director; seed_own_holding
rc_refused "a successor's re-brief" "role_change: \"manager\" on a brief whose positional names this run's own roadmap" --rebrief
reset "$INPUT_LANE"; rrun >/dev/null 2>&1; printf 'plugin-api' >"$ST/ctx/report_topic"
jq -c '.role_change = "director"' "$ST/ctx/brief_input.json" >"$ST/b" && mv "$ST/b" "$ST/ctx/brief_input.json"
rc_refused "with --releg" "role_change: \"director\" goes only on a --rebrief" --releg
jq -c '.role_change = "lead"' "$ST/ctx/brief_input.json" >"$ST/b" && mv "$ST/b" "$ST/ctx/brief_input.json"
rc_refused "a value other than manager or director" 'role_change: manager or director, not "lead"' --rebrief
fi

if section "deliver" "role_change refused on a worker holding"; then
reset "$INPUT_DELIVER"; rrun >/dev/null 2>&1; printf 'plugin-api' >"$ST/ctx/report_topic"
jq -c '.role_change = "director" | .entry_point = "coordinate"' "$ST/ctx/brief_input.json" >"$ST/b" && mv "$ST/b" "$ST/ctx/brief_input.json"
rc_refused "a worker holding" "role_change: only a held coordinate lane takes it, and plugin-api is held on /shirabe:deliver" --rebrief
fi

if section "deliver work-on" "the role: /deliver and /work-on re-briefs render as before"; then
# A /deliver re-brief and a /work-on re-brief render as they did before the
# role fields: byte-identical to the brief the re-brief's input renders with
# no role field, the input the holding's row builds, and with role fields in
# the input, which a worker's re-brief drops.
for ep in deliver work-on; do
    case $ep in deliver) IN=$INPUT_DELIVER ;; work-on) IN=$(jq -c '.entry_point = "work-on" | .entry_args = ["#12"]' <<<"$INPUT_DELIVER") ;; esac
    reset "$IN"; run >/dev/null 2>&1; printf 'plugin-api' >"$ST/ctx/report_topic"
    # On the message path, so the re-brief renders the holding's input as it
    # stands: a leg-bound /work-on holding is re-legged, which the
    # "--rebrief of a leg-bound /work-on worker" section covers.
    jq -c '.return_path = "message"' "$ST/rows/plugin-api.json" >"$ST/r" && mv "$ST/r" "$ST/rows/plugin-api.json"
    run --rebrief >/dev/null 2>&1; eq "role: a /$ep re-brief exits 0" 0 "$?"
    jq --argjson row "$(cat "$ST/rows/plugin-api.json")" '.repo = $row.repo | .entry_point = $row.entry_point
        | .run_mode = $row.mode | .entry_args = [.entry_args[0]] | .reports_to = "lane-coord" | .dispatcher_session = "coord" | .grant = []' \
        "$ST/ctx/brief_input.json" >"$T/today.json"
    bash "$DW/skills/coordinate/scripts/render-brief.sh" --input "$T/today.json" --return-path message --stdout >"$T/today.md"
    cmp -s "$CBRIEF" "$T/today.md" && ok "role: ... byte-identical to the render of the holding's input" || bad "role: ... byte-identical to the render of the holding's input" "$(diff "$T/today.md" "$CBRIEF")"
    jq -c '.role = "director" | .held_rerender = true | .role_change_by = "lane-coord"' "$ST/ctx/brief_input.json" >"$ST/b" && mv "$ST/b" "$ST/ctx/brief_input.json"
    run --rebrief >/dev/null 2>&1; eq "role: a /$ep re-brief with role fields in its input exits 0" 0 "$?"
    cmp -s "$CBRIEF" "$T/today.md" && ok "role: ... and renders byte-identical too" || bad "role: ... and renders byte-identical too" "$(diff "$T/today.md" "$CBRIEF")"
done
fi
if section "deliver work-on" "the role: a worker brief reads neither the role row nor the run's facts"; then
# A /deliver and a /work-on dispatch render the same brief and prompt with
# role fields in their input on a run recorded director, and with run-facts
# failing, and neither asks run-facts.
for ep in deliver work-on; do
    case $ep in deliver) IN=$INPUT_DELIVER ;; work-on) IN=$(jq -c '.entry_point = "work-on" | .entry_args = ["#12"]' <<<"$INPUT_DELIVER") ;; esac
    reset "$IN"; run >/dev/null 2>&1; eq "worker /$ep: dispatched" 0 "$?"
    cp "$CBRIEF" "$T/w-plain.md"; cp "$ST/prompt" "$T/w-plain.prompt"
    reset "$(jq -c '.role = "manager" | .held_rerender = true | .role_change_by = "lane-coord"' <<<"$IN")"; export RECORD_ROLE=director
    run >/dev/null 2>&1; eq "worker /$ep: role fields in its input, a run recorded director: exit 0" 0 "$?"
    cmp -s "$CBRIEF" "$T/w-plain.md" && ok "worker /$ep: ... its brief byte-identical" || bad "worker /$ep: ... its brief byte-identical" "$(diff "$T/w-plain.md" "$CBRIEF")"
    cmp -s "$ST/prompt" "$T/w-plain.prompt" && ok "worker /$ep: ... and its prompt" || bad "worker /$ep: ... and its prompt" "$(diff "$T/w-plain.prompt" "$ST/prompt")"
    lacks "worker /$ep: ... no run-facts call" "$(calls)" "coord-log run-facts"
    for frc in 1 2; do
        reset "$IN"; export CL_FACTS_RC=$frc
        OUT=$(run 2>"$T/err"); eq "worker /$ep, run-facts exit $frc: exit 0" "0 session=$NIWA_NAME" "$? $OUT"
        cmp -s "$CBRIEF" "$T/w-plain.md" && ok "worker /$ep, run-facts exit $frc: ... its brief byte-identical" || bad "worker /$ep, run-facts exit $frc: ... its brief byte-identical" "$(diff "$T/w-plain.md" "$CBRIEF")"
        cmp -s "$ST/prompt" "$T/w-plain.prompt" && ok "worker /$ep, run-facts exit $frc: ... and its prompt" || bad "worker /$ep, run-facts exit $frc: ... and its prompt" "$(diff "$T/w-plain.prompt" "$ST/prompt")"
        lacks "worker /$ep, run-facts exit $frc: ... no run-facts call" "$(calls)" "coord-log run-facts"
    done
done
fi

if section "deliver" "--rebrief and --releg read neither the role row nor the run's facts"; then
# Each case starts from one saved state ($ST copied after the dispatch), so
# the three readings (a record holding director, no role row, run-facts
# exiting 2) re-brief or re-leg the same holding.
snap_save() { rm -rf "$T/snap"; cp -R "$ST" "$T/snap"; }
snap_load() { rm -rf "$ST"; cp -R "$T/snap" "$ST"; : >"$ST/calls.log"; }
# A plain --rebrief of a held coordinate lane.
reset "$INPUT_LANE"; run >/dev/null 2>&1; eq "rebrief: the lane is dispatched" 0 "$?"
printf 'plugin-api' >"$ST/ctx/report_topic"
snap_save
n=0
for reading in director none facts; do
    snap_load
    case $reading in
        director) export RECORD_ROLE=director; unset CL_FACTS_RC ;;
        none) unset RECORD_ROLE CL_FACTS_RC ;;
        facts) unset RECORD_ROLE; export CL_FACTS_RC=2 ;;
    esac
    OUT=$(run --rebrief 2>"$T/err"); eq "rebrief [$reading]: exit 0" 0 "$?"
    has "rebrief [$reading]: ... writes the brief" "$OUT" "brief=$CBRIEF"
    has "rebrief [$reading]: ... the positional alone, no --role" "$(cat "$CBRIEF")" 'Run `/shirabe:coordinate docs/roadmaps/ROADMAP-sub.md` in acme/widgets.'
    lacks "rebrief [$reading]: ... no --role anywhere" "$(cat "$CBRIEF")" "--role"
    has "rebrief [$reading]: ... the fresh-args clause" "$(cat "$CBRIEF")" 'into a fresh `$ARGS_DIR/args.json` first'
    lacks "rebrief [$reading]: ... no run-facts call" "$(calls)" "coord-log run-facts"
    n=$((n + 1)); cp "$CBRIEF" "$T/rb-$n.md"
done
cmp -s "$T/rb-1.md" "$T/rb-2.md" && cmp -s "$T/rb-1.md" "$T/rb-3.md" && ok "rebrief: the three briefs are byte-identical" ||
    bad "rebrief: the three briefs are byte-identical" "$(diff "$T/rb-1.md" "$T/rb-2.md"; diff "$T/rb-1.md" "$T/rb-3.md")"
unset RECORD_ROLE CL_FACTS_RC

# A --releg of a /shirabe:deliver holding whose leg was spent.
reset "$INPUT_DELIVER"; run >/dev/null 2>&1; eq "releg: the worker is dispatched" 0 "$?"
printf 'plugin-api' >"$ST/ctx/report_topic"
rm -f "$ST/ctx/coord/pick.json"
jq -nc '{request_id: "req_1", request_state: "closed", legs: {deliver: {name: "deliver", disposition: "resolved",
    result: {status: "failure"}, result_source: "explicit"}}}' >"$ST/request_get.json"
printf '{"requests":[{"request_id":"req_1","coordinator_of_record":"coordinate-plugin-api","request_state":"open"}]}\n' >"$ST/open_requests.json"
snap_save
n=0
for reading in director none facts; do
    snap_load
    case $reading in
        director) export RECORD_ROLE=director; unset CL_FACTS_RC ;;
        none) unset RECORD_ROLE CL_FACTS_RC ;;
        facts) unset RECORD_ROLE; export CL_FACTS_RC=2 ;;
    esac
    OUT=$(run --releg 2>"$T/err"); eq "releg [$reading]: exit 0" 0 "$?"
    has "releg [$reading]: ... a new leg" "$OUT" "leg=req_2:deliver"
    lacks "releg [$reading]: ... no --role" "$(cat "$CBRIEF")" "--role"
    lacks "releg [$reading]: ... no run-facts call" "$(calls)" "coord-log run-facts"
    n=$((n + 1)); cp "$CBRIEF" "$T/rl-$n.md"; printf '%s\n' "$OUT" >"$T/rl-$n.out"
done
cmp -s "$T/rl-1.md" "$T/rl-2.md" && cmp -s "$T/rl-1.md" "$T/rl-3.md" && ok "releg: the three briefs are byte-identical" ||
    bad "releg: the three briefs are byte-identical" "$(diff "$T/rl-1.md" "$T/rl-2.md"; diff "$T/rl-1.md" "$T/rl-3.md")"
cmp -s "$T/rl-1.out" "$T/rl-2.out" && cmp -s "$T/rl-1.out" "$T/rl-3.out" && ok "releg: ... and so are the leg and output" ||
    bad "releg: ... and so are the leg and output" "$(cat "$T/rl-1.out" "$T/rl-2.out" "$T/rl-3.out")"
unset RECORD_ROLE CL_FACTS_RC
fi

if section "" "role_change on a seeded holding of the run's own roadmap"; then
# A held coordinate holding whose positional is the run's own roadmap, as a
# holding from before the --successor mode could leave it, on a run named
# coord whose facts name that roadmap: a role_change --rebrief is refused,
# naming the run's own roadmap, with nothing written.
reset "$(jq -c '.role_change = "director"' <<<"$INPUT_OWN")"; export RECORD_ROLE=manager
seed_own_holding; cp "$ST/rows/plugin-api.json" "$T/seeded-row.json"
OUT=$(run --rebrief 2>"$T/err"); RC=$?
eq  "seeded own holding: a role_change --rebrief on a run named coord exits 1" 1 "$RC"
has "seeded own holding: ... naming the run's own roadmap" "$(cat "$T/err")" "role_change: \"director\" on a brief whose positional names this run's own roadmap"
has "seeded own holding: ... having read run-facts" "$(calls)" "coord-log run-facts --session coord"
cmp -s "$ST/rows/plugin-api.json" "$T/seeded-row.json" && ok "seeded own holding: ... the holding unchanged" || bad "seeded own holding: ... the holding unchanged" "$(cat "$ST/rows/plugin-api.json")"
eq  "seeded own holding: ... nothing written or launched" "" "$(grep -E '^niwa dispatch|record write|request create|abandon|state-stored-set' "$ST/calls.log")"
if [ -e "$CBRIEF" ]; then bad "seeded own holding: ... no brief" "$CBRIEF"; else ok "seeded own holding: ... no brief"; fi
# The same re-brief with run-facts failing: exit 2, nothing written.
reset "$(jq -c '.role_change = "director"' <<<"$INPUT_OWN")"; export RECORD_ROLE=manager CL_FACTS_RC=2
seed_own_holding
run --rebrief >/dev/null 2>"$T/err"; eq "seeded own holding, run-facts exit 2: a role_change --rebrief exits 2" 2 "$?"
has "seeded own holding, run-facts exit 2: ... naming run-facts and its exit" "$(cat "$T/err")" "coord-log.sh run-facts exit 2"
cmp -s "$ST/rows/plugin-api.json" "$T/seeded-row.json" && ok "seeded own holding, run-facts exit 2: ... the holding unchanged" || bad "seeded own holding, run-facts exit 2: ... the holding unchanged" "$(cat "$ST/rows/plugin-api.json")"
if [ -e "$CBRIEF" ]; then bad "seeded own holding, run-facts exit 2: ... no brief" "$CBRIEF"; else ok "seeded own holding, run-facts exit 2: ... no brief"; fi
# A held lane, another roadmap: the role_change re-brief goes through.
reset "$(jq -c '.role_change = "director" | .entry_args = ["docs/roadmaps/ROADMAP-sub.md"]' <<<"$INPUT_OWN")"; export RECORD_ROLE=manager
seed_own_holding
run --rebrief >/dev/null 2>"$T/err"; eq "seeded lane: a role_change --rebrief of another roadmap exits 0" 0 "$?"
eq  "seeded lane: ... rendering --role director and the change flags" \
    'Run `/shirabe:coordinate docs/roadmaps/ROADMAP-sub.md --role director --role-change-by lane-coord --role-change-source dispatcher` in acme/widgets.' "$(role_line)"
unset CL_FACTS_RC
fi


unset RECORD_ROLE RECORD_ADDRESS NIWA_HELP

# --- holding-recorded.sh ----------------------------------------------------------------------------------

if section "" "holding-recorded.sh"; then
gate() { bash "$G" --session coord >/dev/null 2>&1; echo $?; }
reset "$INPUT_DELIVER"
eq  "gate: no holding is 1" 1 "$(gate)"
printf 'I claim plugin-api is recorded\n' >"$ST/ctx/holding_recorded"
eq  "gate: a context claim doesn't satisfy it" 1 "$(gate)"
printf '{"dispatch_status":"dispatching"}' >"$ST/rows/plugin-api.json"
eq  "gate: dispatching is 4" 4 "$(gate)"
printf '{"dispatch_status":"dispatch-failed"}' >"$ST/rows/plugin-api.json"
eq  "gate: dispatch-failed is 3" 3 "$(gate)"
printf '{"dispatch_status":"stranded"}' >"$ST/rows/plugin-api.json"
eq  "gate: stranded is 3" 3 "$(gate)"
printf '{"dispatch_status":"dispatched"}' >"$ST/rows/plugin-api.json"
eq  "gate: dispatched is 0" 0 "$(gate)"
sealed other
eq  "gate: reads the topic dispatch_check passed, not an earlier topic's row" 1 "$(gate)"
sealed plugin-api
# A redispatch from failure (shirabe#2756): dispatch_topic still names the
# unit pick last chose, whose row is dispatched; the gate reads the failing
# unit's row, the topic dispatch_check sealed.
printf '{"dispatch_status":"dispatched"}' >"$ST/rows/manifest.json"
printf '{"dispatch_status":"dispatching"}' >"$ST/rows/plugin-api.json"
printf 'manifest' >"$ST/ctx/dispatch_topic"
eq  "gate: a redispatch from failure reads the failing unit's row, not dispatch_topic's" 4 "$(gate)"
printf '{"dispatch_status":"dispatched"}' >"$ST/rows/plugin-api.json"
eq  "gate: ... and passes once that row is dispatched" 0 "$(gate)"
rm -f "$ST/rows/manifest.json"
printf 'plugin-api' >"$ST/ctx/dispatch_topic"
export RECORD_READ_MODE=refuse
eq  "gate: a refused read is 2" 2 "$(gate)"
export RECORD_READ_MODE=fail
eq  "gate: a failed read is 2" 2 "$(gate)"
unset RECORD_READ_MODE
sealed plugin-api at-cap
eq  "gate: a detail whose verdict did not pass is 2" 2 "$(gate)"
sealed "Plugin API"
eq  "gate: an invalid sealed topic is 2" 2 "$(gate)"
printf 'ok plugin-api' >"$ST/ctx/coord/dispatch_check.json"
eq  "gate: an unreadable detail is 2" 2 "$(gate)"
rm -f "$ST/ctx/coord/dispatch_check.json"
eq  "gate: no coord/dispatch_check.json is 2" 2 "$(gate)"
fi

# --- --successor: the run's own successor ------------------------------------------------------------------
#
# docs/designs/DESIGN-coordinate-successor-role.md, Decisions 1, 2 and 4.
# The mode reads successor_input.json and the run's facts, never pick: its
# scope from coord-log.sh run-facts and vars (a stand-in here, through
# DC_COORD_LOG), its role from the record's Run role row, and it writes the
# Run successor row around the launch. Its own stand-in for the stored set's
# script holds the Run successor row in $ST/succ_row (seeded from SUCC_ROW),
# which its --list prints and each --successor write moves as the real
# writer's transitions allow (65 otherwise), and it logs every write.
# SUCC_WRITE_RC fails the writes, or with SUCC_WRITE_ON only the writes of
# that status. The coord-log stand-in answers fence with CL_FENCE_BY.
if section "" "--successor: the run's own successor"; then
cat >"$T/coord-log-succ.sh" <<'EOF'
#!/usr/bin/env bash
case "$1" in
    run-facts) [ "${CL_FACTS_RC:-0}" = 0 ] || exit "$CL_FACTS_RC"
               printf '{"scope":"%s","name":"%s","repo":"%s"}\n' "${CL_SCOPE:-roadmap}" "${CL_NAME-plugin-system}" "${CL_REPO-acme/widgets}" ;;
    vars) printf '{"SCOPE":"%s","ROADMAP":"%s","HOST_REPO":"acme/widgets"}\n' "${CL_SCOPE:-roadmap}" "${CL_ROADMAP-docs/roadmaps/ROADMAP-plugin-system.md}" ;;
    fence) printf 'coord-log %s\n' "$*" >>"$ST/calls.log"
           [ -n "${CL_FENCE_BY:-}" ] || exit 1
           printf '{"by":"%s","by_session_id":"","claude_session":""}\n' "$CL_FENCE_BY" ;;
    *) exit 64 ;;
esac
EOF
cat >"$T/state-stored-set-succ.sh" <<'EOF'
#!/usr/bin/env bash
cur=${SUCC_ROW:-}
[ ! -f "$ST/succ_row" ] || cur=$(cat "$ST/succ_row")
if [ "${1-}" != --list ]; then
    printf 'state-stored-set %s\n' "$*" >>"$ST/calls.log"
    # --session S --successor <status> <topic> --by RUN
    st=$4 tp=$5 os=${cur%% *} ot=${cur#* }; ot=${ot%% *}
    if [ -n "${SUCC_WRITE_RC:-}" ] && [ "$SUCC_WRITE_RC" != 0 ] && { [ -z "${SUCC_WRITE_ON:-}" ] || [ "$SUCC_WRITE_ON" = "$st" ]; }; then
        exit "$SUCC_WRITE_RC"
    fi
    case "$st" in
        dispatching) [ -z "$cur" ] || { case "$os" in dispatch-failed|stranded) [ "$ot" != "$tp" ] ;; *) false ;; esac; } ;;
        dispatched|dispatch-failed) [ "$os:$ot" = "dispatching:$tp" ] ;;
        stranded) [ "$os:$ot" = "dispatched:$tp" ] ;;
        *) false ;;
    esac || { echo "state-stored-set: refused: the successor row reads ${cur:-nothing}" >&2; exit 65; }
    printf '%s %s %s\n' "$st" "$tp" "$(date -u +%Y-%m-%d)" >"$ST/succ_row"
    exit 0
fi
jq -nc --arg r "${RECORD_ROLE:-}" --arg s "$cur" '{run: ([{key: "coordinator", value: "lane-coord", set_by: "lane-coord", set: "2026-09-26T08:00Z"}]
    + (if $r == "" then [] else [{key: "role", value: $r, set_by: "the human", set: "2026-09-26T08:00Z"}] end)
    + (if $s == "" then [] else [{key: "successor", value: $s, set_by: "coord", set: "2026-09-26T08:00Z"}] end)), standing: [], work: []}'
EOF
chmod +x "$T/coord-log-succ.sh" "$T/state-stored-set-succ.sh"
SUCC_INPUT='{"topic": "plugin-system-successor-1", "authority": "You are working for the owner on acme/widgets.",
  "goal": "Continue this roadmap from where its record stands.",
  "checkpoints": ["The run is taken over and its first reconcile is reported."], "acceptance": ["The first report names this run."]}'
SBRIEF="$W/.niwa/dispatch-briefs/plugin-system-successor-1.md"
SUCC_GOAL='Run `/shirabe:coordinate docs/roadmaps/ROADMAP-plugin-system.md --role manager` in acme/widgets.'
# Split like PA_S, so the public-content check reads no session name here.
SUCC_S=plugin_system_successor_1-""1a2b3c4d
# sreset [successor input]: the stand-ins reset, the successor input in
# context, and every worker input (brief_input.json, dispatch_topic,
# coord/dispatch_check.json, coord/pick.json) removed, so the mode can't lean
# on them.
sreset() {
    reset "$INPUT_DELIVER"
    rm -f "$ST/ctx/brief_input.json" "$ST/ctx/dispatch_topic" "$ST/ctx/coord/dispatch_check.json" "$ST/ctx/coord/pick.json"
    printf '%s' "${1:-$SUCC_INPUT}" >"$ST/ctx/successor_input.json"
    export NIWA_NAME=$SUCC_S RECORD_ROLE=manager
    unset KOTO_NEXT_OUT KOTO_NEXT_ERR KOTO_NEXT_RC
    unset CL_FACTS_RC CL_SCOPE CL_ROADMAP CL_NAME CL_REPO CL_FENCE_BY SUCC_ROW SUCC_WRITE_RC SUCC_WRITE_ON DN_LINE DN_RC DN_ERR
}
srun() { (cd "$W/inst" && DC_COORD_LOG="$T/coord-log-succ.sh" DC_RECORD_STATE="$T/state-stored-set-succ.sh" bash "$S" --session coord --successor "$@"); }
nothing_written() { # nothing_written <label>: no row write, launch, leg or brief
    eq "$1: nothing written or launched" "" "$(grep -E '^niwa dispatch|record write|request create|--successor' "$ST/calls.log")"
    if [ -e "$SBRIEF" ]; then bad "$1: no brief" "$SBRIEF"; else ok "$1: no brief"; fi
}

sreset
OUT=$(srun 2>"$T/err"); RC=$?
eq  "successor: exit 0" 0 "$RC"
eq  "successor: prints the session name" "session=$SUCC_S" "$OUT"
SW1=$(grep -n 'state-stored-set --session coord --successor dispatching plugin-system-successor-1 --by coord$' "$ST/calls.log" | head -1 | cut -d: -f1)
LAUNCH=$(grep -n '^niwa dispatch' "$ST/calls.log" | head -1 | cut -d: -f1)
SW2=$(grep -n 'state-stored-set --session coord --successor dispatched plugin-system-successor-1 --by coord$' "$ST/calls.log" | head -1 | cut -d: -f1)
if [ -n "$SW1" ] && [ -n "$LAUNCH" ] && [ "$SW1" -lt "$LAUNCH" ]; then ok "successor: the row is written dispatching before the launch"; else bad "successor: the row is written dispatching before the launch" "$(calls)"; fi
if [ -n "$SW2" ] && [ -n "$LAUNCH" ] && [ "$SW2" -gt "$LAUNCH" ]; then ok "successor: ... and dispatched after"; else bad "successor: ... and dispatched after" "$(calls)"; fi
eq  "successor: one launch" 1 "$(grep -c '^niwa dispatch' "$ST/calls.log")"
eq  "successor: no holding, leg or request" "" "$(grep -E 'record write|request create' "$ST/calls.log")"
has "successor: --skill shirabe:coordinate" "$(grep '^niwa dispatch' "$ST/calls.log")" "[--skill] [shirabe:coordinate]"
has "successor: --name the topic" "$(grep '^niwa dispatch' "$ST/calls.log")" "[--name] [plugin-system-successor-1]"
eq  "successor: the brief's Goal line, built from the run's facts and role row" "$SUCC_GOAL" "$(grep '^Run `/shirabe:coordinate ' "$SBRIEF")"
eq  "successor: the prompt starts with the same invocation" '/shirabe:coordinate docs/roadmaps/ROADMAP-plugin-system.md --role manager' "$(head -1 "$ST/prompt")"
has "successor: ... then names the repo it works in" "$(cat "$ST/prompt")" 'Work in acme/widgets. Stop at: '
has "successor: ... and the brief's path" "$(cat "$ST/prompt")" "Read $SBRIEF for your complete task brief"
eq  "successor: the invocation line is the brief's only line naming a role" "$SUCC_GOAL" "$(grep -iwE 'managers?|directors?' "$SBRIEF")"
has "successor: the brief reports to the record's address" "$(cat "$SBRIEF")" 'addressed to `lane-coord`'
has "successor: ... and names this run as its dispatcher" "$(cat "$SBRIEF")" "--dispatched-by coord"

# The confirmed successor is kept in the run's context for its close
# (shirabe#2681): its topic in coord/successor and the harness id niwa's
# `Dispatched session` line names in coord/successor_id, which nothing prints.
# A line with no id, or an id that isn't one, keeps neither key, so the run
# closes as before, and the dispatch still succeeds.
SKID=c0ffee00111122223333444455556666
sreset; export NIWA_HID=$SKID
OUT=$(srun 2>"$T/err"); RC=$?
eq  "successor kept: exit 0" "0 session=$SUCC_S" "$RC $OUT"
eq  "successor kept: coord/successor holds its topic" plugin-system-successor-1 "$(cat "$ST/ctx/coord/successor" 2>/dev/null)"
eq  "successor kept: coord/successor_id holds niwa's harness id" "$SKID" "$(cat "$ST/ctx/coord/successor_id" 2>/dev/null)"
lacks "successor kept: ... printed nowhere" "$OUT$(cat "$T/err" "$SBRIEF")" "$SKID"
for hid in none bad; do
    sreset
    if [ $hid = none ]; then export NIWA_NO_HID=1; else export NIWA_HID='not-an-id;x'; fi
    OUT=$(srun 2>"$T/err"); RC=$?
    eq  "successor kept, $hid id: still dispatched" "0 session=$SUCC_S" "$RC $OUT"
    if [ -e "$ST/ctx/coord/successor" ] || [ -e "$ST/ctx/coord/successor_id" ]; then bad "successor kept, $hid id: neither key written" "$(ls "$ST/ctx/coord")"; else ok "successor kept, $hid id: neither key written"; fi
    has "successor kept, $hid id: ... saying the close names no successor" "$(cat "$T/err")" "the run's close names no successor"
done

# The id is written before the topic (shirabe#2681 review): the close names a
# successor only once its topic is kept, so a failed topic write leaves none
# named, and a failed id write writes no topic.
sreset; export NIWA_HID=$SKID KOTO_ADD_FAIL_KEY=coord/successor
OUT=$(srun 2>"$T/err"); RC=$?
eq  "successor kept, topic write fails: still dispatched" "0 session=$SUCC_S" "$RC $OUT"
[ -e "$ST/ctx/coord/successor" ] && bad "successor kept, topic write fails: no topic kept" "$(cat "$ST/ctx/coord/successor")" \
    || ok "successor kept, topic write fails: no topic kept, so the close names no successor"
has "successor kept, topic write fails: ... and says so" "$(cat "$T/err")" "its close names no successor"
sreset; export NIWA_HID=$SKID KOTO_ADD_FAIL_KEY=coord/successor_id
OUT=$(srun 2>"$T/err"); RC=$?
eq  "successor kept, id write fails: still dispatched" "0 session=$SUCC_S" "$RC $OUT"
if [ -e "$ST/ctx/coord/successor" ] || [ -e "$ST/ctx/coord/successor_id" ]; then bad "successor kept, id write fails: neither key written" "$(ls "$ST/ctx/coord")"; else ok "successor kept, id write fails: neither key written"; fi
unset KOTO_ADD_FAIL_KEY

# The hand-over's deadline (shirabe#2844): kept in the run before the launch,
# so a run whose dispatch is cut off has one, and told on stderr only.
sreset; export KOTO_STATE=wait; H0=$(date +%s)
OUT=$(srun 2>"$T/err"); RC=$?
eq  "handover: stdout is the session line alone" "0 session=$SUCC_S" "$RC $OUT"
HBY=$(cat "$ST/ctx/coord/handover_by" 2>/dev/null)
if [ "${HBY:-0}" -ge $((H0 + 1800)) ] && [ "$HBY" -le "$(($(date +%s) + 1800))" ]; then ok "handover: the run keeps a deadline half an hour after the launch"; else bad "handover: the run keeps a deadline half an hour after the launch" "$H0 ${HBY:-none}"; fi
has "handover: stderr names the check that arms the watcher" "$(cat "$T/err")" "wait-watch.sh --check --session coord"
sreset; export KOTO_ADD_FAIL_KEY=coord/handover_by
srun >/dev/null 2>"$T/err"; eq "handover: a deadline that can't be kept exits 2" 2 "$?"
eq  "handover: ... launching nothing" "" "$(grep '^niwa dispatch' "$ST/calls.log")"
has "handover: ... the row dispatch-failed" "$(calls)" "--successor dispatch-failed plugin-system-successor-1 --by coord"
unset KOTO_ADD_FAIL_KEY
sreset; export NIWA_MODE=fail
srun >/dev/null 2>"$T/err"
if [ -e "$ST/ctx/coord/handover_by" ]; then bad "handover: a failed launch waits for nothing" "$(cat "$ST/ctx/coord/handover_by")"; else ok "handover: a failed launch waits for nothing"; fi
# The same failed launch cut just before and just after it drops the deadline,
# then run again: it ends as a run that isn't cut does, exit 4 with the row
# dispatch-failed and no deadline left waiting on a successor that never ran.
. "$HERE/testdata/test_cut.sh"
for when in before after; do
    sreset; export NIWA_MODE=fail
    cd "$W/inst" || exit 1
    DC_COORD_LOG="$T/coord-log-succ.sh" DC_RECORD_STATE="$T/state-stored-set-succ.sh" \
        cut_run "$when" "koto context remove coord coord/handover_by" bash "$S" --session coord --successor
    cd "$HERE" || exit 1
    if cut_hit; then ok "handover, cut $when dropping the deadline: the run was cut"; else bad "handover, cut $when dropping the deadline: the run was cut" "$(cat "$T/cut/err")"; fi
    srun >/dev/null 2>"$T/err"; eq "handover, cut $when dropping the deadline: run again, it exits 4" 4 "$?"
    eq  "handover, cut $when dropping the deadline: ... the row dispatch-failed" "dispatch-failed plugin-system-successor-1" "$(cut -d' ' -f1,2 "$ST/succ_row" 2>/dev/null)"
    if [ -e "$ST/ctx/coord/handover_by" ]; then bad "handover, cut $when dropping the deadline: ... no deadline left" "$(cat "$ST/ctx/coord/handover_by")"; else ok "handover, cut $when dropping the deadline: ... no deadline left"; fi
done
sreset; export KOTO_STATE=roadmap_close_step
OUT=$(srun 2>"$T/err"); RC=$?
eq  "handover: a run that is closing still dispatches" "0 session=$SUCC_S" "$RC $OUT"
if [ -e "$ST/ctx/coord/handover_by" ]; then bad "handover: ... and keeps no deadline, since it ends" "$(cat "$ST/ctx/coord/handover_by")"; else ok "handover: ... and keeps no deadline, since it ends"; fi

# From rotation_end the dispatch submits `reasoning: written` itself. Only a
# tick that exited 0 ended the run: koto's push_owed answer has a `state` too,
# whether `applied` is false or true (tsukumogami/koto#1199). The copied
# skill's state-stored-set.sh, which the dispatch asks whether the reasoning is
# written, answers yes for these cases.
SSS="$DW/skills/coordinate/scripts/state-stored-set.sh"
mv "$SSS" "$T/state-stored-set.kept"
printf '#!/usr/bin/env bash\nexit 0\n' >"$SSS"
sreset; export KOTO_STATE=rotation_end KOTO_NEXT_OUT='{"action":"done","state":"done_succeeded"}'
OUT=$(srun 2>"$T/err"); RC=$?
eq  "rotation_end: a tick that exits 0 ends the run" "0 session=$SUCC_S ended=done_succeeded" "$RC $(tr '\n' ' ' <<<"$OUT" | sed 's/ $//')"
lacks "rotation_end: ... with nothing unconfirmed" "$(cat "$T/err")" "wasn't confirmed"
for applied in false true; do
    sreset; export KOTO_STATE=rotation_end KOTO_NEXT_RC=3 KOTO_NEXT_ERR="koto: nothing was written, run the command again"
    export KOTO_NEXT_OUT='{"applied":'$applied',"code":"push_owed","error":"the write is kept on this host","state":"rotation_end"}'
    OUT=$(srun 2>"$T/err"); RC=$?
    eq  "rotation_end, push_owed applied $applied: the dispatch stands, with no ended=" "0 session=$SUCC_S" "$RC $OUT"
    has "rotation_end, push_owed applied $applied: ... saying the step wasn't confirmed" "$(cat "$T/err")" "reasoning: written wasn't confirmed"
    has "rotation_end, push_owed applied $applied: ... with koto's exit status and code" "$(cat "$T/err")" "koto exited 3, push_owed"
    has "rotation_end, push_owed applied $applied: ... and its stderr" "$(cat "$T/err")" "koto: nothing was written, run the command again"
done
# Exit 0 with the run still at rotation_end didn't end it.
sreset; export KOTO_STATE=rotation_end KOTO_NEXT_OUT='{"action":"gate_blocked","state":"rotation_end"}'
OUT=$(srun 2>"$T/err"); RC=$?
eq  "rotation_end, a tick that stays there: no ended=" "0 session=$SUCC_S" "$RC $OUT"
has "rotation_end, a tick that stays there: ... saying the step wasn't confirmed" "$(cat "$T/err")" "reasoning: written wasn't confirmed"
# A refusal in an error object names its code; no state at all is no end either.
sreset; export KOTO_STATE=rotation_end KOTO_NEXT_RC=2 KOTO_NEXT_OUT='{"error":{"code":"terminal_state"}}'
OUT=$(srun 2>"$T/err"); RC=$?
eq  "rotation_end, a refused tick: no ended=" "0 session=$SUCC_S" "$RC $OUT"
has "rotation_end, a refused tick: ... naming koto's code" "$(cat "$T/err")" "koto exited 2, terminal_state"
sreset; export KOTO_STATE=rotation_end
OUT=$(srun 2>"$T/err"); RC=$?
eq  "rotation_end, an empty answer: no ended=" "0 session=$SUCC_S" "$RC $OUT"
has "rotation_end, an empty answer: ... saying the step wasn't confirmed" "$(cat "$T/err")" "reasoning: written wasn't confirmed"
# An answer that isn't JSON is no end, and jq's reason reaches the reader.
sreset; export KOTO_STATE=rotation_end KOTO_NEXT_OUT='not json'
OUT=$(srun 2>"$T/err"); RC=$?
eq  "rotation_end, an answer that isn't JSON: no ended=" "0 session=$SUCC_S" "$RC $OUT"
has "rotation_end, an answer that isn't JSON: ... saying the step wasn't confirmed" "$(cat "$T/err")" "reasoning: written wasn't confirmed"
has "rotation_end, an answer that isn't JSON: ... with jq's reason" "$(cat "$T/err")" "parse error"
mv "$T/state-stored-set.kept" "$SSS"
unset KOTO_STATE

# The successor input's launch profile reaches niwa as --profile <name> when
# the help lists it, and is dropped with a stderr line when it doesn't.
sreset "$(jq -c '.launch = {"profile": "lean-worker"}' <<<"$SUCC_INPUT")"; export NIWA_HELP=profile
OUT=$(srun 2>"$T/err"); RC=$?
eq  "successor: a launch profile exits 0" "0 session=$SUCC_S" "$RC $OUT"
has "successor: the successor path passes it as --profile <name>" "$(grep '^niwa dispatch' "$ST/calls.log")" "[--profile] [lean-worker]"
sreset "$(jq -c '.launch = {"profile": "lean-worker"}' <<<"$SUCC_INPUT")"; export NIWA_HELP=lineage
OUT=$(srun 2>"$T/err"); RC=$?
eq  "successor: a launch profile on a niwa without --profile exits 0" "0 session=$SUCC_S" "$RC $OUT"
lacks "successor: ... launching no --profile" "$(grep '^niwa dispatch' "$ST/calls.log")" "[--profile]"
has "successor: ... and says --profile <name> is dropped" "$(cat "$T/err")" "takes no --profile"

# A successor coordinator's launch carries --purpose delivery when the help
# lists --purpose, and none, with one stderr line, when it doesn't.
sreset; export NIWA_HELP=purpose
OUT=$(srun 2>"$T/err"); RC=$?
eq  "successor: a purpose-listing niwa exits 0" "0 session=$SUCC_S" "$RC $OUT"
has "successor: ... launching with --purpose delivery" "$(grep '^niwa dispatch' "$ST/calls.log")" "[--purpose] [delivery]"
sreset; export NIWA_HELP=lineage
OUT=$(srun 2>"$T/err"); RC=$?
eq  "successor: a niwa without --purpose exits 0" "0 session=$SUCC_S" "$RC $OUT"
lacks "successor: ... launching no --purpose" "$(grep '^niwa dispatch' "$ST/calls.log")" "[--purpose]"
eq  "successor: ... and one stderr line names it" 1 "$(grep -c 'takes no --purpose' "$T/err")"

# A director's run renders --role director, whatever the input says.
sreset "$(jq -c '.role = "manager" | .successor = false' <<<"$SUCC_INPUT")"; export RECORD_ROLE=director
OUT=$(srun 2>"$T/err"); RC=$?
eq  "successor: a director's run exits 0" 0 "$RC"
eq  "successor: ... rendering the record's role" 'Run `/shirabe:coordinate docs/roadmaps/ROADMAP-plugin-system.md --role director` in acme/widgets.' "$(grep '^Run `/shirabe:coordinate ' "$SBRIEF")"

# Pick is never read: a pick.json holding every unit (a pause on all, an
# owed verdict) changes nothing.
sreset
printf '%s' "$PICK_ROADMAP" | jq -c '.paused_all = "s1" | .units |= map(.verdict_owed = true)' >"$ST/ctx/coord/pick.json"
OUT=$(srun 2>"$T/err"); RC=$?
eq  "successor: a pick that holds every unit doesn't stop it" "0 session=$SUCC_S" "$RC $OUT"

# The input may give entry_args and repo only as the run's own.
sreset "$(jq -c '.entry_args = ["docs/roadmaps/ROADMAP-plugin-system.md"] | .repo = "acme/widgets"' <<<"$SUCC_INPUT")"
OUT=$(srun 2>"$T/err"); eq "successor: entry_args and repo equal to the run's are taken" 0 "$?"
sreset "$(jq -c '.entry_args = ["docs/roadmaps/ROADMAP-other.md"]' <<<"$SUCC_INPUT")"
srun >/dev/null 2>"$T/err"; eq "successor: another roadmap in entry_args exits 1" 1 "$?"
has "successor: ... naming both" "$(cat "$T/err")" 'ROADMAP-other.md'
has "successor: ... and the run's" "$(cat "$T/err")" '["docs/roadmaps/ROADMAP-plugin-system.md"]'
nothing_written "successor: another roadmap"
sreset "$(jq -c '.repo = "acme/other"' <<<"$SUCC_INPUT")"
srun >/dev/null 2>"$T/err"; eq "successor: another repo exits 1" 1 "$?"
has "successor: ... naming both" "$(cat "$T/err")" 'the input gives "acme/other", and this run'"'"'s host is acme/widgets'
nothing_written "successor: another repo"

# Refusals before anything is written: no role row, a role_change, another
# entry point, facts that can't be read, a discipline run, a roadmap that
# fails its pattern.
sreset; export RECORD_ROLE=
srun >/dev/null 2>"$T/err"; eq "successor: no role row exits 1" 1 "$?"
has "successor: ... naming the command that sets it" "$(cat "$T/err")" "state-stored-set.sh --session coord --run role"
nothing_written "successor: no role row"
sreset "$(jq -c '.role_change = "director"' <<<"$SUCC_INPUT")"
srun >/dev/null 2>"$T/err"; eq "successor: a role_change exits 1" 1 "$?"
has "successor: ... naming the field" "$(cat "$T/err")" "role_change:"
nothing_written "successor: a role_change"
sreset "$(jq -c '.entry_point = "deliver"' <<<"$SUCC_INPUT")"
srun >/dev/null 2>"$T/err"; eq "successor: another entry point exits 1" 1 "$?"
nothing_written "successor: another entry point"
for rc in 1 2; do
    sreset; export CL_FACTS_RC=$rc
    srun >/dev/null 2>"$T/err"; eq "successor: run-facts exiting $rc exits 1" 1 "$?"
    has "successor: ... saying the facts can't be read" "$(cat "$T/err")" "this run's facts can't be read"
    nothing_written "successor: run-facts exiting $rc"
done

# A discipline run: the scope is --discipline <name> --host <owner/repo>,
# from run-facts, with --role after the four tokens.
DGOAL='Run `/shirabe:coordinate --discipline ci-health --host acme/widgets --role director` in acme/widgets.'
dreset() { sreset "${1:-}"; export CL_SCOPE=discipline CL_NAME=ci-health CL_ROADMAP="" RECORD_ROLE=director; }
dreset
OUT=$(srun 2>"$T/err"); RC=$?
eq  "successor: a discipline run exits 0" "0 session=$SUCC_S" "$RC $OUT"
eq  "successor: ... its Goal line the discipline invocation" "$DGOAL" "$(grep '^Run `/shirabe:coordinate ' "$SBRIEF")"
eq  "successor: ... and the prompt starts with the same" '/shirabe:coordinate --discipline ci-health --host acme/widgets --role director' "$(head -1 "$ST/prompt")"
has "successor: ... the row written dispatched" "$(calls)" "--successor dispatched plugin-system-successor-1 --by coord"
eq  "successor: ... the invocation line the brief's only line naming a role" "$DGOAL" "$(grep -iwE 'managers?|directors?' "$SBRIEF")"
dreset "$(jq -c '.entry_args = ["--discipline", "ci-health", "--host", "acme/widgets"] | .repo = "acme/widgets"' <<<"$SUCC_INPUT")"
OUT=$(srun 2>"$T/err"); eq "successor: a discipline input giving exactly the derived scope and repo is taken" "0 session=$SUCC_S" "$? $OUT"
for c in 'entry_args:["--discipline", "release", "--host", "acme/widgets"]:release' \
         'entry_args:["--discipline", "ci-health", "--host", "acme/other"]:acme/other' \
         'repo:"acme/other":acme/other'; do
    field=${c%%:*} rest=${c#*:}; val=${rest%:*} want=${rest##*:}
    dreset "$(jq -c --arg f "$field" --argjson v "$val" '.[$f] = $v' <<<"$SUCC_INPUT")"
    srun >/dev/null 2>"$T/err"; eq "successor: a discipline input whose $field names $want exits 1" 1 "$?"
    has "successor: ... naming the input's value" "$(cat "$T/err")" "$want"
    if [ "$field" = repo ]; then has "successor: ... and the run's" "$(cat "$T/err")" "this run's host is acme/widgets"
    else has "successor: ... and the run's" "$(cat "$T/err")" '["--discipline","ci-health","--host","acme/widgets"]'; fi
    nothing_written "successor: a discipline input whose $field names $want"
done
# Facts the stand-in reports wrong: a name starting with -, then a host that
# isn't owner/repo.
dreset; export CL_NAME=-x
srun >/dev/null 2>"$T/err"; eq "successor: a discipline named -x exits 1" 1 "$?"
has "successor: ... naming the token" "$(cat "$T/err")" "[-x]"
nothing_written "successor: a discipline named -x"
dreset; export CL_NAME=CI_Health
srun >/dev/null 2>"$T/err"; eq "successor: a discipline name outside its pattern exits 1" 1 "$?"
has "successor: ... naming the token" "$(cat "$T/err")" "[CI_Health]"
nothing_written "successor: a discipline name outside its pattern"
for h in acme -x/widgets; do
    dreset; export CL_REPO=$h
    srun >/dev/null 2>"$T/err"; eq "successor: a discipline host of [$h] exits 1" 1 "$?"
    has "successor: ... naming the token" "$(cat "$T/err")" "[$h]"
    nothing_written "successor: a discipline host of [$h]"
done
for rc in 1 2; do
    dreset; export CL_FACTS_RC=$rc
    srun >/dev/null 2>"$T/err"; eq "successor: a discipline run's run-facts exiting $rc exits 1" 1 "$?"
    nothing_written "successor: a discipline run's run-facts exiting $rc"
done
dreset; export RECORD_ROLE=
srun >/dev/null 2>"$T/err"; eq "successor: a discipline run with no role row exits 1" 1 "$?"
has "successor: ... naming the command that sets it" "$(cat "$T/err")" "state-stored-set.sh --session coord --run role"
nothing_written "successor: a discipline run with no role row"
for bad_rm in -x docs/roadmaps/plugin-system.md; do
    sreset; export CL_ROADMAP=$bad_rm
    srun >/dev/null 2>"$T/err"; eq "successor: a ROADMAP of [$bad_rm] exits 1" 1 "$?"
    nothing_written "successor: a ROADMAP of [$bad_rm]"
done
sreset "$(jq -c 'del(.goal)' <<<"$SUCC_INPUT")"
srun >/dev/null 2>"$T/err"; eq "successor: an input the renderer refuses exits 1" 1 "$?"
has "successor: ... with the renderer's reason" "$(cat "$T/err")" "goal: required"
nothing_written "successor: an input the renderer refuses"

# The row as it stands: a failed or stranded row of this topic exits 3; one
# of another topic lets a new attempt through.
for st in dispatch-failed stranded; do
    sreset; export SUCC_ROW="$st plugin-system-successor-1 2026-09-26"
    srun >/dev/null 2>"$T/err"; eq "successor: a $st row of this topic exits 3" 3 "$?"
    nothing_written "successor: a $st row of this topic"
    sreset; export SUCC_ROW="$st plugin-system-successor-0 2026-09-26"
    OUT=$(srun 2>"$T/err"); eq "successor: a $st row of another topic takes a new attempt" "0 session=$SUCC_S" "$? $OUT"
done
# A live session on the topic exits 5; the writer refusing the row exits 2.
sreset; printf '[{"name":"x","path":"/p","session_name":"%s"}]\n' "$SUCC_S" >"$ST/sessions.json"
srun >/dev/null 2>"$T/err"; eq "successor: a live session on the topic exits 5" 5 "$?"
nothing_written "successor: a live session on the topic"
sreset; export SUCC_WRITE_RC=65
srun >/dev/null 2>"$T/err"; eq "successor: a refused row write exits 2" 2 "$?"
eq  "successor: ... launching nothing" "" "$(grep '^niwa dispatch' "$ST/calls.log")"
sreset; export SUCC_WRITE_RC=10
srun >/dev/null 2>"$T/err"; eq "successor: a record that refuses the write exits 8" 8 "$?"
# A failed launch: the row reads dispatch-failed.
sreset; export NIWA_MODE=fail
srun >/dev/null 2>"$T/err"; eq "successor: a failed launch exits 4" 4 "$?"
has "successor: ... the row rewritten dispatch-failed" "$(calls)" "--successor dispatch-failed plugin-system-successor-1 --by coord"
lacks "successor: ... and never dispatched" "$(calls)" "--successor dispatched "
# A launch stopped at the deadline with the instance half made is failed too,
# and the message names both; one still being made settles nothing.
sreset; export NIWA_MODE=hang-left DISPATCH_DEADLINE_SECS=1
left_row half-made | jq -sc . >"$ST/left.json"
srun >/dev/null 2>"$T/err"; eq "successor, half-made row at the deadline: exits 4" 4 "$?"
has "successor, half-made row at the deadline: the row dispatch-failed" "$(calls)" "--successor dispatch-failed plugin-system-successor-1 --by coord"
has "successor, half-made row at the deadline: names what was left" "$(cat "$T/err")" "ws+$SUCC_S (half-made, /ws/ws+$SUCC_S)"
has "successor, half-made row at the deadline: names the deadline" "$(cat "$T/err")" "stopped at its 1 s deadline (DISPATCH_DEADLINE_SECS)"
sreset; export NIWA_MODE=hang-left DISPATCH_DEADLINE_SECS=1
left_row being-made | jq -sc . >"$ST/left.json"
srun >/dev/null 2>"$T/err"; eq "successor, an instance still being made: exits 6" 6 "$?"
lacks "successor, an instance still being made: the row stays dispatching" "$(calls)" "--successor dispatch-failed"
sreset; export NIWA_MODE=hang-left DISPATCH_DEADLINE_SECS=1
worker_row | jq -sc . >"$ST/left.json"
OUT=$(srun 2>/dev/null); eq "successor, listed after the deadline: confirmed" "0 session=$SUCC_S" "$? $OUT"
eq "successor, listed after the deadline: launched once" 1 "$(grep -c '^niwa dispatch' "$ST/calls.log")"
# Reads 1 and 2 come before the launch, 3 and 4 after it: the last one
# settles the row as the third does.
sreset; export NIWA_LIST_AT=2; rm -f "$ST/at.json"
srun >/dev/null 2>"$T/err"; eq "successor, the second read before the launch fails: exits 2" 2 "$?"
nothing_written "successor, the second read before the launch fails"
sreset; export NIWA_MODE=fail NIWA_LIST_AT=4; rm -f "$ST/at.json"
srun >/dev/null 2>"$T/err"; eq "successor, the last read fails: exits 6" 6 "$?"
lacks "successor, the last read fails: never dispatch-failed" "$(calls)" "--successor dispatch-failed"
sreset; export NIWA_MODE=fail NIWA_LIST_AT=4
worker_row | jq -sc . >"$ST/at.json"
OUT=$(srun 2>/dev/null); eq "successor, first listed at the last read: confirmed" "0 session=$SUCC_S" "$? $OUT"
eq "successor, first listed at the last read: launched once" 1 "$(grep -c '^niwa dispatch' "$ST/calls.log")"
sreset; export NIWA_MODE=fail NIWA_LIST_AT=4
worker_row | jq -sc 'map(del(.session_name))' >"$ST/at.json"
srun >/dev/null 2>"$T/err"; eq "successor, listed with no session name: exits 6" 6 "$?"
lacks "successor, listed with no session name: the row stays dispatching" "$(calls)" "--successor dispatch-failed"
lacks "successor, listed with no session name: never dispatched" "$(calls)" "--successor dispatched "
eq "successor, listed with no session name: launched once" 1 "$(grep -c '^niwa dispatch' "$ST/calls.log")"
has "successor, listed with no session name: names the instance" "$(cat "$T/err")" "ws+$SUCC_S (no session recorded, /p)"
# Every re-run finds it so until the instance is gone, and launches nothing.
sreset; export SUCC_ROW="dispatching plugin-system-successor-1 2026-09-26"
bare_row | jq -sc . >"$ST/sessions.json"
srun >/dev/null 2>"$T/err"; eq "successor, a resumed row with no session name: exits 6" 6 "$?"
eq "successor, a resumed row with no session name: launches nothing" 0 "$(grep -c '^niwa dispatch' "$ST/calls.log")"
has "successor, a resumed row with no session name: names the instance" "$(cat "$T/err")" "ws+$SUCC_S (no session recorded, /ws/ws+$SUCC_S)"
has "successor, a resumed row with no session name: says how to settle it by hand" "$(cat "$T/err")" "if nothing has changed, look for a running session of plugin-system-successor-1"
# A session recorded with no name isn't said to have none.
sreset; export SUCC_ROW="dispatching plugin-system-successor-1 2026-09-26"
bare_row | jq -sc 'map(.dispatch_id = "0123456789abcdef0123456789abcdef")' >"$ST/sessions.json"
srun >/dev/null 2>"$T/err"; eq "successor, a session with no name: exits 6, launches nothing" "6 0" "$? $(grep -c '^niwa dispatch' "$ST/calls.log")"
has "successor, a session with no name: says so" "$(cat "$T/err")" "(a session with no name, /ws/ws+$SUCC_S)"
has "successor, a session with no name: says how to settle it by hand" "$(cat "$T/err")" "if nothing has changed, look for a running session of plugin-system-successor-1"
# Nothing is launched beside a half-made or half-removed instance: neither
# shows that no worker runs. Once it is gone, the successor is launched.
for st in half-made half-removed; do
    sreset; export SUCC_ROW="dispatching plugin-system-successor-1 2026-09-26"
    left_row "$st" | jq -sc . >"$ST/sessions.json"
    srun >/dev/null 2>"$T/err"; eq "successor, a resumed row only $st: exits 6, launches nothing" "6 0" "$? $(grep -c '^niwa dispatch' "$ST/calls.log")"
    has "successor, a resumed row only $st: names it" "$(cat "$T/err")" "ws+$SUCC_S ($st, /ws/ws+$SUCC_S)"
    has "successor, a resumed row only $st: says how to settle it by hand" "$(cat "$T/err")" "record the row dispatch-failed (state-stored-set.sh --successor)"
    printf '[]\n' >"$ST/sessions.json"
    OUT=$(srun 2>/dev/null); eq "successor, a resumed row only $st, then gone: launched once" "0 session=$SUCC_S 1" "$? $OUT $(grep -c '^niwa dispatch' "$ST/calls.log")"
done
sreset
worker_row | jq -sc 'map(.state = "half-removed")' >"$ST/sessions.json"
srun >/dev/null 2>"$T/err"; eq "successor, a half-removed row that keeps its session name: exits 5" 5 "$?"
nothing_written "successor, a half-removed row that keeps its session name"
has "successor, a half-removed row that keeps its session name: says what to do" "$(cat "$T/err")" "(half-removed, /p), whose session may still be running: nothing launched beside it; use another topic"
sreset; export NIWA_MODE=fail NIWA_LIST_AT=4
{ left_row being-made; left_row being-made; } | jq -sc . >"$ST/at.json"
srun >/dev/null 2>"$T/err"; eq "successor, two rows at the last read: exits 6" 6 "$?"
lacks "successor, two rows at the last read: never dispatch-failed" "$(calls)" "--successor dispatch-failed"
sreset; export NIWA_LIST_AT=2
worker_row | jq -sc . >"$ST/at.json"
srun >/dev/null 2>"$T/err"; eq "successor, first listed at the second read: exits 5" 5 "$?"
nothing_written "successor, first listed at the second read"
sreset; export NIWA_LIST_AT=2
{ left_row being-made; left_row being-made; } | jq -sc . >"$ST/at.json"
srun >/dev/null 2>"$T/err"; eq "successor, two rows before the launch: exits 5" 5 "$?"
nothing_written "successor, two rows before the launch"
sreset; unset NIWA_LIST_AT; rm -f "$ST/at.json"
export SUCC_ROW="dispatching plugin-system-successor-1 2026-09-26"
left_row being-made | jq -sc . >"$ST/sessions.json"
srun >/dev/null 2>"$T/err"; eq "successor, a resumed row still being made: exits 6" 6 "$?"
eq "successor, a resumed row still being made: launches nothing" "" "$(grep '^niwa dispatch' "$ST/calls.log")"
sreset
left_row being-made | jq -sc . >"$ST/sessions.json"
srun >/dev/null 2>"$T/err"; eq "successor, an instance still being made before the launch: exits 5" 5 "$?"
nothing_written "successor, an instance still being made before the launch"
# The run's lock, held by a live process, exits 7.
sreset
mkdir -p "$W/.niwa/dispatch-briefs"; printf '%s\n' "$$" >"$W/.niwa/dispatch-briefs/.successor.coord.lock"
srun >/dev/null 2>"$T/err"; eq "successor: another run holding the run's lock exits 7" 7 "$?"
rm -f "$W/.niwa/dispatch-briefs/.successor.coord.lock"
# --- one pending successor at a time: the settle, exit 12, the same-topic re-run
#
# The row is settled against niwa's listing first (dc_successor_settle): a
# listed dispatching row becomes dispatched, an unlisted dispatched one
# stranded. Then a dispatching or dispatched row under another topic exits
# 12, and a re-run with the row's own topic confirms or re-launches it.
SDAY=$SHIRABE_TEST_DAY
S2_INPUT=$(jq -c '.topic = "plugin-system-successor-2"' <<<"$SUCC_INPUT")
S2_S=plugin_system_successor_2-""5e6f7a8b
S2_BRIEF="$W/.niwa/dispatch-briefs/plugin-system-successor-2.md"
succ_row() { { cat "$ST/succ_row" 2>/dev/null || printf '%s\n' "${SUCC_ROW:-}"; } | day_fold; }
list_s1() { printf '[{"name":"x","path":"/p","session_name":"%s"}]\n' "$SUCC_S" >"$ST/sessions.json"; }
# s2reset <row>: a dispatch naming plugin-system-successor-2 over that row.
s2reset() { sreset "$S2_INPUT"; export SUCC_ROW="$1" NIWA_NAME=$S2_S; }
s2_nothing() { # s2_nothing <label>: no write, launch or brief for topic 2
    eq "$1: nothing written or launched" "" "$(grep -E '^niwa dispatch|record write|request create|--successor' "$ST/calls.log")"
    if [ -e "$S2_BRIEF" ]; then bad "$1: no brief" "$S2_BRIEF"; else ok "$1: no brief"; fi
}

# A dispatched row whose session is listed: another topic exits 12.
s2reset "dispatched plugin-system-successor-1 2026-09-26"; list_s1
srun >/dev/null 2>"$T/err"; eq "pending: a listed dispatched row refuses another topic with exit 12" 12 "$?"
has "pending: ... naming its status" "$(cat "$T/err")" "dispatched plugin-system-successor-1"
eq  "pending: ... in dc_successor_pending_msg's listed sentence" \
    "dispatch-worker: a successor is pending: the Run successor row reads \`dispatched plugin-system-successor-1 2026-09-26\`, session \`$SUCC_S\` listed; a new successor can be dispatched once the row reads dispatch-failed or stranded" \
    "$(grep 'a successor is pending' "$T/err")"
eq  "pending: ... the row as before" "dispatched plugin-system-successor-1 2026-09-26" "$(succ_row)"
s2_nothing "pending: a listed dispatched row"
# A dispatching row nothing lists: exit 12, saying to run again with its topic.
s2reset "dispatching plugin-system-successor-1 2026-09-26"
srun >/dev/null 2>"$T/err"; eq "pending: an unlisted dispatching row refuses another topic with exit 12" 12 "$?"
has "pending: ... naming its status and topic" "$(cat "$T/err")" "dispatching plugin-system-successor-1"
eq  "pending: ... naming the --successor command and the topic to run again" \
    "dispatch-worker: a successor is pending: the Run successor row reads \`dispatching plugin-system-successor-1 2026-09-26\`, its launch unconfirmed; to finish it, run \`dispatch-worker.sh --session coord --successor\` again with successor_input.json naming \`plugin-system-successor-1\`" \
    "$(grep 'a successor is pending' "$T/err")"
eq  "pending: ... the row as before" "dispatching plugin-system-successor-1 2026-09-26" "$(succ_row)"
s2_nothing "pending: an unlisted dispatching row"

# The same topic again over a listed dispatched row: confirmed, nothing
# written or launched.
sreset; export SUCC_ROW="dispatched plugin-system-successor-1 2026-09-26"; list_s1
OUT=$(srun 2>"$T/err"); eq "same topic: a listed dispatched row is confirmed" "0 session=$SUCC_S" "$? $OUT"
eq  "same topic: ... no launch" 0 "$(grep -c '^niwa dispatch' "$ST/calls.log")"
eq  "same topic: ... no successor write" "" "$(grep -e '--successor' "$ST/calls.log")"
eq  "same topic: ... the row as before" "dispatched plugin-system-successor-1 2026-09-26" "$(succ_row)"
# The same at rotation_end, which is what the dispatch says to do when its last
# step wasn't confirmed: only that step is repeated, whether koto takes it this
# time or not. A successor that is gone from the listing isn't replaced.
mv "$SSS" "$T/state-stored-set.kept"
printf '#!/usr/bin/env bash\nexit 0\n' >"$SSS"
for rc in 0 3; do
    sreset; export SUCC_ROW="dispatched plugin-system-successor-1 2026-09-26" KOTO_STATE=rotation_end KOTO_NEXT_RC=$rc; list_s1
    export KOTO_NEXT_OUT='{"code":"push_owed","state":"rotation_end"}' WANT="0 session=$SUCC_S"
    [ "$rc" = 3 ] || export KOTO_NEXT_OUT='{"action":"done","state":"done_succeeded"}' WANT="0 session=$SUCC_S ended=done_succeeded"
    OUT=$(srun 2>"$T/err"); RC=$?
    eq  "same topic, rotation_end, the tick exits $rc: the last step is repeated" "$WANT" "$RC $(tr '\n' ' ' <<<"$OUT" | sed 's/ $//')"
    eq  "same topic, rotation_end, the tick exits $rc: ... one tick" 1 "$(grep -c '^koto next' "$ST/calls.log")"
    eq  "same topic, rotation_end, the tick exits $rc: ... no launch" 0 "$(grep -c '^niwa dispatch' "$ST/calls.log")"
    eq  "same topic, rotation_end, the tick exits $rc: ... no successor write" "" "$(grep -e '--successor' "$ST/calls.log")"
done
has "same topic, rotation_end: ... naming the topic to run again with" "$(cat "$T/err")" "again with the same topic, plugin-system-successor-1: it repeats this step and launches nothing"
sreset; export SUCC_ROW="dispatched plugin-system-successor-1 2026-09-26" KOTO_STATE=rotation_end
srun >/dev/null 2>"$T/err"; eq "same topic, rotation_end: an unlisted dispatched row exits 3" 3 "$?"
eq  "same topic, rotation_end: ... and launches nothing" 0 "$(grep -c '^niwa dispatch' "$ST/calls.log")"
mv "$T/state-stored-set.kept" "$SSS"
unset KOTO_STATE WANT
# A listed dispatching row: the launch ran and its confirm didn't. The
# settle writes dispatched, with no launch.
sreset; export SUCC_ROW="dispatching plugin-system-successor-1 2026-09-26"; list_s1
OUT=$(srun 2>"$T/err"); eq "same topic: a listed dispatching row is settled and confirmed" "0 session=$SUCC_S" "$? $OUT"
eq  "same topic: ... the row dispatched" "dispatched plugin-system-successor-1 $SDAY" "$(succ_row)"
eq  "same topic: ... no launch" 0 "$(grep -c '^niwa dispatch' "$ST/calls.log")"
# An unlisted dispatching row: launched again under the same row, once,
# with no second dispatching write.
sreset; export SUCC_ROW="dispatching plugin-system-successor-1 2026-09-26"
OUT=$(srun 2>"$T/err"); eq "same topic: an unlisted dispatching row is launched again" "0 session=$SUCC_S" "$? $OUT"
eq  "same topic: ... once" 1 "$(grep -c '^niwa dispatch' "$ST/calls.log")"
eq  "same topic: ... no second dispatching write" "" "$(grep -e '--successor dispatching' "$ST/calls.log")"
eq  "same topic: ... the row dispatched" "dispatched plugin-system-successor-1 $SDAY" "$(succ_row)"
sreset; export SUCC_ROW="dispatching plugin-system-successor-1 2026-09-26" NIWA_MODE=fail
srun >/dev/null 2>"$T/err"; eq "same topic: a re-launch that fails exits 4" 4 "$?"
eq  "same topic: ... the row dispatch-failed" "dispatch-failed plugin-system-successor-1 $SDAY" "$(succ_row)"
sreset; export SUCC_ROW="dispatching plugin-system-successor-1 2026-09-26" NIWA_LIST_FAIL=1
srun >/dev/null 2>"$T/err"; eq "same topic: a re-run that can't read the listing exits 6" 6 "$?"
eq  "same topic: ... the row still dispatching" "dispatching plugin-system-successor-1 2026-09-26" "$(succ_row)"
eq  "same topic: ... no launch" 0 "$(grep -c '^niwa dispatch' "$ST/calls.log")"

# A dispatched row missing from a listing that was read is stranded first.
s2reset "dispatched plugin-system-successor-1 2026-09-26"
OUT=$(srun 2>"$T/err"); eq "stranded: an unlisted dispatched row lets another topic through" "0 session=$S2_S" "$? $OUT"
has "stranded: ... the row stranded first" "$(calls)" "--successor stranded plugin-system-successor-1 --by coord"
eq  "stranded: ... then dispatched under the new topic" "dispatched plugin-system-successor-2 $SDAY" "$(succ_row)"
sreset; export SUCC_ROW="dispatched plugin-system-successor-1 2026-09-26"
srun >/dev/null 2>"$T/err"; eq "stranded: ... and the same topic exits 3" 3 "$?"
eq  "stranded: ... with the row stranded" "stranded plugin-system-successor-1 $SDAY" "$(succ_row)"
eq  "stranded: ... no launch" 0 "$(grep -c '^niwa dispatch' "$ST/calls.log")"

# A listing that can't be read writes nothing.
s2reset "dispatched plugin-system-successor-1 2026-09-26"; export NIWA_LIST_FAIL=1
srun >/dev/null 2>"$T/err"; eq "unread listing: another topic still exits 12" 12 "$?"
eq  "unread listing: ... saying the listing couldn't be read, not that a successor is live" \
    "dispatch-worker: a successor is pending: the Run successor row reads \`dispatched plugin-system-successor-1 2026-09-26\`, but the listing couldn't be read, so whether its session is live isn't known; dispatch again once the listing reads, and the row settles first" \
    "$(grep 'a successor is pending' "$T/err")"
eq  "unread listing: ... never naming dispatch-failed or stranded" 0 "$(grep -c 'dispatch-failed or stranded' "$T/err")"
eq  "unread listing: ... the row as before" "dispatched plugin-system-successor-1 2026-09-26" "$(succ_row)"
s2_nothing "unread listing: another topic"
sreset "$S2_INPUT"; export SUCC_ROW="dispatching plugin-system-successor-1 2026-09-26" NIWA_NAME=$S2_S NIWA_LIST_FAIL=1
srun >/dev/null 2>"$T/err"; eq "unread listing: a dispatching row exits 12 with the same unread sentence" \
    "12 dispatch-worker: a successor is pending: the Run successor row reads \`dispatching plugin-system-successor-1 2026-09-26\`, but the listing couldn't be read, so whether its session is live isn't known; dispatch again once the listing reads, and the row settles first" \
    "$? $(grep 'a successor is pending' "$T/err")"
s2_nothing "unread listing: a dispatching row"
sreset; export SUCC_ROW="dispatched plugin-system-successor-1 2026-09-26" NIWA_LIST_FAIL=1
srun >/dev/null 2>"$T/err"; eq "unread listing: the same topic exits 6" 6 "$?"
eq  "unread listing: ... the row as before, never stranded" "dispatched plugin-system-successor-1 2026-09-26" "$(succ_row)"
eq  "unread listing: ... no write" "" "$(grep -e '--successor' "$ST/calls.log")"

# The confirm write refused because a successor took the run over.
sreset; export SUCC_WRITE_RC=10 SUCC_WRITE_ON=dispatched CL_FENCE_BY=coord-next
OUT=$(srun 2>"$T/err"); RC=$?
eq  "fenced: a confirm refused by a takeover exits 0" 0 "$RC"
eq  "fenced: ... printing the session and the run that took over" "session=$SUCC_S
taken_over=coord-next" "$OUT"
sreset; export SUCC_WRITE_RC=10 SUCC_WRITE_ON=dispatched
srun >/dev/null 2>"$T/err"; eq "fenced: the same refusal with no fence exits 8" 8 "$?"
has "fenced: ... the fence was asked" "$(calls)" "coord-log fence --session coord"

# --- a successor brief names its role only on its invocation line -------------------------
#
# The nine fields the coordinator writes are read for manager or director as
# a whole word in any case, before the lock and the settle; the first string
# holding one exits 1 naming its field, with nothing written.
run_section() { jq -c '[(.run // [])[] | {key, value}]' <<<"$(DC_COORD_LOG="$T/coord-log-succ.sh" bash "$T/state-stored-set-succ.sh" --list)"; }
role_refused() { # role_refused <label> <field> <string>: exit 1 naming the field, nothing written
    local rc=$1 label=$2 field=$3 str=$4
    eq  "$label: exits 1" 1 "$rc"
    has "$label: ... stderr names the field" "$(head -1 "$T/err")" "dispatch-worker: refused: $field: "
    has "$label: ... and holds the string" "$(cat "$T/err")" "$str"
    nothing_written "$label"
    eq  "$label: ... no decision-next.sh read" "" "$(cat "$ST/decision-next.log" 2>/dev/null)"
}
for c in 'authority:.authority = "You are working for the director on acme/widgets."' \
         'goal:.goal = "Continue this roadmap, as the director asked."' \
         'checkpoints:.checkpoints = ["The run is taken over.", "The director hears of it."]' \
         'acceptance:.acceptance = ["The first report names this run.", "The director reads it."]' \
         'decisions:.decisions = [{"decision": "Hand over at wait.", "by": "the director"}]' \
         'read_first:.read_first = ["docs/director/notes.md"]' \
         'out_of_scope:.out_of_scope = ["What the director keeps."]' \
         'standing_rules:.standing_rules = ["Ask the director before a release."]' \
         'surfaces:.surfaces = [{"surface": "ci", "coordinator": "director-ci"}]'; do
    field=${c%%:*} expr=${c#*:}
    IN=$(jq -c "$expr" <<<"$SUCC_INPUT")
    STR=$(jq -r --arg f "$field" '.[$f] | if type == "string" then . elif (.[0] | type) == "object" then (.[0] | to_entries | map(.value) | last) else last end' <<<"$IN")
    sreset "$IN"; BEFORE=$(run_section)
    srun >/dev/null 2>"$T/err"; RC=$?
    role_refused "$RC" "role words: director in $field" "$field" "$STR"
    eq "role words: director in $field: ... the Run section as before" "$BEFORE" "$(run_section)"
done
# The string is cut at 80 characters.
LONGG="The successor reports to the director once the run is taken over and its first reconcile is out."
sreset "$(jq -c --arg g "$LONGG" '.goal = $g' <<<"$SUCC_INPUT")"
srun >/dev/null 2>"$T/err"; eq "role words: a long goal exits 1" 1 "$?"
eq  "role words: ... the string cut at 80 characters" "dispatch-worker: refused: goal: a successor brief names its role only on its invocation line, and this text names manager or director: [${LONGG:0:80}]" "$(head -1 "$T/err")"
# Whole words in any case; a word that only contains one passes.
for w in Manager DIRECTOR Managers directors co-director; do
    sreset "$(jq -c --arg w "$w" '.goal = "Continue this roadmap; the \($w) is told."' <<<"$SUCC_INPUT")"
    srun >/dev/null 2>"$T/err"; RC=$?
    role_refused "$RC" "role words: $w in the goal" goal "$w"
done
for w in directory managerial management task_manager; do
    sreset "$(jq -c --arg w "$w" '.goal = "Continue this roadmap; the \($w) is told."' <<<"$SUCC_INPUT")"
    OUT=$(srun 2>"$T/err"); eq "role words: $w in the goal is no role word" "0 session=$SUCC_S" "$? $OUT"
done
# Before the lock and the settle: a listed dispatching row isn't settled, and
# a held lock isn't reached.
sreset "$(jq -c '.goal = "Continue this roadmap; the director is told."' <<<"$SUCC_INPUT")"
export SUCC_ROW="dispatching plugin-system-successor-1 2026-09-26"; list_s1
srun >/dev/null 2>"$T/err"; eq "role words: before the settle, a listed dispatching row exits 1" 1 "$?"
eq  "role words: ... the row still dispatching" "dispatching plugin-system-successor-1 2026-09-26" "$(succ_row)"
sreset "$(jq -c '.goal = "Continue this roadmap; the director is told."' <<<"$SUCC_INPUT")"
mkdir -p "$W/.niwa/dispatch-briefs"; printf '%s\n' "$$" >"$W/.niwa/dispatch-briefs/.successor.coord.lock"
srun >/dev/null 2>"$T/err"; eq "role words: before the lock, a held lock exits 1, not 7" 1 "$?"
eq  "role words: ... the lock file unchanged" "$$" "$(cat "$W/.niwa/dispatch-briefs/.successor.coord.lock")"
rm -f "$W/.niwa/dispatch-briefs/.successor.coord.lock"
# At each scope a brief with no role word in its input has one line naming
# a role, its invocation line; `ask the director first` in the goal is refused.
for scope in roadmap discipline; do
    if [ "$scope" = roadmap ]; then sreset; else dreset; fi
    OUT=$(srun 2>"$T/err"); eq "role words: $scope scope with none exits 0" "0 session=$SUCC_S" "$? $OUT"
    eq  "role words: ... the brief has one line naming a role" 1 "$(grep -ciwE 'managers?|directors?' "$SBRIEF")"
    has "role words: ... its invocation line" "$(grep -iwE 'managers?|directors?' "$SBRIEF")" 'Run `/shirabe:coordinate '
    IN=$(jq -c '.goal += " ask the director first"' <<<"$SUCC_INPUT")
    if [ "$scope" = roadmap ]; then sreset "$IN"; else dreset "$IN"; fi
    srun >/dev/null 2>"$T/err"; RC=$?
    role_refused "$RC" "role words: $scope scope with ask the director first" goal "ask the director first"
done
# The worker path reads no role word: a worker's goal and a lane's goal naming
# both render them in their briefs.
RGOAL="The manager and the director both read the plugin API's report."
reset "$(jq -c --arg g "$RGOAL" '.goal = $g' <<<"$INPUT_DELIVER")"
OUT=$(run 2>"$T/err"); eq "role words: a worker goal naming both exits 0" "0 session=$PA_S" "$? $OUT"
has "role words: ... its brief renders them" "$(cat "$W/.niwa/dispatch-briefs/plugin-api.md")" "$RGOAL"
reset "$(jq -c --arg g "$RGOAL" '.entry_point = "coordinate" | .entry_args = ["docs/roadmaps/ROADMAP-sub.md"] | .run_mode = "" | .goal = $g' <<<"$INPUT_DELIVER")"; export RECORD_ROLE=manager
OUT=$(run 2>"$T/err"); eq "role words: a lane goal naming both exits 0" "0 session=$PA_S" "$? $OUT"
has "role words: ... its brief renders them" "$(cat "$W/.niwa/dispatch-briefs/plugin-api.md")" "$RGOAL"

# --- a handover waits while a decision arrival is unrecorded -------------------------------
#
# After the settled row decides, decision-next.sh --owed dispatch is read:
# an unrecorded-* rule exits 13 naming the write that records it, with
# nothing written; every other line lets the dispatch go on.
for c in 'unrecorded-open:--open-from-report' 'unrecorded-answer:--answer' 'unrecorded-evidence:--evidence' 'unrecorded-raise:--open --question'; do
    rule=${c%%:*} want=${c#*:}
    sreset; export DN_LINE=$rule; BEFORE=$(run_section)
    srun >/dev/null 2>"$T/err"; eq "arrival: $rule exits 13" 13 "$?"
    has "arrival: ... stderr names the rule" "$(cat "$T/err")" "dispatch-worker: a decision arrival is unrecorded ($rule): "
    has "arrival: ... and its write" "$(cat "$T/err")" "$want"
    [ "$rule" != unrecorded-raise ] || has "arrival: ... and the park" "$(cat "$T/err")" "--kind decision"
    nothing_written "arrival: $rule"
    eq "arrival: $rule: ... the Run section as before" "$BEFORE" "$(run_section)"
done
for line in none "withdraw 1" "reply 1" "redirect 1 3" "escalate 1" "take 1" "verdict 1"; do
    sreset; export DN_LINE=$line
    OUT=$(srun 2>"$T/err"); eq "arrival: [$line] lets it through" "0 session=$SUCC_S" "$? $OUT"
    eq  "arrival: ... one launch" 1 "$(grep -c '^niwa dispatch' "$ST/calls.log")"
    eq  "arrival: ... the row dispatched" "dispatched plugin-system-successor-1 $SDAY" "$(succ_row)"
    eq  "arrival: ... decision-next.sh read once, --owed dispatch" "--session coord --owed dispatch" "$(cat "$ST/decision-next.log")"
done
# The order: the settled row decides first.
s2reset "dispatched plugin-system-successor-1 2026-09-26"; list_s1; export DN_LINE=unrecorded-answer
srun >/dev/null 2>"$T/err"; eq "arrival order: a pending successor of another topic exits 12, not 13" 12 "$?"
sreset; export SUCC_ROW="dispatched plugin-system-successor-1 2026-09-26" DN_LINE=unrecorded-answer; list_s1
OUT=$(srun 2>"$T/err"); eq "arrival order: a same-topic confirm exits 0" "0 session=$SUCC_S" "$? $OUT"
eq  "arrival order: ... no launch" 0 "$(grep -c '^niwa dispatch' "$ST/calls.log")"
sreset; export SUCC_ROW="stranded plugin-system-successor-1 2026-09-26" DN_LINE=unrecorded-answer
srun >/dev/null 2>"$T/err"; eq "arrival order: a stranded row of this topic exits 3" 3 "$?"
sreset; export RECORD_ROLE= DN_LINE=unrecorded-answer
srun >/dev/null 2>"$T/err"; eq "arrival order: no role row exits 1" 1 "$?"
sreset; export SUCC_ROW="dispatching plugin-system-successor-1 2026-09-26" DN_LINE=unrecorded-answer
srun >/dev/null 2>"$T/err"; eq "arrival order: an unlisted dispatching re-run exits 13" 13 "$?"
eq  "arrival order: ... the row still dispatching" "dispatching plugin-system-successor-1 2026-09-26" "$(succ_row)"
eq  "arrival order: ... no launch" 0 "$(grep -c '^niwa dispatch' "$ST/calls.log")"
# A decision-next.sh that fails: exit 2, nothing written.
sreset; export DN_RC=2 DN_ERR="decision-next: cannot read the Decisions section"
srun >/dev/null 2>"$T/err"; eq "arrival: decision-next.sh exiting 2 exits 2" 2 "$?"
has "arrival: ... naming decision-next.sh and the exit" "$(cat "$T/err")" "decision-next.sh --owed dispatch exited 2"
has "arrival: ... and its first stderr line" "$(cat "$T/err")" "cannot read the Decisions section"
nothing_written "arrival: decision-next.sh exiting 2"

# --successor goes alone.
for other in --rebrief --releg "--releg-imported plugin-api"; do
    sreset
    # shellcheck disable=SC2086
    (cd "$W/inst" && bash "$S" --session coord --successor $other >/dev/null 2>&1); eq "successor: with $other is a usage error" 2 "$?"
done

# On the worker path the field is dropped: a worker input naming it
# dispatches as it would without it.
reset "$(jq -c '.successor = true' <<<"$INPUT_DELIVER")"
OUT=$(run 2>"$T/err"); RC=$?
eq  "successor: a worker input carrying successor still dispatches" "0 session=$PA_S" "$RC $OUT"
# A coordinate brief_input.json giving the discipline shape and successor
# itself is a lane's: the field is dropped, so the shape is refused.
reset "$(jq -c '.entry_point = "coordinate" | .entry_args = ["--discipline", "ci-health", "--host", "acme/widgets"] | .run_mode = "" | .successor = true' <<<"$INPUT_DELIVER")"
run >/dev/null 2>"$T/err"; eq "successor: a worker-path coordinate input setting successor with the discipline shape exits 1" 1 "$?"
has "successor: ... with the first-token refusal" "$(cat "$T/err")" "entry_args: the first token must be the positional argument, one line, not a flag"
eq  "successor: ... nothing written or launched" "" "$(grep -E '^niwa dispatch|record write|request create|--successor' "$ST/calls.log")"

# A successor is a coordinator: under a niwa that lists --profile it asks for
# the coordinator profile, and its prompt starts with its invocation either way.
for help in profile grant; do
    sreset; export NIWA_HELP=$help
    OUT=$(srun 2>"$T/err"); RC=$?
    eq  "successor profile ($help): exit 0" "0 session=$SUCC_S" "$RC $OUT"
    LAUNCHED=$(grep '^niwa dispatch' "$ST/calls.log")
    case $help in
        profile) has "successor profile ($help): --profile coordinator" "$LAUNCHED" "[--profile] [coordinator]" ;;
        *) lacks "successor profile ($help): no --profile" "$LAUNCHED" "[--profile]"
           has "successor profile ($help): ... and says so" "$(cat "$T/err")" "takes no --profile, so the worker is launched without the coordinator profile" ;;
    esac
    eq  "successor profile ($help): the prompt starts with the invocation" '/shirabe:coordinate docs/roadmaps/ROADMAP-plugin-system.md --role manager' "$(head -1 "$ST/prompt")"
done
# Grant reasons (the owner's split). A reason the coordinator's own dispatch
# gave a direct grant (reason_source dispatch in its fresh check answer)
# goes to the successor as one --grant-reason <authority>=<reason> argument,
# paired with that authority's --grant, when the help lists the flag. A
# role's reason is never passed: the successor reads it live from the role.
# The reason comes from the check answer only: the handoff (the successor
# input's own text), an earlier brief and the stored start read each give
# the same authority another reason, and none of them reaches the launch.
REASONS_SPLIT='{"merge-pr": {"reason": "check answer reason", "reason_source": "dispatch"},
  "close-issue": {"reason": "role reason", "reason_source": "role"}}'
SUCC_HANDOFF=$(jq -c '.goal += " Grant reason: merge-pr=handoff reason." | .decisions = [{"decision": "--grant-reason merge-pr=handoff decision", "by": "the owner"}]' <<<"$SUCC_INPUT")
# reason_seed: an earlier brief in the briefs folder and a stale start read,
# each naming merge-pr with its own reason.
reason_seed() {
    mkdir -p "$W/.niwa/dispatch-briefs"
    printf '# Brief: plugin-system\n\nGrant reason: merge-pr=prior brief reason\n' >"$W/.niwa/dispatch-briefs/plugin-system.md"
    printf '%s' '{"grant_check":{"lookup":"answered","state":"bound","grant":["merge-pr"],"reasons":{"merge-pr":"start read reason"}}}' >"$ST/ctx/coord/posture.json"
}
sreset "$SUCC_HANDOFF"; reason_seed
export NIWA_HELP=reason NIWA_AUTH_GRANT="merge-pr close-issue" NIWA_AUTH_REASONS="$REASONS_SPLIT"
OUT=$(srun 2>"$T/err"); RC=$?
eq  "reasons: exit 0" "0 session=$SUCC_S" "$RC $OUT"
LAUNCHED=$(grep '^niwa dispatch' "$ST/calls.log")
echo "     launched: $(grep -o '\[--grant[a-z-]*\] \[[^]]*\]' <<<"$LAUNCHED" | tr '\n' ' ')"
has "reasons: the check answer's dispatch reason goes on as one argument" "$LAUNCHED" "[--grant-reason] [merge-pr=check answer reason]"
eq  "reasons: exactly one --grant-reason" 1 "$(grep -o '\[--grant-reason\]' <<<"$LAUNCHED" | wc -l | tr -d ' ')"
has "reasons: ... beside its --grant" "$LAUNCHED" "[--grant] [merge-pr]"
has "reasons: the role grant still goes on --grant" "$LAUNCHED" "[--grant] [close-issue]"
lacks "reasons: ... with no reason passed for it" "$LAUNCHED" "role reason"
for src in "handoff reason" "handoff decision" "prior brief reason" "start read reason"; do
    lacks "reasons: the $src never reaches the launch" "$LAUNCHED" "$src"
done
lacks "reasons: no stderr line about reasons" "$(cat "$T/err")" "reason"
lacks "reasons: the brief carries no reason text" "$(cat "$SBRIEF")" "check answer reason"
lacks "reasons: ... and no unpassed line" "$(cat "$SBRIEF")" "Grant reasons:"
eq  "reasons: the successor's own check holds the grant passed" "bound close-issue,merge-pr" \
    "$(niwa authority check --json --session 0 -C "$W/inst" --point merge-pr | jq -r '"\(.state) \([.grant[].authority] | join(","))"')"

# reasons_unpassed is this script's alone: an input's own is dropped, so a
# successor whose reasons did go on gets no unpassed line.
sreset "$(jq -c '.reasons_unpassed = true' <<<"$SUCC_INPUT")"; reason_seed
export NIWA_HELP=reason NIWA_AUTH_GRANT="merge-pr close-issue" NIWA_AUTH_REASONS="$REASONS_SPLIT"
OUT=$(srun 2>"$T/err"); RC=$?
eq  "reasons: an input's own reasons_unpassed: exit 0" "0 session=$SUCC_S" "$RC $OUT"
has "reasons: ... the reason still goes on" "$(grep '^niwa dispatch' "$ST/calls.log")" "[--grant-reason] [merge-pr=check answer reason]"
lacks "reasons: ... and the brief has no unpassed line" "$(cat "$SBRIEF")" "Grant reasons:"

# A niwa whose help doesn't list --grant-reason (only names it in prose):
# the successor is dispatched as before, stderr says so, and the brief says it
# holds no reason for its direct grants.
for help in grant reasonprose; do
    sreset "$SUCC_HANDOFF"; reason_seed
    export NIWA_HELP=$help NIWA_AUTH_GRANT="merge-pr close-issue" NIWA_AUTH_REASONS="$REASONS_SPLIT"
    OUT=$(srun 2>"$T/err"); RC=$?
    eq  "reasons, no flag ($help): exit 0" "0 session=$SUCC_S" "$RC $OUT"
    LAUNCHED=$(grep '^niwa dispatch' "$ST/calls.log")
    lacks "reasons, no flag ($help): no --grant-reason" "$LAUNCHED" "--grant-reason"
    has "reasons, no flag ($help): the grant goes on as before" "$LAUNCHED" "[--grant] [merge-pr]"
    has "reasons, no flag ($help): stderr says so" "$(cat "$T/err")" "takes no --grant-reason, so the successor is dispatched holding no reason for its direct grants"
    has "reasons, no flag ($help): the brief says it holds no reason" "$(cat "$SBRIEF")" "Grant reasons: the niwa that dispatched you couldn't pass a reason with a --grant, so you hold no reason for your direct grants"
    lacks "reasons, no flag ($help): ... and carries no reason text" "$(cat "$SBRIEF")" "check answer reason"
done

# No reason at all, or only a role's: nothing passed, nothing said, under a
# niwa with or without the flag.
for help in reason grant; do
    for r in '{}' '{"merge-pr": {"reason": "role reason", "reason_source": "role"}}' '{"merge-pr": {"reason": "", "reason_source": "none"}}'; do
        sreset; export NIWA_HELP=$help NIWA_AUTH_GRANT="merge-pr" NIWA_AUTH_REASONS="$r"
        OUT=$(srun 2>"$T/err"); RC=$?
        eq  "reasons, none to pass ($help, $r): exit 0" "0 session=$SUCC_S" "$RC $OUT"
        lacks "reasons, none to pass ($help, $r): no --grant-reason" "$(grep '^niwa dispatch' "$ST/calls.log")" "--grant-reason"
        lacks "reasons, none to pass ($help, $r): nothing said" "$(cat "$T/err")" "reason"
        lacks "reasons, none to pass ($help, $r): no brief line" "$(cat "$SBRIEF")" "Grant reasons:"
    done
done

# A hostile reason: newlines, escape sequences, a bidirectional override,
# quotes, a command substitution and 5000 characters. The launch carries it
# as one argument, cleaned to one line of at most 200 characters, its quotes
# and shell text kept as inert text, and nothing ran.
HOSTILE=$(jq -nr '"it'"'"'s \"fine\"\n\u001b[2J\u001b]0;title\u0007$(touch '"$T"'/pwned) `touch '"$T"'/pwned2` \u202eevil\u202c;rm -rf / " + ("y" * 5000)')
sreset; export NIWA_HELP=reason NIWA_AUTH_GRANT="merge-pr" \
    NIWA_AUTH_REASONS="$(jq -nc --arg h "$HOSTILE" '{"merge-pr": {reason: $h, reason_source: "dispatch"}}')"
OUT=$(srun 2>"$T/err"); RC=$?
eq  "reasons, hostile: exit 0" "0 session=$SUCC_S" "$RC $OUT"
LAUNCHED=$(grep '^niwa dispatch' "$ST/calls.log")
ARG=$(grep -o '\[--grant-reason\] \[merge-pr=[^]]*\]' <<<"$LAUNCHED" | sed 's/^\[--grant-reason\] \[merge-pr=//; s/\]$//')
eq  "reasons, hostile: one --grant-reason" 1 "$(grep -o '\[--grant-reason\]' <<<"$LAUNCHED" | wc -l | tr -d ' ')"
# The text it should be, written out by hand: $HOSTILE as cleaning leaves
# it (the newline becomes one space, the escape sequences and the
# bidirectional override gone), then cut at 200 with a trailing space
# trimmed. Compared whole rather than by prefix, since $T's length (long
# on macOS) moves where the cut falls; for the same reason the cut can
# leave 199 characters when it lands on a space.
WANT=$(jq -nr --arg t "$T" '"it'"'"'s \"fine\" $(touch \($t)/pwned) `touch \($t)/pwned2` evil;rm -rf / " + ("y" * 5000) | .[0:200] | sub(" +$"; "")')
eq  "reasons, hostile: cut at 200 characters" "$(printf '%s' "$WANT" | jq -Rr 'length')" "$(printf '%s' "$ARG" | jq -Rr 'length')"
eq  "reasons, hostile: one line, quotes and shell text kept as text" "$WANT" "$ARG"
eq  "reasons, hostile: no control or format character on the command line" 0 \
    "$(printf '%s' "$ARG" | jq -Rr '[test("[\\p{Cc}\\p{Cf}]")] | map(select(.)) | length')"
if [ -e "$T/pwned" ] || [ -e "$T/pwned2" ]; then bad "reasons, hostile: nothing it names ran" "$(ls "$T")"; else ok "reasons, hostile: nothing it names ran"; fi
lacks "reasons, hostile: the brief carries none of it" "$(cat "$SBRIEF")" "pwned"

# A credential-shaped reason is never passed, and its text appears in no
# output, brief or detail: stderr names only its authority. The token is
# split in the source ('"p_"') so the file holds no token-shaped literal.
sreset; export NIWA_HELP=reason NIWA_AUTH_GRANT="merge-pr close-issue" \
    NIWA_AUTH_REASONS='{"merge-pr": {"reason": "use gh'"p_"'abcdefghijklmnopqrstuvwxyz0123456789", "reason_source": "dispatch"},
      "close-issue": {"reason": "triage owner", "reason_source": "dispatch"}}'
OUT=$(srun 2>"$T/err"); RC=$?
eq  "reasons, credential: exit 0" "0 session=$SUCC_S" "$RC $OUT"
LAUNCHED=$(grep '^niwa dispatch' "$ST/calls.log")
lacks "reasons, credential: not passed" "$LAUNCHED" "merge-pr=use"
has "reasons, credential: the other reason still goes on" "$LAUNCHED" "[--grant-reason] [close-issue=triage owner]"
has "reasons, credential: stderr names its authority" "$(cat "$T/err")" "the reason for merge-pr looks like a credential, so it isn't passed to the successor"
lacks "reasons, credential: its text is in no output, brief or recorded detail" "$OUT$(cat "$T/err" "$SBRIEF" "$ST/recorded.json" "$ST/calls.log")" "ghp_abcdefghij"

# The guard that pairs each reason with a --grant: a fresh read whose detail
# gives a reason for an authority the launch doesn't pass on --grant (here a
# stand-in posture-read.sh, since niwa's own answer only carries a reason on
# a held entry) emits no --grant-reason for it.
PR_REAL="$DW/skills/coordinate/scripts/posture-read.sh"
mv "$PR_REAL" "$PR_REAL.real"
cat >"$PR_REAL" <<'EOF'
#!/usr/bin/env bash
while [ $# -gt 0 ]; do [ "$1" = --detail ] && d=$2; shift; done
printf '%s' '{"grant_check":{"lookup":"answered","state":"bound","grant":["merge-pr"],"reasons":{"merge-pr":"paired","cut-release":"unpaired"},"reasons_withheld":["close-issue"]}}' >"$d"
EOF
sreset; export NIWA_HELP=reason NIWA_AUTH_GRANT="merge-pr"
OUT=$(srun 2>"$T/err"); RC=$?
mv "$PR_REAL.real" "$PR_REAL"
eq  "reasons, unpaired: exit 0" "0 session=$SUCC_S" "$RC $OUT"
LAUNCHED=$(grep '^niwa dispatch' "$ST/calls.log")
has "reasons, unpaired: the paired reason goes on" "$LAUNCHED" "[--grant-reason] [merge-pr=paired]"
lacks "reasons, unpaired: none for an authority not on --grant" "$LAUNCHED" "cut-release"
lacks "reasons, unpaired: a withheld authority not on --grant isn't named" "$(cat "$T/err")" "close-issue"
unset RECORD_ROLE NIWA_MODE NIWA_AUTH_REASONS
fi

if section "deliver execute scope work-on" "the fleet id on the invocation"; then
# Each entry point whose opener takes --fleet= gets the coordinator's
# fleet_id on its invocation, after any --koto-leg; the brief and the row
# don't carry it. A coordinator with no fleet_id mints one first, and keeps
# it. gh and git stand-ins log their arguments and stdin; none carries the id.
LOGBIN="$T/fleet-logbin"; mkdir -p "$LOGBIN"
printf '#!/usr/bin/env bash\nprintf "gh %%s\\n" "$*" >>"%s"\n[ -t 0 ] || cat >>"%s"\nexit 0\n' "$T/ghgit.log" "$T/ghgit.log" >"$LOGBIN/gh"
printf '#!/usr/bin/env bash\nprintf "git %%s\\n" "$*" >>"%s"\nexec "%s" "$@"\n' "$T/ghgit.log" "$(command -v git)" >"$LOGBIN/git"
chmod +x "$LOGBIN/gh" "$LOGBIN/git"
: >"$T/ghgit.log"
FLEET_IDS="$FLEET_FIXED"
for ep in deliver scope execute work-on; do
    case $ep in
        deliver) IN=$INPUT_DELIVER ;;
        scope) IN=$INPUT_SCOPE ;;
        execute) IN=$INPUT_EXEC ;;
        work-on) IN=$(jq -c '.entry_point = "work-on" | .entry_args = ["#12"]' <<<"$INPUT_DELIVER") ;;
    esac
    reset "$IN"
    OUT=$(PATH="$LOGBIN:$PATH" run 2>"$T/err"); eq "fleet /$ep: dispatched" 0 "$?"
    INV=$(sed -n 's/^[^`]*`\([^`]*\)`.*/\1/p' "$ST/prompt" | head -1)
    case "$INV" in
        *" --fleet=$FLEET_FIXED") ok "fleet /$ep: the invocation ends --fleet=<the coordinator's fleet_id>" ;;
        *) bad "fleet /$ep: the invocation ends --fleet=<the coordinator's fleet_id>" "$INV" ;;
    esac
    case "$INV" in
        *--koto-leg=*" --fleet="*) ok "fleet /$ep: ... after --koto-leg" ;;
        *--koto-leg=*) bad "fleet /$ep: ... after --koto-leg" "$INV" ;;
        *) ok "fleet /$ep: ... (no leg on this route)" ;;
    esac
    lacks "fleet /$ep: the brief doesn't carry the id" "$(cat "$W/.niwa/dispatch-briefs/plugin-api.md")" "$FLEET_FIXED"
    lacks "fleet /$ep: the row doesn't carry the id" "$(cat "$ST/rows/plugin-api.json")" "$FLEET_FIXED"
done
# No fleet_id yet: minted, stored, and the one on the invocation.
reset "$INPUT_DELIVER"; rm -f "$ST/ctx/fleet_id"
PATH="$LOGBIN:$PATH" run >/dev/null 2>&1; eq "fleet, none yet: dispatched" 0 "$?"
MINTED=$(cat "$ST/ctx/fleet_id" 2>/dev/null)
if [[ $MINTED =~ ^[0-9a-f]{32}$ ]]; then ok "fleet, none yet: the coordinator mints one first"; else bad "fleet, none yet: the coordinator mints one first" "[$MINTED]"; fi
has "fleet, none yet: ... and the invocation carries it" "$(cat "$ST/prompt")" "--fleet=$MINTED\`"
FLEET_IDS="$FLEET_IDS $MINTED"
# A coordinator worker's opener takes no --fleet=: its invocation has none.
reset "$INPUT_LANE"; export RECORD_ROLE=manager NIWA_HELP=profile
PATH="$LOGBIN:$PATH" rrun >/dev/null 2>&1; eq "fleet /coordinate: a lane is dispatched" 0 "$?"
lacks "fleet /coordinate: the invocation has no --fleet=" "$(cat "$ST/prompt")" "--fleet="
unset RECORD_ROLE NIWA_HELP
# An id that can't be read: exit 2, nothing written, nothing launched.
reset "$INPUT_DELIVER"; rm -f "$ST/ctx/fleet_id"; export KOTO_ADD_FAIL_KEY=fleet_id
OUT=$(run 2>"$T/err"); RC=$?
eq "fleet, the mint fails: exit 2" 2 "$RC"
lacks "fleet, the mint fails: no launch" "$(calls)" "niwa dispatch"
lacks "fleet, the mint fails: no row written" "$(calls)" "record write plugin-api"
unset KOTO_ADD_FAIL_KEY
LEAK=""
for id in $FLEET_IDS; do grep -qF -- "$id" "$T/ghgit.log" && LEAK="$LEAK $id"; done
eq "fleet: no gh or git call carried a fleet id" "" "$LEAK"
fi

if section "deliver scope work-on" "the held issue on the invocation"; then
# With held pull requests on, take_milestone opened the unit's held pull
# request and recorded it in coord/held.json. A /deliver or /scope worker is
# handed the issue as --issue=, so its take continues in that pull request
# rather than opening its own; /work-on names the issue as its argument.
held_pick() { # held_pick <issue form>: Feature 2 with that issue in pick
    printf '%s' "$PICK_ROADMAP" | jq -c --arg i "$1" '.units |= map(if .unit == "Feature 2" then .issue = $i else . end)' >"$ST/ctx/coord/pick.json"
    printf '{"acme/widgets#12":"acme/widgets#200","acme/widgets#100":"acme/widgets#150"}' >"$ST/ctx/coord/held.json"
}
inv() { sed -n 's/^[^`]*`\([^`]*\)`.*/\1/p' "$ST/prompt" | head -1; }
export SHIRABE_HELD_PR=on
for ep in deliver scope; do
    case $ep in deliver) IN=$INPUT_DELIVER ;; scope) IN=$INPUT_SCOPE ;; esac
    reset "$IN"; held_pick acme/widgets#12
    run >/dev/null 2>"$T/err"; eq "held /$ep: dispatched" 0 "$?"
    case "$(inv)" in
        *" --fleet=$FLEET_FIXED --issue=acme/widgets#12") ok "held /$ep: the invocation ends --issue=<the held issue>" ;;
        *) bad "held /$ep: the invocation ends --issue=<the held issue>" "$(inv)" ;;
    esac
done
reset "$INPUT_DELIVER"; held_pick "#12"
run >/dev/null 2>&1; has "held: pick's short form finds the same issue" "$(inv)" "--issue=acme/widgets#12"
reset "$(jq -c '.entry_point = "work-on" | .entry_args = ["#12"]' <<<"$INPUT_DELIVER")"; held_pick acme/widgets#12
run >/dev/null 2>&1; lacks "held /work-on: its argument names the issue, so no --issue=" "$(inv)" "--issue="
reset "$INPUT_DELIVER"; held_pick acme/widgets#13
run >/dev/null 2>&1; lacks "held: an issue coord/held.json doesn't record adds nothing" "$(inv)" "--issue="
reset "$INPUT_DELIVER"; held_pick acme/widgets#12; rm -f "$ST/ctx/coord/held.json"
run >/dev/null 2>&1; lacks "held: no coord/held.json adds nothing" "$(inv)" "--issue="
export SHIRABE_HELD_PR=off
reset "$INPUT_DELIVER"; held_pick acme/widgets#12
run >/dev/null 2>&1; lacks "held off: the invocation is as before" "$(inv)" "--issue="
unset SHIRABE_HELD_PR
fi

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
