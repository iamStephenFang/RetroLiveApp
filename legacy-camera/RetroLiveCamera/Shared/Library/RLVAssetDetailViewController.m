#import "RLVAssetDetailViewController.h"
#import "RLVAssetInfoView.h"
#import "RLVAsset.h"
#import "RLVAssetStore.h"
#import "RLVCameraFilter.h"
#import "RLVFilterChooserView.h"
#import "RLVFilterPipeline.h"
#import "RLVFilterUI.h"
#import "RLVFramePickerViewController.h"
#import "RLVFrameSelection.h"
#import "RLVLayout.h"
#import "RLVSettingsViewController.h"
#import "RLVVideoFilterRenderer.h"
#import <AVFoundation/AVFoundation.h>
#import <ImageIO/ImageIO.h>
#import <QuartzCore/QuartzCore.h>

typedef NS_ENUM(NSInteger, RLVLivePlaybackMode) {
    RLVLivePlaybackModeLive = 0,
    RLVLivePlaybackModeLoop,
    RLVLivePlaybackModeBounce,
    RLVLivePlaybackModeStill
};

typedef NS_ENUM(NSInteger, RLVPlaybackIntent) {
    RLVPlaybackIntentNone = 0,
    RLVPlaybackIntentFromBeginning,
    RLVPlaybackIntentResume
};

static NSInteger const RLVDeleteConfirmationAlertTag = 918;
static NSInteger const RLVCaptionAlertTag = 919;
static CGFloat const RLVMaximumPhotoZoomScale = 4.0;
static void *RLVPlayerLayerReadyContext = &RLVPlayerLayerReadyContext;
static void *RLVPlayerItemStatusContext = &RLVPlayerItemStatusContext;

@class RLVZoomingImagePage;

@protocol RLVZoomingImagePageDelegate <NSObject>
- (void)zoomingImagePageDidBeginInteraction:(RLVZoomingImagePage *)page;
- (void)zoomingImagePageDidEndInteraction:(RLVZoomingImagePage *)page;
- (void)zoomingImagePageDidChangeZoom:(RLVZoomingImagePage *)page;
- (void)zoomingImagePageDidLayout:(RLVZoomingImagePage *)page;
@end

@interface RLVZoomingImagePage : UIView <UIScrollViewDelegate>
@property (nonatomic, strong) UIScrollView *scrollView;
@property (nonatomic, strong) UIImageView *imageView;
@property (nonatomic, strong) UITapGestureRecognizer *doubleTapGestureRecognizer;
@property (nonatomic, copy) NSString *representedAssetId;
@property (nonatomic, weak) id<RLVZoomingImagePageDelegate> delegate;
- (void)setImage:(UIImage *)image preservingGeometry:(BOOL)preservingGeometry;
- (void)resetZoom;
- (BOOL)isZoomed;
@end

@implementation RLVZoomingImagePage

- (id)initWithFrame:(CGRect)frame
{
    self = [super initWithFrame:frame];
    if (self) {
        _scrollView = [[UIScrollView alloc] initWithFrame:self.bounds];
        _scrollView.delegate = self;
        _scrollView.minimumZoomScale = 1.0;
        _scrollView.maximumZoomScale = RLVMaximumPhotoZoomScale;
        _scrollView.showsHorizontalScrollIndicator = NO;
        _scrollView.showsVerticalScrollIndicator = NO;
        _scrollView.directionalLockEnabled = YES;
        _scrollView.panGestureRecognizer.enabled = NO;
        [self addSubview:_scrollView];

        _imageView = [[UIImageView alloc] initWithFrame:CGRectZero];
        _imageView.contentMode = UIViewContentModeScaleAspectFit;
        _imageView.clipsToBounds = YES;
        _imageView.userInteractionEnabled = YES;
        [_scrollView addSubview:_imageView];

        _doubleTapGestureRecognizer = [[UITapGestureRecognizer alloc] initWithTarget:self
            action:@selector(imageDoubleTapped:)];
        _doubleTapGestureRecognizer.numberOfTapsRequired = 2;
        [_imageView addGestureRecognizer:_doubleTapGestureRecognizer];
    }
    return self;
}

- (void)layoutSubviews
{
    [super layoutSubviews];
    if (!CGSizeEqualToSize(self.scrollView.bounds.size, self.bounds.size) && [self isZoomed]) {
        // Refit at the new size, keeping the same detail under the viewport center.
        UIScrollView *scroll = self.scrollView;
        CGFloat scale = scroll.zoomScale;
        CGPoint center = CGPointMake(CGRectGetMidX(scroll.bounds), CGRectGetMidY(scroll.bounds));
        CGPoint focus = [self.imageView convertPoint:center fromView:scroll];
        CGFloat x = focus.x / MAX(1.0, CGRectGetWidth(self.imageView.bounds));
        CGFloat y = focus.y / MAX(1.0, CGRectGetHeight(self.imageView.bounds));
        [scroll setZoomScale:scroll.minimumZoomScale animated:NO];
        scroll.frame = self.bounds;
        [self layoutImageAtMinimumZoom];
        [scroll setZoomScale:scale animated:NO];
        [self centerZoomedImage];
        CGSize image = self.imageView.frame.size;
        CGSize viewport = scroll.bounds.size;
        scroll.contentOffset = CGPointMake(
            MAX(0.0, MIN(image.width - viewport.width, image.width * x - viewport.width * 0.5)),
            MAX(0.0, MIN(image.height - viewport.height, image.height * y - viewport.height * 0.5)));
    } else {
        self.scrollView.frame = self.bounds;
        if ([self isZoomed]) [self centerZoomedImage];
        else [self layoutImageAtMinimumZoom];
    }
    [self.delegate zoomingImagePageDidLayout:self];
}

- (void)layoutImageAtMinimumZoom
{
    CGSize boundsSize = self.scrollView.bounds.size;
    CGSize imageSize = self.imageView.image.size;
    CGFloat width = boundsSize.width;
    CGFloat height = boundsSize.height;
    if (imageSize.width > 0.0 && imageSize.height > 0.0) {
        CGFloat ratio = imageSize.width / imageSize.height;
        height = ratio > 0.0 ? width / ratio : boundsSize.height;
        if (height > boundsSize.height) {
            height = boundsSize.height;
            width = height * ratio;
        }
    }
    self.imageView.transform = CGAffineTransformIdentity;
    self.imageView.frame = CGRectIntegral(CGRectMake((boundsSize.width - width) * 0.5,
        (boundsSize.height - height) * 0.5, width, height));
    self.scrollView.contentSize = boundsSize;
    self.scrollView.contentOffset = CGPointZero;
}

- (void)centerZoomedImage
{
    CGSize boundsSize = self.scrollView.bounds.size;
    CGRect frame = self.imageView.frame;
    frame.origin.x = frame.size.width < boundsSize.width ? (boundsSize.width - frame.size.width) * 0.5 : 0.0;
    frame.origin.y = frame.size.height < boundsSize.height ? (boundsSize.height - frame.size.height) * 0.5 : 0.0;
    self.imageView.frame = frame;
}

- (void)setImage:(UIImage *)image preservingGeometry:(BOOL)preservingGeometry
{
    UIImage *oldImage = self.imageView.image;
    CGFloat oldRatio = oldImage.size.height > 0.0 ? oldImage.size.width / oldImage.size.height : 0.0;
    CGFloat newRatio = image.size.height > 0.0 ? image.size.width / image.size.height : 0.0;
    if (preservingGeometry && oldImage && image && fabs(oldRatio - newRatio) < 0.01) {
        // Placeholder and decoded still share one presentation aperture. Swap
        // only the backing pixels so zoom, geometry, and playback stay stable.
        self.imageView.image = image;
        return;
    }
    self.imageView.image = image;
    [self resetZoom];
    [self setNeedsLayout];
}

- (void)resetZoom
{
    [self.scrollView setZoomScale:self.scrollView.minimumZoomScale animated:NO];
    self.scrollView.panGestureRecognizer.enabled = NO;
    [self layoutImageAtMinimumZoom];
}

- (BOOL)isZoomed
{
    return self.scrollView.zoomScale > self.scrollView.minimumZoomScale + 0.01;
}

- (UIView *)viewForZoomingInScrollView:(UIScrollView *)scrollView
{
    return scrollView == self.scrollView ? self.imageView : nil;
}

- (void)scrollViewWillBeginZooming:(UIScrollView *)scrollView withView:(UIView *)view
{
    (void)scrollView;
    (void)view;
    [self.delegate zoomingImagePageDidBeginInteraction:self];
}

- (void)scrollViewDidZoom:(UIScrollView *)scrollView
{
    if (scrollView != self.scrollView) return;
    scrollView.panGestureRecognizer.enabled = [self isZoomed];
    [self centerZoomedImage];
    [self.delegate zoomingImagePageDidChangeZoom:self];
}

- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView
{
    if (scrollView == self.scrollView) [self.delegate zoomingImagePageDidBeginInteraction:self];
}

- (void)scrollViewDidEndDragging:(UIScrollView *)scrollView willDecelerate:(BOOL)decelerate
{
    if (scrollView == self.scrollView && !decelerate) [self.delegate zoomingImagePageDidEndInteraction:self];
}

- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView
{
    if (scrollView == self.scrollView) [self.delegate zoomingImagePageDidEndInteraction:self];
}

- (void)scrollViewDidEndZooming:(UIScrollView *)scrollView withView:(UIView *)view atScale:(CGFloat)scale
{
    (void)view;
    (void)scale;
    if (scrollView == self.scrollView) [self.delegate zoomingImagePageDidEndInteraction:self];
}

- (void)imageDoubleTapped:(UITapGestureRecognizer *)recognizer
{
    [self.delegate zoomingImagePageDidBeginInteraction:self];
    if ([self isZoomed]) {
        [self.scrollView setZoomScale:self.scrollView.minimumZoomScale animated:YES];
        return;
    }
    CGPoint point = [recognizer locationInView:self.imageView];
    CGFloat scale = MIN(2.0, self.scrollView.maximumZoomScale);
    CGSize size = CGSizeMake(CGRectGetWidth(self.scrollView.bounds) / scale,
        CGRectGetHeight(self.scrollView.bounds) / scale);
    CGRect zoomRect = CGRectMake(point.x - size.width * 0.5, point.y - size.height * 0.5,
        size.width, size.height);
    [self.scrollView zoomToRect:zoomRect animated:YES];
}

@synthesize scrollView = _scrollView;
@synthesize imageView = _imageView;
@synthesize doubleTapGestureRecognizer = _doubleTapGestureRecognizer;
@synthesize representedAssetId = _representedAssetId;
@synthesize delegate = _delegate;

@end

