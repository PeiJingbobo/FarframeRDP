import AppKit
import SwiftUI

private struct FarframeGlassPanel: ViewModifier {
    let cornerRadius: CGFloat

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        } else {
            content
                .background(
                    .regularMaterial,
                    in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .stroke(.separator.opacity(0.55), lineWidth: 0.5)
                }
        }
    }
}

extension View {
    func farframeGlassPanel(cornerRadius: CGFloat = 18) -> some View {
        modifier(FarframeGlassPanel(cornerRadius: cornerRadius))
    }

    /// Gives auxiliary windows the same edge-to-edge material used by the
    /// connection library while leaving the system window responsible for the
    /// native continuous outer corners and shadow.
    func farframeWindowSurface() -> some View {
        modifier(FarframeWindowSurface())
    }

    func farframeWindowChrome() -> some View {
        background(FarframeWindowChromeConfigurator())
    }
}

enum FarframeWindowChromeMetrics {
    static let outerCornerRadius: CGFloat = 28
}

private struct FarframeWindowSurface: ViewModifier {
    func body(content: Content) -> some View {
        ZStack {
            FarframeWindowBackground()
            content
        }
        .toolbarBackground(.hidden, for: .windowToolbar)
        .farframeWindowChrome()
    }
}

/// SwiftUI's Settings and fixed-size Window scenes otherwise receive subtly
/// different AppKit title-bar geometry. Applying the same full-size content
/// configuration makes macOS own one consistent outer corner and shadow while
/// allowing sidebar material to extend behind the traffic-light controls.
private struct FarframeWindowChromeConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> WindowConfigurationView {
        WindowConfigurationView()
    }

    func updateNSView(_ nsView: WindowConfigurationView, context: Context) {
        nsView.configureWindow()
    }
}

private final class WindowConfigurationView: NSView {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        configureWindow()
    }

    func configureWindow() {
        guard let window else { return }
        window.styleMask.insert(.fullSizeContentView)
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = true
        window.toolbarStyle = .unified
        window.contentView?.wantsLayer = true
        window.contentView?.layer?.cornerRadius = FarframeWindowChromeMetrics.outerCornerRadius
        window.contentView?.layer?.cornerCurve = .continuous
        window.contentView?.layer?.masksToBounds = true
        window.invalidateShadow()
    }
}

struct FarframeWindowBackground: View {
    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
            LinearGradient(
                colors: [
                    Color.accentColor.opacity(0.10),
                    Color.clear,
                    Color.blue.opacity(0.04),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
        .ignoresSafeArea()
    }
}

/// AppKit chrome hosts the same background as the SwiftUI library window so
/// both windows keep one visual source of truth.
@MainActor
final class FarframeWindowBackgroundHostingView: NSHostingView<FarframeWindowBackground> {
    convenience init() {
        self.init(rootView: FarframeWindowBackground())
    }

    required init(rootView: FarframeWindowBackground) {
        super.init(rootView: rootView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
