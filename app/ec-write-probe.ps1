# ec-write-probe.ps1 - guarded single-register EC write experiment.
# Writes ONE register, watches temperature/tach, and restores the original value.
# Refuses low offsets (< 0x80) by default.
#
# Usage: powershell -ExecutionPolicy Bypass -File ec-write-probe.ps1 -Offset 0xAE -Value 100 [-WatchSeconds 10] [-MaxTempC 85] [-Force] [-Keep]

param(
    [Parameter(Mandatory)][int]$Offset,
    [Parameter(Mandatory)][int]$Value,
    [int]$WatchSeconds = 10,
    [int]$MaxTempC = 85,
    [switch]$Force,
    [switch]$Keep
)

Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
. (Join-Path $PSScriptRoot 'EcAccess.ps1')

if ($Offset -lt 0x80 -and -not $Force) { throw 'Refusing to write offsets below 0x80 without -Force.' }
if ($Value -lt 0 -or $Value -gt 255) { throw 'Value must be 0-255.' }

$TEMP_REG = 0xA8
$TACH_LOW = 0x94
$TACH_HIGH = 0x95

$handle = Open-EcDevice
$original = $null
try {
    $original = Read-EcByte -Handle $handle -Offset ([byte]$Offset)
    $temp0 = Read-EcByte -Handle $handle -Offset ([byte]$TEMP_REG)
    Write-Host ("Offset 0x{0:X2}: original = 0x{1:X2} ({1}), CPU temp = {2} C" -f $Offset, $original, $temp0)
    Write-Host ("Writing 0x{0:X2} ({1}) ..." -f $Value, $Value)
    Write-EcByte -Handle $handle -Offset ([byte]$Offset) -Value ([byte]$Value)

    $start = Get-Date
    while (((Get-Date) - $start).TotalSeconds -lt $WatchSeconds) {
        Start-Sleep -Seconds 1
        $now = Read-EcByte -Handle $handle -Offset ([byte]$Offset)
        $temp = Read-EcByte -Handle $handle -Offset ([byte]$TEMP_REG)
        $tachLo = Read-EcByte -Handle $handle -Offset ([byte]$TACH_LOW)
        $tachHi = Read-EcByte -Handle $handle -Offset ([byte]$TACH_HIGH)
        $elapsed = [math]::Round(((Get-Date) - $start).TotalSeconds)
        Write-Host ("t+{0,2}s  reg=0x{1:X2} ({1,3})  temp={2,3} C  tach={3:X2}/{4:X2}" -f $elapsed, $now, $temp, $tachHi, $tachLo)
        if ($temp -ge $MaxTempC) {
            Write-Warning "Temperature guard triggered ($temp C >= $MaxTempC C) - restoring now."
            break
        }
    }
} finally {
    if ($null -ne $original) {
        if ($Keep) {
            Write-Host ("Keeping 0x{0:X2} = 0x{1:X2} (-Keep)." -f $Offset, $Value)
        } else {
            Write-EcByte -Handle $handle -Offset ([byte]$Offset) -Value ([byte]$original)
            $check = Read-EcByte -Handle $handle -Offset ([byte]$Offset)
            Write-Host ("Restored 0x{0:X2} -> 0x{1:X2} (readback 0x{2:X2})." -f $Offset, $original, $check)
        }
    }
    Close-EcDevice
}
