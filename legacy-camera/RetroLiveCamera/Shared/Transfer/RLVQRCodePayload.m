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

static int RLVQRHexValue(uint8_t byte)
{
    if (byte >= '0' && byte <= '9') return (int)(byte - '0');
    if (byte >= 'a' && byte <= 'f') return (int)(byte - 'a' + 10);
    if (byte >= 'A' && byte <= 'F') return (int)(byte - 'A' + 10);
    return -1;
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

static NSString *RLVQRPercentDecodedName(NSString *value)
{
    NSData *utf8 = [value dataUsingEncoding:NSUTF8StringEncoding];
    if (utf8 == nil) return nil;
    const uint8_t *bytes = [utf8 bytes];
    NSUInteger length = [utf8 length];
    NSMutableData *decoded = [NSMutableData dataWithCapacity:length];
    for (NSUInteger index = 0; index < length; index++) {
        uint8_t byte = bytes[index];
        if (byte == '%') {
            if (index + 2 >= length) return nil;
            int high = RLVQRHexValue(bytes[index + 1]);
            int low = RLVQRHexValue(bytes[index + 2]);
            if (high < 0 || low < 0) return nil;
            uint8_t valueByte = (uint8_t)((high << 4) | low);
            if (valueByte < 0x20 || valueByte == 0x7F) return nil;
            [decoded appendBytes:&valueByte length:1];
            index += 2;
        } else {
            if (byte < 0x20 || byte == 0x7F) return nil;
            [decoded appendBytes:&byte length:1];
        }
    }
    if ([decoded length] == 0) return nil;
    NSString *result = [[NSString alloc] initWithData:decoded encoding:NSUTF8StringEncoding];
    if (result == nil || [result length] == 0) return nil;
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

static BOOL RLVQRParsePortString(NSString *string, NSUInteger *result)
{
    NSUInteger length = [string length];
    if (length == 0 || length > 5) return NO;
    if (length > 1 && [string characterAtIndex:0] == '0') return NO;
    NSUInteger value = 0;
    for (NSUInteger index = 0; index < length; index++) {
        unichar character = [string characterAtIndex:index];
        if (!RLVQRIsASCIIDigit(character)) return NO;
        value = value * 10 + (NSUInteger)(character - '0');
    }
    if (!RLVQRValidatedPort(value)) return NO;
    if (result) *result = value;
    return YES;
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

+ (RLVQRPairingPayload *)payloadWithString:(NSString *)string
{
    if (![string isKindOfClass:[NSString class]] || [string length] == 0) return nil;
    NSData *utf8 = [string dataUsingEncoding:NSUTF8StringEncoding];
    if (utf8 == nil || [utf8 length] > RLVQRPairingPayloadMaximumLength) return nil;
    const uint8_t *rawBytes = [utf8 bytes];
    for (NSUInteger index = 0; index < [utf8 length]; index++) {
        if (rawBytes[index] < 0x20 || rawBytes[index] == 0x7F) return nil;
    }
    NSString *prefix = @"retrolive://connect/";
    if (![string hasPrefix:prefix]) return nil;
    NSRange queryMark = [string rangeOfString:@"?" options:0 range:NSMakeRange([prefix length], [string length] - [prefix length])];
    if (queryMark.location == NSNotFound) return nil;
    NSString *path = [string substringWithRange:NSMakeRange([prefix length], queryMark.location - [prefix length])];
    NSString *query = [string substringFromIndex:queryMark.location + 1];
    if ([query length] == 0) return nil;
    NSArray *segments = [path componentsSeparatedByString:@"/"];
    if ([segments count] != 3) return nil;
    NSString *address = RLVQRValidatedIPv4Address([segments objectAtIndex:0]);
    NSUInteger port = 0;
    NSString *code = [segments objectAtIndex:2];
    if (address == nil || !RLVQRParsePortString([segments objectAtIndex:1], &port) ||
        RLVQRValidatedPairingCode(code) == nil) return nil;

    BOOL sawVersion = NO;
    BOOL sawName = NO;
    NSString *name = nil;
    NSArray *parameters = [query componentsSeparatedByString:@"&"];
    for (NSString *parameter in parameters) {
        NSRange equals = [parameter rangeOfString:@"="];
        if ([parameter length] == 0 || equals.location == NSNotFound || equals.location == 0) return nil;
        NSString *key = [parameter substringToIndex:equals.location];
        NSString *value = [parameter substringFromIndex:equals.location + 1];
        if ([key isEqualToString:@"v"]) {
            if (sawVersion || ![value isEqualToString:@"1"]) return nil;
            sawVersion = YES;
        } else if ([key isEqualToString:@"n"]) {
            if (sawName) return nil;
            sawName = YES;
            name = RLVQRPercentDecodedName(value);
            if (name == nil) return nil;
        }
    }
    if (!sawVersion) return nil;

    RLVQRPairingPayload *payload = [[RLVQRPairingPayload alloc] init];
    payload.ipv4Address = address;
    payload.port = port;
    payload.pairingCode = code;
    payload.deviceName = name;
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