#import <Foundation/Foundation.h>

/// Errors produced by the legacy-device transfer client.
extern NSString * const RLVTransferClientErrorDomain;

typedef NS_ENUM(NSInteger, RLVTransferClientErrorCode) {
    RLVTransferClientErrorNotPaired = 1,
    RLVTransferClientErrorInvalidRequest,
    RLVTransferClientErrorUnauthorized,
    RLVTransferClientErrorLockedOut,
    RLVTransferClientErrorNotFound,
    RLVTransferClientErrorInvalidResponse,
    RLVTransferClientErrorConnection,
    RLVTransferClientErrorVerificationFailed,
    RLVTransferClientErrorStorage
};

/// Validated fields from `GET /api/v1/device`.
@interface RLVRemoteDeviceInfo : NSObject
@property (nonatomic, copy, readonly) NSString *deviceId;
@property (nonatomic, copy, readonly) NSString *deviceName;
@property (nonatomic, copy, readonly) NSString *modelIdentifier;
@property (nonatomic, copy, readonly) NSString *systemVersion;
@property (nonatomic, copy, readonly) NSString *appVersion;
@property (nonatomic, assign, readonly) NSUInteger assetCount;
@end

/// Validated item from `GET /api/v1/assets`.
@interface RLVRemoteAssetSummary : NSObject
@property (nonatomic, copy, readonly) NSString *assetId;
@property (nonatomic, strong, readonly) NSDate *createdAt;
@property (nonatomic, assign, readonly) BOOL hasMotion;
@property (nonatomic, assign, readonly) BOOL hasThumbnail;
@end

/// Read-only Protocol v1 client for receiving committed assets from another RetroLive camera.
/// Requests use blocking POSIX sockets on a private serial queue; completions and progress
/// callbacks are delivered on the main thread. The temporary bearer token is kept in memory only.
@interface RLVTransferClient : NSObject

@property (nonatomic, copy, readonly) NSString *host;
@property (nonatomic, assign, readonly) NSUInteger port;
- (id)initWithHost:(NSString *)host port:(NSUInteger)port;
/// Returns whether a non-expired pairing session is currently held.
- (BOOL)hasValidSession;
/// Exchanges the six-digit code shown by the other device for a temporary bearer token.
- (void)pairWithCode:(NSString *)code clientName:(NSString *)clientName
          completion:(void (^)(NSError *error))completion;
/// Fetches and validates protocol version and device metadata.
- (void)fetchDeviceInfoWithCompletion:(void (^)(RLVRemoteDeviceInfo *deviceInfo, NSError *error))completion;
/// Fetches every committed asset summary across all cursor pages.
- (void)fetchAssetSummariesWithCompletion:(void (^)(NSArray *summaries, NSError *error))completion;
/// Downloads one asset's thumbnail JPEG (maximum 2 MiB) for display only.
/// The request is serialized with every other request on the client's private queue.
- (void)fetchThumbnailWithAssetId:(NSString *)assetId
                       completion:(void (^)(NSData *thumbnailData, NSError *error))completion;
/// Downloads and verifies the manifest, photo, and optional motion/thumbnail resources for one asset.
/// Files are staged beneath `directoryURL/{assetId}`; partially transferred resources are kept for
/// range resumption on connection failures and discarded when verification fails.
- (void)downloadAssetWithAssetId:(NSString *)assetId
                 toDirectoryURL:(NSURL *)directoryURL
                        progress:(void (^)(double progress))progress
                      completion:(void (^)(NSData *manifestData, NSError *error))completion;

@end