#!/usr/bin/env bash
# coordinate-open.sh -- /coordinate's entry: the invocation's tokens to the
# session's variables, and a fresh per-run session.
#
# The record lives in a run's koto session on this host
# (docs/designs/current/DESIGN-coordinator-record-teardown.md; PRD R12). The
# session store needs koto's `context list --prefix` and `session import`; a
# koto without either is refused before anything else (`refused=store-unsupported`,
# exit 2), naming what it lacks. A start then asks state-read.sh --candidate
# about this host's runs of the scope that hold a record, against the shipped
# template's hash. At discipline scope the candidate is only a rotation still
# open by the window rule (today on or before its end date, no reasoning
# written); after it ends the start opens a new run, which carries the rotation
# as its predecessor. The newest, live, the scope's only live run, compiled
# from that hash, passing provenance, whose find recorded the session
# (coord/source.json) and with no directed transition, is resumed: no session
# opens and none is cancelled, the run keeps its stamp, and the output is
# `resumed=1` then `session=<it>` (settings given with the invocation aren't
# applied to it). One that fails any of those is carried: a new run opens,
# every record/ and legs/ key of the old run is copied into the new one
# through the write core (core_carry, which leaves the Standing parent-word
# rows behind), the copy is checked (every key listed
# in the new run, its record/meta read back at the old run's written time,
# and the old run's record/meta unchanged), printing `carried=<old>`, and only
# then is any other live run of the scope, the old run among them, cancelled
# (never cleaned up, so its log stays readable). A carry cut short, or one the
# check fails, leaves the old run untouched and cancels the new one, which
# holds no record/meta: it exits 1 (`failed=carry`), and the next start
# carries again. When koto refuses a read of the old run as
# session_bound_elsewhere (its cloud backend answers a run only in the
# directory it is bound to; shirabe#1257) the start is refused instead,
# `refused=bound-elsewhere` (exit 2). Only a koto older than 0.31.0 refuses
# so, and the refusal says to upgrade it, in order: stop the predecessor,
# upgrade koto, start again here, and only then reap. A run of the scope newer than every holder
# whose keys koto won't list may hold the record, so the start opens nothing
# and is refused: `refused=bound-elsewhere` as above, or
# `refused=candidate-unreadable` with koto's reason (exit 2), never a
# `session=` for an empty run.
#
# A run's record/meta names the template compat it was compiled at and its
# template fingerprint (template_compat, template_fingerprint; shirabe#1333),
# so a later plugin whose compat table no longer lists the run still knows how
# far behind it is. The write core records them where record/meta is born: the
# carry here, the legacy import a fresh start calls, and the seed the run's
# own find makes on a fresh start (the opener leaves a fresh run holding no
# record). A takeover replaces the predecessor's pair with its own. The
# template-incompatible refusals read the run's compat through coord-log.sh
# compat, which prefers that record to the table.
#
# A resumable run another Claude session drives is taken over instead
# (docs/designs/DESIGN-coordinate-successor-continues.md, Decision 1): its
# record/meta names another driver, or no driver and another coordinator
# address than this session's name (CLAUDE_CODE_SESSION_ID, and the name its
# Claude job state file gives it). A new run continues it through koto's fence,
# `koto init <new> --continues <run> --supersede --expect-state <its state>`
# carrying record/, legs/, taken_legs, leg_children, brief_input.json,
# wait_target, leg_consumed and telemetry/ (the cut ledger); from then on koto
# refuses every write to the old run with session_superseded, naming the new
# one, and coord-log.sh live-session no longer lists it. The new run's
# record/meta takes this session as its driver and the new run's own template
# compat and fingerprint in place of the predecessor's, its sessions list this
# session's Claude session id after the predecessor's, and its lineage, when
# the predecessor held none, is the chain's first run's header session_id,
# all in the same write as the driver (chain_set after it fills only a
# lineage that write couldn't read). Its coordinator row takes this session's
# name (which clears the told set), one takeover entry is appended (none, with
# the reason on stderr, when the entries there can't be read), and
# record/meta's takeover_done is written last. Nothing is
# cancelled, rebound or copied key by key. It prints `outcome=continued`,
# `predecessor=<run>`, `session=<new>` and `predecessor_stopped=yes|no`: yes
# when the old run was live by the liveness probe (dispatch-common.sh
# dc_session_live) just before the fence. Then `watcher=` and `leg_wake=`
# (Decision 3). koto's fence rings the old run's wake file once, so a
# `koto request watch` armed on it exits, and the old run's next tick is
# refused session_superseded. `watcher=stopped` when such a watch ran on this
# host before the fence and has exited, `absent` when none ran here, and
# `unobserved` when the old run's session names another host as its last
# writer (koto's version.json), whose watches no ring here reaches, or a
# watch found here still runs 5 seconds on. `set_aside=<section>:<row>,...`
# follows those two when the copied record held rows or keys this version
# can't read: each was moved, as it was written, to the new run's
# coord/set-aside.json before anything else was read or written there
# (state-write-core.sh, core_fit_carried), and a later resume or plain carry of
# the run prints what is still there. `leg_wake=supported` on koto
# 0.31.0 and later, which follows supersede events when it rings a request's
# principals, so a leg an earlier member opened wakes the new run's watch;
# `unsupported` on an older koto, which still takes the run over. The skill
# arms `wait-watch.sh --session <new>`, whose slices are koto request
# watches, from the printed `session=` before the first tick; no script can
# start a watch whose wake reaches the agent. Once the new run holds its
# route, each open question waiting on the old run (a question passed up to
# it, or a worker's question to the anchor that held it, once koto reads that
# anchor as taken over) is carried to the new
# run with one koto `carried` event (carry_questions, below), so
# /shirabe:pending lists it once, waiting on the new run, with its original
# raiser and age, and nothing raises it again; a question the old run raised
# keeps its holder. It prints `questions_carried=<n>` and, when koto refused
# or didn't count a carry, `questions_left=<identities>`, each one's reason
# and the carry to run by hand on stderr; `unknown` among them when koto, at
# 0.54.1 or older, couldn't list the anchor's questions, which stay behind.
# A carry that fails never fails the takeover: the fence is taken and the new
# run already holds the record, so the question just keeps waiting on the old
# run. The same opener run again from
# this session finds the new run its own and resumes it, printing
# `outcome=resumed` and writing nothing. One cut short after any step
# converges on the same command run again: before the fence nothing was
# written and it takes over afresh; after it, this session knows the run as
# its own by the fence's actor (its Claude session) and finishes what is
# missing, running koto init again under the fence's name when the successor
# is absent or its carry unfinished, and prints `outcome=continued`. Of two
# sessions taking one run over at once, koto's fence lets exactly one through.
# `--continues <run>` names the predecessor; without it, it is the newest
# member of the scope's one unfinished run. A refused takeover writes nothing,
# leaves the predecessor driving, and prints `outcome=refused` and `reason=`,
# exit 2:
#   ambiguous-scope          more than one run of the scope is unfinished
#   not-newest-member        --continues names a run that isn't the newest
#                            member of the scope's unfinished run
#   taken-over               another Claude session fenced the run (it lost
#                            the race, or its rival's takeover is under way),
#                            or this session has no Claude session id and the
#                            run is one a takeover has touched
#   predecessor-unstoppable  the fence couldn't be taken (koto's
#                            fence_unavailable, with its message), or the
#                            run moved state twice before it
#   template-incompatible    the run's compat number isn't the shipped one, or
#                            its state isn't in the shipped template; names
#                            both compat numbers and compiled hashes
#   koto-too-old             this koto lacks init --supersede and its flags
# (or koto's own code for any other refusal), among them:
#   cloud_unsupported        koto's cloud backend refuses init --supersede
#                            on koto 0.28.0 through 0.31.0, so on it a
#                            takeover ends at the fence (koto 0.32.0 and
#                            later fence there too)
# A koto init that fails once the fence names this session's successor (its
# create, its carry, or a bucket read on a re-run, whatever code koto gives) is
# no refusal, since the predecessor is fenced and drives no more: the start
# stops with `failed=takeover_unfinished`, exit 1, koto's exit, code and
# message in its message, and the same opener run again from this session
# finishes the takeover once what koto names is fixed.
# A read the takeover needs that fails (the run's driver or coordinator row,
# or the predecessor's state, variables or log) stops the start instead:
# `failed=takeover_read`, exit 1, koto's own reason in the message and nothing
# written. A driver that couldn't be read is never taken for no driver, so such
# a run is neither resumed as this session's own nor taken over as driverless.
# A record the schema refuses (a row this plugin doesn't know, as a newer
# plugin's record looks to it) stops the start the same way, before the fence,
# with the schema's reason in the message, so the run's driver keeps it.
#
# A fresh start (no session here holds the scope's record) opens
# `coordinate-<scope-slug>-<UTC stamp>`, cancels any other live run of the
# scope (at once, since there is no carry to wait on), and then calls the
# legacy importer (../legacy-import/import.sh) once:
# `--lookup` for an open coordinator record still on GitHub, and, when it
# answers `record <n>`, the import of that record into the new run, printing
# `record-imported=<n>`. A discipline's next rotation is not a fresh start: the
# ended rotation's session is here, and the new run's find carries it. What
# the lookup says on stderr (a candidate it skipped) is passed on. The import's refusal (`record-unreadable`, a body it
# can't read, or `several`, more than one open record) stops the start for the
# person: the new run is cancelled and the output is `refused=<code>` (exit
# 2). An import that fails part way cancels the new run too (`failed=import`,
# exit 1), and the next start imports again. A resume, a carry and an
# `--import` never call it.
#
# An import (PRD R14) moves a run another host started here: `--import
# <session> --from <workspace path>` with the roadmap path, or a discipline's
# --discipline and --host, and no other setting. Before koto runs, the opener
# refuses, in this order: a name that isn't a
# run of this scope (`refused=session-name`) and another live run of the scope
# here (`refused=session-live`; the import's own target may be live, after
# koto's import_unmarked, since the same import run again only marks the
# source). koto's `session import` then brings the
# run from the bucket, taking the template from the bucket only under
# `--trust-template`, and marks the source migrated; its refusals print
# `refused=<koto code>`. The imported copy must be a run this plugin can
# continue, or it stays here refused: a template this plugin can drive, the
# shipped one or one the compat table beside it lists at the shipped compat
# number (`refused=template-incompatible`, naming both compat numbers and
# hashes), a find that recorded the session (`refused=session-source`) and no
# directed transition (`refused=session-directed`). A plain start then carries
# it, except after session-source: a run whose find never ran is no resume
# candidate, so the start opens a new run as with no session here and cancels
# the imported one. record/host takes the source's workspace, session and
# template hash: on the run the import leaves driving, the copy on an older
# koto and the new run after a takeover (below).
#
# An import that stops after koto imported the copy, before the run is taken
# over or resumed (a log that couldn't be read, a record/host write or a
# takeover write refused), prints `failed=<kind>`, `imported=<session>`,
# `outcome=incomplete` and `reason=<kind>`, with the step's own refusal on
# stderr, and exits 1. The same import run again from this session finishes
# it: koto's import of a copy already complete here writes nothing, and the
# opener goes on from the step that stopped.
#
# On koto 0.32.0 and later, which keep an import's source as a read-only
# predecessor of the copy (koto#540) and fence a run on the cloud backend
# (koto#525), the copy is then taken over, as a takeover on one host takes a
# run over (above): the copy is the predecessor, fenced, and a new run opened
# from this plugin's root and template carries its record/, legs/, taken_legs
# and leg_children, so neither the plugin-root rebind nor provenance is asked.
# Nothing is written to the copy: its plugin root is the source host's, so the
# record writers refuse it, and record/host is written on the new run, before
# its takeover is marked done. The takeover records this Claude session as the new run's driver, so a
# session with no CLAUDE_CODE_SESSION_ID is refused before koto runs
# (`refused=session-id`). The output is `imported=<session>`, then the
# takeover's lines: `outcome=continued`, `predecessor=<the copy>`,
# `session=<new>`, `predecessor_stopped=`, `watcher=` and `leg_wake=`. The new
# run opens at the template's first state, so it reconciles on this host from
# its first tick, and the opener prints no `state=` or `tick=` line. The
# source refuses every write already, and koto follows its migration to the
# copy's successor, so the source's next tick, in the workspace it ran in, is
# refused session_superseded naming the new run. The same import run again
# finds the copy here and fenced: from the session that took it over it
# prints `outcome=resumed` and `session=<new>` once that takeover finished,
# and finishes it when it was cut short after the fence; from any other
# session it is refused `taken-over`.
#
# On an older koto the copy is resumed. It must also pass provenance
# (`refused=session-provenance`; a run from another plugin root whose template
# lets koto rebind it is re-attached with this root first, and refused only
# when that attach is). Before record/host, a caller with a Claude session id
# is recorded as the copy's driver, so the writers' driver check passes its
# writes to a record whose driver or coordinator row names the source's
# session. The output is `imported=<session>`, `resumed=1`,
# `session=<it>`, then `state=<the run's state>` and, when the run waits at
# the hub, `tick=moved`: the first tick, which sends it through a full
# reconcile on this host. A run at reconcile reconciles again by itself; one
# anywhere else does when it reaches the hub, whose directive checks for a
# reconcile still owed (`reconcile-report-get.sh --check` exits 3) on every
# visit. A state koto doesn't report reads `state=unknown`. A resume or a
# carry on the same host prints neither line: nothing moved.
#
# Every start that leaves the run holding a record (a resume, a carry, a
# takeover, an import, and a fresh start the legacy importer filled) then
# writes the Run section's `rules` digests of the files this session loaded as
# rules: rule-files.sh lists them from --plugin-root and the working
# directory, and state-stored-set.sh --rule-files writes them --by the run's
# session name. A fresh start's record is seeded later, by the run's find, and
# state-open.sh writes them there. A failed digest write never fails the
# start: it prints `warning=rules-unrecorded` after `session=` and the
# start's other lines, the reason on stderr, and the next start writes them.
#
# Tokens, in order, from a JSON array of strings in <args-file>:
#   <roadmap-path>               roadmap scope (docs/roadmaps/.../ROADMAP-<name>.md)
#   --discipline <name>          discipline scope
#   --host <owner/repo>          the record's host (discipline scope; at roadmap
#                                scope it is the repository this runs in)
#   --cap <n>, --parked-bound <n>, --rotation-days <n>
#   --reports-to <topic>         the dispatch topic of the coordinator this run
#                                reports to; without it the run reports to a
#                                person. Fixed for the run: every escalation goes
#                                there (REPORTS_TO)
#   --continues <run>            the run a takeover continues; it must be the
#                                scope's newest member (not with --import)
#   --role manager|director      this run's role (docs/designs/DESIGN-coordinator-named-roles.md,
#                                Decision 1), read outside the variable pairs
#                                on every path, an import's included
#   --role-change-by <name>, --role-change-source dispatcher|person
#                                with --role, both or neither: a change of the
#                                recorded role from above (PRD R5)
#   --import <session>, --from <workspace path>, [--trust-template]
#                                import that run from the bucket (with the
#                                roadmap path, or a discipline's --discipline
#                                and --host; no other setting)
#   --                           everything after it is the human's decisions:
#                                shown to the coordinator, never a setting
# At roadmap scope it also sets ROADMAP_FORM, milestone when the roadmap file
# in the working tree is a milestone roadmap, roadmap/v2 or roadmap/v3
# (milestone.sh is-milestone), else feature; no token sets it.
# Values reach koto only through a vars file, mapped with jq; koto checks each
# against its variable's pattern and refuses a bad or repeated one at init,
# with no session left behind. --role and the change flags aren't variables:
# this script checks them before any koto call (below, "The run's role").
#
# Usage: coordinate-open.sh [--plugin-root <path>] [--dispatched-by <name>] [--brief <path>] <args-file>
# Prints koto-open.sh's result line, then `session=<name>` on success. At
# discipline scope with no --host it opens nothing and prints
# `ask=host`: ask the human once, with a recommendation, and re-invoke with
# --host. It never defaults to the repository it runs in there.
#
# --dispatched-by <name> names the coordinator run that dispatched this one, a
# message-path worker whose brief carries this invocation with the name filled
# in (render-brief.sh). It is any koto session name (^[A-Za-z0-9][A-Za-z0-9._-]*$,
# at most 200 bytes), its form checked before any koto call, and never the
# run's own name, checked once that name is known and before the run is opened,
# resumed or imported. koto also has to find it on this machine: before any
# run is opened, resumed, carried or imported, the opener asks koto once
# (dl_look in scripts/lib/dispatch-link.sh). A name koto plainly doesn't find,
# a Claude session's say, is a usage refusal (exit 64), and every run stays as
# it was; without the flag the same start isn't stopped here. A coordinator
# run's name or an anchor's that koto doesn't find, and an answer that settles
# nothing, are a notice on stderr, and the start goes on. Once the run is
# open, carried, resumed or imported, the opener runs
# `koto session link <run> --dispatched-by <name>`, which writes the link into
# the run's own session, so koto keeps the run while its dispatcher's
# hierarchy is alive. That link is the run's route, the session a question it
# passes up goes to, and a run holds at most one (link_route, below): a <name>
# that is a run of this scope (a successor's brief names the run it
# continues) is not linked, the run being joined to it instead, and a run
# taking over or carrying another with no route of its own given takes the
# earlier run's route. A resumed run already routed elsewhere keeps its route,
# said on stderr. A failed link is run once more; a second failure prints
# `warning=link-failed dispatched_by=<name>` after session=<name>, records the
# same two facts in the run's key session/link-warning, and leaves the exit
# code as it was: the run goes on, only outside the dispatcher's hierarchy.
# The retry, warning and record are scripts/lib/dispatch-link.sh's. Without the
# flag a fresh run gets no link, and a carried or taken-over one takes the
# earlier run's route, if it has one. Two links are never kept: koto's
# session origin reads the earliest and decisions readdress the first by
# name, so with two they can disagree on where a question goes. On a takeover, a --dispatched-by
# naming the run in the carried record's Run `successor` row's Set by (the
# successor that run dispatched with dispatch-worker.sh --successor) also
# clears that row, in the step that writes the coordinator and role rows; any
# other takeover keeps it.
#
# A carried run (a recycled coordinator: a new run holding an earlier run's
# record), a takeover's new run, and a new run whose --dispatched-by names a
# run of this scope are joined to the earlier run, not linked to it: the new
# run's chain/parent names it, which koto's retention counts as a hierarchy
# join, and coord/predecessor names it for this skill's readers. A carry
# writes both as soon as it lands; a write that fails twice is said on stderr
# and the run goes on. Runs opened before the join held the earlier run as a
# dispatched-by link, and the readers still accept that link. A carry also
# writes one key in the run it carried, coord/carried-by naming the new run
# (carry_point), so a question from a worker the carried run dispatched goes
# to the new run; a carry that fails after writing it takes it back.
#
# --brief <path> names the brief file a dispatched start was given
# (render-brief.sh puts it on the brief's opener line). It is checked before
# anything opens (brief_check, below), refused=brief (exit 2) when it fails,
# and recorded in record/host as briefs:<label> and briefs-digest:<label>
# once the run holds a record: on a resume, a takeover, a carry, an import
# and a fresh start the legacy importer filled. A fresh start leaves the run
# holding no record, so it stores the checked brief (its resolved path, label
# and digest) in the run's coord/start_brief.json, and state-open.sh writes
# the two rows from it after record_open's seed, through the same --host
# write; the intake checks the digest when it reads the file. A write or
# store that fails prints warning=brief-unrecorded after session=, and the
# start goes on. A scratch file the check couldn't make is failed=brief
# (exit 1), nothing opened.
#
# Guidance. stdout is only the key=value lines. A takeover, an import, a
# carry, a directory handover, a refusal or an ask also prints, on stderr,
# the block of guidance its situation needs before the first tick (guide,
# below; the text is the wording table's guide.<family> rows), at most once
# a start and before any final refusal line:
#   takeover             outcome=continued
#   takeover-refused     outcome=refused from a takeover
#   takeover-unfinished  failed=takeover_unfinished
#   import               every --import that passes the checks of its flags,
#                        the store and the dispatcher, before anything else it
#                        prints on stdout
#   import-template      refused=import_template_unavailable, the refusal
#                        that names --trust-template
#   import-legs          imported=
#   import-incomplete    outcome=incomplete
#   import-moved         state= (and tick=moved) on an older koto's resume
#   carry                carried= and failed=carry
#   handover             refused=bound-elsewhere, refused=candidate-unreadable
#   ask-host, ask-role   ask=host, ask=role
#   role-read, role-refused, role-changed, role-unwritten
#                        failed=role_read, outcome=refused from a role,
#                        role_changed_from=, warning=role-change-unwritten
#   dispatched-self      the --dispatched-by usage on a resume or carry
#   store-unsupported, rules-unrecorded
#                        refused=store-unsupported, warning=rules-unrecorded
#   brief, brief-unrecorded
#                        refused=brief, warning=brief-unrecorded
#   compat               session= of a resume whose compiled template isn't
#                        the shipped one and whose own compiled copy's pick
#                        text holds none of the table's
#                        compat-guide.phrase rows (compat_guide, below)
#
# The role. Every start that knows the run's role prints role=<manager|director>
# with its result lines, and role_changed_from=<old> for an accepted change
# from above (with role_change_by= and role_change_source= on a carried
# rotation, for predecessor_carry). A start with no --role and no recorded
# role to continue prints ask=role (exit 10) before anything is written; a
# role other than manager or director is refused=invalid_role (exit 2); a
# --role differing from the recorded one is outcome=refused with
# reason=role-mismatch, or reason=role-change-refused for a change the
# change flags don't carry from above (exit 2); a recorded role that can't be
# read is failed=role_read (exit 1). The row is written on a resume (before
# outcome=resumed), by finish_takeover on a takeover, after cancel_others on
# a same-host carry for an accepted change (warning=role-change-unwritten
# when that write fails, exit 0), and on an import once the copy lands; a
# write that fails on a resume, takeover or import is failed=role_write or
# failed=takeover_record (exit 1) with no result lines.
#
# Exit codes: 0 opened or resumed; 10 the human must name the host or the role first; 2
# this koto lacks the session store's features (`refused=store-unsupported`),
# or --brief names no file it can take (`refused=brief`), or the legacy importer refused the start (`refused=record-unreadable` or
# `refused=several`), or koto refused a read of the run the start would
# carry (`refused=bound-elsewhere`, `refused=candidate-unreadable`); 1 the
# shipped template didn't compile
# (`failed=template_compile`), this host's runs couldn't be read
# (`failed=resume_candidate`), a cancel failed, a carry failed after the new
# run opened (`failed=carry`), the legacy import failed (`failed=import`), or
# --brief's check couldn't make its scratch file (`failed=brief`);
# koto-open.sh's own codes otherwise (2 refused, 64 usage, 127 koto or jq
# missing). An import exits 0
# imported; 2 refused, by this script or by koto; 1 koto couldn't read or push
# the run or mark its source (koto's own exit 1), the shipped template didn't
# compile (`failed=template_compile`), this host's runs couldn't be listed
# (`failed=live_sessions`), or the import stopped after koto imported the copy
# (`outcome=incomplete`: the imported run's log couldn't be read,
# `failed=directed_read`; record/host wasn't written, `failed=host_facts`; or
# a takeover write failed, `failed=takeover_record`).
set -uo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
FLEET_ID_SH="$HERE/../../../scripts/fleet-id.sh"
HELD_SETTING_SH="$HERE/../../../scripts/held-setting.sh"
KOTO_OPEN="$HERE/../../../scripts/koto-open.sh"
WORDING="$HERE/coordinate-open.wording.tsv"
KOTO="${KOTO_BIN:-koto}"
# shellcheck source=../../../scripts/lib/dispatch-link.sh
. "$HERE/../../../scripts/lib/dispatch-link.sh" || exit 64

