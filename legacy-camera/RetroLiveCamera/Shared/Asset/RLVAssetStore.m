#import "RLVAssetStore.h"
#import "RLVFrameSelection.h"
#import "RLVManifest.h"
#import <ImageIO/ImageIO.h>

NSString * const RLVAssetStoreDidChangeNotification = @"RLVAssetStoreDidChangeNotification";
NSString * const RLVAssetStoreErrorDomain = @"com.retrolive.asset-store";
static void *RLVAssetStoreFileQueueKey = &RLVAssetStoreFileQueueKey;

static unsigned long long RLVDirectoryRegularFileBytes(NSString *rootPath)
{
    if ([rootPath length] == 0) return 0;
    NSFileManager *manager = [NSFileManager defaultManager];
    unsigned long long total = 0;
    NSDirectoryEnumerator *enumerator = [manager enumeratorAtPath:rootPath];
    NSString *relativePath = nil;
    while ((relativePath = [enumerator nextObject]) != nil) {
        NSDictionary *attributes = [enumerator fileAttributes];
        if (![attributes isKindOfClass:[NSDictionary class]]) continue;
        if (![[attributes objectForKey:NSFileType] isEqualToString:NSFileTypeRegular]) continue;
        total += [[attributes objectForKey:NSFileSize] unsignedLongLongValue];
    }
    return total;
}

static BOOL RLVVerifyResource(NSDictionary *resource, NSURL *url, BOOL verifyHash)
{
    NSDictionary *attributes = [[NSFileManager defaultManager] attributesOfItemAtPath:[url path] error:NULL];
    if (![[attributes objectForKey:NSFileType] isEqualToString:NSFileTypeRegular] ||
        [[attributes objectForKey:NSFileSize] unsignedLongLongValue] != [[resource objectForKey:@"byteLength"] unsignedLongLongValue]) return NO;
    if (!verifyHash) return YES;
    NSData *data = [NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:NULL];
    return data != nil && [[resource objectForKey:@"sha256"] isEqualToString:[RLVManifest SHA256ForData:data]];
}

@interface RLVAssetStore () {
    dispatch_queue_t _fileQueue;
}
@property (nonatomic, strong, readwrite) NSURL *rootURL;
@property (nonatomic, strong, readwrite) NSURL *assetsURL;
@property (nonatomic, strong, readwrite) NSURL *temporaryURL;
@property (nonatomic, strong) NSArray *cachedAssets;
- (NSArray *)cachedAssetsLoadingFromDiskIfNeeded:(NSError **)error;
- (NSArray *)loadAssetsFromDisk:(NSError **)error;
- (RLVAsset *)loadAssetAtURL:(NSURL *)url verifyHashes:(BOOL)verifyHashes error:(NSError **)error;
- (NSData *)thumbnailDataForPhotoData:(NSData *)photoData
                         maxPixelSize:(NSUInteger)maxPixelSize;
@end

@implementation RLVAssetStore

+ (RLVAssetStore *)sharedStore
{
    static RLVAssetStore *store = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSArray *documents = [[NSFileManager defaultManager] URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask];
        store = [[RLVAssetStore alloc] initWithDocumentsURL:[documents lastObject]];
    });
    return store;
}

- (id)initWithDocumentsURL:(NSURL *)documentsURL
{
    self = [super init];
    if (self) {
        _fileQueue = dispatch_queue_create("com.retrolive.asset-store", DISPATCH_QUEUE_SERIAL);
        dispatch_queue_set_specific(_fileQueue, RLVAssetStoreFileQueueKey, (__bridge void *)self, NULL);
        _rootURL = [documentsURL URLByAppendingPathComponent:@"RetroLive" isDirectory:YES];
        _assetsURL = [_rootURL URLByAppendingPathComponent:@"Assets" isDirectory:YES];
        _temporaryURL = [_rootURL URLByAppendingPathComponent:@"Temporary" isDirectory:YES];
        [self ensureDirectories];
        dispatch_async(_fileQueue, ^{ [self recoverIncompleteAssets]; });
    }
    return self;
}

