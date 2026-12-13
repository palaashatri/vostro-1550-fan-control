import os, struct

root = r'C:\Users\dellwithit\AppData\Local\Temp\opencode\re\work\BIOS_00.bin.dump'
tokens = [0x02FD, 0x02FE, 0x0332, 0x0333, 0x0334, 0x0335, 0x0405, 0x0406, 0xF600, 0xF610, 0x007D]
pats = {t: struct.pack('<I', t) for t in tokens}

results = []
for dirpath, _, files in os.walk(root):
    for fn in files:
        if not fn.endswith('.bin'):
            continue
        p = os.path.join(dirpath, fn)
        try:
            data = open(p, 'rb').read()
        except Exception:
            continue
        hits = {}  # token -> [offsets]
        for t, pat in pats.items():
            offs = []
            i = data.find(pat)
            while i >= 0 and len(offs) < 20:
                offs.append(i)
                i = data.find(pat, i + 1)
            if offs:
                hits[t] = offs
        if len(hits) < 3:
            continue
        # cluster check: any two hits within 256 bytes?
        alloff = sorted((o, t) for t, os_ in hits.items() for o in os_)
        clustered = False
        for a in range(len(alloff)):
            for b in range(a + 1, len(alloff)):
                if alloff[b][0] - alloff[a][0] <= 256 and alloff[b][1] != alloff[a][1]:
                    clustered = True
                    break
            if clustered:
                break
        if clustered:
            rel = os.path.relpath(p, root)
            results.append((rel, {hex(t): [hex(o) for o in os_] for t, os_ in hits.items()}))

for rel, hits in results:
    print(rel)
    for t, offs in hits.items():
        print(f"   {t}: {', '.join(offs[:6])}")
print(f"\ntotal clustered files: {len(results)}")
