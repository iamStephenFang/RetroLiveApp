#import "RLVRemoteDeviceViewController.h"
#import "RLVAssetStore.h"
#import "RLVLayout.h"
#import "RLVReceiveStyle.h"
#import "RLVRemoteAssetPreviewViewController.h"
#import "RLVTransferBrowser.h"
#import "RLVTransferClient.h"
#import <QuartzCore/QuartzCore.h>

static NSString * const RLVReceiveAssetCellIdentifier = @"RLVReceiveAssetCell";

static BOOL RLVReceiveIsSixDigitCode(NSString *value)
{
    if ([value length] != 6) return NO;
    for (NSUInteger index = 0; index < 6; index++) {
        unichar character = [value characterAtIndex:index];
        if (character < '0' || character > '9') return NO;
    }
    return YES;
}

#pragma mark - Asset Cell

@interface RLVRemoteAssetCell : UICollectionViewCell
- (UIImage *)thumbnailImage;
- (void)configureWithImage:(UIImage *)image hasMotion:(BOOL)hasMotion;
- (void)applyState:(RLVRemoteAssetReceiveState)state progress:(double)progress;
@end

@implementation RLVRemoteAssetCell {
    UIImageView *_imageView;
    UIImageView *_placeholderIconView;
    UIView *_dimView;
    RLVReceivePillLabel *_liveBadgeLabel;
    UILabel *_stateBadgeLabel;
    UIView *_progressTrackView;
    UIView *_progressFillView;
    UIView *_statusBarView;
    UILabel *_statusLabel;
    UIView *_highlightOverlay;
    RLVRemoteAssetReceiveState _state;
    double _progress;
}

- (id)initWithFrame:(CGRect)frame
{
    self = [super initWithFrame:frame];
    if (self) {
        self.contentView.backgroundColor = [RLVReceiveStyle cardColor];
        self.contentView.layer.cornerRadius = 2.0;
        self.contentView.clipsToBounds = YES;

        _imageView = [[UIImageView alloc] initWithFrame:CGRectZero];
        _imageView.contentMode = UIViewContentModeScaleAspectFill;
        _imageView.clipsToBounds = YES;
        _imageView.backgroundColor = [UIColor clearColor];

        _placeholderIconView = [[UIImageView alloc] initWithFrame:CGRectZero];
        _placeholderIconView.image = [RLVReceiveStyle photoPlaceholderImageWithColor:
            [UIColor colorWithWhite:1.0 alpha:0.30]];
        _placeholderIconView.contentMode = UIViewContentModeCenter;

        _dimView = [[UIView alloc] initWithFrame:CGRectZero];
        _dimView.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.4];
        _dimView.hidden = YES;

        _liveBadgeLabel = [[RLVReceivePillLabel alloc] initWithFrame:CGRectZero];
        _liveBadgeLabel.textInsets = UIEdgeInsetsMake(2.0, 5.0, 2.0, 5.0);
        _liveBadgeLabel.font = [UIFont boldSystemFontOfSize:9.0];
        _liveBadgeLabel.textColor = [UIColor whiteColor];
        _liveBadgeLabel.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.66];
        _liveBadgeLabel.text = NSLocalizedString(@"transfer.receive.asset_live", nil);
        _liveBadgeLabel.hidden = YES;

        _stateBadgeLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _stateBadgeLabel.backgroundColor = [RLVReceiveStyle successColor];
        _stateBadgeLabel.textColor = [UIColor whiteColor];
        _stateBadgeLabel.font = [UIFont boldSystemFontOfSize:12.0];
        _stateBadgeLabel.textAlignment = NSTextAlignmentCenter;
        _stateBadgeLabel.layer.cornerRadius = 11.0;
        _stateBadgeLabel.layer.borderWidth = 1.0;
        _stateBadgeLabel.layer.borderColor = [[UIColor colorWithWhite:1.0 alpha:0.85] CGColor];
        _stateBadgeLabel.layer.masksToBounds = YES;
        _stateBadgeLabel.hidden = YES;

        _progressTrackView = [[UIView alloc] initWithFrame:CGRectZero];
        _progressTrackView.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.26];
        _progressTrackView.hidden = YES;
        _progressFillView = [[UIView alloc] initWithFrame:CGRectZero];
        _progressFillView.backgroundColor = [RLVReceiveStyle accentColor];
        [_progressTrackView addSubview:_progressFillView];

        _statusBarView = [[UIView alloc] initWithFrame:CGRectZero];
        _statusBarView.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.72];
        _statusBarView.hidden = YES;
        _statusLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _statusLabel.backgroundColor = [UIColor clearColor];
        _statusLabel.textColor = [UIColor whiteColor];
        _statusLabel.font = [UIFont boldSystemFontOfSize:10.0];
        _statusLabel.textAlignment = NSTextAlignmentCenter;
        _statusLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        _statusLabel.adjustsFontSizeToFitWidth = YES;
        _statusLabel.minimumScaleFactor = 0.72;
        [_statusBarView addSubview:_statusLabel];

        _highlightOverlay = [[UIView alloc] initWithFrame:CGRectZero];
        _highlightOverlay.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.22];
        _highlightOverlay.hidden = YES;

        [self.contentView addSubview:_imageView];
        [self.contentView addSubview:_placeholderIconView];
        [self.contentView addSubview:_dimView];
        [self.contentView addSubview:_liveBadgeLabel];
        [self.contentView addSubview:_stateBadgeLabel];
        [self.contentView addSubview:_progressTrackView];
        [self.contentView addSubview:_statusBarView];
        [self.contentView addSubview:_highlightOverlay];

        self.isAccessibilityElement = YES;
        self.accessibilityTraits = UIAccessibilityTraitButton;
    }
    return self;
}

- (void)prepareForReuse
{
    [super prepareForReuse];
    _imageView.image = nil;
    _imageView.hidden = YES;
    _placeholderIconView.hidden = NO;
    _state = RLVRemoteAssetReceiveStateAvailable;
    _progress = 0.0;
    _liveBadgeLabel.hidden = YES;
    _dimView.hidden = YES;
    _stateBadgeLabel.hidden = YES;
    _statusBarView.hidden = YES;
    _statusLabel.text = @"";
    _progressTrackView.hidden = YES;
    _highlightOverlay.hidden = YES;
}

- (UIImage *)thumbnailImage
{
    return _imageView.image;
}

- (void)configureWithImage:(UIImage *)image hasMotion:(BOOL)hasMotion
{
    _imageView.image = image;
    _imageView.hidden = (image == nil);
    _placeholderIconView.hidden = (image != nil);
    _liveBadgeLabel.hidden = !hasMotion;
    [self setNeedsLayout];
}

- (void)applyState:(RLVRemoteAssetReceiveState)state progress:(double)progress
{
    _state = state;
    _progress = progress;
    NSInteger percent = (NSInteger)(MAX(0.0, MIN(1.0, progress)) * 100.0);
    NSString *statusText = nil;
    NSString *badgeText = nil;
    UIColor *badgeColor = nil;
    BOOL showsDim = NO;
    CGFloat dimAlpha = 0.0;

    switch (state) {
        case RLVRemoteAssetReceiveStateReceiving:
            statusText = [NSString stringWithFormat:
                NSLocalizedString(@"transfer.receive.status_importing", nil), (int)percent];
            showsDim = YES;
            dimAlpha = 0.56;
            break;
        case RLVRemoteAssetReceiveStateSaving:
            statusText = NSLocalizedString(@"transfer.receive.badge_saving", nil);
            showsDim = YES;
            dimAlpha = 0.56;
            break;
        case RLVRemoteAssetReceiveStateImported:
            statusText = NSLocalizedString(@"transfer.receive.status_imported", nil);
            showsDim = YES;
            dimAlpha = 0.38;
            badgeText = @"✓";
            badgeColor = [RLVReceiveStyle successColor];
            break;
        case RLVRemoteAssetReceiveStateFailed:
            statusText = NSLocalizedString(@"transfer.receive.status_failed", nil);
            badgeText = @"!";
            badgeColor = [RLVReceiveStyle failureColor];
            break;
        default:
            break;
    }

    _dimView.hidden = !showsDim;
    _dimView.backgroundColor = [UIColor colorWithWhite:0.0 alpha:dimAlpha];

    _stateBadgeLabel.hidden = (badgeText == nil);
    if (badgeText) {
        _stateBadgeLabel.text = badgeText;
        _stateBadgeLabel.backgroundColor = badgeColor;
    }

    _statusBarView.hidden = (statusText == nil);
    _statusLabel.text = statusText ?: @"";
    _progressTrackView.hidden = (state != RLVRemoteAssetReceiveStateReceiving);
    [self setNeedsLayout];
}

