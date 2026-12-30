import CryptoKit
import Foundation

struct CachedAsset: Sendable {
    let manifest: ManifestV1
    let directoryURL: URL
    let photoURL: URL
    let motionURL: URL?
}

/// Storage occupied by one verified cached asset directory.
struct CachedAssetStorageEntry: Equatable, Sendable {
    let assetId: String
    let bytes: Int64
    let manifest: ManifestV1?
    let photoURL: URL

    var createdAt: Date? { manifest?.createdAt }
    var hasMotion: Bool { manifest?.motion != nil }
    var aspectRatio: ManifestV1.AspectRatio? { manifest?.aspectRatio }
}

enum DownloadStoreError: Error, LocalizedError, Equatable {
    case assetIdentifierMismatch
    case invalidStatus(Int)
    case invalidContentRange
    case lengthMismatch(resource: String)
    case hashMismatch(resource: String)
    case missingResource(String)
    case invalidAssetIdentifier

    var errorDescription: String? {
        switch self {
        case .assetIdentifierMismatch:
            L10n.text("download.asset_id_mismatch")
        case .invalidStatus(let status):
            L10n.format("download.invalid_status", status)
        case .invalidContentRange:
            L10n.text("download.invalid_range")
        case .lengthMismatch(let resource):
            L10n.format("download.length_mismatch", resource)
        case .hashMismatch(let resource):
            L10n.format("download.hash_mismatch", resource)
        case .missingResource(let resource):
            L10n.format("download.missing_resource", resource)
        case .invalidAssetIdentifier:
            L10n.text("download.invalid_asset_id")
        }
    }
}

/// The exact camera response used for both capacity planning and transfer.
struct DownloadSource: Sendable {
    let manifest: ManifestV1
    fileprivate let data: Data
}

