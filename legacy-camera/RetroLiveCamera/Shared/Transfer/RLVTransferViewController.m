#import "RLVTransferViewController.h"
#import "RLVLayout.h"
#import "RLVQRCodeEncoder.h"
#import "RLVQRCodePayload.h"
#import "RLVReceiveViewController.h"
#import "RLVTransferService.h"
#import <QuartzCore/QuartzCore.h>

typedef NS_ENUM(NSInteger, RLVTransferContentLayout) {
    RLVTransferContentLayoutUnset = -1,
    RLVTransferContentLayoutOff = 0,
    RLVTransferContentLayoutWaiting = 1,
    RLVTransferContentLayoutWaitingWithQR = 2,
    RLVTransferContentLayoutPaired = 3,
    RLVTransferContentLayoutPairedWithQR = 4
};

@interface RLVTransferViewController ()
@property (nonatomic, strong) UISegmentedControl *modeControl;
@property (nonatomic, strong) RLVReceiveViewController *receiveController;
@property (nonatomic, assign, getter=isVisible) BOOL visible;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UILabel *deviceLabel;
@property (nonatomic, strong) UILabel *codeLabel;
@property (nonatomic, strong) UILabel *noteLabel;
@property (nonatomic, strong) UIButton *actionButton;
@property (nonatomic, strong) UIView *qrCardView;
@property (nonatomic, strong) UIImageView *qrImageView;
@property (nonatomic, strong) UILabel *qrNoWiFiLabel;
@property (nonatomic, strong) UIView *contentView;
@property (nonatomic, strong) UIScrollView *scrollView;
@property (nonatomic, copy) NSArray *offVerticalConstraints;
@property (nonatomic, copy) NSArray *waitingVerticalConstraints;
@property (nonatomic, copy) NSArray *waitingQRVerticalConstraints;
@property (nonatomic, copy) NSArray *pairedVerticalConstraints;
@property (nonatomic, copy) NSArray *pairedQRVerticalConstraints;
@property (nonatomic, strong) NSArray *activeVerticalConstraints;
@property (nonatomic, strong) NSLayoutConstraint *qrWidthConstraint;
@property (nonatomic, strong) NSLayoutConstraint *qrHeightConstraint;
@property (nonatomic, strong) NSLayoutConstraint *qrCenterXConstraint;
@property (nonatomic, assign) RLVTransferContentLayout contentLayout;
@property (nonatomic, copy) NSString *cachedQRImageKey;
@property (nonatomic, strong) UIImage *cachedQRImage;
@end

@implementation RLVTransferViewController

