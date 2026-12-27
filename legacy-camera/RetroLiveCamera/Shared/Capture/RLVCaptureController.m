#import "RLVCaptureController.h"
#import "RLVFilterPipeline.h"
#import "RLVFilteredPreviewRenderer.h"
#import "RLVFrameMovieRecorder.h"
#import "RLVZoomMath.h"
#import <CoreLocation/CoreLocation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <CoreVideo/CoreVideo.h>
#import <ImageIO/ImageIO.h>
#import <math.h>

NSString * const RLVCaptureControllerErrorDomain = @"com.retrolive.capture";

static const NSTimeInterval RLVTargetPreRollSeconds = 0.5;
static const NSTimeInterval RLVTargetPostRollSeconds = 2.5;
static const NSTimeInterval RLVMaximumRollingSegmentSeconds = 30.0;
static const NSTimeInterval RLVPendingCaptureTimeoutSeconds = 6.0;
static const CGFloat RLVMaximumUserZoomFactor = 3.0;
static const NSTimeInterval RLVMaximumLocationAge = 60.0;
static const CLLocationAccuracy RLVMaximumLocationAccuracy = 100.0;

@interface RLVCaptureController () <
#if RLV_CLASSIC
    AVCaptureFileOutputRecordingDelegate,
#endif
    AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate,
    CLLocationManagerDelegate> {
    dispatch_queue_t _sessionQueue;
    dispatch_queue_t _sampleBufferQueue;
    CMSampleBufferRef _latestVideoSampleBuffer;
}
@property (nonatomic, assign, readwrite) RLVCaptureState state;
@property (nonatomic, assign, readwrite, getter=isPreviewFrameReady) BOOL previewFrameReady;
@property (nonatomic, assign) BOOL sessionReceivedVideoFrame;
@property (nonatomic, assign) BOOL cameraSwitchAwaitingFirstFrame;
@property (nonatomic, assign) NSUInteger sessionRetrySequence;
@property (nonatomic, assign) NSUInteger previewFrameRecoveryGeneration;
@property (nonatomic, strong) AVCaptureSession *session;
@property (nonatomic, strong) AVCaptureDeviceInput *videoInput;
#if RLV_CLASSIC
@property (nonatomic, strong) AVCaptureStillImageOutput *stillImageOutput;
@property (nonatomic, strong) AVCaptureMovieFileOutput *movieFileOutput;
@property (nonatomic, strong) AVCaptureSession *microphoneSession;
#endif
@property (nonatomic, strong) AVCaptureVideoDataOutput *videoDataOutput;
@property (nonatomic, strong) AVCaptureAudioDataOutput *audioDataOutput;
@property (atomic, strong) RLVFrameMovieRecorder *frameRecorder;
@property (atomic, assign, readwrite) BOOL supportsFilters;
@property (nonatomic, strong) RLVFilteredPreviewRenderer *filterPreviewRenderer;
@property (atomic, strong, readwrite) AVCaptureVideoPreviewLayer *previewLayer;
@property (nonatomic, assign, readwrite) AVCaptureDevicePosition cameraPosition;
@property (nonatomic, assign, readwrite, getter=isSwitchingCamera) BOOL switchingCamera;
@property (nonatomic, assign, readwrite) AVCaptureFlashMode flashMode;
@property (nonatomic, assign, readwrite) CGFloat zoomFactor;
@property (nonatomic, assign, readwrite) CGFloat requestedZoomFactor;
@property (nonatomic, assign, readwrite) CGFloat maximumZoomFactor;
@property (nonatomic, strong) NSURL *recordingURL;
@property (nonatomic, strong) NSURL *rollingURL;
@property (nonatomic, strong) NSDate *rollingStartedAt;
@property (nonatomic, assign) CMTime rollingPresentationStartTime;
@property (nonatomic, assign) NSTimeInterval rollingLatestVideoSampleTime;
@property (nonatomic, assign) NSTimeInterval rollingLatestAudioSampleTime;
@property (nonatomic, assign) NSTimeInterval rollingStopTargetSourceTime;
@property (nonatomic, strong) RLVCaptureEvent *pendingEvent;
@property (nonatomic, strong) NSData *pendingPhotoData;
@property (nonatomic, strong) NSURL *pendingMotionURL;
@property (nonatomic, assign) BOOL pendingMotionFinished;
@property (nonatomic, assign) BOOL pendingMotionRequested;
@property (nonatomic, assign) BOOL pendingMotionSourceReady;
@property (nonatomic, assign) NSTimeInterval pendingSourceStillImageTimeSeconds;
@property (nonatomic, assign) AVCaptureVideoOrientation rollingOrientation;
@property (nonatomic, assign) BOOL wantsSessionRunning;
// The main thread advances the request generation before enqueuing lifecycle work.
@property (atomic, assign) NSUInteger sessionRequestGeneration;
@property (nonatomic, assign) NSUInteger sessionStartGeneration;
@property (nonatomic, assign) BOOL sessionStartPending;
@property (nonatomic, assign) BOOL sessionReady;
// Main-thread owned so a superseded start cannot consume the refresh request.
@property (nonatomic, assign) BOOL previewNeedsRefresh;
@property (nonatomic, assign) BOOL cameraSwitchPending;
@property (nonatomic, assign) CGFloat pendingZoomFactor;
@property (nonatomic, assign) NSUInteger pendingZoomRequestGeneration;
@property (nonatomic, assign) BOOL zoomUpdateScheduled;
@property (nonatomic, assign) NSUInteger zoomRequestGeneration;
@property (nonatomic, assign) NSUInteger cameraSwitchZoomRequestGeneration;
// Location updates and shutter snapshots are owned by the main thread.
@property (nonatomic, strong) CLLocationManager *locationManager;
@property (nonatomic, strong) CLLocation *latestLocation;
@property (nonatomic, assign) BOOL wantsLocationUpdates;
- (void)beginSessionStartOnSessionQueue;
- (void)stopSessionWithState:(RLVCaptureState)state;
- (void)markSessionInterruptedOnSessionQueue;
- (void)refreshPreviewLayer;
- (void)startSessionOnSessionQueueForGeneration:(NSUInteger)generation remainingRetries:(NSUInteger)remainingRetries;
- (void)beginPendingMotionExportIfReady;
- (void)applyStillImagePresentationTime:(CMTime)presentationTime toEvent:(RLVCaptureEvent *)event;
- (void)resetFocusAndExposureForDevice:(AVCaptureDevice *)device;
- (void)subjectAreaDidChange:(NSNotification *)notification;
- (void)finishPointOfInterestRequest:(void (^)(RLVPointOfInterestResult result))completion
                              result:(RLVPointOfInterestResult)result;
- (void)removeAbandonedRollingFilesBeforeDate:(NSDate *)cutoffDate;
- (CGFloat)maximumZoomFactorForActiveCapturePipeline;
- (void)applyZoomFactorOnSessionQueue:(CGFloat)zoomFactor requestGeneration:(NSUInteger)requestGeneration;
- (NSUInteger)recordZoomTargetOnMainThread:(CGFloat)zoomFactor;
- (void)finishZoomRequestWithAppliedFactor:(CGFloat)zoomFactor
                             maximumFactor:(CGFloat)maximumFactor
                          requestGeneration:(NSUInteger)requestGeneration;
- (void)drainPendingZoomUpdates;
- (void)startFrameAudioIfNeeded;
- (void)processSampleBuffer:(CMSampleBufferRef)sample fromOutput:(AVCaptureOutput *)captureOutput;
- (void)clearLatestVideoSampleBuffer;
#if !RLV_CLASSIC
- (void)capturePhotoFromVideoFrameForEvent:(RLVCaptureEvent *)event
                                  location:(CLLocation *)location
                                    filter:(RLVCameraFilter)filter;
#endif
- (void)scheduleRollingStopTimeoutForEvent:(RLVCaptureEvent *)event;
- (BOOL)usesSoftwareZoomForCurrentDevice;
- (void)stopRollingRecording;
- (void)maybeStopRollingRecordingForPendingCapture;
- (void)finishRollingRecordingAtURL:(NSURL *)outputFileURL error:(NSError *)error;
@end


static void RLVFreePixelBytes(void *info, const void *data, size_t size)
{
    (void)info;
    (void)size;
    free((void *)data);
}

typedef NS_ENUM(NSInteger, RLVVideoImageOrientation) {
    RLVVideoImageOrientationLandscape,
    RLVVideoImageOrientationPortraitBack,
    RLVVideoImageOrientationPortraitFront
};

// Converts one YUV frame to RGB. Still capture keeps the native landscape
// buffer and records orientation in EXIF metadata; preview snapshots request a
// portrait image matching the portrait-locked preview layer. The back camera
// reads 90 degrees clockwise from portrait, while the front camera sensor is
// mounted 180 degrees the other way and needs the opposite quarter turn. The
// preview layer does not mirror either camera on the reference device.
static CGImageRef RLVCreateVideoImage(CVPixelBufferRef imageBuffer, CGFloat zoomFactor,
                                      BOOL mirrored, RLVVideoImageOrientation orientation,
                                      size_t maxLength, RLVCameraFilter filter)
{
    if (!imageBuffer) return NULL;
    OSType format = CVPixelBufferGetPixelFormatType(imageBuffer);
    BOOL fullRange = format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange;
    if (!fullRange && format != kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange) return NULL;

    size_t width = CVPixelBufferGetWidth(imageBuffer);
    size_t height = CVPixelBufferGetHeight(imageBuffer);
    if (width < 2 || height < 2) return NULL;
    CGFloat zoom = isfinite(zoomFactor) && zoomFactor > 1.0 ? zoomFactor : 1.0;
    size_t cropWidth = RLVZoomedCropLength(width, zoom);
    size_t cropHeight = RLVZoomedCropLength(height, zoom);
    if (cropWidth < 2) cropWidth = 2;
    if (cropHeight < 2) cropHeight = 2;
    cropWidth &= ~(size_t)1;
    cropHeight &= ~(size_t)1;
    size_t cropX = ((width - cropWidth) / 2) & ~(size_t)1;
    size_t cropY = ((height - cropHeight) / 2) & ~(size_t)1;

    BOOL portrait = orientation != RLVVideoImageOrientationLandscape;
    size_t displayWidth = portrait ? cropHeight : cropWidth;
    size_t displayHeight = portrait ? cropWidth : cropHeight;
    size_t outWidth = displayWidth;
    size_t outHeight = displayHeight;
    if (maxLength && MAX(displayWidth, displayHeight) > maxLength) {
        CGFloat scale = (CGFloat)maxLength / MAX(displayWidth, displayHeight);
        outWidth = MAX((size_t)1, (size_t)lround((CGFloat)displayWidth * scale));
        outHeight = MAX((size_t)1, (size_t)lround((CGFloat)displayHeight * scale));
    }
    size_t rowLength = outWidth * 4;
    uint8_t *pixels = (uint8_t *)malloc(rowLength * outHeight);
    if (!pixels) return NULL;

    CVPixelBufferLockBaseAddress(imageBuffer, kCVPixelBufferLock_ReadOnly);
    const uint8_t *luma = (const uint8_t *)CVPixelBufferGetBaseAddressOfPlane(imageBuffer, 0);
    const uint8_t *chroma = (const uint8_t *)CVPixelBufferGetBaseAddressOfPlane(imageBuffer, 1);
    size_t lumaStride = CVPixelBufferGetBytesPerRowOfPlane(imageBuffer, 0);
    size_t chromaStride = CVPixelBufferGetBytesPerRowOfPlane(imageBuffer, 1);
    if (!luma || !chroma) {
        CVPixelBufferUnlockBaseAddress(imageBuffer, kCVPixelBufferLock_ReadOnly);
        free(pixels);
        return NULL;
    }
    for (size_t y = 0; y < outHeight; y++) {
        size_t displayY = y * displayHeight / outHeight;
        uint8_t *destination = pixels + y * rowLength;
        for (size_t x = 0; x < outWidth; x++) {
            size_t displayX = x * displayWidth / outWidth;
            size_t sourceX = displayX;
            size_t sourceY = displayY;
            if (orientation == RLVVideoImageOrientationPortraitBack) {
                sourceX = displayY;
                sourceY = cropHeight - 1 - displayX;
            } else if (orientation == RLVVideoImageOrientationPortraitFront) {
                sourceX = cropWidth - 1 - displayY;
                sourceY = cropHeight - 1 - displayX;
            } else if (mirrored) {
                sourceX = cropWidth - 1 - sourceX;
            }
            size_t sourceCol = cropX + sourceX;
            size_t sourceRow = cropY + sourceY;
            int yValue = luma[sourceRow * lumaStride + sourceCol];
            const uint8_t *chromaPixel = chroma + (sourceRow / 2) * chromaStride + (sourceCol & ~(size_t)1);
            int cb = (int)chromaPixel[0] - 128;
            int cr = (int)chromaPixel[1] - 128;
            int luminance;
            if (fullRange) {
                luminance = yValue;
            } else {
                int scaled = (yValue - 16) * 255;
                luminance = scaled <= 0 ? 0 : (scaled >= 219 * 255 ? 255 : scaled / 219);
            }
            int red = luminance + (cr * 1436) / 1024;
            int green = luminance - (cb * 352) / 1024 - (cr * 731) / 1024;
            int blue = luminance + (cb * 1814) / 1024;
            destination[0] = (uint8_t)(red < 0 ? 0 : (red > 255 ? 255 : red));
            destination[1] = (uint8_t)(green < 0 ? 0 : (green > 255 ? 255 : green));
            destination[2] = (uint8_t)(blue < 0 ? 0 : (blue > 255 ? 255 : blue));
            destination[3] = 255;
            destination += 4;
        }
    }
    CVPixelBufferUnlockBaseAddress(imageBuffer, kCVPixelBufferLock_ReadOnly);

#if !RLV_CLASSIC
    if (!RLVCameraFilterIsValid(filter)) filter = RLVCameraFilterOriginal;
    if (filter != RLVCameraFilterOriginal &&
        !RLVFilterApplyRGBA8888InPlace(pixels, outWidth, outHeight, rowLength, filter)) {
        free(pixels);
        return NULL;
    }
#endif
    CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
    CGDataProviderRef provider = CGDataProviderCreateWithData(NULL, pixels, rowLength * outHeight, RLVFreePixelBytes);
    CGImageRef image = CGImageCreate(outWidth, outHeight, 8, 32, rowLength, colorSpace,
                                     (CGBitmapInfo)kCGImageAlphaNoneSkipLast, provider, NULL, false, kCGRenderingIntentDefault);
    CGDataProviderRelease(provider);
    CGColorSpaceRelease(colorSpace);
#if RLV_CLASSIC
    if (image && filter != RLVCameraFilterOriginal) {
        CGImageRef filtered = RLVCreateFilteredImage(image, filter);
        CGImageRelease(image);
        return filtered;
    }
#endif
    return image;
}