static UIImage *RLVInformationImage(void)
{
    CGSize size = CGSizeMake(30.0, 30.0);
    UIGraphicsBeginImageContextWithOptions(size, NO, 0.0);
    CGContextRef context = UIGraphicsGetCurrentContext();
    CGContextSetStrokeColorWithColor(context, [UIColor whiteColor].CGColor);
    CGContextSetFillColorWithColor(context, [UIColor whiteColor].CGColor);
    CGContextSetLineWidth(context, 1.25);
    CGContextStrokeEllipseInRect(context, CGRectMake(2.0, 2.0, 26.0, 26.0));
    CGContextFillEllipseInRect(context, CGRectMake(13.8, 6.8, 2.4, 2.4));
    CGContextSetLineCap(context, kCGLineCapRound);
    CGContextSetLineWidth(context, 1.5);
    CGContextMoveToPoint(context, 15.0, 12.5);
    CGContextAddLineToPoint(context, 15.0, 22.0);
    CGContextStrokePath(context);
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

static UIImage *RLVFrameToolbarIconImage(UIColor *color, BOOL compact)
{
    UIColor *stroke = color ?: [UIColor whiteColor];
    CGFloat scale = [[UIScreen mainScreen] scale];
    if (scale <= 0.0) scale = 1.0;
    const CGFloat side = compact ? RLVFilterToolbarCompactIconSide : RLVFilterToolbarIconSide;
    const CGFloat glyphSide = compact ? 18.0 : 24.0;
    const CGFloat glyphHeight = compact ? 15.0 : 19.0;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(side, side), NO, scale);
    CGContextRef context = UIGraphicsGetCurrentContext();
    if (!context) {
        UIGraphicsEndImageContext();
        return nil;
    }
    // A filmstrip needs almost the full optical width of the adjacent system
    // toolbar items; the old 20 x 14 point rectangle inside the 24 point glyph
    // area read as a noticeably smaller button on iOS 7. Keep the same 24-point
    // (18-point compact) width as the filter glyph and fill the height with a
    // 19-point (15-point compact) frame, snapping to the device pixel grid.
    CGFloat canvasPixels = round(side * scale);
    CGFloat glyphPixels = round(glyphSide * scale);
    CGFloat heightPixels = round(glyphHeight * scale);
    CGFloat marginPixels = round((canvasPixels - glyphPixels) * 0.5);
    CGFloat strokePixels = MAX(1.0, round(1.0 * scale));
    CGFloat leftPixels = marginPixels;
    CGFloat topPixels = marginPixels + round((glyphPixels - heightPixels) * 0.5);
    CGRect outlineRect = CGRectMake((leftPixels + strokePixels * 0.5) / scale,
                                    (topPixels + strokePixels * 0.5) / scale,
                                    (glyphPixels - strokePixels) / scale,
                                    (heightPixels - strokePixels) / scale);
    UIBezierPath *outline = [UIBezierPath bezierPathWithRoundedRect:outlineRect
                                                      cornerRadius:compact ? 1.5 : 2.5];
    CGContextSetStrokeColorWithColor(context, stroke.CGColor);
    CGContextSetLineWidth(context, strokePixels / scale);
    CGContextAddPath(context, outline.CGPath);
    CGContextStrokePath(context);
    CGFloat dividerX1 = (leftPixels + glyphPixels / 3.0) / scale;
    CGFloat dividerX2 = (leftPixels + glyphPixels * 2.0 / 3.0) / scale;
    CGFloat pathTop = (topPixels + strokePixels * 0.5) / scale;
    CGFloat pathBottom = (topPixels + heightPixels - strokePixels * 0.5) / scale;
    CGContextMoveToPoint(context, dividerX1, pathTop);
    CGContextAddLineToPoint(context, dividerX1, pathBottom);
    CGContextMoveToPoint(context, dividerX2, pathTop);
    CGContextAddLineToPoint(context, dividerX2, pathBottom);
    CGContextStrokePath(context);
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

static UIBarButtonItem *RLVFlexibleToolbarSpace(void)
{
    return [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace
        target:nil action:nil];
}

static CGFloat RLVToolbarGlyphButtonWidth(BOOL flatInterface, BOOL compact)
{
    if (!flatInterface) return 44.0;
    return compact ? RLVFilterToolbarCompactIconSide : RLVFilterToolbarIconSide;
}

static void RLVConfigureFrameToolbarImages(UIButton *button, BOOL flatInterface, UIColor *tint, BOOL compact)
{
    if (!button) return;
    if (flatInterface) {
        UIColor *frameTint = tint ?: [UIColor colorWithRed:0.0 green:0.48 blue:1.0 alpha:1.0];
        [button setImage:RLVFrameToolbarIconImage(frameTint, compact) forState:UIControlStateNormal];
        [button setImage:RLVFrameToolbarIconImage([frameTint colorWithAlphaComponent:0.4], compact)
                forState:UIControlStateHighlighted];
        [button setImage:RLVFrameToolbarIconImage([frameTint colorWithAlphaComponent:0.35], compact)
                forState:UIControlStateDisabled];
    } else {
        [button setImage:RLVFrameToolbarIconImage([UIColor whiteColor], compact) forState:UIControlStateNormal];
        [button setImage:RLVFrameToolbarIconImage([UIColor colorWithWhite:0.62 alpha:1.0], compact)
                forState:UIControlStateHighlighted];
        [button setImage:RLVFrameToolbarIconImage([UIColor colorWithWhite:1.0 alpha:0.35], compact)
                forState:UIControlStateDisabled];
    }
}

static CGFloat RLVLiveBadgeWidth(UIFont *font)
{
    NSArray *titles = @[
        NSLocalizedString(@"asset.live.badge.live", nil),
        NSLocalizedString(@"asset.live.badge.loop", nil),
        NSLocalizedString(@"asset.live.badge.bounce", nil),
        NSLocalizedString(@"asset.live.badge.still", nil)
    ];
    CGFloat maximumTitleWidth = 0.0;
    for (NSString *title in titles) {
        maximumTitleWidth = MAX(maximumTitleWidth, RLVTextSizeWithFont(title, font).width);
    }
    // 24pt icon + 4pt gap + measured title + 5pt padding per side.
    return ceil(24.0 + 4.0 + maximumTitleWidth + 10.0);
}

@interface RLVAssetDetailViewController () <UIAlertViewDelegate, UIScrollViewDelegate, RLVZoomingImagePageDelegate, RLVAssetInfoViewDelegate, RLVFilterChooserViewDelegate>
@property (nonatomic, strong) NSArray *assets;
@property (nonatomic, assign) NSUInteger selectedIndex;
@property (nonatomic, strong) RLVAsset *asset;
@property (nonatomic, strong) UIScrollView *pagingScrollView;
@property (nonatomic, strong) RLVZoomingImagePage *previousPage;
@property (nonatomic, strong) RLVZoomingImagePage *currentPage;
@property (nonatomic, strong) RLVZoomingImagePage *nextPage;
@property (nonatomic, strong) NSCache *previewCache;
@property (nonatomic, strong) NSOperationQueue *imageQueue;
@property (nonatomic, assign) NSUInteger imageLoadGeneration;
@property (nonatomic, strong) RLVAssetInfoView *metadataView;
@property (nonatomic, strong) RLVAsset *captionEditingAsset;
@property (nonatomic, strong) UIButton *liveBadge;
@property (nonatomic, strong) UIButton *frameButton;
@property (nonatomic, strong) UIBarButtonItem *frameItem;
@property (nonatomic, strong) UIToolbar *toolbar;
@property (nonatomic, strong) UIBarButtonItem *shareItem;
@property (nonatomic, strong) UIBarButtonItem *infoItem;
@property (nonatomic, strong) UIBarButtonItem *trashItem;
@property (nonatomic, strong) UIImage *jpegPresentationImage;
@property (nonatomic, strong) UIImage *keyFrameImage;
@property (nonatomic, assign) NSUInteger keyFrameGeneration;
@property (nonatomic, assign) BOOL suppressNextAutomaticPlayback;
@property (nonatomic, strong) NSLayoutConstraint *toolbarHeightConstraint;
@property (nonatomic, assign) BOOL compactToolbar;
@property (nonatomic, strong) UIBarButtonItem *filterItem;
@property (nonatomic, strong) UIButton *filterButton;
@property (nonatomic, strong) RLVFilterChooserView *filterChooserView;
@property (nonatomic, assign) BOOL filterChooserVisible;
@property (nonatomic, assign) BOOL filterPreviewShown;
@property (nonatomic, strong) UIActivityIndicatorView *filterSpinner;
@property (nonatomic, assign) RLVCameraFilter detailFilter;
@property (nonatomic, assign) RLVCameraFilter pendingFilter;
@property (nonatomic, assign) BOOL hasPendingFilter;
@property (nonatomic, assign) BOOL applyingFilter;
@property (nonatomic, copy) NSString *filterBaseAssetId;
@property (nonatomic, strong) NSData *filterBasePhotoData;
@property (nonatomic, strong) UIImage *filterBasePreviewImage;
@property (nonatomic, strong) NSURL *filterBaseMotionURL;
@property (nonatomic, strong) AVPlayer *player;
@property (nonatomic, strong) AVPlayerLayer *playerLayer;
@property (nonatomic, strong) id playbackTimeObserver;
@property (nonatomic, assign) RLVLivePlaybackMode playbackMode;
@property (nonatomic, assign) BOOL playingBackward;
@property (nonatomic, assign) BOOL didAutoPlay;
@property (nonatomic, assign) BOOL playbackRequested;
@property (nonatomic, assign) BOOL playerLayerCanBeShown;
@property (nonatomic, assign) BOOL playbackEndTransitionPending;
@property (nonatomic, assign) NSUInteger playbackGeneration;
@property (nonatomic, assign) RLVPlaybackIntent playbackIntent;
@property (nonatomic, assign) RLVPlaybackIntent interactionResumeIntent;
@property (nonatomic, strong) UILongPressGestureRecognizer *livePressGestureRecognizer;
@property (nonatomic, strong) UITapGestureRecognizer *fullScreenTapGestureRecognizer;
@property (nonatomic, assign, getter=isFullScreenPreview) BOOL fullScreenPreview;
@property (nonatomic, assign) BOOL metadataVisible;
@property (nonatomic, assign) BOOL livePressActive;
- (BOOL)hasPreviousAsset;
- (BOOL)hasNextAsset;
- (void)updatePagingGeometry;
- (void)settlePagingScrollView;
- (void)displaySelectedAsset;
- (void)reloadPagingImages;
- (void)processPlaybackIntentIfReady;
- (void)startPreparedPlaybackIfPossible;
- (void)updatePlayerLayerVisibility;
- (void)pausePlaybackForInteraction;
- (void)resumePlaybackAfterInteractionIfNeeded;
- (void)stopPlaybackAndShowStillResetPosition:(BOOL)resetPosition;
- (BOOL)canContinuePlayback;
- (void)setFullScreenPreview:(BOOL)fullScreen animated:(BOOL)animated;
- (void)updatePreviewChromeVisibility;
- (void)loadKeyFrameImageForAsset:(RLVAsset *)asset;
- (void)refreshStillPresentationForCurrentAsset;
- (void)presentFramePicker:(id)sender;
- (void)updateToolbarItems;
- (void)updateFilterControl;
- (void)setFilterChooserVisible:(BOOL)visible animated:(BOOL)animated;
- (void)applyDetailFilter:(RLVCameraFilter)filter;
- (void)finishFilterApplyWithAsset:(RLVAsset *)updatedAsset
                            filter:(RLVCameraFilter)filter
                             error:(NSError *)error;
- (void)clearFilterBaseSnapshot;
- (BOOL)usesCompactToolbarForBoundsSize:(CGSize)size;
- (CGFloat)toolbarHeightForBoundsSize:(CGSize)size;
- (UIImage *)displayImageForAsset:(RLVAsset *)asset maximumPixelSize:(CGFloat)maximumPixelSize;
- (UIImage *)presentationImageFromImage:(UIImage *)image asset:(RLVAsset *)asset maximumPixelSize:(CGFloat)maximumPixelSize;
@end

@implementation RLVAssetDetailViewController

- (id)initWithAssets:(NSArray *)assets selectedIndex:(NSUInteger)selectedIndex
{
    self = [super init];
    if (self) {
        _assets = [assets copy] ?: [NSArray array];
        _selectedIndex = [_assets count] == 0 ? NSNotFound : MIN(selectedIndex, [_assets count] - 1);
        _asset = _selectedIndex == NSNotFound ? nil : [_assets objectAtIndex:_selectedIndex];
        _playbackMode = [self savedPlaybackMode];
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

    self.previewCache = [[NSCache alloc] init];
    self.previewCache.countLimit = 5;
    self.previewCache.totalCostLimit = 24 * 1024 * 1024;
    self.imageQueue = [[NSOperationQueue alloc] init];
    self.imageQueue.maxConcurrentOperationCount = 2;

    self.pagingScrollView = [[UIScrollView alloc] initWithFrame:CGRectZero];
    self.pagingScrollView.backgroundColor = [UIColor blackColor];
    self.pagingScrollView.delegate = self;
    self.pagingScrollView.pagingEnabled = YES;
    self.pagingScrollView.showsHorizontalScrollIndicator = NO;
    self.pagingScrollView.showsVerticalScrollIndicator = NO;
    self.pagingScrollView.alwaysBounceVertical = NO;
    self.pagingScrollView.scrollsToTop = NO;
    self.pagingScrollView.decelerationRate = UIScrollViewDecelerationRateFast;
    [root addSubview:self.pagingScrollView];

    self.previousPage = [[RLVZoomingImagePage alloc] initWithFrame:CGRectZero];
    self.previousPage.delegate = self;
    [self.pagingScrollView addSubview:self.previousPage];

    self.currentPage = [[RLVZoomingImagePage alloc] initWithFrame:CGRectZero];
    self.currentPage.delegate = self;
    [self.pagingScrollView addSubview:self.currentPage];
    self.livePressGestureRecognizer = [[UILongPressGestureRecognizer alloc] initWithTarget:self
        action:@selector(livePhotoPressed:)];
    self.livePressGestureRecognizer.minimumPressDuration = 0.12;
    self.livePressGestureRecognizer.enabled = NO;
    [self.currentPage.imageView addGestureRecognizer:self.livePressGestureRecognizer];
    self.fullScreenTapGestureRecognizer = [[UITapGestureRecognizer alloc] initWithTarget:self
        action:@selector(previewSingleTapped:)];
    self.fullScreenTapGestureRecognizer.numberOfTapsRequired = 1;
    [self.fullScreenTapGestureRecognizer requireGestureRecognizerToFail:self.currentPage.doubleTapGestureRecognizer];
    [self.fullScreenTapGestureRecognizer requireGestureRecognizerToFail:self.livePressGestureRecognizer];
    [self.currentPage addGestureRecognizer:self.fullScreenTapGestureRecognizer];

    self.nextPage = [[RLVZoomingImagePage alloc] initWithFrame:CGRectZero];
    self.nextPage.delegate = self;
    [self.pagingScrollView addSubview:self.nextPage];

    self.metadataView = [[RLVAssetInfoView alloc] initWithFrame:CGRectZero style:UITableViewStyleGrouped];
    self.metadataView.infoDelegate = self;
    self.metadataView.hidden = YES;
    [root addSubview:self.metadataView];

    self.liveBadge = [UIButton buttonWithType:UIButtonTypeCustom];
    self.liveBadge.titleLabel.font = [UIFont boldSystemFontOfSize: 13.0];
    self.liveBadge.contentEdgeInsets = UIEdgeInsetsMake(0.0, 5.0, 0.0, 5.0);
    self.liveBadge.imageEdgeInsets = UIEdgeInsetsMake(0.0, 0.0, 0.0, 2.0);
    self.liveBadge.titleEdgeInsets = UIEdgeInsetsMake(0.0, 2.0, 0.0, 0.0);
    self.liveBadge.adjustsImageWhenHighlighted = NO;
    self.liveBadge.accessibilityTraits = UIAccessibilityTraitButton;
    if (!RLVUsesFlatInterfaceStyle()) {
        self.liveBadge.titleLabel.shadowOffset = CGSizeMake(0.0, -1.0);
        self.liveBadge.layer.shadowColor = [UIColor blackColor].CGColor;
        self.liveBadge.layer.shadowOpacity = 0.55;
        self.liveBadge.layer.shadowRadius = 1.5;
        self.liveBadge.layer.shadowOffset = CGSizeMake(0.0, 1.0);
    }
    [self.liveBadge addTarget:self action:@selector(cyclePlaybackMode:) forControlEvents:UIControlEventTouchUpInside];
    [root addSubview:self.liveBadge];

    self.toolbar = [[UIToolbar alloc] initWithFrame:CGRectZero];
    self.toolbar.barStyle = UIBarStyleBlack;
    self.shareItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAction
        target:self action:@selector(sharePhoto:)];
    self.shareItem.accessibilityLabel = NSLocalizedString(@"asset.share", nil);

    BOOL flatInterface = RLVUsesFlatInterfaceStyle();
    self.compactToolbar = [self usesCompactToolbarForBoundsSize:root.bounds.size];
    self.filterButton = [UIButton buttonWithType:UIButtonTypeCustom];
    // On Classic the system bar items hug their glyphs; keep the flat filter
    // glyph at the same optical width instead of padding a 44-point button
    // around it, which made the gaps on either side uneven.
    CGFloat filterButtonWidth = RLVToolbarGlyphButtonWidth(flatInterface, self.compactToolbar);
    self.filterButton.frame = CGRectMake(0.0, 0.0, filterButtonWidth, 44.0);
    self.filterButton.adjustsImageWhenHighlighted = NO;
    self.filterButton.imageView.contentMode = UIViewContentModeCenter;
    [self.filterButton addTarget:self action:@selector(filterPressed:) forControlEvents:UIControlEventTouchUpInside];
    self.filterItem = [[UIBarButtonItem alloc] initWithCustomView:self.filterButton];

    self.frameButton = [UIButton buttonWithType:UIButtonTypeCustom];
    CGFloat frameButtonWidth = RLVToolbarGlyphButtonWidth(flatInterface, self.compactToolbar);
    self.frameButton.frame = CGRectMake(0.0, 0.0, frameButtonWidth, 44.0);
    self.frameButton.adjustsImageWhenHighlighted = NO;
    self.frameButton.imageView.contentMode = UIViewContentModeCenter;
    self.frameButton.accessibilityLabel = NSLocalizedString(@"asset.frame.select", nil);
    [self.frameButton addTarget:self action:@selector(presentFramePicker:) forControlEvents:UIControlEventTouchUpInside];
    self.frameItem = [[UIBarButtonItem alloc] initWithCustomView:self.frameButton];

    if (flatInterface) {
        self.infoItem = [[UIBarButtonItem alloc] initWithImage:RLVInformationImage()
            style:UIBarButtonItemStylePlain target:self action:@selector(toggleMetadata:)];
    } else {
        // Keep the original glossy system treatment on iOS 6 instead of
        // flattening the information control into a hand-drawn glyph.
        UIButton *infoButton = [UIButton buttonWithType:UIButtonTypeInfoLight];
        infoButton.frame = CGRectMake(0.0, 0.0, 44.0, 44.0);
        [infoButton addTarget:self action:@selector(toggleMetadata:) forControlEvents:UIControlEventTouchUpInside];
        self.infoItem = [[UIBarButtonItem alloc] initWithCustomView:infoButton];
    }
    self.infoItem.accessibilityLabel = NSLocalizedString(@"asset.info", nil);
    self.infoItem.customView.accessibilityLabel = NSLocalizedString(@"asset.info", nil);
    self.trashItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemTrash
        target:self action:@selector(confirmDelete:)];
    self.trashItem.accessibilityLabel = NSLocalizedString(@"asset.delete", nil);
    [self updateToolbarItems];
    [root addSubview:self.toolbar];

    self.filterChooserView = [[RLVFilterChooserView alloc] initWithFrame:CGRectZero];
    self.filterChooserView.delegate = self;
    self.filterChooserView.selectedFilter = RLVCameraFilterOriginal;
    self.filterChooserView.hidden = YES;
    [root addSubview:self.filterChooserView];

    self.filterSpinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhiteLarge];
    self.filterSpinner.hidesWhenStopped = YES;
    self.filterSpinner.frame = CGRectMake(0.0, 0.0, 37.0, 37.0);
    [root addSubview:self.filterSpinner];
    [self updateFilterControl];

    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc]
        initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(finishViewing:)];

    CGFloat toolbarHeight = [self toolbarHeightForBoundsSize:root.bounds.size];
    RLVPrepareViewsForAutoLayout(@[self.liveBadge, self.toolbar]);
    RLVAddVisualConstraints(root, @{ @"toolbar": self.toolbar },
        @[@"H:|[toolbar]|", @"V:[toolbar]|"]);
    self.toolbarHeightConstraint = [NSLayoutConstraint constraintWithItem:self.toolbar
        attribute:NSLayoutAttributeHeight relatedBy:NSLayoutRelationEqual toItem:nil
        attribute:NSLayoutAttributeNotAnAttribute multiplier:1.0 constant:toolbarHeight];
    [self.toolbar addConstraint:self.toolbarHeightConstraint];
    CGFloat liveBadgeWidth = RLVLiveBadgeWidth(self.liveBadge.titleLabel.font);
    RLVAddVisualConstraints(root, @{ @"live": self.liveBadge },
        @[[NSString stringWithFormat:@"H:|-(12)-[live(%.0f)]", liveBadgeWidth],
          @"V:|-(12)-[live(32)]"]);
    self.view = root;

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(applicationWillResignActive:)
        name:UIApplicationWillResignActiveNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(applicationDidBecomeActive:)
        name:UIApplicationDidBecomeActiveNotification object:nil];
    [self displaySelectedAsset];
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    [self.navigationController setNavigationBarHidden:self.isFullScreenPreview animated:animated];
    if (!self.currentPage.imageView.image) {
        [self displaySelectedAsset];
    } else if ([self.asset hasMotion] && !self.player) {
        [self preparePlayer];
    }
}

