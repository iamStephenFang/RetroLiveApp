#import "RLVStorageViewController.h"
#import <ImageIO/ImageIO.h>
#import <limits.h>
#import <QuartzCore/QuartzCore.h>
#import "RLVAsset.h"
#import "RLVAssetStore.h"

static const CGFloat RLVStorageCardSideInset = 10.0;
static const CGFloat RLVStorageCardTopInset = 8.0;
static const CGFloat RLVStorageCardBottomInset = 8.0;
static const CGFloat RLVStorageCardCornerRadius = 10.0;
static const CGFloat RLVStorageCardInnerPadding = 12.0;
static const CGFloat RLVStorageBarHeight = 12.0;
static const CGFloat RLVStorageInvalidCardHeight = 40.0;

typedef struct {
    unsigned long long usedBytes;
    unsigned long long retroLiveBytes;
    unsigned long long otherBytes;
    unsigned long long freeBytes;
} RLVStorageAmounts;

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

unsigned long long RLVStorageRetroLiveBytes(RLVStorageSnapshot snapshot)
{
    if (ULLONG_MAX - snapshot.appBytes < snapshot.libraryBytes) return ULLONG_MAX;
    return snapshot.appBytes + snapshot.libraryBytes;
}

NSString *RLVStorageByteCount(unsigned long long bytes)
{
    return [NSByteCountFormatter stringFromByteCount:(long long)MIN(bytes, (unsigned long long)LLONG_MAX)
        countStyle:NSByteCountFormatterCountStyleFile];
}

RLVStorageSnapshot RLVReadStorageSnapshot(void)
{
    RLVStorageSnapshot snapshot;
    memset(&snapshot, 0, sizeof(snapshot));
    NSDictionary *attributes = [[NSFileManager defaultManager]
        attributesOfFileSystemForPath:NSHomeDirectory() error:NULL];
    unsigned long long total = [[attributes objectForKey:NSFileSystemSize] unsignedLongLongValue];
    if (total == 0) return snapshot;
    unsigned long long freeBytes = [[attributes objectForKey:NSFileSystemFreeSize] unsignedLongLongValue];
    snapshot.totalBytes = total;
    snapshot.freeBytes = MIN(freeBytes, total);
    snapshot.appBytes = RLVDirectoryRegularFileBytes([[NSBundle mainBundle] bundlePath]);
    snapshot.libraryBytes = [[RLVAssetStore sharedStore] storageUsageBytes];
    snapshot.valid = YES;
    return snapshot;
}

static RLVStorageAmounts RLVStorageComputeAmounts(RLVStorageSnapshot snapshot)
{
    RLVStorageAmounts amounts;
    memset(&amounts, 0, sizeof(amounts));
    unsigned long long total = snapshot.totalBytes;
    if (total == 0) return amounts;
    unsigned long long retroLive = RLVStorageRetroLiveBytes(snapshot);
    if (retroLive > total) retroLive = total;
    unsigned long long used = total - MIN(snapshot.freeBytes, total);
    if (used < retroLive) used = retroLive;
    amounts.usedBytes = used;
    amounts.retroLiveBytes = retroLive;
    amounts.otherBytes = used - retroLive;
    amounts.freeBytes = total - used;
    return amounts;
}

static UIFont *RLVStorageNameFont(void)
{
    return [UIFont boldSystemFontOfSize:15.0];
}

static UIFont *RLVStorageSummaryFont(void)
{
    return [UIFont systemFontOfSize:13.0];
}

static UIFont *RLVStorageLegendFont(void)
{
    return [UIFont systemFontOfSize:12.0];
}

static UIFont *RLVStorageDetailFont(void)
{
    return [UIFont systemFontOfSize:12.0];
}

static UIColor *RLVStorageRetroLiveColor(void)
{
    return [UIColor colorWithRed:1.0 green:0.78 blue:0.0 alpha:1.0];
}

static UIColor *RLVStorageOtherColor(void)
{
    return [UIColor colorWithWhite:0.48 alpha:1.0];
}

static UIColor *RLVStorageTrackColor(void)
{
    return [UIColor colorWithWhite:0.26 alpha:1.0];
}

static CGSize RLVStorageTextSize(NSAttributedString *text)
{
    CGSize size = [text boundingRectWithSize:CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX)
        options:NSStringDrawingUsesLineFragmentOrigin context:nil].size;
    return CGSizeMake(ceil(size.width), ceil(size.height));
}

