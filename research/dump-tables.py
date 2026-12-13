import pefile, struct
from capstone import Cs, CS_ARCH_X86, CS_MODE_64

path = r'C:\Users\dellwithit\AppData\Local\Temp\opencode\re\work\OememSmiCore_PE32.bin'
raw = open(path, 'rb').read()[4:]
pe = pefile.PE(data=raw)
base = pe.OPTIONAL_HEADER.ImageBase

def rva_to_off(rva):
    for s in pe.sections:
        if s.VirtualAddress <= rva < s.VirtualAddress + s.SizeOfRawData:
            return s.PointerToRawData + (rva - s.VirtualAddress)
    return None

def dump_table(rva, count=48, label=''):
    print(f"\n=== table {label} at RVA 0x{rva:X} ===")
    off = rva_to_off(rva)
    for i in range(count):
        e = raw[off + i*32: off + i*32 + 32]
        vals = struct.unpack('<8I', e)
        q0, q1 = struct.unpack('<QQ', e[:16])
        print(f"[{i:3}] +00 q={q0:#x} +08 q={q1:#x} +10={vals[4]:#x} +14={vals[5]:#x} +18={vals[6]:#x} +1C={vals[7]:#x}")

dump_table(0x12870, 40, 'sel2 (0x12870)')
dump_table(0x128B0, 40, 'sel1/def (0x128B0)')

# search tables region (.data) for fan token ids as dwords
data_sec = [s for s in pe.sections if s.Name.startswith(b'.data')][0]
dstart = data_sec.PointerToRawData
dend = dstart + data_sec.SizeOfRawData
for tok in [0x02FD, 0x02FE, 0x0332, 0x0333, 0x0334, 0x0335, 0x0405, 0x0406, 0xF600, 0xF610, 0x007D]:
    pat = struct.pack('<I', tok)
    hits = []
    i = raw.find(pat, dstart, dend)
    while i >= 0 and len(hits) < 6:
        hits.append(i - dstart + data_sec.VirtualAddress)
        i = raw.find(pat, i + 1, dend)
    if hits:
        print(f"token 0x{tok:X} in .data at RVA: {[hex(h) for h in hits]}")
