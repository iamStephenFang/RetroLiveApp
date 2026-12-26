#import "RLVLegacyCameraViewController.h"
#import "RLVLayout.h"
#import "RLVShutterButton.h"
#import <QuartzCore/QuartzCore.h>
#import <math.h>

static const NSUInteger RLVPreviewBladeCount = 6;
static const CFTimeInterval RLVPreviewOpeningDuration = 0.34;
static const CFTimeInterval RLVPreviewClosingDuration = 0.22;

typedef NS_ENUM(NSUInteger, RLVPreviewIrisState) {
    RLVPreviewIrisClosed,
    RLVPreviewIrisOpening,
    RLVPreviewIrisOpen,
    RLVPreviewIrisClosing
};

static UIBezierPath *RLVPreviewIrisPath(CGRect bounds, CGFloat radius, CGFloat angle)
{
    UIBezierPath *path = [UIBezierPath bezierPathWithRect:bounds];
    CGPoint center = CGPointMake(CGRectGetMidX(bounds), CGRectGetMidY(bounds));
    for (NSUInteger blade = 0; blade < RLVPreviewBladeCount; blade++) {
        CGFloat rotation = angle + blade * (2.0 * M_PI / RLVPreviewBladeCount);
        CGPoint point = CGPointMake(center.x + radius * cos(rotation), center.y + radius * sin(rotation));
        if (blade == 0) [path moveToPoint:point];
        else [path addLineToPoint:point];
    }
    [path closePath];
    return path;
}

static UIBezierPath *RLVPreviewOpenIrisPath(CGRect bounds)
{
    CGFloat cornerDistance = hypot(CGRectGetWidth(bounds), CGRectGetHeight(bounds)) * 0.5;
    // The open polygon must clear the corners even between its vertices.
    CGFloat radius = (cornerDistance + 1.0) / cos(M_PI / RLVPreviewBladeCount);
    return RLVPreviewIrisPath(bounds, radius, 0.4);
}

@interface RLVLegacyChromeView : UIView
@property (nonatomic, assign) BOOL top;
@end

@implementation RLVLegacyChromeView
- (void)drawRect:(CGRect)rect
{
    CGContextRef context = UIGraphicsGetCurrentContext();
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    UIColor *start = self.top ? [UIColor colorWithRed:0.24 green:0.25 blue:0.26 alpha:1] : [UIColor colorWithRed:0.19 green:0.20 blue:0.21 alpha:1];
    UIColor *end = self.top ? [UIColor colorWithRed:0.08 green:0.09 blue:0.10 alpha:1] : [UIColor colorWithRed:0.06 green:0.065 blue:0.07 alpha:1];
    NSArray *colors = [NSArray arrayWithObjects:(id)start.CGColor, (id)end.CGColor, nil];
    CGGradientRef gradient = CGGradientCreateWithColors(space, (__bridge CFArrayRef)colors, NULL);
    CGContextDrawLinearGradient(context, gradient, CGPointMake(0, 0), CGPointMake(0, CGRectGetHeight(rect)), 0);
    CGContextSetStrokeColorWithColor(context, [UIColor colorWithWhite:self.top ? 0.0 : 0.38 alpha:1].CGColor);
    CGContextMoveToPoint(context, 0, self.top ? CGRectGetHeight(rect) - 0.5 : 0.5);
    CGContextAddLineToPoint(context, CGRectGetWidth(rect), self.top ? CGRectGetHeight(rect) - 0.5 : 0.5);
    CGContextStrokePath(context);
    CGGradientRelease(gradient);
    CGColorSpaceRelease(space);
}
@synthesize top = _top;
@end

@interface RLVLegacyCameraViewController ()
@property (nonatomic, strong) CAGradientLayer *previewCover;
@property (nonatomic, strong) CAShapeLayer *previewCoverMask;
@property (nonatomic, strong) CAShapeLayer *previewBladeSeams;
@property (nonatomic, assign) NSUInteger irisTransitionGeneration;
@property (nonatomic, assign) RLVPreviewIrisState irisState;
@property (nonatomic, copy) void (^irisCloseCompletion)(void);
@property (nonatomic, assign) BOOL foregroundOpeningPending;
@property (nonatomic, strong) CADisplayLink *foregroundOpeningDisplayLink;
@end

