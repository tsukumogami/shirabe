#!/usr/bin/env bash
#
# check-skill.sh - the deterministic checks a pull request that changes a
# skill must pass
#
# The `skills/**` entry of .claude/shirabe-extensions/work-on.md runs this once
# per changed skill at /work-on's definition-of-done gate. It replaces running
# the eval harness there: evals run in the release precondition
# (.claude/shirabe-extensions/release.md), not in a pull request. Nothing here
# starts `claude` or calls a model.
#
# For skills/<skill>/ it:
#   1. checks koto, python3 and git are on PATH, naming each one that is
#      missing (exit 2). --list compiles no template, so it doesn't ask for
#      koto: the skill gate's closing job lists suites with none installed;
#   2. runs `shirabe validate` once over the skill's Markdown outside evals/
#      and koto-templates/, naming the shirabe it used: SHIRABE_BIN, else, in a
#      tree that is shirabe's source, the one the tree builds, wherever cargo
#      puts it. When that build can't be had the run stops (exit 2); it never
#      uses the installed release there. Any other tree uses the installed one
#      (exit 2 when there is none). A validator exit 4 (a file it left
#      unchecked) is shown as a notice and doesn't fail the gate. The step runs
#      under the gh guard ("The gh guard" below);
#   3. runs `koto template compile` on each koto-templates/*.md that is not a
#      *.mermaid.md;
#   4. runs each scripts/*_test.sh with `bash`, from the repository root, the
#      way the CI workflows invoke them, several at once (CHECK_SKILL_JOBS,
#      or what the host allows when it's unset), the costliest first,
#      reporting each in the order a serial run would. A failed suite is
#      reported with every FAIL line in its log (and the indented lines under
#      each), the 1-minute load when it ended, and its last 60 lines; the run
#      opens with the load at its start. Each suite's time is printed as it
#      ends (see "Times" below);
#   5. runs scripts/lib/check-evals-shape.py on evals/evals.json (a skill whose
#      SKILL.md declares disable-model-invocation: true may have none);
#   6. runs the script cases that check the skill's hand-offs, with the
#      tree's own runner, `scripts/lib/script-cases.py --for <skill>`: the
#      skill's own `grader: script` cases and every other skill's whose
#      `handoff` names it, so a change to a skill fails the cases other skills
#      keep on their hand-offs to it. Each failing case is its own failure,
#      `script case: <skill> <id> <name>`, with the runner's reason under it.
#      A case with no id is named `<skill> <name>`, here and below.
#      A skill with no script case of its own fails too, unless its
#      evals.json declares an exemption the runner accepts, which is printed.
#      A runner that is missing or exits with anything but 0 or 1 (an
#      evals.json it can't parse, say) fails the check closed;
#   7. runs scripts/check-pipe-readers.sh over the skill's directory, which
#      refuses a printf, echo or cat piped into grep -q or head;
#   8. runs scripts/check-mktemp-guards.sh over the skill's directory, which
#      refuses an unchecked mktemp whose value a cd, rm, mv or git acts on.
#
# Every check runs even after one fails. Each failure is reported with the
# file it concerns, and the run ends with the list of failures.
#
# Usage: scripts/check-skill.sh [--changed] [--list] [--local-part 1|2] <skill>
#   Run from anywhere; paths resolve against the repository root.
#   <skill> is the directory name under skills/, matching ^[a-z0-9][a-z0-9-]*$.
#   --changed  Run only the suites the branch's changes touch (step 4); every
#              other check runs as before, the script cases (step 6) in full
#              whatever changed: a branch that changes only an evals/ selects
#              few suites or none, and its cases still run. Used by the
#              verification map, never by CI. See "Selecting suites" below.
#   --list     Print the suites step 4 would launch, costliest first, one
#              repository-relative skills/<skill>/scripts/<name>_test.sh line
#              each, then the script cases step 6 would run, one
#              `script case: <skill> <id> <name>` line each, then exit 0
#              without running any check. With --changed the suites are the
#              selected ones, after a `check-skill: --changed ...` line giving
#              the reason for the selection; without it they are every suite
#              `check-skill.sh <skill>` runs, with no such line. The second
#              form is the full set a CI job running the plain command
#              covers, which the verification map's hosted declaration is
#              tested against.
#   --local-part 1|2
#              Run one of the two parts a skill's check is split into on a
#              developer's host, where the whole of it no longer fits the hour
#              the verification map can give a command. One part alone doesn't
#              check the skill: whoever runs only one has run about half of its
#              suites. Part 1 runs that half and no other check. Part 2 runs
#              the other half, the suites on own-slice rows, the script cases
#              and every other check. Together they run exactly what the check
#              runs without the option, each suite once. That holds in a fix
#              round too, where the gate may run one part and carry the other
#              over from an earlier run: which part a suite is in depends on
#              the skill's own files alone (its suites and its
#              check-skill.tsv), never on what changed, and a change to those
#              starts both parts again; so does one to this script or
#              lib/suite-slice.sh, since the gate carries nothing over a change
#              outside the skills' directories. And both parts select from the
#              whole branch's changes: SHIRABE_VERIFY_BASE is not used. What is
#              left: a fix in another skill alone can select more suites, and a
#              part that had passed is carried over without running those of
#              its half. SHIRABE_VERIFY_FULL=1 makes the gate run everything.
#              A `local-parts` row of the skill's check-skill.tsv declares the
#              split. Without one, part 1 is the whole check and part 2 is
#              refused (exit 2), so the map's `check-skill` row can ask for
#              part 1 of every skill. With SKILL_GATE_PART or SUITE_SLICE set
#              the option is refused, since those split the check for CI. The
#              last line says which part ran and what it left out. With --list,
#              the part's list.
#
# Selecting suites (--changed). The changed paths are `git diff --name-only
# --no-renames <merge-base>` plus untracked files, where the merge-base is
# HEAD's with the default branch (origin/HEAD's target, else origin/main,
# else main), as the verification gate computes it. In a /work-on fix round
# the gate sets SHIRABE_VERIFY_BASE to the round's base head for a skill the
# round's own diff touches (run-verification.sh's header): when it is set and
# names a commit by its hex id, the diff is from it instead of the merge-base,
# and a line says so; anything else is ignored with a line saying that, and
# the merge-base is used. Only the base changes; what follows is the same.
# A part of a split skill (--local-part) always uses the merge-base.
# CHECK_SKILL_CHANGED, when set, still wins. Selection is opt-in: a
# skill whose check-skill.tsv has no `shared`, `all` or `walk` row, or that has
# no such file, runs every suite, unless every changed path is under an evals/
# (the rule below). `cost`, `own-slice`, `alone` and `local-parts` rows order and
# split the suites; they say nothing about what a suite reads, so they don't opt a
# skill in. Otherwise each changed path is classified,
# and any path that selects every suite settles the run:
#   - nothing changed, or no merge-base: every suite;
#   - a path under any skill's evals/ (skills/<name>/evals/): the suites
#     that can read it (evals_readers: those that name evals directly or
#     through a helper, and those that walk the tree). The eval harness
#     reads evals/, the script suites mostly don't, so a change to it alone
#     runs few suites, or none;
#   - a Markdown file under docs/ or at the repository root, or a file under
#     .github/workflows/: the suites that name it (by file name, which a
#     suite naming its path does too). None names it: it selects none, and
#     says so. Suites that walk the tree are not added for these paths, since
#     CI runs every suite and the walkers are about half of coordinate's;
#   - any other path outside skills/<skill>/ (scripts/, references/, another
#     skill's files): every suite;
#   - a path under a subdirectory of scripts/ (testdata, test libraries):
#     every suite;
#   - scripts/<name>_test.sh: that suite;
#   - a deleted scripts/<file>: every suite;
#   - scripts/<file> named on a `shared` or `all` row of check-skill.tsv, or
#     sourced by two or more of the skill's files, and the skill's SKILL.md, a
#     file under its references/ or a koto-templates/<name>.md: what it
#     reaches (shirabe#1934). That's the suites that name it or one of its
#     callers, the own <stem>_test.sh of it and of each caller, and every
#     engine suite when it is a template or a template's front matter, where
#     koto's gates and actions run scripts, names it or a caller. Its callers
#     are the skill's scripts and the files under scripts/ subdirectories
#     whose code, not a comment, names it or another caller, followed to the
#     end of every chain. A jq module is also named by its
#     quoted stem, the way `include` names it; a file under references/ also
#     by `references`, and by `SKILL.md` when SKILL.md lists it. It or a
#     caller on an `all` row, deleted, or nothing selected: every suite. See
#     reach_suites;
#   - any other scripts/<file>: a script on an `all` row runs it, directly or
#     through other scripts (callers followed all the way up), every suite;
#     otherwise its own <stem>_test.sh, and every unit suite
#     (not *_engine_test.sh) that names the file or one of its callers, the
#     skill's other scripts/*.sh and *.jq files that name it, shared ones
#     excepted. Engine suites are taken only when no unit suite names any of
#     them, and when none does either, every suite runs;
#   - koto-templates/<name>.compat.json: as a scripts/ file would, since the
#     skill's scripts are what read it: the suites that name it or a script
#     that names it, unit suites first;
#   - anything else (other Markdown and data, check-skill.tsv itself): every
#     suite.
# Whatever the kind of a path under skills/<skill>/, every suite a `walk` row
# of check-skill.tsv declares as walking it is added to the selection: a suite
# that lists the tree with find or git ls-files and reads what it finds reaches
# the file without naming it, so nothing above would see it. A malformed walk
# row, or one naming no suite of the skill, runs every suite.
#
# Each suite's launch prints `check-skill: started bash <suite> (<n> of <m>)`,
# and a TERM or INT first prints `check-skill: stopped with <k> of <m> suites
# done; still running: <suites>`, so a check stopped at a time limit says
# where it stood. A suite's output is in a temporary file until the suite is
# reported, so the stop then prints `FAIL: bash <suite> (<how>; had failed
# before the stop)` and the failure lines for each suite that had failed and
# was not reported yet: one that had ended, or one still running whose output
# already has a failure line (suite_run_failure_lines). The summary lists both under failed.
#
# A stop also ends the script cases of step 6, unless something had killed their
# runner before it: each case has a process group of its own, and without the
# runner nothing says which ones are this run's. The stop then prints
# `check-skill: the script case runner was gone before this stop; script cases
# may still be running: <skill> <id> <name>, ...` and leaves them.
#
# Times. Each suite prints `check-skill: ended bash <suite>: <verdict> in <n>
# s` as it ends, and each script case of step 6 `script case ended: <skill>
# <id> <name>: <pass|fail>, <n> s`, both in the order they end, so a run cut
# short still says what the finished ones cost. The main shell prints the
# suites' lines, so none lands inside another suite's failure output; it looks
# five times a second. Once a stop is handled, only a suite that passed or
# skipped itself still gets its line: any other may just have been cut off. The
# `ok:` and `FAIL:` lines keep the glob's order. `check-skill: suites took <n>
# s` closes step 4, and the same line for the script cases closes step 6. A
# suite or script case that passed also has its lines that start with
# `figure: ` printed, the suite's under its `ok:` line.
#
# check-skill.tsv sits at skills/<skill>/check-skill.tsv, tab-separated, with
# `#` comments, and has seven kinds of row:
#   shared <file under scripts/>   a change to it runs what it reaches, engine
#                                  suites included, not only its unit suites
#   all <file under scripts/>      the file runs every suite (a test runner),
#                                  so a change to it, or to any file it runs
#                                  directly or through other scripts, runs
#                                  every suite
#   walk <suite file name> <glob> [<skip glob>]
#                                  the suite walks the skill's tree and reads
#                                  every file whose path under skills/<skill>/
#                                  matches <glob> and not <skip glob> (case
#                                  patterns, where * also matches /), so a
#                                  change to any such file selects it,
#                                  whatever else the path selects. A suite
#                                  whose walk covers several globs has a row
#                                  for each
#   cost <suite file name> <secs>  the suite's measured seconds, CPU or wall as
#                                  the file's own header says, the same for
#                                  every row; suites launch costliest first,
#                                  unlisted ones last in glob order
#   own-slice <suite file name>    under SUITE_SLICE i/n with n of 2 or more,
#                                  the suite takes slice n to itself: when it
#                                  is among the suites that would launch,
#                                  slice n runs the own-slice suites only and
#                                  slices 1 to n-1 split the rest, balanced
#                                  as before. For a suite that loads the whole
#                                  host, so no other suite of the skill runs
#                                  on its runner. A row naming no suite of the
#                                  skill is refused (exit 2) whenever a slice
#                                  of a non-empty suite list is taken, and
#                                  under --local-part of a split check
#   alone <suite file name>        the suite starts when no other suite of the
#                                  run is running, and none starts until it has
#                                  ended, in a slice and in a local part too.
#                                  For a suite that times something. It keeps
#                                  its place in the launch order. A row naming
#                                  no suite of the skill is refused (exit 2)
#   local-parts 2                  the skill's check is split in two for a
#                                  developer's host (--local-part). The
#                                  verification map then needs a row for each
#                                  part; skills/work-on/scripts/
#                                  verification-hosted-coverage_test.sh holds
#                                  the map to it
# .claude/shirabe-extensions/README.md has the rule for keeping it current.
#
# The suite runner (step 4). A skill's row of scripts/ci/skill-paths.tsv may
# name a runner, a script of this tree with its arguments. Each of the
# skill's suites then starts as `bash <runner> <suite>` instead of
# `bash <suite>`: coordinate's through skills/coordinate/scripts/run-tests.sh
# --suite (a PATH of declared tools only, `gh` and `koto` shadowed, the
# GitHub tokens unset), work-on's through scripts/run-suites.sh (a suite
# whose output says "command not found" fails). Those are the runners the
# skills' own workflows used, so a suite runs here as it ran there. A skill
# with no row, a row whose runner is `-`, and a tree with no table start each
# suite with `bash`. Either way the suite starts through the suite runner
# library's suite_run_direct, with SIGINT and SIGQUIT at their defaults.
#
# The gh guard (scripts/lib/suite-run.sh, "The gh guard"). Each suite, the
# validate step and the script cases start with the GitHub tokens unset and a
# `gh` first on PATH that records its arguments and refuses. A recorded call
# fails that suite or step whatever its exit status, naming the call: a program
# can take the refusal as "not signed in" and carry on. The validate step puts
# the tree's scripts/lib/stand-in-gh in front, when the tree has one, since a
# roadmap or plan can need a GitHub read.
#
# Environment:
#   CHECK_SKILL_JOBS   How many of the skill's suites, and then of its script
#                      cases, run at once, 1 to 99: one number for both. 1
#                      runs them one after another. Anything else is a usage
#                      error (exit 2). Unset or empty, the host decides
#                      (default_jobs): half its processors, no fewer than 4
#                      for suites and 1 for script cases, no more than 14, and
#                      then no more than one per GiB of memory available (on
#                      macOS, of all its memory). The run says both numbers
#                      and what they came from.
#   CHECK_SKILL_MEMINFO
#                      TEST-ONLY. A file to read in place of /proc/meminfo.
#   CHECK_SKILL_ROOT   TEST-ONLY. Replaces the repository root, so
#                      scripts/check-skill_test.sh can point the checks at a
#                      throwaway skills/ tree. The shape helper always comes
#                      from this script's own checkout; the script-case runner
#                      always comes from the tree, since it runs the cases of
#                      the repository two levels above its own file. No
#                      extension file or workflow sets it.
#   CHECK_SKILL_CHANGED
#                      TEST-ONLY. With --changed, the changed paths, one per
#                      line, in place of the ones git reports. No extension
#                      file or workflow sets it.
#   SHIRABE_SUITE_SUMMARY
#                      A file to keep the suite summary in, which the
#                      verification gate's supervisor sets for each command it
#                      runs and copies into the command's record. When set (and
#                      not with --list), the script writes one JSON object,
#                      {"passed": [...], "failed": [...], "self_skipped": [...],
#                      "running": [...], "not_started": [...]}, each list the
#                      suites in that state by the names --changed --list
#                      prints, every selected suite in exactly one list.
#                      From the first of the checks that follow the suites
#                      until the last ends, the lists hold those checks too
#                      (CHECKS). A
#                      suite that skipped itself is in self_skipped, unless CI
#                      is set and no declaration covers it, which puts it in
#                      failed. It is written once the
#                      selection is known, at each launch, as each suite ends,
#                      at the end and first thing on TERM or INT, each time to
#                      a temporary file renamed over the last, so a KILL leaves
#                      the last whole summary. On TERM or INT it is written
#                      again once the running suites' output has been read: one
#                      that had already printed a failure line moves from
#                      running to failed. The variable is unset before any
#                      check runs, so no suite can write the summary itself.
#                      Unset, nothing is written and nothing else changes.
#   GITHUB_STEP_SUMMARY
#                      A CI step's summary file. When set (and not with
#                      --list), step 4 ends by appending the table every
#                      suite runner writes (scripts/lib/suite-run.sh): one
#                      row per selected suite, with its result (`passed`,
#                      `failed`, `self-skipped`, `self-skipped (declared)`,
#                      or `not run` for one that never started), its seconds
#                      and its DISABLED count, and a line per skip's reason.
#                      Taken and unset before any check runs,
#                      like SHIRABE_SUITE_SUMMARY, so a suite that drives a
#                      runner of its own writes nothing into this step's
#                      summary. Unset, no table is written.
#   SKILL_GATE_PART    Which half of the run to make, for the skill gate's two
#                      parts (.github/workflows/check-skill-gate.yml). `suites`
#                      runs step 4 only, still resolving the shirabe the
#                      suites read through SHIRABE_BIN; `checks` runs every
#                      step but 4. Unset or empty runs both. Any other value
#                      is a usage error (exit 2). --list honours it: `suites`
#                      lists no script cases, `checks` no suites.
#   SUITE_SLICE        i/n: step 4 runs only slice i of n of the suites it
#                      would otherwise launch (after --changed's selection),
#                      chosen by scripts/lib/suite-slice.sh, so the n slices of
#                      a CI matrix run every suite exactly once (a suite on an
#                      own-slice row of check-skill.tsv takes slice n to
#                      itself, and the rest split over 1 to n-1). The run says
#                      `check-skill: k of N suites (slice i/n)`. Unset or
#                      empty runs every suite. --list lists the slice.
#   SUITE_SLICE_COSTS  The cost table the slices are balanced on; unset, the
#                      skill's own check-skill.tsv when it has one.
#                      These three are read and then unset before any check
#                      runs, so no suite or script case slices its own work
#                      or sees a part.
#   SHIRABE_VERIFY_BASE
#                      With --changed, the commit the changed paths are diffed
#                      against in place of the merge-base (see "Selecting
#                      suites"). The verification gate's supervisor sets it in
#                      a fix round. Not used with --local-part on a split
#                      skill. Unset before any check runs, like
#                      SHIRABE_SUITE_SUMMARY.
#   KOTO_SESSIONS_BASE, KOTO_TICK_SESSION, KOTO_SESSION_*
#                      Cleared before any check runs: a koto session running
#                      this script passes its own store and session to it, and
#                      no suite may reach the caller's store.
#
# Exit codes:
#   0 - every check passed
#   1 - at least one check failed; each is listed
#   2 - usage error, an unknown skill, a required tool is missing, a
#       malformed row of scripts/ci/declared-skips.tsv, or the repository
#       root or a temporary file can't be set up
#   130, 143 - stopped by INT or TERM; the suites it had started are stopped
#              too, and so are the script cases, or the log says that they may
#              still be running

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SHAPE_CHECK="$SCRIPT_DIR/lib/check-evals-shape.py"
# The tree's own script-case runner, relative to the root (step 6).
CASE_RUNNER="scripts/lib/script-cases.py"
ROOT="${CHECK_SKILL_ROOT:-$(cd "$SCRIPT_DIR/.." && pwd)}"

