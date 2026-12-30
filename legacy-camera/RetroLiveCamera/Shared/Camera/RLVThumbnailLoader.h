#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

/// Outcome of one thumbnail request.
typedef NS_ENUM(NSInteger, RLVThumbnailResult) {
    /// A thumbnail image was decoded.
    RLVThumbnailResultImage,
    /// No committed asset exists; callers should clear any displayed thumbnail.
    RLVThumbnailResultNoAsset,
    /// An asset exists, but its thumbnail and still could not be decoded after one retry.
    RLVThumbnailResultUnavailable
};

@class RLVAsset;
@protocol RLVThumbnailLoaderDelegate;
#if RLV_PERFORMANCE_DIAGNOSTICS
@class RLVPerformanceTrace;
#endif

/// Delivers the committed asset snapshot on the main thread.
typedef void (^RLVThumbnailAssetsCompletion)(NSArray *assets, NSError *error);
/// Loads committed assets newest first and invokes the completion on the main thread.
typedef void (^RLVThumbnailAssetsLoader)(RLVThumbnailAssetsCompletion completion);

/// Loads the newest committed asset's thumbnail for the camera button.
///
/// A request first asks for the newest committed asset, then decodes its thumbnail (or still image
/// as a fallback) away from the main thread. A failed decode is retried once after a short delay.
/// Starting a new request supersedes any in-flight request, whose result is discarded.
@interface RLVThumbnailLoader : NSObject

@property (nonatomic, assign) id<RLVThumbnailLoaderDelegate> delegate;
/// Whether a request is in flight. Changes on the main thread only.
@property (nonatomic, assign, readonly, getter=isLoading) BOOL loading;
#if RLV_PERFORMANCE_DIAGNOSTICS
/// Optional capture trace that receives the lookup and decode stage marks.
@property (nonatomic, strong) RLVPerformanceTrace *performanceTrace;
#endif

/// Decode off the main thread, falling back to the still if the thumbnail is unreadable.
+ (CGImageRef)createThumbnailForAsset:(RLVAsset *)asset maximumSize:(CGFloat)size CF_RETURNS_RETAINED;

/// Creates a loader backed by the shared asset store.
- (id)init;
/// Creates a loader with an injected committed-asset source, primarily for tests.
- (id)initWithAssetsLoader:(RLVThumbnailAssetsLoader)assetsLoader;
/// Supersedes any in-flight request and starts loading the newest committed asset's thumbnail.
- (void)reloadThumbnail;

@end

@protocol RLVThumbnailLoaderDelegate <NSObject>
/// Called on the main thread when a request settles without being superseded.
///
/// - Parameters:
///   - loader: The loader that finished the request.
///   - result: Whether an image was decoded, no asset exists, or decoding failed.
///   - image: A borrowed image valid only for the duration of this call; non-NULL for RLVThumbnailResultImage.
- (void)thumbnailLoader:(RLVThumbnailLoader *)loader
    didFinishWithResult:(RLVThumbnailResult)result
                  image:(CGImageRef)image;
@end