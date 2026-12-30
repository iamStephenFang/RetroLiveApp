#import "RLVSettingsViewController.h"
#import "RLVCameraFilter.h"
#import "RLVOnboardingViewController.h"
#import "RLVAssetStore.h"
#import "RLVStorageViewController.h"
#import "RLVSystemPhotoLibrary.h"
#import "RLVTransferService.h"

NSString * const RLVLibraryPreservesThumbnailAspectRatioDefaultsKey =
    @"RLVLibraryPreservesThumbnailAspectRatio";
NSString * const RLVLibraryAutomaticallyPlaysLivePhotosDefaultsKey =
    @"RLVLibraryAutomaticallyPlaysLivePhotos";

BOOL RLVLibraryPreservesThumbnailAspectRatio(void)
{
    return [[NSUserDefaults standardUserDefaults]
        boolForKey:RLVLibraryPreservesThumbnailAspectRatioDefaultsKey];
}

BOOL RLVLibraryAutomaticallyPlaysLivePhotos(void)
{
    return [[NSUserDefaults standardUserDefaults]
        boolForKey:RLVLibraryAutomaticallyPlaysLivePhotosDefaultsKey];
}

static BOOL RLVExperimentalFiltersEnabled(void)
{
    return [[NSUserDefaults standardUserDefaults]
        boolForKey:RLVExperimentalFiltersEnabledDefaultsKey];
}

static NSArray *RLVLanguageSubtags(NSString *identifier)
{
    return [[[(identifier ?: @"") lowercaseString]
        stringByReplacingOccurrencesOfString:@"_" withString:@"-"]
        componentsSeparatedByString:@"-"];
}

static NSString *RLVWebsiteLanguage(NSString *localization, NSArray *preferredLanguages, NSString *region)
{
    NSArray *language = RLVLanguageSubtags(localization);
    NSString *primary = [language count] ? [language objectAtIndex:0] : nil;
    if ([primary isEqualToString:@"zh"]) {
        if ([language containsObject:@"hans"]) return @"zh-Hans";
        BOOL traditional = [language containsObject:@"hant"] || [language containsObject:@"tw"] ||
            [language containsObject:@"hk"] || [language containsObject:@"mo"];
        if (!traditional) return @"zh-Hans";
        if ([language containsObject:@"hk"] || [language containsObject:@"mo"]) return @"zh-Hant-HK";
        if ([language containsObject:@"tw"]) return @"zh-Hant-TW";

        // Both camera targets share one Traditional Chinese localization.
        for (NSString *identifier in preferredLanguages) {
            NSArray *preferred = RLVLanguageSubtags(identifier);
            if (![[preferred objectAtIndex:0] isEqualToString:@"zh"] || [preferred containsObject:@"hans"]) continue;
            if ([preferred containsObject:@"hk"] || [preferred containsObject:@"mo"]) return @"zh-Hant-HK";
            if ([preferred containsObject:@"tw"]) return @"zh-Hant-TW";
        }
        NSString *country = [region uppercaseString];
        return ([country isEqualToString:@"HK"] || [country isEqualToString:@"MO"])
            ? @"zh-Hant-HK" : @"zh-Hant-TW";
    }
    if ([primary isEqualToString:@"fr"] || [primary isEqualToString:@"es"] ||
        [primary isEqualToString:@"ar"] || [primary isEqualToString:@"ja"]) return primary;
    return @"en";
}

static NSURL *RLVLocalizedWebsiteURL(NSString *path)
{
    // Keep this compatible with iOS 6: no NSURLQueryItem or newer locale APIs.
    NSArray *localizations = [[NSBundle mainBundle] preferredLocalizations];
    NSArray *preferredLanguages = [NSLocale preferredLanguages];
    NSString *localization = [localizations count] ? [localizations objectAtIndex:0] : nil;
    NSString *region = [[NSLocale currentLocale] objectForKey:NSLocaleCountryCode];
    NSString *language = RLVWebsiteLanguage(localization, preferredLanguages, region);
    return [NSURL URLWithString:[NSString stringWithFormat:@"https://retrolive.pages.dev%@?lang=%@", path, language]];
}

