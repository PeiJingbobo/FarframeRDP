# ADR 002: PTP-only Tools installation bootstrap

- Status: amended after RDPDR interoperability testing
- Date: 2026-08-24

## Context

Farframe's virtual trackpad means Windows Precision Touchpad only. The prior
RDPEI and semantic gesture-mapping routes are retired. The retained Windows PTP
spike is negative feasibility evidence: it is not a shippable Tools module and
must not be presented as one.

The macOS client needs a visible installation entry before the custom DVC and
PTP module exist. A dedicated FreeRDP installer drive was tested, but Windows
displayed the announced device and then denied access to its root. The tested
server policy allowed drive redirection, and changing the staged path and local
permissions did not change the result. The installer bootstrap therefore must
not depend on RDPDR.

## Decision

1. The first package is a per-user x64 MSI built with pinned Rust and WiX
   toolchains. It installs under the current user's LocalAppData and does not
   request elevation.
2. The installed bootstrap reports the PTP capability as unavailable until a
   separately verified PTP module is present. Packaging never changes the
   negative feasibility result into a support claim.
3. Development packages carry an explicit `development-unsigned` manifest
   marker. Release builds reject every Tools package in this slice. A later
   signing gate must verify Authenticode trust rather than accepting a manifest
   label before Release can expose an installer.
4. The remote-window Tools menu exposes exactly two package actions: publish
   the validated MSI through the negotiated Mac-to-Windows file clipboard, or
   reveal the validated MSI in Finder for an operator-selected transfer path.
   Farframe does not create a dedicated installer drive or reconnect the RDP
   session for installation.
5. The package path is not stored in a connection profile and is never accepted
   from an arbitrary user-selected directory. Debug builds may use the
   repository's generated package staging directory. A later release slice
   will embed a signed package in the app bundle only after implementing real
   Authenticode trust verification.

## Consequences

- Xcode builds remain usable when no package has been built; the menu must show
  the package as unavailable instead of claiming it can be transferred.
- Clipboard transfer requires the profile to enable clipboard files in the
  Mac-to-Windows direction. Finder reveal remains available when clipboard
  files are disabled.
- The existing user-selected `Farframe` folder redirection remains independent;
  it is not used as an installer transport and is unchanged by this decision.
- Installing the bootstrap is independently useful for validating MSI
  lifecycle and future Tools discovery, but it does not yet provide PTP input.
- A later ADR must resolve production signing, ARM64 packaging, Bootstrap/Core
  update transactions and the new PTP feasibility gate.
