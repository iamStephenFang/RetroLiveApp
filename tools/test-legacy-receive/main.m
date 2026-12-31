#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ImageIO/ImageIO.h>
#import "RLVAssetStore.h"
#import "RLVManifest.h"
#import "RLVTransferClient.h"

#include <arpa/inet.h>
#include <errno.h>
#include <netinet/in.h>
#include <pthread.h>
#include <signal.h>
#include <string.h>
#include <sys/select.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <unistd.h>

static void RLVAssert(BOOL condition, NSString *message)
{
    if (!condition) {
        fprintf(stderr, "FAIL %s\n", [message UTF8String]);
        exit(1);
    }
}

static NSData *RLVJSONData(id object)
{
    return [NSJSONSerialization dataWithJSONObject:object options:0 error:NULL];
}

static NSData *RLVTestJPEG(NSUInteger width, NSUInteger height, CGFloat red, CGFloat green, CGFloat blue)
{
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(NULL, width, height, 8, 0, space,
        (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    if (!context) return nil;
    CGContextSetRGBFillColor(context, red, green, blue, 1.0);
    CGContextFillRect(context, CGRectMake(0, 0, width, height));
    CGImageRef image = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    if (!image) return nil;
    NSMutableData *data = [NSMutableData data];
    CGImageDestinationRef destination = CGImageDestinationCreateWithData(
        (__bridge CFMutableDataRef)data, CFSTR("public.jpeg"), 1, NULL);
    if (!destination) {
        CGImageRelease(image);
        return nil;
    }
    CGImageDestinationAddImage(destination, image, NULL);
    BOOL finalized = CGImageDestinationFinalize(destination);
    CFRelease(destination);
    CGImageRelease(image);
    return finalized ? [NSData dataWithData:data] : nil;
}

#pragma mark - Test HTTP server

static volatile int gServerRunning = 0;
static volatile int gServerPort = 0;
static volatile int gExpireToken = 0;
static volatile int gForceLockout = 0;
static volatile int gCorruptPhoto = 0;
static volatile int gSawRangeRequest = 0;
static volatile int gAssetListRequests = 0;
static NSString *gToken = @"0123456789abcdef0123456789abcdef";
static NSString *gLastClientName = nil;
static NSNumber *gLastRememberDevice = nil;
static NSArray *gFixtures = nil;
static int gListenFD = -1;

static NSDictionary *RLVFixtureForAssetId(NSString *assetId)
{
    for (NSDictionary *fixture in gFixtures) {
        if ([[fixture objectForKey:@"assetId"] isEqualToString:assetId]) return fixture;
    }
    return nil;
}

static BOOL RLVSocketSendAll(int fd, const void *bytes, size_t length)
{
    const uint8_t *cursor = (const uint8_t *)bytes;
    size_t remaining = length;
    while (remaining > 0) {
        ssize_t sent = send(fd, cursor, remaining, 0);
        if (sent > 0) {
            cursor += sent;
            remaining -= (size_t)sent;
            continue;
        }
        if (sent < 0 && errno == EINTR) continue;
        return NO;
    }
    return YES;
}

static void RLVSendResponse(int fd, NSInteger status, NSString *reason, NSDictionary *headers, NSData *body)
{
    NSMutableDictionary *allHeaders = headers ? [headers mutableCopy] : [NSMutableDictionary dictionary];
    if (body) [allHeaders setObject:[NSString stringWithFormat:@"%lu", (unsigned long)[body length]]
                             forKey:@"Content-Length"];
    NSMutableString *head = [NSMutableString stringWithFormat:@"HTTP/1.1 %ld %@\r\nConnection: close\r\n",
        (long)status, reason];
    for (NSString *key in allHeaders) {
        [head appendFormat:@"%@: %@\r\n", key, [allHeaders objectForKey:key]];
    }
    [head appendString:@"\r\n"];
    NSData *headData = [head dataUsingEncoding:NSUTF8StringEncoding];
    RLVSocketSendAll(fd, [headData bytes], [headData length]);
    if ([body length] > 0) RLVSocketSendAll(fd, [body bytes], [body length]);
}

static void RLVSendJSON(int fd, NSInteger status, NSString *reason, id object)
{
    NSData *body = object ? RLVJSONData(object) : [NSData data];
    NSDictionary *headers = @{@"Content-Type": @"application/json; charset=utf-8"};
    RLVSendResponse(fd, status, reason, headers, body);
}

static BOOL RLVParseRangeStart(NSString *value, unsigned long long *startOut)
{
    if (![value hasPrefix:@"bytes="] || ![value hasSuffix:@"-"]) return NO;
    NSString *number = [value substringWithRange:NSMakeRange(6, [value length] - 7)];
    if ([number length] == 0) return NO;
    NSScanner *scanner = [NSScanner scannerWithString:number];
    [scanner setCharactersToBeSkipped:nil];
    unsigned long long start = 0;
    if (![scanner scanUnsignedLongLong:&start] || ![scanner isAtEnd]) return NO;
    *startOut = start;
    return YES;
}

static void RLVServeFile(int fd, NSData *fileData, NSString *contentType, NSString *rangeHeader, BOOL corrupt)
{
    NSData *body = fileData;
    NSInteger status = 200;
    NSString *reason = @"OK";
    NSMutableDictionary *headers = [NSMutableDictionary dictionaryWithObjectsAndKeys:
        contentType, @"Content-Type", @"bytes", @"Accept-Ranges", nil];
    unsigned long long start = 0;
    if (rangeHeader && RLVParseRangeStart(rangeHeader, &start)) {
        gSawRangeRequest++;
        if (start >= [fileData length]) {
            RLVSendResponse(fd, 416, @"Range Not Satisfiable",
                @{@"Content-Type": @"application/json; charset=utf-8",
                  @"Content-Range": [NSString stringWithFormat:@"bytes */%lu", (unsigned long)[fileData length]]},
                RLVJSONData(@{@"error": @"range"}));
            return;
        }
        body = [fileData subdataWithRange:NSMakeRange((NSUInteger)start,
            [fileData length] - (NSUInteger)start)];
        status = 206;
        reason = @"Partial Content";
        [headers setObject:[NSString stringWithFormat:@"bytes %llu-%lu/%lu", start,
            (unsigned long)([fileData length] - 1), (unsigned long)[fileData length]]
                    forKey:@"Content-Range"];
    } else if (corrupt && [fileData length] > 0) {
        NSMutableData *damaged = [fileData mutableCopy];
        uint8_t *bytes = (uint8_t *)[damaged mutableBytes];
        bytes[[damaged length] - 1] ^= 0x01;
        body = damaged;
    }
    RLVSendResponse(fd, status, reason, headers, body);
}

static BOOL RLVRequestAuthorized(NSDictionary *headers)
{
    if (gExpireToken) return NO;
    NSString *authorization = [headers objectForKey:@"authorization"];
    return [authorization isEqualToString:[@"Bearer " stringByAppendingString:gToken]];
}

static NSString *RLVQueryValue(NSString *query, NSString *name)
{
    for (NSString *pair in [query componentsSeparatedByString:@"&"]) {
        NSRange equals = [pair rangeOfString:@"="];
        if (equals.location == NSNotFound) continue;
        if ([[pair substringToIndex:equals.location] isEqualToString:name]) {
            return [pair substringFromIndex:equals.location + 1];
        }
    }
    return nil;
}

static void RLVHandleRequest(int fd, NSString *method, NSString *path, NSDictionary *headers, NSData *body)
{
    NSArray *pathParts = [path componentsSeparatedByString:@"?"];
    NSString *route = [pathParts objectAtIndex:0];
    NSString *query = [pathParts count] > 1 ? [pathParts objectAtIndex:1] : @"";
    if ([method isEqualToString:@"GET"] && [route isEqualToString:@"/api/v1/health"]) {
        RLVSendJSON(fd, 200, @"OK", @{@"status": @"ok"});
        return;
    }
    if ([method isEqualToString:@"POST"] && [route isEqualToString:@"/api/v1/session"]) {
        if (gForceLockout) {
            RLVSendJSON(fd, 429, @"Too Many Requests", @{@"error": @"locked out"});
            return;
        }
        id json = body ? [NSJSONSerialization JSONObjectWithData:body options:0 error:NULL] : nil;
        NSString *code = [json isKindOfClass:[NSDictionary class]] ? [json objectForKey:@"pairingCode"] : nil;
        NSString *name = [json isKindOfClass:[NSDictionary class]] ? [json objectForKey:@"clientName"] : nil;
        if (![json isKindOfClass:[NSDictionary class]] || ![code isKindOfClass:[NSString class]] ||
            ![code isEqualToString:@"123456"] || ![name isKindOfClass:[NSString class]] ||
            [name length] == 0 || [name length] > 100) {
            RLVSendJSON(fd, 401, @"Unauthorized", @{@"error": @"pairing rejected"});
            return;
        }
        gLastClientName = [name copy];
        gLastRememberDevice = [json objectForKey:@"rememberDevice"];
        RLVSendJSON(fd, 200, @"OK", @{@"token": gToken, @"expiresInSeconds": @900});
        return;
    }
    if (!RLVRequestAuthorized(headers)) {
        RLVSendJSON(fd, 401, @"Unauthorized", @{@"error": @"unauthorized"});
        return;
    }
    if ([method isEqualToString:@"GET"] && [route isEqualToString:@"/api/v1/device"]) {
        RLVSendJSON(fd, 200, @"OK", @{
            @"protocolVersion": @1,
            @"deviceId": @"AAAAAAAA-BBBB-4CCC-8DDD-EEEEEEEEEEEE",
            @"deviceName": @"Sender iPhone",
            @"modelIdentifier": @"iPhone4,1",
            @"systemVersion": @"6.1.3",
            @"appVersion": @"1.0",
            @"assetCount": @([gFixtures count]),
            @"capabilities": @{@"rangeDownload": @YES, @"batchExport": @NO, @"delete": @NO}
        });
        return;
    }
    if ([method isEqualToString:@"GET"] && [route isEqualToString:@"/api/v1/assets"]) {
        gAssetListRequests++;
        NSString *cursor = RLVQueryValue(query, @"cursor");
        NSUInteger index = 0;
        if (cursor) {
            index = NSNotFound;
            for (NSUInteger i = 0; i < [gFixtures count]; i++) {
                if ([[[gFixtures objectAtIndex:i] objectForKey:@"assetId"] isEqualToString:cursor]) {
                    index = i + 1;
                    break;
                }
            }
            if (index == NSNotFound || index >= [gFixtures count]) {
                RLVSendJSON(fd, 400, @"Bad Request", @{@"error": @"bad cursor"});
                return;
            }
        }
        NSDictionary *fixture = [gFixtures objectAtIndex:index];
        NSString *assetId = [fixture objectForKey:@"assetId"];
        NSString *base = [NSString stringWithFormat:@"/api/v1/assets/%@", assetId];
        NSMutableDictionary *item = [NSMutableDictionary dictionaryWithObjectsAndKeys:
            assetId, @"assetId", [fixture objectForKey:@"createdAt"], @"createdAt",
            [base stringByAppendingString:@"/manifest"], @"manifestURL",
            [NSNumber numberWithBool:([fixture objectForKey:@"motion"] != nil)], @"hasMotion", nil];
        if ([fixture objectForKey:@"thumbnail"]) {
            [item setObject:[base stringByAppendingString:@"/thumbnail"] forKey:@"thumbnailURL"];
        }
        id nextCursor = index + 1 < [gFixtures count] ? assetId : [NSNull null];
        RLVSendJSON(fd, 200, @"OK", @{@"items": @[item], @"nextCursor": nextCursor});
        return;
    }
    NSArray *segments = [route componentsSeparatedByString:@"/"];
    if ([method isEqualToString:@"GET"] && [segments count] == 6 &&
        [[segments objectAtIndex:0] length] == 0 && [[segments objectAtIndex:1] isEqualToString:@"api"] &&
        [[segments objectAtIndex:2] isEqualToString:@"v1"] && [[segments objectAtIndex:3] isEqualToString:@"assets"]) {
        NSString *assetId = [segments objectAtIndex:4];
        NSString *resource = [segments objectAtIndex:5];
        NSDictionary *fixture = RLVFixtureForAssetId(assetId);
        if (!fixture) {
            RLVSendJSON(fd, 404, @"Not Found", @{@"error": @"asset not found"});
            return;
        }
        if ([resource isEqualToString:@"manifest"]) {
            RLVServeFile(fd, [fixture objectForKey:@"manifest"], @"application/json; charset=utf-8", nil, NO);
            return;
        }
        NSString *key = nil;
        if ([resource isEqualToString:@"photo"]) key = @"photo";
        else if ([resource isEqualToString:@"motion"]) key = @"motion";
        else if ([resource isEqualToString:@"thumbnail"]) key = @"thumbnail";
        NSData *file = key ? [fixture objectForKey:key] : nil;
        if (!file) {
            RLVSendJSON(fd, 404, @"Not Found", @{@"error": @"resource not found"});
            return;
        }
        BOOL corrupt = gCorruptPhoto && [key isEqualToString:@"photo"];
        NSString *rangeHeader = [headers objectForKey:@"range"];
        RLVServeFile(fd, file, @"application/octet-stream", rangeHeader, corrupt);
        return;
    }
    RLVSendJSON(fd, 404, @"Not Found", @{@"error": @"route not found"});
}

static void RLVHandleConnection(int fd)
{
    NSMutableData *buffer = [NSMutableData data];
    NSData *separator = [@"\r\n\r\n" dataUsingEncoding:NSUTF8StringEncoding];
    NSRange range = NSMakeRange(NSNotFound, 0);
    struct timeval timeout = { 5, 0 };
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout));
    while (range.location == NSNotFound) {
        uint8_t chunk[2048];
        ssize_t received = recv(fd, chunk, sizeof(chunk), 0);
        if (received > 0) {
            [buffer appendBytes:chunk length:(NSUInteger)received];
            range = [buffer rangeOfData:separator options:0 range:NSMakeRange(0, [buffer length])];
            continue;
        }
        if (received < 0 && errno == EINTR) continue;
        return;
    }
    NSData *headData = [buffer subdataWithRange:NSMakeRange(0, range.location)];
    NSString *head = [[NSString alloc] initWithData:headData encoding:NSISOLatin1StringEncoding];
    NSArray *lines = [head componentsSeparatedByString:@"\r\n"];
    NSArray *requestLine = [lines count] ? [[lines objectAtIndex:0] componentsSeparatedByString:@" "] : nil;
    if ([requestLine count] < 2) return;
    NSString *method = [requestLine objectAtIndex:0];
    NSString *path = [requestLine objectAtIndex:1];
    NSMutableDictionary *headers = [NSMutableDictionary dictionary];
    for (NSUInteger i = 1; i < [lines count]; i++) {
        NSString *line = [lines objectAtIndex:i];
        NSRange colon = [line rangeOfString:@":"];
        if (colon.location == NSNotFound) continue;
        NSString *key = [[[line substringToIndex:colon.location]
            stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] lowercaseString];
        NSString *value = [[line substringFromIndex:colon.location + 1]
            stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if ([key length] && value) [headers setObject:value forKey:key];
    }
    NSUInteger bodyStart = range.location + range.length;
    NSMutableData *requestBody = [NSMutableData dataWithData:
        [buffer subdataWithRange:NSMakeRange(bodyStart, [buffer length] - bodyStart)]];
    long long contentLength = [[headers objectForKey:@"content-length"] longLongValue];
    while ((long long)[requestBody length] < contentLength) {
        uint8_t chunk[2048];
        ssize_t received = recv(fd, chunk, sizeof(chunk), 0);
        if (received > 0) {
            [requestBody appendBytes:chunk length:(NSUInteger)received];
            continue;
        }
        if (received < 0 && errno == EINTR) continue;
        break;
    }
    RLVHandleRequest(fd, method, path, headers, [requestBody length] ? requestBody : [NSData data]);
}

static void *RLVServerLoop(void *argument)
{
    (void)argument;
    while (gServerRunning) {
        @autoreleasepool {
            fd_set readSet;
            FD_ZERO(&readSet);
            FD_SET(gListenFD, &readSet);
            struct timeval timeout = { 0, 100000 };
            int ready = select(gListenFD + 1, &readSet, NULL, NULL, &timeout);
            if (ready <= 0) continue;
            int clientFD = accept(gListenFD, NULL, NULL);
            if (clientFD < 0) continue;
            RLVHandleConnection(clientFD);
            close(clientFD);
        }
    }
    return NULL;
}

static BOOL RLVStartTestServer(void)
{
    signal(SIGPIPE, SIG_IGN);
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) return NO;
    int reuse = 1;
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, sizeof(reuse));
    struct sockaddr_in address;
    memset(&address, 0, sizeof(address));
    address.sin_family = AF_INET;
    address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    address.sin_port = 0;
    if (bind(fd, (struct sockaddr *)&address, sizeof(address)) != 0) {
        close(fd);
        return NO;
    }
    socklen_t length = sizeof(address);
    if (getsockname(fd, (struct sockaddr *)&address, &length) != 0 || listen(fd, 16) != 0) {
        close(fd);
        return NO;
    }
    gListenFD = fd;
    gServerPort = ntohs(address.sin_port);
    gServerRunning = 1;
    pthread_t thread;
    if (pthread_create(&thread, NULL, RLVServerLoop, NULL) != 0) {
        gServerRunning = 0;
        close(fd);
        return NO;
    }
    pthread_detach(thread);
    return YES;
}

