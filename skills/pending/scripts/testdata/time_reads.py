"""time_reads.py -- times `shirabe question first` against its own koto calls
made one after another, for pending-first_engine_test.sh, and judges the times.

time_reads.py run <shirabe> <koto> <folder> <first.rs> <limit> <measured> <rounds> <wanted> <checks>
    Prints a round's `figure: ` lines when the round ends, so a run that is
    cut off keeps those of the rounds before. Writes a line per check to the
    file <checks>: `PASS` or `FAIL`, a tab and what was checked, and last one
    line `VERDICT PASS` or `VERDICT FAIL`, a tab and whether the ratio was
    judged. Exits 0 when it came to its end, whether the checks passed or not.
time_reads.py judge <best ms> <worst ms> <calls ms> <limit> <first.rs>
time_reads.py planted <calls ms> <limit> <first.rs> <run>...
time_reads.py waited <calls ms> <run ms>...
time_reads.py verdict <limit> <calls ms> <first.rs> <measured> <system> <processors>
    Each judges made-up times by the same rule as `run` and prints what it
    says of them; `judge` and `waited` say nothing of times that pass. A
    planted <run> is its ms, or <ms>:<what it gave> for one without the whole
    prompt.
time_reads.py decides <system>
    Whether the 2000 ms decide on that system in this environment: yes or no.

The command starts several koto calls at once. The ratio is its best time over
the best time of the same calls made one after another, so it shows what the
command adds to its calls: whether they overlap, and what it does beside them.
The calls are noted once from the command itself, for each way of calling it,
and made again with the same arguments. A round takes the calls and the command
in turn, three times over, so that whatever slows the machine meets both.

judge() is the one rule for the ratio, for the real runs and for the planted
ones. The planted ones have to fail it, and by their best run. <folder> holds
two koto for them: in one-at-a-time/ no call starts before the one before it
has ended, and in waiting/ the first call waits PLANTED_WAIT seconds, a third
of what the calls took in the same round.

<limit> may be empty: then no ratio is judged, and the verdict says so and
fails. <measured> is the systems the limit was worked out on, each with the
fewest processors it had there, as `<system>:<processors> ...`; a system is what
`uname -s` and `uname -m` say, with a dash between. <wanted> is the prompt a
run has to show, as JSON: the identities, sorted, how many were found, how many
are elsewhere, and what wasn't read.
"""
import json
import os
import platform
import re
import subprocess
import sys
import tempfile
import time

RUNS = 3
# What a person may have to wait. A check of its own, on the middle run.
WAIT_MS = 2000
# The planted wait is the calls' time divided by this.
SHARE = 3
# What the command sets for its koto calls (STORE in question/koto.rs).
STORE = "KOTO_SESSION_BACKEND"
SUITE = "pending-first_engine_test.sh"


def stop_ms(source):
    """When the command stops its own reads, from its own source. Past it the
    prompt may be incomplete, so no run may take that long."""
    with open(source, encoding="utf-8") as f:
        found = re.search(r"^const LIMIT: Duration = Duration::from_secs\((\d+)\);", f.read(), re.M)
    if not found:
        sys.exit("time_reads.py: %s has no line `const LIMIT: Duration = Duration::from_secs(<n>);`, "
                 "where the command's own time limit is read from" % source)
    return int(found.group(1)) * 1000


def stopped(worst, stop):
    """Why the times fail by the command's own time limit, or an empty string."""
    return "a run took %d ms, and the command stops its reads at %d" % (worst, stop) if worst >= stop else ""


def judge(best, calls, limit):
    """Why the times fail by the ratio, or an empty string."""
    return "%.3f of its calls one after another, the limit is %.2f" % (best / calls, limit) if best / calls >= limit else ""


