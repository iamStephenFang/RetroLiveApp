#import "RLVTransferClient.h"
#import "RLVManifest.h"

#include <arpa/inet.h>
#include <CommonCrypto/CommonDigest.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <math.h>
#include <netinet/in.h>
#include <sys/select.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <unistd.h>

NSString * const RLVTransferClientErrorDomain = @"com.retrolive.transfer-client";

static const NSTimeInterval RLVTransferClientConnectTimeout = 8.0;
static const NSTimeInterval RLVTransferClientIOTimeout = 30.0;
static const NSUInteger RLVTransferClientMaxResponseBytes = 2 * 1024 * 1024;
static const NSUInteger RLVTransferClientBufferSize = 64 * 1024;

static NSError *RLVTransferClientError(RLVTransferClientErrorCode code, NSString *descriptionKey)
{
    return [NSError errorWithDomain:RLVTransferClientErrorDomain code:code
        userInfo:[NSDictionary dictionaryWithObject:NSLocalizedString(descriptionKey, nil)
                                              forKey:NSLocalizedDescriptionKey]];
}

static NSError *RLVTransferClientInvalidResponseError(void)
{
    return RLVTransferClientError(RLVTransferClientErrorInvalidResponse,
        @"transfer.client.error.invalid_response");
}

static NSError *RLVTransferClientErrorForHTTPStatus(NSInteger status)
{
    if (status == 401) {
        return RLVTransferClientError(RLVTransferClientErrorUnauthorized, @"transfer.client.error.unauthorized");
    }
    if (status == 404) {
        return RLVTransferClientError(RLVTransferClientErrorNotFound, @"transfer.client.error.not_found");
    }
    if (status == 429) {
        return RLVTransferClientError(RLVTransferClientErrorLockedOut, @"transfer.client.error.locked_out");
    }
    return RLVTransferClientInvalidResponseError();
}

static BOOL RLVTransferIsUUIDString(id value)
{
    if (![value isKindOfClass:[NSString class]]) return NO;
    NSUUID *uuid = [[NSUUID alloc] initWithUUIDString:value];
    return uuid != nil && [[uuid UUIDString] isEqualToString:value];
}

static BOOL RLVTransferIsSixDigitCode(id value)
{
    if (![value isKindOfClass:[NSString class]] || [(NSString *)value length] != 6) return NO;
    for (NSUInteger index = 0; index < 6; index++) {
        unichar character = [(NSString *)value characterAtIndex:index];
        if (character < '0' || character > '9') return NO;
    }
    return YES;
}

static BOOL RLVTransferIsNonEmptyString(id value)
{
    return [value isKindOfClass:[NSString class]] && [(NSString *)value length] > 0;
}

static BOOL RLVTransferIsIntegerNumber(id value, long long minimum)
{
    if (![value isKindOfClass:[NSNumber class]] ||
        CFGetTypeID((__bridge CFTypeRef)value) == CFBooleanGetTypeID()) return NO;
    double number = [value doubleValue];
    if (!isfinite(number) || floor(number) != number) return NO;
    return [value longLongValue] >= minimum;
}

static BOOL RLVTransferParseUnsignedLongLong(NSString *value, unsigned long long *result)
{
    if (![value isKindOfClass:[NSString class]] || [value length] == 0) return NO;
    unsigned long long parsed = 0;
    for (NSUInteger index = 0; index < [value length]; index++) {
        unichar character = [value characterAtIndex:index];
        if (character < '0' || character > '9') return NO;
        unsigned int digit = character - '0';
        if (parsed > (ULLONG_MAX - digit) / 10) return NO;
        parsed = parsed * 10 + digit;
    }
    if (result) *result = parsed;
    return YES;
}

static BOOL RLVTransferParseContentRange(NSString *value, unsigned long long *start,
    unsigned long long *end, unsigned long long *total)
{
    if (![value hasPrefix:@"bytes "]) return NO;
    NSArray *parts = [[value substringFromIndex:6] componentsSeparatedByString:@"/"];
    if ([parts count] != 2) return NO;
    NSArray *bounds = [[parts objectAtIndex:0] componentsSeparatedByString:@"-"];
    if ([bounds count] != 2) return NO;
    unsigned long long rangeStart = 0, rangeEnd = 0, rangeTotal = 0;
    if (!RLVTransferParseUnsignedLongLong([bounds objectAtIndex:0], &rangeStart) ||
        !RLVTransferParseUnsignedLongLong([bounds objectAtIndex:1], &rangeEnd) ||
        !RLVTransferParseUnsignedLongLong([parts objectAtIndex:1], &rangeTotal) ||
        rangeStart > rangeEnd || rangeEnd >= rangeTotal) return NO;
    if (start) *start = rangeStart;
    if (end) *end = rangeEnd;
    if (total) *total = rangeTotal;
    return YES;
}

static NSString *RLVTransferHexString(const unsigned char *digest)
{
    NSMutableString *value = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
    for (NSUInteger index = 0; index < CC_SHA256_DIGEST_LENGTH; index++) {
        [value appendFormat:@"%02x", digest[index]];
    }
    return value;
}

static BOOL RLVTransferSendAll(int fd, const void *bytes, size_t length)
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

static BOOL RLVTransferWriteAll(int fd, const void *bytes, size_t length)
{
    const uint8_t *cursor = (const uint8_t *)bytes;
    size_t remaining = length;
    while (remaining > 0) {
        ssize_t written = write(fd, cursor, remaining);
        if (written > 0) {
            cursor += written;
            remaining -= (size_t)written;
            continue;
        }
        if (written < 0 && errno == EINTR) continue;
        return NO;
    }
    return YES;
}

