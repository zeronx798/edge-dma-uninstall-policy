# Enable-Edge-Uninstall-DMA.ps1
#
# Purpose:
#   Enable the Windows regional policy item that allows Microsoft Edge to be
#   uninstalled through the official Windows Settings / Apps UI.
#
# Important:
#   This script edits:
#     C:\Windows\System32\IntegratedServicesRegionPolicySet.json
#
#   It uses PowerShell JSON parsing only:
#     ConvertFrom-Json
#     ConvertTo-Json
#
#   It does not use line-based text replacement, regex patching, or blind
#   string replacement for the policy file.
#
#   It does not remove Edge files.
#   It does not remove WebView2.
#   It does not disable Microsoft Edge Update.
#
# Region handling:
#   If --region is not provided, the script tries to detect the system region.
#
#   You can also pass one or more regions manually:
#     --region CN
#     --region CN,JP,US
#     --region CN JP US
#
# Usage:
#   Apply using the detected system region:
#     powershell -ExecutionPolicy Bypass -File .\Enable-Edge-Uninstall-DMA.ps1
#
#   Apply using one region:
#     powershell -ExecutionPolicy Bypass -File .\Enable-Edge-Uninstall-DMA.ps1 --region CN
#
#   Apply using multiple regions, comma-separated:
#     powershell -ExecutionPolicy Bypass -File .\Enable-Edge-Uninstall-DMA.ps1 --region CN,JP,US
#
#   Apply using multiple regions, space-separated:
#     powershell -ExecutionPolicy Bypass -File .\Enable-Edge-Uninstall-DMA.ps1 --region CN JP US
#
#   Apply with extra uninstall registry flag:
#     powershell -ExecutionPolicy Bypass -File .\Enable-Edge-Uninstall-DMA.ps1 --set-no-remove
#
#   Apply and block Edge Stable reinstall:
#     powershell -ExecutionPolicy Bypass -File .\Enable-Edge-Uninstall-DMA.ps1 --block-edge-stable
#
#   Restore from backup:
#     powershell -ExecutionPolicy Bypass -File .\Enable-Edge-Uninstall-DMA.ps1 --restore
#
# Notes:
#   After applying the patch:
#     1. Reboot Windows.
#     2. Open Settings.
#     3. Go to Apps -> Installed apps.
#     4. Find Microsoft Edge.
#     5. Use Uninstall from the app menu.
#
#   If the uninstall button is still disabled, run again with:
#     --set-no-remove
#
#   If you want to reduce the chance of Edge Stable being reinstalled, use:
#     --block-edge-stable
#
#   Do not disable EdgeUpdate if you want WebView2 Runtime to keep updating.

param(
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]] $Argv
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = "Stop"

$PolicyPath = Join-Path $env:windir "System32\IntegratedServicesRegionPolicySet.json"
$StateDir = Join-Path $env:ProgramData "EdgeUninstallDmaPatch"
$BackupPath = Join-Path $StateDir "IntegratedServicesRegionPolicySet.json.original"
$StatePath = Join-Path $StateDir "state.json"

$TargetComment = "Edge is uninstallable."
$AdminSid = "*S-1-5-32-544"
$TrustedInstallerSid = "*S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464"

$EdgeUninstallRegPath = "Registry::HKEY_LOCAL_MACHINE\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\Microsoft Edge"
$EdgeUpdatePolicyRegPath = "Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\EdgeUpdate"
$NoRemoveName = "NoRemove"
$EdgeStableInstallPolicyName = "Install{56EB18F8-B008-4CBD-B6D2-8C97FE7E9062}"

