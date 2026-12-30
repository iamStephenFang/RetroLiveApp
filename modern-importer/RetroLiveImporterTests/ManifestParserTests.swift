import Foundation
import UIKit
import XCTest
@testable import RetroLiveImporter

final class ManifestParserTests: XCTestCase {
    private let parser = ManifestParser()

    func testLivePhotoExample() throws {
        let manifest = try parser.parse(try exampleData("manifest-v1"))
        XCTAssertEqual(manifest.schemaVersion, 1)
        XCTAssertEqual(manifest.assetId, "75A14CE4-3E3F-4BB1-BC27-EFE37D8C2A84")
        XCTAssertEqual(try XCTUnwrap(manifest.motion).stillImageTimeSeconds, 1.486)
        XCTAssertEqual(manifest.aspectRatio, .fourThree)
        XCTAssertEqual(manifest.deviceModelIdentifier, "iPhone4,1")
        XCTAssertNotNil(manifest.thumbnail)
    }

    func testPhotoOnlyExample() throws {
        let manifest = try parser.parse(try exampleData("photo-only-v1"))
        XCTAssertNil(manifest.motion)
        XCTAssertNil(manifest.thumbnail)
        XCTAssertEqual(manifest.aspectRatio, .fourThree)
    }

    func testDevicePhotoExample() throws {
        let manifest = try parser.parse(try exampleData("device-photo-v1"))
        XCTAssertEqual(manifest.assetId, "6C0F2D5A-9A4E-5F6B-8C2D-4E7A1B3C9D02")
        XCTAssertEqual(manifest.aspectRatio, .original)
        XCTAssertEqual(manifest.deviceModelIdentifier, "iPhone4,1")
        XCTAssertNil(manifest.motion)
        XCTAssertNotNil(manifest.thumbnail)
    }

    func testOriginalAspectRatioKeepsWholeFrame() {
        let photo = CGRect(x: 0, y: 0, width: 3264, height: 2448)
        let crop = FramingGeometry.photoCrop(in: photo, motionSize: nil, aspectRatio: .original)
        XCTAssertEqual(crop, photo)
        XCTAssertEqual(
            FramingGeometry.targetRatio(.original, for: CGSize(width: 640, height: 960)),
            640.0 / 960.0,
            accuracy: 0.0001
        )
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 500))
        let image = renderer.image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 300, height: 500))
        }
        let original = ImageFraming.croppedImage(image, aspectRatio: .original)
        XCTAssertEqual(original.size, image.size)
        let framed = ImageFraming.croppedImage(image, aspectRatio: .fourThree)
        XCTAssertEqual(framed.size.width / framed.size.height, 4.0 / 3.0, accuracy: 0.02)
    }

    func testUnsupportedSchemaIsReportedBeforeDecodingOtherFields() throws {
        let data = Data(#"{"schemaVersion":99}"#.utf8)
        XCTAssertThrowsError(try parser.parse(data)) { error in
            XCTAssertEqual(error as? ManifestParserError, .unsupportedSchemaVersion(found: 99, supported: [1]))
        }
    }

    func testInvalidStillTimeReportsMotionField() throws {
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: exampleData("manifest-v1")) as? [String: Any])
        var motion = try XCTUnwrap(object["motion"] as? [String: Any])
        motion["stillImageTimeSeconds"] = motion["durationSeconds"]
        object["motion"] = motion
        XCTAssertThrowsError(try parser.parse(JSONSerialization.data(withJSONObject: object))) { error in
            XCTAssertEqual(error as? ManifestParserError, .invalidField("$.motion.stillImageTimeSeconds"))
        }
    }

    func testFramingGeometryUsesMotionApertureBeforeSelectedCrop() {
        let photo = CGRect(x: 0, y: 0, width: 3264, height: 2448)
        let crop = FramingGeometry.photoCrop(
            in: photo,
            motionSize: CGSize(width: 1920, height: 1080),
            aspectRatio: .fourThree
        )
        XCTAssertEqual(crop.width / crop.height, 4.0 / 3.0, accuracy: 0.001)
        XCTAssertLessThan(crop.width, photo.width)
        XCTAssertLessThan(crop.height, photo.height)
        XCTAssertEqual(crop.midX, photo.midX, accuracy: 0.001)
        XCTAssertEqual(crop.midY, photo.midY, accuracy: 0.001)
    }

    private func exampleData(_ name: String) throws -> Data {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(
            forResource: name,
            withExtension: "json",
            subdirectory: "examples"
        ))
        return try Data(contentsOf: url)
    }
}