actor DownloadStore {
    typealias ProgressHandler = @Sendable (Double) -> Void

    private let rootURL: URL
    private let session: URLSession
    private let fileManager: FileManager
    private let parser = ManifestParser()
    private var activeAssetIds: Set<String> = []
    private var validatedAssets: [String: CachedAsset] = [:]

    init(
        rootURL: URL? = nil,
        session: URLSession = .shared,
        fileManager: FileManager = .default
    ) {
        let applicationSupport = fileManager.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first!
        self.rootURL = rootURL ?? applicationSupport
            .appendingPathComponent("RetroLive/Downloads", isDirectory: true)
        self.session = session
        self.fileManager = fileManager
    }

    func cachedAsset(assetId: String, revalidate: Bool = false) throws -> CachedAsset? {
        guard UUID(uuidString: assetId) != nil else {
            throw DownloadStoreError.invalidAssetIdentifier
        }
        let directory = assetsURL.appendingPathComponent(assetId, isDirectory: true)
        guard fileManager.fileExists(atPath: directory.path) else { return nil }
        if !revalidate, let cached = validatedAssets[assetId], cached.directoryURL == directory {
            return cached
        }
        do {
            let cached = try validateAsset(at: directory)
            validatedAssets[assetId] = cached
            return cached
        } catch {
            validatedAssets.removeValue(forKey: assetId)
            try quarantineCorruptAsset(directory, assetId: assetId)
            return nil
        }
    }

    func download(
        source: DownloadSource,
        api: CameraAPIClient,
        progress: @escaping ProgressHandler = { _ in }
    ) async throws -> CachedAsset {
        let manifest = source.manifest
        guard activeAssetIds.insert(manifest.assetId).inserted else {
            throw DownloadStoreError.invalidAssetIdentifier
        }
        defer { activeAssetIds.remove(manifest.assetId) }
        try ensureDirectories()
        let cached = try cachedAsset(assetId: manifest.assetId, revalidate: true)
        if let cached, cached.manifest == manifest {
            progress(1)
            return cached
        }

        let staging = temporaryURL.appendingPathComponent(manifest.assetId, isDirectory: true)
        try prepareStaging(staging, manifestData: source.data)
        // Frame selection changes only metadata. Stage links to unchanged, verified
        // resources so the previous snapshot stays available until commit.
        if let cached {
            if cached.manifest.photo == manifest.photo {
                stageExistingResource(cached.photoURL, in: staging)
            }
            if let motionURL = cached.motionURL, cached.manifest.motion?.sha256 == manifest.motion?.sha256 {
                stageExistingResource(motionURL, in: staging)
            }
        }
        progress(0.05)

        let totalBytes = Double(manifest.photo.byteLength) + Double(manifest.motion?.byteLength ?? 0)
        try await downloadResource(
            assetId: manifest.assetId,
            endpoint: "photo",
            destination: staging.appendingPathComponent("photo.jpg"),
            expectedLength: manifest.photo.byteLength,
            expectedHash: manifest.photo.sha256,
            api: api
        ) { downloaded in
            progress(0.05 + 0.9 * Double(downloaded) / totalBytes)
        }

        if let motion = manifest.motion {
            let photoLength = Double(manifest.photo.byteLength)
            try await downloadResource(
                assetId: manifest.assetId,
                endpoint: "motion",
                destination: staging.appendingPathComponent("motion.mov"),
                expectedLength: motion.byteLength,
                expectedHash: motion.sha256,
                api: api
            ) { downloaded in
                progress(0.05 + 0.9 * (photoLength + Double(downloaded)) / totalBytes)
            }
        }

        // The resource downloads have already verified length and hash.
        let finalURL = assetsURL.appendingPathComponent(manifest.assetId, isDirectory: true)
        if fileManager.fileExists(atPath: finalURL.path) {
            _ = try fileManager.replaceItemAt(finalURL, withItemAt: staging)
        } else {
            try fileManager.moveItem(at: staging, to: finalURL)
        }
        let committed = CachedAsset(
            manifest: manifest,
            directoryURL: finalURL,
            photoURL: finalURL.appendingPathComponent("photo.jpg"),
            motionURL: manifest.motion.map { _ in finalURL.appendingPathComponent("motion.mov") }
        )
        validatedAssets[manifest.assetId] = committed
        progress(1)
        return committed
    }

    func removeCachedAsset(assetId: String) throws {
        guard UUID(uuidString: assetId) != nil,
              !activeAssetIds.contains(assetId) else { return }
        let assetURL = assetsURL.appendingPathComponent(assetId, isDirectory: true)
        let partialURL = temporaryURL.appendingPathComponent(assetId, isDirectory: true)
        if fileManager.fileExists(atPath: assetURL.path) {
            try fileManager.removeItem(at: assetURL)
        }
        if fileManager.fileExists(atPath: partialURL.path) {
            try fileManager.removeItem(at: partialURL)
        }
        validatedAssets.removeValue(forKey: assetId)
    }

    func storageUsage() throws -> (verified: Int64, temporary: Int64) {
        (
            try directorySize(assetsURL),
            try directorySize(temporaryURL) + directorySize(corruptURL)
        )
    }

    /// Lists each verified cached asset directory with its allocated size and manifest metadata.
    func verifiedAssetStorageEntries() throws -> [CachedAssetStorageEntry] {
        var entries: [CachedAssetStorageEntry] = []
        for directory in try childDirectories(at: assetsURL) {
            let assetId = directory.lastPathComponent
            guard UUID(uuidString: assetId) != nil else { continue }
            let bytes = try directorySize(directory)
            let manifestURL = directory.appendingPathComponent("manifest.json")
            let manifest = (try? Data(contentsOf: manifestURL)).flatMap { try? parser.parse($0) }
            entries.append(
                CachedAssetStorageEntry(
                    assetId: assetId,
                    bytes: bytes,
                    manifest: manifest,
                    photoURL: directory.appendingPathComponent("photo.jpg")
                )
            )
        }
        return entries
    }

    func capacityOverview() throws -> (total: Int64, available: Int64) {
        let probe = rootURL.deletingLastPathComponent()
        try fileManager.createDirectory(at: probe, withIntermediateDirectories: true)
        let values = try probe.resourceValues(forKeys: [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey
        ])
        let total = Int64(values.volumeTotalCapacity ?? 0)
        let available = values.volumeAvailableCapacityForImportantUsage
            ?? Int64(values.volumeAvailableCapacity ?? 0)
        return (max(total, 0), max(available, 0))
    }

    func availableCapacity() throws -> Int64 {
        try capacityOverview().available
    }

    func removeAllCachedAssets(excluding protectedAssetIds: Set<String>) throws {
        let protected = protectedAssetIds.union(activeAssetIds)
        for directory in try childDirectories(at: assetsURL) {
            let assetId = directory.lastPathComponent
            guard UUID(uuidString: assetId) != nil,
                  !protected.contains(assetId) else { continue }
            try fileManager.removeItem(at: directory)
            validatedAssets.removeValue(forKey: assetId)
        }
    }

    func removeTemporaryData(excluding protectedAssetIds: Set<String>) throws {
        let protected = protectedAssetIds.union(activeAssetIds)
        for directory in try childDirectories(at: temporaryURL) {
            guard !protected.contains(directory.lastPathComponent) else { continue }
            try fileManager.removeItem(at: directory)
        }
        for directory in try childDirectories(at: corruptURL) {
            try fileManager.removeItem(at: directory)
        }
    }

    func currentManifest(assetId: String, api: CameraAPIClient) async throws -> DownloadSource {
        let data = try await api.manifestData(assetId: assetId)
        let manifest = try parser.parse(data)
        guard manifest.assetId == assetId else {
            throw DownloadStoreError.assetIdentifierMismatch
        }
        return DownloadSource(manifest: manifest, data: data)
    }

    private func stageExistingResource(_ source: URL, in staging: URL) {
        let destination = staging.appendingPathComponent(source.lastPathComponent)
        guard !fileManager.fileExists(atPath: destination.path) else { return }
        // If linking is unavailable, downloadResource will fetch the file normally.
        try? fileManager.linkItem(at: source, to: destination)
    }

    private func downloadResource(
        assetId: String,
        endpoint: String,
        destination: URL,
        expectedLength: Int64,
        expectedHash: String,
        api: CameraAPIClient,
        progress: @escaping @Sendable (Int64) -> Void
    ) async throws {
        let partialURL = destination.appendingPathExtension("partial")
        if fileManager.fileExists(atPath: destination.path) {
            if try fileSize(destination) == expectedLength, try sha256(destination) == expectedHash {
                progress(expectedLength)
                return
            }
            try fileManager.removeItem(at: destination)
        }

        var offset = (try? fileSize(partialURL)) ?? 0
        // A cancellation after the final write must not leave a permanent
        // bytes=<length>- request, which the camera rejects with 416.
        if offset == expectedLength, offset > 0, try sha256(partialURL) == expectedHash {
            try fileManager.moveItem(at: partialURL, to: destination)
            progress(expectedLength)
            return
        }
        if offset >= expectedLength, offset > 0 {
            try fileManager.removeItem(at: partialURL)
            offset = 0
        }
        let request = try await api.authorizedRequest(
            assetId: assetId,
            resource: endpoint,
            rangeStart: offset
        )
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw CameraAPIError.invalidResponse
        }
        if http.statusCode == 401 { throw CameraAPIError.unauthorized }
        if http.statusCode == 404 { throw CameraAPIError.notFound }
        guard http.statusCode == 200 || http.statusCode == 206 else {
            throw DownloadStoreError.invalidStatus(http.statusCode)
        }
        if http.statusCode == 206 {
            guard validContentRange(
                http.value(forHTTPHeaderField: "Content-Range"),
                expectedStart: offset,
                expectedLength: expectedLength
            ) else {
                throw DownloadStoreError.invalidContentRange
            }
        } else if http.statusCode == 200 {
            offset = 0
            if fileManager.fileExists(atPath: partialURL.path) {
                try fileManager.removeItem(at: partialURL)
            }
        }
        let responseLength = http.expectedContentLength
        let expectedResponseLength = expectedLength - offset
        if responseLength >= 0, responseLength != expectedResponseLength {
            throw DownloadStoreError.lengthMismatch(resource: endpoint)
        }

        if !fileManager.fileExists(atPath: partialURL.path) {
            fileManager.createFile(atPath: partialURL.path, contents: nil)
        }
        let handle = try FileHandle(forWritingTo: partialURL)
        defer { try? handle.close() }
        try handle.seekToEnd()
        var received = offset
        var buffer = Data()
        buffer.reserveCapacity(64 * 1024)
        for try await byte in bytes {
            try Task.checkCancellation()
            buffer.append(byte)
            if buffer.count == 64 * 1024 {
                guard received <= expectedLength - Int64(buffer.count) else {
                    try? fileManager.removeItem(at: partialURL)
                    throw DownloadStoreError.lengthMismatch(resource: endpoint)
                }
                try handle.write(contentsOf: buffer)
                received += Int64(buffer.count)
                buffer.removeAll(keepingCapacity: true)
                progress(received)
            }
        }
        if !buffer.isEmpty {
            guard received <= expectedLength - Int64(buffer.count) else {
                try? fileManager.removeItem(at: partialURL)
                throw DownloadStoreError.lengthMismatch(resource: endpoint)
            }
            try handle.write(contentsOf: buffer)
            received += Int64(buffer.count)
            progress(received)
        }
        try handle.synchronize()
        guard received == expectedLength else {
            throw DownloadStoreError.lengthMismatch(resource: endpoint)
        }
        guard try sha256(partialURL) == expectedHash else {
            try? fileManager.removeItem(at: partialURL)
            throw DownloadStoreError.hashMismatch(resource: endpoint)
        }
        try fileManager.moveItem(at: partialURL, to: destination)
    }

    private func validateAsset(at directory: URL) throws -> CachedAsset {
        let manifestURL = directory.appendingPathComponent("manifest.json")
        guard fileManager.fileExists(atPath: manifestURL.path) else {
            throw DownloadStoreError.missingResource("manifest.json")
        }
        let manifest = try parser.parse(Data(contentsOf: manifestURL))
        guard directory.lastPathComponent == manifest.assetId else {
            throw DownloadStoreError.assetIdentifierMismatch
        }
        let photoURL = directory.appendingPathComponent("photo.jpg")
        try validate(
            photoURL,
            name: "photo.jpg",
            length: manifest.photo.byteLength,
            hash: manifest.photo.sha256
        )
        var motionURL: URL?
        if let motion = manifest.motion {
            let url = directory.appendingPathComponent("motion.mov")
            try validate(url, name: "motion.mov", length: motion.byteLength, hash: motion.sha256)
            motionURL = url
        }
        return CachedAsset(
            manifest: manifest,
            directoryURL: directory,
            photoURL: photoURL,
            motionURL: motionURL
        )
    }

    private func validate(_ url: URL, name: String, length: Int64, hash: String) throws {
        guard fileManager.fileExists(atPath: url.path) else {
            throw DownloadStoreError.missingResource(name)
        }
        guard try fileSize(url) == length else {
            throw DownloadStoreError.lengthMismatch(resource: name)
        }
        guard try sha256(url) == hash else {
            throw DownloadStoreError.hashMismatch(resource: name)
        }
    }

    private func prepareStaging(_ staging: URL, manifestData: Data) throws {
        if fileManager.fileExists(atPath: staging.path) {
            let existing = try? Data(contentsOf: staging.appendingPathComponent("manifest.json"))
            if existing != manifestData {
                try fileManager.removeItem(at: staging)
            }
        }
        try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)
        try manifestData.write(
            to: staging.appendingPathComponent("manifest.json"),
            options: .atomic
        )
    }

    private func ensureDirectories() throws {
        try fileManager.createDirectory(at: assetsURL, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: temporaryURL, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: corruptURL, withIntermediateDirectories: true)
    }

    private var assetsURL: URL {
        rootURL.appendingPathComponent("Assets", isDirectory: true)
    }

    private var temporaryURL: URL {
        rootURL.appendingPathComponent("Temporary", isDirectory: true)
    }

    private var corruptURL: URL {
        rootURL.appendingPathComponent("Corrupt", isDirectory: true)
    }

    private func quarantineCorruptAsset(_ directory: URL, assetId: String) throws {
        try fileManager.createDirectory(at: corruptURL, withIntermediateDirectories: true)
        let quarantineURL = corruptURL.appendingPathComponent(
            "\(assetId)-\(UUID().uuidString)",
            isDirectory: true
        )
        try fileManager.moveItem(at: directory, to: quarantineURL)
    }

    private func validContentRange(
        _ value: String?,
        expectedStart: Int64,
        expectedLength: Int64
    ) -> Bool {
        guard let value else { return false }
        let pattern = /^bytes ([0-9]+)-([0-9]+)\/([0-9]+)$/
        guard let match = value.wholeMatch(of: pattern),
              let start = Int64(match.1),
              let end = Int64(match.2),
              let total = Int64(match.3) else {
            return false
        }
        return start == expectedStart &&
            end == expectedLength - 1 &&
            total == expectedLength &&
            end >= start
    }

    private func fileSize(_ url: URL) throws -> Int64 {
        let values = try url.resourceValues(forKeys: [.fileSizeKey])
        return Int64(values.fileSize ?? 0)
    }

    private func childDirectories(at root: URL) throws -> [URL] {
        guard fileManager.fileExists(atPath: root.path) else { return [] }
        return try fileManager.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ).filter { try $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true }
    }

    private func directorySize(_ directory: URL) throws -> Int64 {
        guard fileManager.fileExists(atPath: directory.path) else { return 0 }
        guard let enumerator = fileManager.enumerator(
            at: directory,
            includingPropertiesForKeys: [
                .isRegularFileKey,
                .fileSizeKey,
                .fileAllocatedSizeKey,
                .totalFileAllocatedSizeKey
            ],
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            let values = try url.resourceValues(forKeys: [
                .isRegularFileKey,
                .fileSizeKey,
                .fileAllocatedSizeKey,
                .totalFileAllocatedSizeKey
            ])
            guard values.isRegularFile == true else { continue }
            total += Int64(
                values.totalFileAllocatedSize ??
                values.fileAllocatedSize ??
                values.fileSize ?? 0
            )
        }
        return total
    }

    private func sha256(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let data = try handle.read(upToCount: 1024 * 1024), !data.isEmpty {
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
