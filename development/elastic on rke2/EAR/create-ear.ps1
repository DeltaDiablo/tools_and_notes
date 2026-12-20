#Requires -Version 5.0

param(
    [string]$Version = "9.5.6",
    [switch]$BuildImage = $false,
    [int]$PushOption = 1,
    [string]$Registry = "",
    [bool]$KeepAgents = $true,
    [bool]$KeepEndpoints = $true,
    [bool]$KeepFleetServer = $false,
    [bool]$ExcludeLinuxArm64 = $true,
    [bool]$ExcludeMacOS = $true,
    [switch]$KeepAll,
    [string[]]$AdditionalProjects = @()
)

$ErrorActionPreference = "Stop"

# Configuration
$DEFAULT_REGISTRY = "10.21.2.10:30003"
$ARTIFACTS_API_BASE_URL = "https://artifacts-api.elastic.co/v1/versions"
$MANIFEST_URL = "https://artifacts.security.elastic.co/downloads/endpoint/manifest"
$BEATS_BASE_URL = "https://artifacts.elastic.co/downloads/beats"
$FLEET_BASE_URL = "https://artifacts.elastic.co/downloads/fleet-server"
$ENDPOINT_BASE_URL = "https://artifacts.security.elastic.co"

function Get-AvailableElasticVersions {
    try {
        $Response = Invoke-RestMethod -Uri $ARTIFACTS_API_BASE_URL -Method Get -ErrorAction Stop
        return @($Response.versions | ForEach-Object { [string]$_ } |
            Where-Object { $_ -match '^\d+\.\d+\.\d+(?:-[A-Za-z0-9.-]+)?$' } |
            Select-Object -Unique)
    } catch {
        Write-Host "[WARN] Unable to check available Elastic versions: $_" -ForegroundColor Yellow
        return @()
    }
}

function Get-SortedElasticVersions {
    param([string[]]$Versions)

    $Parsed = foreach ($ElasticVersion in $Versions) {
        if ($ElasticVersion -match '^(\d+)\.(\d+)\.(\d+)($|-SNAPSHOT$)') {
            [PSCustomObject]@{
                Text = $ElasticVersion
                Major = [int]$Matches[1]
                Minor = [int]$Matches[2]
                Patch = [int]$Matches[3]
                Stable = $ElasticVersion -notmatch 'SNAPSHOT'
            }
        }
    }

    return @($Parsed |
        Sort-Object -Property @{Expression={$_.Stable};Descending=$true},
                              @{Expression={$_.Major};Descending=$true},
                              @{Expression={$_.Minor};Descending=$true},
                              @{Expression={$_.Patch};Descending=$true} |
        ForEach-Object { $_.Text })
}

function Resolve-ElasticVersion {
    param(
        [string]$RequestedVersion,
        [string[]]$AvailableVersions
    )

    if ($AvailableVersions.Count -eq 0) {
        return $RequestedVersion
    }

    if ($AvailableVersions -contains $RequestedVersion) {
        return $RequestedVersion
    }

    $MatchesSeries = @()
    if ($RequestedVersion -match '^(\d+\.\d+)\.') {
        $Series = $Matches[1]
        $MatchesSeries = @($AvailableVersions | Where-Object { $_ -match "^$([regex]::Escape($Series))\." })
    }

    $Candidates = if ($MatchesSeries.Count -gt 0) {
        $MatchesSeries
    } else {
        $AvailableVersions
    }

    $SortedCandidates = @(Get-SortedElasticVersions -Versions $Candidates)
    if ($SortedCandidates.Count -eq 0) {
        return $RequestedVersion
    }

    $StableCandidates = @($SortedCandidates | Where-Object { $_ -notmatch 'SNAPSHOT' })
    $DefaultVersion = if ($StableCandidates.Count -gt 0) { $StableCandidates[0] } else { $SortedCandidates[0] }

    Write-Host ""
    Write-Host "[WARN] Elastic version '$RequestedVersion' was not found." -ForegroundColor Yellow
    if ($MatchesSeries.Count -gt 0) {
        Write-Host "Available versions in the $Series series:"
    } else {
        Write-Host "Available Elastic versions:"
    }
    for ($Index = 0; $Index -lt $SortedCandidates.Count; $Index++) {
        $Marker = if ($SortedCandidates[$Index] -eq $DefaultVersion) { " (highest)" } else { "" }
        Write-Host ("  {0}) {1}{2}" -f ($Index + 1), $SortedCandidates[$Index], $Marker)
    }

    $Selection = Read-Host "Select a version [1] or enter a version [$DefaultVersion]"
    if ([string]::IsNullOrWhiteSpace($Selection)) {
        return $DefaultVersion
    }

    $Selection = $Selection.Trim()
    if ($Selection -match '^\d+$') {
        $SelectionIndex = [int]$Selection - 1
        if ($SelectionIndex -ge 0 -and $SelectionIndex -lt $SortedCandidates.Count) {
            return $SortedCandidates[$SelectionIndex]
        }
    }
    if ($SortedCandidates -contains $Selection) {
        return $Selection
    }

    Write-Host "[WARN] Invalid selection. Using highest available version $DefaultVersion." -ForegroundColor Yellow
    return $DefaultVersion
}

