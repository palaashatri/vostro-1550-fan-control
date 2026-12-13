# ec-coldhunt.ps1 - READ-ONLY EC cold/hot capture for fan mode/setpoint hunt.
# Dumps EC RAM cold (idle), applies CPU load 90 s, dumps hot, idles, dumps cold again.
# Diff highlights registers that change with fan state beyond known temp/tach/AE.
# Run non-elevated in background; do not use the machine during the run.
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
. 'C:\Users\dellwithit\Documents\Default Project\ec-fan-control\app\EcAccess.ps1'

$outDir = 'C:\Users\dellwithit\Documents\Default Project\ec-fan-control\app\discovery'
$logPath = 'C:\Users\dellwithit\AppData\Local\Temp\opencode\ec-coldhunt.log'
$sw = [IO.StreamWriter]::new($logPath, $false)
function Log($m) { $sw.WriteLine($m); $sw.Flush() }

$h = Open-EcDevice
function Dump([string]$tag) {
    $v = Read-EcAll -Handle $h
    Log ("{0}: temp(A8)={1} tach94={2} tach95={3} AE={4}" -f $tag, $v[0xA8], $v[0x94], $v[0x95], $v[0xAE])
    return $v
}

try {
    $cold1 = Dump 'COLD1 (idle)'
    Log 'Applying CPU load for 90 s...'
    $loaders = @(1..2 | ForEach-Object { Start-Process powershell -ArgumentList '-NoProfile', '-Command', 'while ($true) { }' -WindowStyle Hidden -PassThru })
    try {
        Start-Sleep -Seconds 90
        $hot = Dump 'HOT (loaded)'
    } finally {
        $loaders | ForEach-Object { Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue }
    }
    Log 'Idling 120 s for cooldown...'
    Start-Sleep -Seconds 120
    $cold2 = Dump 'COLD2 (cooled)'

    $cold1 | ConvertTo-Json -Compress | Set-Content (Join-Path $outDir 'ec-coldhunt-cold1.json')
    $hot | ConvertTo-Json -Compress | Set-Content (Join-Path $outDir 'ec-coldhunt-hot.json')
    $cold2 | ConvertTo-Json -Compress | Set-Content (Join-Path $outDir 'ec-coldhunt-cold2.json')

    Log ''
    Log '== registers differing HOT vs COLD2 (excluding known 94,95,A8,A9,AA,AC,AE) =='
    $known = 0x94,0x95,0xA8,0xA9,0xAA,0xAC,0xAE
    for ($i = 0; $i -lt 256; $i++) {
        if ($hot[$i] -ne $cold2[$i] -and ($known -notcontains $i)) {
            Log ('0x{0:X2}: hot={1} cold={2} delta={3}' -f $i, $hot[$i], $cold2[$i], ($hot[$i] - $cold2[$i]))
        }
    }
    Log ''
    Log '== known registers for reference =='
    foreach ($i in $known) { Log ('0x{0:X2}: hot={1} cold2={2}' -f $i, $hot[$i], $cold2[$i]) }
} catch {
    Log "ERROR: $_"
} finally {
    Close-EcDevice
    Log 'DONE'
    $sw.Close()
}
