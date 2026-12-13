# uninstall.ps1 - removes EC Fan Control (driver service, app, autostart, test cert).
# Run from an elevated PowerShell.
param(
    [string]$InstallDir = 'C:\Program Files\ECFanControl',
    [switch]$KeepTestSigning
)

$ErrorActionPreference = 'Continue'

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) { throw 'Run this uninstaller from an elevated PowerShell.' }

Write-Host 'Stopping and removing driver service...'
Stop-Service ecaccess -Force -ErrorAction SilentlyContinue
& sc.exe delete ecaccess | Out-Null

Write-Host 'Removing autostart task and app files...'
Unregister-ScheduledTask -TaskName 'EC Fan Control' -Confirm:$false -ErrorAction SilentlyContinue
Remove-Item $InstallDir -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item 'C:\Windows\System32\drivers\ecaccess.sys' -Force -ErrorAction SilentlyContinue
Remove-Item (Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs\EC Fan Control.lnk') -Force -ErrorAction SilentlyContinue

Write-Host 'Removing test certificate...'
Get-ChildItem Cert:\LocalMachine\My, Cert:\LocalMachine\Root, Cert:\LocalMachine\TrustedPublisher -ErrorAction SilentlyContinue |
    Where-Object Subject -eq 'CN=ECAccess Test Driver' |
    Remove-Item -Force -ErrorAction SilentlyContinue

if (-not $KeepTestSigning) {
    Write-Host 'Disabling test signing...'
    & bcdedit /set testsigning off | Out-Null
}

Write-Host 'Uninstalled. Reboot to remove the test-signing watermark.' -ForegroundColor Green
