#import "RLVSystemPhotoLibrary.h"
#import "RLVManifest.h"
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
#import <AssetsLibrary/AssetsLibrary.h>
#pragma clang diagnostic pop
#import <CommonCrypto/CommonDigest.h>
#import <ImageIO/ImageIO.h>

NSString * const RLVSystemPhotoTransferEnabledDefaultsKey = @"RLVSystemPhotoTransferEnabled";

BOOL RLVSystemPhotoTransferEnabled(void)
{
    return [[NSUserDefaults standardUserDefaults] boolForKey:RLVSystemPhotoTransferEnabledDefaultsKey];
}

static NSString * const RLVSystemPhotoErrorDomain = @"com.retrolive.system-photo";
static const NSTimeInterval RLVSystemPhotoLibraryTimeout = 60.0;
static const NSUInteger RLVSystemPhotoThumbnailMaxPixelSize = 320;
static const double RLVSystemPhotoThumbnailJPEGQuality = 0.78;
static const double RLVSystemPhotoConversionJPEGQuality = 0.95;

#pragma mark - Pure helpers

static NSError *RLVSystemPhotoError(NSInteger code, NSString *description)
{
    return [NSError errorWithDomain:RLVSystemPhotoErrorDomain code:code
                           userInfo:[NSDictionary dictionaryWithObject:description forKey:NSLocalizedDescriptionKey]];
}

/// Derives a stable RFC 4122 version 5 style UUID from one Camera Roll asset URL.
static NSString *RLVDerivedAssetIdentifierForSource(NSString *source)
{
    static const char *namespacePrefix = "com.retrolive.device-photo:";
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_CTX context;
    CC_SHA256_Init(&context);
    CC_SHA256_Update(&context, namespacePrefix, (CC_LONG)strlen(namespacePrefix));
    NSData *sourceData = [source dataUsingEncoding:NSUTF8StringEncoding];
    if ([sourceData length] > 0) {
        CC_SHA256_Update(&context, [sourceData bytes], (CC_LONG)[sourceData length]);
    }
    CC_SHA256_Final(digest, &context);
    digest[6] = (unsigned char)((digest[6] & 0x0F) | 0x50);
    digest[8] = (unsigned char)((digest[8] & 0x3F) | 0x80);
    return [NSString stringWithFormat:
        @"%02X%02X%02X%02X-%02X%02X-%02X%02X-%02X%02X-%02X%02X%02X%02X%02X%02X",
        digest[0], digest[1], digest[2], digest[3], digest[4], digest[5], digest[6], digest[7],
        digest[8], digest[9], digest[10], digest[11], digest[12], digest[13], digest[14], digest[15]];
}

static unsigned long long RLVFileSize(NSURL *fileURL)
{
    NSDictionary *attributes = [[NSFileManager defaultManager] attributesOfItemAtPath:[fileURL path] error:NULL];
    return [[attributes objectForKey:NSFileSize] unsignedLongLongValue];
}

static NSString *RLVImageTypeForURL(NSURL *fileURL)
{
    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)fileURL, NULL);
    if (!source) return nil;
    CFStringRef type = CGImageSourceGetType(source);
    NSString *result = type ? [((__bridge NSString *)type) copy] : nil;
    CFRelease(source);
    return result;
}

static NSDictionary *RLVImagePropertiesForURL(NSURL *fileURL)
{
    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)fileURL, NULL);
    if (!source) return nil;
    NSDictionary *properties = (__bridge_transfer NSDictionary *)CGImageSourceCopyPropertiesAtIndex(source, 0, NULL);
    CFRelease(source);
    return properties;
}

static BOOL RLVWriteJPEGThumbnail(NSURL *sourceURL, NSURL *destinationURL, NSUInteger maxPixelSize, double quality)
{
    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)sourceURL, NULL);
    if (!source) return NO;
    NSDictionary *options = [NSDictionary dictionaryWithObjectsAndKeys:
        [NSNumber numberWithBool:YES], (id)kCGImageSourceCreateThumbnailFromImageAlways,
        [NSNumber numberWithBool:YES], (id)kCGImageSourceCreateThumbnailWithTransform,
        [NSNumber numberWithUnsignedInteger:maxPixelSize], (id)kCGImageSourceThumbnailMaxPixelSize, nil];
    CGImageRef image = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)options);
    CFRelease(source);
    if (!image) return NO;
    CGImageDestinationRef destination = CGImageDestinationCreateWithURL(
        (__bridge CFURLRef)destinationURL, CFSTR("public.jpeg"), 1, NULL);
    if (!destination) {
        CGImageRelease(image);
        return NO;
    }
    NSDictionary *properties = [NSDictionary dictionaryWithObject:[NSNumber numberWithDouble:quality]
                                                           forKey:(id)kCGImageDestinationLossyCompressionQuality];
    CGImageDestinationAddImage(destination, image, (__bridge CFDictionaryRef)properties);
    BOOL finalized = CGImageDestinationFinalize(destination);
    CFRelease(destination);
    CGImageRelease(image);
    return finalized;
}

