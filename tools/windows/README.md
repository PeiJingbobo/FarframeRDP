# Farframe Tools for Windows

This workspace provides the experimental Windows-side Farframe Tools package.
It installs a per-user Tools Agent and a child touchpad client. The Agent
negotiates the bounded `Farframe` dynamic virtual channel and forwards validated
two-contact frames to the client, which uses the Windows 11 synthetic
`PT_TOUCHPAD` API. It does not install a driver or require elevation.

Installation writes a current-user Run entry and starts the Agent. Every later
interactive sign-in starts it again automatically. The Agent uses the Windows
GUI subsystem, so it does not own a console window. Instead it remains visible
as a notification-area icon: left-click opens a small status window, closing
that window hides it without stopping gestures, and the right-click **Exit
Farframe Tools** command performs a clean shutdown. This manual command remains
available for diagnostics:

```powershell
& "$env:LOCALAPPDATA\Farframe\Tools\farframe-tools-agent.exe" run
```

Double-clicking `farframe-tools-agent.exe` starts it as well, so a user who
explicitly exited from the tray can restore it without signing out.

A successful handshake starts `farframe-tools-touchpad-client.exe` as a child.
`stop` asks the Agent to close the child cleanly before MSI removal:

```powershell
& "$env:LOCALAPPDATA\Farframe\Tools\farframe-tools-agent.exe" stop
```

## Development build

Prerequisites:

- Windows x64;
- official Rustup 1.29.0;
- .NET SDK available to install the repository-local WiX tool;
- CMake 3.25+ and Visual Studio C++ x64 tools (the script also discovers the
  CMake bundled with Visual Studio).

From `tools/windows` in PowerShell:

```powershell
.\scripts\prepare-build-tools.ps1
.\scripts\build-installer.ps1
```

The scripts pin Rust 1.98.0, WiX 4.0.6 and the WiX UI extension 4.0.6. Output
is written under `dist/x64` and is ignored by Git. `manifest.json` binds the
MSI name and SHA-256 and marks this first package `development-unsigned`; it
must not enter a Release build.

The generated MSI installs both executables and `THIRD-PARTY-NOTICES.txt` for
the current user under LocalAppData and does not require administrator
elevation. Its payload cabinet is embedded, so the MSI is the only file that
must be transferred to Windows; `manifest.json` is a Mac-side integrity record
and is not required by Windows Installer. Production signing, ARM64 packaging
and transactional updates remain later gates.

An interactive install first shows welcome and ready-to-install confirmation
pages. It writes to the system only after the user selects Install, then shows
progress and waits on an explicit completion page. Every payload change must
use a monotonically increasing three-part version. Windows Installer may retain
an old unversioned executable during a same-version reinstall even when the MSI
itself was rebuilt, so same-version upgrades are not enabled.

## Experimental boundary

The retained standalone PTP spike previously delivered smooth two-way pinch in
Edge and completed a 100-cycle observer run, but failed its lock/reconnect
lifecycle gate: after a lock during active input, ordinary applications stopped
responding even though injection APIs still reported success. Packaging this
route does not overturn that result. Do not describe it as supported until the
installed MSI passes the task-specific lock, reconnect and uninstall recovery
handbook on the target Windows build.