- (void)viewDidLoad
{
    [super viewDidLoad];
#if __IPHONE_OS_VERSION_MAX_ALLOWED >= 70000
    if ([self respondsToSelector:@selector(setEdgesForExtendedLayout:)]) {
        self.edgesForExtendedLayout = UIRectEdgeNone;
    }
#endif
    self.title = NSLocalizedString(@"transfer.title", nil);
    self.view.backgroundColor = [UIColor colorWithWhite:0.08 alpha:1.0];
    self.statusLabel = [self labelWithFontSize:18.0];
    self.deviceLabel = [self labelWithFontSize:15.0];
    self.statusLabel.adjustsFontSizeToFitWidth = YES;
    self.statusLabel.minimumScaleFactor = 0.75;
    self.deviceLabel.adjustsFontSizeToFitWidth = YES;
    self.deviceLabel.minimumScaleFactor = 0.75;
    self.codeLabel = [self labelWithFontSize:42.0];
    self.codeLabel.font = [UIFont boldSystemFontOfSize:42.0];
    self.noteLabel = [self labelWithFontSize:14.0];
    self.noteLabel.numberOfLines = 0;
    self.noteLabel.textColor = [UIColor colorWithWhite:0.72 alpha:1.0];
#if RLV_CLASSIC
    self.actionButton = [UIButton buttonWithType:UIButtonTypeRoundedRect];
#else
    self.actionButton = RLVCreateMetalButton();
#endif
    self.actionButton.titleLabel.font = [UIFont boldSystemFontOfSize:18.0];
    [self.actionButton addTarget:self action:@selector(actionPressed:) forControlEvents:UIControlEventTouchUpInside];
    self.modeControl = [[UISegmentedControl alloc] initWithItems:@[
        NSLocalizedString(@"transfer.mode.send", nil),
        NSLocalizedString(@"transfer.receive.title", nil)]];
    self.modeControl.selectedSegmentIndex = 0;
    self.modeControl.accessibilityLabel = NSLocalizedString(@"transfer.title", nil);
    [self.modeControl addTarget:self action:@selector(modeChanged:) forControlEvents:UIControlEventValueChanged];

    self.qrCardView = [[UIView alloc] initWithFrame:CGRectZero];
    self.qrCardView.backgroundColor = [UIColor whiteColor];
    self.qrCardView.clipsToBounds = YES;
    self.qrCardView.layer.cornerRadius = 3.0;
    self.qrCardView.hidden = YES;
    self.qrCardView.isAccessibilityElement = YES;
    self.qrCardView.accessibilityLabel = NSLocalizedString(@"transfer.qr.label", nil);
    self.qrCardView.accessibilityHint = NSLocalizedString(@"transfer.qr.hint", nil);
    self.qrImageView = [[UIImageView alloc] initWithFrame:CGRectZero];
    self.qrImageView.contentMode = UIViewContentModeCenter;
    self.qrImageView.isAccessibilityElement = NO;
    self.qrNoWiFiLabel = [self labelWithFontSize:14.0];
    self.qrNoWiFiLabel.numberOfLines = 0;
    self.qrNoWiFiLabel.textColor = [UIColor colorWithWhite:0.72 alpha:1.0];
    self.qrNoWiFiLabel.text = NSLocalizedString(@"transfer.qr.no_wifi", nil);
    self.qrNoWiFiLabel.hidden = YES;
    [self.qrCardView addSubview:self.qrImageView];
    [self.qrCardView addSubview:self.qrNoWiFiLabel];

    self.contentView = [[UIView alloc] initWithFrame:CGRectZero];
    self.scrollView = [[UIScrollView alloc] initWithFrame:CGRectZero];
    self.scrollView.alwaysBounceVertical = NO;
    self.receiveController = [[RLVReceiveViewController alloc] init];
    [self addChildViewController:self.receiveController];
    [self.view addSubview:self.modeControl];
    [self.view addSubview:self.scrollView];
    [self.view addSubview:self.receiveController.view];
    [self.receiveController didMoveToParentViewController:self];
    self.receiveController.view.hidden = YES;
    [self.scrollView addSubview:self.contentView];
    [self.contentView addSubview:self.statusLabel];
    [self.contentView addSubview:self.deviceLabel];
    [self.contentView addSubview:self.codeLabel];
    [self.contentView addSubview:self.qrCardView];
    [self.contentView addSubview:self.noteLabel];
    [self.contentView addSubview:self.actionButton];

    RLVPrepareViewsForAutoLayout(@[self.modeControl, self.scrollView, self.receiveController.view,
        self.contentView, self.statusLabel, self.deviceLabel, self.codeLabel, self.qrCardView,
        self.qrImageView, self.qrNoWiFiLabel, self.noteLabel, self.actionButton]);
    RLVAddVisualConstraints(self.view,
        @{@"mode": self.modeControl, @"send": self.scrollView, @"receive": self.receiveController.view},
        @[@"H:|-12-[mode]-12-|", @"V:|-10-[mode(32)]",
          @"H:|[send]|", @"V:[mode]-8-[send]|",
          @"H:|[receive]|", @"V:[mode]-8-[receive]|"]);
    RLVAddVisualConstraints(self.scrollView, @{@"content": self.contentView},
        @[@"H:|-16-[content]-16-|", @"V:|-20-[content]-20-|"]);
    [self.view addConstraint:[NSLayoutConstraint constraintWithItem:self.contentView
        attribute:NSLayoutAttributeWidth relatedBy:NSLayoutRelationEqual toItem:self.view
        attribute:NSLayoutAttributeWidth multiplier:1.0 constant:-32.0]];
    NSDictionary *views = @{@"status": self.statusLabel, @"device": self.deviceLabel, @"code": self.codeLabel,
        @"qr": self.qrCardView, @"note": self.noteLabel, @"action": self.actionButton};
    RLVAddVisualConstraints(self.contentView, views,
        @[@"H:|[status]|", @"H:|[device]|", @"H:|[code]|", @"H:|-8-[note]-8-|",
          @"H:|-24-[action]-24-|"]);
    self.offVerticalConstraints = [NSLayoutConstraint constraintsWithVisualFormat:
        @"V:|[status(28)]-0-[device(0)]-0-[code(0)]-12-[note(>=44)]-18-[action(48)]|"
        options:0 metrics:nil views:views];
    self.waitingVerticalConstraints = [NSLayoutConstraint constraintsWithVisualFormat:
        @"V:|[status(28)]-0-[device(0)]-16-[code(58)]-20-[note(>=82)]-18-[action(48)]|"
        options:0 metrics:nil views:views];
    self.waitingQRVerticalConstraints = [NSLayoutConstraint constraintsWithVisualFormat:
        @"V:|[status(28)]-0-[device(0)]-16-[code(58)]-12-[qr]-12-[note(>=44)]-18-[action(48)]|"
        options:0 metrics:nil views:views];
    self.pairedVerticalConstraints = [NSLayoutConstraint constraintsWithVisualFormat:
        @"V:|[status(28)]-14-[device(24)]-20-[code(58)]-20-[note(>=82)]-18-[action(48)]|"
        options:0 metrics:nil views:views];
    self.pairedQRVerticalConstraints = [NSLayoutConstraint constraintsWithVisualFormat:
        @"V:|[status(28)]-14-[device(24)]-20-[code(58)]-12-[qr]-12-[note(>=44)]-18-[action(48)]|"
        options:0 metrics:nil views:views];
    _contentLayout = RLVTransferContentLayoutUnset;

    CGFloat side = [self qrCardSide];
    self.qrWidthConstraint = [NSLayoutConstraint constraintWithItem:self.qrCardView
        attribute:NSLayoutAttributeWidth relatedBy:NSLayoutRelationEqual toItem:nil
        attribute:NSLayoutAttributeNotAnAttribute multiplier:1.0 constant:side];
    self.qrHeightConstraint = [NSLayoutConstraint constraintWithItem:self.qrCardView
        attribute:NSLayoutAttributeHeight relatedBy:NSLayoutRelationEqual toItem:nil
        attribute:NSLayoutAttributeNotAnAttribute multiplier:1.0 constant:side];
    self.qrCenterXConstraint = [NSLayoutConstraint constraintWithItem:self.qrCardView
        attribute:NSLayoutAttributeCenterX relatedBy:NSLayoutRelationEqual toItem:self.contentView
        attribute:NSLayoutAttributeCenterX multiplier:1.0 constant:0.0];

    RLVPinViewToEdges(self.qrImageView, self.qrCardView);
    [self.qrCardView addConstraint:[NSLayoutConstraint constraintWithItem:self.qrNoWiFiLabel
        attribute:NSLayoutAttributeLeading relatedBy:NSLayoutRelationEqual toItem:self.qrCardView
        attribute:NSLayoutAttributeLeading multiplier:1.0 constant:8.0]];
    [self.qrCardView addConstraint:[NSLayoutConstraint constraintWithItem:self.qrCardView
        attribute:NSLayoutAttributeTrailing relatedBy:NSLayoutRelationEqual toItem:self.qrNoWiFiLabel
        attribute:NSLayoutAttributeTrailing multiplier:1.0 constant:8.0]];
    [self.qrCardView addConstraint:[NSLayoutConstraint constraintWithItem:self.qrNoWiFiLabel
        attribute:NSLayoutAttributeCenterY relatedBy:NSLayoutRelationEqual toItem:self.qrCardView
        attribute:NSLayoutAttributeCenterY multiplier:1.0 constant:0.0]];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(updateContent)
        name:RLVTransferServiceDidChangeNotification object:nil];
    [self updateContent];
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    self.visible = YES;
    [self applySelectedMode];
}

