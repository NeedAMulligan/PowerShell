#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Provisions Windows Terminal for all users on Windows Server 2022 under SYSTEM.
.DESCRIPTION
    Installs required UWP framework dependencies and provisions the Windows Terminal
    .msixbundle using Add-AppxProvisionedPackage so it is available to all users.
#>

[CmdletBinding()]
param (
    # Set to a local/UNC path containing the .msixbundle and dependency .appx/.msix files
    # Leave empty to download latest stable release from GitHub (requires outbound internet)
    [string]$PackageSourcePath = "",

    [string]$StagingDir = "$env:ProgramData\Staging\WindowsTerminal",
    [string]$LogPath    = "$env:ProgramData\Logs\Install-WindowsTerminal.log"
)

$ErrorActionPreference = "Stop"

function Write-Log {
    param ([string]$Message)
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $line = "[$timestamp] $Message"
    Write-Output $line
    $logDir = Split-Path -Path $LogPath -Parent
    if (-not (Test-Path -Path $logDir)) {
        New-Item -Path $logDir -ItemType Directory -Force | Out-Null
    }
    Add-Content -Path $LogPath -Value $line
}

try {
    Write-Log "Starting Windows Terminal provisioning under context: $([System.Security.Principal.WindowsIdentity]::GetCurrent().Name)"

    # Ensure Appx/Dism modules are available in Windows PowerShell 5.1
    Import-Module Dism -ErrorAction Stop

    if (-not (Test-Path -Path $StagingDir)) {
        New-Item -Path $StagingDir -ItemType Directory -Force | Out-Null
    }

    if ([string]::IsNullOrWhiteSpace($PackageSourcePath)) {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $headers = @{ "User-Agent" = "PowerShell-Deployment-Script" }

        Write-Log "Querying latest stable Windows Terminal release from GitHub..."
        $release = Invoke-RestMethod -Uri "https://api.github.com/repos/microsoft/terminal/releases/latest" -Headers $headers

        $bundleAsset = $release.assets | Where-Object {
            $_.name -like "Microsoft.WindowsTerminal_*8wekyb3d8bbwe.msixbundle" -and $_.name -notlike "*Preview*"
        } | Select-Object -First 1

        if (-not $bundleAsset) {
            throw "Could not locate a stable .msixbundle asset in the latest GitHub release."
        }

        $bundlePath = Join-Path -Path $StagingDir -ChildPath $bundleAsset.name
        Write-Log "Downloading $($bundleAsset.name)..."
        Invoke-WebRequest -Uri $bundleAsset.browser_download_url -OutFile $bundlePath -UseBasicParsing

        # Download VCLibs UWP Desktop x64 dependency
        $vcLibsPath = Join-Path -Path $StagingDir -ChildPath "Microsoft.VCLibs.x64.14.00.Desktop.appx"
        Write-Log "Downloading Microsoft VCLibs x64 Desktop framework..."
        Invoke-WebRequest -Uri "https://aka.ms/Microsoft.VCLibs.x64.14.00.Desktop.appx" -OutFile $vcLibsPath -UseBasicParsing
    }
    else {
        Write-Log "Copying packages from source: $PackageSourcePath"
        if (-not (Test-Path -Path $PackageSourcePath)) {
            throw "PackageSourcePath '$PackageSourcePath' does not exist."
        }
        Copy-Item -Path (Join-Path -Path $PackageSourcePath -ChildPath "*") -Destination $StagingDir -Recurse -Force
    }

    # Locate the Windows Terminal .msixbundle
    $terminalBundle = Get-ChildItem -Path $StagingDir -Filter "Microsoft.WindowsTerminal*.msixbundle" |
        Sort-Object LastWriteTime -Descending |
        Select-Object -First 1

    if (-not $terminalBundle) {
        throw "No Windows Terminal .msixbundle found in '$StagingDir'."
    }

    # Locate dependency packages (.appx, .msix, .appxbundle, .msixbundle) excluding the main bundle
    $depFiles = Get-ChildItem -Path $StagingDir -Include "*.appx", "*.msix", "*.appxbundle", "*.msixbundle" -Recurse |
        Where-Object { $_.FullName -ne $terminalBundle.FullName } |
        Select-Object -ExpandProperty FullName

    # Check if already provisioned
    $existingProvisioned = Get-AppXProvisionedPackage -Online | Where-Object {
        $_.DisplayName -eq "Microsoft.WindowsTerminal"
    }

    if ($existingProvisioned) {
        Write-Log "Existing provisioned package found (Version: $($existingProvisioned.Version)). Updating..."
    }

    Write-Log "Provisioning '$($terminalBundle.Name)' online for all users..."
    if ($depFiles -and $depFiles.Count -gt 0) {
        Write-Log "Including $($depFiles.Count) dependency package(s)."
        Add-AppxProvisionedPackage -Online `
            -PackagePath $terminalBundle.FullName `
            -DependencyPackagePath $depFiles `
            -SkipLicense | Out-Null
    }
    else {
        Add-AppxProvisionedPackage -Online `
            -PackagePath $terminalBundle.FullName `
            -SkipLicense | Out-Null
    }

    # Verify provisioning
    $verified = Get-AppXProvisionedPackage -Online | Where-Object {
        $_.DisplayName -eq "Microsoft.WindowsTerminal"
    }

    if (-not $verified) {
        throw "Provisioning completed without error, but Microsoft.WindowsTerminal was not found in provisioned packages."
    }

    Write-Log "SUCCESS: Windows Terminal provisioned (Version: $($verified.Version))."
    exit 0
}
catch {
    Write-Log "ERROR: $($_.Exception.Message)"
    exit 1
}