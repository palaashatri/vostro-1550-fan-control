# ec-sweep-manual.ps1 - EC register write-probe sweep with EC-auto DISABLED via SMI.
# Sequence: baseline -> SMI 0x34A3 (disable) -> sweep offsets -> SMI 0x35A3 (enable, finally).
# Per offset: read orig, flip, watch tach 3 s, restore. Temp guard 88 C aborts + restores.
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
. 'C:\Users\dellwithit\Documents\Default Project\ec-fan-control\app\EcAccess.ps1'

$logPath = 'C:\Users\dellwithit\AppData\Local\Temp\opencode\ec-sweep-manual.log'
$hitPath = 'C:\Users\dellwithit\AppData\Local\Temp\opencode\ec-sweep-manual-hits.log'
$sw = [IO.StreamWriter]::new($logPath, $false)
$swHits = [IO.StreamWriter]::new($hitPath, $false)
function Log($m) { $sw.WriteLine($m); $sw.Flush(); Write-Host $m }
function LogHit($m) { $swHits.WriteLine($m); $swHits.Flush(); Log "HIT: $m" }

$skip = @(0x94,0x95,0xA8,0xA9,0xAA,0xAC,0xAE,0xA0,0xC0,0xC3,0xCC,0xE5,0x7E,0x8B) + (0xF0..0xFF)

$h = Open-EcDevice
function Tach() { try { Read-EcByte -Handle $h -Offset ([byte]0x94) } catch { -1 } }
function Temp() { try { Read-EcByte -Handle $h -Offset ([byte]0xA8) } catch { -1 } }

try {
    Log "baseline tach=$(Tach) temp=$(Temp)"
    Log 'ABOUT TO CALL disable EAX=0x34A3'
    $r = Invoke-SmmCall -Handle $h -Eax 0x34A3 -Ebx 0 -Ecx 0 -Edx 0
    Log ("disable -> EAX={0}" -f $r.Eax)
    Start-Sleep 2
    Log "manual mode tach=$(Tach) temp=$(Temp)"

    for ($off = 0x10; $off -le 0xEF; $off++) {
        if ($skip -contains $off) { continue }
        $t0 = Temp
        if ($t0 -ge 88) { Log "TEMP GUARD $t0 C - aborting sweep"; break }
        $orig = $null
        try { $orig = Read-EcByte -Handle $h -Offset ([byte]$off) } catch { continue }
        $baseArr = @((Tach), (Tach)) | Where-Object { $_ -ge 0 }
        if ($baseArr.Count -eq 0) { continue }
        $baseTach = ($baseArr | Measure-Object -Average).Average
        $test = $orig -bxor 0xFF
        try { Write-EcByte -Handle $h -Offset ([byte]$off) -Value ([byte]$test) } catch { continue }
        Start-Sleep -Milliseconds 700
        $seen = @()
        for ($i = 0; $i -lt 3; $i++) {
            $tt = Tach
            if ($tt -ge 0) { $seen += $tt }
            Start-Sleep -Milliseconds 700
        }
        try { Write-EcByte -Handle $h -Offset ([byte]$off) -Value ([byte]$orig) } catch {}
        if ($seen.Count) {
            $avg = ($seen | Measure-Object -Average).Average
            $delta = [math]::Abs($avg - $baseTach)
            if ($delta -ge 8) {
                Start-Sleep -Milliseconds 800
                $after = Tach
                LogHit ("offset 0x{0:X2}: orig={1} test={2} tachBase={3:N1} tachTest={4:N1} tachAfterRestore={5} temp={6}" -f $off, $orig, $test, $baseTach, $avg, $after, (Temp))
            } else {
                Log ("0x{0:X2} orig={1} no-effect (delta {2:N1})" -f $off, $orig, $delta)
            }
        }
    }
} finally {
    try {
        Log 'ABOUT TO CALL enable EAX=0x35A3 (restore)'
        $r = Invoke-SmmCall -Handle $h -Eax 0x35A3 -Ebx 0 -Ecx 0 -Edx 0
        Log ("enable -> EAX={0}" -f $r.Eax)
    } catch { Log "enable failed: $_" }
    Log "final tach=$(Tach) temp=$(Temp)"
    Close-EcDevice
    Log 'SWEEP-MANUAL DONE'
    $sw.Close(); $swHits.Close()
}
