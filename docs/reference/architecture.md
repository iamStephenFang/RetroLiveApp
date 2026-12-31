---
title: Architecture
status: current
type: reference
---

# Architecture

RetroLive consists of two legacy camera targets and one modern importer. The
camera targets share Objective-C capture, storage, library, Manifest, and
transfer code. The Swift importer communicates only through the versioned
protocol and does not share legacy implementation code.

## Repository layout

| Path | Contents |
| --- | --- |
| `legacy-camera/` | Objective-C camera targets and their shared core |
| `modern-importer/` | SwiftUI importer and XCTest target |
| `protocol/` | JSON Schema, OpenAPI contract, and shared examples |
| `tools/` | Dependency-free host-side validation and test runners |
| `scripts/` | Repository workflow and build automation |
| `docs/` | Architecture, formats, build notes, delivery notes, and test plans |
| `design/` | Source artwork and interface-icon tooling |

## System overview

```text
Legacy UI (iOS 6) ----\
                       -> RLVCaptureController -> RLVAssetStore
Classic UI (iOS 8) ---/                         -> committed camera assets
                                                           |
                                                  RLVTransferService
                                                           |
                                                read-only HTTP + Bonjour
                                                           |
                     +-------------------------------------+-------------------------------------+
                     |                                                                           |
            CameraAPIClient                                                           RLVTransferBrowser
                     |                                                                           |
              DownloadStore                                                           RLVTransferClient
                     |                                                                           |
        verified immutable cache                                                  downloaded staging directory
                     |                                                                           |
        LivePhotoAssembler -> ImportCoordinator                              RLVAssetStore import commit
                     |
                  PhotoKit
```

## Component ownership

| Component | Owns | Must not own |
| --- | --- | --- |
| Legacy and Classic UI | Layout, gestures, navigation, and user-visible state | AVFoundation device configuration or asset paths |
| `RLVPreviewInteractionController` | Focus and zoom gesture recognition, feedback request identity, and preview hit-testing | Device configuration, retained zoom factors, or the camera session |
| `RLVFocusReticleView`, `RLVZoomIndicatorView`, `RLVLiveCaptureIndicatorView` | Self-managed indicator presentation, animation, and accessibility text | Camera state, capture requests, or layout of sibling controls |
| `RLVThumbnailLoader` | Manifest/asset lookup, downsampled thumbnail decoding, and stale-request cancellation | View updates or queue ownership beyond its own work |
| `RLVCaptureController` | Capture session, inputs/outputs, audio fallback session, still and rolling-motion capture, zoom capability clamping, active filter and shutter-time snapshot | Permanent asset-directory commits |
| `RLVCameraFilter` and `RLVFilterPipeline` | Filter catalogues, Classic Core Image effects, Legacy vImage transforms and JPEG filtering | Camera session lifecycle, UI, or asset paths |
| `RLVFilteredPreviewRenderer` | Coalesced preview delivery via Classic GLKView or Legacy CGImage | Camera state, view layout, or capture requests |
| `RLVFrameMovieRecorder` | Rolling-movie sample encoding, software center-crop zoom, active-filter frame transformation, and audio/video muxing | Camera session lifecycle or permanent asset commits |
| `RLVCameraOrientationCoordinator` | Preview, capture, Manifest, movie, and control orientation mapping | Media storage |
| `RLVAssetStore` | Camera-side paths, capture and verified-download validation, atomic commit, recovery, committed-asset discovery, and explicit still-time metadata updates | Camera session, HTTP request parsing, or device photo exports |
| `RLVSystemPhotoSource` and `RLVSystemPhotoLibrary` | Experimental read-only listing, lazy JPEG export cache, thumbnails, and synthetic Manifest V1 for photos already in the Camera Roll | Committed asset storage, camera capture, or Importer state |
| `RLVManifest` and parsers | Cross-device metadata contract | Media-byte trust without length/hash verification |
| `RLVFrameSelection` | Still-frame time normalization for motion clips | UI state, AVFoundation decoding, or Manifest writes |
| `RLVFramePickerViewController` | Modal frame selection UI, scrubber state, and background frame extraction | Committed asset writes or Manifest persistence |
| `RLVTransferRouter` | Authorization, pagination, UUID validation, optional resources, byte ranges, and optional device photo source composition | Socket lifecycle or direct unvalidated path construction |
| `RLVTransferService` | Listening socket, Bonjour, request parsing, streaming, and per-session device photo source and cache lifecycle | Asset discovery rules |
| `RLVTransferBrowser` | Bonjour browsing, IPv4 resolution, camera list ordering, and main-thread delegate updates | Pairing, sockets, or asset state |
| `RLVTransferClient` | Protocol V1 client requests, pagination, response validation, thumbnail fetching, resumable verified downloads, and in-memory bearer session | Listening sockets, UI, or local-library commits |
| `RLVTransferViewController`, `RLVReceiveViewController`, `RLVRemoteDeviceViewController`, `RLVRemoteAssetPreviewViewController`, `RLVReceiveStyle` | Send/Receive mode selector, sharing controls, discovered-camera card list, pairing card, thumbnail grid with imported and failure states, asset preview, receive progress, retry, and session-expiry return flow | Socket handling, protocol parsing, or asset-store validation |
| `CameraAPIClient` | API requests, responses, authorization, and pagination | Download-cache commits |
| `DownloadStore` | Resumable staging, length/hash verification, and immutable cache commits | Assembly output or Photos writes |
| `LivePhotoAssembler` | Generated paired resources in a separate assembly workspace | Mutation of verified downloads or PhotoKit submission state |
| `ImportCoordinator` | Import state transitions and duplicate protection | Media transformation details |
| `PhotoLibraryImporter` | PhotoKit authorization and creation requests | Cache or assembly ownership |

