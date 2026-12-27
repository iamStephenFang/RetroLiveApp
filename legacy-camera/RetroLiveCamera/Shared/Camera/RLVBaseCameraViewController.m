#import "RLVBaseCameraViewController.h"
#import "RLVAssetStore.h"
#import "RLVDeviceCapabilities.h"
#import "RLVFilterChooserView.h"
#import "RLVFilterUI.h"
#import "RLVFocusReticleView.h"
#import "RLVLibraryTabBarController.h"
#import "RLVLiveCaptureIndicatorView.h"
#import "RLVLayout.h"
#import "RLVPreviewInteractionController.h"
#import "RLVShutterButton.h"
#import "RLVThumbnailLoader.h"
#import "RLVZoomIndicatorView.h"
#import <QuartzCore/QuartzCore.h>
#import <math.h>

static NSString * const RLVAspectRatioDefaultsKey = @"RLVCameraAspectRatio";
static NSString * const RLVCameraFlipAnimationKey = @"RLVCameraSwitchFlip";
static const CFTimeInterval RLVCameraFlipHalfDuration = 0.22;
static const CGFloat RLVCameraFlipPerspectiveDepth = 800.0;
static const CGFloat RLVCameraFlipMaximumShade = 0.28;
static const CGFloat RLVCameraFlipWaitShade = 0.10;

typedef NS_ENUM(NSUInteger, RLVCameraFlipPhase) {
    RLVCameraFlipPhaseIdle,
    RLVCameraFlipPhaseWaitingForCamera,
    RLVCameraFlipPhaseAnimating
};

// The interface stays portrait-locked while chrome rotates with the device, so
// the flip axis follows the current control rotation: the preview always turns
// around the viewer's vertical axis and reads as a left-right flip on screen.
static CATransform3D RLVCameraFlipTransform(CGFloat angle, CGAffineTransform controls)
{
    CATransform3D transform = CATransform3DIdentity;
    transform.m34 = -1.0 / RLVCameraFlipPerspectiveDepth;
    return CATransform3DRotate(transform, angle, controls.c, controls.d, 0.0);
}

@implementation RLVFocusPreviewView

- (BOOL)accessibilityActivate
{
    if (!self.focusDelegate) return NO;
    return [self.focusDelegate focusPreviewViewDidRequestCenterFocus:self];
}

@synthesize focusDelegate = _focusDelegate;

@end

@interface RLVBaseCameraViewController () <UIAlertViewDelegate, RLVThumbnailLoaderDelegate, RLVFilterChooserViewDelegate>
@property (nonatomic, strong) RLVCaptureController *captureController;
@property (nonatomic, assign, readwrite, getter=isLibraryOpening) BOOL libraryOpening;
@property (nonatomic, assign) NSUInteger libraryRequestGeneration;
@property (nonatomic, strong) RLVCameraOrientationCoordinator *orientationCoordinator;
@property (nonatomic, strong, readwrite) RLVDeviceCapabilities *capabilities;
@property (nonatomic, strong) UIView *previewClipView;
@property (nonatomic, strong) UIView *filterPreviewView;
@property (nonatomic, strong) CALayer *filterPreviewLayer;
#if RLV_CLASSIC
@property (nonatomic, strong) RLVClassicFilterView *classicFilterView;
@property (nonatomic, assign) CGSize filterFrameSize;
#endif
@property (nonatomic, assign) BOOL displayingFilteredPreview;
@property (nonatomic, assign) AVCaptureDevicePosition filterPreviewLayoutPosition;
@property (nonatomic, strong) UIImageView *previewSnapshotView;
@property (nonatomic, strong) UIView *previewFlipShadeView;
@property (nonatomic, assign) RLVCameraFlipPhase cameraFlipPhase;
@property (nonatomic, assign) NSUInteger cameraFlipGeneration;
@property (nonatomic, assign) CGAffineTransform cameraFlipControls;
@property (nonatomic, strong) UIView *shutterOverlay;
@property (nonatomic, strong) RLVLiveCaptureIndicatorView *liveCaptureIndicator;
@property (nonatomic, strong) RLVFocusReticleView *focusReticleView;
@property (nonatomic, strong) RLVZoomIndicatorView *zoomIndicatorView;
@property (nonatomic, strong) RLVPreviewInteractionController *previewInteraction;
@property (nonatomic, assign, getter=isViewVisible) BOOL viewVisible;
@property (nonatomic, copy) NSString *activeAspectRatio;
@property (nonatomic, assign) RLVCameraFilter activeFilter;
@property (nonatomic, strong) RLVFilterChooserView *filterChooserView;
@property (nonatomic, assign) BOOL filterChooserVisible;
@property (nonatomic, assign, getter=isSavingAsset) BOOL savingAsset;
@property (nonatomic, strong) RLVThumbnailLoader *thumbnailLoader;
#if RLV_PERFORMANCE_DIAGNOSTICS
@property (nonatomic, strong) RLVPerformanceTrace *thumbnailTrace;
#endif
@property (nonatomic, strong) UIView *thumbnailBusyOverlay;
@property (nonatomic, strong) UIActivityIndicatorView *thumbnailActivityIndicator;
@property (nonatomic, strong) UIAlertView *errorAlertView;
- (void)attachPreviewLayerIfNeeded;
- (void)updatePreviewFrame;
- (void)updatePreviewLayerZoom;
- (void)updateFilteredPreviewLayout;
- (void)resetFilteredPreviewPresentation;
- (void)refreshFilterAvailability;
- (void)resetFilterToOriginal;
- (void)updateFilterButton;
- (void)setFilterChooserVisible:(BOOL)visible animated:(BOOL)animated;
- (void)applyFilterSelection:(RLVCameraFilter)filter;
- (void)updateFilterChooserLayout;
- (void)updateLiveCaptureIndicatorLayout;
- (void)updateZoomIndicatorLayout;
- (void)configureCameraActions;
- (BOOL)isCameraInteractionAvailable;
- (void)updateCameraControls;
- (void)configureThumbnailBusyIndicator;
- (void)configurePreviewIndicators;
- (void)addRotatingControl:(UIView *)control;
- (void)updateThumbnail;
- (void)beginCameraSwitchFlipWithSnapshot:(UIImage *)snapshot;
- (void)beginCameraFlipReveal;
- (void)resetCameraSwitchFlip;
@end

