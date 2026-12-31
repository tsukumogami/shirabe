#!/usr/bin/env python3
"""script-cases.py - run a skill's script-graded eval cases.

Usage:
  scripts/lib/script-cases.py <skill> [--scenario <a,b,...>] [--summary-out <file>]
  scripts/lib/script-cases.py --all [--jobs <n>] [--summary-out <file>]
  scripts/lib/script-cases.py --for <skill> [--list] [--jobs <n>] [--times-fd <fd>]
                              [--stop-file <path>]
  scripts/lib/script-cases.py --coverage <skill>

Reads skills/<skill>/evals/evals.json (or every skill's, with --all) and runs
each case that carries `"grader": "script"`. A case that carries
`"grader": "description"` describes a behaviour in prose and never runs: it is
listed as described and counted nowhere, not as run, passed, failed or
refused. Every other case, one with no `grader` or a grader this runner
doesn't know, is listed as refused ("graded cases don't run") and its `run`
is never executed. This runner has no code path to `claude` or any model.

--for <skill> selects by hand-off instead: <skill>'s own script cases, then
every other skill's script cases whose `handoff` is <skill>, skill by skill
in name order, each skill's under a `== <skill>` header as --all prints them,
with one closing total. scripts/check-skill.sh runs it, so a change to a
skill fails the cases other skills keep on their hand-offs to it. Description
cases aren't listed: they run nowhere, and only a skill's own selection
prints them, as DESCRIBED lines. A case whose own skill
is its `handoff` runs once. <skill> must be a directory under skills/; its
own evals.json may be absent (a skill that declares
disable-model-invocation: true has none), and then it has no cases of its
own. Another skill with no evals.json is skipped, but one that can't be read
or parsed is a usage error (exit 2), since its cases can't be selected.
git's index is read only when a case is about to run, so a tree with no
script case to run needs no repository. --for takes neither --scenario nor
--summary-out. With --list it prints each case it would run as
`<skill> <id> <name>` and runs none.

--jobs <n> (1 to 99, default 1) runs up to n of --for's or --all's cases at
once. The results print in the order a one-at-a-time run prints them, each
once it and every case before it are done, a case's lines together. Each case
keeps its own time limit, counted from its own start. A case whose entry says
`"alone": true` starts only when no other case is running, and no other starts
until it has ended, whatever <n> is; its time doesn't count that wait. It is for
a case that times something. With --all and more than
one job, standard error gets `script-cases: took <skill> <id> <name>: 14.6 s`
after each result, since the times the results print at no longer give it, and
a case that ends with no result of its own is a FAIL that says it did not run.

--all counts the script cases its evals.json files list before the first one
runs, and closes with how many of them ran. Fewer than listed exits 1, so a
case that never started can't be missing from a passing run.

For --for only, --times-fd <fd> writes one line to that open file descriptor
as each case ends, in the order they end, so a caller that is stopped partway
still has the times of the cases that finished:

  script case ended: <skill> <id> <name>: pass, 14.6 s

With it, each of those lines goes to standard output too, at once, and so does
`script case started: <skill> <id> <name>` as a case starts. A failing case's
FAIL line waits for every case before it, and a caller stopped in between would
lose the failure; and when this script is killed, a case that started and has no
line that it ended may still be running. A case cut off by a stop has no such line. --stop-file <path> names
a file the caller makes before it stops the cases itself: a case that ends once
the file is there has no such line either, though this script may not have had
its own signal yet. --times-fd and --stop-file go with --for only.

The repository is the directory two levels above this file, so a copied tree
runs its own cases against its own scripts.

A script case:

  {"name": "handoff-execute-contract", "grader": "script",
   "handoff": "execute", "run": "scripts/check-handoff.sh deliver execute"}

`name` is what tells one case from another and what --scenario selects. Older
cases also carry a number in `id`; a new one takes none. In every output line
this text shows, above or below, a case with no id has its name alone:
`PASS <name>`.

A case may also set `timeout` (below) and `alone`, true for a case that runs
beside no other (--jobs, above). A key that isn't one of CASE_KEYS is refused,
and so are an `alone` that isn't true or false and a `timeout` longer than the
case may have.

Before anything runs, `run` is split into words on spaces and checked:

  - the first word must resolve through realpath to a regular file, not a
    symlink, inside the repository, tracked in git's index as a regular file,
    and be scripts/check-handoff.sh or under scripts/cases/;
  - every other word must match [A-Za-z0-9][A-Za-z0-9._-]*;
  - for scripts/check-handoff.sh, the first two arguments are skill positions:
    each must name a directory under skills/. A third, optional, is a part of
    that hand-off: `contract`, a route suite, or a slice of one, as
    scripts/check-handoff.routes.tsv gives them (handoff_parts()). Each part
    is a case of its own, so it has the whole time limit to itself.

A case that breaks a rule is refused with the rule named and counts as a
failed case. scripts/lib/check-evals-shape.py refuses the same cases with the
same rule text, calling containment() and entry_problem() here rather than
keeping a copy.

The words are executed directly, never through a shell, from the
repository root, with this closed environment and nothing else from the
caller: PATH, LANG, TMPDIR (a fresh directory), HOME (a fresh directory) and
KOTO_HOME (a fresh koto state directory), and SHIRABE_BIN, the shirabe the
cases run, which resolve_shirabe() picks before any case runs (its docstring
has the order). A SHIRABE_BIN that isn't an executable file, or shirabe's
source tree with no build it can make, stops the runner with exit 2. A tree
that isn't shirabe's source gets no SHIRABE_BIN. Three caller variables are
kept when set, GITHUB_ACTIONS, RUNNER_ENVIRONMENT and RUNNER_TEMP: the suites
the cases run read them to tell they are on a GitHub-hosted runner, where a
check they would skip elsewhere has to run or fail. No other GITHUB_ or
RUNNER_ variable, and no CI, reaches a case.

Each case runs in its own process
group and the group is killed (SIGKILL) when its timeout runs out: 300
seconds, or the `timeout` (in seconds) the case sets. That may be shorter, and
for a case marked `alone` it may be up to 600. A TERM or INT to
the runner kills every running case's group the same way, and starts no other
case, before the runner exits (143 or 130). One signal is enough, whenever it
lands. A caller that keeps the runner in its own process group, as
scripts/check-skill.sh does, signals the runner, never the case's group.

A failing case's reason is a status line (exited N, timed out, refused) and
then its merged stdout and stderr with control characters and terminal escape
sequences stripped (newline and tab kept), cut to its last 200 lines.

Output, one line per case, then the total over the script cases run:

  PASS 34 handoff-execute-contract
      figure: <a line of its output that starts so>
  FAIL 35 other-case: exited 1
      <reason lines>
  DESCRIBED 2 some-described-behaviour
  REFUSED 1 some-unknown-grader-case: graded cases don't run
  described: N description cases listed; graded cases don't run
  script cases: P of N passed
  script cases: R of N listed ran

A passing case's output isn't printed, except the lines that start with
`figure: `, the last 200 of them: a timed case prints its times so, and how
close it was to its limit can then be read from any run.

The last line is --all's, and a <skill> selection prints it only when a
listed case didn't run; a case its rules refuse counts as run. The
`described:` line follows a skill's cases when any of them is a
description. A REFUSED line is printed only for a case with no or an unknown
grader; a script case its containment rules refuse is a FAIL with the rule
named.

A <skill> selection, with or without --scenario, that runs no script case
prints one line in place of the total:

  no case ran: <skill>: <why>

where <why> says the selection held only description cases, that it held
no script case (counting its descriptions and refusals), or that no case
matched it. --for prints, when nothing is selected,

  no case ran: <skill>: no script case of its own and none hands off to it
  script cases: no case touches <skill>

Coverage. Every selection also judges the skill it names (--all, every skill)
by its evals.json, whatever cases it selected, and prints nothing for a skill
with a script case. A skill with none passes only when it is exempt, declared
beside `evals` with the reason:

  "script_case_exemption": "It hands work to no other skill: <why>."

  exempt: <skill>: <reason>
  UNCOVERED <skill>: no script case and no exemption; ...
  UNCOVERED <skill>: its exemption is refused: <why>

An UNCOVERED line makes the exit code 1. An exemption is for a skill that
hands work to nothing, so it is refused when it states no reason, when the
skill has a script case, and when the skill carries a mark of a hand-off
(handoff_marks()). --coverage <skill> judges one skill and runs nothing: it
prints its one line (`covered: <skill>` for a skill with a script case) and
exits 0 or 1; scripts/check-evals-exist.sh runs it.

Summary (--summary-out <file>), schema script-cases-summary/v1:

  {"schema": "script-cases-summary/v1",
   "skills": {"<name>": {"cases_run", "cases_passed", "pass_rate",
                         "assertions": {"passed", "graded"},
                         "scenario_set": "sha256:<hex>",
                         "uncovered": true|false, "exempt"?: "<reason>",
                         "cases": [{"id"?, "name", "verdict", "reason"?}],
                         "refused": [{"id"?, "name"}]}}}

One assertion is one script case: `graded` is the number of script cases run
and `passed` the number that passed. pass_rate is null when no script case
ran. scenario_set is the SHA-256 of the script cases' ids and run commands,
one "<id><TAB><run>" line per case in file order, joined with newlines; a case
with no id has `name:` and its name as a JSON string in the id's place.
uncovered is true for a skill an UNCOVERED line names, and `exempt` is there
only for an exempt one, whatever the selection. Descriptions appear in neither
`cases` nor `refused`.

Standard library only.

Exit codes:
  0 - every script case passed (0 of 0 included) and no skill is uncovered
  1 - a script case failed, was refused or never ran, or a skill is uncovered
  2 - usage error, a file that can't be read or written, or no shirabe for
      the cases: a SHIRABE_BIN that isn't executable, or a source tree whose
      build can't be had
  3 - a missing prerequisite (git)
  130, 143 - stopped by INT or TERM; every running case's group is killed
"""

