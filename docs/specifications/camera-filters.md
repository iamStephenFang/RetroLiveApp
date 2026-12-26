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
capture. Committed assets can be refiltered from the library detail screen: a
filter icon in the detail toolbar opens the same thumbnail chooser and bakes the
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

1. The camera top chrome places one 44 × 44 point icon control alongside the
   flash, Live, and aspect-ratio controls, and includes it in
   `rotatingControls`. The four top controls share equal edge-to-edge gaps
   across the portrait width (and in mirrored landscape-right order) through
   equal-width layout spacers. The icon is a three-circle filter glyph drawn by
   `RLVFilterUI` rather than a filter name; non-Original selections and an open
   chooser use the active yellow tint, otherwise white.
2. A tap opens or closes an iOS 7-style filter chooser panel. The panel is a
   96-point-high dark strip anchored to the bottom of the camera screen,
   covering the bottom chrome while open, and contains one horizontally
   scrollable cell per filter (filtered square thumbnail plus localized name).
   Tapping a cell selects that filter directly; there is no cycle-through
   interaction. The selected cell uses a yellow border and label. Each cell
   applies the camera chrome `controlTransform` so thumbnails and labels stay
   upright in portrait and landscape while the strip stays anchored to the
   physical shutter edge; cell spacing accounts for the quarter-turn bounds.
3. Opening the chooser requests one unfiltered, downscaled source frame from
   the capture controller and renders six thumbnails on a background queue
   using the shared filter matrix. The upright portrait preview orientation and
   front-camera mirroring match the live preview. Thumbnail rendering must not
   block the capture session queue or the preview render queue; a newer open
   invalidates stale thumbnail work.
4. The control and chooser are enabled only under the same camera-interaction
   availability rule as the shutter and aspect controls, so they cannot change
   during an in-flight capture, camera switch, or presentation transition. The
   chooser also closes on leaving the screen, resigning active, rotating the
   device, opening the library, or losing camera-interaction availability.
5. VoiceOver exposes the localized label and the current filter name via
   `camera.filter.title` and `camera.filter.value`. Chooser cells expose the
   filter name as a button with the selected trait on the active filter.
6. When filters are unsupported by the active pipeline, hide the control and
   chooser and reset the persisted selection to Original. The user is never
   offered a filter that cannot reach both the preview and the saved media.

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

1. `RLVAssetDetailViewController` places one 44 × 44 point filter icon control
   in its bottom toolbar. Tapping it toggles a 96-point-high chooser strip
   above the toolbar with one filtered square thumbnail cell per filter; the
   selected cell uses the same yellow border and label as the camera chooser.
   Tapping a cell selects that filter directly instead of cycling. The icon
   uses the active yellow tint while the chooser is open or a non-Original
   detail filter is active, and its accessibility label uses
   `camera.filter.value` with the localized filter name. The icon is disabled
   while an adjustment is running or when no asset is selected.
2. Chooser thumbnails are generated on demand from the current adjustment base
   photo (the in-session base snapshot when present, otherwise the asset's
   stored thumbnail or photo), bounded to a small decoded source and rendered
   with the same filter matrix as capture. A paging change, dismissal, or
   full-screen preview closes the chooser and invalidates pending thumbnail
   work. Chooser visibility reduces the paging viewport height so the photo
   stays visible above the strip.
3. Adjusting is destructive at the media level but atomic at the asset level.
   The detail controller reads the currently displayed asset's photo and
   optional motion video, applies the selected filter on background queues,
   and asks `RLVAssetStore` to replace the asset with new `photo.jpg`,
   `thumbnail.jpg`, optional `motion.mov`, and updated Manifest lengths and
   SHA-256 hashes. The caption, asset ID, creation time, dimensions, motion
   duration, and still-image time are preserved.
4. Selection feels immediate without weakening the atomic commit: as soon as
   the base photo is available, the detail controller renders a bounded,
   presentation-cropped preview with the same filter matrix on a background
   queue and swaps it into the current image page before encoding completes.
   Still JPEG encoding and motion rewrite then run concurrently on background
   queues, and the store directory swap still waits for both to succeed. On
   success the controller reloads the final stored image and playback; on
   failure it restores the pre-adjustment image before showing the localized
   `asset.filter.failed` alert.
5. During the detail-view session, the first adjustment captures an in-memory
   photo snapshot and a temporary copy of the original motion video
   (`RetroLiveFilterBase-<assetId>.mov`). Further filter changes in the same
   session are always computed from that base, so changing filters does not
   compound transforms and selecting Original restores the pre-adjustment
   bytes. Paging to another asset or leaving the detail controller clears the
   base. Reopening an already-adjusted asset later treats the stored media as
   the new base, so later adjustments are cumulative and Original cannot recover
   pixels discarded in an earlier session.
6. Stills are filtered with `RLVFilterJPEGDataPreservingMetadata`. Motion videos
   are rewritten by `RLVVideoFilterRenderer` with AVAssetReader/AVAssetWriter:
   each decoded frame is converted to 32BGRA, filtered in place, and re-encoded
   as H.264 at the source dimensions with the source `preferredTransform`; the
   source audio track is passed through with its format description. If any
   stage fails, the destination is removed and the store update is not started.
