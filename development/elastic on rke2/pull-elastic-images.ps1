param(
    [string]$ImageList = (Join-Path $PSScriptRoot 'images.txt'),
    [string]$OutputDir = (Join-Path $PSScriptRoot 'image-bundle'),
    [switch]$Refresh
)
$ErrorActionPreference = 'Stop'
if (-not (Get-Command podman -ErrorAction SilentlyContinue)) { throw 'Podman CLI not found in PATH.' }
if (-not (Test-Path -LiteralPath $ImageList)) { throw "Image list missing: $ImageList" }
$images = @(Get-Content -LiteralPath $ImageList | ForEach-Object { ($_ -split '#',2)[0].Trim() } | Where-Object { $_ } | Select-Object -Unique)
if ($images.Count -eq 0) { throw 'No image references found. Add pinned images to images.txt.' }
foreach ($image in $images) {
    if ($image -notmatch '^[^\s]+(?:@sha256:[a-fA-F0-9]{64}|:[^/:\s]+)$' -or $image -match ':latest$') { throw "Use a fully qualified, pinned image reference: $image" }
}
New-Item -ItemType Directory -Force -Path $OutputDir | Out-Null
foreach ($image in $images) {
    Write-Host "Checking $image"
    & podman image exists $image 2>$null
    $exists = ($LASTEXITCODE -eq 0)
    if ($Refresh -or -not $exists) {
        & podman pull --arch amd64 $image
        if ($LASTEXITCODE -ne 0) { throw "Pull failed: $image" }
    } else { Write-Host 'Already local; skipping pull.' }
}
$archive = Join-Path $OutputDir 'elastic-images-amd64.tar'
if (Test-Path -LiteralPath $archive) { Remove-Item -LiteralPath $archive -Force }
Write-Host "Saving $($images.Count) images to $archive"
& podman save --multi-image-archive --format docker-archive --output $archive @images
if ($LASTEXITCODE -ne 0) { throw 'Image archive creation failed.' }
$hash = Get-FileHash -LiteralPath $archive -Algorithm SHA256
"$($hash.Hash)  $(Split-Path $archive -Leaf)" | Set-Content -Path (Join-Path $OutputDir 'SHA256SUMS.txt')
$images | Set-Content -Path (Join-Path $OutputDir 'images.txt')
Write-Host "DONE: $archive"
Write-Host "SHA256: $($hash.Hash)"
