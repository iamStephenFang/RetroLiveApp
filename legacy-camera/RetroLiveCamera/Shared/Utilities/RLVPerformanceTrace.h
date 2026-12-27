#import <Foundation/Foundation.h>

#if RLV_PERFORMANCE_DIAGNOSTICS

@interface RLVPerformanceTrace : NSObject {
@private
    NSString *_kind;
    NSString *_identifier;
    NSDictionary *_context;
    NSMutableDictionary *_timestamps;
    NSMutableDictionary *_accumulated;
    uint64_t _startedAt;
    double _wallStartedAt;
    BOOL _finished;
}

@property (nonatomic, copy, readonly) NSString *identifier;

- (id)initWithKind:(NSString *)kind identifier:(NSString *)identifier context:(NSDictionary *)context;
- (void)mark:(NSString *)stage;
/// Adds a measured duration in milliseconds to a stage, summing repeated additions.
- (void)addMilliseconds:(double)milliseconds forStage:(NSString *)stage;
- (void)finish:(NSString *)result error:(NSError *)error;

@end

#define RLVPerfMark(event, stage) [(event).performanceTrace mark:(stage)]
#else
#define RLVPerfMark(event, stage) do { } while (0)
#endif
