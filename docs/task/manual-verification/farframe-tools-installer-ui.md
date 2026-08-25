# Farframe Tools v1 installer and toolbar verification

## Scope

Verify the agent-only Windows package and the remote-window Tools menu's
clipboard and Finder actions. Confirm that packaging changes do not regress the
accepted standard-wheel/RDPEI trackpad implementation.

## Current execution status

- The prior MSI UI, embedded-cabinet and same-version development-upgrade flow
  passed on 2026-08-24.
- Corrected agent-only package based on accepted redesign ancestor `cae68e8`:
  14 accepted trackpad tests and 7 Tools integration tests passed on
  2026-08-25. The Rust workspace passed formatting, native and Windows-target
  checks, and 4 unit tests. Windows MSI build and manual validation remain
  pending.
- Synthetic PTP probe, bootstrap and virtual HID driver are absent by design.

## Prerequisites

1. An unlocked supported Mac running the candidate from this worktree.
2. A disposable Windows 11 x64 RDP test account.
3. File clipboard enabled from Mac to Windows.
4. No production data, endpoint, username or credential in evidence.

## Safe test data

Use only the generated development MSI and manifest. Do not place unrelated
files, credentials or personal content in the transfer destination.

## Actions and expected results

1. Build the Windows package from a clean checkout.
   - Rust tests pass.
   - Output contains one MSI and `manifest.json`, with no external `.cab`.
   - The MSI contains only `farframe-tools-agent.exe`.
2. Build and run Farframe from Xcode.
   - Existing trackpad settings and behavior remain present.
   - The remote toolbar contains a Tools menu.
3. Without a staged MSI, inspect the menu.
   - Installer actions are visibly unavailable.
4. Stage the generated MSI and relaunch.
   - “安装 Tools 工具” contains only clipboard-copy and Finder actions.
   - No drive mapping, reconnect, PTP or driver action appears.
5. Choose “复制到 Windows 剪贴板” and paste into a disposable Windows
   directory.
   - The single MSI transfers without reconnecting the session.
6. Choose “在‘访达’中打开安装包目录”.
   - Finder selects the validated MSI without changing the RDP session.
7. Run the MSI interactively.
   - Welcome and ready-to-install pages require explicit confirmation.
   - Cancel before Install writes no files.
   - Installation shows progress and a completion page that waits for Finish.
   - Installation needs no administrator elevation and installs the Agent under
     the current user's LocalAppData.
8. Run `farframe-tools-agent.exe --version` and `status`.
   - Both report the packaged version and generic `Farframe` channel identity;
     neither claims a PTP or driver capability.
9. Reinstall the same development version.
   - One installed-app entry remains; the newer build replaces the prior one.
10. Uninstall Farframe Tools.
    - Per-user files and installed-app entry are removed.
11. Reconnect with the same Farframe candidate and repeat scrolling plus one
    pinch-in/pinch-out pair.
    - Behavior matches the accepted trackpad baseline.

## Evidence to record

- Package command and SHA-256, not package contents.
- Xcode scheme/configuration and automated test summaries.
- Pass/fail/not-run for each action.
- Windows product/build family and architecture without identity.

## Cleanup and recovery

1. Stop the Agent before uninstalling.
2. Uninstall through Windows installed-app management.
3. Disconnect before deleting the locally staged package.
4. If uninstall fails, record the installer error before modifying the target;
   do not manually delete Windows Installer registry state.

## Known limitations

- Tools v1 is Windows x64 and development-unsigned.
- Release builds keep installer actions unavailable until real Authenticode
  trust verification is implemented.
- Dedicated installer-drive redirection remains removed; delivery uses file
  clipboard or Finder reveal only.
- Agent automatic startup, signing and transactional update/rollback remain
  later work.
