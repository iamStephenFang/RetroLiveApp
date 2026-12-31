---
title: Legacy Camera Receive
status: implemented-pending-device-validation
type: specification
---

# Legacy Camera Receive

## Goal

A Legacy (iOS 6) or Classic (iOS 7/8) camera can receive committed assets from another RetroLive camera that is sharing over the local network. The receiver uses the existing read-only Protocol V1 API and commits verified downloads into its own `RLVAssetStore`. Protocol files, the sender's server behavior, and the modern importer are unchanged.

## Scope

In scope:

- An explicit entry on the camera Transfer screen that opens the receive flow.
- Bonjour discovery of sharing RetroLive cameras, six-digit code entry, and temporary in-memory pairing sessions.
- Paginated asset summaries, per-asset thumbnail loading and preview, per-asset download with range resumption and SHA-256 verification, and atomic local-library import.
- Localized UI for discovery, pairing, thumbnail grid, preview, asset status, progress, retry, and session expiry in every supported camera localization.

Not in scope for this version:

- New server routes, upload, delete, or changes to [LAN Transfer](lan-transfer.md) or `protocol/api.openapi.yaml`.
- QR scanning or camera-based pairing on old devices; the receiver always enters the six-digit code.
- Background transfer, a "receive all" queue, or parallel downloads; the receiver downloads one selected asset at a time.
- Copying captions, filters, or frame-selection edits. Transferred assets are reconstructed from the downloaded Manifest and media bytes.

## Behavior

### Entry and discovery

The Transfer screen shows a top segmented control with Send and Receive modes. Send keeps the sharing controls. Receive embeds the discovery list in the same screen and browses `_retrolive._tcp.` through `NSNetServiceBrowser`, resolves IPv4 addresses, and lists cameras sorted case-insensitively by service name. Both Legacy and Classic omit decorative icons in discovery, pairing, and the empty library. The list uses dark rounded device cards rather than grouped system table rows, with a "Nearby Cameras" heading and activity indicator while browsing, centered search text when no camera is resolved, an error message when Bonjour search cannot start, and a Wi-Fi hint at the bottom. Switching to Receive stops any active sharing and invalidates its session; selecting Send stops browsing and restores the sharing controls with sharing stopped. Leaving the Transfer screen stops browsing and drops pending resolutions; returning while Receive is selected restarts browsing.

### Pairing and device listing

Selecting a camera pushes a device screen. The pairing form is a centered card with a title, hint, large six-digit numeric code field, primary button, and status or error label. The code field is focused on entry, clears its error on editing, and Connect stays disabled until exactly six digits are present. The client sends `POST /api/v1/session` with `clientName` set from the device name truncated to 100 characters and `rememberDevice` set to `false`. The bearer token and expiration are kept in memory only.

After pairing, the receiver fetches `GET /api/v1/device` and every `GET /api/v1/assets` page (`limit=100`, following `nextCursor` until null). Pagination rejects malformed summaries, duplicate asset identifiers, repeated cursors, empty pages with a next cursor, or early repeated cursors. Assets appear in a grid collection view whose column count follows the library grid width formula (three columns on portrait phones, adaptive in landscape). The header shows the device model and iOS version, "Imported X of Y", a thin progress bar, and a hint that tapping a photo opens its preview. Each tile shows its thumbnail (or a placeholder when the sender reports none or loading failed), a Live badge for live assets, and one status treatment: available photos have no overlay, an imported photo is dimmed with a green check badge and an "In Library" strip, a failed photo shows a red error badge and failure strip, a receiving photo shows a percentage and yellow progress bar, and saving shows an activity indicator with "Saving…". The grid order is the server's order, newest first. When there are no assets, a centered text message replaces the grid.

Pairing and request errors are mapped as follows:

- Wrong code, expired session, or an unauthorized request: `Unauthorized`; the receiver returns to the pairing phase, clears the code and list, and explains that the sharing session ended.
- Five failed attempts: `Locked Out` from HTTP 429.
- Network or timeout failure: `Connection`.
- Malformed or unexpected response: `Invalid Response`.
- Local validation failure before a request: `Invalid Request`.
- Missing asset: `Not Found`.
- Failed integrity check: `Verification Failed`.
- Failed local write: `Storage`.

