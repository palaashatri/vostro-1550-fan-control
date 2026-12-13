# smm-i8k-write8.ps1 - EDX-as-level test (requires driver with imm8-OUT SmmTrigger).
# Under load: disable EC auto, set EAX=0x02A3 with EDX=2,1,0; sample tach; restore.
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
. (Join-Path $PSScriptRoot 'EcAccess.ps1')

$logPath = 'C:\Users\dellwithit\AppData\Local\Temp\opencode\smm-i8k-write8.log'
$sw = [IO.StreamWriter]::new($logPath, $false)
function Log($m) { $sw.WriteLine($m); $sw.Flush(); Write-Host $m }

$h = Open-EcDevice
$script:tempNow = 0
function EcInfo($tag) {
    try {
        $t = Read-EcByte -Handle $h -Offset ([byte]0xA8)
        $lo = Read-EcByte -Handle $h -Offset ([byte]0x94)
        $script:tempNow = $t
        Log ("{0}: temp={1}C tach94={2}" -f $tag, $t, $lo)
    } catch { Log "$tag EC err: $_" }
}
function Smm($label, $Eax, $Ebx, $Ecx, $Edx) {
    Log "ABOUT TO CALL $label EAX=0x$($Eax.ToString('X')) EBX=0x$($Ebx.ToString('X')) ECX=0x$($Ecx.ToString('X')) EDX=0x$($Edx.ToString('X'))"
    $r = Invoke-SmmCall -Handle $h -Eax $Eax -Ebx $Ebx -Ecx $Ecx -Edx $Edx
    Log ("  -> EAX={0} (0x{0:X}) EBX={1} ECX={2} EDX={3}" -f $r.Eax, $r.Ebx, $r.Ecx, $r.Edx)
    return $r
}
function Sample($tag, $secs) {
    for ($i = 1; $i -le $secs; $i++) {
        Start-Sleep 1
        EcInfo "$tag t+$i"
        if ($script:tempNow -ge 88) { Log 'TEMP GUARD HIT'; return $false }
    }
    return $true
}

$loaders = @()
try {
    EcInfo 'baseline'
    # sanity: temp read with EDX=0 must now behave (sensor index in EDX)
    Smm 'temp read EDX=0' 0x10A3 0 0 0
    Log 'Applying CPU load for 30 s...'
    $loaders = @(1..2 | ForEach-Object { Start-Process powershell -ArgumentList '-NoProfile', '-Command', 'while ($true) { }' -WindowStyle Hidden -PassThru })
    Start-Sleep -Seconds 30
    EcInfo 'under load'

    $ok = $true
    if ($ok) { Smm 'disable' 0x34A3 0 0 0; $ok = Sample 'after-disable' 3 }
    if ($ok) { Smm 'set EDX=2' 0x02A3 0 0 2; $ok = Sample 'after-EDX2' 5 }
    if ($ok) { Smm 'set EDX=1' 0x02A3 0 0 1; $ok = Sample 'after-EDX1' 5 }
    if ($ok) { Smm 'set EDX=0' 0x02A3 0 0 0; $ok = Sample 'after-EDX0' 5 }
} finally {
    try { Smm 'enable (restore)' 0x35A3 0 0 0 } catch { Log "restore failed: $_" }
    $loaders | ForEach-Object { Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue }
    Sample 'after-restore' 3 | Out-Null
    Close-EcDevice
    Log 'DONE'
    $sw.Close()
}
