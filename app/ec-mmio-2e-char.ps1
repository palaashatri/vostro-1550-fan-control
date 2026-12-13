# ec-mmio-2e-char.ps1 - characterize cmd-0x2E states: no-disable persistence, state3, hold time.
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
. (Join-Path $PSScriptRoot 'EcAccess.ps1')

$IOCTL_MMIO_READ  = 0x0022200C
$IOCTL_MMIO_WRITE = 0x00222010

$logPath = 'C:\Users\dellwithit\AppData\Local\Temp\opencode\ec-mmio-2e-char.log'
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
function Txn($Handle, [byte]$Cmd, [byte]$Mode) {
    Write-MmioByte -Handle $Handle -Offset 2 -Value $Mode
    Write-MmioByte -Handle $Handle -Offset 0 -Value $Cmd
    $deadline = (Get-Date).AddMilliseconds(600)
    while ((Get-Date) -lt $deadline) {
        if ((Read-MmioByte -Handle $Handle -Offset 0x4E) -eq 0x55) { break }
        Start-Sleep -Milliseconds 5
    }
    $deadline = (Get-Date).AddMilliseconds(2000)
    while ((Get-Date) -lt $deadline) {
        if ((Read-MmioByte -Handle $Handle -Offset 0x4E) -eq 0) { break }
        Start-Sleep -Milliseconds 5
    }
}
function Set-State($Handle, [byte]$State) {
    Txn -Handle $Handle -Cmd 0xFA -Mode 4 | Out-Null
    Write-MmioByte -Handle $Handle -Offset 3 -Value ([byte]0)
    Write-MmioByte -Handle $Handle -Offset 4 -Value $State
    Txn -Handle $Handle -Cmd 0x2E -Mode 1 | Out-Null
}

$h = Open-EcDevice
function Tach() { try { Read-EcByte -Handle $h -Offset ([byte]0x94) } catch { -1 } }
function Temp() { try { Read-EcByte -Handle $h -Offset ([byte]0xA8) } catch { -1 } }
function Sample($tag, $n) {
    $s = @()
    for ($i = 0; $i -lt $n; $i++) { $s += Tach; Start-Sleep -Milliseconds 700 }
    Log ("{0}: tach=[{1}] temp={2}" -f $tag, ($s -join ','), (Temp))
}

try {
    Log "baseline tach=$(Tach) temp=$(Temp)"
    Log '--- A: state2 WITHOUT disable (auto still on) ---'
    Set-State -Handle $h -State 2
    Sample 'state2-nodisable' 6
    Log '--- B: disable, then state3 ---'
    $r = Invoke-SmmCall -Handle $h -Eax 0x34A3 -Ebx 0 -Ecx 0 -Edx 0
    Log ("disable -> EAX={0}" -f $r.Eax)
    Set-State -Handle $h -State 3
    Sample 'state3' 5
    Log '--- C: state1 persistence (20 s) ---'
    Set-State -Handle $h -State 1
    Sample 'state1-immediate' 4
    Start-Sleep -Seconds 20
    Sample 'state1-after20s' 3
} catch { Log "ERROR: $_" }
finally {
    try {
        Log 'ABOUT TO CALL enable EAX=0x35A3 (restore)'
        $r = Invoke-SmmCall -Handle $h -Eax 0x35A3 -Ebx 0 -Ecx 0 -Edx 0
        Log ("enable -> EAX={0}" -f $r.Eax)
    } catch { Log "enable failed: $_" }
    Sample 'after-restore' 3 | Out-Null
    Log "final tach=$(Tach) temp=$(Temp)"
    Close-EcDevice
    Log 'DONE'
    $sw.Close()
}