usage() { echo "coordinate-open: $1" >&2; exit 64; }

PLUGIN_ROOT=
ARGS_FILE=
DISPATCHER=
HAVE_DISPATCHER=0
BRIEF=
HAVE_BRIEF=0
while [ $# -gt 0 ]; do
    case "$1" in
        --plugin-root) [ $# -ge 2 ] || usage "--plugin-root needs a path"; PLUGIN_ROOT=$2; shift 2 ;;
        --dispatched-by) [ $# -ge 2 ] || usage "--dispatched-by needs the dispatcher's session name"
                         HAVE_DISPATCHER=$((HAVE_DISPATCHER + 1)); DISPATCHER=$2; shift 2 ;;
        --brief) [ $# -ge 2 ] || usage "--brief needs the brief's absolute path"
                 HAVE_BRIEF=$((HAVE_BRIEF + 1)); BRIEF=$2; shift 2 ;;
        --*) usage "unknown option $1" ;;
        *) [ -z "$ARGS_FILE" ] || usage "expected one <args-file>"; ARGS_FILE=$1; shift ;;
    esac
done
[ -n "$ARGS_FILE" ] || usage "expected a readable <args-file>"
# The opener removes its args file once it has read it, so running the same
# command again finds none: say so, and how to start again.
[ -e "$ARGS_FILE" ] || [ -L "$ARGS_FILE" ] \
    || usage "no args file at $ARGS_FILE: the opener consumes its args file on every run, so to start again allocate a new directory with koto-open.sh --alloc-dir and write the tokens to args.json there"
[ -r "$ARGS_FILE" ] || usage "expected a readable <args-file>"
[ "$HAVE_DISPATCHER" -le 1 ] || usage "--dispatched-by given more than once"
[ "$HAVE_BRIEF" -le 1 ] || usage "--brief given more than once"
[ "$HAVE_DISPATCHER" -eq 0 ] || dl_valid_dispatcher "$DISPATCHER" \
    || usage "--dispatched-by must name a koto session: ^[A-Za-z0-9][A-Za-z0-9._-]*\$, at most 200 bytes, got [$DISPATCHER]"
# not_self <run>: refuse, before the run is touched, a dispatcher that names it.
not_self() {
    [ "$HAVE_DISPATCHER" -eq 0 ] || [ "$DISPATCHER" != "$1" ] \
        || usage "--dispatched-by names $1 itself; a run is not its own dispatcher"
}
# The route and the join. A run holds at most one dispatched-by link, its
# route: the session a question it passes up goes to (`koto session origin`,
# `shirabe question raise` with no --to, and koto's readdress all read it).
# The run it continues or carried, a run of its own scope, is never its
# route; that run is joined to it another way (join_pred), so koto keeps
# the run while the earlier one's hierarchy is alive.
#
# own_run <name>: whether <name> is a run of this scope,
# coordinate-<slug>-<stamp>.
own_run() { [[ $1 =~ ^coordinate-${SLUG}-[0-9]{8}T[0-9]{6}Z$ ]]; }
# route_of <run>: the route <run> holds, "" for none: its first dispatched-by
# link naming no run of this scope. A run with none is read through the run
# before it (a run opened before routes were kept apart held its
# predecessor as a dispatched-by link, so that link is followed first, then
# coord/predecessor, then koto's continues relation (pred_of)), at most 32
# runs back. The cap only bounds a cycle in a damaged record; a walk that
# reaches it finds no route, and the run passes up to the owner.
route_of() {
    local run=$1 hops=0 n next names
    while [ -n "$run" ] && [ "$hops" -lt 32 ]; do
        names=$("$KOTO" context list "$run" --prefix koto/links/dispatched-by/ < /dev/null 2> /dev/null \
            | jq -r '.[]? | strings | ltrimstr("koto/links/dispatched-by/")' 2> /dev/null)
        next=
        for n in $names; do
            if own_run "$n"; then [ -n "$next" ] || next=$n
            else printf '%s\n' "$n"; return 0
            fi
        done
        [ -n "$next" ] || next=$("$KOTO" context get "$run" coord/predecessor < /dev/null 2> /dev/null)
        [ -n "$next" ] || next=$(pred_of "$run")
        own_run "$next" || return 0
        run=$next hops=$((hops + 1))
    done
}
# join_pred <run> <predecessor>: join <run> to the run it continues or
# carried. chain/parent is koto's hierarchy join, so koto keeps <run> while
# the predecessor's hierarchy is alive; coord/predecessor names the same run
# for this skill's readers (state-read.sh --predecessors, coord-log.sh
# chain-start, state-open.sh's successor settle). Both are written whole,
# with no newline, chain/parent first: retention matters more than the
# readers' key, and the opener's engine test arms its failure shim on the
# second write. A write that fails is said on stderr and the run stands,
# outside the predecessor's hierarchy. Every caller then runs link_route.
join_pred() {
    local k
    for k in chain/parent coord/predecessor; do
        printf '%s' "$2" | "$KOTO" context add "$1" "$k" > /dev/null 2>&1 \
            || printf '%s' "$2" | "$KOTO" context add "$1" "$k" > /dev/null 2>&1 \
            || echo "coordinate-open: $1's $k naming $2 wasn't written (two attempts); $1 is open but outside $2's hierarchy, so koto may reclaim it on its own schedule" >&2
    done
}
# carry_point: a carry's forward pointer. coord/carried-by in the run carried
# ($CARRY_FROM) names the new run ($SESSION), written whole with no newline.
# A worker the carried run dispatched still names it as its dispatcher, and
# chain/parent is written only in the new run, so without this key `shirabe
# question raise` from that worker finds a cancelled dispatcher with no
# successor and steps past it to its dispatcher. The raise reads the key only
# for a cancelled dispatcher. Written after the copy is checked and before
# cancel_others, so the pointer is in place when the run is cancelled. A
# cancel_others that fails before the source's own cancel landed takes it
# back (carry_unpoint), so a failed carry leaves the source as it was; once
# the source is cancelled the pointer stays, since the new run then holds
# its record (carry_keep). A key already there from an earlier carry of
# the same run is replaced. A write that fails is said on stderr and the
# carry stands: those workers' questions go to the carried run's dispatcher.
CARRY_POINTED=
carry_point() {
    printf '%s' "$SESSION" | "$KOTO" context add "$CARRY_FROM" coord/carried-by > /dev/null 2>&1 \
        || printf '%s' "$SESSION" | "$KOTO" context add "$CARRY_FROM" coord/carried-by > /dev/null 2>&1 \
        || { echo "coordinate-open: $CARRY_FROM's coord/carried-by naming $SESSION wasn't written (two attempts); a question from a worker $CARRY_FROM dispatched goes to $CARRY_FROM's dispatcher, not to $SESSION" >&2; return 0; }
    CARRY_POINTED=1
}
# carry_keep: the carried run is cancelled (or was never live here), so the
# new run is the one holding its record and the pointer stays, whatever
# cancel_others meets after it. carry_unpoint: take back carry_point's key
# when cancel_others fails before the carried run's own cancel landed (the
# list failed, or a cancel failed first or was its own). A removal that
# fails is said, naming the command; the key is read only once its run is
# cancelled.
carry_keep() { CARRY_POINTED=; }
carry_unpoint() {
    [ -n "$CARRY_POINTED" ] || return 0
    "$KOTO" context remove "$CARRY_FROM" coord/carried-by < /dev/null > /dev/null 2>&1 \
        || echo "coordinate-open: $CARRY_FROM's coord/carried-by still names $SESSION, though the carry failed; remove it with koto context remove $CARRY_FROM coord/carried-by" >&2
    CARRY_POINTED=
}
# link_route <run> [<predecessor>]: write the run's route. A --dispatched-by
# naming a session outside this scope is the route; one naming a run of
# this scope (a successor's brief names the run it continues) isn't, and
# stands for the predecessor when none is given. With no route of its own
# the run takes its predecessor's (route_of), so a takeover of a takeover
# still passes up to the session that dispatched the first run; with neither,
# it holds none, and a question passes up to the owner. A run already routed
# elsewhere (a resume named by another dispatcher) keeps its route, since a
# link is never rewritten, and the start says so. A failed link has printed
# its warning and recorded it; the run stands.
link_route() {
    local run=$1 pred=${2:-} to= held n
    if [ "$HAVE_DISPATCHER" -eq 1 ] && ! own_run "$DISPATCHER"; then
        to=$DISPATCHER
    else
        # A --dispatched-by naming a run of this scope stands for the predecessor.
        if [ -z "$pred" ] && [ "$HAVE_DISPATCHER" -eq 1 ]; then pred=$DISPATCHER; fi
        if [ -n "$pred" ]; then to=$(route_of "$pred"); fi
    fi
    [ -n "$to" ] || return 0
    held=$("$KOTO" context list "$run" --prefix koto/links/dispatched-by/ < /dev/null 2> /dev/null \
        | jq -r '.[]? | strings | ltrimstr("koto/links/dispatched-by/")' 2> /dev/null)
    for n in $held; do
        own_run "$n" && continue
        [ "$n" = "$to" ] && return 0
        echo "coordinate-open: $run passes questions up to $n, the route it was opened with; $to isn't linked, since a run holds one route" >&2
        return 0
    done
    dl_link "$KOTO" "$run" "$to" || true
}
# carry_questions <run> <predecessor>: a takeover's questions. Each open
# question waiting on the predecessor is carried to the new run with one koto
# `carried` event:
#
#   koto decisions carry --in <raiser> --to session:<run>
#       --reason "the run <pred> was replaced by <run>" --by=session -- <raiser> <id>
#
# Waiting on the predecessor means either of two addressees:
#
#   - session:<pred>, a question passed up to the run, read with `koto
#     decisions open --at <pred>`;
#   - anchor:<an anchor holding pred> (pred's koto/links/held-by/<anchor>
#     links), a worker's question to its manager: a worker the run
#     dispatched sits under that anchor and addresses it. These are read at
#     the new run, `koto decisions open --at <run>`, which lists one only once
#     koto reads the anchor as taken over by the new run (every live run it
#     held handed to <run>, or the anchor closed; koto after 0.54.1). So a
#     question is never carried away from an anchor still holding a live run
#     of its own, and an older koto, which lists none, carries none.
#
# koto's read at the new run already lists both beside it; the carry is what
# lets the new run act on one. koto lets a run answer or pass up a question
# addressed to a run it continues, but not yet one addressed to the anchor
# its predecessor sat under, while a carry written in the raiser's session
# counts. The carried question waits on the new run, keeps its raiser and its
# raise time (its age), and is never raised a second time. The event is
# recorded in the raiser's own session, since koto judges a carry's writer on
# read and counts only the raiser, a session continuing it, or one on its
# dispatcher chain: the new run continues the predecessor, not the raiser,
# and the predecessor is fenced. A write koto stores without counting
# (`counts` false) moved nothing and is a failure too. A question already
# waiting on the new run (a re-run after a crash) isn't listed again. A
# question the predecessor raised waits on its own holder (the person or the
# run's route), not on the predecessor, so it isn't carried: the new run
# continues its raiser and acts on its answer as the predecessor would have,
# and koto's combined read names the new run as its raiser now
# (`raised_by_now`). Runs after link_route, since koto refuses a destination
# outside the raiser's fleet tree and the route is what places the new run in
# it. Prints questions_carried=<n>, and questions_left=<ids> (comma-separated)
# when any question couldn't be carried, each with koto's reason on stderr. A
# carry that fails never fails the start: the fence is taken and the new run
# holds the record, so the question stays where it was, waiting on the
# predecessor or its anchor, and the same carry can be written by hand. A read
# of the predecessor's questions that fails says so on stderr and carries
# nothing; a read of its anchor, or of the anchor's questions at the new run,
# that fails says so and carries only the run's. A koto of 0.54.1 or older
# can't list the anchor's questions at the new run at all: the opener says so
# on stderr and prints `unknown` among questions_left, since what waits on the
# anchor wasn't read and stays there.
koto_lists_anchor() {
    "$KOTO" version < /dev/null 2> /dev/null | head -n 1 \
        | awk '{ split($2, v, "."); exit !(v[1] > 0 || v[2] > 54 || (v[2] == 54 && v[3] > 1)) }'
}
carry_questions() {
    local run=$1 pred=$2 out list q id did raiser n=0 left="" why anchor at_run
    if ! list=$("$KOTO" decisions open --at "$pred" < /dev/null 2> "$T_ERR") \
        || ! jq -e '.questions | arrays' <<< "$list" > /dev/null 2>&1; then
        why=$(printf '%s\n' "$list" | cat - "$T_ERR" | tr -s '\t\n' '  ')
        echo "coordinate-open: the questions waiting on $pred couldn't be read, so none was carried to $run: ${why:0:400}" >&2
        printf 'questions_carried=0\n'
        return 0
    fi
    list=$(jq -c --arg p "$pred" '.questions[] | select(.addressee.kind == "session" and .addressee.name == $p)' <<< "$list")
    # The anchors that held the predecessor (its koto/links/held-by/<anchor>
    # links, read directly: `koto session origin` names no anchor for a run
    # with a dispatched-by link, which every lane manager has), and what
    # waits on them that koto lists at the new run.
    if ! anchor=$("$KOTO" context list "$pred" --prefix koto/links/held-by/ < /dev/null 2> "$T_ERR" \
            | jq -r '.[]? | strings | ltrimstr("koto/links/held-by/")' 2> /dev/null); then
        echo "coordinate-open: the anchor holding $pred couldn't be read, so no question waiting on it was carried to $run: $(tr -s '\t\n' '  ' < "$T_ERR" | head -c 400)" >&2
        anchor=
    fi
    anchor=$(printf '%s\n' "$anchor" | grep -vxF -- "$pred" | grep -v '^$')
    if [ -n "$anchor" ] && ! koto_lists_anchor; then
        echo "coordinate-open: the questions waiting on $(printf '%s' "$anchor" | tr '\n' ' ')(the anchor that held $pred) were not moved to $run: koto lists them at a new run only from 0.54.2, and this koto is $("$KOTO" version 2> /dev/null | head -n 1 | cut -c1-80); they stay where they were" >&2
        left=unknown
    elif [ -n "$anchor" ]; then
        if at_run=$("$KOTO" decisions open --at "$run" < /dev/null 2> "$T_ERR") \
            && jq -e '.questions | arrays' <<< "$at_run" > /dev/null 2>&1; then
            at_run=$(jq -c --arg a "$anchor" '($a | split("\n")) as $as | .questions[] | select(.addressee.kind == "anchor" and (.addressee.name as $n | $as | index($n)))' <<< "$at_run")
            list=$(printf '%s\n%s\n' "$list" "$at_run" | jq -c -s 'map(select(type == "object")) | unique_by(.identity) | .[]')
        else
            why=$(printf '%s\n' "$at_run" | cat - "$T_ERR" | tr -s '\t\n' '  ')
            echo "coordinate-open: the questions waiting on $(printf '%s' "$anchor" | tr '\n' ' ')(the anchor that held $pred) couldn't be read at $run, so none of them was carried: ${why:0:400}" >&2
        fi
    fi
    while IFS= read -r q; do
        [ -n "$q" ] || continue
        id=$(jq -r .identity <<< "$q") did=$(jq -r .id <<< "$q") raiser=$(jq -r .session <<< "$q")
        if out=$("$KOTO" decisions carry --in "$raiser" --to "session:$run" --reason "the run $pred was replaced by $run" \
                --by=session -- "$raiser" "$did" < /dev/null 2> "$T_ERR") \
            && jq -e '.counts == true' <<< "$out" > /dev/null 2>&1; then
            n=$((n + 1))
            continue
        fi
        if jq -e '.counts == false' <<< "$out" > /dev/null 2>&1; then
            why="the carry was stored in $raiser without being counted ($(jq -r '.anomaly.reason // "no reason given"' <<< "$out"))"
        else
            why=$( { jq -r '[.code // .error.code // empty, (.error | strings) // .error.message // empty] | map(select(. != "")) | join(": ")' <<< "$out" 2> /dev/null; cat "$T_ERR"; } | tr -s '\t\n' '  ')
            why=${why% }
            why="koto refused it: ${why:0:400}"
        fi
        echo "coordinate-open: the question $id, raised by $raiser, still waits on $(jq -r '"\(.addressee.kind):\(.addressee.name)"' <<< "$q"), not on $run: $why; carry it by hand with koto decisions carry --in $raiser --to session:$run --reason \"the run $pred was replaced by $run\" --by=session -- $raiser $did" >&2
        left="$left${left:+,}$id"
    done <<< "$list"
    printf 'questions_carried=%s\n' "$n"
    [ -z "$left" ] || printf 'questions_left=%s\n' "$left"
}
# rules_record <run>: the Run rules digests of the files this session loaded
# as rules, written into <run>, which holds a record. rule-files.sh names a
# file it leaves out on stderr; a failure prints warning=rules-unrecorded, the
# reason on stderr, and the start goes on.
rules_record() {
    local d
    d=$(mktemp -d "${TMPDIR:-/tmp}/coordinate-open-rules.XXXXXX") || {
        echo "warning=rules-unrecorded"
        guide rules-unrecorded
        echo "coordinate-open: $1's rules digests weren't written: no scratch directory; the next start writes them" >&2
        return 0
    }
    if ! bash "$HERE/rule-files.sh" --plugin-root "$PLUGIN_ROOT" < /dev/null > "$d/files"; then
        echo "warning=rules-unrecorded"
        guide rules-unrecorded
        echo "coordinate-open: $1's rules digests weren't written: the rule files couldn't be listed; the next start writes them" >&2
    elif ! bash "$HERE/state-stored-set.sh" --session "$1" --rule-files "$d/files" --by "$1" < /dev/null > /dev/null 2> "$d/err"; then
        echo "warning=rules-unrecorded"
        guide rules-unrecorded
        echo "coordinate-open: $1's rules digests weren't written: $(tr -s '\t\n' '  ' < "$d/err" | head -c 400); the next start writes them" >&2
    fi
    rm -rf "$d"
}
[ -n "$PLUGIN_ROOT" ] || PLUGIN_ROOT=$(cd "$HERE/../../.." && pwd)
command -v jq >/dev/null 2>&1 || { echo "failed=jq_missing"; exit 127; }

# Tokens before `--` are settings, each one variable pair (so a repeated flag
# reaches koto as a duplicate it refuses); tokens after it are decisions.
MAP='
if (type != "array") or (map(type == "string") | all | not) then error("not a JSON array of strings") else . end
| (index("--") // length) as $cut
| .[:$cut] as $s
| reduce range(0; $s | length) as $i ({pairs: [], skip: false, positional: [], bad: null, import: {}, continues: [], role: {}, leg: []};
    if .skip then .skip = false
    elif $s[$i] == "--koto-leg" then
      if $i + 1 >= ($s | length) then .bad = "--koto-leg needs a value"
      else .skip = true | .leg += [$s[$i + 1]] end
    elif ($s[$i] | startswith("--koto-leg=")) then .leg += [$s[$i] | ltrimstr("--koto-leg=")]
    elif $s[$i] == "--continues" then
      if $i + 1 >= ($s | length) then .bad = "--continues needs a value"
      else .skip = true | .continues += [$s[$i + 1]] end
    elif ($s[$i] | IN("--role", "--role-change-by", "--role-change-source")) then
      if $i + 1 >= ($s | length) then .bad = "\($s[$i]) needs a value"
      else .skip = true | .role[$s[$i] | ltrimstr("--")] += [$s[$i + 1]] end
    elif ($s[$i] | IN("--import", "--from")) then
      if $i + 1 >= ($s | length) then .bad = "\($s[$i]) needs a value"
      else .skip = true | .import[$s[$i] | ltrimstr("--")] += [$s[$i + 1]] end
    elif $s[$i] == "--trust-template" then .import.trust += [true]
    elif ($s[$i] | IN("--discipline", "--host", "--cap", "--parked-bound", "--rotation-days", "--reports-to")) then
      if $i + 1 >= ($s | length) then .bad = "\($s[$i]) needs a value"
      else .skip = true
        | .pairs += [[({"--discipline": "DISCIPLINE", "--host": "HOST_REPO", "--cap": "CAP",
                        "--parked-bound": "PARKED_BOUND", "--rotation-days": "ROTATION_DAYS", "--reports-to": "REPORTS_TO"})[$s[$i]], $s[$i + 1]]]
      end
    elif ($s[$i] | startswith("--")) then .bad = "unknown option \($s[$i])"
    else .positional += [$s[$i]] end)
'
MAPPED=$(jq -c "$MAP" < "$ARGS_FILE") || usage "the args file is not a JSON array of strings"
rm -f -- "$ARGS_FILE"
BAD=$(printf '%s' "$MAPPED" | jq -r '.bad // empty')
[ -z "$BAD" ] || usage "$BAD"

# The caller's leg (shirabe#2681): --koto-leg=<request>:coordinate, at most
# once. /coordinate answers only the `coordinate` leg, which
# entry-points.tsv declares for it; any other name is refused here, before
# any koto call, so nothing is bound. The leg binds with koto's
# --attach-live --koto-leg: at the fresh open, once a takeover has landed
# (koto refuses --koto-leg beside --supersede), and on a resume.
RE_COORD_LEG='^[a-z0-9_][a-z0-9_-]{0,63}:coordinate$'
LEG=""
case "$(printf '%s' "$MAPPED" | jq -r '.leg | length')" in
    0) ;;
    1) LEG=$(printf '%s' "$MAPPED" | jq -r '.leg[0]')
       [[ $LEG =~ $RE_COORD_LEG ]] ||
           usage "--koto-leg must be <request>:coordinate, the one leg /coordinate answers; got '$LEG'" ;;
    *) usage "--koto-leg given more than once" ;;