static NSString *RLVStorageBreakdownText(RLVStorageSnapshot snapshot)
{
    return [NSString stringWithFormat:NSLocalizedString(@"storage.breakdown", nil),
        RLVStorageByteCount(snapshot.appBytes), RLVStorageByteCount(snapshot.libraryBytes)];
}

static CGFloat RLVStorageBreakdownHeight(RLVStorageSnapshot snapshot, CGFloat contentWidth)
{
    NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
    style.lineSpacing = 2.0;
    NSAttributedString *text = [[NSAttributedString alloc] initWithString:RLVStorageBreakdownText(snapshot)
        attributes:@{
            NSFontAttributeName: RLVStorageDetailFont(),
            NSForegroundColorAttributeName: [UIColor colorWithWhite:0.66 alpha:1.0],
            NSParagraphStyleAttributeName: style
        }];
    CGRect bounds = [text boundingRectWithSize:CGSizeMake(contentWidth, CGFLOAT_MAX)
        options:NSStringDrawingUsesLineFragmentOrigin context:nil];
    return ceil(CGRectGetHeight(bounds));
}

/// Returns the legend item frames relative to the legend origin and reports the total legend height.
static NSArray *RLVStorageLegendFrames(RLVStorageAmounts amounts, CGFloat contentWidth, CGFloat *outHeight)
{
    NSArray *legendKeys = [NSArray arrayWithObjects:
        @"storage.retrolive", @"storage.other", @"storage.free", nil];
    unsigned long long values[3] = { amounts.retroLiveBytes, amounts.otherBytes, amounts.freeBytes };
    NSArray *colors = [NSArray arrayWithObjects:
        RLVStorageRetroLiveColor(), RLVStorageOtherColor(), RLVStorageTrackColor(), nil];
    UIFont *font = RLVStorageLegendFont();
    CGFloat dotSize = 7.0;
    CGFloat dotGap = 4.0;
    CGFloat itemGap = 12.0;
    CGFloat lineGap = 4.0;
    CGFloat lineHeight = ceil(font.lineHeight);
    CGFloat cursorX = 0.0;
    CGFloat cursorY = 0.0;
    NSMutableArray *frames = [NSMutableArray array];

    for (NSUInteger index = 0; index < 3; index++) {
        NSString *labelText = [NSString stringWithFormat:@"%@ %@",
            NSLocalizedString([legendKeys objectAtIndex:index], nil),
            RLVStorageByteCount(values[index])];
        NSAttributedString *label = [[NSAttributedString alloc] initWithString:labelText
            attributes:@{
                NSFontAttributeName: font,
                NSForegroundColorAttributeName: [UIColor colorWithWhite:0.66 alpha:1.0]
            }];
        CGSize labelSize = RLVStorageTextSize(label);
        CGFloat itemWidth = dotSize + dotGap + labelSize.width;
        if (cursorX > 0.0 && cursorX + itemWidth > contentWidth) {
            cursorX = 0.0;
            cursorY += lineHeight + lineGap;
        }
        CGRect dotRect = CGRectMake(cursorX, cursorY + (lineHeight - dotSize) / 2.0, dotSize, dotSize);
        CGRect labelRect = CGRectMake(cursorX + dotSize + dotGap, cursorY, labelSize.width, lineHeight);
        [frames addObject:@{
            @"dot": [NSValue valueWithCGRect:dotRect],
            @"label": label,
            @"labelFrame": [NSValue valueWithCGRect:labelRect],
            @"color": [colors objectAtIndex:index]
        }];
        cursorX += itemWidth + itemGap;
    }
    if (outHeight) *outHeight = cursorY + lineHeight;
    return frames;
}

