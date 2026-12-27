#import <AVFoundation/AVFoundation.h>
#import "RLVCameraFilter.h"

/// Writes one rolling movie from camera sample buffers. Call append and stop
/// on the capture session queue. The completion may run on a writer queue.
@interface RLVFrameMovieRecorder : NSObject

@property (atomic, assign, readonly, getter=isRecording) BOOL recording;
@property (nonatomic, assign, readonly) CMTime startTime;
/// Applied zoom factor for software-zoomed pipelines. Call on the capture session queue.
@property (nonatomic, assign) CGFloat softwareZoomFactor;
/// Filter baked into every frame of this recorder's segment. Must be set before
/// the first append and must not change while the segment records.
@property (nonatomic, assign) RLVCameraFilter filter;

- (id)initWithURL:(NSURL *)url
      orientation:(AVCaptureVideoOrientation)orientation
         mirrored:(BOOL)mirrored
     audioEnabled:(BOOL)audioEnabled
  maximumDuration:(NSTimeInterval)maximumDuration
       completion:(void (^)(NSURL *url, NSError *error))completion;
- (BOOL)appendVideoSampleBuffer:(CMSampleBufferRef)sample;
- (BOOL)appendAudioSampleBuffer:(CMSampleBufferRef)sample;
- (void)stopRecording;

@end