usage() {
    echo "usage: scripts/check-skill.sh [--changed] [--list] [--local-part 1|2] <skill>" >&2
    echo "  --local-part 1 runs about half of a split skill's suites and no other check;" >&2
    echo "  --local-part 2 runs the other suites and every other check. One part alone" >&2
    echo "  doesn't check the skill: run both." >&2
    exit 2
}

CHANGED=0
LIST=0
LOCAL_PART=""
while [ $# -gt 1 ]; do
    case "$1" in
        --changed) CHANGED=1 ;;
        --list) LIST=1 ;;
        --local-part)
            case "$2" in 1|2) LOCAL_PART=$2 ;; *) usage ;; esac
            shift
            ;;
        *) usage ;;
    esac
    shift
done
[ $# -eq 1 ] || usage
SKILL="$1"

# The suite summary's file (see the header). Taken here and unset, so nothing
# this script starts sees it: a suite that wrote there would put its own
# summary in place of this script's.
SUMMARY="${SHIRABE_SUITE_SUMMARY:-}"
unset SHIRABE_SUITE_SUMMARY
[ "$LIST" = 0 ] || SUMMARY=""
# A CI step's summary file, for the per-suite table (see the header). Taken
# and unset for the same reason.
STEP_SUMMARY="${GITHUB_STEP_SUMMARY:-}"
unset GITHUB_STEP_SUMMARY
[ "$LIST" = 0 ] || STEP_SUMMARY=""
# The table's writer, shared with the other suite runners. This script keeps
# its own launcher (cost order, the JSON summary, the stop report).
# shellcheck source=scripts/lib/suite-run.sh
. "$SCRIPT_DIR/lib/suite-run.sh"
# shellcheck source=scripts/lib/tree-shirabe.sh
. "$SCRIPT_DIR/lib/tree-shirabe.sh"
# The base --changed diffs against in a fix round (see the header). Taken here
# and unset for the same reason: a suite that runs this script on a fixture
# repository must diff against that repository's merge-base.
VERIFY_BASE="${SHIRABE_VERIFY_BASE:-}"
unset SHIRABE_VERIFY_BASE

if ! grep -Eq '^[a-z0-9][a-z0-9-]*$' <<<"$SKILL" \
    || [ "$(printf '%s\n' "$SKILL" | wc -l | tr -d ' ')" != "1" ]; then
    echo "check-skill: invalid skill name (must match ^[a-z0-9][a-z0-9-]*\$)" >&2
    exit 2
fi

# The part of the run and the slice (see the header), taken here and unset so
# that nothing this script starts sees them: a suite that runs its own list
# through the selector would otherwise slice it a second time.
PART="${SKILL_GATE_PART:-}"
case "$PART" in
    ""|suites|checks) ;;
    *)
        echo "check-skill: SKILL_GATE_PART must be suites or checks (or unset)" >&2
        exit 2
        ;;
esac
SLICE="${SUITE_SLICE:-}"
SLICE_COSTS="${SUITE_SLICE_COSTS:-}"
unset SKILL_GATE_PART SUITE_SLICE SUITE_SLICE_COSTS
if [ -n "$LOCAL_PART" ] && [ -n "$PART$SLICE" ]; then
    echo "check-skill: --local-part can't be combined with SKILL_GATE_PART or SUITE_SLICE, which split the check for CI" >&2
    exit 2
fi
# run_part <part>: whether this run makes the steps of <part>.
run_part() { [ -z "$PART" ] || [ "$PART" = "$1" ]; }

missing=""
for tool in koto python3 git; do
    [ "$tool" != koto ] || [ "$LIST" = 0 ] || continue
    command -v "$tool" >/dev/null || missing="$missing $tool"
done
if [ -n "$missing" ]; then
    echo "check-skill: required tool(s) not on PATH:$missing" >&2
    exit 2
fi

# koto hands the commands it runs its own session context: KOTO_SESSIONS_BASE
# names the session store, and KOTO_TICK_SESSION the session ticking. A
# check run from a koto session (the verification gate is one) would pass
# them to every suite, which then reads and writes that real store whatever
# HOME it gives itself. The KOTO_SESSION_* settings (a backend, a bucket) are
# cleared too, so a suite never reaches an owner's cloud store either.
unset KOTO_SESSIONS_BASE KOTO_TICK_SESSION
for v in $(env | sed -n 's/^\(KOTO_SESSION_[A-Za-z0-9_]*\)=.*/\1/p'); do
    unset "$v"
done

cd "$ROOT" || { echo "check-skill: cannot enter $ROOT" >&2; exit 2; }
# The declared skips (scripts/ci/declared-skips.tsv) of the tree the suites
# run from; a malformed row stops the run before anything runs.
SUITE_RUN_LABEL=check-skill
suite_run_declarations_load "$ROOT" || exit 2

SKILL_DIR="skills/$SKILL"
if [ ! -d "$SKILL_DIR" ]; then
    echo "check-skill: no such skill: $SKILL_DIR" >&2
    exit 2
fi

