import AppKit
import CoreGraphics
import Foundation

enum RemoteTouchPhase: Equatable, Sendable {
    case began
    case changed
    case ended
    case cancelled

    var diagnosticName: String {
        switch self {
        case .began: "began"
        case .changed: "changed"
        case .ended: "ended"
        case .cancelled: "cancelled"
        }
    }
}

struct RemoteTouchContact: Equatable, Sendable {
    let id: UInt8
    let position: RemotePointerPosition
}

enum TrackpadGesturePhase: Equatable, Sendable {
    case began
    case changed
    case ended
    case cancelled

    init?(recognizerState: NSGestureRecognizer.State) {
        switch recognizerState {
        case .began: self = .began
        case .changed: self = .changed
        case .ended: self = .ended
        case .cancelled, .failed: self = .cancelled
        case .possible, .recognized: return nil
        @unknown default: return nil
        }
    }
}

enum ToolsTouchGestureComponent: Hashable, Sendable {
    case magnify
    case rotate
}

enum TrackpadDirectScrollPhase: Equatable, Sendable {
    case began
    case changed
    case ended
    case cancelled
    case momentum
    case discrete

    init(event: NSEvent) {
        if event.phase.contains(.cancelled) || event.momentumPhase.contains(.cancelled) {
            self = .cancelled
        } else if event.phase.contains(.ended) || event.momentumPhase.contains(.ended) {
            self = .ended
        } else if !event.momentumPhase.isEmpty {
            self = .momentum
        } else if event.phase.contains(.began) || event.phase.contains(.mayBegin) {
            self = .began
        } else if !event.phase.isEmpty {
            self = .changed
        } else {
            self = .discrete
        }
    }
}

struct TrackpadApplicationGestureArbiter: Sendable {
    private(set) var directScrollIsActive = false
    private var blockedComponents: Set<ToolsTouchGestureComponent> = []

    mutating func shouldRouteScroll(
        phase: TrackpadDirectScrollPhase,
        hasDelta: Bool,
        applicationGestureIsActive: Bool
    ) -> Bool {
        if phase == .ended || phase == .cancelled {
            directScrollIsActive = false
        }
        guard !applicationGestureIsActive else { return false }
        if hasDelta && (phase == .began || phase == .changed) {
            directScrollIsActive = true
        }
        return true
    }

    mutating func shouldRouteApplicationGesture(
        component: ToolsTouchGestureComponent,
        phase: TrackpadGesturePhase
    ) -> Bool {
        if phase == .began, directScrollIsActive {
            blockedComponents.insert(component)
            return false
        }
        if blockedComponents.contains(component) {
            if phase == .ended || phase == .cancelled {
                blockedComponents.remove(component)
            }
            return false
        }
        if phase == .began {
            directScrollIsActive = false
        }
        return true
    }

    mutating func reset() {
        directScrollIsActive = false
        blockedComponents.removeAll(keepingCapacity: true)
    }
}

struct ToolsTouchGestureSynthesizer: Sendable {
    static let minimumUpdateInterval: TimeInterval = 0.02
    static let outwardMagnificationGain: CGFloat = 2
    static let inwardMagnificationGain: CGFloat = 3
    static let minimumHalfSpan: CGFloat = 64
    static let minimumContactMovement = 3

    private struct ActiveSequence: Sendable {
        let anchor: RemotePointerPosition
        let desktopSize: RemoteDesktopSize
        let initialHalfSpan: CGFloat
        var scale: CGFloat
        var rotationRadians: CGFloat
        var activeComponents: Set<ToolsTouchGestureComponent>
        var lastEmissionTimestamp: TimeInterval
        var contacts: [RemoteTouchContact]
        var lastEmittedContacts: [RemoteTouchContact]
    }

    private var active: ActiveSequence?

    var isActive: Bool { active != nil }

    func isComponentActive(_ component: ToolsTouchGestureComponent) -> Bool {
        active?.activeComponents.contains(component) == true
    }

    mutating func routeMagnify(
        phase: TrackpadGesturePhase,
        magnification: CGFloat,
        sensitivity: CGFloat,
        timestamp: TimeInterval,
        anchor: RemotePointerPosition?,
        desktopSize: RemoteDesktopSize?
    ) -> RemoteInputCommand? {
        route(
            component: .magnify,
            phase: phase,
            magnification: magnification,
            rotationDegrees: 0,
            sensitivity: sensitivity,
            timestamp: timestamp,
            anchor: anchor,
            desktopSize: desktopSize
        )
    }

    mutating func routeRotation(
        phase: TrackpadGesturePhase,
        rotationDegrees: CGFloat,
        timestamp: TimeInterval,
        anchor: RemotePointerPosition?,
        desktopSize: RemoteDesktopSize?
    ) -> RemoteInputCommand? {
        route(
            component: .rotate,
            phase: phase,
            magnification: 0,
            rotationDegrees: rotationDegrees,
            sensitivity: 1,
            timestamp: timestamp,
            anchor: anchor,
            desktopSize: desktopSize
        )
    }

    mutating func cancel() -> RemoteInputCommand? {
        guard let sequence = active else { return nil }
        active = nil
        return .touch(
            phase: .cancelled,
            contacts: sequence.lastEmittedContacts,
            desktopSize: sequence.desktopSize
        )
    }