static CGFloat RLVStorageOverviewHeightForWidth(CGFloat viewWidth, RLVStorageSnapshot snapshot)
{
    if (!snapshot.valid) {
        return RLVStorageCardTopInset + RLVStorageInvalidCardHeight + RLVStorageCardBottomInset;
    }
    CGFloat cardWidth = MAX(viewWidth - 2.0 * RLVStorageCardSideInset, 0.0);
    CGFloat contentWidth = MAX(cardWidth - 2.0 * RLVStorageCardInnerPadding, 0.0);
    RLVStorageAmounts amounts = RLVStorageComputeAmounts(snapshot);
    CGFloat legendHeight = 0.0;
    RLVStorageLegendFrames(amounts, contentWidth, &legendHeight);
    CGFloat breakdownHeight = RLVStorageBreakdownHeight(snapshot, contentWidth);
    CGFloat cardHeight = 12.0 + ceil(RLVStorageNameFont().lineHeight) + 8.0 +
        RLVStorageBarHeight + 9.0 + legendHeight + 6.0 + breakdownHeight + 12.0;
    return RLVStorageCardTopInset + cardHeight + RLVStorageCardBottomInset;
}

/// Draws the system-style storage card: used summary, segmented bar, legend, and app/library split.
@interface RLVStorageOverviewView : UIView
@property (nonatomic, assign) RLVStorageSnapshot snapshot;
@end

@implementation RLVStorageOverviewView

- (void)setSnapshot:(RLVStorageSnapshot)snapshot
{
    if (_snapshot.valid == snapshot.valid &&
        _snapshot.totalBytes == snapshot.totalBytes &&
        _snapshot.freeBytes == snapshot.freeBytes &&
        _snapshot.appBytes == snapshot.appBytes &&
        _snapshot.libraryBytes == snapshot.libraryBytes) return;
    _snapshot = snapshot;
    [self setNeedsDisplay];
}