- (void)viewDidAppear:(BOOL)animated
{
    [super viewDidAppear:animated];
    if (self.suppressNextAutomaticPlayback) {
        self.suppressNextAutomaticPlayback = NO;
        return;
    }
    [self startAutomaticPlaybackIfNeeded];
}

- (void)viewWillDisappear:(BOOL)animated
{
    [super viewWillDisappear:animated];
    // Do not leak immersive chrome state into the library navigation stack.
    [self.navigationController setNavigationBarHidden:NO animated:animated];
    [self setFilterChooserVisible:NO animated:NO];
    [self tearDownPlayer];
}

- (void)viewDidDisappear:(BOOL)animated
{
    [super viewDidDisappear:animated];
    UINavigationController *navigationController = self.navigationController;
    BOOL leftNavigationStack = self.isMovingFromParentViewController ||
        (navigationController && ![navigationController.viewControllers containsObject:self]);
    BOOL dismissing = self.isBeingDismissed || navigationController.isBeingDismissed ||
        navigationController.tabBarController.isBeingDismissed;
    // Do not clear on a full-screen modal such as sharing, or a child screen
    // such as the asset map, which keeps this controller on the navigation
    // stack and resumes the same filter session when returning.
    if (leftNavigationStack || dismissing) {
        [self clearFilterBaseSnapshot];
    }
}

- (BOOL)usesCompactToolbarForBoundsSize:(CGSize)size
{
    return UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPhone && size.width > size.height;
}

- (CGFloat)toolbarHeightForBoundsSize:(CGSize)size
{
    if (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPhone) {
        // Match UIKit's compact phone landscape bar metrics; otherwise the
        // 32-point landscape height sticks after rotating back to portrait and
        // the toolbar system glyphs stay in their smaller compact rendering.
        return [self usesCompactToolbarForBoundsSize:size] ? 32.0 : 44.0;
    }
    CGFloat height = [self.toolbar sizeThatFits:CGSizeMake(MAX(size.width, 1.0), CGFLOAT_MAX)].height;
    return height > 0.0 ? height : 44.0;
}

- (void)viewWillLayoutSubviews
{
    [super viewWillLayoutSubviews];
    CGSize boundsSize = self.view.bounds.size;
    if (self.toolbarHeightConstraint) {
        CGFloat toolbarHeight = [self toolbarHeightForBoundsSize:boundsSize];
        if (fabs(self.toolbarHeightConstraint.constant - toolbarHeight) > 0.5) {
            self.toolbarHeightConstraint.constant = toolbarHeight;
        }
    }
    BOOL compact = [self usesCompactToolbarForBoundsSize:boundsSize];
    if (compact != self.compactToolbar) {
        self.compactToolbar = compact;
        if (RLVUsesFlatInterfaceStyle()) {
            CGFloat iconSide = RLVToolbarGlyphButtonWidth(YES, compact);
            CGRect filterFrame = self.filterButton.frame;
            filterFrame.size.width = iconSide;
            self.filterButton.frame = filterFrame;
            CGRect frameControl = self.frameButton.frame;
            frameControl.size.width = iconSide;
            self.frameButton.frame = frameControl;
            [self.toolbar setNeedsLayout];
        }
        [self updateFilterControl];
    }
}

- (void)viewDidLayoutSubviews
{
    [super viewDidLayoutSubviews];
    CGRect rootBounds = self.view.bounds;
    CGFloat toolbarHeight = self.isFullScreenPreview ? 0.0 : CGRectGetHeight(self.toolbar.frame);
    BOOL chooserShown = self.filterChooserVisible && !self.isFullScreenPreview;
    CGFloat chooserHeight = chooserShown ? RLVFilterChooserHeight : 0.0;
    CGRect bounds = rootBounds;
    bounds.size.height = MAX(0.0, CGRectGetHeight(rootBounds) - toolbarHeight - chooserHeight);
    BOOL metadataShown = self.metadataVisible && !self.isFullScreenPreview;
    if (CGRectGetWidth(bounds) > CGRectGetHeight(rootBounds)) {
        // Leave enough height for the photo and Live control on 320pt screens.
        CGFloat infoWidth = MIN(320.0, floor(CGRectGetWidth(bounds) * 0.50));
        if (metadataShown) {
            bounds.size.width -= infoWidth;
            self.metadataView.frame = CGRectMake(CGRectGetMaxX(bounds), 0.0, infoWidth, CGRectGetHeight(bounds));
        } else {
            // Keep the hidden panel at its full size just past the trailing edge
            // so showing it slides in instead of growing from a zero frame.
            self.metadataView.frame = CGRectMake(CGRectGetMaxX(bounds), 0.0,
                infoWidth, CGRectGetHeight(bounds));
        }
    } else {
        CGFloat infoHeight = MIN(320.0, floor(CGRectGetHeight(bounds) * 0.60));
        if (metadataShown) {
            bounds.size.height -= infoHeight;
            self.metadataView.frame = CGRectMake(0.0, CGRectGetMaxY(bounds), CGRectGetWidth(bounds), infoHeight);
        } else {
            // Keep the hidden panel at its full size just below the content
            // area so showing it slides up instead of resizing diagonally from (0, 0).
            self.metadataView.frame = CGRectMake(0.0, CGRectGetMaxY(bounds), CGRectGetWidth(bounds), infoHeight);
        }
    }
    self.pagingScrollView.frame = bounds;
    // Keep the chooser at its full height even while hidden so its cells keep
    // valid geometry and the fade-out animation can finish before hiding it.
    CGFloat chooserY = MAX(0.0, CGRectGetMaxY(rootBounds) - toolbarHeight - RLVFilterChooserHeight);
    self.filterChooserView.frame = CGRectMake(0.0, chooserY,
        CGRectGetWidth(rootBounds), RLVFilterChooserHeight);
    [self updatePagingGeometry];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.playerLayer.frame = self.currentPage.imageView.bounds;
    [CATransaction commit];
    self.filterSpinner.center = CGPointMake(CGRectGetMidX(self.pagingScrollView.frame),
                                            CGRectGetMidY(self.pagingScrollView.frame));
}

- (void)previewSingleTapped:(UITapGestureRecognizer *)recognizer
{
    if (recognizer.state != UIGestureRecognizerStateRecognized) return;
    [self setFullScreenPreview:!self.isFullScreenPreview animated:YES];
}

- (void)setFullScreenPreview:(BOOL)fullScreen animated:(BOOL)animated
{
    if (self.isFullScreenPreview == fullScreen) return;
    self.fullScreenPreview = fullScreen;
    [self.navigationController setNavigationBarHidden:fullScreen animated:animated];
    [self updatePreviewChromeVisibility];
    [self.view setNeedsLayout];
    if (animated) {
        [UIView animateWithDuration:0.2 animations:^{ [self.view layoutIfNeeded]; }];
    } else {
        [self.view layoutIfNeeded];
    }
}

