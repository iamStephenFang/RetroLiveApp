#import "RLVRemoteDeviceViewController.h"
#import "RLVAssetStore.h"
#import "RLVLayout.h"
#import "RLVTransferBrowser.h"
#import "RLVTransferClient.h"

static BOOL RLVReceiveIsSixDigitCode(NSString *value)
{
    if ([value length] != 6) return NO;
    for (NSUInteger index = 0; index < 6; index++) {
        unichar character = [value characterAtIndex:index];
        if (character < '0' || character > '9') return NO;
    }
    return YES;
}

@interface RLVRemoteDeviceViewController () <UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate>
@property (nonatomic, strong) RLVDiscoveredCamera *camera;
@property (nonatomic, strong) RLVTransferClient *client;
@property (nonatomic, strong) RLVRemoteDeviceInfo *deviceInfo;
@property (nonatomic, strong) NSArray *summaries;
@property (nonatomic, strong) NSMutableSet *localAssetIds;
@property (nonatomic, strong) NSMutableSet *failedAssetIds;
@property (nonatomic, copy) NSString *importingAssetId;
@property (nonatomic, assign) double importProgress;
@property (nonatomic, assign) BOOL savingAsset;
@property (nonatomic, strong) NSDateFormatter *dateFormatter;
@property (nonatomic, strong) NSURL *sessionDirectoryURL;
@property (nonatomic, assign) BOOL connecting;

@property (nonatomic, strong) UIView *pairingView;
@property (nonatomic, strong) UILabel *hintLabel;
@property (nonatomic, strong) UITextField *codeField;
@property (nonatomic, strong) UIButton *connectButton;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UITableView *tableView;
@end

@implementation RLVRemoteDeviceViewController

