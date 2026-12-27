#import "RLVFilteredPreviewRenderer.h"
#import "RLVCaptureEvent.h"
#import <AVFoundation/AVFoundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

/// Lifecycle states reported by the capture controller.
typedef NS_ENUM(NSInteger, RLVCaptureState) {
    RLVCaptureStateIdle,
    RLVCaptureStatePreparing,
    RLVCaptureStateRunning,
    RLVCaptureStateCapturing,
    RLVCaptureStateInterrupted,
    RLVCaptureStateFailed
};

/// The device operations that accepted a requested point of interest.
typedef NS_OPTIONS(NSUInteger, RLVPointOfInterestResult) {
    RLVPointOfInterestResultNone = 0,
    RLVPointOfInterestResultFocus = 1 << 0,
    RLVPointOfInterestResultExposure = 1 << 1
};

@protocol RLVCaptureControllerDelegate;

/// Owns the AVFoundation capture session and rolling-motion capture.
///
/// All public entry points must be invoked on the main thread. Delegate callbacks and
/// completion blocks are delivered on the main thread.
@interface RLVCaptureController : NSObject

@property (nonatomic, assign) id<RLVCaptureControllerDelegate> delegate;
/// Current lifecycle state. Observe delegate changes rather than polling during transitions.
@property (nonatomic, assign, readonly) RLVCaptureState state;
/// Layer attached to the current session; it may be replaced during foreground recovery.
@property (atomic, strong, readonly) AVCaptureVideoPreviewLayer *previewLayer;
/// Visible, unzoomed preview rectangle in previewView coordinates. Owned by
/// the camera view and used for gesture hit-testing and overlay layout.
@property (nonatomic, assign) CGRect previewVisibleFrame;
/// For video-data capture, true after the first frame from the current run.
@property (nonatomic, assign, readonly, getter=isPreviewFrameReady) BOOL previewFrameReady;
@property (nonatomic, assign, readonly) AVCaptureDevicePosition cameraPosition;
@property (nonatomic, assign, readonly, getter=isSwitchingCamera) BOOL switchingCamera;
@property (nonatomic, assign, readonly) AVCaptureFlashMode flashMode;
/// Committed magnification and the effective limit for the active camera.
@property (nonatomic, assign, readonly) CGFloat zoomFactor;
/// Latest clamped target requested on the main thread.
@property (nonatomic, assign, readonly) CGFloat requestedZoomFactor;
@property (nonatomic, assign, readonly) CGFloat maximumZoomFactor;
/// YES when preview pixels must be zoomed in software because the active
/// pipeline cannot use AVCaptureDevice.videoZoomFactor (iOS 6).
@property (nonatomic, assign, readonly) BOOL usesSoftwareZoom;
@property (nonatomic, assign, readonly, getter=isRecordingMotion) BOOL recordingMotion;
/// Whether rolling motion should accompany stills when the device supports it.
@property (nonatomic, assign, getter=isMotionCaptureEnabled) BOOL motionCaptureEnabled;
/// Active capture filter. Invalid values resolve to Original. Set on the main
/// thread; changing it while rolling restarts the segment with the new look.
@property (atomic, assign) RLVCameraFilter filter;
/// YES when the active capture pipeline delivers video frames that can feed the
/// filtered preview and rolling motion.
@property (nonatomic, assign, readonly) BOOL supportsFilters;

/// Configures capture devices and outputs. A nil error means the controller is ready to start.
- (void)prepareWithCompletion:(void (^)(NSError *error))completion;
/// Starts a prepared session. Repeated calls while starting or running are ignored.
- (void)startRunning;
/// Stops capture and returns the controller to its idle state.
- (void)stopRunning;
/// Stops session work while preserving enough state for foreground recovery.
- (void)interrupt;
/// Captures a still and, when enabled and available, its rolling-motion companion.
///
/// - Parameters:
///   - orientation: Orientation written to the asset manifest.
///   - videoOrientation: Orientation applied to the captured video connection.
///   - aspectRatio: Requested still crop ratio using the protocol values (for example, `4:3`).
- (void)capturePhotoWithOrientation:(RLVCaptureOrientation)orientation
                   videoOrientation:(AVCaptureVideoOrientation)videoOrientation
                         aspectRatio:(NSString *)aspectRatio;
/// Updates preview and rolling-video connections without changing control rotation.
- (void)updateVideoOrientation:(AVCaptureVideoOrientation)videoOrientation;
/// Switches between available front and rear cameras while preserving session ownership.
- (void)switchCamera;
/// Returns a downscaled snapshot of the latest preview frame, rotated to
/// match the portrait-locked preview layer for the active camera.
/// Returns NULL when no frame is available. The caller owns the image.
- (CGImageRef)copyLatestPreviewSnapshotImage CF_RETURNS_RETAINED;
/// Applies a supported flash mode to the active camera; unsupported modes are ignored.
- (void)setFlashMode:(AVCaptureFlashMode)flashMode;
/// Requests a continuous capture-pipeline zoom update. Values are clamped to
/// the active camera's effective range and device work is coalesced. Returns a
/// generation that identifies the eventual applied-factor delegate callback.
- (NSUInteger)requestZoomFactor:(CGFloat)zoomFactor;
/// Requests focus and exposure at an AVFoundation device-coordinate point in the unit square.
/// The completion value identifies which independently supported operations were applied.
///
/// - Parameters:
///   - devicePoint: AVFoundation device-coordinate point, with both axes in the unit interval.
///   - completion: Main-thread callback describing the operations the active device accepted.
- (void)focusAndExposeAtDevicePoint:(CGPoint)devicePoint
                         completion:(void (^)(RLVPointOfInterestResult result))completion;

@end

@protocol RLVCaptureControllerDelegate <NSObject>
@optional
/// Reports lifecycle changes on the main thread.
- (void)captureController:(RLVCaptureController *)controller didChangeState:(RLVCaptureState)state;
- (void)captureController:(RLVCaptureController *)controller didChangePreviewFrameReady:(BOOL)ready;
- (void)captureController:(RLVCaptureController *)controller didChangeCameraPosition:(AVCaptureDevicePosition)position;
/// Reports the first video frame produced by the new input after a camera switch.
- (void)captureController:(RLVCaptureController *)controller didReceiveFirstFrameForCameraPosition:(AVCaptureDevicePosition)position;
- (void)captureController:(RLVCaptureController *)controller
       didChangeZoomFactor:(CGFloat)zoomFactor
         maximumZoomFactor:(CGFloat)maximumZoomFactor
          requestGeneration:(NSUInteger)requestGeneration;
- (void)captureController:(RLVCaptureController *)controller didChangeMotionCaptureEnabled:(BOOL)enabled;
/// Delivers capture output for validation and permanent storage; motionURL may be nil.
- (void)captureController:(RLVCaptureController *)controller
      didCapturePhotoData:(NSData *)photoData
                motionURL:(NSURL *)motionURL
                    event:(RLVCaptureEvent *)event;
/// Reports a capture failure that the controller could not recover or degrade around.
- (void)captureController:(RLVCaptureController *)controller didFailWithError:(NSError *)error;
/// Delivers filtered preview frames on the main thread in sensor orientation; the
/// image reference is only valid for the duration of the callback.
- (void)captureController:(RLVCaptureController *)controller didRenderFilteredPreviewImage:(RLVPreviewImage)image;
@end
