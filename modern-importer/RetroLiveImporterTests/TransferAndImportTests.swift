import CryptoKit
@preconcurrency import AVFoundation
import CoreVideo
import Foundation
import ImageIO
import XCTest
@testable import RetroLiveImporter

final class MockURLProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        do {
            guard let handler = Self.handler else { throw URLError(.badServerResponse) }
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

final class TransferAndImportTests: XCTestCase {
    func testRememberedDevicesRetainExpiredPairingsAndCanRemoveIndividualRecords() throws {
        let store = KeychainRememberedDeviceStore(service: "com.retrolive.tests.remembered-device.\(UUID())")
        defer { try? store.removeAll() }

        let now = Date()
        let valid = RememberedDeviceRecord(
            serviceName: "camera-one",
            deviceId: "one",
            deviceName: "iPhone 4S",
            clientId: "11111111-2222-4333-8444-555555555555",
            session: PairingSession(token: "valid", expiresAt: now.addingTimeInterval(3600)),
            lastConnectedAt: now
        )
        let expired = RememberedDeviceRecord(
            serviceName: "camera-two",
            deviceId: "two",
            deviceName: "iPhone 5",
            clientId: "22222222-2222-4333-8444-555555555555",
            session: PairingSession(token: "expired", expiresAt: now.addingTimeInterval(-60)),
            lastConnectedAt: now.addingTimeInterval(-3600)
        )
        let rememberedDevice = RememberedDeviceRecord(
            serviceName: "camera-three",
            deviceId: "three",
            deviceName: "iPhone 4S",
            clientId: "33333333-2222-4333-8444-555555555555",
            deviceToken: String(repeating: "t", count: 64),
            session: PairingSession(token: "expired", expiresAt: now.addingTimeInterval(-60)),
            lastConnectedAt: now.addingTimeInterval(-7200)
        )

        try store.save(valid)
        try store.save(expired)
        try store.save(rememberedDevice)
        // Records written before device-level credentials existed still decode.
        let legacyJSON = try JSONSerialization.data(withJSONObject: [
            "serviceName": "legacy-camera",
            "deviceId": "legacy",
            "deviceName": "Legacy",
            "lastConnectedAt": 0
        ])
        let legacy = try JSONDecoder().decode(RememberedDeviceRecord.self, from: legacyJSON)
        XCTAssertNil(legacy.clientId)
        XCTAssertNil(legacy.deviceToken)
        XCTAssertNil(legacy.session)

        XCTAssertEqual(Set(try store.records().map(\.serviceName)), [
            "camera-one", "camera-two", "camera-three"
        ])
        XCTAssertEqual(store.record(for: valid.serviceName), valid)
        XCTAssertNil(store.record(for: expired.serviceName))
        // A device credential keeps the device reconnectable after its temporary session expires.
        XCTAssertEqual(store.record(for: rememberedDevice.serviceName), rememberedDevice)
        XCTAssertTrue(rememberedDevice.canReconnectWithoutPairingCode)
        XCTAssertFalse(expired.canReconnectWithoutPairingCode)

        let retained = try XCTUnwrap(store.records().first { $0.serviceName == expired.serviceName })
        XCTAssertEqual(retained.deviceName, expired.deviceName)
        XCTAssertEqual(retained.lastConnectedAt, expired.lastConnectedAt)
        XCTAssertNil(retained.session)

        try store.remove(serviceName: valid.serviceName)
        XCTAssertEqual(Set(try store.records().map(\.serviceName)), ["camera-two", "camera-three"])

        try store.removeAll()
        XCTAssertTrue(try store.records().isEmpty)
    }

    func testImportQueueRecoveryRestartsSafeStagesAndQuarantinesImporting() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("RetroLiveTests-\(UUID().uuidString)/queue", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let fileURL = root.appendingPathComponent("import-queue.json")
        let summaryA = CameraAssetSummary(
            assetId: UUID().uuidString,
            createdAt: "2026-08-13T00:00:00Z",
            thumbnailURL: nil,
            manifestURL: "/manifest-a",
            hasMotion: true
        )
        let summaryB = CameraAssetSummary(
            assetId: UUID().uuidString,
            createdAt: "2026-08-13T00:01:00Z",
            thumbnailURL: nil,
            manifestURL: "/manifest-b",
            hasMotion: false,
            origin: "deviceLibrary"
        )
        let store = ImportQueueStore(fileURL: fileURL)
        try await store.save([
            ImportQueueItem(deviceId: "device", summary: summaryA, status: .downloading, progress: 0.5),
            ImportQueueItem(deviceId: "device", summary: summaryB, status: .importing, progress: 1)
        ])

        let recovered = try await ImportQueueStore(fileURL: fileURL).loadRecoveringInterruptedItems()
        XCTAssertEqual(recovered[0].status, .queued)
        XCTAssertEqual(recovered[0].progress, 0)
        XCTAssertEqual(recovered[1].status, .needsConfirmation)
        XCTAssertEqual(recovered[1].summary.origin, "deviceLibrary")
        XCTAssertTrue(recovered[1].summary.isDeviceLibraryPhoto)
    }

    func testStoragePreflightRetainsSafetyMargin() {
        let sufficient = ImportStoragePreflight(
            requiredAdditionalBytes: 100,
            availableBytes: ImportStoragePreflight.safetyMarginBytes + 100
        )
        let insufficient = ImportStoragePreflight(
            requiredAdditionalBytes: 101,
            availableBytes: ImportStoragePreflight.safetyMarginBytes + 100
        )
        XCTAssertTrue(sufficient.isSufficient)
        XCTAssertFalse(insufficient.isSufficient)
    }