- (id)initWithCamera:(RLVDiscoveredCamera *)camera
{
    self = [super init];
    if (self) {
        _camera = camera;
        _client = [[RLVTransferClient alloc] initWithHost:camera.host port:camera.port];
        _summaries = [NSArray array];
        _localAssetIds = [NSMutableSet set];
        _failedAssetIds = [NSMutableSet set];
        self.title = camera.name;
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
    self.view.backgroundColor = backgroundColor;

    self.tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleGrouped];
    self.tableView.hidden = YES;
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    self.tableView.backgroundColor = backgroundColor;
    // UITableViewStyleGrouped installs a textured background view on iOS 6,
    // which otherwise covers backgroundColor and breaks the dark app theme.
    UIView *backgroundView = [[UIView alloc] initWithFrame:CGRectZero];
    backgroundView.backgroundColor = backgroundColor;
    self.tableView.backgroundView = backgroundView;
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;

    self.pairingView = [[UIView alloc] initWithFrame:CGRectZero];
    self.hintLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.hintLabel.backgroundColor = [UIColor clearColor];
    self.hintLabel.textColor = [UIColor colorWithWhite:0.78 alpha:1.0];
    self.hintLabel.font = [UIFont systemFontOfSize:14.0];
    self.hintLabel.textAlignment = NSTextAlignmentCenter;
    self.hintLabel.numberOfLines = 0;
    self.hintLabel.text = NSLocalizedString(@"transfer.receive.code_hint", nil);

    self.codeField = [[UITextField alloc] initWithFrame:CGRectZero];
    self.codeField.borderStyle = UITextBorderStyleRoundedRect;
    self.codeField.backgroundColor = [UIColor whiteColor];
    self.codeField.textColor = [UIColor blackColor];
    self.codeField.font = [UIFont boldSystemFontOfSize:30.0];
    self.codeField.textAlignment = NSTextAlignmentCenter;
    self.codeField.keyboardType = UIKeyboardTypeNumberPad;
    self.codeField.autocorrectionType = UITextAutocorrectionTypeNo;
    self.codeField.autocapitalizationType = UITextAutocapitalizationTypeNone;
    self.codeField.placeholder = NSLocalizedString(@"transfer.receive.code_placeholder", nil);
    self.codeField.accessibilityLabel = NSLocalizedString(@"transfer.receive.code_placeholder", nil);
    self.codeField.delegate = self;
    [self.codeField addTarget:self action:@selector(codeChanged:)
        forControlEvents:UIControlEventEditingChanged];

#if RLV_CLASSIC
    self.connectButton = [UIButton buttonWithType:UIButtonTypeRoundedRect];
#else
    self.connectButton = RLVCreateMetalButton();
#endif
    self.connectButton.titleLabel.font = [UIFont boldSystemFontOfSize:18.0];
    [self.connectButton setTitle:NSLocalizedString(@"transfer.receive.connect", nil)
        forState:UIControlStateNormal];
    [self.connectButton addTarget:self action:@selector(connectPressed:)
        forControlEvents:UIControlEventTouchUpInside];
    self.connectButton.enabled = NO;

    self.spinner = [[UIActivityIndicatorView alloc]
        initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhite];
    self.spinner.hidesWhenStopped = YES;
    self.statusLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.statusLabel.backgroundColor = [UIColor clearColor];
    self.statusLabel.textColor = [UIColor colorWithWhite:0.72 alpha:1.0];
    self.statusLabel.font = [UIFont systemFontOfSize:14.0];
    self.statusLabel.textAlignment = NSTextAlignmentCenter;
    self.statusLabel.numberOfLines = 0;
    self.statusLabel.text = @" ";

    [self.view addSubview:self.tableView];
    [self.view addSubview:self.pairingView];
    [self.pairingView addSubview:self.hintLabel];
    [self.pairingView addSubview:self.codeField];
    [self.pairingView addSubview:self.connectButton];
    [self.pairingView addSubview:self.spinner];
    [self.pairingView addSubview:self.statusLabel];

    RLVPrepareViewsForAutoLayout(@[self.tableView, self.pairingView, self.hintLabel, self.codeField,
        self.connectButton, self.spinner, self.statusLabel]);
    RLVPinViewToEdges(self.tableView, self.view);
    RLVPinViewToEdges(self.pairingView, self.view);
    RLVAddVisualConstraints(self.pairingView,
        @{@"hint": self.hintLabel, @"field": self.codeField, @"connect": self.connectButton,
          @"spinner": self.spinner, @"status": self.statusLabel},
        @[@"H:|-24-[hint]-24-|", @"H:|-40-[field]-40-|", @"H:|-40-[connect]-40-|",
          @"H:|-24-[status]-24-|", @"V:|-16-[hint]", @"V:[hint]-12-[field(48)]",
          @"V:[field]-12-[connect(46)]", @"V:[connect]-14-[spinner(20)]", @"V:[spinner]-8-[status]"]);
    [self.pairingView addConstraint:[NSLayoutConstraint constraintWithItem:self.spinner
        attribute:NSLayoutAttributeCenterX relatedBy:NSLayoutRelationEqual toItem:self.pairingView
        attribute:NSLayoutAttributeCenterX multiplier:1.0 constant:0.0]];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(storeDidChange:)
        name:RLVAssetStoreDidChangeNotification object:nil];
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    if (_sessionDirectoryURL) {
        [[NSFileManager defaultManager] removeItemAtURL:_sessionDirectoryURL error:NULL];
    }
}

- (void)viewWillLayoutSubviews
{
    [super viewWillLayoutSubviews];
    self.hintLabel.preferredMaxLayoutWidth = MAX(1.0, CGRectGetWidth(self.view.bounds) - 48.0);
    self.statusLabel.preferredMaxLayoutWidth = MAX(1.0, CGRectGetWidth(self.view.bounds) - 48.0);
}

- (NSURL *)sessionDirectoryURL
{
    if (!_sessionDirectoryURL) {
        NSString *name = [NSString stringWithFormat:@"RetroLiveReceive-%@", [[NSUUID UUID] UUIDString]];
        _sessionDirectoryURL = [NSURL fileURLWithPath:
            [NSTemporaryDirectory() stringByAppendingPathComponent:name] isDirectory:YES];
        [[NSFileManager defaultManager] createDirectoryAtURL:_sessionDirectoryURL
            withIntermediateDirectories:YES attributes:nil error:NULL];
    }
    return _sessionDirectoryURL;
}

#pragma mark - Pairing

- (BOOL)textField:(UITextField *)textField shouldChangeCharactersInRange:(NSRange)range
    replacementString:(NSString *)string
{
    for (NSUInteger index = 0; index < [string length]; index++) {
        unichar character = [string characterAtIndex:index];
        if (character < '0' || character > '9') return NO;
    }
    NSString *current = textField.text ?: @"";
    NSString *updated = [current stringByReplacingCharactersInRange:range withString:string];
    return [updated length] <= 6;
}