function Show-Usage {
    Write-Host ""
    Write-Host "Usage:"
    Write-Host "  Apply using detected system region:"
    Write-Host "    powershell -ExecutionPolicy Bypass -File .\Enable-Edge-Uninstall-DMA.ps1"
    Write-Host ""
    Write-Host "  Apply with one region:"
    Write-Host "    powershell -ExecutionPolicy Bypass -File .\Enable-Edge-Uninstall-DMA.ps1 --region CN"
    Write-Host ""
    Write-Host "  Apply with multiple regions, comma-separated:"
    Write-Host "    powershell -ExecutionPolicy Bypass -File .\Enable-Edge-Uninstall-DMA.ps1 --region CN,JP,US"
    Write-Host ""
    Write-Host "  Apply with multiple regions, space-separated:"
    Write-Host "    powershell -ExecutionPolicy Bypass -File .\Enable-Edge-Uninstall-DMA.ps1 --region CN JP US"
    Write-Host ""
    Write-Host "  Apply with extra uninstall registry flag:"
    Write-Host "    powershell -ExecutionPolicy Bypass -File .\Enable-Edge-Uninstall-DMA.ps1 --set-no-remove"
    Write-Host ""
    Write-Host "  Apply and block Edge Stable reinstall:"
    Write-Host "    powershell -ExecutionPolicy Bypass -File .\Enable-Edge-Uninstall-DMA.ps1 --block-edge-stable"
    Write-Host ""
    Write-Host "  Restore:"
    Write-Host "    powershell -ExecutionPolicy Bypass -File .\Enable-Edge-Uninstall-DMA.ps1 --restore"
    Write-Host ""
}

function Test-IsAdministrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Assert-Administrator {
    if (-not (Test-IsAdministrator)) {
        throw "This script must be run as Administrator."
    }
}

function Write-Utf8NoBomFile {
    param(
        [Parameter(Mandatory = $true)]
        [string] $Path,

        [Parameter(Mandatory = $true)]
        [string] $Text
    )

    $encoding = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($Path, $Text, $encoding)
}

function Read-Utf8TextFile {
    param(
        [Parameter(Mandatory = $true)]
        [string] $Path
    )

    $encoding = New-Object System.Text.UTF8Encoding($false, $true)
    return [System.IO.File]::ReadAllText($Path, $encoding)
}

function Invoke-External {
    param(
        [Parameter(Mandatory = $true)]
        [string] $FilePath,

        [Parameter(Mandatory = $true)]
        [string[]] $Arguments
    )

    $p = Start-Process -FilePath $FilePath -ArgumentList $Arguments -Wait -PassThru -WindowStyle Hidden
    if ($p.ExitCode -ne 0) {
        throw "Command failed with exit code $($p.ExitCode): $FilePath $($Arguments -join ' ')"
    }
}

function Ensure-StateDir {
    if (-not (Test-Path -LiteralPath $StateDir)) {
        New-Item -ItemType Directory -Path $StateDir | Out-Null
    }
}

function Grant-PolicyFileAccess {
    if (-not (Test-Path -LiteralPath $PolicyPath)) {
        throw "Policy file not found: $PolicyPath"
    }

    Invoke-External -FilePath "takeown.exe" -Arguments @("/f", $PolicyPath)
    Invoke-External -FilePath "icacls.exe" -Arguments @($PolicyPath, "/grant", "$AdminSid`:F")
}

function Restore-PolicyFileOwner {
    if (Test-Path -LiteralPath $PolicyPath) {
        try {
            Invoke-External -FilePath "icacls.exe" -Arguments @($PolicyPath, "/setowner", $TrustedInstallerSid)
        }
        catch {
            Write-Warning "Could not restore TrustedInstaller as owner. You may restore it manually later."
            Write-Warning $_.Exception.Message
        }
    }
}

function Get-Property {
    param(
        [Parameter(Mandatory = $true)]
        [object] $Object,

        [Parameter(Mandatory = $true)]
        [string] $Name
    )

    if ($null -eq $Object) {
        return $null
    }

    return $Object.PSObject.Properties[$Name]
}

