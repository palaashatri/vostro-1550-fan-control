from uefi_firmware.uefi import decompress, efi_compressor

p = r'C:\Users\dellwithit\AppData\Local\Temp\opencode\re\work\oemem-comp.bin'
d = open(p, 'rb').read()
stream = d[5:]
res = decompress([efi_compressor.EfiDecompress, efi_compressor.TianoDecompress], stream)
if res is None:
    print("decompress failed")
else:
    idx, out = res
    print(f"algo index {idx} (0=Efi,1=Tiano), {len(out)} bytes, head={out[:8]!r}")
    open(r'C:\Users\dellwithit\AppData\Local\Temp\opencode\re\work\OememSmiCore_PE32.bin', 'wb').write(out)
