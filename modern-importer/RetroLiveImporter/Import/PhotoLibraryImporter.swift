import CoreLocation
import ImageIO
import Photos

protocol PhotoLibraryImporting: Sendable {
    func authorizeForAdditions() async throws
    func importPhoto(photoURL: URL, captureDate: Date, caption: String?) async throws -> String
    func importLivePhoto(
        photoURL: URL,
        pairedVideoURL: URL,
        captureDate: Date,
        caption: String?
    ) async throws -> String
}

enum PhotoLibraryImportError: Error, LocalizedError {
    case permissionDenied
    case missingPlaceholder
    case photoKitFailed

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            L10n.text("photos.permission_denied")
        case .missingPlaceholder:
            L10n.text("photos.missing_placeholder")
        case .photoKitFailed:
            L10n.text("photos.write_failed")
        }
    }
}

struct PhotoLibraryImporter: PhotoLibraryImporting, Sendable {
    func authorizeForAdditions() async throws {
        try await authorize()
    }

    func importPhoto(photoURL: URL, captureDate: Date, caption: String?) async throws -> String {
        try await authorize()
        return try await createAsset(
            photoURL: photoURL,
            pairedVideoURL: nil,
            captureDate: captureDate,
            caption: caption
        )
    }

    func importLivePhoto(
        photoURL: URL,
        pairedVideoURL: URL,
        captureDate: Date,
        caption: String?
    ) async throws -> String {
        try await authorize()
        return try await createAsset(
            photoURL: photoURL,
            pairedVideoURL: pairedVideoURL,
            captureDate: captureDate,
            caption: caption
        )
    }

    private func authorize() async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw PhotoLibraryImportError.permissionDenied
        }
    }

    private func createAsset(
        photoURL: URL,
        pairedVideoURL: URL?,
        captureDate: Date,
        caption: String?
    ) async throws -> String {
        let location = Self.captureLocation(in: photoURL)
        var placeholderIdentifier: String?
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                request.creationDate = captureDate
                if #available(iOS 27.0, *), let caption {
                    request.caption = caption
                }
                if let location {
                    request.location = location
                }
                let photoOptions = PHAssetResourceCreationOptions()
                photoOptions.shouldMoveFile = false
                request.addResource(with: .photo, fileURL: photoURL, options: photoOptions)
                if let pairedVideoURL {
                    let videoOptions = PHAssetResourceCreationOptions()
                    videoOptions.shouldMoveFile = false
                    request.addResource(
                        with: .pairedVideo,
                        fileURL: pairedVideoURL,
                        options: videoOptions
                    )
                }
                placeholderIdentifier = request.placeholderForCreatedAsset?.localIdentifier
            }
        } catch {
            throw PhotoLibraryImportError.photoKitFailed
        }
        guard let placeholderIdentifier else {
            throw PhotoLibraryImportError.missingPlaceholder
        }
        return placeholderIdentifier
    }

    static func captureLocation(in photoURL: URL) -> CLLocation? {
        guard let source = CGImageSourceCreateWithURL(photoURL as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let gps = properties[kCGImagePropertyGPSDictionary] as? [CFString: Any],
              let latitude = (gps[kCGImagePropertyGPSLatitude] as? NSNumber)?.doubleValue,
              let longitude = (gps[kCGImagePropertyGPSLongitude] as? NSNumber)?.doubleValue,
              let latitudeRef = gps[kCGImagePropertyGPSLatitudeRef] as? String,
              let longitudeRef = gps[kCGImagePropertyGPSLongitudeRef] as? String,
              ["N", "S"].contains(latitudeRef), ["E", "W"].contains(longitudeRef),
              (0...90).contains(latitude), (0...180).contains(longitude) else { return nil }

        return CLLocation(
            latitude: latitudeRef == "S" ? -latitude : latitude,
            longitude: longitudeRef == "W" ? -longitude : longitude
        )
    }
}
