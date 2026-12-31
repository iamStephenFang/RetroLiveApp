#import <UIKit/UIKit.h>

@class RLVRemoteAssetSummary;

typedef NS_ENUM(NSInteger, RLVRemoteAssetReceiveState) {
    RLVRemoteAssetReceiveStateAvailable = 0,
    RLVRemoteAssetReceiveStateWaiting,
    RLVRemoteAssetReceiveStateReceiving,
    RLVRemoteAssetReceiveStateSaving,
    RLVRemoteAssetReceiveStateImported,
    RLVRemoteAssetReceiveStateFailed
};

/// Full-screen preview of one remote asset. The image is the transfer thumbnail
/// so preview never downloads the full-size photo before the user chooses Receive.
@interface RLVRemoteAssetPreviewViewController : UIViewController

@property (nonatomic, copy) void (^onReceive)(void);

- (id)initWithSummary:(RLVRemoteAssetSummary *)summary
             dateText:(NSString *)dateText
                image:(UIImage *)image;
- (void)updateThumbnail:(UIImage *)image;
- (BOOL)needsThumbnail;
- (void)updateWithState:(RLVRemoteAssetReceiveState)state progress:(double)progress;

@end
