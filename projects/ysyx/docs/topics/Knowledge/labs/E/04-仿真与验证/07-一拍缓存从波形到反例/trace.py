"""Reference model works on a list of accepted but undelivered items."""
import sys, pathlib
from itertools import product
base = pathlib.Path("build")
reset = (1,0,0,0)
seq = [reset,(0,1,0,5),(0,1,0,3),(0,1,1,3),(0,0,1,0),(0,0,1,0)]
targets = []
for old, r, v, t, x in product(range(-1,8), range(2),range(2),range(2),range(8)):
    seq.append(reset)
    if old >= 0:
        seq.append((0,1,0,old))
    targets.append(len(seq))
    seq.append((r,v,t,x))

if sys.argv[1] == 'emit':
    (base/'input.txt').write_text(''.join(f'{r} {v} {t} {x:03b}\n' for r,v,t,x in seq))
    sys.exit(0)

lines = [l.split() for l in (base/'out').read_text().splitlines() if l.startswith('EDGE ')]
if len(lines) != len(seq):
    sys.exit('INCOMPLETE trace')
q = []
covered = set()
for i, ((r,v,t,x), row) in enumerate(zip(seq,lines)):
    if len(row) != 8 or row[1] != str(i):
        sys.exit('INCOMPLETE fields')
    if i in targets:
        covered.add((tuple(q),r,v,t,x))
    def check(where,observed,wanted):
        if observed != str(wanted):
            sys.exit(f'MISMATCH edge={i} {where} observed={observed} expected={wanted}')
    def state(where,fields):
        check(where+'.valid',fields[1],int(bool(q)))
        if q:
            check(where+'.data',fields[2],format(q[0],'03b'))
    if i:
        state('pre',row[2:5])
    if r:
        check('reset.ready',row[2],0)
        q.clear()
    else:
        if t and q:
            q.pop()
        check('pre.ready',row[2],int(not q))
        if v and not q:
            q.append(x)
    state('post',row[5:8])
    check('post.ready',row[5],int(not r and (t or not q)))
if len(covered) != 576:
    sys.exit('INCOMPLETE coverage')
print(f'edges={len(seq)} bins={len(covered)}')
