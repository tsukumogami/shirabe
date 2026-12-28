#!/usr/bin/env bash
# teardown-pass.sh -- one teardown pass over one sealed target, and the check
# that reads its result.
#
# The coordinator's local teardown agent (references/teardown-agent.md) runs
# `run` with the session and the key seal it was handed. Its target is read
# from the session itself, through `teardown-handoff.sh read`, never taken from
# the message or an argument: the key seal it was handed is only compared with
# the one that read prints, so a stale or edited hand-off refuses.
#
# Usage:
#   teardown-pass.sh run --session <s> --keyseal <keyseal:seq:sha256>
#       In order, stopping at the first failure:
#         1. read the verdict (seal, topic, no directed transition) and match
#            the key seal;
#         2. re-read every fact: each pull request still merged at its merge
#            commit, the handoff comment still there, the job still listed
#            with its cwd still the instance path or a directory under it,
#            the same session, and still finished as
#            dc_job_finished reads it (its own state.json reads done,
#            stopped or failed, and the listing shows no live pid; the
#            listing's state isn't read), niwa still
#            listing the instance by that name and path;
#         3. read no inventory of the instance: niwa decides whether it may
#            go, at the ask under --cleanup and at `niwa destroy`'s own loss
#            scan otherwise. The template runs only `run --cleanup`; the
#            plain form, with its destroy and `claude rm` steps below, is
#            kept for the suites that exercise it;
#         4. preserve, into <archive>/<topic>-<job id>/: every
#            Claude Code project directory of the instance, whole, into
#            claude-projects/<directory name>/ (below), the job's
#            state.json, timeline.jsonl and tmp/, and every koto session
#            whose header's execution_dir is at or under the instance path or
#            the job's tmp/, and teardown.json (`{topic, instance: {name,
#            path}, job: {id, session}, removed, niwa: {dispatch_id,
#            reason}}`, written from the verdict, the dispatch id from its
#            `dispatch` line, reason `no source` or `invalid input` when
#            there is no id); each copy checked against its source's hash, a
#            MANIFEST (`<sha256> <bytes> <path>` per file), MANIFEST.sha256
#            (the MANIFEST's own digest, `<sha256>  MANIFEST`) and a README;
#            the job's tmp/ is copied without its build trees (below);
#            before those koto sessions are copied, every open question
#            they raised or that waits on one of them is carried to the
#            unit's dispatcher, this coordinator's session (<s>), with a
#            reason naming the unit's retirement (teardown-questions.sh):
#            one koto `carried` event per question, recorded in <s>, so
#            /shirabe:pending at <s> lists it waiting on <s>, still raised by
#            the worker, answerable and settleable there. A question of
#            theirs that waits on a person isn't carried: it stays on that
#            person's list, the pass names it, and one `entry` on the record
#            gives its identity and how to read the answer, since the session
#            that asked is over. koto has to list it at <s> too, so a run
#            <s> didn't dispatch is linked to it first (`koto session link`).
#            One a person has answered while no run has
#            used the answer gets an entry too, naming them. A pass that
#            runs again writes no second entry for it. The pass refuses at
#            step `questions`, naming the question, before anything is
#            removed when a carry fails, a question isn't the unit's (raised
#            and waiting outside it), its addressee can't be told, it isn't
#            on its person's list or that list can't be read, a person's
#            question can't be brought to the list at <s>, one moved while
#            the pass read it, a carry took it from a person who hasn't got
#            it back, or its entry isn't written. It refuses too, naming what
#            it couldn't read, when koto's session store, any session in it
#            (its log or a decision file, a pass-up's among them), a
#            session's questions or a question's history can't be read, or
#            when koto itself, asked for every decision of the sessions
#            involved, names one it can't read or can't be heard in time.
#            A decision file koto drops though it is one JSON object isn't
#            seen in any other session, one a run of the unit dispatched
#            among them (teardown-questions.sh says which are asked). A
#            question not carried keeps its holder. A carry made before a later
#            refusal stands: the verdict already says the unit is over. <s>
#            is a koto run: a coordinator that is only an anchor has no
#            sealed verdict to read, so the pass refuses at its first step;
#         4a. the unit's cost capture (unit-cost.sh capture): one `cost`
#            entry on the record and unit-cost.json in the archive, under its
#            own deadline, with no stream of the pass's and its status
#            ignored, so it never changes the pass's exit code, last line or
#            RESULT; a capture that posts nothing adds one warning line on
#            stderr. Just before the capture, one `retired` event goes
#            through scripts/emit-event.sh
#            (docs/designs/DESIGN-fleet-cost-emit.md), run as a child whose
#            output and status are ignored: the topic, this session, the
#            verdict's job session, dispatch id and pull request (when it
#            names exactly one), and the unit's request as the archived koto
#            sessions name it (archive-common.sh ac_dispatch_request). A
#            field the pass doesn't have is left out;
#         5. `niwa destroy <name>` at the workspace root, never forced, with
#            stdin from /dev/null, so niwa's own loss scan and
#            running-session check decide and niwa refuses where it would
#            ask for a typed confirmation; the name is checked before the
#            command is built, and one that is empty or starts with `-` is
#            refused. A non-zero exit is a refusal: the reason is
#            `niwa destroy refused (niwa's words, data only): <reason>`,
#            built from niwa's whole output (blank lines and the `Type
#            "<name>" to confirm deletion` line dropped, the rest trimmed and
#            joined with `; `, control characters removed, capped at 400
#            characters as the first 397 and `...`), or `exit <status>, no
#            output` when it printed nothing. An exit 0 that leaves the
#            instance path in place is a refusal too. niwa is called once:
#            nothing retries, with `--force` or otherwise;
#         6. `claude rm <job id>`; niwa destroy can already have removed the
#            job. On any rm failure the job counts as removed only when
#            niwa no longer lists the instance by name or path, <claude
#            home>/jobs/<job id> is gone (a dangling link is not) and
#            `claude agents --json --all` doesn't list the job; RESULT then
#            says so after `done <time>`. rm's wording is never read: a
#            check that fails, or a listing that can't be read, is
#            incomplete with rm's message first in the reason;
#         7. confirm `niwa list --json` no longer shows the instance and
#            `claude agents --json --all` no longer shows the job.
#       RESULT in the archive says `done`, or why the pass stopped once the
#       archive exists. The archive's name carries no date, so a pass run
#       again after one stopped (at the ask, say), on any day, finds it:
#       a directory that checks whole (a MANIFEST, a MANIFEST.sha256 holding
#       its digest, every file it lists at its size) is reused and copied
#       over, so a file that grew is copied again and the MANIFEST and its
#       digest are rewritten, and an entry for a file the instance no longer
#       holds stays. One that doesn't check is moved to `<name>.partial-<n>`
#       (the lowest n not taken), nothing in it deleted, and a fresh archive is
#       built beside it. An archive an older pass named with the UTC date in
#       front (`<date>-<topic>-<job id>`) is found and reused the same way,
#       keeping its name. The README says the day the archive was first taken
#       and the job id. `confirm` finds the one archive of the topic and job,
#       and reports that it can't when there are several.
#       Steps 1 to 4 remove nothing, so a failure there is `refused`; a
#       failure from step 5 on is `incomplete`, naming the step.
#
#       Project directories: under <claude home>/projects, the directory
#       named for the instance path (every character outside [A-Za-z0-9]
#       made `-`) is always taken; one named for it followed by `-` (a
#       worktree or clone under the instance) only when at least one line of
#       a .jsonl file in it carries a `cwd` at or under the instance path and
#       none carries one outside it, so a sibling instance whose name extends
#       this one's is never swept in. Each is entered with `cd -P` and its
#       physical path checked, and its files are listed with `find -type f`,
#       which never follows a symbolic link: a link is skipped, and none is
#       read through. Every link found in a project directory, a koto session
#       or the job's tmp/ is recorded in the MANIFEST as `link <sha256 of its
#       text> <path>`. The README
#       lists every directory taken, every one skipped with its reason
#       (`cwd outside the instance`, or a directory that is itself a link)
#       and every link skipped inside one. The verdict's transcript must be
#       in a directory taken, so the cost capture reads the worker's own
#       session from the archive. The pass runs under umask 077.
#
#       Build trees: the job's tmp/ is copied whole except the build output
#       a worker left in it, each tree found by what it holds, never by its
#       name alone, except node_modules: a directory holding a CACHEDIR.TAG
#       that starts with the cache-directory signature, or a .rustc_info.json
#       naming a rustc_fingerprint (a cargo target directory, whatever it is
#       named); one holding a .cargo-lock (a cargo build profile directory,
#       such as target/debug); one holding a .package-cache (a cargo home);
#       and any directory named node_modules. Only the outermost tree is left
#       out (one inside another is part of it), and no link is followed, as
#       everywhere else. tmp/ itself never is one, since the worker's scratch
#       beside it would go too: a target directory set to tmp/ itself still
#       loses its profile directories, by their .cargo-lock, while a cargo
#       home set to tmp/ itself is archived whole. Each one left out is a line
#       of SKIPPED, `<bytes> <marker> job/tmp/<path>`, its bytes the sum of
#       its regular files' sizes; SKIPPED is in the MANIFEST and the README
#       lists the trees. It is a file of its own, not a field of
#       teardown.json, whose shape unit-cost.sh reads: a tmp/ with no build
#       tree gets no SKIPPED and no README line, so its archive is what it was
#       before trees were left out.
#
#       Removed mode, when the verdict says `removed yes` (the unit was torn
#       down outside the pass; teardown-handoff.sh): the instance name is
#       `-` and the job line may be `job -`. Step 2 checks the pull requests
#       and the handoff comment as above, then that the worker is gone as
#       worker-join.sh reads it for the cap count (wj_liveness over the
#       record's holding, live or unknown refusing), its instance directory
#       is off the disk (wj_instance_dirs finds none and the path isn't a
#       directory), no Claude Code job paired with it is still running
#       (wj_jobs_clear; a jobs read that fails refuses too), niwa lists no
#       instance at the path and Claude Code lists no job there (a listing
#       that can't be read refuses); there is no job or instance to
#       re-read and step 3 is skipped. Step 4 preserves what survives (the
#       project directories, as above, and koto sessions by
#       execution_dir), 4a captures as above, and RESULT says done: steps 5
#       to 7 never run, so the pass has no path to `niwa destroy` or `claude
#       rm`. With `job -` no Claude Code session survived: nothing is
#       archived or posted, but the open questions of the koto sessions found
#       under the instance path are carried and recorded as in step 4 and
#       refuse the pass the same way; the retired event is sent without a
#       request, and the last line still says done. A koto session that ran
#       only in the job's `tmp/` can't be found then: the job's id is gone.
#
#       A removed verdict may say `handoff none` (shirabe#1529): the worker
#       was gone before it wrote a handoff comment, and the seal checked
#       that it is over. Only a removed verdict may say so; a stopped one
#       refuses. Step 2 then has no comment to re-read, and before the pass
#       says done, with or without an archive, it appends one `entry` to the
#       record through state-entry.sh saying the teardown closed without a
#       handoff comment and why (the instance by its directory name, the
#       worker's session or that none survived, each pull request by number
#       and merge commit). An entry that isn't written refuses, so RESULT
#       never says done without it. The README's Handoff line says none.
#
#       Such a verdict may also say `pr none` (shirabe#1833): the worker was
#       torn down outside the run before any pull request of it merged. It
#       stands only as the verdict's one pr line, beside `removed yes` and
#       `handoff none`; anywhere else it refuses, and a verdict with no pr
#       line at all still refuses. Step 2 then has no pull request to
#       re-read, the retired event carries none, the README's Merged pull
#       request line says none, and the entry says no pull request of the
#       unit merged in place of naming one.
#
#       A unit that ended with no pull request (shirabe#1075), stopped or
#       removed, has a verdict that says `pr none` beside a handoff link on
#       its issue and a `branch` line: `branch none`, or `branch <owner/repo>
#       <name>` for a branch that held nothing beyond its base. Step 2
#       re-reads the handoff comment and, for a named branch, that GitHub
#       still has it no further ahead of its default branch than none (or not
#       at all); a branch that gained a commit refuses. The rest of the pass
#       is the one its mode runs, and the README's Merged pull request line
#       says none. A branch line anywhere but beside `pr none` refuses.
#   teardown-pass.sh run --cleanup --session <s> --keyseal <keyseal:seq:sha256>
#       The same pass with niwa's own answer in place of the coordinator's
#       (docs/designs/current/DESIGN-coordinator-teardown-question.md): steps 1, 2, 4
#       and 4a are as above, and steps 5 to
#       7 become one ask, teardown-ask.sh, which asks niwa's removal question
#       first (`niwa reap --verdict-only --json`) and runs `niwa cleanup --json`
#       only when that question answers removed; it reads the removed, held or
#       could-not-check answer, from the question when that is not removed.
#       Cleanup is never run after a held or could-not-check question answer.
#       Removed (exit 0)
#       is confirmed against both listings, and RESULT says done. Could-not-
#       check (11) ends the pass `incomplete at ask`, exit 5, the unit left
#       live and asked again on a later pass; a defect (12) ends it `incomplete
#       at ask`, exit 2, with its entry already on the record.
#       Before the first ask, unit-files.sh adds the files the unit's pull
#       requests carry to coord/unit_files/<topic>, the list an act that has to
#       commit uncommitted work reads.
#       A held answer (10), from the question or from the cleanup's own
#       refusal, is put on the record by teardown-ask.sh, naming
#       each held item (a question's held checks become items with a repository
#       and branch where niwa's evidence names them), and gets one round of acts (teardown-act.sh: a release
#       on a merged pull request's proof, a push to the URL the unit's row
#       recorded, a commit of uncommitted work first, or `niwa stop` on the
#       unit's own session; nothing for an item the coordinator didn't cause
#       or a unit whose dispatch id niwa's listing doesn't match) and then one
#       more ask (the question again, and cleanup only if it then answers
#       removed), never a third. That answer ends the act: removed is
#       confirmed as above, and when no act ran, or none succeeded, the pass
#       ends `incomplete at ask` (exit 2) naming the items, without a second
#       ask. An act that could not read what a clone holds (teardown-act.sh
#       exit 5) ends it `incomplete at ask`, exit 5, as a could-not-check:
#       nothing more is done, nothing is removed, and the unit is asked again
#       on a later pass. Like niwa's could-not-check this is bounded: the third
#       such pass in a row writes one `Teardown defect:` entry and ends
#       incomplete, exit 2 (coord/teardown_unchecked/<unit>.json holds the
#       count; a pass that ends removed or kept resets it). A second held answer after the acts goes on to the accounting
#       (account_and_discard): each held item gets a reason or none. A commits
#       item has one when its pull request, read again from GitHub, merged at
#       the verdict's commit and its head is the branch's head (the merged
#       diff carries the item's changes, a squash included); an untracked file
#       or a stash has one when the unit's record (coord/unit_files/<topic>)
#       names no deliverable for it. That list must have been refreshed by
#       this pass and be readable: when it wasn't (unit-files.sh failed) or
#       can't be read, no untracked file or stash is called scratch, and the
#       pass ends `incomplete at ask`, exit 5, as a could-not-check, with
#       nothing discarded, counted toward the same three as above. With a reason for every item the accounting
#       is a `Teardown accounting:` entry and coord/teardown_judgment.json, the
#       unpushed commits are bundled into <archive>/bundles/<repo>.bundle, and
#       niwa is asked with --discard-unpushed (lineage and bundles checked by
#       teardown-ask.sh: a lineage mismatch is exit 13 there and asks nothing,
#       and the pass ends incomplete at ask, exit 2). Any item with no reason:
#       nothing is discarded, one `Teardown kept:` entry names each, and the
#       pass ends `kept at ask` with exit 4, the unit on disk. A forced ask
#       that is refused or leaves items, a third consecutive could-not-check,
#       and a defect already on the record for the same answer end incomplete
#       (exit 2) after one `Teardown defect:` entry per unit and cause. A worker whose job is still running at step 2 is live:
#       the pass records that, exits 3 and asks niwa nothing.
#       A verdict that says `job -` beside a named instance (Claude Code
#       lists no job for it: the worker's session was removed by hand) is
#       run only with --cleanup. Nothing is archived; the open questions of
#       its koto sessions are carried and recorded first, as in step 4 of
#       `run`, then the ask goes ahead and niwa decides, so the answer is
#       removed (its agent entry `already-gone`) or held, with the unpushed
#       commit named, as for any other unit. A job listed in the instance by
#       then refuses the pass.
#       `niwa destroy` and `claude rm` are never run. With a removed verdict
#       the flag changes nothing: that pass removes nothing.
#   teardown-pass.sh confirm --session <s>
#       The teardown_confirm state's default action: reads the verdict the
#       same way, both listings, and the archive (RESULT says done, the
#       MANIFEST's digest is the one MANIFEST.sha256 records, and every
#       MANIFEST file is present at its size; the full hash check is run's),
#       and prints, sealed to this visit, `teardown-confirmed` or
#       `teardown-incomplete`, the reason in context key
#       coord/teardown_confirm.json and on stderr. For a removed verdict it
#       also checks Claude Code lists no job at the path, and with `job -`
#       it confirms without an archive, since none was made. The sizes come
#       from one listing of the archive, never a process per file, and that
#       read has its own deadline inside koto's 30-second action bound: an
#       archive it can't finish is `teardown-incomplete`, never a state left
#       timing out.
#   teardown-pass.sh check --session <s> --topic <topic>
#       confirm's reads for one topic's verdict, asked by state-holding.sh
#       --retire before it drops a holding once its teardown pass is
#       done: one the pass tore down itself (shirabe#1148) or one torn down
#       outside it, `removed yes` (shirabe#1593). The verdict must name
#       <topic>; then the same listings and archive checks as confirm. It stores no context key and seals nothing, so it can be
#       asked at destroy, before teardown_confirm runs. Prints one line,
#       `teardown-pass: teardown-confirmed: <why>` or `teardown-pass:
#       teardown-incomplete: <why>`. A confirmed removed verdict's <why>
#       starts `removed outside the run: `, which state-holding.sh --retire
#       reads to retire a holding whose row was never marked merged and to
#       record that the teardown was not the run's own (shirabe#1196); a
#       `pr none` verdict gets the same marker, so a holding whose worker
#       was removed before anything merged retires too (shirabe#1833). Any
#       confirmed `pr none` verdict's <why> ends `; no pull request of it
#       merged`, followed by `; handoff <url>` when it has a link, which
#       --retire reads to retire a holding that ended with no pull request
#       and to give the link as its leg's rationale (shirabe#1075). Only
#       this run's own pass archive is read: an archive someone else left
#       when they tore the unit down is not, so a removed verdict still needs
#       the pass.
#
# Output (run): progress lines, then one last line `teardown-pass: done
# <archive>`, `teardown-pass: refused: <why>`, `teardown-pass: incomplete at
# <step>: <why>` or, with --cleanup, `teardown-pass: live: <why>`. File contents are never printed, only paths and hashes.
#
# Exit codes (run): 0 done; 1 refused, nothing removed; 2 incomplete, after
# the destroy began (with --cleanup: the ask or a later step ended with a
# defect, a lineage that didn't match, or a failed step); 3 live (--cleanup
# only: the worker's job is still running, so a record entry says so, niwa is
# not asked and nothing is archived); 4 kept (--cleanup only: a held item has
# no reason to be discarded, the unit stays on disk with a `Teardown kept:`
# finding); 5 asked again later (--cleanup only: niwa could not check the
# instance and the third consecutive could-not-check is not yet reached, or
# an act could not read what a clone holds (teardown-act.sh exit 5); the
# unit is left live); 64 usage. An incomplete destroy, niwa's refusal among
# them, leaves the instance and the job in place. (confirm): 0 a verdict
# printed; 2 a read or the seal failed; 64 usage. (check): 0 confirmed; 1 not confirmed; 2 a
# listing couldn't be read; 64 usage.
#
# Environment: NIWA, CLAUDE_CLI, GH and KOTO name the tools (tests);
# TEARDOWN_CLAUDE_HOME (default $HOME/.claude), TEARDOWN_KOTO_SESSIONS (default
# $HOME/.koto/sessions), TEARDOWN_ARCHIVE_DIR (default
# ${XDG_DATA_HOME:-$HOME/.local/share}/teardown-archive), TEARDOWN_FETCH_SECS
# (each GitHub read's bound, default 8), TEARDOWN_CAPTURE_SECS (the cost
# capture's bound, default 120), TEARDOWN_LIST_SECS (each
# read of koto in teardown-questions.sh, default 60, at most 110) and
# TEARDOWN_READS_SECS (all its reads before the first write, default 300, at
# most 540; above either maximum every pass refuses), TEARDOWN_CONFIRM_SECS (confirm's archive
# read's bound, default 15), KOTO_REQUESTS (koto's request store, default
# $HOME/.koto/requests, where the retired event's request is looked up).
# bash 3.2.
set -uo pipefail