@implementation RLVBaseCameraViewController

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.capabilities = [RLVDeviceCapabilities currentCapabilities];
    self.captureController = [[RLVCaptureController alloc] init];
    self.captureController.delegate = self;
    self.orientationCoordinator = [[RLVCameraOrientationCoordinator alloc] init];
    self.orientationCoordinator.delegate = self;
    self.thumbnailLoader = [[RLVThumbnailLoader alloc] init];
    self.thumbnailLoader.delegate = self;
    NSString *savedAspectRatio = [[NSUserDefaults standardUserDefaults] stringForKey:RLVAspectRatioDefaultsKey];
    if (![@[@"4:3", @"1:1", @"16:9"] containsObject:savedAspectRatio]) savedAspectRatio = @"4:3";
    self.activeAspectRatio = savedAspectRatio;
    NSString *savedFilter = [[NSUserDefaults standardUserDefaults] stringForKey:RLVCameraFilterDefaultsKey];
    if (RLVFiltersEnabledForCurrentDevice()) {
        self.activeFilter = RLVCameraFilterFromIdentifier(savedFilter);
    } else {
        self.activeFilter = RLVCameraFilterOriginal;
        NSString *originalIdentifier = RLVCameraFilterIdentifier(RLVCameraFilterOriginal);
        if (![savedFilter isEqualToString:originalIdentifier]) {
            [[NSUserDefaults standardUserDefaults] setObject:originalIdentifier
                                                      forKey:RLVCameraFilterDefaultsKey];
            [[NSUserDefaults standardUserDefaults] synchronize];
        }
    }
    self.captureController.filter = self.activeFilter;
    [self configureCameraActions];
    [self configureThumbnailBusyIndicator];
    [self updateCameraControls];

    self.previewClipView = [[UIView alloc] initWithFrame:CGRectZero];
    self.previewClipView.backgroundColor = [UIColor clearColor];
    self.previewClipView.clipsToBounds = YES;
    self.previewClipView.userInteractionEnabled = NO;
    [self.previewView insertSubview:self.previewClipView atIndex:0];

    self.filterPreviewView = [[UIView alloc] initWithFrame:CGRectZero];
    self.filterPreviewView.backgroundColor = [UIColor clearColor];
    self.filterPreviewView.clipsToBounds = YES;
    self.filterPreviewView.userInteractionEnabled = NO;
    self.filterPreviewView.hidden = YES;
#if !RLV_CLASSIC
    self.filterPreviewLayer = [CALayer layer];
    self.filterPreviewLayer.anchorPoint = CGPointMake(0.5, 0.5);
    self.filterPreviewLayer.contentsGravity = kCAGravityResize;
    self.filterPreviewLayer.magnificationFilter = kCAFilterLinear;
    self.filterPreviewLayer.contentsScale = [[UIScreen mainScreen] scale];
    [self.filterPreviewView.layer addSublayer:self.filterPreviewLayer];
#endif
    [self.previewClipView addSubview:self.filterPreviewView];

    self.previewSnapshotView = [[UIImageView alloc] initWithFrame:CGRectZero];
    self.previewSnapshotView.backgroundColor = [UIColor clearColor];
    self.previewSnapshotView.contentMode = UIViewContentModeScaleAspectFill;
    self.previewSnapshotView.clipsToBounds = YES;
    self.previewSnapshotView.userInteractionEnabled = NO;
    self.previewSnapshotView.hidden = YES;
    [self.previewClipView addSubview:self.previewSnapshotView];

    // Shading inside the flipping stage approximates the dimmed face of an
    // iOS 6 card flip without touching the fixed camera chrome.
    self.previewFlipShadeView = [[UIView alloc] initWithFrame:CGRectZero];
    self.previewFlipShadeView.backgroundColor = [UIColor blackColor];
    self.previewFlipShadeView.alpha = 0.0;
    self.previewFlipShadeView.userInteractionEnabled = NO;
    self.previewFlipShadeView.isAccessibilityElement = NO;
    [self.previewClipView addSubview:self.previewFlipShadeView];

    self.shutterOverlay = [[UIView alloc] initWithFrame:self.previewView.bounds];
    self.shutterOverlay.backgroundColor = [UIColor blackColor];
    self.shutterOverlay.alpha = 0.0;
    self.shutterOverlay.userInteractionEnabled = NO;
    [self.previewView addSubview:self.shutterOverlay];
    RLVPinViewToEdges(self.shutterOverlay, self.previewView);
    [self configurePreviewIndicators];

    self.filterChooserView = [[RLVFilterChooserView alloc] initWithFrame:CGRectZero];
    self.filterChooserView.delegate = self;
    self.filterChooserView.selectedFilter = self.activeFilter;
    self.filterChooserView.hidden = YES;
    [self.view addSubview:self.filterChooserView];

    __weak RLVBaseCameraViewController *controller = self;
    [self.captureController prepareWithCompletion:^(NSError *error) {
        if (!controller) return;
        if (!error && (!controller.captureController.supportsFilters ||
            !RLVFiltersEnabledForCurrentDevice()) &&
            controller.activeFilter != RLVCameraFilterOriginal) {
            [controller resetFilterToOriginal];
        }
        [controller updateFilterButton];
        if (!error && controller.isViewVisible &&
            [[UIApplication sharedApplication] applicationState] == UIApplicationStateActive) {
            [controller attachPreviewLayerIfNeeded];
            [controller.captureController startRunning];
        }
    }];
    [self updateThumbnail];
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];

    [self.orientationCoordinator start];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(applicationWillResignActive:)
                                                 name:UIApplicationWillResignActiveNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(applicationDidBecomeActive:)
                                                 name:UIApplicationDidBecomeActiveNotification object:nil];
    [self attachPreviewLayerIfNeeded];
    [self refreshFilterAvailability];
    [self updateThumbnail];
}

- (void)viewDidAppear:(BOOL)animated
{
    [super viewDidAppear:animated];
    self.viewVisible = YES;
    [self updateCameraControls];

    // The library may still be releasing its media resources during dismissal.
    // Start once the camera is fully visible.
    if (self.captureController.state != RLVCaptureStatePreparing &&
        [[UIApplication sharedApplication] applicationState] == UIApplicationStateActive) {
        [self.captureController startRunning];
    }
}

- (void)viewWillDisappear:(BOOL)animated
{
    [super viewWillDisappear:animated];
    self.viewVisible = NO;
    [self cancelLibraryOpening];
    [self resetCameraSwitchFlip];
    [self.orientationCoordinator stop];
    [[NSNotificationCenter defaultCenter] removeObserver:self name:UIApplicationWillResignActiveNotification object:nil];
    [[NSNotificationCenter defaultCenter] removeObserver:self name:UIApplicationDidBecomeActiveNotification object:nil];
    [self.previewInteraction cancelPendingFeedback];
    [self setFilterChooserVisible:NO animated:NO];
    [self.captureController stopRunning];
}

- (void)applicationWillResignActive:(NSNotification *)notification
{
    (void)notification;

    [self cancelLibraryOpening];
    [self resetCameraSwitchFlip];
    [self.previewInteraction cancelFocusFeedback];
    [self setFilterChooserVisible:NO animated:NO];
    [self.captureController interrupt];
}

- (void)applicationDidBecomeActive:(NSNotification *)notification
{
    (void)notification;

    [self updateCameraControls];
    if (!self.isViewVisible || self.captureController.state == RLVCaptureStatePreparing) return;
    [self.captureController startRunning];
}

- (void)viewDidLayoutSubviews
{
    [super viewDidLayoutSubviews];
    [self updatePreviewFrame];
    [self updateFilterChooserLayout];
    [self updateLiveCaptureIndicatorLayout];
    [self updateZoomIndicatorLayout];
}

