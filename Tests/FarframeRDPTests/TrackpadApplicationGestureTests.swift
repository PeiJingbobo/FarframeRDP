import XCTest
@testable import FarframeRDP

@MainActor
final class TrackpadApplicationGestureTests: XCTestCase {
    func testSettingsDefaultOffClampAndPersist() {
        let suiteName = "TrackpadApplicationGestureTests.\(UUID().uuidString)"
        let preferences = UserDefaults(suiteName: suiteName)!
        defer { preferences.removePersistentDomain(forName: suiteName) }

        let settings = TrackpadSettingsStore(preferences: preferences)
        XCTAssertFalse(settings.applicationGesturesEnabled)
        XCTAssertEqual(settings.scrollSpeed, 1)
        XCTAssertEqual(settings.magnificationSensitivity, 0.6)
        XCTAssertFalse(settings.rotationEnabled)

        settings.applicationGesturesEnabled = true
        settings.scrollSpeed = -20
        settings.magnificationSensitivity = 20
        settings.rotationEnabled = true

        let restored = TrackpadSettingsStore(preferences: preferences)
        XCTAssertTrue(restored.applicationGesturesEnabled)
        XCTAssertEqual(restored.scrollSpeed, 0.25)
        XCTAssertEqual(restored.magnificationSensitivity, 1.5)
        XCTAssertTrue(restored.rotationEnabled)

        restored.restoreDefaults()
        XCTAssertEqual(restored.configuration, .default)
        XCTAssertEqual(
            TrackpadSettingsStore(preferences: preferences).configuration,
            .default
        )
    }

    func testMainToggleCannotEnableCurrentSessionWithoutReconnect() {
        let disabled = TrackpadApplicationGestureConfiguration.default
        let requested = TrackpadApplicationGestureConfiguration(
            enabled: true,
            scrollSpeed: 0.5,
            magnificationSensitivity: 1,
            rotationEnabled: true
        )

        XCTAssertFalse(requested.applyingToActiveSession(
            current: disabled,
            sessionIsConnected: true
        ).enabled)
        XCTAssertTrue(requested.applyingToActiveSession(
            current: disabled,
            sessionIsConnected: false
        ).enabled)

        let disabledDuringSession = disabled.applyingToActiveSession(
            current: requested,
            sessionIsConnected: true
        )
        XCTAssertFalse(disabledDuringSession.enabled)
        XCTAssertFalse(requested.applyingToActiveSession(
            current: disabledDuringSession,
            sessionIsConnected: true
        ).enabled)
        XCTAssertEqual(requested.applyingToActiveSession(
            current: disabled,
            sessionIsConnected: true
        ).scrollSpeed, 0.5)
    }

    func testWheelProjectionScalesOnlyPreciseTrackpadInput() {
        let low = TrackpadApplicationGestureConfiguration(
            enabled: false,
            scrollSpeed: 0.25,
            magnificationSensitivity: 0.6,
            rotationEnabled: false
        )
        let normal = TrackpadApplicationGestureConfiguration.default
        let high = TrackpadApplicationGestureConfiguration(
            enabled: false,
            scrollSpeed: 1.5,
            magnificationSensitivity: 0.6,
            rotationEnabled: false
        )

        let lowPrecise = low.projectWheelDelta(
            x: 0,
            y: 8,
            hasPreciseScrollingDeltas: true
        )
        let normalPrecise = normal.projectWheelDelta(
            x: 0,
            y: 8,
            hasPreciseScrollingDeltas: true
        )
        let highPrecise = high.projectWheelDelta(
            x: 0,
            y: 8,
            hasPreciseScrollingDeltas: true
        )
        XCTAssertEqual(lowPrecise.height, 4.242_640_687, accuracy: 0.000_001)
        XCTAssertEqual(normalPrecise.height, 16.970_562_749, accuracy: 0.000_001)
        XCTAssertEqual(highPrecise.height, 25.455_844_123, accuracy: 0.000_001)

        let lowDiscrete = low.projectWheelDelta(
            x: 2,
            y: -1,
            hasPreciseScrollingDeltas: false
        )
        let highDiscrete = high.projectWheelDelta(
            x: 2,
            y: -1,
            hasPreciseScrollingDeltas: false
        )
        XCTAssertEqual(lowDiscrete, CGSize(width: 240, height: -120))
        XCTAssertEqual(highDiscrete, lowDiscrete)
    }