@implementation RLVLegacyCameraViewController

- (void)loadView
{
    CGRect bounds = [[UIScreen mainScreen] bounds];
    UIView *root = [[UIView alloc] initWithFrame:bounds];
    root.backgroundColor = [UIColor blackColor];

    self.previewView = [[RLVFocusPreviewView alloc] initWithFrame:CGRectZero];
    self.previewView.backgroundColor = [UIColor blackColor];
    self.previewView.clipsToBounds = YES;
    [root addSubview:self.previewView];

    self.previewCover = [CAGradientLayer layer];
    self.previewCover.colors = @[(id)[UIColor colorWithWhite:0.18 alpha:1.0].CGColor,
                                 (id)[UIColor colorWithWhite:0.08 alpha:1.0].CGColor];
    self.previewCover.startPoint = CGPointMake(0.2, 0.0);
    self.previewCover.endPoint = CGPointMake(0.8, 1.0);
    self.previewCoverMask = [CAShapeLayer layer];
    self.previewCoverMask.fillRule = kCAFillRuleEvenOdd;
    self.previewCoverMask.fillColor = [UIColor blackColor].CGColor;
    self.previewCover.mask = self.previewCoverMask;
    self.previewBladeSeams = [CAShapeLayer layer];
    self.previewBladeSeams.fillColor = nil;
    self.previewBladeSeams.strokeColor = [UIColor colorWithWhite:0.0 alpha:0.40].CGColor;
    [self.previewCover addSublayer:self.previewBladeSeams];
    [self.previewView.layer addSublayer:self.previewCover];

    RLVLegacyChromeView *top = [[RLVLegacyChromeView alloc] initWithFrame:CGRectZero];
    top.top = YES;
    self.topChromeView = top;
    [root addSubview:top];

    RLVLegacyChromeView *bottom = [[RLVLegacyChromeView alloc] initWithFrame:CGRectZero];
    bottom.top = NO;
    self.bottomChromeView = bottom;
    [root addSubview:bottom];

    self.flashButton = [self chromeButtonWithTitle:nil];
    [top addSubview:self.flashButton];
    self.livePhotoButton = [self chromeButtonWithTitle:nil];
    [top addSubview:self.livePhotoButton];
    self.aspectRatioButton = [self chromeButtonWithTitle:@"4:3"];
    self.aspectRatioButton.titleLabel.font = [UIFont boldSystemFontOfSize:12.0];
    [top addSubview:self.aspectRatioButton];
    self.filterButton = [self chromeButtonWithTitle:RLVCameraFilterLocalizedName(RLVCameraFilterOriginal)];
    self.filterButton.titleLabel.font = [UIFont boldSystemFontOfSize:12.0];
    [top addSubview:self.filterButton];

    self.cameraSwitchButton = [self chromeButtonWithTitle:nil];
    self.cameraSwitchButton.accessibilityLabel = NSLocalizedString(@"camera.switch", nil);
    [bottom addSubview:self.cameraSwitchButton];

    self.thumbnailButton = [UIButton buttonWithType:UIButtonTypeCustom];
    self.thumbnailButton.layer.borderColor = [UIColor colorWithWhite:0.75 alpha:1].CGColor;
    self.thumbnailButton.layer.borderWidth = 1.0;
    self.thumbnailButton.layer.cornerRadius = 3.0;
    self.thumbnailButton.accessibilityLabel = NSLocalizedString(@"camera.last_photo", nil);
    [bottom addSubview:self.thumbnailButton];

    self.shutterButton = [[RLVLegacyShutterButton alloc] initWithFrame:CGRectZero];
    [bottom addSubview:self.shutterButton];

    CGFloat screenLongEdge = MAX(CGRectGetWidth(bounds), CGRectGetHeight(bounds));
    BOOL compactCameraChrome = screenLongEdge <= 480.0;
    CGSize shutterSize = compactCameraChrome ? CGSizeMake(96.0, 48.0) : CGSizeMake(76.0, 76.0);
    CGFloat bottomHeight = compactCameraChrome ? 50.0 : 96.0;
    CGFloat sideControlSize = compactCameraChrome ? 34.0 : 48.0;
    if (compactCameraChrome) self.thumbnailButton.layer.cornerRadius = 1.0;
    self.cameraLayout = RLVInstallCameraLayout(root, self.previewView, top, bottom, self.flashButton,
        self.livePhotoButton, self.aspectRatioButton, self.filterButton, self.thumbnailButton,
        self.shutterButton, shutterSize, bottomHeight, sideControlSize, self.cameraSwitchButton);

    self.rotatingControls = [NSArray arrayWithObjects:self.flashButton, self.livePhotoButton, self.aspectRatioButton,
        self.filterButton, self.cameraSwitchButton, self.thumbnailButton, nil];
    self.view = root;
}

