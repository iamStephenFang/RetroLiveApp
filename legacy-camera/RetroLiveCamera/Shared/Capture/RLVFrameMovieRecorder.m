#import "RLVFrameMovieRecorder.h"
#import <AudioToolbox/AudioToolbox.h>
#import <math.h>

@interface RLVFrameMovieRecorder ()
@property (atomic, assign, readwrite, getter=isRecording) BOOL recording;
@property (nonatomic, assign, readwrite) CMTime startTime;
@property (nonatomic, strong) NSURL *url;
@property (nonatomic, strong) AVAssetWriter *writer;
@property (nonatomic, strong) AVAssetWriterInput *videoInput;
@property (nonatomic, strong) AVAssetWriterInput *audioInput;
@property (nonatomic, assign) AVCaptureVideoOrientation orientation;
@property (nonatomic, assign) BOOL mirrored;
@property (nonatomic, assign) BOOL audioEnabled;
@property (nonatomic, assign) NSTimeInterval maximumDuration;
@property (nonatomic, assign) BOOL finishing;
@property (nonatomic, copy) void (^completion)(NSURL *, NSError *);
@end

@implementation RLVFrameMovieRecorder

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
    }
    return self;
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

- (void)appendVideoSampleBuffer:(CMSampleBufferRef)sample
{
    if (self.finishing || !CMSampleBufferDataIsReady(sample)) return;
    if (!self.writer && ![self startWriterWithSampleBuffer:sample]) return;
    if (self.writer.status != AVAssetWriterStatusWriting) {
        [self finishWithError:self.writer.error];
        return;
    }
    if (self.videoInput.readyForMoreMediaData && ![self.videoInput appendSampleBuffer:sample]) {
        [self finishWithError:self.writer.error];
        return;
    }
    CMTime time = CMSampleBufferGetPresentationTimeStamp(sample);
    if (CMTimeGetSeconds(CMTimeSubtract(time, self.startTime)) >= self.maximumDuration) {
        [self stopRecording];
    }
}

- (void)appendAudioSampleBuffer:(CMSampleBufferRef)sample
{
    if (!self.recording || !self.audioInput.readyForMoreMediaData ||
        !CMSampleBufferDataIsReady(sample)) return;
    CMTime time = CMSampleBufferGetPresentationTimeStamp(sample);
    if (CMTIME_IS_NUMERIC(time) && CMTimeCompare(time, self.startTime) >= 0) {
        if (![self.audioInput appendSampleBuffer:sample]) {
            [self finishWithError:self.writer.error];
        }
    }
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
