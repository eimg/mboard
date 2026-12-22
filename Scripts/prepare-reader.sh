#!/bin/bash
# The keyboard keeps the reduced dictation-only runtime. The app needs ONNX
# graph loading and the full operator set for the downloaded Nara packs.
set -euo pipefail
cd "$(dirname "$0")/.."
version=1.24.2
sha256=782564d3d68e87269ea1812cc94710ad06fe014faf093f01a6f89d0bd58719d3
package="microsoft.ml.onnxruntime.$version.nupkg"
archive="Scripts/voices/.build/$package"
target=Dictation/Assets/Nara
mkdir -p "$(dirname "$archive")" "$target"
if [[ ! -f "$archive" ]]; then
    curl -fL --retry 2 "https://api.nuget.org/v3-flatcontainer/microsoft.ml.onnxruntime/$version/$package" -o "$archive.part"
    printf '%s  %s\n' "$sha256" "$archive.part" | shasum -a 256 -c
    mv "$archive.part" "$archive"
fi
printf '%s  %s\n' "$sha256" "$archive" | shasum -a 256 -c
stage=$(mktemp -d "$target/stage.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
unzip -p "$archive" runtimes/ios/native/onnxruntime.xcframework.zip > "$stage/ios.zip"
unzip -q "$stage/ios.zip" 'onnxruntime.xcframework/ios-arm64/*' \
    'onnxruntime.xcframework/ios-arm64_x86_64-simulator/*' -d "$stage"
for slice in ios-arm64 ios-arm64_x86_64-simulator; do
    framework="$stage/onnxruntime.xcframework/$slice/onnxruntime.framework"
    test -s "$framework/onnxruntime"
    mkdir -p "$target/$slice"
    ditto "$framework" "$target/$slice/onnxruntime.framework"
done
