#import "RLVTransferBrowser.h"

#include <arpa/inet.h>
#include <netinet/in.h>

static NSString *RLVTransferIPv4AddressForService(NSNetService *service)
{
    for (NSData *addressData in [service addresses]) {
        if ([addressData length] < sizeof(struct sockaddr_in)) continue;
        const struct sockaddr *address = (const struct sockaddr *)[addressData bytes];
        if (address->sa_family != AF_INET) continue;
        const struct sockaddr_in *ipv4 = (const struct sockaddr_in *)address;
        char buffer[INET_ADDRSTRLEN];
        if (inet_ntop(AF_INET, &ipv4->sin_addr, buffer, sizeof(buffer))) {
            return [NSString stringWithUTF8String:buffer];
        }
    }
    return nil;
}

@interface RLVDiscoveredCamera ()
@property (nonatomic, copy, readwrite) NSString *name;
@property (nonatomic, copy, readwrite) NSString *host;
@property (nonatomic, assign, readwrite) NSUInteger port;
@end

@implementation RLVDiscoveredCamera
@synthesize name = _name;
@synthesize host = _host;
@synthesize port = _port;
@end

@interface RLVTransferBrowser () <NSNetServiceBrowserDelegate, NSNetServiceDelegate>
@property (nonatomic, weak, readwrite) id<RLVTransferBrowserDelegate> delegate;
@property (nonatomic, copy, readwrite) NSArray *cameras;
@property (nonatomic, assign) BOOL searching;
@property (nonatomic, strong) NSNetServiceBrowser *browser;
@property (nonatomic, strong) NSMutableDictionary *pendingServices;
@property (nonatomic, strong) NSMutableDictionary *resolvedCamerasByName;
@end

@implementation RLVTransferBrowser

- (id)initWithDelegate:(id<RLVTransferBrowserDelegate>)delegate
{
    self = [super init];
    if (self) {
        _delegate = delegate;
        _cameras = [NSArray array];
        _pendingServices = [NSMutableDictionary dictionary];
        _resolvedCamerasByName = [NSMutableDictionary dictionary];
    }
    return self;
}

- (void)start
{
    if (self.searching) return;
    self.searching = YES;
    BOOL hadCameras = [self.cameras count] > 0;
    [self.pendingServices removeAllObjects];
    [self.resolvedCamerasByName removeAllObjects];
    self.cameras = [NSArray array];
    if (hadCameras && [self.delegate respondsToSelector:@selector(transferBrowserDidChangeCameras:)]) {
        [self.delegate transferBrowserDidChangeCameras:self];
    }
    self.browser = [[NSNetServiceBrowser alloc] init];
    self.browser.delegate = self;
    [self.browser searchForServicesOfType:@"_retrolive._tcp." inDomain:@""];
}

- (void)stop
{
    if (!self.searching) return;
    self.searching = NO;
    self.browser.delegate = nil;
    [self.browser stop];
    self.browser = nil;
    for (NSNetService *service in [self.pendingServices allValues]) {
        service.delegate = nil;
        [service stop];
    }
    [self.pendingServices removeAllObjects];
    [self.resolvedCamerasByName removeAllObjects];
    self.cameras = [NSArray array];
}

- (void)publishCameras
{
    NSArray *sorted = [[self.resolvedCamerasByName allValues]
        sortedArrayUsingComparator:^NSComparisonResult(RLVDiscoveredCamera *first, RLVDiscoveredCamera *second) {
            NSComparisonResult result = [first.name caseInsensitiveCompare:second.name];
            if (result != NSOrderedSame) return result;
            return [first.host compare:second.host];
        }];
    self.cameras = [NSArray arrayWithArray:sorted];
    id<RLVTransferBrowserDelegate> delegate = self.delegate;
    if ([delegate respondsToSelector:@selector(transferBrowserDidChangeCameras:)]) {
        [delegate transferBrowserDidChangeCameras:self];
    }
}

- (void)netServiceBrowser:(NSNetServiceBrowser *)browser didFindService:(NSNetService *)service
    moreComing:(BOOL)moreComing
{
    (void)browser;
    (void)moreComing;
    if (!self.searching) return;
    NSString *name = service.name;
    if ([name length] == 0) return;
    NSNetService *pending = [self.pendingServices objectForKey:name];
    if (pending && pending != service) {
        pending.delegate = nil;
        [pending stop];
    }
    service.delegate = self;
    [self.pendingServices setObject:service forKey:name];
    [service resolveWithTimeout:8.0];
}

- (void)netServiceBrowser:(NSNetServiceBrowser *)browser didRemoveService:(NSNetService *)service
    moreComing:(BOOL)moreComing
{
    (void)browser;
    (void)moreComing;
    NSString *name = service.name;
    if ([name length] == 0) return;
    NSNetService *pending = [self.pendingServices objectForKey:name];
    if (pending) {
        pending.delegate = nil;
        [pending stop];
        [self.pendingServices removeObjectForKey:name];
    }
    if ([self.resolvedCamerasByName objectForKey:name]) {
        [self.resolvedCamerasByName removeObjectForKey:name];
        [self publishCameras];
    }
}

- (void)netServiceBrowser:(NSNetServiceBrowser *)browser didNotSearch:(NSDictionary *)errorDict
{
    (void)browser;
    if (!self.searching) return;
    self.searching = NO;
    self.browser = nil;
    NSDictionary *userInfo = [NSDictionary dictionaryWithObject:NSLocalizedString(
        @"transfer.client.error.connection", nil) forKey:NSLocalizedDescriptionKey];
    NSError *error = [NSError errorWithDomain:@"com.retrolive.transfer-browser" code:1 userInfo:userInfo];
    id<RLVTransferBrowserDelegate> delegate = self.delegate;
    if ([delegate respondsToSelector:@selector(transferBrowser:didFailWithError:)]) {
        [delegate transferBrowser:self didFailWithError:error];
    }
}

- (void)netServiceDidResolveAddress:(NSNetService *)service
{
    NSString *name = service.name;
    if (!self.searching || [self.pendingServices objectForKey:name] != service) return;
    [self.pendingServices removeObjectForKey:name];
    NSString *host = RLVTransferIPv4AddressForService(service);
    if (!host || service.port <= 0) return;
    RLVDiscoveredCamera *camera = [[RLVDiscoveredCamera alloc] init];
    camera.name = name;
    camera.host = host;
    camera.port = (NSUInteger)service.port;
    [self.resolvedCamerasByName setObject:camera forKey:name];
    [self publishCameras];
}

- (void)netService:(NSNetService *)service didNotResolve:(NSDictionary *)errorDict
{
    (void)errorDict;
    NSString *name = service.name;
    if ([self.pendingServices objectForKey:name] == service) {
        [self.pendingServices removeObjectForKey:name];
    }
}

@end