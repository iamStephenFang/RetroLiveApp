#import "RLVQRCodePayload.h"

const NSUInteger RLVQRPairingPayloadMaximumLength = 512;

@interface RLVQRPairingPayload ()
@property (nonatomic, copy, readwrite) NSString *ipv4Address;
@property (nonatomic, assign, readwrite) NSUInteger port;
@property (nonatomic, copy, readwrite) NSString *pairingCode;
@property (nonatomic, copy, readwrite) NSString *deviceName;
@end

static BOOL RLVQRIsASCIIDigit(unichar character)
{
    return character >= '0' && character <= '9';
}

static BOOL RLVQRIsUnreservedByte(uint8_t byte)
{
    return (byte >= 'A' && byte <= 'Z') || (byte >= 'a' && byte <= 'z') ||
           (byte >= '0' && byte <= '9') || byte == '-' || byte == '.' || byte == '_' || byte == '~';
}

static NSString *RLVQRPercentEncodedName(NSString *name)
{
    if ([name length] == 0) return nil;
    NSData *utf8 = [name dataUsingEncoding:NSUTF8StringEncoding];
    if (utf8 == nil || [utf8 length] == 0) return nil;
    const uint8_t *bytes = [utf8 bytes];
    NSMutableString *result = [NSMutableString string];
    for (NSUInteger index = 0; index < [utf8 length]; index++) {
        uint8_t byte = bytes[index];
        if (byte < 0x20 || byte == 0x7F) return nil;
        if (RLVQRIsUnreservedByte(byte)) {
            [result appendFormat:@"%c", (unichar)byte];
        } else {
            [result appendFormat:@"%%%02X", (unsigned int)byte];
        }
    }
    return result;
}

static NSString *RLVQRValidatedIPv4Address(NSString *address)
{
    if (![address isKindOfClass:[NSString class]] || [address length] == 0) return nil;
    NSArray *octets = [address componentsSeparatedByString:@"."];
    if ([octets count] != 4) return nil;
    for (NSString *octet in octets) {
        NSUInteger length = [octet length];
        if (length == 0 || length > 3) return nil;
        if (length > 1 && [octet characterAtIndex:0] == '0') return nil;
        NSUInteger value = 0;
        for (NSUInteger index = 0; index < length; index++) {
            unichar character = [octet characterAtIndex:index];
            if (!RLVQRIsASCIIDigit(character)) return nil;
            value = value * 10 + (NSUInteger)(character - '0');
        }
        if (value > 255) return nil;
    }
    return address;
}

static BOOL RLVQRValidatedPort(NSUInteger port)
{
    return port >= 1 && port <= 65535;
}

static NSString *RLVQRValidatedPairingCode(NSString *code)
{
    if (![code isKindOfClass:[NSString class]] || [code length] != 6) return nil;
    for (NSUInteger index = 0; index < 6; index++) {
        if (!RLVQRIsASCIIDigit([code characterAtIndex:index])) return nil;
    }
    return code;
}

@implementation RLVQRPairingPayload

+ (RLVQRPairingPayload *)payloadWithIPv4Address:(NSString *)address
                                           port:(NSUInteger)port
                                           code:(NSString *)code
                                           name:(NSString *)name
{
    NSString *validatedAddress = RLVQRValidatedIPv4Address(address);
    NSString *validatedCode = RLVQRValidatedPairingCode(code);
    if (validatedAddress == nil || validatedCode == nil || !RLVQRValidatedPort(port)) return nil;
    NSString *normalizedName = nil;
    if ([name isKindOfClass:[NSString class]] && [name length] > 0) {
        if (RLVQRPercentEncodedName(name) == nil) return nil;
        normalizedName = name;
    }
    RLVQRPairingPayload *payload = [[RLVQRPairingPayload alloc] init];
    payload.ipv4Address = validatedAddress;
    payload.port = port;
    payload.pairingCode = validatedCode;
    payload.deviceName = normalizedName;
    if ([[payload stringValue] lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > RLVQRPairingPayloadMaximumLength) return nil;
    return payload;
}

- (NSString *)stringValue
{
    NSMutableString *result = [NSMutableString stringWithFormat:@"retrolive://connect/%@/%lu/%@?v=1",
        self.ipv4Address, (unsigned long)self.port, self.pairingCode];
    if ([self.deviceName length] > 0) {
        NSString *encoded = RLVQRPercentEncodedName(self.deviceName);
        if (encoded != nil) [result appendFormat:@"&n=%@", encoded];
    }
    return result;
}

@end