PROG=teardown-pass
HERE=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=dispatch-common.sh
. "$HERE/dispatch-common.sh"
# The collection it shares with the capture after a removal.
# shellcheck source=archive-common.sh
. "$HERE/archive-common.sh"
# Whether a removed unit's worker is gone, as the cap count reads it.
# shellcheck source=worker-join.sh
declare -F wj_open >/dev/null || . "$HERE/worker-join.sh"

KOTO="${KOTO:-koto}"
GH="${GH:-gh}"
NIWA="${NIWA:-niwa}"
CLAUDE_CLI="${CLAUDE_CLI:-claude}"
CLAUDE_HOME="${TEARDOWN_CLAUDE_HOME:-$HOME/.claude}"
# The jobs worker-join.sh pairs with the worker are this Claude home's.
DC_CLAUDE_HOME=$CLAUDE_HOME
KOTO_SESSIONS="${TEARDOWN_KOTO_SESSIONS:-$HOME/.koto/sessions}"
ARCHIVE_ROOT="${TEARDOWN_ARCHIVE_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/teardown-archive}"
FETCH_SECS="${TEARDOWN_FETCH_SECS:-8}"
CAPTURE_SECS="${TEARDOWN_CAPTURE_SECS:-120}"
# confirm's archive read gets half of koto's 30-second action bound; the
# listings, the RESULT read and the MANIFEST digest before it get the rest.
CONFIRM_SECS="${TEARDOWN_CONFIRM_SECS:-15}"
# The repository's one event helper, found from this script's own directory;
# nothing in the environment names another.
EMIT="$HERE/../../../scripts/emit-event.sh"

usage() { sed -n '/^# Usage:/,/^# Output (run)/p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 64; }

MODE="${1:-}"
[ $# -gt 0 ] && shift
SESSION="" WANT_KS="" WANT_TOPIC="" CLEANUP=0
while [ $# -gt 0 ]; do
    case "$1" in
        --session) [ $# -ge 2 ] || usage; SESSION="$2"; shift 2 ;;
        --keyseal) [ $# -ge 2 ] || usage; WANT_KS="$2"; shift 2 ;;
        --topic) [ $# -ge 2 ] || usage; WANT_TOPIC="$2"; shift 2 ;;
        --cleanup) CLEANUP=1; shift ;;
        *) usage ;;
    esac
done
case "$MODE" in
    run) [ -n "$WANT_KS" ] && [ -z "$WANT_TOPIC" ] || usage ;;
    confirm) [ -z "$WANT_KS" ] && [ -z "$WANT_TOPIC" ] && [ "$CLEANUP" = 0 ] || usage ;;
    check) [ -z "$WANT_KS" ] && [ "$CLEANUP" = 0 ] && dc_valid_topic "$WANT_TOPIC" || usage ;;
    *) usage ;;
esac
[ -n "$SESSION" ] || usage
# Everything the pass writes (the archive, its scratch files) is the user's
# alone: the archive holds whole project directories, tool results included.
umask 077

