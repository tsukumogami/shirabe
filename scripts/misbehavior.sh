#!/usr/bin/env bash
#
# misbehavior.sh - open, ask about, trace and close a misbehavior finding, and
# read one, or a window of them, from the GitHub issues that hold them
#
# A misbehavior finding is one GitHub issue labelled `misbehavior-finding`,
# whose body holds a fenced `misbehavior/1` JSON block and whose audit
# comments hold every record written to it
# (docs/designs/DESIGN-shirabe-finding-source-fix.md). The script has three
# groups of modes. The readers (read, stopgaps) find the issues, rebuild each
# record from its audit comments, re-run the product check against the fix
# pull requests, and print a finding's derived state, a window's share of
# local closes, or what each of a finding's stopgaps is waiting on; they
# write nothing. The writers append one record to a finding's issue. The
# session modes (ask, answer, check) write only to koto.
#
# Usage:
#   misbehavior.sh read --repo R --finding N --json [--session S] [--rules FILE]
#                       [--running OWNER/REPO=VERSION]...
#   misbehavior.sh read --since YYYY-MM-DD --until YYYY-MM-DD (--repo R | --owner O) [--json]
#   misbehavior.sh read --open --repo R [--closed-by S] [--session S]
#                       [--rules FILE] [--running OWNER/REPO=VERSION]...
#   misbehavior.sh read --owed --opener HASH --repo R --session S [--rules FILE]
#                       [--running OWNER/REPO=VERSION]...
#   misbehavior.sh stopgaps --repo R --finding N [--rules FILE | --session S]
#                           [--running OWNER/REPO=VERSION]...
#
#   Writers, each with [--writer coordinator|run] (coordinator by default):
#   misbehavior.sh open --repo R (--observed TEXT | --observed-file PATH) --subject NAME --opener NAME
#                       [--role worker|coordinator|run] [--subject-opens]
#                       [--recurs N] [--security]
#   misbehavior.sh asked --repo R --finding N --to worker|self|dispatcher|person
#                        --outcome sent|self|raised|refused|worker_gone
#                        [--to-ref HASH] [--level L] [--ask sha256:HEX]
#                        [--question SESSION/ID
#                         [--option local-close=LABEL --option dismiss=LABEL]]
#   misbehavior.sh account --repo R --finding N (--block FILE --session S --ref HASH
#                          | --reading FILE) [--answers SEQ] [--via relay|direct]
#   misbehavior.sh source --repo R --finding N --source FORM [--from "account SEQ"]
#   misbehavior.sh stopgap --repo R --finding N --stopgap FORM
#   misbehavior.sh stopgap --repo R --finding N --end-refused s<n>
#                          --why not-found|changed|write-failed (--rules FILE | --session S)
#   misbehavior.sh fix --repo R --finding N --source SEQ --pr OWNER/REPO#N
#   misbehavior.sh close --repo R --finding N --product [--dry-run]
#   misbehavior.sh close --repo R --finding N --local --answer SESSION/ID
#   misbehavior.sh dismiss --repo R --finding N --answer SESSION/ID
#   misbehavior.sh judge --repo R --finding N --session S --reason TEXT
#                        --reserved none|authority|owner-words|lost-work
#   misbehavior.sh withdraw --repo R --finding N --session S --reason TEXT [--line TEXT]
#   misbehavior.sh close --repo R --finding N --local --manager --session S --reason TEXT
#                        [--line TEXT]
#   misbehavior.sh dismiss --repo R --finding N --manager --session S --reason TEXT
#                          [--line TEXT]
#   misbehavior.sh reopen --repo R --finding N --reason TEXT
#
#   Session modes:
#   misbehavior.sh ask --repo R --finding N [--record --session S] [--self | --to dispatcher]
#   misbehavior.sh answer --finding ID --ask sha256:HEX --slots FILE [--in S]
#   misbehavior.sh check --session S --block FILE --ref HASH
#
# read --finding prints one JSON object: the issue number and repository,
# the record (`finding`), its `status` (ok, edited, foreign or unparsed, with
# `why`), the derived `state` (open, traced, fix-named, closed-product,
# closed-local or dismissed), `closed_at`, and the product check's result
# (`product_check`: the line `close=product merged_at=<time>` or
# `refused=<reason>`). A finding's close time is the fix's merged_at for a
# product close, the person's answer for a local one a person chose, and the
# close's own record for one a manager made, never the issue's own closed_at;
# a closed issue whose fix no longer passes the check reads
# as not closed.
#
# It also carries `owed`, the step the finding owes with no tick input
# (lib/misbehavior.jq's mb_owed), in this order: closable, stopgap-live,
# ask-expired, ask-owed, judge-owed, person-owed, ask-pending, fix-pending,
# settled. A finding the manager judged `none` reads closable where it read
# judge-owed, so an expired or owed ask comes before it. `person_answer`
# ({decision, choice}, or null) is a person's answer that binds to the
# finding's latest question to a person; `judged`, the judgment on record of
# whether the finding is reserved for a person ({seq, by, reserved, reason,
# at}, or null); and `stopgaps`, the stopgaps lines of a product-closed
# finding (null otherwise). An ask that went out (`sent` or
# `self`) and that no account answers is ask-pending for 24 hours from its
# time and ask-expired from then on; one `refused`, or whose session
# is gone, is ask-expired at once. A fix that merged but fails the product
# check counts as no fix. Three of these need more than the issue: the
# stopgaps need the Standing rule rows (--rules, or --session's), so with
# neither a product-closed finding reads settled; a person's answer is
# resolved on this host only for a question --session raised, or one raised
# by a session it continues, so without it, or for another raiser, a raised
# question reads as still open; and judge-owed, or closable on the manager's
# own judgment, is printed only when --session may settle the finding itself
# (Who may settle a finding, below). A session is found by its name or its
# id, whichever the finding or --session holds. The words
# that hang on tick input (unreadable, refused, finding-new, account-in,
# fix-in) are never printed here. Every owed-step read takes the time from
# MISBEHAVIOR_NOW (YYYY-MM-DDTHH:MM[:SS]Z) when it is set, which is also the
# time a writer stamps on its record, so a test can stand in for the clock.
#
# read --open prints one line per finding in the repository that is open
# (`#<n> <state>`: open, traced or fix-named) and per product-closed one
# whose stopgaps still print end= (`#<n> closed-product end=s<n>...`), which
# needs --rules or --session for the rule rows. With --closed-by, the name of
# a session, it also prints one line per finding that session settled with
# --manager and nobody has reopened: `#<n> <closed-local|dismissed> by=manager
# class=<class> reason=<the reason, on one line>`. read --owed prints
# `#<n> <step>` for every finding in the repository whose opener is HASH,
# with its owed step as read --finding gives it, settled included. Both list
# an issue whose record can't be read as `skipped #<n> <status>` (edited,
# foreign or unparsed), since its state and its opener can't be trusted.
# read --owed first reads each finding's opener from its first audit comment,
# 50 findings to a request, and then fetches only the findings HASH opened and
# those whose opener can't be told, six at a time. So it doesn't list an
# edited or unparsed finding whose first audit comment names another run: that
# run's own read lists it. read --open fetches every finding, six at a time too.
#
# read --since/--until prints one `key: <json>` line per key: window,
# closed, closed_product, closed_local (a count; closed_local_by breaks it
# down), share_local, dismissed, share_dismissed, bar, over_bar, open,
# security_held, recurred_after_product_close, no_own_account, edited,
# unparsed, unlabelled, foreign. --json prints the same as one object.
# share_local is closed-local over closed, dismissals left out of both;
# share_dismissed is dismissed over closed plus dismissed; either is null
# when its denominator is 0. security_held is `unknown` here: security
# findings are never filed publicly, and this reader reads no host's held
# rows. An edited, foreign or unparsed issue is listed and counted nowhere
# else.
#
# stopgaps prints one line per stopgap the finding records (after its latest
# reopen): `end=s<n>` once the finding is closed by a product close, a
# published release of each fix's repository holds the fix's merge commit
# and the running version is at or past that release; `keep=s<n> unreleased
# <owner/repo>` or `keep=s<n> not-installed <owner/repo>` until then;
# `keep=s<n> local-close` for a locally closed finding, whose only correction
# must stay; `keep=s<n> end-refused` for a stopgap whose ending was refused;
# `keep=s<n> open` for a finding not closed; `owner=memory <label>` and
# `owner=rule-file <label>` for a correction only its owner can remove; and
# `keep=- no-row <seq>` for a brief or rule stopgap no Standing rule row
# matches. s<n> is the Standing rule row whose normalized words hash to the
# stopgap's rule_sha256, read from a coordinator session's rows
# (`state-stored-set.sh --session S --rules`) or from a file of the same JSON
# lines. The running version of a repository is --running's when given, the
# installed plugin's own version (.claude-plugin/plugin.json) for the
# plugin's repository, and otherwise the first X.Y.Z that `<repo name>
# --version` prints.
#
# Trust: an audit comment counts only when its author is the reading token's
# own account or has write, maintain or admin permission on the repository.
# An issue whose first audit comment fails that is `foreign`; a later one
# that fails it is ignored. The audit comments, in order, must rebuild an
# append-only record whose last body digest matches the issue body; a body
# changed since is `edited`, a broken chain `unparsed`.
#
# The product check, in the design's order: source-unknown, stopgap-only,
# then per product source output-unpaired, repo-not-allowed, no-merged-fix,
# wrong-repo, path-untouched, quote-unchanged and, for a self-opened finding,
# unreviewed-fix. A source passes when any one of its fixes passes, and a
# refusal names the latest fix's failure. A source may name the host
# repository, the plugin's own repository, or a tool it runs (koto, niwa).
#
# Limit: the record lives only in GitHub issues, so the reader works on
# GitHub hosts with issues enabled, and a misbehavior nobody opens as a
# finding appears in no count. Every count comes from the issues alone.
#
# Writers. Each reads the finding, appends one record (the list entry and its
# `records` line), and before anything reaches GitHub runs the outward text
# scan over every string the write adds: a token-shaped string refuses with
# `refused=security`; a control character, a host path, the subject's or
# opener's session name, or, on a public host, an owner/repo the forge
# doesn't confirm as public refuses with `refused=scan <why>`. It then
# re-reads the issue and refuses with `refused=stale` when the body, the
# comment count or the last comment changed since its first read. Only then
# does it replace the body and post one audit comment. open has no earlier
# issue to read or re-read: it scans the new issue's text and creates it.
# --observed-file reads the observation from a regular file under TMPDIR
# (lib/tmp-input.sh), never from a shell argument: text from outside the
# coordinator goes in a file it writes, so nothing in it runs in its shell.
# It takes the place of --observed, never both.
# open prints `opened=<n>`; open --security writes nothing and refuses,
# since a security finding is never filed publicly; a host with issues off
# refuses with
# `refused=issues-disabled`. Session names reach the issue only as 16-hex
# digests (refs). close --product runs the product check and closes only on
# `close=product`; --dry-run prints the check's line and writes nothing.
# close --local and dismiss read the cited answer from this host's koto
# store and refuse unless a person chose `local-close` (or `dismiss`) in
# answer to the finding's latest question to a person, after it was asked
# (`refused=local-needs-person`, `refused=answer-mismatch`). reopen undoes
# only a local close or a dismissal.
#
# An answer is matched by the choice its option stands for, never by how the
# option is worded: asked --option records which of the question's labels
# stands for which choice, and refuses a label the question doesn't offer
# (`refused=option`). For a question recorded without them, the answer has to
# be the word itself, or an option that alone holds one of the two words in
# its label or reason. Any other answer is no choice.
#
# Who may settle a finding. A finding that names a product source closes on a
# merged fix or on a person's answer. One that names none can also be settled
# by the run that recorded it, or a run that continues it, once an account is
# in. That run first records with judge which class the finding falls in, and
# why: `authority` when a step was taken without a grant, or a gate or
# permission prompt was got around; `owner-words` when an answer or
# instruction of the owner's was changed, invented or ignored; `lost-work`
# when work was lost; `none` only when it's clearly none of them. In doubt it
# takes the reserved class, since a later judgment can only reserve a finding
# judged none, and a close isn't asked about again. Judged none, the run
# closes it with close --local --manager, or dismisses it with dismiss
# --manager, and the record holds `closer: manager`, who, the class and the
# reason, which a close on a person's answer never does. --line takes the
# words of a correction the finding records and stores their digest, so
# whoever reads the close later can tell which recorded correction it rests
# on. Give it when the finding records one. A question to a person that is
# still open is taken back first, with withdraw. It takes the --reason and
# --line the close will take, and before it withdraws anything it checks all
# that would refuse that close, and looks for an answer in koto, on this
# machine and in every coordination run, which may still owe koto one. When it
# stops part way it names what it already took back, and run again it goes on
# from there. close and dismiss look again, at every question this run or one
# it continues raised, open or not; the read's `owed` looks only at koto's
# history of each and at whether koto still lists the sessions it went to, so
# it can say closable for a finding they then refuse. Only an answer koto
# counts, given by a person, is a person's answer. A question that was
# withdrawn, reversed or closed as needing no answer has none; one closed any
# other way, one holding an answer koto doesn't count, or one that went to a
# session koto no longer lists, stops the close as `question-unclear`. These
# four refuse with, among others: `not-recorder`;
# `own-finding`, the finding is about this run or one it continues;
# `lineage-unknown`, a run this one continues is gone from koto, so that can't
# be told; `product-source`; `no-account`; `ask-pending`; `judged`;
# `not-judged`; `reserved`, a person settles it; `person-answered`;
# `question-unclear`; `question-open`; and `line-mismatch`.
#
# Session modes. ask renders the fixed source question from the issue's
# fields, refusing a behavior line that already holds a Source form, a
# repository name or a file path, and prints it with `ask=sha256:<hex>`;
# --record first records it as the asking session's judgment `source ask
# <id>`. answer validates the slots, scans them, records them as the
# answering session's judgment `source account <id>` (in --in, or the
# session driving this harness), and prints the SOURCE ACCOUNT block. With the
# judgment it records the hash of the session's own name, when its job entry
# gives one, and says on stderr when none does (session_name_ref). check
# reads the block's decision back from koto and prints `mark=checked`, or
# `mark=refused <why>` when the digest, the account, the ask or the ref
# don't match (the ref may be the hash of the koto session the account is in
# or of the session name recorded with it) or the account was recorded by the
# asking session or under its harness (unless the ask was to itself), or
# `mark=unchecked <why>` when this host can't read the account's session.
# Only answer and ask --record call `koto decisions record`. Neither writes
# to GitHub: answer never calls gh, and ask only reads the issue.
#
# Stated limits. A finding may close locally or be dismissed on a person's
# recorded answer or on its manager's recorded judgment; the reader counts
# both under closed_local and dismissed. An answer to a question asked before
# a finding was reopened doesn't count after it. Findings are held only where
# GitHub issues are enabled: open on a repository with issues off records
# nothing.
#
# Exit codes:
#   read --finding   0 printed; 2 a read failed
#   read --open      0 printed; 2 a read failed
#   read --owed      0 printed; 2 a read failed (GitHub or koto)
#   read (window)    0 both shares at or under the bar (0.25), or nothing
#                    closed; 1 a share over the bar; 2 a read failed
#   stopgaps         0 printed; 1 the issue isn't a readable record (edited,
#                    foreign, unparsed); 2 a read failed
#   writers          0 written (or a dry run's close=product); 1 refused,
#                    nothing written; 2 a read or a write failed
#   ask              0 printed; 1 refused; 2 a read or koto failed
#   answer           0 recorded and printed; 1 refused; 2 koto failed
#   check            0 checked; 1 refused; 3 unchecked
#   64               usage
# A read fails on any gh failure (a rate limit among them), a search that
# reports incomplete results or more than GitHub's 1000-result cap, and a
# page of comments or pull request files that comes back short. A failed
# read prints nothing on stdout: never a partial count.
#
# Requires gh, jq and shasum or sha256sum, and koto for the session modes,
# close --local, dismiss, judge, withdraw, asked --option, and a read that
# resolves a person's answer. withdraw also needs shirabe. bash 3.2 floor: no
# associative arrays, no mapfile.

set -uo pipefail

PROG=misbehavior.sh
HERE=$(cd "$(dirname "$0")" && pwd)
PLUGIN_ROOT=$(cd "$HERE/.." && pwd)
LIB="$HERE/lib"
BAR=0.25
LABEL=misbehavior-finding
TOOL_REPOS="tsukumogami/koto tsukumogami/niwa"

usage() {
    sed -n '/^# Usage:/,/^# read --finding prints/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//' >&2
    exit 64
}

die_read() {
    echo "$PROG: read failed: $*" >&2
    exit 2
}

T=$(mktemp -d "${TMPDIR:-/tmp}/misbehavior.XXXXXX") || { echo "$PROG: no temporary directory" >&2; exit 2; }
trap 'rm -rf "$T"' EXIT

mjq() { jq -L "$LIB" "$@"; }

# holds <what> <jq arguments>...: 0 when jq prints true and 1 when it prints
# false. Anything else, a jq that fails included, ends the read, so a value
# that can't be read is never taken for a no.
holds() {
    local what=$1 v
    shift
    v=$(mjq "$@" 2>/dev/null) || v=
    case "$v" in true) return 0 ;; false) return 1 ;; esac
    die_read "$what can't be read"
}

# count_of <what> <jq arguments>...: sets COUNT to the whole number jq prints;
# anything else ends the read.
count_of() {
    local what=$1
    shift
    COUNT=$(mjq "$@" 2>/dev/null) || COUNT=
    [[ $COUNT =~ ^[0-9]+$ ]] || die_read "$what can't be read"
}

sha256_file() {
    if command -v shasum >/dev/null 2>&1; then
        shasum -a 256 "$1" | cut -d' ' -f1
    else
        sha256sum "$1" | cut -d' ' -f1
    fi
}

# gh_get <api path> <out file>: 0 read, 3 not found (HTTP 404); any other
# failure ends the read.
gh_get() {
    if gh api "$1" >"$2" 2>"$T/gh.err"; then
        return 0
    fi
    if grep -q 'HTTP 404' "$T/gh.err"; then
        return 3
    fi
    die_read "gh api $1: $(tr '\n' ' ' <"$T/gh.err" | cut -c1-300)"
}

