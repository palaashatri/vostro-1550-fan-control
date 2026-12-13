import os, struct

root = r'C:\Users\dellwithit\AppData\Local\Temp\opencode\re\work\BIOS_00.bin.dump'
cmds = [0x79, 0x7B, 0x7C, 0x7D]

def count_occ(data, pat):
    n = 0
    i = data.find(pat)
    while i >= 0:
        n += 1
        i = data.find(pat, i + 1)
    return n

for dirpath, _, files in os.walk(root):
    for fn in files:
        if not fn.endswith('.bin'):
            continue
        p = os.path.join(dirpath, fn)
        try:
            data = open(p, 'rb').read()
        except Exception:
            continue
        if len(data) < 1000:
            continue
        score = 0
        detail = []
        for c in cmds:
            # mov dword [rsp+disp8], imm32  -> C7 44 24 xx <imm32>
            pat_mov = b'\xC7\x44\x24'
            # cmp al, imm8 -> 3C xx ; cmp eax, imm32 -> 3D xx000000
            n_cmp8 = count_occ(data, bytes([0x3C, c]))
            n_cmp32 = count_occ(data, bytes([0x3D, c, 0, 0, 0]))
            # mov [rsp+disp], imm32 containing cmd byte as imm32 value
            imm = struct.pack('<I', c)
            n_mov = 0
            idx = data.find(pat_mov)
            while idx >= 0:
                if data[idx+4:idx+8] == imm:
                    n_mov += 1
                idx = data.find(pat_mov, idx + 1)
            if n_cmp8 or n_cmp32 or n_mov:
                detail.append(f"0x{c:X}: cmp8={n_cmp8} cmp32={n_cmp32} mov={n_mov}")
                score += n_cmp8 + n_cmp32 + n_mov
        if score >= 3 and len(detail) >= 2:
            print(f"{os.path.relpath(p, root)}")
            for d in detail:
                print(f"   {d}")
