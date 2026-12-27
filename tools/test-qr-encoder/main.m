#import <Foundation/Foundation.h>
#import "RLVQRCodeEncoder.h"
#import "RLVQRCodePayload.h"

static void RLVAssert(BOOL condition, NSString *message)
{
    if (!condition) {
        fprintf(stderr, "FAIL %s\n", [message UTF8String]);
        exit(1);
    }
}

static NSString *RLVMatrixString(RLVQRCodeMatrix *matrix)
{
    NSMutableString *result = [NSMutableString stringWithCapacity:matrix.size * (matrix.size + 1)];
    for (NSUInteger y = 0; y < matrix.size; y++) {
        for (NSUInteger x = 0; x < matrix.size; x++) {
            [result appendString:[matrix isDarkAtX:x y:y] ? @"1" : @"0"];
        }
        if (y + 1 < matrix.size) [result appendString:@"\n"];
    }
    return result;
}

static void RLVAssertMatchesGolden(NSString *payload, NSString *goldenName)
{
    NSData *data = [payload dataUsingEncoding:NSUTF8StringEncoding];
    RLVQRCodeMatrix *first = [RLVQRCodeEncoder encodeBytes:data];
    RLVQRCodeMatrix *second = [RLVQRCodeEncoder encodeBytes:data];
    RLVAssert(first != nil && second != nil, [NSString stringWithFormat:@"encode %@", goldenName]);
    RLVAssert(first.version == second.version && first.size == second.size &&
              [first.moduleData isEqualToData:second.moduleData],
              [NSString stringWithFormat:@"deterministic output %@", goldenName]);

    NSString *sourceDirectory = [[NSString stringWithUTF8String:__FILE__] stringByDeletingLastPathComponent];
    NSString *goldenPath = [[sourceDirectory stringByAppendingPathComponent:@"golden"]
        stringByAppendingPathComponent:goldenName];
    NSError *error = nil;
    NSString *contents = [NSString stringWithContentsOfFile:goldenPath encoding:NSUTF8StringEncoding error:&error];
    RLVAssert(contents != nil, [NSString stringWithFormat:@"read golden %@: %@", goldenName, error]);

    NSArray<NSString *> *lines = [contents componentsSeparatedByString:@"\n"];
    NSMutableArray<NSString *> *metadata = [NSMutableArray array];
    NSMutableArray<NSString *> *rows = [NSMutableArray array];
    for (NSString *line in lines) {
        if (line.length == 0) continue;
        if ([line hasPrefix:@"#"]) {
            [metadata addObject:line];
        } else {
            [rows addObject:line];
        }
    }
    RLVAssert([metadata containsObject:[@"# payload: " stringByAppendingString:payload]],
              [NSString stringWithFormat:@"golden payload %@", goldenName]);
    RLVAssert([metadata containsObject:[NSString stringWithFormat:@"# version: %lu", (unsigned long)first.version]],
              [NSString stringWithFormat:@"golden version %@", goldenName]);
    RLVAssert([metadata containsObject:[NSString stringWithFormat:@"# size: %lu", (unsigned long)first.size]],
              [NSString stringWithFormat:@"golden size %@", goldenName]);
    RLVAssert(rows.count == first.size, [NSString stringWithFormat:@"golden row count %@", goldenName]);
    for (NSString *row in rows) {
        RLVAssert(row.length == first.size, [NSString stringWithFormat:@"golden row width %@", goldenName]);
    }
    NSString *expected = [rows componentsJoinedByString:@"\n"];
    RLVAssert([RLVMatrixString(first) isEqualToString:expected],
              [NSString stringWithFormat:@"golden matrix %@", goldenName]);
}