# default_jobs: how many suites, and how many script cases, run at once when
# CHECK_SKILL_JOBS doesn't say. Sets JOBS (suites), CASE_JOBS (script cases)
# and JOBS_FROM. A suite keeps about one processor busy, so half the
# processors leaves the other half to whatever else the host runs; the floor of
# 4 is what every host ran before this was computed, CI's small runners
# included. Script cases have no such floor: they ran one at a time before, and
# each has a time limit of its own (300 s in script-cases.py, or up to 600 for
# a case that runs alone). Four at once on
# the hosted macOS runner, with 3 processors, took two of coordinate's cases
# past it; one at a time they took 139 to 232 s there (the hosted runs of
# shirabe#3089, December 2026). The ceiling of 14 leaves room under the
# verification gate, which stops a check at 256 processes: with 16 at once,
# coordinate's suites peaked at 168. Memory only lowers the numbers: a host with
# less than 1 GiB per job is taken to be one that would swap. That a suite needs
# far less than that is an estimate; nobody has measured it. With no readable
# processor count each number is its floor, and memory that can't be read lowers
# nothing.
default_jobs() {
    local cpus mib most info="${CHECK_SKILL_MEMINFO:-/proc/meminfo}"
    cpus=$(nproc 2>/dev/null || getconf _NPROCESSORS_ONLN 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null)
    case "$cpus" in ''|*[!0-9]*) cpus=0 ;; esac
    if [ -r "$info" ]; then
        mib=$(awk '$1 == "MemAvailable:" { print int($2 / 1024); exit }' "$info")
    else
        # macOS says how much there is, not how much is free, which is why
        # JOBS_FROM below says only "memory".
        mib=$(sysctl -n hw.memsize 2>/dev/null | awk '{ print int($1 / 1048576) }')
    fi
    case "$mib" in ''|*[!0-9]*) mib=0 ;; esac
    most=14
    if [ "$mib" -gt 0 ] && [ "$most" -gt $((mib / 1024)) ]; then
        most=$((mib / 1024))
        [ "$most" -ge 1 ] || most=1
    fi
    JOBS=$((cpus / 2))
    [ "$JOBS" -ge 4 ] || JOBS=4
    [ "$JOBS" -le "$most" ] || JOBS=$most
    CASE_JOBS=$((cpus / 2))
    [ "$CASE_JOBS" -ge 1 ] || CASE_JOBS=1
    [ "$CASE_JOBS" -le "$most" ] || CASE_JOBS=$most
    [ "$cpus" -gt 0 ] || cpus=unknown
    [ "$mib" -gt 0 ] || mib=unknown
    JOBS_FROM="processors: $cpus, MiB of memory: $mib"
}
JOBS="${CHECK_SKILL_JOBS:-}"
CASE_JOBS=$JOBS
JOBS_FROM="CHECK_SKILL_JOBS"
[ -n "$JOBS" ] || default_jobs
if ! grep -Eq '^[1-9][0-9]?$' <<<"$JOBS" \
    || [ "$(printf '%s\n' "$JOBS" | wc -l | tr -d ' ')" != "1" ]; then
    echo "check-skill: CHECK_SKILL_JOBS must be a whole number from 1 to 99" >&2
    exit 2
fi

LOG="$(mktemp)" || { echo "check-skill: cannot create a temporary file" >&2; exit 2; }
RUNS="$(mktemp -d)" || { rm -f "$LOG"; echo "check-skill: cannot create a temporary directory" >&2; exit 2; }
trap 'rm -rf "$LOG" "$RUNS"' EXIT
# A stopped check stops the suites it started too: verification's timeout
# signals the whole process group, but a person's ^C or a plain kill of this
# script must not leave them running. Signalling each job and the two levels
# below it left anything deeper running (a script a suite runs, and what that
# script starts), and so did a suite that ignores TERM or drops one as it
# forks. So the whole tree is read from one process table, TERMed, given up to
# two seconds, and whatever is still there then, or started meanwhile, is
# KILLed. The suites stay in this script's process group rather than getting
# groups of their own: the verification gate counts that group's processes for
# its max_procs bound and kills the group after every command, and a suite in
# another group would escape both.
#
# our_processes prints every process started under this script, at any depth,
# and, when this script leads its own process group (a terminal's job, or the
# gate's command), every other member of that group: a suite's child whose
# parent already exited was reparented to pid 1 and is nobody's descendant
# here, but it kept the group. The ps and awk it runs are listed too; they have
# exited by the time anything is signalled.
our_processes() {
    ps -A -o pid=,ppid=,pgid= 2>/dev/null | awk -v me="$$" '
        { pid[NR] = $1; par[NR] = $2; grp[NR] = $3; if ($1 == me) mine = $3 }
        END {
            under[me] = 1
            do {
                more = 0
                for (i = 1; i <= NR; i++)
                    if (!(pid[i] in under) && (par[i] in under)) { under[pid[i]] = 1; more = 1 }
            } while (more)
            for (i = 1; i <= NR; i++)
                if (pid[i] != me && ((pid[i] in under) || (mine == me && grp[i] == me))) print pid[i]
        }'
}
# stop_suites TERMs the script cases along with their runner, so one can end
# before the runner has taken its own TERM up. The file it makes first tells the
# runner that a case ending from then on was stopped, not failed. Waiting for
# the runner instead would hold the cases' TERM back past the verification
# gate's KILL, which reaches this script and the runner but no case: each has a
# session of its own.
#
# The stop goes on when that file can't be made: at worst a case it ended has an
# "ended" line that says it failed. The line is `true >`, not `: >`, because in
# POSIX mode bash exits when a redirection fails on a special builtin.
stop_suites() {
    local first p alive n=0
    true > "$RUNS/stopping"
    # The list always holds the ps that made it, so an empty one is a failed
    # read, never "nothing is running": read it again, three times at most.
    while first=$(our_processes); [ -z "$first" ]; do
        n=$((n + 1))
        if [ "$n" -ge 3 ]; then
            echo "check-skill: cannot list the processes to stop; suites may still be running" >&2
            report_lost_cases
            return 0
        fi
        sleep 0.1
    done
    # After the list is read: while the runner is alive its cases are on it.
    report_lost_cases
    n=0
    # shellcheck disable=SC2086 # a list of pids
    kill -TERM $first 2>/dev/null
    while [ "$n" -lt 20 ]; do
        alive=""
        for p in $first; do
            if kill -0 "$p" 2>/dev/null; then alive=1; break; fi
        done
        [ -n "$alive" ] || break
        sleep 0.1
        n=$((n + 1))
    done
    report_failing late
    # shellcheck disable=SC2086,SC2046 # lists of pids
    kill -KILL $first $(our_processes) 2>/dev/null
}
# The script case runner's pid while it is waited for, and the script cases it
# left behind, once it is known to be gone (empty when it left none).
CASES_PID=""
CASES_LOST=""
# find_lost_cases <the runner's exit status, or "unknown">: set CASES_LOST to the
# cases that the runner logged as started and not as ended. On 130 and 143 its
# own handler has ended them, or it had not started any. No other status says
# that: a runner that crashed exits 1, as it does when a case failed.
find_lost_cases() {
    case "$1" in 130|143) return 0 ;; esac
    CASES_LOST=$(LC_ALL=C awk '
        /^script case started: / { name[++n] = substr($0, 22) }
        /^script case ended: .*: (pass|fail), [0-9.]+ s$/ {
            line = substr($0, 20)
            sub(/: (pass|fail), [0-9.]+ s$/, "", line)
            ended[line] = 1
        }
        END {
            for (i = 1; i <= n; i++)
                if (!(name[i] in ended)) { printf "%s%s", sep, name[i]; sep = ", " }
        }' "$LOG" 2>/dev/null) || CASES_LOST="which ones isn't known"
}
# report_lost_cases: on a stop, name the script cases it can't end because their
# runner was gone before it. Whether the runner is alive is for the job table to
# say, which knows this script's own children: a pid alone may be another
# process's by now. When the table doesn't list a runner whose pid answers all
# the same, nobody can tell, and the cases are named too.
report_lost_cases() {
    local rc=unknown how="was gone before this stop"
    if [ -n "$CASES_PID" ]; then
        # shellcheck disable=SC2046,SC2005 # one line of pids
        case " $(echo $(jobs -rp)) " in *" $CASES_PID "*) return 0 ;; esac
        if ! kill -0 "$CASES_PID" 2>/dev/null; then
            wait "$CASES_PID" 2>/dev/null
            rc=$?
        else
            how="can't be told from another process"
        fi
        find_lost_cases "$rc"
    fi
    [ -n "$CASES_LOST" ] || return 0
    echo "check-skill: the script case runner $how; script cases may still be running: $CASES_LOST; their temporary folders (script-case.*) may remain too"
}
LAUNCHED=0
# report_ended [stopped]: the line of each suite that has ended and has none
# yet (ENDED holds the indexes of those that do). With `stopped`, only for one
# that passed or skipped itself: a stop makes most suites fail. One whose own
# trap cleans up and doesn't exit can still end with 0, and is named as passed.
ENDED=" "
report_ended() {
    local i=0 kind secs
    [ "$LAUNCHED" -gt 0 ] || return 0
    while [ "$i" -lt "${#suites[@]}" ]; do
        if [ -f "$RUNS/$i.rc" ] && [[ "$ENDED" != *" $i "* ]]; then
            kind="" secs=""
            [ ! -f "$RUNS/$i.verdict" ] || read -r kind _ < "$RUNS/$i.verdict"
            [ ! -f "$RUNS/$i.secs" ] || read -r secs < "$RUNS/$i.secs"
            case "$kind" in passed) ;; skip*|declared) kind="skipped itself" ;; *) kind=failed ;; esac
            if [ "$kind" != failed ] || [ -z "${1:-}" ]; then
                ENDED="$ENDED$i "
                echo "check-skill: ended bash ${suites[$i]}: $kind in ${secs:-?} s"
            fi
        fi
        i=$((i + 1))
    done
}
# report_stopped: once suites have launched, says how many finished and which
# are still running (a log but no status yet). on_stop runs it early, because
# the verification gate sends KILL a second after TERM; when a KILL comes with
# no trap run, the launch lines are what's left.
report_stopped() {
    local i=0 finished=0 running=""
    [ "$LAUNCHED" -gt 0 ] || return 0
    while [ "$i" -lt "${#suites[@]}" ]; do
        if [ -f "$RUNS/$i.rc" ]; then
            finished=$((finished + 1))
        elif [ -f "$RUNS/$i.log" ]; then
            running="$running${running:+, }${suites[$i]}"
        fi
        i=$((i + 1))
    done
    echo "check-skill: stopped with $finished of ${#suites[@]} suites done; still running: ${running:-none}"
}
# The checks that follow the suites, in the order they run, and the one running
# now (empty before the first and after the last), and those that failed, each
# between bars. A stop there has every suite done, so without these the record
# would say nothing was cut off.
CHECKS=("eval shape" "script cases" "pipe readers" "mktemp guards")
CHECK_NOW=""
CHECK_FAILED="|"
CHECKS_OVER=0
# report_stopped_check: on a stop during one of those checks, say which it was
# and which never started; on a stop before them, say that none started. The
# summary lists them only once the first has begun.
# It also prints the script cases that had failed. The case runner writes a
# `script case ended: ...: fail` line to $LOG as each one fails; its FAIL line,
# which says why, comes once the cases before it are done, and is used when it
# is there. $LOG goes when this script exits. The other checks
# print their own failure as they end.
report_stopped_check() {
    local c later="" past=0 lines=""
    if [ -z "$CHECK_NOW" ]; then
        if [ "$CHECKS_OVER" = 1 ] || ! run_part checks; then return 0; fi
        for c in "${CHECKS[@]}"; do later="$later${later:+, }$c"; done
        echo "check-skill: stopped before the checks that follow the suites; never started: $later"
        return 0
    fi
    for c in "${CHECKS[@]}"; do
        [ "$past" = 0 ] || later="$later${later:+, }$c"
        [ "$c" != "$CHECK_NOW" ] || past=1
    done
    echo "check-skill: stopped while running the check: $CHECK_NOW; never started: ${later:-none}"
    [ "$CHECK_NOW" = "script cases" ] || return 0
    lines=$(LC_ALL=C awk '
        /^== / { skill = substr($0, 4) }
        /^FAIL / {
            line = skill " " substr($0, 6)
            why[substr(line, 1, index(line, ": ") - 1)] = line
        }
        /^script case ended: .*: fail, [0-9.]+ s$/ {
            line = substr($0, 20)
            ended[++n] = line
            name[n] = substr(line, 1, index(line, ": ") - 1)
        }
        END {
            for (i = 1; i <= n; i++)
                print "      FAIL: script case: " (name[i] in why ? why[name[i]] : ended[i])
        }' "$LOG" 2>/dev/null)
    [ -n "$lines" ] || return 0
    CHECK_FAILED="$CHECK_FAILED$CHECK_NOW|"
    echo "FAIL: script cases (still running; had failed before the stop)"
    printf '%s\n' "$lines"
    write_summary
}
# report_failing [late]: print each suite that had failed and was not reported before
# the stop (see the header), once, and put the running ones among them in
# FAILING (indexes between spaces), which write_summary lists as failed; then
# write the summary again. NEXT is the first suite report_ready had not
# printed yet. A signal's exit status is the stop's, not a failure. With
# `late`, once the suites have had a TERM, a running suite counts only by a
# nested runner's own report (suite_run_failed_before_stop): any other failure
# line that came since may be the stop's own doing.
FAILING=" "
SAID=" "
NEXT=0
report_failing() {
    local i=$NEXT kind how lines rc new=0
    [ "$LAUNCHED" -gt 0 ] || return 0
    while [ "$i" -lt "${#suites[@]}" ]; do
        how="" lines="" rc=""
        case "$SAID" in *" $i "*) i=$((i + 1)); continue ;; esac
        if [ -f "$RUNS/$i.rc" ]; then
            kind=failed
            [ ! -f "$RUNS/$i.verdict" ] || read -r kind _ < "$RUNS/$i.verdict"
            read -r rc < "$RUNS/$i.rc"
            case "$kind:$rc" in
                failed:129|failed:130|failed:137|failed:143) ;;
                failed:*)
                    how="exited $rc"
                    lines=$(suite_run_failure_lines "$RUNS/$i.log") ;;
            esac
        elif [ -f "$RUNS/$i.log" ]; then
            if [ "${1:-}" != late ] || suite_run_failed_before_stop "$RUNS/$i.log"; then
                lines=$(suite_run_failure_lines "$RUNS/$i.log")
            fi
            if [ -n "$lines" ]; then
                how="still running"
                FAILING="$FAILING$i "
                new=1
            fi
        fi
        if [ -n "$how" ]; then
            SAID="$SAID$i "
            echo "FAIL: bash ${suites[$i]} ($how; had failed before the stop)"
            [ -z "$lines" ] || printf '%s\n' "$lines" | sed 's/^/      /'
        fi
        i=$((i + 1))
    done
    [ "$new" = 0 ] || write_summary
}
# write_summary [final]: the suite summary, when one is asked for (see the
# header), from each suite's files under $RUNS: a status file, finished (passed
# on 0, failed otherwise); a log and no status, running, or failed when
# report_failing found a failure in it or once every
# job has ended (`final`), which report_ready reports as no exit status
# recorded; neither, not started. Builtins only but the rename, since the TERM
# trap runs it with the verification gate's KILL a second away. QSUITES holds
# the suites' names already quoted for JSON, and SUMMARY_READY says they are
# known: a TERM before that has no selection to report. During a check that
# follows the suites (CHECK_NOW), the checks are listed too: the ones before it
# as passed or failed, it as running or failed, the ones after as not started.
SUMMARY_READY=0
SUMMARY_SEEN=""
write_summary() {
    [ -n "$SUMMARY" ] && [ "$SUMMARY_READY" = 1 ] || return 0
    local i=0 rc kind q p="" f="" s="" r="" n="" past=0 tmp="$SUMMARY.$$.tmp"
    while [ "$i" -lt "${#suites[@]}" ]; do
        q=${QSUITES[$i]}
        if [ -f "$RUNS/$i.rc" ]; then
            kind=""
            [ ! -f "$RUNS/$i.verdict" ] || read -r kind _ < "$RUNS/$i.verdict"
            case "$kind" in
                passed) p="$p${p:+,}$q" ;;
                skipped|declared) s="$s${s:+,}$q" ;;
                *) f="$f${f:+,}$q" ;;
            esac
        elif [ -f "$RUNS/$i.log" ]; then
            kind=running
            [ "${1:-}" != final ] || kind=failed
            case "$FAILING" in *" $i "*) kind=failed ;; esac
            if [ "$kind" = failed ]; then f="$f${f:+,}$q"; else r="$r${r:+,}$q"; fi
        else
            n="$n${n:+,}$q"
        fi
        i=$((i + 1))
    done
    if [ -n "$CHECK_NOW" ]; then
        for q in "${CHECKS[@]}"; do
            if [ "$past" = 1 ]; then
                n="$n${n:+,}\"$q\""
                continue
            fi
            kind=passed
            [ "$q" != "$CHECK_NOW" ] || { past=1; kind=running; }
            case "$CHECK_FAILED" in *"|$q|"*) kind=failed ;; esac
            case "$kind" in
                passed) p="$p${p:+,}\"$q\"" ;;
                running) r="$r${r:+,}\"$q\"" ;;
                *) f="$f${f:+,}\"$q\"" ;;
            esac
        done
    fi
    if printf '{"passed":[%s],"failed":[%s],"self_skipped":[%s],"running":[%s],"not_started":[%s]}\n' \
            "$p" "$f" "$s" "$r" "$n" > "$tmp" 2>/dev/null; then
        mv -f "$tmp" "$SUMMARY" 2>/dev/null || rm -f "$tmp"
    else
        rm -f "$tmp" 2>/dev/null
    fi
    return 0
}
# summary_tick: write the summary when a suite launched or ended since the
# last write, so the polling loops don't rewrite an unchanged one.
summary_tick() {
    [ -n "$SUMMARY" ] || return 0
    local i=0 ended=0
    while [ "$i" -lt "${#suites[@]}" ]; do
        [ -f "$RUNS/$i.rc" ] && ended=$((ended + 1))
        i=$((i + 1))
    done
    [ "$LAUNCHED:$ended" != "$SUMMARY_SEEN" ] || return 0
    SUMMARY_SEEN="$LAUNCHED:$ended"
    write_summary
}
# on_stop: the summary first, since it needs no other program, then what had
# failed. A suite that starts through a runner (run-suites.sh, run-tests.sh)
# has its output in the runner's own temporary file until it ends, and the
# runner prints its failures only when a TERM reaches it. The verification
# gate's TERM goes to the whole process group, so the runner has it by now:
# give it a moment and read again before stop_suites sends another. All of it
# fits in the second before that gate's KILL.
#
# It runs once, in the main shell. bash 3.2 copies a signal that is pending as
# it forks into the child, and a command substitution keeps this trap, so the
# child would run all of this too: its TERM makes the suites print a last line,
# which the main shell then reads as a failure from before the stop. There the
# trap's own exit is all that's left to do. BASH_SUBSHELL tells the two apart
# (3.2 has no BASHPID). Further signals are ignored, and so they are by every
# program started here that sets no handler of its own: a second one to the
# whole process group would otherwise end the ps or awk that lists what to stop,
# and the suites would run on. procps's ps does handle TERM, so a second TERM
# can still end it; that list is then empty, and stop_suites reads it again. The
# price is a ps that hangs: a second ^C doesn't end it, nor does a TERM unless
# that ps handles TERM itself, so only a signal not ignored here, such as KILL,
# is sure to end the script then.
on_stop() {
    [ "$BASH_SUBSHELL" = 0 ] || return 0
    trap '' TERM INT
    write_summary
    report_ended stopped
    report_stopped
    report_failing
    report_stopped_check
    [ "$LAUNCHED" -eq 0 ] || sleep 0.4
    report_failing late
    stop_suites
}
trap 'on_stop; exit 143' TERM
trap 'on_stop; exit 130' INT

