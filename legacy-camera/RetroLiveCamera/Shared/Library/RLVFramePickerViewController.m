#import "RLVFramePickerViewController.h"
#import "RLVAssetStore.h"
#import "RLVFrameSelection.h"
#import "RLVLayout.h"
#import <AVFoundation/AVFoundation.h>
#import <QuartzCore/QuartzCore.h>
#import <math.h>

static const CGFloat RLVFramePickerSideInset = 16.0;
static const CGFloat RLVFramePickerCellWidth = 56.0;
static const CGFloat RLVFramePickerCellHeight = 42.0;
static const CGFloat RLVFramePickerCellSpacing = 4.0;
static const CGFloat RLVFramePickerStripHeight = 60.0;
static const CGFloat RLVFramePickerThumbnailMaximumPixelSize = 120.0;

static UIImage *RLVFrameImageFromGenerator(AVAssetImageGenerator *generator, NSTimeInterval time)
{
    if (!generator) return nil;
    CMTime requested = CMTimeMakeWithSeconds(time, 600);
    CGImageRef imageRef = [generator copyCGImageAtTime:requested actualTime:NULL error:NULL];
    if (!imageRef) return nil;
    UIImage *image = [UIImage imageWithCGImage:imageRef scale:1.0 orientation:UIImageOrientationUp];
    CGImageRelease(imageRef);
    return image;
}

static AVAssetImageGenerator *RLVNewFrameGenerator(NSURL *motionURL, int32_t toleranceTimescale,
                                                   CGSize maximumSize)
{
    if (!motionURL) return nil;
    NSDictionary *options = @{ AVURLAssetPreferPreciseDurationAndTimingKey: @YES };
    AVURLAsset *urlAsset = [AVURLAsset URLAssetWithURL:motionURL options:options];
    AVAssetImageGenerator *generator = [[AVAssetImageGenerator alloc] initWithAsset:urlAsset];
    generator.appliesPreferredTrackTransform = YES;
    generator.requestedTimeToleranceBefore = CMTimeMake(1, toleranceTimescale);
    generator.requestedTimeToleranceAfter = CMTimeMake(1, toleranceTimescale);
    if (maximumSize.width > 0.0 && maximumSize.height > 0.0) {
        generator.maximumSize = maximumSize;
    }
    return generator;
}

static NSInteger RLVFrameStripFrameCount(NSTimeInterval motionDuration)
{
    NSTimeInterval maximum = RLVMaximumStillTime(motionDuration);
    if (maximum <= 0.0) return 9;
    NSInteger count = (NSInteger)ceil(maximum * 8.0) + 1;
    return MAX(9, MIN(25, count));
}

static CGFloat RLVFrameLandscapeRatioForAspectRatio(NSString *aspectRatio)
{
    if ([aspectRatio isEqualToString:@"1:1"]) return 1.0;
    if ([aspectRatio isEqualToString:@"16:9"]) return 16.0 / 9.0;
    return 4.0 / 3.0;
}

static UILabel *RLVCreateChevronLabel(NSString *glyph, BOOL flatInterface)
{
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectZero];
    label.backgroundColor = [UIColor clearColor];
    label.textColor = [UIColor colorWithWhite:flatInterface ? 0.92 : 0.96 alpha:1.0];
    label.font = flatInterface ? [UIFont systemFontOfSize:25.0] : [UIFont boldSystemFontOfSize:24.0];
    label.textAlignment = NSTextAlignmentCenter;
    label.text = glyph;
    label.userInteractionEnabled = NO;
    if (!flatInterface) {
        label.layer.shadowColor = [UIColor blackColor].CGColor;
        label.layer.shadowOpacity = 0.85;
        label.layer.shadowRadius = 1.2;
        label.layer.shadowOffset = CGSizeMake(0.0, 1.0);
    }
    return label;
}

/// Filmstrip tray: glossy dark tray on iOS 6, flat minimal tray on iOS 7+.
@interface RLVFrameFilmstripView : UIView
@property (nonatomic, assign) BOOL flatInterfaceStyle;
@end

@implementation RLVFrameFilmstripView

