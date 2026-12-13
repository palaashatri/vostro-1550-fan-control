$d = 'C:\Users\dellwithit\Documents\Default Project\ec-fan-control\app\discovery'
$cold1 = Get-Content (Join-Path $d 'ec-coldhunt-cold1.json') -Raw | ConvertFrom-Json
$hot = Get-Content (Join-Path $d 'ec-coldhunt-hot.json') -Raw | ConvertFrom-Json
$cold2 = Get-Content (Join-Path $d 'ec-coldhunt-cold2.json') -Raw | ConvertFrom-Json

'Offset  cold1  hot  cold2   (only where cold1==cold2-ish pattern or big delta)'
for ($i = 0; $i -lt 256; $i++) {
    $a, $b, $c = $cold1[$i], $hot[$i], $cold2[$i]
    if ($a -lt 0 -or $b -lt 0 -or $c -lt 0) { continue }
    $range = ($a, $b, $c | Measure-Object -Maximum).Maximum - ($a, $b, $c | Measure-Object -Minimum).Minimum
    if ($range -ge 8) {
        '0x{0:X2}   {1,5} {2,4} {3,5}' -f $i, $a, $b, $c
    }
}
''
'key regs across dumps:'
foreach ($i in 0x7E, 0x8B, 0xC3, 0xCC, 0xE5, 0xA0, 0xAE) {
    '0x{0:X2}: cold1={1} hot={2} cold2={3}' -f $i, $cold1[$i], $hot[$i], $cold2[$i]
}
