# ec-ae-latch.ps1 - in manual-off state, write EC AE=255 then re-latch via SMI 0x01A3.
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
. 'C:\Users\dellwithit\Documents\Default Project\ec-fan-control\app\EcAccess.ps1'

$h = Open-EcDevice
function Tach() { try { Read-EcByte -Handle $h -Offset ([byte]0x94) } catch { -1 } }
function Temp() { try { Read-EcByte -Handle $h -Offset ([byte]0xA8) } catch { -1 } }
function Smm($label, $Eax) {
    Write-Host "ABOUT TO CALL $label"
    $r = Invoke-SmmCall -Handle $h -Eax $Eax -Ebx 0 -Ecx 0 -Edx 0
    Write-Host ("  -> EAX={0}" -f $r.Eax)
}
function Sample($tag, $n) {
    $s = @()
    for ($i = 0; $i -lt $n; $i++) { $s += Tach; Start-Sleep -Milliseconds 600 }
    Write-Host ("{0}: tach=[{1}] temp={2}" -f $tag, ($s -join ','), (Temp))
}

try {
    Write-Host "baseline tach=$(Tach) temp=$(Temp)"
    Smm 'disable' 0x34A3
    Smm 'setfan (latch off)' 0x01A3
    Sample 'latched-off' 3
    $aeOrig = Read-EcByte -Handle $h -Offset ([byte]0xAE)
    Write-Host "AE orig=$aeOrig; writing 255"
    Write-EcByte -Handle $h -Offset ([byte]0xAE) -Value ([byte]255)
    Sample 'AE=255 (no SMI)' 3
    Smm 'setfan relatch' 0x01A3
    Sample 'after-relatch' 4
    Write-EcByte -Handle $h -Offset ([byte]0xAE) -Value ([byte]$aeOrig)
} finally {
    try { Smm 'enable (restore)' 0x35A3 } catch { Write-Host "restore failed: $_" }
    Start-Sleep -Seconds 1
    Write-Host "final tach=$(Tach) temp=$(Temp)"
    Close-EcDevice
}
