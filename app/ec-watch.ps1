# ec-watch.ps1 - READ-ONLY high-resolution watch of selected EC registers.
# Runs idle -> CPU load -> cooldown phases and saves a time series CSV.
#
# Usage: powershell -ExecutionPolicy Bypass -File ec-watch.ps1 [-Offsets 0x94,0xA8,...] [-IdleSeconds 15] [-LoadSeconds 45] [-CooldownSeconds 30]

param(
    [int[]]$Offsets = @(0x94, 0x95, 0xA0, 0xA8, 0xA9, 0xAA, 0xAB, 0xAC, 0xAD, 0xAE, 0xE8, 0xEE),
    [int]$IdleSeconds = 15,
    [int]$LoadSeconds = 45,
    [int]$CooldownSeconds = 30,
    [int]$IntervalMs = 250
)

Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
. (Join-Path $PSScriptRoot 'EcAccess.ps1')

$outDir = Join-Path $PSScriptRoot 'discovery'
New-Item -ItemType Directory -Path $outDir -Force | Out-Null
$csvPath = Join-Path $outDir ("ec-watch-{0}.csv" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))

$handle = Open-EcDevice
$samples = New-Object System.Collections.Generic.List[object]
$loaders = @()

function Take-Sample([string]$Phase) {
    $o = [ordered]@{ Time = (Get-Date -Format 'HH:mm:ss.fff'); Phase = $Phase }
    foreach ($off in $Offsets) {
        try { $o[('r{0:X2}' -f $off)] = Read-EcByte -Handle $handle -Offset ([byte]$off) }
        catch { $o[('r{0:X2}' -f $off)] = -1 }
    }
    $samples.Add([pscustomobject]$o)
}

function Run-Phase([string]$Phase, [int]$Seconds) {
    $deadline = (Get-Date).AddSeconds($Seconds)
    while ((Get-Date) -lt $deadline) {
        Take-Sample $Phase
        Start-Sleep -Milliseconds $IntervalMs
    }
}

try {
    Write-Host "Watching offsets: $(($Offsets | ForEach-Object { '0x{0:X2}' -f $_ }) -join ', ')"
    Run-Phase 'idle' $IdleSeconds

    Write-Host "Applying CPU load for $LoadSeconds s..."
    $loaders = @(1..2 | ForEach-Object { Start-Process powershell -ArgumentList '-NoProfile', '-Command', 'while ($true) { }' -WindowStyle Hidden -PassThru })
    Run-Phase 'load' $LoadSeconds

    $loaders | ForEach-Object { Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue }
    $loaders = @()

    Write-Host "Cooldown for $CooldownSeconds s..."
    Run-Phase 'cool' $CooldownSeconds
} finally {
    $loaders | ForEach-Object { Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue }
    Close-EcDevice
}

$samples | Export-Csv -Path $csvPath -NoTypeInformation
Write-Host "Saved $($samples.Count) samples to $csvPath"

# Phase summary: min/max per register and phase
Write-Host ''
Write-Host ('{0,-5} {1,-14} {2,-14} {3,-14}' -f 'Reg', 'Idle(min/max)', 'Load(min/max)', 'Cool(min/max)')
foreach ($off in $Offsets) {
    $col = 'r{0:X2}' -f $off
    $range = {
        param($phase)
        $v = $samples | Where-Object Phase -eq $phase | ForEach-Object { $_.$col }
        if ($v) { '{0}/{1}' -f ($v | Measure-Object -Minimum).Minimum, ($v | Measure-Object -Maximum).Maximum } else { '-' }
    }
    Write-Host ('0x{0:X2}  {1,-14} {2,-14} {3,-14}' -f $off, (& $range 'idle'), (& $range 'load'), (& $range 'cool'))
}
