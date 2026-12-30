---
title: Device Photo Library Transfer
status: implemented-pending-device-validation
type: specification
---

# Device Photo Library Transfer

| Scope | Value |
| --- | --- |
| Targets | `RetroLiveCamera` (iOS 6), `RetroLiveClassic` (iOS 7/8), `RetroLiveImporter` (iOS 17) |
| Owner boundary | New `RLVSystemPhotoLibrary` (AssetsLibrary enumeration, export cache), new `RLVSystemPhotoSource` protocol/models, `RLVTransferRouter` composition, `RLVTransferService` lifecycle, `RLVSettingsViewController` opt-in, Importer asset-origin presentation and original-framing handling |
| Protocol impact | Additive V1 extension: `aspectRatio: "original"`, optional `AssetSummary.origin`, optional `DeviceInfo.capabilities.devicePhotoLibrary` |
| Default state | Off. The user must turn it on in Settings > Experimental on the old device |

## Outcome

When the experimental switch is on, the camera-side transfer server also exposes
photos that already exist in the old phone's Camera Roll (Saved Photos). A paired
Importer lists them beside committed RetroLive assets with a distinct origin,
imports them through the existing verified download, durable queue, and PhotoKit
photo-only path, and saves them as ordinary photos. Nothing is copied into the
RetroLive library, no camera library entry is created, and the old photo library
is never modified.

The feature is intentionally narrower than a general file browser:

- Only photo assets in `ALAssetsGroupSavedPhotos` (`ALAssetsFilter allPhotos`).
  Videos, albums other than the Camera Roll, and Photo Stream groups are excluded.
- A Live Photo captured on iOS 8 or later is transferred as its still photo only.
  Its motion companion is never exposed.
- No editing, deletion, upload, album management, or remote browsing from the
  modern device exists in this feature.
- No Live Photo assembly runs for device photos. They are imported as photo-only
  assets (no motion resource, no paired video).

## Product decisions

- **Opt-in experiment.** Settings gains an Experimental section with a switch
  labeled "Transfer Device Photos" (localized). It is off by default. On
  devices where filters require opt-in (iPhone 4S and earlier), the existing
  Experimental Filters switch shares this section as a second row instead of
  living in its own Filters section; the section footer includes both
  explanations there. Newer devices show only the Transfer Device Photos row.
- Turning the switch on requests photo access if it is still undetermined and
  stores the preference. If access is denied or restricted, an alert explains
  that access must be allowed in the system Settings; the toggle stays on so
  that granting access later needs no further configuration.
- Turning the switch on or off stops active sharing, which invalidates the
  current session token by the existing rule. A new sharing session is required
  for the change to take effect.
- While the switch is on, the transfer API exposes device photos only after
  pairing and bearer authorization, exactly like committed assets. The camera
  never shows device photo counts or content on the transfer screen, and it
  does not offer a camera-side picker.
- The Importer keeps committed RetroLive assets first, in the existing newest
  first order, followed by device photos newest first. Device photo tiles show
  a dedicated source badge; the grid gains a localized section heading and note
  for the group. Selection, preview, queue, storage preflight, duplicate
  history, and import states behave exactly as for photo-only assets.
- Permission denial never breaks committed-asset transfer. The device photo
  source contributes an empty list when access is unavailable.

## Protocol extension (additive to V1)

All existing V1 fields, endpoints, and authentication rules remain unchanged.
The Importer sends `X-RetroLive-Device-Photos: original` on every authorized
GET to declare support for uncropped photos. Require this value and the camera
opt-in for device library access. Without either, device counts and every list
page include only committed camera assets and direct device resources return
404. This keeps old Importers and camera receivers compatible. The header is
a format declaration and grants no authorization.

### Manifest

- `aspectRatio` accepts one additional value, `"original"`. It records that
  the photo has no RetroLive capture framing and must be presented and imported
  at its full source extent without a centered crop. Existing camera captures
  continue to use `4:3`, `1:1`, or `16:9`. The modern Importer skips all framing
  crops for `original` instead of computing a crop ratio. The camera detail view
  also preserves the full aperture when reading this framing from local storage.
