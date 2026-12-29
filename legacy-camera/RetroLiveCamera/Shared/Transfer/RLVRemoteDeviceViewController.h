#import <UIKit/UIKit.h>

@class RLVDiscoveredCamera;

/// Pairs with a discovered RetroLive camera and imports its committed assets into the local library.
@interface RLVRemoteDeviceViewController : UIViewController

- (id)initWithCamera:(RLVDiscoveredCamera *)camera;

@end