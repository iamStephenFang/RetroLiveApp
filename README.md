# RetroLiveApp

RetroLive brings motion-photo capture to older iPhones and imports the result as a Live Photo on a modern iPhone.

The project has two parts:

- a legacy Objective-C camera app that captures an independent JPEG and a short motion clip; and
- a modern SwiftUI importer that discovers the camera over the local network, verifies the downloaded files, assembles a Live Photo, and saves it to Photos.

RetroLive is under active development. The protocol, storage, transfer, and import paths are implemented and covered by host or simulator tests, but archived iOS toolchain builds and the complete two-device workflow still require physical-device acceptance. See [Project status](#project-status) before relying on it for irreplaceable photos.

## Features

- Legacy-style camera interfaces for iOS 6 and the iOS 7/8 era
- Independent full-resolution JPEG capture with a short, shutter-centered motion clip
- Persistent `4:3`, `1:1`, and `16:9` framing without modifying the camera-side originals
- On-device asset library with still and motion playback
- Explicit, six-digit pairing over the local network
- Bonjour discovery and a versioned, read-only HTTP API
- Legacy and Classic cameras can receive assets from another sharing RetroLive camera over the same paired LAN API
- Resumable downloads with byte-length and SHA-256 verification
- Durable serial batch-import queue with relaunch recovery
- Import storage preflight, usage reporting, and safe local-cache cleanup
- Live Photo metadata assembly and PhotoKit import
- Capture-date and source-metadata preservation when saving to Photos
- Photo-only fallback when motion capture is unavailable
- English, Simplified Chinese, Traditional Chinese (Taiwan and Hong Kong, with a generic fallback for older iOS), Japanese, French, Spanish, and Arabic localization

## Apps and compatibility

| Icon | Target | Purpose | Minimum iOS | Build toolchain |
| ---- | ------ | ------- | ----------- | --------------- |
| <img src="design/app-icons/RetroLiveCamera-Legacy-master.png" alt="RetroLiveCamera app icon" width="96"> | `RetroLiveCamera` | iOS 6-style camera and local asset server | iOS 6.0 | An archived Xcode/iOS 6 SDK is required for an authentic device build |
| <img src="design/app-icons/RetroLiveClassic-master.png" alt="RetroLiveClassic app icon" width="96"> | `RetroLiveClassic` | iOS 7/8-era camera using the same capture and storage core | iOS 7.0 | Use a toolchain that can build and sign for the target device |
| <img src="design/app-icons/RetroLiveImporter-master.png" alt="RetroLiveImporter app icon" width="96"> | `RetroLiveImporter` | Discovers a camera, downloads assets, and imports them into Photos | iOS 17.0 | Current Xcode with Swift 6 support |

Both camera targets use Objective-C and ARC. The importer is a SwiftUI application. A modern Xcode installation can inspect and host-check much of the camera source, but it cannot prove that the iOS 6 binary builds, installs, or behaves correctly on period hardware.

## How it works

1. The camera captures `photo.jpg` and, when available, a short `motion.mov` around the shutter event.
2. It writes the media and `manifest.json` into a temporary asset directory, validates them, and atomically commits the asset.
3. The importer pairs with the camera, downloads immutable resources, and verifies their declared byte lengths and SHA-256 hashes. The same API is also consumed by the Legacy and Classic camera receiver, which verifies and commits each asset into its own local library.
4. For a motion asset, the importer writes a shared content identifier and still-image-time metadata into a separate working copy before submitting the pair to PhotoKit. A photo-only asset is imported as a normal photo.

The original files on the camera and the verified download cache are never edited in place. The cross-device contract is described by [Protocol V1](docs/reference/protocol-v1.md), with [`protocol/manifest.schema.json`](protocol/manifest.schema.json) as the normative Manifest specification.

## Build from source

### Clone the repository

```sh
git clone https://github.com/iamStephenFang/RetroLive.git
cd RetroLive
```

The repository has no external dependency bootstrap step.

### Modern importer

No prebuilt IPA is currently provided for `RetroLiveImporter`. Build and sign the app from source with your own Apple developer account before installing it on an iPhone.

1. Open `modern-importer/RetroLiveImporter.xcodeproj` in a current version of Xcode.
2. Select the `RetroLiveImporter` target.
3. In **Signing & Capabilities**, choose your development team. Change the bundle identifier if your account cannot sign `com.retrolive.importer`.
4. Select an iPhone running iOS 17 or later and run the app.
5. Allow Local Network and Photos access when prompted.

The importer can be built in the simulator, but Bonjour, local-network transfer, PhotoKit persistence, and Live Photo playback should be tested on a physical iPhone.

### Legacy and Classic cameras

The legacy camera targets require a toolchain that can build and sign for the target device. Review the [legacy build-environment notes](docs/guides/ios-6-build-environment.md) first.

1. For a modern editing Mac plus an isolated archived-toolchain Mac, follow the [legacy Mac sync and build guide](docs/guides/legacy-mac-sync-build.md).
2. Open `legacy-camera/RetroLiveCamera.xcodeproj` with the toolchain appropriate for the target device.
3. Choose either the `RetroLiveCamera` or `RetroLiveClassic` scheme.
4. Configure a signing identity and, if necessary, a unique bundle identifier.
5. Build and run on a physical iPhone. Grant camera, microphone, and local-network access when the OS requests them.

For jailbroken devices, the [experimental Apple Silicon build guide](docs/guides/modern-legacy-build.md) describes native builds and Wi-Fi or USB IPA installation.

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
4. Select **Send** at the top, tap **Start Sharing**, and keep this screen open. Note the six-digit pairing code.

Sharing advertises a `_retrolive._tcp.` Bonjour service and exposes only committed assets. The camera shows the paired device after it connects. Stopping sharing or sending the camera app to the background invalidates the temporary session token; when you return, RetroLive explains that sharing stopped and you must start it again.

### Receive on another old iPhone

1. On the sending camera, select **Send** on the Transfer screen, tap **Start Sharing**, and note the six-digit pairing code.
2. On the receiving Legacy or Classic camera, open the local library, tap the transfer button, and select **Receive** in the top segmented control.
3. Select the sending camera, enter the six-digit code, then tap an asset to receive it. Switching to Receive stops any sharing active on that camera, and only one asset downloads at a time; keep both apps in the foreground on the same Wi-Fi network.
4. Received assets appear in the receiving camera's library and are marked **In Library** so they are not added twice. If Wi-Fi drops or the sharing session expires, retry the row or start sharing again on the sender.

> [!IMPORTANT]
> Camera transfer uses authenticated but unencrypted HTTP. Use it only on a trusted local network, stop sharing when finished, and do not expose its port to the internet.

### Import on the modern iPhone

1. Open the Devices tab in the importer.
2. Scan the QR code on the sharing screen and confirm, or select a nearby camera and enter its six-digit code.
3. Enable **Remember This Device** to reconnect after sharing restarts. Older cameras only support a temporary session.
4. Open an asset preview, then choose **Import to Photos**. Keep both apps available until downloading and import complete.
5. Use the **Library** tab to browse assets imported by RetroLive, or open Photos to verify the imported photo or Live Photo.

The importer uses system tabs for Devices, Library, and Settings. On iOS 26 and later, Library and Settings share the main Liquid Glass tab group, with Devices as a separate trailing tab. Tapping Devices switches to the device page. Earlier systems retain the ordinary three-tab layout.

## Troubleshooting

If discovery fails, confirm that both devices are on the same Wi-Fi network, Local Network permission is enabled for both apps, sharing is still running, and the network does not isolate wireless clients.

## Project status

The repository contains the implemented protocol, capture/storage, local transfer, verified download, assembly, and import paths. Current automated coverage includes the shared Manifest fixture catalog, asset transactions, transfer routing, pagination and byte ranges, checksum-verified/resumable downloads, aspect-ratio geometry, generated JPEG/MOV assembly, and import-history recovery.

The following checks remain hardware- or environment-dependent:

- authentic iOS 6 builds with an archived Xcode and SDK;
- real-camera timing, audio, orientation, interruption, low-storage, and sustained-capture behavior;
- UI fidelity on each intended legacy device and OS version;
- Bonjour discovery and transfer between physical devices, including interrupted Wi-Fi and capture/download concurrency; and
- PhotoKit persistence and Live Photo playback on a physical modern iPhone.

Detailed acceptance criteria are owned by the feature specifications linked from the [verification guide](docs/reference/verification-guide.md).

## Contributing and support

Bug reports and focused pull requests are welcome through [GitHub Issues](https://github.com/iamStephenFang/RetroLive/issues). Include the target, Xcode build, iPhone model, iOS version, reproduction steps, and relevant logs. For camera, network, or Live Photo changes, describe which simulator, host, or physical-device checks you actually performed.

Read [CONTRIBUTING.md](CONTRIBUTING.md) before proposing a change. The [documentation guide](docs/README.md) lists current specifications, reference documents, build guides, and history, and the [verification guide](docs/reference/verification-guide.md) indexes the checks. Report security issues through the private process in [SECURITY.md](SECURITY.md), not through a public issue containing exploit details or personal media.

## License

RetroLive's original source code and documentation are available under the [MIT License](LICENSE).

Third-party materials are not automatically covered by the MIT License. In particular, Apple system-provided interface images have separate license terms; see [Third-Party Notices](THIRD_PARTY_NOTICES.md).