#!/usr/bin/env python3
"""Tests for script-cases.py: how it takes one TERM or one INT (shirabe#3484),
which cases it runs beside each other, how long each may run, and what it
prints of a case that passed (shirabe#3754).

Usage: python3 scripts/lib/script-cases_test.py

Each test runs a copy of the runner in a small tree, except those of the time
limits, which call it as a module. The tests of a stop send it
one signal at a moment they bring about on purpose, so none depends on timing:

  blocked   the main thread is blocked in a wait. The signal goes to another
            thread of the runner, so Python notes it and nothing interrupts the
            wait. A signal that lands just before the main thread blocks leaves
            the same state behind.
  waiting   the pool's code has just given back a lock to wait on it
  handing   the pool's code has just taken its lock, while a case is handed to
            it; the clean-up needs that lock too
  writing   the main thread is in the middle of writing its first line
  ending    the same for the last line, once the pool is closed

A runner with a part of the fix taken out has to miss each of them, so a test
that stopped seeing the fault fails too. Signals go only to processes started
here. scripts/check-skill_test.sh covers stops that reach the runner through
check-skill.sh.

Python 3.9 floor, standard library only; needs git.
"""

import importlib.util
import json
import os
import re
import shlex
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import unittest
import unittest.mock

HERE = os.path.dirname(os.path.realpath(__file__))
RUNNER = os.path.join(HERE, "script-cases.py")

# How long a stopped runner may take before it counts as one that missed the
# stop, and how long that is watched for in a runner that has to miss it.
HEARD = 15
MISSED = 3
# How long the runner may take to reach the moment.
COMES = 60

# Runs the runner in this process and signals it at the moment asked for.
# argv: the moment, the signal, the runner, the runner's own arguments.
DRIVER = r'''
import io, os, runpy, signal, sys, threading, time
from concurrent.futures import ThreadPoolExecutor

moment, signum = sys.argv[1], int(sys.argv[2])
sys.argv = sys.argv[3:]
main = threading.main_thread()
sent = []


def note(text):
    with open("moment", "w") as fh:
        fh.write(text)


def main_stack():
    frame, names = sys._current_frames().get(main.ident), []
    while frame:
        names.append(frame.f_code.co_name)
        frame = frame.f_back
    return names


def blocked():
    """Signal this thread once the main one waits and the files are there."""
    needed = os.environ["STARTED"].split()
    while not (all(os.path.exists(f) for f in needed)
               and {"wait", "communicate"} & set(main_stack())):
        time.sleep(0.01)
    time.sleep(float(os.environ.get("LATER", "0.3")))
    note("sent")
    signal.pthread_kill(threading.get_ident(), signum)


def here(name):
    """Signal the main thread now, the first time it is inside `name`."""
    if threading.get_ident() == main.ident and not sent and name in main_stack():
        sent.append(name)
        note("sent")
        signal.raise_signal(signum)


if moment == "blocked":
    threading.Thread(target=blocked, daemon=True).start()
elif moment == "waiting":
    make = threading.Condition.__init__

    def __init__(self, lock=None):
        make(self, lock)
        give_back = self._release_save

        def _release_save():
            state = give_back()
            here("result")
            return state
        self._release_save = _release_save
    threading.Condition.__init__ = __init__
elif moment in ("writing", "ending"):
    class Output(io.RawIOBase):
        """Standard output, with the signal sent from inside a write."""

        def writable(self):
            return True

        def write(self, data):
            data = bytes(data)
            if not sent and (moment == "writing" or b"script cases:" in data):
                sent.append(moment)
                note("sent")
                signal.raise_signal(signum)
            return os.write(1, data)
    sys.stdout = io.TextIOWrapper(io.BufferedWriter(Output(), 1), write_through=True)
else:
    class Taken:
        """The pool's own lock, with the signal sent once it is taken."""

        def __init__(self, lock):
            self.lock = lock

        def __enter__(self):
            self.lock.acquire()
            here("submit")

        def __exit__(self, *_exc):
            self.lock.release()

    make_pool = ThreadPoolExecutor.__init__

    def __init__(self, *args, **kwargs):
        make_pool(self, *args, **kwargs)
        self._shutdown_lock = Taken(self._shutdown_lock)
    ThreadPoolExecutor.__init__ = __init__
runpy.run_path(sys.argv[0], run_name="__main__")
'''

