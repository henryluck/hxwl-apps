#!/usr/bin/env python3
import sys, os
arch, outdir = sys.argv[1], sys.argv[2]
os.makedirs(outdir, exist_ok=True)
data = open(archive := sys.argv[1], 'rb').read()
assert data[:8] == b'!<arch>\n', 'not an ar archive'
off = 8
n = 0
seen = {}
while off + 60 <= len(data):
    hdr = data[off:off+60]
    raw = hdr[0:16].decode('ascii', 'replace').strip()
    size = int(hdr[48:58])
    body_off = off + 60
    body = data[body_off:body_off+size]
    if raw in ('/', '//', '/SYMTAB/', '__.SYMDEF'):
        off = body_off + size
        if off % 2: off += 1
        continue
    name = raw.rstrip('/')
    if name.startswith('#1/'):
        namelen = int(name[3:])
        name = body[:namelen].decode('utf-8', 'replace').rstrip(chr(0))
        body = body[namelen:]
    seen[name] = seen.get(name, 0) + 1
    if seen[name] > 1:
        name = f'{name}.{seen[name]}'
    open(os.path.join(outdir, name), 'dup' if False else 'wb').write(body)
    n += 1
    off = body_off + size
    if off % 2: off += 1
print(n)
