#!/usr/bin/env python3
"""Compute the CI throughput impact report's figures from collect.py's cache.

Usage: analyze.py <cache-dir> [--counts]

Reads only what collect.py wrote and makes no API call. Prints markdown
tables; --counts prints the raw counts per repository and window instead.
The rules each figure follows are in README.md, section "Method".
"""
import json
import os
import statistics
import sys
from collections import defaultdict
from datetime import datetime, timezone

REPOS = ["shirabe", "koto", "niwa", "bunki"]
WINDOWS = {
    "before": ("2026-11-24T00:00:00Z", "2026-12-01T00:00:00Z"),
    "after": ("2026-12-03T00:00:00Z", "2026-12-10T00:00:00Z"),
}
FLOOR_WORKFLOW = ".github/workflows/macos-floor.yml"
# Runs at a push's head created more than this many seconds after the push's
# first run came from a later event on the pull request (marked ready for
# review, labelled, reopened), not from the push itself.
PUSH_EVENT_SPAN = 300
# shirabe#2627 (build-and-test-hosted's early exit) merged at this time.
EARLY_EXIT_FROM = "2026-12-07T17:03:02Z"
# shirabe#2490 (skip list entries a local run signed off) merged at this time.
SIGNOFF_FROM = "2026-12-03T21:44:42Z"
# Jobs held to a time limit, in minutes, by (workflow path, job name prefix).
LIMITS = [
    ("shirabe", ".github/workflows/build-and-test.yml", "build-and-test", 25),
    ("shirabe", ".github/workflows/ci-static.yml", "static-checks", 25),
    ("shirabe", FLOOR_WORKFLOW, "macOS floor: coordinate", 40),
    ("shirabe", FLOOR_WORKFLOW, "macOS floor: rule-registry", 40),
]


def ts(s):
    return datetime.strptime(s, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=timezone.utc)


def secs(a, b):
    return (ts(b) - ts(a)).total_seconds()


