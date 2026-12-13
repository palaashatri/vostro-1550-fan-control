import pefile
from capstone import Cs, CS_ARCH_X86, CS_MODE_64
from capstone.x86 import X86_OP_MEM, X86_REG_RIP

path = r'C:\Users\dellwithit\AppData\Local\Temp\opencode\re\work\OememSmiCore_PE32.bin'
raw = open(path, 'rb').read()[4:]
pe = pefile.PE(data=raw)
base = pe.OPTIONAL_HEADER.ImageBase
text = [s for s in pe.sections if s.Name.startswith(b'.text')][0]
tva = base + text.VirtualAddress
tdata = raw[text.PointerToRawData:text.PointerToRawData+text.SizeOfRawData]

md = Cs(CS_ARCH_X86, CS_MODE_64)
md.detail = True

def window(center_off, back=0x120, fwd=0x200, label=''):
    print(f"\n===== {label} around fileoff 0x{center_off:X} (VA 0x{base+center_off:X}) =====")
    start = max(0, center_off - back)
    code = tdata[start:center_off+fwd]
    for ins in md.disasm(code, tva + start):
        note = ''
        for op in ins.operands:
            if op.type == X86_OP_MEM and op.mem.base == X86_REG_RIP:
                tgt = ins.address + ins.size + op.mem.disp
                note = f'   ; 0x{tgt:X}'
        mark = '>>>' if ins.address == tva + center_off else '   '
        print(f"{mark} 0x{ins.address:X}: {ins.mnemonic:8} {ins.op_str}{note}")

window(0x182F, label='QSET imm')
window(0x5184, back=0x80, fwd=0x140, label='F600 imm')