- (void)viewWillAppear:(BOOL)animated
{
    [self resetPreviewIrisClosed];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(cameraDidEnterBackground:)
        name:UIApplicationDidEnterBackgroundNotification object:nil];
    [super viewWillAppear:animated];
}

- (void)viewDidAppear:(BOOL)animated
{
    [super viewDidAppear:animated];
    [self openPreviewIris];
}

- (void)viewWillDisappear:(BOOL)animated
{
    [super viewWillDisappear:animated];
    [[NSNotificationCenter defaultCenter] removeObserver:self name:UIApplicationDidEnterBackgroundNotification object:nil];
    self.foregroundOpeningPending = NO;
    [self resetPreviewIrisClosed];
}

- (void)applicationWillResignActive:(NSNotification *)notification
{
    self.foregroundOpeningPending = YES;
    [self.foregroundOpeningDisplayLink invalidate];
    self.foregroundOpeningDisplayLink = nil;
    [self closePreviewIrisForExit:YES completion:nil];
    // Home can take the app's transition snapshot before the run loop's
    // normal Core Animation commit. Submit the iris before stopping capture.
    [CATransaction flush];

    [super applicationWillResignActive:notification];
}

- (void)cameraDidEnterBackground:(NSNotification *)notification
{
    (void)notification;
    // UIKit can snapshot the window as it backgrounds the app. Preserve a
    // settled closed iris for that snapshot, even if the Home transition
    // interrupted the running animation.
    [self resetPreviewIrisClosed];
    [CATransaction flush];
}

- (void)applicationDidBecomeActive:(NSNotification *)notification
{
    if (self.foregroundOpeningPending) {
        // Present the same closed state as the outgoing snapshot before
        // restarting capture and revealing new frames.
        [self resetPreviewIrisClosed];
        [CATransaction flush];
    }
    [super applicationDidBecomeActive:notification];
    [self openPreviewIris];
}

- (void)prepareForLibraryPresentation:(void (^)(void))completion
{
    [self closePreviewIrisForExit:NO completion:completion];
}

- (void)viewDidLayoutSubviews
{
    [super viewDidLayoutSubviews];
    CGRect bounds = self.previewView.bounds;
    if (CGRectEqualToRect(self.previewCover.frame, bounds)) return;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.previewCover.frame = bounds;
    self.previewCoverMask.frame = self.previewCover.bounds;
    self.previewBladeSeams.frame = self.previewCover.bounds;
    BOOL open = self.irisState == RLVPreviewIrisOpening || self.irisState == RLVPreviewIrisOpen;
    UIBezierPath *path = open ? RLVPreviewOpenIrisPath(self.previewCover.bounds)
        : RLVPreviewIrisPath(self.previewCover.bounds, 0.0, 0.0);
    self.previewCoverMask.path = path.CGPath;

    UIBezierPath *seams = [UIBezierPath bezierPath];
    CGPoint center = CGPointMake(CGRectGetMidX(self.previewCover.bounds), CGRectGetMidY(self.previewCover.bounds));
    CGFloat length = hypot(center.x, center.y);
    for (NSUInteger blade = 0; blade < RLVPreviewBladeCount; blade++) {
        CGFloat angle = blade * (2.0 * M_PI / RLVPreviewBladeCount);
        [seams moveToPoint:center];
        [seams addQuadCurveToPoint:CGPointMake(center.x + length * cos(angle + 0.32),
                                               center.y + length * sin(angle + 0.32))
                    controlPoint:CGPointMake(center.x + length * 0.45 * cos(angle),
                                              center.y + length * 0.45 * sin(angle))];
    }
    self.previewBladeSeams.path = seams.CGPath;
    [CATransaction commit];
}

