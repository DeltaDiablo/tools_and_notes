#!/bin/bash

set -euo pipefail

#default registry to push the image to
DEFAULT_REGISTRY="10.21.2.10:30003"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ARTIFACTS_API_BASE_URL="https://artifacts-api.elastic.co/v1/versions"

#get the version to build from the user or default to 9.5.5
read -p "Version to build [9.5.5]: " VERSION
VERSION="${VERSION:-9.5.5}"

VERSIONS_FILE="$(mktemp)"
trap 'rm -f "${VERSIONS_FILE}"' EXIT

if curl -fsSL "${ARTIFACTS_API_BASE_URL}" -o "${VERSIONS_FILE}.json"; then
    if command -v jq >/dev/null 2>&1; then
        jq -r '.versions[]' "${VERSIONS_FILE}.json" > "${VERSIONS_FILE}"
    elif command -v python3 >/dev/null 2>&1; then
        python3 -c 'import json,sys; print(*json.load(open(sys.argv[1])).get("versions", []), sep="\n")' "${VERSIONS_FILE}.json" > "${VERSIONS_FILE}"
    else
        rm -f "${VERSIONS_FILE}.json"
        echo "[WARN] jq or python3 is required to validate Elastic versions"
    fi
    rm -f "${VERSIONS_FILE}.json"
fi