- (void)updatePreviewChromeVisibility
{
    if (self.isFullScreenPreview && self.filterChooserVisible) {
        [self setFilterChooserVisible:NO animated:NO];
    }
    self.toolbar.hidden = self.isFullScreenPreview;
    if (self.isFullScreenPreview) {
        self.filterChooserView.hidden = YES;
        self.filterChooserView.alpha = 1.0;
    }
    self.liveBadge.hidden = self.isFullScreenPreview || ![self.asset hasMotion];
    BOOL showMetadata = self.metadataVisible && !self.isFullScreenPreview;
    self.metadataView.hidden = !showMetadata;
    RLVAsset *infoAsset = showMetadata ? self.asset : nil;
    if (self.metadataView.asset != infoAsset) [self.metadataView showAsset:infoAsset];
}

- (void)updateToolbarItems
{
    NSMutableArray *items = [NSMutableArray arrayWithObject:self.shareItem];
    [items addObject:RLVFlexibleToolbarSpace()];
    if (RLVFiltersEnabledForCurrentDevice()) {
        [items addObject:self.filterItem];
        [items addObject:RLVFlexibleToolbarSpace()];
    }
    [items addObject:self.infoItem];
    [items addObject:RLVFlexibleToolbarSpace()];
    if (self.asset != nil && [self.asset hasMotion]) {
        [items addObject:self.frameItem];
        [items addObject:RLVFlexibleToolbarSpace()];
    }
    [items addObject:self.trashItem];
    self.toolbar.items = items;
}

- (void)updateFilterControl
{
    BOOL assetAvailable = self.asset != nil && self.selectedIndex != NSNotFound;
    BOOL enabled = !self.applyingFilter && assetAvailable && RLVFiltersEnabledForCurrentDevice();
    self.filterButton.enabled = enabled;
    self.frameButton.enabled = !self.applyingFilter && assetAvailable && [self.asset hasMotion];
    RLVConfigureFrameToolbarImages(self.frameButton, RLVUsesFlatInterfaceStyle(),
        self.toolbar.tintColor, self.compactToolbar);
    self.filterChooserView.interactionEnabled = assetAvailable && self.filterChooserVisible &&
        RLVFiltersEnabledForCurrentDevice();
    if (!self.applyingFilter) {
        self.filterChooserView.selectedFilter = self.hasPendingFilter ? self.pendingFilter : self.detailFilter;
    }
    NSString *name = RLVCameraFilterLocalizedName(self.detailFilter);
    if (RLVUsesFlatInterfaceStyle()) {
        // On iOS 7+ the toolbar renders share, info, and delete as system-tint
        // template glyphs. Match that tint and size so the filter control sits
        // naturally among them instead of appearing as a tiny white outlier.
        [self.filterButton setTitle:nil forState:UIControlStateNormal];
        [self.filterButton setTitle:nil forState:UIControlStateHighlighted];
        [self.filterButton setTitle:nil forState:UIControlStateDisabled];
        self.filterButton.imageView.contentMode = UIViewContentModeCenter;
        UIColor *tint = self.toolbar.tintColor ?: [UIColor colorWithRed:0.0 green:0.48 blue:1.0 alpha:1.0];
        BOOL compact = self.compactToolbar;
        [self.filterButton setImage:RLVFilterToolbarIconImage(tint, compact) forState:UIControlStateNormal];
        [self.filterButton setImage:RLVFilterToolbarIconImage([tint colorWithAlphaComponent:0.4], compact)
                            forState:UIControlStateHighlighted];
        [self.filterButton setImage:RLVFilterToolbarIconImage([tint colorWithAlphaComponent:0.35], compact)
                            forState:UIControlStateDisabled];
    } else {
        BOOL highlighted = self.filterChooserVisible ||
            (enabled && self.detailFilter != RLVCameraFilterOriginal);
        RLVFilterConfigureGlyphButton(self.filterButton, highlighted);
    }
    self.filterButton.accessibilityLabel = [NSString stringWithFormat:NSLocalizedString(@"camera.filter.value", nil), name];
}

- (void)clearFilterBaseSnapshot
{
    if (self.filterBaseMotionURL) {
        [[NSFileManager defaultManager] removeItemAtURL:self.filterBaseMotionURL error:NULL];
    }
    self.filterBaseAssetId = nil;
    self.filterBasePhotoData = nil;
    self.filterBasePreviewImage = nil;
    self.filterBaseMotionURL = nil;
}

- (void)filterPressed:(id)sender
{
    (void)sender;
    if (self.applyingFilter || !self.asset || !RLVFiltersEnabledForCurrentDevice()) return;
    [self setFilterChooserVisible:!self.filterChooserVisible animated:YES];
}

- (void)setFilterChooserVisible:(BOOL)visible animated:(BOOL)animated
{
    if (self.filterChooserVisible == visible) return;
    if (visible && (self.isFullScreenPreview || !RLVFiltersEnabledForCurrentDevice())) return;
    if (visible && self.metadataVisible) {
        self.metadataVisible = NO;
        [self updatePreviewChromeVisibility];
    }
    self.filterChooserVisible = visible;
    if (visible) {
        self.filterChooserView.selectedFilter = self.detailFilter;
    } else {
        self.hasPendingFilter = NO;
    }
    [self updateFilterControl];
    [self.view setNeedsLayout];
    if (visible) {
        [self.view layoutIfNeeded];
        [self.view bringSubviewToFront:self.filterChooserView];
        self.filterChooserView.hidden = NO;
        self.filterChooserView.alpha = 0.0;
        if (animated) {
            [UIView animateWithDuration:0.18 animations:^{ self.filterChooserView.alpha = 1.0; }];
        } else {
            self.filterChooserView.alpha = 1.0;
        }
    } else if (animated) {
        [UIView animateWithDuration:0.16 animations:^{
            self.filterChooserView.alpha = 0.0;
            [self.view layoutIfNeeded];
        } completion:^(BOOL finished) {
            (void)finished;
            if (!self.filterChooserVisible) {
                self.filterChooserView.hidden = YES;
                self.filterChooserView.alpha = 1.0;
            }
        }];
    } else {
        [self.view layoutIfNeeded];
        self.filterChooserView.hidden = YES;
        self.filterChooserView.alpha = 1.0;
    }
}

- (void)filterChooserView:(RLVFilterChooserView *)chooserView didSelectFilter:(RLVCameraFilter)filter
{
    (void)chooserView;
    if (!self.asset || self.selectedIndex == NSNotFound) return;
    if (self.applyingFilter) {
        // Keep the chooser responsive while the current look commits and run
        // only the most recent choice afterwards from the same session base.
        self.pendingFilter = filter;
        self.hasPendingFilter = YES;
        return;
    }
    if (filter == self.detailFilter) return;
    [self applyDetailFilter:filter];
}

- (void)filterChooserViewDidRequestClose:(RLVFilterChooserView *)chooserView
{
    (void)chooserView;
    [self setFilterChooserVisible:NO animated:YES];
}

- (NSError *)filterErrorWithDescription:(NSString *)description
{
    return [NSError errorWithDomain:@"com.retrolive.asset-filter" code:1
                           userInfo:[NSDictionary dictionaryWithObject:description
                                                               forKey:NSLocalizedDescriptionKey]];
}

- (void)applyDetailFilter:(RLVCameraFilter)filter
{
    if (self.applyingFilter || !self.asset || self.selectedIndex == NSNotFound) return;
    RLVAsset *asset = self.asset;
    NSString *assetId = [asset.assetId copy];
    BOOL hasMotion = [asset hasMotion];
    NSURL *photoURL = asset.photoURL;
    NSURL *motionURL = asset.motionURL;
    BOOL hasBase = [self.filterBaseAssetId isEqualToString:assetId] && self.filterBasePhotoData != nil;
    NSData *cachedBasePhoto = hasBase ? self.filterBasePhotoData : nil;
    UIImage *cachedBasePreview = hasBase ? self.filterBasePreviewImage : nil;
    NSURL *cachedBaseMotion = hasBase ? self.filterBaseMotionURL : nil;
#if RLV_CLASSIC
    CGFloat previewPixelSize = MIN([self maximumDisplayPixelSize], 960.0);
#else
    CGFloat previewPixelSize = MIN([self maximumDisplayPixelSize], 640.0);
#endif

    self.applyingFilter = YES;
    self.hasPendingFilter = NO;
    self.filterPreviewShown = NO;
    self.keyFrameGeneration++;
    [self tearDownPlayer];
    self.toolbar.userInteractionEnabled = NO;
    self.liveBadge.enabled = NO;
    self.navigationItem.rightBarButtonItem.enabled = NO;
    self.currentPage.userInteractionEnabled = NO;
    self.pagingScrollView.scrollEnabled = NO;
    [self updateFilterControl];
    [self.filterSpinner startAnimating];

    __weak RLVAssetDetailViewController *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        @autoreleasepool {
            RLVAssetDetailViewController *strongSelf = weakSelf;
            if (!strongSelf) return;
            NSError *error = nil;
            NSData *basePhotoData = cachedBasePhoto;
            if (!basePhotoData) {
                basePhotoData = [NSData dataWithContentsOfURL:photoURL options:NSDataReadingUncached error:&error];
            }
            if (error == nil && !basePhotoData) {
                error = [strongSelf filterErrorWithDescription:NSLocalizedString(@"asset.filter.failed", nil)];
            }

            // Show a bounded filtered still immediately from the cached base
            // presentation (or the decoded base photo), before copying or
            // re-encoding the Live motion file.
            __block UIImage *previewBaseImage = cachedBasePreview;
            if (error == nil) {
                UIImage *presented = cachedBasePreview;
                if (!presented) {
                    UIImage *decoded = RLVFilterSourceImageFromData(basePhotoData, previewPixelSize * 1.5);
                    presented = [strongSelf presentationImageFromImage:decoded
                                                                  asset:asset
                                                       maximumPixelSize:previewPixelSize];
                    if (presented) previewBaseImage = presented;
                }
                UIImage *preview = presented;
                if (presented && filter != RLVCameraFilterOriginal) {
                    preview = RLVFilterImageByApplyingFilter(presented, filter, previewPixelSize);
                }
                if (preview) {
                    dispatch_async(dispatch_get_main_queue(), ^{
                        RLVAssetDetailViewController *mainSelf = weakSelf;
                        if (!mainSelf || !mainSelf.applyingFilter ||
                            ![mainSelf.asset.assetId isEqualToString:assetId]) return;
                        mainSelf.filterPreviewShown = YES;
                        [mainSelf.currentPage setImage:preview preservingGeometry:YES];
                    });
                }
            }

            __block NSURL *baseMotionURL = cachedBaseMotion;
            __block NSData *newPhotoData = nil;
            __block NSData *newMotionData = nil;
            __block NSError *photoError = nil;
            __block NSError *motionError = nil;
            if (error == nil) {
                dispatch_group_t group = dispatch_group_create();
                dispatch_group_enter(group);
                dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                    @autoreleasepool {
                        if (filter == RLVCameraFilterOriginal) {
                            newPhotoData = basePhotoData;
                        } else {
                            NSData *filtered = RLVFilterJPEGDataPreservingMetadata(basePhotoData, filter);
                            if (filtered) {
                                newPhotoData = filtered;
                            } else {
                                photoError = [strongSelf filterErrorWithDescription:
                                    NSLocalizedString(@"asset.filter.failed", nil)];
                            }
                        }
                        dispatch_group_leave(group);
                    }
                });
                if (hasMotion) {
                    dispatch_group_enter(group);
                    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                        @autoreleasepool {
                            NSFileManager *motionManager = [NSFileManager defaultManager];
                            if (!baseMotionURL) {
                                NSString *name = [NSString stringWithFormat:@"RetroLiveFilterBase-%@.mov", assetId];
                                NSURL *prepared = [NSURL fileURLWithPath:
                                    [NSTemporaryDirectory() stringByAppendingPathComponent:name]];
                                [motionManager removeItemAtURL:prepared error:NULL];
                                NSError *copyError = nil;
                                if ([motionManager copyItemAtURL:motionURL toURL:prepared error:&copyError]) {
                                    baseMotionURL = prepared;
                                } else {
                                    motionError = copyError ?: [strongSelf filterErrorWithDescription:
                                        NSLocalizedString(@"asset.filter.failed", nil)];
                                    dispatch_group_leave(group);
                                    return;
                                }
                            }
                            if (filter == RLVCameraFilterOriginal) {
                                NSError *readError = nil;
                                NSData *data = [NSData dataWithContentsOfURL:baseMotionURL
                                                                    options:NSDataReadingUncached error:&readError];
                                if (data) {
                                    newMotionData = data;
                                } else {
                                    motionError = readError ?: [strongSelf filterErrorWithDescription:
                                        NSLocalizedString(@"asset.filter.failed", nil)];
                                }
                            } else {
                                NSError *writeError = nil;
                                NSString *outName = [NSString stringWithFormat:@"RetroLiveFilterOut-%@.mov",
                                    [[NSUUID UUID] UUIDString]];
                                NSURL *outURL = [NSURL fileURLWithPath:
                                    [NSTemporaryDirectory() stringByAppendingPathComponent:outName]];
                                [motionManager removeItemAtURL:outURL error:NULL];
                                if ([RLVVideoFilterRenderer writeFilteredMovieFromURL:baseMotionURL
                                                                               toURL:outURL
                                                                              filter:filter
                                                                               error:&writeError]) {
                                    NSError *readError = nil;
                                    NSData *data = [NSData dataWithContentsOfURL:outURL
                                                                        options:NSDataReadingUncached
                                                                          error:&readError];
                                    if (data) {
                                        newMotionData = data;
                                    } else {
                                        motionError = readError ?: [strongSelf filterErrorWithDescription:
                                            NSLocalizedString(@"asset.filter.failed", nil)];
                                    }
                                } else {
                                    motionError = writeError ?: [strongSelf filterErrorWithDescription:
                                        NSLocalizedString(@"asset.filter.failed", nil)];
                                }
                                [motionManager removeItemAtURL:outURL error:NULL];
                            }
                            dispatch_group_leave(group);
                        }
                    });
                }
                dispatch_group_wait(group, DISPATCH_TIME_FOREVER);
                if (!photoError) photoError = motionError;
                if (photoError) error = photoError;
            }
            if (error == nil && (!newPhotoData || (hasMotion && !newMotionData))) {
                error = [strongSelf filterErrorWithDescription:NSLocalizedString(@"asset.filter.failed", nil)];
            }
            NSData *snapshotPhoto = basePhotoData;
            NSURL *snapshotMotion = baseMotionURL;
            UIImage *snapshotPreview = previewBaseImage;
            dispatch_async(dispatch_get_main_queue(), ^{
                RLVAssetDetailViewController *mainSelf = weakSelf;
                if (!mainSelf) return;
                if (![mainSelf.filterBaseAssetId isEqualToString:assetId] && snapshotPhoto) {
                    [mainSelf clearFilterBaseSnapshot];
                    mainSelf.filterBaseAssetId = assetId;
                    mainSelf.filterBasePhotoData = snapshotPhoto;
                    mainSelf.filterBasePreviewImage = snapshotPreview;
                    mainSelf.filterBaseMotionURL = snapshotMotion;
                } else if ([mainSelf.filterBaseAssetId isEqualToString:assetId]) {
                    if (snapshotPreview && !mainSelf.filterBasePreviewImage) {
                        mainSelf.filterBasePreviewImage = snapshotPreview;
                    }
                    if (snapshotMotion && !mainSelf.filterBaseMotionURL) {
                        mainSelf.filterBaseMotionURL = snapshotMotion;
                    }
                }
                if (error) {
                    [mainSelf finishFilterApplyWithAsset:nil filter:filter error:error];
                    return;
                }
                [[RLVAssetStore sharedStore] updateAsset:asset
                                           withPhotoData:newPhotoData
                                              motionData:newMotionData
                                              completion:^(RLVAsset *updated, NSError *storeError) {
                    [mainSelf finishFilterApplyWithAsset:updated filter:filter error:storeError];
                }];
            });
        }
    });
}

