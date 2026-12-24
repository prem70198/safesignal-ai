cmake_minimum_required(VERSION 3.18)
project(safesignal_whisper LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

# Compile ggml + whisper statically into one lean shared JNI library (libwhisper_jni.so)
set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
set(GGML_STATIC ON CACHE BOOL "" FORCE)
set(GGML_NATIVE OFF CACHE BOOL "" FORCE)
set(GGML_CPU_KLEIDIAI OFF CACHE BOOL "" FORCE)
set(GGML_CCACHE OFF CACHE BOOL "" FORCE)
set(GGML_OPENMP OFF CACHE BOOL "" FORCE)
set(GGML_LLAMAFILE OFF CACHE BOOL "" FORCE)
set(GGML_ALL_WARNINGS OFF CACHE BOOL "" FORCE)
set(GGML_CPU_ALL_VARIANTS OFF CACHE BOOL "" FORCE)
set(WHISPER_ALL_WARNINGS OFF CACHE BOOL "" FORCE)
set(WHISPER_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
set(WHISPER_BUILD_TESTS OFF CACHE BOOL "" FORCE)
set(WHISPER_BUILD_SERVER OFF CACHE BOOL "" FORCE)

set(WHISPER_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../../../../third_party/whisper.cpp")

add_subdirectory("${WHISPER_DIR}/ggml" "${CMAKE_CURRENT_BINARY_DIR}/ggml")

add_library(whisper_jni SHARED
    "${WHISPER_DIR}/src/whisper.cpp"
    "${WHISPER_DIR}/src/aneforge/whisper-aneforge.cpp"
    "${CMAKE_CURRENT_SOURCE_DIR}/whisper_jni.cpp"
)

target_include_directories(whisper_jni PRIVATE
    "${WHISPER_DIR}"
    "${WHISPER_DIR}/src"
    "${WHISPER_DIR}/include"
    "${WHISPER_DIR}/ggml/include"
)

target_compile_definitions(whisper_jni PUBLIC GGML_USE_CPU)
target_compile_definitions(whisper_jni PRIVATE WHISPER_VERSION="1.9.6")

if (ANDROID_ABI STREQUAL "armeabi-v7a")
    target_compile_options(whisper_jni PRIVATE -mfpu=neon-vfpv4)
    if (TARGET ggml-cpu)
        target_compile_options(ggml-cpu PRIVATE -mfpu=neon-vfpv4)
    endif()
endif()

if (NOT CMAKE_BUILD_TYPE STREQUAL "Debug")
    target_compile_options(whisper_jni PRIVATE -O3 -ffunction-sections -fdata-sections -fvisibility=hidden -fvisibility-inlines-hidden)
    if (TARGET ggml-base)
        target_compile_options(ggml-base PRIVATE -O3 -ffunction-sections -fdata-sections)
    endif()
    if (TARGET ggml-cpu)
        target_compile_options(ggml-cpu PRIVATE -O3 -ffunction-sections -fdata-sections)
    endif()
    target_link_options(whisper_jni PRIVATE -Wl,--gc-sections -Wl,--exclude-libs,ALL)
endif()

find_library(LOG_LIB log)
find_library(ANDROID_LIB android)

target_link_libraries(whisper_jni PRIVATE
    ggml
    ${LOG_LIB}
    ${ANDROID_LIB}
)
