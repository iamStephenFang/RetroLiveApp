---
title: Verification Guide
status: current
type: reference
---

# Verification Guide

This document is the central verification index. Feature-specific cases and
completion criteria live in their specifications; this guide defines evidence
levels, common repository gates, and where each verification matrix is owned.

## Evidence levels

| Level | What it establishes | What it does not establish |
| --- | --- | --- |
| Static repository check | File consistency, schema/catalog coverage, plist syntax, and clean diffs | Runtime behavior |
| Host integration runner | Foundation-only parser, storage, or routing behavior on the development Mac | UIKit, AVFoundation hardware, Bonjour, or old iOS behavior |
| Current-SDK build | Source and project integration against the installed SDK | Installability or behavior on iOS 6/iOS 8 hardware |
| Simulator XCTest | Discovered modern test cases and supported simulator runtime behavior | Real Wi-Fi, camera hardware, PhotoKit persistence, or period-device performance |
| Archived-toolchain build | Compilation and signing with the preserved historical environment | Complete physical-device interaction acceptance |
| Physical-device acceptance | Behavior on the recorded device, OS, build, network, and permission state | Other untested device/OS combinations |

Do not promote evidence from one level into a stronger level. In particular, a
successful `xcodebuild` process is not sufficient XCTest evidence unless the
result bundle reports the expected discovered test count.

## Common repository gates

These gates apply to every change in the affected area; feature specifications
link here instead of repeating them.

- `git diff --check`.
- `plutil -lint` for affected `.strings` and `PrivacyInfo.xcprivacy` bundles.
- Current-SDK compilation of affected camera/importer targets without raising
  deployment targets or using APIs above the target compatibility floor.
- `python3 tools/test-localizations/run.py` for affected targets.
- Existing shared Manifest fixtures, transfer-router checks, and asset-store
  regression checks remain green.

## Run the checks

Run the commands for the affected area from the repository root. When both
camera schemes are built in parallel, use separate `-derivedDataPath` values to
avoid build-database locking.

Validate localized string tables, format placeholders, and project resource
registration:

```sh
python3 tools/test-localizations/run.py
```

Run the shared examples and generated boundary cases through the production
Objective-C and Swift Manifest validators:

```sh
python3 tools/test-manifest-fixtures/run.py
```

Run the camera filter matrix/pixel, detail video renderer, zoom, and thumbnail
loader checks:

```sh
tools/test-camera-filters/run.sh
tools/test-video-filter-renderer/run.sh
tools/test-camera-zoom/run.sh
tools/test-thumbnail-loader/run.sh
```

Build and run the transactional asset-store integration check:

```sh
clang -fobjc-arc -framework Foundation -framework AVFoundation \
  -framework ImageIO -framework CoreGraphics \
  -I legacy-camera/RetroLiveCamera/Shared/Asset \
  -I legacy-camera/RetroLiveCamera/Shared/Capture \
  -I legacy-camera/RetroLiveCamera/Shared/Device \
  -I legacy-camera/RetroLiveCamera/Shared/Utilities \
  tools/test-asset-store/main.m \
  legacy-camera/RetroLiveCamera/Shared/Asset/RLVAsset.m \
  legacy-camera/RetroLiveCamera/Shared/Asset/RLVAssetStore.m \
  legacy-camera/RetroLiveCamera/Shared/Asset/RLVManifest.m \
  legacy-camera/RetroLiveCamera/Shared/Capture/RLVCaptureEvent.m \
  legacy-camera/RetroLiveCamera/Shared/Utilities/RLVFrameSelection.m \
  -o /tmp/retrolive-asset-store
/tmp/retrolive-asset-store
```

Build and run the transfer-router integration check:

```sh
clang -fobjc-arc -framework Foundation -framework AVFoundation \
  -framework ImageIO -framework CoreGraphics \
  -I legacy-camera/RetroLiveCamera/Shared/Transfer \
  -I legacy-camera/RetroLiveCamera/Shared/Asset \
  -I legacy-camera/RetroLiveCamera/Shared/Capture \
  -I legacy-camera/RetroLiveCamera/Shared/Device \
  -I legacy-camera/RetroLiveCamera/Shared/Utilities \
  tools/test-transfer-router/main.m \
  legacy-camera/RetroLiveCamera/Shared/Transfer/RLVHTTPResponse.m \
  legacy-camera/RetroLiveCamera/Shared/Transfer/RLVTransferRouter.m \
  legacy-camera/RetroLiveCamera/Shared/Transfer/RLVSystemPhotoSource.m \
  legacy-camera/RetroLiveCamera/Shared/Asset/RLVAsset.m \
  legacy-camera/RetroLiveCamera/Shared/Asset/RLVAssetStore.m \
  legacy-camera/RetroLiveCamera/Shared/Asset/RLVManifest.m \
  legacy-camera/RetroLiveCamera/Shared/Utilities/RLVFrameSelection.m \
  -o /tmp/retrolive-transfer-router
/tmp/retrolive-transfer-router
```

Build and run the legacy receiver integration check:

