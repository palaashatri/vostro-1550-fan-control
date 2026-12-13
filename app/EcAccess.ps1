# EcAccess.ps1 - user-mode helper for the ecaccess.sys kernel driver.
# Requires: driver loaded (\\.\EcAccess), elevated PowerShell.

if (-not ('EcNative.Kernel32' -as [type])) {
    Add-Type -Namespace EcNative -Name Kernel32 -MemberDefinition @'
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    public static extern IntPtr CreateFileW(string name, uint access, uint share, IntPtr sec, uint disposition, uint flags, IntPtr template);

    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern bool DeviceIoControl(IntPtr handle, uint code, byte[] inBuffer, uint inSize, byte[] outBuffer, uint outSize, out uint returned, IntPtr overlapped);

    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern bool CloseHandle(IntPtr handle);
'@
}

$script:IOCTL_EC_READ  = 0x00222000
$script:IOCTL_EC_WRITE = 0x00222004
$script:IOCTL_SMM_CALL = 0x00222008
$script:IOCTL_MMIO_READ  = 0x0022200C
$script:IOCTL_MMIO_WRITE = 0x00222010
$script:IOCTL_EC_READ_BLOCK = 0x00222014
$script:EcHandle = [IntPtr]::Zero

function Open-EcDevice {
    $h = [EcNative.Kernel32]::CreateFileW('\\.\EcAccess', 3221225472, 3, [IntPtr]::Zero, 3, 0, [IntPtr]::Zero)
    if ($h -eq [IntPtr](-1) -or $h -eq [IntPtr]::Zero) {
        $err = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
        throw "Cannot open \\.\EcAccess (Win32 error $err). Is the ecaccess driver running and are you elevated?"
    }
    $script:EcHandle = $h
    return $h
}

function Close-EcDevice {
    if ($script:EcHandle -ne [IntPtr]::Zero) {
        [EcNative.Kernel32]::CloseHandle($script:EcHandle) | Out-Null
        $script:EcHandle = [IntPtr]::Zero
    }
}

function Read-EcByte {
    param([Parameter(Mandatory)][IntPtr]$Handle, [Parameter(Mandatory)][byte]$Offset)
    $inBuf = [byte[]]@($Offset)
    $outBuf = New-Object byte[] 1
    $returned = 0
    $ok = [EcNative.Kernel32]::DeviceIoControl($Handle, $script:IOCTL_EC_READ, $inBuf, 1, $outBuf, 1, [ref]$returned, [IntPtr]::Zero)
    if (-not $ok) {
        throw "EC read failed at offset 0x$($Offset.ToString('X2')) (Win32 error $([Runtime.InteropServices.Marshal]::GetLastWin32Error()))"
    }
    return $outBuf[0]
}

function Write-EcByte {
    param([Parameter(Mandatory)][IntPtr]$Handle, [Parameter(Mandatory)][byte]$Offset, [Parameter(Mandatory)][byte]$Value)
    $inBuf = [byte[]]@($Offset, $Value)
    $returned = 0
    $ok = [EcNative.Kernel32]::DeviceIoControl($Handle, $script:IOCTL_EC_WRITE, $inBuf, 2, $null, 0, [ref]$returned, [IntPtr]::Zero)
    if (-not $ok) {
        throw "EC write failed at offset 0x$($Offset.ToString('X2')) (Win32 error $([Runtime.InteropServices.Marshal]::GetLastWin32Error()))"
    }
}

function Invoke-SmmCall {
    # Triggers a software SMI via the driver (presets EAX/EBX/ECX/EDX, writes
    # AL to APMC port 0xB2). Returns the register values after RSM.
    # WARNING: an unmatched/garbage command can hang SMM. Server-side (BIOS)
    # handlers are dispatched by full EAX value (i8k: 0x??A3 commands).
    param(
        [Parameter(Mandatory)][IntPtr]$Handle,
        [Parameter(Mandatory)][uint32]$Eax,
        [uint32]$Ebx = 0,
        [uint32]$Ecx = 0,
        [uint32]$Edx = 0
    )
    $buf = New-Object byte[] 16
    [BitConverter]::GetBytes([uint32]$Eax).CopyTo($buf, 0)
    [BitConverter]::GetBytes([uint32]$Ebx).CopyTo($buf, 4)
    [BitConverter]::GetBytes([uint32]$Ecx).CopyTo($buf, 8)
    [BitConverter]::GetBytes([uint32]$Edx).CopyTo($buf, 12)
    $returned = 0
    $ok = [EcNative.Kernel32]::DeviceIoControl($Handle, $script:IOCTL_SMM_CALL, $buf, 16, $buf, 16, [ref]$returned, [IntPtr]::Zero)
    if (-not $ok) {
        throw "SMM call EAX=0x$($Eax.ToString('X')) failed (Win32 error $([Runtime.InteropServices.Marshal]::GetLastWin32Error()))"
    }
    return [pscustomobject]@{
        Eax = [BitConverter]::ToUInt32($buf, 0)
        Ebx = [BitConverter]::ToUInt32($buf, 4)
        Ecx = [BitConverter]::ToUInt32($buf, 8)
        Edx = [BitConverter]::ToUInt32($buf, 12)
    }
}

