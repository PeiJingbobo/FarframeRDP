# Farframe Tools for Windows

This workspace provides the first Windows-side Farframe Tools package. It
installs one per-user Tools Agent that implements the bounded `Farframe`
dynamic virtual channel handshake. The Agent is a control-plane component; it
does not install a driver or provide input injection.

After installing, the first integration gate launches the Agent manually from
the interactive RDP user's terminal:

```powershell
& "$env:LOCALAPPDATA\Farframe\Tools\farframe-tools-agent.exe" run
```

A successful control-plane handshake prints
`state=ready protocol=1.0 capabilities=0`. Automatic startup is intentionally
deferred until disconnect and reconnect behavior passes real-session testing.

## Development build

Prerequisites:

- Windows x64;
- official Rustup 1.29.0;
- .NET SDK available to install the repository-local WiX tool.

From `tools/windows` in PowerShell:

```powershell
.\scripts\prepare-build-tools.ps1
.\scripts\build-installer.ps1
```

The scripts pin Rust 1.98.0, WiX 4.0.6 and the WiX UI extension 4.0.6. Output
is written under `dist/x64` and is ignored by Git. `manifest.json` binds the
MSI name and SHA-256 and marks this first package `development-unsigned`; it
must not enter a Release build.

The generated MSI installs for the current user under LocalAppData and does
not require administrator elevation. Its payload cabinet is embedded, so the
MSI is the only file that must be transferred to Windows; `manifest.json` is a
Mac-side integrity record and is not required by Windows Installer. Production
signing, ARM64 packaging, transactional updates and automatic Agent startup
remain later gates.

An interactive install first shows welcome and ready-to-install confirmation
pages. It writes to the system only after the user selects Install, then shows
progress and waits on an explicit completion page. The development package
permits rebuilding and reinstalling the same three-part version as a major
upgrade so local testing does not create duplicate installed-app entries.
Production packages must use monotonically increasing three-part versions and
review this development-only same-version upgrade policy before release.
