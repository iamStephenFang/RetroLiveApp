---
title: Modern Import Workflow
status: implemented-pending-device-validation
type: specification
---

# Modern Import Workflow

## Product boundary

The modern importer discovers and pairs with a camera, downloads committed assets
through the read-only API, and commits only verified resources to its immutable
cache. It then converts a verified photo-plus-motion asset into new paired
resources and imports them into Photos as one Live Photo. A photo-only fallback
is imported as a normal photo.

The immutable files under `Downloads/Assets` are never edited. Assembly writes
generated resources under `Assembly/{assetId}`, validates their identity and
timing, and only then calls PhotoKit.

The asset list also supports multi-selection backed by a durable serial queue.
Queue state is persisted independently from SwiftUI view state. Storage
preflight, usage reporting, and cleanup remain within the download and assembly
stores that own those directories.

## Navigation, preview, and imported library

The importer is a system `TabView` application with three destinations:

1. **Devices** owns discovery, pairing, the remote asset grid, and the import queue.
2. **Library** shows only Photos assets whose local identifiers are present in
   RetroLive's successful import history.
3. **Settings** owns preview preferences, global cache usage and cleanup, system
   access, and version details. The About section links to the release notes,
   privacy policy, and official RetroLive website.

On iOS 26 and later, Library and Settings share the main Liquid Glass tab group,
with Devices occupying the separate trailing position. Devices remains a page
destination, not a sheet action; the initial selection remains Devices. The
observable requirement is the trailing placement with an explicit device label
and icon and no searchable field. The exact system tab role used to achieve it
(the search-role workaround on iOS 26, the prominent role on iOS 27 and later)
is an implementation detail that may adapt to platform behavior; if a system
update makes the workaround impossible, falling back to the platform's ordinary
tab order is acceptable and should be recorded in the implementation notes.
Hide the tab bar throughout the connected camera grid, including batch selection,
and in asset previews. Restore the tabs on return to the device list.
Earlier systems retain the ordinary Devices, Library, Settings tab order.

The importer supports portrait and landscape orientations on iPhone so it fills
the iPhone Duo displays and participates in Split View instead of being scaled.
The Devices destination keeps a single navigation stack at every width: device
discovery, pairing, and import form one linear flow, so a split-view sidebar
would duplicate the empty state and reduce the space available to the asset
grid. Device discovery and pairing content stay within a centered readable
width, while the asset grid expands adaptively across regular widths (iPhone Duo
inner display, iPad). Onboarding and media previews show one page within the safe
area at rest. Resizing the window or switching displays preserves the current
page. On first launch, Continue opens the features and privacy page. Swiping
and Back update the page indicator and action together. A second tap during
the transition must not skip the features page. Only Get Started on the
settled second page completes onboarding. Verify both directions on the
outer and inner displays and in a narrow Split View. The system places Back
with the navigation controls as the device changes orientation or folds.
Toolbar actions use
icon-and-title labels so they remain available in the vertical bar on the
iPhone Duo outer display. The number of selected assets stays visible even
when toolbar buttons show only icons.

Preview navigation stacks a localized day above the time. On iOS 26 and later,
center both lines in one Liquid Glass capsule as the user pages. Identify an import
date used in place of a missing capture date. For imported photos the info
button or an upward swipe on fitted media opens details below the photo.
Paging updates both together. The selected info button or a downward swipe
on fitted media closes details. Zoomed pans move only the image. Keep captions,
file metadata, location when available, import time and retry accessible.
Use spacing, alignment and line breaks for metadata without dot separators.

Outside selection mode, tapping a remote asset opens a preview and never starts
an import. A connected photo preview shows the current camera edit, reusing the
local full-resolution still only when it matches the camera's photo resource.
A motion preview may
show the existing thumbnail while one verified download and assembly pass creates
the valid resource pair for `PHLivePhotoView`, retaining the system press-to-play
interaction. Import reuses those committed resources and remains an explicit
action in the preview.

The imported library requests read access only in response to the user opening
the library and choosing to grant access. It fetches only local identifiers from
RetroLive's import history; deleting a Photos asset makes it disappear from this
view without altering the history journal. A limited selection or a missing
fetch result must not clear duplicate protection. An explicit deletion in the
Importer clears the record only after Photos confirms deletion.