function Test-MacOSResource {
    param([string]$Name)

    if ([string]::IsNullOrWhiteSpace($Name)) {
        return $false
    }

    return $Name -match '(?i)(darwin|macos|mac-os|mac_arm|mac-amd|macho|\.dmg($|[/?]))'
}

# Get script directory
$ScriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { (Get-Location).Path }
$ROOT = Join-Path $ScriptDir "repository"
$ENDPOINT_DIR = Join-Path $ROOT "downloads/endpoint"
$MANIFEST_DIR = Join-Path $ENDPOINT_DIR "manifest"

# Interactive prompts if parameters not provided
if ($PSBoundParameters.Count -eq 0) {
    $VersionInput = Read-Host "Version to build [9.5.5]"
    $Version = if ([string]::IsNullOrWhiteSpace($VersionInput)) { "9.5.5" } else { $VersionInput }
    
    $BuildImageInput = Read-Host "Build Container Image (true/false) [false]"
    $BuildImage = $BuildImageInput -eq "true"
    
    if ($BuildImage) {
        Write-Host "Push options:"
        Write-Host "  1) Don't push (local development only)"
        Write-Host "  2) Push to default registry ($DEFAULT_REGISTRY)"
        Write-Host "  3) Push to custom registry"
        $PushOptionInput = Read-Host "Select push option [1]"
        $PushOption = if ([string]::IsNullOrWhiteSpace($PushOptionInput)) { 1 } else { [int]$PushOptionInput }
    }

    $KeepAgentsInput = Read-Host "Keep Elastic Agent artifacts? (y/n) [y]"
    $KeepAgents = if ([string]::IsNullOrWhiteSpace($KeepAgentsInput)) { $true } else { $KeepAgentsInput.Trim().ToLowerInvariant() -eq "y" }

    $KeepEndpointsInput = Read-Host "Keep Endpoint artifacts? (y/n) [y]"
    $KeepEndpoints = if ([string]::IsNullOrWhiteSpace($KeepEndpointsInput)) { $true } else { $KeepEndpointsInput.Trim().ToLowerInvariant() -eq "y" }

    $KeepFleetInput = Read-Host "Keep Fleet Server artifacts? (y/n) [n]"
    $KeepFleetServer = if ([string]::IsNullOrWhiteSpace($KeepFleetInput)) { $false } else { $KeepFleetInput.Trim().ToLowerInvariant() -eq "y" }

    $ExcludeLinuxArm64Input = Read-Host "Exclude Linux ARM64 Elastic Agent artifacts? (y/n) [y]"
    $ExcludeLinuxArm64 = if ([string]::IsNullOrWhiteSpace($ExcludeLinuxArm64Input)) { $true } else { $ExcludeLinuxArm64Input.Trim().ToLowerInvariant() -eq "y" }

    $ExcludeMacOSInput = Read-Host "Exclude macOS resources? (y/n) [y]"
    $ExcludeMacOS = if ([string]::IsNullOrWhiteSpace($ExcludeMacOSInput)) { $true } else { $ExcludeMacOSInput.Trim().ToLowerInvariant() -eq "y" }

    $AdditionalInput = Read-Host "Additional projects to keep (comma-separated, blank for none)"
    if (-not [string]::IsNullOrWhiteSpace($AdditionalInput)) {
        $AdditionalProjects = $AdditionalInput.Split(',') | ForEach-Object { $_.Trim() } | Where-Object { $_ }
    }

    $KeepAllInput = Read-Host "Keep every project returned by the API? (y/n) [n]"
    $KeepAll = $KeepAllInput.Trim().ToLowerInvariant() -eq "y"
}

