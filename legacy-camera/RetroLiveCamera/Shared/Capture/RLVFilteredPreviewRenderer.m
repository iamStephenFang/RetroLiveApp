#import "RLVFilteredPreviewRenderer.h"
#import "RLVFilterPipeline.h"
#import <CoreVideo/CoreVideo.h>
#import <math.h>
#import <stdlib.h>

// Legacy/4S preview frame is at most ~289 x 386 points; 320 x 240 keeps the
// sensor's 2x box-downsample fast path and is still slightly above 1:1.
static const size_t RLVPreviewMaximumEdge = 320;

static void RLVPreviewFreeImageBytes(void *info, const void *data, size_t size)
{
    (void)info;
    (void)size;
    free((void *)data);
}

@interface RLVFilteredPreviewRenderer ()
@property (atomic, assign, readwrite) NSUInteger generation;
@property (atomic, assign, getter=isRendering) BOOL rendering;
@property (nonatomic, strong) dispatch_queue_t renderQueue;
@end

@implementation RLVFilteredPreviewRenderer {
    RLVFilterScratch _scratch;
}

- (id)init
{
    self = [super init];
    if (self) {
        _renderQueue = dispatch_queue_create("com.retrolive.capture.filtered-preview", DISPATCH_QUEUE_SERIAL);
        _scratch.bytes = NULL;
        _scratch.capacity = 0;
    }
    return self;
}

- (void)dealloc
{
    RLVFilterScratchReset(&_scratch);
}

- (void)reset
{
    self.generation = self.generation + 1;
}

- (void)submitSampleBuffer:(CMSampleBufferRef)sample
                    filter:(RLVCameraFilter)filter
                generation:(NSUInteger)generation
{
    if (!sample || filter == RLVCameraFilterOriginal || !RLVCameraFilterIsValid(filter)) return;
    if (generation != self.generation) return;
    @synchronized(self) {
        if (self.isRendering) return;
        self.rendering = YES;
    }
    CFRetain(sample);
    __weak RLVFilteredPreviewRenderer *weakSelf = self;
    dispatch_async(self.renderQueue, ^{
        @autoreleasepool {
            RLVFilteredPreviewRenderer *renderer = weakSelf;
            if (!renderer) {
                CFRelease(sample);
                return;
            }
            CGImageRef image = NULL;
            if (generation == renderer.generation) {
                image = [renderer createImageForSampleBuffer:sample filter:filter maximumEdge:RLVPreviewMaximumEdge];
            }
            CFRelease(sample);
            if (!image || generation != renderer.generation) {
                if (image) CGImageRelease(image);
                @synchronized(renderer) {
                    renderer.rendering = NO;
                }
                return;
            }
            // Keep the single-flight guard until the main queue delivers the
            // frame so a stalled UI cannot accumulate pending preview images.
            dispatch_async(dispatch_get_main_queue(), ^{
                if (generation == renderer.generation) {
                    void (^handler)(CGImageRef, NSUInteger) = renderer.frameHandler;
                    if (handler) handler(image, generation);
                }
                CGImageRelease(image);
                @synchronized(renderer) {
                    renderer.rendering = NO;
                }
            });
        }
    });
}

- (CGImageRef)createImageForSampleBuffer:(CMSampleBufferRef)sample
                                  filter:(RLVCameraFilter)filter
                             maximumEdge:(size_t)maximumEdge
{
    CVPixelBufferRef pixelBuffer = CMSampleBufferGetImageBuffer(sample);
    if (!pixelBuffer) return NULL;
    size_t width = CVPixelBufferGetWidth(pixelBuffer);
    size_t height = CVPixelBufferGetHeight(pixelBuffer);
    if (width < 2 || height < 2) return NULL;
    CGFloat scale = MIN(1.0, (CGFloat)maximumEdge / (CGFloat)MAX(width, height));
    size_t outputWidth = (size_t)llround((CGFloat)width * scale) & ~(size_t)1;
    size_t outputHeight = (size_t)llround((CGFloat)height * scale) & ~(size_t)1;
    if (outputWidth < 2) outputWidth = 2;
    if (outputHeight < 2) outputHeight = 2;
    size_t bytesPerRow = outputWidth * 4u;
    uint8_t *pixels = (uint8_t *)malloc(bytesPerRow * outputHeight);
    if (!pixels) return NULL;
    if (!RLVFilterRenderBiPlanarToBGRX(pixelBuffer, 1.0, outputWidth, outputHeight,
                                       filter, pixels, bytesPerRow, &_scratch)) {
        free(pixels);
        return NULL;
    }
    CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
    if (!colorSpace) {
        free(pixels);
        return NULL;
    }
    CGDataProviderRef provider = CGDataProviderCreateWithData(NULL, pixels,
        bytesPerRow * outputHeight, RLVPreviewFreeImageBytes);
    if (!provider) {
        CGColorSpaceRelease(colorSpace);
        free(pixels);
        return NULL;
    }
    CGImageRef image = CGImageCreate(outputWidth, outputHeight, 8, 32, bytesPerRow, colorSpace,
        (CGBitmapInfo)(kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little),
        provider, NULL, false, kCGRenderingIntentDefault);
    // On success the image retains the provider; on failure releasing the
    // provider invokes RLVPreviewFreeImageBytes and frees pixels.
    CGDataProviderRelease(provider);
    CGColorSpaceRelease(colorSpace);
    return image;
}

@end