    func testStoragePreflightArithmeticSaturatesInsteadOfOverflowing() {
        XCTAssertEqual(
            ImportStoragePreflight.clampedAdd(Int64.max - 1, 2),
            Int64.max
        )
        XCTAssertEqual(
            ImportStoragePreflight.clampedMultiply(Int64.max / 2 + 1, by: 2),
            Int64.max
        )
        XCTAssertEqual(ImportStoragePreflight.clampedAdd(20, -10), 20)
    }

    func testManifestCaptureDateUsesCanonicalTimestamp() throws {
        let manifest = try ManifestParser().parse(try fixtureData("manifest-v1"))
        XCTAssertEqual(
            manifest.createdAt.timeIntervalSince1970,
            1_785_950_414.125,
            accuracy: 0.000_001
        )
    }

    override func tearDown() {
        MockURLProtocol.handler = nil
        super.tearDown()
    }

    func testCameraURLAndPaginatedAPI() async throws {
        let camera = DiscoveredCamera(
            id: "camera",
            name: "RetroLive-1234",
            host: "camera.local.",
            port: 8080
        )
        XCTAssertEqual(camera.baseURL.absoluteString, "http://camera.local:8080/api/v1")
        XCTAssertEqual(camera.endpointDescription, "camera.local:8080")
        let session = mockSession()
        let client = CameraAPIClient(baseURL: camera.baseURL, session: session)
        MockURLProtocol.handler = { request in
            let path = request.url!.path
            if path.hasSuffix("/session") {
                return Self.response(request, status: 200, json: [
                    "token": "abcdefghijklmnopqrstuvwxyz123456",
                    "expiresInSeconds": 900
                ])
            }
            XCTAssertEqual(
                request.value(forHTTPHeaderField: "Authorization"),
                "Bearer abcdefghijklmnopqrstuvwxyz123456"
            )
            if path.hasSuffix("/device") {
                return Self.response(request, status: 200, json: [
                    "protocolVersion": 1,
                    "deviceId": "AAAAAAAA-AAAA-4AAA-8AAA-AAAAAAAAAAAA",
                    "deviceName": "Camera",
                    "modelIdentifier": "iPhone4,1",
                    "systemVersion": "6.1.6",
                    "appVersion": "1.0",
                    "assetCount": 2,
                    "capabilities": [
                        "rangeDownload": true,
                        "batchExport": false,
                        "delete": false
                    ]
                ])
            }
            let cursor = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "cursor" })?.value
            let id = cursor == nil
                ? "BBBBBBBB-BBBB-4BBB-8BBB-BBBBBBBBBBBB"
                : "CCCCCCCC-CCCC-4CCC-8CCC-CCCCCCCCCCCC"
            let nextCursor: Any = cursor == nil ? id : NSNull()
            return Self.response(request, status: 200, json: [
                "items": [[
                    "assetId": id,
                    "createdAt": "2026-08-08T10:00:00.000Z",
                    "manifestURL": "/api/v1/assets/\(id)/manifest"
                ]],
                "nextCursor": nextCursor
            ])
        }