- A device photo Manifest keeps every required V1 field:
  - `assetId` is a deterministic RFC 4122 version 5 style UUID derived from the
    source asset URL and a fixed RetroLive namespace. It stays stable across
    sharing sessions while the photo remains in the library. It never collides
    with random version 4 camera asset identifiers.
  - `createdAt` is the photo's library date in the canonical millisecond UTC form.
  - `orientation` is the EXIF orientation (1 to 8) of the exported JPEG.
  - `aspectRatio` is `"original"`.
  - `deviceModelIdentifier` is the transferring camera's model identifier.
  - `photo` describes the exported `photo.jpg` with its actual pixel dimensions,
    byte length, and SHA-256.
  - `thumbnail` describes a generated `thumbnail.jpg`. `motion` is absent.
- JPEG originals are exported byte for byte through the transfer cache so a
  normal import preserves the original encoding, EXIF, GPS, and software
  metadata. Images stored in other formats (for example PNG screenshots) are
  decoded with ImageIO and written as a new JPEG with orientation normalized to
  1; the Manifest records the converted file's real dimensions, length, and hash.
  Non-image or unreadable entries are omitted from the catalog rather than
  failing the whole listing.

### API

- `GET /api/v1/assets` appends visible device photos after committed assets.
  Each device photo item uses the existing `AssetSummary` shape plus
  `"origin": "deviceLibrary"`. Committed camera assets omit `origin` (readers
  treat an absent origin as `"camera"`). `hasMotion` is `false`,
  `manifestURL` is `/api/v1/assets/{assetId}/manifest`, and `thumbnailURL` is
  `/api/v1/assets/{assetId}/thumbnail`.
- Pagination stays cursor based on the last returned `assetId` over the merged
  list. `limit` keeps its `1...100` rule. A cursor that matches neither a
  committed asset nor a visible device photo returns `400` as before.
- `GET /api/v1/device` reports `assetCount` as the merged visible count and
  reports `capabilities.devicePhotoLibrary` as `true` while the experimental
  source is active and the header matches, and `false` otherwise. The other capability values are
  unchanged.
- `GET /api/v1/assets/{assetId}/manifest|photo|thumbnail` resolve committed
  assets first and then the active device photo source. Device photos support
  the same `200`/`206`/`416` byte-range behavior for `photo` and `thumbnail`,
  with `Content-Type: image/jpeg`. `manifest` is JSON. Materialization happens
  at most once per asset per sharing session.
- `GET /api/v1/assets/{assetId}/caption` returns `200` with `{"caption": null}`
  for a device photo, matching an asset without a caption.
- `GET /api/v1/assets/{assetId}/motion` returns `404` for a device photo.
- A device photo that disappeared from the library, an unknown UUID, or a
  failed export returns `404`. Malformed request paths keep their current
  behavior.
- When the experimental source is inactive, responses and behavior are exactly
  those of the existing API.

## Camera-side design

### Components

- `RLVSystemPhotoSource.h/.m` (`Shared/Transfer`): Foundation-only protocol and
  value objects (`RLVSystemPhotoSummary`, `RLVSystemPhotoResources`). It imports
  no AssetsLibrary symbol so host runners and the router test compile on macOS.
- `RLVSystemPhotoLibrary.h/.m` (`Shared/Transfer`): AssetsLibrary-backed source.
  It owns enumeration, access state, lazy export, Manifest generation, and the
  per-session cache. It is compiled only into the camera targets.
- `RLVTransferRouter` receives an optional `systemPhotoSource` in its designated
  initializer. The existing initializer passes `nil`, preserving old tests and
  behavior. `RLVAssetStore` remains the sole authority for committed assets;
  the system source is consulted only when a UUID does not resolve in the store.
- `RLVTransferService` creates a source for each sharing session when
  `RLVSystemPhotoTransferEnabled()` is true, using
  `RetroLive/Temporary/SystemPhotos/{sessionId}` beneath the shared asset store root, and
  releases it and removes that cache directory on stop. Because the directory
  lives under `Temporary`, normal startup recovery also discards it if the app
  was killed while sharing.