- (void)updatePreviewFrame
{
    CGRect bounds = self.previewView.bounds;
    if (CGRectIsEmpty(bounds)) return;
    CGFloat landscapeRatio = 4.0 / 3.0;
    if ([self.activeAspectRatio isEqualToString:@"1:1"]) landscapeRatio = 1.0;
    else if ([self.activeAspectRatio isEqualToString:@"16:9"]) landscapeRatio = 16.0 / 9.0;
    CGFloat portraitRatio = 1.0 / landscapeRatio;
    CGFloat width = CGRectGetWidth(bounds);
    CGFloat height = width / portraitRatio;
    if (height > CGRectGetHeight(bounds)) {
        height = CGRectGetHeight(bounds);
        width = height * portraitRatio;
    }
    CGRect previewFrame = CGRectIntegral(CGRectMake(
        CGRectGetMidX(bounds) - width * 0.5, CGRectGetMidY(bounds) - height * 0.5, width, height));
    self.captureController.previewVisibleFrame = previewFrame;
    // Avoid setting frame while the preview is rotating.
    self.previewClipView.bounds = (CGRect){CGPointZero, previewFrame.size};
    self.previewClipView.center = CGPointMake(CGRectGetMidX(previewFrame), CGRectGetMidY(previewFrame));
    self.previewFlipShadeView.frame = self.previewClipView.bounds;
    self.filterPreviewView.frame = self.previewClipView.bounds;
    self.focusReticleView.frame = previewFrame;
    [self updatePreviewLayerZoom];
    [self updateFilteredPreviewLayout];
}

- (void)updatePreviewLayerZoom
{
    AVCaptureVideoPreviewLayer *previewLayer = self.captureController.previewLayer;
    CGSize visibleSize = self.previewClipView.bounds.size;
    if (!previewLayer || visibleSize.width <= 0.0 || visibleSize.height <= 0.0) return;
    CGFloat factor = 1.0;
    if (self.captureController.usesSoftwareZoom) {
        factor = MAX(1.0, self.captureController.zoomFactor);
    }
    previewLayer.bounds = CGRectMake(0.0, 0.0, visibleSize.width * factor, visibleSize.height * factor);
    previewLayer.position = CGPointMake(visibleSize.width * 0.5, visibleSize.height * 0.5);
    [self updateFilteredPreviewLayout];
}

- (void)updateFilteredPreviewLayout
{
    if (!self.filterPreviewLayer) return;
#if RLV_CLASSIC
    CGFloat imageWidth = self.filterFrameSize.width;
    CGFloat imageHeight = self.filterFrameSize.height;
#else
    id contents = self.filterPreviewLayer.contents;
    if (!contents) return;
    CGImageRef image = (__bridge CGImageRef)contents;
    CGFloat imageWidth = (CGFloat)CGImageGetWidth(image);
    CGFloat imageHeight = (CGFloat)CGImageGetHeight(image);
#endif
    CGSize visibleSize = self.filterPreviewView.bounds.size;
    if (imageWidth <= 0.0 || imageHeight <= 0.0 || visibleSize.width <= 0.0 || visibleSize.height <= 0.0) return;

    // Match the native preview layer: the preview connection stays portrait,
    // front camera frames are mirrored, and ResizeAspectFill covers the preview
    // frame. iOS 6 software zoom scales the same surface around its center.
    CGFloat zoom = 1.0;
    if (self.captureController.usesSoftwareZoom) {
        zoom = MAX(1.0, self.captureController.zoomFactor);
    }
    CGAffineTransform transform = CGAffineTransformMakeRotation((CGFloat)M_PI_2);
    if (self.captureController.cameraPosition == AVCaptureDevicePositionFront) {
        // Mirror before the quarter turn, matching RLVCreateVideoImage's
        // PortraitFront snapshot mapping used by the camera-switch flip.
        // Mirroring after rotation turns the portrait frame upside down.
        transform = CGAffineTransformConcat(CGAffineTransformMakeScale(-1.0, 1.0), transform);
    }
    CGFloat scale = MAX(visibleSize.width * zoom / imageHeight, visibleSize.height * zoom / imageWidth);
    // Swap geometry and camera flips atomically so Core Animation never
    // interpolates the preview layer between portrait/mirror transforms.
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.filterPreviewLayer.transform = CATransform3DMakeAffineTransform(transform);
#if RLV_CLASSIC
    self.classicFilterView.bounds = CGRectMake(0.0, 0.0, imageWidth * scale, imageHeight * scale);
#else
    self.filterPreviewLayer.bounds = CGRectMake(0.0, 0.0, imageWidth * scale, imageHeight * scale);
#endif
    self.filterPreviewLayer.position = CGPointMake(visibleSize.width * 0.5, visibleSize.height * 0.5);
    [CATransaction commit];
    self.filterPreviewLayoutPosition = self.captureController.cameraPosition;
}

- (void)resetFilteredPreviewPresentation
{
    self.displayingFilteredPreview = NO;
    self.filterPreviewLayoutPosition = AVCaptureDevicePositionUnspecified;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.filterPreviewView.hidden = YES;
#if RLV_CLASSIC
    self.filterFrameSize = CGSizeZero;
    [self.classicFilterView deleteDrawable];
#else
    self.filterPreviewLayer.contents = nil;
#endif
    self.captureController.previewLayer.hidden = NO;
    [CATransaction commit];
}

- (void)attachPreviewLayerIfNeeded
{
    AVCaptureVideoPreviewLayer *previewLayer = self.captureController.previewLayer;
    if (!previewLayer || previewLayer.superlayer == self.previewClipView.layer) return;
    [self.previewClipView.layer insertSublayer:previewLayer atIndex:0];
    AVCaptureConnection *previewConnection = previewLayer.connection;
    if ([previewConnection isVideoOrientationSupported]) {
        // The camera UI stays portrait-locked. Device orientation belongs to
        // captured media and rotating controls, not to the preview surface.
        previewConnection.videoOrientation = AVCaptureVideoOrientationPortrait;
    }
    [self updatePreviewFrame];
    [self.view setNeedsLayout];
}

- (NSUInteger)supportedInterfaceOrientations
{
    return UIInterfaceOrientationMaskPortrait;
}

- (BOOL)shouldAutorotate
{
    return NO;
}

- (UIInterfaceOrientation)preferredInterfaceOrientationForPresentation
{
    return UIInterfaceOrientationPortrait;
}

- (void)configureCameraActions
{
    [self.shutterButton addTarget:self action:@selector(shutterPressed:) forControlEvents:UIControlEventTouchUpInside];
    [self.thumbnailButton addTarget:self action:@selector(thumbnailPressed:) forControlEvents:UIControlEventTouchUpInside];
    [self.livePhotoButton addTarget:self action:@selector(livePhotoTogglePressed:) forControlEvents:UIControlEventTouchUpInside];
    [self.cameraSwitchButton addTarget:self action:@selector(cameraSwitchPressed:) forControlEvents:UIControlEventTouchUpInside];
    [self.flashButton addTarget:self action:@selector(flashPressed:) forControlEvents:UIControlEventTouchUpInside];
    [self.aspectRatioButton addTarget:self action:@selector(aspectRatioPressed:) forControlEvents:UIControlEventTouchUpInside];
    [self.filterButton addTarget:self action:@selector(filterPressed:) forControlEvents:UIControlEventTouchUpInside];
    [self.cameraSwitchButton setTitle:nil forState:UIControlStateNormal];
    [self.cameraSwitchButton setImage:[UIImage imageNamed:@"InterfaceIcons/RLVSwitchCamera"]
                             forState:UIControlStateNormal];
    self.cameraSwitchButton.accessibilityLabel = NSLocalizedString(@"camera.switch", nil);
    self.cameraSwitchButton.hidden = !self.capabilities.supportsFrontCamera;
    self.flashButton.hidden = !self.capabilities.supportsFlash;
    [self updateFlashButton];
    [self updateLivePhotoButton];
    [self updateAspectRatioButton];
    [self updateFilterButton];
    self.previewView.isAccessibilityElement = YES;
    self.previewView.accessibilityTraits = UIAccessibilityTraitButton;
    self.previewView.accessibilityLabel = NSLocalizedString(@"camera.preview", nil);
    self.previewView.accessibilityHint = NSLocalizedString(@"camera.focus.hint", nil);
    if ([self.previewView isKindOfClass:[RLVFocusPreviewView class]]) {
        [(RLVFocusPreviewView *)self.previewView setFocusDelegate:self];
    }
}

