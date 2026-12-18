# CMake build for the Cactus native shim on Android arm64-v8a.
#
# The official Cactus 4.0.0 android-arm64 release ships libcactus.a (static)
# and cactus.h — there is NO shared library. This CMake project links the
# static archive into a shared object, libnative-cactus.so, that Flutter's
# dart:ffi loads via DynamicLibrary.open('libnative-cactus.so').
#
# Source of truth for the exact flags is android/scripts/link_cactus.sh, which
# invokes this CMake file when cmake is available. If cmake is not present the
# script falls back to a direct clang++ invocation.
#
# Layout expected:
#   cactus-native/libcactus.a   <- downloaded by the script
#   cactus-native/cactus.h      <- downloaded by the script
#   build/libnative-cactus.so   <- produced here, copied to jniLibs/arm64-v8a by
#                                 the script (or by CMake's install rule)

cmake_minimum_required(VERSION 3.22)
project(native_cactus CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

# Directory containing libcactus.a and cactus.h (set by the build script).
set(CACTUS_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/../../../cactus-native" CACHE PATH
    "Directory with libcactus.a and cactus.h")

if(NOT EXISTS "${CACTUS_ROOT}/libcactus.a")
  message(FATAL_ERROR
    "libcactus.a not found at ${CACTUS_ROOT}. Run android/scripts/link_cactus.sh first.")
endif()

add_library(native-cactus SHARED
  # No additional source: we expose the static archive's cactus_* symbols.
  # An empty translation unit avoids "no sources" while still linking the lib.
  cactus_shim.cpp
)

target_include_directories(native-cactus PRIVATE "${CACTUS_ROOT}")
target_link_libraries(native-cactus PRIVATE
  "${CACTUS_ROOT}/libcactus.a"
  ${CMAKE_DL_LIBS}
)

# Ensure the cactus_* symbols are exported from the shared object.
set_target_properties(native-cactus PROPERTIES
  CXX_VISIBILITY_PRESET default
  VISIBILITY_INLINES_HIDDEN OFF
  POSITION_INDEPENDENT_CODE ON
)

# Install into jniLibs/arm64-v8a so Flutter packages it into the APK.
set(ANDROID_ABI "arm64-v8a" CACHE STRING "Target ABI")
set(CMAKE_LIBRARY_OUTPUT_DIRECTORY
  "${CMAKE_CURRENT_BINARY_DIR}/jniLibs/${ANDROID_ABI}")
install(TARGETS native-cactus LIBRARY DESTINATION .)