function Ensure-NoteProperty {
    param(
        [Parameter(Mandatory = $true)]
        [object] $Object,

        [Parameter(Mandatory = $true)]
        [string] $Name,

        [Parameter(Mandatory = $true)]
        [object] $Value
    )

    $prop = Get-Property -Object $Object -Name $Name
    if ($null -eq $prop) {
        $Object | Add-Member -MemberType NoteProperty -Name $Name -Value $Value
    }
    else {
        $prop.Value = $Value
    }
}

function Find-PolicyByComment {
    param(
        [Parameter(Mandatory = $false)]
        [object] $Node,

        [Parameter(Mandatory = $true)]
        [string] $Comment
    )

    if ($null -eq $Node) {
        return $null
    }

    if ($Node -is [System.Management.Automation.PSCustomObject]) {
        $commentProp = Get-Property -Object $Node -Name '$comment'
        if ($null -ne $commentProp) {
            if ([string]$commentProp.Value -eq $Comment) {
                return $Node
            }
        }

        foreach ($prop in $Node.PSObject.Properties) {
            $found = Find-PolicyByComment -Node $prop.Value -Comment $Comment
            if ($null -ne $found) {
                return $found
            }
        }

        return $null
    }

    if (($Node -is [System.Collections.IEnumerable]) -and -not ($Node -is [string])) {
        foreach ($item in $Node) {
            $found = Find-PolicyByComment -Node $item -Comment $Comment
            if ($null -ne $found) {
                return $found
            }
        }
    }

    return $null
}

function Normalize-RegionList {
    param(
        [Parameter(Mandatory = $false)]
        [string[]] $RawItems
    )

    $regions = New-Object System.Collections.Generic.List[string]

    foreach ($raw in @($RawItems)) {
        if ([string]::IsNullOrWhiteSpace($raw)) {
            continue
        }

        $parts = $raw -split ','
        foreach ($part in $parts) {
            $r = $part.Trim().ToUpperInvariant()
            if ($r.Length -eq 0) {
                continue
            }

            if ($r -notmatch '^[A-Z]{2}$') {
                throw "Invalid region code: $r"
            }

            $exists = $false
            foreach ($existing in $regions) {
                if ($existing -ieq $r) {
                    $exists = $true
                    break
                }
            }

            if (-not $exists) {
                [void]$regions.Add($r)
            }
        }
    }

    if ($regions.Count -eq 0) {
        throw "No valid region code was provided."
    }

    return [string[]]$regions.ToArray()
}

function Add-UniqueStrings {
    param(
        [Parameter(Mandatory = $false)]
        [object] $InputValue,

        [Parameter(Mandatory = $true)]
        [string[]] $Values
    )

    $items = New-Object System.Collections.Generic.List[string]

    if ($null -ne $InputValue) {
        foreach ($item in @($InputValue)) {
            if ($null -ne $item) {
                $s = ([string]$item).Trim().ToUpperInvariant()
                if ($s.Length -gt 0) {
                    [void]$items.Add($s)
                }
            }
        }
    }

    foreach ($value in $Values) {
        $v = $value.Trim().ToUpperInvariant()
        if ($v.Length -eq 0) {
            continue
        }

        $exists = $false
        foreach ($item in $items) {
            if ($item -ieq $v) {
                $exists = $true
                break
            }
        }

        if (-not $exists) {
            [void]$items.Add($v)
        }
    }

    return [string[]]$items.ToArray()
}

function Remove-StringsIgnoreCase {
    param(
        [Parameter(Mandatory = $false)]
        [object] $InputValue,

        [Parameter(Mandatory = $true)]
        [string[]] $Values
    )

    $items = New-Object System.Collections.Generic.List[string]

    if ($null -ne $InputValue) {
        foreach ($item in @($InputValue)) {
            if ($null -ne $item) {
                $s = ([string]$item).Trim().ToUpperInvariant()
                if ($s.Length -eq 0) {
                    continue
                }

                $remove = $false
                foreach ($value in $Values) {
                    if ($s -ieq $value) {
                        $remove = $true
                        break
                    }
                }

                if (-not $remove) {
                    [void]$items.Add($s)
                }
            }
        }
    }

    return [string[]]$items.ToArray()
}

