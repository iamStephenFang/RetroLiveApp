#import "RLVQRCodeEncoder.h"
#import <stdlib.h>
#import <string.h>

static const NSUInteger RLVQRMinimumVersion = 1;
static const NSUInteger RLVQRMaximumVersion = 10;

// Version 1-10 tables for error correction level M.
static const NSUInteger RLVQRTotalCodewords[10] = {26, 44, 70, 100, 134, 172, 196, 242, 292, 346};
static const NSUInteger RLVQRECCodewordsPerBlock[10] = {10, 16, 26, 18, 24, 16, 18, 22, 22, 26};

typedef struct {
    NSUInteger count;
    NSUInteger dataCodewords;
} RLVQRBlockGroup;

static const RLVQRBlockGroup RLVQRBlockGroups[10][2] = {
    {{1, 16}, {0, 0}},
    {{1, 28}, {0, 0}},
    {{1, 44}, {0, 0}},
    {{2, 32}, {0, 0}},
    {{2, 43}, {0, 0}},
    {{4, 27}, {0, 0}},
    {{4, 31}, {0, 0}},
    {{2, 38}, {2, 39}},
    {{3, 36}, {2, 37}},
    {{4, 43}, {1, 44}},
};

static const NSUInteger RLVQRAlignmentCount[10] = {0, 2, 2, 2, 2, 2, 3, 3, 3, 3};
static const NSUInteger RLVQRAlignmentCenters[10][3] = {
    {0, 0, 0},
    {6, 18, 0},
    {6, 22, 0},
    {6, 26, 0},
    {6, 30, 0},
    {6, 34, 0},
    {6, 22, 38},
    {6, 24, 42},
    {6, 26, 46},
    {6, 28, 50},
};

typedef struct {
    uint8_t exp[512];
    uint8_t log[256];
} RLVQRGaloisField;

typedef struct {
    uint8_t *bytes;
    NSUInteger capacityBits;
    NSUInteger bitLength;
} RLVQRBitBuffer;

@interface RLVQRCodeMatrix ()
@property (nonatomic, assign, readwrite) NSUInteger version;
@property (nonatomic, assign, readwrite) NSUInteger size;
@property (nonatomic, copy, readwrite) NSData *moduleData;
@end

@implementation RLVQRCodeMatrix

- (BOOL)isDarkAtX:(NSUInteger)x y:(NSUInteger)y
{
    if (x >= self.size || y >= self.size) return NO;
    const uint8_t *modules = [self.moduleData bytes];
    return modules[y * self.size + x] != 0;
}

@end

static void RLVQRGaloisFieldInit(RLVQRGaloisField *field)
{
    memset(field, 0, sizeof(*field));
    unsigned int value = 1;
    for (NSUInteger index = 0; index < 255; index++) {
        field->exp[index] = (uint8_t)value;
        field->log[value] = (uint8_t)index;
        value <<= 1;
        if (value & 0x100) value ^= 0x11D;
    }
    for (NSUInteger index = 255; index < 512; index++) {
        field->exp[index] = field->exp[index - 255];
    }
}

static uint8_t RLVQRGaloisFieldMultiply(const RLVQRGaloisField *field, uint8_t a, uint8_t b)
{
    if (a == 0 || b == 0) return 0;
    return field->exp[(NSUInteger)field->log[a] + (NSUInteger)field->log[b]];
}

static void RLVQRBuildGenerator(const RLVQRGaloisField *field, NSUInteger degree, uint8_t *result)
{
    memset(result, 0, degree);
    result[degree - 1] = 1;
    uint8_t root = 1;
    for (NSUInteger i = 0; i < degree; i++) {
        for (NSUInteger j = 0; j < degree; j++) {
            result[j] = RLVQRGaloisFieldMultiply(field, result[j], root);
            if (j + 1 < degree) result[j] ^= result[j + 1];
        }
        root = RLVQRGaloisFieldMultiply(field, root, 0x02);
    }
}

static void RLVQRComputeEC(const RLVQRGaloisField *field, const uint8_t *generator, NSUInteger degree,
                           const uint8_t *data, NSUInteger length, uint8_t *ec)
{
    memset(ec, 0, degree);
    for (NSUInteger i = 0; i < length; i++) {
        uint8_t factor = data[i] ^ ec[0];
        for (NSUInteger j = 0; j + 1 < degree; j++) ec[j] = ec[j + 1];
        ec[degree - 1] = 0;
        for (NSUInteger j = 0; j < degree; j++) {
            ec[j] ^= RLVQRGaloisFieldMultiply(field, generator[j], factor);
        }
    }
}