- (void)finishFilterApplyWithAsset:(RLVAsset *)updatedAsset
                            filter:(RLVCameraFilter)filter
                             error:(NSError *)error
{
    self.applyingFilter = NO;
    BOOL restorePreview = self.filterPreviewShown;
    self.filterPreviewShown = NO;
    RLVCameraFilter nextFilter = self.pendingFilter;
    BOOL hasNextFilter = self.hasPendingFilter;
    self.hasPendingFilter = NO;
    [self.filterSpinner stopAnimating];
    self.toolbar.userInteractionEnabled = YES;
    self.liveBadge.enabled = YES;
    self.navigationItem.rightBarButtonItem.enabled = YES;
    self.currentPage.userInteractionEnabled = YES;
    if (!updatedAsset) {
        [self updateFilterControl];
        if (restorePreview) {
            [self reloadPagingImages];
            [self refreshStillPresentationForCurrentAsset];
        }
        self.pagingScrollView.scrollEnabled = [self.assets count] > 1 && ![self.currentPage isZoomed];
        if ([self.asset hasMotion]) [self preparePlayer];
        if (error) NSLog(@"RetroLive: filter adjustment failed: %@", error);
        UIAlertView *alert = [[UIAlertView alloc]
            initWithTitle:NSLocalizedString(@"asset.filter.failed", nil)
                  message:nil
                 delegate:nil
        cancelButtonTitle:NSLocalizedString(@"common.ok", nil)
        otherButtonTitles:nil];
        [alert show];
        return;
    }
    NSMutableArray *updatedAssets = [self.assets mutableCopy];
    if (self.selectedIndex < [updatedAssets count]) {
        [updatedAssets replaceObjectAtIndex:self.selectedIndex withObject:updatedAsset];
    }
    self.assets = updatedAssets;
    self.asset = updatedAsset;
    self.detailFilter = filter;
    self.didAutoPlay = NO;
    self.playbackRequested = NO;
    self.jpegPresentationImage = nil;
    self.keyFrameImage = nil;
    self.keyFrameGeneration++;
    [self.previewCache removeAllObjects];
    [self updateFilterControl];
    [self reloadPagingImages];
    [self updatePreviewChromeVisibility];
    if (hasNextFilter && nextFilter != filter && self.filterChooserVisible &&
        self.selectedIndex != NSNotFound) {
        [self.filterChooserView setSelectedFilter:nextFilter];
        self.pagingScrollView.scrollEnabled = NO;
        __weak RLVAssetDetailViewController *weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            RLVAssetDetailViewController *strongSelf = weakSelf;
            if (!strongSelf || !strongSelf.filterChooserVisible ||
                strongSelf.applyingFilter || !strongSelf.asset) return;
            [strongSelf applyDetailFilter:nextFilter];
        });
        return;
    }
    [self preparePlayer];
    if ([self.asset hasMotion] && self.playbackMode != RLVLivePlaybackModeStill) {
        [self loadKeyFrameImageForAsset:self.asset];
    }
    [self startAutomaticPlaybackIfNeeded];
}

- (void)zoomingImagePageDidBeginInteraction:(RLVZoomingImagePage *)page
{
    if (page != self.currentPage) return;
    [self pausePlaybackForInteraction];
}

- (void)pausePlaybackForInteraction
{
    // Once a stationary press has been recognized it owns playback until
    // release. Incidental scroll-view callbacks must not turn that press into
    // a pause; a drag that begins before recognition still wins normally.
    if (self.livePressActive) return;
    if (self.interactionResumeIntent == RLVPlaybackIntentNone &&
        (self.playbackRequested || fabs(self.player.rate) > 0.01)) {
        self.interactionResumeIntent = self.playerLayerCanBeShown && !self.playbackEndTransitionPending
            ? RLVPlaybackIntentResume : RLVPlaybackIntentFromBeginning;
    }
    if (self.interactionResumeIntent == RLVPlaybackIntentNone) return;
    self.playbackGeneration++;
    self.playbackIntent = RLVPlaybackIntentNone;
    self.playbackRequested = NO;
    self.playbackEndTransitionPending = NO;
    [self.player cancelPendingPrerolls];
    [self.player pause];
    [self updatePlayerLayerVisibility];
    [self setBadgeActive:NO];
}

- (void)zoomingImagePageDidEndInteraction:(RLVZoomingImagePage *)page
{
    if (page != self.currentPage || !self.view.window || self.navigationController.topViewController != self ||
        [UIApplication sharedApplication].applicationState != UIApplicationStateActive) return;
    self.pagingScrollView.scrollEnabled = [self.assets count] > 1 && ![page isZoomed];
    [self resumePlaybackAfterInteractionIfNeeded];
}

- (void)resumePlaybackAfterInteractionIfNeeded
{
    RLVPlaybackIntent resumeIntent = self.interactionResumeIntent;
    self.interactionResumeIntent = RLVPlaybackIntentNone;
    if (resumeIntent == RLVPlaybackIntentNone) return;
    self.playbackGeneration++;
    self.playbackRequested = YES;
    self.playbackIntent = resumeIntent;
    if (resumeIntent == RLVPlaybackIntentFromBeginning) {
        self.playerLayerCanBeShown = NO;
        self.playingBackward = NO;
    }
    [self processPlaybackIntentIfReady];
    [self setBadgeActive:YES];
}

- (void)zoomingImagePageDidChangeZoom:(RLVZoomingImagePage *)page
{
    if (page != self.currentPage) return;
    BOOL interacting = page.scrollView.zooming || page.scrollView.dragging || page.scrollView.decelerating;
    self.pagingScrollView.scrollEnabled = [self.assets count] > 1 && ![page isZoomed] && !interacting;
}

- (void)zoomingImagePageDidLayout:(RLVZoomingImagePage *)page
{
    if (page != self.currentPage || !self.playerLayer) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.playerLayer.frame = page.imageView.bounds;
    [CATransaction commit];
}

- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView
{
    if (scrollView != self.pagingScrollView) return;
    [self pausePlaybackForInteraction];
}

- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView
{
    if (scrollView == self.pagingScrollView) [self settlePagingScrollView];
}

- (void)scrollViewDidEndDragging:(UIScrollView *)scrollView willDecelerate:(BOOL)decelerate
{
    if (scrollView == self.pagingScrollView && !decelerate) [self settlePagingScrollView];
}

- (BOOL)hasPreviousAsset
{
    return self.selectedIndex != NSNotFound && self.selectedIndex > 0;
}

- (BOOL)hasNextAsset
{
    return self.selectedIndex != NSNotFound && self.selectedIndex + 1 < [self.assets count];
}

- (void)updatePagingGeometry
{
    // Only existing neighbors occupy content width. At the first and last
    // asset the missing side sits outside the scrollable range, so an edge
    // drag gets native scroll-view resistance instead of an empty page.
    CGFloat width = CGRectGetWidth(self.pagingScrollView.bounds);
    CGFloat height = CGRectGetHeight(self.pagingScrollView.bounds);
    if (width <= 0.0) return;
    BOOL hasPrevious = [self hasPreviousAsset];
    BOOL hasNext = [self hasNextAsset];
    NSUInteger pageCount = 1 + (hasPrevious ? 1 : 0) + (hasNext ? 1 : 0);
    self.pagingScrollView.contentSize = CGSizeMake(width * pageCount, height);
    CGFloat currentX = hasPrevious ? width : 0.0;
    self.previousPage.frame = CGRectMake(0.0, 0.0, width, height);
    self.currentPage.frame = CGRectMake(currentX, 0.0, width, height);
    self.nextPage.frame = CGRectMake(currentX + width, 0.0, width, height);
    if (!self.pagingScrollView.dragging && !self.pagingScrollView.decelerating) {
        self.pagingScrollView.contentOffset = CGPointMake(currentX, 0.0);
    }
}

- (void)settlePagingScrollView
{
    CGFloat width = CGRectGetWidth(self.pagingScrollView.bounds);
    if (width <= 0.0) return;
    NSInteger page = (NSInteger)floor((self.pagingScrollView.contentOffset.x + width * 0.5) / width);
    NSInteger settledPage = [self hasPreviousAsset] ? 1 : 0;
    NSInteger direction = page - settledPage;
    BOOL canMoveBackward = direction < 0 && [self hasPreviousAsset];
    BOOL canMoveForward = direction > 0 && [self hasNextAsset];
    if (canMoveBackward || canMoveForward) {
        self.selectedIndex = (NSUInteger)((NSInteger)self.selectedIndex + direction);
        [self displaySelectedAsset];
        return;
    }
    self.pagingScrollView.contentOffset = CGPointMake(CGRectGetMinX(self.currentPage.frame), 0.0);
    if ([self.asset hasMotion] && !self.player) [self preparePlayer];
    [self resumePlaybackAfterInteractionIfNeeded];
    if (!self.playbackRequested) [self startAutomaticPlaybackIfNeeded];
}

- (void)displaySelectedAsset
{
    if (self.selectedIndex == NSNotFound || self.selectedIndex >= [self.assets count]) return;
    [self tearDownPlayer];
    [self setFilterChooserVisible:NO animated:NO];
    self.filterPreviewShown = NO;
    self.hasPendingFilter = NO;
    [self clearFilterBaseSnapshot];
    self.detailFilter = RLVCameraFilterOriginal;
    self.asset = [self.assets objectAtIndex:self.selectedIndex];
    [self updateToolbarItems];
    self.playbackMode = [self savedPlaybackMode];
    self.didAutoPlay = NO;
    self.suppressNextAutomaticPlayback = NO;
    self.jpegPresentationImage = nil;
    self.keyFrameImage = nil;
    self.keyFrameGeneration++;

    [self updateFilterControl];
    [self reloadPagingImages];
    [self updatePreviewChromeVisibility];
    if ([self.asset hasMotion] && !self.player) [self preparePlayer];
    if ([self.asset hasMotion] && self.playbackMode != RLVLivePlaybackModeStill) {
        [self loadKeyFrameImageForAsset:self.asset];
    }
    [self updatePlaybackModeUI];
    [self.view setNeedsLayout];
    if (self.view.window && self.navigationController.topViewController == self) {
        [self startAutomaticPlaybackIfNeeded];
    }
}

