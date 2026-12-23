"""List survey rows whose wall time is far over their CPU time, and compare
CPU with the committed cost row."""
import os
BENCH_DIR = os.environ['BENCH_DIR']
import statistics
cost = {}
for l in open('skills/coordinate/check-skill.tsv'):
    f = l.rstrip('\n').split('\t')
    if f[0] == 'cost':
        cost[f[1]] = int(f[2])
rows = []
for l in open(BENCH_DIR + '/t1/times.tsv'):
    n, rc, w, u, s, load = l.rstrip('\n').split('\t')
    rows.append((n, float(w), float(u) + float(s), float(load)))
med = statistics.median(w / c for _, w, c, _ in rows if c > 5)
print('rows', len(rows), 'median wall/cpu %.2f' % med, 'load range', min(r[3] for r in rows), max(r[3] for r in rows))
print('wall/cpu over 1.5 times the median, wall over 20 s:')
for n, w, c, load in sorted(rows, key=lambda r: -r[1]):
    if w > 20 and w / c > 1.5 * med:
        print('  %-48s wall %4d cpu %4d load %.0f row %s' % (n, w, c, load, cost.get(n, '-')))
r = sorted(((c / cost[n], n, c, cost[n]) for n, _, c, _ in rows if cost.get(n, 0) >= 20))
print('cpu/row median %.2f' % statistics.median(x[0] for x in r))
for x in r[:5] + r[-8:]:
    print('  %.2f %s measured %d row %d' % x)
