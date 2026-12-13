# smm-i8k-write.ps1 - guarded i8k fan write test (disable EC auto -> set level -> restore).
# Steps: 0x34A3 disable, 0x02A3 EBX=2, 0x02A3 EBX=0, 0x35A3 enable. Temp guard 88 C.
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
. (Join-Path $PSScriptRoot 'EcAccess.ps1')

$logPath = 'C:\Users\dellwithit\AppData\Local\Temp\opencode\smm-i8k-write.log'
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
        Log ("  -> EAX={0} (0x{0:X}) EBX={1}" -f $r.Eax, $r.Ebx)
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
    $ok = $true
    if ($ok) { Smm 'disable EC auto' 0x34A3 0; $ok = Sample 'after-disable' 3 }
    if ($ok) { Smm 'set fan level 2' 0x02A3 2; $ok = Sample 'after-level2' 4 }
    if ($ok) { Smm 'set fan level 0' 0x02A3 0; $ok = Sample 'after-level0' 4 }
    Smm 'enable EC auto (restore)' 0x35A3 0
    Sample 'after-restore' 3 | Out-Null
} finally {
    Close-EcDevice
    Log 'DONE'
    $sw.Close()
}