T=$(mktemp -d "${TMPDIR:-/tmp}/teardown-pass.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT

sha256() { ac_sha256; }
say() { printf '%s: %s\n' "$PROG" "$*"; }
STEP=read
ARCH=""
refused() { say "refused: $*"; [ -n "$ARCH" ] && [ -d "$ARCH" ] && printf 'refused at %s: %s\n' "$STEP" "$*" >"$ARCH/RESULT"; exit 1; }
incomplete() { say "incomplete at $STEP: $*"; [ -n "$ARCH" ] && printf 'incomplete at %s: %s\n' "$STEP" "$*" >"$ARCH/RESULT"; exit 2; }

# ---------------------------------------------------------------------------
# The verdict, through the one reader; sets TOPIC, INAME, IPATH, JOB, SID, TR,
# HANDOFF, PRS (one `owner/repo#n sha` per line, empty for `pr none`) and KS.
# Returns 1 with the reason in $T/why when it doesn't stand.
read_verdict() {
    local v rc
    v=$(bash "$HERE/teardown-handoff.sh" read --session "$SESSION" 2>"$T/why")
    rc=$?
    [ "$rc" = 0 ] || { [ -s "$T/why" ] || echo "the verdict can't be read" >"$T/why"; return 1; }
    TOPIC=$(sed -n '/^topic /{s///p;q;}' <<<"$v")
    INAME=$(sed -n '/^instance \([^ ]*\) .*/{s//\1/p;q;}' <<<"$v")
    IPATH=$(sed -n '/^instance [^ ]* /{s///p;q;}' <<<"$v")
    JOB=$(sed -n '/^job \([^ ]*\) .*/{s//\1/p;q;}' <<<"$v")
    SID=$(sed -n '/^job [^ ]* /{s///p;q;}' <<<"$v")
    TR=$(sed -n '/^transcript /{s///p;q;}' <<<"$v")
    HANDOFF=$(sed -n '/^handoff /{s///p;q;}' <<<"$v")
    PRS=$(printf '%s\n' "$v" | sed -n 's/^pr //p')
    DISPATCH=$(sed -n '/^dispatch /{s///p;q;}' <<<"$v")
    KS=$(printf '%s\n' "$v" | sed -n 's/^keyseal //p' | tail -1)
    # Removed mode: the verdict says the unit was torn down outside the pass.
    # Only beside `removed yes` may the instance name be `-`, and then the name
    # must be `-`: nothing is destroyed, so no name is ever built into a
    # command. `job -` stands beside either kind of verdict: for a removed one
    # no session survived, and for one whose instance is still there (a worker
    # whose Claude session was removed by hand) Claude Code lists no job for
    # it. Such a unit is torn down by the one ask alone, so the pass runs it
    # only with --cleanup (checked at the run's start).
    REMOVED=0 NOJOB=0 PR_NONE=0
    grep -qx 'removed yes' <<<"$v" && REMOVED=1
    if [ "$REMOVED" = 1 ]; then
        [ "$INAME" = - ] || { echo "a removed verdict names an instance [$INAME]; it must be -" >"$T/why"; return 1; }
    fi
    grep -qx 'job -' <<<"$v" && { NOJOB=1 JOB="" SID=""; }
    # `pr none`: nothing of the unit merged. It stands only as the one pr
    # line, either beside `removed yes` and `handoff none` (shirabe#1833),
    # or beside a handoff link and a `branch` line, for a unit that ended
    # with no pull request (shirabe#1075); then there is no pull request to
    # re-read, archive or name, and PRS is empty.
    BRANCH_LINE=$(sed -n '/^branch /{s///p;q;}' <<<"$v")
    if grep -qx 'none' <<<"$PRS"; then
        if [ "$(printf '%s\n' "$PRS" | grep -c .)" != 1 ]; then
            echo "a pr none line stands only as the verdict's one pr line" >"$T/why"; return 1
        fi
        if [ "$HANDOFF" = none ]; then
            [ "$REMOVED" = 1 ] || { echo "a pr none line with handoff none stands only in a removed verdict" >"$T/why"; return 1; }
        else
            [ -n "$BRANCH_LINE" ] || { echo "a pr none line beside a handoff link needs the verdict's branch line" >"$T/why"; return 1; }
        fi
        PRS=""
        PR_NONE=1
    elif [ -n "$BRANCH_LINE" ]; then
        echo "a branch line stands only beside pr none" >"$T/why"; return 1
    fi
    # The branch the pass reads again: `none`, or `<owner/repo> <name>`.
    BR_REPO="" BR_NAME=""
    if [ -n "$BRANCH_LINE" ] && [ "$BRANCH_LINE" != none ]; then
        BR_REPO=${BRANCH_LINE%% *} BR_NAME=${BRANCH_LINE#* }
        grep -Eq '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$' <<<"$BR_REPO" && dc_valid_branch "$BR_NAME" \
            || { echo "the verdict's branch line is not <owner/repo> <branch>" >"$T/why"; return 1; }
    fi
    # `handoff none` (shirabe#1529): the worker was gone before it could
    # write a handoff comment, which only a unit removed outside the pass can
    # say.
    if [ "$HANDOFF" = none ] && [ "$REMOVED" = 0 ]; then
        echo "a verdict without a handoff link is not a removed teardown" >"$T/why"; return 1
    fi
    # The fields the commands are built from are checked here, whatever the
    # verdict says: an empty or odd name never reaches niwa or claude.
    dc_valid_topic "$TOPIC" || { echo "the verdict's topic is not a dispatch topic" >"$T/why"; return 1; }
    if [ "$REMOVED" = 0 ]; then
        grep -Eq '^[A-Za-z0-9][A-Za-z0-9._+-]*$' <<<"$INAME" || { echo "the verdict's instance name is not a plain name" >"$T/why"; return 1; }
    fi
    case "$IPATH" in /*) ;; *) echo "the verdict's instance path is not absolute" >"$T/why"; return 1 ;; esac
    if [ "$NOJOB" = 0 ]; then
        grep -Eq '^[0-9a-f]{6,64}$' <<<"$JOB" || { echo "the verdict's job id is not a job id" >"$T/why"; return 1; }
        grep -Eq '^[0-9a-f][0-9a-f-]{7,63}$' <<<"$SID" || { echo "the verdict's session id is not a session id" >"$T/why"; return 1; }
    fi
    [ -n "$PRS" ] || [ "$PR_NONE" = 1 ] || { echo "the verdict names no merged pull request" >"$T/why"; return 1; }
    return 0
}

niwa_list() { (cd "$ROOT" && "$NIWA" list --json); }
agents() { "$CLAUDE_CLI" agents --json --all; }
# destroy_reason <output file> <exit status>: niwa's whole output as one
# line of data. niwa quotes branch names, stash subjects and repository names
# from the worker's instance, so its words are carried, never acted on:
# blank lines and the typed-confirmation prompt dropped, the rest joined with
# `; `, every control character removed, capped at 400 characters.
destroy_reason() {
    local r
    r=$(awk '/^[[:space:]]*$/ { next }
             /^[[:space:]]*Type ".*" to confirm deletion/ { next }
             { sub(/^[[:space:]]+/, ""); sub(/[[:space:]]+$/, "")
               printf "%s%s", (n++ ? "; " : ""), $0 }' "$1" | LC_ALL=C tr -d '\000-\037\177')
    if [ -z "$r" ]; then
        printf 'exit %s, no output' "$2"
    elif [ "${#r}" -gt 400 ]; then
        printf '%s...' "${r:0:397}"
    else
        printf '%s' "$r"
    fi
}

# ---------------------------------------------------------------------------
# archive_whole <archive>: 0 when every MANIFEST line's file is in the
# archive at its size (a `link` line names no file and is skipped); 1 with the
# first that isn't on stdout; 2 when the archive can't be listed, 3 when the
# join can't run, the cause on stderr. One listing of every file's size (find
# never follows a link, so a link is no file) and one awk over it and the
# MANIFEST: no process per file, whatever the archive holds. It writes
# $T/sizes, the checks' scratch.
# shellcheck disable=SC2329 # run through dc_with_deadline's "$@"
archive_whole() {
    local st
    # wc -c takes a regular file's size from fstat on GNU and BSD alike,
    # and is on the restricted PATH the tests run under, which stat isn't.
    # Each batch prints `<padding><bytes> ./<path>` per file and, past
    # one file, a `<bytes> total` line no path collides with.
    (cd "$1" && find . -type f -exec wc -c {} +) >"$T/sizes" || return 2
    # Each MANIFEST line is `<sha256> <bytes> <path>`; a path may hold
    # spaces, so both inputs split at their leading fields only.
    awk '
        FILENAME == ARGV[1] { sub(/^ +/, ""); i = index($0, " "); size[substr($0, i + 1)] = substr($0, 1, i - 1); next }
        /^link / { next }
        {
            rel = $0
            if (!sub(/^[^ ]+ [^ ]+ /, "", rel) || rel == "") next
            if (!(("./" rel) in size)) { print rel " is missing from the archive"; bad = 1; exit }
            if (size["./" rel] != $2) { print rel " in the archive is not the size the MANIFEST records"; bad = 1; exit }
        }
        END { exit bad }
    ' "$T/sizes" "$1/MANIFEST"
    st=$?
    [ "$st" -le 1 ] && return "$st"
    return 3
}

# archive_check <archive>: 0 when the directory is a whole archive: a
# MANIFEST, the MANIFEST.sha256 recording its digest, and every file the
# MANIFEST lists present at its size. 1 with the reason in $T/why. The run
# reads an earlier pass's directory with it; confirm has its own deadline.
archive_check() {
    [ -s "$1/MANIFEST" ] || { echo "it has no MANIFEST" >"$T/why"; return 1; }
    [ -s "$1/MANIFEST.sha256" ] || { echo "it has no MANIFEST.sha256" >"$T/why"; return 1; }
    [ "$(sha256 <"$1/MANIFEST")" = "$(cut -d' ' -f1 "$1/MANIFEST.sha256")" ] \
        || { echo "its MANIFEST is not the one recorded in MANIFEST.sha256" >"$T/why"; return 1; }
    archive_whole "$1" >"$T/whole" 2>"$T/whole.err"
    case $? in
        0) return 0 ;;
        1) head -1 "$T/whole" >"$T/why" ;;
        *) echo "its files could not be checked" >"$T/why" ;;
    esac
    return 1
}

# find_archives: every archive directory of this topic and job under the
# archive root, one path per line: the one the pass names now,
# <topic>-<job>, and those an earlier pass named with a UTC date in front. A
# name with anything after the job id (`.partial-<n>`) is neither.
find_archives() {
    if [ -d "$ARCHIVE_ROOT/$TOPIC-$JOB" ] || [ -L "$ARCHIVE_ROOT/$TOPIC-$JOB" ]; then printf '%s\n' "$ARCHIVE_ROOT/$TOPIC-$JOB"; fi
    ls -d "$ARCHIVE_ROOT"/[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]-"$TOPIC-$JOB" 2>/dev/null
    return 0
}

# ---------------------------------------------------------------------------
if [ "$MODE" = confirm ] || [ "$MODE" = check ]; then
    # verdict <word> <why>: confirm stores the reason and seals the word;
    # check stores and seals nothing, and answers by its exit code.
    verdict() {
        local word=$1 why=$2
        if [ "$MODE" = check ]; then
            say "$word: $why"
            [ "$word" = teardown-confirmed ] && exit 0
            exit 1
        fi
        jq -nc --arg v "$word" --arg w "$why" --arg a "${ARCH:-}" '{verdict: $v, reason: $w, archive: $a}' >"$T/detail.json"
        "$KOTO" context add "$SESSION" coord/teardown_confirm.json --from-file "$T/detail.json" >/dev/null \
            || { say "cannot store the detail"; exit 2; }
        [ "$word" = teardown-confirmed ] || say "$why" >&2
        bash "$DC_COORD_LOG" seal --session "$SESSION" --state teardown_confirm --token "$word" || { say "cannot seal the verdict"; exit 2; }
        exit 0
    }
    read_verdict || verdict teardown-incomplete "$(cat "$T/why")"
    if [ "$MODE" = check ]; then
        [ "$TOPIC" = "$WANT_TOPIC" ] || verdict teardown-incomplete "the verdict is for $TOPIC, not $WANT_TOPIC"
    fi
    ROOT=$(dc_workspace_root) || verdict teardown-incomplete "no workspace root found"
    NL=$(niwa_list) || { say "niwa list could not be read"; exit 2; }
    printf '%s' "$NL" | jq -e --arg n "$INAME" --arg p "$IPATH" 'type == "array" and (any(.[]; .name == $n or .path == $p) | not)' >/dev/null \
        || verdict teardown-incomplete "niwa still lists $INAME"
    AG=$(agents) || { say "claude agents could not be read"; exit 2; }
    if [ "$NOJOB" = 1 ]; then
        # No job was ever listed for the instance: none may be listed in it now.
        printf '%s' "$AG" | jq -e --arg p "$IPATH" "$DC_JQ_IN_DIR"'type == "array" and (any(.[]; .cwd | in_dir($p)) | not)' >/dev/null \
            || verdict teardown-incomplete "claude agents lists a job in $IPATH"
    else
        printf '%s' "$AG" | jq -e --arg j "$JOB" 'type == "array" and (any(.[]; .id == $j) | not)' >/dev/null \
            || verdict teardown-incomplete "claude agents still lists job $JOB"
    fi
    # A `pr none` verdict's reason ends saying so, which state-holding.sh
    # --retire reads to say the pull request had not merged and to retire a
    # holding that ended with no pull request: the row alone can't tell,
    # since one merged outside the land path is never marked merged
    # (shirabe#1833, shirabe#1075). With a handoff link it adds `; handoff
    # <url>`, the link --retire gives as a leg's rationale.
    NOMERGE=""
    if [ "$PR_NONE" = 1 ]; then
        NOMERGE="; no pull request of it merged"
        [ "$HANDOFF" != none ] && NOMERGE="$NOMERGE; handoff $HANDOFF"
    fi
    if [ "$REMOVED" = 1 ]; then
        printf '%s' "$AG" | jq -e --arg p "$IPATH" "$DC_JQ_IN_DIR"'any(.[]; .cwd | in_dir($p)) | not' >/dev/null \
            || verdict teardown-incomplete "claude agents lists a job in $IPATH"
        # No Claude Code session survived the removal: there was nothing to archive. The
        # reason's prefix is the marker state-holding.sh --retire reads.
        [ "$NOJOB" = 1 ] && verdict teardown-confirmed "removed outside the run: the unit was removed outside the pass and no Claude Code session of it survived to archive$NOMERGE"
    fi
    # An instance that stood with no Claude Code job (its session was removed
    # by hand) has nothing to archive and is gone: niwa removed it.
    [ "$NOJOB" = 1 ] && [ "$REMOVED" = 0 ] && verdict teardown-confirmed "the instance is gone; it had no Claude Code job, so nothing was archived$NOMERGE"
    find_archives >"$T/arch"
    [ "$(wc -l <"$T/arch" | tr -d ' ')" = 1 ] || verdict teardown-incomplete "no single archive for $TOPIC and job $JOB under $ARCHIVE_ROOT; only this run's own teardown pass archive is read, an archive left by a teardown outside the run is not, and a removed verdict still needs the pass"
    ARCH=$(cat "$T/arch")
    [ ! -L "$ARCH" ] || verdict teardown-incomplete "the archive is a symbolic link"
    case "$(head -1 "$ARCH/RESULT" 2>/dev/null)" in done*) ;; *) verdict teardown-incomplete "the archive's RESULT doesn't say done" ;; esac
    [ -s "$ARCH/MANIFEST" ] || verdict teardown-incomplete "the archive has no MANIFEST"
    # The MANIFEST is the one the pass wrote once every copy matched its
    # source: its digest is the one the pass recorded beside it.
    [ -s "$ARCH/MANIFEST.sha256" ] || verdict teardown-incomplete "the archive has no MANIFEST.sha256"
    [ "$(sha256 <"$ARCH/MANIFEST")" = "$(cut -d' ' -f1 "$ARCH/MANIFEST.sha256")" ] \
        || verdict teardown-incomplete "the archive's MANIFEST is not the one the pass recorded"
    # Every file it lists is in the archive at its size, read under a
    # deadline inside koto's 30-second command bound: past it the archive is
    # not confirmed, never left holding the state.
    dc_with_deadline "$CONFIRM_SECS" dc_tree archive_whole "$ARCH" >"$T/whole" 2>"$T/whole.err"
    rc=$?
    err=$(grep . "$T/whole.err" | tail -n 1 | cut -c1-200)
    case $rc in
        0) ;;
        1) verdict teardown-incomplete "$(head -1 "$T/whole")" ;;
        124) verdict teardown-incomplete "the archive's files could not be checked within $CONFIRM_SECS seconds" ;;
        2) verdict teardown-incomplete "the archive's files could not be listed${err:+: $err}" ;;
        *) verdict teardown-incomplete "the archive's sizes could not be checked (status $rc)${err:+: $err}" ;;
    esac
    # A removed verdict's reason carries the marker state-holding.sh --retire
    # reads, and keeps the words the ordinary one ends with.
    [ "$REMOVED" = 1 ] && verdict teardown-confirmed "removed outside the run: the instance and the job were already gone, and the run's removed pass archived what survived; the archive is whole$NOMERGE"
    verdict teardown-confirmed "the instance and the job are gone and the archive is whole$NOMERGE"
fi

# ---------------------------------------------------------------------------
# run
say "reading the verdict"
read_verdict || refused "$(cat "$T/why")"
[ "$KS" = "$WANT_KS" ] || refused "the key seal handed over is not the session's current verdict"
# A verdict with no job beside a named instance has no job to remove: only the
# one ask can tear it down.
[ "$NOJOB" = 0 ] || [ "$REMOVED" = 1 ] || [ "$CLEANUP" = 1 ] || refused "a verdict with no job is torn down only with --cleanup"
ROOT=$(dc_workspace_root) || refused "no workspace root found"

STEP=facts
say "re-reading the facts for $TOPIC"
while read -r ref sha; do
    [ -n "$ref" ] || continue
    repo=${ref%#*} n=${ref##*#}
    out=$(dc_with_deadline "$FETCH_SECS" "$GH" pr view "$n" --repo "$repo" --json state,mergeCommit 2>"$T/gh.err") \
        || refused "$ref could not be read: $(tail -1 "$T/gh.err")"
    printf '%s' "$out" | jq -e --arg s "$sha" '.state == "MERGED" and (.mergeCommit.oid // "") == $s' >/dev/null \
        || refused "$ref is not merged at $sha"
done <<EOF
$PRS
EOF
# A removed verdict with `handoff none` has no comment to re-read; the entry
# appended before the pass says done stands in for it.
if [ "$HANDOFF" != none ]; then
    cid=${HANDOFF##*#issuecomment-}
    hrepo=${HANDOFF#https://github.com/}; hrepo=$(printf '%s' "$hrepo" | cut -d/ -f1-2)
    grep -Eq '^[1-9][0-9]*$' <<<"$cid" || refused "the handoff link is not a comment link"
    out=$(dc_with_deadline "$FETCH_SECS" "$GH" api "repos/$hrepo/issues/comments/$cid" 2>"$T/gh.err") \
        || refused "the handoff comment could not be read: $(tail -1 "$T/gh.err")"
    printf '%s' "$out" | jq -e '(.body // "") | test("[^[:space:]]")' >/dev/null || refused "the handoff comment is gone or empty"
fi
# A unit that ended with no pull request (shirabe#1075): its branch, when the
# verdict names one, still holds nothing beyond its base.
if [ -n "$BR_NAME" ]; then
    ahead=$(dc_branch_ahead "$FETCH_SECS" "$BR_REPO" "$BR_NAME" 2>"$T/gh.err") \
        || refused "the branch $BR_NAME in $BR_REPO could not be read: $(tail -1 "$T/gh.err")"
    case "$ahead" in
        absent | 0) ;;
        *) refused "the branch $BR_NAME in $BR_REPO now holds $ahead commits beyond its default branch" ;;
    esac
fi
if [ "$REMOVED" = 1 ]; then
    # Removed mode: the unit is already gone. Check that it is (neither
    # listing names it; a listing that can't be read refuses), then preserve
    # what survives. There is no job to check and no instance to read,
    # and nothing below this branch destroys or removes anything.
    # Whether the worker is gone is worker-join.sh's answer, as the seal read
    # it: live or unknown refuses, and gone still needs the instance
    # directory off the disk and no paired Claude Code job running here.
    wj_open "$T" || refused "the niwa listing step could not be opened"
    rows=$(dc_record_list "$SESSION" 2>/dev/null) || rows='[]'
    HOLD=$(wj_holding_of "$TOPIC" "$rows")
    live=$(wj_liveness "$HOLD" "$(wj_claimed_of "$TOPIC" "$rows")") || refused "the holding for $TOPIC can't be read against niwa's listing"
    case "$(printf '%s' "$live" | jq -r '.liveness // ""')" in
        gone) ;;
        live) refused "niwa lists an instance for $TOPIC ($(printf '%s' "$live" | jq -r '.row | "session \(.session_name // "-"), instance \(.name // "-")"'))" ;;
        *) refused "whether the worker of $TOPIC is gone can't be told from niwa's listing ($(printf '%s' "$live" | jq -r '.reason // ""'))" ;;
    esac
    wj_listing "$ROOT" >/dev/null
    [ "$WJ_OUTCOME" = good ] && NL=$(cat "$WJ_LISTING") || refused "niwa list could not be read"
    printf '%s' "$NL" | jq -e --arg p "$IPATH" 'type == "array" and (any(.[]; .path == $p) | not)' >/dev/null \
        || refused "niwa lists an instance at $IPATH"
    if dirs=$(wj_instance_dirs "$HOLD"); then
        refused "niwa lists no instance for $TOPIC, but its instance directory ${dirs%%$'\n'*} is still on disk"
    fi
    [ -d "$IPATH" ] && refused "niwa lists no instance for $TOPIC, but $IPATH is still on disk"
    wj_jobs_clear "$HOLD"
    case $? in
        0) ;;
        1) refused "a Claude Code job of $TOPIC's worker is still running on this host" ;;
        *) refused "the Claude Code jobs of $TOPIC's worker could not be read" ;;
    esac
    AG=$(agents) || refused "claude agents could not be read"
    printf '%s' "$AG" | jq -e --arg p "$IPATH" --arg j "$JOB" "$DC_JQ_IN_DIR"'type == "array" and (any(.[]; (.cwd | in_dir($p)) or ($j != "" and .id == $j)) | not)' >/dev/null \
        || refused "claude agents lists a job for $IPATH"
elif [ "$NOJOB" = 1 ]; then
    # The instance stands and Claude Code lists no job for it, as when the
    # worker's session was removed by hand. Only the one ask can remove it
    # (the destroy path removes the job too), and niwa decides whether the
    # instance may go. A job listed there now is not what the verdict read.
    AG=$(agents) || refused "claude agents could not be read"
    printf '%s' "$AG" | jq -e --arg p "$IPATH" "$DC_JQ_IN_DIR"'type == "array" and (any(.[]; .cwd | in_dir($p)) | not)' >/dev/null \
        || refused "claude agents lists a job for $IPATH, which the verdict says has none"
    NL=$(niwa_list) || refused "niwa list could not be read"
    printf '%s' "$NL" | jq -e --arg n "$INAME" --arg p "$IPATH" '[.[] | select(.name == $n or .path == $p)] | length == 1 and .[0].name == $n and .[0].path == $p' >/dev/null \
        || refused "niwa no longer lists $INAME at $IPATH"
else
    AG=$(agents) || refused "claude agents could not be read"
    printf '%s' "$AG" | jq -e --arg j "$JOB" --arg p "$IPATH" --arg s "$SID" \
        "$DC_JQ_IN_DIR"'[.[] | select(.id == $j)] | length == 1 and (.[0].cwd | in_dir($p)) and .[0].sessionId == $s' >/dev/null \
        || refused "job $JOB is no longer the job of $IPATH with session $SID"
    # Finished by the same reading as the verdict's: the listing's state is
    # activity on current Claude Code, so it isn't read.
    if ! WHY=$(dc_job_finished "$CLAUDE_HOME" "$JOB" "$(printf '%s' "$AG" | jq -c --arg j "$JOB" '[.[] | select(.id == $j)][0]')"); then
        # dc_job_finished fails for a worker still running (a live pid, or a
        # state file that reads working) and for a job it can't read (a bad
        # id, row or pid, a missing or unreadable state file, a state it
        # doesn't know). Only the first is live; the rest refuse as before.
        case "$WHY" in *" is still running (pid "* | *" reads working") LIVE=1 ;; *) LIVE=0 ;; esac
        if [ "$CLEANUP" = 1 ] && [ "$LIVE" = 1 ]; then
            # A worker that is still running is live, not a defect and not a
            # question: the pass records it, asks niwa nothing, archives
            # nothing and leaves the unit as it is for a later pass.
            printf 'Teardown live: the worker of %s (job %s) is still running, so the pass left instance %s and its session as they were and asked niwa nothing. It is not a defect; a later pass looks again. No question was raised.\n' \
                "$TOPIC" "$JOB" "$INAME" >"$T/live.entry"
            bash "$HERE/state-entry.sh" --session "$SESSION" --kind entry --text-file "$T/live.entry" </dev/null >"$T/live.out" 2>"$T/live.err" \
                || say "no record entry for the live unit: $(tail -n 1 "$T/live.err" | LC_ALL=C tr -d '\000-\037\177' | cut -c1-200)" >&2
            say "live: $(printf '%s' "$WHY" | LC_ALL=C tr -d '\000-\037\177' | cut -c1-300)"
            exit 3
        fi
        refused "job $JOB is no longer finished: $WHY"
    fi
    NL=$(niwa_list) || refused "niwa list could not be read"
    printf '%s' "$NL" | jq -e --arg n "$INAME" --arg p "$IPATH" '[.[] | select(.name == $n or .path == $p)] | length == 1 and .[0].name == $n and .[0].path == $p' >/dev/null \
        || refused "niwa no longer lists $INAME at $IPATH"
    # niwa's own scan decides whether the instance may go: the ask under
    # --cleanup, `niwa destroy`'s loss scan otherwise. The coordinator reads
    # no inventory of its own.
fi

# send_retired: the retired event (step 4a's), from what the pass already
# holds: the verdict, and the unit's request as the archived koto sessions
# name it (the capture's own rule: the earliest request a coordinator made),
# once there is an archive. Each field it doesn't have is left out, and the
# helper runs as a child with no stream of the pass's, its status ignored, so
# the pass's output, exit code and RESULT are the same whatever it does.
send_retired() {
    local req="" pr="" wd="" kv f
    f=()
    if [ -n "$ARCH" ] && ac_dispatch_request "$ARCH"/koto/*/ 2>/dev/null; then req=$AC_REQ; fi
    [ "$(printf '%s\n' "$PRS" | grep -c .)" = 1 ] && pr="github.com/${PRS%% *}"
    case "$DISPATCH" in '' | - | invalid) ;; *) wd=$DISPATCH ;; esac
    for kv in "unit.topic=$TOPIC" "unit.request=$req" "unit.koto_session=$SESSION" "unit.worker_session=$SID" \
        "unit.worker_dispatch=$wd" "unit.pr=$pr"; do
        [ -n "${kv#*=}" ] && f+=("$kv")
    done
    bash "$EMIT" event --scope unit-cost --kind retired --koto-dir "$ROOT" ${f[@]+"${f[@]}"} </dev/null >/dev/null 2>&1 || :
}