$AvailableVersions = @(Get-AvailableElasticVersions)
if ($AvailableVersions.Count -gt 0) {
    $ResolvedVersion = Resolve-ElasticVersion -RequestedVersion $Version -AvailableVersions $AvailableVersions
    if ($ResolvedVersion -ne $Version) {
        Write-Host "[OK] Using Elastic version $ResolvedVersion" -ForegroundColor Green
    }
    $Version = $ResolvedVersion
}

# Determine push settings
$SHOULD_PUSH = $false
$REGISTRY = ""

switch ($PushOption) {
    1 {
        $SHOULD_PUSH = $false
        $REGISTRY = ""
        Write-Host "Push option: No push (local development only)"
    }
    2 {
        $SHOULD_PUSH = $true
        $REGISTRY = $DEFAULT_REGISTRY
        Write-Host "Push option: Push to default registry ($DEFAULT_REGISTRY)"
    }
    3 {
        $SHOULD_PUSH = $true
        if ([string]::IsNullOrWhiteSpace($Registry)) {
            $Registry = Read-Host "Enter custom registry URL"
        }
        $REGISTRY = $Registry.Trim().TrimEnd('/')
        if ([string]::IsNullOrWhiteSpace($REGISTRY)) {
            Write-Host "[ERROR] Custom registry URL cannot be empty" -ForegroundColor Red
            exit 1
        }
        Write-Host "Push option: Push to custom registry ($REGISTRY)"
    }
    default {
        Write-Host "[ERROR] Invalid push option. Please select 1, 2, or 3." -ForegroundColor Red
        exit 1
    }
}

# Function to download manifest files
function Get-ManifestFiles {
    param(
        [string]$ManifestDir
    )
    
    $ManifestJsonLocal = Join-Path $ScriptDir "manifest.json"
    $ManifestSigLocal = Join-Path $ScriptDir "manifest.sig"
    $DownloadSuccess = $false
    
    # Check if manifest files exist locally
    if ((Test-Path $ManifestJsonLocal) -and (Test-Path $ManifestSigLocal)) {
        Write-Host "Manifest files found in script directory"
        $RefreshInput = Read-Host "Refresh manifest files from Elastic? (true/false) [true]"
        $RefreshManifest = if ([string]::IsNullOrWhiteSpace($RefreshInput)) { $true } else { $RefreshInput -eq "true" }
    } else {
        $RefreshManifest = $true
        Write-Host "Manifest files not found. Attempting to download from Elastic..."
    }
    
    # Download manifest files if refresh is requested
    if ($RefreshManifest) {
        Write-Host "Downloading manifest files from Elastic..."
        
        try {
            $ManifestJsonUrl = "$MANIFEST_URL/manifest.json"
            Invoke-WebRequest -Uri $ManifestJsonUrl -OutFile $ManifestJsonLocal -UseBasicParsing -ErrorAction Stop
            Write-Host "[OK] Downloaded manifest.json" -ForegroundColor Green
            $DownloadSuccess = $true
        } catch {
            Write-Host "[WARN] Failed to download manifest.json" -ForegroundColor Yellow
            $DownloadSuccess = $false
        }
        
        if ($DownloadSuccess) {
            try {
                $ManifestSigUrl = "$MANIFEST_URL/manifest.sig"
                Invoke-WebRequest -Uri $ManifestSigUrl -OutFile $ManifestSigLocal -UseBasicParsing -ErrorAction Stop
                Write-Host "[OK] Downloaded manifest.sig" -ForegroundColor Green
            } catch {
                Write-Host "[WARN] Failed to download manifest.sig" -ForegroundColor Yellow
                Remove-Item -Path $ManifestJsonLocal -ErrorAction SilentlyContinue
                $DownloadSuccess = $false
            }
        }
        
        # If download failed, check for backup files
        if (-not $DownloadSuccess) {
            Write-Host "[WARN] Download failed. Checking for local backup files..." -ForegroundColor Yellow
            if ((Test-Path $ManifestJsonLocal) -and (Test-Path $ManifestSigLocal)) {
                Write-Host "[OK] Using local manifest files as fallback" -ForegroundColor Green
                return $true
            } else {
                Write-Host "[ERROR] No local manifest files available as backup" -ForegroundColor Red
                return $false
            }
        }
    }
    
    return $true
}

