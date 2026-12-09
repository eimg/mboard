#!/bin/sh
set -eu
cd "$(dirname "$0")/.."

model=Resources/freococo.onnx
framework=Vendor/onnxruntime.xcframework
model_sha=07f445eb6fd7b558e3d59accd8bdbd579f4af13ef15cd2efb8d271eca0209a3c
package_sha=782564d3d68e87269ea1812cc94710ad06fe014faf093f01a6f89d0bd58719d3
model_url=https://huggingface.co/thura2/freococo-myanmar-asr-onnx/resolve/e5041e673745d9fcd62872710820c22d8ccb9307/freococo.onnx
runtime_url=https://api.nuget.org/v3-flatcontainer/microsoft.ml.onnxruntime/1.24.2/microsoft.ml.onnxruntime.1.24.2.nupkg

matches() {
    [ -f "$1" ] && printf '%s  %s\n' "$2" "$1" | shasum -a 256 -c --status
}

scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
if ! matches "$model" "$model_sha"; then
    curl --fail --location --retry 2 "$model_url" -o "$scratch/model"
    matches "$scratch/model" "$model_sha" || { echo "Model checksum mismatch" >&2; exit 1; }
    mv "$scratch/model" "$model"
fi

if ! { [ -f "$framework/Info.plist" ] &&
       matches "$framework/ios-arm64/onnxruntime.framework/onnxruntime" 53260b33e2de639a1f77c31cccdbbc5f15c254190ced74b7acf4a386a0330e72 &&
       matches "$framework/ios-arm64_x86_64-simulator/onnxruntime.framework/onnxruntime" a49fd2277770009c6bd6db925af1c69f5213214a5058abef5efcb3d13934a039; }; then
    curl --fail --location --retry 2 "$runtime_url" -o "$scratch/runtime.nupkg"
    matches "$scratch/runtime.nupkg" "$package_sha" || { echo "Runtime checksum mismatch" >&2; exit 1; }
    unzip -p "$scratch/runtime.nupkg" runtimes/ios/native/onnxruntime.xcframework.zip > "$scratch/runtime.zip"
    ditto -x -k "$scratch/runtime.zip" Vendor
fi
if [ ! -f Vendor/RajRuntime.xcframework/Info.plist ] || [ ! -f Vendor/RajHeaders/mtmd.h ] ||
   ! cmp -s Scripts/raj-arm-dotprod.patch Vendor/RajHeaders/raj-arm-dotprod.patch ||
   ! cmp -s Scripts/build-raj-runtime.sh Vendor/RajHeaders/build-raj-runtime.sh; then
    Scripts/build-raj-runtime.sh
fi
if [ "${1:-}" = "--tests" ]; then
    mkdir -p Tests
    fixture=Tests/example.mp3
    fixture_sha=95a05898f25ec3e5a150710efe4c4032f678b6367c1236645ea057238bb3a140
    if ! matches "$fixture" "$fixture_sha"; then
        curl --fail --location --retry 2 https://huggingface.co/freococo/myanmar_asr/resolve/e40d48e354f6ee1b8e15e4fc513cfba7d624e80a/example.mp3 -o "$scratch/example.mp3"
        matches "$scratch/example.mp3" "$fixture_sha" || { echo "Sample checksum mismatch" >&2; exit 1; }
        mv "$scratch/example.mp3" "$fixture"
    fi
fi
echo "MBoard Voice Notes assets are ready."