# no_handoff_entry: for a `handoff none` verdict, the record entry that
# stands in for the handoff link (shirabe#1529), written before the pass
# says done. It names the instance by its directory name and each pull
# request by number and merge commit, so the record's own scan finds no home
# path or repository name in it to refuse. An entry that isn't written
# refuses: the pass never says done without it.
no_handoff_entry() {
    local prs who
    [ "$HANDOFF" = none ] || return 0
    STEP=entry
    if [ -n "$SID" ]; then who="the worker's session $SID is not live"; else who="no Claude Code session of the worker survived"; fi
    if [ -n "$PRS" ]; then
        prs=$(printf '%s\n' "$PRS" | awk 'NF == 2 { n = $1; sub(/.*#/, "", n); printf "%s#%s at %s", (c++ ? ", " : ""), n, $2 }')
        printf 'Teardown of %s closed without a handoff comment: the unit was removed outside the pass, niwa lists no instance %s, Claude Code lists no job there, %s, and its pull request merged (%s). No handoff comment exists on the pull request, so this entry stands in for the link.\n' \
            "$TOPIC" "$(basename "$IPATH")" "$who" "$prs" >"$T/entry"
    else
        # `pr none` (shirabe#1833): nothing of the unit merged, so the entry
        # says so rather than naming a pull request.
        printf 'Teardown of %s closed without a handoff comment: the unit was removed outside the pass, niwa lists no instance %s, Claude Code lists no job there, %s, and no pull request of it merged. No handoff comment exists, so this entry stands in for the link.\n' \
            "$TOPIC" "$(basename "$IPATH")" "$who" >"$T/entry"
    fi
    bash "$HERE/state-entry.sh" --session "$SESSION" --kind entry --text-file "$T/entry" </dev/null >"$T/entry.out" 2>"$T/entry.err" \
        || refused "the entry standing in for the handoff link could not be written: $(tail -1 "$T/entry.err")"
    say "recorded the entry standing in for the handoff link"
}

