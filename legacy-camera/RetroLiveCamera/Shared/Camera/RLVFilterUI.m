#import "RLVFilterUI.h"
#import "RLVFilterPipeline.h"
#import <ImageIO/ImageIO.h>
#import <math.h>

CGFloat const RLVFilterChooserHeight = 100.0;
CGFloat const RLVFilterIconSide = 24.0;
CGFloat const RLVFilterToolbarIconSide = 26.0;
CGFloat const RLVFilterToolbarCompactIconSide = 20.0;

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
    // The solid rings need a smaller outline than Live’s dotted perimeter.
    // At 2x the 36 x 35 px glyph keeps all four stroke extrema on whole pixels.
    CGFloat unit = size / 24.0;
    CGFloat radius = 4.75 * unit;
    CGContextSetStrokeColorWithColor(context, stroke.CGColor);
    CGContextSetLineWidth(context, 1.5 * unit);
    const CGPoint centers[] = { {12, 8.5}, {8.5, 15}, {15.5, 15} };
    for (NSUInteger index = 0; index < 3; index++) {
        CGPoint center = centers[index];
        CGContextStrokeEllipseInRect(context, CGRectMake(center.x * unit - radius, center.y * unit - radius,
                                                         radius * 2.0, radius * 2.0));
    }
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

UIColor *RLVFilterActiveTintColor(void)
{
    return [UIColor colorWithRed:1.0 green:0.78 blue:0.0 alpha:1.0];
}

void RLVFilterConfigureGlyphButton(UIButton *button, BOOL highlighted)
{
    if (!button) return;
    [button setTitle:nil forState:UIControlStateNormal];
    [button setTitle:nil forState:UIControlStateHighlighted];
    [button setTitle:nil forState:UIControlStateDisabled];
    button.imageView.contentMode = UIViewContentModeCenter;
    UIColor *normalColor = highlighted ? RLVFilterActiveTintColor() : [UIColor whiteColor];
    UIColor *pressedColor = highlighted ? [normalColor colorWithAlphaComponent:0.62]
                                        : [UIColor colorWithWhite:0.62 alpha:1.0];
    [button setImage:RLVFilterIconImage(normalColor, RLVFilterIconSide) forState:UIControlStateNormal];
    [button setImage:RLVFilterIconImage(pressedColor, RLVFilterIconSide) forState:UIControlStateHighlighted];
    [button setImage:RLVFilterIconImage([UIColor colorWithWhite:1.0 alpha:0.35], RLVFilterIconSide)
            forState:UIControlStateDisabled];
}

