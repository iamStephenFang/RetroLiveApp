#import "RLVThumbnailLoader.h"
#import "RLVAsset.h"
#import "RLVAssetStore.h"
#import <ImageIO/ImageIO.h>
#if RLV_PERFORMANCE_DIAGNOSTICS
#import "RLVPerformanceTrace.h"
#endif

static const CGFloat RLVThumbnailMaximumSize = 120.0;
static const NSTimeInterval RLVThumbnailRetryDelay = 0.35;

static CGImageRef RLVCreateThumbnailAtURL(NSURL *url, CGFloat size)
{
    if (!url) return NULL;
    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL);
    if (!source) return NULL;
    NSDictionary *options = [NSDictionary dictionaryWithObjectsAndKeys:
        (id)kCFBooleanTrue, (id)kCGImageSourceCreateThumbnailFromImageAlways,
        [NSNumber numberWithFloat:size], (id)kCGImageSourceThumbnailMaxPixelSize,
        (id)kCFBooleanTrue, (id)kCGImageSourceCreateThumbnailWithTransform, nil];
    CGImageRef imageRef = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)options);
    CFRelease(source);
    return imageRef;
}

@implementation RLVThumbnailLoader
{
    RLVThumbnailAssetsLoader _assetsLoader;
    NSUInteger _requestGeneration;
}

+ (CGImageRef)createThumbnailForAsset:(RLVAsset *)asset maximumSize:(CGFloat)size
{
    CGImageRef image = RLVCreateThumbnailAtURL(asset.thumbnailURL, size);
    return image ?: RLVCreateThumbnailAtURL(asset.photoURL, size);
}

- (id)init
{
    RLVAssetStore *store = [RLVAssetStore sharedStore];
    return [self initWithAssetsLoader:^(RLVThumbnailAssetsCompletion completion) {
        [store loadAssetsWithCompletion:completion];
    }];
}

- (id)initWithAssetsLoader:(RLVThumbnailAssetsLoader)assetsLoader
{
    self = [super init];
    if (!self) return nil;
    _assetsLoader = [assetsLoader copy];
    return self;
}

- (void)reloadThumbnail
{
    NSUInteger generation = ++_requestGeneration;
    _loading = YES;
    RLVThumbnailAssetsLoader assetsLoader = _assetsLoader;
    __weak RLVThumbnailLoader *loader = self;
    assetsLoader(^(NSArray *assets, NSError *error) {
        RLVThumbnailLoader *strongLoader = loader;
        if (!strongLoader || generation != strongLoader->_requestGeneration) return;
        (void)error;
#if RLV_PERFORMANCE_DIAGNOSTICS
        [strongLoader.performanceTrace mark:@"thumbnail_lookup_finished"];
#endif
        RLVAsset *asset = [assets count] > 0 ? [assets objectAtIndex:0] : nil;
        if (!asset) {
            [strongLoader finishWithResult:RLVThumbnailResultNoAsset image:NULL generation:generation];
            return;
        }
        [strongLoader decodeAsset:asset generation:generation retry:NO];
    });
}

- (void)decodeAsset:(RLVAsset *)asset generation:(NSUInteger)generation retry:(BOOL)retry
{
    __weak RLVThumbnailLoader *loader = self;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        CGImageRef image = [RLVThumbnailLoader createThumbnailForAsset:asset maximumSize:RLVThumbnailMaximumSize];
        dispatch_async(dispatch_get_main_queue(), ^{
            RLVThumbnailLoader *strongLoader = loader;
            if (!strongLoader || generation != strongLoader->_requestGeneration) {
                if (image) CGImageRelease(image);
                return;
            }
            if (!image && !retry) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(RLVThumbnailRetryDelay * NSEC_PER_SEC)),
                               dispatch_get_main_queue(), ^{
                    RLVThumbnailLoader *retryLoader = loader;
                    if (retryLoader && generation == retryLoader->_requestGeneration) {
                        [retryLoader decodeAsset:asset generation:generation retry:YES];
                    }
                });
                return;
            }
            if (image) {
                [strongLoader finishWithResult:RLVThumbnailResultImage image:image generation:generation];
                CGImageRelease(image);
            } else {
                [strongLoader finishWithResult:RLVThumbnailResultUnavailable image:NULL generation:generation];
            }
        });
    });
}

- (void)finishWithResult:(RLVThumbnailResult)result image:(CGImageRef)image generation:(NSUInteger)generation
{
    if (generation != _requestGeneration) return;
    _loading = NO;
#if RLV_PERFORMANCE_DIAGNOSTICS
    [self.performanceTrace mark:@"thumbnail_load_finished"];
#endif
    [self.delegate thumbnailLoader:self didFinishWithResult:result image:image];
}

#if RLV_PERFORMANCE_DIAGNOSTICS
@synthesize performanceTrace = _performanceTrace;
#endif
@synthesize delegate = _delegate;
@synthesize loading = _loading;

@end