#if !RLV_CLASSIC

static NSData *RLVJPEGDataFromVideoSampleBuffer(CMSampleBufferRef sample,
                                                RLVCaptureOrientation orientation,
                                                BOOL mirrored,
                                                CGFloat zoomFactor,
                                                NSDictionary *gps,
                                                RLVCameraFilter filter)
{
    if (!sample) return nil;
    CGImageRef image = RLVCreateVideoImage(CMSampleBufferGetImageBuffer(sample), zoomFactor, mirrored,
                                               RLVVideoImageOrientationLandscape, 0, filter);
    if (!image) return nil;

    NSMutableData *data = [NSMutableData data];
    CGImageDestinationRef destination = CGImageDestinationCreateWithData(
        (__bridge CFMutableDataRef)data, CFSTR("public.jpeg"), 1, NULL);
    if (!destination) {
        CGImageRelease(image);
        return nil;
    }
    NSMutableDictionary *properties = [NSMutableDictionary dictionary];
    [properties setObject:@(0.9) forKey:(id)kCGImageDestinationLossyCompressionQuality];
    [properties setObject:@(orientation) forKey:(id)kCGImagePropertyOrientation];
    if (gps) [properties setObject:gps forKey:(id)kCGImagePropertyGPSDictionary];
    CGImageDestinationAddImage(destination, image, (__bridge CFDictionaryRef)properties);
    BOOL finalized = CGImageDestinationFinalize(destination);
    CFRelease(destination);
    CGImageRelease(image);
    return finalized ? [NSData dataWithData:data] : nil;
}
#endif

@implementation RLVCaptureController

@synthesize filter = _filter;

- (id)init
{
    self = [super init];
    if (self) {
        _state = RLVCaptureStateIdle;
        _cameraPosition = AVCaptureDevicePositionBack;
        _flashMode = AVCaptureFlashModeAuto;
        _zoomFactor = 1.0;
        _previewVisibleFrame = CGRectZero;
        _requestedZoomFactor = 1.0;
        _maximumZoomFactor = 1.0;
        _motionCaptureEnabled = YES;
        _rollingOrientation = AVCaptureVideoOrientationPortrait;
        _filter = RLVCameraFilterOriginal;
        _supportsFilters = NO;
        _sessionQueue = dispatch_queue_create("com.retrolive.capture.session", DISPATCH_QUEUE_SERIAL);
        _sampleBufferQueue = dispatch_queue_create("com.retrolive.capture.sample-buffers", DISPATCH_QUEUE_SERIAL);
        NSDate *cleanupCutoffDate = [NSDate date];
        _filterPreviewRenderer = [[RLVFilteredPreviewRenderer alloc] init];
        __weak RLVCaptureController *controller = self;
        _filterPreviewRenderer.frameHandler = ^(RLVPreviewImage image, NSUInteger generation) {
            RLVCaptureController *strongController = controller;
            if (!strongController) return;
            if (generation != strongController.filterPreviewRenderer.generation) return;
            if (strongController.filter == RLVCameraFilterOriginal) return;
            if (strongController.state != RLVCaptureStateRunning &&
                strongController.state != RLVCaptureStateCapturing) return;
            if ([strongController.delegate respondsToSelector:
                 @selector(captureController:didRenderFilteredPreviewImage:)]) {
                [strongController.delegate captureController:strongController
                                didRenderFilteredPreviewImage:image];
            }
        };
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                       dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_BACKGROUND, 0), ^{
            [controller removeAbandonedRollingFilesBeforeDate:cleanupCutoffDate];
        });
    }
    return self;
}

- (void)prepareWithCompletion:(void (^)(NSError *error))completion
{
    if (self.state != RLVCaptureStateIdle && self.state != RLVCaptureStateFailed) {
        if (completion) {
            completion(nil);
        }
        return;
    }
    [self updateState:RLVCaptureStatePreparing];
    dispatch_async(_sessionQueue, ^{
        NSError *error = nil;
        AVCaptureSession *session = [[AVCaptureSession alloc] init];
        if ([session canSetSessionPreset:AVCaptureSessionPresetHigh]) {
            session.sessionPreset = AVCaptureSessionPresetHigh;
#if RLV_CLASSIC
        } else if ([session canSetSessionPreset:AVCaptureSessionPresetPhoto]) {
            session.sessionPreset = AVCaptureSessionPresetPhoto;
#endif
        }

        AVCaptureDevice *device = [self cameraWithPosition:AVCaptureDevicePositionBack];
        AVCaptureDeviceInput *input = device ? [AVCaptureDeviceInput deviceInputWithDevice:device error:&error] : nil;
#if RLV_CLASSIC
        AVCaptureStillImageOutput *output = [[AVCaptureStillImageOutput alloc] init];
        output.outputSettings = [NSDictionary dictionaryWithObject:AVVideoCodecJPEG forKey:AVVideoCodecKey];
        AVCaptureMovieFileOutput *movieOutput = nil;
#endif
        AVCaptureVideoDataOutput *videoDataOutput = nil;
        AVCaptureAudioDataOutput *audioDataOutput = nil;
        AVCaptureDevice *audioDevice = [AVCaptureDevice defaultDeviceWithMediaType:AVMediaTypeAudio];
        AVCaptureDeviceInput *audioInput = audioDevice ? [AVCaptureDeviceInput deviceInputWithDevice:audioDevice error:NULL] : nil;
        [session beginConfiguration];
        if (input && [session canAddInput:input]) {
            [session addInput:input];
        } else if (error == nil) {
            error = [self errorWithCode:1 description:NSLocalizedString(@"capture.error.rear_camera", nil)];
        }
#if RLV_CLASSIC
        if (error == nil && [session canAddOutput:output]) {
            [session addOutput:output];
        } else if (error == nil) {
            error = [self errorWithCode:2 description:NSLocalizedString(@"capture.error.still_output", nil)];
        }
#endif
        if (error == nil && audioInput && [session canAddInput:audioInput]) {
            [session addInput:audioInput];
        }
        if (error == nil) {
#if RLV_CLASSIC
            // Classic keeps the native photo pipeline; Live rolling frames share
            // the same session in the Photo preset.
            NSString *videoPreset = AVCaptureSessionPresetPhoto;
#else
            // Legacy iOS 6 / iPhone 4S captures both Live stills and rolling
            // motion from High-preset video frames. This avoids the system
            // shutter sound and its ~2s microphone interruption entirely.
            NSString *videoPreset = AVCaptureSessionPresetHigh;
#endif
            AVCaptureVideoDataOutput *frames = [[AVCaptureVideoDataOutput alloc] init];
            frames.alwaysDiscardsLateVideoFrames = YES;
            if ([session canAddOutput:frames]) {
                [session addOutput:frames];
                NSNumber *videoRange = @(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange);
                NSArray *formats = frames.availableVideoCVPixelFormatTypes;
                if ([formats containsObject:videoRange]) {
                    frames.videoSettings = @{(id)kCVPixelBufferPixelFormatTypeKey: videoRange};
                }
                if ([session canSetSessionPreset:videoPreset]) {
                    session.sessionPreset = videoPreset;
                    [frames setSampleBufferDelegate:self queue:_sampleBufferQueue];
                    videoDataOutput = frames;
                    AVCaptureAudioDataOutput *audioFrames = [[AVCaptureAudioDataOutput alloc] init];
                    if (audioInput && [session.inputs containsObject:audioInput] && [session canAddOutput:audioFrames]) {
                        [session addOutput:audioFrames];
                        [audioFrames setSampleBufferDelegate:self queue:_sampleBufferQueue];
                        audioDataOutput = audioFrames;
                    }
                } else {
                    [session removeOutput:frames];
                }
            }
        }
        if (error == nil && !videoDataOutput) {
#if RLV_CLASSIC
            AVCaptureMovieFileOutput *movie = [[AVCaptureMovieFileOutput alloc] init];
            movie.maxRecordedDuration = CMTimeMakeWithSeconds(RLVMaximumRollingSegmentSeconds, 600);
            if ([session canAddOutput:movie]) {
                [session addOutput:movie];
                movieOutput = movie;
            }
#else
            error = [self errorWithCode:2 description:NSLocalizedString(@"capture.error.still_output", nil)];
#endif
        }
        [session commitConfiguration];
#if RLV_CLASSIC
        BOOL motionCaptureAvailable = videoDataOutput != nil || movieOutput != nil;
#else
        BOOL motionCaptureAvailable = videoDataOutput != nil;
#endif

        if (error == nil) {
            self.session = session;
            self.videoInput = input;
            self.videoDataOutput = videoDataOutput;
            self.audioDataOutput = audioDataOutput;
            self.supportsFilters = videoDataOutput != nil;
            if (!self.supportsFilters) {
                @synchronized(self) {
                    _filter = RLVCameraFilterOriginal;
                }
                [self.filterPreviewRenderer reset];
            }
#if RLV_CLASSIC
            self.stillImageOutput = output;
            self.movieFileOutput = movieOutput;
            [self.microphoneSession stopRunning];
            self.microphoneSession = nil;
#endif
            _motionCaptureEnabled = motionCaptureAvailable;
            self.cameraPosition = [device position];
            self.previewLayer = [AVCaptureVideoPreviewLayer layerWithSession:session];
            self.previewLayer.videoGravity = AVLayerVideoGravityResizeAspectFill;
            if ([device hasFlash] && [device isFlashModeSupported:AVCaptureFlashModeAuto] && [device lockForConfiguration:NULL]) {
                device.flashMode = AVCaptureFlashModeAuto;
                [device unlockForConfiguration];
            }
            [self resetFocusAndExposureForDevice:device];
            self.maximumZoomFactor = [self maximumZoomFactorForActiveCapturePipeline];
            [self applyZoomFactorOnSessionQueue:1.0 requestGeneration:0];
            [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(sessionRuntimeError:)
                                                         name:AVCaptureSessionRuntimeErrorNotification object:session];
            [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(sessionWasInterrupted:)
                                                         name:AVCaptureSessionWasInterruptedNotification object:session];
            [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(sessionInterruptionEnded:)
                                                         name:AVCaptureSessionInterruptionEndedNotification object:session];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (error) {
                [self updateState:RLVCaptureStateFailed];
                [self notifyError:error];
            } else {
                [self updateState:RLVCaptureStateIdle];
                if (!motionCaptureAvailable &&
                    [self.delegate respondsToSelector:@selector(captureController:didChangeMotionCaptureEnabled:)]) {
                    [self.delegate captureController:self didChangeMotionCaptureEnabled:NO];
                }
            }
            if (completion) {
                completion(error);
            }
        });
    });
}

