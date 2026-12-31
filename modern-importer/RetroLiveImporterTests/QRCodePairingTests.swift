import CryptoKit
import Darwin
import Foundation
import XCTest
@testable import RetroLiveImporter

private final class QRRequestLog: @unchecked Sendable {
    struct Entry: Sendable {
        let method: String
        let path: String
        let authorization: String?
        let body: Data?
    }

    private let lock = NSLock()
    private var storage: [Entry] = []

    func append(_ request: URLRequest) {
        let entry = Entry(
            method: request.httpMethod ?? "",
            path: request.url?.path ?? "",
            authorization: request.value(forHTTPHeaderField: "Authorization"),
            body: Self.bodyData(of: request)
        )
        lock.lock()
        storage.append(entry)
        lock.unlock()
    }

    func entries() -> [Entry] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    private static func bodyData(of request: URLRequest) -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = buffer.withUnsafeMutableBytes { raw -> Int in
                stream.read(raw.bindMemory(to: UInt8.self).baseAddress!, maxLength: 4096)
            }
            guard count > 0 else { break }
            data.append(buffer, count: count)
        }
        return data
    }
}

private final class InMemoryRememberedDeviceStore: RememberedDeviceStoring {
    var storage: [String: RememberedDeviceRecord] = [:]

    var recordsUnavailable = false
    var unavailableRecordReads: Set<Int> = []
    private var readCount = 0

    func record(for serviceName: String) -> RememberedDeviceRecord? {
        readCount += 1
        if unavailableRecordReads.contains(readCount) { return nil }
        guard let record = storage[serviceName], record.canReconnectWithoutPairingCode else {
            return nil
        }
        return record
    }

    func records() throws -> [RememberedDeviceRecord] {
        if recordsUnavailable { throw RememberedDeviceStoreError.keychain(-25308) }
        return Array(storage.values)
    }

    func save(_ record: RememberedDeviceRecord) throws {
        storage[record.serviceName] = record
    }

    func remove(serviceName: String) throws {
        storage.removeValue(forKey: serviceName)
    }

    func removeAll() throws {
        storage.removeAll()
    }
}

private actor RecordingPhotoImporter: PhotoLibraryImporting {
    private var photoImports: [(url: URL, caption: String?)] = []

    func authorizeForAdditions() async throws {}

    func importPhoto(photoURL: URL, captureDate: Date, caption: String?) async throws -> String {
        photoImports.append((photoURL, caption))
        return "local-photo-\(photoImports.count)"
    }

    func importLivePhoto(
        photoURL: URL,
        pairedVideoURL: URL,
        captureDate: Date,
        caption: String?
    ) async throws -> String {
        return "local-live-photo"
    }

    func photoImportCount() -> Int {
        photoImports.count
    }

    func firstImportedFileExists() -> Bool {
        guard let url = photoImports.first?.url else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }
}

@MainActor
final class QRCodePairingTests: XCTestCase {
    private struct Environment {
        let model: ImporterViewModel
        let store: InMemoryRememberedDeviceStore
        let photoImporter: RecordingPhotoImporter
        let log: QRRequestLog
        let root: URL
    }

    private let payloadString =
        "retrolive://connect/192.168.100.254/8080/123456?v=1&n=Stephen%27s%20iPhone%204S%20%E2%80%94%20%E6%97%A7%E6%89%8B%E6%9C%BA"
    private let assetId = "BBBBBBBB-BBBB-4BBB-8BBB-BBBBBBBBBBBB"
    private let deviceId = "AAAAAAAA-AAAA-4AAA-8AAA-AAAAAAAAAAAA"
    private let token = String(repeating: "a", count: 32)

    func testParserAcceptsValidPayloadAndRejectsMalformedBodies() throws {
        let payload = try XCTUnwrap(QRPayloadParser.parse(payloadString))
        XCTAssertEqual(payload.ipv4Address, "192.168.100.254")
        XCTAssertEqual(payload.port, 8080)
        XCTAssertEqual(payload.pairingCode, "123456")
        XCTAssertEqual(payload.cameraName, "Stephen's iPhone 4S — 旧手机")

        let plain = try XCTUnwrap(QRPayloadParser.parse(
            "retrolive://connect/192.168.1.20/8080/482913?v=1"
        ))
        XCTAssertNil(plain.cameraName)
        XCTAssertEqual(plain.ipv4Address, "192.168.1.20")

        let unknownQuery = try XCTUnwrap(QRPayloadParser.parse(
            "retrolive://connect/192.168.1.20/1/000001?v=1&extra=ignored"
        ))
        XCTAssertNil(unknownQuery.cameraName)

        let rejected = [
            "not a URL",
            "http://connect/192.168.1.20/8080/123456?v=1",
            "retrolive://connect/192.168.1.20/8080/48291?v=1",
            "retrolive://connect/192.168.1.20/8080/1234567?v=1",
            "retrolive://connect/192.168.1.20/8080/48291a?v=1",
            "retrolive://connect/192.168.1.20/8080/482913?v=2",
            "retrolive://connect/192.168.1.20/8080/482913?n=Test",
            "retrolive://connect/192.168.1.20/8080/482913?v=1&n=",
            "retrolive://connect/2001:db8::1/8080/123456?v=1",
            "retrolive://connect/192.168.1.256/8080/123456?v=1",
            "retrolive://connect/192.168.1.01/8080/123456?v=1",
            "retrolive://connect/192.168.1.20/0/123456?v=1",
            "retrolive://connect/192.168.1.20/65536/123456?v=1",
            "retrolive://connect/192.168.1.20/08080/123456?v=1",
            "retrolive://connect/192.168.1.20/+8080/123456?v=1",
            "retrolive://connect/192.168.1.20/8080/123456?v=1&n=bad%ZZ",
            "retrolive://connect/192.168.1.20/8080/123456?v=1&n=bad%00name",
            "retrolive://connect/192.168.1.20/8080/123456?v=1&n=bad%2",
            "retrolive://connect/192.168.1.20/8080/123456?v=1&n=A&n=B",
            "retrolive://connect/192.168.1.20/8080/123456?v=1&v=1",
            "retrolive://connect/192.168.1.20/8080/123456?v=01",
            "retrolive://connect/192.168.1.20/8080/123456?v=1&extra=ignored&x",
            "retrolive://connect/192.168.1.20/8080/123456?v=1&n=a\nb",
            "retrolive://connect/192.168.1.20/8080/123456",
            "retrolive://CONNECT/192.168.1.20/8080/123456?v=1",
            "retrolive://pair/192.168.1.20/8080/123456?v=1",
            "retrolive://connect/[2001:db8::1]/8080/123456?v=1",
            "retrolive://connect/192.168.1/8080/123456?v=1",
            "retrolive://connect/192.168.1.20.3/8080/123456?v=1",
            "retrolive://connect/192.168.1.-1/8080/123456?v=1",
            "retrolive://connect/192.168.1.20/8080x/123456?v=1"
        ]
        for value in rejected {
            XCTAssertNil(QRPayloadParser.parse(value), "Expected rejection of \(value)")
        }

        let oversized = "retrolive://connect/192.168.1.20/8080/123456?v=1&n="
            + String(repeating: "a", count: QRPayloadParser.maximumUTF8Length)
        XCTAssertNil(QRPayloadParser.parse(oversized))
        XCTAssertNil(QRPayloadParser.parse(""))
    }