- (void)createAssetWithPhotoData:(NSData *)photoData
                       motionURL:(NSURL *)motionURL
                           event:(RLVCaptureEvent *)event
                    capabilities:(RLVDeviceCapabilities *)capabilities
                      completion:(void (^)(RLVAsset *asset, NSError *error))completion
{
    RLVPerfMark(event, @"save_enqueued");
    dispatch_async(_fileQueue, ^{
        RLVPerfMark(event, @"save_started");
        NSError *error = nil;
        RLVAsset *asset = nil;
        CGImageSourceRef imageSource = photoData ? CGImageSourceCreateWithData((__bridge CFDataRef)photoData, NULL) : NULL;
        NSDictionary *imageProperties = imageSource ? (__bridge_transfer NSDictionary *)CGImageSourceCopyPropertiesAtIndex(imageSource, 0, NULL) : nil;
        NSUInteger width = [[imageProperties objectForKey:(id)kCGImagePropertyPixelWidth] unsignedIntegerValue];
        NSUInteger height = [[imageProperties objectForKey:(id)kCGImagePropertyPixelHeight] unsignedIntegerValue];
        if (imageSource) CFRelease(imageSource);
        if (width == 0 || height == 0) {
            error = [self errorWithCode:1 description:NSLocalizedString(@"asset.error.invalid_jpeg", nil)];
        }

        NSUUID *eventUUID = [[NSUUID alloc] initWithUUIDString:event.assetId];
        if (error == nil && (eventUUID == nil || ![[eventUUID UUIDString] isEqualToString:event.assetId])) {
            error = [self errorWithCode:4 description:NSLocalizedString(@"asset.error.uuid_required", nil)];
        }

        NSURL *stagingURL = error == nil ? [self.temporaryURL URLByAppendingPathComponent:event.assetId isDirectory:YES] : nil;
        NSURL *finalURL = error == nil ? [self.assetsURL URLByAppendingPathComponent:event.assetId isDirectory:YES] : nil;
        NSFileManager *manager = [NSFileManager defaultManager];
        if (error == nil && ([manager fileExistsAtPath:[stagingURL path]] || [manager fileExistsAtPath:[finalURL path]])) {
            error = [self errorWithCode:2 description:NSLocalizedString(@"asset.error.already_exists", nil)];
        }
        BOOL createdStaging = error == nil && [manager createDirectoryAtURL:stagingURL withIntermediateDirectories:NO attributes:nil error:&error];

        NSURL *photoURL = [stagingURL URLByAppendingPathComponent:@"photo.jpg"];
        if (error == nil && ![photoData writeToURL:photoURL options:NSDataWritingAtomic error:&error]) {
            // error populated by NSData
        }
        RLVPerfMark(event, @"thumbnail_generation_started");
        NSData *thumbnailData = error == nil ? [self thumbnailDataForPhotoData:photoData maxPixelSize:320] : nil;
        RLVPerfMark(event, @"thumbnail_generation_finished");
        NSURL *thumbnailURL = [stagingURL URLByAppendingPathComponent:@"thumbnail.jpg"];
        if (thumbnailData && ![thumbnailData writeToURL:thumbnailURL options:NSDataWritingAtomic error:&error]) {
            // A generated thumbnail is part of the transaction once written.
        }
        NSData *motionData = motionURL && error == nil ? [NSData dataWithContentsOfURL:motionURL options:NSDataReadingMappedIfSafe error:&error] : nil;
        NSURL *stagedMotionURL = [stagingURL URLByAppendingPathComponent:@"motion.mov"];
        if (motionData && error == nil && ![motionData writeToURL:stagedMotionURL options:NSDataWritingAtomic error:&error]) {
            // error populated by NSData
        }
        NSDictionary *manifest = error == nil ? [RLVManifest manifestForEvent:event
                                                                     photoData:photoData
                                                                    motionData:motionData
                                                                 thumbnailData:thumbnailData
                                                                         width:width
                                                                        height:height
                                                                  capabilities:capabilities] : nil;
        if (error == nil && !manifest) {
            error = [self errorWithCode:3 description:NSLocalizedString(@"asset.error.validation_failed", nil)];
        }
        NSData *manifestData = manifest ? [RLVManifest JSONDataForManifest:manifest error:&error] : nil;
        NSURL *manifestURL = [stagingURL URLByAppendingPathComponent:@"manifest.json"];
        if (error == nil && ![manifestData writeToURL:manifestURL options:NSDataWritingAtomic error:&error]) {
            // error populated by NSData
        }
        RLVPerfMark(event, @"precommit_validation_started");
        if (error == nil) {
            asset = [self loadAssetAtURL:stagingURL verifyHashes:YES error:&error];
        }
        RLVPerfMark(event, @"precommit_validation_finished");
        if (asset && [manager moveItemAtURL:stagingURL toURL:finalURL error:&error]) {
            RLVPerfMark(event, @"asset_committed");
            asset.photoURL = [finalURL URLByAppendingPathComponent:@"photo.jpg"];
            asset.manifestURL = [finalURL URLByAppendingPathComponent:@"manifest.json"];
            if (asset.motionURL) asset.motionURL = [finalURL URLByAppendingPathComponent:@"motion.mov"];
            if (asset.thumbnailURL) asset.thumbnailURL = [finalURL URLByAppendingPathComponent:@"thumbnail.jpg"];
        } else {
            asset = nil;
        }
        if (asset && self.cachedAssets) {
            NSMutableArray *updatedAssets = [self.cachedAssets mutableCopy];
            [updatedAssets addObject:asset];
            [updatedAssets sortUsingComparator:^NSComparisonResult(RLVAsset *first, RLVAsset *second) {
                return [second.createdAt compare:first.createdAt];
            }];
            self.cachedAssets = [NSArray arrayWithArray:updatedAssets];
        }
        if (error != nil && createdStaging) {
            [manager removeItemAtURL:stagingURL error:NULL];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (asset) {
                [[NSNotificationCenter defaultCenter] postNotificationName:RLVAssetStoreDidChangeNotification object:self];
            }
            if (completion) completion(asset, error);
        });
    });
}

