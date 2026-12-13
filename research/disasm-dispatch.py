import pefile
from capstone import Cs, CS_ARCH_X86, CS_MODE_64
from capstone.x86 import X86_OP_MEM, X86_REG_RIP

path = r'C:\Users\dellwithit\AppData\Local\Temp\opencode\re\work\OememSmiCore_PE32.bin'
raw = open(path, 'rb').read()[4:]
pe = pefile.PE(data=raw)
base = pe.OPTIONAL_HEADER.ImageBase
text = [s for s in pe.sections if s.Name.startswith(b'.text')][0]
tdata = raw[text.PointerToRawData:text.PointerToRawData+text.SizeOfRawData]
tva = base + text.VirtualAddress

# find function start: scan backwards from QSET cmp (fileoff 0x182F -> text offset 0x182F-0x2A0)
qoff = 0x182F - text.VirtualAddress
i = qoff
# walk back over int3 padding
while i > 0 and tdata[i-1] == 0xCC:
    i -= 1
start = i
print(f"function start guess: fileoff 0x{start+text.VirtualAddress:X} VA 0x{tva+start:X}")

md = Cs(CS_ARCH_X86, CS_MODE_64)
md.detail = True
end_off = 0x1B0C - text.VirtualAddress
for ins in md.disasm(tdata[start:end_off+0x10], tva + start):
    note = ''
    for op in ins.operands:
        if op.type == X86_OP_MEM and op.mem.base == X86_REG_RIP:
            note = f'   ; 0x{ins.address + ins.size + op.mem.disp:X}'
    mark = '>>>' if '0x54455351' in ins.op_str else '   '
    print(f"{mark} 0x{ins.address:X}: {ins.mnemonic:8} {ins.op_str}{note}")
