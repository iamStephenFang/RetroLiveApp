#import "RLVLiveCaptureIndicatorView.h"
#import "RLVLayout.h"
#import <QuartzCore/QuartzCore.h>

static const NSTimeInterval RLVLiveCaptureIndicatorDisplayDuration = 1.7;

@implementation RLVLiveCaptureIndicatorView

- (id)initWithFrame:(CGRect)frame
{
    self = [super initWithFrame:frame];
    if (!self) return nil;

    self.backgroundColor = [UIColor colorWithRed:1.0 green:0.80 blue:0.0 alpha:0.96];
    self.layer.cornerRadius = 9.0;
    self.hidden = YES;
    self.isAccessibilityElement = YES;
    self.accessibilityLabel = NSLocalizedString(@"camera.live.capturing", nil);

    UILabel *label = [[UILabel alloc] initWithFrame:CGRectZero];
    label.backgroundColor = [UIColor clearColor];
    label.text = NSLocalizedString(@"asset.live.badge.live", nil);
    label.textColor = [UIColor colorWithWhite:0.10 alpha:1.0];
    label.font = [UIFont boldSystemFontOfSize:13.0];
    label.textAlignment = NSTextAlignmentCenter;
    label.isAccessibilityElement = NO;
    [self addSubview:label];

    RLVPrepareViewsForAutoLayout(@[label]);
    RLVAddVisualConstraints(self, @{@"label": label}, @[@"H:|-6-[label]-6-|", @"V:|[label]|"]);
    CGFloat indicatorWidth = ceil(RLVTextSizeWithFont(label.text, label.font).width + 12.0);
    self.bounds = CGRectMake(0.0, 0.0, indicatorWidth, 28.0);
    return self;
}

- (void)layoutInPreviewFrame:(CGRect)previewFrame topDirection:(CGPoint)topDirection
{
    CGFloat edgeInset = 12.0 + CGRectGetHeight(self.bounds) * 0.5;
    self.center = CGPointMake(
        CGRectGetMidX(previewFrame) + topDirection.x * (CGRectGetWidth(previewFrame) * 0.5 - edgeInset),
        CGRectGetMidY(previewFrame) + topDirection.y * (CGRectGetHeight(previewFrame) * 0.5 - edgeInset));
}

- (void)flash
{
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(hideAnimated) object:nil];
    self.hidden = NO;
    self.alpha = 1.0;
    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification,
        NSLocalizedString(@"camera.live.capturing", nil));
    [self performSelector:@selector(hideAnimated) withObject:nil
               afterDelay:RLVLiveCaptureIndicatorDisplayDuration];
}

- (void)hideAnimated
{
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(hideAnimated) object:nil];
    if (self.hidden) return;
    __weak RLVLiveCaptureIndicatorView *indicator = self;
    [UIView animateWithDuration:0.18 animations:^{ indicator.alpha = 0.0; }
                     completion:^(BOOL finished) {
        if (finished) indicator.hidden = YES;
    }];
}

@end