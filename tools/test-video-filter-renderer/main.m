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

static CMSampleBufferRef RLVCreateAudioSampleBuffer(CMFormatDescriptionRef formatDescription,
                                                    CMItemCount startSample, CMItemCount sampleCount)
{
    size_t dataSize = (size_t)sampleCount * sizeof(int16_t);
    int16_t *bytes = (int16_t *)malloc(dataSize);
    if (!bytes) return NULL;
    for (CMItemCount index = 0; index < sampleCount; index++) {
        double phase = 2.0 * M_PI * 440.0 * (double)(startSample + index) / 44100.0;
        bytes[index] = (int16_t)(sin(phase) * 6000.0);
    }
    CMBlockBufferRef blockBuffer = NULL;
    if (CMBlockBufferCreateWithMemoryBlock(kCFAllocatorDefault, bytes, dataSize,
            kCFAllocatorMalloc, NULL, 0, dataSize, 0, &blockBuffer) != kCMBlockBufferNoErr) {
        free(bytes);
        return NULL;
    }
    CMSampleBufferRef sampleBuffer = NULL;
    OSStatus status = CMAudioSampleBufferCreateWithPacketDescriptions(kCFAllocatorDefault,
        blockBuffer, true, NULL, NULL, formatDescription, sampleCount,
        CMTimeMake(startSample, 44100), NULL, &sampleBuffer);
    CFRelease(blockBuffer);
    if (status != noErr) fprintf(stderr, "audio sample buffer create: %d\n", (int)status);
    return status == noErr ? sampleBuffer : NULL;
}

static BOOL RLVWriteSourceMovie(NSURL *url, CGAffineTransform transform)
{
    NSError *error = nil;
    AVAssetWriter *writer = [[AVAssetWriter alloc] initWithURL:url fileType:AVFileTypeQuickTimeMovie error:&error];
    if (!writer) { fprintf(stderr, "writer init: %s\n", [[error description] UTF8String]); return NO; }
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
    AVAssetWriterInput *audioInput = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeAudio
                                                                       outputSettings:nil];
    audioInput.expectsMediaDataInRealTime = NO;
    if (![writer canAddInput:input]) { fprintf(stderr, "cannot add video input\n"); return NO; }
    if (![writer canAddInput:audioInput]) { fprintf(stderr, "cannot add audio input\n"); return NO; }
    [writer addInput:input];
    [writer addInput:audioInput];

    AudioStreamBasicDescription asbd = { 0 };
    asbd.mSampleRate = 44100.0;
    asbd.mFormatID = kAudioFormatLinearPCM;
    asbd.mFormatFlags = kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked;
    asbd.mBytesPerPacket = sizeof(int16_t);
    asbd.mFramesPerPacket = 1;
    asbd.mBytesPerFrame = sizeof(int16_t);
    asbd.mChannelsPerFrame = 1;
    asbd.mBitsPerChannel = 16;
    CMFormatDescriptionRef audioFormat = NULL;
    if (CMAudioFormatDescriptionCreate(kCFAllocatorDefault, &asbd, 0, NULL, 0, NULL, NULL,
                                       &audioFormat) != noErr || !audioFormat) {
        fprintf(stderr, "audio format create failed\n");
        return NO;
    }
    if (![writer startWriting]) {
        fprintf(stderr, "start writing: %s\n", [[writer.error description] UTF8String]);
        CFRelease(audioFormat);
        return NO;
    }
    [writer startSessionAtSourceTime:kCMTimeZero];
    const CMItemCount chunkSamples = 1024;
    CMItemCount audioStart = 0;
    for (int frame = 0; frame < 10; frame++) {
        while (!input.readyForMoreMediaData) usleep(1000);
        CVPixelBufferRef buffer = RLVCreateSolidBuffer(64, 48);
        BOOL ok = buffer && [adaptor appendPixelBuffer:buffer withPresentationTime:CMTimeMake(frame, 15)];
        if (buffer) CFRelease(buffer);
        if (!ok) {
            fprintf(stderr, "video append failed: %s\n", [[writer.error description] UTF8String]);
            CFRelease(audioFormat);
            [writer cancelWriting];
            return NO;
        }
        for (int chunk = 0; chunk < 3; chunk++) {
            while (!audioInput.readyForMoreMediaData) usleep(1000);
            CMSampleBufferRef audioSample = RLVCreateAudioSampleBuffer(audioFormat, audioStart, chunkSamples);
            ok = audioSample && [audioInput appendSampleBuffer:audioSample];
            if (audioSample) CFRelease(audioSample);
            if (!ok) {
                fprintf(stderr, "audio append failed at %lld: %s\n", (long long)audioStart,
                        [[writer.error description] UTF8String]);
                CFRelease(audioFormat);
                [writer cancelWriting];
                return NO;
            }
            audioStart += chunkSamples;
        }
    }
    CFRelease(audioFormat);
    [input markAsFinished];
    [audioInput markAsFinished];
    dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
    [writer finishWritingWithCompletionHandler:^{ dispatch_semaphore_signal(semaphore); }];
    dispatch_semaphore_wait(semaphore, DISPATCH_TIME_FOREVER);
    if (writer.status != AVAssetWriterStatusCompleted) {
        fprintf(stderr, "finish writing: %s\n", [[writer.error description] UTF8String]);
    }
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
        AVAssetTrack *sourceAudioTrack = [[sourceAsset tracksWithMediaType:AVMediaTypeAudio] lastObject];
        AVAssetTrack *outputAudioTrack = [[outputAsset tracksWithMediaType:AVMediaTypeAudio] lastObject];
        if (!sourceAudioTrack || !outputAudioTrack) RLVFail(@"output audio track was not preserved");
        AVAssetReader *audioReader = [[AVAssetReader alloc] initWithAsset:outputAsset error:&error];
        AVAssetReaderTrackOutput *audioOutput = [AVAssetReaderTrackOutput
            assetReaderTrackOutputWithTrack:outputAudioTrack outputSettings:nil];
        if (!audioReader || ![audioReader canAddOutput:audioOutput]) RLVFail(@"could not read output audio");
        [audioReader addOutput:audioOutput];
        if (![audioReader startReading]) RLVFail(@"could not start reading output audio");
        CMSampleBufferRef audioSample = [audioOutput copyNextSampleBuffer];
        if (!audioSample) RLVFail(@"output audio track produced no samples");
        CFRelease(audioSample);
        [audioReader cancelReading];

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
        if (frameCount != 10 || !sawPixel) RLVFail(@"expected 10 filtered frames");
        [[NSFileManager defaultManager] removeItemAtURL:directory error:NULL];
        printf("PASS video filter renderer: transform and audio preserved, %d frames filtered\n", frameCount);
    }
    return 0;
}