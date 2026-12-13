# EcFanControl.ps1 - tray application for EC-based fan control.
# Requires: ecaccess driver loaded, elevated PowerShell (the EC device is admin-only).
#
# Tray icon: single click -> quick slider popup, double click -> full dashboard,
# right click -> context menu. Fan registers are configured in fan-config.json
# (filled in after running ec-discovery.ps1).

Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
. (Join-Path $PSScriptRoot 'EcAccess.ps1')

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

# ---------------------------------------------------------------- config ---
$configPath = Join-Path $PSScriptRoot 'fan-config.json'
$defaultConfig = [ordered]@{
    FanDutyOffset   = $null   # EC offset that holds fan duty
    FanModeOffset   = $null   # EC offset that switches manual/auto
    ModeManualValue = $null
    ModeAutoValue   = $null
    DutyMax         = 255     # duty value that means 100%
    MinPercent      = 20      # safety floor for the slider
    TempOffset      = 168     # EC CPU temperature register (0xA8, discovered on Vostro 1550)
    FanRpmLowOffset = $null   # fan tach register(s), optional
    FanRpmHighOffset = $null
}
if (Test-Path $configPath) {
    $loaded = Get-Content $configPath -Raw | ConvertFrom-Json
    $config = [pscustomobject]$defaultConfig
    foreach ($p in $loaded.PSObject.Properties) { $config.($p.Name) = $p.Value }
} else {
    $config = [pscustomobject]$defaultConfig
    $config | ConvertTo-Json | Set-Content $configPath -Encoding UTF8
}
$script:fanMapped = ($null -ne $config.FanDutyOffset)

# ---------------------------------------------------------------- state ----
$script:handle  = $null
$script:manual  = $false
$script:suppressSlider = $false
$script:lastDump = New-Object int[] 256
for ($i = 0; $i -lt 256; $i++) { $script:lastDump[$i] = -2 }

function Connect-Device {
    try {
        $script:handle = Open-EcDevice
        return $true
    } catch {
        $script:handle = $null
        return $false
    }
}

function Get-FanPercent {
    if (-not $script:fanMapped -or $null -eq $script:handle) { return $null }
    try {
        $duty = Read-EcByte -Handle $script:handle -Offset ([byte]$config.FanDutyOffset)
        return [math]::Round($duty * 100 / $config.DutyMax)
    } catch { return $null }
}

function Apply-FanPercent {
    param([int]$Percent)
    if (-not $script:fanMapped -or $null -eq $script:handle) { return }
    if ($Percent -lt $config.MinPercent) { $Percent = $config.MinPercent }
    $duty = [int][math]::Round($Percent * $config.DutyMax / 100)
    try {
        if ($null -ne $config.FanModeOffset) {
            Write-EcByte -Handle $script:handle -Offset ([byte]$config.FanModeOffset) -Value ([byte]$config.ModeManualValue)
        }
        Write-EcByte -Handle $script:handle -Offset ([byte]$config.FanDutyOffset) -Value ([byte]$duty)
        $script:manual = $true
        Set-Status "Manual: $Percent% (duty $duty)"
    } catch {
        Set-Status "Write failed: $($_.Exception.Message)"
    }
}

function Set-FanAuto {
    if (-not $script:fanMapped -or $null -eq $script:handle) { return }
    try {
        if ($null -ne $config.FanModeOffset) {
            Write-EcByte -Handle $script:handle -Offset ([byte]$config.FanModeOffset) -Value ([byte]$config.ModeAutoValue)
        }
        $script:manual = $false
        Set-Status 'Fan: automatic (EC control)'
    } catch {
        Set-Status "Auto failed: $($_.Exception.Message)"
    }
}

