"""time_reads.py -- times `shirabe question first` against a plain koto read of
the same store, for pending-first_engine_test.sh, and judges the times.

time_reads.py run <shirabe> <koto> <planted> <first.rs> <limit> <rounds> <wanted> <checks>
    Prints a round's `figure: ` lines when the round ends, so a run that is
    cut off keeps those of the rounds before. Writes a line per check to the
    file <checks>: `PASS` or `FAIL`, a tab and what was checked. Exits 0 when
    it came to its end, whether the checks passed or not.
time_reads.py judge <best ms> <worst ms> <plain ms> <limit> <first.rs>
    Judges made-up times by the same rule: prints why they fail, or nothing.
time_reads.py planted <best ms> <worst ms> <plain ms> <limit> <first.rs>
    The check line that made-up times of a planted run give.

A round takes each command in turn, three times over, so that whatever slows
the machine meets them all. The ratio is the quick read's best time over the
plain read's best. A plain read is `koto session list --state`: it reads every
session's log, and the quick read never calls it, so nothing that slows the
quick read alone makes the plain one slower too.

judge() is the one rule, for the real runs and for the planted ones. After the
real rounds comes one with planted runs and plain reads of its own: the folder
<planted> holds a koto that reads the whole store once more before the first
call of each command. Those runs have to fail the rule. They come last because
a planted read can outlive a command that stopped at its own time limit, and
would slow the reads after it.

<wanted> is the prompt a run has to show, as JSON: the identities, sorted, how
many were found, how many are elsewhere, and what wasn't read.
"""
import json
import os
import re
import subprocess
import sys
import tempfile
import time

RUNS = 3
# Printed and no longer the rule: a slow machine takes longer for every read.
TARGET_MS = 2000
PLAIN = "koto session list --state"


def stop_ms(source):
    """When the command stops its own reads, from its own source. Past it the
    prompt is incomplete, so no run may take that long."""
    with open(source, encoding="utf-8") as f:
        found = re.search(r"^const LIMIT: Duration = Duration::from_secs\((\d+)\);", f.read(), re.M)
    if not found:
        sys.exit("time_reads.py: %s has no line `const LIMIT: Duration = Duration::from_secs(<n>);`, "
                 "where the command's own time limit is read from" % source)
    return int(found.group(1)) * 1000


def judge(best, worst, plain, limit, stop):
    """Why the times fail by the ratio and why by the command's own time limit,
    each empty when they don't."""
    ratio = stopped = ""
    if best / plain >= limit:
        ratio = "%.2f of the plain read, the limit is %.2f" % (best / plain, limit)
    if worst >= stop:
        stopped = "a run took %d ms, and the command stops its reads at %d" % (worst, stop)
    return ratio, stopped


def judge_planted(name, best, worst, plain, limit, stop, short=""):
    """Whether a planted run was caught, which rule caught it, and whether its
    ratio may be used to work the limit out. <short> is what a run without the
    whole prompt gave, empty when each held it."""
    ratio, late = judge(best, worst, plain, limit, stop)
    if short:
        short = "a run came back without the whole prompt (%s)" % short
    # A run that was stopped would have taken longer. koto can stop a read
    # before the command's own limit, and then only the prompt shows it.
    stopped = "; ".join(filter(None, (late, short)))
    bound = ". A stopped run's ratio is only a lower bound: leave it out of LIMIT's sum"
    if ratio:
        return True, "%s is caught by the ratio: %s%s" % (
            name, "; ".join(filter(None, (ratio, stopped))), bound if stopped else "")
    if stopped:
        # A real run fails by either of the two as well.
        rule = " and ".join(filter(None, ("the %d ms" % stop if late else "", "its prompt" if short else "")))
        return True, ("%s is caught by %s alone: %s. Its ratio was %.2f, under the limit of %.2f, "
                      "so this machine doesn't show that the ratio catches it%s"
                      % (name, rule, stopped, best / plain, limit, bound))
    return False, ("%s isn't caught: %.2f of the plain read, under the limit of %.2f. One more read of the "
                   "whole store has to fail; look at LIMIT, not at the command" % (name, best / plain, limit))


def timed(argv, env):
    """Wall and processor milliseconds of one run, its exit status and output.
    The processor time is user plus system, of the command and what it ran."""
    with tempfile.TemporaryFile() as out:
        start = time.monotonic()
        child = subprocess.Popen(argv, env=env, stdin=subprocess.DEVNULL, stdout=out,
                                 stderr=subprocess.DEVNULL)
        _, status, used = os.wait4(child.pid, 0)
        wall = (time.monotonic() - start) * 1000
        child.returncode = os.waitstatus_to_exitcode(status) if hasattr(os, "waitstatus_to_exitcode") else status
        out.seek(0)
        return wall, (used.ru_utime + used.ru_stime) * 1000, child.returncode, out.read()


def shown(output):
    try:
        got = json.loads(output)
        return [sorted((got.get("prompt") or {}).get("identities") or []),
                got.get("found"), got.get("elsewhere"), got.get("unread")]
    except (ValueError, AttributeError):
        return "unreadable"