def broken_planted(name, runs, stop):
    """Why a planted run shows nothing about the limit, or an empty string."""
    # The command's koto calls are stopped right at its own time limit
    # (read_raw in question/koto.rs), and the command then still exits 0.
    for took, gave in runs:
        if gave and (took < stop or not gave.startswith("exit 0")):
            return ("%s is broken: a run failed or came back without the whole prompt after %d ms (%s). "
                    "The command stops no read before %d ms and always exits 0, so the run failed for another reason and shows "
                    "nothing about LIMIT: repair the planted koto in this suite, or the command" % (name, took, gave, stop))
    return ""


def judge_planted(name, runs, calls, limit, stop):
    """Whether a planted run was caught, which rule caught it, and whether its
    ratio may be used to work the limit out. <runs> holds each run's time and
    what it gave when that wasn't the whole prompt, else an empty string."""
    broken = broken_planted(name, runs, stop)
    if broken:
        return False, broken
    best, worst = min(runs)[0], max(runs)[0]
    ratio, late = judge(best, calls, limit), stopped(worst, stop)
    # A run of that length may have been stopped, and might have taken longer.
    bound = ". The best run may have been stopped, so its ratio may be only a lower bound: leave it out of LIMIT's sum"
    if ratio:
        counts = ""
        if late:
            counts = bound if best >= stop else (
                ". Only a slower run took that long, so the ratio is exact and counts in LIMIT's sum")
        return True, "%s is caught by the ratio: %s%s" % (name, "; ".join(filter(None, (ratio, late))), counts)
    if best >= stop:
        return True, ("%s is caught by the %d ms alone: %s. Its ratio was %.3f, under the limit of %.2f, "
                      "so this machine doesn't show that the ratio catches it%s"
                      % (name, stop, late, best / calls, limit, bound))
    # A slower run past the limit doesn't help: the best run's ratio is exact.
    return False, ("%s isn't caught: %.3f of its calls one after another, under the limit of %.2f, and its best run "
                   "wasn't stopped. Check that the planted koto still slows the command, then look at LIMIT, not at "
                   "the command" % (name, best / calls, limit))


