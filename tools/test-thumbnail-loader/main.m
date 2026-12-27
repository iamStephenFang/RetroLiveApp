#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#import "RLVAsset.h"
#import "RLVThumbnailLoader.h"

static BOOL RLVCreateTestImageAtURL(NSURL *url, size_t width, size_t height)
{
    unsigned char *pixels = calloc(width * height * 4, 1);
    if (!pixels) return NO;
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(pixels, width, height, 8, width * 4, space,
        kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGContextSetRGBFillColor(context, 0.2, 0.6, 0.9, 1.0);
    CGContextFillRect(context, CGRectMake(0, 0, width, height));
    CGImageRef image = CGBitmapContextCreateImage(context);

    NSMutableData *data = [NSMutableData data];
    CGImageDestinationRef destination = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)data,
        CFSTR("public.png"), 1, NULL);
    CGImageDestinationAddImage(destination, image, NULL);
    BOOL finalized = CGImageDestinationFinalize(destination);

    CFRelease(destination);
    CGImageRelease(image);
    CGContextRelease(context);
    CGColorSpaceRelease(space);
    free(pixels);
    return finalized && [data writeToURL:url atomically:YES];
}

static RLVAsset *RLVCreateAsset(NSURL *thumbnailURL, NSURL *photoURL)
{
    RLVAsset *asset = [[RLVAsset alloc] init];
    asset.assetId = [[[NSUUID UUID] UUIDString] uppercaseString];
    asset.thumbnailURL = thumbnailURL;
    asset.photoURL = photoURL;
    return asset;
}

static void RLVSpindUntil(BOOL (^condition)(void), NSTimeInterval timeout)
{
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:timeout];
    while (!condition() && [[NSDate date] compare:deadline] == NSOrderedAscending) {
        [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode
                                 beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    }
}

@interface RLVThumbnailProbe : NSObject <RLVThumbnailLoaderDelegate>
@property (nonatomic, strong) NSMutableArray *events;
@property (nonatomic, assign) NSUInteger finishCount;
@property (nonatomic, assign) RLVThumbnailResult lastResult;
@property (nonatomic, assign) BOOL lastImagePresent;
@property (nonatomic, assign) size_t lastWidth;
@property (nonatomic, assign) size_t lastHeight;
@property (nonatomic, assign) NSTimeInterval lastFinishTime;
@end

@implementation RLVThumbnailProbe

- (id)init
{
    self = [super init];
    if (!self) return nil;
    _events = [NSMutableArray array];
    _lastResult = (RLVThumbnailResult)-1;
    return self;
}

- (void)reset
{
    [self.events removeAllObjects];
    self.finishCount = 0;
    self.lastResult = (RLVThumbnailResult)-1;
    self.lastImagePresent = NO;
    self.lastWidth = 0;
    self.lastHeight = 0;
}

- (void)thumbnailLoader:(RLVThumbnailLoader *)loader
    didFinishWithResult:(RLVThumbnailResult)result
                  image:(CGImageRef)image
{
    (void)loader;
    self.finishCount += 1;
    self.lastResult = result;
    self.lastImagePresent = image != NULL;
    self.lastWidth = image ? CGImageGetWidth(image) : 0;
    self.lastHeight = image ? CGImageGetHeight(image) : 0;
    self.lastFinishTime = [NSDate timeIntervalSinceReferenceDate];
    [self.events addObject:@[@(result), @(image != NULL)]];
}

@end

static void RLVAssert(BOOL condition, NSString *message)
{
    if (!condition) {
        NSLog(@"FAIL %@", message);
        exit(1);
    }
}

