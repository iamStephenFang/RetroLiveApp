#import "RLVAssetInfoView.h"
#import "RLVAsset.h"
#import "RLVAssetStore.h"
#import "RLVLayout.h"
#import <ImageIO/ImageIO.h>
#import <MapKit/MapKit.h>
#import <math.h>

typedef NS_ENUM(NSInteger, RLVInfoRowKind) {
    RLVInfoRowKindText,
    RLVInfoRowKindCaption,
    RLVInfoRowKindMap,
    RLVInfoRowKindLocation
};

static NSString *RLVInfoString(id value)
{
    if (![value isKindOfClass:[NSString class]]) return nil;
    NSString *text = [value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    return [text length] > 0 ? text : nil;
}

static NSNumber *RLVInfoNumber(id value)
{
    return [value isKindOfClass:[NSNumber class]] && isfinite([value doubleValue]) ? value : nil;
}

static NSDictionary *RLVInfoRow(RLVInfoRowKind kind, NSString *title, NSString *subtitle)
{
    return @{@"kind": @(kind), @"title": title ?: @"", @"subtitle": subtitle ?: @""};
}

static NSString *RLVCameraName(RLVAsset *asset, NSDictionary *tiff)
{
    NSString *model = RLVInfoString(tiff[@"Model"]);
    NSString *make = RLVInfoString(tiff[@"Make"]);
    if (!model) {
        NSDictionary *models = @{@"iPhone3,1": @"iPhone 4", @"iPhone3,2": @"iPhone 4", @"iPhone3,3": @"iPhone 4",
            @"iPhone4,1": @"iPhone 4S", @"iPhone5,1": @"iPhone 5", @"iPhone5,2": @"iPhone 5",
            @"iPhone5,3": @"iPhone 5c", @"iPhone5,4": @"iPhone 5c", @"iPhone6,1": @"iPhone 5s",
            @"iPhone6,2": @"iPhone 5s", @"iPhone7,1": @"iPhone 6 Plus", @"iPhone7,2": @"iPhone 6"};
        model = models[asset.captureDevice ?: @""];
        if (model) make = @"Apple";
        else model = RLVInfoString(asset.captureDevice);
    }
    if ([model caseInsensitiveCompare:@"unknown"] == NSOrderedSame || !model) return nil;
    if (make && ![[model lowercaseString] hasPrefix:[make lowercaseString]]) {
        return [NSString stringWithFormat:@"%@ %@", make, model];
    }
    return model;
}

static CLLocation *RLVInfoLocation(NSDictionary *gps)
{
    NSNumber *latitude = RLVInfoNumber(gps[@"Latitude"]);
    NSNumber *longitude = RLVInfoNumber(gps[@"Longitude"]);
    NSString *latitudeRef = [RLVInfoString(gps[@"LatitudeRef"]) uppercaseString];
    NSString *longitudeRef = [RLVInfoString(gps[@"LongitudeRef"]) uppercaseString];
    if (!latitude || !longitude ||
        ![@[@"N", @"S"] containsObject:latitudeRef ?: @""] ||
        ![@[@"E", @"W"] containsObject:longitudeRef ?: @""] ||
        [latitude doubleValue] < 0 || [longitude doubleValue] < 0) return nil;
    CLLocationCoordinate2D coordinate = CLLocationCoordinate2DMake(
        [latitude doubleValue] * ([latitudeRef isEqualToString:@"S"] ? -1 : 1),
        [longitude doubleValue] * ([longitudeRef isEqualToString:@"W"] ? -1 : 1));
    if (!CLLocationCoordinate2DIsValid(coordinate)) return nil;
    return [[CLLocation alloc] initWithLatitude:coordinate.latitude longitude:coordinate.longitude];
}

static NSArray *RLVExposureValues(NSDictionary *exif)
{
    NSMutableArray *values = [NSMutableArray array];
    id iso = exif[@"ISOSpeedRatings"];
    if ([iso isKindOfClass:[NSArray class]]) iso = [iso count] > 0 ? [iso objectAtIndex:0] : nil;
    if ([RLVInfoNumber(iso) doubleValue] > 0) [values addObject:[NSString stringWithFormat:@"ISO %g", [iso doubleValue]]];
    NSNumber *focalLength = RLVInfoNumber(exif[@"FocalLenIn35mmFilm"]);
    if ([focalLength doubleValue] <= 0) focalLength = RLVInfoNumber(exif[@"FocalLength"]);
    if ([focalLength doubleValue] > 0) [values addObject:[NSString stringWithFormat:@"%.3g mm", [focalLength doubleValue]]];
    NSNumber *bias = RLVInfoNumber(exif[@"ExposureBiasValue"]);
    if (bias) [values addObject:[NSString stringWithFormat:@"%.3g EV", [bias doubleValue]]];
    NSNumber *aperture = RLVInfoNumber(exif[@"FNumber"]);
    if ([aperture doubleValue] > 0) [values addObject:[NSString stringWithFormat:@"ƒ/%.3g", [aperture doubleValue]]];
    double exposure = [RLVInfoNumber(exif[@"ExposureTime"]) doubleValue];
    if (exposure > 0 && exposure < 1.0) {
        [values addObject:[NSString stringWithFormat:@"1/%.0f s", 1.0 / exposure]];
    } else if (exposure >= 1.0) {
        [values addObject:[NSString stringWithFormat:@"%.3g s", exposure]];
    }
    return values;
}

static NSArray *RLVCaptionSection(NSString *caption)
{
    NSString *title = [caption length] > 0 ? NSLocalizedString(@"asset.info.caption", nil) : NSLocalizedString(@"asset.info.add_caption", nil);
    return @[RLVInfoRow(RLVInfoRowKindCaption, title, caption)];
}

static NSArray *RLVInfoSections(RLVAsset *asset, NSString *caption, NSDictionary *properties, CLLocation *location)
{
    NSMutableArray *sections = [NSMutableArray array];

    NSMutableArray *details = [NSMutableArray array];
    if (asset.createdAt) {
        NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
        formatter.dateStyle = NSDateFormatterFullStyle;
        formatter.timeStyle = NSDateFormatterShortStyle;
        [details addObject:RLVInfoRow(RLVInfoRowKindText, [formatter stringFromDate:asset.createdAt], nil)];
    }
    NSDictionary *tiff = properties[(id)kCGImagePropertyTIFFDictionary];
    NSDictionary *exif = properties[(id)kCGImagePropertyExifDictionary];
    NSString *camera = RLVCameraName(asset, tiff);
    NSString *lens = RLVInfoString(exif[@"LensModel"]);
    if (camera || lens) [details addObject:RLVInfoRow(RLVInfoRowKindText, camera ?: lens, camera ? lens : nil)];

    NSUInteger width = asset.width, height = asset.height;
    if (asset.orientation >= 5 && asset.orientation <= 8) {
        width = asset.height;
        height = asset.width;
    }
    NSMutableArray *media = [NSMutableArray arrayWithObject:@"JPEG"];
    if ([asset hasMotion]) [media addObject:NSLocalizedString(@"camera.live.toggle", nil)];
    unsigned long long totalBytes = [[RLVAssetStore sharedStore] storageUsageBytesForAsset:asset];
    if (totalBytes == 0) {
        NSNumber *photoBytes = [[[NSFileManager defaultManager] attributesOfItemAtPath:[asset.photoURL path] error:NULL] objectForKey:NSFileSize];
        totalBytes = [photoBytes unsignedLongLongValue];
    }
    if (totalBytes > 0) {
        [media addObject:[NSByteCountFormatter stringFromByteCount:(long long)totalBytes countStyle:NSByteCountFormatterCountStyleFile]];
    }
    NSString *dimensions = width > 0 && height > 0 ? [NSString stringWithFormat:@"%.2g MP · %lu × %lu", (double)width * height / 1000000.0, (unsigned long)width, (unsigned long)height] : nil;
    NSString *format = [media componentsJoinedByString:@" · "];
    [details addObject:RLVInfoRow(RLVInfoRowKindText, dimensions ?: format, dimensions ? format : nil)];
    NSArray *exposure = RLVExposureValues(exif);
    if ([exposure count] > 0) [details addObject:RLVInfoRow(RLVInfoRowKindText, NSLocalizedString(@"asset.info.exposure", nil), [exposure componentsJoinedByString:@" · "])];
    if ([details count] > 0) [sections addObject:details];

    if (location) {
        NSString *coordinates = [NSString stringWithFormat:@"%.5f, %.5f", location.coordinate.latitude, location.coordinate.longitude];
        [sections addObject:@[RLVInfoRow(RLVInfoRowKindMap, nil, nil),
            RLVInfoRow(RLVInfoRowKindLocation, NSLocalizedString(@"asset.info.location", nil), coordinates)]];
    }
    [sections addObject:RLVCaptionSection(caption)];
    return sections;
}

static MKMapView *RLVInfoMap(CLLocation *location, BOOL interactive)
{
    MKMapView *map = [[MKMapView alloc] initWithFrame:CGRectMake(0.0, 0.0, 320.0, 180.0)];
    map.userInteractionEnabled = interactive;
    map.scrollEnabled = interactive;
    map.zoomEnabled = interactive;
    MKPointAnnotation *pin = [[MKPointAnnotation alloc] init];
    pin.coordinate = location.coordinate;
    pin.title = NSLocalizedString(@"asset.info.location", nil);
    [map addAnnotation:pin];
    [map setRegion:MKCoordinateRegionMakeWithDistance(location.coordinate, 700.0, 700.0) animated:NO];
    return map;
}

@interface RLVAssetInfoView () <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, strong, readwrite) RLVAsset *asset;
@property (nonatomic, copy) NSString *caption;
@property (nonatomic, copy) NSArray *sections;
@property (nonatomic, strong) CLLocation *location;
@property (nonatomic, strong) MKMapView *mapPreview;
@property (nonatomic, assign) NSUInteger loadGeneration;
@end

