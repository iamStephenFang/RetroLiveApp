#import "RLVLayout.h"
#import <QuartzCore/QuartzCore.h>

@interface RLVMetalButton : UIButton
@end

@implementation RLVMetalButton

- (void)drawRect:(CGRect)rect
{
    CGContextRef context = UIGraphicsGetCurrentContext();
    CGRect metalRect = CGRectInset(self.bounds, 1.5, 1.5);
    UIBezierPath *metalPath = [UIBezierPath bezierPathWithRoundedRect:metalRect cornerRadius:7.0];

    CGContextSaveGState(context);
    [metalPath addClip];

    BOOL pressed = self.highlighted;
    NSArray *colors = pressed
        ? @[(id)[UIColor colorWithWhite:0.67 alpha:1.0].CGColor,
            (id)[UIColor colorWithWhite:0.53 alpha:1.0].CGColor,
            (id)[UIColor colorWithWhite:0.40 alpha:1.0].CGColor]
        : @[(id)[UIColor colorWithWhite:0.96 alpha:1.0].CGColor,
            (id)[UIColor colorWithWhite:0.79 alpha:1.0].CGColor,
            (id)[UIColor colorWithWhite:0.59 alpha:1.0].CGColor];
    CGFloat locations[] = {0.0, 0.52, 1.0};
    CGGradientRef gradient = CGGradientCreateWithColors(NULL, (__bridge CFArrayRef)colors, locations);
    CGContextDrawLinearGradient(context, gradient, CGPointMake(0.0, CGRectGetMinY(metalRect)),
        CGPointMake(0.0, CGRectGetMaxY(metalRect)), 0);
    CGGradientRelease(gradient);

    CGContextRestoreGState(context);

    [[UIColor colorWithWhite:0.18 alpha:0.95] setStroke];
    metalPath.lineWidth = 1.0;
    [metalPath stroke];
    UIBezierPath *innerPath = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(metalRect, 1.0, 1.0)
        cornerRadius:6.0];
    [[UIColor colorWithWhite:1.0 alpha:pressed ? 0.20 : 0.62] setStroke];
    innerPath.lineWidth = 1.0;
    [innerPath stroke];

    [super drawRect:rect];
}

- (void)setHighlighted:(BOOL)highlighted
{
    [super setHighlighted:highlighted];
    [self setNeedsDisplay];
}

- (void)setEnabled:(BOOL)enabled
{
    [super setEnabled:enabled];
    self.alpha = enabled ? 1.0 : 0.52;
    [self setNeedsDisplay];
}

@end

void RLVPrepareViewsForAutoLayout(NSArray *views)
{
    for (UIView *view in views) view.translatesAutoresizingMaskIntoConstraints = NO;
}

void RLVAddVisualConstraints(UIView *container, NSDictionary *views, NSArray *formats)
{
    for (NSString *format in formats) {
        [container addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:format
            options:0 metrics:nil views:views]];
    }
}

void RLVPinViewToEdges(UIView *view, UIView *container)
{
    RLVPrepareViewsForAutoLayout(@[view]);
    RLVAddVisualConstraints(container, @{@"view": view}, @[@"H:|[view]|", @"V:|[view]|"]);
}

void RLVAlignViews(UIView *container, UIView *firstView, NSLayoutAttribute firstAttribute,
                   UIView *secondView, NSLayoutAttribute secondAttribute)
{
    [container addConstraint:[NSLayoutConstraint constraintWithItem:firstView attribute:firstAttribute
        relatedBy:NSLayoutRelationEqual toItem:secondView attribute:secondAttribute multiplier:1 constant:0]];
}

CGSize RLVTextSizeWithFont(NSString *text, UIFont *font)
{
    if ([text respondsToSelector:@selector(sizeWithAttributes:)]) {
        return [text sizeWithAttributes:@{NSFontAttributeName: font}];
    }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    CGSize size = [text sizeWithFont:font];
#pragma clang diagnostic pop
    return size;
}

BOOL RLVUsesFlatInterfaceStyle(void)
{
    return [[UIToolbar class] instancesRespondToSelector:@selector(setBarTintColor:)];
}

