#import "RLVVideoFilterRenderer.h"
#if RLV_CLASSIC
#import "RLVFilterPipeline.h"
#endif
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <Foundation/Foundation.h>
#import <math.h>
#import <unistd.h>

static void RLVFail(NSString *message)
{
    fprintf(stderr, "FAIL %s\n", [message UTF8String]);
    exit(1);
}

static CVPixelBufferRef RLVCreateSolidBuffer(size_t width, size_t height)
{
    NSDictionary *attributes = @{
        (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA),
        (id)kCVPixelBufferWidthKey: @(width),
        (id)kCVPixelBufferHeightKey: @(height),
        (id)kCVPixelBufferIOSurfacePropertiesKey: @{}
    };
    CVPixelBufferRef buffer = NULL;
    if (CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA,
                            (__bridge CFDictionaryRef)attributes, &buffer) != kCVReturnSuccess) return NULL;
    CVPixelBufferLockBaseAddress(buffer, 0);
    uint8_t *base = (uint8_t *)CVPixelBufferGetBaseAddress(buffer);
    size_t stride = CVPixelBufferGetBytesPerRow(buffer);
    for (size_t y = 0; y < height; y++) {
        uint8_t *row = base + y * stride;
        for (size_t x = 0; x < width; x++) {
            row[x * 4 + 0] = 20;
            row[x * 4 + 1] = 40;
            row[x * 4 + 2] = 200;
            row[x * 4 + 3] = 255;
        }
    }
    CVPixelBufferUnlockBaseAddress(buffer, 0);
    return buffer;
}

static BOOL RLVWriteSourceMovie(NSURL *url, CGAffineTransform transform)
{
    NSError *error = nil;
    AVAssetWriter *writer = [[AVAssetWriter alloc] initWithURL:url fileType:AVFileTypeQuickTimeMovie error:&error];
    if (!writer) return NO;
    NSDictionary *settings = @{
        AVVideoCodecKey: AVVideoCodecH264,
        AVVideoWidthKey: @64,
        AVVideoHeightKey: @48,
        AVVideoCompressionPropertiesKey: @{ AVVideoAverageBitRateKey: @500000 }
    };
    AVAssetWriterInput *input = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:settings];
    input.expectsMediaDataInRealTime = NO;
    input.transform = transform;
    AVAssetWriterInputPixelBufferAdaptor *adaptor =
        [[AVAssetWriterInputPixelBufferAdaptor alloc] initWithAssetWriterInput:input sourcePixelBufferAttributes:@{
            (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA),
            (id)kCVPixelBufferWidthKey: @64,
            (id)kCVPixelBufferHeightKey: @48
        }];
    if (![writer canAddInput:input]) return NO;
    [writer addInput:input];
    if (![writer startWriting]) return NO;
    [writer startSessionAtSourceTime:kCMTimeZero];
    for (int frame = 0; frame < 10; frame++) {
        while (!input.readyForMoreMediaData) usleep(1000);
        CVPixelBufferRef buffer = RLVCreateSolidBuffer(64, 48);
        BOOL ok = buffer && [adaptor appendPixelBuffer:buffer withPresentationTime:CMTimeMake(frame, 15)];
        if (buffer) CFRelease(buffer);
        if (!ok) {
            [writer cancelWriting];
            return NO;
        }
    }
    [input markAsFinished];
    dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
    [writer finishWritingWithCompletionHandler:^{ dispatch_semaphore_signal(semaphore); }];
    dispatch_semaphore_wait(semaphore, DISPATCH_TIME_FOREVER);
    return writer.status == AVAssetWriterStatusCompleted;
}

#if RLV_CLASSIC
static void RLVCheckClassicEffects(void)
{
    NSArray *names = @[@"Tonal", @"Noir", @"Mono", @"Fade", @"Chrome", @"Process", @"Transfer", @"Instant"];
    if (RLVCameraFilterCount() != names.count + 1) RLVFail(@"Unexpected Classic catalogue size");
    if (RLVCameraFilterFromIdentifier(@"sepia") != RLVCameraFilterOriginal) RLVFail(@"Stale selection");
    CIImage *source = [[CIImage imageWithColor:[CIColor colorWithRed:0.8 green:0.3 blue:0.1]]
        imageByCroppingToRect:CGRectMake(0, 0, 32, 24)];
    if (RLVFilteredImage(source, RLVCameraFilterOriginal) != source) RLVFail(@"Original was changed");
    for (NSString *name in names) {
        RLVCameraFilter filter = RLVCameraFilterFromIdentifier(name.lowercaseString);
        NSString *expected = [@"CIPhotoEffect" stringByAppendingString:name];
        if (![RLVCameraFilterEffectName(filter) isEqualToString:expected]) RLVFail(expected);
        CIImage *output = RLVFilteredImage(source, filter);
        CGImageRef image = output ? [RLVFilterImageContext() createCGImage:output fromRect:source.extent] : NULL;
        if (!image || CGImageGetWidth(image) != 32 || CGImageGetHeight(image) != 24) RLVFail(expected);
        CGImageRelease(image);
    }
    printf("PASS Classic catalogue and eight Core Image renders\n");
}
#endif