- (id)initWithFrame:(CGRect)frame flatInterfaceStyle:(BOOL)flatInterfaceStyle
{
    self = [super initWithFrame:frame];
    if (self) {
        _flatInterfaceStyle = flatInterfaceStyle;
        self.backgroundColor = [UIColor clearColor];
        self.opaque = NO;
        self.contentMode = UIViewContentModeRedraw;
    }
    return self;
}

- (void)drawRect:(CGRect)rect
{
    (void)rect;
    CGContextRef context = UIGraphicsGetCurrentContext();
    if (!context) return;
    CGRect bounds = self.bounds;
    if (self.flatInterfaceStyle) {
        const CGFloat cornerRadius = 6.0;
        CGRect outline = CGRectInset(bounds, 0.5, 0.5);
        UIBezierPath *flatPath = [UIBezierPath bezierPathWithRoundedRect:outline cornerRadius:cornerRadius];
        [[UIColor colorWithWhite:0.12 alpha:1.0] setFill];
        [flatPath fill];
        [[UIColor colorWithWhite:1.0 alpha:0.14] setStroke];
        flatPath.lineWidth = 1.0;
        [flatPath stroke];
        return;
    }

    const CGFloat cornerRadius = 5.0;
    CGRect outline = CGRectInset(bounds, 0.5, 0.5);
    UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:outline cornerRadius:cornerRadius];

    CGContextSaveGState(context);
    [path addClip];
    NSArray *colors = @[
        (id)[UIColor colorWithWhite:0.30 alpha:1.0].CGColor,
        (id)[UIColor colorWithWhite:0.13 alpha:1.0].CGColor,
        (id)[UIColor colorWithWhite:0.05 alpha:1.0].CGColor
    ];
    CGFloat locations[] = { 0.0, 0.48, 1.0 };
    CGGradientRef gradient = CGGradientCreateWithColors(NULL, (__bridge CFArrayRef)colors, locations);
    if (gradient) {
        CGContextDrawLinearGradient(context, gradient,
            CGPointMake(0.0, CGRectGetMinY(bounds)),
            CGPointMake(0.0, CGRectGetMaxY(bounds)), 0);
        CGGradientRelease(gradient);
    }
    CGFloat glossHeight = CGRectGetHeight(bounds) * 0.44;
    CGContextSetFillColorWithColor(context, [UIColor colorWithWhite:1.0 alpha:0.10].CGColor);
    CGContextFillRect(context, CGRectMake(CGRectGetMinX(bounds), CGRectGetMinY(bounds),
        CGRectGetWidth(bounds), glossHeight));
    CGContextSetFillColorWithColor(context, [UIColor colorWithWhite:1.0 alpha:0.30].CGColor);
    CGContextFillRect(context, CGRectMake(cornerRadius, CGRectGetMinY(bounds) + 0.5,
        MAX(0.0, CGRectGetWidth(bounds) - cornerRadius * 2.0), 0.5));
    CGContextSetFillColorWithColor(context, [UIColor colorWithWhite:0.0 alpha:0.55].CGColor);
    CGContextFillRect(context, CGRectMake(cornerRadius, CGRectGetMaxY(bounds) - 1.0,
        MAX(0.0, CGRectGetWidth(bounds) - cornerRadius * 2.0), 0.5));
    CGContextRestoreGState(context);

    [[UIColor colorWithWhite:0.0 alpha:0.92] setStroke];
    path.lineWidth = 1.0;
    [path stroke];
    UIBezierPath *innerBevel = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(outline, 1.0, 1.0)
        cornerRadius:cornerRadius - 1.0];
    [[UIColor colorWithWhite:1.0 alpha:0.16] setStroke];
    innerBevel.lineWidth = 1.0;
    [innerBevel stroke];
}

@end

/// Selection window: beveled white/silver frame on iOS 6, flat white border on iOS 7+.
@interface RLVFrameSelectionFrameView : UIView
@property (nonatomic, assign) BOOL flatInterfaceStyle;
@end

@implementation RLVFrameSelectionFrameView