def pct(values, p):
    """Nearest-rank percentile; None for an empty list."""
    if not values:
        return None
    v = sorted(values)
    k = max(1, -(-len(v) * p // 100))
    return float(v[int(k) - 1])


def med(values):
    return float(statistics.median(values)) if values else None


def is_ci_test_pr(pr):
    """A pull request opened only to test CI: closed without merging, and its
    branch is under tmp/, test/ or demo/ or its title calls it a throwaway or
    says not to merge it."""
    if pr["state"] != "closed" or pr.get("merged_at"):
        return False
    ref = pr["head"]["ref"]
    title = pr["title"].lower()
    return (ref.startswith(("tmp/", "test/", "demo/"))
            or "throwaway" in title or "do not merge" in title)


def load(cache, repo):
    runs = {}
    for w in WINDOWS:
        path = os.path.join(cache, repo, f"runs-{w}.jsonl")
        for line in open(path):
            r = json.loads(line)
            runs[r["id"]] = r
    jobs = {}
    jdir = os.path.join(cache, repo, "jobs")
    for name in os.listdir(jdir):
        if name.endswith(".json"):
            jobs[int(name[:-5])] = json.load(open(os.path.join(jdir, name)))
    pulls = json.load(open(os.path.join(cache, repo, "pulls.json")))
    return runs, jobs, pulls


def window_of(t):
    for w, (a, b) in WINDOWS.items():
        if a <= t < b:
            return w
    return None


def started(job):
    return bool(job.get("runner_name"))


def is_macos(job):
    return any("macos" in l.lower() for l in (job.get("labels") or []))


def minutes(job):
    return secs(job["started_at"], job["completed_at"]) / 60


class Repo:
    def __init__(self, cache, name):
        self.name = name
        self.cache = cache
        self.runs, self.jobs, self.pulls = load(cache, name)
        self.excluded_branches = {p["head"]["ref"]: p["number"]
                                  for p in self.pulls if is_ci_test_pr(p)}
        self.missing = set()
        pr_runs = [r for r in self.runs.values() if r["event"] == "pull_request"]
        self.excluded_runs = [r for r in pr_runs
                              if r["head_branch"] in self.excluded_branches]
        self.pr_runs = [r for r in pr_runs
                        if r["head_branch"] not in self.excluded_branches]
        # Pushes: pull-request runs grouped by head commit.
        by_sha = defaultdict(list)
        for r in self.pr_runs:
            by_sha[(r["head_branch"], r["head_sha"])].append(r)
        self.pushes = []
        for (branch, sha), rs in by_sha.items():
            t0 = min(r["created_at"] for r in rs)
            w = window_of(t0)
            if w is None:
                continue
            own = [r for r in rs if secs(t0, r["created_at"]) <= PUSH_EVENT_SPAN]
            later = [r for r in rs if secs(t0, r["created_at"]) > PUSH_EVENT_SPAN]
            self.pushes.append(dict(branch=branch, sha=sha, t0=t0, window=w,
                                    runs=own, later=later))

    def run_jobs(self, run, attempt=None):
        if run["conclusion"] == "skipped":
            return []
        js = self.jobs.get(run["id"])
        if js is None:
            self.missing.add(run["id"])
            return []
        if attempt is not None:
            return [j for j in js if j["run_attempt"] == attempt]
        # A re-run of failed jobs lists the jobs it kept under the new attempt
        # too, with a new id but the same name and times. They ran once, so
        # each is kept only at its earliest attempt.
        seen, out = set(), []
        for j in sorted(js, key=lambda j: j["run_attempt"]):
            key = (j["name"], j["started_at"], j["completed_at"])
            if started(j) and key in seen:
                continue
            seen.add(key)
            out.append(j)
        return out

    def push_figures(self, push):
        jobs = [j for r in push["runs"] for j in self.run_jobs(r, attempt=1)]
        cancelled = any(j["conclusion"] == "cancelled" for j in jobs) or any(
            r["conclusion"] == "cancelled" and r["run_attempt"] == 1 for r in push["runs"])
        n_started = sum(1 for j in jobs if started(j))
        ends = [j["completed_at"] for j in jobs if started(j) and j["completed_at"]]
        pending = any(started(j) and not j["completed_at"] for j in jobs)
        finish = secs(push["t0"], max(ends)) / 60 if ends and not pending else None
        return dict(cancelled=cancelled, jobs=n_started, finish=finish)

    def window_pushes(self, w):
        return [p for p in self.pushes if p["window"] == w]

    def window_runs(self, w):
        return [r for r in self.pr_runs if window_of(r["created_at"]) == w]

    def window_started_jobs(self, w):
        out = []
        for r in self.window_runs(w):
            out += [j for j in self.run_jobs(r) if started(j)]
        return out

    def per_pr_minutes(self, w):
        total = defaultdict(float)
        mac = defaultdict(float)
        for r in self.window_runs(w):
            for j in self.run_jobs(r):
                if started(j) and j["completed_at"]:
                    total[r["head_branch"]] += minutes(j)
                    if is_macos(j):
                        mac[r["head_branch"]] += minutes(j)
        return total, mac

    def floor_runs(self, w):
        return [r for r in self.runs.values()
                if r["path"] == FLOOR_WORKFLOW and r["head_branch"] == "main"
                and r["event"] != "pull_request" and window_of(r["created_at"]) == w]


def ended_early(job, decider):
    """The job succeeded with its decision step passing and its suite step
    skipped: the decision ended it before setup, not a failed or cancelled step."""
    steps = {s["name"]: s["conclusion"] for s in job.get("steps") or []}
    return (job["conclusion"] == "success"
            and steps.get(decider) == "success"
            and steps.get("Run the suites") == "skipped")


def fmt(x, nd=1):
    if x is None:
        return "none"
    if isinstance(x, int):
        return str(x)
    return f"{x:.{nd}f}"


def counts(repos):
    print("| Repository | Window | Runs (all events) | PR runs kept | PR runs excluded as CI tests | PR runs skipped whole | Pushes | Pushes with a cancelled run | Later-event runs | Started PR jobs | Reruns (attempt > 1) | Run records without jobs |")
    print("|---|---|---|---|---|---|---|---|---|---|---|---|")
    for rp in repos:
        for w in WINDOWS:
            allr = [r for r in rp.runs.values() if window_of(r["created_at"]) == w]
            kept = rp.window_runs(w)
            excl = [r for r in rp.excluded_runs if window_of(r["created_at"]) == w]
            skipped = sum(1 for r in kept if r["conclusion"] == "skipped")
            pushes = rp.window_pushes(w)
            canc = sum(1 for p in pushes if rp.push_figures(p)["cancelled"])
            later = sum(len(p["later"]) for p in pushes)
            sj = rp.window_started_jobs(w)
            reruns = sum(1 for j in sj if j["run_attempt"] > 1)
            nojobs = sum(1 for r in kept if r["conclusion"] != "skipped" and r["id"] not in rp.jobs)
            print(f"| {rp.name} | {w} | {len(allr)} | {len(kept)} | {len(excl)} | {skipped} | "
                  f"{len(pushes)} | {canc} | {later} | {len(sj)} | {reruns} | {nojobs} |")
    for rp in repos:
        if rp.excluded_branches:
            nums = ", ".join(f"#{n}" for n in sorted(rp.excluded_branches.values()))
            print(f"\n{rp.name} pull requests excluded as CI tests: {nums}")


def report(repos):
    print("## Jobs started per pull-request push\n")
    print("| Repository | Window | Pushes counted | Median | 90th percentile | Every push: count | Every push: median | Every push: 90th percentile |")
    print("|---|---|---|---|---|---|---|---|")
    for rp in repos:
        for w in WINDOWS:
            f = [rp.push_figures(p) for p in rp.window_pushes(w)]
            v = [x["jobs"] for x in f if not x["cancelled"]]
            a = [x["jobs"] for x in f]
            if not f:
                print(f"| {rp.name} | {w} | 0 | no pull-request pushes | no pull-request pushes | 0 | | |")
                continue
            print(f"| {rp.name} | {w} | {len(v)} | {fmt(med(v))} | {fmt(pct(v, 90))} | "
                  f"{len(a)} | {fmt(med(a))} | {fmt(pct(a, 90))} |")

    print("\n## Push to all checks finished (minutes)\n")
    print("| Repository | Window | Pushes counted | Median | 90th percentile | Every push: count | Every push: median | Every push: 90th percentile |")
    print("|---|---|---|---|---|---|---|---|")
    for rp in repos:
        for w in WINDOWS:
            f = [rp.push_figures(p) for p in rp.window_pushes(w)]
            v = [x["finish"] for x in f if not x["cancelled"] and x["finish"] is not None]
            a = [x["finish"] for x in f if x["finish"] is not None]
            if not f:
                print(f"| {rp.name} | {w} | 0 | no pull-request pushes | no pull-request pushes | 0 | | |")
                continue
            print(f"| {rp.name} | {w} | {len(v)} | {fmt(med(v))} | {fmt(pct(v, 90))} | "
                  f"{len(a)} | {fmt(med(a))} | {fmt(pct(a, 90))} |")

    print("\n## Queue time per started job (seconds)\n")
    print("| Repository | Window | Jobs | Median | 90th percentile | Max |")
    print("|---|---|---|---|---|---|")
    for rp in repos:
        for w in WINDOWS:
            v = [secs(j["created_at"], j["started_at"]) for j in rp.window_started_jobs(w)]
            if not v:
                print(f"| {rp.name} | {w} | 0 | no jobs | no jobs | no jobs |")
                continue
            print(f"| {rp.name} | {w} | {len(v)} | {fmt(med(v), 0)} | {fmt(pct(v, 90), 0)} | "
                  f"{fmt(max(v) if v else None, 0)} |")

    print("\n## Runner minutes per pull request\n")
    print("| Repository | Window | Pull requests | Median | 90th percentile | Total | macOS median | macOS 90th percentile | macOS total |")
    print("|---|---|---|---|---|---|---|---|---|")
    for rp in repos:
        for w in WINDOWS:
            total, mac = rp.per_pr_minutes(w)
            prs = sorted({r["head_branch"] for r in rp.window_runs(w)})
            t = [total.get(b, 0.0) for b in prs]
            m = [mac.get(b, 0.0) for b in prs]
            if not prs:
                print(f"| {rp.name} | {w} | 0 | no pull requests ran CI | | | | | |")
                continue
            print(f"| {rp.name} | {w} | {len(prs)} | {fmt(med(t))} | {fmt(pct(t, 90))} | "
                  f"{fmt(sum(t), 0)} | {fmt(med(m))} | {fmt(pct(m, 90))} | {fmt(sum(m), 0)} |")

    print("\n## Pull-request macOS minutes by workflow (three largest)\n")
    print("| Repository | Window | Workflow | macOS minutes |")
    print("|---|---|---|---|")
    for rp in repos:
        for w in WINDOWS:
            byw = defaultdict(float)
            for r in rp.window_runs(w):
                for j in rp.run_jobs(r):
                    if started(j) and j["completed_at"] and is_macos(j):
                        byw[r["path"]] += minutes(j)
            for path, m in sorted(byw.items(), key=lambda x: -x[1])[:3]:
                print(f"| {rp.name} | {w} | `{os.path.basename(path)}` | {fmt(m, 0)} |")

    print("\n## macOS floor runs on main\n")
    print("| Repository | Window | Runs | Conclusions | Jobs started per run (median) | macOS jobs per run (median) | Wall time median (min) | Wall time max (min) | macOS minutes total |")
    print("|---|---|---|---|---|---|---|---|---|")
    for rp in repos:
        for w in WINDOWS:
            rs = rp.floor_runs(w)
            if not rs and rp.name != "shirabe":
                continue
            per_jobs, per_mac, walls, macmin = [], [], [], 0.0
            concl = defaultdict(int)
            for r in rs:
                concl[r["conclusion"] or r["status"]] += 1
                js = [j for j in rp.run_jobs(r, attempt=r["run_attempt"]) if started(j)]
                per_jobs.append(len(js))
                per_mac.append(sum(1 for j in js if is_macos(j)))
                ends = [j["completed_at"] for j in js if j["completed_at"]]
                if ends:
                    walls.append(secs(r["run_started_at"], max(ends)) / 60)
                macmin += sum(minutes(j) for j in rp.run_jobs(r) if started(j) and is_macos(j) and j["completed_at"])
            c = ", ".join(f"{k} {v}" for k, v in sorted(concl.items())) or "none"
            print(f"| {rp.name} | {w} | {len(rs)} | {c} | {fmt(med(per_jobs))} | "
                  f"{fmt(med(per_mac))} | {fmt(med(walls))} | "
                  f"{fmt(max(walls) if walls else None)} | {fmt(macmin, 0)} |")

    print("\n## Jobs over their time limits (after window: pull-request runs and floor runs on main)\n")
    print("| Job | Limit (min) | Jobs | Median (min) | 90th percentile (min) | Max (min) | Over the limit |")
    print("|---|---|---|---|---|---|---|")
    for repo, path, prefix, limit in LIMITS:
        rp = next(x for x in repos if x.name == repo)
        rows = defaultdict(list)
        for r in rp.runs.values():
            if r["path"] != path or window_of(r["created_at"]) != "after":
                continue
            # Only runs whose jobs were read: pull-request runs (CI tests
            # left out) and floor runs on main.
            if r["id"] not in rp.jobs:
                continue
            if r["event"] == "pull_request" and r["head_branch"] in rp.excluded_branches:
                continue
            for j in rp.run_jobs(r):
                if not (started(j) and j["completed_at"]):
                    continue
                if j["name"] == prefix or j["name"].startswith(prefix + " "):
                    rows[j["name"]].append(minutes(j))
        for name in sorted(rows):
            v = rows[name]
            over = sum(1 for x in v if x > limit)
            print(f"| {name} | {limit} | {len(v)} | {fmt(med(v))} | {fmt(pct(v, 90))} | "
                  f"{fmt(max(v))} | {over} |")

    sh = next(x for x in repos if x.name == "shirabe")
    print("\n## shirabe: build-and-test-hosted's early exit, from shirabe#2627's merge\n")
    skipped, ran, ran_before = [], [], []
    for r in sh.pr_runs:
        for j in sh.run_jobs(r):
            if j["name"] != "build-and-test-hosted" or not started(j) or not j["completed_at"]:
                continue
            if j["created_at"] >= EARLY_EXIT_FROM:
                if (ended_early(j, "Look for an entry to run")):
                    skipped.append(minutes(j))
                else:
                    ran.append(minutes(j))
            elif window_of(j["created_at"]) == "after":
                ran_before.append(minutes(j))
    print("| Set | Jobs | Median (min) | Total (min) |")
    print("|---|---|---|---|")
    print(f"| Skipped its setup (from the merge) | {len(skipped)} | {fmt(med(skipped))} | {fmt(sum(skipped))} |")
    print(f"| Ran its setup (from the merge) | {len(ran)} | {fmt(med(ran))} | {fmt(sum(ran))} |")
    print(f"| Every run in the after window before the merge | {len(ran_before)} | {fmt(med(ran_before))} | {fmt(sum(ran_before))} |")

    print("\n## shirabe: local sign-off, from shirabe#2490's merge\n")
    sdir = os.path.join(repos[0].cache, "shirabe", "statuses")
    heads = [f for f in os.listdir(sdir) if f.endswith(".json")] if os.path.isdir(sdir) else []
    signed = 0
    for f in heads:
        st = json.load(open(os.path.join(sdir, f)))
        if any(s["context"].startswith("local-ci/") for s in st):
            signed += 1
    whole = 0
    for r in sh.pr_runs:
        if r["created_at"] < SIGNOFF_FROM:
            continue
        for j in sh.run_jobs(r):
            if ended_early(j, "Look for local sign-offs"):
                whole += 1
    print("| Measure | Count |")
    print("|---|---|")
    print(f"| Pull-request heads read | {len(heads)} |")
    print(f"| Heads carrying any local-ci/ sign-off status | {signed} |")
    print(f"| Jobs that ended early on a sign-off | {whole} |")
    # With no job ended early nothing was saved; any other count would need a
    # comparison set, which this report doesn't define.
    print(f"| Minutes saved | {0 if whole == 0 else 'not computed'} |")
    print(f"\nRun records whose jobs were not read: {sum(len(x.missing) for x in repos)}")


def main():
    args = [a for a in sys.argv[1:] if a != "--counts"]
    if len(args) != 1 or args[0].startswith("-"):
        sys.exit("usage: analyze.py <cache-dir> [--counts]")
    cache = args[0]
    missing = [os.path.join(r, f"runs-{w}.jsonl") for r in REPOS for w in WINDOWS
               if not os.path.isfile(os.path.join(cache, r, f"runs-{w}.jsonl"))]
    if missing:
        sys.exit(f"analyze.py: {cache} is not a complete collect.py cache; "
                 f"missing {missing[0]} (run collect.py first)")
    repos = [Repo(cache, r) for r in REPOS]
    if "--counts" in sys.argv:
        counts(repos)
    else:
        report(repos)


if __name__ == "__main__":
    main()