- (void)layoutSubviews
{
    [super layoutSubviews];
    CGRect bounds = self.contentView.bounds;
    CGFloat width = CGRectGetWidth(bounds);
    CGFloat height = CGRectGetHeight(bounds);

    _imageView.frame = bounds;
    _placeholderIconView.frame = CGRectMake(floor((width - 30.0) / 2.0),
        floor((height - 30.0) / 2.0), 30.0, 30.0);
    _dimView.frame = bounds;

    if (!_liveBadgeLabel.hidden) {
        CGSize pillSize = [_liveBadgeLabel sizeThatFits:CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX)];
        _liveBadgeLabel.frame = CGRectMake(6.0, 6.0, ceil(pillSize.width), ceil(pillSize.height));
    } else {
        _liveBadgeLabel.frame = CGRectZero;
    }
    if (!_stateBadgeLabel.hidden) {
        _stateBadgeLabel.frame = CGRectMake(width - 28.0, 6.0, 22.0, 22.0);
    } else {
        _stateBadgeLabel.frame = CGRectZero;
    }

    CGFloat progressHeight = _progressTrackView.hidden ? 0.0 : 2.0;
    CGFloat statusHeight = _statusBarView.hidden ? 0.0 : 22.0;
    _progressTrackView.frame = CGRectMake(0.0, height - progressHeight, width, progressHeight);
    double ratio = MAX(0.0, MIN(1.0, _progress));
    _progressFillView.frame = CGRectMake(0.0, 0.0, floor(width * ratio), progressHeight);
    _statusBarView.frame = CGRectMake(0.0, height - progressHeight - statusHeight,
        width, statusHeight);
    _statusLabel.frame = CGRectInset(_statusBarView.bounds, 3.0, 0.0);
    _highlightOverlay.frame = bounds;
}

- (void)setHighlighted:(BOOL)highlighted
{
    [super setHighlighted:highlighted];
    _highlightOverlay.hidden = !highlighted;
}

@end

#pragma mark - Remote Device Controller

@interface RLVRemoteDeviceViewController () <UICollectionViewDataSource, UICollectionViewDelegate,
    UITextFieldDelegate>
@property (nonatomic, strong) RLVDiscoveredCamera *camera;
@property (nonatomic, strong) RLVTransferClient *client;
@property (nonatomic, strong) RLVRemoteDeviceInfo *deviceInfo;
@property (nonatomic, strong) NSArray *summaries;
@property (nonatomic, strong) NSMutableDictionary *assetIndexById;
@property (nonatomic, strong) NSMutableSet *localAssetIds;
@property (nonatomic, strong) NSMutableSet *failedAssetIds;
@property (nonatomic, copy) NSString *importingAssetId;
@property (nonatomic, assign) double importProgress;
@property (nonatomic, assign) BOOL savingAsset;
@property (nonatomic, strong) NSDateFormatter *dateFormatter;
@property (nonatomic, strong) NSURL *sessionDirectoryURL;
@property (nonatomic, assign) BOOL connecting;
@property (nonatomic, assign) BOOL statusIsError;

@property (nonatomic, strong) UIScrollView *pairingScrollView;
@property (nonatomic, strong) UIView *pairingCardView;
@property (nonatomic, strong) UILabel *pairingTitleLabel;
@property (nonatomic, strong) UILabel *hintLabel;
@property (nonatomic, strong) UIView *codeContainerView;
@property (nonatomic, strong) UILabel *codePlaceholderLabel;
@property (nonatomic, strong) UITextField *codeField;
@property (nonatomic, strong) UIButton *connectButton;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@property (nonatomic, strong) UILabel *statusLabel;

@property (nonatomic, strong) UIView *listContainerView;
@property (nonatomic, strong) UIView *listHeaderView;
@property (nonatomic, strong) UILabel *deviceSummaryLabel;
@property (nonatomic, assign) NSUInteger importedCount;
@property (nonatomic, strong) UILabel *importedCountLabel;
@property (nonatomic, strong) UIView *progressTrackView;
@property (nonatomic, strong) UIView *progressFillView;
@property (nonatomic, strong) UILabel *assetsHintLabel;
@property (nonatomic, strong) UICollectionView *collectionView;
@property (nonatomic, strong) UICollectionViewFlowLayout *flowLayout;
@property (nonatomic, strong) UILabel *emptyAssetsLabel;

@property (nonatomic, weak) RLVRemoteAssetPreviewViewController *previewController;
@property (nonatomic, copy) NSString *previewAssetId;

@property (nonatomic, strong) NSCache *thumbnailCache;
@property (nonatomic, strong) NSMutableSet *thumbnailFailedIds;
@property (nonatomic, assign) BOOL thumbnailRequestInFlight;
@property (nonatomic, assign) NSUInteger thumbnailGeneration;
@end

@implementation RLVRemoteDeviceViewController

- (id)initWithCamera:(RLVDiscoveredCamera *)camera
{
    self = [super init];
    if (self) {
        _camera = camera;
        _client = [[RLVTransferClient alloc] initWithHost:camera.host port:camera.port];
        _summaries = [NSArray array];
        _assetIndexById = [NSMutableDictionary dictionary];
        _localAssetIds = [NSMutableSet set];
        _failedAssetIds = [NSMutableSet set];
        _thumbnailCache = [[NSCache alloc] init];
        _thumbnailCache.totalCostLimit = 24 * 1024 * 1024;
        _thumbnailCache.countLimit = 160;
        _thumbnailFailedIds = [NSMutableSet set];
        self.title = camera.name;
        self.hidesBottomBarWhenPushed = YES;
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
#if __IPHONE_OS_VERSION_MAX_ALLOWED >= 70000
    if ([self respondsToSelector:@selector(setEdgesForExtendedLayout:)]) {
        self.edgesForExtendedLayout = UIRectEdgeNone;
    }
#endif
    self.view.backgroundColor = [RLVReceiveStyle canvasColor];

    [self buildPairingView];
    [self buildListContainerView];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(storeDidChange:)
        name:RLVAssetStoreDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboardWillShow:)
        name:UIKeyboardWillShowNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboardWillHide:)
        name:UIKeyboardWillHideNotification object:nil];
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    if (_sessionDirectoryURL) {
        [[NSFileManager defaultManager] removeItemAtURL:_sessionDirectoryURL error:NULL];
    }
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    if (self.listContainerView.hidden) return;
    [self reloadLocalAssetIds];
    [self refreshHeaderDisplayAnimated:NO];
    for (NSIndexPath *indexPath in [self.collectionView indexPathsForVisibleItems]) {
        if (indexPath.item >= (NSInteger)[self.summaries count]) continue;
        RLVRemoteAssetCell *cell = (RLVRemoteAssetCell *)
            [self.collectionView cellForItemAtIndexPath:indexPath];
        if (cell) {
            [self configureCell:cell
                forSummary:[self.summaries objectAtIndex:indexPath.item]];
        }
    }
    [self refreshPreviewIfNeeded];
}

- (void)viewDidAppear:(BOOL)animated
{
    [super viewDidAppear:animated];
    self.previewController = nil;
    self.previewAssetId = nil;
    [self startNextThumbnailRequestIfNeeded];
    if (!self.pairingScrollView.hidden && !self.connecting && self.codeField.enabled) {
        [self.codeField becomeFirstResponder];
    }
}

- (void)viewDidLayoutSubviews
{
    [super viewDidLayoutSubviews];
    self.pairingScrollView.frame = self.view.bounds;
    self.listContainerView.frame = self.view.bounds;
    if (!self.pairingScrollView.hidden) [self layoutPairingContent];
    if (!self.listContainerView.hidden) [self layoutListContent];
}

- (void)didReceiveMemoryWarning
{
    [super didReceiveMemoryWarning];
    [self.thumbnailCache removeAllObjects];
}