- (void)drawRect:(CGRect)rect
{
    (void)rect;
    CGFloat viewWidth = CGRectGetWidth(self.bounds);
    CGFloat cardWidth = MAX(viewWidth - 2.0 * RLVStorageCardSideInset, 0.0);
    CGFloat cardHeight = MAX(RLVStorageOverviewHeightForWidth(viewWidth, self.snapshot) -
        RLVStorageCardTopInset - RLVStorageCardBottomInset, 0.0);
    CGRect cardRect = CGRectMake(RLVStorageCardSideInset, RLVStorageCardTopInset, cardWidth, cardHeight);
    [[UIColor colorWithWhite:0.14 alpha:1.0] setFill];
    [[UIBezierPath bezierPathWithRoundedRect:cardRect cornerRadius:RLVStorageCardCornerRadius] fill];
    if (!self.snapshot.valid || cardHeight <= 0.0) return;

    CGFloat contentX = CGRectGetMinX(cardRect) + RLVStorageCardInnerPadding;
    CGFloat contentWidth = MAX(cardWidth - 2.0 * RLVStorageCardInnerPadding, 0.0);
    CGFloat y = CGRectGetMinY(cardRect) + 12.0;

    UIColor *primary = [UIColor whiteColor];
    UIColor *secondary = [UIColor colorWithWhite:0.66 alpha:1.0];

    NSAttributedString *name = [[NSAttributedString alloc]
        initWithString:[[UIDevice currentDevice] model]
            attributes:@{NSFontAttributeName: RLVStorageNameFont(), NSForegroundColorAttributeName: primary}];
    [name drawAtPoint:CGPointMake(contentX, y)];

    RLVStorageAmounts amounts = RLVStorageComputeAmounts(self.snapshot);
    NSString *summaryString = [NSString stringWithFormat:NSLocalizedString(@"storage.used", nil),
        RLVStorageByteCount(amounts.usedBytes), RLVStorageByteCount(self.snapshot.totalBytes)];
    NSAttributedString *summary = [[NSAttributedString alloc] initWithString:summaryString
        attributes:@{NSFontAttributeName: RLVStorageSummaryFont(), NSForegroundColorAttributeName: secondary}];
    CGSize summarySize = RLVStorageTextSize(summary);
    [summary drawAtPoint:CGPointMake(MAX(contentX + contentWidth - summarySize.width, contentX), y + 2.0)];
    y += ceil(RLVStorageNameFont().lineHeight) + 8.0;

    CGFloat barHeight = RLVStorageBarHeight;
    CGRect barRect = CGRectMake(contentX, y, contentWidth, barHeight);
    CGContextRef context = UIGraphicsGetCurrentContext();
    CGContextSaveGState(context);
    [[UIBezierPath bezierPathWithRoundedRect:barRect cornerRadius:barHeight / 2.0] addClip];
    [RLVStorageTrackColor() setFill];
    UIRectFill(barRect);

    unsigned long long values[3] = { amounts.retroLiveBytes, amounts.otherBytes, amounts.freeBytes };
    NSArray *colors = [NSArray arrayWithObjects:
        RLVStorageRetroLiveColor(), RLVStorageOtherColor(), RLVStorageTrackColor(), nil];
    int visible[3];
    int visibleCount = 0;
    for (int i = 0; i < 3; i++) {
        if (values[i] > 0) visible[visibleCount++] = i;
    }
    CGFloat gap = 1.0;
    CGFloat usableWidth = MAX(contentWidth - gap * (visibleCount > 1 ? visibleCount - 1 : 0), 0.0);
    CGFloat cursor = contentX;
    CGRect freeRect = CGRectZero;
    for (int j = 0; j < visibleCount; j++) {
        int i = visible[j];
        CGFloat segmentWidth = usableWidth * (CGFloat)values[i] / (CGFloat)self.snapshot.totalBytes;
        CGRect segmentRect = CGRectMake(cursor, y, segmentWidth, barHeight);
        [(UIColor *)[colors objectAtIndex:i] setFill];
        UIRectFill(segmentRect);
        if (i == 2) freeRect = segmentRect;
        cursor += segmentWidth + gap;
    }

    if (amounts.freeBytes > 0 && freeRect.size.width >= 52.0) {
        NSMutableParagraphStyle *centered = [[NSMutableParagraphStyle alloc] init];
        centered.alignment = NSTextAlignmentCenter;
        NSAttributedString *freeText = [[NSAttributedString alloc]
            initWithString:RLVStorageByteCount(amounts.freeBytes)
                attributes:@{
                    NSFontAttributeName: [UIFont systemFontOfSize:10.0],
                    NSForegroundColorAttributeName: primary,
                    NSParagraphStyleAttributeName: centered
                }];
        CGSize textSize = RLVStorageTextSize(freeText);
        [freeText drawInRect:CGRectMake(freeRect.origin.x,
            CGRectGetMidY(freeRect) - textSize.height / 2.0, freeRect.size.width, textSize.height)];
    }
    CGContextRestoreGState(context);
    y += barHeight + 9.0;

    CGFloat legendHeight = 0.0;
    NSArray *legendFrames = RLVStorageLegendFrames(amounts, contentWidth, &legendHeight);
    for (NSDictionary *frame in legendFrames) {
        CGRect dotRect = [[frame objectForKey:@"dot"] CGRectValue];
        dotRect.origin.x += contentX;
        dotRect.origin.y += y;
        [(UIColor *)[frame objectForKey:@"color"] setFill];
        [[UIBezierPath bezierPathWithOvalInRect:dotRect] fill];
        CGRect labelRect = [[frame objectForKey:@"labelFrame"] CGRectValue];
        labelRect.origin.x += contentX;
        labelRect.origin.y += y;
        [(NSAttributedString *)[frame objectForKey:@"label"] drawInRect:labelRect];
    }
    y += legendHeight + 6.0;

    NSMutableParagraphStyle *detailStyle = [[NSMutableParagraphStyle alloc] init];
    detailStyle.lineSpacing = 2.0;
    NSAttributedString *breakdown = [[NSAttributedString alloc] initWithString:RLVStorageBreakdownText(self.snapshot)
        attributes:@{
            NSFontAttributeName: RLVStorageDetailFont(),
            NSForegroundColorAttributeName: secondary,
            NSParagraphStyleAttributeName: detailStyle
        }];
    CGFloat breakdownHeight = RLVStorageBreakdownHeight(self.snapshot, contentWidth);
    [breakdown drawInRect:CGRectMake(contentX, y, contentWidth, breakdownHeight)];
}

@end

/// Table cell with a 44 pt asset thumbnail, capture date, kind, and total size.
@interface RLVStorageAssetCell : UITableViewCell
@property (nonatomic, strong) UIImageView *thumbnailView;
@property (nonatomic, strong) UILabel *dateLabel;
@property (nonatomic, strong) UILabel *kindLabel;
@property (nonatomic, strong) UILabel *sizeLabel;
@end

