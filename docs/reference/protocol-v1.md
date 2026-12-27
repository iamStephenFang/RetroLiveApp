---
title: RetroLive Protocol V1
status: current
type: reference
---

# RetroLive Protocol V1

Protocol V1 consists of JSON metadata and immutable media files transferred over HTTP. `protocol/manifest.schema.json` defines the Manifest structure. The [Live Photo example](../../protocol/examples/manifest-v1.json) and [photo-only example](../../protocol/examples/photo-only-v1.json) also serve as shared test inputs. The host test runner generates invalid and boundary cases from these examples and runs both production validators.

## Manifest rules

- `schemaVersion` is the integer `1`. The Importer reports unsupported versions explicitly.
- `assetId` is a UUID. `createdAt` is the shutter timestamp in UTC ISO-8601 with exactly three fractional digits, for example `2026-08-05T17:20:14.125Z`.
- `orientation` records EXIF orientation (1–8), `aspectRatio` records the selected `4:3`, `1:1`, or `16:9` framing, and `deviceModelIdentifier` identifies the capturing device for library display and EXIF metadata.
- `photo` declares the still dimensions, byte length, and SHA-256. Its filename and media type are always `photo.jpg` and `image/jpeg`.
- `motion`, when present, declares the movie dimensions, byte length, SHA-256, duration, and `stillImageTimeSeconds`. Its filename and media type are always `motion.mov` and `video/quicktime`. The still time is non-negative and strictly less than the positive duration, both in seconds.
- Photo-only manifests omit `motion`. The optional `thumbnail` describes the byte length and SHA-256 of `thumbnail.jpg`; it is a JPEG used for library display. Readers also treat explicit `null` for either optional resource as absence.
- Unknown properties are ignored. Required fields, resource lengths, dimensions, hashes, dates, and timing ranges must be valid before an asset is used. Resource paths are determined by the protocol.
- Declared lengths and hashes are verified against media bytes at the commit and download boundaries.

## Framing

The selected aspect ratio is non-destructive on the legacy device. The camera outputs in `photo.jpg` and `motion.mov` retain the full aspect-ratio field of view, while the camera preview and local detail playback display the selected centered frame. The one controlled exception is an explicit library detail filter adjustment, which replaces media and updates hashes as owned by [Asset Storage](asset-storage.md); framing itself still records presentation intent. During Live Photo assembly, the modern importer treats the motion aperture as the composition reference, center-crops the still into that aperture, and then applies the selected ratio to both resources. This prevents a visible still-to-motion jump when the old camera produces a 4:3 JPEG and a 16:9 movie.

## Asset identity

`assetId` is a UUID identifying the immutable RetroLive asset. It may later be reused as the Live Photo pairing identifier, but it is not a Photos local identifier.

## Hashing

SHA-256 strings are 64 lowercase hexadecimal characters. A syntactically valid Manifest does not prove that its hashes match media; the importer performs that comparison after download.

## Evolution

V1 is the initial release contract. After its release, incompatible changes require a new protocol version. Optional fields may be added to V1.
