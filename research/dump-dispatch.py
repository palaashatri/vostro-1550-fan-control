import pefile, struct

path = r'C:\Users\dellwithit\AppData\Local\Temp\opencode\re\work\OememSmiCore_PE32.bin'
raw = open(path, 'rb').read()[4:]
pe = pefile.PE(data=raw)
base = pe.OPTIONAL_HEADER.ImageBase

def rva_to_off(rva):
    for s in pe.sections:
        if s.VirtualAddress <= rva < s.VirtualAddress + s.SizeOfRawData:
            return s.PointerToRawData + (rva - s.VirtualAddress)
    return None

off = rva_to_off(0x12AB0)
print(f"dispatch table at RVA 0x12AB0 (fileoff 0x{off:X}):")
for i in range(64):
    e = raw[off + i*12: off + i*12 + 12]
    cls, sel, hdl = struct.unpack('<HHQ', e)
    if cls == 0xFF:
        print(f"[{i}] END marker")
        break
    print(f"[{i}] class={cls} selector={sel} handler=0x{hdl:X}")
