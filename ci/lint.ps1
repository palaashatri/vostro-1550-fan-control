# lint.ps1 - parses every PowerShell script in the repo. Exit code 1 on syntax errors.
$ErrorActionPreference = 'Stop'

$failed = $false
$files = Get-ChildItem -Path (Split-Path $PSScriptRoot -Parent) -Recurse -Filter *.ps1 |
    Where-Object { $_.FullName -notmatch '\\dist\\' }

foreach ($file in $files) {
    $errors = $null
    [System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$null, [ref]$errors) | Out-Null
    if ($errors) {
        $failed = $true
        foreach ($e in $errors) {
            Write-Host ("ERROR {0}:{1}: {2}" -f $file.Name, $e.Extent.StartLineNumber, $e.Message) -ForegroundColor Red
        }
    } else {
        Write-Host "OK: $($file.Name)"
    }
}

if ($failed) { exit 1 }
Write-Host 'All PowerShell scripts parse.' -ForegroundColor Green