function Read-MmioByte {
    param([Parameter(Mandatory)][IntPtr]$Handle, [Parameter(Mandatory)][int]$Offset)
    $inBuf = [BitConverter]::GetBytes([uint16]$Offset)
    $outBuf = New-Object byte[] 3
    $returned = 0
    $ok = [EcNative.Kernel32]::DeviceIoControl($Handle, $script:IOCTL_MMIO_READ, $inBuf, 2, $outBuf, 3, [ref]$returned, [IntPtr]::Zero)
    if (-not $ok) { throw "MMIO read failed off=$Offset (Win32 $([Runtime.InteropServices.Marshal]::GetLastWin32Error()))" }
    return $outBuf[2]
}

function Write-MmioByte {
    param([Parameter(Mandatory)][IntPtr]$Handle, [Parameter(Mandatory)][int]$Offset, [Parameter(Mandatory)][byte]$Value)
    $inBuf = New-Object byte[] 8
    [BitConverter]::GetBytes([uint16]$Offset).CopyTo($inBuf, 0)
    [BitConverter]::GetBytes([uint16]1).CopyTo($inBuf, 2)
    $inBuf[4] = $Value
    $returned = 0
    $ok = [EcNative.Kernel32]::DeviceIoControl($Handle, $script:IOCTL_MMIO_WRITE, $inBuf, 8, $null, 0, [ref]$returned, [IntPtr]::Zero)
    if (-not $ok) { throw "MMIO write failed off=$Offset (Win32 $([Runtime.InteropServices.Marshal]::GetLastWin32Error()))" }
}

function Invoke-EcTxn {
    # Replicates the BIOS SMM EC-transaction: write mode@+2, cmd@+0, poll status@+0x4E.
    # Single loop: EC sets 0x55 while busy then clears to 0; either observation
    # of 0 after at least one read means done (0x55 may already have passed -
    # MMIO reads are slow, don't burn the full busy-wait deadline first).
    param([Parameter(Mandatory)][IntPtr]$Handle, [Parameter(Mandatory)][byte]$Cmd, [Parameter(Mandatory)][byte]$Mode)
    Write-MmioByte -Handle $Handle -Offset 2 -Value $Mode
    Write-MmioByte -Handle $Handle -Offset 0 -Value $Cmd
    $deadline = (Get-Date).AddMilliseconds(1500)
    $saw = $false
    while ((Get-Date) -lt $deadline) {
        $st = Read-MmioByte -Handle $Handle -Offset 0x4E
        if ($st -eq 0x55) { $saw = $true }
        elseif ($st -eq 0) { break }
        Start-Sleep -Milliseconds 2
    }
    return $saw
}

function Set-EcFanState {
    # EC cmd 0x2E mode 1: window[3]=fan#, window[4]=state. States (tach94 plateau):
    #   0=off(255)  3=slow(197)  1=mid(163)  2=high(102)   (4+ also map to slow)
    # Pre-syncs with cmd 0xFA mode 4 like the BIOS handler, then latches via 0x2E.
    param([Parameter(Mandatory)][IntPtr]$Handle, [Parameter(Mandatory)][byte]$State, [byte]$Fan = 0)
    Invoke-EcTxn -Handle $Handle -Cmd 0xFA -Mode 4 | Out-Null
    Write-MmioByte -Handle $Handle -Offset 3 -Value $Fan
    Write-MmioByte -Handle $Handle -Offset 4 -Value $State
    Invoke-EcTxn -Handle $Handle -Cmd 0x2E -Mode 1 | Out-Null
}

function Read-EcBlock {
    # Bulk EC read via IOCTL_EC_READ_BLOCK (one roundtrip). Throws on failure.
    param([Parameter(Mandatory)][IntPtr]$Handle, [Parameter(Mandatory)][int]$Offset, [Parameter(Mandatory)][int]$Length)
    $inBuf = New-Object byte[] 4
    [BitConverter]::GetBytes([uint16]$Offset).CopyTo($inBuf, 0)
    [BitConverter]::GetBytes([uint16]$Length).CopyTo($inBuf, 2)
    $outBuf = New-Object byte[] $Length
    $returned = 0
    $ok = [EcNative.Kernel32]::DeviceIoControl($Handle, $script:IOCTL_EC_READ_BLOCK, $inBuf, 4, $outBuf, [uint32]$Length, [ref]$returned, [IntPtr]::Zero)
    if (-not $ok) { throw "EC block read failed (Win32 $([Runtime.InteropServices.Marshal]::GetLastWin32Error()))" }
    return $outBuf
}

function Read-EcAll {
    param([Parameter(Mandatory)][IntPtr]$Handle)
    try {
        $block = Read-EcBlock -Handle $Handle -Offset 0 -Length 256
        $values = New-Object int[] 256
        for ($i = 0; $i -lt 256; $i++) { $values[$i] = $block[$i] }
        return $values
    } catch {
        $values = New-Object int[] 256
        for ($i = 0; $i -lt 256; $i++) {
            try { $values[$i] = Read-EcByte -Handle $Handle -Offset ([byte]$i) }
            catch { $values[$i] = -1 }
        }
        return $values
    }
}

function Get-CpuTemperatureC {
    try {
        $tz = Get-CimInstance -Namespace root/wmi -ClassName MSAcpi_ThermalZoneTemperature -ErrorAction Stop | Select-Object -First 1
        return [math]::Round(($tz.CurrentTemperature - 2732) / 10, 1)
    } catch {
        return $null
    }
}
