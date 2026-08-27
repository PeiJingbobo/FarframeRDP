import AppKit
import FarframeCore
import QuartzCore

enum FixedResolutionViewportPolicy {
    static func targetSize(documentSize: CGSize, availableSize: CGSize) -> CGSize {
        CGSize(
            width: min(documentSize.width, availableSize.width),
            height: min(documentSize.height, availableSize.height)
        )
    }
}

enum RemoteDocumentAlignmentPolicy {
    static func topLeftBoundsOrigin(
        documentFrame: CGRect,
        viewportSize: CGSize
    ) -> CGPoint {
        CGPoint(
            x: documentFrame.minX,
            y: documentFrame.maxY - viewportSize.height
        )
    }
}

enum RemoteWindowChromeMetrics {
    static let windowedTopHeight: CGFloat = 52
    static let horizontalContentInset: CGFloat = 0
    static let bottomContentInset: CGFloat = 0
    static let toolbarHeight: CGFloat = 34
    static let immersiveFullScreenToolbarHeight: CGFloat = 52
    static let standardFullScreenToolbarHeight: CGFloat = 52
    static let fullScreenToolbarWidth: CGFloat = 840
    static let fullScreenToolbarInset: CGFloat = 8
    static let fullScreenRevealZoneHeight: CGFloat = 12
    static let windowedRevealZoneHeight: CGFloat = 52
    static let fullScreenToolbarHideDelay: Duration = .milliseconds(1_500)
    static let remoteCanvasCornerRadius: CGFloat = 24

    static func contentSize(forViewport viewportSize: CGSize) -> CGSize {
        CGSize(
            width: viewportSize.width + horizontalContentInset * 2,
            height: viewportSize.height + windowedTopHeight + bottomContentInset
        )
    }

    static func viewportSize(forContent contentSize: CGSize) -> CGSize {
        CGSize(
            width: max(0, contentSize.width - horizontalContentInset * 2),
            height: max(0, contentSize.height - windowedTopHeight - bottomContentInset)
        )
    }

    static func fullScreenToolbarHeight(immersive: Bool) -> CGFloat {
        immersive
            ? immersiveFullScreenToolbarHeight
            : standardFullScreenToolbarHeight
    }
}

enum RemoteToolbarLayoutPolicy {
    static func fullScreenTopInset(
        menuBarHeight: CGFloat,
        safeAreaTopInset: CGFloat,
        contentLayoutTopInset: CGFloat,
        nativeTitlebarFallbackHeight: CGFloat = 0,
        immersive: Bool = false
    ) -> CGFloat {
        let systemChromeInset = immersive
            ? safeAreaTopInset
            : menuBarHeight + max(
                safeAreaTopInset,
                contentLayoutTopInset,
                nativeTitlebarFallbackHeight
            )
        return systemChromeInset
            + RemoteWindowChromeMetrics.fullScreenToolbarInset
    }
}

enum RemoteFullScreenPresentationPolicy {
    static func options(
        proposed: NSApplication.PresentationOptions,
        immersive: Bool
    ) -> NSApplication.PresentationOptions {
        guard immersive else { return proposed }

        var options = proposed
        options.subtract([.autoHideDock, .autoHideMenuBar, .autoHideToolbar])
        options.formUnion([.fullScreen, .hideDock, .hideMenuBar])
        return options
    }
}

enum RemoteWindowClosePolicy {
    static func requiresFullScreenExit(styleMask: NSWindow.StyleMask) -> Bool {
        styleMask.contains(.fullScreen)
    }
}

struct RemoteSessionWindowIdentity: Equatable, Sendable {
    let displayName: String
    let host: String
    let port: UInt16

    var address: String {
        guard port != 3389 else { return host }
        let formattedHost = host.contains(":") && !host.hasPrefix("[")
            ? "[\(host)]"
            : host
        return "\(formattedHost):\(port)"
    }

    var title: String {
        "\(displayName)-\(address)"
    }
}

@MainActor
private final class TopLeftRemoteClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var constrainedBounds = super.constrainBoundsRect(proposedBounds)
        guard let documentView else { return constrainedBounds }
        let topLeftOrigin = RemoteDocumentAlignmentPolicy.topLeftBoundsOrigin(
            documentFrame: documentView.frame,
            viewportSize: constrainedBounds.size
        )
        if documentView.frame.width <= constrainedBounds.width {
            constrainedBounds.origin.x = topLeftOrigin.x
        }
        if documentView.frame.height <= constrainedBounds.height {
            constrainedBounds.origin.y = topLeftOrigin.y
        }
        return constrainedBounds
    }

    func scrollToDocumentTopLeft() {
        guard let documentView else { return }
        scroll(
            to: RemoteDocumentAlignmentPolicy.topLeftBoundsOrigin(
                documentFrame: documentView.frame,
                viewportSize: bounds.size
            )
        )
    }
}

@MainActor
final class PersistentRemoteScroller: NSScroller {
    static let persistentKnobOpacity: CGFloat = 0.9

    override var alphaValue: CGFloat {
        get { super.alphaValue }
        set { super.alphaValue = 1 }
    }

    var renderedKnobRect: NSRect {
        rect(for: .knob)
    }

    func capturesKnob(at point: NSPoint) -> Bool {
        renderedKnobRect.contains(point)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let knobRect = renderedKnobRect
        guard !knobRect.isEmpty else { return }
        let knobPath = NSBezierPath(
            roundedRect: knobRect,
            xRadius: min(knobRect.width, knobRect.height) / 2,
            yRadius: min(knobRect.width, knobRect.height) / 2
        )
        NSColor.white.withAlphaComponent(Self.persistentKnobOpacity).setFill()
        knobPath.fill()
        NSColor.black.withAlphaComponent(0.35).setStroke()
        knobPath.lineWidth = 1
        knobPath.stroke()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, alphaValue > 0 else { return nil }
        let localPoint = convert(point, from: superview)
        return capturesKnob(at: localPoint) ? self : nil
    }
}

@MainActor
final class PersistentRemoteScrollView: NSScrollView {
    private let persistentHorizontalScroller = PersistentRemoteScroller(frame: .zero)
    private let persistentVerticalScroller = PersistentRemoteScroller(frame: .zero)

    private(set) var showsPersistentHorizontalScroller = false
    private(set) var showsPersistentVerticalScroller = false

    var visiblePersistentScrollers: [PersistentRemoteScroller] {
        [persistentHorizontalScroller, persistentVerticalScroller]
            .filter { !$0.isHidden }
    }

    var persistentScrollersOverlapContentView: Bool {
        !visiblePersistentScrollers.isEmpty
            && visiblePersistentScrollers.allSatisfy {
                contentView.frame.intersects($0.frame)
            }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configurePersistentScrollers()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configurePersistentScrollers()
    }

    func setPersistentScrollersVisible(horizontal: Bool, vertical: Bool) {
        showsPersistentHorizontalScroller = horizontal
        showsPersistentVerticalScroller = vertical
        hasHorizontalScroller = horizontal
        hasVerticalScroller = vertical
        autohidesScrollers = false
        tile()
        reflectScrolledClipView(contentView)
    }

    override func tile() {
        super.tile()
        // AppKit forces always-visible scrollers to the legacy style. Expand
        // the clip view beneath those native controls so they overlay the
        // remote canvas without surrendering NSScrollView's drag handling.
        contentView.frame = bounds
        if let horizontalScroller, hasHorizontalScroller {
            addSubview(horizontalScroller, positioned: .above, relativeTo: contentView)
        }
        if let verticalScroller, hasVerticalScroller {
            addSubview(verticalScroller, positioned: .above, relativeTo: contentView)
        }
    }

    private func configurePersistentScrollers() {
        contentView = TopLeftRemoteClipView()
        scrollerStyle = .legacy
        autohidesScrollers = false
        horizontalScroller = persistentHorizontalScroller
        verticalScroller = persistentVerticalScroller
        persistentHorizontalScroller.knobStyle = .light
        persistentVerticalScroller.knobStyle = .light
        hasHorizontalScroller = false
        hasVerticalScroller = false
    }
}

@MainActor
private final class RemoteSessionToastView: NSVisualEffectView {
    private let symbolView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let messageLabel = NSTextField(wrappingLabelWithString: "")

