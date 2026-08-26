import AppKit

enum RemoteToolbarInteractionPolicy {
    static func togglesWindowZoom(clickCount: Int) -> Bool {
        clickCount == 2
    }
}

enum RemoteToolbarVisibilityPolicy {
    static let safetyHorizontalInset: CGFloat = 28
    static let safetyBottomInset: CGFloat = 24

    static func keepsVisibleWhenPointerExits(
        locationY: CGFloat,
        containerMaximumY: CGFloat
    ) -> Bool {
        locationY >= containerMaximumY
    }

    static func safetyRegion(
        around toolbarFrame: CGRect,
        containerMaximumY: CGFloat
    ) -> CGRect {
        let minimumY = toolbarFrame.minY - safetyBottomInset
        return CGRect(
            x: toolbarFrame.minX - safetyHorizontalInset,
            y: minimumY,
            width: toolbarFrame.width + safetyHorizontalInset * 2,
            height: max(0, containerMaximumY - minimumY)
        )
    }

    static func keepsVisible(
        pointerLocation: CGPoint,
        toolbarFrame: CGRect,
        containerMaximumY: CGFloat,
        revealZoneHeight: CGFloat
    ) -> Bool {
        pointerLocation.y >= containerMaximumY - revealZoneHeight
            || safetyRegion(
                around: toolbarFrame,
                containerMaximumY: containerMaximumY
            ).contains(pointerLocation)
    }
}

enum RemoteToolbarControlMetrics {
    static let controlHeight: CGFloat = 32
    static let iconButtonWidth: CGFloat = 32
    static let capsuleHorizontalPadding: CGFloat = 10
    static let actionsSpacing: CGFloat = 8
    static let windowedTitleLeadingInset: CGFloat = 120
    static let fullScreenHorizontalInset: CGFloat = 12
    static let toolsSymbolName = "wrench.adjustable"
    static let resolutionSymbolName = "display"

}

@MainActor
private final class RemoteToolbarGlassButtonView: NSView {
    enum Shape {
        case circle
        case capsule
    }

    let button: NSButton
    private let shape: Shape
    private let effectView: NSView
    private let contentContainer = NSView()
    private let hoverHighlightView = NSView()
    private var hoverTrackingArea: NSTrackingArea?
    private let expectedHorizontalInset: CGFloat
    private var buttonLeadingConstraint: NSLayoutConstraint!
    private var buttonTrailingConstraint: NSLayoutConstraint!

    init(button: NSButton, shape: Shape) {
        self.button = button
        self.shape = shape
        expectedHorizontalInset = shape == .circle
            ? CGFloat(4)
            : RemoteToolbarControlMetrics.capsuleHorizontalPadding
        if #available(macOS 26.0, *) {
            let glassView = NSGlassEffectView()
            glassView.style = .regular
            glassView.tintColor = nil
            effectView = glassView
        } else {
            let visualEffectView = NSVisualEffectView()
            visualEffectView.material = .headerView
            visualEffectView.blendingMode = .withinWindow
            visualEffectView.state = .active
            effectView = visualEffectView
        }
        super.init(frame: .zero)

        translatesAutoresizingMaskIntoConstraints = false
        effectView.translatesAutoresizingMaskIntoConstraints = false
        effectView.wantsLayer = true
        effectView.layer?.cornerCurve = .continuous
        effectView.layer?.masksToBounds = true
        addSubview(effectView)