    func testHealthDecodesOnlyValidRetroLiveCameraResponse() async throws {
        let session = makeSession()
        let log = QRRequestLog()
        let client = CameraAPIClient(
            baseURL: URL(string: "http://192.168.100.254:8080/api/v1")!,
            session: session
        )
        let health = try await withHandler({ request in
            log.append(request)
            return Self.response(request, status: 200, json: Self.healthJSON())
        }, {
            try await client.health()
        })
        XCTAssertTrue(health.isRetroLiveCamera)
        XCTAssertEqual(log.entries().first?.path, "/api/v1/health")
        XCTAssertNil(log.entries().first?.authorization)

        for json in [
            Self.healthJSON(status: "degraded"),
            Self.healthJSON(serverTime: "not-a-date"),
            Self.healthJSON(freeDiskBytes: -1),
            ["status": "ok"]
        ] as [[String: Any]] {
            do {
                _ = try await withHandler({ request in
                    Self.response(request, status: 200, json: json)
                }, {
                    try await client.health()
                })
                XCTFail("Expected health validation failure for \(json)")
            } catch let error as CameraAPIError {
                XCTAssertEqual(error, .invalidPayload("health"))
            }
        }

        do {
            _ = try await withHandler({ request in
                Self.response(request, status: 503, json: ["error": "unavailable"])
            }, {
                try await client.health()
            })
            XCTFail("Expected non-200 health failure")
        } catch let error as CameraAPIError {
            XCTAssertEqual(error, .invalidPayload("health"))
        }
    }

