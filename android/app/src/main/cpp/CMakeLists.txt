cmake_minimum_required(VERSION 3.22.1)
project(roadaware_native)

# ---------------------------------------------------------------------------
# On-device Qwen2.5-1.5B-Instruct for driving recommendations (llama.cpp)
# ---------------------------------------------------------------------------
# llama.cpp release b11840 (2026-10-23) is downloaded at configure time and
# verified by SHA-256, instead of copying ~40 MB of source into the repo.
# CPU only. Built for arm64-v8a; other ABIs get a stub (feature unavailable).
add_library(roadaware_llm SHARED llm_jni.cpp)
target_compile_features(roadaware_llm PRIVATE cxx_std_17)

if(ANDROID_ABI STREQUAL "arm64-v8a")
    include(FetchContent)
    set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
    set(LLAMA_BUILD_COMMON OFF CACHE BOOL "" FORCE)
    set(LLAMA_BUILD_TESTS OFF CACHE BOOL "" FORCE)
    set(LLAMA_BUILD_TOOLS OFF CACHE BOOL "" FORCE)
    set(LLAMA_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
    set(LLAMA_BUILD_SERVER OFF CACHE BOOL "" FORCE)
    set(LLAMA_BUILD_APP OFF CACHE BOOL "" FORCE)
    set(LLAMA_OPENSSL OFF CACHE BOOL "" FORCE)
    set(LLAMA_ALL_WARNINGS OFF CACHE BOOL "" FORCE)
    # ggml's own thread pool; no OpenMP runtime needs to ship.
    set(GGML_OPENMP OFF CACHE BOOL "" FORCE)
    set(GGML_NATIVE OFF CACHE BOOL "" FORCE)
    # Kirin 980 (Cortex-A76) and most phones since 2019: dot-product + FP16.
    set(GGML_CPU_ARM_ARCH "armv8.2-a+dotprod+fp16" CACHE STRING "" FORCE)
    FetchContent_Declare(
        llama_cpp
        URL https://github.com/ggml-org/llama.cpp/archive/refs/tags/b11840.tar.gz
        URL_HASH SHA256=d4d12cf8b54f146794b500409bc360b506061cbf61c497302aab5f4b109b7c91
    )
    FetchContent_MakeAvailable(llama_cpp)
    target_compile_definitions(roadaware_llm PRIVATE ROADAWARE_HAS_LLM=1)
    target_link_libraries(roadaware_llm llama android log)
else()
    target_compile_definitions(roadaware_llm PRIVATE ROADAWARE_HAS_LLM=0)
    target_link_libraries(roadaware_llm android log)
endif()