    func testPreciseWheelDampingPreservesDirectionAndCompressesFastSwipes() {
        let configuration = TrackpadApplicationGestureConfiguration.default
        let diagonal = configuration.projectWheelDelta(
            x: 6,
            y: 8,
            hasPreciseScrollingDeltas: true
        )
        XCTAssertEqual(diagonal.width, 12, accuracy: 0.000_001)
        XCTAssertEqual(diagonal.height, 16, accuracy: 0.000_001)
        let reversed = configuration.projectWheelDelta(
            x: -6,
            y: -8,
            hasPreciseScrollingDeltas: true
        )
        XCTAssertEqual(reversed.width, -diagonal.width, accuracy: 0.000_001)
        XCTAssertEqual(reversed.height, -diagonal.height, accuracy: 0.000_001)
        XCTAssertEqual(
            configuration.projectWheelDelta(
                x: 0,
                y: 0,
                hasPreciseScrollingDeltas: true
            ),
            .zero
        )

        let slow = configuration.projectWheelDelta(
            x: 0,
            y: 2,
            hasPreciseScrollingDeltas: true
        )
        let fast = configuration.projectWheelDelta(
            x: 0,
            y: 32,
            hasPreciseScrollingDeltas: true
        )
        XCTAssertGreaterThan(abs(fast.height), abs(slow.height))
        XCTAssertLessThan(abs(fast.height / 32), abs(slow.height / 2))
        XCTAssertEqual(
            configuration.projectWheelDelta(
                x: .infinity,
                y: 1,
                hasPreciseScrollingDeltas: true
            ),
            .zero
        )
    }

    func testMagnifyAndRotationRecognizersMayRecognizeTogether() throws {
        let canvas = RemoteCanvasView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        let magnify = try XCTUnwrap(
            canvas.gestureRecognizers.first { $0 is NSMagnificationGestureRecognizer }
        )
        let rotate = try XCTUnwrap(
            canvas.gestureRecognizers.first { $0 is NSRotationGestureRecognizer }
        )
        XCTAssertTrue(canvas.gestureRecognizer(
            magnify,
            shouldRecognizeSimultaneouslyWith: rotate
        ))
    }

    func testMagnificationProducesBalancedDistinctTwoContactSequence() throws {
        var synthesizer = ToolsTouchGestureSynthesizer()
        let desktop = RemoteDesktopSize(width: 2048, height: 1280)!
        let anchor = RemotePointerPosition(x: 1024, y: 640)

        let began = try XCTUnwrap(synthesizer.routeMagnify(
            phase: .began,
            magnification: 0,
            sensitivity: 0.6,
            timestamp: 1,
            anchor: anchor,
            desktopSize: desktop
        ))
        guard case let .touch(.began, initial, beganDesktop) = began else {
            return XCTFail("Expected touch begin")
        }
        XCTAssertEqual(beganDesktop, desktop)
        XCTAssertEqual(initial.map(\.id), [0, 1])
        XCTAssertNotEqual(initial[0].position, initial[1].position)

        let changed = try XCTUnwrap(synthesizer.routeMagnify(
            phase: .changed,
            magnification: 0.2,
            sensitivity: 0.6,
            timestamp: 1.03,
            anchor: nil,
            desktopSize: nil
        ))
        guard case let .touch(.changed, expanded, changedDesktop) = changed else {
            return XCTFail("Expected touch update")
        }
        XCTAssertEqual(changedDesktop, desktop)
        XCTAssertGreaterThan(
            Int(expanded[1].position.x) - Int(expanded[0].position.x),
            Int(initial[1].position.x) - Int(initial[0].position.x)
        )

        let ended = try XCTUnwrap(synthesizer.routeMagnify(
            phase: .ended,
            magnification: 0,
            sensitivity: 0.6,
            timestamp: 1.04,
            anchor: nil,
            desktopSize: nil
        ))
        guard case let .touch(.ended, final, endedDesktop) = ended else {
            return XCTFail("Expected touch end")
        }
        XCTAssertEqual(endedDesktop, desktop)
        XCTAssertEqual(final, expanded)
        XCTAssertFalse(synthesizer.isActive)
    }

    func testMagnifyAndRotationShareOneLifecycleUntilBothEnd() throws {
        var synthesizer = ToolsTouchGestureSynthesizer()
        let desktop = RemoteDesktopSize(width: 1600, height: 1000)!
        let anchor = RemotePointerPosition(x: 800, y: 500)

        XCTAssertNotNil(synthesizer.routeMagnify(
            phase: .began,
            magnification: 0,
            sensitivity: 1,
            timestamp: 1,
            anchor: anchor,
            desktopSize: desktop
        ))
        XCTAssertNil(synthesizer.routeRotation(
            phase: .began,
            rotationDegrees: 0,
            timestamp: 1.001,
            anchor: anchor,
            desktopSize: desktop
        ))
        XCTAssertNotNil(synthesizer.routeRotation(
            phase: .changed,
            rotationDegrees: 20,
            timestamp: 1.03,
            anchor: nil,
            desktopSize: nil
        ))
        XCTAssertNil(synthesizer.routeMagnify(
            phase: .ended,
            magnification: 0,
            sensitivity: 1,
            timestamp: 1.04,
            anchor: nil,
            desktopSize: nil
        ))
        XCTAssertTrue(synthesizer.isActive)

        let ended = try XCTUnwrap(synthesizer.routeRotation(
            phase: .ended,
            rotationDegrees: 0,
            timestamp: 1.05,
            anchor: nil,
            desktopSize: nil
        ))
        guard case .touch(.ended, _, _) = ended else {
            return XCTFail("Expected the shared touch sequence to end")
        }
        XCTAssertFalse(synthesizer.isActive)
    }