- (void)startRunning
{
    NSUInteger generation = self.sessionRequestGeneration + 1;
    self.sessionRequestGeneration = generation;
    [self updatePreviewFrameReady:NO];

    dispatch_async(_sessionQueue, ^{
        self.wantsSessionRunning = YES;
        self.sessionStartGeneration = generation;
        self.sessionStartPending = NO;
        [self beginSessionStartOnSessionQueue];
    });
    [self startLocationUpdates];
}

- (void)startLocationUpdates
{
    self.wantsLocationUpdates = YES;
    // Only onboarding may prompt. On iOS 6/7 even starting updates can ask.
    CLAuthorizationStatus status = [CLLocationManager authorizationStatus];
    if (status == kCLAuthorizationStatusNotDetermined || status == kCLAuthorizationStatusDenied ||
        status == kCLAuthorizationStatusRestricted) {
        [self.locationManager stopUpdatingLocation];
        self.latestLocation = nil;
        return;
    }
    if (!self.locationManager) {
        self.locationManager = [[CLLocationManager alloc] init];
        self.locationManager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters;
        self.locationManager.delegate = self;
    }
    [self.locationManager startUpdatingLocation];
}

- (void)stopLocationUpdates
{
    self.wantsLocationUpdates = NO;
    [self.locationManager stopUpdatingLocation];
    self.latestLocation = nil;
}

- (void)locationManager:(CLLocationManager *)manager didChangeAuthorizationStatus:(CLAuthorizationStatus)status
{
    if (status == kCLAuthorizationStatusNotDetermined || status == kCLAuthorizationStatusDenied ||
        status == kCLAuthorizationStatusRestricted) {
        [manager stopUpdatingLocation];
        self.latestLocation = nil;
    } else if (self.wantsLocationUpdates) {
        [manager startUpdatingLocation];
    }
}

- (void)locationManager:(CLLocationManager *)manager didUpdateLocations:(NSArray *)locations
{
    if (!self.wantsLocationUpdates) return;
    for (CLLocation *location in locations) {
        if (!CLLocationCoordinate2DIsValid(location.coordinate) ||
            !(location.horizontalAccuracy >= 0 && location.horizontalAccuracy <= RLVMaximumLocationAccuracy)) continue;
        if (!self.latestLocation || [location.timestamp compare:self.latestLocation.timestamp] != NSOrderedAscending) {
            self.latestLocation = location;
        }
    }
}

- (void)locationManager:(CLLocationManager *)manager didFailWithError:(NSError *)error
{
    if ([error.domain isEqualToString:kCLErrorDomain] && error.code == kCLErrorDenied) {
        [manager stopUpdatingLocation];
        self.latestLocation = nil;
    }
}

- (CLLocation *)locationForShutterDate:(NSDate *)shutterDate
{
    CLLocation *location = self.latestLocation;
    CLAuthorizationStatus status = [CLLocationManager authorizationStatus];
    if (!location || status == kCLAuthorizationStatusDenied || status == kCLAuthorizationStatusRestricted ||
        status == kCLAuthorizationStatusNotDetermined) return nil;
    NSTimeInterval age = [shutterDate timeIntervalSinceDate:location.timestamp];
    if (age < 0.0 || age > RLVMaximumLocationAge) return nil;
    return location;
}

- (NSDictionary *)GPSMetadataForLocation:(CLLocation *)location
{
    CLLocationCoordinate2D coordinate = location.coordinate;
    NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
    formatter.locale = [[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
    formatter.dateFormat = @"yyyy:MM:dd";
    NSString *date = [formatter stringFromDate:location.timestamp];
    formatter.dateFormat = @"HH:mm:ss.SSS";
    NSString *time = [formatter stringFromDate:location.timestamp];
    NSMutableDictionary *gps = [@{
        (id)kCGImagePropertyGPSLatitude: @(fabs(coordinate.latitude)),
        (id)kCGImagePropertyGPSLatitudeRef: coordinate.latitude < 0 ? @"S" : @"N",
        (id)kCGImagePropertyGPSLongitude: @(fabs(coordinate.longitude)),
        (id)kCGImagePropertyGPSLongitudeRef: coordinate.longitude < 0 ? @"W" : @"E",
        (id)kCGImagePropertyGPSDateStamp: date,
        (id)kCGImagePropertyGPSTimeStamp: time
    } mutableCopy];
    if (location.verticalAccuracy >= 0 && isfinite(location.altitude)) {
        gps[(id)kCGImagePropertyGPSAltitude] = @(fabs(location.altitude));
        gps[(id)kCGImagePropertyGPSAltitudeRef] = @(location.altitude < 0 ? 1 : 0);
    }
    return gps;
}

- (void)beginSessionStartOnSessionQueue
{
    if (self.sessionStartPending || !self.wantsSessionRunning || !self.session) return;
    NSUInteger generation = self.sessionStartGeneration;
    if (generation != self.sessionRequestGeneration) return;

    self.sessionStartPending = YES;
    self.sessionReady = NO;
    self.sessionReceivedVideoFrame = NO;
    [self startSessionOnSessionQueueForGeneration:generation remainingRetries:3];
}

- (void)startSessionOnSessionQueueForGeneration:(NSUInteger)generation remainingRetries:(NSUInteger)remainingRetries
{
    if (generation != self.sessionRequestGeneration || !self.sessionStartPending) return;
    BOOL wasRunning = [self.session isRunning];
    if (!wasRunning || [self.session isInterrupted]) {
        if (wasRunning) {
            [self.session stopRunning];
        }
        if ([self.session isInterrupted]) {
            // The library's AVPlayer can leave the shared audio session active
            // after its player is torn down. Deactivate it before restarting so
            // the capture session can reclaim the microphone.
            [[AVAudioSession sharedInstance] setActive:NO error:NULL];
        }
        [self.session startRunning];
    }
    if (generation != self.sessionRequestGeneration) return;

    BOOL interrupted = [self.session isInterrupted];
    if (interrupted) {
        // The interruption-ended notification can arrive after the app becomes active.
        [self markSessionInterruptedOnSessionQueue];
    } else if ([self.session isRunning]) {
        self.sessionStartPending = NO;
        self.sessionReady = YES;
        if (!wasRunning) [self resetFocusAndExposureForDevice:self.videoInput.device];
        [self startRollingRecording];
        RLVCaptureState runningState = self.pendingEvent ? RLVCaptureStateCapturing : RLVCaptureStateRunning;
        BOOL waitsForVideoFrame = self.videoDataOutput != nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (generation != self.sessionRequestGeneration) return;

            AVCaptureConnection *previewConnection = self.previewLayer.connection;
            if (previewConnection && ![previewConnection isEnabled]) previewConnection.enabled = YES;
            if (self.previewNeedsRefresh) {
                // A healthy preview connection resumes with its session. On
                // older devices, disconnecting and recreating it while the
                // session is running can block the main thread for seconds.
                if (!previewConnection || ![previewConnection isActive] || ![previewConnection isEnabled]) {
                    [self refreshPreviewLayer];
                    previewConnection = self.previewLayer.connection;
                    if (previewConnection && ![previewConnection isEnabled]) previewConnection.enabled = YES;
                }
                self.previewNeedsRefresh = NO;
            }

            [self updatePreviewFrameReady:!waitsForVideoFrame];
            [self updateState:runningState];
            if (waitsForVideoFrame) [self waitForPreviewFrameForGeneration:generation];
        });
        return;
    }

    if (interrupted || remainingRetries > 0) {
        // A resumed session can stay interrupted until the previous owner's
        // media resources are released. Keep checking even if no end
        // notification arrives; a newer lifecycle request cancels this retry.
        NSUInteger nextRetries = interrupted ? remainingRetries : remainingRetries - 1;
        NSUInteger retry = ++self.sessionRetrySequence;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), _sessionQueue, ^{
            if (self.sessionRetrySequence == retry) {
                [self startSessionOnSessionQueueForGeneration:generation remainingRetries:nextRetries];
            }
        });
        return;
    }

    self.sessionStartPending = NO;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (generation != self.sessionRequestGeneration) return;
        [self updateState:RLVCaptureStateFailed];
        [self notifyError:[self errorWithCode:5 description:NSLocalizedString(@"capture.error.session_failed", nil)]];
    });
}

- (void)stopRunning
{
    [self stopSessionWithState:RLVCaptureStateIdle];
}

- (void)interrupt
{
    [self stopSessionWithState:RLVCaptureStateInterrupted];
}

- (void)stopSessionWithState:(RLVCaptureState)state
{
    [self stopLocationUpdates];
    NSUInteger generation = self.sessionRequestGeneration + 1;
    self.sessionRequestGeneration = generation;
    [self updatePreviewFrameReady:NO];

    self.previewNeedsRefresh = YES;
    [self.filterPreviewRenderer reset];
    BOOL resetZoom = state == RLVCaptureStateIdle;
    NSUInteger zoomGeneration = resetZoom ? [self recordZoomTargetOnMainThread:1.0] : 0;
    dispatch_async(_sessionQueue, ^{
        self.wantsSessionRunning = NO;
        self.sessionStartPending = NO;
        self.sessionReady = NO;
        self.sessionReceivedVideoFrame = NO;
        self.cameraSwitchAwaitingFirstFrame = NO;
        [self clearLatestVideoSampleBuffer];
        [self resetFocusAndExposureForDevice:self.videoInput.device];
        if (resetZoom) [self applyZoomFactorOnSessionQueue:1.0 requestGeneration:zoomGeneration];
        [self stopRollingRecording];
#if RLV_CLASSIC
        [self.microphoneSession stopRunning];
#endif
        // An interrupted session can still have a pending start request in AVFoundation.
        if ([self.session isRunning] || [self.session isInterrupted]) {
            [self.session stopRunning];
        }
    });
    [self updateState:state];
}

- (void)refreshPreviewLayer
{
    NSAssert([NSThread isMainThread], @"Preview layers must be refreshed on the main thread");
    AVCaptureSession *session = self.session;
    if (!session) return;
    AVCaptureVideoPreviewLayer *previousLayer = self.previewLayer;

    // Release the old preview connection before forming a new one. Keeping
    // two preview connections around during recovery can leave the new layer
    // without live video on older devices.
    [previousLayer removeFromSuperlayer];
    previousLayer.session = nil;

    AVCaptureVideoPreviewLayer *replacementLayer = [AVCaptureVideoPreviewLayer layerWithSession:session];
    replacementLayer.videoGravity = AVLayerVideoGravityResizeAspectFill;
    self.previewLayer = replacementLayer;

    [self requestZoomFactor:self.requestedZoomFactor];
}

- (void)updateVideoOrientation:(AVCaptureVideoOrientation)videoOrientation
{
    dispatch_async(_sessionQueue, ^{
        if (self.rollingOrientation == videoOrientation) return;
        self.rollingOrientation = videoOrientation;
        if (self.pendingEvent) return;
        if (self.recordingURL) {
            [self stopRollingRecording];
        } else if (self.wantsSessionRunning) {
            [self startRollingRecording];
        }
    });
}

- (RLVCameraFilter)filter
{
    @synchronized(self) {
        return _filter;
    }
}