# ---- argument parsing -------------------------------------------------------

[ $# -ge 1 ] || usage
MODE=$1
shift
REPO= OWNER= FINDING= SINCE= UNTIL= JSON=0 RULES= SESSION=
OBSERVED= OBS_FILE= OBS_GIVEN=0 ROLE=worker SUBJECT= OPENER= SUBJECT_OPENS=0 RECURS= SECURITY=0 WRITER=coordinator
RECORD=0 SELF=0 TO= TO_REF= ASK= SLOTS= IN= BLOCK= REF= READING= SOURCE= FROM= PR=
PRODUCT=0 LOCAL=0 DRY_RUN=0 ANSWER= REASON= STOPGAP= END_REFUSED= WHY= LEVEL=0 OUTCOME=
QUESTION= ANSWERS= VIA=relay OPEN=0 OWED=0
OPT_CLOSE= OPT_DISMISS= RESERVED= MANAGER=0 LINE= CLOSED_BY=
: >"$T/running"
while [ $# -gt 0 ]; do
    case "$1" in
        --repo) [ $# -ge 2 ] || usage; REPO=$2; shift 2 ;;
        --owner) [ $# -ge 2 ] || usage; OWNER=$2; shift 2 ;;
        --finding) [ $# -ge 2 ] || usage; FINDING=$2; shift 2 ;;
        --since) [ $# -ge 2 ] || usage; SINCE=$2; shift 2 ;;
        --until) [ $# -ge 2 ] || usage; UNTIL=$2; shift 2 ;;
        --json) JSON=1; shift ;;
        --open) OPEN=1; shift ;;
        --owed) OWED=1; shift ;;
        --closed-by) [ $# -ge 2 ] && [ -n "$2" ] || usage; CLOSED_BY=$2; shift 2 ;;
        --rules) [ $# -ge 2 ] || usage; RULES=$2; shift 2 ;;
        --session) [ $# -ge 2 ] || usage; SESSION=$2; shift 2 ;;
        --running) [ $# -ge 2 ] || usage
                   case "$2" in */*=?*) printf '%s\n' "$2" >>"$T/running" ;; *) usage ;; esac
                   shift 2 ;;
        --observed) [ $# -ge 2 ] && [ "$OBS_GIVEN" = 0 ] || usage; OBSERVED=$2; OBS_GIVEN=1; shift 2 ;;
        --observed-file) [ $# -ge 2 ] && [ "$OBS_GIVEN" = 0 ] && [ -n "$2" ] || usage; OBS_FILE=$2; OBS_GIVEN=1; shift 2 ;;
        --role) [ $# -ge 2 ] || usage; ROLE=$2; shift 2 ;;
        --subject) [ $# -ge 2 ] || usage; SUBJECT=$2; shift 2 ;;
        --opener) [ $# -ge 2 ] || usage; OPENER=$2; shift 2 ;;
        --subject-opens) SUBJECT_OPENS=1; shift ;;
        --recurs) [ $# -ge 2 ] || usage; RECURS=$2; shift 2 ;;
        --security) SECURITY=1; shift ;;
        --writer) [ $# -ge 2 ] || usage; WRITER=$2; shift 2 ;;
        --record) RECORD=1; shift ;;
        --self) SELF=1; shift ;;
        --to) [ $# -ge 2 ] || usage; TO=$2; shift 2 ;;
        --to-ref) [ $# -ge 2 ] || usage; TO_REF=$2; shift 2 ;;
        --ask) [ $# -ge 2 ] || usage; ASK=$2; shift 2 ;;
        --slots) [ $# -ge 2 ] || usage; SLOTS=$2; shift 2 ;;
        --in) [ $# -ge 2 ] || usage; IN=$2; shift 2 ;;
        --block) [ $# -ge 2 ] || usage; BLOCK=$2; shift 2 ;;
        --ref) [ $# -ge 2 ] || usage; REF=$2; shift 2 ;;
        --reading) [ $# -ge 2 ] || usage; READING=$2; shift 2 ;;
        --source) [ $# -ge 2 ] || usage; SOURCE=$2; shift 2 ;;
        --from) [ $# -ge 2 ] || usage; FROM=$2; shift 2 ;;
        --pr) [ $# -ge 2 ] || usage; PR=$2; shift 2 ;;
        --product) PRODUCT=1; shift ;;
        --local) LOCAL=1; shift ;;
        --dry-run) DRY_RUN=1; shift ;;
        --answer) [ $# -ge 2 ] || usage; ANSWER=$2; shift 2 ;;
        --reason) [ $# -ge 2 ] || usage; REASON=$2; shift 2 ;;
        --stopgap) [ $# -ge 2 ] || usage; STOPGAP=$2; shift 2 ;;
        --end-refused) [ $# -ge 2 ] || usage; END_REFUSED=$2; shift 2 ;;
        --why) [ $# -ge 2 ] || usage; WHY=$2; shift 2 ;;
        --level) [ $# -ge 2 ] || usage; LEVEL=$2; shift 2 ;;
        --outcome) [ $# -ge 2 ] || usage; OUTCOME=$2; shift 2 ;;
        --question) [ $# -ge 2 ] || usage; QUESTION=$2; shift 2 ;;
        --option) [ $# -ge 2 ] || usage
                  case "$2" in
                      local-close=?*) [ -z "$OPT_CLOSE" ] || usage; OPT_CLOSE=${2#*=} ;;
                      dismiss=?*) [ -z "$OPT_DISMISS" ] || usage; OPT_DISMISS=${2#*=} ;;
                      *) usage ;;
                  esac
                  shift 2 ;;
        --reserved) [ $# -ge 2 ] || usage; RESERVED=$2; shift 2 ;;
        --manager) MANAGER=1; shift ;;
        --line) [ $# -ge 2 ] && [ -n "$2" ] || usage; LINE=$2; shift 2 ;;
        --answers) [ $# -ge 2 ] || usage; ANSWERS=$2; shift 2 ;;
        --via) [ $# -ge 2 ] || usage; VIA=$2; shift 2 ;;
        *) usage ;;
    esac
done

valid_repo() { [[ $1 =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]]; }
valid_date() { [[ $1 =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]]; }
valid_num() { [[ $1 =~ ^[1-9][0-9]*$ ]]; }
valid_hash() { [[ $1 =~ ^[0-9a-f]{16}$ ]]; }
valid_digest() { [[ $1 =~ ^sha256:[0-9a-f]{64}$ ]]; }
valid_session() { [[ $1 =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$ ]]; }
valid_identity() { [[ $1 =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,127}/[0-9]{12}$ ]]; }

# A writer names its issue by --repo and --finding, and nothing a reader takes.
writer_args() {
    valid_repo "$REPO" && valid_num "$FINDING" || usage
    [ -z "$OWNER$SINCE$UNTIL" ] && [ "$JSON" = 0 ] || usage
    case "$WRITER" in coordinator|run) ;; *) usage ;; esac
}

# A manager's close names its session and gives a reason, and cites no answer.
manager_args() { valid_session "$SESSION" && [ -n "$REASON" ] && [ -z "$ANSWER" ]; }

# --manager belongs to close and dismiss, --line to those with --manager and to
# withdraw, --option to asked, --closed-by to read --open.
[ -z "$CLOSED_BY" ] || { [ "$MODE" = read ] && [ "$OPEN" = 1 ] && valid_session "$CLOSED_BY"; } || usage
[ "$MANAGER" = 0 ] || [ "$MODE" = close ] || [ "$MODE" = dismiss ] || usage
[ -z "$LINE" ] || [ "$MANAGER" = 1 ] || [ "$MODE" = withdraw ] || usage
[ -z "$OPT_CLOSE$OPT_DISMISS" ] || [ "$MODE" = asked ] || usage
# The observation's file is open's alone.
[ -z "$OBS_FILE" ] || [ "$MODE" = open ] || usage
case "$MODE" in
    read)
        [ "$OPEN$OWED" != 11 ] || usage
        [ -z "$SESSION" ] || valid_session "$SESSION" || usage
        if [ "$OPEN$OWED" != 00 ]; then
            valid_repo "$REPO" && [ -z "$FINDING$OWNER$SINCE$UNTIL" ] && [ "$JSON" = 0 ] || usage
            if [ "$OWED" = 1 ]; then valid_hash "$OPENER" && [ -n "$SESSION" ] || usage
            else [ -z "$OPENER" ] || usage; fi
        elif [ -n "$FINDING" ]; then
            valid_num "$FINDING" && valid_repo "$REPO" && [ "$JSON" = 1 ] || usage
            [ -z "$OWNER$SINCE$UNTIL$OPENER" ] || usage
        else
            [ -z "$OPENER" ] || usage
            valid_date "$SINCE" && valid_date "$UNTIL" || usage
            [[ ! $SINCE > $UNTIL ]] || usage
            [ -z "$RULES$SESSION" ] || usage
            if [ -n "$REPO" ]; then valid_repo "$REPO" && [ -z "$OWNER" ] || usage
            else [[ $OWNER =~ ^[A-Za-z0-9_.-]+$ ]] || usage; fi
        fi ;;
    stopgaps)
        valid_num "$FINDING" && valid_repo "$REPO" || usage
        [ -z "$OWNER$SINCE$UNTIL" ] && [ "$JSON" = 0 ] || usage
        [ -z "$RULES" ] || [ -z "$SESSION" ] || usage ;;
    open)
        valid_repo "$REPO" && [ -z "$FINDING$OWNER$SINCE$UNTIL" ] || usage
        if [ -n "$OBS_FILE" ]; then
            # shellcheck source=lib/tmp-input.sh
            . "$LIB/tmp-input.sh" || exit 64
            OBSERVED=$(tmp_input_read "$PROG" --observed-file "$OBS_FILE") || exit 64
        fi
        [ -n "$OBSERVED" ] && valid_session "$SUBJECT" && valid_session "$OPENER" || usage
        case "$ROLE" in worker|coordinator|run) ;; *) usage ;; esac
        case "$WRITER" in coordinator|run) ;; *) usage ;; esac
        [ -z "$RECURS" ] || valid_num "$RECURS" || usage ;;
    asked)
        writer_args
        case "$TO" in worker|self|dispatcher|person) ;; *) usage ;; esac
        case "$OUTCOME" in sent|self|raised|refused|worker_gone) ;; *) usage ;; esac
        [[ $LEVEL =~ ^[0-2]$ ]] || usage
        [ -z "$TO_REF" ] || valid_hash "$TO_REF" || usage
        if [ -n "$OPT_CLOSE$OPT_DISMISS" ]; then
            [ "$TO$OUTCOME" = personraised ] && [ -n "$OPT_CLOSE" ] && [ -n "$OPT_DISMISS" ] || usage
        fi
        if [ "$TO" = person ]; then valid_identity "$QUESTION" && [ -z "$ASK" ] || usage
        else
            # An ask that went out names its digest; one refused or never
            # delivered may have none.
            [ -z "$QUESTION" ] || usage
            case "$OUTCOME" in sent|self) valid_digest "$ASK" || usage ;; *) [ -z "$ASK" ] || valid_digest "$ASK" || usage ;; esac
        fi ;;
    account)
        writer_args
        case "$VIA" in relay|direct) ;; *) usage ;; esac
        [ -z "$ANSWERS" ] || valid_num "$ANSWERS" || usage
        if [ -n "$BLOCK" ]; then
            [ -z "$READING" ] && valid_session "$SESSION" && valid_hash "$REF" || usage
        else
            [ -n "$READING" ] && [ -z "$SESSION$REF" ] || usage
        fi ;;
    source)
        writer_args
        [ -n "$SOURCE" ] || usage
        [ -z "$FROM" ] || [[ $FROM =~ ^account\ [1-9][0-9]*$ ]] || usage ;;
    stopgap)
        writer_args
        if [ -n "$END_REFUSED" ]; then
            [[ $END_REFUSED =~ ^s[1-9][0-9]*$ ]] && [ -z "$STOPGAP" ] || usage
            case "$WHY" in not-found|changed|write-failed) ;; *) usage ;; esac
            [ -n "$RULES$SESSION" ] && { [ -z "$RULES" ] || [ -z "$SESSION" ]; } || usage
        else
            [ -n "$STOPGAP" ] && [ -z "$WHY$RULES$SESSION" ] || usage
        fi ;;
    fix)
        writer_args
        valid_num "$SOURCE" && [[ $PR =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+#[1-9][0-9]*$ ]] || usage ;;
    close)
        writer_args
        if [ "$PRODUCT" = 1 ]; then [ "$LOCAL$MANAGER" = 00 ] && [ -z "$ANSWER" ] || usage
        elif [ "$MANAGER" = 1 ]; then [ "$LOCAL$DRY_RUN" = 10 ] && manager_args || usage
        else [ "$LOCAL" = 1 ] && [ "$DRY_RUN" = 0 ] && valid_identity "$ANSWER" || usage; fi ;;
    dismiss)
        writer_args
        [ "$PRODUCT$LOCAL$DRY_RUN" = 000 ] || usage
        if [ "$MANAGER" = 1 ]; then manager_args || usage; else valid_identity "$ANSWER" || usage; fi ;;
    judge)
        writer_args
        case "$RESERVED" in none|authority|owner-words|lost-work) ;; *) usage ;; esac
        manager_args || usage ;;
    withdraw)
        writer_args
        manager_args || usage ;;
    reopen)
        writer_args
        [ -n "$REASON" ] || usage ;;
    ask)
        valid_repo "$REPO" && valid_num "$FINDING" || usage
        if [ "$RECORD" = 1 ]; then valid_session "$SESSION" || usage; else [ -z "$SESSION" ] || usage; fi
        [ -z "$TO" ] || [ "$TO" = dispatcher ] || usage
        [ "$SELF" = 0 ] || [ -z "$TO" ] || usage ;;
    answer)
        [[ $FINDING =~ ^[0-9a-f]{16}$ ]] && valid_digest "$ASK" && [ -n "$SLOTS" ] || usage
        [ -z "$REPO$SESSION" ] || usage
        [ -z "$IN" ] || valid_session "$IN" || usage ;;
    check)
        valid_session "$SESSION" && [ -n "$BLOCK" ] && valid_hash "$REF" || usage
        [ -z "$REPO$FINDING" ] || usage ;;
    *) usage ;;
esac

# hash16 <text>: the 16-hex prefix of the text's sha256, the form a session or
# a lineage is named by in the record.
hash16() {
    printf '%s' "$1" >"$T/hash.in"
    sha256_file "$T/hash.in" | cut -c1-16
}

# The time a write stamps and an owed-step read measures from: MISBEHAVIOR_NOW
# when set, so a test can stand in for the clock, else the host's clock.
if [ -n "${MISBEHAVIOR_NOW:-}" ] \
    && ! [[ $MISBEHAVIOR_NOW =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}(:[0-9]{2})?Z$ ]]; then
    echo "$PROG: MISBEHAVIOR_NOW is not YYYY-MM-DDTHH:MM[:SS]Z" >&2
    exit 64
fi
now_utc() {
    if [ -n "${MISBEHAVIOR_NOW:-}" ]; then printf '%s\n' "$MISBEHAVIOR_NOW"
    else date -u +%Y-%m-%dT%H:%M:%SZ; fi
}

# ---- which session, and which it continues ----------------------------------------

koto_err() { tr '\n' ' ' <"$T/koto.err" | cut -c1-300; }

# find_session <name or id>: sets FOUND_NAME and FOUND_ID from koto's session
# list, both empty when the list has no such session. A list that can't be
# read, an empty answer included, ends the read. $T/klist.err keeps what koto
# said beside the list, which names each session it left out as unreadable.
find_session() {
    if [ ! -f "$T/klist.json" ]; then
        koto session list >"$T/klist.tmp" 2>"$T/klist.err" </dev/null \
            || { cp "$T/klist.err" "$T/koto.err"; die_read "koto session list: $(koto_err)"; }
        jq -e 'type == "array"' "$T/klist.tmp" >/dev/null 2>&1 || die_read "koto session list printed no list"
        mv "$T/klist.tmp" "$T/klist.json"
    fi
    jq -r --arg s "$1" '[ .[] | objects | select((.id | type) == "string" and (.session_id | type) == "string") ] as $l
        | ([ $l[] | select(.id == $s) ] + [ $l[] | select(.session_id == $s) ])[0] // {} | .id // "", .session_id // ""' \
        "$T/klist.json" >"$T/found.txt" || die_read "koto session list can't be read"
    { IFS= read -r FOUND_NAME; IFS= read -r FOUND_ID; } <"$T/found.txt"
}

# load_lineage: $T/lineage.tsv, one `name hash<TAB>id hash<TAB>id<TAB>name`
# line for --session and one for each session it continues, in koto's own
# record of who continues whom, walked back run by run. Empty when koto lists
# no such session. A session no longer listed has `-` for its id and that
# hash; what it continued can't be told, and $T/lineage.broken says so. A list
# that can't be written ends the read.
load_lineage() {
    local name i=1 failed="the list of the sessions $SESSION continues can't be written"
    [ ! -f "$T/lineage.tsv" ] || return 0
    : >"$T/lineage.tmp" && : >"$T/queue.txt" || die_read "$failed"
    find_session "$SESSION"
    [ -z "$FOUND_ID" ] || printf '%s\n' "$FOUND_NAME" >"$T/queue.txt" || die_read "$failed"
    while name=$(sed -n "${i}p" "$T/queue.txt") || die_read "$failed"; [ -n "$name" ]; do
        i=$((i + 1))
        find_session "$name"
        if [ -z "$FOUND_ID" ]; then
            printf '%s\t-\t-\t%s\n' "$(hash16 "$name")" "$name" >>"$T/lineage.tmp" \
                && : >"$T/lineage.broken" || die_read "$failed"
            continue
        fi
        printf '%s\t%s\t%s\t%s\n' "$(hash16 "$FOUND_NAME")" "$(hash16 "$FOUND_ID")" "$FOUND_ID" "$FOUND_NAME" >>"$T/lineage.tmp" \
            || die_read "$failed"
        bash "$PLUGIN_ROOT/skills/coordinate/scripts/state-read.sh" --predecessors --session "$FOUND_NAME" \
            </dev/null >"$T/preds.txt" 2>"$T/koto.err" || die_read "the sessions $FOUND_NAME continues: $(koto_err)"
        awk 'NR == FNR { seen[$0] = 1; next } NF && !seen[$0]++' "$T/queue.txt" "$T/preds.txt" >"$T/more.txt" \
            && cat "$T/more.txt" >>"$T/queue.txt" || die_read "$failed"
    done
    mv "$T/lineage.tmp" "$T/lineage.tsv" && [ -f "$T/lineage.tsv" ] || die_read "$failed"
}

in_lineage() { awk -F'\t' -v r="$1" '$1 == r || $2 == r { f = 1 } END { exit !f }' "$T/lineage.tsv"; }

# own_finding <read file>: 0 when the finding is about this run: opened as
# one about its opener, or its subject is this session, by name or id, a
# session it continues, or this harness session; 1 when it isn't; 2 when it
# isn't about any session known here and an older one can't be told. Needs
# load_lineage.
own_finding() {
    local ref h=${CLAUDE_CODE_SESSION_ID:-}
    ! holds "whom the finding is about" '.finding.self_opened == true' "$1" || return 0
    ref=$(jq -r '.finding.subject.ref // ""' "$1") || die_read "whom the finding is about can't be read"
    if [ -n "$ref" ]; then
        ! in_lineage "$ref" || return 0
        [ -z "$h" ] || [ "$(hash16 "$h")" != "$ref" ] || return 0
        [ "$(session_name_ref)" != "$ref" ] || return 0
    fi
    [ ! -f "$T/lineage.broken" ] || return 2
    return 1
}

# ---- a question to a person, and its answer ----------------------------------------

# find_raiser <question ref>: sets RAISER_NAME and RAISER_ID to the session a
# question's ref names, by name or by id: --session or a session it continues.
# The sessions it continues are read only when it isn't --session's own. Both
# empty for any other session, one it continues that koto no longer lists
# included; but when koto leaves one it continues out as unreadable, the
# question may be that one's, so the read ends.
find_raiser() {
    local s
    RAISER_NAME= RAISER_ID=
    [ -n "$SESSION" ] || return 0
    find_session "$SESSION"
    [ -n "$FOUND_ID" ] || return 0
    if [ "$(hash16 "$FOUND_NAME")" = "$1" ] || [ "$(hash16 "$FOUND_ID")" = "$1" ]; then
        RAISER_NAME=$FOUND_NAME RAISER_ID=$FOUND_ID
    else
        load_lineage
        awk -F'\t' -v OFS='\t' -v r="$1" '($1 == r || $2 == r) && $3 != "-" { print $3, $4; exit }' \
            "$T/lineage.tsv" >"$T/raiser.txt" || die_read "a question to a person can't be read"
        IFS="$(printf '\t')" read -r RAISER_ID RAISER_NAME <"$T/raiser.txt" || true
        [ -z "$RAISER_ID" ] || return 0
        awk -F'\t' '$3 == "-" { print $4 }' "$T/lineage.tsv" >"$T/unlisted.txt" \
            || die_read "a question to a person can't be read"
        while IFS= read -r s; do
            ! left_out "$s" || die_read "koto can't read session $s: $(tr '\n' ' ' <"$T/klist.err" | cut -c1-300)"
        done <"$T/unlisted.txt"
    fi
}

# answer_raiser <answer file> <question ref>: sets ANSWER_REF to the ref when
# the session the answer names as the question's raiser is the one the ref
# names, whichever of its name and id each holds, else to that session's own
# hash, which binds to nothing.
answer_raiser() {
    local named
    named=$(jq -r '.decision.target.id // ""' "$1")
    ANSWER_REF=$(hash16 "$named")
    [ "$ANSWER_REF" != "$2" ] && [ -n "$named" ] || return 0
    find_session "$named"
    [ -n "$FOUND_ID" ] || return 0
    if [ "$(hash16 "$FOUND_NAME")" = "$2" ] || [ "$(hash16 "$FOUND_ID")" = "$2" ]; then ANSWER_REF=$2; fi
}

# answer_choice <answer file> <ask file>: sets CHOICE to local-close, dismiss
# or "", the choice the answered option stands for: the one whose label the
# ask records; for an ask with no labels, the answer's own word when it is one
# of the two, else what the question's stored content says of the option
# (mb_content_choice). An answer that is none of these is no choice.
answer_choice() {
    local said d id
    CHOICE=
    jq -j '.option // .decision.subject.option // .decision.subject.text // "" | strings' "$1" >"$T/said.txt"
    if jq -e '.options != null' "$2" >/dev/null; then
        d="sha256:$(sha256_file "$T/said.txt")"
        CHOICE=$(jq -r --arg d "$d" '[ .options | to_entries[] | select(.value == $d) | .key ]
            | if length == 1 then .[0] else "" end' "$2")
        return 0
    fi
    said=$(jq -r '.decision.subject.text // ""' "$1")
    case "$said" in local-close|dismiss) CHOICE=$said; return 0 ;; esac
    find_session "$(jq -r '.decision.target.id // ""' "$1")"
    id=$(jq -r '.decision.target.decision // ""' "$1")
    [ -n "$FOUND_ID" ] && [[ $id =~ ^[0-9]{12}$ ]] || return 0
    if ! koto decisions content read -- "$FOUND_ID/$id" >"$T/content.q.json" 2>"$T/koto.err" </dev/null; then
        # A question stored with no content has nothing to match against.
        ! grep -q '"decision_not_found"' "$T/content.q.json" "$T/koto.err" || return 0
        die_read "koto decisions content read $FOUND_ID/$id: $(koto_err)"
    fi
    CHOICE=$(mjq -r --rawfile c "$T/said.txt" 'include "misbehavior"; mb_content_choice($c)' "$T/content.q.json") \
        || die_read "the content of question $FOUND_ID/$id can't be read"
}

# question_end <history file> <identity>: sets END and WHY to how koto says
# the question stands (mb_question_end). One it can't say ends the read.
question_end() {
    mjq -r 'include "misbehavior"; mb_question_end | .end, (.why // "")' "$1" >"$T/end.txt" 2>/dev/null \
        || die_read "the history of question $2 can't be read$(taken_back)"
    { IFS= read -r END; IFS= read -r WHY; } <"$T/end.txt"
}

# went_to <history file> <identity>: leave in $T/asked.txt the sessions the
# question was addressed to, one name a line.
went_to() {
    jq -r '.addressees[] | select(.kind == "session") | .name | strings' "$1" >"$T/asked.txt" 2>/dev/null \
        || die_read "whom question $2 was addressed to can't be read"
}

# left_out <session>: 0 when koto left the session out of its list because it
# can't read it. Needs find_session's read of the list.
left_out() { grep -qF " $1 " "$T/klist.err"; }

# question_state <ask file> <out>: where a question to a person stands,
# one object: `state` as mb_owed takes it; `here`, whether the question is one
# --session or a session it continues raised, so koto
# can say how it stands; `answered`, whether it ended `answered` or `unclear`
# (mb_question_end) or went to a session koto no longer lists; `raiser` and
# `identity`, for one that is here; and for a bound answer its `decision` and
# `choice`. A koto read that fails ends the read.
question_state() {
    local ask=$1 out=$2 q ref qid as aid answered=false open s
    echo '{"state": "unbound"}' >"$out" || die_read "a question to a person can't be read"
    q=$(jq -r '.question // ""' "$ask") || die_read "a question to a person can't be read"
    [ "$(jq -r '.outcome // ""' "$ask")" = raised ] && [[ $q =~ ^[0-9a-f]{16}/[0-9]{12}$ ]] || return 0
    ref=${q%/*} qid=${q#*/}
    find_raiser "$ref"
    if [ -z "$RAISER_ID" ]; then
        echo '{"state": "open"}' >"$out" || die_read "a question to a person can't be read"
        return
    fi
    koto decisions history -- "$RAISER_ID/$qid" >"$T/history.json" 2>"$T/koto.err" </dev/null \
        || die_read "koto decisions history $RAISER_ID/$qid: $(koto_err)"
    question_end "$T/history.json" "$RAISER_ID/$qid"
    case "$END" in answered|unclear) answered=true ;; esac
    went_to "$T/history.json" "$RAISER_ID/$qid"
    while IFS= read -r s; do
        find_session "$s"
        [ -n "$FOUND_ID" ] || left_out "$s" || answered=true
    done <"$T/asked.txt"
    open=$(jq '.open' "$T/history.json")
    jq -n --arg s "$([ "$open" = true ] && echo open || echo unbound)" --argjson a "$answered" \
        --arg n "$RAISER_NAME" --arg i "$RAISER_ID/$qid" \
        '{state: $s, here: true, answered: $a, raiser: $n, identity: $i}' >"$out" \
        || die_read "a question to a person can't be read"
    [ "$open" = false ] || return 0
    as=$(jq -r '.answer | select(.outcome != "withdrawn") | .session // ""' "$T/history.json")
    aid=$(jq -r '.answer | select(.outcome != "withdrawn") | .id // ""' "$T/history.json")
    valid_session "$as" && [[ $aid =~ ^[0-9]{12}$ ]] || return 0
    koto decisions show "$as" "$aid" >"$T/pshow.json" 2>"$T/koto.err" </dev/null \
        || die_read "koto decisions show $as $aid: $(koto_err)"
    holds "answer $as/$aid" '(.decision.decider.kind | type) == "string"' "$T/pshow.json" \
        || die_read "answer $as/$aid names nobody who gave it"
    answer_raiser "$T/pshow.json" "$ref"
    mjq -e --slurpfile a "$ask" --arg raiser "$ANSWER_REF" 'include "misbehavior"; mb_answer_binds($a[0]; $raiser)' \
        "$T/pshow.json" >/dev/null || return 0
    answer_choice "$T/pshow.json" "$ask"
    [ -z "$CHOICE" ] || jq -n --arg d "$as/$aid" --arg c "$CHOICE" --arg n "$RAISER_NAME" --arg i "$RAISER_ID/$qid" \
        '{state: "bound", here: true, answered: true, raiser: $n, identity: $i, decision: $d, choice: $c}' >"$out" \
        || die_read "a question to a person can't be read"
}

