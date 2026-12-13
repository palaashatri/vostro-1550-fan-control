param(
    [Parameter(Mandatory)][uint32]$Index,
    [Parameter(Mandatory)][uint32]$NewVal,
    [Parameter(Mandatory)][uint32]$OrigVal
)
$logPath = 'C:\Users\dellwithit\AppData\Local\Temp\opencode\token-writetest2.log'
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
        $hi = Read-EcByte -Handle $h -Offset ([byte]0x95)
        $ae = Read-EcByte -Handle $h -Offset ([byte]0xAE)
        Log ("{0}: temp={1}C tach={2}/{3} AE={4}" -f $tag, $t, $lo, $hi, $ae)
    } catch { Log "$tag EC err: $_" }
}

EcInfo 'baseline'
Log "ABOUT TO WRITE idx $Index = $NewVal (orig $OrigVal)"
try {
    $r = Invoke-DellSmi -Class 1 -Selector 0 -Input1 $Index -Input2 $NewVal -Input3 0
    Log ("write result: O1={0} O2={1} O3={2} O4={3}" -f $r.Output1, $r.Output2, $r.Output3, $r.Output4)
} catch { Log "WRITE ERROR: $_" }
for ($i = 1; $i -le 6; $i++) { Start-Sleep 1; EcInfo "t+$i" }

Log "ABOUT TO RESTORE idx $Index = $OrigVal"
try {
    $r = Invoke-DellSmi -Class 1 -Selector 0 -Input1 $Index -Input2 $OrigVal -Input3 0
    Log ("restore result: O1={0} O2={1} O3={2} O4={3}" -f $r.Output1, $r.Output2, $r.Output3, $r.Output4)
} catch { Log "RESTORE ERROR: $_" }
Start-Sleep 2; EcInfo 'after restore'
try {
    $r = Invoke-DellSmi -Class 0 -Selector 0 -Input1 $Index
    Log ("readback: O1={0} O2={1}" -f $r.Output1, $r.Output2)
} catch { Log "READBACK ERROR: $_" }

Close-EcDevice
Log 'DONE'
$sw.Close()
