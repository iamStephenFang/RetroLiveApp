#import "RLVFilterPipeline.h"
#import <ImageIO/ImageIO.h>

#if RLV_CLASSIC
#import <dispatch/dispatch.h>

CIImage *RLVFilteredImage(CIImage *image, RLVCameraFilter filter)
{
    if (!image || filter == RLVCameraFilterOriginal) return image;
    NSString *name = RLVCameraFilterEffectName(filter);
    if (!name) return nil;
    // CIFilter is mutable. Each graph gets its own instance, even when the
    // preview, writer and full-resolution still are using the same effect.
    CIFilter *effect = [CIFilter filterWithName:name];
    [effect setValue:image forKey:kCIInputImageKey];
    return effect.outputImage;
}

CIContext *RLVFilterImageContext(void)
{
    // An 8 MP still can exceed the GPU texture limit on iOS 7 hardware.
    static CIContext *context;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        context = [CIContext contextWithOptions:@{ kCIContextUseSoftwareRenderer: @YES }];
    });
    return context;
}

CGImageRef RLVCreateFilteredImage(CGImageRef image, RLVCameraFilter filter)
{
    if (!image) return NULL;
    if (filter == RLVCameraFilterOriginal) return CGImageRetain(image);
    CIImage *input = [CIImage imageWithCGImage:image];
    CIImage *output = RLVFilteredImage(input, filter);
    return output ? [RLVFilterImageContext() createCGImage:output fromRect:input.extent] : NULL;
}

BOOL RLVRenderFilteredFrame(CVPixelBufferRef source, CVPixelBufferRef destination, RLVCameraFilter filter)
{
    if (!source || !destination ||
        CVPixelBufferGetWidth(source) != CVPixelBufferGetWidth(destination) ||
        CVPixelBufferGetHeight(source) != CVPixelBufferGetHeight(destination) ||
        CVPixelBufferGetPixelFormatType(destination) != kCVPixelFormatType_32BGRA) return NO;
    // CIContext is thread-safe. Keep the video context separate from the
    // preview drawable and the full-resolution photo renderer.
    static CIContext *context;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        context = [CIContext contextWithOptions:nil];
    });
    @autoreleasepool {
        CIImage *input = [CIImage imageWithCVPixelBuffer:source];
        CIImage *output = RLVFilteredImage(input, filter);
        if (!context || !output) return NO;
        [context render:output toCVPixelBuffer:destination];
        return YES;
    }
}
#else
#import "RLVZoomMath.h"
#import <Accelerate/Accelerate.h>
#import <math.h>
#import <stdlib.h>
#import <dispatch/dispatch.h>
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

static int32_t RLVFilterLUTY[2][6][3][256];
static int32_t RLVFilterLUTCb[2][6][3][256];
static int32_t RLVFilterLUTCr[2][6][3][256];
static int32_t RLVFilterLUTBias[2][6][3];

static void RLVFilterBuildLUTCache(void)
{
    for (int range = 0; range < 2; range++) {
        for (int filterIndex = 0; filterIndex < 6; filterIndex++) {
            int16_t matrix[9];
            int32_t postBias[3];
            if (!RLVFilterBuildYCbCrMatrix((RLVCameraFilter)filterIndex, range == 1,
                                           matrix, postBias, RLVFilterFixedDivisor)) continue;
            for (int channel = 0; channel < 3; channel++) {
                RLVFilterLUTBias[range][filterIndex][channel] = postBias[channel];
                for (int value = 0; value < 256; value++) {
                    RLVFilterLUTY[range][filterIndex][channel][value] =
                        (int32_t)matrix[0 * 3 + channel] * value;
                    RLVFilterLUTCb[range][filterIndex][channel][value] =
                        (int32_t)matrix[1 * 3 + channel] * value;
                    RLVFilterLUTCr[range][filterIndex][channel][value] =
                        (int32_t)matrix[2 * 3 + channel] * value;
                }
            }
        }
    }
}

static void RLVFilterEnsureLUTCache(void)
{
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        RLVFilterBuildLUTCache();
    });
}

