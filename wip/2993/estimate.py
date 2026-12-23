"""Simulate the pool over the survey's wall times, launched in cost-row order."""
import os
BENCH_DIR = os.environ['BENCH_DIR']
import heapq
w = {}
cases = []
cpu = 0
for l in list(open(BENCH_DIR + '/t1/times.tsv')) + list(open(BENCH_DIR + '/t2/times.tsv')):
    n, rc, wall, u, s, _ = l.rstrip('\n').split('\t')
    if n.endswith('_test.sh'):
        w[n] = float(wall)
        cpu = 0
    else:
        cases.append(float(wall))
cost = {}
for l in open('skills/coordinate/check-skill.tsv'):
    f = l.rstrip('\n').split('\t')
    if f[0] == 'cost':
        cost[f[1]] = int(f[2])
print(len(w), 'suites,', len(cases), 'cases; not measured:', sorted(set(cost) - set(w)))
print('suite wall sum %d, cpu sum %d, case wall sum %d' % (sum(w.values()), cpu, sum(cases)))


def pool(items, j):
    h = [0.0] * j
    for x in items:
        heapq.heappush(h, heapq.heappop(h) + x)
    return max(h)


old = [w[n] for n in sorted(w, key=lambda n: -cost.get(n, 0))]
new = sorted(w.values(), reverse=True)
for j in (4, 6, 8, 15, 16):
    print('jobs %2d: suites %5d old order, %5d refreshed; cases serial %4d, parallel %4d'
          % (j, pool(old, j), pool(new, j), sum(cases), pool(cases, j)))
