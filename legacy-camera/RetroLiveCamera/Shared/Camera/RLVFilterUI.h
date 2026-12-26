#import <UIKit/UIKit.h>
#import "RLVCameraFilter.h"

/// Height of the horizontal filter chooser strip used by camera and detail screens.
FOUNDATION_EXPORT CGFloat const RLVFilterChooserHeight;

/// Returns the three-circle filter glyph used for camera and detail controls.
FOUNDATION_EXPORT UIImage *RLVFilterIconImage(UIColor *color, CGFloat size);

/// Decodes an orientation-corrected preview image from encoded image data,
/// bounded to `maximumPixelSize` on the long edge.
FOUNDATION_EXPORT UIImage *RLVFilterSourceImageFromData(NSData *data, CGFloat maximumPixelSize);

/// Returns a small representative color swatch for `filter`; chooser cells use
/// these instead of rendering live camera frames.
FOUNDATION_EXPORT UIImage *RLVFilterSwatchImage(RLVCameraFilter filter, CGFloat pointSize);

/// Returns an aspect-preserving, bounded copy of `sourceImage` with `filter` applied.
FOUNDATION_EXPORT UIImage *RLVFilterImageByApplyingFilter(UIImage *sourceImage,
                                                          RLVCameraFilter filter,
                                                          CGFloat maximumPixelSize);