static BOOL RLVTransferUpdateSHA256WithFile(NSString *path, CC_SHA256_CTX *context,
    unsigned long long *lengthOut)
{
    int fd = open([path fileSystemRepresentation], O_RDONLY);
    if (fd < 0) return NO;
    uint8_t *buffer = (uint8_t *)malloc(RLVTransferClientBufferSize);
    if (!buffer) {
        close(fd);
        return NO;
    }
    unsigned long long total = 0;
    BOOL success = YES;
    while (YES) {
        ssize_t received = read(fd, buffer, RLVTransferClientBufferSize);
        if (received > 0) {
            CC_SHA256_Update(context, buffer, (CC_LONG)received);
            total += (unsigned long long)received;
            continue;
        }
        if (received == 0) break;
        if (errno == EINTR) continue;
        success = NO;
        break;
    }
    free(buffer);
    close(fd);
    if (lengthOut) *lengthOut = total;
    return success;
}

static BOOL RLVTransferVerifyFile(NSString *path, unsigned long long expectedLength, NSString *expectedHash)
{
    struct stat info;
    if (stat([path fileSystemRepresentation], &info) != 0 || !S_ISREG(info.st_mode) ||
        (unsigned long long)info.st_size != expectedLength) return NO;
    CC_SHA256_CTX context;
    CC_SHA256_Init(&context);
    unsigned long long length = 0;
    if (!RLVTransferUpdateSHA256WithFile(path, &context, &length) || length != expectedLength) return NO;
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(digest, &context);
    return [expectedHash isEqualToString:RLVTransferHexString(digest)];
}

static int RLVTransferConnectToHost(NSString *host, NSUInteger port, NSError **error)
{
    struct sockaddr_in address;
    memset(&address, 0, sizeof(address));
    address.sin_family = AF_INET;
    address.sin_port = htons((uint16_t)port);
    if (port == 0 || port > 65535 || ![host isKindOfClass:[NSString class]] ||
        inet_pton(AF_INET, [host UTF8String], &address.sin_addr) != 1) {
        if (error) *error = RLVTransferClientError(RLVTransferClientErrorConnection,
            @"transfer.client.error.connection");
        return -1;
    }
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) {
        if (error) *error = RLVTransferClientError(RLVTransferClientErrorConnection,
            @"transfer.client.error.connection");
        return -1;
    }
    int enabled = 1;
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &enabled, sizeof(enabled));
    int flags = fcntl(fd, F_GETFL, 0);
    if (flags < 0 || fcntl(fd, F_SETFL, flags | O_NONBLOCK) != 0) {
        close(fd);
        if (error) *error = RLVTransferClientError(RLVTransferClientErrorConnection,
            @"transfer.client.error.connection");
        return -1;
    }
    int connected = connect(fd, (const struct sockaddr *)&address, sizeof(address));
    if (connected != 0 && errno != EINPROGRESS) {
        close(fd);
        if (error) *error = RLVTransferClientError(RLVTransferClientErrorConnection,
            @"transfer.client.error.connection");
        return -1;
    }
    if (connected != 0) {
        fd_set writeSet, errorSet;
        FD_ZERO(&writeSet);
        FD_ZERO(&errorSet);
        FD_SET(fd, &writeSet);
        FD_SET(fd, &errorSet);
        struct timeval timeout;
        timeout.tv_sec = (time_t)RLVTransferClientConnectTimeout;
        timeout.tv_usec = 0;
        int ready = select(fd + 1, NULL, &writeSet, &errorSet, &timeout);
        int socketError = 0;
        socklen_t socketErrorLength = sizeof(socketError);
        if (ready <= 0 || getsockopt(fd, SOL_SOCKET, SO_ERROR, &socketError, &socketErrorLength) != 0 ||
            socketError != 0) {
            close(fd);
            if (error) *error = RLVTransferClientError(RLVTransferClientErrorConnection,
                @"transfer.client.error.connection");
            return -1;
        }
    }
    fcntl(fd, F_SETFL, flags);
    struct timeval ioTimeout;
    ioTimeout.tv_sec = (time_t)RLVTransferClientIOTimeout;
    ioTimeout.tv_usec = 0;
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &ioTimeout, sizeof(ioTimeout));
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &ioTimeout, sizeof(ioTimeout));
    return fd;
}

static BOOL RLVTransferSendRequest(int fd, NSString *host, NSUInteger port, NSString *method,
    NSString *path, NSDictionary *headers, NSData *body, NSError **error)
{
    NSMutableString *head = [NSMutableString stringWithFormat:
        @"%@ %@ HTTP/1.1\r\nHost: %@:%lu\r\nConnection: close\r\n",
        method, path, host, (unsigned long)port];
    for (NSString *key in headers) {
        [head appendFormat:@"%@: %@\r\n", key, [headers objectForKey:key]];
    }
    if (body) [head appendFormat:@"Content-Length: %lu\r\n", (unsigned long)[body length]];
    [head appendString:@"\r\n"];
    NSData *headData = [head dataUsingEncoding:NSUTF8StringEncoding];
    if (!headData || !RLVTransferSendAll(fd, [headData bytes], [headData length]) ||
        (body && [body length] > 0 && !RLVTransferSendAll(fd, [body bytes], [body length]))) {
        if (error) *error = RLVTransferClientError(RLVTransferClientErrorConnection,
            @"transfer.client.error.connection");
        return NO;
    }
    return YES;
}

