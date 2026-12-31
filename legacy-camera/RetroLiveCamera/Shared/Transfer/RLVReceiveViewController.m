#import "RLVReceiveViewController.h"
#import "RLVReceiveStyle.h"
#import "RLVRemoteDeviceViewController.h"
#import "RLVTransferBrowser.h"
#import <QuartzCore/QuartzCore.h>

static CGFloat const RLVReceiveDeviceRowHeight = 78.0;
static NSString * const RLVReceiveDeviceCellIdentifier = @"RLVReceiveDeviceCell";

@interface RLVReceiveDeviceCell : UITableViewCell
- (void)configureWithName:(NSString *)name detail:(NSString *)detail;
@end

@implementation RLVReceiveDeviceCell {
    UIView *_cardView;
    UILabel *_nameLabel;
    UILabel *_detailLabel;
    UILabel *_chevronLabel;
}

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier
{
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.contentView.backgroundColor = [UIColor clearColor];
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.backgroundView = nil;
        self.opaque = NO;

        _cardView = [[UIView alloc] initWithFrame:CGRectZero];
        _cardView.backgroundColor = [RLVReceiveStyle cardColor];
        _cardView.layer.cornerRadius = 14.0;
        _cardView.layer.borderWidth = 1.0;
        _cardView.layer.borderColor = [[UIColor colorWithWhite:1.0 alpha:0.06] CGColor];

        _nameLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _nameLabel.backgroundColor = [UIColor clearColor];
        _nameLabel.textColor = [UIColor whiteColor];
        _nameLabel.font = [UIFont boldSystemFontOfSize:16.0];
        _nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;

        _detailLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _detailLabel.backgroundColor = [UIColor clearColor];
        _detailLabel.textColor = [RLVReceiveStyle mutedInkColor];
        _detailLabel.font = [UIFont systemFontOfSize:12.5];
        _detailLabel.lineBreakMode = NSLineBreakByTruncatingTail;

        _chevronLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _chevronLabel.backgroundColor = [UIColor clearColor];
        _chevronLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.32];
        _chevronLabel.font = [UIFont systemFontOfSize:26.0];
        _chevronLabel.textAlignment = NSTextAlignmentCenter;
        _chevronLabel.text = @"›";

        [_cardView addSubview:_nameLabel];
        [_cardView addSubview:_detailLabel];
        [_cardView addSubview:_chevronLabel];
        [self.contentView addSubview:_cardView];
    }
    return self;
}

- (void)layoutSubviews
{
    [super layoutSubviews];
    CGRect bounds = self.contentView.bounds;
    _cardView.frame = CGRectInset(bounds, 16.0, 5.0);
    CGFloat cardWidth = CGRectGetWidth(_cardView.bounds);
    CGFloat cardHeight = CGRectGetHeight(_cardView.bounds);

    CGFloat textX = 16.0;
    CGFloat chevronWidth = 16.0;
    CGFloat textWidth = MAX(1.0, cardWidth - textX - chevronWidth - 22.0);
    CGFloat midY = floor(cardHeight / 2.0);
    _nameLabel.frame = CGRectMake(textX, midY - 20.0, textWidth, 21.0);
    _detailLabel.frame = CGRectMake(textX, midY + 1.0, textWidth, 17.0);
    _chevronLabel.frame = CGRectMake(cardWidth - chevronWidth - 12.0, midY - 15.0,
        chevronWidth, 30.0);
}

- (void)setHighlighted:(BOOL)highlighted animated:(BOOL)animated
{
    [super setHighlighted:highlighted animated:animated];
    _cardView.backgroundColor = highlighted
        ? [RLVReceiveStyle cardHighlightedColor]
        : [RLVReceiveStyle cardColor];
}

- (void)configureWithName:(NSString *)name detail:(NSString *)detail
{
    _nameLabel.text = name;
    _detailLabel.text = detail;
    self.accessibilityLabel = name;
    self.accessibilityHint = detail;
    self.accessibilityTraits = UIAccessibilityTraitButton;
    self.isAccessibilityElement = YES;
}

@end

@interface RLVReceiveEmptyView : UIView
- (void)configureWithTitle:(NSString *)title
                    detail:(NSString *)detail
             showsSpinner:(BOOL)showsSpinner
               titleColor:(UIColor *)titleColor;
