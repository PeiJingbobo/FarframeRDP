# Farframe RDP v0.1.13 dynamic-resolution release verification

## Scope

Verify that v0.1.13 packages the prepared initial remote resolution and the single-update native full-screen transition behavior without weakening the existing release runtime and security constraints.

## Prerequisites

- The release tag is `v0.1.13` and exactly matches the Release `MARKETING_VERSION`.
- CI uses the repository-pinned Xcode, SDK, native dependencies, and packaging recipe.
- Real RDP acceptance uses only operator-supplied local, untracked test configuration. Do not record endpoints, credentials, account identifiers, or certificate material.

## Automated and release procedure

1. Run the full Xcode test suite and the native bridge sanitizer harness.
   - Expected: all tests pass with no sanitizer finding.
2. Run `scripts/validate-release-version.sh v0.1.13`.
   - Expected: the tag and Release build setting match.
3. Push the immutable annotated tag and wait for `Package Universal Release`.
   - Expected: both Windows Tools jobs and the Universal DMG publishing job succeed.
   - Expected: GitHub creates a non-draft, non-prerelease release with the DMG, Windows MSI files, and checksums.
4. Optional artifact verification, intentionally omitted for this delivery at the operator's request.
   - If later performed, download the published assets, verify every checksum, bundle version, Universal slices, strict signature, runtime dependencies, and absence of build paths.

## GUI and real-connection procedure

1. Install the published DMG outside DerivedData and start a fit-to-window test profile.
   - Expected: the first negotiated desktop size matches the prepared canvas instead of starting at `1024x768` and immediately resizing.
2. Enter and leave native macOS full screen while recording redacted display-control logs.
   - Expected: each completed transition produces exactly one final monitor-layout request and no intermediate animation sizes.
3. Continuously resize the normal window and release the pointer.
   - Expected: resizing is deferred during live resize and one final request is submitted afterward.

## Evidence to record

- Test commands and results, the GitHub Actions run URL, Release URL, and asset names.
- Redacted resolution/display-control log ordering from the real Windows test.
- Each manual step marked passed, failed, or not executed.

## Cleanup and recovery

Disconnect normally, unmount the DMG, and remove only the temporary installed copy and downloaded artifacts. Never move or overwrite the published tag; fix a release defect with a new patch version.

## Current status

- Implementation commit: `ff6dda6`.
- Release commit and tag: `1465651` / `v0.1.13`.
- Full Xcode suite: passed, 178 tests and 0 failures.
- Native ASan/UBSan bridge harness: passed.
- GitHub Actions: passed, run <https://github.com/PeiJingbobo/FarframeRDP/actions/runs/33031264663>.
  - Windows Tools x64 and ARM64 jobs passed.
  - Universal DMG packaging, release-candidate upload, and GitHub Release publishing passed.
- GitHub Release: <https://github.com/PeiJingbobo/FarframeRDP/releases/tag/v0.1.13>, published as neither draft nor prerelease.
  - Uploaded assets: Universal DMG and checksum, Windows x64 MSI and checksum, and Windows ARM64 MSI and checksum.
- Local DMG packaging and downloaded-artifact verification: not run, per operator request.
- Installed-app GUI checks, native full-screen behavior, and real Windows TLS/NLA acceptance: not run.

## Known limitations

- Automated tests do not measure Windows shell relayout cost or macOS native full-screen animation timing.
- Multi-display mode still requires a monitor-layout message after display-control activation because initial width and height do not encode monitor origins.
