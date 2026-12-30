#import <CommonCrypto/CommonHMAC.h>
#import <CommonCrypto/CommonDigest.h>
#import "RLVTransferRouter.h"
#import "RLVAsset.h"
#import "RLVAssetStore.h"
#import "RLVHTTPResponse.h"
#import "RLVManifest.h"
#import "RLVSystemPhotoSource.h"

NSString * const RLVTransferRouterDidPairNotification = @"RLVTransferRouterDidPairNotification";
NSString * const RLVTransferRouterPairedClientNameKey = @"RLVTransferRouterPairedClientName";

@interface RLVTransferRouter ()
@property (nonatomic, strong) RLVAssetStore *assetStore;
@property (nonatomic, copy) NSDictionary *deviceInfo;
@property (nonatomic, copy, readwrite) NSString *pairingCode;
@property (nonatomic, copy) NSString *challenge;
@property (nonatomic, strong) NSDate *challengeExpiration;
@property (nonatomic, copy) NSString *sessionToken;
@property (nonatomic, strong) NSDate *sessionExpiration;
@property (nonatomic, copy, readwrite) NSString *pairedClientName;
@property (nonatomic, assign) NSUInteger failedPairingAttempts;
@property (nonatomic, strong) NSDate *pairingLockoutUntil;
@property (nonatomic, strong) id<RLVTrustedClientStoring> trustedClientStore;
@property (nonatomic, strong) id<RLVSystemPhotoSource> systemPhotoSource;
@end

static NSString * const RLVTrustedClientsDefaultsKey = @"RLVTrustedClients";

@implementation RLVTrustedClientDefaultsStore {
    NSUserDefaults *_defaults;
}

- (id)initWithUserDefaults:(NSUserDefaults *)userDefaults
{
    self = [super init];
    if (self) {
        _defaults = userDefaults;
    }
    return self;
}

- (NSDictionary *)trustedClientForIdentifier:(NSString *)clientId
{
    if ([clientId length] == 0) return nil;
    @synchronized(_defaults) {
        NSDictionary *clients = [_defaults objectForKey:RLVTrustedClientsDefaultsKey];
        id client = [clients isKindOfClass:[NSDictionary class]] ? [clients objectForKey:clientId] : nil;
        return [client isKindOfClass:[NSDictionary class]] ? [NSDictionary dictionaryWithDictionary:client] : nil;
    }
}

- (void)saveTrustedClient:(NSDictionary *)client forIdentifier:(NSString *)clientId
{
    if ([clientId length] == 0 || ![client isKindOfClass:[NSDictionary class]]) return;
    @synchronized(_defaults) {
        id existing = [_defaults objectForKey:RLVTrustedClientsDefaultsKey];
        NSMutableDictionary *clients = [existing isKindOfClass:[NSDictionary class]]
            ? [NSMutableDictionary dictionaryWithDictionary:existing]
            : [NSMutableDictionary dictionary];
        [clients setObject:[NSDictionary dictionaryWithDictionary:client] forKey:clientId];
        [_defaults setObject:clients forKey:RLVTrustedClientsDefaultsKey];
        [_defaults synchronize];
    }
}

- (void)removeTrustedClientForIdentifier:(NSString *)clientId
{
    if ([clientId length] == 0) return;
    @synchronized(_defaults) {
        id existing = [_defaults objectForKey:RLVTrustedClientsDefaultsKey];
        if (![existing isKindOfClass:[NSDictionary class]] ||
            [existing objectForKey:clientId] == nil) return;
        NSMutableDictionary *clients = [NSMutableDictionary dictionaryWithDictionary:existing];
        [clients removeObjectForKey:clientId];
        if ([clients count] == 0) {
            [_defaults removeObjectForKey:RLVTrustedClientsDefaultsKey];
        } else {
            [_defaults setObject:clients forKey:RLVTrustedClientsDefaultsKey];
        }
        [_defaults synchronize];
    }
}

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