# Says which process it is, then waits. A stop can kill it at any point, so the
# pid file gets its name only once it is written.
WAITER = """#!/bin/sh
echo $$ > "new.$1"
mv "new.$1" "pid.$1"
exec sleep 120
"""

# A case with a command in a process group of its own, which the kill of the
# case's group doesn't reach. It holds the case's output open.
AWAY = """#!/bin/sh
%s -c 'import os, sys, time
os.setpgid(0, 0)
with open("new." + sys.argv[1], "w") as fh:
    fh.write(str(os.getpid()))
os.rename("new." + sys.argv[1], "away." + sys.argv[1])
time.sleep(120)' "$1" &
""" % shlex.quote(sys.executable)

SIGNALS = (("TERM", signal.SIGTERM, 143), ("INT", signal.SIGINT, 130))


def running(pid):
    """Whether pid is a process that hasn't ended; one not reaped yet has."""
    out = subprocess.run(["ps", "-o", "stat=", "-p", str(pid)], stdout=subprocess.PIPE).stdout
    return out.strip() != b"" and not out.strip().startswith(b"Z")


class OneSignal(unittest.TestCase):
    def setUp(self):
        self.root = tempfile.mkdtemp(prefix="script-cases-test.")
        self.addCleanup(shutil.rmtree, self.root, ignore_errors=True)
        for folder in ("scripts/lib", "scripts/cases", "skills/demo/evals", "tmp"):
            os.makedirs(os.path.join(self.root, folder))
        self.runner = os.path.join(self.root, "scripts", "lib", "script-cases.py")
        shutil.copy(RUNNER, self.runner)
        self.write("driver.py", DRIVER)
        self.write("scripts/cases/waiter.sh", WAITER, 0o755)
        self.write("skills/demo/evals/evals.json", json.dumps({"skill_name": "demo", "evals": [
            {"id": number, "name": name, "grader": "script", "run": "scripts/cases/waiter.sh " + name}
            for number, name in enumerate(("one", "two", "three"), 1)]}))
        subprocess.run(["git", "init", "-q", self.root], check=True)
        subprocess.run(["git", "-C", self.root, "add", "scripts", "skills"], check=True)

    def write(self, name, text, mode=0o644):
        path = os.path.join(self.root, name)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w", encoding="utf-8") as fh:
            fh.write(text)
        os.chmod(path, mode)

    def plant(self, line, instead):
        """Put a fault into this test's copy of the runner."""
        with open(self.runner, encoding="utf-8") as fh:
            text = fh.read()
        self.assertEqual(text.count(line), 1, "the runner has no single %r to change" % line)
        self.write("scripts/lib/script-cases.py", text.replace(line, instead), 0o755)

    def stop(self, moment, signum, args, limit=HEARD, started="", env=None, stdout=subprocess.DEVNULL):
        """One signal at the moment; the runner's exit status, or None when it
        still runs after the limit. Then nothing it started is left running.
        self.left names the cases it left; a command in away.* isn't one."""
        for name in os.listdir(self.root):
            if name == "moment" or name.startswith(("pid.", "away.")):
                os.unlink(os.path.join(self.root, name))
        # What a stop that went wrong left behind isn't the next one's.
        shutil.rmtree(os.path.join(self.root, "tmp"))
        os.mkdir(os.path.join(self.root, "tmp"))
        environment = dict(os.environ, TMPDIR=os.path.join(self.root, "tmp"), STARTED=started,
                           PYTHONDONTWRITEBYTECODE="1", **(env or {}))
        environment.pop("SHIRABE_BIN", None)
        with open(os.path.join(self.root, "stderr"), "wb") as err:
            proc = subprocess.Popen([sys.executable, "driver.py", moment, str(int(signum)), self.runner] + args,
                                    cwd=self.root, env=environment, stdin=subprocess.DEVNULL,
                                    stdout=stdout, stderr=err)
        try:
            limited = time.monotonic() + COMES
            while proc.poll() is None and not os.path.exists(os.path.join(self.root, "moment")):
                self.assertLess(time.monotonic(), limited, "the moment never came")
                time.sleep(0.01)
            self.assertTrue(os.path.exists(os.path.join(self.root, "moment")),
                            "the runner ended before the moment came: %s" % self.stderr())
            try:
                status = proc.wait(limit)
            except subprocess.TimeoutExpired:
                status = None
            self.left = [name for name in sorted(os.listdir(self.root))
                         if name.startswith("pid.") and running(self.pid(name))]
            self.folders = os.listdir(os.path.join(self.root, "tmp"))
            return status
        finally:
            if proc.poll() is None:
                proc.kill()
                proc.wait()
            for name in os.listdir(self.root):
                if name.startswith(("pid.", "away.")) and running(self.pid(name)):
                    os.kill(self.pid(name), signal.SIGKILL)

    def pid(self, name):
        with open(os.path.join(self.root, name), encoding="utf-8") as fh:
            return int(fh.read())

    def stderr(self):
        with open(os.path.join(self.root, "stderr"), encoding="utf-8", errors="replace") as fh:
            return fh.read()

    def ends(self, moment, args, **more):
        for name, signum, status in SIGNALS:
            with self.subTest(moment=moment, signal=name, args=args):
                ended = self.stop(moment, signum, args, **more)
                self.assertIsNotNone(ended, "the signal can go unheard: still running %d s later" % HEARD)
                self.assertEqual(ended, status, self.stderr())
                self.assertEqual((self.left, self.folders), ([], []),
                                 "a case or its folder was left behind")

    def misses(self, moment, args, **more):
        """With the fault planted, neither signal ends the runner as it should.
        One that comes while the main thread is blocked doesn't end it at all."""
        for name, signum, status in SIGNALS:
            with self.subTest(moment=moment, signal=name, args=args):
                ended = self.stop(moment, signum, args, limit=MISSED, **more)
                self.assertNotEqual(ended, status, "the planted fault wasn't noticed")
                if moment == "blocked":
                    self.assertIsNone(ended, self.stderr())

    # Every way the runner has of running cases, and the cases each starts at once.
    WAYS = ((["--for", "demo", "--jobs", "2"], "pid.one pid.two"),
            (["--for", "demo"], "pid.one"),
            (["demo"], "pid.one"),
            (["--all"], "pid.one"),
            (["--all", "--jobs", "2"], "pid.one pid.two"))
    FOR = WAYS[0][0]

    def test_a_stop_while_the_main_thread_is_blocked(self):
        for args, started in self.WAYS:
            self.ends("blocked", args, started=started)

    def test_a_wait_that_does_not_wake_misses_it(self):
        self.plant("return future.result(timeout=WAKE)", "return future.result()")
        self.misses("blocked", self.FOR, started="pid.one pid.two")

    def test_a_stop_inside_the_code_that_waits(self):
        for args, _started in self.WAYS:
            self.ends("waiting", args)

    def test_a_stop_while_a_case_is_handed_to_the_pool(self):
        for args, _started in self.WAYS:
            self.ends("handing", args)

    def quick(self):
        self.write("scripts/cases/waiter.sh", "#!/bin/sh\nexit 0\n", 0o755)

    def test_a_stop_in_the_middle_of_a_write(self):
        self.quick()
        for args, _started in self.WAYS:
            self.ends("writing", args)
            self.ends("ending", args)

    def test_a_handler_that_flushes_goes_wrong(self):
        self.quick()
        self.plant("    if not HeldExit.holding:\n", "    if not HeldExit.holding:\n        sys.stdout.flush()\n")
        self.misses("ending", self.FOR)

    def test_an_exit_raised_inside_the_pools_code_goes_wrong(self):
        self.plant("        HeldExit.holding = True\n", "        pass\n")
        self.plant("        if HeldExit.status is not None:\n", "        if False:\n")
        self.misses("waiting", self.FOR)
        self.misses("handing", self.FOR)

    # The case waits for that command, or has ended before it.
    HELD = (AWAY + "wait\n", AWAY)

    def test_a_stop_while_a_case_s_output_is_held_open(self):
        for text in self.HELD:
            self.write("scripts/cases/waiter.sh", text, 0o755)
            for args, started in self.WAYS:
                self.ends("blocked", args, started=started.replace("pid.", "away."))

    def test_a_stop_after_a_case_that_timed_out_and_left_its_output_open(self):
        # Its command still holds the output when the case is killed after a
        # second; the runner gives the output five more.
        self.write("scripts/cases/waiter.sh", self.HELD[0], 0o755)
        self.write("skills/demo/evals/evals.json", json.dumps({"skill_name": "demo", "evals": [
            {"id": 1, "name": "one", "grader": "script", "run": "scripts/cases/waiter.sh one", "timeout": 1}]}))
        self.ends("blocked", ["demo"], started="away.one", env={"LATER": "1.5"}, limit=2)

    def test_a_wait_for_the_output_that_ignores_a_stop_misses_it(self):
        self.plant("while thread.is_alive() and not STOPPING.is_set():", "while thread.is_alive():")
        for text in self.HELD:
            self.write("scripts/cases/waiter.sh", text, 0o755)
            self.misses("blocked", self.FOR, started="away.one away.two")

    def leaving(self, check, limit):
        # Nobody reads the output, so printing the first line fails, and the
        # runner waits for its cases on the way out.
        read, write = os.pipe()
        os.close(read)
        try:
            for name, signum, status in SIGNALS:
                with self.subTest(signal=name):
                    check(self.stop("blocked", signum, self.FOR, started="pid.one pid.two", stdout=write,
                                    limit=limit), status)
        finally:
            os.close(write)

    def test_a_stop_while_the_runner_waits_on_its_way_out(self):
        def ended(got, status):
            # 120 is Python's own, when its last flush can't write either.
            self.assertIn(got, (status, 120), self.stderr())
            self.assertEqual((self.left, self.folders), ([], []))
        self.leaving(ended, HEARD)

    def test_a_way_out_that_does_not_wake_misses_it(self):
        self.plant("wait(self.given, timeout=WAKE)", "wait(self.given)")
        self.leaving(lambda got, _status: self.assertIsNone(got), MISSED)

    def building(self):
        self.write("crates/shirabe/Cargo.toml", "")
        self.write("bin/cargo", WAITER.replace("$1", "cargo"), 0o755)
        return {"started": "pid.cargo",
                "env": {"PATH": os.path.join(self.root, "bin") + os.pathsep + os.environ["PATH"]}}

    def test_a_stop_while_shirabe_is_built(self):
        self.ends("blocked", self.FOR, **self.building())

    def test_a_build_that_does_not_wake_misses_it(self):
        self.plant("proc.communicate(timeout=WAKE)", "proc.communicate()")
        self.misses("blocked", self.FOR, **self.building())

    def test_a_stop_while_cases_wait_for_their_turn(self):
        # `two` runs alone: it waits for `one`, or `one` and `three` for it.
        for order, first in (("one", "two", "three"), "one"), (("two", "one", "three"), "two"):
            self.write("skills/demo/evals/evals.json", json.dumps({"skill_name": "demo", "evals": [
                {"name": name, "grader": "script", "run": "scripts/cases/waiter.sh " + name, "alone": name == "two"}
                for name in order]}))
            for args in ["--for", "demo", "--jobs", "3"], ["--all", "--jobs", "3"]:
                self.ends("blocked", args, started="pid." + first)


