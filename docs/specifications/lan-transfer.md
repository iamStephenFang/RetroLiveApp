---
title: Read-only LAN Transfer
status: implemented-pending-device-validation
type: specification
---

# Read-only LAN Transfer

## Goal

The transfer feature makes every committed RetroLive asset downloadable by another RetroLive device on the same local network, including the modern importer and the Legacy/Classic camera receiver described in [Legacy Camera Receive](legacy-receive.md). It does not capture motion, implement the modern import UI, assemble Live Photos, write to PhotoKit, upload files, or remotely delete assets.

It serves both photo-plus-motion assets and the supported photo-only fallback. The motion endpoint exists only when the committed asset contains `motion.mov`; a photo-only asset returns 404 for that optional resource without affecting its photo or Manifest.

## Product scope

The Legacy and Classic applications provide a Transfer screen reachable from the local library. The user explicitly starts or stops sharing. The screen derives three states from the service: sharing off, sharing on while waiting for a device to pair, and sharing on with a paired device. When sharing is off, only the status, one short instruction, and the Start Sharing action are shown; the device row, pairing code, and QR code are hidden and no placeholder code is drawn. While sharing is active, the screen shows the Sharing status, the six-digit pairing code, and the QR code; the device row stays hidden until an importer connects, then shows the paired device name. There is no separate waiting-for-device line. The socket address remains an implementation detail because users connect through Bonjour rather than a browser. The screen also reminds the user that transfer requires RetroLive to stay in the foreground. The receiver-side behavior that consumes this API lives in [Legacy Camera Receive](legacy-receive.md); this document owns server behavior only.

The server is read-only. It exposes health, pairing, device information, paginated asset summaries, manifests, photos, optional motion videos, and a photo-backed thumbnail response. Only directories already committed under Assets are visible unless the experimental opt-in in [Device Photo Library Transfer](device-photo-transfer.md) is active; that specification owns the additional read-only device photo rules.

## Technical design

### Compatibility

- Objective-C with ARC and Foundation/UIKit APIs available to the iOS 6 SDK.
- A small HTTP/1.1 server built on BSD sockets and GCD; no third-party server dependency.
- NSNetService advertises _retrolive._tcp. on the local domain.
- One request per connection with Connection: close. Request headers are capped at 64 KiB.
- Media is streamed from an immutable file in 64 KiB chunks instead of being loaded into memory.

### Security and session boundary

- GET /api/v1/health and POST /api/v1/session are the only unauthenticated operations.
- QR confirmation and manual entry both submit the six-digit code and a client name. A canonical uppercase UUID identifies a client requesting a persistent credential.
- A successful pairing returns an opaque temporary bearer token valid for 15 minutes.
- When pairing with `rememberDevice` and `clientId`, the camera also issues a device-level `deviceToken` and persists only its SHA-256 hash for that client identifier under `RLVTrustedClients` in its app defaults. Pairing again with the same `clientId` rotates the credential and replaces the previous one. Pairing with `rememberDevice` false and a valid `clientId` removes any stored credential for that client.
- Older importers that omit `clientId` receive a temporary session even with `rememberDevice` enabled. A malformed identifier gets 401.
- On reconnect, read `deviceId` and `challenge` from `GET /api/v1/health`. Match the saved device ID before sending `clientId`, `challenge` and `proof` to `POST /api/v1/session`. A QR payload carries only the endpoint, six-digit code and optional display name.
- Compute `proof` as lowercase hexadecimal HMAC-SHA256 of UTF-8 `retrolive-session-v1|clientId|challenge`. The key is the UTF-8 representation of the lowercase SHA-256 hex digest of `deviceToken`. Treat the saved hash as a secret. A challenge expires after 60 seconds or when a session is issued. A stale challenge returns 409 and invalid credentials return 401.
- Five failed pairing attempts trigger a 30-second lockout.
- Stopping or restarting sharing replaces the router and invalidates the previous temporary bearer token, while device-level credentials remain valid.
- Moving the camera app to the background stops sharing, invalidates the current temporary token, and presents an explanation when the app becomes active again.
- The importer saves the device credential in its local Keychain. A timeout or a changed address leaves it intact. A 401 from the selected camera returns to pairing. Restore a temporary session only if the unauthenticated health response identifies the same device. Older cameras without a public device ID require a new pairing code on reconnect.
- Forgetting a device on the importer deletes the local Keychain record. There is no remote revoke route: the camera keeps that client's credential hash until it pairs again with the same `clientId` or the camera app's data is erased. A forgotten device gets a new `clientId` on a later pairing, so the old hash remains orphaned on the camera.
- Asset identifiers must be UUIDs and are resolved through RLVAssetStore, plus the active device photo source when the experimental opt-in is enabled; request paths are never appended directly to the filesystem.
- There are no asset write, upload, or delete routes; session and trusted-client management are the only mutation points.
- Use a trusted local Wi-Fi network. HTTP exposes the initial pairing code, issued credential, short-lived bearer tokens and media to network observers. Reconnection sends a one-use proof instead of the persistent token. The device ID helps detect address changes but cannot authenticate the server.