@implementation RLVStorageAssetCell

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier
{
    (void)style;
    self = [super initWithStyle:UITableViewCellStyleDefault reuseIdentifier:reuseIdentifier];
    if (self) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.accessoryType = UITableViewCellAccessoryNone;

        _thumbnailView = [[UIImageView alloc] initWithFrame:CGRectZero];
        _thumbnailView.contentMode = UIViewContentModeScaleAspectFill;
        _thumbnailView.clipsToBounds = YES;
        _thumbnailView.backgroundColor = [UIColor colorWithWhite:0.24 alpha:1.0];
        _thumbnailView.layer.cornerRadius = 6.0;
        _thumbnailView.layer.masksToBounds = YES;
        [self.contentView addSubview:_thumbnailView];

        _dateLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _dateLabel.font = [UIFont systemFontOfSize:14.0];
        _dateLabel.textColor = [UIColor whiteColor];
        _dateLabel.backgroundColor = [UIColor clearColor];
        _dateLabel.adjustsFontSizeToFitWidth = YES;
        _dateLabel.minimumScaleFactor = 0.75;
        _dateLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        [self.contentView addSubview:_dateLabel];

        _kindLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _kindLabel.font = [UIFont systemFontOfSize:12.0];
        _kindLabel.textColor = [UIColor colorWithWhite:0.66 alpha:1.0];
        _kindLabel.backgroundColor = [UIColor clearColor];
        [self.contentView addSubview:_kindLabel];

        _sizeLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _sizeLabel.font = [UIFont systemFontOfSize:14.0];
        _sizeLabel.textColor = [UIColor whiteColor];
        _sizeLabel.backgroundColor = [UIColor clearColor];
        _sizeLabel.textAlignment = NSTextAlignmentRight;
        [self.contentView addSubview:_sizeLabel];
    }
    return self;
}

- (void)layoutSubviews
{
    [super layoutSubviews];
    CGRect bounds = self.contentView.bounds;
    CGFloat width = CGRectGetWidth(bounds);
    CGFloat height = CGRectGetHeight(bounds);
    CGFloat thumbnailSize = 44.0;
    self.thumbnailView.frame = CGRectMake(12.0, floor((height - thumbnailSize) / 2.0),
        thumbnailSize, thumbnailSize);
    CGSize sizeFit = [self.sizeLabel sizeThatFits:CGSizeMake(120.0, 20.0)];
    CGFloat sizeWidth = MIN(ceil(sizeFit.width), 96.0);
    self.sizeLabel.frame = CGRectMake(width - 12.0 - sizeWidth, 10.0, sizeWidth, 18.0);
    CGFloat textX = 12.0 + thumbnailSize + 12.0;
    CGFloat textWidth = MAX(CGRectGetMinX(self.sizeLabel.frame) - 8.0 - textX, 40.0);
    self.dateLabel.frame = CGRectMake(textX, 10.0, textWidth, 18.0);
    self.kindLabel.frame = CGRectMake(textX, 29.0, textWidth, 15.0);
}

- (void)prepareForReuse
{
    [super prepareForReuse];
    self.thumbnailView.image = nil;
}

@end

static const NSInteger RLVStorageDeleteConfirmationAlertTag = 7301;

@interface RLVStorageViewController () <UIAlertViewDelegate>
@property (nonatomic, assign) RLVStorageSnapshot snapshot;
@property (nonatomic, strong) NSArray *assetRows;
@property (nonatomic, strong) NSCache *thumbnailCache;
@property (nonatomic, strong) NSOperationQueue *thumbnailQueue;
@property (nonatomic, strong) RLVAsset *pendingDeleteAsset;
@property (nonatomic, assign) NSUInteger loadGeneration;
- (void)reloadStorageData;
- (void)storageDidChange:(NSNotification *)notification;
- (void)updateTableHeaderLayout;
- (void)loadThumbnailForRowAtIndexPath:(NSIndexPath *)indexPath;
@end

@implementation RLVStorageViewController