# Function to download a file with error handling
function Invoke-Download {
    param(
        [string]$Url,
        [string]$Destination,
        [string]$Description
    )
    
    try {
        Write-Host "Downloading $Description"
        $Dir = Split-Path -Parent $Destination
        if (-not (Test-Path $Dir)) {
            New-Item -ItemType Directory -Path $Dir -Force | Out-Null
        }
        Invoke-WebRequest -Uri $Url -OutFile $Destination -UseBasicParsing -ErrorAction Stop
        return $true
    } catch {
        Write-Host "[WARN] Artifact not found: $Description" -ForegroundColor Yellow
        Remove-Item -Path $Destination -ErrorAction SilentlyContinue
        return $false
    }
}

# Main script
Write-Host ""
Write-Host "========================================"
Write-Host "Building Elastic Artifact Repository"
Write-Host "Version: $Version"
Write-Host "========================================"
Write-Host ""

# Clean up old repository
if (Test-Path $ROOT) {
    Remove-Item -Path $ROOT -Recurse -Force
}

# Create directories
New-Item -ItemType Directory -Path $MANIFEST_DIR -Force | Out-Null

# Check and download Endpoint manifest files only when Endpoint artifacts are selected
if ($KeepEndpoints -or $KeepAll) {
    if (-not (Get-ManifestFiles -ManifestDir $MANIFEST_DIR)) {
        Write-Host "[ERROR] Unable to obtain manifest files" -ForegroundColor Red
        exit 1
    }
}

# Download the complete artifact inventory from the Elastic Artifacts API
$InventoryFile = Join-Path $ScriptDir "elastic-$Version-artifacts.json"
if (-not (Test-Path $InventoryFile)) {
    Write-Host "Downloading artifact inventory for Elastic $Version..."
    try {
        Invoke-WebRequest -Uri "$ARTIFACTS_API_BASE_URL/$Version" -OutFile $InventoryFile -UseBasicParsing -ErrorAction Stop
        Write-Host "[OK] Downloaded artifact inventory"
    } catch {
        Write-Host "[ERROR] Unable to download artifact inventory: $_" -ForegroundColor Red
        exit 1
    }
} else {
    Write-Host "[OK] Using artifact inventory $([System.IO.Path]::GetFileName($InventoryFile))"
}

$Inventory = Get-Content -Path $InventoryFile -Raw | ConvertFrom-Json
if ($Inventory.version.version -ne $Version) {
    Write-Host "[ERROR] Inventory file is for version $($Inventory.version.version), not $Version" -ForegroundColor Red
    exit 1
}
if (-not $Inventory.version.builds -or $Inventory.version.builds.Count -eq 0) {
    Write-Host "[ERROR] Artifact inventory contains no builds for version $Version" -ForegroundColor Red
    exit 1
}

$LatestBuild = $Inventory.version.builds[0]
Write-Host "Using build $($LatestBuild.build_id)"

$DownloadedPackages = 0
$FailedPackages = 0
$SeenUrls = @{}