- (void)setPreviewOpeningInProgress:(BOOL)previewOpeningInProgress
{
    if (_previewOpeningInProgress == previewOpeningInProgress) return;
    _previewOpeningInProgress = previewOpeningInProgress;

    [self updateCameraControls];
}

- (BOOL)isCameraInteractionAvailable
{
    return self.isViewVisible &&
        [[UIApplication sharedApplication] applicationState] == UIApplicationStateActive &&
        self.captureController.state == RLVCaptureStateRunning &&
        self.captureController.isPreviewFrameReady &&
        !self.previewOpeningInProgress &&
        !self.isLibraryOpening && !self.captureController.isSwitchingCamera && !self.isSavingAsset &&
        self.cameraFlipPhase == RLVCameraFlipPhaseIdle;
}

- (BOOL)isLibraryPresentationAllowed
{
    return self.isViewVisible && [[UIApplication sharedApplication] applicationState] == UIApplicationStateActive &&
        self.captureController.state != RLVCaptureStateCapturing && !self.captureController.isSwitchingCamera &&
        self.cameraFlipPhase == RLVCameraFlipPhaseIdle &&
        !self.isSavingAsset && !self.presentedViewController && self.view.window != nil;
}

- (BOOL)isLibraryInteractionAvailable
{
    return [self isLibraryPresentationAllowed] && !self.isLibraryOpening;
}

- (BOOL)isCameraPreviewReady
{
    RLVCaptureState state = self.captureController.state;
    AVCaptureVideoPreviewLayer *layer = self.captureController.previewLayer;
    return self.isViewVisible && [[UIApplication sharedApplication] applicationState] == UIApplicationStateActive &&
        (state == RLVCaptureStateRunning || state == RLVCaptureStateCapturing) &&
        self.captureController.isPreviewFrameReady && !self.presentedViewController &&
        layer && layer.superlayer == self.previewClipView.layer;
}

- (void)updateCameraControls
{
    BOOL available = [self isCameraInteractionAvailable];
    BOOL thumbnailBusy = self.isSavingAsset || self.thumbnailLoader.isLoading || self.isLibraryOpening;
    self.shutterButton.enabled = available;
#if RLV_PERFORMANCE_DIAGNOSTICS
    if (self.shutterButton.enabled) [self.thumbnailTrace mark:@"shutter_ready"];
#endif
    self.thumbnailButton.enabled = [self isLibraryInteractionAvailable];
    self.thumbnailBusyOverlay.hidden = !thumbnailBusy;
    [self.thumbnailButton bringSubviewToFront:self.thumbnailBusyOverlay];
    if (thumbnailBusy) [self.thumbnailActivityIndicator startAnimating];
    else [self.thumbnailActivityIndicator stopAnimating];
    self.thumbnailButton.accessibilityValue = self.isSavingAsset
        ? NSLocalizedString(@"camera.saving", nil)
        : ((self.thumbnailLoader.isLoading || self.isLibraryOpening) ? NSLocalizedString(@"camera.thumbnail.loading", nil) : nil);
    self.livePhotoButton.enabled = available;
    self.cameraSwitchButton.enabled = available;
    self.flashButton.enabled = available;
    self.aspectRatioButton.enabled = available;
    BOOL filterAvailable = available && self.captureController.supportsFilters &&
        RLVFiltersEnabledForCurrentDevice();
    self.filterButton.enabled = filterAvailable;
    self.filterChooserView.interactionEnabled = filterAvailable && self.filterChooserVisible;
    if (self.filterChooserVisible && !filterAvailable) {
        [self setFilterChooserVisible:NO animated:YES];
    }
    self.previewInteraction.enabled = available;
    self.previewView.accessibilityTraits = UIAccessibilityTraitButton |
        (available ? 0 : UIAccessibilityTraitNotEnabled);
}

- (void)configureThumbnailBusyIndicator
{
    self.thumbnailBusyOverlay = [[UIView alloc] initWithFrame:CGRectZero];
    self.thumbnailBusyOverlay.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.45];
    self.thumbnailBusyOverlay.userInteractionEnabled = NO;
    self.thumbnailBusyOverlay.isAccessibilityElement = NO;
    [self.thumbnailButton addSubview:self.thumbnailBusyOverlay];
    RLVPinViewToEdges(self.thumbnailBusyOverlay, self.thumbnailButton);

    self.thumbnailActivityIndicator = [[UIActivityIndicatorView alloc]
        initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhite];
    self.thumbnailActivityIndicator.hidesWhenStopped = YES;
    self.thumbnailActivityIndicator.isAccessibilityElement = NO;
    [self.thumbnailBusyOverlay addSubview:self.thumbnailActivityIndicator];
    RLVPrepareViewsForAutoLayout(@[self.thumbnailActivityIndicator]);
    RLVAlignViews(self.thumbnailBusyOverlay, self.thumbnailActivityIndicator, NSLayoutAttributeCenterX,
        self.thumbnailBusyOverlay, NSLayoutAttributeCenterX);
    RLVAlignViews(self.thumbnailBusyOverlay, self.thumbnailActivityIndicator, NSLayoutAttributeCenterY,
        self.thumbnailBusyOverlay, NSLayoutAttributeCenterY);
}

- (void)configurePreviewIndicators
{
    self.focusReticleView = [[RLVFocusReticleView alloc]
        initWithFrame:self.captureController.previewVisibleFrame];
    [self.previewView insertSubview:self.focusReticleView belowSubview:self.shutterOverlay];

    self.liveCaptureIndicator = [[RLVLiveCaptureIndicatorView alloc] initWithFrame:CGRectZero];
    [self.previewView addSubview:self.liveCaptureIndicator];
    [self addRotatingControl:self.liveCaptureIndicator];
    [self updateLiveCaptureIndicatorLayout];

    self.zoomIndicatorView = [[RLVZoomIndicatorView alloc]
        initWithFrame:CGRectMake(0.0, 0.0, 40.0, 40.0)];
    [self.previewView addSubview:self.zoomIndicatorView];
    [self addRotatingControl:self.zoomIndicatorView];
    [self updateZoomIndicatorLayout];

    __weak RLVBaseCameraViewController *controller = self;
    self.previewInteraction = [[RLVPreviewInteractionController alloc]
        initWithCaptureController:self.captureController
                      previewView:self.previewView
                 focusReticleView:self.focusReticleView
                zoomIndicatorView:self.zoomIndicatorView
           isInteractionAvailable:^BOOL{
        return [controller isCameraInteractionAvailable];
    }];
    self.previewInteraction.enabled = [self isCameraInteractionAvailable];
}

