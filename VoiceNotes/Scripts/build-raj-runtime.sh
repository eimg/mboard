#!/bin/bash
# Build the audio-capable llama.cpp revision used by the author's Raj demo.
set -euo pipefail
cd "$(dirname "$0")/.."
revision=fb34fc262c1b43f1832c7472429fb2247d650493
cache=${RAJ_BUILD_DIR:-"${TMPDIR:-/tmp}/mspeech-raj-$revision"}
src="$cache/llama.cpp-$revision"
mkdir -p "$cache" Vendor
if ! command -v cmake >/dev/null && [ -d "$HOME/Library/Android/sdk/cmake/3.31.6/bin" ]; then
    export PATH="$HOME/Library/Android/sdk/cmake/3.31.6/bin:$PATH"
fi
archive="$cache/llama.tar.gz"
if [ ! -f "$archive" ]; then
    curl -fLsS --retry 2 "https://codeload.github.com/ggml-org/llama.cpp/tar.gz/$revision" -o "$archive.part"
    mv "$archive.part" "$archive"
fi
printf '%s  %s\n' 913b5fb1f7b37490348df8f13e42e04860cd484cc82756beb8a575b1bb963f2e "$archive" | shasum -a 256 -c
tar -xzf "$archive" -C "$cache"
patch -s -d "$src" -p1 < Scripts/raj-arm-dotprod.patch
headers=Vendor/RajHeaders
mkdir -p "$headers"
cp "$src/include/llama.h" "$src"/ggml/include/*.h "$src/tools/mtmd/mtmd.h" "$src/tools/mtmd/mtmd-helper.h" "$headers/"
# CPU/Accelerate handles background dictation. Metal is available on physical devices.
for sdk in iphoneos iphonesimulator; do
    build="$cache/build-$sdk"
    metal=OFF
    backend_archives=("$build/ggml/src/libggml-cpu.a" "$build/ggml/src/ggml-blas/libggml-blas.a")
    if [ "$sdk" = iphoneos ]; then
        metal=ON
        backend_archives+=("$build/ggml/src/ggml-metal/libggml-metal.a")
    fi
    cmake -S "$src" -B "$build" -G Ninja -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT="$sdk" -DCMAKE_OSX_ARCHITECTURES=arm64 \
        -DCMAKE_OSX_DEPLOYMENT_TARGET=16.0 -DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY \
        -DBUILD_SHARED_LIBS=OFF -DGGML_NATIVE=OFF -DGGML_METAL="$metal" -DGGML_METAL_EMBED_LIBRARY=ON -DGGML_OPENMP=OFF \
        -DGGML_BLAS=ON -DGGML_BLAS_VENDOR=Apple -DGGML_ACCELERATE=ON \
        -DLLAMA_BUILD_APP=OFF -DLLAMA_BUILD_COMMON=OFF -DLLAMA_BUILD_EXAMPLES=OFF \
        -DLLAMA_BUILD_TOOLS=OFF -DLLAMA_BUILD_TESTS=OFF -DLLAMA_BUILD_SERVER=OFF \
        -DLLAMA_BUILD_MTMD=ON -DMTMD_VIDEO=OFF -DLLAMA_OPENSSL=OFF
    cmake --build "$build" --target mtmd -j "${RAJ_BUILD_JOBS:-6}"
    xcrun libtool -static -o "$build/libRajRuntime.a" \
        "$build/tools/mtmd/libmtmd.a" "$build/vendor/hash/libvendor-hash.a" "$build/src/libllama.a" \
        "$build/ggml/src/libggml.a" "$build/ggml/src/libggml-base.a" \
        "${backend_archives[@]}"
done
stage=$(mktemp -d "$cache/package.XXXXXX")
xcodebuild -create-xcframework -library "$cache/build-iphoneos/libRajRuntime.a" \
    -library "$cache/build-iphonesimulator/libRajRuntime.a" -output "$stage/RajRuntime.xcframework"
if [ -d Vendor/RajRuntime.xcframework ]; then mv Vendor/RajRuntime.xcframework "$stage/previous"; fi
mv "$stage/RajRuntime.xcframework" Vendor/
cp Scripts/raj-arm-dotprod.patch "$headers/raj-arm-dotprod.patch"
cp Scripts/build-raj-runtime.sh "$headers/build-raj-runtime.sh"
