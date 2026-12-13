# ec-mmio-dump.ps1 - dump the AMI EC MMIO window (0xFE801001, 512 bytes) via driver IOCTLs.
# Compares with EC RAM (ports 62/66) byte-for-byte to identify the window layout.
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
. (Join-Path $PSScriptRoot 'EcAccess.ps1')

if (-not ('EcNative.Kernel32' -as [type])) { throw 'EcAccess.ps1 not loaded' }
$IOCTL_MMIO_READ = 0x0022200C

function Read-Mmio {
    param([IntPtr]$Handle, [int]$Offset, [int]$Length)
    $inBuf = [BitConverter]::GetBytes([uint16]$Offset)
    $outBuf = New-Object byte[] (2 + $Length)
    $returned = 0
    $ok = [EcNative.Kernel32]::DeviceIoControl($Handle, $IOCTL_MMIO_READ, $inBuf, 2, $outBuf, [uint32]$outBuf.Length, [ref]$returned, [IntPtr]::Zero)
    if (-not $ok) { throw "MMIO read failed (Win32 $([Runtime.InteropServices.Marshal]::GetLastWin32Error()))" }
    return $outBuf[2..($returned - 1)]
}

$h = Open-EcDevice
try {
    $mmio = Read-Mmio -Handle $h -Offset 0 -Length 512
    $ec = Read-EcAll -Handle $h
    'MMIO window (512B) vs EC RAM port dump:'
    for ($row = 0; $row -lt 32; $row++) {
        $line = 'MMIO {0:X3}: ' -f ($row * 16)
        for ($c = 0; $c -lt 16; $c++) { $line += '{0:X2} ' -f $mmio[$row * 16 + $c] }
        Write-Host $line
    }
    ''
    'EC RAM (256B):'
    for ($row = 0; $row -lt 16; $row++) {
        $line = 'EC {0:X2}: ' -f ($row * 16)
        for ($c = 0; $c -lt 16; $c++) { $v = $ec[$row * 16 + $c]; $line += if ($v -ge 0) { '{0:X2} ' -f $v } else { '?? ' } }
        Write-Host $line
    }
    ''
    'Offsets where MMIO[off] == EC[off] (first 256):'
    $same = @()
    for ($i = 0; $i -lt 256; $i++) { if ($ec[$i] -ge 0 -and $mmio[$i] -eq $ec[$i]) { $same += $i } }
    "matching: $($same.Count)/256"
    'MMIO[0x100..0x1FF] nonzero bytes:'
    for ($i = 256; $i -lt 512; $i++) { if ($mmio[$i] -ne 0) { '  MMIO 0x{0:X} = 0x{1:X2}' -f $i, $mmio[$i] } }
} finally { Close-EcDevice }
