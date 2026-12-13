# ec-discovery.ps1 - READ-ONLY EC register discovery.
# Dumps the whole EC, applies CPU load, samples registers and reports which
# offsets change (candidate temperature / fan registers). Never writes to the EC.
#
# Usage (elevated, driver loaded): powershell -ExecutionPolicy Bypass -File ec-discovery.ps1 [-Seconds 60]

param(
    [int]$Seconds = 60,
    [int]$SampleEveryMs = 1000
)

Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
. (Join-Path $PSScriptRoot 'EcAccess.ps1')

$outDir = Join-Path $PSScriptRoot 'discovery'
New-Item -ItemType Directory -Path $outDir -Force | Out-Null
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$csvPath = Join-Path $outDir "ec-samples-$stamp.csv"

$handle = Open-EcDevice
Write-Host 'EC device opened. Baseline dump:' -ForegroundColor Cyan

$baseline = Read-EcAll -Handle $handle
for ($row = 0; $row -lt 16; $row++) {
    $line = ''
    for ($col = 0; $col -lt 16; $col++) {
        $idx = $row * 16 + $col
        $v = $baseline[$idx]
        $line += if ($v -ge 0) { ('{0:X2} ' -f $v) } else { '?? ' }
    }
    Write-Host ('{0:X2}: {1}' -f ($row * 16), $line)
}

Write-Host ''
Write-Host "Applying CPU load and sampling for $Seconds s (read-only)..." -ForegroundColor Yellow

$loaders = @(1..2 | ForEach-Object {
    Start-Process powershell -ArgumentList '-NoProfile', '-Command', 'while ($true) { }' -WindowStyle Hidden -PassThru
})

$samples = New-Object System.Collections.Generic.List[object]
$changes = @{}
$minVals = @{}
$maxVals = @{}

try {
    $deadline = (Get-Date).AddSeconds($Seconds)
    $n = 0
    while ((Get-Date) -lt $deadline) {
        $n++
        $vals = Read-EcAll -Handle $handle
        $temp = Get-CpuTemperatureC
        $row = [ordered]@{ Sample = $n; Time = (Get-Date -Format 'HH:mm:ss'); AcpiTempC = $temp }
        for ($i = 0; $i -lt 256; $i++) {
            $row[('r{0:X2}' -f $i)] = $vals[$i]
            if ($vals[$i] -ge 0) {
                if (-not $minVals.ContainsKey($i) -or $vals[$i] -lt $minVals[$i]) { $minVals[$i] = $vals[$i] }
                if (-not $maxVals.ContainsKey($i) -or $vals[$i] -gt $maxVals[$i]) { $maxVals[$i] = $vals[$i] }
                if ($baseline[$i] -ne $vals[$i]) {
                    if (-not $changes.ContainsKey($i)) { $changes[$i] = 0 }
                    $changes[$i]++
                }
            }
        }
        $samples.Add([pscustomobject]$row)
        Start-Sleep -Milliseconds $SampleEveryMs
    }
} finally {
    $loaders | ForEach-Object { Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue }
    Close-EcDevice
}

$samples | Export-Csv -Path $csvPath -NoTypeInformation

Write-Host ''
Write-Host 'Offsets that changed during sampling (candidates):' -ForegroundColor Cyan
Write-Host ('{0,-6} {1,-8} {2,-6} {3,-6} {4,-6}' -f 'Offset', 'Changes', 'Min', 'Max', 'Base')
foreach ($i in ($changes.Keys | Sort-Object { $changes[$_] } -Descending)) {
    $min = if ($minVals.ContainsKey($i)) { $minVals[$i] } else { '?' }
    $max = if ($maxVals.ContainsKey($i)) { $maxVals[$i] } else { '?' }
    Write-Host ('0x{0:X2}   {1,-8} {2,-6} {3,-6} {4,-6}' -f $i, $changes[$i], $min, $max, $baseline[$i])
}

Write-Host ''
Write-Host "Full samples saved to: $csvPath"
Write-Host 'Tip: temperature registers usually track the ACPI temp; fan tach registers change slower.'
