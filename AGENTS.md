# AGENTS.md

Guidance for coding agents working in RetroLive. Human-facing overview lives in
[`README.md`](README.md); project boundaries and contribution requirements are
defined in [`CONTRIBUTING.md`](CONTRIBUTING.md).

## Read first

- [`CONTRIBUTING.md`](CONTRIBUTING.md): project boundaries, PR requirements, and mandatory gates.
- [`docs/README.md`](docs/README.md): documentation map and sources of truth.
- [`docs/reference/architecture.md`](docs/reference/architecture.md): component ownership and data boundaries.
- [`docs/reference/verification-guide.md`](docs/reference/verification-guide.md): evidence levels, common gates, and verification ownership.
- The feature specification in [`docs/specifications/`](docs/specifications/) before changing any user-visible behavior.
- The relevant build guide in [`docs/guides/`](docs/guides/) before building for a legacy device.

## Repository map

| Path | Contents |
| --- | --- |
| `legacy-camera/` | Objective-C camera targets and shared core (`Shared/`), Legacy UI, Classic UI, localized resources |
| `modern-importer/` | SwiftUI importer, XCTest target, design assets |
| `protocol/` | Normative `manifest.schema.json`, `api.openapi.yaml`, and shared examples |
| `tools/` | Dependency-free host-side validation and test runners |
| `scripts/` | Repository workflow, legacy sync, and modern legacy build automation |
| `docs/` | Architecture, references, specifications, guides, and phase history |
| `design/` | Interface icon generator and source artwork metadata |

`build/`, `artifacts/`, and `DerivedData/` are ignored output. Do not edit or
commit generated build output or Xcode user data.

## Targets and compatibility

| Target | Minimum OS | Language | Build route |
| --- | --- | --- | --- |
| `RetroLiveCamera` (Legacy) | iOS 6.0, armv7 | Objective-C, ARC | Archived toolchain, or experimental `make build TARGET=legacy` |
| `RetroLiveClassic` (Classic) | iOS 7.0, armv7 and arm64 | Objective-C, ARC | Archived toolchain, or experimental `make build TARGET=classic` |
| `RetroLiveImporter` | iOS 17.0 | SwiftUI, Swift 6 | Current Xcode |

- Never raise a deployment target, adopt APIs unavailable at the target floor, or
  replace legacy APIs just to make the iOS 6 scheme build in current Xcode.
- Shared camera code in `legacy-camera/RetroLiveCamera/Shared/` must compile for
  both Legacy and Classic. Legacy source uses ARC, Foundation collection
  accessors rather than modern subscripting, no Swift, and `NSJSONSerialization`.
- Keep the `RLV` prefix for shared and legacy Objective-C symbols.
- The importer shares no legacy implementation code and communicates only through
  `protocol/`.
- Keep the repository free of third-party runtime dependencies and package-manager
  bootstrap steps.

## Build, test, and verify

