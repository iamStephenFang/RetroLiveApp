#import <Foundation/Foundation.h>
#import "RLVCameraFilter.h"

/// Error domain for failures while re-rendering an existing motion companion.
FOUNDATION_EXPORT NSString * const RLVVideoFilterErrorDomain;

/// Re-encodes an existing motion movie with a filter baked into every video frame,
/// preserving the source track transform and audio samples. Synchronous; call from
/// a background queue. Returns NO and removes `destinationURL` on failure.
@interface RLVVideoFilterRenderer : NSObject

+ (BOOL)writeFilteredMovieFromURL:(NSURL *)sourceURL
                            toURL:(NSURL *)destinationURL
                           filter:(RLVCameraFilter)filter
                            error:(NSError **)error;

@end