- (NSURL *)sessionDirectoryURL
{
    if (!_sessionDirectoryURL) {
        NSString *name = [NSString stringWithFormat:@"RetroLiveReceive-%@", [[NSUUID UUID] UUIDString]];
        _sessionDirectoryURL = [NSURL fileURLWithPath:
            [NSTemporaryDirectory() stringByAppendingPathComponent:name] isDirectory:YES];
        [[NSFileManager defaultManager] createDirectoryAtURL:_sessionDirectoryURL
            withIntermediateDirectories:YES attributes:nil error:NULL];
    }
    return _sessionDirectoryURL;
}

#pragma mark - Pairing UI

- (void)buildPairingView
{
    self.pairingScrollView = [[UIScrollView alloc] initWithFrame:CGRectZero];
    self.pairingScrollView.backgroundColor = [UIColor clearColor];
    self.pairingScrollView.alwaysBounceVertical = NO;
    self.pairingScrollView.showsVerticalScrollIndicator = YES;
    [self.view addSubview:self.pairingScrollView];

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self
        action:@selector(backgroundTapped:)];
    tap.cancelsTouchesInView = NO;
    [self.pairingScrollView addGestureRecognizer:tap];

    self.pairingCardView = [[UIView alloc] initWithFrame:CGRectZero];
    self.pairingCardView.backgroundColor = [RLVReceiveStyle cardColor];
    self.pairingCardView.layer.cornerRadius = 16.0;
    self.pairingCardView.layer.borderWidth = 1.0;
    self.pairingCardView.layer.borderColor = [[UIColor colorWithWhite:1.0 alpha:0.07] CGColor];
    self.pairingCardView.layer.shadowColor = [[UIColor blackColor] CGColor];
    self.pairingCardView.layer.shadowOpacity = 0.35;
    self.pairingCardView.layer.shadowOffset = CGSizeMake(0.0, 6.0);
    self.pairingCardView.layer.shadowRadius = 16.0;
    [self.pairingScrollView addSubview:self.pairingCardView];

    self.pairingTitleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.pairingTitleLabel.backgroundColor = [UIColor clearColor];
    self.pairingTitleLabel.textColor = [UIColor whiteColor];
    self.pairingTitleLabel.font = [UIFont boldSystemFontOfSize:22.0];
    self.pairingTitleLabel.textAlignment = NSTextAlignmentCenter;
    self.pairingTitleLabel.numberOfLines = 0;
    self.pairingTitleLabel.text = NSLocalizedString(@"transfer.receive.pairing_title", nil);

    self.hintLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.hintLabel.backgroundColor = [UIColor clearColor];
    self.hintLabel.textColor = [RLVReceiveStyle mutedInkColor];
    self.hintLabel.font = [UIFont systemFontOfSize:14.0];
    self.hintLabel.textAlignment = NSTextAlignmentCenter;
    self.hintLabel.numberOfLines = 0;
    self.hintLabel.text = NSLocalizedString(@"transfer.receive.code_hint", nil);

    self.codeContainerView = [[UIView alloc] initWithFrame:CGRectZero];
    self.codeContainerView.backgroundColor = [RLVReceiveStyle fieldColor];
    self.codeContainerView.layer.cornerRadius = 12.0;
    self.codeContainerView.layer.borderWidth = 1.5;
    self.codeContainerView.layer.borderColor = [[UIColor colorWithWhite:1.0 alpha:0.12] CGColor];

    self.codePlaceholderLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.codePlaceholderLabel.backgroundColor = [UIColor clearColor];
    self.codePlaceholderLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.38];
    self.codePlaceholderLabel.font = [UIFont systemFontOfSize:16.0];
    self.codePlaceholderLabel.textAlignment = NSTextAlignmentCenter;
    self.codePlaceholderLabel.text = NSLocalizedString(@"transfer.receive.code_placeholder", nil);
    self.codePlaceholderLabel.userInteractionEnabled = NO;

    self.codeField = [[UITextField alloc] initWithFrame:CGRectZero];
    self.codeField.backgroundColor = [UIColor clearColor];
    self.codeField.borderStyle = UITextBorderStyleNone;
    self.codeField.textColor = [UIColor whiteColor];
    self.codeField.font = [UIFont boldSystemFontOfSize:30.0];
    self.codeField.textAlignment = NSTextAlignmentCenter;
    self.codeField.keyboardType = UIKeyboardTypeNumberPad;
    self.codeField.autocorrectionType = UITextAutocorrectionTypeNo;
    self.codeField.autocapitalizationType = UITextAutocapitalizationTypeNone;
    if ([self.codeField respondsToSelector:@selector(setSpellCheckingType:)]) {
        self.codeField.spellCheckingType = UITextSpellCheckingTypeNo;
    }
    if ([self.codeField respondsToSelector:@selector(setTintColor:)]) {
        self.codeField.tintColor = [RLVReceiveStyle accentColor];
    }
    self.codeField.accessibilityLabel = NSLocalizedString(@"transfer.receive.code_placeholder", nil);
    self.codeField.delegate = self;
    [self.codeField addTarget:self action:@selector(codeChanged:)
        forControlEvents:UIControlEventEditingChanged];
    [self.codeField addTarget:self action:@selector(codeEditingBegan:)
        forControlEvents:UIControlEventEditingDidBegin];
    [self.codeField addTarget:self action:@selector(codeEditingEnded:)
        forControlEvents:UIControlEventEditingDidEnd];

    self.codeContainerView.clipsToBounds = NO;
    self.codeField.clipsToBounds = YES;
    [self.codeContainerView addSubview:self.codePlaceholderLabel];
    [self.codeContainerView addSubview:self.codeField];

#if RLV_CLASSIC
    self.connectButton = [UIButton buttonWithType:UIButtonTypeCustom];
    self.connectButton.layer.cornerRadius = 12.0;
#else
    self.connectButton = RLVCreateMetalButton();
#endif
    self.connectButton.titleLabel.font = [UIFont boldSystemFontOfSize:17.0];
    [self.connectButton setTitle:NSLocalizedString(@"transfer.receive.connect", nil)
        forState:UIControlStateNormal];
    [self.connectButton addTarget:self action:@selector(connectPressed:)
        forControlEvents:UIControlEventTouchUpInside];
    self.connectButton.enabled = NO;

    self.spinner = [[UIActivityIndicatorView alloc]
        initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhite];
    self.spinner.hidesWhenStopped = YES;

    self.statusLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.statusLabel.backgroundColor = [UIColor clearColor];
    self.statusLabel.textColor = [RLVReceiveStyle mutedInkColor];
    self.statusLabel.font = [UIFont systemFontOfSize:13.0];
    self.statusLabel.textAlignment = NSTextAlignmentCenter;
    self.statusLabel.numberOfLines = 0;
    self.statusLabel.text = @"";
    self.statusLabel.hidden = YES;

    [self.pairingCardView addSubview:self.pairingTitleLabel];
    [self.pairingCardView addSubview:self.hintLabel];
    [self.pairingCardView addSubview:self.codeContainerView];
    [self.pairingCardView addSubview:self.connectButton];
    [self.pairingCardView addSubview:self.spinner];
    [self.pairingCardView addSubview:self.statusLabel];

    [self updateConnectButtonState];
    [self refreshCodeFieldAppearance];
}