function Get-SystemRegionList {
    $candidates = New-Object System.Collections.Generic.List[string]

    try {
        $winHome = Get-WinHomeLocation -ErrorAction Stop
        if ($null -ne $winHome) {
            $geoId = $winHome.GeoId
            if ($null -ne $geoId) {
                $apiSource = @"
using System;
using System.Runtime.InteropServices;
using System.Text;

public static class GeoNative {
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
    private static extern int GetGeoInfoW(int Location, int GeoType, StringBuilder lpGeoData, int cchData, int LangId);

    public static string GetIso2(int geoId) {
        const int GEO_ISO2 = 4;
        StringBuilder sb = new StringBuilder(16);
        int ret = GetGeoInfoW(geoId, GEO_ISO2, sb, sb.Capacity, 0);
        if (ret > 0) {
            return sb.ToString();
        }
        return "";
    }
}
"@
                if (-not ("GeoNative" -as [type])) {
                    Add-Type -TypeDefinition $apiSource
                }

                $iso2 = [GeoNative]::GetIso2([int]$geoId)
                if (-not [string]::IsNullOrWhiteSpace($iso2)) {
                    [void]$candidates.Add($iso2)
                }
            }
        }
    }
    catch {
    }

    try {
        $currentRegion = [System.Globalization.RegionInfo]::CurrentRegion
        if ($null -ne $currentRegion) {
            if (-not [string]::IsNullOrWhiteSpace($currentRegion.TwoLetterISORegionName)) {
                [void]$candidates.Add($currentRegion.TwoLetterISORegionName)
            }
        }
    }
    catch {
    }

    try {
        $culture = [System.Globalization.CultureInfo]::CurrentCulture
        if ($null -ne $culture -and -not $culture.IsNeutralCulture) {
            $ri = New-Object System.Globalization.RegionInfo($culture.Name)
            if (-not [string]::IsNullOrWhiteSpace($ri.TwoLetterISORegionName)) {
                [void]$candidates.Add($ri.TwoLetterISORegionName)
            }
        }
    }
    catch {
    }

    $normalized = @()
    foreach ($item in $candidates) {
        if (-not [string]::IsNullOrWhiteSpace($item)) {
            $r = $item.Trim().ToUpperInvariant()
            if ($r -match '^[A-Z]{2}$') {
                if ($normalized -notcontains $r) {
                    $normalized += $r
                }
            }
        }
    }

    if (@($normalized).Count -eq 0) {
        throw "Could not detect system region. Re-run with --region with another two-letter ISO region code."
    }

    return [string[]]$normalized
}

