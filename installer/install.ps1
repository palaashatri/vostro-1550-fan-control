# install.ps1 - installs EC Fan Control (driver + tray app + optional autostart).
# Run from an elevated PowerShell.
#
#   powershell -ExecutionPolicy Bypass -File installer\install.ps1 [-NoAutostart] [-NoLaunch] [-InstallDir <path>]
param(
    [string]$InstallDir = 'C:\Program Files\ECFanControl',
    [switch]$NoAutostart,
    [switch]$NoLaunch
)

$ErrorActionPreference = 'Stop'

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) { throw 'Run this installer from an elevated PowerShell.' }

$repoRoot = Split-Path $PSScriptRoot -Parent
$appSource = Join-Path $repoRoot 'app'
$driverSource = Join-Path $repoRoot 'driver'
$sysPath = Join-Path $driverSource 'ecaccess.sys'
$serviceName = 'ecaccess'
$driverTarget = 'C:\Windows\System32\drivers\ecaccess.sys'

# ------------------------------------------------------------- 1. driver ---
if (-not (Test-Path $sysPath)) {
    Write-Host 'ecaccess.sys not found - trying to build it from source (needs WDK + MSVC)...'
    & (Join-Path $driverSource 'build.ps1')
    if (-not (Test-Path $sysPath)) {
        throw 'Could not build ecaccess.sys. Install the WDK/MSVC toolchain or use a release package that includes the driver.'
    }
}

# import the shipped test certificate first (release packages include it)
$cer = Join-Path $driverSource 'ecaccess-test.cer'
if (Test-Path $cer) {
    foreach ($store in 'Root', 'TrustedPublisher') {
        Import-Certificate -FilePath $cer -CertStoreLocation "Cert:\LocalMachine\$store" -ErrorAction SilentlyContinue | Out-Null
    }
}

# ----------------------------------------------------------- 2. sign it ----
$sig = Get-AuthenticodeSignature $sysPath
if ($sig.Status -ne 'Valid') {
    Write-Host 'Driver is not signed - creating a test certificate and signing it...'
    $subject = 'CN=ECAccess Test Driver'
    $cert = Get-ChildItem Cert:\LocalMachine\My | Where-Object Subject -eq $subject | Select-Object -First 1
    if (-not $cert) {
        $cert = New-SelfSignedCertificate -Type CodeSigningCert -Subject $subject -CertStoreLocation Cert:\LocalMachine\My `
            -KeyUsage DigitalSignature -TextExtension @('2.5.29.37={text}1.3.6.1.5.5.7.3.3')
    }
    $cer = Join-Path $env:TEMP 'ecaccess-test.cer'
    Export-Certificate -Cert $cert -FilePath $cer -Force | Out-Null
    foreach ($store in 'Root', 'TrustedPublisher') {
        Import-Certificate -FilePath $cer -CertStoreLocation "Cert:\LocalMachine\$store" | Out-Null
    }
    Set-AuthenticodeSignature -FilePath $sysPath -Certificate $cert -HashAlgorithm SHA256 | Out-Null
    Remove-Item $cer -Force -ErrorAction SilentlyContinue
}

# ------------------------------------------------------- 3. install driver --
Copy-Item $sysPath $driverTarget -Force

& bcdedit /set testsigning on | Out-Null
if ($LASTEXITCODE -ne 0) {
    Write-Warning 'Could not enable test signing (Secure Boot on?). The driver will not load until it is enabled.'
}

& sc.exe qc $serviceName 2>$null | Out-Null
if ($LASTEXITCODE -eq 0) {
    & sc.exe config $serviceName binPath= $driverTarget start= auto | Out-Null
} else {
    & sc.exe create $serviceName type= kernel start= auto binPath= $driverTarget | Out-Null
}
& sc.exe start $serviceName 2>$null | Out-Null

$driverRunning = (Get-Service $serviceName -ErrorAction SilentlyContinue).Status -eq 'Running'
if (-not $driverRunning) {
    Write-Warning 'Driver is not running yet - REBOOT is required for test signing, then it starts automatically.'
}

# ---------------------------------------------------------- 4. install app --
New-Item -ItemType Directory -Path $InstallDir -Force | Out-Null
Copy-Item (Join-Path $appSource '*') $InstallDir -Recurse -Force

$shell = New-Object -ComObject WScript.Shell
$startMenu = Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs'
$lnk = $shell.CreateShortcut((Join-Path $startMenu 'EC Fan Control.lnk'))
$lnk.TargetPath = Join-Path $InstallDir 'start-tray.cmd'
$lnk.WorkingDirectory = $InstallDir
$lnk.Description = 'EC Fan Control tray app'
$lnk.Save()

# ------------------------------------------------------------ 5. autostart -
if (-not $NoAutostart) {
    $action = New-ScheduledTaskAction -Execute 'powershell.exe' `
        -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$InstallDir\EcFanControl.ps1`""
    $trigger = New-ScheduledTaskTrigger -AtLogOn -User "$env:USERDOMAIN\$env:USERNAME"
    $principal = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" -LogonType Interactive -RunLevel Highest
    Register-ScheduledTask -TaskName 'EC Fan Control' -Action $action -Trigger $trigger -Principal $principal -Force | Out-Null
    Write-Host 'Autostart scheduled task registered (runs elevated at logon, no UAC prompt).'
}

Write-Host ''
Write-Host 'Installation complete.' -ForegroundColor Green
if (-not $driverRunning) {
    Write-Host 'Reboot now to activate test signing, then the driver starts automatically.' -ForegroundColor Yellow
} elseif (-not $NoLaunch) {
    Start-Process (Join-Path $InstallDir 'start-tray.cmd')
}
