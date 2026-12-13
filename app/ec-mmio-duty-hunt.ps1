# ec-mmio-duty-hunt.ps1 - pre-load MMIO duty byte, then SMI 0x01A3 latches it.
# For each offset 3..31: write 0xFF to MMIO+off, call EAX=0x01A3, sample tach; restore byte=0, call again.
# EC-auto disabled first (0x34A3), re-enabled at end (0x35A3). Idle machine (no load).
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
. (Join-Path $PSScriptRoot 'EcAccess.ps1')

$IOCTL_MMIO_READ  = 0x0022200C
$IOCTL_MMIO_WRITE = 0x00222010

$logPath = 'C:\Users\dellwithit\AppData\Local\Temp\opencode\ec-mmio-duty-hunt.log'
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
function Smm($label, $Eax) {
    Log "ABOUT TO CALL $label EAX=0x$($Eax.ToString('X'))"
    $r = Invoke-SmmCall -Handle $h -Eax $Eax -Ebx 0 -Ecx 0 -Edx 0
    Log ("  -> EAX={0}" -f $r.Eax)
}

try {
    Log "baseline tach=$(Tach) temp=$(Temp)"
    Smm 'disable' 0x34A3

    $origWindow = @{}
    for ($off = 3; $off -le 31; $off++) {
        try { $origWindow[$off] = Read-MmioByte -Handle $h -Offset $off } catch {}
        if ((Temp) -ge 90) { Log 'TEMP GUARD - abort'; break }
        $base = Tach
        Write-MmioByte -Handle $h -Offset $off -Value ([byte]0xFF)
        Smm "setfan preload off=$off" 0x01A3
        Start-Sleep -Milliseconds 800
        $vals = @()
        for ($i = 0; $i -lt 3; $i++) { $v = Tach; if ($v -ge 0) { $vals += $v }; Start-Sleep -Milliseconds 600 }
        $avg = if ($vals.Count) { ($vals | Measure-Object -Average).Average } else { -1 }
        $tag = if ($avg -ge 0 -and $base -ge 0 -and [math]::Abs($avg - $base) -ge 8) { '*** HIT ***' } else { '' }
        Log ("MMIO 0x{0:X2}: tachBase={1} tachTest={2} temp={3} {4}" -f $off, $base, $avg, (Temp), $tag)
        # restore byte and re-latch (fan back to manual-off state), next candidate
        Write-MmioByte -Handle $h -Offset $off -Value ([byte]$origWindow[$off])
        Smm "relatch off=$off" 0x01A3
    }
} finally {
    try { Smm 'enable (restore)' 0x35A3 } catch { Log "restore failed: $_" }
    Log "final tach=$(Tach) temp=$(Temp)"
    Close-EcDevice
    Log 'DONE'
    $sw.Close()
}
