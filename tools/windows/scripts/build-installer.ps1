[CmdletBinding()]
param(
    [ValidateSet("x64")]
    [string] $Architecture = "x64",
    [ValidatePattern("^[0-9]+\.[0-9]+\.[0-9]+$")]
    [string] $Version = "0.1.0",
    [string] $OutputDirectory
)

$ErrorActionPreference = "Stop"
$workspace = Split-Path -Parent $PSScriptRoot
$repositoryRoot = Split-Path -Parent $workspace
if ([string]::IsNullOrWhiteSpace($OutputDirectory)) {
    $OutputDirectory = Join-Path $workspace "dist\$Architecture"
}
$OutputDirectory = [System.IO.Path]::GetFullPath($OutputDirectory)

$cargo = Join-Path $env:USERPROFILE ".cargo\bin\cargo.exe"
if (-not (Test-Path -LiteralPath $cargo -PathType Leaf)) {
    throw "Pinned Rust toolchain is unavailable. Install Rustup before packaging."
}
$rustup = Join-Path $env:USERPROFILE ".cargo\bin\rustup.exe"
if (-not (Test-Path -LiteralPath $rustup -PathType Leaf)) {
    throw "Rustup is unavailable. Install Rustup before packaging."
}
$wixPath = Join-Path $repositoryRoot ".tools\wix-4.0.6\wix.exe"
if (-not (Test-Path -LiteralPath $wixPath -PathType Leaf)) {
    throw "WiX 4.0.6 CLI is unavailable at the repository-local tool path."
}
$wixVersion = (& $wixPath --version).Trim()
if ($wixVersion -notmatch '^4\.0\.6(?:\+|$)') {
    throw "Unexpected WiX version: $wixVersion"
}
$uiExtension = "WixToolset.UI.wixext/4.0.6"
$uiExtensionListEntry = "WixToolset.UI.wixext 4.0.6"
$installedExtensions = @(& $wixPath extension list -g)
if ($LASTEXITCODE -ne 0 -or $installedExtensions -notcontains $uiExtensionListEntry) {
    throw "Pinned WiX UI extension $uiExtension is unavailable. Run prepare-build-tools.ps1 before packaging."
}
$vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
if (-not (Test-Path -LiteralPath $vswhere -PathType Leaf)) {
    throw "Visual Studio locator is unavailable. Install the Desktop development with C++ workload."
}
$visualStudio = (& $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath).Trim()
if ([string]::IsNullOrWhiteSpace($visualStudio)) {
    throw "A Visual Studio C++ x64 toolchain is required to build the PTP probe."
}
$cmake = Join-Path $visualStudio "Common7\IDE\CommonExtensions\Microsoft\CMake\CMake\bin\cmake.exe"
if (-not (Test-Path -LiteralPath $cmake -PathType Leaf)) {
    throw "Visual Studio CMake is unavailable at the expected installation path."
}

