---
title: Storage Overview and Per-Photo Usage
status: implemented-pending-device-validation
type: specification
---

# Storage Overview and Per-Photo Usage

## Product boundary

Both user-facing apps present device storage and RetroLive's own footprint the
way the system `Settings > iPhone Storage` screen does, behind a dedicated
`Storage` secondary page reached from the main Settings list. The storage UI is
informational; besides the Importer's existing cache cleanup action it never
changes what either app deletes or keeps.

- **RetroLive Importer (modern app)**: `Settings` lists a `Storage` row showing
  RetroLive's total footprint and pushes the storage page. The page contains the
  device storage card (with the app/cache split), a per-photo cache list with
  thumbnails, tap-to-preview, and swipe-to-delete. The clear-cache button sits
  in its own single-row section above the per-photo list, shown in the
  destructive red style including its icon.
  There is no separate cache-usage row: the cache figure lives in the card.
- **RetroLive Camera (Legacy and Classic targets)**: `Settings` lists a
  `Storage` row showing RetroLive's total footprint and pushes
  `RLVStorageViewController`. The page shows the storage card as its table
  header and lists every committed photo with its full on-disk occupancy. The
  photo detail info panel (`ⓘ`) reports the same full asset-directory total.

## Storage card

The card shows:

- Device name (`UIDevice.model` on the camera) and summary `Used X / Y`.
- Horizontal segmented bar, ordered left to right:
  - **Importer**: **App** (mustard) — app bundle; **Cache** (blue) — local
    download/assembly cache; **Other** — remaining used space, clamped at zero;
    **Available** — free capacity reported by the system.
  - **Camera**: **RetroLive** (mustard) — app bundle plus local storage/cache;
    **Other** — remaining used space, clamped at zero; **Available** — free
    capacity reported by the system.
- Legend with matching color dots for each segment (the byte breakdown is
  shown separately in the app/cache columns or `本体 / 照片` line).
- App/cache split so the RetroLive segment is not an opaque single number:
  the Importer card shows two labeled columns (`storage.overview.app` and
  `storage.overview.cache`) with the app bundle and cache byte counts; the
  camera card draws one `本体 / App X · 照片 / Photos Y` line
  (`storage.breakdown`) because the camera's local data is the user's captured
  photos, not disposable cache.

Layout rules:

- Segment width is proportional to byte count over the device total; zero-byte
  segments are omitted. Every non-zero segment reserves a 3 pt minimum width
  (with the remainder distributed proportionally) so tiny slices such as the
  Importer app bundle remain visible instead of collapsing to a hairline.
- The free segment uses the bar track color and draws the formatted free size
  inside it when it is wide enough.
- Byte counts use the decimal file count style (`GB`, `MB`).
- When capacity cannot be read, the bar is omitted rather than drawn from
  partial data. The settings row then falls back to a placeholder.
- On the camera, the card height is computed from measured legend and
  breakdown wrapping so narrow 320 pt screens and longer localized strings do
  not clip; the secondary page recomputes it on rotation and after snapshots
  update.

## Per-photo storage entries

### RetroLive Camera

- The storage page lists committed assets newest-first. Each row shows a 44 pt
  thumbnail, the capture date, the Live Photo / Photo kind, and the recursive
  byte total of that asset's directory: full photo, Live Photo motion video
  (when present), thumbnail, manifest, and caption files. The list is loaded
  off the main thread and refreshed when the page appears, the app becomes
  active, or the asset store changes.
- Thumbnails decode from `thumbnail.jpg` (falling back to `photo.jpg`) on a
  two-operation background queue, downsample to 160 px, and are cached in an
  `NSCache`; rows without an image yet show a dark placeholder tile.
- Swiping a row left reveals Delete. Tapping it opens the existing
  `asset.delete.title` / `asset.delete.message` confirmation alert; confirming
  calls `RLVAssetStore -deleteAsset:error:` and refreshes the card and list,
  while cancelling or a failure restores the row.
- The photo info panel uses the same full-directory total
  (`RLVAssetStore -storageUsageBytesForAsset:`), so Live Photos no longer
  under-report by showing only `photo.jpg`.

### RetroLive Importer

- The storage page lists every photo present in the cache, newest-first by
  manifest capture date (falling back to the queue timestamp, then asset ID
  prefix). Each row shows a 44 pt thumbnail, the capture date, the Live Photo /
  Photo kind, and the photo's single combined cache total. Per-stage download
  and prepared byte breakdowns are not shown in the row.
- The thumbnail is downsampled off the main actor from the cached `photo.jpg`
  (falling back to the assembled `paired-photo.jpg` for assembly-only entries)
  and falls back to the Live Photo / photo SF Symbol while loading.
- Entries merge verified downloaded asset directories (`Downloads/Assets/<id>`)
  with committed assembly directories (`Assembly/Assets/<id>`) by asset ID.
  Temporary and quarantined data is not listed per photo; it remains included
  in the combined cache figure.
