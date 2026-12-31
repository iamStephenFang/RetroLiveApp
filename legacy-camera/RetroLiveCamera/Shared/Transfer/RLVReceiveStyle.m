#import "RLVReceiveStyle.h"
#import <QuartzCore/QuartzCore.h>

@implementation RLVReceiveStyle

+ (UIColor *)accentColor
{
    return [UIColor colorWithRed:1.0 green:0.78 blue:0.0 alpha:1.0];
}

+ (UIColor *)canvasColor
{
    return [UIColor colorWithWhite:0.08 alpha:1.0];
}

+ (UIColor *)cardColor
{
    return [UIColor colorWithWhite:0.14 alpha:1.0];
}

+ (UIColor *)cardHighlightedColor
{
    return [UIColor colorWithWhite:0.22 alpha:1.0];
}

+ (UIColor *)panelColor
{
    return [UIColor colorWithWhite:0.115 alpha:1.0];
}

+ (UIColor *)fieldColor
{
    return [UIColor colorWithWhite:0.05 alpha:1.0];
}

+ (UIColor *)mutedInkColor
{
    return [UIColor colorWithWhite:0.68 alpha:1.0];
}

+ (UIColor *)faintInkColor
{
    return [UIColor colorWithWhite:0.46 alpha:1.0];
}

+ (UIColor *)successColor
{
    return [UIColor colorWithRed:0.29 green:0.80 blue:0.47 alpha:1.0];
}

+ (UIColor *)failureColor
{
    return [UIColor colorWithRed:1.0 green:0.38 blue:0.34 alpha:1.0];
}

+ (UIImage *)photoPlaceholderImageWithColor:(UIColor *)color
{
    CGSize size = CGSizeMake(32.0, 32.0);
    UIGraphicsBeginImageContextWithOptions(size, NO, 0.0);
    [color setStroke];
    [color setFill];

    UIBezierPath *frame = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(3.5, 5.5, 25.0, 21.0)
        cornerRadius:3.5];
    frame.lineWidth = 1.8;
    [frame stroke];

    UIBezierPath *sun = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(9.0, 10.5, 4.4, 4.4)];
    [sun fill];

    UIBezierPath *mountain = [UIBezierPath bezierPath];
    [mountain moveToPoint:CGPointMake(6.0, 22.0)];
    [mountain addLineToPoint:CGPointMake(12.5, 15.5)];
    [mountain addLineToPoint:CGPointMake(17.0, 19.5)];
    [mountain addLineToPoint:CGPointMake(20.8, 15.5)];
    [mountain addLineToPoint:CGPointMake(26.0, 22.0)];
    mountain.lineWidth = 1.8;
    mountain.lineCapStyle = kCGLineCapRound;
    mountain.lineJoinStyle = kCGLineJoinRound;
    [mountain stroke];

    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

@end

@implementation RLVReceivePillLabel

- (id)initWithFrame:(CGRect)frame
{
    self = [super initWithFrame:frame];
    if (self) {
        self.textAlignment = NSTextAlignmentCenter;
        self.backgroundColor = [UIColor clearColor];
        self.opaque = NO;
        self.layer.cornerRadius = 4.0;
        self.layer.masksToBounds = YES;
    }
    return self;
}

- (CGSize)sizeThatFits:(CGSize)size
{
    CGSize textSize = [super sizeThatFits:size];
    return CGSizeMake(textSize.width + self.textInsets.left + self.textInsets.right,
        textSize.height + self.textInsets.top + self.textInsets.bottom);
}

- (void)drawTextInRect:(CGRect)rect
{
    [super drawTextInRect:UIEdgeInsetsInsetRect(rect, self.textInsets)];
}

@end
