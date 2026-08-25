# Farframe Tools Windows UI design manual verification

## Scope

Verify the first-version Farframe Tools Windows 11 client design in
`docs/desgin/windows-tools-ui.pen`. This handbook covers layout, content,
component states, and exported previews only; it does not validate application
implementation or runtime interaction.

## Prerequisites

- A pen.dev-compatible editor that can open `.pen` files.
- A display capable of viewing the frames at 100% zoom.
- No endpoint, credential, certificate, or account data is required.

## Safe test data

Use only the sample states included in the design: version `0.1.1`, connected,
waiting for Farframe RDP, enabled, and disabled.

## Environment

- Target visual environment: Windows 11 desktop.
- Canvas artifact: `docs/desgin/windows-tools-ui.pen`.
- Preview artifacts: `docs/desgin/previews/`.

## Verification actions

1. Open the `.pen` file and confirm these top-level screen frames exist:
   `01 - FarframeTools Home`, `02 - Global Settings`, and
   `03 - Virtual Touchpad`.
   - Expected: every screen is exactly 600 x 400 and has no scrollbars.
2. Inspect the custom title bar on all three screens.
   - Expected: the product icon and `Farframe Tools` label appear on the left,
     a visually quiet draggable area occupies the middle, and only a close
     button appears on the right.
3. Inspect the navigation on all three screens.
   - Expected: the labels are exactly `FarframeTools`, `全局设置`, and
     `虚拟触控板`; the selected tab changes per screen and remains readable
     without relying on color alone.
4. Inspect `01 - FarframeTools Home`.
   - Expected: version `0.1.1`, Tools Agent running state, Farframe RDP
     connection state, and the connected label are immediately visible.
5. Inspect `02 - Global Settings`.
   - Expected: the page shows the first connection-lifecycle setting,
     `当远程 RDP 断开时，自动退出客户端程序`, with a readable on/off
     toggle and explanatory text stating the behavior for both states.
6. Inspect `03 - Virtual Touchpad`.
   - Expected: Tools Agent connection is shown as waiting for Farframe RDP,
     while virtual touchpad capability is separately shown as enabled; the
     toggle, behavior explanation, and mouse/wheel scope note are visible.
7. Inspect reusable components and state variants.
   - Expected: normal and hover close buttons, normal/hover/selected navigation
     items, on/off toggles, status label, information card, page heading, and
     custom title bar components exist.
8. Compare each screen with its PNG in `docs/desgin/previews/`.
   - Expected: no clipped content, collapsed layout, missing icon, or overflow
     appears in the exported image.

## Evidence to record

- Editor screenshot showing all three named frames and their dimensions.
- Screenshot of the reusable component list.
- Pass/fail note for each numbered action.
- Any contrast, typography, or Windows 11 visual-fit concerns found in review.

## Cleanup and recovery

No runtime state is changed. Close the editor without modifying the design if
verification is read-only. If accidental edits occur, use the editor's undo
history before saving; do not discard unrelated repository work.

## Current execution status

- Automated canvas structure check: passed on 2026-08-25.
- Export generation: passed on 2026-08-25 at 2x scale.
- Visual inspection of all three exported frames: passed on 2026-08-25.
- Independent product review in a Windows 11 desktop context: not yet run.

## Known limitations

- Hover and toggle state variants are design components; runtime transitions
  are outside this design-only task.
- The mockup demonstrates connected and waiting states across screens, not a
  complete runtime state matrix.