- (id)initWithFrame:(CGRect)frame flatInterfaceStyle:(BOOL)flatInterfaceStyle
{
    self = [super initWithFrame:frame];
    if (self) {
        _flatInterfaceStyle = flatInterfaceStyle;
        self.backgroundColor = [UIColor clearColor];
        self.opaque = NO;
        self.userInteractionEnabled = NO;
        self.contentMode = UIViewContentModeRedraw;
        if (!flatInterfaceStyle) {
            self.layer.shadowColor = [UIColor blackColor].CGColor;
            self.layer.shadowOpacity = 0.7;
            self.layer.shadowRadius = 3.0;
            self.layer.shadowOffset = CGSizeMake(0.0, 1.0);
        }
    }
    return self;
}

- (void)drawRect:(CGRect)rect
{
    (void)rect;
    CGContextRef context = UIGraphicsGetCurrentContext();
    if (!context) return;
    if (self.flatInterfaceStyle) {
        CGRect frameRect = CGRectInset(self.bounds, 1.5, 1.5);
        UIBezierPath *flatPath = [UIBezierPath bezierPathWithRoundedRect:frameRect cornerRadius:3.0];
        [[UIColor colorWithWhite:1.0 alpha:0.96] setStroke];
        flatPath.lineWidth = 2.5;
        [flatPath stroke];
        return;
    }

    CGRect frameRect = CGRectInset(self.bounds, 2.0, 2.0);
    const CGFloat cornerRadius = 4.0;
    UIBezierPath *framePath = [UIBezierPath bezierPathWithRoundedRect:frameRect cornerRadius:cornerRadius];

    [[UIColor colorWithWhite:1.0 alpha:0.08] setFill];
    [framePath fill];

    [[UIColor colorWithWhite:0.0 alpha:0.85] setStroke];
    framePath.lineWidth = 4.0;
    [framePath stroke];

    CGContextSaveGState(context);
    CGContextAddPath(context, framePath.CGPath);
    CGContextSetLineWidth(context, 2.2);
    CGContextReplacePathWithStrokedPath(context);
    CGContextClip(context);
    NSArray *colors = @[
        (id)[UIColor colorWithWhite:1.0 alpha:0.98].CGColor,
        (id)[UIColor colorWithWhite:0.82 alpha:0.98].CGColor
    ];
    CGGradientRef gradient = CGGradientCreateWithColors(NULL, (__bridge CFArrayRef)colors, NULL);
    if (gradient) {
        CGContextDrawLinearGradient(context, gradient,
            CGPointMake(0.0, CGRectGetMinY(frameRect)),
            CGPointMake(0.0, CGRectGetMaxY(frameRect)), 0);
        CGGradientRelease(gradient);
    }
    CGContextRestoreGState(context);
}

@end

@interface RLVFramePickerViewController () <UIScrollViewDelegate>
@property (nonatomic, strong) RLVAsset *asset;
@property (nonatomic, strong) UIImageView *previewImageView;
@property (nonatomic, strong) UIView *stripContainerView;
@property (nonatomic, strong) UIScrollView *stripScrollView;
@property (nonatomic, strong) UIView *selectionFrameView;
@property (nonatomic, strong) NSMutableArray *thumbnailViews;
@property (nonatomic, strong) UILabel *leftChevronLabel;
@property (nonatomic, strong) UILabel *rightChevronLabel;
@property (nonatomic, strong) UILabel *timeLabel;
@property (nonatomic, strong) UIActivityIndicatorView *activityIndicator;
@property (nonatomic, strong) UIBarButtonItem *saveItem;
@property (nonatomic, strong) NSOperationQueue *frameQueue;
@property (nonatomic, strong) NSOperationQueue *thumbnailQueue;
@property (nonatomic, strong) AVAssetImageGenerator *imageGenerator;
@property (nonatomic, strong) AVAssetImageGenerator *thumbnailGenerator;
@property (nonatomic, assign) NSUInteger frameGeneration;
@property (nonatomic, assign) NSUInteger thumbnailGeneration;
@property (nonatomic, assign) BOOL frameRequestInFlight;
@property (nonatomic, assign) NSTimeInterval pendingFrameTime;
@property (nonatomic, assign) BOOL hasLoadedFrame;
@property (nonatomic, assign) NSInteger frameCount;
@property (nonatomic, assign) NSTimeInterval currentTime;
@property (nonatomic, assign) BOOL suppressScrollUpdates;
@end

