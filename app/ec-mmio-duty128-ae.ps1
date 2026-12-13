# ec-mmio-duty128-ae.ps1 - test if EC RAM AE feeds code-128 duty (r0 source hypothesis).
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
. 'C:\Users\dellwithit\Documents\Default Project\ec-fan-control\app\EcAccess.ps1'

$h = Open-EcDevice
function Tach() { try { Read-EcByte -Handle $h -Offset ([byte]0x94) } catch { -1 } }
function Temp() { try { Read-EcByte -Handle $h -Offset ([byte]0xA8) } catch { -1 } }
function Sample($tag, $n) {
    $s = @()
    for ($i = 0; $i -lt $n; $i++) { $s += Tach; Start-Sleep -Milliseconds 700 }
    Write-Host ("{0}: tach=[{1}] temp={2}" -f $tag, ($s -join ','), (Temp))
}

try {
    Write-Host "baseline tach=$(Tach) temp=$(Temp)"
    $r = Invoke-SmmCall -Handle $h -Eax 0x34A3 -Ebx 0 -Ecx 0 -Edx 0
    Write-Host "disable -> EAX=$($r.Eax)"
    Invoke-EcTxn -Handle $h -Cmd 0xFA -Mode 4 | Out-Null
    $aeOrig = Read-EcByte -Handle $h -Offset ([byte]0xAE)
    Write-Host "AE orig=$aeOrig; writing 200"
    Write-EcByte -Handle $h -Offset ([byte]0xAE) -Value ([byte]200)
    Write-MmioByte -Handle $h -Offset 3 -Value ([byte]0)
    Write-MmioByte -Handle $h -Offset 4 -Value ([byte]128)
    Invoke-EcTxn -Handle $h -Cmd 0x2E -Mode 1 | Out-Null
    Sample 'code128 AE=200' 4
    Write-EcByte -Handle $h -Offset ([byte]0xAE) -Value ([byte]$aeOrig)
} finally {
    try { $r = Invoke-SmmCall -Handle $h -Eax 0x35A3 -Ebx 0 -Ecx 0 -Edx 0; Write-Host "enable -> EAX=$($r.Eax)" } catch { Write-Host "enable failed: $_" }
    Start-Sleep -Seconds 1
    Write-Host "final tach=$(Tach) temp=$(Temp)"
    Close-EcDevice
}