FAILURES=""
fail() {
    FAILURES="$FAILURES
  $1"
    [ -z "$CHECK_NOW" ] || CHECK_FAILED="$CHECK_FAILED$CHECK_NOW|"
    echo "FAIL: $1"
}

# Show the tail of a failed command's output, so the failure reads on its own.
show_log() {
    sed -e 's/^/    /' "${1:-$LOG}" | tail -n 60
}

# fail_on_gh_calls <guard directory> <step>: fail the step when the gh guard
# recorded a call, listing the calls.
fail_on_gh_calls() {
    [ -s "$1/calls" ] || return 0
    suite_run_gh_calls "$1" | sed 's/^/    /'
    fail "$2 reached the real gh (calls above); give it a stand-in (the gh guard, scripts/lib/suite-run.sh)"
}

# load1: the host's 1-minute load average (Linux /proc/loadavg, or macOS
# sysctl's "{ 1.23 4.56 7.89 }"), or "unknown".
load1() {
    local l=""
    if [ -r /proc/loadavg ]; then
        read -r l _ < /proc/loadavg
    else
        l=$(sysctl -n vm.loadavg 2>/dev/null)
        l=${l#\{ }
        l=${l%% *}
    fi
    printf '%s\n' "${l:-unknown}"
}

# show_suite_failure <log> <load-file>: every FAIL line of a failed suite
# with the indented detail lines under it, wherever they fall in the log, then
# the 1-minute load when the suite ended and the log's tail. The tail alone
# lost the failing case's name when a long suite failed early (shirabe#867),
# and a load failure couldn't be filed without running the suite again.
show_suite_failure() {
    local lines
    lines=$(awk '/^[[:space:]]*(.\[[0-9;]*m)?(FAIL|not ok)([^A-Za-z]|$)/ { print "      " $0; d = 1; next }
                 d && /^[ \t]/ && !/^[[:space:]]*(.\[[0-9;]*m)?(ok|PASS)([^A-Za-z]|$)/ { print "      " $0; next }
                 { d = 0 }' "$1")
    if [ -n "$lines" ]; then
        echo "    every FAIL line:"
        printf '%s\n' "$lines"
    fi
    echo "    load when it ended: $(cat "$2" 2>/dev/null || echo unknown)"
    echo "    the log's last 60 lines:"
    show_log "$1"
}

echo "check-skill: $SKILL, load $(load1) at start"

suites=()
for t in "$SKILL_DIR"/scripts/*_test.sh; do
    [ -f "$t" ] && suites+=("$t")
done
MAP="$SKILL_DIR/check-skill.tsv"

# map_rows <kind>: the fields after <kind> on each of check-skill.tsv's rows of
# that kind, tab-separated.
map_rows() {
    [ -f "$MAP" ] || return 0
    awk -F'\t' -v k="$1" '$1 == k { sub(/^[^\t]*\t/, ""); print }' "$MAP"
}

# opted_in: 0 when check-skill.tsv has a row of a kind that says what a suite
# reads, a malformed one included, so walk_problem gets to see it.
opted_in() {
    [ -f "$MAP" ] || return 1
    awk -F'\t' '$1 == "shared" || $1 == "all" || $1 == "walk" { f = 1 } END { exit !f }' "$MAP"
}

# changed_paths: the paths this branch changes, one per line (see "Selecting
# suites"). Returns 1 when there is no merge-base to diff against.
changed_paths() {
    if [ -n "${CHECK_SKILL_CHANGED+set}" ]; then
        printf '%s\n' "$CHECK_SKILL_CHANGED" | sed '/^$/d'
        return 0
    fi
    local base mb
    if [ -n "$VERIFY_BASE" ]; then
        { git diff --name-only --no-renames "$VERIFY_BASE" -- && git ls-files --others --exclude-standard; } \
            | sort -u
        return 0
    fi
    base=$(git symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null)
    if [ -z "$base" ]; then
        if git rev-parse --verify -q "origin/main^{commit}" >/dev/null 2>&1; then
            base=origin/main
        else
            base=main
        fi
    fi
    mb=$(git merge-base HEAD "$base" 2>/dev/null) || return 1
    { git diff --name-only --no-renames "$mb" -- && git ls-files --others --exclude-standard; } \
        | sort -u
}

# in_list <word> <list>: whether <list> (one word per line) holds <word>.
# grep reads the list from a here-document, not a pipe, so a match that ends
# grep early can't fail the writer under pipefail.
in_list() {
    grep -qxF -- "$1" <<EOF
$2
EOF
}

# sourced_by_several: each file name that two or more of the skill's shell
# files source (`. path` or `source path`), with the count, tab-separated.
sourced_by_several() {
    grep -rE --include='*.sh' '^[[:space:]]*(\.|source)[[:space:]]' "$SKILL_DIR" 2>/dev/null | awk '
        {
            i = index($0, ":"); f = substr($0, 1, i - 1); l = substr($0, i + 1)
            while (match(l, /[A-Za-z0-9_.-]+\.(sh|jq)/)) {
                n = substr(l, RSTART, RLENGTH)
                if (!((f, n) in seen)) { seen[f, n] = 1; c[n]++ }
                l = substr(l, RSTART + RLENGTH)
            }
        }
        END { for (n in c) if (c[n] >= 2) printf "%s\t%d\n", n, c[n] }'
}

# callers_of <name> <shared>: <name>, then each of the skill's scripts/*.sh and
# *.jq files that names it, suites and the <shared> files (one per line)
# excepted. One file name per line. One level only: the scripts name each
# other so widely that following callers further reaches most of the skill
# (45 of coordinate's 77 suites from almost any script), which selects nothing
# worth having; CI runs every suite. This is for a plain script only: a shared
# file's callers are followed to the end of every chain (reach_suites).
callers_of() {
    local f
    echo "$1"
    for f in $(grep -lF -- "$1" "$SKILL_DIR"/scripts/*.sh "$SKILL_DIR"/scripts/*.jq 2>/dev/null); do
        f=$(basename "$f")
        case "$f" in *_test.sh|"$1") continue ;; esac
        in_list "$f" "$2" || echo "$f"
    done
}

# A path under a skill's evals/: skills/<name>/evals/...
EVALS_PATH_RE='^skills/[^/]*/evals/'

# evals_readers: the suites that can read a skill's evals/ (shirabe#851), one
# per line. That's those that name evals, directly or through a helper (any
# file under the skill's scripts/ that isn't a suite) that names evals or names
# such a helper, two levels in all; and those that walk the tree (find, ls -R,
# cp -r, grep -r or --recursive, git grep, git ls-files, rg), which read
# whatever it holds. Unlike the rules for scripts, this one can't fall back to
# every suite when it misses: a suite that reaches evals/ some other way (a
# third-level helper, a path built at run time) is left out. Matching errs
# toward selecting more.
evals_readers() {
    local walk h1 h2 pats
    walk='evals|(^|[^A-Za-z0-9_-])(find|rg|git grep)[[:space:]]|(^|[^A-Za-z0-9_-])grep([[:space:]]+-[A-Za-z]+)*[[:space:]]+-[A-Za-z]*[rR][A-Za-z]*([[:space:]]|$)|grep[[:space:]].*--recursive|ls-files|(^|[^A-Za-z0-9_-])ls[[:space:]]+-[A-Za-z]*R|(^|[^A-Za-z0-9_-])cp[[:space:]]+-[A-Za-z]*[rRa]'
    h1=$(find "$SKILL_DIR/scripts" -type f ! -name '*_test.sh' -exec grep -lF evals {} + 2>/dev/null \
        | sed 's|.*/||' | sort -u)
    h2=""
    [ -z "$h1" ] || h2=$(find "$SKILL_DIR/scripts" -type f ! -name '*_test.sh' \
        -exec grep -lF -f <(printf '%s\n' "$h1") {} + 2>/dev/null | sed 's|.*/||' | sort -u)
    pats=$(printf '%s\n%s\n' "$h1" "$h2" | sed '/^$/d')
    {
        grep -lE "$walk" "${suites[@]}"
        [ -z "$pats" ] || grep -lF -f - "${suites[@]}" <<<"$pats"
    } | sort -u
}

# naming_suites <path>: adds to SELECTED the suites that name <path>'s file
# name, which every suite naming its repository-relative path does too. When
# none names it, it selects none and says so; suites that walk the tree are not
# added, since CI runs every suite.
naming_suites() {
    local hits
    hits=$(grep -lF -- "${1##*/}" "${suites[@]}")
    if [ -n "$hits" ]; then
        SELECTED="$SELECTED
$hits"
    else
        echo "check-skill: --changed: no suite names $1, so it selects none (CI runs every suite)"
    fi
}

# is_template <path>: whether <path> is one of the skill's koto templates,
# koto-templates/<name>.md and not a .mermaid.md diagram.
is_template() {
    case "$1" in
        "$SKILL_DIR"/koto-templates/*.mermaid.md) return 1 ;;
        "$SKILL_DIR"/koto-templates/*/*) return 1 ;;
        "$SKILL_DIR"/koto-templates/*.md) return 0 ;;
    esac
    return 1
}

# template_heads: the front matter of each of the skill's koto templates, where
# the gates and default actions name the scripts koto itself runs. The body's
# directives only tell the agent what to run, which an engine suite doesn't.
template_heads() {
    local t
    for t in "$SKILL_DIR"/koto-templates/*.md; do
        [ -f "$t" ] && is_template "$t" || continue
        awk 'NR == 1 && /^---[[:space:]]*$/ { on = 1; next }
             on && /^---[[:space:]]*$/ { exit }
             on' "$t"
    done
}

# CODE_NAMES: an awk program that, given CODE_NAMES_WANT=<strings, one per
# line> in its environment (macOS awk refuses a newline in -v), prints each
# input file with a line naming one of the strings, a comment line (first
# non-blank character #) not counting. Standard input prints as "-".
CODE_NAMES='BEGIN { n = split(ENVIRON["CODE_NAMES_WANT"], want, "\n") }
FNR == 1 { done = 0 }
done || /^[[:space:]]*#/ { next }
{ for (i = 1; i <= n; i++) if (want[i] != "" && index($0, want[i])) { print (FILENAME == "" ? "-" : FILENAME); done = 1; next } }'

# name_forms <file>: the strings that name <file> in code, one per line: its
# file name, and for a jq module also its quoted stem, which is how jq's
# `include` and `import` name it.
name_forms() {
    local n=${1##*/}
    echo "$n"
    case "$n" in *.jq) printf '"%s"\n' "${n%.jq}" ;; esac
}