static BOOL RLVTransferReadResponseHead(int fd, NSInteger *statusCode, NSDictionary **headers,
    NSData **leftover, NSError **error)
{
    static const uint8_t separatorBytes[] = { '\r', '\n', '\r', '\n' };
    NSData *separator = [NSData dataWithBytes:separatorBytes length:sizeof(separatorBytes)];
    NSMutableData *buffer = [NSMutableData data];
    NSRange range = NSMakeRange(NSNotFound, 0);
    while (range.location == NSNotFound) {
        if ([buffer length] > 64 * 1024) {
            if (error) *error = RLVTransferClientInvalidResponseError();
            return NO;
        }
        uint8_t chunk[2048];
        ssize_t received = recv(fd, chunk, sizeof(chunk), 0);
        if (received > 0) {
            [buffer appendBytes:chunk length:(NSUInteger)received];
            range = [buffer rangeOfData:separator options:0 range:NSMakeRange(0, [buffer length])];
            continue;
        }
        if (received == 0) break;
        if (errno == EINTR) continue;
        if (error) *error = RLVTransferClientError(RLVTransferClientErrorConnection,
            @"transfer.client.error.connection");
        return NO;
    }
    if (range.location == NSNotFound) {
        if (error) *error = RLVTransferClientInvalidResponseError();
        return NO;
    }
    NSData *headData = [buffer subdataWithRange:NSMakeRange(0, range.location)];
    NSString *head = [[NSString alloc] initWithData:headData encoding:NSISOLatin1StringEncoding];
    NSArray *lines = [head componentsSeparatedByString:@"\r\n"];
    NSArray *statusParts = [lines count] ? [[lines objectAtIndex:0] componentsSeparatedByString:@" "] : nil;
    if ([statusParts count] < 2 || ![[statusParts objectAtIndex:0] hasPrefix:@"HTTP/"]) {
        if (error) *error = RLVTransferClientInvalidResponseError();
        return NO;
    }
    NSInteger status = [[statusParts objectAtIndex:1] integerValue];
    if (status < 100 || status > 599) {
        if (error) *error = RLVTransferClientInvalidResponseError();
        return NO;
    }
    NSMutableDictionary *parsedHeaders = [NSMutableDictionary dictionary];
    NSCharacterSet *whitespace = [NSCharacterSet whitespaceCharacterSet];
    for (NSUInteger index = 1; index < [lines count]; index++) {
        NSString *line = [lines objectAtIndex:index];
        NSRange colon = [line rangeOfString:@":"];
        if (colon.location == NSNotFound) continue;
        NSString *key = [[[line substringToIndex:colon.location]
            stringByTrimmingCharactersInSet:whitespace] lowercaseString];
        NSString *value = [[line substringFromIndex:colon.location + 1]
            stringByTrimmingCharactersInSet:whitespace];
        if ([key length] && value) [parsedHeaders setObject:value forKey:key];
    }
    if (statusCode) *statusCode = status;
    if (headers) *headers = parsedHeaders;
    if (leftover) {
        NSUInteger bodyStart = range.location + range.length;
        *leftover = [buffer subdataWithRange:NSMakeRange(bodyStart, [buffer length] - bodyStart)];
    }
    return YES;
}

static NSData *RLVTransferReadResponseBody(int fd, NSDictionary *headers, NSData *leftover,
    NSUInteger maxLength, NSError **error)
{
    NSString *contentLengthValue = [headers objectForKey:@"content-length"];
    long long declared = -1;
    if (contentLengthValue) {
        unsigned long long parsed = 0;
        if (!RLVTransferParseUnsignedLongLong(contentLengthValue, &parsed) ||
            parsed > (unsigned long long)maxLength) {
            if (error) *error = RLVTransferClientInvalidResponseError();
            return nil;
        }
        declared = (long long)parsed;
    }
    NSMutableData *body = [NSMutableData data];
    if ([leftover length] > maxLength || (declared >= 0 && (long long)[leftover length] > declared)) {
        if (error) *error = RLVTransferClientInvalidResponseError();
        return nil;
    }
    [body appendData:leftover];
    if (declared >= 0) {
        while ((long long)[body length] < declared) {
            uint8_t chunk[4096];
            ssize_t received = recv(fd, chunk, sizeof(chunk), 0);
            if (received > 0) {
                [body appendBytes:chunk length:(NSUInteger)received];
                continue;
            }
            if (received < 0 && errno == EINTR) continue;
            if (error) *error = RLVTransferClientError(RLVTransferClientErrorConnection,
                @"transfer.client.error.connection");
            return nil;
        }
        if ((long long)[body length] != declared) {
            if (error) *error = RLVTransferClientInvalidResponseError();
            return nil;
        }
    } else {
        while (YES) {
            uint8_t chunk[4096];
            ssize_t received = recv(fd, chunk, sizeof(chunk), 0);
            if (received > 0) {
                if ([body length] + (NSUInteger)received > maxLength) {
                    if (error) *error = RLVTransferClientInvalidResponseError();
                    return nil;
                }
                [body appendBytes:chunk length:(NSUInteger)received];
                continue;
            }
            if (received == 0) break;
            if (errno == EINTR) continue;
            if (error) *error = RLVTransferClientError(RLVTransferClientErrorConnection,
                @"transfer.client.error.connection");
            return nil;
        }
    }
    return body;
}

static NSData *RLVTransferPerformRequest(NSString *host, NSUInteger port, NSString *method,
    NSString *path, NSDictionary *headers, NSData *body, NSInteger *statusOut, NSError **error)
{
    int fd = RLVTransferConnectToHost(host, port, error);
    if (fd < 0) return nil;
    NSInteger status = 0;
    NSDictionary *responseHeaders = nil;
    NSData *leftover = nil;
    NSData *responseBody = nil;
    if (RLVTransferSendRequest(fd, host, port, method, path, headers, body, error) &&
        RLVTransferReadResponseHead(fd, &status, &responseHeaders, &leftover, error)) {
        responseBody = RLVTransferReadResponseBody(fd, responseHeaders, leftover,
            RLVTransferClientMaxResponseBytes, error);
    }
    close(fd);
    if (responseBody && statusOut) *statusOut = status;
    return responseBody;
}

static id RLVTransferJSONObjectFromData(NSData *data, NSError **error)
{
    id object = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
    if (!object && error) *error = RLVTransferClientInvalidResponseError();
    return object;
}

