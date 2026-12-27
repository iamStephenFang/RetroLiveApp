#import "RLVFrameMovieRecorder.h"
#import "RLVFilterPipeline.h"
#import "RLVZoomMath.h"
#import <Accelerate/Accelerate.h>
#import <AudioToolbox/AudioToolbox.h>
#import <CoreVideo/CoreVideo.h>
#import <math.h>
#import <stdlib.h>

#if !RLV_CLASSIC
/// Applies the selected filter and optional software zoom to a rolling motion
/// sample, producing a full-size BGRA buffer.
static CVPixelBufferRef RLVCreateFilteredPixelBuffer(CMSampleBufferRef sample, RLVCameraFilter filter,
                                                     CGFloat zoomFactor, CVPixelBufferPoolRef pool,
                                                     RLVFilterScratch *scratch)
{
    if (!pool) return NULL;
    CVImageBufferRef imageBuffer = CMSampleBufferGetImageBuffer(sample);
    if (!imageBuffer) return NULL;
    size_t width = CVPixelBufferGetWidth(imageBuffer);
    size_t height = CVPixelBufferGetHeight(imageBuffer);
    if (width < 2 || height < 2) return NULL;
    CVPixelBufferRef destination = NULL;
    if (CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &destination) != kCVReturnSuccess ||
        !destination || CVPixelBufferGetPixelFormatType(destination) != kCVPixelFormatType_32BGRA) {
        if (destination) CFRelease(destination);
        return NULL;
    }
    CVPixelBufferLockBaseAddress(destination, 0);
    uint8_t *base = (uint8_t *)CVPixelBufferGetBaseAddress(destination);
    size_t bytesPerRow = CVPixelBufferGetBytesPerRow(destination);
    BOOL ok = NO;
    if (base) {
        ok = RLVFilterRenderBiPlanarToBGRX(imageBuffer, zoomFactor, width, height, filter,
                                           base, bytesPerRow, scratch);
    }
    CVPixelBufferUnlockBaseAddress(destination, 0);
    if (!ok) {
        CFRelease(destination);
        return NULL;
    }
    return destination;
}

#endif

