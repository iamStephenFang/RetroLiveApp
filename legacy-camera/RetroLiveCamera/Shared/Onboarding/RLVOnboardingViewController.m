#import "RLVOnboardingViewController.h"
#import "RLVLayout.h"
#import <AVFoundation/AVFoundation.h>
#import <CoreLocation/CoreLocation.h>
#import <QuartzCore/QuartzCore.h>

static UIColor *RLVOnboardingAccentColor(void)
{
    return [UIColor colorWithRed:1.0 green:0.78 blue:0.0 alpha:1.0];
}

static UIColor *RLVOnboardingInkColor(void)
{
    return [UIColor colorWithWhite:0.12 alpha:1.0];
}

@interface RLVOnboardingBackgroundView : UIView
@end

@implementation RLVOnboardingBackgroundView

- (void)drawRect:(CGRect)rect
{
#if RLV_CLASSIC
    [[UIColor colorWithRed:0.96 green:0.97 blue:0.98 alpha:1.0] setFill];
    UIRectFill(rect);
#else
    CGContextRef context = UIGraphicsGetCurrentContext();
    CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
    NSArray *colors = [NSArray arrayWithObjects:
        (id)[UIColor colorWithRed:0.20 green:0.21 blue:0.23 alpha:1.0].CGColor,
        (id)[UIColor colorWithRed:0.055 green:0.06 blue:0.07 alpha:1.0].CGColor, nil];
    CGGradientRef gradient = CGGradientCreateWithColors(colorSpace, (__bridge CFArrayRef)colors, NULL);
    CGContextDrawLinearGradient(context, gradient, CGPointMake(0.0, 0.0),
        CGPointMake(0.0, CGRectGetHeight(rect)), 0);
    CGGradientRelease(gradient);
    CGColorSpaceRelease(colorSpace);
#endif
}

@end

@interface RLVOnboardingViewController () <CLLocationManagerDelegate>
@property (nonatomic, strong) UIScrollView *contentScrollView;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *subtitleLabel;
@property (nonatomic, strong) NSArray *featureViews;
@property (nonatomic, strong) UILabel *permissionLabel;
@property (nonatomic, strong) UIButton *continueButton;
@property (nonatomic, assign) BOOL requestingPermissions;
@property (nonatomic, assign) BOOL showingLocationPage;
@property (nonatomic, strong) CLLocationManager *locationManager;
@property (nonatomic, strong) UIView *locationIcon;
@property (nonatomic, strong) UIButton *skipButton;
- (UIView *)featureViewWithNumber:(NSString *)number titleKey:(NSString *)titleKey detailKey:(NSString *)detailKey;
- (void)continuePressed:(id)sender;
- (void)requestMicrophone;
- (void)advanceToLocation;
- (void)configureLocationPage;
- (void)requestLocation;
- (void)finishOnboarding;
@end

@implementation RLVOnboardingViewController

+ (BOOL)shouldOfferLocationAccess
{
    return [CLLocationManager authorizationStatus] == kCLAuthorizationStatusNotDetermined &&
        [CLLocationManager locationServicesEnabled];
}

- (id)initForLocation
{
    self = [super init];
    if (self) _showingLocationPage = YES;
    return self;
}