        let pairing = try await client.pair(
            code: "123456",
            clientName: "Tests",
            clientId: "11111111-2222-4333-8444-555555555555"
        )
        XCTAssertNil(pairing.deviceToken)
        let deviceInfo = try await client.deviceInfo()
        XCTAssertEqual(deviceInfo.assetCount, 2)
        let assets = try await client.allAssets(pageSize: 1)
        XCTAssertEqual(assets.map(\.assetId), [
            "BBBBBBBB-BBBB-4BBB-8BBB-BBBBBBBBBBBB",
            "CCCCCCCC-CCCC-4CCC-8CCC-CCCCCCCCCCCC"
        ])
    }

    func testDeviceLibraryOriginIsValidatedAndCapabilitiesAreOptional() async throws {
        let session = mockSession()
        let baseURL = URL(string: "http://camera.local:8080/api/v1")!
        let client = CameraAPIClient(baseURL: baseURL, session: session)
        let libraryId = "DDDDDDDD-DDDD-4DDD-8DDD-DDDDDDDDDDDD"
        let cameraId = "EEEEEEEE-EEEE-4EEE-8EEE-EEEEEEEEEEEE"
        let legacyId = "FFFFFFFF-FFFF-4FFF-8FFF-FFFFFFFFFFFF"
        MockURLProtocol.handler = { request in
            let path = request.url!.path
            if path.hasSuffix("/session") {
                return Self.response(request, status: 200, json: [
                    "token": "abcdefghijklmnopqrstuvwxyz123456",
                    "expiresInSeconds": 900
                ])
            }
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-RetroLive-Device-Photos"), "original")
            if path.hasSuffix("/device") {
                return Self.response(request, status: 200, json: [
                    "protocolVersion": 1,
                    "deviceId": "AAAAAAAA-AAAA-4AAA-8AAA-AAAAAAAAAAAA",
                    "deviceName": "Camera",
                    "modelIdentifier": "iPhone5,2",
                    "systemVersion": "7.1.2",
                    "appVersion": "1.0",
                    "assetCount": 3,
                    "capabilities": [
                        "rangeDownload": true,
                        "batchExport": true,
                        "delete": true,
                        "devicePhotoLibrary": true
                    ]
                ])
            }
            if path.hasSuffix("/assets") {
                return Self.response(request, status: 200, json: [
                    "items": [
                        [
                            "assetId": libraryId,
                            "createdAt": "2025-07-14T09:30:05.250Z",
                            "manifestURL": "/api/v1/assets/\(libraryId)/manifest",
                            "thumbnailURL": "/api/v1/assets/\(libraryId)/thumbnail",
                            "hasMotion": false,
                            "origin": "deviceLibrary"
                        ],
                        [
                            "assetId": cameraId,
                            "createdAt": "2026-08-08T10:00:00.000Z",
                            "manifestURL": "/api/v1/assets/\(cameraId)/manifest",
                            "origin": "camera"
                        ],
                        [
                            "assetId": legacyId,
                            "createdAt": "2026-08-09T10:00:00.000Z",
                            "manifestURL": "/api/v1/assets/\(legacyId)/manifest"
                        ]
                    ],
                    "nextCursor": NSNull()
                ])
            }
            return Self.response(request, status: 404, json: ["error": "missing"])
        }

        try await client.pair(
            code: "123456",
            clientName: "Tests",
            clientId: "22222222-3333-4444-8555-666666666666"
        )
        let device = try await client.deviceInfo()
        XCTAssertEqual(device.capabilities.devicePhotoLibrary, true)
        let assets = try await client.allAssets()
        XCTAssertEqual(assets.map(\.assetId), [libraryId, cameraId, legacyId])
        XCTAssertTrue(assets[0].isDeviceLibraryPhoto)
        XCTAssertFalse(assets[1].isDeviceLibraryPhoto)
        XCTAssertFalse(assets[2].isDeviceLibraryPhoto)

        let unknownOriginSession = mockSession()
        let unknownClient = CameraAPIClient(baseURL: baseURL, session: unknownOriginSession)
        MockURLProtocol.handler = { request in
            let path = request.url!.path
            if path.hasSuffix("/session") {
                return Self.response(request, status: 200, json: [
                    "token": "abcdefghijklmnopqrstuvwxyz123456",
                    "expiresInSeconds": 900
                ])
            }
            return Self.response(request, status: 200, json: [
                "items": [[
                    "assetId": libraryId,
                    "createdAt": "2025-07-14T09:30:05.250Z",
                    "manifestURL": "/api/v1/assets/\(libraryId)/manifest",
                    "origin": "somewhereElse"
                ]],
                "nextCursor": NSNull()
            ])
        }
        try await unknownClient.pair(
            code: "123456",
            clientName: "Tests",
            clientId: "22222222-3333-4444-8555-666666666666"
        )
        do {
            _ = try await unknownClient.allAssets()
            XCTFail("Expected unknown origin to be rejected")
        } catch let error as CameraAPIError {
            XCTAssertEqual(error, .invalidPayload("assets.items"))
        }

        MockURLProtocol.handler = { request in
            let path = request.url!.path
            if path.hasSuffix("/session") {
                return Self.response(request, status: 200, json: [
                    "token": "abcdefghijklmnopqrstuvwxyz123456",
                    "expiresInSeconds": 900
                ])
            }
            return Self.response(request, status: 200, json: [
                "protocolVersion": 1,
                "deviceId": "AAAAAAAA-AAAA-4AAA-8AAA-AAAAAAAAAAAA",
                "deviceName": "Camera",
                "modelIdentifier": "iPhone4,1",
                "systemVersion": "6.1.6",
                "appVersion": "1.0",
                "assetCount": 0,
                "capabilities": [
                    "rangeDownload": true,
                    "batchExport": false,
                    "delete": false
                ]
            ])
        }
        let legacyClient = CameraAPIClient(baseURL: baseURL, session: mockSession())
        try await legacyClient.pair(
            code: "123456",
            clientName: "Tests",
            clientId: "22222222-3333-4444-8555-666666666666"
        )
        let legacyDevice = try await legacyClient.deviceInfo()
        XCTAssertNil(legacyDevice.capabilities.devicePhotoLibrary)
    }

    func testPairingSessionCanBeRestoredAndThumbnailIsAuthorized() async throws {
        let session = mockSession()
        let baseURL = URL(string: "http://camera.local:8080/api/v1")!
        let client = CameraAPIClient(baseURL: baseURL, session: session)
        let thumbnail = Data("thumbnail-payload".utf8)
        let photo = Data("full-photo-payload".utf8)
        MockURLProtocol.handler = { request in
            let path = request.url!.path
            if path.hasSuffix("/session") {
                return Self.response(request, status: 200, json: [
                    "token": "abcdefghijklmnopqrstuvwxyz123456",
                    "expiresInSeconds": 900
                ])
            }
            XCTAssertEqual(
                request.value(forHTTPHeaderField: "Authorization"),
                "Bearer abcdefghijklmnopqrstuvwxyz123456"
            )
            if path.hasSuffix("/thumbnail") {
                return Self.response(request, status: 200, data: thumbnail)
            }
            if path.hasSuffix("/photo") {
                return Self.response(request, status: 200, data: photo)
            }
            return Self.response(request, status: 200, json: [
                "protocolVersion": 1,
                "deviceId": "AAAAAAAA-AAAA-4AAA-8AAA-AAAAAAAAAAAA",
                "deviceName": "Camera",
                "modelIdentifier": "iPhone4,1",
                "systemVersion": "6.1.6",
                "appVersion": "1.0",
                "assetCount": 1,
                "capabilities": [
                    "rangeDownload": true,
                    "batchExport": false,
                    "delete": false
                ]
            ])
        }

        let pairing = try await client.pair(
            code: "123456",
            clientName: "Tests",
            clientId: "11111111-2222-4333-8444-555555555555",
            rememberDevice: true
        )
        let pairingSession = pairing.session
        XCTAssertTrue(pairingSession.isValid)
        let summary = CameraAssetSummary(
            assetId: "BBBBBBBB-BBBB-4BBB-8BBB-BBBBBBBBBBBB",
            createdAt: "2026-08-08T10:00:00.000Z",
            thumbnailURL: "/api/v1/assets/BBBBBBBB-BBBB-4BBB-8BBB-BBBBBBBBBBBB/thumbnail",
            manifestURL: "/api/v1/assets/BBBBBBBB-BBBB-4BBB-8BBB-BBBBBBBBBBBB/manifest",
            hasMotion: true
        )
        let loadedThumbnail = try await client.previewData(for: summary)
        XCTAssertEqual(loadedThumbnail, thumbnail)
        let loadedPhoto = try await client.photoData(for: summary)
        XCTAssertEqual(loadedPhoto, photo)

        let restoredClient = CameraAPIClient(baseURL: baseURL, session: session)
        try await restoredClient.restore(pairingSession)
        let device = try await restoredClient.deviceInfo()
        XCTAssertEqual(device.deviceName, "Camera")
    }

    func testRememberedDeviceExchangesDeviceTokenWithoutPairingCode() async throws {
        let session = mockSession()
        let baseURL = URL(string: "http://camera.local:8080/api/v1")!
        let client = CameraAPIClient(baseURL: baseURL, session: session)
        let clientId = "11111111-2222-4333-8444-555555555555"
        let deviceToken = String(repeating: "d", count: 64)
        let pairingToken = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
        let renewedToken = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
        let challenge = String(repeating: "a", count: 64)
        MockURLProtocol.handler = { request in
            if request.url!.path.hasSuffix("/session") {
                let body = (try? JSONSerialization.jsonObject(with: Self.requestBody(request))) as? [String: Any]
                if body?["pairingCode"] != nil {
                    XCTAssertEqual(body?["clientId"] as? String, clientId)
                    XCTAssertEqual(body?["rememberDevice"] as? Bool, true)
                    return Self.response(request, status: 200, json: [
                        "token": pairingToken,
                        "expiresInSeconds": 900,
                        "deviceToken": deviceToken,
                        "clientId": clientId
                    ])
                }
                XCTAssertEqual(body?["clientId"] as? String, clientId)
                XCTAssertNil(body?["deviceToken"])
                XCTAssertEqual(body?["challenge"] as? String, challenge)
                XCTAssertEqual(body?["proof"] as? String, "3d622134250b885e5c65b6d622e95c673bd071f53ac339cce5c0f13b82730e28")
                XCTAssertNil(body?["pairingCode"])
                return Self.response(request, status: 200, json: [
                    "token": renewedToken,
                    "expiresInSeconds": 900
                ])
            }
            XCTAssertEqual(
                request.value(forHTTPHeaderField: "Authorization"),
                "Bearer \(renewedToken)"
            )
            return Self.response(request, status: 200, json: [
                "protocolVersion": 1,
                "deviceId": "AAAAAAAA-AAAA-4AAA-8AAA-AAAAAAAAAAAA",
                "deviceName": "Camera",
                "modelIdentifier": "iPhone4,1",
                "systemVersion": "6.1.6",
                "appVersion": "1.0",
                "assetCount": 0,
                "capabilities": [
                    "rangeDownload": true,
                    "batchExport": false,
                    "delete": false
                ]
            ])
        }

        let pairing = try await client.pair(
            code: "123456",
            clientName: "Tests",
            clientId: clientId,
            rememberDevice: true
        )
        XCTAssertEqual(pairing.deviceToken, deviceToken)

        try await client.createRememberedSession(
            clientId: clientId,
            deviceToken: deviceToken,
            challenge: challenge
        )
        let info = try await client.deviceInfo()
        XCTAssertEqual(info.deviceName, "Camera")
    }

    func testRememberedSessionRejectsNonCanonicalClientIdentifier() async throws {
        let client = CameraAPIClient(
            baseURL: URL(string: "http://camera.local:8080/api/v1")!,
            session: mockSession()
        )
        do {
            try await client.createRememberedSession(
                clientId: "AAAAAAAA-BBBB-4CCC-8DDD-EEEEEEEEEEEE".lowercased(),
                deviceToken: String(repeating: "d", count: 64),
                challenge: String(repeating: "a", count: 64)
            )
            XCTFail("Expected invalidRequest")
        } catch CameraAPIError.invalidRequest {
        }
    }

    func testPaginationLoopIsRejected() async throws {
        let session = mockSession()
        let client = CameraAPIClient(
            baseURL: URL(string: "http://camera.local:8080/api/v1")!,
            session: session
        )
        let assetId = "AAAAAAAA-AAAA-4AAA-8AAA-AAAAAAAAAAAA"
        MockURLProtocol.handler = { request in
            if request.url!.path.hasSuffix("/session") {
                return Self.response(request, status: 200, json: [
                    "token": "abcdefghijklmnopqrstuvwxyz123456",
                    "expiresInSeconds": 900
                ])
            }
            let hasCursor = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?
                .queryItems?.contains(where: { $0.name == "cursor" }) == true
            let items: [[String: String]] = hasCursor ? [] : [[
                "assetId": assetId,
                "createdAt": "2026-08-08T10:00:00.000Z",
                "manifestURL": "/api/v1/assets/\(assetId)/manifest"
            ]]
            return Self.response(request, status: 200, json: [
                "items": items,
                "nextCursor": assetId
            ])
        }
        try await client.pair(
            code: "123456",
            clientName: "Tests",
            clientId: "11111111-2222-4333-8444-555555555555"
        )
        do {
            _ = try await client.allAssets(pageSize: 1)
            XCTFail("Expected repeated pagination cursor to fail")
        } catch {
            XCTAssertEqual(error as? CameraAPIError, .paginationLoop)
        }
    }

    func testRangeResumeValidationAndHistoryIdempotency() async throws {
        let temporary = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let assetId = "DDDDDDDD-DDDD-4DDD-8DDD-DDDDDDDDDDDD"
        let photo = Data("verified-photo-payload".utf8)
        let manifestData = try photoOnlyManifest(
            assetId: assetId,
            photo: photo
        )
        let partialCount = 7
        let staging = temporary
            .appendingPathComponent("Downloads/Temporary/\(assetId)", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        try manifestData.write(to: staging.appendingPathComponent("manifest.json"))
        try photo.prefix(partialCount).write(
            to: staging.appendingPathComponent("photo.jpg.partial")
        )

        let session = mockSession()
        let client = CameraAPIClient(
            baseURL: URL(string: "http://camera.local:8080/api/v1")!,
            session: session
        )
        MockURLProtocol.handler = { request in
            if request.url!.path.hasSuffix("/session") {
                return Self.response(request, status: 200, json: [
                    "token": "abcdefghijklmnopqrstuvwxyz123456",
                    "expiresInSeconds": 900
                ])
            }
            if request.url!.path.hasSuffix("/manifest") {
                return Self.response(request, status: 200, data: manifestData)
            }
            if request.url!.path.hasSuffix("/caption") {
                XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer abcdefghijklmnopqrstuvwxyz123456")
                if request.url!.path.contains(assetId) {
                    return Self.response(request, status: 200, json: ["caption": "照片说明 • Caption"])
                }
                return Self.response(request, status: 404, json: ["error": "Route not found"])
            }
            XCTAssertEqual(
                request.value(forHTTPHeaderField: "Range"),
                "bytes=\(partialCount)-"
            )
            return Self.response(
                request,
                status: 206,
                data: photo.dropFirst(partialCount),
                headers: [
                    "Content-Range": "bytes \(partialCount)-\(photo.count - 1)/\(photo.count)"
                ]
            )
        }
        try await client.pair(
            code: "123456",
            clientName: "Tests",
            clientId: "11111111-2222-4333-8444-555555555555"
        )
        let store = DownloadStore(
            rootURL: temporary.appendingPathComponent("Downloads"),
            session: session
        )
        func download() async throws -> CachedAsset {
            let source = try await store.currentManifest(assetId: assetId, api: client)
            return try await store.download(source: source, api: client)
        }
        let cached = try await download()
        XCTAssertEqual(try Data(contentsOf: cached.photoURL), photo)
        XCTAssertNil(cached.motionURL)
        let storageEntries = try await store.verifiedAssetStorageEntries()
        let downloadUsage = try await store.storageUsage()
        XCTAssertEqual(storageEntries.map(\.assetId), [assetId])
        XCTAssertEqual(storageEntries.first?.bytes, downloadUsage.verified)
        XCTAssertEqual(storageEntries.first?.hasMotion, false)
        XCTAssertNotNil(storageEntries.first?.createdAt)
        let caption = try await client.caption(assetId: assetId)
        XCTAssertEqual(caption, "照片说明 • Caption")
        let unsupportedCaption = try await client.caption(assetId: UUID().uuidString)
        XCTAssertNil(unsupportedCaption)

        let history = ImportHistoryStore(
            fileURL: temporary.appendingPathComponent("history.json")
        )
        let first = ImportRecord(
            assetId: assetId,
            localIdentifier: "photos-1",
            kind: .photo,
            importedAt: Date(timeIntervalSince1970: 1)
        )
        let replacement = ImportRecord(
            assetId: assetId,
            localIdentifier: "photos-2",
            kind: .livePhoto,
            importedAt: Date(timeIntervalSince1970: 2),
            caption: caption
        )
        try await history.save(first)
        try await history.save(replacement)
        let records = try await history.allRecords()
        XCTAssertEqual(records, [replacement])

        // A filter edit preserves the identifier and can even preserve the file length.
        let filtered = Data(photo.reversed())
        let editedManifest = try photoOnlyManifest(assetId: assetId, photo: filtered)
        MockURLProtocol.handler = { request in
            if request.url!.path.hasSuffix("/manifest") {
                return Self.response(request, status: 200, data: editedManifest)
            }
            return Self.response(request, status: 200, data: filtered)
        }
        let refreshed = try await download()
        XCTAssertEqual(try Data(contentsOf: refreshed.photoURL), filtered)
        MockURLProtocol.handler = { request in
            if request.url!.path.hasSuffix("/manifest") {
                return Self.response(request, status: 200, data: editedManifest)
            }
            XCTFail("Unchanged media should not be downloaded again")
            throw URLError(.badURL)
        }
        _ = try await download()

        // Metadata-only updates must commit a new snapshot without fetching media.
        var metadata = try XCTUnwrap(JSONSerialization.jsonObject(with: editedManifest) as? [String: Any])
        metadata["deviceModelIdentifier"] = "TestCamera"
        let metadataOnly = try JSONSerialization.data(withJSONObject: metadata)
        MockURLProtocol.handler = { request in
            guard request.url?.path.hasSuffix("/manifest") == true else {
                XCTFail("Metadata-only changes should reuse the verified still")
                throw URLError(.badURL)
            }
            return Self.response(request, status: 200, data: metadataOnly)
        }
        let relinked = try await download()
        XCTAssertEqual(relinked.manifest.deviceModelIdentifier, "TestCamera")
        XCTAssertEqual(try Data(contentsOf: relinked.photoURL), filtered)

        // Interrupted after receiving the last byte but before renaming the partial.
        try await store.removeCachedAsset(assetId: assetId)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        try metadataOnly.write(to: staging.appendingPathComponent("manifest.json"))
        try filtered.write(to: staging.appendingPathComponent("photo.jpg.partial"))
        let resumed = try await download()
        XCTAssertEqual(try Data(contentsOf: resumed.photoURL), filtered)
        try Data(filtered.reversed()).write(to: resumed.photoURL)
        let corrupt = try await store.cachedAsset(assetId: assetId, revalidate: true)
        XCTAssertNil(corrupt, "An in-memory entry cannot mask later file corruption")
        try await store.removeCachedAsset(assetId: assetId)
        let remainingEntries = try await store.verifiedAssetStorageEntries()
        XCTAssertTrue(remainingEntries.isEmpty)
    }

    func testImportJournalPersistsUnconfirmedSubmissionAndMigratesLegacyHistory() async throws {
        let temporary = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let fileURL = temporary.appendingPathComponent("history.json")
        let assetId = "EEEEEEEE-EEEE-4EEE-8EEE-EEEEEEEEEEEE"
        let history = ImportHistoryStore(fileURL: fileURL)

        let began = try await history.beginSubmission(assetId: assetId, kind: .livePhoto)
        let beganTwice = try await history.beginSubmission(assetId: assetId, kind: .livePhoto)
        let isUnconfirmed = try await history.hasUnconfirmedSubmission(for: assetId)
        let pendingRecord = try await history.record(for: assetId)
        XCTAssertTrue(began)
        XCTAssertFalse(beganTwice)
        XCTAssertTrue(isUnconfirmed)
        XCTAssertNil(pendingRecord)

        let relaunched = ImportHistoryStore(fileURL: fileURL)
        let relaunchedIsUnconfirmed = try await relaunched.hasUnconfirmedSubmission(for: assetId)
        XCTAssertTrue(relaunchedIsUnconfirmed)
        try await relaunched.cancelSubmission(for: assetId)
        let cancelledIsUnconfirmed = try await relaunched.hasUnconfirmedSubmission(for: assetId)
        XCTAssertFalse(cancelledIsUnconfirmed)

        let legacyRecord = ImportRecord(
            assetId: assetId,
            localIdentifier: "legacy-photo-id",
            kind: .photo,
            importedAt: Date(timeIntervalSince1970: 10)
        )
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try JSONEncoder().encode([legacyRecord]).write(to: fileURL, options: .atomic)
        let migrated = ImportHistoryStore(fileURL: fileURL)
        let migratedRecord = try await migrated.record(for: assetId)
        XCTAssertEqual(migratedRecord, legacyRecord)
        try await migrated.save(legacyRecord)
        let migratedRecords = try await migrated.allRecords()
        XCTAssertEqual(migratedRecords, [legacyRecord])
    }

    func testAssemblerAppliesSameFourThreeFrameToPhotoAndMotion() async throws {
        let temporary = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        let photoURL = temporary.appendingPathComponent("photo.jpg")
        let motionURL = temporary.appendingPathComponent("motion.mov")
        try writeTestJPEG(
            to: photoURL,
            size: CGSize(width: 640, height: 480),
            properties: [
                kCGImagePropertyTIFFDictionary: ["Make": "RetroLive", "Model": "Test Camera"],
                kCGImagePropertyExifDictionary: ["Flash": 1, "DateTimeOriginal": "2026:08:10 00:00:00"],
                kCGImagePropertyGPSDictionary: [
                    "Latitude": 33.86, "LatitudeRef": "S", "Longitude": 151.21, "LongitudeRef": "E"
                ]
            ]
        )
        try await writeTestMovie(to: motionURL, size: CGSize(width: 640, height: 360))
        let assetId = UUID().uuidString.uppercased()
        func sourceManifest(stillTime: Double) throws -> ManifestV1 {
            try ManifestParser().parse(try JSONSerialization.data(withJSONObject: [
                "schemaVersion": 1,
                "assetId": assetId,
                "createdAt": "2026-08-10T00:00:00.000Z",
                "orientation": 1,
                "aspectRatio": "4:3",
                "photo": [
                    "width": 640,
                    "height": 480, "byteLength": 1, "sha256": String(repeating: "0", count: 64)
                ],
                "motion": [
                    "durationSeconds": 1.0, "stillImageTimeSeconds": stillTime,
                    "width": 640, "height": 360,
                    "byteLength": 1, "sha256": String(repeating: "0", count: 64)
                ],
                "deviceModelIdentifier": "test"
            ]))
        }
        let manifest = try sourceManifest(stillTime: 0.5)
        let assembler = LivePhotoAssembler(
            rootURL: temporary.appendingPathComponent("assembly", isDirectory: true)
        )
        let cached = CachedAsset(
            manifest: manifest,
            directoryURL: temporary,
            photoURL: photoURL,
            motionURL: motionURL
        )
        let assembled = try await assembler.assemble(cached)
        let newFrame = try sourceManifest(stillTime: 0.25)
        let stale = await assembler.committedAssembly(assetId: assetId, source: newFrame)
        XCTAssertNil(stale)
        try FileManager.default.removeItem(at: photoURL)
        try FileManager.default.removeItem(at: motionURL)
        let reused = try await assembler.assemble(cached)
        XCTAssertEqual(reused.photoURL, assembled.photoURL)
        XCTAssertEqual(reused.pairedVideoURL, assembled.pairedVideoURL)
        let assemblyUsage = try await assembler.committedAssemblyStorageUsage()
        let committedUsage = try await assembler.storageUsage()
        XCTAssertEqual(assemblyUsage[manifest.assetId]?.bytes, committedUsage.committed)
        XCTAssertGreaterThan(assemblyUsage[manifest.assetId]?.bytes ?? 0, 0)

        let photoSource = try XCTUnwrap(CGImageSourceCreateWithURL(assembled.photoURL as CFURL, nil))
        let properties = try XCTUnwrap(
            CGImageSourceCopyPropertiesAtIndex(photoSource, 0, nil) as? [CFString: Any]
        )
        XCTAssertEqual((properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue, 480)
        XCTAssertEqual((properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue, 360)
        let makerApple = try XCTUnwrap(
            properties[kCGImagePropertyMakerAppleDictionary] as? [String: Any]
        )
        XCTAssertEqual(makerApple["17"] as? String, assetId)
        let tiff = try XCTUnwrap(properties[kCGImagePropertyTIFFDictionary] as? [String: Any])
        XCTAssertEqual(tiff["Make"] as? String, "RetroLive")
        XCTAssertEqual(tiff["Model"] as? String, "Test Camera")
        let exif = try XCTUnwrap(properties[kCGImagePropertyExifDictionary] as? [String: Any])
        XCTAssertEqual(exif["Flash"] as? NSNumber, 1)
        XCTAssertEqual(exif["DateTimeOriginal"] as? String, "2026:08:10 00:00:00")
        let location = try XCTUnwrap(PhotoLibraryImporter.captureLocation(in: assembled.photoURL))
        XCTAssertEqual(location.coordinate.latitude, -33.86, accuracy: 0.00001)
        XCTAssertEqual(location.coordinate.longitude, 151.21, accuracy: 0.00001)
        let videoAsset = AVURLAsset(url: try XCTUnwrap(assembled.pairedVideoURL))
        let tracks = try await videoAsset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let bounds = CGRect(origin: .zero, size: try await track.load(.naturalSize))
            .applying(try await track.load(.preferredTransform))
        XCTAssertEqual(abs(bounds.width), 480, accuracy: 1)
        XCTAssertEqual(abs(bounds.height), 360, accuracy: 1)

        try await assembler.removeCommittedAssembly(assetId: manifest.assetId)
        let remainingUsage = try await assembler.committedAssemblyStorageUsage()
        XCTAssertNil(remainingUsage[manifest.assetId])
    }

    func testPhotoOnlyAssemblyRetainsGPSAndOlderPhotosHaveNoLocation() async throws {
        let temporary = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        let photoURL = temporary.appendingPathComponent("photo.jpg")
        try writeTestJPEG(to: photoURL, size: CGSize(width: 640, height: 480))
        XCTAssertNil(PhotoLibraryImporter.captureLocation(in: photoURL))

        try writeTestJPEG(
            to: photoURL,
            size: CGSize(width: 640, height: 480),
            properties: [kCGImagePropertyGPSDictionary: [
                "Latitude": 37.77, "LatitudeRef": "N", "Longitude": 122.42, "LongitudeRef": "W"
            ]]
        )
        let assetId = UUID().uuidString.uppercased()
        let photo = try Data(contentsOf: photoURL)
        let manifest = try ManifestParser().parse(try JSONSerialization.data(withJSONObject: [
            "schemaVersion": 1,
            "assetId": assetId,
            "createdAt": "2026-08-10T00:00:00.000Z",
            "orientation": 1,
            "aspectRatio": "4:3",
            "photo": [
                "width": 640, "height": 480, "byteLength": photo.count,
                "sha256": SHA256.hash(data: photo).map { String(format: "%02x", $0) }.joined()
            ],
            "deviceModelIdentifier": "iPhone5,2"
        ]))
        let assembler = LivePhotoAssembler(rootURL: temporary.appendingPathComponent("assembly"))
        let assembled = try await assembler.assemble(CachedAsset(
            manifest: manifest, directoryURL: temporary, photoURL: photoURL, motionURL: nil
        ))
        XCTAssertNil(assembled.pairedVideoURL)
        let location = try XCTUnwrap(PhotoLibraryImporter.captureLocation(in: assembled.photoURL))
        XCTAssertEqual(location.coordinate.latitude, 37.77, accuracy: 0.00001)
        XCTAssertEqual(location.coordinate.longitude, -122.42, accuracy: 0.00001)
    }

    func testAssemblerSuppliesMissingCameraMakeAndModelFromManifestDevice() async throws {
        let temporary = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        let photoURL = temporary.appendingPathComponent("photo.jpg")
        let motionURL = temporary.appendingPathComponent("motion.mov")
        try writeTestJPEG(
            to: photoURL,
            size: CGSize(width: 640, height: 480),
            properties: [
                kCGImagePropertyExifDictionary: [
                    "LensModel": "iPhone 5c back camera 4.12mm f/2.4"
                ]
            ]
        )
        try await writeTestMovie(to: motionURL, size: CGSize(width: 640, height: 480))
        let assetId = UUID().uuidString.uppercased()
        let manifest = try ManifestParser().parse(try JSONSerialization.data(withJSONObject: [
            "schemaVersion": 1,
            "assetId": assetId,
            "createdAt": "2026-08-16T00:00:00.000Z",
            "orientation": 1,
            "aspectRatio": "4:3",
            "photo": [
                "width": 640,
                "height": 480, "byteLength": 1, "sha256": String(repeating: "0", count: 64)
            ],
            "motion": [
                "durationSeconds": 1.0, "stillImageTimeSeconds": 0.5,
                "width": 640, "height": 480,
                "byteLength": 1, "sha256": String(repeating: "0", count: 64)
            ],
            "deviceModelIdentifier": "iPhone5,3"
        ]))
        let assembler = LivePhotoAssembler(
            rootURL: temporary.appendingPathComponent("assembly", isDirectory: true)
        )
        let cached = CachedAsset(
            manifest: manifest,
            directoryURL: temporary,
            photoURL: photoURL,
            motionURL: motionURL
        )
        let firstAssembly = try await assembler.assemble(cached)
        try writeTestJPEG(
            to: firstAssembly.photoURL,
            size: CGSize(width: 640, height: 480),
            properties: [
                kCGImagePropertyExifDictionary: [
                    "LensModel": "iPhone 5c back camera 4.12mm f/2.4"
                ]
            ]
        )
        let assembled = try await assembler.assemble(cached)

        let source = try XCTUnwrap(CGImageSourceCreateWithURL(assembled.photoURL as CFURL, nil))
        let properties = try XCTUnwrap(
            CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        )
        let tiff = try XCTUnwrap(properties[kCGImagePropertyTIFFDictionary] as? [String: Any])
        XCTAssertEqual(tiff["Make"] as? String, "Apple")
        XCTAssertEqual(tiff["Model"] as? String, "iPhone 5c")
        let exif = try XCTUnwrap(properties[kCGImagePropertyExifDictionary] as? [String: Any])
        XCTAssertEqual(exif["LensModel"] as? String, "iPhone 5c back camera 4.12mm f/2.4")
    }

    private func mockSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    private func writeTestJPEG(
        to url: URL,
        size: CGSize,
        properties: [CFString: Any]? = nil
    ) throws {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: Int(size.width),
            height: Int(size.height),
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(
            url as CFURL,
            "public.jpeg" as CFString,
            1,
            nil
        ))
        let defaultProperties: [CFString: Any] = [
            kCGImagePropertyTIFFDictionary: [
                "Make": "RetroLive",
                "Model": "Test Camera"
            ],
            kCGImagePropertyExifDictionary: [
                "Flash": 1,
                "DateTimeOriginal": "2026:08:10 00:00:00"
            ]
        ]
        CGImageDestinationAddImage(
            destination,
            try XCTUnwrap(context.makeImage()),
            (properties ?? defaultProperties) as CFDictionary
        )
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }

    private func writeTestMovie(to url: URL, size: CGSize) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height)
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: Int(size.width),
                kCVPixelBufferHeightKey as String: Int(size.height)
            ]
        )
        XCTAssertTrue(writer.canAdd(input))
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<30 {
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(for: .milliseconds(1))
            }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, try XCTUnwrap(adaptor.pixelBufferPool), &buffer)
            let pixelBuffer = try XCTUnwrap(buffer)
            CVPixelBufferLockBaseAddress(pixelBuffer, [])
            if let base = CVPixelBufferGetBaseAddress(pixelBuffer) {
                memset(base, Int32(frame * 3), CVPixelBufferGetBytesPerRow(pixelBuffer) * Int(size.height))
            }
            CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
            XCTAssertTrue(adaptor.append(
                pixelBuffer,
                withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30)
            ))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
    }

    private func photoOnlyManifest(assetId: String, photo: Data) throws -> Data {
        let source = try fixtureData("photo-only-v1")
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: source) as? [String: Any]
        )
        object["assetId"] = assetId
        var image = try XCTUnwrap(object["photo"] as? [String: Any])
        image["byteLength"] = photo.count
        image["sha256"] = SHA256.hash(data: photo)
            .map { String(format: "%02x", $0) }
            .joined()
        object["photo"] = image
        return try JSONSerialization.data(withJSONObject: object)
    }

    private func fixtureData(_ name: String) throws -> Data {
        let bundle = Bundle(for: Self.self)
        let url = try XCTUnwrap(
            bundle.url(
                forResource: name,
                withExtension: "json",
                subdirectory: "examples"
            )
        )
        return try Data(contentsOf: url)
    }

    private static func requestBody(_ request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else { break }
            data.append(buffer, count: count)
        }
        return data
    }

    private static func response(
        _ request: URLRequest,
        status: Int,
        json: Any
    ) -> (HTTPURLResponse, Data) {
        response(
            request,
            status: status,
            data: try! JSONSerialization.data(withJSONObject: json)
        )
    }

    private static func response(
        _ request: URLRequest,
        status: Int,
        data: some DataProtocol,
        headers: [String: String] = [:]
    ) -> (HTTPURLResponse, Data) {
        (
            HTTPURLResponse(
                url: request.url!,
                statusCode: status,
                httpVersion: "HTTP/1.1",
                headerFields: headers
            )!,
            Data(data)
        )
    }
}
