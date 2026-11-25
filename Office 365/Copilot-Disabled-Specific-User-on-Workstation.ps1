
#Requires -Version 5.1

<#
.SYNOPSIS
    Configures Microsoft Office connected experience policies
    for a specified Windows user.

.DESCRIPTION
    Resolves the target user's SID automatically and applies
    Office privacy registry policies directly to the target
    user's registry hive.

    Designed to restrict Office connected experiences as part
    of a Microsoft Copilot restriction configuration.

    Compatible with:
        - ScreenConnect Backstage
        - ManageEngine Endpoint Central
        - Windows PowerShell 5.1
        - NT AUTHORITY\SYSTEM
        - Elevated PowerShell

.VERSION
    1.1.1

.CHANGELOG
    1.0.0 - Initial release.
    1.1.0 - Added automatic SID resolution, profile validation,
            idempotent registry configuration, enhanced logging,
            and running Office application detection.
    1.1.1 - Added username configuration examples and
            technician execution instructions.

.NOTES
    The target user's registry hive must be loaded.

    No applications are terminated.
    No reboot is initiated.
    No other user profiles are modified.

    All execution logs are exported to C:\Temp.

    These policies restrict Office connected experiences.
    They do not independently guarantee complete removal
    or blocking of all Microsoft Copilot experiences.
#>

# ============================================================
# CONFIGURATION - MODIFY TARGET USER ONLY
# ============================================================
#
# Specify the Windows account for which the Office Copilot
# policies should be configured.
#
# USERNAME FORMAT EXAMPLES:
#
# Active Directory Domain-Joined Computer:
# $TargetUser = 'CONTOSO\JSmith'
#
# Microsoft Entra ID Joined Computer:
# $TargetUser = 'AzureAD\jsmith@contoso.com'
#
# Hybrid Microsoft Entra ID Joined Computer:
# $TargetUser = 'CONTOSO\JSmith'
#
# Local Windows Account:
# $TargetUser = 'WORKSTATION01\JSmith'
#
# Local Windows Account Using Dynamic Computer Name:
# $TargetUser = "$env:COMPUTERNAME\JSmith"
#
# ============================================================
# IDENTIFYING THE TARGET USER
# ============================================================
#
# If running through ScreenConnect Backstage or Endpoint
# Central as SYSTEM, use the following command to identify
# the currently logged-on console user:
#
# (Get-CimInstance Win32_ComputerSystem).UserName
#
# To identify all loaded, non-system user profiles:
#
# Get-CimInstance Win32_UserProfile |
#     Where-Object { $_.Loaded -and -not $_.Special } |
#     Select-Object LocalPath, SID, Loaded
#
# IMPORTANT:
#
# - Configure only ONE target user.
# - The target user must have an existing Windows profile.
# - The target user's registry hive must be loaded.
# - The user's SID is resolved automatically.
# - Entra ID account resolution depends on Windows being
#   able to translate the supplied account name.
# - Do not use whoami to identify the target user when
#   executing through SYSTEM.
# - Other user profiles will not be modified.
# - The script will not close applications or reboot.
# - All execution logs are exported to C:\Temp.
#
# ============================================================
# REQUIRED - ENTER TARGET USER BELOW
# ============================================================

$TargetUser = 'DOMAIN\Username'

# ============================================================
# END OF CONFIGURATION - DO NOT MODIFY BELOW THIS LINE
# ============================================================

# ============================================================
# SCRIPT INITIALIZATION
# ============================================================

$ErrorActionPreference = 'Stop'

$ScriptVersion = '1.1.1'
$Timestamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$LogRoot = 'C:\Temp'

$SafeUsername = $TargetUser -replace '[^a-zA-Z0-9._-]', '_'