static void RLVQRAppendBits(RLVQRBitBuffer *buffer, uint32_t value, NSUInteger count)
{
    for (NSUInteger i = count; i > 0; i--) {
        if (buffer->bitLength >= buffer->capacityBits) return;
        if ((value >> (i - 1)) & 1U) {
            buffer->bytes[buffer->bitLength >> 3] |= (uint8_t)(1U << (7 - (buffer->bitLength & 7)));
        }
        buffer->bitLength++;
    }
}

static void RLVQRSetFunction(uint8_t *modules, uint8_t *isFunction, NSUInteger size,
                             NSInteger x, NSInteger y, BOOL dark)
{
    if (x < 0 || y < 0 || (NSUInteger)x >= size || (NSUInteger)y >= size) return;
    NSUInteger index = (NSUInteger)y * size + (NSUInteger)x;
    modules[index] = dark ? 1 : 0;
    isFunction[index] = 1;
}

static void RLVQRDrawFinder(uint8_t *modules, uint8_t *isFunction, NSUInteger size,
                            NSInteger centerX, NSInteger centerY)
{
    for (NSInteger dy = -4; dy <= 4; dy++) {
        for (NSInteger dx = -4; dx <= 4; dx++) {
            NSInteger distance = labs(dx) > labs(dy) ? labs(dx) : labs(dy);
            BOOL dark = distance != 2 && distance != 4;
            RLVQRSetFunction(modules, isFunction, size, centerX + dx, centerY + dy, dark);
        }
    }
}

static void RLVQRDrawAlignment(uint8_t *modules, uint8_t *isFunction, NSUInteger size,
                               NSInteger centerX, NSInteger centerY)
{
    for (NSInteger dy = -2; dy <= 2; dy++) {
        for (NSInteger dx = -2; dx <= 2; dx++) {
            NSInteger distance = labs(dx) > labs(dy) ? labs(dx) : labs(dy);
            RLVQRSetFunction(modules, isFunction, size, centerX + dx, centerY + dy, distance != 1);
        }
    }
}

static void RLVQRDrawFormatBits(uint8_t *modules, uint8_t *isFunction, NSUInteger size, NSUInteger mask)
{
    // Error correction level M has format bits 00, so the five data bits are just the mask.
    uint32_t data = (uint32_t)(mask & 7U);
    uint32_t remainder = data;
    for (NSUInteger i = 0; i < 10; i++) {
        remainder = (remainder << 1) ^ ((remainder >> 9) * 0x537U);
    }
    uint32_t bits = ((data << 10) | (remainder & 0x3FFU)) ^ 0x5412U;

    for (NSUInteger i = 0; i <= 5; i++) {
        RLVQRSetFunction(modules, isFunction, size, 8, (NSInteger)i, ((bits >> i) & 1U) != 0);
    }
    RLVQRSetFunction(modules, isFunction, size, 8, 7, ((bits >> 6) & 1U) != 0);
    RLVQRSetFunction(modules, isFunction, size, 8, 8, ((bits >> 7) & 1U) != 0);
    RLVQRSetFunction(modules, isFunction, size, 7, 8, ((bits >> 8) & 1U) != 0);
    for (NSUInteger i = 9; i < 15; i++) {
        RLVQRSetFunction(modules, isFunction, size, (NSInteger)(14 - i), 8, ((bits >> i) & 1U) != 0);
    }
    for (NSUInteger i = 0; i < 8; i++) {
        RLVQRSetFunction(modules, isFunction, size, (NSInteger)(size - 1 - i), 8, ((bits >> i) & 1U) != 0);
    }
    for (NSUInteger i = 8; i < 15; i++) {
        RLVQRSetFunction(modules, isFunction, size, 8, (NSInteger)(size - 15 + i), ((bits >> i) & 1U) != 0);
    }
    RLVQRSetFunction(modules, isFunction, size, 8, (NSInteger)(size - 8), YES);
}

static void RLVQRDrawVersionBits(uint8_t *modules, uint8_t *isFunction, NSUInteger size, NSUInteger version)
{
    if (version < 7) return;
    uint32_t remainder = (uint32_t)version;
    for (NSUInteger i = 0; i < 12; i++) {
        remainder = (remainder << 1) ^ ((remainder >> 11) * 0x1F25U);
    }
    uint32_t bits = ((uint32_t)version << 12) | (remainder & 0xFFFU);
    for (NSUInteger i = 0; i < 18; i++) {
        BOOL dark = ((bits >> i) & 1U) != 0;
        NSInteger a = (NSInteger)(size - 11 + i % 3);
        NSInteger b = (NSInteger)(i / 3);
        RLVQRSetFunction(modules, isFunction, size, a, b, dark);
        RLVQRSetFunction(modules, isFunction, size, b, a, dark);
    }
}

