#!/bin/sh
# Builds and runs the headless park preview (software rasterizer over the real
# park mesh builders). Linux or macOS, any Swift 5.9+ compiler.
#
#   SWIFTC=/path/to/swiftc Tools/preview/run.sh [preview options]
#   Tools/preview/run.sh --help
#
# Env: SWIFTC (compiler), PREVIEW_SRC (repo root to build from, default: this
# repo), PREVIEW_BUILD (build dir), PREVIEW_EXTRA (extra .swift files to add).
set -e
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
SRC=${PREVIEW_SRC:-$ROOT}
SWIFTC=${SWIFTC:-swiftc}
B=${PREVIEW_BUILD:-${TMPDIR:-/tmp}/phoneshred-preview}
rm -rf "$B/src"
mkdir -p "$B/src"
# Swap Apple framework imports for Foundation (Tools/preview/Stubs.swift stands in
# for the few SceneKit / UIKit types the mesh builders touch). simd is kept where
# the platform has it.
if [ "$(uname)" = "Darwin" ]; then
  SED='s/^import (SwiftUI|SceneKit|UIKit|CoreMotion|CoreHaptics|AVFoundation|QuartzCore|Combine|CoreGraphics)$/import Foundation/'
else
  SED='s/^import (SwiftUI|SceneKit|UIKit|simd|CoreMotion|CoreHaptics|AVFoundation|QuartzCore|Combine|CoreGraphics)$/import Foundation/'
fi
for f in "$SRC"/PhoneShred/Core/*.swift "$SRC"/PhoneShred/Game/Park*.swift; do
  sed -E "$SED" "$f" > "$B/src/$(basename "$f")"
done
# Only the font table from the UI file (the rest is SwiftUI views).
awk '/^enum PixelFont/{p=1} p{print} p&&/^}/{exit}' "$SRC/PhoneShred/UI/PixelFont.swift" > "$B/src/PixelFont.swift"
cp "$ROOT"/Tools/preview/*.swift "$B/src/"
for e in $PREVIEW_EXTRA; do cp "$e" "$B/src/"; done
rm -f "$B/preview"
"$SWIFTC" -swift-version 5 -O "$B"/src/*.swift -o "$B/preview" 2>&1 | grep -E "error|warning: (var|init)" | grep -v "never mutated" || true
[ -x "$B/preview" ] || { echo "build failed"; exit 1; }
cd "$ROOT"
exec "$B/preview" "$@"