UIImage *RLVTintedInterfaceImage(UIImage *image, UIColor *color)
{
    if (!image) return nil;
    UIGraphicsBeginImageContextWithOptions(image.size, NO, image.scale);
    CGRect rect = CGRectMake(0.0, 0.0, image.size.width, image.size.height);
    [color setFill];
    UIRectFill(rect);
    [image drawInRect:rect blendMode:kCGBlendModeDestinationIn alpha:1.0];
    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

UIImage *RLVLiveControlBackgroundImage(BOOL flatInterface, BOOL active)
{
    CGSize size = CGSizeMake(36.0, 32.0);
    UIGraphicsBeginImageContextWithOptions(size, NO, 0.0);
    CGContextRef context = UIGraphicsGetCurrentContext();
    CGRect bounds = CGRectInset(CGRectMake(0.0, 0.0, size.width, size.height), 0.5, 0.5);
    UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:bounds cornerRadius:15.5];
    CGContextSaveGState(context);
    [path addClip];
    if (flatInterface) {
        UIColor *fill = active ? [UIColor colorWithWhite:1.0 alpha:0.92]
                               : [UIColor colorWithWhite:0.0 alpha:0.58];
        CGContextSetFillColorWithColor(context, fill.CGColor);
        CGContextFillRect(context, bounds);
    } else {
        NSArray *colors = active
            ? @[(id)[UIColor colorWithRed:1.0 green:0.88 blue:0.34 alpha:1.0].CGColor,
                (id)[UIColor colorWithRed:0.78 green:0.45 blue:0.02 alpha:1.0].CGColor]
            : @[(id)[UIColor colorWithWhite:0.38 alpha:0.96].CGColor,
                (id)[UIColor colorWithWhite:0.06 alpha:0.96].CGColor];
        CGGradientRef gradient = CGGradientCreateWithColors(NULL, (__bridge CFArrayRef)colors, NULL);
        CGContextDrawLinearGradient(context, gradient, CGPointMake(0.0, 0.0),
            CGPointMake(0.0, size.height), 0);
        CGGradientRelease(gradient);
        CGContextSetFillColorWithColor(context, [UIColor colorWithWhite:1.0 alpha:0.18].CGColor);
        CGContextFillRect(context, CGRectMake(1.0, 1.0, size.width - 2.0, size.height * 0.46));
    }
    CGContextRestoreGState(context);
    UIColor *stroke = flatInterface ? [UIColor colorWithWhite:1.0 alpha:0.48]
                                    : [UIColor colorWithWhite:1.0 alpha:0.72];
    [stroke setStroke];
    path.lineWidth = 1.0;
    [path stroke];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return [image resizableImageWithCapInsets:UIEdgeInsetsMake(0.0, 17.0, 0.0, 17.0)];
}

UIButton *RLVCreateMetalButton(void)
{
    RLVMetalButton *button = [RLVMetalButton buttonWithType:UIButtonTypeCustom];
    button.backgroundColor = [UIColor clearColor];
    button.opaque = NO;
    button.titleLabel.font = [UIFont boldSystemFontOfSize:17.0];
    button.titleLabel.shadowOffset = CGSizeMake(0.0, 1.0);
    [button setTitleColor:[UIColor colorWithWhite:0.12 alpha:1.0] forState:UIControlStateNormal];
    [button setTitleColor:[UIColor colorWithWhite:0.08 alpha:1.0] forState:UIControlStateHighlighted];
    [button setTitleShadowColor:[UIColor colorWithWhite:1.0 alpha:0.68] forState:UIControlStateNormal];
    [button setTitleShadowColor:[UIColor colorWithWhite:1.0 alpha:0.30] forState:UIControlStateHighlighted];
    button.layer.shadowColor = [UIColor blackColor].CGColor;
    button.layer.shadowOpacity = 0.42;
    button.layer.shadowOffset = CGSizeMake(0.0, 1.0);
    button.layer.shadowRadius = 1.5;
    return button;
}

@interface RLVCameraLayout ()
@property (nonatomic, weak) UIView *topChromeView;
@property (nonatomic, weak) UIView *bottomChromeView;
@property (nonatomic, strong) NSLayoutConstraint *flashLeadingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *flashTrailingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *aspectLeadingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *aspectTrailingConstraint;
@property (nonatomic, weak) UIView *flashButton;
@property (nonatomic, weak) UIView *livePhotoButton;
@property (nonatomic, weak) UIView *aspectRatioButton;
@property (nonatomic, weak) UIView *filterButton;
@property (nonatomic, strong) UIView *distributionSpacer1;
@property (nonatomic, strong) UIView *distributionSpacer2;
@property (nonatomic, strong) UIView *distributionSpacer3;
@property (nonatomic, strong) NSArray *distributionConstraints;
@property (nonatomic, strong) NSArray *collapsedSpacerConstraints;
@property (nonatomic, strong) NSLayoutConstraint *hiddenFilterCenterConstraint;
@property (nonatomic, strong) NSLayoutConstraint *thumbnailLeadingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *thumbnailTrailingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *switchLeadingConstraint;
@property (nonatomic, strong) NSLayoutConstraint *switchTrailingConstraint;
@property (nonatomic, assign) BOOL cornerControlsMirrored;
@property (nonatomic, assign) BOOL filterControlVisible;
@end

