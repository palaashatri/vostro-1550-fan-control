import os, struct, re

root = r'C:\Users\dellwithit\AppData\Local\Temp\opencode\re\work\BIOS_00.bin.dump'
addrs = [0xDAFE7F98, 0xDAFE5018]
pats = {hex(a): struct.pack('<I', a) for a in addrs}

for dirpath, _, files in os.walk(root):
    for fn in files:
        if fn != 'body.bin':
            continue
        p = os.path.join(dirpath, fn)
        try:
            data = open(p, 'rb').read()
        except Exception:
            continue
        for label, pat in pats.items():
            i = data.find(pat)
            if i >= 0:
                print(f"{label} in {os.path.relpath(p, root)} @0x{i:X}")
        # Dell/Token strings (case sensitive-ish)
        for m in re.finditer(rb'[\x20-\x7e]{6,}', data):
            s = m.group()
            if b'Dell' in s or b'Token' in s or b'QSET' in s:
                print(f"STR {os.path.relpath(p, root)} @0x{m.start():X}: {s[:80]!r}")
                break