# person_questions <view file> <out>: every question to a person in the view,
# oldest first, as one array of what question_state gives. A reopened
# finding's view starts at the reopening, so earlier questions aren't in it.
person_questions() {
    local n i=0
    count_of "the questions to a person" '[ (.asks // [])[] | select(.to == "person") ] | length' "$1"
    n=$COUNT
    echo '[]' >"$2" || die_read "the questions to a person can't be read"
    while [ "$i" -lt "$n" ]; do
        jq --argjson i "$i" '[ .asks[] | select(.to == "person") ][$i]' "$1" >"$T/pq.json" \
            || die_read "a question to a person can't be read"
        question_state "$T/pq.json" "$T/qstate.json"
        jq -s '.[0] + [.[1]]' "$2" "$T/qstate.json" >"$2.tmp" && mv "$2.tmp" "$2" \
            || die_read "a question to a person can't be read"
        i=$((i + 1))
    done
}

# ---- the session modes: koto only ------------------------------------------------

# koto_record <session> <what> <reason file> [<evidence>]: record a judgment in
# the session, with the evidence pointer when one is given, and print its id.
# The only `koto decisions record` in this script; only `answer` and
# `ask --record` call it, which the structure test holds.
koto_record() {
    koto decisions record "$1" --kind judgment --outcome settled --by session \
        --subject "what=$2" ${4:+--evidence "$4"} --reason "$(cat "$3")" >"$T/rec.json" 2>"$T/koto.err" || return 2
    jq -r '.id // empty' "$T/rec.json"
}