@end

@implementation RLVReceiveEmptyView {
    UILabel *_titleLabel;
    UILabel *_detailLabel;
    UIActivityIndicatorView *_spinner;
}

- (id)initWithFrame:(CGRect)frame
{
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];

        _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _titleLabel.backgroundColor = [UIColor clearColor];
        _titleLabel.textColor = [UIColor whiteColor];
        _titleLabel.font = [UIFont boldSystemFontOfSize:18.0];
        _titleLabel.textAlignment = NSTextAlignmentCenter;
        _titleLabel.numberOfLines = 0;

        _detailLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _detailLabel.backgroundColor = [UIColor clearColor];
        _detailLabel.textColor = [RLVReceiveStyle mutedInkColor];
        _detailLabel.font = [UIFont systemFontOfSize:13.0];
        _detailLabel.textAlignment = NSTextAlignmentCenter;
        _detailLabel.numberOfLines = 0;

        _spinner = [[UIActivityIndicatorView alloc]
            initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhite];

        [self addSubview:_titleLabel];
        [self addSubview:_detailLabel];
        [self addSubview:_spinner];
        _titleLabel.isAccessibilityElement = YES;
        _detailLabel.isAccessibilityElement = YES;
    }
    return self;
}

- (void)configureWithTitle:(NSString *)title
                    detail:(NSString *)detail
             showsSpinner:(BOOL)showsSpinner
               titleColor:(UIColor *)titleColor
{
    _titleLabel.text = title;
    _detailLabel.text = detail;
    _titleLabel.textColor = titleColor;
    if (showsSpinner) [_spinner startAnimating];
    else [_spinner stopAnimating];
    [self setNeedsLayout];
}

- (CGSize)sizeThatFits:(CGSize)size
{
    CGFloat width = size.width;
    CGSize titleSize = [_titleLabel sizeThatFits:CGSizeMake(width, CGFLOAT_MAX)];
    CGSize detailSize = [_detailLabel sizeThatFits:CGSizeMake(width, CGFLOAT_MAX)];
    CGFloat height = ceil(titleSize.height) + 8.0 + ceil(detailSize.height);
    if ([_spinner isAnimating]) height += 14.0 + 20.0;
    return CGSizeMake(width, height);
}

- (void)layoutSubviews
{
    [super layoutSubviews];
    CGFloat width = CGRectGetWidth(self.bounds);
    CGFloat y = 0.0;
    CGSize titleSize = [_titleLabel sizeThatFits:CGSizeMake(width, CGFLOAT_MAX)];
    CGFloat titleHeight = ceil(titleSize.height);
    _titleLabel.frame = CGRectMake(0.0, y, width, titleHeight);
    y += titleHeight + 8.0;

    CGSize detailSize = [_detailLabel sizeThatFits:CGSizeMake(width, CGFLOAT_MAX)];
    CGFloat detailHeight = ceil(detailSize.height);
    _detailLabel.frame = CGRectMake(0.0, y, width, detailHeight);
    y += detailHeight + 14.0;

    _spinner.frame = CGRectMake(floor((width - 20.0) / 2.0), y, 20.0, 20.0);
}

@end

@interface RLVReceiveSectionHeaderView : UIView
@property (nonatomic, assign, getter=isAnimating) BOOL animating;
@end

@implementation RLVReceiveSectionHeaderView {
    UILabel *_titleLabel;
    UIActivityIndicatorView *_spinner;
}

- (id)initWithFrame:(CGRect)frame
{
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _titleLabel.backgroundColor = [UIColor clearColor];
        _titleLabel.textColor = [UIColor colorWithWhite:0.62 alpha:1.0];
        _titleLabel.font = [UIFont boldSystemFontOfSize:13.0];
        _titleLabel.text = NSLocalizedString(@"transfer.receive.nearby", nil);

        _spinner = [[UIActivityIndicatorView alloc]
            initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhite];
        _spinner.hidesWhenStopped = YES;

        [self addSubview:_titleLabel];
        [self addSubview:_spinner];
    }
    return self;
}

- (void)setAnimating:(BOOL)animating
{
    _animating = animating;
    if (animating) [_spinner startAnimating];
    else [_spinner stopAnimating];
}