@implementation RLVFramePickerViewController

- (id)initWithAsset:(RLVAsset *)asset
{
    self = [super init];
    if (self) {
        _asset = asset;
        _frameCount = RLVFrameStripFrameCount(asset.motionDurationSeconds);
        _currentTime = RLVNormalizedStillTime(asset.stillImageTimeSeconds, asset.motionDurationSeconds);
        _pendingFrameTime = -1.0;
        _frameQueue = [[NSOperationQueue alloc] init];
        _frameQueue.maxConcurrentOperationCount = 1;
        self.title = NSLocalizedString(@"asset.frame.select", nil);
    }
    return self;
}

- (void)loadView
{
    if ([self respondsToSelector:@selector(setEdgesForExtendedLayout:)]) {
        self.edgesForExtendedLayout = UIRectEdgeNone;
    }
    UIView *root = [[UIView alloc] initWithFrame:[[UIScreen mainScreen] bounds]];
    root.backgroundColor = [UIColor blackColor];
    self.view = root;

    self.previewImageView = [[UIImageView alloc] initWithFrame:CGRectZero];
    self.previewImageView.backgroundColor = [UIColor colorWithWhite:0.12 alpha:1.0];
    self.previewImageView.contentMode = UIViewContentModeScaleAspectFill;
    self.previewImageView.clipsToBounds = YES;
    self.previewImageView.accessibilityLabel = NSLocalizedString(@"asset.frame.select", nil);
    [root addSubview:self.previewImageView];

    self.activityIndicator = [[UIActivityIndicatorView alloc]
        initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhiteLarge];
    self.activityIndicator.hidesWhenStopped = YES;
    [root addSubview:self.activityIndicator];

    BOOL flatInterface = RLVUsesFlatInterfaceStyle();
    self.stripContainerView = [[RLVFrameFilmstripView alloc] initWithFrame:CGRectZero
        flatInterfaceStyle:flatInterface];
    [root addSubview:self.stripContainerView];

    self.stripScrollView = [[UIScrollView alloc] initWithFrame:CGRectZero];
    self.stripScrollView.backgroundColor = [UIColor clearColor];
    self.stripScrollView.delegate = self;
    self.stripScrollView.showsHorizontalScrollIndicator = NO;
    self.stripScrollView.showsVerticalScrollIndicator = NO;
    self.stripScrollView.alwaysBounceHorizontal = YES;
    self.stripScrollView.scrollsToTop = NO;
    self.stripScrollView.decelerationRate = UIScrollViewDecelerationRateFast;
    [self.stripContainerView addSubview:self.stripScrollView];

    self.thumbnailViews = [NSMutableArray array];
    for (NSInteger index = 0; index < self.frameCount; index++) {
        UIImageView *thumbnail = [[UIImageView alloc] initWithFrame:CGRectZero];
        thumbnail.backgroundColor = [UIColor colorWithWhite:flatInterface ? 0.20 : 0.16 alpha:1.0];
        thumbnail.contentMode = UIViewContentModeScaleAspectFill;
        thumbnail.clipsToBounds = YES;
        thumbnail.userInteractionEnabled = NO;
        if (!flatInterface) {
            thumbnail.layer.cornerRadius = 3.0;
            thumbnail.layer.borderWidth = 1.0;
            thumbnail.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.30].CGColor;
        }
        [self.stripScrollView addSubview:thumbnail];
        [self.thumbnailViews addObject:thumbnail];
    }

    self.leftChevronLabel = RLVCreateChevronLabel(@"\u2039", flatInterface);
    [self.stripContainerView addSubview:self.leftChevronLabel];
    self.rightChevronLabel = RLVCreateChevronLabel(@"\u203a", flatInterface);
    [self.stripContainerView addSubview:self.rightChevronLabel];

    self.selectionFrameView = [[RLVFrameSelectionFrameView alloc] initWithFrame:CGRectZero
        flatInterfaceStyle:flatInterface];
    [self.stripContainerView addSubview:self.selectionFrameView];

    self.timeLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.timeLabel.backgroundColor = [UIColor clearColor];
    self.timeLabel.textColor = [UIColor colorWithWhite:flatInterface ? 0.82 : 0.92 alpha:1.0];
    self.timeLabel.font = flatInterface ? [UIFont systemFontOfSize:13.0] : [UIFont boldSystemFontOfSize:13.0];
    self.timeLabel.textAlignment = NSTextAlignmentCenter;
    [root addSubview:self.timeLabel];

    self.saveItem = [[UIBarButtonItem alloc] initWithTitle:NSLocalizedString(@"asset.frame.save", nil)
        style:UIBarButtonItemStyleDone target:self action:@selector(saveFrame:)];
    self.saveItem.enabled = NO;
    UIBarButtonItem *cancelItem = [[UIBarButtonItem alloc] initWithTitle:NSLocalizedString(@"common.cancel", nil)
        style:UIBarButtonItemStylePlain target:self action:@selector(cancelFrame:)];
    self.navigationItem.leftBarButtonItem = cancelItem;
    self.navigationItem.rightBarButtonItem = self.saveItem;

    NSTimeInterval maximum = RLVMaximumStillTime(self.asset.motionDurationSeconds);
    BOOL canScrub = maximum > 0.0 && self.frameCount > 1;
    self.stripScrollView.scrollEnabled = canScrub;
    self.stripScrollView.alwaysBounceHorizontal = canScrub;
    self.leftChevronLabel.hidden = !canScrub;
    self.rightChevronLabel.hidden = !canScrub;
    [self updateTimeLabel];
}

