# smm-i8k-test2.ps1 - more read-only i8k probes (temperature sensors, fan state variants).
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
. (Join-Path $PSScriptRoot 'EcAccess.ps1')

$logPath = 'C:\Users\dellwithit\AppData\Local\Temp\opencode\smm-i8k-test2.log'
$sw = [IO.StreamWriter]::new($logPath, $false)
function Log($m) { $sw.WriteLine($m); $sw.Flush(); Write-Host $m }

$h = Open-EcDevice
function Call($label, $Eax, $Ebx, $Ecx, $Edx) {
    Log "ABOUT TO CALL $label EAX=0x$($Eax.ToString('X')) EBX=0x$($Ebx.ToString('X')) ECX=0x$($Ecx.ToString('X')) EDX=0x$($Edx.ToString('X'))"
    try {
        $r = Invoke-SmmCall -Handle $h -Eax $Eax -Ebx $Ebx -Ecx $Ecx -Edx $Edx
        Log ("  -> EAX={0} (0x{0:X}) EBX={1} (0x{1:X}) ECX={2} (0x{2:X}) EDX={3} (0x{3:X})" -f $r.Eax, $r.Ebx, $r.Ecx, $r.Edx)
    } catch { Log "  ERROR: $_" }
}

try {
    $tempEC = Read-EcByte -Handle $h -Offset ([byte]0xA8)
    $tach = Read-EcByte -Handle $h -Offset ([byte]0x94)
    Log "context: EC temp=$tempEC C tach94=$tach"

    Call 'temp GPU?'    0x11A3 0 0 0
    Call 'temp ambient?' 0x12A3 0 0 0
    Call 'fan spd EDX=0x100' 0x01A3 0 0 0x100
    Call 'fan spd ECX=1'     0x01A3 0 1 0
    Call 'fan state 0x03A3 EBX=0' 0x03A3 0 0 0
    Call 'fan state 0x03A3 EBX=1' 0x03A3 1 0 0
} finally {
    Close-EcDevice
    Log 'DONE'
    $sw.Close()
}
