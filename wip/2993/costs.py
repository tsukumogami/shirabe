"""costs.py: rewrite coordinate's cost rows from the survey files, later files winning.
Refuses a suite that failed or has no figure. Rows are exactly the suites on disk."""
import os
BENCH_DIR = os.environ['BENCH_DIR']
import glob
J = BENCH_DIR + '/'
TSV = 'skills/coordinate/check-skill.tsv'
rows = {}
for d in sorted(glob.glob(J + 't[0-9]/times.tsv')):
    for l in open(d):
        n, rc, wall, user, system, load = l.rstrip('\n').split('\t')
        assert int(rc) in (0, 87), l
        rows[n] = 0 if rc == "87" else max(1, round(float(user) + float(system)))
suites = [os.path.basename(p) for p in glob.glob('skills/coordinate/scripts/*_test.sh')]
missing = [s for s in suites if s not in rows]
assert not missing, missing
lines = open(TSV).read().split('\n')
idx = [i for i, l in enumerate(lines) if l.startswith('cost\t')]
c0 = next(i for i, l in enumerate(lines) if l.startswith('# cost <suite>'))
comment = """# cost <suite> <seconds>: the suite's CPU seconds (user plus system). Suites
# launch costliest first; a suite with no row launches after the rest. Every
# row was measured in one survey on a 32-core host, each suite through
# `run-tests.sh --suite`, several at a time, so the rows are on one scale.
# coordinate-takeover-load_engine_test.sh stands at the cost of its skip,
# which is all it does where CI is unset. With CI set it runs in full, for
# minutes, and its own-slice row below, not its cost, decides which gate slice
# runs it.""".split('\n')
new = ['cost\t%s\t%d' % (s, rows[s]) for s in sorted(suites, key=lambda s: (-rows[s], s))]
lines[c0:idx[-1] + 1] = comment + new
open(TSV, 'w').write('\n'.join(lines))
print(len(new), 'rows, total', sum(rows[s] for s in suites))