- (id)init
{
    self = [super initWithStyle:UITableViewStyleGrouped];
    if (self) {
        self.title = NSLocalizedString(@"settings.section.storage", nil);
        self.hidesBottomBarWhenPushed = YES;
        _thumbnailCache = [[NSCache alloc] init];
        _thumbnailCache.countLimit = 80;
        _thumbnailCache.totalCostLimit = 6 * 1024 * 1024;
        _thumbnailQueue = [[NSOperationQueue alloc] init];
        _thumbnailQueue.maxConcurrentOperationCount = 2;
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    UIColor *backgroundColor = [UIColor colorWithWhite:0.08 alpha:1.0];
    self.tableView.backgroundColor = backgroundColor;
    // UITableViewStyleGrouped installs a textured background view on iOS 6,
    // which otherwise covers backgroundColor and breaks the dark app theme.
    UIView *backgroundView = [[UIView alloc] initWithFrame:self.tableView.bounds];
    backgroundView.backgroundColor = backgroundColor;
    self.tableView.backgroundView = backgroundView;
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;

    [[NSNotificationCenter defaultCenter] addObserver:self
        selector:@selector(storageDidChange:)
        name:UIApplicationDidBecomeActiveNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
        selector:@selector(storageDidChange:)
        name:RLVAssetStoreDidChangeNotification object:nil];
    [self reloadStorageData];
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_thumbnailQueue cancelAllOperations];
}

- (void)didReceiveMemoryWarning
{
    [super didReceiveMemoryWarning];
    [self.thumbnailQueue cancelAllOperations];
    [self.thumbnailCache removeAllObjects];
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    [self reloadStorageData];
}

- (void)viewDidLayoutSubviews
{
    [super viewDidLayoutSubviews];
    [self updateTableHeaderLayout];
}

- (void)storageDidChange:(NSNotification *)notification
{
    (void)notification;
    if (self.isViewLoaded && self.view.window) [self reloadStorageData];
}

- (void)reloadStorageData
{
    NSUInteger generation = ++self.loadGeneration;
    __weak RLVStorageViewController *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        RLVStorageSnapshot snapshot = RLVReadStorageSnapshot();
        RLVAssetStore *store = [RLVAssetStore sharedStore];
        NSArray *assets = [store loadAssets:NULL] ?: [NSArray array];
        NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
        formatter.dateStyle = NSDateFormatterMediumStyle;
        formatter.timeStyle = NSDateFormatterShortStyle;
        NSMutableArray *rows = [NSMutableArray arrayWithCapacity:[assets count]];
        for (RLVAsset *asset in assets) {
            NSString *title = asset.createdAt ? [formatter stringFromDate:asset.createdAt] : asset.assetId;
            unsigned long long bytes = [store storageUsageBytesForAsset:asset];
            [rows addObject:@{
                @"asset": asset,
                @"title": title ?: @"",
                @"bytes": [NSNumber numberWithUnsignedLongLong:bytes],
                @"hasMotion": [NSNumber numberWithBool:[asset hasMotion]]
            }];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            RLVStorageViewController *strongSelf = weakSelf;
            if (!strongSelf || strongSelf.loadGeneration != generation) return;
            strongSelf.snapshot = snapshot;
            strongSelf.assetRows = rows;
            [strongSelf updateTableHeaderLayout];
            [strongSelf.tableView reloadData];
        });
    });
}

