# RetroLiveApp

RetroLive brings motion-photo capture to older iPhones and imports the result as a Live Photo on a modern iPhone.

The project has two parts:

- a legacy Objective-C camera app that captures an independent JPEG and a short motion clip; and
- a modern SwiftUI importer that discovers the camera over the local network, verifies the downloaded files, assembles a Live Photo, and saves it to Photos.

RetroLive is under active development. The protocol, storage, transfer, and import paths are implemented and covered by host or simulator tests, but archived iOS toolchain builds and the complete [...]

## Features

- Legacy-style camera interfaces for iOS 6 and the iOS 7/8 era
- Independent full-resolution JPEG capture with a short, shutter-centered motion clip
- Persistent `4:3`, `1:1`, and `16:9` framing without modifying the camera-side originals
- On-device asset library with still and motion playback
- Explicit, six-digit pairing over the local network
- Bonjour discovery and a versioned, read-only HTTP API
- Resumable downloads with byte-length and SHA-256 verification
- Durable serial batch-import queue with relaunch recovery
- Import storage preflight, usage reporting, and safe local-cache cleanup
- Live Photo metadata assembly and PhotoKit import
- Capture-date and source-metadata preservation when saving to Photos
- Photo-only fallback when motion capture is unavailable
- English, Simplified Chinese, Traditional Chinese (Taiwan and Hong Kong, with a generic fallback for older iOS), Japanese, French, Spanish, and Arabic localization
- No package-manager or third-party runtime dependencies

## Apps and compatibility

| Icon | Target              | Purpose                                                            | Project setting | Development toolchain                                                 |
| ---- | ------------------- | ------------------------------------------------------------------ | --------------- | --------------------------------------------------------------------- |
| <img src="design/app-icons/RetroLiveCamera-Legacy-master.png" alt="RetroLiveCamera app icon" width="96"> | `RetroLiveCamera`   | iOS 6-style camera and local asset server                          | iOS 6.0         | An archived Xcode/iOS 6 SDK is required for an authentic device build |
| <img src="design/app-icons/RetroLiveClassic-master.png" alt="RetroLiveClassic app icon" width="96"> | `RetroLiveClassic`  | iOS 7/8-era camera using the same capture and storage core         | iOS 7.0         | Use a toolchain that can build and sign for the target device         |
| <img src="design/app-icons/RetroLiveImporter-master.png" alt="RetroLiveImporter app icon" width="96"> | `RetroLiveImporter` | Discovers a camera, downloads assets, and imports them into Photos | iOS 17.0        | Current Xcode with Swift 6 support                                    |

Both camera targets use Objective-C and ARC. The importer is a SwiftUI application. A modern Xcode installation can inspect and host-check much of the camera source, but it cannot prove that the i[...]

## How it works

1. The camera captures `photo.jpg` and, when available, a short `motion.mov` around the shutter event.
2. It writes the media and `manifest.json` into a temporary asset directory, validates them, and atomically commits the asset.
3. The importer pairs with the camera, downloads immutable resources, and verifies their declared byte lengths and SHA-256 hashes.
4. For a motion asset, the importer writes a shared content identifier and still-image-time metadata into a separate working copy before submitting the pair to PhotoKit. A photo-only asset is impo[...]