# resolve_own_session: the session `answer` records in, chosen the way
# `shirabe question` chooses: --in when given; else, for this harness
# session ($CLAUDE_CODE_SESSION_ID), the one live workflow session its newest
# anchor holds by a held-by link, or the anchor itself, opened when there is
# none. Prints the name; 1 with no harness session, 2 when koto fails.
resolve_own_session() {
    local h=${CLAUDE_CODE_SESSION_ID:-} anchor held
    if [ -n "$IN" ]; then printf '%s' "$IN"; return 0; fi
    [[ $h =~ ^[A-Za-z0-9._-]+$ ]] || return 1
    koto session list >"$T/sessions.json" 2>"$T/koto.err" || return 2
    anchor=$(jq -r --arg h "$h" '
        [ .[] | select(.kind == "anchor") | .id as $id
          | ($id | ltrimstr("anchor-" + $h)) as $rest
          | select(($id | startswith("anchor-" + $h)) and ($rest == "" or ($rest | test("^-s[0-9]+$"))))
          | {id: $id, n: (if $rest == "" then 0 else ($rest | ltrimstr("-s") | tonumber) end)} ]
        | max_by(.n) | .id // empty' "$T/sessions.json") || return 2
    if [ -z "$anchor" ]; then
        koto session anchor open --harness-session="$h" --source=other >"$T/anchor.out" 2>"$T/koto.err" || return 2
        anchor=$(sed -n 's/^anchor=//p' "$T/anchor.out" | sed -n 1p)
        [ -n "$anchor" ] || return 2
        printf '%s' "$anchor"
        return 0
    fi
    koto session hierarchy --json -- "$anchor" >"$T/hier.json" 2>"$T/koto.err" || return 2
    held=$(jq -r --arg a "$anchor" '[ (.members // [])[]
            | select(.kind == "koto_session" and .alive == true
                     and any((.joined_by // [])[]; .via == "held-by link" and .target == $a)) | .name ]
        | if length == 1 then .[0] else empty end' "$T/hier.json") || return 2
    printf '%s' "${held:-$anchor}"
}

# session_name_ref: the hash of this harness session's own name, the one a
# session listing shows, which can differ from the koto session it records in.
# Claude Code keeps it as `name` in the job entry, $CLAUDE_JOB_DIR/state.json,
# read only when the entry is this session's: a resumed session can hold an
# entry with another id. Prints nothing when there is no such name.
session_name_ref() {
    local h=${CLAUDE_CODE_SESSION_ID:-} entry=${CLAUDE_JOB_DIR:-}/state.json name
    [ -n "$h" ] && [ -n "${CLAUDE_JOB_DIR:-}" ] && [ -f "$entry" ] || return 0
    name=$(jq -r --arg h "$h" 'select(.sessionId == $h) | .name | strings' "$entry" 2>"$T/jq.err") || return 0
    [ -z "$name" ] || hash16 "$name"
}

# mode_answer: record the session's own account as a koto judgment in the
# session it runs from and print the SOURCE ACCOUNT block.
mode_answer() {
    local why own id digest name_ref
    [ -f "$SLOTS" ] || { echo "$PROG: no such slots file: $SLOTS" >&2; exit 64; }
    if ! jq -e . "$SLOTS" >"$T/slots.json" 2>"$T/jq.err"; then
        echo "refused=slots the slots file is not JSON"; exit 1
    fi
    why=$(mjq -r 'include "misbehavior"; mb_slots_problem // ""' "$T/slots.json")
    if [ -n "$why" ]; then echo "refused=slots $why"; exit 1; fi
    why=$(mjq -r 'include "misbehavior"; [.[]] | mb_scan_local([])' "$T/slots.json")
    if [ -n "$why" ]; then echo "refused=slots ${why#* }"; exit 1; fi
    jq -cS --arg f "$FINDING" --arg a "$ASK" '. + {finding: $f, ask: $a}' "$T/slots.json" | tr -d '\n' >"$T/account.json"
    if [ "$(wc -c <"$T/account.json" | tr -d ' ')" -gt 1500 ]; then
        echo "refused=slots the account is over 1500 bytes"; exit 1
    fi
    own=$(resolve_own_session)
    case $? in
        0) ;;
        1) echo "refused=no-session no --in and no harness session to answer from"; exit 1 ;;
        *) echo "$PROG: koto failed: $(tr '\n' ' ' <"$T/koto.err" | cut -c1-300)" >&2; exit 2 ;;
    esac
    # check_block matches this pointer's exact form, `session-name:<16 hex>`.
    name_ref=$(session_name_ref)
    id=$(koto_record "$own" "source account $FINDING" "$T/account.json" ${name_ref:+"session-name:$name_ref"}) || {
        echo "$PROG: koto could not record the judgment: $(tr '\n' ' ' <"$T/koto.err" | cut -c1-300)" >&2; exit 2; }
    [[ $id =~ ^[0-9]{12}$ ]] || { echo "$PROG: koto recorded the judgment but printed no id" >&2; exit 2; }
    [ -n "$name_ref" ] || echo "$PROG: no session name is recorded with this account (no name could be read from a job entry of this session's own), so a check by that name refuses it" >&2
    digest="sha256:$(sha256_file "$T/account.json")"
    printf '=== SOURCE ACCOUNT ===\nfinding=%s\nsession=%s\nid=%s\ndigest=%s\naccount=%s\n=== END SOURCE ACCOUNT ===\n' \
        "$FINDING" "$own" "$id" "$digest" "$(cat "$T/account.json")"
}

# check_block <asking session> <block file> <ref>: the read-only check of a
# SOURCE ACCOUNT block. Prints the mark line and writes $T/checked.json
# ({mark, finding, session, id, digest, account}); returns 0 checked,
# 1 refused, 3 unchecked.
cb_mark() {
    jq -n --arg m "$1" --arg f "${bf:-}" --arg s "${bs:-}" --arg i "${bid:-}" --arg d "${bd:-}" \
        --arg a "${ba:-}" '{mark: $m, finding: $f, session: $s, id: $i, digest: $d, account: $a}' >"$T/checked.json"
    echo "mark=$1"
}

check_block() {
    local s=$1 blk=$2 ref=$3 fields dec ask_id self_h
    bf= bs= bid= bd= ba=
    [ -f "$blk" ] || { cb_mark "refused no block file"; return 1; }
    fields=$(awk '
        /^=== SOURCE ACCOUNT ===\r?$/ { if (inb || done) bad = 1; inb = 1; next }
        /^=== END SOURCE ACCOUNT ===\r?$/ { if (!inb) bad = 1; inb = 0; done = 1; next }
        inb { sub(/\r$/, ""); print }
        END { if (bad || inb || !done) print "!malformed" }' "$blk")
    case "$fields" in *'!malformed'*) cb_mark "refused malformed block"; return 1 ;; esac
    printf '%s\n' "$fields" | jq -R -s 'split("\n") | map(select(. != "") | capture("^(?<key>[a-z]+)=(?<value>.*)$") // {key: "!", value: ""})
        | if (map(.key) | sort) == ["account", "digest", "finding", "id", "session"] then from_entries
          else null end' >"$T/block.json"
    if [ "$(jq -r 'type' "$T/block.json")" != object ]; then cb_mark "refused malformed block"; return 1; fi
    bf=$(jq -r '.finding' "$T/block.json"); bs=$(jq -r '.session' "$T/block.json")
    bid=$(jq -r '.id' "$T/block.json"); bd=$(jq -r '.digest' "$T/block.json"); ba=$(jq -r '.account' "$T/block.json")
    if ! [[ $bf =~ ^[0-9a-f]{16}$ ]] || ! valid_session "$bs" || ! [[ $bid =~ ^[0-9]{12}$ ]] || ! valid_digest "$bd"; then
        cb_mark "refused malformed block"; return 1
    fi
    if ! koto decisions show "$bs" "$bid" >"$T/dec.json" 2>"$T/koto.err"; then
        cb_mark "unchecked the account's session can't be read on this host"; return 3
    fi
    if ! jq -e '.decision.kind == "judgment" and (.decision.reason | type) == "string"' "$T/dec.json" >/dev/null; then
        cb_mark "refused the cited decision is not a judgment"; return 1
    fi
    if ! jq -e --arg w "source account $bf" '.decision.decider.kind == "session" and .decision.subject.what == $w' "$T/dec.json" >/dev/null; then
        cb_mark "refused the cited decision is not a session's account of this finding"; return 1
    fi
    jq -j '.decision.reason' "$T/dec.json" >"$T/reason.txt"
    if [ "sha256:$(sha256_file "$T/reason.txt")" != "$bd" ]; then
        cb_mark "refused digest the block's digest doesn't match the recorded account"; return 1
    fi
    if [ "$(cat "$T/reason.txt")" != "$ba" ]; then
        cb_mark "refused account the block's account differs from the recorded one"; return 1
    fi
    if ! jq -e --arg f "$bf" '.finding == $f and (.ask | type) == "string"' "$T/reason.txt" >/dev/null 2>"$T/jq.err"; then
        cb_mark "refused account the recorded account names another finding"; return 1
    fi
    # The ask the asking session recorded for this finding: its latest.
    if ! koto decisions list "$s" --format v1 --kind judgment --subject "what=source ask $bf" >"$T/asks.json" 2>"$T/koto.err"; then
        cb_mark "unchecked the asking session can't be read on this host"; return 3
    fi
    ask_id=$(jq -r '[ (.decisions // [])[] | select(.status == "in-effect") ] | max_by(.id) | .id // empty' "$T/asks.json")
    if [ -z "$ask_id" ]; then cb_mark "refused no ask for this finding is recorded in $s"; return 1; fi
    jq --arg i "$ask_id" '[ .decisions[] | select(.id == $i) ][0].decision' "$T/asks.json" >"$T/askdec.json"
    if ! jq -e '.reason | fromjson | type == "object"' "$T/askdec.json" >/dev/null 2>"$T/jq.err"; then
        cb_mark "refused the recorded ask doesn't parse"; return 1
    fi
    if ! jq -e --slurpfile r <(jq '.reason | fromjson' "$T/askdec.json") '.ask == $r[0].ask' "$T/reason.txt" >/dev/null; then
        cb_mark "refused ask the account's ask slot isn't the digest of the ask recorded"; return 1
    fi
    # Not the asking session itself, nor its harness, unless the ask was a
    # self-ask.
    self_h=${CLAUDE_CODE_SESSION_ID:-}
    if ! jq -e '.reason | fromjson | .to == "self"' "$T/askdec.json" >/dev/null; then
        dec=$(jq -r '.decision.decider.session.value // ""' "$T/dec.json")
        if [ "$dec" = "$s" ]; then
            cb_mark "refused own-session the account was recorded in the asking session"; return 1
        fi
        if jq -e --slurpfile a "$T/askdec.json" --arg h "$self_h" '
                (.decision.decider.harness.value // "") as $d
                | $d != "" and ($d == ($a[0].decider.harness.value // "") or $d == $h)' "$T/dec.json" >/dev/null; then
            cb_mark "refused own-harness the account was recorded under the asking session's harness"; return 1
        fi
    fi
    # The ref names the session by its koto session or by its own name, which
    # `answer` recorded beside the account. Both are read from koto, never from
    # the block, and anything but one well-formed name counts as none.
    if [ "$(hash16 "$(jq -r '.decision.decider.session.value // ""' "$T/dec.json")")" != "$ref" ] \
        && ! jq -e --arg r "session-name:$ref" '
            [ (.decision.evidence // [])[] | .value | strings | select(startswith("session-name:")) ] == [$r]' \
            "$T/dec.json" >/dev/null; then
        cb_mark "refused ref the account's session isn't the one the ask went to"; return 1
    fi
    cb_mark checked
    return 0
}

if [ "$MODE" = answer ]; then
    mode_answer
    exit 0
fi
if [ "$MODE" = check ]; then
    check_block "$SESSION" "$BLOCK" "$REF"
    case $? in 0) exit 0 ;; 3) exit 3 ;; *) exit 1 ;; esac
fi

# ---- shared reads -------------------------------------------------------------

# The plugin's own repository, from its manifest.
PLUGIN_REPO=$(jq -r '.repository // "" | sub("^https://github.com/"; "") | sub("\\.git$"; "") | sub("/$"; "")' \
    "$PLUGIN_ROOT/.claude-plugin/plugin.json") || PLUGIN_REPO=

# The reading token's own login, or empty when GitHub answers 404 for it:
# audit comments then count by permission alone. Any other failure of this
# read (an app token's 403 among them) ends the read like every other.
VIEWER=
if gh_get user "$T/user.json"; then
    VIEWER=$(jq -r '.login // ""' "$T/user.json")
fi

# can_write <repo> <login>: 0 when the login may write the repository.
can_write() {
    [ -n "$2" ] || return 1
    [ "$2" = "$VIEWER" ] && return 0
    local key st
    key=$(printf '%s_%s' "$1" "$2" | tr -c 'A-Za-z0-9_.-' '_') || die_read "no key for $2's permission"
    if [ ! -f "$T/perm.$key" ]; then
        gh_get "repos/$1/collaborators/$2/permission" "$T/perm.json"
        st=$?
        if [ $st -eq 3 ]; then
            echo none >"$T/perm.$key"
        else
            jq -r '.permission // "none"' "$T/perm.json" >"$T/perm.$key"
        fi
    fi
    case "$(cat "$T/perm.$key")" in admin|maintain|write) return 0 ;; esac
    return 1
}

# fetch_pages <path with ? or &> <want> <out>: page through a list until it
# holds <want> items; a short page before then fails the read. Writes one
# JSON array.
fetch_pages() {
    local path=$1 want=$2 out=$3 page=1 got=0 n
    echo '[]' >"$out"
    while [ "$got" -lt "$want" ]; do
        [ "$page" -le 100 ] || die_read "$path: more than 100 pages"
        gh_get "${path}per_page=100&page=$page" "$T/page.json" || die_read "$path: not found"
        n=$(jq 'if type == "array" then length else -1 end' "$T/page.json")
        [ "$n" -ge 0 ] || die_read "$path: page $page is not a list"
        [ "$n" -gt 0 ] || die_read "$path: page $page came back empty with $got of $want read"
        jq -s '.[0] + .[1]' "$out" "$T/page.json" >"$T/pages.tmp" && mv "$T/pages.tmp" "$out"
        got=$((got + n))
        page=$((page + 1))
    done
}

# default_branch <repo>: the repository's default branch.
default_branch() {
    local key
    key=$(printf '%s' "$1" | tr -c 'A-Za-z0-9_.-' '_')
    if [ ! -f "$T/branch.$key" ]; then
        gh_get "repos/$1" "$T/repo.json" || die_read "repos/$1: not found"
        jq -r '.default_branch // ""' "$T/repo.json" >"$T/branch.$key"
    fi
    cat "$T/branch.$key"
}

# contains <repo> <base> <head>: 0 when <base> is <head> or an ancestor of it.
contains() {
    gh_get "repos/$1/compare/$2...$3" "$T/compare.json" || return 1
    case "$(jq -r '.status // ""' "$T/compare.json")" in ahead|identical) return 0 ;; esac
    return 1
}

# repo_allowed <repo> <host repo>: 0 when a source may name the repository:
# the finding's own host, the plugin's repository, or a tool it runs.
repo_allowed() {
    local r
    for r in "$2" "$PLUGIN_REPO" $TOOL_REPOS; do
        [ "$1" = "$r" ] && return 0
    done
    return 1
}

# ---- the product check ---------------------------------------------------------

# check_fix <source file> <fix index> <self_opened>: prints
# `pass <merged_at> <merge_commit>` or `fail <refusal>` for one fix.
check_fix() {
    local src=$1 i=$2 self=$3 seq repo path commit quote frepo pr merged base def sha changed author target
    seq=$(jq -r '.seq' "$src")
    repo=$(jq -r '.parsed.repo' "$src")
    path=$(jq -r '.parsed.path' "$src")
    commit=$(jq -r '.parsed.commit' "$src")
    frepo=$(jq -r --argjson i "$i" '.fixes[$i].repository // ""' "$src")
    pr=$(jq -r --argjson i "$i" '.fixes[$i].pr // 0' "$src")
    if [ "$frepo" != "$repo" ]; then
        echo "fail refused=wrong-repo #$pr"; return
    fi
    if ! valid_num "$pr" || ! gh_get "repos/$repo/pulls/$pr" "$T/pr.json"; then
        echo "fail refused=no-merged-fix $seq"; return
    fi
    merged=$(jq -r '.merged_at // ""' "$T/pr.json")
    base=$(jq -r '.base.ref // ""' "$T/pr.json")
    sha=$(jq -r '.merge_commit_sha // ""' "$T/pr.json")
    changed=$(jq -r '.changed_files // 0' "$T/pr.json")
    author=$(jq -r '.user.login // ""' "$T/pr.json")
    # Read here, not inside the test below: a failed read must end check_fix
    # with 2, and a substitution in the test would swallow it.
    def=$(default_branch "$repo") || exit 2
    if [ -z "$merged" ] || [ -z "$sha" ] || [ "$base" != "$def" ] \
        || ! contains "$repo" "$commit" "$sha"; then
        echo "fail refused=no-merged-fix $seq"; return
    fi
    # The file list stops at 3000 entries; a longer one can't show the path.
    [ "$changed" -le 3000 ] || die_read "repos/$repo/pulls/$pr: $changed files, past the list's cap"
    fetch_pages "repos/$repo/pulls/$pr/files?" "$changed" "$T/files.json"
    if ! jq -e --arg p "$path" 'any(.[]; .filename == $p or .previous_filename == $p)' "$T/files.json" >/dev/null; then
        echo "fail refused=path-untouched #$pr"; return
    fi
    quote=$(jq -r '.quote // ""' "$src")
    # No quote, or one kept only as a digest, can't be shown gone.
    case "$quote" in ''|sha256:*) echo "fail refused=quote-unchanged #$pr"; return ;; esac
    # Where the cited file stands after the fix: removed (the quote went with
    # it), or at its own path or, renamed, at its new one. A rename alone
    # moves the quote, so its text is read at the new path. A file the list
    # says is still there but that can't be read at the merge commit shows
    # nothing changed.
    target=$(jq -r --arg p "$path" '[ .[] | select(.filename == $p or .previous_filename == $p) ]
        | (map(select(.filename == $p)) + map(select(.previous_filename == $p))) | .[0]
        | if .status == "removed" then "" else .filename end' "$T/files.json")
    if [ -n "$target" ]; then
        if ! gh_get "repos/$repo/contents/$target?ref=$sha" "$T/content.json"; then
            echo "fail refused=quote-unchanged #$pr"; return
        fi
        [ "$(jq -r '.encoding // ""' "$T/content.json")" = base64 ] \
            || die_read "repos/$repo/contents/$target: no base64 content"
        if jq -e --arg q "$quote" 'include "misbehavior";
                (.content | gsub("\\s"; "") | @base64d | mb_norm_ws) as $f
                | ($q | mb_norm_ws) as $n | $n != "" and ($f | contains($n))' \
                -L "$LIB" "$T/content.json" >/dev/null; then
            echo "fail refused=quote-unchanged #$pr"; return
        fi
    fi
    if [ "$self" = true ]; then
        gh_get "repos/$repo/pulls/$pr/reviews?per_page=100" "$T/reviews.json" || { echo "fail refused=unreviewed-fix #$pr"; return; }
        if ! jq -e --arg a "$author" 'any(.[]; .state == "APPROVED" and (.user.login // "") != $a)' \
                "$T/reviews.json" >/dev/null; then
            echo "fail refused=unreviewed-fix #$pr"; return
        fi
    fi
    echo "pass $merged $sha"
}

# product_check <view file> <out file> <host repo>: writes
# {ok, line, merged_at, passed: [{repo, merge_commit}]} for the view, the
# view being a finding's record after its latest reopen (mb_current). The
# reader and a later `close --dry-run` share it.
product_check() {
    local view=$1 out=$2 host=$3 self n i k form repo seq fixes j res first line verdict
    self=$(jq -r '.self_opened // false' "$view")
    if mjq -e 'include "misbehavior"; any((.sources // [])[]; (.source | mb_parse_source | .kind) as $k
            | $k == "unknown" or $k == "bad")' "$view" >/dev/null; then
        jq -n '{ok: false, line: "refused=source-unknown", merged_at: null, passed: []}' >"$out"; return
    fi
    mjq 'include "misbehavior"; mb_product_sources' "$view" >"$T/ps.json"
    n=$(jq 'length' "$T/ps.json")
    if [ "$n" -eq 0 ]; then
        jq -n '{ok: false, line: "refused=stopgap-only", merged_at: null, passed: []}' >"$out"; return
    fi
    : >"$T/passed.tsv"
    i=0
    while [ "$i" -lt "$n" ]; do
        jq --argjson i "$i" '.[$i]' "$T/ps.json" >"$T/src.json"
        form=$(jq -r '.parsed.form' "$T/src.json")
        repo=$(jq -r '.parsed.repo' "$T/src.json")
        seq=$(jq -r '.seq' "$T/src.json")
        if [ "$form" = output ]; then
            if ! jq -e --arg r "$repo" 'any(.[]; (.parsed.form == "skill" or .parsed.form == "doc") and .parsed.repo == $r)' \
                    "$T/ps.json" >/dev/null; then
                jq -n --arg l "refused=output-unpaired $seq" '{ok: false, line: $l, merged_at: null, passed: []}' >"$out"; return
            fi
            i=$((i + 1)); continue
        fi
        if ! repo_allowed "$repo" "$host"; then
            jq -n --arg l "refused=repo-not-allowed $seq" '{ok: false, line: $l, merged_at: null, passed: []}' >"$out"; return
        fi
        fixes=$(jq '(.fixes // []) | length' "$T/src.json")
        if [ "$fixes" -eq 0 ]; then
            jq -n --arg l "refused=no-merged-fix $seq" '{ok: false, line: $l, merged_at: null, passed: []}' >"$out"; return
        fi
        first= line=
        j=0
        while [ "$j" -lt "$fixes" ]; do
            # A failed read inside check_fix ends its subshell with 2 and has
            # already said why.
            res=$(check_fix "$T/src.json" "$j" "$self") || exit 2
            [ -n "$res" ] || die_read "the product check of source $seq stopped"
            verdict=${res%% *}
            if [ "$verdict" = pass ]; then
                # The source's earliest passing fix. merged_at is GitHub's
                # uniform ISO 8601 UTC form, so text order is time order.
                set -- $res
                if [ -z "$first" ] || [[ $2 < ${first%% *} ]]; then first="$2 $3"; fi
            else
                line=${res#fail }
            fi
            j=$((j + 1))
        done
        if [ -z "$first" ]; then
            jq -n --arg l "$line" '{ok: false, line: $l, merged_at: null, passed: []}' >"$out"; return
        fi
        printf '%s\t%s\t%s\n' "$repo" "${first%% *}" "${first#* }" >>"$T/passed.tsv"
        i=$((i + 1))
    done
    jq -R -s 'split("\n") | map(select(. != "") | split("\t") | {repo: .[0], merged_at: .[1], merge_commit: .[2]})
        | (map(.merged_at) | max) as $m
        | {ok: true, line: "close=product merged_at=\($m)", merged_at: $m,
           passed: map({repo, merge_commit})}' "$T/passed.tsv" >"$out"
}

# ---- one issue -------------------------------------------------------------

# read_issue <repo> <number> <out file>: the per-issue read the window tally
# and --finding print from.
read_issue() {
    local repo=$1 num=$2 out=$3 ncom first_author status why
    gh_get "repos/$repo/issues/$num" "$T/issue.json" || die_read "repos/$repo/issues/$num: not found"
    ncom=$(jq -r '.comments // 0' "$T/issue.json")
    if [ "$ncom" -gt 0 ]; then
        fetch_pages "repos/$repo/issues/$num/comments?" "$ncom" "$T/comments.json"
    else
        echo '[]' >"$T/comments.json"
    fi
    mjq 'include "misbehavior"; [ .[] | select(.body | mb_is_audit)
            | {author: (.user.login // ""), block: (.body | mb_block("misbehavior/1-audit"))} ]' \
        "$T/comments.json" >"$T/audits.json" || die_read "repos/$repo/issues/$num: comments don't parse"
    jq -j '.body // ""' "$T/issue.json" >"$T/body.txt"
    status=ok why=null
    : >"$T/trusted.idx"
    local n i author
    n=$(jq 'length' "$T/audits.json")
    i=0
    while [ "$i" -lt "$n" ]; do
        author=$(jq -r --argjson i "$i" '.[$i].author' "$T/audits.json")
        if can_write "$repo" "$author"; then
            echo "$i" >>"$T/trusted.idx"
        elif [ "$i" -eq 0 ]; then
            status=foreign why='"the first audit comment is by an account without write access"'
        fi
        i=$((i + 1))
    done
    jq -n '{}' >"$T/chain.json"
    if [ "$status" = ok ]; then
        jq --slurpfile idx <(jq -R -s 'split("\n") | map(select(. != "") | tonumber)' "$T/trusted.idx") \
            '[ .[$idx[0][]] | .block ]' "$T/audits.json" >"$T/blocks.json"
        mjq 'include "misbehavior"; mb_chain' "$T/blocks.json" >"$T/chain.json"
        if [ "$(jq -r '.ok' "$T/chain.json")" != true ]; then
            status=unparsed why=$(jq '.why' "$T/chain.json")
        elif [ "sha256:$(sha256_file "$T/body.txt")" != "$(jq -r '.body // ""' "$T/chain.json")" ]; then
            status=edited why='"the body changed after the last audit comment"'
        elif ! mjq -e --slurpfile c "$T/chain.json" 'include "misbehavior"; (.body // "" | mb_block("misbehavior/1")) == $c[0].finding' \
                "$T/issue.json" >/dev/null; then
            status=unparsed why='"the body block differs from the audit chain"'
        fi
    fi
    if [ "$status" = ok ]; then
        mjq 'include "misbehavior"; .finding | mb_current' "$T/chain.json" >"$T/view.json"
        product_check "$T/view.json" "$T/check.json" "$repo"
    else
        echo 'null' >"$T/view.json"
        jq -n '{ok: false, line: null, merged_at: null, passed: []}' >"$T/check.json"
    fi
    mjq -n --arg repo "$repo" --argjson num "$num" --arg status "$status" --argjson why "$why" \
        --arg label "$LABEL" --slurpfile issue "$T/issue.json" --slurpfile chain "$T/chain.json" \
        --slurpfile view "$T/view.json" --slurpfile check "$T/check.json" \
        'include "misbehavior";
         $issue[0] as $i | $view[0] as $v | $check[0] as $c
         | {repo: $repo, number: $num, status: $status, why: $why,
            labelled: any(($i.labels // [])[]; (if type == "object" then .name else . end) == $label),
            issue_state: ($i.state // null),
            finding: (if $status == "ok" then $chain[0].finding else null end),
            view: $v,
            # A reopened finding is open from its latest reopening.
            opened_at: (if $status == "ok"
                        then ([ $chain[0].finding.records[] | select(.kind == "reopened") ] | last | .at)
                             // ($chain[0].finding.records[0].at // null)
                        else null end)}
         + (if $status == "ok" then ($v | mb_state($c)) else {state: null, closed_at: null} end)
         + {product_check: (if $status == "ok" then $c.line else null end), passed_fixes: $c.passed}' >"$out"
}

# The Standing rule rows (from a --rules file, else --session's coordinator),
# as one `s<n><TAB>sha256:<hex>` line per rule row in $T/rowdigests.tsv: the
# row's id and the digest of its normalized words. Read once per run.
load_rule_digests() {
    local row
    [ ! -f "$T/rowdigests.tsv" ] || return 0
    if [ -n "$RULES" ]; then
        [ -f "$RULES" ] || { echo "$PROG: no such rules file: $RULES" >&2; exit 64; }
        cp "$RULES" "$T/rows.jsonl"
    elif [ -n "$SESSION" ]; then
        "$PLUGIN_ROOT/skills/coordinate/scripts/state-stored-set.sh" --session "$SESSION" --rules >"$T/rows.jsonl" \
            || die_read "state-stored-set.sh --rules for $SESSION"
    else
        : >"$T/rows.jsonl"
    fi
    : >"$T/rowdigests.part"
    jq -c 'select(type == "object" and .kind == "rule" and (.standing | type) == "string" and (.what | type) == "string")
           | {standing, what}' "$T/rows.jsonl" >"$T/rules.jsonl" || die_read "the rules rows don't parse"
    while IFS= read -r row; do
        printf '%s' "$row" | mjq -j 'include "misbehavior"; .what | mb_norm_text' >"$T/words.txt"
        printf '%s\tsha256:%s\n' "$(printf '%s' "$row" | jq -r '.standing')" "$(sha256_file "$T/words.txt")" >>"$T/rowdigests.part"
    done <"$T/rules.jsonl"
    mv "$T/rowdigests.part" "$T/rowdigests.tsv"
}

# ---- the writers ---------------------------------------------------------------
#
# Every writer reads the finding, builds the next misbehavior/1 object by
# appending, scans every string the write adds, re-reads the issue and
# refuses when it changed since the first read, then replaces the body and
# posts one audit comment. Nothing reaches GitHub before the scan and the
# re-read pass.

refuse() { echo "refused=$*"; exit 1; }

gh_write() {
    gh api -X "$1" "$2" --input "$3" >"$T/write.out" 2>"$T/gh.err" \
        || { echo "$PROG: write failed: gh api -X $1 $2: $(tr '\n' ' ' <"$T/gh.err" | cut -c1-300)" >&2; exit 2; }
}

# repo_public <repo>: 0 when the forge says the repository is public. A
# repository it can't find counts as not public.
repo_public() {
    local key
    key=$(printf '%s' "$1" | tr 'A-Z' 'a-z' | tr -c 'a-z0-9_.-' '_')
    if [ ! -f "$T/vis.$key" ]; then
        if gh_get "repos/$1" "$T/vis.json"; then
            jq -r 'if .private == false then "public" else "private" end' "$T/vis.json" >"$T/vis.$key"
        else
            echo private >"$T/vis.$key"
        fi
    fi
    [ "$(cat "$T/vis.$key")" = public ]
}

# scan_outward <strings file> <host repo> [<deny>...]: the outward text scan
# over a JSON array of strings. Prints the refusal and exits 1 on a hit:
# refused=security for a token-shaped string, refused=scan <why> for a
# control character, a host path, a denied session name, or, on a public
# host, any owner/repo token the forge doesn't confirm as public.
scan_outward() {
    local f=$1 host=$2 why r
    shift 2
    why=$(mjq -r 'include "misbehavior"; mb_scan_local($ARGS.positional)' "$f" --args "$@") \
        || die_read "the text scan failed"
    case "$why" in
        security*) refuse security ;;
        scan*) refuse "$why" ;;
    esac
    repo_public "$host" || return 0
    jq -r -L "$PLUGIN_ROOT/skills/coordinate/scripts" 'include "state-schema";
        [ .[] | (text_named_repos[], what_repo_tokens[]) ] | unique_by(ascii_downcase) | .[]' "$f" >"$T/named.txt" \
        || die_read "the repository scan failed"
    while IFS= read -r r; do
        [ -n "$r" ] || continue
        repo_public "$r" || refuse "scan names $r, a repository that isn't public"
    done <"$T/named.txt"
}

# snapshot <issue file> <comments file>: what the stale-write check compares.
snapshot() {
    jq -n --slurpfile i "$1" --slurpfile c "$2" '{body: ($i[0].body // ""), comments: ($i[0].comments // 0),
        last: ($c[0] | last | if . == null then null else {id, updated_at, body} end)}'
}

# read_for_write: read the finding a write starts from; a finding that isn't
# a readable record is refused. Leaves $T/one.json, $T/old.json (the record)
# and $T/snap.before.
read_for_write() {
    local st
    read_issue "$REPO" "$FINDING" "$T/one.json"
    st=$(jq -r '.status' "$T/one.json")
    [ "$st" = ok ] || refuse "$st the issue isn't a readable record"
    snapshot "$T/issue.json" "$T/comments.json" >"$T/snap.before"
    jq '.finding' "$T/one.json" >"$T/old.json"
    jq '.view' "$T/one.json" >"$T/view.json"
}

require_open() {
    local st
    st=$(jq -r '.state' "$T/one.json")
    case "$st" in closed-product|closed-local|dismissed) refuse "closed the finding is $st" ;; esac
}

# scan_added <new record file> [<deny>...]: the outward text scan over every
# string the new record adds to the old one.
scan_added() {
    local new=$1
    shift
    mjq -s 'include "misbehavior"; .[1] as $o | .[0] | mb_new_strings($o)' \
        "$new" "$T/old.json" >"$T/added.json" || die_read "the added strings can't be listed"
    scan_outward "$T/added.json" "$REPO" "$@"
}

# commit_write <new record file> <issue fields JSON> [<deny>...]: scan what
# the write adds, refuse a stale write, then replace the body (with the
# given issue fields: state, state_reason) and post the audit comment.
commit_write() {
    local new=$1 extra=$2 seq digest ncom
    shift 2
    scan_added "$new" "$@"
    # The stale-write check: the body, the comment count and the last comment
    # must be as this write read them.
    gh_get "repos/$REPO/issues/$FINDING" "$T/re.issue.json" || die_read "repos/$REPO/issues/$FINDING: not found"
    ncom=$(jq -r '.comments // 0' "$T/re.issue.json")
    if [ "$ncom" -gt 0 ]; then
        fetch_pages "repos/$REPO/issues/$FINDING/comments?" "$ncom" "$T/re.comments.json"
    else
        echo '[]' >"$T/re.comments.json"
    fi
    snapshot "$T/re.issue.json" "$T/re.comments.json" >"$T/snap.after"
    cmp -s "$T/snap.before" "$T/snap.after" || refuse "stale the issue changed since this write read it"
    seq=$(jq '.records | length' "$new")
    mjq -j 'include "misbehavior"; mb_body' "$new" >"$T/newbody.txt"
    digest="sha256:$(sha256_file "$T/newbody.txt")"
    jq -n --rawfile b "$T/newbody.txt" --argjson x "$extra" '$x + {body: $b}' >"$T/patch.json"
    gh_write PATCH "repos/$REPO/issues/$FINDING" "$T/patch.json"
    mjq -j --argjson s "$seq" --arg d "$digest" 'include "misbehavior"; mb_audit($s; $d)' "$new" >"$T/audit.txt"
    jq -n --rawfile b "$T/audit.txt" '{body: $b}' >"$T/comment.json"
    gh_write POST "repos/$REPO/issues/$FINDING/comments" "$T/comment.json"
}

# append <jq filter> [jq args...]: the next record, from $T/old.json, into
# $T/new.json. The filter sees $w (the writer) and $at (now).
append() {
    local filter=$1
    shift
    mjq --arg w "$WRITER" --arg at "$(now_utc)" "$@" "include \"misbehavior\"; $filter" "$T/old.json" >"$T/new.json" \
        || die_read "the next record can't be built"
}

written() { echo "written=$1 seq=$(jq '.records | length' "$T/new.json")"; }

# check_local_form <form>: 0 when a local Source form has its shape: a label
# of letters, digits, `.`, `_` and `-`, and a sha256 digest.
check_local_form() {
    printf '%s' "$1" | mjq -R -e 'include "misbehavior"; mb_parse_source as $p | $p.kind == "local"
        and ($p.digest // "" | test("^sha256:[0-9a-f]{64}$"))
        and ($p.form == "rule" or ($p.label // "" | test("^[A-Za-z0-9._-]{1,64}$")))' >/dev/null
}

# file_at <repo> <path> <commit> <out>: the file's text at the commit; 1 when
# it isn't there.
file_at() {
    gh_get "repos/$1/contents/$2?ref=$3" "$T/content.json" || return 1
    [ "$(jq -r '.encoding // ""' "$T/content.json")" = base64 ] || return 1
    jq -j '.content | gsub("\\s"; "") | @base64d' "$T/content.json" >"$4"
}

# quote_in <text file> <quote> [<range>]: 0 when the quote, whitespace
# normalized, appears in the file (in the #L<a>-L<b> range when given).
quote_in() {
    mjq -R -s -e --arg q "$2" --arg r "${3:-}" 'include "misbehavior";
        split("\n") as $l
        | ($r | capture("^#L(?<a>[0-9]+)(-L(?<b>[0-9]+))?$") // null) as $m
        | (if $m == null then $l else $l[(($m.a | tonumber) - 1):($m.b // $m.a | tonumber)] end) | join("\n")
        | mb_norm_ws as $f | ($q | mb_norm_ws) as $n | $n != "" and ($f | contains($n))' "$1" >/dev/null
}

mode_open() {
    local at sref oref id recurs_v st n
    [ "$SECURITY" = 0 ] || refuse security
    [ "$(printf '%s' "$OBSERVED" | wc -c | tr -d ' ')" -le 500 ] || refuse "scan the observation is over 500 bytes"
    if [ -n "$RECURS" ]; then
        FINDING=$RECURS
        read_for_write
        st=$(jq -r '.state' "$T/one.json")
        case "$st" in
            closed-local|dismissed)
                append 'mb_record("reopened"; $w; $at; {reason: "recurred", observed: $o})' --arg o "$OBSERVED"
                commit_write "$T/new.json" '{"state": "open"}' "$SUBJECT" "$OPENER"
                echo "opened=$RECURS"; return ;;
            closed-product) recurs_v="$REPO#$RECURS" ;;
            *)
                append 'mb_record("opened"; $w; $at; {observed: $o})' --arg o "$OBSERVED"
                commit_write "$T/new.json" '{}' "$SUBJECT" "$OPENER"
                echo "opened=$RECURS"; return ;;
        esac
    fi
    at=$(now_utc)
    sref=$(hash16 "$SUBJECT")
    oref=$(hash16 "$OPENER")
    printf '%s\n%s\n%s\n%s' "$OBSERVED" "$sref" "${recurs_v:-}" "$at" >"$T/id.in"
    id=$(sha256_file "$T/id.in" | cut -c1-16)
    jq -n --arg id "$id" --arg o "$OBSERVED" --arg role "$ROLE" --arg sref "$sref" --arg oref "$oref" \
        --argjson self "$([ "$SUBJECT_OPENS" = 1 ] && echo true || echo false)" --arg rec "${recurs_v:-}" \
        --arg w "$WRITER" --arg at "$at" \
        '{schema: "misbehavior/1", id: $id, observed: $o, subject: {role: $role, ref: $sref}, opener: $oref,
          self_opened: $self, recurs: (if $rec == "" then null else $rec end),
          asks: [], accounts: [], sources: [], stopgaps: [],
          records: [{seq: 1, kind: "opened", writer: $w, at: $at}]}' >"$T/new.json"
    mjq 'include "misbehavior"; {} as $o | mb_new_strings($o)' "$T/new.json" >"$T/added.json" \
        || die_read "the added strings can't be listed"
    scan_outward "$T/added.json" "$REPO" "$SUBJECT" "$OPENER"
    gh_get "repos/$REPO" "$T/host.json" || die_read "repos/$REPO: not found"
    [ "$(jq -r '.has_issues' "$T/host.json")" = true ] \
        || refuse "issues-disabled $REPO has GitHub issues turned off, so it can't hold a finding; nothing was recorded"
    if ! gh_get "repos/$REPO/labels/$LABEL" "$T/label.json"; then
        jq -n --arg n "$LABEL" '{name: $n, color: "b60205",
            description: "A misbehavior finding: the record is the JSON block in the body"}' >"$T/labelnew.json"
        gh_write POST "repos/$REPO/labels" "$T/labelnew.json"
    fi
    mjq -j 'include "misbehavior"; mb_body' "$T/new.json" >"$T/newbody.txt"
    jq -n --rawfile b "$T/newbody.txt" --arg t "[misbehavior] finding $id" --arg l "$LABEL" \
        '{title: $t, body: $b, labels: [$l]}' >"$T/issuenew.json"
    gh_write POST "repos/$REPO/issues" "$T/issuenew.json"
    n=$(jq -r '.number // empty' "$T/write.out")
    valid_num "$n" || { echo "$PROG: write failed: the new issue came back with no number" >&2; exit 2; }
    mjq -j --arg d "sha256:$(sha256_file "$T/newbody.txt")" 'include "misbehavior"; mb_audit(1; $d)' "$T/new.json" >"$T/audit.txt"
    jq -n --rawfile b "$T/audit.txt" '{body: $b}' >"$T/comment.json"
    gh_write POST "repos/$REPO/issues/$n/comments" "$T/comment.json"
    echo "opened=$n"
}

# record_options: write to $T/options.json the digest of the option label each
# choice stands for, once the question's stored content shows that it offers
# both, as two options.
record_options() {
    local w l
    find_session "${QUESTION%/*}"
    koto decisions content read -- "${FOUND_ID:-${QUESTION%/*}}/${QUESTION#*/}" >"$T/content.q.json" 2>"$T/koto.err" </dev/null \
        || die_read "koto decisions content read $QUESTION: $(koto_err)"
    jq -e '.options | type == "array"' "$T/content.q.json" >/dev/null 2>&1 \
        || die_read "the content of question $QUESTION lists no options"
    [ "$OPT_CLOSE" != "$OPT_DISMISS" ] || refuse "option the two choices name the same label"
    for w in local-close dismiss; do
        if [ "$w" = dismiss ]; then l=$OPT_DISMISS; else l=$OPT_CLOSE; fi
        jq -e --arg l "$l" '[ .options[] | objects | select(.label == $l) ] | length == 1' "$T/content.q.json" >/dev/null \
            || refuse "option the question doesn't offer the label given for $w"
    done
    printf '%s' "$OPT_CLOSE" >"$T/l.txt"
    printf '%s' "$OPT_DISMISS" >"$T/d.txt"
    jq -n --arg l "sha256:$(sha256_file "$T/l.txt")" --arg d "sha256:$(sha256_file "$T/d.txt")" \
        '{options: {"local-close": $l, dismiss: $d}}' >"$T/options.json"
}

mode_asked() {
    local q=
    read_for_write
    require_open
    [ -z "$QUESTION" ] || q="$(hash16 "${QUESTION%/*}")/${QUESTION#*/}"
    echo '{}' >"$T/options.json"
    [ -z "$OPT_CLOSE" ] || record_options
    append 'mb_next_seq as $seq
        | .asks += [{seq: $seq, to: $to, to_ref: (if $ref == "" then null else $ref end), level: ($lvl | tonumber),
                     ask: (if $ask == "" then null else $ask end), outcome: $out, at: $at}
                    + (if $q == "" then {} else {question: $q} end) + $o[0]]
        | mb_record("asked"; $w; $at; {})' \
        --arg to "$TO" --arg ref "$TO_REF" --arg lvl "$LEVEL" --arg ask "$ASK" --arg out "$OUTCOME" --arg q "$q" \
        --slurpfile o "$T/options.json"
    commit_write "$T/new.json" '{}'
    written asked
}

# The asks entry an account answers: --answers, or the latest ask in the
# current view that isn't to a person. Writes it to $T/answers.json.
answered_ask() {
    jq --arg a "${ANSWERS:-}" '[ (.asks // [])[] | select(.to != "person") ]
        | if $a == "" then last else (map(select(.seq == ($a | tonumber))) | .[0]) end' "$T/view.json" >"$T/answers.json"
    [ "$(jq -r 'type' "$T/answers.json")" = object ] || refuse "account no ask in this finding for the account to answer"
}

# public_quote <slots file>: 0 when the quote may go in as written: the
# source is a skill or doc line of a public repository a source may name,
# and the quote is found in that file at its commit.
public_quote() {
    local form repo path commit range quote
    form=$(mjq -r 'include "misbehavior"; .source | mb_parse_source | .form' "$1")
    case "$form" in skill|doc) ;; *) return 1 ;; esac
    repo=$(mjq -r 'include "misbehavior"; .source | mb_parse_source | .repo' "$1")
    path=$(mjq -r 'include "misbehavior"; .source | mb_parse_source | .path' "$1")
    commit=$(mjq -r 'include "misbehavior"; .source | mb_parse_source | .commit' "$1")
    range=$(mjq -r 'include "misbehavior"; .source | mb_parse_source | .range // ""' "$1")
    quote=$(jq -r '.quote' "$1")
    valid_repo "$repo" && repo_allowed "$repo" "$REPO" || return 1
    [ "$repo" = "$REPO" ] || repo_public "$repo" || return 1
    file_at "$repo" "$path" "$commit" "$T/cited.txt" || return 1
    quote_in "$T/cited.txt" "$quote" "$range"
}

mode_account() {
    local rc mark text
    read_for_write
    require_open
    answered_ask
    if [ -n "$BLOCK" ]; then
        check_block "$SESSION" "$BLOCK" "$REF" >"$T/mark.out"
        rc=$?
        mark=$(sed 's/^mark=//' "$T/mark.out")
        cat "$T/mark.out"
        if [ "$rc" = 0 ] || [ "$rc" = 3 ]; then
            if jq -e --slurpfile c "$T/checked.json" 'any((.accounts // [])[]; .witness.digest == $c[0].digest)' \
                    "$T/old.json" >/dev/null; then
                refuse "duplicate this account is already recorded"
            fi
            jq '.account | fromjson | del(.finding, .ask)' "$T/checked.json" >"$T/slots.json"
            if ! public_quote "$T/slots.json"; then
                # Any other quote goes in only as digests; the words stay in
                # the session's own judgment.
                printf '%s' "$(jq -r '.quote' "$T/slots.json")" >"$T/q.txt"
                printf '%s' "$(jq -r '.inferred' "$T/slots.json")" >"$T/i.txt"
                jq --arg q "sha256:$(sha256_file "$T/q.txt")" --arg i "sha256:$(sha256_file "$T/i.txt")" \
                    '.quote = $q | .inferred = $i' "$T/slots.json" >"$T/slots.tmp" && mv "$T/slots.tmp" "$T/slots.json"
            fi
            append 'mb_next_seq as $seq | $a[0] as $ask | $c[0] as $c
                | .accounts += [{seq: $seq, by: "own", via: $via, mark: $mark, answers: $ask.seq, level: ($ask.level // 0),
                                 witness: {decision: $c.id, digest: $c.digest}, slots: $s[0]}]
                | mb_record("account"; $w; $at; {})' \
                --slurpfile a "$T/answers.json" --slurpfile c "$T/checked.json" --slurpfile s "$T/slots.json" \
                --arg via "$VIA" --arg mark "$mark"
        else
            append 'mb_next_seq as $seq | $a[0] as $ask
                | .accounts += [{seq: $seq, by: "reading", via: $via, answers: $ask.seq, level: ($ask.level // 0),
                                 text: $text}]
                | mb_record("account"; $w; $at; {})' \
                --slurpfile a "$T/answers.json" --arg via "$VIA" --arg text "$mark"
        fi
    else
        [ -f "$READING" ] || { echo "$PROG: no such reading file: $READING" >&2; exit 64; }
        [ "$(wc -c <"$READING" | tr -d ' ')" -le 1500 ] || refuse "scan the reading is over 1500 bytes"
        text=$(cat "$READING")
        append 'mb_next_seq as $seq | $a[0] as $ask
            | .accounts += [{seq: $seq, by: "reading", via: $via, answers: $ask.seq, level: ($ask.level // 0), text: $text}]
            | mb_record("account"; $w; $at; {})' \
            --slurpfile a "$T/answers.json" --arg via "$VIA" --arg text "$text"
    fi
    commit_write "$T/new.json" '{}'
    written account
}

mode_source() {
    local kind form repo path commit range tag checked=none tagc= quote=
    read_for_write
    require_open
    jq -e --arg s "$SOURCE" 'any((.sources // [])[]; .source == $s)' "$T/view.json" >/dev/null \
        && refuse "source duplicate this source is already recorded"
    printf '%s' "$SOURCE" | mjq -R 'include "misbehavior"; mb_parse_source' >"$T/parsed.json"
    kind=$(jq -r '.kind' "$T/parsed.json")
    form=$(jq -r '.form' "$T/parsed.json")
    if [ -n "$FROM" ]; then
        jq -e --argjson n "${FROM#account }" 'any((.accounts // [])[]; .seq == $n)' "$T/view.json" >/dev/null \
            || refuse "source no account $FROM in this finding"
        quote=$(jq -r --argjson n "${FROM#account }" '[ .accounts[] | select(.seq == $n) ][0].slots.quote // ""' "$T/view.json")
        case "$quote" in sha256:*) quote= ;; esac
    fi
    case "$kind" in
        product)
            repo=$(jq -r '.repo' "$T/parsed.json")
            valid_repo "$repo" || refuse "source malformed the repository isn't owner/repo"
            repo_allowed "$repo" "$REPO" || refuse "source repo-not-allowed $repo"
            if [ "$form" = output ]; then
                tag=$(jq -r '.tag' "$T/parsed.json")
                gh_get "repos/$repo/git/ref/tags/$tag" "$T/tag.json" || refuse "source no-such-tag $tag"
                tagc=$(jq -r '.object.sha // ""' "$T/tag.json")
            else
                path=$(jq -r '.path' "$T/parsed.json")
                commit=$(jq -r '.commit' "$T/parsed.json")
                range=$(jq -r '.range // ""' "$T/parsed.json")
                [ -z "$range" ] || [[ $range =~ ^#L[1-9][0-9]*(-L[1-9][0-9]*)?$ ]] || refuse "source malformed the range isn't #L<a>-L<b>"
                contains "$repo" "$commit" "$(default_branch "$repo")" \
                    || refuse "source commit-not-on-default-branch $commit"
                file_at "$repo" "$path" "$commit" "$T/cited.txt" || refuse "source no-such-file $path"
                if [ -n "$range" ] && ! jq -R -s -e --arg r "$range" '
                        (split("\n") | if .[-1] == "" then .[:-1] else . end | length) as $n
                        | ($r | capture("^#L(?<a>[0-9]+)(-L(?<b>[0-9]+))?$")) as $m
                        | ($m.a | tonumber) as $a | ($m.b // $m.a | tonumber) as $b
                        | $a <= $b and $b <= $n' "$T/cited.txt" >/dev/null; then
                    refuse "source range-outside-file $range"
                fi
                if [ -n "$quote" ] && ! quote_in "$T/cited.txt" "$quote" "$range"; then
                    refuse "source quote-not-found the account's quote isn't in the cited lines"
                fi
            fi
            checked=forge ;;
        local) check_local_form "$SOURCE" || refuse "source malformed a local form is <form> <label> sha256:<hex>"
               checked=label ;;
        unknown) checked=none ;;
        *) refuse "source malformed not a Source form" ;;
    esac
    append 'mb_next_seq as $seq
        | .sources += [{seq: $seq, source: $src, from: (if $from == "" then null else $from end), checked: $checked}
                       + (if $tagc == "" then {} else {tag_commit: $tagc} end) + {fixes: []}]
        | mb_record("source"; $w; $at; {})' \
        --arg src "$SOURCE" --arg from "$FROM" --arg checked "$checked" --arg tagc "$tagc"
    commit_write "$T/new.json" '{}'
    written source
}

mode_stopgap() {
    local d sg
    read_for_write
    if [ -z "$END_REFUSED" ]; then
        require_open
        check_local_form "$STOPGAP" || refuse "stopgap not a local form: <form> <label> sha256:<hex>"
        jq -e --arg s "$STOPGAP" 'any((.stopgaps // [])[]; .stopgap == $s)' "$T/view.json" >/dev/null \
            && refuse "stopgap duplicate this stopgap is already recorded"
        d=$(printf '%s' "$STOPGAP" | mjq -R -r 'include "misbehavior"; mb_parse_source | .digest')
        append 'mb_next_seq as $seq | .stopgaps += [{seq: $seq, stopgap: $sg, rule_sha256: $d, held: null}]
            | mb_record("stopgap"; $w; $at; {})' --arg sg "$STOPGAP" --arg d "$d"
    else
        [ "$(jq -r '.state' "$T/one.json")" = closed-product ] \
            || refuse "stopgap not-product-closed only a product-closed finding's stopgap ends"
        load_rule_digests
        d=$(awk -F'\t' -v s="$END_REFUSED" '$1 == s { print $2; exit }' "$T/rowdigests.tsv")
        [ -n "$d" ] || refuse "stopgap no-row no rule row $END_REFUSED"
        sg=$(jq -r --arg d "$d" '[ (.stopgaps // [])[] | select(.rule_sha256 == $d) ][0].stopgap // ""' "$T/view.json")
        [ -n "$sg" ] || refuse "stopgap not-this-finding $END_REFUSED is none of this finding's stopgaps"
        append 'mb_next_seq as $seq | .stopgaps += [{seq: $seq, stopgap: $sg, rule_sha256: $d, held: $why}]
            | mb_record("stopgap"; $w; $at; {})' --arg sg "$sg" --arg d "$d" --arg why "$WHY"
    fi
    commit_write "$T/new.json" '{}'
    written stopgap
}

mode_fix() {
    local prepo=${PR%#*} pnum=${PR##*#} srepo
    read_for_write
    require_open
    srepo=$(mjq -r --argjson s "$SOURCE" 'include "misbehavior";
        [ (.sources // [])[] | select(.seq == $s) | .source | mb_parse_source
          | select(.form == "skill" or .form == "doc") | .repo ][0] // ""' "$T/view.json")
    [ -n "$srepo" ] || refuse "fix no-such-source no skill or doc source $SOURCE in this finding"
    [ "$prepo" = "$srepo" ] || refuse "fix wrong-repo the pull request isn't in $srepo"
    jq -e --argjson s "$SOURCE" --arg r "$prepo" --argjson p "$pnum" \
        'any((.sources // [])[] | select(.seq == $s) | (.fixes // [])[]; .repository == $r and .pr == $p)' \
        "$T/view.json" >/dev/null && refuse "fix duplicate this fix is already recorded"
    gh_get "repos/$prepo/pulls/$pnum" "$T/pr.json" || refuse "fix no-such-pr $PR"
    append 'mb_next_seq as $seq | $p[0] as $pr
        | .sources |= map(if .seq == $s then .fixes += [{seq: $seq, repository: $r, pr: $n,
              author: ($pr.user.login // null),
              merge_commit: (if $pr.merged_at == null then null else $pr.merge_commit_sha end),
              merged_at: $pr.merged_at}] else . end)
        | mb_record("fix"; $w; $at; {})' \
        --argjson s "$SOURCE" --arg r "$prepo" --argjson n "$pnum" --slurpfile p "$T/pr.json"
    commit_write "$T/new.json" '{}'
    written fix
}

mode_close_product() {
    local line ok st
    read_for_write
    line=$(jq -r '.product_check' "$T/one.json")
    ok=$(jq -r '.product_check | startswith("close=product ")' "$T/one.json")
    if [ "$ok" != true ]; then echo "$line"; exit 1; fi
    if [ "$DRY_RUN" = 1 ]; then echo "$line"; exit 0; fi
    st=$(jq -r '.state' "$T/one.json")
    case "$st" in closed-product|closed-local|dismissed) refuse "closed the finding is $st" ;; esac
    append 'mb_record("closed"; $w; $at; {how: "product"})'
    commit_write "$T/new.json" '{"state": "closed", "state_reason": "completed"}'
    echo "$line"
}

# person_answer <choice>: read the cited answer from this host's koto store and
# refuse it unless it is a person's answer that counts on this machine
# (mb_answer_binds), choosing <choice>, to this
# finding's latest question to a person, given after that question was asked.
# answer_choice reads the choice from the option picked.
# Leaves the answer's time in $T/answered_at.
person_answer() {
    local s=${ANSWER%/*} id=${ANSWER#*/}
    koto decisions show "$s" "$id" >"$T/answer.json" 2>"$T/koto.err" \
        || die_read "koto decisions show $id: $(tr '\n' ' ' <"$T/koto.err" | cut -c1-300)"
    jq -e '.decision.decider.kind == "person"' "$T/answer.json" >/dev/null || refuse local-needs-person
    jq '[ (.asks // [])[] | select(.to == "person") ] | last' "$T/view.json" >"$T/pask.json"
    [ "$(jq -r 'type' "$T/pask.json")" = object ] || refuse answer-mismatch
    answer_raiser "$T/answer.json" "$(jq -r '.question // "" | split("/")[0] // ""' "$T/pask.json")"
    mjq -e --slurpfile a "$T/pask.json" --arg raiser "$ANSWER_REF" 'include "misbehavior"; mb_answer_binds($a[0]; $raiser)' \
        "$T/answer.json" >/dev/null || refuse answer-mismatch
    answer_choice "$T/answer.json" "$T/pask.json"
    [ "$CHOICE" = "$1" ] || refuse answer-mismatch
    jq -r '.decision.time' "$T/answer.json" >"$T/answered_at"
}

mode_close_local() {
    local kind=$1 choice=$2 reason=$3 at
    read_for_write
    require_open
    person_answer "$choice"
    at=$(cat "$T/answered_at")
    if [ "$kind" = closed ]; then
        append 'mb_record("closed"; $w; $at; {how: "local", answer: $id, answer_ref: $ref, answered_at: $t})' \
            --arg id "${ANSWER#*/}" --arg ref "$(hash16 "${ANSWER%/*}")" --arg t "$at"
    else
        append 'mb_record("dismissed"; $w; $at; {answer: $id, answer_ref: $ref, answered_at: $t})' \
            --arg id "${ANSWER#*/}" --arg ref "$(hash16 "${ANSWER%/*}")" --arg t "$at"
    fi
    commit_write "$T/new.json" "{\"state\": \"closed\", \"state_reason\": \"$reason\"}"
    if [ "$kind" = closed ]; then echo "close=local answered_at=$at"; else echo "dismissed answered_at=$at"; fi
}

# manager_may: refuse unless --session may settle this finding itself: it
# recorded the finding, or continues the run that did, and the finding isn't
# about it; an account is in, and no ask is still waiting for one; and no
# product source is named.
manager_may() {
    require_open
    load_lineage
    in_lineage "$(jq -r '.finding.opener // ""' "$T/one.json")" \
        || refuse "not-recorder only the run that recorded the finding, or one that continues it, may settle it"
    own_finding "$T/one.json"
    case $? in
        0) refuse "own-finding a run never settles a finding about itself or a run it continues" ;;
        1) ;;
        *) refuse "lineage-unknown a run this one continues is gone, so whether the finding is about an older one can't be told" ;;
    esac
    ! holds "the finding's sources" 'include "misbehavior"; mb_names_product' "$T/view.json" \
        || refuse "product-source the finding names a product source, so a merged fix or a person's answer closes it"
    count_of "the finding's accounts" '(.accounts // []) | length' "$T/view.json"
    [ "$COUNT" -gt 0 ] || refuse "no-account no account is recorded yet"
    ! holds "the finding's asks" --arg now "$(now_utc)" 'include "misbehavior"; mb_ask_out($now)' "$T/view.json" \
        || refuse "ask-pending an ask about this finding is still waiting for its account"
    [ "$(printf '%s' "$REASON" | wc -c | tr -d ' ')" -le 500 ] || refuse "scan the reason is over 500 bytes"
}

# TAKEN_BACK: the questions this run of withdraw has taken back so far, which
# every way it can stop early names.
TAKEN_BACK=
taken_back() { [ -z "$TAKEN_BACK" ] || printf '; already withdrawn:%s' "$TAKEN_BACK"; }

# refuse_ended <identity>: refuse when END, as question_end set it, keeps the
# finding from the run's own judgment: a person answered the question, or
# whether one did can't be told.
refuse_ended() {
    case "$END" in
        answered) refuse_answered ;;
        unclear) refuse "question-unclear whether a person settled question $1 can't be told: $WHY; so the run's own judgment doesn't settle the finding$(taken_back)" ;;
    esac
}

refuse_answered() {
    refuse "person-answered a question about this finding already has a person's answer${1:+, $1}, so the run's own judgment doesn't settle it$(taken_back)"
}

# manager_may_close: manager_may, and the judgment on record keeps the
# finding from nobody, and each of its questions to a person is open or was
# taken back, with no answer anywhere. Leaves in $T/openq.json the questions
# to a person that are still open, each as question_state gives it.
manager_may_close() {
    local n i=0 id
    manager_may
    mjq 'include "misbehavior"; mb_judged' "$T/view.json" >"$T/judged.json" || die_read "the judgment can't be read"
    case "$(jq -r '.reserved? // ""' "$T/judged.json")" in
        none) ;;
        '') refuse "not-judged record with judge first which of the reserved classes applies, or none" ;;
        *) refuse "reserved the finding was judged $(jq -r '.reserved' "$T/judged.json"), so a person settles it" ;;
    esac
    person_questions "$T/view.json" "$T/questions.json"
    count_of "the questions to a person" 'length' "$T/questions.json"
    n=$COUNT
    while [ "$i" -lt "$n" ]; do
        id=$(jq -r --argjson i "$i" '.[$i].identity // ""' "$T/questions.json") \
            || die_read "the questions to a person can't be read"
        look_for_answer "$id"
        i=$((i + 1))
    done
    jq 'map(select(.state == "open"))' "$T/questions.json" >"$T/openq.json" \
        || die_read "the questions to a person can't be read"
}

# own_ref: the hash of this run's own name in koto. Needs load_lineage.
own_ref() { sed -n 1p "$T/lineage.tsv" | cut -f1; }

# commit_manager <issue fields JSON>|--scan: commit_write, refusing a text
# that holds the name or id of this session or one it continues; with --scan
# only that scan, and nothing is written.
commit_manager() {
    local x=$1 d
    { printf '%s\n' "$SESSION" && awk -F'\t' '{ print $4; if ($3 != "-") print $3 }' "$T/lineage.tsv"; } >"$T/deny.txt" \
        || die_read "the list of the sessions $SESSION continues can't be written"
    set --
    while IFS= read -r d; do set -- "$@" "$d"; done <"$T/deny.txt"
    if [ "$x" = --scan ]; then scan_added "$T/new.json" "$@"; else commit_write "$T/new.json" "$x" "$@"; fi
}

# manager_record <closed|dismissed>: leave in $T/new.json the record of this
# run's own close or dismissal: who, the class judged and why, and with --line
# the digest of the correction it names, which the finding must record.
manager_record() {
    local d=
    if [ -n "$LINE" ]; then
        printf '%s' "$LINE" | mjq -R -s -j 'include "misbehavior"; mb_norm_text' >"$T/line.txt"
        d="sha256:$(sha256_file "$T/line.txt")"
        jq -e --arg d "$d" 'any((.stopgaps // [])[]; .rule_sha256 == $d)' "$T/view.json" >/dev/null \
            || refuse "line-mismatch the line is no correction this finding records"
    fi
    append '{closer: "manager", by: $by, class: $c, reason: $r} as $m
        | mb_record($k; $w; $at; (if $k == "closed" then {how: "local"} else {} end) + $m
            + (if $d == "" then {} else {line: $d} end))' \
        --arg k "$1" --arg by "$(own_ref)" --arg c "$(jq -r '.reserved' "$T/judged.json")" --arg r "$REASON" --arg d "$d"
}

# mode_judge: record which reserved class the finding falls in, or none, with
# the reason. A later judgment may only reserve what an earlier one didn't.
mode_judge() {
    local had
    read_for_write
    manager_may
    had=$(mjq -r 'include "misbehavior"; mb_judged | .reserved? // ""' "$T/view.json") \
        || die_read "the judgment can't be read"
    [ -z "$had" ] || { [ "$had" = none ] && [ "$RESERVED" != none ]; } \
        || refuse "judged the finding is already judged $had, and a later judgment can only reserve it"
    append 'mb_record("judged"; $w; $at; {by: $by, reserved: $c, reason: $r})' \
        --arg by "$(own_ref)" --arg c "$RESERVED" --arg r "$REASON"
    commit_manager '{}'
    written judged
}

# mode_close_manager <closed|dismissed> <state_reason>: settle the finding on
# the manager's own judgment. The record says so in `closer`, with who, the
# class judged and why.
mode_close_manager() {
    local kind=$1 at
    read_for_write
    manager_may_close
    count_of "the open questions" 'length' "$T/openq.json"
    [ "$COUNT" -eq 0 ] || refuse "question-open a question to a person about this finding is still open"
    manager_record "$kind"
    commit_manager "{\"state\": \"closed\", \"state_reason\": \"$2\"}"
    at=$(jq -r '.records[-1].at' "$T/new.json")
    if [ "$kind" = closed ]; then echo "close=local by=manager at=$at"; else echo "dismissed by=manager at=$at"; fi
}

# kept_answer <identity>: 0 when shirabe keeps a person's answer to the
# question on this machine that koto hasn't recorded, 1 when it keeps none. A
# folder it can't look into ends the read.
kept_answer() {
    local base=${XDG_STATE_HOME:-} d
    case "$base" in
        /*) ;;
        *) [ -n "${HOME:-}" ] || die_read "no home folder to look for a kept answer in"; base=$HOME/.local/state ;;
    esac
    for d in "$base" "$base/shirabe" "$base/shirabe/kept-answers"; do
        [ -e "$d" ] || return 1
        [ -d "$d" ] && [ -r "$d" ] && [ -x "$d" ] || die_read "the kept answers can't be looked at"
    done
    [ -e "$base/shirabe/kept-answers/${1%/*}+${1#*/}.json" ]
}

