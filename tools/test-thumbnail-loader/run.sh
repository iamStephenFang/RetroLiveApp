#!/bin/sh
set -eu

ROOT="$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)"
BUILD_DIR="${TMPDIR:-/tmp}/retrolive-thumbnail-loader-test"
mkdir -p "$BUILD_DIR"

clang -fobjc-arc -framework Foundation -framework AVFoundation \
  -framework ImageIO -framework CoreGraphics \
  -I "$ROOT/legacy-camera/RetroLiveCamera/Shared/Camera" \
  -I "$ROOT/legacy-camera/RetroLiveCamera/Shared/Asset" \
  -I "$ROOT/legacy-camera/RetroLiveCamera/Shared/Capture" \
  -I "$ROOT/legacy-camera/RetroLiveCamera/Shared/Device" \
  -I "$ROOT/legacy-camera/RetroLiveCamera/Shared/Utilities" \
  "$ROOT/legacy-camera/RetroLiveCamera/Shared/Utilities/RLVFrameSelection.m" \
  "$ROOT/tools/test-thumbnail-loader/main.m" \
  "$ROOT/legacy-camera/RetroLiveCamera/Shared/Camera/RLVThumbnailLoader.m" \
  "$ROOT/legacy-camera/RetroLiveCamera/Shared/Asset/RLVAsset.m" \
  "$ROOT/legacy-camera/RetroLiveCamera/Shared/Asset/RLVAssetStore.m" \
  "$ROOT/legacy-camera/RetroLiveCamera/Shared/Asset/RLVManifest.m" \
  "$ROOT/legacy-camera/RetroLiveCamera/Shared/Capture/RLVCaptureEvent.m" \
  -o "$BUILD_DIR/test-thumbnail-loader"
"$BUILD_DIR/test-thumbnail-loader"