- (void)viewWillDisappear:(BOOL)animated
{
    [super viewWillDisappear:animated];
    self.visible = NO;
    [self applySelectedMode];
}

- (void)viewWillLayoutSubviews
{
    [super viewWillLayoutSubviews];
    self.noteLabel.preferredMaxLayoutWidth = MAX(1.0, CGRectGetWidth(self.view.bounds) - 48.0);
    [self updateQRCardSizeIfNeeded];
}

- (void)viewDidLayoutSubviews
{
    [super viewDidLayoutSubviews];
    CGFloat extra = MAX(0.0, (CGRectGetHeight(self.scrollView.bounds) - self.scrollView.contentSize.height) / 2.0);
    self.scrollView.contentInset = UIEdgeInsetsMake(extra, 0.0, extra, 0.0);
}

- (void)updateQRCardSizeIfNeeded
{
    // iOS 6 raises an Auto Layout consistency exception if constraints change
    // during -viewDidLayoutSubviews, so resize the card before the pass starts.
    CGFloat side = [self qrCardSide];
    if (fabs(self.qrWidthConstraint.constant - side) <= 0.5) return;
    self.qrWidthConstraint.constant = side;
    self.qrHeightConstraint.constant = side;
    self.cachedQRImageKey = nil;
    self.cachedQRImage = nil;
    RLVTransferService *service = [RLVTransferService sharedService];
    if (service.running) {
        [self updateQRCodeWithService:service];
    }
}

