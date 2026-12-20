$ScriptUnderTest = Join-Path $PSScriptRoot "Create-EPR.ps1"

Describe "Create-EPR container engines" {
    BeforeEach {
        $TestDirectory = Join-Path $TestDrive ([guid]::NewGuid().ToString("N"))
        New-Item -ItemType Directory -Path $TestDirectory | Out-Null
        Copy-Item $ScriptUnderTest $TestDirectory
        $TestScript = Join-Path $TestDirectory "Create-EPR.ps1"
        $global:EngineCalls = New-Object System.Collections.ArrayList
        $global:FailExport = $false
        $global:ChangeImportedConfig = $false
        $global:MockPodman = $false
        $global:ExistingContainers = @()
        $global:FailContainerList = $false
        $global:ImageInspectError = $null
        $global:SourceCreateResult = "test-container"
        $global:SourceCreateExitCode = 0
        Mock Get-Command {
            if ($global:MockPodman) { return "podman" }
        } -ParameterFilter { $Name -eq "podman" }
        $global:ImageConfig = @{
            Env = @("PATH=/bin", "EXAMPLE=hello world")
            Entrypoint = @("/entrypoint", "--serve")
            Cmd = @("start")
            User = "1000"
            WorkingDir = "/app"
            StopSignal = "SIGTERM"
            Labels = @{ purpose = "test" }
            ExposedPorts = @{ "8080/tcp" = @{} }
            OnBuild = $null
            Volumes = $null
            Shell = $null
            ArgsEscaped = $false
            Healthcheck = $null
        }

        function global:docker {
            [void]$global:EngineCalls.Add(@("docker") + $args)
            $global:LASTEXITCODE = 0
            if ($args[0] -eq "image" -and $args[1] -eq "inspect" -and $global:ImageInspectError) {
                & $env:ComSpec /c "echo $global:ImageInspectError 1>&2 & exit /b 1"
                return
            }
            if ($args[0] -eq "image" -and $args[1] -eq "inspect" -and $args -contains "{{json .}}") {
                return (@{ Os = "linux"; Architecture = "amd64"; Config = $global:ImageConfig } | ConvertTo-Json -Depth 10 -Compress)
            }
            if ($args[0] -eq "image" -and $args[1] -eq "inspect" -and $args -contains "{{json .Config}}") {
                if ($global:ChangeImportedConfig) {
                    $global:ImageConfig.User = "root"
                }
                return ($global:ImageConfig | ConvertTo-Json -Depth 10 -Compress)
            }
            if ($args[0] -eq "image" -and $args[1] -eq "inspect" -and $args -contains "{{.Size}}") {
                return "100"
            }
            if ($args[0] -eq "ps" -and $args -contains "{{.Names}}") {
                if ($global:FailContainerList) {
                    $global:LASTEXITCODE = 1
                }
                else {
                    return $global:ExistingContainers
                }
            }
            if ($args[0] -eq "create") {
                if ($args -contains "--name") {
                    $global:LASTEXITCODE = $global:SourceCreateExitCode
                    return $global:SourceCreateResult
                }
                return "test-container"
            }
            if ($args[0] -eq "cp") {
                New-Item -ItemType File -Path (Join-Path $args[2] "example-1.0.0.zip") | Out-Null
            }
            if ($args[0] -eq "export" -and $global:FailExport) {
                $global:LASTEXITCODE = 1
            }
        }
    }

    AfterEach {
        Remove-Item Function:\docker -ErrorAction SilentlyContinue
        Remove-Item Function:\podman -ErrorAction SilentlyContinue
    }

    It "automatically uses Docker and flattens by default" {
        & $TestScript -WaitForConfirmation:$false
        @($global:EngineCalls | Where-Object { $_[1] -eq "export" }).Count | Should Be 1
        $Import = @($global:EngineCalls | Where-Object { $_[1] -eq "import" })[0]
        ($Import -contains "--platform") | Should Be $true
        ($Import -contains "linux/amd64") | Should Be $true
        @($Import | Where-Object { $_ -like "ENTRYPOINT *" }).Count | Should Be 1
        @($global:EngineCalls | Where-Object { $_[1] -eq "run" }).Count | Should Be 1
    }

    It "allows Docker builds without flattening" {
        & $TestScript -ContainerEngine Docker -FlattenImage:$false -WaitForConfirmation:$false
        @($global:EngineCalls | Where-Object { $_[1] -eq "export" }).Count | Should Be 0
        @($global:EngineCalls | Where-Object { $_[1] -eq "run" }).Count | Should Be 1
    }

    It "removes only containers with the exact source and service names" {
        $global:ExistingContainers = @(
            "elasticsearch-package-repository-package-source",
            "elasticsearch-package-repository",
            "elasticsearch-package-repository-other"
        )
        & $TestScript -ContainerEngine Docker -FlattenImage:$false -WaitForConfirmation:$false
        @($global:EngineCalls | Where-Object { $_[1] -eq "rm" -and $_[-1] -eq "elasticsearch-package-repository-package-source" }).Count | Should Be 2
        @($global:EngineCalls | Where-Object { $_[1] -eq "rm" -and $_[-1] -eq "elasticsearch-package-repository" }).Count | Should Be 1
        @($global:EngineCalls | Where-Object { $_[1] -eq "rm" -and $_[-1] -eq "elasticsearch-package-repository-other" }).Count | Should Be 0
    }

    It "does not mistake similarly named containers for existing targets" {
        $global:ExistingContainers = @("elasticsearch-package-repository-other", "elasticsearch-package-repository-package-source-other")
        & $TestScript -ContainerEngine Docker -FlattenImage:$false -WaitForConfirmation:$false
        @($global:EngineCalls | Where-Object { $_[1] -eq "rm" -and $_[-1] -eq "elasticsearch-package-repository-package-source" }).Count | Should Be 1
        @($global:EngineCalls | Where-Object { $_[1] -eq "rm" -and $_[-1] -eq "elasticsearch-package-repository" }).Count | Should Be 0
    }

    It "stops when container listing fails" {
        $global:FailContainerList = $true
        { & $TestScript -ContainerEngine Docker -SkipContainer -WaitForConfirmation:$false } | Should Throw "Could not list"
        @($global:EngineCalls | Where-Object { $_[1] -eq "create" }).Count | Should Be 0
    }

    It "pulls a missing source image even when a native command writes to stderr" {
        $global:ImageInspectError = "Error: No such image: missing"
        & $TestScript -ContainerEngine Docker -SkipContainer -WaitForConfirmation:$false
        @($global:EngineCalls | Where-Object { $_[1] -eq "pull" }).Count | Should Be 1
    }

    It "reports image inspection failures other than a missing image" {
        $global:ImageInspectError = "Error: engine unavailable"
        { & $TestScript -ContainerEngine Docker -SkipContainer -WaitForConfirmation:$false } | Should Throw "engine unavailable"
        @($global:EngineCalls | Where-Object { $_[1] -eq "pull" }).Count | Should Be 0
    }

    It "reports a failed source container creation without dereferencing empty output" {
        $global:SourceCreateExitCode = 125
        $global:SourceCreateResult = $null
        { & $TestScript -ContainerEngine Docker -SkipContainer -WaitForConfirmation:$false } | Should Throw "exit code 125"
        @($global:EngineCalls | Where-Object { $_[1] -eq "cp" }).Count | Should Be 0
    }

    It "rejects a successful source container creation with no ID" {
        $global:SourceCreateResult = " "
        { & $TestScript -ContainerEngine Docker -SkipContainer -WaitForConfirmation:$false } | Should Throw "could not create"
        @($global:EngineCalls | Where-Object { $_[1] -eq "cp" }).Count | Should Be 0
    }

    It "prefers Podman when both engines are present" {
        $global:MockPodman = $true
        function global:podman {
            [void]$global:EngineCalls.Add(@("podman") + $args)
            & docker @args
        }
        & $TestScript -WaitForConfirmation:$false
        $Build = @($global:EngineCalls | Where-Object { $_[0] -eq "podman" -and $_[1] -eq "build" })[0]
        ($Build -contains "--squash-all") | Should Be $true
        @($global:EngineCalls | Where-Object { $_[1] -eq "export" }).Count | Should Be 0
    }

    It "rejects Docker images with declared volumes before exporting" {
        $global:ImageConfig.Volumes = @{ "/data" = @{} }
        { & $TestScript -ContainerEngine Docker -WaitForConfirmation:$false } | Should Throw "includes volumes"
        @($global:EngineCalls | Where-Object { $_[1] -eq "export" }).Count | Should Be 0
    }

    It "cleans up and stops when export fails" {
        $global:FailExport = $true
        { & $TestScript -ContainerEngine Docker -WaitForConfirmation:$false } | Should Throw "Could not export"
        @($global:EngineCalls | Where-Object { $_[1] -eq "rm" -and $_ -contains "test-container" }).Count | Should Be 1
        @($global:EngineCalls | Where-Object { $_[1] -eq "run" }).Count | Should Be 0
    }

    It "does not replace the image if Docker changes its configuration" {
        $global:ChangeImportedConfig = $true
        { & $TestScript -ContainerEngine Docker -WaitForConfirmation:$false } | Should Throw "could not preserve image configuration"
        @($global:EngineCalls | Where-Object { $_[1] -eq "tag" }).Count | Should Be 0
        @($global:EngineCalls | Where-Object { $_[1] -eq "image" -and $_[2] -eq "rm" }).Count | Should Be 1
    }
}