if [ -s "${VERSIONS_FILE}" ]; then
    if ! grep -Fxq "${VERSION}" "${VERSIONS_FILE}"; then
        if [[ "${VERSION}" =~ ^([0-9]+\.[0-9]+)\. ]]; then
            SERIES="${BASH_REMATCH[1]}"
            SERIES_MATCHES="$(grep "^${SERIES//./\\.}\." "${VERSIONS_FILE}" | grep -v 'SNAPSHOT' || true)"
        else
            SERIES=""
            SERIES_MATCHES=""
        fi

        if [ -z "${SERIES_MATCHES}" ]; then
            SERIES_MATCHES="$(grep -v 'SNAPSHOT' "${VERSIONS_FILE}" || true)"
            if [ -z "${SERIES_MATCHES}" ]; then
                SERIES_MATCHES="$(cat "${VERSIONS_FILE}")"
            fi
        fi

        STABLE_SORTED="$(printf '%s\n' "${SERIES_MATCHES}" | sort -t. -k1,1n -k2,2n -k3,3n -r)"
        SNAPSHOT_SORTED="$(grep 'SNAPSHOT' "${VERSIONS_FILE}" | sort -t. -k1,1n -k2,2n -k3,3n -r || true)"
        if [ -n "${SERIES}" ]; then
            SERIES_SNAPSHOTS="$(printf '%s\n' "${SNAPSHOT_SORTED}" | grep "^${SERIES//./\\.}\." || true)"
            SORTED_CANDIDATES="${STABLE_SORTED}"
            if [ -n "${SERIES_SNAPSHOTS}" ]; then
                SORTED_CANDIDATES="${SORTED_CANDIDATES}"$'\n'"${SERIES_SNAPSHOTS}"
            fi
        else
            SORTED_CANDIDATES="${STABLE_SORTED}"$'\n'"${SNAPSHOT_SORTED}"
        fi
        mapfile -t CANDIDATES < <(printf '%s\n' "${SORTED_CANDIDATES}" | sed '/^$/d' | awk '!seen[$0]++')

        if [ "${#CANDIDATES[@]}" -gt 0 ]; then
            DEFAULT_VERSION="${CANDIDATES[0]}"
            echo
            echo "[WARN] Elastic version '${VERSION}' was not found."
            if [ -n "${SERIES}" ]; then
                echo "Available versions in the ${SERIES} series:"
            else
                echo "Available Elastic versions:"
            fi
            for I in "${!CANDIDATES[@]}"; do
                MARKER=""
                if [ "${CANDIDATES[$I]}" = "${DEFAULT_VERSION}" ]; then MARKER=" (highest)"; fi
                echo "  $((I + 1))) ${CANDIDATES[$I]}${MARKER}"
            done
            read -p "Select a version [1] or enter a version [${DEFAULT_VERSION}]: " VERSION_SELECTION
            VERSION_SELECTION="${VERSION_SELECTION:-1}"
            if [[ "${VERSION_SELECTION}" =~ ^[0-9]+$ ]] &&
               [ "${VERSION_SELECTION}" -ge 1 ] &&
               [ "${VERSION_SELECTION}" -le "${#CANDIDATES[@]}" ]; then
                VERSION="${CANDIDATES[$((VERSION_SELECTION - 1))]}"
            elif printf '%s\n' "${CANDIDATES[@]}" | grep -Fxq "${VERSION_SELECTION}"; then
                VERSION="${VERSION_SELECTION}"
            else
                echo "[WARN] Invalid selection. Using highest available version ${DEFAULT_VERSION}"
                VERSION="${DEFAULT_VERSION}"
            fi
            echo "[OK] Using Elastic version ${VERSION}"
        fi
    fi
fi

#ask if the user wants the build image to be built or not, default to false
read -p "Build Container Image (true/false) [false]: " BUILD_IMAGE
BUILD_IMAGE="${BUILD_IMAGE:-false}"

#ask where to push the image (or not push at all)
echo "Push options:"
echo "  1) Don't push (local development only)"
echo "  2) Push to default registry (${DEFAULT_REGISTRY})"
echo "  3) Push to custom registry"
read -p "Select push option [1]: " PUSH_OPTION
PUSH_OPTION="${PUSH_OPTION:-1}"

read -p "Keep Elastic Agent artifacts? (y/n) [y]: " KEEP_AGENTS
KEEP_AGENTS="${KEEP_AGENTS:-y}"

read -p "Keep Endpoint artifacts? (y/n) [y]: " KEEP_ENDPOINTS
KEEP_ENDPOINTS="${KEEP_ENDPOINTS:-y}"

read -p "Keep Fleet Server artifacts? (y/n) [n]: " KEEP_FLEET_SERVER
KEEP_FLEET_SERVER="${KEEP_FLEET_SERVER:-n}"

read -p "Exclude Linux ARM64 Elastic Agent artifacts? (y/n) [y]: " EXCLUDE_LINUX_ARM64
EXCLUDE_LINUX_ARM64="${EXCLUDE_LINUX_ARM64:-y}"

read -p "Exclude macOS resources? (y/n) [y]: " EXCLUDE_MACOS
EXCLUDE_MACOS="${EXCLUDE_MACOS:-y}"

read -p "Keep every project returned by the API? (y/n) [n]: " KEEP_ALL
KEEP_ALL="${KEEP_ALL:-n}"

ADDITIONAL_PROJECTS=""
if [ "${KEEP_ALL}" != "y" ]; then
    read -p "Additional projects to keep (comma-separated, blank for none): " ADDITIONAL_PROJECTS
fi

case "${PUSH_OPTION}" in
    1)
        SHOULD_PUSH="false"
        REGISTRY=""
        ;;
    2)
        SHOULD_PUSH="true"
        REGISTRY="${DEFAULT_REGISTRY}"
        ;;
    3)
        SHOULD_PUSH="true"
        read -p "Enter custom registry URL: " REGISTRY
        if [ -z "${REGISTRY}" ]; then
            echo "[ERROR] Custom registry URL cannot be empty"
            exit 1
        fi
        ;;
    *)
        echo "[ERROR] Invalid push option. Please select 1, 2, or 3."
        exit 1
        ;;
esac

ROOT="${SCRIPT_DIR}/repository"

ENDPOINT_DIR="${ROOT}/downloads/endpoint"
MANIFEST_DIR="${ENDPOINT_DIR}/manifest"