- (void)loadView
{
    RLVOnboardingBackgroundView *root = [[RLVOnboardingBackgroundView alloc] initWithFrame:[[UIScreen mainScreen] bounds]];
    root.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.view = root;

    self.titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.titleLabel.backgroundColor = [UIColor clearColor];
    self.titleLabel.text = @"RetroLive";
    self.titleLabel.textAlignment = NSTextAlignmentCenter;
    self.titleLabel.isAccessibilityElement = YES;

    self.subtitleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.subtitleLabel.backgroundColor = [UIColor clearColor];
    self.subtitleLabel.text = NSLocalizedString(@"onboarding.subtitle", nil);
    self.subtitleLabel.textAlignment = NSTextAlignmentCenter;
    self.subtitleLabel.numberOfLines = 0;

    if (!self.showingLocationPage) {
        UIView *liveFeature = [self featureViewWithNumber:@"1" titleKey:@"onboarding.feature.live.title"
            detailKey:@"onboarding.feature.live.detail"];
        UIView *localFeature = [self featureViewWithNumber:@"2" titleKey:@"onboarding.feature.local.title"
            detailKey:@"onboarding.feature.local.detail"];
        UIView *transferFeature = [self featureViewWithNumber:@"3" titleKey:@"onboarding.feature.transfer.title"
            detailKey:@"onboarding.feature.transfer.detail"];
        self.featureViews = [NSArray arrayWithObjects:liveFeature, localFeature, transferFeature, nil];

        if ([AVCaptureDevice respondsToSelector:@selector(requestAccessForMediaType:completionHandler:)]) {
            self.permissionLabel = [[UILabel alloc] initWithFrame:CGRectZero];
            self.permissionLabel.backgroundColor = [UIColor clearColor];
            self.permissionLabel.text = NSLocalizedString(@"onboarding.permission.ios7", nil);
            self.permissionLabel.textAlignment = NSTextAlignmentCenter;
            self.permissionLabel.numberOfLines = 0;
        }
    }

#if RLV_CLASSIC
    self.titleLabel.font = [UIFont fontWithName:@"HelveticaNeue-Light" size:36.0] ?: [UIFont systemFontOfSize:36.0];
    self.titleLabel.textColor = RLVOnboardingInkColor();
    self.subtitleLabel.font = [UIFont systemFontOfSize:15.0];
    self.subtitleLabel.textColor = [UIColor colorWithWhite:0.38 alpha:1.0];
    self.permissionLabel.font = [UIFont systemFontOfSize:10.0];
    self.permissionLabel.textColor = [UIColor colorWithWhite:0.52 alpha:1.0];
    self.continueButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.continueButton.backgroundColor = RLVOnboardingAccentColor();
    self.continueButton.layer.cornerRadius = 5.0;
    [self.continueButton setTitleColor:RLVOnboardingInkColor() forState:UIControlStateNormal];
    [self.continueButton setTitle:NSLocalizedString(@"onboarding.continue.ios7", nil) forState:UIControlStateNormal];
#else
    self.titleLabel.font = [UIFont boldSystemFontOfSize:34.0];
    self.titleLabel.textColor = [UIColor whiteColor];
    self.titleLabel.shadowColor = [UIColor blackColor];
    self.titleLabel.shadowOffset = CGSizeMake(0.0, -1.0);
    self.subtitleLabel.font = [UIFont systemFontOfSize:15.0];
    self.subtitleLabel.textColor = [UIColor colorWithWhite:0.82 alpha:1.0];
    self.permissionLabel.font = [UIFont systemFontOfSize:10.0];
    self.permissionLabel.textColor = [UIColor colorWithWhite:0.58 alpha:1.0];
    self.continueButton = RLVCreateMetalButton();
    [self.continueButton setTitle:NSLocalizedString(@"onboarding.continue.ios6", nil) forState:UIControlStateNormal];
#endif
    self.continueButton.accessibilityHint = NSLocalizedString(@"onboarding.continue.hint", nil);
    [self.continueButton addTarget:self action:@selector(continuePressed:) forControlEvents:UIControlEventTouchUpInside];

    self.contentScrollView = [[UIScrollView alloc] initWithFrame:CGRectZero];
    [root addSubview:self.contentScrollView];
    [self.contentScrollView addSubview:self.titleLabel];
    [self.contentScrollView addSubview:self.subtitleLabel];
    for (UIView *featureView in self.featureViews) [self.contentScrollView addSubview:featureView];
    if (self.permissionLabel) [root addSubview:self.permissionLabel];
    [root addSubview:self.continueButton];
    if (self.showingLocationPage) [self configureLocationPage];
}

