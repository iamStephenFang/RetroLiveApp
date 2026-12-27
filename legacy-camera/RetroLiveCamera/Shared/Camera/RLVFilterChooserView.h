#import <UIKit/UIKit.h>
#import "RLVCameraFilter.h"

@class RLVFilterChooserView;

@protocol RLVFilterChooserViewDelegate <NSObject>
@optional
- (void)filterChooserView:(RLVFilterChooserView *)chooserView didSelectFilter:(RLVCameraFilter)filter;
/// Called when the user drags the strip downward to dismiss it.
- (void)filterChooserViewDidRequestClose:(RLVFilterChooserView *)chooserView;
@end

/// Horizontal strip of filter swatches modelled after the iOS 7 camera
/// filter chooser. Tapping a cell selects that filter directly.
@interface RLVFilterChooserView : UIView

@property (nonatomic, weak) id<RLVFilterChooserViewDelegate> delegate;
@property (nonatomic, assign) RLVCameraFilter selectedFilter;
/// Disables scrolling and cell taps without changing appearance.
@property (nonatomic, assign, getter=isInteractionEnabled) BOOL interactionEnabled;
/// Matches the camera chrome controls' device-orientation transform so cell
/// thumbnails and labels stay upright while the interface remains portrait-locked.
@property (nonatomic, assign) CGAffineTransform controlTransform;

@end