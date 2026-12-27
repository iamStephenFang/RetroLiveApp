#import "RLVFilterUI.h"
#import "RLVFilterPipeline.h"
#import <ImageIO/ImageIO.h>
#import <math.h>

CGFloat const RLVFilterChooserHeight = 96.0;

static UIImage *RLVFilterNormalizedImage(UIImage *image)
{
    if (!image || image.imageOrientation == UIImageOrientationUp) return image;
    UIGraphicsBeginImageContextWithOptions(image.size, NO, 1.0);
    [image drawInRect:CGRectMake(0.0, 0.0, image.size.width, image.size.height)];
    UIImage *normalized = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return normalized ?: image;
}

UIImage *RLVFilterIconImage(UIColor *color, CGFloat size)
{
    if (size <= 0.0) return nil;
    UIColor *stroke = color ?: [UIColor whiteColor];
    CGFloat scale = [[UIScreen mainScreen] scale];
    if (scale <= 0.0) scale = 1.0;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, scale);
    CGContextRef context = UIGraphicsGetCurrentContext();
    if (!context) {
        UIGraphicsEndImageContext();
        return nil;
    }
    // Match the weight of the raster iOS 6 chrome icons (Live, flash): three
    // separated bold rings at 24 pt with no shadow or glow. The earlier
    // overlapping thin rings read as muddy and soft next to solid glyphs.
    CGContextSetStrokeColorWithColor(context, stroke.CGColor);
    CGContextSetLineWidth(context, MAX(1.5, size * 0.125));
    CGContextSetLineCap(context, kCGLineCapRound);
    CGContextSetLineJoin(context, kCGLineJoinRound);
    CGFloat radius = size * 0.155;
    const CGPoint centers[3] = {
        { size * 0.50, size * 0.245 },
        { size * 0.255, size * 0.685 },
        { size * 0.745, size * 0.685 }
    };
    for (NSUInteger index = 0; index < 3; index++) {
        CGContextAddArc(context, centers[index].x, centers[index].y, radius, 0.0, (CGFloat)(2.0 * M_PI), 1);
        CGContextStrokePath(context);
    }
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

static UIImage *RLVFilterDecodedImage(CGImageSourceRef source, CGFloat maximumPixelSize)
{
    if (!source) return nil;
    CGFloat limit = MAX(16.0, ceil(maximumPixelSize));
    NSDictionary *options = @{
        (id)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
        (id)kCGImageSourceCreateThumbnailWithTransform: @YES,
        (id)kCGImageSourceThumbnailMaxPixelSize: @(limit)
    };
    CGImageRef imageRef = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)options);
    if (!imageRef) imageRef = CGImageSourceCreateImageAtIndex(source, 0, NULL);
    if (!imageRef) return nil;
    UIImage *image = [UIImage imageWithCGImage:imageRef scale:1.0 orientation:UIImageOrientationUp];
    CGImageRelease(imageRef);
    return image;
}

UIImage *RLVFilterSourceImageFromData(NSData *data, CGFloat maximumPixelSize)
{
    if (![data isKindOfClass:[NSData class]] || data.length == 0) return nil;
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
    if (!source) return nil;
    UIImage *image = RLVFilterDecodedImage(source, maximumPixelSize);
    CFRelease(source);
    return image;
}

UIImage *RLVFilterImageByApplyingFilter(UIImage *sourceImage, RLVCameraFilter filter, CGFloat maximumPixelSize)
{
    if (!RLVCameraFilterIsValid(filter)) filter = RLVCameraFilterOriginal;
    UIImage *source = RLVFilterNormalizedImage(sourceImage);
    CGImageRef sourceRef = source.CGImage;
    if (!sourceRef) return nil;
    CGFloat width = (CGFloat)CGImageGetWidth(sourceRef);
    CGFloat height = (CGFloat)CGImageGetHeight(sourceRef);
    if (width <= 0.0 || height <= 0.0) return nil;
    CGFloat limit = MAX(1.0, maximumPixelSize);
    CGFloat scale = MIN(1.0, limit / MAX(width, height));
    size_t outputWidth = (size_t)MAX(1.0, floor(width * scale));
    size_t outputHeight = (size_t)MAX(1.0, floor(height * scale));
    if (outputWidth > (size_t)width && outputHeight > (size_t)height) {
        outputWidth = (size_t)width;
        outputHeight = (size_t)height;
    }
    CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(NULL, outputWidth, outputHeight, 8, 0, colorSpace,
        (CGBitmapInfo)(kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little));
    CGColorSpaceRelease(colorSpace);
    if (!context) return nil;
    CGContextSetRGBFillColor(context, 0.0, 0.0, 0.0, 1.0);
    CGContextFillRect(context, CGRectMake(0.0, 0.0, (CGFloat)outputWidth, (CGFloat)outputHeight));
    CGContextDrawImage(context, CGRectMake(0.0, 0.0, (CGFloat)outputWidth, (CGFloat)outputHeight), sourceRef);
    uint8_t *pixels = (uint8_t *)CGBitmapContextGetData(context);
    size_t bytesPerRow = CGBitmapContextGetBytesPerRow(context);
    RLVFilterScratch scratch;
    scratch.bytes = NULL;
    scratch.capacity = 0;
    BOOL applied = pixels && RLVFilterApplyBGRA8888InPlace(pixels, outputWidth, outputHeight,
                                                           bytesPerRow, filter, &scratch);
    RLVFilterScratchReset(&scratch);
    CGImageRef output = applied ? CGBitmapContextCreateImage(context) : NULL;
    CGContextRelease(context);
    if (!output) return nil;
    UIImage *image = [UIImage imageWithCGImage:output scale:1.0 orientation:UIImageOrientationUp];
    CGImageRelease(output);
    return image;
}

