#import <UIKit/UIKit.h>

/// Point-in-time device storage totals used by the camera's storage pages.
typedef struct {
    unsigned long long totalBytes;
    unsigned long long freeBytes;
    unsigned long long appBytes;
    unsigned long long libraryBytes;
    BOOL valid;
} RLVStorageSnapshot;

/// Reads the device filesystem totals plus RetroLive's app bundle and asset store usage.
///
/// - Note: Performs filesystem enumeration; call away from the main thread.
/// - Returns: A snapshot with `valid` set only when the filesystem volume could be read.
RLVStorageSnapshot RLVReadStorageSnapshot(void);
/// Sums the app bundle and local store bytes RetroLive accounts for, saturating on overflow.
unsigned long long RLVStorageRetroLiveBytes(RLVStorageSnapshot snapshot);
/// Formats a byte count with the decimal file style shared with the system storage screens.
NSString *RLVStorageByteCount(unsigned long long bytes);

/// Secondary storage page: device overview card and per-photo asset usage.
@interface RLVStorageViewController : UITableViewController
@end