# ----------------------------------------------------------------- icon ----
function New-TrayIcon {
    $bmp = New-Object System.Drawing.Bitmap 32, 32
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.Clear([System.Drawing.Color]::Transparent)
    $blue = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(0, 120, 215))
    $white = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::White)
    $g.FillEllipse($blue, 1, 1, 30, 30)
    $g.FillEllipse($white, 13, 13, 6, 6)
    for ($i = 0; $i -lt 4; $i++) {
        $state = $g.Save()
        $g.TranslateTransform(16, 16)
        $g.RotateTransform($i * 90)
        $g.FillEllipse($white, 2, -2.5, 10, 5)
        $g.Restore($state)
    }
    $g.Dispose()
    $hicon = $bmp.GetHicon()
    return [System.Drawing.Icon]::FromHandle($hicon)
}

# ------------------------------------------------------------ tray icon ----
$tray = New-Object System.Windows.Forms.NotifyIcon
$tray.Icon = New-TrayIcon
$tray.Text = 'EC Fan Control'
$tray.Visible = $true

# ------------------------------------------------------------ ui helpers ---
$script:statusText = 'Starting...'
$script:statusLabels = @()

function Set-Status {
    param([string]$Text)
    $script:statusText = $Text
    foreach ($lbl in $script:statusLabels) {
        if ($lbl -and -not $lbl.IsDisposed) { $lbl.Text = $Text }
    }
}

function Update-SliderUi {
    param($Slider, $ValueLabel)
    if ($script:fanMapped) {
        $Slider.Enabled = $true
        $ValueLabel.Text = "$($Slider.Value)%"
    } else {
        $Slider.Enabled = $false
        $ValueLabel.Text = 'fan registers not mapped - run discovery'
    }
}

# ----------------------------------------------------------- popup window --
$popup = New-Object System.Windows.Forms.Form
$popup.Text = 'EC Fan Control'
$popup.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedToolWindow
$popup.ShowInTaskbar = $false
$popup.TopMost = $true
$popup.ClientSize = New-Object System.Drawing.Size(280, 140)
$popup.StartPosition = [System.Windows.Forms.FormStartPosition]::Manual

$popupSlider = New-Object System.Windows.Forms.TrackBar
$popupSlider.Location = New-Object System.Drawing.Point(10, 10)
$popupSlider.Width = 260
$popupSlider.Minimum = 0
$popupSlider.Maximum = 100
$popupSlider.TickFrequency = 10
$popupSlider.Value = 50

$popupValue = New-Object System.Windows.Forms.Label
$popupValue.Location = New-Object System.Drawing.Point(10, 50)
$popupValue.AutoSize = $true

$popupApply = New-Object System.Windows.Forms.Button
$popupApply.Text = 'Apply'
$popupApply.Location = New-Object System.Drawing.Point(10, 75)
$popupApply.Width = 70

$popupAuto = New-Object System.Windows.Forms.Button
$popupAuto.Text = 'Auto'
$popupAuto.Location = New-Object System.Drawing.Point(85, 75)
$popupAuto.Width = 70

$popupMore = New-Object System.Windows.Forms.Button
$popupMore.Text = 'More...'
$popupMore.Location = New-Object System.Drawing.Point(160, 75)
$popupMore.Width = 110

$popupStatus = New-Object System.Windows.Forms.Label
$popupStatus.Location = New-Object System.Drawing.Point(10, 110)
$popupStatus.AutoSize = $true
$popupStatus.ForeColor = [System.Drawing.Color]::DimGray
$script:statusLabels += $popupStatus

$popup.Controls.AddRange(@($popupSlider, $popupValue, $popupApply, $popupAuto, $popupMore, $popupStatus))

# debounce timer for live slider changes
$applyTimer = New-Object System.Windows.Forms.Timer
$applyTimer.Interval = 400
$applyTimer.add_Tick({
    $applyTimer.Stop()
    Apply-FanPercent -Percent $popupSlider.Value
})