# Notes its start and its end. One that isn't alone waits for the other of its
# pair to have started, for ten seconds at most, so a run that starts only one
# case at a time leaves a different log.
NOTES = """#!/bin/sh
echo "start $1" >> log
case "$1" in
    a1) other=a2 ;; a2) other=a1 ;; b1) other=b2 ;; b2) other=b1 ;; *) other= ;;
esac
if [ -n "$other" ]; then
    n=0
    until grep -q "^start $other$" log || [ "$n" -ge 100 ]; do sleep 0.1; n=$((n + 1)); done
else
    sleep 0.7
fi
echo "end $1" >> log
"""


class SmallTree(unittest.TestCase):
    """A tree with one skill, whose cases a test gives."""

    write = OneSignal.write

    def setUp(self):
        self.root = tempfile.mkdtemp(prefix="script-cases-test.")
        self.addCleanup(shutil.rmtree, self.root, ignore_errors=True)
        self.runner = os.path.join(self.root, "scripts", "lib", "script-cases.py")
        os.makedirs(os.path.dirname(self.runner))
        shutil.copy(RUNNER, self.runner)
        self.write("scripts/cases/notes.sh", NOTES, 0o755)
        subprocess.run(["git", "init", "-q", self.root], check=True)
        subprocess.run(["git", "-C", self.root, "add", "scripts"], check=True)

    def run_cases(self, cases, args):
        """Run a skill with these cases; the exit status, the output, and the
        lines the cases noted."""
        self.write("skills/demo/evals/evals.json", json.dumps({"skill_name": "demo", "evals": cases}))
        self.write("log", "")
        environment = dict(os.environ, PYTHONDONTWRITEBYTECODE="1")
        environment.pop("SHIRABE_BIN", None)
        proc = subprocess.run([sys.executable, self.runner] + args, cwd=self.root, env=environment,
                              stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                              text=True, timeout=COMES)
        with open(os.path.join(self.root, "log"), encoding="utf-8") as fh:
            return proc.returncode, proc.stdout, fh.read().splitlines()

    @staticmethod
    def case(name, **more):
        return dict({"name": name, "grader": "script", "run": "scripts/cases/notes.sh " + name}, **more)


