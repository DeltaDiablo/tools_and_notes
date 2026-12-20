<#
.DESCRIPTION
Uses Podman when available, otherwise Docker. Override with -ContainerEngine.
Images are flattened by default; use -FlattenImage:$false to retain layers.
Docker flattening cannot preserve declared volumes, a custom shell, or health checks.
#>
param(
    [string]$RepoToPush = "",
    [string]$ImageName = "elastic.co/package-registry/distribution",
    [string]$FullImageName,
    [string]$PushImageName,
    [string]$RegistryUsername,
    [System.Security.SecureString]$RegistryPassword,
    [Alias("SourceVersion")]
    [string]$Version,
    [Alias("ExactVersion", "ImageVersion")]
    [string]$NewImageVersion,
    [string]$VersionSuffix = "-slim",
    [string]$ContainerName = "elasticsearch-package-repository",
    [ValidateSet("Podman", "Docker")]
    [string]$ContainerEngine,
    [string]$SourceImage = "docker.elastic.co/package-registry/distribution:9.5.6",
    # [string]$SourceImage = "registry1.dso.mil/ironbank/elastic/package-registry/distribution:9.5.6",
    [int]$HostPort = 8080,
    [switch]$SkipContainer,
    [switch]$PushImage,
    [switch]$WaitForConfirmation = $true,
    [switch]$FlattenImage = $true,
    [int64]$MaxImageSizeBytes = 1073741824,
    [switch]$SkipTlsVerify
)

$ErrorActionPreference = "Stop"

if ([string]::IsNullOrWhiteSpace($ContainerEngine)) {
    if (Get-Command podman -ErrorAction SilentlyContinue) {
        $ContainerEngine = "Podman"
    }
    elseif (Get-Command docker -ErrorAction SilentlyContinue) {
        $ContainerEngine = "Docker"
    }
    else {
        throw "Neither Podman nor Docker is available on PATH."
    }
}
elseif (-not (Get-Command $ContainerEngine -ErrorAction SilentlyContinue)) {
    throw "$ContainerEngine is not installed or is not available on PATH."
}

if ($ContainerEngine -eq "Docker" -and $SkipTlsVerify) {
    throw "-SkipTlsVerify is only supported with Podman."
}

Write-Host "Using $ContainerEngine as the container engine."

if ($WaitForConfirmation) {
    $SourceImageInput = Read-Host "Source image to pull and use as Dockerfile base [$SourceImage]"
    if (-not [string]::IsNullOrWhiteSpace($SourceImageInput)) {
        $SourceImage = $SourceImageInput.Trim()
    }
}

$Source = Join-Path $PSScriptRoot "package-storage"
$Dest = Join-Path $PSScriptRoot "slim\package-storage"

Remove-Item $Dest -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force -Path $Source | Out-Null
New-Item -ItemType Directory -Force -Path $Dest | Out-Null

if ($SourceImage -notmatch '^(.+):([^:/]+)$') {
    throw "Could not determine the repository and version from source image '$SourceImage'."
}

$SourceRepository = $Matches[1]

if ([string]::IsNullOrWhiteSpace($Version)) {
    $Version = $Matches[2]
}
else {
    $SourceImage = "{0}:{1}" -f $SourceRepository, $Version
}

if ([string]::IsNullOrWhiteSpace($NewImageVersion)) {
    $NewImageVersion = "$Version$VersionSuffix"
}

if ($Version -notmatch '^[A-Za-z0-9_][A-Za-z0-9_.-]*$') {
    throw "Version '$Version' is not a valid container image tag."
}

if ($NewImageVersion -notmatch '^[A-Za-z0-9_][A-Za-z0-9_.-]*$') {
    throw "NewImageVersion '$NewImageVersion' is not a valid container image tag."
}

if (-not [string]::IsNullOrWhiteSpace($FullImageName)) {
    $ImageName = $FullImageName
}
else {
    $ImageName = "{0}:{1}" -f $ImageName, $NewImageVersion
}

if (-not [string]::IsNullOrWhiteSpace($RepoToPush)) {
    $RepoToPush = $RepoToPush.TrimEnd('/')
    $PushImage = $true
}

$SourceContainerName = "$ContainerName-package-source"

function Test-ContainerExists([string]$Name) {
    $Names = & $ContainerEngine ps --all --format '{{.Names}}'
    if ($LASTEXITCODE -ne 0) {
        throw "Could not list $ContainerEngine containers (exit code $LASTEXITCODE)."
    }
    return @($Names | Where-Object { $_ -ceq $Name }).Count -gt 0
}