$popupSlider.add_ValueChanged({
    if ($script:suppressSlider) { return }
    $popupValue.Text = "$($popupSlider.Value)%"
    if ($script:fanMapped) {
        $applyTimer.Stop()
        $applyTimer.Start()
    }
})
$popupApply.add_Click({ Apply-FanPercent -Percent $popupSlider.Value })
$popupAuto.add_Click({ Set-FanAuto })
$popupMore.add_Click({
    $popup.Hide()
    Show-Full
})
$popup.add_Deactivate({ $popup.Hide() })

# --------------------------------------------------------- full dashboard --
$full = New-Object System.Windows.Forms.Form
$full.Text = 'EC Fan Control - dashboard'
$full.ClientSize = New-Object System.Drawing.Size(640, 560)
$full.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterScreen
$full.MinimizeBox = $true

$fanGroup = New-Object System.Windows.Forms.GroupBox
$fanGroup.Text = 'Fan'
$fanGroup.Location = New-Object System.Drawing.Point(10, 10)
$fanGroup.Size = New-Object System.Drawing.Size(610, 100)

$fullSlider = New-Object System.Windows.Forms.TrackBar
$fullSlider.Location = New-Object System.Drawing.Point(10, 25)
$fullSlider.Width = 420
$fullSlider.Minimum = 0
$fullSlider.Maximum = 100
$fullSlider.TickFrequency = 10
$fullSlider.Value = 50

$fullValue = New-Object System.Windows.Forms.Label
$fullValue.Location = New-Object System.Drawing.Point(440, 25)
$fullValue.AutoSize = $true
$fullValue.Font = New-Object System.Drawing.Font 'Segoe UI', 12, ([System.Drawing.FontStyle]::Bold)

$fullApply = New-Object System.Windows.Forms.Button
$fullApply.Text = 'Apply'
$fullApply.Location = New-Object System.Drawing.Point(10, 65)
$fullApply.Width = 90

$fullAuto = New-Object System.Windows.Forms.Button
$fullAuto.Text = 'Auto (EC)'
$fullAuto.Location = New-Object System.Drawing.Point(110, 65)
$fullAuto.Width = 90

$fullDiscovery = New-Object System.Windows.Forms.Button
$fullDiscovery.Text = 'Run discovery (read-only)'
$fullDiscovery.Location = New-Object System.Drawing.Point(470, 65)
$fullDiscovery.Width = 130

$fanGroup.Controls.AddRange(@($fullSlider, $fullValue, $fullApply, $fullAuto, $fullDiscovery))

$sensorGroup = New-Object System.Windows.Forms.GroupBox
$sensorGroup.Text = 'Sensors'
$sensorGroup.Location = New-Object System.Drawing.Point(10, 120)
$sensorGroup.Size = New-Object System.Drawing.Size(610, 90)

$lblTemp = New-Object System.Windows.Forms.Label
$lblTemp.Location = New-Object System.Drawing.Point(10, 20)
$lblTemp.AutoSize = $true
$lblTemp.Font = New-Object System.Drawing.Font 'Consolas', 10

$lblEcTemp = New-Object System.Windows.Forms.Label
$lblEcTemp.Location = New-Object System.Drawing.Point(10, 40)
$lblEcTemp.AutoSize = $true
$lblEcTemp.Font = New-Object System.Drawing.Font 'Consolas', 10

$lblRpm = New-Object System.Windows.Forms.Label
$lblRpm.Location = New-Object System.Drawing.Point(10, 60)
$lblRpm.AutoSize = $true
$lblRpm.Font = New-Object System.Drawing.Font 'Consolas', 10

$lblDuty = New-Object System.Windows.Forms.Label
$lblDuty.Location = New-Object System.Drawing.Point(320, 20)
$lblDuty.AutoSize = $true
$lblDuty.Font = New-Object System.Drawing.Font 'Consolas', 10

$sensorGroup.Controls.AddRange(@($lblTemp, $lblEcTemp, $lblRpm, $lblDuty))

