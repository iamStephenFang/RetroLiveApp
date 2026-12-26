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

@interface RLVFramePickerViewController ()
@property (nonatomic, strong) RLVAsset *asset;
@property (nonatomic, strong) UIImageView *previewImageView;
@property (nonatomic, strong) UISlider *slider;
@property (nonatomic, strong) UILabel *timeLabel;
@property (nonatomic, strong) UILabel *hintLabel;
@property (nonatomic, strong) UIActivityIndicatorView *activityIndicator;
@property (nonatomic, strong) UIBarButtonItem *saveItem;
@property (nonatomic, strong) NSOperationQueue *frameQueue;
@property (nonatomic, strong) AVAssetImageGenerator *imageGenerator;
@property (nonatomic, assign) NSUInteger frameGeneration;
@property (nonatomic, assign) BOOL frameRequestInFlight;
@property (nonatomic, assign) NSTimeInterval pendingFrameTime;
@property (nonatomic, assign) BOOL hasPendingFrameTime;
@property (nonatomic, assign) BOOL hasLoadedFrame;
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

    self.slider = [[UISlider alloc] initWithFrame:CGRectZero];
    self.slider.continuous = YES;
    self.slider.accessibilityLabel = NSLocalizedString(@"asset.frame.select", nil);
    [self.slider addTarget:self action:@selector(sliderValueChanged:) forControlEvents:UIControlEventValueChanged];
    [root addSubview:self.slider];

    self.timeLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.timeLabel.backgroundColor = [UIColor clearColor];
    self.timeLabel.textColor = [UIColor whiteColor];
    self.timeLabel.font = [UIFont systemFontOfSize:14.0];
    self.timeLabel.textAlignment = NSTextAlignmentCenter;
    [root addSubview:self.timeLabel];

    self.hintLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.hintLabel.backgroundColor = [UIColor clearColor];
    self.hintLabel.textColor = [UIColor colorWithWhite:0.72 alpha:1.0];
    self.hintLabel.font = [UIFont systemFontOfSize:13.0];
    self.hintLabel.textAlignment = NSTextAlignmentCenter;
    self.hintLabel.numberOfLines = 0;
    self.hintLabel.text = NSLocalizedString(@"asset.frame.hint", nil);
    [root addSubview:self.hintLabel];

    NSTimeInterval duration = self.asset.motionDurationSeconds;
    NSTimeInterval maximum = RLVMaximumStillTime(duration);
    self.slider.minimumValue = 0.0;
    self.slider.maximumValue = maximum > 0.0 ? (float)maximum : 0.0001f;
    self.slider.value = (float)RLVNormalizedStillTime(self.asset.stillImageTimeSeconds, duration);
    self.slider.enabled = maximum > 0.0;

    self.saveItem = [[UIBarButtonItem alloc] initWithTitle:NSLocalizedString(@"asset.frame.save", nil)
        style:UIBarButtonItemStyleDone target:self action:@selector(saveFrame:)];
    self.saveItem.enabled = NO;
    UIBarButtonItem *cancelItem = [[UIBarButtonItem alloc] initWithTitle:NSLocalizedString(@"common.cancel", nil)
        style:UIBarButtonItemStylePlain target:self action:@selector(cancelFrame:)];
    self.navigationItem.leftBarButtonItem = cancelItem;
    self.navigationItem.rightBarButtonItem = self.saveItem;
    [self updateTimeLabel];
}

- (void)viewDidAppear:(BOOL)animated
{
    [super viewDidAppear:animated];
    if (!self.hasLoadedFrame && !self.frameRequestInFlight && !self.hasPendingFrameTime) {
        [self.activityIndicator startAnimating];
        [self requestFrameAtTime:self.slider.value];
    }
}

- (void)viewWillDisappear:(BOOL)animated
{
    [super viewWillDisappear:animated];
    self.frameGeneration++;
    self.hasPendingFrameTime = NO;
    [self.frameQueue cancelAllOperations];
}

- (void)viewDidLayoutSubviews
{
    [super viewDidLayoutSubviews];
    CGRect bounds = self.view.bounds;
    CGFloat width = CGRectGetWidth(bounds);
    CGFloat height = CGRectGetHeight(bounds);
    CGFloat side = 16.0;
    CGFloat contentWidth = MAX(0.0, width - side * 2.0);

    CGSize hintSize = [self.hintLabel sizeThatFits:CGSizeMake(contentWidth, CGFLOAT_MAX)];
    CGFloat hintHeight = ceil(hintSize.height);
    CGFloat hintY = height - side - hintHeight;
    self.hintLabel.frame = CGRectMake(side, hintY, contentWidth, hintHeight);

    CGFloat timeHeight = 22.0;
    CGFloat timeY = hintY - 6.0 - timeHeight;
    self.timeLabel.frame = CGRectMake(side, timeY, contentWidth, timeHeight);

    CGFloat sliderHeight = 36.0;
    CGFloat sliderY = timeY - 6.0 - sliderHeight;
    self.slider.frame = CGRectMake(20.0, sliderY, MAX(0.0, width - 40.0), sliderHeight);

    CGFloat previewTop = side;
    CGFloat previewBottom = sliderY - 14.0;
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
    NSTimeInterval time = RLVNormalizedStillTime(self.slider.value, duration);
    self.timeLabel.text = [NSString stringWithFormat:NSLocalizedString(@"asset.frame.time", nil),
        time, duration];
}

- (void)sliderValueChanged:(UISlider *)slider
{
    NSTimeInterval time = RLVNormalizedStillTime(slider.value, self.asset.motionDurationSeconds);
    [self updateTimeLabel];
    [self requestFrameAtTime:time];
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
                    mainController.saveItem.enabled = mainController.slider.enabled;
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
    NSTimeInterval normalized = RLVNormalizedStillTime(self.slider.value, self.asset.motionDurationSeconds);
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
    self.previewImageView.image = nil;
}

@synthesize asset = _asset;
@synthesize previewImageView = _previewImageView;
@synthesize slider = _slider;
@synthesize timeLabel = _timeLabel;
@synthesize hintLabel = _hintLabel;
@synthesize activityIndicator = _activityIndicator;
@synthesize saveItem = _saveItem;
@synthesize frameQueue = _frameQueue;
@synthesize imageGenerator = _imageGenerator;
@synthesize frameGeneration = _frameGeneration;
@synthesize frameRequestInFlight = _frameRequestInFlight;
@synthesize pendingFrameTime = _pendingFrameTime;
@synthesize hasPendingFrameTime = _hasPendingFrameTime;
@synthesize hasLoadedFrame = _hasLoadedFrame;
@synthesize landscapeRatio = _landscapeRatio;
@synthesize completion = _completion;

@end