```sh
clang -fobjc-arc -framework Foundation -framework AVFoundation \
  -framework ImageIO -framework CoreGraphics \
  -I legacy-camera/RetroLiveCamera/Shared/Transfer \
  -I legacy-camera/RetroLiveCamera/Shared/Asset \
  -I legacy-camera/RetroLiveCamera/Shared/Capture \
  -I legacy-camera/RetroLiveCamera/Shared/Device \
  -I legacy-camera/RetroLiveCamera/Shared/Utilities \
  tools/test-legacy-receive/main.m \
  legacy-camera/RetroLiveCamera/Shared/Transfer/RLVTransferClient.m \
  legacy-camera/RetroLiveCamera/Shared/Asset/RLVAsset.m \
  legacy-camera/RetroLiveCamera/Shared/Asset/RLVAssetStore.m \
  legacy-camera/RetroLiveCamera/Shared/Asset/RLVManifest.m \
  legacy-camera/RetroLiveCamera/Shared/Capture/RLVCaptureEvent.m \
  legacy-camera/RetroLiveCamera/Shared/Utilities/RLVFrameSelection.m \
  -o /tmp/retrolive-legacy-receive
/tmp/retrolive-legacy-receive
```

Build and run the QR payload and encoder check:

```sh
clang -fobjc-arc -framework Foundation \
  -I legacy-camera/RetroLiveCamera/Shared/Transfer \
  tools/test-qr-encoder/main.m \
  legacy-camera/RetroLiveCamera/Shared/Transfer/RLVQRCodeEncoder.m \
  legacy-camera/RetroLiveCamera/Shared/Transfer/RLVQRCodePayload.m \
  -o /tmp/retrolive-qr-encoder
/tmp/retrolive-qr-encoder
```

Run the modern test bundle with Xcode's **Product > Test**, or from the command
line with an installed simulator:

```sh
xcodebuild test \
  -project modern-importer/RetroLiveImporter.xcodeproj \
  -scheme RetroLiveImporter \
  -destination 'platform=iOS Simulator,id=<simulator-udid>'
```

Before opening a pull request, also run:

```sh
find legacy-camera/RetroLiveCamera modern-importer/RetroLiveImporter \
  -name '*.strings' -print0 | xargs -0 plutil -lint
find legacy-camera/RetroLiveCamera modern-importer/RetroLiveImporter \
  -name 'PrivacyInfo.xcprivacy' -print0 | xargs -0 plutil -lint
git diff --check
```

## Verification ownership

| Area | Automated or host entry point | Detailed acceptance owner |
| --- | --- | --- |
| Manifest V1 and parser agreement | `python3 tools/test-manifest-fixtures/run.py` | [Protocol V1](protocol-v1.md) and shared examples plus generated boundary cases |
| Camera asset transactions and capture | `tools/test-asset-store/main.m`; both camera source builds | [Capture and Storage](../specifications/capture-and-storage.md) |
| Tap to focus and exposure | Both camera source builds and focused seams | [Tap to Focus](../specifications/tap-to-focus.md) |
| Camera pinch zoom | Both camera source builds and focused seams | [Camera Zoom](../specifications/camera-zoom.md) |
| Camera filters and detail refiltering | `tools/test-camera-filters/run.sh`; `tools/test-video-filter-renderer/run.sh`; both camera source builds | [Camera Filters](../specifications/camera-filters.md) |
| Camera switch flip transition | Both camera source builds; 4S visual check | [Camera Switch Transition](../specifications/camera-switch-transition.md) |
| Camera layout fidelity | Screenshot and overlay record | [Camera UI Measurements](../specifications/camera-ui-measurements.md) |
| Asset detail paging, zoom, and motion preview | Both camera source builds | [Asset Preview Paging](../specifications/asset-preview-paging.md) |
| Read-only LAN service | `tools/test-transfer-router/main.m` | [LAN Transfer](../specifications/lan-transfer.md) |
| Legacy camera receive | `tools/test-legacy-receive/main.m`; both camera source builds | [Legacy Receive](../specifications/legacy-receive.md) |
| QR payload and encoder | `tools/test-qr-encoder/main.m`; importer parsing tests | [QR Code Pairing](../specifications/qr-code-pairing.md) |
| Device photo library transfer (experimental) | `tools/test-transfer-router/main.m`; `tools/test-manifest-fixtures/run.py`; `modern-importer/RetroLiveImporterTests`; both camera source builds | [Device Photo Library Transfer](../specifications/device-photo-transfer.md) |
| Discovery, verified download, assembly, and Photos import | `modern-importer/RetroLiveImporterTests` | [Modern Import Workflow](../specifications/modern-import-workflow.md) |

## Recording results

For every acceptance run, record:

- commit or build identifier;
- command or manual procedure;
- host/device model, OS, Xcode/SDK, and relevant permission state;
- expected and discovered test counts where applicable;
- pass, fail, or not-run status per required case;
- logs, screenshots, result bundles, or checksums needed to reproduce the claim.

An unperformed physical-device case remains an open acceptance item even when
all repository, host, build, and simulator checks pass.
