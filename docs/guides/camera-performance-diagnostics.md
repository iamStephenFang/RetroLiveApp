---
title: Camera Performance Diagnostics
status: implemented-pending-device-validation
type: guide
---

# Camera Performance Diagnostics

Both camera schemes support a Release diagnostic build for manual testing on
period hardware. The baseline uses the existing capture and storage pipeline
with timing enabled. Keep the same timing enabled in the candidate and change
one measured part of the pipeline at a time.

## Build and install on a modern Mac (jailbroken device)

Use this route with the [modern legacy build](modern-legacy-build.md)
prerequisites (Theos toolchain bootstrapped, SSH access and `appinst` on the
phone). It does not need a signing profile; `appinst` installs the developer
IPA in place over the regular app, so keep one build number per A/B binary.

1. Build the diagnostic binary with a distinct build number:

   ```sh
   RLV_PERFORMANCE_DIAGNOSTICS=1 CURRENT_PROJECT_VERSION=101 make build TARGET=legacy
   ```

   `TARGET=classic` builds the Classic camera (use `CURRENT_PROJECT_VERSION=201`
   and so on for its sequence). The script stages `CFBundleVersion` from
   `CURRENT_PROJECT_VERSION`, so the build number shown in Settings > About and
   the `build` field of each log record match the binary. Keep a copy of
   `build/modern-legacy/<target>/<app>.ipa` named after the build number before
   building the next candidate; the About footer also carries the `PERF` label
   when the diagnostics flag is compiled in.

2. Install and launch:

   ```sh
   make deploy TARGET=legacy DEVICE=<ssh alias or user@host>
   ```

   Deployment rebuilds the target, so repeat the two environment variables for
   a rebuild that matches the copied IPA.

3. Fetch the log over SSH instead of downloading the container in Xcode:

   ```sh
   ssh root@<device> 'for base in /var/mobile/Applications /var/mobile/Containers/Data/Application /var/containers/Data/Application; do ls -d "$base"/*/Library/Application\ Support/RetroLive/Diagnostics 2>/dev/null; done'
   ```

   Copy `performance.jsonl` and `performance.previous.jsonl` from that directory.
   On iOS 6 the path is under `/var/mobile/Applications/<UUID>/`; on iOS 7 and
   later it is under `/var/mobile/Containers/Data/Application/<UUID>/`.

## Build and install on the archived Mac

1. Synchronize the diagnostic checkout to a dedicated folder, using an
   [isolated sync configuration](legacy-mac-sync-build.md). Keep the checkout
   and Derived Data separate from the ordinary camera builds.
2. Create a private config from
   [legacy-performance.xcconfig.example](../../scripts/legacy-performance.xcconfig.example).
   Use one config per target, with its own provisioned bundle ID and device
   profile. For example, use `com.retrolive.camera.legacy.perf` and
   `com.retrolive.camera.classic.perf`. Use a distinct numeric build number for
   each new binary and note which Git revision it contains. Both schemes retain
   their regular display names. The About footer shows the build and a PERF
   label in the instrumented app.
3. In the private legacy build environment, set
   `RETROLIVE_CONFIGURATION=Release`, `RETROLIVE_CODE_SIGNING_ALLOWED=YES`, and
   `RETROLIVE_SIGNING_XCCONFIG` to the absolute path of the appropriate private
   xcconfig. Run `scripts/legacy-build.sh build RetroLiveCamera` or
   `scripts/legacy-build.sh build RetroLiveClassic`. Use the existing development
   signing and device installation procedure. For Xcode Product > Run, apply
   the same diagnostic and signing settings to Release in the private archived
   checkout and select Release for the scheme's Run action. Confirm the PERF
   footer after installing. The unsigned release IPA script is for distribution
   and uses a separate build invocation.
4. On each phone, start with a smoke test. Take one photo, wait for the album
   thumbnail, then connect over USB. In Xcode Devices, select the installed app
   and download its container. Extract
   `AppData/Library/Application Support/RetroLive/Diagnostics/performance.jsonl`
   from the downloaded package. When a previous log exists, copy it too. Open
   the report and confirm the target, OS and build match. The profile and Xcode
   version on the target Mac must permit downloading the development app's
   container.

Ordinary builds leave the compiler flag unset. The diagnostic app writes to its
own sandbox. The log contains timings and error codes; the media remain in the
app container. Copy only the diagnostic files for analysis.

## Repeatable device run

Record the physical phone, OS, build number, Git revision, camera controls and
starting library size. Use the same phone, initial data and settings for A and B.
Record the number of attempted operations alongside the log. Start new exports
for distinct library sizes or runs, so the report does not pool cold and warm
cases by accident. For repeated runs of one build, take a snapshot before and
after and keep only new sample IDs for that run.

| Scenario | Procedure |
| --- | --- |
| Still photo | Rear camera, flash off, same ratio and subject. Take 20 photos, waiting until the new thumbnail is usable before each next shot. |
| Live capture | Same settings with Live enabled. Let the rolling recording warm up before each of 20 shots. Inspect the saved still and motion. |
| Library | Compare empty and populated libraries separately. Record first opening after launch and repeat openings in separate runs. Swipe through at least 30 assets and observe image responsiveness. Use Allocations on the archived Mac if the device is supported and memory needs investigation. |
| Recovery | Repeat lock/unlock, Home/return, library/return and an interruption during Live post-roll. Record whether the preview returns and a subsequent shot saves. |
| Failure paths | In a disposable diagnostic library, exercise low storage and motion fallback. Confirm any reported success is visible in the library. Note hangs or force-terminations and collect the system crash log if available. |

Use the un-tethered app for normal timing runs and connect for export
afterward. Optionally film the screen externally to check visible timing.
The library clock starts at the grid controller's appearance. Its first-tile
mark records when the grid supplies a thumbnail, before screen presentation.
The capture button mark records the UIKit enabled state. Records flush
asynchronously on completion, so a hang or termination mid-operation can
leave that sample absent. Missing records should be reconciled with the
attempt count, rather than treated as successful zero-time samples.

## Analyze on the Mac

```sh
python3 tools/performance-diagnostics/report.py A.jsonl
python3 tools/performance-diagnostics/report.py A.jsonl --baseline-build 101 \
  --candidate B.jsonl --candidate-build 102
```

Pass both current and rotated files on the corresponding side if needed. The
report groups by target, device model, OS and capture mode. It prints result
counts and, for each available interval, sample count, median, three slowest
values and the candidate-minus-baseline median. Live captures that lose their
motion appear separately from successful Live captures. Report device runs
separately when two physical phones have the same model and OS.

Compare shutter recovery, thumbnail readiness and library timings alongside the
number of successful operations. Only claim an improvement after measuring it
on the relevant physical devices. Confirm capture and storage acceptance after
any optimization, including the unchanged original media and recovery behavior.
