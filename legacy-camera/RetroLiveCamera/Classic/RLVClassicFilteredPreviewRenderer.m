#import "RLVFilteredPreviewRenderer.h"
#import "RLVFilterPipeline.h"
#import <UIKit/UIKit.h>

@interface RLVFilteredPreviewRenderer ()
@property (atomic, assign, readwrite) NSUInteger generation;
@property (atomic, assign) BOOL rendering;
@end

@implementation RLVFilteredPreviewRenderer

- (void)reset
{
    self.generation++;
}

- (void)submitSampleBuffer:(CMSampleBufferRef)sample
                    filter:(RLVCameraFilter)filter
                generation:(NSUInteger)generation
{
    if (filter == RLVCameraFilterOriginal || generation != self.generation || self.rendering) return;
    CVPixelBufferRef pixels = sample ? CMSampleBufferGetImageBuffer(sample) : NULL;
    if (!pixels) return;

    // AVFoundation calls us on one serial queue. Keep at most one camera
    // buffer alive until GLKView has presented it, even when the UI stalls.
    self.rendering = YES;
    CVPixelBufferRetain(pixels);
    dispatch_async(dispatch_get_main_queue(), ^{
        @autoreleasepool {
            void (^handler)(CIImage *, NSUInteger) = self.frameHandler;
            if (generation == self.generation && handler &&
                [UIApplication sharedApplication].applicationState == UIApplicationStateActive) {
                CIImage *input = [CIImage imageWithCVPixelBuffer:pixels];
                CIImage *output = RLVFilteredImage(input, filter);
                if (output) handler(output, generation);
            }
        }
        CVPixelBufferRelease(pixels);
        self.rendering = NO;
    });
}

@end

@implementation RLVClassicFilterView {
    CIContext *_renderer;
    CIImage *_frame;
}

- (id)init
{
    EAGLContext *gl = [[EAGLContext alloc] initWithAPI:kEAGLRenderingAPIOpenGLES2];
    if (!gl) return nil;
    self = [super initWithFrame:CGRectZero context:gl];
    if (self) {
        // Keep the drawable at the preview’s point resolution on Retina hardware.
        self.contentScaleFactor = 1.0;
        self.enableSetNeedsDisplay = NO;
        self.userInteractionEnabled = NO;
        _renderer = [CIContext contextWithEAGLContext:gl];
        if (!_renderer) return nil;
    }
    return self;
}

- (BOOL)displayImage:(CIImage *)image
{
    if (!self.window || CGRectIsEmpty(self.bounds) || !image) return NO;
    _frame = image;
    [self display];
    _frame = nil;
    return self.drawableWidth > 0 && self.drawableHeight > 0;
}

- (void)drawRect:(CGRect)rect
{
    if (!_frame) return;
    CGRect target = CGRectMake(0, 0, self.drawableWidth, self.drawableHeight);
    [_renderer drawImage:_frame inRect:target fromRect:_frame.extent];
}

@end
