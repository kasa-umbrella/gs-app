#!/usr/bin/env bash
# Builds msplat for the app:
#   Packages/GSKit/Frameworks/MsplatCore.xcframework   (iOS, iOS Simulator, macOS; arm64)
#   Packages/GSKit/Sources/GSTraining/Metal/<sdk>/default.metallib
# The msplat submodule is copied to .build/ and patched there, so Vendor/msplat stays clean.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VENDOR="$ROOT/Vendor/msplat"
WORK="$ROOT/.build/msplat"
SRC="$WORK/src"
OUT_FW="$ROOT/Packages/GSKit/Frameworks/MsplatCore.xcframework"
OUT_METAL="$ROOT/Packages/GSKit/Sources/GSTraining/Metal"
JOBS="$(sysctl -n hw.ncpu)"

command -v cmake >/dev/null || { echo "cmake が見つかりません。brew install cmake で入れてください" >&2; exit 1; }
[ -f "$VENDOR/CMakeLists.txt" ] || { echo "Vendor/msplat がありません。git submodule update --init を実行してください" >&2; exit 1; }

echo "==> msplat を .build にコピーしてパッチを当てる"
rm -rf "$SRC"
mkdir -p "$SRC"
rsync -a --exclude .git --exclude datasets --exclude build --exclude 'build-*' \
  --exclude demo --exclude python --exclude tests --exclude swift "$VENDOR/" "$SRC/"
patch -s -p1 -d "$SRC" < "$ROOT/patches/msplat-gpu-error.patch"
patch -s -p1 -d "$SRC" < "$ROOT/patches/msplat-evidence-prune.patch"
patch -s -p1 -d "$SRC" < "$ROOT/patches/msplat-camera-depth.patch"

build_lib() { # name sysname sysroot
  local name="$1" sysname="$2" sysroot="$3"
  local dir="$WORK/$name"
  echo "==> libmsplat_core.a ($name)"
  local args=(-S "$SRC" -B "$dir" -G "Unix Makefiles"
    -DCMAKE_BUILD_TYPE=Release
    -DCMAKE_OSX_ARCHITECTURES=arm64
    -DFETCHCONTENT_BASE_DIR="$WORK/deps"
    -DCMAKE_POLICY_VERSION_MINIMUM=3.5)
  if [ "$sysname" = iOS ]; then
    args+=(-DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT="$sysroot" -DCMAKE_OSX_DEPLOYMENT_TARGET=26.0)
  else
    args+=(-DCMAKE_OSX_DEPLOYMENT_TARGET=26.0)
  fi
  cmake "${args[@]}" >/dev/null
  cmake --build "$dir" --target msplat_core -j "$JOBS" >/dev/null
}

build_metallib() { # sdk
  local sdk="$1"
  echo "==> default.metallib ($sdk)"
  mkdir -p "$OUT_METAL/$sdk" "$WORK/air"
  xcrun -sdk "$sdk" metal -O3 -std=metal3.1 -w -c "$SRC/core/metal/msplat_metal.metal" -o "$WORK/air/$sdk.air"
  xcrun -sdk "$sdk" metallib "$WORK/air/$sdk.air" -o "$OUT_METAL/$sdk/default.metallib"
}

build_lib ios iOS iphoneos
build_lib iossim iOS iphonesimulator
build_lib macos Darwin macosx

echo "==> MsplatCore.xcframework"
HEADERS="$WORK/headers"
rm -rf "$HEADERS" "$OUT_FW"
mkdir -p "$HEADERS"
cp "$SRC/core/include/msplat_c_api.h" "$HEADERS/"
args=()
for n in ios iossim macos; do
  args+=(-library "$WORK/$n/libmsplat_core.a" -headers "$HEADERS")
done
mkdir -p "$(dirname "$OUT_FW")"
xcodebuild -create-xcframework "${args[@]}" -output "$OUT_FW" >/dev/null

build_metallib iphoneos
build_metallib iphonesimulator
build_metallib macosx

echo "完了: $OUT_FW"