static inline uint8_t RLVFilterLUTClamp(int32_t sum)
{
    int32_t value = sum >> 10;
    if (value < 0) return 0;
    if (value > 255) return 255;
    return (uint8_t)value;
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

    RLVFilterEnsureLUTCache();
    CVPixelBufferLockBaseAddress(source, kCVPixelBufferLock_ReadOnly);
    const uint8_t *lumaBase = (const uint8_t *)CVPixelBufferGetBaseAddressOfPlane(source, 0);
    const uint8_t *chromaBase = (const uint8_t *)CVPixelBufferGetBaseAddressOfPlane(source, 1);
    size_t lumaStride = CVPixelBufferGetBytesPerRowOfPlane(source, 0);
    size_t chromaStride = CVPixelBufferGetBytesPerRowOfPlane(source, 1);
    if (!lumaBase || !chromaBase) {
        CVPixelBufferUnlockBaseAddress(source, kCVPixelBufferLock_ReadOnly);
        return NO;
    }

    BOOL fullFrame = (cropX == 0 && cropY == 0 && cropWidth == width && cropHeight == height);
    BOOL sameSize = fullFrame && outputWidth == width && outputHeight == height;
    BOOL halfScale = fullFrame && outputWidth * 2u == width && outputHeight * 2u == height &&
        cropChromaWidth == outputWidth && cropChromaHeight == outputHeight;
    size_t boxFactor = 0;
    if (fullFrame && !sameSize && !halfScale &&
        outputWidth < width && outputHeight < height &&
        width % outputWidth == 0 && height % outputHeight == 0) {
        size_t candidate = width / outputWidth;
        if (candidate >= 4 && candidate <= 8 && (candidate & 1u) == 0 &&
            height / outputHeight == candidate &&
            cropChromaWidth == outputWidth * (candidate / 2u) &&
            cropChromaHeight == outputHeight * (candidate / 2u)) {
            boxFactor = candidate;
        }
    }

    BOOL canSampleDownscale = outputWidth <= cropWidth && outputHeight <= cropHeight &&
        outputWidth <= 512 && outputHeight <= 512 && width <= 65535 && height <= 65535;
    if (sameSize || halfScale || boxFactor > 0 || canSampleDownscale) {
        // Lookup-table YCbCr -> filtered BGRX: a 3x3 matrix plus bias becomes
        // nine table reads and adds per pixel, avoiding planar scratch buffers
        // and two extra vImage passes on the 4S.
        int rangeIndex = fullRange ? 1 : 0;
        int filterIndex = (int)filter;
        const int32_t *yR = RLVFilterLUTY[rangeIndex][filterIndex][0];
        const int32_t *yG = RLVFilterLUTY[rangeIndex][filterIndex][1];
        const int32_t *yB = RLVFilterLUTY[rangeIndex][filterIndex][2];
        const int32_t *cbR = RLVFilterLUTCb[rangeIndex][filterIndex][0];
        const int32_t *cbG = RLVFilterLUTCb[rangeIndex][filterIndex][1];
        const int32_t *cbB = RLVFilterLUTCb[rangeIndex][filterIndex][2];
        const int32_t *crR = RLVFilterLUTCr[rangeIndex][filterIndex][0];
        const int32_t *crG = RLVFilterLUTCr[rangeIndex][filterIndex][1];
        const int32_t *crB = RLVFilterLUTCr[rangeIndex][filterIndex][2];
        int32_t biasR = RLVFilterLUTBias[rangeIndex][filterIndex][0];
        int32_t biasG = RLVFilterLUTBias[rangeIndex][filterIndex][1];
        int32_t biasB = RLVFilterLUTBias[rangeIndex][filterIndex][2];
        if (sameSize || halfScale) {
            for (size_t row = 0; row < outputHeight; row++) {
                const uint8_t *sourceLuma = NULL;
                const uint8_t *sourceLuma1 = NULL;
                const uint8_t *sourceChroma = chromaBase + (sameSize ? row / 2u : row) * chromaStride;
                if (sameSize) {
                    sourceLuma = lumaBase + row * lumaStride;
                } else {
                    sourceLuma = lumaBase + (row * 2u) * lumaStride;
                    sourceLuma1 = sourceLuma + lumaStride;
                }
                uint8_t *destinationRow = destination + row * destinationBytesPerRow;
                for (size_t column = 0; column < outputWidth; column++) {
                    int32_t y;
                    if (sameSize) {
                        y = sourceLuma[column];
                    } else {
                        size_t sourceColumn = column * 2u;
                        y = (sourceLuma[sourceColumn] + sourceLuma[sourceColumn + 1u] +
                             sourceLuma1[sourceColumn] + sourceLuma1[sourceColumn + 1u] + 2u) >> 2;
                    }
                    size_t chromaColumn = sameSize ? (column / 2u) * 2u : column * 2u;
                    int32_t cb = sourceChroma[chromaColumn];
                    int32_t cr = sourceChroma[chromaColumn + 1u];
                    uint32_t packed = 0xFF000000u |
                        ((uint32_t)RLVFilterLUTClamp(yR[y] + cbR[cb] + crR[cr] + biasR) << 16) |
                        ((uint32_t)RLVFilterLUTClamp(yG[y] + cbG[cb] + crG[cr] + biasG) << 8) |
                        (uint32_t)RLVFilterLUTClamp(yB[y] + cbB[cb] + crB[cr] + biasB);
                    *(uint32_t *)(destinationRow + column * 4u) = packed;
                }
            }
        } else if (boxFactor > 0) {
            // 4x, 6x, or 8x full-frame downsample (for example 720p/1080p
            // sensor presets): average each output cell and reuse the LUT.
            size_t factor = boxFactor;
            size_t chromaFactor = factor / 2u;
            uint32_t lumaCount = (uint32_t)(factor * factor);
            uint32_t chromaCount = (uint32_t)(chromaFactor * chromaFactor);
            uint32_t lumaInv = (65536u + lumaCount / 2u) / lumaCount;
            uint32_t chromaInv = (65536u + chromaCount / 2u) / chromaCount;
            for (size_t row = 0; row < outputHeight; row++) {
                const uint8_t *lumaStart = lumaBase + row * factor * lumaStride;
                const uint8_t *chromaStart = chromaBase + row * chromaFactor * chromaStride;
                uint8_t *destinationRow = destination + row * destinationBytesPerRow;
                for (size_t column = 0; column < outputWidth; column++) {
                    uint32_t lumaSum = 0;
                    size_t lumaColumnStart = column * factor;
                    for (size_t yIndex = 0; yIndex < factor; yIndex++) {
                        const uint8_t *lumaRow = lumaStart + yIndex * lumaStride + lumaColumnStart;
                        for (size_t xIndex = 0; xIndex < factor; xIndex++) {
                            lumaSum += lumaRow[xIndex];
                        }
                    }
                    uint32_t cbSum = 0;
                    uint32_t crSum = 0;
                    size_t chromaColumnStart = column * chromaFactor * 2u;
                    for (size_t yIndex = 0; yIndex < chromaFactor; yIndex++) {
                        const uint8_t *chromaRow = chromaStart + yIndex * chromaStride + chromaColumnStart;
                        for (size_t xIndex = 0; xIndex < chromaFactor; xIndex++) {
                            cbSum += chromaRow[xIndex * 2u];
                            crSum += chromaRow[xIndex * 2u + 1u];
                        }
                    }
                    int32_t y = (int32_t)((lumaSum * lumaInv + 32768u) >> 16);
                    int32_t cb = (int32_t)((cbSum * chromaInv + 32768u) >> 16);
                    int32_t cr = (int32_t)((crSum * chromaInv + 32768u) >> 16);
                    uint32_t packed = 0xFF000000u |
                        ((uint32_t)RLVFilterLUTClamp(yR[y] + cbR[cb] + crR[cr] + biasR) << 16) |
                        ((uint32_t)RLVFilterLUTClamp(yG[y] + cbG[cb] + crG[cr] + biasG) << 8) |
                        (uint32_t)RLVFilterLUTClamp(yB[y] + cbB[cb] + crB[cr] + biasB);
                    *(uint32_t *)(destinationRow + column * 4u) = packed;
                }
            }
        } else {
            // Any remaining downscale (non-integer sensor ratios or software
            // zoom crops): sample a 2x2 cell for luma and chroma, still through
            // the cached lookup table and without vImage work buffers.
            uint16_t lx0[512], lx1[512], cx0[512], cx1[512];
            uint16_t ly0[512], ly1[512], cy0[512], cy1[512];
            for (size_t column = 0; column < outputWidth; column++) {
                size_t l0 = cropX + (column * cropWidth) / outputWidth;
                size_t l1q = ((column + 1u) * cropWidth) / outputWidth;
                size_t l1 = l1q > 0 ? l1q - 1u : 0;
                l0 = MIN(l0, cropX + cropWidth - 1u);
                l1 = MIN(MAX(l1, l0 - cropX), cropX + cropWidth - 1u);
                if (l1 < l0) l1 = l0;
                lx0[column] = (uint16_t)l0;
                lx1[column] = (uint16_t)l1;
                size_t c0 = (column * cropChromaWidth) / outputWidth;
                size_t c1q = ((column + 1u) * cropChromaWidth) / outputWidth;
                size_t c1 = c1q > 0 ? c1q - 1u : 0;
                if (c1 < c0) c1 = c0;
                if (c1 >= cropChromaWidth) c1 = cropChromaWidth - 1u;
                cx0[column] = (uint16_t)(cropChromaX + c0);
                cx1[column] = (uint16_t)(cropChromaX + c1);
            }
            for (size_t row = 0; row < outputHeight; row++) {
                size_t l0 = cropY + (row * cropHeight) / outputHeight;
                size_t l1q = ((row + 1u) * cropHeight) / outputHeight;
                size_t l1 = l1q > 0 ? l1q - 1u : 0;
                if (l1 < l0 - cropY) l1 = l0 - cropY;
                if (l1 >= cropY + cropHeight) l1 = cropY + cropHeight - 1u;
                ly0[row] = (uint16_t)l0;
                ly1[row] = (uint16_t)l1;
                size_t c0 = (row * cropChromaHeight) / outputHeight;
                size_t c1q = ((row + 1u) * cropChromaHeight) / outputHeight;
                size_t c1 = c1q > 0 ? c1q - 1u : 0;
                if (c1 < c0) c1 = c0;
                if (c1 >= cropChromaHeight) c1 = cropChromaHeight - 1u;
                cy0[row] = (uint16_t)(cropChromaY + c0);
                cy1[row] = (uint16_t)(cropChromaY + c1);
            }
            for (size_t row = 0; row < outputHeight; row++) {
                const uint8_t *lumaRow0 = lumaBase + (size_t)ly0[row] * lumaStride;
                const uint8_t *lumaRow1 = lumaBase + (size_t)ly1[row] * lumaStride;
                const uint8_t *chromaRow0 = chromaBase + (size_t)cy0[row] * chromaStride;
                const uint8_t *chromaRow1 = chromaBase + (size_t)cy1[row] * chromaStride;
                uint8_t *destinationRow = destination + row * destinationBytesPerRow;
                for (size_t column = 0; column < outputWidth; column++) {
                    size_t xa = lx0[column];
                    size_t xb = lx1[column];
                    int32_t y = ((int32_t)lumaRow0[xa] + lumaRow0[xb] +
                                 lumaRow1[xa] + lumaRow1[xb] + 2) >> 2;
                    size_t cxa = (size_t)cx0[column] * 2u;
                    size_t cxb = (size_t)cx1[column] * 2u;
                    int32_t cb = ((int32_t)chromaRow0[cxa] + chromaRow0[cxb] +
                                  chromaRow1[cxa] + chromaRow1[cxb] + 2) >> 2;
                    int32_t cr = ((int32_t)chromaRow0[cxa + 1u] + chromaRow0[cxb + 1u] +
                                  chromaRow1[cxa + 1u] + chromaRow1[cxb + 1u] + 2) >> 2;
                    uint32_t packed = 0xFF000000u |
                        ((uint32_t)RLVFilterLUTClamp(yR[y] + cbR[cb] + crR[cr] + biasR) << 16) |
                        ((uint32_t)RLVFilterLUTClamp(yG[y] + cbG[cb] + crG[cr] + biasG) << 8) |
                        (uint32_t)RLVFilterLUTClamp(yB[y] + cbB[cb] + crB[cr] + biasB);
                    *(uint32_t *)(destinationRow + column * 4u) = packed;
                }
            }
        }
        CVPixelBufferUnlockBaseAddress(source, kCVPixelBufferLock_ReadOnly);
        return YES;
    }

    int16_t matrix[9];
    int32_t postBias[3];
    if (!RLVFilterBuildYCbCrMatrix(filter, fullRange, matrix, postBias, RLVFilterFixedDivisor)) {
        CVPixelBufferUnlockBaseAddress(source, kCVPixelBufferLock_ReadOnly);
        return NO;
    }

    size_t sourceChromaPlaneSize = cropChromaWidth * cropChromaHeight;
    size_t scaledLumaSize = outputWidth * outputHeight;
    size_t offsetCb = RLVAlignScratchOffset(0);
    size_t offsetCr = RLVAlignScratchOffset(offsetCb + sourceChromaPlaneSize);
    size_t offsetY = RLVAlignScratchOffset(offsetCr + sourceChromaPlaneSize);
    size_t offsetScaledCb = RLVAlignScratchOffset(offsetY + scaledLumaSize);
    size_t offsetScaledCr = RLVAlignScratchOffset(offsetScaledCb + scaledLumaSize);
    size_t offsetR = RLVAlignScratchOffset(offsetScaledCr + scaledLumaSize);
    size_t offsetG = RLVAlignScratchOffset(offsetR + scaledLumaSize);
    size_t offsetB = RLVAlignScratchOffset(offsetG + scaledLumaSize);
    size_t totalScratch = RLVAlignScratchOffset(offsetB + scaledLumaSize);
    if (!RLVEnsureScratch(scratch, totalScratch)) {
        CVPixelBufferUnlockBaseAddress(source, kCVPixelBufferLock_ReadOnly);
        return NO;
    }
    uint8_t *scratchBytes = (uint8_t *)scratch->bytes;
    vImage_Buffer sourceChromaCb = { scratchBytes + offsetCb, cropChromaHeight, cropChromaWidth, cropChromaWidth };
    vImage_Buffer sourceChromaCr = { scratchBytes + offsetCr, cropChromaHeight, cropChromaWidth, cropChromaWidth };
    vImage_Buffer scaledY = { scratchBytes + offsetY, outputHeight, outputWidth, outputWidth };
    vImage_Buffer scaledCb = { scratchBytes + offsetScaledCb, outputHeight, outputWidth, outputWidth };
    vImage_Buffer scaledCr = { scratchBytes + offsetScaledCr, outputHeight, outputWidth, outputWidth };
    vImage_Buffer redPlane = { scratchBytes + offsetR, outputHeight, outputWidth, outputWidth };
    vImage_Buffer greenPlane = { scratchBytes + offsetG, outputHeight, outputWidth, outputWidth };
    vImage_Buffer bluePlane = { scratchBytes + offsetB, outputHeight, outputWidth, outputWidth };

    const uint8_t *croppedChroma = chromaBase + cropChromaY * chromaStride + cropChromaX * 2u;
    const void *chromaChannels[2] = { (const void *)croppedChroma, (const void *)(croppedChroma + 1) };
    const vImage_Buffer *planarDestinations[2] = { &sourceChromaCb, &sourceChromaCr };
    vImage_Error error = vImageConvert_ChunkyToPlanar8(chromaChannels, planarDestinations, 2, 2,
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
#endif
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
#if RLV_CLASSIC
    CGImageRef filteredImage = RLVCreateFilteredImage(image, filter);
    CGImageRelease(image);
#else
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
#endif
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