- (void)updateAsset:(RLVAsset *)asset
      withPhotoData:(NSData *)photoData
         motionData:(NSData *)motionData
         completion:(void (^)(RLVAsset *, NSError *))completion
{
    dispatch_async(_fileQueue, ^{
        NSError *error = nil;
        RLVAsset *updatedAsset = nil;
        NSFileManager *manager = [NSFileManager defaultManager];
        NSURL *directory = [self committedDirectoryForAsset:asset];
        NSURL *manifestURL = directory ? [directory URLByAppendingPathComponent:@"manifest.json"] : nil;
        NSData *manifestData = manifestURL ? [NSData dataWithContentsOfURL:manifestURL options:0 error:&error] : nil;
        id parsedManifest = manifestData
            ? [NSJSONSerialization JSONObjectWithData:manifestData options:0 error:&error] : nil;
        NSMutableDictionary *manifest = [parsedManifest isKindOfClass:[NSDictionary class]]
            ? [parsedManifest mutableCopy] : nil;
        id manifestAssetId = [manifest objectForKey:@"assetId"];
        id manifestThumbnail = [manifest objectForKey:@"thumbnail"];
        BOOL hasThumbnail = manifestThumbnail != nil && manifestThumbnail != (id)[NSNull null];
        id manifestMotion = [manifest objectForKey:@"motion"];
        BOOL hasMotion = manifestMotion != nil && [manifestMotion isKindOfClass:[NSDictionary class]];
        BOOL malformedMotion = manifestMotion != nil && manifestMotion != (id)[NSNull null] && !hasMotion;
        if (error == nil && (!directory || !photoData || !manifest ||
                             ![manifestAssetId isKindOfClass:[NSString class]] ||
                             ![manifestAssetId isEqualToString:asset.assetId])) {
            error = [self errorWithCode:4 description:NSLocalizedString(@"asset.error.outside_store", nil)];
        } else if (error == nil &&
                   (![[manifest objectForKey:@"photo"] isKindOfClass:[NSDictionary class]] ||
                    (hasThumbnail && ![manifestThumbnail isKindOfClass:[NSDictionary class]]) ||
                    malformedMotion)) {
            error = [self errorWithCode:3 description:NSLocalizedString(@"asset.error.validation_failed", nil)];
        }
        if (error == nil && ((hasMotion && !motionData) || (!hasMotion && motionData))) {
            error = [self errorWithCode:3 description:NSLocalizedString(@"asset.error.validation_failed", nil)];
        }
        CGImageSourceRef imageSource = error == nil ? CGImageSourceCreateWithData((__bridge CFDataRef)photoData, NULL) : NULL;
        if (error == nil && !imageSource) {
            error = [self errorWithCode:1 description:NSLocalizedString(@"asset.error.invalid_jpeg", nil)];
        }
        if (imageSource) CFRelease(imageSource);
        NSData *thumbnailData = error == nil ? [self thumbnailDataForPhotoData:photoData maxPixelSize:320] : nil;
        if (error == nil && !thumbnailData) {
            error = [self errorWithCode:1 description:NSLocalizedString(@"asset.error.invalid_jpeg", nil)];
        }

        NSURL *stagingURL = error == nil
            ? [self.temporaryURL URLByAppendingPathComponent:asset.assetId isDirectory:YES] : nil;
        if (stagingURL) [manager removeItemAtURL:stagingURL error:NULL];
        BOOL createdStaging = error == nil &&
            [manager createDirectoryAtURL:stagingURL withIntermediateDirectories:NO attributes:nil error:&error];
        NSURL *photoURL = [stagingURL URLByAppendingPathComponent:@"photo.jpg"];
        if (error == nil && !createdStaging) {
            error = [self errorWithCode:4 description:NSLocalizedString(@"asset.filter.failed", nil)];
        }
        if (error == nil && ![photoData writeToURL:photoURL options:NSDataWritingAtomic error:&error]) {
            // error populated by NSData
        }
        NSURL *thumbnailURL = [stagingURL URLByAppendingPathComponent:@"thumbnail.jpg"];
        if (error == nil && ![thumbnailData writeToURL:thumbnailURL options:NSDataWritingAtomic error:&error]) {
            // error populated by NSData
        }
        if (error == nil && hasMotion) {
            NSURL *motionURL = [stagingURL URLByAppendingPathComponent:@"motion.mov"];
            if (![motionData writeToURL:motionURL options:NSDataWritingAtomic error:&error]) {
                // error populated by NSData
            }
        }
        if (error == nil) {
            NSURL *captionURL = [directory URLByAppendingPathComponent:@"caption.txt"];
            if ([manager fileExistsAtPath:[captionURL path]]) {
                NSError *captionError = nil;
                if (![manager copyItemAtURL:captionURL
                                      toURL:[stagingURL URLByAppendingPathComponent:@"caption.txt"]
                                      error:&captionError]) {
                    error = captionError ?: [self errorWithCode:3
                        description:NSLocalizedString(@"asset.filter.failed", nil)];
                }
            }
        }

        if (error == nil) {
            NSMutableDictionary *updatedManifest = [manifest mutableCopy];
            NSMutableDictionary *photo = [[manifest objectForKey:@"photo"] mutableCopy];
            [photo setObject:@([photoData length]) forKey:@"byteLength"];
            [photo setObject:[RLVManifest SHA256ForData:photoData] forKey:@"sha256"];
            [updatedManifest setObject:photo forKey:@"photo"];

            NSMutableDictionary *thumbnail = hasThumbnail
                ? [manifestThumbnail mutableCopy] : [NSMutableDictionary dictionary];
            [thumbnail setObject:@([thumbnailData length]) forKey:@"byteLength"];
            [thumbnail setObject:[RLVManifest SHA256ForData:thumbnailData] forKey:@"sha256"];
            [updatedManifest setObject:thumbnail forKey:@"thumbnail"];

            if (hasMotion) {
                NSMutableDictionary *motion = [[manifest objectForKey:@"motion"] mutableCopy];
                [motion setObject:@([motionData length]) forKey:@"byteLength"];
                [motion setObject:[RLVManifest SHA256ForData:motionData] forKey:@"sha256"];
                [updatedManifest setObject:motion forKey:@"motion"];
            }
            NSData *updatedManifestData = [RLVManifest JSONDataForManifest:updatedManifest error:&error];
            NSURL *outputManifestURL = [stagingURL URLByAppendingPathComponent:@"manifest.json"];
            if (updatedManifestData && ![updatedManifestData writeToURL:outputManifestURL
                                                               options:NSDataWritingAtomic error:&error]) {
                // error populated by NSData
            }
        }
        if (error == nil) {
            updatedAsset = [self loadAssetAtURL:stagingURL verifyHashes:YES error:&error];
        }
        NSURL *finalURL = directory;
        NSURL *backupURL = error == nil
            ? [self.temporaryURL URLByAppendingPathComponent:
                [NSString stringWithFormat:@"backup.%@", asset.assetId] isDirectory:YES] : nil;
        if (error == nil && updatedAsset) {
            [manager removeItemAtURL:backupURL error:NULL];
            if (![manager moveItemAtURL:finalURL toURL:backupURL error:&error]) {
                updatedAsset = nil;
            } else if (![manager moveItemAtURL:stagingURL toURL:finalURL error:&error]) {
                [manager moveItemAtURL:backupURL toURL:finalURL error:NULL];
                updatedAsset = nil;
            } else {
                RLVAsset *reloaded = [self loadAssetAtURL:finalURL verifyHashes:NO error:&error];
                if (reloaded) {
                    updatedAsset = reloaded;
                    [manager removeItemAtURL:backupURL error:NULL];
                    self.cachedAssets = nil;
                } else {
                    // Keep the previous directory reachable if reading back
                    // the committed replacement fails.
                    [manager removeItemAtURL:finalURL error:NULL];
                    [manager moveItemAtURL:backupURL toURL:finalURL error:NULL];
                    updatedAsset = nil;
                }
            }
        } else {
            updatedAsset = nil;
        }
        if (createdStaging && [manager fileExistsAtPath:[stagingURL path]]) {
            [manager removeItemAtURL:stagingURL error:NULL];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (updatedAsset) {
                [[NSNotificationCenter defaultCenter] postNotificationName:RLVAssetStoreDidChangeNotification object:self];
            }
            if (completion) completion(updatedAsset, error);
        });
    });
}