- (void)viewDidAppear:(BOOL)animated
{
    [super viewDidAppear:animated];
    if (!self.hasLoadedFrame && !self.frameRequestInFlight && self.pendingFrameTime < 0.0) {
        [self.activityIndicator startAnimating];
        [self requestFrameAtTime:self.currentTime];
    }
    [self beginLoadingThumbnails];
}

- (void)viewWillDisappear:(BOOL)animated
{
    [super viewWillDisappear:animated];
    self.frameGeneration++;
    self.thumbnailGeneration++;
    self.pendingFrameTime = -1.0;
    [self.frameQueue cancelAllOperations];
    [self.thumbnailQueue cancelAllOperations];
}

- (void)viewDidLayoutSubviews
{
    [super viewDidLayoutSubviews];
    CGRect bounds = self.view.bounds;
    CGFloat width = CGRectGetWidth(bounds);
    CGFloat height = CGRectGetHeight(bounds);
    CGFloat contentWidth = MAX(0.0, width - RLVFramePickerSideInset * 2.0);

    // Keep the filmstrip scrubber anchored to the bottom edge, with the time
    // readout directly above it and the preview taking the remaining space.
    CGFloat stripY = height - 10.0 - RLVFramePickerStripHeight;
    self.stripContainerView.frame = CGRectMake(RLVFramePickerSideInset, stripY,
        contentWidth, RLVFramePickerStripHeight);

    CGFloat timeHeight = 22.0;
    CGFloat timeY = stripY - 6.0 - timeHeight;
    self.timeLabel.frame = CGRectMake(RLVFramePickerSideInset, timeY, contentWidth, timeHeight);

    CGFloat stripWidth = CGRectGetWidth(self.stripContainerView.bounds);
    self.stripScrollView.frame = self.stripContainerView.bounds;
    CGFloat inset = MAX(0.0, (stripWidth - RLVFramePickerCellWidth) * 0.5);
    CGFloat step = RLVFramePickerCellWidth + RLVFramePickerCellSpacing;
    CGFloat cellY = floor((RLVFramePickerStripHeight - RLVFramePickerCellHeight) * 0.5);
    CGFloat contentWidthForStrip = stripWidth + MAX(0, self.frameCount - 1) * step;
    self.stripScrollView.contentSize = CGSizeMake(contentWidthForStrip, RLVFramePickerStripHeight);
    for (NSInteger index = 0; index < [self.thumbnailViews count]; index++) {
        UIImageView *thumbnail = [self.thumbnailViews objectAtIndex:(NSUInteger)index];
        thumbnail.frame = CGRectMake(inset + index * step, cellY,
            RLVFramePickerCellWidth, RLVFramePickerCellHeight);
    }

    CGFloat selectionWidth = RLVFramePickerCellWidth + 4.0;
    CGFloat selectionHeight = RLVFramePickerCellHeight + 10.0;
    self.selectionFrameView.frame = CGRectMake(
        floor((stripWidth - selectionWidth) * 0.5),
        floor((RLVFramePickerStripHeight - selectionHeight) * 0.5),
        selectionWidth, selectionHeight);

    CGFloat chevronWidth = 16.0;
    self.leftChevronLabel.frame = CGRectMake(4.0, 0.0, chevronWidth, RLVFramePickerStripHeight);
    self.rightChevronLabel.frame = CGRectMake(MAX(0.0, stripWidth - 4.0 - chevronWidth), 0.0,
        chevronWidth, RLVFramePickerStripHeight);

    NSTimeInterval duration = self.asset.motionDurationSeconds;
    NSTimeInterval maximum = RLVMaximumStillTime(duration);
    CGFloat progress = maximum > 0.0
        ? (CGFloat)(RLVNormalizedStillTime(self.currentTime, duration) / maximum) : 0.0;
    progress = MIN(1.0, MAX(0.0, progress));
    CGFloat maximumOffset = MAX(0.0, contentWidthForStrip - stripWidth);
    self.suppressScrollUpdates = YES;
    self.stripScrollView.contentOffset = CGPointMake(progress * maximumOffset, 0.0);
    self.suppressScrollUpdates = NO;

    CGFloat previewTop = 12.0;
    CGFloat previewBottom = timeY - 12.0;
    CGRect available = CGRectMake(RLVFramePickerSideInset, previewTop, contentWidth,
        MAX(0.0, previewBottom - previewTop));
    if (CGRectGetWidth(available) <= 0.0 || CGRectGetHeight(available) <= 0.0) {
        self.previewImageView.frame = CGRectZero;
    } else {
        BOOL motionLandscape = self.asset.motionWidth > 0 && self.asset.motionHeight > 0
            ? self.asset.motionWidth >= self.asset.motionHeight
            : CGRectGetWidth(available) >= CGRectGetHeight(available);
        CGFloat landscapeRatio = RLVFrameLandscapeRatioForAspectRatio(self.asset.aspectRatio);
        CGFloat targetRatio = motionLandscape ? landscapeRatio : 1.0 / landscapeRatio;
        CGFloat previewWidth = CGRectGetWidth(available);
        CGFloat previewHeight = previewWidth / targetRatio;
        if (previewHeight > CGRectGetHeight(available)) {
            previewHeight = CGRectGetHeight(available);
            previewWidth = previewHeight * targetRatio;
        }
        CGRect previewFrame = CGRectMake(
            CGRectGetMidX(available) - previewWidth * 0.5,
            CGRectGetMidY(available) - previewHeight * 0.5,
            MAX(1.0, floor(previewWidth)),
            MAX(1.0, floor(previewHeight)));
        self.previewImageView.frame = previewFrame;
    }
    self.activityIndicator.center = CGPointMake(CGRectGetMidX(self.previewImageView.frame),
        CGRectGetMidY(self.previewImageView.frame));
}

