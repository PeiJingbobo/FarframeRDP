# Farframe Tools Start menu and desktop shortcuts manual verification

## Scope

Verify that a per-user Farframe Tools installation is discoverable through
Windows Start search, creates a desktop shortcut, and makes both shortcuts
activate a useful application window.

## Prerequisites

- Windows 11 x64 with an unlocked current-user desktop.
- Farframe Tools 0.1.4 development MSI built from this branch.
- The current user can access Start search, the desktop, and the notification
  area without administrator privileges.

## Safe test data

No RDP endpoint, credential, certificate, or remote-session content is needed.
Screenshots should contain only non-sensitive Windows and Farframe Tools UI.

## Environment

- Install scope: current user.
- Start menu location: current user's Programs folder under `Farframe Tools`.
- Desktop location: current user's Desktop folder.
- Shortcut action: installed Agent with the `open` argument.

## Verification actions

1. Upgrade to or install Farframe Tools 0.1.4 without elevation.
   - Expected: installation completes and the Agent continues running normally.
2. Open Start and search for `Farframe Tools`.
   - Expected: one Farframe Tools application result appears with the product
     icon.
3. Select the Start search result while the Agent is already in the tray.
   - Expected: the existing custom window is shown and brought forward; no
     second Agent process is created.
4. Close the custom window so it returns to the tray, then double-click the
   desktop `Farframe Tools` shortcut.
   - Expected: the same existing window is shown and brought forward.
5. Exit Farframe Tools from its tray menu, then use each shortcut separately.
   - Expected: the first shortcut starts one Agent and opens its window; the
     second activates that instance without creating another process.
6. Verify touchpad gestures and RDP reconnect behavior once.
   - Expected: adding activation handling did not regress the channel, touchpad
     child, auto-exit setting, or reconnect relaunch task.
7. Uninstall Farframe Tools.
   - Expected: the Start menu folder, Start search result, desktop shortcut,
     installed files, Run entry, reconnect task, and shortcut registry markers
     are removed.

## Evidence to record

- Screenshot of the Start search result and desktop shortcut.
- Screenshot of the activated existing window.
- Agent process count before and after repeated shortcut launches.
- Pass/fail result for uninstall cleanup and one touchpad gesture.

## Cleanup and recovery

If a shortcut opens no visible window, use the notification-area icon to check
whether the Agent is still running. Reinstall the MSI to repair missing shortcut
components. Uninstall the development MSI when testing is complete.

## Current execution status

- macOS Rust unit tests: passed, 9/9, on 2026-08-25.
- Windows x64 Rust unit tests: passed, 10/10, on 2026-08-25.
- Windows C++ client build and self-contained Tools 0.1.4 MSI packaging: passed
  on 2026-08-25.
- MSI decompilation confirmed both per-user shortcut components, `open`
  arguments, product icons, working directory, feature membership, and Start
  menu folder removal metadata on 2026-08-25.
- Existing-window activation, stopped-Agent launch, and repeated-open
  single-instance checks passed in the Windows interactive user session on
  2026-08-25; the installed Agent and reconnect task were restored afterward.
- Operator acceptance: the installed Start menu entry and desktop shortcut were
  both reported as created successfully on 2026-08-25.
- Repeated graphical Start-search selection, touchpad regression, and uninstall
  cleanup acceptance: not yet recorded.

## Known limitations

- Windows Search indexing can take a short time immediately after installation;
  the Start menu shortcut should still be visible directly under All apps.
- Automated MSI inspection and filesystem checks do not replace selecting the
  search result in an unlocked graphical Windows session.