typedef NS_ENUM(NSInteger, RLVSettingsSection) {
    RLVSettingsSectionStorage = 0,
    RLVSettingsSectionLibrary,
    RLVSettingsSectionLivePhotos,
    RLVSettingsSectionExperimental,
    RLVSettingsSectionAbout,
    RLVSettingsSectionCount
};

typedef NS_ENUM(NSInteger, RLVAboutRow) {
    RLVAboutRowChanges = 0,
    RLVAboutRowPrivacy,
    RLVAboutRowWebsite,
    RLVAboutRowCount
};

@interface RLVSettingsViewController () <RLVOnboardingViewControllerDelegate>
@property (nonatomic, assign) BOOL offersLocationAccess;
@property (nonatomic, assign) BOOL storageUsageLoaded;
@property (nonatomic, assign) unsigned long long storageUsageBytes;
@property (nonatomic, assign) NSUInteger storageUsageGeneration;
- (void)reloadStorageUsage;
- (BOOL)showsExperimentalFiltersRow;
- (UITableViewCell *)switchCellWithTitle:(NSString *)title enabled:(BOOL)enabled
    action:(SEL)action reuseIdentifier:(NSString *)reuseIdentifier;
- (NSString *)titleForAboutRow:(RLVAboutRow)row;
- (NSURL *)URLForAboutRow:(RLVAboutRow)row;
@end

@implementation RLVSettingsViewController

- (id)init
{
    self = [super initWithStyle:UITableViewStyleGrouped];
    if (self) self.title = NSLocalizedString(@"settings.title", nil);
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
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    self.offersLocationAccess = [RLVOnboardingViewController shouldOfferLocationAccess];
    [self.tableView reloadData];
    [self reloadStorageUsage];
}

- (void)reloadStorageUsage
{
    NSUInteger generation = ++self.storageUsageGeneration;
    __weak RLVSettingsViewController *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        RLVStorageSnapshot snapshot = RLVReadStorageSnapshot();
        unsigned long long total = snapshot.valid ? RLVStorageRetroLiveBytes(snapshot) : 0;
        dispatch_async(dispatch_get_main_queue(), ^{
            RLVSettingsViewController *strongSelf = weakSelf;
            if (!strongSelf || strongSelf.storageUsageGeneration != generation) return;
            strongSelf.storageUsageBytes = total;
            strongSelf.storageUsageLoaded = snapshot.valid;
            [strongSelf.tableView reloadSections:[NSIndexSet indexSetWithIndex:RLVSettingsSectionStorage]
                withRowAnimation:UITableViewRowAnimationNone];
        });
    });
}