- (void)codeChanged:(UITextField *)textField
{
    NSString *digits = @"";
    for (NSUInteger index = 0; index < [textField.text length]; index++) {
        unichar character = [textField.text characterAtIndex:index];
        if (character >= '0' && character <= '9') digits = [digits stringByAppendingFormat:@"%C", character];
    }
    if ([digits length] > 6) digits = [digits substringToIndex:6];
    if (![digits isEqualToString:textField.text]) textField.text = digits;
    self.connectButton.enabled = RLVReceiveIsSixDigitCode(digits) && !self.connecting;
}

- (void)connectPressed:(id)sender
{
    (void)sender;
    if (self.connecting) return;
    NSString *code = self.codeField.text ?: @"";
    if (!RLVReceiveIsSixDigitCode(code)) return;
    [self.codeField resignFirstResponder];
    self.connecting = YES;
    self.codeField.enabled = NO;
    self.connectButton.enabled = NO;
    self.statusLabel.text = NSLocalizedString(@"transfer.receive.status_connecting", nil);
    [self.spinner startAnimating];
    NSString *clientName = [[UIDevice currentDevice] name];
    if ([clientName length] == 0) clientName = @"RetroLive";
    if ([clientName length] > 100) clientName = [clientName substringToIndex:100];
    __weak RLVRemoteDeviceViewController *weakSelf = self;
    [self.client pairWithCode:code clientName:clientName completion:^(NSError *error) {
        RLVRemoteDeviceViewController *strongSelf = weakSelf;
        if (!strongSelf) return;
        if (error) {
            [strongSelf pairingDidFailWithError:error];
            return;
        }
        [strongSelf fetchDeviceInfo];
    }];
}

- (void)pairingDidFailWithError:(NSError *)error
{
    self.connecting = NO;
    self.codeField.enabled = YES;
    self.connectButton.enabled = RLVReceiveIsSixDigitCode(self.codeField.text);
    [self.spinner stopAnimating];
    self.statusLabel.text = [error localizedDescription];
}

- (void)fetchDeviceInfo
{
    self.statusLabel.text = NSLocalizedString(@"transfer.receive.status_loading", nil);
    __weak RLVRemoteDeviceViewController *weakSelf = self;
    [self.client fetchDeviceInfoWithCompletion:^(RLVRemoteDeviceInfo *deviceInfo, NSError *error) {
        RLVRemoteDeviceViewController *strongSelf = weakSelf;
        if (!strongSelf) return;
        if (error) {
            if ([error.domain isEqualToString:RLVTransferClientErrorDomain] &&
                error.code == RLVTransferClientErrorUnauthorized) {
                NSString *message = NSLocalizedString(@"transfer.receive.session_expired", nil);
                [strongSelf returnToPairingPhaseWithMessage:message
                    alertTitle:NSLocalizedString(@"transfer.receive.error_title", nil)];
            } else {
                [strongSelf pairingDidFailWithError:error];
            }
            return;
        }
        strongSelf.deviceInfo = deviceInfo;
        [strongSelf fetchAssetSummaries];
    }];
}

- (void)fetchAssetSummaries
{
    __weak RLVRemoteDeviceViewController *weakSelf = self;
    [self.client fetchAssetSummariesWithCompletion:^(NSArray *summaries, NSError *error) {
        RLVRemoteDeviceViewController *strongSelf = weakSelf;
        if (!strongSelf) return;
        if (error) {
            if ([error.domain isEqualToString:RLVTransferClientErrorDomain] &&
                error.code == RLVTransferClientErrorUnauthorized) {
                NSString *message = NSLocalizedString(@"transfer.receive.session_expired", nil);
                [strongSelf returnToPairingPhaseWithMessage:message
                    alertTitle:NSLocalizedString(@"transfer.receive.error_title", nil)];
            } else {
                [strongSelf pairingDidFailWithError:error];
            }
            return;
        }
        strongSelf.summaries = summaries ?: [NSArray array];
        [strongSelf enterAssetListPhase];
    }];
}

- (void)enterAssetListPhase
{
    self.connecting = NO;
    self.codeField.enabled = YES;
    [self.spinner stopAnimating];
    self.pairingView.hidden = YES;
    self.tableView.hidden = NO;
    self.failedAssetIds = [NSMutableSet set];
    self.importingAssetId = nil;
    self.importProgress = 0.0;
    self.savingAsset = NO;
    [self reloadLocalAssetIds];
    [self.tableView reloadData];
}

