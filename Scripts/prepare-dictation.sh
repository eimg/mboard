#!/bin/sh
# Restore the pinned quantized Burmese speech model and minimal static ONNX Runtime.
# The optional argument is an MSpeech checkout containing Resources/freococo.onnx.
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

run_python() {
    if [ -n "${ORT_PYTHON:-}" ]; then
        "$ORT_PYTHON" "$@"
    elif command -v uv >/dev/null 2>&1; then
        uv run --python 3.12 --with onnxruntime==1.24.2 --with onnx==1.23.2 --with onnx-ir==1.2.0 --with numpy==2.5.5 python3 "$@"
    else
        python3 "$@"
    fi
}

run_python - "$model" "$scratch/freococo.ort" "$scratch/required_operators.config" <<'PY'
import logging, os, sys, tempfile
from pathlib import Path
import numpy as np
import onnx
from onnx import helper, numpy_helper, TensorProto
import onnxruntime as ort
from onnxruntime.quantization import matmul_nbits_quantizer
from onnxruntime.tools.ort_format_model.utils import create_config_from_models

if ort.__version__ != "1.24.2":
    raise SystemExit("Install onnxruntime==1.24.2 for model conversion.")

logging.getLogger("onnxruntime.quantization").setLevel(logging.WARNING)
src_model, out_ort, out_config = sys.argv[1], Path(sys.argv[2]), Path(sys.argv[3])

with tempfile.TemporaryDirectory() as tmp:
    # 1. Run target-independent graph optimizations (FusedConv, FusedMatMul, QuickGelu, constant folding).
    opt_onnx = os.path.join(tmp, "opt.onnx")
    opts = ort.SessionOptions()
    opts.graph_optimization_level = ort.GraphOptimizationLevel.ORT_ENABLE_EXTENDED
    opts.optimized_model_filepath = opt_onnx
    ort.InferenceSession(src_model, sess_options=opts, providers=["CPUExecutionProvider"])

    # 2. Quantize MatMul weights to 4-bit asymmetric (block_size=32) while keeping activations in FP32.
    q_onnx = os.path.join(tmp, "q.onnx")
    quantizer = matmul_nbits_quantizer.MatMulNBitsQuantizer(
        opt_onnx, bits=4, block_size=32, is_symmetric=False
    )
    quantizer.process()
    quantizer.model.save_model_to_file(q_onnx)

    # 3. Store Conv/FusedConv weights in FP16 with an explicit Cast to FP32 at runtime.
    m = onnx.load(q_onnx)
    init_map = {t.name: t for t in m.graph.initializer}
    conv_weight_names = {
        n.input[1]
        for n in m.graph.node
        if n.op_type in ("Conv", "FusedConv")
        and len(n.input) >= 2
        and n.input[1] in init_map
        and init_map[n.input[1]].data_type == TensorProto.FLOAT
    }
    new_inits = []
    renamed = {}
    for t in m.graph.initializer:
        if t.name in conv_weight_names:
            arr = numpy_helper.to_array(t).astype(np.float16)
            fp16_name = t.name + "__fp16"
            new_inits.append(numpy_helper.from_array(arr, name=fp16_name))
            renamed[t.name] = fp16_name
        else:
            new_inits.append(t)
    del m.graph.initializer[:]
    m.graph.initializer.extend(new_inits)

    new_nodes = []
    created_casts = set()
    for n in m.graph.node:
        for idx, inp in enumerate(n.input):
            if inp in renamed:
                cast_out = inp + "__f32"
                if inp not in created_casts:
                    new_nodes.append(
                        helper.make_node("Cast", [renamed[inp]], [cast_out], to=TensorProto.FLOAT)
                    )
                    created_casts.add(inp)
                n.input[idx] = cast_out
        new_nodes.append(n)
    del m.graph.node[:]
    m.graph.node.extend(new_nodes)

    fp16_onnx = os.path.join(tmp, "fp16.onnx")
    onnx.save(m, fp16_onnx)

    # 4. Serialize to ORT without constant-folding the FP16 Cast nodes back into FP32 weights.
    export_opts = ort.SessionOptions()
    export_opts.graph_optimization_level = ort.GraphOptimizationLevel.ORT_DISABLE_ALL
    export_opts.optimized_model_filepath = str(out_ort)
    ort.InferenceSession(fp16_onnx, sess_options=export_opts, providers=["CPUExecutionProvider"])

    # 5. Record exact operator and data-type requirements for the minimal ONNX Runtime build.
    create_config_from_models([out_ort], out_config, enable_type_reduction=True)
PY

mv "$scratch/freococo.ort" "$assets/freococo.ort"
# Keep deterministic header lines in required_operators.config
grep -v '^# - ' "$scratch/required_operators.config" > Dictation/required_operators.config

runtime_stamp="$assets/.ort-runtime.sha256"
if [ ! -f "$assets/onnxruntime.xcframework/Info.plist" ] ||
   [ ! -f "$runtime_stamp" ] ||
   ! shasum -a 256 -c --status "$runtime_stamp" ||
   [ "${REBUILD_ORT:-0}" = "1" ]; then
    Scripts/build-ort-runtime.sh
fi

# The keyboard also links the offline translation tokenizer. Keep the existing
# clean-checkout preparation command sufficient for both simulator architectures.
if [ ! -f "$assets/SentencePiece.xcframework/ios-arm64_x86_64-simulator/libsentencepiece.a" ] ||
   [ ! -f "$assets/SentencePiece.xcframework/ios-arm64/libsentencepiece.a" ]; then
    Scripts/build-sentencepiece.sh
fi
