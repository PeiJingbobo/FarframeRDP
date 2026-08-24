# Farframe Tools DVC handshake verification

## Scope

Verify the session-scoped Farframe dynamic virtual channel, bounded handshake,
macOS Tools status UI, and reconnect cleanup. This test does not send touchpad
reports and must not be recorded as PTP acceptance.

## Current execution status

- Cross-language protocol unit tests: passed on 2026-08-24.
- Native Bridge sanitizer harness: passed on 2026-08-24.
- Tools menu state unit test: passed on 2026-08-24.
- Windows x64 Agent tests and MSI build: passed on 2026-08-24.
- Real RDP handshake and lifecycle verification: passed on 2026-08-24 for
  Agent start, stop, restart, App termination and a fresh RDP reconnect.
- Visual inspection of the real Tools menu status: pending. Exact titles and
  state transitions are covered by the App unit test and live lifecycle logs,
  but the floating toolbar was not exposed to the automation accessibility
  tree during this run.

## Prerequisites

- An unlocked supported Mac running the build from this worktree.
- A disposable Windows 11 x64 test account in an active RDP desktop session.
- Farframe Tools 0.1.0 built from the same source and installed for that user.
- No production endpoints, account names or credentials may be recorded.

## Safe test data

This test exchanges only the constant protocol version, Agent version and a
zero capability mask. Do not add identifiers, clipboard contents or files to
the protocol capture.

## Actions and expected results

1. Connect to the disposable Windows desktop with Farframe.
   - The desktop session works normally.
   - The Tools menu initially shows `Tools 状态：未连接`.
2. In a Windows terminal owned by the interactive RDP user, run
   `%LOCALAPPDATA%\Farframe\Tools\farframe-tools-agent.exe run`.
   - The Agent prints `state=ready protocol=1.0 capabilities=0`.
   - The Tools menu shows
     `Tools 状态：已连接（Precision Touchpad 尚未就绪）`.
   - It never reports Precision Touchpad ready.
3. Stop the Agent with Ctrl+C.
   - The Tools menu returns to `Tools 状态：未连接`.
   - The RDP desktop remains connected and usable.
4. Start the Agent again.
   - A fresh handshake succeeds once; no duplicate ready state or stale close
     changes the current menu state.
5. Disconnect Farframe while the Agent is running, then reconnect the same test
   profile.
   - The old channel is invalidated and the menu is unavailable during the gap.
   - The retrying Agent creates a new channel in the reconnected session and the
     menu returns to connected-without-PTP.
6. Close the remote window.
   - The menu/session state is discarded and Farframe does not crash or retain
     the old DVC callback.

## Evidence to record

- Pass/fail for each numbered action.
- The two constant Agent state lines and redacted macOS Tools lifecycle logs.
- Windows product/build family and architecture, without host or user details.
- The tested App build configuration and MSI SHA-256.

## Cleanup and recovery

- Stop the manually launched Agent with Ctrl+C.
- Disconnect the disposable RDP session.
- Uninstall the development Tools package if no further testing is planned.
- If the Agent loops after disconnect, stop it before uninstalling and record
  the numeric channel error without recording machine details.

## Known limitations

- Agent startup is manual for this integration gate.
- The package is x64 and development-unsigned.
- The handshake intentionally negotiates zero PTP capabilities.
- Automatic startup, update, PTP report transport, contact cleanup and
  lock/unlock behavior remain outside this gate.