$ImageInspection = & {
    $ErrorActionPreference = "Continue"
    $PSNativeCommandUseErrorActionPreference = $false
    & $ContainerEngine image inspect $SourceImage 2>&1
}
if ($LASTEXITCODE -eq 0) {
    Write-Host "Using local source package image $SourceImage."
}
elseif (($ImageInspection | Out-String) -match '(?i)image not known|no such image|image not found') {
    Write-Host "Local source package image not found; pulling with $ContainerEngine..."
    & $ContainerEngine pull $SourceImage
    if ($LASTEXITCODE -ne 0) {
        throw "$ContainerEngine pull failed with exit code $LASTEXITCODE."
    }
}
else {
    throw "Could not inspect source image '$SourceImage': $($ImageInspection | Out-String)"
}

if (Test-ContainerExists $SourceContainerName) {
    & $ContainerEngine rm --force $SourceContainerName
    if ($LASTEXITCODE -ne 0) {
        throw "Could not remove existing source container $SourceContainerName."
    }
}

$SourceContainerId = & $ContainerEngine create --name $SourceContainerName $SourceImage
if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($SourceContainerId)) {
    throw "$ContainerEngine could not create a source container for package extraction (exit code $LASTEXITCODE). See the container engine error above."
}

try {
    Write-Host "Copying package storage from the source container..."
    Remove-Item "$Source\*" -Recurse -Force -ErrorAction SilentlyContinue
    & $ContainerEngine cp "${SourceContainerName}:/packages/package-storage/." $Source
    if ($LASTEXITCODE -ne 0) {
        throw "Could not copy package storage from the source container."
    }
}
finally {
    & $ContainerEngine rm --force $SourceContainerName | Out-Null
}

$Packages = @{}

Get-ChildItem $Source -Recurse -File -Filter "*.zip" | ForEach-Object {

    if ($_.BaseName -match '^(.*)-(\d+\.\d+\.\d+)$') {

        $Package = $Matches[1]
        $Version = $Matches[2]

        if (-not $Packages.ContainsKey($Package)) {
            $Packages[$Package] = @()
        }

        $Packages[$Package] += [PSCustomObject]@{
            Version = $Version
            File = $_
        }
    }
}

foreach ($Package in $Packages.Keys) {

    $Latest = $Packages[$Package] |
        Sort-Object { [System.Version]$_.Version } |
        Select-Object -Last 1

    Write-Host "Keeping $Package -> $($Latest.Version)"

    Copy-Item $Latest.File.FullName -Destination $Dest

    $SigFile = "$($Latest.File.FullName).sig"

    if (Test-Path $SigFile) {
        Copy-Item $SigFile -Destination $Dest
    }
}

$PackageListPath = Join-Path $PSScriptRoot "slim\package-list.txt"
$PackageList = Get-ChildItem $Dest -File -Filter "*.zip" |
    ForEach-Object {
        if ($_.BaseName -match '^(.*)-(\d+\.\d+\.\d+)$') {
            "{0} {1}" -f $Matches[1], $Matches[2]
        }
    } |
    Sort-Object

[System.IO.File]::WriteAllLines($PackageListPath, $PackageList)
Write-Host "Package list written to $PackageListPath ($($PackageList.Count) packages)"

if ($SkipContainer) {
    Write-Host "Skipping $ContainerEngine build and container start."
    return
}

if ($WaitForConfirmation) {
    $ImageInput = Read-Host "Full image name [$ImageName]"
    if (-not [string]::IsNullOrWhiteSpace($ImageInput)) {
        $ImageName = $ImageInput.Trim()
    }

    $DefaultRepo = if ([string]::IsNullOrWhiteSpace($RepoToPush)) { "local only" } else { $RepoToPush }
    $RepoInput = Read-Host "Push repository (leave blank for local only) [$DefaultRepo]"
    if ($RepoInput.Trim().Length -gt 0) {
        $RepoToPush = $RepoInput.Trim().TrimEnd('/')
        $PushImage = $true
    }
    elseif ([string]::IsNullOrWhiteSpace($RepoToPush)) {
        $RepoToPush = ""
        $PushImage = $false
    }
    else {
        $PushImage = $true
    }

    if ($PushImage) {
        if ([string]::IsNullOrWhiteSpace($RegistryUsername)) {
            $RegistryUsername = Read-Host "Registry username"
        }
        if ($null -eq $RegistryPassword) {
            $RegistryPassword = Read-Host "Registry password" -AsSecureString
        }
    }

    $ContinueInput = Read-Host "Press Enter to build and start '$ImageName', or type 'n' to cancel"
    if ($ContinueInput.Trim().ToLowerInvariant() -eq "n") {
        Write-Host "Image creation cancelled." -ForegroundColor Yellow
        return
    }
}