- (NSUInteger)supportedInterfaceOrientations
{
    return UIInterfaceOrientationMaskAllButUpsideDown;
}

- (BOOL)shouldAutorotate
{
    return YES;
}

- (void)updateTimeLabel
{
    NSTimeInterval duration = self.asset.motionDurationSeconds;
    NSTimeInterval time = RLVNormalizedStillTime(self.currentTime, duration);
    self.timeLabel.text = [NSString stringWithFormat:NSLocalizedString(@"asset.frame.time", nil),
        time, duration];
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView
{
    if (scrollView != self.stripScrollView || self.suppressScrollUpdates) return;
    CGFloat maximumOffset = MAX(0.0, scrollView.contentSize.width - CGRectGetWidth(scrollView.bounds));
    if (maximumOffset <= 0.0) return;
    CGFloat progress = MIN(1.0, MAX(0.0, scrollView.contentOffset.x / maximumOffset));
    NSTimeInterval duration = self.asset.motionDurationSeconds;
    NSTimeInterval maximum = RLVMaximumStillTime(duration);
    NSTimeInterval time = RLVNormalizedStillTime(progress * maximum, duration);
    if (fabs(time - self.currentTime) < 1e-4) return;
    self.currentTime = time;
    [self updateTimeLabel];
    [self requestFrameAtTime:time];
}

- (void)scrollViewWillEndDragging:(UIScrollView *)scrollView
                     withVelocity:(CGPoint)velocity
              targetContentOffset:(inout CGPoint *)targetContentOffset
{
    (void)velocity;
    if (scrollView != self.stripScrollView) return;
    CGFloat step = RLVFramePickerCellWidth + RLVFramePickerCellSpacing;
    if (self.frameCount <= 1 || !targetContentOffset) return;
    NSInteger index = (NSInteger)llround(targetContentOffset->x / step);
    index = MAX(0, MIN(self.frameCount - 1, index));
    targetContentOffset->x = index * step;
}

- (void)beginLoadingThumbnails
{
    if (self.thumbnailQueue) return;
    NSTimeInterval duration = self.asset.motionDurationSeconds;
    NSTimeInterval maximum = RLVMaximumStillTime(duration);
    NSURL *motionURL = self.asset.motionURL;
    if (!motionURL || maximum <= 0.0 || self.frameCount <= 1) return;

    self.thumbnailQueue = [[NSOperationQueue alloc] init];
    self.thumbnailQueue.maxConcurrentOperationCount = 1;
    NSUInteger generation = ++self.thumbnailGeneration;
    __weak RLVFramePickerViewController *weakController = self;
    for (NSInteger index = 0; index < self.frameCount; index++) {
        NSTimeInterval time = maximum * (CGFloat)index / (CGFloat)(self.frameCount - 1);
        [self.thumbnailQueue addOperationWithBlock:^{
            @autoreleasepool {
                RLVFramePickerViewController *controller = weakController;
                if (!controller || generation != controller.thumbnailGeneration) return;
                if (!controller.thumbnailGenerator) {
                    CGSize thumbnailSize = CGSizeMake(RLVFramePickerThumbnailMaximumPixelSize,
                        RLVFramePickerThumbnailMaximumPixelSize);
                    controller.thumbnailGenerator = RLVNewFrameGenerator(motionURL, 15, thumbnailSize);
                }
                UIImage *image = RLVFrameImageFromGenerator(controller.thumbnailGenerator, time);
                if (!image) return;
                dispatch_async(dispatch_get_main_queue(), ^{
                    RLVFramePickerViewController *mainController = weakController;
                    if (!mainController || generation != mainController.thumbnailGeneration) return;
                    if (index < 0 || index >= (NSInteger)[mainController.thumbnailViews count]) return;
                    UIImageView *thumbnail = [mainController.thumbnailViews objectAtIndex:(NSUInteger)index];
                    thumbnail.image = image;
                });
            }
        }];
    }
}

- (void)requestFrameAtTime:(NSTimeInterval)time
{
    self.pendingFrameTime = time;
    if (self.frameRequestInFlight) return;
    [self startNextFrameRequest];
}

- (void)startNextFrameRequest
{
    if (self.pendingFrameTime < 0.0 || self.asset.motionURL == nil) return;
    NSTimeInterval time = self.pendingFrameTime;
    self.pendingFrameTime = -1.0;
    self.frameRequestInFlight = YES;
    NSUInteger generation = ++self.frameGeneration;
    __weak RLVFramePickerViewController *weakController = self;
    [self.frameQueue addOperationWithBlock:^{
        @autoreleasepool {
            RLVFramePickerViewController *controller = weakController;
            if (!controller || generation != controller.frameGeneration) return;
            if (!controller.imageGenerator) {
                controller.imageGenerator = RLVNewFrameGenerator(controller.asset.motionURL, 60, CGSizeZero);
            }
            UIImage *image = RLVFrameImageFromGenerator(controller.imageGenerator, time);
            dispatch_async(dispatch_get_main_queue(), ^{
                RLVFramePickerViewController *mainController = weakController;
                if (!mainController) return;
                mainController.frameRequestInFlight = NO;
                if (generation != mainController.frameGeneration) return;
                if (image) {
                    mainController.hasLoadedFrame = YES;
                    mainController.previewImageView.image = image;
                    [mainController.activityIndicator stopAnimating];
                    mainController.saveItem.enabled =
                        RLVMaximumStillTime(mainController.asset.motionDurationSeconds) > 0.0;
                } else if (!mainController.hasLoadedFrame) {
                    [mainController.activityIndicator stopAnimating];
                }
                if (mainController.pendingFrameTime >= 0.0) [mainController startNextFrameRequest];
            });
        }
    }];
}

- (void)cancelFrame:(id)sender
{
    (void)sender;
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)saveFrame:(id)sender
{
    (void)sender;
    NSTimeInterval normalized = RLVNormalizedStillTime(self.currentTime, self.asset.motionDurationSeconds);
    NSError *error = nil;
    if (![[RLVAssetStore sharedStore] setStillImageTimeSeconds:normalized forAsset:self.asset error:&error]) {
        UIAlertView *alert = [[UIAlertView alloc] initWithTitle:NSLocalizedString(@"asset.frame.failed.title", nil)
            message:[error localizedDescription] delegate:nil
            cancelButtonTitle:NSLocalizedString(@"common.ok", nil) otherButtonTitles:nil];
        [alert show];
        return;
    }
    UIImage *image = self.previewImageView.image;
    if (self.completion) self.completion(YES, normalized, image);
    [self dismissViewControllerAnimated:YES completion:nil];
}

+ (void)requestFrameImageForAsset:(RLVAsset *)asset
                           atTime:(NSTimeInterval)time
                       completion:(void (^)(UIImage *image))completion
{
    if (!completion) return;
    if (!asset || asset.motionURL == nil) {
        dispatch_async(dispatch_get_main_queue(), ^{ completion(nil); });
        return;
    }
    NSURL *motionURL = asset.motionURL;
    NSTimeInterval normalized = RLVNormalizedStillTime(time, asset.motionDurationSeconds);
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        @autoreleasepool {
            AVAssetImageGenerator *generator = RLVNewFrameGenerator(motionURL, 60, CGSizeZero);
            UIImage *image = RLVFrameImageFromGenerator(generator, normalized);
            dispatch_async(dispatch_get_main_queue(), ^{ completion(image); });
        }
    });
}