@interface RLVRemoteDeviceInfo ()
@property (nonatomic, copy, readwrite) NSString *deviceId;
@property (nonatomic, copy, readwrite) NSString *deviceName;
@property (nonatomic, copy, readwrite) NSString *modelIdentifier;
@property (nonatomic, copy, readwrite) NSString *systemVersion;
@property (nonatomic, copy, readwrite) NSString *appVersion;
@property (nonatomic, assign, readwrite) NSUInteger assetCount;
@end

@interface RLVRemoteAssetSummary ()
@property (nonatomic, copy, readwrite) NSString *assetId;
@property (nonatomic, strong, readwrite) NSDate *createdAt;
@property (nonatomic, assign, readwrite) BOOL hasMotion;
@property (nonatomic, assign, readwrite) BOOL hasThumbnail;
@end

static RLVRemoteDeviceInfo *RLVTransferParseDeviceInfo(NSData *data, NSError **error)
{
    id json = RLVTransferJSONObjectFromData(data, error);
    if (!json) return nil;
    if (![json isKindOfClass:[NSDictionary class]]) {
        if (error) *error = RLVTransferClientInvalidResponseError();
        return nil;
    }
    NSDictionary *dictionary = json;
    id protocolVersion = [dictionary objectForKey:@"protocolVersion"];
    id deviceId = [dictionary objectForKey:@"deviceId"];
    id deviceName = [dictionary objectForKey:@"deviceName"];
    id modelIdentifier = [dictionary objectForKey:@"modelIdentifier"];
    id systemVersion = [dictionary objectForKey:@"systemVersion"];
    id appVersion = [dictionary objectForKey:@"appVersion"];
    id assetCount = [dictionary objectForKey:@"assetCount"];
    BOOL stringsValid = RLVTransferIsNonEmptyString(deviceName) &&
        RLVTransferIsNonEmptyString(modelIdentifier) &&
        RLVTransferIsNonEmptyString(systemVersion) &&
        RLVTransferIsNonEmptyString(appVersion);
    long long count = RLVTransferIsIntegerNumber(assetCount, 0) ? [assetCount longLongValue] : -1;
    if (!RLVTransferIsIntegerNumber(protocolVersion, 1) || [protocolVersion longLongValue] != 1 ||
        !RLVTransferIsUUIDString(deviceId) || !stringsValid ||
        count < 0 || (unsigned long long)count > (unsigned long long)NSUIntegerMax) {
        if (error) *error = RLVTransferClientInvalidResponseError();
        return nil;
    }
    RLVRemoteDeviceInfo *info = [[RLVRemoteDeviceInfo alloc] init];
    info.deviceId = deviceId;
    info.deviceName = deviceName;
    info.modelIdentifier = modelIdentifier;
    info.systemVersion = systemVersion;
    info.appVersion = appVersion;
    info.assetCount = (NSUInteger)count;
    return info;
}

static RLVRemoteAssetSummary *RLVTransferParseAssetSummary(id value, NSError **error)
{
    if (![value isKindOfClass:[NSDictionary class]]) {
        if (error) *error = RLVTransferClientInvalidResponseError();
        return nil;
    }
    NSDictionary *item = value;
    id assetId = [item objectForKey:@"assetId"];
    id createdAt = [item objectForKey:@"createdAt"];
    id manifestURL = [item objectForKey:@"manifestURL"];
    id thumbnailURL = [item objectForKey:@"thumbnailURL"];
    id hasMotion = [item objectForKey:@"hasMotion"];
    NSDate *date = [createdAt isKindOfClass:[NSString class]]
        ? [RLVManifest dateFromISO8601String:createdAt] : nil;
    NSString *expectedManifest = [assetId isKindOfClass:[NSString class]]
        ? [NSString stringWithFormat:@"/api/v1/assets/%@/manifest", assetId] : nil;
    NSString *expectedThumbnail = [assetId isKindOfClass:[NSString class]]
        ? [NSString stringWithFormat:@"/api/v1/assets/%@/thumbnail", assetId] : nil;
    BOOL thumbnailValid = thumbnailURL == nil || thumbnailURL == (id)[NSNull null] ||
        ([thumbnailURL isKindOfClass:[NSString class]] && [thumbnailURL isEqualToString:expectedThumbnail]);
    BOOL hasMotionValid = hasMotion == nil ||
        (hasMotion && hasMotion != (id)[NSNull null] && [hasMotion isKindOfClass:[NSNumber class]]);
    if (!RLVTransferIsUUIDString(assetId) || !date ||
        ![manifestURL isKindOfClass:[NSString class]] ||
        ![manifestURL isEqualToString:expectedManifest] ||
        !thumbnailValid || !hasMotionValid) {
        if (error) *error = RLVTransferClientInvalidResponseError();
        return nil;
    }
    RLVRemoteAssetSummary *summary = [[RLVRemoteAssetSummary alloc] init];
    summary.assetId = assetId;
    summary.createdAt = date;
    summary.hasMotion = hasMotion ? [hasMotion boolValue] : NO;
    summary.hasThumbnail = [thumbnailURL isKindOfClass:[NSString class]];
    return summary;
}

@implementation RLVRemoteDeviceInfo
@synthesize deviceId = _deviceId;
@synthesize deviceName = _deviceName;
@synthesize modelIdentifier = _modelIdentifier;
@synthesize systemVersion = _systemVersion;
@synthesize appVersion = _appVersion;
@synthesize assetCount = _assetCount;
@end

@implementation RLVRemoteAssetSummary
@synthesize assetId = _assetId;
@synthesize createdAt = _createdAt;
@synthesize hasMotion = _hasMotion;
@synthesize hasThumbnail = _hasThumbnail;
@end

