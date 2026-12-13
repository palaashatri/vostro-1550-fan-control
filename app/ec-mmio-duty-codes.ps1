# ec-mmio-duty-codes.ps1 - test EC cmd-0x2E level codes 128/130/131 (direct duty / RPM).
# FA sync (mode4) -> set [3..6] -> cmd 0x2E mode1 -> tach samples. EC-auto disabled first.
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
. (Join-Path $PSScriptRoot 'EcAccess.ps1')

$logPath = 'C:\Users\dellwithit\AppData\Local\Temp\opencode\ec-mmio-duty-codes.log'
$sw = [IO.StreamWriter]::new($logPath, $false)
function Log($m) { $sw.WriteLine($m); $sw.Flush(); Write-Host $m }

$h = Open-EcDevice
function Tach() { try { Read-EcByte -Handle $h -Offset ([byte]0x94) } catch { -1 } }
function Temp() { try { Read-EcByte -Handle $h -Offset ([byte]0xA8) } catch { -1 } }
function Sample($tag, $n) {
    $s = @()
    for ($i = 0; $i -lt $n; $i++) { $s += Tach; Start-Sleep -Milliseconds 700 }
    Log ("{0}: tach=[{1}] temp={2}" -f $tag, ($s -join ','), (Temp))
}
function Set-Code($label, [Hashtable]$Bytes) {
    Invoke-EcTxn -Handle $h -Cmd 0xFA -Mode 4 | Out-Null
    foreach ($k in $Bytes.Keys) { Write-MmioByte -Handle $h -Offset $k -Value ([byte]$Bytes[$k]) }
    Invoke-EcTxn -Handle $h -Cmd 0x2E -Mode 1 | Out-Null
    Log "applied $label"
    Sample $label 4
}

try {
    Log "baseline tach=$(Tach) temp=$(Temp)"
    $r = Invoke-SmmCall -Handle $h -Eax 0x34A3 -Ebx 0 -Ecx 0 -Edx 0
    Log "disable -> EAX=$($r.Eax)"
    Sample 'after-disable' 2
    Set-Code 'code128 duty200' @{3=200; 4=128; 5=0; 6=0}
    Set-Code 'code128 duty100' @{3=100; 4=128; 5=0; 6=0}
    Set-Code 'code130 duty200' @{3=200; 4=130; 5=0; 6=0}
    Set-Code 'code131 rpm4750' @{3=0x8E; 4=131; 5=0; 6=0x12}
    Set-Code 'code131 rpm2500' @{3=0xC4; 4=131; 5=0; 6=0x09}
} catch { Log "ERROR: $_" }
finally {
    try {
        $r = Invoke-SmmCall -Handle $h -Eax 0x35A3 -Ebx 0 -Ecx 0 -Edx 0
        Log "enable -> EAX=$($r.Eax)"
    } catch { Log "enable failed: $_" }
    Sample 'after-restore' 3 | Out-Null
    Log "final tach=$(Tach) temp=$(Temp)"
    Close-EcDevice
    Log 'DONE'
    $sw.Close()
}