@implementation RLVAssetInfoView

- (id)initWithFrame:(CGRect)frame style:(UITableViewStyle)style
{
    self = [super initWithFrame:frame style:UITableViewStyleGrouped];
    if (self) {
        self.dataSource = self;
        self.delegate = self;
        self.backgroundColor = [UIColor colorWithWhite:0.08 alpha:1.0];
        UIView *background = [[UIView alloc] initWithFrame:CGRectZero];
        background.backgroundColor = self.backgroundColor;
        self.backgroundView = background;
        self.scrollsToTop = NO;
        self.sectionHeaderHeight = 10.0;
        self.sectionFooterHeight = 6.0;
    }
    return self;
}

- (void)showAsset:(RLVAsset *)asset
{
    NSUInteger generation = ++self.loadGeneration;
    self.asset = asset;
    self.caption = nil;
    self.sections = nil;
    self.location = nil;
    self.mapPreview = nil;
    [self reloadData];
    [self setContentOffset:CGPointZero animated:NO];
    if (!asset) return;

    __weak RLVAssetInfoView *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)asset.photoURL, NULL);
        NSDictionary *properties = source ? (__bridge_transfer NSDictionary *)CGImageSourceCopyPropertiesAtIndex(source, 0, NULL) : nil;
        if (source) CFRelease(source);
        NSString *caption = [[RLVAssetStore sharedStore] captionForAsset:asset];
        CLLocation *location = RLVInfoLocation(properties[(id)kCGImagePropertyGPSDictionary]);
        NSArray *sections = RLVInfoSections(asset, caption, properties, location);
        dispatch_async(dispatch_get_main_queue(), ^{
            RLVAssetInfoView *view = weakSelf;
            if (!view || view.loadGeneration != generation) return;
            view.caption = caption;
            view.location = location;
            view.sections = sections;
            [view reloadData];
        });
    });
}