static void RLVStopTestServer(void)
{
    gServerRunning = 0;
    if (gListenFD >= 0) {
        shutdown(gListenFD, SHUT_RDWR);
        close(gListenFD);
        gListenFD = -1;
    }
}

#pragma mark - Fixtures and async helpers

static NSDictionary *RLVCreateFixture(NSString *assetId, NSString *createdAt, NSData *photo,
    NSData *motion, NSData *thumbnail)
{
    NSMutableDictionary *manifest = [NSMutableDictionary dictionaryWithObjectsAndKeys:
        @1, @"schemaVersion", assetId, @"assetId", createdAt, @"createdAt", @1, @"orientation",
        @"4:3", @"aspectRatio", @"TestSender1,1", @"deviceModelIdentifier", nil];
    [manifest setObject:@{@"width": @16, @"height": @16, @"byteLength": @([photo length]),
        @"sha256": [RLVManifest SHA256ForData:photo]} forKey:@"photo"];
    if (motion) {
        [manifest setObject:@{@"width": @320, @"height": @240, @"durationSeconds": @2.5,
            @"stillImageTimeSeconds": @1.0, @"byteLength": @([motion length]),
            @"sha256": [RLVManifest SHA256ForData:motion]} forKey:@"motion"];
    }
    if (thumbnail) {
        [manifest setObject:@{@"byteLength": @([thumbnail length]),
            @"sha256": [RLVManifest SHA256ForData:thumbnail]} forKey:@"thumbnail"];
    }
    NSData *manifestData = RLVJSONData(manifest);
    NSMutableDictionary *fixture = [NSMutableDictionary dictionaryWithObjectsAndKeys:
        assetId, @"assetId", createdAt, @"createdAt", manifestData, @"manifest", photo, @"photo", nil];
    if (motion) [fixture setObject:motion forKey:@"motion"];
    if (thumbnail) [fixture setObject:thumbnail forKey:@"thumbnail"];
    return fixture;
}