# person_entries: one record entry per question the pass left with a person
# (the `left ... waiting on person:` lines of $T/questions.out) or found
# answered by one with the answer used by no run (the `answered` lines), so
# the coordinator acts on an answer nobody in the unit will see. The entry's
# first words hold the identity, and an entry that already starts with them is
# an earlier pass's, so a second run writes none. A question an earlier pass
# recorded while it was open needs no other entry once it's answered. An
# earlier entry that reads back empty would look like none, so the list is
# read with --refuse-empty. The person is cut out of the two sentences
# teardown-questions.sh prints, whose wording has to stay the same in both.
person_entries() {
    local l id who head first rest
    # A list that can't be written fails with 1 too, as grep does when it finds
    # nothing, so it's made first.
    : >"$T/person.left" || refused "can't write its list person.left, so the questions a person was asked can't be recorded"
    grep -E '^(left [^ ]* waiting on person:|answered )' "$T/questions.out" >"$T/person.left"
    case $? in
        0) ;;
        1) return 0 ;;
        *) refused "can't write its list person.left, so the questions a person was asked can't be recorded" ;;
    esac
    bash "$HERE/state-entry.sh" --session "$SESSION" --list --refuse-empty </dev/null >"$T/entries.json" 2>"$T/entry.err" \
        && jq -e 'type == "array"' "$T/entries.json" >/dev/null 2>>"$T/entry.err" \
        || refused "the record's entries can't be read, so the questions a person was asked can't be recorded ($(awk '{ printf "%s%s", (NR > 1 ? ", " : ""), $2 }' "$T/person.left")): $(tail -n 1 "$T/entry.err")"
    while IFS= read -r l; do
        id=${l#* }
        id=${id%% *}
        case "$l" in
            answered*)
                who=${l#*" by "}
                who=${who%": no run has used the answer"}
                head="Answered question $id, answered by $who: "
                first="Open question $id stays with "
                rest="and no run has used the answer, so this session acts on it" ;;
            *)
                who=${l#*" waiting on "}
                who=${who%": it stays there, for that person to answer, so it isn't carried"}
                head="Open question $id stays with $who: "
                first=$head
                rest="and the session that asked is over, so this session acts on the answer" ;;
        esac
        if jq -e --arg h "$head" --arg f "$first" 'any(.[]; (.text // "") | startswith($h) or startswith($f))' "$T/entries.json" >/dev/null; then
            say "the record already names the question $id"
            continue
        fi
        printf '%sits unit, %s, is being torn down %s. Read it with: koto decisions history %s\n' \
            "$head" "$TOPIC" "$rest" "$id" >"$T/entry"
        bash "$HERE/state-entry.sh" --session "$SESSION" --kind entry --text-file "$T/entry" </dev/null >"$T/entry.out" 2>"$T/entry.err" \
            || refused "the entry for the question $id to $who could not be written: $(tail -n 1 "$T/entry.err")"
        say "recorded the question $id to $who"
    done <"$T/person.left"
}

