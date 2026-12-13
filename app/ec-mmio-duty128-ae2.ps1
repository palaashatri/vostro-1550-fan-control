# ec-mmio-duty128-ae2.ps1 - graded AE values under code128: does tach plateau track AE?
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
. 'C:\Users\dellwithit\Documents\Default Project\ec-fan-control\app\EcAccess.ps1'

$h = Open-EcDevice
function Tach2() {
    try {
        $lo = Read-EcByte -Handle $h -Offset ([byte]0x94)
        $hi = Read-EcByte -Handle $h -Offset ([byte]0x95)
        return "$lo/$hi"
    } catch { $script:err = $_; return "err" }
}
function Temp() { try { Read-EcByte -Handle $h -Offset ([byte]0xA8) } catch { -1 } }
function Sample($tag, $n) {
    $s = @()
    for ($i = 0; $i -lt $n; $i++) { $s += Tach2; Start-Sleep -Milliseconds 700 }
    Write-Host ("{0}: tach=[{1}] temp={2}" -f $tag, ($s -join ','), (Temp))
}
function Latch128() {
    Invoke-EcTxn -Handle $h -Cmd 0xFA -Mode 4 | Out-Null
    Write-MmioByte -Handle $h -Offset 3 -Value ([byte]0)
    Write-MmioByte -Handle $h -Offset 4 -Value ([byte]128)
    Invoke-EcTxn -Handle $h -Cmd 0x2E -Mode 1 | Out-Null
}

try {
    Write-Host "baseline tach=$(Tach2) temp=$(Temp)"
    $r = Invoke-SmmCall -Handle $h -Eax 0x34A3 -Ebx 0 -Ecx 0 -Edx 0
    Write-Host "disable -> EAX=$($r.Eax)"
    $aeOrig = Read-EcByte -Handle $h -Offset ([byte]0xAE)
    Write-Host "AE orig=$aeOrig"
    foreach ($ae in 200, 128, 64, 32) {
        Write-EcByte -Handle $h -Offset ([byte]0xAE) -Value ([byte]$ae)
        Latch128
        Sample "AE=$ae code128" 5
    }
    Write-EcByte -Handle $h -Offset ([byte]0xAE) -Value ([byte]$aeOrig)
} finally {
    try { $r = Invoke-SmmCall -Handle $h -Eax 0x35A3 -Ebx 0 -Ecx 0 -Edx 0; Write-Host "enable -> EAX=$($r.Eax)" } catch { Write-Host "enable failed: $_" }
    Start-Sleep -Seconds 1
    Write-Host "final tach=$(Tach2) temp=$(Temp)"
    Close-EcDevice
}
