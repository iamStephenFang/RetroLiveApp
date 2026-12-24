#import "RLVTransferRouter.h"
#import "RLVAsset.h"
#import "RLVAssetStore.h"
#import "RLVHTTPResponse.h"

NSString * const RLVTransferRouterDidPairNotification = @"RLVTransferRouterDidPairNotification";
NSString * const RLVTransferRouterPairedClientNameKey = @"RLVTransferRouterPairedClientName";

@interface RLVTransferRouter ()
@property (nonatomic, strong) RLVAssetStore *assetStore;
@property (nonatomic, copy) NSDictionary *deviceInfo;
@property (nonatomic, copy, readwrite) NSString *pairingCode;
@property (nonatomic, copy) NSString *sessionToken;
@property (nonatomic, strong) NSDate *sessionExpiration;
@property (nonatomic, copy, readwrite) NSString *pairedClientName;
@property (nonatomic, assign) NSUInteger failedPairingAttempts;
@property (nonatomic, strong) NSDate *pairingLockoutUntil;
@end

@implementation RLVTransferRouter

static BOOL RLVParseUnsignedInteger(NSString *value, unsigned long long *result)
{
    if (![value isKindOfClass:[NSString class]] || [value length] == 0) return NO;
    NSScanner *scanner = [NSScanner scannerWithString:value];
    long long parsed = 0;
    if (![scanner scanLongLong:&parsed] || ![scanner isAtEnd] || parsed < 0) return NO;
    if (result) *result = (unsigned long long)parsed;
    return YES;
}

static NSString *RLVPercentDecodedString(NSString *value)
{
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    // stringByRemovingPercentEncoding is unavailable on the iOS 6 deployment target.
    NSString *decoded = [value stringByReplacingPercentEscapesUsingEncoding:NSUTF8StringEncoding];
#pragma clang diagnostic pop
    return decoded;
}

- (id)initWithAssetStore:(RLVAssetStore *)assetStore deviceInfo:(NSDictionary *)deviceInfo pairingCode:(NSString *)pairingCode
{
    self = [super init];
    if (self) {
        _assetStore = assetStore;
        _deviceInfo = [deviceInfo copy];
        _pairingCode = [pairingCode copy];
    }
    return self;
}

- (RLVHTTPResponse *)responseForMethod:(NSString *)method path:(NSString *)path headers:(NSDictionary *)headers body:(NSData *)body
{
    NSRange queryMark = [path rangeOfString:@"?"];
    NSString *route = queryMark.location == NSNotFound ? path : [path substringToIndex:queryMark.location];
    NSString *query = queryMark.location == NSNotFound ? nil : [path substringFromIndex:queryMark.location + 1];
    route = RLVPercentDecodedString(route);
    if ([method isEqualToString:@"GET"] && [route isEqualToString:@"/api/v1/health"]) {
        NSDictionary *attributes = [[NSFileManager defaultManager] attributesOfFileSystemForPath:[self.assetStore.rootURL path] error:NULL];
        return [RLVHTTPResponse JSONResponseWithStatusCode:200 object:[NSDictionary dictionaryWithObjectsAndKeys:
            @"ok", @"status", [self ISO8601StringForDate:[NSDate date]], @"serverTime",
            [attributes objectForKey:NSFileSystemFreeSize] ?: [NSNumber numberWithUnsignedLongLong:0], @"freeDiskBytes", nil]];
    }
    if ([method isEqualToString:@"POST"] && [route isEqualToString:@"/api/v1/session"]) {
        return [self pairingResponseForBody:body];
    }
    if (![self isAuthorizedWithHeaders:headers]) {
        return [self errorResponseWithStatus:401 message:@"Missing, expired, or invalid bearer token."];
    }
    if ([method isEqualToString:@"GET"] && [route isEqualToString:@"/api/v1/device"]) {
        NSMutableDictionary *info = [NSMutableDictionary dictionaryWithDictionary:self.deviceInfo];
        [info setObject:[NSNumber numberWithUnsignedInteger:[[self.assetStore loadAssets:NULL] count]] forKey:@"assetCount"];
        return [RLVHTTPResponse JSONResponseWithStatusCode:200 object:info];
    }
    if ([method isEqualToString:@"GET"] && [route isEqualToString:@"/api/v1/assets"]) {
        return [self assetListResponseWithQuery:[self queryDictionary:query]];
    }
    if ([method isEqualToString:@"GET"] && [route hasPrefix:@"/api/v1/assets/"]) {
        return [self assetResponseForRoute:route headers:headers];
    }
    return [self errorResponseWithStatus:404 message:@"Route not found."];
}