esac

# wording <code> <fields>: the wording row <code> with each {field} filled from
# the JSON object <fields> in one pass, so a value is never read as a field.
wording() {
    local t
    t=$(awk -F'\t' -v c="$1" '$1 == c { print $2; exit }' "$WORDING")
    jq -rn --arg t "$t" --argjson f "$2" '$t | gsub("\\{(?<k>[a-z_]+)\\}"; ($f[.k] // "{\(.k)}"))'
}
# guide <family> [<run>] [<label>]: the family's guidance block, every
# guide.<family> row of the wording table in order, on stderr, each line
# `coordinate-open guide: <text>`, and at most once a start. A caller prints
# it when the opener reaches the output line keyed to the family, and before
# any final refusal line, so a reader of the last `coordinate-open:` line
# still finds the refusal. The rows are static text: {session} is filled
# only with <run> when it matches a coordinator run's name, and {label} only
# with <label> when it matches a brief label; anything else reads <session>
# or <label>. No command's output and no record's text reaches a block.
GUIDED=" "
guide() {
    local run=${2:-} label=${3:-}
    case "$GUIDED" in *" $1 "*) return 0 ;; esac
    GUIDED="$GUIDED$1 "
    [[ $run =~ ^coordinate-[a-z0-9-]+-[0-9]{8}T[0-9]{6}Z$ ]] || run="<session>"
    [[ $label =~ ^[a-z0-9][a-z0-9-]{0,63}$ ]] || label="<label>"
    awk -F'\t' -v c="guide.$1" '$1 == c { print $2 }' "$WORDING" \
        | jq -R -r --arg s "$run" --arg l "$label" \
            '"coordinate-open guide: " + gsub("\\{(?<k>[a-z_]+)\\}"; ({session: $s, label: $l}[.k] // "{\(.k)}"))' >&2
}

