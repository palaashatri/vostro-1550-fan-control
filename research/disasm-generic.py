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

md = Cs(CS_ARCH_X86, CS_MODE_64)
md.detail = True
insns = list(md.disasm(tdata, tva))

def show(sva, eva, label):
    print(f"\n===== {label} 0x{sva:X}..0x{eva:X} =====")
    for ins in insns:
        if sva <= ins.address < eva:
            note = ''
            for op in ins.operands:
                if op.type == X86_OP_MEM and op.mem.base == X86_REG_RIP:
                    note = f'   ; 0x{ins.address + ins.size + op.mem.disp:X}'
            print(f"0x{ins.address:X}: {ins.mnemonic:8} {ins.op_str}{note}")

show(base+0x9F7C, base+0xA050, 'generic token handler 0x9F7C')
show(base+0x1C38, base+0x1DA8, 'WRITE special tokens 0x1C38')
