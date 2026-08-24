# Farframe Tools installer and toolbar verification

## Scope

Verify the Tools bootstrap/Agent package and the remote-window Tools menu's
clipboard and Finder actions. This handbook does not claim that Precision
Touchpad input is implemented; DVC lifecycle verification has its own handbook.

## Current execution status

- Automated verification: passed on 2026-08-24 (138 Xcode tests plus the
  native bridge sanitizer harness)
- Windows installation verification: passed on 2026-08-24 using a disposable
  per-user installation; the rebuilt MSI install and uninstall both returned
  zero, and the installed bootstrap reported version 0.1.0 with PTP unavailable
- Self-contained MSI verification: passed on 2026-08-24. WiX decompilation
  reported `EmbedCab="yes"`; the MSI was copied by itself into a Windows user
  Downloads directory and installed with exit code zero without `cab1.cab`.
- Interactive completion-page verification: passed on 2026-08-24; the operator
  confirmed the installer remains usable after adding the explicit localized
  completion page.
- Interactive pre-install confirmation verification: passed on 2026-08-24; the
  operator confirmed the installer is usable after adding the localized
  welcome and ready-to-install confirmation flow.
- Installer UI database verification: passed on 2026-08-24. WiX decompilation
  contains localized welcome and ready-to-install confirmation pages,
  prepare/progress dialogs, a success-bound exit dialog and the explicit
  completion message. Silent installation remains compatible and returned
  zero after the confirmation pages were added.
- Same-version development upgrade verification: passed on 2026-08-24. Two
  separately built 0.1.0 packages installed with exit code zero; the second
  ProductCode replaced the first and only one installed-app entry remained.
- Real toolbar verification: the removed three-action menu and reconnect prompt
  were exercised on 2026-08-24. The replacement two-action menu still requires
  manual verification.
- File clipboard verification: pending.

## Prerequisites

- An unlocked supported macOS test machine running the development build.
- A disposable Windows 11 x64 test account reachable through a test RDP
  profile. Do not record its endpoint, username or credentials here.
- No production data is stored in the Farframe Tools test installation folder.

## Safe test data

Use only the generated Farframe Tools development MSI and its manifest. Do not
place credentials or unrelated files in the transfer destination.

## Actions and expected results

1. Build the Windows package with the repository packaging script.
   - The Rust tests pass.
   - Build into an empty output directory. The output contains one MSI and
     `manifest.json`; no external `.cab` is present.
   - The manifest identifies `development-unsigned` and the bounded Tools DVC
     control plane; it does not claim that PTP input is ready.
2. Launch Farframe directly from Xcode without a staged package.
   - The remote toolbar contains a Tools menu.
   - Installation is visibly unavailable and no installer drive is announced.
3. Stage the generated package and relaunch.
   - “安装 Tools 工具” exposes only clipboard copy and Finder actions.
   - No file-redirection, mounting or reconnect action is present.
4. Connect with clipboard files enabled in the Mac-to-Windows direction, choose
   “复制到 Windows 剪贴板”, open a disposable Windows folder and paste.
   - The MSI is transferred without reconnecting the RDP session.
   - No manifest, unrelated local file or clipboard content is exposed.
5. Choose “在‘访达’中打开安装包目录”.
   - Finder selects the validated MSI without modifying the RDP session.
6. Run the MSI as the interactive Windows user.
   - A welcome page appears before any installation begins.
   - Selecting “取消” and confirming cancellation leaves the installed-app
     state and installation directory unchanged.
   - Launching the MSI again and selecting “下一步” opens a ready-to-install
     page; files are written only after explicitly selecting “安装”.
   - A localized preparation/progress window remains visible while installing.
   - Installation completes without an elevation prompt.
   - A completion page states that Farframe Tools was installed and remains
     open until “完成” is selected; the installer does not silently disappear.
   - `farframe-tools-bootstrap.exe --version` reports the packaged version.
   - `farframe-tools-bootstrap.exe status` reports PTP unavailable and
     `ptp-route-unverified`.
   - `farframe-tools-agent.exe --version` reports the packaged version.
   - `farframe-tools-ptp.exe status` reports an API/create/destroy-only probe,
     `route=unverified` and `injection_performed=false`.
7. Rebuild and interactively install the same development version once more.
   - The install completes through the same progress/completion UI.
   - Windows installed-app management contains only one Farframe Tools entry;
     the same-version development rebuild replaces the preceding package.
8. Uninstall Farframe Tools using Windows installed-app management.
   - The per-user installation files are removed.
   - No process, synthetic device or active touch contact remains.

## Evidence to record

- Package build command and SHA-256 (not the package contents).
- Xcode scheme/configuration and automated test summaries.
- Pass/fail for each numbered action.
- Windows product/build family and architecture, without host or account data.

## Cleanup and recovery

- Disconnect the RDP session before deleting the local staged package.
- If MSI uninstall fails, record the installer error code before changing the
  test machine. Do not manually delete Windows Installer registry state.

## Known limitations

- This slice targets Windows x64 only.
- The development MSI is unsigned and must not be distributed as a release.
- Dedicated installer-drive redirection was removed after interoperability
  testing failed; this installer workflow supports file clipboard and Finder
  reveal only. The profile's independent user-selected folder redirection is
  outside this workflow and remains available.
- Release builds deliberately keep the installer entry unavailable until the
  MSI is signed and Farframe performs real Authenticode trust verification;
  a manifest signature label alone is not accepted.
- PTP input is outside this verification. The Tools DVC handshake is covered by
  `farframe-tools-dvc-handshake.md` and currently requires manual Agent launch.