import contextlib
import hashlib
import importlib.util
import json
import os
import re
import shutil
import signal
import stat
import subprocess
import sys
import tempfile
import threading
import time
import unicodedata
from concurrent.futures import Future, ThreadPoolExecutor, wait
from concurrent.futures import TimeoutError as NotDoneYet

SCHEMA = "script-cases-summary/v1"
DEFAULT_TIMEOUT = 300
# The most a case marked `alone` may ask for in `timeout`. A case that times
# something takes as many times longer as the machine is slower, and can't be
# split over cases the way a hand-off can.
ALONE_TIMEOUT = 600
REASON_LINES = 200
# How long, in seconds, the main thread waits at most before it looks for a
# stop. Python runs a signal's handler in the main thread, between two
# bytecodes, so a signal that lands just before that thread blocks is noted and
# not acted on until the wait ends (shirabe#3484).
WAKE = 0.1
# The reader keeps at most this much of a case's output; the reason is cut
# from its tail.
OUTPUT_KEEP = 1 << 20
ARG = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]*")
HANDOFF = "scripts/check-handoff.sh"
HANDOFF_ROUTES = "scripts/check-handoff.routes.tsv"
SLICING = re.compile(r"[A-Z][A-Z0-9_]*/([1-9][0-9]*)")
CASES_DIR = "scripts/cases/"
# Every key a script case may carry. `tier` is read by the shape check alone.
CASE_KEYS = ("name", "grader", "handoff", "run", "id", "tier", "timeout", "alone")
# A passing case's lines that start so are printed under its PASS line.
# scripts/check-skill.sh passes a passing suite's on by the same prefix.
FIGURE = "figure: "
GRADED_REFUSAL = "graded cases don't run"
DESCRIPTION = "description"
EXEMPTION = "script_case_exemption"
ESCAPES = re.compile(r"\x1b\[[0-?]*[ -/]*[@-~]|\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)?|\x1b.")

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.realpath(__file__))))


class UsageError(Exception):
    pass


def strip_controls(text):
    """Drop terminal escape sequences and control characters but newline and tab."""
    text = text.replace("\r\n", "\n")
    text = ESCAPES.sub("", text)
    out = []
    for ch in text:
        if ch in "\n\t":
            out.append(ch)
            continue
        cat = unicodedata.category(ch)
        if cat in ("Cc", "Cf", "Cs"):
            continue
        out.append(ch)
    return "".join(out)


def tail_lines(text, count=REASON_LINES):
    lines = text.split("\n")
    if lines and lines[-1] == "":
        lines.pop()
    return lines[-count:]


def label(value):
    """A case id or name as one printable line."""
    if value is None:
        return "?"
    if not isinstance(value, str):
        value = json.dumps(value)
    return strip_controls(value).replace("\n", " ").replace("\t", " ") or "?"


def number_and_name(case):
    """A case as its output lines name it: `<id> <name>`, or the name alone
    when it has no id."""
    if case.get("id") is None:
        return label(case.get("name"))
    return "%s %s" % (label(case["id"]), label(case.get("name")))


def recorded(case):
    """The keys that name a case in the summary: no `id` when it has none."""
    if case.get("id") is None:
        return {"name": case.get("name")}
    return {"id": case["id"], "name": case.get("name")}