- (void)layoutSubviews
{
    [super layoutSubviews];
    CGFloat height = CGRectGetHeight(self.bounds);
    CGFloat width = CGRectGetWidth(self.bounds);
    CGFloat midY = height - 28.0;
    _titleLabel.frame = CGRectMake(20.0, midY - 9.0, MAX(1.0, width - 76.0), 18.0);
    _spinner.frame = CGRectMake(width - 18.0 - 16.0, midY - 8.0, 16.0, 16.0);
}

@end

@interface RLVReceiveFootnoteView : UIView
- (CGFloat)heightForWidth:(CGFloat)width;
@end

@implementation RLVReceiveFootnoteView {
    UILabel *_label;
}

- (id)initWithFrame:(CGRect)frame
{
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        _label = [[UILabel alloc] initWithFrame:CGRectZero];
        _label.backgroundColor = [UIColor clearColor];
        _label.textColor = [UIColor colorWithWhite:0.55 alpha:1.0];
        _label.font = [UIFont systemFontOfSize:12.0];
        _label.numberOfLines = 0;
        _label.text = NSLocalizedString(@"transfer.receive.devices_hint", nil);
        [self addSubview:_label];
    }
    return self;
}

- (CGFloat)heightForWidth:(CGFloat)width
{
    CGFloat textWidth = MAX(1.0, width - 40.0);
    CGSize size = [_label sizeThatFits:CGSizeMake(textWidth, CGFLOAT_MAX)];
    return 4.0 + ceil(size.height) + 16.0;
}

- (void)layoutSubviews
{
    [super layoutSubviews];
    CGFloat textWidth = MAX(1.0, CGRectGetWidth(self.bounds) - 40.0);
    CGSize size = [_label sizeThatFits:CGSizeMake(textWidth, CGFLOAT_MAX)];
    _label.frame = CGRectMake(20.0, 4.0, textWidth, ceil(size.height));
}

@end

@interface RLVReceiveViewController () <RLVTransferBrowserDelegate, UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, strong) RLVTransferBrowser *browser;
@property (nonatomic, strong) NSError *searchError;
@property (nonatomic, assign, getter=isActive) BOOL active;
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) RLVReceiveSectionHeaderView *sectionHeaderView;
@property (nonatomic, strong) RLVReceiveFootnoteView *footnoteView;
@property (nonatomic, strong) RLVReceiveEmptyView *emptyView;
@property (nonatomic, assign) CGFloat lastLayoutWidth;
@end

@implementation RLVReceiveViewController