- (void)configureLocationPage
{
    self.showingLocationPage = YES;
    self.requestingPermissions = NO;
    for (UIView *feature in self.featureViews) [feature removeFromSuperview];
    self.featureViews = nil;
    [self.permissionLabel removeFromSuperview];
    self.permissionLabel = nil;
    self.contentScrollView.contentOffset = CGPointZero;

    self.titleLabel.text = NSLocalizedString(@"onboarding.location.title", nil);
    self.titleLabel.numberOfLines = 0;
    self.titleLabel.font = RLVUsesFlatInterfaceStyle() ? [UIFont systemFontOfSize:26.0] : [UIFont boldSystemFontOfSize:26.0];
    self.subtitleLabel.text = NSLocalizedString(@"onboarding.location.detail", nil);
    self.continueButton.enabled = YES;
    self.continueButton.accessibilityHint = nil;
    self.continueButton.titleLabel.adjustsFontSizeToFitWidth = YES;
    [self.continueButton setTitle:NSLocalizedString(@"onboarding.location.enable", nil) forState:UIControlStateNormal];

    self.skipButton = [UIButton buttonWithType:UIButtonTypeCustom];
    self.skipButton.titleLabel.font = [UIFont systemFontOfSize:RLVUsesFlatInterfaceStyle() ? 13.0 : 14.0];
#if RLV_CLASSIC
    [self.skipButton setTitleColor:RLVOnboardingInkColor() forState:UIControlStateNormal];
#else
    [self.skipButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
#endif
    [self.skipButton setTitleColor:[UIColor grayColor] forState:UIControlStateHighlighted];
    [self.skipButton setTitle:NSLocalizedString(@"onboarding.location.skip", nil) forState:UIControlStateNormal];
    [self.skipButton addTarget:self action:@selector(finishOnboarding) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:self.skipButton];

    self.locationIcon = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 80, 80)];
    self.locationIcon.backgroundColor = RLVOnboardingAccentColor();
    self.locationIcon.layer.cornerRadius = 40.0;
    if (!RLVUsesFlatInterfaceStyle()) {
        self.locationIcon.layer.borderWidth = 2.0;
        self.locationIcon.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.45].CGColor;
        self.locationIcon.layer.shadowOpacity = 0.45;
        self.locationIcon.layer.shadowOffset = CGSizeMake(0, 2);
    }
    UIBezierPath *arrow = [UIBezierPath bezierPath];
    [arrow moveToPoint:CGPointMake(60, 19)];
    [arrow addLineToPoint:CGPointMake(43, 62)];
    [arrow addLineToPoint:CGPointMake(37, 43)];
    [arrow addLineToPoint:CGPointMake(18, 37)];
    [arrow closePath];
    CAShapeLayer *shape = [CAShapeLayer layer];
    shape.path = arrow.CGPath;
    shape.fillColor = RLVOnboardingInkColor().CGColor;
    [self.locationIcon.layer addSublayer:shape];
    [self.contentScrollView addSubview:self.locationIcon];
    [self.view setNeedsLayout];
    UIAccessibilityPostNotification(UIAccessibilityScreenChangedNotification, self.titleLabel);
}

- (UIView *)featureViewWithNumber:(NSString *)number titleKey:(NSString *)titleKey detailKey:(NSString *)detailKey
{
    UIView *view = [[UIView alloc] initWithFrame:CGRectZero];
#if RLV_CLASSIC
    view.backgroundColor = [UIColor whiteColor];
    view.layer.borderColor = [UIColor colorWithWhite:0.86 alpha:1.0].CGColor;
    view.layer.borderWidth = 0.5;
#else
    view.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.08];
    view.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.18].CGColor;
    view.layer.borderWidth = 1.0;
    view.layer.cornerRadius = 6.0;
    view.layer.shadowColor = [UIColor blackColor].CGColor;
    view.layer.shadowOpacity = 0.35;
    view.layer.shadowOffset = CGSizeMake(0.0, 1.0);
    view.layer.shadowRadius = 1.0;
