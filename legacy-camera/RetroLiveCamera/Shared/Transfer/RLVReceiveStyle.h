#import <UIKit/UIKit.h>

/// Shared appearance for Legacy and Classic receive screens.
@interface RLVReceiveStyle : NSObject

+ (UIColor *)accentColor;
+ (UIColor *)canvasColor;
+ (UIColor *)cardColor;
+ (UIColor *)cardHighlightedColor;
+ (UIColor *)panelColor;
+ (UIColor *)fieldColor;
+ (UIColor *)mutedInkColor;
+ (UIColor *)faintInkColor;
+ (UIColor *)successColor;
+ (UIColor *)failureColor;

+ (UIImage *)photoPlaceholderImageWithColor:(UIColor *)color;

@end

/// A label with symmetric text padding and a rounded background, used for small
/// Live and status pills that stay legible over photo thumbnails.
@interface RLVReceivePillLabel : UILabel

@property (nonatomic, assign) UIEdgeInsets textInsets;

@end