# caller_closure <path> <names>: <path>'s callers, followed to a fixpoint.
# <names> are the strings that name <path>, one per line. Sets CLOSURE (<path>
# then each caller, newline-separated) and CLOSURE_NAMES (<names> plus each
# caller's name forms). A caller is one of the skill's scripts, or a file under
# a subdirectory of scripts/, whose code names <path> or a caller already
# found, a comment line not counting. Each round looks for the files naming
# what the last round found and stops when a round finds nothing new; a file
# already found isn't followed again, which ends a cycle.
CLOSURE=""
CLOSURE_NAMES=""
caller_closure() {
    local want found c
    CLOSURE=$1
    CLOSURE_NAMES=$2
    want=$2
    while [ -n "$want" ]; do
        found=$({
            find "$SKILL_DIR/scripts" -mindepth 1 -maxdepth 1 -type f ! -name '*_test.sh' \
                -exec env CODE_NAMES_WANT="$want" awk "$CODE_NAMES" {} + 2>/dev/null
            find "$SKILL_DIR/scripts" -mindepth 2 -type f \
                -exec env CODE_NAMES_WANT="$want" awk "$CODE_NAMES" {} + 2>/dev/null
        } | sort -u)
        want=""
        for c in $found; do
            in_list "$c" "$CLOSURE" && continue
            CLOSURE="$CLOSURE
$c"
            want="$want
$(name_forms "$c")"
        done
        want=$(printf '%s\n' "$want" | sed '/^$/d')
        [ -z "$want" ] || CLOSURE_NAMES="$CLOSURE_NAMES
$want"
    done
}

# all_row_reason <path> <closure>: prints why every suite runs when <path> or
# a file in its caller closure (one per line) is on an `all` row of
# check-skill.tsv, a script that runs every suite; prints nothing otherwise.
all_row_reason() {
    local c every
    every=$(map_rows all | cut -f1)
    [ -n "$every" ] || return 0
    for c in $2; do
        in_list "${c##*/}" "$every" || continue
        if [ "$c" = "$1" ]; then
            echo "$1 runs every suite (an all row of check-skill.tsv)"
        else
            echo "$1 is reached through ${c##*/}, which runs every suite (an all row of check-skill.tsv)"
        fi
        return 0
    done
}

# reach_suites <path>: the suites a change to <path> can reach
# (shirabe#1934), for a script that several of the skill's files source and
# for the skill's own Markdown and data files (SKILL.md, references/, koto
# templates), which all used to select every suite, and for a script on a
# shared row of check-skill.tsv. Sets REACH (suite paths, newline-separated)
# or REACH_ALL (why every suite runs).
#   - Names: <path>'s name forms. A file under references/ also counts as
#     named by `references`, since suites and scripts build those paths at run
#     time and glob the directory, and by `SKILL.md` when SKILL.md names it,
#     since a script can follow SKILL.md's table of reference files.
#   - Callers, followed to a fixpoint: each of the skill's scripts, and each
#     file under a subdirectory of scripts/ (test libraries, testdata), whose
#     code names <path> or a caller already found, a comment line not
#     counting, since a comment runs and reads nothing. A suite that reaches
#     <path> only through a chain of scripts reaches it all the same, so the
#     chain is followed to its end; a file already found isn't followed again,
#     which ends a cycle.
#   - <path> or any caller on an `all` row of check-skill.tsv (a script that
#     runs every suite, such as a test runner): every suite.
#   - The suites that name <path> or a caller (anywhere in the file, comments
#     included, the way a suite declares a script it reaches only through a
#     variable), and the own <stem>_test.sh of <path> and of each caller.
#   - Every engine suite (*_engine_test.sh) when <path> is a koto template, or
#     when a template's front matter names <path> or a caller: koto runs
#     those scripts in any engine run that reaches the state.
#   - Nothing selected: every suite, since nothing says where it reaches.
REACH=""
REACH_ALL=""
reach_suites() {
    local p=$1 names closure c s engine=""
    REACH="" REACH_ALL=""
    names=$(name_forms "$p")
    case "$p" in
        "$SKILL_DIR"/references/*)
            names="$names
references"
            if [ -f "$SKILL_DIR/SKILL.md" ] && grep -qF -- "${p##*/}" "$SKILL_DIR/SKILL.md"; then
                names="$names
SKILL.md"
            fi ;;
    esac
    caller_closure "$p" "$names"
    closure=$CLOSURE names=$CLOSURE_NAMES
    REACH_ALL=$(all_row_reason "$p" "$closure")
    [ -z "$REACH_ALL" ] || return 0
    REACH=$(grep -lF -- "$names" "${suites[@]}")
    for c in $closure; do
        case "$c" in
            "$SKILL_DIR"/scripts/*) ;;
            *) continue ;;
        esac
        c=${c##*/}
        s="$SKILL_DIR/scripts/${c%.*}_test.sh"
        [ -f "$s" ] && REACH="$REACH
$s"
    done
    if is_template "$p" || [ -n "$(template_heads | CODE_NAMES_WANT="$names" awk "$CODE_NAMES")" ]; then
        engine=1
        for s in "${suites[@]}"; do
            case "$s" in
                *_engine_test.sh) REACH="$REACH
$s" ;;
            esac
        done
    fi
    REACH=$(printf '%s\n' "$REACH" | sed '/^$/d')
    if [ -z "$REACH" ]; then
        REACH_ALL="no suite names $p${engine:+ and the skill has no engine suite}"
    fi
}

# walk_problem: prints why check-skill.tsv's walk rows can't be used, a row
# without a suite and a glob, with more than one skip glob, or naming a file
# that isn't one of the skill's suites; prints nothing when they can. A walk
# row that can't be used would drop the suite it declares, so the caller runs
# every suite instead.
walk_problem() {
    local line suite all
    line=$(awk -F'\t' '$1 == "walk" && (NF < 3 || NF > 4 || $2 == "" || $3 == "") { print NR; exit }' "$MAP")
    if [ -n "$line" ]; then
        echo "line $line of check-skill.tsv is a malformed walk row"
        return 0
    fi
    all=$(printf '%s\n' "${suites[@]}")
    for suite in $(map_rows walk | cut -f1); do
        if ! in_list "$SKILL_DIR/scripts/$suite" "$all"; then
            echo "a walk row of check-skill.tsv names $suite, which is not one of $SKILL_DIR's suites"
            return 0
        fi
    done
}

# walkers <path>: the suites a `walk` row of check-skill.tsv declares as reading
# <path>, one per line: <path> is under the skill's directory, and the rest of
# it matches the row's glob and not its skip glob. Reads WALK_ROWS.
WALK_ROWS=""
walkers() {
    local rel=${1#"$SKILL_DIR"/} suite glob skip
    [ "$rel" != "$1" ] || return 0
    while IFS='	' read -r suite glob skip; do
        [ -n "$suite" ] && [ -n "$glob" ] || continue
        # Unquoted, so each is a pattern; a case pattern's * matches / too.
        # shellcheck disable=SC2254
        case "$rel" in $glob) ;; *) continue ;; esac
        if [ -n "$skip" ]; then
            # shellcheck disable=SC2254
            case "$rel" in $skip) continue ;; esac
        fi
        echo "$SKILL_DIR/scripts/$suite"
    done <<EOF
$WALK_ROWS
EOF
}