static BOOL RLVQRMaskApplies(NSUInteger mask, NSUInteger x, NSUInteger y)
{
    switch (mask) {
        case 0: return ((x + y) & 1) == 0;
        case 1: return (y & 1) == 0;
        case 2: return (x % 3) == 0;
        case 3: return ((x + y) % 3) == 0;
        case 4: return (((y / 2) + (x / 3)) & 1) == 0;
        case 5: return ((x * y) % 2 + (x * y) % 3) == 0;
        case 6: return (((x * y) % 2 + (x * y) % 3) & 1) == 0;
        case 7: return ((((x + y) & 1) + ((x * y) % 3)) & 1) == 0;
        default: return NO;
    }
}

static NSUInteger RLVQRLowPenaltyScore(const uint8_t *modules, NSUInteger size)
{
    static const uint8_t patternA[11] = {1, 0, 1, 1, 1, 0, 1, 0, 0, 0, 0};
    static const uint8_t patternB[11] = {0, 0, 0, 0, 1, 0, 1, 1, 1, 0, 1};
    NSUInteger penalty = 0;

    for (NSUInteger y = 0; y < size; y++) {
        NSUInteger run = 1;
        for (NSUInteger x = 1; x < size; x++) {
            if (modules[y * size + x] == modules[y * size + x - 1]) {
                run++;
            } else {
                if (run >= 5) penalty += 3 + (run - 5);
                run = 1;
            }
        }
        if (run >= 5) penalty += 3 + (run - 5);
        for (NSUInteger x = 0; x + 11 <= size; x++) {
            BOOL matchesA = YES;
            BOOL matchesB = YES;
            for (NSUInteger k = 0; k < 11; k++) {
                uint8_t value = modules[y * size + x + k];
                if (value != patternA[k]) matchesA = NO;
                if (value != patternB[k]) matchesB = NO;
            }
            if (matchesA) penalty += 40;
            if (matchesB) penalty += 40;
        }
    }

    for (NSUInteger x = 0; x < size; x++) {
        NSUInteger run = 1;
        for (NSUInteger y = 1; y < size; y++) {
            if (modules[y * size + x] == modules[(y - 1) * size + x]) {
                run++;
            } else {
                if (run >= 5) penalty += 3 + (run - 5);
                run = 1;
            }
        }
        if (run >= 5) penalty += 3 + (run - 5);
        for (NSUInteger y = 0; y + 11 <= size; y++) {
            BOOL matchesA = YES;
            BOOL matchesB = YES;
            for (NSUInteger k = 0; k < 11; k++) {
                uint8_t value = modules[(y + k) * size + x];
                if (value != patternA[k]) matchesA = NO;
                if (value != patternB[k]) matchesB = NO;
            }
            if (matchesA) penalty += 40;
            if (matchesB) penalty += 40;
        }
    }

    for (NSUInteger y = 0; y + 1 < size; y++) {
        for (NSUInteger x = 0; x + 1 < size; x++) {
            uint8_t color = modules[y * size + x];
            if (color == modules[y * size + x + 1] &&
                color == modules[(y + 1) * size + x] &&
                color == modules[(y + 1) * size + x + 1]) {
                penalty += 3;
            }
        }
    }

    NSUInteger darkCount = 0;
    for (NSUInteger i = 0; i < size * size; i++) {
        if (modules[i]) darkCount++;
    }
    NSUInteger total = size * size;
    long difference = (long)(darkCount * 20) - (long)(total * 10);
    if (difference < 0) difference = -difference;
    NSUInteger k = (NSUInteger)(difference / (long)total);
    penalty += k * 10;
    return penalty;
}

@implementation RLVQRCodeEncoder

+ (NSUInteger)sizeForVersion:(NSUInteger)version
{
    if (version < RLVQRMinimumVersion || version > RLVQRMaximumVersion) return 0;
    return 4 * version + 17;
}

+ (NSUInteger)capacityForVersion:(NSUInteger)version
{
    if (version < RLVQRMinimumVersion || version > RLVQRMaximumVersion) return 0;
    const RLVQRBlockGroup *groups = RLVQRBlockGroups[version - 1];
    NSUInteger dataCodewords = groups[0].count * groups[0].dataCodewords +
                               groups[1].count * groups[1].dataCodewords;
    NSUInteger countBits = version <= 9 ? 8 : 16;
    NSUInteger dataBits = dataCodewords * 8;
    if (dataBits <= 4 + countBits) return 0;
    return (dataBits - 4 - countBits) / 8;
}

