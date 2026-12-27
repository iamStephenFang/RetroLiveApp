#import "RLVCameraFilter.h"
#import <math.h>
#import <stdint.h>
#import <stdlib.h>
#import <string.h>
#import <sys/sysctl.h>

NSString * const RLVCameraFilterDefaultsKey = @"RLVCameraFilter";
NSString * const RLVExperimentalFiltersEnabledDefaultsKey = @"RLVExperimentalFiltersEnabled";

static BOOL RLVFilterCurrentDeviceRequiresExperimentalOptIn(void)
{
    static BOOL requires = NO;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        size_t size = 0;
        if (sysctlbyname("hw.machine", NULL, &size, NULL, 0) != 0 || size == 0) return;
        char *buffer = malloc(size);
        if (buffer == NULL || sysctlbyname("hw.machine", buffer, &size, NULL, 0) != 0) {
            free(buffer);
            return;
        }
        NSString *identifier = [NSString stringWithUTF8String:buffer];
        free(buffer);
        if (!identifier) return;
        NSArray *oldPrefixes = [NSArray arrayWithObjects:
            @"iPhone1,", @"iPhone2,", @"iPhone3,", @"iPhone4,",
            @"iPad1,", @"iPad2,", @"iPod1,", @"iPod2,", @"iPod3,", @"iPod4,", @"iPod5,", nil];
        for (NSString *prefix in oldPrefixes) {
            if ([identifier hasPrefix:prefix]) {
                requires = YES;
                return;
            }
        }
    });
    return requires;
}

BOOL RLVFiltersRequireExperimentalOptIn(void)
{
    return RLVFilterCurrentDeviceRequiresExperimentalOptIn();
}

BOOL RLVFiltersEnabledForCurrentDevice(void)
{
    if (!RLVFiltersRequireExperimentalOptIn()) return YES;
    return [[NSUserDefaults standardUserDefaults] boolForKey:RLVExperimentalFiltersEnabledDefaultsKey];
}

typedef struct {
    const char *identifier;
    const char *nameKey;
#if RLV_CLASSIC
    const char *effectName;
#else
    double saturation;
    double contrast;
    double brightness;
    double redGain;
    double redBias;
    double greenGain;
    double greenBias;
    double blueGain;
    double blueBias;
#endif
} RLVFilterDefinition;

static const RLVFilterDefinition RLVFilterDefinitions[] = {
#if RLV_CLASSIC
    { "original", "camera.filter.original", NULL },
    { "tonal", "camera.filter.tonal", "CIPhotoEffectTonal" },
    { "noir", "camera.filter.noir", "CIPhotoEffectNoir" },
    { "mono", "camera.filter.mono", "CIPhotoEffectMono" },
    { "fade", "camera.filter.fade", "CIPhotoEffectFade" },
    { "chrome", "camera.filter.chrome", "CIPhotoEffectChrome" },
    { "process", "camera.filter.process", "CIPhotoEffectProcess" },
    { "transfer", "camera.filter.transfer", "CIPhotoEffectTransfer" },
    { "instant", "camera.filter.instant", "CIPhotoEffectInstant" }
#else
    { "original", "camera.filter.original", 1.0, 1.0, 0.0, 1.0, 0.0, 1.0, 0.0, 1.0, 0.0 },
    { "mono", "camera.filter.mono", 0.0, 1.08, 0.0, 1.0, 0.0, 1.0, 0.0, 1.0, 0.0 },
    { "sepia", "camera.filter.sepia", 0.0, 1.05, 0.0, 1.08, 16.0, 0.98, 8.0, 0.80, 0.0 },
    { "warm", "camera.filter.warm", 1.08, 1.02, 0.0, 1.05, 6.0, 1.0, 2.0, 0.90, 0.0 },
    { "cool", "camera.filter.cool", 1.05, 1.02, 0.0, 0.89, 0.0, 0.98, 3.0, 1.06, 8.0 },
    { "vivid", "camera.filter.vivid", 1.35, 1.10, 0.0, 1.0, 0.0, 1.0, 0.0, 1.0, 0.0 }
#endif
};

static const size_t RLVFilterDefinitionCount = sizeof(RLVFilterDefinitions) / sizeof(RLVFilterDefinitions[0]);
#if !RLV_CLASSIC
static const double RLVLumaRed = 0.299;
static const double RLVLumaGreen = 0.587;
static const double RLVLumaBlue = 0.114;
#endif

