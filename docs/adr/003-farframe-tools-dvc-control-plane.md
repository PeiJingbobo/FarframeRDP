# ADR 003: Farframe Tools v1 packaging and control plane

- Status: accepted for integration testing
- Date: 2026-08-25

## Context

The accepted remote-trackpad baseline is the immutable redesign ancestor
`cae68e81a4169158656f29cb179e318729cf0d2b`, now contained in the final Tools branch.
It keeps normal scrolling on standard RDP wheel events and sends only AppKit-
recognized pinch/rotation through optional RDPEI. Farframe Tools v1 must package
Windows-side utilities without replacing, bypassing or reclassifying that
input path.

The first Tools package needs a safe delivery UI and a session-scoped way to
prove that its user-mode Agent belongs to the matching RDP session. It does not
need a Precision Touchpad injector, synthetic pointer probe or kernel driver.

## Decision

Build Tools v1 as a per-user, agent-only Windows MSI and a bounded custom
dynamic virtual channel named `Farframe`.

- The Windows Agent creates the channel with `WTSVirtualChannelOpenEx` in the
  current interactive session.
- The macOS FreeRDP client registers a generic DVC listener through the existing
  combined add-in provider and preserves the RDPEI add-in.
- Both sides exchange a fixed little-endian `FFTL` header and versioned HELLO /
  HELLO_ACK handshake. Messages are limited to 256 bytes.
- Tools v1 advertises and accepts zero optional capabilities. Unknown flags,
  nonzero capabilities, reserved fields, message types, versions and malformed
  lengths are rejected.
- Channel pointers are session-owned and invalidated only by the matching close
  callback. Swift receives value-only lifecycle events for the current session.
- The remote toolbar exposes installer copy-to-Windows-clipboard and Finder
  reveal actions. It does not use drive redirection or require an RDP reconnect.

The Agent remains manually launched for this gate. Automatic startup is a later
slice after open, close, disconnect and reconnect behavior is reconfirmed from
the corrected trackpad baseline.

## Consequences

The accepted trackpad implementation remains the only input route. Tools v1 is
an installer and control-plane foundation; a connected Tools state is not an
additional touch capability and does not affect RDPEI readiness.

The DVC is protected by the RDP session but is still untrusted input. No
endpoint, credential, clipboard contents or user data enters its messages or
logs. Installer transfer uses the existing bounded file-clipboard path.

## Rejected alternatives

- Starting Tools work from `main`: drops the accepted trackpad implementation.
- Synthetic Precision Touchpad probe or virtual HID driver: unrelated to Tools
  v1 and explicitly excluded from this branch.
- RDP drive redirection: failed interoperability testing and requires session
  reconnection.
- A process-global active channel pointer: unsafe across reconnects and stale
  callbacks.

## Verification gate

Advance only after automated parser, bridge, trackpad regression and installer
tests pass, followed by real Windows validation of MSI install/uninstall, Agent
handshake, clean close and reconnect. Existing scrolling and RDPEI pinch must be
manually regression-tested from the same candidate.

## References

- [Microsoft: WTSVirtualChannelOpenEx](https://learn.microsoft.com/windows/win32/api/wtsapi32/nf-wtsapi32-wtsvirtualchannelopenex)
- [Microsoft: WTSVirtualChannelRead](https://learn.microsoft.com/windows/win32/api/wtsapi32/nf-wtsapi32-wtsvirtualchannelread)
- [Microsoft: DVC server APIs](https://learn.microsoft.com/windows/win32/termserv/dvc-server-apis)