- (void)dealloc
{
    [self.frameQueue cancelAllOperations];
    [self.thumbnailQueue cancelAllOperations];
}

@synthesize asset = _asset;
@synthesize previewImageView = _previewImageView;
@synthesize stripContainerView = _stripContainerView;
@synthesize stripScrollView = _stripScrollView;
@synthesize selectionFrameView = _selectionFrameView;
@synthesize thumbnailViews = _thumbnailViews;
@synthesize leftChevronLabel = _leftChevronLabel;
@synthesize rightChevronLabel = _rightChevronLabel;
@synthesize timeLabel = _timeLabel;
@synthesize activityIndicator = _activityIndicator;
@synthesize saveItem = _saveItem;
@synthesize frameQueue = _frameQueue;
@synthesize thumbnailQueue = _thumbnailQueue;
@synthesize imageGenerator = _imageGenerator;
@synthesize thumbnailGenerator = _thumbnailGenerator;
@synthesize frameGeneration = _frameGeneration;
@synthesize thumbnailGeneration = _thumbnailGeneration;
@synthesize frameRequestInFlight = _frameRequestInFlight;
@synthesize pendingFrameTime = _pendingFrameTime;
@synthesize hasLoadedFrame = _hasLoadedFrame;
@synthesize frameCount = _frameCount;
@synthesize currentTime = _currentTime;
@synthesize suppressScrollUpdates = _suppressScrollUpdates;
@synthesize completion = _completion;

@end
