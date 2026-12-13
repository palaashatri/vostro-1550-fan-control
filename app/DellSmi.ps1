# DellSmi.ps1 - Dell SMBIOS token interface via WMI (BDat/BFn -> DoBFn).
# This is the official Dell BIOS token protocol (libsmbios / dell-smbios WMI),
# routed by ACPI _WDG (GUIDs 8D9DDCBC-... = BDat, A80593CE-... = BFn) through
# AMW0.WMBA -> PHWM ("QSET") -> SMI 0x0D. Requires an elevated PowerShell.
#
# Protocol: 36-byte SmiObject { Class u16, Selector u16, Input1..4 u32, Output1..4 u32 }.
#   Class 0 = TokenRead, Class 1 = TokenWrite, Selector 0 = Standard (AC) / 2 = AC.
#   TokenRead:  Input1 = token.  Output1 = status (0 = ok), Output2 = current value, Output3 = value to set.
#   TokenWrite: Input1 = token, Input2 = value. Output1 = status (0 = ok).

Add-Type -AssemblyName System.Management

$script:DellTokenCache = @{}   # token -> set-value (Output3 from TokenRead)

function Invoke-DellSmi {
    param(
        [Parameter(Mandatory)][uint16]$Class,
        [uint16]$Selector = 0,
        [Parameter(Mandatory)][uint32]$Input1,
        [uint32]$Input2 = 0,
        [uint32]$Input3 = 0,
        [uint32]$Input4 = 0
    )

    $buffer = New-Object byte[] 32768
    $head = [BitConverter]::GetBytes([uint16]$Class) + [BitConverter]::GetBytes([uint16]$Selector) +
            [BitConverter]::GetBytes([uint32]$Input1) + [BitConverter]::GetBytes([uint32]$Input2) +
            [BitConverter]::GetBytes([uint32]$Input3) + [BitConverter]::GetBytes([uint32]$Input4) +
            (New-Object byte[] 16)
    [Array]::Copy($head, $buffer, $head.Length)

    $scope = New-Object System.Management.ManagementScope('\\.\root\wmi')
    $scope.Connect()

    $datClass = New-Object System.Management.ManagementClass($scope, (New-Object System.Management.ManagementPath('BDat')), $null)
    $instance = $datClass.CreateInstance()
    $instance['Bytes'] = $buffer

    $fnClass = New-Object System.Management.ManagementClass($scope, (New-Object System.Management.ManagementPath('BFn')), $null)
    $params = $fnClass.GetMethodParameters('DoBFn')
    $params['Data'] = $instance

    $searcher = New-Object System.Management.ManagementObjectSearcher($scope, (New-Object System.Management.ManagementObjectQuery('SELECT * FROM BFn')))
    foreach ($obj in $searcher.Get()) {
        if ($obj['InstanceName'].ToUpper() -like '*PNP0C14*') {
            $result = $obj.InvokeMethod('DoBFn', $params, $null)
            $out = $result['Data']['Bytes']
            return [pscustomobject]@{
                Class    = [BitConverter]::ToUInt16($out, 0)
                Selector = [BitConverter]::ToUInt16($out, 2)
                Input1   = [BitConverter]::ToUInt32($out, 4)
                Input2   = [BitConverter]::ToUInt32($out, 8)
                Input3   = [BitConverter]::ToUInt32($out, 12)
                Input4   = [BitConverter]::ToUInt32($out, 16)
                Output1  = [BitConverter]::ToUInt32($out, 20)
                Output2  = [BitConverter]::ToUInt32($out, 24)
                Output3  = [BitConverter]::ToUInt32($out, 28)
                Output4  = [BitConverter]::ToUInt32($out, 32)
            }
        }
    }
    return $null
}

function Get-DellToken {
    param([Parameter(Mandatory)][uint32]$Token, [uint16]$Selector = 0)
    $r = Invoke-DellSmi -Class 0 -Selector $Selector -Input1 $Token
    if ($null -ne $r -and $r.Output1 -eq 0) {
        $script:DellTokenCache[$Token] = $r.Output3
        return $r
    }
    return $null
}

function Set-DellToken {
    param([Parameter(Mandatory)][uint32]$Token, [Nullable[uint32]]$Value = $null, [uint16]$Selector = 0)
    if ($null -eq $Value) {
        if (-not $script:DellTokenCache.ContainsKey($Token)) {
            if ($null -eq (Get-DellToken -Token $Token -Selector $Selector)) { return $false }
        }
        $Value = [uint32]$script:DellTokenCache[$Token]
    }
    $r = Invoke-DellSmi -Class 1 -Selector $Selector -Input1 $Token -Input2 $Value
    return ($null -ne $r -and $r.Output1 -eq 0)
}

# ------------------------------------------------------------- fan tokens --
# Token IDs from libsmbios token_list / DellFanManagement (empirically tested
# there; token names do NOT match observed speeds on all models).
$script:FanTokenOverrideEnable  = 0x02FD   # disable automatic fan control
$script:FanTokenOverrideDisable = 0x02FE   # re-enable automatic fan control
$script:FanTokenAuto            = 0x0332
$script:FanTokenHighNamed       = 0x0333   # DellFanManagement "Medium" speed
$script:FanTokenMediumNamed     = 0x0334   # DellFanManagement "Low" speed
$script:FanTokenLowNamed        = 0x0335   # DellFanManagement "High" speed
$script:FanTokenMediumHigh      = 0x0405   # DellFanManagement "Off" speed
$script:FanTokenMediumLow       = 0x0406   # unverified on this machine
$script:FanToken1Rpm            = 0xF600

# Slider percent -> token. Snaps to the nearest level. Levels marked
# "verified" come from DellFanManagement's tested mapping; verify the rest
# on this machine by watching EC tach 0x94/0x95 after each set.
$script:FanPercentToToken = [ordered]@{
    0   = 0x0405   # off            (verified mapping in DellFanManagement)
    33  = 0x0334   # low            (verified mapping)
    66  = 0x0333   # medium         (verified mapping)
    100 = 0x0335   # high / max     (verified mapping)
}

function Test-DellSmiAvailable {
    try {
        $r = Get-DellToken -Token $script:FanTokenOverrideEnable
        return ($null -ne $r)
    } catch { return $false }
}

function Set-DellFanPercent {
    param([Parameter(Mandatory)][int]$Percent)
    $nearest = $script:FanPercentToToken.Keys | Sort-Object { [math]::Abs($_ - $Percent) } | Select-Object -First 1
    $token = $script:FanPercentToToken[$nearest]
    if (-not (Set-DellToken -Token $script:FanTokenOverrideEnable)) { return $false }
    return (Set-DellToken -Token $token)
}

function Set-DellFanAuto {
    $okAuto = Set-DellToken -Token $script:FanTokenAuto
    $okDis  = Set-DellToken -Token $script:FanTokenOverrideDisable
    return ($okAuto -and $okDis)
}

function Get-DellFanRpm {
    $r = Get-DellToken -Token $script:FanToken1Rpm
    if ($null -ne $r) { return [int]$r.Output2 }
    return $null
}