static NSString *RLVSessionProof(NSString *key, NSString *clientId, NSString *challenge)
{
    NSData *keyBytes = [key dataUsingEncoding:NSUTF8StringEncoding];
    NSString *message = [NSString stringWithFormat:@"retrolive-session-v1|%@|%@", clientId, challenge];
    NSData *data = [message dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CCHmac(kCCHmacAlgSHA256, [keyBytes bytes], [keyBytes length], [data bytes], [data length], digest);
    NSMutableString *hex = [NSMutableString stringWithCapacity:sizeof(digest) * 2];
    for (NSUInteger i = 0; i < sizeof(digest); i++) [hex appendFormat:@"%02x", digest[i]];
    return hex;
}

static BOOL RLVConstantTimeEqualStrings(NSString *left, NSString *right)
{
    if (![left isKindOfClass:[NSString class]] || ![right isKindOfClass:[NSString class]]) return NO;
    NSData *leftData = [left dataUsingEncoding:NSUTF8StringEncoding];
    NSData *rightData = [right dataUsingEncoding:NSUTF8StringEncoding];
    if ([leftData length] == 0 || [leftData length] != [rightData length]) return NO;
    const unsigned char *leftBytes = [leftData bytes];
    const unsigned char *rightBytes = [rightData bytes];
    unsigned char difference = 0;
    for (NSUInteger index = 0; index < [leftData length]; index++) {
        difference |= leftBytes[index] ^ rightBytes[index];
    }
    return difference == 0;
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
    return [self initWithAssetStore:assetStore deviceInfo:deviceInfo pairingCode:pairingCode
        trustedClientStore:nil];
}

- (id)initWithAssetStore:(RLVAssetStore *)assetStore
              deviceInfo:(NSDictionary *)deviceInfo
             pairingCode:(NSString *)pairingCode
      trustedClientStore:(id<RLVTrustedClientStoring>)trustedClientStore
{
    self = [super init];
    if (self) {
        _assetStore = assetStore;
        _deviceInfo = [deviceInfo copy];
        _pairingCode = [pairingCode copy];
        _trustedClientStore = trustedClientStore ?: [[RLVTrustedClientDefaultsStore alloc]
            initWithUserDefaults:[NSUserDefaults standardUserDefaults]];
        _systemPhotoSource = nil;
    }
    return self;
}

- (id)initWithAssetStore:(RLVAssetStore *)assetStore
              deviceInfo:(NSDictionary *)deviceInfo
             pairingCode:(NSString *)pairingCode
       systemPhotoSource:(id<RLVSystemPhotoSource>)systemPhotoSource
{
    self = [super init];
    if (self) {
        _assetStore = assetStore;
        _deviceInfo = [deviceInfo copy];
        _pairingCode = [pairingCode copy];
        _trustedClientStore = [[RLVTrustedClientDefaultsStore alloc]
            initWithUserDefaults:[NSUserDefaults standardUserDefaults]];
        _systemPhotoSource = systemPhotoSource;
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
        NSString *challenge;
        @synchronized(self) {
            if (!self.challenge || [self.challengeExpiration timeIntervalSinceNow] <= 0) {
                self.challenge = [self generateToken];
                self.challengeExpiration = [NSDate dateWithTimeIntervalSinceNow:60];
            }
            challenge = self.challenge;
        }
        return [RLVHTTPResponse JSONResponseWithStatusCode:200 object:[NSDictionary dictionaryWithObjectsAndKeys:
            @"ok", @"status", [self ISO8601StringForDate:[NSDate date]], @"serverTime",
            [attributes objectForKey:NSFileSystemFreeSize] ?: [NSNumber numberWithUnsignedLongLong:0], @"freeDiskBytes",
            challenge, @"challenge", [self.deviceInfo objectForKey:@"deviceId"], @"deviceId", nil]];
    }
    if ([method isEqualToString:@"POST"] && [route isEqualToString:@"/api/v1/session"]) {
        return [self sessionResponseForBody:body];
    }
    if (![self isAuthorizedWithHeaders:headers]) {
        return [self errorResponseWithStatus:401 message:@"Missing, expired, or invalid bearer token."];
    }
    if ([method isEqualToString:@"GET"] && [route isEqualToString:@"/api/v1/device"]) {
        NSMutableDictionary *info = [NSMutableDictionary dictionaryWithDictionary:self.deviceInfo];
        [info setObject:[NSNumber numberWithUnsignedInteger:[[self visibleAssetEntriesIncludingDevicePhotos:[self includesDevicePhotosForHeaders:headers]] count]] forKey:@"assetCount"];
        NSDictionary *existingCapabilities = [self.deviceInfo objectForKey:@"capabilities"];
        NSMutableDictionary *capabilities = [NSMutableDictionary dictionaryWithDictionary:
            [existingCapabilities isKindOfClass:[NSDictionary class]] ? existingCapabilities : [NSDictionary dictionary]];
        [capabilities setObject:[NSNumber numberWithBool:[self includesDevicePhotosForHeaders:headers]] forKey:@"devicePhotoLibrary"];
        [info setObject:[capabilities copy] forKey:@"capabilities"];
        return [RLVHTTPResponse JSONResponseWithStatusCode:200 object:info];
    }
    if ([method isEqualToString:@"GET"] && [route isEqualToString:@"/api/v1/assets"]) {
        return [self assetListResponseWithQuery:[self queryDictionary:query] headers:headers];
    }
    if ([method isEqualToString:@"GET"] && [route hasPrefix:@"/api/v1/assets/"]) {
        return [self assetResponseForRoute:route headers:headers];
    }
    return [self errorResponseWithStatus:404 message:@"Route not found."];
}

- (RLVHTTPResponse *)sessionResponseForBody:(NSData *)body
{
    NSDictionary *request = body ? [NSJSONSerialization JSONObjectWithData:body options:0 error:NULL] : nil;
    if (![request isKindOfClass:[NSDictionary class]]) return [self unauthorizedSessionResponse];
    if ([request objectForKey:@"pairingCode"] != nil) {
        return [self pairingResponseForRequest:request];
    }
    return [self rememberedSessionResponseForRequest:request];
}

- (RLVHTTPResponse *)pairingResponseForRequest:(NSDictionary *)request
{
    @synchronized(self) {
        if ([self.pairingLockoutUntil compare:[NSDate date]] == NSOrderedDescending) {
            return [self errorResponseWithStatus:429 message:@"Too many pairing attempts. Try again shortly."];
        }
    }
    NSString *code = [request objectForKey:@"pairingCode"];
    NSString *clientName = [request objectForKey:@"clientName"];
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
    NSString *clientId = [self validClientIdentifier:[request objectForKey:@"clientId"]];
    id rememberValue = [request objectForKey:@"rememberDevice"];
    BOOL rememberDevice = [rememberValue isKindOfClass:[NSNumber class]] && [rememberValue boolValue];
    NSString *deviceToken = nil;
    // Earlier importers sent rememberDevice without a clientId and only understand bearer sessions.
    if ([request objectForKey:@"clientId"] != nil && clientId == nil) return [self unauthorizedSessionResponse];
    if (rememberDevice && clientId != nil) {
        deviceToken = [self generateToken];
        NSDictionary *trustedClient = [NSDictionary dictionaryWithObjectsAndKeys:
            [RLVManifest SHA256ForData:[deviceToken dataUsingEncoding:NSUTF8StringEncoding]], @"tokenHash",
            clientName, @"clientName", nil];
        [self.trustedClientStore saveTrustedClient:trustedClient forIdentifier:clientId];
    } else if (clientId != nil) {
        [self.trustedClientStore removeTrustedClientForIdentifier:clientId];
    }
    @synchronized(self) {
        self.failedPairingAttempts = 0;
        self.pairingLockoutUntil = nil;
    }
    return [self issueSessionForClient:clientName identifier:clientId deviceToken:deviceToken];
}

- (RLVHTTPResponse *)issueSessionForClient:(NSString *)clientName
                               identifier:(NSString *)clientId
                              deviceToken:(NSString *)deviceToken
{
    NSString *token = [self generateToken];
    @synchronized(self) {
        self.challenge = nil;
        self.sessionToken = token;
        self.sessionExpiration = [NSDate dateWithTimeIntervalSinceNow:900.0];
        self.pairedClientName = clientName;
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:RLVTransferRouterDidPairNotification object:self
        userInfo:[NSDictionary dictionaryWithObject:clientName forKey:RLVTransferRouterPairedClientNameKey]];
    NSMutableDictionary *response = [NSMutableDictionary dictionaryWithObjectsAndKeys:
        token, @"token", [NSNumber numberWithInteger:900], @"expiresInSeconds", nil];
    if (deviceToken != nil) {
        [response setObject:deviceToken forKey:@"deviceToken"];
        [response setObject:clientId forKey:@"clientId"];
    }
    return [RLVHTTPResponse JSONResponseWithStatusCode:200 object:response];
}

- (RLVHTTPResponse *)rememberedSessionResponseForRequest:(NSDictionary *)request
{
    NSString *clientId = [self validClientIdentifier:[request objectForKey:@"clientId"]];
    NSString *challenge = [request objectForKey:@"challenge"];
    NSString *proof = [request objectForKey:@"proof"];
    if (!clientId || ![challenge isKindOfClass:[NSString class]] ||
        ![proof isKindOfClass:[NSString class]] || [proof length] != 64) {
        return [self unauthorizedSessionResponse];
    }
    @synchronized(self) {
        if (![challenge isEqualToString:self.challenge] || [self.challengeExpiration timeIntervalSinceNow] <= 0) {
            return [self errorResponseWithStatus:409 message:@"Refresh the reconnect challenge."];
        }
        NSDictionary *client = [self.trustedClientStore trustedClientForIdentifier:clientId];
        NSString *key = [client objectForKey:@"tokenHash"];
        NSString *name = [client objectForKey:@"clientName"];
        if (![key isKindOfClass:[NSString class]] || [key length] != 64 ||
            ![name isKindOfClass:[NSString class]] ||
            !RLVConstantTimeEqualStrings(proof, RLVSessionProof(key, clientId, challenge))) {
            return [self unauthorizedSessionResponse];
        }
        return [self issueSessionForClient:name identifier:clientId deviceToken:nil];
    }
}

- (NSString *)validClientIdentifier:(id)value
{
    if (![value isKindOfClass:[NSString class]]) return nil;
    NSString *clientId = value;
    NSUUID *uuid = [[NSUUID alloc] initWithUUIDString:clientId];
    if (uuid == nil || ![[uuid UUIDString] isEqualToString:clientId]) return nil;
    return clientId;
}

- (NSString *)generateToken
{
    return [NSString stringWithFormat:@"%@%@", [[NSUUID UUID] UUIDString], [[NSUUID UUID] UUIDString]];
}

- (RLVHTTPResponse *)unauthorizedSessionResponse
{
    return [self errorResponseWithStatus:401 message:@"Invalid pairing code, client identifier, or proof."];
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

- (BOOL)includesDevicePhotosForHeaders:(NSDictionary *)headers
{
    return self.systemPhotoSource != nil &&
        [[headers objectForKey:@"x-retrolive-device-photos"] isEqualToString:@"original"];
}

- (NSArray *)systemPhotoSummaries
{
    if (!self.systemPhotoSource) return [NSArray array];
    NSArray *summaries = [self.systemPhotoSource photoSummariesWithError:NULL];
    return [summaries isKindOfClass:[NSArray class]] ? summaries : [NSArray array];
}

/// Committed assets first in store order, then visible device photos newest first.
- (NSArray *)visibleAssetEntriesIncludingDevicePhotos:(BOOL)includePhotos
{
    NSMutableArray *entries = [NSMutableArray array];
    NSMutableSet *seenAssetIds = [NSMutableSet set];
    for (RLVAsset *asset in [self.assetStore loadAssets:NULL] ?: [NSArray array]) {
        if ([asset.assetId length] == 0) continue;
        NSMutableDictionary *entry = [NSMutableDictionary dictionaryWithObjectsAndKeys:
            asset.assetId, @"assetId",
            asset.createdAt ?: [NSDate date], @"createdAt",
            [NSNumber numberWithBool:[asset hasMotion]], @"hasMotion",
            [NSNumber numberWithBool:asset.thumbnailURL != nil], @"hasThumbnail", nil];
        [entries addObject:entry];
        [seenAssetIds addObject:asset.assetId];
    }
    if (!includePhotos) return entries;
    for (RLVSystemPhotoSummary *summary in [self systemPhotoSummaries]) {
        if (![summary isKindOfClass:[RLVSystemPhotoSummary class]]) continue;
        NSString *assetId = summary.assetId;
        NSDate *createdAt = summary.createdAt;
        if ([assetId length] == 0 || ![[NSUUID alloc] initWithUUIDString:assetId] ||
            ![createdAt isKindOfClass:[NSDate class]] || [seenAssetIds containsObject:assetId]) continue;
        NSMutableDictionary *entry = [NSMutableDictionary dictionaryWithObjectsAndKeys:
            assetId, @"assetId", createdAt, @"createdAt",
            [NSNumber numberWithBool:NO], @"hasMotion",
            [NSNumber numberWithBool:YES], @"hasThumbnail",
            @"deviceLibrary", @"origin", nil];
        [entries addObject:entry];
        [seenAssetIds addObject:assetId];
    }
    return entries;
}

- (RLVHTTPResponse *)assetListResponseWithQuery:(NSDictionary *)query headers:(NSDictionary *)headers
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
    NSArray *entries = [self visibleAssetEntriesIncludingDevicePhotos:[self includesDevicePhotosForHeaders:headers]];
    NSUInteger start = 0;
    if ([cursor length] > 0) {
        BOOL found = NO;
        for (NSUInteger index = 0; index < [entries count]; index++) {
            if ([[[entries objectAtIndex:index] objectForKey:@"assetId"] isEqualToString:cursor]) {
                start = index + 1;
                found = YES;
                break;
            }
        }
        if (!found) return [self errorResponseWithStatus:400 message:@"cursor does not identify a visible asset."];
    }
    NSUInteger end = MIN([entries count], start + (NSUInteger)limit);
    NSMutableArray *items = [NSMutableArray array];
    for (NSUInteger index = start; index < end; index++) {
        NSDictionary *entry = [entries objectAtIndex:index];
        NSString *assetId = [entry objectForKey:@"assetId"];
        NSString *base = [NSString stringWithFormat:@"/api/v1/assets/%@", assetId];
        NSMutableDictionary *item = [NSMutableDictionary dictionaryWithObjectsAndKeys:
            assetId, @"assetId",
            [self ISO8601StringForDate:[entry objectForKey:@"createdAt"]], @"createdAt",
            [base stringByAppendingString:@"/manifest"], @"manifestURL",
            [entry objectForKey:@"hasMotion"], @"hasMotion", nil];
        if ([[entry objectForKey:@"hasThumbnail"] boolValue]) {
            [item setObject:[base stringByAppendingString:@"/thumbnail"] forKey:@"thumbnailURL"];
        }
        NSString *origin = [entry objectForKey:@"origin"];
        if (origin) [item setObject:origin forKey:@"origin"];
        [items addObject:item];
    }
    id nextCursor = end < [entries count] && end > 0
        ? [[entries objectAtIndex:end - 1] objectForKey:@"assetId"] : [NSNull null];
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
    if (!asset) {
        return [self systemPhotoResponseForIdentifier:assetId resource:resource headers:headers];
    }
    if ([resource isEqualToString:@"caption"]) {
        NSError *error = nil;
        NSString *caption = [self.assetStore captionForAsset:asset error:&error];
        if (error) return [self errorResponseWithStatus:500 message:@"Unable to read asset caption."];
        return [self captionResponseWithCaption:caption];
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
    return [self fileResponseForURL:fileURL contentType:contentType supportsRange:supportsRange headers:headers];
}

- (RLVHTTPResponse *)systemPhotoResponseForIdentifier:(NSString *)assetId resource:(NSString *)resource headers:(NSDictionary *)headers
{
    if (![self includesDevicePhotosForHeaders:headers]) return [self errorResponseWithStatus:404 message:@"Asset not found."];
    RLVSystemPhotoResources *resources = [self.systemPhotoSource resourcesForPhotoIdentifier:assetId error:NULL];
    if (!resources) return [self errorResponseWithStatus:404 message:@"Asset not found."];
    if ([resource isEqualToString:@"caption"]) {
        return [self captionResponseWithCaption:nil];
    }
    NSURL *fileURL = nil;
    NSString *contentType = @"application/octet-stream";
    BOOL supportsRange = NO;
    if ([resource isEqualToString:@"manifest"]) {
        fileURL = resources.manifestURL;
        contentType = @"application/json; charset=utf-8";
    } else if ([resource isEqualToString:@"photo"]) {
        fileURL = resources.photoURL;
        contentType = @"image/jpeg";
        supportsRange = YES;
    } else if ([resource isEqualToString:@"thumbnail"]) {
        fileURL = resources.thumbnailURL;
        contentType = @"image/jpeg";
        supportsRange = YES;
    }
    return [self fileResponseForURL:fileURL contentType:contentType supportsRange:supportsRange headers:headers];
}

- (RLVHTTPResponse *)captionResponseWithCaption:(NSString *)caption
{
    RLVHTTPResponse *response = [RLVHTTPResponse JSONResponseWithStatusCode:200
        object:@{@"caption": [caption length] > 0 ? (id)caption : [NSNull null]}];
    response.headers = @{@"Content-Type": @"application/json; charset=utf-8", @"Cache-Control": @"no-store"};
    return response;
}

- (RLVHTTPResponse *)fileResponseForURL:(NSURL *)fileURL
                            contentType:(NSString *)contentType
                          supportsRange:(BOOL)supportsRange
                                headers:(NSDictionary *)headers
{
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
@synthesize challenge = _challenge;
@synthesize challengeExpiration = _challengeExpiration;
@synthesize sessionToken = _sessionToken;
@synthesize sessionExpiration = _sessionExpiration;
@synthesize pairedClientName = _pairedClientName;
@synthesize failedPairingAttempts = _failedPairingAttempts;
@synthesize pairingLockoutUntil = _pairingLockoutUntil;
@synthesize trustedClientStore = _trustedClientStore;
@synthesize systemPhotoSource = _systemPhotoSource;

@end