static BOOL RLVConvertImageToJPEG(NSURL *sourceURL, NSURL *destinationURL)
{
    NSDictionary *properties = RLVImagePropertiesForURL(sourceURL);
    NSUInteger width = [[properties objectForKey:(id)kCGImagePropertyPixelWidth] unsignedIntegerValue];
    NSUInteger height = [[properties objectForKey:(id)kCGImagePropertyPixelHeight] unsignedIntegerValue];
    NSUInteger maxPixelSize = MAX(width, height);
    if (maxPixelSize == 0) return NO;
    return RLVWriteJPEGThumbnail(sourceURL, destinationURL, maxPixelSize, RLVSystemPhotoConversionJPEGQuality);
}

static NSString *RLVSHA256OfFile(NSURL *fileURL)
{
    NSInputStream *stream = [NSInputStream inputStreamWithURL:fileURL];
    if (!stream) return nil;
    [stream open];
    CC_SHA256_CTX context;
    CC_SHA256_Init(&context);
    uint8_t buffer[64 * 1024];
    BOOL failed = NO;
    while (YES) {
        NSInteger read = [stream read:buffer maxLength:sizeof(buffer)];
        if (read > 0) {
            CC_SHA256_Update(&context, buffer, (CC_LONG)read);
        } else if (read == 0) {
            break;
        } else {
            failed = YES;
            break;
        }
    }
    [stream close];
    if (failed) return nil;
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(digest, &context);
    NSMutableString *hex = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
    for (NSUInteger index = 0; index < CC_SHA256_DIGEST_LENGTH; index++) {
        [hex appendFormat:@"%02x", digest[index]];
    }
    return [hex copy];
}

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"

static BOOL RLVWriteRepresentationToFile(ALAssetRepresentation *representation, NSURL *destinationURL,
                                         BOOL (^cancelled)(void), NSError **error)
{
    NSFileManager *manager = [NSFileManager defaultManager];
    [manager removeItemAtURL:destinationURL error:NULL];
    if (![manager createFileAtPath:[destinationURL path] contents:nil attributes:nil]) {
        if (error) *error = RLVSystemPhotoError(5, @"Unable to create a device photo export file.");
        return NO;
    }
    NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:[destinationURL path]];
    if (!handle) {
        [manager removeItemAtURL:destinationURL error:NULL];
        if (error) *error = RLVSystemPhotoError(5, @"Unable to open a device photo export file.");
        return NO;
    }
    const NSUInteger chunkSize = 256 * 1024;
    uint8_t *buffer = (uint8_t *)malloc(chunkSize);
    if (!buffer) {
        [handle closeFile];
        [manager removeItemAtURL:destinationURL error:NULL];
        if (error) *error = RLVSystemPhotoError(5, @"Unable to allocate a device photo export buffer.");
        return NO;
    }
    BOOL success = YES;
    long long offset = 0;
    while (YES) {
        if (cancelled()) {
            success = NO;
            break;
        }
        NSError *readError = nil;
        NSUInteger length = [representation getBytes:buffer fromOffset:offset length:chunkSize error:&readError];
        if (length == 0) {
            if (readError) {
                success = NO;
                if (error) *error = readError;
            }
            break;
        }
        @try {
            [handle writeData:[NSData dataWithBytes:buffer length:length]];
        } @catch (NSException *exception) {
            success = NO;
            if (error) *error = RLVSystemPhotoError(6, @"Unable to write a device photo export.");
            break;
        }
        offset += (long long)length;
    }
    free(buffer);
    [handle closeFile];
    if (offset == 0) {
        success = NO;
        if (error && !*error) *error = RLVSystemPhotoError(7, @"The device photo has no image data.");
    }
    if (!success) {
        [manager removeItemAtURL:destinationURL error:NULL];
    }
    return success;
}

