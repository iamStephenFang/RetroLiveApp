#import <Foundation/Foundation.h>

/// Maximum UTF-8 length of a pairing payload accepted by the parser.
extern const NSUInteger RLVQRPairingPayloadMaximumLength;

/// Value object for the `retrolive://connect/<ipv4>/<port>/<code>?v=1&n=<name>` pairing payload.
/// The payload carries no credentials; it only describes where the camera listens and the
/// current six-digit pairing code.
@interface RLVQRPairingPayload : NSObject

@property (nonatomic, copy, readonly) NSString *ipv4Address;
@property (nonatomic, assign, readonly) NSUInteger port;
@property (nonatomic, copy, readonly) NSString *pairingCode;
/// Percent-decoded camera display name, or nil when the optional `n` parameter is absent.
@property (nonatomic, copy, readonly) NSString *deviceName;

/// Builds a payload from already-validated camera state. Returns nil when the address, port,
/// or code does not satisfy the payload contract. An empty name is treated as absent.
+ (RLVQRPairingPayload *)payloadWithIPv4Address:(NSString *)address
                                           port:(NSUInteger)port
                                           code:(NSString *)code
                                           name:(NSString *)name;

/// Strictly parses a payload string. Returns nil for malformed schemes, addresses, ports,
/// codes, versions, percent escapes, or empty names.
+ (RLVQRPairingPayload *)payloadWithString:(NSString *)string;

/// Canonical URL string with a percent-encoded name.
- (NSString *)stringValue;

@end