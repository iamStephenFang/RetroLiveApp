import CoreImage
import UIKit

/// Presents a still in the capture frame recorded by Manifest `aspectRatio`.
enum ImageFraming {
    static func croppedImage(
        _ image: UIImage,
        aspectRatio: ManifestV1.AspectRatio
    ) -> UIImage {
        if aspectRatio == .original { return image }
        if image.imageOrientation == .up, let cgImage = image.cgImage {
            let extent = CGRect(
                x: 0,
                y: 0,
                width: cgImage.width,
                height: cgImage.height
            )
            let crop = FramingGeometry.centeredCrop(
                in: extent,
                ratio: FramingGeometry.targetRatio(aspectRatio, for: extent.size)
            ).integral
            if crop == extent {
                return image
            }
            guard let cropped = cgImage.cropping(to: crop) else { return image }
            return UIImage(cgImage: cropped, scale: image.scale, orientation: .up)
        }

        guard let source = CIImage(
            image: image,
            options: [.applyOrientationProperty: true]
        ) else {
            return image
        }
        let translated = source.transformed(by: CGAffineTransform(
            translationX: -source.extent.minX,
            y: -source.extent.minY
        ))
        let crop = FramingGeometry.centeredCrop(
            in: translated.extent,
            ratio: FramingGeometry.targetRatio(aspectRatio, for: translated.extent.size)
        ).integral
        guard crop.width >= 1, crop.height >= 1 else { return image }
        let cropped = translated
            .cropped(to: crop)
            .transformed(by: CGAffineTransform(
                translationX: -crop.minX,
                y: -crop.minY
            ))
        let context = CIContext(options: [.cacheIntermediates: false])
        guard let output = context.createCGImage(cropped, from: cropped.extent) else {
            return image
        }
        return UIImage(cgImage: output)
    }
}