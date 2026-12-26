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
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
    CGContextRef context = UIGraphicsGetCurrentContext();
    if (!context) {
        UIGraphicsEndImageContext();
        return nil;
    }
    CGContextSetStrokeColorWithColor(context, stroke.CGColor);
    CGContextSetLineWidth(context, MAX(1.2, size * 0.068));
    CGFloat radius = size * 0.195;
    const CGPoint centers[3] = {
        { size * 0.36, size * 0.36 },
        { size * 0.64, size * 0.36 },
        { size * 0.50, size * 0.63 }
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
    const double palette[4][3] = {
        { 86.0, 146.0, 214.0 },   // sky
        { 205.0, 140.0, 86.0 },   // ground
        { 62.0, 128.0, 88.0 },    // hill
        { 246.0, 208.0, 140.0 }   // sun
    };
    UIColor *colors[4];
    for (NSUInteger index = 0; index < 4; index++) {
        uint8_t rgb[3];
        RLVFilterApplyRGB(filter, palette[index], rgb);
        colors[index] = [UIColor colorWithRed:(CGFloat)rgb[0] / 255.0
                                        green:(CGFloat)rgb[1] / 255.0
                                         blue:(CGFloat)rgb[2] / 255.0
                                        alpha:1.0];
    }
    CGContextSetFillColorWithColor(context, colors[0].CGColor);
    CGContextFillRect(context, CGRectMake(0.0, 0.0, pointSize, pointSize));
    CGContextSetFillColorWithColor(context, colors[1].CGColor);
    CGContextFillRect(context, CGRectMake(0.0, pointSize * 0.50, pointSize, pointSize * 0.50));
    CGContextSetFillColorWithColor(context, colors[2].CGColor);
    CGContextFillEllipseInRect(context, CGRectMake(-pointSize * 0.18, pointSize * 0.60,
                                                   pointSize * 0.80, pointSize * 0.48));
    CGContextSetFillColorWithColor(context, colors[3].CGColor);
    CGContextFillEllipseInRect(context, CGRectMake(pointSize * 0.58, pointSize * 0.12,
                                                   pointSize * 0.26, pointSize * 0.26));

    CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
    CGFloat gradientColors[8] = { 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.22 };
    CGFloat locations[2] = { 0.45, 1.0 };
    CGGradientRef gradient = CGGradientCreateWithColorComponents(colorSpace, gradientColors, locations, 2);
    CGColorSpaceRelease(colorSpace);
    if (gradient) {
        CGContextDrawLinearGradient(context, gradient,
            CGPointMake(0.0, pointSize * 0.45), CGPointMake(0.0, pointSize), 0);
        CGGradientRelease(gradient);
    }
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}
