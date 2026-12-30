#import <Foundation/Foundation.h>

/// One visible photo already stored in the device's Camera Roll.
@interface RLVSystemPhotoSummary : NSObject

@property (nonatomic, copy, readonly) NSString *assetId;
@property (nonatomic, strong, readonly) NSDate *createdAt;

- (instancetype)initWithAssetId:(NSString *)assetId createdAt:(NSDate *)createdAt;

@end

/// Materialized derived files for one device photo library asset.
@interface RLVSystemPhotoResources : NSObject

@property (nonatomic, strong, readonly) NSURL *manifestURL;
@property (nonatomic, strong, readonly) NSURL *photoURL;
@property (nonatomic, strong, readonly) NSURL *thumbnailURL;

- (instancetype)initWithManifestURL:(NSURL *)manifestURL
                           photoURL:(NSURL *)photoURL
                       thumbnailURL:(NSURL *)thumbnailURL;

@end

/// Foundation-only read-only source of device photo library assets.
/// The transfer router composes this source only while the experimental feature is active.
@protocol RLVSystemPhotoSource <NSObject>

/// Returns visible device photos ordered newest first, or an empty array with an error
/// when photo access is unavailable.
- (NSArray *)photoSummariesWithError:(NSError **)error;

/// Materializes or reuses the exported JPEG, thumbnail, and Manifest for one photo identifier.
- (RLVSystemPhotoResources *)resourcesForPhotoIdentifier:(NSString *)assetId error:(NSError **)error;

@end