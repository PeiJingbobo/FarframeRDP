[CmdletBinding()]
param()

$ErrorActionPreference = "Stop"
$workspace = Split-Path -Parent $PSScriptRoot
$repositoryRoot = Split-Path -Parent $workspace
$rustup = Join-Path $env:USERPROFILE ".cargo\bin\rustup.exe"
if (-not (Test-Path -LiteralPath $rustup -PathType Leaf)) {
    throw "Rustup 1.29.0 is required before preparing the pinned toolchain."
}
$rustupVersion = (& $rustup --version | Select-Object -First 1).Trim()
if ($rustupVersion -notmatch '^rustup 1\.29\.0 ') {
    throw "Unexpected Rustup version: $rustupVersion"
}

& $rustup toolchain install 1.98.0 --profile minimal
if ($LASTEXITCODE -ne 0) {
    throw "Rust 1.98.0 installation failed with exit code $LASTEXITCODE."
}
& $rustup target add `
    x86_64-pc-windows-msvc `
    aarch64-pc-windows-msvc `
    --toolchain 1.98.0
if ($LASTEXITCODE -ne 0) {
    throw "Pinned Windows Rust targets could not be installed (exit code $LASTEXITCODE)."
}

$wixDirectory = Join-Path $repositoryRoot ".tools\wix-4.0.6"
$wix = Join-Path $wixDirectory "wix.exe"
if (-not (Test-Path -LiteralPath $wix -PathType Leaf)) {
    New-Item -ItemType Directory -Path $wixDirectory -Force | Out-Null
    & dotnet tool install wix --tool-path $wixDirectory --version 4.0.6
    if ($LASTEXITCODE -ne 0) {
        throw "WiX 4.0.6 installation failed with exit code $LASTEXITCODE."
    }
}

$wixVersion = (& $wix --version).Trim()
if ($wixVersion -notmatch '^4\.0\.6(?:\+|$)') {
    throw "Unexpected WiX version: $wixVersion"
}

$uiExtension = "WixToolset.UI.wixext/4.0.6"
$uiExtensionListEntry = "WixToolset.UI.wixext 4.0.6"
$installedExtensions = @(& $wix extension list -g)
if ($LASTEXITCODE -ne 0 -or $installedExtensions -notcontains $uiExtensionListEntry) {
    & $wix extension add -g $uiExtension
    if ($LASTEXITCODE -ne 0) {
        throw "WiX UI extension 4.0.6 installation failed with exit code $LASTEXITCODE."
    }
}
$installedExtensions = @(& $wix extension list -g)
if ($LASTEXITCODE -ne 0 -or $installedExtensions -notcontains $uiExtensionListEntry) {
    throw "Pinned WiX UI extension $uiExtension is unavailable after installation."
}

Write-Host "Rust 1.98.0 with x64/ARM64 targets, WiX $wixVersion and $uiExtension are ready."
