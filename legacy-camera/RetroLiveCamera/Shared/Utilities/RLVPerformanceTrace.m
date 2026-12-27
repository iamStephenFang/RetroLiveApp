#import "RLVPerformanceTrace.h"

#if RLV_PERFORMANCE_DIAGNOSTICS

#import <UIKit/UIKit.h>
#import <mach/mach_time.h>
#import <sys/utsname.h>

static void RLVAppendPerformanceRecord(NSDictionary *record)
{
    static dispatch_queue_t queue;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        queue = dispatch_queue_create("com.retrolive.performance-log", DISPATCH_QUEUE_SERIAL);
    });

    dispatch_async(queue, ^{
        @autoreleasepool {
            NSFileManager *manager = [NSFileManager defaultManager];
            NSURL *support = [[manager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask] lastObject];
            if (!support) return;
            NSURL *directory = [support URLByAppendingPathComponent:@"RetroLive/Diagnostics" isDirectory:YES];
            NSError *error = nil;
            if (![manager createDirectoryAtURL:directory withIntermediateDirectories:YES attributes:nil error:&error]) {
                NSLog(@"RetroLive diagnostics: cannot create log directory (%ld)", (long)[error code]);
                return;
            }

            NSString *path = [[directory URLByAppendingPathComponent:@"performance.jsonl"] path];
            NSString *previousPath = [[directory URLByAppendingPathComponent:@"performance.previous.jsonl"] path];
            if ([[manager attributesOfItemAtPath:path error:NULL] fileSize] >= 512 * 1024) {
                if ([manager fileExistsAtPath:previousPath]) [manager removeItemAtPath:previousPath error:NULL];
                if (![manager moveItemAtPath:path toPath:previousPath error:&error]) {
                    NSLog(@"RetroLive diagnostics: cannot rotate log (%ld)", (long)[error code]);
                    return;
                }
            }

            NSMutableData *line = [[NSJSONSerialization dataWithJSONObject:record options:0 error:&error] mutableCopy];
            if (!line) return;
            [line appendBytes:"\n" length:1];

            if (![manager fileExistsAtPath:path]) {
                if (![line writeToFile:path options:NSDataWritingAtomic error:&error]) {
                    NSLog(@"RetroLive diagnostics: cannot create log (%ld)", (long)[error code]);
                }
                return;
            }

            NSFileHandle *file = [NSFileHandle fileHandleForWritingAtPath:path];
            if (!file) {
                NSLog(@"RetroLive diagnostics: cannot open log");
                return;
            }
            @try {
                [file seekToEndOfFile];
                [file writeData:line];
            } @catch (NSException *exception) {
                NSLog(@"RetroLive diagnostics: cannot append log (%@)", [exception name]);
            } @finally {
                [file closeFile];
            }
        }
    });
}

@implementation RLVPerformanceTrace

@synthesize identifier = _identifier;

- (id)initWithKind:(NSString *)kind identifier:(NSString *)identifier context:(NSDictionary *)context
{
    self = [super init];
    if (self) {
        _startedAt = mach_absolute_time();
        _wallStartedAt = [[NSDate date] timeIntervalSince1970];
        _kind = [kind copy];
        _identifier = [identifier copy];
        _context = [context copy];
        _timestamps = [[NSMutableDictionary alloc] init];
        _accumulated = [[NSMutableDictionary alloc] init];
    }
    return self;
}

- (void)mark:(NSString *)stage
{
    uint64_t now = mach_absolute_time();
    @synchronized (self) {
        if (!_finished && ![_timestamps objectForKey:stage]) {
            [_timestamps setObject:@(now - _startedAt) forKey:stage];
        }
    }
}

- (void)addMilliseconds:(double)milliseconds forStage:(NSString *)stage
{
    if (!stage || !isfinite(milliseconds)) return;
    @synchronized (self) {
        if (_finished) return;
        double total = [[_accumulated objectForKey:stage] doubleValue] + milliseconds;
        [_accumulated setObject:@(total) forKey:stage];
    }
}

- (void)finish:(NSString *)result error:(NSError *)error
{
    NSDictionary *ticks;
    NSDictionary *accumulated;
    @synchronized (self) {
        if (_finished) return;
        _finished = YES;
        ticks = [_timestamps copy];
        accumulated = [_accumulated copy];
    }

    static mach_timebase_info_data_t timebase;
    static NSDictionary *buildInfo;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        mach_timebase_info(&timebase);
        struct utsname device;
        NSString *model = uname(&device) == 0 ? [NSString stringWithUTF8String:device.machine] : nil;
        NSBundle *bundle = [NSBundle mainBundle];
        buildInfo = @{
            @"target": RLV_CLASSIC ? @"Classic" : @"Legacy",
            @"model": model ?: @"unknown",
            @"os": [[UIDevice currentDevice] systemVersion] ?: @"unknown",
            @"bundle": bundle.bundleIdentifier ?: @"unknown",
            @"build": [bundle objectForInfoDictionaryKey:@"CFBundleVersion"] ?: @"unknown"
        };
    });

    double millisecondsPerTick = (double)timebase.numer / timebase.denom / 1000000.0;
    NSMutableDictionary *elapsed = [NSMutableDictionary dictionary];
    for (NSString *stage in ticks) {
        [elapsed setObject:@([[ticks objectForKey:stage] unsignedLongLongValue] * millisecondsPerTick) forKey:stage];
    }
    for (NSString *stage in accumulated) {
        double total = [[accumulated objectForKey:stage] doubleValue] + [[elapsed objectForKey:stage] doubleValue];
        [elapsed setObject:@(total) forKey:stage];
    }

    NSMutableDictionary *record = [NSMutableDictionary dictionaryWithDictionary:buildInfo];
    [record addEntriesFromDictionary:@{
        @"schema": @1, @"kind": _kind, @"id": _identifier, @"result": result,
        @"started_at": @(_wallStartedAt), @"context": _context, @"elapsed_ms": elapsed
    }];
    if (error) {
        [record setObject:error.domain forKey:@"error_domain"];
        [record setObject:@(error.code) forKey:@"error_code"];
    }
    RLVAppendPerformanceRecord(record);
}

@end

#endif
