# smm-i8k-write5.ps1 - EBX=(level<<8)|fan test, EC auto disabled first, under load.
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
. (Join-Path $PSScriptRoot 'EcAccess.ps1')

$logPath = 'C:\Users\dellwithit\AppData\Local\Temp\opencode\smm-i8k-write5.log'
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
function Smm($label, $Eax, $Ebx) {
    Log "ABOUT TO CALL $label EAX=0x$($Eax.ToString('X')) EBX=0x$($Ebx.ToString('X'))"
    $r = Invoke-SmmCall -Handle $h -Eax $Eax -Ebx $Ebx -Ecx 0 -Edx 0
    Log ("  -> EAX={0} (0x{0:X}) EBX={1}" -f $r.Eax, $r.Ebx)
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
    Log 'Applying CPU load for 30 s...'
    $loaders = @(1..2 | ForEach-Object { Start-Process powershell -ArgumentList '-NoProfile', '-Command', 'while ($true) { }' -WindowStyle Hidden -PassThru })
    Start-Sleep -Seconds 30
    EcInfo 'under load'

    $ok = $true
    if ($ok) { Smm 'disable EC auto' 0x34A3 0; $ok = Sample 'after-disable' 3 }
    if ($ok) { Smm 'set EBX=0x100 (lvl1 fan0)' 0x02A3 0x100; $ok = Sample 'after-lvl1' 6 }
    if ($ok) { Smm 'set EBX=0x200 (lvl2 fan0)' 0x02A3 0x200; $ok = Sample 'after-lvl2' 6 }
    if ($ok) { Smm 'set EBX=0x000 (lvl0 fan0)' 0x02A3 0x000; $ok = Sample 'after-lvl0' 6 }
} finally {
    try { Smm 'enable EC auto (restore)' 0x35A3 0 } catch { Log "restore failed: $_" }
    $loaders | ForEach-Object { Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue }
    Sample 'after-restore' 3 | Out-Null
    Close-EcDevice
    Log 'DONE'
    $sw.Close()
}
