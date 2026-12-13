import pefile, re
from capstone import Cs, CS_ARCH_X86, CS_MODE_64
from capstone.x86 import X86_OP_MEM, X86_REG_RIP

path = r'C:\Users\dellwithit\AppData\Local\Temp\opencode\re\work\BIOS_00.bin.dump\2 BIOS region\3 7A9354D9-0468-444A-81CE-0BF617D890DF\8 AmiBoardInfo\1 Compressed section\0 PE32 image section\body.bin'
pe = pefile.PE(path)
base = pe.OPTIONAL_HEADER.ImageBase
with open(path, 'rb') as f:
    data = f.read()

text = [s for s in pe.sections if s.Name.startswith(b'.text')][0]
code = data[text.PointerToRawData:text.PointerToRawData+text.SizeOfRawData]
tva = base + text.VirtualAddress
print(f".text VA=0x{tva:X} len=0x{len(code):X}")

md = Cs(CS_ARCH_X86, CS_MODE_64)
md.detail = True
for ins in md.disasm(code, tva):
    note = ''
    for op in ins.operands:
        if op.type == X86_OP_MEM and op.mem.base == X86_REG_RIP:
            target = ins.address + ins.size + op.mem.disp
            note = f'   ; -> 0x{target:X}'
            off = target - base
            # if target in file, show qword/string preview
            for s in pe.sections:
                if s.VirtualAddress <= off < s.VirtualAddress + max(s.Misc_VirtualSize, s.SizeOfRawData):
                    foff = s.PointerToRawData + (off - s.VirtualAddress)
                    chunk = data[foff:foff+24]
                    asc = ''.join(chr(c) if 32 <= c < 127 else '.' for c in chunk)
                    note += f' [{asc}]'
                    break
    print(f"0x{ins.address:X}: {ins.mnemonic:8} {ins.op_str}{note}")

print("\n=== strings around QSET (fileoff 0x98F1) ===")
qoff = data.find(b'QSET')
region = data[max(0,qoff-0x300):qoff+0x300]
for m in re.finditer(rb'[\x20-\x7e]{5,}', region):
    print(f"  fileoff 0x{max(0,qoff-0x300)+m.start():X}: {m.group().decode()}")
print("\n=== hexdump around QSET ===")
start = qoff - 0x40
for i in range(start, qoff + 0x80, 16):
    chunk = data[i:i+16]
    asc = ''.join(chr(c) if 32 <= c < 127 else '.' for c in chunk)
    print(f"0x{i:05X}: {' '.join(f'{c:02X}' for c in chunk):48} {asc}")
