#import <UIKit/UIKit.h>

/// Lists RetroLive cameras advertising the read-only transfer service on the local network.
@interface RLVReceiveViewController : UITableViewController

- (id)init;
/// Starts or stops Bonjour browsing and reloads the camera list when activated.
- (void)setActive:(BOOL)active;

@end
