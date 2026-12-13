# ec-mmio-retest.ps1 - clean retest of MMIO offsets 0x03 and 0x13 with graded values.
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
. (Join-Path $PSScriptRoot 'EcAccess.ps1')

$IOCTL_MMIO_READ  = 0x0022200C
$IOCTL_MMIO_WRITE = 0x00222010

$logPath = 'C:\Users\dellwithit\AppData\Local\Temp\opencode\ec-mmio-retest.log'
$sw = [IO.StreamWriter]::new($logPath, $false)
function Log($m) { $sw.WriteLine($m); $sw.Flush(); Write-Host $m }

function Read-MmioByte {
    param([IntPtr]$Handle, [int]$Offset)
    $inBuf = [BitConverter]::GetBytes([uint16]$Offset)
    $outBuf = New-Object byte[] 3
    $returned = 0
    $ok = [EcNative.Kernel32]::DeviceIoControl($Handle, $IOCTL_MMIO_READ, $inBuf, 2, $outBuf, 3, [ref]$returned, [IntPtr]::Zero)
    if (-not $ok) { throw "MMIO read failed off=$Offset" }
    return $outBuf[2]
}
function Write-MmioByte {
    param([IntPtr]$Handle, [int]$Offset, [byte]$Value)
    $inBuf = New-Object byte[] 8
    [BitConverter]::GetBytes([uint16]$Offset).CopyTo($inBuf, 0)
    [BitConverter]::GetBytes([uint16]1).CopyTo($inBuf, 2)
    $inBuf[4] = $Value
    $returned = 0
    $ok = [EcNative.Kernel32]::DeviceIoControl($Handle, $IOCTL_MMIO_WRITE, $inBuf, 8, $null, 0, [ref]$returned, [IntPtr]::Zero)
    if (-not $ok) { throw "MMIO write failed off=$Offset" }
}

$h = Open-EcDevice
function Tach() { try { Read-EcByte -Handle $h -Offset ([byte]0x94) } catch { -1 } }
function Temp() { try { Read-EcByte -Handle $h -Offset ([byte]0xA8) } catch { -1 } }
function Sample($tag, $n) {
    $s = @()
    for ($i = 0; $i -lt $n; $i++) { $s += Tach; Start-Sleep -Milliseconds 600 }
    Log ("{0}: tach=[{1}] temp={2}" -f $tag, ($s -join ','), (Temp))
}

try {
    foreach ($off in 0x03, 0x13) {
        $orig = Read-MmioByte -Handle $h -Offset $off
        Log ("`n=== MMIO 0x{0:X} orig=0x{1:X2} ===" -f $off, $orig)
        Sample 'baseline' 3
        foreach ($val in 0xFF, 0x80, 0x40) {
            if ($val -eq $orig) { continue }
            Write-MmioByte -Handle $h -Offset $off -Value ([byte]$val)
            Log "wrote 0x{0:X2} to MMIO 0x{1:X}" -f $val, $off
            Sample "val=0x$($val.ToString('X2'))" 4
            Write-MmioByte -Handle $h -Offset $off -Value ([byte]$orig)
            Log "restored 0x{0:X2}" -f $orig
            Sample 'restored' 2
        }
    }
} catch { Log "ERROR: $_" }
finally { Close-EcDevice; Log 'DONE'; $sw.Close() }