- (RLVHTTPResponse *)pairingResponseForBody:(NSData *)body
{
    @synchronized(self) {
        if ([self.pairingLockoutUntil compare:[NSDate date]] == NSOrderedDescending) {
            return [self errorResponseWithStatus:429 message:@"Too many pairing attempts. Try again shortly."];
        }
    }
    NSDictionary *request = body ? [NSJSONSerialization JSONObjectWithData:body options:0 error:NULL] : nil;
    NSString *code = [request isKindOfClass:[NSDictionary class]] ? [request objectForKey:@"pairingCode"] : nil;
    NSString *clientName = [request isKindOfClass:[NSDictionary class]] ? [request objectForKey:@"clientName"] : nil;
    if (![code isKindOfClass:[NSString class]] || ![code isEqualToString:self.pairingCode] ||
        ![clientName isKindOfClass:[NSString class]] || [clientName length] == 0 || [clientName length] > 100) {
        @synchronized(self) {
            self.failedPairingAttempts += 1;
            if (self.failedPairingAttempts >= 5) {
                self.failedPairingAttempts = 0;
                self.pairingLockoutUntil = [NSDate dateWithTimeIntervalSinceNow:30.0];
            }
        }
        return [self errorResponseWithStatus:401 message:@"Invalid pairing code or client name."];
    }
    @synchronized(self) {
        self.failedPairingAttempts = 0;
        self.pairingLockoutUntil = nil;
        self.sessionToken = [NSString stringWithFormat:@"%@%@", [[NSUUID UUID] UUIDString], [[NSUUID UUID] UUIDString]];
        self.sessionExpiration = [NSDate dateWithTimeIntervalSinceNow:900.0];
        self.pairedClientName = clientName;
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:RLVTransferRouterDidPairNotification object:self
        userInfo:[NSDictionary dictionaryWithObject:clientName forKey:RLVTransferRouterPairedClientNameKey]];
    return [RLVHTTPResponse JSONResponseWithStatusCode:200 object:[NSDictionary dictionaryWithObjectsAndKeys:
        self.sessionToken, @"token", [NSNumber numberWithInteger:900], @"expiresInSeconds", nil]];
}

- (BOOL)isAuthorizedWithHeaders:(NSDictionary *)headers
{
    NSString *authorization = [headers objectForKey:@"authorization"];
    if (![authorization hasPrefix:@"Bearer "]) return NO;
    NSString *token = [authorization substringFromIndex:7];
    @synchronized(self) {
        return self.sessionToken != nil && [token isEqualToString:self.sessionToken] &&
            [self.sessionExpiration compare:[NSDate date]] == NSOrderedDescending;
    }
}

