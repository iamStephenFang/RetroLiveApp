#import "RLVRemoteAssetPreviewViewController.h"
#import "RLVLayout.h"
#import "RLVReceiveStyle.h"
#import "RLVTransferClient.h"
#import <QuartzCore/QuartzCore.h>

@interface RLVRemoteAssetPreviewViewController ()
@property (nonatomic, strong) RLVRemoteAssetSummary *summary;
@property (nonatomic, copy) NSString *dateText;
@property (nonatomic, strong) UIImage *thumbnailImage;
@property (nonatomic, assign) BOOL thumbnailFailed;
@property (nonatomic, assign) RLVRemoteAssetReceiveState state;
@property (nonatomic, assign) double progress;

@property (nonatomic, strong) UIView *imageContainerView;
@property (nonatomic, strong) UIImageView *imageView;
@property (nonatomic, strong) UIImageView *placeholderIconView;
@property (nonatomic, strong) UIActivityIndicatorView *loadingSpinner;
@property (nonatomic, strong) UILabel *unavailableLabel;
@property (nonatomic, strong) UILabel *stateBadgeLabel;

@property (nonatomic, strong) UIView *bottomPanelView;
@property (nonatomic, strong) RLVReceivePillLabel *typeBadgeLabel;
@property (nonatomic, strong) UILabel *dateLabel;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UIView *progressTrackView;
@property (nonatomic, strong) UIView *progressFillView;
@property (nonatomic, strong) UIButton *actionButton;
@end

@implementation RLVRemoteAssetPreviewViewController

- (id)initWithSummary:(RLVRemoteAssetSummary *)summary
             dateText:(NSString *)dateText
                image:(UIImage *)image
{
    self = [super init];
    if (self) {
        _summary = summary;
        _dateText = [dateText copy] ?: @"";
        _thumbnailImage = image;
        _state = RLVRemoteAssetReceiveStateAvailable;
        _progress = 0.0;
        self.title = NSLocalizedString(@"transfer.receive.preview_title", nil);
        self.hidesBottomBarWhenPushed = YES;
    }
    return self;
}

