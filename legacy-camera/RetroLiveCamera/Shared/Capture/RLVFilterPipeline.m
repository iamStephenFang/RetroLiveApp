#import "RLVFilterPipeline.h"
#import "RLVZoomMath.h"
#import <Accelerate/Accelerate.h>
#import <ImageIO/ImageIO.h>
#import <math.h>
#import <stdlib.h>
#import <string.h>

static const int32_t RLVFilterFixedDivisor = 1024;

static size_t RLVAlignScratchOffset(size_t offset)
{
    return (offset + 15u) & ~(size_t)15u;
}

void RLVFilterScratchReset(RLVFilterScratch *scratch)
{
    if (!scratch) return;
    free(scratch->bytes);
    scratch->bytes = NULL;
    scratch->capacity = 0;
}

static BOOL RLVEnsureScratch(RLVFilterScratch *scratch, size_t required)
{
    if (!scratch || required == 0) return NO;
    if (scratch->capacity >= required && scratch->bytes) return YES;
    void *resized = realloc(scratch->bytes, required);
    if (!resized) return NO;
    scratch->bytes = resized;
    scratch->capacity = required;
    return YES;
}

BOOL RLVFilterRenderBiPlanarToBGRX(CVPixelBufferRef source,
                                   CGFloat cropZoomFactor,
                                   size_t outputWidth,
                                   size_t outputHeight,
                                   RLVCameraFilter filter,
                                   uint8_t *destination,
                                   size_t destinationBytesPerRow,
                                   RLVFilterScratch *scratch)
{
    if (!source || !destination || !scratch) return NO;
    if (outputWidth < 2 || outputHeight < 2 || (outputWidth & 1u) || (outputHeight & 1u)) return NO;
    if (destinationBytesPerRow < outputWidth * 4u) return NO;
    if (!RLVCameraFilterIsValid(filter)) return NO;

    OSType format = CVPixelBufferGetPixelFormatType(source);
    BOOL fullRange = format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange;
    if (!fullRange && format != kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange) return NO;

    size_t width = CVPixelBufferGetWidth(source);
    size_t height = CVPixelBufferGetHeight(source);
    size_t chromaWidth = CVPixelBufferGetWidthOfPlane(source, 1);
    size_t chromaHeight = CVPixelBufferGetHeightOfPlane(source, 1);
    if (width < 2 || height < 2 || chromaWidth < 1 || chromaHeight < 1) return NO;

    CGFloat zoom = (isfinite(cropZoomFactor) && cropZoomFactor > 1.0) ? cropZoomFactor : 1.0;
    size_t cropWidth = RLVZoomedCropLength(width, zoom);
    size_t cropHeight = RLVZoomedCropLength(height, zoom);
    if (zoom > 1.0) {
        cropWidth &= ~(size_t)1;
        cropHeight &= ~(size_t)1;
    }
    if (cropWidth < 2) cropWidth = 2;
    if (cropHeight < 2) cropHeight = 2;
    if (cropWidth > width) cropWidth = width & ~(size_t)1;
    if (cropHeight > height) cropHeight = height & ~(size_t)1;
    size_t cropChromaWidth = cropWidth / 2u;
    size_t cropChromaHeight = cropHeight / 2u;
    if (cropChromaWidth > chromaWidth) cropChromaWidth = chromaWidth;
    if (cropChromaHeight > chromaHeight) cropChromaHeight = chromaHeight;
    if (cropChromaWidth < 1 || cropChromaHeight < 1) return NO;
    size_t cropX = ((width - cropWidth) / 2u) & ~(size_t)1;
    size_t cropY = ((height - cropHeight) / 2u) & ~(size_t)1;
    size_t cropChromaX = (cropX / 2u);
    size_t cropChromaY = (cropY / 2u);
    if (cropChromaX + cropChromaWidth > chromaWidth) cropChromaX = chromaWidth - cropChromaWidth;
    if (cropChromaY + cropChromaHeight > chromaHeight) cropChromaY = chromaHeight - cropChromaHeight;

    int16_t matrix[9];
    int32_t postBias[3];
    if (!RLVFilterBuildYCbCrMatrix(filter, fullRange, matrix, postBias, RLVFilterFixedDivisor)) return NO;

    size_t sourceChromaPlaneSize = cropChromaWidth * cropChromaHeight;
    size_t scaledLumaSize = outputWidth * outputHeight;
    size_t offsetCb = RLVAlignScratchOffset(0);
    size_t offsetCr = RLVAlignScratchOffset(offsetCb + sourceChromaPlaneSize);
    size_t offsetY = RLVAlignScratchOffset(offsetCr + sourceChromaPlaneSize);
    // vImageMatrixMultiply_Planar8 requires every plane to share the same
    // dimensions, so upsample chroma to the full output size as well.
    size_t offsetScaledCb = RLVAlignScratchOffset(offsetY + scaledLumaSize);
    size_t offsetScaledCr = RLVAlignScratchOffset(offsetScaledCb + scaledLumaSize);
    size_t offsetR = RLVAlignScratchOffset(offsetScaledCr + scaledLumaSize);
    size_t offsetG = RLVAlignScratchOffset(offsetR + scaledLumaSize);
    size_t offsetB = RLVAlignScratchOffset(offsetG + scaledLumaSize);
    size_t totalScratch = RLVAlignScratchOffset(offsetB + scaledLumaSize);
    if (!RLVEnsureScratch(scratch, totalScratch)) return NO;
    uint8_t *scratchBytes = (uint8_t *)scratch->bytes;

    vImage_Buffer sourceChromaCb = { scratchBytes + offsetCb, cropChromaHeight, cropChromaWidth, cropChromaWidth };
    vImage_Buffer sourceChromaCr = { scratchBytes + offsetCr, cropChromaHeight, cropChromaWidth, cropChromaWidth };
    vImage_Buffer scaledY = { scratchBytes + offsetY, outputHeight, outputWidth, outputWidth };
    vImage_Buffer scaledCb = { scratchBytes + offsetScaledCb, outputHeight, outputWidth, outputWidth };
    vImage_Buffer scaledCr = { scratchBytes + offsetScaledCr, outputHeight, outputWidth, outputWidth };
    vImage_Buffer redPlane = { scratchBytes + offsetR, outputHeight, outputWidth, outputWidth };
    vImage_Buffer greenPlane = { scratchBytes + offsetG, outputHeight, outputWidth, outputWidth };
    vImage_Buffer bluePlane = { scratchBytes + offsetB, outputHeight, outputWidth, outputWidth };

    CVPixelBufferLockBaseAddress(source, kCVPixelBufferLock_ReadOnly);
    const uint8_t *lumaBase = (const uint8_t *)CVPixelBufferGetBaseAddressOfPlane(source, 0);
    const uint8_t *chromaBase = (const uint8_t *)CVPixelBufferGetBaseAddressOfPlane(source, 1);
    size_t lumaStride = CVPixelBufferGetBytesPerRowOfPlane(source, 0);
    size_t chromaStride = CVPixelBufferGetBytesPerRowOfPlane(source, 1);
    if (!lumaBase || !chromaBase) {
        CVPixelBufferUnlockBaseAddress(source, kCVPixelBufferLock_ReadOnly);
        return NO;
    }

    vImage_Error error = kvImageNoError;
    BOOL fullFrame = (cropX == 0 && cropY == 0 && cropWidth == width && cropHeight == height);
    BOOL sameSize = fullFrame && outputWidth == width && outputHeight == height;
    BOOL halfScale = fullFrame && outputWidth * 2u == width && outputHeight * 2u == height &&
        cropChromaWidth == outputWidth && cropChromaHeight == outputHeight;
    uint8_t *scaledYBytes = (uint8_t *)scaledY.data;
    uint8_t *scaledCbBytes = (uint8_t *)scaledCb.data;
    uint8_t *scaledCrBytes = (uint8_t *)scaledCr.data;
    if (halfScale) {
        // 2x2 box downsample luma; the half-resolution chroma plane already
        // matches the output plane size, so it only needs deinterleaving.
        for (size_t row = 0; row < outputHeight; row++) {
            const uint8_t *row0 = lumaBase + (row * 2u) * lumaStride;
            const uint8_t *row1 = row0 + lumaStride;
            uint8_t *destinationRow = scaledYBytes + row * outputWidth;
            for (size_t column = 0; column < outputWidth; column++) {
                size_t sourceColumn = column * 2u;
                destinationRow[column] = (uint8_t)((row0[sourceColumn] + row0[sourceColumn + 1u] +
                    row1[sourceColumn] + row1[sourceColumn + 1u] + 2u) >> 2);
            }
        }
        for (size_t row = 0; row < outputHeight; row++) {
            const uint8_t *sourceRow = chromaBase + (row * chromaStride);
            uint8_t *cbRow = scaledCbBytes + row * outputWidth;
            uint8_t *crRow = scaledCrBytes + row * outputWidth;
            for (size_t column = 0; column < outputWidth; column++) {
                cbRow[column] = sourceRow[column * 2u];
                crRow[column] = sourceRow[column * 2u + 1u];
            }
        }
    } else if (sameSize) {
        // Full-size output: copy luma rows and upsample chroma 2x by pixel
        // replication so every plane fed to vImage has output dimensions.
        for (size_t row = 0; row < outputHeight; row++) {
            memcpy(scaledYBytes + row * outputWidth, lumaBase + row * lumaStride, outputWidth);
        }
        for (size_t row = 0; row < outputHeight; row++) {
            const uint8_t *sourceRow = chromaBase + (row / 2u) * chromaStride;
            uint8_t *cbRow = scaledCbBytes + row * outputWidth;
            uint8_t *crRow = scaledCrBytes + row * outputWidth;
            for (size_t column = 0; column < outputWidth; column++) {
                size_t sourceColumn = (column / 2u) * 2u;
                cbRow[column] = sourceRow[sourceColumn];
                crRow[column] = sourceRow[sourceColumn + 1u];
            }
        }
    } else {
        const uint8_t *croppedChroma = chromaBase + cropChromaY * chromaStride + cropChromaX * 2u;
        const void *chromaChannels[2] = { (const void *)croppedChroma, (const void *)(croppedChroma + 1) };
        const vImage_Buffer *planarDestinations[2] = { &sourceChromaCb, &sourceChromaCr };
        error = vImageConvert_ChunkyToPlanar8(chromaChannels, planarDestinations, 2, 2,
                                               (vImagePixelCount)cropChromaWidth,
                                               (vImagePixelCount)cropChromaHeight,
                                               chromaStride, kvImageNoFlags);
        if (error == kvImageNoError) {
            vImage_Buffer sourceLuma = {
                (void *)(lumaBase + cropY * lumaStride + cropX),
                (vImagePixelCount)cropHeight, (vImagePixelCount)cropWidth, lumaStride
            };
            error = vImageScale_Planar8(&sourceLuma, &scaledY, NULL, kvImageNoFlags);
        }
        if (error == kvImageNoError) {
            error = vImageScale_Planar8(&sourceChromaCb, &scaledCb, NULL, kvImageNoFlags);
        }
        if (error == kvImageNoError) {
            error = vImageScale_Planar8(&sourceChromaCr, &scaledCr, NULL, kvImageNoFlags);
        }
    }
    CVPixelBufferUnlockBaseAddress(source, kCVPixelBufferLock_ReadOnly);
    if (error != kvImageNoError) return NO;

    const vImage_Buffer *planarSources[3] = { &scaledY, &scaledCb, &scaledCr };
    const vImage_Buffer *rgbDestinations[3] = { &redPlane, &greenPlane, &bluePlane };
    error = vImageMatrixMultiply_Planar8(planarSources, rgbDestinations, 3, 3,
                                          matrix, RLVFilterFixedDivisor, NULL, postBias, kvImageNoFlags);
    if (error != kvImageNoError) return NO;

    vImage_Buffer outputBuffer = { destination, (vImagePixelCount)outputHeight,
        (vImagePixelCount)outputWidth, destinationBytesPerRow };
    error = vImageConvert_Planar8ToBGRX8888(&bluePlane, &greenPlane, &redPlane, 255,
                                            &outputBuffer, kvImageNoFlags);
    return error == kvImageNoError;
}