### Thumbnails and preview

Request thumbnails for visible tiles in grid order through
`GET /api/v1/assets/{id}/thumbnail`. Use the client's serial queue and avoid
duplicate requests. The receiver caches decoded thumbnail images in an `NSCache` capped at 24 MB or 160 entries, clears the cache on a memory warning, pauses thumbnail requests during an import, and prioritizes the open preview after the current request. Skip tiles that have scrolled out of view before their request starts. A tile whose thumbnail request fails shows the placeholder permanently instead of retrying in a loop. Selecting any tile, including imported or failed assets, pushes a preview screen showing the thumbnail large, a Photo or Live type pill, the asset date, and its current status. The preview shows a loading spinner while the thumbnail loads and "Preview unavailable" when no thumbnail exists or loading has already failed for this session. When another asset is being received or saved, both Receive and Retry are disabled with "Finish the current transfer first". The primary button reads "Receive" for available assets, "Retry" for failed assets, and is hidden for other states.

### Receiving one asset

Tapping a tile opens its preview; receiving is only started with the preview's Receive or Retry button. Only one asset downloads at a time; other previews and tiles cannot start another download until the active one finishes or fails. An already imported asset does not download again and stays marked In Library.

The receiver fetches the Manifest and preserves its original bytes, then downloads `photo.jpg` and any declared `motion.mov` or `thumbnail.jpg` into `NSTemporaryDirectory()/RetroLiveReceive-<UUID>/<assetId>/`. Manifest URLs from the server are validated against the asset identifier but are never used to construct request hosts; request paths are built only from the validated canonical UUID. Progress reflects downloaded bytes over the total byte length declared by the Manifest and is throttled to one-percent changes.

For each resource:

- An existing file shorter than the declared length is resumed with `Range: bytes=<offset>-`. A 206 response must match the requested start, total length, and Content-Range bounds. A 200 response restarts the file from zero. A 416 response discards the partial file.
- An existing file with the declared length is verified before being skipped. A larger file is discarded.
- Connection failures keep the partial file so a later retry can resume. Invalid responses and hash mismatches discard the file. A completed body that does not match the declared length and SHA-256 fails with `Verification Failed`.
- Only one HTTP request runs at a time on the client's private serial queue, including thumbnail requests. JSON responses and thumbnails are capped at 2 MiB, connection establishment at 8 seconds, and socket reads and writes at 30 seconds.

After every declared resource is verified, the asset directory is submitted to `RLVAssetStore`:

1. The source must be an external directory whose name equals the canonical UUID in its Manifest, and its entries must be exactly `manifest.json`, `photo.jpg`, and the optional resources declared by the Manifest.
2. A directory with an already committed identifier fails with the existing already-exists error code and leaves both the store and source untouched. An invalid directory or Manifest fails with the validation error code and leaves the source untouched.
3. The directory moves into the store's Temporary area, hashes are verified again, and the JPEG pixel dimensions are checked with ImageIO against the Manifest.
4. The directory moves into Assets, the in-memory asset cache inserts it in newest-first order, and `RLVAssetStoreDidChangeNotification` is posted on the main thread. The completion block delivers the imported asset on the main thread.
5. Validation failure removes the staged directory; no partial asset becomes visible. If an import loses a race with another import of the same identifier, the UI checks the store, removes the session copy, and shows the tile as In Library.

Leaving the device screen deletes its session temporary directory. An unauthorized response while listing, loading thumbnails, or downloading clears the in-memory session and returns to the pairing phase.

## Technical Design

### Compatibility

- Objective-C with ARC and Foundation/UIKit APIs available to the iOS 6 SDK.
- `NSNetServiceBrowser` and `NSNetService` for Bonjour discovery and resolution.
- Blocking POSIX IPv4 sockets on a private serial GCD queue for HTTP, with `CommonCrypto` for incremental SHA-256 and `ImageIO` for photo dimension checks; no `NSURLSession` or third-party dependency.
- Both camera targets compile the same shared transfer and asset-store sources.

