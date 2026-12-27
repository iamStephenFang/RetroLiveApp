#import "RLVFramePickerViewController.h"
#import "RLVAssetStore.h"
#import "RLVFrameSelection.h"
#import "RLVLayout.h"
#import <AVFoundation/AVFoundation.h>
#import <math.h>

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

static AVAssetImageGenerator *RLVNewFrameGenerator(NSURL *motionURL)
{
    if (!motionURL) return nil;
    NSDictionary *options = @{ AVURLAssetPreferPreciseDurationAndTimingKey: @YES };
    AVURLAsset *urlAsset = [AVURLAsset URLAssetWithURL:motionURL options:options];
    AVAssetImageGenerator *generator = [[AVAssetImageGenerator alloc] initWithAsset:urlAsset];
    generator.appliesPreferredTrackTransform = YES;
    generator.requestedTimeToleranceBefore = CMTimeMake(1, 60);
    generator.requestedTimeToleranceAfter = CMTimeMake(1, 60);
    return generator;
}

static AVAssetImageGenerator *RLVNewThumbnailGenerator(NSURL *motionURL)
{
    if (!motionURL) return nil;
    NSDictionary *options = @{ AVURLAssetPreferPreciseDurationAndTimingKey: @YES };
    AVURLAsset *urlAsset = [AVURLAsset URLAssetWithURL:motionURL options:options];
    AVAssetImageGenerator *generator = [[AVAssetImageGenerator alloc] initWithAsset:urlAsset];
    generator.appliesPreferredTrackTransform = YES;
    generator.requestedTimeToleranceBefore = CMTimeMake(1, 15);
    generator.requestedTimeToleranceAfter = CMTimeMake(1, 15);
    generator.maximumSize = CGSizeMake(120.0, 120.0);
    return generator;
}

static NSInteger RLVFrameStripFrameCount(NSTimeInterval motionDuration)
{
    NSTimeInterval maximum = RLVMaximumStillTime(motionDuration);
    if (maximum <= 0.0) return 9;
    NSInteger count = (NSInteger)ceil(maximum * 8.0) + 1;
    return MAX(9, MIN(25, count));
}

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
@property (nonatomic, assign) BOOL hasPendingFrameTime;
@property (nonatomic, assign) BOOL hasLoadedFrame;
@property (nonatomic, assign) BOOL startedThumbnails;
@property (nonatomic, assign) NSInteger frameCount;
@property (nonatomic, assign) CGFloat cellWidth;
@property (nonatomic, assign) CGFloat cellHeight;
@property (nonatomic, assign) CGFloat cellSpacing;
@property (nonatomic, assign) CGFloat stripHeight;
@property (nonatomic, assign) NSTimeInterval currentTime;
@property (nonatomic, assign) BOOL suppressScrollUpdates;
@property (nonatomic, assign) CGFloat landscapeRatio;
@end

@implementation RLVFramePickerViewController

