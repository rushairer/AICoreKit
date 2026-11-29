import CryptoKit
import Foundation

public enum CoreAIModelDownloadState: Equatable, Sendable {
    case idle
    case downloading(Double)
    case installed
    case sourceUnavailable
    case failed
}

public enum CoreAIModelDeliveryError: Error, Equatable, Sendable {
    case invalidManifest
    case sourceUnavailable
    case invalidFile
    case invalidModel
    case installationConflict
}

struct CoreAIModelReleaseManifest: Codable, Sendable {
    struct Entry: Codable, Sendable {
        let path: String
        let asset: String
        let bytes: Int64
        let sha256: String
    }

    let schemaVersion: Int
    let artifactID: String
    let sourceIdentifier: String
    let files: [Entry]

    func validated(artifactID: String, sourceIdentifier: String) throws -> Int64 {
        guard schemaVersion == 1, self.artifactID == artifactID,
              self.sourceIdentifier == sourceIdentifier,
              !files.isEmpty, files.count <= 900 else {
            throw CoreAIModelDeliveryError.invalidManifest
        }

        var paths = Set<String>()
        var assets = Set<String>()
        var total: Int64 = 0
        for entry in files {
            let components = entry.path.split(separator: "/", omittingEmptySubsequences: false)
            guard !components.isEmpty,
                  components.allSatisfy({ component in
                      !component.isEmpty && component != "." && component != ".."
                      && !component.hasPrefix(".")
                      && !component.contains("\\") && !component.contains(":")
                      && !component.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 })
                  }),
                  entry.asset.hasPrefix("model-"),
                  entry.asset.utf8.allSatisfy({
                      (48...57).contains($0) || (97...122).contains($0) || $0 == 45
                  }),
                  entry.bytes >= 0, entry.bytes <= 2_000_000_000,
                  entry.sha256.utf8.count == 64,
                  entry.sha256.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
                  paths.insert(entry.path.lowercased()).inserted,
                  assets.insert(entry.asset).inserted,
                  total <= 4_000_000_000 - entry.bytes else {
                throw CoreAIModelDeliveryError.invalidManifest
            }
            total += entry.bytes
        }
        guard total > 0, files.contains(where: { entry in
            entry.bytes > 0 && entry.path.split(separator: "/").contains {
                $0.lowercased().hasSuffix(".aimodel")
            }
        }) else {
            throw CoreAIModelDeliveryError.invalidManifest
        }
        for path in paths {
            let components = path.split(separator: "/")
            for count in 1..<components.count {
                if paths.contains(components.prefix(count).joined(separator: "/")) {
                    throw CoreAIModelDeliveryError.invalidManifest
                }
            }
        }
        return total
    }
}

private final class CoreAIHTTPSRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(request.url?.scheme?.lowercased() == "https" ? request : nil)
    }
}

/// Product chooses the artifact and its trusted release-manifest URL.
/// No runtime code is downloaded. An existing bundled model takes precedence.
public struct CoreAIModelDelivery: CoreAIModelResourceProviding, Sendable {
    public let profile: CoreAIModelProfile
    public let artifactID: String
    public let manifestURL: URL
    public let bundledDirectoryURL: URL?
    public let installedDirectoryURL: URL

    public init(
        profile: CoreAIModelProfile,
        artifactID: String,
        manifestURL: URL,
        bundledDirectoryURL: URL?,
        storageRoot: URL = URL.applicationSupportDirectory
    ) {
        self.profile = profile
        self.artifactID = artifactID
        self.manifestURL = manifestURL
        self.bundledDirectoryURL = bundledDirectoryURL
        let key = SHA256.hash(data: Data(artifactID.utf8)).map { String(format: "%02x", $0) }.joined()
        self.installedDirectoryURL = storageRoot
            .appendingPathComponent("AICoreKit/Models", isDirectory: true)
            .appendingPathComponent(key, isDirectory: true)
    }

    /// Shared, versioned publication contract. The release must be populated by
    /// the maintainer using Scripts/build-model-release.py before availability.
    public static func qwen3iOS(
        profile: CoreAIModelProfile,
        bundledDirectoryURL: URL?
    ) -> Self {
        Self(
            profile: profile,
            artifactID: "qwen3-0.6b-ios-v1",
            manifestURL: URL(string: "https://github.com/rushairer/AICoreKit/releases/download/qwen3-0.6b-ios-v1/model-manifest.json")!,
            bundledDirectoryURL: bundledDirectoryURL
        )
    }

