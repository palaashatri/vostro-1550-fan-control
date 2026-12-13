# dell-token-probe.ps1 - READ-ONLY Dell SMBIOS token probe (elevated).
# Reads fan-related tokens via BDat/BFn DoBFn. Never writes a token.
# Usage: powershell -ExecutionPolicy Bypass -File app\dell-token-probe.ps1

Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
. (Join-Path $PSScriptRoot 'DellSmi.ps1')

$outDir = Join-Path $PSScriptRoot 'discovery'
New-Item -ItemType Directory -Path $outDir -Force | Out-Null
$csvPath = Join-Path $outDir ("dell-tokens-{0}.csv" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))

$tokens = [ordered]@{
    'FanControlOverrideEnable'  = 0x02FD
    'FanControlOverrideDisable' = 0x02FE
    'FanSpeedAuto'              = 0x0332
    'FanSpeedHigh(named)'       = 0x0333
    'FanSpeedMedium(named)'     = 0x0334
    'FanSpeedLow(named)'        = 0x0335
    'FanSpeedMediumHigh'        = 0x0405
    'FanSpeedMediumLow'         = 0x0406
    'Fan1Rpm'                   = 0xF600
    'Fan2Rpm'                   = 0xF610
}

$rows = @()
foreach ($k in $tokens.Keys) {
    try {
        $r = Get-DellToken -Token $tokens[$k]
        if ($null -eq $r) {
            Write-Host ("{0,-28} token 0x{1:X4}: NOT READABLE (unsupported or no BFn instance)" -f $k, $tokens[$k]) -ForegroundColor Yellow
            $rows += [pscustomobject]@{ Token = $k; Id = ('0x{0:X4}' -f $tokens[$k]); Status = 'unreadable'; Current = ''; SetValue = '' }
        } else {
            Write-Host ("{0,-28} token 0x{1:X4}: current={2} set={3}" -f $k, $tokens[$k], $r.Output2, $r.Output3) -ForegroundColor Green
            $rows += [pscustomobject]@{ Token = $k; Id = ('0x{0:X4}' -f $tokens[$k]); Status = 'ok'; Current = $r.Output2; SetValue = $r.Output3 }
        }
    } catch {
        Write-Host ("{0,-28} token 0x{1:X4}: ERROR {2}" -f $k, $tokens[$k], $_.Exception.Message) -ForegroundColor Red
        $rows += [pscustomobject]@{ Token = $k; Id = ('0x{0:X4}' -f $tokens[$k]); Status = 'error'; Current = ''; SetValue = '' }
    }
}

$rows | Export-Csv $csvPath -NoTypeInformation
Write-Host ''
Write-Host "Saved: $csvPath"
if (($rows | Where-Object Status -eq 'ok').Count -ge 3) {
    Write-Host 'Dell SMBIOS token interface IS available on this machine.' -ForegroundColor Green
} else {
    Write-Host 'Token interface not confirmed - see docs/research.md for fallback paths.' -ForegroundColor Yellow
}
