import CryptoKit
import Foundation

enum ToolsInstallerArchitecture: String, CaseIterable, Decodable, Equatable {
    case x64
    case arm64

    var bundleDirectoryName: String {
        "windows-\(rawValue)"
    }

    var developmentDirectoryName: String {
        rawValue
    }

    var displayName: String {
        switch self {
        case .x64: "x64"
        case .arm64: "ARM64"
        }
    }
}

struct ToolsInstallerManifest: Decodable, Equatable {
    let schemaVersion: Int
    let product: String
    let version: String
    let architecture: ToolsInstallerArchitecture
    let installer: String
    let sha256: String
    let signature: String
    let capabilities: [String]
}

struct ToolsInstallerPackage: Equatable {
    static let maximumInstallerBytes = 256 * 1024 * 1024
    static let productIdentifier = "farframe-tools"
    static let requiredCapabilities = [
        "tools-dvc-control-plane",
        "touchpad-gesture-injection",
    ]

    let directoryURL: URL
    let installerURL: URL
    let manifest: ToolsInstallerManifest

    static func locate(fileManager: FileManager = .default) -> ToolsInstallerPackage? {
        locateAll(fileManager: fileManager).first
    }

    static func locateAll(fileManager: FileManager = .default) -> [ToolsInstallerPackage] {
        ToolsInstallerArchitecture.allCases.compactMap { architecture in
            locate(architecture: architecture, fileManager: fileManager)
        }
    }

    private static func locate(
        architecture: ToolsInstallerArchitecture,
        fileManager: FileManager
    ) -> ToolsInstallerPackage? {
        var candidates: [URL] = []
        if let resources = Bundle.main.resourceURL {
            candidates.append(
                resources
                    .appendingPathComponent("FarframeTools", isDirectory: true)
                    .appendingPathComponent(architecture.bundleDirectoryName, isDirectory: true)
            )
        }
#if DEBUG
        if let configuredPath = ProcessInfo.processInfo.environment[
            "FARFRAME_TOOLS_DEVELOPMENT_PACKAGE_DIR"
        ],
           !configuredPath.isEmpty {
            candidates.append(URL(fileURLWithPath: configuredPath, isDirectory: true))
        }
        candidates.append(
            URL(fileURLWithPath: fileManager.currentDirectoryPath, isDirectory: true)
                .appendingPathComponent(
                    "tools/windows/dist/\(architecture.developmentDirectoryName)",
                    isDirectory: true
                )
        )
        candidates.append(
            URL(fileURLWithPath: fileManager.currentDirectoryPath, isDirectory: true)
                .appendingPathComponent(
                    ".release/FarframeTools/\(architecture.bundleDirectoryName)",
                    isDirectory: true
                )
        )
#endif
        return candidates.lazy.compactMap {
            try? load(
                from: $0,
                expectedArchitecture: architecture,
                fileManager: fileManager
            )
        }.first
    }

    static func load(
        from directoryURL: URL,
        expectedArchitecture: ToolsInstallerArchitecture? = nil,
        fileManager: FileManager = .default,
        allowDevelopmentUnsigned: Bool = _isDebugAssertConfiguration()
    ) throws -> ToolsInstallerPackage {
        let canonicalDirectory = directoryURL.standardizedFileURL.resolvingSymlinksInPath()
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: canonicalDirectory.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            throw ToolsInstallerPackageError.missingDirectory
        }

        let manifestURL = canonicalDirectory.appendingPathComponent("manifest.json")
        let manifestData = try Data(contentsOf: manifestURL, options: [.mappedIfSafe])
        guard manifestData.count <= 64 * 1024 else {
            throw ToolsInstallerPackageError.invalidManifest
        }
        let manifest = try JSONDecoder().decode(ToolsInstallerManifest.self, from: manifestData)
        guard manifest.schemaVersion == 1,
              manifest.product == productIdentifier,
              expectedArchitecture == nil || manifest.architecture == expectedArchitecture,
              manifest.capabilities == requiredCapabilities,
              isSimpleFileName(manifest.installer),
              manifest.installer.lowercased().hasSuffix(".msi"),
              manifest.sha256.count == 64,
              manifest.sha256.allSatisfy(\.isHexDigit),
              manifest.signature == "release-unsigned" ||
                (allowDevelopmentUnsigned && manifest.signature == "development-unsigned") else {
            throw ToolsInstallerPackageError.invalidManifest
        }

        let installerURL = canonicalDirectory
            .appendingPathComponent(manifest.installer, isDirectory: false)
            .standardizedFileURL
            .resolvingSymlinksInPath()
        guard installerURL.deletingLastPathComponent() == canonicalDirectory else {
            throw ToolsInstallerPackageError.invalidInstallerPath
        }
        let values = try installerURL.resourceValues(forKeys: [
            .isRegularFileKey,
            .fileSizeKey,
            .isSymbolicLinkKey,
        ])
        guard values.isRegularFile == true,
              values.isSymbolicLink != true,
              let fileSize = values.fileSize,
              fileSize > 0,
              fileSize <= maximumInstallerBytes else {
            throw ToolsInstallerPackageError.invalidInstaller
        }

        let actualHash = try sha256(of: installerURL)
        guard actualHash == manifest.sha256.lowercased() else {
            throw ToolsInstallerPackageError.hashMismatch
        }
        return ToolsInstallerPackage(
            directoryURL: canonicalDirectory,
            installerURL: installerURL,
            manifest: manifest
        )
    }

    private static func isSimpleFileName(_ value: String) -> Bool {
        !value.isEmpty &&
            value != "." &&
            value != ".." &&
            !value.contains("/") &&
            !value.contains("\\") &&
            !value.contains(":")
    }

    private static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let data = try handle.read(upToCount: 1024 * 1024), !data.isEmpty {
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

enum ToolsInstallerPackageError: Error, Equatable {
    case missingDirectory
    case invalidManifest
    case invalidInstallerPath
    case invalidInstaller
    case hashMismatch
}
