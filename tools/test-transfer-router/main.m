#import <CommonCrypto/CommonHMAC.h>
#import <CommonCrypto/CommonDigest.h>
#import <Foundation/Foundation.h>
#import "RLVAssetStore.h"
#import "RLVHTTPResponse.h"
#import "RLVManifest.h"
#import "RLVSystemPhotoSource.h"
#import "RLVTransferRouter.h"

@interface RLVTestTrustedClientStore : NSObject <RLVTrustedClientStoring>
@property (nonatomic, strong) NSMutableDictionary *clients;
@end

@implementation RLVTestTrustedClientStore
- (id)init
{
    self = [super init];
    if (self) _clients = [NSMutableDictionary dictionary];
    return self;
}
- (NSDictionary *)trustedClientForIdentifier:(NSString *)clientId
{
    return [self.clients objectForKey:clientId];
}
- (void)saveTrustedClient:(NSDictionary *)client forIdentifier:(NSString *)clientId
{
    [self.clients setObject:[NSDictionary dictionaryWithDictionary:client] forKey:clientId];
}
- (void)removeTrustedClientForIdentifier:(NSString *)clientId
{
    [self.clients removeObjectForKey:clientId];
}
@end

static void RLVAssert(BOOL condition, NSString *message)
{
    if (!condition) {
        fprintf(stderr, "FAIL %s\n", [message UTF8String]);
        exit(1);
    }
}

static NSDictionary *RLVJSONObject(RLVHTTPResponse *response)
{
    return response.body ? [NSJSONSerialization JSONObjectWithData:response.body options:0 error:NULL] : nil;
}

@interface RLVTestSystemPhotoSource : NSObject <RLVSystemPhotoSource>
@property (nonatomic, copy) NSArray *summaries;
@property (nonatomic, copy) NSDictionary *resourcesByIdentifier;
@end

@implementation RLVTestSystemPhotoSource

- (NSArray *)photoSummariesWithError:(NSError **)error
{
    return self.summaries ?: [NSArray array];
}

- (RLVSystemPhotoResources *)resourcesForPhotoIdentifier:(NSString *)assetId error:(NSError **)error
{
    return [self.resourcesByIdentifier objectForKey:assetId];
}

@end

static void RLVCreateAsset(RLVAssetStore *store, NSString *assetId, NSString *createdAt, NSData *photo)
{
    NSURL *directory = [store.assetsURL URLByAppendingPathComponent:assetId isDirectory:YES];
    [[NSFileManager defaultManager] createDirectoryAtURL:directory withIntermediateDirectories:NO attributes:nil error:NULL];
    [photo writeToURL:[directory URLByAppendingPathComponent:@"photo.jpg"] atomically:YES];
    NSDictionary *manifest = @{
        @"schemaVersion": @1, @"assetId": assetId, @"createdAt": createdAt,
        @"orientation": @1, @"aspectRatio": @"4:3", @"deviceModelIdentifier": @"TestDevice1,1",
        @"photo": @{
            @"width": @2, @"height": @2, @"byteLength": @([photo length]),
            @"sha256": [RLVManifest SHA256ForData:photo]
        }
    };
    NSData *manifestData = [NSJSONSerialization dataWithJSONObject:manifest options:0 error:NULL];
    [manifestData writeToURL:[directory URLByAppendingPathComponent:@"manifest.json"] atomically:YES];
}

static NSData *RLVReconnect(RLVTransferRouter *router, NSString *clientId, NSString *secret)
{
    RLVHTTPResponse *health = [router responseForMethod:@"GET" path:@"/api/v1/health" headers:@{} body:nil];
    NSString *challenge = [RLVJSONObject(health) objectForKey:@"challenge"];
    RLVAssert([challenge length] >= 32, @"health provides fresh challenge");
    NSString *key = [RLVManifest SHA256ForData:[secret dataUsingEncoding:NSUTF8StringEncoding]];
    NSString *message = [NSString stringWithFormat:@"retrolive-session-v1|%@|%@", clientId, challenge];
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CCHmac(kCCHmacAlgSHA256, key.UTF8String, [key length], message.UTF8String, [message length], digest);
    NSMutableString *proof = [NSMutableString string];
    for (NSUInteger i = 0; i < sizeof(digest); i++) [proof appendFormat:@"%02x", digest[i]];
    return [NSJSONSerialization dataWithJSONObject:@{@"clientId":clientId, @"challenge":challenge, @"proof":proof}
        options:0 error:NULL];
}