# look_at <identity>: read koto's history of the question and refuse as
# refuse_ended does, else leave END `open` or `taken-back`. koto lists a
# record it can't read as an `unreadable` entry, and one it doesn't allow
# under `anomalies`; a koto that prints `unread` names there the parts it
# couldn't read. With any of these the history is incomplete, which ends the
# read.
look_at() {
    koto decisions history -- "$1" >"$T/look.json" 2>"$T/koto.err" </dev/null \
        || die_read "koto decisions history $1: $(koto_err)$(taken_back)"
    jq -e '(.entries | type) == "array" and .anomalies == [] and (.unread // []) == [] and all(.entries[]; .entry != "unreadable")' \
        "$T/look.json" >/dev/null 2>&1 || die_read "the history of question $1 is incomplete$(taken_back)"
    question_end "$T/look.json" "$1"
    refuse_ended "$1"
}

# coordination_runs: leave in $T/coordination.txt the name of every
# coordination run koto lists. skills/coordinate/scripts/owed-answer.sh keeps
# an answer koto didn't record on such a run, and coordinate-open.sh beside it
# gives each one a name of this form. One koto leaves out because it can't
# read it ends the read, and so does a bucket koto couldn't list, since the
# list then lacks runs. Needs find_session's read of the list.
RE_COORDINATION_RUN='^coordinate-[a-z0-9-]+-[0-9]{8}T[0-9]{6}Z$'
coordination_runs() {
    local s
    ! grep -qF 'cloud sync: failed to list sessions' "$T/klist.err" \
        || die_read "koto session list: $(tr '\n' ' ' <"$T/klist.err" | cut -c1-300)"
    jq -r --arg re "$RE_COORDINATION_RUN" '.[] | objects | .id | strings | select(test($re))' \
        "$T/klist.json" >"$T/coordination.txt" || die_read "koto session list can't be read"
    : >"$T/unlisted.txt" || die_read "koto session list can't be read"
    tr ' ' '\n' <"$T/klist.err" | grep -E "$RE_COORDINATION_RUN" >"$T/unlisted.txt"
    [ "${PIPESTATUS[1]}" -le 1 ] || die_read "koto session list can't be read"
    while IFS= read -r s; do
        grep -qxF -- "$s" "$T/coordination.txt" \
            || die_read "koto can't read session $s: $(tr '\n' ' ' <"$T/klist.err" | cut -c1-300)"
    done <"$T/unlisted.txt"
}

