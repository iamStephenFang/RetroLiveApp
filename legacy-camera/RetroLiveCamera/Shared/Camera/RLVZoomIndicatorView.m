#import "RLVZoomIndicatorView.h"
#import <QuartzCore/QuartzCore.h>

@implementation RLVZoomIndicatorView

- (id)initWithFrame:(CGRect)frame
{
    self = [super initWithFrame:frame];
    if (!self) return nil;

    self.backgroundColor = [UIColor colorWithWhite:0.05 alpha:0.72];
    [self setTitleColor:[UIColor colorWithRed:1.0 green:0.80 blue:0.0 alpha:1.0]
               forState:UIControlStateNormal];
    self.titleLabel.font = [UIFont boldSystemFontOfSize:12.0];
    self.contentHorizontalAlignment = UIControlContentHorizontalAlignmentCenter;
    self.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
    self.titleEdgeInsets = UIEdgeInsetsMake(1.0, 0.0, -1.0, 0.0);
    self.layer.cornerRadius = 20.0;
    self.clipsToBounds = YES;
    self.hidden = YES;
    self.accessibilityLabel = NSLocalizedString(@"camera.zoom.reset", nil);
    return self;
}

- (void)setZoomFactor:(CGFloat)zoomFactor
{
    [self setTitle:[NSString stringWithFormat:@"%.1f\u00d7", zoomFactor]
          forState:UIControlStateNormal];
    self.accessibilityValue = [NSString stringWithFormat:
        NSLocalizedString(@"camera.zoom.value", nil), zoomFactor];
}

- (void)show
{
    [self.layer removeAllAnimations];
    self.hidden = NO;
    self.alpha = 1.0;
}

- (void)hideAnimated
{
    if (self.hidden) return;
    __weak RLVZoomIndicatorView *indicator = self;
    [UIView animateWithDuration:0.18 animations:^{ indicator.alpha = 0.0; }
                     completion:^(BOOL finished) {
        if (finished) indicator.hidden = YES;
    }];
}

@end