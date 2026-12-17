import struct,subprocess
from pathlib import Path
f = Path("map")
data = f.read_bytes()
assert data[:6] == b"\x7fELF\x02\x01"
phoff, = struct.unpack_from("<Q", data, 32)
size,n = struct.unpack_from("<HH", data, 54)
symbols = {l[2]:int(l[0],16) for l in
           map(str.split, subprocess.check_output(["nm", "map"],text=True).splitlines())
           if len(l)==3 and l[2] in ("total","spare")}
for name in ["total","spare"]:
    addr = symbols[name] + (16383 if name=="spare" else 0)
    for i in range(n):
        kind,flags,off,start,_,filesz,memsz,align = struct.unpack_from(
            "<IIQQQQQQ",data,phoff+i*size)
        delta = addr-start
        if kind != 1 or not 0 <= delta < memsz:
            continue
        print(name,hex(addr),hex(start),hex(off),hex(filesz),hex(memsz))
        if delta < filesz:
            print(name,"file",data[off+delta:off+delta+4].hex())
        else:
            print(name,"zero")
        break