@implementation RLVCameraLayout

- (id)init
{
    self = [super init];
    if (self) {
        _filterControlVisible = YES;
    }
    return self;
}

- (NSArray *)controlDistributionConstraintsForMirrored:(BOOL)mirrored
{
    NSArray *sequence = nil;
    if (self.filterControlVisible) {
        sequence = mirrored
            ? @[self.aspectRatioButton, self.distributionSpacer1, self.filterButton,
                self.distributionSpacer2, self.livePhotoButton, self.distributionSpacer3, self.flashButton]
            : @[self.flashButton, self.distributionSpacer1, self.livePhotoButton,
                self.distributionSpacer2, self.filterButton, self.distributionSpacer3, self.aspectRatioButton];
    } else {
        sequence = mirrored
            ? @[self.aspectRatioButton, self.distributionSpacer1, self.livePhotoButton,
                self.distributionSpacer3, self.flashButton]
            : @[self.flashButton, self.distributionSpacer1, self.livePhotoButton,
                self.distributionSpacer3, self.aspectRatioButton];
    }
    NSMutableArray *constraints = [NSMutableArray array];
    for (NSUInteger index = 0; index + 2 < [sequence count]; index += 2) {
        UIView *leadingView = [sequence objectAtIndex:index];
        UIView *spacer = [sequence objectAtIndex:index + 1];
        UIView *trailingView = [sequence objectAtIndex:index + 2];
        [constraints addObject:[NSLayoutConstraint constraintWithItem:spacer
            attribute:NSLayoutAttributeLeading relatedBy:NSLayoutRelationEqual toItem:leadingView
            attribute:NSLayoutAttributeTrailing multiplier:1.0 constant:0.0]];
        [constraints addObject:[NSLayoutConstraint constraintWithItem:trailingView
            attribute:NSLayoutAttributeLeading relatedBy:NSLayoutRelationEqual toItem:spacer
            attribute:NSLayoutAttributeTrailing multiplier:1.0 constant:0.0]];
        if (index > 0) {
            [constraints addObject:[NSLayoutConstraint constraintWithItem:spacer
                attribute:NSLayoutAttributeWidth relatedBy:NSLayoutRelationEqual toItem:self.distributionSpacer1
                attribute:NSLayoutAttributeWidth multiplier:1.0 constant:0.0]];
        }
    }
    return constraints;
}

- (void)setCornerControlsMirrored:(BOOL)mirrored
{
    if (_cornerControlsMirrored == mirrored) return;
    _cornerControlsMirrored = mirrored;
    UIView *top = self.topChromeView;
    UIView *bottom = self.bottomChromeView;
    if (!top || !bottom) return;
    [top removeConstraints:@[self.flashLeadingConstraint, self.flashTrailingConstraint,
        self.aspectLeadingConstraint, self.aspectTrailingConstraint]];
    if (self.distributionConstraints) [top removeConstraints:self.distributionConstraints];
    [bottom removeConstraints:@[self.thumbnailLeadingConstraint, self.thumbnailTrailingConstraint,
        self.switchLeadingConstraint, self.switchTrailingConstraint]];
    [top addConstraints:mirrored
        ? @[self.flashTrailingConstraint, self.aspectLeadingConstraint]
        : @[self.flashLeadingConstraint, self.aspectTrailingConstraint]];
    self.distributionConstraints = [self controlDistributionConstraintsForMirrored:mirrored];
    [top addConstraints:self.distributionConstraints];
    [bottom addConstraints:mirrored
        ? @[self.thumbnailTrailingConstraint, self.switchLeadingConstraint]
        : @[self.thumbnailLeadingConstraint, self.switchTrailingConstraint]];
}

