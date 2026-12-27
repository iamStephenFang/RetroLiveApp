#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

/// Color looks offered by the camera preview, still, and rolling-motion pipelines.
typedef NS_ENUM(NSInteger, RLVCameraFilter) {
    RLVCameraFilterOriginal = 0,
#if RLV_CLASSIC
    RLVCameraFilterTonal,
    RLVCameraFilterNoir,
    RLVCameraFilterMono,
    RLVCameraFilterFade,
    RLVCameraFilterChrome,
    RLVCameraFilterProcess,
    RLVCameraFilterTransfer,
    RLVCameraFilterInstant
#else
    RLVCameraFilterMono,
    RLVCameraFilterSepia,
    RLVCameraFilterWarm,
    RLVCameraFilterCool,
    RLVCameraFilterVivid
#endif
};

/// User-defaults key storing the selected filter identifier across launches.
FOUNDATION_EXPORT NSString * const RLVCameraFilterDefaultsKey;

/// User-defaults key enabling experimental filters on iPhone 4S and earlier devices.
FOUNDATION_EXPORT NSString * const RLVExperimentalFiltersEnabledDefaultsKey;
/// Whether filters require explicit opt-in on the current device (iPhone 4S and earlier,
/// plus same-generation iPod touch and iPad models).
FOUNDATION_EXPORT BOOL RLVFiltersRequireExperimentalOptIn(void);
/// Whether filters are currently available to the user on this device. Always YES on newer
/// hardware; on experimental devices it follows `RLVExperimentalFiltersEnabledDefaultsKey`.
FOUNDATION_EXPORT BOOL RLVFiltersEnabledForCurrentDevice(void);

#if !RLV_CLASSIC
/// An affine RGB color transform: out = matrix * in + bias, with 0...255 channels.
typedef struct {
    double matrix[3][3];
    double bias[3];
} RLVFilterColorTransform;
#endif

FOUNDATION_EXPORT BOOL RLVCameraFilterIsValid(RLVCameraFilter filter);
/// Number of filters in the canonical enum order.
FOUNDATION_EXPORT NSUInteger RLVCameraFilterCount(void);
FOUNDATION_EXPORT RLVCameraFilter RLVCameraFilterFromIdentifier(NSString *identifier);
FOUNDATION_EXPORT NSString *RLVCameraFilterIdentifier(RLVCameraFilter filter);
FOUNDATION_EXPORT NSString *RLVCameraFilterLocalizedName(RLVCameraFilter filter);

#if RLV_CLASSIC
FOUNDATION_EXPORT NSString *RLVCameraFilterEffectName(RLVCameraFilter filter);
#else
FOUNDATION_EXPORT RLVFilterColorTransform RLVFilterColorTransformForFilter(RLVCameraFilter filter);
/// Applies the floating-point reference transform to one RGB sample and clamps to 0...255.
FOUNDATION_EXPORT void RLVFilterApplyRGB(RLVCameraFilter filter, const double rgb[3], uint8_t outRGB[3]);

/// Builds the fixed-point matrix that converts biplanar YCbCr input directly into
/// filtered RGB planes for vImageMatrixMultiply_Planar8 (3 source, 3 destination planes).
/// vImage stores entries by source plane, then destination plane: source * 3 + destination.
FOUNDATION_EXPORT BOOL RLVFilterBuildYCbCrMatrix(RLVCameraFilter filter,
                                                  BOOL fullRange,
                                                  int16_t matrix[9],
                                                  int32_t postBias[3],
                                                  int32_t divisor);
/// Builds the fixed-point 3x3 matrix for vImageMatrixMultiply_Planar8 when both
/// source and destination planes are ordered R, G, B.
FOUNDATION_EXPORT BOOL RLVFilterBuildRGBMatrix(RLVCameraFilter filter,
                                               int16_t matrix[9],
                                               int32_t postBias[3],
                                               int32_t divisor);
/// Builds the fixed-point 4x4 matrix for vImageMatrixMultiply_ARGB8888 operating on
/// RGBA byte-ordered pixels (alpha preserved).
FOUNDATION_EXPORT BOOL RLVFilterBuildRGBAMatrix(RLVCameraFilter filter,
                                                int16_t matrix[16],
                                                int32_t postBias[4],
                                                int32_t divisor);
#endif
