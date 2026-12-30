#import "RLVReceiveViewController.h"
#import "RLVRemoteDeviceViewController.h"
#import "RLVTransferBrowser.h"

@interface RLVReceiveViewController () <RLVTransferBrowserDelegate>
@property (nonatomic, strong) RLVTransferBrowser *browser;
@property (nonatomic, strong) NSError *searchError;
@property (nonatomic, assign, getter=isActive) BOOL active;
@end

@implementation RLVReceiveViewController

- (id)init
{
    self = [super initWithStyle:UITableViewStyleGrouped];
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
    UIColor *backgroundColor = [UIColor colorWithWhite:0.08 alpha:1.0];
    self.tableView.backgroundColor = backgroundColor;
    // UITableViewStyleGrouped installs a textured background view on iOS 6,
    // which otherwise covers backgroundColor and breaks the dark app theme.
    UIView *backgroundView = [[UIView alloc] initWithFrame:self.tableView.bounds];
    backgroundView.backgroundColor = backgroundColor;
    self.tableView.backgroundView = backgroundView;
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
}

- (void)dealloc
{
    [_browser stop];
}

- (void)setActive:(BOOL)active
{
    if (_active == active) return;
    _active = active;
    if (active) {
        self.searchError = nil;
        [self.browser start];
        [self.tableView reloadData];
    } else {
        [self.browser stop];
    }
}

- (void)transferBrowserDidChangeCameras:(RLVTransferBrowser *)browser
{
    (void)browser;
    [self.tableView reloadData];
}

- (void)transferBrowser:(RLVTransferBrowser *)browser didFailWithError:(NSError *)error
{
    (void)browser;
    self.searchError = error;
    [self.tableView reloadData];
}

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

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
    (void)tableView;
    (void)section;
    if ([self.browser.cameras count] > 0) return nil;
    return self.searchError
        ? [self.searchError localizedDescription]
        : NSLocalizedString(@"transfer.receive.searching", nil);
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
    (void)tableView;
    (void)section;
    return NSLocalizedString(@"transfer.receive.devices_hint", nil);
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    static NSString *identifier = @"CameraCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:identifier];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }
    RLVDiscoveredCamera *camera = [self.browser.cameras objectAtIndex:indexPath.row];
    cell.textLabel.text = camera.name;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    RLVDiscoveredCamera *camera = [self.browser.cameras objectAtIndex:indexPath.row];
    RLVRemoteDeviceViewController *controller = [[RLVRemoteDeviceViewController alloc] initWithCamera:camera];
    [self.navigationController pushViewController:controller animated:YES];
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell
    forRowAtIndexPath:(NSIndexPath *)indexPath
{
    (void)tableView;
    (void)indexPath;
    cell.backgroundColor = [UIColor colorWithWhite:0.14 alpha:1.0];
    cell.textLabel.textColor = [UIColor whiteColor];
    cell.textLabel.backgroundColor = [UIColor clearColor];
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