    var displayedTitle: String { titleLabel.stringValue }
    var displayedMessage: String { messageLabel.stringValue }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)

        material = .hudWindow
        blendingMode = .withinWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true

        symbolView.imageScaling = .scaleProportionallyDown
        symbolView.contentTintColor = .controlAccentColor
        symbolView.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = .labelColor

        messageLabel.font = .systemFont(ofSize: 12)
        messageLabel.textColor = .secondaryLabelColor
        messageLabel.maximumNumberOfLines = 3
        messageLabel.preferredMaxLayoutWidth = 440

        let labels = NSStackView(views: [titleLabel, messageLabel])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 3

        let content = NSStackView(views: [symbolView, labels])
        content.orientation = .horizontal
        content.alignment = .centerY
        content.spacing = 10
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)

        NSLayoutConstraint.activate([
            symbolView.widthAnchor.constraint(equalToConstant: 22),
            symbolView.heightAnchor.constraint(equalToConstant: 22),
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            content.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(title: String, message: String, symbolName: String) {
        titleLabel.stringValue = title
        messageLabel.stringValue = message
        symbolView.image = NSImage(
            systemSymbolName: symbolName,
            accessibilityDescription: title
        )
        symbolView.contentTintColor = symbolName.hasPrefix("checkmark")
            ? .systemGreen
            : .systemOrange
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("\(title)。\(message)")
    }
}

@MainActor
private final class RemoteSessionContainerView: NSView {
    private let scrollView: PersistentRemoteScrollView
    private let toolbar: RemoteSessionToolbarView
    private let chromeBackgroundView = FarframeWindowBackgroundHostingView()
    private let toastView = RemoteSessionToastView()
    private var scrollViewTopConstraint: NSLayoutConstraint!
    private var toolbarHeightConstraint: NSLayoutConstraint!
    private var toolbarCenterYConstraint: NSLayoutConstraint!
    private var toolbarTopConstraint: NSLayoutConstraint!
    private var toolbarLeadingConstraint: NSLayoutConstraint!
    private var toolbarTrailingConstraint: NSLayoutConstraint!
    private var toolbarCenterXConstraint: NSLayoutConstraint!
    private var toolbarFullScreenWidthConstraint: NSLayoutConstraint!
    private var toolbarMaximumWidthConstraint: NSLayoutConstraint!
    private var hoverTrackingArea: NSTrackingArea?
    private(set) var isFloatingToolbarVisible = true
    private(set) var isFullScreenPresentation = false
    private(set) var isImmersiveFullScreenPresentation = false
    private var keepsFloatingToolbarVisible = false
    private var pendingToolbarHideTask: Task<Void, Never>?
    private var toolbarAnimationGeneration = 0
    private var fullScreenToolbarVisibleTopInset = RemoteWindowChromeMetrics.fullScreenToolbarInset

    var isToastVisible: Bool { !toastView.isHidden }
    var toastTitle: String { toastView.displayedTitle }
    var toastMessage: String { toastView.displayedMessage }
    var toastAllowsMousePassthrough: Bool {
        toastView.hitTest(NSPoint(x: toastView.bounds.midX, y: toastView.bounds.midY)) == nil
    }
    var remoteCanvasTopInset: CGFloat {
        max(0, bounds.maxY - scrollView.frame.maxY)
    }
    var fullScreenToolbarTopInset: CGFloat {
        max(0, bounds.maxY - toolbar.frame.maxY)
    }

    override var mouseDownCanMoveWindow: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hitView = super.hitTest(point)
        guard let hitView else { return nil }
        return hitView === chromeBackgroundView || hitView.isDescendant(of: chromeBackgroundView)
            ? self
            : hitView
    }

    override func mouseDown(with event: NSEvent) {
        guard RemoteToolbarInteractionPolicy.togglesWindowZoom(
            clickCount: event.clickCount
        ) else {
            if let window {
                window.performDrag(with: event)
            } else {
                super.mouseDown(with: event)
            }
            return
        }
        window?.zoom(nil)
    }

    var usesUnifiedChromeMaterial: Bool {
        chromeBackgroundView.superview === self
            && toolbar.presentation == .titlebar
    }

    var isChromeBackgroundVisible: Bool {
        chromeBackgroundView.alphaValue > 0.99
    }

    var standardWindowButtonVerticalOffsets: [CGFloat] {
        let toolbarCenterInWindow = toolbar.convert(
            NSPoint(x: toolbar.bounds.midX, y: toolbar.bounds.midY),
            to: nil
        ).y
        return standardWindowButtons.map { button in
            let buttonCenterInWindow = button.superview?.convert(
                NSPoint(x: button.frame.midX, y: button.frame.midY),
                to: nil
            ).y ?? toolbarCenterInWindow
            return buttonCenterInWindow - toolbarCenterInWindow
        }
    }

    var standardWindowButtonCenterYs: [CGFloat] {
        standardWindowButtons.compactMap { button in
            button.superview?.convert(
                NSPoint(x: button.frame.midX, y: button.frame.midY),
                to: nil
            ).y
        }
    }

    var titlebarElementVerticalOffsets: [CGFloat] {
        guard let referenceButton = standardWindowButtons.first,
              let referenceSuperview = referenceButton.superview else {
            return []
        }
        let referenceCenterInWindow = referenceSuperview.convert(
            NSPoint(x: referenceButton.frame.midX, y: referenceButton.frame.midY),
            to: nil
        ).y
        return toolbar.subviews.filter { $0 !== toolbar.subviews.first }.map { view in
            let centerInWindow = view.convert(
                NSPoint(x: view.bounds.midX, y: view.bounds.midY),
                to: nil
            ).y
            return centerInWindow - referenceCenterInWindow
        }
    }

    init(scrollView: PersistentRemoteScrollView, toolbar: RemoteSessionToolbarView) {
        self.scrollView = scrollView
        self.toolbar = toolbar
        super.init(frame: scrollView.frame)

        wantsLayer = true
        layer?.cornerRadius = RemoteWindowChromeMetrics.remoteCanvasCornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true

        chromeBackgroundView.alphaValue = 1
        chromeBackgroundView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(chromeBackgroundView)

        scrollView.wantsLayer = true
        scrollView.layer?.cornerRadius = RemoteWindowChromeMetrics.remoteCanvasCornerRadius
        scrollView.layer?.cornerCurve = .continuous
        scrollView.layer?.masksToBounds = true
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scrollView)

        toolbar.translatesAutoresizingMaskIntoConstraints = false
        toolbar.isHidden = false
        toolbar.alphaValue = 1
        addSubview(toolbar)

        toastView.translatesAutoresizingMaskIntoConstraints = false
        toastView.isHidden = true
        toastView.alphaValue = 0
        addSubview(toastView)

        scrollViewTopConstraint = scrollView.topAnchor.constraint(
            equalTo: topAnchor,
            constant: RemoteWindowChromeMetrics.windowedTopHeight
        )
        toolbarHeightConstraint = toolbar.heightAnchor.constraint(
            equalToConstant: RemoteWindowChromeMetrics.toolbarHeight
        )
        toolbarCenterYConstraint = toolbar.centerYAnchor.constraint(
            equalTo: bottomAnchor
        )
        toolbarTopConstraint = toolbar.topAnchor.constraint(
            equalTo: topAnchor,
            constant: RemoteWindowChromeMetrics.fullScreenToolbarInset
        )
        toolbarLeadingConstraint = toolbar.leadingAnchor.constraint(equalTo: leadingAnchor)
        toolbarTrailingConstraint = toolbar.trailingAnchor.constraint(equalTo: trailingAnchor)
        toolbarCenterXConstraint = toolbar.centerXAnchor.constraint(equalTo: centerXAnchor)
        toolbarFullScreenWidthConstraint = toolbar.widthAnchor.constraint(
            equalToConstant: RemoteWindowChromeMetrics.fullScreenToolbarWidth
        )
        toolbarFullScreenWidthConstraint.priority = .defaultHigh
        toolbarMaximumWidthConstraint = toolbar.widthAnchor.constraint(
            lessThanOrEqualTo: widthAnchor,
            constant: -(RemoteWindowChromeMetrics.fullScreenToolbarInset * 2)
        )
        NSLayoutConstraint.activate([
            chromeBackgroundView.leadingAnchor.constraint(equalTo: leadingAnchor),
            chromeBackgroundView.trailingAnchor.constraint(equalTo: trailingAnchor),
            chromeBackgroundView.topAnchor.constraint(equalTo: topAnchor),
            chromeBackgroundView.bottomAnchor.constraint(equalTo: bottomAnchor),
            scrollView.leadingAnchor.constraint(
                equalTo: leadingAnchor,
                constant: RemoteWindowChromeMetrics.horizontalContentInset
            ),
            scrollView.trailingAnchor.constraint(
                equalTo: trailingAnchor,
                constant: -RemoteWindowChromeMetrics.horizontalContentInset
            ),
            scrollView.bottomAnchor.constraint(
                equalTo: bottomAnchor,
                constant: -RemoteWindowChromeMetrics.bottomContentInset
            ),
            scrollViewTopConstraint,
            toolbarLeadingConstraint,
            toolbarTrailingConstraint,
            toolbarCenterYConstraint,
            toolbarHeightConstraint,
            toastView.centerXAnchor.constraint(equalTo: centerXAnchor),
            toastView.topAnchor.constraint(equalTo: scrollView.topAnchor, constant: 18),
            toastView.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 20),
            toastView.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -20),
            toastView.widthAnchor.constraint(lessThanOrEqualToConstant: 560),
        ])

    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            cancelPendingToolbarHide()
            return
        }
        window?.acceptsMouseMovedEvents = true
        setFullScreenPresentation(
            window?.styleMask.contains(.fullScreen) == true,
            immersive: false
        )
        alignFloatingToolbarWithStandardWindowButtons()
    }

    override func layout() {
        super.layout()
        updateFullScreenToolbarTopInset()
        alignFloatingToolbarWithStandardWindowButtons()
    }

    override func updateTrackingAreas() {
        if let hoverTrackingArea {
            removeTrackingArea(hoverTrackingArea)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
        super.updateTrackingAreas()
    }

    override func mouseMoved(with event: NSEvent) {
        guard !keepsFloatingToolbarVisible else {
            cancelPendingToolbarHide()
            setFloatingToolbarVisible(true, animated: true)
            return
        }
        let location = convert(event.locationInWindow, from: nil)
        if isFullScreenPresentation {
            updateFullScreenToolbarTopInset()
            layoutSubtreeIfNeeded()
        }
        if isFullScreenPresentation {
            let shouldKeepVisible = RemoteToolbarVisibilityPolicy.keepsVisible(
                pointerLocation: location,
                toolbarFrame: toolbar.frame,
                containerMaximumY: bounds.maxY,
                revealZoneHeight: RemoteWindowChromeMetrics.fullScreenRevealZoneHeight
            )
            if shouldKeepVisible {
                cancelPendingToolbarHide()
                setFloatingToolbarVisible(true, animated: true)
            } else if isFloatingToolbarVisible {
                scheduleFloatingToolbarHide()
            }
            return
        }

        let revealZone = bounds.maxY - RemoteWindowChromeMetrics.windowedRevealZoneHeight
        setFloatingToolbarVisible(
            location.y >= revealZone || toolbar.frame.insetBy(dx: 0, dy: -8).contains(location),
            animated: true
        )
    }

    override func mouseExited(with event: NSEvent) {
        guard isFullScreenPresentation else {
            setFloatingToolbarVisible(keepsFloatingToolbarVisible, animated: true)
            return
        }
        let location = convert(event.locationInWindow, from: nil)
        if RemoteToolbarVisibilityPolicy.keepsVisibleWhenPointerExits(
            locationY: location.y,
            containerMaximumY: bounds.maxY
        ) {
            cancelPendingToolbarHide()
            setFloatingToolbarVisible(true, animated: true)
            return
        }
        scheduleFloatingToolbarHide()
    }

    func showToast(title: String, message: String, symbolName: String, animated: Bool) {
        toastView.configure(title: title, message: message, symbolName: symbolName)
        toastView.isHidden = false
        if !animated {
            toastView.alphaValue = 1
            return
        }
        toastView.alphaValue = 0
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            toastView.animator().alphaValue = 1
        }
    }

    func hideToast(animated: Bool) {
        guard !toastView.isHidden else { return }
        if !animated {
            toastView.alphaValue = 0
            toastView.isHidden = true
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            toastView.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, toastView.alphaValue < 0.01 else { return }
                toastView.isHidden = true
            }
        }
    }

    func setFloatingToolbarPinned(_ pinned: Bool) {
        keepsFloatingToolbarVisible = pinned
        if pinned {
            cancelPendingToolbarHide()
        }
        setFloatingToolbarVisible(pinned, animated: true)
    }

    func setFloatingToolbarVisible(_ visible: Bool, animated: Bool) {
        let effectiveVisibility = visible || keepsFloatingToolbarVisible
        if effectiveVisibility {
            cancelPendingToolbarHide()
        }
        guard effectiveVisibility != isFloatingToolbarVisible || !animated else { return }
        isFloatingToolbarVisible = effectiveVisibility
        toolbarAnimationGeneration += 1
        let animationGeneration = toolbarAnimationGeneration
        let targetHeight = isFullScreenPresentation
            ? RemoteWindowChromeMetrics.fullScreenToolbarHeight(
                immersive: isImmersiveFullScreenPresentation
            )
            : (effectiveVisibility ? RemoteWindowChromeMetrics.toolbarHeight : 0)
        let targetTopInset = effectiveVisibility
            ? fullScreenToolbarVisibleTopInset
            : hiddenFullScreenToolbarTopInset(height: targetHeight)

        if !animated {
            toolbarHeightConstraint.constant = targetHeight
            toolbar.alphaValue = isFullScreenPresentation ? 1 : (effectiveVisibility ? 1 : 0)
            toolbar.isHidden = !effectiveVisibility
            if isFullScreenPresentation {
                toolbarTopConstraint.constant = targetTopInset
            }
            if !isFullScreenPresentation {
                chromeBackgroundView.alphaValue = effectiveVisibility ? 1 : 0
                setStandardWindowButtonsVisible(
                    effectiveVisibility,
                    alpha: effectiveVisibility ? 1 : 0
                )
            }
            window?.invalidateShadow()
            layoutSubtreeIfNeeded()
            return
        }

        if effectiveVisibility {
            toolbar.isHidden = false
            if isFullScreenPresentation {
                toolbar.alphaValue = 1
                toolbarTopConstraint.constant = hiddenFullScreenToolbarTopInset(
                    height: targetHeight
                )
                layoutSubtreeIfNeeded()
            }
            if !isFullScreenPresentation {
                setStandardWindowButtonsVisible(true, alpha: 0)
            }
            window?.invalidateShadow()
        }
        layoutSubtreeIfNeeded()
        toolbarHeightConstraint.constant = targetHeight
        if isFullScreenPresentation {
            toolbarTopConstraint.constant = targetTopInset
        }

        NSAnimationContext.runAnimationGroup { context in
            context.duration = effectiveVisibility ? 0.24 : 0.18
            context.timingFunction = CAMediaTimingFunction(
                name: effectiveVisibility ? .easeOut : .easeIn
            )
            context.allowsImplicitAnimation = true
            if isFullScreenPresentation {
                toolbar.alphaValue = 1
            } else {
                toolbar.animator().alphaValue = effectiveVisibility ? 1 : 0
                chromeBackgroundView.animator().alphaValue = effectiveVisibility ? 1 : 0
                for button in standardWindowButtons {
                    button.animator().alphaValue = effectiveVisibility ? 1 : 0
                }
            }
            layoutSubtreeIfNeeded()
        } completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self,
                      toolbarAnimationGeneration == animationGeneration,
                      !isFloatingToolbarVisible else { return }
                toolbar.isHidden = true
                if !isFullScreenPresentation {
                    setStandardWindowButtonsVisible(false, alpha: 0)
                }
                window?.invalidateShadow()
            }
        }
    }

    func setFullScreenPresentation(_ fullScreen: Bool, immersive: Bool) {
        cancelPendingToolbarHide()
        isFullScreenPresentation = fullScreen
        isImmersiveFullScreenPresentation = fullScreen && immersive
        scrollViewTopConstraint.constant = fullScreen
            ? 0
            : RemoteWindowChromeMetrics.windowedTopHeight
        toolbarHeightConstraint.constant = fullScreen
            ? RemoteWindowChromeMetrics.fullScreenToolbarHeight(immersive: immersive)
            : RemoteWindowChromeMetrics.toolbarHeight
        if fullScreen {
            NSLayoutConstraint.deactivate([
                toolbarCenterYConstraint,
                toolbarLeadingConstraint,
                toolbarTrailingConstraint,
            ])
            NSLayoutConstraint.activate([
                toolbarTopConstraint,
                toolbarCenterXConstraint,
                toolbarFullScreenWidthConstraint,
                toolbarMaximumWidthConstraint,
            ])
        } else {
            NSLayoutConstraint.deactivate([
                toolbarTopConstraint,
                toolbarCenterXConstraint,
                toolbarFullScreenWidthConstraint,
                toolbarMaximumWidthConstraint,
            ])
            NSLayoutConstraint.activate([
                toolbarCenterYConstraint,
                toolbarLeadingConstraint,
                toolbarTrailingConstraint,
            ])
        }
        chromeBackgroundView.alphaValue = fullScreen ? 0 : 1
        toolbar.setPresentation(fullScreen ? .fullScreenOverlay : .titlebar)
        scrollView.layer?.cornerRadius = fullScreen
            ? 0
            : RemoteWindowChromeMetrics.remoteCanvasCornerRadius
        layer?.cornerRadius = fullScreen
            ? 0
            : RemoteWindowChromeMetrics.remoteCanvasCornerRadius
        layer?.masksToBounds = !fullScreen
        setStandardWindowButtonsVisible(!fullScreen, alpha: fullScreen ? 0 : 1)
        setFloatingToolbarVisible(!fullScreen, animated: false)
        needsLayout = true
        layoutSubtreeIfNeeded()
        window?.invalidateShadow()
    }

    private func scheduleFloatingToolbarHide() {
        guard pendingToolbarHideTask == nil,
              isFullScreenPresentation,
              isFloatingToolbarVisible,
              !keepsFloatingToolbarVisible else { return }
        pendingToolbarHideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: RemoteWindowChromeMetrics.fullScreenToolbarHideDelay)
            guard !Task.isCancelled, let self else { return }
            pendingToolbarHideTask = nil
            setFloatingToolbarVisible(false, animated: true)
        }
    }

    private func cancelPendingToolbarHide() {
        pendingToolbarHideTask?.cancel()
        pendingToolbarHideTask = nil
    }

    private func hiddenFullScreenToolbarTopInset(height: CGFloat) -> CGFloat {
        -(height + RemoteWindowChromeMetrics.fullScreenToolbarInset)
    }

    private func updateFullScreenToolbarTopInset() {
        guard isFullScreenPresentation else { return }
        let isNativeFullScreen = window?.styleMask.contains(.fullScreen) == true
        let menuBarHeight: CGFloat
        if isNativeFullScreen, let screen = window?.screen {
            menuBarHeight = max(0, screen.frame.maxY - screen.visibleFrame.maxY)
        } else {
            menuBarHeight = 0
        }
        let contentLayoutTopInset: CGFloat
        if isNativeFullScreen, let window {
            let contentLayoutRect = convert(window.contentLayoutRect, from: nil)
            let convertedTopInset = max(0, bounds.maxY - contentLayoutRect.maxY)
            let contentHeightInset = max(
                0,
                bounds.height - window.contentLayoutRect.height
            )
            contentLayoutTopInset = max(convertedTopInset, contentHeightInset)
        } else {
            contentLayoutTopInset = 0
        }
        let targetInset = RemoteToolbarLayoutPolicy.fullScreenTopInset(
            menuBarHeight: menuBarHeight,
            safeAreaTopInset: isNativeFullScreen ? safeAreaInsets.top : 0,
            contentLayoutTopInset: contentLayoutTopInset,
            nativeTitlebarFallbackHeight: isNativeFullScreen
                ? RemoteWindowChromeMetrics.windowedTopHeight
                : 0,
            immersive: isImmersiveFullScreenPresentation
        )
        fullScreenToolbarVisibleTopInset = targetInset
        let activeInset = isFloatingToolbarVisible
            ? targetInset
            : hiddenFullScreenToolbarTopInset(
                height: RemoteWindowChromeMetrics.fullScreenToolbarHeight(
                    immersive: isImmersiveFullScreenPresentation
                )
            )
        guard abs(toolbarTopConstraint.constant - activeInset) > 0.5 else { return }
        toolbarTopConstraint.constant = activeInset
    }

    private var standardWindowButtons: [NSButton] {
        [
            NSWindow.ButtonType.closeButton,
            .miniaturizeButton,
            .zoomButton,
        ].compactMap { window?.standardWindowButton($0) }
    }

    private func setStandardWindowButtonsVisible(_ visible: Bool, alpha: CGFloat) {
        alignFloatingToolbarWithStandardWindowButtons()
        for button in standardWindowButtons {
            button.isHidden = !visible
            button.alphaValue = alpha
        }
    }

    private func alignFloatingToolbarWithStandardWindowButtons() {
        guard !isFullScreenPresentation else { return }
        let targetCenterY = bounds.maxY
            - RemoteWindowChromeMetrics.windowedTopHeight / 2
        alignStandardWindowButtons(toContainerCenterY: targetCenterY)

        let targetConstant = -(targetCenterY - bounds.minY)
        guard abs(toolbarCenterYConstraint.constant - targetConstant) > 0.5 else { return }
        toolbarCenterYConstraint.constant = targetConstant
    }

    private func alignStandardWindowButtons(toContainerCenterY targetCenterY: CGFloat) {
        for button in standardWindowButtons {
            guard let buttonSuperview = button.superview else { continue }
            let targetInSuperview = convert(
                NSPoint(x: bounds.minX, y: targetCenterY),
                to: buttonSuperview
            ).y
            let targetOriginY = targetInSuperview - button.frame.height / 2
            guard abs(button.frame.origin.y - targetOriginY) > 0.5 else { continue }
            button.setFrameOrigin(NSPoint(x: button.frame.origin.x, y: targetOriginY))
        }
    }
}