/// Crops a centered region and scales it back to the original plane size.
/// vImage keeps the 4S frame path fast enough for real-time rolling capture.
static CVPixelBufferRef RLVCreateZoomedPixelBuffer(CMSampleBufferRef sample, CGFloat factor,
                                                   CVPixelBufferPoolRef pool)
{
    if (!pool || !isfinite(factor) || factor <= 1.0001) return NULL;
    CVImageBufferRef imageBuffer = CMSampleBufferGetImageBuffer(sample);
    if (!imageBuffer) return NULL;
    size_t width = CVPixelBufferGetWidth(imageBuffer);
    size_t height = CVPixelBufferGetHeight(imageBuffer);
    size_t chromaWidth = CVPixelBufferGetWidthOfPlane(imageBuffer, 1);
    size_t chromaHeight = CVPixelBufferGetHeightOfPlane(imageBuffer, 1);
    if (width < 2 || height < 2 || chromaWidth < 1 || chromaHeight < 1) return NULL;

    size_t cropWidth = RLVZoomedCropLength(width, factor);
    size_t cropHeight = RLVZoomedCropLength(height, factor);
    size_t cropChromaWidth = RLVZoomedCropLength(chromaWidth, factor);
    size_t cropChromaHeight = RLVZoomedCropLength(chromaHeight, factor);
    if (cropWidth > width) cropWidth = width;
    if (cropHeight > height) cropHeight = height;
    if (cropChromaWidth > chromaWidth) cropChromaWidth = chromaWidth;
    if (cropChromaHeight > chromaHeight) cropChromaHeight = chromaHeight;
    size_t cropX = (width - cropWidth) / 2;
    size_t cropY = (height - cropHeight) / 2;
    size_t cropChromaX = (chromaWidth - cropChromaWidth) / 2;
    size_t cropChromaY = (chromaHeight - cropChromaHeight) / 2;

    CVPixelBufferRef destination = NULL;
    if (CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &destination) != kCVReturnSuccess ||
        !destination) return NULL;

    size_t sourcePlaneSize = cropChromaWidth * cropChromaHeight;
    size_t destinationPlaneSize = chromaWidth * chromaHeight;
    uint8_t *scratch = (uint8_t *)malloc(sourcePlaneSize * 2 + destinationPlaneSize * 2);
    if (!scratch) {
        CFRelease(destination);
        return NULL;
    }
    uint8_t *sourceCb = scratch;
    uint8_t *sourceCr = sourceCb + sourcePlaneSize;
    uint8_t *destinationCb = sourceCr + sourcePlaneSize;
    uint8_t *destinationCr = destinationCb + destinationPlaneSize;

    CVPixelBufferLockBaseAddress(imageBuffer, kCVPixelBufferLock_ReadOnly);
    CVPixelBufferLockBaseAddress(destination, 0);
    const uint8_t *sourceY = (const uint8_t *)CVPixelBufferGetBaseAddressOfPlane(imageBuffer, 0);
    const uint8_t *sourceUV = (const uint8_t *)CVPixelBufferGetBaseAddressOfPlane(imageBuffer, 1);
    uint8_t *destinationY = (uint8_t *)CVPixelBufferGetBaseAddressOfPlane(destination, 0);
    uint8_t *destinationUV = (uint8_t *)CVPixelBufferGetBaseAddressOfPlane(destination, 1);
    size_t sourceYStride = CVPixelBufferGetBytesPerRowOfPlane(imageBuffer, 0);
    size_t sourceUVStride = CVPixelBufferGetBytesPerRowOfPlane(imageBuffer, 1);
    size_t destinationYStride = CVPixelBufferGetBytesPerRowOfPlane(destination, 0);
    size_t destinationUVStride = CVPixelBufferGetBytesPerRowOfPlane(destination, 1);
    size_t destinationChromaWidth = CVPixelBufferGetWidthOfPlane(destination, 1);
    size_t destinationChromaHeight = CVPixelBufferGetHeightOfPlane(destination, 1);

    vImage_Error error = kvImageNoError;
    if (sourceY && destinationY) {
        vImage_Buffer sourceLuma = {
            (void *)(sourceY + cropY * sourceYStride + cropX),
            (vImagePixelCount)cropHeight, (vImagePixelCount)cropWidth, sourceYStride
        };
        vImage_Buffer destinationLuma = {
            destinationY, (vImagePixelCount)height, (vImagePixelCount)width, destinationYStride
        };
        error = vImageScale_Planar8(&sourceLuma, &destinationLuma, NULL, kvImageNoFlags);
    }

    if (error == kvImageNoError && sourceUV && destinationUV) {
        vImage_Buffer planarSources[2] = {
            { sourceCb, (vImagePixelCount)cropChromaHeight, (vImagePixelCount)cropChromaWidth, cropChromaWidth },
            { sourceCr, (vImagePixelCount)cropChromaHeight, (vImagePixelCount)cropChromaWidth, cropChromaWidth }
        };
        const vImage_Buffer *planarSourcePointers[2] = { &planarSources[0], &planarSources[1] };
        const uint8_t *croppedChroma = sourceUV + cropChromaY * sourceUVStride + cropChromaX * 2;
        const void *chunkySources[2] = { (const void *)croppedChroma, (const void *)(croppedChroma + 1) };
        error = vImageConvert_ChunkyToPlanar8(chunkySources, planarSourcePointers, 2, 2,
                                               (vImagePixelCount)cropChromaWidth,
                                               (vImagePixelCount)cropChromaHeight,
                                               sourceUVStride, kvImageNoFlags);
        vImage_Buffer planarDestinations[2] = {
            { destinationCb, (vImagePixelCount)destinationChromaHeight,
              (vImagePixelCount)destinationChromaWidth, destinationChromaWidth },
            { destinationCr, (vImagePixelCount)destinationChromaHeight,
              (vImagePixelCount)destinationChromaWidth, destinationChromaWidth }
        };
        const vImage_Buffer *planarDestinationPointers[2] = { &planarDestinations[0], &planarDestinations[1] };
        if (error == kvImageNoError) {
            error = vImageScale_Planar8(&planarSources[0], &planarDestinations[0], NULL, kvImageNoFlags);
        }
        if (error == kvImageNoError) {
            error = vImageScale_Planar8(&planarSources[1], &planarDestinations[1], NULL, kvImageNoFlags);
        }
        if (error == kvImageNoError) {
            void *chunkyDestinations[2] = { destinationUV, destinationUV + 1 };
            error = vImageConvert_PlanarToChunky8(planarDestinationPointers, chunkyDestinations, 2, 2,
                                                   (vImagePixelCount)destinationChromaWidth,
                                                   (vImagePixelCount)destinationChromaHeight,
                                                   destinationUVStride, kvImageNoFlags);
        }
    }
    CVPixelBufferUnlockBaseAddress(destination, 0);
    CVPixelBufferUnlockBaseAddress(imageBuffer, kCVPixelBufferLock_ReadOnly);
    free(scratch);
    if (error != kvImageNoError) {
        CFRelease(destination);
        return NULL;
    }
    return destination;
}

