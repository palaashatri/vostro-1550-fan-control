# ec-mmio-txn-probe.ps1 - replicate SMM EC transaction (cmd 0xFA + mode) per candidate duty offset.
# For each offset 3..31: write flipped duty byte, mode=4 @+2, cmd=0xFA @+0, poll status @+0x4E,
# sample tach, then restore via mode=3 transaction + original byte. Temp guard 88 C.
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
. (Join-Path $PSScriptRoot 'EcAccess.ps1')

$IOCTL_MMIO_READ  = 0x0022200C
$IOCTL_MMIO_WRITE = 0x00222010

$logPath = 'C:\Users\dellwithit\AppData\Local\Temp\opencode\ec-mmio-txn.log'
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
function Txn($Handle, [byte]$Mode) {
    Write-MmioByte -Handle $Handle -Offset 2 -Value $Mode
    Write-MmioByte -Handle $Handle -Offset 0 -Value ([byte]0xFA)
    $deadline = (Get-Date).AddMilliseconds(600)
    $saw55 = $false
    while ((Get-Date) -lt $deadline) {
        $st = Read-MmioByte -Handle $Handle -Offset 0x4E
        if ($st -eq 0x55) { $saw55 = $true; break }
        Start-Sleep -Milliseconds 5
    }
    $deadline = (Get-Date).AddMilliseconds(2000)
    while ((Get-Date) -lt $deadline) {
        $st = Read-MmioByte -Handle $Handle -Offset 0x4E
        if ($st -eq 0) { break }
        Start-Sleep -Milliseconds 5
    }
    return $saw55
}

$h = Open-EcDevice
function Tach() { try { Read-EcByte -Handle $h -Offset ([byte]0x94) } catch { -1 } }
function Temp() { try { Read-EcByte -Handle $h -Offset ([byte]0xA8) } catch { -1 } }

try {
    Log "baseline tach=$(Tach) temp=$(Temp)"
    foreach ($off in (@(1) + (0x20..0x7E))) {
        if ((Temp) -ge 88) { Log 'TEMP GUARD - abort'; break }
        try { $orig = Read-MmioByte -Handle $h -Offset $off } catch { continue }
        $base = Tach
        $test = $orig -bxor 0xFF
        try {
            Write-MmioByte -Handle $h -Offset $off -Value ([byte]$test)
            $saw = Txn -Handle $h -Mode 4
        } catch { Log "off $off txn err: $_"; continue }
        Start-Sleep -Milliseconds 500
        $vals = @()
        for ($i = 0; $i -lt 3; $i++) { $v = Tach; if ($v -ge 0) { $vals += $v }; Start-Sleep -Milliseconds 600 }
        # restore: orig byte, then auto-mode transaction
        try {
            Write-MmioByte -Handle $h -Offset $off -Value ([byte]$orig)
            Txn -Handle $h -Mode 3 | Out-Null
        } catch {}
        $avg = if ($vals.Count) { ($vals | Measure-Object -Average).Average } else { -1 }
        $delta = if ($avg -ge 0 -and $base -ge 0) { [math]::Abs($avg - $base) } else { -1 }
        $tag = if ($delta -ge 8) { '*** HIT ***' } else { '' }
        Log ("MMIO 0x{0:X2}: orig=0x{1:X2} test=0x{2:X2} saw55={3} tachBase={4} tachTest={5} delta={6:N1} {7}" -f $off, $orig, $test, $saw, $base, $avg, $delta, $tag)
    }
} finally {
    try {
        Log 'ABOUT TO CALL enable EAX=0x35A3 (final restore)'
        $r = Invoke-SmmCall -Handle $h -Eax 0x35A3 -Ebx 0 -Ecx 0 -Edx 0
        Log ("enable -> EAX={0}" -f $r.Eax)
    } catch { Log "enable failed: $_" }
    Log "final tach=$(Tach) temp=$(Temp)"
    Close-EcDevice
    Log 'DONE'
    $sw.Close()
}