#endif

    UILabel *badge = [[UILabel alloc] initWithFrame:CGRectZero];
    badge.tag = 101;
    badge.backgroundColor = RLVOnboardingAccentColor();
    badge.text = number;
    badge.textColor = RLVOnboardingInkColor();
    badge.font = [UIFont boldSystemFontOfSize:14.0];
    badge.textAlignment = NSTextAlignmentCenter;
    badge.layer.cornerRadius = 15.0;
    badge.clipsToBounds = YES;
    badge.isAccessibilityElement = NO;

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectZero];
    title.tag = 102;
    title.backgroundColor = [UIColor clearColor];
    title.text = NSLocalizedString(titleKey, nil);
    title.font = [UIFont boldSystemFontOfSize:14.0];
    title.numberOfLines = 0;
#if RLV_CLASSIC
    title.textColor = [UIColor colorWithWhite:0.16 alpha:1.0];
#else
    title.textColor = [UIColor whiteColor];
#endif

    UILabel *detail = [[UILabel alloc] initWithFrame:CGRectZero];
    detail.tag = 103;
    detail.backgroundColor = [UIColor clearColor];
    detail.text = NSLocalizedString(detailKey, nil);
    detail.font = [UIFont systemFontOfSize:11.0];
#if RLV_CLASSIC
    detail.textColor = [UIColor colorWithWhite:0.43 alpha:1.0];
#else
    detail.textColor = [UIColor colorWithWhite:0.74 alpha:1.0];
#endif
    detail.numberOfLines = 0;

    view.isAccessibilityElement = YES;
    view.accessibilityLabel = [NSString stringWithFormat:@"%@. %@", title.text, detail.text];
    [view addSubview:badge];
    [view addSubview:title];
    [view addSubview:detail];
    return view;
}