@interface RLVTransferClient () {
    dispatch_queue_t _queue;
}
@property (nonatomic, copy, readwrite) NSString *host;
@property (nonatomic, assign, readwrite) NSUInteger port;
@property (nonatomic, copy) NSString *sessionToken;
@property (nonatomic, strong) NSDate *sessionExpiration;
- (NSString *)authorizationValueWithError:(NSError **)error;
- (void)clearSession;
- (BOOL)downloadResource:(NSDictionary *)resource
                   atPath:(NSString *)path
                toFileURL:(NSURL *)fileURL
                 progress:(void (^)(double fraction))progress
                    error:(NSError **)error;
@end

@implementation RLVTransferClient

- (id)initWithHost:(NSString *)host port:(NSUInteger)port
{
    self = [super init];
    if (self) {
        _host = [host copy] ?: @"";
        _port = port;
        _queue = dispatch_queue_create("com.retrolive.transfer-client", DISPATCH_QUEUE_SERIAL);
    }
    return self;
}

- (BOOL)hasValidSession
{
    @synchronized (self) {
        return [self.sessionToken length] >= 32 && [self.sessionExpiration timeIntervalSinceNow] > 0;
    }
}

- (NSString *)authorizationValueWithError:(NSError **)error
{
    @synchronized (self) {
        if ([self.sessionToken length] < 32) {
            if (error) *error = RLVTransferClientError(RLVTransferClientErrorNotPaired,
                @"transfer.client.error.not_paired");
            return nil;
        }
        if ([self.sessionExpiration timeIntervalSinceNow] <= 0) {
            if (error) *error = RLVTransferClientError(RLVTransferClientErrorUnauthorized,
                @"transfer.client.error.unauthorized");
            return nil;
        }
        return [@"Bearer " stringByAppendingString:self.sessionToken];
    }
}

- (void)clearSession
{
    @synchronized (self) {
        self.sessionToken = nil;
        self.sessionExpiration = nil;
    }
}

- (void)pairWithCode:(NSString *)code clientName:(NSString *)clientName
          completion:(void (^)(NSError *error))completion
{
    NSString *name = [clientName isKindOfClass:[NSString class]] ? clientName : @"";
    NSError *validationError = nil;
    if (!RLVTransferIsSixDigitCode(code) || [name length] == 0 || [name length] > 100) {
        validationError = RLVTransferClientError(RLVTransferClientErrorInvalidRequest,
            @"transfer.client.error.invalid_request");
    }
    if (validationError) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(validationError);
        });
        return;
    }
    NSDictionary *payload = [NSDictionary dictionaryWithObjectsAndKeys:
        code, @"pairingCode", name, @"clientName", [NSNumber numberWithBool:NO], @"rememberDevice", nil];
    NSData *body = [NSJSONSerialization dataWithJSONObject:payload options:0 error:NULL];
    dispatch_async(_queue, ^{
        NSError *error = nil;
        NSDictionary *headers = [NSDictionary dictionaryWithObjectsAndKeys:
            @"application/json", @"Content-Type", @"application/json", @"Accept", nil];
        NSInteger status = 0;
        NSData *response = RLVTransferPerformRequest(self.host, self.port, @"POST",
            @"/api/v1/session", headers, body, &status, &error);
        BOOL paired = NO;
        if (response) {
            if (status == 200) {
                id json = RLVTransferJSONObjectFromData(response, &error);
                NSString *token = nil;
                id expires = nil;
                if ([json isKindOfClass:[NSDictionary class]]) {
                    id rawToken = [json objectForKey:@"token"];
                    if ([rawToken isKindOfClass:[NSString class]] && [rawToken length] >= 32) token = rawToken;
                    expires = [json objectForKey:@"expiresInSeconds"];
                }
                if (!error && token && RLVTransferIsIntegerNumber(expires, 1)) {
                    @synchronized (self) {
                        self.sessionToken = token;
                        self.sessionExpiration = [NSDate dateWithTimeIntervalSinceNow:[expires doubleValue]];
                    }
                    paired = YES;
                } else if (!error) {
                    error = RLVTransferClientInvalidResponseError();
                }
            } else {
                error = RLVTransferClientErrorForHTTPStatus(status);
            }
        }
        if (!error && !paired) error = RLVTransferClientInvalidResponseError();
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(error);
        });
    });
}

- (void)fetchDeviceInfoWithCompletion:(void (^)(RLVRemoteDeviceInfo *deviceInfo, NSError *error))completion
{
    dispatch_async(_queue, ^{
        NSError *error = nil;
        RLVRemoteDeviceInfo *info = nil;
        NSString *authorization = [self authorizationValueWithError:&error];
        if (authorization) {
            NSInteger status = 0;
            NSData *response = RLVTransferPerformRequest(self.host, self.port, @"GET", @"/api/v1/device",
                [NSDictionary dictionaryWithObject:authorization forKey:@"Authorization"], nil, &status, &error);
            if (response) {
                if (status == 200) info = RLVTransferParseDeviceInfo(response, &error);
                else error = RLVTransferClientErrorForHTTPStatus(status);
            }
        }
        if (!error && !info) error = RLVTransferClientInvalidResponseError();
        if ([error.domain isEqualToString:RLVTransferClientErrorDomain] &&
            error.code == RLVTransferClientErrorUnauthorized) [self clearSession];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(info, error);
        });
    });
}