@MainActor
final class RemoteSessionWindowManager: NSObject, ObservableObject, NSWindowDelegate {
    private var remoteWindowController: NSWindowController?
    private var remoteCanvas: RemoteCanvasView?
    private var remoteScrollView: PersistentRemoteScrollView?
    private var remoteContainerView: RemoteSessionContainerView?
    private var remoteToolbar: RemoteSessionToolbarView?
    private var pendingDesktopSize: RemoteDesktopSize?
    private var requestedInitialViewportAfterWindowReady = false
    private var shouldRequestViewportWhenWindowOpens = false
    private var isLiveResizingWindow = false
    private var isFullScreenTransitioning = false
    private var closesAfterFullScreenExit = false
    private var lastRequestedDesktopSize: RemoteDesktopSize?
    private(set) var preparedDesktopScaleFactor = 100
    private var toastDismissTask: Task<Void, Never>?
    var toastDisplayDuration: Duration = .seconds(4)
    @Published private(set) var shortcutCaptureStatus: ShortcutCaptureStatus = .inactive
    var onWindowClosed: (@MainActor () -> Void)?
    var onDisconnectRequested: (@MainActor () -> Void)?
    var onCancelClipboardFileTransfer: (@MainActor () -> Void)?
    var onCopyToolsInstallerToWindows: (@MainActor () -> Void)?
    var onOpenToolsInstallerDirectory: (@MainActor () -> Void)?
    var onInput: (@MainActor (RemoteInputCommand) -> Void)? {
        didSet { remoteCanvas?.onInput = onInput }
    }
    var onViewportResize: (@MainActor (RemoteDesktopSize) -> Void)?
    var onViewportLayout: (@MainActor ([RemoteMonitorLayout]) -> Void)?
    var monitorSelection: RemoteMonitorSelection = .window
    var immersiveFullScreenEnabled = true
    var resolution: RemoteResolutionOption = .fitWindow {
        didSet {
            guard resolution != oldValue else { return }
            applyResolutionMode(requestRemoteResolution: true)
        }
    }
    var presentationRate: RemotePresentationRate = .adaptive {
        didSet { remoteCanvas?.presentationRate = presentationRate }
    }
    var shortcutPolicies: [ShortcutPolicy] = ShortcutPolicy.defaults {
        didSet {
            remoteCanvas?.shortcutPolicies = shortcutPolicies
        }
    }
    var enhancedCaptureEnabled = false {
        didSet { remoteCanvas?.enhancedCaptureEnabled = enhancedCaptureEnabled }
    }
    var enhancedCapturePermissionGranted = false {
        didSet { remoteCanvas?.enhancedCapturePermissionGranted = enhancedCapturePermissionGranted }
    }
    var sessionIsConnected = false {
        didSet { remoteCanvas?.sessionIsConnected = sessionIsConnected }
    }
    var toolsTouchReady = false {
        didSet { remoteCanvas?.toolsTouchReady = toolsTouchReady }
    }
    var trackpadApplicationGestureConfiguration: TrackpadApplicationGestureConfiguration = .default {
        didSet {
            remoteCanvas?.trackpadApplicationGestureConfiguration =
                trackpadApplicationGestureConfiguration
        }
    }
    var toolsInstallerPackageAvailable = false {
        didSet { updateToolsToolbar() }
    }
    var toolsInstallerClipboardAvailable = false {
        didSet { updateToolsToolbar() }
    }
    var toolsConnectionState: ToolsConnectionState = .unavailable {
        didSet { updateToolsToolbar() }
    }
    var sessionIdentity: RemoteSessionWindowIdentity? {
        didSet {
            let title = displayedSessionTitle
            remoteWindowController?.window?.title = title
            remoteToolbar?.updateTitle(title)
        }
    }