@interface RLVFrameMovieRecorder ()
@property (atomic, assign, readwrite, getter=isRecording) BOOL recording;
@property (nonatomic, assign, readwrite) CMTime startTime;
@property (nonatomic, strong) NSURL *url;
@property (nonatomic, strong) AVAssetWriter *writer;
@property (nonatomic, strong) AVAssetWriterInput *videoInput;
@property (nonatomic, strong) AVAssetWriterInput *audioInput;
@property (nonatomic, strong) AVAssetWriterInputPixelBufferAdaptor *pixelBufferAdaptor;
@property (nonatomic, assign) AVCaptureVideoOrientation orientation;
@property (nonatomic, assign) BOOL mirrored;
@property (nonatomic, assign) BOOL audioEnabled;
@property (nonatomic, assign) NSTimeInterval maximumDuration;
@property (nonatomic, assign) BOOL finishing;
@property (nonatomic, copy) void (^completion)(NSURL *, NSError *);
@end

@implementation RLVFrameMovieRecorder {
    CGFloat _softwareZoomFactor;
#if !RLV_CLASSIC
    RLVFilterScratch _filterScratch;
#endif
}

- (id)initWithURL:(NSURL *)url
      orientation:(AVCaptureVideoOrientation)orientation
         mirrored:(BOOL)mirrored
     audioEnabled:(BOOL)audioEnabled
  maximumDuration:(NSTimeInterval)maximumDuration
       completion:(void (^)(NSURL *, NSError *))completion
{
    self = [super init];
    if (self) {
        _url = url;
        _orientation = orientation;
        _mirrored = mirrored;
        _audioEnabled = audioEnabled;
        _maximumDuration = maximumDuration;
        _completion = [completion copy];
        _startTime = kCMTimeInvalid;
        _softwareZoomFactor = 1.0;
        _filter = RLVCameraFilterOriginal;
    }
    return self;
}

#if !RLV_CLASSIC
- (void)dealloc
{
    RLVFilterScratchReset(&_filterScratch);
}
#endif

- (void)setSoftwareZoomFactor:(CGFloat)softwareZoomFactor
{
    _softwareZoomFactor = isfinite(softwareZoomFactor) ? MAX(1.0, softwareZoomFactor) : 1.0;
}

- (CGFloat)softwareZoomFactor
{
    return _softwareZoomFactor;
}

- (CGAffineTransform)transformForDimensions:(CMVideoDimensions)dimensions
{
    CGFloat angle = 0.0;
    switch (self.orientation) {
        case AVCaptureVideoOrientationPortrait: angle = (CGFloat)M_PI_2; break;
        case AVCaptureVideoOrientationPortraitUpsideDown: angle = (CGFloat)-M_PI_2; break;
        case AVCaptureVideoOrientationLandscapeLeft: angle = (CGFloat)M_PI; break;
        case AVCaptureVideoOrientationLandscapeRight: break;
    }
    CGAffineTransform transform = CGAffineTransformMakeRotation(angle);
    if (self.mirrored) {
        transform = CGAffineTransformConcat(transform, CGAffineTransformMakeScale(-1.0, 1.0));
    }
    CGRect bounds = CGRectApplyAffineTransform(CGRectMake(0, 0, dimensions.width, dimensions.height), transform);
    transform.tx -= CGRectGetMinX(bounds);
    transform.ty -= CGRectGetMinY(bounds);
    return transform;
}