- (void)layoutPairingContent
{
    CGFloat viewWidth = CGRectGetWidth(self.view.bounds);
    CGFloat viewHeight = CGRectGetHeight(self.view.bounds);
    CGFloat cardWidth = MIN(MAX(1.0, viewWidth - 32.0), 380.0);
    CGFloat innerWidth = MAX(1.0, cardWidth - 40.0);

    CGSize titleSize = [self.pairingTitleLabel sizeThatFits:CGSizeMake(innerWidth, CGFLOAT_MAX)];
    CGSize hintSize = [self.hintLabel sizeThatFits:CGSizeMake(innerWidth, CGFLOAT_MAX)];
    NSString *statusText = self.statusLabel.text ?: @"";
    BOOL hasStatus = ([statusText length] > 0);
    CGSize statusSize = hasStatus
        ? [self.statusLabel sizeThatFits:CGSizeMake(innerWidth, CGFLOAT_MAX)] : CGSizeZero;

    CGFloat y = 24.0;
    CGFloat titleHeight = ceil(titleSize.height);
    CGRect titleFrame = CGRectMake(20.0, y, innerWidth, titleHeight);
    y += titleHeight + 8.0;
    CGFloat hintHeight = ceil(hintSize.height);
    CGRect hintFrame = CGRectMake(20.0, y, innerWidth, hintHeight);
    y += hintHeight + 20.0;
    CGRect codeFrame = CGRectMake(20.0, y, innerWidth, 54.0);
    y += 54.0 + 12.0;
    CGRect connectFrame = CGRectMake(20.0, y, innerWidth, 48.0);
    y += 48.0 + 12.0;

    CGRect spinnerFrame = CGRectZero;
    if (self.connecting) {
        spinnerFrame = CGRectMake(floor((cardWidth - 20.0) / 2.0), y, 20.0, 20.0);
        y += 20.0 + 6.0;
    }
    CGRect statusFrame = CGRectZero;
    if (hasStatus) {
        CGFloat statusHeight = MAX(18.0, ceil(statusSize.height));
        statusFrame = CGRectMake(20.0, y, innerWidth, statusHeight);
        y += statusHeight;
    }

    CGFloat cardHeight = y + 22.0;
    CGFloat contentHeight = MAX(viewHeight, cardHeight + 32.0);
    CGFloat cardY = floor(MAX(16.0, (contentHeight - cardHeight) / 2.0));
    self.pairingCardView.frame = CGRectMake(floor((viewWidth - cardWidth) / 2.0), cardY,
        cardWidth, cardHeight);
    self.pairingScrollView.contentSize = CGSizeMake(viewWidth, contentHeight);

    self.pairingTitleLabel.frame = titleFrame;
    self.hintLabel.frame = hintFrame;
    self.codeContainerView.frame = codeFrame;
    self.codeField.frame = self.codeContainerView.bounds;
    self.codePlaceholderLabel.frame = self.codeContainerView.bounds;
    self.connectButton.frame = connectFrame;
    self.spinner.frame = spinnerFrame;
    if (hasStatus) self.statusLabel.frame = statusFrame;
    else self.statusLabel.frame = CGRectZero;
}

- (void)setStatusText:(NSString *)text isError:(BOOL)isError
{
    self.statusIsError = isError;
    self.statusLabel.text = text ?: @"";
    self.statusLabel.textColor = isError
        ? [RLVReceiveStyle failureColor]
        : [RLVReceiveStyle mutedInkColor];
    self.statusLabel.hidden = ([self.statusLabel.text length] == 0);
    [self.view setNeedsLayout];
}

- (void)refreshCodeFieldAppearance
{
    BOOL complete = RLVReceiveIsSixDigitCode(self.codeField.text);
    self.codePlaceholderLabel.hidden = ([self.codeField.text length] > 0);
    UIColor *borderColor = [UIColor colorWithWhite:1.0 alpha:0.12];
    if (self.statusIsError) {
        borderColor = [RLVReceiveStyle failureColor];
    } else if (complete) {
        borderColor = [[RLVReceiveStyle accentColor] colorWithAlphaComponent:0.85];
    } else if (self.codeField.isFirstResponder) {
        borderColor = [UIColor colorWithWhite:1.0 alpha:0.34];
    }
    self.codeContainerView.layer.borderColor = [borderColor CGColor];
}

- (void)updateConnectButtonState
{
    BOOL enabled = RLVReceiveIsSixDigitCode(self.codeField.text) && !self.connecting;
    self.connectButton.enabled = enabled;
#if RLV_CLASSIC
    self.connectButton.backgroundColor = enabled
        ? [RLVReceiveStyle accentColor]
        : [UIColor colorWithWhite:0.20 alpha:1.0];
    [self.connectButton setTitleColor:(enabled
        ? [UIColor colorWithWhite:0.08 alpha:1.0]
        : [UIColor colorWithWhite:0.55 alpha:1.0]) forState:UIControlStateNormal];
    [self.connectButton setTitleColor:[UIColor colorWithWhite:0.30 alpha:1.0]
        forState:UIControlStateHighlighted];
#endif
}

- (void)backgroundTapped:(UITapGestureRecognizer *)recognizer
{
    if (self.connecting || self.pairingScrollView.hidden) return;
    CGPoint point = [recognizer locationInView:self.pairingCardView];
    if (CGRectContainsPoint(self.codeContainerView.frame, point) ||
        CGRectContainsPoint(self.connectButton.frame, point)) return;
    [self.codeField resignFirstResponder];
}

- (BOOL)textField:(UITextField *)textField shouldChangeCharactersInRange:(NSRange)range
    replacementString:(NSString *)string
{
    for (NSUInteger index = 0; index < [string length]; index++) {
        unichar character = [string characterAtIndex:index];
        if (character < '0' || character > '9') return NO;
    }
    NSString *current = textField.text ?: @"";
    NSString *updated = [current stringByReplacingCharactersInRange:range withString:string];
    return [updated length] <= 6;
}

- (void)codeEditingBegan:(UITextField *)textField
{
    (void)textField;
    [self refreshCodeFieldAppearance];
}

- (void)codeEditingEnded:(UITextField *)textField
{
    (void)textField;
    [self refreshCodeFieldAppearance];
}

- (void)codeChanged:(UITextField *)textField
{
    NSString *digits = @"";
    for (NSUInteger index = 0; index < [textField.text length]; index++) {
        unichar character = [textField.text characterAtIndex:index];
        if (character >= '0' && character <= '9') digits = [digits stringByAppendingFormat:@"%C", character];
    }
    if ([digits length] > 6) digits = [digits substringToIndex:6];
    if (![digits isEqualToString:textField.text]) textField.text = digits;
    if (self.statusIsError) [self setStatusText:nil isError:NO];
    [self refreshCodeFieldAppearance];
    [self updateConnectButtonState];
}

- (void)connectPressed:(id)sender
{
    (void)sender;
    if (self.connecting) return;
    NSString *code = self.codeField.text ?: @"";
    if (!RLVReceiveIsSixDigitCode(code)) return;
    [self.codeField resignFirstResponder];
    self.connecting = YES;
    self.codeField.enabled = NO;
    [self updateConnectButtonState];
    [self refreshCodeFieldAppearance];
    [self setStatusText:NSLocalizedString(@"transfer.receive.status_connecting", nil)
        isError:NO];
    [self.spinner startAnimating];
    [self.view setNeedsLayout];
    NSString *clientName = [[UIDevice currentDevice] name];
    if ([clientName length] == 0) clientName = @"RetroLive";
    if ([clientName length] > 100) clientName = [clientName substringToIndex:100];
    __weak RLVRemoteDeviceViewController *weakSelf = self;
    [self.client pairWithCode:code clientName:clientName completion:^(NSError *error) {
        RLVRemoteDeviceViewController *strongSelf = weakSelf;
        if (!strongSelf) return;
        if (error) {
            [strongSelf pairingDidFailWithError:error];
            return;
        }
        [strongSelf fetchDeviceInfo];
    }];
}

- (void)pairingDidFailWithError:(NSError *)error
{
    self.connecting = NO;
    self.codeField.enabled = YES;
    [self updateConnectButtonState];
    [self.spinner stopAnimating];
    [self refreshCodeFieldAppearance];
    [self setStatusText:[error localizedDescription] isError:YES];
    [self.view setNeedsLayout];
}

- (void)fetchDeviceInfo
{
    [self setStatusText:NSLocalizedString(@"transfer.receive.status_loading", nil)
        isError:NO];
    __weak RLVRemoteDeviceViewController *weakSelf = self;
    [self.client fetchDeviceInfoWithCompletion:^(RLVRemoteDeviceInfo *deviceInfo, NSError *error) {
        RLVRemoteDeviceViewController *strongSelf = weakSelf;
        if (!strongSelf) return;
        if (error) {
            if ([error.domain isEqualToString:RLVTransferClientErrorDomain] &&
                error.code == RLVTransferClientErrorUnauthorized) {
                NSString *message = NSLocalizedString(@"transfer.receive.session_expired", nil);
                [strongSelf returnToPairingPhaseWithMessage:message
                    alertTitle:NSLocalizedString(@"transfer.receive.error_title", nil)];
            } else {
                [strongSelf pairingDidFailWithError:error];
            }
            return;
        }
        strongSelf.deviceInfo = deviceInfo;
        [strongSelf fetchAssetSummaries];
    }];
}

