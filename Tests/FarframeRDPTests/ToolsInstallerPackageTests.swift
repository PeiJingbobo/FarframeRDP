import CryptoKit
import XCTest
@testable import FarframeRDP

final class ToolsInstallerPackageTests: XCTestCase {
    func testLoadsValidatedDevelopmentPackage() throws {
        let fixture = try makePackageFixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }

        let package = try ToolsInstallerPackage.load(
            from: fixture.directory,
            allowDevelopmentUnsigned: true
        )

        XCTAssertEqual(package.manifest.product, "farframe-tools")
        XCTAssertEqual(
            package.manifest.capabilities,
            ["tools-dvc-control-plane", "touchpad-gesture-injection"]
        )
        XCTAssertEqual(package.installerURL.lastPathComponent, "FarframeTools-test.msi")
    }

    func testRejectsDevelopmentPackageInReleasePolicy() throws {
        let fixture = try makePackageFixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }

        XCTAssertThrowsError(
            try ToolsInstallerPackage.load(
                from: fixture.directory,
                allowDevelopmentUnsigned: false
            )
        ) { error in
            XCTAssertEqual(error as? ToolsInstallerPackageError, .invalidManifest)
        }
    }

    func testRejectsUnverifiedAuthenticodeClaim() throws {
        let fixture = try makePackageFixture(signature: "authenticode")
        defer { try? FileManager.default.removeItem(at: fixture.directory) }

        XCTAssertThrowsError(
            try ToolsInstallerPackage.load(
                from: fixture.directory,
                allowDevelopmentUnsigned: false
            )
        ) { error in
            XCTAssertEqual(error as? ToolsInstallerPackageError, .invalidManifest)
        }
    }

    func testRejectsInstallerHashMismatch() throws {
        let fixture = try makePackageFixture(hashOverride: String(repeating: "0", count: 64))
        defer { try? FileManager.default.removeItem(at: fixture.directory) }

        XCTAssertThrowsError(
            try ToolsInstallerPackage.load(
                from: fixture.directory,
                allowDevelopmentUnsigned: true
            )
        ) { error in
            XCTAssertEqual(error as? ToolsInstallerPackageError, .hashMismatch)
        }
    }

    func testRejectsInstallerPathTraversal() throws {
        let fixture = try makePackageFixture(installerName: "../FarframeTools-test.msi")
        defer { try? FileManager.default.removeItem(at: fixture.directory) }

        XCTAssertThrowsError(
            try ToolsInstallerPackage.load(
                from: fixture.directory,
                allowDevelopmentUnsigned: true
            )
        ) { error in
            XCTAssertEqual(error as? ToolsInstallerPackageError, .invalidManifest)
        }
    }

    private func makePackageFixture(
        installerName: String = "FarframeTools-test.msi",
        hashOverride: String? = nil,
        signature: String = "development-unsigned"
    ) throws -> (directory: URL, installer: URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("FarframeToolsTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        let installerURL = directory.appendingPathComponent("FarframeTools-test.msi")
        let installerData = Data("bounded-msi-fixture".utf8)
        try installerData.write(to: installerURL, options: .atomic)
        let hash = SHA256.hash(data: installerData)
            .map { String(format: "%02x", $0) }
            .joined()
        let manifest: [String: Any] = [
            "schemaVersion": 1,
            "product": "farframe-tools",
            "version": "0.1.0",
            "architecture": "x64",
            "installer": installerName,
            "sha256": hashOverride ?? hash,
            "signature": signature,
            "capabilities": ["tools-dvc-control-plane", "touchpad-gesture-injection"],
        ]
        let manifestData = try JSONSerialization.data(
            withJSONObject: manifest,
            options: [.sortedKeys]
        )
        try manifestData.write(
            to: directory.appendingPathComponent("manifest.json"),
            options: .atomic
        )
        return (directory, installerURL)
    }
}