- `RLVSettingsViewController` owns the switch, preference write, access request,
  and denial alert. The preference key is
  `RLVSystemPhotoTransferEnabled`, exposed through
  `RLVSystemPhotoTransferEnabledDefaultsKey` and
  `RLVSystemPhotoTransferEnabled()` in `RLVSystemPhotoLibrary.h`.

### Enumeration

- Uses `ALAssetsLibrary` with the `ALAssetsGroupSavedPhotos` group and the
  photos-only filter. It remains compatible with the iOS 6 SDK and with the
  iOS 7/8 Classic target.
- The first listing call triggers the system photos permission prompt on a
  device whose authorization is undetermined. The Settings switch also calls
  `+requestAccessWithCompletion:` so the prompt appears while the user is
  looking at the switch.
- Enumeration runs on the transfer worker thread but blocks on a bounded
  semaphore until AssetsLibrary calls back. Results are cached in memory for the
  sharing session, sorted newest first with the asset identifier as tie-breaker.
  Every listed item must have a source URL, a date, and a valid derived UUID;
  malformed entries are skipped.
- When access is denied or restricted, `photoSummariesWithError:` returns an
  empty array and an error; the router treats that as zero device photos.

### Lazy export and cache

Export happens on demand when a manifest, photo, or thumbnail is requested for
a device photo identifier. Work is serialized per source.

1. Resolve the `ALAsset` by its recorded URL, read the default representation,
   and stream bytes in fixed-size chunks into
   `Temporary/SystemPhotos/{sessionId}/{assetId}`.
2. If the original is already JPEG, keep those bytes as `photo.jpg`. Otherwise
   decode the full image with orientation applied through ImageIO and write a
   JPEG to `photo.jpg`; set the Manifest orientation to 1 for this conversion
   path. Unreadable or zero-length results fail the request and remove the
   partial directory.
3. Read the stored JPEG's pixel dimensions and EXIF orientation for the
   Manifest. Generate `thumbnail.jpg` from it with ImageIO, maximum pixel size
   320, JPEG quality 0.78, matching committed-asset thumbnail practice.
4. Hash `photo.jpg` and `thumbnail.jpg` with SHA-256, build the Manifest V1
   dictionary, validate it with `RLVManifest`, and write `manifest.json`
   atomically. Subsequent requests in the same session reuse the cached files.

Stopping rejects pending requests and shuts down active client connections.
Each session owns a unique export directory. Cancel queued exports and clean
up again after the current export exits, including during rapid restarts.
The cache is derived data only: it is removed on stop, on the next start, and
by startup temporary-file recovery. It is never listed by `RLVAssetStore` and
is not part of the camera library.

## Importer-side design

- `CameraAssetSummary` gains optional `origin` (`camera` or `deviceLibrary`).
  The API client rejects an unknown non-nil origin as an invalid payload while
  still accepting an absent origin as a camera asset. Persisted queue items
  without the field keep decoding.
- `CameraDeviceInfo.Capabilities` gains optional `devicePhotoLibrary`; it is
  informational and never required to list assets.
- `ManifestV1.AspectRatio` gains `original`. `FramingGeometry` and
  `ImageFraming` treat it as the identity framing: previews, thumbnails, and
  imported-library thumbnails return the decoded image unchanged.
- On the paired device screen the asset grid keeps camera assets in their
  existing grid and renders device photos in a second grid below a localized
  section heading and note. Device photo tiles carry a source badge and expose
  the source in their accessibility label. Preview, selection, multi-select
  import, queue rows, storage preflight, imported-library history, and
  duplicate protection use the existing code paths without a device photo
  branch.
- Because a device photo Manifest has no motion, the queue imports
  `Downloads/Assets/{assetId}/photo.jpg` directly through `importPhoto`, which
  preserves the exported JPEG bytes, sets the Photos creation date from
  `createdAt`, and reads GPS location from the JPEG EXIF. No assembly step or
  paired video is produced.
- The Importer needs no new permission; it only downloads from the paired
  camera over the existing local network session.

## Localization

New user-visible strings are added in all nine supported locale families for
both apps:

- Camera `Localizable.strings`: the Experimental section title, the switch
  title, footer text, and the access-denied alert title and message.
