import pefile
from capstone import Cs, CS_ARCH_X86, CS_MODE_64

path = r'C:\Users\dellwithit\AppData\Local\Temp\opencode\re\work\OememSmiCore_PE32.bin'
raw = open(path, 'rb').read()[4:]
pe = pefile.PE(data=raw)
base = pe.OPTIONAL_HEADER.ImageBase
text = [s for s in pe.sections if s.Name.startswith(b'.text')][0]
tdata = raw[text.PointerToRawData:text.PointerToRawData+text.SizeOfRawData]
tva = base + text.VirtualAddress

md = Cs(CS_ARCH_X86, CS_MODE_64)
md.detail = True
targets = {0x180001B1C, 0x180001C38, 0x18000541A, 0x180001B0C, 0x180001B14, 0x180009F7C}
qset_va = base + 0x182F
count = 0
for ins in md.disasm(tdata, tva):
    count += 1
    # QSET immediate?
    if '0x54455351' in ins.op_str:
        print(f"QSET-imm 0x{ins.address:X}: {ins.mnemonic} {ins.op_str}")
    # calls to targets
    if ins.mnemonic == 'call':
        try:
            t = int(ins.op_str, 16)
            if t in targets:
                print(f"call 0x{ins.address:X} -> 0x{t:X}")
        except Exception:
            pass
    # lea/mov referencing QSET string VA
    if hex(qset_va)[2:] in ins.op_str.lower():
        print(f"QSET-addr 0x{ins.address:X}: {ins.mnemonic} {ins.op_str}")
print(f"linear sweep instructions: {count}")