$LogFile = Join-Path $LogRoot `
    "Office-Copilot-Remediation-$env:COMPUTERNAME-$SafeUsername-$Timestamp.log"

New-Item -Path $LogRoot -ItemType Directory -Force |
    Out-Null

Start-Transcript -Path $LogFile -Force

try {

    Write-Host "`n========================================"
    Write-Host "Office Copilot User Policy Remediation"
    Write-Host "Version: $ScriptVersion"
    Write-Host "========================================"

    # ========================================================
    # EXECUTION CONTEXT
    # ========================================================

    Write-Host "`n=== Execution Context ==="

    whoami

    Write-Host "`n=== Computer Information ==="

    Write-Host "Computer: $env:COMPUTERNAME"
    Write-Host "Date:     $(Get-Date)"

    # ========================================================
    # VALIDATE TARGET USER
    # ========================================================

    Write-Host "`n=== Validating Target User ==="

    if ([string]::IsNullOrWhiteSpace($TargetUser) -or
        $TargetUser -eq 'DOMAIN\Username') {

        throw 'Configure the TargetUser variable before running the script.'
    }

    if ($TargetUser -notmatch '^[^\\]+\\[^\\]+$') {

        throw 'Specify TargetUser using DOMAIN\Username, AzureAD\UPN, or COMPUTERNAME\Username.'
    }

    Write-Host "Target User: $TargetUser"

    # ========================================================
    # RESOLVE USER SID
    # ========================================================

    Write-Host "`n=== Resolving User SID ==="

    try {

        $Account = New-Object `
            System.Security.Principal.NTAccount($TargetUser)

        $TargetSID = $Account.Translate(
            [System.Security.Principal.SecurityIdentifier]
        ).Value

        Write-Host "[SUCCESS] Resolved SID: $TargetSID"

    }
    catch {

        throw "Unable to resolve SID for '$TargetUser'. $($_.Exception.Message)"
    }

    # ========================================================
    # VALIDATE LOCAL USER PROFILE
    # ========================================================

    Write-Host "`n=== Validating Local User Profile ==="

    $Profile = Get-CimInstance Win32_UserProfile |
        Where-Object { $_.SID -eq $TargetSID } |
        Select-Object -First 1

    if (-not $Profile) {

        throw "No local Windows profile exists for '$TargetUser'."
    }

    if ($Profile.Special) {

        throw 'The target account has a special system profile.'
    }

    Write-Host "Profile Path:   $($Profile.LocalPath)"
    Write-Host "Profile Loaded: $($Profile.Loaded)"

    # ========================================================
    # VALIDATE USER REGISTRY HIVE
    # ========================================================

    Write-Host "`n=== Validating User Registry Hive ==="

    $UserHive = "Registry::HKEY_USERS\$TargetSID"

    if (-not (Test-Path $UserHive)) {

        throw 'Target user registry hive is not loaded. Have the user sign in and rerun the script.'
    }

    Write-Host "[SUCCESS] User registry hive is available."

    $RegistryPath = "$UserHive\Software\Policies\Microsoft\Office\16.0\Common\Privacy"

    Write-Host "Registry Path: $RegistryPath"

    # ========================================================
    # CREATE REGISTRY PATH
    # ========================================================

    Write-Host "`n=== Checking Registry Path ==="

    if (-not (Test-Path $RegistryPath)) {

        New-Item -Path $RegistryPath -Force |
            Out-Null

        Write-Host "[SUCCESS] Registry path created."

    }
    else {

        Write-Host "[SKIP] Registry path already exists."
    }

    # ========================================================
    # DEFINE REQUIRED POLICIES
    # ========================================================
    #
    # UserContentDisabled = 2
    # Disables Office connected experiences that analyze
    # user content.
    #
    # ControllerConnectedServicesEnabled = 2
    # Disables additional optional connected experiences.
    #
    # DownloadContentDisabled and DisconnectedState are
    # intentionally left unmodified.
    #
    # ========================================================

    $Policies = [ordered]@{

        UserContentDisabled                = 2
        ControllerConnectedServicesEnabled = 2

    }

    # ========================================================
    # APPLY POLICIES
    # ========================================================

    Write-Host "`n=== Applying Policies ==="

    $ChangedCount = 0
    $SkippedCount = 0

    foreach ($Policy in $Policies.GetEnumerator()) {

        $ExistingValue = Get-ItemProperty `
            -Path $RegistryPath `
            -Name $Policy.Key `
            -ErrorAction SilentlyContinue

        $CurrentValue = $null
        $CurrentType = $null

        if ($null -ne $ExistingValue) {

            $CurrentValue = $ExistingValue.($Policy.Key)

            $CurrentType = (Get-Item -Path $RegistryPath).
                GetValueKind($Policy.Key)
        }

        # Skip policies that are already configured correctly.

        if (($CurrentValue -eq $Policy.Value) -and
            ($CurrentType -eq 'DWord')) {

            Write-Host "[SKIP] $($Policy.Key) is already configured correctly."

            $SkippedCount++

            continue
        }

        # Record previous configuration.

        if ($null -eq $CurrentValue) {

            Write-Host "[INFO] $($Policy.Key) was not configured."

        }
        else {

            Write-Host "[INFO] $($Policy.Key) previous value: $CurrentValue"
            Write-Host "[INFO] $($Policy.Key) previous type: $CurrentType"
        }

        # Apply required registry configuration.

        New-ItemProperty `
            -Path $RegistryPath `
            -Name $Policy.Key `
            -Value $Policy.Value `
            -PropertyType DWord `
            -Force |
            Out-Null

        Write-Host "[SUCCESS] $($Policy.Key) = $($Policy.Value)"

        $ChangedCount++
    }

    # ========================================================
    # VERIFY CONFIGURATION
    # ========================================================

    Write-Host "`n=== Verification ==="

    $Result = Get-ItemProperty -Path $RegistryPath
    $RegistryKey = Get-Item -Path $RegistryPath

    $Result |
        Select-Object UserContentDisabled,
                      ControllerConnectedServicesEnabled,
                      DownloadContentDisabled,
                      DisconnectedState |
        Format-List

    foreach ($Policy in $Policies.GetEnumerator()) {

        if ($Result.($Policy.Key) -ne $Policy.Value) {

            throw "Verification failed for $($Policy.Key)."
        }

        if ($RegistryKey.GetValueKind($Policy.Key) -ne 'DWord') {

            throw "Registry type verification failed for $($Policy.Key)."
        }

        Write-Host "[VERIFIED] $($Policy.Key) = $($Policy.Value)"
    }

    # ========================================================
    # CHECK RUNNING OFFICE APPLICATIONS
    # ========================================================

    Write-Host "`n=== Running Office Applications ==="

    try {

        $OfficeProcesses = @(
            Get-Process `
                -Name WINWORD,EXCEL,POWERPNT,OUTLOOK,ONENOTE,MSACCESS,MSPUB `
                -IncludeUserName `
                -ErrorAction SilentlyContinue |
            Where-Object { $_.UserName -eq $TargetUser }
        )

        if ($OfficeProcesses.Count -gt 0) {

            $OfficeProcesses |
                Select-Object ProcessName, Id, UserName |
                Format-Table -AutoSize

            Write-Warning 'The user must save their work and close all running Office applications.'
            Write-Warning 'No applications have been terminated.'

        }
        else {

            Write-Host "[INFO] No matching Office processes detected."
        }

    }
    catch {

        Write-Warning "Unable to query Office processes: $($_.Exception.Message)"
    }

    # ========================================================
    # FINAL SUMMARY
    # ========================================================

    Write-Host "`n========================================"
    Write-Host "REMEDIATION SUMMARY"
    Write-Host "========================================"

    Write-Host "Script Version:    $ScriptVersion"
    Write-Host "Computer:          $env:COMPUTERNAME"
    Write-Host "Target User:       $TargetUser"
    Write-Host "Target SID:        $TargetSID"
    Write-Host "Profile Path:      $($Profile.LocalPath)"
    Write-Host "Policies Changed:  $ChangedCount"
    Write-Host "Policies Skipped:  $SkippedCount"
    Write-Host "Policies Verified: $($Policies.Count)"
    Write-Host "Status:            SUCCESS"
    Write-Host "Log File:          $LogFile"

    Write-Host "`n[SUCCESS] User policies configured and verified."
    Write-Host "[INFO] Restart Office applications to validate policy enforcement."
    Write-Host "[INFO] Registry verification does not confirm complete Copilot removal."

}
catch {

    Write-Host "`n[ERROR] $($_.Exception.Message)"
    Write-Host "[FAILED] Remediation did not complete successfully."
    Write-Host "Log File: $LogFile"

    throw

}
finally {

    Stop-Transcript
}
