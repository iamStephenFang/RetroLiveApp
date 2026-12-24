#import <UIKit/UIKit.h>

/// Zoom magnification readout shown over the preview.
/// Owns its appearance, title, accessibility value, and visibility animation.
@interface RLVZoomIndicatorView : UIButton

/// Updates the displayed magnification and its accessible value.
- (void)setZoomFactor:(CGFloat)zoomFactor;

/// Cancels any running fade and reveals the indicator immediately.
- (void)show;

/// Fades the indicator out if it is visible.
- (void)hideAnimated;

@end