- (void)fetchAssetSummaries
{
    __weak RLVRemoteDeviceViewController *weakSelf = self;
    [self.client fetchAssetSummariesWithCompletion:^(NSArray *summaries, NSError *error) {
        RLVRemoteDeviceViewController *strongSelf = weakSelf;
        if (!strongSelf) return;
        if (error) {
            if ([error.domain isEqualToString:RLVTransferClientErrorDomain] &&
                error.code == RLVTransferClientErrorUnauthorized) {
                NSString *message = NSLocalizedString(@"transfer.receive.session_expired", nil);
                [strongSelf returnToPairingPhaseWithMessage:message
                    alertTitle:NSLocalizedString(@"transfer.receive.error_title", nil)];
            } else {
                [strongSelf pairingDidFailWithError:error];
            }
            return;
        }
        strongSelf.summaries = summaries ?: [NSArray array];
        [strongSelf enterAssetListPhase];
    }];
}

- (void)enterAssetListPhase
{
    self.connecting = NO;
    self.codeField.enabled = YES;
    [self.spinner stopAnimating];
    self.pairingScrollView.hidden = YES;
    self.listContainerView.hidden = NO;
    self.failedAssetIds = [NSMutableSet set];
    self.importingAssetId = nil;
    self.importProgress = 0.0;
    self.savingAsset = NO;
    [self resetThumbnailLoading];
    [self resetThumbnailCache];

    NSMutableDictionary *indexById = [NSMutableDictionary dictionary];
    for (NSUInteger index = 0; index < [self.summaries count]; index++) {
        RLVRemoteAssetSummary *summary = [self.summaries objectAtIndex:index];
        [indexById setObject:[NSNumber numberWithUnsignedInteger:index]
            forKey:summary.assetId];
    }
    self.assetIndexById = indexById;
    [self reloadLocalAssetIds];
    if (self.deviceInfo) {
        self.deviceSummaryLabel.text = [NSString stringWithFormat:
            NSLocalizedString(@"transfer.receive.device_summary", nil),
            self.deviceInfo.modelIdentifier, self.deviceInfo.systemVersion];
    } else {
        self.deviceSummaryLabel.text = @"";
    }
    BOOL empty = ([self.summaries count] == 0);
    self.collectionView.hidden = empty;
    self.emptyAssetsLabel.hidden = !empty;
    [self refreshHeaderDisplayAnimated:NO];
    [self.collectionView reloadData];
    [self.collectionView setContentOffset:CGPointZero animated:NO];
    [self.view setNeedsLayout];
}

- (void)returnToPairingPhaseWithMessage:(NSString *)message alertTitle:(NSString *)alertTitle
{
    if (self.navigationController && self.navigationController.topViewController != self) {
        [self.navigationController popToViewController:self animated:NO];
    }
    self.previewController = nil;
    self.previewAssetId = nil;
    self.connecting = NO;
    self.codeField.enabled = YES;
    self.codeField.text = @"";
    [self.spinner stopAnimating];
    self.deviceInfo = nil;
    self.summaries = [NSArray array];
    self.assetIndexById = [NSMutableDictionary dictionary];
    self.importingAssetId = nil;
    self.importProgress = 0.0;
    self.savingAsset = NO;
    [self resetThumbnailLoading];
    [self resetThumbnailCache];
    [self.collectionView reloadData];
    self.listContainerView.hidden = YES;
    self.pairingScrollView.hidden = NO;
    self.pairingScrollView.contentInset = UIEdgeInsetsZero;
    self.pairingScrollView.scrollIndicatorInsets = UIEdgeInsetsZero;
    self.pairingScrollView.contentOffset = CGPointZero;
    [self setStatusText:message isError:(alertTitle != nil)];
    [self refreshCodeFieldAppearance];
    [self updateConnectButtonState];
    [self.view setNeedsLayout];
    if (alertTitle) {
        UIAlertView *alert = [[UIAlertView alloc] initWithTitle:alertTitle message:message
            delegate:nil cancelButtonTitle:NSLocalizedString(@"common.ok", nil)
            otherButtonTitles:nil];
        [alert show];
    }
}

#pragma mark - Keyboard

- (void)keyboardWillShow:(NSNotification *)notification
{
    [self updateKeyboardInsetWithNotification:notification hiding:NO];
}

- (void)keyboardWillHide:(NSNotification *)notification
{
    [self updateKeyboardInsetWithNotification:notification hiding:YES];
}

- (void)updateKeyboardInsetWithNotification:(NSNotification *)notification hiding:(BOOL)hiding
{
    if (self.pairingScrollView.hidden) return;
    NSDictionary *info = [notification userInfo];
    NSTimeInterval duration = info
        ? [[info objectForKey:UIKeyboardAnimationDurationUserInfoKey] doubleValue] : 0.25;
    UIViewAnimationCurve curve = info
        ? [[info objectForKey:UIKeyboardAnimationCurveUserInfoKey] integerValue]
        : UIViewAnimationCurveEaseInOut;
    CGFloat overlap = 0.0;
    if (!hiding) {
        CGRect keyboardFrame = [[info objectForKey:UIKeyboardFrameEndUserInfoKey] CGRectValue];
        keyboardFrame = [self.view convertRect:keyboardFrame fromView:nil];
        overlap = MAX(0.0, CGRectGetMaxY(self.view.bounds) - CGRectGetMinY(keyboardFrame));
    }
    UIEdgeInsets insets = UIEdgeInsetsMake(0.0, 0.0, overlap, 0.0);
    __weak RLVRemoteDeviceViewController *weakSelf = self;
    void (^animations)(void) = ^{
        RLVRemoteDeviceViewController *strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf.pairingScrollView.contentInset = insets;
        strongSelf.pairingScrollView.scrollIndicatorInsets = insets;
        if (hiding) strongSelf.pairingScrollView.contentOffset = CGPointZero;
    };
    void (^completion)(BOOL) = ^(BOOL finished) {
        (void)finished;
        RLVRemoteDeviceViewController *strongSelf = weakSelf;
        if (!strongSelf || hiding) return;
        [strongSelf scrollConnectButtonIntoViewAnimated:YES];
    };
    if (duration > 0.0) {
        UIViewAnimationOptions options =
            (UIViewAnimationOptions)(curve << 16) | UIViewAnimationOptionBeginFromCurrentState;
        [UIView animateWithDuration:duration delay:0.0 options:options
            animations:animations completion:completion];
    } else {
        animations();
        completion(YES);
    }
}

- (void)scrollConnectButtonIntoViewAnimated:(BOOL)animated
{
    if (self.pairingScrollView.hidden) return;
    [self.view layoutIfNeeded];
    CGRect connectRect = [self.connectButton convertRect:self.connectButton.bounds
        toView:self.pairingScrollView];
    CGFloat visibleBottom = CGRectGetHeight(self.pairingScrollView.bounds) -
        self.pairingScrollView.contentInset.bottom;
    CGFloat needed = CGRectGetMaxY(connectRect) + 12.0 - visibleBottom;
    if (needed <= 0.0) return;
    CGFloat maxOffset = MAX(0.0, self.pairingScrollView.contentSize.height -
        CGRectGetHeight(self.pairingScrollView.bounds) + self.pairingScrollView.contentInset.bottom);
    CGFloat targetY = MIN(maxOffset,
        MAX(0.0, self.pairingScrollView.contentOffset.y + needed));
    [self.pairingScrollView setContentOffset:CGPointMake(0.0, targetY) animated:animated];
}

#pragma mark - Asset List UI

