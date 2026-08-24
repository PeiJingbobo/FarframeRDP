# Farframe Tools for Windows

This workspace is the PTP-only Farframe Tools product path. RDPEI and semantic
gesture mapping are not implemented here.

The current slice provides a per-user bootstrap installer, a user-session Tools
Agent, an honest capability status and a diagnostic PTP API probe. The Agent
implements only the bounded `Farframe` dynamic virtual channel handshake. The
probe performs API discovery and create/destroy only; it never injects input.
The bootstrap reports `ptp-route-unverified` until application and lifecycle
gates pass.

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

- Windows 11 x64 with a supported Visual Studio C++ toolchain;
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
signing, ARM64 packaging, transactional updates, automatic Agent startup and
the PTP realtime input path remain later gates.

After installation, the diagnostic probe can be run without injecting input:

```powershell
& "$env:LOCALAPPDATA\Farframe\Tools\farframe-tools-ptp.exe" status
& "$env:LOCALAPPDATA\Farframe\Tools\farframe-tools-ptp.exe" lifecycle --iterations 1000 --yes
```

Both commands continue to report the end-to-end route as unassessed. A
successful probe must not be interpreted as Precision Touchpad readiness.

An interactive install first shows welcome and ready-to-install confirmation
pages. It writes to the system only after the user selects Install, then shows
progress and waits on an explicit completion page. The development package
permits rebuilding and reinstalling the same three-part version as a major
upgrade so local testing does not create duplicate installed-app entries.
Production packages must use monotonically increasing three-part versions and
review this development-only same-version upgrade policy before release.