# The brief (docs/designs/DESIGN-coordinate-entry-budget.md, "Brief
# recording"): --brief <path> names the file a dispatched start's brief is,
# and the opener records it in record/host itself, as briefs:<label> with
# briefs-digest:<label> beside it, once the run holds a record. The path comes
# from a dispatcher's prompt, so it is checked here, before anything opens,
# and a path that fails is refused=brief (exit 2), the reason in fixed words:
# an absolute path of at most 4096 bytes with no control character, each link
# resolved (16 at most, each target checked the same way) and the directory
# resolved with cd -P, the result the same file the path names, a regular
# readable file, named <label>.md with a label of a-z, 0-9 and -, at most 64
# characters. The file is opened once and read from that one handle, at most
# BRIEF_CAP bytes (a larger one is refused), and its sha256 is the digest
# recorded, so the intake (state-stored-set.sh --intake) refuses a file
# swapped after the check. Its contents are never printed, no command is
# built from the path, and the path itself is never printed: the recorded one
# goes only to state-stored-set.sh, as an argument, or, on a fresh start, into
# coord/start_brief.json through a file jq writes. A scratch file the read
# can't make is an environment failure, failed=brief (exit 1), as the
# opener's other scratch failures are.
# BRIEF_CAP is the intake's read cap too: state-stored-set.sh --intake refuses
# a brief over 262144 bytes as a literal. Change the two together.
BRIEF_CAP=262144
BRIEF_LABEL= BRIEF_REAL= BRIEF_DIGEST=
brief_refuse() {
    guide brief
    echo "refused=brief"
    echo "coordinate-open: --brief $1; nothing was opened" >&2
    exit 2
}
# brief_plain <path>: non-empty, at most 4096 bytes (counted as bytes, not
# as the locale's characters), no control character.
brief_plain() {
    [ -n "$1" ] && [ "$(printf '%s' "$1" | LC_ALL=C wc -c | tr -d ' ')" -le 4096 ] \
        && [ "$(printf '%s' "$1" | LC_ALL=C tr -d '[:cntrl:]')" = "$1" ]
}
brief_check() {
    local p=$BRIEF t n=0 d b copy sum size
    case "$p" in /*) ;; *) brief_refuse "takes the brief's absolute path" ;; esac
    brief_plain "$p" || brief_refuse "takes a path of at most 4096 bytes with no control character"
    while [ -L "$p" ]; do
        n=$((n + 1))
        [ "$n" -le 16 ] || brief_refuse "names a link that doesn't resolve within 16 links"
        t=$(readlink -- "$p") || brief_refuse "names a link that can't be read"
        brief_plain "$t" || brief_refuse "names a link whose target holds a control character"
        case "$t" in /*) p=$t ;; *) p=$(dirname -- "$p")/$t ;; esac
    done
    d=$(CDPATH='' cd -P -- "$(dirname -- "$p")" 2> /dev/null && pwd -P) || brief_refuse "names a directory that can't be read"
    b=$(basename -- "$p")
    p=$d/$b
    brief_plain "$p" || brief_refuse "resolves to a path that holds a control character"
    [ "$p" -ef "$BRIEF" ] || brief_refuse "doesn't resolve to the file it names"
    [ -f "$p" ] && [ -r "$p" ] || brief_refuse "doesn't name a regular, readable file"
    BRIEF_LABEL=${b%.md}
    [ "$BRIEF_LABEL.md" = "$b" ] && [[ $BRIEF_LABEL =~ ^[a-z0-9][a-z0-9-]{0,63}$ ]] \
        || brief_refuse "names a file whose name isn't a brief's: <label>.md, the label a-z, 0-9 and -, at most 64 characters"
    copy=$(mktemp "${TMPDIR:-/tmp}/coordinate-open-brief.XXXXXX") || {
        echo "failed=brief"
        echo "coordinate-open: --brief couldn't be checked: no scratch file could be made; nothing was opened" >&2
        exit 1
    }
    # One open handle: checked as a regular file through it, and read from it.
    { [ -f /dev/fd/8 ] && head -c "$((BRIEF_CAP + 1))" <&8 > "$copy"; } 8< "$p" 2> /dev/null \
        || { rm -f "$copy"; brief_refuse "couldn't be read as a regular file"; }
    size=$(wc -c < "$copy" | tr -d ' ')
    [ "$size" -gt 0 ] || { rm -f "$copy"; brief_refuse "names an empty file"; }
    [ "$size" -le "$BRIEF_CAP" ] || { rm -f "$copy"; brief_refuse "names a file larger than $BRIEF_CAP bytes"; }
    if command -v sha256sum > /dev/null 2>&1; then sum=$(sha256sum < "$copy"); else sum=$(shasum -a 256 < "$copy"); fi
    rm -f "$copy"
    sum=${sum%% *}
    [[ $sum =~ ^[0-9a-f]{64}$ ]] || brief_refuse "couldn't be read"
    BRIEF_REAL=$p BRIEF_DIGEST=sha256:$sum
}
[ "$HAVE_BRIEF" -eq 0 ] || brief_check
# brief_record <run>: the brief's host row, written into <run>, which holds a
# record. A write that fails prints warning=brief-unrecorded, and the start
# goes on; the reconcile reports brief-unrecorded while no brief is recorded.
brief_record() {
    local rc
    [ "$HAVE_BRIEF" -eq 1 ] || return 0
    # stderr is dropped, where rules_record passes the writer's reason on: a
    # refusal or a failed write could quote the value, and the brief's path
    # is never printed. The exit code is all the warning names.
    bash "$HERE/state-stored-set.sh" --session "$1" --host "briefs:$BRIEF_LABEL" "$BRIEF_REAL" \
        --host "briefs-digest:$BRIEF_LABEL" "$BRIEF_DIGEST" < /dev/null > /dev/null 2> /dev/null
    rc=$?
    [ "$rc" -eq 0 ] && return 0
    echo "warning=brief-unrecorded"
    guide brief-unrecorded "$1" "$BRIEF_LABEL"
    echo "coordinate-open: $1's brief wasn't recorded (state-stored-set.sh --host exited $rc); the start goes on" >&2
}
# brief_store <run>: a start that leaves the run holding no record yet (a
# fresh run, whose record_open seeds it) can't write the row, so the checked
# brief, {label, path, digest}, goes into the run's own session as
# coord/start_brief.json, written from a file, and state-open.sh passes the
# three straight to the same state-stored-set.sh --host write after the seed.
# A store that fails prints warning=brief-unrecorded, and the start goes on.
brief_store() {
    local d rc=0
    [ "$HAVE_BRIEF" -eq 1 ] || return 0
    d=$(mktemp -d "${TMPDIR:-/tmp}/coordinate-open-brief.XXXXXX") || rc=1
    [ -n "$d" ] || rc=1
    if [ "$rc" -eq 0 ]; then
        jq -nc --arg l "$BRIEF_LABEL" --arg p "$BRIEF_REAL" --arg g "$BRIEF_DIGEST" \
            '{label: $l, path: $p, digest: $g}' > "$d/brief.json" \
            && "$KOTO" context add "$1" coord/start_brief.json --from-file "$d/brief.json" < /dev/null > /dev/null 2> /dev/null \
            || rc=1
        rm -rf "$d"
    fi
    [ "$rc" -eq 0 ] && return 0
    echo "warning=brief-unrecorded"
    guide brief-unrecorded "$1" "$BRIEF_LABEL"
    echo "coordinate-open: $1's brief wasn't stored for record_open to record; the start goes on" >&2
}
# fleet_ensure <run> [<predecessor>]: the run's fleet id, the key its pull
# requests are recorded under (scripts/fleet-id.sh). A run that has one keeps
# it. A successor takes its predecessor's, with coord/held.json, the pull
# requests the predecessor held its units through, so it still knows them as
# its own; any other run is its fleet's root and gets a new one. Both are
# local. A step that fails is said and the start goes on: held-open.sh then
# stops the take with the command to run. With held pull requests off it does
# nothing, so a start writes what it always did; a run whose setting is
# turned on later gets its id at its next start.
fleet_ensure() {
    local id= rc=0 f=
    [ "$(bash "$HELD_SETTING_SH" < /dev/null 2> /dev/null)" = held=on ] || return 0
    if [ -n "${2-}" ] && ! bash "$FLEET_ID_SH" get "$1" < /dev/null > /dev/null 2>&1; then
        id=$(bash "$FLEET_ID_SH" get "$2" < /dev/null 2> /dev/null) || rc=$?
        id=${id#fleet_id=}
        case "$rc" in
            0) ;;
            3) id= ;;
            *) echo "coordinate-open: $2's fleet id couldn't be read, so $1 has none yet; run scripts/fleet-id.sh get $2, then scripts/fleet-id.sh ensure $1 <that id>" >&2
               return 0 ;;
        esac
    fi
    bash "$FLEET_ID_SH" ensure "$1" ${id:+"$id"} < /dev/null > /dev/null 2>&1 \
        || echo "coordinate-open: could not record a fleet id in $1; run scripts/fleet-id.sh ensure $1${id:+ $id}" >&2
    [ -n "${2-}" ] || return 0
    "$KOTO" context exists "$2" coord/held.json < /dev/null > /dev/null 2>&1 || return 0
    "$KOTO" context exists "$1" coord/held.json < /dev/null > /dev/null 2>&1 && return 0
    f=$(mktemp "${TMPDIR:-/tmp}/coordinate-open-held.XXXXXX") && "$KOTO" context get "$2" coord/held.json < /dev/null > "$f" 2> /dev/null \
        && "$KOTO" context add "$1" coord/held.json --from-file "$f" < /dev/null > /dev/null 2>&1 \
        || echo "coordinate-open: $1 doesn't hold $2's coord/held.json, the pull requests its units are held through; a hand-back from $1 leaves them open" >&2
    [ -z "$f" ] || rm -f "$f"
}
# The run's role (docs/designs/DESIGN-coordinator-named-roles.md, Decision 1;
# PRD R5): --role, and a change from above, --role-change-by and
# --role-change-source, read beside --continues and outside the variable
# pairs, so no koto variable carries them and an import's "no other setting"
# rule doesn't count them. Each is checked here, before any koto call: a flag
# given twice, a change flag without the other or without --role, a source
# other than dispatcher or person, and a --role-change-by that is empty,
# longer than 80 characters (the set-once writer's --by limit) or holds a
# control character or backtick, are usage; a role other than manager or
# director is refused=invalid_role, its value echoed with backticks and
# control characters removed and cut to 32 characters. Nothing opens.
RCHECK=$(printf '%s' "$MAPPED" | jq -c '
    .role as $r
    | def one($k): ($r[$k] // []) as $v | if ($v | length) > 1 then "--\($k) goes once" else null end;
      def bad_text: test("[[:cntrl:]`]");
    {bad: (one("role") // one("role-change-by") // one("role-change-source")
        // (if (($r["role-change-by"] // []) | length) != (($r["role-change-source"] // []) | length)
            then "--role-change-by and --role-change-source go together" else null end)
        // (if ($r["role-change-by"] // []) != [] and ($r.role // []) == []
            then "--role-change-by and --role-change-source go only with --role" else null end)
        // (if ($r["role-change-source"] // []) != [] and (($r["role-change-source"][0]) | IN("dispatcher", "person") | not)
            then "--role-change-source takes dispatcher or person" else null end)
        // (($r["role-change-by"] // [])[0] as $b
            | if $b == null then null
              elif ($b | length) == 0 or ($b | length) > 80 or ($b | bad_text)
              then "--role-change-by takes one name of 1 to 80 characters, with no control character or backtick"
              else null end)),
     given: (($r.role // []) != []),
     role: (($r.role // [])[0] // ""),
     shown: (($r.role // [])[0] // "" | gsub("[[:cntrl:]`]"; "") | .[0:32]),
     by: (($r["role-change-by"] // [])[0] // ""),
     source: (($r["role-change-source"] // [])[0] // "")}') || usage "the role flags couldn't be read"
BAD=$(jq -r '.bad // empty' <<< "$RCHECK")
[ -z "$BAD" ] || usage "$BAD"
ROLE= CHANGE_BY= CHANGE_SOURCE=
if [ "$(jq -r '.given' <<< "$RCHECK")" = true ]; then
    ROLE=$(jq -r '.role' <<< "$RCHECK")
    case "$ROLE" in
        manager|director) ;;
        *) echo "refused=invalid_role"
           echo "coordinate-open: $(wording invalid_role "$(jq -c '{value: .shown}' <<< "$RCHECK")")" >&2
           exit 2 ;;
    esac
    CHANGE_BY=$(jq -r '.by' <<< "$RCHECK")
    CHANGE_SOURCE=$(jq -r '.source' <<< "$RCHECK")
fi

# An import (PRD R14): --import <session> --from <workspace path>, and
# --trust-template only when the operator passes it. It resumes an existing run,
# so it takes no setting.
IMPORT= FROM= TRUST=
if [ "$(printf '%s' "$MAPPED" | jq '.import | length')" -gt 0 ]; then
    [ "$(printf '%s' "$MAPPED" | jq '[.import.import // [], .import.from // [], .import.trust // []] | map(length) | max')" -le 1 ] \
        || usage "--import, --from and --trust-template each go once"
    IMPORT=$(printf '%s' "$MAPPED" | jq -r '.import.import[0] // ""')
    FROM=$(printf '%s' "$MAPPED" | jq -r '.import.from[0] // ""')
    [ "$(printf '%s' "$MAPPED" | jq '.import.trust // [] | length')" -eq 0 ] || TRUST=1
    [ -n "$IMPORT" ] && [ -n "$FROM" ] || usage "--import <session> takes --from <workspace path>, and --from and --trust-template go only with --import"
    case "$FROM" in /*) ;; *) usage "--from takes the source workspace's absolute path" ;; esac
    # A discipline's import names the scope (--discipline, and --host, which a
    # discipline scope always takes); every other setting is the imported run's.
    [ "$(printf '%s' "$MAPPED" | jq '[.pairs[] | select(.[0] != "DISCIPLINE" and .[0] != "HOST_REPO")] | length')" -eq 0 ] \
        || usage "--import resumes the imported run with its own settings; give none with it but a discipline's --discipline and --host"
fi
# --continues <run>: the predecessor a takeover names, which must be the
# scope's newest member (checked once the scope is known). Without it the
# predecessor is the newest member of the scope's one unfinished run.
NAMED=
case "$(printf '%s' "$MAPPED" | jq '.continues | length')" in
    0) ;;
    1) [ -z "$IMPORT" ] || usage "--continues names a run to take over here; it doesn't go with --import"
       NAMED=$(printf '%s' "$MAPPED" | jq -r '.continues[0]') ;;
    *) usage "--continues goes once" ;;
esac

NPOS=$(printf '%s' "$MAPPED" | jq '.positional | length')
DISC=$(printf '%s' "$MAPPED" | jq -r '[.pairs[] | select(.[0] == "DISCIPLINE")] | length')
if [ "$DISC" -gt 0 ]; then
    [ "$NPOS" -eq 0 ] || usage "give a roadmap path or --discipline, not both"
    SCOPE=discipline
    NAME=$(printf '%s' "$MAPPED" | jq -r '[.pairs[] | select(.[0] == "DISCIPLINE")][0][1]')
    if [ "$(printf '%s' "$MAPPED" | jq '[.pairs[] | select(.[0] == "HOST_REPO")] | length')" -eq 0 ]; then
        echo "ask=host"
        guide ask-host
        echo "coordinate-open: a discipline's host repository is the human's decision; ask once, with a recommendation, then re-invoke with --host <owner/repo>" >&2
        exit 10
    fi
    HOST=$(printf '%s' "$MAPPED" | jq -r '[.pairs[] | select(.[0] == "HOST_REPO")][0][1]')
    EXTRA='[]'
else
    [ "$NPOS" -eq 1 ] || usage "expected one roadmap path, or --discipline <name>"
    SCOPE=roadmap
    ROADMAP=$(printf '%s' "$MAPPED" | jq -r '.positional[0]')
    NAME=$(basename -- "$ROADMAP" .md); NAME=${NAME#ROADMAP-}
    # The roadmap's record lives in the roadmap's own repository.
    HOST=$(bash "$HERE/../../execute/scripts/record-write-set.sh" --print 2>/dev/null) || HOST=
    [ -n "$HOST" ] || usage "could not read this repository's owner/repo from its origin remote"
    # The roadmap's form, from its schema in the working tree: milestone for
    # a milestone roadmap (roadmap/v2 or roadmap/v3), feature otherwise (and
    # when the file isn't here to read).
    # It picks guidance and the no-pull-request route only; roadmap-status.sh
    # reads the schema on the default branch for anything it writes.
    FORM=feature
    if [ -r "$ROADMAP" ] && bash "$HERE/milestone.sh" is-milestone "$ROADMAP" >/dev/null 2>&1; then FORM=milestone; fi
    EXTRA=$(jq -nc --arg r "$ROADMAP" --arg h "$HOST" --arg f "$FORM" '[["ROADMAP", $r], ["HOST_REPO", $h], ["ROADMAP_FORM", $f]]')
fi

# The scope slug, derived where every write script's live-session check
# derives it.
SLUG=$(bash "$HERE/coord-log.sh" slug --scope "$SCOPE" --name "$NAME") || usage "could not derive the scope slug"
SESSION="coordinate-$SLUG-$(date -u +%Y%m%dT%H%M%SZ)"
TEMPLATE="$PLUGIN_ROOT/skills/coordinate/koto-templates/coordinate.md"

refuse_import() { # refuse_import <code> <why>
    echo "refused=$1"; echo "coordinate-open: $2" >&2; exit 2
}

# rebind_root <run>: re-attach <run> with this plugin's root, for a run whose
# PLUGIN_ROOT is another plugin root and whose compiled template declares it
# rebindable (coord-log.sh plugin-root). koto checks the run's origin and its
# fixed variables and re-applies PLUGIN_ROOT, so its gates run this plugin's
# scripts from now on. Prints koto-open.sh's rebound= line (the variables koto
# changed, e.g. rebound={"PLUGIN_ROOT":"<this root>"}); returns non-zero, having
# printed koto's refusal on stderr, when koto refuses the attach.
rebind_root() {
    local d out rc
    d=$(bash "$KOTO_OPEN" --alloc-dir) || return 1
    jq -nc --arg r "$PLUGIN_ROOT" '[["PLUGIN_ROOT", $r]]' > "$d/rebind-vars.json" || { rm -rf "$d"; return 1; }
    out=$(bash "$KOTO_OPEN" "$1" "$TEMPLATE" "$d/rebind-vars.json" --attach-live --wording "$WORDING")
    rc=$?
    rm -rf "$d"
    [ $rc -eq 0 ] && [ "$(printf '%s\n' "$out" | sed -n 's/^opened=//p')" = attached ] || {
        echo "coordinate-open: $1 couldn't be re-attached with this plugin's root ($(printf '%s' "$out" | tr '\n' ' '))" >&2
        return 1
    }
    printf '%s\n' "$out" | grep '^rebound=' || true
}

# bind_leg <run>: bind <run> to the caller's leg ($LEG) with an attach, for a
# run this start didn't create with the leg: a takeover's new session (koto
# refuses --koto-leg beside --supersede) and a resumed run. Prints
# koto-open.sh's leg= line on success. A refused bind leaves the run as it
# is, unbound, and prints leg_refused=<koto's code> with koto's words on
# stderr: the takeover or resume itself stands. No leg, nothing to do.
bind_leg() {
    local d out rc code
    [ -n "$LEG" ] || return 0
    d=$(bash "$KOTO_OPEN" --alloc-dir) || { echo "leg_refused=alloc"; echo "coordinate-open: $1 wasn't bound to $LEG: no vars directory" >&2; return 0; }
    jq -nc --arg r "$PLUGIN_ROOT" '[["PLUGIN_ROOT", $r]]' > "$d/leg-vars.json" || { rm -rf "$d"; echo "leg_refused=alloc"; return 0; }
    out=$(bash "$KOTO_OPEN" "$1" "$TEMPLATE" "$d/leg-vars.json" --attach-live --koto-leg "$LEG" --wording "$WORDING")
    rc=$?
    rm -rf "$d"
    if [ $rc -eq 0 ]; then
        printf '%s\n' "$out" | grep '^leg=' || true
        return 0
    fi
    code=$(sed -n -e '/^refused=/{s///p;q;}' -e '/^failed=/{s///p;q;}' <<<"$out")
    echo "leg_refused=${code:-$rc}"
    echo "coordinate-open: $1 wasn't bound to $LEG ($(printf '%s' "$out" | tr '\n' ' '))" >&2
    return 0
}

# compat_line <run>: "<run's compat> <shipped compat> <template hash>" from the
# compat table (coord-log.sh compat), for a refusal to name both sides.
compat_line() { bash "$HERE/coord-log.sh" compat --session "$1" 2>/dev/null; }

# compat_guide <run>: the older-compat continuation. A run resumed under a
# compiled template that isn't the shipped one ($SHIPPED) may run text from
# before the rules SKILL.md held moved into the states. The run's own
# compiled copy says which: the template_path its log's workflow_initialized
# event records, read as coord-log.sh's run_copy reads it. When that copy's
# pick text (its directive and details together) holds none of the wording
# table's compat-guide.phrase rows, each a wording that a sentence this
# release moved into pick has had (rule-coverage row S68 pins the current one
# there), its directives don't hold the moved rules, and guide compat prints
# them once. A run compiled from this release's template or a later one holds
# one of them and gets no block, whatever else changed in its text. Rewording
# that sentence adds a row and keeps the old ones: dropping an old row sends
# the block to every run compiled while it was current. A copy that can't be
# read, a pick that doesn't read as text, or a table without a phrase prints
# nothing. A takeover or a carry opens the new
# run from the shipped template, so neither asks.
compat_guide() {
    local hash phrase runlog copy has
    hash=$(bash "$HERE/coord-log.sh" template-hash --session "$1" 2> /dev/null) || return 0
    [[ $hash =~ ^[0-9a-f]{64}$ ]] && [ "$hash" != "${SHIPPED:-}" ] || return 0
    phrase=$(awk -F'\t' '$1 == "compat-guide.phrase" && $2 != "" { print $2 }' "$WORDING")
    [ -n "$phrase" ] || return 0
    runlog="$("$KOTO" session dir "$1" < /dev/null 2> /dev/null)/koto-$1.state.jsonl"
    copy=$(jq -r 'select(.type == "workflow_initialized") | .payload.template_path // empty' "$runlog" 2> /dev/null | head -1)
    [ -n "$copy" ] && [ -r "$copy" ] || return 0
    has=$(jq -r --arg p "$phrase" '.states.pick
        | if type == "object" and ((.directive // "") | type == "string") and ((.details // "") | type == "string")
          then ((.directive // "") + "\n" + (.details // "")) as $t | any($p | split("\n")[]; . as $q | $t | contains($q))
          else "unread" end' "$copy" 2> /dev/null)
    [ "$has" = false ] || return 0
    guide compat "$1"
}

# The session store's koto features, read by feature before anything else
# (PRD R2): `context list --prefix` and `session import`. The help text is
# captured whole before it is matched: piped into `grep -q` under pipefail,
# koto could take SIGPIPE when grep stops at its match, and the probe would
# read a feature it has as missing (shirabe#855).
MISSING=
HELP=$("$KOTO" context list --help < /dev/null 2>/dev/null) || HELP=
case "$HELP" in *--prefix*) ;; *) MISSING="context list --prefix" ;; esac
"$KOTO" session import --help < /dev/null > /dev/null 2>&1 || MISSING="$MISSING${MISSING:+, }session import"
[ -z "$MISSING" ] || guide store-unsupported
[ -z "$MISSING" ] || refuse_import store-unsupported "this koto lacks $MISSING, which the coordinator's session store needs; install a koto that has it"

# The dispatcher is looked up before any run is opened, joined, resumed or
# linked (see the header). It follows the store check, so a koto without the
# store's features is refused for that first.
if [ "$HAVE_DISPATCHER" -eq 1 ]; then
    dl_look "$KOTO" "$DISPATCHER" || usage "$DL_SAID"
    [ -z "$DL_SAID" ] || echo "coordinate-open: $DL_SAID" >&2
fi

# The takeover. The caller is the Claude session running this opener
# (CLAUDE_CODE_SESSION_ID); its name, the messaging address workers report
# to, is the one its job state file gives it (dc_claude_name). A resumable run
# is the caller's own when its record/meta names the caller as its driver, or,
# with no driver recorded (a run no one has taken over), when its coordinator
# row names the caller. It is another session's when it names another driver,
# or no driver and another coordinator than the caller's name. A caller with
# no Claude session id can't tell itself from another session: a run a
# takeover has touched (a driver recorded, or the run continues a predecessor)
# refuses it `taken-over`, the safe side, and a run no takeover has touched
# resumes as it did before takeovers existed.
# shellcheck source=dispatch-common.sh
. "$HERE/dispatch-common.sh" || exit 64
CALLER=${CLAUDE_CODE_SESSION_ID:-}
[[ $CALLER =~ ^[0-9a-f][0-9a-f-]{7,63}$ ]] || CALLER=
CALLER_NAME=
[ -z "$CALLER" ] || CALLER_NAME=$(dc_claude_name "${DC_CLAUDE_HOME:-$HOME/.claude}" "$CALLER") || CALLER_NAME=
# The record is read through its readers, never key by key here: record/meta
# through state-read.sh --meta, the Run section through state-stored-set.sh
# --list (as dispatch-worker.sh reads the address).
# A failed read is never an empty one: meta_json, meta_field and run_address
# return 1 on a failed read, its reason in $T_ERR, and a takeover read that
# fails stops the start (read_failed, driver_unread), so a run whose driver
# couldn't be read is neither resumed as this session's own nor taken over as
# a run with no driver.
# meta_json <run>: the run's record/meta, {} when it holds none; returns 1
# when the read fails.
meta_json() {
    bash "$HERE/state-read.sh" --session "$1" --meta < /dev/null 2> "$T_ERR"
}
# meta_field <run> <field>: a string field of the run's record/meta, "" when
# absent; returns 1 when the read fails.
meta_field() {
    local m
    m=$(meta_json "$1") || return 1
    jq -r --arg f "$2" '.[$f] // "" | if type == "string" or type == "boolean" then tostring else "" end' <<< "$m" 2> /dev/null
}
# run_address <run>: the address in the run's coordinator row, "" when none or
# when the run has no record (state-stored-set.sh's exit 10); returns 65 when
# the schema refuses the record (state-stored-set.sh's exit 65), and 1 when
# the read fails.
run_address() {
    local l
    l=$(bash "$HERE/state-stored-set.sh" --session "$1" --list < /dev/null 2> "$T_ERR")
    case $? in 0|10) ;; 65) return 65 ;; *) return 1 ;; esac
    jq -r '[(.run // [])[] | select(.key == "coordinator") | .value][0] // ""' <<< "$l" 2> /dev/null
}
# read_failed <what couldn't be read> <file>: a read a takeover needs failed.
# The start stops, writing nothing, with what koto said (<file>, on one line
# and at most 400 bytes).
read_failed() {
    local why
    why=$(tr -s '\t\n' '  ' < "$2" 2> /dev/null)
    why=${why:0:400}
    echo "failed=takeover_read"
    echo "coordinate-open: $1${why:+ ($why)}; nothing was written" >&2
    exit 1
}
# driver_unread <run>: the run's driver or coordinator address couldn't be
# read. state-read.sh and state-stored-set.sh keep koto's stdout, where koto
# puts a refusal, to themselves, so koto is asked once more, for a listing of
# the run's record/meta, and its refusal is added to the reason.
driver_unread() {
    local out
    out=$("$KOTO" context list "$1" --prefix record/meta < /dev/null 2>&1) || printf '%s\n' "$out" >> "$T_ERR"
    read_failed "$1's driver (its record/meta or coordinator row) couldn't be read" "$T_ERR"
}
# address_unread <run> <run_address's return>: the run's coordinator row
# couldn't be read. A record the schema refuses isn't a failed read: a plugin
# that knows its rows reads it, so the start stops naming the refusal and the
# schema's reason; any other failure is driver_unread.
address_unread() {
    [ "$2" = 65 ] || driver_unread "$1"
    read_failed "the schema refused $1's record, so this plugin can't tell whose run it is (it holds a row this plugin doesn't know, as a newer plugin's record does); $1 is neither resumed nor taken over and its driver keeps it" "$T_ERR"
}
driven_by_another() {
    local d a
    [ -n "$CALLER" ] || return 1
    d=$(meta_field "$1" driver) || driver_unread "$1"
    if [ -n "$d" ]; then [ "$d" != "$CALLER" ]; return; fi
    a=$(run_address "$1") || address_unread "$1" $?
    [ -n "$a" ] && [ -n "$CALLER_NAME" ] && [ "$a" != "$CALLER_NAME" ]
}
# driver_stopped <run>: whether the driver of a run another session drives is
# no longer running here, the reason in DRIVER_WHY. The driver is named as
# driven_by_another names it: record/meta's driver when set, else the
# coordinator row's address. The liveness probe (dc_session_live) decides,
# and a probe that can't read the run (exit 2) counts as running. An imported
# copy (its log holds koto's session_imported) whose driver has no Claude job
# on this host is stopped without the probe's 10-minute window: the import
# marked the source migrated, and koto refuses every write to a migrated
# session, so its driver, wherever it runs, can no longer drive the run.
driver_stopped() {
    local d a log
    d=$(meta_field "$1" driver) || driver_unread "$1"
    a=$(run_address "$1") || address_unread "$1" $?
    if ! dc_claude_job "${DC_CLAUDE_HOME:-$HOME/.claude}" "$d" "$a" > /dev/null 2>&1; then
        log="$("$KOTO" session dir "$1" < /dev/null 2> /dev/null)/koto-$1.state.jsonl"
        if jq -e 'select(.type == "session_imported")' "$log" > /dev/null 2>&1; then
            DRIVER_WHY="$1 is an imported copy and no Claude job for its driver is seen here"
            return 0
        fi
    fi
    DRIVER_WHY=$(dc_session_live "$1" "$d" "$a" 2>&1)
    [ $? -eq 1 ]
}
# meta_set <run> <jq filter> [jq args...]: rewrite the run's record/meta with
# the filter applied, through the write core (core_write_meta), in a subshell
# since the core exits on a refusal. Only the opener writes these fields,
# while no one drives the run (between the fence and the end of the
# takeover), and every record write after keeps them.
meta_set() {
    ( PROG=coordinate-open SESSION=$1 SKIP_CHECKS=0 REPO=${HOST:-}
      . "$HERE/state-common.sh" && . "$HERE/state-write-core.sh" && core_write_meta "$@" ) > /dev/null 2>&1
}
# compat_meta <run>: the run's template_compat and template_fingerprint as
# record/meta keeps them, from the write core (core_compat_meta); {} when
# they can't be read.
compat_meta() {
    local o
    o=$( . "$HERE/state-common.sh" && . "$HERE/state-write-core.sh" && core_compat_meta "$1" ) 2> /dev/null
    jq -e 'type == "object"' <<< "$o" > /dev/null 2>&1 && printf '%s\n' "$o" || echo '{}'
}
# chain_set <run> [<carried chain>] [resume]: the run chain in the run's
# record/meta (DESIGN-coordinator-succession-context-breakdown.md). sessions
# gets the caller's Claude session id appended when its last entry isn't that
# id already; a caller with no id appends nothing. lineage, when record/meta
# holds none, is the session_id in the header of the chain's first run, as
# coord-log.sh chain-start --id reads it; one that can't be read is left for a
# later start to fill, and one record/meta holds is kept. <carried chain> is
# the {sessions, lineage} a carry read from its source. For a carry and a
# takeover it is a backstop: each writes the chain in its own record/meta
# write (core_carry's chain argument, finish_takeover's first meta_set), and
# chain_set fills only what that write left out, such as a lineage the first
# walk couldn't read. For a resume and an import it is the chain's only
# writer. With `resume` the lineage is left as it is: a resume only puts its
# caller on the list. Nothing is written when nothing would change, so a
# re-run writes nothing twice. Returns 1 when record/meta can't be read or
# written.
CHAIN_FILTER='(if (.sessions | type) != "array" and ($k.sessions | type) == "array" then .sessions = $k.sessions else . end)
    | (if $c == "" or ((.sessions // []) | last) == $c then . else .sessions = ((.sessions // []) + [$c]) end)
    | (if $l == "" or (.lineage // "") != "" then . else .lineage = $l end)'
# chain_lineage <run> <record/meta> <carried chain> [resume]: the lineage
# CHAIN_FILTER is given: record/meta's own, else the carried chain's, else
# (unless resuming) the chain's first run's; empty when none reads as one.
chain_lineage() {
    local lin
    lin=$(jq -r --argjson k "$3" '(.lineage // $k.lineage // "") | strings' <<< "$2" 2> /dev/null) || lin=
    [ -n "$lin" ] || [ "${4:-}" = resume ] \
        || lin=$(bash "$HERE/coord-log.sh" chain-start --id --session "$1" < /dev/null 2> /dev/null) || lin=
    [[ $lin =~ ^[0-9a-f][0-9a-f-]{7,63}$ ]] || lin=
    printf '%s' "$lin"
}
chain_set() {
    local m k=${2:-'{}'} lin now next
    m=$(meta_json "$1") || return 1
    now=$(jq -c . <<< "$m" 2> /dev/null) || return 1
    # A run holding no record yet gets its chain from the seed (state-open.sh).
    [ "$now" != '{}' ] || return 0
    lin=$(chain_lineage "$1" "$m" "$k" "${3:-}")
    next=$(jq -c --argjson k "$k" --arg c "$CALLER" --arg l "$lin" "$CHAIN_FILTER" <<< "$m" 2> /dev/null) || return 1
    [ "$next" != "$now" ] || return 0
    meta_set "$1" "$CHAIN_FILTER" --argjson k "$k" --arg c "$CALLER" --arg l "$lin"
}
refuse_takeover() { # refuse_takeover <reason> <why>: nothing was written
    printf 'outcome=refused\nreason=%s\n' "$1"; guide takeover-refused; echo "coordinate-open: $2" >&2; exit 2
}
# takeover_unfinished <pred> <succ> <exit> <code> <why>: koto's init of this
# session's successor failed after the fence named it. The predecessor is
# fenced, so it drives no more, and this is no refusal: the start stops, exit
# 1, with koto's exit, code and words, and the same opener run again from this
# session finishes the takeover once what koto names is fixed.
takeover_unfinished() {
    echo "failed=takeover_unfinished"
    guide takeover-unfinished
    echo "coordinate-open: $1 is fenced by $2, this session's takeover, but koto couldn't finish $2 (exit $3${4:+, $4}): ${5:-koto gave no reason}; $1 drives no more. Fix what koto names and run the same opener again from this session to finish the takeover; carrying a large record can take many minutes, and the re-run starts the carry again" >&2
    exit 1
}
# fenced_for <pred> <succ> <given>: whether <pred>'s fence names <succ> under
# this Claude session. A <given> successor is one takeover_check already knew
# by the fence; otherwise the fence is read now. That read is soft: a log that
# can't be read counts as no fence here, so koto's own failure is still what
# the start reports.
fenced_for() {
    local f
    [ -z "$3" ] || return 0
    [ -n "$CALLER" ] || return 1
    f=$(bash "$HERE/coord-log.sh" fence --session "$1" < /dev/null 2> /dev/null) || return 1
    jq -e --arg s "$2" --arg c "$CALLER" '.by == $s and .claude_session == $c' <<< "$f" > /dev/null 2>&1
}
# fence_of <run>: set FENCE to the run's fence (coord-log.sh fence), "" when
# it has none, and FENCE_BY and FENCE_ACTOR to its successor and the Claude
# session that fenced it. A log that can't be read stops the opener.
fence_of() {
    FENCE=$(bash "$HERE/coord-log.sh" fence --session "$1" < /dev/null 2> "$T_ERR")
    case $? in
        0|1) ;;
        *) read_failed "$1's log couldn't be read for a fence" "$T_ERR" ;;
    esac
    FENCE_BY=$(jq -r '.by // ""' <<< "${FENCE:-null}" 2> /dev/null)
    FENCE_ACTOR=$(jq -r '.claude_session // ""' <<< "${FENCE:-null}" 2> /dev/null)
}
# pred_of <run>: the run it continues (koto's continues relation), "" when none.
# The hierarchy is captured whole before it is read, so no reader stopping
# early can leave koto writing into a closed pipe.
pred_of() {
    local h
    h=$("$KOTO" session hierarchy "$1" < /dev/null 2> /dev/null)
    sed -n '/^continues: /{s///p;q;}' <<< "$h"
}
# run_live <run>: whether the run is live (coord-log.sh live-session). A read
# that fails stops the start: an ended run is never taken for a live one.
run_live() {
    local all
    all=$(bash "$HERE/coord-log.sh" live-session --scope-slug "$SLUG" --all < /dev/null 2> "$T_ERR")
    case $? in 0|1) ;; *) read_failed "whether $1 is live couldn't be read" "$T_ERR" ;; esac
    grep -qxF -- "$1" <<< "$all"
}
# run_key <run> <key>: the context key's value in RK, "" when the run has none.
# koto's get exits alike for a key the run hasn't and a store it can't read,
# so one that fails is asked again as a listing. A failed read stops the start:
# taken for no key, it would carry a run handed to this session, its questions
# left behind, or start a finished scope again. A listing that names the key
# may only mean it was written between the two reads (the dispatch keeps the
# successor's id while its successor may already be starting), so the key is
# read once more before a read counts as failed. Call it in this shell, never
# in a substitution, which the stop wouldn't leave.
run_key() {
    local keys tries=0
    while :; do
        RK=$("$KOTO" context get "$1" "$2" < /dev/null 2> "$T_ERR") && return 0
        printf '%s\n' "$RK" >> "$T_ERR"
        RK=
        if keys=$("$KOTO" context list "$1" --prefix "$2" < /dev/null 2>> "$T_ERR"); then
            jq -e --arg k "$2" 'type == "array" and index($k) == null' <<< "$keys" > /dev/null 2>&1 && return 0
            tries=$((tries + 1))
            [ "$tries" -lt 2 ] && continue
        else
            printf '%s\n' "$keys" >> "$T_ERR"
        fi
        read_failed "$1's $2 couldn't be read, so whether $1 was handed to this session isn't known" "$T_ERR"
    done
}
# handed_here <run>: <run> dispatched this Claude session as its successor
# (dispatch-worker.sh --successor kept the session's id in coord/successor_id),
# so its coordinator has handed it over, whatever that coordinator's own
# session is still doing. The key is dropped when the hand-over is given up
# (dispatch-common.sh, dc_successor_unkeep). A run that has ended counts only
# when it ended handed over to this session. One whose hand-over passed its
# deadline names this session in coord/successor_late instead
# (dc_successor_late) and counts only while it is live: if it ended, its own
# coordinator finished it (finished_without).
handed_here() {
    [ -n "$CALLER" ] || return 1
    run_key "$1" coord/successor_id
    if [ "$RK" = "$CALLER" ]; then
        run_key "$1" outcome
        [ "$RK" = handed_over ] || run_live "$1"
        return
    fi
    run_key "$1" coord/successor_late
    [ "$RK" = "$CALLER" ] && run_live "$1"
}
# mine_to_finish <run>: the run was handed to this session, or this session's
# own takeover of it, or the one that made it, isn't finished. Such a start
# goes on past a record it can't read whole: the predecessor waits for it, or
# is fenced already (core_fit_carried sets aside what doesn't read).
mine_to_finish() {
    local p
    [ -n "$CALLER" ] || return 1
    fence_of "$1"
    if [ -n "$FENCE" ]; then [ "$FENCE_ACTOR" = "$CALLER" ]; return; fi
    handed_here "$1" && return 0
    p=$(pred_of "$1")
    [ -n "$p" ] || return 1
    fence_of "$p"
    [ "$FENCE_BY" = "$1" ] && [ "$FENCE_ACTOR" = "$CALLER" ]
}
# finished_without <run>: this session is <run>'s late successor and <run> has
# ended by its own coordinator's close, so a start here would begin a finished
# scope again. A run cancelled instead has no outcome, and is carried as any
# cancelled run is. A dispatch cut off before it kept the successor's id
# leaves no key to compare: there, a start whose --dispatched-by names the run,
# while the run's own successor row is still open and no id is kept, is taken
# for that successor. The claim only ever refuses a start, so it needs no
# proof; a takeover does (handed_here).
finished_without() {
    local rows
    [ -n "$CALLER" ] || return 1
    run_key "$1" coord/successor_late
    if [ "$RK" != "$CALLER" ]; then
        [ -z "$RK" ] && [ "$HAVE_DISPATCHER" -gt 0 ] && [ "$DISPATCHER" = "$1" ] || return 1
        run_key "$1" coord/successor_id
        [ -z "$RK" ] || return 1
        rows=$(bash "$HERE/state-read.sh" --session "$1" --run 2> "$T_ERR") \
            || read_failed "$1's run rows couldn't be read, so whether it finished without this session, its successor, isn't known" "$T_ERR"
        jq -e --arg r "$1" 'any(.[]; .key == "successor" and .set_by == $r and (.value | test("^dispatch(ing|ed) ")))' <<< "$rows" > /dev/null 2>&1 || return 1
    fi
    run_key "$1" outcome
    [ -n "$RK" ] && [ "$RK" != handed_over ] && ! run_live "$1"
}
refuse_finished() {
    run_key "$1" outcome
    refuse_takeover run-finished "$1 ended ($(tr -cd 'A-Za-z_-' <<< "$RK")) after this session, its successor, missed the hand-over's deadline: its own coordinator finished it, so there is nothing to take over; nothing was written"
}
# await_handed <run>: the predecessor keeps its successor's id only once `niwa
# dispatch` has returned, and the successor may start before that. While
# <run>'s successor row, set by <run>, still reads `dispatching`, or can't be
# read, wait for the id, up to SHIRABE_HANDOVER_WAIT_SECS (default 60). Returns 0 when it waited,
# so the caller reads the candidate again; 1 when there was nothing to wait for.
await_handed() {
    local waited=0 limit=${SHIRABE_HANDOVER_WAIT_SECS:-60} began=0 rows
    [ -n "$CALLER" ] || return 1
    while ! handed_here "$1"; do
        if rows=$(bash "$HERE/state-read.sh" --session "$1" --run 2> /dev/null); then
            jq -e --arg r "$1" 'any(.[]; .key == "successor" and .set_by == $r and (.value | startswith("dispatching ")))' <<< "$rows" > /dev/null 2>&1 || break
        fi
        began=1
        [ "$waited" -lt "$limit" ] || { echo "coordinate-open: $1 is still confirming its successor's dispatch after ${limit}s, so this start goes on without knowing whether it is that successor" >&2; break; }
        sleep 2; waited=$((waited + 2))
    done
    [ "$began" = 1 ] || handed_here "$1"
}
# koto_takeover_missing: the init flags a takeover needs that this koto lacks,
# "" when it has them all (requires.tsv's mode:takeover record).
koto_takeover_missing() {
    local help f missing=
    help=$("$KOTO" init --help < /dev/null 2> /dev/null) || help=
    for f in --continues --supersede --expect-state --carry; do
        case "$help" in *"$f"*) ;; *) missing="$missing${missing:+ }$f" ;; esac
    done
    printf '%s' "$missing"
}
# compat_refusal <run> <why-prefix>: refuse template-incompatible, naming the
# template and both sides' compat numbers and compiled hashes, and this
# plugin's shirabe version.
compat_refusal() {
    local rc sc ver hash
    read -r rc sc _ <<EOF
$(compat_line "$1")
EOF
    hash=$(bash "$HERE/coord-log.sh" template-hash --session "$1" 2> /dev/null)
    ver=$(jq -r '.version // empty' "$PLUGIN_ROOT/.claude-plugin/plugin.json" 2> /dev/null)
    refuse_takeover template-incompatible \
        "$2: $1 runs coordinate.md at compat ${rc:--} (template ${hash:-unknown}); this plugin (shirabe ${ver:-unknown}) ships coordinate.md at compat ${sc:--} (template $SHIPPED), so it can't drive the run; nothing was written and $1 still drives"
}
# watch_pids <run>: the pids of this host's `koto request watch` processes
# armed on <run>, one per line: argv[0] named koto, then `request watch`, and
# `--session <run>` or `--session=<run>` among the rest. A shell whose command
# line only names such a watch is passed over, and so is a watch on any other
# session.
watch_pids() {
    ps -A -o pid= -o args= 2> /dev/null | awk -v run="$1" '
        { n = split($0, a, /[ \t]+/); i = (a[1] == "") ? 2 : 1
          cmd = a[i + 1]; sub(/.*\//, "", cmd)
          if (cmd != "koto" || a[i + 2] != "request" || a[i + 3] != "watch") next
          for (j = i + 4; j <= n; j++)
              if ((a[j] == "--session" && a[j + 1] == run) || a[j] == "--session=" run) { print a[i]; next } }'
}
# this_machine_id: the id koto's cloud sync records as this host's, its
# config's machine.id or, with none, the first 8 hex digits of the hostname's
# sha256, as koto derives it.
this_machine_id() {
    local id
    id=$("$KOTO" config get machine.id < /dev/null 2> /dev/null) || id=
    if [ -n "$id" ]; then printf '%s\n' "$id"; return; fi
    if command -v sha256sum > /dev/null 2>&1; then uname -n | tr -d '\n' | sha256sum | cut -c1-8
    else uname -n | tr -d '\n' | shasum -a 256 | cut -c1-8; fi
}
# read_watch <predecessor>: what watcher= is decided from, read before the
# fence (a fence pushed from here would make this host the run's last
# writer): WATCH_PIDS, the predecessor's watches on this host, and ELSEWHERE,
# 1 when the predecessor's session records another machine as its last
# writer (koto's version.json beside a cloud-synced log; a local run has
# none, so its every event is this host's). WATCH_READ marks it read.
# takeover() reads it before its koto init, and finish_takeover reads it
# when nothing did. Only a first takeover reads it before the fence: a
# re-run after one cut short past the fence reads it after the first run's
# ring has ended any watch, and koto doesn't ring again, so its result is
# `absent` (or `unobserved` for a watch armed since), never `stopped`.
read_watch() {
    local f m
    WATCH_PIDS=$(watch_pids "$1"); ELSEWHERE=0; WATCH_READ=1
    f="$("$KOTO" session dir "$1" < /dev/null 2> /dev/null)/version.json"
    [ -f "$f" ] || return 0
    m=$(jq -r '.machine_id // empty | strings' "$f" 2> /dev/null)
    [ -n "$m" ] && [ "$m" != "$(this_machine_id)" ] && ELSEWHERE=1
    return 0
}
# watcher_result <predecessor>: watcher= for the result line. koto's fence
# rings the predecessor's wake file once, so a watch armed on it here exits
# within its 100 ms poll. unobserved: the predecessor's last writer was
# another host, whose watches the ring can't reach, or a watch found here
# still runs 5 seconds on (said on stderr); stopped: one ran here and every
# one has exited; absent: none ran here.
watcher_result() {
    local p left tries=0
    if [ "$ELSEWHERE" = 1 ]; then echo unobserved; return; fi
    if [ -z "$WATCH_PIDS" ]; then echo absent; return; fi
    while :; do
        left=
        for p in $WATCH_PIDS; do
            if kill -0 "$p" 2> /dev/null || ps -p "$p" > /dev/null 2>&1; then left="$left $p"; fi
        done
        if [ -z "$left" ]; then echo stopped; return; fi
        [ $tries -lt 50 ] || break
        sleep 0.1; tries=$((tries + 1))
    done
    echo "coordinate-open: a koto request watch on $1 (pid$left) was still running 5 seconds after the takeover rang it; stop it, since koto refuses $1's every tick" >&2
    echo unobserved
}
# leg_wake: supported when this koto follows supersede events when it rings
# a request's principals (koto 0.31.0 and later, koto#510), so a leg an
# earlier member opened wakes the newest member's watch; unsupported on an
# older koto or one whose version can't be read. The takeover goes ahead
# either way.
leg_wake() {
    local v ma mi
    v=$("$KOTO" version < /dev/null 2> /dev/null | sed -n '1s/^koto \([0-9][0-9]*\)\.\([0-9][0-9]*\)\.[0-9][0-9]*.*/\1 \2/p')
    read -r ma mi <<EOF
$v
EOF
    if [ -n "$ma" ] && [ -n "$mi" ] && { [ "$ma" -gt 0 ] || [ "$mi" -ge 31 ]; }; then echo supported; else echo unsupported; fi
}
# import_unfinished <kind> <why>: an import that stopped after koto imported
# the copy, before the run was taken over or resumed. koto's import of a copy
# already complete here writes nothing, so the same import run again from
# this session goes on from the step that stopped. Exit 1.
import_unfinished() {
    echo "failed=$1"
    [ -n "$IMPORTED_SAID" ] || printf 'imported=%s\n' "$IMPORT"
    printf 'outcome=incomplete\nreason=%s\n' "$1"
    guide import-legs
    guide import-incomplete
    echo "coordinate-open: $2; $IMPORT is imported here, and the same import run again from this session finishes it" >&2
    exit 1
}
# host_facts <run> <copy>: record/host on <run> takes the import's source
# facts: the source workspace, the copy's name and the copy's template hash.
# The writer writes nothing when they are there already, so a re-run writes
# them once. A refusal stops the import with the writer's own reason.
host_facts() {
    local hash
    hash=$(bash "$HERE/coord-log.sh" template-hash --session "$2" 2> /dev/null)
    bash "$HERE/state-stored-set.sh" --session "$1" --host source_workspace "$FROM" --host source_session "$2" \
        --host template_hash "$hash" < /dev/null > /dev/null 2> "$T_ERR" \
        || import_unfinished host_facts "record/host wasn't written on $1: $(tr -s '\t\n' '  ' < "$T_ERR" | head -c 400)"
}
# takeover_failed <what>: a write of finish_takeover failed after the fence;
# the opener run again from this session finishes it. On an import that is
# the import's own stop (import_unfinished).
takeover_failed() {
    [ -z "$IMPORT" ] || import_unfinished takeover_record "$1"
    echo "failed=takeover_record"; echo "coordinate-open: $1; run the opener again from this session to finish" >&2; exit 1
}
# successor_clear <successor>: the carried Run `successor` row, the pending
# successor the predecessor dispatched, removed when --dispatched-by names the
# run in its Set by: this start is that successor. A start that names no
# dispatcher, or another one (a crash restart, a takeover by anyone else),
# keeps the row for the predecessor's settle. The clear writes nothing when
# the row is gone, so a re-run after a crash is the same.
successor_clear() {
    local by
    [ "$HAVE_DISPATCHER" -eq 1 ] || return 0
    by=$(bash "$HERE/state-read.sh" --session "$1" --run 2> "$T_ERR" | jq -r '[.[] | select(.key == "successor") | .set_by][0] // ""') \
        || takeover_failed "$1's Run section couldn't be read for its successor row: $(head -c 400 "$T_ERR")"
    [ -n "$by" ] && [ "$by" = "$DISPATCHER" ] || return 0
    bash "$HERE/state-stored-set.sh" --session "$1" --successor clear --by "${CALLER_NAME:-$1}" > /dev/null 2> "$T_ERR" \
        || takeover_failed "$1's successor row, set by $DISPATCHER, wasn't cleared: $(tr -s '\t\n' '  ' < "$T_ERR" | head -c 400)"
}
# finish_takeover <successor> <predecessor> <yes|no>: the successor's own
# record changes after the fence, each written once, so a re-run after a crash
# finishes what is missing: the driver (first, so a re-run knows the run is
# its own, with the run chain in the same write; chain_set after it fills
# only a lineage that write couldn't read), the coordinator row naming the
# caller, which clears the told set, the role row, the carried successor row
# when this start is that successor (successor_clear), an import's
# record/host, one takeover entry, and record/meta's takeover_done last.
# Then the result.
finish_takeover() {
    local succ=$1 pred=$2 stopped=$3 d aside try have entries empty
    # First, what the fence copied is made readable: every read and write
    # below takes the record whole. Before any write names this session, so a
    # re-run after one cut short comes back here.
    aside=$( PROG=coordinate-open SESSION=$succ SKIP_CHECKS=0 REPO=${HOST:-}
        . "$HERE/state-common.sh" && . "$HERE/state-write-core.sh" && core_fit_carried "$succ" ) 2> "$T_ERR" \
        || takeover_failed "$pred is fenced and $succ holds its record, but what this plugin can't read in it wasn't set aside: $(tr -s '\t\n' '  ' < "$T_ERR" | head -c 400)"
    # The role row went with it: written again below, from what was decided.
    case ",$aside," in *,run:role,*|*,run:all,*) [ -z "$ROLE_OUT" ] || { ROLE_FIRST=1; ROLE_FROM=; } ;; esac
    if [ "$(meta_field "$succ" driver)" != "$CALLER" ] || [ "$(meta_field "$succ" takeover_done)" = true ]; then
        # The fence carried the predecessor's record/meta whole, its template
        # compat with it; the successor runs this plugin's template, so its
        # own compat replaces it in the same write.
        # The run chain the fence carried in record/meta goes in the same
        # write: the caller after the predecessor's sessions, and the
        # chain's lineage when the predecessor held none. One write, so the
        # takeover's record/meta writes stay the driver's, the row's and
        # takeover_done's.
        meta_set "$succ" '.driver = $c | .takeover_done = false | .takeover = {predecessor: $p, predecessor_stopped: $st}
                | del(.template_compat, .template_fingerprint) + $tc | '"$CHAIN_FILTER" \
            --arg c "$CALLER" --arg p "$pred" --arg st "$stopped" --argjson tc "$(compat_meta "$succ")" \
            --argjson k '{}' --arg l "$(chain_lineage "$succ" "$(meta_json "$succ" 2> /dev/null || echo '{}')" '{}')" \
            || takeover_failed "$pred is fenced and $succ holds its record, but $succ's record/meta wasn't written"
    fi
    # The run chain again, writing nothing when the write above holds it
    # whole; it fills a lineage that write couldn't read, on a first run or a
    # re-run.
    chain_set "$succ" \
        || takeover_failed "$succ's record/meta run chain (sessions, lineage) wasn't written"
    if [ -n "$CALLER_NAME" ]; then
        if [ "$(run_address "$succ")" != "$CALLER_NAME" ]; then
            bash "$HERE/state-stored-set.sh" --session "$succ" --run coordinator "$CALLER_NAME" --by "$CALLER_NAME" > /dev/null 2> "$T_ERR" \
                || takeover_failed "$succ's coordinator row wasn't written: $(head -c 400 "$T_ERR")"
        fi
    else
        echo "coordinate-open: this session's name couldn't be read, so $succ's coordinator row still names the predecessor's; write yours with state-stored-set.sh --run coordinator" >&2
    fi
    # The run's role beside its coordinator row: a role-less record's first,
    # or an accepted change from above. The writer is set-once, so a re-run
    # after a crash writes nothing it already wrote.
    role_write "$succ" \
        || takeover_failed "$succ's role row ($ROLE_OUT) wasn't written: $(tr -s '\t\n' '  ' < "$T_ERR" | head -c 400)"
    successor_clear "$succ"
    # An import's source facts go on the run that now holds the record, since
    # the copy, opened from the source host's plugin root, refuses every
    # record write.
    [ -z "$IMPORT" ] || host_facts "$succ" "$pred"
    # A list that fails, or holds an entry that reads back empty, doesn't show
    # that the entry is missing. It's read once more, and when that fails too
    # the takeover goes on without writing one: stopping here would leave it
    # half done, and a second entry couldn't be taken back.
    have=unread
    for try in 1 2; do
        entries=$(bash "$HERE/state-entry.sh" --session "$succ" --list --refuse-empty < /dev/null 2> "$T_ERR") \
            && have=$(jq -er --arg p "takeover $succ:" 'if type == "array" then "found:\(any(.[]; .kind == "takeover" and (.text | startswith($p))))" else "unread" end' <<< "$entries" 2> "$T_ERR") \
            || have=unread
        [ "$have" = unread ] || break
    done
    if [ "$have" != found:true ]; then
        d=$(mktemp "${TMPDIR:-/tmp}/coordinate-open-entry.XXXXXX") || takeover_failed "a scratch file for $succ's takeover entry couldn't be made"
        printf 'takeover %s: %s continues %s, which it fenced; %s was %s when it was taken over.\n' \
            "$succ" "$succ" "$pred" "$pred" "$([ "$stopped" = yes ] && echo live || echo "not live")" > "$d"
        # Counts by section, never the rows' own text: the writer refuses an
        # entry holding what may be just why a row was set aside.
        [ -z "$aside" ] || printf 'Set aside in coord/set-aside.json, unreadable to this version: %s.\n' \
            "$(tr ',' '\n' <<< "$aside" | sed 's/:.*//; s/^legs\/.*/legs/' | sort | uniq -c | awk '{ printf "%s%s %s", (NR > 1 ? ", " : ""), $1, $2 }')" >> "$d"
        if [ "$have" = unread ]; then
            # The text stays in $d for the command. The plain list, since one
            # that refuses an empty entry would fail again; it leaves that
            # entry out without a word, so the message names it.
            empty=$(sed -n 's/.*\(record\/entries\/[0-9]*\) reads back with no entry in it.*/\1/p' "$T_ERR" | head -n 1)
            printf "coordinate-open: %s's entries couldn't be read, twice (%s), so this can't tell whether %s holds its takeover entry, and it wrote none. The takeover goes on, and no later start writes the entry. Look for it with: %s (the list leaves out an entry that reads back empty%s); if it isn't there, write it with: %s\n" \
                "$succ" "$(tr -s '\t\n' '  ' < "$T_ERR" | head -c 400)" "$succ" \
                "$(printf 'bash %q --session %q --list' "$HERE/state-entry.sh" "$succ")" \
                "${empty:+, as $empty did, which may be this one}" \
                "$(printf 'bash %q --session %q --kind takeover --text-file %q' "$HERE/state-entry.sh" "$succ" "$d")" >&2
        else
            bash "$HERE/state-entry.sh" --session "$succ" --kind takeover --text-file "$d" > /dev/null 2> "$T_ERR" \
                || { rm -f "$d"; takeover_failed "$succ's takeover entry wasn't written: $(head -c 400 "$T_ERR")"; }
            rm -f "$d"
        fi
    fi
    fleet_ensure "$succ" "$pred"
    meta_set "$succ" '.takeover_done = true' \
        || takeover_failed "$succ's takeover wasn't marked done"
    [ -n "${WATCH_READ:-}" ] || read_watch "$pred"
    printf 'outcome=continued\npredecessor=%s\nsession=%s\npredecessor_stopped=%s\nwatcher=%s\nleg_wake=%s\n' \
        "$pred" "$succ" "$stopped" "$(watcher_result "$pred")" "$(leg_wake)"
    [ -z "$aside" ] || printf 'set_aside=%s\n' "$aside"
    bind_leg "$succ"
    guide takeover "$succ"
    [ -z "$aside" ] || guide takeover-set-aside "$succ"
    role_lines
    join_pred "$succ" "$pred"
    link_route "$succ" "$pred"
    carry_questions "$succ" "$pred"
    brief_record "$succ"
    rules_record "$succ"
    exit 0
}
# aside_lines <run>: on a resume or a plain carry, set_aside= with what an earlier takeover set
# aside and nobody has settled yet, and how to settle it; nothing when nothing
# is left. A failed read is said and stops nothing: every reconcile report
# reads the key again.
aside_lines() {
    local left
    left=$(bash "$HERE/set-aside.sh" --session "$1" < /dev/null 2> "$T_ERR") \
        || { echo "coordinate-open: what an earlier takeover set aside on $1 couldn't be read ($(tr -s '\t\n' '  ' < "$T_ERR" | head -c 400)); the next reconcile report reads it again" >&2; return 0; }
    left=$(sed -n 's/^item=\([^ ]*\) .*/\1/p' <<< "$left" | tr '\n' ',')
    [ -n "$left" ] || return 0
    printf 'set_aside=%s\n' "${left%,}"
    guide takeover-set-aside "$1"
}
# takeover <predecessor>: continue the predecessor's run in a new session
# through koto's fence (koto init --continues --supersede), carrying the
# record and the legs from the fenced state, then finish_takeover. The
# predecessor's liveness is read before the fence, by the liveness probe
# (dc_session_live), against the driver its record/meta names or, with none,
# its coordinator row. A predecessor that moved state between the read and the
# fence (stale_state) is read again once. With <successor> given, this
# session's own takeover was cut short after the fence: the same init runs
# again under that name, and koto creates or carries whatever is missing.
# Before anything is written it refuses `koto-too-old` on a koto without the
# fence's flags, and `template-incompatible` when the predecessor sits in a
# state the shipped template doesn't have (Decision 2). A run handed to this
# session (HANDED, handed_here) skips that last refusal: its coordinator
# waits for this takeover, and the new run starts at the shipped template's
# first state, never at the predecessor's. Its variables are fitted to the
# shipped template before the fence (fit_vars), since koto checks them only
# after it has fenced the predecessor.
HANDED=0
# fit_vars <predecessor's vars, a JSON object> <dir>: the new run's, as koto's
# vars file: each of them the shipped template declares, and a variable that
# template requires and the predecessor has none of, from this start's own
# arguments. One the template no longer declares is left out, and said in
# $d/dropped. Returns 1, with why in $d/why, when a required one has no value.
fit_vars() {
    local fit why
    fit=$(jq -nc --argjson p "$1" --arg r "$PLUGIN_ROOT" --arg scope "$SCOPE" --argjson extra "$EXTRA" --argjson m "$MAPPED" --slurpfile c "$COMPILED" '
        (($m.pairs + $extra + [["SCOPE", $scope]]) | map({key: .[0], value: .[1]}) | from_entries) as $own
        | ($c[0].variables // {}) as $decl
        | [$decl | to_entries[] | select(.value.required == true) | .key] as $req
        | ((($own | with_entries(select(.key as $k | $req | index($k) != null))) + $p + {PLUGIN_ROOT: $r})
            | with_entries(select(.key as $k | $decl | has($k)))) as $vars
        | {vars: ($vars | to_entries | map([.key, (.value | tostring)])),
           dropped: ($p | keys - ($decl | keys)),
           missing: [$req[] | select(. as $k | $vars | has($k) | not)]}') \
        || { echo "its variables couldn't be read against this plugin's template" > "$2/why"; return 1; }
    jq -r '.dropped | join(", ")' <<< "$fit" > "$2/dropped"
    why=$(jq -r '.missing | join(", ")' <<< "$fit")
    [ -z "$why" ] || { echo "this plugin's template requires $why, which neither it nor this start sets" > "$2/why"; return 1; }
    jq -c '.vars' <<< "$fit"
}
takeover() {
    local pred=$1 given=${2:-} pv pd pa state stopped succ out rc code tries=0 d why missing
    missing=$(koto_takeover_missing)
    [ -z "$missing" ] || refuse_takeover koto-too-old \
        "this koto ($("$KOTO" version < /dev/null 2> /dev/null | head -1)) lacks koto init $missing; the fence a takeover of $pred makes shipped in koto 0.28.0, so it runs on koto 0.28.0 and later; nothing was written and $pred still drives"
    # Both only tell whether the driver still runs, so a run handed here, or
    # fenced by this session already, goes on without one that doesn't read.
    pd=$(meta_field "$pred" driver) || { [ "$HANDED" = 1 ] || [ -n "$given" ] || driver_unread "$pred"; }
    pa=$(run_address "$pred") || { code=$?; [ "$HANDED" = 1 ] || [ -n "$given" ] || address_unread "$pred" "$code"; }
    read_watch "$pred"
    while :; do
        # koto puts a refusal on stdout, so a failed read keeps both streams.
        out=$("$KOTO" status "$pred" < /dev/null 2> "$T_ERR")
        state=$(jq -r '.current_state // empty' <<< "$out" 2> /dev/null)
        [ -n "$state" ] || { printf '%s\n' "$out" >> "$T_ERR"; read_failed "$pred's state couldn't be read" "$T_ERR"; }
        # It may have ended since this start chose it, whatever its driver did
        # meanwhile. koto fences it only at the state just read, so an end
        # after this is a stale_state, and comes back here.
        if [ -z "$given" ] && ! run_live "$pred" && ! handed_here "$pred"; then
            finished_without "$pred" && refuse_finished "$pred"
            refuse_takeover predecessor-unstoppable "$pred ended while this start was taking it over; nothing was written. Start again"
        fi
        [ -n "$given" ] || [ "$HANDED" = 1 ] || jq -e --arg s "$state" '.states | has($s)' "$COMPILED" > /dev/null 2>&1 \
            || compat_refusal "$pred" "$pred is at $state, a state this plugin's coordinate.md doesn't have"
        if dc_session_live "$pred" "$pd" "$pa" > "$T_ERR" 2>&1; then stopped=yes; else stopped=no; fi
        if [ -n "$given" ]; then succ=$given
        else
            succ="coordinate-$SLUG-$(date -u +%Y%m%dT%H%M%SZ)"
            # Named to the second: a takeover in the second the run opened waits.
            while [ "$succ" = "$pred" ]; do sleep 1; succ="coordinate-$SLUG-$(date -u +%Y%m%dT%H%M%SZ)"; done
        fi
        not_self "$succ"
        # A change named by the new run's own session is the run changing its
        # own role, refused before the fence like every other.
        if [ -n "$ROLE_FROM" ] && [ "$CHANGE_BY" = "$succ" ]; then role_refuse role-change-refused role_change_self; fi
        d=$(bash "$KOTO_OPEN" --alloc-dir) || usage "could not allocate a vars directory"
        pv=$(bash "$HERE/coord-log.sh" vars --session "$pred" 2> "$T_ERR") && jq -e 'type == "object"' <<< "$pv" > /dev/null 2>&1 \
            || { rm -rf "$d"; read_failed "$pred's variables couldn't be read" "$T_ERR"; }
        fit_vars "$pv" "$d" > "$d/vars.json" \
            || { why=$(cat "$d/why" 2> /dev/null); rm -rf "$d"; refuse_takeover variables-incompatible "$pred can't be taken over: ${why:-its variables do not fit}; nothing was written and $pred still drives"; }
        why=$(cat "$d/dropped")
        [ -z "$why" ] || echo "coordinate-open: $pred sets $why, which this plugin's template doesn't declare, so $succ opens without it" >&2
        # The fence. koto 0.28.0 through 0.31.0 refuse init --supersede on
        # their cloud backend (cloud_unsupported), so a takeover there ends
        # here, refused with koto's code and nothing written. The carry is
        # every key a state reads before the new run, re-entering at start,
        # writes it: rebrief and leg_spent read the brief input dispatch
        # wrote, and leg_pick's select reads the last wait_target and
        # leg_consumed to mark a leg wait_leg's gate consumed. telemetry/ is
        # the cut ledger, so the successor never sends a cut the predecessor
        # sent; a predecessor holding none gives a successor with none.
        # coord/set-aside.json is what an earlier takeover couldn't read and
        # nobody has settled yet (set-aside.sh).
        set -- init "$succ" --template "$TEMPLATE" --vars-file "$d/vars.json" --continues "$pred" --supersede \
            --expect-state "$state" --carry record/ --carry legs/ --carry taken_legs --carry leg_children \
            --carry brief_input.json --carry wait_target --carry leg_consumed --carry telemetry/ \
            --carry coord/set-aside.json
        case "${SHIRABE_KOTO_LEGACY_ENVIRONMENT:-}" in ''|0|false) ;; *) set -- "$@" --legacy-environment ;; esac
        out=$("$KOTO" "$@" < /dev/null 2> "$T_ERR")
        rc=$?
        rm -rf "$d"
        [ $rc -eq 0 ] && break
        # koto's init refusals are flat ({"error": "<text>", "code": ...});
        # .error is read for a code only when it is an object.
        code=$(printf '%s' "$out" | jq -r '(.error | objects | .code) // .code // empty' 2> /dev/null)
        why=$(jq -r '.error | if type == "object" then .message // empty else . // empty end' <<< "$out" 2> /dev/null)
        # koto's words, or, when it printed no JSON refusal, what it did print.
        [ -n "$why" ] || why=$(printf '%s\n' "$out" | cat - "$T_ERR" 2> /dev/null | tr -s '\t\n' '  ')
        why=${why:0:400}
        # Once the fence names this session's successor, the failure came
        # after the fence (the create, the carry, a bucket read on a re-run):
        # the takeover is unfinished, never refused, whatever code koto gave.
        # Exit 2 included: koto checks the template and its variables when
        # it creates the successor, which is after the fence.
        if fenced_for "$pred" "$succ" "$given"; then
            takeover_unfinished "$pred" "$succ" "$rc" "$code" "$why"
        fi
        case "$rc:$code" in
            2:stale_state) [ $tries -eq 0 ] || refuse_takeover predecessor-unstoppable "$pred kept moving between its state read and the fence; nothing was written"
                           tries=1 ;;
            3:fence_unavailable) refuse_takeover predecessor-unstoppable "$pred couldn't be fenced (fence_unavailable): $why; nothing was written and $pred still drives" ;;
            *) if printf '%s' "$out" | jq -e '.superseded_by // empty' > /dev/null 2>&1; then
                   refuse_takeover taken-over "$pred was already taken over by $(printf '%s' "$out" | jq -r '.superseded_by'); nothing was written"
               fi
               refuse_takeover "${code:-koto-refused}" "koto refused the takeover of $pred (exit $rc): $why" ;;
        esac
    done
    # koto knows a re-run by the successor's name alone, so a rival named in
    # the same second as this one can find its fence and take it for ours:
    # the fence's actor says whose it is, and a rival's is refused.
    fence_of "$pred"
    [ "$FENCE_BY" = "$succ" ] && [ -n "$CALLER" ] && [ "$FENCE_ACTOR" = "$CALLER" ] \
        || refuse_takeover taken-over "$pred was taken over by ${FENCE_BY:-another session} from another Claude session; continue in it"
    finish_takeover "$succ" "$pred" "$stopped"
}
# takeover_check <run> <action> <code>: what a start does with the scope's
# newest run that holds a record (state-read.sh --candidate's session, action
# and code), before it resumes or carries it. It exits when the start is a
# takeover or finishes one, or refuses, and returns when the run is this
# session's own (or no takeover has touched it and this session can't tell),
# so the start resumes or carries it as before. In order:
#   - the run is fenced: a takeover of it started, and its successor holds no
#     record yet. This session's own (the fence's actor) runs koto init again
#     under the fence's name, which creates and carries what is missing; any
#     other's refuses taken-over.
#   - the run continues a predecessor whose fence this session ran: this
#     session's own takeover, finished when its record/meta names this
#     session as driver with takeover_done, else finished now (koto init again
#     when the carry's marker is missing). One another session ran and hasn't
#     finished refuses taken-over.
#   - with no Claude session id, a run a takeover has touched refuses
#     taken-over; one it hasn't is this session's, as before.
#   - a run another session drives is taken over when it could be resumed;
#     with another live run of the scope it refuses ambiguous-scope, and on a
#     template this plugin can't drive template-incompatible while its driver
#     still runs (driver_stopped); once it doesn't, the run is carried. A
#     run carried for another reason (finished, cancelled, provenance, a
#     directed transition) is carried as before.
#   - a run that would be carried, but was handed to this session
#     (handed_here), is taken over instead, its driver running or not: a
#     carry would leave its lane and its questions behind, and refusing it
#     while its driver waits for this very session would stop both. That
#     covers a run on a template this plugin can't drive, and one that ended
#     handed over before this session started.
#   - a run this session was handed too late, which its own coordinator then
#     finished (finished_without), is refused run-finished: carrying it would
#     start a finished scope again.
takeover_check() {
    local run=$1 action=$2 code=$3 p stopped rd rt
    fence_of "$run"
    if [ -n "$FENCE" ]; then
        if [ -n "$CALLER" ] && [ "$FENCE_ACTOR" = "$CALLER" ]; then not_self "$FENCE_BY"; takeover "$run" "$FENCE_BY"; fi
        refuse_takeover taken-over "$run was taken over by $FENCE_BY from another Claude session, and that takeover hasn't finished; nothing was written"
    fi
    p=$(pred_of "$run")
    # The run's driver, read once: a failed read stops the start, never reads
    # as no driver.
    rd=$(meta_field "$run" driver) || mine_to_finish "$run" || driver_unread "$run"
    if [ -n "$p" ]; then
        rt=$(meta_field "$run" takeover_done) || mine_to_finish "$run" || driver_unread "$run"
        fence_of "$p"
        if [ "$FENCE_BY" = "$run" ] && [ -n "$CALLER" ] && [ "$FENCE_ACTOR" = "$CALLER" ]; then
            [ "$rd" = "$CALLER" ] && [ "$rt" = true ] && return 0
            "$KOTO" context exists "$run" koto/superseded-carry-complete < /dev/null > /dev/null 2>&1 || takeover "$p" "$run"
            # The probe's reading before the fence, once the driver holds it;
            # read again when the cut came before the driver was written.
            if [ "$rd" = "$CALLER" ]; then
                stopped=$(jq -r '.takeover.predecessor_stopped // "no"' <<< "$(meta_json "$run")")
            elif dc_session_live "$p" "$(meta_field "$p" driver)" "$(run_address "$p")" > /dev/null 2>&1; then stopped=yes
            else stopped=no; fi
            finish_takeover "$run" "$p" "$stopped"
        fi
        if [ "$FENCE_BY" = "$run" ] && { [ "$rt" != true ] || [ "$rd" != "$FENCE_ACTOR" ]; }; then
            refuse_takeover taken-over "$run is taking $p over from another Claude session, and that takeover hasn't finished; nothing was written"
        fi
    fi
    if [ -z "$CALLER" ]; then
        if [ -n "$p" ] || [ -n "$rd" ]; then
            refuse_takeover taken-over "this session has no Claude session id (CLAUDE_CODE_SESSION_ID), so it can't tell itself from $run's driver; nothing was written"
        fi
        return 0
    fi
    # Before driven_by_another, which stops at a coordinator row it can't
    # read: a run that dispatched this session is another session's.
    if [ "$code" != several-live ] && [ "$rd" != "$CALLER" ] && handed_here "$run"; then HANDED=1; takeover "$run"; fi
    if [ "$action" = carry ] && finished_without "$run"; then refuse_finished "$run"; fi
    driven_by_another "$run" || return 0
    case "$action:$code" in
        resume:*) takeover "$run" ;;
        carry:several-live) refuse_takeover ambiguous-scope \
            "more than one run of $SLUG is unfinished here ($(bash "$HERE/coord-log.sh" live-session --scope-slug "$SLUG" --all 2> /dev/null | tr '\n' ' ')), so which to take over is ambiguous; nothing was written" ;;
        carry:template)
            # A run this plugin can't drive is carried, as a finished one is,
            # once its driver no longer runs; while it runs, it keeps the run.
            if driver_stopped "$run"; then
                echo "coordinate-open: $run's template isn't one this plugin can drive, and its driver isn't running here (${DRIVER_WHY:-no reason given}), so its record is carried into a new run and $run is cancelled" >&2
                return 0
            fi
            compat_refusal "$run" "$run's template isn't one this plugin's compat table lists at its compat number" ;;
    esac
}
T_ERR=$(mktemp "${TMPDIR:-/tmp}/coordinate-open-err.XXXXXX") || usage "could not make a scratch file"
trap 'rm -f "$T_ERR"' EXIT
# moved_lines <run>: state=<the run's state> and, at the hub, tick=moved, so a
# run resumed from another workspace (an older koto's import) reconciles
# again here. At reconcile it does so by itself (its sealed report names
# another host's import facts). The hub takes the `moved` tick, and its
# directive checks for a reconcile still owed on every visit, so a run
# anywhere else gets the reconcile when it reaches the hub; that check reads
# the run's own keys, so a restart keeps it.
moved_lines() {
    local at
    at=$("$KOTO" status "$1" 2>/dev/null </dev/null | jq -r '.current_state // empty' 2>/dev/null)
    printf 'state=%s\n' "${at:-unknown}"
    [ "$at" != wait ] || echo "tick=moved"
    guide import-moved
    case "$at" in
        reconcile|reconcile_pass|wait) ;;
        *) echo "coordinate-open: $1 is at ${at:-an unreadable state}; it reconciles on this host when it next reaches wait, whose check sends it through moved" >&2 ;;
    esac
}
# import_takes_over: koto 0.32.0 and later keep an import's source as a
# read-only predecessor (koto#540) and fence a predecessor on the cloud
# backend (koto#525), so an import there is taken over; an older koto's
# import is resumed.
import_takes_over() {
    local v ma mi
    v=$("$KOTO" version < /dev/null 2> /dev/null | sed -n '1s/^koto v\{0,1\}\([0-9][0-9]*\)\.\([0-9][0-9]*\)\.[0-9][0-9]*.*/\1 \2/p')
    read -r ma mi <<EOF
$v
EOF
    [ -n "$ma" ] && [ -n "$mi" ] && { [ "$ma" -gt 0 ] || [ "$mi" -ge 32 ]; }
}
# refuse_bound <run> <what this start left>: koto refused a read of <run> as
# session_bound_elsewhere, its cloud backend answering a run only in the
# directory it is bound to (shirabe#1257). Only a koto older than 0.31.0
# does. The way out, in its order: the predecessor stops, koto is upgraded, a
# start here carries the run, and only then is the predecessor's instance
# reaped. Exit 2.
refuse_bound() {
    local here
    here=$(pwd -P)
    echo "refused=bound-elsewhere"
    guide handover
    echo "coordinate-open: koto refused a read of $1 from $here as session_bound_elsewhere: it is bound to another directory, and $2. In this order: stop the coordinator session that drives $1, upgrade koto (only one older than 0.31.0 refuses this read), start again here to carry it, and only then reap the predecessor's instance" >&2
    exit 2
}