- (BOOL)showsExperimentalFiltersRow
{
    return RLVFiltersRequireExperimentalOptIn();
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView
{
    (void)tableView;
    return RLVSettingsSectionCount;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    (void)tableView;
    RLVSettingsSection sectionType = (RLVSettingsSection)section;
    if (sectionType == RLVSettingsSectionLibrary && self.offersLocationAccess) return 2;
    if (sectionType == RLVSettingsSectionExperimental) return [self showsExperimentalFiltersRow] ? 2 : 1;
    return sectionType == RLVSettingsSectionAbout ? RLVAboutRowCount : 1;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
    (void)tableView;
    RLVSettingsSection sectionType = (RLVSettingsSection)section;
    if (sectionType == RLVSettingsSectionStorage) return nil;
    if (sectionType == RLVSettingsSectionLibrary) return NSLocalizedString(@"settings.section.library", nil);
    if (sectionType == RLVSettingsSectionLivePhotos) return NSLocalizedString(@"settings.section.live", nil);
    if (sectionType == RLVSettingsSectionExperimental) return NSLocalizedString(@"settings.section.experimental", nil);
    return NSLocalizedString(@"settings.section.about", nil);
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
    (void)tableView;
    RLVSettingsSection sectionType = (RLVSettingsSection)section;
    if (sectionType == RLVSettingsSectionStorage) return nil;
    if (sectionType == RLVSettingsSectionLibrary) {
        return NSLocalizedString(@"settings.library.original_ratio.footer", nil);
    }
    if (sectionType == RLVSettingsSectionLivePhotos) {
        return NSLocalizedString(@"settings.live.autoplay.footer", nil);
    }
    if (sectionType == RLVSettingsSectionExperimental) {
        NSString *footer = NSLocalizedString(@"settings.experimental.photo_library.footer", nil);
        if ([self showsExperimentalFiltersRow]) {
            footer = [footer stringByAppendingFormat:@"\n\n%@",
                NSLocalizedString(@"settings.filters.experimental.footer", nil)];
        }
        return footer;
    }
    NSString *version = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"—";
    NSString *build = [[NSBundle mainBundle] objectForInfoDictionaryKey:(NSString *)kCFBundleVersionKey] ?: @"—";
    NSString *footer = [NSString stringWithFormat:NSLocalizedString(@"settings.about.version", nil), version, build];
#if RLV_PERFORMANCE_DIAGNOSTICS
    footer = [footer stringByAppendingString:@" (PERF)"];
#endif
    return footer;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    RLVSettingsSection sectionType = (RLVSettingsSection)indexPath.section;
    if (sectionType == RLVSettingsSectionStorage) {
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"StorageCell"];
        if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"StorageCell"];
        cell.textLabel.text = NSLocalizedString(@"settings.section.storage", nil);
        cell.detailTextLabel.text = self.storageUsageLoaded ? RLVStorageByteCount(self.storageUsageBytes) : @"—";
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return cell;
    }
    if (sectionType == RLVSettingsSectionLibrary) {
        if (indexPath.row == 1) {
            UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
            cell.textLabel.text = NSLocalizedString(@"onboarding.location.title", nil);
            cell.textLabel.numberOfLines = 2;
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            return cell;
        }
        return [self switchCellWithTitle:NSLocalizedString(@"settings.library.original_ratio", nil)
            enabled:RLVLibraryPreservesThumbnailAspectRatio() action:@selector(originalRatioChanged:)
            reuseIdentifier:@"OriginalRatioCell"];
    }
    if (sectionType == RLVSettingsSectionLivePhotos) {
        return [self switchCellWithTitle:NSLocalizedString(@"settings.live.autoplay", nil)
            enabled:RLVLibraryAutomaticallyPlaysLivePhotos() action:@selector(automaticPlaybackChanged:)
            reuseIdentifier:@"AutomaticPlaybackCell"];
    }
    if (sectionType == RLVSettingsSectionExperimental) {
        if (indexPath.row == 1) {
            return [self switchCellWithTitle:NSLocalizedString(@"settings.filters.experimental", nil)
                enabled:RLVExperimentalFiltersEnabled() action:@selector(experimentalFiltersChanged:)
                reuseIdentifier:@"ExperimentalFiltersCell"];
        }
        return [self switchCellWithTitle:NSLocalizedString(@"settings.experimental.photo_library", nil)
            enabled:RLVSystemPhotoTransferEnabled() action:@selector(experimentalPhotoTransferChanged:)
            reuseIdentifier:@"ExperimentalPhotoTransferCell"];
    }

    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"AboutCell"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"AboutCell"];
    cell.textLabel.text = [self titleForAboutRow:(RLVAboutRow)indexPath.row];
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}

- (NSString *)titleForAboutRow:(RLVAboutRow)row
{
    if (row == RLVAboutRowChanges) return NSLocalizedString(@"settings.about.changes", nil);
    if (row == RLVAboutRowPrivacy) return NSLocalizedString(@"settings.about.privacy", nil);
    return NSLocalizedString(@"settings.about.website", nil);
}

- (NSURL *)URLForAboutRow:(RLVAboutRow)row
{
    if (row == RLVAboutRowChanges) {
        return [NSURL URLWithString:@"https://github.com/iamStephenFang/RetroLive/releases"];
    }
    if (row == RLVAboutRowPrivacy) {
        return RLVLocalizedWebsiteURL(@"/privacy.html");
    }
    return RLVLocalizedWebsiteURL(@"/");
}

