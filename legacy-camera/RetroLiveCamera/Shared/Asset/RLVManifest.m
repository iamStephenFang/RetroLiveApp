#import "RLVManifest.h"
#import <CommonCrypto/CommonDigest.h>
#import <limits.h>
#import <math.h>

static BOOL RLVIsNumber(id value)
{
    return [value isKindOfClass:[NSNumber class]] &&
        CFGetTypeID((__bridge CFTypeRef)value) != CFBooleanGetTypeID() && isfinite([value doubleValue]);
}

static BOOL RLVIsIntegerInRange(id value, long long minimum, long long maximum)
{
    if (!RLVIsNumber(value)) return NO;
    long long integer = [value longLongValue];
    return integer >= minimum && integer <= maximum && [value isEqualToNumber:@(integer)];
}

static BOOL RLVIsValidResource(id value, BOOL hasDimensions)
{
    if (![value isKindOfClass:[NSDictionary class]]) return NO;
    NSString *hash = [value objectForKey:@"sha256"];
    NSCharacterSet *invalid = [[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdef"] invertedSet];
    if (!RLVIsIntegerInRange([value objectForKey:@"byteLength"], 1, LLONG_MAX) ||
        ![hash isKindOfClass:[NSString class]] || [hash length] != 64 ||
        [hash rangeOfCharacterFromSet:invalid].location != NSNotFound) return NO;
    return !hasDimensions || (RLVIsIntegerInRange([value objectForKey:@"width"], 1, INT_MAX) &&
        RLVIsIntegerInRange([value objectForKey:@"height"], 1, INT_MAX));
}

@implementation RLVManifest

+ (NSDictionary *)manifestForEvent:(RLVCaptureEvent *)event
                         photoData:(NSData *)photoData
                        motionData:(NSData *)motionData
                     thumbnailData:(NSData *)thumbnailData
                              width:(NSUInteger)width
                             height:(NSUInteger)height
                       capabilities:(RLVDeviceCapabilities *)capabilities
{
    if (!event.assetId || !event.shutterTimestamp || !photoData) return nil;
    NSMutableDictionary *manifest = [NSMutableDictionary dictionaryWithDictionary:@{
        @"schemaVersion": @1,
        @"assetId": event.assetId,
        @"createdAt": [self ISO8601StringFromDate:event.shutterTimestamp],
        @"orientation": @(event.orientation),
        @"aspectRatio": event.aspectRatio ?: @"4:3",
        @"deviceModelIdentifier": capabilities.modelIdentifier ?: @"unknown",
        @"photo": @{
            @"width": @(width), @"height": @(height),
            @"byteLength": @([photoData length]), @"sha256": [self SHA256ForData:photoData]
        }
    }];
    if (motionData) {
        [manifest setObject:@{
            @"width": @(event.motionWidth), @"height": @(event.motionHeight),
            @"durationSeconds": @(event.motionDurationSeconds),
            @"stillImageTimeSeconds": @(event.stillImageTimeSeconds),
            @"byteLength": @([motionData length]), @"sha256": [self SHA256ForData:motionData]
        } forKey:@"motion"];
    }
    if (thumbnailData) {
        [manifest setObject:@{
            @"byteLength": @([thumbnailData length]), @"sha256": [self SHA256ForData:thumbnailData]
        } forKey:@"thumbnail"];
    }
    return manifest;
}

+ (BOOL)validateManifest:(id)manifest creationDate:(NSDate **)creationDate
{
    if (![manifest isKindOfClass:[NSDictionary class]] ||
        !RLVIsIntegerInRange([manifest objectForKey:@"schemaVersion"], 1, 1)) return NO;
    NSString *assetId = [manifest objectForKey:@"assetId"];
    NSString *deviceModel = [manifest objectForKey:@"deviceModelIdentifier"];
    NSDate *date = [self dateFromISO8601String:[manifest objectForKey:@"createdAt"]];
    if (![assetId isKindOfClass:[NSString class]] || ![[NSUUID alloc] initWithUUIDString:assetId] || !date ||
        !RLVIsIntegerInRange([manifest objectForKey:@"orientation"], 1, 8) ||
        ![@[@"4:3", @"1:1", @"16:9", @"original"] containsObject:[manifest objectForKey:@"aspectRatio"] ?: [NSNull null]] ||
        ![deviceModel isKindOfClass:[NSString class]] || [deviceModel length] == 0 ||
        !RLVIsValidResource([manifest objectForKey:@"photo"], YES)) return NO;

    id motion = [manifest objectForKey:@"motion"];
    if (motion && motion != [NSNull null]) {
        if (!RLVIsValidResource(motion, YES)) return NO;
        id duration = [motion objectForKey:@"durationSeconds"];
        id stillTime = [motion objectForKey:@"stillImageTimeSeconds"];
        if (!RLVIsNumber(duration) || !RLVIsNumber(stillTime) || [duration doubleValue] <= 0 ||
            [stillTime doubleValue] < 0 || [stillTime doubleValue] >= [duration doubleValue]) return NO;
    }
    id thumbnail = [manifest objectForKey:@"thumbnail"];
    if (thumbnail && thumbnail != [NSNull null] && !RLVIsValidResource(thumbnail, NO)) return NO;
    if (creationDate) *creationDate = date;
    return YES;
}

+ (NSData *)JSONDataForManifest:(NSDictionary *)manifest error:(NSError **)error
{
    return [NSJSONSerialization dataWithJSONObject:manifest options:NSJSONWritingPrettyPrinted error:error];
}

+ (NSString *)SHA256ForData:(NSData *)data
{
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256([data bytes], (CC_LONG)[data length], digest);
    NSMutableString *value = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
    for (NSUInteger index = 0; index < CC_SHA256_DIGEST_LENGTH; index++) {
        [value appendFormat:@"%02x", digest[index]];
    }
    return value;
}

+ (NSDateFormatter *)manifestDateFormatter
{
    NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
    formatter.locale = [[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
    formatter.dateFormat = @"yyyy-MM-dd'T'HH:mm:ss.SSS'Z'";
    return formatter;
}

+ (NSString *)ISO8601StringFromDate:(NSDate *)date
{
    return [[self manifestDateFormatter] stringFromDate:date];
}

+ (NSDate *)dateFromISO8601String:(NSString *)value
{
    if (![value isKindOfClass:[NSString class]]) return nil;
    NSDateFormatter *formatter = [self manifestDateFormatter];
    NSDate *date = [formatter dateFromString:value];
    return date && [[formatter stringFromDate:date] isEqualToString:value] ? date : nil;
}

@end