The canonical command list is
[`docs/reference/verification-guide.md#run-the-checks`](docs/reference/verification-guide.md#run-the-checks);
the per-area test index is the rest of
[`docs/reference/verification-guide.md`](docs/reference/verification-guide.md).
Do not invent alternate runners or weaken checks.

Common repository gates:

```sh
python3 tools/test-localizations/run.py
python3 tools/test-manifest-fixtures/run.py
tools/test-camera-filters/run.sh
tools/test-video-filter-renderer/run.sh
find legacy-camera/RetroLiveCamera modern-importer/RetroLiveImporter \
  -name '*.strings' -print0 | xargs -0 plutil -lint
find legacy-camera/RetroLiveCamera modern-importer/RetroLiveImporter \
  -name 'PrivacyInfo.xcprivacy' -print0 | xargs -0 plutil -lint
git diff --check
```

Other host runners (`tools/test-asset-store`, `tools/test-transfer-router`,
`tools/test-qr-encoder`, `tools/test-camera-zoom`, `tools/test-thumbnail-loader`)
use the invocations in the verification guide or `tools/test-*/run.sh`.

- Modern importer tests: run `xcodebuild test` for the `RetroLiveImporter` scheme
  on an installed simulator as shown in the verification guide. A successful
  build is not XCTest evidence unless the result bundle reports the expected
  discovered test count. If the test runner hangs before connecting, do not kill
  CoreSimulator system services; record the run as not completed and retry
  manually.
- Legacy camera builds: `make bootstrap`, `make doctor`, then
  `make build TARGET=legacy` or `TARGET=classic`. Installation is documented in
  [`docs/guides/modern-legacy-build.md`](docs/guides/modern-legacy-build.md).
  For an authentic archived-toolchain build, follow
  [`ios-6-build-environment.md`](docs/guides/ios-6-build-environment.md) or
  [`legacy-mac-sync-build.md`](docs/guides/legacy-mac-sync-build.md).
- When building both camera schemes in parallel, use separate `-derivedDataPath`
  values.
- Performance diagnostics builds are documented in
  [`docs/guides/camera-performance-diagnostics.md`](docs/guides/camera-performance-diagnostics.md).

Evidence rules:

- Do not promote evidence between levels: static check, host runner, current-SDK
  build, simulator XCTest, archived-toolchain build, and physical-device
  acceptance are distinct.
- Report exactly what ran and what did not. Unrun hardware cases (camera, Wi-Fi,
  Bonjour, PhotoKit, Live Photo, or old-device performance) remain open items.

## Invariants

- `protocol/manifest.schema.json` is the normative Manifest contract and
  `protocol/api.openapi.yaml` is the normative HTTP API contract. Protocol
  changes update the schema, OpenAPI description, shared examples, Objective-C
  and Swift validators, and tests together.
- `RLVCaptureController` owns AVFoundation capture and session state.
  `RLVAssetStore` owns camera asset paths, validation, and atomic commits.
  `RLVTransferRouter` serves only committed assets and resolves identifiers
  through the asset store; LAN routes stay read-only.
- Never modify camera originals or verified downloads in place. Only
  `RLVAssetStore`'s staged, recoverable replacement transaction may replace a
  committed asset's media for library detail filter adjustment. The Manifest
  changes only for explicit actions: frame selection updates
  `motion.stillImageTimeSeconds`, filter adjustment updates media lengths and
  SHA-256 values. Captions remain an independent sidecar.
- Live Photo assembly writes to a separate working directory and must not
  mutate verified downloads or PhotoKit submission state.
- See [`docs/reference/asset-storage.md`](docs/reference/asset-storage.md) and
  [`docs/reference/live-photo-assembly.md`](docs/reference/live-photo-assembly.md)
  for the on-disk contracts.

## Localization and assets

- Every user-visible string must be added to all supported localization
  resources for every affected target: English, Simplified Chinese, Traditional
  Chinese (Taiwan, Hong Kong, and the generic fallback), Japanese, French,
  Spanish, and Arabic.
- Keep localized format placeholders intact and run the localization gate and
  `plutil -lint` after resource changes.
- Interface icons are generated with `swift design/generate-interface-icons.swift`
  from the repository root; see [`design/interface-icons.md`](design/interface-icons.md).
  Do not redistribute SF Symbols as standalone artwork, use them outside
  Apple-platform apps in this repository, or submit Apple system images as
  project-owned artwork.

## Documentation

- Add or update a specification in `docs/specifications/` before implementing a
  user-visible feature or protocol behavior change.
- Every Markdown document under `docs/` starts with YAML front matter:
  `title`, `status` (`current`, `provisional`,
  `implemented-pending-device-validation`, or `historical`), and `type`
  (`index`, `reference`, `guide`, `specification`, or `history`); add `reviewed`
  only for a dated snapshot.
- Use lowercase kebab-case filenames. Update an existing current reference or
  specification before creating a new document.
- Keep one source for each acceptance criterion and link to it elsewhere. Common
  repository gates are owned by `docs/reference/verification-guide.md`; feature
  specifications link to it instead of repeating gates.
- Write observable behavior and measurable acceptance. Do not freeze internal
  method names, temporary filenames, or incidental constants unless they are
  external contracts.
- Historical records live in `docs/history/`; when they conflict with a current
  contract, implementation, specification, or verification evidence, follow the
  current source and update the supporting document.

## Security and privacy

- Never log or commit pairing codes, bearer tokens, personal media, device
  identifiers, signing identities, provisioning profiles, private filesystem
  paths, or local `.env` and xcconfig files.
- Transfer is authenticated but unencrypted HTTP for trusted local networks
  only. Preserve the read-only boundary and do not expose transfer outside the
  intended LAN scope.
- See [`SECURITY.md`](SECURITY.md) for reporting and boundary details.

## Change hygiene

- Check `git status` before editing. Preserve unrelated working-tree changes,
  staged content, and user files.
- Keep each change scoped to one concern. Do not include unrelated formatting or
  generated Xcode user data. Remove dead or redundant code introduced by your
  change.
- Update the owning specification and reference docs when behavior or contracts
  change, and report the evidence actually collected.