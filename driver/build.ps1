# Builds ecaccess.sys with the installed WDK + MSVC Build Tools (no Visual Studio project needed).
$ErrorActionPreference = 'Stop'

$wdkRoot = 'C:\Program Files (x86)\Windows Kits\10'
$vsRoot = 'C:\Program Files (x86)\Microsoft Visual Studio\2022\BuildTools'

if (-not (Test-Path "$wdkRoot\Include")) { throw "Windows Kits not found at $wdkRoot" }

$sdkVer = (Get-ChildItem "$wdkRoot\Include" -Directory | Where-Object { $_.Name -match '^\d+\.\d+\.\d+\.\d+$' } | Sort-Object { [version]$_.Name } -Descending | Select-Object -First 1).Name
$kmInc = "$wdkRoot\Include\$sdkVer\km"
$sharedInc = "$wdkRoot\Include\$sdkVer\shared"
$ucrtInc = "$wdkRoot\Include\$sdkVer\ucrt"
$kmLib = "$wdkRoot\Lib\$sdkVer\km\x64"
$ucrtLib = "$wdkRoot\Lib\$sdkVer\ucrt\x64"

if (-not (Test-Path $kmInc)) { throw "WDK kernel headers not found ($kmInc). Is the WDK installed?" }

$msvcRoot = (Get-ChildItem "$vsRoot\VC\Tools\MSVC" -Directory | Sort-Object Name -Descending | Select-Object -First 1).FullName
$cl = "$msvcRoot\bin\Hostx64\x64\cl.exe"
$link = "$msvcRoot\bin\Hostx64\x64\link.exe"
$msvcInc = "$msvcRoot\include"
$msvcLib = "$msvcRoot\lib\x64"

$src = Join-Path $PSScriptRoot 'ecaccess.c'
$obj = Join-Path $PSScriptRoot 'ecaccess.obj'
$asmObj = Join-Path $PSScriptRoot 'smmcall.obj'
$sys = Join-Path $PSScriptRoot 'ecaccess.sys'
$ml64 = "$msvcRoot\bin\Hostx64\x64\ml64.exe"

Write-Host "SDK/WDK version: $sdkVer"
Write-Host "MSVC: $msvcRoot"

& $cl /nologo /c /kernel /GS- /D_AMD64_ /DAMD64 /D_WIN64 "/I$kmInc" "/I$sharedInc" "/I$msvcInc" "/I$ucrtInc" $src "/Fo$obj"
if ($LASTEXITCODE -ne 0) { throw 'compile failed' }

& $ml64 /nologo /c /Fo$asmObj (Join-Path $PSScriptRoot 'smmcall.asm')
if ($LASTEXITCODE -ne 0) { throw 'ml64 assemble failed' }

& $link /nologo /DRIVER /SUBSYSTEM:NATIVE /ENTRY:DriverEntry "/OUT:$sys" "/LIBPATH:$kmLib" "/LIBPATH:$ucrtLib" "/LIBPATH:$msvcLib" $obj $asmObj ntoskrnl.lib hal.lib wdm.lib BufferOverflowK.lib
if ($LASTEXITCODE -ne 0) { throw 'link failed' }

Write-Host "Built $sys"
