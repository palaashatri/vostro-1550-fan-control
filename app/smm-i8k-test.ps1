# smm-i8k-test.ps1 - read-only tests of the Dell i8k SMM interface (via IOCTL_SMM_CALL).
# Step 1: EAX=0x10A3 (temperature, EDX=sensor index 0)
# Step 2: EAX=0x01A3 (fan speed, EBX=0)
# Each call is logged (flushed) BEFORE it executes. No writes to fan state.
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
. (Join-Path $PSScriptRoot 'EcAccess.ps1')

$logPath = 'C:\Users\dellwithit\AppData\Local\Temp\opencode\smm-i8k-test.log'
$sw = [IO.StreamWriter]::new($logPath, $false)
function Log($m) { $sw.WriteLine($m); $sw.Flush(); Write-Host $m }

$h = Open-EcDevice
try {
    $tempEC = Read-EcByte -Handle $h -Offset ([byte]0xA8)
    $tach = Read-EcByte -Handle $h -Offset ([byte]0x94)
    Log "context: EC temp=$tempEC C tach94=$tach"

    Log 'ABOUT TO CALL EAX=0x10A3 EDX=0 (temp read)'
    $r = Invoke-SmmCall -Handle $h -Eax 0x10A3 -Ebx 0 -Ecx 0 -Edx 0
    Log ("0x10A3 -> EAX={0} (0x{0:X}) EBX={1} ECX={2} EDX={3} (0x{3:X})" -f $r.Eax, $r.Ebx, $r.Ecx, $r.Edx)

    Log 'ABOUT TO CALL EAX=0x01A3 EBX=0 (fan speed fan0)'
    $r = Invoke-SmmCall -Handle $h -Eax 0x01A3 -Ebx 0 -Ecx 0 -Edx 0
    Log ("0x01A3 EBX=0 -> EAX={0} (0x{0:X}) EBX={1} (0x{1:X}) ECX={2} EDX={3}" -f $r.Eax, $r.Ebx, $r.Ecx, $r.Edx)

    Log 'ABOUT TO CALL EAX=0x01A3 EBX=0x100 (fan speed fan1?)'
    $r = Invoke-SmmCall -Handle $h -Eax 0x01A3 -Ebx 0x100 -Ecx 0 -Edx 0
    Log ("0x01A3 EBX=0x100 -> EAX={0} (0x{0:X}) EBX={1} (0x{1:X})" -f $r.Eax, $r.Ebx)
} catch {
    Log "ERROR: $_"
} finally {
    Close-EcDevice
    Log 'DONE'
    $sw.Close()
}
