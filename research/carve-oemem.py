import struct

rom = open(r'C:\Users\dellwithit\AppData\Local\Temp\opencode\re\work\BIOS_00.bin', 'rb').read()
base = 0x3024A0
ffs_size = (rom[base+0x12] | rom[base+0x13] << 8 | rom[base+0x14] << 16)
print(f"FFS size field: 0x{(rom[base+0x12] | rom[base+0x13]<<8 | rom[base+0x14]<<16):X} type=0x{rom[base+0x12+2]:X}")
pos = base + 24
end = base + 0xAD48
while pos < end:
    sec_size = rom[pos] | rom[pos+1] << 8 | rom[pos+2] << 16
    sec_type = rom[pos+3]
    print(f"section at 0x{pos:X}: type=0x{sec_type:X} size=0x{sec_size:X}")
    if sec_type == 0x01:  # compressed
        payload = rom[pos+4:pos+sec_size]
        open(r'C:\Users\dellwithit\AppData\Local\Temp\opencode\re\work\oemem-comp.bin', 'wb').write(payload)
        print(f"  wrote compressed payload {len(payload)} bytes; head: {payload[:16].hex()}")
        unc = struct.unpack('<I', payload[:4])[0]
        print(f"  EFI compressed header: uncompressed=0x{unc:X} type=0x{payload[4]:X}")
    if sec_size == 0:
        break
    pos = (pos + sec_size + 3) & ~3