int main(void)
{
    @autoreleasepool {
        NSString *directory = [NSTemporaryDirectory() stringByAppendingPathComponent:
            [@"retrolive-thumbnail-" stringByAppendingString:[[NSUUID UUID] UUIDString]]];
        [[NSFileManager defaultManager] createDirectoryAtPath:directory withIntermediateDirectories:YES
                                  attributes:nil error:NULL];
        NSURL *directoryURL = [NSURL fileURLWithPath:directory isDirectory:YES];
        NSURL *largeURL = [directoryURL URLByAppendingPathComponent:@"large.png"];
        NSURL *fallbackURL = [directoryURL URLByAppendingPathComponent:@"fallback.png"];
        NSURL *missingURL = [directoryURL URLByAppendingPathComponent:@"missing.png"];
        RLVAssert(RLVCreateTestImageAtURL(largeURL, 400, 300), @"create 400x300 image");
        RLVAssert(RLVCreateTestImageAtURL(fallbackURL, 200, 200), @"create 200x200 image");

        RLVThumbnailProbe *probe = [[RLVThumbnailProbe alloc] init];

        // 1. Successful decode with downsampling to the maximum pixel size.
        RLVThumbnailLoader *loader = [[RLVThumbnailLoader alloc] initWithAssetsLoader:
            ^(RLVThumbnailAssetsCompletion completion) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    completion(@[RLVCreateAsset(largeURL, nil)], nil);
                });
            }];
        loader.delegate = probe;
        [loader reloadThumbnail];
        RLVAssert(loader.isLoading, @"loading starts immediately");
        RLVSpindUntil(^BOOL{ return probe.finishCount == 1; }, 2.0);
        RLVAssert(probe.finishCount == 1, @"success finishes once");
        RLVAssert(probe.lastResult == RLVThumbnailResultImage, @"success reports image");
        RLVAssert(probe.lastImagePresent, @"success carries an image");
        RLVAssert(MAX(probe.lastWidth, probe.lastHeight) <= 120, @"thumbnail is downsampled");
        RLVAssert(probe.lastWidth == 120 && probe.lastHeight == 90, @"thumbnail keeps aspect ratio");
        RLVAssert(!loader.isLoading, @"loading clears after success");

        // 2. Falls back to the still image when the thumbnail file is missing.
        [probe reset];
        RLVThumbnailLoader *fallbackLoader = [[RLVThumbnailLoader alloc] initWithAssetsLoader:
            ^(RLVThumbnailAssetsCompletion completion) {
                completion(@[RLVCreateAsset(missingURL, fallbackURL)], nil);
            }];
        fallbackLoader.delegate = probe;
        [fallbackLoader reloadThumbnail];
        RLVSpindUntil(^BOOL{ return probe.finishCount == 1; }, 2.0);
        RLVAssert(probe.lastResult == RLVThumbnailResultImage, @"fallback reports image");
        RLVAssert(probe.lastWidth == 120 && probe.lastHeight == 120, @"fallback is downsampled");

        // 3. Empty catalog clears the thumbnail.
        [probe reset];
        RLVThumbnailLoader *emptyLoader = [[RLVThumbnailLoader alloc] initWithAssetsLoader:
            ^(RLVThumbnailAssetsCompletion completion) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    completion(@[], nil);
                });
            }];
        emptyLoader.delegate = probe;
        [emptyLoader reloadThumbnail];
        RLVAssert(emptyLoader.isLoading, @"loading starts for empty catalog");
        RLVSpindUntil(^BOOL{ return probe.finishCount == 1; }, 2.0);
        RLVAssert(probe.lastResult == RLVThumbnailResultNoAsset && !probe.lastImagePresent,
                  @"empty catalog reports no asset");
        RLVAssert(!emptyLoader.isLoading, @"loading clears for empty catalog");

        // 4. Undecodable asset retries once after the delay before settling.
        [probe reset];
        __block NSUInteger lookupCount = 0;
        RLVThumbnailLoader *failingLoader = [[RLVThumbnailLoader alloc] initWithAssetsLoader:
            ^(RLVThumbnailAssetsCompletion completion) {
                lookupCount += 1;
                completion(@[RLVCreateAsset(missingURL, missingURL)], nil);
            }];
        failingLoader.delegate = probe;
        NSTimeInterval start = [NSDate timeIntervalSinceReferenceDate];
        [failingLoader reloadThumbnail];
        RLVSpindUntil(^BOOL{ return probe.finishCount == 1; }, 2.0);
        RLVAssert(probe.finishCount == 1, @"failure settles exactly once");
        RLVAssert(probe.lastResult == RLVThumbnailResultUnavailable && !probe.lastImagePresent,
                  @"failure reports unavailable");
        RLVAssert(lookupCount == 1, @"retry does not re-query the catalog");
        RLVAssert(probe.lastFinishTime - start >= 0.30, @"failure waits for the retry delay");
        RLVAssert(!failingLoader.isLoading, @"loading clears after failure");

        // 5. A newer request discards a stale catalog response.
        [probe reset];
        __block RLVThumbnailAssetsCompletion pendingCompletion = nil;
        RLVThumbnailLoader *supersededLoader = [[RLVThumbnailLoader alloc] initWithAssetsLoader:
            ^(RLVThumbnailAssetsCompletion completion) {
                if (!pendingCompletion) {
                    pendingCompletion = [completion copy];
                    return;
                }
                completion(@[RLVCreateAsset(largeURL, nil)], nil);
            }];
        supersededLoader.delegate = probe;
        [supersededLoader reloadThumbnail];
        pendingCompletion(@[RLVCreateAsset(missingURL, missingURL)], nil);
        [supersededLoader reloadThumbnail];
        RLVAssert(supersededLoader.isLoading, @"new request supersedes the pending one");
        RLVSpindUntil(^BOOL{ return probe.finishCount == 1; }, 2.0);
        RLVAssert(probe.finishCount == 1, @"stale response does not finish");
        RLVAssert(probe.lastResult == RLVThumbnailResultImage, @"latest request wins");
        RLVSpindUntil(^BOOL{ return NO; }, 0.3);
        RLVAssert(probe.finishCount == 1, @"no delayed stale callback arrives");

        // 6. A newer request cancels a retry that is waiting to run.
        [probe reset];
        __block BOOL serveMissing = YES;
        RLVThumbnailLoader *retryLoader = [[RLVThumbnailLoader alloc] initWithAssetsLoader:
            ^(RLVThumbnailAssetsCompletion completion) {
                NSURL *url = serveMissing ? missingURL : largeURL;
                completion(@[RLVCreateAsset(url, url)], nil);
            }];
        retryLoader.delegate = probe;
        [retryLoader reloadThumbnail];
        RLVSpindUntil(^BOOL{ return NO; }, 0.1);
        serveMissing = NO;
        [retryLoader reloadThumbnail];
        RLVSpindUntil(^BOOL{ return probe.finishCount == 1; }, 2.0);
        RLVAssert(probe.finishCount == 1, @"superseding retry request finishes once");
        RLVAssert(probe.lastResult == RLVThumbnailResultImage, @"superseding retry request shows image");
        RLVSpindUntil(^BOOL{ return NO; }, 0.6);
        RLVAssert(probe.finishCount == 1, @"superseded retry never reports unavailable");

        [[NSFileManager defaultManager] removeItemAtPath:directory error:NULL];
        NSLog(@"Thumbnail loader: 6 scenarios passed");
    }
    return 0;
}