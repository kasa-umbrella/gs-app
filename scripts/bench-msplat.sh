#!/usr/bin/env bash
# Compares training as captured, with camera and depth corrections, and with evidence-guided pruning on top.
# Usage: scripts/bench-msplat.sh <capture folder> [fast|standard|quality]
# Run scripts/build-msplat.sh first.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CAPTURE="${1:?撮影データのフォルダを指定してください}"
PRESET="${2:-standard}"
LIB="$ROOT/Packages/GSKit/Frameworks/MsplatCore.xcframework/macos-arm64"
METALLIB="$ROOT/Packages/GSKit/Sources/GSTraining/Metal/macosx/default.metallib"
BIN="$ROOT/.build/bench-msplat"

# Same steps as TrainingPreset.evidencePruneSteps.
case "$PRESET" in
  fast) EVERY=100 UNTIL=500 ;;
  standard) EVERY=200 UNTIL=1200 ;;
  quality) EVERY=300 UNTIL=1800 ;;
  *) echo "fast、standard、quality のどれかを指定してください" >&2; exit 1 ;;
esac

clang++ -O2 -std=c++17 -I"$LIB/Headers" "$ROOT/scripts/bench/main.cpp" "$LIB/libmsplat_core.a" \
  -framework Foundation -framework Metal -framework MetalKit -framework MetalPerformanceShaders \
  -framework ImageIO -framework CoreGraphics -o "$BIN"

"$BIN" "$CAPTURE" "$METALLIB" "$PRESET" captured 0 2>&1 | grep -E 'RESULT|rror'
"$BIN" "$CAPTURE" "$METALLIB" "$PRESET" corrected 1 2>&1 | grep -E 'RESULT|rror'
"$BIN" "$CAPTURE" "$METALLIB" "$PRESET" pruning 1 0.25 "$EVERY" "$UNTIL" 2>&1 | grep -E 'RESULT|rror'