# select_suites: sets SELECTED (suite paths, newline-separated, possibly with
# repeats) or ALL_REASON, which means every suite runs.
SELECTED=""
ALL_REASON=""
READERS=""
READERS_DONE=""
select_suites() {
    local paths p name rows every sourced shared names hits units engines s
    if ! opted_in; then
        # Nobody has classified the suites, so a narrower selection could miss
        # one. A change only to evals/ still selects, since that rule needs no
        # row.
        if [ ${#suites[@]} -gt 0 ] && paths=$(changed_paths) && [ -n "$paths" ] \
            && ! grep -qv "$EVALS_PATH_RE" <<<"$paths"; then
            SELECTED=$(evals_readers)
            return
        fi
        ALL_REASON="$SKILL_DIR has no check-skill.tsv"
        [ ! -f "$MAP" ] || ALL_REASON="$MAP has no shared, all or walk row"
        return
    fi
    if [ ${#suites[@]} -eq 0 ]; then
        ALL_REASON="$SKILL_DIR has no suites"
        return
    fi
    if ! paths=$(changed_paths); then
        ALL_REASON="no merge-base with the default branch"
        return
    fi
    if [ -z "$paths" ]; then
        ALL_REASON="no changed path"
        return
    fi
    ALL_REASON=$(walk_problem)
    [ -z "$ALL_REASON" ] || return
    WALK_ROWS=$(map_rows walk)
    # A script on an `all` row is shared too: reach_suites sees the row and
    # runs every suite for it and for whatever it runs.
    rows=$(map_rows shared | cut -f1; map_rows all | cut -f1)
    every=$(map_rows all | cut -f1)
    sourced=$(sourced_by_several)
    shared=$(printf '%s\n%s\n' "$rows" "$sourced" | cut -f1 | sed '/^$/d')
    while IFS= read -r p; do
        # The suites that walk the tree to <path> (walk rows), whatever kind
        # of path it is; the rules below add the suites that name it.
        SELECTED="$SELECTED
$(walkers "$p")"
        case "$p" in
            "$SKILL_DIR"/scripts/*/*)
                ALL_REASON="$p is shared test code"; return ;;
            "$SKILL_DIR"/scripts/*_test.sh)
                if [ ! -f "$p" ]; then
                    ALL_REASON="$p is deleted"; return
                fi
                SELECTED="$SELECTED
$p" ;;
            skills/*/evals/*)
                # A case `*` crosses `/`, so skills/x/scripts/evals/y lands
                # here too; it isn't an evals path and runs every suite.
                if ! grep -q "$EVALS_PATH_RE" <<<"$p"; then
                    ALL_REASON="$p is not one of $SKILL_DIR's scripts"; return
                fi
                [ -n "$READERS_DONE" ] || { READERS=$(evals_readers); READERS_DONE=1; }
                SELECTED="$SELECTED
$READERS" ;;
            "$SKILL_DIR"/scripts/*|"$SKILL_DIR"/koto-templates/*.compat.json)
                # A compat file is read by the skill's scripts, so it selects
                # as a change to one of them would.
                name=${p##*/}
                if [ ! -f "$p" ]; then
                    ALL_REASON="$p is deleted"; return
                fi
                if in_list "$name" "$shared"; then
                    # On a shared row or sourced by several: everything it
                    # and its callers reach, engine suites included.
                    reach_suites "$p"
                    if [ -n "$REACH_ALL" ]; then
                        ALL_REASON=$REACH_ALL; return
                    fi
                    SELECTED="$SELECTED
$REACH"
                    continue
                fi
                # A script that one on an `all` row runs, directly or through
                # other scripts: every suite. Only that test follows callers
                # all the way up; the selection below stays one level.
                if [ -n "$every" ]; then
                    caller_closure "$p" "$(name_forms "$p")"
                    ALL_REASON=$(all_row_reason "$p" "$CLOSURE")
                    [ -z "$ALL_REASON" ] || return
                fi
                names=$(callers_of "$name" "$shared")
                hits=$(grep -lF -f - "${suites[@]}" <<<"$names")
                # The script's own suite counts whether or not it names it.
                s="$SKILL_DIR/scripts/${name%.*}_test.sh"
                [ -f "$s" ] && hits="$hits
$s"
                units=$(printf '%s\n' "$hits" | grep -v '_engine_test\.sh$')
                engines=$(printf '%s\n' "$hits" | grep '_engine_test\.sh$')
                if [ -n "$units" ]; then
                    SELECTED="$SELECTED
$units"
                elif [ -n "$engines" ]; then
                    SELECTED="$SELECTED
$engines"
                else
                    ALL_REASON="no suite names $p"; return
                fi ;;
            "$SKILL_DIR"/SKILL.md|"$SKILL_DIR"/references/*|"$SKILL_DIR"/koto-templates/*.md)
                # The skill's own documents and the template: the suites
                # they can reach (reach_suites).
                if [ ! -f "$p" ]; then
                    ALL_REASON="$p is deleted"; return
                fi
                reach_suites "$p"
                if [ -n "$REACH_ALL" ]; then
                    ALL_REASON=$REACH_ALL; return
                fi
                SELECTED="$SELECTED
$REACH" ;;
            docs/*.md|.github/workflows/*)
                naming_suites "$p" ;;
            *.md)
                # Only a document at the repository root; other Markdown
                # (SKILL.md, references/) runs every suite.
                case "$p" in
                    */*) ALL_REASON="$p is not one of $SKILL_DIR's scripts"; return ;;
                esac
                naming_suites "$p" ;;
            *)
                ALL_REASON="$p is not one of $SKILL_DIR's scripts"; return ;;
        esac
    done <<EOF
$paths
EOF
}

# The launch order: suite indexes, the costliest first by check-skill.tsv's
# cost rows; suites with no cost row follow in the glob's order.
ORDER=()
order_suites() {
    local i=0 c costs keyed="" sorted
    costs=$(map_rows cost)
    while [ "$i" -lt "${#suites[@]}" ]; do
        c=$(printf '%s\n' "$costs" | awk -F'\t' -v s="$(basename "${suites[$i]}")" '$1 == s { print $2; exit }')
        case "$c" in ''|*[!0-9]*) c=-1 ;; esac
        keyed="$keyed$c $i
"
        i=$((i + 1))
    done
    sorted=$(printf '%s' "$keyed" | sort -k1,1nr -k2,2n | cut -d' ' -f2)
    for i in $sorted; do
        ORDER+=("$i")
    done
}