- (UILabel *)labelWithFontSize:(CGFloat)fontSize
{
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectZero];
    label.backgroundColor = [UIColor clearColor];
    label.textColor = [UIColor whiteColor];
    label.textAlignment = NSTextAlignmentCenter;
    label.font = [UIFont systemFontOfSize:fontSize];
    return label;
}

- (void)modeChanged:(id)sender
{
    (void)sender;
    if (self.modeControl.selectedSegmentIndex == 1) {
        RLVTransferService *service = [RLVTransferService sharedService];
        if (service.running) [service stop];
    }
    [self applySelectedMode];
}

- (void)applySelectedMode
{
    BOOL receiving = self.modeControl.selectedSegmentIndex == 1;
    self.scrollView.hidden = receiving;
    self.receiveController.view.hidden = !receiving;
    [self.receiveController setActive:receiving && self.visible];
}

- (void)actionPressed:(id)sender
{
    (void)sender;
    RLVTransferService *service = [RLVTransferService sharedService];
    if (service.running) {
        [service stop];
    } else {
        NSError *error = nil;
        if (![service start:&error]) {
            UIAlertView *alert = [[UIAlertView alloc] initWithTitle:NSLocalizedString(@"transfer.error.title", nil)
                message:[error localizedDescription] delegate:nil cancelButtonTitle:NSLocalizedString(@"common.ok", nil)
                otherButtonTitles:nil];
            [alert show];
        }
    }
}

- (void)updateContent
{
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self updateContent]; });
        return;
    }
    RLVTransferService *service = [RLVTransferService sharedService];
    if (service.running) {
        BOOL paired = service.pairedClientName != nil;
        self.deviceLabel.hidden = !paired;
        self.deviceLabel.text = paired
            ? [NSString stringWithFormat:NSLocalizedString(@"transfer.paired_device", nil), service.pairedClientName]
            : nil;
        self.codeLabel.hidden = NO;
        self.statusLabel.text = NSLocalizedString(@"transfer.status.on", nil);
        self.codeLabel.text = service.pairingCode;
        self.noteLabel.text = NSLocalizedString(paired ? @"transfer.note.paired" : @"transfer.note.on", nil);
        [self.actionButton setTitle:NSLocalizedString(@"transfer.stop", nil) forState:UIControlStateNormal];
        [self updateQRCodeWithService:service];
    } else {
        self.statusLabel.text = NSLocalizedString(@"transfer.status.off", nil);
        self.deviceLabel.hidden = YES;
        self.deviceLabel.text = nil;
        self.codeLabel.hidden = YES;
        self.codeLabel.text = nil;
        self.noteLabel.text = NSLocalizedString(@"transfer.note.off", nil);
        [self.actionButton setTitle:NSLocalizedString(@"transfer.start", nil) forState:UIControlStateNormal];
        [self clearQRCode];
        [self setContentLayout:RLVTransferContentLayoutOff];
    }
}

- (BOOL)isUsableIPv4Address:(NSString *)address
{
    if (![address isKindOfClass:[NSString class]] || [address length] == 0) return NO;
    RLVQRPairingPayload *probe = [RLVQRPairingPayload payloadWithIPv4Address:address port:1 code:@"000000" name:nil];
    if (probe == nil) return NO;
    if ([address isEqualToString:@"0.0.0.0"]) return NO;
    if ([address hasPrefix:@"127."]) return NO;
    return YES;
}

- (CGFloat)qrCardSide
{
    CGFloat width = CGRectGetWidth(self.view.bounds);
    if (width <= 0.0) width = CGRectGetWidth([[UIScreen mainScreen] bounds]);
    return width <= 320.0 ? 112.0 : 128.0;
}

