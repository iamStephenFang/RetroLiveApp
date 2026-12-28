---
title: Camera Switch Transition
status: implemented-pending-device-validation
type: specification
---

# Camera Switch Transition

| Scope | Value |
| --- | --- |
| Targets | `RetroLiveCamera` (iOS 6) and `RetroLiveClassic` (iOS 7/8) |
| Owner boundary | Shared camera UI (`RLVBaseCameraViewController`) and shared capture controller (`RLVCaptureController`) |

## Outcome

Tapping the switch-camera control flips only the visible preview rectangle around
its vertical axis, like the iOS 6 Camera viewfinder turning over to show the
opposite side of the phone. Camera chrome (top/bottom bars, controls,
thumbnail) stays fixed.

Switching inputs leaves the live preview blank for a short while (the session
reconfigures and the new camera delivers its first frame later). That gap is
covered by a frozen snapshot of the last live frame instead of turning the
preview edge-on and waiting on black: the snapshot stays face-on and slightly
dimmed while the session swaps, then the snapshot turns out and the new
camera's live preview turns in. The transition has no black gap in the middle.

The incoming camera starts at 1.0x. The frozen image keeps the outgoing
camera's framing until the preview turns edge-on.

## Implementation

1. On tap, the controller takes a short-lived reference to the latest video
   sample and uses the shared frame converter to create a bounded portrait
   snapshot (long-side cap around 480 px, tunable for device performance). The
   rear camera snapshot gets a clockwise quarter turn; the front camera gets the
   opposite quarter turn because its sensor sits 180° rotated. Neither is
   mirrored, matching the preview layer in the iPhone 4S reference frames.
   Reflecting a single sensor axis reverses top and bottom in landscape.
2. The snapshot and shade sit above the live layer inside `previewClipView`.
   This view rotates around the viewer's vertical axis using the control
   transform at tap time. The preview layer stays attached during the switch.
3. After the input change, the first video sample from the selected input
   starts the flip. A short fallback (currently 250 ms, tunable) covers missing
   samples and Classic's movie-only configuration. Without a snapshot, only the
   incoming half runs.
4. The snapshot turns edge-on in about 0.2 s. The view hides it at the midpoint
   and brings the live preview into view over the next roughly equal interval
   (currently 0.22 s per half). Interruptions, errors and leaving the camera
   cancel the animation and release the image.

## Interaction contract

1. `isCameraInteractionAvailable` and `isLibraryPresentationAllowed` require an
   idle transition, so shutter, switch, aspect, zoom, focus, thumbnail, and
   library requests stay blocked from the tap until the flip-in half finishes
   (not only until `isSwitchingCamera` clears).
2. The switch tap cancels focus feedback before snapshotting and switching.
3. If `switchCamera` declines (state is not running), no flip starts.
4. Camera input reconfiguration proceeds while the snapshot is visible.

## Acceptance

Pending physical-device visual verification:

1. iPhone 4S / iOS 6.1.3 Legacy: back-to-front and front-to-back with Live off
   and on; verify the last frame freezes immediately on tap, no black gap appears
   while the session reconfigures, then snapshot and new preview flip left-right;
   the frozen frame matches the previous live framing, aspect, zoom and mirroring
   for both cameras. Camera chrome stays fixed and controls
   stay disabled until the flip finishes.
2. Hold a readable sign with a mark at the top. In each landscape direction,
   switch rear → front → rear, pausing until the front preview is stable.
   Check the mark and text immediately after the second tap and through the
   outgoing half. Both must match the last live front frame.
3. Verify with 4:3, 1:1, and 16:9 aspect ratios and in portrait, both landscape
   directions, and portrait upside down: the transition must always read as a
   left-right flip relative to the viewer (never up-down), the preview stays
   portrait-locked, and controls rotate as today.
4. Rapid repeated taps are ignored during the transition; interrupting
   (Home/lock) mid-flip restores a normal preview on return; a failed switch
   shows the error and restores the preview.
5. Classic target (iOS 7/8 device) matches the same transition.