# ---- The run's role ------------------------------------------------------------
# docs/designs/DESIGN-coordinator-named-roles.md, Decision 1; PRD R2, R5, R9.
# A start reads the role of the run it continues through state-read.sh --run,
# after the candidate's own refusals and before anything is written. An absent
# record/run reads as [], a role-less record; a read that fails is
# failed=role_read (exit 1), never role-less, except that koto's
# session_bound_elsewhere keeps its own refusal and its order. A start
# with no --role and no recorded role to continue is asked (ask=role, exit
# 10); an import never is. A --role that differs from the recorded one is
# refused role-mismatch unless the change flags name an intervention from
# above, decided in the design's order (role_change_self, then
# role_change_brief_person, role_change_no_address and
# role_change_not_reports_to), each refusal exiting 2 with nothing written.
#
# ROLE_BY is who a role the start names is set by when it is the run's first:
# the start's own --role. It is one short line whatever the run is named (a
# run name can pass the writer's 80-character --by limit, and CALLER_NAME can
# be empty), and state-open.sh's seed uses the same words.
ROLE_BY="start --role"
# What the decision leaves:
#   ROLE_OUT     the run's role once the start is done, printed as role=; ""
#                when the start doesn't know it (an import given no --role)
#   ROLE_FIRST   1 when the row is written for the first time: a role-less
#                record given --role
#   ROLE_FROM    the recorded role an accepted change replaces, "" with none
#   ROLE_RUN, ROLE_REC, ROLE_REPORTS  the run decided on, its recorded role and
#                its reports-to row, which a refusal names
#   ROLE_IMPORT_COPY  1 when the run is an import's copy already on this host,
#                whose refusals end with the role_import_copy row
#   CARRIED_ROTATION  1 when the run is a discipline's ended rotation, which
#                the new run's find carries (predecessor_carry writes its row)
ROLE_OUT=$ROLE ROLE_FIRST=0 ROLE_FROM= ROLE_RUN= ROLE_REC= ROLE_REPORTS= ROLE_IMPORT_COPY=0 CARRIED_ROTATION=0 ROLE_WARN=0
# role_clean <text>: a run name, a row or a name, echoed with backticks and
# control characters removed and never cut.
role_clean() { printf '%s' "$1" | tr -d '[:cntrl:]`'; }
# role_fields: the role rows' fields, as wording reads them.
role_fields() {
    jq -nc --arg run "$(role_clean "$ROLE_RUN")" --arg recorded "$ROLE_REC" --arg asked "$ROLE" \
        --arg by "$(role_clean "$CHANGE_BY")" --arg rt "$(role_clean "${ROLE_REPORTS:-no session on its record}")" \
        '{run: $run, recorded: $recorded, asked: $asked, by: $by, reports_to: $rt}'
}
# role_refuse <reason> <wording row>: a refused role, before anything was
# written. On an import whose copy is here, the role_import_copy row ends it.
role_refuse() {
    local msg
    msg=$(wording "$2" "$(role_fields)")
    [ "$ROLE_IMPORT_COPY" = 0 ] || msg="$msg $(wording role_import_copy "$(role_fields)")"
    printf 'outcome=refused\nreason=%s\n' "$1"
    guide role-refused
    echo "coordinate-open: $msg" >&2
    exit 2
}
role_ask() {
    echo "ask=role"
    guide ask-role
    echo "coordinate-open: $(wording ask_role '{}')" >&2
    exit 10
}
# role_unread <run> <workspace or ""> <reader's exit> <reader's stdout>: the
# role, or the predecessors a change is checked against, couldn't be read.
# koto's refusal of a --workspace read (the reader's exit 3) is refused=<code>,
# exit 2, as koto's import refusals are; a local read koto refuses as
# session_bound_elsewhere is refused=bound-elsewhere; any other is
# failed=role_read, exit 1. Nothing was written in any of them.
role_unread() {
    local why code out
    why=$(tr -s '\t\n' '  ' < "$T_ERR" 2> /dev/null); why=${why:0:400}
    if [ "$3" = 3 ]; then
        code=$(sed -n 's/^refused=//p' <<< "$4" | head -1)
        echo "refused=${code:-koto-refused}"
        echo "coordinate-open: koto refused a read of $1 in $2${why:+: $why}; nothing was imported" >&2
        exit 2
    fi
    if [ -z "$2" ]; then
        out=$("$KOTO" context list "$1" --prefix record/run < /dev/null 2>&1)
        case "$out" in *session_bound_elsewhere*) refuse_bound "$1" "nothing was opened" ;; esac
    fi
    echo "failed=role_read"
    guide role-read
    echo "coordinate-open: $1's role couldn't be read${why:+ ($why)}; nothing was written. Make its record readable here, then start again" >&2
    exit 1
}
# read_rows <run> [<workspace>]: ROWS, the run's Run rows (state-read.sh
# --run), read here or, with <workspace>, where the source is.
read_rows() {
    local rc
    if [ -n "${2:-}" ]; then
        ROWS=$(bash "$HERE/state-read.sh" --run --workspace "$2" --session "$1" < /dev/null 2> "$T_ERR")
    else
        ROWS=$(bash "$HERE/state-read.sh" --session "$1" --run < /dev/null 2> "$T_ERR")
    fi
    rc=$?
    [ $rc -eq 0 ] && jq -e 'type == "array"' <<< "$ROWS" > /dev/null 2>&1 && return 0
    # A run this session was handed, or whose takeover it already began, is
    # taken over whatever its record reads as: its role is then the start's
    # own --role, or asked for.
    if [ -z "${2:-}" ] && [ $rc -ne 3 ] && "$KOTO" context exists "$1" record/run < /dev/null > /dev/null 2>&1 && mine_to_finish "$1"; then
        echo "coordinate-open: $1's Run section isn't one this plugin can read, so no role is taken from it" >&2
        ROWS='[]'
        return 0
    fi
    role_unread "$1" "${2:-}" "$rc" "$ROWS"
}
# role_is_self <run> [<workspace>]: the change names the run itself: its own
# session, a predecessor (state-read.sh --predecessors: koto's continues
# relation, a rotation's predecessor and the run a carry linked), its own Run
# coordinator address, the new run's session name or this caller's address.
role_is_self() {
    local coord preds rc
    if [ "$CHANGE_BY" = "$1" ] || [ "$CHANGE_BY" = "$SESSION" ]; then return 0; fi
    if [ -n "$CALLER_NAME" ] && [ "$CHANGE_BY" = "$CALLER_NAME" ]; then return 0; fi
    coord=$(jq -r '[.[] | select(.key == "coordinator") | .value][0] // ""' <<< "$ROWS")
    if [ -n "$coord" ] && [ "$CHANGE_BY" = "$coord" ]; then return 0; fi
    if [ -n "${2:-}" ]; then
        preds=$(bash "$HERE/state-read.sh" --predecessors --workspace "$2" --session "$1" < /dev/null 2> "$T_ERR")
    else
        preds=$(bash "$HERE/state-read.sh" --predecessors --session "$1" < /dev/null 2> "$T_ERR")
    fi
    rc=$?
    [ $rc -eq 0 ] || role_unread "$1" "${2:-}" "$rc" "$preds"
    grep -qxF -e "$CHANGE_BY" <<< "$preds"
}
# role_decide <run> [<workspace>]: the role this start gives the run it
# continues, or its refusal. With no --role it is the recorded one ("" for a
# role-less record, which the caller asks about). A --role for a role-less
# record is its first; the recorded one again changes nothing; any other is a
# change, refused unless the change flags name an intervention from above.
# The change flags with the recorded role, or with a role-less record, change
# nothing.
role_decide() {
    local addr cause=
    ROLE_RUN=$1
    read_rows "$1" "${2:-}"
    ROLE_REC=$(jq -r '[.[] | select(.key == "role") | .value][0] // ""' <<< "$ROWS")
    ROLE_REPORTS=$(jq -r '[.[] | select(.key == "reports-to") | .value][0] // ""' <<< "$ROWS")
    ROLE_FIRST=0 ROLE_FROM=
    if [ -z "$ROLE" ]; then ROLE_OUT=$ROLE_REC; return 0; fi
    ROLE_OUT=$ROLE
    if [ -z "$ROLE_REC" ]; then ROLE_FIRST=1; return 0; fi
    [ "$ROLE_REC" != "$ROLE" ] || return 0
    [ -n "$CHANGE_SOURCE" ] || role_refuse role-mismatch role_mismatch
    # The address half of `<name> at <address>`; the name half is free text
    # and never matched.
    addr=$(sed -n 's/^.* at \([^ ][^ ]*\)$/\1/p' <<< "$ROLE_REPORTS")
    if role_is_self "$1" "${2:-}"; then cause=role_change_self
    elif [ "$CHANGE_SOURCE" = person ] && [ "$HAVE_DISPATCHER" -gt 0 ]; then cause=role_change_brief_person
    elif [ "$CHANGE_SOURCE" = dispatcher ] && [ -z "$addr" ]; then cause=role_change_no_address
    elif [ "$CHANGE_SOURCE" = dispatcher ] && [ "$CHANGE_BY" != "$addr" ]; then cause=role_change_not_reports_to
    fi
    [ -z "$cause" ] || role_refuse role-change-refused "$cause"
    ROLE_FROM=$ROLE_REC
}
# role_write <run>: the row the decision left, written into <run> through the
# set-once writer: an accepted change with --intervention, by the name the
# change gives; a first role by ROLE_BY. Nothing to write returns 0.
role_write() {
    if [ -n "$ROLE_FROM" ]; then
        bash "$HERE/state-stored-set.sh" --session "$1" --run role "$ROLE_OUT" --by "$CHANGE_BY" \
            --intervention "$CHANGE_SOURCE" < /dev/null > /dev/null 2> "$T_ERR"
    elif [ "$ROLE_FIRST" = 1 ]; then
        bash "$HERE/state-stored-set.sh" --session "$1" --run role "$ROLE_OUT" --by "$ROLE_BY" < /dev/null > /dev/null 2> "$T_ERR"
    fi
}
# role_write_or_stop <run> <what comes next>: role_write, and a write that
# fails stops the start before its result lines.
role_write_or_stop() {
    role_write "$1" && return 0
    echo "failed=role_write"
    echo "coordinate-open: $1's role row ($ROLE_OUT) wasn't written: $(tr -s '\t\n' '  ' < "$T_ERR" | head -c 400); $2" >&2
    exit 1
}
# role_lines: role=, and for an accepted change role_changed_from=, with the
# change's name and source for predecessor_carry on a carried rotation.
role_lines() {
    [ -n "$ROLE_OUT" ] || return 0
    echo "role=$ROLE_OUT"
    [ -n "$ROLE_FROM" ] || return 0
    echo "role_changed_from=$ROLE_FROM"
    guide role-changed
    [ "$CARRIED_ROTATION" = 0 ] || printf 'role_change_by=%s\nrole_change_source=%s\n' "$CHANGE_BY" "$CHANGE_SOURCE"
}
# takes_over <run> <action> <code>: the start takes the candidate over (takeover_check's
# branches, read without writing): it is fenced by this session's own
# takeover, cut short, or another session drives it and it would be resumed,
# or carried though it was handed to this session (handed_here).
# A run continuing a predecessor this session fenced is this session's own
# takeover, finished or finishing, so it isn't taken over.
takes_over() {
    local p
    fence_of "$1"
    if [ -n "$FENCE" ]; then [ -n "$CALLER" ] && [ "$FENCE_ACTOR" = "$CALLER" ]; return; fi
    [ -n "$CALLER" ] || return 1
    if [ "${3:-}" != several-live ] && handed_here "$1" && [ "$(meta_field "$1" driver)" != "$CALLER" ]; then return 0; fi
    [ "$2" = resume ] || return 1
    p=$(pred_of "$1")
    if [ -n "$p" ]; then
        fence_of "$p"
        if [ "$FENCE_BY" = "$1" ] && [ "$FENCE_ACTOR" = "$CALLER" ]; then return 1; fi
    fi
    driven_by_another "$1"
}

