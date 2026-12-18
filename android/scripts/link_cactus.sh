#!/usr/bin/env bash
# Builds libnative-cactus.so (arm64-v8a) by statically linking the official
# Cactus 4.0.0 libcactus.a, then stages it into the Flutter jniLibs dir.
#
# The 4.0.0 android-arm64 release has NO shared library, so we must link the
# static archive ourselves. Weights (*.cact) are NEVER downloaded here — they
# ship on-demand at runtime via ModelManager.
#
# Usage:
#   bash android/scripts/link_cactus.sh            # build + stage .so
#   CACTUS_VERSION=4.0.0 bash android/scripts/link_cactus.sh
#
# Requires: Android NDK (NDK_HOME), cmake, ninja, curl, python3 (or sha256sum).
set -euo pipefail

CACTUS_VERSION="${CACTUS_VERSION:-4.0.0}"
NDK_VERSION="${NDK_VERSION:-27.0.12077973}"
REVISION="${CACTUS_REVISION:-1a028f5a3972b67dd8d8752f882113d475e7ec4c}"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
NATIVE_DIR="$REPO_ROOT/android/cactus-native"
SO_NAME="libnative-cactus.so"
ABI="arm64-v8a"
JNILIBS="$REPO_ROOT/android/app/src/main/jniLibs/$ABI"

# Official 4.0.0 artifacts (sha256 from releases/4.0.0/manifest.json):
#   libcactus.a  2826406  4f75e975f6a859979a2715a89fdbc0fc32742cde001f8674598cf89017d39fdf
#   cactus.h     1671     facefca17a0d5e715bd92a8b0ea272c1ac34a20a798003b1e691c8fba5ace6e2
BASE="https://huggingface.co/Cactus-Compute/cactus/resolve/$REVISION/releases/$CACTUS_VERSION/android-arm64"
LIB_SHA="4f75e975f6a859979a2715a89fdbc0fc32742cde001f8674598cf89017d39fdf"
HDR_SHA="facefca17a0d5e715bd92a8b0ea272c1ac34a20a798003b1e691c8fba5ace6e2"

mkdir -p "$NATIVE_DIR"
cd "$NATIVE_DIR"

fetch() {
  local url="$1" out="$2" sha="$3"
  if [[ -f "$out" ]]; then
    echo "cached: $out"
  else
    echo "downloading: $url"
    curl -fL --retry 3 -o "$out.part" "$url"
    mv "$out.part" "$out"
  fi
  echo "$sha  $out" | sha256sum -c -
}

fetch "$BASE/libcactus.a" libcactus.a "$LIB_SHA"
fetch "$BASE/cactus.h"   cactus.h   "$HDR_SHA"

# NDK for aarch64. Accept NDK_HOME, else ANDROID_NDK_ROOT, else derive from
# ANDROID_HOME (the GitHub runner exports ANDROID_HOME but not always NDK_HOME).
if [ -z "${NDK_HOME:-}" ]; then
  if [ -n "${ANDROID_NDK_ROOT:-}" ]; then
    NDK_HOME="$ANDROID_NDK_ROOT"
  elif [ -n "${ANDROID_HOME:-}" ] && [ -d "$ANDROID_HOME/ndk/$NDK_VERSION" ]; then
    NDK_HOME="$ANDROID_HOME/ndk/$NDK_VERSION"
  fi
fi
if [ -z "${NDK_HOME:-}" ] || [ ! -d "$NDK_HOME" ]; then
  echo "ERROR: NDK not found (set NDK_HOME or ANDROID_NDK_ROOT/ANDROID_HOME+NDK_VERSION)" >&2
  exit 1
fi
echo "== NDK_HOME=$NDK_HOME"
TOOLCHAIN="$(find "$NDK_HOME/toolchains/llvm/prebuilt" -mindepth 1 -maxdepth 1 -type d | sort | head -1)"
if [ -z "$TOOLCHAIN" ] || [ ! -d "$TOOLCHAIN" ]; then
  echo "ERROR: no llvm toolchain under $NDK_HOME/toolchains/llvm/prebuilt" >&2
  exit 1
