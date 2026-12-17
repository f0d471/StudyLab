from pathlib import Path
from sys import argv

rows = [r.split() for r in Path('build/golden').read_text().splitlines() if r.startswith('EDGE ')]
mode = argv[1]
if mode == 'corrupt':
    rows[3][4] = '011'
elif mode == 'truncate':
    rows.pop()
elif mode == 'reorder':
    rows[1],rows[2] = rows[2],rows[1]
elif mode == 'empty':
    rows[4][6] = '1'
else:
    raise ValueError(mode)
Path('build/out').write_text(''.join(' '.join(row)+'\n' for row in rows))