#
# Manifest Management
#
check_and_download_manifest() {
    local VERSION="$1"
    local MANIFEST_DIR="$2"
    local MANIFEST_JSON_LOCAL="manifest.json"
    local MANIFEST_SIG_LOCAL="manifest.sig"
    local MANIFEST_JSON_REPO="${MANIFEST_DIR}/manifest.json"
    local MANIFEST_SIG_REPO="${MANIFEST_DIR}/manifest.sig"
    local MANIFEST_URL="https://artifacts.security.elastic.co/downloads/endpoint/manifest"
    local DOWNLOAD_SUCCESS=0
    
    # Check if manifest files exist locally (in script directory)
    if [ -f "${MANIFEST_JSON_LOCAL}" ] && [ -f "${MANIFEST_SIG_LOCAL}" ]; then
        echo "Manifest files found in script directory"
        read -p "Refresh manifest files from Elastic? (true/false) [true]: " REFRESH_MANIFEST
        REFRESH_MANIFEST="${REFRESH_MANIFEST:-true}"
    else
        # If files don't exist, we need to download them
        REFRESH_MANIFEST="true"
        echo "Manifest files not found. Attempting to download from Elastic..."
    fi
    
    # Download manifest files if refresh is requested
    if [ "${REFRESH_MANIFEST}" = "true" ]; then
        echo "Downloading manifest files from Elastic..."
        
        if curl -f -L -o "${MANIFEST_JSON_LOCAL}" "${MANIFEST_URL}/manifest.json"; then
            echo "[OK] Downloaded manifest.json"
            DOWNLOAD_SUCCESS=1
        else
            echo "[WARN] Failed to download manifest.json"
            DOWNLOAD_SUCCESS=0
        fi
        
        if [ "${DOWNLOAD_SUCCESS}" = "1" ]; then
            if curl -f -L -o "${MANIFEST_SIG_LOCAL}" "${MANIFEST_URL}/manifest.sig"; then
                echo "[OK] Downloaded manifest.sig"
            else
                echo "[WARN] Failed to download manifest.sig"
                rm -f "${MANIFEST_JSON_LOCAL}"
                DOWNLOAD_SUCCESS=0
            fi
        fi
        
        # If download failed, check for backup files
        if [ "${DOWNLOAD_SUCCESS}" = "0" ]; then
            echo "[WARN] Download failed. Checking for local backup files..."
            if [ -f "${MANIFEST_JSON_LOCAL}" ] && [ -f "${MANIFEST_SIG_LOCAL}" ]; then
                echo "[OK] Using local manifest files as fallback"
                return 0
            else
                echo "[ERROR] No local manifest files available as backup"
                return 1
            fi
        fi
    fi
    
    return 0
}



echo "========================================"
echo "Building Elastic Artifact Repository"
echo "Version: ${VERSION}"
echo "========================================"

rm -rf "${ROOT}"
rm -f endpoint_urls.txt

mkdir -p "${MANIFEST_DIR}"

#
# Check and Download Manifest Files
#
if ! check_and_download_manifest "${VERSION}" "${MANIFEST_DIR}"; then
    echo "[ERROR] Unable to obtain manifest files"
    exit 1
fi

#
# Download Complete Artifact Inventory
#
INVENTORY_FILE="${SCRIPT_DIR}/elastic-${VERSION}-artifacts.json"

if [ ! -f "${INVENTORY_FILE}" ]; then
    echo "Downloading artifact inventory for Elastic ${VERSION}..."
    if ! curl -f -L \
        -o "${INVENTORY_FILE}" \
        "https://artifacts-api.elastic.co/v1/versions/${VERSION}"
    then
        echo "[ERROR] Unable to download artifact inventory"
        exit 1
    fi
else
    echo "[OK] Using artifact inventory $(basename "${INVENTORY_FILE}")"
fi

INVENTORY_WIN=$(cygpath -w "${INVENTORY_FILE}")

cat > complete_artifacts.ps1 <<'PS1'
$json = Get-Content $args[0] -Raw | ConvertFrom-Json
$version = $args[1]
$keepAgents = $args[2] -ieq "y"
$keepEndpoints = $args[3] -ieq "y"
$keepFleetServer = $args[4] -ieq "y"
$excludeLinuxArm64 = $args[5] -ieq "y"
$excludeMacOS = $args[6] -ieq "y"
$keepAll = $args[7] -ieq "y"
$additionalProjects = @($args[8].Split(',') | ForEach-Object { $_.Trim().ToLowerInvariant() } | Where-Object { $_ })

function Test-MacOSResource {
    param([string]$Name)
    return $Name -match '(?i)(darwin|macos|mac-os|mac_arm|mac-amd|macho|\.dmg($|[/?]))'
}

$build = $json.version.builds[0]
$seen = @{}

