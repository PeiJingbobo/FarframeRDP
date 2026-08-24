# ADR 003: Farframe Tools DVC control plane

- Status: accepted for integration testing
- Date: 2026-08-24

## Context

Farframe Tools needs a session-scoped path between the interactive Windows
user and the matching macOS RDP session before Precision Touchpad reports can
be transported. Drive redirection was rejected for installer delivery and is
not an appropriate real-time input transport. The earlier RDPEI and gesture
mapping routes are deprecated, while the prior Precision Touchpad experiment
did not pass lifecycle validation.

## Decision

Use a bounded custom dynamic virtual channel named `Farframe` as the Tools
control plane.

- The Windows user-mode Agent creates the channel with
  `WTSVirtualChannelOpenEx` in the current interactive session.
- The macOS FreeRDP client registers a generic DVC listener through one
  combined add-in provider, preserving all existing static add-ins.
- Both sides exchange a fixed little-endian `FFTL` header and a versioned HELLO
  / HELLO_ACK handshake. Messages are limited to 256 bytes.
- Unknown flags, capabilities, reserved fields, message types, versions and
  malformed lengths are rejected.
- Channel pointers are session-owned and invalidated only by the matching close
  callback. Swift receives value-only lifecycle events on the current session.
- The current implementation advertises and accepts zero PTP capabilities.
  A connected control plane is not proof that Precision Touchpad input exists.

The first integration gate uses a manually launched Agent. Automatic startup
will be designed only after open, close, disconnect and reconnect behavior has
passed on a real Windows desktop session.

## Consequences

The Tools menu can distinguish unavailable, negotiating, connected without PTP,
and a future PTP-ready state. A future data plane can extend the protocol
without changing installer transport or FreeRDP add-in ownership.

The DVC is protected by the RDP session but is still treated as untrusted input.
No endpoint, credential, clipboard contents or user data enters this protocol
or its logs.

## Rejected alternatives

- RDP drive redirection: failed interoperability testing and requires session
  reconnection.
- RDPEI or macOS gesture mapping: explicitly deprecated for this product route.
- Advertising PTP during the bootstrap phase: would create a false capability
  claim before report transport and lifecycle cleanup are implemented.
- A process-global active channel pointer: unsafe across reconnects and stale
  callbacks.

## Verification gate

The control plane advances only after automated protocol/parser tests and a
real Windows session confirm: handshake, exact menu state, clean channel close,
Agent retry, and a second handshake after reconnect. PTP report transport is a
separate later gate.

## References

- [Microsoft: WTSVirtualChannelOpenEx](https://learn.microsoft.com/windows/win32/api/wtsapi32/nf-wtsapi32-wtsvirtualchannelopenex)
- [Microsoft: WTSVirtualChannelRead](https://learn.microsoft.com/windows/win32/api/wtsapi32/nf-wtsapi32-wtsvirtualchannelread)
- [Microsoft: DVC server APIs](https://learn.microsoft.com/windows/win32/termserv/dvc-server-apis)
