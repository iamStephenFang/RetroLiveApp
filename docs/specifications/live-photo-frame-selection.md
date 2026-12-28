---
title: Live Photo Frame Selection
status: implemented-pending-device-validation
type: specification
---

# Live Photo Frame Selection

| Scope | Value |
| --- | --- |
| Targets | `RetroLiveCamera` (iOS 6) and `RetroLiveClassic` (iOS 7/8) |
| Owner boundary | Shared camera library preview, frame picker, asset store, and Manifest metadata |
| Related | [Asset Preview Paging](asset-preview-paging.md), [Capture and Storage](capture-and-storage.md) |

## Outcome

The Legacy and Classic camera apps let the user choose a frame from a captured
motion clip while reviewing a Live Photo in the library preview. The chosen
frame becomes the persisted key frame used for the preview cover and for the
Live Photo imported by the modern importer.

Frame selection does not modify `photo.jpg`, `motion.mov`, `thumbnail.jpg`, or
`caption.txt`. It only updates `motion.stillImageTimeSeconds` in the committed
`manifest.json` through the explicit action; all other Manifest fields stay
unchanged. Captions continue to use their independent sidecar. Media
immutability and its single filter-adjustment exception are owned by
[Asset Storage](../reference/asset-storage.md).

## Product boundary

- The photo detail preview places the **Choose Frame** control in the fourth
  slot of the bottom menu bar, after Share, Filter (when enabled), and Info and
  before Delete, so Info stays in the middle slot. The control is shown only for
  motion assets and is hidden for photo-only assets; immersive full-screen mode
  hides the whole toolbar.
- On iOS 7 and later the Choose Frame glyph is matched optically to the
  neighboring system toolbar items in both regular and compact landscape bar
  metrics, so the filmstrip entry does not read as undersized. Exact canvas,
  optical-width, and height values are implementation details shared with the
  toolbar icon code rather than fixed contract values.
- Selecting the control pauses playback and presents a full-screen picker with
  the current frame preview, a thumbnail filmstrip scrubber anchored at the
  bottom across the safe motion range with a fixed center selection window, a
  time readout above the strip, and Cancel / Set Cover actions. Its navigation
  bar uses the same black bar style as the library navigation stack.
- During normal preview browsing, Live, Loop, and Bounce idle states show the
  selected key frame extracted from the motion clip. Still mode continues to
  show the independently captured high-quality JPEG.
- Confirming a frame makes the newly selected cover immediately visible after
  dismissal, including when the current mode would otherwise autoplay over it.
  Leaving Still mode or suppressing one automatic playback pass are acceptable
  implementations; the observable requirement is that the chosen cover is not
  hidden by immediate playback. Cancelling leaves the asset and playback mode
  alone.
- Photo-only assets never expose frame selection and reject persistence.

## Interaction with filters

- The filter chooser and frame picker are mutually exclusive: opening the frame
  picker closes an open filter chooser, and the Choose Frame control is disabled
  while a filter is being applied.
- Filtering an asset preserves `motion.stillImageTimeSeconds` in the Manifest.
  After the filter write commits, cached presentation and key-frame images from
  the previous media bytes are discarded and the cover frame is extracted again
  from the filtered motion clip. If applying a filter fails, the previous
  stationary cover image is restored.

## Selection normalization

`RLVFrameSelection` owns the shared time rules:

```text
safeMaximum(D) = D - min(1/30 s, D * 0.5)   when D > 0 and D is finite
safeMaximum(D) = 0                          otherwise
normalize(T, D):
  D invalid or <= 0                -> 0
  T is NaN, infinite-negative, <= 0 -> 0
  T >= safeMaximum(D)              -> safeMaximum(D)
  otherwise                        -> T
```

The stored time is always `0 <= stillImageTimeSeconds < motion.durationSeconds`.
A requested time before the clip starts maps to the earliest valid frame; a
requested time at or after the clip end maps to the latest safe frame strictly
before the end. Photo-only assets keep `durationSeconds` and
`stillImageTimeSeconds` absent from the Manifest.

## Persistence contract