    func testScannedEndpointFollowsTypedPairingAssetListAndImportPath() async throws {
        let photo = Data("retrolive-test-photo".utf8)
        let token = self.token
        let deviceId = self.deviceId
        let assetId = self.assetId
        let manifestData = try JSONSerialization.data(withJSONObject: [
            "schemaVersion": 1,
            "assetId": assetId,
            "createdAt": "2026-08-08T12:00:00.000Z",
            "orientation": 1,
            "aspectRatio": "4:3",
            "deviceModelIdentifier": "TestDevice1,1",
            "photo": [
                "width": 4,
                "height": 3,
                "byteLength": photo.count,
                "sha256": sha256(photo)
            ]
        ])
        let log = QRRequestLog()
        let environment = try makeEnvironment(log: log) { request in
            let path = request.url!.path
            if path == "/api/v1/health" {
                return Self.response(request, status: 200, json: Self.healthJSON())
            }
            if path == "/api/v1/session" {
                return Self.response(request, status: 200, json: [
                    "token": token,
                    "expiresInSeconds": 900
                ])
            }
            if path == "/api/v1/device" {
                return Self.response(request, status: 200, json: Self.deviceJSON(deviceId: deviceId))
            }
            if path == "/api/v1/assets" {
                return Self.response(request, status: 200, json: [
                    "items": [[
                        "assetId": assetId,
                        "createdAt": "2026-08-08T12:00:00.000Z",
                        "manifestURL": "/api/v1/assets/\(assetId)/manifest"
                    ]],
                    "nextCursor": NSNull()
                ])
            }
            if path.hasSuffix("/manifest") {
                return Self.response(request, status: 200, data: manifestData)
            }
            if path.hasSuffix("/photo") {
                return Self.response(
                    request,
                    status: 200,
                    data: photo,
                    headers: ["Content-Length": "\(photo.count)"]
                )
            }
            if path.hasSuffix("/caption") {
                return Self.response(request, status: 200, json: ["caption": NSNull()])
            }
            throw URLError(.badURL)
        }
        let model = environment.model

        let payload = try XCTUnwrap(QRPayloadParser.parse(payloadString))
        let failure = await model.acceptScannedEndpoint(payload)
        XCTAssertNil(failure)

        let paired = await waitUntil {
            model.deviceInfo != nil && !model.isPairing && model.assets.count == 1
        }
        XCTAssertTrue(paired, "Scanned pairing did not load device and asset list: \(String(describing: model.pairingErrorMessage))")
        XCTAssertEqual(model.selectedCamera?.name, L10n.text("pairing.scan.unknown_camera"))
        XCTAssertEqual(model.selectedCamera?.hostDescription, "192.168.100.254")
        XCTAssertEqual(model.selectedCamera?.port, 8080)
        XCTAssertEqual(model.cameras.filter { $0.hostDescription == "192.168.100.254" && $0.port == 8080 }.count, 1)
        XCTAssertEqual(model.deviceInfo?.deviceId, deviceId)
        XCTAssertEqual(model.assets.map(\.assetId), [assetId])

        let pairingEntries = log.entries()
        XCTAssertGreaterThanOrEqual(pairingEntries.count, 4)
        XCTAssertEqual(Array(pairingEntries.prefix(4).map(\.path)), [
            "/api/v1/health",
            "/api/v1/session",
            "/api/v1/device",
            "/api/v1/assets"
        ])
        XCTAssertEqual(pairingEntries[0].method, "GET")
        XCTAssertNil(pairingEntries[0].authorization)
        XCTAssertEqual(pairingEntries[1].method, "POST")
        XCTAssertNil(pairingEntries[1].authorization)
        if let body = pairingEntries[1].body,
           let request = try? JSONSerialization.jsonObject(with: body) as? [String: Any] {
            XCTAssertEqual(request["pairingCode"] as? String, "123456")
        }
        XCTAssertEqual(pairingEntries[2].authorization, "Bearer \(token)")

        let record = try XCTUnwrap(environment.store.storage["device|" + deviceId])
        XCTAssertEqual(record.serviceName, "device|" + deviceId)
        XCTAssertEqual(record.deviceId, deviceId)
        XCTAssertEqual(record.deviceName, "Camera")
        XCTAssertEqual(record.host, "192.168.100.254")
        XCTAssertEqual(record.port, 8080)
        XCTAssertEqual(model.rememberedDeviceName(for: model.selectedCamera!), "Camera")

        // Scanned cameras use the same verification/download/queue/import path.
        XCTAssertTrue(model.canSelect(assetId))
        model.toggleSelection(assetId)
        XCTAssertEqual(model.selectedCount, 1)
        model.startSelectedImports()

        let imported = await waitUntil {
            model.queueItems.contains { $0.summary.assetId == self.assetId && $0.status == .imported }
        }
        XCTAssertTrue(imported, "Scanned import failed: \(model.queueItems.map(\.errorMessage))")
        XCTAssertEqual(model.assetStates[assetId], .imported)
        let photoImportCount = await environment.photoImporter.photoImportCount()
        XCTAssertEqual(photoImportCount, 1)
        let importedFileExists = await environment.photoImporter.firstImportedFileExists()
        XCTAssertTrue(importedFileExists)

        // A later visit reconnects from the remembered endpoint without discovery or a new session.
        let reconnectLog = QRRequestLog()
        let reconnected = try makeEnvironment(
            store: environment.store,
            log: reconnectLog,
            handler: { request in
                let path = request.url!.path
                if path == "/api/v1/health" {
                    var health = Self.healthJSON()
                    health["deviceId"] = deviceId
                    return Self.response(request, status: 200, json: health)
                }
                if path == "/api/v1/device" {
                    return Self.response(request, status: 200, json: Self.deviceJSON(deviceId: deviceId))
                }
                if path == "/api/v1/assets" {
                    return Self.response(request, status: 200, json: [
                        "items": [[
                            "assetId": assetId,
                            "createdAt": "2026-08-08T12:00:00.000Z",
                            "manifestURL": "/api/v1/assets/\(assetId)/manifest"
                        ]],
                        "nextCursor": NSNull()
                    ])
                }
                XCTFail("Unexpected reconnect request \(request.url!.absoluteString)")
                throw URLError(.badURL)
            }
        )
        let rememberedCamera = try XCTUnwrap(reconnected.model.cameras.first {
            $0.hostDescription == "192.168.100.254" && $0.port == 8080
        })
        XCTAssertEqual(rememberedCamera.name, "Camera")
        reconnected.model.select(rememberedCamera)
        let restored = await waitUntil {
            reconnected.model.deviceInfo != nil &&
                reconnected.model.connectionState == .connected &&
                reconnected.model.assets.count == 1
        }
        XCTAssertTrue(restored, "Remembered endpoint did not reconnect")
        let requests = reconnectLog.entries()
        XCTAssertEqual(requests.map(\.path), ["/api/v1/health", "/api/v1/device", "/api/v1/assets"])
        XCTAssertNil(requests.first?.authorization)
        XCTAssertTrue(requests.dropFirst().allSatisfy { $0.authorization == "Bearer \(token)" })
    }

    func testScannedEndpointUnreachableAndNonRetroLiveErrors() async throws {
        let payload = try XCTUnwrap(QRPayloadParser.parse(payloadString))

        let unreachableLog = QRRequestLog()
        let unreachableEnvironment = try makeEnvironment(log: unreachableLog) { _ in
            throw URLError(.cannotConnectToHost)
        }
        let unreachableFailure = await unreachableEnvironment.model.acceptScannedEndpoint(payload)
        XCTAssertEqual(unreachableFailure, .unreachable)
        XCTAssertNil(unreachableEnvironment.model.selectedCamera)
        XCTAssertEqual(unreachableLog.entries().map(\.path), ["/api/v1/health"])
        XCTAssertEqual(
            unreachableFailure?.errorDescription,
            ScannedPairingFailure.unreachable.errorDescription
        )

        let notCameraLog = QRRequestLog()
        let notCameraEnvironment = try makeEnvironment(log: notCameraLog) { request in
            return Self.response(request, status: 200, json: ["status": "not-retrolive"])
        }
        let notCameraFailure = await notCameraEnvironment.model.acceptScannedEndpoint(payload)
        XCTAssertEqual(notCameraFailure, .notRetroLiveCamera)
        XCTAssertNil(notCameraEnvironment.model.selectedCamera)
        XCTAssertEqual(notCameraLog.entries().map(\.path), ["/api/v1/health"])
    }

