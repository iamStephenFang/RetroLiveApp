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
    // Keep the original three overlapping rings; snap the stroke, radius, and
    // centers to the device pixel grid and draw at explicit Retina scale so the
    // glyph stays crisp at the larger 26 pt raster-icon size.
    CGFloat pixel = 1.0 / scale;
    CGFloat halfPixel = pixel * 0.5;
    CGFloat lineWidth = MAX(1.5, round((size * 0.095) / pixel) * pixel);
    CGFloat radius = round((size * 0.20) / halfPixel) * halfPixel;
    CGContextSetStrokeColorWithColor(context, stroke.CGColor);
    CGContextSetLineWidth(context, lineWidth);
    CGContextSetLineCap(context, kCGLineCapRound);
    CGContextSetLineJoin(context, kCGLineJoinRound);
    const CGPoint normalized[3] = {
        { 0.50, 0.335 },
        { 0.35, 0.655 },
        { 0.65, 0.655 }
    };
    for (NSUInteger index = 0; index < 3; index++) {
        CGFloat x = round((size * normalized[index].x) / pixel) * pixel;
        CGFloat y = round((size * normalized[index].y) / pixel) * pixel;
        CGContextAddArc(context, x, y, radius, 0.0, (CGFloat)(2.0 * M_PI), 1);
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
#endif
    if (!output) return nil;
    UIImage *image = [UIImage imageWithCGImage:output scale:1.0 orientation:UIImageOrientationUp];
    CGImageRelease(output);
    return image;
}