#pragma mark - Library

@interface RLVSystemPhotoLibrary ()
@property (atomic, assign) BOOL invalidated;
@property (nonatomic, strong) NSURL *cacheURL;
@property (nonatomic, copy) NSString *modelIdentifier;
@end

@implementation RLVSystemPhotoLibrary {
    dispatch_queue_t _workQueue;
    ALAssetsLibrary *_assetsLibrary;
    NSArray *_summaries;
    NSDictionary *_recordsByAssetId;
    NSMutableDictionary *_resourcesByAssetId;
}

- (instancetype)initWithCacheURL:(NSURL *)cacheURL modelIdentifier:(NSString *)modelIdentifier
{
    self = [super init];
    if (self) {
        if (![[NSFileManager defaultManager] createDirectoryAtURL:cacheURL
            withIntermediateDirectories:YES attributes:nil error:NULL]) return nil;
        _cacheURL = cacheURL;
        _modelIdentifier = [modelIdentifier length] > 0 ? [modelIdentifier copy] : @"unknown";
        _workQueue = dispatch_queue_create("com.retrolive.system-photo", DISPATCH_QUEUE_SERIAL);
        _resourcesByAssetId = [NSMutableDictionary dictionary];
    }
    return self;
}

+ (BOOL)isAccessGranted
{
    return [ALAssetsLibrary authorizationStatus] == ALAuthorizationStatusAuthorized;
}

+ (void)requestAccessWithCompletion:(void (^)(BOOL granted))completion
{
    if (!completion) return;
    void (^finish)(BOOL) = ^(BOOL granted) {
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(granted);
        });
    };
    ALAuthorizationStatus status = [ALAssetsLibrary authorizationStatus];
    if (status == ALAuthorizationStatusAuthorized) {
        finish(YES);
        return;
    }
    if (status == ALAuthorizationStatusDenied || status == ALAuthorizationStatusRestricted) {
        finish(NO);
        return;
    }
    __block ALAssetsLibrary *library = [[ALAssetsLibrary alloc] init];
    __block BOOL finished = NO;
    [library enumerateGroupsWithTypes:ALAssetsGroupSavedPhotos usingBlock:^(ALAssetsGroup *group, BOOL *stop) {
        if (finished) return;
        finished = YES;
        if (stop) *stop = YES;
        finish([ALAssetsLibrary authorizationStatus] == ALAuthorizationStatusAuthorized);
        library = nil;
    } failureBlock:^(NSError *error) {
        if (finished) return;
        finished = YES;
        finish(NO);
        library = nil;
    }];
}

- (void)invalidate
{
    self.invalidated = YES;
    // Export may still be waiting for AssetsLibrary. Never block the UI on its callback.
    [RLVSystemPhotoLibrary removeCacheAtURL:self.cacheURL];
}

+ (void)removeCacheAtURL:(NSURL *)cacheURL
{
    if (!cacheURL) return;
    [[NSFileManager defaultManager] removeItemAtURL:cacheURL error:NULL];
}

- (NSArray *)photoSummariesWithError:(NSError **)error
{
    @synchronized (self) {
        if (self.invalidated) return [NSArray array];
        if (_summaries) return _summaries;
        NSArray *records = [self enumerateRecordsWithError:error];
        if (!records || self.invalidated) return [NSArray array];
        NSMutableArray *summaries = [NSMutableArray arrayWithCapacity:[records count]];
        NSMutableDictionary *byId = [NSMutableDictionary dictionaryWithCapacity:[records count]];
        for (NSDictionary *record in records) {
            NSString *assetId = [record objectForKey:@"assetId"];
            if ([assetId length] == 0 || [byId objectForKey:assetId]) continue;
            RLVSystemPhotoSummary *summary = [[RLVSystemPhotoSummary alloc] initWithAssetId:assetId
                createdAt:[record objectForKey:@"createdAt"]];
            [summaries addObject:summary];
            [byId setObject:record forKey:assetId];
        }
        _recordsByAssetId = [byId copy];
        _summaries = [summaries copy];
        return _summaries;
    }
}

