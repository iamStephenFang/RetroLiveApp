#import <UIKit/UIKit.h>
#import "RLVCameraFilter.h"

@class RLVFilterChooserView;

@protocol RLVFilterChooserViewDelegate <NSObject>
@optional
- (void)filterChooserView:(RLVFilterChooserView *)chooserView didSelectFilter:(RLVCameraFilter)filter;
@end

/// Horizontal strip of filter thumbnails modelled after the iOS 7 camera
/// filter chooser. Tapping a cell selects that filter directly.
@interface RLVFilterChooserView : UIView

@property (nonatomic, weak) id<RLVFilterChooserViewDelegate> delegate;
@property (nonatomic, assign) RLVCameraFilter selectedFilter;
/// Disables scrolling and cell taps without changing appearance.
@property (nonatomic, assign, getter=isInteractionEnabled) BOOL interactionEnabled;
/// Array indexed by RLVCameraFilter; entries may be UIImage or NSNull.
@property (nonatomic, copy) NSArray *thumbnails;

@end