fi
echo "== TOOLCHAIN=$TOOLCHAIN"
# Prefer a concrete API-level clang++, fall back to any clang++ in the toolchain.
CLANGXX=""
for cand in \
  "$TOOLCHAIN/bin/aarch64-linux-android31-clang++" \
  "$TOOLCHAIN/bin/aarch64-linux-android30-clang++" \
  "$TOOLCHAIN/bin/aarch64-linux-android29-clang++" \
  "$TOOLCHAIN/bin/clang++"; do
  if [[ -x "$cand" ]]; then CLANGXX="$cand"; break; fi
done
if [[ -z "$CLANGXX" ]]; then
  # find exits 0 with empty output when nothing matches; a glob would make
  # `ls` fail and, under pipefail + set -e, silently kill the script.
  CLANGXX="$(find "$TOOLCHAIN/bin" -maxdepth 1 -type f -name '*clang++' | sort | head -1)"
fi
: "${CLANGXX:?Could not locate aarch64 clang++ in NDK}"

# Link the static archive into a shared object. Prefer CMake (coherent build
# definition); fall back to a direct clang++ invocation when cmake/ninja absent.
HAVE_CMAKE=false
command -v cmake >/dev/null 2>&1 && HAVE_CMAKE=true
HAVE_NINJA=false
command -v ninja >/dev/null 2>&1 && HAVE_NINJA=true
echo "== toolchain: cmake=$HAVE_CMAKE ninja=$HAVE_NINJA clang=$CLANGXX"

if [ "$HAVE_CMAKE" = true ] && [ "$HAVE_NINJA" = true ]; then
  BUILD_DIR="$NATIVE_DIR/build"
  rm -rf "$BUILD_DIR"
  mkdir -p "$BUILD_DIR"
  TOOLCHAIN_FILE="$NDK_HOME/build/cmake/android.toolchain.cmake"
  if [ ! -f "$TOOLCHAIN_FILE" ]; then
    echo "ERROR: NDK toolchain file not found at $TOOLCHAIN_FILE"; exit 1
  fi
  cmake -S "$REPO_ROOT/android/app/src/main/cpp" -B "$BUILD_DIR" \
    -DCMAKE_TOOLCHAIN_FILE="$TOOLCHAIN_FILE" \
    -DANDROID_ABI=arm64-v8a \
    -DANDROID_PLATFORM=android-31 \
    -DCACTUS_ROOT="$NATIVE_DIR" \
    -DCMAKE_BUILD_TYPE=Release
  cmake --build "$BUILD_DIR" --config Release
  SO_BUILT="$(find "$BUILD_DIR" -name 'libnative-cactus.so' | head -1)"
  if [ -z "$SO_BUILT" ]; then echo "ERROR: CMake did not produce libnative-cactus.so"; exit 1; fi
  mkdir -p "$JNILIBS"
  cp "$SO_BUILT" "$JNILIBS/$SO_NAME"
else
  echo "cmake/ninja missing; using clang++ fallback"
  "$CLANGXX" \
    -shared -fPIC \
    -o "$SO_NAME" \
    "$REPO_ROOT/android/app/src/main/cpp/cactus_shim.cpp" \
    -L"$NATIVE_DIR" -lcactus \
    -L"$TOOLCHAIN/../sysroot/usr/lib/aarch64-linux-android/31" \
    -lc++_shared \
    || { echo "ERROR: linking failed"; exit 1; }
  mkdir -p "$JNILIBS"
  cp "$SO_NAME" "$JNILIBS/$SO_NAME"
fi

echo "Staged $JNILIBS/$SO_NAME ($(stat -c%s "$JNILIBS/$SO_NAME") bytes)"

# Verify the produced .so exports the symbols the FFI binding expects.
echo "== exported cactus_* symbols =="
nm -D --defined-only "$JNILIBS/$SO_NAME" | grep -o ' cactus_[a-z_]*' | sort -u || true

# IMPORTANT: *.cact weights are NOT placed here. They are fetched on demand
# by lib/services/model_manager.dart into app documents storage.
echo "Done. jniLibs now contains the native shim; model weights remain external."
