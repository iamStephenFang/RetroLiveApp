#import "RLVVideoFilterRenderer.h"
#import "RLVFilterPipeline.h"
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <math.h>
#import <string.h>
#import <unistd.h>

NSString * const RLVVideoFilterErrorDomain = @"com.retrolive.video-filter";

static NSError *RLVVideoFilterMakeError(NSInteger code, NSString *description)
{
    return [NSError errorWithDomain:RLVVideoFilterErrorDomain code:code
                           userInfo:[NSDictionary dictionaryWithObject:description
                                                               forKey:NSLocalizedDescriptionKey]];
}

#if !RLV_CLASSIC
static BOOL RLVVideoFilterCopyAndApply(CVPixelBufferRef source,
                                       CVPixelBufferRef destination,
                                       RLVCameraFilter filter,
                                       RLVFilterScratch *scratch)
{
    if (!source || !destination) return NO;
    size_t width = CVPixelBufferGetWidth(source);
    size_t height = CVPixelBufferGetHeight(source);
    if (width == 0 || height == 0 ||
        CVPixelBufferGetWidth(destination) != width ||
        CVPixelBufferGetHeight(destination) != height) return NO;

    CVPixelBufferLockBaseAddress(source, kCVPixelBufferLock_ReadOnly);
    CVPixelBufferLockBaseAddress(destination, 0);
    const uint8_t *sourceBase = (const uint8_t *)CVPixelBufferGetBaseAddress(source);
    uint8_t *destinationBase = (uint8_t *)CVPixelBufferGetBaseAddress(destination);
    size_t sourceStride = CVPixelBufferGetBytesPerRow(source);
    size_t destinationStride = CVPixelBufferGetBytesPerRow(destination);
    BOOL copied = sourceBase != NULL && destinationBase != NULL &&
        sourceStride >= width * 4u && destinationStride >= width * 4u;
    if (copied) {
        if (sourceStride == destinationStride) {
            memcpy(destinationBase, sourceBase, sourceStride * height);
        } else {
            for (size_t row = 0; row < height; row++) {
                memcpy(destinationBase + row * destinationStride,
                       sourceBase + row * sourceStride, width * 4u);
            }
        }
    }
    if (copied) {
        copied = RLVFilterApplyBGRA8888InPlace(destinationBase, width, height,
                                               destinationStride, filter, scratch);
    }
    CVPixelBufferUnlockBaseAddress(destination, 0);
    CVPixelBufferUnlockBaseAddress(source, kCVPixelBufferLock_ReadOnly);
    return copied;
}

#endif

static CVPixelBufferRef RLVVideoFilterCreateDestination(CVPixelBufferPoolRef pool,
                                                        size_t width,
                                                        size_t height)
{
    CVPixelBufferRef destination = NULL;
    if (pool && CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &destination) == kCVReturnSuccess &&
        destination) {
        if (CVPixelBufferGetPixelFormatType(destination) == kCVPixelFormatType_32BGRA) {
            return destination;
        }
        CFRelease(destination);
        destination = NULL;
    }
    NSDictionary *attributes = @{
        (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA),
        (id)kCVPixelBufferWidthKey: @(width),
        (id)kCVPixelBufferHeightKey: @(height),
        (id)kCVPixelBufferIOSurfacePropertiesKey: @{}
    };
    if (CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA,
                            (__bridge CFDictionaryRef)attributes, &destination) != kCVReturnSuccess) {
        return NULL;
    }
    return destination;
}

@implementation RLVVideoFilterRenderer

