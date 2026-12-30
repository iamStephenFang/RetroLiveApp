import Foundation

struct ManifestV1: Codable, Equatable, Sendable {
    let schemaVersion: Int
    let assetId: String
    let createdAt: Date
    let orientation: Int
    let aspectRatio: AspectRatio
    let deviceModelIdentifier: String
    let photo: ImageResource
    let motion: MotionResource?
    let thumbnail: MediaResource?

    struct MediaResource: Codable, Equatable, Sendable {
        let byteLength: Int64
        let sha256: String
    }

    struct ImageResource: Codable, Equatable, Sendable {
        let width: Int
        let height: Int
        let byteLength: Int64
        let sha256: String
    }

    struct MotionResource: Codable, Equatable, Sendable {
        let width: Int
        let height: Int
        let durationSeconds: Double
        let stillImageTimeSeconds: Double
        let byteLength: Int64
        let sha256: String
    }

    enum AspectRatio: String, Codable, Sendable {
        case fourThree = "4:3"
        case square = "1:1"
        case sixteenNine = "16:9"
        /// Uncropped device library photo; keeps the source image's own proportions.
        case original = "original"

        var landscapeValue: CGFloat {
            switch self {
            case .fourThree: 4.0 / 3.0
            case .square: 1.0
            case .sixteenNine: 16.0 / 9.0
            case .original: 1.0
            }
        }
    }
}
