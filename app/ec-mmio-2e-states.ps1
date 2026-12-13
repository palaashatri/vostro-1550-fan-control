# ec-mmio-2e-states.ps1 - probe additional 0x2E states 4,5,6,255 (manual mode, idle).
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
. (Join-Path $PSScriptRoot 'EcAccess.ps1')

$IOCTL_MMIO_READ  = 0x0022200C
$IOCTL_MMIO_WRITE = 0x00222010

function Read-MmioByte {
    param([IntPtr]$Handle, [int]$Offset)
    $inBuf = [BitConverter]::GetBytes([uint16]$Offset)
    $outBuf = New-Object byte[] 3
    $returned = 0
    [EcNative.Kernel32]::DeviceIoControl($Handle, $IOCTL_MMIO_READ, $inBuf, 2, $outBuf, 3, [ref]$returned, [IntPtr]::Zero) | Out-Null
    return $outBuf[2]
}
function Write-MmioByte {
    param([IntPtr]$Handle, [int]$Offset, [byte]$Value)
    $inBuf = New-Object byte[] 8
    [BitConverter]::GetBytes([uint16]$Offset).CopyTo($inBuf, 0)
    [BitConverter]::GetBytes([uint16]1).CopyTo($inBuf, 2)
    $inBuf[4] = $Value
    $returned = 0
    [EcNative.Kernel32]::DeviceIoControl($Handle, $IOCTL_MMIO_WRITE, $inBuf, 8, $null, 0, [ref]$returned, [IntPtr]::Zero) | Out-Null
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
    Txn -Handle $Handle -Cmd 0xFA -Mode 4
    Write-MmioByte -Handle $Handle -Offset 3 -Value ([byte]0)
    Write-MmioByte -Handle $Handle -Offset 4 -Value $State
    Txn -Handle $Handle -Cmd 0x2E -Mode 1
}

$h = Open-EcDevice
function Tach() { try { Read-EcByte -Handle $h -Offset ([byte]0x94) } catch { -1 } }
function Temp() { try { Read-EcByte -Handle $h -Offset ([byte]0xA8) } catch { -1 } }

try {
    Write-Host "baseline tach=$(Tach) temp=$(Temp)"
    $r = Invoke-SmmCall -Handle $h -Eax 0x34A3 -Ebx 0 -Ecx 0 -Edx 0
    Write-Host "disable -> EAX=$($r.Eax)"
    foreach ($st in 4, 5, 6, 255, 2) {
        Set-State -Handle $h -State ([byte]$st)
        Start-Sleep -Milliseconds 900
        $s = @()
        for ($i = 0; $i -lt 3; $i++) { $s += Tach; Start-Sleep -Milliseconds 700 }
        Write-Host ("state {0}: tach=[{1}] temp={2}" -f $st, ($s -join ','), (Temp))
    }
} finally {
    try { $r = Invoke-SmmCall -Handle $h -Eax 0x35A3 -Ebx 0 -Ecx 0 -Edx 0; Write-Host "enable -> EAX=$($r.Eax)" } catch { Write-Host "enable failed: $_" }
    Start-Sleep -Seconds 1
    Write-Host "final tach=$(Tach) temp=$(Temp)"
    Close-EcDevice
}
