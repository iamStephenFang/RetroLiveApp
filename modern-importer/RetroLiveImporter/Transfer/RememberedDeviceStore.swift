import Foundation
import Security

struct RememberedDeviceRecord: Codable, Equatable, Identifiable, Sendable {
    /// Keychain account. Legacy entries use a service name or a scanned endpoint.
    let serviceName: String
    let deviceId: String
    var deviceName: String
    var clientId: String? = nil
    var deviceToken: String? = nil
    /// Temporary bearer session, retained for cameras that do not issue device credentials.
    var session: PairingSession?
    var lastConnectedAt: Date
    /// Last connected hostname or IPv4 address. Older records may lack an endpoint.
    var host: String? = nil
    var port: Int? = nil
    var bonjourName: String? = nil

    var id: String { deviceId }

    var hasDeviceCredential: Bool {
        clientId != nil && (deviceToken?.count ?? 0) >= 32
    }

    /// Whether the device can reconnect without asking for a new pairing code.
    var canReconnectWithoutPairingCode: Bool {
        hasDeviceCredential || (session?.isValid ?? false)
    }

    static func preferred(_ records: [Self]) -> [Self] {
        Dictionary(grouping: records, by: \.deviceId).values.compactMap { group in
            let latest = group.sorted { $0.lastConnectedAt > $1.lastConnectedAt }
            return latest.first(where: \.canReconnectWithoutPairingCode) ?? latest.first
        }.sorted { $0.lastConnectedAt > $1.lastConnectedAt }
    }
}

protocol RememberedDeviceStoring: AnyObject {
    func record(for serviceName: String) -> RememberedDeviceRecord?
    func records() throws -> [RememberedDeviceRecord]
    func save(_ record: RememberedDeviceRecord) throws
    func remove(serviceName: String) throws
    func removeAll() throws
}

extension RememberedDeviceStoring {
    /// Older versions used different Keychain accounts for QR and Bonjour.
    func removeRecords(for deviceId: String, keeping key: String? = nil) throws {
        for record in try records() where record.deviceId == deviceId && record.serviceName != key {
            try remove(serviceName: record.serviceName)
        }
    }
}

enum RememberedDeviceStoreError: Error, LocalizedError {
    case keychain(OSStatus)

    var errorDescription: String? {
        switch self {
        case .keychain(let status):
            return L10n.format("device.remember_failed", Int(status))
        }
    }
}

final class KeychainRememberedDeviceStore: RememberedDeviceStoring {
    private let service: String

    init(service: String = "com.retrolive.importer.remembered-device") {
        self.service = service
    }

    func record(for serviceName: String) -> RememberedDeviceRecord? {
        var query = baseQuery(serviceName: serviceName)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              var record = try? JSONDecoder().decode(RememberedDeviceRecord.self, from: data) else {
            return nil
        }
        guard record.canReconnectWithoutPairingCode else {
            if record.session != nil {
                record.session = nil
                try? save(record)
            }
            return nil
        }
        return record
    }

    func records() throws -> [RememberedDeviceRecord] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess else {
            throw RememberedDeviceStoreError.keychain(status)
        }
        let items = (result as? [Data]) ?? (result as? Data).map { [$0] } ?? []
        return items.compactMap { try? JSONDecoder().decode(RememberedDeviceRecord.self, from: $0) }
    }

    func save(_ record: RememberedDeviceRecord) throws {
        let data = try JSONEncoder().encode(record)
        let query = baseQuery(serviceName: record.serviceName)
        let updates = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, updates as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let addStatus = SecItemAdd(item as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw RememberedDeviceStoreError.keychain(addStatus)
            }
        } else if status != errSecSuccess {
            throw RememberedDeviceStoreError.keychain(status)
        }
    }

    func remove(serviceName: String) throws {
        let status = SecItemDelete(baseQuery(serviceName: serviceName) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw RememberedDeviceStoreError.keychain(status)
        }
    }

    func removeAll() throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw RememberedDeviceStoreError.keychain(status)
        }
    }

    private func baseQuery(serviceName: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: serviceName
        ]
    }
}
