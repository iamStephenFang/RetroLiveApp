#import "RLVFilteredPreviewRenderer.h"
#import "RLVFilterPipeline.h"
#import <CoreVideo/CoreVideo.h>
#import <math.h>
#import <stdlib.h>

static const size_t RLVPreviewMaximumEdge = 480;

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
            @synchronized(renderer) {
                renderer.rendering = NO;
            }
            if (!image) return;
            dispatch_async(dispatch_get_main_queue(), ^{
                if (generation != renderer.generation) {
                    CGImageRelease(image);
                    return;
                }
                void (^handler)(CGImageRef, NSUInteger) = renderer.frameHandler;
                if (handler) handler(image, generation);
                CGImageRelease(image);
            });
        }
    });
}

- (void)renderSourceImageForSampleBuffer:(CMSampleBufferRef)sample
                            maximumEdge:(size_t)maximumEdge
                             completion:(void (^)(CGImageRef))completion
{
    if (!completion) return;
    if (!sample || maximumEdge < 8) {
        dispatch_async(dispatch_get_main_queue(), ^{ completion(NULL); });
        return;
    }
    CFRetain(sample);
    __weak RLVFilteredPreviewRenderer *weakSelf = self;
    dispatch_async(self.renderQueue, ^{
        @autoreleasepool {
            RLVFilteredPreviewRenderer *renderer = weakSelf;
            CGImageRef image = renderer
                ? [renderer createImageForSampleBuffer:sample
                                                filter:RLVCameraFilterOriginal
                                           maximumEdge:maximumEdge]
                : NULL;
            CFRelease(sample);
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(image);
                if (image) CGImageRelease(image);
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
    CGDataProviderRef provider = CGDataProviderCreateWithData(NULL, pixels,
        bytesPerRow * outputHeight, RLVPreviewFreeImageBytes);
    CGImageRef image = CGImageCreate(outputWidth, outputHeight, 8, 32, bytesPerRow, colorSpace,
        (CGBitmapInfo)(kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little),
        provider, NULL, false, kCGRenderingIntentDefault);
    CGDataProviderRelease(provider);
    CGColorSpaceRelease(colorSpace);
    if (!image) free(pixels);
    return image;
}

@end