- (void)importAssetFromDirectoryURL:(NSURL *)directoryURL
                         completion:(void (^)(RLVAsset *asset, NSError *error))completion
{
    dispatch_async(_fileQueue, ^{
        NSError *error = nil;
        RLVAsset *asset = nil;
        NSFileManager *manager = [NSFileManager defaultManager];
        NSString *assetId = [directoryURL lastPathComponent];
        NSString *sourcePath = [[directoryURL path] stringByStandardizingPath];
        NSString *rootPath = [self.rootURL.path stringByStandardizingPath];
        BOOL isDirectory = NO;
        NSUUID *uuid = [[NSUUID alloc] initWithUUIDString:assetId ?: @""];
        BOOL sourceInsideStore = sourcePath && rootPath &&
            ([sourcePath isEqualToString:rootPath] ||
             [sourcePath hasPrefix:[rootPath stringByAppendingString:@"/"]]);
        BOOL validSource = [directoryURL isFileURL] && sourcePath &&
            [manager fileExistsAtPath:sourcePath isDirectory:&isDirectory] && isDirectory &&
            uuid != nil && [[uuid UUIDString] isEqualToString:assetId] && !sourceInsideStore;
        NSURL *stagingURL = [self.temporaryURL URLByAppendingPathComponent:assetId ?: @"" isDirectory:YES];
        NSURL *finalURL = [self.assetsURL URLByAppendingPathComponent:assetId ?: @"" isDirectory:YES];
        NSDictionary *manifest = nil;
        if (!validSource) {
            error = [self errorWithCode:4 description:NSLocalizedString(@"asset.error.outside_store", nil)];
        } else if ([manager fileExistsAtPath:[finalURL path]]) {
            error = [self errorWithCode:2 description:NSLocalizedString(@"asset.error.already_exists", nil)];
        } else {
            NSData *manifestData = [NSData dataWithContentsOfURL:
                [directoryURL URLByAppendingPathComponent:@"manifest.json"] options:0 error:NULL];
            id parsed = manifestData
                ? [NSJSONSerialization JSONObjectWithData:manifestData options:0 error:NULL] : nil;
            BOOL validManifest = [parsed isKindOfClass:[NSDictionary class]] &&
                [RLVManifest validateManifest:parsed creationDate:NULL] &&
                [[(NSDictionary *)parsed objectForKey:@"assetId"] isEqualToString:assetId];
            if (!validManifest) {
                error = [self errorWithCode:3 description:NSLocalizedString(@"asset.error.validation_failed", nil)];
            } else {
                manifest = parsed;
                NSMutableArray *expectedNames = [NSMutableArray arrayWithObjects:@"manifest.json", @"photo.jpg", nil];
                id motion = [manifest objectForKey:@"motion"];
                if (motion && motion != [NSNull null]) [expectedNames addObject:@"motion.mov"];
                id thumbnail = [manifest objectForKey:@"thumbnail"];
                if (thumbnail && thumbnail != [NSNull null]) [expectedNames addObject:@"thumbnail.jpg"];
                NSArray *actualNames = [manager contentsOfDirectoryAtPath:sourcePath error:NULL];
                NSArray *sortedActual = [actualNames sortedArrayUsingSelector:@selector(compare:)];
                NSArray *sortedExpected = [expectedNames sortedArrayUsingSelector:@selector(compare:)];
                if (!actualNames || ![sortedActual isEqualToArray:sortedExpected]) {
                    error = [self errorWithCode:3 description:NSLocalizedString(@"asset.error.validation_failed", nil)];
                }
            }
        }

        if (error == nil) {
            if ([manager fileExistsAtPath:[stagingURL path]]) [manager removeItemAtURL:stagingURL error:NULL];
            if (![manager moveItemAtURL:directoryURL toURL:stagingURL error:&error]) {
                error = error ?: [self errorWithCode:3
                    description:NSLocalizedString(@"asset.error.validation_failed", nil)];
            }
        }
        if (error == nil) {
            asset = [self loadAssetAtURL:stagingURL verifyHashes:YES error:&error];
            if (!asset) {
                if (!error) error = [self errorWithCode:3
                    description:NSLocalizedString(@"asset.error.validation_failed", nil)];
            } else {
                CGImageSourceRef source = CGImageSourceCreateWithURL(
                    (__bridge CFURLRef)[stagingURL URLByAppendingPathComponent:@"photo.jpg"], NULL);
                NSDictionary *properties = source
                    ? (__bridge_transfer NSDictionary *)CGImageSourceCopyPropertiesAtIndex(source, 0, NULL) : nil;
                if (source) CFRelease(source);
                NSUInteger width = [[properties objectForKey:(id)kCGImagePropertyPixelWidth] unsignedIntegerValue];
                NSUInteger height = [[properties objectForKey:(id)kCGImagePropertyPixelHeight] unsignedIntegerValue];
                if (width == 0 || height == 0 || width != asset.width || height != asset.height) {
                    asset = nil;
                    error = [self errorWithCode:3 description:NSLocalizedString(@"asset.error.validation_failed", nil)];
                }
            }
        }
        if (asset && [manager moveItemAtURL:stagingURL toURL:finalURL error:&error]) {
            asset.photoURL = [finalURL URLByAppendingPathComponent:@"photo.jpg"];
            asset.manifestURL = [finalURL URLByAppendingPathComponent:@"manifest.json"];
            if (asset.motionURL) asset.motionURL = [finalURL URLByAppendingPathComponent:@"motion.mov"];
            if (asset.thumbnailURL) asset.thumbnailURL = [finalURL URLByAppendingPathComponent:@"thumbnail.jpg"];
            if (self.cachedAssets) {
                NSMutableArray *updatedAssets = [self.cachedAssets mutableCopy];
                [updatedAssets addObject:asset];
                [updatedAssets sortUsingComparator:^NSComparisonResult(RLVAsset *first, RLVAsset *second) {
                    return [second.createdAt compare:first.createdAt];
                }];
                self.cachedAssets = [NSArray arrayWithArray:updatedAssets];
            }
        } else {
            if (asset && !error) error = [self errorWithCode:3
                description:NSLocalizedString(@"asset.error.validation_failed", nil)];
            asset = nil;
        }
        if (error != nil && [manager fileExistsAtPath:[stagingURL path]]) {
            [manager removeItemAtURL:stagingURL error:NULL];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (asset) {
                [[NSNotificationCenter defaultCenter] postNotificationName:RLVAssetStoreDidChangeNotification object:self];
            }
            if (completion) completion(asset, error);
        });
    });
}

