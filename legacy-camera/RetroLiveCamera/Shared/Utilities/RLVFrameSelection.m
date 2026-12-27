#import "RLVFrameSelection.h"
#import <math.h>

NSTimeInterval RLVMaximumStillTime(NSTimeInterval motionDuration)
{
    if (!isfinite(motionDuration) || motionDuration <= 0.0) return 0.0;
    // Keep the stored time strictly inside the motion timeline. Use a full
    // frame of headroom for normal clips and half the clip for very short
    // recordings so the result remains positive and valid.
    NSTimeInterval margin = MIN(1.0 / 30.0, motionDuration * 0.5);
    NSTimeInterval maximum = motionDuration - margin;
    if (maximum >= motionDuration) {
        maximum = nextafter(motionDuration, 0.0);
    }
    return MAX(0.0, maximum);
}

NSTimeInterval RLVNormalizedStillTime(NSTimeInterval requestedTime, NSTimeInterval motionDuration)
{
    if (!isfinite(motionDuration) || motionDuration <= 0.0) return 0.0;
    if (isnan(requestedTime) || requestedTime <= 0.0) return 0.0;
    NSTimeInterval maximum = RLVMaximumStillTime(motionDuration);
    if (requestedTime >= maximum) return maximum;
    return requestedTime;
}