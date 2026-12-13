# ec-acpi.ps1 - dumps ACPI firmware tables and extracts the Embedded Controller
# register map from the DSDT/SSDT AML (Field declarations).
# READ-ONLY. Requires no driver and no admin rights.
#
# Usage: powershell -ExecutionPolicy Bypass -File ec-acpi.ps1

$ErrorActionPreference = 'Stop'

if (-not ('AcpiNative.Kernel32' -as [type])) {
    Add-Type -Namespace AcpiNative -Name Kernel32 -MemberDefinition @'
    [DllImport("kernel32.dll")]
    public static extern uint EnumSystemFirmwareTables(uint provider, uint[] buffer, uint bufferSize);

    [DllImport("kernel32.dll")]
    public static extern uint GetSystemFirmwareTable(uint provider, uint tableId, byte[] buffer, uint bufferSize);
'@
}

$outDir = Join-Path $PSScriptRoot 'discovery'
New-Item -ItemType Directory -Path $outDir -Force | Out-Null

# 'ACPI' provider signature, same value the C multichar constant 'ACPI' has.
$provider = 0x41435049

$count = [AcpiNative.Kernel32]::EnumSystemFirmwareTables($provider, $null, 0)
if ($count -eq 0) { throw 'EnumSystemFirmwareTables returned no ACPI tables.' }
$ids = New-Object uint32[] ($count / 4)
[void][AcpiNative.Kernel32]::EnumSystemFirmwareTables($provider, $ids, $count)

function Get-SigFromId([uint32]$id) {
    $b = [BitConverter]::GetBytes($id)
    return [Text.Encoding]::ASCII.GetString($b)
}

# ------------------------------------------------ AML parsing helpers
function Read-PkgLength([byte[]]$bytes, [ref]$pos) {
    $b = $bytes[$pos.Value]
    $follow = ($b -shr 6) -band 3
    if ($follow -eq 0) {
        $pos.Value += 1
        return ($b -band 0x3F)
    }
    $len = $b -band 0x0F
    for ($i = 0; $i -lt $follow; $i++) {
        $len = $len -bor ([int]$bytes[$pos.Value + 1 + $i] -shl (4 + 8 * $i))
    }
    $pos.Value += 1 + $follow
    return $len
}

