#import <Foundation/Foundation.h>

/// Immutable QR Code module matrix. Modules are row-major, one byte per module: 1 = dark.
@interface RLVQRCodeMatrix : NSObject

@property (nonatomic, assign, readonly) NSUInteger version;
@property (nonatomic, assign, readonly) NSUInteger size;
@property (nonatomic, copy, readonly) NSData *moduleData;

- (BOOL)isDarkAtX:(NSUInteger)x y:(NSUInteger)y;

@end

/// Minimal QR Code Model 2 encoder: byte mode, error correction level M, versions 1-10.
/// The mask is chosen with the standard penalty rules and lowest-index tie-breaking.
@interface RLVQRCodeEncoder : NSObject

/// Returns the largest byte-mode payload length accepted for a version, or 0 when the version
/// is outside 1-10.
+ (NSUInteger)capacityForVersion:(NSUInteger)version;

/// Returns the module count per side for a version, or 0 when the version is outside 1-10.
+ (NSUInteger)sizeForVersion:(NSUInteger)version;

/// Returns the smallest version 1-10 that holds `byteCount` payload bytes, or 0 when it does not fit.
+ (NSUInteger)minimumVersionForByteCount:(NSUInteger)byteCount;

/// Encodes bytes into a deterministic module matrix. Returns nil when the payload does not fit
/// in versions 1-10 at error correction level M.
+ (RLVQRCodeMatrix *)encodeBytes:(NSData *)bytes;

@end