int main(void)
{
    @autoreleasepool {
        NSURL *directory = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:
            [NSString stringWithFormat:@"retrolive-video-filter-%@", [[NSUUID UUID] UUIDString]]] isDirectory:YES];
        [[NSFileManager defaultManager] createDirectoryAtURL:directory withIntermediateDirectories:YES attributes:nil error:NULL];
        NSURL *inputURL = [directory URLByAppendingPathComponent:@"input.mov"];
        NSURL *outputURL = [directory URLByAppendingPathComponent:@"output.mov"];
        CGAffineTransform sourceTransform = CGAffineTransformMakeRotation((CGFloat)M_PI_2);
        if (!RLVWriteSourceMovie(inputURL, sourceTransform)) RLVFail(@"could not write source movie");

#if RLV_CLASSIC
        RLVCheckClassicEffects();
        RLVCameraFilter filter = RLVCameraFilterNoir;
#else
        RLVCameraFilter filter = RLVCameraFilterSepia;
#endif
        NSError *error = nil;
        if (![RLVVideoFilterRenderer writeFilteredMovieFromURL:inputURL toURL:outputURL
                                                       filter:filter error:&error]) {
            RLVFail([NSString stringWithFormat:@"video filter render failed: %@", error]);
        }

        AVAsset *sourceAsset = [AVAsset assetWithURL:inputURL];
        AVAsset *outputAsset = [AVAsset assetWithURL:outputURL];
        AVAssetTrack *sourceTrack = [[sourceAsset tracksWithMediaType:AVMediaTypeVideo] lastObject];
        AVAssetTrack *outputTrack = [[outputAsset tracksWithMediaType:AVMediaTypeVideo] lastObject];
        if (!outputTrack) RLVFail(@"missing output video track");
        if (!CGAffineTransformEqualToTransform(sourceTrack.preferredTransform, outputTrack.preferredTransform)) {
            RLVFail(@"output preferred transform was not preserved");
        }

        AVAssetReader *reader = [[AVAssetReader alloc] initWithAsset:outputAsset error:&error];
        AVAssetReaderTrackOutput *output = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:outputTrack
            outputSettings:@{ (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA) }];
        if (!reader || ![reader canAddOutput:output]) RLVFail(@"could not read filtered movie");
        [reader addOutput:output];
        if (![reader startReading]) RLVFail(@"could not start reading filtered movie");

        int frameCount = 0;
        BOOL sawPixel = NO;
        while (reader.status == AVAssetReaderStatusReading) {
            CMSampleBufferRef sample = [output copyNextSampleBuffer];
            if (!sample) break;
            frameCount++;
            if (!sawPixel) {
                CVPixelBufferRef pixelBuffer = CMSampleBufferGetImageBuffer(sample);
                CVPixelBufferLockBaseAddress(pixelBuffer, kCVPixelBufferLock_ReadOnly);
                const uint8_t *base = (const uint8_t *)CVPixelBufferGetBaseAddress(pixelBuffer);
                uint8_t b = base[0], g = base[1], r = base[2];
                CVPixelBufferUnlockBaseAddress(pixelBuffer, kCVPixelBufferLock_ReadOnly);
#if RLV_CLASSIC
                if (abs((int)r - g) > 3 || abs((int)b - g) > 3 || r == 0 || r == 255) {
#else
                if (!(r > g && g > b) || (b == 20 && g == 40 && r == 200)) {
#endif
                    RLVFail([NSString stringWithFormat:@"filtered pixel unexpected: %u,%u,%u", r, g, b]);
                }
                sawPixel = YES;
            }
            CFRelease(sample);
        }
        if (reader.status != AVAssetReaderStatusCompleted) RLVFail([NSString stringWithFormat:@"reader failed: %@", reader.error]);
        if (frameCount <= 0 || !sawPixel) RLVFail(@"no filtered frames produced");
        [[NSFileManager defaultManager] removeItemAtURL:directory error:NULL];
        printf("PASS video filter renderer: transform preserved, %d frames filtered\n", frameCount);
    }
    return 0;
}