# The import: the session another workspace ran, from the bucket (PRD R14).
# The name, a live run of the scope, and a source whose template this plugin
# can't drive (judged where the source is, when its structure can be read
# there) are refused before koto runs; koto's own refusals are printed with
# its code and leave no session; then the imported copy must be a run this
# plugin can continue, and record/host takes
# the source's facts, so every report up names them for the next import. On
# koto 0.32.0 and later the copy is then taken over, the predecessor of a new
# run as in a takeover on one host (takeover above); on an older koto it is
# resumed as it is.
if [ -n "$IMPORT" ]; then
    guide import
    [[ $IMPORT =~ ^coordinate-$SLUG-[0-9]{8}T[0-9]{6}Z$ ]] \
        || refuse_import session-name "$IMPORT is not a run of $SLUG (coordinate-$SLUG-<YYYYMMDDTHHMMSSZ>)"
    not_self "$IMPORT"
    TAKES_OVER= IMPORTED_SAID=
    import_takes_over && TAKES_OVER=1
    COMPILED=$("$KOTO" template compile "$TEMPLATE" 2>/dev/null </dev/null) || COMPILED=
    SHIPPED=$(basename -- "$COMPILED" .json)
    [[ $SHIPPED =~ ^[0-9a-f]{64}$ ]] || { echo "failed=template_compile"; echo "coordinate-open: the shipped template didn't compile; nothing was imported" >&2; exit 1; }
    if [ -n "$TAKES_OVER" ]; then
        # The takeover records this session as the new run's driver, so a
        # caller with no Claude session id can't make it.
        [ -n "$CALLER" ] || refuse_import session-id \
            "an import takes the run over, recording this Claude session as its driver, and this session has no Claude session id (CLAUDE_CODE_SESSION_ID); nothing was imported"
        # A copy already here and fenced is this import's takeover run before:
        # this session's own is resumed when it finished, and finished under
        # the fence's name when it was cut short after the fence; another
        # session's is refused.
        if "$KOTO" status "$IMPORT" < /dev/null > /dev/null 2>&1; then
            fence_of "$IMPORT"
            if [ -n "$FENCE" ]; then
                [ "$FENCE_ACTOR" = "$CALLER" ] || refuse_takeover taken-over \
                    "$IMPORT was imported here and taken over by $FENCE_BY from another Claude session; nothing was written"
                not_self "$FENCE_BY"
                IMPORT_SUCC=$FENCE_BY
                FINISHED=
                if [ "$(meta_field "$IMPORT_SUCC" driver)" = "$CALLER" ] && [ "$(meta_field "$IMPORT_SUCC" takeover_done)" = true ]; then FINISHED=1; fi
                # The role, checked first on the run this branch continues:
                # after a finished import the successor, whose row holds any
                # change the first run accepted; after one cut short the
                # successor once its takeover wrote a role row, and the copy
                # otherwise. A refusal ends with the role_import_copy row.
                if [ -n "$ROLE" ]; then
                    ROLE_IMPORT_COPY=1
                    if [ -n "$FINISHED" ]; then role_decide "$IMPORT_SUCC"
                    elif "$KOTO" status "$IMPORT_SUCC" < /dev/null > /dev/null 2>&1 \
                        && read_rows "$IMPORT_SUCC" && jq -e 'any(.[]; .key == "role")' <<< "$ROWS" > /dev/null 2>&1; then
                        role_decide "$IMPORT_SUCC"
                    else role_decide "$IMPORT"
                    fi
                fi
                if [ -n "$FINISHED" ]; then
                    role_write_or_stop "$IMPORT_SUCC" "run the same import again to resume $IMPORT_SUCC"
                    fleet_ensure "$IMPORT_SUCC" "$IMPORT"
                    printf 'outcome=resumed\nresumed=1\nsession=%s\n' "$IMPORT_SUCC"
                    aside_lines "$IMPORT_SUCC"
                    compat_guide "$IMPORT_SUCC"
                    role_lines
                    link_route "$IMPORT_SUCC" "$IMPORT"
                    brief_record "$IMPORT_SUCC"
                    rules_record "$IMPORT_SUCC"
                    exit 0
                fi
                printf 'imported=%s\n' "$IMPORT"
                guide import-legs
                IMPORTED_SAID=1
                takeover "$IMPORT" "$IMPORT_SUCC"
            fi
        fi
    fi
    # The import's own target is the one live run it may find: koto keeps it
    # after `import_unmarked`, and the same import run again only marks the
    # source.
    LIVE=$(bash "$HERE/coord-log.sh" live-session --scope-slug "$SLUG" --all 2>/dev/null)
    case $? in
        0) [ "$LIVE" = "$IMPORT" ] || refuse_import session-live "a run of $SLUG is live on this host ($(printf '%s' "$LIVE" | tr '\n' ' ')); an import would make two" ;;
        1) ;;
        *) echo "failed=live_sessions"; echo "coordinate-open: could not list the live runs of $SLUG" >&2; exit 1 ;;
    esac
    # The role, given --role, checked before koto session import (PRD R5), so
    # a refused import lands nothing: no copy here, no migration marker on the
    # source, which still takes writes. A copy of this import already here,
    # known by the koto/imported-from record koto writes into every copy, is
    # the run (its row holds any change an older koto's import accepted);
    # otherwise the source is read where it is (state-read.sh --workspace).
    # With no --role nothing is read: the recorded role rides the copy.
    if [ -n "$ROLE" ]; then
        IMPORTED_FROM=
        if KEYS=$("$KOTO" context list "$IMPORT" --prefix koto/imported-from < /dev/null 2> /dev/null) \
            && jq -e 'index("koto/imported-from") != null' <<< "$KEYS" > /dev/null 2>&1; then
            IMPORTED_FROM=$("$KOTO" context get "$IMPORT" koto/imported-from < /dev/null 2> /dev/null | jq -r '.from_session // empty' 2> /dev/null)
        fi
        if [ -n "$IMPORTED_FROM" ] && [ "$IMPORTED_FROM" = "$IMPORT" ]; then
            ROLE_IMPORT_COPY=1
            role_decide "$IMPORT"
        else
            role_decide "$IMPORT" "$FROM"
        fi
    fi
    # The template, judged where the source is before koto copies anything
    # (shirabe#1941): once koto has imported the run the source is marked
    # migrated, so a refusal after the import leaves nothing where it was.
    # The source's template hash comes from `koto --workspace W status`; equal
    # to the shipped one it is driven as is. Otherwise its structure is judged
    # by fingerprint, from the compiled copy in this host's cache when koto
    # has that hash, else from the template_fingerprint the source's
    # record/meta keeps (state-read.sh --meta --workspace). A fingerprint the
    # compat table doesn't list at the shipped compat number is refused here.
    # With no fingerprint to judge (no record/meta, a read koto refuses, the
    # local backend) koto's import runs as before, and the check after it
    # stays the backstop. A copy already on this host is a repeated import:
    # koto copies nothing new, and that check judges the copy itself. The
    # copy is known by the koto/imported-from record koto writes into it, as
    # in the role check above, not by `koto status`, which on a host holding
    # both workspaces finds the source itself.
    PRE_JUDGED= PRE_COPY=
    if KEYS=$("$KOTO" context list "$IMPORT" --prefix koto/imported-from < /dev/null 2> /dev/null) \
        && jq -e 'index("koto/imported-from") != null' <<< "$KEYS" > /dev/null 2>&1 \
        && [ "$("$KOTO" context get "$IMPORT" koto/imported-from < /dev/null 2> /dev/null | jq -r '.from_session // empty' 2> /dev/null)" = "$IMPORT" ]; then
        PRE_COPY=1
    fi
    if [ -z "$PRE_COPY" ]; then
        SRC_HASH=$("$KOTO" --workspace "$FROM" status "$IMPORT" < /dev/null 2> /dev/null | jq -r '.template_hash // empty' 2> /dev/null) || SRC_HASH=
        if [[ $SRC_HASH =~ ^[0-9a-f]{64}$ ]] && [ "$SRC_HASH" = "$SHIPPED" ]; then
            PRE_JUDGED=1
        else
            SRC_FP=
            SRC_COMPILED="$(dirname -- "$COMPILED")/$SRC_HASH.json"
            if [[ $SRC_HASH =~ ^[0-9a-f]{64}$ ]] && [ -r "$SRC_COMPILED" ]; then
                SRC_FP=$(bash "$HERE/template-fingerprint.sh" "$SRC_COMPILED" 2> /dev/null) || SRC_FP=
            fi
            if [ -z "$SRC_FP" ]; then
                SRC_FP=$(bash "$HERE/state-read.sh" --meta --workspace "$FROM" --session "$IMPORT" < /dev/null 2> /dev/null \
                    | jq -r 'objects | .template_fingerprint // empty | strings' 2> /dev/null) || SRC_FP=
            fi
            if [[ $SRC_FP =~ ^[0-9a-f]{64}$ ]]; then
                PRE_JUDGED=1
                if ! PRE_LINE=$(bash "$HERE/coord-log.sh" compat --fingerprint "$SRC_FP" 2> /dev/null); then
                    read -r RUN_COMPAT SHIP_COMPAT _ <<EOF
