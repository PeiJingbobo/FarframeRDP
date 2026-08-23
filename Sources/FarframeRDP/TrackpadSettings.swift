import Combine
import Foundation

struct TrackpadApplicationGestureConfiguration: Equatable, Sendable {
    static let sensitivityRange = 0.25 ... 1.5
    static let `default` = TrackpadApplicationGestureConfiguration(
        enabled: false,
        scrollSpeed: 1,
        magnificationSensitivity: 0.6,
        rotationEnabled: false
    )

    let enabled: Bool
    let scrollSpeed: Double
    let magnificationSensitivity: Double
    let rotationEnabled: Bool

    init(
        enabled: Bool,
        scrollSpeed: Double,
        magnificationSensitivity: Double,
        rotationEnabled: Bool
    ) {
        self.enabled = enabled
        self.scrollSpeed = Self.clamp(scrollSpeed, fallback: 1)
        self.magnificationSensitivity = Self.clamp(magnificationSensitivity, fallback: 0.6)
        self.rotationEnabled = rotationEnabled
    }

    func applyingToActiveSession(
        current: TrackpadApplicationGestureConfiguration,
        sessionIsConnected: Bool
    ) -> TrackpadApplicationGestureConfiguration {
        TrackpadApplicationGestureConfiguration(
            enabled: sessionIsConnected ? current.enabled && enabled : enabled,
            scrollSpeed: scrollSpeed,
            magnificationSensitivity: magnificationSensitivity,
            rotationEnabled: rotationEnabled
        )
    }

    func projectWheelDelta(
        x: CGFloat,
        y: CGFloat,
        hasPreciseScrollingDeltas: Bool
    ) -> CGSize {
        if hasPreciseScrollingDeltas {
            return RemoteWheelProjection.projectPrecise(x: x, y: y, speed: scrollSpeed)
        }
        return CGSize(
            width: x * RemoteWheelProjection.discreteWheelDelta,
            height: y * RemoteWheelProjection.discreteWheelDelta
        )
    }

    private static func clamp(_ value: Double, fallback: Double) -> Double {
        guard value.isFinite else { return fallback }
        return min(sensitivityRange.upperBound, max(sensitivityRange.lowerBound, value))
    }
}

enum RemoteWheelProjection {
    // AppKit precise deltas are points. The common vector gain preserves the
    // gesture direction while compressing fast swipes without adding latency.
    static let preciseBaseGain: CGFloat = 3
    static let dampingDistance: CGFloat = 8
    static let discreteWheelDelta: CGFloat = 120

    static func projectPrecise(x: CGFloat, y: CGFloat, speed: Double) -> CGSize {
        guard x.isFinite, y.isFinite else { return .zero }
        let magnitude = hypot(x, y)
        guard magnitude > 0 else { return .zero }
        let damping = sqrt(1 + magnitude / dampingDistance)
        let gain = preciseBaseGain * CGFloat(speed) / damping
        return CGSize(width: x * gain, height: y * gain)
    }
}

@MainActor
final class TrackpadSettingsStore: ObservableObject {
    @Published var applicationGesturesEnabled: Bool {
        didSet { preferences.set(applicationGesturesEnabled, forKey: Self.enabledKey) }
    }
    @Published var scrollSpeed: Double {
        didSet {
            let clamped = TrackpadApplicationGestureConfiguration(
                enabled: false,
                scrollSpeed: scrollSpeed,
                magnificationSensitivity: 0.6,
                rotationEnabled: false
            ).scrollSpeed
            if clamped != scrollSpeed {
                scrollSpeed = clamped
                return
            }
            preferences.set(scrollSpeed, forKey: Self.scrollSpeedKey)
        }
    }
    @Published var magnificationSensitivity: Double {
        didSet {
            let clamped = TrackpadApplicationGestureConfiguration(
                enabled: false,
                scrollSpeed: 1,
                magnificationSensitivity: magnificationSensitivity,
                rotationEnabled: false
            ).magnificationSensitivity
            if clamped != magnificationSensitivity {
                magnificationSensitivity = clamped
                return
            }
            preferences.set(magnificationSensitivity, forKey: Self.sensitivityKey)
        }
    }
    @Published var rotationEnabled: Bool {
        didSet { preferences.set(rotationEnabled, forKey: Self.rotationKey) }
    }

    var configuration: TrackpadApplicationGestureConfiguration {
        TrackpadApplicationGestureConfiguration(
            enabled: applicationGesturesEnabled,
            scrollSpeed: scrollSpeed,
            magnificationSensitivity: magnificationSensitivity,
            rotationEnabled: rotationEnabled
        )
    }

    private let preferences: UserDefaults
    private static let enabledKey = "trackpad.applicationGestures.enabled"
    private static let scrollSpeedKey = "trackpad.standardScroll.speed"
    private static let sensitivityKey = "trackpad.applicationGestures.magnificationSensitivity"
    private static let rotationKey = "trackpad.applicationGestures.rotationEnabled"

    init(
        applicationGesturesEnabled: Bool? = nil,
        scrollSpeed: Double? = nil,
        magnificationSensitivity: Double? = nil,
        rotationEnabled: Bool? = nil,
        preferences: UserDefaults = .standard
    ) {
        self.preferences = preferences
        self.applicationGesturesEnabled = applicationGesturesEnabled
            ?? preferences.bool(forKey: Self.enabledKey)
        let storedScrollSpeed = preferences.object(forKey: Self.scrollSpeedKey) == nil
            ? TrackpadApplicationGestureConfiguration.default.scrollSpeed
            : preferences.double(forKey: Self.scrollSpeedKey)
        self.scrollSpeed = TrackpadApplicationGestureConfiguration(
            enabled: false,
            scrollSpeed: scrollSpeed ?? storedScrollSpeed,
            magnificationSensitivity: 0.6,
            rotationEnabled: false
        ).scrollSpeed
        let storedSensitivity = preferences.object(forKey: Self.sensitivityKey) == nil
            ? TrackpadApplicationGestureConfiguration.default.magnificationSensitivity
            : preferences.double(forKey: Self.sensitivityKey)
        self.magnificationSensitivity = TrackpadApplicationGestureConfiguration(
            enabled: false,
            scrollSpeed: 1,
            magnificationSensitivity: magnificationSensitivity ?? storedSensitivity,
            rotationEnabled: false
        ).magnificationSensitivity
        self.rotationEnabled = rotationEnabled ?? preferences.bool(forKey: Self.rotationKey)
    }

    func restoreDefaults() {
        applicationGesturesEnabled = TrackpadApplicationGestureConfiguration.default.enabled
        scrollSpeed = TrackpadApplicationGestureConfiguration.default.scrollSpeed
        magnificationSensitivity = TrackpadApplicationGestureConfiguration.default.magnificationSensitivity
        rotationEnabled = TrackpadApplicationGestureConfiguration.default.rotationEnabled
    }
}