    public var resolvedDirectoryURL: URL? {
        resolvedResource().map { URL(fileURLWithPath: $0.path, isDirectory: true) }
    }

    public func modelResource() async throws -> CoreAIModelResource? {
        resolvedResource()
    }

    private func resolvedResource() -> CoreAIModelResource? {
        if let bundled = CoreAIDirectoryModelResourceProvider(
            profile: profile, directoryURL: bundledDirectoryURL
        ).resolvedResource() {
            return bundled
        }
        guard (try? Data(contentsOf:
            installedDirectoryURL.appendingPathComponent(".aicorekit-installed")
        )) == Data(artifactID.utf8) else {
            return nil
        }
        return CoreAIDirectoryModelResourceProvider(
            profile: profile, directoryURL: installedDirectoryURL
        ).resolvedResource()
    }

    /// A download is explicit; no request or model load happens at app launch.
    /// The caller serializes installation requests. Progress is verified bytes.
    public func install(
        progress: @Sendable (Double) async -> Void
    ) async throws {
        if try await modelResource() != nil {
            await progress(1)
            return
        }
        guard manifestURL.scheme?.lowercased() == "https",
              manifestURL.host != nil, let sourceIdentifier = profile.sourceIdentifier else {
            throw CoreAIModelDeliveryError.invalidManifest
        }

        let manager = FileManager.default
        let parent = installedDirectoryURL.deletingLastPathComponent()
        try manager.createDirectory(at: parent, withIntermediateDirectories: true)
        let staging = parent.appendingPathComponent(".stage-" + UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: staging) }

        let session = URLSession(configuration: .ephemeral, delegate: CoreAIHTTPSRedirectPolicy(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (manifestFile, response) = try await session.download(from: manifestURL)
        defer { try? manager.removeItem(at: manifestFile) }
        try Self.checkResponse(response)
        let manifestSize = try manifestFile.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard manifestSize > 0, manifestSize <= 2_000_000 else {
            throw CoreAIModelDeliveryError.invalidManifest
        }
        let manifest = try JSONDecoder().decode(
            CoreAIModelReleaseManifest.self, from: Data(contentsOf: manifestFile)
        )
        let total = try manifest.validated(artifactID: artifactID, sourceIdentifier: sourceIdentifier)
        var completed: Int64 = 0
        await progress(0)
        for entry in manifest.files {
            try Task.checkCancellation()
            let assetURL = manifestURL.deletingLastPathComponent().appendingPathComponent(entry.asset)
            let (file, fileResponse) = try await session.download(from: assetURL)
            defer { try? manager.removeItem(at: file) }
            try Self.checkResponse(fileResponse)
            let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? -1
            guard Int64(size) == entry.bytes,
                  try Self.sha256(file) == entry.sha256 else {
                throw CoreAIModelDeliveryError.invalidFile
            }
            try Task.checkCancellation()
            let destination = staging.appendingPathComponent(entry.path)
            try manager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try manager.moveItem(at: file, to: destination)
            completed += entry.bytes
            await progress(Double(completed) / Double(total))
        }
        guard try await CoreAIDirectoryModelResourceProvider(
            profile: profile, directoryURL: staging
        ).modelResource() != nil else {
            throw CoreAIModelDeliveryError.invalidModel
        }
        try Task.checkCancellation()
        try Data(artifactID.utf8).write(to: staging.appendingPathComponent(".aicorekit-installed"))
        var excluded = staging
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try excluded.setResourceValues(values)
        // Do not replace a resource a running model could be using.
        guard !manager.fileExists(atPath: installedDirectoryURL.path) else {
            throw CoreAIModelDeliveryError.installationConflict
        }
        try manager.moveItem(at: staging, to: installedDirectoryURL)
        await progress(1)
    }

    private static func checkResponse(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse,
              http.url?.scheme?.lowercased() == "https" else {
            throw CoreAIModelDeliveryError.invalidFile
        }
        if http.statusCode == 404 || http.statusCode == 410 {
            throw CoreAIModelDeliveryError.sourceUnavailable
        }
        guard (200...299).contains(http.statusCode) else {
            throw CoreAIModelDeliveryError.invalidFile
        }
    }

    static func sha256(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var digest = SHA256()
        while let data = try handle.read(upToCount: 1024 * 1024), !data.isEmpty {
            try Task.checkCancellation()
            digest.update(data: data)
        }
        return digest.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