static void RLVFilterSwatchColor(RLVCameraFilter filter, double r, double g, double b,
                                 CGFloat alpha, CGFloat components[4])
{
    double rgb[3] = { r, g, b };
    double mapped[3] = { r, g, b };
#if !RLV_CLASSIC
    uint8_t filtered[3] = { 0, 0, 0 };
    RLVFilterApplyRGB(filter, rgb, filtered);
    mapped[0] = filtered[0];
    mapped[1] = filtered[1];
    mapped[2] = filtered[2];
#else
    (void)filter;
    (void)rgb;
#endif
    components[0] = (CGFloat)mapped[0] / 255.0;
    components[1] = (CGFloat)mapped[1] / 255.0;
    components[2] = (CGFloat)mapped[2] / 255.0;
    components[3] = alpha;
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
    // A tiny static landscape painted with filter-aware pigments: sky, cream
    // cloud and sun, teal hills, green meadow, and a warm path. It gives each
    // filter a recognizable, appealing color preview without reading camera
    // frames or decoding assets. Legacy maps each pigment through the filter
    // transform; Classic applies Core Image once to the finished tile.
    const CGFloat s = pointSize;
    CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
    CGFloat c[4] = { 0.0, 0.0, 0.0, 1.0 };

    // Sky: cool blue at top fading to a warm horizon.
    CGFloat skyComponents[12];
    RLVFilterSwatchColor(filter, 66, 142, 214, 1.0, &skyComponents[0]);
    RLVFilterSwatchColor(filter, 132, 190, 226, 1.0, &skyComponents[4]);
    RLVFilterSwatchColor(filter, 252, 208, 164, 1.0, &skyComponents[8]);
    CGFloat skyLocations[3] = { 0.0, 0.62, 1.0 };
    CGGradientRef sky = CGGradientCreateWithColorComponents(colorSpace, skyComponents, skyLocations, 3);
    if (sky) {
        CGContextDrawLinearGradient(context, sky,
            CGPointMake(0.0, 0.0), CGPointMake(0.0, s * 0.62), 0.0);
        CGGradientRelease(sky);
    }

    // Soft cream cloud in the upper left, balanced against the sun.
    RLVFilterSwatchColor(filter, 248, 243, 234, 0.92, c);
    CGContextSetRGBFillColor(context, c[0], c[1], c[2], c[3]);
    CGContextFillEllipseInRect(context, CGRectMake(s * 0.10, s * 0.22, s * 0.28, s * 0.075));
    CGContextFillEllipseInRect(context, CGRectMake(s * 0.17, s * 0.16, s * 0.16, s * 0.09));
    CGContextFillEllipseInRect(context, CGRectMake(s * 0.23, s * 0.21, s * 0.19, s * 0.07));

    // Sun with a soft warm halo.
    CGFloat glowComponents[8];
    RLVFilterSwatchColor(filter, 255, 244, 205, 0.55, &glowComponents[0]);
    RLVFilterSwatchColor(filter, 255, 232, 164, 0.0, &glowComponents[4]);
    CGFloat glowLocations[2] = { 0.0, 1.0 };
    CGGradientRef glow = CGGradientCreateWithColorComponents(colorSpace, glowComponents, glowLocations, 2);
    CGPoint sunCenter = CGPointMake(s * 0.69, s * 0.31);
    if (glow) {
        CGContextDrawRadialGradient(context, glow, sunCenter, 0.0, sunCenter, s * 0.32, 0.0);
        CGGradientRelease(glow);
    }
    RLVFilterSwatchColor(filter, 255, 232, 164, 1.0, c);
    CGContextSetRGBFillColor(context, c[0], c[1], c[2], c[3]);
    CGContextFillEllipseInRect(context, CGRectMake(s * 0.56, s * 0.185, s * 0.26, s * 0.26));

    // Distant teal ridge.
    RLVFilterSwatchColor(filter, 78, 138, 146, 1.0, c);
    CGContextSetRGBFillColor(context, c[0], c[1], c[2], c[3]);
    CGMutablePathRef distant = CGPathCreateMutable();
    CGPathMoveToPoint(distant, NULL, 0.0, s * 0.62);
    CGPathAddCurveToPoint(distant, NULL, s * 0.12, s * 0.54, s * 0.28, s * 0.48, s * 0.42, s * 0.52);
    CGPathAddCurveToPoint(distant, NULL, s * 0.62, s * 0.48, s * 0.82, s * 0.52, s, s * 0.60);
    CGPathAddLineToPoint(distant, NULL, s, s);
    CGPathAddLineToPoint(distant, NULL, 0.0, s);
    CGPathCloseSubpath(distant);
    CGContextAddPath(context, distant);
    CGContextFillPath(context);
    CGPathRelease(distant);

    // Mid green ridge.
    RLVFilterSwatchColor(filter, 92, 150, 108, 1.0, c);
    CGContextSetRGBFillColor(context, c[0], c[1], c[2], c[3]);
    CGMutablePathRef mid = CGPathCreateMutable();
    CGPathMoveToPoint(mid, NULL, 0.0, s * 0.72);
    CGPathAddCurveToPoint(mid, NULL, s * 0.18, s * 0.64, s * 0.42, s * 0.68, s * 0.58, s * 0.63);
    CGPathAddCurveToPoint(mid, NULL, s * 0.78, s * 0.58, s * 0.92, s * 0.62, s, s * 0.72);
    CGPathAddLineToPoint(mid, NULL, s, s);
    CGPathAddLineToPoint(mid, NULL, 0.0, s);
    CGPathCloseSubpath(mid);
    CGContextAddPath(context, mid);
    CGContextFillPath(context);
    CGPathRelease(mid);

    // Foreground meadow.
    CGFloat meadowComponents[8];
    RLVFilterSwatchColor(filter, 104, 154, 92, 1.0, &meadowComponents[0]);
    RLVFilterSwatchColor(filter, 54, 92, 66, 1.0, &meadowComponents[4]);
    CGFloat meadowLocations[2] = { 0.0, 1.0 };
    CGGradientRef meadow = CGGradientCreateWithColorComponents(colorSpace, meadowComponents, meadowLocations, 2);
    if (meadow) {
        CGContextSaveGState(context);
        CGContextClipToRect(context, CGRectMake(0.0, s * 0.78, s, s * 0.22));
        CGContextDrawLinearGradient(context, meadow,
            CGPointMake(0.0, s * 0.78), CGPointMake(0.0, s), 0.0);
        CGContextRestoreGState(context);
        CGGradientRelease(meadow);
    }

    // Warm path leading into the scene.
    RLVFilterSwatchColor(filter, 226, 176, 112, 0.92, c);
    CGContextSetRGBFillColor(context, c[0], c[1], c[2], c[3]);
    CGMutablePathRef path = CGPathCreateMutable();
    CGPathMoveToPoint(path, NULL, s * 0.36, s);
    CGPathAddCurveToPoint(path, NULL, s * 0.46, s * 0.92, s * 0.56, s * 0.86, s * 0.62, s * 0.80);
    CGPathAddLineToPoint(path, NULL, s * 0.68, s * 0.80);
    CGPathAddCurveToPoint(path, NULL, s * 0.62, s * 0.86, s * 0.58, s * 0.92, s * 0.54, s);
    CGPathCloseSubpath(path);
    CGContextAddPath(context, path);
    CGContextFillPath(context);
    CGPathRelease(path);

    // Subtle sheen and bottom vignette give the tile a finished, polished feel.
    CGFloat sheenComponents[8];
    RLVFilterSwatchColor(filter, 255, 255, 255, 0.13, &sheenComponents[0]);
    RLVFilterSwatchColor(filter, 255, 255, 255, 0.0, &sheenComponents[4]);
    CGFloat sheenLocations[2] = { 0.0, 1.0 };
    CGGradientRef sheen = CGGradientCreateWithColorComponents(colorSpace, sheenComponents, sheenLocations, 2);
    if (sheen) {
        CGPoint sheenCenter = CGPointMake(s * 0.20, s * 0.10);
        CGContextDrawRadialGradient(context, sheen, sheenCenter, 0.0, sheenCenter, s * 0.85, 0.0);
        CGGradientRelease(sheen);
    }
    CGFloat vignetteComponents[8];
    RLVFilterSwatchColor(filter, 0, 0, 0, 0.0, &vignetteComponents[0]);
    RLVFilterSwatchColor(filter, 0, 0, 0, 0.20, &vignetteComponents[4]);
    CGGradientRef vignette = CGGradientCreateWithColorComponents(colorSpace, vignetteComponents, sheenLocations, 2);
    if (vignette) {
        CGContextDrawLinearGradient(context, vignette,
            CGPointMake(0.0, s * 0.40), CGPointMake(0.0, s), 0.0);
        CGGradientRelease(vignette);
    }
    CGColorSpaceRelease(colorSpace);

    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
#if RLV_CLASSIC
    if (filter != RLVCameraFilterOriginal && image.CGImage) {
        CGFloat scale = image.scale > 0.0 ? image.scale : 1.0;
        UIImage *filtered = RLVFilterImageByApplyingFilter(image, filter, pointSize * scale);
        if (filtered.CGImage) {
            image = [UIImage imageWithCGImage:filtered.CGImage scale:scale orientation:UIImageOrientationUp];
        }
    }
#endif
    return image;
}
