#import "RLVAsset.h"
#import <UIKit/UIKit.h>

/// Modal picker for choosing a normalized still-frame time from an asset's motion clip.
@interface RLVFramePickerViewController : UIViewController

/// Creates a picker for a committed asset that has a motion clip.
- (id)initWithAsset:(RLVAsset *)asset;

/// Invoked on the main thread after the user confirms a frame. `frameImage` is the
/// oriented motion frame shown in the picker, before presentation-aperture cropping.
@property (nonatomic, copy) void (^completion)(BOOL saved, NSTimeInterval stillTime, UIImage *frameImage);

/// Extracts one oriented frame from the asset's motion clip off the main thread and
/// delivers the result on the main thread. Delivers nil when extraction fails.
+ (void)requestFrameImageForAsset:(RLVAsset *)asset
                           atTime:(NSTimeInterval)time
                       completion:(void (^)(UIImage *image))completion;

@end