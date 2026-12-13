from uefi_firmware.uefi import efi_compressor

p = r'C:\Users\dellwithit\AppData\Local\Temp\opencode\re\work\oemem-comp.bin'
d = open(p, 'rb').read()
for label, stream in [('full payload (with EFI hdr)', d), ('after 5-byte hdr', d[5:])]:
    try:
        out = efi_compressor(stream, len(stream))
        if out:
            print(f"{label}: OK {len(out)} bytes, head={out[:4]!r}")
            open(r'C:\Users\dellwithit\AppData\Local\Temp\opencode\re\work\OememSmiCore_PE32.bin', 'wb').write(out)
            break
        else:
            print(f"{label}: empty/None")
    except Exception as e:
        print(f"{label}: ERROR {e}")