BOOL RLVCameraFilterIsValid(RLVCameraFilter filter)
{
    return filter >= RLVCameraFilterOriginal && filter < (RLVCameraFilter)RLVFilterDefinitionCount;
}

NSUInteger RLVCameraFilterCount(void)
{
    return RLVFilterDefinitionCount;
}

RLVCameraFilter RLVCameraFilterFromIdentifier(NSString *identifier)
{
    if (![identifier isKindOfClass:[NSString class]]) return RLVCameraFilterOriginal;
    for (size_t index = 0; index < RLVFilterDefinitionCount; index++) {
        if ([identifier isEqualToString:[NSString stringWithUTF8String:RLVFilterDefinitions[index].identifier]]) {
            return (RLVCameraFilter)index;
        }
    }
    return RLVCameraFilterOriginal;
}

NSString *RLVCameraFilterIdentifier(RLVCameraFilter filter)
{
    if (!RLVCameraFilterIsValid(filter)) filter = RLVCameraFilterOriginal;
    return [NSString stringWithUTF8String:RLVFilterDefinitions[filter].identifier];
}

NSString *RLVCameraFilterLocalizedName(RLVCameraFilter filter)
{
    if (!RLVCameraFilterIsValid(filter)) filter = RLVCameraFilterOriginal;
    return NSLocalizedString([NSString stringWithUTF8String:RLVFilterDefinitions[filter].nameKey], nil);
}

#if RLV_CLASSIC
NSString *RLVCameraFilterEffectName(RLVCameraFilter filter)
{
    if (!RLVCameraFilterIsValid(filter)) return nil;
    const char *name = RLVFilterDefinitions[filter].effectName;
    return name ? [NSString stringWithUTF8String:name] : nil;
}
#else
RLVFilterColorTransform RLVFilterColorTransformForFilter(RLVCameraFilter filter)
{
    RLVFilterColorTransform transform;
    memset(&transform, 0, sizeof(transform));
    if (!RLVCameraFilterIsValid(filter)) filter = RLVCameraFilterOriginal;
    const RLVFilterDefinition *definition = &RLVFilterDefinitions[filter];
    const double luma[3] = { RLVLumaRed, RLVLumaGreen, RLVLumaBlue };
    const double gains[3] = { definition->redGain, definition->greenGain, definition->blueGain };
    const double channelBias[3] = { definition->redBias, definition->greenBias, definition->blueBias };
    for (int row = 0; row < 3; row++) {
        for (int column = 0; column < 3; column++) {
            double saturationMix = (row == column ? 1.0 : 0.0) * definition->saturation +
                (1.0 - definition->saturation) * luma[column];
            transform.matrix[row][column] = gains[row] * definition->contrast * saturationMix;
        }
        transform.bias[row] = gains[row] * (128.0 - 128.0 * definition->contrast +
            definition->brightness) + channelBias[row];
    }
    return transform;
}

void RLVFilterApplyRGB(RLVCameraFilter filter, const double rgb[3], uint8_t outRGB[3])
{
    RLVFilterColorTransform transform = RLVFilterColorTransformForFilter(filter);
    for (int row = 0; row < 3; row++) {
        double value = transform.bias[row];
        for (int column = 0; column < 3; column++) {
            value += transform.matrix[row][column] * rgb[column];
        }
        if (value < 0.0) value = 0.0;
        if (value > 255.0) value = 255.0;
        outRGB[row] = (uint8_t)lround(value);
    }
}

static BOOL RLVFilterEncodeCoefficient(double coefficient, int32_t divisor, int16_t *output)
{
    double value = coefficient * (double)divisor;
    if (!isfinite(value) || value < -32767.0 || value > 32767.0) return NO;
    *output = (int16_t)lround(value);
    return YES;
}

static BOOL RLVFilterEncodePostBias(double bias, int32_t divisor, int32_t *output)
{
    double value = bias * (double)divisor + (double)(divisor / 2);
    if (!isfinite(value) || value < -2147483640.0 || value > 2147483640.0) return NO;
    *output = (int32_t)lround(value);
    return YES;
}

