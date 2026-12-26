#!/bin/sh
set -eu

ROOT="$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)"
BUILD_DIR="${TMPDIR:-/tmp}/retrolive-camera-filters-test"
mkdir -p "$BUILD_DIR"

clang -fobjc-arc -framework Foundation -framework CoreGraphics \
  -I "$ROOT/legacy-camera/RetroLiveCamera/Shared/Capture" \
  "$ROOT/tools/test-camera-filters/main.m" \
  "$ROOT/legacy-camera/RetroLiveCamera/Shared/Capture/RLVCameraFilter.m" \
  -o "$BUILD_DIR/test-camera-filters"
"$BUILD_DIR/test-camera-filters"