`RLVAssetStore -setStillImageTimeSeconds:forAsset:error:` runs on the store's
serial file queue and:

1. Resolves the committed asset directory only; forged or external assets fail.
2. Verifies the asset is complete and has `motion.mov`, then validates the
   existing Manifest and directory asset identifier.
3. Normalizes the requested time with `RLVNormalizedStillTime`.
4. Rewrites only `motion.stillImageTimeSeconds`, revalidates the updated
   Manifest, and atomically replaces `manifest.json`.
5. Updates the in-memory and cached asset time and posts
   `RLVAssetStoreDidChangeNotification` only when the value changed.

It never modifies `photo.jpg`, `motion.mov`, `thumbnail.jpg`, `caption.txt`, or
any other Manifest field. Relay and importer code therefore keep reading the
existing `motion.stillImageTimeSeconds` field without protocol changes: the
transfer router serves the updated Manifest, and Live Photo assembly uses the
selected key frame for `still-image-time`.

## Frame preview

- `RLVFramePickerViewController` extracts frames with
  `AVAssetImageGenerator`, applies the motion track's preferred transform, and
  serializes requests on one background queue.
- The scrubber is a horizontally scrolling filmstrip of evenly sampled motion
  thumbnails with no side chevron overlays. Its visual treatment follows the running OS through
  `RLVUsesFlatInterfaceStyle`: iOS 6 uses the legacy dark glossy tray with
  beveled rim, rounded bordered thumbnails, and a beveled white/silver selection
  window, while iOS 7 and later use a flat dark tray, unbordered square
  thumbnails, and a plain white selection border without gloss or shadows.
  Dragging the strip moves frames beneath it, updates the time readout and
  preview, and snapping on release selects the nearest sampled frame. The
  displayed thumbnails are generated asynchronously on a separate serial queue
  at thumbnail size and stay in memory only.
- Scrubbing keeps only the latest pending time; stale completions are discarded
  by generation, so the UI never applies an older frame after a newer request.
- The preview image is cropped to the same `4:3`, `1:1`, or `16:9` presentation
  aperture as the detail preview.
- Saving reuses the displayed frame for immediate feedback, then persists the
  normalized time through the asset store. Failure keeps the picker open and
  shows the localized error.

## Compatibility and non-goals

- Use iOS 6-compatible `AVFoundation`, UIKit, and `UIAlertView` APIs shared by
  both camera targets.
- Frame selection must not re-encode `motion.mov`, write per-frame media files
  (including filmstrip thumbnails), mutate `photo.jpg`, create a second asset
  directory, or change the protocol schema.
- Frame selection must not change the original capture timestamp or
  automatically retime the shutter-centered motion timeline.

## Acceptance

### Repository checks

- `tools/test-asset-store/main.m` covers normalization boundaries, persistence,
  media byte immutability, Manifest field scope, clamping, reload, and
  photo-only rejection.
- Common repository gates pass (see
  [Verification Guide](../reference/verification-guide.md)).

### Physical-device checks

1. On Legacy (iPhone 4S / iOS 6) and Classic (iOS 7/8 device), open a Live Photo
   in the library preview and confirm the Choose Frame control appears in the
   bottom menu bar only for motion assets and that full-screen mode hides the
   toolbar.
2. Open Choose Frame and confirm the filmstrip loads motion thumbnails under a
   fixed center selection window. Scrub to the start, middle, and end; preview
   updates stay responsive, show the expected aperture, snap on release, and
   never expose an out-of-range end time.
3. Save a frame, confirm the preview shows the chosen frame as the cover, then
   return to the library and reopen it to confirm persistence. Switch to Still
   to confirm the original JPEG is still shown, then back to Live to confirm the
   chosen cover returns.
4. Rotate to landscape and back inside the picker; preview, filmstrip,
   selection window, time label, and navigation buttons remain visible and
   usable on 320-point screens.
5. Confirm a photo-only asset has no selection entry and cannot be changed by
   the store path.
6. Import the edited Live Photo in RetroLive Importer and verify the resulting
   Photos Live Photo key photo matches the chosen frame.