- (void)buildListContainerView
{
    self.listContainerView = [[UIView alloc] initWithFrame:CGRectZero];
    self.listContainerView.backgroundColor = [RLVReceiveStyle canvasColor];
    self.listContainerView.hidden = YES;
    [self.view addSubview:self.listContainerView];

    self.listHeaderView = [[UIView alloc] initWithFrame:CGRectZero];
    self.listHeaderView.backgroundColor = [RLVReceiveStyle canvasColor];
    [self.listContainerView addSubview:self.listHeaderView];

    self.deviceSummaryLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.deviceSummaryLabel.backgroundColor = [UIColor clearColor];
    self.deviceSummaryLabel.textColor = [UIColor whiteColor];
    self.deviceSummaryLabel.font = [UIFont boldSystemFontOfSize:15.0];
    self.deviceSummaryLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    self.deviceSummaryLabel.adjustsFontSizeToFitWidth = YES;
    self.deviceSummaryLabel.minimumScaleFactor = 0.8;

    self.importedCountLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.importedCountLabel.backgroundColor = [UIColor clearColor];
    self.importedCountLabel.textColor = [RLVReceiveStyle mutedInkColor];
    self.importedCountLabel.font = [UIFont systemFontOfSize:12.5];
    self.importedCountLabel.textAlignment = NSTextAlignmentRight;
    self.importedCountLabel.adjustsFontSizeToFitWidth = YES;
    self.importedCountLabel.minimumScaleFactor = 0.8;
    self.importedCountLabel.hidden = YES;

    self.progressTrackView = [[UIView alloc] initWithFrame:CGRectZero];
    self.progressTrackView.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.10];
    self.progressTrackView.layer.cornerRadius = 2.0;
    self.progressTrackView.layer.masksToBounds = YES;
    self.progressFillView = [[UIView alloc] initWithFrame:CGRectZero];
    self.progressFillView.backgroundColor = [RLVReceiveStyle successColor];
    self.progressFillView.layer.cornerRadius = 2.0;
    [self.progressTrackView addSubview:self.progressFillView];

    self.assetsHintLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.assetsHintLabel.backgroundColor = [UIColor clearColor];
    self.assetsHintLabel.textColor = [UIColor colorWithWhite:0.56 alpha:1.0];
    self.assetsHintLabel.font = [UIFont systemFontOfSize:12.0];
    self.assetsHintLabel.numberOfLines = 0;
    self.assetsHintLabel.text = NSLocalizedString(@"transfer.receive.assets_hint", nil);

    [self.listHeaderView addSubview:self.deviceSummaryLabel];
    [self.listHeaderView addSubview:self.importedCountLabel];
    [self.listHeaderView addSubview:self.progressTrackView];
    [self.listHeaderView addSubview:self.assetsHintLabel];

    self.flowLayout = [[UICollectionViewFlowLayout alloc] init];
    self.flowLayout.minimumInteritemSpacing = 2.0;
    self.flowLayout.minimumLineSpacing = 2.0;
    self.flowLayout.sectionInset = UIEdgeInsetsMake(2.0, 2.0, 2.0, 2.0);

    self.collectionView = [[UICollectionView alloc] initWithFrame:CGRectZero
        collectionViewLayout:self.flowLayout];
    self.collectionView.backgroundColor = [RLVReceiveStyle canvasColor];
    self.collectionView.dataSource = self;
    self.collectionView.delegate = self;
    self.collectionView.alwaysBounceVertical = YES;
    self.collectionView.contentInset = UIEdgeInsetsMake(0.0, 0.0, 24.0, 0.0);
    [self.collectionView registerClass:[RLVRemoteAssetCell class]
        forCellWithReuseIdentifier:RLVReceiveAssetCellIdentifier];
    [self.listContainerView addSubview:self.collectionView];

    self.emptyAssetsLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.emptyAssetsLabel.backgroundColor = [UIColor clearColor];
    self.emptyAssetsLabel.textColor = [UIColor colorWithWhite:0.62 alpha:1.0];
    self.emptyAssetsLabel.font = [UIFont systemFontOfSize:15.0];
    self.emptyAssetsLabel.textAlignment = NSTextAlignmentCenter;
    self.emptyAssetsLabel.numberOfLines = 0;
    self.emptyAssetsLabel.text = NSLocalizedString(@"transfer.receive.assets_empty", nil);
    self.emptyAssetsLabel.hidden = YES;
    [self.listContainerView addSubview:self.emptyAssetsLabel];
}

- (void)layoutListContent
{
    CGFloat viewWidth = CGRectGetWidth(self.view.bounds);
    CGFloat viewHeight = CGRectGetHeight(self.view.bounds);
    CGFloat margin = 16.0;
    CGFloat contentWidth = MAX(1.0, viewWidth - margin * 2.0);
    NSUInteger total = [self.summaries count];

    CGFloat y = 12.0;
    CGFloat rowHeight = 20.0;
    CGFloat countWidth = 112.0;
    self.deviceSummaryLabel.frame = CGRectMake(margin, y,
        MAX(1.0, contentWidth - countWidth - 8.0), rowHeight);
    self.importedCountLabel.frame = CGRectMake(viewWidth - margin - countWidth, y,
        countWidth, rowHeight);
    CGFloat rowBottom = y + rowHeight;
    CGFloat headerHeight = rowBottom + 10.0;
    if (total > 0) {
        self.progressTrackView.hidden = NO;
        self.progressTrackView.frame = CGRectMake(margin, rowBottom + 8.0, contentWidth, 4.0);
        self.progressFillView.frame = CGRectMake(0.0, 0.0,
            floor(contentWidth * [self importedRatio]), 4.0);
        CGSize hintSize = [self.assetsHintLabel sizeThatFits:CGSizeMake(contentWidth, CGFLOAT_MAX)];
        CGFloat hintHeight = ceil(hintSize.height);
        CGFloat hintY = rowBottom + 8.0 + 4.0 + 8.0;
        self.assetsHintLabel.hidden = NO;
        self.assetsHintLabel.frame = CGRectMake(margin, hintY, contentWidth, hintHeight);
        headerHeight = hintY + hintHeight + 10.0;
    } else {
        self.progressTrackView.hidden = YES;
        self.progressTrackView.frame = CGRectZero;
        self.progressFillView.frame = CGRectZero;
        self.assetsHintLabel.hidden = YES;
        self.assetsHintLabel.frame = CGRectZero;
    }
    self.listHeaderView.frame = CGRectMake(0.0, 0.0, viewWidth, headerHeight);
    self.collectionView.frame = CGRectMake(0.0, headerHeight, viewWidth,
        MAX(0.0, viewHeight - headerHeight));
    self.emptyAssetsLabel.frame = CGRectInset(self.collectionView.frame, 32.0, 0.0);

    CGFloat shortSide = MIN(viewWidth, viewHeight);
    NSUInteger columns = shortSide > 0.0
        ? (NSUInteger)MAX(3.0, floor(viewWidth * 3.0 / shortSide)) : 3;
    CGFloat spacing = self.flowLayout.minimumInteritemSpacing;
    UIEdgeInsets inset = self.flowLayout.sectionInset;
    CGFloat item = floor((viewWidth - inset.left - inset.right -
        spacing * (CGFloat)(columns - 1)) / (CGFloat)columns);
    if (fabs(self.flowLayout.itemSize.width - item) > 0.5 && item > 0.0) {
        self.flowLayout.itemSize = CGSizeMake(item, item);
    }
}

#pragma mark - Store and Status

- (void)reloadLocalAssetIds
{
    NSMutableSet *updated = [NSMutableSet set];
    for (RLVAsset *asset in [[RLVAssetStore sharedStore] loadAssets:NULL]) {
        [updated addObject:asset.assetId];
    }
    self.localAssetIds = updated;
}

- (void)storeDidChange:(NSNotification *)notification
{
    (void)notification;
    if (self.listContainerView.hidden) return;
    [self reloadLocalAssetIds];
    for (NSIndexPath *indexPath in [self.collectionView indexPathsForVisibleItems]) {
        if (indexPath.item >= (NSInteger)[self.summaries count]) continue;
        RLVRemoteAssetCell *cell = (RLVRemoteAssetCell *)
            [self.collectionView cellForItemAtIndexPath:indexPath];
        if (cell) {
            [self configureCell:cell
                forSummary:[self.summaries objectAtIndex:indexPath.item]];
        }
    }
    [self refreshPreviewIfNeeded];
    [self refreshHeaderDisplayAnimated:YES];
}

- (NSString *)dateStringForDate:(NSDate *)date
{
    if (!self.dateFormatter) {
        self.dateFormatter = [[NSDateFormatter alloc] init];
        self.dateFormatter.dateStyle = NSDateFormatterMediumStyle;
        self.dateFormatter.timeStyle = NSDateFormatterShortStyle;
    }
    return [self.dateFormatter stringFromDate:date];
}

