"""time_reads.py -- times `shirabe question first` against a plain koto read of
the same store, for pending-first_engine_test.sh, and judges the times.

time_reads.py run <shirabe> <koto> <planted> <first.rs> <limit> <margin> <rounds> <wanted>
    Prints `figure: ` lines, then a line per check: `PASS` or `FAIL`, a tab and
    what was checked. Exits 0 when every check could be made, passed or not.
time_reads.py judge <best ms> <worst ms> <plain ms> <limit> <first.rs>
    Judges made-up times by the same rule: prints why they fail, or nothing.

A round takes each command in turn, three times over, so whatever slows the
machine slows them alike. The ratio is the quick read's best time over the
plain read's best. A plain read is `koto session list --state`: it reads every
session's log, and the quick read never calls it, so nothing that slows the
quick read alone makes the plain one slower too.

judge() is the one rule, for the real runs and for the planted ones. The first
round also takes the planted runs: the folder <planted> holds a koto that reads
the whole store once more before the first call of each command. They have to
fail the rule with <margin> added to the limit.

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
    """Why the times fail, or an empty list."""
    why = []
    if best / plain >= limit:
        why.append("%.2f of the plain read, the limit is %.2f" % (best / plain, limit))
    if worst >= stop:
        why.append("a run took %d ms, and the command stops its reads at %d" % (worst, stop))
    return why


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


def run(shirabe, koto, planted, source, limit, margin, rounds, wanted):
    limit, margin, rounds, wanted = float(limit), float(margin), int(rounds), json.loads(wanted)
    stop = stop_ms(source)
    own = dict(os.environ, CLAUDE_CODE_SESSION_ID="harness-1")
    outside = dict(os.environ, CLAUDE_CODE_SESSION_ID="harness-2")
    path = planted + os.pathsep + os.environ["PATH"]
    quick = [shirabe, "question", "first"]
    plain = "koto session list --state"
    real = [(plain, [koto, "session", "list", "--state"], own),
            ("first", quick, own),
            ("first --in", quick + ["--in", "lane-2"], outside)]
    slowed = [("planted first", quick, dict(own, PATH=path)),
              ("planted first --in", quick + ["--in", "lane-2"], dict(outside, PATH=path))]

    print("figure: %s, %s, %d processors" % (first_line([shirabe, "--version"]),
                                             first_line([koto, "version"]), os.cpu_count() or 0))
    print("figure: best/middle/worst of %d runs in ms, taken in turn; limit %.2f of the plain read" % (RUNS, limit))
    checks = []
    ratios = {}
    for number in range(1, rounds + 1):
        ways = real + (slowed if number == 1 else [])
        wall = {name: [] for name, _, _ in ways}
        cpu = {name: [] for name, _, _ in ways}
        broken = {}
        for _ in range(RUNS):
            for name, argv, env in ways:
                took, used, status, output = timed(argv, env)
                wall[name].append(took)
                cpu[name].append(used)
                # A quick run that found less proves nothing. A planted one may
                # run into the command's own limit, which is a way to fail.
                if name == plain and status != 0:
                    broken[name] = "exit %s" % status
                elif name in ("first", "first --in") and (status != 0 or shown(output) != wanted):
                    broken[name] = "exit %s, prompt %s" % (status, json.dumps(shown(output)))
        base, base_cpu = min(wall[plain]), min(cpu[plain])
        for name, _, _ in ways:
            line = "round %d: %s %s ms, processor time %s" % (number, name, three(wall[name]), three(cpu[name]))
            if name == plain:
                print("figure: " + line)
                if name in broken:
                    checks.append((False, "round %d: %s: %s" % (number, name, broken[name])))
                continue
            best, worst = min(wall[name]), max(wall[name])
            print("figure: %s, ratio %.2f, of processor time %.2f; best %s %d ms"
                  % (line, best / base, min(cpu[name]) / base_cpu,
                     "under" if best < TARGET_MS else "not under", TARGET_MS))
            if name.startswith("planted"):
                why = judge(best, worst, base, limit + margin, stop)
                checks.append((bool(why), "%s fails the limit by %.2f or more: %s"
                               % (name, margin, "; ".join(why) or "%.2f of the plain read" % (best / base))))
                continue
            ratios.setdefault(name, []).append(best / base)
            checks.append((name not in broken, "round %d: %s holds the whole prompt in each run%s"
                           % (number, name, ": " + broken[name] if name in broken else "")))
            why = judge(best, worst, base, limit, stop)
            checks.append((not why, "round %d: %s took %d ms at best, %.2f of the plain read's %d%s"
                           % (number, name, best, best / base, base, ": " + "; ".join(why) if why else "")))
    for name, all_rounds in ratios.items():
        print("figure: %s, ratio over %d rounds: %.2f to %.2f" % (name, rounds, min(all_rounds), max(all_rounds)))
    for good, what in checks:
        print("%s\t%s" % ("PASS" if good else "FAIL", what))


if __name__ == "__main__":
    if len(sys.argv) == 10 and sys.argv[1] == "run":
        run(*sys.argv[2:])
    elif len(sys.argv) == 7 and sys.argv[1] == "judge":
        b, w, p, most = (float(a) for a in sys.argv[2:6])
        for reason in judge(b, w, p, most, stop_ms(sys.argv[6])):
            print(reason)
    else:
        sys.exit(__doc__)