- (void)finishViewing:(id)sender
{
    (void)sender;
    [self setFullScreenPreview:NO animated:NO];
    [self clearFilterBaseSnapshot];
    if (self.delegate) [self.delegate assetDetailViewControllerDidRequestClose:self];
    else [self.navigationController popToRootViewControllerAnimated:YES];
}

- (void)sharePhoto:(id)sender
{
    (void)sender;
    if (!self.asset.photoURL) return;
    UIActivityViewController *activity = [[UIActivityViewController alloc]
        initWithActivityItems:[NSArray arrayWithObject:self.asset.photoURL] applicationActivities:nil];
    [self presentViewController:activity animated:YES completion:nil];
}

- (void)toggleMetadata:(id)sender
{
    (void)sender;
    if (self.metadataVisible) {
        self.metadataVisible = NO;
        [self.view setNeedsLayout];
        [UIView animateWithDuration:0.2 animations:^{
            [self.view layoutIfNeeded];
        } completion:^(BOOL finished) {
            (void)finished;
            [self updatePreviewChromeVisibility];
        }];
        return;
    }
    if (self.filterChooserVisible) {
        [self setFilterChooserVisible:NO animated:YES];
    }
    self.metadataVisible = YES;
    [self updatePreviewChromeVisibility];
    [self.view setNeedsLayout];
    [UIView animateWithDuration:0.2 animations:^{
        [self.view layoutIfNeeded];
    }];
}

- (void)assetInfoView:(RLVAssetInfoView *)view editCaption:(NSString *)caption forAsset:(RLVAsset *)asset
{
    self.captionEditingAsset = asset;
    UIAlertView *alert = [[UIAlertView alloc] initWithTitle:NSLocalizedString(@"asset.info.caption", nil)
        message:nil delegate:self cancelButtonTitle:NSLocalizedString(@"common.cancel", nil)
        otherButtonTitles:NSLocalizedString(@"asset.info.save_caption", nil), nil];
    alert.tag = RLVCaptionAlertTag;
    alert.alertViewStyle = UIAlertViewStylePlainTextInput;
    UITextField *field = [alert textFieldAtIndex:0];
    field.placeholder = NSLocalizedString(@"asset.info.add_caption", nil);
    field.text = caption;
    [alert show];
}

- (void)assetInfoView:(RLVAssetInfoView *)view openMapController:(UIViewController *)controller
{
    [self.navigationController pushViewController:controller animated:YES];
}

- (void)confirmDelete:(id)sender
{
    (void)sender;
    UIAlertView *alert = [[UIAlertView alloc] initWithTitle:NSLocalizedString(@"asset.delete.title", nil)
        message:NSLocalizedString(@"asset.delete.message", nil) delegate:self
        cancelButtonTitle:NSLocalizedString(@"common.cancel", nil)
        otherButtonTitles:NSLocalizedString(@"asset.delete", nil), nil];
    alert.tag = RLVDeleteConfirmationAlertTag;
    [alert show];
}

- (void)alertView:(UIAlertView *)alertView clickedButtonAtIndex:(NSInteger)buttonIndex
{
    if (alertView.tag == RLVCaptionAlertTag) {
        RLVAsset *asset = self.captionEditingAsset;
        self.captionEditingAsset = nil;
        if (buttonIndex == alertView.cancelButtonIndex || !asset) return;
        NSString *caption = [[alertView textFieldAtIndex:0].text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        NSError *error = nil;
        if ([[RLVAssetStore sharedStore] setCaption:caption forAsset:asset error:&error]) {
            [self.metadataView refreshCaption:caption forAsset:asset];
        } else {
            UIAlertView *failure = [[UIAlertView alloc] initWithTitle:NSLocalizedString(@"asset.info.caption_failed", nil)
                message:[error localizedDescription] delegate:nil cancelButtonTitle:NSLocalizedString(@"common.ok", nil)
                otherButtonTitles:nil];
            [failure show];
        }
        return;
    }
    if (alertView.tag != RLVDeleteConfirmationAlertTag || buttonIndex == alertView.cancelButtonIndex) return;
    NSError *error = nil;
    if (![[RLVAssetStore sharedStore] deleteAsset:self.asset error:&error]) {
        UIAlertView *failure = [[UIAlertView alloc] initWithTitle:NSLocalizedString(@"asset.delete.failed", nil)
            message:[error localizedDescription] delegate:nil cancelButtonTitle:NSLocalizedString(@"common.ok", nil)
            otherButtonTitles:nil];
        [failure show];
        return;
    }

    NSMutableArray *remaining = [self.assets mutableCopy];
    [remaining removeObjectAtIndex:self.selectedIndex];
    self.assets = remaining;
    if ([self.assets count] == 0) {
        [self setFullScreenPreview:NO animated:NO];
        [self.navigationController popViewControllerAnimated:YES];
        return;
    }
    if (self.selectedIndex >= [self.assets count]) self.selectedIndex = [self.assets count] - 1;
    [self displaySelectedAsset];
}

- (void)didReceiveMemoryWarning
{
    [super didReceiveMemoryWarning];
    self.imageLoadGeneration++;
    [self.imageQueue cancelAllOperations];
    [self.previewCache removeAllObjects];
    if ([self isViewLoaded] && !self.view.window) {
        [self tearDownPlayer];
        self.previousPage.imageView.image = nil;
        self.currentPage.imageView.image = nil;
        self.nextPage.imageView.image = nil;
        self.jpegPresentationImage = nil;
        self.keyFrameImage = nil;
        self.keyFrameGeneration++;
    }
}

- (RLVAsset *)assetAtIndexOffset:(NSInteger)offset
{
    if (self.selectedIndex == NSNotFound) return nil;
    NSInteger index = (NSInteger)self.selectedIndex + offset;
    if (index < 0 || index >= (NSInteger)[self.assets count]) return nil;
    return [self.assets objectAtIndex:(NSUInteger)index];
}

- (CGFloat)maximumDisplayPixelSize
{
    CGRect bounds = [[UIScreen mainScreen] bounds];
    CGFloat scale = [[UIScreen mainScreen] scale];
    CGFloat dimension = MAX(CGRectGetWidth(bounds), CGRectGetHeight(bounds)) * scale;
    return MAX(1.0, ceil(dimension));
}

- (void)configurePage:(RLVZoomingImagePage *)page
             forAsset:(RLVAsset *)asset
          loadsDetail:(BOOL)loadsDetail
{
    [page resetZoom];
    page.representedAssetId = asset.assetId;
    if (!asset) {
        [page setImage:nil preservingGeometry:NO];
        return;
    }
    NSString *assetId = asset.assetId;
    NSString *previewCacheKey = [assetId stringByAppendingString:@".preview"];
    UIImage *previewImage = [self.previewCache objectForKey:previewCacheKey];
    if (previewImage) {
        [page setImage:previewImage preservingGeometry:YES];
        if (!loadsDetail) return;
    } else {
        UIImage *placeholder = asset.thumbnailURL
            ? [UIImage imageWithContentsOfFile:[asset.thumbnailURL path]] : nil;
        placeholder = [self presentationImageFromImage:placeholder asset:asset
                                      maximumPixelSize:[self maximumDisplayPixelSize]];
        [page setImage:placeholder preservingGeometry:YES];
    }

    NSUInteger generation = self.imageLoadGeneration;
    CGFloat maximumPixelSize = loadsDetail
        ? MAX((CGFloat)asset.width, (CGFloat)asset.height) : [self maximumDisplayPixelSize];
    __weak RLVAssetDetailViewController *controller = self;
    __weak RLVZoomingImagePage *targetPage = page;
    NSBlockOperation *operation = [NSBlockOperation blockOperationWithBlock:^{
        @autoreleasepool {
            RLVAssetDetailViewController *strongController = controller;
            if (!strongController || generation != strongController.imageLoadGeneration) return;
            UIImage *image = [strongController displayImageForAsset:asset maximumPixelSize:maximumPixelSize];
            if (!image || generation != strongController.imageLoadGeneration) return;
            if (!loadsDetail) {
                CGImageRef imageRef = image.CGImage;
                NSUInteger cost = imageRef ? CGImageGetBytesPerRow(imageRef) * CGImageGetHeight(imageRef) : 0;
                [strongController.previewCache setObject:image forKey:previewCacheKey cost:cost];
            }
            [[NSOperationQueue mainQueue] addOperationWithBlock:^{
                RLVAssetDetailViewController *mainController = controller;
                RLVZoomingImagePage *mainPage = targetPage;
                if (!mainController || !mainPage || generation != mainController.imageLoadGeneration) return;
                if (![mainPage.representedAssetId isEqualToString:assetId]) return;
                if (loadsDetail && [mainController.asset.assetId isEqualToString:assetId]) {
                    mainController.jpegPresentationImage = image;
                    if (mainController.playbackMode == RLVLivePlaybackModeStill || !mainController.keyFrameImage) {
                        [mainPage setImage:image preservingGeometry:YES];
                    }
                } else {
                    [mainPage setImage:image preservingGeometry:YES];
                }
            }];
        }
    }];
    [self.imageQueue addOperation:operation];
}

- (void)reloadPagingImages
{
    self.imageLoadGeneration++;
    [self.imageQueue cancelAllOperations];
    [self updatePagingGeometry];
    [self configurePage:self.currentPage forAsset:[self assetAtIndexOffset:0] loadsDetail:YES];
    [self configurePage:self.previousPage forAsset:[self assetAtIndexOffset:-1] loadsDetail:NO];
    [self configurePage:self.nextPage forAsset:[self assetAtIndexOffset:1] loadsDetail:NO];
    self.pagingScrollView.scrollEnabled = [self.assets count] > 1;
    [self.view setNeedsLayout];
}

- (UIImage *)displayImageForAsset:(RLVAsset *)asset maximumPixelSize:(CGFloat)maximumPixelSize
{
    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)asset.photoURL, NULL);
    // Adjacent pages decode near the viewport size; the current page requests
    // the source dimension so detail zoom never inherits the preview limit.
    CGFloat decodePixelSize = ceil(maximumPixelSize * 1.5);
    NSDictionary *options = @{
        (id)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
        (id)kCGImageSourceCreateThumbnailWithTransform: @YES,
        (id)kCGImageSourceThumbnailMaxPixelSize: @(decodePixelSize)
    };
    CGImageRef decodedImage = source
        ? CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)options) : NULL;
    if (source) CFRelease(source);
    UIImage *image = decodedImage ? [UIImage imageWithCGImage:decodedImage scale:1.0 orientation:UIImageOrientationUp] : nil;
    if (decodedImage) CGImageRelease(decodedImage);
    return [self presentationImageFromImage:image asset:asset maximumPixelSize:maximumPixelSize];
}

- (UIImage *)presentationImageFromImage:(UIImage *)image
                                  asset:(RLVAsset *)asset
                       maximumPixelSize:(CGFloat)maximumPixelSize
{
    if (!image || image.size.width <= 0.0 || image.size.height <= 0.0) return nil;
    CGFloat landscapeRatio = 4.0 / 3.0;
    if ([asset.aspectRatio isEqualToString:@"1:1"]) landscapeRatio = 1.0;
    else if ([asset.aspectRatio isEqualToString:@"16:9"]) landscapeRatio = 16.0 / 9.0;
    CGRect aperture = CGRectMake(0.0, 0.0, image.size.width, image.size.height);
    // Motion metadata already applies the track's preferred transform. Its
    // display ratio is the canonical Live aperture.
    if (asset.motionWidth > 0 && asset.motionHeight > 0) {
        CGFloat motionRatio = (CGFloat)asset.motionWidth / (CGFloat)asset.motionHeight;
        CGFloat currentRatio = CGRectGetWidth(aperture) / CGRectGetHeight(aperture);
        if (currentRatio > motionRatio) {
            CGFloat width = CGRectGetHeight(aperture) * motionRatio;
            aperture.origin.x = CGRectGetMidX(aperture) - width * 0.5;
            aperture.size.width = width;
        } else {
            CGFloat height = CGRectGetWidth(aperture) / motionRatio;
            aperture.origin.y = CGRectGetMidY(aperture) - height * 0.5;
            aperture.size.height = height;
        }
    }
    CGFloat targetRatio = CGRectGetWidth(aperture) >= CGRectGetHeight(aperture)
        ? landscapeRatio : 1.0 / landscapeRatio;
    CGFloat apertureRatio = CGRectGetWidth(aperture) / CGRectGetHeight(aperture);
    if (apertureRatio > targetRatio) {
        CGFloat centerX = CGRectGetMidX(aperture);
        aperture.size.width = CGRectGetHeight(aperture) * targetRatio;
        aperture.origin.x = centerX - aperture.size.width * 0.5;
    } else {
        CGFloat centerY = CGRectGetMidY(aperture);
        aperture.size.height = CGRectGetWidth(aperture) / targetRatio;
        aperture.origin.y = centerY - aperture.size.height * 0.5;
    }
    CGFloat outputScale = MIN(1.0, maximumPixelSize / MAX(CGRectGetWidth(aperture), CGRectGetHeight(aperture)));
    CGSize outputSize = CGSizeMake(MAX(1.0, floor(CGRectGetWidth(aperture) * outputScale)),
        MAX(1.0, floor(CGRectGetHeight(aperture) * outputScale)));
    UIGraphicsBeginImageContextWithOptions(outputSize, YES, 1.0);
    CGFloat drawScale = outputSize.width / CGRectGetWidth(aperture);
    [image drawInRect:CGRectMake(-aperture.origin.x * drawScale, -aperture.origin.y * drawScale,
        image.size.width * drawScale, image.size.height * drawScale)];
    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result ?: image;
}