foreach ($project in $build.projects.PSObject.Properties) {
    if (-not $project.Value.packages) { continue }
    $projectName = $project.Name.ToLowerInvariant()
    $keepProject = $keepAll
    if ($projectName -ieq "elastic-agent-package") { $keepProject = $keepAgents }
    if ($projectName -ieq "fleet-server") { $keepProject = $keepFleetServer }
    if ($additionalProjects -contains $projectName) { $keepProject = $true }
    if (-not $keepProject) { continue }

    foreach ($package in $project.Value.packages.PSObject.Properties) {
        $url = $package.Value.url
        if ([string]::IsNullOrWhiteSpace($url) -or $seen.ContainsKey($url)) { continue }
        if ($excludeMacOS -and (Test-MacOSResource -Name "$($package.Name) $url")) { continue }
        if ($excludeLinuxArm64 -and $projectName -ieq "elastic-agent-package" -and "$($package.Name) $url" -match '(?i)linux-(arm64|aarch64)') { continue }

        if (-not $keepAll -and $projectName -ieq "elastic-agent-package" -and -not ($additionalProjects -contains $projectName)) {
            $platformPattern = 'linux-x86_64\.tar\.gz|windows-x86_64\.zip'
            if (-not $excludeLinuxArm64) { $platformPattern += '|linux-arm64\.tar\.gz' }
            $pattern = '^elastic-agent-' + [regex]::Escape($version) + '-(' + $platformPattern + ')$'
            if ($package.Name -notmatch $pattern) { continue }
        }
        $seen[$url] = $true
        $uri = [System.Uri]$url
        $marker = '/downloads/'
        $index = $uri.AbsolutePath.IndexOf($marker, [System.StringComparison]::OrdinalIgnoreCase)
        if ($index -ge 0) {
            $relative = $uri.AbsolutePath.Substring($index + $marker.Length).TrimStart('/')
        } else {
            $relative = $package.Name
        }
        Write-Output ($url + '|' + $relative)
    }
}
PS1

powershell.exe -NoProfile -File complete_artifacts.ps1 \
    "$INVENTORY_WIN" "$VERSION" "$KEEP_AGENTS" "$KEEP_ENDPOINTS" "$KEEP_FLEET_SERVER" "$EXCLUDE_LINUX_ARM64" "$EXCLUDE_MACOS" "$KEEP_ALL" "$ADDITIONAL_PROJECTS" \
    > complete_artifacts.txt
rm -f complete_artifacts.ps1

DOWNLOAD_COUNT=0
FAIL_COUNT=0
while IFS='|' read -r URL RELATIVE_PATH
do
    TARGET="${ROOT}/downloads/${RELATIVE_PATH}"
    mkdir -p "$(dirname "$TARGET")"
    echo "Downloading ${RELATIVE_PATH}"
    if curl -f -L -o "$TARGET" "$URL"; then
        DOWNLOAD_COUNT=$((DOWNLOAD_COUNT + 1))
    else
        rm -f "$TARGET"
        FAIL_COUNT=$((FAIL_COUNT + 1))
    fi
done < complete_artifacts.txt

rm -f complete_artifacts.txt
echo "[OK] Downloaded ${DOWNLOAD_COUNT} packages from build inventory"

#
# Endpoint Manifest
#
if [ "${KEEP_ENDPOINTS}" = "y" ] || [ "${KEEP_ALL}" = "y" ]; then
    if [ -f "manifest.json" ] && [ -f "manifest.sig" ]; then
        cp manifest.json "${MANIFEST_DIR}/manifest.json"
        cp manifest.sig  "${MANIFEST_DIR}/manifest.sig"
        echo "[OK] Copied manifest files to repository"
    else
        echo "[ERROR] manifest.json or manifest.sig not found"
        exit 1
    fi
fi

#
# Generate endpoint URL list
#
if [ "${KEEP_ENDPOINTS}" = "y" ] || [ "${KEEP_ALL}" = "y" ]; then
MANIFEST_WIN=$(cygpath -w "${MANIFEST_DIR}/manifest.json")

cat > endpoint_urls.ps1 <<'PS1'
$json = Get-Content $args[0] -Raw | ConvertFrom-Json
$excludeMacOS = $args[1] -ieq "y"
$json.artifacts.PSObject.Properties |
    Where-Object {
        $url = $_.Value.relative_url
        -not ($excludeMacOS -and $url -match '(?i)(darwin|macos|mac-os|mac_arm|mac-amd|macho|\.dmg($|[/?]))')
    } |
    ForEach-Object { $_.Value.relative_url } |
    Set-Content endpoint_urls.txt
