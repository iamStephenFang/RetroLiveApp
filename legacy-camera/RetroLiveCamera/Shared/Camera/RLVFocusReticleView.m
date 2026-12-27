#import "RLVFocusReticleView.h"
#import <QuartzCore/QuartzCore.h>

static const CGFloat RLVFocusReticleSize = 72.0;
static const NSTimeInterval RLVFocusReticleAutoHideDelay = 0.85;

@implementation RLVFocusReticleView
{
    UIView *_reticleView;
}

- (id)initWithFrame:(CGRect)frame
{
    self = [super initWithFrame:frame];
    if (!self) return nil;

    self.backgroundColor = [UIColor clearColor];
    self.clipsToBounds = YES;
    self.userInteractionEnabled = NO;
    self.isAccessibilityElement = NO;

    _reticleView = [[UIView alloc] initWithFrame:CGRectMake(0.0, 0.0, RLVFocusReticleSize, RLVFocusReticleSize)];
    _reticleView.backgroundColor = [UIColor clearColor];
    _reticleView.layer.borderColor = [UIColor colorWithRed:1.0 green:0.80 blue:0.0 alpha:1.0].CGColor;
    _reticleView.layer.borderWidth = 1.0;
    _reticleView.layer.cornerRadius = 1.0;
    _reticleView.userInteractionEnabled = NO;
    _reticleView.hidden = YES;
    [self addSubview:_reticleView];
    return self;
}

- (void)showAtPreviewPoint:(CGPoint)point
{
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(hideAnimated) object:nil];
    UIView *reticle = _reticleView;
    [reticle.layer removeAllAnimations];
    reticle.center = CGPointMake(point.x - CGRectGetMinX(self.frame), point.y - CGRectGetMinY(self.frame));
    reticle.hidden = NO;
    reticle.alpha = 1.0;
    reticle.transform = CGAffineTransformMakeScale(1.35, 1.35);
    [UIView animateWithDuration:0.16 delay:0.0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{ reticle.transform = CGAffineTransformIdentity; }
                     completion:nil];
    [self performSelector:@selector(hideAnimated) withObject:nil afterDelay:RLVFocusReticleAutoHideDelay];
}

- (void)hideAnimated
{
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(hideAnimated) object:nil];
    if (_reticleView.hidden) return;
    UIView *reticle = _reticleView;
    [UIView animateWithDuration:0.22 delay:0.0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{ reticle.alpha = 0.0; }
                     completion:^(BOOL finished) {
        if (finished) {
            reticle.hidden = YES;
            reticle.transform = CGAffineTransformIdentity;
        }
    }];
}

@end