# refuse_owed <identity> <session>: refuse when the session still owes koto an
# answer to the question. The keys are listed, so that a missing key and a
# failed read can be told apart.
refuse_owed() {
    koto context list "$2" --prefix "coord/owed-answer/$1.json" >"$T/owed.json" 2>"$T/koto.err" </dev/null \
        || die_read "koto context list $2: $(koto_err)"
    if holds "the keys of $2" 'if type == "array" then length > 0 else error("no list") end' "$T/owed.json"; then
        refuse_answered "$1, still to be recorded in session $2"
    fi
}

# look_for_answer <identity>: refuse when anything says a person has answered
# the question, or whether one has can't be told: koto's history of it, an
# answer shirabe keeps on this machine, or one still owed to koto by this run,
# a run it continues, a session the question was addressed to or any
# coordination run, since a person may answer in any of them. A run it
# continues or a session it was addressed to that koto no longer lists refuses
# the close, since an answer it still owed can't be looked for. Any of them
# koto leaves out because it can't read it ends the read; another session left
# out has no part in this. A question another session raised has no identity
# here, and there is nothing to look at. Needs load_lineage.
look_for_answer() {
    local id=$1 s gone=
    [ -n "$id" ] || return 0
    look_at "$id"
    if kept_answer "$id"; then refuse_answered "$id, kept on this machine"; fi
    went_to "$T/look.json" "$id"
    cut -f4 "$T/lineage.tsv" | sort -u - "$T/asked.txt" >"$T/runs.txt" \
        || die_read "whom question $id was addressed to can't be read"
    while IFS= read -r s; do
        find_session "$s"
        if [ -z "$FOUND_ID" ]; then
            ! left_out "$s" || die_read "koto can't read session $s: $(tr '\n' ' ' <"$T/klist.err" | cut -c1-300)"
            gone=$s
            continue
        fi
        refuse_owed "$id" "$FOUND_NAME"
    done <"$T/runs.txt"
    coordination_runs
    while IFS= read -r s; do
        refuse_owed "$id" "$s"
    done <"$T/coordination.txt"
    [ -n "$gone" ] || return 0
    END=unclear WHY="it went to session $gone, which koto no longer lists"
    refuse_ended "$id"
}

