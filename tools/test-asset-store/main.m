#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#import "RLVAssetStore.h"
#import "RLVFrameSelection.h"

static NSData *RLVCreateTestJPEG(void)
{
    unsigned char pixels[16] = {
        255, 0, 0, 255, 0, 255, 0, 255,
        0, 0, 255, 255, 255, 255, 255, 255
    };
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(pixels, 2, 2, 8, 8, space,
        kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGImageRef image = CGBitmapContextCreateImage(context);
    NSMutableData *data = [NSMutableData data];
    CGImageDestinationRef destination = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)data,
        CFSTR("public.jpeg"), 1, NULL);
    CGImageDestinationAddImage(destination, image, NULL);
    BOOL finalized = CGImageDestinationFinalize(destination);
    CFRelease(destination);
    CGImageRelease(image);
    CGContextRelease(context);
    CGColorSpaceRelease(space);
    return finalized ? data : nil;
}

static NSData *RLVCreateUpdatedTestJPEG(void)
{
    unsigned char pixels[16] = {
        255, 255, 0, 255, 255, 0, 255, 255,
        0, 255, 255, 255, 128, 128, 128, 255
    };
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(pixels, 2, 2, 8, 8, space,
        kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGImageRef image = CGBitmapContextCreateImage(context);
    NSMutableData *data = [NSMutableData data];
    CGImageDestinationRef destination = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)data,
        CFSTR("public.jpeg"), 1, NULL);
    CGImageDestinationAddImage(destination, image, NULL);
    BOOL finalized = CGImageDestinationFinalize(destination);
    CFRelease(destination);
    CGImageRelease(image);
    CGContextRelease(context);
    CGColorSpaceRelease(space);
    return finalized ? data : nil;
}

static void RLVWriteTestManifest(RLVAssetStore *store, NSString *assetId, id manifest)
{
    NSURL *directory = [[store assetsURL] URLByAppendingPathComponent:assetId isDirectory:YES];
    [[NSFileManager defaultManager] createDirectoryAtURL:directory
                             withIntermediateDirectories:NO attributes:nil error:NULL];
    NSData *data = [NSJSONSerialization dataWithJSONObject:manifest options:0 error:NULL];
    [data writeToURL:[directory URLByAppendingPathComponent:@"manifest.json"] atomically:YES];
}

