# ec-mmio-probe.ps1 - flip-probe MMIO window bytes 0x03..0x1F, watch EC tach, auto-restore.
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
. (Join-Path $PSScriptRoot 'EcAccess.ps1')

$IOCTL_MMIO_READ  = 0x0022200C
$IOCTL_MMIO_WRITE = 0x00222010

$logPath = 'C:\Users\dellwithit\AppData\Local\Temp\opencode\ec-mmio-probe.log'
$sw = [IO.StreamWriter]::new($logPath, $false)
function Log($m) { $sw.WriteLine($m); $sw.Flush(); Write-Host $m }

function Read-MmioByte {
    param([IntPtr]$Handle, [int]$Offset)
    $inBuf = [BitConverter]::GetBytes([uint16]$Offset)
    $outBuf = New-Object byte[] 3
    $returned = 0
    $ok = [EcNative.Kernel32]::DeviceIoControl($Handle, $IOCTL_MMIO_READ, $inBuf, 2, $outBuf, 3, [ref]$returned, [IntPtr]::Zero)
    if (-not $ok) { throw "MMIO read failed off=$Offset (Win32 $([Runtime.InteropServices.Marshal]::GetLastWin32Error()))" }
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
    if (-not $ok) { throw "MMIO write failed off=$Offset (Win32 $([Runtime.InteropServices.Marshal]::GetLastWin32Error()))" }
}

$h = Open-EcDevice
function Tach() { try { Read-EcByte -Handle $h -Offset ([byte]0x94) } catch { -1 } }
function Temp() { try { Read-EcByte -Handle $h -Offset ([byte]0xA8) } catch { -1 } }

try {
    Log "baseline tach=$(Tach) temp=$(Temp)"
    for ($off = 3; $off -le 31; $off++) {
        $t0 = Temp
        if ($t0 -ge 88) { Log "TEMP GUARD $t0 - abort"; break }
        try { $orig = Read-MmioByte -Handle $h -Offset $off } catch { Log "off $off read err"; continue }
        $base = Tach
        $test = $orig -bxor 0xFF
        try { Write-MmioByte -Handle $h -Offset $off -Value ([byte]$test) } catch { Log "off $off write err"; continue }
        Start-Sleep -Milliseconds 800
        $vals = @()
        for ($i = 0; $i -lt 3; $i++) { $v = Tach; if ($v -ge 0) { $vals += $v }; Start-Sleep -Milliseconds 700 }
        try { Write-MmioByte -Handle $h -Offset $off -Value ([byte]$orig) } catch {}
        $avg = if ($vals.Count) { ($vals | Measure-Object -Average).Average } else { -1 }
        $delta = if ($avg -ge 0 -and $base -ge 0) { [math]::Abs($avg - $base) } else { -1 }
        $tag = if ($delta -ge 8) { '*** HIT ***' } else { '' }
        Log ("MMIO 0x{0:X2}: orig=0x{1:X2} test=0x{2:X2} tachBase={3} tachTest={4} delta={5:N1} {6}" -f $off, $orig, $test, $base, $avg, $delta, $tag)
    }
} finally {
    Close-EcDevice
    Log 'DONE'
    $sw.Close()
}