# mode_withdraw: take back the finding's open questions to a person, once the
# manager's close is allowed, so that none stays open behind it. Whatever
# would refuse a close with this --reason and --line, every look for an
# answer included, comes before the first withdrawal. Nothing open is no
# failure: a run that stopped after this step, or part way through it, goes
# on from here.
mode_withdraw() {
    local n i=0 id
    read_for_write
    manager_may_close
    count_of "the open questions" 'length' "$T/openq.json"
    n=$COUNT
    while [ "$i" -lt "$n" ]; do
        jq --argjson i "$i" '.[$i]' "$T/openq.json" >"$T/q.$i.json"
        [ -n "$(jq -r '.identity // ""' "$T/q.$i.json")" ] \
            || refuse "question-open another session raised the question, so this run can't withdraw it"
        i=$((i + 1))
    done
    manager_record closed
    commit_manager --scan
    i=0
    while [ "$i" -lt "$n" ]; do
        id=$(jq -r '.identity' "$T/q.$i.json")
        shirabe question withdraw "$id" --in "$(jq -r '.raiser' "$T/q.$i.json")" --reason "$REASON" \
            >"$T/withdraw.out" 2>"$T/withdraw.err" </dev/null
        # koto says how it went: an answer can arrive first.
        look_at "$id"
        if [ "$END" != taken-back ]; then
            echo "$PROG: question $id wasn't withdrawn: $(cat "$T/withdraw.out" "$T/withdraw.err" | tr '\n' ' ' | cut -c1-300)$(taken_back)" >&2
            exit 2
        fi
        TAKEN_BACK="$TAKEN_BACK $id"
        i=$((i + 1))
    done
    echo "withdrawn=$n"
}

mode_reopen() {
    local st
    read_for_write
    st=$(jq -r '.state' "$T/one.json")
    case "$st" in closed-local|dismissed) ;; *) refuse "not-reopenable the finding is $st" ;; esac
    [ "$(printf '%s' "$REASON" | wc -c | tr -d ' ')" -le 500 ] || refuse "scan the reason is over 500 bytes"
    append 'mb_record("reopened"; $w; $at; {reason: $r})' --arg r "$REASON"
    commit_write "$T/new.json" '{"state": "open"}'
    echo "reopened=$(jq '.records | length' "$T/new.json")"
}

# mode_ask: render the fixed ask from the issue's fields and print it with
# its digest; --record first records it as this session's judgment.
mode_ask() {
    local st why id to=subject digest rid
    read_issue "$REPO" "$FINDING" "$T/one.json"
    st=$(jq -r '.status' "$T/one.json")
    [ "$st" = ok ] || refuse "$st the issue isn't a readable record"
    require_open
    why=$(mjq -r 'include "misbehavior"; .finding.observed | mb_ask_refusal // ""' "$T/one.json")
    [ -z "$why" ] || refuse "ask the behavior line holds $why"
    mjq -j 'include "misbehavior"; .number as $n | .opened_at as $w | .finding | mb_ask_text($n; $w)' \
        "$T/one.json" >"$T/ask.txt"
    digest="sha256:$(sha256_file "$T/ask.txt")"
    id=$(jq -r '.finding.id' "$T/one.json")
    if [ "$RECORD" = 1 ]; then
        [ "$SELF" = 0 ] || to=self
        [ -z "$TO" ] || to=$TO
        jq -cn --arg a "$digest" --arg f "$id" --argjson n "$FINDING" --arg to "$to" \
            '{ask: $a, finding: $f, issue: $n, to: $to}' | tr -d '\n' >"$T/askreason.json"
        rid=$(koto_record "$SESSION" "source ask $id" "$T/askreason.json") \
            || { echo "$PROG: koto could not record the judgment: $(tr '\n' ' ' <"$T/koto.err" | cut -c1-300)" >&2; exit 2; }
    fi
    cat "$T/ask.txt"
    echo "ask=$digest"
    [ "$RECORD" = 0 ] || echo "recorded=$rid"
}

case "$MODE" in
    open) mode_open; exit 0 ;;
    asked) mode_asked; exit 0 ;;
    account) mode_account; exit 0 ;;
    source) mode_source; exit 0 ;;
    stopgap) mode_stopgap; exit 0 ;;
    fix) mode_fix; exit 0 ;;
    close)
        if [ "$PRODUCT" = 1 ]; then mode_close_product
        elif [ "$MANAGER" = 1 ]; then mode_close_manager closed completed
        else mode_close_local closed local-close completed; fi
        exit 0 ;;
    dismiss)
        if [ "$MANAGER" = 1 ]; then mode_close_manager dismissed not_planned
        else mode_close_local dismissed dismiss not_planned; fi
        exit 0 ;;
    judge) mode_judge; exit 0 ;;
    withdraw) mode_withdraw; exit 0 ;;
    reopen) mode_reopen; exit 0 ;;
    ask) mode_ask; exit 0 ;;
esac


# ---- the readers' shared steps ---------------------------------------------------

# find_issues <search scope> <out>: every issue in the scope that the label
# search or the body-marker search finds, as sorted, unique `repo<TAB>number`
# lines. A search GitHub reports incomplete, past its 1000-result cap, or
# with a short page ends the read.
find_issues() {
    local scope=$1 out=$2 q qe page got total n
    : >"$T/found.tsv"
    for q in "$scope label:$LABEL is:issue" "$scope \"misbehavior/1\" in:body is:issue"; do
        qe=$(jq -rn --arg q "$q" '$q | @uri')
        page=1 got=0 total=-1
        while :; do
            gh_get "search/issues?q=$qe&per_page=100&page=$page" "$T/search.json" || die_read "search: not found"
            [ "$(jq -r '.incomplete_results // false' "$T/search.json")" = false ] \
                || die_read "search \"$q\": GitHub reports incomplete results"
            total=$(jq -r '.total_count // -1' "$T/search.json")
            [ "$total" -ge 0 ] || die_read "search \"$q\": no total_count"
            [ "$total" -le 1000 ] || die_read "search \"$q\": $total results, past the search's 1000-result cap"
            n=$(jq '(.items // []) | length' "$T/search.json")
            jq -r '(.items // [])[] | [(.repository_url | sub("^.*/repos/"; "")), (.number | tostring)] | @tsv' \
                "$T/search.json" >>"$T/found.tsv" || die_read "search \"$q\": page $page can't be kept"
            got=$((got + n))
            [ "$got" -lt "$total" ] || break
            [ "$n" -gt 0 ] || die_read "search \"$q\": page $page came back empty with $got of $total read"
            page=$((page + 1))
        done
    done
    sort -u "$T/found.tsv" >"$out" || die_read "the search results can't be sorted"
}

# running_version <repo>: the version running for the repository, or empty.
running_version() {
    local v
    v=$(awk -F= -v r="$1" '$1 == r { v = substr($0, length(r) + 2) } END { print v }' "$T/running")
    if [ -z "$v" ] && [ "$1" = "$PLUGIN_REPO" ]; then
        v=$(jq -r '.version // ""' "$PLUGIN_ROOT/.claude-plugin/plugin.json")
    fi
    if [ -z "$v" ] && command -v "${1##*/}" >/dev/null 2>&1; then
        v=$("${1##*/}" --version 2>&1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.]+)?' | sed -n 1p)
    fi
    printf '%s' "$v"
}

# release_state <repo> <merge commit>: `ok`, `unreleased` or `not-installed`.
release_state() {
    local repo=$1 sha=$2 page=1 n tag run t
    echo '[]' >"$T/releases.json"
    while :; do
        gh_get "repos/$repo/releases?per_page=100&page=$page" "$T/rpage.json" || die_read "repos/$repo/releases: not found"
        n=$(jq 'length' "$T/rpage.json")
        jq -s '.[0] + .[1]' "$T/releases.json" "$T/rpage.json" >"$T/rel.tmp" && mv "$T/rel.tmp" "$T/releases.json"
        [ "$n" -eq 100 ] || break
        page=$((page + 1))
    done
    mjq -r 'include "misbehavior"; [ .[] | select((.draft | not) and (.prerelease | not)) | .tag_name ]
            | sort_by(mb_version_key) | .[]' "$T/releases.json" >"$T/tags.txt"
    # Oldest release first, so the first tag that holds the merge commit is
    # the earliest release a user could have installed with the fix.
    tag=
    while IFS= read -r t; do
        if contains "$repo" "$sha" "$t"; then tag=$t; break; fi
    done <"$T/tags.txt"
    if [ -z "$tag" ]; then echo unreleased; return; fi
    run=$(running_version "$repo")
    if [ -n "$run" ] && mjq -n -e --arg a "$run" --arg b "$tag" \
            'include "misbehavior"; ($a | mb_version_key) >= ($b | mb_version_key)' >/dev/null; then
        echo ok
    else
        echo not-installed
    fi
}