- (void)preparePlayer
{
    if (self.player || ![self.asset hasMotion]) return;
    self.player = [AVPlayer playerWithURL:self.asset.motionURL];
    self.player.actionAtItemEnd = AVPlayerActionAtItemEndPause;
    self.playerLayer = [AVPlayerLayer playerLayerWithPlayer:self.player];
    self.playerLayer.videoGravity = AVLayerVideoGravityResizeAspectFill;
    self.playerLayer.hidden = YES;
    self.playerLayerCanBeShown = NO;
    self.playerLayer.frame = self.currentPage.imageView.bounds;
    [self.currentPage.imageView.layer addSublayer:self.playerLayer];
    [self.playerLayer addObserver:self forKeyPath:@"readyForDisplay"
                         options:NSKeyValueObservingOptionNew context:RLVPlayerLayerReadyContext];
    [self.player.currentItem addObserver:self forKeyPath:@"status"
                                 options:NSKeyValueObservingOptionInitial | NSKeyValueObservingOptionNew
                                 context:RLVPlayerItemStatusContext];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(playerItemDidReachEnd:)
        name:AVPlayerItemDidPlayToEndTimeNotification object:self.player.currentItem];

    __weak RLVAssetDetailViewController *controller = self;
    __weak AVPlayer *observedPlayer = self.player;
    __weak AVPlayerItem *observedItem = self.player.currentItem;
    self.playbackTimeObserver = [self.player addPeriodicTimeObserverForInterval:CMTimeMake(1, 20)
        queue:dispatch_get_main_queue() usingBlock:^(CMTime time) {
            if (controller.player == observedPlayer && controller.player.currentItem == observedItem &&
                controller.playbackRequested && [controller canContinuePlayback] &&
                !controller.playbackEndTransitionPending &&
                controller.playbackMode == RLVLivePlaybackModeBounce && controller.playingBackward &&
                CMTimeGetSeconds(time) <= 0.05) {
                controller.playbackEndTransitionPending = YES;
                controller.playingBackward = NO;
                NSUInteger generation = controller.playbackGeneration;
                [observedPlayer seekToTime:kCMTimeZero completionHandler:^(BOOL finished) {
                    dispatch_async(dispatch_get_main_queue(), ^{
                        if (finished && controller.player == observedPlayer &&
                            controller.player.currentItem == observedItem &&
                            controller.playbackGeneration == generation && controller.playbackRequested &&
                            controller.playbackMode == RLVLivePlaybackModeBounce &&
                            [controller canContinuePlayback]) {
                            controller.playbackEndTransitionPending = NO;
                            [observedPlayer play];
                        }
                    });
                }];
            }
        }];
}

- (void)tearDownPlayer
{
    [self stopPlaybackAndShowStillResetPosition:NO];
    if (self.playbackTimeObserver) {
        [self.player removeTimeObserver:self.playbackTimeObserver];
        self.playbackTimeObserver = nil;
    }
    if (self.player.currentItem) {
        [[NSNotificationCenter defaultCenter] removeObserver:self name:AVPlayerItemDidPlayToEndTimeNotification
            object:self.player.currentItem];
        [self.player.currentItem removeObserver:self forKeyPath:@"status" context:RLVPlayerItemStatusContext];
    }
    if (self.playerLayer) {
        [self.playerLayer removeObserver:self forKeyPath:@"readyForDisplay" context:RLVPlayerLayerReadyContext];
    }
    [self.playerLayer removeFromSuperlayer];
    self.playerLayer = nil;
    self.player = nil;
    // AVPlayer can leave the shared audio session active after teardown; release
    // it so the capture session can reclaim the microphone when the camera returns.
    [[AVAudioSession sharedInstance] setActive:NO error:NULL];
}

- (void)startAutomaticPlaybackIfNeeded
{
    if (![self.asset hasMotion] || self.playbackRequested || !RLVLibraryAutomaticallyPlaysLivePhotos()) return;
    if (self.playbackMode == RLVLivePlaybackModeLoop || self.playbackMode == RLVLivePlaybackModeBounce) {
        [self startPlayback];
    } else if (self.playbackMode == RLVLivePlaybackModeLive && !self.didAutoPlay) {
        self.didAutoPlay = YES;
        [self startPlayback];
    }
}

- (void)startPlayback
{
    if (![self.asset hasMotion] || (self.playbackMode == RLVLivePlaybackModeStill && !self.livePressActive) ||
        !self.view.window || self.navigationController.topViewController != self ||
        [UIApplication sharedApplication].applicationState != UIApplicationStateActive) return;
    if (!self.player) [self preparePlayer];
    if (!self.player) return;
    self.interactionResumeIntent = RLVPlaybackIntentNone;
    self.playbackGeneration++;
    self.playbackRequested = YES;
    self.playerLayerCanBeShown = NO;
    self.playbackEndTransitionPending = NO;
    self.playingBackward = NO;
    self.playbackIntent = RLVPlaybackIntentFromBeginning;
    [self.player cancelPendingPrerolls];
    [self updatePlayerLayerVisibility];
    [self processPlaybackIntentIfReady];
    [self setBadgeActive:YES];
}

- (void)returnToStillPhoto
{
    [self stopPlaybackAndShowStillResetPosition:YES];
}

- (void)stopPlaybackAndShowStillResetPosition:(BOOL)resetPosition
{
    self.livePressActive = NO;
    self.interactionResumeIntent = RLVPlaybackIntentNone;
    self.playbackGeneration++;
    self.playbackIntent = RLVPlaybackIntentNone;
    self.playbackRequested = NO;
    self.playerLayerCanBeShown = NO;
    self.playbackEndTransitionPending = NO;
    [self.player cancelPendingPrerolls];
    [self.player pause];
    if (resetPosition && self.player.currentItem.status == AVPlayerItemStatusReadyToPlay) {
        [self.player seekToTime:kCMTimeZero];
    }
    self.playingBackward = NO;
    [self updatePlayerLayerVisibility];
    [self setBadgeActive:NO];
}

- (BOOL)canContinuePlayback
{
    return self.player && [self.asset hasMotion] && self.view.window &&
        self.navigationController.topViewController == self &&
        [UIApplication sharedApplication].applicationState == UIApplicationStateActive;
}

- (void)processPlaybackIntentIfReady
{
    if (!self.playbackRequested || self.playbackIntent == RLVPlaybackIntentNone || !self.player.currentItem) return;
    AVPlayerItemStatus status = self.player.currentItem.status;
    if (status == AVPlayerItemStatusUnknown) return;
    if (status == AVPlayerItemStatusFailed) {
        [self returnToStillPhoto];
        return;
    }

    RLVPlaybackIntent intent = self.playbackIntent;
    self.playbackIntent = RLVPlaybackIntentNone;
    NSUInteger generation = self.playbackGeneration;
    AVPlayer *requestedPlayer = self.player;
    if (intent == RLVPlaybackIntentResume) {
        self.playerLayerCanBeShown = YES;
        [self startPreparedPlaybackIfPossible];
        return;
    }

    __weak RLVAssetDetailViewController *controller = self;
    [requestedPlayer seekToTime:kCMTimeZero completionHandler:^(BOOL finished) {
        dispatch_async(dispatch_get_main_queue(), ^{
            RLVAssetDetailViewController *strongController = controller;
            if (!finished || !strongController || strongController.player != requestedPlayer ||
                strongController.playbackGeneration != generation || !strongController.playbackRequested) return;
            [requestedPlayer prerollAtRate:1.0 completionHandler:^(BOOL prerollFinished) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    RLVAssetDetailViewController *readyController = controller;
                    if (!prerollFinished || !readyController || readyController.player != requestedPlayer ||
                        readyController.playbackGeneration != generation || !readyController.playbackRequested) return;
                    readyController.playerLayerCanBeShown = YES;
                    [readyController startPreparedPlaybackIfPossible];
                });
            }];
        });
    }];
}

- (void)startPreparedPlaybackIfPossible
{
    if (self.playbackRequested && ![self canContinuePlayback]) {
        [self stopPlaybackAndShowStillResetPosition:NO];
        return;
    }
    if (!self.playbackRequested || self.playbackEndTransitionPending ||
        !self.playerLayerCanBeShown || !self.playerLayer.readyForDisplay) {
        [self updatePlayerLayerVisibility];
        return;
    }
    [self updatePlayerLayerVisibility];
    if (self.playingBackward) self.player.rate = -1.0;
    else [self.player play];
}

- (void)updatePlayerLayerVisibility
{
    BOOL visible = self.playbackRequested && self.playerLayerCanBeShown && self.playerLayer.readyForDisplay;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.playerLayer.hidden = !visible;
    [CATransaction commit];
}