$ecGroup = New-Object System.Windows.Forms.GroupBox
$ecGroup.Text = 'EC RAM (256 bytes, updated every 2 s - highlighted = changed)'
$ecGroup.Location = New-Object System.Drawing.Point(10, 220)
$ecGroup.Size = New-Object System.Drawing.Size(610, 300)

$grid = New-Object System.Windows.Forms.DataGridView
$grid.Location = New-Object System.Drawing.Point(10, 20)
$grid.Size = New-Object System.Drawing.Size(590, 270)
$grid.ReadOnly = $true
$grid.AllowUserToAddRows = $false
$grid.AllowUserToDeleteRows = $false
$grid.AllowUserToResizeRows = $false
$grid.RowHeadersWidth = 50
$grid.ColumnCount = 16
$grid.RowCount = 16
$grid.ColumnHeadersHeightSizeMode = 'DisableResizing'
$grid.RowHeadersWidthSizeMode = 'DisableResizing'
$grid.ScrollBars = 'None'
$grid.Font = New-Object System.Drawing.Font 'Consolas', 8
for ($c = 0; $c -lt 16; $c++) { $grid.Columns[$c].HeaderText = '{0:X}' -f $c; $grid.Columns[$c].Width = 31; $grid.Columns[$c].SortMode = 'NotSortable' }
for ($r = 0; $r -lt 16; $r++) { $grid.Rows[$r].HeaderCell.Value = '{0:X2}' -f ($r * 16) }
$ecGroup.Controls.Add($grid)

$fullStatus = New-Object System.Windows.Forms.Label
$fullStatus.Location = New-Object System.Drawing.Point(15, 530)
$fullStatus.AutoSize = $true
$fullStatus.ForeColor = [System.Drawing.Color]::DimGray
$script:statusLabels += $fullStatus

$full.Controls.AddRange(@($fanGroup, $sensorGroup, $ecGroup, $fullStatus))

$fullSlider.add_ValueChanged({
    if ($script:suppressSlider) { return }
    $fullValue.Text = "$($fullSlider.Value)%"
})
$fullApply.add_Click({ Apply-FanPercent -Percent $fullSlider.Value })
$fullAuto.add_Click({ Set-FanAuto })
$fullDiscovery.add_Click({
    Start-Process powershell -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-NoExit', '-File', (Join-Path $PSScriptRoot 'ec-discovery.ps1') -Verb RunAs
})

# --------------------------------------------------------------- timers ----
$uiTimer = New-Object System.Windows.Forms.Timer
$uiTimer.Interval = 2000
$uiTimer.add_Tick({
    if ($null -eq $script:handle) { return }

    $temp = Get-CpuTemperatureC
    $lblTemp.Text = "CPU temp (ACPI):  $(if ($null -ne $temp) { "$temp C" } else { 'n/a' })"

    if ($null -ne $config.TempOffset) {
        try { $lblEcTemp.Text = "CPU temp (EC):     $((Read-EcByte -Handle $script:handle -Offset ([byte]$config.TempOffset))) C" }
        catch { $lblEcTemp.Text = 'CPU temp (EC):     read error' }
    } else { $lblEcTemp.Text = 'CPU temp (EC):     not mapped' }

    if ($null -ne $config.FanRpmLowOffset) {
        try {
            $lo = Read-EcByte -Handle $script:handle -Offset ([byte]$config.FanRpmLowOffset)
            $hi = if ($null -ne $config.FanRpmHighOffset) { Read-EcByte -Handle $script:handle -Offset ([byte]$config.FanRpmHighOffset) } else { 0 }
            $lblRpm.Text = "Fan:               $(($hi * 256) + $lo) rpm"
        } catch { $lblRpm.Text = 'Fan:               read error' }
    } else { $lblRpm.Text = 'Fan:               not mapped' }

    $pct = Get-FanPercent
    $lblDuty.Text = if ($null -ne $pct) { "Duty: $pct%" } else { 'Duty: n/a' }

    # safety guard: force auto if the CPU gets too hot while in manual mode
    if ($script:manual -and $null -ne $temp -and $temp -ge 85) {
        Set-FanAuto
        $tray.ShowBalloonTip(3000, 'EC Fan Control', "CPU at $temp C - fan returned to automatic.", [System.Windows.Forms.ToolTipIcon]::Warning)
    }

    # refresh the EC grid only while the dashboard is visible
    if ($full.Visible) {
        for ($i = 0; $i -lt 256; $i++) {
            try { $v = Read-EcByte -Handle $script:handle -Offset ([byte]$i) } catch { $v = -1 }
            $r = [math]::Floor($i / 16); $c = $i % 16
            $cell = $grid.Rows[$r].Cells[$c]
            $cell.Value = if ($v -ge 0) { '{0:X2}' -f $v } else { '??' }
            $changed = ($script:lastDump[$i] -ne $v)
            $cell.Style.BackColor = if ($changed -and $script:lastDump[$i] -ne -2) { [System.Drawing.Color]::LightYellow } else { [System.Drawing.Color]::White }
            $script:lastDump[$i] = $v
        }
    }
})
$uiTimer.Start()