- (void)updateTableHeaderLayout
{
    CGFloat width = CGRectGetWidth(self.tableView.bounds);
    if (width <= 0.0) width = CGRectGetWidth([[UIScreen mainScreen] bounds]);
    CGFloat height = RLVStorageOverviewHeightForWidth(width, self.snapshot);
    RLVStorageOverviewView *header = (RLVStorageOverviewView *)self.tableView.tableHeaderView;
    CGRect frame = CGRectMake(0.0, 0.0, width, height);
    if (![header isKindOfClass:[RLVStorageOverviewView class]]) {
        header = [[RLVStorageOverviewView alloc] initWithFrame:frame];
        header.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        header.backgroundColor = [UIColor clearColor];
        header.opaque = NO;
        header.snapshot = self.snapshot;
        self.tableView.tableHeaderView = header;
        return;
    }
    if (fabs(CGRectGetWidth(header.frame) - width) > 0.5 || fabs(CGRectGetHeight(header.frame) - height) > 0.5) {
        header.frame = frame;
        header.snapshot = self.snapshot;
        self.tableView.tableHeaderView = header;
    } else {
        header.snapshot = self.snapshot;
    }
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView
{
    (void)tableView;
    return 1;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    (void)section;
    (void)tableView;
    return MAX([self.assetRows count], (NSUInteger)1);
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
    (void)section;
    (void)tableView;
    return NSLocalizedString(@"storage.assets.header", nil);
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
    (void)section;
    (void)tableView;
    return NSLocalizedString(@"storage.assets.footer", nil);
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath
{
    (void)tableView;
    (void)indexPath;
    return [self.assetRows count] > 0 ? 60.0 : 44.0;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    if ([self.assetRows count] == 0) {
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"StorageEmptyCell"];
        if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"StorageEmptyCell"];
        cell.textLabel.text = NSLocalizedString(@"storage.assets.empty", nil);
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        return cell;
    }
    RLVStorageAssetCell *cell = (RLVStorageAssetCell *)[tableView dequeueReusableCellWithIdentifier:@"StorageAssetCell"];
    if (!cell) cell = [[RLVStorageAssetCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"StorageAssetCell"];
    NSDictionary *row = [self.assetRows objectAtIndex:indexPath.row];
    RLVAsset *asset = [row objectForKey:@"asset"];
    cell.dateLabel.text = [row objectForKey:@"title"];
    BOOL hasMotion = [[row objectForKey:@"hasMotion"] boolValue];
    cell.kindLabel.text = NSLocalizedString(hasMotion ? @"storage.kind.live_photo" : @"storage.kind.photo", nil);
    cell.sizeLabel.text = RLVStorageByteCount([[row objectForKey:@"bytes"] unsignedLongLongValue]);
    UIImage *cachedImage = [self.thumbnailCache objectForKey:asset.assetId];
    cell.thumbnailView.image = cachedImage;
    if (!cachedImage) [self loadThumbnailForRowAtIndexPath:indexPath];
    return cell;
}

- (void)loadThumbnailForRowAtIndexPath:(NSIndexPath *)indexPath
{
    if (indexPath.row >= [self.assetRows count]) return;
    NSDictionary *row = [self.assetRows objectAtIndex:indexPath.row];
    RLVAsset *asset = [row objectForKey:@"asset"];
    NSString *assetId = [asset.assetId copy];
    NSURL *thumbnailURL = asset.thumbnailURL;
    NSURL *photoURL = asset.photoURL;
    __weak RLVStorageViewController *weakSelf = self;
    [self.thumbnailQueue addOperationWithBlock:^{
        RLVStorageViewController *controller = weakSelf;
        if (!controller) return;
        UIImage *image = thumbnailURL ? [controller thumbnailAtURL:thumbnailURL maximumSize:160.0] : nil;
        if (!image) image = [controller thumbnailAtURL:photoURL maximumSize:160.0];
        if (image) {
            CGImageRef imageRef = image.CGImage;
            NSUInteger cost = imageRef ? CGImageGetBytesPerRow(imageRef) * CGImageGetHeight(imageRef) : 0;
            [controller.thumbnailCache setObject:image forKey:assetId cost:cost];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            RLVStorageViewController *strongSelf = weakSelf;
            if (!strongSelf || indexPath.row >= [strongSelf.assetRows count]) return;
            NSDictionary *currentRow = [strongSelf.assetRows objectAtIndex:indexPath.row];
            RLVAsset *currentAsset = [currentRow objectForKey:@"asset"];
            if (![currentAsset.assetId isEqualToString:assetId]) return;
            RLVStorageAssetCell *visible = (RLVStorageAssetCell *)[strongSelf.tableView cellForRowAtIndexPath:indexPath];
            if (![visible isKindOfClass:[RLVStorageAssetCell class]]) return;
            visible.thumbnailView.image = image;
        });
    }];
}

- (UIImage *)thumbnailAtURL:(NSURL *)url maximumSize:(CGFloat)size
{
    if (!url) return nil;
    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL);
    if (!source) return nil;
    NSDictionary *options = [NSDictionary dictionaryWithObjectsAndKeys:
        (id)kCFBooleanTrue, (id)kCGImageSourceCreateThumbnailFromImageAlways,
        [NSNumber numberWithFloat:size], (id)kCGImageSourceThumbnailMaxPixelSize,
        (id)kCFBooleanTrue, (id)kCGImageSourceCreateThumbnailWithTransform, nil];
    CGImageRef imageRef = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)options);
    UIImage *image = imageRef ? [UIImage imageWithCGImage:imageRef] : nil;
    if (imageRef) CGImageRelease(imageRef);
    CFRelease(source);
    return image;
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath
{
    (void)tableView;
    return indexPath.row < [self.assetRows count];
}

