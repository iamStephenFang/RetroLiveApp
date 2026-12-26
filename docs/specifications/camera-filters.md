---
title: Camera Filters
status: implemented-pending-device-validation
type: specification
---

# Camera Filters

| Scope | Value |
| --- | --- |
| Targets | `RetroLiveCamera` (iOS 6) and `RetroLiveClassic` (iOS 7/8) |
| Owner boundary | Shared camera UI, `RLVCameraFilter`, `RLVFilterPipeline`, `RLVFilteredPreviewRenderer`, `RLVCaptureController`, and `RLVFrameMovieRecorder` |

## Outcome

The shooting screen offers a small set of color filters: Original, Mono, Sepia,
Warm, Cool, and Vivid. Selecting a filter changes the live preview immediately
and bakes the same look into the next still JPEG and, when Live is enabled, the
rolling motion companion. Original is the default and leaves every existing
pipeline byte-for-byte on its current path.

A capture always uses the filter that was selected when the shutter was pressed.
Changing the filter afterwards does not recolor an in-flight or stored asset.
The Manifest, transfer protocol, asset layout, and Importer do not change: the
filter is applied to the media pixels before the camera commits an asset.

## Compatibility decision

- Use only Accelerate/vImage and CoreGraphics/ImageIO APIs available to the
  iOS 6 SDK (`vImageMatrixMultiply_Planar8`,
  `vImageMatrixMultiply_ARGB8888`, `vImageScale_Planar8`,
  `vImageConvert_ChunkyToPlanar8`, `vImageConvert_Planar8ToBGRX8888`).
- Do not add modern Core Image photo-effect filters, GPU image shaders,
  `AVCapturePhotoOutput`, or third-party image libraries.
- Filters act as an affine RGB transform (3×3 channel matrix plus bias). The
  transform is composed with the BT.601 YCbCr-to-RGB matrix and evaluated in
  fixed point with a 1024 divisor. `vImage` saturates out-of-range results, so
  every path clamps identically.
- Filters require the `AVCaptureVideoDataOutput` frame pipeline that already
  drives the preview, Legacy stills, and rolling motion frames. On a Classic
  configuration that falls back to `AVCaptureMovieFileOutput` (no video data
  output), filters are unavailable: the control is hidden, the active selection
  falls back to Original, and capture stays unfiltered rather than showing a
  preview that the saved media cannot match.

### Filter set

| Identifier | Localization key | Look |
| --- | --- | --- |
| `original` | `camera.filter.original` | Identity; existing capture path |
| `mono` | `camera.filter.mono` | Desaturated luminance with mild contrast |
| `sepia` | `camera.filter.sepia` | Warm brown monochrome with lifted shadows |
| `warm` | `camera.filter.warm` | Warmer white balance with slightly boosted saturation |
| `cool` | `camera.filter.cool` | Cooler blue shift |
| `vivid` | `camera.filter.vivid` | Higher saturation and contrast |

The selected identifier is stored in `NSUserDefaults` under `RLVCameraFilter`.
Unknown values on load resolve to `original`. Camera switching keeps the
selected filter; reopening the camera restores it before capture preparation.

## Interaction contract

1. Add one text control to the top chrome beside the aspect-ratio control,
   sized 48 × 44 points like the other chrome buttons and included in
   `rotatingControls`. It follows the aspect control when landscape right
   mirrors the corner controls.
2. A tap cycles through the filter set in the order above and wraps from Vivid
   to Original. The button title always shows the current localized filter
   name; non-Original selections use the active yellow tint.
3. The control is enabled only under the same camera-interaction availability
   rule as the shutter and aspect controls, so it cannot change during an
   in-flight capture, camera switch, or presentation transition.
4. VoiceOver exposes the localized label and the current filter name via
   `camera.filter.title` and `camera.filter.value`.
5. When filters are unsupported by the active pipeline, hide the control and
   reset the persisted selection to Original. The user is never offered a
   filter that cannot reach both the preview and the saved media.

## Preview contract

- With Original selected, the native `AVCaptureVideoPreviewLayer` remains the
  visible surface and no per-frame filtering work is performed.
- With another filter selected, frames from `AVCaptureVideoDataOutput` are
  converted, downscaled to a bounded preview image (long edge 480 pixels),
  filtered, and delivered as a `CGImage` to a dedicated preview layer above the
  preview clip view. The native preview layer stays attached but hidden so
  `RLVPreviewInteractionController` keeps using its geometry for tap-to-focus
  coordinate conversion and software-zoom framing.
- Rendering runs on its own serial queue and drops frames while the previous
  frame is still processing; it must never block the capture session queue or
  rolling-motion appends. The UI keeps the native preview visible until the
  first filtered frame arrives, then swaps to the filtered surface, avoiding a
  black flash.
- The filtered image is stored in sensor orientation. The preview layer applies
  rotation, front-camera mirroring, aspect-fill scaling, and the iOS 6 software
  zoom with a layer transform that matches `RLVFrameMovieRecorder`'s transform,
  the preview layer's aspect-fill geometry, and the existing zoom scaling.