- (void)refreshCaption:(NSString *)caption forAsset:(RLVAsset *)asset
{
    if (![self.asset.assetId isEqualToString:asset.assetId]) return;
    self.caption = caption;
    NSMutableArray *sections = [self.sections mutableCopy];
    if ([sections count] == 0) return;
    NSUInteger captionSection = [sections count] - 1;
    sections[captionSection] = RLVCaptionSection(caption);
    self.sections = sections;
    [self reloadSections:[NSIndexSet indexSetWithIndex:captionSection] withRowAnimation:UITableViewRowAnimationNone];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView
{
    return [self.sections count];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    return [self.sections[section] count];
}

- (NSDictionary *)rowAtIndexPath:(NSIndexPath *)indexPath
{
    return self.sections[indexPath.section][indexPath.row];
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath
{
    NSDictionary *row = [self rowAtIndexPath:indexPath];
    if ([row[@"kind"] integerValue] == RLVInfoRowKindMap) return 130.0;
    if ([row[@"subtitle"] length] > 0) return 64.0;
    // Allow the localized date to wrap on the 320-point Legacy display.
    return 48.0;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    NSDictionary *row = [self rowAtIndexPath:indexPath];
    RLVInfoRowKind kind = [row[@"kind"] integerValue];
    if (kind == RLVInfoRowKindMap) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        if (!self.mapPreview) self.mapPreview = RLVInfoMap(self.location, NO);
        self.mapPreview.frame = CGRectInset(cell.contentView.bounds, 8.0, 8.0);
        self.mapPreview.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [cell.contentView addSubview:self.mapPreview];
        cell.accessibilityLabel = NSLocalizedString(@"asset.info.location", nil);
        cell.accessibilityTraits = UIAccessibilityTraitButton;
        return cell;
    }
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    cell.textLabel.text = row[@"title"];
    cell.textLabel.font = [UIFont boldSystemFontOfSize:15.0];
    cell.textLabel.numberOfLines = 2;
    cell.detailTextLabel.text = row[@"subtitle"];
    cell.detailTextLabel.font = [UIFont systemFontOfSize:12.0];
    cell.detailTextLabel.numberOfLines = 2;
    if (kind == RLVInfoRowKindCaption && [row[@"subtitle"] length] == 0) {
        cell.textLabel.textColor = RLVUsesFlatInterfaceStyle()
            ? [UIColor colorWithRed:0.0 green:0.48 blue:1.0 alpha:1.0]
            : [UIColor colorWithRed:0.18 green:0.32 blue:0.56 alpha:1.0];
    }
    BOOL actionable = kind == RLVInfoRowKindCaption || kind == RLVInfoRowKindLocation;
    cell.accessoryType = actionable ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
    cell.selectionStyle = actionable ? UITableViewCellSelectionStyleBlue : UITableViewCellSelectionStyleNone;
    return cell;
}

- (NSIndexPath *)tableView:(UITableView *)tableView willSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    return [[self rowAtIndexPath:indexPath][@"kind"] integerValue] == RLVInfoRowKindText ? nil : indexPath;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    [self deselectRowAtIndexPath:indexPath animated:YES];
    RLVInfoRowKind kind = [[self rowAtIndexPath:indexPath][@"kind"] integerValue];
    if (kind == RLVInfoRowKindCaption) {
        [self.infoDelegate assetInfoView:self editCaption:self.caption forAsset:self.asset];
    } else if ((kind == RLVInfoRowKindMap || kind == RLVInfoRowKindLocation) && self.location) {
        UIViewController *controller = [[UIViewController alloc] init];
        controller.title = NSLocalizedString(@"asset.info.location", nil);
        controller.hidesBottomBarWhenPushed = YES;
        if ([controller respondsToSelector:@selector(setEdgesForExtendedLayout:)]) {
            controller.edgesForExtendedLayout = UIRectEdgeNone;
        }
        MKMapView *map = RLVInfoMap(self.location, YES);
        map.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        controller.view = map;
        [self.infoDelegate assetInfoView:self openMapController:controller];
    }
}

- (void)dealloc
{
    self.dataSource = nil;
    self.delegate = nil;
}

@end