    var displayedSessionTitle: String {
        sessionIdentity?.title ?? String(localized: "远程会话")
    }

    var hasOpenRemoteWindow: Bool {
        remoteWindowController?.window?.isVisible == true
    }

    var activePresentationRate: RemotePresentationRate? {
        remoteCanvas?.presentationRate
    }

    var supportsNativeFullScreen: Bool {
        remoteWindowController?.window?.collectionBehavior.contains(.fullScreenPrimary) == true
    }

    var isRemoteWindowResizable: Bool {
        remoteWindowController?.window?.styleMask.contains(.resizable) == true
    }

    var usesScrollableRemoteCanvas: Bool {
        remoteScrollView != nil
    }

    var usesOverlayRemoteScrollers: Bool {
        remoteScrollView?.persistentScrollersOverlapContentView == true
    }

    var remoteViewportBackgroundIsTransparent: Bool {
        guard let scrollView = remoteScrollView else { return false }
        return !scrollView.drawsBackground && scrollView.backgroundColor == .clear
    }

    var isFloatingToolbarVisible: Bool {
        remoteContainerView?.isFloatingToolbarVisible == true
    }

    var usesImmersiveWindowChrome: Bool {
        guard let window = remoteWindowController?.window else { return false }
        return window.styleMask.contains(.fullSizeContentView)
            && window.titleVisibility == .hidden
            && window.titlebarAppearsTransparent
            && window.toolbar == nil
    }