def tracked_files(root=ROOT):
    """git's index for the repository at root: path -> mode."""
    try:
        proc = subprocess.run(["git", "-C", root, "ls-files", "-s", "-z"],
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    except OSError as exc:
        raise UsageError("could not run git: %s" % exc.strerror)
    if proc.returncode != 0:
        raise UsageError("git could not list the files tracked in %s: %s"
                         % (root, proc.stderr.decode("utf-8", "replace").strip()))
    index = {}
    for entry in proc.stdout.split(b"\0"):
        if not entry:
            continue
        meta, _, path = entry.partition(b"\t")
        index[path.decode("utf-8", "surrogateescape")] = meta.split(b" ")[0].decode()
    return index


def handoff_parts(frm, to, root=ROOT):
    """Return (parts, None) for the hand-off from frm to to, or (None, problem).

    The parts are the third arguments scripts/check-handoff.sh takes for it:
    `contract`, then one per suite HANDOFF_ROUTES gives the hand-off, or one
    per slice of a suite whose row declares slices. Together they run what the
    command runs with no third argument. The script reads the same rows itself,
    so a change to their format goes in both.
    """
    try:
        with open(os.path.join(root, HANDOFF_ROUTES), encoding="utf-8") as fh:
            rows = [line.rstrip("\n").split("\t") for line in fh if not line.startswith("#")]
    except OSError as exc:
        return None, "cannot read %s: %s" % (HANDOFF_ROUTES, exc.strerror)
    parts = ["contract"]
    for row in rows:
        if row[:2] != [frm, to]:
            continue
        slicing = SLICING.fullmatch(row[3]) if len(row) == 4 else None
        if len(row) != 3 and slicing is None:
            return None, ("%s has a row for %s to %s that is not from, to, suite and an optional "
                          "<VARIABLE>/<slices>" % (HANDOFF_ROUTES, frm, to))
        suite = os.path.basename(row[2])
        if slicing is None:
            parts.append(suite)
        else:
            count = int(slicing.group(1))
            parts.extend("%s.%d-of-%d" % (suite, k, count) for k in range(1, count + 1))
    if len(parts) == 1:
        return None, "%s gives the hand-off from %s to %s no suite" % (HANDOFF_ROUTES, frm, to)
    if len(set(parts)) != len(parts):
        return None, ("%s gives the hand-off from %s to %s two suites of one file name"
                      % (HANDOFF_ROUTES, frm, to))
    return parts, None


def containment(run, index, root=ROOT):
    """Return (argv, None) for a run field the rules allow, or (None, rule broken).

    root is the repository the case belongs to, and index its tracked_files().
    The runner checks its own repository; scripts/lib/check-evals-shape.py
    calls this with the repository two levels above the skill it checks, so
    the two refuse a case with the same rule text.
    """
    if not isinstance(run, str) or run.strip() == "":
        return None, "a script case needs a non-empty `run` string"
    words = [w for w in run.split(" ") if w != ""]
    script, args = words[0], words[1:]
    candidate = os.path.join(root, script)
    real_root = os.path.realpath(root)
    rel = os.path.relpath(os.path.realpath(candidate), real_root)
    if rel.startswith(".." + os.sep) or rel == ".." or os.path.isabs(script):
        return None, ("the script %r resolves outside the repository; it must be %s or under %s"
                      % (label(script), HANDOFF, CASES_DIR))
    if rel != os.path.normpath(script):
        return None, ("the script %r resolves through a symlink to %r; it must be a regular file, "
                      "not a symlink" % (label(script), label(rel)))
    if not (rel == HANDOFF or rel.startswith(CASES_DIR)):
        return None, ("the script %r is not %s or under %s, the only paths a case may run"
                      % (label(rel), HANDOFF, CASES_DIR))
    try:
        st = os.lstat(candidate)
    except OSError:
        return None, "the script %r does not exist" % label(rel)
    if stat.S_ISLNK(st.st_mode):
        return None, "the script %r is a symlink; it must be a regular file" % label(rel)
    if not stat.S_ISREG(st.st_mode):
        return None, "the script %r is not a regular file" % label(rel)
    mode = index.get(rel)
    if mode is None:
        return None, "the script %r is not tracked by git; a case runs only tracked files" % label(rel)
    if mode not in ("100644", "100755"):
        return None, "the script %r is tracked as mode %s, not as a regular file" % (label(rel), mode)
    for arg in args:
        if not ARG.fullmatch(arg):
            return None, ("the argument %r does not match [A-Za-z0-9][A-Za-z0-9._-]*"
                          % label(arg))
    if rel == HANDOFF:
        if len(args) not in (2, 3):
            return None, ("%s takes two skill arguments, <from> and <to>, and an optional part; "
                          "got %d" % (HANDOFF, len(args)))
        for arg in args[:2]:
            if not os.path.isdir(os.path.join(root, "skills", arg)):
                return None, ("the skill argument %r names no directory under skills/"
                              % label(arg))
        if len(args) == 3:
            parts, problem = handoff_parts(args[0], args[1], root)
            if problem is not None:
                return None, problem
            if args[2] not in parts:
                return None, ("the part %r is not one of the hand-off's: %s"
                              % (label(args[2]), ", ".join(parts)))
    if not os.access(candidate, os.X_OK):
        return None, "the script %r is not executable" % label(rel)
    return [candidate] + args, None


def entry_problem(case):
    """What is wrong with a script case's keys, its `alone` or its `timeout`, or
    None. A key nobody reads is refused, so a misspelt `alone` can't go
    unnoticed."""
    unknown = sorted(set(case) - set(CASE_KEYS))
    if unknown:
        return "a script case has no key `%s`; its keys are %s" % (
            label(unknown[0]), ", ".join("`%s`" % key for key in CASE_KEYS))
    if not isinstance(case.get("alone", False), bool):
        return "`alone` must be true or false"
    return case_timeout(case)[1]


def case_timeout(case):
    """The case's timeout in seconds, or (None, problem). It's 300 unless the
    case sets its own: at most 300, or 600 when it's marked `alone`. A longer
    one is refused, so no entry names a time its case doesn't get."""
    if "timeout" not in case:
        return DEFAULT_TIMEOUT, None
    value = case["timeout"]
    # `not value > 0` rather than `value <= 0`: JSON as Python reads it has NaN.
    if isinstance(value, bool) or not isinstance(value, (int, float)) or not value > 0:
        return None, "`timeout` must be a positive number of seconds"
    if value > (ALONE_TIMEOUT if case.get("alone") is True else DEFAULT_TIMEOUT):
        return None, ("`timeout` may be at most %d seconds, or %d for a case marked `alone`"
                      % (DEFAULT_TIMEOUT, ALONE_TIMEOUT))
    return value, None


SHIRABE_BUILD = ["cargo", "build", "--release", "--locked", "-p", "shirabe"]
BUILD_LINES = 40

# The shirabe the cases run, memoised by resolve_shirabe(): empty until it
# runs, then one item, the path, or None for a tree that isn't shirabe's
# source, where a case finds shirabe on PATH. [None] is truthy, so a resolved
# None is not resolved again.
SHIRABE = []


class ShirabeUnavailable(Exception):
    """The tree is shirabe's source and its own build can't be had."""


def _newer_than(path, roots):
    """Whether any file under roots was modified after path."""
    mark = os.stat(path).st_mtime
    for root in roots:
        if os.path.isfile(root):
            if os.stat(root).st_mtime > mark:
                return True
            continue
        for dirpath, _dirs, files in os.walk(root):
            for name in files:
                try:
                    if os.lstat(os.path.join(dirpath, name)).st_mtime > mark:
                        return True
                except OSError:
                    continue
    return False


def run_build():
    """Run SHIRABE_BUILD; return whether it passed, and its output.

    It can take minutes, before any case runs, and a stop has to end that wait
    as well. It kills cargo itself, not the compilers cargo started.
    """
    with subprocess.Popen(SHIRABE_BUILD, cwd=ROOT, stdin=subprocess.DEVNULL,
                          stdout=subprocess.PIPE, stderr=subprocess.STDOUT) as proc:
        try:
            while True:
                try:
                    output, _ = proc.communicate(timeout=WAKE)
                    return proc.returncode == 0, output.decode("utf-8", "replace")
                except subprocess.TimeoutExpired:
                    pass
        except BaseException:
            proc.kill()
            raise


def resolve_shirabe():
    """The shirabe the cases run. Called once, before the first case.

    A case that runs shirabe takes SHIRABE_BIN, else the tree's
    target/release/shirabe, else the shirabe on PATH. Without SHIRABE_BIN a
    checkout with no build ran the installed release and judged code the
    tree no longer ships (shirabe#2709), so the runner resolves it here, in
    scripts/check-skill.sh's order:
      1. SHIRABE_BIN, when set and non-empty, made absolute (the cases run
         from the repository root); one that isn't an executable file is
         refused rather than dropped, since dropping it would test another
         shirabe. An empty SHIRABE_BIN counts as unset;
      2. in a tree that is shirabe's source (crates/shirabe/Cargo.toml), its
         target/release/shirabe when nothing under crates/ and no Cargo.toml
         or Cargo.lock is newer than it;
      3. else a build of it (cargo build --release --locked -p shirabe). The
         old file is deleted first, so when the build goes elsewhere
         (CARGO_TARGET_DIR, or a cargo config) nothing is left to be taken for
         it, and the runner stops, naming SHIRABE_BIN as the way on. The shell
         runners follow the path cargo reports instead
         (scripts/lib/tree-shirabe.sh); a change to one belongs in the other.
    A source tree whose build can't be had (no cargo, or a failed build) is
    refused, never run against the shirabe on PATH: that fallback is the
    #2709 failure. A tree that isn't shirabe's source
    (a copied fixture tree) gets no SHIRABE_BIN and its cases find shirabe on
    PATH. Says on stderr which shirabe it used. Returns the path, or None;
    raises ShirabeUnavailable for a refusal.
    """
    if SHIRABE:
        return SHIRABE[0]
    chosen, source = None, None
    given = os.environ.get("SHIRABE_BIN", "")
    binary = os.path.join(ROOT, "target", "release", "shirabe")
    sources = [os.path.join(ROOT, p) for p in ("crates", "Cargo.toml", "Cargo.lock")]
    if given:
        given = os.path.abspath(given)
        if not (os.path.isfile(given) and os.access(given, os.X_OK)):
            raise ShirabeUnavailable("SHIRABE_BIN is set to %s, which is not an executable file"
                                     % label(given))
        chosen, source = given, "SHIRABE_BIN"
    elif os.path.isfile(os.path.join(ROOT, "crates", "shirabe", "Cargo.toml")):
        if os.access(binary, os.X_OK) and not _newer_than(binary, sources):
            chosen, source = binary, "the tree's build"
        elif shutil.which("cargo") is None:
            raise ShirabeUnavailable(
                "this tree is shirabe's source, its build is missing or older than its "
                "sources, and cargo is not on PATH to build it; the cases would run "
                "another shirabe. Build it, or set SHIRABE_BIN")
        else:
            sys.stderr.write("script-cases: building shirabe from the tree (%s)\n"
                             % " ".join(SHIRABE_BUILD))
            sys.stderr.flush()
            try:
                os.unlink(binary)
            except FileNotFoundError:
                pass
            except OSError as exc:
                raise ShirabeUnavailable("could not delete the old %s before building: %s"
                                         % (label(binary), exc.strerror))
            try:
                built, text = run_build()
            except OSError as exc:
                built, text = False, "could not run cargo: %s" % exc.strerror
            if not (built and os.access(binary, os.X_OK)):
                for line in tail_lines(strip_controls(text), BUILD_LINES):
                    sys.stderr.write("    %s\n" % line)
                if built:
                    raise ShirabeUnavailable(
                        "the build of shirabe from this tree left no "
                        "target/release/shirabe, so cargo's build folder is somewhere else "
                        "(CARGO_TARGET_DIR, or a cargo config); set SHIRABE_BIN to the "
                        "binary it built")
                raise ShirabeUnavailable(
                    "the build of shirabe from this tree failed or left no "
                    "target/release/shirabe; the cases would run another shirabe")
            chosen, source = binary, "a build of the tree"
    if chosen is not None:
        sys.stderr.write("script-cases: shirabe for the cases: %s (%s)\n" % (chosen, source))
    sys.stderr.flush()
    SHIRABE.append(chosen)
    return chosen


# The caller variables a case keeps when they are set: the three a suite reads
# to tell it is on a GitHub-hosted runner, where a check it would skip
# elsewhere has to run or fail (scripts/lib/test-account-home.sh). None holds
# a credential.
RUNNER_KEEP = ("GITHUB_ACTIONS", "RUNNER_ENVIRONMENT", "RUNNER_TEMP")


def closed_environment(scratch):
    env = {
        "PATH": os.environ.get("PATH") or os.defpath,
        "LANG": os.environ.get("LANG") or "C",
        "TMPDIR": os.path.join(scratch, "tmp"),
        "HOME": os.path.join(scratch, "home"),
        "KOTO_HOME": os.path.join(scratch, "koto"),
    }
    for key in RUNNER_KEEP:
        if os.environ.get(key):
            env[key] = os.environ[key]
    shirabe = resolve_shirabe()
    if shirabe is not None:
        env["SHIRABE_BIN"] = shirabe
    for key in ("TMPDIR", "HOME", "KOTO_HOME"):
        os.mkdir(env[key], 0o700)
    return env


def kill_group(pgid):
    try:
        os.killpg(pgid, signal.SIGKILL)
    except (ProcessLookupError, PermissionError):
        pass


# The process groups of the cases running now. LOCK is held while a case
# starts, so a stop never misses a group that is just being made. Only the pool's
# threads and the signal handler, in the main thread, take it. It is reentrant so
# that main-thread code that took it one day couldn't hang the handler.
RUNNING = set()
LOCK = threading.RLock()
STOPPING = threading.Event()
# Held to print one case's lines, so two threads' lines never mix.
PRINTING = threading.Lock()


class Stopped(Exception):
    """The runner was signalled before this case started, or while its output
    was still held open. Nobody reads the case's result any more."""


def stop_on_signal(signum, _frame):
    """TERM or INT: kill every running case's group, then exit 128+signal.

    On its way out SystemExit waits for the threads running execute(), so each
    case's scratch directory is removed too. A second signal is ignored: it
    would cut that removal short. Inside a HeldExit block the exit comes at the
    block's end. This doesn't flush standard output, since the signal can land
    in the middle of a write, where Python refuses a flush; the exit flushes
    what is left.
    """
    signal.signal(signal.SIGTERM, signal.SIG_IGN)
    signal.signal(signal.SIGINT, signal.SIG_IGN)
    with LOCK:
        STOPPING.set()
        for pgid in list(RUNNING):
            kill_group(pgid)
    HeldExit.status = 128 + signum
    if not HeldExit.holding:
        raise SystemExit(HeldExit.status)


class HeldExit:
    """A block of the main thread that a stop's exit waits for.

    The pool's own code takes and gives back locks its threads need too. An
    exit raised in the middle of that can leave one held, and the clean-up then
    waits for those threads for good, or it can turn into a RuntimeError and
    exit 1. The cases are killed at once all the same. Nothing in such a block
    may wait longer than WAKE. For the main thread only, and never nested.
    """

    holding = False
    status = None

    def __enter__(self):
        HeldExit.holding = True

    def __exit__(self, *_exc):
        HeldExit.holding = False
        if HeldExit.status is not None:
            raise SystemExit(HeldExit.status)


class Turns:
    """Which cases may run beside each other. One marked `alone` starts only
    when no other case is running, and no other starts until it has ended.

    Cases start in the order they ask, so none starts past an alone case that
    waits, and that one is held up by the cases already running and no others.
    For the pool's threads only: the main thread must never wait here, since
    the signal handler runs in it. The wait needs no look at a stop: that kills
    the cases running, their turns end, and execute() starts none after them.
    """

    def __init__(self):
        self.changed = threading.Condition()
        self.asked = []
        self.running = 0
        self.alone = False

    @contextlib.contextmanager
    def turn(self, alone):
        """A block that runs in the case's turn."""
        me = object()
        with self.changed:
            self.asked.append(me)
            self.changed.wait_for(lambda: self.asked[0] is me and not self.alone
                                  and not (alone and self.running))
            self.asked.pop(0)
            self.running += 1
            self.alone = alone
            self.changed.notify_all()
        try:
            yield
        finally:
            with self.changed:
                self.running -= 1
                self.alone = False
                self.changed.notify_all()


TURNS = Turns()


class CasePool(ThreadPoolExecutor):
    """The threads that run the cases. The main thread runs none itself, not
    even one at a time: the handler's exit would come between starting a case
    and noting its group in RUNNING, and leave the case running."""

    def __init__(self, jobs):
        super().__init__(max_workers=jobs)
        self.given = []

    def submit(self, *args):
        with HeldExit():
            self.given.append(super().submit(*args))
        return self.given[-1]

    def shutdown(self, *args, **kwargs):
        """Wait for every case given out, then for the threads. Cases still run
        here when printing a result failed, and a stop must still end them."""
        try:
            while True:
                with HeldExit():
                    if not wait(self.given, timeout=WAKE).not_done:
                        break
        finally:
            # Short: every case has ended, or a stop has killed it.
            with HeldExit():
                super().shutdown(*args, **kwargs)


def result_of(future):
    """future.result(), in a wait that hears a stop."""
    while True:
        with HeldExit():
            try:
                return future.result(timeout=WAKE)
            except NotDoneYet:
                # A case that ended with this error raised it too.
                if future.done():
                    return future.result()


def ended(thread, deadline):
    """Whether thread ended by the deadline. A stop ends the wait too: a case's
    command in a process group of its own outlives the kill, and can hold the
    output open for as long as it runs."""
    while thread.is_alive() and not STOPPING.is_set():
        left = deadline - time.monotonic()
        if left <= 0:
            break
        thread.join(min(left, WAKE))
    return not thread.is_alive()


def execute(argv, timeout):
    """Run one case. Returns (passed, status line, output text)."""
    scratch = tempfile.mkdtemp(prefix="script-case.")
    try:
        env = closed_environment(scratch)
        try:
            with LOCK:
                if STOPPING.is_set():
                    raise Stopped()
                proc = subprocess.Popen(argv, cwd=ROOT, env=env, stdin=subprocess.DEVNULL,
                                        stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                        start_new_session=True)
                RUNNING.add(proc.pid)
        except OSError as exc:
            return False, "could not start: %s" % exc.strerror, ""
        buf = bytearray()

        def reader():
            while True:
                chunk = proc.stdout.read1(65536) if hasattr(proc.stdout, "read1") \
                    else proc.stdout.read(65536)
                if not chunk:
                    break
                buf.extend(chunk)
                if len(buf) > 2 * OUTPUT_KEEP:
                    del buf[:len(buf) - OUTPUT_KEEP]

        thread = threading.Thread(target=reader, daemon=True)
        thread.start()
        deadline = time.monotonic() + timeout
        timed_out = False
        lingering = False
        try:
            proc.wait(timeout=timeout)
        except subprocess.TimeoutExpired:
            timed_out = True
        if not timed_out:
            # The case exited; a process it left running still holds the
            # output open, and gets what is left of the timeout.
            if not ended(thread, deadline):
                timed_out = lingering = True
        kill_group(proc.pid)
        with LOCK:
            RUNNING.discard(proc.pid)
        proc.wait()
        if ended(thread, time.monotonic() + 5):
            proc.stdout.close()  # It would wait for a reader still at it.
        elif STOPPING.is_set():
            raise Stopped()
        text = strip_controls(bytes(buf[-OUTPUT_KEEP:]).decode("utf-8", "replace"))
        if timed_out:
            status = "timed out after %ss" % _seconds(timeout)
            if lingering:
                status += " (it exited, but a process it started kept running)"
            return False, status, text
        if proc.returncode != 0:
            return False, "exited %d" % proc.returncode, text
        return True, "exited 0", text
    finally:
        shutil.rmtree(scratch, ignore_errors=True)


def _seconds(value):
    return int(value) if float(value).is_integer() else value


def scenario_set(script_cases):
    """The digest over the script cases. A case with an id keeps the line it
    always had, so stored digests still match. `name:` starts no JSON value, so
    a name never gives the line of an id."""
    def key(case):
        if case.get("id") is None:
            return "name:" + json.dumps(case.get("name"))
        return json.dumps(case["id"])
    lines = ["%s\t%s" % (key(c), c.get("run")) for c in script_cases]
    return "sha256:" + hashlib.sha256("\n".join(lines).encode("utf-8")).hexdigest()


def load_suite(skill):
    """A skill's evals.json, an object with an `evals` list."""
    path = os.path.join(ROOT, "skills", skill, "evals", "evals.json")
    try:
        with open(path, encoding="utf-8") as fh:
            data = json.load(fh)
    except OSError as exc:
        raise UsageError("cannot read %s: %s" % (path, exc.strerror))
    except ValueError as exc:
        raise UsageError("%s: invalid JSON: %s" % (path, exc))
    evals = data.get("evals") if isinstance(data, dict) else None
    if not isinstance(evals, list):
        raise UsageError("%s: no `evals` list" % path)
    return data


def load_cases(skill):
    return load_suite(skill)["evals"]


# Text that hands work to another skill, `%(others)s` being the skills it may
# name. A suggestion to a person ("use `/prd` instead") is not one, so the verbs
# are those of starting a skill; the past tense tells how this skill was reached.
# A bare name counts only before the word "skill": `plan` is also a plain word.
_VERB = (r"\b(?:(?:invok|dispatch|delegat|fir)(?:e|es|ing)?|(?:start|launch|spawn|call|run)s?"
         r"|(?:hands?|delegat(?:e|es|ing)) (?:[a-z]+ ){0,3}to)(?:\s+to)?(?:\s+the)?\s+")
_NAMED = r"(?:%(others)s)(?![A-Za-z0-9-])"
STARTS = "|".join((
    _VERB + r"`?(?:/(?:shirabe:)?|shirabe:)" + _NAMED,       # invoke the `/prd` skill
    _VERB + r"[`\"']?" + _NAMED + r"[`\"']?\s+skill\b",      # invoke the prd skill
    r"\bskill\s+tool\b[^.]{0,80}?[`\"'](?:/?shirabe:|/)?" + _NAMED,  # the Skill tool with skill `prd`
    r"\bskill\(\s*(?:skill\s*[=:]\s*)?[`\"'](?:shirabe:)?" + _NAMED,  # Skill(skill="shirabe:prd")
))
CONTEXT_ADD = r"\bkoto\s+context\s+add\s+"


def handoff_marks(skill, root=ROOT):
    """What in a skill hands work to another one, each mark with its place.

    Read from the skill's templates (the shape check's handoff_sources()), its
    rows in HANDOFF_ROUTES, and its Markdown outside evals/: text that starts
    another skill, a context key written into another skill's session or under
    chain/, a dispatch note, and the discard commit a parent skill reads. It
    errs towards finding one: a skill refused an exemption can still have a
    script case.
    """
    skill_dir = os.path.join(root, "skills", skill)
    marks = []
    # Loaded here, not at the top: only an exemption needs it, and the shape
    # check loads this file in turn.
    path = os.path.join(os.path.dirname(os.path.realpath(__file__)), "check-evals-shape.py")
    spec = importlib.util.spec_from_file_location("check_evals_shape", path)
    shape = importlib.util.module_from_spec(spec)
    sys.dont_write_bytecode = True
    spec.loader.exec_module(shape)
    literal, templated = shape.handoff_sources(skill_dir, root)
    for target in sorted(literal):
        if target != skill:
            marks.extend(literal[target])
    marks.extend(where for _leg, where in templated)

    try:
        with open(os.path.join(root, HANDOFF_ROUTES), encoding="utf-8") as fh:
            if any(line.split("\t")[0] == skill for line in fh):
                marks.append("a row in %s" % HANDOFF_ROUTES)
    except FileNotFoundError:
        pass

    others = "|".join(re.escape(n) for n in sorted(os.listdir(os.path.join(root, "skills")))
                      if n != skill and os.path.isdir(os.path.join(root, "skills", n)))
    rules = [
        (CONTEXT_ADD + r"\S+\s+`?chain/", "a chain/ context key it writes"),
        (r"\bdispatch\s+write\b", "a `dispatch write` note"),
        (r"\bdocs\(%s\):\s+discard\b" % re.escape(skill), "the discard commit a parent skill reads"),
    ]
    if others:
        rules += [
            (STARTS % {"others": others}, "text that starts another skill"),
            (CONTEXT_ADD + r"(?:%s)-" % others, "a context key written into another skill's session"),
        ]
    for folder, dirs, files in os.walk(skill_dir):
        dirs[:] = sorted(d for d in dirs if d != "evals")
        for name in sorted(files):
            if not name.endswith(".md") or name.endswith(".mermaid.md"):
                continue
            path = os.path.join(folder, name)
            with open(path, encoding="utf-8", errors="replace") as fh:
                text = fh.read()
            for pattern, what in rules:
                found = re.search(pattern, text, re.IGNORECASE)
                if found:
                    marks.append("%s (%s:%d)" % (what, os.path.relpath(path, root),
                                                 text.count("\n", 0, found.start()) + 1))
    return marks


def coverage(skill, suite, root=ROOT):
    """("covered", None), ("exempt", reason) or ("uncovered", why)."""
    has_case = any(is_script_case(c) for c in suite["evals"])
    if EXEMPTION not in suite:
        if has_case:
            return "covered", None
        return "uncovered", ("no script case and no exemption; add a `\"grader\": \"script\"` case "
                             "to its evals.json, or a `%s` with the reason when it hands work to "
                             "no other skill" % EXEMPTION)
    refused = "its exemption is refused: "
    reason = suite[EXEMPTION]
    # One line, whatever the file holds.
    reason = " ".join(strip_controls(reason).split()) if isinstance(reason, str) else ""
    if not reason:
        return "uncovered", refused + "`%s` states no reason" % EXEMPTION
    if has_case:
        return "uncovered", refused + "the skill has a script case; remove `%s`" % EXEMPTION
    marks = handoff_marks(skill, root)
    if marks:
        return "uncovered", ("%sthe skill hands work to another one: %s; give it a script case"
                             % (refused, "; ".join(marks)))
    return "exempt", reason


def print_coverage(skill, state, detail):
    """Print the skill's coverage line, if it has one; True unless uncovered."""
    if state == "exempt":
        print("exempt: %s: %s" % (skill, detail))
    elif state == "uncovered":
        print("UNCOVERED %s: %s" % (skill, detail))
    return state != "uncovered"


def judge_case(case, index):
    """Run one script case; return its summary result and the lines to print."""
    result = recorded(case)
    argv, problem = containment(case.get("run"), index)
    timeout = DEFAULT_TIMEOUT
    if argv is not None:
        problem = entry_problem(case)
    if argv is not None and problem is None:
        timeout, problem = case_timeout(case)
    if problem is not None:
        passed, status, text = False, "refused: " + problem, ""
    else:
        passed, status, text = execute(argv, timeout)
    if passed:
        result["verdict"] = "pass"
        lines = ["PASS %s" % number_and_name(case)]
        figures = [line for line in text.split("\n") if line.startswith(FIGURE)]
        lines.extend("    " + line for line in figures[-REASON_LINES:])
    else:
        output = tail_lines(text)
        result["verdict"] = "fail"
        result["reason"] = "\n".join([status] + output)
        lines = ["FAIL %s: %s" % (number_and_name(case), status)]
        lines.extend("    " + line for line in output)
    return result, lines


def clocked_case(case, index):
    """judge_case, and the seconds it took, for a case --all runs beside others.
    --for has timed_case(), which also writes the time to its times file and
    heeds its stop file. The time is the case's own, without the wait for its turn."""
    with TURNS.turn(case.get("alone") is True):
        started = time.monotonic()
        result, lines = judge_case(case, index)
        return result, lines, time.monotonic() - started


def run_case(skill, case, index, pool, future=None):
    """Run one script case in pool; print its lines; return its summary result
    and whether it ran.

    future is the case's clocked_case() when several run at once: its result
    is waited for here, and its time goes to standard error. One that is
    missing or raised gave the case no verdict, so it is a failed case, named
    like any other, and the cases after it still print.
    """
    ran = True
    took = None
    if future is None:
        result, lines = result_of(pool.submit(judge_case, case, index))
    else:
        try:
            result, lines, took = result_of(future)
        except Exception as exc:  # Whatever it was, the case has no verdict.
            ran = False
            result, lines = no_result(case, "%s: %s" % (type(exc).__name__, exc))
    print("\n".join(lines))
    sys.stdout.flush()
    if took is not None:
        sys.stderr.write("script-cases: took %s %s: %.1f s\n"
                         % (skill, number_and_name(case), took))
        sys.stderr.flush()
    return result, ran


def never_queued():
    """A future for a case the pool was never given."""
    future = Future()
    future.set_exception(LookupError("the case was never started"))
    return future


def no_result(case, why):
    """judge_case()'s answer for a case that ended with no verdict."""
    status = "did not run: " + label(why)
    return (dict(recorded(case), verdict="fail", reason=status),
            ["FAIL %s: %s" % (number_and_name(case), status)])


def timed_case(skill, case, index, times_fd, stop_file):
    """judge_case, with the case's time written to times_fd as it ends.

    Not for a case that ended once a stop was on: the stop may have ended it.
    Standard output has a line as the case starts and the same one as it ends.
    The case waits for its turn first, before the line that says it started.
    """
    with TURNS.turn(case.get("alone") is True):
        return case_in_turn(skill, case, index, times_fd, stop_file)


def case_in_turn(skill, case, index, times_fd, stop_file):
    """timed_case(), once the case has its turn."""
    named = "%s %s" % (skill, number_and_name(case))
    if times_fd is not None:
        with PRINTING:
            sys.stdout.write("script case started: %s\n" % named)
            sys.stdout.flush()
    started = time.monotonic()
    result, lines = judge_case(case, index)
    stopping = STOPPING.is_set() or (stop_file is not None and os.path.exists(stop_file))
    if times_fd is not None and not stopping:
        line = "script case ended: %s: %s, %.1f s\n" % (
            named, result["verdict"], time.monotonic() - started)
        try:
            os.write(times_fd, line.encode("utf-8", "replace"))
        except OSError:
            pass  # The times are a report; a closed reader fails no case.
        with PRINTING:
            sys.stdout.write(line)
            sys.stdout.flush()
    return result, lines


def is_script_case(case):
    return isinstance(case, dict) and case.get("grader") == "script"


def is_description(case):
    return isinstance(case, dict) and case.get("grader") == DESCRIPTION


def select_for(skill):
    """--for <skill>: [(skill name, [script case, ...]), ...], own cases first.

    Skills without an evals.json have no cases; any other unreadable file
    raises UsageError.
    """
    skills_dir = os.path.join(ROOT, "skills")
    others = sorted(n for n in os.listdir(skills_dir)
                    if n != skill and os.path.isfile(os.path.join(skills_dir, n, "evals", "evals.json")))
    selected = []
    if os.path.isfile(os.path.join(skills_dir, skill, "evals", "evals.json")):
        own = [c for c in load_cases(skill) if is_script_case(c)]
        if own:
            selected.append((skill, own))
    for other in others:
        cases = [c for c in load_cases(other) if is_script_case(c) and c.get("handoff") == skill]
        if cases:
            selected.append((other, cases))
    return selected


def run_for(skill, listing, jobs=1, times_fd=None, stop_file=None):
    """--for <skill>, run or listed; returns the exit code."""
    try:
        if not os.path.isdir(os.path.join(ROOT, "skills", skill)):
            raise UsageError("--for %s: skills/%s is not a directory" % (skill, skill))
        selected = select_for(skill)
        # A skill with no evals.json has nothing to judge: the shape check and
        # check-evals-exist.sh say whether it may go without.
        own = os.path.join(ROOT, "skills", skill, "evals", "evals.json")
        state, detail = coverage(skill, load_suite(skill)) if os.path.isfile(own) else (None, None)
    except (UsageError, OSError) as exc:
        sys.stderr.write("script-cases: %s\n" % (exc.args[0] if isinstance(exc, UsageError) else exc))
        return 2
    if listing:
        for name, cases in selected:
            for case in cases:
                print("%s %s" % (name, number_and_name(case)))
        return 0
    index = {}
    if selected:
        if shutil.which("git") is None:
            sys.stderr.write("script-cases: git not found; it is needed to check that a case's "
                             "script is tracked\n")
            return 3
        try:
            index = tracked_files()
        except UsageError as exc:
            sys.stderr.write("script-cases: %s\n" % exc.args[0])
            return 2
    if selected:
        resolve_shirabe()
    if not selected:
        print("no case ran: %s: no script case of its own and none hands off to it" % skill)
        print("script cases: no case touches %s" % skill)
        return 0 if print_coverage(skill, state, detail) else 1
    passed = run = 0
    # Leaving the block waits for the threads. On a stop the running cases'
    # groups are already killed and execute() starts no other, so that is short.
    with CasePool(jobs) as pool:
        started = [(name, [pool.submit(timed_case, name, case, index, times_fd, stop_file)
                           for case in cases])
                   for name, cases in selected]
        for name, futures in started:
            with PRINTING:
                print("== %s" % name)
                sys.stdout.flush()
            for future in futures:
                result, lines = result_of(future)
                with PRINTING:
                    print("\n".join(lines))
                    sys.stdout.flush()
                run += 1
                if result["verdict"] == "pass":
                    passed += 1
    covered = print_coverage(skill, state, detail)
    print("script cases: %d of %d passed" % (passed, run))
    return 0 if passed == run and covered else 1


def run_coverage(skill):
    """--coverage <skill>: print its one line; return the exit code."""
    try:
        state, detail = coverage(skill, load_suite(skill))
    except (UsageError, OSError) as exc:
        sys.stderr.write("script-cases: %s\n" % (exc.args[0] if isinstance(exc, UsageError) else exc))
        return 2
    if state == "covered":
        print("covered: %s" % skill)
    return 0 if print_coverage(skill, state, detail) else 1


def in_scenario(case, scenario):
    return scenario is None or (case.get("name") if isinstance(case, dict) else None) in scenario


def run_skill(skill, suite, index, scenario, pool, futures=None):
    """Run one skill's cases in pool; print their lines; return its summary entry.

    futures, when several cases run at once, holds each script case's
    clocked_case() by its position in the file.
    """
    evals = suite["evals"]
    state, detail = coverage(skill, suite)
    selected = []
    for position, case in enumerate(evals):
        if in_scenario(case, scenario):
            selected.append((position, case))
    script_cases = [c for _, c in selected if is_script_case(c)]
    # cases_run counts every script case with a verdict, one that never started
    # included; ran leaves that one out, and main() takes it off the entry.
    entry = {"cases_run": 0, "cases_passed": 0, "pass_rate": None,
             "assertions": {"passed": 0, "graded": 0},
             "scenario_set": scenario_set(script_cases),
             "uncovered": state == "uncovered",
             "cases": [], "refused": [], "ran": 0}
    if state == "exempt":
        entry["exempt"] = detail
    described = 0
    for position, case in selected:
        if not isinstance(case, dict):
            print("REFUSED #%d ?: not a JSON object; %s" % (position + 1, GRADED_REFUSAL))
            entry["refused"].append({"id": None, "name": None})
            continue
        if is_description(case):
            # Prose about a behaviour, never run and never counted.
            print("DESCRIBED %s" % number_and_name(case))
            described += 1
            continue
        if case.get("grader") != "script":
            print("REFUSED %s: %s" % (number_and_name(case), GRADED_REFUSAL))
            entry["refused"].append(recorded(case))
            continue
        entry["cases_run"] += 1
        future = None if futures is None else futures.get(position) or never_queued()
        result, ran = run_case(skill, case, index, pool, future)
        entry["ran"] += ran
        if result["verdict"] == "pass":
            entry["cases_passed"] += 1
        entry["cases"].append(result)
    if described:
        print("described: %d description case%s listed; %s"
              % (described, "" if described == 1 else "s", GRADED_REFUSAL))
    print_coverage(skill, state, detail)
    run = entry["cases_run"]
    entry["assertions"] = {"passed": entry["cases_passed"], "graded": run}
    if run:
        entry["pass_rate"] = entry["cases_passed"] / run
    else:
        entry["no_case_why"] = no_case_why(selected, described, scenario is not None)
    return entry


def no_case_why(selected, described, narrowed):
    """Why a selection ran no script case, for the `no case ran:` line."""
    if not selected:
        return "no case matched the selection"
    if described == len(selected):
        return ("the selection holds only description cases" if narrowed
                else "only description cases")
    refused = len(selected) - described
    return ("no script case in the selection (%d description, %d refused)"
            % (described, refused))


def parse(argv):
    """Returns (target, summary, scenario, for_skill, listing, jobs, times_fd,
    stop_file);
    --coverage <skill> has "--coverage" as its target and the skill as
    for_skill."""
    if argv[:1] == ["--coverage"]:
        if len(argv) != 2 or not ARG.fullmatch(argv[1]):
            raise UsageError("--coverage takes one skill name and nothing else")
        return "--coverage", None, None, argv[1], False, 1, None, None
    target, summary, scenario, for_skill, listing = None, None, None, None, False
    jobs, times_fd, stop_file = None, None, None
    i = 0
    while i < len(argv):
        arg = argv[i]
        if arg in ("--summary-out", "--scenario", "--for", "--jobs", "--times-fd", "--stop-file"):
            if i + 1 >= len(argv) or argv[i + 1] == "":
                raise UsageError("%s needs a value" % arg)
            value = argv[i + 1]
            i += 2
        elif (arg.startswith("--summary-out=") or arg.startswith("--scenario=")
              or arg.startswith("--for=")):
            arg, _, value = arg.partition("=")
            if value == "":
                raise UsageError("%s needs a value" % arg)
            i += 1
        elif arg in ("-h", "--help"):
            raise UsageError(None)
        elif arg == "--list":
            listing = True
            i += 1
            continue
        elif arg == "--all" or not arg.startswith("-"):
            if target is not None:
                raise UsageError("name one skill, or --all")
            target = arg
            i += 1
            continue
        else:
            raise UsageError("unknown option %r" % arg)
        if arg == "--summary-out":
            summary = value
        elif arg == "--jobs":
            if not re.fullmatch(r"[1-9][0-9]?", value):
                raise UsageError("--jobs must be a whole number from 1 to 99")
            jobs = int(value)
        elif arg == "--times-fd":
            if not re.fullmatch(r"[0-9]{1,3}", value):
                raise UsageError("--times-fd must be the number of an open file descriptor")
            times_fd = int(value)
        elif arg == "--stop-file":
            stop_file = value
        elif arg == "--for":
            if for_skill is not None:
                raise UsageError("--for names one skill; give it once")
            for_skill = value
        else:
            scenario = {n for n in value.split(",") if n}
    if for_skill is not None:
        if target is not None:
            raise UsageError("--for selects the cases itself; it takes no skill name or --all")
        if scenario is not None:
            raise UsageError("--for runs every case it selects; it takes no --scenario")
        if summary is not None:
            raise UsageError("--for writes no summary; it takes no --summary-out")
        if not ARG.fullmatch(for_skill):
            raise UsageError("skill name %r does not match [A-Za-z0-9][A-Za-z0-9._-]*" % for_skill)
        return None, None, None, for_skill, listing, jobs or 1, times_fd, stop_file
    if listing:
        raise UsageError("--list lists what --for selects; use it with --for")
    if times_fd is not None or stop_file is not None:
        raise UsageError("--times-fd and --stop-file go with --for only")
    if jobs is not None and target != "--all":
        raise UsageError("--jobs goes with --for or --all only")
    if target is None:
        raise UsageError("name one skill, or --all")
    if target == "--all" and scenario is not None:
        raise UsageError("--scenario names cases in one skill; use it with a skill name, not --all")
    if target != "--all" and not ARG.fullmatch(target):
        raise UsageError("skill name %r does not match [A-Za-z0-9][A-Za-z0-9._-]*" % target)
    return target, summary, scenario, None, False, jobs or 1, None, None


USAGE = ("usage: script-cases.py <skill> [--scenario <a,b,...>] [--summary-out <file>]\n"
         "       script-cases.py --all [--jobs <n>] [--summary-out <file>]\n"
         "       script-cases.py --for <skill> [--list] [--jobs <n>] [--times-fd <fd>]\n"
         "                       [--stop-file <path>]\n"
         "       script-cases.py --coverage <skill>\n")


def main(argv):
    try:
        target, summary_path, scenario, for_skill, listing, jobs, times_fd, stop_file = parse(argv[1:])
    except UsageError as exc:
        if exc.args[0]:
            sys.stderr.write("script-cases: %s\n" % exc.args[0])
        sys.stderr.write(USAGE)
        return 2
    signal.signal(signal.SIGTERM, stop_on_signal)
    signal.signal(signal.SIGINT, stop_on_signal)
    if target == "--coverage":
        return run_coverage(for_skill)
    if for_skill is not None:
        return run_for(for_skill, listing, jobs, times_fd, stop_file)
    if shutil.which("git") is None:
        sys.stderr.write("script-cases: git not found; it is needed to check that a case's "
                         "script is tracked\n")
        return 3
    skills_dir = os.path.join(ROOT, "skills")
    try:
        if target == "--all":
            skills = sorted(n for n in os.listdir(skills_dir)
                            if os.path.isfile(os.path.join(skills_dir, n, "evals", "evals.json")))
        else:
            if not os.path.isfile(os.path.join(skills_dir, target, "evals", "evals.json")):
                raise UsageError("skills/%s/evals/evals.json does not exist" % target)
            skills = [target]
        index = tracked_files()
        loaded = [(skill, load_suite(skill)) for skill in skills]
    except (UsageError, OSError) as exc:
        sys.stderr.write("script-cases: %s\n" % (exc.args[0] if isinstance(exc, UsageError) else exc))
        return 2
    if scenario is not None:
        names = {c.get("name") for c in loaded[0][1]["evals"] if isinstance(c, dict)}
        unknown = sorted(scenario - names)
        if unknown:
            sys.stderr.write("script-cases: no case named %s in skills/%s/evals/evals.json\n"
                             % (", ".join(label(n) for n in unknown), target))
            return 2

    # Counted from the files, apart from the loop that runs the cases, so a case
    # that loop never got to is missed below.
    listed = sum(is_script_case(c) and in_scenario(c, scenario)
                 for _skill, suite in loaded for c in suite["evals"])
    if listed:
        resolve_shirabe()
    summary = {"schema": SCHEMA, "skills": {}}
    passed = ran = uncovered = 0
    why = None
    pool = CasePool(jobs)
    try:
        # With several at once, every case is queued first, in the order its
        # result prints; else run_case() queues each when its turn comes.
        futures = {skill: {position: pool.submit(clocked_case, case, index)
                           for position, case in enumerate(suite["evals"]) if is_script_case(case)}
                   for skill, suite in loaded} if jobs > 1 else {}
        for skill, suite in loaded:
            if target == "--all":
                print("== %s" % skill)
            entry = run_skill(skill, suite, index, scenario, pool, futures.get(skill))
            why = entry.pop("no_case_why", None)
            uncovered += entry["uncovered"]
            summary["skills"][skill] = entry
            passed += entry["cases_passed"]
            ran += entry.pop("ran")
            sys.stdout.flush()
    finally:
        # On a stop this waits for the running cases' threads, as in run_for().
        pool.shutdown()
    if target != "--all" and listed == 0:
        # Advisory: the exit code is the skill's coverage.
        print("no case ran: %s: %s" % (target, why))
    else:
        print("script cases: %d of %d passed" % (passed, listed))
    if target == "--all" or ran != listed:
        print("script cases: %d of %d listed ran" % (ran, listed))
    rc = 0 if passed == ran == listed and not uncovered else 1
    if summary_path is not None:
        try:
            with open(summary_path, "w", encoding="utf-8") as fh:
                json.dump(summary, fh, indent=2, sort_keys=True)
                fh.write("\n")
        except OSError as exc:
            sys.stderr.write("script-cases: could not write %s: %s\n" % (summary_path, exc.strerror))
            return 2
    return rc


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv))
    except ShirabeUnavailable as exc:
        sys.stdout.flush()
        sys.stderr.write("script-cases: refused: %s\n" % exc.args[0])
        sys.exit(2)