    func testCancellationUsesLastEmittedContactsAndClearsState() throws {
        var synthesizer = ToolsTouchGestureSynthesizer()
        let began = try XCTUnwrap(synthesizer.routeMagnify(
            phase: .began,
            magnification: 0,
            sensitivity: 1,
            timestamp: 1,
            anchor: RemotePointerPosition(x: 500, y: 400),
            desktopSize: RemoteDesktopSize(width: 1000, height: 800)
        ))
        guard case let .touch(.began, contacts, desktop) = began else {
            return XCTFail("Expected touch begin")
        }

        let cancelled = try XCTUnwrap(synthesizer.cancel())
        XCTAssertEqual(
            cancelled,
            .touch(phase: .cancelled, contacts: contacts, desktopSize: desktop)
        )
        XCTAssertFalse(synthesizer.isActive)
        XCTAssertNil(synthesizer.cancel())
    }

    func testNonFiniteUpdateCancelsRatherThanLeavingContactsActive() throws {
        var synthesizer = ToolsTouchGestureSynthesizer()
        XCTAssertNotNil(synthesizer.routeMagnify(
            phase: .began,
            magnification: 0,
            sensitivity: 1,
            timestamp: 1,
            anchor: RemotePointerPosition(x: 500, y: 400),
            desktopSize: RemoteDesktopSize(width: 1000, height: 800)
        ))

        let result = try XCTUnwrap(synthesizer.routeMagnify(
            phase: .changed,
            magnification: .infinity,
            sensitivity: 1,
            timestamp: 1.03,
            anchor: nil,
            desktopSize: nil
        ))
        guard case .touch(.cancelled, _, _) = result else {
            return XCTFail("Expected cancellation")
        }
        XCTAssertFalse(synthesizer.isActive)
    }

    func testActiveDirectScrollBlocksWholeMagnificationRecognizerSequence() {
        var arbiter = TrackpadApplicationGestureArbiter()
        XCTAssertTrue(arbiter.shouldRouteScroll(
            phase: .began,
            hasDelta: true,
            applicationGestureIsActive: false
        ))
        XCTAssertTrue(arbiter.directScrollIsActive)
        XCTAssertFalse(arbiter.shouldRouteApplicationGesture(
            component: .magnify,
            phase: .began
        ))
        XCTAssertFalse(arbiter.shouldRouteApplicationGesture(
            component: .magnify,
            phase: .changed
        ))
        XCTAssertFalse(arbiter.shouldRouteApplicationGesture(
            component: .magnify,
            phase: .ended
        ))
    }

    func testDiscretePreciseScrollDoesNotStickAndBlockLaterMagnification() {
        var arbiter = TrackpadApplicationGestureArbiter()
        XCTAssertTrue(arbiter.shouldRouteScroll(
            phase: .discrete,
            hasDelta: true,
            applicationGestureIsActive: false
        ))
        XCTAssertFalse(arbiter.directScrollIsActive)
        XCTAssertTrue(arbiter.shouldRouteApplicationGesture(
            component: .magnify,
            phase: .began
        ))
    }

    func testChangedScrollWithoutDeltaDoesNotBecomeSticky() {
        var arbiter = TrackpadApplicationGestureArbiter()
        XCTAssertTrue(arbiter.shouldRouteScroll(
            phase: .changed,
            hasDelta: false,
            applicationGestureIsActive: false
        ))
        XCTAssertFalse(arbiter.directScrollIsActive)
        XCTAssertTrue(arbiter.shouldRouteApplicationGesture(
            component: .magnify,
            phase: .began
        ))
    }

    func testScrollTerminalReleasesGestureAdmissionAndActiveGestureSuppressesScroll() {
        var arbiter = TrackpadApplicationGestureArbiter()
        XCTAssertTrue(arbiter.shouldRouteScroll(
            phase: .changed,
            hasDelta: true,
            applicationGestureIsActive: false
        ))
        XCTAssertTrue(arbiter.shouldRouteScroll(
            phase: .ended,
            hasDelta: false,
            applicationGestureIsActive: false
        ))
        XCTAssertTrue(arbiter.shouldRouteApplicationGesture(
            component: .magnify,
            phase: .began
        ))
        XCTAssertFalse(arbiter.shouldRouteScroll(
            phase: .momentum,
            hasDelta: true,
            applicationGestureIsActive: true
        ))
    }

    func testArbiterResetClearsScrollAndBlockedGestureState() {
        var arbiter = TrackpadApplicationGestureArbiter()
        _ = arbiter.shouldRouteScroll(
            phase: .began,
            hasDelta: true,
            applicationGestureIsActive: false
        )
        _ = arbiter.shouldRouteApplicationGesture(component: .rotate, phase: .began)
        arbiter.reset()
        XCTAssertFalse(arbiter.directScrollIsActive)
        XCTAssertTrue(arbiter.shouldRouteApplicationGesture(
            component: .rotate,
            phase: .began
        ))
    }
}
