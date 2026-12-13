# smm-i8k-write7.ps1 - upper-byte level encodings test under load.
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
. (Join-Path $PSScriptRoot 'EcAccess.ps1')

$logPath = 'C:\Users\dellwithit\AppData\Local\Temp\opencode\smm-i8k-write7.log'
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
    Log ("  -> EAX={0} (0x{0:X})" -f $r.Eax)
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
    if ($ok) { Smm 'disable' 0x34A3 0 0 0; $ok = Sample 'after-disable' 2 }
    if ($ok) { Smm 'EBX=0x20000' 0x02A3 0x20000 0 0; $ok = Sample 'after-EBXb2' 4 }
    if ($ok) { Smm 'ECX=0x20000' 0x02A3 0 0x20000 0; $ok = Sample 'after-ECXb2' 4 }
    if ($ok) { Smm 'EDX=0x20000' 0x02A3 0 0 0x20000; $ok = Sample 'after-EDXb2' 4 }
} finally {
    try { Smm 'enable (restore)' 0x35A3 0 0 0 } catch { Log "restore failed: $_" }
    $loaders | ForEach-Object { Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue }
    Sample 'after-restore' 3 | Out-Null
    Close-EcDevice
    Log 'DONE'
    $sw.Close()
}