    var standardWindowButtonsAreHidden: Bool {
        guard let window = remoteWindowController?.window else { return false }
        return [
            NSWindow.ButtonType.closeButton,
            .miniaturizeButton,
            .zoomButton,
        ].allSatisfy { window.standardWindowButton($0)?.isHidden == true }
    }

    var isRemoteWindowLiveResizing: Bool {
        isLiveResizingWindow
    }

    var usesUnifiedWindowChromeMaterial: Bool {
        remoteContainerView?.usesUnifiedChromeMaterial == true
    }

    var isWindowChromeBackgroundVisible: Bool {
        remoteContainerView?.isChromeBackgroundVisible == true
    }

    var hasNativeWindowShadow: Bool {
        remoteWindowController?.window?.hasShadow == true
    }

    var windowUsesRemoteCanvasCornerStyle: Bool {
        guard let container = remoteContainerView else { return false }
        return (container.layer?.cornerRadius ?? 0)
                == RemoteWindowChromeMetrics.remoteCanvasCornerRadius
            && container.layer?.masksToBounds == true
    }

    var windowAndCanvasCornerRadiiMatch: Bool {
        guard let container = remoteContainerView,
              let scrollView = remoteScrollView else { return false }
        return (container.layer?.cornerRadius ?? 0) == (scrollView.layer?.cornerRadius ?? 0)
            && container.layer?.cornerCurve == scrollView.layer?.cornerCurve
            && container.layer?.masksToBounds == true
            && scrollView.layer?.masksToBounds == true
    }

    var remoteCanvasCornerRadius: CGFloat? {
        remoteScrollView?.layer?.cornerRadius
    }

    var standardWindowButtonVerticalOffsets: [CGFloat] {
        remoteContainerView?.standardWindowButtonVerticalOffsets ?? []
    }

    var standardWindowButtonCenterYs: [CGFloat] {
        remoteContainerView?.standardWindowButtonCenterYs ?? []
    }

    var titlebarElementVerticalOffsets: [CGFloat] {
        remoteContainerView?.titlebarElementVerticalOffsets ?? []
    }

    var remoteWindowTitle: String? {
        remoteWindowController?.window?.title
    }

    var displayedToolbarTitle: String? {
        remoteToolbar?.displayedTitle
    }

    var clipboardToolbarStatusIsVisible: Bool {
        remoteToolbar?.clipboardStatusIsVisible == true
    }

    var clipboardToolbarProgressValue: Double? {
        remoteToolbar?.clipboardProgressValue
    }

    var toolsInstallerMenuIsAvailable: Bool {
        remoteToolbar?.toolsInstallerMenuIsAvailable == true
    }

    var toolsInstallerSubmenuTitles: [String] {
        remoteToolbar?.toolsInstallerSubmenuTitles ?? []
    }

    var toolsInstallerCopyMenuIsAvailable: Bool {
        remoteToolbar?.toolsInstallerCopyMenuIsAvailable == true
    }

    var toolsInstallerSubmenuAutoenablesItems: Bool? {
        remoteToolbar?.toolsInstallerSubmenuAutoenablesItems
    }

    var toolsConnectionStatusTitle: String? {
        remoteToolbar?.toolsConnectionStatusTitle
    }

    var floatingToolbarIsVisible: Bool {
        remoteContainerView?.isFloatingToolbarVisible == true
    }

    var toastIsVisible: Bool {
        remoteContainerView?.isToastVisible == true
    }

    var displayedToastTitle: String? {
        remoteContainerView?.toastTitle
    }

    var displayedToastMessage: String? {
        remoteContainerView?.toastMessage
    }

    var toastAllowsRemoteInput: Bool {
        remoteContainerView?.toastAllowsMousePassthrough == true
    }

    var remoteWindowHasAttachedSheet: Bool {
        remoteWindowController?.window?.attachedSheet != nil
    }

    var remoteCanvasSize: CGSize? {
        remoteCanvas?.frame.size
    }

    var remoteViewportSize: CGSize? {
        remoteScrollView?.contentSize
    }

    var remoteViewportBounds: CGRect? {
        remoteScrollView?.contentView.bounds
    }

    var remoteCanvasTopInset: CGFloat? {
        remoteContainerView?.remoteCanvasTopInset
    }

    var usesFullScreenToolbarPresentation: Bool {
        remoteContainerView?.isFullScreenPresentation == true
    }

    var usesImmersiveFullScreenToolbarPresentation: Bool {
        remoteContainerView?.isImmersiveFullScreenPresentation == true
    }

    var hasDisconnectToolbarButton: Bool {
        remoteToolbar?.hasDisconnectButton == true
    }

    var hasFullScreenToolbarButton: Bool {
        remoteToolbar?.hasFullScreenButton == true
    }

    var remoteToolbarFrame: CGRect? {
        remoteToolbar?.frame
    }

    var remoteToolbarOpacity: CGFloat? {
        remoteToolbar?.alphaValue
    }

    var remoteToolbarSafetyRegion: CGRect? {
        guard let container = remoteContainerView,
              let toolbarFrame = remoteToolbar?.frame else { return nil }
        return RemoteToolbarVisibilityPolicy.safetyRegion(
            around: toolbarFrame,
            containerMaximumY: container.bounds.maxY
        )
    }

    var remoteContainerBounds: CGRect? {
        remoteContainerView?.bounds
    }

    var toolbarUsesSolidFullScreenBackground: Bool {
        remoteToolbar?.usesSolidFullScreenBackground == true
    }

    var toolbarUsesLiquidGlassFullScreenBackground: Bool {
        remoteToolbar?.usesLiquidGlassFullScreenBackground == true
    }

    var toolbarUsesAdaptiveNeutralBackground: Bool {
        remoteToolbar?.usesAdaptiveNeutralBackground == true
    }

    var toolbarUsesMainWindowCapsuleControlStyle: Bool {
        remoteToolbar?.usesMainWindowCapsuleControlStyle == true
    }

