# smm-i8k-setfan.ps1 - TRUE set-fan test: EAX=0x01A3, EDX=(speed<<8)|fan (per static RE).
# Sequence: baseline -> load 30s -> 0x34A3 disable -> 0x01A3 EDX=0x200 -> 0x100 -> 0x000 -> 0x35A3 restore.
# Tach/temp sampled after every step; temp guard 88 C restores immediately.
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
. (Join-Path $PSScriptRoot 'EcAccess.ps1')

$logPath = 'C:\Users\dellwithit\AppData\Local\Temp\opencode\smm-i8k-setfan.log'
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
    Log 'Applying CPU load for 30 s...'
    $loaders = @(1..2 | ForEach-Object { Start-Process powershell -ArgumentList '-NoProfile', '-Command', 'while ($true) { }' -WindowStyle Hidden -PassThru })
    Start-Sleep -Seconds 30
    EcInfo 'under load'

    $ok = $true
    if ($ok) { Smm 'disable EC auto' 0x34A3 0 0 0; $ok = Sample 'after-disable' 3 }
    if ($ok) { Smm 'set fan EDX=0x200 (speed2)' 0x01A3 0 0 0x200; $ok = Sample 'after-speed2' 5 }
    if ($ok) { Smm 'set fan EDX=0x100 (speed1)' 0x01A3 0 0 0x100; $ok = Sample 'after-speed1' 5 }
    if ($ok) { Smm 'set fan EDX=0x000 (speed0)' 0x01A3 0 0 0; $ok = Sample 'after-speed0' 5 }
} finally {
    try { Smm 'enable EC auto (restore)' 0x35A3 0 0 0 } catch { Log "restore failed: $_" }
    $loaders | ForEach-Object { Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue }
    Sample 'after-restore' 3 | Out-Null
    Close-EcDevice
    Log 'DONE'
    $sw.Close()
}