- (void)viewDidLayoutSubviews
{
    [super viewDidLayoutSubviews];
    CGRect bounds = self.view.bounds;
    CGFloat width = CGRectGetWidth(bounds);
    CGFloat height = CGRectGetHeight(bounds);
    BOOL compact = height <= 480.0;
    CGFloat horizontalMargin = 20.0;
    if (self.showingLocationPage) {
        CGFloat contentWidth = width - horizontalMargin * 2.0;
        CGFloat skipY = height - 44.0 - (compact ? 8.0 : 16.0);
        self.skipButton.frame = CGRectMake(horizontalMargin, skipY, contentWidth, 44.0);
        self.continueButton.frame = CGRectMake(horizontalMargin, skipY - 50.0, contentWidth, 46.0);
        CGFloat available = MAX(0.0, CGRectGetMinY(self.continueButton.frame) - 12.0);
        self.contentScrollView.frame = CGRectMake(0, 0, width, available);
        CGFloat titleHeight = ceil([self.titleLabel sizeThatFits:CGSizeMake(contentWidth, CGFLOAT_MAX)].height);
        CGFloat detailHeight = ceil([self.subtitleLabel sizeThatFits:CGSizeMake(contentWidth, CGFLOAT_MAX)].height);
        CGFloat top = MAX(20.0, floor((available - 80.0 - 24.0 - titleHeight - 14.0 - detailHeight) / 2.0));
        self.locationIcon.frame = CGRectMake(floor((width - 80.0) / 2.0), top, 80.0, 80.0);
        self.titleLabel.frame = CGRectMake(horizontalMargin, CGRectGetMaxY(self.locationIcon.frame) + 24.0,
            contentWidth, titleHeight);
        self.subtitleLabel.frame = CGRectMake(horizontalMargin, CGRectGetMaxY(self.titleLabel.frame) + 14.0,
            contentWidth, detailHeight);
        self.contentScrollView.contentSize = CGSizeMake(width, CGRectGetMaxY(self.subtitleLabel.frame) + 16.0);
        return;
    }
    CGFloat minimumFeatureHeight = compact ? 60.0 : 64.0;
    CGFloat featureGap = compact ? 7.0 : 10.0;
    CGFloat top = compact ? 20.0 : 38.0;

    self.titleLabel.frame = CGRectMake(horizontalMargin, top, width - horizontalMargin * 2.0, 42.0);
    CGFloat contentWidth = width - horizontalMargin * 2.0;
    CGFloat subtitleHeight = MAX(compact ? 34.0 : 40.0,
        ceil([self.subtitleLabel sizeThatFits:CGSizeMake(contentWidth, CGFLOAT_MAX)].height));
    self.subtitleLabel.frame = CGRectMake(horizontalMargin, CGRectGetMaxY(self.titleLabel.frame) + (compact ? 7.0 : 8.0),
        contentWidth, subtitleHeight);

    // The older UIKit layout is manual, so mirror the feature rows for Arabic.
    NSArray *localizations = [[NSBundle mainBundle] preferredLocalizations];
    NSString *localization = [localizations count] ? [localizations objectAtIndex:0] : @"en";
    BOOL rightToLeft = [NSLocale characterDirectionForLanguage:localization] == NSLocaleLanguageDirectionRightToLeft;

    CGFloat featureY = CGRectGetMaxY(self.subtitleLabel.frame) + (compact ? 14.0 : 18.0);
    for (UIView *featureView in self.featureViews) {
        UILabel *badge = (UILabel *)[featureView viewWithTag:101];
        UILabel *title = (UILabel *)[featureView viewWithTag:102];
        UILabel *detail = (UILabel *)[featureView viewWithTag:103];
        CGFloat textWidth = MAX(1.0, contentWidth - 64.0);
        CGFloat titleHeight = MAX(18.0, ceil([title sizeThatFits:CGSizeMake(textWidth, CGFLOAT_MAX)].height));
        CGFloat detailY = 8.0 + titleHeight + 3.0;
        CGFloat detailHeight = ceil([detail sizeThatFits:CGSizeMake(textWidth, CGFLOAT_MAX)].height);
        CGFloat featureHeight = MAX(minimumFeatureHeight, detailY + detailHeight + 5.0);
        featureView.frame = CGRectMake(horizontalMargin, featureY, contentWidth, featureHeight);
        badge.frame = CGRectMake(rightToLeft ? contentWidth - 42.0 : 12.0, (featureHeight - 30.0) * 0.5, 30.0, 30.0);
        CGFloat textX = rightToLeft ? 10.0 : 54.0;
        title.textAlignment = detail.textAlignment = rightToLeft ? NSTextAlignmentRight : NSTextAlignmentLeft;
        title.frame = CGRectMake(textX, 8.0, textWidth, titleHeight);
        detail.frame = CGRectMake(textX, detailY, textWidth, featureHeight - detailY - 4.0);
        featureY = CGRectGetMaxY(featureView.frame) + featureGap;
    }

    CGFloat buttonHeight = 46.0;
    CGFloat buttonY = height - buttonHeight - (compact ? 16.0 : 24.0);
    self.continueButton.frame = CGRectMake(horizontalMargin, buttonY, width - horizontalMargin * 2.0, buttonHeight);
    CGFloat footerTop = buttonY;
    if (self.permissionLabel) {
        CGFloat permissionHeight = MAX(24.0, ceil([self.permissionLabel sizeThatFits:CGSizeMake(contentWidth, CGFLOAT_MAX)].height));
        self.permissionLabel.frame = CGRectMake(horizontalMargin, buttonY - permissionHeight - 4.0,
            contentWidth, permissionHeight);
        footerTop = CGRectGetMinY(self.permissionLabel.frame);
    }
    self.contentScrollView.frame = CGRectMake(0.0, 0.0, width, MAX(0.0, footerTop - 6.0));
    self.contentScrollView.contentSize = CGSizeMake(width, featureY);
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

- (void)continuePressed:(id)sender
{
    (void)sender;
    if (self.requestingPermissions) return;
    self.requestingPermissions = YES;
    self.continueButton.enabled = NO;

    if (self.showingLocationPage) {
        [self requestLocation];
        return;
    }
    if (![AVCaptureDevice respondsToSelector:@selector(requestAccessForMediaType:completionHandler:)]) {
        [self advanceToLocation];
        return;
    }

    AVAuthorizationStatus cameraStatus = [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeVideo];
    if (cameraStatus == AVAuthorizationStatusDenied || cameraStatus == AVAuthorizationStatusRestricted) {
        self.requestingPermissions = NO;
        self.continueButton.enabled = YES;
        UIAlertView *alert = [[UIAlertView alloc] initWithTitle:NSLocalizedString(@"onboarding.camera.denied.title", nil)
            message:NSLocalizedString(@"onboarding.camera.denied.message", nil) delegate:nil
            cancelButtonTitle:NSLocalizedString(@"common.ok", nil) otherButtonTitles:nil];
        [alert show];
        return;
    }

    if (cameraStatus == AVAuthorizationStatusAuthorized) {
        [self requestMicrophone];
        return;
    }

    __weak RLVOnboardingViewController *controller = self;
    [AVCaptureDevice requestAccessForMediaType:AVMediaTypeVideo completionHandler:^(BOOL granted) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (granted) {
                [controller requestMicrophone];
            } else {
                controller.requestingPermissions = NO;
                controller.continueButton.enabled = YES;
                UIAlertView *alert = [[UIAlertView alloc] initWithTitle:NSLocalizedString(@"onboarding.camera.denied.title", nil)
                    message:NSLocalizedString(@"onboarding.camera.denied.message", nil) delegate:nil
                    cancelButtonTitle:NSLocalizedString(@"common.ok", nil) otherButtonTitles:nil];
                [alert show];
            }
        });
    }];
}