- (void)loadView
{
    UIView *root = [[UIView alloc] initWithFrame:CGRectZero];
    root.backgroundColor = [UIColor colorWithWhite:0.045 alpha:1.0];
    self.view = root;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
#if __IPHONE_OS_VERSION_MAX_ALLOWED >= 70000
    if ([self respondsToSelector:@selector(setEdgesForExtendedLayout:)]) {
        self.edgesForExtendedLayout = UIRectEdgeNone;
    }
#endif

    self.imageContainerView = [[UIView alloc] initWithFrame:CGRectZero];
    self.imageContainerView.backgroundColor = [UIColor colorWithWhite:0.10 alpha:1.0];
    self.imageContainerView.layer.cornerRadius = 10.0;
    self.imageContainerView.layer.borderWidth = 1.0;
    self.imageContainerView.layer.borderColor = [[UIColor colorWithWhite:1.0 alpha:0.06] CGColor];
    self.imageContainerView.clipsToBounds = YES;

    self.imageView = [[UIImageView alloc] initWithFrame:CGRectZero];
    self.imageView.contentMode = UIViewContentModeScaleAspectFit;
    self.imageView.backgroundColor = [UIColor clearColor];
    self.imageView.clipsToBounds = YES;

    self.placeholderIconView = [[UIImageView alloc] initWithFrame:CGRectZero];
    self.placeholderIconView.image = [RLVReceiveStyle photoPlaceholderImageWithColor:
        [UIColor colorWithWhite:1.0 alpha:0.26]];
    self.placeholderIconView.contentMode = UIViewContentModeCenter;

    self.loadingSpinner = [[UIActivityIndicatorView alloc]
        initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhite];
    self.loadingSpinner.hidesWhenStopped = YES;

    self.unavailableLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.unavailableLabel.backgroundColor = [UIColor clearColor];
    self.unavailableLabel.textColor = [RLVReceiveStyle faintInkColor];
    self.unavailableLabel.font = [UIFont systemFontOfSize:12.5];
    self.unavailableLabel.textAlignment = NSTextAlignmentCenter;
    self.unavailableLabel.text = NSLocalizedString(@"transfer.receive.preview_unavailable", nil);
    self.unavailableLabel.hidden = YES;

    self.stateBadgeLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.stateBadgeLabel.backgroundColor = [RLVReceiveStyle successColor];
    self.stateBadgeLabel.textColor = [UIColor whiteColor];
    self.stateBadgeLabel.font = [UIFont boldSystemFontOfSize:13.0];
    self.stateBadgeLabel.textAlignment = NSTextAlignmentCenter;
    self.stateBadgeLabel.layer.cornerRadius = 13.0;
    self.stateBadgeLabel.layer.borderWidth = 1.0;
    self.stateBadgeLabel.layer.borderColor = [[UIColor colorWithWhite:1.0 alpha:0.85] CGColor];
    self.stateBadgeLabel.layer.masksToBounds = YES;
    self.stateBadgeLabel.hidden = YES;

    [self.imageContainerView addSubview:self.imageView];
    [self.imageContainerView addSubview:self.placeholderIconView];
    [self.imageContainerView addSubview:self.loadingSpinner];
    [self.imageContainerView addSubview:self.unavailableLabel];
    [self.imageContainerView addSubview:self.stateBadgeLabel];

    self.bottomPanelView = [[UIView alloc] initWithFrame:CGRectZero];
    self.bottomPanelView.backgroundColor = [RLVReceiveStyle panelColor];
    self.bottomPanelView.layer.cornerRadius = 16.0;
    self.bottomPanelView.layer.borderWidth = 1.0;
    self.bottomPanelView.layer.borderColor = [[UIColor colorWithWhite:1.0 alpha:0.07] CGColor];
    self.bottomPanelView.layer.masksToBounds = YES;

    self.typeBadgeLabel = [[RLVReceivePillLabel alloc] initWithFrame:CGRectZero];
    self.typeBadgeLabel.textInsets = UIEdgeInsetsMake(3.0, 8.0, 3.0, 8.0);
    self.typeBadgeLabel.font = [UIFont boldSystemFontOfSize:11.0];
    self.typeBadgeLabel.textColor = [UIColor whiteColor];
    self.typeBadgeLabel.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.14];
    self.typeBadgeLabel.layer.cornerRadius = 6.0;
    NSString *type = self.summary.hasMotion
        ? NSLocalizedString(@"transfer.receive.asset_live", nil)
        : NSLocalizedString(@"transfer.receive.asset_photo", nil);
    self.typeBadgeLabel.text = type;

    self.dateLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.dateLabel.backgroundColor = [UIColor clearColor];
    self.dateLabel.textColor = [RLVReceiveStyle mutedInkColor];
    self.dateLabel.font = [UIFont systemFontOfSize:13.0];
    self.dateLabel.textAlignment = NSTextAlignmentRight;
    self.dateLabel.adjustsFontSizeToFitWidth = YES;
    self.dateLabel.minimumScaleFactor = 0.8;
    self.dateLabel.text = self.dateText;

    self.statusLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.statusLabel.backgroundColor = [UIColor clearColor];
    self.statusLabel.textColor = [RLVReceiveStyle mutedInkColor];
    self.statusLabel.font = [UIFont boldSystemFontOfSize:14.0];
    self.statusLabel.textAlignment = NSTextAlignmentLeft;
    self.statusLabel.numberOfLines = 2;
    self.statusLabel.hidden = YES;

    self.progressTrackView = [[UIView alloc] initWithFrame:CGRectZero];
    self.progressTrackView.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.14];
    self.progressTrackView.layer.cornerRadius = 2.0;
    self.progressTrackView.layer.masksToBounds = YES;
    self.progressTrackView.hidden = YES;

    self.progressFillView = [[UIView alloc] initWithFrame:CGRectZero];
    self.progressFillView.backgroundColor = [RLVReceiveStyle accentColor];
    [self.progressTrackView addSubview:self.progressFillView];

#if RLV_CLASSIC
    self.actionButton = [UIButton buttonWithType:UIButtonTypeCustom];
    self.actionButton.backgroundColor = [RLVReceiveStyle accentColor];
    self.actionButton.layer.cornerRadius = 12.0;
    [self.actionButton setTitleColor:[UIColor colorWithWhite:0.08 alpha:1.0]
        forState:UIControlStateNormal];
    [self.actionButton setTitleColor:[UIColor colorWithWhite:0.30 alpha:1.0]
        forState:UIControlStateHighlighted];
#else
    self.actionButton = RLVCreateMetalButton();
#endif
    self.actionButton.titleLabel.font = [UIFont boldSystemFontOfSize:17.0];
    [self.actionButton addTarget:self action:@selector(actionPressed:)
        forControlEvents:UIControlEventTouchUpInside];

    [self.bottomPanelView addSubview:self.typeBadgeLabel];
    [self.bottomPanelView addSubview:self.dateLabel];
    [self.bottomPanelView addSubview:self.statusLabel];
    [self.bottomPanelView addSubview:self.progressTrackView];
    [self.bottomPanelView addSubview:self.actionButton];

    [self.view addSubview:self.imageContainerView];
    [self.view addSubview:self.bottomPanelView];

    self.imageView.accessibilityLabel = [NSString stringWithFormat:
        NSLocalizedString(@"transfer.receive.asset_detail", nil), type, self.dateText];
    self.imageView.isAccessibilityElement = YES;
    self.imageView.accessibilityTraits = UIAccessibilityTraitImage;

    [self rebuildImageDisplay];
    [self applyStateToViews];
}