PS1

powershell.exe -NoProfile -File endpoint_urls.ps1 "$MANIFEST_WIN" "$EXCLUDE_MACOS"
rm -f endpoint_urls.ps1

#
# Convert CRLF -> LF
#
sed -i 's/\r$//' endpoint_urls.txt

#
# Download Endpoint Artifacts
#
while IFS= read -r URL
do
    TARGET="${ROOT}${URL}"

    mkdir -p "$(dirname "$TARGET")"

    echo "Downloading ${URL}"

    curl -f -L \
        -o "$TARGET" \
        "https://artifacts.security.elastic.co${URL}"

done < endpoint_urls.txt
fi

#
# Cleanup
#
rm -f endpoint_urls.txt

#
# Generate package list
#
PACKAGE_LIST="${ROOT}/package-list.txt"
(
    cd "${ROOT}"
    find downloads -type f \
        ! -path 'downloads/endpoint/manifest/manifest.json' \
        ! -path 'downloads/endpoint/manifest/manifest.sig'
) | LC_ALL=C sort > "${PACKAGE_LIST}"
PACKAGE_COUNT=$(wc -l < "${PACKAGE_LIST}" | tr -d ' ')
echo "[OK] Package list written to ${PACKAGE_LIST} (${PACKAGE_COUNT} artifacts)"

#
# Summary
#
echo
echo "========================================"
echo "Artifact Repository Summary"
echo "========================================"

echo
echo "Downloaded Products:"
find "${ROOT}/downloads" -maxdepth 2 -type d | sort

echo
echo "Total Files:"
find "${ROOT}" -type f | wc -l

echo
echo "Repository Size:"
du -sh "${ROOT}"

#
# Optional Container Build
#
if [ "${BUILD_IMAGE}" = "true" ]
then

    echo
    echo "========================================"
    echo "Building Container Image"
    echo "========================================"

    IMAGE_BASE_NAME="docker.elastic.co/elastic/elastic-artifacts"
    IMAGE_NAME="${IMAGE_BASE_NAME}:${VERSION}"

    if command -v podman >/dev/null 2>&1
    then
        podman build --no-cache \
            -t ${IMAGE_NAME} ${SCRIPT_DIR}

        podman images | grep docker.elastic.co/elastic/elastic-artifacts

        if [ "${SHOULD_PUSH}" = "true" ]
        then
            #re-tag it with the repo its going into
            REGISTRY_IMAGE_NAME="${REGISTRY}/${IMAGE_BASE_NAME}:${VERSION}"
            podman tag ${IMAGE_NAME} ${REGISTRY_IMAGE_NAME}
            
            #inspect what you expect
            podman images | grep docker.elastic.co/elastic/elastic-artifacts
            
            echo
            echo "========================================"
            echo "Pushing Container Image"
            echo "========================================"
            podman push ${REGISTRY_IMAGE_NAME}
        else
            echo
            echo "Skipping push (local build only)"
        fi
    elif command -v docker >/dev/null 2>&1
    then
        docker build --no-cache \
            -t ${IMAGE_NAME} ${SCRIPT_DIR}

        docker images | grep docker.elastic.co/elastic/elastic-artifacts

        if [ "${SHOULD_PUSH}" = "true" ]
        then
            #re-tag it with the repo its going into
            REGISTRY_IMAGE_NAME="${REGISTRY}/${IMAGE_BASE_NAME}:${VERSION}"
            docker tag ${IMAGE_NAME} ${REGISTRY_IMAGE_NAME}
            
            #inspect what you expect
            docker images | grep docker.elastic.co/elastic/elastic-artifacts
            
            echo
            echo "========================================"
            echo "Pushing Container Image"
            echo "========================================"
            docker push ${REGISTRY_IMAGE_NAME}
        else
            echo
            echo "Skipping push (local build only)"
        fi

    else
        echo "[WARN] Podman or Docker not found. Skipping image build."
    fi

    echo
    echo "========================================"
    echo "Image Information for Kustomization"
    echo "========================================"
    echo
    echo "Add this to your kustomization.yaml:"
    echo
    echo "images:"
    echo "  - name: ${IMAGE_BASE_NAME}"
    echo "    newTag: ${VERSION}"
    echo
fi

echo
echo "Completed Successfully"