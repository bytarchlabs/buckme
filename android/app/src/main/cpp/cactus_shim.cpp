// Empty translation unit. The cactus_* symbols come from the statically
// linked libcactus.a; this TU just gives CMake something to compile so the
// shared object exists and exports them (they keep default visibility via
// CACTUS_API in cactus.h). See ../../../CMakeLists.txt.