- (void)viewDidLayoutSubviews
{
    [super viewDidLayoutSubviews];
    CGRect bounds = self.view.bounds;
    CGFloat width = CGRectGetWidth(bounds);
    CGFloat height = CGRectGetHeight(bounds);
    CGFloat margin = 16.0;
    CGFloat panelWidth = MAX(0.0, width - margin * 2.0);
    CGFloat innerWidth = MAX(1.0, panelWidth - 32.0);

    CGFloat y = 16.0;
    CGSize badgeSize = [self.typeBadgeLabel sizeThatFits:CGSizeMake(innerWidth, CGFLOAT_MAX)];
    badgeSize.width = ceil(badgeSize.width);
    badgeSize.height = ceil(badgeSize.height);
    self.typeBadgeLabel.frame = CGRectMake(16.0, y + 1.0, badgeSize.width, badgeSize.height);
    CGFloat dateX = 16.0 + badgeSize.width + 10.0;
    CGFloat dateWidth = MAX(1.0, innerWidth - badgeSize.width - 10.0);
    self.dateLabel.frame = CGRectMake(dateX, y + 1.0, dateWidth, 20.0);
    y += 22.0;

    if (!self.statusLabel.hidden && [self.statusLabel.text length] > 0) {
        CGSize statusSize = [self.statusLabel sizeThatFits:CGSizeMake(innerWidth, CGFLOAT_MAX)];
        CGFloat statusHeight = ceil(statusSize.height);
        self.statusLabel.frame = CGRectMake(16.0, y + 10.0, innerWidth, statusHeight);
        y += 10.0 + statusHeight;
    } else {
        self.statusLabel.frame = CGRectZero;
    }

    if (!self.progressTrackView.hidden) {
        self.progressTrackView.frame = CGRectMake(16.0, y + 10.0, innerWidth, 4.0);
        self.progressFillView.frame = CGRectMake(0.0, 0.0,
            floor(innerWidth * [self clampedProgress]), 4.0);
        y += 10.0 + 4.0;
    } else {
        self.progressTrackView.frame = CGRectZero;
    }

    if (!self.actionButton.hidden) {
        self.actionButton.frame = CGRectMake(16.0, y + 14.0, innerWidth, 48.0);
        y += 14.0 + 48.0;
    } else {
        self.actionButton.frame = CGRectZero;
    }

    CGFloat panelHeight = y + 16.0;
    CGFloat panelY = MAX(0.0, height - panelHeight - 14.0);
    self.bottomPanelView.frame = CGRectMake(margin, panelY, panelWidth, panelHeight);

    CGFloat imageTop = 14.0;
    CGFloat imageBottom = MAX(imageTop + 60.0, panelY - 12.0);
    self.imageContainerView.frame = CGRectMake(margin, imageTop, panelWidth,
        MAX(60.0, imageBottom - imageTop));
    CGRect containerBounds = self.imageContainerView.bounds;
    self.imageView.frame = containerBounds;

    BOOL showsDetail = self.loadingSpinner.isAnimating || !self.unavailableLabel.hidden;
    CGFloat detailHeight = self.loadingSpinner.isAnimating ? 20.0 : 18.0;
    CGFloat iconSize = 48.0;
    CGFloat blockHeight = iconSize + (showsDetail ? 8.0 + detailHeight : 0.0);
    CGFloat blockTop = floor((CGRectGetHeight(containerBounds) - blockHeight) / 2.0);
    self.placeholderIconView.frame = CGRectMake(
        floor((CGRectGetWidth(containerBounds) - iconSize) / 2.0), blockTop, iconSize, iconSize);
    CGFloat detailY = blockTop + iconSize + 8.0;
    self.loadingSpinner.frame = CGRectMake(
        floor((CGRectGetWidth(containerBounds) - 20.0) / 2.0), detailY, 20.0, 20.0);
    self.unavailableLabel.frame = CGRectMake(16.0, detailY,
        MAX(1.0, CGRectGetWidth(containerBounds) - 32.0), 18.0);

    if (!self.stateBadgeLabel.hidden) {
        self.stateBadgeLabel.frame = CGRectMake(CGRectGetWidth(containerBounds) - 36.0, 10.0,
            26.0, 26.0);
    } else {
        self.stateBadgeLabel.frame = CGRectZero;
    }
}