class CasesAlone(SmallTree):
    """A case whose entry says `"alone": true` (shirabe#3754)."""

    def test_it_runs_with_no_other_case(self):
        orders = (["a1", "a2", "x", "b1", "b2"], ["x", "a1", "a2", "b1", "b2"],
                  ["a1", "a2", "b1", "b2", "x"], ["a1", "a2", "x", "y", "b1", "b2"])
        for way in ["--for", "demo"], ["--all"]:
            for jobs in 2, 3, 9:
                for order in orders:
                    with self.subTest(way=way, jobs=jobs, order=order):
                        cases = [self.case(name, **({"alone": True} if name in "xy" else {})) for name in order]
                        status, out, log = self.run_cases(cases, way + ["--jobs", str(jobs)])
                        self.assertEqual(status, 0, out)
                        self.assertEqual(sorted(log), sorted("%s %s" % (what, name) for name in order
                                                             for what in ("start", "end")))
                        going = set()
                        for line in log:
                            what, name = line.split()
                            if what == "end":
                                going.remove(name)
                                continue
                            self.assertFalse(
                                going if name in "xy" else going & {"x", "y"},
                                "a case that runs alone may start only when no other case is running, and no "
                                "other starts until it has ended: %s" % ", ".join(log))
                            going.add(name)
                        # Two cases that aren't alone do run beside each other.
                        self.assertLess(max(log.index("start a1"), log.index("start a2")),
                                        min(log.index("end a1"), log.index("end a2")), log)

    def test_its_time_leaves_out_the_wait_for_its_turn(self):
        self.write("scripts/cases/slow.sh", "#!/bin/sh\nsleep 3\n", 0o755)
        subprocess.run(["git", "-C", self.root, "add", "scripts"], check=True)
        cases = [self.case("slow", run="scripts/cases/slow.sh"), self.case("x", alone=True)]
        status, out, _log = self.run_cases(cases, ["--all", "--jobs", "2"])
        self.assertEqual(status, 0, out)
        took = re.search(r"^script-cases: took demo x: ([0-9.]+) s$", out, re.M)
        self.assertIsNotNone(took, out)
        self.assertLess(float(took.group(1)), 2.5, out)

    def test_a_wrong_mark_is_refused(self):
        for more, why in (({"alone": "true"}, "`alone` must be true or false"),
                          ({"alone": 1}, "`alone` must be true or false"),
                          ({"alone": None}, "`alone` must be true or false"),
                          ({"allone": True}, "a script case has no key `allone`; its keys are `name`, ")):
            for args in ["demo"], ["--for", "demo"], ["--all", "--jobs", "2"]:
                with self.subTest(more=more, args=args):
                    status, out, log = self.run_cases([self.case("x", **more)], args)
                    self.assertEqual((status, log), (1, []), out)
                    self.assertIn("FAIL x: refused: " + why, out)

    def test_a_case_marked_false_runs_beside_others(self):
        cases = [self.case(name, alone=False) for name in ("a1", "a2")]
        status, out, log = self.run_cases(cases, ["--all", "--jobs", "2"])
        self.assertEqual(status, 0, out)
        self.assertEqual([line.split()[0] for line in log], ["start", "start", "end", "end"])