UIImage *RLVFilterToolbarIconImage(UIColor *color, BOOL compact)
{
    UIColor *stroke = color ?: [UIColor whiteColor];
    CGFloat scale = [[UIScreen mainScreen] scale];
    if (scale <= 0.0) scale = 1.0;
    const CGFloat side = compact ? RLVFilterToolbarCompactIconSide : RLVFilterToolbarIconSide;
    const CGFloat glyphSide = compact ? 18.0 : 24.0;
    const CGFloat radiusSide = compact ? 4.8 : 6.4;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(side, side), NO, scale);
    CGContextRef context = UIGraphicsGetCurrentContext();
    if (!context) {
        UIGraphicsEndImageContext();
        return nil;
    }
    // iOS 7 toolbar glyphs have ~25-point optical extents and a 1-point
    // stroke in regular metrics; compact phone-landscape items render about a
    // quarter smaller. Draw the detail variant at 24 points inside a 26-point
    // canvas, or 18 points inside 20 points when compact, with 1-point padding
    // per side, and snap every geometry value to the device pixel grid so the
    // rings stay crisp and the gaps between toolbar items stay visually even.
    CGFloat canvasPixels = round(side * scale);
    CGFloat glyphPixels = round(glyphSide * scale);
    CGFloat strokePixels = MAX(1.0, round(1.0 * scale));
    CGFloat radiusPixels = MAX(1.0, round(radiusSide * scale));
    CGFloat offsetPixels = (glyphPixels - strokePixels) * 0.5 - radiusPixels;
    CGFloat centerStepPixels = (glyphPixels - strokePixels) - radiusPixels * 2.0;
    CGFloat marginPixels = (canvasPixels - glyphPixels) * 0.5;
    CGFloat topCenterPixels = marginPixels + radiusPixels + strokePixels * 0.5;
    CGFloat radius = radiusPixels / scale;
    CGFloat offset = offsetPixels / scale;
    CGFloat centerX = canvasPixels * 0.5 / scale;
    const CGPoint centers[] = {
        { centerX, topCenterPixels / scale },
        { centerX - offset, (topCenterPixels + centerStepPixels) / scale },
        { centerX + offset, (topCenterPixels + centerStepPixels) / scale }
    };
    CGContextSetStrokeColorWithColor(context, stroke.CGColor);
    CGContextSetLineWidth(context, strokePixels / scale);
    for (NSUInteger index = 0; index < 3; index++) {
        CGPoint center = centers[index];
        CGContextStrokeEllipseInRect(context, CGRectMake(center.x - radius, center.y - radius,
                                                         radius * 2.0, radius * 2.0));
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
#if RLV_CLASSIC
    CIImage *input = [CIImage imageWithCGImage:sourceRef];
    CGAffineTransform resize = CGAffineTransformMakeScale(scale, scale);
    CIImage *scaled = [input imageByApplyingTransform:resize];
    CIImage *result = RLVFilteredImage(scaled, filter);
    CGRect scaledExtent = scaled.extent;
    CGRect outputRect = CGRectMake(CGRectGetMinX(scaledExtent), CGRectGetMinY(scaledExtent),
                                   (CGFloat)outputWidth, (CGFloat)outputHeight);
    CGImageRef output = result ? [RLVFilterImageContext() createCGImage:result fromRect:outputRect] : NULL;
#else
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

// Fixed palettes represent each look's highlights, midtones, shadows and
// two accent lights. Opening the chooser never runs the live filter pipeline.
static void RLVDrawFilterStyle(CGContextRef context, RLVCameraFilter filter, CGFloat side)
{
    static const uint32_t colors[][5] = {
        [RLVCameraFilterOriginal] = { 0xF9F4E9, 0xA69D91, 0x27282D, 0xBBD5DF, 0xEDC59C },
#if RLV_CLASSIC
        [RLVCameraFilterTonal]    = { 0xF5F5F5, 0xBEBEBE, 0x484848, 0xE8E8E8, 0x9D9D9D },
        [RLVCameraFilterNoir]     = { 0xFFFFFF, 0x535353, 0x030303, 0x989898, 0x242424 },
#endif
        [RLVCameraFilterMono]     = { 0xFFFFFF, 0x999999, 0x111111, 0xDFDFDF, 0x666666 },
#if RLV_CLASSIC
        [RLVCameraFilterFade]     = { 0xFFF7E4, 0xD8B8AE, 0x636274, 0xC0D9C8, 0xE2A799 },
        [RLVCameraFilterChrome]   = { 0xFFF2C2, 0xF4543B, 0x211345, 0xFFAC22, 0x3659F0 },
        [RLVCameraFilterProcess]  = { 0xFEF6BB, 0x45AEAD, 0x111E44, 0x91ECCA, 0x3575AA },
        [RLVCameraFilterTransfer] = { 0xFFE7C9, 0xCF7854, 0x243D35, 0xFFC070, 0x838747 },
        [RLVCameraFilterInstant]  = { 0xFFF4DB, 0xE69B7B, 0x51364F, 0xFFE39C, 0xCE788D }
#else
        [RLVCameraFilterSepia]    = { 0xFFEFCC, 0xC79361, 0x40261C, 0xF8CB8E, 0x94522E },
        [RLVCameraFilterWarm]     = { 0xFFF0C6, 0xDD7452, 0x542237, 0xFFAC48, 0xFF746F },
        [RLVCameraFilterCool]     = { 0xE6FDFF, 0x4799BF, 0x172446, 0x86EDDB, 0x5770DC },
        [RLVCameraFilterVivid]    = { 0xFFE0C9, 0xE43984, 0x31165B, 0xFF892F, 0x566CFF }
#endif
    };
    CGFloat stops[5][4];
    for (NSUInteger i = 0; i < 5; i++) {
        uint32_t rgb = colors[filter][i];
        stops[i][0] = ((rgb >> 16) & 255) / 255.0;
        stops[i][1] = ((rgb >> 8) & 255) / 255.0;
        stops[i][2] = (rgb & 255) / 255.0;
        stops[i][3] = 1.0;
    }

    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGFloat locations[] = { 0.0, 0.48, 1.0 };
    CGGradientRef ramp = CGGradientCreateWithColorComponents(space, &stops[0][0], locations, 3);
    if (ramp) {
        CGContextDrawLinearGradient(context, ramp, CGPointZero, CGPointMake(side * 0.28, side),
                                    kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
        CGGradientRelease(ramp);
    }
    for (NSUInteger i = 0; i < 2; i++) {
        CGFloat *color = stops[i + 3];
        CGFloat glow[] = { color[0], color[1], color[2], 0.95, color[0], color[1], color[2], 0.0 };
        CGGradientRef light = CGGradientCreateWithColorComponents(space, glow, NULL, 2);
        if (!light) continue;
        CGPoint center = i ? CGPointMake(side, side * 0.57) : CGPointMake(side * 0.08, side * 0.30);
        CGContextDrawRadialGradient(context, light, center, 0.0, center, side * 0.79, 0);
        CGGradientRelease(light);
    }
    CGColorSpaceRelease(space);

    // The fixed grid shares the same spacing and alignment across styles.
    CGFloat step = floor(side / 8.0);
    CGFloat radius = side / 96.0;
    for (NSInteger row = -3; row <= 3; row++) {
        CGContextSetRGBFillColor(context, 1.0, 1.0, 1.0, 0.34 + row * 0.055);
        for (NSInteger column = -3; column <= 3; column++) {
            CGContextFillEllipseInRect(context, CGRectMake(side * 0.5 + column * step - radius,
                                                           side * 0.5 + row * step - radius,
                                                           radius * 2, radius * 2));
        }
    }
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
    RLVDrawFilterStyle(context, filter, pointSize);

    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}