        contentContainer.translatesAutoresizingMaskIntoConstraints = false
        button.isBordered = false
        button.translatesAutoresizingMaskIntoConstraints = false
        if #available(macOS 26.0, *), let glassView = effectView as? NSGlassEffectView {
            glassView.contentView = contentContainer
        } else {
            effectView.addSubview(contentContainer)
        }

        hoverHighlightView.translatesAutoresizingMaskIntoConstraints = false
        hoverHighlightView.wantsLayer = true
        hoverHighlightView.layer?.backgroundColor = NSColor.labelColor
            .withAlphaComponent(0.12)
            .cgColor
        hoverHighlightView.layer?.cornerCurve = .continuous
        hoverHighlightView.alphaValue = 0
        contentContainer.addSubview(hoverHighlightView)
        contentContainer.addSubview(button)

        buttonLeadingConstraint = button.leadingAnchor.constraint(
            equalTo: contentContainer.leadingAnchor,
            constant: expectedHorizontalInset
        )
        buttonTrailingConstraint = button.trailingAnchor.constraint(
            equalTo: contentContainer.trailingAnchor,
            constant: -expectedHorizontalInset
        )

        NSLayoutConstraint.activate([
            effectView.leadingAnchor.constraint(equalTo: leadingAnchor),
            effectView.trailingAnchor.constraint(equalTo: trailingAnchor),
            effectView.topAnchor.constraint(equalTo: topAnchor),
            effectView.bottomAnchor.constraint(equalTo: bottomAnchor),
            contentContainer.leadingAnchor.constraint(equalTo: effectView.leadingAnchor),
            contentContainer.trailingAnchor.constraint(equalTo: effectView.trailingAnchor),
            contentContainer.topAnchor.constraint(equalTo: effectView.topAnchor),
            contentContainer.bottomAnchor.constraint(equalTo: effectView.bottomAnchor),
            hoverHighlightView.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            hoverHighlightView.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
            hoverHighlightView.topAnchor.constraint(equalTo: contentContainer.topAnchor),
            hoverHighlightView.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor),
            buttonLeadingConstraint,
            buttonTrailingConstraint,
            button.topAnchor.constraint(equalTo: contentContainer.topAnchor),
            button.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor),
            heightAnchor.constraint(equalToConstant: RemoteToolbarControlMetrics.controlHeight),
        ])
        if shape == .circle {
            widthAnchor.constraint(equalTo: heightAnchor).isActive = true
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize {
        switch shape {
        case .circle:
            NSSize(
                width: RemoteToolbarControlMetrics.iconButtonWidth,
                height: RemoteToolbarControlMetrics.controlHeight
            )
        case .capsule:
            NSSize(
                width: button.intrinsicContentSize.width
                    + RemoteToolbarControlMetrics.capsuleHorizontalPadding * 2,
                height: RemoteToolbarControlMetrics.controlHeight
            )
        }
    }

    override func layout() {
        super.layout()
        let radius = bounds.height / 2
        effectView.layer?.cornerRadius = radius
        hoverHighlightView.layer?.cornerRadius = radius
        if #available(macOS 26.0, *), let glassView = effectView as? NSGlassEffectView {
            glassView.cornerRadius = radius
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea {
            removeTrackingArea(hoverTrackingArea)
        }
        let trackingArea = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(trackingArea)
        hoverTrackingArea = trackingArea
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        setHoverHighlighted(true)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        setHoverHighlighted(false)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        hoverHighlightView.layer?.backgroundColor = NSColor.labelColor
            .withAlphaComponent(0.12)
            .cgColor
    }

    func contentDidChange() {
        invalidateIntrinsicContentSize()
    }

    var usesNativeGlassShape: Bool {
        if #available(macOS 26.0, *) {
            guard let glassView = effectView as? NSGlassEffectView else { return false }
            return abs(glassView.cornerRadius - bounds.height / 2) <= 0.5
        }
        return effectView is NSVisualEffectView
            && effectView.layer?.cornerCurve == .continuous
    }

    var supportsMainWindowHoverHighlight: Bool {
        hoverHighlightView.superview === contentContainer
            && hoverHighlightView.layer?.cornerCurve == .continuous
    }

    var usesRequiredContentInsets: Bool {
        buttonLeadingConstraint.isActive
            && buttonTrailingConstraint.isActive
            && buttonLeadingConstraint.constant == expectedHorizontalInset
            && buttonTrailingConstraint.constant == -expectedHorizontalInset
    }

    private func setHoverHighlighted(_ highlighted: Bool) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            hoverHighlightView.animator().alphaValue = highlighted ? 1 : 0
        }
    }
}

struct ShortcutCaptureButtonAppearance: Equatable {
    let symbolName: String
    let toolTip: String
    let accessibilityLabel: String
}

extension ShortcutCaptureStatus {
    var buttonAppearance: ShortcutCaptureButtonAppearance {
        switch self {
        case .inactive:
            ShortcutCaptureButtonAppearance(
                symbolName: "keyboard",
                toolTip: String(localized: "远程画布未聚焦，macOS 快捷键在本地执行。"),
                accessibilityLabel: String(localized: "键盘捕获未启用")
            )
        case .basic:
            ShortcutCaptureButtonAppearance(
                symbolName: "keyboard.fill",
                toolTip: String(localized: "应用内快捷键捕获已启用。点按可释放。"),
                accessibilityLabel: String(localized: "应用内键盘捕获已启用")
            )
        case .enhanced:
            ShortcutCaptureButtonAppearance(
                symbolName: "keyboard.badge.ellipsis",
                toolTip: String(localized: "增强系统快捷键捕获已启用。点按可释放。"),
                accessibilityLabel: String(localized: "增强键盘捕获已启用")
            )
        case .degraded:
            ShortcutCaptureButtonAppearance(
                symbolName: "exclamationmark.triangle.fill",
                toolTip: String(localized: "增强捕获已降级为应用内捕获。移开焦点后可重试。"),
                accessibilityLabel: String(localized: "增强键盘捕获已降级")
            )
        case .released:
            ShortcutCaptureButtonAppearance(
                symbolName: "pause.circle.fill",
                toolTip: String(localized: "键盘捕获已释放。点按可恢复。"),
                accessibilityLabel: String(localized: "键盘捕获已释放")
            )
        }
    }
}

