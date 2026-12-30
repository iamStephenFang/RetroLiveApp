---
title: Asset Storage
status: current
type: reference
---

# Asset Storage

Each committed asset has media and a Manifest in its own directory:

```text
Assets/{assetId}/
  photo.jpg
  motion.mov       # optional
  thumbnail.jpg    # optional
  manifest.json
  caption.txt      # optional, local caption
```

Photo, motion, and thumbnail bytes are immutable after commit except for the
single controlled filter-adjustment replacement below. The Manifest changes
only for explicit actions: Live Photo frame selection atomically updates only
`motion.stillImageTimeSeconds` after validating the asset and the updated
Manifest (see
[Live Photo Frame Selection](../specifications/live-photo-frame-selection.md)),
and a filter adjustment updates lengths and SHA-256 values with the replaced
media. Captions remain an independent sidecar.

The camera writes into `Temporary/{assetId}` first, validates the JPEG, dimensions, byte length, SHA-256, identifier, and Manifest, then atomically moves the directory into `Assets`. Startup removes leftover temporary directories. Catalog loading validates the Manifest and file lengths without rehashing every file. Full byte verification uses the same loader and includes SHA-256.

Committed media is immutable during capture, import, captions, and transfer.
The one controlled exception is applying a color filter from the library
detail screen: `RLVAssetStore` stages replacement `photo.jpg`,
`thumbnail.jpg`, optional `motion.mov`, and an updated `manifest.json` under
`Temporary/{assetId}`, moves the previous directory to
`Temporary/backup.{assetId}`, swaps the staged directory into `Assets`, and
removes the backup only after the swap succeeds. The swap is crash-recoverable
through startup recovery rather than a single atomic filesystem exchange.
Lengths and SHA-256 values change with the media; `assetId`, `createdAt`,
dimensions, motion timing, and captions are preserved. Startup restores
`Temporary/backup.{assetId}` when the final directory is missing and discards it
only after validating the replacement. An inaccessible destination or a failed
restore leaves the backup in place for the next startup.

`photo.jpg` is always the independently captured high-quality still. A
successful motion capture adds the trimmed QuickTime movie and a motion object
without changing `assetId`. If motion capture fails, the valid photo-only
representation omits `motion` and the MOV.

Every capture includes `aspectRatio` (`4:3`, `1:1`, or `16:9`). Framing and
source-area semantics are owned by [Protocol V1](protocol-v1.md); captured media
preserves the maximum recoverable source area unless it is explicitly refiltered
from the library detail screen.

The optional UTF-8 caption sidecar is written atomically after capture and is
deleted with the asset. The authenticated caption endpoint serves the current
text independently of the immutable Manifest and media resources.
