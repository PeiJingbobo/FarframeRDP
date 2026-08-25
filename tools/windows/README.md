# Farframe Tools for Windows

This workspace provides the experimental Windows-side Farframe Tools package.
It installs a per-user Tools Agent and a child touchpad client. The Agent
negotiates the bounded `Farframe` dynamic virtual channel and forwards validated
two-contact frames to the client, which uses the Windows 11 synthetic
`PT_TOUCHPAD` API. It does not install a driver or require elevation.

The Agent executable, notification-area icon, custom window header, touchpad
client executable, and Installed Apps entry all use the multi-size Windows icon
generated from Farframe RDP's current macOS application icon source.

Installation writes a current-user Run entry, registers a current-user Task
Scheduler trigger, and starts the Agent. Every later interactive sign-in starts
it again automatically. If an RDP session reconnects without a new Windows
sign-in, the task reacts to Terminal Services Local Session Manager event 25
and runs the idempotent `ensure-running` action after a short delay. It leaves
an existing Agent untouched and starts one only when none is running. Uninstall
removes both startup registrations before deleting the executable. The Agent
uses the Windows GUI subsystem, so it does not own a console window. Instead it
remains visible as a notification-area icon: left-click opens a small status
window, closing that window hides it without stopping gestures, and the
right-click **Exit Farframe Tools** command performs a clean shutdown. The
600 x 400 status window uses a custom title bar and provides Home, Global
Settings, and Virtual Touchpad pages. Global Settings includes an
off-by-default, per-user option to
exit Farframe Tools after an established RDP channel disconnects; connection
attempt and handshake failures do not trigger it. When the option is off, the
Agent continues waiting in the system tray. The Virtual Touchpad switch starts
or stops only the synthetic touchpad child; standard mouse and wheel input
remain available. The switch is process-local in this first version and returns
to enabled after the Agent is restarted. The custom window is per-monitor DPI
aware and renders the 600 x 400 logical layout at the monitor's native pixel
density instead of relying on Windows bitmap scaling. This manual command
remains available for diagnostics:

```powershell
& "$env:LOCALAPPDATA\Farframe\Tools\farframe-tools-agent.exe" run
```

Double-clicking `farframe-tools-agent.exe` starts it as well, so a user who
explicitly exited from the tray can restore it without signing out. The MSI
also creates current-user Start menu and desktop shortcuts. Both use the
`open` action: they start the Agent when it is stopped, or activate the existing
custom window when the Agent is already resident in the notification area.

A successful handshake starts `farframe-tools-touchpad-client.exe` as a child
when Virtual Touchpad is enabled. Turning the switch off closes the child via
stdin EOF and turning it back on relaunches the child without reconnecting the
RDP session. `stop` asks the Agent to close the child cleanly before MSI removal:

```powershell
& "$env:LOCALAPPDATA\Farframe\Tools\farframe-tools-agent.exe" stop
```

## Development build

Prerequisites:

- Windows x64 build host with the Visual Studio x64 and ARM64 C++ tools;
- official Rustup 1.29.0;
- .NET SDK available to install the repository-local WiX tool;
- CMake 3.25+ and Visual Studio C++ x64/ARM64 tools (the script also discovers the
  CMake bundled with Visual Studio).

From `tools/windows` in PowerShell:

```powershell
.\scripts\prepare-build-tools.ps1
.\scripts\build-installer.ps1 -Architecture x64
.\scripts\build-installer.ps1 -Architecture arm64
```

The scripts pin Rust 1.98.0, its x64 and ARM64 MSVC targets, WiX 4.0.6 and the
WiX UI extension 4.0.6. Output is written under `dist/x64` or `dist/arm64` and
is ignored by Git. `manifest.json` binds the architecture, MSI name and
SHA-256. Development builds default to `development-unsigned` and must not
enter a Release build. The release workflow explicitly emits
`release-unsigned`; this means the package passed the release integrity gates,
not that it has an Authenticode signature.

The generated MSI installs both executables and `THIRD-PARTY-NOTICES.txt` for
the current user under LocalAppData and does not require administrator
elevation. Its payload cabinet is embedded, so the MSI is the only file that
must be transferred to Windows; `manifest.json` is a Mac-side integrity record
and is not required by Windows Installer. The workflow cross-compiles and
packages both x64 and ARM64 MSIs, but production Authenticode signing and
transactional updates remain later gates.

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