- (void)setFilter:(RLVCameraFilter)filter
{
    if (!RLVCameraFilterIsValid(filter)) filter = RLVCameraFilterOriginal;
    @synchronized(self) {
        if (_filter == filter) return;
        _filter = filter;
    }
    [self.filterPreviewRenderer reset];
    if (!self.supportsFilters) return;
    dispatch_async(_sessionQueue, ^{
        if (!self.sessionReady || self.pendingEvent || self.cameraSwitchPending) return;
        if (self.filter != filter) return;
        if (self.recordingURL && self.frameRecorder.filter == filter) return;
        if (self.recordingURL) {
            [self stopRollingRecording];
        }
    });
}

- (void)setMotionCaptureEnabled:(BOOL)motionCaptureEnabled
{
    if (_motionCaptureEnabled == motionCaptureEnabled) return;
    _motionCaptureEnabled = motionCaptureEnabled;
    dispatch_async(_sessionQueue, ^{
        if (!motionCaptureEnabled) {
            [self stopRollingRecording];
#if RLV_CLASSIC
            [self.microphoneSession stopRunning];
#else
            AVCaptureConnection *audioConnection = [self.audioDataOutput connectionWithMediaType:AVMediaTypeAudio];
            if (audioConnection) audioConnection.enabled = NO;
#endif
        }
        if (motionCaptureEnabled) {
            [self startRollingRecording];
        }
    });
}

- (void)capturePhotoWithOrientation:(RLVCaptureOrientation)orientation
                   videoOrientation:(AVCaptureVideoOrientation)videoOrientation
                         aspectRatio:(NSString *)aspectRatio
{
    if (self.state != RLVCaptureStateRunning) {
        return;
    }

    RLVCaptureEvent *event = [[RLVCaptureEvent alloc] init];
    event.assetId = [[[NSUUID UUID] UUIDString] uppercaseString];
    event.shutterTimestamp = [NSDate date];
    CLLocation *location = [self locationForShutterDate:event.shutterTimestamp];
    event.orientation = orientation;
    event.cameraPosition = self.cameraPosition;
    event.mirrored = self.cameraPosition == AVCaptureDevicePositionFront;
    event.flashMode = [self stringForFlashMode:self.flashMode];
    event.aspectRatio = aspectRatio ?: @"4:3";
    RLVCameraFilter filterSnapshot = self.filter;
    self.pendingEvent = event;
    self.pendingPhotoData = nil;
    self.pendingMotionURL = nil;
    self.pendingMotionFinished = NO;
    self.pendingMotionRequested = self.isMotionCaptureEnabled && self.isRecordingMotion;
    self.pendingMotionSourceReady = NO;
    self.pendingSourceStillImageTimeSeconds = 0.0;
#if RLV_PERFORMANCE_DIAGNOSTICS
    event.performanceTrace = [[RLVPerformanceTrace alloc] initWithKind:@"capture" identifier:event.assetId context:@{
        @"live_enabled": @(self.isMotionCaptureEnabled),
        @"motion_requested": @(self.pendingMotionRequested),
        @"camera": event.cameraPosition == AVCaptureDevicePositionFront ? @"front" : @"back",
        @"ratio": event.aspectRatio,
        @"flash": event.flashMode,
        @"filter": RLVCameraFilterIdentifier(filterSnapshot),
        @"rolling": @(self.recordingURL != nil)
    }];
#endif
    [self updateState:RLVCaptureStateCapturing];

    dispatch_async(_sessionQueue, ^{
        RLVPerfMark(event, @"session_start");
        if (!self.sessionReady || [self.session isInterrupted]) {
            [self failPendingCapture:[self errorWithCode:6 description:NSLocalizedString(@"capture.error.still_connection", nil)]];
            return;
        }
#if RLV_CLASSIC
        AVCaptureConnection *connection = [self.stillImageOutput connectionWithMediaType:AVMediaTypeVideo];
        if (connection == nil || ![connection isEnabled] || ![connection isActive]) {
            [self failPendingCapture:[self errorWithCode:6 description:NSLocalizedString(@"capture.error.still_connection", nil)]];
            return;
        }
        if ([connection isVideoOrientationSupported]) {
            connection.videoOrientation = videoOrientation;
        }
        if ([connection isVideoMirroringSupported]) {
            connection.videoMirrored = event.isMirrored;
        }
        if ([self usesSoftwareZoomForCurrentDevice]) {
            connection.videoScaleAndCropFactor = MIN(self.zoomFactor, connection.videoMaxScaleAndCropFactor);
        }
        [self.stillImageOutput captureStillImageAsynchronouslyFromConnection:connection
                                                           completionHandler:^(CMSampleBufferRef buffer, NSError *error) {
            if (buffer && location) {
                // AVFoundation merges metadata attachments into the JPEG without recompression.
                NSDictionary *gps = [self GPSMetadataForLocation:location];
                CMSetAttachment(buffer, kCGImagePropertyGPSDictionary,
                                (__bridge CFDictionaryRef)gps, kCMAttachmentMode_ShouldPropagate);
            }
            NSData *data = buffer ? [AVCaptureStillImageOutput jpegStillImageNSDataRepresentation:buffer] : nil;
            CMTime presentationTime = buffer ? CMSampleBufferGetPresentationTimeStamp(buffer) : kCMTimeInvalid;
            void (^deliver)(NSData *) = ^(NSData *finalData) {
                dispatch_async(self->_sessionQueue, ^{
                    if (self.pendingEvent != event) return;
                    if (!finalData) {
                        [self failPendingCapture:error ?: [self errorWithCode:3 description:NSLocalizedString(@"capture.error.no_jpeg", nil)]];
                        return;
                    }
                    RLVPerfMark(event, @"jpeg_ready");
                    [self applyStillImagePresentationTime:presentationTime toEvent:event];
                    self.pendingPhotoData = finalData;
                    [self beginPendingMotionExportIfReady];
                    if (self.pendingMotionFinished) {
                        [self completePendingCaptureWithMotionURL:nil];
                    }
                });
            };
            if (data && filterSnapshot != RLVCameraFilterOriginal) {
                dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                    @autoreleasepool {
                        NSData *filteredData = RLVFilterJPEGDataPreservingMetadata(data, filterSnapshot);
                        if (filteredData.length) {
                            deliver(filteredData);
                        } else {
                            NSLog(@"RetroLive: keeping unfiltered still after filter encode failure");
                            deliver(data);
                        }
                    }
                });
            } else {
                // Original keeps the native still path: return straight to the
                // session queue without a background-queue round trip.
                deliver(data);
            }
        }];
        if (self.pendingMotionRequested && self.recordingURL) {
            [self scheduleRollingStopTimeoutForEvent:event];
        } else {
            self.pendingMotionFinished = YES;
        }
#else
        [self capturePhotoFromVideoFrameForEvent:event location:location filter:filterSnapshot];
#endif
    });
}

- (void)scheduleRollingStopTimeoutForEvent:(RLVCaptureEvent *)event
{
    NSTimeInterval timeout = self.videoDataOutput ? RLVPendingCaptureTimeoutSeconds : RLVTargetPostRollSeconds;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(timeout * NSEC_PER_SEC)), _sessionQueue, ^{
        if (self.pendingEvent == event && self.recordingURL) {
            RLVPerfMark(event, @"stop_recording_requested");
            [self stopRollingRecording];
        }
    });
}

- (void)clearLatestVideoSampleBuffer
{
    @synchronized (self) {
        if (_latestVideoSampleBuffer) CFRelease(_latestVideoSampleBuffer);
        _latestVideoSampleBuffer = NULL;
    }
}

#if !RLV_CLASSIC
- (void)capturePhotoFromVideoFrameForEvent:(RLVCaptureEvent *)event
                                  location:(CLLocation *)location
                                    filter:(RLVCameraFilter)filter
{
    CMSampleBufferRef sample = _latestVideoSampleBuffer;
    if (!sample || !CMSampleBufferDataIsReady(sample)) {
        [self failPendingCapture:[self errorWithCode:3 description:NSLocalizedString(@"capture.error.no_jpeg", nil)]];
        return;
    }
    CMTime presentationTime = CMSampleBufferGetPresentationTimeStamp(sample);
    if (!CMTIME_IS_NUMERIC(presentationTime)) {
        [self failPendingCapture:[self errorWithCode:3 description:NSLocalizedString(@"capture.error.no_jpeg", nil)]];
        return;
    }
    // Anchor the Live window at shutter time, before JPEG encoding. Waiting for
    // the JPEG callback delays the stop target by the encode time and clips
    // post-roll audio on slower devices.
    [self applyStillImagePresentationTime:presentationTime toEvent:event];
    (void)CFRetain(sample);
    NSDictionary *gps = location ? [self GPSMetadataForLocation:location] : nil;
    RLVCaptureOrientation orientation = event.orientation;
    BOOL mirrored = event.isMirrored;
    CGFloat zoomFactor = ([self usesSoftwareZoomForCurrentDevice] && isfinite(self.zoomFactor))
        ? self.zoomFactor : 1.0;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        RLVPerfMark(event, @"jpeg_encode_started");
        NSData *data = RLVJPEGDataFromVideoSampleBuffer(sample, orientation, mirrored, zoomFactor, gps, filter);
        RLVPerfMark(event, @"jpeg_encode_finished");
        CFRelease(sample);
        dispatch_async(self->_sessionQueue, ^{
            if (self.pendingEvent != event) return;
            if (!data) {
                [self failPendingCapture:[self errorWithCode:3 description:NSLocalizedString(@"capture.error.no_jpeg", nil)]];
                return;
            }
            RLVPerfMark(event, @"jpeg_ready");
            self.pendingPhotoData = data;
            [self beginPendingMotionExportIfReady];
            if (self.pendingMotionFinished) {
                [self completePendingCaptureWithMotionURL:nil];
            }
        });
    });
    if (self.pendingMotionRequested && self.recordingURL) {
        [self scheduleRollingStopTimeoutForEvent:event];
    } else {
        self.pendingMotionFinished = YES;
    }
}
#endif

#if RLV_CLASSIC
- (BOOL)isRecordingMotion
{
    return self.videoDataOutput ? self.frameRecorder.isRecording : [self.movieFileOutput isRecording];
}
#else
- (BOOL)isRecordingMotion
{
    return self.frameRecorder.isRecording;
}
#endif

- (CGImageRef)copyLatestPreviewSnapshotImage
{
    CMSampleBufferRef sample = NULL;
    @synchronized (self) {
        if (_latestVideoSampleBuffer) sample = (CMSampleBufferRef)CFRetain(_latestVideoSampleBuffer);
    }
    if (!sample) return NULL;
    RLVVideoImageOrientation orientation = self.cameraPosition == AVCaptureDevicePositionFront
        ? RLVVideoImageOrientationPortraitFront : RLVVideoImageOrientationPortraitBack;
    RLVCameraFilter activeFilter = self.filter;
    CGImageRef image = RLVCreateVideoImage(CMSampleBufferGetImageBuffer(sample), 1.0, NO, orientation, 480,
                                           activeFilter);
    CFRelease(sample);
    return image;
}

- (void)switchCamera
{
    if (self.state != RLVCaptureStateRunning) {
        return;
    }
    self.switchingCamera = YES;
    [self.filterPreviewRenderer reset];
    self.cameraSwitchZoomRequestGeneration = [self recordZoomTargetOnMainThread:1.0];
    dispatch_async(_sessionQueue, ^{
        if (self.recordingURL) {
            self.cameraSwitchPending = YES;
            [self stopRollingRecording];
            return;
        }
        [self performCameraSwitch];
    });
}

