$logPath = 'C:\Users\dellwithit\AppData\Local\Temp\opencode\token-indices.log'
$sw = [IO.StreamWriter]::new($logPath, $false)
function Log($m) { $sw.WriteLine($m); $sw.Flush() }
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
. 'C:\Users\dellwithit\Documents\Default Project\ec-fan-control\app\DellSmi.ps1'
. 'C:\Users\dellwithit\Documents\Default Project\ec-fan-control\app\EcAccess.ps1'

$h = Open-EcDevice
function EcInfo($tag) {
    try {
        $t = Read-EcByte -Handle $h -Offset ([byte]0xA8)
        $lo = Read-EcByte -Handle $h -Offset ([byte]0x94)
        Log ("{0}: temp={1}C tach94={2}" -f $tag, $t, $lo)
    } catch { Log "$tag EC err: $_" }
}

EcInfo 'baseline'
foreach ($idx in 0..15) {
    Log "ABOUT TO READ index $idx"
    try {
        $r = Invoke-DellSmi -Class 0 -Selector 0 -Input1 ([uint32]$idx)
        Log ("idx {0}: O1={1} O2={2} O3={3} O4={4}" -f $idx, $r.Output1, $r.Output2, $r.Output3, $r.Output4)
    } catch { Log "idx $idx ERROR $_" }
}
foreach ($idx in 0x8000..0x8003) {
    Log "ABOUT TO READ special 0x{0:X}" -f $idx
    try {
        $r = Invoke-DellSmi -Class 0 -Selector 0 -Input1 ([uint32]$idx)
        Log ("special 0x{0:X}: O1={1} O2={2} O3={3} O4={4}" -f $idx, $r.Output1, $r.Output2, $r.Output3, $r.Output4)
    } catch { Log "special $idx ERROR $_" }
}
EcInfo 'after'
Close-EcDevice
Log 'DONE'
$sw.Close()
