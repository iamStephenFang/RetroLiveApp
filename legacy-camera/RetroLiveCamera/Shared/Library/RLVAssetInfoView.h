#import <UIKit/UIKit.h>

@class RLVAsset;
@class RLVAssetInfoView;

@protocol RLVAssetInfoViewDelegate <NSObject>
- (void)assetInfoView:(RLVAssetInfoView *)view editCaption:(NSString *)caption forAsset:(RLVAsset *)asset;
- (void)assetInfoView:(RLVAssetInfoView *)view openMapController:(UIViewController *)controller;
@end

/// Scrollable, native grouped information for the settled photo.
@interface RLVAssetInfoView : UITableView
@property (nonatomic, weak) id<RLVAssetInfoViewDelegate> infoDelegate;
@property (nonatomic, strong, readonly) RLVAsset *asset;
- (void)showAsset:(RLVAsset *)asset;
- (void)refreshCaption:(NSString *)caption forAsset:(RLVAsset *)asset;
@end