# unread_sessions: one phrase naming the sessions of koto's store that can't
# be read whole, or a list of its own it can't write; nothing when there are
# none. A session that can't be read is one with a directory (the
# session's, or one down to koto's own files) or a log that can't be read, a
# log that doesn't start with a header, or a decision file that can't be read
# or isn't one JSON object. koto keeps those files in decisions/, in a folder
# per raiser under aimed/ (the records about another decision, a pass-up
# among them) and copies/, and gives up on a session whose packs/ can't be
# read. ac_koto_find and koto's listings skip what can't be read without a
# word, so a question there would pass for none, and one whose pass-up to a
# person is there for one that still waits on its first holder. It reads
# every session: a question raised outside the unit can wait on it. koto wants
# more of a decision file than one JSON object, and drops one that lacks it;
# teardown-questions.sh asks koto itself about the sessions involved.
unread_sessions() {
    local d f l
    for l in decisions decisions.read; do
        : >"$T/$l" || { echo "can't write its list $l"; return; }
    done
    {
        for d in "$KOTO_SESSIONS"/*/; do
            [ -d "$d" ] || continue
            l=""
            for f in "$d" "${d}ctx" "${d}ctx/koto" "${d}ctx/koto"/decisions "${d}ctx/koto"/packs \
                "${d}ctx/koto"/aimed "${d}ctx/koto"/aimed/* "${d}ctx/koto"/copies "${d}ctx/koto"/copies/*; do
                [ ! -d "$f" ] || { [ -r "$f" ] && [ -x "$f" ]; } || l=unread
            done
            if [ -n "$l" ]; then
                printf '%s\t\n' "${d%/}"
                continue
            fi
            for f in "$d"koto-*.state.jsonl; do
                l=""
                [ -f "$f" ] || continue
                { IFS= read -r l <"$f"; } 2>/dev/null
                # One that went away meanwhile is no session of the store.
                [ ! -e "$f" ] || printf '%s\t%s\n' "${d%/}" "$l"
            done
            for f in "${d}ctx/koto"/decisions/* "${d}ctx/koto"/aimed/*/* "${d}ctx/koto"/copies/*/*; do
                # One that can't be noted isn't read below, so its session
                # counts as one that can't be read.
                [ ! -f "$f" ] || printf '%s\n' "$f" >>"$T/decisions" || { printf '%s\t\n' "${d%/}"; break; }
            done
        done
        # The decision files jq reads as one object, all in one go. What is
        # left of the list is read once more, each file alone: one cut off
        # without a newline runs into the first line of the next.
        [ ! -s "$T/decisions" ] || tr '\n' '\0' <"$T/decisions" | xargs -0 jq -Rrn '
            reduce inputs as $l ({}; .[input_filename] += $l + "\n") | to_entries[]
            | select((.value | try fromjson catch null | type) == "object") | .key' >"$T/decisions.read" 2>"$T/jq.err"
        awk 'FILENAME == ARGV[1] { ok[$0]; next } !($0 in ok)' "$T/decisions.read" "$T/decisions" | while IFS= read -r f; do
            [ ! -e "$f" ] || jq -es 'length == 1 and (.[0] | type) == "object"' "$f" >/dev/null 2>>"$T/jq.err" \
                || printf '%s\t\n' "${f%/ctx/koto/*}"
        done
    } | jq -Rrn '
        [inputs | split("\t") | {d: .[0], h: (.[1:] | join("\t"))}
         | select((.h | try fromjson catch null | type) != "object") | .d] | unique
        | if length == 0 then empty else
            "\(length) session\(if length > 1 then "s" else "" end) of koto\u0027s store can\u0027t be read (\(.[:5] | join(" "))\(if length > 5 then " ..." else "" end))"
          end' || echo "the sessions of koto's store $KOTO_SESSIONS can't be read"
}

# unit_questions <dir>...: step 4's questions. Finds the unit's koto sessions
# (those run under one of the directories) into $T/koto.dirs, and before they
# are copied and before any destroy, each open question of theirs is carried
# to this coordinator's session, the unit's dispatcher (teardown-questions.sh
# says what it carries and what it names). The carries are recorded in the
# coordinator's session, not in the archived ones. A question that waits on a
# person stays there and gets a record entry, as does one a person answered
# with the answer used by no run. A question it can't carry refuses the pass
# here, and so does a session store, or any session in it, that can't be
# read: it may be the unit's. A unit with no koto session has no question.
unit_questions() {
    local d l
    STEP=questions
    [ -d "$KOTO_SESSIONS" ] && [ -r "$KOTO_SESSIONS" ] && [ -x "$KOTO_SESSIONS" ] \
        || refused "the koto session store $KOTO_SESSIONS can't be read, so this can't tell whether the unit left an open question"
    l=$(unread_sessions)
    [ -z "$l" ] || refused "$l, so this can't tell whether the unit left an open question"
    ac_koto_find "$T" "$KOTO_SESSIONS" "$@" || refused "can't write its list koto.dirs, so this can't tell whether the unit left an open question"
    : >"$T/ksess.names" || refused "can't write its list ksess.names, so this can't tell whether the unit left an open question"
    while IFS= read -r d; do
        [ -z "$d" ] || basename -- "$d" >>"$T/ksess.names" \
            || refused "can't write its list ksess.names, so this can't tell whether the unit left an open question"
    done <"$T/koto.dirs"
    [ -s "$T/ksess.names" ] || return 0
    : >"$T/questions.out" || refused "can't write its list questions.out, so this can't tell whether the unit left an open question"
    # shellcheck disable=SC2046 # one session name per line, checked by the script
    KOTO="$KOTO" bash "$HERE/teardown-questions.sh" --to "$SESSION" \
        --reason "the unit $TOPIC was retired at teardown, so the question moves to $SESSION, which dispatched it" \
        $(cat "$T/ksess.names") >"$T/questions.out" 2>"$T/questions.err"
    QRC=$?
    while IFS= read -r l; do say "$l"; done <"$T/questions.out"
    # Exit 74: a line couldn't be written. Exit 0 without the script's last line
    # means that lines are missing too, and one may be a person's question.
    if [ "$QRC" -eq 74 ] || { [ "$QRC" -eq 0 ] && ! tail -n 1 "$T/questions.out" | grep -q '^teardown-questions: done '; }; then
        refused "can't write its list questions.out, so this can't tell which questions of the unit were carried or stay with a person; a carry already made stands"
    fi
    [ "$QRC" -eq 0 ] || refused "a question of the unit wasn't carried: $(tail -n 1 "$T/questions.out" | sed 's/^teardown-questions: refused: //')$(head -c 300 "$T/questions.err" | tr '\n' ' ')"
    person_entries
}

PASSID="$(date +%s)-$$-$RANDOM"
# ask_niwa [--after-acts | --discard-unpushed ...]: one teardown-ask.sh run;
# sets ARC and ASKLINE. Every ask of one pass carries the pass's id, so two
# could-not-check answers in it count once.
ask_niwa() {
    say "asking niwa to clean up $INAME"
    bash "$HERE/teardown-ask.sh" --session "$SESSION" --instance "$INAME" --pass-id "$PASSID" "$@" </dev/null >"$T/ask.out" 2>"$T/ask.err"
    ARC=$?
    ASKLINE=$(tail -n 1 "$T/ask.out" | LC_ALL=C tr -d '\000-\037\177' | cut -c1-500)
    ASKLINE=${ASKLINE#teardown-ask: }
}

# act_on_held: teardown-act.sh once, for the items niwa named, with the
# verdict's own facts. Sets ACRC and ACTLINE.
act_on_held() {
    local a=(--session "$SESSION" --instance "$INAME" --path "$IPATH" --topic "$TOPIC" --dispatch "${DISPATCH:--}") l
    [ -z "$SID" ] || a+=(--job-session "$SID")
    [ -z "$JOB" ] || a+=(--job "$JOB")
    while IFS= read -r l; do [ -z "$l" ] || a+=(--pr "$l"); done <<<"$PRS"
    say "niwa held $INAME; acting once on the items it names"
    bash "$HERE/teardown-act.sh" "${a[@]}" </dev/null >"$T/act.out" 2>"$T/act.err"
    ACRC=$?
    cat "$T/act.out"
    [ ! -s "$T/act.err" ] || cat "$T/act.err" >&2
    ACTLINE=$(tail -n 1 "$T/act.out" | LC_ALL=C tr -d '\000-\037\177' | cut -c1-500)
    ACTLINE=${ACTLINE#teardown-act: }
}

# unchecked <why>: this pass could not check what the unit holds (the act
# could not read a clone, or the unit's file list wasn't refreshed), so
# nothing more is done and nothing is removed. Consecutive passes that end
# this way are counted in coord/teardown_unchecked/<unit>.json, as the ask
# counts niwa's could-not-check: the first two exit 5 and are asked again
# later; the third writes one `Teardown defect:` entry and exits 2, and every
# later one exits 2 with no new entry. A pass that ends removed or kept
# resets the count.
unchecked() {
    local san cnt
    san=$(printf '%s' "$INAME" | LC_ALL=C tr -c 'A-Za-z0-9._-' '_')
    cnt=$("$KOTO" context get "$SESSION" "coord/teardown_unchecked/$san.json" 2>/dev/null | jq -r '.count // 0' 2>/dev/null) || cnt=0
    case "$cnt" in ''|*[!0-9]*) cnt=0 ;; esac
    cnt=$((cnt + 1))
    jq -nc --argjson c "$cnt" '{count: $c}' >"$T/unchecked.json"
    "$KOTO" context add "$SESSION" "coord/teardown_unchecked/$san.json" --from-file "$T/unchecked.json" >/dev/null 2>&1 \
        || say "cannot store the could-not-check count" >&2
    [ "$cnt" -ge 3 ] || incomplete_as 5 incomplete "$1"
    if [ "$cnt" = 3 ]; then
        printf 'Teardown defect: key %s|could-not-check:unchecked. %s passes in a row could not check what %s holds; the last: %s. Remedies tried: the act and the accounting on each pass. The unit stays on disk and its row stays in the record. No question was raised.' "$INAME" "$cnt" "$INAME" "$1" \
            | LC_ALL=C tr -d '\000-\037\177' | cut -c1-1500 >"$T/unchecked.entry"
        bash "$HERE/state-entry.sh" --session "$SESSION" --kind entry --text-file "$T/unchecked.entry" </dev/null >"$T/unchecked.out" 2>"$T/unchecked.err" \
            || say "no record entry for the defect: $(tail -n 1 "$T/unchecked.err" | LC_ALL=C tr -d '\000-\037\177' | cut -c1-200)" >&2
    fi
    incomplete "defect: $cnt passes in a row could not check $INAME ($1)"
}

# unchecked_reset: a pass that ended removed or kept checked what it had to.
unchecked_reset() {
    local san
    san=$(printf '%s' "$INAME" | LC_ALL=C tr -c 'A-Za-z0-9._-' '_')
    "$KOTO" context exists "$SESSION" "coord/teardown_unchecked/$san.json" >/dev/null 2>&1 || return 0
    jq -nc '{count: 0}' >"$T/unchecked.json"
    "$KOTO" context add "$SESSION" "coord/teardown_unchecked/$san.json" --from-file "$T/unchecked.json" >/dev/null 2>&1 \
        || say "cannot reset the could-not-check count" >&2
}

# kept <items text>: the unit stays on disk with items nobody accounted for.
# One `Teardown kept:` finding naming each of them (not repeated for the same
# items on a rerun), no question and no reserved step, and exit 4.
kept() {
    local fp SAN
    SAN=$(printf '%s' "$INAME" | LC_ALL=C tr -c 'A-Za-z0-9._-' '_')
    fp=$(printf '%s' "$1" | { sha256sum 2>/dev/null || shasum -a 256; } | cut -d' ' -f1)
    if [ "$("$KOTO" context get "$SESSION" "coord/teardown_kept/$SAN.json" 2>/dev/null | jq -r '.fingerprint // ""' 2>/dev/null)" != "$fp" ]; then
        printf 'Teardown kept: %s stays on disk and its row stays in the record. Nothing was discarded. Unaccounted items, each with no merged pull request carrying its content and not known to be scratch: %s. No question was raised.' "$INAME" "$1" \
            | LC_ALL=C tr -d '\000-\037\177' | cut -c1-1500 >"$T/kept.entry"
        bash "$HERE/state-entry.sh" --session "$SESSION" --kind entry --text-file "$T/kept.entry" </dev/null >"$T/kept.out" 2>"$T/kept.err" \
            || say "no record entry for the kept unit: $(tail -n 1 "$T/kept.err" | LC_ALL=C tr -d '\000-\037\177' | cut -c1-200)" >&2
        jq -nc --arg f "$fp" '{fingerprint: $f}' >"$T/kept.json"
        "$KOTO" context add "$SESSION" "coord/teardown_kept/$SAN.json" --from-file "$T/kept.json" >/dev/null 2>&1 || :
    fi
    unchecked_reset
    incomplete_as 4 kept "${ASKLINE:-niwa kept the instance} (not discarded; unaccounted: $1)"
}
incomplete_as() {
    local code=$1 word=$2
    shift 2
    say "$word at $STEP: $*"
    [ -n "$ARCH" ] && printf '%s at %s: %s\n' "$word" "$STEP" "$*" >"$ARCH/RESULT"
    exit "$code"
}

# gitq <dir> <args>: a read of the clone through git with hooks, fsmonitor and
# every transport off.
gitq() {
    local d=$1
    shift
    GIT_ALLOW_PROTOCOL=none GIT_NO_LAZY_FETCH=1 GIT_TERMINAL_PROMPT=0 \
        "${GIT:-git}" --no-pager --no-optional-locks -c core.fsmonitor= -c core.hooksPath=/dev/null -c protocol.allow=never -C "$d" "$@"
}

# account_and_discard: the second held answer. Each held item gets one of two
# reasons or none: a commits item whose pull request merged with the same
# content (the pull request's head is the branch's head, so the merged diff
# carries what the branch holds, a squash included); an untracked file or a
# stash the unit's record names no deliverable for. All accounted: the
# accounting is recorded, the unpushed commits are bundled into the archive and
# niwa is asked once more with --discard-unpushed. Any item with no reason:
# nothing is discarded (kept). An untracked file or stash whose scratch claim
# can't be checked, because the unit's file list wasn't refreshed or can't be
# read, ends the pass as a could-not-check (exit 5): nothing is discarded and
# the unit is asked again later.
account_and_discard() {
    local shared pd acc="" un="" unc="" bundles="" line kind repo branch path d reason n sha st oid ph lh rowbranch rowrepo
    "$KOTO" context get "$SESSION" coord/teardown_answer.json >"$T/held.json" 2>/dev/null || incomplete "the stored answer could not be read"
    bash "${DC_RECORD_HOLDING:-$HERE/state-holding.sh}" --read --topic "$TOPIC" --session "$SESSION" >"$T/row.json" 2>/dev/null || : >"$T/row.json"
    rowbranch=$(jq -r '.branch // ""' "$T/row.json" 2>/dev/null)
    rowrepo=$(jq -r '.repo // ""' "$T/row.json" 2>/dev/null)
    # The record's deliverables. A list that exists and can't be read leaves
    # every scratch claim unproven (UF_OK=0); a list that doesn't exist names none.
    UF_OK=1
    : >"$T/unit_files"
    "$KOTO" context exists "$SESSION" "coord/unit_files/$TOPIC" >/dev/null 2>&1
    case $? in
        0) "$KOTO" context get "$SESSION" "coord/unit_files/$TOPIC" 2>/dev/null >"$T/unit_files" || UF_OK=0 ;;
        1) ;;
        *) UF_OK=0 ;;
    esac
    [ "${UF_READ:-0}" = 1 ] || UF_OK=0
    jq -r --arg classes "$DC_LOSS_CLASSES" '
        ($classes | split("\n") | map(split("|") | {key: .[0], value: .[1]}) | from_entries) as $m
        | (.losses // [])[] | select(type == "object")
        | (($m[((.kind // "") | tostring)] // "other") | if . == "stash" or . == "untracked" or . == "commits" then . else "other" end) as $c
        | [ $c,
            ((.repo // "") | tostring),
            ((.branch // ((.detail // "") | tostring | capture("(?:^|[ ])on (?<b>[A-Za-z0-9._/-]+)$") | .b) // "") | tostring),
            ((.path // .file // "") | tostring),
            ((.kind // "item") | tostring) ]
        | join("\u001f")' "$T/held.json" 2>/dev/null | awk '!seen[$0]++' >"$T/items"
    [ -s "$T/items" ] || kept "the held answer names no item this pass can read"
    # Two held clone paths that share a last part can't be told apart by the
    # unit's record, which names a repository by its bare name.
    shared=$(awk -F'\037' '$2 != "" { n = split($2, p, "/"); if (!(($2) in seen)) { seen[$2] = 1; c[p[n]]++ } } END { for (k in c) if (c[k] > 1) printf "%s ", k }' "$T/items")
    while IFS=$'\037' read -r kind repo branch path rawkind; do
        rawkind=$(printf '%s' "$rawkind" | LC_ALL=C tr -d '\000-\037\177' | cut -c1-60)
        local name="$rawkind in ${repo:-?}${branch:+ on $branch}${path:+ ($path)}"
        name=$(printf '%s' "$name" | LC_ALL=C tr -d '\000-\037\177' | cut -c1-160)
        reason=""
        if ! dc_valid_repo_rel "$repo"; then
            un="${un:+$un; }$name"; continue
        fi
        case " $shared " in *" ${repo##*/} "*) un="${un:+$un; }$name"; continue ;; esac
        case "$kind" in
            commits)
                d="$IPATH/$repo"
                # The clone's physical path must stay inside the instance.
                pd=$(cd -P "$d" 2>/dev/null && pwd -P) || pd=""
                if [ -d "$d" ] && [ ! -L "$d" ] && case "$pd" in "$IPATH"/*) true ;; *) false ;; esac \
                    && dc_valid_branch "$branch" && [ "$branch" = "$rowbranch" ] && [ "${rowrepo##*/}" = "${repo##*/}" ]; then
                    lh=$(gitq "$d" rev-parse -q --verify "refs/heads/$branch" 2>/dev/null) || lh=""
                    while IFS= read -r line; do
                        [ -n "$line" ] || continue
                        n=${line#*#}; n=${n%% *}; sha=${line##* }
                        case "$line" in *#*) ;; *) continue ;; esac
                        [ "$(basename "${line%%#*}")" = "${repo##*/}" ] || continue
                        grep -Eq '^[0-9]+$' <<<"$n" && grep -Eq '^[0-9a-f]{40}$' <<<"$sha" || continue
                        grep -Eq '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$' <<<"${line%%#*}" || continue
                        st=$(dc_with_deadline "$FETCH_SECS" "$GH" pr view "$n" --repo "${line%%#*}" --json state,mergeCommit,headRefOid 2>/dev/null) || continue
                        oid=$(jq -r 'select(.state == "MERGED") | .mergeCommit.oid // empty' <<<"$st" 2>/dev/null)
                        ph=$(jq -r '.headRefOid // empty' <<<"$st" 2>/dev/null)
                        if [ "$oid" = "$sha" ] && [ -n "$lh" ] && [ "$ph" = "$lh" ]; then
                            reason="its pull request ${line%%#*}#$n merged at $sha with the content of $branch at $lh"
                            break
                        fi
                    done <<<"$PRS"
                fi
                if [ -n "$reason" ]; then
                    case " $bundles " in *" $repo:$branch "*) ;; *) bundles="$bundles $repo:$branch" ;; esac
                fi ;;
            untracked | stash)
                # Fixed-string matching, never a pattern built from a name; a
                # directory's trailing slash is dropped so it matches its files.
                path=${path%/}
                if [ "$UF_OK" = 1 ]; then
                    # Values go in through the environment, so no escape in a
                    # name is interpreted; only an exit of 1 (not listed) is
                    # scratch, an awk that errors leaves the item unproven.
                    R_REPO="${repo##*/}/" R_PATH="$path" awk '
                        BEGIN { r = ENVIRON["R_REPO"]; p = ENVIRON["R_PATH"]; want = (p == "") ? r : r p }
                        { if (p == "") { if (index($0, want) == 1) f = 1 }
                          else if ($0 == want || index($0, want "/") == 1) f = 1 }
                        END { exit f ? 0 : 1 }' "$T/unit_files"
                    case $? in
                        0) ;;
                        1) reason="scratch of the worker: $kind in $repo that the record names no deliverable" ;;
                        *) unc="${unc:+$unc; }$name"; continue ;;
                    esac
                else
                    unc="${unc:+$unc; }$name"; continue
                fi ;;
        esac
        if [ -n "$reason" ]; then acc="${acc:+$acc; }$name: $reason"; else un="${un:+$un; }$name"; fi
    done <"$T/items"
    [ -z "$un" ] || kept "$un"
    [ -z "$unc" ] || unchecked "${ASKLINE:-niwa kept the instance} (could not check: the unit's file list could not be read, so whether $unc is scratch is unknown; nothing was discarded)"
    # Every item has a reason. The archive must hold the unpushed commits.
    local blist="" b bname
    if [ -n "$bundles" ]; then
        if [ "$NOJOB" = 1 ] || [ -z "$ARCH" ] || [ ! -d "$ARCH" ]; then
            kept "unpushed commits with no archive to hold them (${bundles# })"
        fi
        mkdir -p "$ARCH/bundles" || incomplete "cannot create the archive's bundles directory"
        for b in $bundles; do
            repo=${b%%:*}; branch=${b#*:}
            bname=$(dc_bundle_name "$repo")
            if gitq "$IPATH/$repo" bundle create "$ARCH/bundles/$bname.bundle" "refs/heads/$branch" >"$T/bundle.out" 2>&1 \
                && gitq "$IPATH/$repo" bundle verify "$ARCH/bundles/$bname.bundle" >/dev/null 2>&1; then
                blist="$blist $bname"
            else
                rm -f "$ARCH/bundles/$bname.bundle"
                incomplete "${ASKLINE:-niwa kept the instance} (the unpushed commits of $repo could not be bundled into the archive: $(tail -n 1 "$T/bundle.out" | LC_ALL=C tr -d '\000-\037\177' | cut -c1-200))"
            fi
        done
    fi
    jq -nc --arg i "$INAME" --arg a "$acc" --arg b "$blist" '{instance: $i, accounted: ($a | split("; ")), bundles: ($b | split(" ") | map(select(. != "")))}' >"$T/judgment.json"
    "$KOTO" context add "$SESSION" coord/teardown_judgment.json --from-file "$T/judgment.json" >/dev/null 2>"$T/koto.err" \
        || incomplete "cannot store the accounting: $(tail -n 1 "$T/koto.err" | LC_ALL=C tr -d '\000-\037\177' | cut -c1-200)"
    printf 'Teardown accounting: %s is asked to be removed with --discard-unpushed; every held item has a reason: %s.' "$INAME" "$acc" \
        | LC_ALL=C tr -d '\000-\037\177' | cut -c1-1500 >"$T/acct.entry"
    bash "$HERE/state-entry.sh" --session "$SESSION" --kind entry --text-file "$T/acct.entry" </dev/null >"$T/acct.out" 2>"$T/acct.err" \
        || incomplete "the accounting could not be written to the record: $(tail -n 1 "$T/acct.err" | LC_ALL=C tr -d '\000-\037\177' | cut -c1-200)"
    say "every held item of $INAME is accounted for; asking niwa with --discard-unpushed"
    ask_niwa --discard-unpushed --dispatch "${DISPATCH:--}" --path "$IPATH" --topic "$TOPIC" --archive "${ARCH:-/nonexistent}"
}

