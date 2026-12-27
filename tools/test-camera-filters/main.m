#import "RLVCameraFilter.h"
#import "RLVFilterPipeline.h"
#import <Foundation/Foundation.h>
#import <CoreVideo/CoreVideo.h>
#import <math.h>

static void RLVFail(NSString *message)
{
    NSLog(@"FAIL %@", message);
    exit(1);
}

static void RLVAssertClose(double actual, double expected, double tolerance, NSString *name)
{
    if (!isfinite(actual) || fabs(actual - expected) > tolerance) {
        RLVFail([NSString stringWithFormat:@"%@: expected %.2f, got %.2f", name, expected, actual]);
    }
}

static void RLVReferenceRGBFromYCbCr(const double input[3], BOOL fullRange, double output[3])
{
    double y = input[0];
    double cb = input[1] - 128.0;
    double cr = input[2] - 128.0;
    if (fullRange) {
        output[0] = y + 1.402 * cr;
        output[1] = y - 0.344136 * cb - 0.714136 * cr;
        output[2] = y + 1.772 * cb;
    } else {
        double luma = (y - 16.0) * 255.0 / 219.0;
        double chroma = 255.0 / 224.0;
        output[0] = luma + 1.402 * chroma * cr;
        output[1] = luma - (0.344136 * cb + 0.714136 * cr) * chroma;
        output[2] = luma + 1.772 * chroma * cb;
    }
}

static double RLVClampByte(double value)
{
    if (value < 0.0) return 0.0;
    if (value > 255.0) return 255.0;
    return floor(value + 0.5);
}

static int RLVApplyFixedMatrix(const int16_t *matrix, const int32_t *postBias,
                               int inputs, int outputs, int32_t divisor,
                               const double *input, double *output)
{
    for (int row = 0; row < outputs; row++) {
        long sum = postBias[row];
        for (int column = 0; column < inputs; column++) {
            // vImage matrix layout is [source * outputs + destination].
            sum += (long)matrix[column * outputs + row] * (long)lround(input[column]);
        }
        double value = (double)sum / (double)divisor;
        output[row] = RLVClampByte(value);
    }
    return 0;
}

