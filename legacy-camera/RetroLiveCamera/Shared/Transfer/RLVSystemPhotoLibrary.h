#import <Foundation/Foundation.h>
#import "RLVSystemPhotoSource.h"

/// Preference key for the opt-in experimental Camera Roll transfer switch.
extern NSString * const RLVSystemPhotoTransferEnabledDefaultsKey;

/// Returns whether the experimental device photo transfer switch is on.
BOOL RLVSystemPhotoTransferEnabled(void);

/// Read-only bridge to photos already stored in this device's Camera Roll.
/// Compiled only into the camera targets; enumeration uses AssetsLibrary so it
/// remains available on the iOS 6 Legacy and iOS 7/8 Classic systems.
@interface RLVSystemPhotoLibrary : NSObject <RLVSystemPhotoSource>

- (instancetype)initWithCacheURL:(NSURL *)cacheURL modelIdentifier:(NSString *)modelIdentifier;

/// Requests photo library access if its state is undetermined and reports the
/// resulting authorization on the main queue.
+ (void)requestAccessWithCompletion:(void (^)(BOOL granted))completion;

/// Returns whether photo library access is currently authorized.
+ (BOOL)isAccessGranted;

/// Permanently cancels this session and removes its derived files.
- (void)invalidate;

/// Removes a previously materialized derived photo cache directory.
+ (void)removeCacheAtURL:(NSURL *)cacheURL;

@end