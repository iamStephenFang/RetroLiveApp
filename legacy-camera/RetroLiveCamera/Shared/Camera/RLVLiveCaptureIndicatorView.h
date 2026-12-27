#import <UIKit/UIKit.h>

/// "LIVE" badge shown over the preview while a rolling-motion capture is recording.
/// Owns its label layout, auto-hide timer, and accessibility announcement.
@interface RLVLiveCaptureIndicatorView : UIView

/// Positions the badge inside the preview frame along the edge that currently points up.
/// The direction is expressed in the preview view's coordinate space.
- (void)layoutInPreviewFrame:(CGRect)previewFrame topDirection:(CGPoint)topDirection;

/// Reveals the badge, posts its accessibility announcement, and schedules a delayed fade.
- (void)flash;

/// Fades the badge out if it is visible and cancels any pending auto-hide.
- (void)hideAnimated;

@end