- (RLVSystemPhotoResources *)resourcesForPhotoIdentifier:(NSString *)assetId error:(NSError **)error
{
    if ([[NSUUID alloc] initWithUUIDString:assetId] == nil) {
        if (error) *error = RLVSystemPhotoError(3, @"The device photo identifier is not a UUID.");
        return nil;
    }
    if (self.invalidated) return nil;
    [self photoSummariesWithError:NULL];
    NSDictionary *record = nil;
    @synchronized (self) {
        RLVSystemPhotoResources *cached = [_resourcesByAssetId objectForKey:assetId];
        if (self.invalidated) return nil;
        if (cached) return cached;
        record = [_recordsByAssetId objectForKey:assetId];
    }
    if (!record) {
        if (error) *error = RLVSystemPhotoError(4, @"The device photo is not in the Camera Roll.");
        return nil;
    }
    __block RLVSystemPhotoResources *resources = nil;
    __block NSError *workError = nil;
    dispatch_sync(_workQueue, ^{
        if (self.invalidated) return;
        resources = [self materializeResourcesForRecord:record error:&workError];
        if (self.invalidated) {
            resources = nil;
            [RLVSystemPhotoLibrary removeCacheAtURL:self.cacheURL];
        }
    });
    if (resources && !self.invalidated) {
        @synchronized (self) {
            [_resourcesByAssetId setObject:resources forKey:assetId];
        }
        return resources;
    }
    if (error) *error = workError ?: RLVSystemPhotoError(8, @"Unable to prepare the device photo.");
    return nil;
}

- (ALAssetsLibrary *)assetsLibrary
{
    @synchronized (self) {
        if (!_assetsLibrary) _assetsLibrary = [[ALAssetsLibrary alloc] init];
        return _assetsLibrary;
    }
}

- (NSArray *)enumerateRecordsWithError:(NSError **)error
{
    ALAuthorizationStatus status = [ALAssetsLibrary authorizationStatus];
    if (status == ALAuthorizationStatusDenied || status == ALAuthorizationStatusRestricted) {
        if (error) *error = RLVSystemPhotoError(1, @"Photo library access is denied.");
        return nil;
    }
    ALAssetsLibrary *library = self.assetsLibrary;
    __block NSMutableArray *records = [NSMutableArray array];
    __block NSError *failureError = nil;
    __block BOOL finished = NO;
    dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
    [library enumerateGroupsWithTypes:ALAssetsGroupSavedPhotos usingBlock:^(ALAssetsGroup *group, BOOL *stop) {
        if (group && !self.invalidated) {
            [group setAssetsFilter:[ALAssetsFilter allPhotos]];
            [group enumerateAssetsUsingBlock:^(ALAsset *asset, NSUInteger index, BOOL *innerStop) {
                if (self.invalidated) {
                    if (innerStop) *innerStop = YES;
                    return;
                }
                if (!asset) return;
                NSDictionary *record = [self recordForAsset:asset];
                if (record) [records addObject:record];
            }];
            return;
        }
        if (!finished) {
            finished = YES;
            dispatch_semaphore_signal(semaphore);
        }
    } failureBlock:^(NSError *accessError) {
        if (finished) return;
        finished = YES;
        failureError = accessError;
        dispatch_semaphore_signal(semaphore);
    }];
    dispatch_time_t deadline = dispatch_time(DISPATCH_TIME_NOW, (int64_t)(RLVSystemPhotoLibraryTimeout * NSEC_PER_SEC));
    if (dispatch_semaphore_wait(semaphore, deadline) != 0) {
        if (error) *error = RLVSystemPhotoError(2, @"Timed out reading the photo library.");
        return nil;
    }
    if (failureError) {
        if (error) *error = failureError;
        return nil;
    }
    if (self.invalidated) return nil;
    [records sortUsingComparator:^NSComparisonResult(NSDictionary *left, NSDictionary *right) {
        NSComparisonResult dateOrder = [[right objectForKey:@"createdAt"] compare:[left objectForKey:@"createdAt"]];
        if (dateOrder != NSOrderedSame) return dateOrder;
        return [[left objectForKey:@"assetId"] compare:[right objectForKey:@"assetId"]];
    }];
    return records;
}