- (void)observeValueForKeyPath:(NSString *)keyPath
                      ofObject:(id)object
                        change:(NSDictionary *)change
                       context:(void *)context
{
    (void)keyPath;
    (void)change;
    if (context == RLVPlayerItemStatusContext) {
        if (![NSThread isMainThread]) {
            __weak RLVAssetDetailViewController *controller = self;
            AVPlayerItem *observedItem = object;
            dispatch_async(dispatch_get_main_queue(), ^{
                if (observedItem != controller.player.currentItem) return;
                if (observedItem.status == AVPlayerItemStatusFailed) [controller returnToStillPhoto];
                else [controller processPlaybackIntentIfReady];
            });
            return;
        }
        if (object == self.player.currentItem) {
            if (self.player.currentItem.status == AVPlayerItemStatusFailed) [self returnToStillPhoto];
            else [self processPlaybackIntentIfReady];
        }
        return;
    }
    if (context == RLVPlayerLayerReadyContext) {
        if (![NSThread isMainThread]) {
            __weak RLVAssetDetailViewController *controller = self;
            dispatch_async(dispatch_get_main_queue(), ^{ [controller startPreparedPlaybackIfPossible]; });
            return;
        }
        if (object == self.playerLayer) [self startPreparedPlaybackIfPossible];
        return;
    }
    [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
}

- (void)livePhotoPressed:(UILongPressGestureRecognizer *)recognizer
{
    if (![self.asset hasMotion]) return;
    if (recognizer.state == UIGestureRecognizerStateBegan) {
        self.livePressActive = YES;
        [self startPlayback];
    } else if (recognizer.state == UIGestureRecognizerStateEnded ||
        recognizer.state == UIGestureRecognizerStateCancelled ||
        recognizer.state == UIGestureRecognizerStateFailed) {
        self.livePressActive = NO;
        [self returnToStillPhoto];
    }
}

- (void)playerItemDidReachEnd:(NSNotification *)notification
{
    if (![NSThread isMainThread]) {
        __weak RLVAssetDetailViewController *controller = self;
        dispatch_async(dispatch_get_main_queue(), ^{ [controller playerItemDidReachEnd:notification]; });
        return;
    }
    if (!self.playbackRequested || ![self canContinuePlayback] ||
        notification.object != self.player.currentItem ||
        self.player.currentItem.status != AVPlayerItemStatusReadyToPlay) return;
    if (self.playbackMode == RLVLivePlaybackModeLoop) {
        self.playbackEndTransitionPending = YES;
        NSUInteger generation = self.playbackGeneration;
        AVPlayer *loopPlayer = self.player;
        AVPlayerItem *loopItem = self.player.currentItem;
        __weak RLVAssetDetailViewController *controller = self;
        [loopPlayer seekToTime:kCMTimeZero completionHandler:^(BOOL finished) {
            dispatch_async(dispatch_get_main_queue(), ^{
                RLVAssetDetailViewController *strongController = controller;
                if (finished && strongController.player == loopPlayer &&
                    strongController.player.currentItem == loopItem &&
                    strongController.playbackGeneration == generation && strongController.playbackRequested &&
                    strongController.playbackMode == RLVLivePlaybackModeLoop &&
                    [strongController canContinuePlayback]) {
                    strongController.playbackEndTransitionPending = NO;
                    [loopPlayer play];
                }
            });
        }];
    } else if (self.playbackMode == RLVLivePlaybackModeBounce && self.player.currentItem.canPlayReverse) {
        self.playbackEndTransitionPending = YES;
        self.playingBackward = YES;
        NSUInteger generation = self.playbackGeneration;
        __weak RLVAssetDetailViewController *controller = self;
        AVPlayer *bouncePlayer = self.player;
        AVPlayerItem *bounceItem = self.player.currentItem;
        [bouncePlayer seekToTime:bounceItem.duration completionHandler:^(BOOL finished) {
            dispatch_async(dispatch_get_main_queue(), ^{
                RLVAssetDetailViewController *strongController = controller;
                if (finished && strongController.player == bouncePlayer &&
                    strongController.player.currentItem == bounceItem &&
                    strongController.playbackGeneration == generation && strongController.playbackRequested &&
                    strongController.playbackMode == RLVLivePlaybackModeBounce && strongController.playingBackward &&
                    [strongController canContinuePlayback]) {
                    strongController.playbackEndTransitionPending = NO;
                    bouncePlayer.rate = -1.0;
                }
            });
        }];
    } else if (self.playbackMode == RLVLivePlaybackModeBounce) {
        self.playbackMode = RLVLivePlaybackModeLive;
        [self savePlaybackMode];
        [self updatePlaybackModeUI];
        [self returnToStillPhoto];
        [self showBounceUnsupported];
    } else {
        [self returnToStillPhoto];
    }
}

- (void)applicationWillResignActive:(NSNotification *)notification
{
    (void)notification;
    [self returnToStillPhoto];
}

- (void)applicationDidBecomeActive:(NSNotification *)notification
{
    (void)notification;
    if (self.view.window && self.navigationController.topViewController == self) {
        [self startAutomaticPlaybackIfNeeded];
    }
}

- (void)cyclePlaybackMode:(id)sender
{
    (void)sender;
    RLVLivePlaybackMode nextMode = (RLVLivePlaybackMode)((self.playbackMode + 1) %
        (RLVLivePlaybackModeStill + 1));
    AVPlayerItem *item = self.player.currentItem;
    if (nextMode == RLVLivePlaybackModeBounce &&
        ((item.status == AVPlayerItemStatusReadyToPlay && !item.canPlayReverse) ||
         item.status == AVPlayerItemStatusFailed)) {
        nextMode = RLVLivePlaybackModeStill;
    }
    self.playbackMode = nextMode;
    [self savePlaybackMode];
    [self updatePlaybackModeUI];
    [self returnToStillPhoto];
    [self refreshStillPresentationForCurrentAsset];
    if (self.playbackMode != RLVLivePlaybackModeStill) [self startPlayback];
}

- (void)loadKeyFrameImageForAsset:(RLVAsset *)asset
{
    if (![asset hasMotion] || self.playbackMode == RLVLivePlaybackModeStill) return;
    NSUInteger generation = ++self.keyFrameGeneration;
    NSString *assetId = asset.assetId;
    NSTimeInterval stillTime = RLVNormalizedStillTime(asset.stillImageTimeSeconds, asset.motionDurationSeconds);
    CGFloat maximumPixelSize = MAX((CGFloat)asset.motionWidth, (CGFloat)asset.motionHeight);
    if (maximumPixelSize <= 0.0) maximumPixelSize = [self maximumDisplayPixelSize];
    __weak RLVAssetDetailViewController *controller = self;
    [RLVFramePickerViewController requestFrameImageForAsset:asset atTime:stillTime completion:^(UIImage *image) {
        RLVAssetDetailViewController *strongController = controller;
        if (!strongController || generation != strongController.keyFrameGeneration ||
            ![strongController.asset.assetId isEqualToString:assetId] || !image) return;
        UIImage *presented = [strongController presentationImageFromImage:image asset:asset
            maximumPixelSize:maximumPixelSize];
        if (!presented) return;
        strongController.keyFrameImage = presented;
        if (strongController.playbackMode != RLVLivePlaybackModeStill) {
            [strongController.currentPage setImage:presented preservingGeometry:YES];
        }
    }];
}

- (void)refreshStillPresentationForCurrentAsset
{
    if (!self.asset || ![self.asset hasMotion]) return;
    if (self.playbackMode == RLVLivePlaybackModeStill) {
        self.keyFrameGeneration++;
        if (self.jpegPresentationImage) {
            [self.currentPage setImage:self.jpegPresentationImage preservingGeometry:YES];
        }
        return;
    }
    if (self.keyFrameImage) {
        [self.currentPage setImage:self.keyFrameImage preservingGeometry:YES];
    } else {
        [self loadKeyFrameImageForAsset:self.asset];
    }
}

- (void)presentFramePicker:(id)sender
{
    (void)sender;
    if (self.applyingFilter || ![self.asset hasMotion] || self.presentedViewController) return;
    if (self.filterChooserVisible) {
        [self setFilterChooserVisible:NO animated:NO];
    }
    [self stopPlaybackAndShowStillResetPosition:YES];
    RLVAsset *asset = self.asset;
    NSString *assetId = asset.assetId;
    RLVFramePickerViewController *picker = [[RLVFramePickerViewController alloc] initWithAsset:asset];
    __weak RLVAssetDetailViewController *controller = self;
    picker.completion = ^(BOOL saved, NSTimeInterval stillTime, UIImage *frameImage) {
        RLVAssetDetailViewController *strongController = controller;
        if (!saved || !strongController || ![strongController.asset.assetId isEqualToString:assetId]) return;
        strongController.asset.stillImageTimeSeconds = stillTime;
        strongController.suppressNextAutomaticPlayback = YES;
        if (strongController.playbackMode == RLVLivePlaybackModeStill) {
            strongController.playbackMode = RLVLivePlaybackModeLive;
            [strongController savePlaybackMode];
            [strongController updatePlaybackModeUI];
        }
        strongController.keyFrameGeneration++;
        CGFloat maximumPixelSize = MAX((CGFloat)strongController.asset.motionWidth,
            (CGFloat)strongController.asset.motionHeight);
        if (maximumPixelSize <= 0.0) maximumPixelSize = [strongController maximumDisplayPixelSize];
        if (frameImage) {
            strongController.keyFrameImage = [strongController presentationImageFromImage:frameImage
                asset:strongController.asset maximumPixelSize:maximumPixelSize];
            if (strongController.keyFrameImage) {
                [strongController.currentPage setImage:strongController.keyFrameImage preservingGeometry:YES];
            }
        } else {
            strongController.keyFrameImage = nil;
        }
        if (!strongController.keyFrameImage) {
            [strongController loadKeyFrameImageForAsset:strongController.asset];
        }
    };
    UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:picker];
    navigation.navigationBar.barStyle = UIBarStyleBlack;
    navigation.modalPresentationStyle = UIModalPresentationFullScreen;
    navigation.modalTransitionStyle = UIModalTransitionStyleCrossDissolve;
    [self presentViewController:navigation animated:YES completion:nil];
}

- (void)updatePlaybackModeUI
{
    NSString *title = nil;
    switch (self.playbackMode) {
        case RLVLivePlaybackModeLoop: title = NSLocalizedString(@"asset.live.badge.loop", nil); break;
        case RLVLivePlaybackModeBounce: title = NSLocalizedString(@"asset.live.badge.bounce", nil); break;
        case RLVLivePlaybackModeStill: title = NSLocalizedString(@"asset.live.badge.still", nil); break;
        default: title = NSLocalizedString(@"asset.live.badge.live", nil); break;
    }
    NSString *displayTitle = title;
    NSMutableAttributedString *attributedTitle = [[NSMutableAttributedString alloc]
        initWithString:displayTitle attributes:@{NSFontAttributeName: self.liveBadge.titleLabel.font,
            NSForegroundColorAttributeName: [UIColor whiteColor]}];
    [self.liveBadge setAttributedTitle:attributedTitle forState:UIControlStateNormal];
    self.liveBadge.accessibilityLabel = NSLocalizedString(@"asset.live.effect.title", nil);
    self.liveBadge.accessibilityValue = title;

    self.livePressGestureRecognizer.enabled = [self.asset hasMotion];
}

- (void)setBadgeActive:(BOOL)active
{
    BOOL flatInterface = RLVUsesFlatInterfaceStyle();
    UIColor *foreground = active ? [UIColor blackColor] : [UIColor whiteColor];
    UIImage *icon = [UIImage imageNamed:@"InterfaceIcons/RLVLiveEffect"];
    [self.liveBadge setBackgroundImage:RLVLiveControlBackgroundImage(flatInterface, active)
                              forState:UIControlStateNormal];
    [self.liveBadge setTitleColor:foreground forState:UIControlStateNormal];
    NSMutableAttributedString *attributedTitle = [[self.liveBadge attributedTitleForState:UIControlStateNormal]
        mutableCopy];
    if (attributedTitle) {
        [attributedTitle addAttribute:NSForegroundColorAttributeName value:foreground
                                range:NSMakeRange(0, [attributedTitle length])];
        [self.liveBadge setAttributedTitle:attributedTitle forState:UIControlStateNormal];
    }
    [self.liveBadge setTitleShadowColor:flatInterface ? [UIColor clearColor]
                                                      : [UIColor colorWithWhite:0.0 alpha:0.75]
                               forState:UIControlStateNormal];
    [self.liveBadge setImage:RLVTintedInterfaceImage(icon, foreground) forState:UIControlStateNormal];
}

- (RLVLivePlaybackMode)savedPlaybackMode
{
    if (!self.asset) return RLVLivePlaybackModeLive;
    NSInteger mode = [[NSUserDefaults standardUserDefaults] integerForKey:[self playbackModeDefaultsKey]];
    return mode >= RLVLivePlaybackModeLive && mode <= RLVLivePlaybackModeStill ? (RLVLivePlaybackMode)mode : RLVLivePlaybackModeLive;
}

- (NSString *)playbackModeDefaultsKey
{
    return [NSString stringWithFormat:@"RLVLivePlaybackMode.%@", self.asset.assetId ?: @"unknown"];
}

- (void)savePlaybackMode
{
    [[NSUserDefaults standardUserDefaults] setInteger:self.playbackMode forKey:[self playbackModeDefaultsKey]];
}

- (void)showBounceUnsupported
{
    UIAlertView *alert = [[UIAlertView alloc] initWithTitle:NSLocalizedString(@"asset.live.bounce.unsupported.title", nil)
        message:NSLocalizedString(@"asset.live.bounce.unsupported.message", nil) delegate:nil
        cancelButtonTitle:NSLocalizedString(@"common.ok", nil) otherButtonTitles:nil];
    [alert show];
}

- (void)dealloc
{
    self.pagingScrollView.delegate = nil;
    self.previousPage.delegate = nil;
    self.currentPage.delegate = nil;
    self.nextPage.delegate = nil;
    [self clearFilterBaseSnapshot];
    [self.imageQueue cancelAllOperations];
    [self tearDownPlayer];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

@synthesize assets = _assets;
@synthesize selectedIndex = _selectedIndex;
@synthesize asset = _asset;
@synthesize pagingScrollView = _pagingScrollView;
@synthesize previousPage = _previousPage;
@synthesize currentPage = _currentPage;
@synthesize nextPage = _nextPage;
@synthesize previewCache = _previewCache;
@synthesize imageQueue = _imageQueue;
@synthesize imageLoadGeneration = _imageLoadGeneration;
@synthesize metadataView = _metadataView;
@synthesize liveBadge = _liveBadge;
@synthesize frameButton = _frameButton;
@synthesize frameItem = _frameItem;
@synthesize shareItem = _shareItem;
@synthesize infoItem = _infoItem;
@synthesize trashItem = _trashItem;
@synthesize toolbar = _toolbar;
@synthesize jpegPresentationImage = _jpegPresentationImage;
@synthesize keyFrameImage = _keyFrameImage;
@synthesize keyFrameGeneration = _keyFrameGeneration;
@synthesize suppressNextAutomaticPlayback = _suppressNextAutomaticPlayback;
@synthesize filterItem = _filterItem;
@synthesize filterButton = _filterButton;
@synthesize filterChooserView = _filterChooserView;
@synthesize filterChooserVisible = _filterChooserVisible;
@synthesize filterPreviewShown = _filterPreviewShown;
@synthesize filterSpinner = _filterSpinner;
@synthesize detailFilter = _detailFilter;
@synthesize pendingFilter = _pendingFilter;
@synthesize hasPendingFilter = _hasPendingFilter;
@synthesize applyingFilter = _applyingFilter;
@synthesize filterBaseAssetId = _filterBaseAssetId;
@synthesize filterBasePhotoData = _filterBasePhotoData;
@synthesize filterBasePreviewImage = _filterBasePreviewImage;
@synthesize filterBaseMotionURL = _filterBaseMotionURL;
@synthesize player = _player;
@synthesize playerLayer = _playerLayer;
@synthesize playbackTimeObserver = _playbackTimeObserver;
@synthesize playbackMode = _playbackMode;
@synthesize playingBackward = _playingBackward;
@synthesize didAutoPlay = _didAutoPlay;
@synthesize playbackRequested = _playbackRequested;
@synthesize playerLayerCanBeShown = _playerLayerCanBeShown;
@synthesize playbackEndTransitionPending = _playbackEndTransitionPending;
@synthesize playbackGeneration = _playbackGeneration;
@synthesize playbackIntent = _playbackIntent;
@synthesize interactionResumeIntent = _interactionResumeIntent;
@synthesize livePressGestureRecognizer = _livePressGestureRecognizer;
@synthesize fullScreenTapGestureRecognizer = _fullScreenTapGestureRecognizer;
@synthesize fullScreenPreview = _fullScreenPreview;
@synthesize metadataVisible = _metadataVisible;
@synthesize livePressActive = _livePressActive;
@synthesize delegate = _delegate;

@end