+ (BOOL)writeFilteredMovieFromURL:(NSURL *)sourceURL
                            toURL:(NSURL *)destinationURL
                           filter:(RLVCameraFilter)filter
                            error:(NSError **)error
{
    if (!sourceURL || !destinationURL || !RLVCameraFilterIsValid(filter)) {
        if (error) *error = RLVVideoFilterMakeError(1, @"Invalid video filter request");
        return NO;
    }
    NSFileManager *fileManager = [NSFileManager defaultManager];
    [fileManager removeItemAtURL:destinationURL error:NULL];
    NSError *localError = nil;
    AVAsset *asset = [AVAsset assetWithURL:sourceURL];
    NSArray *videoTracks = [asset tracksWithMediaType:AVMediaTypeVideo];
    AVAssetTrack *videoTrack = [videoTracks lastObject];
    if (!videoTrack) {
        if (error) *error = RLVVideoFilterMakeError(2, @"Source movie has no video track");
        return NO;
    }
    CGSize naturalSize = videoTrack.naturalSize;
    NSInteger width = (NSInteger)lround(fabs(naturalSize.width));
    NSInteger height = (NSInteger)lround(fabs(naturalSize.height));
    if (width <= 0 || height <= 0 || (width & 1) || (height & 1)) {
        if (error) *error = RLVVideoFilterMakeError(3, @"Unsupported movie dimensions");
        return NO;
    }

    AVAssetReader *reader = [[AVAssetReader alloc] initWithAsset:asset error:&localError];
    if (!reader) {
        if (error) *error = localError ?: RLVVideoFilterMakeError(4, @"Could not open source movie");
        return NO;
    }
    NSDictionary *videoReaderSettings = @{
#if RLV_CLASSIC
        (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
#else
        (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA)
#endif
    };
    AVAssetReaderTrackOutput *videoOutput = [AVAssetReaderTrackOutput
        assetReaderTrackOutputWithTrack:videoTrack outputSettings:videoReaderSettings];
    videoOutput.alwaysCopiesSampleData = NO;
    if (![reader canAddOutput:videoOutput]) {
        if (error) *error = RLVVideoFilterMakeError(5, @"Could not decode source video");
        return NO;
    }
    [reader addOutput:videoOutput];

    AVAssetTrack *audioTrack = [[asset tracksWithMediaType:AVMediaTypeAudio] lastObject];
    AVAssetReaderTrackOutput *audioOutput = nil;
    if (audioTrack) {
        audioOutput = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:audioTrack outputSettings:nil];
        audioOutput.alwaysCopiesSampleData = NO;
        if ([reader canAddOutput:audioOutput]) {
            [reader addOutput:audioOutput];
        } else {
            audioOutput = nil;
        }
    }

    AVAssetWriter *writer = [[AVAssetWriter alloc] initWithURL:destinationURL
                                                      fileType:AVFileTypeQuickTimeMovie
                                                         error:&localError];
    if (!writer) {
        if (error) *error = localError ?: RLVVideoFilterMakeError(6, @"Could not create output movie");
        return NO;
    }
    NSInteger bitRate = MAX(500000, width * height * 4);
    NSDictionary *videoSettings = @{
        AVVideoCodecKey: AVVideoCodecH264,
        AVVideoWidthKey: @(width),
        AVVideoHeightKey: @(height),
        AVVideoCompressionPropertiesKey: @{
            AVVideoAverageBitRateKey: @(bitRate),
            AVVideoMaxKeyFrameIntervalKey: @15
        }
    };
    if (![writer canApplyOutputSettings:videoSettings forMediaType:AVMediaTypeVideo]) {
        if (error) *error = RLVVideoFilterMakeError(7, @"Unsupported output video settings");
        return NO;
    }
    AVAssetWriterInput *videoInput = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo
                                                                        outputSettings:videoSettings];
    videoInput.expectsMediaDataInRealTime = NO;
    videoInput.transform = videoTrack.preferredTransform;
    if (![writer canAddInput:videoInput]) {
        if (error) *error = writer.error ?: RLVVideoFilterMakeError(8, @"Could not add video input");
        return NO;
    }
    [writer addInput:videoInput];

    NSDictionary *pixelBufferAttributes = @{
        (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA),
        (id)kCVPixelBufferWidthKey: @(width),
        (id)kCVPixelBufferHeightKey: @(height),
        (id)kCVPixelBufferIOSurfacePropertiesKey: @{}
    };
    AVAssetWriterInputPixelBufferAdaptor *pixelBufferAdaptor =
        [[AVAssetWriterInputPixelBufferAdaptor alloc] initWithAssetWriterInput:videoInput
                                                      sourcePixelBufferAttributes:pixelBufferAttributes];

    AVAssetWriterInput *audioInput = nil;
    if (audioOutput) {
        NSArray *formatDescriptions = audioTrack.formatDescriptions;
        CMFormatDescriptionRef formatDescription = formatDescriptions.count
            ? (__bridge CMFormatDescriptionRef)[formatDescriptions lastObject] : NULL;
        if (formatDescription) {
            audioInput = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeAudio
                                                           outputSettings:nil
                                                        sourceFormatHint:formatDescription];
            audioInput.expectsMediaDataInRealTime = NO;
            if ([writer canAddInput:audioInput]) {
                [writer addInput:audioInput];
            } else {
                audioInput = nil;
            }
        }
    }

    if (![reader startReading]) {
        if (error) *error = reader.error ?: RLVVideoFilterMakeError(9, @"Could not start reading source movie");
        [writer cancelWriting];
        [fileManager removeItemAtURL:destinationURL error:NULL];
        return NO;
    }
    if (![writer startWriting]) {
        if (error) *error = writer.error ?: RLVVideoFilterMakeError(10, @"Could not start writing output movie");
        [reader cancelReading];
        [fileManager removeItemAtURL:destinationURL error:NULL];
        return NO;
    }

#if !RLV_CLASSIC
    RLVFilterScratch scratch = { NULL, 0 };