## Discover, pair, download, and verify

### Nearby and remembered cameras

Show the connection diagram when discovery is empty. Follow the
[QR pairing entry points](qr-code-pairing.md#entry-point).
Keep camera name and host:port on two lines, with the remembered mark beside
the name. List marked cameras under saved addresses even while discoverable.
Reserve nearby devices for live services without a remembered mark.
Mark a saved route as discovered only while its Bonjour service is present.
When several saved addresses share a display name and have no live service,
show the name once with an expandable address count. Expanding must expose
each endpoint for independent connection. Keep live services individually
selectable even when names match. Grouping never changes pairing records.
Prefer a live Bonjour service over its saved
address. Its hostname and resolved IPv4 addresses on the advertised port are
alternate routes to the same service. Ignore hostname case and a final DNS dot.
Keep the saved route available when discovery stops or the service disappears.
Names alone cannot distinguish cameras. A saved Bonjour service can hint at a
new address after a move, but a display name never establishes identity.

Use the device ID returned by the camera for saved identity. Settings counts
each ID once. Prefer the most recent usable pairing among older duplicate
records, falling back to the latest entry when re-pairing is required. Forgetting
a device removes all its saved entries. A live service remains selectable.
Show the remembered checkmark only for an unambiguous, usable pairing.

Verify discovery before and after a scan, a changed address after reconnection,
a relaunch without discovery, and forgetting. Two same-named cameras at
distinct endpoints must remain selectable. When two saved IDs share an address,
show one unmarked route and resolve the ID on selection. If the camera reports
an unfamiliar ID, require pairing and retain the previous camera's record.
Pairing with remembering disabled clears only the confirmed device's entries.

When a remembered camera restarts sharing, one selection should reconnect
without showing the code field. Refresh an empty pairing list on selection.
Recheck an unavailable saved record before asking for a code. If the
credential store remains unreadable, offer retry or manual pairing and
preserve the record. Discard pending retries
when the user leaves or switches cameras.

Before automatic reconnect, request health without authorization. If the
reported ID belongs to another remembered camera, use that camera's pairing
and update only its route after successful verification. When health omits
the ID, require a new code immediately without repeating the health request
and keep the saved records. Never send a saved
temporary session based on an address or service name alone.

### Technical design

- NetServiceBrowser discovers and resolves _retrolive._tcp. services on the local network.
- CameraAPIClient owns API paths, JSON decoding, bearer authorization, status-code mapping, and URLSession requests.
- QR confirmation and typing six digits share the same pairing flow. A confirmed scan uses the displayed code even if an earlier session exists. Reconnect matches the device ID across Bonjour and scanned endpoints. Only older cameras require a temporary session in Keychain. New cameras exchange a challenge proof for a fresh 15-minute bearer session.
- Keep the saved credential when offline or when an address now belongs to a different device. Offer retry or manual pairing. A rejected credential returns the importer to pairing.
- DownloadStore owns Application Support/RetroLive/Downloads.
- Downloads first fetch and parse Manifest V1, then stream photo and optional motion resources into Temporary/{assetId}.
- A complete partial file that passes length and digest verification is
  committed without another request. A corrupt complete partial restarts at zero.
- Existing partial files use Range bytes=N-. A 206 response appends; a 200 response safely restarts that resource.
- File length and incremental SHA-256 must match the Manifest before the staging directory is atomically moved to Assets/{assetId}.
- A committed cache entry is reusable only after a fresh validation. Corrupted cache entries are rejected rather than exposed.
- Online downloads compare the current camera Manifest against the cached
  version before reuse. A filter edit replaces changed resources only after
  verification. A frame-only edit reuses the media and updates the selected time.
  Explicit imports from Settings use the local snapshot and work offline.
- Original and assembly directories remain separate. Reuse paired output with
  a cached source only when its recorded source Manifest matches that source.
- Cache cleanup and individual deletion protect files in use by a Settings
  import through completion of the Photos submission.

### Repository delivery standard

1. Discovery, pairing, device information, pagination, manifest loading, and bearer request construction are represented by production code.
2. Download code supports complete responses and Range resume without loading the full movie into memory.
3. Manifest parsing, safe filenames, expected byte lengths, and SHA-256 are enforced before commit.
4. The SwiftUI flow displays discovery, pairing, restoring, unreachable-remembered-device, asset list, busy/progress, retryable failure, cached, and imported states without flashing the pairing screen for a remembered device.
5. API and store boundaries accept injected URLSession and filesystem roots for deterministic tests.
6. The importer target and test bundle compile with the current iOS SDK; protocol and legacy-camera regression checks remain green.
7. Selected assets enter a durable queue that runs one import pipeline at a time,
   restores safe work after relaunch, and converts an interrupted PhotoKit write
   into `needsConfirmation` rather than retrying it.
8. Preflight estimates additional download, committed assembly, and peak attempt
   space with a safety margin. Settings presents the combined size as a single
   RetroLive cache rather than exposing implementation-specific categories.
9. The single cache cleanup action is global across all paired devices and import
   sessions. It removes eligible downloaded, prepared, and temporary files,
   protects active queue asset identifiers, and never removes camera originals
   or assets already committed to Photos.

### Device acceptance

1. Discover and resolve one iOS 6 Legacy and one iOS 8 Classic camera over Bonjour.
2. Reject an incorrect code, pair with the displayed code, and recover from expired/replaced tokens.
3. Pair once with **Remember This Device**, stop and restart camera sharing, relaunch both apps, and reconnect without entering the pairing code again. When the camera is unreachable, verify the retry and re-pair actions appear while the saved credential remains intact.
4. Paginate at least 120 assets without duplicates or missing identifiers.
5. Interrupt and resume at least three photo and three movie downloads; committed bytes and SHA-256 match the Manifest.
6. Relaunch during a partial download and resume without exposing the partial asset.
7. Lose and restore Wi-Fi, stop and restart camera sharing, and recover through a clear retry path without re-pairing a remembered device.
8. Verify progress remains responsive and cache cleanup never modifies camera-side originals.

## Assemble and import

### Goal and input contract

Assembly starts only from a `CachedAsset` whose Manifest, byte lengths, and
SHA-256 values have just been validated. It produces either one normal photo or
one Live Photo in the system Photos library. It does not repair corrupt source
media, infer a missing still time, or fabricate motion for a photo-only asset.

The following preconditions are enforced before PhotoKit is called:

1. `assetId` is the canonical UUID from the validated Manifest and is also used
   as the Live Photo content identifier.
2. The cached JPEG exists and remains readable. For a motion asset, the cached
   MOV also exists, contains at least one video track, and has a positive duration.
3. `motion.stillImageTimeSeconds` is finite, non-negative, and strictly less
   than the actual MOV duration. The actual media duration is authoritative when
   it differs slightly from the Manifest duration.
4. A photo-only Manifest has no motion input or generated paired-video output.
5. The device has sufficient free space for a second JPEG and remuxed MOV. A
   storage failure is reported without deleting the verified download cache.

### Implementation baseline

Delivered slices and historical status are recorded in
[Phase 5 — Live Photo Import](../history/phase-05-live-photo-import.md).
The remaining gaps are the verification evidence and physical-device acceptance
matrix below.

### Work breakdown

#### P5.1 Assembly workspace and lifecycle

- `LivePhotoAssembler` owns `Application Support/RetroLive/Assembly` and no
  other component writes generated paired resources there.
- Each attempt writes to `Temporary/{assetId}-{attemptId}`. It never edits or
  moves a file under `Downloads/Assets/{assetId}`.
- Generated files are fully closed and validated before the attempt directory is
  renamed to `Assets/{assetId}`. Replacement uses a filesystem-level replace or
  backup-and-restore sequence so an old valid assembly is not deleted before the
  new one can be committed.
- Startup recovery removes abandoned attempt directories. A committed assembly
  may be reused only after its identifiers, tracks, and timing metadata are
  validated again.
- Assembly failure removes only the current attempt. Downloaded originals and a
  previously committed valid assembly remain available for retry.

#### P5.2 Paired JPEG generation

- Copy the source image through ImageIO and preserve the original image type,
  dimensions, orientation, color profile, EXIF, and other metadata unless
  ImageIO must normalize the container.
- Add the shared identifier at Apple Maker dictionary key `17` without replacing
  unrelated Maker metadata.
- Reopen the generated image and validate it against the
  [Live Photo Assembly](../reference/live-photo-assembly.md) paired-media
  contract (decode, dimensions, orientation, exact identifier).
- The source and generated JPEG hashes are recorded during tests to prove the
  source was not modified; byte equality between source and generated JPEG is
  not expected because metadata changes.

#### P5.3 Paired MOV generation

- Use `AVAssetReader` and `AVAssetWriter` with `outputSettings: nil` for source
  video and audio tracks. This remuxes compressed samples and avoids deliberate
  transcoding.
- Preserve every supported video and audio track, sample timing, preferred
  transform, and movie duration. Unsupported non-audio/video tracks are not
  copied and are documented rather than silently treated as required.
- Write `com.apple.quicktime.content.identifier` with the same identifier used
  in the JPEG.
- Add a timed `mdta/com.apple.quicktime.still-image-time` metadata sample at
  `motion.stillImageTimeSeconds`. Use a stable timescale and ensure the sample
  range remains inside the movie duration.
- Treat reader failure, writer failure, cancelled transfer, missing video,
  invalid timing, or failure to append any sample as a failed assembly. Cancel
  the other tracks and finish every continuation exactly once.
- Reopen the generated MOV and validate it against the paired-media contract,
  with timestamp and duration tolerances of `max(1/600 second, one source video
  frame)` and exact equality for the content identifier and transform.

#### P5.4 PhotoKit import boundary

- Request `.addOnly` authorization immediately before the first import. Explain
  `.denied` and `.restricted` separately from media/assembly failures and provide
  a path to Settings after denial.
- For a motion asset, submit `.photo` and `.pairedVideo` on one
  `PHAssetCreationRequest`. For a photo-only asset, submit only `.photo`.
- Set `shouldMoveFile = false`; PhotoKit must not consume the assembly cache.
- Set the PhotoKit creation date from the Manifest's validated
  `createdAt` timestamp for both photo-only and paired imports.
- Set the Photos asset location from valid GPS coordinates embedded in the
  JPEG, including hemisphere references, for both photo-only and paired imports.
  JPEGs without valid GPS coordinates remain eligible for import.
- Fetch the current caption from the paired camera just before submission and
  save it with the import record for the Importer information panel. A camera
  without the caption route can still import. On iOS 27 or later, also set the
  caption in the Photos creation request for both asset types. This is a
  snapshot taken at import time.
- Treat `performChanges` completion plus a non-empty placeholder local identifier
  as the success boundary. Do not report success when only assembly completed.
- Wrap PhotoKit behind an injectable protocol so unit tests can cover permission,
  resource selection, success, and failure without writing to the real library.

#### P5.5 Import journal and duplicate protection

PhotoKit and the local filesystem cannot participate in one atomic transaction.
With add-only permission the app also cannot scan Photos after a crash to discover
whether an interrupted submission succeeded. The importer therefore uses a durable
journal instead of claiming impossible cross-system atomicity.

The per-asset states are:

```text
notImported -> assembling -> ready -> submitting -> imported
                    |          |           |
                    +----------+-----------+-> failed / needsConfirmation
```

- Persist `submitting` atomically before calling `performChanges` and persist
  `imported` only after PhotoKit returns success and a local identifier.
- An `imported` record contains `assetId`, import kind, Photos local identifier,
  assembly fingerprint/version, and import date. Repeated taps return this record
  and never call PhotoKit again.
- A stale `submitting` record becomes `needsConfirmation` after relaunch. The app
  must not retry it automatically because that could create a duplicate. The user
  may confirm that the asset exists or explicitly choose to import again.
- A known PhotoKit failure returns to a retryable state. Failure to persist the
  success record is surfaced as `needsConfirmation`, not as an ordinary retry.
- In-memory in-flight ownership is acquired synchronously before starting a Task,
  so rapid repeated taps cannot launch concurrent assembly/import operations for
  the same asset.
- Journal writes use atomic replacement. Corrupt journal data is retained for
  diagnostics and surfaced explicitly rather than overwritten with an empty file.

#### P5.6 UI, cancellation, and diagnostics

- Present assets in a dense, width-adaptive thumbnail grid. Keep three columns
  on standard iPhone widths, allow four on wider iPhones, and use additional
  columns when larger devices have enough space. In selection mode the whole
  tile toggles selection and shows a clear checkmark; outside selection mode the
  same tile opens the preview. Group by capture day, with state on the image.
- Keep the connected camera name, connection status and asset count visible
  above the grid and model and OS accessible from the device menu. A compact
  bottom queue summary must surface failures and uncertain results and open
  the full queue with pause, resume, cancellation, retry and cleanup controls.
  During selection, replace the queue summary with a horizontally scrollable
  strip above the batch actions. Show only selected photos in import order.
  Reveal each newly checked photo and remove deselected photos immediately.
  Hide the empty strip. Import submits the entire selection, including photos
  scrolled out of view. Cancelling selection restores any existing queue summary.
- Keep the main-grid selection control in the trailing navigation area. A preview
  repeats the selection control in its trailing toolbar and keeps import as a
  separate bottom action.
- Use system semantic backgrounds for content surfaces and let navigation and
  controls adopt the platform appearance. Reserve accent colors for primary
  actions and meaningful status instead of decorative container backgrounds.
- Show distinct tile states for assembling, awaiting Photos permission, importing,
  imported, retryable failure, and result-needs-confirmation. Download progress
  remains separate from assembly and import state.
- Error text identifies the failed stage and provides only valid actions: retry,
  open Settings, or confirm/re-import. It must not label an uncertain PhotoKit
  submission as failed.
- Disconnecting from the camera does not cancel an import that already owns a
  verified local cache. Navigating away may hide progress but must not start a
  second operation.
- Log `assetId`, stage, attempt identifier, duration, and stable error category.
  Never log pairing tokens, media bytes, or full private filesystem paths.

### Technical structure

```text
CachedAsset (verified, immutable)
        |
        v
LivePhotoAssembler ----> Assembly/Temporary/{assetId}-{attemptId}
        |                         |
        |                  validate generated pair
        |                         |
        +----------------> Assembly/Assets/{assetId}
                                  |
                         ImportCoordinator
                         /               \
                 ImportJournal       PhotoLibraryWriting
                    (durable)          (PhotoKit adapter)
                         \               /
                          imported / needsConfirmation
```

`ImportCoordinator` owns the state transition and duplicate guard. The assembler,
journal, clock/identifier generator, and PhotoKit adapter are injected. This keeps
AVFoundation/ImageIO integration tests separate from deterministic coordinator
tests and prevents SwiftUI from becoming the transaction owner.

### Repository delivery standard

The import workflow is repository-complete only when all of the following are true:

1. **Source isolation:** no assembly/import success, failure, cancellation, cleanup, or
   retry changes any byte or filename under `Downloads/Assets`.
2. **Transactional output:** abandoned staging is recoverable and committing a
   replacement cannot destroy the last valid assembly on a failed move.
3. **JPEG contract:** the generated JPEG decodes, preserves expected dimensions
   and orientation, and contains the exact shared content identifier.
4. **MOV contract:** the generated MOV contains the same identifier, a timed
   still-image metadata sample at the declared time within the defined tolerance,
   a playable video track, expected audio presence, duration, and transform.
5. **No deliberate re-encode:** compressed video/audio samples use pass-through
   reader/writer settings; an automated test compares track codec descriptions
   and representative sample sizes/timestamps before and after remuxing.
6. **Correct resource decision:** `Manifest.motion != nil` produces exactly
   `.photo + .pairedVideo`; `motion == nil` produces exactly `.photo` and no MOV.
7. **Explicit failures:** invalid timing, unreadable image, missing video track,
   reader/writer/metadata failure, insufficient space, permission denial,
   PhotoKit failure, journal corruption, and uncertain submission have distinct
   error categories and user-visible recovery paths.
8. **Duplicate protection:** confirmed imports and concurrent taps never submit
   twice. An interrupted/uncertain submission never retries automatically.
9. **Testability:** filesystem roots, PhotoKit adapter, journal, and attempt ID are
   injectable. Tests do not depend on the user's Photos library.
10. **Build quality:** the importer app and test bundle compile without new
    warnings attributable to changed import-workflow files; focused tests pass.
    Common repository gates (see
    [Verification Guide](../reference/verification-guide.md)) also pass.
    Warnings-as-errors may be applied in CI or to new files where the build
    system supports it, rather than requiring per-file tooling overrides.

### Automated verification matrix

| Area | Required cases | Passing evidence |
| --- | --- | --- |
| JPEG assembly | metadata insertion, existing Maker metadata, orientation/color metadata, unreadable input | Reopened output assertions and unchanged source hash |
| MOV assembly | video-only, video+audio, rotated video, boundary still times, invalid/empty tracks, forced reader/writer failure | Reopened AVAsset track/metadata assertions and unchanged source hash |
| Commit/recovery | clean commit, valid replacement, failed replacement, abandoned staging, cancellation | Filesystem integration tests using a temporary root |
| Import decision | motion and photo-only manifests | Mock adapter receives exact resource types and URLs |
| Authorization | authorized, denied, restricted, later granted | Coordinator tests assert state and recovery action |
| Journal | first import, repeated tap, concurrent tap, corrupt file, write failure, stale `submitting` | Deterministic state-transition tests across store re-creation |
| PhotoKit result | success with identifier, failure, missing placeholder, interruption/unknown result | `imported`, retryable, or `needsConfirmation` asserted as appropriate |

Synthetic JPEG/MOV fixtures are generated or checked into the test bundle with
known dimensions, transform, codec, duration, audio presence, and still time.
Tests must inspect the timed metadata sample itself; merely finding a metadata
track is not sufficient.

### Physical-device acceptance

Run on at least one modern iPhone using source assets transferred from both the
iOS 6 Legacy target and the iOS 8 Classic target. Record device/OS/app build,
asset IDs, screenshots or screen recordings, and pass/fail notes.

1. Import ten motion assets covering portrait, both landscape orientations,
   front/rear camera, with-audio, and without-audio. Each appears as exactly one
   playable Live Photo in Photos.
2. Long-press playback has the correct still frame, direction, orientation, and
   audio. Compare the displayed still point with the Manifest; error is no more
   than 200 ms.
3. Import at least three photo-only assets. Each appears as a normal photo,
   has no Live Photo badge, and no paired video is generated or submitted.
4. Deny Photos access, retry, grant access in Settings, and finish the import.
   Verified downloads and committed assemblies remain reusable throughout.
5. Force-quit during assembly. Relaunch cleans staging, preserves originals, and
   completes a retry without duplicate output.
6. Force-quit immediately before and during PhotoKit submission. Relaunch shows
   `needsConfirmation` and does not automatically submit again.
7. Tap the import action repeatedly and concurrently for one asset. PhotoKit is
   invoked once. Reopening an asset with a confirmed history record also creates
   no duplicate.
8. Fill storage until assembly fails, then free space and retry. The cached source
   remains checksum-valid and no success history is written for the failed run.
9. Compare all source filenames, sizes, and SHA-256 values before and after the
   suite and confirm no source byte was modified.
10. Relaunch the app and verify imported, retryable, and needs-confirmation states
    are restored from durable data rather than inferred from the current UI.
11. Import one motion asset for each `4:3`, `1:1`, and `16:9` capture ratio.
    Verify that the generated JPEG and MOV share the requested display ratio,
    retain valid duration/audio and still-time metadata, show no still-to-motion
    framing jump in Photos, and leave cached source hashes unchanged.

### Definition of done

The import workflow is complete only when the repository delivery standard passes, the
physical-device acceptance sheet is attached to the release record, and every
failure or unperformed case is listed explicitly. Simulator compilation alone is
not delivery evidence for PhotoKit persistence or Live Photo playback.

## Explicitly deferred

- Remote deletion or upload to the legacy camera
- Internet or cloud transfer
- Encrypted transport beyond the existing trusted-LAN HTTP design
- Background URLSession scheduling
- Editing, sharing extensions, albums, or cloud sync of import history

Current-host compilation and unit tests do not replace Bonjour, real network interruption, Live Photo playback, Photos permission, or PhotoKit persistence checks on a physical modern iPhone.
