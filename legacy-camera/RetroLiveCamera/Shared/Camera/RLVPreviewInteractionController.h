#import <UIKit/UIKit.h>

@class RLVCaptureController;
@class RLVFocusPreviewView;
@class RLVFocusReticleView;
@class RLVZoomIndicatorView;

/// Owns preview-surface interaction: tap-to-focus, double-tap zoom, pinch zoom, and their
/// feedback views. It issues requests through RLVCaptureController and never presents screens
/// or accesses capture devices directly.
@interface RLVPreviewInteractionController : NSObject

/// Whether focus and zoom interactions are accepted; mirrors the availability into gesture
/// recognizers and the zoom readout.
@property (nonatomic, assign, getter=isEnabled) BOOL enabled;

/// Installs the preview gesture recognizers and the zoom readout action on the supplied views.
///
/// - Parameters:
///   - captureController: Capture controller that receives focus and zoom requests.
///   - previewView: Preview surface that hosts the gestures.
///   - focusReticleView: Reticle overlay positioned by the camera controller.
///   - zoomIndicatorView: Zoom readout shown and hidden by this controller.
///   - isInteractionAvailable: Returns whether camera interaction is currently allowed.
- (id)initWithCaptureController:(RLVCaptureController *)captureController
                     previewView:(UIView *)previewView
               focusReticleView:(RLVFocusReticleView *)focusReticleView
              zoomIndicatorView:(RLVZoomIndicatorView *)zoomIndicatorView
         isInteractionAvailable:(BOOL (^)(void))isInteractionAvailable;

/// Invalidates in-flight focus requests and fades the focus reticle.
- (void)cancelFocusFeedback;

/// Invalidates focus feedback and hides the zoom readout, clearing transient gesture feedback.
- (void)cancelPendingFeedback;

/// Handles a centered focus request from the accessible preview.
- (BOOL)focusPreviewViewDidRequestCenterFocus:(RLVFocusPreviewView *)previewView;

/// Updates the zoom readout after the capture controller reports a magnification change.
- (void)didChangeZoomFactor:(CGFloat)zoomFactor
         maximumZoomFactor:(CGFloat)maximumZoomFactor
          requestGeneration:(NSUInteger)requestGeneration;

@end