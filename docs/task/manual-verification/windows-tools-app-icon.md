# Farframe Tools application icon manual verification

## Scope

Verify that the current Farframe RDP macOS logo is consistently presented as
the Windows Farframe Tools application icon.

## Prerequisites

- Windows 11 x64 with an unlocked current-user desktop.
- Farframe Tools 0.1.3 development MSI built from this branch.
- Windows Explorer, the notification area, and Installed Apps are available.

## Safe test data

No endpoint, credential, certificate, or remote-session content is required.
Capture only Farframe Tools surfaces and non-sensitive Windows chrome.

## Environment

- Install scope: current user under LocalAppData.
- Shared icon source: the repository's current macOS AppIcon PNG.
- Windows icon asset: one ICO containing 16 through 256 pixel entries.

## Verification actions

1. Inspect the Tools 0.1.3 MSI in Windows Explorer and install it.
   - Expected: installation succeeds without elevation.
2. Inspect `farframe-tools-agent.exe` and
   `farframe-tools-touchpad-client.exe` in the installation directory.
   - Expected: both files display the Farframe RDP logo instead of the generic
     Windows executable icon.
   - Expected: the icon remains recognizable in Details, List, Medium, Large,
     and Extra Large icon views.
3. Inspect the notification-area icon and open the Agent window.
   - Expected: the tray uses the Farframe logo.
   - Expected: the custom title bar uses the same logo and remains sharp at
     100%, 150%, and 200% display scaling.
4. Open Windows Settings > Apps > Installed apps and locate Farframe Tools.
   - Expected: the Farframe logo is shown for the installed product.
5. Confirm the existing RDP reconnect and touchpad behavior.
   - Expected: icon resource loading does not prevent Agent startup, tray
     creation, RDP channel connection, or gesture injection.

## Evidence to record

- Screenshots of both executable icons, the tray icon, custom title bar, and
  Installed Apps entry.
- Pass/fail result at each tested display scale.
- Pass/fail result for Agent startup and one touchpad gesture.

## Cleanup and recovery

Uninstall the development MSI after testing if it should not remain installed.
If Windows Explorer temporarily shows a cached old icon, restart Explorer or
clear its icon cache before reporting an asset failure.

## Current execution status

- macOS Rust unit tests: passed, 9/9, on 2026-08-25.
- Windows x64 Rust unit tests: passed, 10/10, on 2026-08-25.
- Agent and touchpad client Windows resource compilation: passed on 2026-08-25.
- Icon-enabled Agent startup and tray creation in the Windows interactive user
  session: passed on 2026-08-25; the previously installed Agent and reconnect
  task were restored after the check.
- Extracted 32 pixel associated icons from both executables: passed and matched
  on 2026-08-25.
- MSI decompilation confirmed `ARPPRODUCTICON` and an embedded nine-size ICO;
  the extracted ICO exactly matched the source asset on 2026-08-25.
- Operator acceptance: the installed Windows application icon was reported as
  visually well adapted on 2026-08-25.
- Detailed Explorer view-size matrix, 100%/150%/200% scaling evidence, and
  uninstall icon-cache behavior: not yet recorded.

## Known limitations

- Windows Explorer caches icons aggressively, so an in-place upgrade may show
  an old icon until Explorer refreshes its cache.
- Automated resource extraction proves the icon is embedded and loadable, but
  does not replace visual inspection at each Windows scaling level.
