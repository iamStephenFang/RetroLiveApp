#import <UIKit/UIKit.h>

/// Focus reticle overlay clipped to the visible preview frame.
/// Owns the reticle appearance, its entry and exit animations, and the auto-hide timer.
@interface RLVFocusReticleView : UIView

/// Shows the reticle at a point expressed in the containing preview view's coordinate space.
/// The receiver's frame is treated as the visible preview bounds.
- (void)showAtPreviewPoint:(CGPoint)point;

/// Fades the reticle out if it is visible and cancels any pending auto-hide.
- (void)hideAnimated;

@end