+ (NSUInteger)minimumVersionForByteCount:(NSUInteger)byteCount
{
    for (NSUInteger version = RLVQRMinimumVersion; version <= RLVQRMaximumVersion; version++) {
        if (byteCount <= [self capacityForVersion:version]) return version;
    }
    return 0;
}

+ (RLVQRCodeMatrix *)encodeBytes:(NSData *)bytes
{
    if (bytes == nil) return nil;
    NSUInteger byteCount = [bytes length];
    NSUInteger version = [self minimumVersionForByteCount:byteCount];
    if (version == 0) return nil;
    NSUInteger size = [self sizeForVersion:version];
    const RLVQRBlockGroup *groups = RLVQRBlockGroups[version - 1];
    NSUInteger blockCount = groups[0].count + groups[1].count;
    NSUInteger ecPerBlock = RLVQRECCodewordsPerBlock[version - 1];
    NSUInteger totalCodewords = RLVQRTotalCodewords[version - 1];
    NSUInteger totalDataCodewords = groups[0].count * groups[0].dataCodewords +
                                    groups[1].count * groups[1].dataCodewords;

    uint8_t *dataCodewords = (uint8_t *)calloc(totalDataCodewords, 1);
    if (dataCodewords == NULL) return nil;
    RLVQRBitBuffer buffer;
    buffer.bytes = dataCodewords;
    buffer.capacityBits = totalDataCodewords * 8;
    buffer.bitLength = 0;
    RLVQRAppendBits(&buffer, 0x4U, 4);
    RLVQRAppendBits(&buffer, (uint32_t)byteCount, version <= 9 ? 8 : 16);
    const uint8_t *payloadBytes = [bytes bytes];
    for (NSUInteger i = 0; i < byteCount; i++) {
        RLVQRAppendBits(&buffer, payloadBytes[i], 8);
    }
    NSUInteger remainingBits = buffer.capacityBits - buffer.bitLength;
    NSUInteger terminatorLength = remainingBits < 4 ? remainingBits : 4;
    RLVQRAppendBits(&buffer, 0, terminatorLength);
    while ((buffer.bitLength % 8) != 0) {
        RLVQRAppendBits(&buffer, 0, 1);
    }
    NSUInteger paddedIndex = buffer.bitLength / 8;
    uint8_t padByte = 0xEC;
    while (paddedIndex < totalDataCodewords) {
        dataCodewords[paddedIndex++] = padByte;
        padByte = padByte == 0xEC ? 0x11 : 0xEC;
    }

    NSUInteger dataLengths[5];
    NSUInteger dataOffsets[5];
    NSUInteger blockIndex = 0;
    NSUInteger dataOffset = 0;
    for (NSUInteger groupIndex = 0; groupIndex < 2; groupIndex++) {
        for (NSUInteger i = 0; i < groups[groupIndex].count; i++) {
            dataLengths[blockIndex] = groups[groupIndex].dataCodewords;
            dataOffsets[blockIndex] = dataOffset;
            dataOffset += groups[groupIndex].dataCodewords;
            blockIndex++;
        }
    }

    RLVQRGaloisField field;
    RLVQRGaloisFieldInit(&field);
    uint8_t generator[32];
    RLVQRBuildGenerator(&field, ecPerBlock, generator);
    uint8_t *ecBlocks[5];
    for (NSUInteger i = 0; i < blockCount; i++) {
        ecBlocks[i] = (uint8_t *)malloc(ecPerBlock);
        if (ecBlocks[i] == NULL) {
            for (NSUInteger j = 0; j < i; j++) free(ecBlocks[j]);
            free(dataCodewords);
            return nil;
        }
        RLVQRComputeEC(&field, generator, ecPerBlock,
                       dataCodewords + dataOffsets[i], dataLengths[i], ecBlocks[i]);
    }

    uint8_t *codewords = (uint8_t *)malloc(totalCodewords);
    if (codewords == NULL) {
        for (NSUInteger i = 0; i < blockCount; i++) free(ecBlocks[i]);
        free(dataCodewords);
        return nil;
    }
    NSUInteger outputIndex = 0;
    NSUInteger maximumDataLength = groups[0].dataCodewords > groups[1].dataCodewords ?
                                   groups[0].dataCodewords : groups[1].dataCodewords;
    for (NSUInteger i = 0; i < maximumDataLength; i++) {
        for (NSUInteger block = 0; block < blockCount; block++) {
            if (i < dataLengths[block]) {
                codewords[outputIndex++] = dataCodewords[dataOffsets[block] + i];
            }
        }
    }
    for (NSUInteger i = 0; i < ecPerBlock; i++) {
        for (NSUInteger block = 0; block < blockCount; block++) {
            codewords[outputIndex++] = ecBlocks[block][i];
        }
    }
    for (NSUInteger i = 0; i < blockCount; i++) free(ecBlocks[i]);
    free(dataCodewords);

    uint8_t *modules = (uint8_t *)calloc(size * size, 1);
    uint8_t *isFunction = (uint8_t *)calloc(size * size, 1);
    if (modules == NULL || isFunction == NULL) {
        free(modules);
        free(isFunction);
        free(codewords);
        return nil;
    }

    for (NSUInteger i = 0; i < size; i++) {
        RLVQRSetFunction(modules, isFunction, size, 6, (NSInteger)i, (i % 2) == 0);
        RLVQRSetFunction(modules, isFunction, size, (NSInteger)i, 6, (i % 2) == 0);
    }
    RLVQRDrawFinder(modules, isFunction, size, 3, 3);
    RLVQRDrawFinder(modules, isFunction, size, (NSInteger)size - 4, 3);
    RLVQRDrawFinder(modules, isFunction, size, 3, (NSInteger)size - 4);
    NSUInteger alignmentCount = RLVQRAlignmentCount[version - 1];
    for (NSUInteger i = 0; i < alignmentCount; i++) {
        for (NSUInteger j = 0; j < alignmentCount; j++) {
            if ((i == 0 && j == 0) || (i == 0 && j == alignmentCount - 1) ||
                (i == alignmentCount - 1 && j == 0)) {
                continue;
            }
            RLVQRDrawAlignment(modules, isFunction, size,
                               (NSInteger)RLVQRAlignmentCenters[version - 1][i],
                               (NSInteger)RLVQRAlignmentCenters[version - 1][j]);
        }
    }
    RLVQRDrawFormatBits(modules, isFunction, size, 0);
    RLVQRDrawVersionBits(modules, isFunction, size, version);

    NSUInteger totalBits = totalCodewords * 8;
    NSUInteger bitIndex = 0;
    for (NSInteger right = (NSInteger)size - 1; right >= 1; right -= 2) {
        if (right == 6) right = 5;
        for (NSUInteger vertical = 0; vertical < size; vertical++) {
            for (NSUInteger columnOffset = 0; columnOffset < 2; columnOffset++) {
                NSUInteger x = (NSUInteger)(right - (NSInteger)columnOffset);
                BOOL upward = ((right + 1) & 2) == 0;
                NSUInteger y = upward ? size - 1 - vertical : vertical;
                NSUInteger index = y * size + x;
                if (isFunction[index]) continue;
                BOOL dark = NO;
                if (bitIndex < totalBits) {
                    dark = ((codewords[bitIndex >> 3] >> (7 - (bitIndex & 7))) & 1U) != 0;
                    bitIndex++;
                }
                modules[index] = dark ? 1 : 0;
            }
        }
    }
    free(codewords);

    uint8_t *candidate = (uint8_t *)malloc(size * size);
    uint8_t *best = (uint8_t *)malloc(size * size);
    if (candidate == NULL || best == NULL) {
        free(candidate);
        free(best);
        free(modules);
        free(isFunction);
        return nil;
    }
    NSUInteger bestMask = 0;
    NSUInteger bestScore = NSUIntegerMax;
    for (NSUInteger mask = 0; mask < 8; mask++) {
        memcpy(candidate, modules, size * size);
        for (NSUInteger y = 0; y < size; y++) {
            for (NSUInteger x = 0; x < size; x++) {
                NSUInteger index = y * size + x;
                if (!isFunction[index] && RLVQRMaskApplies(mask, x, y)) {
                    candidate[index] ^= 1;
                }
            }
        }
        RLVQRDrawFormatBits(candidate, isFunction, size, mask);
        NSUInteger score = RLVQRLowPenaltyScore(candidate, size);
        if (score < bestScore) {
            bestScore = score;
            bestMask = mask;
            memcpy(best, candidate, size * size);
        }
    }
    free(candidate);
    free(modules);
    free(isFunction);

    RLVQRCodeMatrix *matrix = [[RLVQRCodeMatrix alloc] init];
    matrix.version = version;
    matrix.size = size;
    matrix.moduleData = [NSData dataWithBytes:best length:size * size];
    free(best);
    (void)bestMask;
    return matrix;
}

@end