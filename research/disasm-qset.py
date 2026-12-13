import pefile, struct, sys
from capstone import Cs, CS_ARCH_X86, CS_MODE_32, CS_MODE_64

path = r'C:\Users\dellwithit\AppData\Local\Temp\opencode\re\work\BIOS_00.bin.dump\2 BIOS region\3 7A9354D9-0468-444A-81CE-0BF617D890DF\8 AmiBoardInfo\1 Compressed section\0 PE32 image section\body.bin'
pe = pefile.PE(path)
print(f"Machine: 0x{pe.FILE_HEADER.Machine:X} ImageBase: 0x{pe.OPTIONAL_HEADER.ImageBase:X}")
secs = []
for s in pe.sections:
    name = s.Name.decode(errors='replace').strip('\x00')
    print(f"{name:8} VA=0x{s.VirtualAddress:X} VS=0x{s.Misc_VirtualSize:X} RawPtr=0x{s.PointerToRawData:X} RawSz=0x{s.SizeOfRawData:X}")
    secs.append((name, s.VirtualAddress, s.Misc_VirtualSize, s.PointerToRawData, s.SizeOfRawData))

with open(path, 'rb') as f:
    data = f.read()

def fileoff_to_va(off):
    for name, va, vs, rp, rs in secs:
        if rp <= off < rp + rs:
            return pe.OPTIONAL_HEADER.ImageBase + va + (off - rp)
    return None

def va_to_fileoff(va):
    rva = va - pe.OPTIONAL_HEADER.ImageBase
    for name, sva, vs, rp, rs in secs:
        if sva <= rva < sva + rs:
            return rp + (rva - sva)
    return None

qoff = data.find(b'QSET')
print(f"QSET string fileoff=0x{qoff:X}")
qva = fileoff_to_va(qoff)
print(f"QSET VA=0x{qva:X}")

is64 = pe.FILE_HEADER.Machine == 0x8664
md = Cs(CS_ARCH_X86, CS_MODE_64 if is64 else CS_MODE_32)
md.detail = False

# search .text for absolute references to QSET VA (little-endian imm32/imm64 substring)
text = [s for s in secs if s[0] == '.text'][0]
tdata = data[text[3]:text[3]+text[4]]
tbase_va = pe.OPTIONAL_HEADER.ImageBase + text[1]

needle = struct.pack('<I', qva)
hits = []
start = 0
while True:
    i = tdata.find(needle, start)
    if i < 0: break
    hits.append(i)
    start = i + 1
print(f"imm32 refs to QSET VA in .text: {[hex(tbase_va+h) for h in hits]}")

# also search for the dword constant 0x54455351 itself ('QSET' as immediate compare)
needle2 = struct.pack('<I', 0x54455351)
hits2 = []
start = 0
while True:
    i = tdata.find(needle2, start)
    if i < 0: break
    hits2.append(i)
    start = i + 1
print(f"imm32 0x54455351 compares in .text: {[hex(tbase_va+h) for h in hits2]}")

def disasm_at(va, back=0x60, fwd=0x140, label=''):
    off = va_to_fileoff(va)
    if off is None:
        print(f"{label} VA 0x{va:X} not in any section")
        return
    start_off = max(0, off - back)
    code = data[start_off:off+fwd]
    base = va - (off - start_off)
    print(f"\n--- {label} around VA 0x{va:X} (fileoff 0x{off:X}) ---")
    for ins in md.disasm(code, base):
        mark = '>>>' if ins.address == va else '   '
        print(f"{mark} 0x{ins.address:X}: {ins.mnemonic:8} {ins.op_str}")

for h in hits:
    disasm_at(tbase_va + h, label='QSET VA ref')
for h in hits2:
    disasm_at(tbase_va + h, label='QSET imm ref')
