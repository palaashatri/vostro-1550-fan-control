# dell-token-candidates.ps1 - guarded write tests for candidate fan tokens.
# For each candidate: write test value, sample EC tach/temp 4 s, restore original.
# Only bounds-checked indices are used (0..15 bank, 0x8000 specials, selector 0).
# Run elevated. Usage: powershell -ExecutionPolicy Bypass -File app\dell-token-candidates.ps1

Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
. (Join-Path $PSScriptRoot 'DellSmi.ps1')
. (Join-Path $PSScriptRoot 'EcAccess.ps1')

$outDir = Join-Path $PSScriptRoot 'discovery'
New-Item -ItemType Directory -Path $outDir -Force | Out-Null
$logPath = Join-Path $outDir ("dell-candidates-{0}.log" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
$sw = [IO.StreamWriter]::new($logPath, $false)
function Log($m) { $sw.WriteLine($m); $sw.Flush(); Write-Host $m }

$handle = Open-EcDevice
function EcInfo($tag) {
    try {
        $t = Read-EcByte -Handle $handle -Offset ([byte]0xA8)
        $lo = Read-EcByte -Handle $handle -Offset ([byte]0x94)
        $hi = Read-EcByte -Handle $handle -Offset ([byte]0x95)
        $ae = Read-EcByte -Handle $handle -Offset ([byte]0xAE)
        Log ("{0}: temp={1}C tach={2}/{3} AE={4}" -f $tag, $t, $lo, $hi, $ae)
        return $t
    } catch { Log "$tag EC err: $_"; return $null }
}

# token, original (from live reads), test value
$candidates = @(
    @{ Token = 0x8000; Orig = 1;  Test = 0   },
    @{ Token = 0;      Orig = 15; Test = 0   },
    @{ Token = 2;      Orig = 0;  Test = 2   },
    @{ Token = 8;      Orig = 0;  Test = 128 }
)

try {
    EcInfo 'baseline'
    foreach ($c in $candidates) {
        $tok = [uint32]$c.Token
        Log ("`n=== candidate token 0x{0:X} (orig {1} -> test {2}) ===" -f $tok, $c.Orig, $c.Test)
        try {
            $cur = Invoke-DellSmi -Class 0 -Selector 0 -Input1 $tok
            Log ("pre-read: O1={0} O2={1} O3={2} O4={3}" -f $cur.Output1, $cur.Output2, $cur.Output3, $cur.Output4)
            if ($cur.Output1 -ne 0) { Log 'pre-read failed, skipping'; continue }
            $orig = [uint32]$cur.Output2

            Log "ABOUT TO WRITE token 0x$($tok.ToString('X')) = $($c.Test)"
            $r = Invoke-DellSmi -Class 1 -Selector 0 -Input1 $tok -Input2 ([uint32]$c.Test) -Input3 0
            Log ("write: O1={0} O2={1} O3={2} O4={3}" -f $r.Output1, $r.Output2, $r.Output3, $r.Output4)
            for ($i = 1; $i -le 4; $i++) {
                Start-Sleep 1
                $t = EcInfo "t+$i"
                if ($null -ne $t -and $t -ge 90) { Log 'TEMP GUARD - restoring now'; break }
            }
        } finally {
            if ($null -ne $orig) {
                Log "ABOUT TO RESTORE token 0x$($tok.ToString('X')) = $orig"
                try {
                    $r2 = Invoke-DellSmi -Class 1 -Selector 0 -Input1 $tok -Input2 $orig -Input3 0
                    Log ("restore: O1={0} O2={1}" -f $r2.Output1, $r2.Output2)
                } catch { Log "RESTORE ERROR: $_" }
                Start-Sleep 1; EcInfo 'after restore'
                try {
                    $rb = Invoke-DellSmi -Class 0 -Selector 0 -Input1 $tok
                    Log ("readback: O1={0} O2={1} (expected $orig)" -f $rb.Output1, $rb.Output2)
                } catch { Log "READBACK ERROR: $_" }
            }
        }
    }
} finally {
    Close-EcDevice
    Log 'DONE'
    $sw.Close()
}