    func testScannedSessionUnauthorizedReportsExistingMessage() async throws {
        let log = QRRequestLog()
        let environment = try makeEnvironment(log: log) { request in
            let path = request.url!.path
            if path == "/api/v1/health" {
                return Self.response(request, status: 200, json: Self.healthJSON())
            }
            return Self.response(request, status: 401, json: ["error": "Unauthorized"])
        }
        let payload = try XCTUnwrap(QRPayloadParser.parse(payloadString))
        let failure = await environment.model.acceptScannedEndpoint(payload)
        XCTAssertNil(failure)

        let failed = await waitUntil { environment.model.pairingErrorMessage != nil }
        XCTAssertTrue(failed)
        XCTAssertEqual(
            environment.model.pairingErrorMessage,
            CameraAPIError.unauthorized.localizedDescription
        )
        XCTAssertEqual(environment.model.selectedCamera?.port, 8080)
        XCTAssertEqual(environment.model.pairingCode, "123456")
        XCTAssertFalse(environment.model.isPairingRetryDisabled)
        XCTAssertEqual(environment.model.pairingFailureCount, 1)
        XCTAssertTrue(environment.model.cameras.isEmpty)
        XCTAssertEqual(log.entries().map(\.path), ["/api/v1/health", "/api/v1/session"])
    }

    func testScannedSessionLockoutDisablesRetryForThirtySeconds() async throws {
        let log = QRRequestLog()
        let environment = try makeEnvironment(log: log) { request in
            let path = request.url!.path
            if path == "/api/v1/health" {
                return Self.response(request, status: 200, json: Self.healthJSON())
            }
            return Self.response(request, status: 429, json: ["error": "Too many attempts"])
        }
        let payload = try XCTUnwrap(QRPayloadParser.parse(payloadString))
        let failure = await environment.model.acceptScannedEndpoint(payload)
        XCTAssertNil(failure)

        let locked = await waitUntil { environment.model.pairingErrorMessage != nil }
        XCTAssertTrue(locked)
        XCTAssertEqual(
            environment.model.pairingErrorMessage,
            CameraAPIError.lockedOut.localizedDescription
        )
        XCTAssertTrue(environment.model.isPairingRetryDisabled)
        let retryAt = try XCTUnwrap(environment.model.pairingRetryAvailableAt)
        XCTAssertGreaterThan(retryAt.timeIntervalSinceNow, 25)
        XCTAssertLessThanOrEqual(retryAt.timeIntervalSinceNow, 30)

        let sessionCount = log.entries().filter { $0.path == "/api/v1/session" }.count
        environment.model.retryPairing()
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(
            log.entries().filter { $0.path == "/api/v1/session" }.count,
            sessionCount
        )
    }

    func testRememberedRecordWithoutEndpointDecodesAndKeepsEndpointWhenPresent() throws {
        let legacyJSON = """
        {
          "serviceName": "RetroLive-1A2B",
          "deviceId": "AAAAAAAA-AAAA-4AAA-8AAA-AAAAAAAAAAAA",
          "deviceName": "Camera",
          "lastConnectedAt": 700000000
        }
        """
        let legacy = try JSONDecoder().decode(RememberedDeviceRecord.self, from: Data(legacyJSON.utf8))
        XCTAssertNil(legacy.host)
        XCTAssertNil(legacy.port)
        XCTAssertNil(legacy.session)

        let record = RememberedDeviceRecord(
            serviceName: "RetroLive-1A2B",
            deviceId: deviceId,
            deviceName: "Camera",
            session: PairingSession(token: token, expiresAt: Date().addingTimeInterval(900)),
            lastConnectedAt: Date(),
            host: "192.168.1.20",
            port: 8080
        )
        let roundTrip = try JSONDecoder().decode(
            RememberedDeviceRecord.self,
            from: JSONEncoder().encode(record)
        )
        XCTAssertEqual(roundTrip, record)
    }

    func testBonjourResolutionReplacesScannedAddressAndFallsBackWhenOffline() throws {
        var socket = sockaddr_in()
        socket.sin_family = sa_family_t(AF_INET)
        socket.sin_addr.s_addr = inet_addr("192.168.1.12")
        let address = withUnsafeBytes(of: socket) { Data($0) }
        let ip = try XCTUnwrap(DiscoveredCamera.ipv4Address(from: address))
        XCTAssertEqual(ip, "192.168.1.12")
        XCTAssertNil(DiscoveredCamera.ipv4Address(from: Data()))
        socket.sin_family = sa_family_t(AF_INET6)
        XCTAssertNil(DiscoveredCamera.ipv4Address(from: withUnsafeBytes(of: socket) { Data($0) }))

        let saved = makeStoredRecord(deviceId: deviceId)
        let live = DiscoveredCamera(
            id: "service", name: "RetroLive-AAAA", host: "Phone.local.", port: 8080,
            resolvedIPv4: ["192.168.1.2", ip]
        )
        let offline = DiscoveredCamera.nearby(discovered: [], remembered: [saved])
        XCTAssertEqual(offline.map(\.host), [ip])
        let rows = DiscoveredCamera.nearby(discovered: [live], remembered: [saved])
        XCTAssertEqual(rows.map(\.hostDescription), ["Phone.local"])
        XCTAssertEqual(rows.first?.rememberedDeviceId, deviceId)
        XCTAssertTrue(live.matches(host: "phone.LOCAL", port: 8080))
        XCTAssertFalse(live.matches(host: ip, port: 8081))
        XCTAssertEqual(DiscoveredCamera.nearby(discovered: [live], remembered: []), [live])
    }

    func testSameHostAndNameWithDifferentPortsHaveDistinctLabels() {
        let cameras = [8080, 8181].map { port in
            DiscoveredCamera(id: String(port), name: "Camera", host: "phone.local.", port: port)
        }
        let rows = DiscoveredCamera.nearby(discovered: cameras, remembered: [])
        XCTAssertEqual(rows.map(\.endpointDescription), ["phone.local:8080", "phone.local:8181"])
    }

