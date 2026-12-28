import Combine
import Foundation
import ImageIO
import Photos
import UIKit

enum ImporterAssetState: Equatable {
    case available
    case queued
    case downloading(Double)
    case verifying
    case cached
    case assembling
    case authorizing
    case importing
    case paused
    case cancelled
    case imported
    case needsConfirmation
    case failed(String)

    var title: String {
        switch self {
        case .available: L10n.text("asset.action.import")
        case .queued: L10n.text("asset.state.queued")
        case .downloading(let progress): L10n.format("asset.action.downloading", Int(progress * 100))
        case .verifying: L10n.text("asset.state.verifying")
        case .cached: L10n.text("asset.state.cached")
        case .assembling: L10n.text("asset.state.assembling")
        case .authorizing: L10n.text("asset.state.authorizing")
        case .importing: L10n.text("asset.state.importing")
        case .paused: L10n.text("asset.state.paused")
        case .cancelled: L10n.text("asset.state.cancelled")
        case .imported: L10n.text("asset.state.imported")
        case .needsConfirmation: L10n.text("asset.state.needs_confirmation")
        case .failed: L10n.text("common.retry")
        }
    }

    var isBusy: Bool {
        switch self {
        case .queued, .downloading, .verifying, .assembling, .authorizing, .importing:
            true
        default:
            false
        }
    }
}

private enum ImportQueueProcessingError: LocalizedError {
    case insufficientStorage(ImportStoragePreflight)

    var errorDescription: String? {
        switch self {
        case .insufficientStorage(let preflight):
            L10n.format(
                "storage.insufficient",
                ByteCountFormatter.string(
                    fromByteCount: preflight.requiredAdditionalBytes,
                    countStyle: .file
                ),
                ByteCountFormatter.string(fromByteCount: preflight.availableBytes, countStyle: .file)
            )
        }
    }
}

private enum CachedPhotoImportError: LocalizedError {
    case unconfirmedSubmission
    case missingFiles

    var errorDescription: String? {
        switch self {
        case .unconfirmedSubmission:
            L10n.text("asset.state.needs_confirmation")
        case .missingFiles:
            L10n.text("preview.unavailable")
        }
    }
}

struct RemoteLivePhotoPreview {
    let image: UIImage
    let livePhoto: PHLivePhoto
}

enum ScannedPairingFailure: Error, Equatable, LocalizedError {
    case unreachable
    case notRetroLiveCamera

    var errorDescription: String? {
        switch self {
        case .unreachable:
            L10n.text("pairing.scan.unreachable")
        case .notRetroLiveCamera:
            L10n.text("pairing.scan.not_camera")
        }
    }
}

enum DeviceConnectionState: Equatable {
    /// Waiting for the six-digit pairing code from the camera.
    case pairing
    /// Reconnecting with the session saved for a remembered device.
    case restoring
    /// The saved device credential is intact, but the camera could not be reached.
    case reconnectFailed
    /// Connected and showing the device's assets.
    case connected
}

@MainActor
final class ImporterViewModel: ObservableObject {
    @Published private(set) var discoveredCameras: [DiscoveredCamera] = []
    @Published private var rememberedEndpointCameras: [DiscoveredCamera] = []
    @Published private var scannedCameras: [DiscoveredCamera] = []
    @Published private(set) var pairingRetryAvailableAt: Date?
    @Published var selectedCamera: DiscoveredCamera?
    @Published var pairingCode = ""
    @Published var rememberDevice = true
    @Published private(set) var deviceInfo: CameraDeviceInfo?
    @Published private(set) var assets: [CameraAssetSummary] = []
    @Published private(set) var assetStates: [String: ImporterAssetState] = [:]
    @Published private(set) var thumbnailImages: [String: UIImage] = [:]
    @Published private(set) var isPairing = false
    @Published private(set) var connectionState: DeviceConnectionState = .pairing
    @Published private(set) var isLoadingAssets = false
    @Published private(set) var pairingErrorMessage: String?
    @Published private(set) var pairingFailureCount = 0
    @Published var errorMessage: String?

    @Published private(set) var selectionMode = false
    @Published private(set) var selectedAssetIds: Set<String> = []
    @Published private(set) var queueItems: [ImportQueueItem] = []
    @Published private(set) var isQueuePaused = false
    @Published private(set) var activeQueueItemId: UUID?
    @Published private(set) var isPreparingBatch = false
    @Published private(set) var storageOverview: ImportStorageOverview?
    @Published private(set) var photoStorageItems: [ImportPhotoStorageItem] = []
    @Published private(set) var storageThumbnailImages: [String: UIImage] = [:]
    @Published private(set) var importedStorageAssetIds: Set<String> = []
    @Published private(set) var unconfirmedStorageAssetIds: Set<String> = []
    @Published private(set) var lastPreflight: ImportStoragePreflight?
    @Published private(set) var rememberedDevices: [RememberedDeviceRecord] = []

    private let discovery: DeviceDiscovery
    private let downloadStore: DownloadStore
    private let assembler: LivePhotoAssembler
    private let photoImporter: any PhotoLibraryImporting
    private let history: ImportHistoryStore
    private let queueStore: ImportQueueStore
    private let rememberedDeviceStore: any RememberedDeviceStoring
    private let urlSession: URLSession
    private var loadingThumbnailIds: Set<String> = []
    private var failedThumbnailIds: Set<String> = []
    private var assetAspectRatios: [String: ManifestV1.AspectRatio] = [:]
    private var cancellationRequestedItemIds: Set<UUID> = []
    private var pendingQueuePersistenceItemIds: Set<UUID> = []
    private var isResumingQueue = false
    private var lastAttemptedPairingCode: String?
    private var api: CameraAPIClient?
    private var connectionGeneration = 0
    // Only an endpoint hint until /health or /device identifies the camera.
    private var selectedDeviceId: String?
    private var activeQueueTask: Task<Void, Never>?
    private var cancellables: Set<AnyCancellable> = []

