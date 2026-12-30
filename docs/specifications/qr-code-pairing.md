---
title: QR Code Pairing
status: provisional
type: specification
---

# QR Code Pairing

| Scope | Value |
| --- | --- |
| Targets | `RetroLiveCamera` (iOS 6), `RetroLiveClassic` (iOS 7/8), `RetroLiveImporter` (iOS 17) |
| Owner boundary | `RLVTransferService` (payload source), `RLVTransferViewController` (card, raster, lifecycle), new `RLVQRCodeEncoder` in shared camera sources, new scanner sheet and payload parser in the importer |
| Protocol impact | Adds the optional device credential, `/health` challenge, and remembered-session exchange to `POST /api/v1/session`; paths, Manifest, and bearer authorization are unchanged (see [LAN transfer](lan-transfer.md)) |
| User input | Type the six digits as today, or scan one QR. Nothing else |

## Outcome

While sharing is active, the transfer screen keeps everything it shows today —
status, device, six-digit code, note, start/stop — and adds one QR code beneath
the code. The QR carries the current listening address, port, pairing code, and
camera name. The importer gains a "Scan pairing code" action that reads that QR
and feeds the existing pairing exchange.

Typing the six-digit code after Bonjour discovery works exactly as today.
Scanning is available before discovery from the empty Devices screen and
as an alternative to typing on the code-entry screen. The payload
carries its own address and port, so the scan step does not depend on
discovering the scanned endpoint over Bonjour.

## Compatibility decisions

- The six-digit code stays primary and stays on screen. The QR is additive; a
  user who cannot scan, or whose scan fails in a dim room, has the code.
- The iOS 6 target cannot use `CIQRCodeGenerator` (iOS 7) and the project adds
  no third-party dependency. `RLVQRCodeEncoder` is original code in the shared
  camera sources, Objective-C with ARC, byte mode, error correction level M,
  producing an ISO/IEC 18004-compliant QR for the payload sizes this feature
  uses (through version 10). Any standard penalty-mask selection is acceptable.
  It outputs a module matrix only — no UIKit, no CoreGraphics — so the same
  source compiles into both camera targets and into a host runner under
  `tools/`.
- The importer floor is iOS 17, so the scanner uses
  `DataScannerViewController` (VisionKit, iOS 16+) with `.qr` symbology rather
  than a custom `AVCaptureMetadataOutput` session. VisionKit must be linked into
  the importer target.
- No new locale families. Nine locale families exist for both apps and
  `tools/test-localizations/run.py` enforces identical key sets, format
  placeholders, and newline counts across all of them; every new key follows
  that gate.
- No address or port as human-readable text anywhere. They exist only in the
  payload and in the importer's `DiscoveredCamera`-equivalent model.

## Payload contract

One URL, versioned:

```text
retrolive://connect/<ipv4>/<port>/<code>?v=1&n=<device-name>
```

- `ipv4`: dotted quad, each octet `0...255`, no leading zeros.
- `port`: `1...65535`, decimal, no sign or padding. It is whatever
  `RLVTransferService.port` bound — 8080 or the ephemeral fallback; the camera
  keeps its current bind policy.
- `code`: exactly six ASCII digits, same value as `service.pairingCode`.
- `v`: payload version; only `1` is accepted; unknown query keys are ignored.
- `n`: optional, percent-encoded camera display name, used to prefill the
  importer's confirmation only. Never authenticated, never used as identity.

Parser rejects anything else. A rejected payload never starts a request with
partially recovered fields.

## Camera-side design

### Layout

`RLVTransferViewController` uses a vertical layout for each screen state inside
the 16 pt horizontal inset, with `contentView` width tied to the view minus
32 pt:

- Sharing while waiting to pair with QR: `status(28)` −16− `code(58)` −12−
  `qrCard` −12− `note(>=44)` −18− `action(48)`. The device row is hidden and
  contributes no height.