- (void)returnToPairingPhaseWithMessage:(NSString *)message alertTitle:(NSString *)alertTitle
{
    self.connecting = NO;
    self.codeField.enabled = YES;
    self.codeField.text = @"";
    self.connectButton.enabled = NO;
    [self.spinner stopAnimating];
    self.deviceInfo = nil;
    self.summaries = [NSArray array];
    self.importingAssetId = nil;
    self.importProgress = 0.0;
    self.savingAsset = NO;
    self.tableView.hidden = YES;
    self.pairingView.hidden = NO;
    self.statusLabel.text = message;
    if (alertTitle) {
        UIAlertView *alert = [[UIAlertView alloc] initWithTitle:alertTitle message:message
            delegate:nil cancelButtonTitle:NSLocalizedString(@"common.ok", nil)
            otherButtonTitles:nil];
        [alert show];
    }
}

#pragma mark - Asset List

- (void)reloadLocalAssetIds
{
    NSMutableSet *updated = [NSMutableSet set];
    for (RLVAsset *asset in [[RLVAssetStore sharedStore] loadAssets:NULL]) {
        [updated addObject:asset.assetId];
    }
    self.localAssetIds = updated;
}

- (void)storeDidChange:(NSNotification *)notification
{
    (void)notification;
    if (self.tableView.hidden) return;
    [self reloadLocalAssetIds];
    [self.tableView reloadData];
}

- (NSString *)dateStringForDate:(NSDate *)date
{
    if (!self.dateFormatter) {
        self.dateFormatter = [[NSDateFormatter alloc] init];
        self.dateFormatter.dateStyle = NSDateFormatterMediumStyle;
        self.dateFormatter.timeStyle = NSDateFormatterShortStyle;
    }
    return [self.dateFormatter stringFromDate:date];
}

- (NSString *)statusTextForSummary:(RLVRemoteAssetSummary *)summary
{
    if (self.importingAssetId && [self.importingAssetId isEqualToString:summary.assetId]) {
        if (self.savingAsset) return NSLocalizedString(@"transfer.receive.status_saving", nil);
        NSInteger percent = (NSInteger)(self.importProgress * 100.0);
        if (percent < 0) percent = 0;
        if (percent > 100) percent = 100;
        return [NSString stringWithFormat:
            NSLocalizedString(@"transfer.receive.status_importing", nil), (int)percent];
    }
    if ([self.localAssetIds containsObject:summary.assetId]) {
        return NSLocalizedString(@"transfer.receive.status_imported", nil);
    }
    if ([self.failedAssetIds containsObject:summary.assetId]) {
        return NSLocalizedString(@"transfer.receive.status_failed", nil);
    }
    return NSLocalizedString(@"transfer.receive.status_pending", nil);
}

- (NSString *)detailTextForSummary:(RLVRemoteAssetSummary *)summary
{
    NSString *type = summary.hasMotion
        ? NSLocalizedString(@"transfer.receive.asset_live", nil)
        : NSLocalizedString(@"transfer.receive.asset_photo", nil);
    return [NSString stringWithFormat:NSLocalizedString(@"transfer.receive.asset_detail", nil),
        type, [self statusTextForSummary:summary]];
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
    return [self.summaries count];
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
    (void)tableView;
    (void)section;
    if (!self.deviceInfo) return nil;
    return [NSString stringWithFormat:NSLocalizedString(@"transfer.receive.device_summary", nil),
        self.deviceInfo.modelIdentifier, self.deviceInfo.systemVersion];
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
    (void)tableView;
    (void)section;
    if ([self.summaries count] == 0) {
        return NSLocalizedString(@"transfer.receive.assets_empty", nil);
    }
    return NSLocalizedString(@"transfer.receive.assets_hint", nil);
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    static NSString *identifier = @"RemoteAssetCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:identifier];
    }
    RLVRemoteAssetSummary *summary = [self.summaries objectAtIndex:indexPath.row];
    cell.textLabel.text = [self dateStringForDate:summary.createdAt];
    cell.detailTextLabel.text = [self detailTextForSummary:summary];
    cell.selectionStyle = ([self.localAssetIds containsObject:summary.assetId] ||
        self.importingAssetId != nil) ? UITableViewCellSelectionStyleNone : UITableViewCellSelectionStyleBlue;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    RLVRemoteAssetSummary *summary = [self.summaries objectAtIndex:indexPath.row];
    if ([self.localAssetIds containsObject:summary.assetId] || self.importingAssetId != nil) return;
    [self beginImportForSummary:summary];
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

