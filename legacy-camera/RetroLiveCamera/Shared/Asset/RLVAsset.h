#import "RLVCaptureEvent.h"
#import <Foundation/Foundation.h>

/// In-memory description of one validated, committed camera asset directory.
@interface RLVAsset : NSObject

@property (nonatomic, copy) NSString *assetId;
@property (nonatomic, strong) NSDate *createdAt;
@property (nonatomic, strong) NSURL *photoURL;
@property (nonatomic, strong) NSURL *thumbnailURL;
/// Immutable photo revision for thumbnail caches across in-place filter edits.
@property (nonatomic, copy) NSString *photoSHA256;
@property (nonatomic, strong) NSURL *motionURL;
@property (nonatomic, strong) NSURL *manifestURL;
@property (nonatomic, assign) NSUInteger width;
@property (nonatomic, assign) NSUInteger height;
@property (nonatomic, assign) NSUInteger motionWidth;
@property (nonatomic, assign) NSUInteger motionHeight;
/// Zero for photo-only assets; otherwise the committed motion timeline duration.
@property (nonatomic, assign) NSTimeInterval motionDurationSeconds;
/// Normalized selected still-frame time within the motion timeline; zero for photo-only assets.
@property (nonatomic, assign) NSTimeInterval stillImageTimeSeconds;
@property (nonatomic, assign) RLVCaptureOrientation orientation;
@property (nonatomic, copy) NSString *captureDevice;
@property (nonatomic, copy) NSString *aspectRatio;

/// Returns whether the referenced still-image file is currently present.
- (BOOL)hasPhoto;
/// Returns whether the optional motion companion is currently present.
- (BOOL)hasMotion;
/// Returns whether all resources required by this asset representation are present.
- (BOOL)isComplete;

@end