function Read-NameString([byte[]]$bytes, [ref]$pos) {
    $segments = @()
    $root = $false
    while ($true) {
        $b = $bytes[$pos.Value]
        if ($b -eq 0x5C) { $root = $true; $pos.Value++; continue }
        if ($b -eq 0x5E) { $pos.Value++; continue }
        if ($b -eq 0x2E) {
            $pos.Value++
            for ($k = 0; $k -lt 2; $k++) {
                $segments += [Text.Encoding]::ASCII.GetString($bytes, $pos.Value, 4)
                $pos.Value += 4
            }
            break
        }
        if ($b -eq 0x2F) {
            $pos.Value++
            $n = $bytes[$pos.Value]; $pos.Value++
            for ($k = 0; $k -lt $n; $k++) {
                $segments += [Text.Encoding]::ASCII.GetString($bytes, $pos.Value, 4)
                $pos.Value += 4
            }
            break
        }
        if (($b -ge 0x41 -and $b -le 0x5A) -or $b -eq 0x5F) {
            $segments += [Text.Encoding]::ASCII.GetString($bytes, $pos.Value, 4)
            $pos.Value += 4
            break
        }
        break
    }
    $name = $segments -join '.'
    if ($root) { $name = '\' + $name }
    return $name
}

# ------------------------------------------ scan AML for EC regions and fields
function Parse-Aml([byte[]]$aml, [string]$tableName) {
    # 1) OperationRegion (0x5B 0x80): collect EmbeddedControl (space id 3) regions
    $ecRegions = @{}
    for ($i = 0; $i -lt $aml.Length - 2; $i++) {
        if ($aml[$i] -eq 0x5B -and $aml[$i + 1] -eq 0x80) {
            $pos = $i + 2
            $lenStart = $pos
            $pkgLen = Read-PkgLength $aml ([ref]$pos)
            $end = $lenStart + $pkgLen
            $name = Read-NameString $aml ([ref]$pos)
            if ($name -match '^[\\]?([A-Z_][A-Z0-9_]{3}\.?)+$' -and $pos -lt $aml.Length -and $aml[$pos] -eq 0x03) {
                $ecRegions[$name.Split('.')[-1]] = $name
            }
        }
    }

    # 2) Field (0x5B 0x81): walk fields of the EC regions
    $fields = @()
    for ($i = 0; $i -lt $aml.Length - 2; $i++) {
        if ($aml[$i] -ne 0x5B -or $aml[$i + 1] -ne 0x81) { continue }
        $pos = $i + 2
        $lenStart = $pos
        $pkgLen = Read-PkgLength $aml ([ref]$pos)
        $end = $lenStart + $pkgLen
        if ($end -gt $aml.Length) { continue }
        $region = Read-NameString $aml ([ref]$pos)
        $shortRegion = $region.Split('.')[-1]
        if (-not $ecRegions.ContainsKey($shortRegion)) { $i = $end - 1; continue }
        $pos++ # field flags
        $bitOffset = 0
        while ($pos -lt $end) {
            $b = $aml[$pos]
            if ($b -eq 0x00) {
                $pos++
                $bitOffset += Read-PkgLength $aml ([ref]$pos)
            } elseif ($b -eq 0x01 -or $b -eq 0x03) {
                $pos += 3
            } elseif ($b -eq 0x02) {
                $pos++
                Read-NameString $aml ([ref]$pos) | Out-Null
            } else {
                $fieldName = [Text.Encoding]::ASCII.GetString($aml, $pos, 4)
                $pos += 4
                $width = Read-PkgLength $aml ([ref]$pos)
                if ($fieldName -match '^[A-Z_][A-Z0-9_]{3}$' -and $width -gt 0 -and $width -le 4096 -and $pos -le $end) {
                    $fields += [pscustomobject]@{
                        Table      = $tableName
                        Region     = $region
                        Field      = $fieldName
                        ByteOffset = [math]::Floor($bitOffset / 8)
                        BitOffset  = $bitOffset
                        BitWidth   = $width
                    }
                    $bitOffset += $width
                }
            }
        }
    }
    return [pscustomobject]@{ Regions = $ecRegions; Fields = $fields }
}

# ------------------------------------------------------ collect ACPI tables
$tables = New-Object System.Collections.Generic.List[object]
foreach ($id in $ids) {
    $sig = Get-SigFromId $id
    $size = [AcpiNative.Kernel32]::GetSystemFirmwareTable($provider, $id, $null, 0)
    if ($size -eq 0) { continue }
    $buf = New-Object byte[] $size
    [void][AcpiNative.Kernel32]::GetSystemFirmwareTable($provider, $id, $buf, $size)
    $tables.Add([pscustomobject]@{ Signature = $sig; Bytes = $buf })
}

# Windows also caches every ACPI table in the registry - the DSDT is only
# available there on this machine.
Get-ChildItem 'HKLM:\HARDWARE\ACPI' -ErrorAction SilentlyContinue | ForEach-Object {
    Get-ChildItem $_.PSPath -Recurse -ErrorAction SilentlyContinue | ForEach-Object {
        $k = Get-Item $_.PSPath
        foreach ($n in $k.GetValueNames()) {
            $v = $k.GetValue($n, $null, 'DoNotExpandEnvironmentNames')
            if ($v -is [byte[]] -and $v.Length -gt 36) {
                $sig = [Text.Encoding]::ASCII.GetString($v, 0, 4)
                if ($sig -match '^[A-Z0-9]{4}$') {
                    $tables.Add([pscustomobject]@{ Signature = $sig; Bytes = $v })
                }
            }
        }
    }
}

# de-duplicate identical tables
$sha = [Security.Cryptography.SHA256]::Create()
$seenHashes = @{}
$unique = @()
foreach ($t in $tables) {
    $hash = [BitConverter]::ToString($sha.ComputeHash($t.Bytes))
    if ($seenHashes.ContainsKey($hash)) { continue }
    $seenHashes[$hash] = $true
    $unique += $t
}

# ------------------------------------------------------ dump and parse tables
$allFields = @()
$index = 0
foreach ($t in $unique) {
    $index++
    $fileName = '{0}-{1}.bin' -f $t.Signature, $index
    [IO.File]::WriteAllBytes((Join-Path $outDir $fileName), $t.Bytes)
    Write-Host ("Table {0}: {1} bytes -> {2}" -f $t.Signature, $t.Bytes.Length, $fileName)

    if ($t.Signature -eq 'DSDT' -or $t.Signature -eq 'SSDT') {
        $aml = New-Object byte[] ($t.Bytes.Length - 36)
        [Array]::Copy($t.Bytes, 36, $aml, 0, $t.Bytes.Length - 36)
        $parsed = Parse-Aml $aml $fileName
        foreach ($r in $parsed.Regions.Keys) { Write-Host "  EC OperationRegion: $($parsed.Regions[$r])" }
        $allFields += $parsed.Fields
    }
}

Write-Host ''
Write-Host "EC fields found: $($allFields.Count)"
$csvPath = Join-Path $outDir 'ec-acpi-fields.csv'
$allFields | Sort-Object ByteOffset, BitOffset | Export-Csv $csvPath -NoTypeInformation
$allFields | Sort-Object ByteOffset, BitOffset | Format-Table Table, Field, ByteOffset, BitOffset, BitWidth -AutoSize

Write-Host ''
Write-Host 'Fan/temperature related fields:' -ForegroundColor Cyan
$allFields | Where-Object { $_.Field -match 'FAN|TMP|TEMP|THM|THERM|RPM|PWM|DUTY' } | Sort-Object ByteOffset, BitOffset | Format-Table Table, Field, ByteOffset, BitOffset, BitWidth -AutoSize

Write-Host "Saved field map to $csvPath"