# cleanup_ask: the ask of --cleanup, and the answer decides. Each ask is the
# removal question first and the cleanup only after a removed answer; a held
# answer to either gets one round of acts and then one more ask, never a third. It ends the
# pass: done (exit 0) only when niwa removed the instance and both listings
# agree, otherwise incomplete (exit 2). With no job (NOJOB) there is no
# archive, so nothing is written to RESULT.
cleanup_ask() {
    # One ask (the question first, cleanup only after a removed answer), and
    # the answer decides. teardown-ask.sh prints its words on
    # stdout, which are niwa's, cleaned and capped: they go into the reason as
    # data. Its stdin is /dev/null for the same reason niwa's is. A held answer
    # gets one round of acts (teardown-act.sh) and then one more ask, never a
    # third: still held after that ends the pass with the items named.
    STEP=ask
    # The files the unit's pull requests carry go into coord/unit_files/<topic>
    # before the first ask, so an act that has to commit a held unit's
    # uncommitted work can add them. A list that can't be had changes nothing
    # here: the act then adds no untracked file.
    # A list that wasn't refreshed can't prove anything scratch (UF_READ=0):
    # the accounting then calls no untracked file or stash scratch.
    UF_READ=1
    bash "$HERE/unit-files.sh" --session "$SESSION" --topic "$TOPIC" </dev/null >"$T/uf.out" 2>"$T/uf.err" \
        || { UF_READ=0; say "the unit's file list was not refreshed: $(tail -n 1 "$T/uf.err" | LC_ALL=C tr -d '\000-\037\177' | cut -c1-200)" >&2; }
    ask_niwa
    if [ "$ARC" = 10 ]; then
        act_on_held
        if [ "$ACRC" = 0 ]; then
            ask_niwa --after-acts
            if [ "$ARC" = 10 ]; then
                account_and_discard
                [ "$ARC" != 10 ] || incomplete "${ASKLINE:-niwa kept the instance} (still held after the forced ask)"
                [ "$ARC" != 13 ] || incomplete "${ASKLINE:-the lineage does not match} (no forced ask was made)"
            fi
        elif [ "$ACRC" = 13 ]; then
            incomplete "${ASKLINE:-niwa kept the instance} (no act: $ACTLINE)"
        elif [ "$ACRC" = 5 ]; then
            # What a clone holds could not be read, so its uncommitted work is
            # unknown: nothing more is done and the unit is asked again later.
            unchecked "${ASKLINE:-niwa kept the instance} ($ACTLINE)"
        else
            incomplete "${ASKLINE:-niwa kept the instance} (no act succeeded: ${ACTLINE:-none ran})"
        fi
    fi
    case $ARC in
        0) unchecked_reset ;;
        # Could-not-check, not yet a third in a row: the unit is left live and
        # asked again on a later pass, so it has an exit of its own (5).
        11) incomplete_as 5 incomplete "${ASKLINE:-niwa could not check the instance}" ;;
        10 | 12) incomplete "${ASKLINE:-niwa did not remove the instance (ask status $ARC)}" ;;
        *) incomplete "the ask could not run (status $ARC): $(tail -n 1 "$T/ask.err" | LC_ALL=C tr -d '\000-\037\177' | cut -c1-300)" ;;
    esac
    if [ -e "$IPATH" ] || [ -L "$IPATH" ]; then
        incomplete "niwa said removed but $IPATH is still there"
    fi
    STEP=confirm
    NL=$(niwa_list) || incomplete "niwa list could not be read"
    printf '%s' "$NL" | jq -e --arg n "$INAME" --arg p "$IPATH" 'any(.[]; .name == $n or .path == $p) | not' >/dev/null \
        || incomplete "niwa still lists $INAME"
    AG=$(agents) || incomplete "claude agents could not be read"
    if [ "$NOJOB" = 1 ]; then
        printf '%s' "$AG" | jq -e --arg p "$IPATH" "$DC_JQ_IN_DIR"'any(.[]; .cwd | in_dir($p)) | not' >/dev/null || incomplete "claude agents lists a job in $IPATH"
        send_retired
        say "done: the instance is gone; it had no Claude Code job, so nothing was archived"
        exit 0
    fi
    printf '%s' "$AG" | jq -e --arg j "$JOB" 'any(.[]; .id == $j) | not' >/dev/null || incomplete "claude agents still lists job $JOB"
    printf 'done %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >"$ARCH/RESULT"
    say "done $ARCH"
    exit 0
}

STEP=preserve
# A unit removed outside the pass with no surviving session has nothing to
# archive and no entry to post: its cost can't be read from anything. The
# pass still retires it. Its koto sessions can be there all the same, with an
# open question in them.
if [ "$NOJOB" = 1 ]; then
    unit_questions "$IPATH"
    STEP=preserve
    if [ "$REMOVED" = 0 ]; then
        # The instance stands with no Claude Code job: nothing to archive, and
        # the one ask decides. The retired event is sent only once niwa has
        # removed the instance (cleanup_ask), and no entry stands in for a
        # handoff link since such a verdict always has one.
        say "no Claude Code job is listed for $INAME; nothing archived"
        cleanup_ask
    fi
    no_handoff_entry
    send_retired
    say "done: the unit was removed outside the pass and no Claude Code session of it survives; nothing archived"
    exit 0
fi
# The archive is named for the unit alone, <topic>-<job id>, never for a day,
# so a pass run again after one stopped at the ask (any day later) finds it.
# An archive an earlier pass named with the UTC date in front is found the same
# way. A directory that checks whole is reused and copied over; one that does
# not is moved to <name>.partial-<n>, with nothing in it deleted, and a fresh
# archive is built beside it.
# The archive holds transcripts, which hold whatever the worker saw: only
# the user reads this pass's directory, and the root too when this pass
# creates it. A root that already exists keeps its mode: it may be a
# directory the user set up and shares.
if [ ! -d "$ARCHIVE_ROOT" ]; then
    mkdir -p "$ARCHIVE_ROOT" && chmod 700 "$ARCHIVE_ROOT" || { ARCH=""; refused "cannot create the archive root $ARCHIVE_ROOT"; }
fi
ARCH="$ARCHIVE_ROOT/$TOPIC-$JOB"
REUSED=0 FIRST_TAKEN=""
EXISTING=$(find_archives | LC_ALL=C sort | tail -n 1)
if [ -n "$EXISTING" ]; then
    [ ! -L "$EXISTING" ] || { ARCH=""; refused "the archive $EXISTING is a symbolic link"; }
    if [ -z "$(ls -A "$EXISTING" 2>/dev/null)" ]; then
        # Made and not yet filled: nothing in it to check or keep.
        ARCH=$EXISTING REUSED=1
    elif archive_check "$EXISTING"; then
        ARCH=$EXISTING REUSED=1
        # The date it was first taken: its README says so, an older one says
        # when it was taken, and an older name carries the date.
        FIRST_TAKEN=$(sed -n 's/^- First taken: //p' "$ARCH/README.md" 2>/dev/null | head -n 1)
        [ -n "$FIRST_TAKEN" ] || FIRST_TAKEN=$(sed -n 's/^Taken \([^ ]*\) by .*/\1/p' "$ARCH/README.md" 2>/dev/null | head -n 1)
        grep -Eq '^[0-9]{4}-[0-9]{2}-[0-9]{2}(T[0-9:]+Z)?$' <<<"$FIRST_TAKEN" || FIRST_TAKEN=""
        if [ -z "$FIRST_TAKEN" ]; then
            case "${EXISTING##*/}" in [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]-*) FIRST_TAKEN=${EXISTING##*/}; FIRST_TAKEN=${FIRST_TAKEN:0:10} ;; esac
        fi
        [ -s "$ARCH/MANIFEST" ] && cp "$ARCH/MANIFEST" "$T/old.manifest"
    else
        n=1
        while [ -e "$EXISTING.partial-$n" ] || [ -L "$EXISTING.partial-$n" ]; do n=$((n + 1)); done
        say "the archive $EXISTING does not check ($(head -n 1 "$T/why")); moving it to ${EXISTING##*/}.partial-$n"
        mv -- "$EXISTING" "$EXISTING.partial-$n" || { ARCH=""; refused "cannot move the archive $EXISTING aside"; }
    fi
fi
[ -d "$ARCH" ] || { mkdir -p "$ARCH" && chmod 700 "$ARCH" || { ARCH=""; refused "cannot create the archive directory"; }; }
[ -n "$FIRST_TAKEN" ] || FIRST_TAKEN=$(date -u +%Y-%m-%dT%H:%MZ)
if [ "$REUSED" = 1 ]; then say "reusing the archive $ARCH"; fi
say "preserving into $ARCH"
: >"$T/copies"
: >"$T/linkrec"
# copy_file <src> <rel>: one file into the archive, listed for the check.
copy_file() { ac_copy_file "$ARCH" "$T" "$1" "$2" || refused "$AC_WHY"; }
# build_trees <dir>: the build trees under it (the header's rule) into
# $T/bt, one `<marker>\t<path>` per line, the path relative to <dir> with no
# leading `./`, outermost only, in byte order. Returns 1 when <dir> can't be
# listed.
build_trees() {
    local f d m
    : >"$T/bt.all"
    (cd "$1" && find . -type d -name node_modules -prune -print) >"$T/bt.nm" 2>/dev/null || return 1
    while IFS= read -r d; do
        [ -n "$d" ] && [ "$d" != . ] && printf 'node_modules\t%s\n' "${d#./}" >>"$T/bt.all"
    done <"$T/bt.nm"
    (cd "$1" && find . -type d -name node_modules -prune -o \
        -type f \( -name CACHEDIR.TAG -o -name .rustc_info.json -o -name .cargo-lock -o -name .package-cache \) -print) >"$T/bt.mk" 2>/dev/null || return 1
    while IFS= read -r f; do
        [ -n "$f" ] || continue
        d=$(dirname "$f") m=${f##*/}
        # tmp/ itself is never a tree (the header says why).
        [ "$d" = . ] && continue
        # A marker is checked for what its tool writes, so a scratch file
        # that only shares the name keeps its directory in the archive.
        case "$m" in
            CACHEDIR.TAG) [ "$(head -c 43 "$1/$f" 2>/dev/null)" = "Signature: 8a477f597d28d172789f06886806bc55" ] || continue ;;
            .rustc_info.json) grep -q '"rustc_fingerprint"' "$1/$f" 2>/dev/null || continue ;;
        esac
        printf '%s\t%s\n' "$m" "${d#./}" >>"$T/bt.all"
    done <"$T/bt.mk"
    # Sorted by path, a tree comes before every path under it, so one pass
    # keeps the outermost and drops the rest, a second marker in a tree's own
    # directory included.
    LC_ALL=C sort -t '	' -k2 "$T/bt.all" | awk -F'\t' '
        { p = substr($0, length($1) + 2)
          for (i = 1; i <= n; i++) if (p == kept[i] || substr(p, 1, length(kept[i]) + 1) == kept[i] "/") next
          kept[++n] = p; print }' >"$T/bt"
}
# copy_job_tmp <src dir> <rel dir>: copy_tree, leaving out the build trees;
# each one left out goes on $T/trees.skipped (SKIPPED's source; not
# $T/skipped, which a case-insensitive file system takes for the same name)
# as `<bytes> <marker> <rel dir>/<path>`. Its bytes are summed from `ls -ln`,
# whose fifth field is the size on BSD and GNU alike (stat isn't on the
# suites' PATH), so no file in it is opened; a directory in it that can't be
# read adds nothing, so the figure is a floor. Nothing in a tree is copied,
# so an unreadable file there never refuses the pass.
copy_job_tmp() {
    local f m p b
    build_trees "$1" || refused "cannot list $1"
    (cd "$1" && find . -type d -name node_modules -prune -o -type f -print) >"$T/tree" 2>/dev/null || refused "cannot list $1"
    awk -F'\t' '
        FILENAME == ARGV[1] { root[++n] = "./" substr($0, length($1) + 2) "/"; next }
        { for (i = 1; i <= n; i++) if (substr($0, 1, length(root[i])) == root[i]) next; print }
    ' "$T/bt" "$T/tree" >"$T/tree.kept"
    while IFS= read -r f; do
        [ -n "$f" ] || continue
        copy_file "$1/${f#./}" "$2/${f#./}"
    done <"$T/tree.kept"
    # A symbolic link outside the build trees is recorded as a link, never read.
    (cd "$1" && find . -type d -name node_modules -prune -o -type l -print) >"$T/ltree" 2>/dev/null || refused "cannot list $1"
    awk -F'\t' '
        FILENAME == ARGV[1] { root[++n] = "./" substr($0, length($1) + 2) "/"; next }
        { for (i = 1; i <= n; i++) if (substr($0, 1, length(root[i])) == root[i]) next; print }
    ' "$T/bt" "$T/ltree" >"$T/ltree.kept"
    while IFS= read -r f; do
        [ -n "$f" ] || continue
        p=$(readlink "$1/${f#./}") || continue
        printf '%s/%s\t%s\n' "$2" "${f#./}" "$p" >>"$T/linkrec"
    done <"$T/ltree.kept"
    while IFS='	' read -r m p; do
        [ -n "$p" ] || continue
        b=$( (cd "$1/$p" && find . -type f -exec ls -ln {} +) 2>/dev/null | awk '{ s += $5 } END { printf "%.0f\n", s }')
        printf '%s %s %s/%s\n' "$b" "$m" "$2" "$p" >>"$T/trees.skipped"
    done <"$T/bt"
}
[ -f "$TR" ] || refused "the transcript $TR is missing"
# The project directories of the instance (the header's rule).
: >"$T/trees.skipped"
ac_projects "$ARCH" "$T" "$CLAUDE_HOME" "$IPATH" || refused "$AC_WHY"
PPROJ=$AC_PPROJ
# The worker's own transcript is in one of them, or its row couldn't be read.
TRD=$(cd -P -- "$(dirname "$TR")" 2>"$T/cd.err" && pwd -P) || TRD=""
[ -n "$TRD" ] && [ -n "$PPROJ" ] && [ "$TRD" = "$PPROJ/${TRD##*/}" ] && grep -qxF -- "${TRD##*/}" "$T/taken" \
    || refused "the transcript $TR is not in a project directory of the instance"
