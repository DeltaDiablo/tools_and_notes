# Elastic Artifact Repository (EAR)

## Overview

The Elastic Artifact Repository is a containerized nginx server that hosts Elastic artifacts for offline environments. It packages beat products, fleet server, and endpoint manifests into a single deployable image.

## What This Does

The artifact repository builder (available in Bash and PowerShell) will:

1. Download the version inventory from the Elastic Artifacts API
2. Download packages from the latest build across all Elastic projects
3. Organize the packages into a local repository structure
4. Download Endpoint artifacts and manifests
5. Optionally build a container image with nginx to serve these artifacts
6. Optionally push the container image to a registry

## Prerequisites

**For PowerShell version (recommended on Windows):**

- **PowerShell 5.0 or higher**
- **Docker or Podman** — for building and pushing images
- **Internet access** — to download from artifacts.elastic.co and artifacts.security.elastic.co

**For Bash version:**

- **Bash shell** (Linux/macOS or WSL on Windows)
- **curl** — for downloading artifacts
- **Docker or Podman** — for building and pushing images
- **PowerShell** — for manifest processing (runs as a subprocess)
- **Internet access** — to download from artifacts.elastic.co and artifacts.security.elastic.co

## Quick Start

### Initial Setup (One-time)

Run this once to set up both scripts:

```powershell
cd EAR
.\setup_EAR.ps1
```

The setup script prompts for the Elastic version (default `9.5.5`), downloads and builds the
EAR locally, and then asks whether to push the image to a registry. It also makes
`create-ear.sh` executable for Git Bash.

### Artifact Selection

The setup prompts default to the compact repository:

- Elastic Agent: `y`
- Endpoint: `y`
- Fleet Server: `n`
- Exclude Linux ARM64 Elastic Agent artifacts: `y`
- Exclude macOS resources: `y`
- Other projects: none

The default keeps the standard Linux x86_64 and Windows x86_64 packages under
`downloads/beats/elastic-agent/`. Linux ARM64 is excluded by default; its 9.5.5
archive is roughly 388 MiB, and excluding it keeps the repository below 1 GB while
retaining both common desktop/server platforms. To include Linux ARM64, answer `n`
to the exclusion prompt or pass `-ExcludeLinuxArm64 $false`. Keeping all three
architectures can exceed 1 GB, depending on the version.

Each build writes `repository/package-list.txt`, a sorted list of the artifact paths
that were successfully downloaded. It is served with the repository and excludes
the Endpoint manifest JSON and signature metadata.
When macOS exclusion is disabled, the Darwin x86_64 and aarch64 Agent packages are also included.

Enter a comma-separated list of additional API projects when prompted, such as
`elasticsearch,kibana,logstash`, or run with `-KeepAll` to include every project.

### Using PowerShell (Recommended on Windows)

```powershell
.\create-ear.ps1
```

Or with parameters (non-interactive):

```powershell
.\create-ear.ps1 -Version 9.5.2 -BuildImage $true -PushOption 1
```

### Using Bash (Git Bash or WSL)

```bash
./create-ear.sh
```

### Answer the Prompts

#### Version to Build

- **Default**: 9.5.2
- Enter your desired Elastic version or press Enter to use the default

#### Build Container Image

- **Default**: false
- Set to `true` if you want to build a Docker/Podman image
- Set to `false` if you only want to download artifacts without containerizing

#### Push Option (only shown if BUILD_IMAGE=true)

- **Option 1 (default)**: Don't push — builds locally only
- **Option 2**: Push to default registry (10.21.2.10:30003)
- **Option 3**: Push to custom registry — enter your registry URL

#### Manifest Files Prompt (if present locally)

- The script checks for `manifest.json` and `manifest.sig` in the script directory
- **By default, it automatically downloads the latest versions from Elastic** (default: true)
- If the download fails, it falls back to using the local files as a backup
- If local files don't exist, they're automatically downloaded
- This ensures you always have current endpoint security packages when possible

## PowerShell Script Parameters

The PowerShell version supports parameters for non-interactive mode:

```powershell
.\create-ear.ps1 -Version 9.5.2 -BuildImage $true -PushOption 1
```