- (void)reloadSummaryWithAssetId:(NSString *)assetId
{
    NSUInteger row = NSNotFound;
    for (NSUInteger index = 0; index < [self.summaries count]; index++) {
        if ([[[self.summaries objectAtIndex:index] assetId] isEqualToString:assetId]) {
            row = index;
            break;
        }
    }
    if (row == NSNotFound) return;
    NSIndexPath *indexPath = [NSIndexPath indexPathForRow:(NSInteger)row inSection:0];
    if ([[self.tableView indexPathsForVisibleRows] containsObject:indexPath]) {
        [self.tableView reloadRowsAtIndexPaths:[NSArray arrayWithObject:indexPath]
            withRowAnimation:UITableViewRowAnimationNone];
    }
}

- (void)beginImportForSummary:(RLVRemoteAssetSummary *)summary
{
    NSString *assetId = summary.assetId;
    [self.failedAssetIds removeObject:assetId];
    self.importingAssetId = assetId;
    self.importProgress = 0.0;
    self.savingAsset = NO;
    [self reloadSummaryWithAssetId:assetId];
    __weak RLVRemoteDeviceViewController *weakSelf = self;
    [self.client downloadAssetWithAssetId:assetId toDirectoryURL:self.sessionDirectoryURL
        progress:^(double progress) {
            RLVRemoteDeviceViewController *strongSelf = weakSelf;
            if (!strongSelf || ![strongSelf.importingAssetId isEqualToString:assetId]) return;
            strongSelf.importProgress = progress;
            [strongSelf reloadSummaryWithAssetId:assetId];
        } completion:^(NSData *manifestData, NSError *error) {
            (void)manifestData;
            RLVRemoteDeviceViewController *strongSelf = weakSelf;
            if (!strongSelf || ![strongSelf.importingAssetId isEqualToString:assetId]) return;
            if (error) {
                [strongSelf importDidFailWithError:error assetId:assetId];
                return;
            }
            [strongSelf commitImportedAssetId:assetId];
        }];
}

- (void)commitImportedAssetId:(NSString *)assetId
{
    self.savingAsset = YES;
    [self reloadSummaryWithAssetId:assetId];
    NSURL *assetDirectory = [self.sessionDirectoryURL URLByAppendingPathComponent:assetId isDirectory:YES];
    __weak RLVRemoteDeviceViewController *weakSelf = self;
    [[RLVAssetStore sharedStore] importAssetFromDirectoryURL:assetDirectory
        completion:^(RLVAsset *asset, NSError *error) {
            RLVRemoteDeviceViewController *strongSelf = weakSelf;
            if (!strongSelf) return;
            if (error) {
                if ([[RLVAssetStore sharedStore] loadAssetWithIdentifier:assetId error:NULL]) {
                    [[NSFileManager defaultManager] removeItemAtURL:assetDirectory error:NULL];
                    [strongSelf.localAssetIds addObject:assetId];
                    [strongSelf finishImportForAssetId:assetId];
                } else {
                    [strongSelf importDidFailWithError:error assetId:assetId];
                }
                return;
            }
            (void)asset;
            [strongSelf.localAssetIds addObject:assetId];
            [strongSelf finishImportForAssetId:assetId];
        }];
}

- (void)finishImportForAssetId:(NSString *)assetId
{
    self.importingAssetId = nil;
    self.importProgress = 0.0;
    self.savingAsset = NO;
    [self.failedAssetIds removeObject:assetId];
    [self reloadSummaryWithAssetId:assetId];
}

- (void)importDidFailWithError:(NSError *)error assetId:(NSString *)assetId
{
    self.importingAssetId = nil;
    self.importProgress = 0.0;
    self.savingAsset = NO;
    if ([error.domain isEqualToString:RLVTransferClientErrorDomain] &&
        error.code == RLVTransferClientErrorUnauthorized) {
        NSString *message = NSLocalizedString(@"transfer.receive.session_expired", nil);
        [self returnToPairingPhaseWithMessage:message
            alertTitle:NSLocalizedString(@"transfer.receive.error_title", nil)];
        return;
    }
    if (assetId) {
        [self.failedAssetIds addObject:assetId];
        [self reloadSummaryWithAssetId:assetId];
    }
    UIAlertView *alert = [[UIAlertView alloc]
        initWithTitle:NSLocalizedString(@"transfer.receive.error_title", nil)
        message:[error localizedDescription] delegate:nil
        cancelButtonTitle:NSLocalizedString(@"common.ok", nil) otherButtonTitles:nil];
    [alert show];
}

@end