#Requires -Version 5.0

param(
    [string]$Version,
    [switch]$Push,
    [string]$Registry = "zot.sil.lab",
    [bool]$KeepAgents = $true,
    [bool]$KeepEndpoints = $true,
    [bool]$KeepFleetServer = $false,
    [bool]$ExcludeLinuxArm64 = $true,
    [bool]$ExcludeMacOS = $true,
    [switch]$KeepAll,
    [string[]]$AdditionalProjects = @()
)

$ErrorActionPreference = "Stop"

$ScriptDir = $PSScriptRoot
$CreatorScript = Join-Path $ScriptDir "create-ear.ps1"
$BashScript = Join-Path $ScriptDir "create-ear.sh"

Write-Host "Elastic Artifact Repository Setup" -ForegroundColor Green
Write-Host ""

if (Test-Path $BashScript) {
    Write-Host "[OK] create-ear.sh found" -ForegroundColor Green
} else {
    Write-Host "[ERROR] create-ear.sh not found in $ScriptDir" -ForegroundColor Red
    exit 1
}

if (-not (Test-Path $CreatorScript)) {
    Write-Host "[ERROR] create-ear.ps1 not found in $ScriptDir" -ForegroundColor Red
    exit 1
}

if ([string]::IsNullOrWhiteSpace($Version)) {
    $VersionInput = Read-Host "Elastic version to build [9.5.5]"
    $Version = if ([string]::IsNullOrWhiteSpace($VersionInput)) { "9.5.5" } else { $VersionInput.Trim() }
}

if ($Version -notmatch '^\d+\.\d+\.\d+$') {
    Write-Host "[ERROR] Invalid Elastic version '$Version'. Use a format such as 9.5.5." -ForegroundColor Red
    exit 1
}

if ($KeepAll) {
    $KeepAgents = $true
    $KeepEndpoints = $true
    $KeepFleetServer = $true
}

if (-not $KeepAll -and -not $PSBoundParameters.ContainsKey("KeepAgents")) {
    $Input = Read-Host "Keep Elastic Agent artifacts? (y/n) [y]"
    $KeepAgents = if ([string]::IsNullOrWhiteSpace($Input)) { $true } else { $Input.Trim().ToLowerInvariant() -eq "y" }
}

if (-not $KeepAll -and -not $PSBoundParameters.ContainsKey("KeepEndpoints")) {
    $Input = Read-Host "Keep Endpoint artifacts? (y/n) [y]"
    $KeepEndpoints = if ([string]::IsNullOrWhiteSpace($Input)) { $true } else { $Input.Trim().ToLowerInvariant() -eq "y" }
}

if (-not $KeepAll -and -not $PSBoundParameters.ContainsKey("KeepFleetServer")) {
    $Input = Read-Host "Keep Fleet Server artifacts? (y/n) [n]"
    $KeepFleetServer = if ([string]::IsNullOrWhiteSpace($Input)) { $false } else { $Input.Trim().ToLowerInvariant() -eq "y" }
}

if (-not $PSBoundParameters.ContainsKey("ExcludeLinuxArm64")) {
    $Input = Read-Host "Exclude Linux ARM64 Elastic Agent artifacts? (y/n) [y]"
    $ExcludeLinuxArm64 = if ([string]::IsNullOrWhiteSpace($Input)) { $true } else { $Input.Trim().ToLowerInvariant() -eq "y" }
}

if (-not $KeepAll -and $AdditionalProjects.Count -eq 0) {
    $ProjectsInput = Read-Host "Additional projects to keep (comma-separated, blank for none)"
    if (-not [string]::IsNullOrWhiteSpace($ProjectsInput)) {
        $AdditionalProjects = $ProjectsInput.Split(',') |
            ForEach-Object { $_.Trim() } |
            Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
    }
}

if (-not $PSBoundParameters.ContainsKey("ExcludeMacOS")) {
    $Input = Read-Host "Exclude macOS resources? (y/n) [y]"
    $ExcludeMacOS = if ([string]::IsNullOrWhiteSpace($Input)) { $true } else { $Input.Trim().ToLowerInvariant() -eq "y" }
}

$PushOption = 1

if (-not $PSBoundParameters.ContainsKey("Push")) {
    $PushInput = Read-Host "Push the image to a registry after building? (y/n) [n]"
    $Push = ($PushInput.Trim().ToLowerInvariant() -eq "y")
}

if ($Push) {
    if (-not $PSBoundParameters.ContainsKey("Registry")) {
        $RegistryInput = Read-Host "Registry URL [$Registry]"
        if (-not [string]::IsNullOrWhiteSpace($RegistryInput)) {
            $Registry = $RegistryInput.Trim().TrimEnd('/')
        }
    }

    if ([string]::IsNullOrWhiteSpace($Registry)) {
        Write-Host "[ERROR] Registry URL cannot be empty." -ForegroundColor Red
        exit 1
    }

    $PushOption = 3
    Write-Host "Registry: $Registry"
}

Write-Host ""
Write-Host "Downloading and building Elastic Artifact Repository version $Version..." -ForegroundColor Green
if ($KeepAll) {
    Write-Host "Artifact selection: all projects" -ForegroundColor Cyan
    Write-Host "Exclude macOS: $ExcludeMacOS" -ForegroundColor Cyan
} else {
    Write-Host "Agents: $KeepAgents | Endpoints: $KeepEndpoints | Fleet Server: $KeepFleetServer" -ForegroundColor Cyan
    Write-Host "Exclude Linux ARM64 Agent: $ExcludeLinuxArm64" -ForegroundColor Cyan
    Write-Host "Exclude macOS: $ExcludeMacOS" -ForegroundColor Cyan
    if ($AdditionalProjects.Count -gt 0) {
        Write-Host "Additional projects: $($AdditionalProjects -join ', ')" -ForegroundColor Cyan
    }
}
Write-Host ""

try {
    Push-Location $ScriptDir
    $CreatorArguments = @{
        Version = $Version
        BuildImage = $true
        PushOption = $PushOption
        Registry = $Registry
        KeepAgents = $KeepAgents
        KeepEndpoints = $KeepEndpoints
        KeepFleetServer = $KeepFleetServer
        ExcludeLinuxArm64 = $ExcludeLinuxArm64
        AdditionalProjects = $AdditionalProjects
        ExcludeMacOS = $ExcludeMacOS
    }
    if ($KeepAll) {
        $CreatorArguments["KeepAll"] = $true
    }
    & $CreatorScript @CreatorArguments
    if ($LASTEXITCODE -ne $null -and $LASTEXITCODE -ne 0) {
        exit $LASTEXITCODE
    }
} finally {
    Pop-Location
}