    func testOneSenderAndTwoSameNamedSavedRoutesKeepBothChoices() {
        let sender = DiscoveredCamera(
            id: "sender", name: "4S", host: "sender.local.", port: 8080, bonjourName: "RetroLive-AAAA"
        )
        let ip = DiscoveredCamera(id: "ip", name: "Phone", host: "192.168.1.12", port: 8080)
        let dns = DiscoveredCamera(id: "dns", name: "Phone", host: "phone.local", port: 8080)
        let sections = CameraListEntry.sections([sender, ip, dns]) { _ in true }
        XCTAssertTrue(sections.nearby.isEmpty)
        XCTAssertEqual(sections.saved.map(\.camera), [sender, ip])
        XCTAssertEqual(sections.saved.last?.alternatives, [dns])

        let other = DiscoveredCamera(
            id: "other", name: "4S", host: "other.local.", port: 8080, bonjourName: "RetroLive-BBBB"
        )
        let live = CameraListEntry.sections([sender, other]) { _ in true }
        XCTAssertEqual(live.saved.map(\.camera), [sender, other])
    }

    func testSameDisplayNameAndReusedAddressesDoNotMergeIdentities() throws {
        let first = makeStoredRecord(deviceId: deviceId)
        let second = RememberedDeviceRecord(
            serviceName: "device|second", deviceId: UUID().uuidString, deviceName: first.deviceName,
            lastConnectedAt: Date(), host: first.host, port: first.port
        )
        let live = DiscoveredCamera(id: "other", name: "Other", host: "other.local.", port: 8080)
        let rows = DiscoveredCamera.nearby(discovered: [live], remembered: [first, second])
        XCTAssertEqual(rows.count, 2)
        XCTAssertTrue(rows.allSatisfy { $0.rememberedDeviceId == nil })
        let separate = DiscoveredCamera(id: "new", name: first.deviceName, host: "new.local.", port: 8080)
        let another = RememberedDeviceRecord(
            serviceName: "different", deviceId: second.deviceId, deviceName: first.deviceName,
            lastConnectedAt: Date(), host: "other.local", port: 8080
        )
        let distinct = DiscoveredCamera.nearby(discovered: [], remembered: [first, another])
        XCTAssertEqual(Set(distinct.compactMap(\.rememberedDeviceId)), [first.deviceId, second.deviceId])
        XCTAssertEqual(DiscoveredCamera.nearby(discovered: [separate], remembered: [another]).count, 2)
    }

    func testLegacyDuplicateAccountsAppearAndForgetTogetherByDeviceId() throws {
        let store = InMemoryRememberedDeviceStore()
        let saved = makeStoredRecord(deviceId: deviceId)
        let expired = RememberedDeviceRecord(
            serviceName: "scanned|old", deviceId: deviceId, deviceName: "Previous",
            lastConnectedAt: saved.lastConnectedAt.addingTimeInterval(1), host: "old.local", port: 8080
        )
        try store.save(saved)
        try store.save(expired)
        let model = try makeEnvironment(store: store, log: QRRequestLog()) { _ in
            throw URLError(.badURL)
        }.model
        XCTAssertEqual(model.rememberedDevices, [saved])
        XCTAssertEqual(model.cameras.count, 1)
        XCTAssertTrue(model.forgetRememberedDevice(deviceId))
        XCTAssertTrue(store.storage.isEmpty)
        XCTAssertTrue(model.cameras.isEmpty)
    }

