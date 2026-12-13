import pefile, struct, re

path = r'C:\Users\dellwithit\AppData\Local\Temp\opencode\re\work\OememSmiCore_PE32.bin'
raw = open(path, 'rb').read()
# skip 4-byte EFI section header (size + type 0x10)
pe_bytes = raw[4:]
pe = pefile.PE(data=pe_bytes)
base = pe.OPTIONAL_HEADER.ImageBase
print(f"Machine=0x{pe.FILE_HEADER.Machine:X} ImageBase=0x{base:X} EntryRVA=0x{pe.OPTIONAL_HEADER.AddressOfEntryPoint:X}")
secs = []
for s in pe.sections:
    name = s.Name.decode(errors='replace').strip('\x00')
    print(f"{name:8} VA=0x{s.VirtualAddress:X} VS=0x{s.Misc_VirtualSize:X} RawPtr=0x{s.PointerToRawData:X} RawSz=0x{s.SizeOfRawData:X}")
    secs.append((name, s.VirtualAddress, s.Misc_VirtualSize, s.PointerToRawData, s.SizeOfRawData))

def find_all(pat, label):
    idxs = []
    i = pe_bytes.find(pat)
    while i >= 0 and len(idxs) < 12:
        idxs.append(i)
        i = pe_bytes.find(pat, i + 1)
    if idxs:
        print(f"{label}: {[hex(x) for x in idxs]}")
    return idxs

find_all(b'QSET', 'QSET ascii/imm bytes')
for tok in [0x02FD, 0x02FE, 0x0332, 0x0333, 0x0334, 0x0335, 0x0405, 0x0406, 0xF600, 0xF610]:
    find_all(struct.pack('<I', tok), f'token 0x{tok:X} dword')
for s in [b'Dell', b'Token', b'QSET', b'WBUF', b'WDID', b'WCMD', b'Fan', b'fan']:
    hits = [m.start() for m in re.finditer(re.escape(s), pe_bytes)][:6]
    if hits:
        print(f"str {s}: {[hex(h) for h in hits]}")
