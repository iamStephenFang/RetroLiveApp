#import <AVFoundation/AVFoundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import "RLVCameraFilter.h"

#if RLV_CLASSIC
#import <CoreImage/CoreImage.h>
#import <GLKit/GLKView.h>

typedef CIImage *RLVPreviewImage;

/// Renders directly to the camera overlay without reading pixels back to the CPU.
@interface RLVClassicFilterView : GLKView
- (BOOL)displayImage:(CIImage *)image;
@end
#else
typedef CGImageRef RLVPreviewImage;
#endif

/// Drops overlapping work and delivers sensor-oriented frames on the main queue.
@interface RLVFilteredPreviewRenderer : NSObject

/// Monotonic token used to discard frames rendered before a filter or state change.
@property (atomic, assign, readonly) NSUInteger generation;
/// Called on the main queue with a borrowed image valid for the callback.
@property (atomic, copy) void (^frameHandler)(RLVPreviewImage image, NSUInteger generation);

/// Invalidates in-flight frames and increments `generation`.
- (void)reset;
/// Submits the newest video sample buffer. Ignored while a previous frame renders.
- (void)submitSampleBuffer:(CMSampleBufferRef)sample
                    filter:(RLVCameraFilter)filter
                generation:(NSUInteger)generation;

@end