    func testQRAndTypedPairingShareOneCredentialAcrossAddressChanges() async throws {
        let payload = try XCTUnwrap(QRPayloadParser.parse(payloadString))
        let deviceId = self.deviceId
        let token = self.token
        let secret = String(repeating: "D", count: 64)
        let log = QRRequestLog()
        let environment = try makeEnvironment(log: log) { request in
            switch request.url!.lastPathComponent {
            case "health":
                var health = Self.healthJSON()
                health["deviceId"] = deviceId
                health["challenge"] = String(repeating: "A", count: 64)
                return Self.response(request, status: 200, json: health)
            case "session":
                let data = try XCTUnwrap(log.entries().last?.body)
                let body = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
                let clientId = try XCTUnwrap(body["clientId"] as? String)
                var result: [String: Any] = ["token": token, "expiresInSeconds": 900]
                if body["pairingCode"] != nil {
                    XCTAssertEqual(body["rememberDevice"] as? Bool, true)
                    result["clientId"] = clientId
                    result["deviceToken"] = secret
                } else {
                    XCTAssertNil(body["deviceToken"])
                    XCTAssertEqual((body["proof"] as? String)?.count, 64)
                }
                return Self.response(request, status: 200, json: result)
            case "device":
                return Self.response(request, status: 200, json: Self.deviceJSON(deviceId: deviceId))
            case "assets":
                return Self.response(request, status: 200, json: ["items": [], "nextCursor": NSNull()])
            default:
                throw URLError(.badURL)
            }
        }
        let model = environment.model
        let failure = await model.acceptScannedEndpoint(payload)
        XCTAssertNil(failure)
        let paired = await waitUntil { model.connectionState == .connected }
        XCTAssertTrue(paired)
        let initial = try XCTUnwrap(environment.store.storage.values.first)
        XCTAssertNil(initial.session)
        XCTAssertEqual(initial.deviceToken, secret)
        model.disconnectForBackground()

        let moved = DiscoveredCamera(
            id: "bonjour", name: "RetroLive-AAAA", host: "192.168.1.12", port: 8080, bonjourName: "RetroLive-AAAA"
        )
        model.select(moved)
        let restored = await waitUntil { model.connectionState == .connected }
        XCTAssertTrue(restored)
        XCTAssertEqual(environment.store.storage.count, 1)
        XCTAssertEqual(environment.store.storage.values.first?.host, moved.host)
        XCTAssertEqual(model.cameras.map(\.host), [moved.host])
        XCTAssertEqual(log.entries().filter { $0.path.hasSuffix("/session") }.count, 2)

        model.disconnectForBackground()
        let next = try XCTUnwrap(QRPayloadParser.parse("retrolive://connect/192.168.1.12/8080/482913?v=1"))
        let rescan = await model.acceptScannedEndpoint(next)
        XCTAssertNil(rescan)
        let pairedAgain = await waitUntil { model.connectionState == .connected }
        XCTAssertTrue(pairedAgain)
        let requests = try log.entries().filter { $0.path.hasSuffix("/session") }.map {
            try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap($0.body)) as? [String: Any])
        }
        XCTAssertEqual(model.cameras.map(\.host), [moved.host])
        let relocated = DiscoveredCamera(
            id: "new-address", name: moved.name, host: "phone.local.", port: 8181, bonjourName: moved.name
        )
        let nearby = DiscoveredCamera.nearby(discovered: [relocated], remembered: model.rememberedDevices)
        XCTAssertEqual(nearby.map(\.host), [relocated.host])
        XCTAssertEqual(nearby.first?.rememberedDeviceId, deviceId)
        XCTAssertEqual(requests.count, 3)
        XCTAssertEqual(requests.last?["pairingCode"] as? String, "482913")
        XCTAssertTrue(requests.allSatisfy { $0["clientId"] as? String == initial.clientId })
        XCTAssertEqual(environment.store.storage.count, 1)
    }

    func testManualCodeWithoutRememberingDoesNotSaveACredential() async throws {
        let log = QRRequestLog()
        let token = self.token
        let deviceId = self.deviceId
        let environment = try makeEnvironment(log: log) { request in
            switch request.url!.lastPathComponent {
            case "session":
                return Self.response(request, status: 200, json: ["token": token, "expiresInSeconds": 900])
            case "device":
                return Self.response(request, status: 200, json: Self.deviceJSON(deviceId: deviceId))
            case "assets":
                return Self.response(request, status: 200, json: ["items": [], "nextCursor": NSNull()])
            default:
                throw URLError(.badURL)
            }
        }
        let model = environment.model
        model.select(DiscoveredCamera(id: "nearby", name: "Camera", host: "192.168.1.12", port: 8080))
        model.rememberDevice = false
        model.updatePairingCode("482913")
        let paired = await waitUntil { model.connectionState == .connected }
        XCTAssertTrue(paired)
        let request = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(log.entries().first?.body)) as? [String: Any])
        XCTAssertEqual(request["pairingCode"] as? String, "482913")
        XCTAssertEqual(request["rememberDevice"] as? Bool, false)
        XCTAssertTrue(environment.store.storage.isEmpty)
    }

    func testRememberingReplacementAtScannedAddressPreservesOriginalAndAllowsTemporaryPairing() async throws {
        let store = InMemoryRememberedDeviceStore()
        let original = makeStoredRecord(deviceId: deviceId)
        try store.save(original)
        let replacement = UUID().uuidString
        let token = self.token
        let environment = try makeEnvironment(store: store, log: QRRequestLog()) { request in
            switch request.url!.lastPathComponent {
            case "health":
                var health = Self.healthJSON()
                health["deviceId"] = replacement
                return Self.response(request, status: 200, json: health)
            case "session":
                return Self.response(request, status: 200, json: ["token": token, "expiresInSeconds": 900])
            case "device":
                return Self.response(request, status: 200, json: Self.deviceJSON(deviceId: replacement))
            case "assets":
                return Self.response(request, status: 200, json: ["items": [], "nextCursor": NSNull()])
            default:
                throw URLError(.badURL)
            }
        }
        let model = environment.model
        let payload = try XCTUnwrap(QRPayloadParser.parse("retrolive://connect/192.168.1.12/8080/482913?v=1"))
        let failure = await model.acceptScannedEndpoint(payload)
        XCTAssertNil(failure)
        let connected = await waitUntil { model.connectionState == .connected }
        XCTAssertTrue(connected)
        XCTAssertEqual(store.storage[original.serviceName], original)
        XCTAssertEqual(model.rememberedDevices.count, 2)
        XCTAssertEqual(model.cameras.count, 1)
        XCTAssertNil(model.cameras.first?.rememberedDeviceId)

        model.disconnectForBackground()
        model.rememberDevice = false
        let retry = await model.acceptScannedEndpoint(payload)
        XCTAssertNil(retry)
        let temporary = await waitUntil { model.connectionState == .connected }
        XCTAssertTrue(temporary)
        XCTAssertEqual(model.rememberedDevices, [original])
        XCTAssertTrue(model.forgetRememberedDevice(original.deviceId))
        XCTAssertTrue(model.cameras.isEmpty)
    }

    func testTemporarySessionRequiresMatchingHealthIdentityBeforeAuthorization() async throws {
        let store = InMemoryRememberedDeviceStore()
        let saved = RememberedDeviceRecord(
            serviceName: "legacy", deviceId: deviceId, deviceName: "Camera",
            session: PairingSession(token: token, expiresAt: Date().addingTimeInterval(900)),
            lastConnectedAt: Date(), host: "192.168.1.12", port: 8080
        )
        try store.save(saved)
        for reportedId in [nil, UUID().uuidString] {
            let log = QRRequestLog()
            let environment = try makeEnvironment(store: store, log: log) { request in
                guard request.url?.lastPathComponent == "health" else {
                    XCTFail("An unidentified or unfamiliar endpoint must not receive a saved session")
                    throw URLError(.badURL)
                }
                var health = Self.healthJSON()
                health["deviceId"] = reportedId
                return Self.response(request, status: 200, json: health)
            }
            let model = environment.model
            model.select(try XCTUnwrap(model.cameras.first))
            let needsCode = await waitUntil { model.connectionState == .pairing }
            XCTAssertTrue(needsCode)
            XCTAssertEqual(log.entries().map(\.path), ["/api/v1/health"])
            XCTAssertTrue(log.entries().allSatisfy { $0.authorization == nil })
            XCTAssertEqual(store.storage[saved.serviceName], saved)
        }
    }

    func testSwappedAddressesRestoreTheCameraIdentifiedByHealth() async throws {
        let store = InMemoryRememberedDeviceStore()
        let first = makeStoredRecord(deviceId: deviceId)
        let second = RememberedDeviceRecord(
            serviceName: "second", deviceId: UUID().uuidString, deviceName: first.deviceName,
            clientId: UUID().uuidString, deviceToken: String(repeating: "b", count: 64),
            session: nil, lastConnectedAt: Date(), host: "192.168.1.13", port: first.port
        )
        try store.save(first)
        try store.save(second)
        let log = QRRequestLog()
        let token = self.token
        let environment = try makeEnvironment(store: store, log: log) { request in
            switch request.url?.lastPathComponent {
            case "health":
                var health = Self.healthJSON()
                health["deviceId"] = second.deviceId
                health["challenge"] = String(repeating: "A", count: 64)
                return Self.response(request, status: 200, json: health)
            case "session":
                let data = try XCTUnwrap(log.entries().last?.body)
                let body = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
                XCTAssertEqual(body["clientId"] as? String, second.clientId)
                XCTAssertNil(body["pairingCode"])
                return Self.response(request, status: 200, json: ["token": token, "expiresInSeconds": 900])
            case "device":
                return Self.response(request, status: 200, json: Self.deviceJSON(deviceId: second.deviceId))
            case "assets":
                return Self.response(request, status: 200, json: ["items": [], "nextCursor": NSNull()])
            default:
                throw URLError(.badURL)
            }
        }
        let model = environment.model
        let route = try XCTUnwrap(model.cameras.first { $0.rememberedDeviceId == first.deviceId })
        model.select(route)
        let connected = await waitUntil { model.connectionState == .connected }
        XCTAssertTrue(connected)
        XCTAssertEqual(model.deviceInfo?.deviceId, second.deviceId)
        XCTAssertEqual(store.storage[first.serviceName], first)
        XCTAssertEqual(store.storage[second.serviceName]?.host, first.host)
        XCTAssertEqual(store.storage.count, 2)
    }

    func testRetryAfterOfflineAndReusedAddressKeepsOriginalCredential() async throws {
        let store = InMemoryRememberedDeviceStore()
        let log = QRRequestLog()
        let saved = makeStoredRecord(deviceId: deviceId)
        try store.save(saved)
        let environment = try makeEnvironment(store: store, log: log) { request in
            if log.entries().count == 1 { throw URLError(.notConnectedToInternet) }
            var health = Self.healthJSON()
            health["deviceId"] = UUID().uuidString
            health["challenge"] = String(repeating: "A", count: 64)
            return Self.response(request, status: 200, json: health)
        }
        let model = environment.model
        model.select(try XCTUnwrap(model.cameras.first))
        let failed = await waitUntil { model.connectionState == .reconnectFailed }
        XCTAssertTrue(failed)
        XCTAssertEqual(store.storage[saved.serviceName], saved)
        model.retryRestoreSelectedDevice()
        let needsCode = await waitUntil { model.connectionState == .pairing }
        XCTAssertTrue(needsCode)
        XCTAssertEqual(log.entries().map(\.path), ["/api/v1/health", "/api/v1/health"])
        XCTAssertEqual(store.storage[saved.serviceName], saved)
    }

    func testUnavailableKeychainOffersRetryWithoutRequiringNewCode() async throws {
        let log = QRRequestLog()
        let store = InMemoryRememberedDeviceStore()
        let saved = makeStoredRecord(deviceId: deviceId)
        try store.save(saved)
        let model = try reconnectEnvironment(store: store, log: log).model
        store.recordsUnavailable = true
        model.select(try XCTUnwrap(model.cameras.first))
        XCTAssertEqual(model.connectionState, .reconnectFailed)
        XCTAssertTrue(log.entries().isEmpty)
        XCTAssertEqual(store.storage[saved.serviceName], saved)
        store.recordsUnavailable = false
        model.retryRestoreSelectedDevice()
        let connected = await waitUntil { model.connectionState == .connected }
        XCTAssertTrue(connected)
    }

    func testMissingIdentityRequiresPairingWithoutRetryOrCredentials() async throws {
        let log = QRRequestLog()
        let store = InMemoryRememberedDeviceStore()
        let saved = makeStoredRecord(deviceId: deviceId)
        try store.save(saved)
        let model = try makeEnvironment(store: store, log: log) { request in
            XCTAssertEqual(request.url?.lastPathComponent, "health")
            return Self.response(request, status: 200, json: Self.healthJSON())
        }.model
        model.select(try XCTUnwrap(model.cameras.first))
        let pairing = await waitUntil { model.connectionState == .pairing }
        XCTAssertTrue(pairing)
        XCTAssertEqual(log.entries().map(\.path), ["/api/v1/health"])
        XCTAssertTrue(log.entries().allSatisfy { $0.authorization == nil })
        XCTAssertEqual(store.storage[saved.serviceName], saved)
    }

    func testSingleTapRecoversWhenSavedRecordIsTemporarilyUnavailable() async throws {
        for missedRead in [1, 2] {
            let log = QRRequestLog()
            let store = InMemoryRememberedDeviceStore()
            let saved = makeStoredRecord(deviceId: deviceId)
            try store.save(saved)
            store.unavailableRecordReads = [missedRead]
            let model = try reconnectEnvironment(store: store, log: log).model
            model.select(try XCTUnwrap(model.cameras.first))
            let completed = await waitUntil { model.connectionState != .restoring }
            XCTAssertTrue(completed)
            XCTAssertEqual(model.connectionState, .connected)
            XCTAssertEqual(log.entries().filter { $0.path.hasSuffix("/session") }.count, 1)
            XCTAssertEqual(store.storage[saved.serviceName]?.deviceToken, saved.deviceToken)
        }
    }

    func testSelectionRefreshesCredentialsMissingFromDiscoverySnapshot() async throws {
        let store = InMemoryRememberedDeviceStore()
        let log = QRRequestLog()
        let model = try reconnectEnvironment(store: store, log: log).model
        try store.save(makeStoredRecord(deviceId: deviceId))
        model.select(DiscoveredCamera(id: "live", name: "Camera", host: "192.168.1.12", port: 8080))
        let completed = await waitUntil { model.connectionState != .restoring }
        XCTAssertTrue(completed)
        XCTAssertEqual(model.connectionState, .connected)
        XCTAssertEqual(log.entries().first?.path, "/api/v1/health")
    }

    private func reconnectEnvironment(
        store: InMemoryRememberedDeviceStore, log: QRRequestLog
    ) throws -> Environment {
        let deviceId = self.deviceId
        let token = self.token
        return try makeEnvironment(store: store, log: log) { request in
            switch request.url?.lastPathComponent {
            case "health":
                var health = Self.healthJSON()
                health["deviceId"] = deviceId
                health["challenge"] = String(repeating: "B", count: 64)
                return Self.response(request, status: 200, json: health)
            case "session":
                let data = try XCTUnwrap(log.entries().last?.body)
                let body = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
                XCTAssertNil(body["pairingCode"])
                XCTAssertNotNil(body["proof"])
                return Self.response(request, status: 200, json: ["token": token, "expiresInSeconds": 900])
            case "device":
                return Self.response(request, status: 200, json: Self.deviceJSON(deviceId: deviceId))
            case "assets":
                return Self.response(request, status: 200, json: ["items": [], "nextCursor": NSNull()])
            default:
                throw URLError(.badURL)
            }
        }
    }

    func testStaleChallengeIsRefreshedOnceWhenReconnecting() async throws {
        let store = InMemoryRememberedDeviceStore()
        let log = QRRequestLog()
        let deviceId = self.deviceId
        let token = self.token
        let saved = makeStoredRecord(deviceId: deviceId)
        try store.save(saved)
        let firstChallenge = String(repeating: "A", count: 64)
        let refreshedChallenge = String(repeating: "B", count: 64)
        let environment = try makeEnvironment(store: store, log: log) { request in
            let entries = log.entries()
            switch request.url!.lastPathComponent {
            case "health":
                var healthRequests = 0
                for entry in entries where entry.path.hasSuffix("/health") { healthRequests += 1 }
                var health = Self.healthJSON()
                health["deviceId"] = deviceId
                health["challenge"] = healthRequests == 1 ? firstChallenge : refreshedChallenge
                return Self.response(request, status: 200, json: health)
            case "session":
                var sessionRequests = 0
                for entry in entries where entry.path.hasSuffix("/session") { sessionRequests += 1 }
                if sessionRequests == 1 {
                    return Self.response(request, status: 409, json: ["error": "Refresh the reconnect challenge."])
                }
                return Self.response(request, status: 200, json: ["token": token, "expiresInSeconds": 900])
            case "device":
                return Self.response(request, status: 200, json: Self.deviceJSON(deviceId: deviceId))
            case "assets":
                return Self.response(request, status: 200, json: ["items": [], "nextCursor": NSNull()])
            default:
                throw URLError(.badURL)
            }
        }
        let model = environment.model
        model.select(try XCTUnwrap(model.cameras.first))
        let connected = await waitUntil { model.connectionState == .connected }
        XCTAssertTrue(connected)
        XCTAssertEqual(
            log.entries().map(\.path),
            ["/api/v1/health", "/api/v1/session", "/api/v1/health", "/api/v1/session", "/api/v1/device", "/api/v1/assets"]
        )
        let sessionBodies = try log.entries()
            .filter { $0.path.hasSuffix("/session") }
            .map { try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap($0.body)) as? [String: Any]) }
        XCTAssertEqual(sessionBodies.count, 2)
        XCTAssertEqual(sessionBodies.first?["challenge"] as? String, firstChallenge)
        XCTAssertEqual(sessionBodies.last?["challenge"] as? String, refreshedChallenge)
        XCTAssertTrue(sessionBodies.allSatisfy { $0["clientId"] as? String == saved.clientId })
    }

    // MARK: - Helpers

    private func makeStoredRecord(deviceId: String) -> RememberedDeviceRecord {
        RememberedDeviceRecord(
            serviceName: "Camera",
            deviceId: deviceId,
            deviceName: "Camera",
            clientId: UUID().uuidString,
            deviceToken: String(repeating: "x", count: 64),
            session: nil,
            lastConnectedAt: Date(),
            host: "192.168.1.12",
            port: 8080
        )
    }

    private func makeEnvironment(
        store: InMemoryRememberedDeviceStore = InMemoryRememberedDeviceStore(),
        log: QRRequestLog,
        handler: @escaping (URLRequest) throws -> (HTTPURLResponse, Data)
    ) throws -> Environment {
        MockURLProtocol.handler = { request in
            log.append(request)
            return try handler(request)
        }
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("RetroLiveQRTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: root)
        }
        let session = makeSession()
        let photoImporter = RecordingPhotoImporter()
        let model = ImporterViewModel(
            downloadStore: DownloadStore(
                rootURL: root.appendingPathComponent("downloads", isDirectory: true),
                session: session
            ),
            assembler: LivePhotoAssembler(rootURL: root.appendingPathComponent("assembly", isDirectory: true)),
            photoImporter: photoImporter,
            history: ImportHistoryStore(fileURL: root.appendingPathComponent("history.json")),
            queueStore: ImportQueueStore(fileURL: root.appendingPathComponent("queue.json")),
            rememberedDeviceStore: store,
            urlSession: session
        )
        return Environment(model: model, store: store, photoImporter: photoImporter, log: log, root: root)
    }

    private func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    private func withHandler<T>(
        _ handler: @escaping (URLRequest) throws -> (HTTPURLResponse, Data),
        _ operation: () async throws -> T
    ) async throws -> T {
        MockURLProtocol.handler = handler
        return try await operation()
    }

    private func waitUntil(
        timeout: TimeInterval = 5,
        _ condition: @escaping @MainActor () -> Bool
    ) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }

    private func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func healthJSON(
        status: String = "ok",
        serverTime: String = "2026-12-24T10:00:00.000Z",
        freeDiskBytes: Int = 64 * 1_024 * 1_024
    ) -> [String: Any] {
        [
            "status": status,
            "serverTime": serverTime,
            "freeDiskBytes": freeDiskBytes
        ]
    }

    private static func deviceJSON(deviceId: String) -> [String: Any] {
        [
            "protocolVersion": 1,
            "deviceId": deviceId,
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
        ]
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