- (void)performCameraSwitch
{
        AVCaptureDevicePosition desired = self.cameraPosition == AVCaptureDevicePositionBack
            ? AVCaptureDevicePositionFront : AVCaptureDevicePositionBack;
        AVCaptureDevice *previousDevice = self.videoInput.device;
        AVCaptureDevice *device = [self cameraWithPosition:desired];
        NSError *error = nil;
        AVCaptureDeviceInput *input = device ? [AVCaptureDeviceInput deviceInputWithDevice:device error:&error] : nil;
        if (!input) {
            [self finishZoomRequestWithAppliedFactor:self.zoomFactor
                                       maximumFactor:self.maximumZoomFactor
                                    requestGeneration:self.cameraSwitchZoomRequestGeneration];
            dispatch_async(dispatch_get_main_queue(), ^{
                self.switchingCamera = NO;
                [self notifyError:error ?: [self errorWithCode:4 description:NSLocalizedString(@"capture.error.unavailable", nil)]];
            });
            self.cameraSwitchPending = NO;
            return;
        }
        [self resetFocusAndExposureForDevice:previousDevice];
        [self.session beginConfiguration];
        [self.session removeInput:self.videoInput];
        if ([self.session canAddInput:input]) {
            [self.session addInput:input];
            self.videoInput = input;
            self.cameraPosition = desired;
            if (desired == AVCaptureDevicePositionFront) _flashMode = AVCaptureFlashModeOff;
        } else {
            [self.session addInput:self.videoInput];
        }
        [self.session commitConfiguration];
        if (self.cameraPosition == desired) {
            [self clearLatestVideoSampleBuffer];
            self.cameraSwitchAwaitingFirstFrame = self.videoDataOutput != nil;
            [self resetFocusAndExposureForDevice:device];
            self.maximumZoomFactor = [self maximumZoomFactorForActiveCapturePipeline];
            [self applyZoomFactorOnSessionQueue:1.0
                              requestGeneration:self.cameraSwitchZoomRequestGeneration];
            dispatch_async(dispatch_get_main_queue(), ^{
                self.switchingCamera = NO;
                if ([self.delegate respondsToSelector:@selector(captureController:didChangeCameraPosition:)]) {
                    [self.delegate captureController:self didChangeCameraPosition:desired];
                }
            });
        } else {
            self.cameraSwitchAwaitingFirstFrame = NO;
            [self finishZoomRequestWithAppliedFactor:self.zoomFactor
                                       maximumFactor:self.maximumZoomFactor
                                    requestGeneration:self.cameraSwitchZoomRequestGeneration];
            dispatch_async(dispatch_get_main_queue(), ^{
                self.switchingCamera = NO;
                [self updateState:self.state];
            });
        }
        self.cameraSwitchPending = NO;
}

- (BOOL)usesSoftwareZoom
{
    return [self usesSoftwareZoomForCurrentDevice];
}

- (BOOL)usesSoftwareZoomForCurrentDevice
{
    AVCaptureDevice *device = self.videoInput.device;
#if RLV_CLASSIC
    return device != nil && self.videoDataOutput != nil &&
        ![device respondsToSelector:@selector(videoZoomFactor)];
#else
    return device != nil && ![device respondsToSelector:@selector(videoZoomFactor)];
#endif
}

- (void)startFrameAudioIfNeeded
{
#if RLV_CLASSIC
    if (!self.audioDataOutput) return;
    if (!self.microphoneSession) {
        // Some Photo configurations leave the microphone connection enabled
        // but inactive for the entire session. Reuse the same mic and output
        // in an audio-only session, keeping the camera in Photo mode.
        AVCaptureConnection *mic = [self.audioDataOutput connectionWithMediaType:AVMediaTypeAudio];
        // The Photo + video-frame pipeline keeps its audio connection in an
        // unusable state that can transiently report active. Always move the
        // microphone/output into the dedicated audio session for this pipeline.
        BOOL usesFramePipeline = self.videoDataOutput != nil;
        if (!mic.isEnabled || (mic.isActive && !usesFramePipeline)) return;
        AVCaptureInputPort *port = [mic.inputPorts lastObject];
        AVCaptureInput *input = port.input;
        if (!input) return;
        [self.session beginConfiguration];
        [self.session removeOutput:self.audioDataOutput];
        [self.session removeInput:input];
        [self.session commitConfiguration];

        AVCaptureSession *audio = [[AVCaptureSession alloc] init];
        if ([audio canAddInput:input]) [audio addInput:input];
        if (![audio.inputs containsObject:input] || ![audio canAddOutput:self.audioDataOutput]) {
            NSLog(@"RetroLive: unable to configure the microphone for motion capture");
            self.audioDataOutput = nil;
            return;
        }
        [audio addOutput:self.audioDataOutput];
        self.microphoneSession = audio;
    }
    if (!self.microphoneSession.isRunning && !self.microphoneSession.isInterrupted) {
        [self.microphoneSession startRunning];
    }
#else
    // Legacy uses a single High-preset session with both video and audio
    // outputs; the microphone connection stays active with the session.
    AVCaptureConnection *mic = [self.audioDataOutput connectionWithMediaType:AVMediaTypeAudio];
    if (mic && !mic.isEnabled) mic.enabled = YES;
#endif
}

- (void)startFrameRecorderRollingWithURL:(NSURL *)url connection:(AVCaptureConnection *)connection
{
    // Keep the inexpensive native landscape buffers and rotate/mirror the
    // movie using its track transform instead of rotating each pixel buffer.
    if ([connection isVideoOrientationSupported]) connection.videoOrientation = AVCaptureVideoOrientationLandscapeRight;
    if ([connection isVideoMirroringSupported]) {
        connection.automaticallyAdjustsVideoMirroring = NO;
        connection.videoMirrored = NO;
    }
    // Audio can become active after the first video frame. The writer
    // must reserve its audio input before startWriting, even in that gap.
    __weak RLVCaptureController *controller = self;
    RLVFrameMovieRecorder *recorder = [[RLVFrameMovieRecorder alloc] initWithURL:url
        orientation:self.rollingOrientation mirrored:self.cameraPosition == AVCaptureDevicePositionFront
        audioEnabled:self.audioDataOutput != nil
        maximumDuration:RLVMaximumRollingSegmentSeconds
        completion:^(NSURL *outputURL, NSError *error) {
            RLVCaptureController *strongController = controller;
            if (!strongController) return;
            dispatch_async(strongController->_sessionQueue, ^{
                if (![outputURL isEqual:strongController.recordingURL]) {
                    [[NSFileManager defaultManager] removeItemAtURL:outputURL error:NULL];
                    return;
                }
                strongController.frameRecorder = nil;
                [strongController finishRollingRecordingAtURL:outputURL error:error];
            });
        }];
    recorder.filter = self.filter;
    if ([self usesSoftwareZoomForCurrentDevice]) {
        recorder.softwareZoomFactor = self.zoomFactor;
    }
    self.frameRecorder = recorder;
}

- (void)startRollingRecording
{
    if (!self.isMotionCaptureEnabled || !self.sessionReady ||
        self.sessionStartGeneration != self.sessionRequestGeneration ||
        ![self.session isRunning] || [self.session isInterrupted] ||
        self.pendingEvent) return;
    if (self.recordingURL) {
        if (self.frameRecorder.isRecording) return;
        // A previous segment may still be finalizing when the session restarts
        // (for example after returning from the library or foreground). Detach
        // it so rolling motion can resume immediately; its completion ignores
        // the mismatched URL and removes the abandoned temporary file.
        self.recordingURL = nil;
        self.frameRecorder = nil;
    }
#if RLV_CLASSIC
    AVCaptureOutput *motionOutput = self.videoDataOutput ?: (AVCaptureOutput *)self.movieFileOutput;
#else
    AVCaptureOutput *motionOutput = self.videoDataOutput;
#endif
    AVCaptureConnection *connection = [motionOutput connectionWithMediaType:AVMediaTypeVideo];
    if (connection == nil || ![connection isEnabled] || ![connection isActive]) {
#if RLV_CLASSIC
        [self.microphoneSession stopRunning];
#endif
        _motionCaptureEnabled = NO;
        NSLog(@"RetroLive: disabling motion capture because the video output connection is unavailable");
        dispatch_async(dispatch_get_main_queue(), ^{
            if ([self.delegate respondsToSelector:@selector(captureController:didChangeMotionCaptureEnabled:)]) {
                [self.delegate captureController:self didChangeMotionCaptureEnabled:NO];
            }
        });
        return;
    }
    [self startFrameAudioIfNeeded];
    NSURL *url = [self uniqueRollingURLWithPrefix:@"segment"];
    self.recordingURL = url;
    self.rollingURL = url;
    self.rollingStartedAt = [NSDate date];
    self.rollingPresentationStartTime = kCMTimeInvalid;
    self.rollingLatestVideoSampleTime = -1.0;
    self.rollingLatestAudioSampleTime = -1.0;
    self.rollingStopTargetSourceTime = 0.0;
#if RLV_CLASSIC
    if (self.videoDataOutput) {
        [self startFrameRecorderRollingWithURL:url connection:connection];
    } else {
        if ([connection isVideoOrientationSupported]) connection.videoOrientation = self.rollingOrientation;
        if ([connection isVideoMirroringSupported]) connection.videoMirrored = self.cameraPosition == AVCaptureDevicePositionFront;
        [self.movieFileOutput startRecordingToOutputFileURL:url recordingDelegate:self];
    }
#else
    [self startFrameRecorderRollingWithURL:url connection:connection];
#endif
}

- (void)stopRollingRecording
{
    self.rollingStopTargetSourceTime = 0.0;
#if RLV_CLASSIC
    if (self.videoDataOutput) {
        [self.frameRecorder stopRecording];
    } else if ([self.movieFileOutput isRecording]) {
        [self.movieFileOutput stopRecording];
    }
#else
    [self.frameRecorder stopRecording];
#endif
}

- (void)maybeStopRollingRecordingForPendingCapture
{
    if (!self.pendingEvent || !self.pendingMotionRequested || !self.recordingURL ||
        self.rollingStopTargetSourceTime <= 0.0 || !self.frameRecorder.isRecording) return;
    if (self.rollingLatestVideoSampleTime < self.rollingStopTargetSourceTime) return;
    if (self.audioDataOutput && self.rollingLatestAudioSampleTime < self.rollingStopTargetSourceTime) return;
    RLVPerfMark(self.pendingEvent, @"stop_recording_requested");
    [self stopRollingRecording];
}

- (void)captureOutput:(AVCaptureOutput *)captureOutput didOutputSampleBuffer:(CMSampleBufferRef)sample
       fromConnection:(AVCaptureConnection *)connection
{
    if (!sample) return;
    if (captureOutput == self.videoDataOutput && self.sessionReady &&
        CMSampleBufferDataIsReady(sample) && self.supportsFilters &&
        !self.isSwitchingCamera && !self.cameraSwitchAwaitingFirstFrame) {
        // Submit straight from the sample-buffer queue so preview filtering is
        // never delayed behind recorder appends or session work on _sessionQueue.
        NSUInteger generation = self.filterPreviewRenderer.generation;
        RLVCameraFilter activeFilter = self.filter;
        if (activeFilter != RLVCameraFilterOriginal) {
            [self.filterPreviewRenderer submitSampleBuffer:sample
                                                    filter:activeFilter
                                                generation:generation];
        }
    }
    CFRetain(sample);
    dispatch_async(_sessionQueue, ^{
        // Samples queued during commitConfiguration may belong to the old input.
        if (self.sessionReady) {
            BOOL stale = self.cameraSwitchAwaitingFirstFrame && captureOutput == self.videoDataOutput &&
                ![self.videoInput.ports firstObjectCommonWithArray:connection.inputPorts];
            if (!stale) [self processSampleBuffer:sample fromOutput:captureOutput];
        }
        CFRelease(sample);
    });
}

