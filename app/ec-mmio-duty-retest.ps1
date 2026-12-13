# ec-mmio-duty-retest.ps1 - clean retest of MMIO duty candidates 0x09 and 0x1B.
# Per candidate: disable -> fan off (0x01A3) -> preload MMIO byte -> 0x01A3 -> tach samples -> restore.
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
. (Join-Path $PSScriptRoot 'EcAccess.ps1')

$IOCTL_MMIO_READ  = 0x0022200C
$IOCTL_MMIO_WRITE = 0x00222010

$logPath = 'C:\Users\dellwithit\AppData\Local\Temp\opencode\ec-mmio-duty-retest.log'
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
function Smm($label, $Eax, $Edx) {
    Log "ABOUT TO CALL $label EAX=0x$($Eax.ToString('X')) EDX=0x$($Edx.ToString('X'))"
    $r = Invoke-SmmCall -Handle $h -Eax $Eax -Ebx 0 -Ecx 0 -Edx $Edx
    Log ("  -> EAX={0}" -f $r.Eax)
}
function Sample($tag, $n) {
    $s = @()
    for ($i = 0; $i -lt $n; $i++) { $s += Tach; Start-Sleep -Milliseconds 700 }
    Log ("{0}: tach=[{1}] temp={2}" -f $tag, ($s -join ','), (Temp))
    return $s
}

try {
    Log "baseline tach=$(Tach) temp=$(Temp)"
    foreach ($off in 0x09, 0x1B) {
        Log ("`n=== candidate MMIO 0x{0:X} ===" -f $off)
        $orig = Read-MmioByte -Handle $h -Offset $off
        Log "orig byte = 0x$($orig.ToString('X2'))"
        Smm 'disable' 0x34A3 0
        Sample 'after-disable' 2
        Smm 'setfan (fan off expected)' 0x01A3 0
        Sample 'fan-off' 3
        foreach ($val in 0xFF, 0x80, 0x40) {
            Write-MmioByte -Handle $h -Offset $off -Value ([byte]$val)
            Smm "setfan preload=0x$($val.ToString('X2'))" 0x01A3 0
            Sample "preload 0x$($val.ToString('X2'))" 4
        }
        Write-MmioByte -Handle $h -Offset $off -Value ([byte]$orig)
        Smm 'setfan restored-byte' 0x01A3 0
        Sample 'after-restore-byte' 2
        Smm 'enable' 0x35A3 0
        Sample 'after-enable' 3
    }
} catch { Log "ERROR: $_" }
finally {
    try { Smm 'enable (final)' 0x35A3 0 } catch {}
    Log "final tach=$(Tach) temp=$(Temp)"
    Close-EcDevice
    Log 'DONE'
    $sw.Close()
}
