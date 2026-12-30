#import "RLVSystemPhotoSource.h"

@implementation RLVSystemPhotoSummary

- (instancetype)initWithAssetId:(NSString *)assetId createdAt:(NSDate *)createdAt
{
    self = [super init];
    if (self) {
        _assetId = [assetId copy];
        _createdAt = createdAt;
    }
    return self;
}

@end

@implementation RLVSystemPhotoResources

- (instancetype)initWithManifestURL:(NSURL *)manifestURL
                           photoURL:(NSURL *)photoURL
                       thumbnailURL:(NSURL *)thumbnailURL
{
    self = [super init];
    if (self) {
        _manifestURL = manifestURL;
        _photoURL = photoURL;
        _thumbnailURL = thumbnailURL;
    }
    return self;
}

@end