- (NSArray *)loadAssets:(NSError **)error
{
    __block NSArray *assets = nil;
    __block NSError *loadError = nil;
    void (^loadBlock)(void) = ^{
        assets = [self cachedAssetsLoadingFromDiskIfNeeded:&loadError];
    };
    if (dispatch_get_specific(RLVAssetStoreFileQueueKey) == (__bridge void *)self) {
        loadBlock();
    } else {
        dispatch_sync(_fileQueue, loadBlock);
    }
    if (error) *error = loadError;
    return assets;
}

- (unsigned long long)storageUsageBytes
{
    return RLVDirectoryRegularFileBytes([self.rootURL path]);
}

- (unsigned long long)storageUsageBytesForAsset:(RLVAsset *)asset
{
    NSURL *directory = [self committedDirectoryForAsset:asset];
    if (!directory) return 0;
    return RLVDirectoryRegularFileBytes([directory path]);
}

- (void)loadAssetsWithCompletion:(void (^)(NSArray *assets, NSError *error))completion
{
    dispatch_async(_fileQueue, ^{
        NSError *error = nil;
        NSArray *assets = [self cachedAssetsLoadingFromDiskIfNeeded:&error];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(assets, error);
        });
    });
}

- (NSArray *)cachedAssetsLoadingFromDiskIfNeeded:(NSError **)error
{
    if (self.cachedAssets) return self.cachedAssets;
    NSArray *assets = [self loadAssetsFromDisk:error];
    if (assets) self.cachedAssets = assets;
    return assets;
}

- (NSArray *)loadAssetsFromDisk:(NSError **)error
{
    NSArray *children = [[NSFileManager defaultManager] contentsOfDirectoryAtURL:self.assetsURL
                                                      includingPropertiesForKeys:nil options:0 error:error];
    if (!children) return nil;
    NSMutableArray *assets = [NSMutableArray array];
    for (NSURL *url in children) {
        RLVAsset *asset = [self loadAssetAtURL:url verifyHashes:NO error:NULL];
        if (asset) [assets addObject:asset];
    }
    [assets sortUsingComparator:^NSComparisonResult(RLVAsset *first, RLVAsset *second) {
        return [second.createdAt compare:first.createdAt];
    }];
    return assets;
}