#endif
    BOOL videoDone = NO;
    BOOL audioDone = audioOutput == nil;
    BOOL failed = NO;
    BOOL sessionStarted = NO;
    CMTime sessionStart = kCMTimeZero;
    CMSampleBufferRef pendingAudio = NULL;
    NSTimeInterval lastProgress = [NSDate timeIntervalSinceReferenceDate];
    while (!videoDone || !audioDone) {
        if (writer.status != AVAssetWriterStatusWriting) {
            failed = YES;
            break;
        }
        BOOL progressed = NO;
        if (!videoDone && videoInput.readyForMoreMediaData) {
            CMSampleBufferRef videoSample = [videoOutput copyNextSampleBuffer];
            if (!videoSample) {
                videoDone = YES;
                [videoInput markAsFinished];
                progressed = YES;
            } else {
                CMTime presentationTime = CMSampleBufferGetPresentationTimeStamp(videoSample);
                CVPixelBufferRef sourcePixelBuffer = CMSampleBufferGetImageBuffer(videoSample);
                if (!sourcePixelBuffer || !CMTIME_IS_VALID(presentationTime)) {
                    failed = YES;
                } else {
                    if (!sessionStarted) {
                        sessionStart = presentationTime;
                        [writer startSessionAtSourceTime:sessionStart];
                        sessionStarted = YES;
                    }
                    CVPixelBufferRef destination = RLVVideoFilterCreateDestination(
                        pixelBufferAdaptor.pixelBufferPool, (size_t)width, (size_t)height);
                    if (!destination ||
#if RLV_CLASSIC
                        !RLVRenderFilteredFrame(sourcePixelBuffer, destination, filter) ||
#else
                        !RLVVideoFilterCopyAndApply(sourcePixelBuffer, destination, filter, &scratch) ||
#endif
                        ![pixelBufferAdaptor appendPixelBuffer:destination withPresentationTime:presentationTime]) {
                        failed = YES;
                    }
                    if (destination) CFRelease(destination);
                }
                CFRelease(videoSample);
                progressed = YES;
            }
        }
        if (failed) break;

        if (!audioDone && sessionStarted && (audioInput == nil || audioInput.readyForMoreMediaData)) {
            if (!pendingAudio) pendingAudio = [audioOutput copyNextSampleBuffer];
            if (!pendingAudio) {
                audioDone = YES;
                if (audioInput) [audioInput markAsFinished];
                progressed = YES;
            } else {
                CMTime presentationTime = CMSampleBufferGetPresentationTimeStamp(pendingAudio);
                if (audioInput && CMTIME_IS_VALID(presentationTime) &&
                    CMTimeCompare(presentationTime, sessionStart) >= 0) {
                    if (![audioInput appendSampleBuffer:pendingAudio]) failed = YES;
                }
                CFRelease(pendingAudio);
                pendingAudio = NULL;
                progressed = YES;
            }
        }
        if (failed) break;
        if (!progressed) {
            NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
            if (now - lastProgress > 120.0) {
                failed = YES;
                break;
            }
            usleep(2000);
        } else {
            lastProgress = [NSDate timeIntervalSinceReferenceDate];
        }
    }
    if (pendingAudio) CFRelease(pendingAudio);
#if !RLV_CLASSIC
    RLVFilterScratchReset(&scratch);
#endif

    if (!failed) {
        if (reader.status == AVAssetReaderStatusFailed || reader.status == AVAssetReaderStatusCancelled) {
            failed = YES;
        }
    }
    if (!failed) {
        if (!sessionStarted || writer.status != AVAssetWriterStatusWriting) {
            failed = YES;
        } else {
            if (!videoDone) [videoInput markAsFinished];
            if (audioInput && !audioDone) [audioInput markAsFinished];
            dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
            [writer finishWritingWithCompletionHandler:^{ dispatch_semaphore_signal(semaphore); }];
            long waitResult = dispatch_semaphore_wait(semaphore,
                dispatch_time(DISPATCH_TIME_NOW, (int64_t)(120 * NSEC_PER_SEC)));
            if (waitResult != 0 || writer.status != AVAssetWriterStatusCompleted) failed = YES;
        }
    }
    if (failed) {
        if (writer.status == AVAssetWriterStatusWriting) [writer cancelWriting];
        if (reader.status == AVAssetReaderStatusReading) [reader cancelReading];
        [fileManager removeItemAtURL:destinationURL error:NULL];
        if (error) *error = writer.error ?: reader.error ?:
            RLVVideoFilterMakeError(11, NSLocalizedString(@"asset.filter.failed", nil));
        return NO;
    }
    if (![fileManager fileExistsAtPath:[destinationURL path]]) {
        if (error) *error = RLVVideoFilterMakeError(12, NSLocalizedString(@"asset.filter.failed", nil));
        return NO;
    }
    return YES;
}

@end