## Data boundaries

### Camera asset

A shutter event receives its permanent identifier and capture metadata before
asynchronous media completion. `RLVAssetStore` validates staged resources and
moves a complete directory into committed storage. Motion failure retains the
independently captured still as the supported photo-only representation.

See [Asset Storage](asset-storage.md) for the filesystem contract and
[Capture and Storage](../specifications/capture-and-storage.md) for behavior and
acceptance criteria.

### Network transfer

Committed assets are the primary read-only API content. The router resolves
asset identifiers through `RLVAssetStore`; neither request paths nor socket code
construct arbitrary filesystem locations. When the experimental device photo
transfer is enabled and the user opted in, `RLVTransferService` attaches an
`RLVSystemPhotoLibrary` for the sharing session. For clients declaring original
framing support, the router appends device library summaries after committed
assets and resolves unmatched UUIDs
through that source, which materializes derived JPEGs under
`Temporary/SystemPhotos/{sessionId}`; that cache is never a committed asset directory. With
the switch off the router receives no source and behavior is unchanged.

Legacy and Classic cameras can also consume this API as receivers: they discover
a sharing camera with Bonjour, pair with its six-digit code, download and verify
one asset at a time, and commit the validated directory through `RLVAssetStore`.
The receiver requests committed camera assets only. It omits the device photo
header so Camera Roll photos stay out of the receiving camera’s local library.

See the [LAN Transfer specification](../specifications/lan-transfer.md), the
[Legacy Camera Receive specification](../specifications/legacy-receive.md),
the [Device Photo Library Transfer specification](../specifications/device-photo-transfer.md),
and the normative [`api.openapi.yaml`](../../protocol/api.openapi.yaml).

### Modern import

Downloads are staged and verified before entering the immutable cache. Assembly
uses a separate workspace, and PhotoKit receives only validated generated output.
No download, conversion, retry, or cleanup operation may modify camera-side or
cached source media in place.

See [Live Photo Assembly](live-photo-assembly.md) for the paired-media format
boundary and [Modern Import Workflow](../specifications/modern-import-workflow.md)
for behavior and recovery rules.

## Compatibility boundaries

- Shared camera code must remain compatible with the intended iOS 6-era SDK and
  Objective-C/ARC implementation model.
- Protocol files under `protocol/` are the cross-device boundary; legacy and
  modern implementations evolve independently behind it.
- A current-SDK compile is source-integration evidence, not an archived-toolchain
  build or physical-device acceptance result.
- Historical delivery sequencing belongs in [Phase History](../history/README.md),
  not in this current component map.