    var remoteToolbarPrimaryControlHeights: [CGFloat] {
        remoteToolbar?.primaryControlHeights ?? []
    }

    var remoteToolbarUsesRequestedMenuButtonContent: Bool {
        remoteToolbar?.usesRequestedMenuButtonContent == true
    }

    var remoteToolbarActionMenusUseStandardGlassButtons: Bool {
        remoteToolbar?.actionMenusUseStandardGlassButtons == true
    }

    var remoteToolbarTitleIsLeftAligned: Bool {
        remoteToolbar?.titleIsLeftAligned == true
    }

    var remoteToolbarUsesRequestedControlOrder: Bool {
        remoteToolbar?.usesRequestedControlOrder == true
    }

    var remoteToolbarUsesHomeWindowButtonShapes: Bool {
        remoteToolbar?.usesHomeWindowButtonShapes == true
    }

    var toolbarFullScreenShadowIsVisible: Bool {
        remoteToolbar?.fullScreenShadowIsVisible == true
    }

    var fullScreenToolbarTopInset: CGFloat? {
        remoteContainerView?.fullScreenToolbarTopInset
    }

    var nativeTitlebarIsSuppressedForFullScreen: Bool {
        guard let window = remoteWindowController?.window else { return false }
        return remoteContainerView?.isFullScreenPresentation == true
            && window.titleVisibility == .hidden
            && window.titlebarAppearsTransparent
            && window.toolbar == nil
            && standardWindowButtonsAreHidden
    }

    func resizeRemoteWindow(to contentSize: CGSize) {
        guard contentSize.width > 0,
              contentSize.height > 0,
              let window = remoteWindowController?.window else { return }
        window.setContentSize(contentSize)
        window.contentView?.layoutSubtreeIfNeeded()
        layoutCanvasForResolution()
    }

    func setFloatingToolbarVisible(_ visible: Bool) {
        remoteContainerView?.setFloatingToolbarVisible(visible, animated: false)
    }

    var hasHorizontalRemoteScroller: Bool {
        remoteScrollView?.showsPersistentHorizontalScroller == true
    }

    var hasVerticalRemoteScroller: Bool {
        remoteScrollView?.showsPersistentVerticalScroller == true
    }

    var horizontalRemoteScrollerKnobProportion: CGFloat? {
        remoteScrollView?.horizontalScroller?.knobProportion
    }

    var verticalRemoteScrollerKnobProportion: CGFloat? {
        remoteScrollView?.verticalScroller?.knobProportion
    }

    var remoteScrollerAlphaValues: [CGFloat] {
        remoteScrollView?.visiblePersistentScrollers.map(\.alphaValue) ?? []
    }

    var usesPersistentRemoteScrollers: Bool {
        guard let scrollView = remoteScrollView else { return false }
        return scrollView.horizontalScroller is PersistentRemoteScroller
            && scrollView.verticalScroller is PersistentRemoteScroller
    }

    var remoteScrollersAreManagedByScrollView: Bool {
        guard let scrollView = remoteScrollView,
              let horizontalScroller = scrollView.horizontalScroller,
              let verticalScroller = scrollView.verticalScroller else { return false }
        return horizontalScroller.superview === scrollView
            && verticalScroller.superview === scrollView
    }

    var usesNativeRemoteScrollers: Bool {
        guard let scrollbars = remoteScrollView?.visiblePersistentScrollers,
              !scrollbars.isEmpty else { return false }
        return scrollbars.allSatisfy {
            $0.scrollerStyle == .legacy && $0.knobStyle == .light
        }
    }

    var remoteScrollerFrames: [CGRect] {
        remoteScrollView?.visiblePersistentScrollers.map(\.frame) ?? []
    }

    var remoteScrollersOverlapCanvasViewport: Bool {
        remoteScrollView?.persistentScrollersOverlapContentView == true
    }

    var remoteScrollerKnobRects: [CGRect] {
        remoteScrollView?.visiblePersistentScrollers.map(\.renderedKnobRect) ?? []
    }

    var remoteScrollersHaveNativeActions: Bool {
        guard let scrollbars = remoteScrollView?.visiblePersistentScrollers,
              !scrollbars.isEmpty else { return false }
        return scrollbars.allSatisfy {
            $0.isEnabled && $0.target != nil && $0.action != nil
        }
    }

    func prepareRemoteWindowForConnection() -> RemoteDesktopSize? {
        openRemoteWindow(show: false)
        remoteWindowController?.window?.contentView?.layoutSubtreeIfNeeded()
        let target = selectedDesktopSize()
        preparedDesktopScaleFactor = selectedDesktopScaleFactor()
        lastRequestedDesktopSize = target
        if let target {
            remoteCanvas?.primeInitialDynamicResolution(target)
            FarframeLog.logger(for: .session).info(
                "Prepared initial remote desktop size \(target.width, privacy: .public)x\(target.height, privacy: .public)"
            )
        }
        return target
    }

    func openRemoteWindow(show: Bool = true) {
        if let window = remoteWindowController?.window {
            if show {
                window.makeKeyAndOrderFront(nil)
                window.makeFirstResponder(remoteCanvas)
                FarframeLog.logger(for: .session).info("Remote session window opened")
            }
            return
        }

        let canvas = RemoteCanvasView(frame: NSRect(x: 0, y: 0, width: 1024, height: 640))
        canvas.presentationRate = presentationRate
        canvas.shortcutPolicies = shortcutPolicies
        canvas.enhancedCaptureEnabled = enhancedCaptureEnabled
        canvas.enhancedCapturePermissionGranted = enhancedCapturePermissionGranted
        canvas.sessionIsConnected = sessionIsConnected
        canvas.toolsTouchReady = toolsTouchReady
        canvas.trackpadApplicationGestureConfiguration = trackpadApplicationGestureConfiguration
        canvas.onInput = onInput
        canvas.onViewportResize = { [weak self] size in
            guard let self,
                  resolution == .fitWindow,
                  !isLiveResizingWindow,
                  !isFullScreenTransitioning else { return }
            handleViewportResize(size)
        }
        canvas.onShortcutCaptureStatusChange = { [weak self] status in
            guard let self else { return }
            shortcutCaptureStatus = status
            updateCaptureToolbar()
        }
        remoteCanvas = canvas
        if let pendingDesktopSize {
            canvas.announceDesktopSize(pendingDesktopSize)
        }
        let scrollView = PersistentRemoteScrollView(frame: canvas.frame)
        scrollView.drawsBackground = false
        scrollView.backgroundColor = .clear
        scrollView.borderType = .noBorder
        scrollView.hasHorizontalScroller = false
        scrollView.hasVerticalScroller = false
        scrollView.autohidesScrollers = false
        scrollView.scrollerStyle = .legacy
        scrollView.documentView = canvas
        remoteScrollView = scrollView

        let toolbar = makeRemoteToolbar()
        let container = RemoteSessionContainerView(
            scrollView: scrollView,
            toolbar: toolbar
        )
        remoteContainerView = container

        let initialContentSize = RemoteWindowChromeMetrics.contentSize(
            forViewport: canvas.frame.size
        )
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: initialContentSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = displayedSessionTitle
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = true
        window.contentView = container
        window.center()
        window.delegate = self
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.tabbingMode = .disallowed
        window.setFrameAutosaveName("FarframeRemoteSessionWindow")

        let controller = NSWindowController(window: window)
        remoteWindowController = controller
        applyResolutionMode(requestRemoteResolution: false)
        if show {
            controller.showWindow(nil)
            window.invalidateShadow()
            window.makeFirstResponder(canvas)
            if shouldRequestViewportWhenWindowOpens {
                requestCurrentViewportResolution()
            }
            FarframeLog.logger(for: .session).info("Remote session window opened")
        }
    }

    func announceDesktopSize(_ size: RemoteDesktopSize) {
        pendingDesktopSize = size
        remoteCanvas?.announceDesktopSize(size)
    }

    func display(
        desktopSize: RemoteDesktopSize,
        dirtyRect: RemoteFrameRect,
        pixels: UnsafeRawBufferPointer,
        bytesPerRow: Int,
        sequenceNumber: UInt64
    ) {
        pendingDesktopSize = desktopSize
        remoteCanvas?.display(
            desktopSize: desktopSize,
            dirtyRect: dirtyRect,
            pixels: pixels,
            bytesPerRow: bytesPerRow,
            sequenceNumber: sequenceNumber
        )
    }

