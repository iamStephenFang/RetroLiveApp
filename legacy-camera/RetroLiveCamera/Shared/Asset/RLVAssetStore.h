#import "RLVAsset.h"
#import "RLVDeviceCapabilities.h"
#import <Foundation/Foundation.h>

/// Posted on the main thread after the committed asset collection changes.
extern NSString * const RLVAssetStoreDidChangeNotification;

/// Owns camera-side staging, validation, atomic commit, discovery, deletion, and recovery.
/// Only fully committed assets are returned to callers or exposed to transfer code.
@interface RLVAssetStore : NSObject

@property (nonatomic, strong, readonly) NSURL *rootURL;
@property (nonatomic, strong, readonly) NSURL *assetsURL;
@property (nonatomic, strong, readonly) NSURL *temporaryURL;

+ (RLVAssetStore *)sharedStore;
/// Creates an isolated store rooted beneath the supplied documents directory, primarily for tests.
///
/// - Parameter documentsURL: Existing documents directory beneath which the store creates its root.
/// - Returns: An initialized asset store.
- (id)initWithDocumentsURL:(NSURL *)documentsURL;
/// Validates and atomically commits captured resources. `motionURL` may be nil for a photo-only asset.
/// The completion block is delivered on the main thread with exactly one of asset or error.
///
/// - Parameters:
///   - photoData: JPEG data for the required still resource.
///   - motionURL: Optional temporary URL for the captured motion companion.
///   - event: Shutter-time identity and capture metadata.
///   - capabilities: Device metadata recorded in the manifest.
///   - completion: Main-thread callback containing either the committed asset or an error.
- (void)createAssetWithPhotoData:(NSData *)photoData
                       motionURL:(NSURL *)motionURL
                           event:(RLVCaptureEvent *)event
                    capabilities:(RLVDeviceCapabilities *)capabilities
                      completion:(void (^)(RLVAsset *asset, NSError *error))completion;
/// Atomically replaces a committed asset's photo and optional motion data with
/// filtered versions, regenerating its thumbnail and updating Manifest hashes/lengths.
/// `motionData` must be nil for a photo-only asset and non-nil when the asset has motion.
/// The completion block is delivered on the main thread with exactly one of asset or error.
- (void)updateAsset:(RLVAsset *)asset
      withPhotoData:(NSData *)photoData
         motionData:(NSData *)motionData
         completion:(void (^)(RLVAsset *asset, NSError *error))completion;
/// Validates and atomically imports a downloaded asset directory into committed storage.
/// `directoryURL` must be named with a canonical asset UUID and contain `manifest.json`, `photo.jpg`,
/// and exactly the optional `motion.mov`/`thumbnail.jpg` resources declared by the manifest.
/// On success the directory is moved into committed storage; staging data that fails
/// hash or image validation is discarded. Duplicate identifiers fail with the existing
/// already-exists error code and leave both the store and source directory unchanged.
/// The completion block is delivered on the main thread with exactly one of asset or error.
- (void)importAssetFromDirectoryURL:(NSURL *)directoryURL
                         completion:(void (^)(RLVAsset *asset, NSError *error))completion;
/// Synchronously returns committed assets ordered newest first.
///
/// - Parameter error: Receives a filesystem or validation error, or may be `NULL`.
/// - Returns: The committed asset snapshot, or `nil` when loading fails.
- (NSArray *)loadAssets:(NSError **)error;
/// Loads committed assets away from the caller and delivers the result on the main thread.
- (void)loadAssetsWithCompletion:(void (^)(NSArray *assets, NSError *error))completion;
/// Resolves only a valid committed asset identifier; returns nil for missing or invalid assets.
///
/// - Parameters:
///   - assetId: Canonical UUID string identifying the committed asset.
///   - error: Receives a validation or filesystem error, or may be `NULL`.
/// - Returns: The matching committed asset, or `nil`.
- (RLVAsset *)loadAssetWithIdentifier:(NSString *)assetId error:(NSError **)error;
/// Reads the optional local caption without changing the media or manifest.
- (NSString *)captionForAsset:(RLVAsset *)asset;
- (NSString *)captionForAsset:(RLVAsset *)asset error:(NSError **)error;
/// Saves the local caption atomically. An empty string clears the caption.
- (BOOL)setCaption:(NSString *)caption forAsset:(RLVAsset *)asset error:(NSError **)error;
/// Normalizes and persists a user-selected motion still-frame time in `motion.stillImageTimeSeconds`.
/// Original photo, motion, thumbnail bytes, and all other Manifest fields remain unchanged.
- (BOOL)setStillImageTimeSeconds:(NSTimeInterval)stillTime forAsset:(RLVAsset *)asset error:(NSError **)error;
/// Permanently removes the supplied committed asset directory.
- (BOOL)deleteAsset:(RLVAsset *)asset error:(NSError **)error;
/// Verifies required files and Manifest V1 length/hash metadata without modifying the asset.
- (BOOL)validateAssetAtURL:(NSURL *)assetURL error:(NSError **)error;
/// Removes abandoned staging data while preserving every committed asset.
- (void)recoverIncompleteAssets;
/// Recursively totals every file the store owns beneath its root (committed assets and staging data).
- (unsigned long long)storageUsageBytes;
/// Recursively totals every file inside one committed asset directory (photo, motion, thumbnail, manifest, caption).
- (unsigned long long)storageUsageBytesForAsset:(RLVAsset *)asset;

@end