- (RLVHTTPResponse *)assetListResponseWithQuery:(NSDictionary *)query
{
    NSInteger limit = 50;
    NSString *limitValue = [query objectForKey:@"limit"];
    if (limitValue) {
        unsigned long long parsedLimit = 0;
        if (!RLVParseUnsignedInteger(limitValue, &parsedLimit) || parsedLimit > NSIntegerMax) {
            return [self errorResponseWithStatus:400 message:@"limit must be an integer between 1 and 100."];
        }
        limit = (NSInteger)parsedLimit;
    }
    NSString *cursor = [query objectForKey:@"cursor"];
    if (limit < 1 || limit > 100) return [self errorResponseWithStatus:400 message:@"limit must be between 1 and 100."];
    NSArray *assets = [self.assetStore loadAssets:NULL] ?: [NSArray array];
    NSUInteger start = 0;
    if ([cursor length] > 0) {
        BOOL found = NO;
        for (NSUInteger index = 0; index < [assets count]; index++) {
            if ([[[assets objectAtIndex:index] assetId] isEqualToString:cursor]) {
                start = index + 1;
                found = YES;
                break;
            }
        }
        if (!found) return [self errorResponseWithStatus:400 message:@"cursor does not identify a committed asset."];
    }
    NSUInteger end = MIN([assets count], start + (NSUInteger)limit);
    NSMutableArray *items = [NSMutableArray array];
    for (NSUInteger index = start; index < end; index++) {
        RLVAsset *asset = [assets objectAtIndex:index];
        NSString *base = [NSString stringWithFormat:@"/api/v1/assets/%@", asset.assetId];
        NSMutableDictionary *item = [NSMutableDictionary dictionaryWithObjectsAndKeys:asset.assetId, @"assetId",
            [self ISO8601StringForDate:asset.createdAt], @"createdAt",
            [base stringByAppendingString:@"/manifest"], @"manifestURL",
            [NSNumber numberWithBool:[asset hasMotion]], @"hasMotion", nil];
        if (asset.thumbnailURL) {
            [item setObject:[base stringByAppendingString:@"/thumbnail"] forKey:@"thumbnailURL"];
        }
        [items addObject:item];
    }
    id nextCursor = end < [assets count] && end > 0 ? [[assets objectAtIndex:end - 1] assetId] : [NSNull null];
    return [RLVHTTPResponse JSONResponseWithStatusCode:200 object:[NSDictionary dictionaryWithObjectsAndKeys:items, @"items", nextCursor, @"nextCursor", nil]];
}

- (RLVHTTPResponse *)assetResponseForRoute:(NSString *)route headers:(NSDictionary *)headers
{
    NSArray *parts = [route componentsSeparatedByString:@"/"];
    if ([parts count] != 6) return [self errorResponseWithStatus:404 message:@"Asset route not found."];
    NSString *assetId = [parts objectAtIndex:4];
    NSString *resource = [parts objectAtIndex:5];
    if ([[NSUUID alloc] initWithUUIDString:assetId] == nil) {
        return [self errorResponseWithStatus:404 message:@"Asset not found."];
    }
    RLVAsset *asset = [self.assetStore loadAssetWithIdentifier:assetId error:NULL];
    if (!asset) return [self errorResponseWithStatus:404 message:@"Asset not found."];
    if ([resource isEqualToString:@"caption"]) {
        NSError *error = nil;
        NSString *caption = [self.assetStore captionForAsset:asset error:&error];
        if (error) return [self errorResponseWithStatus:500 message:@"Unable to read asset caption."];
        RLVHTTPResponse *response = [RLVHTTPResponse JSONResponseWithStatusCode:200
            object:@{@"caption": [caption length] > 0 ? (id)caption : [NSNull null]}];
        response.headers = @{@"Content-Type": @"application/json; charset=utf-8", @"Cache-Control": @"no-store"};
        return response;
    }
    NSURL *fileURL = nil;
    NSString *contentType = @"application/octet-stream";
    BOOL supportsRange = NO;
    if ([resource isEqualToString:@"manifest"]) {
        fileURL = asset.manifestURL;
        contentType = @"application/json; charset=utf-8";
    } else if ([resource isEqualToString:@"photo"]) {
        fileURL = asset.photoURL;
        contentType = @"image/jpeg";
        supportsRange = YES;
    } else if ([resource isEqualToString:@"motion"]) {
        fileURL = asset.motionURL;
        contentType = @"video/quicktime";
        supportsRange = YES;
    } else if ([resource isEqualToString:@"thumbnail"]) {
        fileURL = asset.thumbnailURL;
        contentType = @"image/jpeg";
        supportsRange = YES;
    }
    if (!fileURL || ![[NSFileManager defaultManager] fileExistsAtPath:[fileURL path]]) {
        return [self errorResponseWithStatus:404 message:@"Asset resource not found."];
    }
    unsigned long long size = [[[[NSFileManager defaultManager] attributesOfItemAtPath:[fileURL path] error:NULL] objectForKey:NSFileSize] unsignedLongLongValue];
    unsigned long long offset = 0;
    unsigned long long length = size;
    BOOL partial = NO;
    NSString *range = supportsRange ? [headers objectForKey:@"range"] : nil;
    if (range && ![self parseRange:range size:size offset:&offset length:&length]) {
        RLVHTTPResponse *response = [self errorResponseWithStatus:416 message:@"Requested range is not satisfiable."];
        response.headers = [NSDictionary dictionaryWithObjectsAndKeys:@"application/json; charset=utf-8", @"Content-Type",
            [NSString stringWithFormat:@"bytes */%llu", size], @"Content-Range", nil];
        return response;
    } else if (range) {
        partial = YES;
    }
    RLVHTTPResponse *response = [[RLVHTTPResponse alloc] init];
    response.statusCode = partial ? 206 : 200;
    NSMutableDictionary *responseHeaders = [NSMutableDictionary dictionaryWithObject:contentType forKey:@"Content-Type"];
    if (supportsRange) [responseHeaders setObject:@"bytes" forKey:@"Accept-Ranges"];
    if (partial) [responseHeaders setObject:[NSString stringWithFormat:@"bytes %llu-%llu/%llu", offset, offset + length - 1, size] forKey:@"Content-Range"];
    response.headers = responseHeaders;
    response.fileURL = fileURL;
    response.fileOffset = offset;
    response.fileLength = length;
    return response;
}

