---
title: Camera Filters
status: implemented-pending-device-validation
type: specification
---

# Camera Filters

| Scope | Value |
| --- | --- |
| Targets | `RetroLiveCamera` (iOS 6) and `RetroLiveClassic` (iOS 7/8) |
| Owner boundary | Shared camera and library UI, `RLVCameraFilter`, `RLVFilterPipeline`, `RLVFilteredPreviewRenderer`, `RLVVideoFilterRenderer`, `RLVCaptureController`, `RLVFrameMovieRecorder`, and `RLVAssetStore` |

## Outcome

The shooting screen offers a small set of color filters: Original, Mono, Sepia,
Warm, Cool, and Vivid. Selecting a filter changes the live preview immediately
and bakes the same look into the next still JPEG and, when Live is enabled, the
rolling motion companion. Original is the default and leaves every existing
pipeline byte-for-byte on its current path.

A capture always uses the filter that was selected when the shutter was pressed.
Changing the capture filter afterwards does not recolor an already in-flight
capture. Committed assets can be refiltered from the library detail screen: one
text control in the detail toolbar cycles the same filter set and bakes the
selected transform into the stored still and, when present, the Live motion
video. The Manifest schema, transfer protocol, asset layout, and Importer do not
change: filters are always applied to media pixels before the media is committed
or replaced.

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

## Asset detail adjustment contract

1. `RLVAssetDetailViewController` adds one text control to its bottom toolbar,
   64 × 32 points, showing the current detail filter's localized name. Its
   accessibility label uses `camera.filter.value` with that name. A tap cycles
   through the same canonical filter order as capture and is disabled while an
   adjustment is running or when no asset is selected.
2. Adjusting is destructive at the media level but atomic at the asset level.
   The detail controller reads the currently displayed asset's photo and
   optional motion video, applies the selected filter on a background queue,
   and asks `RLVAssetStore` to replace the asset with new `photo.jpg`,
   `thumbnail.jpg`, optional `motion.mov`, and updated Manifest lengths and
   SHA-256 hashes. The caption, asset ID, creation time, dimensions, motion
   duration, and still-image time are preserved.
3. During the detail-view session, the first adjustment captures an in-memory
   photo snapshot and a temporary copy of the original motion video
   (`RetroLiveFilterBase-<assetId>.mov`). Further filter changes in the same
   session are always computed from that base, so cycling filters does not
   compound transforms and selecting Original restores the pre-adjustment
   bytes. Paging to another asset or leaving the detail controller clears the
   base. Reopening an already-adjusted asset later treats the stored media as
   the new base, so later adjustments are cumulative and Original cannot recover
   pixels discarded in an earlier session.
4. Stills are filtered with `RLVFilterJPEGDataPreservingMetadata`. Motion videos
   are rewritten by `RLVVideoFilterRenderer` with AVAssetReader/AVAssetWriter:
   each decoded frame is converted to 32BGRA, filtered in place, and re-encoded
   as H.264 at the source dimensions with the source `preferredTransform`; the
   source audio track is passed through with its format description. If any
   stage fails, the destination is removed and the store update is not started.
5. The asset replacement is a recoverable directory transaction: the new
   directory is staged under `Temporary/<assetId>`, the previous directory is
   moved to `Temporary/backup.<assetId>`, the staged directory is moved into
   place, and the backup is removed only after the swap succeeds. Startup
   recovery restores `backup.<assetId>` when the final directory is missing and
   discards it when the final directory exists. The store performs the swap on
   its serial file queue, clears its cache, and posts
   `RLVAssetStoreDidChangeNotification` on the main thread.
6. While an adjustment runs, playback is torn down, the spinner is shown over
   the preview, toolbar buttons, live badge, Done, paging, and the active page
   are disabled. On success the controller replaces the in-memory asset,
   clears preview cache entries, reloads the visible page, and restarts
   playback according to the saved playback mode. On failure it shows the
   localized `asset.filter.failed` alert and restores interaction.