Write-Host "Building $ContainerEngine image $ImageName..."
$BuildArguments = @(
    "build"
    "--build-arg", "SOURCE_IMAGE=$SourceImage"
    "--tag", $ImageName
)

if ($FlattenImage -and $ContainerEngine -eq "Podman") {
    $BuildArguments += "--squash-all"
    $BuildArguments += "--format"
    $BuildArguments += "docker"
    $BuildArguments += "--no-cache"
}

$BuildArguments += $PSScriptRoot
& $ContainerEngine @BuildArguments
if ($LASTEXITCODE -ne 0) {
    throw "$ContainerEngine image build failed with exit code $LASTEXITCODE."
}

if ($FlattenImage -and $ContainerEngine -eq "Docker") {
    $ImageConfigJson = & $ContainerEngine image inspect $ImageName --format '{{json .}}'
    if ($LASTEXITCODE -ne 0) {
        throw "Could not inspect image configuration for '$ImageName'."
    }
    $ImageDetails = $ImageConfigJson | ConvertFrom-Json
    $ImageConfig = $ImageDetails.Config
    if ($null -eq $ImageConfig -or [string]::IsNullOrWhiteSpace($ImageDetails.Os) -or
        [string]::IsNullOrWhiteSpace($ImageDetails.Architecture)) {
        throw "Image configuration for '$ImageName' is empty."
    }
    if (($null -ne $ImageConfig.Volumes -and @($ImageConfig.Volumes.PSObject.Properties).Count -gt 0) -or
        $null -ne $ImageConfig.Shell -or $ImageConfig.ArgsEscaped) {
        throw "Docker cannot safely flatten '$ImageName' because its configuration includes volumes, a custom shell, or Windows command escaping. Use Podman or -FlattenImage:`$false."
    }
    foreach ($Name in @("Hostname", "Domainname", "MacAddress", "NetworkDisabled", "AttachStdin", "AttachStdout", "AttachStderr", "Tty", "OpenStdin", "StdinOnce", "StopTimeout")) {
        if ($ImageConfig.$Name) {
            throw "Docker cannot safely flatten '$ImageName' because its configuration includes '$Name'. Use Podman or -FlattenImage:`$false."
        }
    }

    $Changes = @()
    foreach ($Entry in $ImageConfig.Env) {
        if ($Entry -match '[\r\n]') {
            throw "Docker cannot safely flatten an image with multiline environment variables."
        }
        $Escaped = $Entry.Replace('\', '\\').Replace('"', '\"').Replace('$', '\$')
        $Changes += "ENV `"$Escaped`""
    }
    foreach ($Property in $ImageConfig.Labels.PSObject.Properties) {
        if ($Property.Name -match '[\r\n=]' -or $Property.Value -match '[\r\n]') {
            throw "Docker cannot safely flatten an image with multiline or invalid labels."
        }
        $Entry = "$($Property.Name)=$($Property.Value)"
        $Escaped = $Entry.Replace('\', '\\').Replace('"', '\"').Replace('$', '\$')
        $Changes += "LABEL `"$Escaped`""
    }
    foreach ($Property in $ImageConfig.ExposedPorts.PSObject.Properties) {
        $Changes += "EXPOSE $($Property.Name)"
    }
    foreach ($Trigger in $ImageConfig.OnBuild) {
        $Changes += "ONBUILD $Trigger"
    }
    foreach ($Name in @("User", "WorkingDir", "StopSignal")) {
        $Value = $ImageConfig.$Name
        if (-not [string]::IsNullOrEmpty($Value)) {
            if ($Value -match '[\r\n]') {
                throw "Docker cannot safely flatten an image with a multiline $Name."
            }
            $Instruction = if ($Name -eq "WorkingDir") { "WORKDIR" } elseif ($Name -eq "StopSignal") { "STOPSIGNAL" } else { "USER" }
            if ($Name -eq "StopSignal") {
                if ($Value -notmatch '^[A-Za-z0-9_+-]+$') {
                    throw "Docker cannot safely flatten an image with stop signal '$Value'."
                }
                $Changes += "$Instruction $Value"
            }
            else {
                $Escaped = $Value.Replace('\', '\\').Replace('"', '\"').Replace('$', '\$')
                $Changes += "$Instruction `"$Escaped`""
            }
        }
    }
    foreach ($Name in @("Entrypoint", "Cmd")) {
        if ($null -ne $ImageConfig.$Name) {
            $Json = ConvertTo-Json -InputObject @($ImageConfig.$Name) -Compress
            $Changes += "$($Name.ToUpperInvariant()) $Json"
        }
    }
    if ($null -ne $ImageConfig.Healthcheck) {
        throw "Docker cannot safely flatten an image with a health check. Use Podman or -FlattenImage:`$false."
    }

    $FlattenContainerId = $null
    $FlattenId = [guid]::NewGuid().ToString("N")
    $ExportPath = Join-Path ([System.IO.Path]::GetTempPath()) "epr-$FlattenId.tar"
    $TemporaryImage = "epr-flatten:$FlattenId"
    $Imported = $false
    try {
        $CreatedContainer = & $ContainerEngine create $ImageName
        if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($CreatedContainer)) {
            throw "Could not create a container to flatten '$ImageName'."
        }
        $FlattenContainerId = $CreatedContainer.Trim()
        & $ContainerEngine export --output $ExportPath $FlattenContainerId
        if ($LASTEXITCODE -ne 0) {
            throw "Could not export the container for '$ImageName'."
        }
        $Platform = "$($ImageDetails.Os)/$($ImageDetails.Architecture)"
        if ($ImageDetails.Variant) {
            $Platform += "/$($ImageDetails.Variant)"
        }
        $ImportArguments = @("import", "--platform", $Platform)
        foreach ($Change in $Changes) {
            $ArgumentPassing = Get-Variable PSNativeCommandArgumentPassing -ValueOnly -ErrorAction SilentlyContinue
            if ($null -eq $ArgumentPassing -or $ArgumentPassing -eq "Legacy") {
                $Change = $Change.Replace('"', '\"')
            }
            $ImportArguments += @("--change", $Change)
        }
        $ImportArguments += @($ExportPath, $TemporaryImage)
        & $ContainerEngine @ImportArguments
        if ($LASTEXITCODE -ne 0) {
            throw "Could not import the flattened image '$ImageName'."
        }
        $Imported = $true
        $ImportedConfigJson = & $ContainerEngine image inspect $TemporaryImage --format '{{json .Config}}'
        if ($LASTEXITCODE -ne 0) {
            throw "Could not inspect the flattened image configuration."
        }
        $ImportedConfig = $ImportedConfigJson | ConvertFrom-Json
        if ($null -eq $ImportedConfig) {
            throw "Flattened image configuration is empty."
        }
        foreach ($Name in @("Env", "Entrypoint", "Cmd", "User", "WorkingDir", "StopSignal", "OnBuild")) {
            $OriginalValue = ConvertTo-Json -InputObject $ImageConfig.$Name -Compress
            $ImportedValue = ConvertTo-Json -InputObject $ImportedConfig.$Name -Compress
            if ($OriginalValue -cne $ImportedValue) {
                throw "Docker could not preserve image configuration '$Name' while flattening. Use Podman or -FlattenImage:`$false."
            }
        }
        foreach ($Name in @("Labels", "ExposedPorts")) {
            $OriginalProperties = @($ImageConfig.$Name.PSObject.Properties | Sort-Object Name)
            $ImportedProperties = @($ImportedConfig.$Name.PSObject.Properties | Sort-Object Name)
            if ($OriginalProperties.Count -ne $ImportedProperties.Count) {
                throw "Docker could not preserve image configuration '$Name' while flattening. Use Podman or -FlattenImage:`$false."
            }
            for ($Index = 0; $Index -lt $OriginalProperties.Count; $Index++) {
                if ($OriginalProperties[$Index].Name -cne $ImportedProperties[$Index].Name -or
                    (ConvertTo-Json -InputObject $OriginalProperties[$Index].Value -Compress) -cne
                    (ConvertTo-Json -InputObject $ImportedProperties[$Index].Value -Compress)) {
                    throw "Docker could not preserve image configuration '$Name' while flattening. Use Podman or -FlattenImage:`$false."
                }
            }
        }
        & $ContainerEngine tag $TemporaryImage $ImageName
        if ($LASTEXITCODE -ne 0) {
            throw "Could not tag the flattened image '$ImageName'."
        }
    }
    finally {
        if ($Imported) {
            & $ContainerEngine image rm $TemporaryImage | Out-Null
            if ($LASTEXITCODE -ne 0) {
                Write-Warning "Could not remove temporary image '$TemporaryImage'."
            }
        }
        if ($FlattenContainerId) {
            & $ContainerEngine rm --force $FlattenContainerId | Out-Null
            if ($LASTEXITCODE -ne 0) {
                Write-Warning "Could not remove temporary flattening container '$FlattenContainerId'."
            }
        }
        if (Test-Path -LiteralPath $ExportPath) {
            Remove-Item -LiteralPath $ExportPath -Force
        }
    }
}

if ($FlattenImage) {
    $ImageSizeOutput = & $ContainerEngine image inspect $ImageName --format "{{.Size}}"
    if ($LASTEXITCODE -ne 0 -or $ImageSizeOutput -notmatch '^\d+$') {
        throw "Could not determine image size for '$ImageName'."
    }
    $ImageSize = [int64]$ImageSizeOutput
    if ($ImageSize -gt $MaxImageSizeBytes) {
        throw "Flattened image '$ImageName' is $ImageSize bytes, exceeding the $MaxImageSizeBytes byte limit."
    }

    Write-Host "Verified flattened image size: $([Math]::Round($ImageSize / 1MB, 2)) MB"
}

if ($PushImage) {
    if ([string]::IsNullOrWhiteSpace($RepoToPush)) {
        Write-Host "No push repository specified; keeping image local only." -ForegroundColor Yellow
    }
    else {
        if ([string]::IsNullOrWhiteSpace($PushImageName)) {
            $PushImageName = "{0}/{1}" -f $RepoToPush.TrimEnd('/'), $ImageName.TrimStart('/')
        }
        else {
            $PushImageName = $PushImageName.Trim()
        }

        Write-Host "Tagging image for push: $PushImageName"
        & $ContainerEngine tag $ImageName $PushImageName
        if ($LASTEXITCODE -ne 0) {
            throw "$ContainerEngine image tagging failed with exit code $LASTEXITCODE."
        }

        if ([string]::IsNullOrWhiteSpace($RegistryUsername) -or $null -eq $RegistryPassword) {
            throw "RegistryUsername and RegistryPassword are required when pushing to '$RepoToPush'."
        }

        $RegistryHost = ($RepoToPush -split '/')[0]
        $Password = [System.Net.NetworkCredential]::new("", $RegistryPassword).Password
        $LoginArguments = @(
            "login"
            "--username", $RegistryUsername
            "--password-stdin"
        )
        if ($SkipTlsVerify) {
            $LoginArguments += "--tls-verify=false"
        }
        $LoginArguments += $RegistryHost

        Write-Host "Logging in to registry $RegistryHost..."
        $Password | & $ContainerEngine @LoginArguments
        if ($LASTEXITCODE -ne 0) {
            throw "$ContainerEngine registry login failed with exit code $LASTEXITCODE."
        }

        Write-Host "Pushing image $PushImageName..."
        $PushArguments = @("push")
        if ($SkipTlsVerify) {
            $PushArguments += "--tls-verify=false"
        }
        $PushArguments += $PushImageName
        & $ContainerEngine @PushArguments
        if ($LASTEXITCODE -ne 0) {
            throw "$ContainerEngine image push failed with exit code $LASTEXITCODE."
        }
    }
}

if (Test-ContainerExists $ContainerName) {
    Write-Host "Removing existing container $ContainerName..."
    & $ContainerEngine rm --force $ContainerName
    if ($LASTEXITCODE -ne 0) {
        throw "Could not remove existing container $ContainerName."
    }
}

while ($true) {
    $PortMappings = (& $ContainerEngine ps --all --format '{{.Ports}}') -join "`n"
    if ($PortMappings -notmatch "(?:^|[,: ])${HostPort}(?:->|/)") {
        break
    }

    Write-Warning "Host port $HostPort is already assigned to a container. Trying the next port."
    $HostPort++
}

Write-Host "Starting container $ContainerName on port $HostPort..."
$RunArguments = @("run", "--detach")
if ($ContainerEngine -eq "Podman") {
    $RunArguments += "--cgroups=disabled"
}
$RunArguments += @("--name", $ContainerName, "--publish", "${HostPort}:8080", $ImageName)
& $ContainerEngine @RunArguments
if ($LASTEXITCODE -ne 0) {
    throw "$ContainerEngine container start failed with exit code $LASTEXITCODE."
}

Write-Host "Elastic package repository is available at http://localhost:$HostPort"