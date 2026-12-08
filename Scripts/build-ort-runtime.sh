#!/bin/bash
# Build a minimal static ONNX Runtime XCFramework tailored to Dictation/required_operators.config.
set -euo pipefail
cd "$(dirname "$0")/.."

version=1.24.2
archive_sha=e4f44579f0bdd06d1cc7abdb2a6740dc06ac10699d502c0f8d9576203550bd4d
cache=${ORT_BUILD_DIR:-"/tmp/mboard-ort-$version"}
src="$cache/onnxruntime-$version"
config_file="$(pwd)/Dictation/required_operators.config"
assets="$(pwd)/Dictation/Assets"

if [ ! -f "$config_file" ]; then
    echo "Missing $config_file. Run Scripts/prepare-dictation.sh first." >&2
    exit 1
fi

if ! command -v cmake >/dev/null && [ -d "$HOME/Library/Android/sdk/cmake/3.31.6/bin" ]; then
    export PATH="$HOME/Library/Android/sdk/cmake/3.31.6/bin:$PATH"
fi

mkdir -p "$cache" "$assets"
archive="$cache/ort.tar.gz"
if [ ! -f "$archive" ]; then
    curl -fL --retry 2 "https://codeload.github.com/microsoft/onnxruntime/tar.gz/refs/tags/v$version" -o "$archive.part"
    mv "$archive.part" "$archive"
fi
printf '%s  %s\n' "$archive_sha" "$archive" | shasum -a 256 -c --status
if [ ! -d "$src" ]; then
    tar -xzf "$archive" -C "$cache"
fi
if ! tail -n 45 "$src/onnxruntime/core/session/interop_api.cc" | grep -q "ORT_API(void, OrtInteropAPI::ReleaseExternalMemoryHandle"; then
    patch -s -d "$src" -p1 < Scripts/ort-minimal-interop.patch
fi

settings="$cache/minimal_ios_settings.json"
cat > "$settings" <<'JSON'
{
  "build_osx_archs": {
    "iphoneos": [
      "arm64"
    ],
    "iphonesimulator": [
      "arm64",
      "x86_64"
    ]
  },
  "build_params": {
    "base": [
      "--parallel",
      "--build_apple_framework",
      "--minimal_build",
      "--enable_reduced_operator_type_support",
      "--disable_ml_ops",
      "--disable_rtti",
      "--skip_submodule_sync",
      "--skip_tests",
      "--no_kleidiai",
      "--cmake_extra_defines=onnxruntime_BUILD_UNIT_TESTS=OFF"
    ],
    "iphoneos": [
      "--ios",
      "--use_xcode",
      "--apple_deploy_target=16.0"
    ],
    "iphonesimulator": [
      "--ios",
      "--use_xcode",
      "--apple_deploy_target=16.0"
    ]
  }
}
JSON

build_out="$cache/build-minimal-ios"
run_python() {
    if [ -n "${ORT_PYTHON:-}" ]; then
        "$ORT_PYTHON" "$@"
    elif command -v uv >/dev/null 2>&1; then
        uv run --with numpy --with packaging --with flatbuffers python3 "$@"
    else
        python3 "$@"
    fi
}

run_python "$src/tools/ci_build/github/apple/build_apple_framework.py" \
    --build_dir "$build_out" \
    --config MinSizeRel \
    --include_ops_by_config "$config_file" \
    "$settings"

built_xcframework="$build_out/framework_out/onnxruntime.xcframework"
if [ ! -f "$built_xcframework/Info.plist" ]; then
    echo "Minimal onnxruntime.xcframework was not produced." >&2
    exit 1
fi

stage=$(mktemp -d "$cache/stage.XXXXXX")
if [ -d "$assets/onnxruntime.xcframework" ]; then
    mv "$assets/onnxruntime.xcframework" "$stage/previous"
fi
ditto "$built_xcframework" "$assets/onnxruntime.xcframework"
rm -rf "$stage"
shasum -a 256 Dictation/required_operators.config Scripts/build-ort-runtime.sh Scripts/ort-minimal-interop.patch > "$assets/.ort-runtime.sha256"
echo "Minimal onnxruntime.xcframework ready at $assets/onnxruntime.xcframework"