- (void)fetchAssetSummariesWithCompletion:(void (^)(NSArray *summaries, NSError *error))completion
{
    dispatch_async(_queue, ^{
        NSError *error = nil;
        NSArray *result = nil;
        NSString *authorization = [self authorizationValueWithError:&error];
        if (authorization) {
            NSMutableArray *summaries = [NSMutableArray array];
            NSMutableSet *seenAssetIds = [NSMutableSet set];
            NSMutableSet *seenCursors = [NSMutableSet set];
            NSString *cursor = nil;
            while (YES) {
                NSString *path = @"/api/v1/assets?limit=100";
                if (cursor) path = [path stringByAppendingFormat:@"&cursor=%@", cursor];
                NSInteger status = 0;
                NSData *response = RLVTransferPerformRequest(self.host, self.port, @"GET", path,
                    [NSDictionary dictionaryWithObject:authorization forKey:@"Authorization"], nil, &status, &error);
                if (!response) break;
                if (status != 200) {
                    error = RLVTransferClientErrorForHTTPStatus(status);
                    break;
                }
                id json = RLVTransferJSONObjectFromData(response, &error);
                if (!json) break;
                if (![json isKindOfClass:[NSDictionary class]]) {
                    error = RLVTransferClientInvalidResponseError();
                    break;
                }
                id items = [json objectForKey:@"items"];
                id next = [json objectForKey:@"nextCursor"];
                if (![items isKindOfClass:[NSArray class]]) {
                    error = RLVTransferClientInvalidResponseError();
                    break;
                }
                NSString *nextCursor = nil;
                if (next != nil && next != (id)[NSNull null]) {
                    if (!RLVTransferIsUUIDString(next)) {
                        error = RLVTransferClientInvalidResponseError();
                        break;
                    }
                    nextCursor = next;
                }
                if (nextCursor && ([items count] == 0 || [nextCursor isEqualToString:(cursor ?: @"")] ||
                    [seenCursors containsObject:nextCursor])) {
                    error = RLVTransferClientInvalidResponseError();
                    break;
                }
                BOOL pageValid = YES;
                for (id item in items) {
                    RLVRemoteAssetSummary *summary = RLVTransferParseAssetSummary(item, &error);
                    if (!summary || [seenAssetIds containsObject:summary.assetId]) {
                        if (!error) error = RLVTransferClientInvalidResponseError();
                        pageValid = NO;
                        break;
                    }
                    [seenAssetIds addObject:summary.assetId];
                    [summaries addObject:summary];
                }
                if (!pageValid) break;
                if (!nextCursor) break;
                [seenCursors addObject:nextCursor];
                cursor = nextCursor;
            }
            if (!error) result = [NSArray arrayWithArray:summaries];
        }
        if (!error && !result) error = RLVTransferClientInvalidResponseError();
        if ([error.domain isEqualToString:RLVTransferClientErrorDomain] &&
            error.code == RLVTransferClientErrorUnauthorized) [self clearSession];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(result, error);
        });
    });
}

- (void)fetchThumbnailWithAssetId:(NSString *)assetId
                       completion:(void (^)(NSData *thumbnailData, NSError *error))completion
{
    if (!RLVTransferIsUUIDString(assetId)) {
        NSError *error = RLVTransferClientError(RLVTransferClientErrorInvalidRequest,
            @"transfer.client.error.invalid_request");
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(nil, error);
        });
        return;
    }
    dispatch_async(_queue, ^{
        NSError *error = nil;
        NSData *thumbnail = nil;
        NSString *authorization = [self authorizationValueWithError:&error];
        if (authorization) {
            NSInteger status = 0;
            NSString *path = [NSString stringWithFormat:@"/api/v1/assets/%@/thumbnail", assetId];
            NSData *response = RLVTransferPerformRequest(self.host, self.port, @"GET", path,
                [NSDictionary dictionaryWithObject:authorization forKey:@"Authorization"], nil,
                &status, &error);
            if (response) {
                if (status == 200) {
                    if ([response length] > 0) thumbnail = response;
                    else error = RLVTransferClientInvalidResponseError();
                } else {
                    error = RLVTransferClientErrorForHTTPStatus(status);
                }
            }
        }
        if (!error && !thumbnail) error = RLVTransferClientInvalidResponseError();
        if ([error.domain isEqualToString:RLVTransferClientErrorDomain] &&
            error.code == RLVTransferClientErrorUnauthorized) [self clearSession];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(thumbnail, error);
        });
    });
}

