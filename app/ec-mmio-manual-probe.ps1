# ec-mmio-manual-probe.ps1 - flip-probe MMIO window + EC AE with EC-auto DISABLED via SMI.
# Sequence: baseline -> SMI 0x34A3 (disable) -> MMIO flip-probe 0x03..0x1F -> EC AE=200 probe
# -> SMI 0x35A3 (enable/restore). Tach watched throughout; restores every probe.
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
. (Join-Path $PSScriptRoot 'EcAccess.ps1')

$IOCTL_MMIO_READ  = 0x0022200C
$IOCTL_MMIO_WRITE = 0x00222010

$logPath = 'C:\Users\dellwithit\AppData\Local\Temp\opencode\ec-mmio-manual.log'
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
    return $s
}

try {
    Sample 'baseline(auto)' 3
    Log 'ABOUT TO CALL disable EAX=0x34A3'
    $r = Invoke-SmmCall -Handle $h -Eax 0x34A3 -Ebx 0 -Ecx 0 -Edx 0
    Log ("disable -> EAX={0}" -f $r.Eax)
    Sample 'after-disable' 3

    Log '--- MMIO flip-probe in MANUAL mode ---'
    for ($off = 3; $off -le 31; $off++) {
        if ((Temp) -ge 88) { Log 'TEMP GUARD - abort probes'; break }
        try { $orig = Read-MmioByte -Handle $h -Offset $off } catch { continue }
        $base = Tach
        $test = $orig -bxor 0xFF
        try { Write-MmioByte -Handle $h -Offset $off -Value ([byte]$test) } catch { continue }
        Start-Sleep -Milliseconds 800
        $vals = @()
        for ($i = 0; $i -lt 3; $i++) { $v = Tach; if ($v -ge 0) { $vals += $v }; Start-Sleep -Milliseconds 700 }
        try { Write-MmioByte -Handle $h -Offset $off -Value ([byte]$orig) } catch {}
        $avg = if ($vals.Count) { ($vals | Measure-Object -Average).Average } else { -1 }
        $delta = if ($avg -ge 0 -and $base -ge 0) { [math]::Abs($avg - $base) } else { -1 }
        $tag = if ($delta -ge 8) { '*** HIT ***' } else { '' }
        Log ("MMIO 0x{0:X2}: orig=0x{1:X2} test=0x{2:X2} tachBase={3} tachTest={4} delta={5:N1} {6}" -f $off, $orig, $test, $base, $avg, $delta, $tag)
    }

    Log '--- EC AE probe in MANUAL mode ---'
    $aeOrig = Read-EcByte -Handle $h -Offset ([byte]0xAE)
    Log "AE orig=$aeOrig"
    Write-EcByte -Handle $h -Offset ([byte]0xAE) -Value ([byte]200)
    Sample 'AE=200' 4
    Write-EcByte -Handle $h -Offset ([byte]0xAE) -Value ([byte]$aeOrig)
    Sample 'AE restored' 2
} finally {
    try {
        Log 'ABOUT TO CALL enable EAX=0x35A3'
        $r = Invoke-SmmCall -Handle $h -Eax 0x35A3 -Ebx 0 -Ecx 0 -Edx 0
        Log ("enable -> EAX={0}" -f $r.Eax)
    } catch { Log "enable failed: $_" }
    Sample 'after-enable' 3 | Out-Null
    Close-EcDevice
    Log 'DONE'
    $sw.Close()
}