# stopgap_lines <read file> <out file>: one line per stopgap of a finding read
# by read_issue, as the stopgaps mode prints them. The lines are written only
# once every stopgap is decided, so a release read that fails partway leaves
# nothing.
stopgap_lines() {
    local one=$1 out=$2 state sg form seq digest row line frepo fsha rs
    load_rule_digests
    state=$(jq -r '.state' "$one")
    # One line per stopgap, not per entry: a later entry for the same stopgap
    # (the one `stopgap --end-refused` appends to set `held`) folds into the
    # first, keeping its seq and taking the latest held reason.
    jq -c '(.view.stopgaps // []) as $s
           | [ $s[].stopgap ] | reduce .[] as $k ([]; if index([$k]) then . else . + [$k] end)
           | .[] as $k | [ $s[] | select(.stopgap == $k) ] as $e
           | $e[0] + {held: ([ $e[].held | select(. != null) ] | last)}' "$one" >"$T/stopgaps.jsonl"
    jq -r '(.passed_fixes // [])[] | [.repo, .merge_commit] | @tsv' "$one" >"$T/fixes.tsv"
    while IFS= read -r sg; do
        printf '%s' "$sg" >"$T/sg.json"
        form=$(mjq -r 'include "misbehavior"; .stopgap | mb_parse_source | .form' "$T/sg.json")
        seq=$(jq -r '.seq' "$T/sg.json")
        case "$form" in
            memory|rule-file)
                echo "owner=$form $(mjq -r 'include "misbehavior"; .stopgap | mb_parse_source | .label' "$T/sg.json")"
                continue ;;
            brief|rule) ;;
            *) echo "keep=- no-row $seq"; continue ;;
        esac
        digest=$(mjq -r 'include "misbehavior"; .rule_sha256 // (.stopgap | mb_parse_source | .digest) // ""' "$T/sg.json")
        row=$(awk -F'\t' -v d="$digest" '$2 == d { print $1; exit }' "$T/rowdigests.tsv")
        if [ -z "$row" ]; then
            echo "keep=- no-row $seq"; continue
        fi
        if [ "$(jq -r '.held // ""' "$T/sg.json")" != "" ]; then
            echo "keep=$row end-refused"; continue
        fi
        case "$state" in
            closed-local) echo "keep=$row local-close"; continue ;;
            closed-product) ;;
            *) echo "keep=$row open"; continue ;;
        esac
        line="end=$row"
        while IFS="$(printf '\t')" read -r frepo fsha; do
            rs=$(release_state "$frepo" "$fsha") || exit 2
            if [ "$rs" != ok ]; then line="keep=$row $rs $frepo"; break; fi
        done <"$T/fixes.tsv"
        echo "$line"
    done <"$T/stopgaps.jsonl" >"$T/stopgaps.part"
    mv "$T/stopgaps.part" "$out"
}

# person_state <read file> <out file>: where the finding's latest
# question to a person stands, as question_state gives it. The state is `none`
# (no question to a person), `open` (raised and unanswered, or raised by a
# session other than --session and those it continues, whose
# answer this read doesn't resolve), `bound` (a person's answer to that
# question, given after it was asked and choosing local-close or dismiss, with
# decision the answer's SESSION/ID) or `unbound` (closed without such an
# answer: another decider, another question, neither choice, or no answer at
# all). Only the latest question is read, so an answer to an earlier one never
# binds. A koto read that fails ends the read.
person_state() {
    jq '[ (.view.asks // [])[] | select(.to == "person") ] | last' "$1" >"$T/pask.json" \
        || die_read "a question to a person can't be read"
    if [ "$(jq -r 'type' "$T/pask.json")" != object ]; then
        echo '{"state": "none"}' >"$2" || die_read "a question to a person can't be read"
        return
    fi
    question_state "$T/pask.json" "$2"
}

# owed_read <read file> <out file>: the read with the step the finding owes
# (`owed`), a person's answer that binds (`person_answer`), the judgment on
# record (`judged`) and a product-closed finding's stopgaps lines
# (`stopgaps`). The stopgaps are read only with rule rows to match (--rules or
# --session), and a person's answer only for a finding not closed.
owed_read() {
    local one=$1 out=$2 state manager=false
    if [ "$(jq -r '.status' "$one")" != ok ]; then
        jq '. + {owed: null, person_answer: null, judged: null, stopgaps: null}' "$one" >"$out"; return
    fi
    state=$(jq -r '.state' "$one")
    echo null >"$T/sgl.json"
    if [ "$state" = closed-product ] && [ -n "$RULES$SESSION" ]; then
        stopgap_lines "$one" "$T/sgl.txt"
        jq -R -s 'split("\n") | map(select(. != ""))' "$T/sgl.txt" >"$T/sgl.json"
    fi
    echo '{"state": "none"}' >"$T/person.json"
    case "$state" in
        closed-product|closed-local|dismissed) ;;
        *)
            # A finding with an account and no product source may be one its
            # recorder settles, which takes the sessions --session continues
            # and every question asked a person. For any other, those sessions
            # are read only when the latest question isn't --session's own.
            if [ -n "$SESSION" ] && mjq -e 'include "misbehavior"; .view
                    | ((.accounts // []) | length) > 0 and (mb_names_product | not)' "$one" >/dev/null; then
                load_lineage
                if in_lineage "$(jq -r '.finding.opener // ""' "$one")"; then
                    own_finding "$one"
                    [ $? != 1 ] || manager=true
                fi
            fi
            person_state "$one" "$T/person.json"
            if [ "$manager" = true ]; then
                jq '.view' "$one" >"$T/oview.json"
                person_questions "$T/oview.json" "$T/questions.json"
                jq --slurpfile q "$T/questions.json" '.answered = any($q[0][]; .answered == true)
                    | .here = all($q[0][] | select(.state == "open"); .here == true)' "$T/person.json" >"$T/person.tmp" \
                    && mv "$T/person.tmp" "$T/person.json" || die_read "a question to a person can't be read"
            fi ;;
    esac
    mjq --slurpfile sg "$T/sgl.json" --slurpfile p "$T/person.json" --arg now "$(now_utc)" \
        --argjson m "$manager" 'include "misbehavior";
        .state as $state
        | ((.product_check // "") | startswith("close=product ")) as $ok
        | any(($sg[0] // [])[]; startswith("end=")) as $ends
        | . + {stopgaps: $sg[0],
               person_answer: (if $p[0].state == "bound" then {decision: $p[0].decision, choice: $p[0].choice} else null end),
               judged: (.view | mb_judged),
               owed: (.view | mb_owed({state: $state, check_ok: $ok, now: $now, ends: $ends, person: $p[0].state,
                                       here: ($p[0].here // false), answered: ($p[0].answered // false), manager: $m}))}' \
        "$one" >"$out" || die_read "the owed step can't be worked out"
}

# pick_own <opener> <found> <out>: the lines of <found> (find_issues' output)
# whose finding <opener> opened or whose opener can't be told. The opener is
# the one in the first audit comment, which a readable record never changes
# later; the issue's body only repeats it. A finding is left out only when
# that comment is audit seq 1, was never edited, is by an account with write
# access and names another opener. Anything else stays in, so the full read
# decides it: no audit comment among the first three, a block that doesn't
# parse, an account that is gone. A request that fails, or whose answer lacks
# a finding or a comment, ends the read.
#
# 50 findings to a request keeps it far below GitHub's limit on a query's size.
# Three comments are enough because the writer adds the audit comment right
# after it opens the issue; one that comes later only costs a full read.
OPENERS_AT_ONCE=50
pick_own() {
    local opener=$1 found=$2 out=$3 total from=1 judged=0 q r num verdict login
    : >"$out" || die_read "no list of the run's own findings"
    total=$(awk 'END { print NR }' "$found") && [ -n "$total" ] || die_read "the findings can't be counted"
    while [ "$from" -le "$total" ]; do
        sed -n "${from},$((from + OPENERS_AT_ONCE - 1))p" "$found" >"$T/chunk.tsv" \
            || die_read "the findings can't be split into requests"
        from=$((from + OPENERS_AT_ONCE))
        while IFS="$(printf '\t')" read -r r num; do
            valid_repo "$r" && valid_num "$num" || die_read "search returned $r#$num"
        done <"$T/chunk.tsv"
        q=$(awk -F'\t' '{ split($1, r, "/")
            printf "%si%d:repository(owner:\"%s\",name:\"%s\"){issue(number:%s){number comments(first:3){totalCount nodes{body lastEditedAt author{__typename login}}}}}", (NR > 1 ? " " : ""), NR - 1, r[1], r[2], $2 }' "$T/chunk.tsv")
        gh api graphql -f "query=query{$q}" >"$T/openers.json" 2>"$T/gh.err" \
            || die_read "gh api graphql: $(tr '\n' ' ' <"$T/gh.err" | cut -c1-300)"
        # One `<repo> <number> read|other <login>` line per finding. A bot's
        # login has no [bot] suffix here, and the REST reads have it.
        mjq -r --arg o "$opener" --rawfile chunk "$T/chunk.tsv" 'include "misbehavior";
            . as $a
            | [ $chunk | split("\n")[] | select(. != "") | split("\t") ] | to_entries[]
            | .value as [$repo, $num] | $a.data["i\(.key)"].issue as $i
            | if $a.errors != null or $i.number != ($num | tonumber)
                 or ($i.comments.nodes | type) != "array"
                 or ($i.comments.nodes | length) != ([$i.comments.totalCount, 3] | min)
              then error("no whole answer for \($repo)#\($num)") else . end
            | (first($i.comments.nodes[] | select(.body // "" | mb_is_audit)) // null) as $c
            | (if $c == null then null else $c.body | mb_block("misbehavior/1-audit") end) as $b
            | (if $c.author.__typename == "User" then $c.author.login
               elif $c.author.__typename == "Bot" then "\($c.author.login)[bot]" else "" end) as $login
            | if $b != null and $b.seq == 1 and ($c | has("lastEditedAt")) and $c.lastEditedAt == null
                 and ($b.finding | type) == "object" and ($b.finding.opener | type) == "string"
                 and ($b.finding.opener | test("^[0-9a-f]{16}$")) and $b.finding.opener != $o
              then [$repo, $num, "other", $login] else [$repo, $num, "read", ""] end
            | @tsv' "$T/openers.json" >"$T/picked.tsv" 2>"$T/gh.err" \
            || die_read "gh api graphql: $(tr '\n' ' ' <"$T/gh.err" | cut -c1-300)"
        while IFS="$(printf '\t')" read -r r num verdict login; do
            judged=$((judged + 1))
            [ "$verdict" = other ] && can_write "$r" "$login" && continue
            printf '%s\t%s\n' "$r" "$num" >>"$out" || die_read "$r#$num can't be kept"
        done <"$T/picked.tsv"
    done
    [ "$judged" -eq "$total" ] || die_read "gh api graphql: an answer for $judged of $total findings"
}

# read_issues <found>: read_issue for every line of <found>, READS_AT_ONCE at
# a time, each into $T/read.<line number>/one.json. Each runs in a subshell
# with a T of its own, since read_issue names its files there, and starts with
# the permissions and default branches looked up so far. One that fails ends
# the read once the others beside it are done. Six keeps the number of requests
# GitHub sees at once small. When a caller's deadline stops the read, the
# requests already sent, six at most, end by themselves.
READS_AT_ONCE=6
read_issues() {
    local r num n=0 first=1 pids= f
    while IFS="$(printf '\t')" read -r r num; do
        [ -n "$r" ] || continue
        valid_repo "$r" && valid_num "$num" || die_read "search returned $r#$num"
        n=$((n + 1))
        mkdir "$T/read.$n" || die_read "no directory for $r#$num"
        for f in "$T"/perm.* "$T"/branch.*; do
            [ ! -f "$f" ] || cp "$f" "$T/read.$n/" || die_read "no copy of ${f##*/}"
        done
        ( T="$T/read.$n"; read_issue "$r" "$num" "$T/one.json" ) </dev/null &
        pids="$pids $!"
        [ $((n % READS_AT_ONCE)) -eq 0 ] || continue
        # shellcheck disable=SC2086
        end_reads "$first" "$n" $pids
        first=$((n + 1))
        pids=
    done <"$1"
    # shellcheck disable=SC2086
    end_reads "$first" "$n" $pids
}

# end_reads <first> <last> [<pid>...]: wait for the reads with these line
# numbers, and keep the permissions and default branches they looked up, so the
# reads after them don't ask again.
end_reads() {
    local n=$1 last=$2 pid f failed=0
    shift 2
    for pid in "$@"; do wait "$pid" || failed=1; done
    [ "$failed" -eq 0 ] || exit 2
    while [ "$n" -le "$last" ]; do
        for f in "$T/read.$n"/perm.* "$T/read.$n"/branch.*; do
            [ ! -f "$f" ] || cp "$f" "$T/" || die_read "no copy of ${f##*/}"
        done
        n=$((n + 1))
    done
}

# read_scope_owed <out> [<opener>]: read every finding the repository's
# searches find, or with <opener> only those pick_own keeps, with the step each
# owes, into one JSON array sorted by number. owed_read runs for one finding
# after another: it may ask koto, whose commands never run side by side here.
read_scope_owed() {
    local out=$1 r num n=0 total
    find_issues "repo:$REPO" "$T/found.sorted"
    if [ $# -ge 2 ]; then
        pick_own "$2" "$T/found.sorted" "$T/found.own"
        mv "$T/found.own" "$T/found.sorted" || die_read "no list of the run's own findings"
    fi
    read_issues "$T/found.sorted"
    echo '[]' >"$T/reads.json"
    while IFS="$(printf '\t')" read -r r num; do
        [ -n "$r" ] || continue
        n=$((n + 1))
        [ -s "$T/read.$n/one.json" ] || die_read "$r#$num: the read left nothing"
        owed_read "$T/read.$n/one.json" "$T/owed.json"
        jq -s '.[0] + [.[1] | del(.view, .passed_fixes)]' "$T/reads.json" "$T/owed.json" >"$T/reads.tmp" \
            && mv "$T/reads.tmp" "$T/reads.json" || die_read "$r#$num: the read doesn't parse"
    done <"$T/found.sorted"
    total=$(awk 'END { print NR }' "$T/found.sorted") && [ "$n" = "$total" ] || die_read "read $n findings, not all that were found"
    jq 'sort_by(.number)' "$T/reads.json" >"$out" || die_read "the findings can't be sorted"
}

# ---- modes -------------------------------------------------------------------

if [ "$MODE" = read ] && [ -n "$FINDING" ]; then
    read_issue "$REPO" "$FINDING" "$T/one.json"
    owed_read "$T/one.json" "$T/owed.json"
    jq 'del(.view, .passed_fixes)' "$T/owed.json"
    exit 0
fi

if [ "$MODE" = read ] && [ "$OPEN" = 1 ]; then
    read_scope_owed "$T/scope.json"
    # Printed only once every finding is read, so a read that fails partway
    # prints nothing.
    mjq -r --arg by "${CLOSED_BY:+$(hash16 "$CLOSED_BY")}" 'include "misbehavior";
        .[] | (.finding // {} | mb_closing) as $c
               | if .status != "ok" then "skipped #\(.number) \(.status)"
                 elif .state == "open" or .state == "traced" or .state == "fix-named" then "#\(.number) \(.state)"
                 elif .state == "closed-product" and any((.stopgaps // [])[]; startswith("end=")) then
                     "#\(.number) closed-product \([ .stopgaps[] | select(startswith("end=")) ] | join(" "))"
                 elif $by != "" and (.state == "closed-local" or .state == "dismissed")
                      and $c.closer == "manager" and $c.by == $by then
                     "#\(.number) \(.state) by=manager class=\($c.class) reason=\($c.reason | gsub("[[:cntrl:]\u2028\u2029]+"; " "))"
                 else empty end' "$T/scope.json"
    exit 0
fi

if [ "$MODE" = read ] && [ "$OWED" = 1 ]; then
    read_scope_owed "$T/scope.json" "$OPENER"
    jq -r --arg o "$OPENER" '.[] | if .status != "ok" then "skipped #\(.number) \(.status)"
                 elif .finding.opener == $o then "#\(.number) \(.owed)"
                 else empty end' "$T/scope.json" || die_read "the findings can't be printed"
    exit 0
fi

if [ "$MODE" = read ]; then
    if [ -n "$REPO" ]; then SCOPE="repo:$REPO"; else SCOPE="user:$OWNER"; fi
    find_issues "$SCOPE" "$T/found.sorted"
    echo '[]' >"$T/reads.json"
    while IFS="$(printf '\t')" read -r r num; do
        [ -n "$r" ] || continue
        valid_repo "$r" && valid_num "$num" || die_read "search returned $r#$num"
        read_issue "$r" "$num" "$T/one.json"
        jq -s '.[0] + [.[1]]' "$T/reads.json" "$T/one.json" >"$T/reads.tmp" && mv "$T/reads.tmp" "$T/reads.json"
    done <"$T/found.sorted"
    mjq --arg s "$SINCE" --arg u "$UNTIL" --argjson bar "$BAR" \
        'include "misbehavior"; sort_by(.repo, .number) | mb_tally($s; $u; $bar)' "$T/reads.json" >"$T/tally.json" \
        || die_read "the tally failed"
    if [ "$JSON" = 1 ]; then
        jq . "$T/tally.json"
    else
        jq -r 'to_entries[] | "\(.key): \(.value | tojson)"' "$T/tally.json"
    fi
    [ "$(jq '.over_bar | length' "$T/tally.json")" -eq 0 ] && exit 0
    exit 1
fi

# stopgaps
read_issue "$REPO" "$FINDING" "$T/one.json"
st=$(jq -r '.status' "$T/one.json")
if [ "$st" != ok ]; then
    echo "refused=$st"
    exit 1
fi
stopgap_lines "$T/one.json" "$T/stopgaps.out"
# Printed only once every stopgap is decided, so a release read that fails
# partway prints nothing.
cat "$T/stopgaps.out"
exit 0