    private mutating func route(
        component: ToolsTouchGestureComponent,
        phase: TrackpadGesturePhase,
        magnification: CGFloat,
        rotationDegrees: CGFloat,
        sensitivity: CGFloat,
        timestamp: TimeInterval,
        anchor: RemotePointerPosition?,
        desktopSize: RemoteDesktopSize?
    ) -> RemoteInputCommand? {
        guard magnification.isFinite,
              rotationDegrees.isFinite,
              sensitivity.isFinite,
              timestamp.isFinite else {
            return cancel()
        }
        switch phase {
        case .began:
            if var sequence = active {
                sequence.activeComponents.insert(component)
                active = sequence
                return nil
            }
            guard let anchor, let desktopSize else { return nil }
            let halfSpan = min(
                400,
                max(192, CGFloat(min(desktopSize.width, desktopSize.height)) * 0.2)
            )
            let contacts = Self.contacts(
                anchor: anchor,
                halfSpan: halfSpan,
                desktopSize: desktopSize
            )
            guard Self.hasDistinctContacts(contacts) else { return nil }
            active = ActiveSequence(
                anchor: anchor,
                desktopSize: desktopSize,
                initialHalfSpan: halfSpan,
                scale: 1,
                rotationRadians: 0,
                activeComponents: [component],
                lastEmissionTimestamp: timestamp,
                contacts: contacts,
                lastEmittedContacts: contacts
            )
            return .touch(phase: .began, contacts: contacts, desktopSize: desktopSize)
        case .changed:
            guard var sequence = active,
                  sequence.activeComponents.contains(component) else { return nil }
            let gain = magnification < 0
                ? Self.inwardMagnificationGain
                : Self.outwardMagnificationGain
            let boundedSensitivity = min(1.5, max(0.25, sensitivity))
            sequence.scale = min(
                6,
                max(0.15, sequence.scale + magnification * gain * boundedSensitivity)
            )
            sequence.rotationRadians = (
                sequence.rotationRadians + rotationDegrees * .pi / 180
            ).truncatingRemainder(dividingBy: 2 * .pi)
            sequence.contacts = Self.contacts(
                anchor: sequence.anchor,
                halfSpan: max(
                    Self.minimumHalfSpan,
                    sequence.initialHalfSpan * sequence.scale
                ),
                rotationRadians: sequence.rotationRadians,
                desktopSize: sequence.desktopSize
            )
            guard Self.hasDistinctContacts(sequence.contacts) else {
                return cancel()
            }
            active = sequence
            guard timestamp - sequence.lastEmissionTimestamp >= Self.minimumUpdateInterval,
                  Self.hasMeaningfulMovement(
                    from: sequence.lastEmittedContacts,
                    to: sequence.contacts
                  ) else { return nil }
            sequence.lastEmissionTimestamp = timestamp
            sequence.lastEmittedContacts = sequence.contacts
            active = sequence
            return .touch(
                phase: .changed,
                contacts: sequence.contacts,
                desktopSize: sequence.desktopSize
            )
        case .ended:
            guard var sequence = active,
                  sequence.activeComponents.remove(component) != nil else { return nil }
            guard sequence.activeComponents.isEmpty else {
                active = sequence
                return nil
            }
            active = nil
            return .touch(
                phase: .ended,
                contacts: sequence.lastEmittedContacts,
                desktopSize: sequence.desktopSize
            )
        case .cancelled:
            return cancel()
        }
    }

    private static func hasMeaningfulMovement(
        from previous: [RemoteTouchContact],
        to current: [RemoteTouchContact]
    ) -> Bool {
        guard previous.count == current.count else { return true }
        return zip(previous, current).contains { old, new in
            abs(Int(old.position.x) - Int(new.position.x)) >= minimumContactMovement
                || abs(Int(old.position.y) - Int(new.position.y)) >= minimumContactMovement
        }
    }

    private static func hasDistinctContacts(_ contacts: [RemoteTouchContact]) -> Bool {
        contacts.count == 2 && contacts[0].position != contacts[1].position
    }

    private static func contacts(
        anchor: RemotePointerPosition,
        halfSpan: CGFloat,
        rotationRadians: CGFloat = 0,
        desktopSize: RemoteDesktopSize
    ) -> [RemoteTouchContact] {
        let maximumX = max(0, desktopSize.width - 1)
        let maximumY = max(0, desktopSize.height - 1)
        let x = CGFloat(anchor.x)
        let y = CGFloat(anchor.y)
        let dx = halfSpan * cos(rotationRadians)
        let dy = -halfSpan * sin(rotationRadians)
        let firstX = min(max(Int((x - dx).rounded()), 0), maximumX)
        let firstY = min(max(Int((y - dy).rounded()), 0), maximumY)
        let secondX = min(max(Int((x + dx).rounded()), 0), maximumX)
        let secondY = min(max(Int((y + dy).rounded()), 0), maximumY)
        return [
            RemoteTouchContact(
                id: 0,
                position: RemotePointerPosition(x: UInt16(firstX), y: UInt16(firstY))
            ),
            RemoteTouchContact(
                id: 1,
                position: RemotePointerPosition(x: UInt16(secondX), y: UInt16(secondY))
            ),
        ]
    }
}