- (void)downloadAssetWithAssetId:(NSString *)assetId
                  toDirectoryURL:(NSURL *)directoryURL
                        progress:(void (^)(double progress))progress
                      completion:(void (^)(NSData *manifestData, NSError *error))completion
{
    if (!RLVTransferIsUUIDString(assetId) || ![directoryURL isFileURL]) {
        NSError *error = RLVTransferClientError(RLVTransferClientErrorInvalidRequest,
            @"transfer.client.error.invalid_request");
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(nil, error);
        });
        return;
    }
    dispatch_async(_queue, ^{
        NSError *error = nil;
        NSData *manifestData = nil;
        NSString *authorization = [self authorizationValueWithError:&error];
        if (!authorization) {
            if ([error.domain isEqualToString:RLVTransferClientErrorDomain] &&
                error.code == RLVTransferClientErrorUnauthorized) [self clearSession];
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(nil, error);
            });
            return;
        }
        NSString *assetBase = [NSString stringWithFormat:@"/api/v1/assets/%@", assetId];
        NSDictionary *requestHeaders = [NSDictionary dictionaryWithObject:authorization forKey:@"Authorization"];
        NSInteger status = 0;
        NSData *manifestResponse = RLVTransferPerformRequest(self.host, self.port, @"GET",
            [assetBase stringByAppendingString:@"/manifest"], requestHeaders, nil, &status, &error);
        NSDictionary *manifest = nil;
        if (manifestResponse) {
            if (status == 200) {
                id parsed = RLVTransferJSONObjectFromData(manifestResponse, &error);
                if (parsed && [parsed isKindOfClass:[NSDictionary class]] &&
                    [RLVManifest validateManifest:parsed creationDate:NULL] &&
                    [[parsed objectForKey:@"assetId"] isEqualToString:assetId]) {
                    manifest = parsed;
                    manifestData = manifestResponse;
                } else if (!error) {
                    error = RLVTransferClientInvalidResponseError();
                }
            } else {
                error = RLVTransferClientErrorForHTTPStatus(status);
            }
        }

        if (!error && manifest) {
            NSURL *assetDirectory = [directoryURL URLByAppendingPathComponent:assetId isDirectory:YES];
            NSFileManager *manager = [NSFileManager defaultManager];
            if (![manager createDirectoryAtURL:assetDirectory withIntermediateDirectories:YES
                                    attributes:nil error:NULL] ||
                ![manifestData writeToURL:[assetDirectory URLByAppendingPathComponent:@"manifest.json"]
                                 options:NSDataWritingAtomic error:NULL]) {
                error = RLVTransferClientError(RLVTransferClientErrorStorage,
                    @"transfer.client.error.storage");
            }
            NSMutableArray *resources = [NSMutableArray array];
            NSDictionary *photo = [manifest objectForKey:@"photo"];
            if ([photo isKindOfClass:[NSDictionary class]]) {
                [resources addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                    photo, @"resource", @"photo.jpg", @"file", @"/photo", @"suffix", nil]];
            }
            id motion = [manifest objectForKey:@"motion"];
            if ([motion isKindOfClass:[NSDictionary class]]) {
                [resources addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                    motion, @"resource", @"motion.mov", @"file", @"/motion", @"suffix", nil]];
            }
            id thumbnail = [manifest objectForKey:@"thumbnail"];
            if ([thumbnail isKindOfClass:[NSDictionary class]]) {
                [resources addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                    thumbnail, @"resource", @"thumbnail.jpg", @"file", @"/thumbnail", @"suffix", nil]];
            }
            unsigned long long totalBytes = 0;
            for (NSDictionary *entry in resources) {
                totalBytes += [[[entry objectForKey:@"resource"] objectForKey:@"byteLength"] unsignedLongLongValue];
            }
            unsigned long long bytesBefore = 0;
            __block NSInteger lastPercent = -1;
            for (NSDictionary *entry in resources) {
                if (error) break;
                NSDictionary *resource = [entry objectForKey:@"resource"];
                unsigned long long resourceBytes = [[resource objectForKey:@"byteLength"] unsignedLongLongValue];
                NSURL *fileURL = [assetDirectory URLByAppendingPathComponent:[entry objectForKey:@"file"]];
                NSString *remotePath = [assetBase stringByAppendingString:[entry objectForKey:@"suffix"]];
                unsigned long long base = bytesBefore;
                NSError *resourceError = nil;
                BOOL downloaded = [self downloadResource:resource atPath:remotePath toFileURL:fileURL
                    progress:^(double fraction) {
                        if (!progress || totalBytes == 0) return;
                        double overall = (double)(base +
                            (unsigned long long)(fraction * (double)resourceBytes)) / (double)totalBytes;
                        if (overall > 1.0) overall = 1.0;
                        NSInteger percent = (NSInteger)(overall * 100.0);
                        if (percent <= lastPercent && percent < 100) return;
                        lastPercent = percent;
                        dispatch_async(dispatch_get_main_queue(), ^{
                            progress(overall);
                        });
                    } error:&resourceError];
                if (!downloaded) {
                    error = resourceError ?: RLVTransferClientError(RLVTransferClientErrorConnection,
                        @"transfer.client.error.connection");
                    break;
                }
                bytesBefore += resourceBytes;
            }
        }
        if (!error && !manifest) error = RLVTransferClientInvalidResponseError();
        if (error && [error.domain isEqualToString:RLVTransferClientErrorDomain] &&
            error.code == RLVTransferClientErrorUnauthorized) [self clearSession];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(error ? nil : manifestData, error);
        });
    });
}