- (void)captureController:(RLVCaptureController *)controller didChangeState:(RLVCaptureState)state
{
    [super captureController:controller didChangeState:state];
    if (state == RLVCaptureStateInterrupted) {
        [self closePreviewIrisForExit:NO completion:nil];
    } else if (state == RLVCaptureStateFailed) {
        if (!self.isLibraryOpening) [self resetPreviewIrisClosed];
    } else if ([self isCameraPreviewReady]) {
        [self openPreviewIris];
    }
}

- (void)captureController:(RLVCaptureController *)controller didChangePreviewFrameReady:(BOOL)ready
{
    [super captureController:controller didChangePreviewFrameReady:ready];
    if (ready) [self openPreviewIris];
}

- (void)resetPreviewIrisClosed
{
    [self.foregroundOpeningDisplayLink invalidate];
    self.foregroundOpeningDisplayLink = nil;
    self.irisTransitionGeneration += 1;
    self.irisState = RLVPreviewIrisClosed;
    self.irisCloseCompletion = nil;
    self.previewOpeningInProgress = YES;
    [self.previewCoverMask removeAllAnimations];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.previewCoverMask.path = RLVPreviewIrisPath(self.previewCover.bounds, 0.0, 0.0).CGPath;
    self.previewCover.hidden = NO;
    [CATransaction commit];
}

- (void)closePreviewIrisForExit:(BOOL)exiting completion:(void (^)(void))completion
{
    if (self.irisState == RLVPreviewIrisClosed) {
        if (completion) completion();
        return;
    }
    if (self.irisState == RLVPreviewIrisClosing && !exiting) {
        if (completion) self.irisCloseCompletion = completion;
        return;
    }
    CGRect bounds = self.previewCover.bounds;
    UIBezierPath *closedPath = RLVPreviewIrisPath(bounds, 0.0, 0.0);
    CAShapeLayer *presentation = (CAShapeLayer *)self.previewCoverMask.presentationLayer;
    UIBezierPath *openPath = RLVPreviewOpenIrisPath(bounds);
    CGPathRef currentPath = self.irisState == RLVPreviewIrisOpen ? openPath.CGPath : presentation.path;
    if (!currentPath) currentPath = self.previewCoverMask.path;

    CABasicAnimation *closing = [CABasicAnimation animationWithKeyPath:@"path"];
    closing.fromValue = (__bridge id)currentPath;
    closing.toValue = (__bridge id)closedPath.CGPath;
    closing.duration = RLVPreviewClosingDuration;
    closing.timingFunction = [CAMediaTimingFunction functionWithName:
        exiting ? kCAMediaTimingFunctionEaseInEaseOut : kCAMediaTimingFunctionEaseOut];

    NSUInteger generation = ++self.irisTransitionGeneration;
    self.irisState = RLVPreviewIrisClosing;
    self.irisCloseCompletion = completion;
    self.previewOpeningInProgress = YES;
    __weak RLVLegacyCameraViewController *controller = self;
    void (^finishClosing)(void) = ^{
        RLVLegacyCameraViewController *camera = controller;
        if (!camera || camera.irisTransitionGeneration != generation || camera.irisState != RLVPreviewIrisClosing) return;
        void (^finished)(void) = camera.irisCloseCompletion;
        [camera resetPreviewIrisClosed];

        if (finished) finished();
        [camera openPreviewIris];
    };
    [self.previewCoverMask removeAllAnimations];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [CATransaction setCompletionBlock:finishClosing];
    self.previewCoverMask.path = closedPath.CGPath;
    self.previewCover.hidden = NO;
    [self.previewCoverMask addAnimation:closing forKey:@"irisClosing"];
    [CATransaction commit];

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((RLVPreviewClosingDuration + 0.05) * NSEC_PER_SEC)),
        dispatch_get_main_queue(), finishClosing);
}

