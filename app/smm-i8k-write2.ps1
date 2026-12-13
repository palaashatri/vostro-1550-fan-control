# smm-i8k-write2.ps1 - try EBX=1 level, then restore. Tach/temp sampled throughout.
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
. (Join-Path $PSScriptRoot 'EcAccess.ps1')

$logPath = 'C:\Users\dellwithit\AppData\Local\Temp\opencode\smm-i8k-write2.log'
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
    try {
        $r = Invoke-SmmCall -Handle $h -Eax $Eax -Ebx $Ebx -Ecx 0 -Edx 0
        Log ("  -> EAX={0} (0x{0:X}) EBX={1} (0x{1:X})" -f $r.Eax, $r.Ebx)
        return $r
    } catch { Log "  ERROR: $_"; return $null }
}
function Sample($tag, $secs) {
    for ($i = 1; $i -le $secs; $i++) {
        Start-Sleep 1
        EcInfo "$tag t+$i"
        if ($script:tempNow -ge 88) { Log 'TEMP GUARD HIT'; return $false }
    }
    return $true
}

try {
    EcInfo 'baseline'
    $ok = Sample 'idle-check' 2
    if ($ok) { Smm 'set fan EBX=1' 0x02A3 1; $ok = Sample 'after-EBX1' 5 }
    if ($ok) { Smm 'set fan EBX=0x100' 0x02A3 0x100; $ok = Sample 'after-EBX100' 5 }
    Smm 'enable EC auto (restore)' 0x35A3 0
    Sample 'after-restore' 3 | Out-Null
} finally {
    Close-EcDevice
    Log 'DONE'
    $sw.Close()
}
