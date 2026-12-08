#!/bin/sh
# Restore the pinned model and static runtime. The optional argument is an MSpeech checkout.
set -eu
cd "$(dirname "$0")/.."
assets=Dictation/Assets
mkdir -p "$assets"
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
matches() {
    [ -f "$1" ] && printf '%s  %s\n' "$2" "$1" | shasum -a 256 -c --status
}
model_sha=07f445eb6fd7b558e3d59accd8bdbd579f4af13ef15cd2efb8d271eca0209a3c
model="${1:-}/Resources/freococo.onnx"
if ! matches "$model" "$model_sha"; then
    model="$scratch/freococo.onnx"
    curl -fL --retry 2 https://huggingface.co/thura2/freococo-myanmar-asr-onnx/resolve/e5041e673745d9fcd62872710820c22d8ccb9307/freococo.onnx -o "$model"
    matches "$model" "$model_sha"
fi
"${ORT_PYTHON:-python3}" - "$model" "$scratch/freococo.ort" <<'PY'
import sys
import onnxruntime as ort
if ort.__version__ != "1.24.2":
    raise SystemExit("Install onnxruntime==1.24.2 for model conversion.")
options = ort.SessionOptions()
options.graph_optimization_level = ort.GraphOptimizationLevel.ORT_ENABLE_BASIC
options.optimized_model_filepath = sys.argv[2]
ort.InferenceSession(sys.argv[1], sess_options=options, providers=["CPUExecutionProvider"])
PY
mv "$scratch/freococo.ort" "$assets/"
valid_runtime() {
    matches "$1/ios-arm64/onnxruntime.framework/onnxruntime" 53260b33e2de639a1f77c31cccdbbc5f15c254190ced74b7acf4a386a0330e72 &&
    matches "$1/ios-arm64_x86_64-simulator/onnxruntime.framework/onnxruntime" a49fd2277770009c6bd6db925af1c69f5213214a5058abef5efcb3d13934a39
}
if ! valid_runtime "$assets/onnxruntime.xcframework"; then
    runtime="${1:-}/Vendor/onnxruntime.xcframework"
    if ! valid_runtime "$runtime"; then
        curl -fL --retry 2 https://api.nuget.org/v3-flatcontainer/microsoft.ml.onnxruntime/1.24.2/microsoft.ml.onnxruntime.1.24.2.nupkg -o "$scratch/package"
        matches "$scratch/package" 782564d3d68e87269ea1812cc94710ad06fe014faf093f01a6f89d0bd58719d3
        unzip -p "$scratch/package" runtimes/ios/native/onnxruntime.xcframework.zip > "$scratch/runtime.zip"
        ditto -x -k "$scratch/runtime.zip" "$scratch"
        runtime="$scratch/onnxruntime.xcframework"
        valid_runtime "$runtime"
    fi
    ditto "$runtime" "$assets/onnxruntime.xcframework"
fi
