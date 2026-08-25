# Farframe Tools DVC handshake verification

## Scope

Verify the session-scoped Farframe dynamic virtual channel, bounded handshake,
macOS Tools status UI and reconnect cleanup without changing the accepted
standard-wheel/RDPEI trackpad behavior.

## Current execution status

- Earlier control-plane implementation passed isolated protocol and real RDP
  testing on 2026-08-24.
- Corrected integration from accepted redesign ancestor `cae68e8`: 14 accepted
  trackpad tests plus 7 Tools integration tests passed on 2026-08-25. Native
  bridge sanitizer tests and static-addin retention checks also passed.
- Real-session DVC and trackpad regression remains not run for this branch.
- Tools v1 negotiates zero optional capabilities and contains no PTP injector or
  kernel driver.

## Prerequisites

1. An unlocked supported Mac running the candidate from this worktree.
2. A disposable Windows 11 x64 test account in an active RDP desktop session.
3. The agent-only Farframe Tools MSI built from the same revision and installed
   for that interactive user.
4. No production endpoint, account name or credential in recorded evidence.

## Safe test data

The handshake contains only protocol version, Agent version and a zero
capability mask. Do not add identifiers, clipboard data or files to captures.

## Actions and expected results

1. Connect with Farframe while the experimental RDPEI application-gesture
   setting is in the previously accepted configuration.
   - Standard vertical, horizontal and diagonal scrolling still works.
   - The Tools menu initially shows `Tools 状态：未连接`.
2. Run `%LOCALAPPDATA%\Farframe\Tools\farframe-tools-agent.exe run` as the
   interactive Windows user.
   - The Agent prints `state=ready protocol=1.0 capabilities=0`.
   - The Tools menu shows `Tools 状态：已连接`.
3. Stop the Agent with Ctrl+C.
   - The menu returns to `Tools 状态：未连接`.
   - The RDP desktop, scrolling and RDPEI input remain usable.
4. Start the Agent again.
   - A fresh handshake succeeds once; no stale close changes the new state.
5. Disconnect Farframe while the Agent is running, then reconnect.
   - The old callback is invalidated during the gap.
   - The retrying Agent creates a new session channel and returns to connected.
6. Repeat standard scrolling and one pinch-in/pinch-out pair.
   - Behavior matches the accepted trackpad candidate with no new misrouting.
7. Close the remote window.
   - Session state and callbacks are discarded without crash or stuck input.

## Evidence to record

- Pass/fail/not-run for every action.
- Constant Agent state lines and redacted macOS channel lifecycle logs.
- Windows product/build family and architecture without identity.
- Candidate revision, build configuration and MSI SHA-256.

## Cleanup and recovery

1. Stop the manually launched Agent with Ctrl+C.
2. Disconnect the disposable session.
3. Uninstall the package if no further testing is planned.
4. If the Agent retries after disconnect, stop it before uninstalling and
   record only the numeric channel error.

## Known limitations

- Agent startup is manual for Tools v1.
- The package is x64 and development-unsigned.
- Passing the handshake does not add or prove any touch capability.
- Automatic startup and update/rollback behavior remain later tasks.
