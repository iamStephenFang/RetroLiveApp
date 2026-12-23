#import <AVFoundation/AVFoundation.h>

/// Writes one rolling movie from camera sample buffers. Call append and stop
/// on the capture session queue. The completion may run on a writer queue.
@interface RLVFrameMovieRecorder : NSObject

@property (atomic, assign, readonly, getter=isRecording) BOOL recording;
@property (nonatomic, assign, readonly) CMTime startTime;

- (id)initWithURL:(NSURL *)url
      orientation:(AVCaptureVideoOrientation)orientation
         mirrored:(BOOL)mirrored
     audioEnabled:(BOOL)audioEnabled
  maximumDuration:(NSTimeInterval)maximumDuration
       completion:(void (^)(NSURL *url, NSError *error))completion;
- (void)appendVideoSampleBuffer:(CMSampleBufferRef)sample;
- (void)appendAudioSampleBuffer:(CMSampleBufferRef)sample;
- (void)stopRecording;

@end