| Parameter | Type | Default | Description |
| --------- | ---- | ------- | ----------- |
| `-Version` | string | 9.5.2 | Elastic version to build |
| `-BuildImage` | bool | $false | Whether to build the container image |
| `-PushOption` | int | 1 | Push destination (1=no push, 2=default registry, 3=custom) |
| `-KeepAgents` | bool | `$true` | Keep standard Elastic Agent packages |
| `-KeepEndpoints` | bool | `$true` | Keep Endpoint artifacts and manifests |
| `-KeepFleetServer` | bool | `$false` | Keep Fleet Server artifacts |
| `-ExcludeLinuxArm64` | bool | `$true` | Exclude the Linux ARM64 Elastic Agent package to reduce repository size |
| `-ExcludeMacOS` | bool | `$true` | Exclude macOS, Darwin, DMG, and Mach-O resources |
| `-AdditionalProjects` | string[] | none | Additional API project names to keep |
| `-KeepAll` | switch | off | Keep every API project returned by the inventory |

**Examples:**

```powershell
# Local development only
.\create-ear.ps1 -Version 9.5.2 -BuildImage $true -PushOption 1

# Build and push to default registry
.\create-ear.ps1 -Version 9.5.2 -BuildImage $true -PushOption 2

# Just download artifacts, no container build
.\create-ear.ps1 -Version 9.5.2 -BuildImage $false
```

Note: When using `-PushOption 3` (custom registry), you'll still be prompted to enter the registry URL interactively.

## Manifest Management

### Automatic Manifest Handling

The script intelligently manages Elastic endpoint security manifests with a "try new, fall back to old" strategy:

1. **First run**: If `manifest.json` and `manifest.sig` don't exist, they're automatically downloaded from `artifacts.security.elastic.co`
2. **Subsequent runs**: Downloads the latest manifest files by default
3. **Fallback protection**: If the download fails, uses existing local files as a backup
4. **Always safe**: You'll never lose the ability to build the repository if the download fails

### Manifest Refresh Behavior

When you run the script after the first time:

```text
Manifest files found in script directory
Refresh manifest files from Elastic? (true/false) [true]:
```

- Press Enter or type `true` (default) → Downloads latest manifest files from Elastic
  - If download succeeds → Uses new files
  - If download fails → Falls back to existing local files
- Type `false` → Skips download and uses existing local files

### Manual Manifest Updates

If you want to manually update the manifest files:

```bash
# Download the latest manifest
curl -O https://artifacts.security.elastic.co/downloads/endpoint/manifest/manifest.json
curl -O https://artifacts.security.elastic.co/downloads/endpoint/manifest/manifest.sig

# Then run the script again
./create-ear.sh
```

### Manifest Files

- **manifest.json** — Contains metadata for all endpoint security packages (checksums, URLs, encryption info)
- **manifest.sig** — Cryptographic signature for manifest.json (ensures integrity)

These files define what endpoint packages get downloaded for your artifact repository.

## Output

After running the script, you'll have:

```text
repository/
├── downloads/
│   ├── apm-server/
│   ├── beats/
│   ├── elasticsearch/
│   ├── endpoint/
│   ├── fleet-server/
│   ├── kibana/
│   ├── logstash/
│   └── <other Elastic projects from the API inventory>/
```

## File Descriptions

| File | Purpose |
| ---- | ------- |
| `setup.ps1` | One-time setup script to make both scripts executable |
| `create-ear.ps1` | **Recommended** — PowerShell version that downloads artifacts and builds/pushes the container |
| `create-ear.sh` | Bash version (for Git Bash, WSL, or Linux environments) |
| `Dockerfile` | Containerizes the artifact repository with nginx:1.31-alpine |
| `nginx.conf` | nginx configuration that serves the repository with directory listing enabled |
| `manifest.json` | Endpoint manifest file (auto-downloaded if missing, copied into the image) |
| `manifest.sig` | Endpoint manifest signature (auto-downloaded if missing) |

## Dockerfile Details

The Dockerfile uses:

- **Base Image**: `nginx:1.31-alpine` (lightweight, no external dependencies)
- **Port**: 8080
- **Content**: Serves the `repository/` directory with autoindexing enabled

This allows clients to:
 