- (BOOL)downloadResource:(NSDictionary *)resource
                  atPath:(NSString *)path
               toFileURL:(NSURL *)fileURL
                progress:(void (^)(double fraction))progress
                   error:(NSError **)error
{
    unsigned long long expectedLength = [[resource objectForKey:@"byteLength"] unsignedLongLongValue];
    NSString *expectedHash = [resource objectForKey:@"sha256"];
    NSString *filePath = [fileURL path];
    NSFileManager *manager = [NSFileManager defaultManager];
    NSDictionary *attributes = [manager attributesOfItemAtPath:filePath error:NULL];
    unsigned long long offset = 0;
    if (attributes && [[attributes objectForKey:NSFileType] isEqualToString:NSFileTypeRegular]) {
        offset = [[attributes objectForKey:NSFileSize] unsignedLongLongValue];
    } else if (attributes) {
        [manager removeItemAtPath:filePath error:NULL];
    }
    if (offset == expectedLength) {
        if (RLVTransferVerifyFile(filePath, expectedLength, expectedHash)) {
            if (progress) progress(1.0);
            return YES;
        }
        [manager removeItemAtPath:filePath error:NULL];
        offset = 0;
    } else if (offset > expectedLength) {
        [manager removeItemAtPath:filePath error:NULL];
        offset = 0;
    }

    CC_SHA256_CTX context;
    CC_SHA256_Init(&context);
    if (offset > 0) {
        unsigned long long seededLength = 0;
        if (!RLVTransferUpdateSHA256WithFile(filePath, &context, &seededLength) || seededLength != offset) {
            [manager removeItemAtPath:filePath error:NULL];
            offset = 0;
            CC_SHA256_Init(&context);
        }
    }

    NSString *authorization = [self authorizationValueWithError:error];
    if (!authorization) return NO;
    NSMutableDictionary *headers = [NSMutableDictionary dictionaryWithObject:authorization forKey:@"Authorization"];
    if (offset > 0) [headers setObject:[NSString stringWithFormat:@"bytes=%llu-", offset] forKey:@"Range"];

    int fd = RLVTransferConnectToHost(self.host, self.port, error);
    if (fd < 0) return NO;
    NSInteger status = 0;
    NSDictionary *responseHeaders = nil;
    NSData *leftover = nil;
    BOOL headOK = RLVTransferSendRequest(fd, self.host, self.port, @"GET", path, headers, nil, error) &&
        RLVTransferReadResponseHead(fd, &status, &responseHeaders, &leftover, error);
    unsigned long long writeOffset = offset;
    unsigned long long remainingLength = 0;
    if (headOK) {
        NSString *contentLength = [responseHeaders objectForKey:@"content-length"];
        unsigned long long declared = 0;
        if (status == 200) {
            if (offset > 0) {
                writeOffset = 0;
                CC_SHA256_Init(&context);
            }
            remainingLength = expectedLength;
            if (contentLength && (!RLVTransferParseUnsignedLongLong(contentLength, &declared) ||
                declared != expectedLength)) {
                if (error) *error = RLVTransferClientInvalidResponseError();
                headOK = NO;
            }
        } else if (status == 206) {
            NSString *contentRange = [responseHeaders objectForKey:@"content-range"];
            unsigned long long rangeStart = 0, rangeEnd = 0, rangeTotal = 0;
            BOOL validRange = contentRange &&
                RLVTransferParseContentRange(contentRange, &rangeStart, &rangeEnd, &rangeTotal) &&
                rangeStart == writeOffset && rangeTotal == expectedLength;
            if (validRange) {
                remainingLength = rangeEnd - rangeStart + 1;
                if (contentLength && (!RLVTransferParseUnsignedLongLong(contentLength, &declared) ||
                    declared != remainingLength)) validRange = NO;
            }
            if (!validRange) {
                if (error) *error = RLVTransferClientInvalidResponseError();
                headOK = NO;
            }
        } else if (status == 416) {
            [manager removeItemAtPath:filePath error:NULL];
            if (error) *error = RLVTransferClientInvalidResponseError();
            headOK = NO;
        } else if (status == 401) {
            if (error) *error = RLVTransferClientErrorForHTTPStatus(status);
            headOK = NO;
        } else {
            if (error) *error = RLVTransferClientErrorForHTTPStatus(status);
            headOK = NO;
        }
    }
    if (!headOK) {
        close(fd);
        if (status == 200 || status == 206) [manager removeItemAtPath:filePath error:NULL];
        return NO;
    }

    int outputFD = open([filePath fileSystemRepresentation],
        O_WRONLY | O_CREAT | (writeOffset == 0 ? O_TRUNC : O_APPEND), 0600);
    if (outputFD < 0) {
        close(fd);
        if (error) *error = RLVTransferClientError(RLVTransferClientErrorStorage,
            @"transfer.client.error.storage");
        return NO;
    }
    uint8_t *buffer = (uint8_t *)malloc(RLVTransferClientBufferSize);
    if (!buffer) {
        close(outputFD);
        close(fd);
        if (error) *error = RLVTransferClientError(RLVTransferClientErrorStorage,
            @"transfer.client.error.storage");
        return NO;
    }

    unsigned long long receivedTotal = writeOffset;
    unsigned long long bodyRead = 0;
    BOOL success = YES;
    NSError *failure = nil;
    if ([leftover length] > 0) {
        if ((unsigned long long)[leftover length] > remainingLength ||
            !RLVTransferWriteAll(outputFD, [leftover bytes], [leftover length])) {
            failure = ((unsigned long long)[leftover length] > remainingLength)
                ? RLVTransferClientInvalidResponseError()
                : RLVTransferClientError(RLVTransferClientErrorStorage, @"transfer.client.error.storage");
            success = NO;
        } else {
            CC_SHA256_Update(&context, [leftover bytes], (CC_LONG)[leftover length]);
            bodyRead += (unsigned long long)[leftover length];
            receivedTotal += (unsigned long long)[leftover length];
            if (progress) progress((double)receivedTotal / (double)expectedLength);
        }
    }
    while (success && bodyRead < remainingLength) {
        size_t requestLength = (size_t)MIN((unsigned long long)RLVTransferClientBufferSize,
            remainingLength - bodyRead);
        ssize_t received = recv(fd, buffer, requestLength, 0);
        if (received > 0) {
            if (!RLVTransferWriteAll(outputFD, buffer, (size_t)received)) {
                failure = RLVTransferClientError(RLVTransferClientErrorStorage,
                    @"transfer.client.error.storage");
                success = NO;
                break;
            }
            CC_SHA256_Update(&context, buffer, (CC_LONG)received);
            bodyRead += (unsigned long long)received;
            receivedTotal += (unsigned long long)received;
            if (progress) progress((double)receivedTotal / (double)expectedLength);
            continue;
        }
        if (received < 0 && errno == EINTR) continue;
        failure = RLVTransferClientError(RLVTransferClientErrorConnection,
            @"transfer.client.error.connection");
        success = NO;
        break;
    }
    free(buffer);
    close(outputFD);
    close(fd);

    if (success) {
        unsigned char digest[CC_SHA256_DIGEST_LENGTH];
        CC_SHA256_Final(digest, &context);
        if (bodyRead != remainingLength || receivedTotal != expectedLength ||
            ![expectedHash isEqualToString:RLVTransferHexString(digest)]) {
            [manager removeItemAtPath:filePath error:NULL];
            failure = RLVTransferClientError(RLVTransferClientErrorVerificationFailed,
                @"transfer.client.error.verification");
            success = NO;
        }
    }
    if (!success && failure && failure.code == RLVTransferClientErrorInvalidResponse) {
        [manager removeItemAtPath:filePath error:NULL];
    }
    if (!success) {
        if (error) *error = failure ?: RLVTransferClientError(RLVTransferClientErrorConnection,
            @"transfer.client.error.connection");
        return NO;
    }
    if (progress) progress(1.0);
    return YES;
}

@synthesize host = _host;
@synthesize port = _port;
@synthesize sessionToken = _sessionToken;
@synthesize sessionExpiration = _sessionExpiration;

@end