"""measure_first.py -- where the processor time of `shirabe question first` goes,
in plain koto reads of the same store, for pending-first_engine_test.sh.

measure_first.py <shirabe> <koto> <folder> <calls>
    Prints `figure: ` lines and judges nothing. Exits 1 when the command didn't
    make <calls> koto calls, or when a call that is made again ends otherwise.

It's here to find out why the command costs more plain reads on one hosted
machine than on another, and goes again with the final limit. Three causes are
measured, each by itself:
  - starting a process: `koto version`, one at a time and four at once;
  - reads that slow each other down: the plain read alone, two and four at once;
  - calls that a slow machine slows more than the plain read: the command's own
    koto calls, one after another, beside the command, which overlaps them.
The ways are taken in turn, so a machine that slows down meanwhile slows all.
<folder> is for the koto that notes the calls.
"""
import os
import subprocess
import sys

sys.dont_write_bytecode = True
from time_reads import figure, three, timed  # noqa: E402
import time  # noqa: E402

ROUNDS = 3
STARTS = 20
# What the command sets for its koto calls (STORE in question/koto.rs).
STORE = "KOTO_SESSION_BACKEND"


def answer(argv):
    """What a command prints, or nothing when it can't be run."""
    try:
        return subprocess.run(argv, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, check=True).stdout.decode().strip()
    except (OSError, subprocess.CalledProcessError):
        return ""


def machine():
    """The processor's model, its processors and the threads of a core."""
    model = cores = ""
    threads = str(os.cpu_count() or 0)
    if sys.platform == "darwin":
        model = answer(["sysctl", "-n", "machdep.cpu.brand_string"])
        cores = answer(["sysctl", "-n", "hw.physicalcpu"])
    elif os.path.exists("/proc/cpuinfo"):
        with open("/proc/cpuinfo", encoding="utf-8") as f:
            pairs = [line.partition(":") for line in f]
        facts = {name.strip(): value.strip() for name, _, value in pairs if value}
        model = facts.get("model name", "")
        # One socket's; the machines this is for have one.
        threads, cores = facts.get("siblings", threads), facts.get("cpu cores", "")
    per_core = "%.0f" % (int(threads) / int(cores)) if cores.isdigit() and int(cores) else "unknown"
    return "%s, %d processors, threads per core: %s" % (model or "unknown model", os.cpu_count() or 0, per_core)


def together(argv, env, count):
    """Wall and processor milliseconds of <count> runs started at once: until
    the last one ended, and of all of them."""
    start = time.monotonic()
    children = [subprocess.Popen(argv, env=env, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                 stderr=subprocess.DEVNULL) for _ in range(count)]
    used = 0
    for child in children:
        _, status, usage = os.wait4(child.pid, 0)
        child.returncode = status
        if status != 0:
            sys.exit("measure_first.py: %s failed beside %d more" % (" ".join(argv[1:]), count - 1))
        used += (usage.ru_utime + usage.ru_stime) * 1000
    return (time.monotonic() - start) * 1000, used


def noted(quick, koto, folder, env):
    """The koto calls the command makes: the exit status, the store and the
    arguments of each."""
    log, shim = os.path.join(folder, "calls"), os.path.join(folder, "koto")
    with open(shim, "w", encoding="utf-8") as f:
        f.write('#!/bin/sh\n"%s" "$@"\nstatus=$?\nIFS="\t"\nprintf "%%s\\n" "$status\t$%s\t$*" >>"%s"\nexit $status\n'
                % (koto, STORE, log))
    os.chmod(shim, 0o755)
    open(log, "w", encoding="utf-8").close()
    subprocess.run(quick, env=dict(env, PATH=folder + os.pathsep + env["PATH"]),
                   stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, check=True)
    with open(log, encoding="utf-8") as f:
        calls = [line.rstrip("\n").split("\t") for line in f]
    return [(int(status), store, args) for status, store, *args in calls]


def main(shirabe, koto, folder, wanted):
    env = dict(os.environ, CLAUDE_CODE_SESSION_ID="harness-1")
    quick, plain, start = [shirabe, "question", "first"], [koto, "session", "list", "--state"], [koto, "version"]
    calls = noted(quick, koto, folder, env)
    if len(calls) != int(wanted):
        sys.exit("measure_first.py: the command made %d koto calls, wanted %s" % (len(calls), wanted))

    def in_sequence():
        wall = used = 0
        for number, (status, store, args) in enumerate(calls):
            took, cost, ended, _ = timed([koto] + args, dict(env, **({STORE: store} if store else {})))
            if ended != status:
                sys.exit("measure_first.py: koto %s ended with %s, and with %s for the command"
                         % (" ".join(args[:2]), ended, status))
            wall, used = wall + took, used + cost
            each[number].append(cost)
        return wall, used

    def starts(at_once):
        taken = [together(start, env, at_once) for _ in range(STARTS // at_once)]
        return tuple(sum(part) / STARTS for part in zip(*taken))

    def reads(at_once):
        wall, used = together(plain, env, at_once)
        return wall, used / at_once

    each = [[] for _ in calls]
    # A way, how it's taken and in how many of the rounds.
    ways = [("a start", lambda: starts(1), ROUNDS),
            ("a start of four at once", lambda: starts(4), ROUNDS),
            ("plain read alone", lambda: reads(1), ROUNDS),
            ("first", lambda: timed(quick, env)[:2], ROUNDS),
            ("plain read, two at once", lambda: reads(2), ROUNDS - 1),
            ("the calls of first one after another", in_sequence, ROUNDS),
            ("plain read, four at once", lambda: reads(4), ROUNDS - 1)]
    taken = {name: [] for name, _, _ in ways}
    for number in range(ROUNDS):
        for name, way, rounds in ways:
            if number < rounds:
                taken[name].append(way())

    figure("measured: %s" % machine())
    best = {}
    for name, _, _ in ways:
        wall, used = zip(*taken[name])
        best[name] = min(used)
        if name.startswith("a start"):
            figure("measured: %s of koto: %.1f ms at best, processor time %.1f ms" % (name, min(wall), min(used)))
        else:
            figure("measured: %s: %s ms, processor time%s %s"
                   % (name, three(wall), " of each" if "at once" in name else "", three(used)))
    kinds = {}
    for (_, _, args), used in zip(calls, each):
        kinds.setdefault(" ".join(args[:2]), []).append(min(used))
    figure("measured: processor time by koto call: %s" % ", ".join(
        "%s %s" % (name, "+".join("%.0f" % used for used in costs)) for name, costs in kinds.items()))

    base = best["plain read alone"]
    begun = len(calls) * best["a start"] / base
    apart = best["the calls of first one after another"] / base
    whole = best["first"] / base
    figure("measured: in plain reads of processor time, first takes %.3f: %.3f to start its %d koto calls, "
           "%.3f for the rest of them one after another, %.3f for their overlap and shirabe's own work"
           % (whole, begun, len(calls), apart - begun, whole - apart))
    figure("measured: a plain read takes %.3f times its processor time beside one more, %.3f beside three; "
           "a start %.3f times beside three"
           % (best["plain read, two at once"] / base, best["plain read, four at once"] / base,
              best["a start of four at once"] / best["a start"]))


if __name__ == "__main__":
    if len(sys.argv) != 5:
        sys.exit(__doc__)
    main(*sys.argv[1:])