- (RLVAsset *)loadAssetWithIdentifier:(NSString *)assetId error:(NSError **)error
{
    NSUUID *uuid = [[NSUUID alloc] initWithUUIDString:assetId];
    if (!uuid) {
        if (error) *error = [self errorWithCode:4 description:NSLocalizedString(@"asset.error.invalid_id", nil)];
        return nil;
    }
    __block RLVAsset *matchedAsset = nil;
    __block NSError *loadError = nil;
    void (^loadBlock)(void) = ^{
        NSArray *assets = [self cachedAssetsLoadingFromDiskIfNeeded:&loadError];
        for (RLVAsset *asset in assets) {
            if ([asset.assetId isEqualToString:[uuid UUIDString]]) {
                matchedAsset = asset;
                break;
            }
        }
    };
    if (dispatch_get_specific(RLVAssetStoreFileQueueKey) == (__bridge void *)self) loadBlock();
    else dispatch_sync(_fileQueue, loadBlock);
    if (error) *error = loadError;
    return matchedAsset;
}

- (BOOL)deleteAsset:(RLVAsset *)asset error:(NSError **)error
{
    __block BOOL deleted = NO;
    __block NSError *deleteError = nil;
    void (^deleteBlock)(void) = ^{
        NSURL *directory = [self committedDirectoryForAsset:asset];
        if (!directory) {
            deleteError = [self errorWithCode:4 description:NSLocalizedString(@"asset.error.outside_store", nil)];
            return;
        }
        deleted = [[NSFileManager defaultManager] removeItemAtURL:directory error:&deleteError];
        if (deleted) self.cachedAssets = nil;
    };
    if (dispatch_get_specific(RLVAssetStoreFileQueueKey) == (__bridge void *)self) {
        deleteBlock();
    } else {
        dispatch_sync(_fileQueue, deleteBlock);
    }
    if (error) *error = deleteError;
    if (deleted) {
        void (^notifyBlock)(void) = ^{
            [[NSNotificationCenter defaultCenter] postNotificationName:RLVAssetStoreDidChangeNotification object:self];
        };
        if ([NSThread isMainThread]) notifyBlock();
        else dispatch_async(dispatch_get_main_queue(), notifyBlock);
    }
    return deleted;
}

- (NSURL *)committedDirectoryForAsset:(RLVAsset *)asset
{
    NSUUID *uuid = [[NSUUID alloc] initWithUUIDString:asset.assetId];
    NSURL *directory = [asset.photoURL URLByDeletingLastPathComponent];
    NSURL *expectedDirectory = uuid ? [self.assetsURL URLByAppendingPathComponent:[uuid UUIDString] isDirectory:YES] : nil;
    if (!expectedDirectory || ![[directory URLByStandardizingPath] isEqual:[expectedDirectory URLByStandardizingPath]]) return nil;
    return directory;
}

- (NSString *)captionForAsset:(RLVAsset *)asset
{
    return [self captionForAsset:asset error:NULL];
}

- (NSString *)captionForAsset:(RLVAsset *)asset error:(NSError **)error
{
    __block NSString *caption = nil;
    __block NSError *readError = nil;
    void (^readBlock)(void) = ^{
        NSURL *directory = [self committedDirectoryForAsset:asset];
        if (!directory) return;
        NSURL *url = [directory URLByAppendingPathComponent:@"caption.txt"];
        caption = [NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:&readError];
        if ([readError.domain isEqualToString:NSCocoaErrorDomain] &&
            (readError.code == NSFileReadNoSuchFileError || readError.code == NSFileNoSuchFileError)) readError = nil;
    };
    if (dispatch_get_specific(RLVAssetStoreFileQueueKey) == (__bridge void *)self) readBlock();
    else dispatch_sync(_fileQueue, readBlock);
    if (error) *error = readError;
    return caption;
}

- (BOOL)setCaption:(NSString *)caption forAsset:(RLVAsset *)asset error:(NSError **)error
{
    __block BOOL saved = NO;
    __block NSError *saveError = nil;
    void (^saveBlock)(void) = ^{
        NSURL *directory = [self committedDirectoryForAsset:asset];
        if (!directory || ![asset isComplete]) {
            saveError = [self errorWithCode:4 description:NSLocalizedString(@"asset.error.outside_store", nil)];
            return;
        }
        NSURL *url = [directory URLByAppendingPathComponent:@"caption.txt"];
        saved = [(caption ?: @"") writeToURL:url atomically:YES encoding:NSUTF8StringEncoding error:&saveError];
    };
    if (dispatch_get_specific(RLVAssetStoreFileQueueKey) == (__bridge void *)self) saveBlock();
    else dispatch_sync(_fileQueue, saveBlock);
    if (error) *error = saveError;
    return saved;
}

