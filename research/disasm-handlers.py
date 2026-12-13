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
by_addr = {i.address: i for i in insns}

def show(start_va, end_va, label):
    print(f"\n===== {label} 0x{start_va:X}..0x{end_va:X} =====")
    for ins in insns:
        if start_va <= ins.address < end_va:
            note = ''
            for op in ins.operands:
                if op.type == X86_OP_MEM and op.mem.base == X86_REG_RIP:
                    note = f'   ; 0x{ins.address + ins.size + op.mem.disp:X}'
            print(f"0x{ins.address:X}: {ins.mnemonic:8} {ins.op_str}{note}")

show(base+0x1DA8, base+0x1EC8, 'READ sel0 handler')
show(base+0x2D40, base+0x2D80, 'sel1/2 stubs')