foreach ($ProjectProperty in $LatestBuild.projects.PSObject.Properties) {
    $ProjectName = $ProjectProperty.Name
    $Packages = $ProjectProperty.Value.packages

    if (-not $Packages) {
        continue
    }

    $AdditionalProjectSelected = $false
    foreach ($AdditionalProject in $AdditionalProjects) {
        if ($ProjectName -ieq $AdditionalProject) {
            $AdditionalProjectSelected = $true
            break
        }
    }

    $IsFleetProject = $ProjectName -ieq "fleet-server"
    $IsAgentProject = $ProjectName -ieq "elastic-agent-package"

    if (-not $KeepAll) {
        $KeepProject = $AdditionalProjectSelected
        if ($KeepFleetServer -and $IsFleetProject) { $KeepProject = $true }

        if ($IsAgentProject -and $KeepAgents) {
            if ($ProjectName -ine "beats") {
                $KeepProject = $true
            }
        }

        if (-not $KeepProject) {
            continue
        }
    }

    foreach ($PackageProperty in $Packages.PSObject.Properties) {
        $Package = $PackageProperty.Value
        if ([string]::IsNullOrWhiteSpace($Package.url)) {
            continue
        }

        if ($ExcludeMacOS -and (Test-MacOSResource -Name "$($PackageProperty.Name) $($Package.url)")) {
            continue
        }

        if ($ExcludeLinuxArm64 -and
            $ProjectName -ieq "elastic-agent-package" -and
            "$($PackageProperty.Name) $($Package.url)" -match '(?i)linux-(arm64|aarch64)') {
            continue
        }

        if (-not $KeepAll -and
            $ProjectName -ieq "elastic-agent-package" -and
            -not $AdditionalProjectSelected) {
            $PlatformPattern = "linux-x86_64\.tar\.gz|windows-x86_64\.zip"
            if (-not $ExcludeLinuxArm64) {
                $PlatformPattern += "|linux-arm64\.tar\.gz"
            }
            if (-not $ExcludeMacOS) {
                $PlatformPattern += "|darwin-x86_64\.tar\.gz|darwin-aarch64\.tar\.gz"
            }
            $AgentFilename = "^elastic-agent-$([regex]::Escape($Version))-($PlatformPattern)$"
            if (-not $KeepAgents -or $PackageProperty.Name -notmatch $AgentFilename) {
                continue
            }
        }

        if ($SeenUrls.ContainsKey($Package.url)) {
            continue
        }
        $SeenUrls[$Package.url] = $true

        try {
            $ArtifactUri = [System.Uri]$Package.url
        } catch {
            Write-Host "[WARN] Invalid package URL: $($Package.url)" -ForegroundColor Yellow
            $FailedPackages++
            continue
        }

        $Marker = "/downloads/"
        $PathIndex = $ArtifactUri.AbsolutePath.IndexOf($Marker, [System.StringComparison]::OrdinalIgnoreCase)
        if ($PathIndex -ge 0) {
            $RelativePath = $ArtifactUri.AbsolutePath.Substring($PathIndex + $Marker.Length).TrimStart('/')
        } else {
            $RelativePath = $PackageProperty.Name
        }

        $Destination = Join-Path $ROOT (Join-Path "downloads" $RelativePath.Replace('/', '\'))
        if (Invoke-Download -Url $Package.url -Destination $Destination -Description "$ProjectName/$($PackageProperty.Name)") {
            $DownloadedPackages++
        } else {
            $FailedPackages++
        }
    }
}

Write-Host "[OK] Downloaded $DownloadedPackages packages from build $($LatestBuild.build_id)"
if ($FailedPackages -gt 0) {
    Write-Host "[WARN] $FailedPackages package downloads were unavailable" -ForegroundColor Yellow
}

# Endpoint Manifest
if ($KeepEndpoints -or $KeepAll) {
    $ManifestJsonLocal = Join-Path $ScriptDir "manifest.json"
    $ManifestSigLocal = Join-Path $ScriptDir "manifest.sig"

    if ((Test-Path $ManifestJsonLocal) -and (Test-Path $ManifestSigLocal)) {
        Copy-Item -Path $ManifestJsonLocal -Destination (Join-Path $MANIFEST_DIR "manifest.json") -Force
        Copy-Item -Path $ManifestSigLocal -Destination (Join-Path $MANIFEST_DIR "manifest.sig") -Force
        Write-Host "[OK] Copied manifest files to repository" -ForegroundColor Green
    } else {
        Write-Host "[ERROR] manifest.json or manifest.sig not found" -ForegroundColor Red
        exit 1
    }

    # Parse manifest and download endpoint artifacts
    $ManifestPath = Join-Path $MANIFEST_DIR "manifest.json"
    $Manifest = Get-Content -Path $ManifestPath -Raw | ConvertFrom-Json

    foreach ($Artifact in $Manifest.artifacts.PSObject.Properties) {
        $RelativeUrl = $Artifact.Value.relative_url
        if ($ExcludeMacOS -and (Test-MacOSResource -Name $RelativeUrl)) {
            continue
        }
        $TargetPath = Join-Path $ROOT $RelativeUrl
        $TargetDir = Split-Path -Parent $TargetPath

        New-Item -ItemType Directory -Path $TargetDir -Force | Out-Null

        $Url = "$ENDPOINT_BASE_URL$RelativeUrl"
        Invoke-Download -Url $Url -Destination $TargetPath -Description $RelativeUrl | Out-Null
    }
}

# Package List
$PackageListPath = Join-Path $ROOT "package-list.txt"
$RepositoryPrefix = $ROOT.TrimEnd('\') + '\'
$PackageList = Get-ChildItem -Path (Join-Path $ROOT "downloads") -File -Recurse |
    ForEach-Object { $_.FullName.Substring($RepositoryPrefix.Length).Replace('\', '/') } |
    Where-Object { $_ -notmatch '^downloads/endpoint/manifest/manifest\.(json|sig)$' } |
    Sort-Object
[System.IO.File]::WriteAllLines($PackageListPath, [string[]]$PackageList)
Write-Host "[OK] Package list written to $PackageListPath ($($PackageList.Count) artifacts)" -ForegroundColor Green

# Summary
Write-Host ""
Write-Host "========================================"
Write-Host "Artifact Repository Summary"
Write-Host "========================================"
Write-Host ""

Write-Host "Downloaded Products:"
Get-ChildItem -Path (Join-Path $ROOT "downloads") -Directory -ErrorAction SilentlyContinue | ForEach-Object { Write-Host "  $_" }

Write-Host ""
Write-Host "Total Files:"
@(Get-ChildItem -Path $ROOT -Recurse -File).Count

Write-Host ""
Write-Host "Repository Size:"
$Size = (Get-ChildItem -Path $ROOT -Recurse -File | Measure-Object -Property Length -Sum).Sum
$SizeGB = $Size / 1GB
Write-Host "  $([Math]::Round($SizeGB, 2)) GB"

# Optional Container Build
if ($BuildImage) {
    Write-Host ""
    Write-Host "========================================"
    Write-Host "Building Container Image"
    Write-Host "========================================"
    Write-Host ""
    
    $ImageBaseName = "docker.elastic.co/elastic/elastic-artifacts"
    $ImageName = "${ImageBaseName}:$Version"
    
    # Check for podman first, then docker
    $ContainerEngine = $null
    $ContainerCmd = $null
    
    if (Get-Command podman -ErrorAction SilentlyContinue) {
        $ContainerEngine = "podman"
        $ContainerCmd = "podman"
    } elseif (Get-Command docker -ErrorAction SilentlyContinue) {
        $ContainerEngine = "docker"
        $ContainerCmd = "docker"
    } else {
        Write-Host "[WARN] Podman or Docker not found. Skipping image build." -ForegroundColor Yellow
    }
    
    if ($ContainerCmd) {
        Write-Host "Using $ContainerEngine to build image..."
        & $ContainerCmd build --no-cache -t $ImageName $ScriptDir
        & $ContainerCmd images | Select-String $ImageBaseName
        
        if ($SHOULD_PUSH) {
            $RegistryImageName = "$REGISTRY/${ImageBaseName}:$Version"
            Write-Host ""
            Write-Host "Re-tagging image for registry: $RegistryImageName"
            & $ContainerCmd tag $ImageName $RegistryImageName
            & $ContainerCmd images | Select-String $ImageBaseName
            
            Write-Host ""
            Write-Host "========================================"
            Write-Host "Pushing Container Image"
            Write-Host "========================================"
            Write-Host ""
            & $ContainerCmd push $RegistryImageName
        } else {
            Write-Host ""
            Write-Host "Skipping push (local build only)" -ForegroundColor Green
        }
    }
}

# Display image information for kustomization
if ($BuildImage) {
    Write-Host ""
    Write-Host "========================================"
    Write-Host "Image Information for Kustomization"
    Write-Host "========================================"
    Write-Host ""
    Write-Host "Add this to your kustomization.yaml:" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "images:" -ForegroundColor Yellow
    Write-Host "  - name: $ImageBaseName" -ForegroundColor Yellow
    Write-Host "    newTag: $Version" -ForegroundColor Yellow
    Write-Host ""
}

Write-Host "Completed Successfully" -ForegroundColor Green
