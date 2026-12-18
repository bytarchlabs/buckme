# CMake build for the Cactus native shim on Android arm64-v8a.
#
# The official 4.0.0 android-arm64 release ships libcactus.a (static) — there
# is NO shared .so. We build a thin shared library that statically links
# libcactus.a so Flutter's dart:ffi can DynamicLibrary.open it.
#
# Layout:
#   libcactus.a            <- downloaded into this dir (see ../../scripts/link_cactus.sh)
#   cactus.h               <- downloaded header
#   libnative-cactus.so    <- produced by this CMake config
#
# The Gradle build wires this via android/app/src/main/cpp + externalNativeBuild
# (see build.gradle.kts) OR the script can produce the .so and drop it into
# jniLibs/arm64-v8a for simplicity.

cmake_minimum_required(VERSION 3.22)
project(native_cactus C)

# Path to the static archive and header (downloaded by the build script).
set(CACTUS_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/../../../cactus-native" CACHE PATH "")

add_library(native-cactus SHARED IMPORTED)
set_target_properties(native-cactus PROPERTIES
    IMPORTED_LOCATION "${CACTUS_ROOT}/libnative-cactus.so"
    IMPORTED_NO_SONAME TRUE)

# The actual library is compiled by the script using the Android NDK clang
# linking libcactus.a + libc++_shared, then copied to jniLibs/arm64-v8a/.
# This CMake file documents the link flags for reproducibility:
#
#   $NDK/toolchains/llvm/prebuilt/*/bin/aarch64-linux-android31-clang++ \
#       -shared -fPIC -o libnative-cactus.so \
#       cactus-shim.cpp -L"${CACTUS_ROOT}" -lcactus -lc++_shared \
#       -static-libstdc++ -static-libgcc
#
# cactus-shim.cpp is optional; the FFI binds cactus_* symbols directly, so the
# shim only needs to expose the static archive's symbols (already default
# visibility per CACTUS_API). No extra source required.
