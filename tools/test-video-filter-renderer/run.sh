#!/bin/sh
set -eu

ROOT="$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)"
BUILD_DIR="${TMPDIR:-/tmp}/retrolive-video-filter-renderer-test"
mkdir -p "$BUILD_DIR"

for target in legacy classic; do
  set --
  if [ "$target" = classic ]; then
    set -- -DRLV_CLASSIC=1 -framework CoreImage
  fi
  clang "$@" -fobjc-arc -Wno-deprecated-declarations \
    -framework Foundation -framework AVFoundation -framework CoreMedia \
    -framework CoreVideo -framework CoreGraphics -framework ImageIO -framework Accelerate \
    -I "$ROOT/legacy-camera/RetroLiveCamera/Shared/Capture" \
    -I "$ROOT/legacy-camera/RetroLiveCamera/Shared/Utilities" \
    "$ROOT/tools/test-video-filter-renderer/main.m" \
    "$ROOT/legacy-camera/RetroLiveCamera/Shared/Capture/RLVCameraFilter.m" \
    "$ROOT/legacy-camera/RetroLiveCamera/Shared/Capture/RLVFilterPipeline.m" \
    "$ROOT/legacy-camera/RetroLiveCamera/Shared/Capture/RLVVideoFilterRenderer.m" \
    -o "$BUILD_DIR/test-video-filter-renderer-$target"
  "$BUILD_DIR/test-video-filter-renderer-$target"
done