- (NSDictionary *)recordForAsset:(ALAsset *)asset
{
    id type = [asset valueForProperty:ALAssetPropertyType];
    if (![type isEqual:ALAssetTypePhoto]) return nil;
    id createdAt = [asset valueForProperty:ALAssetPropertyDate];
    if (![createdAt isKindOfClass:[NSDate class]]) return nil;
    ALAssetRepresentation *representation = [asset defaultRepresentation];
    NSURL *assetURL = [representation url];
    if (![assetURL isKindOfClass:[NSURL class]]) {
        id propertyURL = [asset valueForProperty:ALAssetPropertyAssetURL];
        if ([propertyURL isKindOfClass:[NSURL class]]) assetURL = propertyURL;
    }
    if (![assetURL isKindOfClass:[NSURL class]]) return nil;
    NSString *assetId = RLVDerivedAssetIdentifierForSource([assetURL absoluteString]);
    return [NSDictionary dictionaryWithObjectsAndKeys:
        assetId, @"assetId", createdAt, @"createdAt", assetURL, @"assetURL", nil];
}

- (ALAsset *)assetForURL:(NSURL *)assetURL error:(NSError **)error
{
    if (!assetURL) {
        if (error) *error = RLVSystemPhotoError(4, @"The device photo has no source URL.");
        return nil;
    }
    ALAssetsLibrary *library = self.assetsLibrary;
    __block ALAsset *resolved = nil;
    __block BOOL finished = NO;
    dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
    [library assetForURL:assetURL resultBlock:^(ALAsset *asset) {
        resolved = asset;
        if (!finished) {
            finished = YES;
            dispatch_semaphore_signal(semaphore);
        }
    } failureBlock:^(NSError *accessError) {
        if (finished) return;
        finished = YES;
        dispatch_semaphore_signal(semaphore);
    }];
    dispatch_time_t deadline = dispatch_time(DISPATCH_TIME_NOW, (int64_t)(RLVSystemPhotoLibraryTimeout * NSEC_PER_SEC));
    if (dispatch_semaphore_wait(semaphore, deadline) != 0) {
        if (error) *error = RLVSystemPhotoError(9, @"Timed out reading the device photo.");
        return nil;
    }
    if (!resolved) {
        if (error) *error = RLVSystemPhotoError(4, @"The device photo is no longer in the Camera Roll.");
        return nil;
    }
    return resolved;
}