- (void)updateQRCodeWithService:(RLVTransferService *)service
{
    NSString *address = service.localAddress;
    if ([self isUsableIPv4Address:address]) {
        NSString *payload = service.pairingPayloadString;
        UIImage *image = payload ? [self qrImageForPayload:payload] : nil;
        if (image != nil) {
            [self showQRCodeImage:image code:service.pairingCode];
        } else {
            [self hideQRSlot];
        }
        return;
    }
    [self showNoWiFiMessage];
}

- (UIImage *)qrImageForPayload:(NSString *)payload
{
    CGFloat scale = [[UIScreen mainScreen] scale];
    if (scale < 1.0) scale = 1.0;
    CGFloat side = [self qrCardSide];
    NSUInteger cardPixels = (NSUInteger)floor(side * scale);
    NSString *key = [NSString stringWithFormat:@"%@@%lu", payload, (unsigned long)cardPixels];
    if ([self.cachedQRImageKey isEqualToString:key]) return self.cachedQRImage;
    UIImage *image = [self renderQRImageForPayload:payload cardPixels:cardPixels scale:scale];
    self.cachedQRImageKey = key;
    self.cachedQRImage = image;
    return image;
}

- (UIImage *)renderQRImageForPayload:(NSString *)payload cardPixels:(NSUInteger)cardPixels scale:(CGFloat)scale
{
    if (cardPixels == 0) return nil;
    NSData *bytes = [payload dataUsingEncoding:NSUTF8StringEncoding];
    RLVQRCodeMatrix *matrix = [RLVQRCodeEncoder encodeBytes:bytes];
    if (matrix == nil) return nil;
    NSUInteger totalModules = matrix.size + 8;
    NSUInteger modulePixels = cardPixels / totalModules;
    if (modulePixels < 3) return nil;
    NSUInteger qrPixels = modulePixels * totalModules;
    NSUInteger origin = (cardPixels - qrPixels) / 2;
    CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceGray();
    CGContextRef context = CGBitmapContextCreate(NULL, cardPixels, cardPixels, 8, cardPixels, colorSpace,
        (CGBitmapInfo)kCGImageAlphaNone);
    CGColorSpaceRelease(colorSpace);
    if (context == NULL) return nil;
    CGContextSetGrayFillColor(context, 1.0, 1.0);
    CGContextFillRect(context, CGRectMake(0.0, 0.0, cardPixels, cardPixels));
    CGContextSetGrayFillColor(context, 0.0, 1.0);
    const uint8_t *modules = [matrix.moduleData bytes];
    for (NSUInteger y = 0; y < matrix.size; y++) {
        for (NSUInteger x = 0; x < matrix.size; x++) {
            if (!modules[y * matrix.size + x]) continue;
            CGFloat pixelX = (CGFloat)(origin + (4 + x) * modulePixels);
            CGFloat pixelY = (CGFloat)(origin + (4 + (matrix.size - 1 - y)) * modulePixels);
            CGContextFillRect(context, CGRectMake(pixelX, pixelY, (CGFloat)modulePixels, (CGFloat)modulePixels));
        }
    }
    CGImageRef imageRef = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    if (imageRef == NULL) return nil;
    UIImage *image = [UIImage imageWithCGImage:imageRef scale:scale orientation:UIImageOrientationUp];
    CGImageRelease(imageRef);
    return image;
}

- (void)showQRCodeImage:(UIImage *)image code:(NSString *)code
{
    self.qrCardView.backgroundColor = [UIColor whiteColor];
    self.qrCardView.layer.cornerRadius = 3.0;
    self.qrImageView.image = image;
    self.qrImageView.hidden = NO;
    self.qrNoWiFiLabel.hidden = YES;
    self.qrCardView.isAccessibilityElement = YES;
    self.qrCardView.accessibilityValue = code;
    self.qrCardView.hidden = NO;
    [self refreshContentLayoutWithQRSlot:YES];
}

- (void)showNoWiFiMessage
{
    self.qrImageView.image = nil;
    self.qrImageView.hidden = YES;
    self.qrNoWiFiLabel.hidden = NO;
    self.qrCardView.backgroundColor = [UIColor clearColor];
    self.qrCardView.layer.cornerRadius = 0.0;
    self.qrCardView.isAccessibilityElement = NO;
    self.qrCardView.hidden = NO;
    [self refreshContentLayoutWithQRSlot:YES];
}

