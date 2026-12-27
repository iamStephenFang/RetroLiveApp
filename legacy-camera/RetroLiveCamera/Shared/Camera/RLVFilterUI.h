#import <UIKit/UIKit.h>
#import "RLVCameraFilter.h"

/// Height of the horizontal filter chooser strip used by camera and detail screens.
FOUNDATION_EXPORT CGFloat const RLVFilterChooserHeight;

FOUNDATION_EXPORT CGFloat const RLVFilterIconSide;

/// Canvas side of the flat asset-detail toolbar variant of the filter glyph
/// in regular (portrait) bar metrics.
FOUNDATION_EXPORT CGFloat const RLVFilterToolbarIconSide;

/// Canvas side of the flat asset-detail toolbar variant of the filter glyph
/// in compact (phone landscape) bar metrics.
FOUNDATION_EXPORT CGFloat const RLVFilterToolbarCompactIconSide;

/// Returns the three-circle filter glyph used for camera and legacy detail controls.
FOUNDATION_EXPORT UIImage *RLVFilterIconImage(UIColor *color, CGFloat size);

/// Shared active yellow used by filter controls and selected chooser cells.
FOUNDATION_EXPORT UIColor *RLVFilterActiveTintColor(void);

/// Applies the shared three-circle glyph, highlight color and accessibility
/// image states to a camera or legacy detail filter button.
FOUNDATION_EXPORT void RLVFilterConfigureGlyphButton(UIButton *button, BOOL highlighted);

/// Returns the pixel-snapped three-circle glyph used in the Classic (iOS 7+)
/// asset-detail toolbar. Regular metrics use a 24-point glyph on a 26-point
/// canvas; compact phone-landscape metrics use an 18-point glyph on a
/// 20-point canvas so either variant keeps 1-point optical padding per side
/// and sits at the same spacing and scale as neighboring system items.
FOUNDATION_EXPORT UIImage *RLVFilterToolbarIconImage(UIColor *color, BOOL compact);

/// Decodes an orientation-corrected preview image from encoded image data,
/// bounded to `maximumPixelSize` on the long edge.
FOUNDATION_EXPORT UIImage *RLVFilterSourceImageFromData(NSData *data, CGFloat maximumPixelSize);

/// Static color preview shared by the camera and library filter strips.
FOUNDATION_EXPORT UIImage *RLVFilterSwatchImage(RLVCameraFilter filter, CGFloat pointSize);

/// Returns an aspect-preserving, bounded copy of `sourceImage` with `filter` applied.
FOUNDATION_EXPORT UIImage *RLVFilterImageByApplyingFilter(UIImage *sourceImage,
                                                          RLVCameraFilter filter,
                                                          CGFloat maximumPixelSize);