- (void)processSampleBuffer:(CMSampleBufferRef)sample fromOutput:(AVCaptureOutput *)captureOutput
{
    if (captureOutput == self.videoDataOutput && CMSampleBufferDataIsReady(sample)) {
        @synchronized (self) {
            if (_latestVideoSampleBuffer) CFRelease(_latestVideoSampleBuffer);
            _latestVideoSampleBuffer = (CMSampleBufferRef)CFRetain(sample);
        }
        if (!self.sessionReceivedVideoFrame || self.cameraSwitchAwaitingFirstFrame) {
            self.sessionReceivedVideoFrame = YES;
            BOOL switched = self.cameraSwitchAwaitingFirstFrame;
            self.cameraSwitchAwaitingFirstFrame = NO;
            NSUInteger generation = self.sessionStartGeneration;
            AVCaptureDevicePosition position = self.cameraPosition;
            dispatch_async(dispatch_get_main_queue(), ^{
                if (generation != self.sessionRequestGeneration) return;
                [self updatePreviewFrameReady:YES];
                if (switched && [self.delegate respondsToSelector:@selector(captureController:didReceiveFirstFrameForCameraPosition:)]) {
                    [self.delegate captureController:self didReceiveFirstFrameForCameraPosition:position];
                }
            });
        }
    }
    if (!self.frameRecorder) return;
    if (captureOutput == self.videoDataOutput) {
        BOOL wasRecording = self.frameRecorder.isRecording;
#if RLV_PERFORMANCE_DIAGNOSTICS
        NSTimeInterval appendStart = CFAbsoluteTimeGetCurrent();
#endif
        BOOL appended = [self.frameRecorder appendVideoSampleBuffer:sample];
#if RLV_PERFORMANCE_DIAGNOSTICS
        if (self.pendingEvent) {
            double appendMs = (CFAbsoluteTimeGetCurrent() - appendStart) * 1000.0;
            [self.pendingEvent.performanceTrace addMilliseconds:appendMs forStage:@"frame_append_ms"];
        }
#endif
        if (!wasRecording && self.frameRecorder.isRecording) {
            self.rollingStartedAt = [NSDate date];
            self.rollingPresentationStartTime = self.frameRecorder.startTime;
        }
        CMTime presentationTime = CMSampleBufferGetPresentationTimeStamp(sample);
        if (appended && self.frameRecorder.isRecording && CMTIME_IS_NUMERIC(presentationTime) &&
            CMTIME_IS_NUMERIC(self.rollingPresentationStartTime)) {
            NSTimeInterval sourceTime = CMTimeGetSeconds(CMTimeSubtract(presentationTime, self.rollingPresentationStartTime));
            if (isfinite(sourceTime)) {
                self.rollingLatestVideoSampleTime = sourceTime;
                [self maybeStopRollingRecordingForPendingCapture];
            }
        }
    } else if (captureOutput == self.audioDataOutput) {
#if RLV_PERFORMANCE_DIAGNOSTICS
        NSTimeInterval appendStart = CFAbsoluteTimeGetCurrent();
#endif
        BOOL appended = [self.frameRecorder appendAudioSampleBuffer:sample];
#if RLV_PERFORMANCE_DIAGNOSTICS
        if (self.pendingEvent) {
            double appendMs = (CFAbsoluteTimeGetCurrent() - appendStart) * 1000.0;
            [self.pendingEvent.performanceTrace addMilliseconds:appendMs forStage:@"audio_append_ms"];
        }
#endif
        CMTime presentationTime = CMSampleBufferGetPresentationTimeStamp(sample);
        if (appended && self.frameRecorder.isRecording && CMTIME_IS_NUMERIC(presentationTime) &&
            CMTIME_IS_NUMERIC(self.rollingPresentationStartTime)) {
            NSTimeInterval sourceTime = CMTimeGetSeconds(CMTimeSubtract(presentationTime, self.rollingPresentationStartTime));
            if (isfinite(sourceTime) && sourceTime >= 0.0) {
                self.rollingLatestAudioSampleTime = sourceTime;
                [self maybeStopRollingRecordingForPendingCapture];
            }
        }
    }
}

#if RLV_CLASSIC
- (void)captureOutput:(AVCaptureFileOutput *)captureOutput
didStartRecordingToOutputFileAtURL:(NSURL *)fileURL
      fromConnections:(NSArray *)connections
{
    (void)captureOutput;
    (void)connections;
    dispatch_async(_sessionQueue, ^{
        if ([fileURL isEqual:self.rollingURL]) self.rollingStartedAt = [NSDate date];
    });
}

- (void)captureOutput:(AVCaptureFileOutput *)captureOutput
didFinishRecordingToOutputFileAtURL:(NSURL *)outputFileURL
      fromConnections:(NSArray *)connections
                error:(NSError *)error
{
    (void)captureOutput;
    (void)connections;
    dispatch_async(_sessionQueue, ^{
        [self finishRollingRecordingAtURL:outputFileURL error:error];
    });
}
#endif

- (void)finishRollingRecordingAtURL:(NSURL *)outputFileURL error:(NSError *)error
{
    // A stopped segment may still be finalizing when the session restarts.
    if (![outputFileURL isEqual:self.recordingURL]) return;
    self.recordingURL = nil;
    if (self.pendingEvent && self.pendingMotionRequested) {
        if ([[NSFileManager defaultManager] fileExistsAtPath:[outputFileURL path]]) {
            self.rollingURL = outputFileURL;
            self.pendingMotionSourceReady = YES;
            [self beginPendingMotionExportIfReady];
        } else {
            [self finishMotionWithError:error ?: [self errorWithCode:8 description:NSLocalizedString(@"capture.error.no_movie", nil)]];
        }
        return;
    }

    [[NSFileManager defaultManager] removeItemAtURL:outputFileURL error:NULL];
    self.rollingURL = nil;
    self.rollingStartedAt = nil;
    if (self.pendingEvent) {
        self.pendingMotionFinished = YES;
        [self completePendingCaptureWithMotionURL:nil];
        return;
    }

    if (self.cameraSwitchPending) [self performCameraSwitch];
    [self startRollingRecording];
}

- (void)beginPendingMotionExportIfReady
{
    if (!self.pendingEvent || !self.pendingMotionRequested || !self.pendingPhotoData ||
        !self.pendingMotionSourceReady || self.pendingMotionFinished) return;
    self.pendingMotionSourceReady = NO;
    [self exportMotionFromRollingURL:self.rollingURL startedAt:self.rollingStartedAt event:self.pendingEvent];
}

- (void)applyStillImagePresentationTime:(CMTime)presentationTime toEvent:(RLVCaptureEvent *)event
{
    if (!self.pendingMotionRequested || !CMTIME_IS_NUMERIC(presentationTime)) return;
    if (self.videoDataOutput) {
        CMTime startTime = self.rollingPresentationStartTime;
        if (!CMTIME_IS_NUMERIC(startTime)) return;
        NSTimeInterval sourceStillTime = CMTimeGetSeconds(CMTimeSubtract(presentationTime, startTime));
        if (!isfinite(sourceStillTime) || sourceStillTime < 0.0) return;
        self.pendingSourceStillImageTimeSeconds = sourceStillTime;
        event.stillImageTimeMeasured = YES;
        self.rollingStopTargetSourceTime = sourceStillTime + RLVTargetPostRollSeconds;
        [self maybeStopRollingRecordingForPendingCapture];
        return;
    }
#if RLV_CLASSIC
    if (![self.movieFileOutput isRecording] ||
        ![self.session respondsToSelector:@selector(masterClock)]) return;

    CMClockRef clock = [self.session masterClock];
    if (!clock) return;
    CMTime clockTime = CMClockGetTime(clock);
    CMTime recordedDuration = self.movieFileOutput.recordedDuration;
    if (!CMTIME_IS_NUMERIC(clockTime) || !CMTIME_IS_NUMERIC(recordedDuration)) return;

    NSTimeInterval captureDelay = CMTimeGetSeconds(CMTimeSubtract(clockTime, presentationTime));
    NSTimeInterval recordedSeconds = CMTimeGetSeconds(recordedDuration);
    if (!isfinite(captureDelay) || !isfinite(recordedSeconds) ||
        captureDelay < -0.05 || recordedSeconds <= 0.0) return;

    captureDelay = MAX(0.0, captureDelay);
    NSTimeInterval sourceStillTime = recordedSeconds - captureDelay;
    if (!isfinite(sourceStillTime) || sourceStillTime < 0.0) return;

    self.pendingSourceStillImageTimeSeconds = sourceStillTime;
    event.stillImageTimeMeasured = YES;
    event.shutterTimestamp = [NSDate dateWithTimeIntervalSinceNow:-captureDelay];
#endif
}

- (void)exportMotionFromRollingURL:(NSURL *)sourceURL startedAt:(NSDate *)startedAt event:(RLVCaptureEvent *)event
{
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:sourceURL options:nil];
    NSTimeInterval sourceDuration = CMTimeGetSeconds([asset duration]);
    NSTimeInterval shutterOffset = event.stillImageTimeMeasured
        ? self.pendingSourceStillImageTimeSeconds
        : [event.shutterTimestamp timeIntervalSinceDate:startedAt];
    if (event.stillImageTimeMeasured &&
        (!isfinite(shutterOffset) || shutterOffset < 0.0 || shutterOffset >= sourceDuration)) {
        event.stillImageTimeMeasured = NO;
        shutterOffset = [event.shutterTimestamp timeIntervalSinceDate:startedAt];
    }
    if (!isfinite(sourceDuration) || sourceDuration <= 0.0 || !isfinite(shutterOffset)) {
        [[NSFileManager defaultManager] removeItemAtURL:sourceURL error:NULL];
        [self finishMotionWithError:[self errorWithCode:9 description:NSLocalizedString(@"capture.error.invalid_timeline", nil)]];
        return;
    }
    shutterOffset = MAX(0.0, MIN(shutterOffset, sourceDuration));
    NSTimeInterval start = MAX(0.0, shutterOffset - RLVTargetPreRollSeconds);
    NSTimeInterval end = MIN(sourceDuration, shutterOffset + RLVTargetPostRollSeconds);
    if (end <= start) {
        [[NSFileManager defaultManager] removeItemAtURL:sourceURL error:NULL];
        [self finishMotionWithError:[self errorWithCode:10 description:NSLocalizedString(@"capture.error.empty_window", nil)]];
        return;
    }

    NSURL *outputURL = [self uniqueRollingURLWithPrefix:@"motion"];
    AVAssetExportSession *exportSession = [[AVAssetExportSession alloc] initWithAsset:asset presetName:AVAssetExportPresetPassthrough];
    if (!exportSession) {
        [[NSFileManager defaultManager] removeItemAtURL:sourceURL error:NULL];
        [self finishMotionWithError:[self errorWithCode:11 description:NSLocalizedString(@"capture.error.trim_unsupported", nil)]];
        return;
    }
    exportSession.outputURL = outputURL;
    exportSession.outputFileType = AVFileTypeQuickTimeMovie;
    exportSession.timeRange = CMTimeRangeMake(CMTimeMakeWithSeconds(start, 600), CMTimeMakeWithSeconds(end - start, 600));
    RLVPerfMark(event, @"motion_export_started");
    [exportSession exportAsynchronouslyWithCompletionHandler:^{
        RLVPerfMark(event, @"motion_export_finished");
        dispatch_async(self->_sessionQueue, ^{
            [[NSFileManager defaultManager] removeItemAtURL:sourceURL error:NULL];
            if ([exportSession status] != AVAssetExportSessionStatusCompleted) {
                [[NSFileManager defaultManager] removeItemAtURL:outputURL error:NULL];
                [self finishMotionWithError:[exportSession error] ?: [self errorWithCode:11 description:NSLocalizedString(@"capture.error.trim_failed", nil)]];
                return;
            }
            [self populateMotionMetadataForEvent:event motionURL:outputURL];
            if (event.motionDurationSeconds <= 0.0 || event.motionWidth == 0 || event.motionHeight == 0 || event.motionFrameRate <= 0.0) {
                [[NSFileManager defaultManager] removeItemAtURL:outputURL error:NULL];
                [self finishMotionWithError:[self errorWithCode:12 description:NSLocalizedString(@"capture.error.invalid_metadata", nil)]];
                return;
            }
            event.stillImageTimeSeconds = shutterOffset - start;
            event.preRollSeconds = event.stillImageTimeSeconds;
            event.postRollSeconds = MAX(0.0, event.motionDurationSeconds - event.stillImageTimeSeconds);
            if (event.stillImageTimeSeconds < 0.0 || event.stillImageTimeSeconds >= event.motionDurationSeconds) {
                [[NSFileManager defaultManager] removeItemAtURL:outputURL error:NULL];
                [self finishMotionWithError:[self errorWithCode:13 description:NSLocalizedString(@"capture.error.frame_outside", nil)]];
                return;
            }
            [self completePendingCaptureWithMotionURL:outputURL];
        });
    }];
}