function Patch-PolicyJson {
    param(
        [Parameter(Mandatory = $true)]
        [string[]] $Regions
    )

    $raw = Read-Utf8TextFile -Path $PolicyPath

    try {
        $json = $raw | ConvertFrom-Json
    }
    catch {
        throw "Failed to parse JSON file with ConvertFrom-Json: $PolicyPath"
    }

    $policy = Find-PolicyByComment -Node $json -Comment $TargetComment
    if ($null -eq $policy) {
        throw "Could not find policy item with comment: $TargetComment"
    }

    Ensure-NoteProperty -Object $policy -Name "defaultState" -Value "enabled"

    $conditionsProp = Get-Property -Object $policy -Name "conditions"
    if ($null -eq $conditionsProp -or $null -eq $conditionsProp.Value) {
        Ensure-NoteProperty -Object $policy -Name "conditions" -Value ([pscustomobject]@{})
    }

    $conditions = (Get-Property -Object $policy -Name "conditions").Value

    $regionProp = Get-Property -Object $conditions -Name "region"
    if ($null -eq $regionProp -or $null -eq $regionProp.Value) {
        Ensure-NoteProperty -Object $conditions -Name "region" -Value ([pscustomobject]@{})
    }

    $regionObj = (Get-Property -Object $conditions -Name "region").Value

    $enabledProp = Get-Property -Object $regionObj -Name "enabled"
    if ($null -eq $enabledProp) {
        Ensure-NoteProperty -Object $regionObj -Name "enabled" -Value ([string[]]$Regions)
    }
    else {
        $enabledProp.Value = Add-UniqueStrings -InputValue $enabledProp.Value -Values $Regions
    }

    $disabledProp = Get-Property -Object $regionObj -Name "disabled"
    if ($null -ne $disabledProp) {
        $disabledProp.Value = Remove-StringsIgnoreCase -InputValue $disabledProp.Value -Values $Regions
    }

    try {
        $out = $json | ConvertTo-Json -Depth 100
    }
    catch {
        throw "Failed to serialize JSON with ConvertTo-Json."
    }

    Write-Utf8NoBomFile -Path $PolicyPath -Text ($out + [Environment]::NewLine)
}

function Get-RegDwordSnapshot {
    param(
        [Parameter(Mandatory = $true)]
        [string] $Path,

        [Parameter(Mandatory = $true)]
        [string] $Name
    )

    $result = [ordered]@{
        Exists = $false
        Value  = $null
    }

    try {
        $item = Get-ItemProperty -LiteralPath $Path -Name $Name -ErrorAction Stop
        $value = $item.$Name
        $result.Exists = $true
        $result.Value = [int]$value
    }
    catch {
        $result.Exists = $false
        $result.Value = $null
    }

    return [pscustomobject]$result
}

function Set-RegDwordValue {
    param(
        [Parameter(Mandatory = $true)]
        [string] $Path,

        [Parameter(Mandatory = $true)]
        [string] $Name,

        [Parameter(Mandatory = $true)]
        [int] $Value
    )

    if (-not (Test-Path -LiteralPath $Path)) {
        New-Item -Path $Path -Force | Out-Null
    }

    New-ItemProperty -LiteralPath $Path -Name $Name -PropertyType DWord -Value $Value -Force | Out-Null
}

function Restore-RegDwordValue {
    param(
        [Parameter(Mandatory = $true)]
        [string] $Path,

        [Parameter(Mandatory = $true)]
        [string] $Name,

        [Parameter(Mandatory = $true)]
        [object] $Snapshot
    )

    if ($Snapshot.Exists -eq $true) {
        Set-RegDwordValue -Path $Path -Name $Name -Value ([int]$Snapshot.Value)
    }
    else {
        if (Test-Path -LiteralPath $Path) {
            Remove-ItemProperty -LiteralPath $Path -Name $Name -ErrorAction SilentlyContinue
        }
    }
}

function Load-State {
    if (-not (Test-Path -LiteralPath $StatePath)) {
        return $null
    }

    $raw = Read-Utf8TextFile -Path $StatePath
    if ([string]::IsNullOrWhiteSpace($raw)) {
        return $null
    }

    return $raw | ConvertFrom-Json
}

function Save-State {
    param(
        [Parameter(Mandatory = $true)]
        [object] $State
    )

    $text = $State | ConvertTo-Json -Depth 100
    Write-Utf8NoBomFile -Path $StatePath -Text ($text + [Environment]::NewLine)
}

function New-StateIfNeeded {
    $state = Load-State
    if ($null -ne $state) {
        return $state
    }

    $state = [pscustomobject]([ordered]@{
            CreatedUtc                     = [DateTime]::UtcNow.ToString("o")
            PolicyPath                     = $PolicyPath
            BackupPath                     = $BackupPath
            AppliedNoRemove                = $false
            AppliedEdgeStableBlock         = $false
            InitialNoRemove                = Get-RegDwordSnapshot -Path $EdgeUninstallRegPath -Name $NoRemoveName
            InitialEdgeStableInstallPolicy = Get-RegDwordSnapshot -Path $EdgeUpdatePolicyRegPath -Name $EdgeStableInstallPolicyName
        })

    Save-State -State $state
    return $state
}