BOOL RLVFilterBuildYCbCrMatrix(RLVCameraFilter filter,
                               BOOL fullRange,
                               int16_t matrix[9],
                               int32_t postBias[3],
                               int32_t divisor)
{
    if (!matrix || !postBias || divisor <= 0) return NO;
    RLVFilterColorTransform transform = RLVFilterColorTransformForFilter(filter);
    double conversion[3][3];
    double conversionBias[3];
    if (fullRange) {
        const double coefficients[3][3] = {
            { 1.0, 0.0, 1.402 },
            { 1.0, -0.344136, -0.714136 },
            { 1.0, 1.772, 0.0 }
        };
        memcpy(conversion, coefficients, sizeof(conversion));
        conversionBias[0] = -1.402 * 128.0;
        conversionBias[1] = (0.344136 + 0.714136) * 128.0;
        conversionBias[2] = -1.772 * 128.0;
    } else {
        const double lumaScale = 255.0 / 219.0;
        const double chromaScale = 255.0 / 224.0;
        const double coefficients[3][3] = {
            { lumaScale, 0.0, 1.402 * chromaScale },
            { lumaScale, -0.344136 * chromaScale, -0.714136 * chromaScale },
            { lumaScale, 1.772 * chromaScale, 0.0 }
        };
        memcpy(conversion, coefficients, sizeof(conversion));
        conversionBias[0] = -16.0 * lumaScale - 128.0 * 1.402 * chromaScale;
        conversionBias[1] = -16.0 * lumaScale + 128.0 * (0.344136 + 0.714136) * chromaScale;
        conversionBias[2] = -16.0 * lumaScale - 128.0 * 1.772 * chromaScale;
    }
    for (int row = 0; row < 3; row++) {
        double combined[3] = { 0.0, 0.0, 0.0 };
        double combinedBias = transform.bias[row];
        for (int column = 0; column < 3; column++) {
            combinedBias += transform.matrix[row][column] * conversionBias[column];
            for (int source = 0; source < 3; source++) {
                combined[source] += transform.matrix[row][column] * conversion[column][source];
            }
        }
        // vImage stores the matrix by source plane, then destination plane.
        for (int source = 0; source < 3; source++) {
            if (!RLVFilterEncodeCoefficient(combined[source], divisor, &matrix[source * 3 + row])) {
                return NO;
            }
        }
        if (!RLVFilterEncodePostBias(combinedBias, divisor, &postBias[row])) return NO;
    }
    return YES;
}

BOOL RLVFilterBuildRGBMatrix(RLVCameraFilter filter,
                             int16_t matrix[9],
                             int32_t postBias[3],
                             int32_t divisor)
{
    if (!matrix || !postBias || divisor <= 0) return NO;
    if (!RLVCameraFilterIsValid(filter)) filter = RLVCameraFilterOriginal;
    RLVFilterColorTransform transform = RLVFilterColorTransformForFilter(filter);
    // vImage stores the matrix by source plane, then destination plane.
    for (int source = 0; source < 3; source++) {
        for (int row = 0; row < 3; row++) {
            if (!RLVFilterEncodeCoefficient(transform.matrix[row][source], divisor,
                                            &matrix[source * 3 + row])) return NO;
        }
    }
    for (int row = 0; row < 3; row++) {
        if (!RLVFilterEncodePostBias(transform.bias[row], divisor, &postBias[row])) return NO;
    }
    return YES;
}

BOOL RLVFilterBuildRGBAMatrix(RLVCameraFilter filter,
                              int16_t matrix[16],
                              int32_t postBias[4],
                              int32_t divisor)
{
    if (!matrix || !postBias || divisor <= 0) return NO;
    RLVFilterColorTransform transform = RLVFilterColorTransformForFilter(filter);
    // vImage stores the matrix by source channel (RGBA), then destination channel.
    for (int source = 0; source < 3; source++) {
        for (int row = 0; row < 3; row++) {
            if (!RLVFilterEncodeCoefficient(transform.matrix[row][source], divisor,
                                            &matrix[source * 4 + row])) return NO;
        }
        matrix[source * 4 + 3] = 0;
    }
    for (int row = 0; row < 3; row++) {
        matrix[3 * 4 + row] = 0;
        if (!RLVFilterEncodePostBias(transform.bias[row], divisor, &postBias[row])) return NO;
    }
    matrix[3 * 4 + 3] = (int16_t)divisor;
    postBias[3] = divisor / 2;
    return YES;
}
#endif
