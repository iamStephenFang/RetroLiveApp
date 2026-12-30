---
title: RetroLive Documentation
status: current
type: index
---

# RetroLive Documentation

This directory separates current references and feature specifications from
historical delivery records. Start with the current documents below; use
historical records only when earlier decisions or audit context are relevant.

## Sources of truth

Machine-readable contracts take precedence over explanatory prose.

| Area | Source of truth | Supporting document |
| --- | --- | --- |
| Manifest V1 | [`../protocol/manifest.schema.json`](../protocol/manifest.schema.json) | [`reference/protocol-v1.md`](reference/protocol-v1.md) |
| HTTP API | [`../protocol/api.openapi.yaml`](../protocol/api.openapi.yaml) | [`specifications/lan-transfer.md`](specifications/lan-transfer.md) |
| Component ownership | Current implementation | [`reference/architecture.md`](reference/architecture.md) |
| Asset storage | Current implementation and Manifest V1 | [`reference/asset-storage.md`](reference/asset-storage.md) |
| Live Photo paired-media output | Current implementation and tests | [`reference/live-photo-assembly.md`](reference/live-photo-assembly.md) |
| Verification routing | Test evidence | [`reference/verification-guide.md`](reference/verification-guide.md) |

If a historical record conflicts with a current contract, implementation,
feature specification, or verification evidence, follow the current source and
update its supporting document.

## Directory map

### `reference/`

Current system facts and verification boundaries:

- [`architecture.md`](reference/architecture.md) — components, ownership, and data flow.
- [`protocol-v1.md`](reference/protocol-v1.md) — human-readable Manifest V1 rules.
- [`asset-storage.md`](reference/asset-storage.md) — immutable camera-side asset layout.
- [`live-photo-assembly.md`](reference/live-photo-assembly.md) — paired-media output contract.
- [`verification-guide.md`](reference/verification-guide.md) — evidence levels and verification index.

### `guides/`

Task-oriented operational guidance:

- [`ios-6-build-environment.md`](guides/ios-6-build-environment.md) — archived toolchain and device-build requirements.
- [`legacy-mac-sync-build.md`](guides/legacy-mac-sync-build.md) — one-way source synchronization and local archived-Xcode builds.
- [`modern-legacy-build.md`](guides/modern-legacy-build.md) — experimental Apple Silicon builds and Wi-Fi/USB deployment to jailbroken legacy devices.
- [`camera-performance-diagnostics.md`](guides/camera-performance-diagnostics.md) — device timing, log retrieval, and A/B comparison.

### `specifications/`

Feature behavior, implementation boundaries, and acceptance criteria:

- [`camera-ui-measurements.md`](specifications/camera-ui-measurements.md)
- [`camera-switch-transition.md`](specifications/camera-switch-transition.md)
- [`capture-and-storage.md`](specifications/capture-and-storage.md)
- [`tap-to-focus.md`](specifications/tap-to-focus.md)
- [`camera-filters.md`](specifications/camera-filters.md)
- [`asset-preview-paging.md`](specifications/asset-preview-paging.md)
- [`live-photo-frame-selection.md`](specifications/live-photo-frame-selection.md)
- [`storage-overview-bar.md`](specifications/storage-overview-bar.md)
- [`lan-transfer.md`](specifications/lan-transfer.md)
- [`legacy-receive.md`](specifications/legacy-receive.md)
- [`qr-code-pairing.md`](specifications/qr-code-pairing.md) — QR beside the
  six-digit code and an importer scanner (`provisional`).
- [`modern-import-workflow.md`](specifications/modern-import-workflow.md)
- [`device-photo-transfer.md`](specifications/device-photo-transfer.md) — opt-in
  experimental transfer of photos already in the old device's Camera Roll.

### `history/`

Historical scope, decisions, validation, and remaining acceptance by phase:

- [`history/README.md`](history/README.md) provides the Phase 0–6 history.
- `history/phase-00-*.md` through `history/phase-05-*.md` provide one consistent
  historical scope summary per delivered phase.
- [`history/phase-06-batch-import-and-storage.md`](history/phase-06-batch-import-and-storage.md)
  records the implemented batch queue, storage management, and metadata-fidelity
  boundary and its remaining physical-device acceptance.
- Earlier plan, audit, and review findings are consolidated into their owning
  phase; exact previous wording remains available through Git history.

## Document metadata

Every Markdown document begins with YAML front matter using these fields:

| Field | Meaning |
| --- | --- |
| `title` | Human-readable document name |
| `status` | `current`, `provisional`, `implemented-pending-device-validation`, or `historical` |
| `type` | `index`, `reference`, `guide`, `specification`, or `history` |
| `reviewed` | Review date for a dated snapshot; omit when no reliable date is recorded |

## Maintenance rules

1. Use lowercase kebab-case filenames and descriptive names rather than only a phase number.
2. Update an existing current reference or specification before creating a new document.
3. Keep one source for each acceptance criterion and link to it elsewhere.
4. Consolidate superseded plans and dated reviews into the owning Phase history;
   preserve their conclusions and rely on Git for exact earlier wording.
5. Distinguish repository checks, current-SDK builds, simulator tests, archived-toolchain builds, and physical-device acceptance.