BOOL RLVFilterApplyRGBA8888InPlace(uint8_t *pixels,
                                   size_t width,
                                   size_t height,
                                   size_t bytesPerRow,
                                   RLVCameraFilter filter)
{
    if (!pixels || width == 0 || height == 0) return NO;
    if (filter == RLVCameraFilterOriginal) return YES;
    int16_t matrix[16];
    int32_t postBias[4];
    if (!RLVFilterBuildRGBAMatrix(filter, matrix, postBias, RLVFilterFixedDivisor)) return NO;
    vImage_Buffer buffer = { pixels, (vImagePixelCount)height, (vImagePixelCount)width, bytesPerRow };
    return vImageMatrixMultiply_ARGB8888(&buffer, &buffer, matrix, RLVFilterFixedDivisor,
                                         NULL, postBias, kvImageNoFlags) == kvImageNoError;
}

BOOL RLVFilterApplyBGRA8888InPlace(uint8_t *pixels,
                                   size_t width,
                                   size_t height,
                                   size_t bytesPerRow,
                                   RLVCameraFilter filter,
                                   RLVFilterScratch *scratch)
{
    if (!pixels || !scratch || width == 0 || height == 0) return NO;
    if (bytesPerRow < width * 4u) return NO;
    if (filter == RLVCameraFilterOriginal) return YES;
    int16_t matrix[9];
    int32_t postBias[3];
    if (!RLVFilterBuildRGBMatrix(filter, matrix, postBias, RLVFilterFixedDivisor)) return NO;

    size_t planeSize = width * height;
    size_t offsetSourceR = RLVAlignScratchOffset(0);
    size_t offsetSourceG = RLVAlignScratchOffset(offsetSourceR + planeSize);
    size_t offsetSourceB = RLVAlignScratchOffset(offsetSourceG + planeSize);
    size_t offsetOutputR = RLVAlignScratchOffset(offsetSourceB + planeSize);
    size_t offsetOutputG = RLVAlignScratchOffset(offsetOutputR + planeSize);
    size_t offsetOutputB = RLVAlignScratchOffset(offsetOutputG + planeSize);
    size_t totalScratch = RLVAlignScratchOffset(offsetOutputB + planeSize);
    if (!RLVEnsureScratch(scratch, totalScratch)) return NO;
    uint8_t *scratchBytes = (uint8_t *)scratch->bytes;

    vImage_Buffer sourceR = { scratchBytes + offsetSourceR, (vImagePixelCount)height, (vImagePixelCount)width, width };
    vImage_Buffer sourceG = { scratchBytes + offsetSourceG, (vImagePixelCount)height, (vImagePixelCount)width, width };
    vImage_Buffer sourceB = { scratchBytes + offsetSourceB, (vImagePixelCount)height, (vImagePixelCount)width, width };
    vImage_Buffer outputR = { scratchBytes + offsetOutputR, (vImagePixelCount)height, (vImagePixelCount)width, width };
    vImage_Buffer outputG = { scratchBytes + offsetOutputG, (vImagePixelCount)height, (vImagePixelCount)width, width };
    vImage_Buffer outputB = { scratchBytes + offsetOutputB, (vImagePixelCount)height, (vImagePixelCount)width, width };

    // BGRA memory order is B,G,R,A; split the three color channels in R,G,B order.
    const void *chunkyChannels[3] = {
        (const void *)(pixels + 2), (const void *)(pixels + 1), (const void *)(pixels + 0)
    };
    const vImage_Buffer *planarDestinations[3] = { &sourceR, &sourceG, &sourceB };
    vImage_Error error = vImageConvert_ChunkyToPlanar8(chunkyChannels, planarDestinations, 3, 4u,
                                                        (vImagePixelCount)width, (vImagePixelCount)height,
                                                        bytesPerRow, kvImageNoFlags);
    if (error == kvImageNoError) {
        const vImage_Buffer *planarSources[3] = { &sourceR, &sourceG, &sourceB };
        const vImage_Buffer *filteredDestinations[3] = { &outputR, &outputG, &outputB };
        error = vImageMatrixMultiply_Planar8(planarSources, filteredDestinations, 3, 3,
                                              matrix, RLVFilterFixedDivisor, NULL, postBias, kvImageNoFlags);
    }
    if (error == kvImageNoError) {
        vImage_Buffer destination = { pixels, (vImagePixelCount)height, (vImagePixelCount)width, bytesPerRow };
        error = vImageConvert_Planar8ToBGRX8888(&outputB, &outputG, &outputR, 255,
                                                &destination, kvImageNoFlags);
    }
    return error == kvImageNoError;
}