- (void)populateMotionMetadataForEvent:(RLVCaptureEvent *)event motionURL:(NSURL *)motionURL
{
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:motionURL options:nil];
    AVAssetTrack *videoTrack = [[asset tracksWithMediaType:AVMediaTypeVideo] lastObject];
    CGRect transformed = CGRectApplyAffineTransform(CGRectMake(0.0, 0.0, [videoTrack naturalSize].width, [videoTrack naturalSize].height), [videoTrack preferredTransform]);
    event.motionDurationSeconds = CMTimeGetSeconds([asset duration]);
    event.motionWidth = (NSUInteger)llround(fabs(transformed.size.width));
    event.motionHeight = (NSUInteger)llround(fabs(transformed.size.height));
    event.motionFrameRate = [videoTrack nominalFrameRate];
    event.motionHasAudio = [[asset tracksWithMediaType:AVMediaTypeAudio] count] > 0;
}

- (void)completePendingCaptureWithMotionURL:(NSURL *)motionURL
{
    if (!self.pendingEvent) return;
    self.pendingMotionFinished = YES;
    if (motionURL) self.pendingMotionURL = motionURL;
    if (!self.pendingPhotoData) return;

    RLVCaptureEvent *event = self.pendingEvent;
    NSData *photoData = self.pendingPhotoData;
    NSURL *completedMotionURL = self.pendingMotionURL;
    if (completedMotionURL) RLVPerfMark(event, @"motion_ready");
    RLVPerfMark(event, @"capture_ready");
    self.pendingEvent = nil;
    self.pendingPhotoData = nil;
    self.pendingMotionURL = nil;
    self.pendingMotionFinished = NO;
    self.pendingMotionRequested = NO;
    self.pendingMotionSourceReady = NO;
    self.pendingSourceStillImageTimeSeconds = 0.0;
    self.rollingURL = nil;
    self.rollingStartedAt = nil;
    NSUInteger generation = self.sessionStartGeneration;
    BOOL sessionReady = self.sessionReady;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (sessionReady && generation == self.sessionRequestGeneration) {
            [self updateState:RLVCaptureStateRunning];
        }
        if ([self.delegate respondsToSelector:@selector(captureController:didCapturePhotoData:motionURL:event:)]) {
            [self.delegate captureController:self didCapturePhotoData:photoData motionURL:completedMotionURL event:event];
        }
    });
    [self startRollingRecording];
}

- (void)finishMotionWithError:(NSError *)error
{
    if (error) {
        NSLog(@"RetroLive: saving capture without motion (%@/%ld): %@", [error domain],
              (long)[error code], [error localizedDescription]);
    }
    if (self.pendingEvent) {
        self.pendingEvent.stillImageTimeSeconds = 0.0;
        self.pendingEvent.stillImageTimeMeasured = NO;
        self.pendingEvent.preRollSeconds = 0.0;
        self.pendingEvent.postRollSeconds = 0.0;
        [self completePendingCaptureWithMotionURL:nil];
    }
}

- (void)failPendingCapture:(NSError *)error
{
#if RLV_PERFORMANCE_DIAGNOSTICS
    [self.pendingEvent.performanceTrace finish:@"capture_failed" error:error];
#endif
    if (self.pendingMotionURL) [[NSFileManager defaultManager] removeItemAtURL:self.pendingMotionURL error:NULL];
    if (self.pendingMotionSourceReady && self.rollingURL) {
        [[NSFileManager defaultManager] removeItemAtURL:self.rollingURL error:NULL];
        self.rollingURL = nil;
        self.rollingStartedAt = nil;
    }
    self.pendingEvent = nil;
    self.pendingPhotoData = nil;
    self.pendingMotionURL = nil;
    self.pendingMotionFinished = NO;
    self.pendingMotionRequested = NO;
    self.pendingMotionSourceReady = NO;
    self.pendingSourceStillImageTimeSeconds = 0.0;
    NSUInteger generation = self.sessionStartGeneration;
    BOOL sessionReady = self.sessionReady;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!sessionReady || generation != self.sessionRequestGeneration) return;
        [self updateState:RLVCaptureStateRunning];
        [self notifyError:error];
    });
    [self startRollingRecording];
}

- (NSURL *)rollingDirectoryURL
{
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:@"RetroLiveRolling"];
    NSURL *url = [NSURL fileURLWithPath:path isDirectory:YES];
    [[NSFileManager defaultManager] createDirectoryAtURL:url withIntermediateDirectories:YES attributes:nil error:NULL];
    return url;
}

- (NSURL *)uniqueRollingURLWithPrefix:(NSString *)prefix
{
    NSString *filename = [NSString stringWithFormat:@"%@-%@.mov", prefix, [[NSUUID UUID] UUIDString]];
    return [[self rollingDirectoryURL] URLByAppendingPathComponent:filename];
}

- (void)removeAbandonedRollingFilesBeforeDate:(NSDate *)cutoffDate
{
    @autoreleasepool {
        NSURL *directory = [self rollingDirectoryURL];
        NSFileManager *manager = [NSFileManager defaultManager];
        NSArray *children = [manager contentsOfDirectoryAtURL:directory includingPropertiesForKeys:nil options:0 error:NULL];
        for (NSURL *url in children) {
            NSDictionary *attributes = [manager attributesOfItemAtPath:[url path] error:NULL];
            NSDate *modifiedAt = [attributes objectForKey:NSFileModificationDate];
            if (modifiedAt && [modifiedAt compare:cutoffDate] == NSOrderedDescending) continue;
            [manager removeItemAtURL:url error:NULL];
        }
    }
}

- (void)setFlashMode:(AVCaptureFlashMode)flashMode
{
    AVCaptureDevice *device = self.videoInput.device;
    if (![device hasFlash] || ![device isFlashModeSupported:flashMode]) {
        return;
    }
    NSError *error = nil;
    if ([device lockForConfiguration:&error]) {
        device.flashMode = flashMode;
        [device unlockForConfiguration];
        _flashMode = flashMode;
    } else {
        NSLog(@"RetroLive: unable to change flash mode (%@/%ld): %@", [error domain],
              (long)[error code], [error localizedDescription]);
    }
}

- (NSUInteger)recordZoomTargetOnMainThread:(CGFloat)zoomFactor
{
    NSAssert([NSThread isMainThread], @"Zoom targets must be requested on the main thread");
    CGFloat clampedFactor = RLVClampZoomFactor(zoomFactor, self.maximumZoomFactor);
    self.requestedZoomFactor = clampedFactor;
    self.zoomRequestGeneration += 1;
    return self.zoomRequestGeneration;
}

- (NSUInteger)requestZoomFactor:(CGFloat)zoomFactor
{
    if (!isfinite(zoomFactor) || zoomFactor <= 0.0) return self.zoomRequestGeneration;
    NSUInteger requestGeneration = [self recordZoomTargetOnMainThread:zoomFactor];

    @synchronized (self) {
        self.pendingZoomFactor = self.requestedZoomFactor;
        self.pendingZoomRequestGeneration = requestGeneration;
        if (self.zoomUpdateScheduled) return requestGeneration;
        self.zoomUpdateScheduled = YES;
    }
    dispatch_async(_sessionQueue, ^{ [self drainPendingZoomUpdates]; });
    return requestGeneration;
}

- (void)drainPendingZoomUpdates
{
    while (YES) {
        CGFloat requestedFactor = 1.0;
        NSUInteger requestGeneration = 0;
        @synchronized (self) {
            requestedFactor = self.pendingZoomFactor;
            requestGeneration = self.pendingZoomRequestGeneration;
            self.pendingZoomFactor = 0.0;
            self.pendingZoomRequestGeneration = 0;
        }
        [self applyZoomFactorOnSessionQueue:requestedFactor requestGeneration:requestGeneration];

        @synchronized (self) {
            if (self.pendingZoomFactor > 0.0) continue;
            self.zoomUpdateScheduled = NO;
            break;
        }
    }
}

- (CGFloat)maximumZoomFactorForActiveCapturePipeline
{
    AVCaptureDevice *device = self.videoInput.device;
    if (!device) return 1.0;

    CGFloat maximum = 1.0;
    if ([device respondsToSelector:@selector(videoZoomFactor)]) {
        maximum = device.activeFormat.videoMaxZoomFactor;
#if RLV_CLASSIC
    } else if (self.videoDataOutput) {
        // Classic on iOS 6: the still connection bounds the shared preview,
        // still, and rolling-frame crop factor.
        AVCaptureConnection *stillConnection = [self.stillImageOutput connectionWithMediaType:AVMediaTypeVideo];
        maximum = stillConnection ? stillConnection.videoMaxScaleAndCropFactor : 1.0;
    } else {
        NSArray *connections = @[
            self.previewLayer.connection ?: [NSNull null],
            [self.stillImageOutput connectionWithMediaType:AVMediaTypeVideo] ?: [NSNull null],
            [self.movieFileOutput connectionWithMediaType:AVMediaTypeVideo] ?: [NSNull null]
        ];
        maximum = CGFLOAT_MAX;
        BOOL foundConnection = NO;
        for (id value in connections) {
            if (value == [NSNull null]) continue;
            AVCaptureConnection *connection = value;
            maximum = MIN(maximum, connection.videoMaxScaleAndCropFactor);
            foundConnection = YES;
        }
        if (!foundConnection || maximum == CGFLOAT_MAX) maximum = 1.0;
#else
    } else {
        // Legacy iOS 6 has no device-wide zoom API; preview and frame outputs
        // are center-cropped in software across the full user zoom range.
        maximum = RLVMaximumUserZoomFactor;
#endif
    }
    if (!isfinite(maximum)) maximum = 1.0;
    return MAX(1.0, MIN(maximum, RLVMaximumUserZoomFactor));
}

- (void)applyZoomFactorOnSessionQueue:(CGFloat)zoomFactor requestGeneration:(NSUInteger)requestGeneration
{
    CGFloat maximum = [self maximumZoomFactorForActiveCapturePipeline];
    CGFloat clampedFactor = RLVClampZoomFactor(zoomFactor, maximum);
    AVCaptureDevice *device = self.videoInput.device;
    if (!device) {
        [self finishZoomRequestWithAppliedFactor:self.zoomFactor maximumFactor:1.0
                               requestGeneration:requestGeneration];
        return;
    }

    if ([device respondsToSelector:@selector(videoZoomFactor)]) {
        NSError *error = nil;
        if (![device lockForConfiguration:&error]) {
            NSLog(@"RetroLive: unable to configure zoom: %@", [error localizedDescription]);
            [self finishZoomRequestWithAppliedFactor:self.zoomFactor maximumFactor:maximum
                                   requestGeneration:requestGeneration];
            return;
        }
        device.videoZoomFactor = clampedFactor;
        [device unlockForConfiguration];
#if RLV_CLASSIC
    } else if (self.videoDataOutput) {
        AVCaptureConnection *stillConnection = [self.stillImageOutput connectionWithMediaType:AVMediaTypeVideo];
        if (stillConnection) {
            stillConnection.videoScaleAndCropFactor = MIN(clampedFactor, stillConnection.videoMaxScaleAndCropFactor);
        }
        self.frameRecorder.softwareZoomFactor = clampedFactor;
    } else {
        NSArray *connections = @[
            self.previewLayer.connection ?: [NSNull null],
            [self.stillImageOutput connectionWithMediaType:AVMediaTypeVideo] ?: [NSNull null],
            [self.movieFileOutput connectionWithMediaType:AVMediaTypeVideo] ?: [NSNull null]
        ];
        for (id value in connections) {
            if (value == [NSNull null]) continue;
            AVCaptureConnection *connection = value;
            connection.videoScaleAndCropFactor = MIN(clampedFactor, connection.videoMaxScaleAndCropFactor);
        }
#else
    } else {
        self.frameRecorder.softwareZoomFactor = clampedFactor;
#endif
    }
    self.maximumZoomFactor = maximum;
    self.zoomFactor = clampedFactor;
    [self finishZoomRequestWithAppliedFactor:clampedFactor maximumFactor:maximum
                           requestGeneration:requestGeneration];
}

- (void)finishZoomRequestWithAppliedFactor:(CGFloat)zoomFactor
                             maximumFactor:(CGFloat)maximumFactor
                          requestGeneration:(NSUInteger)requestGeneration
{
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!RLVZoomRequestGenerationIsCurrent(requestGeneration, self.zoomRequestGeneration)) return;
        self.requestedZoomFactor = zoomFactor;
        if ([self.delegate respondsToSelector:@selector(captureController:didChangeZoomFactor:maximumZoomFactor:requestGeneration:)]) {
            [self.delegate captureController:self didChangeZoomFactor:zoomFactor
                           maximumZoomFactor:maximumFactor
                            requestGeneration:requestGeneration];
        }
    });
}