    func applyCursorUpdate(_ update: RemoteCursorUpdate) {
        remoteCanvas?.applyCursorUpdate(update)
    }

    func requestCurrentViewportResolution() {
        shouldRequestViewportWhenWindowOpens = true
        guard remoteCanvas != nil else {
            FarframeLog.logger(for: .session).info(
                "Deferring initial dynamic resolution until the remote window opens"
            )
            return
        }
        remoteWindowController?.window?.contentView?.layoutSubtreeIfNeeded()
        if monitorSelection == .window,
           selectedDesktopSize() == lastRequestedDesktopSize {
            return
        }
        requestSelectedResolution(force: true)
    }

    func displayControlDidBecomeReady() {
        requestCurrentViewportResolution()
    }

    private func handleViewportResize(_ size: RemoteDesktopSize) {
        onViewportResize?(size)
        if resolution.desktopSize != nil {
            let layout = RemoteMonitorLayout(
                left: 0,
                top: 0,
                width: size.width,
                height: size.height,
                desktopScaleFactor: 100,
                deviceScaleFactor: 100,
                primary: true
            ).map { [$0] }
            if let layout {
                onViewportLayout?(layout)
                lastRequestedDesktopSize = size
            }
            return
        }
        let backingScale = remoteWindowController?.window?.backingScaleFactor
            ?? NSScreen.main?.backingScaleFactor
            ?? 1
        guard let layout = RemoteMonitorLayoutPolicy.targetLayout(
            selection: monitorSelection,
            canvasSize: remoteCanvas?.bounds.size ?? CGSize(
                width: CGFloat(size.width) / backingScale,
                height: CGFloat(size.height) / backingScale
            ),
            backingScale: backingScale,
            windowScreen: remoteWindowController?.window?.screen
        ) else {
            return
        }
        onViewportLayout?(layout)
        lastRequestedDesktopSize = size
    }

    @discardableResult
    func closeRemoteWindow() -> Bool {
        guard let window = remoteWindowController?.window else { return false }
        guard !closesAfterFullScreenExit else { return true }
        if RemoteWindowClosePolicy.requiresFullScreenExit(styleMask: window.styleMask) {
            closesAfterFullScreenExit = true
            window.toggleFullScreen(nil)
        } else {
            window.close()
        }
        return true
    }

    func updateClipboardFileTransfer(progress: ClipboardTransferProgress?) {
        remoteToolbar?.updateClipboardFileTransfer(progress: progress)
        remoteContainerView?.setFloatingToolbarPinned(progress != nil)
    }

