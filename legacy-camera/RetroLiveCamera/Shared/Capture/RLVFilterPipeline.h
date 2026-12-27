#import <CoreGraphics/CoreGraphics.h>
#import <CoreVideo/CoreVideo.h>
#import <Foundation/Foundation.h>
#import "RLVCameraFilter.h"

#if RLV_CLASSIC
#import <CoreImage/CoreImage.h>

FOUNDATION_EXPORT CIContext *RLVFilterImageContext(void);
/// The lazy image graph retains its source until the caller finishes drawing.
FOUNDATION_EXPORT CIImage *RLVFilteredImage(CIImage *image, RLVCameraFilter filter);
FOUNDATION_EXPORT CGImageRef RLVCreateFilteredImage(CGImageRef image, RLVCameraFilter filter) CF_RETURNS_RETAINED;
FOUNDATION_EXPORT BOOL RLVRenderFilteredFrame(CVPixelBufferRef source, CVPixelBufferRef destination,
                                              RLVCameraFilter filter);
#else
/// Reusable scratch storage for frame-filtering operations. Owned by one serial queue.
typedef struct {
    void *bytes;
    size_t capacity;
} RLVFilterScratch;

FOUNDATION_EXPORT void RLVFilterScratchReset(RLVFilterScratch *scratch);

/// Converts a biplanar YCbCr pixel buffer into filtered BGRX8888 bytes.
/// `cropZoomFactor` greater than 1.0 center-crops and scales the source like the
/// software-zoom rolling path; `outputWidth`/`outputHeight` must be even.
FOUNDATION_EXPORT BOOL RLVFilterRenderBiPlanarToBGRX(CVPixelBufferRef source,
                                                     CGFloat cropZoomFactor,
                                                     size_t outputWidth,
                                                     size_t outputHeight,
                                                     RLVCameraFilter filter,
                                                     uint8_t *destination,
                                                     size_t destinationBytesPerRow,
                                                     RLVFilterScratch *scratch);

/// Applies the filter to RGBA8888 pixels in place (byte order R,G,B,A; alpha unchanged).
FOUNDATION_EXPORT BOOL RLVFilterApplyRGBA8888InPlace(uint8_t *pixels,
                                                     size_t width,
                                                     size_t height,
                                                     size_t bytesPerRow,
                                                     RLVCameraFilter filter);

/// Applies the filter to BGRA8888 pixels in place (byte order B,G,R,A).
/// Original leaves pixels untouched; filtered output writes opaque alpha.
/// `scratch` is reusable storage owned by the calling serial queue.
FOUNDATION_EXPORT BOOL RLVFilterApplyBGRA8888InPlace(uint8_t *pixels,
                                                     size_t width,
                                                     size_t height,
                                                     size_t bytesPerRow,
                                                     RLVCameraFilter filter,
                                                     RLVFilterScratch *scratch);
#endif

/// Decodes a JPEG, applies the filter, and re-encodes JPEG quality 0.9 while
/// preserving the source ImageIO property dictionary. Returns nil on failure.
FOUNDATION_EXPORT NSData *RLVFilterJPEGDataPreservingMetadata(NSData *jpegData, RLVCameraFilter filter);