- (UITableViewCell *)switchCellWithTitle:(NSString *)title enabled:(BOOL)enabled
    action:(SEL)action reuseIdentifier:(NSString *)reuseIdentifier
{
    UITableViewCell *cell = [self.tableView dequeueReusableCellWithIdentifier:reuseIdentifier];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault
            reuseIdentifier:reuseIdentifier];
        UISwitch *toggle = [[UISwitch alloc] initWithFrame:CGRectZero];
        [toggle addTarget:self action:action forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = toggle;
    }
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    cell.textLabel.text = title;
    cell.textLabel.numberOfLines = 2;
    UISwitch *toggle = (UISwitch *)cell.accessoryView;
    toggle.on = enabled;
    toggle.accessibilityLabel = title;
    return cell;
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell
    forRowAtIndexPath:(NSIndexPath *)indexPath
{
    (void)tableView;
    (void)indexPath;
    // UITableView owns the grouped-cell outline. Changing state here keeps
    // iOS 6's native rounded groups instead of replacing the background view.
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
    RLVSettingsSection sectionType = (RLVSettingsSection)section;
    if (![view isKindOfClass:[UITableViewHeaderFooterView class]]) return;
    UITableViewHeaderFooterView *footer = (UITableViewHeaderFooterView *)view;
    footer.textLabel.textColor = [UIColor colorWithWhite:0.68 alpha:1.0];
    footer.textLabel.shadowColor = [UIColor clearColor];
    footer.textLabel.shadowOffset = CGSizeZero;
    footer.textLabel.textAlignment = sectionType == RLVSettingsSectionAbout
        ? NSTextAlignmentCenter : NSTextAlignmentLeft;
}

- (void)originalRatioChanged:(UISwitch *)sender
{
    [[NSUserDefaults standardUserDefaults] setBool:sender.isOn
        forKey:RLVLibraryPreservesThumbnailAspectRatioDefaultsKey];
}

- (void)automaticPlaybackChanged:(UISwitch *)sender
{
    [[NSUserDefaults standardUserDefaults] setBool:sender.isOn
        forKey:RLVLibraryAutomaticallyPlaysLivePhotosDefaultsKey];
}

- (void)experimentalPhotoTransferChanged:(UISwitch *)sender
{
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults setBool:sender.isOn forKey:RLVSystemPhotoTransferEnabledDefaultsKey];
    [defaults synchronize];
    RLVTransferService *service = [RLVTransferService sharedService];
    if (service.running) [service stop];
    if (!sender.isOn) return;
    __weak RLVSettingsViewController *weakSelf = self;
    [RLVSystemPhotoLibrary requestAccessWithCompletion:^(BOOL granted) {
        if (granted) return;
        RLVSettingsViewController *strongSelf = weakSelf;
        if (!strongSelf) return;
        UIAlertView *alert = [[UIAlertView alloc] initWithTitle:
            NSLocalizedString(@"settings.experimental.photo_library.denied.title", nil)
            message:NSLocalizedString(@"settings.experimental.photo_library.denied.message", nil)
            delegate:nil cancelButtonTitle:NSLocalizedString(@"common.ok", nil) otherButtonTitles:nil];
        [alert show];
    }];
}

- (void)experimentalFiltersChanged:(UISwitch *)sender
{
    [[NSUserDefaults standardUserDefaults] setBool:sender.isOn
        forKey:RLVExperimentalFiltersEnabledDefaultsKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    RLVSettingsSection sectionType = (RLVSettingsSection)indexPath.section;
    if (sectionType == RLVSettingsSectionStorage) {
        RLVStorageViewController *storage = [[RLVStorageViewController alloc] init];
        storage.hidesBottomBarWhenPushed = YES;
        [self.navigationController pushViewController:storage animated:YES];
        return;
    }
    if (sectionType == RLVSettingsSectionLibrary && indexPath.row == 1) {
        RLVOnboardingViewController *location = [[RLVOnboardingViewController alloc] initForLocation];
        location.delegate = self;
        [self presentViewController:location animated:YES completion:nil];
        return;
    }
    if (sectionType != RLVSettingsSectionAbout) return;
    NSURL *URL = [self URLForAboutRow:(RLVAboutRow)indexPath.row];
    if (URL) [[UIApplication sharedApplication] openURL:URL];
}

- (void)onboardingViewControllerDidFinish:(RLVOnboardingViewController *)viewController
{
    [viewController dismissViewControllerAnimated:YES completion:nil];
}

@end