- (id)init
{
    self = [super init];
    if (self) {
        _browser = [[RLVTransferBrowser alloc] initWithDelegate:self];
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
#if __IPHONE_OS_VERSION_MAX_ALLOWED >= 70000
    if ([self respondsToSelector:@selector(setEdgesForExtendedLayout:)]) {
        self.edgesForExtendedLayout = UIRectEdgeNone;
    }
#endif
    self.view.backgroundColor = [RLVReceiveStyle canvasColor];

    self.tableView = [[UITableView alloc] initWithFrame:self.view.bounds
        style:UITableViewStylePlain];
    self.tableView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.tableView.backgroundColor = [RLVReceiveStyle canvasColor];
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.tableView.rowHeight = RLVReceiveDeviceRowHeight;
    self.tableView.contentInset = UIEdgeInsetsMake(4.0, 0.0, 24.0, 0.0);
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    [self.tableView registerClass:[RLVReceiveDeviceCell class]
        forCellReuseIdentifier:RLVReceiveDeviceCellIdentifier];
    [self.view addSubview:self.tableView];

    self.sectionHeaderView = [[RLVReceiveSectionHeaderView alloc] initWithFrame:CGRectZero];
    self.footnoteView = [[RLVReceiveFootnoteView alloc] initWithFrame:CGRectZero];

    self.emptyView = [[RLVReceiveEmptyView alloc] initWithFrame:CGRectZero];
    self.emptyView.hidden = YES;
    [self.view addSubview:self.emptyView];

    [self reloadContent];
}

- (void)dealloc
{
    [_browser stop];
}

- (void)viewDidLayoutSubviews
{
    [super viewDidLayoutSubviews];
    self.tableView.frame = self.view.bounds;
    CGFloat width = CGRectGetWidth(self.view.bounds);
    if (fabs(width - self.lastLayoutWidth) > 0.5) {
        self.lastLayoutWidth = width;
        if (!self.tableView.hidden) [self.tableView reloadData];
    }
    [self layoutEmptyView];
}

- (void)layoutEmptyView
{
    if (self.emptyView.hidden) return;
    CGFloat viewWidth = CGRectGetWidth(self.view.bounds);
    CGFloat viewHeight = CGRectGetHeight(self.view.bounds);
    CGFloat width = MIN(MAX(1.0, viewWidth - 48.0), 320.0);
    CGSize size = [self.emptyView sizeThatFits:CGSizeMake(width, CGFLOAT_MAX)];
    CGFloat height = ceil(size.height);
    CGFloat x = floor((viewWidth - width) / 2.0);
    CGFloat y = MAX(20.0, floor((viewHeight - height) / 2.0) - 20.0);
    self.emptyView.frame = CGRectMake(x, y, width, height);
}

- (void)setActive:(BOOL)active
{
    if (_active == active) return;
    _active = active;
    if (active) {
        self.searchError = nil;
        [self.browser start];
    } else {
        [self.browser stop];
    }
    [self reloadContent];
}

- (void)reloadContent
{
    NSArray *cameras = self.browser.cameras;
    BOOL hasCameras = ([cameras count] > 0);
    self.sectionHeaderView.animating = (self.active && hasCameras);
    if (hasCameras) {
        self.emptyView.hidden = YES;
        self.tableView.hidden = NO;
        [self.tableView reloadData];
        return;
    }
    self.tableView.hidden = YES;
    [self.tableView reloadData];
    self.emptyView.hidden = NO;
    NSString *title = self.searchError
        ? [self.searchError localizedDescription]
        : NSLocalizedString(@"transfer.receive.searching", nil);
    BOOL showsSpinner = (self.active && self.searchError == nil);
    [self.emptyView configureWithTitle:title
        detail:NSLocalizedString(@"transfer.receive.devices_hint", nil)
        showsSpinner:showsSpinner
        titleColor:self.searchError ? [RLVReceiveStyle failureColor] : [UIColor whiteColor]];
    [self layoutEmptyView];
}

#pragma mark - RLVTransferBrowserDelegate

- (void)transferBrowserDidChangeCameras:(RLVTransferBrowser *)browser
{
    (void)browser;
    [self reloadContent];
}

- (void)transferBrowser:(RLVTransferBrowser *)browser didFailWithError:(NSError *)error
{
    (void)browser;
    self.searchError = error;
    [self reloadContent];
}

#pragma mark - UITableView

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView
{
    (void)tableView;
    return 1;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    (void)tableView;
    (void)section;
    return [self.browser.cameras count];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    RLVReceiveDeviceCell *cell = [tableView dequeueReusableCellWithIdentifier:
        RLVReceiveDeviceCellIdentifier forIndexPath:indexPath];
    RLVDiscoveredCamera *camera = [self.browser.cameras objectAtIndex:indexPath.row];
    [cell configureWithName:camera.name
        detail:NSLocalizedString(@"transfer.receive.device_row_hint", nil)];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.row >= (NSInteger)[self.browser.cameras count]) return;
    RLVDiscoveredCamera *camera = [self.browser.cameras objectAtIndex:indexPath.row];
    RLVRemoteDeviceViewController *controller =
        [[RLVRemoteDeviceViewController alloc] initWithCamera:camera];
    [self.navigationController pushViewController:controller animated:YES];
}

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section
{
    (void)tableView;
    (void)section;
    if ([self.browser.cameras count] == 0) return nil;
    return self.sectionHeaderView;
}

- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section
{
    (void)tableView;
    (void)section;
    return [self.browser.cameras count] > 0 ? 46.0 : 0.01;
}

- (UIView *)tableView:(UITableView *)tableView viewForFooterInSection:(NSInteger)section
{
    (void)tableView;
    (void)section;
    if ([self.browser.cameras count] == 0) return nil;
    return self.footnoteView;
}

- (CGFloat)tableView:(UITableView *)tableView heightForFooterInSection:(NSInteger)section
{
    (void)section;
    if ([self.browser.cameras count] == 0) return 0.01;
    return [self.footnoteView heightForWidth:CGRectGetWidth(tableView.bounds)];
}

@end
