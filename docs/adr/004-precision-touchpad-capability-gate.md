# ADR 004: Keep Precision Touchpad probing separate from capability readiness

- Status: experiment completed; product route stopped
- Date: 2026-08-24

## Context

Microsoft updated the documented Precision Touchpad API surface in 2026 and
now identifies remote desktop clients as an intended audience. The documented
injection path uses a `PT_TOUCHPAD` synthetic pointer device with physical
device-relative coordinates. The APIs remain Windows 11 desktop-only and are
still documented with pre-release caveats.

An earlier standalone Farframe experiment proved that API calls, raw pointer
delivery, two-finger pan and pinch can work in an RDP user session. It also
found a blocking failure: after locking during an active gesture, newly created
devices continued to inject observable raw contacts while ordinary applications
stopped interpreting them as pan or pinch. The failure survived reconnect,
logoff/login and an operating-system restart. Successful API calls therefore
cannot be treated as product readiness.

The current Tools control channel has independently passed open, handshake,
close and reconnect testing. Its negotiated PTP capability remains zero.

## Decision

Add a standalone, diagnostic Windows PTP probe before any realtime input path.

- Resolve the touchpad APIs from `User32.dll` at runtime because the pinned
  Windows SDK does not yet declare the new ABI.
- Mirror only the documented creation structure behind a narrow C ABI with
  compile-time size and offset checks.
- Probe export availability and bounded create/destroy behavior in the current
  user session.
- Keep every device handle process-owned and release it exactly once.
- Report `route=unverified` even when all API and lifecycle checks succeed.
- Keep `CAPABILITY_WINDOWS_PRECISION_TOUCHPAD` unadvertised and unaccepted
  until real application behavior, active-contact teardown and recovery after
  lock/disconnect have passed.
- Do not reuse the old command-line injector, observer ordinals, PowerShell
  lifecycle harness or process-global device lifecycle as product code.

## Consequences

The installer can carry a reproducible diagnostic module without misleading
the App into showing Precision Touchpad ready. Windows 10, Windows Server and
other unsupported combinations can report a bounded unavailable reason while
the Tools control channel and ordinary RDP input continue to work.

The next data-plane experiment must send complete two-contact device-relative
frames, not Mac-side pan or pinch classifications. It must explicitly cancel
active contacts and destroy the device on DVC close, focus loss, session lock,
disconnect, logoff, process exit and generation change. A new connection must
create a new device and must not reuse a prior handle.

## Advancement gate

Probe success allows only a manual two-finger application-behavior experiment.
PTP capability readiness requires all of the following in the same supported
Windows environment:

1. ordinary applications distinguish two-finger pan and both pinch directions;
2. active-contact cancel and device destruction leave no residual input;
3. lock/unlock, RDP reconnect and logoff/login each recover with a newly created
   device;
4. API errors or unsupported systems leave standard RDP mouse and wheel input
   unaffected.

## Outcome

The gate stopped the synthetic Precision Touchpad product route on 2026-08-25.

The packaged diagnostic module passed every API-level prerequisite in the
active RDP user session: all required exports were present, a two-contact
gesture-only device could be created and destroyed, and 1,000 bounded
create/destroy iterations completed. The fixed injector also returned success
for both two-finger pan directions and a wide, slow two-finger pinch-out.

Ordinary Edge behavior did not follow the successful injections. With the
bundled local test page focused, both pan directions left `scrollY` at 15. The
wide, slow pinch left `viewportScale` at 1.000. Before/after screenshots showed
the same page position and scale. This reproduces the earlier failure mode in
which API calls and synthetic contact delivery are insufficient evidence that
the Windows application gesture interpretation path is functioning.

Because core pan and pinch behavior fail in an ordinary application, the
route does not meet Go or Conditional Go. Do not advertise the PTP capability,
implement realtime PTP DVC traffic, or expose a virtual-touchpad enable switch.
The existing diagnostic probe may remain as a bounded negative feasibility
artifact. The Tools installer and zero-capability control channel must not be
presented as a usable PTP product.

## References

- [Precision Touchpad Input](https://learn.microsoft.com/en-us/windows/win32/input-precisiontouchpad/precision-touchpad-portal)
- [Precision Touchpad Programming Guide](https://learn.microsoft.com/en-us/windows/win32/input-precisiontouchpad/precision-touchpad-guide)
- [`CreateSyntheticPointerDevice2`](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-createsyntheticpointerdevice2)
- [`SYNTHETIC_DEVICE_CREATION_PARAMS`](https://learn.microsoft.com/en-us/windows/win32/api/winuser/ns-winuser-synthetic_device_creation_params)
- [`SYNTHETIC_DEVICE_CREATION_OPTIONS`](https://learn.microsoft.com/en-us/windows/win32/api/winuser/ne-winuser-synthetic_device_creation_options)