- (void)focusAndExposeAtDevicePoint:(CGPoint)devicePoint
                         completion:(void (^)(RLVPointOfInterestResult result))completion
{
    if (!isfinite(devicePoint.x) || !isfinite(devicePoint.y) ||
        devicePoint.x < 0.0 || devicePoint.x > 1.0 ||
        devicePoint.y < 0.0 || devicePoint.y > 1.0) {
        [self finishPointOfInterestRequest:completion result:RLVPointOfInterestResultNone];
        return;
    }

    dispatch_async(_sessionQueue, ^{
        if (!self.wantsSessionRunning || ![self.session isRunning] ||
            self.cameraSwitchPending || self.pendingEvent) {
            [self finishPointOfInterestRequest:completion result:RLVPointOfInterestResultNone];
            return;
        }

        AVCaptureDevice *device = self.videoInput.device;
        BOOL canFocus = [device isFocusPointOfInterestSupported] &&
            [device isFocusModeSupported:AVCaptureFocusModeAutoFocus];
        BOOL canAutoExpose = [device isExposurePointOfInterestSupported] &&
            [device isExposureModeSupported:AVCaptureExposureModeAutoExpose];
        BOOL canContinuouslyExpose = [device isExposurePointOfInterestSupported] &&
            [device isExposureModeSupported:AVCaptureExposureModeContinuousAutoExposure];
        if (!canFocus && !canAutoExpose && !canContinuouslyExpose) {
            [self finishPointOfInterestRequest:completion result:RLVPointOfInterestResultNone];
            return;
        }

        NSError *error = nil;
        if (![device lockForConfiguration:&error]) {
            NSLog(@"RetroLive: unable to configure focus/exposure: %@", [error localizedDescription]);
            [self finishPointOfInterestRequest:completion result:RLVPointOfInterestResultNone];
            return;
        }

        RLVPointOfInterestResult result = RLVPointOfInterestResultNone;
        if (canFocus) {
            device.focusPointOfInterest = devicePoint;
            device.focusMode = AVCaptureFocusModeAutoFocus;
            result |= RLVPointOfInterestResultFocus;
        }
        if (canAutoExpose || canContinuouslyExpose) {
            device.exposurePointOfInterest = devicePoint;
            device.exposureMode = canAutoExpose ? AVCaptureExposureModeAutoExpose
                                                : AVCaptureExposureModeContinuousAutoExposure;
            result |= RLVPointOfInterestResultExposure;
        }
        device.subjectAreaChangeMonitoringEnabled = YES;
        [device unlockForConfiguration];

        [[NSNotificationCenter defaultCenter] removeObserver:self
            name:AVCaptureDeviceSubjectAreaDidChangeNotification object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(subjectAreaDidChange:)
            name:AVCaptureDeviceSubjectAreaDidChangeNotification object:device];
        [self finishPointOfInterestRequest:completion result:result];
    });
}

- (void)resetFocusAndExposureForDevice:(AVCaptureDevice *)device
{
    if (!device) return;

    [[NSNotificationCenter defaultCenter] removeObserver:self
        name:AVCaptureDeviceSubjectAreaDidChangeNotification object:device];

    BOOL canFocus = [device isFocusPointOfInterestSupported] &&
        [device isFocusModeSupported:AVCaptureFocusModeContinuousAutoFocus];
    BOOL canExpose = [device isExposurePointOfInterestSupported] &&
        [device isExposureModeSupported:AVCaptureExposureModeContinuousAutoExposure];
    NSError *error = nil;
    if (![device lockForConfiguration:&error]) {
        if (error) NSLog(@"RetroLive: unable to reset focus/exposure: %@", [error localizedDescription]);
        return;
    }
    device.subjectAreaChangeMonitoringEnabled = NO;
    CGPoint centerPoint = CGPointMake(0.5, 0.5);
    if (canFocus) {
        device.focusPointOfInterest = centerPoint;
        device.focusMode = AVCaptureFocusModeContinuousAutoFocus;
    }
    if (canExpose) {
        device.exposurePointOfInterest = centerPoint;
        device.exposureMode = AVCaptureExposureModeContinuousAutoExposure;
    }
    [device unlockForConfiguration];
}

- (void)subjectAreaDidChange:(NSNotification *)notification
{
    AVCaptureDevice *device = [notification object];
    dispatch_async(_sessionQueue, ^{
        if (device != self.videoInput.device) return;
        [self resetFocusAndExposureForDevice:device];
    });
}

- (void)finishPointOfInterestRequest:(void (^)(RLVPointOfInterestResult result))completion
                              result:(RLVPointOfInterestResult)result
{
    if (!completion) return;
    dispatch_async(dispatch_get_main_queue(), ^{ completion(result); });
}

- (AVCaptureDevice *)cameraWithPosition:(AVCaptureDevicePosition)position
{
    for (AVCaptureDevice *device in [AVCaptureDevice devicesWithMediaType:AVMediaTypeVideo]) {
        if ([device position] == position) {
            return device;
        }
    }
    return nil;
}

- (void)sessionWasInterrupted:(NSNotification *)notification
{
    dispatch_async(_sessionQueue, ^{
        if ([notification object] != self.session || ![self.session isInterrupted] || !self.wantsSessionRunning) return;
        [self markSessionInterruptedOnSessionQueue];
        [self beginSessionStartOnSessionQueue];
    });
}

- (void)sessionInterruptionEnded:(NSNotification *)notification
{
    dispatch_async(_sessionQueue, ^{
        if ([notification object] != self.session || self.sessionReady) return;
        if (self.sessionStartPending && self.wantsSessionRunning &&
            self.sessionStartGeneration == self.sessionRequestGeneration) {
            // The end notification can arrive well before the backoff timer.
            self.sessionRetrySequence += 1;
            [self startSessionOnSessionQueueForGeneration:self.sessionStartGeneration remainingRetries:3];
        } else {
            [self beginSessionStartOnSessionQueue];
        }
    });
}

- (void)markSessionInterruptedOnSessionQueue
{
    self.sessionReady = NO;
    self.cameraSwitchAwaitingFirstFrame = NO;
    [self clearLatestVideoSampleBuffer];
#if RLV_CLASSIC
    [self.microphoneSession stopRunning];
#endif
    self.sessionReceivedVideoFrame = NO;
    NSUInteger generation = self.sessionStartGeneration;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (generation == self.sessionRequestGeneration) {
            self.previewNeedsRefresh = YES;
            [self updatePreviewFrameReady:NO];
            if (self.state != RLVCaptureStateInterrupted) [self updateState:RLVCaptureStateInterrupted];
        }
    });
}

- (void)sessionRuntimeError:(NSNotification *)notification
{
    NSError *error = [[notification userInfo] objectForKey:AVCaptureSessionErrorKey];
    NSLog(@"RetroLive: capture session runtime error (%@/%ld): %@", [error domain],
          (long)[error code], [error localizedDescription]);

    dispatch_async(_sessionQueue, ^{
        // Failures from startRunning are handled by its bounded retry sequence.
        if ([notification object] != self.session || !self.sessionReady) return;
        if ([self.session isRunning] && ![self.session isInterrupted]) return;
        [self markSessionInterruptedOnSessionQueue];
        [self beginSessionStartOnSessionQueue];
    });
}

- (void)updateState:(RLVCaptureState)state
{
    _state = state;
    if ([self.delegate respondsToSelector:@selector(captureController:didChangeState:)]) {
        [self.delegate captureController:self didChangeState:state];
    }
}

- (void)updatePreviewFrameReady:(BOOL)ready
{
    if (self.isPreviewFrameReady == ready) return;
    self.previewFrameReady = ready;

    if ([self.delegate respondsToSelector:@selector(captureController:didChangePreviewFrameReady:)]) {
        [self.delegate captureController:self didChangePreviewFrameReady:ready];
    }
}

- (void)waitForPreviewFrameForGeneration:(NSUInteger)generation
{
    __weak RLVCaptureController *controller = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        RLVCaptureController *camera = controller;
        if (!camera || generation != camera.sessionRequestGeneration || camera.isPreviewFrameReady ||
            camera.state != RLVCaptureStateRunning) return;

        if (camera.previewFrameRecoveryGeneration == generation) {
            [camera stopSessionWithState:RLVCaptureStateFailed];
            [camera notifyError:[camera errorWithCode:5 description:NSLocalizedString(@"capture.error.session_failed", nil)]];
            return;
        }
        camera.previewFrameRecoveryGeneration = generation;
        camera.previewNeedsRefresh = YES;
        [camera updateState:RLVCaptureStateInterrupted];
        dispatch_async(camera->_sessionQueue, ^{
            if (generation != camera.sessionRequestGeneration) return;
            // A frame may arrive while this recovery is waiting on the queue.
            // Restart the session only if it is still unable to deliver one.
            if (camera.sessionReceivedVideoFrame) {
                [camera beginSessionStartOnSessionQueue];
                return;
            }
            camera.sessionReady = NO;
            [camera clearLatestVideoSampleBuffer];
            [camera stopRollingRecording];
#if RLV_CLASSIC
            [camera.microphoneSession stopRunning];
#endif
            [camera.session stopRunning];
            camera.sessionStartPending = NO;
            [camera beginSessionStartOnSessionQueue];
        });
    });
}

- (void)notifyError:(NSError *)error
{
    if (error && [self.delegate respondsToSelector:@selector(captureController:didFailWithError:)]) {
        [self.delegate captureController:self didFailWithError:error];
    }
}

- (NSError *)errorWithCode:(NSInteger)code description:(NSString *)description
{
    return [NSError errorWithDomain:RLVCaptureControllerErrorDomain code:code
                           userInfo:[NSDictionary dictionaryWithObject:description forKey:NSLocalizedDescriptionKey]];
}

- (NSString *)stringForFlashMode:(AVCaptureFlashMode)mode
{
    if (mode == AVCaptureFlashModeOn) return @"on";
    if (mode == AVCaptureFlashModeAuto) return @"auto";
    return @"off";
}

- (void)dealloc
{
    [self clearLatestVideoSampleBuffer];
    self.locationManager.delegate = nil;
    [self.locationManager stopUpdatingLocation];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

@synthesize delegate = _delegate;
@synthesize state = _state;
@synthesize session = _session;
@synthesize videoInput = _videoInput;
#if RLV_CLASSIC
@synthesize stillImageOutput = _stillImageOutput;
@synthesize movieFileOutput = _movieFileOutput;
#endif
@synthesize previewLayer = _previewLayer;
@synthesize previewVisibleFrame = _previewVisibleFrame;
@synthesize cameraPosition = _cameraPosition;
@synthesize switchingCamera = _switchingCamera;
@synthesize flashMode = _flashMode;
@synthesize zoomFactor = _zoomFactor;
@synthesize requestedZoomFactor = _requestedZoomFactor;
@synthesize maximumZoomFactor = _maximumZoomFactor;
@synthesize rollingURL = _rollingURL;
@synthesize rollingStartedAt = _rollingStartedAt;
@synthesize pendingEvent = _pendingEvent;
@synthesize pendingPhotoData = _pendingPhotoData;
@synthesize pendingMotionURL = _pendingMotionURL;
@synthesize pendingMotionFinished = _pendingMotionFinished;
@synthesize pendingMotionSourceReady = _pendingMotionSourceReady;
@synthesize pendingSourceStillImageTimeSeconds = _pendingSourceStillImageTimeSeconds;
@synthesize rollingOrientation = _rollingOrientation;
@synthesize wantsSessionRunning = _wantsSessionRunning;
@synthesize cameraSwitchPending = _cameraSwitchPending;
@synthesize motionCaptureEnabled = _motionCaptureEnabled;
@synthesize pendingMotionRequested = _pendingMotionRequested;
@synthesize pendingZoomFactor = _pendingZoomFactor;
@synthesize pendingZoomRequestGeneration = _pendingZoomRequestGeneration;
@synthesize zoomUpdateScheduled = _zoomUpdateScheduled;
@synthesize zoomRequestGeneration = _zoomRequestGeneration;
@synthesize cameraSwitchZoomRequestGeneration = _cameraSwitchZoomRequestGeneration;

@end