### HTTP behavior

- The implementation follows protocol/api.openapi.yaml under /api/v1.
- Asset pagination accepts limit=1...100 and an asset UUID cursor.
- The authenticated caption route returns the current text or null for an empty caption. Caption responses are uncached and independent of the Manifest.
- Photo, motion, and thumbnail routes support one byte range in bytes=start-end, bytes=start-, or bytes=-suffixLength form.
- Valid ranges return 206, Accept-Ranges, and Content-Range; invalid ranges return 416.
- A thumbnail request serves the immutable photo when no separate thumbnail exists, matching the Protocol V1 rule that thumbnails are optional and may be derived from photo.jpg.

### Ownership

- RLVTransferRouter owns protocol routing, authentication, pagination, and range decisions and is host-testable without a socket.
- RLVTransferService owns the listening socket, Bonjour publication, request parsing, and streaming.
- RLVAssetStore remains the only authority for discovering committed assets; RLVSystemPhotoLibrary is a separate derived source that contributes only device library photos while the experimental opt-in is active and the request declares original-framing support.
- RLVTransferViewController owns the start/stop and paired-device status UI.

## Delivery standard

The feature is repository-complete when all checks below pass:

1. Both camera targets contain the same shared transfer sources and the project can be inspected by xcodebuild -list.
2. The host-side router integration test verifies health, failed and successful pairing, remembered-pairing issuance, remembered-session exchange, credential rotation and revocation, invalid credential rejection, bearer authorization, device information, pagination, manifest/photo access, normal and suffix ranges, 404, and 416.
3. Common repository gates pass (see [Verification Guide](../reference/verification-guide.md)), including existing Manifest, parser, and asset-store checks and both-target current-SDK builds with the existing host-compatible deployment and architecture overrides.

The feature is device-accepted only after recording all of the following on one iOS 6 Legacy device and one iOS 8 Classic device:

1. Another RetroLive device, either the modern importer or a Legacy/Classic camera receiver, discovers _retrolive._tcp., pairs using the displayed code, and lists every committed asset in the same order as the local library.
2. A complete photo download and, when present, a motion download match Manifest byte lengths and SHA-256 values.
3. At least three interrupted downloads resume with Range and produce byte-identical files.
4. Invalid codes, expired or replaced tokens, unknown UUIDs, malformed paths, and unsatisfiable ranges do not expose data and return the documented status.
5. Twenty assets can be downloaded while the camera preview remains usable; five new captures made while sharing appear in a subsequent asset-list request.
6. Starting and stopping sharing ten times does not crash, leak the listening port, or leave an old temporary token usable; a remembered importer reconnects after each restart without entering the pairing code again.
7. With the camera unreachable, the importer preserves the remembered credential and offers retry or re-pairing; after the camera resumes sharing, retry connects without a code.
8. Foreground-only behavior, Wi-Fi loss/recovery, free-space reporting, device/system versions, app version, IP address, and Bonjour name are recorded in the test log.

Current-host checks are not substitutes for the archived iOS 6 toolchain, real-device networking, Bonjour discovery, or capture/download concurrency acceptance.