- (void)addRotatingControl:(UIView *)control
{
    NSMutableArray *rotating = [NSMutableArray arrayWithArray:self.rotatingControls ?: [NSArray array]];
    [rotating addObject:control];
    self.rotatingControls = rotating;
}

- (void)updateZoomIndicatorLayout
{
    if (!self.zoomIndicatorView) return;
    CGRect previewFrame = self.captureController.previewVisibleFrame;
    if (CGRectIsEmpty(previewFrame)) previewFrame = self.previewView.bounds;
    CGFloat edgeInset = 18.0 + CGRectGetHeight(self.zoomIndicatorView.bounds) * 0.5;
    self.zoomIndicatorView.center = CGPointMake(
        CGRectGetMidX(previewFrame), CGRectGetMaxY(previewFrame) - edgeInset);
}

- (void)updateLiveCaptureIndicatorLayout
{
    if (!self.liveCaptureIndicator) return;
    CGRect previewFrame = self.captureController.previewVisibleFrame;
    if (CGRectIsEmpty(previewFrame)) previewFrame = self.previewView.bounds;
    CGPoint topDirection = CGPointApplyAffineTransform(
        CGPointMake(0.0, -1.0), self.orientationCoordinator.controlTransform);
    [self.liveCaptureIndicator layoutInPreviewFrame:previewFrame topDirection:topDirection];
}

- (void)shutterPressed:(id)sender
{
    (void)sender;
    if (![self isCameraInteractionAvailable]) return;
    [self.captureController capturePhotoWithOrientation:self.orientationCoordinator.captureOrientation
                                      videoOrientation:self.orientationCoordinator.videoOrientation
                                            aspectRatio:self.activeAspectRatio];
}

