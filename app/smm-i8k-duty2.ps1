# smm-i8k-duty2.ps1 - EDX byte0 as speed test under load (disable first).
# Steps: load -> disable -> EDX=255 -> EDX=2 -> EDX=1 -> enable. Tach sampled each step.
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
. (Join-Path $PSScriptRoot 'EcAccess.ps1')

$logPath = 'C:\Users\dellwithit\AppData\Local\Temp\opencode\smm-i8k-duty2.log'
$sw = [IO.StreamWriter]::new($logPath, $false)
function Log($m) { $sw.WriteLine($m); $sw.Flush(); Write-Host $m }

$h = Open-EcDevice
$script:tempNow = 0
function EcInfo($tag) {
    try {
        $t = Read-EcByte -Handle $h -Offset ([byte]0xA8)
        $lo = Read-EcByte -Handle $h -Offset ([byte]0x94)
        $hi = Read-EcByte -Handle $h -Offset ([byte]0x95)
        $script:tempNow = $t
        Log ("{0}: temp={1}C tach={2}/{3}" -f $tag, $t, $lo, $hi)
    } catch { Log "$tag EC err: $_" }
}
function Smm($label, $Eax, $Edx) {
    Log "ABOUT TO CALL $label EAX=0x$($Eax.ToString('X')) EDX=0x$($Edx.ToString('X'))"
    $r = Invoke-SmmCall -Handle $h -Eax $Eax -Ebx 0 -Ecx 0 -Edx $Edx
    Log ("  -> EAX={0} (0x{0:X}) EDX={1}" -f $r.Eax, $r.Edx)
    return $r
}
function Sample($tag, $secs) {
    for ($i = 1; $i -le $secs; $i++) {
        Start-Sleep 1
        EcInfo "$tag t+$i"
        if ($script:tempNow -ge 90) { Log 'TEMP GUARD HIT'; return $false }
    }
    return $true
}

$loaders = @()
try {
    EcInfo 'baseline'
    Log 'Applying CPU load for 30 s...'
    $loaders = @(1..2 | ForEach-Object { Start-Process powershell -ArgumentList '-NoProfile', '-Command', 'while ($true) { }' -WindowStyle Hidden -PassThru })
    Start-Sleep -Seconds 30
    EcInfo 'under load'

    $ok = $true
    if ($ok) { Smm 'disable' 0x34A3 0; $ok = Sample 'after-disable' 2 }
    if ($ok) { Smm 'set EDX=255' 0x01A3 255; $ok = Sample 'after-EDX255' 5 }
    if ($ok) { Smm 'set EDX=2' 0x01A3 2; $ok = Sample 'after-EDX2' 5 }
    if ($ok) { Smm 'set EDX=1' 0x01A3 1; $ok = Sample 'after-EDX1' 5 }
} finally {
    try { Smm 'enable (restore)' 0x35A3 0 } catch { Log "restore failed: $_" }
    $loaders | ForEach-Object { Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue }
    Sample 'after-restore' 3 | Out-Null
    Close-EcDevice
    Log 'DONE'
    $sw.Close()
}
