import XCTest
import Foundation
@testable import AIProviderCoreAI

final class CoreAIModelDeliveryTests: XCTestCase {
    private let expectedDigest = String(repeating: "a", count: 64)

    private func manifest(_ paths: [String]) -> CoreAIModelReleaseManifest {
        CoreAIModelReleaseManifest(
            schemaVersion: 1, artifactID: "fixture", sourceIdentifier: "fixture/model",
            files: paths.enumerated().map {
                .init(path: $0.element, asset: "model-\($0.offset)", bytes: 1, sha256: expectedDigest)
            }
        )
    }

    func testManifestRejectsTraversalAndCollisions() throws {
        for paths in [
            ["../test.aimodel"], ["/test.aimodel"], ["bad\\name.aimodel"],
            ["a.aimodel", "A.aimodel"], ["a.aimodel", "a.aimodel/b"]
        ] {
            XCTAssertThrowsError(try manifest(paths).validated(artifactID: "fixture", sourceIdentifier: "fixture/model"))
        }
        XCTAssertEqual(try manifest(["a.aimodel/model.bin"]).validated(artifactID: "fixture", sourceIdentifier: "fixture/model"), 1)
        XCTAssertThrowsError(try manifest(["a.aimodel"]).validated(artifactID: "wrong", sourceIdentifier: "fixture/model"))
    }

    func testResourceProviderRechecksInstalledDirectory() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let profile = CoreAIModelProfile(identifier: "fixture", displayName: "Fixture", sourceIdentifier: "fixture/model")
        let delivery = CoreAIModelDelivery(profile: profile, artifactID: "fixture", manifestURL: URL(string: "https://example.com/model-manifest.json")!, bundledDirectoryURL: nil, storageRoot: root)
        let absent = try await delivery.modelResource()
        XCTAssertNil(absent)
        try FileManager.default.createDirectory(at: delivery.installedDirectoryURL, withIntermediateDirectories: true)
        try Data([1]).write(to: delivery.installedDirectoryURL.appendingPathComponent("fixture.aimodel"))
        let incomplete = try await delivery.modelResource()
        XCTAssertNil(incomplete)
        try Data("fixture".utf8).write(to: delivery.installedDirectoryURL.appendingPathComponent(".aicorekit-installed"))
        let installed = try await delivery.modelResource()
        XCTAssertEqual(installed?.path, delivery.installedDirectoryURL.path)
    }

    func testStreamingHash() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("abc".utf8).write(to: url)
        XCTAssertEqual(try CoreAIModelDelivery.sha256(url), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }
}