- (void)requestMicrophone
{
    AVAuthorizationStatus microphoneStatus = [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio];
    if (microphoneStatus != AVAuthorizationStatusNotDetermined) {
        [self advanceToLocation];
        return;
    }

    __weak RLVOnboardingViewController *controller = self;
    [AVCaptureDevice requestAccessForMediaType:AVMediaTypeAudio completionHandler:^(BOOL granted) {
        (void)granted;
        dispatch_async(dispatch_get_main_queue(), ^{ [controller advanceToLocation]; });
    }];
}

- (void)advanceToLocation
{
    if (![[self class] shouldOfferLocationAccess]) {
        [self finishOnboarding];
        return;
    }
    [UIView transitionWithView:self.view duration:0.25 options:UIViewAnimationOptionTransitionCrossDissolve
        animations:^{
            [self configureLocationPage];
            [self.view layoutIfNeeded];
        } completion:nil];
}

- (void)requestLocation
{
    if (![[self class] shouldOfferLocationAccess]) {
        [self finishOnboarding];
        return;
    }
    self.locationManager = [[CLLocationManager alloc] init];
    self.locationManager.delegate = self;
#if __IPHONE_OS_VERSION_MAX_ALLOWED >= 80000
    if ([self.locationManager respondsToSelector:@selector(requestWhenInUseAuthorization)]) {
        [self.locationManager requestWhenInUseAuthorization];
        return;
    }
#endif
    // iOS 6 and 7 present the authorization dialog on the first update request.
    [self.locationManager startUpdatingLocation];
}

- (void)locationManager:(CLLocationManager *)manager didChangeAuthorizationStatus:(CLAuthorizationStatus)status
{
    if (manager == self.locationManager && status != kCLAuthorizationStatusNotDetermined) {
        [self finishOnboarding];
    }
}

- (void)locationManager:(CLLocationManager *)manager didFailWithError:(NSError *)error
{
    if (manager == self.locationManager && [error.domain isEqualToString:kCLErrorDomain] &&
        error.code == kCLErrorDenied) [self finishOnboarding];
}

- (void)finishOnboarding
{
    self.locationManager.delegate = nil;
    [self.locationManager stopUpdatingLocation];
    self.locationManager = nil;
    self.continueButton.enabled = NO;
    self.skipButton.enabled = NO;
    [self.delegate onboardingViewControllerDidFinish:self];
}

@synthesize delegate = _delegate;

@end
