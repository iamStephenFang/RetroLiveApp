#import "RLVTransferViewController.h"
#import "RLVLayout.h"
#import "RLVTransferService.h"

@interface RLVTransferViewController ()
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UILabel *deviceLabel;
@property (nonatomic, strong) UILabel *codeLabel;
@property (nonatomic, strong) UILabel *noteLabel;
@property (nonatomic, strong) UIButton *actionButton;
@property (nonatomic, strong) UIView *contentView;
@property (nonatomic, strong) UIScrollView *scrollView;
@end

@implementation RLVTransferViewController

- (void)viewDidLoad
{
    [super viewDidLoad];
    if ([self respondsToSelector:@selector(setEdgesForExtendedLayout:)]) {
        self.edgesForExtendedLayout = UIRectEdgeNone;
    }
    self.title = NSLocalizedString(@"transfer.title", nil);
    self.view.backgroundColor = [UIColor colorWithWhite:0.08 alpha:1.0];
    self.statusLabel = [self labelWithFontSize:18.0];
    self.deviceLabel = [self labelWithFontSize:15.0];
    self.statusLabel.adjustsFontSizeToFitWidth = YES;
    self.statusLabel.minimumScaleFactor = 0.75;
    self.deviceLabel.adjustsFontSizeToFitWidth = YES;
    self.deviceLabel.minimumScaleFactor = 0.75;
    self.codeLabel = [self labelWithFontSize:42.0];
    self.codeLabel.font = [UIFont boldSystemFontOfSize:42.0];
    self.noteLabel = [self labelWithFontSize:14.0];
    self.noteLabel.numberOfLines = 0;
    self.noteLabel.textColor = [UIColor colorWithWhite:0.72 alpha:1.0];
#if RLV_CLASSIC
    self.actionButton = [UIButton buttonWithType:UIButtonTypeRoundedRect];
#else
    self.actionButton = RLVCreateMetalButton();
#endif
    self.actionButton.titleLabel.font = [UIFont boldSystemFontOfSize:18.0];
    [self.actionButton addTarget:self action:@selector(actionPressed:) forControlEvents:UIControlEventTouchUpInside];
    self.contentView = [[UIView alloc] initWithFrame:CGRectZero];
    self.scrollView = [[UIScrollView alloc] initWithFrame:CGRectZero];
    self.scrollView.alwaysBounceVertical = NO;
    [self.view addSubview:self.scrollView];
    [self.scrollView addSubview:self.contentView];
    [self.contentView addSubview:self.statusLabel];
    [self.contentView addSubview:self.deviceLabel];
    [self.contentView addSubview:self.codeLabel];
    [self.contentView addSubview:self.noteLabel];
    [self.contentView addSubview:self.actionButton];

    RLVPrepareViewsForAutoLayout(@[self.scrollView, self.contentView, self.statusLabel, self.deviceLabel,
        self.codeLabel, self.noteLabel, self.actionButton]);
    RLVPinViewToEdges(self.scrollView, self.view);
    RLVAddVisualConstraints(self.scrollView, @{@"content": self.contentView},
        @[@"H:|-16-[content]-16-|", @"V:|-20-[content]-20-|"]);
    [self.view addConstraint:[NSLayoutConstraint constraintWithItem:self.contentView
        attribute:NSLayoutAttributeWidth relatedBy:NSLayoutRelationEqual toItem:self.view
        attribute:NSLayoutAttributeWidth multiplier:1.0 constant:-32.0]];
    RLVAddVisualConstraints(self.contentView,
        @{@"status": self.statusLabel, @"device": self.deviceLabel, @"code": self.codeLabel,
          @"note": self.noteLabel, @"action": self.actionButton},
        @[@"H:|[status]|", @"H:|[device]|", @"H:|[code]|", @"H:|-8-[note]-8-|",
          @"H:|-24-[action]-24-|",
          @"V:|[status(28)]-14-[device(24)]-20-[code(58)]-20-[note(>=82)]-18-[action(48)]|"]);
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(updateContent)
        name:RLVTransferServiceDidChangeNotification object:nil];
    [self updateContent];
}

- (void)viewWillLayoutSubviews
{
    [super viewWillLayoutSubviews];
    self.noteLabel.preferredMaxLayoutWidth = MAX(1.0, CGRectGetWidth(self.view.bounds) - 48.0);
}

- (void)viewDidLayoutSubviews
{
    [super viewDidLayoutSubviews];
    CGFloat extra = MAX(0.0, (CGRectGetHeight(self.scrollView.bounds) - self.scrollView.contentSize.height) / 2.0);
    self.scrollView.contentInset = UIEdgeInsetsMake(extra, 0.0, extra, 0.0);
}

- (UILabel *)labelWithFontSize:(CGFloat)fontSize
{
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectZero];
    label.backgroundColor = [UIColor clearColor];
    label.textColor = [UIColor whiteColor];
    label.textAlignment = NSTextAlignmentCenter;
    label.font = [UIFont systemFontOfSize:fontSize];
    return label;
}

- (void)actionPressed:(id)sender
{
    (void)sender;
    RLVTransferService *service = [RLVTransferService sharedService];
    if (service.running) {
        [service stop];
    } else {
        NSError *error = nil;
        if (![service start:&error]) {
            UIAlertView *alert = [[UIAlertView alloc] initWithTitle:NSLocalizedString(@"transfer.error.title", nil)
                message:[error localizedDescription] delegate:nil cancelButtonTitle:NSLocalizedString(@"common.ok", nil)
                otherButtonTitles:nil];
            [alert show];
        }
    }
}

- (void)updateContent
{
    RLVTransferService *service = [RLVTransferService sharedService];
    if (service.running) {
        self.statusLabel.text = NSLocalizedString(@"transfer.status.on", nil);
        self.deviceLabel.text = service.pairedClientName
            ? [NSString stringWithFormat:NSLocalizedString(@"transfer.paired_device", nil), service.pairedClientName]
            : NSLocalizedString(@"transfer.waiting_for_device", nil);
        self.codeLabel.text = service.pairingCode;
        self.noteLabel.text = NSLocalizedString(service.pairedClientName ? @"transfer.note.paired" : @"transfer.note.on", nil);
        [self.actionButton setTitle:NSLocalizedString(@"transfer.stop", nil) forState:UIControlStateNormal];
    } else {
        self.statusLabel.text = NSLocalizedString(@"transfer.status.off", nil);
        self.deviceLabel.text = NSLocalizedString(@"transfer.no_device", nil);
        self.codeLabel.text = @"------";
        self.noteLabel.text = NSLocalizedString(@"transfer.note.off", nil);
        [self.actionButton setTitle:NSLocalizedString(@"transfer.start", nil) forState:UIControlStateNormal];
    }
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

@synthesize statusLabel = _statusLabel;
@synthesize deviceLabel = _deviceLabel;
@synthesize codeLabel = _codeLabel;
@synthesize noteLabel = _noteLabel;
@synthesize actionButton = _actionButton;
@synthesize contentView = _contentView;
@synthesize scrollView = _scrollView;

@end