Push-Location $workspace
try {
    $rustcVersion = (& $rustup run 1.98.0 rustc --version).Trim()
    if ($LASTEXITCODE -ne 0 -or $rustcVersion -notmatch '^rustc 1\.98\.0 ') {
        throw "Unexpected Rust compiler: $rustcVersion"
    }
    $metadata = & $cargo +1.98.0 metadata --no-deps --format-version 1 | ConvertFrom-Json
    if ($LASTEXITCODE -ne 0) { throw "Cargo metadata failed with exit code $LASTEXITCODE." }
    $bootstrapPackage = $metadata.packages | Where-Object { $_.name -eq "farframe-tools-bootstrap" }
    if ($null -eq $bootstrapPackage -or $bootstrapPackage.version -ne $Version) {
        throw "Package version $Version does not match the bootstrap crate version."
    }
    $agentPackage = $metadata.packages | Where-Object { $_.name -eq "farframe-tools-agent" }
    if ($null -eq $agentPackage -or $agentPackage.version -ne $Version) {
        throw "Package version $Version does not match the Tools agent crate version."
    }

    & $cargo +1.98.0 test --workspace --locked
    if ($LASTEXITCODE -ne 0) { throw "Cargo tests failed with exit code $LASTEXITCODE." }

    & $cargo +1.98.0 build --workspace --release --locked --target x86_64-pc-windows-msvc
    if ($LASTEXITCODE -ne 0) { throw "Cargo build failed with exit code $LASTEXITCODE." }

    $ptpSource = Join-Path $workspace "native\wininput-shim"
    $ptpBuild = Join-Path $ptpSource "build\windows-x64-release"
    & $cmake -S $ptpSource -B $ptpBuild -A x64 -DBUILD_TESTING=ON
    if ($LASTEXITCODE -ne 0) { throw "PTP probe CMake configure failed with exit code $LASTEXITCODE." }
    & $cmake --build $ptpBuild --config Release
    if ($LASTEXITCODE -ne 0) { throw "PTP probe build failed with exit code $LASTEXITCODE." }
    & $cmake --build $ptpBuild --config Release --target RUN_TESTS
    if ($LASTEXITCODE -ne 0) { throw "PTP probe tests failed with exit code $LASTEXITCODE." }

    $bootstrap = Join-Path $workspace "target\x86_64-pc-windows-msvc\release\farframe-tools-bootstrap.exe"
    if (-not (Test-Path -LiteralPath $bootstrap -PathType Leaf)) {
        throw "Expected bootstrap executable was not produced."
    }
    $agent = Join-Path $workspace "target\x86_64-pc-windows-msvc\release\farframe-tools-agent.exe"
    if (-not (Test-Path -LiteralPath $agent -PathType Leaf)) {
        throw "Expected Tools agent executable was not produced."
    }
    $ptpProbe = Join-Path $ptpBuild "Release\farframe-tools-ptp.exe"
    if (-not (Test-Path -LiteralPath $ptpProbe -PathType Leaf)) {
        throw "Expected PTP probe executable was not produced."
    }

    New-Item -ItemType Directory -Path $OutputDirectory -Force | Out-Null
    $existingCabinets = @(Get-ChildItem -LiteralPath $OutputDirectory -Filter "*.cab" -File)
    if ($existingCabinets.Count -ne 0) {
        throw "Output directory contains legacy external cabinets. Use an empty output directory or remove old build artifacts."
    }
    $msi = Join-Path $OutputDirectory "FarframeTools-$Version-windows-x64.msi"
    $packagingStage = Join-Path $OutputDirectory ".wix-staging-$([guid]::NewGuid())"
    New-Item -ItemType Directory -Path $packagingStage | Out-Null
    try {
        $stagedMsi = Join-Path $packagingStage ([System.IO.Path]::GetFileName($msi))
        & $wixPath build `
            (Join-Path $workspace "installer\Product.wxs") `
            -ext $uiExtension `
            -culture zh-CN `
            -arch x64 `
            -d "ToolsVersion=$Version" `
            -d "BootstrapExecutable=$bootstrap" `
            -d "AgentExecutable=$agent" `
            -d "PtpProbeExecutable=$ptpProbe" `
            -out $stagedMsi
        if ($LASTEXITCODE -ne 0) {
            throw "WiX packaging failed with exit code $LASTEXITCODE."
        }
        $externalCabinets = @(Get-ChildItem -LiteralPath $packagingStage -Filter "*.cab" -File)
        if ($externalCabinets.Count -ne 0) {
            throw "WiX produced an external cabinet; Farframe Tools must be a single-file MSI."
        }
        Move-Item -LiteralPath $stagedMsi -Destination $msi -Force
    }
    finally {
        Remove-Item -LiteralPath $packagingStage -Recurse -Force
    }

    $hash = (Get-FileHash -LiteralPath $msi -Algorithm SHA256).Hash.ToLowerInvariant()
    $manifest = [ordered]@{
        schemaVersion = 1
        product = "farframe-tools"
        version = $Version
        architecture = "x64"
        installer = [System.IO.Path]::GetFileName($msi)
        sha256 = $hash
        signature = "development-unsigned"
        capabilities = @("tools-dvc-control-plane")
        diagnostics = @("ptp-api-probe")
    }
    $manifestJson = $manifest | ConvertTo-Json -Depth 4
    $utf8WithoutBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText(
        (Join-Path $OutputDirectory "manifest.json"),
        $manifestJson,
        $utf8WithoutBom
    )
    Write-Host "Built self-contained installer $msi"
}
finally {
    Pop-Location
}