# --------------------------------------------------------------- actions ---
function Show-Popup {
    $pos = [System.Windows.Forms.Cursor]::Position
    $x = $pos.X - $popup.Width + 30
    $y = $pos.Y - $popup.Height - 30
    $screen = [System.Windows.Forms.Screen]::FromPoint($pos).WorkingArea
    if ($x -lt $screen.Left) { $x = $screen.Left }
    if ($y -lt $screen.Top) { $y = $screen.Top }
    $popup.Location = New-Object System.Drawing.Point $x, $y

    $script:suppressSlider = $true
    $pct = Get-FanPercent
    if ($null -ne $pct) { $popupSlider.Value = [math]::Min(100, [math]::Max(0, $pct)) }
    $script:suppressSlider = $false
    Update-SliderUi -Slider $popupSlider -ValueLabel $popupValue
    $popup.Show()
    $popup.Activate()
}

function Show-Full {
    $script:suppressSlider = $true
    $pct = Get-FanPercent
    if ($null -ne $pct) { $fullSlider.Value = [math]::Min(100, [math]::Max(0, $pct)) }
    $script:suppressSlider = $false
    Update-SliderUi -Slider $fullSlider -ValueLabel $fullValue
    $full.Show()
    $full.Activate()
}

# ------------------------------------------------------------- tray menu ---
$menu = New-Object System.Windows.Forms.ContextMenuStrip
$menuOpen = $menu.Items.Add('Open dashboard')
$menuAuto = $menu.Items.Add('Fan: automatic')
$menuQuit = $menu.Items.Add('Exit')
$menuOpen.add_Click({ Show-Full })
$menuAuto.add_Click({ Set-FanAuto })
$menuQuit.add_Click({
    if ($script:manual) { Set-FanAuto }
    $uiTimer.Stop()
    $tray.Visible = $false
    $tray.Dispose()
    if ($null -ne $script:handle) { Close-EcDevice }
    [System.Windows.Forms.Application]::Exit()
})
$tray.ContextMenuStrip = $menu

$tray.add_MouseClick({
    param($sender, $e)
    if ($e.Button -eq [System.Windows.Forms.MouseButtons]::Left) { Show-Popup }
})
$tray.add_DoubleClick({
    $popup.Hide()
    Show-Full
})

# ------------------------------------------------------------------ start --
if (Connect-Device) {
    Set-Status 'Driver connected.'
} else {
    Set-Status 'Driver NOT connected - \\.\EcAccess unavailable.'
    $tray.ShowBalloonTip(4000, 'EC Fan Control', 'Cannot open \\.\EcAccess. Start the ecaccess driver and run elevated.', [System.Windows.Forms.ToolTipIcon]::Error)
}

$appContext = New-Object System.Windows.Forms.ApplicationContext
[System.Windows.Forms.Application]::Run($appContext)
