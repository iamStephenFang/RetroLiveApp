#import "RLVPreviewInteractionController.h"
#import "RLVCaptureController.h"
#import "RLVFocusReticleView.h"
#import "RLVZoomIndicatorView.h"
#import "RLVZoomMath.h"
#import <math.h>

@interface RLVPreviewInteractionController () <UIGestureRecognizerDelegate>
@property (nonatomic, strong) RLVCaptureController *captureController;
@property (nonatomic, strong) UIView *previewView;
@property (nonatomic, strong) RLVFocusReticleView *focusReticleView;
@property (nonatomic, strong) RLVZoomIndicatorView *zoomIndicatorView;
@property (nonatomic, copy) BOOL (^availabilityCheck)(void);
@property (nonatomic, strong) UITapGestureRecognizer *focusTapGestureRecognizer;
@property (nonatomic, strong) UITapGestureRecognizer *zoomDoubleTapGestureRecognizer;
@property (nonatomic, strong) UIPinchGestureRecognizer *zoomPinchGestureRecognizer;
@property (nonatomic, assign) NSUInteger focusRequestGeneration;
@property (nonatomic, assign) CGFloat previousPinchScale;
@property (nonatomic, assign, getter=isZoomGestureActive) BOOL zoomGestureActive;
@property (nonatomic, assign) NSUInteger zoomDiscreteFeedbackGeneration;
@end

@implementation RLVPreviewInteractionController

- (id)initWithCaptureController:(RLVCaptureController *)captureController
                     previewView:(UIView *)previewView
               focusReticleView:(RLVFocusReticleView *)focusReticleView
              zoomIndicatorView:(RLVZoomIndicatorView *)zoomIndicatorView
         isInteractionAvailable:(BOOL (^)(void))isInteractionAvailable
{
    self = [super init];
    if (!self) return nil;

    self.captureController = captureController;
    self.previewView = previewView;
    self.focusReticleView = focusReticleView;
    self.zoomIndicatorView = zoomIndicatorView;
    self.availabilityCheck = isInteractionAvailable;

    self.focusTapGestureRecognizer = [[UITapGestureRecognizer alloc] initWithTarget:self
        action:@selector(previewTapped:)];
    self.focusTapGestureRecognizer.numberOfTouchesRequired = 1;
    self.focusTapGestureRecognizer.delegate = self;
    [self.previewView addGestureRecognizer:self.focusTapGestureRecognizer];
    self.zoomDoubleTapGestureRecognizer = [[UITapGestureRecognizer alloc] initWithTarget:self
        action:@selector(previewDoubleTapped:)];
    self.zoomDoubleTapGestureRecognizer.numberOfTapsRequired = 2;
    self.zoomDoubleTapGestureRecognizer.numberOfTouchesRequired = 1;
    self.zoomDoubleTapGestureRecognizer.delegate = self;
    [self.previewView addGestureRecognizer:self.zoomDoubleTapGestureRecognizer];
    [self.focusTapGestureRecognizer requireGestureRecognizerToFail:self.zoomDoubleTapGestureRecognizer];
    self.zoomPinchGestureRecognizer = [[UIPinchGestureRecognizer alloc] initWithTarget:self
        action:@selector(previewPinched:)];
    self.zoomPinchGestureRecognizer.delegate = self;
    [self.previewView addGestureRecognizer:self.zoomPinchGestureRecognizer];
    [self.zoomIndicatorView addTarget:self action:@selector(zoomIndicatorPressed:)
                     forControlEvents:UIControlEventTouchUpInside];
    return self;
}

- (void)setEnabled:(BOOL)enabled
{
    _enabled = enabled;
    self.focusTapGestureRecognizer.enabled = enabled;
    BOOL zoomEnabled = enabled && self.captureController.maximumZoomFactor > 1.0;
    self.zoomDoubleTapGestureRecognizer.enabled = zoomEnabled;
    self.zoomPinchGestureRecognizer.enabled = zoomEnabled;
    self.zoomIndicatorView.enabled = enabled;
}