- (BOOL)setStillImageTimeSeconds:(NSTimeInterval)stillTime forAsset:(RLVAsset *)asset error:(NSError **)error
{
    __block BOOL saved = NO;
    __block BOOL changed = NO;
    __block NSTimeInterval normalizedTime = 0.0;
    __block NSError *saveError = nil;
    void (^saveBlock)(void) = ^{
        NSURL *directory = [self committedDirectoryForAsset:asset];
        NSURL *manifestURL = directory ? [directory URLByAppendingPathComponent:@"manifest.json"] : nil;
        NSURL *motionURL = directory ? [directory URLByAppendingPathComponent:@"motion.mov"] : nil;
        NSFileManager *manager = [NSFileManager defaultManager];
        BOOL hasCompleteAsset = directory && [asset isComplete];
        if (!hasCompleteAsset || !motionURL || ![manager fileExistsAtPath:[motionURL path]]) {
            NSString *description = asset && [asset isComplete]
                ? NSLocalizedString(@"asset.error.no_motion", nil)
                : NSLocalizedString(@"asset.error.outside_store", nil);
            saveError = [self errorWithCode:4 description:description];
            return;
        }
        NSData *manifestData = [NSData dataWithContentsOfURL:manifestURL options:0 error:&saveError];
        if (!manifestData) return;
        id manifestObject = [NSJSONSerialization JSONObjectWithData:manifestData options:0 error:&saveError];
        if (![manifestObject isKindOfClass:[NSDictionary class]]) {
            if (saveError == nil) saveError = [self errorWithCode:3 description:NSLocalizedString(@"asset.error.validation_failed", nil)];
            return;
        }
        NSDictionary *manifest = manifestObject;
        NSDictionary *motion = [manifest objectForKey:@"motion"];
        if (![RLVManifest validateManifest:manifest creationDate:NULL] ||
            ![[manifest objectForKey:@"assetId"] isEqualToString:asset.assetId] ||
            ![[manifest objectForKey:@"assetId"] isEqualToString:[directory lastPathComponent]] ||
            ![motion isKindOfClass:[NSDictionary class]]) {
            saveError = [self errorWithCode:3 description:NSLocalizedString(@"asset.error.validation_failed", nil)];
            return;
        }
        NSTimeInterval duration = [[motion objectForKey:@"durationSeconds"] doubleValue];
        normalizedTime = RLVNormalizedStillTime(stillTime, duration);
        NSTimeInterval currentTime = [[motion objectForKey:@"stillImageTimeSeconds"] doubleValue];
        if (normalizedTime == currentTime) {
            asset.stillImageTimeSeconds = normalizedTime;
            saved = YES;
            return;
        }
        NSMutableDictionary *updatedManifest = [manifest mutableCopy];
        NSMutableDictionary *updatedMotion = [motion mutableCopy];
        [updatedMotion setObject:@(normalizedTime) forKey:@"stillImageTimeSeconds"];
        [updatedManifest setObject:updatedMotion forKey:@"motion"];
        if (![RLVManifest validateManifest:updatedManifest creationDate:NULL]) {
            saveError = [self errorWithCode:3 description:NSLocalizedString(@"asset.error.validation_failed", nil)];
            return;
        }
        NSData *updatedData = [RLVManifest JSONDataForManifest:updatedManifest error:&saveError];
        if (!updatedData) return;
        saved = [updatedData writeToURL:manifestURL options:NSDataWritingAtomic error:&saveError];
        if (saved) {
            changed = YES;
            asset.stillImageTimeSeconds = normalizedTime;
            if (self.cachedAssets) {
                for (RLVAsset *cachedAsset in self.cachedAssets) {
                    if ([cachedAsset.assetId isEqualToString:asset.assetId]) {
                        cachedAsset.stillImageTimeSeconds = normalizedTime;
                    }
                }
            }
        }
    };
    if (dispatch_get_specific(RLVAssetStoreFileQueueKey) == (__bridge void *)self) saveBlock();
    else dispatch_sync(_fileQueue, saveBlock);
    if (error) *error = saveError;
    if (saved && changed) {
        void (^notifyBlock)(void) = ^{
            [[NSNotificationCenter defaultCenter] postNotificationName:RLVAssetStoreDidChangeNotification object:self];
        };
        if ([NSThread isMainThread]) notifyBlock();
        else dispatch_async(dispatch_get_main_queue(), notifyBlock);
    }
    return saved;
}

- (BOOL)validateAssetAtURL:(NSURL *)assetURL error:(NSError **)error
{
    return [self loadAssetAtURL:assetURL verifyHashes:YES error:error] != nil;
}

- (void)recoverIncompleteAssets
{
    NSFileManager *manager = [NSFileManager defaultManager];
    NSArray *children = [manager contentsOfDirectoryAtURL:self.temporaryURL
                               includingPropertiesForKeys:nil options:0 error:NULL];
    for (NSURL *url in children) {
        NSString *name = [url lastPathComponent];
        if ([name hasPrefix:@"backup."]) {
            NSString *assetId = [name substringFromIndex:[@"backup." length]];
            NSURL *finalURL = [self.assetsURL URLByAppendingPathComponent:assetId isDirectory:YES];
            // A failed move or unreadable replacement can leave this as the only copy.
            if (![[NSUUID alloc] initWithUUIDString:assetId]) continue;
            if (![manager fileExistsAtPath:[finalURL path]]) {
                [manager moveItemAtURL:url toURL:finalURL error:NULL];
                continue;
            }
            if (![self validateAssetAtURL:finalURL error:NULL]) continue;
        }
        [manager removeItemAtURL:url error:NULL];
    }
}