static BOOL RLVRunUntil(BOOL (^condition)(void))
{
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:10.0];
    while (!condition() && [deadline timeIntervalSinceNow] > 0) {
        [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode
            beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    }
    return condition();
}

static void RLVDownloadAsset(RLVTransferClient *client, NSString *assetId, NSURL *directoryURL,
    NSString **errorDomainOut, NSInteger *errorCodeOut, NSData **manifestOut, double *progressOut)
{
    __block BOOL done = NO;
    __block NSError *resultError = nil;
    __block NSData *resultManifest = nil;
    __block double lastProgress = 0.0;
    [client downloadAssetWithAssetId:assetId toDirectoryURL:directoryURL
        progress:^(double progress) {
            lastProgress = progress;
        } completion:^(NSData *manifestData, NSError *error) {
            resultError = error;
            resultManifest = manifestData;
            done = YES;
        }];
    RLVAssert(RLVRunUntil(^BOOL { return done; }), @"timeout downloading asset");
    if (errorDomainOut) *errorDomainOut = resultError ? resultError.domain : nil;
    if (errorCodeOut) *errorCodeOut = resultError ? resultError.code : 0;
    if (manifestOut) *manifestOut = resultManifest;
    if (progressOut) *progressOut = lastProgress;
}

int main(void)
{
    @autoreleasepool {
        NSString *assetA = @"11111111-1111-4111-8111-111111111111";
        NSString *assetB = @"22222222-2222-4222-8222-222222222222";
        NSString *assetC = @"33333333-3333-4333-8333-333333333333";
        NSData *photoA = RLVTestJPEG(16, 16, 0.8, 0.2, 0.2);
        NSData *photoB = RLVTestJPEG(16, 16, 0.2, 0.8, 0.2);
        NSData *photoC = RLVTestJPEG(16, 16, 0.2, 0.2, 0.8);
        NSData *thumbnailB = RLVTestJPEG(8, 8, 0.9, 0.8, 0.2);
        NSMutableData *motionB = [NSMutableData dataWithLength:150000];
        uint8_t *motionBytes = (uint8_t *)[motionB mutableBytes];
        for (NSUInteger index = 0; index < [motionB length]; index++) motionBytes[index] = (uint8_t)(index % 251);
        RLVAssert(photoA && photoB && photoC && thumbnailB, @"generate JPEG fixtures");
        NSDictionary *fixtureA = RLVCreateFixture(assetA, @"2026-08-08T12:00:00.000Z", photoA, nil, nil);
        NSDictionary *fixtureB = RLVCreateFixture(assetB, @"2026-08-08T11:00:00.000Z", photoB, motionB, thumbnailB);
        NSDictionary *fixtureC = RLVCreateFixture(assetC, @"2026-08-08T10:00:00.000Z", photoC, nil, nil);
        gFixtures = @[fixtureA, fixtureB, fixtureC];
        RLVAssert(RLVStartTestServer(), @"start local server");

        NSString *basePath = [NSTemporaryDirectory() stringByAppendingPathComponent:[[NSUUID UUID] UUIDString]];
        NSURL *baseURL = [NSURL fileURLWithPath:basePath isDirectory:YES];
        NSURL *receiverDocumentsURL = [baseURL URLByAppendingPathComponent:@"Receiver" isDirectory:YES];
        [[NSFileManager defaultManager] createDirectoryAtURL:receiverDocumentsURL
            withIntermediateDirectories:YES attributes:nil error:NULL];
        RLVAssetStore *store = [[RLVAssetStore alloc] initWithDocumentsURL:receiverDocumentsURL];
        RLVTransferClient *client = [[RLVTransferClient alloc] initWithHost:@"127.0.0.1"
            port:(NSUInteger)gServerPort];
        RLVAssert(![client hasValidSession], @"client starts without session");

        __block NSError *pairError = nil;
        __block BOOL pairDone = NO;
        [client pairWithCode:@"12345" clientName:@"Old iPhone 5c" completion:^(NSError *error) {
            pairError = error;
            pairDone = YES;
        }];
        RLVAssert(RLVRunUntil(^BOOL { return pairDone; }), @"timeout invalid code");
        RLVAssert([pairError.domain isEqualToString:RLVTransferClientErrorDomain] &&
            pairError.code == RLVTransferClientErrorInvalidRequest, @"five digit code rejected locally");

        pairError = nil; pairDone = NO;
        [client pairWithCode:@"000000" clientName:@"Old iPhone 5c" completion:^(NSError *error) {
            pairError = error;
            pairDone = YES;
        }];
        RLVAssert(RLVRunUntil(^BOOL { return pairDone; }), @"timeout wrong code");
        RLVAssert(pairError.code == RLVTransferClientErrorUnauthorized, @"wrong pairing code mapped to unauthorized");
        RLVAssert(![client hasValidSession], @"failed pairing retains no session");

        gForceLockout = 1;
        pairError = nil; pairDone = NO;
        [client pairWithCode:@"123456" clientName:@"Old iPhone 5c" completion:^(NSError *error) {
            pairError = error;
            pairDone = YES;
        }];
        RLVAssert(RLVRunUntil(^BOOL { return pairDone; }), @"timeout lockout");
        RLVAssert(pairError.code == RLVTransferClientErrorLockedOut, @"429 mapped to locked out");
        gForceLockout = 0;

        pairError = nil; pairDone = NO;
        [client pairWithCode:@"123456" clientName:@"Old iPhone 5c" completion:^(NSError *error) {
            pairError = error;
            pairDone = YES;
        }];
        RLVAssert(RLVRunUntil(^BOOL { return pairDone; }), @"timeout pairing");
        RLVAssert(pairError == nil && [client hasValidSession], @"pairing creates session");
        RLVAssert([gLastClientName isEqualToString:@"Old iPhone 5c"] &&
            [gLastRememberDevice boolValue] == NO, @"pairing request metadata");

        __block RLVRemoteDeviceInfo *deviceInfo = nil;
        __block BOOL infoDone = NO;
        [client fetchDeviceInfoWithCompletion:^(RLVRemoteDeviceInfo *info, NSError *error) {
            RLVAssert(error == nil, @"device info error");
            deviceInfo = info;
            infoDone = YES;
        }];
        RLVAssert(RLVRunUntil(^BOOL { return infoDone; }), @"timeout device info");
        RLVAssert([deviceInfo.deviceName isEqualToString:@"Sender iPhone"] &&
            [deviceInfo.modelIdentifier isEqualToString:@"iPhone4,1"] &&
            [deviceInfo.systemVersion isEqualToString:@"6.1.3"] && deviceInfo.assetCount == 3 &&
            [deviceInfo.deviceId isEqualToString:@"AAAAAAAA-BBBB-4CCC-8DDD-EEEEEEEEEEEE"], @"device info fields");

        __block NSArray *summaries = nil;
        __block BOOL listDone = NO;
        gAssetListRequests = 0;
        [client fetchAssetSummariesWithCompletion:^(NSArray *items, NSError *error) {
            RLVAssert(error == nil, @"asset list error");
            summaries = items;
            listDone = YES;
        }];
        RLVAssert(RLVRunUntil(^BOOL { return listDone; }), @"timeout asset list");
        RLVAssert([summaries count] == 3 && gAssetListRequests == 3, @"cursor pagination across three pages");
        RLVRemoteAssetSummary *summaryA = [summaries objectAtIndex:0];
        RLVRemoteAssetSummary *summaryB = [summaries objectAtIndex:1];
        RLVRemoteAssetSummary *summaryC = [summaries objectAtIndex:2];
        RLVAssert([summaryA.assetId isEqualToString:assetA] && !summaryA.hasMotion &&
            [summaryB.assetId isEqualToString:assetB] && summaryB.hasMotion &&
            [summaryC.assetId isEqualToString:assetC] && !summaryC.hasMotion, @"summary order and media flags");
        RLVAssert(!summaryA.hasThumbnail && summaryB.hasThumbnail && !summaryC.hasThumbnail,
            @"summary thumbnail availability");
        RLVAssert([summaryA.createdAt isEqualToDate:[RLVManifest dateFromISO8601String:@"2026-08-08T12:00:00.000Z"]],
            @"summary creation date");

        __block NSData *fetchedThumbnail = nil;
        __block NSError *thumbnailError = nil;
        __block BOOL thumbnailDone = NO;
        [client fetchThumbnailWithAssetId:assetB completion:^(NSData *data, NSError *error) {
            fetchedThumbnail = data;
            thumbnailError = error;
            thumbnailDone = YES;
        }];
        RLVAssert(RLVRunUntil(^BOOL { return thumbnailDone; }), @"timeout thumbnail fetch");
        RLVAssert(thumbnailError == nil && [fetchedThumbnail isEqualToData:thumbnailB],
            @"thumbnail bytes fetched");
        thumbnailDone = NO; fetchedThumbnail = nil; thumbnailError = nil;
        [client fetchThumbnailWithAssetId:assetA completion:^(NSData *data, NSError *error) {
            fetchedThumbnail = data;
            thumbnailError = error;
            thumbnailDone = YES;
        }];
        RLVAssert(RLVRunUntil(^BOOL { return thumbnailDone; }), @"timeout missing thumbnail");
        RLVAssert(fetchedThumbnail == nil &&
            [thumbnailError.domain isEqualToString:RLVTransferClientErrorDomain] &&
            thumbnailError.code == RLVTransferClientErrorNotFound &&
            [client hasValidSession], @"missing thumbnail mapped to not found without clearing session");
        thumbnailDone = NO; thumbnailError = nil;
        [client fetchThumbnailWithAssetId:@"not-a-uuid" completion:^(NSData *data, NSError *error) {
            (void)data;
            thumbnailError = error;
            thumbnailDone = YES;
        }];
        RLVAssert(RLVRunUntil(^BOOL { return thumbnailDone; }), @"timeout invalid thumbnail request");
        RLVAssert(thumbnailError.code == RLVTransferClientErrorInvalidRequest,
            @"invalid thumbnail asset identifier rejected locally");

        NSURL *downloadsURL = [baseURL URLByAppendingPathComponent:@"Downloads" isDirectory:YES];
        NSString *downloadErrorDomain = nil;
        NSInteger downloadErrorCode = 0;
        NSData *downloadedManifest = nil;
        double progress = 0.0;
        RLVDownloadAsset(client, assetB, downloadsURL, &downloadErrorDomain, &downloadErrorCode,
            &downloadedManifest, &progress);
        RLVAssert(downloadedManifest != nil && downloadErrorDomain == nil, @"download live asset");
        RLVAssert(progress > 0.99, @"download reaches full progress");
        NSURL *downloadedBDir = [downloadsURL URLByAppendingPathComponent:assetB isDirectory:YES];
        NSFileManager *manager = [NSFileManager defaultManager];
        RLVAssert([[manager contentsOfDirectoryAtPath:[downloadedBDir path] error:NULL]
            containsObject:@"photo.jpg"] &&
            [[manager contentsOfDirectoryAtPath:[downloadedBDir path] error:NULL]
            containsObject:@"motion.mov"] &&
            [[manager contentsOfDirectoryAtPath:[downloadedBDir path] error:NULL]
            containsObject:@"thumbnail.jpg"] &&
            [[manager contentsOfDirectoryAtPath:[downloadedBDir path] error:NULL]
            containsObject:@"manifest.json"], @"downloaded resource files");
        RLVAssert([[NSData dataWithContentsOfURL:[downloadedBDir URLByAppendingPathComponent:@"photo.jpg"]]
            isEqualToData:photoB], @"downloaded photo bytes");
        RLVAssert([[NSData dataWithContentsOfURL:[downloadedBDir URLByAppendingPathComponent:@"motion.mov"]]
            isEqualToData:motionB], @"downloaded motion bytes");
        RLVAssert([[NSData dataWithContentsOfURL:[downloadedBDir URLByAppendingPathComponent:@"thumbnail.jpg"]]
            isEqualToData:thumbnailB], @"downloaded thumbnail bytes");
        RLVAssert([[NSData dataWithContentsOfURL:[downloadedBDir URLByAppendingPathComponent:@"manifest.json"]]
            isEqualToData:[fixtureB objectForKey:@"manifest"]], @"downloaded manifest preserved");

        __block RLVAsset *importedB = nil;
        __block NSError *importError = nil;
        __block BOOL importDone = NO;
        __block NSInteger storeNotifications = 0;
        id notificationObserver = [[NSNotificationCenter defaultCenter]
            addObserverForName:RLVAssetStoreDidChangeNotification object:store queue:nil
            usingBlock:^(NSNotification *notification) {
                (void)notification;
                storeNotifications++;
            }];
        [store importAssetFromDirectoryURL:downloadedBDir completion:^(RLVAsset *asset, NSError *error) {
            importedB = asset;
            importError = error;
            importDone = YES;
        }];
        RLVAssert(RLVRunUntil(^BOOL { return importDone; }), @"timeout importing live asset");
        [[NSNotificationCenter defaultCenter] removeObserver:notificationObserver];
        RLVAssert(importedB && importError == nil && importedB.hasMotion && storeNotifications == 1,
            @"live asset import commits and notifies");
        NSURL *storedBDir = [store.assetsURL URLByAppendingPathComponent:assetB isDirectory:YES];
        RLVAssert([[NSData dataWithContentsOfURL:[storedBDir URLByAppendingPathComponent:@"manifest.json"]]
            isEqualToData:[fixtureB objectForKey:@"manifest"]], @"committed manifest stays byte-identical");
        RLVAssert([[NSData dataWithContentsOfURL:importedB.motionURL] isEqualToData:motionB] &&
            [[NSData dataWithContentsOfURL:importedB.photoURL] isEqualToData:photoB] &&
            [[NSData dataWithContentsOfURL:importedB.thumbnailURL] isEqualToData:thumbnailB],
            @"committed resource bytes");
        RLVAssert(![manager fileExistsAtPath:[downloadedBDir path]], @"import consumes source directory");

        RLVDownloadAsset(client, assetB, downloadsURL, &downloadErrorDomain, &downloadErrorCode,
            &downloadedManifest, &progress);
        RLVAssert(downloadedManifest != nil, @"duplicate download succeeds");
        importDone = NO; importedB = nil; importError = nil;
        NSURL *duplicateBDir = [downloadsURL URLByAppendingPathComponent:assetB isDirectory:YES];
        [store importAssetFromDirectoryURL:duplicateBDir completion:^(RLVAsset *asset, NSError *error) {
            importedB = asset;
            importError = error;
            importDone = YES;
        }];
        RLVAssert(RLVRunUntil(^BOOL { return importDone; }), @"timeout duplicate import");
        RLVAssert(importedB == nil && importError.code == 2, @"duplicate import rejected with already exists");
        RLVAssert([manager fileExistsAtPath:[duplicateBDir path]], @"duplicate source left untouched");
        [manager removeItemAtURL:duplicateBDir error:NULL];

        RLVDownloadAsset(client, assetA, downloadsURL, &downloadErrorDomain, &downloadErrorCode,
            &downloadedManifest, &progress);
        RLVAssert(downloadedManifest != nil, @"download photo asset");
        NSURL *downloadedADir = [downloadsURL URLByAppendingPathComponent:assetA isDirectory:YES];
        RLVAssert(![manager fileExistsAtPath:[downloadedADir URLByAppendingPathComponent:@"motion.mov"].path] &&
            ![manager fileExistsAtPath:[downloadedADir URLByAppendingPathComponent:@"thumbnail.jpg"].path],
            @"photo-only download has no optional resources");
        [@"unexpected" writeToURL:[downloadedADir URLByAppendingPathComponent:@"extra.txt"]
            atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        importDone = NO; importedB = nil; importError = nil;
        [store importAssetFromDirectoryURL:downloadedADir completion:^(RLVAsset *asset, NSError *error) {
            importedB = asset;
            importError = error;
            importDone = YES;
        }];
        RLVAssert(RLVRunUntil(^BOOL { return importDone; }), @"timeout extra file import");
        RLVAssert(importedB == nil && importError.code == 3, @"extra directory entries rejected");
        RLVAssert([manager fileExistsAtPath:[downloadedADir path]], @"invalid extra file directory retained");
        [manager removeItemAtURL:[downloadedADir URLByAppendingPathComponent:@"extra.txt"] error:NULL];
        importDone = NO; importedB = nil; importError = nil;
        [store importAssetFromDirectoryURL:downloadedADir completion:^(RLVAsset *asset, NSError *error) {
            importedB = asset;
            importError = error;
            importDone = YES;
        }];
        RLVAssert(RLVRunUntil(^BOOL { return importDone; }), @"timeout photo import");
        RLVAssert(importedB && importError == nil && [importedB.assetId isEqualToString:assetA] && !importedB.hasMotion,
            @"photo asset import");

        NSURL *badDownloadURL = [baseURL URLByAppendingPathComponent:@"DownloadsBad" isDirectory:YES];
        gCorruptPhoto = 1; gSawRangeRequest = 0;
        RLVDownloadAsset(client, assetC, badDownloadURL, &downloadErrorDomain, &downloadErrorCode,
            &downloadedManifest, &progress);
        gCorruptPhoto = 0;
        RLVAssert(downloadedManifest == nil && [downloadErrorDomain isEqualToString:RLVTransferClientErrorDomain] &&
            downloadErrorCode == RLVTransferClientErrorVerificationFailed, @"corrupt photo fails verification");
        RLVAssert(![manager fileExistsAtPath:[[badDownloadURL URLByAppendingPathComponent:assetC isDirectory:YES]
            URLByAppendingPathComponent:@"photo.jpg"].path], @"corrupt photo removed");

        NSURL *resumeURL = [baseURL URLByAppendingPathComponent:@"DownloadsResume" isDirectory:YES];
        NSURL *resumeAssetDir = [resumeURL URLByAppendingPathComponent:assetC isDirectory:YES];
        [manager createDirectoryAtURL:resumeAssetDir withIntermediateDirectories:YES attributes:nil error:NULL];
        NSUInteger resumeOffset = MAX((NSUInteger)1, [photoC length] / 2);
        NSData *prefixData = [photoC subdataWithRange:NSMakeRange(0, resumeOffset)];
        [prefixData writeToURL:[resumeAssetDir URLByAppendingPathComponent:@"photo.jpg"] atomically:YES];
        gSawRangeRequest = 0;
        RLVDownloadAsset(client, assetC, resumeURL, &downloadErrorDomain, &downloadErrorCode,
            &downloadedManifest, &progress);
        RLVAssert(downloadedManifest != nil && downloadErrorDomain == nil && gSawRangeRequest == 1,
            @"partial photo resumed with range request");
        RLVAssert([[NSData dataWithContentsOfURL:[resumeAssetDir URLByAppendingPathComponent:@"photo.jpg"]]
            isEqualToData:photoC], @"resumed photo bytes complete");
        importDone = NO; importError = nil; importedB = nil;
        [store importAssetFromDirectoryURL:resumeAssetDir completion:^(RLVAsset *asset, NSError *error) {
            importedB = asset;
            importError = error;
            importDone = YES;
        }];
        RLVAssert(RLVRunUntil(^BOOL { return importDone; }), @"timeout resumed asset import");
        RLVAssert(importedB && importError == nil && [importedB.assetId isEqualToString:assetC],
            @"resumed asset import commits");
        NSArray *storedAssets = [store loadAssets:NULL];
        RLVAssert([storedAssets count] == 3 &&
            [[[storedAssets objectAtIndex:0] assetId] isEqualToString:assetA] &&
            [[[storedAssets objectAtIndex:1] assetId] isEqualToString:assetB] &&
            [[[storedAssets objectAtIndex:2] assetId] isEqualToString:assetC],
            @"store ordering newest first");

        NSString *missingAsset = @"44444444-4444-4444-8444-444444444444";
        NSURL *missingDownloadURL = [baseURL URLByAppendingPathComponent:@"DownloadsMissing" isDirectory:YES];
        RLVDownloadAsset(client, missingAsset, missingDownloadURL, &downloadErrorDomain, &downloadErrorCode,
            &downloadedManifest, &progress);
        RLVAssert(downloadedManifest == nil && downloadErrorCode == RLVTransferClientErrorNotFound,
            @"missing remote asset mapped to not found");

        gExpireToken = 1;
        infoDone = NO; deviceInfo = nil;
        __block NSError *expiredError = nil;
        [client fetchDeviceInfoWithCompletion:^(RLVRemoteDeviceInfo *info, NSError *error) {
            (void)info;
            expiredError = error;
            infoDone = YES;
        }];
        RLVAssert(RLVRunUntil(^BOOL { return infoDone; }), @"timeout expired session");
        RLVAssert(expiredError.code == RLVTransferClientErrorUnauthorized && ![client hasValidSession],
            @"server 401 mapped to unauthorized and clears session");
        infoDone = NO; expiredError = nil;
        [client fetchDeviceInfoWithCompletion:^(RLVRemoteDeviceInfo *info, NSError *error) {
            (void)info;
            expiredError = error;
            infoDone = YES;
        }];
        RLVAssert(RLVRunUntil(^BOOL { return infoDone; }), @"timeout unpaired request");
        RLVAssert(expiredError.code == RLVTransferClientErrorNotPaired, @"request without session reports not paired");
        gExpireToken = 0;

        [manager removeItemAtURL:baseURL error:NULL];
        RLVStopTestServer();
        printf("PASS legacy receive: pairing, device, pagination, download, resume, verification, import, auth\n");
    }
    return 0;
}