$PRE_LINE
EOF
                    refuse_import template-incompatible \
                        "$IMPORT was compiled from coordinate.md at compat ${RUN_COMPAT:--} (template ${SRC_HASH:-unknown}); this plugin ships compat ${SHIP_COMPAT:--} (template $SHIPPED), so it can't drive the run; nothing was imported and the source still takes writes, and a plain start carries its record into a new run"
                fi
            fi
        fi
    fi
    DIR=$(mktemp -d "${TMPDIR:-/tmp}/coordinate-import.XXXXXX") || usage "could not make a scratch directory"
    set -- session import "$IMPORT" --from "$FROM"
    [ -z "$TRUST" ] || set -- "$@" --trust-template
    "$KOTO" "$@" </dev/null > "$DIR/out" 2> "$DIR/err"
    RC=$?
    if [ $RC -ne 0 ]; then
        CODE=$(jq -r '.error.code // empty' "$DIR/out" 2>/dev/null)
        [[ $CODE =~ ^[a-z_]+$ ]] || CODE=import_failed
        TEXT=$(awk -F'\t' -v c="$CODE" '$1 == c { print $2; exit }' "$WORDING")
        [ -n "$TEXT" ] || TEXT=$(jq -r '.error.message // empty' "$DIR/out" 2>/dev/null | head -c 400)
        # A template this host lacks, whose structure couldn't be judged
        # before the import: --trust-template gets the run here, but whether
        # this plugin can drive it is still to be judged once it is.
        if [ "$CODE" = import_template_unavailable ] && [ -z "$PRE_JUDGED" ]; then
            TEXT="$TEXT The source's template couldn't be judged before the import, so the compat check still lies ahead: an imported run on a template this plugin can't drive is refused then, and stays on this host."
        fi
        echo "refused=$CODE"
        # Only the refusal that names --trust-template says what it trusts.
        [ "$CODE" != import_template_unavailable ] || guide import-template
        echo "coordinate-open: koto refused the import: ${TEXT:-exit $RC}" >&2
        rm -rf "$DIR"
        # koto's exit 1 is a read, push or marker failure worth retrying;
        # everything else it refuses is exit 2, as this script's own refusals.
        [ $RC -eq 1 ] && exit 1
        exit 2
    fi
    rm -rf "$DIR"
    # koto has imported it by now: a refusal below leaves it on this host, the
    # only copy (the source is marked migrated), and a plain start here carries
    # its record into a new run on this host's template and plugin, all but
    # session-source's, which holds no session-store record to carry.
    HASH=$(bash "$HERE/coord-log.sh" template-hash --session "$IMPORT" 2>/dev/null)
    # The template: the shipped one, or one the compat table beside it lists
    # at the shipped compat number (coord-log.sh compat), so a change to
    # directive text alone no longer stops an import.
    if [ "$HASH" != "$SHIPPED" ] && ! bash "$HERE/coord-log.sh" compat --session "$IMPORT" >/dev/null 2>&1; then
        read -r RUN_COMPAT SHIP_COMPAT _ <<EOF
$(compat_line "$IMPORT")
EOF
        refuse_import template-incompatible \
            "$IMPORT was compiled from coordinate.md at compat ${RUN_COMPAT:--} (template ${HASH:-unknown}); this plugin ships compat ${SHIP_COMPAT:--} (template $SHIPPED), so it can't drive the run; it stays on this host, and a plain start carries its record into a new run"
    fi
    # The plugin root, for a resume only: a takeover opens the new run with
    # this plugin's root and template, so where the copy was opened from
    # doesn't matter to it. A run opened from another plugin root, whose
    # template lets koto rebind it, is re-attached with this one before
    # provenance runs.
    if [ -z "$TAKES_OVER" ]; then
        ROOTS=$(bash "$HERE/coord-log.sh" plugin-root --session "$IMPORT" 2>/dev/null) || ROOTS=
        RUN_ROOT=
        [ -n "$ROOTS" ] && RUN_ROOT=$(printf '%s' "$ROOTS" | jq -r '.root')
        # A root that no longer exists on this host is another plugin's: cd's
        # complaint about it says nothing the comparison doesn't.
        if [ -n "$ROOTS" ] && [ "$(printf '%s' "$ROOTS" | jq -r '.rebind')" = true ] \
            && [ "$(cd "$RUN_ROOT" 2>/dev/null && pwd -P)" != "$(cd "$PLUGIN_ROOT" && pwd -P)" ]; then
            rebind_root "$IMPORT" || refuse_import session-provenance \
                "$IMPORT's plugin root couldn't be moved to this host's; it stays on this host, and a plain start carries its record into a new run"
        fi
        bash "$HERE/coord-log.sh" provenance --session "$IMPORT" >/dev/null 2>&1 || refuse_import session-provenance \
            "$IMPORT wasn't opened from this host's plugin (its plugin root differs); it stays on this host, and a plain start carries its record into a new run"
    fi
    [ "$("$KOTO" context get "$IMPORT" coord/source.json < /dev/null 2>/dev/null | jq -r '.source // empty' 2>/dev/null)" = session ] \
        || refuse_import session-source "$IMPORT's find didn't record the session; it holds no record to continue"
    # A run moved with `koto next --to` refuses every write, so it isn't one to
    # continue either (the resume candidate's own last check).
    bash "$HERE/coord-log.sh" directed-since --session "$IMPORT" --from 0 > /dev/null 2>&1
    case $? in
        0) ;;
        1) refuse_import session-directed "$IMPORT has a directed transition in its log; it stays on this host, and a plain start carries its record into a new run" ;;
        *) import_unfinished directed_read "$IMPORT's log couldn't be read for directed transitions" ;;
    esac
    # record/host, on the copy an older koto resumes, which passed provenance
    # above. A copy taken over is never written: its plugin root is the
    # source host's, so the record writers refuse it, and finish_takeover
    # writes record/host on the new run instead. The copy an older koto resumes
    # keeps the source's record/meta, whose driver, or with none its
    # coordinator row, names the source's session, so the writers' driver
    # check would refuse record/host and every write after it from here. This
    # session is recorded as the copy's driver first, as a takeover records
    # the new run's; with no caller id nothing is recorded, and the check
    # passes such a caller anyway.
    if [ -z "$TAKES_OVER" ] && [ -n "$CALLER" ] && [ "$(meta_field "$IMPORT" driver)" != "$CALLER" ]; then
        meta_set "$IMPORT" '.driver = $c' --arg c "$CALLER" \
            || import_unfinished host_facts "record/host wasn't written on $IMPORT: its record/meta, naming this session as its driver, wasn't written"
    fi
    [ -n "$TAKES_OVER" ] || host_facts "$IMPORT" "$IMPORT"
    printf 'imported=%s\n' "$IMPORT"
    guide import-legs
    IMPORTED_SAID=1
    # The copy is the predecessor: the takeover fences it, carries its record
    # and legs into a new run, writes the import's record/host there and
    # prints the takeover's result
    # (finish_takeover). The new run opens at the template's first state, so
    # it reconciles here from its first tick and needs no `moved` tick. The
    # source refuses every write already, and koto follows its migration to
    # the copy's successor, so its next tick is refused session_superseded
    # naming the new run.
    [ -z "$TAKES_OVER" ] || takeover "$IMPORT"
    # An older koto's import is a resume of the copy: its role row is written
    # as a resume writes it, before the result lines.
    role_write_or_stop "$IMPORT" "$IMPORT is imported here; run the same import again to write it"
    fleet_ensure "$IMPORT"
    printf 'resumed=1\nsession=%s\n' "$IMPORT"
    compat_guide "$IMPORT"
    role_lines
    link_route "$IMPORT"
    # The run reconciles again on this host.
    moved_lines "$IMPORT"
    brief_record "$IMPORT"
    rules_record "$IMPORT"
    exit 0
fi

