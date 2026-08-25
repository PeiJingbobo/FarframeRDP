# Farframe Tools Windows UI implementation manual verification

## Scope

Verify the first runtime implementation of the Farframe Tools Windows 11 UI,
including custom window chrome, tab navigation, live connection status, and the
Virtual Touchpad client switch.

## Prerequisites

- Windows 11 x64 with an unlocked interactive desktop.
- A current Farframe Tools development MSI built from this branch.
- Farframe RDP on a Mac capable of connecting to the Windows test host.
- No production endpoint, account, credential, or certificate data is needed.

## Safe test data

Use a disposable Windows test account and a non-sensitive remote session. Do
not record hostnames, usernames, certificates, or clipboard contents in the
evidence.

## Environment

- Install target: current user, under LocalAppData.
- UI entry point: left-click the Farframe Tools notification-area icon.
- Expected window content size: 600 x 400 logical pixels.

## Verification actions

1. Install the MSI and left-click the Farframe Tools tray icon.
   - Expected: a rounded light window opens without a native title bar.
   - Expected: a continuous 1-device-pixel blue-gray outline distinguishes the
     window edge from light desktop backgrounds.
   - Expected: the custom title bar contains product identity, a draggable
     middle area, and only a Close button.
2. Drag the custom title bar, then select each left navigation item.
   - Expected: the window moves; Home, Global Settings, and Virtual Touchpad
     pages open without clipping or scrolling; hover and selected states remain
     distinct.
   - Expected: at 125%, 150%, and 200% Windows display scaling, text and icons
     are rendered at native resolution without colored bitmap-scaling fringes.
3. Select Home before connecting Farframe RDP.
   - Expected: version and Tools Agent running state are visible, while the RDP
     connection status says it is waiting.
4. Connect Farframe RDP and reopen or observe the Home page.
   - Expected: the connection card and sidebar update to the connected/ready
     state without restarting Farframe Tools.
5. Select Virtual Touchpad while connected and turn its switch off.
   - Expected: the UI changes to disabled within one second and the child
     `farframe-tools-touchpad-client.exe` exits.
   - Expected: remote touchpad gestures stop, while ordinary mouse movement,
     clicks, and wheel input continue to work.
6. Turn Virtual Touchpad back on without disconnecting RDP.
   - Expected: the child executable relaunches, the UI reports enabled/running,
     and touchpad gestures resume.
7. Select Global Settings.
   - Expected: the Connection Lifecycle section displays an off-by-default
     `当远程 RDP 断开时，自动退出客户端程序` switch.
   - Expected: changing the switch persists across a complete Agent restart.
   - Expected: with the switch off, disconnecting an established RDP session
     leaves the Agent waiting in the tray.
   - Expected: with the switch on, disconnecting an established RDP session
     closes the touchpad child, Agent window, and tray icon; initial connection
     failures and handshake failures do not exit the Agent.
8. Select the title-bar Close button, then left-click the tray icon again.
   - Expected: Close hides the window without stopping the Agent or gestures;
     the tray icon reopens the same UI.
   - Expected: only the compact 32 x 32 logical-pixel close target responds;
     nearby title-bar space drags the window, while the close glyph size and
     position remain unchanged.
9. Right-click the tray icon and select `退出 Farframe Tools`, then launch the
   installed Agent again.
   - Expected: exit releases the touchpad child and removes the tray icon;
     relaunch restores the tray icon and waiting state.
10. Uninstall Farframe Tools and sign out/in once.
    - Expected: neither executable nor tray icon returns after uninstall.

## Evidence to record

- Screenshot of each tab in waiting and connected states, excluding sensitive
  desktop content.
- Screenshot of Virtual Touchpad enabled and disabled states.
- Process-list evidence that the touchpad child exits and relaunches with the
  switch while the Agent remains running.
- Pass/fail result for gesture, mouse, wheel, close/reopen, exit/relaunch, and
  uninstall/sign-in checks.

## Cleanup and recovery

Re-enable Virtual Touchpad before finishing if the MSI remains installed. If a
test leaves the Agent stopped, launch `farframe-tools-agent.exe` from its
LocalAppData installation directory. Uninstall the test MSI when verification
is complete.

## Current execution status

- Rust unit tests on macOS: passed, 9/9, on 2026-08-25.
- Windows x64 compile and Rust unit tests: passed, 10/10, on 2026-08-25.
- Windows C++ touchpad client build and self-contained MSI packaging: passed on
  2026-08-25.
- Automated Windows rendering capture for Home, Global Settings, Virtual
  Touchpad enabled, and Virtual Touchpad disabled: passed on 2026-08-25; all
  images had no clipping.
- Automated Windows 200% DPI rendering capture: passed on 2026-08-25 at 1200 x
  800 physical pixels for the 600 x 400 logical window; native-resolution text,
  the 1px outer outline, and compact close-button hover state were observed.
- Automated Global Settings persistence check: passed on 2026-08-25; the
  off-by-default switch wrote the current-user registry value, survived a full
  candidate Agent restart, and the pre-test registry state was restored.
- Human interactive gesture, child lifecycle, close/reopen, and uninstall
  acceptance: not yet run.

## Known limitations

- The Virtual Touchpad switch is process-local in this first version and resets
  to enabled when the Agent restarts.
- Icons are rendered with Windows system glyphs rather than bundled vector
  assets, so minor glyph differences can occur across Windows font revisions.
- A successful build and automated window capture do not prove gesture
  injection, lock/reconnect recovery, or uninstall behavior; the numbered
  interactive checks remain required.
