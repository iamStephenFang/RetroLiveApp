---
title: Capture and Storage
status: implemented-pending-device-validation
type: specification
---

# Capture and Storage

## Product boundary

The Legacy and Classic targets capture one independent still for every accepted
shutter event. When motion capture is enabled and succeeds, the same asset also
contains a short shutter-centered movie. Any motion failure preserves a valid
photo-only asset rather than losing the still or fabricating video.

The camera stores RetroLive assets only in its private application storage. It
does not copy captures into the system Camera Roll.

An optional capture filter selected on the camera screen is baked into the
still JPEG and rolling motion pixels before commit; asset layout and Manifest
fields do not change. See [Camera Filters](camera-filters.md).

## Capture contract

1. Create the permanent UUID, requested shutter timestamp, orientation, camera
   position, mirroring state, flash mode, and selected aspect ratio before
   asynchronous JPEG completion.
2. Capture `photo.jpg` independently at the shutter event; never substitute a
   frame extracted from `motion.mov`. The Legacy iOS 6 video-frame path below
   encodes the still directly from the live video frame at shutter; that frame
   is not extracted from the finalized movie and supplies the measured
   still-time marker for trimming.
3. Keep a bounded compressed rolling movie on disk and close it after the
   configured post-roll window. Classic prefers the Photo preset with video and
   audio sample outputs, encoded by `RLVFrameMovieRecorder`, to preserve the
   native still resolution and framing. If that configuration is unsupported,
   Classic uses the system movie output with a video-compatible preset. Where
   the Photo preset leaves the audio data-output connection inactive (observed
   on iOS 6 iPhone 4S), Classic captures audio through a dedicated audio-only
   capture session and feeds the same recorder so the movie still contains an
   audio track. Legacy uses the unified High-preset frame pipeline described
   below instead.
4. Derive the JPEG's source-movie position from its sample-buffer presentation
   timestamp relative to the first recorded video frame or, with the system
   movie output, from a compatible capture-session clock.
   Trim around that measured position. If measurement is unavailable or
   invalid, use the estimated position. Persist the final movie duration,
   dimensions, and still time in `motion`.
5. Do not begin motion export until the asynchronous JPEG result has resolved
   its timing path.
6. If recording, trimming, or motion validation fails, commit the captured JPEG
   without a `motion` object or MOV.
7. Camera switching, orientation changes, interruptions, backgrounding, and
   session restart must not expose partial assets or reuse an asset identifier.
   After locking or returning from the Home screen, recover the preview when
   the capture session is available and re-enable the shutter after restart.

## Legacy iOS 6 / iPhone 4S video-frame capture path

Status: implemented in the Legacy target, pending physical-device acceptance.
This is a compatibility path for the Legacy iOS 6 / iPhone 4S capture pipeline;
the Classic target is not required to adopt it. Revisit the decision if a
screenshot-based still capture path is later verified on the intended device.

### Observed platform constraint

- On iPhone 4S / iOS 6.1.3, calling `AVCaptureStillImageOutput` triggers the
  system shutter sound (`photoShutter.caf`). The system then suppresses
  microphone input for about 2 seconds and briefly interrupts video frames.
- Separate audio capture sessions and `AVAudioRecorder` are interrupted too;
  the interruption happens at the system audio-input layer. iOS 6 exposes no
  public mute control for this shutter sound.
- Changing system files under `/System/Library/Audio/UISounds` is not an
  application solution and must not be part of the deployment procedure.
- Extending pre-roll/post-roll only adds duration; it cannot fill the missing
  ~2 seconds immediately after shutter. Shifting the window loses speech
  spoken right after shutter or breaks the still/motion alignment.

### Legacy pipeline behavior

1. The Legacy controller uses one `AVCaptureSessionPresetHigh` session with
   `AVCaptureVideoDataOutput` and `AVCaptureAudioDataOutput`. It does not create
   an `AVCaptureStillImageOutput`, switch between Photo and High presets, fall
   back to `AVCaptureMovieFileOutput`, or move audio into a dedicated
   microphone session. High-preset video stays active while the session runs,
   and audio stays active whenever Live is enabled.
2. On every shutter, Live enabled or not, encode `photo.jpg` from the latest
   `AVCaptureVideoDataOutput` sample buffer (1920x1080 on iPhone 4S), applying
   the capture orientation, front-camera mirroring, software zoom crop, and GPS
   metadata. Use that sample buffer's presentation timestamp as the still-time
   marker. No system shutter sound is emitted.
3. With Live enabled, keep the rolling recorder, bounded segment, and trim
   behavior (currently 0.5 seconds pre-roll and 2.5 seconds post-roll),
   waiting for both video and audio to reach the stop target before closing
   the segment. Audio recording continues through shutter and post-roll.
4. When Live is disabled, stop rolling and disable the session audio
   connection; photos still use the latest video frame. Re-enabling Live
   re-enables audio and starts rolling again without changing presets.
5. If no usable video frame is available or frame-to-JPEG encoding fails, apply
   the existing failure rules: do not fabricate motion, and preserve or report
   the still failure consistently.

### Known limits and validation targets

- Legacy stills are limited to the video-frame resolution (1080p on iPhone 4S)
  rather than 8MP, and are natively 16:9, regardless of whether Live is enabled.
  The selected `aspectRatio` remains presentation intent; cropping policy should
  be revisited before claiming parity with the 8MP path.
- The video-frame still path does not trigger the LED flash; verify the desired
  flash behavior in each mode.