- (void)setFilterControlVisible:(BOOL)visible
{
    if (_filterControlVisible == visible) return;
    _filterControlVisible = visible;
    self.filterButton.hidden = !visible;
    UIView *top = self.topChromeView;
    if (!top) return;
    if (self.distributionConstraints) [top removeConstraints:self.distributionConstraints];
    if (self.collapsedSpacerConstraints) {
        [top removeConstraints:self.collapsedSpacerConstraints];
        self.collapsedSpacerConstraints = nil;
    }
    if (self.hiddenFilterCenterConstraint) {
        [top removeConstraint:self.hiddenFilterCenterConstraint];
        self.hiddenFilterCenterConstraint = nil;
    }
    self.distributionConstraints = [self controlDistributionConstraintsForMirrored:self.cornerControlsMirrored];
    [top addConstraints:self.distributionConstraints];
    if (!visible) {
        self.collapsedSpacerConstraints = @[
            [NSLayoutConstraint constraintWithItem:self.distributionSpacer2
                attribute:NSLayoutAttributeWidth relatedBy:NSLayoutRelationEqual toItem:nil
                attribute:NSLayoutAttributeNotAnAttribute multiplier:1.0 constant:0.0],
            [NSLayoutConstraint constraintWithItem:self.distributionSpacer2
                attribute:NSLayoutAttributeLeading relatedBy:NSLayoutRelationEqual toItem:self.livePhotoButton
                attribute:NSLayoutAttributeTrailing multiplier:1.0 constant:0.0]
        ];
        [top addConstraints:self.collapsedSpacerConstraints];
        self.hiddenFilterCenterConstraint = [NSLayoutConstraint constraintWithItem:self.filterButton
            attribute:NSLayoutAttributeCenterX relatedBy:NSLayoutRelationEqual toItem:top
            attribute:NSLayoutAttributeCenterX multiplier:1.0 constant:0.0];
        [top addConstraint:self.hiddenFilterCenterConstraint];
    }
}

@end