class TimeLimits(unittest.TestCase):
    """How long a case may run: 300 seconds, or up to 600 when it runs alone."""

    @classmethod
    def setUpClass(cls):
        spec = importlib.util.spec_from_file_location("script_cases", RUNNER)
        cls.cases = importlib.util.module_from_spec(spec)
        # No __pycache__ left beside the script in the work tree.
        sys.dont_write_bytecode = True
        spec.loader.exec_module(cls.cases)

    def given(self, case):
        """The time limit the runner starts this case with, None when it
        doesn't start it, and the lines it prints."""
        limits = []

        def execute(_argv, timeout):
            limits.append(timeout)
            return True, "", ""

        with unittest.mock.patch.object(self.cases, "execute", execute), \
                unittest.mock.patch.object(self.cases, "containment", lambda *_: (["x"], None)):
            _result, lines = self.cases.judge_case(case, None)
        return (limits or [None])[0], "\n".join(lines)

    def test_what_a_case_gets(self):
        for more, seconds in (({}, 300), ({"alone": True}, 300), ({"timeout": 20}, 20), ({"timeout": 300}, 300),
                              ({"timeout": 600, "alone": True}, 600), ({"timeout": 20, "alone": True}, 20)):
            with self.subTest(more=more):
                self.assertEqual(self.given(SmallTree.case("x", **more)), (seconds, "PASS x"))

    def test_too_long_a_limit_is_refused(self):
        rule = "`timeout` may be at most 300 seconds, or 600 for a case marked `alone`"
        for more in ({"timeout": 600}, {"timeout": 301}, {"timeout": 600, "alone": False},
                     {"timeout": 601, "alone": True}, {"timeout": float("inf"), "alone": True}):
            with self.subTest(more=more):
                seconds, lines = self.given(SmallTree.case("x", **more))
                self.assertIsNone(seconds)
                self.assertIn("FAIL x: refused: " + rule, lines)

    def test_a_limit_that_is_no_time_is_refused(self):
        for value in 0, -1, "60", True, None, float("nan"):
            with self.subTest(value=value):
                seconds, lines = self.given(SmallTree.case("x", timeout=value))
                self.assertIsNone(seconds)
                self.assertIn("FAIL x: refused: `timeout` must be a positive number of seconds", lines)

    def test_the_timed_case_of_pending_gets_600(self):
        path = os.path.join(HERE, "..", "..", "skills", "pending", "evals", "evals.json")
        with open(path, encoding="utf-8") as fh:
            case, = [c for c in json.load(fh)["evals"] if c.get("name") == "first-prompt-from-a-large-store"]
        self.assertIs(case.get("alone"), True)
        self.assertEqual(self.given(case)[0], 600)