static NSData *RLVPairingBody(NSString *code, NSString *clientName, NSString *clientId, BOOL rememberDevice)
{
    NSMutableDictionary *body = [NSMutableDictionary dictionaryWithObjectsAndKeys:
        code, @"pairingCode", clientName, @"clientName", nil];
    if (clientId) [body setObject:clientId forKey:@"clientId"];
    if (rememberDevice) [body setObject:[NSNumber numberWithBool:YES] forKey:@"rememberDevice"];
    return [NSJSONSerialization dataWithJSONObject:body options:0 error:NULL];
}

int main(void)
{
    @autoreleasepool {
        NSString *basePath = [NSTemporaryDirectory() stringByAppendingPathComponent:[[NSUUID UUID] UUIDString]];
        NSURL *documentsURL = [NSURL fileURLWithPath:basePath isDirectory:YES];
        RLVAssetStore *store = [[RLVAssetStore alloc] initWithDocumentsURL:documentsURL];
        NSString *newerId = @"AAAAAAAA-AAAA-4AAA-8AAA-AAAAAAAAAAAA";
        NSString *olderId = @"BBBBBBBB-BBBB-4BBB-8BBB-BBBBBBBBBBBB";
        NSData *photo = [@"0123456789" dataUsingEncoding:NSUTF8StringEncoding];
        RLVCreateAsset(store, olderId, @"2026-08-08T10:00:00.000Z", photo);
        RLVCreateAsset(store, newerId, @"2026-08-08T11:00:00.000Z", photo);

        NSDictionary *capabilities = [NSDictionary dictionaryWithObjectsAndKeys:
            [NSNumber numberWithBool:YES], @"rangeDownload", [NSNumber numberWithBool:NO], @"batchExport",
            [NSNumber numberWithBool:NO], @"delete", nil];
        NSDictionary *device = [NSDictionary dictionaryWithObjectsAndKeys:
            [NSNumber numberWithInteger:1], @"protocolVersion",
            @"CCCCCCCC-CCCC-4CCC-8CCC-CCCCCCCCCCCC", @"deviceId", @"Test Camera", @"deviceName",
            @"TestDevice1,1", @"modelIdentifier", @"6.1.6", @"systemVersion", @"1.0", @"appVersion",
            capabilities, @"capabilities", nil];
        RLVTransferRouter *router = [[RLVTransferRouter alloc] initWithAssetStore:store deviceInfo:device pairingCode:@"123456"];

        RLVHTTPResponse *response = [router responseForMethod:@"GET" path:@"/api/v1/health" headers:[NSDictionary dictionary] body:nil];
        RLVAssert(response.statusCode == 200 && [[[RLVJSONObject(response) objectForKey:@"status"] description] isEqualToString:@"ok"], @"health");
        response = [router responseForMethod:@"GET" path:@"/api/v1/device" headers:[NSDictionary dictionary] body:nil];
        RLVAssert(response.statusCode == 401, @"authorization required");

        NSData *badPairing = RLVPairingBody(@"000000", @"Importer", nil, NO);
        response = [router responseForMethod:@"POST" path:@"/api/v1/session" headers:[NSDictionary dictionary] body:badPairing];
        RLVAssert(response.statusCode == 401, @"bad pairing rejected");
        NSData *pairing = RLVPairingBody(@"123456", @"Importer", nil, NO);
        response = [router responseForMethod:@"POST" path:@"/api/v1/session" headers:[NSDictionary dictionary] body:pairing];
        NSString *token = [RLVJSONObject(response) objectForKey:@"token"];
        RLVAssert(response.statusCode == 200 && [token length] >= 32 &&
            [router.pairedClientName isEqualToString:@"Importer"], @"pairing token and client identity");
        NSDictionary *headers = [NSDictionary dictionaryWithObject:[@"Bearer " stringByAppendingString:token] forKey:@"authorization"];

        response = [router responseForMethod:@"GET" path:@"/api/v1/device" headers:headers body:nil];
        RLVAssert(response.statusCode == 200 && [[RLVJSONObject(response) objectForKey:@"assetCount"] integerValue] == 2 &&
            [[[RLVJSONObject(response) objectForKey:@"capabilities"] objectForKey:@"devicePhotoLibrary"] boolValue] == NO,
            @"device info");
        response = [router responseForMethod:@"GET" path:@"/api/v1/assets?limit=1" headers:headers body:nil];
        NSDictionary *page = RLVJSONObject(response);
        NSArray *items = [page objectForKey:@"items"];
        RLVAssert(response.statusCode == 200 && [items count] == 1 &&
            [[[[items objectAtIndex:0] objectForKey:@"assetId"] description] isEqualToString:newerId] &&
            [[items objectAtIndex:0] objectForKey:@"thumbnailURL"] == nil &&
            [[page objectForKey:@"nextCursor"] isEqualToString:newerId], @"first asset page");

        NSString *secondPage = [NSString stringWithFormat:@"/api/v1/assets?limit=1&cursor=%@", newerId];
        response = [router responseForMethod:@"GET" path:secondPage headers:headers body:nil];
        page = RLVJSONObject(response);
        RLVAssert([[[[[page objectForKey:@"items"] objectAtIndex:0] objectForKey:@"assetId"] description] isEqualToString:olderId] &&
            [page objectForKey:@"nextCursor"] == [NSNull null], @"cursor pagination");

        NSString *base = [NSString stringWithFormat:@"/api/v1/assets/%@", newerId];
        NSString *captionPath = [base stringByAppendingString:@"/caption"];
        response = [router responseForMethod:@"GET" path:captionPath headers:@{} body:nil];
        RLVAssert(response.statusCode == 401, @"caption requires authorization");
        response = [router responseForMethod:@"GET" path:captionPath headers:headers body:nil];
        RLVAssert(response.statusCode == 200 && RLVJSONObject(response)[@"caption"] == [NSNull null], @"missing caption");
        RLVAsset *captionedAsset = [store loadAssetWithIdentifier:newerId error:NULL];
        NSString *caption = @"照片说明 • Caption";
        RLVAssert([store setCaption:caption forAsset:captionedAsset error:NULL], @"save caption");
        response = [router responseForMethod:@"GET" path:captionPath headers:headers body:nil];
        RLVAssert(response.statusCode == 200 && [RLVJSONObject(response)[@"caption"] isEqualToString:caption] &&
            [response.headers[@"Cache-Control"] isEqualToString:@"no-store"], @"read current caption");
        RLVAssert([store setCaption:@"" forAsset:captionedAsset error:NULL], @"clear caption");
        response = [router responseForMethod:@"GET" path:captionPath headers:headers body:nil];
        RLVAssert(response.statusCode == 200 && RLVJSONObject(response)[@"caption"] == [NSNull null], @"cleared caption");
        response = [router responseForMethod:@"GET" path:[base stringByAppendingString:@"/manifest"] headers:headers body:nil];
        RLVAssert(response.statusCode == 200 && response.fileLength > 0, @"manifest download");
        response = [router responseForMethod:@"GET" path:[base stringByAppendingString:@"/photo"] headers:headers body:nil];
        RLVAssert(response.statusCode == 200 && response.fileOffset == 0 && response.fileLength == 10, @"complete photo");
        NSMutableDictionary *rangeHeaders = [NSMutableDictionary dictionaryWithDictionary:headers];
        [rangeHeaders setObject:@"bytes=2-5" forKey:@"range"];
        response = [router responseForMethod:@"GET" path:[base stringByAppendingString:@"/photo"] headers:rangeHeaders body:nil];
        RLVAssert(response.statusCode == 206 && response.fileOffset == 2 && response.fileLength == 4, @"bounded byte range");
        [rangeHeaders setObject:@"bytes=-3" forKey:@"range"];
        response = [router responseForMethod:@"GET" path:[base stringByAppendingString:@"/photo"] headers:rangeHeaders body:nil];
        RLVAssert(response.statusCode == 206 && response.fileOffset == 7 && response.fileLength == 3, @"suffix range");
        response = [router responseForMethod:@"GET" path:[base stringByAppendingString:@"/thumbnail"] headers:headers body:nil];
        RLVAssert(response.statusCode == 404, @"missing optional thumbnail");
        [rangeHeaders setObject:@"bytes=99-" forKey:@"range"];
        response = [router responseForMethod:@"GET" path:[base stringByAppendingString:@"/photo"] headers:rangeHeaders body:nil];
        RLVAssert(response.statusCode == 416, @"unsatisfiable range");
        response = [router responseForMethod:@"GET" path:[base stringByAppendingString:@"/motion"] headers:headers body:nil];
        RLVAssert(response.statusCode == 404, @"missing optional motion");
        response = [router responseForMethod:@"GET" path:@"/api/v1/assets/not-a-uuid/photo" headers:headers body:nil];
        RLVAssert(response.statusCode == 404, @"malformed asset id");
        response = [router responseForMethod:@"GET" path:@"/api/v1/assets?limit=1garbage" headers:headers body:nil];
        RLVAssert(response.statusCode == 400, @"malformed pagination limit");
        [rangeHeaders setObject:@"bytes=184467440737095516160-" forKey:@"range"];
        response = [router responseForMethod:@"GET" path:[base stringByAppendingString:@"/photo"] headers:rangeHeaders body:nil];
        RLVAssert(response.statusCode == 416, @"overflowing range rejected");

        RLVTestTrustedClientStore *trustedStore = [[RLVTestTrustedClientStore alloc] init];
        RLVTransferRouter *rememberRouter = [[RLVTransferRouter alloc] initWithAssetStore:store
            deviceInfo:device pairingCode:@"654321" trustedClientStore:trustedStore];
        NSString *clientId = @"11111111-2222-4333-8444-555555555555";
        NSData *rememberPairing = RLVPairingBody(@"654321", @"Importer", clientId, YES);
        response = [rememberRouter responseForMethod:@"POST" path:@"/api/v1/session" headers:@{} body:rememberPairing];
        NSDictionary *rememberBody = RLVJSONObject(response);
        NSString *deviceToken = [rememberBody objectForKey:@"deviceToken"];
        RLVAssert(response.statusCode == 200 && [deviceToken length] >= 32 &&
            [[rememberBody objectForKey:@"clientId"] isEqualToString:clientId], @"remembered pairing issues device token");
        RLVAssert([trustedStore.clients objectForKey:clientId] != nil &&
            ![[trustedStore.clients objectForKey:clientId] objectForKey:@"deviceToken"], @"device token stored hashed only");

        NSData *rememberedSession = RLVReconnect(rememberRouter, clientId, deviceToken);
        response = [rememberRouter responseForMethod:@"POST" path:@"/api/v1/session" headers:@{} body:rememberedSession];
        NSString *rememberedToken = [RLVJSONObject(response) objectForKey:@"token"];
        RLVAssert(response.statusCode == 200 && [rememberedToken length] >= 32 &&
            [rememberRouter.pairedClientName isEqualToString:@"Importer"], @"remembered session without pairing code");
        NSDictionary *rememberedHeaders = [NSDictionary dictionaryWithObject:[@"Bearer " stringByAppendingString:rememberedToken] forKey:@"authorization"];
        response = [rememberRouter responseForMethod:@"GET" path:@"/api/v1/device" headers:rememberedHeaders body:nil];
        RLVAssert(response.statusCode == 200, @"remembered session authorizes device info");

        response = [rememberRouter responseForMethod:@"POST" path:@"/api/v1/session" headers:@{} body:rememberedSession];
        RLVAssert(response.statusCode == 409, @"replaying a consumed challenge is rejected");
        RLVTransferRouter *restartedRouter = [[RLVTransferRouter alloc] initWithAssetStore:store
            deviceInfo:device pairingCode:@"999999" trustedClientStore:trustedStore];
        rememberedSession = RLVReconnect(restartedRouter, clientId, deviceToken);
        response = [restartedRouter responseForMethod:@"POST" path:@"/api/v1/session" headers:@{} body:rememberedSession];
        NSString *restartedToken = [RLVJSONObject(response) objectForKey:@"token"];
        RLVAssert(response.statusCode == 200 && [restartedToken length] >= 32 &&
            ![restartedToken isEqualToString:rememberedToken], @"remembered session survives sharing restart");
        response = [restartedRouter responseForMethod:@"GET" path:@"/api/v1/device" headers:rememberedHeaders body:nil];
        RLVAssert(response.statusCode == 401, @"restart replaces temporary session token");

        NSData *wrongToken = RLVReconnect(restartedRouter, clientId, @"invalid");
        response = [restartedRouter responseForMethod:@"POST" path:@"/api/v1/session" headers:@{} body:wrongToken];
        RLVAssert(response.statusCode == 401, @"wrong device token rejected");
        NSData *unknownClient = RLVReconnect(restartedRouter, @"AAAAAAAA-2222-4333-8444-555555555555", deviceToken);
        response = [restartedRouter responseForMethod:@"POST" path:@"/api/v1/session" headers:@{} body:unknownClient];
        RLVAssert(response.statusCode == 401, @"unknown client rejected");
        NSDictionary *emptyBody = [NSDictionary dictionary];
        response = [restartedRouter responseForMethod:@"POST" path:@"/api/v1/session" headers:@{} body:
            [NSJSONSerialization dataWithJSONObject:emptyBody options:0 error:NULL]];
        RLVAssert(response.statusCode == 401, @"missing session credentials rejected");

        NSData *rotatedPairing = RLVPairingBody(@"999999", @"Importer", clientId, YES);
        response = [restartedRouter responseForMethod:@"POST" path:@"/api/v1/session" headers:@{} body:rotatedPairing];
        NSString *rotatedToken = [RLVJSONObject(response) objectForKey:@"deviceToken"];
        RLVAssert(response.statusCode == 200 && [rotatedToken length] >= 32 &&
            ![rotatedToken isEqualToString:deviceToken], @"pairing again rotates device token");
        rememberedSession = RLVReconnect(restartedRouter, clientId, deviceToken);
        response = [restartedRouter responseForMethod:@"POST" path:@"/api/v1/session" headers:@{} body:rememberedSession];
        RLVAssert(response.statusCode == 401, @"rotated device token replaces the previous one");
        NSData *rotatedSession = RLVReconnect(restartedRouter, clientId, rotatedToken);
        response = [restartedRouter responseForMethod:@"POST" path:@"/api/v1/session" headers:@{} body:rotatedSession];
        RLVAssert(response.statusCode == 200, @"rotated device token accepted");

        NSData *rememberWithoutClientId = RLVPairingBody(@"999999", @"Importer", nil, YES);
        response = [restartedRouter responseForMethod:@"POST" path:@"/api/v1/session" headers:@{} body:rememberWithoutClientId];
        RLVAssert(response.statusCode == 200 && !RLVJSONObject(response)[@"deviceToken"],
            @"legacy rememberDevice without clientId receives a temporary session");

        NSData *transientPairing = RLVPairingBody(@"999999", @"Transient", clientId, NO);
        response = [restartedRouter responseForMethod:@"POST" path:@"/api/v1/session" headers:@{} body:transientPairing];
        RLVAssert(response.statusCode == 200 && RLVJSONObject(response)[@"deviceToken"] == nil,
            @"pairing without rememberDevice issues no device token");
        RLVAssert([trustedStore.clients objectForKey:clientId] == nil,
            @"pairing without rememberDevice revokes the remembered credential");
        rotatedSession = RLVReconnect(restartedRouter, clientId, rotatedToken);
        response = [restartedRouter responseForMethod:@"POST" path:@"/api/v1/session" headers:@{} body:rotatedSession];
        RLVAssert(response.statusCode == 401, @"revoked device token no longer works");

        NSString *libraryId = @"DDDDDDDD-DDDD-4DDD-8DDD-DDDDDDDDDDDD";
        NSString *libraryPhoto = @"device-library-photo-bytes";
        NSString *libraryThumbnail = @"thumb";
        NSURL *libraryDirectory = [documentsURL URLByAppendingPathComponent:@"SystemPhotoFixture" isDirectory:YES];
        [[NSFileManager defaultManager] createDirectoryAtURL:libraryDirectory withIntermediateDirectories:NO attributes:nil error:NULL];
        NSURL *libraryManifestURL = [libraryDirectory URLByAppendingPathComponent:@"manifest.json"];
        NSURL *libraryPhotoURL = [libraryDirectory URLByAppendingPathComponent:@"photo.jpg"];
        NSURL *libraryThumbnailURL = [libraryDirectory URLByAppendingPathComponent:@"thumbnail.jpg"];
        NSDictionary *libraryManifest = @{
            @"schemaVersion": @1, @"assetId": libraryId, @"createdAt": @"2026-08-09T12:00:00.000Z",
            @"orientation": @1, @"aspectRatio": @"original", @"deviceModelIdentifier": @"TestDevice1,1",
            @"photo": @{@"width": @2, @"height": @2, @"byteLength": @([libraryPhoto dataUsingEncoding:NSUTF8StringEncoding].length),
                @"sha256": [RLVManifest SHA256ForData:[libraryPhoto dataUsingEncoding:NSUTF8StringEncoding]]}
        };
        [[NSJSONSerialization dataWithJSONObject:libraryManifest options:0 error:NULL] writeToURL:libraryManifestURL atomically:YES];
        [[libraryPhoto dataUsingEncoding:NSUTF8StringEncoding] writeToURL:libraryPhotoURL atomically:YES];
        [[libraryThumbnail dataUsingEncoding:NSUTF8StringEncoding] writeToURL:libraryThumbnailURL atomically:YES];

        RLVTestSystemPhotoSource *source = [[RLVTestSystemPhotoSource alloc] init];
        source.summaries = [NSArray arrayWithObjects:
            [[RLVSystemPhotoSummary alloc] initWithAssetId:libraryId
                createdAt:[NSDate dateWithTimeIntervalSince1970:1786276800.0]],
            [[RLVSystemPhotoSummary alloc] initWithAssetId:newerId createdAt:[NSDate date]],
            [[RLVSystemPhotoSummary alloc] initWithAssetId:@"not-a-uuid" createdAt:[NSDate date]],
            nil];
        source.resourcesByIdentifier = [NSDictionary dictionaryWithObject:
            [[RLVSystemPhotoResources alloc] initWithManifestURL:libraryManifestURL photoURL:libraryPhotoURL thumbnailURL:libraryThumbnailURL]
            forKey:libraryId];

        RLVTransferRouter *libraryRouter = [[RLVTransferRouter alloc] initWithAssetStore:store deviceInfo:device
            pairingCode:@"123456" systemPhotoSource:source];
        token = [RLVJSONObject([libraryRouter responseForMethod:@"POST" path:@"/api/v1/session" headers:[NSDictionary dictionary] body:pairing]) objectForKey:@"token"];
        RLVAssert([token length] >= 32, @"library router pairing");
        NSDictionary *legacyHeaders = @{@"authorization": [@"Bearer " stringByAppendingString:token]};
        response = [libraryRouter responseForMethod:@"GET" path:@"/api/v1/device" headers:legacyHeaders body:nil];
        RLVAssert([RLVJSONObject(response)[@"assetCount"] integerValue] == 2 &&
            ![RLVJSONObject(response)[@"capabilities"][@"devicePhotoLibrary"] boolValue], @"legacy count excludes library");
        response = [libraryRouter responseForMethod:@"GET" path:@"/api/v1/assets" headers:legacyHeaders body:nil];
        RLVAssert([RLVJSONObject(response)[@"items"] count] == 2, @"legacy list excludes library");
        for (NSString *resource in @[@"manifest", @"photo", @"thumbnail", @"caption", @"motion"]) {
            NSString *path = [NSString stringWithFormat:@"/api/v1/assets/%@/%@", libraryId, resource];
            response = [libraryRouter responseForMethod:@"GET" path:path headers:legacyHeaders body:nil];
            RLVAssert(response.statusCode == 404, @"legacy requests cannot address library resources");
        }
        NSMutableDictionary *libraryHeaders = [legacyHeaders mutableCopy];
        [libraryHeaders setObject:@"unsupported" forKey:@"x-retrolive-device-photos"];
        response = [libraryRouter responseForMethod:@"GET" path:@"/api/v1/assets" headers:libraryHeaders body:nil];
        RLVAssert([RLVJSONObject(response)[@"items"] count] == 2, @"unknown framing is not an opt-in");
        [libraryHeaders setObject:@"original" forKey:@"x-retrolive-device-photos"];
        response = [libraryRouter responseForMethod:@"GET" path:@"/api/v1/assets"
            headers:@{@"x-retrolive-device-photos": @"original"} body:nil];
        RLVAssert(response.statusCode == 401, @"framing support does not authorize the request");

        response = [libraryRouter responseForMethod:@"GET" path:@"/api/v1/device" headers:libraryHeaders body:nil];
        RLVAssert([[[RLVJSONObject(response) objectForKey:@"capabilities"] objectForKey:@"devicePhotoLibrary"] boolValue] == YES &&
            [[RLVJSONObject(response) objectForKey:@"assetCount"] integerValue] == 3, @"merged device info");

        response = [libraryRouter responseForMethod:@"GET" path:@"/api/v1/assets?limit=1" headers:libraryHeaders body:nil];
        page = RLVJSONObject(response);
        items = [page objectForKey:@"items"];
        RLVAssert([items count] == 1 && [[items[0] objectForKey:@"assetId"] isEqualToString:newerId] &&
            [items[0] objectForKey:@"origin"] == nil && [[page objectForKey:@"nextCursor"] isEqualToString:newerId], @"merged first page");
        response = [libraryRouter responseForMethod:@"GET" path:[NSString stringWithFormat:@"/api/v1/assets?limit=1&cursor=%@", newerId] headers:libraryHeaders body:nil];
        page = RLVJSONObject(response);
        items = [page objectForKey:@"items"];
        RLVAssert([items count] == 1 && [items[0][@"assetId"] isEqualToString:olderId] &&
            [[page objectForKey:@"nextCursor"] isEqualToString:olderId], @"merged second page");
        response = [libraryRouter responseForMethod:@"GET" path:[NSString stringWithFormat:@"/api/v1/assets?limit=1&cursor=%@", olderId] headers:libraryHeaders body:nil];
        page = RLVJSONObject(response);
        items = [page objectForKey:@"items"];
        RLVAssert([items count] == 1 && [items[0][@"assetId"] isEqualToString:libraryId] &&
            [items[0][@"origin"] isEqualToString:@"deviceLibrary"] &&
            [[items[0] objectForKey:@"hasMotion"] boolValue] == NO &&
            [items[0][@"thumbnailURL"] isEqualToString:[NSString stringWithFormat:@"/api/v1/assets/%@/thumbnail", libraryId]] &&
            [page objectForKey:@"nextCursor"] == [NSNull null], @"device library appended after committed assets");

        NSString *libraryBase = [NSString stringWithFormat:@"/api/v1/assets/%@", libraryId];
        response = [libraryRouter responseForMethod:@"GET" path:[libraryBase stringByAppendingString:@"/manifest"] headers:libraryHeaders body:nil];
        RLVAssert(response.statusCode == 200 && response.fileLength == [[NSData dataWithContentsOfURL:libraryManifestURL] length] &&
            [response.headers[@"Content-Type"] hasPrefix:@"application/json"], @"system photo manifest");
        response = [libraryRouter responseForMethod:@"GET" path:[libraryBase stringByAppendingString:@"/photo"] headers:libraryHeaders body:nil];
        RLVAssert(response.statusCode == 200 && response.fileOffset == 0 && response.fileLength == [libraryPhoto length] &&
            [response.headers[@"Content-Type"] isEqualToString:@"image/jpeg"], @"system photo bytes");
        NSMutableDictionary *libraryRangeHeaders = [NSMutableDictionary dictionaryWithDictionary:libraryHeaders];
        [libraryRangeHeaders setObject:@"bytes=3-7" forKey:@"range"];
        response = [libraryRouter responseForMethod:@"GET" path:[libraryBase stringByAppendingString:@"/photo"] headers:libraryRangeHeaders body:nil];
        RLVAssert(response.statusCode == 206 && response.fileOffset == 3 && response.fileLength == 5, @"system photo range");
        response = [libraryRouter responseForMethod:@"GET" path:[libraryBase stringByAppendingString:@"/thumbnail"] headers:libraryHeaders body:nil];
        RLVAssert(response.statusCode == 200 && response.fileLength == [libraryThumbnail length], @"system photo thumbnail");
        response = [libraryRouter responseForMethod:@"GET" path:[libraryBase stringByAppendingString:@"/caption"] headers:libraryHeaders body:nil];
        RLVAssert(response.statusCode == 200 && RLVJSONObject(response)[@"caption"] == [NSNull null], @"system photo caption null");
        response = [libraryRouter responseForMethod:@"GET" path:[libraryBase stringByAppendingString:@"/motion"] headers:libraryHeaders body:nil];
        RLVAssert(response.statusCode == 404, @"system photo has no motion");
        response = [libraryRouter responseForMethod:@"GET" path:[libraryBase stringByAppendingString:@"/bogus"] headers:libraryHeaders body:nil];
        RLVAssert(response.statusCode == 404, @"unknown system photo resource");
        response = [libraryRouter responseForMethod:@"GET" path:@"/api/v1/assets/EEEEEEEE-EEEE-4EEE-8EEE-EEEEEEEEEEEE/photo" headers:libraryHeaders body:nil];
        RLVAssert(response.statusCode == 404, @"unknown system photo identifier");

        RLVTransferRouter *limitedRouter = [[RLVTransferRouter alloc] initWithAssetStore:store deviceInfo:device pairingCode:@"123456"];
        for (NSUInteger attempt = 0; attempt < 5; attempt++) {
            [limitedRouter responseForMethod:@"POST" path:@"/api/v1/session" headers:[NSDictionary dictionary] body:badPairing];
        }
        response = [limitedRouter responseForMethod:@"POST" path:@"/api/v1/session" headers:[NSDictionary dictionary] body:pairing];
        RLVAssert(response.statusCode == 429, @"pairing attempt lockout");

        [[NSFileManager defaultManager] removeItemAtURL:documentsURL error:NULL];
        printf("PASS transfer router: pairing, lockout, auth, pagination, optional resources, ranges, device library source, errors\n");
    }
    return 0;
}