# row_suites <kind>: put the suites on the skill's rows of that kind in
# ROW_SUITES, one per line. A row naming no suite of the skill stops the run
# (exit 2).
ROW_SUITES=""
row_suites() {
    local t t_ok
    # An empty name becomes a space, so the row is refused and not passed over.
    ROW_SUITES=$(map_rows "$1" | awk -F'\t' '{ print ($1 == "" ? " " : $1) }')
    while IFS= read -r t; do
        [ -n "$t" ] || continue
        case "$t" in
            */*|.*|*[!A-Za-z0-9._-]*) t_ok=0 ;;
            *_test.sh) t_ok=1 ;;
            *) t_ok=0 ;;
        esac
        if [ "$t_ok" = 0 ] || [ ! -f "$SKILL_DIR/scripts/$t" ]; then
            echo "check-skill: an $1 row of check-skill.tsv names [$(printf '%s' "$t" | tr -cd 'A-Za-z0-9._/ -')], which is not one of $SKILL_DIR's suites" >&2
            exit 2
        fi
    done <<EOF
$ROW_SUITES
EOF
}
# The suites that run beside no other. Read before a part, a slice or --changed
# leaves any suite out, so a wrong row is refused in every run.
row_suites alone
alone_names=$ROW_SUITES
read_own_slice() {
    row_suites own-slice
    own_names=$ROW_SUITES
}
# split_own: sort the suites that would launch into own (those in own_names)
# and rest, each in the order they came in.
split_own() {
    local t
    own=()
    rest=()
    for t in "${suites[@]}"; do
        if [ -n "$own_names" ] && in_list "$(basename "$t")" "$own_names"; then
            own+=("$t")
        else
            rest+=("$t")
        fi
    done
}

# --local-part (see the header): the part's suites, taken from the skill's
# whole list before --changed selects any, so which part a suite is in never
# depends on what changed. The own-slice suites are set aside before the
# halving: SUITE_SLICE=2/2 would give them the whole second half. PART_SAYS is
# what the run's last line adds.
PART_SAYS=""
PART_SUITES=""
if [ -n "$LOCAL_PART" ]; then
    case "$(map_rows local-parts)" in
        "")
            if [ "$LOCAL_PART" = 2 ]; then
                echo "check-skill: $SKILL's check isn't split ($MAP has no local-parts row): part 1 is the whole check, and there is no part 2" >&2
                exit 2
            fi
            PART_SAYS=" (the whole check: $SKILL's isn't split into parts)"
            LOCAL_PART=""
            ;;
        2) ;;
        *)
            echo "check-skill: $MAP: a skill has at most one local-parts row, and it says 2" >&2
            exit 2
            ;;
    esac
fi
if [ -n "$LOCAL_PART" ]; then
    read_own_slice
    if [ "${#suites[@]}" -gt 0 ]; then
        split_own
        if [ "${#rest[@]}" -gt 0 ] && ! PART_SUITES=$(printf '%s\n' "${rest[@]}" \
            | SUITE_SLICE="$LOCAL_PART/2" SUITE_SLICE_COSTS="$MAP" \
                bash "$SCRIPT_DIR/lib/suite-slice.sh" "check-skill.sh $SKILL"); then
            echo "check-skill: cannot take part $LOCAL_PART of $SKILL's suites" >&2
            exit 2
        fi
        [ "$LOCAL_PART" = 1 ] || [ "${#own[@]}" -eq 0 ] || PART_SUITES="$PART_SUITES
$(printf '%s\n' "${own[@]}")"
    fi
fi

if [ "$CHANGED" = 1 ]; then
    # SHIRABE_VERIFY_BASE counts only when it names a commit here, by its hex
    # id, so nothing it holds can reach git as an option.
    # A part of a split skill doesn't use it: the gate can give it to one part
    # and not the other, and the two have to choose from the same changes.
    if [ -n "$VERIFY_BASE" ] && [ -z "${CHECK_SKILL_CHANGED+set}" ]; then
        if [ -n "$LOCAL_PART" ]; then
            echo "check-skill: SHIRABE_VERIFY_BASE $(tr -cd '0-9a-f' <<<"$VERIFY_BASE") is not used: $SKILL's check runs in parts, and both diff against the merge-base"
            VERIFY_BASE=""
        elif grep -Eq '^[0-9a-f]{7,64}$' <<<"$VERIFY_BASE" \
            && git rev-parse --verify -q "${VERIFY_BASE}^{commit}" >/dev/null; then
            echo "check-skill: --changed diffs against SHIRABE_VERIFY_BASE $VERIFY_BASE, not the merge-base"
        else
            echo "check-skill: SHIRABE_VERIFY_BASE [$VERIFY_BASE] is not a commit here; --changed diffs against the merge-base"
            VERIFY_BASE=""
        fi
    else
        VERIFY_BASE=""
    fi
    select_suites
    if [ -z "$ALL_REASON" ]; then
        kept=()
        for t in "${suites[@]}"; do
            in_list "$t" "$SELECTED" && kept+=("$t")
        done
        echo "check-skill: --changed selects ${#kept[@]} of ${#suites[@]} suites"
        suites=("${kept[@]+"${kept[@]}"}")
    else
        echo "check-skill: --changed runs every suite: $ALL_REASON"
    fi
fi
# The part keeps those of its suites that are selected.
if [ -n "$LOCAL_PART" ]; then
    total=${#suites[@]}
    kept=()
    for t in "${suites[@]+"${suites[@]}"}"; do
        in_list "$t" "$PART_SUITES" && kept+=("$t")
    done
    suites=("${kept[@]+"${kept[@]}"}")
    echo "check-skill: ${#suites[@]} of $total suites (local part $LOCAL_PART of 2)"
    PART_SAYS=", part $LOCAL_PART of 2 only. Not run: $((total - ${#suites[@]})) other selected suites"
    if [ "$LOCAL_PART" = 1 ]; then
        PART=suites
        PART_SAYS="$PART_SAYS, the script cases and every other check; --local-part 2 runs them"
    else
        PART_SAYS="$PART_SAYS; --local-part 1 runs them"
    fi
fi
# The `checks` part launches no suite; the summary and --list say so too.
run_part suites || suites=()
# A slice keeps its share of what would otherwise launch, in the same order.
# The selector is this script's own copy, like the shape helper. An empty list
# is left alone: the selector refuses one, and a skill with no suites has
# nothing to slice.
#
# A suite on an own-slice row of check-skill.tsv takes the last slice to
# itself when it would launch: slice n of n runs the own-slice suites only, and
# slice i < n is slice i of n-1 of the rest. A malformed SUITE_SLICE skips this
# and reaches the selector, which refuses it.
if [ -n "$SLICE" ] && [ "${#suites[@]}" -gt 0 ]; then
    [ -n "$SLICE_COSTS" ] || { [ -f "$MAP" ] && SLICE_COSTS=$MAP; }
    read_own_slice
    split_own
    # The bounds mirror suite-slice.sh's (1 <= i <= n <= 16): a SUITE_SLICE
    # outside them goes to the selector below, which refuses it. Change both
    # together, or an own-slice suite above the bound shares a slice again.
    slice_ok=0
    case "$SLICE" in
        [1-9]/[2-9]|[1-9]/1[0-6]|1[0-6]/1[0-6]) slice_ok=1 ;;
    esac
    slice_i=${SLICE%/*}
    slice_n=${SLICE#*/}
    if [ "${#own[@]}" -gt 0 ] && [ "$slice_ok" = 1 ] && [ "$slice_i" -le "$slice_n" ]; then
        if [ "$slice_i" = "$slice_n" ]; then
            sliced=$(printf '%s\n' "${own[@]}")
        elif [ "${#rest[@]}" -eq 0 ]; then
            sliced=""
        elif ! sliced=$(printf '%s\n' "${rest[@]}" \
            | SUITE_SLICE="$slice_i/$((slice_n - 1))" SUITE_SLICE_COSTS="$SLICE_COSTS" \
                bash "$SCRIPT_DIR/lib/suite-slice.sh" "check-skill.sh $SKILL"); then
            echo "check-skill: cannot take slice $SLICE of $SKILL's suites" >&2
            exit 2
        fi
    elif ! sliced=$(printf '%s\n' "${suites[@]}" \
        | SUITE_SLICE="$SLICE" SUITE_SLICE_COSTS="$SLICE_COSTS" \
            bash "$SCRIPT_DIR/lib/suite-slice.sh" "check-skill.sh $SKILL"); then
        echo "check-skill: cannot take slice $SLICE of $SKILL's suites" >&2
        exit 2
    fi
    total=${#suites[@]}
    suites=()
    while IFS= read -r t; do
        [ -n "$t" ] && suites+=("$t")
    done <<EOF
$sliced
EOF
    echo "check-skill: ${#suites[@]} of $total suites (slice $SLICE)"
fi
order_suites

if [ "$LIST" = 1 ]; then
    for i in "${ORDER[@]+"${ORDER[@]}"}"; do
        echo "${suites[$i]}"
    done
    # The script cases step 6 would run, listed by the runner, which runs none.
    run_part checks || exit 0
    if [ ! -f "$CASE_RUNNER" ]; then
        echo "check-skill: script cases: no runner at $CASE_RUNNER" >&2
        exit 2
    fi
    if ! python3 "$CASE_RUNNER" --for "$SKILL" --list >"$LOG" 2>&1; then
        show_log >&2
        echo "check-skill: script cases: the runner could not list them" >&2
        exit 2
    fi
    sed -e '/^$/d' -e 's/^/script case: /' "$LOG"
    exit 0
fi

# The selection is known: every suite starts as not started in the summary.
QSUITES=()
for t in "${suites[@]+"${suites[@]}"}"; do
    q=${t//\\/\\\\}
    q=${q//\"/\\\"}
    QSUITES+=("\"$q\"")
done
SUMMARY_READY=1
write_summary

echo "check-skill: $SKILL_DIR"
echo "check-skill: suites at once: up to $JOBS, script cases at once: up to $CASE_JOBS ($JOBS_FROM)"

# The runner the skill's suites start through, from the skill's row of
# scripts/ci/skill-paths.tsv (see "The suite runner" in the header): empty
# for `-`, for a skill with no row and for a tree with no table. A runner
# that is not a script of this tree is refused before any suite starts, since
# every suite would fail on it.
SUITE_RUNNER=()
read_suite_runner() {
    local table="scripts/ci/skill-paths.tsv" field word
    [ -f "$table" ] || return 0
    field=$(awk -F'\t' -v s="$SKILL" '!/^#/ && $1 == s { print $2; exit }' "$table")
    case "$field" in
        ''|-) return 0 ;;
        *[!A-Za-z0-9._/\ -]*)
            echo "check-skill: $table: the runner of $SKILL holds a character outside letters, digits, spaces and . _ / -" >&2
            exit 2
            ;;
    esac
    for word in $field; do
        SUITE_RUNNER+=("$word")
    done
    case "${SUITE_RUNNER[0]}" in
        /*|-*|*..*)
            echo "check-skill: $table: the runner of $SKILL must be a script path from the repository root" >&2
            exit 2
            ;;
    esac
    if [ ! -f "${SUITE_RUNNER[0]}" ]; then
        echo "check-skill: $table: the runner of $SKILL, ${SUITE_RUNNER[0]}, is not a file" >&2
        exit 2
    fi
    echo "check-skill: each suite starts through bash $field"
}
if run_part suites && [ "${#suites[@]}" -gt 0 ]; then
    read_suite_runner
fi

# The shirabe that validates (shirabe#860): the branch's own in a tree that is
# shirabe's source, so a format newer than the installed release (a PLAN
# schema, say) is judged by the code that ships with it, and code that doesn't
# compile isn't judged by the last release. In order:
#   1. SHIRABE_BIN, when set to an executable;
#   2. in a tree that is shirabe's source, the shirabe it builds, found where
#      cargo put it (scripts/lib/tree-shirabe.sh). When it can't be had, the run
#      stops (shirabe#3058);
#   3. in any other tree, the installed shirabe on PATH.
# The run says which it used. A binary from 1 or 2 is also exported as
# SHIRABE_BIN, which the suites and the script cases that run shirabe read.
# Returns 1 when the tree isn't shirabe's source.
resolve_shirabe() {
    if [ -n "${SHIRABE_BIN:-}" ] && [ -x "$SHIRABE_BIN" ]; then
        VALIDATOR=$SHIRABE_BIN VALIDATOR_FROM="SHIRABE_BIN"
        return 0
    fi
    [ -f crates/shirabe/Cargo.toml ] || return 1
    ! command -v cargo >/dev/null \
        || echo "check-skill: building shirabe from the tree, unless its build is current (cargo build --release --locked -p shirabe)"
    if ! tree_shirabe "$ROOT" 2>"$LOG"; then
        show_log
        echo "check-skill: no shirabe from this tree: $TREE_SHIRABE_WHY. This tree is shirabe's source, so the installed release is not used in its place; fix the build, or set SHIRABE_BIN to a build of this tree" >&2
        exit 2
    fi
    VALIDATOR=$TREE_SHIRABE_BIN VALIDATOR_FROM="a build of the tree"
    [ "$TREE_SHIRABE_FRESH" = 0 ] || VALIDATOR_FROM="the tree's build"
}
VALIDATOR="" VALIDATOR_FROM=""
if resolve_shirabe; then
    export SHIRABE_BIN="$VALIDATOR"
elif command -v shirabe >/dev/null; then
    VALIDATOR=$(command -v shirabe) VALIDATOR_FROM="the installed release"
else
    echo "check-skill: required tool(s) not on PATH: shirabe (and this tree isn't its source)" >&2
    exit 2
fi
echo "check-skill: validating with $VALIDATOR ($VALIDATOR_FROM)"

# Steps 2, 3 and 5 to 8 are the `checks` part, step 4 the `suites` part (see
# SKILL_GATE_PART in the header). The shirabe above resolves for both, since
# the suites read it through SHIRABE_BIN.
if run_part checks; then
# 2. shirabe validate, once, over the skill's Markdown outside evals/ and
# koto-templates/. Collected into an array so names reach the tool intact.
md_files=()
while IFS= read -r f; do
    [ -n "$f" ] && md_files+=("$f")
done <<EOF
$(find "$SKILL_DIR" -type f -name '*.md' \
    -not -path "$SKILL_DIR/evals/*" -not -path "$SKILL_DIR/koto-templates/*" | sort)
EOF

# Exit 4 is advisory: the validator skipped a file it routed to a format but
# couldn't check (an artifact-named file with no schema). Its output names the
# file; the gate shows it and doesn't fail on it.
if [ ${#md_files[@]} -eq 0 ]; then
    echo "shirabe validate: no Markdown outside evals/ and koto-templates/"
else
    validate_rc=0
    (
        suite_run_gh_guard "$RUNS/validate.gh" || exit 1
        [ ! -x "$ROOT/scripts/lib/stand-in-gh/gh" ] || PATH="$ROOT/scripts/lib/stand-in-gh:$PATH"
        "$VALIDATOR" validate "${md_files[@]}"
    ) >"$LOG" 2>&1 || validate_rc=$?
    case $validate_rc in
        0) echo "ok: shirabe validate (${#md_files[@]} files)" ;;
        4)
            show_log
            echo "notice: shirabe validate left some of the skill's Markdown unchecked (exit 4; files named above); not a failure"
            ;;
        *)
            show_log
            fail "shirabe validate rejected the skill's Markdown (files named above under $SKILL_DIR)"
            ;;
    esac
    fail_on_gh_calls "$RUNS/validate.gh" "shirabe validate"
fi

# 3. koto template compile on each template that is not a mermaid rendering.
for t in "$SKILL_DIR"/koto-templates/*.md; do
    [ -f "$t" ] || continue
    case "$t" in
        *.mermaid.md) continue ;;
    esac
    if koto template compile "$t" >"$LOG" 2>&1; then
        echo "ok: koto template compile $t"
    else
        show_log
        fail "koto template compile: $t"
    fi
done
fi # the checks part, steps 2 and 3

# 4. The skill's own script suites, from the repository root. Up to $JOBS run
# at once, each into its own log. A suite keeps what it writes in its own
# temporary directory (and points HOME or TMPDIR there when a tool it runs
# writes under them), so suites don't meet; the one exception, a build of
# target/release/ in the checkout, is made by at most one suite per skill.
# They launch in ORDER, the costliest first, so the longest suites don't start
# last and set the tail. Results print in the glob's order, each as soon as it
# and every suite before it are done, so the output reads as it did when the
# suites ran one after another. NEXT, the first suite not printed yet, starts
# at 0 beside report_failing.
# suite_verdict <i> <rc>: one line, `<kind><TAB><disabled><TAB><reason>`, for
# suite i that exited rc: kind is passed, failed, skipped (it skipped itself),
# declared (a row of scripts/ci/declared-skips.tsv for check-skill:$SKILL
# covers the skip) or skipfail (an undeclared skip with CI set and not empty);
# disabled is its count of DISABLED lines and reason the skip's, tabs made spaces. The
# suite's wrapper writes it before the status file, so whatever reads a status
# finds the verdict beside it. A nested runner that passed its one suite's skip
# up (run-tests.sh --suite, run-suites.sh <suite>) reads like the suite.
suite_verdict() {
    local kind dis rc2=0
    suite_skip_verdict "$2" "$RUNS/$1.log"
    kind=$SUITE_SKIP_RESULT
    if [ "$kind" = self-skipped ]; then
        suite_run_skip_decide "check-skill:$SKILL" "${suites[$1]}" "$SUITE_SKIP_REASON" || rc2=$?
        case "$rc2:$SR_DECIDE" in
            0:declared) kind=declared ;;
            0:fail) kind=skipfail ;;
            0:*) kind=skipped ;;
            *) kind=failed ;;
        esac
    fi
    dis=$(suite_run_disabled "$RUNS/$1.log" | awk 'END { print NR }')
    printf '%s\t%s\t%s\n' "$kind" "${dis:-0}" "$(printf '%s' "$SUITE_SKIP_REASON" | tr '\t' ' ')"
}
# report_ready: print the line of each suite that has ended, then, in order,
# every result whose suite and predecessors are done: `ok:` for a pass, `skip:`
# for a suite that skipped itself, with its reason, and a failure otherwise. A
# run's DISABLED lines are named whatever its result.
report_ready() {
    local kind dis reason
    report_ended
    while [ "$NEXT" -lt "${#suites[@]}" ] && [ -f "$RUNS/$NEXT.rc" ]; do
        kind=failed dis=0 reason=""
        [ ! -f "$RUNS/$NEXT.verdict" ] || IFS='	' read -r kind dis reason < "$RUNS/$NEXT.verdict"
        case "$kind" in
            passed)
                echo "ok: bash ${suites[$NEXT]}"
                awk '/^figure: / { gsub(/[[:cntrl:]]/, ""); print "    " $0 }' "$RUNS/$NEXT.log"
                ;;
            skipped) echo "skip: bash ${suites[$NEXT]}: $(suite_run_clean "$reason") (reported, not failed: CI is unset or empty)" ;;
            declared) echo "skip: bash ${suites[$NEXT]}: $(suite_run_clean "$reason") (declared)" ;;
            skipfail)
                echo "skip: bash ${suites[$NEXT]}: $(suite_run_clean "$reason")"
                suite_run_route_line check-skill "check-skill:$SKILL" "${suites[$NEXT]}"
                fail "bash ${suites[$NEXT]} skipped itself under CI, and no row of scripts/ci/declared-skips.tsv declares it for check-skill:$SKILL"
                ;;
            *)
                show_suite_failure "$RUNS/$NEXT.log" "$RUNS/$NEXT.load"
                fail "bash ${suites[$NEXT]}"
                ;;
        esac
        if [ "${dis:-0}" != 0 ]; then
            suite_run_disabled "$RUNS/$NEXT.log" | while IFS='	' read -r id ref; do
                echo "    disabled $(suite_run_clean "$id") ($(suite_run_clean "$ref"))"
            done
        fi
        NEXT=$((NEXT + 1))
    done
}
# count_running: set RUNNING to how many suites are running. It counts in the
# main shell, through a file, and forks nothing: on bash 3.2 a stop that arrives
# as a command substitution forks runs in the child too, and its text became
# the count (shirabe#3149). Each write has its own redirection, since a stop
# between two in one group would send its report to the file. A file that can't
# be written, or lacks its last line, is never "none running": then every suite
# started so far is waited for, so no more than JOBS run and nothing loops
# forever. -p prints one line a job; without it bash prints the job's command,
# several lines for the wrapper below.
RUNNING=0
count_running() {
    local pid n=0
    if jobs -rp > "$RUNS/running" && echo end >> "$RUNS/running"; then
        while read -r pid; do
            [ "$pid" != end ] || { RUNNING=$n; return 0; }
            n=$((n + 1))
        done < "$RUNS/running"
    fi
    echo "check-skill: cannot count the running suites; waiting for those started to end" >&2
    wait
    RUNNING=0
}
SUITES_AT=$SECONDS
LAST_ALONE=0
for i in "${ORDER[@]+"${ORDER[@]}"}"; do
    # A suite with an alone row waits until none runs, and so does the one
    # launched after it.
    THIS_ALONE=0
    [ -z "$alone_names" ] || ! in_list "$(basename "${suites[$i]}")" "$alone_names" || THIS_ALONE=1
    SLOTS=$JOBS
    [ "$THIS_ALONE$LAST_ALONE" = 00 ] || SLOTS=1
    LAST_ALONE=$THIS_ALONE
    # Slots are counted from live jobs, not from .rc files: a job whose wrapper
    # died writes none, and counting files would wait for it forever.
    while count_running; [ "$RUNNING" -ge "$SLOTS" ]; do
        report_ready
        summary_tick
        sleep 0.2
    done
    # The .rc file appears whole (written, then renamed), so a reader never
    # sees a suite as finished before its status is there.
    # A failed suite also records the load as it ended, which a failure under
    # load is filed with. Each launch is named as it happens, which a KILL
    # leaves in the log when no trap can run. The log is made here, before
    # the job starts, so a stop always counts a launched suite as running.
    LAUNCHED=$((LAUNCHED + 1))
    echo "check-skill: started bash ${suites[$i]} ($LAUNCHED of ${#suites[@]})"
    : > "$RUNS/$i.log"
    # SECONDS, not `date`, times the suite, for the line that says it ended
    # and for the step summary's table: the wrapper then needs no command at
    # all.
    # This subshell is a background command, which bash starts with SIGINT
    # and SIGQUIT ignored; suite_run_direct gives the suite both back, so it
    # starts as a direct run does (scripts/lib/suite-run.sh, "What a suite
    # starts with").
    # A suite that left a record in its gh guard failed, whatever it exited
    # with, a skip included; its log then says so, so every report made from
    # the log and the status names the calls.
    ( started=$SECONDS rc=1
      if suite_run_gh_guard "$RUNS/$i.gh" >"$RUNS/$i.log" 2>&1; then
          suite_run_direct bash ${SUITE_RUNNER[@]+"${SUITE_RUNNER[@]}"} "${suites[$i]}" </dev/null >"$RUNS/$i.log" 2>&1
          rc=$?
      fi
      if [ -s "$RUNS/$i.gh/calls" ]; then
          { echo
            echo "FAIL: ${suites[$i]} exited $rc and reached the real gh; give it a stand-in (the gh guard, scripts/lib/suite-run.sh):"
            suite_run_gh_calls "$RUNS/$i.gh" | sed 's/^/    /'
          } >>"$RUNS/$i.log"
          case "$rc" in 0|"$SUITE_SKIP_CODE") rc=1 ;; esac
      fi
      took=$((SECONDS - started))
      echo "$took" > "$RUNS/$i.secs"
      [ "$rc" = 0 ] || [ "$rc" = "$SUITE_SKIP_CODE" ] || load1 > "$RUNS/$i.load"
      suite_verdict "$i" "$rc" > "$RUNS/$i.verdict"
      echo "$rc" > "$RUNS/$i.rc.tmp" && mv "$RUNS/$i.rc.tmp" "$RUNS/$i.rc" ) &
    summary_tick
done
# The last suites are polled rather than waited on, so the log and the summary
# have each as it ends: bash 3.2 has no `wait -n` to wait for the next one.
while count_running; [ "$RUNNING" -gt 0 ]; do
    report_ready
    summary_tick
    sleep 0.2
done
wait
report_ready
# A suite with no status after every job has ended (its wrapper killed before
# it could write one) is a failure, never a silent gap in the report.
while [ "$NEXT" -lt "${#suites[@]}" ]; do
    [ -f "$RUNS/$NEXT.log" ] && show_suite_failure "$RUNS/$NEXT.log" "$RUNS/$NEXT.load"
    fail "bash ${suites[$NEXT]} (no exit status recorded)"
    NEXT=$((NEXT + 1))
    report_ready
done
write_summary final
[ "${#suites[@]}" -eq 0 ] || echo "check-skill: suites took $((SECONDS - SUITES_AT)) s"
# A declaration for this skill whose suite ran and didn't skip itself is
# stale: said, never failed.
ran=""
i=0
while [ "$i" -lt "${#suites[@]}" ]; do
    kind=""
    [ ! -f "$RUNS/$i.verdict" ] || read -r kind _ < "$RUNS/$i.verdict"
    case "$kind" in
        passed|failed) ran="$ran${suites[$i]}
" ;;
    esac
    i=$((i + 1))
done
SR_STALE=$(suite_run_stale_lines "check-skill:$SKILL" "$ran")
[ -z "$SR_STALE" ] || printf 'check-skill: %s\n' "$SR_STALE"
# The step summary's table: one row per selected suite. A suite with a log
# and no status is the failure reported just above; one with neither never
# started.
if [ -n "$STEP_SUMMARY" ] && [ "${#suites[@]}" -gt 0 ]; then
    i=0
    : > "$RUNS/rows.tsv"
    while [ "$i" -lt "${#suites[@]}" ]; do
        result="not run"
        secs=""
        dis=""
        reason=""
        if [ -f "$RUNS/$i.rc" ]; then
            kind=failed
            dis=0
            [ ! -f "$RUNS/$i.verdict" ] || IFS='	' read -r kind dis reason < "$RUNS/$i.verdict"
            case "$kind" in
                passed) result=passed ;;
                skipped|skipfail) result=self-skipped ;;
                declared) result="self-skipped (declared)" ;;
                *) result=failed ;;
            esac
        elif [ -f "$RUNS/$i.log" ]; then
            result=failed
        fi
        [ ! -f "$RUNS/$i.secs" ] || secs=$(cat "$RUNS/$i.secs")
        printf '%s\t%s\t%s\t%s\t%s\n' "${suites[$i]}" "$result" "$secs" "$dis" "$reason" >> "$RUNS/rows.tsv"
        i=$((i + 1))
    done
    SUITE_RUN_SUMMARY_FILE="$STEP_SUMMARY" suite_run_write_table "$RUNS/rows.tsv"
fi

if run_part checks; then
# 5. The shape of the eval scenarios.
CHECK_NOW="eval shape"
evals_json="$SKILL_DIR/evals/evals.json"
if python3 "$SHAPE_CHECK" "$evals_json" "$SKILL_DIR/SKILL.md" >"$LOG" 2>&1; then
    echo "ok: eval shape ($evals_json)"
else
    show_log
    fail "eval shape: $evals_json"
fi

# 6. The script cases that check the skill's hand-offs. The runner runs in the
#    background and is waited for, because bash runs a trap only once the
#    foreground command has ended: a TERM to this script has to reach
#    stop_suites, which stops the runner, while a case is still running. The
#    runner kills every running case's process group when it is signalled.
#    Up to $CASE_JOBS cases run at once, each in a scratch directory of its own.
#    Descriptor 3 carries each case's time as it ends to this script's own
#    output, since $LOG is read only once every case is done.
#
# report_script_cases <rc>: one failure per failing case, named
# `script case: <skill> <id> <name>` with its reason under it, read from the
# runner's `== <skill>` headers and FAIL lines in $LOG. When no case touches
# the skill, the runner's own `no case ran: <skill>: <why>` line is shown as it
# is and the check passes: it says so rather than reporting 0 of 0. The
# runner's `exempt:` line is shown too, and its `UNCOVERED` line, for a skill
# with no script case and no accepted exemption, is a failure of its own.
# Anything else but a pass fails closed, with the runner's output.
# A case that passed has its `figure: ` lines shown, under its name.
case_figures() {
    awk '
        /^== / { skill = substr($0, 4); d = 0; next }
        /^PASS / { name = substr($0, 6); d = 1; next }
        d && /^    figure: / { if (d == 1) print "    " skill " " name; d = 2; print "  " $0; next }
        { d = 0 }' "$LOG"
}
report_script_cases() {
    local rc="$1" total line failed none uncovered
    grep "^exempt: $SKILL: " "$LOG"
    uncovered=$(sed -n "s/^UNCOVERED $SKILL: //p" "$LOG")
    none=$(grep -x "no case ran: $SKILL: .*" "$LOG" | tail -n 1)
    if [ "$rc" = 0 ] && [ -n "$none" ] \
        && grep -qx "script cases: no case touches $SKILL" "$LOG"; then
        printf '%s\n' "$none"
        return
    fi
    if [ "$rc" = 1 ] && [ -n "$uncovered" ]; then
        fail "script cases: $SKILL is uncovered: $uncovered"
        # Reported: what is left is any case that failed beside it.
        grep -q '^FAIL ' "$LOG" || return
    fi
    total=$(sed -n 's/^script cases: \([0-9][0-9]* of [0-9][0-9]* passed\)$/\1/p' "$LOG" | tail -n 1)
    if [ "$rc" = 0 ] && [ -n "$total" ]; then
        echo "ok: script cases ($total)"
        case_figures
        return
    fi
    failed=$(awk '
        /^== / { skill = substr($0, 4); d = 0; next }
        /^FAIL / {
            # "<id> <name>: <reason>", or no id when the case has none.
            rest = substr($0, 6); c = index(rest, ": ")
            print "@@ " skill " " substr(rest, 1, c - 1)
            print "    " substr(rest, c + 2); d = 1; next
        }
        d && /^    / { print "    " $0; next }
        { d = 0 }' "$LOG")
    if [ "$rc" = 1 ] && [ -n "$total" ] && [ -n "$failed" ]; then
        while IFS= read -r line; do
            case "$line" in
                "@@ "*) fail "script case: ${line#@@ }" ;;
                *) printf '%s\n' "$line" ;;
            esac
        done <<EOF
$failed
EOF
        echo "    script cases: $total"
        case_figures
        return
    fi
    show_log
    fail "script cases: the runner exited $rc ($CASE_RUNNER --for $SKILL)"
}
CHECK_NOW="script cases"
if [ ! -f "$CASE_RUNNER" ]; then
    fail "script cases: no runner at $CASE_RUNNER"
else
    CASES_AT=$SECONDS
    ( suite_run_gh_guard "$RUNS/cases.gh" || exit 2
      exec python3 "$CASE_RUNNER" --for "$SKILL" --jobs "$CASE_JOBS" --times-fd 3 \
          --stop-file "$RUNS/stopping" ) 3>&1 >"$LOG" 2>&1 &
    CASES_PID=$!
    wait "$!"
    rc=$?
    # Read now, because the checks that follow write their own output to $LOG.
    find_lost_cases "$rc"
    CASES_PID=""
    report_script_cases "$rc"
    fail_on_gh_calls "$RUNS/cases.gh" "a script case"
    echo "check-skill: script cases took $((SECONDS - CASES_AT)) s"
fi

# 7. No shell value piped into a reader that stops early (grep -q, head):
#    under pipefail the writer can be cut off and a match read as no match.
CHECK_NOW="pipe readers"
if bash "$SCRIPT_DIR/check-pipe-readers.sh" "$SKILL_DIR" >"$LOG" 2>&1; then
    echo "ok: pipe readers ($SKILL_DIR)"
else
    show_log
    fail "pipe readers: $SKILL_DIR (scripts/check-pipe-readers.sh)"
fi

# 8. No unchecked mktemp feeding a cd, rm, mv or git: a failed mktemp leaves
#    the value empty, and `cd ""` stays in the caller's directory.
CHECK_NOW="mktemp guards"
if bash "$SCRIPT_DIR/check-mktemp-guards.sh" "$SKILL_DIR" >"$LOG" 2>&1; then
    echo "ok: mktemp guards ($SKILL_DIR)"
else
    show_log
    fail "mktemp guards: $SKILL_DIR (scripts/check-mktemp-guards.sh)"
fi
CHECK_NOW=""
CHECKS_OVER=1
fi # the checks part, steps 5 to 8

if [ -n "$FAILURES" ]; then
    echo ""
    echo "check-skill: $SKILL failed:$FAILURES"
    [ -z "$PART_SAYS" ] || echo "check-skill: $SKILL failed$PART_SAYS"
    exit 1
fi

echo ""
echo "check-skill: $SKILL passed$PART_SAYS"
exit 0