- Camera `InfoPlist.strings` (Legacy and Classic): `NSPhotoLibraryUsageDescription`.
  Both `Info.plist` files also include the key as the development-language
  fallback.
- Importer `Localizable.strings`: the device photo section heading and note and
  the device photo kind/source label used by accessibility.

## Security and privacy

- The feature is off by default and only exposed while sharing is active and
  after the existing six-digit pairing exchange and bearer authorization.
- The transfer API remains read-only; no route accepts uploads, changes, or
  deletions of device photos.
- Pairing codes, tokens, photo bytes, filenames, and private paths are never
  logged. File paths are resolved only from cached derived identifiers.
- Temporary exported copies live in the app's temporary container and are
  removed when sharing stops or the app backgrounds (sharing stop) and on next
  startup recovery.

## Repository delivery standard

1. Protocol files (`manifest.schema.json`, `api.openapi.yaml`), shared examples
   or fixture cases, and both production validators agree on `"original"` and
   the optional response fields.
2. `tools/test-manifest-fixtures/run.py` covers `aspectRatio: "original"` as
   valid alongside the existing invalid enum cases.
3. `tools/test-transfer-router/main.m` uses a fake `RLVSystemPhotoSource` to
   prove: merged list order and `origin`; pagination across the boundary;
   `assetCount` and `devicePhotoLibrary` capability; manifest/photo/thumbnail
   resolution and byte ranges; null caption; 404 for motion, unknown ids, and
   deleted entries; unchanged behavior when no source is supplied.
4. Importer tests cover decoding of `origin` and rejection of an unknown value,
   acceptance of `"original"` in a Manifest, and identity framing in
   `ImageFraming`.
5. Common repository gates pass: `plutil -lint`, localization coverage for all
   nine locales, `git diff --check`, both camera targets compile with the
   documented toolchains, and the Importer target builds and its tests run where
   the simulator test service is available.

## Physical-device acceptance

Record on one iOS 6 Legacy device and one iOS 7/8 Classic device with a paired
modern Importer:

1. Turning the experimental switch on shows the system Photos prompt; denying
   it shows the alert and leaves committed-asset sharing unaffected; allowing
   it later in Settings exposes the device photos without reinstalling.
2. Sharing with the switch on lists both committed RetroLive assets and device
   photos on the Importer; camera assets come first, device photos second with
   the section heading, source badge, and newest-first order.
3. Import three JPEG camera-roll photos. Each imported photo matches the
   original JPEG bytes, shows the original capture date and location, has no
   Live Photo badge, and triggers no paired-video generation.
4. Import at least one non-JPEG photo (for example a screenshot) and confirm it
   imports as a normal JPEG at full extent without cropping or rotation errors.
5. A photo with a portrait EXIF orientation and a non-4:3 ratio is displayed and
   imported at its original proportions in the grid, preview, and Photos.
6. Paginate a library with more than 100 photos without duplicates or omissions,
   and import a selection across the camera/device-photo boundary.
7. Re-importing a device photo already imported is blocked by import history;
   deleting the photo from the old device makes its tile disappear after a new
   pairing session and returns 404 for direct resource requests.
8. Check stop during export, backgrounding and immediate restart. An old
   request cannot deliver bytes or leave files in the next session. An older
   Importer and a camera receiver must see only camera captures.
   Turning the experimental switch off, or stopping sharing, clears the cache
   and invalidates device photo access; reopening sharing with it off returns
   only committed assets.
9. Attempting manifests, photos, thumbnails, ranges, captions, and motion for
   authorized and unauthorized requests produces the specified statuses, and
   no photo bytes or tokens appear in logs.

Current-SDK builds, host runners, and simulator tests prove source integration
only; they are not evidence of AssetsLibrary permission, Camera Roll
enumeration, or real-device performance.

## Explicitly deferred

- Videos, Photo Stream, shared albums, and non-Camera-Roll groups
- Transferring the motion part of iOS 8 Live Photos
- Camera-side browsing, filtering, or picking of device photos
- Incremental or thumbnail-only listing before full catalog enumeration
- Editing, metadata rewriting, or deletion of device photos