int main(void)
{
    @autoreleasepool {
        // Payload builder: canonical output, percent-encoded name, and rejected inputs.
        NSString *canonical = @"retrolive://connect/192.168.1.20/8080/482913?v=1&n=RetroLive-1A2B";
        RLVQRPairingPayload *built = [RLVQRPairingPayload payloadWithIPv4Address:@"192.168.1.20"
                                                                            port:8080
                                                                            code:@"482913"
                                                                            name:@"RetroLive-1A2B"];
        RLVAssert(built != nil && [[built stringValue] isEqualToString:canonical], @"builder canonical");
        RLVQRPairingPayload *builtEncoded = [RLVQRPairingPayload payloadWithIPv4Address:@"192.168.100.254"
                                                                                  port:8080
                                                                                  code:@"123456"
                                                                                  name:@"Stephen's iPhone 4S — 旧手机"];
        RLVAssert(builtEncoded != nil && [[builtEncoded stringValue] isEqualToString:
            @"retrolive://connect/192.168.100.254/8080/123456?v=1&n=Stephen%27s%20iPhone%204S%20%E2%80%94%20%E6%97%A7%E6%89%8B%E6%9C%BA"],
            @"builder percent encoding");

        RLVAssert([RLVQRPairingPayload payloadWithIPv4Address:@"192.168.1.256" port:8080 code:@"123456" name:nil] == nil,
                  @"builder rejects octet > 255");
        RLVAssert([RLVQRPairingPayload payloadWithIPv4Address:@"192.168.1.01" port:8080 code:@"123456" name:nil] == nil,
                  @"builder rejects leading zero octet");
        RLVAssert([RLVQRPairingPayload payloadWithIPv4Address:@"192.168.1" port:8080 code:@"123456" name:nil] == nil,
                  @"builder rejects three octets");
        RLVAssert([RLVQRPairingPayload payloadWithIPv4Address:@"2001:db8::1" port:8080 code:@"123456" name:nil] == nil,
                  @"builder rejects IPv6");
        RLVAssert([RLVQRPairingPayload payloadWithIPv4Address:@"192.168.1.2" port:0 code:@"123456" name:nil] == nil,
                  @"builder rejects port zero");
        RLVAssert([RLVQRPairingPayload payloadWithIPv4Address:@"192.168.1.2" port:65536 code:@"123456" name:nil] == nil,
                  @"builder rejects port > 65535");
        RLVAssert([RLVQRPairingPayload payloadWithIPv4Address:@"192.168.1.2" port:8080 code:@"12345" name:nil] == nil,
                  @"builder rejects short code");
        RLVAssert([RLVQRPairingPayload payloadWithIPv4Address:@"192.168.1.2" port:8080 code:@"12345a" name:nil] == nil,
                  @"builder rejects non-digit code");
        RLVQRPairingPayload *emptyNameBuilt = [RLVQRPairingPayload payloadWithIPv4Address:@"192.168.1.2"
                                                                                     port:8080
                                                                                     code:@"123456"
                                                                                     name:@""];
        RLVAssert(emptyNameBuilt != nil && [[emptyNameBuilt stringValue] isEqualToString:
            @"retrolive://connect/192.168.1.2/8080/123456?v=1"], @"builder treats empty name as absent");
        RLVAssert([RLVQRPairingPayload payloadWithIPv4Address:@"192.168.1.2" port:8080 code:@"123456"
            name:[@"" stringByPaddingToLength:RLVQRPairingPayloadMaximumLength withString:@"b" startingAtIndex:0]] == nil,
            @"builder rejects oversized name");

        // Version tables for byte mode, error correction M.
        const NSUInteger capacities[10] = {14, 26, 42, 62, 84, 106, 122, 152, 180, 213};
        const NSUInteger sizes[10] = {21, 25, 29, 33, 37, 41, 45, 49, 53, 57};
        for (NSUInteger version = 1; version <= 10; version++) {
            NSUInteger capacity = capacities[version - 1];
            RLVAssert([RLVQRCodeEncoder capacityForVersion:version] == capacity,
                      [NSString stringWithFormat:@"capacity v%lu", (unsigned long)version]);
            RLVAssert([RLVQRCodeEncoder sizeForVersion:version] == sizes[version - 1],
                      [NSString stringWithFormat:@"size v%lu", (unsigned long)version]);
            RLVAssert([RLVQRCodeEncoder minimumVersionForByteCount:capacity] == version,
                      [NSString stringWithFormat:@"capacity boundary v%lu", (unsigned long)version]);
            if (version > 1) {
                RLVAssert([RLVQRCodeEncoder minimumVersionForByteCount:capacities[version - 2] + 1] == version,
                          [NSString stringWithFormat:@"minimum version v%lu", (unsigned long)version]);
            }
            NSMutableData *data = [NSMutableData dataWithLength:capacity];
            RLVQRCodeMatrix *matrix = [RLVQRCodeEncoder encodeBytes:data];
            RLVAssert(matrix != nil && matrix.version == version && matrix.size == sizes[version - 1] &&
                      matrix.moduleData.length == matrix.size * matrix.size,
                      [NSString stringWithFormat:@"encode full capacity v%lu", (unsigned long)version]);
            RLVAssert(![matrix isDarkAtX:matrix.size y:0] && ![matrix isDarkAtX:0 y:matrix.size],
                      [NSString stringWithFormat:@"out-of-bounds lookup v%lu", (unsigned long)version]);
        }
        RLVAssert([RLVQRCodeEncoder capacityForVersion:0] == 0 && [RLVQRCodeEncoder capacityForVersion:11] == 0,
                  @"capacity outside version range");
        RLVAssert([RLVQRCodeEncoder sizeForVersion:0] == 0 && [RLVQRCodeEncoder sizeForVersion:11] == 0,
                  @"size outside version range");
        RLVAssert([RLVQRCodeEncoder minimumVersionForByteCount:0] == 1, @"empty payload version 1");
        RLVAssert([RLVQRCodeEncoder minimumVersionForByteCount:213] == 10, @"maximum capacity version 10");
        RLVAssert([RLVQRCodeEncoder minimumVersionForByteCount:214] == 0, @"over capacity rejected");
        RLVAssert([RLVQRCodeEncoder encodeBytes:[NSMutableData dataWithLength:214]] == nil,
                  @"encode over capacity rejected");
        RLVAssert([RLVQRCodeEncoder encodeBytes:nil] == nil, @"encode nil rejected");

        // Deterministic golden matrices, including a percent-encoded display name.
        RLVAssertMatchesGolden(canonical, @"short.txt");
        RLVAssertMatchesGolden(
            @"retrolive://connect/192.168.100.254/8080/123456?v=1&n=Stephen%27s%20iPhone%204S%20%E2%80%94%20%E6%97%A7%E6%89%8B%E6%9C%BA",
            @"encoded-name.txt");

        printf("PASS qr encoder: payload builder, version tables, deterministic golden matrices\n");
    }
    return 0;
}