- (BOOL)startWriterWithSampleBuffer:(CMSampleBufferRef)sample
{
    CMTime time = CMSampleBufferGetPresentationTimeStamp(sample);
    CMVideoDimensions dimensions = CMVideoFormatDescriptionGetDimensions(CMSampleBufferGetFormatDescription(sample));
    if (!CMTIME_IS_NUMERIC(time) || dimensions.width <= 0 || dimensions.height <= 0) return NO;

    NSError *error = nil;
    self.writer = [[AVAssetWriter alloc] initWithURL:self.url fileType:AVFileTypeQuickTimeMovie error:&error];
    if (!self.writer) {
        [self finishWithError:error];
        return NO;
    }
    // Scale the rolling video's bit rate with the actual pixel count instead
    // of assuming a particular camera's output dimensions.
    NSInteger videoBitRate = MAX(500000, (NSInteger)dimensions.width * dimensions.height * 4);
    NSDictionary *videoSettings = @{
        AVVideoCodecKey: AVVideoCodecH264,
        AVVideoWidthKey: @(dimensions.width),
        AVVideoHeightKey: @(dimensions.height),
        AVVideoCompressionPropertiesKey: @{
            AVVideoAverageBitRateKey: @(videoBitRate),
            AVVideoMaxKeyFrameIntervalKey: @15
        }
    };
    if (![self.writer canApplyOutputSettings:videoSettings forMediaType:AVMediaTypeVideo]) {
        [self finishWithError:self.writer.error];
        return NO;
    }
    self.videoInput = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:videoSettings];
    self.videoInput.expectsMediaDataInRealTime = YES;
    self.videoInput.transform = [self transformForDimensions:dimensions];
    if (![self.writer canAddInput:self.videoInput]) {
        [self finishWithError:self.writer.error];
        return NO;
    }
    [self.writer addInput:self.videoInput];

    CVImageBufferRef firstImageBuffer = CMSampleBufferGetImageBuffer(sample);
    OSType pixelFormat = self.filter != RLVCameraFilterOriginal
        ? kCVPixelFormatType_32BGRA
        : (firstImageBuffer ? CVPixelBufferGetPixelFormatType(firstImageBuffer) : 0);
    if (pixelFormat != 0) {
        NSDictionary *sourceAttributes = @{
            (id)kCVPixelBufferPixelFormatTypeKey: @(pixelFormat),
            (id)kCVPixelBufferWidthKey: @(dimensions.width),
            (id)kCVPixelBufferHeightKey: @(dimensions.height),
            (id)kCVPixelBufferIOSurfacePropertiesKey: @{}
        };
        self.pixelBufferAdaptor = [[AVAssetWriterInputPixelBufferAdaptor alloc]
            initWithAssetWriterInput:self.videoInput sourcePixelBufferAttributes:sourceAttributes];
    }

    if (self.audioEnabled) {
        NSDictionary *audioSettings = @{
            AVFormatIDKey: @(kAudioFormatMPEG4AAC),
            AVSampleRateKey: @44100,
            AVNumberOfChannelsKey: @1,
            AVEncoderBitRateKey: @64000
        };
        if ([self.writer canApplyOutputSettings:audioSettings forMediaType:AVMediaTypeAudio]) {
            AVAssetWriterInput *input = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeAudio outputSettings:audioSettings];
            input.expectsMediaDataInRealTime = YES;
            if ([self.writer canAddInput:input]) {
                [self.writer addInput:input];
                self.audioInput = input;
            }
        }
    }
    if (![self.writer startWriting]) {
        [self finishWithError:self.writer.error];
        return NO;
    }
    [self.writer startSessionAtSourceTime:time];
    self.startTime = time;
    self.recording = YES;
    return YES;
}

