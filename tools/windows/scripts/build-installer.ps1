[CmdletBinding()]
param(
    [ValidateSet("x64", "arm64")]
    [string] $Architecture = "x64",
    [ValidatePattern("^[0-9]+\.[0-9]+\.[0-9]+$")]
    [string] $Version = "0.1.4",
    [ValidateSet("development-unsigned", "release-unsigned")]
    [string] $Signature = "development-unsigned",
    [string] $OutputDirectory
)

$ErrorActionPreference = "Stop"
$workspace = Split-Path -Parent $PSScriptRoot
$repositoryRoot = Split-Path -Parent $workspace
if ([string]::IsNullOrWhiteSpace($OutputDirectory)) {
    $OutputDirectory = Join-Path $workspace "dist\$Architecture"
}
$OutputDirectory = [System.IO.Path]::GetFullPath($OutputDirectory)

$architectureSettings = @{
    x64 = @{
        RustTarget = "x86_64-pc-windows-msvc"
        CMakeArchitecture = "x64"
        WixArchitecture = "x64"
    }
    arm64 = @{
        RustTarget = "aarch64-pc-windows-msvc"
        CMakeArchitecture = "ARM64"
        WixArchitecture = "arm64"
    }
}
$settings = $architectureSettings[$Architecture]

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
Push-Location $workspace
try {
    $rustcVersion = (& $rustup run 1.98.0 rustc --version).Trim()
    if ($LASTEXITCODE -ne 0 -or $rustcVersion -notmatch '^rustc 1\.98\.0 ') {
        throw "Unexpected Rust compiler: $rustcVersion"
    }
    $metadata = & $cargo +1.98.0 metadata --no-deps --format-version 1 | ConvertFrom-Json
    if ($LASTEXITCODE -ne 0) { throw "Cargo metadata failed with exit code $LASTEXITCODE." }
    $agentPackage = $metadata.packages | Where-Object { $_.name -eq "farframe-tools-agent" }
    if ($null -eq $agentPackage -or $agentPackage.version -ne $Version) {
        throw "Package version $Version does not match the Tools agent crate version."
    }

    & $cargo +1.98.0 test --workspace --locked
    if ($LASTEXITCODE -ne 0) { throw "Cargo tests failed with exit code $LASTEXITCODE." }

    & $cargo +1.98.0 build `
        -p farframe-tools-agent `
        --release `
        --locked `
        --target $settings.RustTarget
    if ($LASTEXITCODE -ne 0) { throw "Cargo build failed with exit code $LASTEXITCODE." }
    $agent = Join-Path $workspace "target\$($settings.RustTarget)\release\farframe-tools-agent.exe"
    if (-not (Test-Path -LiteralPath $agent -PathType Leaf)) {
        throw "Expected Tools agent executable was not produced."
    }

    $cmakeCommand = Get-Command cmake.exe -ErrorAction SilentlyContinue
    $cmakeExecutable = if ($null -ne $cmakeCommand) { $cmakeCommand.Source } else { $null }
    if ([string]::IsNullOrWhiteSpace($cmakeExecutable)) {
        $visualStudioCMakePattern = Join-Path $env:ProgramFiles `
            "Microsoft Visual Studio\*\*\Common7\IDE\CommonExtensions\Microsoft\CMake\CMake\bin\cmake.exe"
        $bundledCMake = Get-ChildItem -Path $visualStudioCMakePattern -File -ErrorAction SilentlyContinue |
            Select-Object -First 1
        if ($null -ne $bundledCMake) {
            $cmakeExecutable = $bundledCMake.FullName
        }
    }
    if ([string]::IsNullOrWhiteSpace($cmakeExecutable)) {
        throw "CMake is unavailable. Install CMake 3.25 or newer before packaging."
    }
    $clientSource = Join-Path $workspace "native\touchpad-client"
    $clientBuild = Join-Path $workspace "target\native-touchpad-client-$Architecture"
    & $cmakeExecutable -S $clientSource -B $clientBuild -A $settings.CMakeArchitecture
    if ($LASTEXITCODE -ne 0) { throw "Touchpad client CMake configure failed with exit code $LASTEXITCODE." }
    & $cmakeExecutable --build $clientBuild --config Release
    if ($LASTEXITCODE -ne 0) { throw "Touchpad client build failed with exit code $LASTEXITCODE." }
    $touchpadClient = Join-Path $clientBuild "Release\farframe-tools-touchpad-client.exe"
    if (-not (Test-Path -LiteralPath $touchpadClient -PathType Leaf)) {
        throw "Expected touchpad client executable was not produced."
    }
    $thirdPartyNotices = Join-Path $workspace "THIRD-PARTY-NOTICES.txt"
    if (-not (Test-Path -LiteralPath $thirdPartyNotices -PathType Leaf)) {
        throw "Expected third-party notices file is unavailable."
    }
    $appIcon = Join-Path $workspace "assets\farframe-tools.ico"
    if (-not (Test-Path -LiteralPath $appIcon -PathType Leaf)) {
        throw "Expected Farframe Tools application icon is unavailable."
    }

    New-Item -ItemType Directory -Path $OutputDirectory -Force | Out-Null
    $existingCabinets = @(Get-ChildItem -LiteralPath $OutputDirectory -Filter "*.cab" -File)
    if ($existingCabinets.Count -ne 0) {
        throw "Output directory contains legacy external cabinets. Use an empty output directory or remove old build artifacts."
    }
    $msi = Join-Path $OutputDirectory "FarframeTools-$Version-windows-$Architecture.msi"
    $packagingStage = Join-Path $OutputDirectory ".wix-staging-$([guid]::NewGuid())"
    New-Item -ItemType Directory -Path $packagingStage | Out-Null
    try {
        $stagedMsi = Join-Path $packagingStage ([System.IO.Path]::GetFileName($msi))
        & $wixPath build `
            (Join-Path $workspace "installer\Product.wxs") `
            -ext $uiExtension `
            -culture zh-CN `
            -arch $settings.WixArchitecture `
            -d "ToolsVersion=$Version" `
            -d "AgentExecutable=$agent" `
            -d "TouchpadClientExecutable=$touchpadClient" `
            -d "ThirdPartyNotices=$thirdPartyNotices" `
            -d "AppIcon=$appIcon" `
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
    $checksum = "$msi.sha256"
    $checksumLine = "$hash  $([System.IO.Path]::GetFileName($msi))`n"
    $manifest = [ordered]@{
        schemaVersion = 1
        product = "farframe-tools"
        version = $Version
        architecture = $Architecture
        installer = [System.IO.Path]::GetFileName($msi)
        sha256 = $hash
        signature = $Signature
        capabilities = @("tools-dvc-control-plane", "touchpad-gesture-injection")
    }
    $manifestJson = $manifest | ConvertTo-Json -Depth 4
    $utf8WithoutBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText(
        (Join-Path $OutputDirectory "manifest.json"),
        $manifestJson,
        $utf8WithoutBom
    )
    [System.IO.File]::WriteAllText($checksum, $checksumLine, $utf8WithoutBom)
    Write-Host "Built self-contained installer $msi"
    Write-Host "Checksum $checksum"
}
finally {
    Pop-Location
}
