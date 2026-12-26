#import <AVFoundation/AVFoundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import "RLVCameraFilter.h"

/// Filters preview frames on a private serial queue and drops overlapping work.
/// Frames are delivered as sensor-oriented CGImages on the main queue.
@interface RLVFilteredPreviewRenderer : NSObject

/// Monotonic token used to discard frames rendered before a filter or state change.
@property (atomic, assign, readonly) NSUInteger generation;
/// Called on the main queue with a +0 CGImage reference valid for the callback.
@property (atomic, copy) void (^frameHandler)(CGImageRef image, NSUInteger generation);

/// Invalidates in-flight frames and increments `generation`.
- (void)reset;
/// Submits the newest video sample buffer. Ignored while a previous frame renders.
- (void)submitSampleBuffer:(CMSampleBufferRef)sample
                    filter:(RLVCameraFilter)filter
                generation:(NSUInteger)generation;

/// Renders an unfiltered, downscaled source frame for filter chooser thumbnails.
/// The completion runs on the main queue with a +0 CGImage reference valid for
/// the callback; `image` is NULL when rendering fails.
- (void)renderSourceImageForSampleBuffer:(CMSampleBufferRef)sample
                            maximumEdge:(size_t)maximumEdge
                             completion:(void (^)(CGImageRef image))completion;

@end