static void RLVExpectUpdateRejected(RLVAssetStore *store, NSString *assetId,
                                    id manifest, const char *failureMessage)
{
    RLVWriteTestManifest(store, assetId, manifest);
    RLVAsset *asset = [[RLVAsset alloc] init];
    asset.assetId = assetId;
    asset.photoURL = [[store assetsURL] URLByAppendingPathComponent:assetId isDirectory:YES];
    asset.photoURL = [asset.photoURL URLByAppendingPathComponent:@"photo.jpg"];
    __block BOOL completed = NO;
    __block RLVAsset *result = nil;
    __block NSError *error = nil;
    [store updateAsset:asset withPhotoData:RLVCreateUpdatedTestJPEG() motionData:nil
            completion:^(RLVAsset *updated, NSError *updateError) {
        result = updated;
        error = updateError;
        completed = YES;
    }];
    while (!completed) {
        [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    }
    if (result || !error) {
        fprintf(stderr, "FAIL %s\n", failureMessage);
        exit(1);
    }
}

int main(void)
{
    @autoreleasepool {
        NSString *basePath = [NSTemporaryDirectory() stringByAppendingPathComponent:[[NSUUID UUID] UUIDString]];
        NSURL *documentsURL = [NSURL fileURLWithPath:basePath isDirectory:YES];
        [[NSFileManager defaultManager] createDirectoryAtURL:documentsURL withIntermediateDirectories:YES attributes:nil error:NULL];
        RLVAssetStore *store = [[RLVAssetStore alloc] initWithDocumentsURL:documentsURL];

        __block NSArray *preloadedAssets = nil;
        __block BOOL preloadCompleted = NO;
        __block NSError *preloadError = nil;
        [store loadAssetsWithCompletion:^(NSArray *assets, NSError *error) {
            preloadedAssets = assets;
            preloadError = error;
            preloadCompleted = YES;
        }];
        while (!preloadCompleted) {
            [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
        }
        if (preloadError || [preloadedAssets count] != 0) {
            fprintf(stderr, "FAIL initial asynchronous catalog preload: %s\n", [[preloadError description] UTF8String]);
            return 1;
        }

        RLVCaptureEvent *event = [[RLVCaptureEvent alloc] init];
        event.assetId = [[[NSUUID UUID] UUIDString] uppercaseString];
        event.shutterTimestamp = [NSDate dateWithTimeIntervalSince1970:1786190400.125];
        event.orientation = RLVCaptureOrientationPortrait;
        event.cameraPosition = AVCaptureDevicePositionBack;
        event.flashMode = @"off";
        event.stillImageTimeMeasured = YES;
        event.stillImageTimeSeconds = 1.5;
        event.preRollSeconds = 1.5;
        event.postRollSeconds = 1.5;
        event.motionDurationSeconds = 3.0;
        event.motionWidth = 1280;
        event.motionHeight = 720;
        event.motionFrameRate = 30.0;
        event.motionHasAudio = YES;
        NSURL *motionURL = [documentsURL URLByAppendingPathComponent:@"source-motion.mov"];
        [[@"synthetic-motion-payload" dataUsingEncoding:NSUTF8StringEncoding] writeToURL:motionURL atomically:YES];

        __block RLVAsset *committedAsset = nil;
        __block NSError *commitError = nil;
        __block BOOL completed = NO;
        [store createAssetWithPhotoData:RLVCreateTestJPEG() motionURL:motionURL event:event capabilities:nil completion:^(RLVAsset *asset, NSError *error) {
            committedAsset = asset;
            commitError = error;
            completed = YES;
        }];
        while (!completed) {
            [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
        }
        if (!committedAsset || commitError || ![committedAsset isComplete] || ![committedAsset hasMotion] ||
            !committedAsset.thumbnailURL || ![[NSFileManager defaultManager] fileExistsAtPath:[committedAsset.thumbnailURL path]] ||
            committedAsset.width != 2 || committedAsset.height != 2) {
            fprintf(stderr, "FAIL asset commit: %s\n", [[commitError description] UTF8String]);
            return 1;
        }
        if (![store validateAssetAtURL:[[committedAsset photoURL] URLByDeletingLastPathComponent] error:&commitError]) {
            fprintf(stderr, "FAIL committed validation: %s\n", [[commitError description] UTF8String]);
            return 1;
        }
        NSData *originalPhoto = [NSData dataWithContentsOfURL:committedAsset.photoURL];
        NSMutableData *corruptPhotoBytes = [originalPhoto mutableCopy];
        ((unsigned char *)[corruptPhotoBytes mutableBytes])[0] ^= 1;
        NSURL *committedDirectory = [committedAsset.photoURL URLByDeletingLastPathComponent];
        if (![corruptPhotoBytes writeToURL:committedAsset.photoURL atomically:YES] ||
            [store validateAssetAtURL:committedDirectory error:NULL] ||
            ![originalPhoto writeToURL:committedAsset.photoURL atomically:YES]) {
            fprintf(stderr, "FAIL same-length corruption validation\n");
            return 1;
        }
        NSData *manifestData = [NSData dataWithContentsOfURL:committedAsset.manifestURL];
        NSDictionary *manifest = [NSJSONSerialization JSONObjectWithData:manifestData options:0 error:&commitError];
        NSDictionary *motion = [manifest objectForKey:@"motion"];
        NSDictionary *thumbnail = [manifest objectForKey:@"thumbnail"];
        if ([[motion objectForKey:@"durationSeconds"] doubleValue] != 3.0 ||
            [[motion objectForKey:@"stillImageTimeSeconds"] doubleValue] != 1.5 ||
            ![[manifest objectForKey:@"aspectRatio"] isEqualToString:@"4:3"] ||
            ![[manifest objectForKey:@"createdAt"] isEqualToString:@"2026-08-08T12:00:00.125Z"] ||
            [[thumbnail objectForKey:@"byteLength"] unsignedLongLongValue] == 0) {
            fprintf(stderr, "FAIL motion manifest metadata\n");
            return 1;
        }

        NSTimeInterval maximumStillTime = RLVMaximumStillTime(3.0);
        if (!(maximumStillTime > 0.0 && maximumStillTime < 3.0) ||
            fabs(maximumStillTime - (3.0 - 1.0 / 30.0)) > 1e-9 ||
            RLVMaximumStillTime(0.0) != 0.0 || RLVMaximumStillTime(-1.0) != 0.0 ||
            RLVNormalizedStillTime(-1.0, 3.0) != 0.0 ||
            RLVNormalizedStillTime(0.0, 3.0) != 0.0 ||
            RLVNormalizedStillTime(NAN, 3.0) != 0.0 ||
            RLVNormalizedStillTime(1.25, 3.0) != 1.25 ||
            RLVNormalizedStillTime(3.0, 3.0) != maximumStillTime ||
            RLVNormalizedStillTime(30.0, 3.0) != maximumStillTime ||
            RLVNormalizedStillTime(1.0, 0.0) != 0.0 ||
            !(RLVMaximumStillTime(0.01) > 0.0 && RLVMaximumStillTime(0.01) < 0.01)) {
            fprintf(stderr, "FAIL still-time frame selection normalization\n");
            return 1;
        }
        NSData *originalMotion = [NSData dataWithContentsOfURL:committedAsset.motionURL];
        NSData *originalThumbnail = [NSData dataWithContentsOfURL:committedAsset.thumbnailURL];
        if (![store setStillImageTimeSeconds:2.25 forAsset:committedAsset error:&commitError] ||
            fabs(committedAsset.stillImageTimeSeconds - 2.25) > 1e-9 ||
            ![store validateAssetAtURL:committedDirectory error:&commitError]) {
            fprintf(stderr, "FAIL frame selection persistence: %s\n", [[commitError description] UTF8String]);
            return 1;
        }
        NSData *updatedManifestData = [NSData dataWithContentsOfURL:committedAsset.manifestURL];
        NSDictionary *updatedManifest = [NSJSONSerialization JSONObjectWithData:updatedManifestData options:0 error:&commitError];
        NSMutableDictionary *expectedManifest = [manifest mutableCopy];
        NSMutableDictionary *expectedMotion = [motion mutableCopy];
        [expectedMotion setObject:@(2.25) forKey:@"stillImageTimeSeconds"];
        [expectedManifest setObject:expectedMotion forKey:@"motion"];
        if (![updatedManifest isEqualToDictionary:expectedManifest] ||
            ![[NSData dataWithContentsOfURL:committedAsset.photoURL] isEqualToData:originalPhoto] ||
            ![[NSData dataWithContentsOfURL:committedAsset.motionURL] isEqualToData:originalMotion] ||
            ![[NSData dataWithContentsOfURL:committedAsset.thumbnailURL] isEqualToData:originalThumbnail]) {
            fprintf(stderr, "FAIL frame selection manifest scope or media immutability\n");
            return 1;
        }
        commitError = nil;
        if (![store setStillImageTimeSeconds:99.0 forAsset:committedAsset error:&commitError] ||
            fabs(committedAsset.stillImageTimeSeconds - maximumStillTime) > 1e-6 ||
            ![store validateAssetAtURL:committedDirectory error:&commitError] ||
            ![store setStillImageTimeSeconds:-5.0 forAsset:committedAsset error:&commitError] ||
            committedAsset.stillImageTimeSeconds != 0.0 ||
            ![store validateAssetAtURL:committedDirectory error:&commitError] ||
            ![store setStillImageTimeSeconds:1.25 forAsset:committedAsset error:&commitError] ||
            fabs(committedAsset.stillImageTimeSeconds - 1.25) > 1e-9) {
            fprintf(stderr, "FAIL frame selection clamp validation: %s\n", [[commitError description] UTF8String]);
            return 1;
        }
        unsigned long long expectedUsage = 0;
        NSArray *committedResources = [NSArray arrayWithObjects:
            committedAsset.photoURL, committedAsset.thumbnailURL, committedAsset.motionURL,
            committedAsset.manifestURL, nil];
        for (NSURL *resourceURL in committedResources) {
            NSDictionary *resourceAttributes = [[NSFileManager defaultManager]
                attributesOfItemAtPath:[resourceURL path] error:NULL];
            expectedUsage += [[resourceAttributes objectForKey:NSFileSize] unsignedLongLongValue];
        }
        if (expectedUsage == 0 || [store storageUsageBytes] != expectedUsage) {
            fprintf(stderr, "FAIL storage usage total\n");
            return 1;
        }
        if ([store storageUsageBytesForAsset:committedAsset] != expectedUsage) {
            fprintf(stderr, "FAIL asset storage usage total\n");
            return 1;
        }

        NSData *motionUpdatedPhoto = RLVCreateUpdatedTestJPEG();
        NSData *motionUpdatedData = [@"updated-motion-payload" dataUsingEncoding:NSUTF8StringEncoding];
        __block RLVAsset *motionUpdatedAsset = nil;
        __block NSError *motionUpdateError = nil;
        __block BOOL motionUpdateCompleted = NO;
        [store updateAsset:committedAsset withPhotoData:motionUpdatedPhoto motionData:motionUpdatedData completion:^(RLVAsset *asset, NSError *error) {
            motionUpdatedAsset = asset;
            motionUpdateError = error;
            motionUpdateCompleted = YES;
        }];
        while (!motionUpdateCompleted) {
            [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
        }
        if (!motionUpdatedAsset || motionUpdateError || ![motionUpdatedAsset hasMotion] ||
            fabs(motionUpdatedAsset.stillImageTimeSeconds - 1.25) > 1e-9 ||
            ![[NSData dataWithContentsOfURL:motionUpdatedAsset.photoURL] isEqualToData:motionUpdatedPhoto] ||
            ![[NSData dataWithContentsOfURL:motionUpdatedAsset.motionURL] isEqualToData:motionUpdatedData] ||
            ![store validateAssetAtURL:committedDirectory error:&motionUpdateError]) {
            fprintf(stderr, "FAIL motion asset media update: %s\n", [[motionUpdateError description] UTF8String]);
            return 1;
        }
        NSDictionary *motionUpdatedManifest = [NSJSONSerialization JSONObjectWithData:
            [NSData dataWithContentsOfURL:motionUpdatedAsset.manifestURL] options:0 error:&motionUpdateError];
        NSDictionary *motionUpdatedMetadata = [motionUpdatedManifest objectForKey:@"motion"];
        if (![motionUpdatedManifest isKindOfClass:[NSDictionary class]] ||
            ![[motionUpdatedMetadata objectForKey:@"stillImageTimeSeconds"] isKindOfClass:[NSNumber class]] ||
            fabs([[motionUpdatedMetadata objectForKey:@"stillImageTimeSeconds"] doubleValue] - 1.25) > 1e-9) {
            fprintf(stderr, "FAIL motion asset media update preserves selected frame\n");
            return 1;
        }

        RLVCaptureEvent *photoEvent = [[RLVCaptureEvent alloc] init];
        photoEvent.assetId = [[[NSUUID UUID] UUIDString] uppercaseString];
        photoEvent.shutterTimestamp = [NSDate dateWithTimeIntervalSince1970:1786190401.125];
        photoEvent.orientation = RLVCaptureOrientationLandscapeLeft;
        photoEvent.cameraPosition = AVCaptureDevicePositionFront;
        photoEvent.mirrored = YES;
        photoEvent.flashMode = @"off";
        completed = NO;
        committedAsset = nil;
        commitError = nil;
        [store createAssetWithPhotoData:RLVCreateTestJPEG() motionURL:nil event:photoEvent capabilities:nil completion:^(RLVAsset *asset, NSError *error) {
            committedAsset = asset;
            commitError = error;
            completed = YES;
        }];
        while (!completed) {
            [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
        }
        if (!committedAsset || commitError || [committedAsset hasMotion]) {
            fprintf(stderr, "FAIL photo-only commit: %s\n", [[commitError description] UTF8String]);
            return 1;
        }
        NSData *photoManifestData = [NSData dataWithContentsOfURL:committedAsset.manifestURL];
        NSDictionary *photoManifest = [NSJSONSerialization JSONObjectWithData:photoManifestData options:0 error:&commitError];
        if ([photoManifest objectForKey:@"motion"] != nil || [photoManifest objectForKey:@"capture"] != nil) {
            fprintf(stderr, "FAIL photo-only manifest semantics\n");
            return 1;
        }
        commitError = nil;
        if ([store setStillImageTimeSeconds:0.5 forAsset:committedAsset error:&commitError] || commitError == nil ||
            ![[NSData dataWithContentsOfURL:committedAsset.manifestURL] isEqualToData:photoManifestData]) {
            fprintf(stderr, "FAIL frame selection photo-only boundary\n");
            return 1;
        }
        NSString *caption = @"拍摄说明 • Photo caption";
        NSURL *photoDirectory = [committedAsset.photoURL URLByDeletingLastPathComponent];
        if ([store captionForAsset:committedAsset] != nil ||
            ![store setCaption:caption forAsset:committedAsset error:&commitError] ||
            ![[store captionForAsset:committedAsset] isEqualToString:caption] ||
            ![store validateAssetAtURL:photoDirectory error:&commitError] ||
            ![[NSData dataWithContentsOfURL:committedAsset.manifestURL] isEqualToData:photoManifestData]) {
            fprintf(stderr, "FAIL local caption or media validation\n");
            return 1;
        }

        NSData *updatedPhoto = RLVCreateUpdatedTestJPEG();
        __block RLVAsset *updatedAsset = nil;
        __block NSError *updateError = nil;
        __block BOOL updateCompleted = NO;
        [store updateAsset:committedAsset withPhotoData:updatedPhoto motionData:nil completion:^(RLVAsset *asset, NSError *error) {
            updatedAsset = asset;
            updateError = error;
            updateCompleted = YES;
        }];
        while (!updateCompleted) {
            [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
        }
        BOOL updatePhotoOK = updatedAsset && [[NSData dataWithContentsOfURL:updatedAsset.photoURL] isEqualToData:updatedPhoto];
        BOOL updateValidateOK = updatedAsset && [store validateAssetAtURL:photoDirectory error:&updateError];
        if (!updatedAsset || !updatedAsset.photoSHA256 ||
            [updatedAsset.photoSHA256 isEqualToString:committedAsset.photoSHA256] ||
            updateError || ![updatedAsset isComplete] || [updatedAsset hasMotion] ||
            !updatePhotoOK || !updateValidateOK) {
            fprintf(stderr, "FAIL asset media update: %s photo=%d validate=%d updated=%d complete=%d\n",
                [[updateError description] UTF8String], updatePhotoOK, updateValidateOK,
                updatedAsset != nil, [updatedAsset isComplete]);
            return 1;
        }
        NSDictionary *photoUpdatedManifest = [NSJSONSerialization JSONObjectWithData:
            [NSData dataWithContentsOfURL:updatedAsset.manifestURL] options:0 error:&updateError];
        if (![photoUpdatedManifest isKindOfClass:[NSDictionary class]] ||
            ![[photoUpdatedManifest objectForKey:@"createdAt"] isEqual:[photoManifest objectForKey:@"createdAt"]] ||
            [photoUpdatedManifest objectForKey:@"motion"] != nil ||
            ![[store captionForAsset:updatedAsset] isEqualToString:caption]) {
            fprintf(stderr, "FAIL updated manifest or caption preservation\n");
            return 1;
        }

        NSURL *partial = [[store temporaryURL] URLByAppendingPathComponent:@"PARTIAL" isDirectory:YES];
        [[NSFileManager defaultManager] createDirectoryAtURL:partial withIntermediateDirectories:NO attributes:nil error:NULL];
        [@"partial" writeToURL:[partial URLByAppendingPathComponent:@"photo.jpg"] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        // Simulate a crash after the original directory was moved aside and
        // before the staged directory was moved into place.
        NSURL *backupURL = [[store temporaryURL] URLByAppendingPathComponent:
            [@"backup." stringByAppendingString:photoEvent.assetId] isDirectory:YES];
        if (![[NSFileManager defaultManager] moveItemAtURL:photoDirectory toURL:backupURL error:&commitError]) {
            fprintf(stderr, "FAIL could not stage backup recovery fixture: %s\n", [[commitError description] UTF8String]);
            return 1;
        }
        NSFileManager *manager = [NSFileManager defaultManager];
        if (![manager createDirectoryAtURL:photoDirectory withIntermediateDirectories:NO attributes:nil error:&commitError]) {
            fprintf(stderr, "FAIL could not stage an incomplete replacement\n");
            return 1;
        }
        RLVAssetStore *blockedStore = [[RLVAssetStore alloc] initWithDocumentsURL:documentsURL];
        [blockedStore loadAssets:NULL];
        if (![manager fileExistsAtPath:[backupURL path]] ||
            ![manager removeItemAtURL:photoDirectory error:&commitError]) {
            fprintf(stderr, "FAIL recovery discarded the only valid backup\n");
            return 1;
        }
        RLVAssetStore *restartedStore = [[RLVAssetStore alloc] initWithDocumentsURL:documentsURL];
        // The store now schedules recovery on its serial file queue so startup
        // is not blocked. The first catalog read is ordered after recovery.
        [restartedStore loadAssets:&commitError];
        if (![[NSFileManager defaultManager] fileExistsAtPath:[photoDirectory path]] ||
            [[NSFileManager defaultManager] fileExistsAtPath:[backupURL path]]) {
            fprintf(stderr, "FAIL backup recovery did not restore the original asset directory\n");
            return 1;
        }
        RLVAsset *reopenedPhoto = [restartedStore loadAssetWithIdentifier:photoEvent.assetId error:&commitError];
        RLVAsset *reopenedMotion = [restartedStore loadAssetWithIdentifier:event.assetId error:&commitError];
        if (!reopenedMotion || fabs(reopenedMotion.stillImageTimeSeconds - 1.25) > 1e-9 ||
            ![[restartedStore captionForAsset:reopenedPhoto] isEqualToString:caption] ||
            ![restartedStore setCaption:@"" forAsset:reopenedPhoto error:&commitError] ||
            [[restartedStore captionForAsset:reopenedPhoto] length] != 0) {
            fprintf(stderr, "FAIL caption reload or clear\n");
            return 1;
        }
        if ([[NSFileManager defaultManager] fileExistsAtPath:[partial path]]) {
            fprintf(stderr, "FAIL recovery left partial staging directory\n");
            return 1;
        }

        NSString *corruptId = [[[NSUUID UUID] UUIDString] uppercaseString];
        NSURL *corruptURL = [[store assetsURL] URLByAppendingPathComponent:corruptId isDirectory:YES];
        [[NSFileManager defaultManager] createDirectoryAtURL:corruptURL withIntermediateDirectories:NO attributes:nil error:NULL];
        [RLVCreateTestJPEG() writeToURL:[corruptURL URLByAppendingPathComponent:@"photo.jpg"] atomically:YES];
        NSMutableDictionary *corruptManifest = [photoManifest mutableCopy];
        NSMutableDictionary *corruptPhoto = [[corruptManifest objectForKey:@"photo"] mutableCopy];
        [corruptManifest setObject:corruptId forKey:@"assetId"];
        [corruptPhoto setObject:@"AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" forKey:@"sha256"];
        [corruptManifest setObject:corruptPhoto forKey:@"photo"];
        NSData *corruptData = [NSJSONSerialization dataWithJSONObject:corruptManifest options:0 error:NULL];
        [corruptData writeToURL:[corruptURL URLByAppendingPathComponent:@"manifest.json"] atomically:YES];

        NSString *missingId = [[[NSUUID UUID] UUIDString] uppercaseString];
        NSURL *missingURL = [[store assetsURL] URLByAppendingPathComponent:missingId isDirectory:YES];
        [[NSFileManager defaultManager] createDirectoryAtURL:missingURL withIntermediateDirectories:NO attributes:nil error:NULL];
        [photoManifestData writeToURL:[missingURL URLByAppendingPathComponent:@"manifest.json"] atomically:YES];

        NSArray *cachedAssets = [store loadAssets:&commitError];
        if ([cachedAssets count] != 2) {
            fprintf(stderr, "FAIL verified catalog cache update: %s\n", [[commitError description] UTF8String]);
            return 1;
        }
        NSArray *assets = [restartedStore loadAssets:&commitError];
        if ([assets count] != 2) {
            fprintf(stderr, "FAIL asset reload: %s\n", [[commitError description] UTF8String]);
            return 1;
        }
        RLVAsset *outsideAsset = [[RLVAsset alloc] init];
        outsideAsset.assetId = photoEvent.assetId;
        outsideAsset.photoURL = [documentsURL URLByAppendingPathComponent:@"outside/photo.jpg"];
        commitError = nil;
        if ([store deleteAsset:outsideAsset error:&commitError] || commitError == nil) {
            fprintf(stderr, "FAIL delete escaped managed asset root\n");
            return 1;
        }
        commitError = nil;
        if ([store setCaption:caption forAsset:outsideAsset error:&commitError] || commitError == nil ||
            ![store deleteAsset:committedAsset error:&commitError] ||
            [[NSFileManager defaultManager] fileExistsAtPath:[photoDirectory path]]) {
            fprintf(stderr, "FAIL caption store boundary or deletion\n");
            return 1;
        }

        NSString *badManifestId = [[[NSUUID UUID] UUIDString] uppercaseString];
        NSURL *badManifestDir = [[store assetsURL] URLByAppendingPathComponent:badManifestId isDirectory:YES];
        [[NSFileManager defaultManager] createDirectoryAtURL:badManifestDir withIntermediateDirectories:NO attributes:nil error:NULL];
        [RLVCreateTestJPEG() writeToURL:[badManifestDir URLByAppendingPathComponent:@"photo.jpg"] atomically:YES];
        NSData *arrayManifest = [NSJSONSerialization dataWithJSONObject:@[@"not-a-dictionary"] options:0 error:NULL];
        [arrayManifest writeToURL:[badManifestDir URLByAppendingPathComponent:@"manifest.json"] atomically:YES];
        RLVAsset *badManifestAsset = [[RLVAsset alloc] init];
        badManifestAsset.assetId = badManifestId;
        badManifestAsset.photoURL = [badManifestDir URLByAppendingPathComponent:@"photo.jpg"];
        __block BOOL badManifestDone = NO;
        __block RLVAsset *badManifestResult = nil;
        __block NSError *badManifestError = nil;
        [store updateAsset:badManifestAsset withPhotoData:RLVCreateUpdatedTestJPEG() motionData:nil
                completion:^(RLVAsset *asset, NSError *error) {
            badManifestResult = asset;
            badManifestError = error;
            badManifestDone = YES;
        }];
        while (!badManifestDone) {
            [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
        }
        if (badManifestResult || !badManifestError) {
            fprintf(stderr, "FAIL non-dictionary manifest update was not rejected\n");
            return 1;
        }

        NSString *missingPhotoId = [[[NSUUID UUID] UUIDString] uppercaseString];
        NSURL *missingPhotoDir = [[store assetsURL] URLByAppendingPathComponent:missingPhotoId isDirectory:YES];
        [[NSFileManager defaultManager] createDirectoryAtURL:missingPhotoDir withIntermediateDirectories:NO attributes:nil error:NULL];
        [RLVCreateTestJPEG() writeToURL:[missingPhotoDir URLByAppendingPathComponent:@"photo.jpg"] atomically:YES];
        NSMutableDictionary *missingPhotoManifest = [photoManifest mutableCopy];
        [missingPhotoManifest setObject:missingPhotoId forKey:@"assetId"];
        [missingPhotoManifest removeObjectForKey:@"photo"];
        NSData *missingPhotoData = [NSJSONSerialization dataWithJSONObject:missingPhotoManifest options:0 error:NULL];
        [missingPhotoData writeToURL:[missingPhotoDir URLByAppendingPathComponent:@"manifest.json"] atomically:YES];
        RLVAsset *missingPhotoAsset = [[RLVAsset alloc] init];
        missingPhotoAsset.assetId = missingPhotoId;
        missingPhotoAsset.photoURL = [missingPhotoDir URLByAppendingPathComponent:@"photo.jpg"];
        __block BOOL missingPhotoDone = NO;
        __block RLVAsset *missingPhotoResult = nil;
        __block NSError *missingPhotoError = nil;
        [store updateAsset:missingPhotoAsset withPhotoData:RLVCreateUpdatedTestJPEG() motionData:nil
                completion:^(RLVAsset *asset, NSError *error) {
            missingPhotoResult = asset;
            missingPhotoError = error;
            missingPhotoDone = YES;
        }];
        while (!missingPhotoDone) {
            [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
        }
        if (missingPhotoResult || !missingPhotoError) {
            fprintf(stderr, "FAIL manifest without photo dictionary was not rejected\n");
            return 1;
        }

        NSString *wrongAssetIdType = [[[NSUUID UUID] UUIDString] uppercaseString];
        NSMutableDictionary *wrongAssetIdManifest = [photoManifest mutableCopy];
        [wrongAssetIdManifest setObject:@(12345) forKey:@"assetId"];
        RLVExpectUpdateRejected(store, wrongAssetIdType, wrongAssetIdManifest,
                                "non-string manifest assetId was not rejected");

        NSString *badThumbnailId = [[[NSUUID UUID] UUIDString] uppercaseString];
        NSMutableDictionary *badThumbnailManifest = [photoManifest mutableCopy];
        [badThumbnailManifest setObject:badThumbnailId forKey:@"assetId"];
        [badThumbnailManifest setObject:@[@"not-a-dictionary"] forKey:@"thumbnail"];
        RLVExpectUpdateRejected(store, badThumbnailId, badThumbnailManifest,
                                "non-dictionary thumbnail manifest was not rejected");

        NSString *nullThumbnailId = [[[NSUUID UUID] UUIDString] uppercaseString];
        NSMutableDictionary *nullThumbnailManifest = [photoManifest mutableCopy];
        [nullThumbnailManifest setObject:nullThumbnailId forKey:@"assetId"];
        [nullThumbnailManifest setObject:[NSNull null] forKey:@"thumbnail"];
        RLVWriteTestManifest(store, nullThumbnailId, nullThumbnailManifest);
        RLVAsset *nullThumbnailAsset = [[RLVAsset alloc] init];
        nullThumbnailAsset.assetId = nullThumbnailId;
        nullThumbnailAsset.photoURL = [[store assetsURL] URLByAppendingPathComponent:nullThumbnailId
                                                                         isDirectory:YES];
        nullThumbnailAsset.photoURL = [nullThumbnailAsset.photoURL URLByAppendingPathComponent:@"photo.jpg"];
        __block BOOL nullThumbnailDone = NO;
        __block RLVAsset *nullThumbnailResult = nil;
        __block NSError *nullThumbnailError = nil;
        [store updateAsset:nullThumbnailAsset withPhotoData:RLVCreateUpdatedTestJPEG() motionData:nil
                completion:^(RLVAsset *asset, NSError *error) {
            nullThumbnailResult = asset;
            nullThumbnailError = error;
            nullThumbnailDone = YES;
        }];
        while (!nullThumbnailDone) {
            [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
        }
        if (!nullThumbnailResult || nullThumbnailError || !nullThumbnailResult.thumbnailURL ||
            ![store validateAssetAtURL:[[nullThumbnailResult photoURL] URLByDeletingLastPathComponent] error:NULL]) {
            fprintf(stderr, "FAIL null thumbnail manifest update: %s\n", [[nullThumbnailError description] UTF8String]);
            return 1;
        }

        [[NSFileManager defaultManager] removeItemAtURL:documentsURL error:NULL];
        printf("PASS asset transactions: motion, photo-only, captions, validation, filtering, recovery, deletion boundary\n");
    }
    return 0;
}