The original files on the camera and the verified download cache are never edited in place. The cross-device contract is described by [Protocol V1](docs/reference/protocol-v1.md), with [`protocol/[...]

## Build from source

### Clone the repository

```sh
git clone https://github.com/iamStephenFang/RetroLive.git
cd RetroLive
```

The repository has no external dependency bootstrap step.

### Modern importer

No prebuilt IPA is currently provided for `RetroLiveImporter`. Build and sign
the app from source with your own Apple developer account before installing it
on an iPhone.

1. Open `modern-importer/RetroLiveImporter.xcodeproj` in a current version of Xcode.
2. Select the `RetroLiveImporter` target.
3. In **Signing & Capabilities**, choose your development team. Change the bundle identifier if your account cannot sign `com.retrolive.importer`.
4. Select an iPhone running iOS 17 or later and run the app.
5. Allow Local Network and Photos access when prompted.

The importer can be built in the simulator, but Bonjour, local-network transfer, PhotoKit persistence, and Live Photo playback should be tested on a physical iPhone.

### Legacy and Classic cameras

1. Read [the legacy build-environment notes](docs/guides/ios-6-build-environment.md).
2. For a modern editing Mac plus an isolated archived-toolchain Mac, follow the [legacy Mac sync and build guide](docs/guides/legacy-mac-sync-build.md).
3. Open `legacy-camera/RetroLiveCamera.xcodeproj` with the toolchain appropriate for the target device.
4. Choose either the `RetroLiveCamera` or `RetroLiveClassic` scheme.
5. Configure a signing identity and, if necessary, a unique bundle identifier.
6. Build and run on a physical iPhone. Grant camera, microphone, and local-network access when the OS requests them.

For jailbroken devices, the [experimental Apple Silicon build guide](docs/guides/modern-legacy-build.md) describes native builds and Wi-Fi or USB IPA installation.

Do not raise the deployment target or replace legacy APIs merely to make the iOS 6 scheme build in current Xcode. That would stop the build from representing the device it is intended to support.

## Usage

### Capture on the old iPhone

1. Open the camera app and select `4:3`, `1:1`, or `16:9` from the framing control.
2. Use the shutter button to capture an asset. Motion capture starts in the background; if it cannot produce a valid clip, RetroLive keeps the JPEG as a photo-only asset.
3. Tap the thumbnail button to open the local library. Select an item to review its still image and, when present, its motion.

Captured assets stay inside RetroLive. The camera app does not add them directly to the system Camera Roll.

### Share from the old iPhone

1. Connect both iPhones to the same trusted Wi-Fi network.
2. Open the camera's local library.
3. Tap the transfer button in the navigation bar.
4. Tap **Start Sharing** and keep this screen open. Note the six-digit pairing code.

Sharing advertises a `_retrolive._tcp.` Bonjour service and exposes only committed assets. The camera shows the paired device after it connects. Stopping sharing or sending the camera app to the [...]

### Import on the modern iPhone

1. Open the Devices tab in the importer.
2. Scan the QR code on the sharing screen and confirm, or select a nearby camera and enter its six-digit code.
3. Enable **Remember This Device** to reconnect after sharing restarts. Older cameras only support a temporary session.
4. Open an asset preview, then choose **Import to Photos**. Keep both apps available until downloading and import complete.
5. Use the **Library** tab to browse assets imported by RetroLive, or open Photos to verify the imported photo or Live Photo.

The importer uses system tabs for Devices, Library, and Settings. On iOS 26 and
later, Library and Settings share the main Liquid Glass tab group, with Devices
as a separate trailing tab. Tapping Devices switches to the device page.
Earlier systems retain the ordinary three-tab layout.

If discovery fails, confirm that both devices are on the same Wi-Fi network, Local Network permission is enabled for both apps, sharing is still running, and the network does not isolate wireless[...]

> [!IMPORTANT]
> Camera transfer uses authenticated but unencrypted HTTP. Use it only on a trusted local network, stop sharing when finished, and do not expose its port to the internet.

## Repository layout

```text
legacy-camera/       Objective-C camera targets and their shared core
modern-importer/     SwiftUI importer and XCTest target
protocol/            JSON Schema, OpenAPI contract, and shared examples
tools/               Dependency-free host-side validation and test runners
scripts/             Repository workflow and build automation
docs/                Architecture, formats, build notes, delivery notes, and test plans
design/              Source artwork and interface-icon tooling
```

The main runtime flow is:

```text
Legacy / Classic UI
        |
RLVCaptureController
        |
RLVAssetStore -> Assets/{assetId}/{photo.jpg,motion.mov,manifest.json}
        |
RLVTransferService + RLVTransferRouter
        |
Bonjour + paired read-only HTTP
        |
CameraAPIClient -> DownloadStore -> LivePhotoAssembler -> PhotoLibraryImporter
```

For component ownership and data boundaries, read [Architecture](docs/reference/architecture.md). For the on-disk representation, read [Asset storage](docs/reference/asset-storage.md) and the [Li[...]
The [documentation guide](docs/README.md) identifies current specifications,
acceptance criteria, build notes, and historical phase records.

## Development guidelines

Changes should preserve these project boundaries:

- Treat `protocol/manifest.schema.json` as the source of truth. Update the schema, shared examples, production Objective-C and Swift validators, and tests together when the contract changes.
- Keep the `RLV` prefix for shared and legacy Objective-C symbols.
- Keep the iOS 6 target under ARC and use APIs available to its intended SDK.
- Let `RLVCaptureController` own AVFoundation capture, `RLVAssetStore` own asset paths and commits, and the transfer router serve only committed assets.
- Never modify camera or verified download files in place; only `RLVAssetStore`'s staged, recoverable replacement transaction may replace a committed asset's media for library detail filters. Assembly belongs in a separate working directory.
- Add user-visible text to all supported localization resources for every affected target, including the generic Traditional Chinese fallback.
- Do not treat a current-SDK build, simulator test, or host runner as evidence of old-device camera, Wi-Fi, PhotoKit, or Live Photo behavior.

### Run the checks

Validate localized string tables, format placeholders, and project resource registration:

```sh
python3 tools/test-localizations/run.py
```

Run the shared examples and generated boundary cases through the production Objective-C and Swift Manifest validators:

```sh
python3 tools/test-manifest-fixtures/run.py
```

Run the camera filter matrix/pixel and detail video renderer checks:

```sh
tools/test-camera-filters/run.sh
tools/test-video-filter-renderer/run.sh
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
  legacy-camera/RetroLiveCamera/Shared/Asset/RLVAsset.m \
  legacy-camera/RetroLiveCamera/Shared/Asset/RLVAssetStore.m \
  legacy-camera/RetroLiveCamera/Shared/Asset/RLVManifest.m \
  legacy-camera/RetroLiveCamera/Shared/Utilities/RLVFrameSelection.m \
  -o /tmp/retrolive-transfer-router
/tmp/retrolive-transfer-router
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

Run the modern test bundle with Xcode's **Product > Test**, or from the command line with an installed simulator:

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
git diff --check
```

The verification levels and feature-specific acceptance indexes are in the [verification guide](docs/reference/verification-guide.md). When building both camera schemes in parallel, give them dif[...]

## Project status

The repository contains the implemented protocol, capture/storage, local transfer, verified download, assembly, and import paths. Current automated coverage includes the shared Manifest fixture c[...]

The following checks remain hardware- or environment-dependent:

- authentic iOS 6 builds with an archived Xcode and SDK;
- real-camera timing, audio, orientation, interruption, low-storage, and sustained-capture behavior;
- UI fidelity on each intended legacy device and OS version;
- Bonjour discovery and transfer between physical devices, including interrupted Wi-Fi and capture/download concurrency; and
- PhotoKit persistence and Live Photo playback on a physical modern iPhone.

Detailed acceptance criteria are owned by the feature specifications linked from the [verification guide](docs/reference/verification-guide.md).

## Contributing and support

Bug reports and focused pull requests are welcome through [GitHub Issues](https://github.com/iamStephenFang/RetroLive/issues). Include the target, Xcode build, iPhone model, iOS version, reproduc[...]

Protocol changes should start with an issue so compatibility and fixture changes can be agreed before implementation. Keep pull requests scoped, preserve legacy-device compatibility, and update t[...]

Read [CONTRIBUTING.md](CONTRIBUTING.md) before proposing a change. Report
security issues through the private process in [SECURITY.md](SECURITY.md), not
through a public issue containing exploit details or personal media.

## License

RetroLive's original source code and documentation are available under the [MIT License](LICENSE).

Third-party materials are not automatically covered by the MIT License. In particular, Apple system-provided interface images have separate license terms; see [Third-Party Notices](THIRD_PARTY_NO[...]
