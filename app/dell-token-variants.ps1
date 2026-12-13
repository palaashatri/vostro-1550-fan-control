$log = 'C:\Users\dellwithit\AppData\Local\Temp\opencode\wmi-variants.log'
'' | Out-File $log -Force
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
. 'C:\Users\dellwithit\Documents\Default Project\ec-fan-control\app\DellSmi.ps1'

function Try-Read([string]$Label, [uint16]$Class, [uint16]$Sel, [uint32]$Tok) {
    try {
        $r = Invoke-DellSmi -Class $Class -Selector $Sel -Input1 $Tok
        if ($null -eq $r) { "$Label : no instance" | Out-File $log -Append }
        else { "$Label : O1=$($r.Output1) O2=$($r.Output2) O3=$($r.Output3) O4=$($r.Output4)" | Out-File $log -Append }
    } catch { "$Label : ERROR $($_.Exception.Message)" | Out-File $log -Append }
}

Try-Read 'LCD token 0x007D c0 s0 (control)' 0 0 0x007D
Try-Read 'FanOverride 0x02FD c0 s0' 0 0 0x02FD
Try-Read 'FanOverride 0x02FD c0 s1' 0 1 0x02FD
Try-Read 'FanOverride 0x02FD c0 s2' 0 2 0x02FD
Try-Read 'FanOverride 0x02FD c0 s3' 0 3 0x02FD
Try-Read 'FanOverride 0x02FD c2 s0' 2 0 0x02FD
Try-Read 'FanAuto 0x0332 c0 s2' 0 2 0x0332
Try-Read 'ThermalMode info c17 s19' 17 19 0
Try-Read 'Info c17 s0' 17 0 0
'DONE' | Out-File $log -Append