- (void)foregroundOpeningDisplayTick:(CADisplayLink *)link
{
    [link invalidate];
    self.foregroundOpeningDisplayLink = nil;
    self.foregroundOpeningPending = NO;

    [self openPreviewIris];
}

- (void)openPreviewIris
{
    if (![self isCameraPreviewReady] || self.isLibraryOpening ||
        self.irisState == RLVPreviewIrisOpen || self.irisState == RLVPreviewIrisOpening) return;
    if (self.foregroundOpeningPending) {
        // Let the closed foreground frame reach the compositor before
        // animating the newly available preview.
        if (!self.foregroundOpeningDisplayLink) {
            self.foregroundOpeningDisplayLink = [CADisplayLink displayLinkWithTarget:self
                selector:@selector(foregroundOpeningDisplayTick:)];
            [self.foregroundOpeningDisplayLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
        }
        return;
    }
    [self.view layoutIfNeeded];
    CGRect bounds = self.previewCover.bounds;
    UIBezierPath *openPath = RLVPreviewOpenIrisPath(bounds);
    CAShapeLayer *presentation = (CAShapeLayer *)self.previewCoverMask.presentationLayer;
    CGPathRef currentPath = [self.previewCoverMask animationForKey:@"irisClosing"] ? presentation.path : NULL;
    if (!currentPath) currentPath = self.previewCoverMask.path;
    CABasicAnimation *opening = [CABasicAnimation animationWithKeyPath:@"path"];
    opening.fromValue = (__bridge id)currentPath;
    opening.toValue = (__bridge id)openPath.CGPath;
    opening.duration = RLVPreviewOpeningDuration;
    opening.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];

    NSUInteger generation = ++self.irisTransitionGeneration;
    self.irisState = RLVPreviewIrisOpening;
    self.irisCloseCompletion = nil;

    __weak RLVLegacyCameraViewController *controller = self;
    void (^finishOpening)(void) = ^{
        if (controller.irisTransitionGeneration == generation && controller.irisState == RLVPreviewIrisOpening) {
            if ([controller isCameraPreviewReady] && !controller.isLibraryOpening) {
                [controller finishPreviewOpening];
            } else {
                [controller resetPreviewIrisClosed];
            }
        }
    };
    [self.previewCoverMask removeAnimationForKey:@"irisClosing"];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [CATransaction setCompletionBlock:finishOpening];
    self.previewCoverMask.path = openPath.CGPath;
    [self.previewCoverMask addAnimation:opening forKey:@"irisOpening"];
    [CATransaction commit];
    // On older systems a removed animation may lose its completion during a
    // modal transition. A ready camera must never remain locked by the iris.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
        (int64_t)((RLVPreviewOpeningDuration + 0.1) * NSEC_PER_SEC)), dispatch_get_main_queue(), finishOpening);
}

- (void)finishPreviewOpening
{
    self.irisTransitionGeneration += 1;
    self.irisState = RLVPreviewIrisOpen;
    [self.previewCoverMask removeAllAnimations];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.previewCover.hidden = YES;
    [CATransaction commit];
    self.previewOpeningInProgress = NO;
}

- (UIButton *)chromeButtonWithTitle:(NSString *)title
{
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    [button setTitle:title forState:UIControlStateNormal];
    [button setTitleColor:[UIColor colorWithWhite:0.9 alpha:1] forState:UIControlStateNormal];
    [button setTitleColor:[UIColor colorWithWhite:0.58 alpha:1] forState:UIControlStateHighlighted];
    button.titleLabel.shadowColor = [UIColor blackColor];
    button.titleLabel.shadowOffset = CGSizeMake(0, -1);
    return button;
}

@end
