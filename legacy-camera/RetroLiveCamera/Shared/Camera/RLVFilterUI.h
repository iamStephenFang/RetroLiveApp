#import <UIKit/UIKit.h>
#import "RLVCameraFilter.h"

/// Height of the horizontal filter chooser strip used by camera and detail screens.
FOUNDATION_EXPORT CGFloat const RLVFilterChooserHeight;

/// Returns the three-circle filter glyph used for camera and detail controls.
FOUNDATION_EXPORT UIImage *RLVFilterIconImage(UIColor *color, CGFloat size);

/// Converts a sensor-oriented camera frame into an upright portrait image that
/// matches the live preview's rotation and front-camera mirroring.
FOUNDATION_EXPORT UIImage *RLVFilterUprightCameraImage(CGImageRef sensorImage, BOOL mirrored);

/// Decodes an orientation-corrected preview image from encoded image data or a
/// file URL, bounded to `maximumPixelSize` on the long edge.
FOUNDATION_EXPORT UIImage *RLVFilterSourceImageFromData(NSData *data, CGFloat maximumPixelSize);
FOUNDATION_EXPORT UIImage *RLVFilterSourceImageFromURL(NSURL *url, CGFloat maximumPixelSize);

/// Returns an aspect-preserving, bounded copy of `sourceImage` with `filter` applied.
FOUNDATION_EXPORT UIImage *RLVFilterImageByApplyingFilter(UIImage *sourceImage,
                                                          RLVCameraFilter filter,
                                                          CGFloat maximumPixelSize);

/// Renders one square, aspect-filled thumbnail with `filter` applied.
FOUNDATION_EXPORT UIImage *RLVFilterSquareThumbnail(UIImage *sourceImage,
                                                    RLVCameraFilter filter,
                                                    CGFloat pixelSize);

/// Returns one thumbnail per filter in enum order. Failed entries are NSNull.
FOUNDATION_EXPORT NSArray *RLVFilterThumbnailImagesForSourceImage(UIImage *sourceImage, CGFloat pixelSize);