UIImage *RLVFilterSwatchImage(RLVCameraFilter filter, CGFloat pointSize)
{
    if (!RLVCameraFilterIsValid(filter)) filter = RLVCameraFilterOriginal;
    if (pointSize <= 0.0) return nil;
    CGSize size = CGSizeMake(pointSize, pointSize);
    UIGraphicsBeginImageContextWithOptions(size, YES, 0.0);
    CGContextRef context = UIGraphicsGetCurrentContext();
    if (!context) {
        UIGraphicsEndImageContext();
        return nil;
    }
    // A restrained tinted tile: three warm-neutral tones passed through the
    // filter, finished with a soft highlight and shadow so the swatches read
    // as polished color chips without pretending to be a scene thumbnail.
    const double palette[3][3] = {
        { 243.0, 236.0, 225.0 },
        { 189.0, 174.0, 158.0 },
        { 112.0, 100.0, 92.0 }
    };
    CGFloat components[12];
    for (NSUInteger index = 0; index < 3; index++) {
        uint8_t rgb[3];
        RLVFilterApplyRGB(filter, palette[index], rgb);
        components[index * 4 + 0] = (CGFloat)rgb[0] / 255.0;
        components[index * 4 + 1] = (CGFloat)rgb[1] / 255.0;
        components[index * 4 + 2] = (CGFloat)rgb[2] / 255.0;
        components[index * 4 + 3] = 1.0;
    }
    CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
    CGFloat locations[3] = { 0.0, 0.52, 1.0 };
    CGGradientRef baseGradient = CGGradientCreateWithColorComponents(colorSpace, components, locations, 3);
    if (baseGradient) {
        CGContextDrawLinearGradient(context, baseGradient,
            CGPointMake(0.0, 0.0), CGPointMake(pointSize * 0.18, pointSize), 0);
        CGGradientRelease(baseGradient);
    }
    CGFloat highlightComponents[8] = { 1.0, 1.0, 1.0, 0.20, 1.0, 1.0, 1.0, 0.0 };
    CGFloat highlightLocations[2] = { 0.0, 1.0 };
    CGGradientRef highlight = CGGradientCreateWithColorComponents(colorSpace, highlightComponents,
                                                                  highlightLocations, 2);
    if (highlight) {
        CGContextSaveGState(context);
        CGContextClipToRect(context, CGRectMake(0.0, 0.0, pointSize, pointSize));
        CGContextDrawRadialGradient(context, highlight,
            CGPointMake(pointSize * 0.26, pointSize * 0.20), 0.0,
            CGPointMake(pointSize * 0.26, pointSize * 0.20), pointSize * 0.78, 0);
        CGContextRestoreGState(context);
        CGGradientRelease(highlight);
    }
    CGFloat shadowComponents[8] = { 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.16 };
    CGFloat shadowLocations[2] = { 0.0, 1.0 };
    CGGradientRef shadow = CGGradientCreateWithColorComponents(colorSpace, shadowComponents,
                                                                shadowLocations, 2);
    CGColorSpaceRelease(colorSpace);
    if (shadow) {
        CGContextDrawLinearGradient(context, shadow,
            CGPointMake(0.0, pointSize * 0.50), CGPointMake(0.0, pointSize), 0);
        CGGradientRelease(shadow);
    }
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}
