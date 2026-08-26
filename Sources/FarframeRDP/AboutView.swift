import AppKit
import FarframeCore
import SwiftUI

enum FarframeWindowID {
    static let about = "about"
}

enum AboutWindowLayout {
    static let width: CGFloat = 520
    static let height: CGFloat = 500
    static let panelCornerRadius: CGFloat = 18
    static let titlebarClearance: CGFloat = 20
}

struct AboutApplicationMetadata: Equatable {
    let version: String
    let build: String
    let copyright: String

    static func current(bundle: Bundle = .main) -> Self {
        Self(
            version: bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—",
            build: bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—",
            copyright: bundle.object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String ?? ""
        )
    }
}

struct AboutView: View {
    private let metadata = AboutApplicationMetadata.current()

    var body: some View {
        VStack(spacing: 20) {
            appIdentity

            VStack(spacing: 0) {
                metadataRow("版本", value: metadata.version)
                Divider().padding(.leading, 16)
                metadataRow("构建", value: metadata.build)
                Divider().padding(.leading, 16)
                metadataRow("RDP 引擎", value: "FreeRDP \(NativeRuntime.freeRDPVersion)")
            }
            .farframeGlassPanel(cornerRadius: AboutWindowLayout.panelCornerRadius)

            Text("原生 macOS 远程桌面客户端，专注于可靠连接、安全凭据与明确的快捷键控制。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 410)

            if !metadata.copyright.isEmpty {
                Text(metadata.copyright)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 32)
        .padding(.top, 32 + AboutWindowLayout.titlebarClearance)
        .padding(.bottom, 32)
        .frame(width: AboutWindowLayout.width, height: AboutWindowLayout.height)
        .farframeWindowSurface()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("about.window")
    }

    private var appIdentity: some View {
        VStack(spacing: 12) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable()
                .scaledToFit()
                .frame(width: 92, height: 92)
                .accessibilityHidden(true)

            VStack(spacing: 3) {
                Text("Farframe RDP")
                    .font(.largeTitle.weight(.semibold))
                Text("远程桌面，贴近 Mac")
                    .font(.headline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func metadataRow(_ title: LocalizedStringKey, value: String) -> some View {
        HStack(spacing: 16) {
            Text(title)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .fontWeight(.medium)
                .textSelection(.enabled)
        }
        .padding(.horizontal, 18)
        .frame(height: 46)
    }
}

struct FarframeApplicationCommands: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("关于 Farframe RDP") {
                openWindow(id: FarframeWindowID.about)
            }
        }
    }
}

#Preview {
    AboutView()
}