function Backup-PolicyFileIfNeeded {
    Ensure-StateDir

    if (-not (Test-Path -LiteralPath $PolicyPath)) {
        throw "Policy file not found: $PolicyPath"
    }

    $timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
    $runBackup = Join-Path $StateDir ("IntegratedServicesRegionPolicySet.json.before-" + $timestamp)
    Copy-Item -LiteralPath $PolicyPath -Destination $runBackup -Force

    if (-not (Test-Path -LiteralPath $BackupPath)) {
        Copy-Item -LiteralPath $PolicyPath -Destination $BackupPath -Force
        Write-Host "Created original backup: $BackupPath"
    }
    else {
        Write-Host "Original backup already exists: $BackupPath"
    }

    Write-Host "Created per-run backup: $runBackup"
}

function Apply-Patch {
    param(
        [Parameter(Mandatory = $true)]
        [string[]] $Regions,

        [Parameter(Mandatory = $true)]
        [bool] $SetNoRemove,

        [Parameter(Mandatory = $true)]
        [bool] $BlockEdgeStable
    )

    Assert-Administrator

    $Regions = Normalize-RegionList -RawItems $Regions

    Ensure-StateDir
    Backup-PolicyFileIfNeeded
    $state = New-StateIfNeeded

    Write-Host "Regions to enable: $($Regions -join ',')"
    Write-Host "Taking ownership and granting Administrators access..."
    Grant-PolicyFileAccess

    try {
        Write-Host "Patching policy JSON with ConvertFrom-Json and ConvertTo-Json..."
        Patch-PolicyJson -Regions $Regions
    }
    finally {
        Restore-PolicyFileOwner
    }

    if ($SetNoRemove) {
        Write-Host "Setting Edge uninstall NoRemove flag to 0..."
        Set-RegDwordValue -Path $EdgeUninstallRegPath -Name $NoRemoveName -Value 0
        $state.AppliedNoRemove = $true
    }

    if ($BlockEdgeStable) {
        Write-Host "Setting EdgeUpdate policy to block Edge Stable install..."
        Set-RegDwordValue -Path $EdgeUpdatePolicyRegPath -Name $EdgeStableInstallPolicyName -Value 0
        $state.AppliedEdgeStableBlock = $true
    }

    Save-State -State $state

    Write-Host ""
    Write-Host "Done."
    Write-Host ""
    Write-Host "Next steps:"
    Write-Host "  1. Reboot Windows."
    Write-Host "  2. Open Settings."
    Write-Host "  3. Go to Apps -> Installed apps."
    Write-Host "  4. Find Microsoft Edge."
    Write-Host "  5. Click Uninstall."
    Write-Host ""
    Write-Host "Do not remove EdgeWebView, EdgeUpdate, or EdgeCore if you want WebView2 to keep working."
}

function Restore-Patch {
    Assert-Administrator

    if (-not (Test-Path -LiteralPath $BackupPath)) {
        throw "Backup not found: $BackupPath"
    }

    $state = Load-State

    Write-Host "Taking ownership and granting Administrators access..."
    Grant-PolicyFileAccess

    try {
        Write-Host "Restoring original policy JSON..."
        Copy-Item -LiteralPath $BackupPath -Destination $PolicyPath -Force
    }
    finally {
        Restore-PolicyFileOwner
    }

    if ($null -ne $state) {
        if ($state.AppliedNoRemove -eq $true) {
            Write-Host "Restoring original NoRemove registry value..."
            Restore-RegDwordValue -Path $EdgeUninstallRegPath -Name $NoRemoveName -Snapshot $state.InitialNoRemove
        }

        if ($state.AppliedEdgeStableBlock -eq $true) {
            Write-Host "Restoring original Edge Stable install policy registry value..."
            Restore-RegDwordValue -Path $EdgeUpdatePolicyRegPath -Name $EdgeStableInstallPolicyName -Snapshot $state.InitialEdgeStableInstallPolicy
        }
    }

    Write-Host ""
    Write-Host "Restore complete."
    Write-Host "Reboot Windows to make sure policy changes are reloaded."
}

