# Farframe Tools RDP reconnect relaunch manual verification

## Scope

Verify that Farframe Tools starts again when an already signed-in Windows RDP
session reconnects after the Agent has exited. Also verify that install and
uninstall own the reconnect trigger without requiring administrator access.

## Prerequisites

- Windows 11 x64 with an unlocked, current-user interactive desktop.
- A development MSI built from the branch under test.
- Farframe RDP on a Mac capable of connecting to the disposable Windows test
  environment.
- The Windows test user may inspect current-user Task Scheduler entries and
  processes.

## Safe test data

Use a disposable Windows test account and a non-sensitive RDP session. Do not
record endpoints, usernames, credentials, certificates, or desktop content in
the evidence.

## Environment

- Install scope: current user under LocalAppData.
- Reconnect task: `Farframe Tools RDP Reconnect`.
- Trigger source: Terminal Services Local Session Manager Operational event 25.
- Expected launch delay after reconnection: approximately two seconds, subject
  to normal Windows Task Scheduler latency.

## Verification actions

1. Install the MSI without elevation and inspect the current user's scheduled
   tasks.
   - Expected: `Farframe Tools RDP Reconnect` exists.
   - Expected: it uses the current user's interactive token and least privilege.
   - Expected: its action starts the installed Agent with `ensure-running`; the
     executable path is stored without embedded quote characters.
2. On the Agent's Global Settings page, enable
   `当远程 RDP 断开时，自动退出客户端程序` and establish a Farframe RDP
   connection.
   - Expected: the Home page reports the RDP channel as connected and touchpad
     gestures are available.
3. Disconnect the RDP client without signing out or logging off Windows.
   - Expected: the established channel closes and the Agent, touchpad child,
     window, and tray icon exit.
   - Expected: the Windows user session remains signed in but disconnected.
4. Reconnect to the same existing Windows session without a new sign-in.
   - Expected: within a few seconds the scheduled task starts one Agent process,
     the tray icon returns, and the Agent reconnects its dynamic channel.
   - Expected: no console window appears.
5. Repeat step 4 while the Agent is already running.
   - Expected: `ensure-running` succeeds without starting a second Agent.
6. Uninstall Farframe Tools, then disconnect and reconnect the same session.
   - Expected: the reconnect task, Run entry, executables, and tray icon are
     absent; no Agent is started.

## Evidence to record

- Task Scheduler screenshots before and after uninstall, excluding account and
  machine identity.
- Process-list evidence after disconnect and after reconnect.
- Pass/fail result for same-session relaunch, single-instance behavior, absence
  of a console window, gesture recovery, and uninstall cleanup.

## Cleanup and recovery

If the MSI remains installed, restore the preferred auto-exit setting. If the
Agent does not return during a failed test, launch the installed Agent manually
from its LocalAppData installation directory. Uninstall the development MSI
when testing is complete.

## Current execution status

- macOS Rust unit tests: passed, 9/9, on 2026-08-25.
- Windows x64 Rust compile and unit tests: passed, 10/10, on 2026-08-25.
- Windows task XML registration, event subscription, interactive-token
  principal, exact action path, `ensure-running` argument, on-demand action,
  and unregister cleanup checks: passed on 2026-08-25.
- Windows interactive-token launch with the installed Agent stopped: passed on
  2026-08-25; one candidate Agent started, cleanup removed the test reconnect
  task, and the installed Agent was restored.
- Windows C++ touchpad client build and self-contained Tools 0.1.2 MSI
  packaging: passed on 2026-08-25; the generated manifest hash matched the MSI.
- Real RDP disconnect/reconnect, gesture recovery, MSI install, and MSI
  uninstall acceptance for this build: not yet run.

## Known limitations

- Event 25 is the documented implementation trigger verified against the
  target Windows 11 event log, but an on-demand task execution does not replace
  the real disconnect/reconnect acceptance sequence above.
- Windows policy can disable Task Scheduler or the Terminal Services
  Operational log; in that environment the current-user Run entry still covers
  a new sign-in, but same-session reconnect relaunch cannot be guaranteed.