- (void)cancelFocusFeedback
{
    self.focusRequestGeneration += 1;
    [self.focusReticleView hideAnimated];
}

- (void)cancelPendingFeedback
{
    [self cancelFocusFeedback];
    [self hideZoomIndicator];
}

- (BOOL)isInteractionAllowed
{
    return self.availabilityCheck ? self.availabilityCheck() : YES;
}

- (void)previewTapped:(UITapGestureRecognizer *)recognizer
{
    if (self.isZoomGestureActive) return;
    [self requestFocusAtPreviewPoint:[recognizer locationInView:self.previewView]];
}

- (void)previewDoubleTapped:(UITapGestureRecognizer *)recognizer
{
    if (![self isInteractionAllowed]) return;
    CGPoint point = [recognizer locationInView:self.previewView];
    if (!CGRectContainsPoint(self.captureController.previewLayer.frame, point)) return;

    CGFloat targetFactor = RLVZoomFactorForDoubleTap(self.captureController.requestedZoomFactor,
        self.captureController.maximumZoomFactor);
    [self cancelFocusFeedback];
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(hideZoomIndicator) object:nil];
    self.zoomDiscreteFeedbackGeneration = [self.captureController requestZoomFactor:targetFactor];
}

- (void)zoomIndicatorPressed:(id)sender
{
    (void)sender;
    if (![self isInteractionAllowed]) return;
    [self cancelFocusFeedback];
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(hideZoomIndicator) object:nil];
    self.zoomDiscreteFeedbackGeneration = [self.captureController requestZoomFactor:1.0];
}

- (void)previewPinched:(UIPinchGestureRecognizer *)recognizer
{
    if (![self isInteractionAllowed]) return;
    CGPoint point = [recognizer locationInView:self.previewView];
    CGRect previewFrame = self.captureController.previewLayer.frame;
    if (recognizer.state == UIGestureRecognizerStateBegan) {
        if (!CGRectContainsPoint(previewFrame, point)) {
            recognizer.enabled = NO;
            recognizer.enabled = YES;
            return;
        }
        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(hideZoomIndicator) object:nil];
        self.zoomGestureActive = YES;
        [self cancelFocusFeedback];
        self.previousPinchScale = recognizer.scale;
    }
    if (recognizer.state == UIGestureRecognizerStateBegan ||
        recognizer.state == UIGestureRecognizerStateChanged) {
        CGFloat scaleDelta = self.previousPinchScale > 0.0
            ? recognizer.scale / self.previousPinchScale : 1.0;
        CGFloat requestedFactor = RLVZoomFactorForGesture(
            self.captureController.requestedZoomFactor, scaleDelta,
            self.captureController.maximumZoomFactor);
        [self.captureController requestZoomFactor:requestedFactor];
        self.previousPinchScale = recognizer.scale;
    }
    if (recognizer.state == UIGestureRecognizerStateEnded ||
        recognizer.state == UIGestureRecognizerStateCancelled ||
        recognizer.state == UIGestureRecognizerStateFailed) {
        self.zoomGestureActive = NO;
        if (!RLVZoomFactorRequiresPersistentFeedback(self.captureController.zoomFactor)) {
            [NSObject cancelPreviousPerformRequestsWithTarget:self
                                                     selector:@selector(hideZoomIndicator)
                                                       object:nil];
            [self performSelector:@selector(hideZoomIndicator) withObject:nil afterDelay:0.75];
        }
    }
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer
{
    if (gestureRecognizer == self.focusTapGestureRecognizer ||
        gestureRecognizer == self.zoomDoubleTapGestureRecognizer) return !self.isZoomGestureActive;
    if (gestureRecognizer == self.zoomPinchGestureRecognizer) {
        CGPoint point = [gestureRecognizer locationInView:self.previewView];
        return [self isInteractionAllowed] &&
            CGRectContainsPoint(self.captureController.previewLayer.frame, point);
    }
    return YES;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch
{
    (void)gestureRecognizer;
    return ![touch.view isDescendantOfView:self.zoomIndicatorView];
}

- (void)showZoomIndicator
{
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(hideZoomIndicator) object:nil];
    [self.zoomIndicatorView show];
}