- Verify on device: no system shutter sound and no audio interruption around
  the shutter, complete speech immediately after shutter, yellow still marker
  aligned to the chosen frame, rear/front orientation, zoom framing, a
  1080p frame-sourced still when Live is off, and audio resuming after toggling
  Live off and back on.
- Keep the system `photoShutter.caf` file unmodified during validation.

## Capture location

- After camera and microphone onboarding, offer a separate location page when
  services are enabled and authorization is undecided. Users who completed the
  original onboarding see only this new step once. Skip the step for an existing
  authorization decision or disabled services.
- Explain that locations travel with photos. Only the primary action requests
  permission. Start updates to request access on iOS 6/7 and request When In Use
  authorization on iOS 8. Stop onboarding updates when the decision arrives.
  Continue after either decision without waiting for a GPS fix.
- Skipping completes onboarding. Users can revisit the page from Settings while
  permission is undecided. Camera startup and foreground recovery start updates
  only when already authorized.
- At shutter time, use the most recent valid fix no more than 60 seconds old
  with horizontal accuracy of 100 meters or better. Capture without a location
  when permission or a suitable fix is unavailable.
- Attach the coordinates, hemisphere references, and UTC fix time to the JPEG
  GPS metadata, including altitude when available. Both still-only and motion
  captures use this path. Stop location updates when leaving the camera or
  backgrounding the app.
- Preserve those metadata through transfer and assembly. The Importer uses the
  JPEG coordinates for the Photos asset location.

## Storage transaction

`RLVAssetStore` is the only component that constructs permanent asset paths.
Each capture is written under `Temporary/{assetId}`, validated, and atomically
moved into `Assets/{assetId}`. Only committed directories are visible to the
library and transfer service.

Before commit, validate the canonical UUID, Manifest semantics, media presence,
dimensions, timing ranges, byte lengths, and exact lowercase SHA-256 values.
Catalog loading validates the same metadata and checks media lengths. Startup recovery removes abandoned temporary asset
directories without modifying committed assets.

The filesystem representation is defined by [Asset Storage](../reference/asset-storage.md),
and Manifest fields are defined by [Protocol V1](../reference/protocol-v1.md).

## Framing and orientation

`RLVCameraOrientationCoordinator` is the single source for still, movie,
Manifest, and control orientation. Because the camera UI is portrait-locked,
the preview connection remains portrait while control contents rotate and
captured media records the device orientation. The selected `4:3`, `1:1`, or
`16:9` ratio is presentation intent; original media retains the maximum
recoverable source area. Preview hit-testing and saved composition must agree.

## Repository acceptance

- The shared Manifest examples and generated boundary cases pass in both production parsers.
- The asset-store integration runner covers motion and photo-only commits,
  reload, corrupt or missing resources, hash/media validation, and temporary
  recovery using an injected Documents root.
- Both camera target source sets compile without raising their intended source
  compatibility boundary.
- Plists and localization resources lint successfully, and `git diff --check`
  passes.
- A current-SDK build is reported only as source-integration evidence.

## Physical-device acceptance

Run Legacy on an iPhone 4S or iPhone 5 with iOS 6.x and Classic on an intended
iOS 7/8-era device. Record the exact device, OS, archived toolchain, signing
state, and app build.

1. Capture 20 assets continuously without crash, freeze, session loss, partial
   library entries, or identifier replacement.
2. Verify Portrait, Landscape Left, and Landscape Right preview, still, movie,
   and Manifest orientation agreement for front and rear cameras.
3. Exercise supported flash modes, camera switching, background/foreground,
   low storage, forced termination during staging, and relaunch recovery.
4. For warmed motion captures, verify approximately 0.5 seconds of pre-roll and
   2.5 seconds of post-roll, still-time error no greater than 200 ms, correct movie orientation,
   and audio when permission and hardware allow it.
5. Repeat near startup and a rolling-segment boundary; shortened motion must be
   reported accurately rather than padded or fabricated.
6. Force a motion failure and confirm that the JPEG remains available as
   a Manifest with no `motion` object or `motion.mov`.
7. For `4:3`, `1:1`, and `16:9`, verify persistence across relaunch, control
   rotation, preview/focus alignment, and saved still/motion composition.
8. Confirm no capture is written to the system Camera Roll.
9. On an iPhone 5c, repeat lock/unlock and Home/App cycles with both cameras and
   motion capture on and off. Verify that the preview returns and each
   subsequent shutter press saves a photo. Repeat while a shot is in post-roll
   and while the library covers the camera.
10. Verify first launch, upgrade from onboarding version 1, skip, denial,
    permission from Settings after skipping, and return from the background.
    Check that opening the camera never triggers the location prompt.
11. With location access allowed and a fresh fix, inspect the original JPEG
    and imported Photos location for a still and a Live Photo. Repeat with
    permission denied, location services disabled, and no fresh fix. Verify
    capture succeeds without coordinates and location updates stop off-camera.
12. On Legacy iPhone 4S / iOS 6 with Live enabled, verify no system shutter
    sound, continuous audio immediately after shutter, a 1080p frame-sourced
    still, and yellow still-time alignment. Toggle Live off and confirm stills
    remain 1080p frame-sourced without shutter sound; toggle Live back on and
    confirm audio returns. Keep the system shutter-sound file unmodified
    throughout the test.

Focus/exposure cases are owned by [Tap to Focus](tap-to-focus.md). Camera chrome
comparison is owned by [Camera UI Measurements](camera-ui-measurements.md).
Library paging, zoom, decoding, and Live/Loop/Bounce/Still playback are owned by
[Asset Preview Paging](asset-preview-paging.md).
