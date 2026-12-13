# install-driver.ps1 - test-signs ecaccess.sys, enables test signing and registers the service.
# Run elevated. A reboot is required before the driver can load.
$ErrorActionPreference = 'Stop'

$driverDir = $PSScriptRoot
$sys = Join-Path $driverDir 'ecaccess.sys'
if (-not (Test-Path $sys)) { throw 'ecaccess.sys not found - run build.ps1 first.' }

$signtool = Get-ChildItem 'C:\Program Files (x86)\Windows Kits\10\bin' -Recurse -Filter signtool.exe -ErrorAction SilentlyContinue |
    Where-Object { $_.FullName -match '\\x64\\' } | Select-Object -First 1 -ExpandProperty FullName
if (-not $signtool) { throw 'signtool.exe not found in Windows Kits.' }

$subject = 'CN=ECAccess Test Driver'
$cert = Get-ChildItem Cert:\LocalMachine\My | Where-Object Subject -eq $subject | Select-Object -First 1
if (-not $cert) {
    $cert = New-SelfSignedCertificate -Type CodeSigningCert -Subject $subject -CertStoreLocation Cert:\LocalMachine\My `
        -KeyUsage DigitalSignature -TextExtension @('2.5.29.37={text}1.3.6.1.5.5.7.3.3')
}
$cer = Join-Path $driverDir 'ecaccess-test.cer'
Export-Certificate -Cert $cert -FilePath $cer -Force | Out-Null
foreach ($store in 'Root', 'TrustedPublisher') {
    Import-Certificate -FilePath $cer -CertStoreLocation "Cert:\LocalMachine\$store" | Out-Null
}

& $signtool sign /sm /fd SHA256 /s My /n 'ECAccess Test Driver' $sys
if ($LASTEXITCODE -ne 0) { throw 'signtool failed' }

Copy-Item $sys 'C:\Windows\System32\drivers\ecaccess.sys' -Force

& bcdedit /set testsigning on
if ($LASTEXITCODE -ne 0) { throw 'bcdedit failed - is Secure Boot enabled?' }

& sc.exe qc ecaccess 2>$null | Out-Null
if ($LASTEXITCODE -eq 0) {
    & sc.exe config ecaccess binPath= 'C:\Windows\System32\drivers\ecaccess.sys' start= demand | Out-Null
} else {
    & sc.exe create ecaccess type= kernel start= demand binPath= 'C:\Windows\System32\drivers\ecaccess.sys' | Out-Null
}

Write-Host 'Driver signed and installed.'
Write-Host 'REBOOT required for test signing, then run:  sc start ecaccess'