- (BOOL)parseRange:(NSString *)range size:(unsigned long long)size offset:(unsigned long long *)offset length:(unsigned long long *)length
{
    if (![range hasPrefix:@"bytes="] || [range rangeOfString:@","].location != NSNotFound || size == 0) return NO;
    NSArray *bounds = [[range substringFromIndex:6] componentsSeparatedByString:@"-"];
    if ([bounds count] != 2) return NO;
    NSString *first = [bounds objectAtIndex:0];
    NSString *second = [bounds objectAtIndex:1];
    if ([first length] == 0) {
        unsigned long long suffix = 0;
        if (!RLVParseUnsignedInteger(second, &suffix)) return NO;
        if (suffix == 0) return NO;
        *length = MIN(suffix, size);
        *offset = size - *length;
        return YES;
    }
    unsigned long long start = 0;
    if (!RLVParseUnsignedInteger(first, &start)) return NO;
    if (start >= size) return NO;
    unsigned long long end = size - 1;
    if ([second length] && !RLVParseUnsignedInteger(second, &end)) return NO;
    if (end < start) return NO;
    end = MIN(end, size - 1);
    *offset = start;
    *length = end - start + 1;
    return YES;
}

- (NSDictionary *)queryDictionary:(NSString *)query
{
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    for (NSString *pair in [query componentsSeparatedByString:@"&"]) {
        NSRange equals = [pair rangeOfString:@"="];
        if (equals.location == NSNotFound) continue;
        NSString *key = RLVPercentDecodedString([pair substringToIndex:equals.location]);
        NSString *value = RLVPercentDecodedString([pair substringFromIndex:equals.location + 1]);
        if (key && value) [result setObject:value forKey:key];
    }
    return result;
}

- (RLVHTTPResponse *)errorResponseWithStatus:(NSInteger)status message:(NSString *)message
{
    return [RLVHTTPResponse JSONResponseWithStatusCode:status object:[NSDictionary dictionaryWithObject:message forKey:@"error"]];
}

- (NSString *)ISO8601StringForDate:(NSDate *)date
{
    NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
    formatter.locale = [[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
    formatter.dateFormat = @"yyyy-MM-dd'T'HH:mm:ss.SSS'Z'";
    return [formatter stringFromDate:date ?: [NSDate date]];
}

@synthesize assetStore = _assetStore;
@synthesize deviceInfo = _deviceInfo;
@synthesize pairingCode = _pairingCode;
@synthesize sessionToken = _sessionToken;
@synthesize sessionExpiration = _sessionExpiration;
@synthesize pairedClientName = _pairedClientName;
@synthesize failedPairingAttempts = _failedPairingAttempts;
@synthesize pairingLockoutUntil = _pairingLockoutUntil;

@end
