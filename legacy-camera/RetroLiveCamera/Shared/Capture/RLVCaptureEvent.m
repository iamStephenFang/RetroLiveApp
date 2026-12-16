#import "RLVCaptureEvent.h"

@implementation RLVCaptureEvent

@synthesize assetId = _assetId;
#if RLV_PERFORMANCE_DIAGNOSTICS
@synthesize performanceTrace = _performanceTrace;
#endif
@synthesize shutterTimestamp = _shutterTimestamp;
@synthesize orientation = _orientation;
@synthesize cameraPosition = _cameraPosition;
@synthesize mirrored = _mirrored;
@synthesize flashMode = _flashMode;
@synthesize aspectRatio = _aspectRatio;
@synthesize stillImageTimeMeasured = _stillImageTimeMeasured;
@synthesize stillImageTimeSeconds = _stillImageTimeSeconds;
@synthesize preRollSeconds = _preRollSeconds;
@synthesize postRollSeconds = _postRollSeconds;
@synthesize motionDurationSeconds = _motionDurationSeconds;
@synthesize motionWidth = _motionWidth;
@synthesize motionHeight = _motionHeight;
@synthesize motionFrameRate = _motionFrameRate;
@synthesize motionHasAudio = _motionHasAudio;

@end