# The record lives in a run's session on this host, so a start first looks
# here for the scope's run that holds it
# (docs/designs/DESIGN-coordinator-session-record.md, Decision 6; PRD R12).
# state-read.sh --candidate decides, against the shipped template's hash:
# resume keeps that run (no new session, no cancel, and the run keeps its
# stamp); carry opens a new run below and copies its record/ and legs/ keys in;
# none opens a new run, a fresh start. At discipline scope the window rule decides
# first (rs_resume_candidate): a start inside the newest rotation's window is a
# restart of that rotation, resumed or carried as above, and a start after it
# ended (by date, or by closing) opens the next rotation as a new run, whose find
# carries the predecessor.
CARRY_FROM=
# HELD: the new run holds a record once the start is done (a carry, or the
# legacy importer's import), so the start writes its rules digests.
HELD=0
# FRESH: no session here holds the scope's record (the candidate names none).
# Only a fresh start asks the legacy importer.
FRESH=0
if [ "$SCOPE" = roadmap ] || [ "$SCOPE" = discipline ]; then
    COMPILED=$("$KOTO" template compile "$TEMPLATE" 2>/dev/null </dev/null) || COMPILED=
    SHIPPED=$(basename -- "$COMPILED" .json)
    [[ $SHIPPED =~ ^[0-9a-f]{64}$ ]] || { echo "failed=template_compile"; echo "coordinate-open: the shipped template didn't compile; nothing was opened" >&2; exit 1; }
    CAND=$(bash "$HERE/state-read.sh" --candidate --scope "$SCOPE" --name "$NAME" --hash "$SHIPPED" 2>/dev/null) \
        || { echo "failed=resume_candidate"; echo "coordinate-open: could not read this host's runs of $SLUG; nothing was opened" >&2; exit 1; }
    [ "$(printf '%s' "$CAND" | jq -r '.session // empty')" = "" ] && FRESH=1
    ACTION=$(printf '%s' "$CAND" | jq -r '.action')
    OLD=$(printf '%s' "$CAND" | jq -r '.session // empty')
    # The successor OLD is dispatching right now may be this session, started
    # before OLD kept its id. A resume takes OLD over without the id; any
    # other action turns on it, so it is waited for and the candidate read
    # again.
    if [ -n "$OLD" ] && [ "$ACTION" != resume ] && [ "$ACTION" != unreadable ] \
        && [ "$HAVE_DISPATCHER" -gt 0 ] && [ "$DISPATCHER" = "$OLD" ] && await_handed "$OLD"; then
        CAND=$(bash "$HERE/state-read.sh" --candidate --scope "$SCOPE" --name "$NAME" --hash "$SHIPPED" 2>/dev/null) \
            || { echo "failed=resume_candidate"; echo "coordinate-open: could not read this host's runs of $SLUG; nothing was opened" >&2; exit 1; }
        ACTION=$(printf '%s' "$CAND" | jq -r '.action')
        OLD=$(printf '%s' "$CAND" | jq -r '.session // empty')
    fi
    # A run of the scope koto wouldn't list keys of, newer than every holder:
    # it may hold the record, so a start never opens an empty run past it.
    if [ "$ACTION" = unreadable ]; then
        [ "$(printf '%s' "$CAND" | jq -r '.code // empty')" = bound-elsewhere ] && refuse_bound "$OLD" "nothing was opened"
        echo "refused=candidate-unreadable"
        guide handover
        echo "coordinate-open: $OLD may hold $SLUG's record, but koto couldn't list its keys from here ($(printf '%s' "$CAND" | jq -r '.reason')); nothing was opened. Make it readable here, then start again" >&2
        exit 2
    fi
    # A named predecessor (--continues) must be the scope's newest member: the
    # run the candidate names, one that holds the record.
    if [ -n "$NAMED" ]; then
        [[ $NAMED =~ ^coordinate-$SLUG-[0-9]{8}T[0-9]{6}Z$ ]] \
            || refuse_takeover not-newest-member "$NAMED is not a run of $SLUG (coordinate-$SLUG-<YYYYMMDDTHHMMSSZ>); nothing was written"
        { [ -n "$OLD" ] && [ "$ACTION" != none ]; } \
            || refuse_takeover not-newest-member "$NAMED isn't the newest member of an unfinished run of $SLUG: no run of it here holds a record to continue; nothing was written"
        [ "$NAMED" = "$OLD" ] \
            || refuse_takeover not-newest-member "$NAMED isn't the newest member of $SLUG's run, $OLD is; name it, or name none; nothing was written"
    fi
    # A dispatcher that names the candidate is a successor's brief, whose
    # dispatcher is the predecessor it continues: accepted when the start
    # takes the candidate over (a takeover, or this session's own one cut
    # short), and refused on a resume or a carry of it, where the run would
    # be its own dispatcher. A dispatcher naming the new run is refused on
    # every path (not_self below and in takeover).
    if [ -n "$OLD" ] && [ "$ACTION" != none ] && [ "$HAVE_DISPATCHER" -gt 0 ] && [ "$DISPATCHER" = "$OLD" ] \
        && ! takes_over "$OLD" "$ACTION" "$(printf '%s' "$CAND" | jq -r '.code // empty')"; then
        # Said before the advice below, which would carry the finished run.
        if [ "$ACTION" = carry ] && finished_without "$OLD"; then refuse_finished "$OLD"; fi
        guide dispatched-self
        usage "--dispatched-by names $OLD, which this start resumes or carries rather than takes over, so the run would be its own dispatcher; start again without --dispatched-by (a carry joins the new run to $OLD itself)"
    fi
    # The role (Decision 1), after the candidate's refusals and before
    # takeover_check, the rebind, koto init or a carry: the role of the run
    # this start continues, or, at discipline scope, of the ended rotation the
    # new run's find carries (a candidate with action none and a session). At
    # roadmap scope a candidate with action none (its find never recorded the
    # session) isn't carried, so the start is a new run's. With no role to go
    # on, the start is asked, before anything is written.
    if [ -n "$OLD" ] && [ "$ACTION" != none ]; then
        role_decide "$OLD"
    elif [ -n "$OLD" ] && [ "$SCOPE" = discipline ]; then
        CARRIED_ROTATION=1
        role_decide "$OLD"
    fi
    [ -n "$ROLE_OUT" ] || role_ask
    # The takeover decision (takeover_check exits on a takeover, a finished
    # interrupted one, or a refusal). It comes before any rebind: the takeover
    # passes this plugin root to the new run itself, and a run this session
    # doesn't drive is never written.
    if [ -n "$OLD" ] && [ "$ACTION" != none ]; then
        takeover_check "$OLD" "$ACTION" "$(printf '%s' "$CAND" | jq -r '.code // empty')"
    fi
    case "$ACTION" in
        resume)
            # A run from another plugin root is re-attached with this one
            # first; a refused attach carries it instead, as before.
            if [ "$(printf '%s' "$CAND" | jq -r '.rebind // false')" = true ] && ! rebind_root "$OLD"; then
                CAND=$(printf '%s' "$CAND" | jq -c '.action = "carry" | .reason = "its plugin root couldn'"'"'t be moved to this plugin'"'"'s"')
            fi
        ;;
    esac
    case "$(printf '%s' "$CAND" | jq -r '.action')" in
        resume)
            [ "$(printf '%s' "$MAPPED" | jq '.pairs | length')" -eq 0 ] \
                || echo "coordinate-open: $OLD is resumed with the settings it opened with; the ones given here are not applied" >&2
            # A role-less record's first row, or an accepted change, before
            # the result lines: a write that fails resumes nothing.
            role_write_or_stop "$OLD" "nothing was resumed; start again"
            # The caller on the run's session list; a resume leaves the
            # lineage as it is and writes no ledger note. A write that
            # fails is said and the resume goes on: the next start writes it.
            chain_set "$OLD" '{}' resume \
                || echo "coordinate-open: $OLD's record/meta run chain (sessions, lineage) wasn't written; the next start writes it" >&2
            fleet_ensure "$OLD"
            printf 'outcome=resumed\nresumed=1\nsession=%s\n' "$OLD"
            aside_lines "$OLD"
            bind_leg "$OLD"
            compat_guide "$OLD"
            role_lines
            link_route "$OLD"
            brief_record "$OLD"
            rules_record "$OLD"
            exit 0 ;;
        carry) CARRY_FROM=$(printf '%s' "$CAND" | jq -r '.session')
               echo "coordinate-open: carrying $CARRY_FROM into a new run: $(printf '%s' "$CAND" | jq -r '.reason')" >&2 ;;
    esac
fi

not_self "$SESSION"
DIR=$(bash "$KOTO_OPEN" --alloc-dir) || usage "could not allocate a vars directory"
printf '%s' "$MAPPED" | jq -c --arg scope "$SCOPE" --arg root "$PLUGIN_ROOT" --argjson extra "$EXTRA" \
    '[["SCOPE", $scope]] + .pairs + $extra + [["PLUGIN_ROOT", $root]]' > "$DIR/coordinate-vars.json"
if [ -n "$LEG" ]; then
    OUT=$(bash "$KOTO_OPEN" "$SESSION" "$TEMPLATE" "$DIR/coordinate-vars.json" --attach-live --koto-leg "$LEG" --wording "$WORDING")
else
    OUT=$(bash "$KOTO_OPEN" "$SESSION" "$TEMPLATE" "$DIR/coordinate-vars.json" --wording "$WORDING")
fi
RC=$?
[ -n "$OUT" ] && printf '%s\n' "$OUT"
[ $RC -eq 0 ] || exit $RC

# cancel_others: cancel, never clean up, every live run of this scope but the
# new one (coord-log.sh live-session --all, the scan every write script's check
# makes), so its log stays readable. Only once the new run is open, so a
# refused invocation leaves the live run alone, and on a carry only once the
# carry has landed, so one cut short leaves its source as it was.
#
# A run imported to another host isn't listed (koto says it migrated), and one
# imported after the listing refuses the cancel as session_migrated (on
# stdout), as it refuses every write: it isn't live here either, so it is left
# as it is.
#
# handing_over_ended <run>: <run> is the discipline rotation that dispatched
# this session as its successor from rotation_end (coord/successor_id is this
# session's Claude id, its reasoning written), and it reached a terminal state
# within SHIRABE_HANDOVER_WAIT_SECS (default 60): dispatch-worker.sh ends it
# right after the launch, from its own directory, so a start that comes
# first waits for that rather than cancelling the run that dispatched it.
# Still at rotation_end after the wait, it is cancelled as before.
handing_over_ended() {
    local st waited=0 limit=${SHIRABE_HANDOVER_WAIT_SECS:-60}
    [ "$SCOPE" = discipline ] && [ -n "$CALLER" ] || return 1
    [ "$("$KOTO" context get "$1" coord/successor_id < /dev/null 2> /dev/null)" = "$CALLER" ] || return 1
    "$KOTO" context exists "$1" record/reasoning < /dev/null > /dev/null 2>&1 || return 1
    while :; do
        st=$("$KOTO" status "$1" < /dev/null 2> /dev/null | jq -r '.current_state // empty' 2> /dev/null)
        [ "$st" = rotation_end ] || break
        [ "$waited" -lt "$limit" ] || break
        sleep 2; waited=$((waited + 2))
    done
    case "$st" in
        done|done_succeeded) return 0 ;;
        rotation_end) echo "coordinate-open: $1 dispatched this session from rotation_end but didn't end within ${limit}s, so it is cancelled" >&2 ;;
    esac
    return 1
}
cancel_others() {
    local live id out
    live=$(bash "$HERE/coord-log.sh" live-session --scope-slug "$SLUG" --all 2>/dev/null)
    case $? in 0|1) ;; *) carry_unpoint; echo "failed=live_sessions"; echo "coordinate-open: could not list the live runs of $SLUG" >&2; exit 1 ;; esac
    # A carried run that isn't live has nothing left to cancel: its pointer
    # stands whatever happens to the other runs (carry_keep).
    case "
$live
" in *"
$CARRY_FROM
"*) ;; *) carry_keep ;; esac
    for id in $live; do
        [ "$id" = "$SESSION" ] && continue
        if handing_over_ended "$id"; then echo "ended=$id"; continue; fi
        out=$("$KOTO" cancel "$id" </dev/null) || {
            case "$out" in *session_migrated*) [ "$id" = "$CARRY_FROM" ] && carry_keep; continue ;; esac
            carry_unpoint
            echo "failed=cancel"; echo "coordinate-open: could not cancel the live run $id" >&2; exit 1
        }
        [ "$id" = "$CARRY_FROM" ] && carry_keep
        echo "cancelled=$id"
    done
}
[ -n "$CARRY_FROM" ] || cancel_others

# The carry: the previous run's record into this one, through the write core's
# checks (core_carry), as the run that now holds it writes it, then checked
# (carry_verify), and only then are the other live runs, the source among
# them, cancelled. The write guard isn't run for it: the source is still live,
# so the new run isn't yet the scope's one live run. While both are live every
# write script's guard refuses a write to either (several live sessions), which
# keeps the source still; carry_verify checks that it was. When this session's
# name reads and the source's coordinator row names anyone else, the copy
# carries this session's own coordinator row instead (core_carry's carrier),
# and the address entry a `--run coordinator` write posts is posted right after
# the copy is checked: the writers' driver check refuses a write to a run with
# no driver whose row names another session, so the row has to land with the
# copy. A post that fails is warned about and the carry stands.
if [ -n "$CARRY_FROM" ]; then
    PROG=coordinate-open SKIP_CHECKS=0 REPO=$HOST
    . "$HERE/state-common.sh"
    T=$(mktemp -d "${TMPDIR:-/tmp}/coordinate-open.XXXXXX") \
        || { "$KOTO" cancel "$SESSION" </dev/null >/dev/null; echo "failed=carry"; guide carry; echo "coordinate-open: could not make a scratch directory; $SESSION is cancelled and $CARRY_FROM untouched" >&2; exit 1; }
    trap 'rm -rf "$T" "$T_ERR"' EXIT
    . "$HERE/state-write-core.sh"
    # carry_stop <why>: the carry didn't land. The new run loses any
    # record/meta it got, so it never holds a record, and is cancelled, so it
    # isn't a second live run of the scope; the source is untouched and the
    # next start carries it again. A refusal of the source as bound to another
    # directory, in the carry's own output or in one read of the source's
    # record/meta made now (koto puts it on stdout or stderr), is
    # refused=bound-elsewhere; any other is failed=carry. That read is
    # rs_key's, which keeps koto's output for <file> in <file>, <file>.err,
    # <file>.keys and <file>.keys.err (state-read.sh), so all four are searched.
    carry_stop() {
        [ -s "$T/carry.err" ] && head -c 2000 "$T/carry.err" >&2
        core_carry_withdraw "$SESSION" \
            || echo "coordinate-open: $SESSION's record/meta couldn't be removed; remove it before starting again, or the next start carries from $SESSION" >&2
        "$KOTO" cancel "$SESSION" </dev/null >/dev/null \
            || echo "coordinate-open: $SESSION couldn't be cancelled; cancel it before starting again" >&2
        rs_key "$CARRY_FROM" record/meta "$T/probe"
        grep -q session_bound_elsewhere "$T/carry.err" "$T/probe" "$T/probe.err" "$T/probe.keys" "$T/probe.keys.err" 2>/dev/null \
            && refuse_bound "$CARRY_FROM" "$SESSION, opened to carry it, is cancelled holding no record"
        echo "failed=carry"
        guide carry
        echo "coordinate-open: $CARRY_FROM's record wasn't carried into $SESSION ($1); $SESSION is cancelled holding no record, $CARRY_FROM is untouched, and the next start carries it again" >&2
        exit 1
    }
    # carry_verify: the carry landed when every record/ and legs/ key of the
    # source, and coord/set-aside.json when it holds one, is listed in the new run (each copy's write has exited 0), the
    # new run's record/meta reads back, not pending, at the source's written
    # time, and the source's record/meta still carries that time, so nothing
    # wrote the source during the carry. A listing per prefix and one read of
    # each record/meta, rather than a read of every key on both runs: on koto's
    # cloud backend each call is a bucket round trip. Sets WHY on failure.
    carry_verify() {
        local p
        for p in record/ legs/ coord/set-aside.json; do
            rs_list "$CARRY_FROM" "$p" "$T/src-keys" && rs_list "$SESSION" "$p" "$T/new-keys" \
                || { WHY="the $p keys couldn't be listed to check the carry"; return 1; }
            jq -e --slurpfile n "$T/new-keys" 'all(.[]; . as $k | $n[0] | index($k) != null)' "$T/src-keys" > /dev/null \
                || { WHY="a $p key of $CARRY_FROM isn't in $SESSION"; return 1; }
        done
        rs_key "$SESSION" record/meta "$T/new-meta" && rs_key "$CARRY_FROM" record/meta "$T/src-meta" \
            || { WHY="record/meta couldn't be read back"; return 1; }
        jq -e --slurpfile s "$T/src-meta" '.pending == false and $s[0].pending != true and .written == $s[0].written' "$T/new-meta" > /dev/null \
            || { WHY="$CARRY_FROM's record was written during the carry"; return 1; }
    }
    # The source's run chain, read before core_carry, which writes the new
    # run's record/meta once, last: the chain goes in that write, the source's
    # sessions with the caller after them and its lineage. A source holding no
    # lineage gets the chain's first run's, walked from the source itself:
    # the new run's walk would reach the same run through the source, but
    # only once the link and the cancel below exist.
    SRC_CHAIN=$(meta_json "$CARRY_FROM" | jq -c '{sessions: (.sessions // null), lineage: (.lineage // null)}' 2> /dev/null) \
        || SRC_CHAIN='{}'
    CARRY_LIN=$(chain_lineage "$CARRY_FROM" "$SRC_CHAIN" '{}')
    CARRY_CHAIN=$(jq -cn --argjson k "$SRC_CHAIN" --arg c "$CALLER" --arg l "$CARRY_LIN" "{} | $CHAIN_FILTER" 2> /dev/null) \
        || CARRY_CHAIN='{}'
    ( core_carry "$CARRY_FROM" "$SESSION" "$CALLER_NAME" "$CARRY_CHAIN" ) > "$T/carry.out" 2> "$T/carry.err" || carry_stop "the carry stopped with exit $?"
    WHY=
    carry_verify || carry_stop "$WHY"
    CARRIER=$(sed -n 's/^carrier_row=//p' "$T/carry.out")
    if [ -n "$CARRIER" ]; then
        printf "The coordinator's address is now %s, set by %s. Nobody has been told it yet.\n" "$CARRIER" "$CARRIER" > "$T/address.txt"
        bash "$HERE/state-entry.sh" --session "$SESSION" --before-find --kind run --text-file "$T/address.txt" < /dev/null > /dev/null 2> "$T/address.err" \
            || echo "coordinate-open: $SESSION carries $CARRY_FROM with this session's coordinator row, but its entry wasn't posted ($(tr -s '\t\n' '  ' < "$T/address.err" | head -c 400)); post it with state-entry.sh --kind run: $(cat "$T/address.txt")" >&2
    fi
    echo "carried=$CARRY_FROM"
    guide carry
    aside_lines "$SESSION"
    # The recycled coordinator: the new run is joined to the run it carried
    # (join_pred: chain/parent and coord/predecessor in the new run's own
    # session), so the earlier run and the workers it dispatched stay in one
    # hierarchy with it. The earlier run is never its route: the new run's
    # route is written after session=. A failed join is said on stderr; the
    # carry stands.
    join_pred "$SESSION" "$CARRY_FROM"
    carry_point
    cancel_others
    # The run chain, once the source is cancelled so chain-start follows the
    # link to it. The carry's record/meta already holds it, so this writes
    # nothing unless the walk before the carry couldn't read the lineage and
    # this one can. A write that fails is said and the carry stands; the next
    # start writes it.
    chain_set "$SESSION" "$SRC_CHAIN" \
        || echo "coordinate-open: $SESSION carries $CARRY_FROM, but its record/meta run chain (sessions, lineage) wasn't written; the next start writes it" >&2
    # The cut ledger: core_carry copies no telemetry/ key, so a run carried
    # from an earlier one starts with an empty ledger, and a note says so.
    # Only this path writes it: a takeover carries the ledger and a resume
    # keeps its own. Written once; a note that isn't written is said.
    # Each key is absent only on exists's exit 1; an error writes no note.
    "$KOTO" context exists "$SESSION" telemetry/cuts-sent < /dev/null > "$T/ledger.out" 2> "$T/ledger.err"
    LEDGER_RC=$?
    "$KOTO" context exists "$SESSION" telemetry/ledger-note < /dev/null > "$T/ledger.out" 2> "$T/ledger.err"
    if [ "$LEDGER_RC:$?" = 1:1 ]; then
        printf '%s' "This run's cut ledger started empty when it was carried from an earlier run; cuts sent before then are not listed here." > "$T/ledger-note"
        "$KOTO" context add "$SESSION" telemetry/ledger-note --from-file "$T/ledger-note" < /dev/null > "$T/ledger.out" 2> "$T/ledger.err" \
            || echo "coordinate-open: $SESSION's ledger note wasn't written: $(tr -s '\t\n' '  ' < "$T/ledger.err" | head -c 400)" >&2
    fi
    HELD=1
    # An accepted role change, once the new run is the scope's only live run
    # (so the write guard admits it) and before session=, through the
    # before-find path (--intervention). A role-less copy's first row is left
    # to the no-role gap, filled at reconcile from the printed role=. A
    # change that isn't written leaves the carry standing under the recorded
    # role; a later start with the same flags, once this run's find has
    # recorded its store, applies it as a resume.
    if [ -n "$ROLE_FROM" ] && ! role_write "$SESSION"; then
        echo "coordinate-open: $SESSION carries $CARRY_FROM, but its role change from $ROLE_FROM to $ROLE_OUT wasn't written ($(tr -s '\t\n' '  ' < "$T_ERR" | head -c 400)); it goes on as $ROLE_FROM, and the same start again, once this run's find has recorded its store, applies the change as a resume" >&2
        ROLE_OUT=$ROLE_FROM ROLE_FROM= ROLE_WARN=1
    fi
elif [ "$FRESH" = 1 ]; then
    # A fresh start: no session here holds the scope's record (a discipline's
    # next rotation, whose ended rotation's session is here, isn't one). The legacy
    # importer (docs/designs/current/DESIGN-coordinator-record-teardown.md, "The
    # legacy importer") looks once for a coordinator record still open on
    # GitHub and, finding one, imports its state into this run before the run's
    # find reads it. Its refusal stops the start, and so does a failure part
    # way: the new run is cancelled, so it can't go on without the record's
    # state, and the next start imports again.
    IMP="$HERE/../legacy-import/import.sh"
    IMP_ERR=$(mktemp "${TMPDIR:-/tmp}/coordinate-open-import.XXXXXX") \
        || { echo "failed=import"; echo "coordinate-open: could not make a scratch file" >&2; exit 1; }
    trap 'rm -f "$IMP_ERR" "$T_ERR"' EXIT
    stop_fresh() { # stop_fresh <refused|failed> <code> <why>
        "$KOTO" cancel "$SESSION" </dev/null >/dev/null 2>&1 || echo "coordinate-open: $SESSION couldn't be cancelled; cancel it before starting again" >&2
        echo "$1=$2"; echo "coordinate-open: $3" >&2
        [ "$1" = refused ] && exit 2
        exit 1
    }
    LOOK=$(bash "$IMP" --lookup --session "$SESSION" --scope "$SCOPE" --name "$NAME" --repo "$HOST" 2> "$IMP_ERR")
    RC=$?
    # A lookup may have skipped a candidate whose author has no write access,
    # which it names on stderr; that reaches the operator whatever the lookup
    # answered (a failure's own message below quotes it too).
    if [ -s "$IMP_ERR" ]; then head -c 1000 "$IMP_ERR" >&2; fi
    case "$RC:$LOOK" in
        "0:none"|"0:resume") ;;
        "0:record "*)
            REF=${LOOK#record }
            [[ $REF =~ ^[1-9][0-9]*$ ]] || stop_fresh failed import "the legacy importer's lookup named no record number: $LOOK"
            IMPORTED=$(bash "$IMP" --session "$SESSION" --scope "$SCOPE" --name "$NAME" --repo "$HOST" --ref "$REF" 2> "$IMP_ERR")
            RC=$?
            # Any refusal (65) is the record's: a body that doesn't parse, or
            # one whose state the write core's checks refuse.
            case "$RC:$IMPORTED" in
                "0:imported=$REF "*)
                    echo "record-imported=$REF"
                    HELD=1
                    # The imported record starts the run chain: the caller
                    # and this run's own header session_id as its lineage.
                    chain_set "$SESSION" \
                        || echo "coordinate-open: $SESSION's record/meta run chain (sessions, lineage) wasn't written; the next start writes it" >&2
                    ;;
                65:*) stop_fresh refused record-unreadable \
                    "the coordinator record $HOST#$REF on GitHub can't be read into this run: $(head -c 400 "$IMP_ERR"); fix or close it, then start again" ;;
                *) stop_fresh failed import "the import of the coordinator record $HOST#$REF stopped part way (exit $RC): $(head -c 400 "$IMP_ERR"); start again to import it" ;;
            esac ;;
        "65:several "*) stop_fresh refused several \
            "$HOST holds more than one open coordinator record for this scope (${LOOK#several }); close all but one, then start again" ;;
        *) stop_fresh failed import "the legacy importer's lookup failed (exit $RC): $(head -c 400 "$IMP_ERR"); start again" ;;
    esac
fi
role_lines
if [ "$ROLE_WARN" != 0 ]; then
    echo "warning=role-change-unwritten"
    guide role-unwritten
fi
fleet_ensure "$SESSION" "$CARRY_FROM"
printf 'session=%s\n' "$SESSION"
# A new run whose brief names a run of this scope (a discipline's next
# rotation, dispatched by the rotation it follows) is joined to that run, not
# routed to it.
if [ -z "$CARRY_FROM" ] && [ "$HAVE_DISPATCHER" -eq 1 ] && own_run "$DISPATCHER"; then
    join_pred "$SESSION" "$DISPATCHER"
fi
link_route "$SESSION" "$CARRY_FROM"
# A run that holds a record takes its brief's row now; a fresh one's record
# is seeded at record_open, after this start, so the brief is stored for
# state-open.sh to record then.
if [ "$HELD" = 0 ]; then brief_store "$SESSION"; else brief_record "$SESSION"; fi
[ "$HELD" = 0 ] || rules_record "$SESSION"
exit 0