7. The asset replacement is a recoverable directory transaction: the new
   directory is staged under `Temporary/<assetId>`, the previous directory is
   moved to `Temporary/backup.<assetId>`, the staged directory is moved into
   place, and the backup is removed only after the swap succeeds. Startup
   recovery restores `backup.<assetId>` when the final directory is missing and
   discards it when the final directory exists. The store performs the swap on
   its serial file queue, clears its cache, and posts
   `RLVAssetStoreDidChangeNotification` on the main thread.
8. While an adjustment runs, playback is torn down, the spinner is shown over
   the preview, toolbar buttons, live badge, Done, paging, and the active page
   are disabled. Chooser cells remain tappable and record only the most recent
   pending selection; after the current commit succeeds the controller reloads
   the committed page and runs that pending filter from the same session base.
   Closing the chooser, paging, or a failed adjustment clears the pending
   selection. On success the controller replaces the in-memory asset, clears
   preview cache entries, reloads the visible page, and restarts playback
   according to the saved playback mode unless a pending filter follows. On
   failure it shows the localized `asset.filter.failed` alert, restores the
   page image, and restores interaction.
9. Because motion is re-encoded with the shared filter matrix, the detail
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
- `RLVFilterPipeline` converts biplanar YCbCr frames to filtered BGRX by
  upsampling Cb/Cr to the full output dimensions so all three planes passed to
  `vImageMatrixMultiply_Planar8` share one size; shorter chroma planes fail the
  matrix call and otherwise leave the preview and chooser thumbnails blank.
- `RLVFilterUI` owns the shared three-circle glyph, upright camera thumbnail
  source conversion, bounded filtered image/thumbnail rendering, and decoded
  source helper. It has no camera session state.
- `RLVFilterChooserView` owns the horizontal iOS 7-style thumbnail strip,
  selected-cell styling, scrolling, control-transform cell rotation,
  interaction enablement, and delegate callback shared by the camera and asset
  detail screens.
- `RLVAssetDetailViewController` owns the detail toolbar filter icon, chooser
  presentation, thumbnail generation, immediate preview image, spinner, base
  snapshot lifetime, background apply, and refreshing the current asset after
  replacement.
- `RLVFilteredPreviewRenderer` owns the preview render queue, frame dropping,
  scratch buffers, and CGImage creation for previews and chooser thumbnail
  source frames. It does not touch views or AVFoundation capture outputs.
- `RLVCaptureController` is the source of truth for the active filter, support
  detection, shutter-time snapshot, rolling-segment restart, and forwarding
  rendered preview images to the delegate on the main thread.
- `RLVFrameMovieRecorder` owns applying the filter to exported rolling frames.
- `RLVBaseCameraViewController` owns the capture-screen filter icon and chooser
  visibility, thumbnail refresh, direct selection, preference persistence,
  preview surface swap, and layer transform geometry.

## Acceptance

### Repository checks

- Both camera schemes compile without raising either deployment target or
  introducing APIs newer than iOS 6.
- `tools/test-camera-filters/run.sh` covers identifier round-trip, cycle wrap,
  filter count, invalid input fallback, identity for Original, the standalone
  3×3 RGB matrix, BGRA in-place pixel output for every filter, and agreement
  between the fixed-point composed YCbCr matrix and the double-precision RGB
  reference for every filter in video and full range.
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
- In portrait and both landscape orientations, confirm the four top controls
  (flash, Live, filter, aspect ratio) keep equal gaps between adjacent
  controls with the filter icon centered between Live and aspect ratio.
- Tap the filter icon and confirm the chooser strip opens with six visibly
  distinct filtered thumbnails, scrolls horizontally on a 320-point screen,
  highlights the selected cell in yellow, shows thumbnails in the same
  upright/mirrored orientation as the live preview on rear and front cameras,
  and keeps thumbnail and label text upright when opened in landscape.
- Select filters directly from the chooser without cycling, confirm the live
  preview changes to each selected look within a frame or two, close the
  chooser with the filter icon, and confirm it closes when opening the library,
  leaving the screen, rotating the device, or losing camera availability.
  Rapidly change filters, then press the shutter immediately; confirm the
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
  captured Live asset in the library detail screen, confirm the toolbar filter
  icon and bottom chooser strip match the camera interaction, select every
  filter directly, and confirm the displayed image changes immediately before
  the spinner finishes, the selected cell matches the committed filter, and
  the library thumbnail and shared/exported file reflect the applied look.
- Confirm choosing another filter while the chooser remains open runs from the
  same session base. While the spinner is visible, tap two other filters and
  confirm only the most recent choice runs after the current commit succeeds;
  confirm a failed detail adjustment restores the pre-adjustment image and
  selection before showing the alert and discards any pending selection.
- In one detail-view session, select Original → Mono → Sepia → Original and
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