J="$CLAUDE_HOME/jobs/$JOB"
if [ "$REMOVED" = 0 ]; then
    [ -f "$J/state.json" ] || refused "the job's state.json is missing"
    copy_file "$J/state.json" job/state.json
    [ -f "$J/timeline.jsonl" ] && copy_file "$J/timeline.jsonl" job/timeline.jsonl
    [ -d "$J/tmp" ] && copy_job_tmp "$J/tmp" job/tmp
    JTMP=$(cd "$J/tmp" 2>/dev/null && pwd -P) || JTMP="$J/tmp"
else
    # The job went with the unit: its koto sessions are found by the
    # instance path alone.
    J="$IPATH" JTMP="$IPATH"
fi
unit_questions "$IPATH" "$JTMP" "$J/tmp"
STEP=preserve
ac_koto_copy "$ARCH" "$T" || refused "$AC_WHY"
NK=$AC_NK
say "copied $(wc -l <"$T/copies" | tr -d ' ') files, $NK koto sessions"
# SKIPPED, in the MANIFEST like teardown.json, only when a tree was left out.
if [ -s "$T/trees.skipped" ]; then
    say "left out $(wc -l <"$T/trees.skipped" | tr -d ' ') build trees of job/tmp"
    copy_file "$T/trees.skipped" SKIPPED
fi
# teardown.json: what the pass acted on, written by the pass and checked
# into the MANIFEST like the copies. The pass only writes it; nothing here
# reads it back. niwa's dispatch id comes from the sealed verdict's
# `dispatch` line, kept only in the shape the handoff admitted; otherwise the
# reason it is missing is one of the cost capture's closed words.
jq -n -c --arg topic "$TOPIC" --arg name "$INAME" --arg path "$IPATH" --arg job "$JOB" --arg sid "$SID" \
    --argjson removed "$([ "$REMOVED" = 1 ] && echo true || echo false)" --arg d "$DISPATCH" '
    {topic: $topic,
     instance: {name: (if $name == "-" then null else $name end), path: $path},
     job: {id: $job, session: $sid},
     removed: $removed,
     niwa: (if $d == "" or $d == "-" then {dispatch_id: null, reason: "no source"}
            elif $d == "invalid" then {dispatch_id: null, reason: "invalid input"}
            else {dispatch_id: $d, reason: null} end)}' >"$T/teardown.json" || refused "cannot write teardown.json"
copy_file "$T/teardown.json" teardown.json
# The links found: the MANIFEST gets a `link` line for each. Nothing a link
# points at is read.
[ -s "$T/linkrec" ] && say "recorded $(wc -l <"$T/linkrec" | tr -d ' ') symbolic links, not followed"
ac_manifest "$ARCH" "$T" || refused "$AC_WHY"
# A reused archive keeps what an earlier pass copied that this one did not (a
# file gone from the instance since): its old MANIFEST line stands, the file
# in the archive being the one that line was checked against.
if [ "$REUSED" = 1 ] && [ -s "$T/old.manifest" ]; then
    awk 'FNR == NR { r = $0; sub(/^[^ ]+ [^ ]+ /, "", r); seen[r] = 1; next }
         { r = $0; sub(/^[^ ]+ [^ ]+ /, "", r); if (!(r in seen)) print }' "$ARCH/MANIFEST" "$T/old.manifest" >"$T/old.extra"
    while IFS= read -r l; do
        case "$l" in
            "link "*) printf '%s\n' "$l" >>"$ARCH/MANIFEST" ;;
            *) [ -f "$ARCH/${l#* * }" ] && printf '%s\n' "$l" >>"$ARCH/MANIFEST" ;;
        esac
    done <"$T/old.extra"
    printf '%s  MANIFEST\n' "$(sha256 <"$ARCH/MANIFEST")" >"$ARCH/MANIFEST.sha256" || refused "cannot record the MANIFEST's digest"
fi
{
    printf '# Teardown of %s\n\n' "$TOPIC"
    if [ "$REMOVED" = 1 ]; then
        printf 'Taken %s by the coordinator'"'"'s teardown pass, after the unit was removed outside it: this is what survived.\n\n' "$(date -u +%Y-%m-%dT%H:%MZ)"
        printf -- '- First taken: %s\n- Job id: %s\n' "$FIRST_TAKEN" "$JOB"
        printf -- '- Instance: removed (%s)\n' "$IPATH"
        printf -- '- Claude Code job: removed; session %s (job id %s, from the session id)\n' "$SID" "$JOB"
    else
        printf 'Taken %s by the coordinator'"'"'s teardown pass, before anything was removed.\n\n' "$(date -u +%Y-%m-%dT%H:%MZ)"
        printf -- '- First taken: %s\n- Job id: %s\n' "$FIRST_TAKEN" "$JOB"
        printf -- '- Instance: %s (%s)\n' "$INAME" "$IPATH"
        printf -- '- Claude Code job: %s, session %s\n' "$JOB" "$SID"
    fi
    if [ -n "$PRS" ]; then
        printf '%s\n' "$PRS" | sed 's/^/- Merged pull request: /'
    else
        printf -- '- Merged pull request: none\n'
    fi
    if [ "$HANDOFF" = none ]; then
        printf -- '- Handoff: none (removed outside the pass with no handoff comment; see the record entry)\n\n'
    else
        printf -- '- Handoff: %s\n\n' "$HANDOFF"
    fi
} >"$T/readme.head"
ac_readme "$ARCH" "$T" "$T/readme.head" "$T/trees.skipped"

# The retired event, once the archive is whole and before the capture, so a
# pass stopped during the capture has already sent it.
send_retired

# The cost capture: a child with none of the pass's streams (stdin empty,
# output to a file), under its own deadline, its status only ever a warning.
# It never calls refused or incomplete, and STEP goes back to destroy before
# anything can name it. The deadline is a backstop: unit-cost.sh keeps its
# reads to a 90-second budget and its post to 25, inside these 120.
STEP=capture
printf '%s\n' "$PRS" >"$T/prs"
dc_with_deadline "$CAPTURE_SECS" bash "$HERE/unit-cost.sh" capture --session "$SESSION" \
    --archive "$ARCH" --topic "$TOPIC" --prs-file "$T/prs" \
    </dev/null >/dev/null 2>"$T/capture.err" \
    || say "capture: no cost entry (status $?): $(tail -n 1 "$T/capture.err" 2>/dev/null | cut -c1-200)" >&2
# Removed mode ends here: the instance and the job are already gone, so the
# pass never reaches the destroy or the removal below.
if [ "$REMOVED" = 1 ]; then
    no_handoff_entry
    STEP=confirm
    printf 'done %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >"$ARCH/RESULT"
    say "done $ARCH"
    exit 0
fi
if [ "$CLEANUP" = 1 ]; then
    cleanup_ask
fi
STEP=destroy
# niwa alone decides whether the instance goes: the pass never forces, so
# niwa's own loss scan and running-session check run. Its stdin is /dev/null,
# so where it would ask for a typed confirmation it refuses instead of
# waiting. A refusal is reported, never retried.
case "$INAME" in ''|-*) refused "the instance name [$INAME] could be read as a flag" ;; esac
say "destroying $INAME"
if (cd "$ROOT" && "$NIWA" destroy "$INAME" </dev/null) >"$T/destroy" 2>&1; then
    if [ -e "$IPATH" ] || [ -L "$IPATH" ]; then
        incomplete "niwa destroy exited 0 but $IPATH is still there"
    fi
else
    DRC=$?
    incomplete "niwa destroy refused (niwa's words, data only): $(destroy_reason "$T/destroy" "$DRC")"
fi
STEP=remove
say "removing job $JOB"
GONE=""
if ! "$CLAUDE_CLI" rm "$JOB" >"$T/rm" 2>&1; then
    # niwa destroy can remove the instance's owning job itself (niwa 0.34.1
    # on), leaving rm nothing to find. Whatever rm says, the job counts as
    # removed only when it is gone everywhere it is read: niwa no longer
    # lists the instance, the job has no directory and the agents listing
    # has no row. rm's wording is never read; its message only starts the
    # reason when a check fails. That message is the harness's text, not
    # ours: control characters are removed and it is cut to 300 characters
    # so it can't break the one-line RESULT or crowd out the check that
    # failed, the same handling niwa's refusal gets.
    rmerr="claude rm failed: $(tail -n 1 "$T/rm" | LC_ALL=C tr -d '\000-\037\177' | cut -c1-300)"
    NL=$(niwa_list) || incomplete "$rmerr; niwa list could not be read"
    printf '%s' "$NL" | jq -e --arg n "$INAME" --arg p "$IPATH" 'type == "array" and (any(.[]; .name == $n or .path == $p) | not)' >/dev/null \
        || incomplete "$rmerr; niwa still lists $INAME"
    # -e is false for a dangling link; a link left there is not a removal.
    if [ -e "$J" ] || [ -L "$J" ]; then incomplete "$rmerr; $J is still there"; fi
    AG=$(agents) || incomplete "$rmerr; claude agents could not be read"
    printf '%s' "$AG" | jq -e --arg j "$JOB" 'type == "array" and (any(.[]; .id == $j) | not)' >/dev/null \
        || incomplete "$rmerr; claude agents still lists job $JOB"
    # On RESULT's one line: confirm and the suites read its first word.
    GONE=" (remove: job $JOB was already removed by niwa destroy)"
    say "job $JOB was already removed by niwa destroy"
fi
STEP=confirm
NL=$(niwa_list) || incomplete "niwa list could not be read"
printf '%s' "$NL" | jq -e --arg n "$INAME" --arg p "$IPATH" 'any(.[]; .name == $n or .path == $p) | not' >/dev/null \
    || incomplete "niwa still lists $INAME"
AG=$(agents) || incomplete "claude agents could not be read"
printf '%s' "$AG" | jq -e --arg j "$JOB" 'any(.[]; .id == $j) | not' >/dev/null || incomplete "claude agents still lists job $JOB"
printf 'done %s%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$GONE" >"$ARCH/RESULT"
say "done $ARCH"
exit 0