- (double)clampedProgress
{
    double value = self.progress;
    if (value < 0.0) return 0.0;
    if (value > 1.0) return 1.0;
    return value;
}

#pragma mark - Image

- (BOOL)needsThumbnail
{
    return self.summary.hasThumbnail && !self.thumbnailImage && !self.thumbnailFailed;
}

- (void)updateThumbnail:(UIImage *)image
{
    self.thumbnailImage = image;
    self.thumbnailFailed = (image == nil);
    [self rebuildImageDisplay];
}

- (void)rebuildImageDisplay
{
    if (!self.imageContainerView) return;
    if (self.thumbnailImage) {
        self.imageView.image = self.thumbnailImage;
        self.imageView.hidden = NO;
        self.placeholderIconView.hidden = YES;
        [self.loadingSpinner stopAnimating];
        self.unavailableLabel.hidden = YES;
    } else {
        self.imageView.image = nil;
        self.imageView.hidden = YES;
        self.placeholderIconView.hidden = NO;
        if ([self needsThumbnail]) {
            [self.loadingSpinner startAnimating];
            self.unavailableLabel.hidden = YES;
        } else {
            [self.loadingSpinner stopAnimating];
            self.unavailableLabel.hidden = NO;
        }
    }
    [self.view setNeedsLayout];
}

#pragma mark - State

- (void)updateWithState:(RLVRemoteAssetReceiveState)state progress:(double)progress
{
    (void)self.view;
    self.state = state;
    self.progress = progress;
    [self applyStateToViews];
}

- (void)applyStateToViews
{
    if (!self.bottomPanelView) return;
    NSString *statusText = nil;
    NSString *actionTitle = nil;
    UIColor *statusColor = [RLVReceiveStyle mutedInkColor];
    BOOL showsAction = NO;
    BOOL showsProgress = NO;
    BOOL showsBadge = NO;
    NSString *badgeText = nil;
    UIColor *badgeColor = [RLVReceiveStyle successColor];

    switch (self.state) {
        case RLVRemoteAssetReceiveStateAvailable:
            showsAction = YES;
            actionTitle = NSLocalizedString(@"transfer.receive.action_receive", nil);
            break;
        case RLVRemoteAssetReceiveStateWaiting:
            statusText = NSLocalizedString(@"transfer.receive.status_busy", nil);
            break;
        case RLVRemoteAssetReceiveStateReceiving: {
            NSInteger percent = (NSInteger)([self clampedProgress] * 100.0);
            statusText = [NSString stringWithFormat:
                NSLocalizedString(@"transfer.receive.status_importing", nil), (int)percent];
            statusColor = [UIColor whiteColor];
            showsProgress = YES;
            break;
        }
        case RLVRemoteAssetReceiveStateSaving:
            statusText = NSLocalizedString(@"transfer.receive.status_saving", nil);
            statusColor = [UIColor whiteColor];
            break;
        case RLVRemoteAssetReceiveStateImported:
            statusText = NSLocalizedString(@"transfer.receive.status_imported", nil);
            statusColor = [RLVReceiveStyle successColor];
            showsBadge = YES;
            badgeText = @"✓";
            badgeColor = [RLVReceiveStyle successColor];
            break;
        case RLVRemoteAssetReceiveStateFailed:
            statusText = NSLocalizedString(@"transfer.receive.status_failed", nil);
            statusColor = [RLVReceiveStyle failureColor];
            showsAction = YES;
            actionTitle = NSLocalizedString(@"transfer.receive.action_retry", nil);
            showsBadge = YES;
            badgeText = @"!";
            badgeColor = [RLVReceiveStyle failureColor];
            break;
        default:
            showsAction = YES;
            actionTitle = NSLocalizedString(@"transfer.receive.action_receive", nil);
            break;
    }

    self.statusLabel.text = statusText;
    self.statusLabel.textColor = statusColor;
    self.statusLabel.hidden = ([statusText length] == 0);

    self.progressTrackView.hidden = !showsProgress;

    self.actionButton.hidden = !showsAction;
    if (showsAction && actionTitle) {
        [self.actionButton setTitle:actionTitle forState:UIControlStateNormal];
    }

    self.stateBadgeLabel.hidden = !showsBadge;
    if (showsBadge) {
        self.stateBadgeLabel.text = badgeText;
        self.stateBadgeLabel.backgroundColor = badgeColor;
    }

    [self.view setNeedsLayout];
}

- (void)actionPressed:(id)sender
{
    (void)sender;
    if (self.onReceive) self.onReceive();
}

@end
