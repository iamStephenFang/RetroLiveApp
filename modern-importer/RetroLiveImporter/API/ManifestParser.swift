import Foundation

enum RetroLiveISO8601 {
    static func date(from value: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: value) { return date }
        formatter.formatOptions.insert(.withFractionalSeconds)
        return formatter.date(from: value)
    }
}

enum ManifestParserError: Error, Equatable, LocalizedError {
    case invalidJSON(String)
    case unsupportedSchemaVersion(found: Int, supported: [Int])
    case invalidField(String)

    var errorDescription: String? {
        switch self {
        case .invalidJSON(let detail):
            L10n.format("manifest.invalid_json", detail)
        case .unsupportedSchemaVersion(let found, let supported):
            L10n.format("manifest.unsupported_schema", found, supported.map(String.init).joined(separator: ", "))
        case .invalidField(let field):
            L10n.format("manifest.invalid_field", field)
        }
    }
}

struct ManifestParser: Sendable {
    static let supportedSchemaVersions = [1]

    private struct VersionEnvelope: Decodable {
        let schemaVersion: Int
    }

    func parse(_ data: Data) throws -> ManifestV1 {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let value = try container.decode(String.self)
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            guard let date = formatter.date(from: value), formatter.string(from: date) == value else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Expected UTC timestamp with milliseconds")
            }
            return date
        }
        let manifest: ManifestV1
        do {
            let version = try decoder.decode(VersionEnvelope.self, from: data).schemaVersion
            guard Self.supportedSchemaVersions.contains(version) else {
                throw ManifestParserError.unsupportedSchemaVersion(found: version, supported: Self.supportedSchemaVersions)
            }
            manifest = try decoder.decode(ManifestV1.self, from: data)
        } catch let error as DecodingError {
            if case .dataCorrupted(let context) = error, context.codingPath.isEmpty {
                throw ManifestParserError.invalidJSON(context.debugDescription)
            }
            throw ManifestParserError.invalidField(Self.path(from: error))
        }
        try validate(manifest)
        return manifest
    }

    private func validate(_ manifest: ManifestV1) throws {
        guard UUID(uuidString: manifest.assetId) != nil else {
            throw ManifestParserError.invalidField("$.assetId")
        }
        guard (1...8).contains(manifest.orientation) else {
            throw ManifestParserError.invalidField("$.orientation")
        }
        guard !manifest.deviceModelIdentifier.isEmpty else {
            throw ManifestParserError.invalidField("$.deviceModelIdentifier")
        }
        try validateResource(byteLength: manifest.photo.byteLength, sha256: manifest.photo.sha256, path: "$.photo")
        try validateDimensions(width: manifest.photo.width, height: manifest.photo.height, path: "$.photo")
        if let thumbnail = manifest.thumbnail {
            try validateResource(byteLength: thumbnail.byteLength, sha256: thumbnail.sha256, path: "$.thumbnail")
        }
        if let motion = manifest.motion {
            try validateResource(byteLength: motion.byteLength, sha256: motion.sha256, path: "$.motion")
            try validateDimensions(width: motion.width, height: motion.height, path: "$.motion")
            guard motion.durationSeconds.isFinite, motion.durationSeconds > 0 else {
                throw ManifestParserError.invalidField("$.motion.durationSeconds")
            }
            guard motion.stillImageTimeSeconds.isFinite,
                  motion.stillImageTimeSeconds >= 0,
                  motion.stillImageTimeSeconds < motion.durationSeconds else {
                throw ManifestParserError.invalidField("$.motion.stillImageTimeSeconds")
            }
        }
    }

    private func validateDimensions(width: Int, height: Int, path: String) throws {
        guard (1...Int(Int32.max)).contains(width), (1...Int(Int32.max)).contains(height) else {
            throw ManifestParserError.invalidField("\(path).dimensions")
        }
    }

    private func validateResource(byteLength: Int64, sha256: String, path: String) throws {
        guard byteLength > 0 else {
            throw ManifestParserError.invalidField("\(path).byteLength")
        }
        let lowercaseHex = CharacterSet(charactersIn: "0123456789abcdef")
        guard sha256.utf8.count == 64, sha256.unicodeScalars.allSatisfy(lowercaseHex.contains) else {
            throw ManifestParserError.invalidField("\(path).sha256")
        }
    }

    private static func path(from error: DecodingError) -> String {
        let codingPath: [CodingKey]
        switch error {
        case .typeMismatch(_, let context), .valueNotFound(_, let context), .dataCorrupted(let context):
            codingPath = context.codingPath
        case .keyNotFound(let key, let context):
            codingPath = context.codingPath + [key]
        @unknown default:
            return "$"
        }
        let suffix = codingPath.map(\.stringValue).joined(separator: ".")
        return suffix.isEmpty ? "$" : "$.\(suffix)"
    }
}
