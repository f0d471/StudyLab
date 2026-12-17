import sys
from pathlib import Path

symbols, scope, changes = {}, [], {}
for line in Path('build/slot.vcd').read_text().splitlines():
    line = line.strip()
    if line.startswith('$scope '):
        scope.append(line.split()[2])
    elif line.startswith('$upscope'):
        scope.pop()
    elif line.startswith('$var ') and scope == ['tb']:
        w = line.split()
        if w[4] in ('ready','valid','dout','clk'):
            symbols[w[3]] = (w[4],int(w[2]))
    elif line.startswith('#'):
        batch = changes.setdefault(int(line[1:]),[])
    elif line and line[0] in 'b01zx':
        v,k = line[1:].split() if line[0]=='b' else (line[0],line[1:])
        if k in symbols:
            name,width=symbols[k]
            batch.append((name,v.rjust(width,v[0] if v[0] in 'xz' else '0')))

values,summary = {},[]
for stamp,batch in sorted(changes.items()):
    old = values.copy()
    values.update(batch)
    if old.get('clk') == '0' and values['clk']=='1':
        pre = old.copy()
        post = values.copy()
        summary.append((pre, post))
rows = [s.split() for s in Path('build/out').read_text().splitlines() if s.startswith('EDGE ')]
if not rows or len(summary)!=len(rows):
    sys.exit('INCOMPLETE snapshots')
for i,(row,states) in enumerate(zip(rows,summary)):
    flat = [snap[name] for snap in states for name in ('ready','valid','dout')]
    if flat!=row[2:]:
        sys.exit(f'SNAPSHOT mismatch edge={i} got={flat} want={row[2:]}')
print('matched edges',len(summary))
