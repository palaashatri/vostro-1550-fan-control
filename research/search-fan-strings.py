import os, re

root = r'C:\Users\dellwithit\AppData\Local\Temp\opencode\re\work\BIOS_00.bin.dump'
hits = []
for dirpath, _, files in os.walk(root):
    if 'AMITSE' not in dirpath:
        continue
    for fn in files:
        if not fn.endswith('.bin'):
            continue
        p = os.path.join(dirpath, fn)
        try:
            data = open(p, 'rb').read()
        except Exception:
            continue
        for m in re.finditer(rb'(?:[\x20-\x7e]\x00){5,}', data):
            s = m.group().decode('utf-16le')
            if 'Fan' in s or 'fan' in s or 'Thermal' in s or 'Cooling' in s or 'fan' in s.lower():
                hits.append((os.path.relpath(p, root), m.start(), s))
for rel, off, s in hits[:60]:
    print(f"0x{off:X} {s!r}  [{rel.split(chr(92))[-3] if len(rel.split(chr(92)))>2 else rel}]")
print(f"total: {len(hits)}")
