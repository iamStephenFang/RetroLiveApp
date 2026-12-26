---
title: Asset Storage
status: current
type: reference
---

# Asset Storage

Each committed asset has immutable media and a Manifest in its own directory:

```text
Assets/{assetId}/
  photo.jpg
  motion.mov       # optional
  thumbnail.jpg    # optional
  manifest.json
  caption.txt      # optional, local caption
```

Photo, motion, and thumbnail bytes are immutable once committed. The Manifest
is immutable except for the explicit Live Photo frame-selection action, which
atomically updates only `motion.stillImageTimeSeconds` after validating the
asset and the updated Manifest; see
[Live Photo Frame Selection](../specifications/live-photo-frame-selection.md).
Captions remain an independent sidecar.

The camera writes into `Temporary/{assetId}` first, validates the JPEG, dimensions, byte length, SHA-256, identifier, and Manifest, then atomically moves the directory into `Assets`. Startup removes leftover temporary directories. Catalog loading validates the Manifest and file lengths without rehashing every file. Full byte verification uses the same loader and includes SHA-256.

`photo.jpg` is always the independently captured high-quality still. A
successful motion capture adds the trimmed QuickTime movie and a motion object
without changing `assetId`. If motion capture fails, the valid photo-only
representation omits `motion` and the MOV.

Every capture includes `aspectRatio` (`4:3`, `1:1`, or `16:9`). The field records presentation intent rather than claiming that the encoded JPEG and MOV already have matching dimensions. Original media stays immutable and preserves the maximum recoverable source area.

The optional UTF-8 caption sidecar is written atomically after capture and is
deleted with the asset. The authenticated caption endpoint serves the current
text independently of the immutable Manifest and media resources.
