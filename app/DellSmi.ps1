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

# The BDat/BFn embedded-instance shuffle is done in C# (same as
# DellFanManagement): PowerShell's ManagementObject adapter mangles the
# byte[] / embedded instance, and CIM cmdlets don't surface the out instance.
# Buffer must be 4096 bytes on this BIOS (WQAA reports 0x1000); a 32768-byte
# buffer is rejected with WBEM_E_INVALID_PARAMETER.
if (-not ('EcFanDellWmi' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Management;
public static class EcFanDellWmi {
    public static byte[] Execute(byte[] buffer) {
        var scope = new ManagementScope(@"\\.\root\wmi");
        scope.Connect();
        var datClass = new ManagementClass(scope, new ManagementPath("BDat"), null);
        var instance = datClass.CreateInstance();
        instance["Bytes"] = buffer;
        var fnClass = new ManagementClass(scope, new ManagementPath("BFn"), null);
        var p = fnClass.GetMethodParameters("DoBFn");
        p["Data"] = instance;
        var searcher = new ManagementObjectSearcher(scope, new ObjectQuery("SELECT * FROM BFn"));
        searcher.Options.EnsureLocatable = true;
        foreach (ManagementObject obj in searcher.Get()) {
            if (obj["InstanceName"].ToString().ToUpper().Contains("PNP0C14")) {
                var res = obj.InvokeMethod("DoBFn", p, null);
                var data = (ManagementBaseObject)res["Data"];
                return (byte[])data["Bytes"];
            }
        }
        return null;
    }
}
'@ -ReferencedAssemblies System.Management
}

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

    $buffer = New-Object byte[] 4096
    $head = [BitConverter]::GetBytes([uint16]$Class) + [BitConverter]::GetBytes([uint16]$Selector) +
            [BitConverter]::GetBytes([uint32]$Input1) + [BitConverter]::GetBytes([uint32]$Input2) +
            [BitConverter]::GetBytes([uint32]$Input3) + [BitConverter]::GetBytes([uint32]$Input4) +
            (New-Object byte[] 16)
    [Array]::Copy($head, $buffer, $head.Length)

    $out = [EcFanDellWmi]::Execute($buffer)
    if ($null -eq $out) { return $null }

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

function Get-DellToken {
    param([Parameter(Mandatory)][uint32]$Token, [uint16]$Selector = 0)
    $r = Invoke-DellSmi -Class 0 -Selector $Selector -Input1 $Token
    if ($null -ne $r -and $r.Output1 -eq 0) {
        $script:DellTokenCache[$Token] = $r.Output3
        return $r
    }
    return $null
}

function Assert-SafeTokenWrite {
    # SAFETY (proven by static RE of OememSmiCore, BIOS A06): the write
    # handlers index the 32-byte token bank table by raw Input1 with NO
    # bounds check (class1 sel0/sel1/sel2). Passing a libsmbios token ID
    # such as 0x02FD reads entry #765 out of bounds in SMM and hard-froze
    # this machine. Only selector 0, Input1 in 0..15 (bank indices) or
    # 0x8000..0x8003 (specials) are in-bounds writes on this BIOS family.
    param([Parameter(Mandatory)][uint32]$Token, [uint16]$Selector = 0)
    if ($Selector -ne 0) {
        throw "Refusing token write with selector $Selector (only selector 0 is bounds-checked on this BIOS)."
    }
    if (($Token -gt 15) -and ($Token -lt 0x8000)) {
        throw "Refusing token write Input1=0x$($Token.ToString('X')): out of bounds for the 16-entry bank table (would read OOB in SMM). Use a bank index 0..15 or special 0x8000..0x8003."
    }
    if ($Token -gt 0x8003) {
        throw "Refusing token write Input1=0x$($Token.ToString('X')): above special-token range 0x8000..0x8003 (generic handler semantics unverified)."
    }
}

function Set-DellToken {
    param([Parameter(Mandatory)][uint32]$Token, [Nullable[uint32]]$Value = $null, [uint16]$Selector = 0)
    Assert-SafeTokenWrite -Token $Token -Selector $Selector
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
    # NOTE: libsmbios fan token IDs (0x02FD/0x0332-0x0335/0x0405) are NOT
    # supported by the Vostro 1550 BIOS A06 token service (proven by RE +
    # live reads returning -1). Assert-SafeTokenWrite will refuse them.
    # Kept for BIOSes that do implement libsmbios fan tokens.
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