- Sharing while paired with QR: `status(28)` −14− `device(24)` −20− `code(58)`
  −12− `qrCard` −12− `note(>=44)` −18− `action(48)`.
- Waiting or paired with no usable Wi-Fi address: the same stack, with
  `transfer.qr.no_wifi` shown in place of the QR image inside `qrCard`.
- Sharing with no QR slot (QR encoding fallback): waiting uses
  `status(28)` −16− `code(58)` −20− `note(>=82)` −18− `action(48)`; paired
  uses `status(28)` −14− `device(24)` −20− `code(58)` −20− `note(>=82)` −18−
  `action(48)`.
- Sharing off: `status(28)` −12− `note(>=44)` −18− `action(48)`; the device
  row, pairing code, and QR card are hidden and contribute no height.

The layouts switch by replacing the active vertical constraint array; the QR
width, height, and centering constraints are only installed in the QR layouts.
The device row is visible only when a device is paired; the waiting state shows
only the status row, pairing code, QR slot, and note.

- `qrCard`: a centered white square card with 3 pt corner radius, black
  modules, and a quiet zone of at least 4 modules inside the card. The current
  sizing target is 112 pt on 320 pt-wide screens and 128 pt on 375 pt and wider
  so the code and QR stay above the fold on 3.5" screens; exact size may be
  tuned as long as acceptance holds.
- Modules are drawn at a whole-pixel size of at least 3 device pixels where the
  card allows, using `CGContextFillRects` on a `CGBitmapContext` at screen
  scale; exact module-count math is an implementation detail. Avoid image
  scaling or interpolation so modules stay crisp. No tinting or inversion in
  any appearance.
- On a 3.5" screen the viewport under the navigation bar is about 436 pt (and
  about 387 pt with a tab bar visible). The stack through `qrCard` ends near
  290 pt, so the code and the QR stay above the fold; the note and action remain
  reachable through the existing `UIScrollView` (its `contentInset` centering
  already handles the shorter-than-viewport case). No existing constraint for
  status, device, code, note, or action changes its constant.
- RTL languages: the card is centered; no leading/trailing swap involved.
- Accessibility: the card is one element with a localized label and the
  six-digit code as its value. Address and port are not exposed.

### Visibility and lifecycle

- Shown only when `service.running` is YES and `service.localAddress` is a
  usable non-loopback IPv4 address (not `0.0.0.0`, not `127.x`). When sharing
  is on but no usable address exists, the QR slot shows `transfer.qr.no_wifi`
  in place of the code image. When sharing is off, the device row, pairing
  code, and QR card are hidden entirely; no placeholder code is drawn.
- Generated once per `start:` on the main thread and cached on the view
  controller; `updateContent` runs again on every
  `RLVTransferServiceDidChangeNotification` (including the pair notification and
  the foreground-return notice) and reuses the image for the same session.
- Stays visible after the first device pairs, because a second importer can
  pair with the same session.
- Cleared when sharing stops or when the service stops sharing on background
  (existing behaviour), which also rotates the code; the next start produces a
  different code and therefore a different QR.
- No other screen gains a QR. Onboarding, library, detail, and settings are
  untouched.

### Strings

Three new keys in the camera `Localizable.strings` set, in all nine locales:
`transfer.qr.label` (accessibility name), `transfer.qr.no_wifi` (shown in place
of the card when sharing is on but no usable Wi-Fi address exists), and
`transfer.qr.hint` (one line under the code, replacing nothing: optional if the
note already suffices). The transfer screen's existing copy was simplified in
all nine locales: `transfer.status.on` is shorter, `transfer.note.on` and
`transfer.note.off` are each one sentence, `transfer.no_device` is removed
because the off state no longer shows a device row, and
`transfer.waiting_for_device` is removed because the waiting state also omits
the device row.

## Importer-side design

### Entry point