- (id)initWithAsset:(RLVAsset *)asset
{
    self = [super init];
    if (self) {
        _asset = asset;
        _landscapeRatio = 4.0 / 3.0;
        if ([asset.aspectRatio isEqualToString:@"1:1"]) _landscapeRatio = 1.0;
        else if ([asset.aspectRatio isEqualToString:@"16:9"]) _landscapeRatio = 16.0 / 9.0;
        _cellWidth = 56.0;
        _cellHeight = 42.0;
        _cellSpacing = 4.0;
        _stripHeight = 60.0;
        _frameCount = RLVFrameStripFrameCount(asset.motionDurationSeconds);
        _currentTime = RLVNormalizedStillTime(asset.stillImageTimeSeconds, asset.motionDurationSeconds);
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

    self.stripContainerView = [[UIView alloc] initWithFrame:CGRectZero];
    self.stripContainerView.backgroundColor = [UIColor colorWithWhite:0.72 alpha:1.0];
    self.stripContainerView.layer.cornerRadius = 2.0;
    self.stripContainerView.clipsToBounds = YES;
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
        thumbnail.backgroundColor = [UIColor colorWithWhite:0.52 alpha:1.0];
        thumbnail.contentMode = UIViewContentModeScaleAspectFill;
        thumbnail.clipsToBounds = YES;
        thumbnail.userInteractionEnabled = NO;
        [self.stripScrollView addSubview:thumbnail];
        [self.thumbnailViews addObject:thumbnail];
    }

    self.leftChevronLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.leftChevronLabel.backgroundColor = [UIColor clearColor];
    self.leftChevronLabel.textColor = [UIColor whiteColor];
    self.leftChevronLabel.font = [UIFont boldSystemFontOfSize:26.0];
    self.leftChevronLabel.textAlignment = NSTextAlignmentCenter;
    self.leftChevronLabel.text = @"\u2039";
    self.leftChevronLabel.userInteractionEnabled = NO;
    [self.stripContainerView addSubview:self.leftChevronLabel];

    self.rightChevronLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.rightChevronLabel.backgroundColor = [UIColor clearColor];
    self.rightChevronLabel.textColor = [UIColor whiteColor];
    self.rightChevronLabel.font = [UIFont boldSystemFontOfSize:26.0];
    self.rightChevronLabel.textAlignment = NSTextAlignmentCenter;
    self.rightChevronLabel.text = @"\u203a";
    self.rightChevronLabel.userInteractionEnabled = NO;
    [self.stripContainerView addSubview:self.rightChevronLabel];

    self.selectionFrameView = [[UIView alloc] initWithFrame:CGRectZero];
    self.selectionFrameView.backgroundColor = [UIColor clearColor];
    self.selectionFrameView.userInteractionEnabled = NO;
    self.selectionFrameView.layer.borderColor = [UIColor whiteColor].CGColor;
    self.selectionFrameView.layer.borderWidth = 2.0;
    self.selectionFrameView.layer.cornerRadius = 2.0;
    self.selectionFrameView.layer.shadowColor = [UIColor blackColor].CGColor;
    self.selectionFrameView.layer.shadowOpacity = 0.35;
    self.selectionFrameView.layer.shadowRadius = 2.0;
    self.selectionFrameView.layer.shadowOffset = CGSizeMake(0.0, 1.0);
    [self.stripContainerView addSubview:self.selectionFrameView];

    self.timeLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.timeLabel.backgroundColor = [UIColor clearColor];
    self.timeLabel.textColor = [UIColor whiteColor];
    self.timeLabel.font = [UIFont systemFontOfSize:14.0];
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
    if (!self.hasLoadedFrame && !self.frameRequestInFlight && !self.hasPendingFrameTime) {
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
    self.hasPendingFrameTime = NO;
    [self.frameQueue cancelAllOperations];
    [self.thumbnailQueue cancelAllOperations];
}

- (void)viewDidLayoutSubviews
{
    [super viewDidLayoutSubviews];
    CGRect bounds = self.view.bounds;
    CGFloat width = CGRectGetWidth(bounds);
    CGFloat height = CGRectGetHeight(bounds);
    CGFloat side = 16.0;
    CGFloat contentWidth = MAX(0.0, width - side * 2.0);

    // Keep the filmstrip scrubber anchored to the bottom edge, with the time
    // readout directly above it and the preview taking the remaining space.
    CGFloat stripY = height - 10.0 - self.stripHeight;
    self.stripContainerView.frame = CGRectMake(side, stripY, contentWidth, self.stripHeight);

    CGFloat timeHeight = 22.0;
    CGFloat timeY = stripY - 6.0 - timeHeight;
    self.timeLabel.frame = CGRectMake(side, timeY, contentWidth, timeHeight);

    CGFloat stripWidth = CGRectGetWidth(self.stripContainerView.bounds);
    self.stripScrollView.frame = self.stripContainerView.bounds;
    CGFloat inset = MAX(0.0, (stripWidth - self.cellWidth) * 0.5);
    CGFloat step = self.cellWidth + self.cellSpacing;
    CGFloat cellY = floor((self.stripHeight - self.cellHeight) * 0.5);
    CGFloat contentWidthForStrip = stripWidth + MAX(0, self.frameCount - 1) * step;
    self.stripScrollView.contentSize = CGSizeMake(contentWidthForStrip, self.stripHeight);
    for (NSInteger index = 0; index < [self.thumbnailViews count]; index++) {
        UIImageView *thumbnail = [self.thumbnailViews objectAtIndex:(NSUInteger)index];
        thumbnail.frame = CGRectMake(inset + index * step, cellY, self.cellWidth, self.cellHeight);
    }

    CGFloat selectionWidth = self.cellWidth + 4.0;
    CGFloat selectionHeight = self.cellHeight + 10.0;
    self.selectionFrameView.frame = CGRectMake(
        floor((stripWidth - selectionWidth) * 0.5),
        floor((self.stripHeight - selectionHeight) * 0.5),
        selectionWidth, selectionHeight);

    CGFloat chevronWidth = 16.0;
    self.leftChevronLabel.frame = CGRectMake(4.0, 0.0, chevronWidth, self.stripHeight);
    self.rightChevronLabel.frame = CGRectMake(MAX(0.0, stripWidth - 4.0 - chevronWidth), 0.0,
        chevronWidth, self.stripHeight);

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
    CGRect available = CGRectMake(side, previewTop, contentWidth, MAX(0.0, previewBottom - previewTop));
    if (CGRectGetWidth(available) <= 0.0 || CGRectGetHeight(available) <= 0.0) {
        self.previewImageView.frame = CGRectZero;
    } else {
        BOOL motionLandscape = self.asset.motionWidth > 0 && self.asset.motionHeight > 0
            ? self.asset.motionWidth >= self.asset.motionHeight
            : CGRectGetWidth(available) >= CGRectGetHeight(available);
        CGFloat targetRatio = motionLandscape ? self.landscapeRatio : 1.0 / self.landscapeRatio;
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
    CGFloat step = self.cellWidth + self.cellSpacing;
    if (step <= 0.0 || self.frameCount <= 1 || !targetContentOffset) return;
    NSInteger index = (NSInteger)llround(targetContentOffset->x / step);
    index = MAX(0, MIN(self.frameCount - 1, index));
    targetContentOffset->x = index * step;
}

- (void)beginLoadingThumbnails
{
    if (self.startedThumbnails) return;
    self.startedThumbnails = YES;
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
                    controller.thumbnailGenerator = RLVNewThumbnailGenerator(motionURL);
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
    self.hasPendingFrameTime = YES;
    if (self.frameRequestInFlight) return;
    [self startNextFrameRequest];
}

- (void)startNextFrameRequest
{
    if (!self.hasPendingFrameTime || self.asset.motionURL == nil) return;
    NSTimeInterval time = self.pendingFrameTime;
    self.hasPendingFrameTime = NO;
    self.frameRequestInFlight = YES;
    NSUInteger generation = ++self.frameGeneration;
    __weak RLVFramePickerViewController *weakController = self;
    [self.frameQueue addOperationWithBlock:^{
        @autoreleasepool {
            RLVFramePickerViewController *controller = weakController;
            if (!controller || generation != controller.frameGeneration) return;
            if (!controller.imageGenerator) {
                controller.imageGenerator = RLVNewFrameGenerator(controller.asset.motionURL);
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
                if (mainController.hasPendingFrameTime) [mainController startNextFrameRequest];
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
            AVAssetImageGenerator *generator = RLVNewFrameGenerator(motionURL);
            UIImage *image = RLVFrameImageFromGenerator(generator, normalized);
            dispatch_async(dispatch_get_main_queue(), ^{ completion(image); });
        }
    });
}

- (void)dealloc
{
    [self.frameQueue cancelAllOperations];
    [self.thumbnailQueue cancelAllOperations];
    self.previewImageView.image = nil;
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
@synthesize hasPendingFrameTime = _hasPendingFrameTime;
@synthesize hasLoadedFrame = _hasLoadedFrame;
@synthesize startedThumbnails = _startedThumbnails;
@synthesize frameCount = _frameCount;
@synthesize cellWidth = _cellWidth;
@synthesize cellHeight = _cellHeight;
@synthesize cellSpacing = _cellSpacing;
@synthesize stripHeight = _stripHeight;
@synthesize currentTime = _currentTime;
@synthesize suppressScrollUpdates = _suppressScrollUpdates;
@synthesize landscapeRatio = _landscapeRatio;
@synthesize completion = _completion;

@end