- (UITableViewCellEditingStyle)tableView:(UITableView *)tableView editingStyleForRowAtIndexPath:(NSIndexPath *)indexPath
{
    (void)tableView;
    (void)indexPath;
    return [self.assetRows count] > 0 ? UITableViewCellEditingStyleDelete : UITableViewCellEditingStyleNone;
}

- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)editingStyle
    forRowAtIndexPath:(NSIndexPath *)indexPath
{
    (void)tableView;
    if (editingStyle != UITableViewCellEditingStyleDelete || indexPath.row >= [self.assetRows count]) return;
    NSDictionary *row = [self.assetRows objectAtIndex:indexPath.row];
    self.pendingDeleteAsset = [row objectForKey:@"asset"];
    UIAlertView *alert = [[UIAlertView alloc]
        initWithTitle:NSLocalizedString(@"asset.delete.title", nil)
        message:NSLocalizedString(@"asset.delete.message", nil)
        delegate:self
        cancelButtonTitle:NSLocalizedString(@"common.cancel", nil)
        otherButtonTitles:NSLocalizedString(@"asset.delete", nil), nil];
    alert.tag = RLVStorageDeleteConfirmationAlertTag;
    [alert show];
}

- (void)alertView:(UIAlertView *)alertView clickedButtonAtIndex:(NSInteger)buttonIndex
{
    if (alertView.tag != RLVStorageDeleteConfirmationAlertTag) return;
    RLVAsset *asset = self.pendingDeleteAsset;
    self.pendingDeleteAsset = nil;
    if (buttonIndex == alertView.cancelButtonIndex || !asset) {
        [self.tableView reloadData];
        return;
    }
    NSError *error = nil;
    if (![[RLVAssetStore sharedStore] deleteAsset:asset error:&error]) {
        [self.tableView reloadData];
        UIAlertView *failure = [[UIAlertView alloc]
            initWithTitle:NSLocalizedString(@"asset.delete.failed", nil)
            message:[error localizedDescription] delegate:nil
            cancelButtonTitle:NSLocalizedString(@"common.ok", nil)
            otherButtonTitles:nil];
        [failure show];
        return;
    }
    NSMutableArray *remaining = [NSMutableArray arrayWithCapacity:[self.assetRows count]];
    for (NSDictionary *row in self.assetRows) {
        if ([row objectForKey:@"asset"] != asset) [remaining addObject:row];
    }
    self.assetRows = remaining;
    [self.tableView reloadData];
    [self reloadStorageData];
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell
    forRowAtIndexPath:(NSIndexPath *)indexPath
{
    (void)tableView;
    (void)indexPath;
    cell.backgroundColor = [UIColor colorWithWhite:0.14 alpha:1.0];
    cell.textLabel.textColor = [UIColor whiteColor];
    cell.textLabel.backgroundColor = [UIColor clearColor];
    cell.detailTextLabel.textColor = [UIColor colorWithWhite:0.68 alpha:1.0];
    cell.detailTextLabel.backgroundColor = [UIColor clearColor];
}

- (void)tableView:(UITableView *)tableView willDisplayHeaderView:(UIView *)view
    forSection:(NSInteger)section
{
    (void)tableView;
    (void)section;
    if (![view isKindOfClass:[UITableViewHeaderFooterView class]]) return;
    UITableViewHeaderFooterView *header = (UITableViewHeaderFooterView *)view;
    header.textLabel.textColor = [UIColor colorWithWhite:0.78 alpha:1.0];
    header.textLabel.shadowColor = [UIColor clearColor];
    header.textLabel.shadowOffset = CGSizeZero;
}

- (void)tableView:(UITableView *)tableView willDisplayFooterView:(UIView *)view
    forSection:(NSInteger)section
{
    (void)tableView;
    (void)section;
    if (![view isKindOfClass:[UITableViewHeaderFooterView class]]) return;
    UITableViewHeaderFooterView *footer = (UITableViewHeaderFooterView *)view;
    footer.textLabel.textColor = [UIColor colorWithWhite:0.68 alpha:1.0];
    footer.textLabel.shadowColor = [UIColor clearColor];
    footer.textLabel.shadowOffset = CGSizeZero;
}

@end