- (RLVSystemPhotoResources *)materializeResourcesForRecord:(NSDictionary *)record error:(NSError **)error
{
    NSString *assetId = [record objectForKey:@"assetId"];
    @synchronized (self) {
        RLVSystemPhotoResources *cached = [_resourcesByAssetId objectForKey:assetId];
        if (cached) return cached;
    }
    NSURL *directoryURL = [self.cacheURL URLByAppendingPathComponent:assetId isDirectory:YES];
    NSURL *manifestURL = [directoryURL URLByAppendingPathComponent:@"manifest.json"];
    NSURL *photoURL = [directoryURL URLByAppendingPathComponent:@"photo.jpg"];
    NSURL *thumbnailURL = [directoryURL URLByAppendingPathComponent:@"thumbnail.jpg"];
    NSFileManager *manager = [NSFileManager defaultManager];
    if ([manager fileExistsAtPath:[manifestURL path]] &&
        [manager fileExistsAtPath:[photoURL path]] &&
        [manager fileExistsAtPath:[thumbnailURL path]]) {
        return [[RLVSystemPhotoResources alloc] initWithManifestURL:manifestURL
            photoURL:photoURL thumbnailURL:thumbnailURL];
    }
    [manager removeItemAtURL:directoryURL error:NULL];
    NSError *localError = nil;
    // Only the session initializer may create the parent. A late worker cannot
    // recreate the cache once stop has unlinked the session directory.
    if (![manager createDirectoryAtURL:directoryURL withIntermediateDirectories:NO attributes:nil error:&localError]) {
        if (error) *error = localError;
        return nil;
    }
    void (^cleanup)(void) = ^{
        [manager removeItemAtURL:directoryURL error:NULL];
    };
    ALAsset *asset = [self assetForURL:[record objectForKey:@"assetURL"] error:&localError];
    if (self.invalidated || !asset) {
        cleanup();
        if (error) *error = localError;
        return nil;
    }
    ALAssetRepresentation *representation = [asset defaultRepresentation];
    if (!representation) {
        cleanup();
        if (error) *error = RLVSystemPhotoError(4, @"The device photo has no default representation.");
        return nil;
    }
    NSURL *originalURL = [directoryURL URLByAppendingPathComponent:@"original.tmp"];
    if (!RLVWriteRepresentationToFile(representation, originalURL, ^BOOL{ return self.invalidated; }, &localError)) {
        cleanup();
        if (error) *error = localError;
        return nil;
    }
    BOOL isJPEG = [RLVImageTypeForURL(originalURL) isEqualToString:@"public.jpeg"];
    if (isJPEG) {
        if (![manager moveItemAtURL:originalURL toURL:photoURL error:&localError]) {
            cleanup();
            if (error) *error = localError;
            return nil;
        }
    } else {
        BOOL converted = RLVConvertImageToJPEG(originalURL, photoURL);
        [manager removeItemAtURL:originalURL error:NULL];
        if (!converted) {
            cleanup();
            if (error) *error = RLVSystemPhotoError(10, @"Unable to convert the device photo to JPEG.");
            return nil;
        }
    }
    NSDictionary *properties = RLVImagePropertiesForURL(photoURL);
    NSUInteger width = [[properties objectForKey:(id)kCGImagePropertyPixelWidth] unsignedIntegerValue];
    NSUInteger height = [[properties objectForKey:(id)kCGImagePropertyPixelHeight] unsignedIntegerValue];
    NSInteger orientation = isJPEG
        ? [[properties objectForKey:(id)kCGImagePropertyOrientation] integerValue] : 1;
    if (orientation < 1 || orientation > 8) orientation = 1;
    if (width == 0 || height == 0) {
        cleanup();
        if (error) *error = RLVSystemPhotoError(10, @"The exported device photo has invalid dimensions.");
        return nil;
    }
    if (!RLVWriteJPEGThumbnail(photoURL, thumbnailURL,
            RLVSystemPhotoThumbnailMaxPixelSize, RLVSystemPhotoThumbnailJPEGQuality)) {
        cleanup();
        if (error) *error = RLVSystemPhotoError(11, @"Unable to generate a device photo thumbnail.");
        return nil;
    }
    unsigned long long photoLength = RLVFileSize(photoURL);
    unsigned long long thumbnailLength = RLVFileSize(thumbnailURL);
    NSString *photoHash = photoLength > 0 ? RLVSHA256OfFile(photoURL) : nil;
    NSString *thumbnailHash = thumbnailLength > 0 ? RLVSHA256OfFile(thumbnailURL) : nil;
    if (!photoHash || !thumbnailHash) {
        cleanup();
        if (error) *error = RLVSystemPhotoError(12, @"Unable to hash the exported device photo.");
        return nil;
    }
    NSDictionary *photoResource = [NSDictionary dictionaryWithObjectsAndKeys:
        [NSNumber numberWithUnsignedInteger:width], @"width",
        [NSNumber numberWithUnsignedInteger:height], @"height",
        [NSNumber numberWithUnsignedLongLong:photoLength], @"byteLength",
        photoHash, @"sha256", nil];
    NSDictionary *thumbnailResource = [NSDictionary dictionaryWithObjectsAndKeys:
        [NSNumber numberWithUnsignedLongLong:thumbnailLength], @"byteLength",
        thumbnailHash, @"sha256", nil];
    NSDictionary *manifest = [NSDictionary dictionaryWithObjectsAndKeys:
        [NSNumber numberWithInteger:1], @"schemaVersion",
        assetId, @"assetId",
        [RLVManifest ISO8601StringFromDate:[record objectForKey:@"createdAt"]], @"createdAt",
        [NSNumber numberWithInteger:orientation], @"orientation",
        @"original", @"aspectRatio",
        self.modelIdentifier, @"deviceModelIdentifier",
        photoResource, @"photo",
        thumbnailResource, @"thumbnail", nil];
    if (![RLVManifest validateManifest:manifest creationDate:NULL]) {
        cleanup();
        if (error) *error = RLVSystemPhotoError(13, @"The generated device photo Manifest is invalid.");
        return nil;
    }
    NSData *manifestData = [RLVManifest JSONDataForManifest:manifest error:&localError];
    if (!manifestData || ![manifestData writeToURL:manifestURL options:NSDataWritingAtomic error:&localError]) {
        cleanup();
        if (error) *error = localError ?: RLVSystemPhotoError(13, @"Unable to write the device photo Manifest.");
        return nil;
    }
    return [[RLVSystemPhotoResources alloc] initWithManifestURL:manifestURL
        photoURL:photoURL thumbnailURL:thumbnailURL];
}

@end

#pragma clang diagnostic pop