7. Because motion is re-encoded with the shared filter matrix, the detail
   screen's filtered still and Live video match the same look as the capture
   screen. Original in the same session restores the original bytes without
   re-encoding.

## Code boundaries
## Code boundaries

- `RLVCameraFilter` owns the enum, identifiers, canonical cycle, localized
  names, and pure RGB/YCbCr matrix construction shared by model tests.
- `RLVFilterPipeline` owns the vImage frame transform, the JPEG metadata-
  preserving filter, the RGBA in-place matrix helper, and the 32BGRA in-place
  matrix helper. It has no camera session or UIKit state.
- `RLVCameraFilter` also builds the standalone 3×3 RGB matrix used by the
  BGRA detail-pipeline path so capture and detail adjustment share coefficients.
- `RLVVideoFilterRenderer` owns synchronous photo/motion re-encoding for detail
  adjustments: AVAssetReader decode, BGRA filtering, H.264 encode, transform
  preservation, and audio pass-through.
- `RLVAssetStore` owns the atomic `updateAsset:withPhotoData:motionData:completion:`
  transaction, thumbnail regeneration, hash/length repair, backup recovery, and
  change notification for adjusted assets.
- `RLVAssetDetailViewController` owns the detail toolbar filter control,
  spinner, base snapshot lifetime, background apply, and refreshing the current
  asset after replacement.
- `RLVFilteredPreviewRenderer` owns the preview render queue, frame dropping,
  scratch buffers, and CGImage creation. It does not touch views or
  AVFoundation capture outputs.
- `RLVCaptureController` is the source of truth for the active filter, support
  detection, shutter-time snapshot, rolling-segment restart, and forwarding
  rendered preview images to the delegate on the main thread.
- `RLVFrameMovieRecorder` owns applying the filter to exported rolling frames.
- `RLVBaseCameraViewController` owns the capture-screen filter button state,
  preference persistence, preview surface swap, and layer transform geometry.

## Acceptance

### Repository checks

- Both camera schemes compile without raising either deployment target or
  introducing APIs newer than iOS 6.
- `tools/test-camera-filters/run.sh` covers identifier round-trip, cycle wrap,
  invalid input fallback, identity for Original, the standalone 3×3 RGB matrix,
  BGRA in-place pixel output for every filter, and agreement between the
  fixed-point composed YCbCr matrix and the double-precision RGB reference for
  every filter in video and full range.
- `tools/test-video-filter-renderer/run.sh` synthesizes a transformed source
  movie, runs `RLVVideoFilterRenderer`, and verifies the output frame count,
  preferred transform, and filtered pixels.
- `tools/test-asset-store` covers adjusted asset transactions for motion and
  photo-only assets, preserving manifest fields and captions while updating
  hashes, lengths, and thumbnail data, plus abandoned-staging recovery and
  backup recovery.
- Existing manifest, transfer-router, localization (139 camera keys × 9
  languages), and `git diff --check` gates still pass.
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
- On Legacy iPhone 4S / iOS 6 and Classic hardware, open a captured photo and a
  captured Live asset in the library detail screen, cycle every filter, and
  confirm the preview updates, the toolbar title matches the filter, and the
  library thumbnail and shared/exported file reflect the applied look.
- In one detail-view session, cycle Original → Mono → Sepia → Original and
  confirm Original restores the exact pre-adjustment image and video without
  accumulating transforms. Then leave and reopen the asset and confirm the
  documented cumulative behavior is intentional.
- On a Live asset in detail view, confirm audio remains present and in sync
  after a video filter rewrite, playback works after the asset directory swap,
  and a failed rewrite shows `asset.filter.failed` without losing the old asset.
- Force an app termination (or simulate a leftover `Temporary/backup.<assetId>`)
  and confirm startup recovery restores the previous asset when the final
  directory is missing, and removes the backup when the final directory exists.
- Measure detail filtering memory on iPhone 4S for a maximum-length Live motion
  asset and confirm no memory termination or idle spinner hang.

Current-SDK and archived-toolchain builds prove source integration only; they do
not prove preview frame pacing, memory, directory-swap durability, or visual
parity on period hardware.