- Access artifacts via HTTP: `http://container:8080/downloads/beats/elastic-agent/...`
- Browse available files with directory listing

## Script Options Explained

### No Push (Option 1)

Best for local development:

- Builds the image locally
- Image tagged as: `ironbank/nginx/elastic/elastic-artifacts:VERSION`
- No push to any registry
- Use `docker run` or `podman run` locally

Example:

```bash
docker run -p 8080:8080 ironbank/nginx/elastic/elastic-artifacts:9.5.2
```

### Push to Default Registry (Option 2)

For pushing to your default registry:

- Image re-tagged as: `10.21.2.10:30003/ironbank/nginx/elastic/elastic-artifacts:VERSION`
- Automatically pushed to the registry
- Requires docker/podman login to the registry

### Push to Custom Registry (Option 3)

For pushing to any registry:

- Specify your registry URL when prompted
- Image re-tagged with your registry
- Automatically pushed
- Requires docker/podman login to the registry

## Usage in Kubernetes

Once the image is pushed to a registry, you can deploy it as a service:

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: elastic-artifact-repo
spec:
  replicas: 1
  selector:
    matchLabels:
      app: elastic-artifact-repo
  template:
    metadata:
      labels:
        app: elastic-artifact-repo
    spec:
      containers:
      - name: nginx
        image: 10.21.2.10:30003/docker.elastic.co/elastic/elastic-artifacts:9.5.2
        ports:
        - containerPort: 8080
---
apiVersion: v1
kind: Service
metadata:
  name: elastic-artifact-repo
spec:
  selector:
    app: elastic-artifact-repo
  ports:
  - protocol: TCP
    port: 80
    targetPort: 8080
```

## Kustomization Integration

The script outputs image information in kustomization.yaml format for easy integration:

```yaml
images:
  - name: docker.elastic.co/elastic/elastic-artifacts
    newTag: 9.5.2
```

Just copy this into your `kustomization.yaml` file to reference the built image.

## Common Workflows

### Local Development Only

```bash
./create-ear.sh
# Answer: Version [9.5.2]: (press Enter)
# Answer: Build Container Image (true/false) [false]: true
# Answer: Select push option [1]: 1
```

Result: Local image available for `docker run`

### Build and Push to Your Registry

```bash
./create-ear.sh
# Answer: Version [9.5.2]: (press Enter)
# Answer: Build Container Image (true/false) [false]: true
# Answer: Select push option [1]: 3
# Enter custom registry URL: your-registry.com
```

### Just Download Artifacts (No Container)

```bash
./create-ear.sh
# Answer: Version [9.5.2]: (press Enter)
# Answer: Build Container Image (true/false) [false]: false
```

Result: `repository/` directory with all downloaded artifacts

## Troubleshooting

### Download Failures

- Check internet connectivity
- Verify the version exists on artifacts.elastic.co
- Some artifacts may not exist for all versions (warnings are normal)

### Docker/Podman Not Found

- Ensure Docker or Podman is installed and in PATH
- For Docker Desktop on Windows: Use WSL2 backend and run from WSL terminal

### Registry Push Failures

- Verify you're logged in: `docker login <registry-url>`
- Ensure the registry URL is correct and reachable
- Check network connectivity to the registry

### PowerShell Errors (on Windows)

- The script uses `powershell.exe` to parse manifest.json
- Ensure PowerShell is available in PATH
- Consider using WSL2 to avoid Windows-specific issues

## Environment Details

- **Complete Inventory Source**: https://artifacts-api.elastic.co/v1/versions/<version>
- **Package URLs**: URLs supplied by the selected latest API build
- **Endpoint Source**: artifacts.security.elastic.co
- **Products Included**: All projects and packages returned by the selected build
- **Elastic Agent architectures**: linux-x86_64 and windows-x86_64 by default; linux-arm64 is optional; Darwin packages are included only when macOS exclusion is disabled

## Notes

- The script uses `set -euo pipefail` to fail fast on errors
- Warnings about missing artifacts are normal (not all products exist for all versions)
- Directory size varies by version and architecture selection; the default excludes the Linux ARM64 Agent package to keep the 9.5.5 repository below 1 GB
- nginx autoindex is enabled for easy browsing of available artifacts