When the devices list is empty, show "Scan pairing code" alongside the
connection guide and installation link. Cancelling or failing a scan here
returns to discovery without selecting a device. A populated list shows
nearby cameras and saved addresses. Tapping a device
opens the code-entry screen, which shows a secondary "Scan pairing code" action
beside the six-digit field, so the user can scan instead of typing after
selecting a discovered camera or reopening pairing for a remembered device. The
scanner sheet is presented from the devices navigation stack so it can cover
the pushed code-entry screen, and contains only a scanner:
`DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
qualityLevel: .balanced, isHighFrameRateTrackingEnabled: false,
isHighlightingEnabled: true)` wrapped in a `UIViewControllerRepresentable` in the
style of the existing `AssetActivityViewController` wrapper. Check
`isSupported` and `isAvailable` before presenting; unavailable or denied states
show one localized explanation and close.

New importer plist/string keys: `NSCameraUsageDescription` in `Info.plist` plus
the nine `InfoPlist.strings`, and the visible strings below in the nine
`Localizable.strings`.

### Flow after recognition

1. Decode and validate the payload with a small Foundation-only parser type.
2. Present one confirmation card inside the sheet: the camera name from `n`
   (or localized "RetroLive camera" when absent) and the six digits. Address and
   port are not shown. The card uses a regular-material surface in the scanner's
   dark appearance over the dimmed preview, enters with a spring scale-and-fade
   transition, and recognition triggers success haptic feedback. Confirm = call the same code path the
   typed flow uses, with a `DiscoveredCamera`-equivalent endpoint
   (`host` = ipv4, `port` = port) and code; the scanner sheet dismisses.
3. Confirm performs the unauthenticated `GET /api/v1/health` first, then
   `POST /api/v1/session` via the existing `CameraAPIClient`. Pairing uses
   the same Keychain `RememberedDeviceStore` as the typed flow; when the
   camera issues a device credential, a later visit reconnects through the
   remembered-session exchange in the LAN transfer specification, otherwise
   the saved temporary session is reused. Asset listing, download,
   verification, assembly, and import are unchanged. `NSAllowsLocalNetworking`
   is already set in the importer's ATS dictionary, so no plist transport
   exception is added.
4. A scanned endpoint is shown in the nearby list with the same row type as a
   discovered one and remembered like any paired device. A later visit
   reconnects from the remembered host/port without discovery. Confirming a scan
   while on a code-entry screen replaces the pending selection with the scanned
   endpoint and continues through the same pairing path.
5. Repeated frames of the same payload are ignored once the confirmation card
   is up. Recognition callbacks are delivered on the main queue.

### Error mapping

Reuse existing importer error text where it already fits, and add keys only
where the scanner introduces a state the typed flow does not have:

| Condition | Behaviour |
| --- | --- |
| Not a `retrolive://connect` payload of version 1 | Inline "Not a RetroLive pairing code", scanner keeps running |
| `protocolVersion` unsupported | Existing unsupported-camera message |
| Endpoint unreachable, refused, timed out | New `pairing.scan.unreachable`; Retry and Scan Again |
| Reachable but not a RetroLive camera (health status/JSON mismatch) | New `pairing.scan.not_camera` |
| `401` from session | Existing `api.unauthorized`; ask to scan the screen again |
| `429` lockout | Existing `api.locked_out`, retry disabled 30 s |
| Camera permission denied | New `pairing.scan.camera_denied`, typed path unaffected |
| Local network permission denied (iOS 14+) | Existing explanation path |

## Code boundaries

- `RLVTransferService` remains the only owner of code, port, and address; it
  gains one derived payload string built from its own state.
- `RLVQRCodeEncoder.h/.m` under `Shared/Transfer/`: bytes → module matrix
  (`RLVQRCodeMatrix`), no UIKit import; host-compilable with `-framework
  Foundation`.
- `RLVQRCodePayload.h/.m` only builds and formats the payload string; the
  camera never parses payloads — the importer's `QRPayloadParser` is the single
  parser.
- `RLVTransferViewController` owns the card view, the cached `UIImage`, and
  show/clear rules; it never assembles a payload.