NSData *RLVFilterJPEGDataPreservingMetadata(NSData *jpegData, RLVCameraFilter filter)
{
    if (!jpegData.length) return nil;
    if (filter == RLVCameraFilterOriginal) return jpegData;
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)jpegData, NULL);
    if (!source) return nil;
    CGImageRef image = CGImageSourceCreateImageAtIndex(source, 0, NULL);
    CFDictionaryRef properties = CGImageSourceCopyPropertiesAtIndex(source, 0, NULL);
    CFRelease(source);
    if (!image) {
        if (properties) CFRelease(properties);
        return nil;
    }
    size_t width = CGImageGetWidth(image);
    size_t height = CGImageGetHeight(image);
    size_t bytesPerRow = width * 4u;
    uint8_t *pixels = width && height ? (uint8_t *)malloc(bytesPerRow * height) : NULL;
    CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = pixels ? CGBitmapContextCreate(pixels, width, height, 8, bytesPerRow,
        colorSpace, kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big) : NULL;
    CGColorSpaceRelease(colorSpace);
    if (!context) {
        if (pixels) free(pixels);
        if (properties) CFRelease(properties);
        CGImageRelease(image);
        return nil;
    }
    CGContextDrawImage(context, CGRectMake(0.0, 0.0, (CGFloat)width, (CGFloat)height), image);
    CGImageRelease(image);

    BOOL applied = RLVFilterApplyRGBA8888InPlace(pixels, width, height, bytesPerRow, filter);
    CGImageRef filteredImage = applied ? CGBitmapContextCreateImage(context) : NULL;
    CGContextRelease(context);
    free(pixels);
    if (!filteredImage) {
        if (properties) CFRelease(properties);
        return nil;
    }

    NSMutableData *data = [NSMutableData data];
    CGImageDestinationRef destination = CGImageDestinationCreateWithData(
        (__bridge CFMutableDataRef)data, CFSTR("public.jpeg"), 1, NULL);
    if (!destination) {
        if (properties) CFRelease(properties);
        CGImageRelease(filteredImage);
        return nil;
    }
    NSMutableDictionary *outputProperties = [NSMutableDictionary dictionary];
    if (properties) {
        [outputProperties addEntriesFromDictionary:(__bridge NSDictionary *)properties];
        CFRelease(properties);
    }
    [outputProperties setObject:@(0.9) forKey:(id)kCGImageDestinationLossyCompressionQuality];
    CGImageDestinationAddImage(destination, filteredImage, (__bridge CFDictionaryRef)outputProperties);
    BOOL finalized = CGImageDestinationFinalize(destination);
    CFRelease(destination);
    CGImageRelease(filteredImage);
    return finalized ? [NSData dataWithData:data] : nil;
}