- (void)aspectRatioPressed:(id)sender
{
    (void)sender;
    if (![self isCameraInteractionAvailable]) return;
    NSArray *aspectRatios = @[@"4:3", @"1:1", @"16:9"];
    NSUInteger currentIndex = [aspectRatios indexOfObject:self.activeAspectRatio];
    NSUInteger nextIndex = currentIndex == NSNotFound ? 0 : (currentIndex + 1) % [aspectRatios count];
    self.activeAspectRatio = [aspectRatios objectAtIndex:nextIndex];
    [[NSUserDefaults standardUserDefaults] setObject:self.activeAspectRatio forKey:RLVAspectRatioDefaultsKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
    [self.previewInteraction cancelFocusFeedback];
    [self updateAspectRatioButton];
    [self updatePreviewFrame];
}

- (void)updateAspectRatioButton
{
    [self.aspectRatioButton setTitle:self.activeAspectRatio forState:UIControlStateNormal];
    self.aspectRatioButton.accessibilityLabel = [NSString stringWithFormat:
        NSLocalizedString(@"camera.aspect.value", nil), self.activeAspectRatio];
}

- (void)filterPressed:(id)sender
{
    (void)sender;
    if (![self isCameraInteractionAvailable] || !self.captureController.supportsFilters ||
        !RLVFiltersEnabledForCurrentDevice()) return;
    [self setFilterChooserVisible:!self.filterChooserVisible animated:YES];
}

- (void)applyFilterSelection:(RLVCameraFilter)filter
{
    if (![self isCameraInteractionAvailable] || !self.captureController.supportsFilters ||
        !RLVFiltersEnabledForCurrentDevice()) return;
    if (!RLVCameraFilterIsValid(filter)) filter = RLVCameraFilterOriginal;
    if (filter == self.activeFilter) {
        [self.filterChooserView setSelectedFilter:self.activeFilter];
        return;
    }
    self.activeFilter = filter;
    [[NSUserDefaults standardUserDefaults] setObject:RLVCameraFilterIdentifier(filter)
                                              forKey:RLVCameraFilterDefaultsKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
    [self.captureController setFilter:filter];
    [self.previewInteraction cancelFocusFeedback];
    [self updateFilterButton];
    if (filter == RLVCameraFilterOriginal) {
        [self resetFilteredPreviewPresentation];
    }
}

- (void)updateFilterChooserLayout
{
    if (!self.filterChooserView) return;
    CGRect bounds = self.view.bounds;
    CGFloat height = RLVFilterChooserHeight;
    self.filterChooserView.frame = CGRectMake(0.0, CGRectGetMaxY(bounds) - height,
                                              CGRectGetWidth(bounds), height);
}

- (void)setFilterChooserVisible:(BOOL)visible animated:(BOOL)animated
{
    if (!self.filterChooserView || self.filterChooserVisible == visible) return;
    self.filterChooserVisible = visible;
    if (visible) {
        [self updateFilterChooserLayout];
        [self.view bringSubviewToFront:self.filterChooserView];
        self.filterChooserView.selectedFilter = self.activeFilter;
        self.filterChooserView.hidden = NO;
        self.filterChooserView.alpha = 0.0;
        self.filterChooserView.transform = CGAffineTransformMakeTranslation(0.0, RLVFilterChooserHeight * 0.35);
        if (animated) {
            [UIView animateWithDuration:0.18 animations:^{
                self.filterChooserView.alpha = 1.0;
                self.filterChooserView.transform = CGAffineTransformIdentity;
            }];
        } else {
            self.filterChooserView.alpha = 1.0;
            self.filterChooserView.transform = CGAffineTransformIdentity;
        }
    } else {
        if (animated) {
            [UIView animateWithDuration:0.16 animations:^{
                self.filterChooserView.alpha = 0.0;
                self.filterChooserView.transform = CGAffineTransformMakeTranslation(0.0, RLVFilterChooserHeight * 0.35);
            } completion:^(BOOL finished) {
                if (!self.filterChooserVisible) {
                    self.filterChooserView.hidden = YES;
                    self.filterChooserView.alpha = 1.0;
                    self.filterChooserView.transform = CGAffineTransformIdentity;
                }
            }];
        } else {
            self.filterChooserView.hidden = YES;
            self.filterChooserView.alpha = 1.0;
            self.filterChooserView.transform = CGAffineTransformIdentity;
        }
    }
    [self updateFilterButton];
    self.filterChooserView.interactionEnabled = self.filterChooserVisible &&
        [self isCameraInteractionAvailable] && self.captureController.supportsFilters &&
        RLVFiltersEnabledForCurrentDevice();
}

- (void)filterChooserView:(RLVFilterChooserView *)chooserView didSelectFilter:(RLVCameraFilter)filter
{
    (void)chooserView;
    [self applyFilterSelection:filter];
}

- (void)filterChooserViewDidRequestClose:(RLVFilterChooserView *)chooserView
{
    (void)chooserView;
    [self setFilterChooserVisible:NO animated:YES];
}

- (void)refreshFilterAvailability
{
    if (RLVFiltersEnabledForCurrentDevice()) {
        [self updateFilterButton];
        return;
    }
    if (self.filterChooserVisible) {
        [self setFilterChooserVisible:NO animated:NO];
    }
    if (self.activeFilter != RLVCameraFilterOriginal) {
        [self resetFilterToOriginal];
    } else if (self.displayingFilteredPreview) {
        [self resetFilteredPreviewPresentation];
    }
    [self updateFilterButton];
}

- (void)resetFilterToOriginal
{
    self.activeFilter = RLVCameraFilterOriginal;
    self.captureController.filter = RLVCameraFilterOriginal;
    [[NSUserDefaults standardUserDefaults] setObject:RLVCameraFilterIdentifier(RLVCameraFilterOriginal)
                                              forKey:RLVCameraFilterDefaultsKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
    [self resetFilteredPreviewPresentation];
}

- (void)updateFilterButton
{
    BOOL supported = self.captureController.supportsFilters && RLVFiltersEnabledForCurrentDevice();
    self.filterButton.hidden = !supported;
    [self.cameraLayout setFilterControlVisible:supported];
    RLVCameraFilter filter = self.activeFilter;
    BOOL highlighted = supported && (filter != RLVCameraFilterOriginal || self.filterChooserVisible);
    // Keep the idle glyph at full opacity pure white like the raster camera
    // chrome; the Live toggle's dimmed off state made the filter glyph look
    // washed out.
    self.filterButton.alpha = 1.0;
    RLVFilterConfigureGlyphButton(self.filterButton, highlighted);
    self.filterChooserView.selectedFilter = filter;
    self.filterButton.accessibilityLabel = [NSString stringWithFormat:
        NSLocalizedString(@"camera.filter.value", nil), RLVCameraFilterLocalizedName(filter)];
}

- (void)thumbnailPressed:(id)sender
{
    (void)sender;
    if (![self isLibraryInteractionAvailable]) return;

    NSUInteger generation = ++self.libraryRequestGeneration;
    self.libraryOpening = YES;
    [self updateCameraControls];
    __weak RLVBaseCameraViewController *controller = self;
    [[RLVAssetStore sharedStore] loadAssetsWithCompletion:^(NSArray *assets, NSError *error) {
        if (!controller || generation != controller.libraryRequestGeneration) return;

        if (error || ![controller isLibraryPresentationAllowed]) {
            [controller cancelLibraryOpening];
            if (error) [controller showError:error];
            return;
        }
        RLVLibraryTabBarController *library = [[RLVLibraryTabBarController alloc]
            initWithAssets:assets selectedIndex:[assets count] ? 0 : NSNotFound];
        library.modalPresentationStyle = UIModalPresentationFullScreen;
        [controller prepareForLibraryPresentation:^{
            if (!controller || generation != controller.libraryRequestGeneration) return;
            if (![controller isLibraryPresentationAllowed]) {
                [controller cancelLibraryOpening];
                return;
            }
            controller.libraryOpening = NO;

            [controller presentViewController:library animated:YES completion:nil];
        }];
    }];
}

- (void)prepareForLibraryPresentation:(void (^)(void))completion
{
    if (completion) completion();
}

- (void)cancelLibraryOpening
{
    if (!self.isLibraryOpening) return;
    self.libraryRequestGeneration += 1;
    self.libraryOpening = NO;
    [self updateCameraControls];
}

- (void)livePhotoTogglePressed:(id)sender
{
    (void)sender;
    if (![self isCameraInteractionAvailable]) return;
    self.captureController.motionCaptureEnabled = !self.captureController.isMotionCaptureEnabled;
    [self updateLivePhotoButton];
}

- (void)updateLivePhotoButton
{
    BOOL active = self.captureController.isMotionCaptureEnabled;
    UIColor *color = active ? [UIColor colorWithRed:1.0 green:0.78 blue:0.0 alpha:1.0]
                            : [UIColor colorWithWhite:0.72 alpha:1.0];
    UIImage *image = RLVTintedInterfaceImage([UIImage imageNamed:@"InterfaceIcons/RLVLiveEffect"], color);
    [self.livePhotoButton setTitle:nil forState:UIControlStateNormal];
    [self.livePhotoButton setBackgroundImage:nil forState:UIControlStateNormal];
    [self.livePhotoButton setImage:image forState:UIControlStateNormal];
    self.livePhotoButton.contentEdgeInsets = UIEdgeInsetsZero;
    self.livePhotoButton.alpha = active ? 1.0 : 0.72;
    self.livePhotoButton.accessibilityLabel = NSLocalizedString(@"camera.live.toggle", nil);
    self.livePhotoButton.accessibilityValue = active ? NSLocalizedString(@"camera.live.on", nil)
                                                     : NSLocalizedString(@"camera.live.off", nil);
}

- (void)cameraSwitchPressed:(id)sender
{
    (void)sender;
    if (![self isCameraInteractionAvailable]) return;
    [self.previewInteraction cancelFocusFeedback];
    CGImageRef snapshotImage = [self.captureController copyLatestPreviewSnapshotImage];
    UIImage *snapshot = snapshotImage ? [UIImage imageWithCGImage:snapshotImage] : nil;
    if (snapshotImage) CGImageRelease(snapshotImage);
    [self.captureController switchCamera];
    if (self.captureController.isSwitchingCamera) [self beginCameraSwitchFlipWithSnapshot:snapshot];
}

- (void)flashPressed:(id)sender
{
    (void)sender;
    if (![self isCameraInteractionAvailable]) return;
    AVCaptureFlashMode next = AVCaptureFlashModeAuto;
    if (self.captureController.flashMode == AVCaptureFlashModeAuto) next = AVCaptureFlashModeOn;
    else if (self.captureController.flashMode == AVCaptureFlashModeOn) next = AVCaptureFlashModeOff;
    [self.captureController setFlashMode:next];
    [self updateFlashButton];
}

- (void)captureController:(RLVCaptureController *)controller didChangeCameraPosition:(AVCaptureDevicePosition)position
{
    (void)controller;
    self.flashButton.hidden = position != AVCaptureDevicePositionBack || !self.capabilities.supportsFlash;
    [self updateFlashButton];
    [self updateFilteredPreviewLayout];
    if (self.cameraFlipPhase == RLVCameraFlipPhaseWaitingForCamera) {
        // Classic can use a movie output with no video sample callbacks.
        NSUInteger generation = self.cameraFlipGeneration;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 4), dispatch_get_main_queue(), ^{
            if (generation == self.cameraFlipGeneration) [self beginCameraFlipReveal];
        });
    }
    [self updateCameraControls];
}

- (void)captureController:(RLVCaptureController *)controller didReceiveFirstFrameForCameraPosition:(AVCaptureDevicePosition)position
{
    if (controller.cameraPosition == position) [self beginCameraFlipReveal];
}

- (void)captureController:(RLVCaptureController *)controller didRenderFilteredPreviewImage:(RLVPreviewImage)image
{
    if (self.activeFilter == RLVCameraFilterOriginal || !image) return;
    AVCaptureVideoPreviewLayer *previewLayer = controller.previewLayer;
    if (!previewLayer || previewLayer.superlayer != self.previewClipView.layer) return;
    BOOL layoutStale = self.filterPreviewLayoutPosition != self.captureController.cameraPosition;
#if RLV_CLASSIC
    if (!self.classicFilterView) {
        self.classicFilterView = [[RLVClassicFilterView alloc] init];
        if (!self.classicFilterView) return;
        [self.filterPreviewView addSubview:self.classicFilterView];
        self.filterPreviewLayer = self.classicFilterView.layer;
    }
    if (!CGSizeEqualToSize(self.filterFrameSize, image.extent.size)) {
        self.filterFrameSize = image.extent.size;
        layoutStale = YES;
    }
#endif
    // First filtered frame and post-switch first frame must appear in place:
    // implicit CALayer content/transform animations caused a visible zoom and
    // a vertical flip between the back and front mirror transforms.
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
#if !RLV_CLASSIC
    self.filterPreviewLayer.contents = (__bridge id)image;
#endif
    if (!self.displayingFilteredPreview || layoutStale) {
        [self updateFilteredPreviewLayout];
    }
#if RLV_CLASSIC
    if (![self.classicFilterView displayImage:image]) {
        [CATransaction commit];
        [self resetFilteredPreviewPresentation];
        return;
    }
#endif
    if (!self.displayingFilteredPreview) {
        self.filterPreviewView.hidden = NO;
        previewLayer.hidden = YES;
        self.displayingFilteredPreview = YES;
    }
    [CATransaction commit];
}

- (void)captureController:(RLVCaptureController *)controller didChangeMotionCaptureEnabled:(BOOL)enabled
{
    (void)controller;
    (void)enabled;
    [self updateLivePhotoButton];
}

- (void)updateFlashButton
{
    AVCaptureFlashMode mode = self.captureController.flashMode;
    NSString *imageName = @"InterfaceIcons/RLVFlashAuto";
    NSString *label = NSLocalizedString(@"camera.flash.auto", nil);
    if (mode == AVCaptureFlashModeOn) {
        imageName = @"InterfaceIcons/RLVFlashOn";
        label = NSLocalizedString(@"camera.flash.on", nil);
    } else if (mode == AVCaptureFlashModeOff) {
        imageName = @"InterfaceIcons/RLVFlashOff";
        label = NSLocalizedString(@"camera.flash.off", nil);
    }
    [self.flashButton setTitle:nil forState:UIControlStateNormal];
    [self.flashButton setImage:[UIImage imageNamed:imageName] forState:UIControlStateNormal];
    self.flashButton.accessibilityLabel = label;
}

- (void)beginCameraSwitchFlipWithSnapshot:(UIImage *)snapshot
{
    self.cameraFlipGeneration++;
    self.cameraFlipPhase = RLVCameraFlipPhaseWaitingForCamera;
    self.cameraFlipControls = self.orientationCoordinator.controlTransform;
    // The flip snapshot already carries the active filter look; let the native
    // preview take over during the switch and swap back on the next filtered frame.
    [self resetFilteredPreviewPresentation];
    // Keep the original software zoom even when the incoming input resets to 1x.
    self.previewSnapshotView.frame = self.captureController.previewLayer.frame;
    self.previewSnapshotView.image = snapshot;
    self.previewSnapshotView.hidden = snapshot == nil;
    self.previewFlipShadeView.alpha = snapshot ? RLVCameraFlipWaitShade : 0.0;
    [self updateCameraControls];
}

- (void)beginCameraFlipReveal
{
    if (self.cameraFlipPhase != RLVCameraFlipPhaseWaitingForCamera) return;
    self.cameraFlipPhase = RLVCameraFlipPhaseAnimating;
    [self animateCameraFlipEntering:self.previewSnapshotView.image == nil];
}

- (void)animateCameraFlipEntering:(BOOL)entering
{
    CGFloat start = entering ? -M_PI_2 : 0.0;
    CGFloat end = entering ? 0.0 : M_PI_2;
    CALayer *layer = self.previewClipView.layer;
    CABasicAnimation *flip = [CABasicAnimation animationWithKeyPath:@"transform"];
    flip.fromValue = [NSValue valueWithCATransform3D:RLVCameraFlipTransform(start, self.cameraFlipControls)];
    flip.toValue = [NSValue valueWithCATransform3D:RLVCameraFlipTransform(end, self.cameraFlipControls)];
    flip.duration = RLVCameraFlipHalfDuration;
    flip.timingFunction = [CAMediaTimingFunction functionWithName:
        entering ? kCAMediaTimingFunctionEaseOut : kCAMediaTimingFunctionEaseIn];

    NSUInteger generation = self.cameraFlipGeneration;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [CATransaction setCompletionBlock:^{
        if (generation != self.cameraFlipGeneration) return;
        if (entering) [self resetCameraSwitchFlip];
        else [self animateCameraFlipEntering:YES];
    }];
    self.previewSnapshotView.hidden = entering;
    layer.transform = [flip.toValue CATransform3DValue];
    [layer addAnimation:flip forKey:RLVCameraFlipAnimationKey];
    [CATransaction commit];

    [UIView animateWithDuration:RLVCameraFlipHalfDuration animations:^{
        self.previewFlipShadeView.alpha = entering ? 0.0 : RLVCameraFlipMaximumShade;
    }];
}

- (void)resetCameraSwitchFlip
{
    if (self.cameraFlipPhase == RLVCameraFlipPhaseIdle) return;
    self.cameraFlipGeneration++;
    self.cameraFlipPhase = RLVCameraFlipPhaseIdle;
    [self.previewClipView.layer removeAnimationForKey:RLVCameraFlipAnimationKey];
    self.previewClipView.layer.transform = CATransform3DIdentity;
    [self.previewFlipShadeView.layer removeAllAnimations];
    self.previewFlipShadeView.alpha = 0.0;
    self.previewSnapshotView.hidden = YES;
    self.previewSnapshotView.image = nil;
    [self updateCameraControls];
}

- (BOOL)focusPreviewViewDidRequestCenterFocus:(RLVFocusPreviewView *)previewView
{
    return [self.previewInteraction focusPreviewViewDidRequestCenterFocus:previewView];
}

- (void)captureController:(RLVCaptureController *)controller didChangeState:(RLVCaptureState)state
{
    if (state != RLVCaptureStateRunning && state != RLVCaptureStateCapturing) {
        [self resetCameraSwitchFlip];
    } else if (!controller.isSwitchingCamera && self.cameraFlipPhase == RLVCameraFlipPhaseWaitingForCamera) {
        // A declined switch reports the running state without a position change.
        [self resetCameraSwitchFlip];
    }
    if (self.isViewVisible && (state == RLVCaptureStateRunning || state == RLVCaptureStateCapturing)) {
        [self attachPreviewLayerIfNeeded];
    }
    self.shutterButton.capturing = state == RLVCaptureStateCapturing;
    if (state != RLVCaptureStateRunning && state != RLVCaptureStateCapturing) {
        [self resetFilteredPreviewPresentation];
    }
    [self updateCameraControls];
    if (state != RLVCaptureStateRunning) [self.previewInteraction cancelFocusFeedback];
    if (state == RLVCaptureStateCapturing) {
        if (controller.isMotionCaptureEnabled && controller.isRecordingMotion) {
            [self.liveCaptureIndicator flash];
        }
        self.shutterOverlay.alpha = 0.72;
        [UIView animateWithDuration:0.16 animations:^{ self.shutterOverlay.alpha = 0.0; }];
    } else {
        [self.liveCaptureIndicator hideAnimated];
    }
}

- (void)captureController:(RLVCaptureController *)controller didChangePreviewFrameReady:(BOOL)ready
{
    (void)controller;
    (void)ready;
    [self updateCameraControls];
}

- (void)captureController:(RLVCaptureController *)controller
       didChangeZoomFactor:(CGFloat)zoomFactor
         maximumZoomFactor:(CGFloat)maximumZoomFactor
          requestGeneration:(NSUInteger)requestGeneration
{
    (void)controller;
    (void)maximumZoomFactor;
    (void)requestGeneration;
    [self updatePreviewLayerZoom];
    [self.previewInteraction didChangeZoomFactor:zoomFactor];
    [self updateCameraControls];
}

- (void)captureController:(RLVCaptureController *)controller didCapturePhotoData:(NSData *)photoData motionURL:(NSURL *)motionURL event:(RLVCaptureEvent *)event
{
    (void)controller;
    self.savingAsset = YES;
    [self.previewInteraction cancelFocusFeedback];
    [self updateCameraControls];
    __weak RLVBaseCameraViewController *cameraController = self;
    [[RLVAssetStore sharedStore] createAssetWithPhotoData:photoData motionURL:motionURL event:event capabilities:self.capabilities
                                              completion:^(RLVAsset *asset, NSError *error) {
        if (motionURL) [[NSFileManager defaultManager] removeItemAtURL:motionURL error:NULL];
#if RLV_PERFORMANCE_DIAGNOSTICS
        RLVPerformanceTrace *trace = event.performanceTrace;
        [trace mark:@"save_callback"];
        if (!cameraController || !asset) {
            [trace finish:asset ? @"camera_gone" : @"save_failed" error:error];
        }
#endif
        if (!cameraController) return;
        cameraController.savingAsset = NO;
        if (asset) {
            [cameraController updateThumbnail];
#if RLV_PERFORMANCE_DIAGNOSTICS
            cameraController.thumbnailTrace = trace;
            cameraController.thumbnailLoader.performanceTrace = trace;
            [trace mark:@"thumbnail_lookup_started"];
#endif
        }
        [cameraController updateCameraControls];
        if (error) [cameraController showError:error];
    }];
}

- (void)captureController:(RLVCaptureController *)controller didFailWithError:(NSError *)error
{
    (void)controller;
    [self resetCameraSwitchFlip];
    [self updateCameraControls];
    [self showError:error];
}

- (void)orientationCoordinator:(RLVCameraOrientationCoordinator *)coordinator didUpdateControlTransform:(CGAffineTransform)transform
{
    [self.previewInteraction cancelFocusFeedback];
    [self setFilterChooserVisible:NO animated:NO];
    self.filterChooserView.controlTransform = transform;
    [self.captureController updateVideoOrientation:coordinator.videoOrientation];
    // Landscape right mirrors the portrait corner order so the aspect control stays
    // against the top edge of the screen, matching the accepted landscape left layout.
    [self.cameraLayout setCornerControlsMirrored:(transform.b < -0.5)];
    self.shutterButton.iconRotation = atan2(transform.b, transform.a);
    [UIView animateWithDuration:0.22 animations:^{
        for (UIView *control in self.rotatingControls) control.transform = transform;
        [self.view layoutIfNeeded];
        [self updateLiveCaptureIndicatorLayout];
        [self updateZoomIndicatorLayout];
    }];
}

- (void)updateThumbnail
{
#if RLV_PERFORMANCE_DIAGNOSTICS
    [self.thumbnailTrace finish:@"thumbnail_superseded" error:nil];
    self.thumbnailTrace = nil;
    self.thumbnailLoader.performanceTrace = nil;
#endif
    [self.thumbnailLoader reloadThumbnail];
    [self updateCameraControls];
}

- (void)thumbnailLoader:(RLVThumbnailLoader *)loader
    didFinishWithResult:(RLVThumbnailResult)result
                  image:(CGImageRef)image
{
    (void)loader;
    if (result == RLVThumbnailResultImage && image) {
        [self.thumbnailButton setImage:[UIImage imageWithCGImage:image] forState:UIControlStateNormal];
        self.thumbnailButton.imageView.contentMode = UIViewContentModeScaleAspectFill;
        self.thumbnailButton.clipsToBounds = YES;
    } else if (result == RLVThumbnailResultNoAsset) {
        [self.thumbnailButton setImage:nil forState:UIControlStateNormal];
    }
    [self updateCameraControls];
#if RLV_PERFORMANCE_DIAGNOSTICS
    if (self.thumbnailTrace) {
        BOOL thumbnailReady = result == RLVThumbnailResultImage && image && self.thumbnailButton.enabled;
        if (thumbnailReady) [self.thumbnailTrace mark:@"thumbnail_ready"];
        [self.thumbnailTrace finish:thumbnailReady ? @"ok" : @"thumbnail_unavailable" error:nil];
        self.thumbnailTrace = nil;
        self.thumbnailLoader.performanceTrace = nil;
    }
#endif
}

- (void)showError:(NSError *)error
{
    if (!error) return;
    if (!self.isViewVisible ||
        [[UIApplication sharedApplication] applicationState] != UIApplicationStateActive) {
        NSLog(@"RetroLive: suppressing camera alert while inactive (%@/%ld): %@", [error domain],
              (long)[error code], [error localizedDescription]);
        return;
    }
    if (self.errorAlertView) {
        NSLog(@"RetroLive: suppressing duplicate camera alert (%@/%ld): %@", [error domain],
              (long)[error code], [error localizedDescription]);
        return;
    }
    UIAlertView *alert = [[UIAlertView alloc] initWithTitle:NSLocalizedString(@"camera.error.title", nil)
        message:[error localizedDescription] delegate:self cancelButtonTitle:NSLocalizedString(@"common.ok", nil)
        otherButtonTitles:nil];
    self.errorAlertView = alert;
    [alert show];
}

- (void)alertView:(UIAlertView *)alertView didDismissWithButtonIndex:(NSInteger)buttonIndex
{
    (void)buttonIndex;
    if (alertView == self.errorAlertView) self.errorAlertView = nil;
}

@synthesize previewView = _previewView;
@synthesize topChromeView = _topChromeView;
@synthesize bottomChromeView = _bottomChromeView;
@synthesize shutterButton = _shutterButton;
@synthesize thumbnailButton = _thumbnailButton;
@synthesize flashButton = _flashButton;
@synthesize livePhotoButton = _livePhotoButton;
@synthesize cameraSwitchButton = _cameraSwitchButton;
@synthesize aspectRatioButton = _aspectRatioButton;
@synthesize filterButton = _filterButton;
@synthesize activeFilter = _activeFilter;
@synthesize filterChooserView = _filterChooserView;
@synthesize filterChooserVisible = _filterChooserVisible;
@synthesize rotatingControls = _rotatingControls;
@synthesize capabilities = _capabilities;
@synthesize captureController = _captureController;
@synthesize orientationCoordinator = _orientationCoordinator;
@synthesize previewClipView = _previewClipView;
@synthesize shutterOverlay = _shutterOverlay;
@synthesize liveCaptureIndicator = _liveCaptureIndicator;
@synthesize focusReticleView = _focusReticleView;
@synthesize zoomIndicatorView = _zoomIndicatorView;
@synthesize previewInteraction = _previewInteraction;
@synthesize viewVisible = _viewVisible;
@synthesize thumbnailLoader = _thumbnailLoader;
#if RLV_PERFORMANCE_DIAGNOSTICS
@synthesize thumbnailTrace = _thumbnailTrace;
#endif
@synthesize activeAspectRatio = _activeAspectRatio;
@synthesize savingAsset = _savingAsset;

@end