- Tapping a row pushes `StorageAssetPreviewView`, which loads the cached photo
  full-screen with the same pinch/double-tap zoom as the library preview; when
  a committed assembly exists, it requests and plays the paired
  `paired-photo.jpg` / `paired-video.mov` as a Live Photo.
- The preview's bottom action imports that photo straight from the cached
  files (`ImporterViewModel.importCachedPhoto(_:)`), without downloading it
  from the camera again and without requiring the camera to be connected.
  Live Photos reassemble locally if needed; the camera caption is fetched only
  when a paired API session exists, otherwise the photo is imported without a
  caption. Already-imported photos show a disabled “Imported” state; active
  queue rows show progress; unconfirmed submissions prompt via the existing
  confirmation-required state instead of creating a duplicate.
- Swiping a row left deletes that photo's cached download and committed
  assembly via `ImporterViewModel.deletePhotoStorageItem(_:)`, then refreshes
  the card and list. Rows for assets in the active import queue have deletion
  disabled so an in-flight import cannot lose its files.
- The clear-cache button lives alone in its own section above the per-photo
  list, drawn in the destructive red style, separate from the list. Clearing
  refreshes the overview and the per-photo list while preserving the active
  queue's assets as before.

## Data sources

### RetroLive Importer

- Device total / available: `volumeTotalCapacityKey` and
  `volumeAvailableCapacityForImportantUsageKey` (falling back to
  `volumeAvailableCapacityKey`) on the Application Support probe directory.
- `appBytes`: recursive allocated size of `Bundle.main.bundleURL` (hidden files
  skipped), computed off the main actor.
- `managedBytes`: existing combined cache figure (`Downloads` verified +
  temporary, `Assembly` committed + temporary).
- Per-photo entries: `DownloadStore.verifiedAssetStorageEntries()` reads each
  verified asset directory's allocated size, manifest `createdAt` / `motion`
  flag, and `photo.jpg` URL; `LivePhotoAssembler.committedAssemblyStorageUsage()`
  returns each committed assembly's size plus `paired-photo.jpg` and
  `paired-video.mov` URLs for preview.
  `ImporterViewModel.refreshStorageOverview()` merges both into
  `photoStorageItems` and prunes stale thumbnails.
- Single-item deletion: `DownloadStore.removeCachedAsset(assetId:)` and
  `LivePhotoAssembler.removeCommittedAssembly(assetId:)` remove one asset's
  files while skipping IDs active in download or assembly.

### RetroLive Camera

- Device total and free: `NSFileSystemSize` and `NSFileSystemFreeSize` from
  `attributesOfFileSystemForPath:` for the app's home directory.
- `appBytes`: recursive regular-file size of the app bundle path.
- `libraryBytes`: `RLVAssetStore.storageUsageBytes` over the store root
  (`Documents/RetroLive`, committed photos and staging data); surfaced to the
  user as “照片 / Photos” rather than “缓存 / Cache”.
- Per-photo bytes: `RLVAssetStore.storageUsageBytesForAsset:` over one committed
  asset directory. `RLVStorageSnapshot`, `RLVReadStorageSnapshot`, and
  `RLVStorageByteCount` are exposed from `RLVStorageViewController.h` so the
  Settings row and secondary page share one snapshot path.

## Localization

All new user-visible strings exist in every localization table of the affected
target: English, Simplified Chinese, Traditional Chinese (including TW and HK
variants), Japanese, French, Spanish, and Arabic. Format placeholders match the
English reference exactly.

## Verification

### Repository checks

- `python3 tools/test-localizations/run.py` passes for both targets.
- `plutil -lint` passes for every changed `.strings` file; `git diff --check`
  passes.
- Legacy and Classic targets build with the native build script; the asset
  store host runner covers `storageUsageBytesForAsset:` as well as the store
  total.
- The Importer target builds for the simulator and its test bundle passes.

### Device acceptance (pending)

1. Legacy on iPhone 4S / iOS 6 and Classic on an iOS 7/8 device: Settings shows
   one Storage row with the total footprint; tapping it opens the Storage page
   with the card summary, segments, legend, and `本体 / 照片` breakdown matching
   System Usage within rounding.
2. On the camera Storage page, every captured photo appears with its
   thumbnail and full directory total; opening a Live Photo's info panel shows
   the same total as its list row (not just the JPEG size).
3. Swipe one photo row on the camera Storage page, confirm deletion, and check
   the row disappears and the card/list totals drop; repeat with a cancel to
   confirm the row stays. Capture an asset, return to Storage, and confirm the
   card and per-photo list refresh.
4. Importer on a current iPhone: Settings > Storage shows the card's app/cache
   columns and legend, a visible mustard App slice next to the blue Cache
   slice, a standalone red clear-cache section above the list, and every cached
   photo row with a thumbnail and total size. Tap a row to preview the photo
   (and play an assembled Live Photo), swipe one row to delete it and confirm
   its row disappears and totals drop; then clear all and confirm the per-photo
   list becomes empty and cache values drop to near zero.
5. Enable large text and dark mode; confirm the card, legend, breakdown line,
   and per-photo rows remain legible and do not clip.