RLVCameraLayout *RLVInstallCameraLayout(UIView *rootView, UIView *previewView,
    UIView *topChromeView, UIView *bottomChromeView, UIView *flashButton, UIView *livePhotoButton,
    UIView *aspectRatioButton, UIView *filterButton, UIView *thumbnailButton, UIView *shutterButton,
    CGSize shutterSize, CGFloat bottomHeight, CGFloat sideControlSize, UIView *cameraSwitchButton)
{
    RLVPrepareViewsForAutoLayout(@[previewView, topChromeView, bottomChromeView, flashButton,
        livePhotoButton, aspectRatioButton, filterButton, thumbnailButton, shutterButton, cameraSwitchButton]);
    RLVAddVisualConstraints(rootView,
        @{@"preview": previewView, @"top": topChromeView, @"bottom": bottomChromeView},
        @[@"H:|[top]|", @"H:|[preview]|", @"H:|[bottom]|",
          [NSString stringWithFormat:@"V:|[top(44)][preview][bottom(%.0f)]|", bottomHeight]]);
    // Position the top controls with explicit sizes and edge constraints so the
    // portrait-locked rotation transforms never leave Auto Layout with stale frames.
    [topChromeView addConstraints:@[
        [NSLayoutConstraint constraintWithItem:flashButton attribute:NSLayoutAttributeWidth
            relatedBy:NSLayoutRelationEqual toItem:nil attribute:NSLayoutAttributeNotAnAttribute
            multiplier:1.0 constant:44.0],
        [NSLayoutConstraint constraintWithItem:flashButton attribute:NSLayoutAttributeHeight
            relatedBy:NSLayoutRelationEqual toItem:nil attribute:NSLayoutAttributeNotAnAttribute
            multiplier:1.0 constant:44.0],
        [NSLayoutConstraint constraintWithItem:livePhotoButton attribute:NSLayoutAttributeWidth
            relatedBy:NSLayoutRelationEqual toItem:nil attribute:NSLayoutAttributeNotAnAttribute
            multiplier:1.0 constant:44.0],
        [NSLayoutConstraint constraintWithItem:livePhotoButton attribute:NSLayoutAttributeHeight
            relatedBy:NSLayoutRelationEqual toItem:nil attribute:NSLayoutAttributeNotAnAttribute
            multiplier:1.0 constant:44.0],
        [NSLayoutConstraint constraintWithItem:aspectRatioButton attribute:NSLayoutAttributeWidth
            relatedBy:NSLayoutRelationEqual toItem:nil attribute:NSLayoutAttributeNotAnAttribute
            multiplier:1.0 constant:44.0],
        [NSLayoutConstraint constraintWithItem:aspectRatioButton attribute:NSLayoutAttributeHeight
            relatedBy:NSLayoutRelationEqual toItem:nil attribute:NSLayoutAttributeNotAnAttribute
            multiplier:1.0 constant:44.0],
        [NSLayoutConstraint constraintWithItem:filterButton attribute:NSLayoutAttributeWidth
            relatedBy:NSLayoutRelationEqual toItem:nil attribute:NSLayoutAttributeNotAnAttribute
            multiplier:1.0 constant:44.0],
        [NSLayoutConstraint constraintWithItem:filterButton attribute:NSLayoutAttributeHeight
            relatedBy:NSLayoutRelationEqual toItem:nil attribute:NSLayoutAttributeNotAnAttribute
            multiplier:1.0 constant:44.0]]];
    RLVAlignViews(topChromeView, flashButton, NSLayoutAttributeCenterY, topChromeView, NSLayoutAttributeCenterY);
    RLVAlignViews(topChromeView, livePhotoButton, NSLayoutAttributeCenterY, topChromeView, NSLayoutAttributeCenterY);
    RLVAlignViews(topChromeView, aspectRatioButton, NSLayoutAttributeCenterY, topChromeView, NSLayoutAttributeCenterY);
    RLVAlignViews(topChromeView, filterButton, NSLayoutAttributeCenterY, topChromeView, NSLayoutAttributeCenterY);
    NSArray *spacers = @[
        [[UIView alloc] initWithFrame:CGRectZero],
        [[UIView alloc] initWithFrame:CGRectZero],
        [[UIView alloc] initWithFrame:CGRectZero]
    ];
    for (UIView *spacer in spacers) {
        spacer.backgroundColor = [UIColor clearColor];
        spacer.userInteractionEnabled = NO;
        spacer.hidden = YES;
        RLVPrepareViewsForAutoLayout(@[spacer]);
        [topChromeView addSubview:spacer];
        [topChromeView addConstraint:[NSLayoutConstraint constraintWithItem:spacer
            attribute:NSLayoutAttributeHeight relatedBy:NSLayoutRelationEqual toItem:nil
            attribute:NSLayoutAttributeNotAnAttribute multiplier:1.0 constant:1.0]];
        RLVAlignViews(topChromeView, spacer, NSLayoutAttributeCenterY,
            topChromeView, NSLayoutAttributeCenterY);
    }
    RLVAddVisualConstraints(bottomChromeView,
        @{@"thumbnail": thumbnailButton, @"shutter": shutterButton, @"switch": cameraSwitchButton},
        @[[NSString stringWithFormat:@"V:[thumbnail(%.0f)]", sideControlSize],
          [NSString stringWithFormat:@"V:[switch(%.0f)]", sideControlSize]]);
    [bottomChromeView addConstraints:@[
        [NSLayoutConstraint constraintWithItem:thumbnailButton attribute:NSLayoutAttributeWidth
            relatedBy:NSLayoutRelationEqual toItem:nil attribute:NSLayoutAttributeNotAnAttribute
            multiplier:1.0 constant:sideControlSize],
        [NSLayoutConstraint constraintWithItem:cameraSwitchButton attribute:NSLayoutAttributeWidth
            relatedBy:NSLayoutRelationEqual toItem:nil attribute:NSLayoutAttributeNotAnAttribute
            multiplier:1.0 constant:sideControlSize]]];
    CGFloat topInset = 14.0 + (sideControlSize - 44.0) * 0.5;
    RLVCameraLayout *cameraLayout = [[RLVCameraLayout alloc] init];
    cameraLayout.topChromeView = topChromeView;
    cameraLayout.bottomChromeView = bottomChromeView;
    cameraLayout.flashLeadingConstraint = [NSLayoutConstraint constraintWithItem:flashButton
        attribute:NSLayoutAttributeLeading relatedBy:NSLayoutRelationEqual toItem:topChromeView
        attribute:NSLayoutAttributeLeading multiplier:1.0 constant:topInset];
    cameraLayout.flashTrailingConstraint = [NSLayoutConstraint constraintWithItem:flashButton
        attribute:NSLayoutAttributeTrailing relatedBy:NSLayoutRelationEqual toItem:topChromeView
        attribute:NSLayoutAttributeTrailing multiplier:1.0 constant:-topInset];
    cameraLayout.aspectLeadingConstraint = [NSLayoutConstraint constraintWithItem:aspectRatioButton
        attribute:NSLayoutAttributeLeading relatedBy:NSLayoutRelationEqual toItem:topChromeView
        attribute:NSLayoutAttributeLeading multiplier:1.0 constant:topInset];
    cameraLayout.aspectTrailingConstraint = [NSLayoutConstraint constraintWithItem:aspectRatioButton
        attribute:NSLayoutAttributeTrailing relatedBy:NSLayoutRelationEqual toItem:topChromeView
        attribute:NSLayoutAttributeTrailing multiplier:1.0 constant:-topInset];
    cameraLayout.flashButton = flashButton;
    cameraLayout.livePhotoButton = livePhotoButton;
    cameraLayout.aspectRatioButton = aspectRatioButton;
    cameraLayout.filterButton = filterButton;
    cameraLayout.distributionSpacer1 = [spacers objectAtIndex:0];
    cameraLayout.distributionSpacer2 = [spacers objectAtIndex:1];
    cameraLayout.distributionSpacer3 = [spacers objectAtIndex:2];
    cameraLayout.thumbnailLeadingConstraint = [NSLayoutConstraint constraintWithItem:thumbnailButton
        attribute:NSLayoutAttributeLeading relatedBy:NSLayoutRelationEqual toItem:bottomChromeView
        attribute:NSLayoutAttributeLeading multiplier:1.0 constant:14.0];
    cameraLayout.thumbnailTrailingConstraint = [NSLayoutConstraint constraintWithItem:thumbnailButton
        attribute:NSLayoutAttributeTrailing relatedBy:NSLayoutRelationEqual toItem:bottomChromeView
        attribute:NSLayoutAttributeTrailing multiplier:1.0 constant:-14.0];
    cameraLayout.switchLeadingConstraint = [NSLayoutConstraint constraintWithItem:cameraSwitchButton
        attribute:NSLayoutAttributeLeading relatedBy:NSLayoutRelationEqual toItem:bottomChromeView
        attribute:NSLayoutAttributeLeading multiplier:1.0 constant:14.0];
    cameraLayout.switchTrailingConstraint = [NSLayoutConstraint constraintWithItem:cameraSwitchButton
        attribute:NSLayoutAttributeTrailing relatedBy:NSLayoutRelationEqual toItem:bottomChromeView
        attribute:NSLayoutAttributeTrailing multiplier:1.0 constant:-14.0];
    [topChromeView addConstraints:@[cameraLayout.flashLeadingConstraint,
        cameraLayout.aspectTrailingConstraint]];
    cameraLayout.distributionConstraints = [cameraLayout controlDistributionConstraintsForMirrored:NO];
    [topChromeView addConstraints:cameraLayout.distributionConstraints];
    [bottomChromeView addConstraints:@[cameraLayout.thumbnailLeadingConstraint,
        cameraLayout.switchTrailingConstraint]];
    [bottomChromeView addConstraint:[NSLayoutConstraint constraintWithItem:shutterButton
        attribute:NSLayoutAttributeWidth relatedBy:NSLayoutRelationEqual toItem:nil
        attribute:NSLayoutAttributeNotAnAttribute multiplier:1.0 constant:shutterSize.width]];
    [bottomChromeView addConstraint:[NSLayoutConstraint constraintWithItem:shutterButton
        attribute:NSLayoutAttributeHeight relatedBy:NSLayoutRelationEqual toItem:nil
        attribute:NSLayoutAttributeNotAnAttribute multiplier:1.0 constant:shutterSize.height]];
    RLVAlignViews(bottomChromeView, thumbnailButton, NSLayoutAttributeCenterY,
        bottomChromeView, NSLayoutAttributeCenterY);
    RLVAlignViews(bottomChromeView, shutterButton, NSLayoutAttributeCenterX,
        bottomChromeView, NSLayoutAttributeCenterX);
    RLVAlignViews(bottomChromeView, shutterButton, NSLayoutAttributeCenterY,
        bottomChromeView, NSLayoutAttributeCenterY);
    RLVAlignViews(bottomChromeView, cameraSwitchButton, NSLayoutAttributeCenterY,
        bottomChromeView, NSLayoutAttributeCenterY);
    return cameraLayout;
}