### Ownership

- `RLVTransferBrowser` owns Bonjour browsing, resolution, name deduplication, sorting, and main-thread delegate updates.
- `RLVTransferClient` owns Protocol V1 client requests, response validation, pagination, thumbnail fetching, error mapping, resumable streaming download, hash verification, and the in-memory bearer session.
- `RLVTransferViewController` owns the Send/Receive segmented control, sharing controls, and activation of the embedded receive controller.
- `RLVReceiveViewController` owns the card-style discovered-camera list, empty state, and explicit browse activation while embedded.
- `RLVReceiveStyle` owns the shared dark palette, pill label, and photo placeholder for missing thumbnails.
- `RLVRemoteDeviceViewController` owns the centered pairing card, asset grid, thumbnail cache and visible tile requests, single-asset import state, progress, retry, and session-expiry return flow.
- `RLVRemoteAssetPreviewViewController` owns the large thumbnail preview, type and date labels, asset status, Receive or Retry action, and busy state.
- `RLVAssetStore` remains the only authority for validating and committing local library assets; the new directory-import entry performs the same atomic Temporary-to-Assets transaction as capture.
- `RLVTransferService` and `RLVTransferRouter` keep serving the unchanged read-only API described in [LAN Transfer](lan-transfer.md).

### Security boundary

Receiving opens no listening socket and adds no server capability. It is a client of the existing paired, authenticated, unencrypted local-network HTTP API, so it inherits the trusted-Wi-Fi assumption. Pairing codes, bearer tokens, and raw response bodies are not logged or persisted. Request hosts come only from resolved Bonjour services, and filesystem paths derive only from validated canonical UUIDs and fixed resource names.

## Delivery Standard

Repository-complete when:

1. Both camera targets include the shared browser, client, and receiver controllers and build with the project settings unchanged.
2. `tools/test-legacy-receive/main.m` passes against an in-process loopback HTTP server, covering five-digit local rejection, wrong code, lockout, successful pairing, device metadata, three-page cursor pagination, thumbnail success, missing-thumbnail and invalid-identifier errors, live and photo-only downloads with byte-identical verification, duplicate import rejection, strict directory validation, corrupt-resource rejection, range resumption, 404 mapping, and 401 session clearing.
3. Common repository gates pass (see [Verification Guide](../reference/verification-guide.md)), including localization checks, Manifest fixtures, asset-store and transfer-router host checks, and both-target current-SDK builds.

Device-accepted only after recording on one iOS 6 Legacy device and one iOS 7/8 Classic device, with another RetroLive camera sharing on the same trusted Wi-Fi network:

1. The top segmented control switches between Send and Receive in the same Transfer screen; entering Receive stops active sharing, and leaving the screen stops browsing.
2. Wrong code, lockout, and an expired or replaced session show the documented errors without importing anything.
3. The asset grid count and order match the sender for a library containing live assets and photo-only assets, and tile thumbnails appear with a Live badge on live assets.
4. After a thumbnail request fails, opening and reopening the tile shows Preview unavailable without a spinner or another thumbnail request. Tapping a tile opens its preview; an asset is received only after tapping Receive or Retry in the preview. Imported tiles are dimmed with a check badge and In Library strip, failed tiles show the failure badge, and receiving shows percentage progress on the tile and preview.
5. Receiving a live asset and a photo-only asset produces library entries whose photos, motion clip, and Manifest match the sender, and the entries survive relaunch.
6. Re-selecting an imported asset opens its preview without creating a duplicate and hides the Receive button; retrying a failed asset works. While one asset is receiving or saving, open both an available asset and a failed asset. Each preview shows the busy message until the transfer ends, then restores Receive or Retry respectively.
7. Interrupting Wi-Fi during a download and retrying after a session refresh resumes the partial file and passes verification.
8. Receiving twenty assets one at a time keeps the list responsive and leaves no session temporary directory after leaving the screen.
9. The device model, iOS version, app build, Wi-Fi network, and pass or fail result for each case are recorded in the test log.