def three(times):
    """best/middle/worst"""
    times = sorted(times)
    return "%d/%d/%d" % (times[0], times[len(times) // 2], times[-1])


def first_line(argv):
    out = subprocess.run(argv, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, check=True).stdout
    return out.decode().splitlines()[0]


def figure(text):
    print("figure: " + text, flush=True)


def take(label, ways, wanted, limit):
    """One round: each way in turn, RUNS times. Prints a line per way and
    returns the wall times by name, and what was wrong with a run by name."""
    wall = {name: [] for name, _, _ in ways}
    cpu = {name: [] for name, _, _ in ways}
    broken = {}
    for _ in range(RUNS):
        for name, argv, env in ways:
            took, used, status, output = timed(argv, env)
            wall[name].append(took)
            cpu[name].append(used)
            # A quick run that found less proves nothing. A planted one may have
            # been stopped, which is a way to fail: judge_planted() says so.
            if name == PLAIN and status != 0:
                broken[name] = "exit %s" % status
            elif name != PLAIN and (status != 0 or shown(output) != wanted):
                broken[name] = "exit %s, prompt %s" % (status, json.dumps(shown(output)))
    for name, _, _ in ways:
        line = "%s: %s %s ms, processor time %s" % (label, name, three(wall[name]), three(cpu[name]))
        if name == PLAIN and PLAIN not in broken:
            most = limit * min(wall[PLAIN])
            line += "; the limit, %.2f of its best, is %d ms, %s %d" % (
                limit, most, "under" if most < TARGET_MS else "not under", TARGET_MS)
        elif PLAIN not in broken:
            line += ", ratio %.2f, of processor time %.2f; best %s %d ms" % (
                min(wall[name]) / min(wall[PLAIN]), min(cpu[name]) / min(cpu[PLAIN]),
                "under" if min(wall[name]) < TARGET_MS else "not under", TARGET_MS)
        figure(line)
    return wall, broken


def run(shirabe, koto, planted, source, limit, rounds, wanted, checks):
    limit, rounds, wanted = float(limit), int(rounds), json.loads(wanted)
    stop = stop_ms(source)
    own = dict(os.environ, CLAUDE_CODE_SESSION_ID="harness-1")
    outside = dict(os.environ, CLAUDE_CODE_SESSION_ID="harness-2")
    path = planted + os.pathsep + os.environ["PATH"]
    quick = [shirabe, "question", "first"]
    plain = [(PLAIN, [koto, "session", "list", "--state"], own)]
    real = [("first", quick, own),
            ("first --in", quick + ["--in", "lane-2"], outside)]
    slowed = [("planted first", quick, dict(own, PATH=path)),
              ("planted first --in", quick + ["--in", "lane-2"], dict(outside, PATH=path))]

    with open(checks, "w", encoding="utf-8") as out:
        def check(good, what):
            print("%s\t%s" % ("PASS" if good else "FAIL", what), file=out, flush=True)

        def usable(label, broken):
            """A round whose plain read failed has nothing to be judged by."""
            if PLAIN in broken:
                check(False, "%s: %s: %s" % (label, PLAIN, broken[PLAIN]))
            return PLAIN not in broken

        figure("%s, %s, %d processors" % (first_line([shirabe, "--version"]),
                                          first_line([koto, "version"]), os.cpu_count() or 0))
        figure("best/middle/worst of %d runs in ms, taken in turn. The best fails at %.2f of the plain read's best, "
               "any run fails at %d ms, and %d ms decides nothing" % (RUNS, limit, stop, TARGET_MS))
        ratios = {name: [] for name, _, _ in real}
        for number in range(1, rounds + 1):
            label = "round %d" % number
            wall, broken = take(label, plain + real, wanted, limit)
            judged = usable(label, broken)
            for name, _, _ in real:
                check(name not in broken, "%s: %s holds the whole prompt in each run%s"
                      % (label, name, ": " + broken[name] if name in broken else ""))
                if not judged:
                    continue
                best, base = min(wall[name]), min(wall[PLAIN])
                ratios[name].append(best / base)
                why = "; ".join(filter(None, judge(best, max(wall[name]), base, limit, stop)))
                check(not why, "%s: %s took %d ms at best, %.2f of the plain read's %d%s"
                      % (label, name, best, best / base, base,
                         ": %s. What to do is beside LIMIT in pending-first_engine_test.sh" % why if why else ""))
        for name, taken in ratios.items():
            if taken:
                figure("%s, ratio over %d rounds: %.2f to %.2f" % (name, len(taken), min(taken), max(taken)))
        wall, broken = take("planted round", plain + slowed, wanted, limit)
        if usable("planted round", broken):
            for name, _, _ in slowed:
                caught, what = judge_planted(name, min(wall[name]), max(wall[name]), min(wall[PLAIN]), limit, stop,
                                             broken.get(name, ""))
                check(caught, what)
                # A pass shows only figures, and which rule caught it is one.
                figure(what)


if __name__ == "__main__":
    if len(sys.argv) == 10 and sys.argv[1] == "run":
        run(*sys.argv[2:])
    elif len(sys.argv) == 7 and sys.argv[1] in ("judge", "planted"):
        b, w, p, most = (float(a) for a in sys.argv[2:6])
        if sys.argv[1] == "judge":
            for reason in filter(None, judge(b, w, p, most, stop_ms(sys.argv[6]))):
                print(reason)
        else:
            caught, what = judge_planted("a planted run", b, w, p, most, stop_ms(sys.argv[6]))
            print("%s\t%s" % ("PASS" if caught else "FAIL", what))
    else:
        sys.exit(__doc__)
