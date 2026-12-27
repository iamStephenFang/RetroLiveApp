#!/bin/sh
set -eu

ROOT="$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)"
BUILD_DIR="${TMPDIR:-/tmp}/retrolive-camera-filters-test"
mkdir -p "$BUILD_DIR"

clang -fobjc-arc -framework Foundation -framework CoreGraphics -framework ImageIO -framework Accelerate -framework CoreVideo \
  -I "$ROOT/legacy-camera/RetroLiveCamera/Shared/Capture" \
  -I "$ROOT/legacy-camera/RetroLiveCamera/Shared/Utilities" \
  "$ROOT/tools/test-camera-filters/main.m" \
  "$ROOT/legacy-camera/RetroLiveCamera/Shared/Capture/RLVCameraFilter.m" \
  "$ROOT/legacy-camera/RetroLiveCamera/Shared/Capture/RLVFilterPipeline.m" \
  -o "$BUILD_DIR/test-camera-filters"
"$BUILD_DIR/test-camera-filters"