def middle(times):
    return sorted(times)[len(times) // 2]


def waited(times, calls):
    """Why a person waits too long, or an empty string."""
    if middle(times) < WAIT_MS:
        return ""
    return ("the middle of %d runs took %d ms, and a person has to wait less than %d. Its koto calls took %d ms one "
            "after another: when that is more than in an earlier pass on the same kind of machine, a koto call or the "
            "machine became slower, and otherwise the command did" % (len(times), middle(times), WAIT_MS, calls))


def here():
    """This system, and how many processors this process may use."""
    try:
        processors = len(os.sched_getaffinity(0))
    except AttributeError:
        processors = os.cpu_count() or 0
    return "%s-%s" % (platform.system(), platform.machine()), processors


def decides(system):
    """Whether WAIT_MS decides here: only on a hosted Linux machine."""
    return (system.startswith("Linux-") and os.environ.get("GITHUB_ACTIONS") == "true"
            and os.environ.get("RUNNER_ENVIRONMENT") == "github-hosted")


def verdict(limit, calls, stop, measured, system, processors):
    """Whether the ratio can be judged here, and the line that says so."""
    if limit is None:
        return False, "not judged, because no limit is set yet. The figures above are for working it out."
    known = dict(each.rsplit(":", 1) for each in measured.split())
    if system not in known:
        return False, ("not judged, because the limit was never measured on %s, only on %s. Run the suite on one of "
                       "those, or take this system's figures into LIMIT and MEASURED in %s."
                       % (system, ", ".join(sorted(known)) or "no system at all", SUITE))
    if processors < int(known[system]):
        return False, ("not judged, because this machine has %d processors and the limit was measured on %s with at "
                       "least %s. With fewer, fewer calls overlap and the ratio is higher with nothing slower. Run the "
                       "suite on a machine with %s, or take this one's figures into LIMIT and MEASURED in %s."
                       % (processors, system, known[system], known[system], SUITE))
    # %d cuts a number and never rounds it up, so it can't read as over the border.
    if limit * calls >= stop:
        return False, ("not judged, because this machine is too slow for this test. The koto calls took %d ms one "
                       "after another, %.2f of that is %d ms, and the command stops its own reads at %d, so no time "
                       "under that could be over the limit. Run the suite with nothing beside it, or on a faster machine."
                       % (calls, limit, limit * calls, stop))
    return True, ("judged. A run fails at %.2f of its koto calls one after another, which is %d ms at most here, "
                  "under the %d at which the command stops its own reads." % (limit, limit * calls, stop))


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
    return "%d/%d/%d" % (min(times), middle(times), max(times))


def in_order(times):
    """The same times as they were taken. The best of the calls and of the
    command can come from different moments, and only the order shows it."""
    return "in the order taken " + "/".join("%d" % each for each in times)


def answer(argv):
    """The first line a command prints, or `unknown`."""
    try:
        out = subprocess.run(argv, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, check=True).stdout
        return out.decode().splitlines()[0].strip()
    except (OSError, subprocess.CalledProcessError, IndexError):
        return "unknown"


def model():
    """The processor's model, as the system names it."""
    if sys.platform == "darwin":
        return answer(["sysctl", "-n", "machdep.cpu.brand_string"])
    try:
        with open("/proc/cpuinfo", encoding="utf-8") as f:
            return re.search(r"^model name\s*:\s*(.*)$", f.read(), re.M).group(1)
    except (OSError, AttributeError):
        return "unknown"


def load():
    """How busy the machine is, so that a slow round can be told from a slow
    command. It judges nothing."""
    try:
        return "%.2f/%.2f/%.2f over the last 1, 5 and 15 minutes" % os.getloadavg()
    except (OSError, AttributeError):
        return "unknown"


def figure(text):
    print("figure: " + text, flush=True)


def noted(quick, koto, folder, env):
    """The koto calls the command makes: the exit status, the store and the
    arguments of each."""
    os.makedirs(folder, exist_ok=True)
    log, shim = os.path.join(folder, "calls"), os.path.join(folder, "koto")
    with open(shim, "w", encoding="utf-8") as f:
        f.write('#!/bin/sh\n"%s" "$@"\nstatus=$?\nIFS="\t"\nprintf "%%s\\n" "$status\t$%s\t$*" >>"%s"\nexit $status\n'
                % (koto, STORE, log))
    os.chmod(shim, 0o755)
    open(log, "w", encoding="utf-8").close()
    subprocess.run(quick, env=dict(env, PATH=folder + os.pathsep + env["PATH"]),
                   stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    with open(log, encoding="utf-8") as f:
        calls = [line.rstrip("\n").split("\t") for line in f]
    return [(int(status), store, args) for status, store, *args in calls]


class Way:
    """One thing a round times. <base> is the name of the calls it is compared
    with, None for the calls themselves. <once> gets the round's times so far
    and returns a run's wall and processor time and what was wrong with it."""

    def __init__(self, name, base, once):
        self.name, self.base, self.once = name, base, once


def one_after_another(name, calls, koto, env):
    def once(_):
        wall = used = 0
        wrong = "" if calls else "the command made no koto call"
        for status, store, args in calls:
            took, cost, ended, _ = timed([koto] + args, dict(env, **({STORE: store} if store else {})))
            wall, used = wall + took, used + cost
            if ended != status:
                wrong = wrong or "koto %s ended with %s, and with %s for the command" % (" ".join(args[:2]), ended, status)
        return wall, used, wrong
    return Way(name, None, once)


def prompted(name, base, quick, env, wanted, waits=None):
    """The command. With <waits>, a list to note them in, its first koto call
    waits a part of the best time its calls have taken in this round."""
    def once(wall):
        its = env
        if waits is not None:
            waits.append(min(wall[base]) / SHARE)
            its = dict(env, PLANTED_WAIT="%.3f" % (waits[-1] / 1000))
        took, used, status, output = timed(quick, its)
        got = shown(output)
        return took, used, "exit %s, prompt %s" % (status, json.dumps(got)) if status != 0 or got != wanted else ""
    return Way(name, base, once)


def take(label, ways):
    """One round: each way in turn, RUNS times. Prints the machine's load as
    the round starts and a line per way, and returns by name the wall times and
    what was wrong with each run."""
    figure("%s: load at the start %s, on %d processors" % (label, load(), here()[1]))
    wall, cpu, gave = ({way.name: [] for way in ways} for _ in range(3))
    for _ in range(RUNS):
        for way in ways:
            took, used, wrong = way.once(wall)
            wall[way.name].append(took)
            cpu[way.name].append(used)
            gave[way.name].append(wrong)
    for way in ways:
        line = "%s: %s %s ms, %s, processor time %s" % (
            label, way.name, three(wall[way.name]), in_order(wall[way.name]), three(cpu[way.name]))
        if way.base and not any(gave[way.base]):
            base = min(wall[way.base])
            line += "; ratio %.3f, in the order taken %s" % (
                min(wall[way.name]) / base, "/".join("%.3f" % (each / base) for each in wall[way.name]))
        figure(line)
    return wall, gave


def run(shirabe, koto, folder, source, limit, measured, rounds, wanted, checks):
    limit, rounds, wanted = float(limit) if limit else None, int(rounds), json.loads(wanted)
    if rounds < 1:
        sys.exit("time_reads.py: %d rounds would judge nothing" % rounds)
    stop = stop_ms(source)
    system, processors = here()
    quick = [shirabe, "question", "first"]
    # Each way of calling the command, and the session it is called from.
    called = [("first", quick, dict(os.environ, CLAUDE_CODE_SESSION_ID="harness-1")),
              ("first --in", quick + ["--in", "lane-2"], dict(os.environ, CLAUDE_CODE_SESSION_ID="harness-2"))]

    def slowed(env, how):
        return dict(env, PATH=os.path.join(folder, how) + os.pathsep + env["PATH"])

    yardsticks, real, planted, waits, counts = [], [], [], {}, []
    for name, argv, env in called:
        calls, base = noted(argv, koto, os.path.join(folder, "noting"), env), "the calls of %s one after another" % name
        counts.append("%d by %s" % (len(calls), name))
        yardsticks.append(one_after_another(base, calls, koto, env))
        real.append(prompted(name, base, argv, env, wanted))
        planted.append(prompted("planted %s, one call at a time" % name, base, argv, slowed(env, "one-at-a-time"), wanted))
        waiting = "planted %s, after a wait" % name
        waits[waiting] = []
        planted.append(prompted(waiting, base, argv, slowed(env, "waiting"), wanted, waits[waiting]))

    with open(checks, "w", encoding="utf-8") as out:
        def check(good, what):
            print("%s\t%s" % ("PASS" if good else "FAIL", what), file=out, flush=True)

        def compared(label, ways, wall, gave):
            """Each way's runs beside the best time of its calls. Calls that
            went wrong are a failed check, and nothing is compared with them."""
            for way in yardsticks:
                wrong = next(filter(None, gave[way.name]), "")
                if wrong:
                    check(False, "%s: %s: %s" % (label, way.name, wrong))
            return [(label, way.name, list(zip(wall[way.name], gave[way.name])), min(wall[way.base]))
                    for way in ways if not any(gave[way.base])]

        figure("%s, %s, %d processors; %s, %s; koto calls: %s" % (
            system, model(), processors, answer([shirabe, "--version"]), answer([koto, "version"]), ", ".join(counts)))
        figure("best/middle/worst of %d runs in ms, each in turn, then the same times in the order taken. A ratio is to "
               "the best of the calls, and %s. Any run fails at %d ms"
               % (RUNS, "fails at %.2f" % limit if limit is not None else "has no limit yet", stop))
        figure("%d ms for the middle run %s" % (WAIT_MS, "decide here" if decides(system) else
                                                "decide nothing here, only on a hosted Linux machine: this is no pass"))
        # What the ratio is judged on, kept until it is known whether it can be.
        taken = []
        for number in range(1, rounds + 1):
            label = "round %d" % number
            wall, gave = take(label, yardsticks + real)
            taken += compared(label, real, wall, gave)
            for way in real:
                name, times, wrong = way.name, wall[way.name], next(filter(None, gave[way.name]), "")
                check(not wrong, "%s: %s holds the whole prompt in each run%s" % (label, name, ": " + wrong if wrong else ""))
                late = stopped(max(times), stop)
                check(not late, "%s: %s took %d ms at worst%s" % (label, name, max(times), ": " + late if late else ""))
                if decides(system):
                    late = waited(times, min(wall[way.base]))
                    check(not late, "%s: a person waits %d ms for %s%s" % (label, middle(times), name, ": " + late if late else ""))
        for way in real:
            its = [([took for took, _ in runs], base) for _, name, runs, base in taken if name == way.name]
            if its:
                ratios, middles = [min(times) / base for times, base in its], [middle(times) for times, _ in its]
                figure("%s over %d rounds: ratio %.3f to %.3f, middle run %d to %d ms"
                       % (way.name, len(its), min(ratios), max(ratios), min(middles), max(middles)))

        wall, gave = take("planted round", yardsticks + planted)
        for name, each in waits.items():
            figure("planted round: %s: it waited %s ms, a third of the best of its calls until then" % (
                name, "/".join("%d" % ms for ms in each)))
        slow = compared("planted round", planted, wall, gave)

        judged, line = verdict(limit, max([base for _, _, _, base in taken + slow] or [0]), stop, measured, system, processors)
        if judged and len(taken + slow) < rounds * len(real) + len(planted):
            judged, line = False, ("not judged, because the koto calls couldn't be made again as the command makes "
                                   "them: see the failed cases.")
        for label, name, runs, base in taken if judged else []:
            best = min(runs)[0]
            why = judge(best, base, limit)
            check(not why, "%s: %s took %d ms at best, %.3f of its calls' %d%s"
                  % (label, name, best, best / base, base, ": %s. What to do is beside LIMIT in %s" % (why, SUITE) if why else ""))
        for _, name, runs, base in slow:
            if judged:
                caught, what = judge_planted(name, runs, base, limit, stop)
                check(caught, what)
                # A pass shows only figures, and which rule caught it is one.
                figure(what)
            elif broken_planted(name, runs, stop):
                check(False, broken_planted(name, runs, stop))
        print("VERDICT %s\t%s" % ("PASS" if judged else "FAIL", line), file=out, flush=True)


if __name__ == "__main__":
    asked, given = (sys.argv[1], sys.argv[2:]) if len(sys.argv) > 1 else ("", [])
    if asked == "run" and len(given) == 9:
        run(*given)
    elif asked == "judge" and len(given) == 5:
        fastest, slowest, one_by_one, most = (float(a) for a in given[:4])
        for reason in filter(None, (judge(fastest, one_by_one, most), stopped(slowest, stop_ms(given[4])))):
            print(reason)
    elif asked == "planted" and len(given) > 3:
        made_up = [(float(ms), rest) for ms, _, rest in (a.partition(":") for a in given[3:])]
        ok, said = judge_planted("a planted run", made_up, float(given[0]), float(given[1]), stop_ms(given[2]))
        print("%s\t%s" % ("PASS" if ok else "FAIL", said))
    elif asked == "waited" and len(given) > 1:
        print(waited([float(a) for a in given[1:]], float(given[0])))
    elif asked == "verdict" and len(given) == 6:
        can, said = verdict(float(given[0]) if given[0] else None, float(given[1]), stop_ms(given[2]), given[3], given[4], int(given[5]))
        print("%s\t%s" % ("PASS" if can else "FAIL", said))
    elif asked == "decides" and len(given) == 1:
        print("yes" if decides(given[0]) else "no")
    else:
        sys.exit(__doc__)