    func showToast(title: String, message: String, symbolName: String) {
        guard let remoteContainerView else { return }
        toastDismissTask?.cancel()
        remoteContainerView.showToast(
            title: title,
            message: message,
            symbolName: symbolName,
            animated: true
        )
        let duration = toastDisplayDuration
        toastDismissTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: duration)
            } catch {
                return
            }
            guard let self else { return }
            remoteContainerView.hideToast(animated: true)
            toastDismissTask = nil
        }
    }

    private func makeRemoteToolbar() -> RemoteSessionToolbarView {
        let toolbar = RemoteSessionToolbarView(
            title: displayedSessionTitle,
            resolution: resolution
        )
        toolbar.onToggleKeyboardCapture = { [weak self] in
            self?.toggleKeyboardCapture()
        }
        toolbar.onResolutionChange = { [weak self] resolution in
            guard let self else { return }
            self.resolution = resolution
            remoteWindowController?.window?.makeFirstResponder(remoteCanvas)
        }
        toolbar.onCopyToolsInstallerToWindows = { [weak self] in
            self?.copyToolsInstallerToWindows()
        }
        toolbar.onOpenToolsInstallerDirectory = { [weak self] in
            self?.openToolsInstallerDirectory()
        }
        toolbar.onCancelClipboardFileTransfer = { [weak self] in
            self?.onCancelClipboardFileTransfer?()
        }
        toolbar.onToggleFullScreen = { [weak self] in
            self?.toggleRemoteWindowFullScreen()
        }
        toolbar.onDisconnect = { [weak self] in
            self?.onDisconnectRequested?()
        }
        toolbar.setFullScreenAvailable(resolution == .fitWindow)
        toolbar.updateCaptureStatus(remoteCanvas?.shortcutCaptureStatus ?? shortcutCaptureStatus)
        remoteToolbar = toolbar
        updateToolsToolbar()
        return toolbar
    }

    @objc func copyToolsInstallerToWindows() {
        guard toolsInstallerPackageAvailable, toolsInstallerClipboardAvailable else { return }
        onCopyToolsInstallerToWindows?()
        remoteWindowController?.window?.makeFirstResponder(remoteCanvas)
    }

    @objc func openToolsInstallerDirectory() {
        guard toolsInstallerPackageAvailable else { return }
        onOpenToolsInstallerDirectory?()
        remoteWindowController?.window?.makeFirstResponder(remoteCanvas)
    }

    private func updateToolsToolbar() {
        remoteToolbar?.updateTools(
            connectionState: toolsConnectionState,
            installerPackageAvailable: toolsInstallerPackageAvailable,
            installerClipboardAvailable: toolsInstallerClipboardAvailable
        )
    }

    @objc private func toggleKeyboardCapture() {
        guard let canvas = remoteCanvas else { return }
        canvas.setKeyboardCaptureEnabled(!canvas.keyboardCaptureEnabled)
        if canvas.keyboardCaptureEnabled {
            remoteWindowController?.window?.makeFirstResponder(canvas)
        }
    }

    private func updateCaptureToolbar(
        displayedStatus: ShortcutCaptureStatus? = nil
    ) {
        remoteToolbar?.updateCaptureStatus(displayedStatus ?? shortcutCaptureStatus)
    }

    func performToolbarDisconnect() {
        remoteToolbar?.performDisconnect()
    }

    func performToolbarFullScreenToggle() {
        remoteToolbar?.performToggleFullScreen()
    }

    private func toggleRemoteWindowFullScreen() {
        guard let window = remoteWindowController?.window,
              resolution == .fitWindow || isPresentingFullScreen(window: window) else { return }
        window.toggleFullScreen(nil)
    }

    func windowWillClose(_ notification: Notification) {
        guard notification.object as? NSWindow === remoteWindowController?.window else {
            return
        }
        remoteCanvas?.deactivateInputHandling()
        remoteCanvas?.onInput = nil
        remoteCanvas?.onViewportResize = nil
        remoteCanvas?.onShortcutCaptureStatusChange = nil
        remoteWindowController = nil
        remoteCanvas = nil
        remoteScrollView = nil
        remoteContainerView = nil
        remoteToolbar = nil
        pendingDesktopSize = nil
        requestedInitialViewportAfterWindowReady = false
        shouldRequestViewportWhenWindowOpens = false
        isLiveResizingWindow = false
        isFullScreenTransitioning = false
        closesAfterFullScreenExit = false
        lastRequestedDesktopSize = nil
        preparedDesktopScaleFactor = 100
        toastDismissTask?.cancel()
        toastDismissTask = nil
        shortcutCaptureStatus = .inactive
        FarframeLog.logger(for: .session).info("Remote session window closed")
        onWindowClosed?()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        guard notification.object as? NSWindow === remoteWindowController?.window,
              !requestedInitialViewportAfterWindowReady else {
            return
        }
        requestedInitialViewportAfterWindowReady = true
        remoteWindowController?.window?.contentView?.layoutSubtreeIfNeeded()
        requestCurrentViewportResolution()
    }

    func windowDidResize(_ notification: Notification) {
        guard notification.object as? NSWindow === remoteWindowController?.window else { return }
        layoutCanvasForResolution()
    }

    func windowWillStartLiveResize(_ notification: Notification) {
        guard notification.object as? NSWindow === remoteWindowController?.window else { return }
        beginRemoteWindowLiveResize()
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        guard notification.object as? NSWindow === remoteWindowController?.window else { return }
        finishRemoteWindowLiveResize()
    }

    func beginRemoteWindowLiveResize() {
        isLiveResizingWindow = true
    }

    func finishRemoteWindowLiveResize() {
        guard isLiveResizingWindow else { return }
        isLiveResizingWindow = false
        layoutCanvasForResolution()
        guard resolution == .fitWindow else { return }
        requestSelectedResolution(force: true)
    }

    func windowWillEnterFullScreen(_ notification: Notification) {
        guard notification.object as? NSWindow === remoteWindowController?.window else { return }
        beginRemoteWindowFullScreenTransition(isFullScreen: true)
    }

    func window(
        _ window: NSWindow,
        willUseFullScreenPresentationOptions proposedOptions: NSApplication.PresentationOptions
    ) -> NSApplication.PresentationOptions {
        guard window === remoteWindowController?.window else { return proposedOptions }
        return RemoteFullScreenPresentationPolicy.options(
            proposed: proposedOptions,
            immersive: immersiveFullScreenEnabled
        )
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        guard notification.object as? NSWindow === remoteWindowController?.window else { return }
        finishRemoteWindowFullScreenTransition(isFullScreen: true)
    }

    func windowWillExitFullScreen(_ notification: Notification) {
        guard notification.object as? NSWindow === remoteWindowController?.window else { return }
        beginRemoteWindowFullScreenTransition(isFullScreen: false)
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              window === remoteWindowController?.window else { return }
        finishRemoteWindowFullScreenTransition(isFullScreen: false)
        if closesAfterFullScreenExit {
            closesAfterFullScreenExit = false
            window.close()
        }
    }

    func beginRemoteWindowFullScreenTransition(isFullScreen: Bool) {
        isFullScreenTransitioning = true
        applyFullScreenPresentation(isFullScreen: isFullScreen, requestRemoteResolution: false)
    }

    func finishRemoteWindowFullScreenTransition(isFullScreen: Bool) {
        applyFullScreenPresentation(isFullScreen: isFullScreen, requestRemoteResolution: false)
        updateNativeFullScreenAvailability(isFullScreen: isFullScreen)
        remoteWindowController?.window?.contentView?.layoutSubtreeIfNeeded()
        layoutCanvasForResolution()
        isFullScreenTransitioning = false
        guard resolution == .fitWindow else { return }
        requestSelectedResolution(force: true)
    }

    func applyFullScreenPresentation(
        isFullScreen: Bool,
        requestRemoteResolution: Bool = true
    ) {
        let immersive = isFullScreen && immersiveFullScreenEnabled
        guard remoteContainerView?.isFullScreenPresentation != isFullScreen
                || remoteContainerView?.isImmersiveFullScreenPresentation != immersive else {
            return
        }
        remoteContainerView?.setFullScreenPresentation(
            isFullScreen,
            immersive: immersive
        )
        remoteWindowController?.window?.contentView?.layoutSubtreeIfNeeded()
        layoutCanvasForResolution()
        guard requestRemoteResolution, resolution == .fitWindow else { return }
        requestSelectedResolution(force: true)
    }

    private func applyResolutionMode(requestRemoteResolution: Bool) {
        guard let window = remoteWindowController?.window else { return }
        window.styleMask.insert(.resizable)
        let isFullScreen = isPresentingFullScreen(window: window)
        updateNativeFullScreenAvailability(isFullScreen: isFullScreen)
        layoutCanvasForResolution(
            resizeWindow: resolution != .fitWindow && !isFullScreen
        )
        remoteToolbar?.updateResolution(resolution)
        if requestRemoteResolution {
            requestSelectedResolution(force: true)
        }
    }

    private func layoutCanvasForResolution(resizeWindow: Bool = false) {
        guard let canvas = remoteCanvas,
              let scrollView = remoteScrollView,
              remoteWindowController?.window != nil else { return }
        if let fixedSize = resolution.desktopSize {
            let documentSize = NSSize(
                width: CGFloat(fixedSize.width),
                height: CGFloat(fixedSize.height)
            )
            // Remove the overlay controls before measuring the viewport so a
            // resolution transition starts from one deterministic layout.
            scrollView.setPersistentScrollersVisible(horizontal: false, vertical: false)
            if resizeWindow {
                resizeWindowForFixedResolution(documentSize)
            }
            remoteWindowController?.window?.contentView?.layoutSubtreeIfNeeded()
            canvas.autoresizingMask = []
            canvas.setFrameSize(documentSize)
            canvas.setScalingMode(.fit)
            scrollView.scrollerStyle = .legacy
            let viewportSize = scrollView.contentSize
            scrollView.setPersistentScrollersVisible(
                horizontal: documentSize.width > viewportSize.width + 0.5,
                vertical: documentSize.height > viewportSize.height + 0.5
            )
            (scrollView.contentView as? TopLeftRemoteClipView)?.scrollToDocumentTopLeft()
            scrollView.reflectScrolledClipView(scrollView.contentView)
        } else {
            scrollView.setPersistentScrollersVisible(horizontal: false, vertical: false)
            scrollView.autohidesScrollers = false
            scrollView.scrollerStyle = .legacy
            canvas.autoresizingMask = [.width, .height]
            canvas.setFrameSize(scrollView.contentSize)
            canvas.setScalingMode(.actualPixels)
            scrollView.contentView.scroll(to: canvas.frame.origin)
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
    }

    private func isPresentingFullScreen(window: NSWindow) -> Bool {
        remoteContainerView?.isFullScreenPresentation == true
            || window.styleMask.contains(.fullScreen)
    }

    private func updateNativeFullScreenAvailability(isFullScreen: Bool) {
        guard let window = remoteWindowController?.window else { return }
        let isAvailable = resolution == .fitWindow || isFullScreen
        if isAvailable {
            window.collectionBehavior.insert(.fullScreenPrimary)
        } else {
            window.collectionBehavior.remove(.fullScreenPrimary)
        }
        remoteToolbar?.setFullScreenAvailable(isAvailable)
    }

    private func resizeWindowForFixedResolution(_ documentSize: NSSize) {
        guard let window = remoteWindowController?.window else { return }
        let screen = window.screen ?? NSScreen.main
        let currentContentSize = window.contentView?.frame.size ?? window.contentLayoutRect.size
        let chromeWidth = max(0, window.frame.width - currentContentSize.width)
        let chromeHeight = max(0, window.frame.height - currentContentSize.height)
        let availableViewportSize = screen.map {
            RemoteWindowChromeMetrics.viewportSize(forContent: NSSize(
                width: max(200, $0.visibleFrame.width - chromeWidth),
                height: max(200, $0.visibleFrame.height - chromeHeight)
            ))
        } ?? documentSize
        let targetViewportSize = FixedResolutionViewportPolicy.targetSize(
            documentSize: documentSize,
            availableSize: availableViewportSize
        )
        let targetContentSize = RemoteWindowChromeMetrics.contentSize(
            forViewport: targetViewportSize
        )
        window.setContentSize(targetContentSize)
        if let visibleFrame = screen?.visibleFrame, !visibleFrame.contains(window.frame) {
            var constrainedFrame = window.frame
            let maximumOriginX = max(visibleFrame.minX, visibleFrame.maxX - constrainedFrame.width)
            let maximumOriginY = max(visibleFrame.minY, visibleFrame.maxY - constrainedFrame.height)
            constrainedFrame.origin.x = min(
                max(constrainedFrame.origin.x, visibleFrame.minX),
                maximumOriginX
            )
            constrainedFrame.origin.y = min(
                max(constrainedFrame.origin.y, visibleFrame.minY),
                maximumOriginY
            )
            window.setFrame(constrainedFrame, display: true)
        }
    }

    private func requestSelectedResolution(force: Bool) {
        guard let canvas = remoteCanvas else { return }
        if let fixedSize = resolution.desktopSize {
            handleViewportResize(fixedSize)
        } else if force {
            canvas.requestInitialDynamicResolution()
        }
    }

    private func selectedDesktopSize() -> RemoteDesktopSize? {
        if let fixedSize = resolution.desktopSize {
            return fixedSize
        }
        guard let canvas = remoteCanvas else { return nil }
        let backingScale = remoteWindowController?.window?.backingScaleFactor
            ?? NSScreen.main?.backingScaleFactor
            ?? 1
        return DynamicResolutionPolicy.targetSize(
            canvasSize: canvas.bounds.size,
            backingScale: backingScale
        )
    }

    private func selectedDesktopScaleFactor() -> Int {
        guard resolution.desktopSize == nil else { return 100 }
        let backingScale = remoteWindowController?.window?.backingScaleFactor
            ?? NSScreen.main?.backingScaleFactor
            ?? 1
        return DynamicResolutionPolicy.desktopScaleFactor(backingScale: backingScale)
    }
}