- (RLVAsset *)loadAssetAtURL:(NSURL *)url verifyHashes:(BOOL)verifyHashes error:(NSError **)error
{
    NSURL *manifestURL = [url URLByAppendingPathComponent:@"manifest.json"];
    NSData *data = [NSData dataWithContentsOfURL:manifestURL options:0 error:error];
    if (!data) return nil;
    NSDictionary *manifest = [NSJSONSerialization JSONObjectWithData:data options:0 error:error];
    if (!manifest) return nil;
    NSDate *createdAt = nil;
    if (![RLVManifest validateManifest:manifest creationDate:&createdAt] ||
        ![[manifest objectForKey:@"assetId"] isEqualToString:[url lastPathComponent]]) {
        if (error) *error = [self errorWithCode:3 description:NSLocalizedString(@"asset.error.validation_failed", nil)];
        return nil;
    }

    NSDictionary *photo = [manifest objectForKey:@"photo"];
    NSDictionary *motion = [manifest objectForKey:@"motion"];
    if ((id)motion == [NSNull null]) motion = nil;
    NSDictionary *thumbnail = [manifest objectForKey:@"thumbnail"];
    if ((id)thumbnail == [NSNull null]) thumbnail = nil;

    NSURL *photoURL = [url URLByAppendingPathComponent:@"photo.jpg"];
    NSURL *motionURL = motion ? [url URLByAppendingPathComponent:@"motion.mov"] : nil;
    NSURL *thumbnailURL = thumbnail ? [url URLByAppendingPathComponent:@"thumbnail.jpg"] : nil;
    if (!RLVVerifyResource(photo, photoURL, verifyHashes) ||
        (motion && !RLVVerifyResource(motion, motionURL, verifyHashes)) ||
        (thumbnail && !RLVVerifyResource(thumbnail, thumbnailURL, verifyHashes))) {
        if (error) *error = [self errorWithCode:3 description:NSLocalizedString(@"asset.error.validation_failed", nil)];
        return nil;
    }

    RLVAsset *asset = [[RLVAsset alloc] init];
    asset.assetId = [manifest objectForKey:@"assetId"];
    asset.createdAt = createdAt;
    asset.photoURL = photoURL;
    asset.thumbnailURL = thumbnailURL;
    asset.photoSHA256 = [photo objectForKey:@"sha256"];
    asset.motionURL = motionURL;
    asset.manifestURL = manifestURL;
    asset.width = [[photo objectForKey:@"width"] unsignedIntegerValue];
    asset.height = [[photo objectForKey:@"height"] unsignedIntegerValue];
    asset.motionWidth = [[motion objectForKey:@"width"] unsignedIntegerValue];
    asset.motionHeight = [[motion objectForKey:@"height"] unsignedIntegerValue];
    asset.motionDurationSeconds = [[motion objectForKey:@"durationSeconds"] doubleValue];
    asset.stillImageTimeSeconds = [[motion objectForKey:@"stillImageTimeSeconds"] doubleValue];
    asset.orientation = [[manifest objectForKey:@"orientation"] integerValue];
    asset.captureDevice = [manifest objectForKey:@"deviceModelIdentifier"];
    asset.aspectRatio = [manifest objectForKey:@"aspectRatio"];
    return asset;
}

- (NSData *)thumbnailDataForPhotoData:(NSData *)photoData
                         maxPixelSize:(NSUInteger)maxPixelSize
{
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)photoData, NULL);
    if (!source) return nil;
    NSDictionary *options = [NSDictionary dictionaryWithObjectsAndKeys:
        [NSNumber numberWithBool:YES], (id)kCGImageSourceCreateThumbnailFromImageAlways,
        [NSNumber numberWithBool:YES], (id)kCGImageSourceCreateThumbnailWithTransform,
        [NSNumber numberWithUnsignedInteger:maxPixelSize], (id)kCGImageSourceThumbnailMaxPixelSize, nil];
    CGImageRef image = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)options);
    CFRelease(source);
    if (!image) return nil;
    NSMutableData *data = [NSMutableData data];
    CGImageDestinationRef destination = CGImageDestinationCreateWithData(
        (__bridge CFMutableDataRef)data,
        CFSTR("public.jpeg"),
        1,
        NULL
    );
    if (!destination) {
        CGImageRelease(image);
        return nil;
    }
    NSDictionary *properties = [NSDictionary dictionaryWithObject:[NSNumber numberWithDouble:0.78]
                                                             forKey:(id)kCGImageDestinationLossyCompressionQuality];
    CGImageDestinationAddImage(destination, image, (__bridge CFDictionaryRef)properties);
    BOOL finalized = CGImageDestinationFinalize(destination);
    CFRelease(destination);
    CGImageRelease(image);
    return finalized ? [NSData dataWithData:data] : nil;
}

- (void)ensureDirectories
{
    NSFileManager *manager = [NSFileManager defaultManager];
    [manager createDirectoryAtURL:self.rootURL withIntermediateDirectories:YES attributes:nil error:NULL];
    [manager createDirectoryAtURL:self.assetsURL withIntermediateDirectories:YES attributes:nil error:NULL];
    [manager createDirectoryAtURL:self.temporaryURL withIntermediateDirectories:YES attributes:nil error:NULL];
}

- (NSError *)errorWithCode:(NSInteger)code description:(NSString *)description
{
    return [NSError errorWithDomain:RLVAssetStoreErrorDomain code:code
                           userInfo:[NSDictionary dictionaryWithObject:description forKey:NSLocalizedDescriptionKey]];
}

@synthesize rootURL = _rootURL;
@synthesize assetsURL = _assetsURL;
@synthesize temporaryURL = _temporaryURL;
@synthesize cachedAssets = _cachedAssets;

@end