    init(
        discovery: DeviceDiscovery = DeviceDiscovery(),
        downloadStore: DownloadStore = DownloadStore(),
        assembler: LivePhotoAssembler = LivePhotoAssembler(),
        photoImporter: any PhotoLibraryImporting = PhotoLibraryImporter(),
        history: ImportHistoryStore = ImportHistoryStore(),
        queueStore: ImportQueueStore = ImportQueueStore(),
        rememberedDeviceStore: any RememberedDeviceStoring = KeychainRememberedDeviceStore(),
        urlSession: URLSession = .shared
    ) {
        self.discovery = discovery
        self.downloadStore = downloadStore
        self.assembler = assembler
        self.photoImporter = photoImporter
        self.history = history
        self.queueStore = queueStore
        self.rememberedDeviceStore = rememberedDeviceStore
        self.urlSession = urlSession
        discovery.$cameras
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.discoveredCameras = $0 }
            .store(in: &cancellables)
        discovery.$errorMessage
            .compactMap { $0 }
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.errorMessage = $0 }
            .store(in: &cancellables)
        refreshRememberedDevices()
        Task { [weak self] in await self?.restoreQueue() }
    }

    var cameras: [DiscoveredCamera] {
        var result: [DiscoveredCamera] = []
        var seen: Set<String> = []
        for camera in discoveredCameras + rememberedEndpointCameras + scannedCameras {
            let key = camera.endpointDescription
            if seen.insert(key).inserted { result.append(camera) }
        }
        return result
    }

    var selectedCount: Int { selectedAssetIds.count }

    var isPairingRetryDisabled: Bool {
        guard let pairingRetryAvailableAt else { return false }
        return pairingRetryAvailableAt > Date()
    }

    var visibleQueueItems: [ImportQueueItem] {
        guard let deviceId = deviceInfo?.deviceId else { return [] }
        return queueItems.filter { $0.deviceId == deviceId }
    }

    var activeQueueAssetIds: Set<String> {
        Set(queueItems.filter { !$0.status.isTerminal }.map { $0.summary.assetId })
    }

    func startDiscovery() {
        guard selectedCamera == nil else { return }
        discovery.start()
    }

    private func savedRecord(for camera: DiscoveredCamera) -> RememberedDeviceRecord? {
        let key = rememberedDevices.first { $0.serviceName == camera.rememberedKey }?.serviceName
            ?? rememberedDevices.first { $0.host == camera.hostDescription && $0.port == camera.port }?.serviceName
            ?? camera.rememberedKey
        return rememberedDeviceStore.record(for: key)
    }

    func select(_ camera: DiscoveredCamera) {
        select(camera, restoringRememberedSession: true)
    }

    private func select(_ camera: DiscoveredCamera, restoringRememberedSession: Bool) {
        discovery.stop()
        connectionGeneration &+= 1
        pairingCode = ""
        deviceInfo = nil
        assets = []
        assetStates = [:]
        thumbnailImages = [:]
        assetAspectRatios = [:]
        selectionMode = false
        selectedAssetIds = []
        pairingErrorMessage = nil
        pairingRetryAvailableAt = nil
        lastAttemptedPairingCode = nil
        let client = CameraAPIClient(baseURL: camera.baseURL, session: urlSession)
        api = client
        isPairing = false
        selectedDeviceId = nil
        // Restore when this endpoint maps to a saved record, or when a durable credential exists:
        // a remembered camera can also appear at a new address and is identified by /health's deviceId.
        let hasSavedRecord = savedRecord(for: camera) != nil
        let canMatchByDeviceId = rememberedDevices.contains(where: \.hasDeviceCredential)
        if restoringRememberedSession && (hasSavedRecord || canMatchByDeviceId) {
            restoreRememberedSession(for: camera, api: client)
        } else {
            connectionState = .pairing
        }
        selectedCamera = camera
    }

    func pair() {
        guard let api, let camera = selectedCamera, pairingCode.count == 6,
              connectionState == .pairing, !isPairing, lastAttemptedPairingCode != pairingCode,
              !isPairingRetryDisabled else { return }
        let submittedCode = pairingCode
        let generation = connectionGeneration
        let shouldRemember = rememberDevice
        let expectedDeviceId = selectedDeviceId
        let clientId = rememberedDevices.first { $0.deviceId == selectedDeviceId }?.clientId ?? UUID().uuidString
        lastAttemptedPairingCode = submittedCode
        isPairing = true
        pairingErrorMessage = nil
        Task { [weak self] in
            guard let self else { return }
            do {
                let pairing = try await api.pair(
                    code: submittedCode,
                    clientName: Self.clientName,
                    clientId: clientId,
                    rememberDevice: shouldRemember
                )
                let info = try await api.deviceInfo()
                guard generation == connectionGeneration, self.api === api else {
                    await api.disconnect()
                    return
                }
                if let expectedDeviceId, info.deviceId != expectedDeviceId {
                    await api.disconnect()
                    throw CameraAPIError.invalidPayload("deviceId")
                }
                savePairing(shouldRemember ? pairing : nil, clientId: clientId, info: info, camera: camera)
                pairingCode = ""
                isPairing = false
                await finishConnection(to: info)
                startQueueIfPossible()
            } catch {
                guard generation == connectionGeneration, self.api === api else { return }
                isPairing = false
                pairingErrorMessage = error.localizedDescription
                pairingFailureCount += 1
                if let apiError = error as? CameraAPIError, apiError == .lockedOut {
                    let retryAt = Date().addingTimeInterval(30)
                    pairingRetryAvailableAt = retryAt
                    Task { [weak self] in
                        try? await Task.sleep(for: .seconds(30))
                        if self?.pairingRetryAvailableAt == retryAt {
                            self?.pairingRetryAvailableAt = nil
                        }
                    }
                }
            }
        }
    }

    private func savePairing(
        _ pairing: PairingResult?,
        clientId: String,
        info: CameraDeviceInfo,
        camera: DiscoveredCamera
    ) {
        // A QR endpoint and a Bonjour service can refer to the same physical camera.
        let previous = rememberedDevices.filter { $0.deviceId == info.deviceId }
        let key: String
        if let existing = previous.first {
            key = existing.serviceName
        } else if rememberedDevices.contains(where: { $0.serviceName == camera.rememberedKey }) {
            // The endpoint now identifies another camera; keep that camera's record untouched.
            key = "device|" + info.deviceId
        } else {
            key = camera.rememberedKey
        }
        do {
            if let pairing {
                try saveRecord(
                    serviceName: key,
                    clientId: clientId,
                    deviceToken: pairing.deviceToken,
                    session: pairing.deviceToken == nil ? pairing.session : nil,
                    info: info,
                    camera: camera
                )
            }
            for record in previous where pairing == nil || record.serviceName != key {
                try rememberedDeviceStore.remove(serviceName: record.serviceName)
            }
        } catch { errorMessage = error.localizedDescription }
    }

    private func saveRecord(
        serviceName: String,
        clientId: String?,
        deviceToken: String?,
        session: PairingSession?,
        info: CameraDeviceInfo,
        camera: DiscoveredCamera
    ) throws {
        try rememberedDeviceStore.save(RememberedDeviceRecord(
            serviceName: serviceName,
            deviceId: info.deviceId,
            deviceName: info.deviceName,
            clientId: clientId,
            deviceToken: deviceToken,
            session: session,
            lastConnectedAt: Date(),
            host: camera.hostDescription,
            port: camera.port
        ))
    }

    private func finishConnection(to info: CameraDeviceInfo) async {
        refreshRememberedDevices()
        deviceInfo = info
        connectionState = .connected
        await refreshAssets()
    }

    /// Confirmed QR pairing: health-check the scanned endpoint first, then start the same pairing
    /// path the typed flow uses with the scanned endpoint and six-digit code.
    func acceptScannedEndpoint(_ payload: ScannedPairingPayload) async -> ScannedPairingFailure? {
        let camera = scannedCamera(for: payload)
        let client = CameraAPIClient(baseURL: camera.baseURL, session: urlSession)
        let health: CameraHealth
        let generation = connectionGeneration
        do { health = try await client.health() }
        catch { return scannedFailure(for: error) }
        guard !Task.isCancelled, generation == connectionGeneration else { return .unreachable }
        scannedCameras.removeAll { $0.id == camera.id }
        scannedCameras.append(camera)
        select(camera, restoringRememberedSession: false)
        selectedDeviceId = health.deviceId
        updatePairingCode(payload.pairingCode)
        return nil
    }

    private func scannedCamera(for payload: ScannedPairingPayload) -> DiscoveredCamera {
        let endpointKey = "scanned|\(payload.ipv4Address)|\(payload.port)"
        return DiscoveredCamera(
            id: endpointKey,
            name: L10n.text("pairing.scan.unknown_camera"),
            host: payload.ipv4Address,
            port: payload.port,
            rememberedServiceName: endpointKey
        )
    }

    private func scannedFailure(for error: Error) -> ScannedPairingFailure {
        if error is CancellationError || (error as NSError).domain == NSURLErrorDomain {
            return .unreachable
        }
        return .notRetroLiveCamera
    }

    func updatePairingCode(_ value: String) {
        let sanitized = String(value.filter(\.isNumber).prefix(6))
        if pairingCode != sanitized { pairingCode = sanitized }
        if sanitized.count < 6 {
            pairingErrorMessage = nil
            lastAttemptedPairingCode = nil
        } else { pair() }
    }

    func retryPairing() {
        lastAttemptedPairingCode = nil
        pair()
    }

    func isRemembered(_ camera: DiscoveredCamera) -> Bool {
        rememberedDeviceName(for: camera) != nil
    }

    func rememberedDeviceName(for camera: DiscoveredCamera) -> String? {
        if camera == selectedCamera, let info = deviceInfo {
            return rememberedDevices.first { $0.deviceId == info.deviceId }?.deviceName
        }
        return savedRecord(for: camera)?.deviceName
    }

    private static var clientName: String {
        let deviceName = UIDevice.current.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return String((deviceName.isEmpty ? "RetroLive Importer" : deviceName).prefix(100))
    }

    func loadThumbnail(for summary: CameraAssetSummary) async {
        guard thumbnailImages[summary.assetId] == nil,
              !loadingThumbnailIds.contains(summary.assetId),
              !failedThumbnailIds.contains(summary.assetId), let api else { return }
        loadingThumbnailIds.insert(summary.assetId)
        defer { loadingThumbnailIds.remove(summary.assetId) }
        for attempt in 0..<2 {
            do {
                let image: UIImage?
                if let cached = try? await downloadStore.cachedAsset(assetId: summary.assetId) {
                    let photoURL = cached.photoURL
                    image = try await Task.detached(priority: .utility) {
                        let data = try Data(contentsOf: photoURL, options: .mappedIfSafe)
                        return Self.downsampledThumbnail(from: data)
                    }.value
                } else {
                    let data = try await api.previewData(for: summary)
                    image = await Task.detached(priority: .utility) {
                        Self.downsampledThumbnail(from: data)
                    }.value
                }
                guard let image else { throw CameraAPIError.invalidPayload("thumbnail") }
                thumbnailImages[summary.assetId] = image
                return
            } catch {
                if attempt == 0 {
                    try? await Task.sleep(for: .milliseconds(300))
                    continue
                }
                failedThumbnailIds.insert(summary.assetId)
            }
        }
    }

    func aspectRatio(for summary: CameraAssetSummary) async throws -> ManifestV1.AspectRatio {
        if let cached = assetAspectRatios[summary.assetId] { return cached }
        if let cachedAsset = try? await downloadStore.cachedAsset(assetId: summary.assetId) {
            assetAspectRatios[summary.assetId] = cachedAsset.manifest.aspectRatio
            return cachedAsset.manifest.aspectRatio
        }
        guard let api else { throw CameraAPIError.unauthorized }
        let manifest = try ManifestParser().parse(
            try await api.manifestData(assetId: summary.assetId)
        )
        assetAspectRatios[summary.assetId] = manifest.aspectRatio
        return manifest.aspectRatio
    }

    func previewImage(for summary: CameraAssetSummary) async throws -> UIImage {
        let aspectRatio = try await aspectRatio(for: summary)
        let image: UIImage?
        if let cached = try await downloadStore.cachedAsset(assetId: summary.assetId),
           let cachedImage = await Task.detached(priority: .userInitiated, operation: {
               UIImage(contentsOfFile: cached.photoURL.path)
           }).value {
            image = cachedImage
        } else {
            guard let api else { throw CameraAPIError.unauthorized }
            let data = try await api.photoData(for: summary)
            guard let remoteImage = await Task.detached(priority: .userInitiated, operation: {
                UIImage(data: data)
            }).value else {
                throw CameraAPIError.invalidPayload("photo")
            }
            image = remoteImage
        }
        guard let image else { throw CameraAPIError.invalidPayload("photo") }
        return await Task.detached(priority: .userInitiated, operation: {
            ImageFraming.croppedImage(image, aspectRatio: aspectRatio)
        }).value
    }

    func livePhotoPreview(for summary: CameraAssetSummary) async throws -> RemoteLivePhotoPreview {
        guard summary.hasMotion == true else { throw LivePhotoAssemblyError.missingVideoTrack }
        guard let api else { throw CameraAPIError.unauthorized }
        try await requireSufficientStorage(for: [summary], api: api)
        let cached = try await downloadStore.download(summary: summary, api: api)
        try Task.checkCancellation()
        assetAspectRatios[summary.assetId] = cached.manifest.aspectRatio
        let assembled = try await preparedAssembly(for: cached)
        guard let pairedVideoURL = assembled.pairedVideoURL else {
            throw LivePhotoAssemblyError.missingVideoTrack
        }
        guard let image = await Task.detached(priority: .userInitiated, operation: {
            UIImage(contentsOfFile: assembled.photoURL.path)
        }).value else {
            throw LivePhotoAssemblyError.imageSource
        }
        if assetStates[summary.assetId] == .available {
            assetStates[summary.assetId] = .cached
        }
        await refreshStorageOverview()
        let livePhoto = try await Self.requestLivePhoto(
            photoURL: assembled.photoURL,
            pairedVideoURL: pairedVideoURL,
            placeholder: image
        )
        return RemoteLivePhotoPreview(image: image, livePhoto: livePhoto)
    }

    private static func requestLivePhoto(
        photoURL: URL,
        pairedVideoURL: URL,
        placeholder: UIImage
    ) async throws -> PHLivePhoto {
        try await withCheckedThrowingContinuation { continuation in
            PHLivePhoto.request(
                withResourceFileURLs: [photoURL, pairedVideoURL],
                placeholderImage: placeholder,
                targetSize: .zero,
                contentMode: .aspectFit
            ) { livePhoto, info in
                if info[PHLivePhotoInfoIsDegradedKey] as? Bool == true { return }
                if let livePhoto {
                    continuation.resume(returning: livePhoto)
                } else {
                    continuation.resume(throwing: LivePhotoAssemblyError.mediaValidation)
                }
            }
        }
    }

    private nonisolated static func downsampledThumbnail(from data: Data) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 360,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: image)
    }

    func refreshAssets() async {
        guard let api else { return }
        let generation = connectionGeneration
        isLoadingAssets = true
        defer {
            if generation == connectionGeneration {
                isLoadingAssets = false
            }
        }
        do {
            let loaded = try await api.allAssets()
            guard generation == connectionGeneration, self.api === api else { return }
            assets = loaded
            let loadedIds = Set(loaded.map(\.assetId))
            thumbnailImages = thumbnailImages.filter { loadedIds.contains($0.key) }
            failedThumbnailIds.removeAll()
            for summary in loaded {
                if try await existingImportRecord(for: summary.assetId) != nil {
                    guard generation == connectionGeneration, self.api === api else { return }
                    assetStates[summary.assetId] = .imported
                } else if try await history.hasUnconfirmedSubmission(for: summary.assetId) {
                    guard generation == connectionGeneration, self.api === api else { return }
                    assetStates[summary.assetId] = .needsConfirmation
                } else if (try? await downloadStore.cachedAsset(assetId: summary.assetId)) != nil {
                    guard generation == connectionGeneration, self.api === api else { return }
                    assetStates[summary.assetId] = .cached
                } else {
                    guard generation == connectionGeneration, self.api === api else { return }
                    assetStates[summary.assetId] = .available
                }
            }
            overlayQueueStates()
            await refreshStorageOverview()
        } catch {
            guard generation == connectionGeneration, self.api === api else { return }
            errorMessage = error.localizedDescription
        }
    }

    func setSelectionMode(_ enabled: Bool) {
        selectionMode = enabled
        if !enabled { selectedAssetIds = [] }
    }

    func toggleSelection(_ assetId: String) {
        if selectedAssetIds.contains(assetId) {
            selectedAssetIds.remove(assetId)
        } else if canSelect(assetId) {
            selectedAssetIds.insert(assetId)
        }
    }

    func selectAllAvailable() {
        selectedAssetIds = Set(assets.map(\.assetId).filter(canSelect))
    }

    func canSelect(_ assetId: String) -> Bool {
        guard !activeQueueAssetIds.contains(assetId) else { return false }
        switch assetStates[assetId] ?? .available {
        case .imported, .needsConfirmation: return false
        default: return true
        }
    }

    func startSelectedImports() {
        let selected = assets.filter { selectedAssetIds.contains($0.assetId) }
        enqueueAfterPreflight(selected)
    }

    func importAsset(_ summary: CameraAssetSummary) {
        if let existing = queueItems.last(where: {
            $0.deviceId == deviceInfo?.deviceId &&
            $0.summary.assetId == summary.assetId &&
            ($0.status == .failed || $0.status == .cancelled)
        }) {
            retryQueueItem(existing.id)
            return
        }
        enqueueAfterPreflight([summary])
    }

    private func enqueueAfterPreflight(_ summaries: [CameraAssetSummary]) {
        guard !summaries.isEmpty, !isPreparingBatch, let api, let deviceId = deviceInfo?.deviceId else { return }
        isPreparingBatch = true
        Task { [weak self] in
            guard let self else { return }
            defer { isPreparingBatch = false }
            do {
                var runnable: [CameraAssetSummary] = []
                for summary in summaries {
                    if try await history.record(for: summary.assetId) != nil {
                        assetStates[summary.assetId] = .imported
                    } else if try await history.hasUnconfirmedSubmission(for: summary.assetId) {
                        assetStates[summary.assetId] = .needsConfirmation
                    } else if let existing = queueItems.last(where: {
                        $0.deviceId == deviceId && $0.summary.assetId == summary.assetId &&
                        ($0.status == .failed || $0.status == .cancelled)
                    }) {
                        retryQueueItem(existing.id)
                    } else if !queueItems.contains(where: {
                        $0.deviceId == deviceId && $0.summary.assetId == summary.assetId && !$0.status.isTerminal
                    }) {
                        runnable.append(summary)
                    }
                }
                guard !runnable.isEmpty else {
                    selectedAssetIds = []
                    selectionMode = false
                    return
                }
                let preflight = try await storagePreflight(for: runnable, api: api)
                lastPreflight = preflight
                await refreshStorageOverview()
                guard preflight.isSufficient else {
                    errorMessage = L10n.format(
                        "storage.insufficient",
                        ByteCountFormatter.string(fromByteCount: preflight.requiredAdditionalBytes, countStyle: .file),
                        ByteCountFormatter.string(fromByteCount: preflight.availableBytes, countStyle: .file)
                    )
                    return
                }
                let now = Date()
                let newItems = runnable.map {
                    ImportQueueItem(deviceId: deviceId, summary: $0, enqueuedAt: now, updatedAt: now)
                }
                let newItemIds = Set(newItems.map(\.id))
                pendingQueuePersistenceItemIds.formUnion(newItemIds)
                queueItems.append(contentsOf: newItems)
                do {
                    try await persistQueue()
                } catch {
                    queueItems.removeAll { newItemIds.contains($0.id) }
                    pendingQueuePersistenceItemIds.subtract(newItemIds)
                    overlayQueueStates()
                    throw error
                }
                pendingQueuePersistenceItemIds.subtract(newItemIds)
                selectedAssetIds = []
                selectionMode = false
                overlayQueueStates()
                startQueueIfPossible()
            } catch { errorMessage = error.localizedDescription }
        }
    }

    private func storagePreflight(
        for summaries: [CameraAssetSummary],
        api: CameraAPIClient
    ) async throws -> ImportStoragePreflight {
        var additionalDownloadBytes: Int64 = 0
        var additionalAssemblyBytes: Int64 = 0
        var peakAttemptBytes: Int64 = 0
        let parser = ManifestParser()
        for summary in summaries {
            let manifest: ManifestV1
            if let cached = try await downloadStore.cachedAsset(assetId: summary.assetId) {
                manifest = cached.manifest
            } else {
                manifest = try parser.parse(try await api.manifestData(assetId: summary.assetId))
                additionalDownloadBytes = ImportStoragePreflight.clampedAdd(
                    additionalDownloadBytes,
                    manifest.photo.byteLength,
                    manifest.motion?.byteLength ?? 0
                )
            }
            let sourceBytes = ImportStoragePreflight.clampedAdd(
                manifest.photo.byteLength,
                manifest.motion?.byteLength ?? 0
            )
            if manifest.motion != nil {
                if !(await assembler.hasCommittedAssembly(assetId: summary.assetId)) {
                    additionalAssemblyBytes = ImportStoragePreflight.clampedAdd(
                        additionalAssemblyBytes,
                        sourceBytes
                    )
                }
                peakAttemptBytes = max(
                    peakAttemptBytes,
                    ImportStoragePreflight.clampedMultiply(sourceBytes, by: 2)
                )
            }
        }
        return ImportStoragePreflight(
            requiredAdditionalBytes: ImportStoragePreflight.clampedAdd(
                additionalDownloadBytes,
                additionalAssemblyBytes,
                peakAttemptBytes
            ),
            availableBytes: try await downloadStore.availableCapacity()
        )
    }

    func pauseQueue() {
        guard !isQueuePaused else { return }
        isQueuePaused = true
        activeQueueTask?.cancel()
    }

    func resumeQueue() {
        guard isQueuePaused, !isResumingQueue else { return }
        isResumingQueue = true
        let settlingTask = activeQueueTask
        Task {
            await settlingTask?.value
            let pausedItems = Dictionary(uniqueKeysWithValues: queueItems.compactMap {
                $0.status == .paused ? ($0.id, $0) : nil
            })
            for index in queueItems.indices where queueItems[index].status == .paused {
                queueItems[index].status = .queued
                queueItems[index].updatedAt = Date()
            }
            do {
                try await persistQueue()
                isQueuePaused = false
                isResumingQueue = false
                overlayQueueStates()
                startQueueIfPossible()
            } catch {
                for (id, previous) in pausedItems {
                    guard let index = queueItems.firstIndex(where: { $0.id == id }),
                          queueItems[index].status == .queued else { continue }
                    queueItems[index] = previous
                }
                isResumingQueue = false
                overlayQueueStates()
                errorMessage = error.localizedDescription
            }
        }
    }

    func cancelQueueItem(_ id: UUID) {
        guard let index = queueItems.firstIndex(where: { $0.id == id }),
              !pendingQueuePersistenceItemIds.contains(id) else { return }
        cancellationRequestedItemIds.insert(id)
        if activeQueueItemId == id {
            activeQueueTask?.cancel()
        } else if !queueItems[index].status.isTerminal {
            let previous = queueItems[index]
            queueItems[index].status = .cancelled
            queueItems[index].updatedAt = Date()
            cancellationRequestedItemIds.remove(id)
            overlayQueueStates()
            Task {
                do {
                    try await persistQueue()
                } catch {
                    if let current = queueItems.firstIndex(where: { $0.id == id }),
                       queueItems[current].status == .cancelled {
                        queueItems[current] = previous
                        overlayQueueStates()
                    }
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    func retryQueueItem(_ id: UUID) {
        guard let index = queueItems.firstIndex(where: { $0.id == id }),
              queueItems[index].status == .failed || queueItems[index].status == .cancelled,
              !pendingQueuePersistenceItemIds.contains(id) else { return }
        let previous = queueItems[index]
        pendingQueuePersistenceItemIds.insert(id)
        queueItems[index].status = .queued
        queueItems[index].progress = 0
        queueItems[index].errorMessage = nil
        queueItems[index].updatedAt = Date()
        cancellationRequestedItemIds.remove(id)
        overlayQueueStates()
        Task {
            do {
                try await persistQueue()
                pendingQueuePersistenceItemIds.remove(id)
                startQueueIfPossible()
            } catch {
                pendingQueuePersistenceItemIds.remove(id)
                if let current = queueItems.firstIndex(where: { $0.id == id }),
                   queueItems[current].status == .queued {
                    queueItems[current] = previous
                    overlayQueueStates()
                }
                errorMessage = error.localizedDescription
            }
        }
    }

    func explicitlyReimportUnconfirmed(_ id: UUID) {
        guard let index = queueItems.firstIndex(where: { $0.id == id }),
              queueItems[index].status == .needsConfirmation,
              !pendingQueuePersistenceItemIds.contains(id) else { return }
        let assetId = queueItems[index].summary.assetId
        let previous = queueItems[index]
        pendingQueuePersistenceItemIds.insert(id)
        Task {
            do {
                try await history.cancelSubmission(for: assetId)
                guard let current = queueItems.firstIndex(where: { $0.id == id }),
                      queueItems[current].status == .needsConfirmation else {
                    pendingQueuePersistenceItemIds.remove(id)
                    return
                }
                queueItems[current].status = .queued
                queueItems[current].updatedAt = Date()
                try await persistQueue()
                pendingQueuePersistenceItemIds.remove(id)
                overlayQueueStates()
                startQueueIfPossible()
            } catch {
                pendingQueuePersistenceItemIds.remove(id)
                if let current = queueItems.firstIndex(where: { $0.id == id }),
                   queueItems[current].status == .queued {
                    queueItems[current] = previous
                    overlayQueueStates()
                }
                errorMessage = error.localizedDescription
            }
        }
    }

    func clearFinishedQueueItems() {
        guard let deviceId = deviceInfo?.deviceId else { return }
        let removed = queueItems.filter {
            $0.deviceId == deviceId
                && ($0.status == .imported || $0.status == .cancelled)
                && !pendingQueuePersistenceItemIds.contains($0.id)
        }
        guard !removed.isEmpty else { return }
        let removedIds = Set(removed.map(\.id))
        queueItems.removeAll { removedIds.contains($0.id) }
        overlayQueueStates()
        Task {
            do {
                try await persistQueue()
            } catch {
                let existingIds = Set(queueItems.map(\.id))
                queueItems.append(contentsOf: removed.filter { !existingIds.contains($0.id) })
                queueItems.sort { $0.enqueuedAt < $1.enqueuedAt }
                overlayQueueStates()
                errorMessage = error.localizedDescription
            }
        }
    }

    private func startQueueIfPossible() {
        guard activeQueueTask == nil, !isQueuePaused, let api, let deviceId = deviceInfo?.deviceId,
              queueItems.contains(where: {
                  $0.deviceId == deviceId && $0.status == .queued
                      && !pendingQueuePersistenceItemIds.contains($0.id)
              }) else { return }
        activeQueueTask = Task { [weak self] in
            guard let self else { return }
            await runQueue(api: api, deviceId: deviceId)
        }
    }

    private func runQueue(api: CameraAPIClient, deviceId: String) async {
        defer {
            activeQueueTask = nil
            activeQueueItemId = nil
            if !isQueuePaused { startQueueIfPossible() }
        }
        while !Task.isCancelled, !isQueuePaused,
              let item = queueItems.first(where: {
                  $0.deviceId == deviceId && $0.status == .queued
                      && !pendingQueuePersistenceItemIds.contains($0.id)
              }) {
            activeQueueItemId = item.id
            await processQueueItem(item, api: api)
            activeQueueItemId = nil
        }
        await refreshStorageOverview()
    }

    private func processQueueItem(_ original: ImportQueueItem, api: CameraAPIClient) async {
        let id = original.id
        let summary = original.summary
        var submissionStarted = false
        do {
            if try await history.record(for: summary.assetId) != nil {
                try await setQueueStatus(id, .imported, progress: 1)
                return
            }
            if try await history.hasUnconfirmedSubmission(for: summary.assetId) {
                try await setQueueStatus(id, .needsConfirmation)
                return
            }
            try await requireSufficientStorage(for: [summary], api: api)
            try await setQueueStatus(id, .downloading, progress: 0)
            let cached = try await downloadStore.download(summary: summary, api: api) { [weak self] progress in
                Task { @MainActor in self?.setQueueProgress(id, progress: progress) }
            }
            try Task.checkCancellation()
            try await setQueueStatus(id, .verifying, progress: 1)
            guard let validated = try await downloadStore.cachedAsset(assetId: summary.assetId) else {
                throw DownloadStoreError.missingResource(summary.assetId)
            }
            let kind: ImportedAssetKind
            let photoURL: URL
            let pairedVideoURL: URL?
            if validated.motionURL != nil {
                try await setQueueStatus(id, .assembling, progress: 1)
                let assembled = try await preparedAssembly(for: validated)
                guard let videoURL = assembled.pairedVideoURL else {
                    throw LivePhotoAssemblyError.missingVideoTrack
                }
                kind = .livePhoto
                photoURL = assembled.photoURL
                pairedVideoURL = videoURL
            } else {
                kind = .photo
                photoURL = cached.photoURL
                pairedVideoURL = nil
                try await setQueueStatus(id, .cached, progress: 1)
            }
            try Task.checkCancellation()
            try await setQueueStatus(id, .authorizing, progress: 1)
            try await photoImporter.authorizeForAdditions()
            let caption = try await api.caption(assetId: summary.assetId)
            try Task.checkCancellation()
            guard try await history.beginSubmission(assetId: summary.assetId, kind: kind) else {
                try await setQueueStatus(
                    id,
                    try await history.record(for: summary.assetId) == nil ? .needsConfirmation : .imported,
                    progress: 1
                )
                return
            }
            submissionStarted = true
            try await setQueueStatus(id, .importing, progress: 1)
            let captureDate = validated.manifest.createdAt
            let localIdentifier: String
            do {
                if let pairedVideoURL {
                    localIdentifier = try await photoImporter.importLivePhoto(
                        photoURL: photoURL,
                        pairedVideoURL: pairedVideoURL,
                        captureDate: captureDate,
                        caption: caption
                    )
                } else {
                    localIdentifier = try await photoImporter.importPhoto(
                        photoURL: photoURL,
                        captureDate: captureDate,
                        caption: caption
                    )
                }
            } catch let error as PhotoLibraryImportError {
                switch error {
                case .permissionDenied, .photoKitFailed:
                    try await history.cancelSubmission(for: summary.assetId)
                    submissionStarted = false
                    throw error
                case .missingPlaceholder:
                    try await setQueueStatus(id, .needsConfirmation)
                    return
                }
            }
            do {
                try await history.save(ImportRecord(
                    assetId: summary.assetId,
                    localIdentifier: localIdentifier,
                    kind: kind,
                    importedAt: Date(),
                    caption: caption,
                    aspectRatio: validated.manifest.aspectRatio
                ))
            } catch {
                try await setQueueStatus(id, .needsConfirmation)
                return
            }
            submissionStarted = false
            assetStates[summary.assetId] = .imported
            try await setQueueStatus(id, .imported, progress: 1)
        } catch is CancellationError {
            if submissionStarted {
                try? await setQueueStatus(id, .needsConfirmation)
            } else if cancellationRequestedItemIds.remove(id) != nil {
                try? await setQueueStatus(id, .cancelled)
            } else {
                try? await setQueueStatus(id, .paused)
            }
        } catch {
            if submissionStarted {
                try? await setQueueStatus(id, .needsConfirmation)
            } else {
                try? await setQueueStatus(id, .failed, errorMessage: error.localizedDescription)
            }
        }
    }

    private func requireSufficientStorage(
        for summaries: [CameraAssetSummary],
        api: CameraAPIClient
    ) async throws {
        let preflight = try await storagePreflight(for: summaries, api: api)
        lastPreflight = preflight
        guard preflight.isSufficient else {
            throw ImportQueueProcessingError.insufficientStorage(preflight)
        }
    }

    private func requireSufficientAssemblyStorage(for cached: CachedAsset) async throws {
        let sourceBytes = ImportStoragePreflight.clampedAdd(
            cached.manifest.photo.byteLength,
            cached.manifest.motion?.byteLength ?? 0
        )
        let committedBytes = await assembler.hasCommittedAssembly(assetId: cached.manifest.assetId)
            ? 0
            : sourceBytes
        let preflight = ImportStoragePreflight(
            requiredAdditionalBytes: ImportStoragePreflight.clampedAdd(
                committedBytes,
                ImportStoragePreflight.clampedMultiply(sourceBytes, by: 2)
            ),
            availableBytes: try await downloadStore.availableCapacity()
        )
        lastPreflight = preflight
        guard preflight.isSufficient else {
            throw ImportQueueProcessingError.insufficientStorage(preflight)
        }
    }

    private func preparedAssembly(for cached: CachedAsset) async throws -> AssembledAsset {
        if let committed = await assembler.committedAssembly(
            assetId: cached.manifest.assetId,
            deviceModelIdentifier: cached.manifest.deviceModelIdentifier
        ) {
            return committed
        }
        try await requireSufficientAssemblyStorage(for: cached)
        return try await assembler.assemble(cached)
    }

    private func setQueueProgress(_ id: UUID, progress: Double) {
        guard let index = queueItems.firstIndex(where: { $0.id == id }),
              queueItems[index].status == .downloading else { return }
        queueItems[index].progress = min(max(progress, 0), 1)
        assetStates[queueItems[index].summary.assetId] = .downloading(queueItems[index].progress)
    }

    private func setQueueStatus(
        _ id: UUID,
        _ status: ImportQueueItemStatus,
        progress: Double? = nil,
        errorMessage: String? = nil
    ) async throws {
        guard let index = queueItems.firstIndex(where: { $0.id == id }) else { return }
        queueItems[index].status = status
        if let progress { queueItems[index].progress = progress }
        queueItems[index].errorMessage = errorMessage
        queueItems[index].updatedAt = Date()
        overlayQueueStates()
        try await persistQueue()
    }

    private func overlayQueueStates() {
        for item in queueItems {
            switch item.status {
            case .queued: assetStates[item.summary.assetId] = .queued
            case .downloading: assetStates[item.summary.assetId] = .downloading(item.progress)
            case .verifying: assetStates[item.summary.assetId] = .verifying
            case .cached: assetStates[item.summary.assetId] = .cached
            case .assembling: assetStates[item.summary.assetId] = .assembling
            case .authorizing: assetStates[item.summary.assetId] = .authorizing
            case .importing: assetStates[item.summary.assetId] = .importing
            case .paused: assetStates[item.summary.assetId] = .paused
            case .cancelled: assetStates[item.summary.assetId] = .cancelled
            case .imported: break
            case .needsConfirmation: assetStates[item.summary.assetId] = .needsConfirmation
            case .failed: assetStates[item.summary.assetId] = .failed(item.errorMessage ?? L10n.text("queue.unknown_error"))
            }
        }
    }

    private func persistQueue() async throws {
        try await queueStore.save(queueItems)
    }

    private func restoreQueue() async {
        do {
            queueItems = try await queueStore.loadRecoveringInterruptedItems()
            for index in queueItems.indices {
                let assetId = queueItems[index].summary.assetId
                if try await history.record(for: assetId) != nil {
                    queueItems[index].status = .imported
                    queueItems[index].progress = 1
                } else if try await history.hasUnconfirmedSubmission(for: assetId) {
                    queueItems[index].status = .needsConfirmation
                }
            }
            try await persistQueue()
            overlayQueueStates()
        } catch { errorMessage = error.localizedDescription }
    }

    func refreshStorageOverview() async {
        do {
            let downloads = try await downloadStore.storageUsage()
            let assembly = try await assembler.storageUsage()
            let capacity = try await downloadStore.capacityOverview()
            let cachedEntries = try await downloadStore.verifiedAssetStorageEntries()
            let assembledUsage = try await assembler.committedAssemblyStorageUsage()
            let importedIds = Set(try await history.allRecords().map(\.assetId))
            let unconfirmedIds = try await history.unconfirmedAssetIds()
            let bundleURL = Bundle.main.bundleURL
            let appBytes = await Task.detached(priority: .utility) {
                Self.allocatedStorageBytes(at: bundleURL)
            }.value
            let queueDates = Dictionary(
                queueItems.map { ($0.summary.assetId, $0.summary.createdAt) },
                uniquingKeysWith: { first, _ in first }
            )
            let activeIds = activeQueueAssetIds
            var itemsById: [String: ImportPhotoStorageItem] = [:]
            for entry in cachedEntries {
                let assembled = assembledUsage[entry.assetId]
                itemsById[entry.assetId] = ImportPhotoStorageItem(
                    assetId: entry.assetId,
                    date: entry.createdAt
                        ?? queueDates[entry.assetId].flatMap(RetroLiveISO8601.date(from:)),
                    totalBytes: ImportStoragePreflight.clampedAdd(
                        entry.bytes,
                        assembled?.bytes ?? 0
                    ),
                    hasMotion: entry.hasMotion || assembled != nil,
                    photoURL: entry.photoURL,
                    pairedPhotoURL: assembled?.photoURL,
                    pairedVideoURL: assembled?.pairedVideoURL,
                    aspectRatio: entry.aspectRatio,
                    isInActiveQueue: activeIds.contains(entry.assetId)
                )
            }
            for (assetId, entry) in assembledUsage where itemsById[assetId] == nil {
                itemsById[assetId] = ImportPhotoStorageItem(
                    assetId: assetId,
                    date: queueDates[assetId].flatMap(RetroLiveISO8601.date(from:)),
                    totalBytes: entry.bytes,
                    hasMotion: true,
                    photoURL: entry.photoURL,
                    pairedPhotoURL: entry.photoURL,
                    pairedVideoURL: entry.pairedVideoURL,
                    aspectRatio: nil,
                    isInActiveQueue: activeIds.contains(assetId)
                )
            }
            photoStorageItems = itemsById.values.sorted { lhs, rhs in
                if lhs.date != rhs.date { return (lhs.date ?? .distantPast) > (rhs.date ?? .distantPast) }
                return lhs.assetId < rhs.assetId
            }
            importedStorageAssetIds = importedIds
            unconfirmedStorageAssetIds = unconfirmedIds
            let presentIds = Set(itemsById.keys)
            storageThumbnailImages = storageThumbnailImages.filter { presentIds.contains($0.key) }
            storageOverview = ImportStorageOverview(
                appBytes: appBytes,
                managedBytes: ImportStoragePreflight.clampedAdd(
                    downloads.verified,
                    assembly.committed,
                    downloads.temporary,
                    assembly.temporary
                ),
                totalBytes: capacity.total,
                availableBytes: capacity.available
            )
        } catch { errorMessage = error.localizedDescription }
    }

    private nonisolated static func allocatedStorageBytes(at directory: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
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
            let values = try? url.resourceValues(forKeys: [
                .isRegularFileKey,
                .fileSizeKey,
                .fileAllocatedSizeKey,
                .totalFileAllocatedSizeKey
            ])
            guard values?.isRegularFile == true else { continue }
            total += Int64(
                values?.totalFileAllocatedSize ??
                values?.fileAllocatedSize ??
                values?.fileSize ?? 0
            )
        }
        return total
    }

    func loadStorageThumbnail(for item: ImportPhotoStorageItem) async {
        guard storageThumbnailImages[item.assetId] == nil,
              let photoURL = item.photoURL else { return }
        let image = await Task.detached(priority: .utility) {
            guard let data = try? Data(contentsOf: photoURL, options: .mappedIfSafe) else {
                return nil as UIImage?
            }
            return Self.downsampledThumbnail(from: data)
        }.value
        if let image { storageThumbnailImages[item.assetId] = image }
    }

    /// Imports one photo straight from its cached files, without downloading it from the camera again.
    func importCachedPhoto(_ item: ImportPhotoStorageItem) async throws {
        let assetId = item.assetId
        guard !activeQueueAssetIds.contains(assetId) else { return }
        if try await history.record(for: assetId) != nil {
            assetStates[assetId] = .imported
            await refreshStorageOverview()
            return
        }
        guard try await history.hasUnconfirmedSubmission(for: assetId) == false else {
            assetStates[assetId] = .needsConfirmation
            await refreshStorageOverview()
            throw CachedPhotoImportError.unconfirmedSubmission
        }

        let cached = try? await downloadStore.cachedAsset(assetId: assetId)
        let committed: AssembledAsset?
        if let cached {
            committed = await assembler.committedAssembly(
                assetId: assetId,
                deviceModelIdentifier: cached.manifest.deviceModelIdentifier
            )
        } else {
            committed = await assembler.committedAssembly(assetId: assetId)
        }

        let kind: ImportedAssetKind
        let photoURL: URL
        let pairedVideoURL: URL?
        let captureDate: Date
        let aspectRatio: ManifestV1.AspectRatio?
        if let cached {
            captureDate = cached.manifest.createdAt
            aspectRatio = cached.manifest.aspectRatio
            if cached.motionURL != nil {
                let assembled = try await preparedAssembly(for: cached)
                guard let videoURL = assembled.pairedVideoURL else {
                    throw LivePhotoAssemblyError.missingVideoTrack
                }
                kind = .livePhoto
                photoURL = assembled.photoURL
                pairedVideoURL = videoURL
            } else {
                kind = .photo
                photoURL = cached.photoURL
                pairedVideoURL = nil
            }
        } else if let committed, let videoURL = committed.pairedVideoURL {
            captureDate = item.date ?? Date()
            aspectRatio = nil
            kind = .livePhoto
            photoURL = committed.photoURL
            pairedVideoURL = videoURL
        } else {
            throw CachedPhotoImportError.missingFiles
        }

        try await photoImporter.authorizeForAdditions()
        let caption: String?
        if let api {
            caption = try? await api.caption(assetId: assetId)
        } else {
            caption = nil
        }

        guard try await history.beginSubmission(assetId: assetId, kind: kind) else {
            if try await history.record(for: assetId) != nil {
                assetStates[assetId] = .imported
            } else {
                assetStates[assetId] = .needsConfirmation
            }
            await refreshStorageOverview()
            return
        }

        assetStates[assetId] = .importing
        do {
            let localIdentifier: String
            if let pairedVideoURL {
                localIdentifier = try await photoImporter.importLivePhoto(
                    photoURL: photoURL,
                    pairedVideoURL: pairedVideoURL,
                    captureDate: captureDate,
                    caption: caption
                )
            } else {
                localIdentifier = try await photoImporter.importPhoto(
                    photoURL: photoURL,
                    captureDate: captureDate,
                    caption: caption
                )
            }
            do {
                try await history.save(ImportRecord(
                    assetId: assetId,
                    localIdentifier: localIdentifier,
                    kind: kind,
                    importedAt: Date(),
                    caption: caption,
                    aspectRatio: aspectRatio
                ))
            } catch {
                assetStates[assetId] = .needsConfirmation
                await refreshStorageOverview()
                throw error
            }
            assetStates[assetId] = .imported
        } catch let error as PhotoLibraryImportError {
            switch error {
            case .permissionDenied, .photoKitFailed:
                try? await history.cancelSubmission(for: assetId)
                assetStates[assetId] = .cached
            case .missingPlaceholder:
                assetStates[assetId] = .needsConfirmation
            }
            await refreshStorageOverview()
            throw error
        } catch {
            assetStates[assetId] = .needsConfirmation
            await refreshStorageOverview()
            throw error
        }
        await refreshStorageOverview()
    }

    func deletePhotoStorageItem(_ item: ImportPhotoStorageItem) async {
        guard !activeQueueAssetIds.contains(item.assetId) else { return }
        await performCleanup {
            try await assembler.removeCommittedAssembly(assetId: item.assetId)
            try await downloadStore.removeCachedAsset(assetId: item.assetId)
        }
    }

    func cleanCachedData() {
        Task { await performCleanup {
            try await assembler.removeAllCommittedAssemblies(excluding: activeQueueAssetIds)
            try await downloadStore.removeAllCachedAssets(excluding: activeQueueAssetIds)
            try await downloadStore.removeTemporaryData(excluding: activeQueueAssetIds)
            try await assembler.removeTemporaryData()
        } }
    }

    func forgetAllRememberedDevices() {
        do {
            try rememberedDeviceStore.removeAll()
            refreshRememberedDevices()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func refreshRememberedDevices() {
        do {
            let records = try rememberedDeviceStore.records()
            rememberedDevices = records.sorted { $0.lastConnectedAt > $1.lastConnectedAt }
            rememberedEndpointCameras = records.compactMap { record in
                guard let host = record.host, let port = record.port, port > 0,
                      !record.serviceName.isEmpty else { return nil }
                return DiscoveredCamera(
                    id: "remembered|\(record.serviceName)",
                    name: record.deviceName.isEmpty ? record.serviceName : record.deviceName,
                    host: host,
                    port: port,
                    rememberedServiceName: record.serviceName
                )
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    @discardableResult
    func forgetRememberedDevice(_ serviceName: String) -> Bool {
        do {
            try rememberedDeviceStore.remove(serviceName: serviceName)
            refreshRememberedDevices()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    private func performCleanup(_ operation: () async throws -> Void) async {
        do {
            try await operation()
            await refreshStorageOverview()
            await refreshLocalAssetStates()
        } catch { errorMessage = error.localizedDescription }
    }

    private func refreshLocalAssetStates() async {
        for asset in assets where !activeQueueAssetIds.contains(asset.assetId) {
            if (try? await existingImportRecord(for: asset.assetId)) != nil {
                assetStates[asset.assetId] = .imported
            } else if (try? await history.hasUnconfirmedSubmission(for: asset.assetId)) == true {
                assetStates[asset.assetId] = .needsConfirmation
            } else if (try? await downloadStore.cachedAsset(assetId: asset.assetId)) != nil {
                assetStates[asset.assetId] = .cached
            } else {
                assetStates[asset.assetId] = .available
            }
        }
        overlayQueueStates()
    }

    func refreshImportStatuses() async {
        await refreshLocalAssetStates()
    }

    private func existingImportRecord(for assetId: String) async throws -> ImportRecord? {
        guard let record = try await history.record(for: assetId) else { return nil }
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else { return record }
        let result = PHAsset.fetchAssets(
            withLocalIdentifiers: [record.localIdentifier],
            options: nil
        )
        guard result.firstObject == nil else { return record }
        try await history.removeRecord(for: assetId)
        return nil
    }

    func disconnect() {
        disconnect(restartDiscovery: true)
    }

    func disconnectForBackground() {
        disconnect(restartDiscovery: false)
    }

    private func disconnect(restartDiscovery: Bool) {
        connectionGeneration &+= 1
        pauseQueue()
        if let api { Task { await api.disconnect() } }
        api = nil
        selectedCamera = nil
        selectedDeviceId = nil
        deviceInfo = nil
        assets = []
        assetStates = [:]
        thumbnailImages = [:]
        assetAspectRatios = [:]
        loadingThumbnailIds = []
        failedThumbnailIds = []
        selectedAssetIds = []
        selectionMode = false
        pairingCode = ""
        pairingErrorMessage = nil
        pairingRetryAvailableAt = nil
        lastAttemptedPairingCode = nil
        isPairing = false
        isLoadingAssets = false
        connectionState = .pairing
        errorMessage = nil
        if restartDiscovery {
            discovery.start()
        } else {
            discovery.stop()
        }
    }

    func forgetSelectedDevice() {
        if let key = rememberedDevices.first(where: { $0.deviceId == deviceInfo?.deviceId })?.serviceName,
           !forgetRememberedDevice(key) { return }
        disconnect()
    }

    private func restoreRememberedSession(
        for camera: DiscoveredCamera,
        api: CameraAPIClient
    ) {
        let generation = connectionGeneration
        connectionState = .restoring
        Task { [weak self] in
            guard let self else { return }
            await self.performRememberedRestore(for: camera, api: api, generation: generation)
        }
    }

    private func performRememberedRestore(
        for camera: DiscoveredCamera,
        api: CameraAPIClient,
        generation: Int
    ) async {
        var restoredRecord: RememberedDeviceRecord?
        var authenticatedWithCredential = false
        do {
            let hint = savedRecord(for: camera)
            // Cameras that only saved a temporary bearer session restore directly, as before.
            let health: CameraHealth?
            if let hint, !hint.hasDeviceCredential {
                health = nil
            } else {
                health = try await api.health()
            }
            guard generation == connectionGeneration, self.api === api else { return }
            selectedDeviceId = health?.deviceId ?? hint?.deviceId
            guard let record = resolvedRememberedRecord(hint: hint, health: health) else {
                fallBackToPairing()
                return
            }
            restoredRecord = record
            if let clientId = record.clientId, let deviceToken = record.deviceToken {
                guard health?.deviceId == record.deviceId else {
                    fallBackToPairing()
                    return
                }
                try await requestRememberedSession(
                    clientId: clientId,
                    deviceToken: deviceToken,
                    expectedDeviceId: record.deviceId,
                    challenge: health?.challenge,
                    api: api
                )
                authenticatedWithCredential = true
            } else if let session = record.session {
                try await api.restore(session)
            } else {
                fallBackToPairing()
                return
            }
            let info = try await api.deviceInfo()
            guard generation == connectionGeneration, self.api === api else {
                await api.disconnect()
                return
            }
            guard info.deviceId == record.deviceId,
                  rememberedDeviceStore.record(for: record.serviceName) == record else {
                selectedDeviceId = nil
                await api.disconnect()
                fallBackToPairing()
                return
            }
            saveRestoredRecord(record, info: info, camera: camera)
            await finishConnection(to: info)
            if isQueuePaused { resumeQueue() } else { startQueueIfPossible() }
        } catch {
            guard generation == connectionGeneration, self.api === api else { return }
            if !authenticatedWithCredential, (error as? CameraAPIError) == .unauthorized {
                invalidateRejectedCredential(restoredRecord)
                connectionState = .pairing
                pairingErrorMessage = L10n.text("pairing.saved_expired")
            } else {
                connectionState = .reconnectFailed
            }
        }
    }

    /// Finds the saved record this endpoint should restore. An explicit hint must still report the
    /// same device ID; otherwise the endpoint is matched by the device ID published in `/health`.
    private func resolvedRememberedRecord(
        hint: RememberedDeviceRecord?,
        health: CameraHealth?
    ) -> RememberedDeviceRecord? {
        let serviceName: String
        if let hint {
            if let reportedId = health?.deviceId, reportedId != hint.deviceId { return nil }
            serviceName = hint.serviceName
        } else {
            guard let deviceId = health?.deviceId,
                  let saved = rememberedDevices.first(where: { $0.deviceId == deviceId }) else {
                return nil
            }
            serviceName = saved.serviceName
        }
        return rememberedDeviceStore.record(for: serviceName)
    }

    private func fallBackToPairing() {
        connectionState = .pairing
    }

    /// Exchanges the device credential for a temporary bearer session. The camera's challenge is
    /// single-use and shared between reconnecting clients, so a 409 is retried once with a fresh one.
    private func requestRememberedSession(
        clientId: String,
        deviceToken: String,
        expectedDeviceId: String,
        challenge: String?,
        api: CameraAPIClient
    ) async throws {
        var currentChallenge = challenge
        for attempt in 0..<2 {
            guard let challenge = currentChallenge else { throw CameraAPIError.invalidPayload("health") }
            do {
                try await api.createRememberedSession(
                    clientId: clientId, deviceToken: deviceToken, challenge: challenge
                )
                return
            } catch let CameraAPIError.server(status, _) where status == 409 && attempt == 0 {
                let refreshed = try await api.health()
                guard refreshed.deviceId == expectedDeviceId else {
                    throw CameraAPIError.invalidPayload("health")
                }
                currentChallenge = refreshed.challenge
            }
        }
    }

    private func saveRestoredRecord(
        _ record: RememberedDeviceRecord,
        info: CameraDeviceInfo,
        camera: DiscoveredCamera
    ) {
        do {
            try saveRecord(
                serviceName: record.serviceName,
                clientId: record.clientId,
                deviceToken: record.deviceToken,
                session: record.hasDeviceCredential ? nil : record.session,
                info: info,
                camera: camera
            )
        } catch { errorMessage = error.localizedDescription }
    }

    func retryRestoreSelectedDevice() {
        guard connectionState == .reconnectFailed,
              let camera = selectedCamera,
              let api else { return }
        restoreRememberedSession(for: camera, api: api)
    }

    private func invalidateRejectedCredential(_ rejected: RememberedDeviceRecord?) {
        guard let rejected,
              var record = rememberedDeviceStore.record(for: rejected.serviceName) else { return }
        record.session = nil
        record.deviceToken = nil
        do { try rememberedDeviceStore.save(record) }
        catch { errorMessage = error.localizedDescription }
        refreshRememberedDevices()
    }

    func showPairingForSelectedDevice() {
        pairingErrorMessage = nil
        connectionState = .pairing
    }
}
