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

UIImage *RLVFilterUprightCameraImage(CGImageRef sensorImage, BOOL mirrored)
{
    if (!sensorImage) return nil;
    size_t sourceWidth = CGImageGetWidth(sensorImage);
    size_t sourceHeight = CGImageGetHeight(sensorImage);
    if (sourceWidth == 0 || sourceHeight == 0) return nil;
    CGSize outputSize = CGSizeMake((CGFloat)sourceHeight, (CGFloat)sourceWidth);
    UIGraphicsBeginImageContextWithOptions(outputSize, NO, 1.0);
    CGContextRef context = UIGraphicsGetCurrentContext();
    if (!context) {
        UIGraphicsEndImageContext();
        return nil;
    }
    if (mirrored) {
        CGContextTranslateCTM(context, outputSize.width, 0.0);
        CGContextScaleCTM(context, -1.0, 1.0);
    }
    // Match the preview layer: rotate the landscape sensor frame 90 degrees
    // clockwise into the portrait-locked camera surface.
    CGContextTranslateCTM(context, outputSize.width, 0.0);
    CGContextRotateCTM(context, (CGFloat)M_PI_2);
    UIImage *source = [UIImage imageWithCGImage:sensorImage scale:1.0 orientation:UIImageOrientationUp];
    [source drawInRect:CGRectMake(0.0, 0.0, (CGFloat)sourceWidth, (CGFloat)sourceHeight)];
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

UIImage *RLVFilterSourceImageFromURL(NSURL *url, CGFloat maximumPixelSize)
{
    if (!url) return nil;
    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL);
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

UIImage *RLVFilterSquareThumbnail(UIImage *sourceImage, RLVCameraFilter filter, CGFloat pixelSize)
{
    if (!RLVCameraFilterIsValid(filter)) filter = RLVCameraFilterOriginal;
    UIImage *source = RLVFilterNormalizedImage(sourceImage);
    CGImageRef sourceRef = source.CGImage;
    if (!sourceRef) return nil;
    CGFloat width = (CGFloat)CGImageGetWidth(sourceRef);
    CGFloat height = (CGFloat)CGImageGetHeight(sourceRef);
    if (width <= 0.0 || height <= 0.0) return nil;
    size_t side = (size_t)MAX(8.0, round(pixelSize));
    CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(NULL, side, side, 8, 0, colorSpace,
        (CGBitmapInfo)(kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little));
    CGColorSpaceRelease(colorSpace);
    if (!context) return nil;
    CGContextSetRGBFillColor(context, 0.08, 0.08, 0.08, 1.0);
    CGContextFillRect(context, CGRectMake(0.0, 0.0, (CGFloat)side, (CGFloat)side));
    CGFloat scale = MAX((CGFloat)side / width, (CGFloat)side / height);
    CGFloat drawWidth = width * scale;
    CGFloat drawHeight = height * scale;
    CGRect drawRect = CGRectMake(((CGFloat)side - drawWidth) * 0.5,
                                 ((CGFloat)side - drawHeight) * 0.5,
                                 drawWidth, drawHeight);
    CGContextDrawImage(context, drawRect, sourceRef);

    uint8_t *pixels = (uint8_t *)CGBitmapContextGetData(context);
    size_t bytesPerRow = CGBitmapContextGetBytesPerRow(context);
    RLVFilterScratch scratch;
    scratch.bytes = NULL;
    scratch.capacity = 0;
    BOOL applied = pixels && RLVFilterApplyBGRA8888InPlace(pixels, side, side, bytesPerRow, filter, &scratch);
    RLVFilterScratchReset(&scratch);
    CGImageRef output = applied ? CGBitmapContextCreateImage(context) : NULL;
    CGContextRelease(context);
    if (!output) return nil;
    UIImage *image = [UIImage imageWithCGImage:output scale:1.0 orientation:UIImageOrientationUp];
    CGImageRelease(output);
    return image;
}

NSArray *RLVFilterThumbnailImagesForSourceImage(UIImage *sourceImage, CGFloat pixelSize)
{
    NSUInteger count = RLVCameraFilterCount();
    NSMutableArray *images = [NSMutableArray arrayWithCapacity:count];
    for (NSUInteger index = 0; index < count; index++) {
        @autoreleasepool {
            UIImage *image = RLVFilterSquareThumbnail(sourceImage, (RLVCameraFilter)index, pixelSize);
            [images addObject:image ?: [NSNull null]];
        }
    }
    return [images copy];
}