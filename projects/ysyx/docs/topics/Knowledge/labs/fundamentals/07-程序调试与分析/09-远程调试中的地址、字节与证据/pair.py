import sys,re
from pathlib import Path
addr=int(sys.argv[1],16)
packets=Path('build/remote.log').read_text(encoding="latin-1").splitlines()
values=[]
armed=set()
stopped=False
pending=False
for line in packets:
    tx=re.search(r'Sending packet: \$([^#]+)#([0-9a-f]{2})',line)
    if tx:
        body,ck=tx.groups()
        pending=body==f'm{addr:x},4'
        if pending and sum(body.encode())%256!=int(ck,16):
            sys.exit("bad request checksum")
        if body.startswith("Z0,"): armed.add(body[3:])
        if body.startswith("z0,"): armed.discard(body[3:])
    rx=re.search(r'Packet received: (\S+)',line)
    if rx:
        raw=rx[1]
        if raw.startswith("T05") and armed: stopped=True
        if pending:
            if not re.fullmatch('[0-9a-f]{8}',raw):sys.exit("invalid response")
            values.append((raw,int.from_bytes(bytes.fromhex(raw),"little"),stopped))
            pending=False
if len(values)!=2 or [v[2] for v in values]!=[False,True]:sys.exit(str(values))
for name,(raw,v,_) in zip(["before","after"],values):print(name,raw,v)
if not armed:print("breakpoint retired")