- (RLVRemoteAssetReceiveState)stateForAssetId:(NSString *)assetId
{
    if (self.importingAssetId && [self.importingAssetId isEqualToString:assetId]) {
        return self.savingAsset
            ? RLVRemoteAssetReceiveStateSaving
            : RLVRemoteAssetReceiveStateReceiving;
    }
    if ([self.localAssetIds containsObject:assetId]) {
        return RLVRemoteAssetReceiveStateImported;
    }
    if ([self.failedAssetIds containsObject:assetId]) {
        return RLVRemoteAssetReceiveStateFailed;
    }
    return RLVRemoteAssetReceiveStateAvailable;
}

- (RLVRemoteAssetReceiveState)previewStateForAssetId:(NSString *)assetId
{
    RLVRemoteAssetReceiveState state = [self stateForAssetId:assetId];
    if (self.importingAssetId && (state == RLVRemoteAssetReceiveStateAvailable ||
        state == RLVRemoteAssetReceiveStateFailed)) {
        return RLVRemoteAssetReceiveStateWaiting;
    }
    return state;
}

- (NSString *)statusTextForSummary:(RLVRemoteAssetSummary *)summary
{
    RLVRemoteAssetReceiveState state = [self stateForAssetId:summary.assetId];
    switch (state) {
        case RLVRemoteAssetReceiveStateReceiving: {
            NSInteger percent = (NSInteger)(MAX(0.0, MIN(1.0, self.importProgress)) * 100.0);
            return [NSString stringWithFormat:
                NSLocalizedString(@"transfer.receive.status_importing", nil), (int)percent];
        }
        case RLVRemoteAssetReceiveStateSaving:
            return NSLocalizedString(@"transfer.receive.status_saving", nil);
        case RLVRemoteAssetReceiveStateImported:
            return NSLocalizedString(@"transfer.receive.status_imported", nil);
        case RLVRemoteAssetReceiveStateFailed:
            return NSLocalizedString(@"transfer.receive.status_failed", nil);
        default:
            return nil;
    }
}

- (NSString *)accessibilityLabelForSummary:(RLVRemoteAssetSummary *)summary
{
    NSString *kind = summary.hasMotion
        ? NSLocalizedString(@"transfer.receive.asset_live", nil)
        : NSLocalizedString(@"transfer.receive.asset_photo", nil);
    NSString *kindDate = [NSString stringWithFormat:
        NSLocalizedString(@"transfer.receive.asset_detail", nil),
        kind, [self dateStringForDate:summary.createdAt]];
    NSString *status = [self statusTextForSummary:summary];
    if ([status length] == 0) return kindDate;
    return [NSString stringWithFormat:
        NSLocalizedString(@"transfer.receive.asset_detail", nil), kindDate, status];
}

- (double)importedRatio
{
    NSUInteger total = [self.summaries count];
    if (total == 0) return 0.0;
    return (double)self.importedCount / (double)total;
}

- (void)refreshHeaderDisplayAnimated:(BOOL)animated
{
    NSUInteger total = [self.summaries count];
    NSUInteger imported = 0;
    for (RLVRemoteAssetSummary *summary in self.summaries) {
        if ([self.localAssetIds containsObject:summary.assetId]) imported++;
    }
    self.importedCount = imported;
    if (total > 0) {
        self.importedCountLabel.hidden = NO;
        self.importedCountLabel.text = [NSString stringWithFormat:
            NSLocalizedString(@"transfer.receive.imported_progress", nil),
            (int)imported, (int)total];
        self.importedCountLabel.textColor = (imported == total)
            ? [RLVReceiveStyle successColor]
            : [RLVReceiveStyle mutedInkColor];
    } else {
        self.importedCountLabel.hidden = YES;
        self.importedCountLabel.text = @"";
    }
    if (!self.listContainerView.hidden && total > 0) {
        [self applyProgressFillAnimated:animated];
    }
    [self.view setNeedsLayout];
}

- (void)applyProgressFillAnimated:(BOOL)animated
{
    CGFloat trackWidth = CGRectGetWidth(self.progressTrackView.bounds);
    CGRect target = CGRectMake(0.0, 0.0, floor(trackWidth * [self importedRatio]),
        CGRectGetHeight(self.progressTrackView.bounds));
    if (animated && trackWidth > 0.0) {
        [UIView animateWithDuration:0.25 animations:^{
            self.progressFillView.frame = target;
        }];
    } else {
        self.progressFillView.frame = target;
    }
}

- (void)refreshAssetDisplayForAssetId:(NSString *)assetId
{
    if ([assetId length] == 0) return;
    NSNumber *indexNumber = [self.assetIndexById objectForKey:assetId];
    if (indexNumber) {
        NSIndexPath *indexPath = [NSIndexPath indexPathForItem:[indexNumber integerValue]
            inSection:0];
        RLVRemoteAssetCell *cell = (RLVRemoteAssetCell *)
            [self.collectionView cellForItemAtIndexPath:indexPath];
        if (cell) {
            [self configureCell:cell
                forSummary:[self.summaries objectAtIndex:indexPath.item]];
        }
    }
    [self refreshPreviewIfNeeded];
}

- (void)refreshPreviewIfNeeded
{
    if (!self.previewController || [self.previewAssetId length] == 0) return;
    double progress = 0.0;
    if (self.importingAssetId && [self.previewAssetId isEqualToString:self.importingAssetId]) {
        progress = self.importProgress;
    }
    [self.previewController updateWithState:[self previewStateForAssetId:self.previewAssetId]
        progress:progress];
}

#pragma mark - Thumbnails

- (void)resetThumbnailLoading
{
    self.thumbnailGeneration++;
    self.thumbnailRequestInFlight = NO;
}

- (void)resetThumbnailCache
{
    [self.thumbnailCache removeAllObjects];
    [self.thumbnailFailedIds removeAllObjects];
}

- (BOOL)needsThumbnailForSummary:(RLVRemoteAssetSummary *)summary
{
    return summary.hasThumbnail && ![self.thumbnailFailedIds containsObject:summary.assetId] &&
        ![self.thumbnailCache objectForKey:summary.assetId];
}

- (NSString *)nextThumbnailAssetId
{
    if (self.previewController) {
        return [self.previewController needsThumbnail] ? self.previewAssetId : nil;
    }

    // Recheck visibility after each request so a fast scroll leaves no backlog.
    NSArray *visible = [[self.collectionView indexPathsForVisibleItems]
        sortedArrayUsingSelector:@selector(compare:)];
    for (NSIndexPath *path in visible) {
        if (path.item >= (NSInteger)[self.summaries count]) continue;
        RLVRemoteAssetSummary *summary = [self.summaries objectAtIndex:path.item];
        RLVRemoteAssetCell *cell = (RLVRemoteAssetCell *)[self.collectionView cellForItemAtIndexPath:path];
        if (cell && !cell.thumbnailImage && [self needsThumbnailForSummary:summary]) return summary.assetId;
    }
    return nil;
}

- (void)startNextThumbnailRequestIfNeeded
{
    if (self.thumbnailRequestInFlight || self.importingAssetId || self.listContainerView.hidden) return;
    NSString *assetId = [self nextThumbnailAssetId];
    if (!assetId) return;
    self.thumbnailRequestInFlight = YES;
    NSUInteger generation = self.thumbnailGeneration;
    __weak RLVRemoteDeviceViewController *weakSelf = self;
    [self.client fetchThumbnailWithAssetId:assetId
        completion:^(NSData *thumbnailData, NSError *error) {
            RLVRemoteDeviceViewController *strongSelf = weakSelf;
            if (!strongSelf) return;
            if (strongSelf.thumbnailGeneration != generation) return;
            strongSelf.thumbnailRequestInFlight = NO;
            if ([error.domain isEqualToString:RLVTransferClientErrorDomain] &&
                error.code == RLVTransferClientErrorUnauthorized) {
                NSString *message = NSLocalizedString(@"transfer.receive.session_expired", nil);
                [strongSelf returnToPairingPhaseWithMessage:message
                    alertTitle:NSLocalizedString(@"transfer.receive.error_title", nil)];
                return;
            }
            UIImage *image = thumbnailData ? [UIImage imageWithData:thumbnailData] : nil;
            if (image) {
                CGFloat cost = image.size.width * image.size.height * image.scale * image.scale * 4.0;
                [strongSelf.thumbnailCache setObject:image forKey:assetId cost:(NSUInteger)MAX(1.0, cost)];
            } else {
                [strongSelf.thumbnailFailedIds addObject:assetId];
            }
            if ([strongSelf.previewAssetId isEqualToString:assetId]) {
                [strongSelf.previewController updateThumbnail:image];
            }
            [strongSelf refreshAssetDisplayForAssetId:assetId];
            [strongSelf startNextThumbnailRequestIfNeeded];
        }];
}

