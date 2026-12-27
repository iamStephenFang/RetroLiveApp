#import <Foundation/Foundation.h>

/// Normalizes a requested still-frame time into the valid range [0, motionDuration).
/// Returns 0.0 for photo-only or non-positive durations and rejects non-finite input.
FOUNDATION_EXPORT NSTimeInterval RLVNormalizedStillTime(NSTimeInterval requestedTime, NSTimeInterval motionDuration);

/// Returns the latest time that may be stored for a motion clip of the supplied duration.
/// The result is strictly less than motionDuration when motionDuration is positive.
FOUNDATION_EXPORT NSTimeInterval RLVMaximumStillTime(NSTimeInterval motionDuration);