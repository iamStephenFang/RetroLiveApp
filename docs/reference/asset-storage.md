---
title: Asset Storage
status: current
type: reference
---

# Asset Storage

Each committed photo-plus-motion asset is an immutable directory:

```text
Assets/{assetId}/
  photo.jpg
  motion.mov       # optional
  thumbnail.jpg    # optional
  manifest.json
```

The camera writes into `Temporary/{assetId}` first, validates the JPEG, dimensions, byte length, SHA-256, identifier, and Manifest, then atomically moves the directory into `Assets`. Startup removes leftover temporary directories. Catalog loading validates the Manifest and file lengths without rehashing every file. Full byte verification uses the same loader and includes SHA-256.

`photo.jpg` is always the independently captured high-quality still. A
successful motion capture adds the trimmed QuickTime movie and a motion object
without changing `assetId`. If motion capture fails, the valid photo-only
representation omits `motion` and the MOV.

Every capture includes `aspectRatio` (`4:3`, `1:1`, or `16:9`). The field records presentation intent rather than claiming that the encoded JPEG and MOV already have matching dimensions. Original media stays immutable and preserves the maximum recoverable source area.