- On camera switch, state changes away from Running/Capturing, leaving the
  camera, and returning to Original, the filtered surface is cleared and the
  native preview layer becomes visible again.

## Capture contract

1. Snapshot the active filter when the shutter is pressed. The pending still
   and its motion segmentation use that snapshot even if selection changes
   later.
2. Legacy stills: apply the RGB matrix in place to the RGBA frame buffer built
   by the existing video-frame JPEG path (`RLVJPEGDataFromVideoSampleBuffer`),
   keeping its orientation, mirroring, software-zoom crop, and GPS metadata.
   Original keeps the existing path without the extra matrix pass.
3. Classic stills: when a filter is active, filter the JPEG produced by
   `AVCaptureStillImageOutput` on a background queue. Decode with ImageIO,
   apply the RGB matrix to an RGBA bitmap, and re-encode JPEG at quality 0.9
   while preserving the source ImageIO property dictionary (orientation, EXIF,
   GPS). If decoding, filtering, or encoding fails, log a diagnostic and save
   the original unfiltered JPEG so the capture is not lost. Original keeps the
   existing native JPEG path unchanged.
4. Rolling motion: `RLVFrameMovieRecorder` applies the same composed matrix to
   each video frame when a filter is active, producing BGRA pixel buffers for
   the writer and combining the filter with the iOS 6 software-zoom crop in one
   pass. Original keeps the existing sample-buffer append path, including the
   zoom-only pixel-buffer path.
5. Changing the filter while Live rolling is active stops the current segment so
   the next segment starts with the new filter; it must never mix two filters
   inside one motion clip. The first post-change capture may therefore have a
   shorter pre-roll, reported accurately under the existing shortened-motion
   rules.
6. Filtering failures in the motion frame path follow the existing capture
   fallback: keep the valid still (already filtered or original per the
   fallback above) and omit a `motion` object rather than fabricate video.
7. Filters do not change the selected aspect ratio, zoom factor, orientation
   metadata, flash mode, or Manifest fields.

## Code boundaries

- `RLVCameraFilter` owns the enum, identifiers, canonical cycle, localized
  names, and pure RGB/YCbCr matrix construction shared by model tests.
- `RLVFilterPipeline` owns the vImage frame transform, the JPEG metadata-
  preserving filter, and the RGBA in-place matrix helper. It has no camera
  session or UIKit state.
- `RLVFilteredPreviewRenderer` owns the preview render queue, frame dropping,
  scratch buffers, and CGImage creation. It does not touch views or
  AVFoundation capture outputs.
- `RLVCaptureController` is the source of truth for the active filter, support
  detection, shutter-time snapshot, rolling-segment restart, and forwarding
  rendered preview images to the delegate on the main thread.
- `RLVFrameMovieRecorder` owns applying the filter to exported rolling frames.
- `RLVBaseCameraViewController` owns the filter button state, preference
  persistence, preview surface swap, and layer transform geometry.

## Acceptance

### Repository checks

- Both camera schemes compile without raising either deployment target or
  introducing APIs newer than iOS 6.
- `tools/test-camera-filters/run.sh` covers identifier round-trip, cycle wrap,
  invalid input fallback, identity for Original, and agreement between the
  fixed-point composed YCbCr matrix and the double-precision RGB reference for
  every filter in video and full range.
- Existing manifest, asset-store, transfer-router, localization, and
  `git diff --check` gates still pass.
- No Manifest schema, OpenAPI, or Importer resource changes are introduced.

### Physical-device checks

- On Legacy iPhone 4S / iOS 6 and Classic iOS 7/8 hardware, every filter
  visibly changes the live preview, and a captured still and Live motion match
  the preview look for rear and front cameras.
- Verify framing, orientation, mirroring, aspect ratio (4:3, 1:1, 16:9), and
  pinch zoom stay aligned between preview, filtered still, and motion at 1.0x
  and the maximum factor.
- Cycle filters rapidly, then press the shutter immediately; confirm the
  captured asset uses the shutter-time filter and that a filter change
  mid-Live does not mix looks in one motion clip.
- Confirm Original produces no preview rendering overhead and existing
  unfiltered capture behavior is unchanged.
- On Legacy iPhone 4S, measure rolling-motion frame delivery with each filter
  active and confirm the preview remains responsive while a capture is saved.
- On Classic iOS 7/8 hardware, confirm filtered 8MP stills complete without a
  memory termination and retain EXIF/GPS/orientation; force a filter encode
  failure and confirm the unfiltered JPEG is still saved.
- On a Classic fallback configuration without `AVCaptureVideoDataOutput`,
  confirm the filter control is hidden and capture remains unfiltered.
- Confirm landscape-left and landscape-right control rotation keeps the filter
  control beside the aspect control and readable in English, Simplified
  Chinese, and Traditional Chinese.

Current-SDK and archived-toolchain builds prove source integration only; they do
not prove preview frame pacing, memory, or visual parity on period hardware.