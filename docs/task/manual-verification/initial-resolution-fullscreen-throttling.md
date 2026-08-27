# Initial resolution and fullscreen throttling manual verification

## Scope

Verify that a fit-to-window RDP session negotiates its prepared window resolution during the initial connection and sends only one final display update when entering or leaving macOS full screen.

## Current status

Manual steps not run. Automated status: the full Xcode suite passed (178 tests, 0 failures), and the native ASan/UBSan bridge harness passed. Validation against a real Windows host and native macOS full-screen animation remains required.

## Prerequisites

- An unlocked macOS graphical session with Farframe built from this change.
- A non-production Windows test host that supports TLS/NLA and RDP display control.
- A test profile using `当前窗口` and `适应窗口`.
- Unified logging visible for Farframe's session category.

Use only operator-supplied local connection data. Do not record endpoints, usernames, certificates, or credentials in screenshots or this handbook.

## Procedure

1. Resize the previously used remote-session window to a distinctive non-default size, close it, and return to the connection library.
   - Expected: the saved window geometry remains available for the next session.
   - Evidence: record only the approximate local window dimensions, without connection data.
2. Start the test profile and observe logs from connection start through the first stable remote frame.
   - Expected: the first reported remote desktop size matches the prepared remote canvas in backing pixels instead of starting at `1024x768` and then changing.
   - Expected: display-control activation does not trigger a delayed retry for the unchanged initial viewport.
   - Evidence: retain a redacted log excerpt containing only desktop sizes and display-control events.
3. Enter macOS full screen and wait until its animation finishes.
   - Expected: intermediate animation sizes are not requested from Windows.
   - Expected: exactly one monitor-layout request represents the final full-screen canvas size.
   - Evidence: record the ordered, redacted size/request lines.
4. Exit macOS full screen and wait until its animation finishes.
   - Expected: intermediate animation sizes are not requested from Windows.
   - Expected: exactly one monitor-layout request represents the restored window canvas size.
   - Evidence: record the ordered, redacted size/request lines.
5. Drag-resize the window continuously, then release the pointer.
   - Expected: no requests are sent during live resize and one final request is sent after release.

## Cleanup and recovery

Disconnect normally and close the remote window. If a full-screen transition stalls, use the standard macOS full-screen control, then disconnect; do not force-quit unless normal controls are unavailable.

## Known limitations

- Real-host acceptance is required because unit tests cannot observe Windows shell relayout cost or macOS full-screen animation timing.
- Multi-display mode still requires a display-control monitor-layout message after channel activation because initial desktop width and height alone do not encode individual monitor origins.