class Figures(SmallTree):
    """The lines of a passing case's output that are printed all the same."""

    def figures(self, last, args):
        self.write("scripts/cases/figures.sh", "#!/bin/sh\necho 'figure: best 12 ms'\necho hidden\n"
                   "echo ' figure: not at the start'\necho 'figure: ratio 0.5' >&2\n" + last, 0o755)
        subprocess.run(["git", "-C", self.root, "add", "scripts"], check=True)
        return self.run_cases([self.case("x", run="scripts/cases/figures.sh")], args)

    def test_a_pass_prints_them(self):
        for args in ["demo"], ["--for", "demo"], ["--all"], ["--all", "--jobs", "2"]:
            with self.subTest(args=args):
                status, out, _log = self.figures("", args)
                self.assertEqual(status, 0, out)
                self.assertIn("PASS x\n    figure: best 12 ms\n    figure: ratio 0.5\n", out)
                self.assertNotIn("hidden", out)
                self.assertNotIn("not at the start", out)

    def test_a_failure_prints_everything_as_before(self):
        status, out, _log = self.figures("exit 1\n", ["demo"])
        self.assertEqual(status, 1, out)
        self.assertIn("FAIL x: exited 1\n    figure: best 12 ms\n    hidden\n", out)


if __name__ == "__main__":
    unittest.main()
