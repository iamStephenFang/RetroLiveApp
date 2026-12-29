#import <Foundation/Foundation.h>

@class RLVTransferBrowser;

/// A resolved RetroLive camera advertising `_retrolive._tcp.` on the local network.
@interface RLVDiscoveredCamera : NSObject
@property (nonatomic, copy, readonly) NSString *name;
@property (nonatomic, copy, readonly) NSString *host;
@property (nonatomic, assign, readonly) NSUInteger port;
@end

@protocol RLVTransferBrowserDelegate <NSObject>
/// Called on the main thread whenever the discovered camera list changes.
- (void)transferBrowserDidChangeCameras:(RLVTransferBrowser *)browser;
@optional
/// Called on the main thread when the service search cannot start.
- (void)transferBrowser:(RLVTransferBrowser *)browser didFailWithError:(NSError *)error;
@end

/// Browses Bonjour for RetroLive cameras and resolves their IPv4 addresses.
/// Call `start` and `stop` on the main thread; delegate callbacks also arrive on the main thread.
@interface RLVTransferBrowser : NSObject

@property (nonatomic, weak, readonly) id<RLVTransferBrowserDelegate> delegate;
/// Snapshot sorted case-insensitively by service name.
@property (nonatomic, copy, readonly) NSArray *cameras;

- (id)initWithDelegate:(id<RLVTransferBrowserDelegate>)delegate;
- (void)start;
- (void)stop;

@end