enum RemoteSessionToolbarPresentation: Equatable {
    case titlebar
    case fullScreenOverlay
}

@MainActor
final class RemoteSessionToolbarView: NSView {
    private let backgroundView: NSView = {
        if #available(macOS 26.0, *) {
            let view = NSGlassEffectView()
            view.style = .regular
            return view
        }
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .withinWindow
        view.state = .active
        return view
    }()
    private let titleLabel = NSTextField(labelWithString: "")
    private let resolutionControl = NSButton()
    private let resolutionMenu = NSMenu()
    private let toolsControl = NSButton()
    private let toolsMenu = NSMenu()
    private let keyboardCaptureMenuItem: NSMenuItem
    private let toolsStatusMenuItem: NSMenuItem
    private let toolsInstallerMenuItem: NSMenuItem
    private let toolsInstallerCopyMenuItem: NSMenuItem
    private let toolsInstallerFinderMenuItem: NSMenuItem
    private let clipboardStatusStack: NSStackView
    private let clipboardProgressIndicator = NSProgressIndicator()
    private let clipboardProgressLabel = NSTextField(labelWithString: "")
    private let clipboardCancelButton = NSButton()
    private let fullScreenButton = NSButton()
    private let disconnectButton = NSButton()
    private lazy var toolsButtonView = RemoteToolbarGlassButtonView(
        button: toolsControl,
        shape: .circle
    )
    private lazy var resolutionButtonView = RemoteToolbarGlassButtonView(
        button: resolutionControl,
        shape: .capsule
    )
    private lazy var fullScreenButtonView = RemoteToolbarGlassButtonView(
        button: fullScreenButton,
        shape: .capsule
    )
    private lazy var disconnectButtonView = RemoteToolbarGlassButtonView(
        button: disconnectButton,
        shape: .capsule
    )
    private lazy var clipboardCancelButtonView = RemoteToolbarGlassButtonView(
        button: clipboardCancelButton,
        shape: .circle
    )
    private var actionGlassContainer: NSView?
    private var leftGroupLeadingConstraint: NSLayoutConstraint!
    private(set) var presentation: RemoteSessionToolbarPresentation = .titlebar

    var onToggleKeyboardCapture: (@MainActor () -> Void)?
    var onResolutionChange: (@MainActor (RemoteResolutionOption) -> Void)?
    var onCopyToolsInstallerToWindows: (@MainActor () -> Void)?
    var onOpenToolsInstallerDirectory: (@MainActor () -> Void)?
    var onCancelClipboardFileTransfer: (@MainActor () -> Void)?
    var onToggleFullScreen: (@MainActor () -> Void)?
    var onDisconnect: (@MainActor () -> Void)?

    var displayedTitle: String { titleLabel.stringValue }
    var displayedResolutionButtonTitle: String { resolutionControl.title }
    var displayedFullScreenButtonTitle: String { fullScreenButton.title }
    var displayedDisconnectButtonTitle: String { disconnectButton.title }
    var clipboardStatusIsVisible: Bool { !clipboardStatusStack.isHidden }
    var clipboardProgressValue: Double? {
        clipboardProgressIndicator.isHidden ? nil : clipboardProgressIndicator.doubleValue
    }
    var toolsInstallerMenuIsAvailable: Bool { toolsInstallerMenuItem.isEnabled }
    var toolsInstallerSubmenuTitles: [String] {
        toolsInstallerMenuItem.submenu?.items.map(\.title) ?? []
    }
    var toolsInstallerCopyMenuIsAvailable: Bool { toolsInstallerCopyMenuItem.isEnabled }
    var toolsInstallerSubmenuAutoenablesItems: Bool? {
        toolsInstallerMenuItem.submenu?.autoenablesItems
    }
    var toolsConnectionStatusTitle: String { toolsStatusMenuItem.title }
    var hasDisconnectButton: Bool { disconnectButton.superview != nil }
    var hasFullScreenButton: Bool { fullScreenButton.superview != nil }
    var usesSolidFullScreenBackground: Bool {
        presentation == .fullScreenOverlay
            && backgroundView.alphaValue > 0.99
            && backgroundView.layer?.backgroundColor != nil
    }
    var usesLiquidGlassFullScreenBackground: Bool {
        guard presentation == .fullScreenOverlay,
              backgroundView.alphaValue > 0.99 else { return false }
        if #available(macOS 26.0, *) {
            return backgroundView is NSGlassEffectView
        }
        return backgroundView is NSVisualEffectView
    }
    var usesAdaptiveNeutralBackground: Bool {
        if usesLiquidGlassFullScreenBackground { return true }
        guard let backgroundColor = backgroundView.layer?.backgroundColor else { return false }
        return CFEqual(backgroundColor, resolvedThemeBackgroundColor)
    }
    var fullScreenShadowIsVisible: Bool {
        presentation == .fullScreenOverlay && (layer?.shadowOpacity ?? 0) > 0
    }
    var usesMainWindowCapsuleControlStyle: Bool {
        let buttons = [
            toolsControl,
            resolutionControl,
            fullScreenButton,
            disconnectButton,
            clipboardCancelButton,
        ]
        let glassShapes = [
            toolsButtonView,
            resolutionButtonView,
            fullScreenButtonView,
            disconnectButtonView,
            clipboardCancelButtonView,
        ]
        return buttons.allSatisfy { $0.controlSize == .regular && !$0.isBordered }
            && glassShapes.allSatisfy(\.usesNativeGlassShape)
            && glassShapes.allSatisfy(\.supportsMainWindowHoverHighlight)
            && glassShapes.allSatisfy(\.usesRequiredContentInsets)
            && buttons.allSatisfy { $0.symbolConfiguration != nil }
            && actionGlassContainer != nil
    }
    var usesRequestedMenuButtonContent: Bool {
        toolsControl.imagePosition == .imageOnly
            && resolutionControl.imagePosition == .imageLeading
            && toolsControl.image != nil
            && resolutionControl.image != nil
            && toolsButtonView.frame.width == RemoteToolbarControlMetrics.iconButtonWidth
            && !resolutionControl.title.isEmpty
    }
    var actionMenusUseStandardGlassButtons: Bool {
        type(of: toolsControl) == NSButton.self
            && type(of: resolutionControl) == NSButton.self
            && toolsControl.cell is NSButtonCell
            && resolutionControl.cell is NSButtonCell
            && !(toolsControl.cell is NSPopUpButtonCell)
            && !(resolutionControl.cell is NSPopUpButtonCell)
    }
    var titleIsLeftAligned: Bool {
        titleLabel.alignment == .left
            && leftGroupLeadingConstraint.constant == titleLeadingInset(for: presentation)
    }
    var primaryControlHeights: [CGFloat] {
        [disconnectButtonView, toolsButtonView, resolutionButtonView, fullScreenButtonView]
            .map(\.frame.height)
    }
    var usesRequestedControlOrder: Bool {
        func minimumX(of view: NSView) -> CGFloat {
            view.convert(view.bounds, to: self).minX
        }
        return minimumX(of: disconnectButtonView) < minimumX(of: titleLabel)
            && minimumX(of: titleLabel) < minimumX(of: toolsButtonView)
            && minimumX(of: toolsButtonView) < minimumX(of: resolutionButtonView)
            && minimumX(of: resolutionButtonView) < minimumX(of: fullScreenButtonView)
            && keyboardCaptureMenuItem.menu === toolsMenu
    }
    var usesHomeWindowButtonShapes: Bool {
        abs(toolsButtonView.frame.width - toolsButtonView.frame.height) <= 0.5
            && disconnectButton.imagePosition == .imageLeading
            && resolutionControl.imagePosition == .imageLeading
            && fullScreenButton.imagePosition == .imageLeading
            && disconnectButtonView.frame.width > disconnectButtonView.frame.height
            && resolutionButtonView.frame.width > resolutionButtonView.frame.height
            && fullScreenButtonView.frame.width > fullScreenButtonView.frame.height
    }

    override var mouseDownCanMoveWindow: Bool {
        presentation == .titlebar
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hitView = super.hitTest(point)
        return hitView is NSTextField ? self : hitView
    }

    init(title: String, resolution: RemoteResolutionOption) {
        keyboardCaptureMenuItem = NSMenuItem(
            title: String(localized: "键盘捕获"),
            action: nil,
            keyEquivalent: ""
        )
        toolsStatusMenuItem = NSMenuItem(
            title: Self.toolsConnectionStatusTitle(for: .unavailable),
            action: nil,
            keyEquivalent: ""
        )
        toolsInstallerMenuItem = NSMenuItem(
            title: String(localized: "安装 Tools 工具"),
            action: nil,
            keyEquivalent: ""
        )
        toolsInstallerCopyMenuItem = NSMenuItem(
            title: String(localized: "复制到 Windows 剪贴板"),
            action: nil,
            keyEquivalent: ""
        )
        toolsInstallerFinderMenuItem = NSMenuItem(
            title: String(localized: "在“访达”中打开安装包目录"),
            action: nil,
            keyEquivalent: ""
        )
        clipboardStatusStack = NSStackView(
            views: [clipboardProgressIndicator, clipboardProgressLabel, clipboardCancelButton]
        )
        super.init(frame: .zero)
        configure(title: title, resolution: resolution)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func mouseDown(with event: NSEvent) {
        guard presentation == .titlebar else {
            super.mouseDown(with: event)
            return
        }
        guard RemoteToolbarInteractionPolicy.togglesWindowZoom(clickCount: event.clickCount) else {
            if let window {
                window.performDrag(with: event)
            } else {
                super.mouseDown(with: event)
            }
            return
        }
        window?.zoom(nil)
    }

    override func layout() {
        super.layout()
        let cornerRadius = bounds.height / 2
        backgroundView.layer?.cornerRadius = cornerRadius
        if #available(macOS 26.0, *), let glassView = backgroundView as? NSGlassEffectView {
            glassView.cornerRadius = cornerRadius
        }
        layer?.shadowPath = CGPath(
            roundedRect: bounds,
            cornerWidth: cornerRadius,
            cornerHeight: cornerRadius,
            transform: nil
        )
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateThemeColors()
    }

    func setPresentation(_ presentation: RemoteSessionToolbarPresentation) {
        self.presentation = presentation
        leftGroupLeadingConstraint.constant = titleLeadingInset(for: presentation)
        switch presentation {
        case .titlebar:
            backgroundView.alphaValue = 0
            layer?.shadowOpacity = 0
            titleLabel.textColor = .labelColor
            clipboardProgressLabel.textColor = .secondaryLabelColor
        case .fullScreenOverlay:
            alphaValue = 1
            backgroundView.alphaValue = 1
            layer?.shadowOpacity = 0.42
        }
        updateThemeColors()
        updateFullScreenButtonAppearance()
    }

    func updateTitle(_ title: String) {
        titleLabel.stringValue = title
    }

    func updateResolution(_ resolution: RemoteResolutionOption) {
        let selectedIndex = RemoteResolutionOption.allCases.firstIndex(of: resolution) ?? 0
        for item in resolutionMenu.items {
            item.state = item.tag == selectedIndex ? .on : .off
        }
        resolutionControl.title = "\(resolution.title)  ▾"
        resolutionControl.toolTip = resolution.title
        resolutionButtonView.contentDidChange()
    }

    func updateCaptureStatus(_ status: ShortcutCaptureStatus) {
        let appearance = status.buttonAppearance
        keyboardCaptureMenuItem.image = NSImage(
            systemSymbolName: appearance.symbolName,
            accessibilityDescription: appearance.accessibilityLabel
        ) ?? NSImage(
            systemSymbolName: "keyboard",
            accessibilityDescription: appearance.accessibilityLabel
        )
        keyboardCaptureMenuItem.title = appearance.accessibilityLabel
        keyboardCaptureMenuItem.toolTip = appearance.toolTip
    }

    func updateTools(
        connectionState: ToolsConnectionState,
        installerPackageAvailable: Bool,
        installerClipboardAvailable: Bool
    ) {
        toolsStatusMenuItem.title = Self.toolsConnectionStatusTitle(for: connectionState)
        toolsInstallerMenuItem.isEnabled = installerPackageAvailable
        toolsInstallerCopyMenuItem.title = installerClipboardAvailable
            ? String(localized: "复制到 Windows 剪贴板")
            : String(localized: "复制到 Windows 剪贴板（未启用文件剪贴板）")
        toolsInstallerCopyMenuItem.isEnabled = installerPackageAvailable &&
            installerClipboardAvailable
        toolsInstallerFinderMenuItem.isEnabled = installerPackageAvailable
        toolsInstallerMenuItem.toolTip = installerPackageAvailable
            ? String(localized: "复制或在访达中查看 Tools 安装包")
            : String(localized: "当前 App 未包含可验证的 Tools 安装包")
        toolsInstallerCopyMenuItem.toolTip = installerClipboardAvailable
            ? String(localized: "复制 MSI 后在 Windows 资源管理器中粘贴")
            : String(localized: "当前会话未启用从 Mac 到 Windows 的文件剪贴板")
    }

    func updateClipboardFileTransfer(progress: ClipboardTransferProgress?) {
        let hasStatus = progress != nil
        clipboardStatusStack.isHidden = !hasStatus
        clipboardProgressIndicator.isHidden = progress == nil
        clipboardProgressLabel.isHidden = progress == nil
        clipboardCancelButton.isHidden = !hasStatus
        guard let progress else { return }

        clipboardProgressIndicator.minValue = 0
        clipboardProgressIndicator.maxValue = Double(max(1, progress.totalBytes))
        clipboardProgressIndicator.doubleValue = Double(progress.completedBytes)
        let direction = progress.direction == .macToWindows
            ? String(localized: "发送")
            : String(localized: "接收")
        let completed = ByteCountFormatter.string(
            fromByteCount: Int64(clamping: progress.completedBytes),
            countStyle: .file
        )
        let total = ByteCountFormatter.string(
            fromByteCount: Int64(clamping: progress.totalBytes),
            countStyle: .file
        )
        clipboardProgressLabel.stringValue = progress.failed
            ? String(localized: "文件传输失败")
            : "\(direction) \(completed) / \(total)"
    }

    func performDisconnect() {
        onDisconnect?()
    }

    func performToggleFullScreen() {
        guard fullScreenButton.isEnabled else { return }
        onToggleFullScreen?()
    }

    func performResolutionSelection(_ resolution: RemoteResolutionOption) {
        guard let index = RemoteResolutionOption.allCases.firstIndex(of: resolution),
              let menuItem = resolutionMenu.item(withTag: index) else { return }
        selectResolution(menuItem)
    }

    func setFullScreenAvailable(_ available: Bool) {
        fullScreenButton.isEnabled = available
    }

    private func configure(title: String, resolution: RemoteResolutionOption) {
        wantsLayer = true
        layer?.masksToBounds = false

        backgroundView.wantsLayer = true
        backgroundView.layer?.cornerCurve = .continuous
        backgroundView.layer?.masksToBounds = true
        backgroundView.alphaValue = 0
        backgroundView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(backgroundView)

        titleLabel.stringValue = title
        titleLabel.font = .systemFont(ofSize: 13, weight: .medium)
        titleLabel.textColor = .labelColor
        titleLabel.alignment = .left
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let resolutionImage = toolbarSymbol(
            named: RemoteToolbarControlMetrics.resolutionSymbolName,
            accessibilityDescription: String(localized: "分辨率")
        )
        for (index, option) in RemoteResolutionOption.allCases.enumerated() {
            let item = NSMenuItem(
                title: option.title,
                action: #selector(selectResolution(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.tag = index
            resolutionMenu.addItem(item)
        }
        resolutionMenu.autoenablesItems = false
        resolutionControl.image = resolutionImage
        configureCapsuleButton(
            resolutionControl,
            action: #selector(showResolutionMenu(_:)),
            accessibilityLabel: String(localized: "分辨率")
        )
        updateResolution(resolution)

        configureToolsControl()
        configureClipboardStatus()

        fullScreenButton.image = NSImage(
            systemSymbolName: "arrow.up.left.and.arrow.down.right",
            accessibilityDescription: String(localized: "进入全屏")
        )
        configureCapsuleButton(
            fullScreenButton,
            action: #selector(toggleFullScreen),
            accessibilityLabel: String(localized: "进入全屏")
        )
        updateFullScreenButtonAppearance()
        fullScreenButton.identifier = NSUserInterfaceItemIdentifier(
            "remoteToolbar.fullScreen"
        )

        disconnectButton.title = String(localized: "断开")
        disconnectButton.image = NSImage(
            systemSymbolName: "rectangle.portrait.and.arrow.right",
            accessibilityDescription: String(localized: "断开连接")
        )
        configureCapsuleButton(
            disconnectButton,
            action: #selector(disconnect),
            accessibilityLabel: String(localized: "断开连接")
        )
        disconnectButton.contentTintColor = .systemRed
        disconnectButton.toolTip = String(localized: "断开远程会话")
        disconnectButton.identifier = NSUserInterfaceItemIdentifier("remoteToolbar.disconnect")

        let leftGroup = NSStackView(views: [disconnectButtonView, titleLabel])
        leftGroup.orientation = .horizontal
        leftGroup.alignment = .centerY
        leftGroup.spacing = 10
        leftGroup.translatesAutoresizingMaskIntoConstraints = false

        let rightGroup = NSStackView(
            views: [
                clipboardStatusStack,
                toolsButtonView,
                resolutionButtonView,
                fullScreenButtonView,
            ]
        )
        rightGroup.orientation = .horizontal
        rightGroup.alignment = .centerY
        rightGroup.spacing = RemoteToolbarControlMetrics.actionsSpacing
        rightGroup.translatesAutoresizingMaskIntoConstraints = false

        addSubview(leftGroup)
        let rightGroupHost: NSView
        if #available(macOS 26.0, *) {
            let glassContainer = NSGlassEffectContainerView()
            glassContainer.spacing = RemoteToolbarControlMetrics.actionsSpacing
            glassContainer.contentView = rightGroup
            glassContainer.translatesAutoresizingMaskIntoConstraints = false
            actionGlassContainer = glassContainer
            rightGroupHost = glassContainer
        } else {
            actionGlassContainer = rightGroup
            rightGroupHost = rightGroup
        }
        addSubview(rightGroupHost)
        leftGroupLeadingConstraint = leftGroup.leadingAnchor.constraint(
            equalTo: leadingAnchor,
            constant: titleLeadingInset(for: presentation)
        )
        NSLayoutConstraint.activate([
            backgroundView.leadingAnchor.constraint(equalTo: leadingAnchor),
            backgroundView.trailingAnchor.constraint(equalTo: trailingAnchor),
            backgroundView.topAnchor.constraint(equalTo: topAnchor),
            backgroundView.bottomAnchor.constraint(equalTo: bottomAnchor),
            leftGroupLeadingConstraint,
            leftGroup.centerYAnchor.constraint(equalTo: centerYAnchor),
            leftGroup.trailingAnchor.constraint(
                lessThanOrEqualTo: rightGroupHost.leadingAnchor,
                constant: -16
            ),
            rightGroupHost.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            rightGroupHost.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        if rightGroupHost !== rightGroup {
            NSLayoutConstraint.activate([
                rightGroup.leadingAnchor.constraint(equalTo: rightGroupHost.leadingAnchor),
                rightGroup.trailingAnchor.constraint(equalTo: rightGroupHost.trailingAnchor),
                rightGroup.topAnchor.constraint(equalTo: rightGroupHost.topAnchor),
                rightGroup.bottomAnchor.constraint(equalTo: rightGroupHost.bottomAnchor),
            ])
        }

        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowRadius = 18
        layer?.shadowOffset = CGSize(width: 0, height: -6)
        layer?.shadowOpacity = 0
    }

    private func configureImageButton(
        _ button: NSButton,
        action: Selector,
        accessibilityLabel: String
    ) {
        button.target = self
        button.action = action
        button.controlSize = .regular
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleProportionallyDown
        button.symbolConfiguration = NSImage.SymbolConfiguration(
            pointSize: 15,
            weight: .regular
        )
        button.contentTintColor = .labelColor
        button.setAccessibilityLabel(accessibilityLabel)
    }

    private func configureCapsuleButton(
        _ button: NSButton,
        action: Selector,
        accessibilityLabel: String
    ) {
        button.target = self
        button.action = action
        button.controlSize = .regular
        button.imagePosition = .imageLeading
        button.imageHugsTitle = true
        button.imageScaling = .scaleProportionallyDown
        button.symbolConfiguration = NSImage.SymbolConfiguration(
            pointSize: 15,
            weight: .regular
        )
        button.contentTintColor = .labelColor
        button.font = .systemFont(ofSize: 13, weight: .regular)
        button.setAccessibilityLabel(accessibilityLabel)
    }

    private func configureToolsControl() {
        let toolsImage = toolbarSymbol(
            named: RemoteToolbarControlMetrics.toolsSymbolName,
            accessibilityDescription: String(localized: "工具")
        )
        toolsStatusMenuItem.isEnabled = false
        let installMenu = NSMenu(title: toolsInstallerMenuItem.title)
        installMenu.autoenablesItems = false
        toolsInstallerCopyMenuItem.target = self
        toolsInstallerCopyMenuItem.action = #selector(copyToolsInstallerToWindows)
        toolsInstallerFinderMenuItem.target = self
        toolsInstallerFinderMenuItem.action = #selector(openToolsInstallerDirectory)
        installMenu.items = [toolsInstallerCopyMenuItem, toolsInstallerFinderMenuItem]
        toolsInstallerMenuItem.submenu = installMenu
        toolsMenu.autoenablesItems = false
        keyboardCaptureMenuItem.target = self
        keyboardCaptureMenuItem.action = #selector(toggleKeyboardCapture)
        keyboardCaptureMenuItem.isEnabled = true
        toolsMenu.addItem(keyboardCaptureMenuItem)
        toolsMenu.addItem(.separator())
        toolsMenu.addItem(toolsStatusMenuItem)
        toolsMenu.addItem(.separator())
        toolsMenu.addItem(toolsInstallerMenuItem)
        toolsControl.image = toolsImage
        configureImageButton(
            toolsControl,
            action: #selector(showToolsMenu(_:)),
            accessibilityLabel: String(localized: "工具")
        )
        toolsControl.toolTip = String(localized: "安装或管理 Farframe Tools")
    }

    private func configureClipboardStatus() {
        clipboardStatusStack.setViews(
            [clipboardProgressIndicator, clipboardProgressLabel, clipboardCancelButtonView],
            in: .leading
        )
        clipboardProgressIndicator.style = .bar
        clipboardProgressIndicator.controlSize = .small
        clipboardProgressIndicator.isIndeterminate = false
        clipboardProgressIndicator.translatesAutoresizingMaskIntoConstraints = false
        clipboardProgressIndicator.widthAnchor.constraint(equalToConstant: 90).isActive = true

        clipboardProgressLabel.font = .systemFont(ofSize: 10)
        clipboardProgressLabel.textColor = .secondaryLabelColor
        clipboardProgressLabel.lineBreakMode = .byTruncatingMiddle
        clipboardProgressLabel.translatesAutoresizingMaskIntoConstraints = false
        clipboardProgressLabel.widthAnchor.constraint(equalToConstant: 118).isActive = true

        clipboardCancelButton.image = NSImage(
            systemSymbolName: "xmark.circle",
            accessibilityDescription: nil
        )
        configureImageButton(
            clipboardCancelButton,
            action: #selector(cancelClipboardFileTransfer),
            accessibilityLabel: String(localized: "取消文件传输")
        )
        clipboardCancelButton.toolTip = String(localized: "取消文件传输")

        clipboardStatusStack.orientation = .horizontal
        clipboardStatusStack.alignment = .centerY
        clipboardStatusStack.spacing = 5
        clipboardStatusStack.isHidden = true
        clipboardProgressIndicator.isHidden = true
        clipboardProgressLabel.isHidden = true
        clipboardCancelButton.isHidden = true
    }

    private static func toolsConnectionStatusTitle(for state: ToolsConnectionState) -> String {
        switch state {
        case .unavailable:
            String(localized: "Tools 状态：未连接")
        case .channelOpen:
            String(localized: "Tools 状态：正在协商")
        case .ready:
            String(localized: "Tools 状态：已连接")
        }
    }

    @objc private func toggleKeyboardCapture() {
        onToggleKeyboardCapture?()
    }

    @objc private func selectResolution(_ sender: NSMenuItem) {
        let options = RemoteResolutionOption.allCases
        guard options.indices.contains(sender.tag) else { return }
        let resolution = options[sender.tag]
        updateResolution(resolution)
        onResolutionChange?(resolution)
    }

    @objc private func showResolutionMenu(_ sender: NSButton) {
        showMenu(resolutionMenu, from: sender)
    }

    @objc private func showToolsMenu(_ sender: NSButton) {
        showMenu(toolsMenu, from: sender)
    }

    @objc private func copyToolsInstallerToWindows() {
        onCopyToolsInstallerToWindows?()
    }

    @objc private func openToolsInstallerDirectory() {
        onOpenToolsInstallerDirectory?()
    }

    @objc private func cancelClipboardFileTransfer() {
        onCancelClipboardFileTransfer?()
    }

    @objc private func toggleFullScreen() {
        performToggleFullScreen()
    }

    @objc private func disconnect() {
        performDisconnect()
    }

    private func updateFullScreenButtonAppearance() {
        let isFullScreen = presentation == .fullScreenOverlay
        let accessibilityLabel = isFullScreen
            ? String(localized: "退出全屏")
            : String(localized: "进入全屏")
        let symbolName = isFullScreen
            ? "arrow.down.right.and.arrow.up.left"
            : "arrow.up.left.and.arrow.down.right"
        fullScreenButton.image = NSImage(
            systemSymbolName: symbolName,
            accessibilityDescription: accessibilityLabel
        )
        fullScreenButton.title = accessibilityLabel
        fullScreenButton.toolTip = accessibilityLabel
        fullScreenButton.setAccessibilityLabel(accessibilityLabel)
        fullScreenButtonView.contentDidChange()
    }

    private var resolvedThemeBackgroundColor: CGColor {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return isDark
            ? NSColor(calibratedWhite: 0.12, alpha: 0.96).cgColor
            : NSColor(calibratedWhite: 0.98, alpha: 0.96).cgColor
    }

    private func updateThemeColors() {
        if #available(macOS 26.0, *), let glassView = backgroundView as? NSGlassEffectView {
            glassView.tintColor = nil
            glassView.cornerRadius = bounds.height / 2
            backgroundView.layer?.backgroundColor = nil
        } else if backgroundView is NSVisualEffectView {
            backgroundView.layer?.backgroundColor = nil
        } else {
            backgroundView.layer?.backgroundColor = resolvedThemeBackgroundColor
        }
        guard presentation == .fullScreenOverlay else { return }
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        titleLabel.textColor = isDark ? .white : .labelColor
        clipboardProgressLabel.textColor = isDark
            ? NSColor.white.withAlphaComponent(0.72)
            : .secondaryLabelColor
    }

    private func titleLeadingInset(
        for presentation: RemoteSessionToolbarPresentation
    ) -> CGFloat {
        switch presentation {
        case .titlebar:
            RemoteToolbarControlMetrics.windowedTitleLeadingInset
        case .fullScreenOverlay:
            RemoteToolbarControlMetrics.fullScreenHorizontalInset
        }
    }

    private func toolbarSymbol(
        named symbolName: String,
        accessibilityDescription: String
    ) -> NSImage? {
        NSImage(
            systemSymbolName: symbolName,
            accessibilityDescription: accessibilityDescription
        )
    }

    private func showMenu(_ menu: NSMenu, from button: NSButton) {
        menu.popUp(
            positioning: nil,
            at: NSPoint(x: button.bounds.minX, y: button.bounds.minY - 4),
            in: button
        )
    }
}