int main(void)
{
    @autoreleasepool {
        NSCAssert(RLVCameraFilterIsValid(RLVCameraFilterOriginal), @"original valid");
        NSCAssert(RLVCameraFilterIsValid(RLVCameraFilterVivid), @"vivid valid");
        NSCAssert(!RLVCameraFilterIsValid((RLVCameraFilter)-1), @"negative invalid");
        NSCAssert(!RLVCameraFilterIsValid((RLVCameraFilter)99), @"too large invalid");
        if (RLVCameraFilterCount() != 6) RLVFail(@"filter count must be 6");

        for (NSUInteger step = 0; step < RLVCameraFilterCount(); step++) {
            RLVCameraFilter filter = (RLVCameraFilter)step;
            NSString *identifier = RLVCameraFilterIdentifier(filter);
            if (RLVCameraFilterFromIdentifier(identifier) != filter) {
                RLVFail([NSString stringWithFormat:@"identifier round trip %@", identifier]);
            }
            NSString *localizedName = RLVCameraFilterLocalizedName(filter);
            if (!localizedName.length) RLVFail(@"missing localized filter name");
        }
        if (RLVCameraFilterFromIdentifier(nil) != RLVCameraFilterOriginal) RLVFail(@"nil identifier falls back");
        if (RLVCameraFilterFromIdentifier(@"unknown") != RLVCameraFilterOriginal) RLVFail(@"unknown identifier falls back");
        if (RLVCameraFilterFromIdentifier(@"") != RLVCameraFilterOriginal) RLVFail(@"empty identifier falls back");
        if (![RLVCameraFilterIdentifier((RLVCameraFilter)99) isEqualToString:@"original"]) RLVFail(@"invalid identifier falls back");

        RLVFilterColorTransform identity = RLVFilterColorTransformForFilter(RLVCameraFilterOriginal);
        for (int row = 0; row < 3; row++) {
            for (int column = 0; column < 3; column++) {
                RLVAssertClose(identity.matrix[row][column], row == column ? 1.0 : 0.0, 1e-9, @"identity matrix");
            }
            RLVAssertClose(identity.bias[row], 0.0, 1e-9, @"identity bias");
        }

        double midGray[3] = { 128.0, 128.0, 128.0 };
        uint8_t mono[3], sepia[3], warm[3], cool[3];
        RLVFilterApplyRGB(RLVCameraFilterMono, midGray, mono);
        RLVFilterApplyRGB(RLVCameraFilterSepia, midGray, sepia);
        RLVFilterApplyRGB(RLVCameraFilterWarm, midGray, warm);
        RLVFilterApplyRGB(RLVCameraFilterCool, midGray, cool);
        if (!(mono[0] == mono[1] && mono[1] == mono[2])) RLVFail(@"mono must desaturate");
        if (!(sepia[0] > sepia[1] && sepia[1] > sepia[2])) RLVFail(@"sepia must warm gray");
        if (!(warm[0] > warm[1] && warm[1] > warm[2])) RLVFail(@"warm must warm gray");
        if (!(cool[2] > cool[1] && cool[1] > cool[0])) RLVFail(@"cool must cool gray");

        double saturated[3] = { 210.0, 90.0, 70.0 };
        uint8_t originalSaturated[3], vividSaturated[3];
        RLVFilterApplyRGB(RLVCameraFilterOriginal, saturated, originalSaturated);
        RLVFilterApplyRGB(RLVCameraFilterVivid, saturated, vividSaturated);
        int beforeSpread = abs((int)originalSaturated[0] - (int)originalSaturated[2]);
        int afterSpread = abs((int)vividSaturated[0] - (int)vividSaturated[2]);
        if (!(afterSpread > beforeSpread)) RLVFail(@"vivid must increase saturation");

        double extremes[4][3] = { {0,0,0}, {255,255,255}, {300,-20,128}, {1,254,64} };
        for (RLVCameraFilter sampleFilter = RLVCameraFilterOriginal;
             sampleFilter <= RLVCameraFilterVivid; sampleFilter++) {
            for (int index = 0; index < 4; index++) {
                uint8_t out[3];
                RLVFilterApplyRGB(sampleFilter, extremes[index], out);
                for (int channel = 0; channel < 3; channel++) {
                    if (out[channel] > 255) RLVFail(@"channel overflow");
                }
            }
        }

        double yccSamples[6][3] = {
            {16, 128, 128}, {235, 128, 128}, {128, 128, 128},
            {81, 90, 240}, {145, 54, 34}, {41, 240, 110}
        };
        int checks = 0;
        for (RLVCameraFilter sampleFilter = RLVCameraFilterOriginal;
             sampleFilter <= RLVCameraFilterVivid; sampleFilter++) {
            for (int rangeIndex = 0; rangeIndex < 2; rangeIndex++) {
                BOOL fullRange = rangeIndex == 1;
                int16_t matrix[9];
                int32_t postBias[3];
                if (!RLVFilterBuildYCbCrMatrix(sampleFilter, fullRange, matrix, postBias, 1024)) {
                    RLVFail(@"YCbCr matrix build failed");
                }
                for (int sampleIndex = 0; sampleIndex < 6; sampleIndex++) {
                    double rgb[3];
                    RLVReferenceRGBFromYCbCr(yccSamples[sampleIndex], fullRange, rgb);
                    if (fullRange == NO) {
                        /* Clamp the conversion result before applying the look. */
                        for (int channel = 0; channel < 3; channel++) {
                            rgb[channel] = RLVClampByte(rgb[channel]);
                        }
                    }
                    double expectedRGB[3] = { fmin(255.0, fmax(0.0, rgb[0])),
                        fmin(255.0, fmax(0.0, rgb[1])), fmin(255.0, fmax(0.0, rgb[2])) };
                    uint8_t expected[3];
                    RLVFilterApplyRGB(sampleFilter, expectedRGB, expected);
                    double fixedOutput[3];
                    RLVApplyFixedMatrix(matrix, postBias, 3, 3, 1024, yccSamples[sampleIndex], fixedOutput);
                    for (int channel = 0; channel < 3; channel++) {
                        RLVAssertClose(fixedOutput[channel], expected[channel], 2.0,
                            [NSString stringWithFormat:@"YCbCr fixed matrix filter %@ range %d sample %d channel %d",
                             RLVCameraFilterIdentifier(sampleFilter), rangeIndex, sampleIndex, channel]);
                        checks++;
                    }
                }
            }

            int16_t rgbMatrix[9];
            int32_t rgbBias[3];
            if (!RLVFilterBuildRGBMatrix(sampleFilter, rgbMatrix, rgbBias, 1024)) {
                RLVFail(@"RGB matrix build failed");
            }
            double rgbInput[3] = { 180, 90, 210 };
            uint8_t rgbReference[3];
            RLVFilterApplyRGB(sampleFilter, rgbInput, rgbReference);
            double rgbFixed[3];
            RLVApplyFixedMatrix(rgbMatrix, rgbBias, 3, 3, 1024, rgbInput, rgbFixed);
            for (int channel = 0; channel < 3; channel++) {
                RLVAssertClose(rgbFixed[channel], rgbReference[channel], 2.0, @"RGB matrix parity");
                checks++;
            }

            int16_t rgbaMatrix[16];
            int32_t rgbaBias[4];
            if (!RLVFilterBuildRGBAMatrix(sampleFilter, rgbaMatrix, rgbaBias, 1024)) {
                RLVFail(@"RGBA matrix build failed");
            }
            double rgbaInput[4] = { 180, 90, 210, 255 };
            uint8_t rgReference[3];
            RLVFilterApplyRGB(sampleFilter, rgbaInput, rgReference);
            double rgbaFixed[4];
            RLVApplyFixedMatrix(rgbaMatrix, rgbaBias, 4, 4, 1024, rgbaInput, rgbaFixed);
            for (int channel = 0; channel < 3; channel++) {
                RLVAssertClose(rgbaFixed[channel], rgReference[channel], 2.0, @"RGBA matrix parity");
            }
            RLVAssertClose(rgbaFixed[3], 255.0, 0.01, @"RGBA alpha preserved");
        }
        const size_t pixelWidth = 3;
        const size_t pixelHeight = 2;
        const size_t pixelStride = pixelWidth * 4;
        uint8_t sourceBGRA[24] = {
            10, 40, 200, 17,   255, 255, 255, 255,   0, 0, 0, 0,
            128, 128, 128, 255,  30, 180, 60, 255,   220, 50, 20, 255
        };
        uint8_t sourceRGBA[24] = {
            200, 40, 10, 17,   255, 255, 255, 255,   0, 0, 0, 0,
            128, 128, 128, 255,  60, 180, 30, 255,   20, 50, 220, 255
        };
        for (RLVCameraFilter sampleFilter = RLVCameraFilterOriginal;
             sampleFilter <= RLVCameraFilterVivid; sampleFilter++) {
            uint8_t pixels[24];
            memcpy(pixels, sourceBGRA, sizeof(pixels));
            RLVFilterScratch scratch = { NULL, 0 };
            if (!RLVFilterApplyBGRA8888InPlace(pixels, pixelWidth, pixelHeight, pixelStride,
                                               sampleFilter, &scratch)) {
                RLVFail(@"BGRA in-place filter failed");
            }
            RLVFilterScratchReset(&scratch);
            for (size_t pixel = 0; pixel < pixelWidth * pixelHeight; pixel++) {
                uint8_t *src = sourceBGRA + pixel * 4;
                double rgb[3] = { src[2], src[1], src[0] };
                uint8_t expected[3];
                RLVFilterApplyRGB(sampleFilter, rgb, expected);
                uint8_t *out = pixels + pixel * 4;
                if (fabs((double)out[2] - (double)expected[0]) > 2.0 ||
                    fabs((double)out[1] - (double)expected[1]) > 2.0 ||
                    fabs((double)out[0] - (double)expected[2]) > 2.0) {
                    RLVFail([NSString stringWithFormat:@"BGRA pixel %zu filter %@ src %d,%d,%d,%d out %d,%d,%d,%d expected %d,%d,%d",
                        pixel, RLVCameraFilterIdentifier(sampleFilter), src[0], src[1], src[2], src[3],
                        out[0], out[1], out[2], out[3], expected[2], expected[1], expected[0]]);
                }
                if (sampleFilter != RLVCameraFilterOriginal) RLVAssertClose(out[3], 255.0, 0.01, @"BGRA opaque alpha");
                checks++;
            }

            memcpy(pixels, sourceRGBA, sizeof(pixels));
            if (!RLVFilterApplyRGBA8888InPlace(pixels, pixelWidth, pixelHeight, pixelStride,
                                               sampleFilter)) {
                RLVFail(@"RGBA in-place filter failed");
            }
            for (size_t pixel = 0; pixel < pixelWidth * pixelHeight; pixel++) {
                uint8_t *src = sourceRGBA + pixel * 4;
                double rgb[3] = { src[0], src[1], src[2] };
                uint8_t expected[3];
                RLVFilterApplyRGB(sampleFilter, rgb, expected);
                uint8_t *out = pixels + pixel * 4;
                if (fabs((double)out[0] - (double)expected[0]) > 2.0 ||
                    fabs((double)out[1] - (double)expected[1]) > 2.0 ||
                    fabs((double)out[2] - (double)expected[2]) > 2.0) {
                    RLVFail([NSString stringWithFormat:@"RGBA pixel %zu filter %@ src %d,%d,%d,%d out %d,%d,%d,%d expected %d,%d,%d",
                        pixel, RLVCameraFilterIdentifier(sampleFilter), src[0], src[1], src[2], src[3],
                        out[0], out[1], out[2], out[3], expected[0], expected[1], expected[2]]);
                }
                if (fabs((double)out[3] - (double)src[3]) > 1.0) {
                    RLVFail([NSString stringWithFormat:@"RGBA alpha %d filter %@ changed to %d",
                        src[3], RLVCameraFilterIdentifier(sampleFilter), out[3]]);
                }
                checks++;
            }
        }
        CVPixelBufferRef biPlanar = NULL;
        NSDictionary *bufferAttributes = @{
            (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange),
            (id)kCVPixelBufferWidthKey: @64,
            (id)kCVPixelBufferHeightKey: @48,
            (id)kCVPixelBufferIOSurfacePropertiesKey: @{}
        };
        if (CVPixelBufferCreate(kCFAllocatorDefault, 64, 48,
                                kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                                (__bridge CFDictionaryRef)bufferAttributes, &biPlanar) != kCVReturnSuccess || !biPlanar) {
            RLVFail(@"could not create biplanar fixture");
        }
        CVPixelBufferLockBaseAddress(biPlanar, 0);
        uint8_t *luma = (uint8_t *)CVPixelBufferGetBaseAddressOfPlane(biPlanar, 0);
        uint8_t *chroma = (uint8_t *)CVPixelBufferGetBaseAddressOfPlane(biPlanar, 1);
        size_t lumaStride = CVPixelBufferGetBytesPerRowOfPlane(biPlanar, 0);
        size_t chromaStride = CVPixelBufferGetBytesPerRowOfPlane(biPlanar, 1);
        for (size_t row = 0; row < 48; row++) memset(luma + row * lumaStride, 120, 64);
        for (size_t row = 0; row < 24; row++) {
            for (size_t column = 0; column < 32; column++) {
                chroma[row * chromaStride + column * 2] = 128;
                chroma[row * chromaStride + column * 2 + 1] = 128;
            }
        }
        CVPixelBufferUnlockBaseAddress(biPlanar, 0);
        const size_t previewWidth = 48;
        const size_t previewHeight = 36;
        const size_t previewStride = previewWidth * 4;
        uint8_t *previewPixels = (uint8_t *)malloc(previewStride * previewHeight);
        if (!previewPixels) RLVFail(@"could not allocate preview fixture");
        for (RLVCameraFilter sampleFilter = RLVCameraFilterOriginal;
             sampleFilter <= RLVCameraFilterVivid; sampleFilter++) {
            RLVFilterScratch scratch = { NULL, 0 };
            if (!RLVFilterRenderBiPlanarToBGRX(biPlanar, 1.0, previewWidth, previewHeight,
                                               sampleFilter, previewPixels, previewStride, &scratch)) {
                RLVFail([NSString stringWithFormat:@"biplanar preview filter %@ failed",
                    RLVCameraFilterIdentifier(sampleFilter)]);
            }
            RLVFilterScratchReset(&scratch);
            uint8_t b = previewPixels[0], g = previewPixels[1], r = previewPixels[2];
            if (r == 0 && g == 0 && b == 0) RLVFail(@"biplanar preview returned empty black frame");
            if (sampleFilter == RLVCameraFilterMono &&
                (abs((int)r - (int)g) > 2 || abs((int)g - (int)b) > 2)) {
                RLVFail(@"biplanar mono output is not neutral");
            }
            if (sampleFilter == RLVCameraFilterWarm && (int)r <= (int)b + 8) {
                RLVFail(@"biplanar warm output lost warmth");
            }
            if (sampleFilter == RLVCameraFilterCool && (int)b <= (int)r + 8) {
                RLVFail(@"biplanar cool output lost coolness");
            }
            checks++;
        }
        // Exercise the Legacy preview 2x/4x box-downsample fast paths and the
        // full-size filtered-video fast path against the same fixture.
        const size_t fastDims[3][2] = { { 32, 24 }, { 16, 12 }, { 64, 48 } };
        for (size_t dim = 0; dim < 3; dim++) {
            size_t fastWidth = fastDims[dim][0];
            size_t fastHeight = fastDims[dim][1];
            size_t fastStride = fastWidth * 4;
            uint8_t *fastPixels = (uint8_t *)malloc(fastStride * fastHeight);
            if (!fastPixels) RLVFail(@"could not allocate fast preview fixture");
            for (RLVCameraFilter sampleFilter = RLVCameraFilterOriginal;
                 sampleFilter <= RLVCameraFilterVivid; sampleFilter++) {
                RLVFilterScratch scratch = { NULL, 0 };
                if (!RLVFilterRenderBiPlanarToBGRX(biPlanar, 1.0, fastWidth, fastHeight,
                                                   sampleFilter, fastPixels, fastStride, &scratch)) {
                    RLVFail([NSString stringWithFormat:@"fast biplanar path %@ failed",
                        RLVCameraFilterIdentifier(sampleFilter)]);
                }
                RLVFilterScratchReset(&scratch);
                uint8_t b = fastPixels[0], g = fastPixels[1], r = fastPixels[2];
                if (r == 0 && g == 0 && b == 0) RLVFail(@"fast biplanar path returned black");
                if (sampleFilter == RLVCameraFilterMono &&
                    (abs((int)r - (int)g) > 2 || abs((int)g - (int)b) > 2)) {
                    RLVFail(@"fast biplanar mono output is not neutral");
                }
                if (sampleFilter == RLVCameraFilterWarm && (int)r <= (int)b + 8) {
                    RLVFail(@"fast biplanar warm output lost warmth");
                }
                if (sampleFilter == RLVCameraFilterCool && (int)b <= (int)r + 8) {
                    RLVFail(@"fast biplanar cool output lost coolness");
                }
                checks++;
            }
            free(fastPixels);
        }

        // Exercise the sampled downscale path used for non-integer ratios and
        // software zoom crops.
        uint8_t *zoomPixels = (uint8_t *)malloc(32 * 24 * 4);
        if (!zoomPixels) RLVFail(@"could not allocate zoom fixture");
        RLVFilterScratch zoomScratch = { NULL, 0 };
        if (!RLVFilterRenderBiPlanarToBGRX(biPlanar, 1.5, 32, 24,
                                           RLVCameraFilterWarm, zoomPixels, 32 * 4, &zoomScratch)) {
            RLVFail(@"sampled cropped biplanar path failed");
        }
        RLVFilterScratchReset(&zoomScratch);
        if (zoomPixels[0] == 0 && zoomPixels[1] == 0 && zoomPixels[2] == 0) {
            RLVFail(@"sampled cropped biplanar path returned black");
        }
        free(zoomPixels);
        checks++;

        // Exercise the general vImage fallback when the requested output is
        // larger than the zoomed crop and does not match a fast downsample path.
        uint8_t *fallbackPixels = (uint8_t *)malloc(48 * 36 * 4);
        if (!fallbackPixels) RLVFail(@"could not allocate fallback fixture");
        RLVFilterScratch fallbackScratch = { NULL, 0 };
        if (!RLVFilterRenderBiPlanarToBGRX(biPlanar, 1.5, 48, 36,
                                           RLVCameraFilterCool, fallbackPixels, 48 * 4, &fallbackScratch)) {
            RLVFail(@"general vImage fallback biplanar path failed");
        }
        RLVFilterScratchReset(&fallbackScratch);
        uint8_t fb = fallbackPixels[0], fg = fallbackPixels[1], fr = fallbackPixels[2];
        if (fr == 0 && fg == 0 && fb == 0) RLVFail(@"general vImage fallback returned black");
        if ((int)fb <= (int)fr + 4) RLVFail(@"general vImage fallback lost coolness");
        free(fallbackPixels);
        checks++;

        // A zoomed crop must never sample the dark border outside the crop
        // window, including at the top and right output edges.
        CVPixelBufferLockBaseAddress(biPlanar, 0);
        luma = (uint8_t *)CVPixelBufferGetBaseAddressOfPlane(biPlanar, 0);
        chroma = (uint8_t *)CVPixelBufferGetBaseAddressOfPlane(biPlanar, 1);
        lumaStride = CVPixelBufferGetBytesPerRowOfPlane(biPlanar, 0);
        chromaStride = CVPixelBufferGetBytesPerRowOfPlane(biPlanar, 1);
        for (size_t row = 0; row < 48; row++) {
            uint8_t value = (row >= 8 && row < 40) ? 200 : 16;
            memset(luma + row * lumaStride, value, 64);
        }
        for (size_t row = 0; row < 24; row++) {
            for (size_t column = 0; column < 32; column++) {
                chroma[row * chromaStride + column * 2] = 128;
                chroma[row * chromaStride + column * 2 + 1] = 128;
            }
        }
        CVPixelBufferUnlockBaseAddress(biPlanar, 0);
        uint8_t *spatialPixels = (uint8_t *)malloc(32 * 24 * 4);
        if (!spatialPixels) RLVFail(@"could not allocate spatial crop fixture");
        RLVFilterScratch spatialScratch = { NULL, 0 };
        if (!RLVFilterRenderBiPlanarToBGRX(biPlanar, 1.5, 32, 24,
                                           RLVCameraFilterOriginal, spatialPixels, 32 * 4, &spatialScratch)) {
            RLVFail(@"spatial cropped biplanar path failed");
        }
        RLVFilterScratchReset(&spatialScratch);
        for (size_t row = 0; row < 24; row++) {
            for (size_t column = 0; column < 32; column++) {
                uint8_t *pixel = spatialPixels + row * 32 * 4 + column * 4;
                if (pixel[0] < 195 || pixel[1] < 195 || pixel[2] < 195) {
                    RLVFail([NSString stringWithFormat:
                        @"cropped sample escaped zoom window at (%zu,%zu): %u,%u,%u",
                        column, row, pixel[2], pixel[1], pixel[0]]);
                }
            }
        }
        free(spatialPixels);
        checks++;

        free(previewPixels);
        CFRelease(biPlanar);

        NSLog(@"Camera filters: %d matrix and pixel checks plus catalogue checks passed", checks);
    }
    return 0;
}