- (void)hideQRSlot
{
    self.qrCardView.hidden = YES;
    self.qrImageView.image = nil;
    self.qrImageView.hidden = YES;
    self.qrNoWiFiLabel.hidden = YES;
    [self refreshContentLayoutWithQRSlot:NO];
}

- (void)clearQRCode
{
    self.cachedQRImageKey = nil;
    self.cachedQRImage = nil;
    [self hideQRSlot];
}

- (BOOL)layoutShowsQR:(RLVTransferContentLayout)layout
{
    return layout == RLVTransferContentLayoutWaitingWithQR || layout == RLVTransferContentLayoutPairedWithQR;
}

- (NSArray *)verticalConstraintsForContentLayout:(RLVTransferContentLayout)layout
{
    switch (layout) {
        case RLVTransferContentLayoutOff:
            return self.offVerticalConstraints;
        case RLVTransferContentLayoutWaitingWithQR:
            return self.waitingQRVerticalConstraints;
        case RLVTransferContentLayoutWaiting:
            return self.waitingVerticalConstraints;
        case RLVTransferContentLayoutPairedWithQR:
            return self.pairedQRVerticalConstraints;
        case RLVTransferContentLayoutPaired:
        default:
            return self.pairedVerticalConstraints;
    }
}

- (void)refreshContentLayoutWithQRSlot:(BOOL)qrVisible
{
    RLVTransferService *service = [RLVTransferService sharedService];
    RLVTransferContentLayout layout;
    if (!service.running) {
        layout = RLVTransferContentLayoutOff;
    } else if (service.pairedClientName != nil) {
        layout = qrVisible ? RLVTransferContentLayoutPairedWithQR : RLVTransferContentLayoutPaired;
    } else {
        layout = qrVisible ? RLVTransferContentLayoutWaitingWithQR : RLVTransferContentLayoutWaiting;
    }
    [self setContentLayout:layout];
}

- (void)setContentLayout:(RLVTransferContentLayout)layout
{
    if (self.contentLayout == layout) return;
    if (self.activeVerticalConstraints != nil) {
        [self.contentView removeConstraints:self.activeVerticalConstraints];
    }
    if ([self layoutShowsQR:self.contentLayout]) {
        [self.contentView removeConstraints:@[self.qrWidthConstraint, self.qrHeightConstraint, self.qrCenterXConstraint]];
    }
    _contentLayout = layout;
    self.activeVerticalConstraints = [self verticalConstraintsForContentLayout:layout];
    [self.contentView addConstraints:self.activeVerticalConstraints];
    if ([self layoutShowsQR:layout]) {
        [self.contentView addConstraints:@[self.qrWidthConstraint, self.qrHeightConstraint, self.qrCenterXConstraint]];
    }
    [self.contentView setNeedsLayout];
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

@synthesize modeControl = _modeControl;
@synthesize receiveController = _receiveController;
@synthesize visible = _visible;
@synthesize statusLabel = _statusLabel;
@synthesize deviceLabel = _deviceLabel;
@synthesize codeLabel = _codeLabel;
@synthesize noteLabel = _noteLabel;
@synthesize actionButton = _actionButton;
@synthesize qrCardView = _qrCardView;
@synthesize qrImageView = _qrImageView;
@synthesize qrNoWiFiLabel = _qrNoWiFiLabel;
@synthesize contentView = _contentView;
@synthesize scrollView = _scrollView;
@synthesize offVerticalConstraints = _offVerticalConstraints;
@synthesize waitingVerticalConstraints = _waitingVerticalConstraints;
@synthesize waitingQRVerticalConstraints = _waitingQRVerticalConstraints;
@synthesize pairedVerticalConstraints = _pairedVerticalConstraints;
@synthesize pairedQRVerticalConstraints = _pairedQRVerticalConstraints;
@synthesize activeVerticalConstraints = _activeVerticalConstraints;
@synthesize qrWidthConstraint = _qrWidthConstraint;
@synthesize qrHeightConstraint = _qrHeightConstraint;
@synthesize qrCenterXConstraint = _qrCenterXConstraint;
@synthesize contentLayout = _contentLayout;
@synthesize cachedQRImageKey = _cachedQRImageKey;
@synthesize cachedQRImage = _cachedQRImage;

@end