# smm-i8k-duty.ps1 - characterize duty mapping: EDX=(duty<<8)|fan0 under load, auto disabled.
# Steps: load 30s -> disable -> duty 255 -> 128 -> 64 -> 32 -> enable restore. Tach sampled each step.
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
. (Join-Path $PSScriptRoot 'EcAccess.ps1')

$logPath = 'C:\Users\dellwithit\AppData\Local\Temp\opencode\smm-i8k-duty.log'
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
function Smm($label, $Eax, $Ebx, $Ecx, $Edx) {
    Log "ABOUT TO CALL $label EAX=0x$($Eax.ToString('X')) EDX=0x$($Edx.ToString('X'))"
    $r = Invoke-SmmCall -Handle $h -Eax $Eax -Ebx $Ebx -Ecx $Ecx -Edx $Edx
    Log ("  -> EAX={0} (0x{0:X})" -f $r.Eax)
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
    if ($ok) { Smm 'disable' 0x34A3 0 0 0; $ok = Sample 'after-disable' 2 }
    if ($ok) { Smm 'duty 255' 0x01A3 0 0 0xFF00; $ok = Sample 'duty255' 5 }
    if ($ok) { Smm 'duty 128' 0x01A3 0 0 0x8000; $ok = Sample 'duty128' 5 }
    if ($ok) { Smm 'duty 64' 0x01A3 0 0 0x4000; $ok = Sample 'duty64' 5 }
    if ($ok) { Smm 'duty 32' 0x01A3 0 0 0x2000; $ok = Sample 'duty32' 5 }
} finally {
    try { Smm 'enable (restore)' 0x35A3 0 0 0 } catch { Log "restore failed: $_" }
    $loaders | ForEach-Object { Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue }
    Sample 'after-restore' 3 | Out-Null
    Close-EcDevice
    Log 'DONE'
    $sw.Close()
}