function Parse-Args {
    param(
        [Parameter(Mandatory = $false)]
        [string[]] $Items = @()
    )

    $restore = $false
    $help = $false
    $setNoRemove = $false
    $blockEdgeStable = $false

    $regionItems = [System.Collections.Generic.List[string]]::new()

    $argsList = @()
    if ($null -ne $Items) {
        $argsList = @($Items)
    }

    $i = 0
    while ($i -lt $argsList.Length) {
        $a = $argsList[$i]

        switch -Regex ($a) {
            '^(--restore|-restore|/restore)$' {
                $restore = $true
                $i++
                continue
            }

            '^(--help|-help|/help|\?)$' {
                $help = $true
                $i++
                continue
            }

            '^(--set-no-remove|-set-no-remove|/set-no-remove)$' {
                $setNoRemove = $true
                $i++
                continue
            }

            '^(--block-edge-stable|-block-edge-stable|/block-edge-stable)$' {
                $blockEdgeStable = $true
                $i++
                continue
            }

            '^(--region|--regions|-region|-regions|/region|/regions)$' {
                $i++

                if ($i -ge $argsList.Length) {
                    throw "Missing value after $a."
                }

                $addedRegion = $false

                while ($i -lt $argsList.Length) {
                    $next = $argsList[$i]

                    if ($next -match '^(--|-|/)[A-Za-z]') {
                        break
                    }

                    if (-not [string]::IsNullOrWhiteSpace($next)) {
                        [void] $regionItems.Add($next)
                        $addedRegion = $true
                    }

                    $i++
                }

                if (-not $addedRegion) {
                    throw "Missing value after $a."
                }

                continue
            }

            default {
                throw "Unknown argument: $a"
            }
        }
    }

    if ($regionItems.Count -eq 0) {
        $systemRegions = @(Get-SystemRegionList)

        foreach ($region in $systemRegions) {
            if (-not [string]::IsNullOrWhiteSpace($region)) {
                [void] $regionItems.Add([string] $region)
            }
        }
    }

    $normalizedRegions = @(Normalize-RegionList -RawItems $regionItems.ToArray())

    return [pscustomobject][ordered]@{
        Restore         = $restore
        Help            = $help
        RegionItems     = $normalizedRegions
        SetNoRemove     = $setNoRemove
        BlockEdgeStable = $blockEdgeStable
    }
}

try {
    $parsed = Parse-Args -Items $Argv

    if ($parsed.Help) {
        Show-Usage
        exit 0
    }

    if ($parsed.Restore) {
        Restore-Patch
        exit 0
    }

    Apply-Patch `
        -Regions ([string[]]$parsed.RegionItems) `
        -SetNoRemove ([bool]$parsed.SetNoRemove) `
        -BlockEdgeStable ([bool]$parsed.BlockEdgeStable)

    exit 0
}
catch {
    Show-Usage

    Write-Host "Script exited with errror, " -ForegroundColor Red
    Write-Host "send following content to developer:" -ForegroundColor Red
    Write-Host "Exception.Message:"
    Write-Host $_.Exception.Message -ForegroundColor Red

    Write-Host "`nInvocationInfo.PositionMessage:"
    Write-Host $_.InvocationInfo.PositionMessage -ForegroundColor Red

    Write-Host "`nScriptStackTrace:"
    Write-Host $_.ScriptStackTrace -ForegroundColor Red
    Write-Host ""
    exit 1
}