- Importer: `QRPayloadParser` (Foundation only), one scanner representable, and
  an accept-scanned-endpoint method on `ImporterViewModel` beside
  `updatePairingCode` / `retryPairing`.
- `CameraAPIClient` gains the health call used before pairing and scanning, plus the remembered-session exchange (`clientId`, `challenge`, `proof`).

## Acceptance

### Repository checks

1. `tools/test-qr-encoder/main.m` (clang, same pattern as
   `tools/test-transfer-router/main.m`, command in the
   [verification guide](../reference/verification-guide.md#run-the-checks))
   proves: the payload builder rejects IPv6, out-of-range or leading-zero
   octets, ports outside `1...65535`, codes not six digits, and oversized
   names; encode produces deterministic, ISO/IEC 18004-decodable matrices for a
   short payload and a payload carrying a percent-encoded name, and module
   counts match the standard version tables (through version 10). Golden
   matrices are optional regression aids, not a reason to require one mask
   tie-break rule.
2. Importer tests decode valid payloads and reject IPv6, out-of-range or
   leading-zero octets, ports outside `1...65535` (padded, signed, or
   non-numeric), codes not six digits, unknown or repeated `v`, malformed
   scheme or host, empty when present, repeated, or badly percent-escaped
   names, control characters, and truncated or oversized bodies; an absent `n`
   falls back to the localized default name. A scanned endpoint reaches the
   same asset list and import path as a discovered camera under the injected
   `URLSession`/filesystem roots already used by `TransferAndImportTests`.
3. New error conditions (`pairing.scan.*`) under a stubbed session.
4. Common repository gates pass (see
   [Verification Guide](../reference/verification-guide.md)), including
   localization coverage for the new camera and importer keys across all nine
   locales.
5. Both camera schemes build with current SDK host-compatible overrides and at
   existing deployment targets with no new dependency; the importer target
   builds with VisionKit linked.

### Physical-device checks

Record on one iOS 6 Legacy device and one iOS 7/8 Classic device:

1. While sharing, the QR scans reliably from the importer at normal handheld
   distances (roughly 15–40 cm) in typical indoor lighting and in dim light on
   3.5" and 4" screens, while the six-digit code stays legible; code and QR are
   both on screen without scrolling, and the note/action are reachable. Record
   the lighting conditions and any failed scans.
2. From the code-entry screen, a scan still pairs if the selected camera stops
   advertising over Bonjour: the scanned endpoint comes from the payload, and
   pairing lists assets and completes a verified photo-plus-motion download and
   import byte-identical to a typed pairing.
3. A typed six-digit code after discovery still pairs exactly as before.
4. Stopping sharing clears the QR; scanning a screenshot of the old QR fails as
   `api.unauthorized`. A new start shows a different code and a different QR.
5. After one importer pairs, a second importer scans the same QR and pairs.
6. Wi-Fi off while sharing shows the no-address state with no QR; returning to
   Wi-Fi and restarting restores the card; backgrounding clears the screen per
   existing behaviour.
7. RTL (Arabic) and longest-name locale render the card without clipping at
   3.5" and 4.7".

Current-SDK builds and host runners prove source integration only; they are not
evidence of iOS 6 scanning, layout, or networking behaviour.

## Open questions

These remain product decisions rather than acceptance requirements; the
baseline above assumes both code and QR stay visible and the confirmation card
appears on every scan.

- Whether the QR should appear immediately on the transfer screen or be revealed
  by tapping the code.
- Whether a system Camera scan should open the importer through a registered
  `retrolive://` URL scheme; excluded here.
- Whether the confirmation card is needed on first scan, or only when the
  scanned name differs from a remembered device.

## References

- Apple: `DataScannerViewController` (VisionKit, iOS 16+)
- Apple: `CIQRCodeGenerator` (Core Image, iOS 7+) — unavailable to the iOS 6 target, hence the local encoder
- ISO/IEC 18004 — QR Code model 2, byte mode, error correction level M
