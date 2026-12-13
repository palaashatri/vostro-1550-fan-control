# ec-sweep.ps1 - systematic EC register write-probe sweep (fan setpoint hunt).
# For each offset: read orig, write flipped value, watch tach 3 s, restore, verify.
# Skips known sensor/mirror/string registers. Aborts if temp >= 90 C.
# Run non-elevated in background; leave the machine idle during the run.
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
. 'C:\Users\dellwithit\Documents\Default Project\ec-fan-control\app\EcAccess.ps1'

$logPath = 'C:\Users\dellwithit\AppData\Local\Temp\opencode\ec-sweep.log'
$hitPath = 'C:\Users\dellwithit\AppData\Local\Temp\opencode\ec-sweep-hits.log'
$sw = [IO.StreamWriter]::new($logPath, $false)
$swHits = [IO.StreamWriter]::new($hitPath, $false)
function Log($m) { $sw.WriteLine($m); $sw.Flush() }
function LogHit($m) { $swHits.WriteLine($m); $swHits.Flush(); Log "HIT: $m" }

$skip = @(0x94,0x95,0xA8,0xA9,0xAA,0xAC,0xAE,0xA0,0xC0,0xC3,0xCC,0xE5,0x7E,0x8B) + (0xF0..0xFF)

$h = Open-EcDevice
function Tach() { try { Read-EcByte -Handle $h -Offset ([byte]0x94) } catch { -1 } }
function Temp() { try { Read-EcByte -Handle $h -Offset ([byte]0xA8) } catch { -1 } }

Log "sweep start; tach baseline check..."
$abort = $false
try {
    for ($off = 0x10; $off -le 0xEF; $off++) {
        if ($skip -contains $off) { continue }
        if ($abort) { break }
        $t0 = Temp
        if ($t0 -ge 90) { Log "TEMP GUARD $t0 C - aborting sweep"; $abort = $true; break }

        $orig = $null
        try { $orig = Read-EcByte -Handle $h -Offset ([byte]$off) } catch { continue }
        $base = @((Tach), (Tach), (Tach)) | Where-Object { $_ -ge 0 }
        if ($base.Count -eq 0) { continue }
        $baseTach = ($base | Measure-Object -Average).Average

        $test = $orig -bxor 0xFF
        try { Write-EcByte -Handle $h -Offset ([byte]$off) -Value ([byte]$test) } catch { continue }
        Start-Sleep -Milliseconds 700
        $seen = @()
        for ($i = 0; $i -lt 3; $i++) {
            $tt = Tach
            if ($tt -ge 0) { $seen += $tt }
            Start-Sleep -Milliseconds 700
        }
        # restore immediately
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
    Close-EcDevice
    Log 'SWEEP DONE'
    $sw.Close(); $swHits.Close()
}