- (void)hideZoomIndicator
{
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(hideZoomIndicator) object:nil];
    self.zoomGestureActive = NO;
    self.zoomDiscreteFeedbackGeneration = 0;
    [self.zoomIndicatorView hideAnimated];
}

- (BOOL)focusPreviewViewDidRequestCenterFocus:(RLVFocusPreviewView *)previewView
{
    (void)previewView;
    if (![self isInteractionAllowed]) return NO;
    [self requestFocusAtPreviewPoint:CGPointMake(
        CGRectGetMidX(self.captureController.previewLayer.frame),
        CGRectGetMidY(self.captureController.previewLayer.frame))];
    return YES;
}

- (void)requestFocusAtPreviewPoint:(CGPoint)point
{
    AVCaptureVideoPreviewLayer *previewLayer = self.captureController.previewLayer;
    if (![self isInteractionAllowed] || !previewLayer ||
        previewLayer.superlayer != self.previewView.layer ||
        !CGRectContainsPoint(previewLayer.frame, point)) return;

    CGPoint layerPoint = [self.previewView.layer convertPoint:point toLayer:previewLayer];
    CGPoint devicePoint = [previewLayer captureDevicePointOfInterestForPoint:layerPoint];
    if (!isfinite(devicePoint.x) || !isfinite(devicePoint.y) ||
        devicePoint.x < 0.0 || devicePoint.x > 1.0 ||
        devicePoint.y < 0.0 || devicePoint.y > 1.0) return;

    NSUInteger requestGeneration = ++self.focusRequestGeneration;
    [self.focusReticleView showAtPreviewPoint:point];
    __weak RLVPreviewInteractionController *controller = self;
    [self.captureController focusAndExposeAtDevicePoint:devicePoint
                                             completion:^(RLVPointOfInterestResult result) {
        if (!controller || requestGeneration != controller.focusRequestGeneration) return;
        if (result == RLVPointOfInterestResultNone) [controller.focusReticleView hideAnimated];
    }];
}

- (void)didChangeZoomFactor:(CGFloat)zoomFactor
         maximumZoomFactor:(CGFloat)maximumZoomFactor
          requestGeneration:(NSUInteger)requestGeneration
{
    (void)maximumZoomFactor;
    [self.zoomIndicatorView setZoomFactor:zoomFactor];
    BOOL persistentFeedback = RLVZoomFactorRequiresPersistentFeedback(zoomFactor);
    if (self.isZoomGestureActive || persistentFeedback) {
        self.zoomDiscreteFeedbackGeneration = 0;
        [self showZoomIndicator];
    } else if (!self.zoomIndicatorView.hidden ||
               (self.zoomDiscreteFeedbackGeneration == requestGeneration && requestGeneration > 0)) {
        self.zoomDiscreteFeedbackGeneration = 0;
        [self showZoomIndicator];
        [self performSelector:@selector(hideZoomIndicator) withObject:nil afterDelay:0.75];
    }
}

@synthesize enabled = _enabled;
@synthesize captureController = _captureController;
@synthesize previewView = _previewView;
@synthesize focusReticleView = _focusReticleView;
@synthesize zoomIndicatorView = _zoomIndicatorView;
@synthesize availabilityCheck = _availabilityCheck;
@synthesize focusTapGestureRecognizer = _focusTapGestureRecognizer;
@synthesize zoomDoubleTapGestureRecognizer = _zoomDoubleTapGestureRecognizer;
@synthesize zoomPinchGestureRecognizer = _zoomPinchGestureRecognizer;
@synthesize focusRequestGeneration = _focusRequestGeneration;
@synthesize previousPinchScale = _previousPinchScale;
@synthesize zoomGestureActive = _zoomGestureActive;
@synthesize zoomDiscreteFeedbackGeneration = _zoomDiscreteFeedbackGeneration;

@end