#pragma mark - Collection View

- (NSInteger)numberOfSectionsInCollectionView:(UICollectionView *)collectionView
{
    (void)collectionView;
    return 1;
}

- (NSInteger)collectionView:(UICollectionView *)collectionView
    numberOfItemsInSection:(NSInteger)section
{
    (void)collectionView;
    (void)section;
    return [self.summaries count];
}

- (UICollectionViewCell *)collectionView:(UICollectionView *)collectionView
    cellForItemAtIndexPath:(NSIndexPath *)indexPath
{
    RLVRemoteAssetCell *cell = [collectionView
        dequeueReusableCellWithReuseIdentifier:RLVReceiveAssetCellIdentifier
        forIndexPath:indexPath];
    RLVRemoteAssetSummary *summary = [self.summaries objectAtIndex:indexPath.item];
    [self configureCell:cell forSummary:summary];
    // UIKit adds the dequeued cell to the visible set after this callback.
    if (!self.thumbnailRequestInFlight && [self needsThumbnailForSummary:summary]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self startNextThumbnailRequestIfNeeded];
        });
    }
    return cell;
}

- (void)collectionView:(UICollectionView *)collectionView
    didSelectItemAtIndexPath:(NSIndexPath *)indexPath
{
    (void)collectionView;
    if (indexPath.item >= (NSInteger)[self.summaries count]) return;
    RLVRemoteAssetSummary *summary = [self.summaries objectAtIndex:indexPath.item];
    [self openPreviewForSummary:summary];
}

- (void)configureCell:(RLVRemoteAssetCell *)cell forSummary:(RLVRemoteAssetSummary *)summary
{
    UIImage *image = [self.thumbnailCache objectForKey:summary.assetId];
    [cell configureWithImage:image ?: cell.thumbnailImage hasMotion:summary.hasMotion];
    [cell applyState:[self stateForAssetId:summary.assetId] progress:self.importProgress];
    cell.accessibilityLabel = [self accessibilityLabelForSummary:summary];
    cell.accessibilityHint = NSLocalizedString(@"transfer.receive.tap_to_preview", nil);
}

- (void)openPreviewForSummary:(RLVRemoteAssetSummary *)summary
{
    UIImage *image = [self.thumbnailCache objectForKey:summary.assetId];
    RLVRemoteAssetPreviewViewController *preview =
        [[RLVRemoteAssetPreviewViewController alloc] initWithSummary:summary
            dateText:[self dateStringForDate:summary.createdAt]
            image:image];
    NSString *assetId = [summary.assetId copy];
    __weak RLVRemoteDeviceViewController *weakSelf = self;
    preview.onReceive = ^{
        RLVRemoteDeviceViewController *strongSelf = weakSelf;
        if (strongSelf) [strongSelf requestImportForAssetId:assetId];
    };
    if ([self.thumbnailFailedIds containsObject:assetId]) {
        [preview updateThumbnail:nil];
    }
    self.previewController = preview;
    self.previewAssetId = assetId;
    [self refreshPreviewIfNeeded];
    [self.navigationController pushViewController:preview animated:YES];
    [self startNextThumbnailRequestIfNeeded];
}

- (void)requestImportForAssetId:(NSString *)assetId
{
    if (self.importingAssetId != nil) return;
    if ([self.localAssetIds containsObject:assetId]) return;
    NSNumber *indexNumber = [self.assetIndexById objectForKey:assetId];
    if (!indexNumber) return;
    RLVRemoteAssetSummary *summary = [self.summaries objectAtIndex:[indexNumber unsignedIntegerValue]];
    [self beginImportForSummary:summary];
}

#pragma mark - Import

- (void)beginImportForSummary:(RLVRemoteAssetSummary *)summary
{
    NSString *assetId = summary.assetId;
    [self.failedAssetIds removeObject:assetId];
    self.importingAssetId = assetId;
    self.importProgress = 0.0;
    self.savingAsset = NO;
    [self refreshAssetDisplayForAssetId:assetId];
    __weak RLVRemoteDeviceViewController *weakSelf = self;
    [self.client downloadAssetWithAssetId:assetId toDirectoryURL:self.sessionDirectoryURL
        progress:^(double progress) {
            RLVRemoteDeviceViewController *strongSelf = weakSelf;
            if (!strongSelf || ![strongSelf.importingAssetId isEqualToString:assetId]) return;
            strongSelf.importProgress = progress;
            [strongSelf refreshAssetDisplayForAssetId:assetId];
        } completion:^(NSData *manifestData, NSError *error) {
            (void)manifestData;
            RLVRemoteDeviceViewController *strongSelf = weakSelf;
            if (!strongSelf || ![strongSelf.importingAssetId isEqualToString:assetId]) return;
            if (error) {
                [strongSelf importDidFailWithError:error assetId:assetId];
                return;
            }
            [strongSelf commitImportedAssetId:assetId];
        }];
}

- (void)commitImportedAssetId:(NSString *)assetId
{
    self.savingAsset = YES;
    [self refreshAssetDisplayForAssetId:assetId];
    NSURL *assetDirectory = [self.sessionDirectoryURL URLByAppendingPathComponent:assetId isDirectory:YES];
    __weak RLVRemoteDeviceViewController *weakSelf = self;
    [[RLVAssetStore sharedStore] importAssetFromDirectoryURL:assetDirectory
        completion:^(RLVAsset *asset, NSError *error) {
            RLVRemoteDeviceViewController *strongSelf = weakSelf;
            if (!strongSelf) return;
            if (error) {
                if ([[RLVAssetStore sharedStore] loadAssetWithIdentifier:assetId error:NULL]) {
                    [[NSFileManager defaultManager] removeItemAtURL:assetDirectory error:NULL];
                    [strongSelf.localAssetIds addObject:assetId];
                    [strongSelf finishImportForAssetId:assetId];
                } else {
                    [strongSelf importDidFailWithError:error assetId:assetId];
                }
                return;
            }
            (void)asset;
            [strongSelf.localAssetIds addObject:assetId];
            [strongSelf finishImportForAssetId:assetId];
        }];
}

- (void)finishImportForAssetId:(NSString *)assetId
{
    self.importingAssetId = nil;
    self.importProgress = 0.0;
    self.savingAsset = NO;
    [self.failedAssetIds removeObject:assetId];
    [self refreshAssetDisplayForAssetId:assetId];
    [self refreshHeaderDisplayAnimated:YES];
    [self startNextThumbnailRequestIfNeeded];
}

- (void)importDidFailWithError:(NSError *)error assetId:(NSString *)assetId
{
    self.importingAssetId = nil;
    self.importProgress = 0.0;
    self.savingAsset = NO;
    if ([error.domain isEqualToString:RLVTransferClientErrorDomain] &&
        error.code == RLVTransferClientErrorUnauthorized) {
        NSString *message = NSLocalizedString(@"transfer.receive.session_expired", nil);
        [self returnToPairingPhaseWithMessage:message
            alertTitle:NSLocalizedString(@"transfer.receive.error_title", nil)];
        return;
    }
    if (assetId) [self.failedAssetIds addObject:assetId];
    [self refreshAssetDisplayForAssetId:assetId];
    [self startNextThumbnailRequestIfNeeded];
    UIAlertView *alert = [[UIAlertView alloc]
        initWithTitle:NSLocalizedString(@"transfer.receive.error_title", nil)
        message:[error localizedDescription] delegate:nil
        cancelButtonTitle:NSLocalizedString(@"common.ok", nil) otherButtonTitles:nil];
    [alert show];
}

@end