- (BOOL)appendVideoSampleBuffer:(CMSampleBufferRef)sample
{
    if (self.finishing || !CMSampleBufferDataIsReady(sample)) return NO;
    CMTime time = CMSampleBufferGetPresentationTimeStamp(sample);
    if (!CMTIME_IS_NUMERIC(time)) return NO;
    if (!self.writer && ![self startWriterWithSampleBuffer:sample]) return NO;
    if (self.writer.status != AVAssetWriterStatusWriting) {
        [self finishWithError:self.writer.error];
        return NO;
    }
    if (!self.videoInput.readyForMoreMediaData) return NO;
    BOOL appended = NO;
    CVPixelBufferRef outputBuffer = NULL;
    if (self.filter != RLVCameraFilterOriginal) {
#if RLV_CLASSIC
        CVPixelBufferPoolRef pool = self.pixelBufferAdaptor.pixelBufferPool;
        if (pool) {
            CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &outputBuffer);
        }
        if (outputBuffer && !RLVRenderFilteredFrame(CMSampleBufferGetImageBuffer(sample), outputBuffer, self.filter)) {
            CFRelease(outputBuffer);
            outputBuffer = NULL;
        }
#else
        outputBuffer = RLVCreateFilteredPixelBuffer(sample, self.filter, self.softwareZoomFactor,
                                                    self.pixelBufferAdaptor.pixelBufferPool,
                                                    &_filterScratch);
#endif
    } else if (self.softwareZoomFactor > 1.0001) {
        outputBuffer = RLVCreateZoomedPixelBuffer(sample, self.softwareZoomFactor,
                                                  self.pixelBufferAdaptor.pixelBufferPool);
    }
    if (outputBuffer) {
        appended = [self.pixelBufferAdaptor appendPixelBuffer:outputBuffer withPresentationTime:time];
        CFRelease(outputBuffer);
    } else if (self.filter != RLVCameraFilterOriginal) {
        [self finishWithError:nil];
        return NO;
    } else {
        appended = [self.videoInput appendSampleBuffer:sample];
    }
    if (!appended) {
        [self finishWithError:self.writer.error];
        return NO;
    }
    if (CMTimeGetSeconds(CMTimeSubtract(time, self.startTime)) >= self.maximumDuration) {
        [self stopRecording];
    }
    return YES;
}

- (BOOL)appendAudioSampleBuffer:(CMSampleBufferRef)sample
{
    if (self.finishing || !self.recording || !self.audioInput.readyForMoreMediaData ||
        !CMSampleBufferDataIsReady(sample)) return NO;
    CMTime time = CMSampleBufferGetPresentationTimeStamp(sample);
    if (!CMTIME_IS_NUMERIC(time) || CMTimeCompare(time, self.startTime) < 0) return NO;
    if (![self.audioInput appendSampleBuffer:sample]) {
        [self finishWithError:self.writer.error];
        return NO;
    }
    return YES;
}

- (void)finishWithError:(NSError *)error
{
    if (self.finishing) return;
    self.finishing = YES;
    self.recording = NO;
    if (self.writer.status == AVAssetWriterStatusWriting) [self.writer cancelWriting];
    [self completeWithError:error ?: [NSError errorWithDomain:AVFoundationErrorDomain
        code:AVErrorUnknown userInfo:nil]];
}

- (void)stopRecording
{
    if (self.finishing) return;
    if (!self.writer) {
        // A session may stop before the first video frame arrives.
        self.finishing = YES;
        [self completeWithError:nil];
        return;
    }
    if (self.writer.status != AVAssetWriterStatusWriting) {
        [self finishWithError:self.writer.error];
        return;
    }
    self.finishing = YES;
    self.recording = NO;
    [self.videoInput markAsFinished];
    [self.audioInput markAsFinished];
    [self.writer finishWritingWithCompletionHandler:^{
        NSError *error = self.writer.error;
        if (self.writer.status != AVAssetWriterStatusCompleted && !error) {
            error = [NSError errorWithDomain:AVFoundationErrorDomain code:AVErrorUnknown userInfo:nil];
        }
        [self completeWithError:error];
    }];
}

- (void)completeWithError:(NSError *)error
{
    if (error) [[NSFileManager defaultManager] removeItemAtURL:self.url error:NULL];
    void (^completion)(NSURL *, NSError *) = self.completion;
    self.completion = nil;
    if (completion) completion(self.url, error);
}

@end
